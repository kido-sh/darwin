/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#pragma once

#import "KidoVirtioMTLCommand.h"

@interface KidoVirtioMTLRenderCommandEncoder : NSObject {
@public
    KidoVirtioMTLCommandBuffer *_cb;
    id _visibilityResultBuffer;
    uint64_t _vertexBufBaseOffsets[KMTL_MAX_BUFFER_SLOTS];
    uint64_t _fragmentBufBaseOffsets[KMTL_MAX_BUFFER_SLOTS];
    KVM_UNSAFE id _curVertexTextures[KMTL_MAX_TEXTURE_SLOTS];
    KVM_UNSAFE id _curFragmentTextures[KMTL_MAX_TEXTURE_SLOTS];
    NSMutableArray *_syncedReadLinearTexs;
    NSMutableArray *_dirtyWriteLinearTexs;
    uint8_t *_localStream;
    size_t _localStreamLen;
    size_t _localStreamCap;
    NSMutableArray *_localRetainedObjects;
    NSMutableArray *_localNoCopyBuffers;
    NSMutableArray *_localIOSurfaceReadTexs;
    NSMutableArray *_localIOSurfaceWrittenTexs;
    NSMutableArray *_localNeedB2TLinearTexs;
    KvmUsedResourceRec *_usedRes;
    size_t _usedResCount;
    size_t _usedResCap;
    BOOL _isParallelChild;
    BOOL _localEncodeFailed;
    BOOL _ended;
    BOOL _skipEndCommand;
    NSString *_label;
}
- (instancetype)initWithCommandBuffer:(KidoVirtioMTLCommandBuffer *)cb;
- (instancetype)initParallelChildWithCommandBuffer:(KidoVirtioMTLCommandBuffer *)cb
                               visibilityResultBuf:(id)visBuf;
- (id)device;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
- (void)setRenderPipelineState:(id)pipelineState;
- (void)setViewport:(MTLViewport)viewport;
- (void)setViewports:(const MTLViewport *)viewports count:(NSUInteger)count;
- (void)setScissorRect:(MTLScissorRect)rect;
- (void)setScissorRects:(const MTLScissorRect *)scissorRects count:(NSUInteger)count;
- (void)setCullMode:(NSUInteger)cullMode;
- (void)setFrontFacingWinding:(NSUInteger)frontFacingWinding;
- (void)setTriangleFillMode:(NSUInteger)fillMode;
- (void)setDepthStencilState:(id)depthStencilState;
- (void)setDepthBias:(float)depthBias slopeScale:(float)slopeScale clamp:(float)clamp;
- (void)setDepthClipMode:(NSUInteger)depthClipMode;
- (void)setStencilReferenceValue:(uint32_t)referenceValue;
- (void)setStencilFrontReferenceValue:(uint32_t)frontReferenceValue
                   backReferenceValue:(uint32_t)backReferenceValue;
- (void)setBlendColorRed:(float)red green:(float)green blue:(float)blue alpha:(float)alpha;
- (void)setVisibilityResultMode:(NSUInteger)mode offset:(NSUInteger)offset;
- (void)setColorStoreAction:(NSUInteger)storeAction atIndex:(NSUInteger)colorAttachmentIndex;
- (void)setColorStoreActionOptions:(NSUInteger)storeActionOptions atIndex:(NSUInteger)colorAttachmentIndex;
- (void)setDepthStoreAction:(NSUInteger)storeAction;
- (void)setStencilStoreAction:(NSUInteger)storeAction;
- (void)setDepthStoreActionOptions:(NSUInteger)storeActionOptions;
- (void)setStencilStoreActionOptions:(NSUInteger)storeActionOptions;
- (void)setVertexBuffer:(id)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setVertexBuffers:(const id *)buffers offsets:(const NSUInteger *)offsets withRange:(NSRange)range;
- (void)setVertexBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setVertexBuffer:(id)buffer offset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index;
- (void)setVertexBuffers:(const id *)buffers offsets:(const NSUInteger *)offsets attributeStrides:(const NSUInteger *)strides withRange:(NSRange)range;
- (void)setVertexBufferOffset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index;
- (void)setVertexBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)setVertexBytes:(const void *)bytes length:(NSUInteger)length attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index;
- (void)setVertexTexture:(id)texture atIndex:(NSUInteger)index;
- (void)setVertexTextures:(const id *)textures withRange:(NSRange)range;
- (void)setVertexSamplerState:(id)sampler atIndex:(NSUInteger)index;
- (void)setVertexSamplerStates:(const id *)samplers withRange:(NSRange)range;
- (void)setVertexSamplerState:(id)sampler lodMinClamp:(float)lodMinClamp lodMaxClamp:(float)lodMaxClamp atIndex:(NSUInteger)index;
- (void)setVertexSamplerStates:(const id *)samplers lodMinClamps:(const float *)lodMinClamps lodMaxClamps:(const float *)lodMaxClamps withRange:(NSRange)range;
- (void)setFragmentBuffer:(id)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setFragmentBuffers:(const id *)buffers offsets:(const NSUInteger *)offsets withRange:(NSRange)range;
- (void)setFragmentBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setFragmentBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)setFragmentTexture:(id)texture atIndex:(NSUInteger)index;
- (void)setFragmentTextures:(const id *)textures withRange:(NSRange)range;
- (void)setFragmentSamplerState:(id)sampler atIndex:(NSUInteger)index;
- (void)setFragmentSamplerStates:(const id *)samplers withRange:(NSRange)range;
- (void)setFragmentSamplerState:(id)sampler lodMinClamp:(float)lodMinClamp lodMaxClamp:(float)lodMaxClamp atIndex:(NSUInteger)index;
- (void)setFragmentSamplerStates:(const id *)samplers lodMinClamps:(const float *)lodMinClamps lodMaxClamps:(const float *)lodMaxClamps withRange:(NSRange)range;
- (void)setFragmentTexture:(id)texture atTextureIndex:(NSUInteger)texIndex samplerState:(id)sampler atSamplerIndex:(NSUInteger)sampIndex;
- (void)drawPrimitives:(NSUInteger)primitiveType
           vertexStart:(NSUInteger)vertexStart
           vertexCount:(NSUInteger)vertexCount;
- (void)drawPrimitives:(NSUInteger)primitiveType
           vertexStart:(NSUInteger)vertexStart
           vertexCount:(NSUInteger)vertexCount
         instanceCount:(NSUInteger)instanceCount;
- (void)drawPrimitives:(NSUInteger)primitiveType
           vertexStart:(NSUInteger)vertexStart
           vertexCount:(NSUInteger)vertexCount
         instanceCount:(NSUInteger)instanceCount
          baseInstance:(NSUInteger)baseInstance;
- (void)drawPrimitives:(NSUInteger)primitiveType
        indirectBuffer:(id)indirectBuffer
  indirectBufferOffset:(NSUInteger)indirectBufferOffset;
- (void)drawIndexedPrimitives:(NSUInteger)primitiveType
                   indexCount:(NSUInteger)indexCount
                    indexType:(NSUInteger)indexType
                  indexBuffer:(id)indexBuffer
            indexBufferOffset:(NSUInteger)indexBufferOffset;
- (void)drawIndexedPrimitives:(NSUInteger)primitiveType
                   indexCount:(NSUInteger)indexCount
                    indexType:(NSUInteger)indexType
                  indexBuffer:(id)indexBuffer
            indexBufferOffset:(NSUInteger)indexBufferOffset
                instanceCount:(NSUInteger)instanceCount;
- (void)drawIndexedPrimitives:(NSUInteger)primitiveType
                   indexCount:(NSUInteger)indexCount
                    indexType:(NSUInteger)indexType
                  indexBuffer:(id)indexBuffer
            indexBufferOffset:(NSUInteger)indexBufferOffset
                instanceCount:(NSUInteger)instanceCount
                   baseVertex:(NSInteger)baseVertex
                 baseInstance:(NSUInteger)baseInstance;
- (void)drawIndexedPrimitives:(NSUInteger)primitiveType
                    indexType:(NSUInteger)indexType
                  indexBuffer:(id)indexBuffer
            indexBufferOffset:(NSUInteger)indexBufferOffset
               indirectBuffer:(id)indirectBuffer
         indirectBufferOffset:(NSUInteger)indirectBufferOffset;
- (void)useResource:(id)resource usage:(NSUInteger)usage;
- (void)useResource:(id)resource usage:(NSUInteger)usage stages:(NSUInteger)stages;
- (void)useResources:(const id *)resources count:(NSUInteger)count usage:(NSUInteger)usage;
- (void)useResources:(const id *)resources count:(NSUInteger)count usage:(NSUInteger)usage stages:(NSUInteger)stages;
- (void)useHeap:(id)heap;
- (void)useHeap:(id)heap stages:(NSUInteger)stages;
- (void)useHeaps:(const id *)heaps count:(NSUInteger)count;
- (void)useHeaps:(const id *)heaps count:(NSUInteger)count stages:(NSUInteger)stages;
- (void)updateFence:(id)fence afterStages:(NSUInteger)stages;
- (void)waitForFence:(id)fence beforeStages:(NSUInteger)stages;
- (void)memoryBarrierWithScope:(NSUInteger)scope afterStages:(NSUInteger)after beforeStages:(NSUInteger)before;
- (void)memoryBarrierWithResources:(const id *)resources count:(NSUInteger)count afterStages:(NSUInteger)after beforeStages:(NSUInteger)before;
- (void)textureBarrier;
- (void)pushDebugGroup:(NSString *)string;
- (void)popDebugGroup;
- (void)insertDebugSignpost:(NSString *)string;
- (void)endEncoding;
@end

@interface KidoVirtioMTLParallelRenderCommandEncoder : NSObject {
@public
    KidoVirtioMTLCommandBuffer *_cb;
    id _visibilityResultBuffer;
    pthread_mutex_t _lock;
    NSMutableArray *_childEncoders;
    NSMutableArray *_syncedReadLinearTexs;
    NSMutableArray *_dirtyWriteLinearTexs;
    BOOL _ended;
    NSString *_label;
}
- (instancetype)initWithCommandBuffer:(KidoVirtioMTLCommandBuffer *)cb
                 visibilityResultBuf:(id)visBuf;
- (id)device;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
- (id)renderCommandEncoder;
- (void)setColorStoreAction:(NSUInteger)storeAction atIndex:(NSUInteger)colorAttachmentIndex;
- (void)setColorStoreActionOptions:(NSUInteger)storeActionOptions atIndex:(NSUInteger)colorAttachmentIndex;
- (void)setDepthStoreAction:(NSUInteger)storeAction;
- (void)setStencilStoreAction:(NSUInteger)storeAction;
- (void)setDepthStoreActionOptions:(NSUInteger)storeActionOptions;
- (void)setStencilStoreActionOptions:(NSUInteger)storeActionOptions;
- (void)pushDebugGroup:(NSString *)string;
- (void)popDebugGroup;
- (void)insertDebugSignpost:(NSString *)string;
- (void)endEncoding;
@end

@interface KidoVirtioMTLCommandBuffer (KidoVirtioMTLRenderPass)
- (id)renderCommandEncoderWithDescriptor:(id)renderPassDescriptor;
- (id)parallelRenderCommandEncoderWithDescriptor:(id)renderPassDescriptor;
@end
