/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#pragma once

#import "KidoVirtioMTLDevice.h"

@interface KidoVirtioMTLDrawable : NSObject {
@public
    KidoVirtioMTLDevice *_device;
    uint64_t _surfaceHandle;
    uint64_t _drawableID;
    KidoVirtioMTLTexture *_texture;
    BOOL _presented;
}
- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
                 surfaceHandle:(uint64_t)surfaceHandle
                    drawableID:(uint64_t)drawableID
                       texture:(KidoVirtioMTLTexture *)texture;
- (id)texture;
- (NSUInteger)drawableID;
- (uint64_t)kidoSurfaceHandle;
- (void)present;
- (void)presentAtTime:(double)presentationTime;
- (void)presentAfterMinimumDuration:(double)duration;
@end

@interface KidoVirtioMTLDevice (KidoVirtioMTLSurface)
- (id)newTextureWithDescriptor:(id)descriptor iosurface:(void *)iosurface plane:(NSUInteger)plane;
- (id)newTextureWithDescriptor:(id)descriptor iosurface:(void *)iosurface plane:(NSUInteger)plane slice:(NSUInteger)slice;
- (id)newTextureWithDescriptor:(id)descriptor iosurface:(void *)iosurface plane:(NSUInteger)plane slice:(NSUInteger)slice options:(NSUInteger)options;
- (uint64_t)kidoCreateDisplaySurfaceWidth:(uint32_t)width
                                   height:(uint32_t)height
                              pixelFormat:(uint32_t)pixelFormat
                            drawableCount:(uint32_t)drawableCount
                                    flags:(uint32_t)flags
                                  outInfo:(struct kmtl_surface_info *)outInfo;
- (void)kidoDestroyDisplaySurface:(uint64_t)surfaceHandle;
- (KidoVirtioMTLDrawable *)kidoAcquireDrawableForSurface:(uint64_t)surfaceHandle;
@end
