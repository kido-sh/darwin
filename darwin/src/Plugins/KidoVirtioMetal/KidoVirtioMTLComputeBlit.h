/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#pragma once

#import "KidoVirtioMTLCommand.h"

@interface KidoVirtioMTLComputeCommandEncoder : NSObject {
@public
    KidoVirtioMTLCommandBuffer *_cb;
    NSUInteger _dispatchType;
    BOOL _ended;
    BOOL _hasDispatched;
    NSString *_label;
    KVM_UNSAFE id _curPSO;
    KVM_UNSAFE id _curBuffers[KMTL_MAX_BUFFER_SLOTS];
    uint64_t _curBufOffsets[KMTL_MAX_BUFFER_SLOTS];
    uint64_t _curBufBaseOffsets[KMTL_MAX_BUFFER_SLOTS];
    BOOL _curBufBound[KMTL_MAX_BUFFER_SLOTS];
    BOOL _curSlotIsBytes[KMTL_MAX_BUFFER_SLOTS];
    uint8_t *_curBytesHeap[KMTL_MAX_BUFFER_SLOTS];
    uint32_t _curBytesHeapCap[KMTL_MAX_BUFFER_SLOTS];
    uint32_t _curBytesLen[KMTL_MAX_BUFFER_SLOTS];
    uint8_t _curBytesInline[8][64];
    KVM_UNSAFE id _curTextures[KMTL_MAX_TEXTURE_SLOTS];
    BOOL _curTexBound[KMTL_MAX_TEXTURE_SLOTS];
    KVM_UNSAFE id _curSamplers[KMTL_MAX_SAMPLER_SLOTS];
    BOOL _curSamplerHasClamp[KMTL_MAX_SAMPLER_SLOTS];
    float _curSamplerLodMin[KMTL_MAX_SAMPLER_SLOTS];
    float _curSamplerLodMax[KMTL_MAX_SAMPLER_SLOTS];
    uint32_t _curSamplerBoundMask;
    uint32_t _curHeapBufMask;
    uint32_t _curBytesHeapMask;
    uint32_t _curSlotIsBytesMask;
    uint32_t _curBytesDispatchedMask;
    BOOL _hasAnyLinearTex;
    uint32_t _curTgMem[KMTL_MAX_BUFFER_SLOTS];
    BOOL _curTgMemSet[KMTL_MAX_BUFFER_SLOTS];
    uint64_t _psoEpoch;
    uint64_t _texBindEpoch[KMTL_MAX_TEXTURE_SLOTS];
    BOOL _texBoundSinceLastDispatch[KMTL_MAX_TEXTURE_SLOTS];
    NSMutableArray *_syncedReadLinearTexs;
    NSMutableArray *_dirtyWriteLinearTexs;
    NSMutableArray *_usedLinearReadTexs;
    NSMutableArray *_usedLinearWriteTexs;
    KvmUsedResourceRec *_usedRes;
    size_t _usedResCount;
    size_t _usedResCap;
}
- (instancetype)initWithCommandBuffer:(KidoVirtioMTLCommandBuffer *)cb;
- (id)device;
- (NSUInteger)dispatchType;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
- (void)setComputePipelineState:(id)state;
- (void)setBuffer:(id)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setBuffers:(const id *)buffers offsets:(const NSUInteger *)offsets withRange:(NSRange)range;
- (void)setBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setBuffer:(id)buffer offset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index;
- (void)setBuffers:(const id *)buffers offsets:(const NSUInteger *)offsets attributeStrides:(const NSUInteger *)strides withRange:(NSRange)range;
- (void)setBufferOffset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index;
- (void)setBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)setBytes:(const void *)bytes length:(NSUInteger)length attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index;
- (void)setTexture:(id)texture atIndex:(NSUInteger)index;
- (void)setTextures:(const id *)textures withRange:(NSRange)range;
- (void)setSamplerState:(id)sampler atIndex:(NSUInteger)index;
- (void)setSamplerStates:(const id *)samplers withRange:(NSRange)range;
- (void)setSamplerState:(id)sampler
            lodMinClamp:(float)lodMinClamp
            lodMaxClamp:(float)lodMaxClamp
                atIndex:(NSUInteger)index;
- (void)setSamplerStates:(const id *)samplers
            lodMinClamps:(const float *)lodMinClamps
            lodMaxClamps:(const float *)lodMaxClamps
               withRange:(NSRange)range;
- (void)setThreadgroupMemoryLength:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)setImageblockWidth:(NSUInteger)width height:(NSUInteger)height;
- (void)setStageInRegion:(MTLRegion)region;
- (void)setStageInRegionWithIndirectBuffer:(id)indirectBuffer indirectBufferOffset:(NSUInteger)offset;
- (void)dispatchThreadgroups:(MTLSize)threadgroupsPerGrid
       threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup;
- (void)dispatchThreads:(MTLSize)threadsPerGrid
  threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup;
- (void)dispatchThreadgroupsWithIndirectBuffer:(id)indirectBuffer
                          indirectBufferOffset:(NSUInteger)indirectBufferOffset
                         threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup;
- (void)useResource:(id)resource usage:(NSUInteger)usage;
- (void)useResources:(const id *)resources count:(NSUInteger)count usage:(NSUInteger)usage;
- (void)useHeap:(id)heap;
- (void)useHeaps:(const id *)heaps count:(NSUInteger)count;
- (void)updateFence:(id)fence;
- (void)waitForFence:(id)fence;
- (void)memoryBarrierWithScope:(NSUInteger)scope;
- (void)memoryBarrierWithResources:(const id *)resources count:(NSUInteger)count;
- (void)pushDebugGroup:(NSString *)string;
- (void)popDebugGroup;
- (void)insertDebugSignpost:(NSString *)string;
- (void)endEncoding;
@end

@interface KidoVirtioMTLBlitCommandEncoder : NSObject {
@public
    KidoVirtioMTLCommandBuffer *_cb;
    BOOL _ended;
    NSString *_label;
    NSMutableArray *_freshLinearTexs;
}
- (instancetype)initWithCommandBuffer:(KidoVirtioMTLCommandBuffer *)cb;
- (id)device;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
- (void)copyFromBuffer:(id)sourceBuffer
          sourceOffset:(NSUInteger)sourceOffset
              toBuffer:(id)destinationBuffer
     destinationOffset:(NSUInteger)destinationOffset
                  size:(NSUInteger)size;
- (void)fillBuffer:(id)buffer range:(NSRange)range value:(uint8_t)value;
- (void)copyFromBuffer:(id)sourceBuffer
          sourceOffset:(NSUInteger)sourceOffset
     sourceBytesPerRow:(NSUInteger)sourceBytesPerRow
   sourceBytesPerImage:(NSUInteger)sourceBytesPerImage
            sourceSize:(MTLSize)sourceSize
             toTexture:(id)destinationTexture
      destinationSlice:(NSUInteger)destinationSlice
      destinationLevel:(NSUInteger)destinationLevel
     destinationOrigin:(MTLOrigin)destinationOrigin;
- (void)copyFromBuffer:(id)sourceBuffer
          sourceOffset:(NSUInteger)sourceOffset
     sourceBytesPerRow:(NSUInteger)sourceBytesPerRow
   sourceBytesPerImage:(NSUInteger)sourceBytesPerImage
            sourceSize:(MTLSize)sourceSize
             toTexture:(id)destinationTexture
      destinationSlice:(NSUInteger)destinationSlice
      destinationLevel:(NSUInteger)destinationLevel
     destinationOrigin:(MTLOrigin)destinationOrigin
               options:(NSUInteger)options;
- (void)copyFromTexture:(id)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
           sourceOrigin:(MTLOrigin)sourceOrigin
             sourceSize:(MTLSize)sourceSize
               toBuffer:(id)destinationBuffer
      destinationOffset:(NSUInteger)destinationOffset
 destinationBytesPerRow:(NSUInteger)destinationBytesPerRow
destinationBytesPerImage:(NSUInteger)destinationBytesPerImage;
- (void)copyFromTexture:(id)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
           sourceOrigin:(MTLOrigin)sourceOrigin
             sourceSize:(MTLSize)sourceSize
               toBuffer:(id)destinationBuffer
      destinationOffset:(NSUInteger)destinationOffset
 destinationBytesPerRow:(NSUInteger)destinationBytesPerRow
destinationBytesPerImage:(NSUInteger)destinationBytesPerImage
                options:(NSUInteger)options;
- (void)copyFromTexture:(id)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
           sourceOrigin:(MTLOrigin)sourceOrigin
             sourceSize:(MTLSize)sourceSize
              toTexture:(id)destinationTexture
       destinationSlice:(NSUInteger)destinationSlice
       destinationLevel:(NSUInteger)destinationLevel
      destinationOrigin:(MTLOrigin)destinationOrigin;
- (void)copyFromTexture:(id)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
              toTexture:(id)destinationTexture
       destinationSlice:(NSUInteger)destinationSlice
       destinationLevel:(NSUInteger)destinationLevel
             sliceCount:(NSUInteger)sliceCount
             levelCount:(NSUInteger)levelCount;
- (void)copyFromTexture:(id)sourceTexture
              toTexture:(id)destinationTexture;
- (void)generateMipmapsForTexture:(id)texture;
- (void)synchronizeResource:(id)resource;
- (void)synchronizeTexture:(id)texture slice:(NSUInteger)slice level:(NSUInteger)level;
- (void)optimizeContentsForGPUAccess:(id)texture;
- (void)optimizeContentsForGPUAccess:(id)texture slice:(NSUInteger)slice level:(NSUInteger)level;
- (void)optimizeContentsForCPUAccess:(id)texture;
- (void)optimizeContentsForCPUAccess:(id)texture slice:(NSUInteger)slice level:(NSUInteger)level;
- (void)updateFence:(id)fence;
- (void)waitForFence:(id)fence;
- (void)pushDebugGroup:(NSString *)string;
- (void)popDebugGroup;
- (void)insertDebugSignpost:(NSString *)string;
- (void)endEncoding;
@end
