/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMTLGLDrawable.h"
#import "KidoVirtioMTLDevice.h"
#import "KidoVirtioMTLResources.h"
#import "KidoVirtioMTLTransport.h"
#include <dlfcn.h>
#include <string.h>

typedef CFTypeRef (*kvm_iosurf_lookup_fn)(uint32_t);
typedef CFTypeRef (*kvm_iosurf_create_fn)(CFDictionaryRef);
typedef uint32_t (*kvm_iosurf_get_id_fn)(CFTypeRef);

static uint32_t
KvmGetRealIOSurfaceID(CFTypeRef surface)
{
    if (!surface)
        return 0u;
    static kvm_iosurf_get_id_fn sGetID = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceGetID");
        memcpy(&sGetID, &p, sizeof(p));
    });
    return sGetID ? sGetID(surface) : 0u;
}

static CFTypeRef
KvmLookupIOSurfaceByID(uint32_t surfaceID)
{
    if (surfaceID == 0u)
        return NULL;
    static kvm_iosurf_lookup_fn sLookup = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceLookup");
        memcpy(&sLookup, &p, sizeof(p));
    });
    return sLookup ? sLookup(surfaceID) : NULL;
}

static CFTypeRef
KvmCreateBackingIOSurface(uint32_t width, uint32_t height)
{
    if (width == 0u || height == 0u)
        return NULL;
    static kvm_iosurf_create_fn sCreate = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceCreate");
        memcpy(&sCreate, &p, sizeof(p));
    });
    if (!sCreate)
        return NULL;

    const uint32_t bpe = 4u;
    const uint32_t bpr = ((width * bpe) + 63u) & ~63u;
    const uint64_t allocSize = (uint64_t)bpr * (uint64_t)height;
    if (allocSize == 0ULL || allocSize > (256ULL * 1024ULL * 1024ULL))
        return NULL;

    /* BGRA8888 ('BGRA' = 0x42475241) matches AppleMetalOpenGLRenderer default window surfaces. */
    NSDictionary *props = [NSDictionary dictionaryWithObjectsAndKeys:
        [NSNumber numberWithUnsignedInt:width], @"IOSurfaceWidth",
        [NSNumber numberWithUnsignedInt:height], @"IOSurfaceHeight",
        [NSNumber numberWithUnsignedInt:bpe], @"IOSurfaceBytesPerElement",
        [NSNumber numberWithUnsignedInt:bpr], @"IOSurfaceBytesPerRow",
        [NSNumber numberWithUnsignedLongLong:allocSize], @"IOSurfaceAllocSize",
        [NSNumber numberWithUnsignedInt:0x42475241u], @"IOSurfacePixelFormat",
        [NSNumber numberWithBool:YES], @"IOSurfaceIsGlobal",
        nil];
    return sCreate(KVM_BRIDGE(CFDictionaryRef, props));
}

@implementation KidoVirtioMTLGLDrawable

- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
{
    if (!device) {
        KVM_RELEASE(self);
        return nil;
    }
    self = [super init];
    if (!self)
        return nil;

    pthread_mutex_init(&_lock, NULL);
    _device = KVM_RETAIN(device);
    _windowMode = 0ULL;
    _surfaceID = 0u;
    _colorDepthMode = 0u;
    _width = 0u;
    _height = 0u;
    _surfaceWidth = 0u;
    _surfaceHeight = 0u;
    _swapRectX = 0u;
    _swapRectY = 0u;
    _swapRectW = 0u;
    _swapRectH = 0u;
    _swapInterval = 0;
    _swapLimit = 0;
    _hasKernelSurface = NO;
    memset(_surfaces, 0, sizeof(_surfaces));
    return self;
}

- (void)dealloc
{
    [self clearDrawable];
    pthread_mutex_destroy(&_lock);
    KVM_RELEASE(_device);
    _device = nil;
    KVM_SUPER_DEALLOC();
}

- (int)setDrawableSurface:(unsigned int)surfaceID
                     mode:(uint64_t)mode
           colorDepthMode:(unsigned int)colorDepthMode
                     face:(unsigned int)face
                    level:(unsigned int)level
                 volatile:(unsigned int)isVolatile
              fixedSource:(unsigned int)fixedSource
             scaleOptions:(unsigned int)scaleOptions
              scaledWidth:(unsigned int)scaledWidth
             scaledHeight:(unsigned int)scaledHeight
{
    (void)face;
    (void)level;
    (void)isVolatile;
    (void)fixedSource;
    (void)scaleOptions;

    uint32_t qw = 0u;
    uint32_t qh = 0u;
    uint32_t qmode = 0u;
    BOOL hasKernelSurface = [_device kidoQueryGLSurface:surfaceID
                                               outWidth:&qw
                                              outHeight:&qh
                                                outMode:&qmode];
    CFTypeRef directSurf = NULL;
    unsigned int w = 0u;
    unsigned int h = 0u;

    if (hasKernelSurface && qw > 0u && qh > 0u) {
        w = qw;
        h = qh;
    } else if (!hasKernelSurface) {
        directSurf = KvmLookupIOSurfaceByID(surfaceID);
        if (directSurf) {
            uint32_t sw = 0u;
            uint32_t sh = 0u;
            if (KvmIOSurfaceGetMetadata((void *)directSurf, 0u, &sw, &sh, NULL, NULL) &&
                sw > 0u && sh > 0u) {
                w = sw;
                h = sh;
            }
        }
    }

    unsigned int sw = (scaledWidth > 0u) ? scaledWidth : w;
    unsigned int sh = (scaledHeight > 0u) ? scaledHeight : h;
    if (w == 0u || h == 0u) {
        w = (sw > 0u) ? sw : 1u;
        h = (sh > 0u) ? sh : 1u;
    }
    if (sw == 0u || sh == 0u) {
        sw = w;
        sh = h;
    }

    CFTypeRef oldSurfaces[KMTL_GL_SURF_MAX_BUFFERS];
    memset(oldSurfaces, 0, sizeof(oldSurfaces));
    unsigned int oldSurfaceID = 0u;
    BOOL resetSurfaces = NO;

    pthread_mutex_lock(&_lock);
    if (_surfaceID != surfaceID || _width != w || _height != h ||
        _colorDepthMode != colorDepthMode || directSurf != NULL) {
        resetSurfaces = YES;
        oldSurfaceID = _surfaceID;
        for (uint32_t i = 0u; i < KMTL_GL_SURF_MAX_BUFFERS; ++i) {
            oldSurfaces[i] = _surfaces[i];
            _surfaces[i] = NULL;
        }
        if (directSurf) {
            _surfaces[0] = directSurf;
            directSurf = NULL;
        }
    }
    _surfaceID = surfaceID;
    _windowMode = mode;
    _colorDepthMode = colorDepthMode;
    _width = w;
    _height = h;
    _surfaceWidth = sw;
    _surfaceHeight = sh;
    _hasKernelSurface = hasKernelSurface;
    pthread_mutex_unlock(&_lock);

    if (directSurf)
        CFRelease(directSurf);
    if (resetSurfaces) {
        if (oldSurfaceID != 0u && oldSurfaceID != surfaceID)
            [_device kidoClearGLSurface:oldSurfaceID];
        for (uint32_t i = 0u; i < KMTL_GL_SURF_MAX_BUFFERS; ++i) {
            if (oldSurfaces[i])
                CFRelease(oldSurfaces[i]);
        }
    }
    return kIOReturnSuccess;
}

- (int)clearDrawable
{
    CFTypeRef oldSurfaces[KMTL_GL_SURF_MAX_BUFFERS];
    memset(oldSurfaces, 0, sizeof(oldSurfaces));
    unsigned int oldSurfaceID = 0u;

    pthread_mutex_lock(&_lock);
    oldSurfaceID = _surfaceID;
    for (uint32_t i = 0u; i < KMTL_GL_SURF_MAX_BUFFERS; ++i) {
        oldSurfaces[i] = _surfaces[i];
        _surfaces[i] = NULL;
    }
    _surfaceID = 0u;
    _windowMode = 0ULL;
    _colorDepthMode = 0u;
    _width = 0u;
    _height = 0u;
    _surfaceWidth = 0u;
    _surfaceHeight = 0u;
    _hasKernelSurface = NO;
    pthread_mutex_unlock(&_lock);

    if (oldSurfaceID != 0u)
        [_device kidoClearGLSurface:oldSurfaceID];
    for (uint32_t i = 0u; i < KMTL_GL_SURF_MAX_BUFFERS; ++i) {
        if (oldSurfaces[i])
            CFRelease(oldSurfaces[i]);
    }
    return kIOReturnSuccess;
}

- (int)setSwapRectX:(unsigned int)x y:(unsigned int)y w:(unsigned int)w h:(unsigned int)h
{
    pthread_mutex_lock(&_lock);
    _swapRectX = x;
    _swapRectY = y;
    _swapRectW = w;
    _swapRectH = h;
    pthread_mutex_unlock(&_lock);
    return kIOReturnSuccess;
}

- (int)setSwapInterval:(int)interval limit:(int)limit
{
    pthread_mutex_lock(&_lock);
    _swapInterval = interval;
    _swapLimit = limit;
    pthread_mutex_unlock(&_lock);
    return kIOReturnSuccess;
}

- (id)lookupIOSurfaceAtIndex:(NSUInteger)index
{
    const uint32_t slot = (uint32_t)(index % KMTL_GL_SURF_MAX_BUFFERS);
    CFTypeRef surf = NULL;
    unsigned int sid = 0u;
    unsigned int w = 0u;
    unsigned int h = 0u;
    BOOL shouldCreate = NO;

    pthread_mutex_lock(&_lock);
    if (_surfaces[slot]) {
        surf = CFRetain(_surfaces[slot]);
    } else if (_hasKernelSurface && _surfaceID != 0u && _width > 0u && _height > 0u) {
        sid = _surfaceID;
        w = _width;
        h = _height;
        shouldCreate = YES;
    }
    pthread_mutex_unlock(&_lock);

    if (!surf && shouldCreate) {
        CFTypeRef created = KvmCreateBackingIOSurface(w, h);
        if (created) {
            const uint32_t iosurfID = KvmGetRealIOSurfaceID(created);
            pthread_mutex_lock(&_lock);
            if (_surfaceID == sid && _width == w && _height == h) {
                if (!_surfaces[slot]) {
                    _surfaces[slot] = created;
                    created = NULL;
                }
                surf = CFRetain(_surfaces[slot]);
            }
            pthread_mutex_unlock(&_lock);

            if (created) {
                CFRelease(created);
            } else if (iosurfID != 0u) {
                [_device kidoBindGLSurface:sid index:slot iosurfaceID:iosurfID];
            }
        }
    }

    if (!surf)
        return nil;
#if __has_feature(objc_arc)
    return (__bridge_transfer id)surf;
#else
    return (id)surf;
#endif
}

- (int)signalSharedEvent:(id)event value:(uint64_t)value operation:(unsigned int)operation
{
    (void)operation;
    if (event && [event respondsToSelector:@selector(setSignaledValue:)]) {
        [(KidoVirtioMTLEvent *)event setSignaledValue:value];
    }
    return kIOReturnSuccess;
}

- (unsigned int)width
{
    pthread_mutex_lock(&_lock);
    unsigned int v = _width;
    pthread_mutex_unlock(&_lock);
    return v;
}

- (unsigned int)height
{
    pthread_mutex_lock(&_lock);
    unsigned int v = _height;
    pthread_mutex_unlock(&_lock);
    return v;
}

- (unsigned int)surfaceWidth
{
    pthread_mutex_lock(&_lock);
    unsigned int v = _surfaceWidth;
    pthread_mutex_unlock(&_lock);
    return v;
}

- (unsigned int)surfaceHeight
{
    pthread_mutex_lock(&_lock);
    unsigned int v = _surfaceHeight;
    pthread_mutex_unlock(&_lock);
    return v;
}

- (uint64_t)windowMode
{
    pthread_mutex_lock(&_lock);
    uint64_t v = _windowMode;
    pthread_mutex_unlock(&_lock);
    return v;
}

@end
