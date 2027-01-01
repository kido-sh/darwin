/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "virtiometal_nvram.hpp"
#include "kido_auxkc_kpi.hpp"

namespace kido_vma2::nvram {

namespace {

IOMemoryDescriptor *g_mmio_desc = nullptr;
IOMemoryMap        *g_mmio_map  = nullptr;
IOService        *g_service   = nullptr;
IOLock           *g_lock      = nullptr;
uint8_t          *g_bank      = nullptr;
uint32_t          g_bank_size = 0u;
volatile uint8_t *g_mmio      = nullptr;

inline uint32_t mmio_read32(volatile uint8_t *base, uint32_t off) noexcept {
    return *reinterpret_cast<volatile uint32_t *>(base + off);
}

inline void mmio_write32(volatile uint8_t *base, uint32_t off, uint32_t val) noexcept {
    *reinterpret_cast<volatile uint32_t *>(base + off) = val;
}

IOReturn nvram_sync(void *) noexcept {
    if (!g_lock)
        return kIOReturnSuccess;
    kpi_IOLockLock(g_lock);
    if (g_mmio) {
        asm volatile("dsb sy" ::: "memory");
        mmio_write32(g_mmio, kMmioRegCmd, kMmioCmdFlush);
        asm volatile("dsb sy" ::: "memory");
    }
    kpi_IOLockUnlock(g_lock);
    return kIOReturnSuccess;
}

IOReturn nvram_read(void *, uint64_t offset, uint8_t *buffer, uint64_t length) noexcept {
    if (!buffer || !g_bank || !g_lock || !in_bank(offset, length, g_bank_size))
        return kIOReturnBadArgument;
    kpi_IOLockLock(g_lock);
    mem_copy(buffer, g_bank + offset, static_cast<size_t>(length));
    kpi_IOLockUnlock(g_lock);
    return kIOReturnSuccess;
}

IOReturn nvram_write(void *, uint64_t offset, uint8_t *buffer, uint64_t length) noexcept {
    if (!buffer || !g_bank || !g_lock || !in_bank(offset, length, g_bank_size))
        return kIOReturnBadArgument;
    kpi_IOLockLock(g_lock);
    if (g_mmio) {
        (void)mirror_diff_to_mmio(g_bank, g_mmio + kMmioDataOffset, offset, buffer, length);
    } else {
        mem_copy(g_bank + offset, buffer, static_cast<size_t>(length));
    }
    kpi_IOLockUnlock(g_lock);
    return kIOReturnSuccess;
}

bool existing_nvram_controller(const IOService *self = nullptr) noexcept {
    OSDictionary *match = kpi_IOService_serviceMatching("IONVRAMController", nullptr);
    if (!match)
        return false;
    OSCollectionIterator *iter = kpi_IOService_getMatchingServices(match);
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(match));
    if (!iter)
        return false;
    bool found = false;
    while (OSObject *obj = kpi_OSCollectionIterator_getNextObject(iter)) {
        if (reinterpret_cast<const void *>(obj) != reinterpret_cast<const void *>(self)) {
            found = true;
            break;
        }
    }
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(iter));
    return found;
}

uint32_t read_chosen_u32(IORegistryEntry *chosen, const char *key) noexcept {
    if (!chosen)
        return 0u;
    OSObject *prop = kpi_IORegistryEntry_copyProperty(chosen, key);
    if (!prop)
        return 0u;
    uint32_t val = 0u;
    if (kpi_OSMetaClassBase_metaCast(reinterpret_cast<const OSMetaClassBase *>(prop), "OSData")) {
        const auto *data = reinterpret_cast<const OSData *>(prop);
        if (kpi_OSData_getLength(data) == sizeof(val))
            mem_copy(&val, kpi_OSData_getBytesNoCopy(data), sizeof(val));
    }
    kpi_OSObject_release(prop);
    return val;
}

bool read_chosen_u64_pair(IORegistryEntry *chosen, const char *key,
                          uint64_t &out_a, uint64_t &out_b) noexcept {
    if (!chosen)
        return false;
    OSObject *prop = kpi_IORegistryEntry_copyProperty(chosen, key);
    if (!prop)
        return false;
    bool ok = false;
    if (kpi_OSMetaClassBase_metaCast(reinterpret_cast<const OSMetaClassBase *>(prop), "OSData")) {
        const auto *data = reinterpret_cast<const OSData *>(prop);
        if (kpi_OSData_getLength(data) == 16u) {
            uint64_t pair[2] = {0ULL, 0ULL};
            mem_copy(pair, kpi_OSData_getBytesNoCopy(data), sizeof(pair));
            out_a = pair[0];
            out_b = pair[1];
            ok = true;
        }
    }
    kpi_OSObject_release(prop);
    return ok;
}

void probe_persistent_mmio(IORegistryEntry *chosen, uint32_t expected_size) noexcept {
    uint64_t mmio_pa = 0ULL;
    uint64_t mmio_sz = 0ULL;
    if (!read_chosen_u64_pair(chosen, "kido-nvram-mmio", mmio_pa, mmio_sz))
        return;
    if (mmio_pa == 0ULL || mmio_sz < kMmioMinSpan)
        return;
    IOMemoryDescriptor *desc = IOMemoryDescriptor::withPhysicalAddress(
        static_cast<IOPhysicalAddress>(mmio_pa), static_cast<IOByteCount>(mmio_sz),
        kIODirectionInOut);
    if (!desc)
        return;
    IOMemoryMap *map = desc->map(kIOMapInhibitCache);
    if (!map) {
        desc->release();
        return;
    }
    const uint64_t va = map->getVirtualAddress();
    if (va == 0ULL) {
        map->release();
        desc->release();
        return;
    }
    auto *mmio = reinterpret_cast<volatile uint8_t *>(va);
    const uint32_t magic   = mmio_read32(mmio, kMmioRegMagic);
    const uint32_t version = mmio_read32(mmio, kMmioRegVersion);
    const uint32_t host_sz = mmio_read32(mmio, kMmioRegBankSize);
    if (magic != kMmioMagic || version != kMmioVersion || host_sz != expected_size) {
        klog("[kido:nvram] ignoring mismatched MMIO window (magic=0x%x ver=%u sz=%u)\n",
             magic, version, host_sz);
        map->release();
        desc->release();
        return;
    }
    g_mmio_desc = desc;
    g_mmio_map  = map;
    g_mmio = mmio;
    klog("[kido:nvram] persistent MMIO backing mapped (pa=0x%llx size=%u B)\n",
         static_cast<unsigned long long>(mmio_pa), expected_size);
}

bool init_memory_bank() noexcept {
    uint32_t size = kDefaultBankSize;
    IORegistryEntry *chosen = kpi_IOBSDRegistryEntryForDeviceTree("/chosen");
    if (chosen) {
        const uint32_t dt_sz = read_chosen_u32(chosen, "nvram-bank-size");
        if (dt_sz >= kMinBankSize && dt_sz <= kMaxBankSize && (dt_sz & 0x1fu) == 0u)
            size = dt_sz;
    }

    auto *buf = static_cast<uint8_t *>(kpi_IOMallocData(size));
    if (!buf) {
        if (chosen)
            kpi_OSObject_release(reinterpret_cast<const OSObject *>(chosen));
        return false;
    }

    bool loaded = false;
    if (chosen) {
        probe_persistent_mmio(chosen, size);
        static constexpr const char *kBankKeys[2] = {"nvram-proxy-data", "kido-nvram-bank"};
        for (const char *key : kBankKeys) {
            OSObject *prop = kpi_IORegistryEntry_copyProperty(chosen, key);
            if (!prop)
                continue;
            if (kpi_OSMetaClassBase_metaCast(reinterpret_cast<const OSMetaClassBase *>(prop), "OSData")) {
                const auto *data = reinterpret_cast<const OSData *>(prop);
                if (kpi_OSData_getLength(data) == size) {
                    mem_copy(buf, kpi_OSData_getBytesNoCopy(data), size);
                    loaded = true;
                }
            }
            kpi_OSObject_release(prop);
            if (loaded)
                break;
        }
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(chosen));
    }

    if (!loaded && g_mmio) {
        for (uint32_t i = 0u; i < size; ++i)
            buf[i] = g_mmio[kMmioDataOffset + i];
        loaded = true;
    }

    if (!loaded && !build_chrp_v2_bank(buf, size)) {
        kpi_IOFreeData(buf, size);
        return false;
    }

    g_bank      = buf;
    g_bank_size = size;
    return true;
}

} // namespace

bool register_controller_if_missing() noexcept { return g_service != nullptr; }

} // namespace kido_vma2::nvram

class KidoMemoryNVRAM : public IONVRAMController {
    OSDeclareDefaultStructors(KidoMemoryNVRAM)
public:
    bool start(IOService *provider) override;
    IOReturn sync(void) override;
    IOReturn read(IOByteCount offset, UInt8 *buffer, IOByteCount length) override;
    IOReturn write(IOByteCount offset, UInt8 *buffer, IOByteCount length) override;
};

OSDefineMetaClassAndStructors(KidoMemoryNVRAM, IONVRAMController)

bool KidoMemoryNVRAM::start(IOService *provider) {
    if (!IONVRAMController::start(provider))
        return false;

    uint32_t disabled = 0u;
    if (kido_vma2::kpi_PE_parse_boot_argn("kido_no_nvram", &disabled, sizeof(disabled)) &&
        disabled != 0u)
        return false;

    if (kido_vma2::nvram::g_service || kido_vma2::nvram::existing_nvram_controller(this)) {
        IOLog("[kido:nvram] existing IONVRAMController present; skipping fallback\n");
        return false;
    }

    kido_vma2::nvram::g_lock = kido_vma2::kpi_IOLockAlloc();
    if (!kido_vma2::nvram::g_lock || !kido_vma2::nvram::init_memory_bank())
        return false;

    kido_vma2::nvram::g_service = this;
    registerService();
    IOLog("[kido:nvram] registered IONVRAMController (%u B CHRP-v2 bank, persistent=%u)\n",
          kido_vma2::nvram::g_bank_size, kido_vma2::nvram::g_mmio ? 1u : 0u);
    return true;
}

IOReturn KidoMemoryNVRAM::sync(void) {
    return kido_vma2::nvram::nvram_sync(this);
}

IOReturn KidoMemoryNVRAM::read(IOByteCount offset, UInt8 *buffer, IOByteCount length) {
    return kido_vma2::nvram::nvram_read(this, offset, buffer, length);
}

IOReturn KidoMemoryNVRAM::write(IOByteCount offset, UInt8 *buffer, IOByteCount length) {
    return kido_vma2::nvram::nvram_write(this, offset, buffer, length);
}
