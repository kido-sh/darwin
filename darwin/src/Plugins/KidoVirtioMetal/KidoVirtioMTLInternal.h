/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#pragma once

#import <Foundation/Foundation.h>
#include <IOKit/IOKitLib.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include "kmtl_proto.h"

#define KVM_EXPORT __attribute__((visibility("default")))

#if __has_feature(objc_arc)
#define KVM_RETAIN(x)         (x)
#define KVM_RELEASE(x)        do { (void)(x); } while (0)
#define KVM_AUTORELEASE(x)    (x)
#define KVM_SUPER_DEALLOC()   do {} while (0)
#define KVM_UNSAFE            __unsafe_unretained
#define KVM_BRIDGE(t, x)      ((__bridge t)(x))
#define KVM_CF_BRIDGE(x)      ((__bridge id)(x))
#define KVM_DISPATCH_TO_ID(x) ((id)(x))
#define KVM_ID_TO_DISPATCH(x) ((dispatch_data_t)(x))
#else
#define KVM_RETAIN(x)         ([(x) retain])
#define KVM_RELEASE(x)        ([(x) release])
#define KVM_AUTORELEASE(x)    ([(x) autorelease])
#define KVM_SUPER_DEALLOC()   ([super dealloc])
#define KVM_UNSAFE
#define KVM_BRIDGE(t, x)      ((t)(x))
#define KVM_CF_BRIDGE(x)      ((id)(x))
#define KVM_DISPATCH_TO_ID(x) ((id)(x))
#define KVM_ID_TO_DISPATCH(x) ((dispatch_data_t)(x))
#endif

enum {
    KVM_FEATURE_PROFILE_FROZEN   = 10001u,
    KVM_OPT_STITCHING_REFLECTION = 0x20000000u,
    KVM_OPT_FAIL_ON_ARCHIVE_MISS = 1u << 2,
    KVM_WIRE_ALIGN               = 8u,
    KVM_DEF_MAX_CBS              = 64u,
    KVM_DEF_TG_MAX_XY            = 1024u,
    KVM_DEF_TG_MAX_Z             = 64u,
    KVM_DEF_TG_MEM               = 32768u,
    KVM_DEF_EXEC_WIDTH           = 32u,
    KVM_MAX_TEX_DIM_2D           = 16384u,
    KVM_MAX_TEX_DIM_3D           = 2048u,
    KVM_TEX_XFER_CHUNK           = 4u * 1024u * 1024u,
    KVM_BUF_XFER_CHUNK           = 4u * 1024u * 1024u,
    KVM_ERR_BUF_CAP              = 4096u,
    KVM_IOSURF_MAGIC             = 0x4B494F53u,
    KVM_IOSURF_VER               = 1u,
    KVM_FN_TYPE_VERTEX           = 1u,
    KVM_FN_TYPE_FRAGMENT         = 2u,
    KVM_FN_TYPE_KERNEL           = 3u,
    KVM_FN_TYPE_VISIBLE          = 5u,
    KVM_FN_TYPE_INTERSECTION     = 6u,
    KVM_COMPLETION_SPIN_US       = 100u,
};

static inline uint16_t
KvmNormalizeDispatchType(NSUInteger dispatchType)
{
    return (dispatchType == 1u) ? 1u : 0u;
}

static inline void
KvmCpuRelax(void)
{
#if defined(__aarch64__) || defined(__arm64__)
    __asm__ __volatile__("yield" ::: "memory");
#elif defined(__x86_64__) || defined(__i386__)
    __asm__ __volatile__("pause" ::: "memory");
#else
    __asm__ __volatile__("" ::: "memory");
#endif
}

static inline void
KvmGetMachTimebase(mach_timebase_info_data_t *out)
{
    static mach_timebase_info_data_t sTb = { 0u, 0u };
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        if (mach_timebase_info(&sTb) != KERN_SUCCESS || sTb.numer == 0u || sTb.denom == 0u) {
            sTb.numer = 1u;
            sTb.denom = 1u;
        }
    });
    *out = sTb;
}

static inline uint64_t
KvmUsToMachTicks(uint64_t us)
{
    if (us == 0ULL)
        return 0ULL;
    mach_timebase_info_data_t tb;
    KvmGetMachTimebase(&tb);
    uint64_t ns = us * 1000ULL;
    uint64_t ticks = (uint64_t)(((unsigned __int128)ns * (unsigned __int128)tb.denom) /
                                (unsigned __int128)tb.numer);
    return (ticks > 0ULL) ? ticks : 1ULL;
}

static inline size_t
KvmAlign8(size_t n)
{
    return (n + (KVM_WIRE_ALIGN - 1u)) & ~(size_t)(KVM_WIRE_ALIGN - 1u);
}

/* Non-circular prefix matching Kido IOSurface ABI when running on Kido Darwin. */
typedef struct kvm_kido_iosurf_abi {
    uintptr_t _cf_isa;
    uint64_t _cf_info;
    uint32_t magic;
    uint32_t version;
    uint32_t width;
    uint32_t height;
    uint32_t pixel_format;
    uint32_t bytes_per_row;
    uint32_t bytes_per_elem;
    uint32_t has_token;
    uint8_t token[KMTL_IOSURFACE_TOKEN_LEN];
} kvm_kido_iosurf_abi_t;

/* Metal ABI value types for clean-room standalone plugin compilation. */
#ifndef KIDO_VIRTIO_MTL_USE_SYSTEM_METAL_HEADERS

typedef struct {
    NSUInteger x, y, z;
} MTLOrigin;

typedef struct {
    NSUInteger width, height, depth;
} MTLSize;

typedef struct {
    MTLOrigin origin;
    MTLSize size;
} MTLRegion;

typedef struct {
    NSUInteger size;
    NSUInteger align;
} MTLSizeAndAlign;

typedef struct {
    uint8_t red;
    uint8_t green;
    uint8_t blue;
    uint8_t alpha;
} MTLTextureSwizzleChannels;

typedef struct {
    uint64_t _impl;
} MTLResourceID;

typedef struct {
    float x, y;
} MTLSamplePosition;

typedef struct {
    double originX, originY, width, height, znear, zfar;
} MTLViewport;

typedef struct {
    NSUInteger x, y, width, height;
} MTLScissorRect;

typedef struct {
    double red, green, blue, alpha;
} MTLClearColor;

typedef NS_ENUM(NSUInteger, MTLCommandBufferStatus) {
    MTLCommandBufferStatusNotEnqueued = 0,
    MTLCommandBufferStatusEnqueued    = 1,
    MTLCommandBufferStatusCommitted   = 2,
    MTLCommandBufferStatusScheduled   = 3,
    MTLCommandBufferStatusCompleted   = 4,
    MTLCommandBufferStatusError       = 5,
};

typedef NS_ENUM(NSUInteger, MTLDispatchType) {
    MTLDispatchTypeSerial     = 0,
    MTLDispatchTypeConcurrent = 1,
};

typedef NS_ENUM(NSUInteger, MTLStorageMode) {
    MTLStorageModeShared     = 0,
    MTLStorageModeManaged    = 1,
    MTLStorageModePrivate    = 2,
    MTLStorageModeMemoryless = 3,
};

typedef NS_ENUM(NSUInteger, MTLTextureType) {
    MTLTextureType1D                 = 0,
    MTLTextureType1DArray            = 1,
    MTLTextureType2D                 = 2,
    MTLTextureType2DArray            = 3,
    MTLTextureType2DMultisample      = 4,
    MTLTextureTypeCube               = 5,
    MTLTextureTypeCubeArray          = 6,
    MTLTextureType3D                 = 7,
    MTLTextureType2DMultisampleArray = 8,
    MTLTextureTypeTextureBuffer      = 9,
};

#endif /* !KIDO_VIRTIO_MTL_USE_SYSTEM_METAL_HEADERS */

static inline MTLTextureSwizzleChannels
KvmIdentitySwizzle(void)
{
    MTLTextureSwizzleChannels c = { 2u, 3u, 4u, 5u };
    return c;
}

static inline BOOL
KvmSwizzleIsIdentity(MTLTextureSwizzleChannels c)
{
    return c.red == 2u && c.green == 3u && c.blue == 4u && c.alpha == 5u;
}

static inline uint8_t
KvmComposeSwizzleChannel(MTLTextureSwizzleChannels base, uint8_t sel)
{
    switch (sel) {
    case 0u: return 0u;          /* Zero */
    case 1u: return 1u;          /* One */
    case 2u: return base.red;    /* Red */
    case 3u: return base.green;  /* Green */
    case 4u: return base.blue;   /* Blue */
    case 5u: return base.alpha;  /* Alpha */
    default: return sel;
    }
}

static inline MTLTextureSwizzleChannels
KvmComposeSwizzle(MTLTextureSwizzleChannels base, MTLTextureSwizzleChannels overlay)
{
    MTLTextureSwizzleChannels out;
    out.red   = KvmComposeSwizzleChannel(base, overlay.red);
    out.green = KvmComposeSwizzleChannel(base, overlay.green);
    out.blue  = KvmComposeSwizzleChannel(base, overlay.blue);
    out.alpha = KvmComposeSwizzleChannel(base, overlay.alpha);
    return out;
}

static inline NSUInteger
KvmGetUInt(id obj, SEL sel, NSUInteger fallback)
{
    if (!obj || ![obj respondsToSelector:sel])
        return fallback;
    return ((NSUInteger (*)(id, SEL))objc_msgSend)(obj, sel);
}

static inline BOOL
KvmGetBool(id obj, SEL sel, BOOL fallback)
{
    if (!obj || ![obj respondsToSelector:sel])
        return fallback;
    return ((BOOL (*)(id, SEL))objc_msgSend)(obj, sel);
}

static inline float
KvmGetFloat(id obj, SEL sel, float fallback)
{
    if (!obj || ![obj respondsToSelector:sel])
        return fallback;
    return ((float (*)(id, SEL))objc_msgSend)(obj, sel);
}

static inline id
KvmGetObj(id obj, SEL sel)
{
    if (!obj || ![obj respondsToSelector:sel])
        return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
}

static inline MTLTextureSwizzleChannels
KvmGetSwizzle(id desc)
{
    if (!desc || ![desc respondsToSelector:@selector(swizzle)])
        return KvmIdentitySwizzle();
    MTLTextureSwizzleChannels c =
        ((MTLTextureSwizzleChannels (*)(id, SEL))objc_msgSend)(desc, @selector(swizzle));
    if (c.red > 5u || c.green > 5u || c.blue > 5u || c.alpha > 5u)
        return KvmIdentitySwizzle();
    if (c.red == 0u && c.green == 0u && c.blue == 0u && c.alpha == 0u)
        return KvmIdentitySwizzle();
    return c;
}

/* Stock macOS Metal.framework private base class (linked from Metal.tbd or mocked in host tests). */
#ifdef KIDO_VIRTIO_MTL_HOST_TEST
#define KVM_BASE_DEVICE_CLASS KidoVirtioMTLBaseDevice
@interface KidoVirtioMTLBaseDevice : NSObject
@end
#else
#define KVM_BASE_DEVICE_CLASS _MTLDevice
@interface _MTLDevice : NSObject
@end
#endif

@class KidoVirtioMTLArchitecture;
@class KidoVirtioMTLCompiler;
@class KidoVirtioMTLDevice;
@class KidoVirtioMTLBuffer;
@class KidoVirtioMTLTexture;
@class KidoVirtioMTLSamplerState;
@class KidoVirtioMTLDepthStencilState;
@class KidoVirtioMTLComputePipelineState;
@class KidoVirtioMTLRenderPipelineState;
@class KidoVirtioMTLFence;
@class KidoVirtioMTLEvent;
@class KidoVirtioMTLHeap;
@class KidoVirtioMTLBinaryArchive;
@class KidoVirtioMTLPipelineLibrary;
@class KidoVirtioMTLDrawable;
@class KidoVirtioMTLCommandQueue;
@class KidoVirtioMTLCommandBuffer;
@class KidoVirtioMTLComputeCommandEncoder;
@class KidoVirtioMTLRenderCommandEncoder;
@class KidoVirtioMTLParallelRenderCommandEncoder;
@class KidoVirtioMTLBlitCommandEncoder;
