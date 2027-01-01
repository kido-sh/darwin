/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#include <stdint.h>
#include <IOKit/IOService.h>
#include <IOKit/IOMemoryDescriptor.h>
#include <libkern/c++/OSArray.h>
#include <libkern/c++/OSDictionary.h>
#include <libkern/c++/OSSet.h>

/*
 * Private exported (N_EXT) Apple kernel KPIs resolved natively from BootKC by
 * kc-builder (IOSurface.kext, IOAVFamily.kext, IOMobileGraphicsFamily.kext).
 */

class IOSurface;
class IOSurfaceDeviceCache;
class IOSurfaceDeviceCacheList;

using IOSurfaceDeviceCacheControlFunc =
    void (*)(void *refcon, IOSurfaceDeviceCache *cache, uint32_t op, uint64_t arg0, uint64_t arg1);

class IOSurface : public OSObject {
public:
    IOMemoryDescriptor *getMemoryDescriptor(void) const;
    uint32_t getWidth(void) const;
    uint32_t getHeight(void) const;
    uint32_t getBytesPerRow(void) const;
    uint32_t getPixelFormat(void) const;
    OSObject *copyValue(const char *key, uint32_t *outSeed) const;
    IOReturn setValue(const char *key, const OSMetaClassBase *val, uint32_t *outSeed);
    bool tryRetain(void) const;
    uint32_t getPlaneCount(void) const;
    uint32_t getPlaneWidth(uint32_t plane) const;
    uint32_t getPlaneHeight(uint32_t plane) const;
    uint32_t getPlaneBytesPerRow(uint32_t plane) const;
    uint64_t getPlaneOffset(uint32_t plane) const;
    uint64_t getBaseOffset(void) const;
    uint32_t getPlaneBytesPerElement(uint32_t plane) const;
    uint32_t getBytesPerElement(void) const;
    uint32_t getUnlockSeed(void) const;
    IOSurfaceDeviceCache *deviceCacheForAccelerator(void *accelerator, uint32_t gpuId,
                                                    uint32_t bufferIndex);
    void orphan_device_cache(IOSurfaceDeviceCache *cache);
};

class IOSurfaceRoot : public IOService {
public:
    IOSurface *lookupSurface(uint32_t surfaceId, task_t task);
    IOReturn copyPortNameForSurfaceInTask(task_t task, IOSurface *surface, uint32_t *outPortName);
};

class IOSurfaceDeviceCache {
public:
    static IOSurfaceDeviceCache *withSurfaceBufferOnAccelerator(
        IOSurface *surface, void *accelerator, uint32_t gpuId, uint32_t bufferIndex,
        IOSurfaceDeviceCacheList *list);
    void setControlFunc(void *refcon, IOSurfaceDeviceCacheControlFunc fn);
    uint32_t setCurrent(void);
    void release(void) const;
};

/* IOAVFamily enums & timing/color descriptors (unscoped for exact Itanium mangling). */
enum IOAVStandardType : uint32_t {
    kIOAVStandardTypeDisplayPort = 2u,
};
enum IOAVVideoTimingStandard : uint32_t {
    kIOAVVideoTimingStandardCVT = 4u,
};
enum IOAVVideoPixelEncoding : uint32_t {
    kIOAVVideoPixelEncodingRGB444 = 0u,
};
enum IOAVVideoColorDynamicRange : uint32_t {
    kIOAVVideoColorDynamicRangeSDR = 0u,
};
enum IOAVVideoColorEOTF : uint32_t {
    kIOAVVideoColorEOTFSDR = 0u,
};
enum IOAVVideoColorimetry : uint32_t {
    kIOAVVideoColorimetrySRGB = 10u,
};

struct IOAVVideoTimingData {
    uint32_t interlaced;
    uint32_t h_total;
    uint32_t h_active;
    uint32_t h_sync_width;
    uint32_t h_back_porch;
    uint32_t h_front_porch;
    uint32_t h_sync_rate;
    uint32_t h_sync_polarity;
    uint32_t h_pixel_rep;
    uint32_t v_total;
    uint32_t v_active;
    uint32_t v_sync_width;
    uint32_t v_back_porch;
    uint32_t v_front_porch;
    uint32_t v_sync_rate;
    uint32_t v_sync_polarity;
    uint32_t v_pixel_rep;
    uint32_t pixel_clock_hz;
    uint32_t reserved0;
    uint32_t timing_flags;
};
static_assert(sizeof(IOAVVideoTimingData) == 0x50u);

class IOAVVideoColorElement : public OSObject {
public:
    static IOAVVideoColorElement *withCapabilities(
        IOAVStandardType standardType, uint32_t bitDepth,
        IOAVVideoPixelEncoding pixelEncoding,
        IOAVVideoColorDynamicRange dynamicRange,
        IOAVVideoColorEOTF eotf, IOAVVideoColorimetry colorimetry,
        bool compressed, const OSDictionary *d0, const OSDictionary *d1,
        const OSDictionary *d2, const OSSet *s0);
};

class IOAVVideoTimingElement : public OSObject {
public:
    static IOAVVideoTimingElement *withData(
        const IOAVVideoTimingData *data, IOAVStandardType standardType,
        IOAVVideoTimingStandard timingStd);
    void setIsPreferred(bool preferred);
    void setColorElements(OSArray *elements);
};

/*
 * Abstract IOMobileFramebuffer base class (0x90 bytes, 379 vtable slots:
 * 272 inherited from IOService + 107 MFB slots 272..378).
 * Declaring the 103 unused slots pure virtual and overriding all 107 in
 * AppleCLCD2 prevents emitting any reference to non-exported LOC methods.
 */
#define KIDO_MFB_PURE_STUB_9(b) \
    virtual void _mfb_s_##b##_0() = 0; virtual void _mfb_s_##b##_1() = 0; \
    virtual void _mfb_s_##b##_2() = 0; virtual void _mfb_s_##b##_3() = 0; \
    virtual void _mfb_s_##b##_4() = 0; virtual void _mfb_s_##b##_5() = 0; \
    virtual void _mfb_s_##b##_6() = 0; virtual void _mfb_s_##b##_7() = 0; \
    virtual void _mfb_s_##b##_8() = 0;

#define KIDO_MFB_IMPL_STUB_9(b) \
    void _mfb_s_##b##_0() override {} void _mfb_s_##b##_1() override {} \
    void _mfb_s_##b##_2() override {} void _mfb_s_##b##_3() override {} \
    void _mfb_s_##b##_4() override {} void _mfb_s_##b##_5() override {} \
    void _mfb_s_##b##_6() override {} void _mfb_s_##b##_7() override {} \
    void _mfb_s_##b##_8() override {}

class IOMobileFramebuffer : public IOService {
    OSDeclareAbstractStructors(IOMobileFramebuffer)
private:
    uint64_t _mfb_reserved;

public:
    /* Slots 272..280 (9) */
    KIDO_MFB_PURE_STUB_9(a)
    /* Slot 281 */
    virtual uint32_t get_framebuffer_id(void) = 0;
    /* Slots 282..362 (81 = 9 * 9) */
    KIDO_MFB_PURE_STUB_9(b) KIDO_MFB_PURE_STUB_9(c) KIDO_MFB_PURE_STUB_9(d)
    KIDO_MFB_PURE_STUB_9(e) KIDO_MFB_PURE_STUB_9(f) KIDO_MFB_PURE_STUB_9(g)
    KIDO_MFB_PURE_STUB_9(h) KIDO_MFB_PURE_STUB_9(i) KIDO_MFB_PURE_STUB_9(j)
    /* Slots 363..365 */
    virtual uint32_t display_width(void) const = 0;
    virtual uint32_t display_height(void) const = 0;
    virtual void get_display_size(uint32_t *w, uint32_t *h) const = 0;
    /* Slots 366..378 (13 = 9 + 4) */
    KIDO_MFB_PURE_STUB_9(k)
    virtual void _mfb_s_l_0() = 0;
    virtual void _mfb_s_l_1() = 0;
    virtual void _mfb_s_l_2() = 0;
    virtual void _mfb_s_l_3() = 0;
};
static_assert(sizeof(IOMobileFramebuffer) == 0x90u);

class AppleCLCD2 : public IOMobileFramebuffer {
    OSDeclareDefaultStructors(AppleCLCD2)
public:
    KIDO_MFB_IMPL_STUB_9(a)
    uint32_t get_framebuffer_id(void) override { return 1u; }
    KIDO_MFB_IMPL_STUB_9(b) KIDO_MFB_IMPL_STUB_9(c) KIDO_MFB_IMPL_STUB_9(d)
    KIDO_MFB_IMPL_STUB_9(e) KIDO_MFB_IMPL_STUB_9(f) KIDO_MFB_IMPL_STUB_9(g)
    KIDO_MFB_IMPL_STUB_9(h) KIDO_MFB_IMPL_STUB_9(i) KIDO_MFB_IMPL_STUB_9(j)
    uint32_t display_width(void) const override { return 0u; }
    uint32_t display_height(void) const override { return 0u; }
    void get_display_size(uint32_t *w, uint32_t *h) const override {
        if (w) *w = 0u;
        if (h) *h = 0u;
    }
    KIDO_MFB_IMPL_STUB_9(k)
    void _mfb_s_l_0() override {}
    void _mfb_s_l_1() override {}
    void _mfb_s_l_2() override {}
    void _mfb_s_l_3() override {}
};

#undef KIDO_MFB_PURE_STUB_9
#undef KIDO_MFB_IMPL_STUB_9
