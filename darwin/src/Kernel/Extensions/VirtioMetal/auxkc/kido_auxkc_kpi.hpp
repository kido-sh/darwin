/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#include <stddef.h>
#include <stdint.h>

#include <IOKit/IOBSD.h>
#include <IOKit/IOBufferMemoryDescriptor.h>
#include <IOKit/IODeviceMemory.h>
#include <IOKit/IODeviceTreeSupport.h>
#include <IOKit/IOInterrupts.h>
#include <IOKit/IOLib.h>
#include <IOKit/IOLocks.h>
#include <IOKit/IOMemoryDescriptor.h>
#include <IOKit/IOReturn.h>
#include <IOKit/IOService.h>
#include <IOKit/IOUserClient.h>
#include <IOKit/graphics/IOAccelerator.h>
#include <IOKit/nvram/IONVRAMController.h>
#include <IOKit/pci/IOPCIDevice.h>
#include <kern/clock.h>
#include <kern/task.h>
#include <libkern/c++/OSArray.h>
#include <libkern/c++/OSBoolean.h>
#include <libkern/c++/OSCollectionIterator.h>
#include <libkern/c++/OSData.h>
#include <libkern/c++/OSDictionary.h>
#include <libkern/c++/OSNumber.h>
#include <libkern/c++/OSString.h>
#include <pexpert/pexpert.h>
#include <sys/kauth.h>
#include <sys/systm.h>

#include "kido_apple_private_kpi.hpp"

extern "C" {
IORegistryEntry *IOBSDRegistryEntryForDeviceTree(const char *path);
}

namespace kido_vma2 {

using ::IOReturn;
using ::IOOptionBits;
using ::IODirection;
using ::IOByteCount;
using ::addr64_t;
using ::task_t;
using ::IOLock;
using ::OSObject;
using ::OSMetaClass;
using ::OSMetaClassBase;
using ::OSDictionary;
using ::OSArray;
using ::OSSet;
using ::OSData;
using ::OSString;
using ::OSNumber;
using ::OSBoolean;
using OSCollectionIterator = ::OSIterator;
using ::IORegistryEntry;
using ::IORegistryPlane;
using ::IOService;
using ::IOUserClient;
using ::IOMemoryDescriptor;
using ::IOBufferMemoryDescriptor;
using ::IOMemoryMap;
using ::IOPCIDevice;
using ::IOExternalMethodArguments;
using ::IOExternalMethodDispatch;
using ::IOSurface;
using ::IOSurfaceRoot;
using ::IOSurfaceDeviceCache;
using ::IOSurfaceDeviceCacheList;
using ::IOAVVideoTimingData;
using ::IOAVVideoTimingElement;
using ::IOAVVideoColorElement;

using ipc_port = struct ipc_port;

inline constexpr uint64_t kHostPageSize    = 16384ULL;
inline constexpr uint64_t kHostPageMask    = kHostPageSize - 1ULL;
inline constexpr uint32_t kThreadUnint     = THREAD_UNINT;
inline constexpr uint32_t kThreadAbortSafe = THREAD_ABORTSAFE;

namespace kpi {
/* IOSurfaceDeviceCache::can_be_orphaned offset verified on macOS 26B131 and 26C91. */
inline constexpr uint32_t kDevCacheOffCanBeOrphaned = 0x5au;
} // namespace kpi

/* Direct Apple Kernel.framework logging (no custom vararg trampoline needed). */
#define klog IOLog

inline void mem_zero(void *dst, size_t len) noexcept {
    auto *p = static_cast<uint8_t *>(dst);
    for (size_t i = 0; i < len; ++i)
        p[i] = 0;
}

inline void mem_copy(void *dst, const void *src, size_t len) noexcept {
    auto *d = static_cast<uint8_t *>(dst);
    const auto *s = static_cast<const uint8_t *>(src);
    for (size_t i = 0; i < len; ++i)
        d[i] = s[i];
}

inline size_t str_len(const char *s) noexcept {
    if (!s) return 0;
    size_t n = 0;
    while (s[n] != '\0') ++n;
    return n;
}

inline void str_copy(char *dst, const char *src, size_t cap) noexcept {
    if (!dst || cap == 0) return;
    size_t i = 0;
    if (src) {
        for (; i + 1 < cap && src[i] != '\0'; ++i)
            dst[i] = src[i];
    }
    dst[i] = '\0';
}

inline void kpi_IODelay(unsigned us) noexcept { ::IODelay(us); }
inline void kpi_IOSleep(unsigned ms) noexcept { ::IOSleep(ms); }
inline void *kpi_IOMallocData(size_t sz) noexcept { return ::IOMallocData(sz); }
inline void kpi_IOFreeData(void *p, size_t sz) noexcept { ::IOFreeData(p, sz); }
inline IOLock *kpi_IOLockAlloc() noexcept { return ::IOLockAlloc(); }
inline void kpi_IOLockFree(IOLock *l) noexcept { ::IOLockFree(l); }
inline void kpi_IOLockLock(IOLock *l) noexcept { ::IOLockLock(l); }
inline void kpi_IOLockUnlock(IOLock *l) noexcept { ::IOLockUnlock(l); }
inline int kpi_IOLockSleep(IOLock *l, void *ev, uint32_t it) noexcept {
    return ::IOLockSleep(l, ev, it);
}
inline int kpi_IOLockSleepDeadline(IOLock *l, void *ev, uint64_t dl, uint32_t it) noexcept {
    return ::IOLockSleepDeadline(l, ev, dl, it);
}
inline void kpi_IOLockWakeup(IOLock *l, void *ev, bool one) noexcept {
    ::IOLockWakeup(l, ev, one);
}
inline bool kpi_PE_parse_boot_argn(const char *k, void *v, int sz) noexcept {
    return ::PE_parse_boot_argn(k, v, sz) != 0;
}
inline void kpi_clock_get_uptime(uint64_t *r) noexcept { ::clock_get_uptime(r); }
inline void kpi_absolutetime_to_nanoseconds(uint64_t a, uint64_t *r) noexcept {
    ::absolutetime_to_nanoseconds(a, r);
}
inline void kpi_nanoseconds_to_absolutetime(uint64_t n, uint64_t *r) noexcept {
    ::nanoseconds_to_absolutetime(n, r);
}
inline void kpi_IOExitThread() noexcept { ::IOExitThread(); }
inline task_t kpi_current_task() noexcept { return ::current_task(); }
inline int kpi_copyin(uint64_t u, void *k, size_t n) noexcept {
    return ::copyin(static_cast<user_addr_t>(u), k, n);
}
inline int kpi_copyout(const void *k, uint64_t u, size_t n) noexcept {
    return ::copyout(k, static_cast<user_addr_t>(u), n);
}
inline uint32_t kpi_kauth_getuid() noexcept { return static_cast<uint32_t>(::kauth_getuid()); }
inline void kpi_ipc_port_release_send(ipc_port *p) noexcept {
    if (p)
        IOUserClient::releaseNotificationPort(reinterpret_cast<mach_port_t>(p));
}

inline void kpi_OSObject_retain(const OSObject *s) noexcept { s->retain(); }
inline void kpi_OSObject_release(const OSObject *s) noexcept { s->release(); }
inline OSMetaClassBase *kpi_OSMetaClassBase_metaCast(const OSMetaClassBase *s, const char *c) noexcept {
    return s ? s->metaCast(c) : nullptr;
}
inline OSString *kpi_OSString_withCString(const char *c) noexcept { return OSString::withCString(c); }
inline OSNumber *kpi_OSNumber_withNumber(uint64_t v, uint32_t b) noexcept {
    return OSNumber::withNumber(v, b);
}
inline OSBoolean *kpi_OSBoolean_withBoolean(bool v) noexcept { return OSBoolean::withBoolean(v); }
inline OSData *kpi_OSData_withBytes(const void *b, uint32_t n) noexcept {
    return OSData::withBytes(b, n);
}
inline const void *kpi_OSData_getBytesNoCopy(const OSData *s) noexcept {
    return s->getBytesNoCopy();
}
inline uint32_t kpi_OSData_getLength(const OSData *s) noexcept { return s->getLength(); }
inline OSDictionary *kpi_OSDictionary_withCapacity(uint32_t c) noexcept {
    return OSDictionary::withCapacity(c);
}
inline bool kpi_OSDictionary_setObject(OSDictionary *s, const char *k, const OSMetaClassBase *o) noexcept {
    return s->setObject(k, o);
}
inline OSArray *kpi_OSArray_withCapacity(uint32_t c) noexcept { return OSArray::withCapacity(c); }
inline bool kpi_OSArray_setObject(OSArray *s, const OSMetaClassBase *o) noexcept {
    return s->setObject(o);
}
inline OSObject *kpi_OSCollectionIterator_getNextObject(OSCollectionIterator *s) noexcept {
    return s->getNextObject();
}

inline IOService *kpi_IOService_getResourceService() noexcept {
    return IOService::getResourceService();
}
inline OSDictionary *kpi_IOService_serviceMatching(const char *c, OSDictionary *t) noexcept {
    return IOService::serviceMatching(c, t);
}
inline OSCollectionIterator *kpi_IOService_getMatchingServices(OSDictionary *m) noexcept {
    return IOService::getMatchingServices(m);
}
inline IOService *kpi_IOService_copyMatchingService(OSDictionary *m) noexcept {
    return IOService::copyMatchingService(m);
}
inline bool kpi_IOService_open(IOService *s, IOService *c, IOOptionBits o, void *a) noexcept {
    return s->open(c, o, a);
}
inline void kpi_IOService_close(IOService *s, IOService *c, IOOptionBits o) noexcept {
    s->close(c, o);
}
inline void kpi_IOService_registerService(IOService *s, IOOptionBits o) noexcept {
    s->registerService(o);
}
inline bool kpi_IOService_terminate(IOService *s, IOOptionBits o) noexcept {
    return s->terminate(o);
}
inline bool kpi_IOService_isInactive(const IOService *s) noexcept { return s->isInactive(); }
inline IOReturn kpi_IOService_getInterruptType(IOService *s, int src, int *t) noexcept {
    return s->getInterruptType(src, t);
}
inline IOReturn kpi_IOService_enableInterrupt(IOService *s, int src) noexcept {
    return s->enableInterrupt(src);
}
inline IOReturn kpi_IOService_disableInterrupt(IOService *s, int src) noexcept {
    return s->disableInterrupt(src);
}
inline IORegistryEntry *kpi_IOBSDRegistryEntryForDeviceTree(const char *p) noexcept {
    return ::IOBSDRegistryEntryForDeviceTree(p);
}

inline void kpi_IORegistryEntry_setName(IORegistryEntry *s, const char *n,
                                        const IORegistryPlane *p) noexcept {
    s->setName(n, p);
}
inline bool kpi_IORegistryEntry_setPropStr(IORegistryEntry *s, const char *k,
                                           const char *v) noexcept {
    return s->setProperty(k, v);
}
inline bool kpi_IORegistryEntry_setPropU64(IORegistryEntry *s, const char *k,
                                           uint64_t v, uint32_t b) noexcept {
    return s->setProperty(k, v, b);
}
inline bool kpi_IORegistryEntry_setPropBool(IORegistryEntry *s, const char *k, bool v) noexcept {
    return s->setProperty(k, v);
}
inline bool kpi_IORegistryEntry_setPropObj(IORegistryEntry *s, const char *k,
                                           OSObject *v) noexcept {
    return s->setProperty(k, v);
}
inline uint64_t kpi_IORegistryEntry_getRegistryEntryID(IORegistryEntry *s) noexcept {
    return s->getRegistryEntryID();
}
inline OSObject *kpi_IORegistryEntry_copyProperty(const IORegistryEntry *s, const char *k) noexcept {
    return s->copyProperty(k);
}

struct UserClientAsyncBridge : public IOUserClient {
    static void set_async_ref(uint64_t *r, mach_port_t p, uint64_t cb,
                              uint64_t rc, task_t t) noexcept {
        IOUserClient::setAsyncReference64(r, p, cb, rc, t);
    }
    static IOReturn send_async(uint64_t *r, IOReturn res, uint64_t *a,
                               uint32_t n, IOOptionBits o) noexcept {
        return IOUserClient::sendAsyncResult64WithOptions(r, res, a, n, o);
    }
};

inline void kpi_IOUserClient_setAsyncReference64(uint64_t *r, ipc_port *p, uint64_t cb,
                                                 uint64_t rc, task_t t) noexcept {
    UserClientAsyncBridge::set_async_ref(r, reinterpret_cast<mach_port_t>(p), cb, rc, t);
}
inline IOReturn kpi_IOUserClient_sendAsyncResult64WithOptions(uint64_t *r, IOReturn res,
                                                              uint64_t *a, uint32_t n,
                                                              IOOptionBits o) noexcept {
    return UserClientAsyncBridge::send_async(r, res, a, n, o);
}

inline IOMemoryDescriptor *kpi_IOMemoryDescriptor_withPhysicalAddress(
    uint64_t addr, uint64_t len, IODirection dir) noexcept {
    return IOMemoryDescriptor::withPhysicalAddress(
        static_cast<IOPhysicalAddress>(addr), static_cast<IOByteCount>(len), dir);
}
inline IOMemoryDescriptor *kpi_IOMemoryDescriptor_withAddressRange(
    uint64_t addr, uint64_t len, IOOptionBits opt, task_t task) noexcept {
    return IOMemoryDescriptor::withAddressRange(
        static_cast<mach_vm_address_t>(addr), static_cast<mach_vm_size_t>(len), opt, task);
}
inline IOMemoryMap *kpi_IOMemoryDescriptor_map(IOMemoryDescriptor *s, IOOptionBits o) noexcept {
    return s->map(o);
}
inline IOMemoryMap *kpi_IOMemoryDescriptor_createMappingInTask(
    IOMemoryDescriptor *s, task_t t, uint64_t at, IOOptionBits o, uint64_t off, uint64_t len) noexcept {
    return s->createMappingInTask(t, static_cast<mach_vm_address_t>(at), o,
                                  static_cast<mach_vm_size_t>(off), static_cast<mach_vm_size_t>(len));
}
inline uint64_t kpi_IOMemoryDescriptor_getPhysicalAddress(IOMemoryDescriptor *s) noexcept {
    return s->getPhysicalAddress();
}
inline uint64_t kpi_IOMemoryDescriptor_getLength(const IOMemoryDescriptor *s) noexcept {
    return s->getLength();
}
inline uint64_t kpi_IOMemoryDescriptor_readBytes(IOMemoryDescriptor *s, uint64_t off,
                                                 void *b, uint64_t l) noexcept {
    return s->readBytes(off, b, l);
}
inline uint64_t kpi_IOMemoryDescriptor_writeBytes(IOMemoryDescriptor *s, uint64_t off,
                                                  const void *b, uint64_t l) noexcept {
    return s->writeBytes(off, b, l);
}
inline uint64_t kpi_IOMemoryMap_getVirtualAddress(IOMemoryMap *s) noexcept {
    return s->getVirtualAddress();
}
inline uint64_t kpi_IOMemoryMap_getLength(IOMemoryMap *s) noexcept { return s->getLength(); }
inline IOReturn kpi_IOMemoryMap_unmap(IOMemoryMap *s) noexcept { return s->unmap(); }

inline IOBufferMemoryDescriptor *kpi_IOBufferMemoryDescriptor_withOptions(
    IOOptionBits o, size_t c, size_t a) noexcept {
    return IOBufferMemoryDescriptor::withOptions(o, c, a);
}
inline void *kpi_IOBufferMemoryDescriptor_getBytesNoCopy(IOBufferMemoryDescriptor *s) noexcept {
    return s->getBytesNoCopy();
}
inline IOReturn kpi_IOGeneralMemoryDescriptor_prepare(IOMemoryDescriptor *s, IODirection d) noexcept {
    return s->prepare(d);
}
inline IOReturn kpi_IOGeneralMemoryDescriptor_complete(IOMemoryDescriptor *s, IODirection d) noexcept {
    return s->complete(d);
}
inline uint64_t kpi_IOGeneralMemoryDescriptor_getPhysicalSegment(
    IOMemoryDescriptor *s, uint64_t off, uint64_t *len, IOOptionBits opt) noexcept {
    IOByteCount seg_len = 0;
    const addr64_t pa = s->getPhysicalSegment(off, &seg_len, opt);
    if (len)
        *len = seg_len;
    return pa;
}

inline uint8_t kpi_IOPCIDevice_configRead8(IOPCIDevice *s, uint8_t off) noexcept {
    return s->configRead8(off);
}
inline uint16_t kpi_IOPCIDevice_configRead16(IOPCIDevice *s, uint8_t off) noexcept {
    return s->configRead16(off);
}
inline uint32_t kpi_IOPCIDevice_configRead32(IOPCIDevice *s, uint8_t off) noexcept {
    return s->configRead32(off);
}
inline void kpi_IOPCIDevice_configWrite16(IOPCIDevice *s, uint8_t off, uint16_t v) noexcept {
    s->configWrite16(off, v);
}
inline void kpi_IOPCIDevice_configWrite32(IOPCIDevice *s, uint8_t off, uint32_t v) noexcept {
    s->configWrite32(off, v);
}
inline bool kpi_IOPCIDevice_setBusMasterEnable(IOPCIDevice *s, bool e) noexcept {
    s->setBusMasterEnable(e);
    return true;
}
inline bool kpi_IOPCIDevice_setMemoryEnable(IOPCIDevice *s, bool e) noexcept {
    s->setMemoryEnable(e);
    return true;
}
inline IOMemoryDescriptor *kpi_IOPCIDevice_getDeviceMemoryWithRegister(
    IOPCIDevice *s, uint8_t reg) noexcept {
    return s->getDeviceMemoryWithRegister(reg);
}
inline IOMemoryMap *kpi_IOPCIDevice_mapDeviceMemoryWithRegister(
    IOPCIDevice *s, uint8_t reg, IOOptionBits o) noexcept {
    return s->mapDeviceMemoryWithRegister(reg, o);
}

inline IOSurface *kpi_IOSurfaceRoot_lookupSurface(IOSurfaceRoot *s, uint32_t id, task_t t) noexcept {
    return s->lookupSurface(id, t);
}
inline IOReturn kpi_IOSurfaceRoot_copyPortNameForSurfaceInTask(
    IOSurfaceRoot *s, task_t t, IOSurface *surf, uint32_t *out) noexcept {
    return s->copyPortNameForSurfaceInTask(t, surf, out);
}
inline IOMemoryDescriptor *kpi_IOSurface_getMemoryDescriptor(const IOSurface *s) noexcept {
    return s->getMemoryDescriptor();
}
inline uint32_t kpi_IOSurface_getWidth(const IOSurface *s) noexcept { return s->getWidth(); }
inline uint32_t kpi_IOSurface_getHeight(const IOSurface *s) noexcept { return s->getHeight(); }
inline uint32_t kpi_IOSurface_getBytesPerRow(const IOSurface *s) noexcept { return s->getBytesPerRow(); }
inline uint32_t kpi_IOSurface_getPixelFormat(const IOSurface *s) noexcept { return s->getPixelFormat(); }
inline OSObject *kpi_IOSurface_copyValue(const IOSurface *s, const char *k, uint32_t *seed) noexcept {
    return s->copyValue(k, seed);
}
inline IOReturn kpi_IOSurface_setValue(IOSurface *s, const char *k, const OSMetaClassBase *v,
                                       uint32_t *seed) noexcept {
    return s->setValue(k, v, seed);
}
inline bool kpi_IOSurface_tryRetain(const IOSurface *s) noexcept { return s->tryRetain(); }
inline uint32_t kpi_IOSurface_getPlaneCount(const IOSurface *s) noexcept { return s->getPlaneCount(); }
inline uint32_t kpi_IOSurface_getPlaneWidth(const IOSurface *s, uint32_t p) noexcept {
    return s->getPlaneWidth(p);
}
inline uint32_t kpi_IOSurface_getPlaneHeight(const IOSurface *s, uint32_t p) noexcept {
    return s->getPlaneHeight(p);
}
inline uint32_t kpi_IOSurface_getPlaneBytesPerRow(const IOSurface *s, uint32_t p) noexcept {
    return s->getPlaneBytesPerRow(p);
}
inline uint64_t kpi_IOSurface_getPlaneOffset(const IOSurface *s, uint32_t p) noexcept {
    return s->getPlaneOffset(p);
}
inline uint64_t kpi_IOSurface_getBaseOffset(const IOSurface *s) noexcept { return s->getBaseOffset(); }
inline uint32_t kpi_IOSurface_getPlaneBytesPerElement(const IOSurface *s, uint32_t p) noexcept {
    return s->getPlaneBytesPerElement(p);
}
inline uint32_t kpi_IOSurface_getBytesPerElement(const IOSurface *s) noexcept {
    return s->getBytesPerElement();
}
inline uint32_t kpi_IOSurface_getUnlockSeed(const IOSurface *s) noexcept { return s->getUnlockSeed(); }
inline IOSurfaceDeviceCache *kpi_IOSurface_deviceCacheForAccelerator(
    IOSurface *s, void *accel, uint32_t gpuId, uint32_t bufIdx) noexcept {
    return s->deviceCacheForAccelerator(accel, gpuId, bufIdx);
}
inline void kpi_IOSurface_orphanDeviceCache(IOSurface *s, IOSurfaceDeviceCache *c) noexcept {
    s->orphan_device_cache(c);
}
inline uint32_t kpi_IOSurfaceDeviceCache_setCurrent(IOSurfaceDeviceCache *s) noexcept {
    return s->setCurrent();
}
inline void kpi_IOSurfaceDeviceCache_release(const IOSurfaceDeviceCache *s) noexcept {
    s->release();
}

inline IOAVVideoTimingElement *kpi_IOAVVideoTimingElement_withData(
    const IOAVVideoTimingData *d, uint32_t stdType, uint32_t timingStd) noexcept {
    return IOAVVideoTimingElement::withData(
        d, static_cast<IOAVStandardType>(stdType), static_cast<IOAVVideoTimingStandard>(timingStd));
}
inline void kpi_IOAVVideoTimingElement_setIsPreferred(IOAVVideoTimingElement *s, bool p) noexcept {
    s->setIsPreferred(p);
}
inline void kpi_IOAVVideoTimingElement_setColorElements(IOAVVideoTimingElement *s, OSArray *e) noexcept {
    s->setColorElements(e);
}
inline IOAVVideoColorElement *kpi_IOAVVideoColorElement_withCapabilities(
    uint32_t stdType, uint32_t bitDepth, uint32_t pixelEncoding,
    uint32_t dynamicRange, uint32_t eotf, uint32_t colorimetry,
    bool compressed, const OSDictionary *d0, const OSDictionary *d1,
    const OSDictionary *d2, const OSSet *s0) noexcept {
    return IOAVVideoColorElement::withCapabilities(
        static_cast<IOAVStandardType>(stdType), bitDepth,
        static_cast<IOAVVideoPixelEncoding>(pixelEncoding),
        static_cast<IOAVVideoColorDynamicRange>(dynamicRange),
        static_cast<IOAVVideoColorEOTF>(eotf),
        static_cast<IOAVVideoColorimetry>(colorimetry),
        compressed, d0, d1, d2, s0);
}

inline uint64_t now_ns() noexcept {
    uint64_t ticks = 0;
    uint64_t ns = 0;
    kpi_clock_get_uptime(&ticks);
    kpi_absolutetime_to_nanoseconds(ticks, &ns);
    return ns;
}

inline uint64_t deadline_after_ms(uint32_t ms) noexcept {
    uint64_t now = 0;
    uint64_t delta = 0;
    kpi_clock_get_uptime(&now);
    kpi_nanoseconds_to_absolutetime(static_cast<uint64_t>(ms) * 1000000ULL, &delta);
    return now + delta;
}

} // namespace kido_vma2
