/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room IOSurface.framework API + 128-bit VirtioMetal capability token bridge.
 */
#pragma once
#ifndef KIDO_IOSURFACE_H
#define KIDO_IOSURFACE_H

#include <CoreFoundation/CoreFoundation.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KIDO_IOSURF_MAGIC 0x4B494F53u /* "KIOS" */
#define KIDO_IOSURF_VER 1u
#define KIDO_IOSURF_TOK_LEN 16u
#define KIDO_IOSURF_XPC_MAGIC 0x58494F53u /* "XIOS" */

/* Shared non-circular ABI header placed at offset 0 of clean-room IOSurface objects.
 * Begins with the 16-byte CFRuntimeBase layout so IOSurfaceRef is a real CoreFoundation
 * toll-free object supporting CFRetain/CFRelease/CFGetTypeID and ObjC retain/release. */
typedef struct kido_iosurface_abi {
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
    uint8_t token[KIDO_IOSURF_TOK_LEN];
} kido_iosurface_abi_t;

typedef struct kido_iosurface_xpc {
    uint32_t magic;
    uint32_t version;
    uint32_t width;
    uint32_t height;
    uint32_t pixel_format;
    uint32_t bytes_per_row;
    uint32_t bytes_per_elem;
    uint32_t flags;
    uint8_t token[KIDO_IOSURF_TOK_LEN];
} kido_iosurface_xpc_t;

typedef struct __KidoIOSurface *KidoIOSurfaceRef;

#ifndef KIDO_IOSURFACE_NO_APPLE_ALIAS
#if !defined(_IOSURFACE_REF_H) && !defined(__IOSURFACE_REF_H__)
typedef KidoIOSurfaceRef IOSurfaceRef;
typedef uint32_t IOSurfaceID;
typedef uint32_t IOSurfaceLockOptions;
enum {
    kIOSurfaceLockReadOnly  = 0x00000001u,
    kIOSurfaceLockAvoidSync = 0x00000002u,
};
#endif
#endif

#define KIDO_IOSURF_EXPORT __attribute__((visibility("default")))

/* Clean-room property keys for KidoIOSurfaceCreate / IOSurfaceCreate. */
KIDO_IOSURF_EXPORT extern const CFStringRef kKidoIOSurfaceWidth;
KIDO_IOSURF_EXPORT extern const CFStringRef kKidoIOSurfaceHeight;
KIDO_IOSURF_EXPORT extern const CFStringRef kKidoIOSurfaceBytesPerRow;
KIDO_IOSURF_EXPORT extern const CFStringRef kKidoIOSurfaceBytesPerElem;
KIDO_IOSURF_EXPORT extern const CFStringRef kKidoIOSurfacePixelFormat;
KIDO_IOSURF_EXPORT extern const CFStringRef kKidoIOSurfaceAllocSize;
KIDO_IOSURF_EXPORT extern const CFStringRef kKidoIOSurfaceColorSpace;

#ifndef KIDO_IOSURFACE_NO_APPLE_ALIAS
#if !defined(_IOSURFACE_API_H) && !defined(__IOSURFACE_API_H__)
KIDO_IOSURF_EXPORT extern const CFStringRef kIOSurfaceWidth;
KIDO_IOSURF_EXPORT extern const CFStringRef kIOSurfaceHeight;
KIDO_IOSURF_EXPORT extern const CFStringRef kIOSurfaceBytesPerRow;
KIDO_IOSURF_EXPORT extern const CFStringRef kIOSurfaceBytesPerElement;
KIDO_IOSURF_EXPORT extern const CFStringRef kIOSurfacePixelFormat;
KIDO_IOSURF_EXPORT extern const CFStringRef kIOSurfaceAllocSize;
KIDO_IOSURF_EXPORT extern const CFStringRef kIOSurfaceColorSpace;
#endif
#endif

KIDO_IOSURF_EXPORT CFTypeID KidoIOSurfaceGetTypeID(void);
KIDO_IOSURF_EXPORT KidoIOSurfaceRef KidoIOSurfaceCreate(CFDictionaryRef properties);
KIDO_IOSURF_EXPORT KidoIOSurfaceRef KidoIOSurfaceCreateWithToken(const uint8_t token[KIDO_IOSURF_TOK_LEN],
                                                                 uint32_t width,
                                                                 uint32_t height,
                                                                 uint32_t pixelFormat,
                                                                 uint32_t bytesPerRow);
KIDO_IOSURF_EXPORT KidoIOSurfaceRef KidoIOSurfaceRetain(KidoIOSurfaceRef surface);
KIDO_IOSURF_EXPORT void KidoIOSurfaceRelease(KidoIOSurfaceRef surface);

KIDO_IOSURF_EXPORT size_t KidoIOSurfaceGetWidth(KidoIOSurfaceRef surface);
KIDO_IOSURF_EXPORT size_t KidoIOSurfaceGetHeight(KidoIOSurfaceRef surface);
KIDO_IOSURF_EXPORT uint32_t KidoIOSurfaceGetPixelFormat(KidoIOSurfaceRef surface);
KIDO_IOSURF_EXPORT size_t KidoIOSurfaceGetBytesPerRow(KidoIOSurfaceRef surface);
KIDO_IOSURF_EXPORT size_t KidoIOSurfaceGetBytesPerElem(KidoIOSurfaceRef surface);
KIDO_IOSURF_EXPORT size_t KidoIOSurfaceGetAllocSize(KidoIOSurfaceRef surface);
KIDO_IOSURF_EXPORT void *KidoIOSurfaceGetBaseAddress(KidoIOSurfaceRef surface);
KIDO_IOSURF_EXPORT uint32_t KidoIOSurfaceGetID(KidoIOSurfaceRef surface);

KIDO_IOSURF_EXPORT int32_t KidoIOSurfaceLock(KidoIOSurfaceRef surface, uint32_t options, uint32_t *seed);
KIDO_IOSURF_EXPORT int32_t KidoIOSurfaceUnlock(KidoIOSurfaceRef surface, uint32_t options, uint32_t *seed);
KIDO_IOSURF_EXPORT int32_t KidoIOSurfaceSetPurgeable(KidoIOSurfaceRef surface, uint32_t newState, uint32_t *oldState);
KIDO_IOSURF_EXPORT void KidoIOSurfaceSetValue(KidoIOSurfaceRef surface, CFStringRef key, CFTypeRef value);
KIDO_IOSURF_EXPORT CFTypeRef KidoIOSurfaceCopyValue(KidoIOSurfaceRef surface, CFStringRef key);
KIDO_IOSURF_EXPORT void KidoIOSurfaceIncUseCount(KidoIOSurfaceRef surface);
KIDO_IOSURF_EXPORT void KidoIOSurfaceDecUseCount(KidoIOSurfaceRef surface);
KIDO_IOSURF_EXPORT bool KidoIOSurfaceIsInUse(KidoIOSurfaceRef surface);

/* 128-bit unforgeable capability token transport. */
KIDO_IOSURF_EXPORT bool KidoIOSurfaceHasToken(KidoIOSurfaceRef surface);
KIDO_IOSURF_EXPORT bool KidoIOSurfaceGetToken(KidoIOSurfaceRef surface, uint8_t outToken[KIDO_IOSURF_TOK_LEN]);
KIDO_IOSURF_EXPORT bool KidoIOSurfaceSetToken(KidoIOSurfaceRef surface, const uint8_t token[KIDO_IOSURF_TOK_LEN]);
KIDO_IOSURF_EXPORT void *KidoIOSurfaceCreateXPCObject(KidoIOSurfaceRef surface);
KIDO_IOSURF_EXPORT KidoIOSurfaceRef KidoIOSurfaceLookupFromXPC(void *xobj);
KIDO_IOSURF_EXPORT void KidoIOSurfaceReleaseXPCObject(void *xobj);

#ifndef KIDO_IOSURFACE_NO_APPLE_ALIAS
#if !defined(_IOSURFACE_API_H) && !defined(__IOSURFACE_API_H__)
KIDO_IOSURF_EXPORT CFTypeID IOSurfaceGetTypeID(void);
KIDO_IOSURF_EXPORT IOSurfaceRef IOSurfaceCreate(CFDictionaryRef properties);
KIDO_IOSURF_EXPORT size_t IOSurfaceGetWidth(IOSurfaceRef surface);
KIDO_IOSURF_EXPORT size_t IOSurfaceGetHeight(IOSurfaceRef surface);
KIDO_IOSURF_EXPORT OSType IOSurfaceGetPixelFormat(IOSurfaceRef surface);
KIDO_IOSURF_EXPORT size_t IOSurfaceGetBytesPerRow(IOSurfaceRef surface);
KIDO_IOSURF_EXPORT size_t IOSurfaceGetBytesPerElement(IOSurfaceRef surface);
KIDO_IOSURF_EXPORT size_t IOSurfaceGetAllocSize(IOSurfaceRef surface);
KIDO_IOSURF_EXPORT void *IOSurfaceGetBaseAddress(IOSurfaceRef surface);
KIDO_IOSURF_EXPORT IOSurfaceID IOSurfaceGetID(IOSurfaceRef surface);
KIDO_IOSURF_EXPORT int32_t IOSurfaceLock(IOSurfaceRef surface, IOSurfaceLockOptions options, uint32_t *seed);
KIDO_IOSURF_EXPORT int32_t IOSurfaceUnlock(IOSurfaceRef surface, IOSurfaceLockOptions options, uint32_t *seed);
KIDO_IOSURF_EXPORT int32_t IOSurfaceSetPurgeable(IOSurfaceRef surface, uint32_t newState, uint32_t *oldState);
KIDO_IOSURF_EXPORT void IOSurfaceSetValue(IOSurfaceRef surface, CFStringRef key, CFTypeRef value);
KIDO_IOSURF_EXPORT CFTypeRef IOSurfaceCopyValue(IOSurfaceRef surface, CFStringRef key);
KIDO_IOSURF_EXPORT void IOSurfaceIncrementUseCount(IOSurfaceRef surface);
KIDO_IOSURF_EXPORT void IOSurfaceDecrementUseCount(IOSurfaceRef surface);
KIDO_IOSURF_EXPORT Boolean IOSurfaceIsInUse(IOSurfaceRef surface);
KIDO_IOSURF_EXPORT void *IOSurfaceCreateXPCObject(IOSurfaceRef surface);
KIDO_IOSURF_EXPORT IOSurfaceRef IOSurfaceLookupFromXPCObject(void *xobj);
#endif
#endif

#ifdef __cplusplus
}
#endif
#endif /* KIDO_IOSURFACE_H */
