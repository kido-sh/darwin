/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "virtio_input_hid.hpp"
#include "kido_auxkc_kpi.hpp"

namespace kido_vma2::hid {

namespace {

inline constexpr uint32_t kHidUsagePageGenericDesktop = 1u;
inline constexpr uint32_t kHidUsageKeyboard           = 6u;
inline constexpr uint32_t kAppleVirtioKeyboardVendor  = 0x05acu; /* 1452, hardcoded by AppleVirtIOInputKeyboard */
inline constexpr uint32_t kPollIntervalMs             = 250u;
inline constexpr uint32_t kMaxPollIterations          = 40u;

bool has_property(const IORegistryEntry *entry, const char *key) noexcept {
    OSObject *existing = kpi_IORegistryEntry_copyProperty(entry, key);
    if (!existing)
        return false;
    kpi_OSObject_release(existing);
    return true;
}

uint32_t tag_virtio_keyboards() noexcept {
    OSDictionary *matching = kpi_IOService_serviceMatching("AppleVirtIOInputKeyboard", nullptr);
    if (!matching)
        return 0u;
    OSCollectionIterator *iter = kpi_IOService_getMatchingServices(matching);
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(matching));
    if (!iter)
        return 0u;

    uint32_t found = 0u;
    while (OSObject *obj = kpi_OSCollectionIterator_getNextObject(iter)) {
        auto *entry = reinterpret_cast<IORegistryEntry *>(
            kpi_OSMetaClassBase_metaCast(reinterpret_cast<const OSMetaClassBase *>(obj),
                                         "IORegistryEntry"));
        if (!entry)
            continue;
        ++found;
        if (!has_property(entry, "HIDDefaultBehavior"))
            (void)kpi_IORegistryEntry_setPropBool(entry, "HIDDefaultBehavior", true);
    }
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(iter));
    return found;
}

OSDictionary *make_keyboard_interface_matching() noexcept {
    OSDictionary *matching = kpi_IOService_serviceMatching("IOHIDInterface", nullptr);
    if (!matching)
        return nullptr;

    OSDictionary *props = kpi_OSDictionary_withCapacity(3u);
    OSNumber *page      = kpi_OSNumber_withNumber(kHidUsagePageGenericDesktop, 32u);
    OSNumber *usage     = kpi_OSNumber_withNumber(kHidUsageKeyboard, 32u);
    OSNumber *vendor    = kpi_OSNumber_withNumber(kAppleVirtioKeyboardVendor, 32u);

    bool ok = props && page && usage && vendor &&
              kpi_OSDictionary_setObject(props, "PrimaryUsagePage",
                                         reinterpret_cast<const OSMetaClassBase *>(page)) &&
              kpi_OSDictionary_setObject(props, "PrimaryUsage",
                                         reinterpret_cast<const OSMetaClassBase *>(usage)) &&
              kpi_OSDictionary_setObject(props, "VendorID",
                                         reinterpret_cast<const OSMetaClassBase *>(vendor)) &&
              kpi_OSDictionary_setObject(matching, "IOPropertyMatch",
                                         reinterpret_cast<const OSMetaClassBase *>(props));

    if (page)   kpi_OSObject_release(reinterpret_cast<const OSObject *>(page));
    if (usage)  kpi_OSObject_release(reinterpret_cast<const OSObject *>(usage));
    if (vendor) kpi_OSObject_release(reinterpret_cast<const OSObject *>(vendor));
    if (props)  kpi_OSObject_release(reinterpret_cast<const OSObject *>(props));

    if (!ok) {
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(matching));
        return nullptr;
    }
    return matching;
}

uint32_t tag_and_reregister_keyboard_interfaces() noexcept {
    OSDictionary *matching = make_keyboard_interface_matching();
    if (!matching)
        return 0u;
    OSCollectionIterator *iter = kpi_IOService_getMatchingServices(matching);
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(matching));
    if (!iter)
        return 0u;

    uint32_t updated = 0u;
    while (OSObject *obj = kpi_OSCollectionIterator_getNextObject(iter)) {
        auto *svc = reinterpret_cast<IOService *>(
            kpi_OSMetaClassBase_metaCast(reinterpret_cast<const OSMetaClassBase *>(obj),
                                         "IOService"));
        if (!svc)
            continue;
        auto *entry = reinterpret_cast<IORegistryEntry *>(svc);
        if (has_property(entry, "HIDDefaultBehavior"))
            continue;
        (void)kpi_IORegistryEntry_setPropBool(entry, "HIDDefaultBehavior", true);
        kpi_IOService_registerService(svc, 0u);
        ++updated;
    }
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(iter));
    return updated;
}

bool try_enable_once() noexcept {
    const uint32_t kbds = tag_virtio_keyboards();
    if (kbds == 0u)
        return false;
    const uint32_t ifaces = tag_and_reregister_keyboard_interfaces();
    if (ifaces > 0u) {
        klog("[kido:hid] enabled HIDDefaultBehavior on %u AppleVirtIOInputKeyboard(s) and re-registered %u IOHIDInterface(s)\n",
             kbds, ifaces);
        return true;
    }
    return false;
}

void poll_thread(void *) {
    for (uint32_t i = 0u; i < kMaxPollIterations; ++i) {
        kpi_IOSleep(kPollIntervalMs);
        if (try_enable_once())
            break;
    }
    kpi_IOExitThread();
}

} // namespace

void enable_virtio_keyboard_matching() noexcept {
    if (try_enable_once())
        return;
    (void)::IOCreateThread(&poll_thread, nullptr);
}

} // namespace kido_vma2::hid

class KidoVirtioKeyboardHelper : public IOService {
    OSDeclareDefaultStructors(KidoVirtioKeyboardHelper)
public:
    bool start(IOService *provider) override;
};

OSDefineMetaClassAndStructors(KidoVirtioKeyboardHelper, IOService)

bool KidoVirtioKeyboardHelper::start(IOService *provider) {
    if (!IOService::start(provider))
        return false;
    if (provider && !kido_vma2::hid::has_property(provider, "HIDDefaultBehavior"))
        provider->setProperty("HIDDefaultBehavior", true);
    kido_vma2::hid::enable_virtio_keyboard_matching();
    registerService();
    return true;
}
