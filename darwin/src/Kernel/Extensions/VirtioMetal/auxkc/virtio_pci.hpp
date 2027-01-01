/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#include <stddef.h>
#include <stdint.h>

#include "../kmtl_proto.h"

#ifndef KIDO_VMA2_HOST_TEST
#include "kido_auxkc_kpi.hpp"
#endif

namespace kido_vma2 {

/* Standard VirtIO 1.1 modern PCI capability & status constants. */
inline constexpr uint8_t  kPciCapPtr            = 0x34u;
inline constexpr uint8_t  kPciCapIdVendor       = 0x09u;
inline constexpr uint8_t  kPciBar0Reg           = 0x10u;
inline constexpr uint8_t  kPciBar4Reg           = 0x20u;
inline constexpr uint8_t  kPciCmdReg            = 0x04u;
inline constexpr uint8_t  kPciStatusReg         = 0x06u;
inline constexpr uint16_t kPciStatusCapList     = 0x0010u;

inline constexpr uint8_t kVirtioCapCommonCfg    = 1u;
inline constexpr uint8_t kVirtioCapNotifyCfg    = 2u;
inline constexpr uint8_t kVirtioCapIsrCfg       = 3u;
inline constexpr uint8_t kVirtioCapDeviceCfg    = 4u;
inline constexpr uint8_t kVirtioCapSharedMemCfg = 8u;

inline constexpr uint8_t kVirtioStatusAck        = 1u;
inline constexpr uint8_t kVirtioStatusDriver     = 2u;
inline constexpr uint8_t kVirtioStatusDriverOk   = 4u;
inline constexpr uint8_t kVirtioStatusFeaturesOk = 8u;
inline constexpr uint8_t kVirtioStatusNeedsReset = 64u;
inline constexpr uint8_t kVirtioStatusFailed     = 128u;

inline constexpr uint32_t kVirtioFeatRingIndirect = 1u << 28;
inline constexpr uint32_t kVirtioFeatVersion1Hi   = 1u << 0; /* bit 32 */

/* Fallback 16 KiB BAR0 offsets used by Kido vma2 VirtIO-PCI modern layout. */
inline constexpr uint32_t kFallbackCommonOff    = 0x0000u;
inline constexpr uint32_t kFallbackNotifyOff    = 0x4000u;
inline constexpr uint32_t kFallbackIsrOff       = 0x8000u;
inline constexpr uint32_t kFallbackDeviceOff    = 0xc000u;
inline constexpr uint32_t kFallbackNotifyMult   = 4u;

/* Common configuration register offsets (VIRTIO 1.1 section 4.1.4.3). */
inline constexpr uint32_t kCommonDevFeatSel     = 0u;
inline constexpr uint32_t kCommonDevFeat        = 4u;
inline constexpr uint32_t kCommonDrvFeatSel     = 8u;
inline constexpr uint32_t kCommonDrvFeat        = 12u;
inline constexpr uint32_t kCommonMsixConfig     = 16u;
inline constexpr uint32_t kCommonNumQueues      = 18u;
inline constexpr uint32_t kCommonDeviceStatus   = 20u;
inline constexpr uint32_t kCommonQueueSelect    = 22u;
inline constexpr uint32_t kCommonQueueSize      = 24u;
inline constexpr uint32_t kCommonQueueMsixVec   = 26u;
inline constexpr uint32_t kCommonQueueEnable    = 28u;
inline constexpr uint32_t kCommonQueueNotifyOff = 30u;
inline constexpr uint32_t kCommonQueueDescLo    = 32u;
inline constexpr uint32_t kCommonQueueDescHi    = 36u;
inline constexpr uint32_t kCommonQueueAvailLo   = 40u;
inline constexpr uint32_t kCommonQueueAvailHi   = 44u;
inline constexpr uint32_t kCommonQueueUsedLo    = 48u;
inline constexpr uint32_t kCommonQueueUsedHi    = 52u;
inline constexpr uint32_t kCommonCfgMinLen      = 56u;

inline constexpr uint16_t kVirtioNoMsixVector   = 0xffffu;

/* Split virtqueue wire structures (VIRTIO 1.1 section 2.7). */
inline constexpr uint16_t kVRingDescNext        = 1u;
inline constexpr uint16_t kVRingDescWrite       = 2u;
inline constexpr uint16_t kVRingDescIndirect    = 4u;
inline constexpr uint16_t kVRingAvailNoIrq      = 1u;

struct VRingDesc {
    uint64_t addr;
    uint32_t len;
    uint16_t flags;
    uint16_t next;
};
static_assert(sizeof(VRingDesc) == 16u);

struct VRingAvailHdr {
    uint16_t flags;
    uint16_t idx;
};
static_assert(sizeof(VRingAvailHdr) == 4u);

struct VRingUsedHdr {
    uint16_t flags;
    uint16_t idx;
};
static_assert(sizeof(VRingUsedHdr) == 4u);

struct VRingUsedElem {
    uint32_t id;
    uint32_t len;
};
static_assert(sizeof(VRingUsedElem) == 8u);

struct VirtIOChainSeg {
    uint64_t phys_addr;
    uint32_t len;
    bool     device_writable;
    bool     indirect;
};

/*
 * Single-register non-writeback MMIO primitives for ARM64 hypervisors.
 * Prevents -Os/-O2 from emitting writeback or paired loads/stores (ISV=0).
 */
inline uint8_t mmio_rd8(volatile uint8_t *base, uint32_t off) noexcept {
    volatile uint8_t *p = base + off;
#if defined(__aarch64__) && !defined(KIDO_VMA2_HOST_TEST)
    uint32_t v;
    __asm__ volatile("ldrb %w0, [%1]\ndmb ld" : "=r"(v) : "r"(p) : "memory");
    return static_cast<uint8_t>(v);
#else
    return *p;
#endif
}

inline uint16_t mmio_rd16(volatile uint8_t *base, uint32_t off) noexcept {
    volatile uint16_t *p = reinterpret_cast<volatile uint16_t *>(base + off);
#if defined(__aarch64__) && !defined(KIDO_VMA2_HOST_TEST)
    uint32_t v;
    __asm__ volatile("ldrh %w0, [%1]\ndmb ld" : "=r"(v) : "r"(p) : "memory");
    return static_cast<uint16_t>(v);
#else
    return *p;
#endif
}

inline uint32_t mmio_rd32(volatile uint8_t *base, uint32_t off) noexcept {
    volatile uint32_t *p = reinterpret_cast<volatile uint32_t *>(base + off);
#if defined(__aarch64__) && !defined(KIDO_VMA2_HOST_TEST)
    uint32_t v;
    __asm__ volatile("ldr %w0, [%1]\ndmb ld" : "=r"(v) : "r"(p) : "memory");
    return v;
#else
    return *p;
#endif
}

inline uint64_t mmio_rd64_lo_hi(volatile uint8_t *base, uint32_t off) noexcept {
    const uint64_t lo = mmio_rd32(base, off);
    const uint64_t hi = mmio_rd32(base, off + 4u);
    return lo | (hi << 32);
}

inline void mmio_wr8(volatile uint8_t *base, uint32_t off, uint8_t val) noexcept {
    volatile uint8_t *p = base + off;
#if defined(__aarch64__) && !defined(KIDO_VMA2_HOST_TEST)
    __asm__ volatile("dmb st\nstrb %w0, [%1]\ndsb sy"
                     :: "r"(static_cast<uint32_t>(val)), "r"(p) : "memory");
#else
    *p = val;
#endif
}

inline void mmio_wr16(volatile uint8_t *base, uint32_t off, uint16_t val) noexcept {
    volatile uint16_t *p = reinterpret_cast<volatile uint16_t *>(base + off);
#if defined(__aarch64__) && !defined(KIDO_VMA2_HOST_TEST)
    __asm__ volatile("dmb st\nstrh %w0, [%1]\ndsb sy"
                     :: "r"(static_cast<uint32_t>(val)), "r"(p) : "memory");
#else
    *p = val;
#endif
}

inline void mmio_wr32(volatile uint8_t *base, uint32_t off, uint32_t val) noexcept {
    volatile uint32_t *p = reinterpret_cast<volatile uint32_t *>(base + off);
#if defined(__aarch64__) && !defined(KIDO_VMA2_HOST_TEST)
    __asm__ volatile("dmb st\nstr %w0, [%1]\ndsb sy" :: "r"(val), "r"(p) : "memory");
#else
    *p = val;
#endif
}

/* Pure split-virtqueue ring state (shared by freestanding driver and host tests). */
struct SplitVirtQueue {
    VRingDesc      *desc       = nullptr;
    VRingAvailHdr  *avail      = nullptr;
    VRingUsedHdr   *used       = nullptr;
    uint16_t        size       = 0u;
    uint16_t        free_head  = 0u;
    uint16_t        num_free   = 0u;
    uint16_t        avail_idx  = 0u;
    uint16_t        last_used  = 0u;

    void init_ring(VRingDesc *d, VRingAvailHdr *a, VRingUsedHdr *u, uint16_t qsize) noexcept {
        desc      = d;
        avail     = a;
        used      = u;
        size      = qsize;
        free_head = 0u;
        num_free  = qsize;
        avail_idx = 0u;
        last_used = 0u;
        for (uint16_t i = 0; i < qsize; ++i) {
            desc[i].addr  = 0ULL;
            desc[i].len   = 0u;
            desc[i].flags = 0u;
            desc[i].next  = static_cast<uint16_t>(i + 1u);
        }
        avail->flags = kVRingAvailNoIrq;
        avail->idx   = 0u;
        used->flags  = 0u;
        used->idx    = 0u;
    }

    void set_interrupts_enabled(bool enabled) noexcept {
        if (!avail)
            return;
        const uint16_t flags = enabled ? 0u : kVRingAvailNoIrq;
        __atomic_store_n(&avail->flags, flags, __ATOMIC_RELEASE);
    }

    int push_chain(const VirtIOChainSeg *segs, uint32_t count) noexcept {
        if (!segs || count == 0u || count > num_free || size == 0u)
            return -1;
        const uint16_t head = free_head;
        uint16_t cur = head;
        for (uint32_t i = 0; i < count; ++i) {
            const uint16_t next = desc[cur].next;
            desc[cur].addr  = segs[i].phys_addr;
            desc[cur].len   = segs[i].len;
            uint16_t flags  = 0u;
            if (segs[i].device_writable)
                flags |= kVRingDescWrite;
            if (segs[i].indirect)
                flags |= kVRingDescIndirect;
            if (i + 1u < count) {
                flags |= kVRingDescNext;
                desc[cur].next = next;
            } else {
                desc[cur].next = 0u;
            }
            desc[cur].flags = flags;
            cur = next;
        }
        free_head = cur;
        num_free  = static_cast<uint16_t>(num_free - count);

        auto *ring = reinterpret_cast<uint16_t *>(avail + 1);
        ring[avail_idx & static_cast<uint16_t>(size - 1u)] = head;
        __atomic_thread_fence(__ATOMIC_RELEASE);
        avail_idx = static_cast<uint16_t>(avail_idx + 1u);
        __atomic_store_n(&avail->idx, avail_idx, __ATOMIC_RELEASE);
        return static_cast<int>(head);
    }

    int push_desc_table(const VRingDesc *src, uint32_t count) noexcept {
        if (!src || count == 0u || count > num_free || size == 0u)
            return -1;
        const uint16_t head = free_head;
        uint16_t cur = head;
        for (uint32_t i = 0; i < count; ++i) {
            const uint16_t next = desc[cur].next;
            desc[cur].addr = src[i].addr;
            desc[cur].len  = src[i].len;
            uint16_t flags = static_cast<uint16_t>(src[i].flags & kVRingDescWrite);
            if (i + 1u < count) {
                flags |= kVRingDescNext;
                desc[cur].next = next;
            } else {
                desc[cur].next = 0u;
            }
            desc[cur].flags = flags;
            cur = next;
        }
        free_head = cur;
        num_free  = static_cast<uint16_t>(num_free - count);

        auto *ring = reinterpret_cast<uint16_t *>(avail + 1);
        ring[avail_idx & static_cast<uint16_t>(size - 1u)] = head;
        __atomic_thread_fence(__ATOMIC_RELEASE);
        avail_idx = static_cast<uint16_t>(avail_idx + 1u);
        __atomic_store_n(&avail->idx, avail_idx, __ATOMIC_RELEASE);
        return static_cast<int>(head);
    }

    void free_chain(uint16_t head) noexcept {
        if (size == 0u || head >= size)
            return;
        uint16_t cur = head;
        uint16_t released = 1u;
        while ((desc[cur].flags & kVRingDescNext) != 0u && released < size) {
            const uint16_t nxt = desc[cur].next;
            desc[cur].flags = 0u;
            cur = nxt;
            ++released;
        }
        desc[cur].flags = 0u;
        desc[cur].next  = free_head;
        free_head       = head;
        num_free        = static_cast<uint16_t>(num_free + released);
    }

    bool pop_used(uint16_t *out_head, uint32_t *out_len) noexcept {
        if (!used || size == 0u)
            return false;
        const uint16_t dev_idx = __atomic_load_n(&used->idx, __ATOMIC_ACQUIRE);
        if (last_used == dev_idx)
            return false;
        const auto *ring = reinterpret_cast<const VRingUsedElem *>(used + 1);
        const VRingUsedElem &e = ring[last_used & static_cast<uint16_t>(size - 1u)];
        last_used = static_cast<uint16_t>(last_used + 1u);
        if (out_head) *out_head = static_cast<uint16_t>(e.id);
        if (out_len)  *out_len  = e.len;
        return true;
    }

    static uint32_t build_indirect_table(VRingDesc *table, uint32_t max_descs,
                                         const VirtIOChainSeg *segs, uint32_t count) noexcept {
        if (!table || !segs || count == 0u || count > max_descs)
            return 0u;
        for (uint32_t i = 0; i < count; ++i) {
            table[i].addr  = segs[i].phys_addr;
            table[i].len   = segs[i].len;
            uint16_t flags = segs[i].device_writable ? kVRingDescWrite : 0u;
            if (i + 1u < count) {
                flags |= kVRingDescNext;
                table[i].next = static_cast<uint16_t>(i + 1u);
            } else {
                table[i].next = 0u;
            }
            table[i].flags = flags;
        }
        return count;
    }
};

/*
 * N-slot concurrent VirtIO RPC slot table with strict descriptor-head matching
 * and timeout quarantine. Shared by freestanding kernel driver and host tests.
 */
inline constexpr uint32_t kRpcSlotCount   = 8u;
inline constexpr uint16_t kRpcMaxVqSize   = 128u;
inline constexpr uint8_t  kRpcInvalidSlot = 0xffu;
inline constexpr uint16_t kRpcInvalidHead = 0xffffu;

inline constexpr uint8_t kSlotFree      = 0u;
inline constexpr uint8_t kSlotReserved  = 1u;
inline constexpr uint8_t kSlotInFlight  = 2u;
inline constexpr uint8_t kSlotCompleted = 3u;
inline constexpr uint8_t kSlotTimedOut  = 4u;

enum class RpcAllocResult : uint8_t {
    Ok             = 0u,
    Busy           = 1u,
    AllQuarantined = 2u,
};

struct RpcSlotMeta {
    uint8_t  state    = kSlotFree;
    uint16_t head     = kRpcInvalidHead;
    uint32_t used_len = 0u;
    uint32_t opcode   = 0u;
    uint32_t cid      = 0u;
};

struct RpcHarvestResult {
    uint32_t completed_mask = 0u; /* bit i: slot i transitioned InFlight -> Completed */
    uint32_t reclaimed_mask = 0u; /* bit i: slot i transitioned TimedOut -> Free */
    uint32_t unexpected_cnt = 0u; /* spurious or mismatched used_elem.id discarded */
    uint32_t harvested_cnt  = 0u; /* valid used elements matched and freed */
};

struct RpcSlotPool {
    RpcSlotMeta slots[kRpcSlotCount]{};
    uint8_t     head_to_slot[kRpcMaxVqSize]{};
    uint32_t    slot_count        = 0u;
    uint16_t    vq_size           = 0u;
    uint32_t    alloc_cursor      = 0u;
    uint32_t    in_flight_count   = 0u;
    uint32_t    quarantined_count = 0u;
    uint32_t    unexpected_total  = 0u;
    uint32_t    reclaimed_total   = 0u;

    void init(uint32_t count, uint16_t qsize) noexcept {
        slot_count        = (count > kRpcSlotCount) ? kRpcSlotCount : count;
        vq_size           = (qsize > kRpcMaxVqSize) ? kRpcMaxVqSize : qsize;
        alloc_cursor      = 0u;
        in_flight_count   = 0u;
        quarantined_count = 0u;
        unexpected_total  = 0u;
        reclaimed_total   = 0u;
        for (uint32_t i = 0u; i < kRpcSlotCount; ++i)
            slots[i] = {};
        for (uint32_t i = 0u; i < kRpcMaxVqSize; ++i)
            head_to_slot[i] = kRpcInvalidSlot;
    }

    bool all_quarantined() const noexcept {
        return slot_count == 0u || quarantined_count >= slot_count;
    }

    RpcAllocResult try_alloc(uint32_t *out_slot) noexcept {
        if (all_quarantined())
            return RpcAllocResult::AllQuarantined;
        for (uint32_t n = 0u; n < slot_count; ++n) {
            uint32_t idx = alloc_cursor + n;
            if (idx >= slot_count)
                idx -= slot_count;
            if (slots[idx].state == kSlotFree) {
                slots[idx].head     = kRpcInvalidHead;
                slots[idx].used_len = 0u;
                slots[idx].opcode   = 0u;
                slots[idx].cid      = 0u;
                __atomic_store_n(&slots[idx].state, kSlotReserved, __ATOMIC_RELEASE);
                uint32_t next_cur = idx + 1u;
                alloc_cursor = (next_cur >= slot_count) ? 0u : next_cur;
                if (out_slot)
                    *out_slot = idx;
                return RpcAllocResult::Ok;
            }
        }
        return RpcAllocResult::Busy;
    }

    void cancel_reserved(uint32_t slot_idx) noexcept {
        if (slot_idx >= slot_count || slots[slot_idx].state != kSlotReserved)
            return;
        slots[slot_idx].head     = kRpcInvalidHead;
        slots[slot_idx].used_len = 0u;
        __atomic_store_n(&slots[slot_idx].state, kSlotFree, __ATOMIC_RELEASE);
    }

    bool bind_in_flight(uint32_t slot_idx, uint16_t head, uint32_t opcode, uint32_t cid) noexcept {
        if (slot_idx >= slot_count || head >= vq_size)
            return false;
        if (slots[slot_idx].state != kSlotReserved)
            return false;
        if (head_to_slot[head] != kRpcInvalidSlot)
            return false;
        slots[slot_idx].head     = head;
        slots[slot_idx].used_len = 0u;
        slots[slot_idx].opcode   = opcode;
        slots[slot_idx].cid      = cid;
        head_to_slot[head]       = static_cast<uint8_t>(slot_idx);
        ++in_flight_count;
        __atomic_store_n(&slots[slot_idx].state, kSlotInFlight, __ATOMIC_RELEASE);
        return true;
    }

    bool quarantine(uint32_t slot_idx) noexcept {
        if (slot_idx >= slot_count || slots[slot_idx].state != kSlotInFlight)
            return false;
        if (in_flight_count > 0u)
            --in_flight_count;
        ++quarantined_count;
        __atomic_store_n(&slots[slot_idx].state, kSlotTimedOut, __ATOMIC_RELEASE);
        return true;
    }

    void finish_completed(uint32_t slot_idx) noexcept {
        if (slot_idx >= slot_count || slots[slot_idx].state != kSlotCompleted)
            return;
        slots[slot_idx].head     = kRpcInvalidHead;
        slots[slot_idx].used_len = 0u;
        __atomic_store_n(&slots[slot_idx].state, kSlotFree, __ATOMIC_RELEASE);
    }

    RpcHarvestResult harvest(SplitVirtQueue &vq) noexcept {
        RpcHarvestResult res{};
        uint16_t used_id  = 0u;
        uint32_t used_len = 0u;
        uint32_t budget   = static_cast<uint32_t>(vq.size);
        while (budget-- > 0u && vq.pop_used(&used_id, &used_len)) {
            if (used_id >= vq_size) {
                ++res.unexpected_cnt;
                ++unexpected_total;
                continue;
            }
            const uint8_t slot_idx = head_to_slot[used_id];
            if (slot_idx >= slot_count || slots[slot_idx].head != used_id) {
                ++res.unexpected_cnt;
                ++unexpected_total;
                continue;
            }
            head_to_slot[used_id] = kRpcInvalidSlot;
            vq.free_chain(used_id);
            ++res.harvested_cnt;

            RpcSlotMeta &s = slots[slot_idx];
            if (s.state == kSlotInFlight) {
                if (in_flight_count > 0u)
                    --in_flight_count;
                s.used_len = used_len;
                s.head     = kRpcInvalidHead;
                __atomic_store_n(&s.state, kSlotCompleted, __ATOMIC_RELEASE);
                res.completed_mask |= (1u << slot_idx);
            } else if (s.state == kSlotTimedOut) {
                if (quarantined_count > 0u)
                    --quarantined_count;
                ++reclaimed_total;
                s.used_len = 0u;
                s.head     = kRpcInvalidHead;
                __atomic_store_n(&s.state, kSlotFree, __ATOMIC_RELEASE);
                res.reclaimed_mask |= (1u << slot_idx);
            } else {
                ++res.unexpected_cnt;
                ++unexpected_total;
            }
        }
        return res;
    }
};

/* Pure kmtl_proto request builder & payload bounds validation. */
inline constexpr uint32_t kKmtlMaxDevInfoBytes    = 4096u;
inline constexpr uint32_t kKmtlMaxFunctionBytes   = 1u << 20;
inline constexpr uint32_t kKmtlMaxDescReqBytes    = 65536u;
inline constexpr uint32_t kKmtlMaxErrorOutBytes   = 65536u;

inline void kmtl_init_req(struct kmtl_req_hdr *req, uint32_t opcode, uint32_t client_id,
                          uint64_t handle = 0ULL, uint64_t arg0 = 0ULL, uint64_t arg1 = 0ULL) noexcept {
    req->magic     = KMTL_MAGIC;
    req->version   = KMTL_PROTO_VERSION;
    req->opcode    = opcode;
    req->client_id = client_id;
    req->handle    = handle;
    req->arg0      = arg0;
    req->arg1      = arg1;
}

/*
 * Validate and compute the exact extra-payload byte count returned by a
 * completed VirtIO RPC descriptor chain.
 *
 * Rejects replies shorter than a response header and replies whose declared
 * `resp_extra_len` (clamped to `out_cap`) exceeds the payload bytes actually
 * written by the device (`used_len - sizeof(kmtl_resp_hdr)`), preventing
 * uninitialized kernel memory from being copied out on a short DMA reply.
 */
inline bool kmtl_validate_rpc_reply_len(uint32_t used_len,
                                        uint32_t resp_extra_len,
                                        uint32_t out_cap,
                                        uint32_t *out_copy_len) noexcept {
    if (out_copy_len)
        *out_copy_len = 0u;
    if (used_len < sizeof(struct kmtl_resp_hdr))
        return false;
    const uint32_t avail_extra =
        used_len - static_cast<uint32_t>(sizeof(struct kmtl_resp_hdr));
    const uint32_t expected_copy =
        (resp_extra_len < out_cap) ? resp_extra_len : out_cap;
    if (expected_copy > avail_extra)
        return false;
    if (out_copy_len)
        *out_copy_len = expected_copy;
    return true;
}

inline bool kmtl_validate_opcode_bounds(uint32_t opcode, uint32_t in_len, uint32_t out_cap) noexcept {
    switch (opcode) {
    case KMTL_OP_GET_DEVICE_INFO:
        return in_len == 0u && out_cap <= kKmtlMaxDevInfoBytes;
    case KMTL_OP_LIST_DEVICES:
        return in_len == 0u && out_cap <= KMTL_MAX_OUT_PAYLOAD;
    case KMTL_OP_CREATE_BUFFER:
        return in_len == 0u &&
               (out_cap == 0u || out_cap == sizeof(struct kmtl_gpu_address_resp));
    case KMTL_OP_DESTROY_BUFFER:
    case KMTL_OP_DESTROY_LIBRARY:
    case KMTL_OP_DESTROY_FUNCTION:
    case KMTL_OP_DESTROY_PIPELINE:
    case KMTL_OP_CREATE_QUEUE:
    case KMTL_OP_DESTROY_QUEUE:
    case KMTL_OP_DESTROY_TEXTURE:
    case KMTL_OP_DESTROY_SAMPLER:
    case KMTL_OP_DESTROY_DEPTH_STENCIL:
    case KMTL_OP_DESTROY_RENDER_PIPELINE:
    case KMTL_OP_DESTROY_SURFACE:
    case KMTL_OP_DESTROY_ACCEL_STRUCT:
        return in_len == 0u && out_cap == 0u;
    case KMTL_OP_CREATE_LIBRARY_SOURCE:
    case KMTL_OP_CREATE_LIBRARY_DATA:
        return in_len <= KMTL_MAX_IN_PAYLOAD && out_cap <= KMTL_MAX_OUT_PAYLOAD;
    case KMTL_OP_CREATE_FUNCTION:
        return in_len <= kKmtlMaxFunctionBytes && out_cap <= kKmtlMaxErrorOutBytes;
    case KMTL_OP_CREATE_COMPUTE_PIPELINE:
        return in_len == 0u && out_cap <= kKmtlMaxErrorOutBytes;
    case KMTL_OP_COMMIT_COMMAND_BUFFER:
        return in_len <= KMTL_MAX_CMD_PAYLOAD && out_cap <= kKmtlMaxErrorOutBytes;
    case KMTL_OP_WAIT_QUEUE:
    case KMTL_OP_ACQUIRE_DRAWABLE:
        return in_len == 0u && out_cap <= kKmtlMaxErrorOutBytes;
    case KMTL_OP_CREATE_TEXTURE:
    case KMTL_OP_CREATE_SAMPLER:
    case KMTL_OP_CREATE_DEPTH_STENCIL:
    case KMTL_OP_CREATE_RENDER_PIPELINE:
    case KMTL_OP_GET_ACCEL_BUILD_SIZES:
        return in_len > 0u && in_len <= kKmtlMaxDescReqBytes && out_cap <= kKmtlMaxErrorOutBytes;
    case KMTL_OP_CREATE_ACCEL_STRUCT:
        return in_len == 0u && out_cap <= kKmtlMaxErrorOutBytes;
    case KMTL_OP_CREATE_SURFACE:
    case KMTL_OP_CONFIGURE_SURFACE:
        return in_len == sizeof(struct kmtl_surface_desc) && out_cap <= kKmtlMaxErrorOutBytes;
    case KMTL_OP_PRESENT_DRAWABLE:
        return in_len == sizeof(struct kmtl_present_req) && out_cap <= kKmtlMaxErrorOutBytes;
    case KMTL_OP_EXPORT_IOSURFACE:
        return in_len == 0u && out_cap <= kKmtlMaxErrorOutBytes;
    case KMTL_OP_IMPORT_IOSURFACE:
        return in_len == sizeof(struct kmtl_iosurface_import_req) && out_cap <= kKmtlMaxErrorOutBytes;
    case KMTL_OP_TEXTURE_REPLACE_REGION:
        return in_len >= sizeof(struct kmtl_tex_region_req) &&
               in_len <= KMTL_MAX_IN_PAYLOAD &&
               out_cap <= kKmtlMaxErrorOutBytes;
    case KMTL_OP_TEXTURE_GET_BYTES:
        return in_len == sizeof(struct kmtl_tex_region_req) &&
               out_cap <= KMTL_MAX_OUT_PAYLOAD;
    case KMTL_OP_WRITE_BUFFER:
        return in_len <= KMTL_MAX_IN_PAYLOAD && out_cap <= kKmtlMaxErrorOutBytes;
    case KMTL_OP_READ_BUFFER:
        return in_len == 0u && out_cap <= KMTL_MAX_OUT_PAYLOAD;
    case KMTL_OP_DIFF_BUFFER:
        return in_len >= sizeof(struct kmtl_buf_diff_req) &&
               in_len <= KMTL_MAX_IN_PAYLOAD &&
               out_cap <= KMTL_MAX_OUT_PAYLOAD;
    default:
        return false;
    }
}

#ifndef KIDO_VMA2_HOST_TEST

namespace transport {

inline constexpr uint32_t kMaxInlineInBytes  = 2048u;
inline constexpr uint32_t kMaxInlineOutBytes = 512u;

bool attach_pci_device(IOPCIDevice *matched_pci = nullptr) noexcept;
bool is_online() noexcept;
bool msix_enabled() noexcept;
uint64_t msix_irq_count() noexcept;
IOPCIDevice *pci_device() noexcept;
uint64_t shm_phys() noexcept;
uint64_t shm_length() noexcept;
const struct kmtl_device_config &device_config() noexcept;
uint32_t alloc_client_id() noexcept;
uint64_t topology_epoch() noexcept;
uint32_t active_devices() noexcept;

int32_t submit_rpc(const struct kmtl_req_hdr *req,
                   const void *in_kernel_buf, uint32_t in_len,
                   struct kmtl_resp_hdr *resp,
                   void *out_kernel_buf, uint32_t out_cap,
                   bool *out_submitted = nullptr) noexcept;

int32_t submit_rpc_timeout(const struct kmtl_req_hdr *req,
                           const void *in_kernel_buf, uint32_t in_len,
                           struct kmtl_resp_hdr *resp,
                           void *out_kernel_buf, uint32_t out_cap,
                           uint32_t timeout_ms,
                           bool *out_submitted = nullptr) noexcept;

int32_t submit_rpc_user(const struct kmtl_req_hdr *req,
                        uint64_t in_user_ptr, uint32_t in_len,
                        struct kmtl_resp_hdr *resp,
                        uint64_t out_user_ptr, uint32_t out_cap,
                        bool *out_submitted = nullptr) noexcept;

} // namespace transport

#endif // KIDO_VMA2_HOST_TEST

} // namespace kido_vma2
