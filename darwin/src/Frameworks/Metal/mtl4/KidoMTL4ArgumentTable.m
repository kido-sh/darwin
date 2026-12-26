/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoMTL4Internal.h"
#include <string.h>

@implementation KidoMTL4ArgumentTable

- (instancetype)initWithDevice:(KidoMTLDevice *)device
                    descriptor:(MTL4ArgumentTableDescriptor *)descriptor
                         error:(NSError **)error
{
    if (!device || !descriptor) {
        if (error)
            *error = KidoMakeError(MTLDeviceErrorDomain, KMTL_ERR_INVAL, NULL, 0,
                                   @"invalid argument table descriptor");
        KMTL4_RELEASE(self);
        return nil;
    }
    if (descriptor.maxBufferBindCount > KMTL_MAX_BUFFER_SLOTS ||
        descriptor.maxTextureBindCount > KMTL_MAX_TEXTURE_SLOTS ||
        descriptor.maxSamplerStateBindCount > KMTL_MAX_SAMPLER_SLOTS) {
        if (error)
            *error = KidoMakeError(MTLDeviceErrorDomain, KMTL_ERR_INVAL, NULL, 0,
                                   @"argument table bind count exceeds hardware maximum");
        KMTL4_RELEASE(self);
        return nil;
    }

    self = [super init];
    if (self) {
        _device = KMTL4_RETAIN(device);
        _label = [descriptor.label copy];
        _maxBufferCount = descriptor.maxBufferBindCount;
        _maxTextureCount = descriptor.maxTextureBindCount;
        _maxSamplerCount = descriptor.maxSamplerStateBindCount;
        _supportAttributeStrides = descriptor.supportAttributeStrides;
        memset(_bufSlots, 0, sizeof(_bufSlots));
        memset(_texHandles, 0, sizeof(_texHandles));
        memset(_sampHandles, 0, sizeof(_sampHandles));
        _bufBoundMask = 0;
        _bufDirtyMask = 0;
        _texBoundMask[0] = 0;
        _texBoundMask[1] = 0;
        _texDirtyMask[0] = 0;
        _texDirtyMask[1] = 0;
        _sampBoundMask = 0;
        _sampDirtyMask = 0;
        _generation = 1;
        _bufGen = 1;
        _texGen = 1;
        _sampGen = 1;
    }
    if (error)
        *error = nil;
    return self;
}

- (void)dealloc
{
    KMTL4_RELEASE(_label);
    KMTL4_RELEASE(_device);
    KMTL4_SUPER_DEALLOC();
}

- (id<MTLDevice>)device { return _device; }
- (NSString *)label { return _label; }

- (void)kidoApplyBufferSlot:(NSUInteger)index
                       kind:(uint8_t)kind
                     handle:(uint64_t)handle
                     offset:(uint64_t)offset
                     stride:(uint64_t)stride
                    rawAddr:(MTLGPUAddress)rawAddr
                 cachedBase:(uint64_t)cachedBase
                  cachedEnd:(uint64_t)cachedEnd
                  cachedGen:(uint64_t)cachedGen
{
    KidoMTL4ArgBufSlot *s = &_bufSlots[index];
    if (s->kind == kind && s->handle == handle && s->offset == offset && s->stride == stride)
        return;
    s->kind = kind;
    s->handle = handle;
    s->offset = offset;
    s->stride = stride;
    s->rawAddr = rawAddr;
    s->cachedBase = cachedBase;
    s->cachedEnd = cachedEnd;
    s->cachedGen = cachedGen;

    uint32_t bit = (1u << (uint32_t)index);
    if (kind != KMTL4_SLOT_NONE && handle != 0)
        _bufBoundMask |= bit;
    else
        _bufBoundMask &= ~bit;
    _bufDirtyMask |= bit;
    _bufGen++;
    _generation++;
}

- (void)kidoResolveAndSetAddress:(MTLGPUAddress)gpuAddress
                          stride:(NSUInteger)stride
                         atIndex:(NSUInteger)bindingIndex
{
    if (gpuAddress == 0) {
        [self kidoApplyBufferSlot:bindingIndex kind:KMTL4_SLOT_NONE handle:0 offset:0 stride:0
                          rawAddr:0 cachedBase:0 cachedEnd:0 cachedGen:0];
        return;
    }

    KidoMTL4ArgBufSlot *s = &_bufSlots[bindingIndex];
    uint64_t curGen = [_device kidoBufAddrGen];
    if (__builtin_expect((s->kind == KMTL4_SLOT_ADDR || s->kind == KMTL4_SLOT_ACCEL) &&
                         s->cachedGen == curGen &&
                         gpuAddress >= s->cachedBase &&
                         gpuAddress < s->cachedEnd, 1)) {
        uint64_t off = (s->kind == KMTL4_SLOT_ACCEL) ? 0ULL : (gpuAddress - s->cachedBase);
        [self kidoApplyBufferSlot:bindingIndex
                             kind:s->kind
                           handle:s->handle
                           offset:off
                           stride:(uint64_t)stride
                          rawAddr:gpuAddress
                       cachedBase:s->cachedBase
                        cachedEnd:s->cachedEnd
                        cachedGen:curGen];
        return;
    }

    uint64_t h = 0, off = 0, base = 0, end = 0, gen = 0;
    BOOL isAccel = NO;
    if (![_device kidoResolveGPUAddress:gpuAddress
                              outHandle:&h
                              outOffset:&off
                            outBaseAddr:&base
                             outEndAddr:&end
                            outAddrGen:&gen
                           outNoCopyBuf:NULL
                       outIsAccelStruct:&isAccel]) {
        [self kidoApplyBufferSlot:bindingIndex kind:KMTL4_SLOT_NONE handle:0 offset:0 stride:0
                          rawAddr:0 cachedBase:0 cachedEnd:0 cachedGen:0];
        return;
    }
    uint8_t slotKind = isAccel ? KMTL4_SLOT_ACCEL : KMTL4_SLOT_ADDR;
    [self kidoApplyBufferSlot:bindingIndex
                         kind:slotKind
                       handle:h
                       offset:(isAccel ? 0ULL : off)
                       stride:(uint64_t)stride
                      rawAddr:gpuAddress
                   cachedBase:base
                    cachedEnd:end
                    cachedGen:gen];
}

- (void)setAddress:(MTLGPUAddress)gpuAddress atIndex:(NSUInteger)bindingIndex
{
    if (bindingIndex >= _maxBufferCount)
        return;
    [self kidoResolveAndSetAddress:gpuAddress stride:0 atIndex:bindingIndex];
}

- (void)setAddress:(MTLGPUAddress)gpuAddress
   attributeStride:(NSUInteger)stride
           atIndex:(NSUInteger)bindingIndex
{
    if (!_supportAttributeStrides || bindingIndex >= _maxBufferCount)
        return;
    [self kidoResolveAndSetAddress:gpuAddress stride:stride atIndex:bindingIndex];
}

- (void)setResource:(MTLResourceID)resourceID atBufferIndex:(NSUInteger)bindingIndex
{
    if (bindingIndex >= _maxBufferCount)
        return;
    uint64_t h = resourceID._impl;
    uint8_t kind = KMTL4_SLOT_NONE;
    if (h != 0)
        kind = [_device kidoIsAccelStructHandle:h] ? KMTL4_SLOT_ACCEL : KMTL4_SLOT_RESOURCE;
    [self kidoApplyBufferSlot:bindingIndex kind:kind handle:h offset:0 stride:0
                      rawAddr:0 cachedBase:0 cachedEnd:0 cachedGen:0];
}

- (void)setTexture:(MTLResourceID)resourceID atIndex:(NSUInteger)bindingIndex
{
    if (bindingIndex >= _maxTextureCount)
        return;
    uint64_t h = resourceID._impl;
    if (_texHandles[bindingIndex] == h)
        return;
    _texHandles[bindingIndex] = h;
    NSUInteger word = bindingIndex >> 6;
    uint64_t bit = (1ULL << (bindingIndex & 63u));
    if (h != 0)
        _texBoundMask[word] |= bit;
    else
        _texBoundMask[word] &= ~bit;
    _texDirtyMask[word] |= bit;
    _texGen++;
    _generation++;
}

- (void)setSamplerState:(MTLResourceID)resourceID atIndex:(NSUInteger)bindingIndex
{
    if (bindingIndex >= _maxSamplerCount)
        return;
    uint64_t h = resourceID._impl;
    if (_sampHandles[bindingIndex] == h)
        return;
    _sampHandles[bindingIndex] = h;
    uint16_t bit = (uint16_t)(1u << (uint32_t)bindingIndex);
    if (h != 0)
        _sampBoundMask |= bit;
    else
        _sampBoundMask &= (uint16_t)~bit;
    _sampDirtyMask |= bit;
    _sampGen++;
    _generation++;
}

- (uint64_t)kidoGeneration { return _generation; }
- (uint64_t)kidoBufGen { return _bufGen; }
- (uint64_t)kidoTexGen { return _texGen; }
- (uint64_t)kidoSampGen { return _sampGen; }
- (uint32_t)kidoBufBoundMask { return _bufBoundMask; }
- (uint32_t)kidoBufDirtyMask { return _bufDirtyMask; }
- (uint64_t)kidoTexBoundMaskLow { return _texBoundMask[0]; }
- (uint64_t)kidoTexBoundMaskHigh { return _texBoundMask[1]; }
- (uint64_t)kidoTexDirtyMaskLow { return _texDirtyMask[0]; }
- (uint64_t)kidoTexDirtyMaskHigh { return _texDirtyMask[1]; }
- (uint16_t)kidoSampBoundMask { return _sampBoundMask; }
- (uint16_t)kidoSampDirtyMask { return _sampDirtyMask; }
- (void)kidoClearDirtyMasks
{
    _bufDirtyMask = 0;
    _texDirtyMask[0] = 0;
    _texDirtyMask[1] = 0;
    _sampDirtyMask = 0;
}
- (const KidoMTL4ArgBufSlot *)kidoBufferSlots { return _bufSlots; }
- (const uint64_t *)kidoTextureHandles { return _texHandles; }
- (const uint64_t *)kidoSamplerHandles { return _sampHandles; }

@end
