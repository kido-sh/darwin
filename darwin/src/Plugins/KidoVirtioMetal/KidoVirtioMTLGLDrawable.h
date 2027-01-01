/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#pragma once

#import "KidoVirtioMTLInternal.h"

@class KidoVirtioMTLDevice;

/*
 * Legacy OpenGL-on-Metal drawable SPI consumed by AppleMetalOpenGLRenderer
 * via -[KidoVirtioMTLDevice newGLDrawable].
 */
KVM_EXPORT
@interface KidoVirtioMTLGLDrawable : NSObject {
@public
    KidoVirtioMTLDevice *_device;
    pthread_mutex_t _lock;
    uint64_t _windowMode;
    unsigned int _surfaceID;
    unsigned int _colorDepthMode;
    unsigned int _width;
    unsigned int _height;
    unsigned int _surfaceWidth;
    unsigned int _surfaceHeight;
    unsigned int _swapRectX;
    unsigned int _swapRectY;
    unsigned int _swapRectW;
    unsigned int _swapRectH;
    int _swapInterval;
    int _swapLimit;
    BOOL _hasKernelSurface;
    CFTypeRef _surfaces[KMTL_GL_SURF_MAX_BUFFERS];
}

- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device;

- (int)setDrawableSurface:(unsigned int)surfaceID
                     mode:(uint64_t)mode
           colorDepthMode:(unsigned int)colorDepthMode
                     face:(unsigned int)face
                    level:(unsigned int)level
                 volatile:(unsigned int)isVolatile
              fixedSource:(unsigned int)fixedSource
             scaleOptions:(unsigned int)scaleOptions
              scaledWidth:(unsigned int)scaledWidth
             scaledHeight:(unsigned int)scaledHeight;
- (int)clearDrawable;
- (int)setSwapRectX:(unsigned int)x y:(unsigned int)y w:(unsigned int)w h:(unsigned int)h;
- (int)setSwapInterval:(int)interval limit:(int)limit;
- (id)lookupIOSurfaceAtIndex:(NSUInteger)index NS_RETURNS_RETAINED;
- (int)signalSharedEvent:(id)event value:(uint64_t)value operation:(unsigned int)operation;

- (unsigned int)width;
- (unsigned int)height;
- (unsigned int)surfaceWidth;
- (unsigned int)surfaceHeight;
- (uint64_t)windowMode;
@end
