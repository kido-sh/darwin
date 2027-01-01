/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "virtio_pci.hpp"
#include "kido_auxkc_kpi.hpp"

namespace kido_vma2::transport {

namespace {

inline constexpr uint16_t kCmdQueueIndex       = 0u;
inline constexpr uint16_t kCmdQueueMaxSize     = kRpcMaxVqSize;
inline constexpr uint16_t kCmdQueueMinSize     = 4u;
inline constexpr uint32_t kSlotBytes           = 16384u;
inline constexpr uint32_t kReqOff              = 0u;
inline constexpr uint32_t kRespOff             = 64u;
inline constexpr uint32_t kInlineInOff         = 128u;
inline constexpr uint32_t kInlineOutOff        = kInlineInOff + kMaxInlineInBytes;
inline constexpr uint32_t kIndirectOff         = kInlineOutOff + kMaxInlineOutBytes;
inline constexpr uint32_t kIndirectMaxDescs    = (kSlotBytes - kIndirectOff) / sizeof(VRingDesc);
inline constexpr uint32_t kDirectFastThreshold = 4u;
inline constexpr uint32_t kSpinBudgetUs        = 200u;
inline constexpr uint32_t kMsixSpinBudgetUs    = 25u;
inline constexpr uint32_t kSpinMaxIters        = 20000u;
inline constexpr uint32_t kSleepSliceMs        = 1u;
inline constexpr uint32_t kIrqSafetySliceMs    = 5u;
inline constexpr uint32_t kRpcTimeoutMs        = 30000u;
inline constexpr uint32_t kMaxSegBytes         = 0x40000000u;
inline constexpr int      kMaxInterruptSources = 16;

struct CapWindow {
    bool     present = false;
    uint8_t  bar     = 0u;
    uint32_t off     = 0u;
    uint32_t len     = 0u;
};

struct ShmCapWindow {
    bool     present = false;
    uint8_t  bar     = 0u;
    uint64_t off     = 0ULL;
    uint64_t len     = 0ULL;
};

struct SlotDma {
    IOBufferMemoryDescriptor *mem           = nullptr;
    uint8_t                  *va            = nullptr;
    uint64_t                  pa            = 0ULL;
    IOMemoryDescriptor       *pinned_in_md  = nullptr;
    IOMemoryDescriptor       *pinned_out_md = nullptr;
};

struct State {
    bool                      online         = false;
    bool                      indirect       = false;
    IOPCIDevice              *pci            = nullptr;
    IOMemoryMap              *bar0_map       = nullptr;
    volatile uint8_t         *common_cfg     = nullptr;
    volatile uint8_t         *notify_cfg     = nullptr;
    volatile uint8_t         *isr_cfg        = nullptr;
    volatile uint8_t         *device_cfg     = nullptr;
    uint32_t                  device_cfg_len = 0u;
    uint32_t                  notify_mult    = 0u;
    uint32_t                  notify_len     = 0u;
    volatile uint8_t         *vq0_notify     = nullptr;

    uint64_t                  shm_phys_addr  = 0ULL;
    uint64_t                  shm_size       = 0ULL;

    IOBufferMemoryDescriptor *vq_mem         = nullptr;
    SplitVirtQueue            vq0{};

    SlotDma                   slot_dma[kRpcSlotCount]{};
    RpcSlotPool               pool{};
    uint32_t                  slot_wait_event = 0u;
    uint32_t                  vq_wait_event   = 0u;
    uint32_t                  irq_wait_event  = 0u;

    bool                      msix_active     = false;
    int                       msix_source     = -1;
    uint16_t                  msix_vector     = kVirtioNoMsixVector;
    uint64_t                  msix_irq_count  = 0ULL;
    uint32_t                  msix_logged_hit = 0u;

    IOLock                   *lock           = nullptr;
    uint32_t                  next_cid       = 1u;
    struct kmtl_device_config cfg{};
};

State g_state{};

/* Primary MSI-X ISR: runs directly on GICv2m SPI delivery with zero workloop hop.
 * IOLockWakeup lowers directly to thread_wakeup_prim and is primary-ISR safe. */
void vq0_msix_isr(OSObject *, void *, IOService *, int) noexcept {
    __atomic_fetch_add(&g_state.msix_irq_count, 1ULL, __ATOMIC_RELAXED);
    if (g_state.lock)
        kpi_IOLockWakeup(g_state.lock, &g_state.irq_wait_event, false);
}

bool setup_vq0_msix() noexcept {
    if (!g_state.pci || !g_state.lock)
        return false;
    auto *pci_svc = reinterpret_cast<IOService *>(g_state.pci);
    int msi_src = -1;
    for (int src = 0; src < kMaxInterruptSources; ++src) {
        int int_type = 0;
        if (kpi_IOService_getInterruptType(pci_svc, src, &int_type) != kIOReturnSuccess)
            break;
        if ((int_type & kIOInterruptTypePCIMessaged) != 0) {
            msi_src = src;
            break;
        }
    }
    if (msi_src < 0)
        return false;

    if (pci_svc->registerInterrupt(msi_src, pci_svc, &vq0_msix_isr, nullptr) != kIOReturnSuccess) {
        return false;
    }
    if (kpi_IOService_enableInterrupt(pci_svc, msi_src) != kIOReturnSuccess) {
        return false;
    }

    mmio_wr16(g_state.common_cfg, kCommonQueueMsixVec, 0u);
    if (mmio_rd16(g_state.common_cfg, kCommonQueueMsixVec) != 0u) {
        (void)kpi_IOService_disableInterrupt(pci_svc, msi_src);
        return false;
    }

    g_state.msix_active = true;
    g_state.msix_source = msi_src;
    g_state.msix_vector = 0u;
    g_state.vq0.set_interrupts_enabled(true);
    return true;
}

IOPCIDevice *find_virtiometal_pci() noexcept {
    OSDictionary *matching = kpi_IOService_serviceMatching("IOPCIDevice", nullptr);
    if (!matching)
        return nullptr;
    OSCollectionIterator *iter = kpi_IOService_getMatchingServices(matching);
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(matching));
    if (!iter)
        return nullptr;

    IOPCIDevice *found = nullptr;
    while (OSObject *obj = kpi_OSCollectionIterator_getNextObject(iter)) {
        auto *pci = reinterpret_cast<IOPCIDevice *>(
            kpi_OSMetaClassBase_metaCast(reinterpret_cast<const OSMetaClassBase *>(obj),
                                         "IOPCIDevice"));
        if (!pci)
            continue;
        const uint16_t vid = kpi_IOPCIDevice_configRead16(pci, 0x00u);
        const uint16_t did = kpi_IOPCIDevice_configRead16(pci, 0x02u);
        if (vid == KMTL_PCI_VENDOR_ID && did == KMTL_PCI_DEVICE_ID) {
            kpi_OSObject_retain(obj);
            found = pci;
            break;
        }
    }
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(iter));
    return found;
}

bool read_bar64_config(IOPCIDevice *pci, uint8_t reg, uint64_t *out_base,
                       uint64_t *out_size) noexcept {
    const uint16_t saved_cmd = kpi_IOPCIDevice_configRead16(pci, kPciCmdReg);
    const uint32_t saved_lo  = kpi_IOPCIDevice_configRead32(pci, reg);
    if ((saved_lo & 1u) != 0u)
        return false;
    const bool is64 = ((saved_lo & 6u) == 4u);
    const uint32_t saved_hi = is64 ? kpi_IOPCIDevice_configRead32(pci, static_cast<uint8_t>(reg + 4u)) : 0u;

    kpi_IOPCIDevice_configWrite16(pci, kPciCmdReg, static_cast<uint16_t>(saved_cmd & ~3u));
    kpi_IOPCIDevice_configWrite32(pci, reg, 0xffffffffu);
    if (is64)
        kpi_IOPCIDevice_configWrite32(pci, static_cast<uint8_t>(reg + 4u), 0xffffffffu);

    const uint32_t mask_lo = kpi_IOPCIDevice_configRead32(pci, reg);
    const uint32_t mask_hi = is64
        ? kpi_IOPCIDevice_configRead32(pci, static_cast<uint8_t>(reg + 4u))
        : 0xffffffffu;

    kpi_IOPCIDevice_configWrite32(pci, reg, saved_lo);
    if (is64)
        kpi_IOPCIDevice_configWrite32(pci, static_cast<uint8_t>(reg + 4u), saved_hi);
    kpi_IOPCIDevice_configWrite16(pci, kPciCmdReg, saved_cmd);

    uint64_t base = static_cast<uint64_t>(saved_lo) & ~0x0fULL;
    uint64_t mask = static_cast<uint64_t>(mask_lo) & ~0x0fULL;
    if (is64) {
        base |= (static_cast<uint64_t>(saved_hi) << 32);
        mask |= (static_cast<uint64_t>(mask_hi) << 32);
    }
    if (base == 0ULL || mask == 0ULL)
        return false;
    uint64_t size = (~mask) + 1ULL;
    if (!is64)
        size &= 0xffffffffULL;
    if (out_base) *out_base = base;
    if (out_size) *out_size = size;
    return size != 0ULL;
}

bool read_device_config() noexcept {
    if (!g_state.device_cfg || g_state.device_cfg_len < KMTL_DEV_CFG_V1_LEN)
        return false;

    auto *cfg = g_state.device_cfg;
    mem_zero(&g_state.cfg, sizeof(g_state.cfg));
    g_state.cfg.magic                            = mmio_rd32(cfg, __builtin_offsetof(struct kmtl_device_config, magic));
    g_state.cfg.version                          = mmio_rd32(cfg, __builtin_offsetof(struct kmtl_device_config, version));
    g_state.cfg.host_page_size                   = mmio_rd32(cfg, __builtin_offsetof(struct kmtl_device_config, host_page_size));
    g_state.cfg.flags                            = mmio_rd32(cfg, __builtin_offsetof(struct kmtl_device_config, flags));
    g_state.cfg.max_buffer_length                = mmio_rd64_lo_hi(cfg, __builtin_offsetof(struct kmtl_device_config, max_buffer_length));
    g_state.cfg.recommended_max_working_set_size = mmio_rd64_lo_hi(cfg, __builtin_offsetof(struct kmtl_device_config, recommended_max_working_set_size));
    g_state.cfg.shm_aperture_bytes               = mmio_rd64_lo_hi(cfg, __builtin_offsetof(struct kmtl_device_config, shm_aperture_bytes));
    g_state.cfg.max_threads_per_threadgroup[0]   = mmio_rd32(cfg, __builtin_offsetof(struct kmtl_device_config, max_threads_per_threadgroup) + 0u);
    g_state.cfg.max_threads_per_threadgroup[1]   = mmio_rd32(cfg, __builtin_offsetof(struct kmtl_device_config, max_threads_per_threadgroup) + 4u);
    g_state.cfg.max_threads_per_threadgroup[2]   = mmio_rd32(cfg, __builtin_offsetof(struct kmtl_device_config, max_threads_per_threadgroup) + 8u);
    g_state.cfg.max_threadgroup_memory_length    = mmio_rd32(cfg, __builtin_offsetof(struct kmtl_device_config, max_threadgroup_memory_length));
    g_state.cfg.registry_id                      = mmio_rd64_lo_hi(cfg, __builtin_offsetof(struct kmtl_device_config, registry_id));

    if (g_state.device_cfg_len >= KMTL_DEV_CFG_LEN) {
        g_state.cfg.topology_epoch = mmio_rd64_lo_hi(cfg, __builtin_offsetof(struct kmtl_device_config, topology_epoch));
        g_state.cfg.active_devices = mmio_rd32(cfg, __builtin_offsetof(struct kmtl_device_config, active_devices));
        g_state.cfg.max_slots      = mmio_rd32(cfg, __builtin_offsetof(struct kmtl_device_config, max_slots));
    } else {
        g_state.cfg.topology_epoch = 0ULL;
        g_state.cfg.active_devices = 1u;
        g_state.cfg.max_slots      = 1u;
    }

    return g_state.cfg.magic == KMTL_MAGIC && g_state.cfg.version == KMTL_PROTO_VERSION;
}

bool setup_vq0() noexcept {
    mmio_wr16(g_state.common_cfg, kCommonQueueSelect, kCmdQueueIndex);
    uint16_t max_q = mmio_rd16(g_state.common_cfg, kCommonQueueSize);
    if (max_q < kCmdQueueMinSize)
        return false;
    uint16_t qsize = (max_q > kCmdQueueMaxSize) ? kCmdQueueMaxSize : max_q;
    /* Ensure power-of-two ring size. */
    while ((qsize & (qsize - 1u)) != 0u)
        qsize = static_cast<uint16_t>(qsize & (qsize - 1u));
    if (qsize < kCmdQueueMinSize)
        return false;

    /* Single physically contiguous 16 KiB page holds desc + avail + used for qsize <= 128. */
    g_state.vq_mem = kpi_IOBufferMemoryDescriptor_withOptions(
        static_cast<IOOptionBits>(kIODirectionInOut) | static_cast<IOOptionBits>(kIOMemoryPhysicallyContiguous),
        kHostPageSize, kHostPageSize);
    if (!g_state.vq_mem)
        return false;

    auto *vq_md = reinterpret_cast<IOMemoryDescriptor *>(g_state.vq_mem);
    if (kpi_IOGeneralMemoryDescriptor_prepare(vq_md, kIODirectionInOut) != kIOReturnSuccess)
        return false;

    auto *base_va = static_cast<uint8_t *>(kpi_IOBufferMemoryDescriptor_getBytesNoCopy(g_state.vq_mem));
    uint64_t seg_len = 0ULL;
    const uint64_t base_pa = kpi_IOGeneralMemoryDescriptor_getPhysicalSegment(vq_md, 0ULL, &seg_len, 0u);
    if (!base_va || !base_pa || seg_len < kHostPageSize)
        return false;
    mem_zero(base_va, kHostPageSize);

    constexpr uint32_t kDescOff  = 0x0000u; /* 128 * 16 = 2048 bytes */
    constexpr uint32_t kAvailOff = 0x1000u; /* 4 + 128 * 2 = 260 bytes */
    constexpr uint32_t kUsedOff  = 0x2000u; /* 4 + 128 * 8 = 1028 bytes */

    g_state.vq0.init_ring(
        reinterpret_cast<VRingDesc *>(base_va + kDescOff),
        reinterpret_cast<VRingAvailHdr *>(base_va + kAvailOff),
        reinterpret_cast<VRingUsedHdr *>(base_va + kUsedOff),
        qsize);

    mmio_wr16(g_state.common_cfg, kCommonQueueSize, qsize);
    if (!setup_vq0_msix()) {
        mmio_wr16(g_state.common_cfg, kCommonQueueMsixVec, kVirtioNoMsixVector);
        g_state.msix_active = false;
        g_state.msix_source = -1;
        g_state.msix_vector = kVirtioNoMsixVector;
        g_state.vq0.set_interrupts_enabled(false);
    }

    const uint64_t desc_pa  = base_pa + kDescOff;
    const uint64_t avail_pa = base_pa + kAvailOff;
    const uint64_t used_pa  = base_pa + kUsedOff;
    mmio_wr32(g_state.common_cfg, kCommonQueueDescLo,  static_cast<uint32_t>(desc_pa));
    mmio_wr32(g_state.common_cfg, kCommonQueueDescHi,  static_cast<uint32_t>(desc_pa >> 32));
    mmio_wr32(g_state.common_cfg, kCommonQueueAvailLo, static_cast<uint32_t>(avail_pa));
    mmio_wr32(g_state.common_cfg, kCommonQueueAvailHi, static_cast<uint32_t>(avail_pa >> 32));
    mmio_wr32(g_state.common_cfg, kCommonQueueUsedLo,  static_cast<uint32_t>(used_pa));
    mmio_wr32(g_state.common_cfg, kCommonQueueUsedHi,  static_cast<uint32_t>(used_pa >> 32));

    const uint16_t notify_off = mmio_rd16(g_state.common_cfg, kCommonQueueNotifyOff);
    const uint64_t notify_byte = static_cast<uint64_t>(notify_off) * g_state.notify_mult;
    if (notify_byte + 2ULL > g_state.notify_len)
        return false;
    g_state.vq0_notify = g_state.notify_cfg + notify_byte;

    mmio_wr16(g_state.common_cfg, kCommonQueueEnable, 1u);

    /* Allocate N independent 16 KiB physically contiguous RPC staging + indirect pages. */
    const uint32_t active_slots = (qsize < kRpcSlotCount)
        ? static_cast<uint32_t>(qsize)
        : kRpcSlotCount;
    for (uint32_t i = 0u; i < active_slots; ++i) {
        IOBufferMemoryDescriptor *mem = kpi_IOBufferMemoryDescriptor_withOptions(
            static_cast<IOOptionBits>(kIODirectionInOut) | static_cast<IOOptionBits>(kIOMemoryPhysicallyContiguous),
            kSlotBytes, kHostPageSize);
        if (!mem)
            return false;
        auto *md = reinterpret_cast<IOMemoryDescriptor *>(mem);
        if (kpi_IOGeneralMemoryDescriptor_prepare(md, kIODirectionInOut) != kIOReturnSuccess)
            return false;
        auto *va = static_cast<uint8_t *>(kpi_IOBufferMemoryDescriptor_getBytesNoCopy(mem));
        uint64_t seg = 0ULL;
        const uint64_t pa = kpi_IOGeneralMemoryDescriptor_getPhysicalSegment(md, 0ULL, &seg, 0u);
        if (!va || !pa || seg < kSlotBytes)
            return false;
        mem_zero(va, kSlotBytes);
        g_state.slot_dma[i].mem           = mem;
        g_state.slot_dma[i].va            = va;
        g_state.slot_dma[i].pa            = pa;
        g_state.slot_dma[i].pinned_in_md  = nullptr;
        g_state.slot_dma[i].pinned_out_md = nullptr;
    }

    g_state.pool.init(active_slots, qsize);
    return true;
}

uint64_t deadline_after_us(uint32_t us) noexcept {
    uint64_t now = 0ULL;
    uint64_t delta = 0ULL;
    kpi_clock_get_uptime(&now);
    kpi_nanoseconds_to_absolutetime(static_cast<uint64_t>(us) * 1000ULL, &delta);
    return now + delta;
}

uint32_t append_md_descs(IOMemoryDescriptor *md, uint32_t total_len, bool writable,
                         VRingDesc *table, uint32_t cur, uint32_t cap) noexcept {
    uint64_t offset = 0ULL;
    const uint16_t base_flags = writable ? kVRingDescWrite : 0u;
    while (offset < total_len) {
        if (cur >= cap)
            return 0u;
        uint64_t seg_len = 0ULL;
        const uint64_t pa = kpi_IOGeneralMemoryDescriptor_getPhysicalSegment(md, offset, &seg_len, 0u);
        if (pa == 0ULL || seg_len == 0ULL)
            return 0u;
        const uint64_t remain = total_len - offset;
        if (seg_len > remain)
            seg_len = remain;
        if (seg_len > kMaxSegBytes)
            seg_len = kMaxSegBytes;
        table[cur].addr  = pa;
        table[cur].len   = static_cast<uint32_t>(seg_len);
        table[cur].flags = base_flags;
        table[cur].next  = 0u;
        ++cur;
        offset += seg_len;
    }
    return cur;
}

/* Populate slot staging buffers and descriptor table outside g_state.lock. */
uint32_t build_slot_descs(uint32_t slot_idx,
                          const struct kmtl_req_hdr *req,
                          const void *inline_in, uint32_t inline_in_len,
                          IOMemoryDescriptor *in_md, uint32_t in_md_len,
                          void *inline_out, uint32_t inline_out_cap,
                          IOMemoryDescriptor *out_md, uint32_t out_md_cap) noexcept {
    const SlotDma &sd = g_state.slot_dma[slot_idx];
    auto *req_slot  = reinterpret_cast<struct kmtl_req_hdr *>(sd.va + kReqOff);
    auto *resp_slot = reinterpret_cast<struct kmtl_resp_hdr *>(sd.va + kRespOff);
    auto *in_slot   = sd.va + kInlineInOff;
    auto *table     = reinterpret_cast<VRingDesc *>(sd.va + kIndirectOff);

    mem_copy(req_slot, req, sizeof(*req));
    mem_zero(resp_slot, sizeof(*resp_slot));
    if (inline_in && inline_in_len > 0u)
        mem_copy(in_slot, inline_in, inline_in_len);

    uint32_t nseg = 0u;
    table[nseg++] = {sd.pa + kReqOff, static_cast<uint32_t>(sizeof(*req)), 0u, 0u};

    if (inline_in && inline_in_len > 0u) {
        table[nseg++] = {sd.pa + kInlineInOff, inline_in_len, 0u, 0u};
    } else if (in_md && in_md_len > 0u) {
        nseg = append_md_descs(in_md, in_md_len, false, table, nseg, kIndirectMaxDescs - 2u);
        if (nseg == 0u)
            return 0u;
    }

    table[nseg++] = {sd.pa + kRespOff, static_cast<uint32_t>(sizeof(*resp_slot)), kVRingDescWrite, 0u};

    if (inline_out && inline_out_cap > 0u) {
        table[nseg++] = {sd.pa + kInlineOutOff, inline_out_cap, kVRingDescWrite, 0u};
    } else if (out_md && out_md_cap > 0u) {
        nseg = append_md_descs(out_md, out_md_cap, true, table, nseg, kIndirectMaxDescs);
        if (nseg == 0u)
            return 0u;
    }

    for (uint32_t i = 0u; i + 1u < nseg; ++i) {
        table[i].flags |= kVRingDescNext;
        table[i].next   = static_cast<uint16_t>(i + 1u);
    }
    table[nseg - 1u].next = 0u;
    return nseg;
}

int try_push_slot_chain_locked(uint32_t slot_idx, uint32_t nseg) noexcept {
    const SlotDma &sd = g_state.slot_dma[slot_idx];
    const auto *table = reinterpret_cast<const VRingDesc *>(sd.va + kIndirectOff);

    if (nseg <= kDirectFastThreshold && nseg <= g_state.vq0.num_free)
        return g_state.vq0.push_desc_table(table, nseg);
    if (g_state.indirect && g_state.vq0.num_free >= 1u) {
        const VirtIOChainSeg ind_seg = {
            sd.pa + kIndirectOff,
            static_cast<uint32_t>(nseg * sizeof(VRingDesc)),
            false,
            true,
        };
        return g_state.vq0.push_chain(&ind_seg, 1u);
    }
    if (nseg <= g_state.vq0.num_free)
        return g_state.vq0.push_desc_table(table, nseg);
    return -1;
}

/* Detach and release DMA descriptors from reclaimed quarantined slots outside g_state.lock. */
[[gnu::noinline]] void release_reclaimed_locked(uint32_t reclaimed_mask) noexcept {
    IOMemoryDescriptor *in_mds[kRpcSlotCount]{};
    IOMemoryDescriptor *out_mds[kRpcSlotCount]{};
    bool any = false;

    for (uint32_t i = 0u; i < g_state.pool.slot_count; ++i) {
        if ((reclaimed_mask & (1u << i)) == 0u)
            continue;
        if (g_state.slot_dma[i].pinned_in_md) {
            in_mds[i] = g_state.slot_dma[i].pinned_in_md;
            g_state.slot_dma[i].pinned_in_md = nullptr;
            any = true;
        }
        if (g_state.slot_dma[i].pinned_out_md) {
            out_mds[i] = g_state.slot_dma[i].pinned_out_md;
            g_state.slot_dma[i].pinned_out_md = nullptr;
            any = true;
        }
    }
    if (!any)
        return;

    kpi_IOLockUnlock(g_state.lock);
    for (uint32_t i = 0u; i < kRpcSlotCount; ++i) {
        if (out_mds[i]) {
            kpi_IOGeneralMemoryDescriptor_complete(out_mds[i], kIODirectionIn);
            kpi_OSObject_release(reinterpret_cast<const OSObject *>(out_mds[i]));
        }
        if (in_mds[i]) {
            kpi_IOGeneralMemoryDescriptor_complete(in_mds[i], kIODirectionOut);
            kpi_OSObject_release(reinterpret_cast<const OSObject *>(in_mds[i]));
        }
    }
    kpi_IOLockLock(g_state.lock);
}

void harvest_and_wake_locked() noexcept {
    const RpcHarvestResult res = g_state.pool.harvest(g_state.vq0);
    if (res.unexpected_cnt > 0u) {
        klog("[kido:virtiometal] discarded %u unexpected VQ0 used head(s)\n", res.unexpected_cnt);
    }
    if (res.completed_mask != 0u) {
        if (g_state.msix_active)
            kpi_IOLockWakeup(g_state.lock, &g_state.irq_wait_event, false);
        for (uint32_t i = 0u; i < g_state.pool.slot_count; ++i) {
            if ((res.completed_mask & (1u << i)) != 0u)
                kpi_IOLockWakeup(g_state.lock, &g_state.pool.slots[i], true);
        }
    }
    if (res.reclaimed_mask != 0u)
        kpi_IOLockWakeup(g_state.lock, &g_state.slot_wait_event, false);
    if (res.harvested_cnt > 0u)
        kpi_IOLockWakeup(g_state.lock, &g_state.vq_wait_event, false);
    if (res.reclaimed_mask != 0u)
        release_reclaimed_locked(res.reclaimed_mask);
}

IOReturn execute_rpc(const struct kmtl_req_hdr *req,
                     const void *inline_in, uint32_t inline_in_len,
                     IOMemoryDescriptor **in_md_inout, uint32_t in_md_len,
                     struct kmtl_resp_hdr *resp,
                     void *inline_out, uint32_t inline_out_cap,
                     IOMemoryDescriptor **out_md_inout, uint32_t out_md_cap,
                     uint32_t *returned_extra_out,
                     uint32_t timeout_ms = kRpcTimeoutMs,
                     bool *out_submitted = nullptr) noexcept {
    if (returned_extra_out)
        *returned_extra_out = 0u;
    if (out_submitted)
        *out_submitted = false;
    if (!g_state.online || !g_state.lock || !g_state.vq0_notify || g_state.pool.slot_count == 0u)
        return kIOReturnNotReady;

    const uint32_t eff_timeout_ms = (timeout_ms > 0u) ? timeout_ms : kRpcTimeoutMs;
    const uint64_t rpc_deadline = deadline_after_ms(eff_timeout_ms);
    uint32_t slot_idx = 0u;

    /* Acquire an independent RPC slot under a short critical section. */
    kpi_IOLockLock(g_state.lock);
    for (;;) {
        harvest_and_wake_locked();
        const RpcAllocResult ar = g_state.pool.try_alloc(&slot_idx);
        if (ar == RpcAllocResult::Ok)
            break;
        if (ar == RpcAllocResult::AllQuarantined) {
            kpi_IOLockUnlock(g_state.lock);
            return kIOReturnNotResponding;
        }
        uint64_t now = 0ULL;
        kpi_clock_get_uptime(&now);
        if (now >= rpc_deadline) {
            kpi_IOLockUnlock(g_state.lock);
            return kIOReturnTimeout;
        }
        uint64_t slice = deadline_after_ms(kSleepSliceMs);
        if (slice > rpc_deadline)
            slice = rpc_deadline;
        (void)kpi_IOLockSleepDeadline(g_state.lock, &g_state.slot_wait_event, slice, kThreadUnint);
    }
    kpi_IOLockUnlock(g_state.lock);

    IOMemoryDescriptor *in_md  = in_md_inout  ? *in_md_inout  : nullptr;
    IOMemoryDescriptor *out_md = out_md_inout ? *out_md_inout : nullptr;

    /* Copy payloads and build scatter-gather descriptors outside g_state.lock. */
    const uint32_t nseg = build_slot_descs(slot_idx, req,
                                           inline_in, inline_in_len, in_md, in_md_len,
                                           inline_out, inline_out_cap, out_md, out_md_cap);
    if (nseg == 0u || (!g_state.indirect && nseg > g_state.vq0.size)) {
        kpi_IOLockLock(g_state.lock);
        g_state.pool.cancel_reserved(slot_idx);
        kpi_IOLockWakeup(g_state.lock, &g_state.slot_wait_event, true);
        kpi_IOLockUnlock(g_state.lock);
        return kIOReturnNoResources;
    }

    /* Submit descriptor chain to VQ0 and ring doorbell under short lock. */
    kpi_IOLockLock(g_state.lock);
    int head = -1;
    for (;;) {
        head = try_push_slot_chain_locked(slot_idx, nseg);
        if (head >= 0)
            break;
        harvest_and_wake_locked();
        head = try_push_slot_chain_locked(slot_idx, nseg);
        if (head >= 0)
            break;
        if (g_state.pool.all_quarantined()) {
            g_state.pool.cancel_reserved(slot_idx);
            kpi_IOLockWakeup(g_state.lock, &g_state.slot_wait_event, false);
            kpi_IOLockUnlock(g_state.lock);
            return kIOReturnNotResponding;
        }
        uint64_t now = 0ULL;
        kpi_clock_get_uptime(&now);
        if (now >= rpc_deadline) {
            g_state.pool.cancel_reserved(slot_idx);
            kpi_IOLockWakeup(g_state.lock, &g_state.slot_wait_event, true);
            kpi_IOLockUnlock(g_state.lock);
            return kIOReturnTimeout;
        }
        uint64_t slice = deadline_after_ms(kSleepSliceMs);
        if (slice > rpc_deadline)
            slice = rpc_deadline;
        (void)kpi_IOLockSleepDeadline(g_state.lock, &g_state.vq_wait_event, slice, kThreadUnint);
    }

    if (!g_state.pool.bind_in_flight(slot_idx, static_cast<uint16_t>(head), req->opcode, req->client_id)) {
        g_state.vq0.free_chain(static_cast<uint16_t>(head));
        g_state.pool.cancel_reserved(slot_idx);
        kpi_IOLockWakeup(g_state.lock, &g_state.slot_wait_event, true);
        kpi_IOLockUnlock(g_state.lock);
        return kIOReturnIOError;
    }

    if (out_submitted)
        *out_submitted = true;
    mmio_wr16(g_state.vq0_notify, 0u, kCmdQueueIndex);

    /* Short adaptive lockless spin (25 us with MSI-X, 200 us in poll fallback). */
    RpcSlotMeta &slot = g_state.pool.slots[slot_idx];
    const uint32_t spin_us = g_state.msix_active ? kMsixSpinBudgetUs : kSpinBudgetUs;
    const uint64_t spin_deadline = deadline_after_us(spin_us);
    uint32_t spin_iters = 0u;

    while (slot.state == kSlotInFlight && spin_iters < kSpinMaxIters) {
        uint64_t now = 0ULL;
        kpi_clock_get_uptime(&now);
        if (now >= spin_deadline)
            break;

        kpi_IOLockUnlock(g_state.lock);
        while (__atomic_load_n(&slot.state, __ATOMIC_ACQUIRE) == kSlotInFlight &&
               spin_iters < kSpinMaxIters) {
            if (__atomic_load_n(&g_state.vq0.used->idx, __ATOMIC_ACQUIRE) !=
                __atomic_load_n(&g_state.vq0.last_used, __ATOMIC_RELAXED)) {
                break;
            }
            ++spin_iters;
            if ((spin_iters & 15u) == 0u) {
                kpi_clock_get_uptime(&now);
                if (now >= spin_deadline)
                    break;
            }
#if defined(__aarch64__)
            __asm__ volatile("yield" ::: "memory");
#endif
        }
        kpi_IOLockLock(g_state.lock);
        harvest_and_wake_locked();
    }

    /* Sleep driven by MSI-X ISR wakeup (or bounded 1 ms poll slice if MSI-X unavailable). */
    void *const wait_chan = g_state.msix_active
        ? static_cast<void *>(&g_state.irq_wait_event)
        : static_cast<void *>(&slot);
    const uint32_t sleep_slice_ms = g_state.msix_active ? kIrqSafetySliceMs : kSleepSliceMs;
    while (slot.state == kSlotInFlight) {
        harvest_and_wake_locked();
        if (slot.state != kSlotInFlight)
            break;
        uint64_t now = 0ULL;
        kpi_clock_get_uptime(&now);
        if (now >= rpc_deadline)
            break;
        uint64_t slice = deadline_after_ms(sleep_slice_ms);
        if (slice > rpc_deadline)
            slice = rpc_deadline;
        (void)kpi_IOLockSleepDeadline(g_state.lock, wait_chan, slice, kThreadUnint);
    }

    if (g_state.msix_active &&
        __atomic_load_n(&g_state.msix_irq_count, __ATOMIC_RELAXED) > 0ULL &&
        __atomic_load_n(&g_state.msix_logged_hit, __ATOMIC_RELAXED) == 0u) {
        uint32_t expected = 0u;
        if (__atomic_compare_exchange_n(&g_state.msix_logged_hit, &expected, 1u,
                                        false, __ATOMIC_ACQ_REL, __ATOMIC_RELAXED)) {
            klog("[kido:virtiometal] MSI-X completion interrupt active (src=%d vec=%u irqs=%llu)\n",
                 g_state.msix_source,
                 static_cast<unsigned>(g_state.msix_vector),
                 static_cast<unsigned long long>(
                     __atomic_load_n(&g_state.msix_irq_count, __ATOMIC_RELAXED)));
        }
    }

    if (slot.state == kSlotCompleted) {
        const uint32_t used_len = slot.used_len;
        const SlotDma &sd = g_state.slot_dma[slot_idx];
        __atomic_thread_fence(__ATOMIC_ACQUIRE);

        const uint32_t out_cap_effective = inline_out ? inline_out_cap : (out_md ? out_md_cap : 0u);
        uint32_t validated_extra = 0u;
        IOReturn rc = kIOReturnIOError;
        if (used_len >= sizeof(struct kmtl_resp_hdr)) {
            mem_copy(resp, sd.va + kRespOff, sizeof(*resp));
            if (kmtl_validate_rpc_reply_len(used_len, resp->extra_len, out_cap_effective, &validated_extra)) {
                if (inline_out && validated_extra > 0u)
                    mem_copy(inline_out, sd.va + kInlineOutOff, validated_extra);
                rc = kIOReturnSuccess;
            } else {
                mem_zero(resp, sizeof(*resp));
            }
        }
        if (returned_extra_out)
            *returned_extra_out = (rc == kIOReturnSuccess) ? validated_extra : 0u;
        g_state.pool.finish_completed(slot_idx);
        kpi_IOLockWakeup(g_state.lock, &g_state.slot_wait_event, true);
        kpi_IOLockUnlock(g_state.lock);
        return rc;
    }

    /*
     * Timeout quarantine: leave descriptor head, slot staging page, and any
     * external DMA descriptors pinned until the device returns this head in
     * the used ring. Never reuse timed-out buffers while in flight.
     */
    const uint16_t q_head = slot.head;
    (void)g_state.pool.quarantine(slot_idx);
    if (in_md_inout && *in_md_inout) {
        g_state.slot_dma[slot_idx].pinned_in_md = *in_md_inout;
        *in_md_inout = nullptr;
    }
    if (out_md_inout && *out_md_inout) {
        g_state.slot_dma[slot_idx].pinned_out_md = *out_md_inout;
        *out_md_inout = nullptr;
    }
    const uint32_t q_cnt       = g_state.pool.quarantined_count;
    const uint32_t total_slots = g_state.pool.slot_count;
    if (g_state.pool.all_quarantined()) {
        kpi_IOLockWakeup(g_state.lock, &g_state.slot_wait_event, false);
        kpi_IOLockWakeup(g_state.lock, &g_state.vq_wait_event, false);
    }
    kpi_IOLockUnlock(g_state.lock);

    klog("[kido:virtiometal] RPC timeout opcode=%u cid=%u slot=%u head=%u quarantined=%u/%u\n",
         req->opcode, req->client_id, slot_idx, static_cast<unsigned>(q_head), q_cnt, total_slots);
    return kIOReturnTimeout;
}

} // namespace

bool attach_pci_device(IOPCIDevice *matched_pci) noexcept {
    if (g_state.online)
        return true;

    IOPCIDevice *pci = matched_pci;
    if (pci) {
        kpi_OSObject_retain(reinterpret_cast<const OSObject *>(pci));
    } else {
        pci = find_virtiometal_pci();
    }
    if (!pci) {
        klog("[kido:virtiometal] PCI device 1af4:1090 not found\n");
        return false;
    }

    kpi_IOPCIDevice_setBusMasterEnable(pci, true);
    kpi_IOPCIDevice_setMemoryEnable(pci, true);

    CapWindow w_common{}, w_notify{}, w_isr{}, w_device{};
    ShmCapWindow w_shm{};
    uint32_t notify_mult = kFallbackNotifyMult;

    const uint16_t pci_status = kpi_IOPCIDevice_configRead16(pci, kPciStatusReg);
    if ((pci_status & kPciStatusCapList) != 0u) {
        uint8_t cap = static_cast<uint8_t>(kpi_IOPCIDevice_configRead8(pci, kPciCapPtr) & 0xfcu);
        for (uint32_t guard = 0; cap >= 0x40u && guard < 48u; ++guard) {
            const uint8_t cap_id   = kpi_IOPCIDevice_configRead8(pci, cap);
            const uint8_t cap_next = static_cast<uint8_t>(kpi_IOPCIDevice_configRead8(pci, static_cast<uint8_t>(cap + 1u)) & 0xfcu);
            if (cap_id == kPciCapIdVendor) {
                const uint8_t cfg_type = kpi_IOPCIDevice_configRead8(pci, static_cast<uint8_t>(cap + 3u));
                const uint8_t bar      = kpi_IOPCIDevice_configRead8(pci, static_cast<uint8_t>(cap + 4u));
                const uint32_t off     = kpi_IOPCIDevice_configRead32(pci, static_cast<uint8_t>(cap + 8u));
                const uint32_t len     = kpi_IOPCIDevice_configRead32(pci, static_cast<uint8_t>(cap + 12u));
                if (cfg_type == kVirtioCapCommonCfg && !w_common.present) {
                    w_common = {true, bar, off, len};
                } else if (cfg_type == kVirtioCapNotifyCfg && !w_notify.present) {
                    w_notify    = {true, bar, off, len};
                    notify_mult = kpi_IOPCIDevice_configRead32(pci, static_cast<uint8_t>(cap + 16u));
                } else if (cfg_type == kVirtioCapIsrCfg && !w_isr.present) {
                    w_isr = {true, bar, off, len};
                } else if (cfg_type == kVirtioCapDeviceCfg && !w_device.present) {
                    w_device = {true, bar, off, len};
                } else if (cfg_type == kVirtioCapSharedMemCfg) {
                    const uint8_t shmid = kpi_IOPCIDevice_configRead8(pci, static_cast<uint8_t>(cap + 5u));
                    if (shmid == KMTL_SHM_REGION_ID && !w_shm.present) {
                        const uint64_t off_hi = kpi_IOPCIDevice_configRead32(pci, static_cast<uint8_t>(cap + 16u));
                        const uint64_t len_hi = kpi_IOPCIDevice_configRead32(pci, static_cast<uint8_t>(cap + 20u));
                        w_shm = {true, bar, off | (off_hi << 32), len | (len_hi << 32)};
                    }
                }
            }
            if (cap_next == cap)
                break;
            cap = cap_next;
        }
    }

    /* Fall back to standard Kido vma2 BAR0 16 KiB offsets if capabilities omitted. */
    if (!w_common.present) w_common = {true, 0u, kFallbackCommonOff, 0x4000u};
    if (!w_notify.present) w_notify = {true, 0u, kFallbackNotifyOff, 0x4000u};
    if (!w_isr.present)    w_isr    = {true, 0u, kFallbackIsrOff,    0x4000u};
    if (!w_device.present) w_device = {true, 0u, kFallbackDeviceOff, 0x4000u};

    const uint8_t cfg_bar_reg = static_cast<uint8_t>(kPciBar0Reg + w_common.bar * 4u);
    IOMemoryMap *bar0_map = kpi_IOPCIDevice_mapDeviceMemoryWithRegister(pci, cfg_bar_reg, 0u);
    if (!bar0_map) {
        uint64_t bar0_pa = 0ULL;
        uint64_t bar0_sz = 0ULL;
        if (read_bar64_config(pci, cfg_bar_reg, &bar0_pa, &bar0_sz)) {
            IOMemoryDescriptor *md = kpi_IOMemoryDescriptor_withPhysicalAddress(bar0_pa, bar0_sz, kIODirectionInOut);
            if (md) {
                bar0_map = kpi_IOMemoryDescriptor_map(md, kIOMapAnywhere);
                kpi_OSObject_release(reinterpret_cast<const OSObject *>(md));
            }
        }
    }
    if (!bar0_map) {
        klog("[kido:virtiometal] failed to map BAR%u\n", static_cast<unsigned>(w_common.bar));
        return false;
    }

    const uint64_t bar0_va  = kpi_IOMemoryMap_getVirtualAddress(bar0_map);
    const uint64_t bar0_len = kpi_IOMemoryMap_getLength(bar0_map);
    if (!bar0_va || w_common.off + kCommonCfgMinLen > bar0_len ||
        w_notify.off + 4u > bar0_len || w_device.off + KMTL_DEV_CFG_V1_LEN > bar0_len) {
        klog("[kido:virtiometal] BAR0 too small (va=0x%llx len=0x%llx)\n",
             static_cast<unsigned long long>(bar0_va), static_cast<unsigned long long>(bar0_len));
        return false;
    }

    g_state.pci            = pci;
    g_state.bar0_map       = bar0_map;
    g_state.common_cfg     = reinterpret_cast<volatile uint8_t *>(bar0_va + w_common.off);
    g_state.notify_cfg     = reinterpret_cast<volatile uint8_t *>(bar0_va + w_notify.off);
    g_state.isr_cfg        = reinterpret_cast<volatile uint8_t *>(bar0_va + w_isr.off);
    g_state.device_cfg     = reinterpret_cast<volatile uint8_t *>(bar0_va + w_device.off);
    g_state.device_cfg_len = w_device.len;
    g_state.notify_mult    = notify_mult;
    g_state.notify_len     = w_notify.len;

    /* Resolve BAR4 shared memory physical aperture without mapping all 256 MiB into kernel VA. */
    const uint8_t shm_bar = w_shm.present ? w_shm.bar : 4u;
    const uint8_t shm_reg = static_cast<uint8_t>(kPciBar0Reg + shm_bar * 4u);
    uint64_t shm_base = 0ULL;
    uint64_t shm_bar_len = 0ULL;
    if (IOMemoryDescriptor *dm = kpi_IOPCIDevice_getDeviceMemoryWithRegister(pci, shm_reg)) {
        shm_base    = kpi_IOMemoryDescriptor_getPhysicalAddress(dm);
        shm_bar_len = kpi_IOMemoryDescriptor_getLength(dm);
    }
    if (shm_base == 0ULL || shm_bar_len == 0ULL) {
        (void)read_bar64_config(pci, shm_reg, &shm_base, &shm_bar_len);
    }
    if (shm_base != 0ULL && shm_bar_len != 0ULL) {
        const uint64_t cap_off = w_shm.present ? w_shm.off : 0ULL;
        const uint64_t cap_len = (w_shm.present && w_shm.len > 0ULL && w_shm.len <= shm_bar_len)
            ? w_shm.len : shm_bar_len;
        if (cap_off < shm_bar_len && cap_len <= shm_bar_len - cap_off) {
            g_state.shm_phys_addr = shm_base + cap_off;
            g_state.shm_size      = cap_len;
        }
    }

    /* VIRTIO 1.1 section 3.1.1 initialization handshake. */
    mmio_wr8(g_state.common_cfg, kCommonDeviceStatus, 0u);
    for (uint32_t ms = 0; mmio_rd8(g_state.common_cfg, kCommonDeviceStatus) != 0u && ms < 500u; ++ms)
        kpi_IOSleep(1u);

    mmio_wr8(g_state.common_cfg, kCommonDeviceStatus, kVirtioStatusAck);
    mmio_wr8(g_state.common_cfg, kCommonDeviceStatus, kVirtioStatusAck | kVirtioStatusDriver);

    mmio_wr32(g_state.common_cfg, kCommonDevFeatSel, 0u);
    const uint32_t dev_f0 = mmio_rd32(g_state.common_cfg, kCommonDevFeat);
    mmio_wr32(g_state.common_cfg, kCommonDevFeatSel, 1u);
    const uint32_t dev_f1 = mmio_rd32(g_state.common_cfg, kCommonDevFeat);

    const uint32_t drv_f0 = dev_f0 & kVirtioFeatRingIndirect;
    const uint32_t drv_f1 = dev_f1 & kVirtioFeatVersion1Hi;
    g_state.indirect = (drv_f0 & kVirtioFeatRingIndirect) != 0u;

    mmio_wr32(g_state.common_cfg, kCommonDrvFeatSel, 0u);
    mmio_wr32(g_state.common_cfg, kCommonDrvFeat, drv_f0);
    mmio_wr32(g_state.common_cfg, kCommonDrvFeatSel, 1u);
    mmio_wr32(g_state.common_cfg, kCommonDrvFeat, drv_f1);

    mmio_wr8(g_state.common_cfg, kCommonDeviceStatus,
             kVirtioStatusAck | kVirtioStatusDriver | kVirtioStatusFeaturesOk);
    if ((mmio_rd8(g_state.common_cfg, kCommonDeviceStatus) & kVirtioStatusFeaturesOk) == 0u) {
        klog("[kido:virtiometal] FEATURES_OK rejected\n");
        return false;
    }

    if (!read_device_config()) {
        klog("[kido:virtiometal] invalid KMTL device config magic=0x%x ver=%u\n",
             g_state.cfg.magic, g_state.cfg.version);
        return false;
    }

    g_state.lock = kpi_IOLockAlloc();
    if (!g_state.lock)
        return false;

    if (!setup_vq0()) {
        klog("[kido:virtiometal] failed to initialize VQ0\n");
        return false;
    }

    mmio_wr8(g_state.common_cfg, kCommonDeviceStatus,
             kVirtioStatusAck | kVirtioStatusDriver | kVirtioStatusFeaturesOk | kVirtioStatusDriverOk);
    g_state.online = true;

    klog("[kido:virtiometal] attached 1af4:1090 flags=0x%x shm=0x%llx (%llu MiB) vq0=%u slots=%u indirect=%u msix=%s(src=%d,vec=%u)\n",
         g_state.cfg.flags,
         static_cast<unsigned long long>(g_state.shm_phys_addr),
         static_cast<unsigned long long>(g_state.shm_size >> 20),
         static_cast<unsigned>(g_state.vq0.size),
         g_state.pool.slot_count,
         g_state.indirect ? 1u : 0u,
         g_state.msix_active ? "on" : "off",
         g_state.msix_source,
         static_cast<unsigned>(g_state.msix_vector));
    return true;
}

bool msix_enabled() noexcept { return g_state.msix_active; }
uint64_t msix_irq_count() noexcept {
    return __atomic_load_n(&g_state.msix_irq_count, __ATOMIC_RELAXED);
}

bool is_online() noexcept { return g_state.online; }
IOPCIDevice *pci_device() noexcept { return g_state.pci; }
uint64_t shm_phys() noexcept { return g_state.shm_phys_addr; }
uint64_t shm_length() noexcept { return g_state.shm_size; }
const struct kmtl_device_config &device_config() noexcept { return g_state.cfg; }

uint32_t alloc_client_id() noexcept {
    return __atomic_fetch_add(&g_state.next_cid, 1u, __ATOMIC_RELAXED);
}

uint64_t topology_epoch() noexcept { return g_state.cfg.topology_epoch; }
uint32_t active_devices() noexcept { return g_state.cfg.active_devices ? g_state.cfg.active_devices : 1u; }

int32_t submit_rpc_timeout(const struct kmtl_req_hdr *req,
                           const void *in_kernel_buf, uint32_t in_len,
                           struct kmtl_resp_hdr *resp,
                           void *out_kernel_buf, uint32_t out_cap,
                           uint32_t timeout_ms,
                           bool *out_submitted) noexcept {
    if (out_submitted)
        *out_submitted = false;
    if (!g_state.online || !g_state.lock || !req || !resp)
        return kIOReturnNotReady;

    IOBufferMemoryDescriptor *out_buf_md = nullptr;
    IOMemoryDescriptor *in_md = nullptr;
    IOMemoryDescriptor *out_md = nullptr;
    const void *inline_in = nullptr;
    uint32_t inline_in_len = 0u;
    void *inline_out = nullptr;
    uint32_t inline_out_cap = 0u;

    if (in_kernel_buf && in_len > 0u) {
        if (in_len <= kMaxInlineInBytes) {
            inline_in     = in_kernel_buf;
            inline_in_len = in_len;
        } else {
            auto *in_buf_md = kpi_IOBufferMemoryDescriptor_withOptions(kIODirectionOut, in_len, kHostPageSize);
            if (!in_buf_md)
                return kIOReturnNoMemory;
            in_md = reinterpret_cast<IOMemoryDescriptor *>(in_buf_md);
            if (kpi_IOGeneralMemoryDescriptor_prepare(in_md, kIODirectionOut) != kIOReturnSuccess) {
                kpi_OSObject_release(reinterpret_cast<const OSObject *>(in_md));
                return kIOReturnVMError;
            }
            mem_copy(kpi_IOBufferMemoryDescriptor_getBytesNoCopy(in_buf_md), in_kernel_buf, in_len);
        }
    }

    if (out_kernel_buf && out_cap > 0u) {
        if (out_cap <= kMaxInlineOutBytes) {
            inline_out     = out_kernel_buf;
            inline_out_cap = out_cap;
        } else {
            out_buf_md = kpi_IOBufferMemoryDescriptor_withOptions(kIODirectionIn, out_cap, kHostPageSize);
            if (!out_buf_md) {
                if (in_md) {
                    kpi_IOGeneralMemoryDescriptor_complete(in_md, kIODirectionOut);
                    kpi_OSObject_release(reinterpret_cast<const OSObject *>(in_md));
                }
                return kIOReturnNoMemory;
            }
            out_md = reinterpret_cast<IOMemoryDescriptor *>(out_buf_md);
            if (kpi_IOGeneralMemoryDescriptor_prepare(out_md, kIODirectionIn) != kIOReturnSuccess) {
                kpi_OSObject_release(reinterpret_cast<const OSObject *>(out_md));
                if (in_md) {
                    kpi_IOGeneralMemoryDescriptor_complete(in_md, kIODirectionOut);
                    kpi_OSObject_release(reinterpret_cast<const OSObject *>(in_md));
                }
                return kIOReturnVMError;
            }
        }
    }

    uint32_t returned_extra = 0u;
    const IOReturn rc = execute_rpc(req, inline_in, inline_in_len, &in_md, in_md ? in_len : 0u,
                                    resp, inline_out, inline_out_cap, &out_md, out_md ? out_cap : 0u,
                                    &returned_extra, timeout_ms, out_submitted);

    if (out_md) {
        if (rc == kIOReturnSuccess && returned_extra > 0u) {
            mem_copy(out_kernel_buf, kpi_IOBufferMemoryDescriptor_getBytesNoCopy(out_buf_md), returned_extra);
        }
        kpi_IOGeneralMemoryDescriptor_complete(out_md, kIODirectionIn);
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(out_md));
    }
    if (in_md) {
        kpi_IOGeneralMemoryDescriptor_complete(in_md, kIODirectionOut);
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(in_md));
    }
    return rc;
}

int32_t submit_rpc(const struct kmtl_req_hdr *req,
                   const void *in_kernel_buf, uint32_t in_len,
                   struct kmtl_resp_hdr *resp,
                   void *out_kernel_buf, uint32_t out_cap,
                   bool *out_submitted) noexcept {
    return submit_rpc_timeout(req, in_kernel_buf, in_len, resp, out_kernel_buf, out_cap,
                              kRpcTimeoutMs, out_submitted);
}

int32_t submit_rpc_user(const struct kmtl_req_hdr *req,
                        uint64_t in_user_ptr, uint32_t in_len,
                        struct kmtl_resp_hdr *resp,
                        uint64_t out_user_ptr, uint32_t out_cap,
                        bool *out_submitted) noexcept {
    if (out_submitted)
        *out_submitted = false;
    if (!g_state.online || !g_state.lock || !req || !resp)
        return kIOReturnNotReady;

    constexpr uint32_t kStackInlineCap = 256u;
    uint8_t small_in[kStackInlineCap];
    uint8_t small_out[kStackInlineCap];
    uint8_t *heap_in = nullptr;
    uint8_t *heap_out = nullptr;
    const void *inline_in = nullptr;
    uint32_t inline_in_len = 0u;
    void *inline_out = nullptr;
    uint32_t inline_out_cap = 0u;
    IOMemoryDescriptor *in_md = nullptr;
    IOMemoryDescriptor *out_md = nullptr;

    task_t task = kpi_current_task();

    if (in_len > 0u) {
        if (in_len <= kMaxInlineInBytes) {
            uint8_t *dst = small_in;
            if (in_len > kStackInlineCap) {
                heap_in = static_cast<uint8_t *>(kpi_IOMallocData(in_len));
                if (!heap_in)
                    return kIOReturnNoMemory;
                dst = heap_in;
            }
            if (kpi_copyin(in_user_ptr, dst, in_len) != 0) {
                if (heap_in)
                    kpi_IOFreeData(heap_in, in_len);
                return kIOReturnVMError;
            }
            inline_in     = dst;
            inline_in_len = in_len;
        } else {
            in_md = kpi_IOMemoryDescriptor_withAddressRange(in_user_ptr, in_len, kIODirectionOut, task);
            if (!in_md)
                return kIOReturnVMError;
            if (kpi_IOGeneralMemoryDescriptor_prepare(in_md, kIODirectionOut) != kIOReturnSuccess) {
                kpi_OSObject_release(reinterpret_cast<const OSObject *>(in_md));
                return kIOReturnVMError;
            }
        }
    }

    if (out_cap > 0u) {
        if (out_cap <= kMaxInlineOutBytes) {
            uint8_t *dst = small_out;
            if (out_cap > kStackInlineCap) {
                heap_out = static_cast<uint8_t *>(kpi_IOMallocData(out_cap));
                if (!heap_out) {
                    if (heap_in) kpi_IOFreeData(heap_in, in_len);
                    if (in_md) {
                        kpi_IOGeneralMemoryDescriptor_complete(in_md, kIODirectionOut);
                        kpi_OSObject_release(reinterpret_cast<const OSObject *>(in_md));
                    }
                    return kIOReturnNoMemory;
                }
                dst = heap_out;
            }
            inline_out     = dst;
            inline_out_cap = out_cap;
        } else {
            out_md = kpi_IOMemoryDescriptor_withAddressRange(out_user_ptr, out_cap, kIODirectionIn, task);
            if (!out_md) {
                if (heap_in) kpi_IOFreeData(heap_in, in_len);
                if (in_md) {
                    kpi_IOGeneralMemoryDescriptor_complete(in_md, kIODirectionOut);
                    kpi_OSObject_release(reinterpret_cast<const OSObject *>(in_md));
                }
                return kIOReturnVMError;
            }
            if (kpi_IOGeneralMemoryDescriptor_prepare(out_md, kIODirectionIn) != kIOReturnSuccess) {
                kpi_OSObject_release(reinterpret_cast<const OSObject *>(out_md));
                if (heap_in) kpi_IOFreeData(heap_in, in_len);
                if (in_md) {
                    kpi_IOGeneralMemoryDescriptor_complete(in_md, kIODirectionOut);
                    kpi_OSObject_release(reinterpret_cast<const OSObject *>(in_md));
                }
                return kIOReturnVMError;
            }
        }
    }

    uint32_t returned_extra = 0u;
    IOReturn rc = execute_rpc(req, inline_in, inline_in_len, &in_md, in_md ? in_len : 0u,
                              resp, inline_out, inline_out_cap, &out_md, out_md ? out_cap : 0u,
                              &returned_extra, kRpcTimeoutMs, out_submitted);

    if (rc == kIOReturnSuccess && inline_out && returned_extra > 0u) {
        if (kpi_copyout(inline_out, out_user_ptr, returned_extra) != 0)
            rc = kIOReturnVMError;
    }

    if (heap_out)
        kpi_IOFreeData(heap_out, out_cap);
    if (heap_in)
        kpi_IOFreeData(heap_in, in_len);
    if (out_md) {
        kpi_IOGeneralMemoryDescriptor_complete(out_md, kIODirectionIn);
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(out_md));
    }
    if (in_md) {
        kpi_IOGeneralMemoryDescriptor_complete(in_md, kIODirectionOut);
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(in_md));
    }
    return rc;
}

} // namespace kido_vma2::transport
