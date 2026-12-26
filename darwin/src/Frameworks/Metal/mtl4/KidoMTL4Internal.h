/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#import "KidoMetalInternal.h"

/* --- MRC/ARC Dual-Mode Ownership Helpers --- */

#if __has_feature(objc_arc)
#define KMTL4_RETAIN(x)          (x)
#define KMTL4_RELEASE(x)         do { (void)(x); } while (0)
#define KMTL4_AUTORELEASE(x)     (x)
#define KMTL4_SUPER_DEALLOC()    do {} while (0)
#define KMTL4_BLOCK_COPY(b)      ([(b) copy])
#define KMTL4_BLOCK_RELEASE(b)   do { (void)(b); } while (0)
#define KMTL4_DISPATCH_RETAIN(q) do { (void)(q); } while (0)
#define KMTL4_DISPATCH_RELEASE(q) do { (void)(q); } while (0)
#define KMTL4_STRONG             __strong
#define KMTL4_BRIDGE(T, x)       ((__bridge T)(x))
#else
#define KMTL4_RETAIN(x)          ([(x) retain])
#define KMTL4_RELEASE(x)         ([(x) release])
#define KMTL4_AUTORELEASE(x)     ([(x) autorelease])
#define KMTL4_SUPER_DEALLOC()    ([super dealloc])
#define KMTL4_BLOCK_COPY(b)      (Block_copy(b))
#define KMTL4_BLOCK_RELEASE(b)   (Block_release(b))
#define KMTL4_DISPATCH_RETAIN(q) do { if (q) dispatch_retain(q); } while (0)
#define KMTL4_DISPATCH_RELEASE(q) do { if (q) dispatch_release(q); } while (0)
#define KMTL4_STRONG
#define KMTL4_BRIDGE(T, x)       ((T)(x))
#endif

/* --- Apple Metal 4 ABI Structs & Enums (verified against macOS 26/27 SDK) --- */

typedef struct MTL4BufferRange {
    MTLGPUAddress bufferAddress;
    uint64_t length;
} MTL4BufferRange;

static inline MTL4BufferRange
MTL4BufferRangeMake(MTLGPUAddress bufferAddress, uint64_t length)
{
    MTL4BufferRange range;
    range.bufferAddress = bufferAddress;
    range.length = length;
    return range;
}

typedef struct {
    float x;
    float y;
} MTLSamplePosition;

typedef NS_OPTIONS(NSUInteger, MTL4VisibilityOptions) {
    MTL4VisibilityOptionNone          = 0,
    MTL4VisibilityOptionDevice        = 1UL << 0,
    MTL4VisibilityOptionResourceAlias = 1UL << 1,
};

typedef NS_OPTIONS(NSUInteger, MTL4RenderEncoderOptions) {
    MTL4RenderEncoderOptionNone       = 0,
    MTL4RenderEncoderOptionSuspending = 1UL << 0,
    MTL4RenderEncoderOptionResuming   = 1UL << 1,
};

typedef NS_ENUM(NSInteger, MTL4CommandQueueError) {
    MTL4CommandQueueErrorNone          = 0,
    MTL4CommandQueueErrorTimeout       = 1,
    MTL4CommandQueueErrorNotPermitted  = 2,
    MTL4CommandQueueErrorOutOfMemory   = 3,
    MTL4CommandQueueErrorDeviceRemoved = 4,
    MTL4CommandQueueErrorAccessRevoked = 5,
    MTL4CommandQueueErrorInternal      = 6,
};

typedef NS_ENUM(NSInteger, MTL4CompilerTaskStatus) {
    MTL4CompilerTaskStatusNone      = 0,
    MTL4CompilerTaskStatusScheduled = 1,
    MTL4CompilerTaskStatusCompiling = 2,
    MTL4CompilerTaskStatusFinished  = 3,
};

typedef NS_OPTIONS(NSUInteger, MTL4ShaderReflection) {
    MTL4ShaderReflectionNone           = 0,
    MTL4ShaderReflectionBindingInfo    = 1UL << 0,
    MTL4ShaderReflectionBufferTypeInfo = 1UL << 1,
};

typedef NS_ENUM(NSInteger, MTL4AlphaToOneState) {
    MTL4AlphaToOneStateDisabled = 0,
    MTL4AlphaToOneStateEnabled  = 1,
};

typedef NS_ENUM(NSInteger, MTL4AlphaToCoverageState) {
    MTL4AlphaToCoverageStateDisabled = 0,
    MTL4AlphaToCoverageStateEnabled  = 1,
};

typedef NS_ENUM(NSInteger, MTL4BlendState) {
    MTL4BlendStateDisabled      = 0,
    MTL4BlendStateEnabled       = 1,
    MTL4BlendStateUnspecialized = 2,
};

typedef NS_ENUM(NSInteger, MTL4IndirectCommandBufferSupportState) {
    MTL4IndirectCommandBufferSupportStateDisabled = 0,
    MTL4IndirectCommandBufferSupportStateEnabled  = 1,
};

typedef NS_ENUM(NSInteger, MTL4LogicalToPhysicalColorAttachmentMappingState) {
    MTL4LogicalToPhysicalColorAttachmentMappingStateIdentity  = 0,
    MTL4LogicalToPhysicalColorAttachmentMappingStateInherited = 1,
};

KMTL_EXPORT extern NSString *const MTL4CommandQueueErrorDomain;

/* --- Metal 4 Protocols --- */

@protocol MTL4CommitFeedback <NSObject>
@property (readonly, nonatomic) NSError *error;
@property (readonly, nonatomic) CFTimeInterval GPUStartTime;
@property (readonly, nonatomic) CFTimeInterval GPUEndTime;
@end

typedef void (^MTL4CommitFeedbackHandler)(id<MTL4CommitFeedback> commitFeedback);

@protocol MTL4CommandAllocator <NSObject>
@property (readonly) id<MTLDevice> device;
@property (readonly) NSString *label;
- (uint64_t)allocatedSize;
- (void)reset;
@end

@protocol MTL4ArgumentTable <NSObject>
- (void)setAddress:(MTLGPUAddress)gpuAddress atIndex:(NSUInteger)bindingIndex;
- (void)setAddress:(MTLGPUAddress)gpuAddress attributeStride:(NSUInteger)stride atIndex:(NSUInteger)bindingIndex;
- (void)setResource:(MTLResourceID)resourceID atBufferIndex:(NSUInteger)bindingIndex;
- (void)setTexture:(MTLResourceID)resourceID atIndex:(NSUInteger)bindingIndex;
- (void)setSamplerState:(MTLResourceID)resourceID atIndex:(NSUInteger)bindingIndex;
@property (readonly) id<MTLDevice> device;
@property (readonly, nonatomic) NSString *label;
@end

@protocol MTL4Compiler;

@protocol MTL4CompilerTask <NSObject>
@property (readonly) id<MTL4Compiler> compiler;
@property (readonly) MTL4CompilerTaskStatus status;
- (void)waitUntilCompleted;
@end

@class MTL4LibraryDescriptor;
@class MTL4FunctionDescriptor;
@class MTL4LibraryFunctionDescriptor;
@class MTL4SpecializedFunctionDescriptor;
@class MTL4PipelineOptions;
@class MTL4PipelineDescriptor;
@class MTL4ComputePipelineDescriptor;
@class MTL4RenderPipelineColorAttachmentDescriptor;
@class MTL4RenderPipelineColorAttachmentDescriptorArray;
@class MTL4RenderPipelineDescriptor;
@class MTL4RenderPassDescriptor;
@class MTL4CommandAllocatorDescriptor;
@class MTL4CommandQueueDescriptor;
@class MTL4CommandBufferOptions;
@class MTL4ArgumentTableDescriptor;
@class MTL4CompilerDescriptor;
@class MTL4CompilerTaskOptions;
@class MTL4CommitOptions;

@protocol MTL4Compiler <NSObject>
@property (readonly) id<MTLDevice> device;
@property (readonly) NSString *label;
- (id<MTLLibrary>)newLibraryWithDescriptor:(MTL4LibraryDescriptor *)descriptor error:(NSError **)error;
- (id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTL4ComputePipelineDescriptor *)descriptor
                                                 compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                                               error:(NSError **)error;
- (id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTL4ComputePipelineDescriptor *)descriptor
                                            dynamicLinkingDescriptor:(id)dynamicLinkingDescriptor
                                                 compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                                               error:(NSError **)error;
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTL4PipelineDescriptor *)descriptor
                                               compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                                             error:(NSError **)error;
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTL4PipelineDescriptor *)descriptor
                                          dynamicLinkingDescriptor:(id)dynamicLinkingDescriptor
                                               compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                                             error:(NSError **)error;
- (id<MTLRenderPipelineState>)newRenderPipelineStateBySpecializationWithDescriptor:(MTL4PipelineDescriptor *)descriptor
                                                                          pipeline:(id<MTLRenderPipelineState>)pipeline
                                                                             error:(NSError **)error;
- (id<MTL4CompilerTask>)newLibraryWithDescriptor:(MTL4LibraryDescriptor *)descriptor
                               completionHandler:(MTLNewLibraryCompletionHandler)completionHandler;
- (id<MTL4CompilerTask>)newComputePipelineStateWithDescriptor:(MTL4ComputePipelineDescriptor *)descriptor
                                          compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                            completionHandler:(MTLNewComputePipelineStateCompletionHandler)completionHandler;
- (id<MTL4CompilerTask>)newComputePipelineStateWithDescriptor:(MTL4ComputePipelineDescriptor *)descriptor
                                     dynamicLinkingDescriptor:(id)dynamicLinkingDescriptor
                                          compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                            completionHandler:(MTLNewComputePipelineStateCompletionHandler)completionHandler;
- (id<MTL4CompilerTask>)newRenderPipelineStateWithDescriptor:(MTL4PipelineDescriptor *)descriptor
                                         compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                           completionHandler:(MTLNewRenderPipelineStateCompletionHandler)completionHandler;
- (id<MTL4CompilerTask>)newRenderPipelineStateWithDescriptor:(MTL4PipelineDescriptor *)descriptor
                                    dynamicLinkingDescriptor:(id)dynamicLinkingDescriptor
                                         compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                           completionHandler:(MTLNewRenderPipelineStateCompletionHandler)completionHandler;
@end

@protocol MTL4CommandBuffer;

@protocol MTL4CommandEncoder <NSObject>
@property (copy, atomic) NSString *label;
@property (readonly, nonatomic) id<MTL4CommandBuffer> commandBuffer;
- (void)barrierAfterQueueStages:(MTLStages)afterQueueStages
                   beforeStages:(MTLStages)beforeStages
              visibilityOptions:(MTL4VisibilityOptions)visibilityOptions;
- (void)barrierAfterStages:(MTLStages)afterStages
         beforeQueueStages:(MTLStages)beforeQueueStages
         visibilityOptions:(MTL4VisibilityOptions)visibilityOptions;
- (void)barrierAfterEncoderStages:(MTLStages)afterEncoderStages
              beforeEncoderStages:(MTLStages)beforeEncoderStages
                visibilityOptions:(MTL4VisibilityOptions)visibilityOptions;
- (void)updateFence:(id<MTLFence>)fence afterEncoderStages:(MTLStages)afterEncoderStages;
- (void)waitForFence:(id<MTLFence>)fence beforeEncoderStages:(MTLStages)beforeEncoderStages;
- (void)insertDebugSignpost:(NSString *)string;
- (void)pushDebugGroup:(NSString *)string;
- (void)popDebugGroup;
- (void)endEncoding;
@end

@protocol MTL4ComputeCommandEncoder <MTL4CommandEncoder>
- (MTLStages)stages;
- (void)setComputePipelineState:(id<MTLComputePipelineState>)state;
- (void)setThreadgroupMemoryLength:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)setImageblockWidth:(NSUInteger)width height:(NSUInteger)height;
- (void)setArgumentTable:(id<MTL4ArgumentTable>)argumentTable;
- (void)dispatchThreads:(MTLSize)threadsPerGrid threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup;
- (void)dispatchThreadgroups:(MTLSize)threadgroupsPerGrid threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup;
- (void)dispatchThreadgroupsWithIndirectBuffer:(MTLGPUAddress)indirectBuffer threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup;
- (void)copyFromBuffer:(id<MTLBuffer>)sourceBuffer
          sourceOffset:(NSUInteger)sourceOffset
              toBuffer:(id<MTLBuffer>)destinationBuffer
     destinationOffset:(NSUInteger)destinationOffset
                  size:(NSUInteger)size;
- (void)fillBuffer:(id<MTLBuffer>)buffer range:(NSRange)range value:(uint8_t)value;
- (void)copyFromBuffer:(id<MTLBuffer>)sourceBuffer
          sourceOffset:(NSUInteger)sourceOffset
     sourceBytesPerRow:(NSUInteger)sourceBytesPerRow
   sourceBytesPerImage:(NSUInteger)sourceBytesPerImage
            sourceSize:(MTLSize)sourceSize
             toTexture:(id<MTLTexture>)destinationTexture
      destinationSlice:(NSUInteger)destinationSlice
      destinationLevel:(NSUInteger)destinationLevel
     destinationOrigin:(MTLOrigin)destinationOrigin;
- (void)copyFromBuffer:(id<MTLBuffer>)sourceBuffer
          sourceOffset:(NSUInteger)sourceOffset
     sourceBytesPerRow:(NSUInteger)sourceBytesPerRow
   sourceBytesPerImage:(NSUInteger)sourceBytesPerImage
            sourceSize:(MTLSize)sourceSize
             toTexture:(id<MTLTexture>)destinationTexture
      destinationSlice:(NSUInteger)destinationSlice
      destinationLevel:(NSUInteger)destinationLevel
     destinationOrigin:(MTLOrigin)destinationOrigin
               options:(MTLBlitOption)options;
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
           sourceOrigin:(MTLOrigin)sourceOrigin
             sourceSize:(MTLSize)sourceSize
               toBuffer:(id<MTLBuffer>)destinationBuffer
      destinationOffset:(NSUInteger)destinationOffset
 destinationBytesPerRow:(NSUInteger)destinationBytesPerRow
destinationBytesPerImage:(NSUInteger)destinationBytesPerImage;
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
           sourceOrigin:(MTLOrigin)sourceOrigin
             sourceSize:(MTLSize)sourceSize
               toBuffer:(id<MTLBuffer>)destinationBuffer
      destinationOffset:(NSUInteger)destinationOffset
 destinationBytesPerRow:(NSUInteger)destinationBytesPerRow
destinationBytesPerImage:(NSUInteger)destinationBytesPerImage
                options:(MTLBlitOption)options;
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
           sourceOrigin:(MTLOrigin)sourceOrigin
             sourceSize:(MTLSize)sourceSize
              toTexture:(id<MTLTexture>)destinationTexture
       destinationSlice:(NSUInteger)destinationSlice
       destinationLevel:(NSUInteger)destinationLevel
      destinationOrigin:(MTLOrigin)destinationOrigin;
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
              toTexture:(id<MTLTexture>)destinationTexture
       destinationSlice:(NSUInteger)destinationSlice
       destinationLevel:(NSUInteger)destinationLevel
             sliceCount:(NSUInteger)sliceCount
             levelCount:(NSUInteger)levelCount;
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture toTexture:(id<MTLTexture>)destinationTexture;
- (void)generateMipmapsForTexture:(id<MTLTexture>)texture;
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)texture;
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level;
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)texture;
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level;
@end

@protocol MTL4RenderCommandEncoder <MTL4CommandEncoder>
@property (readonly) NSUInteger tileWidth;
@property (readonly) NSUInteger tileHeight;
- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)pipelineState;
- (void)setViewport:(MTLViewport)viewport;
- (void)setViewports:(const MTLViewport *)viewports count:(NSUInteger)count;
- (void)setScissorRect:(MTLScissorRect)rect;
- (void)setScissorRects:(const MTLScissorRect *)scissorRects count:(NSUInteger)count;
- (void)setCullMode:(MTLCullMode)cullMode;
- (void)setFrontFacingWinding:(MTLWinding)frontFacingWinding;
- (void)setTriangleFillMode:(MTLTriangleFillMode)fillMode;
- (void)setDepthClipMode:(MTLDepthClipMode)depthClipMode;
- (void)setDepthBias:(float)depthBias slopeScale:(float)slopeScale clamp:(float)clamp;
- (void)setDepthTestMinBound:(float)minBound maxBound:(float)maxBound;
- (void)setDepthStencilState:(id<MTLDepthStencilState>)depthStencilState;
- (void)setStencilReferenceValue:(uint32_t)referenceValue;
- (void)setStencilFrontReferenceValue:(uint32_t)frontReferenceValue backReferenceValue:(uint32_t)backReferenceValue;
- (void)setBlendColorRed:(float)red green:(float)green blue:(float)blue alpha:(float)alpha;
- (void)setColorStoreAction:(MTLStoreAction)storeAction atIndex:(NSUInteger)colorAttachmentIndex;
- (void)setDepthStoreAction:(MTLStoreAction)storeAction;
- (void)setStencilStoreAction:(MTLStoreAction)storeAction;
- (void)setColorAttachmentMap:(MTLLogicalToPhysicalColorAttachmentMap *)mapping;
- (void)setArgumentTable:(id<MTL4ArgumentTable>)argumentTable atStages:(MTLRenderStages)stages;
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount;
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount instanceCount:(NSUInteger)instanceCount;
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount instanceCount:(NSUInteger)instanceCount baseInstance:(NSUInteger)baseInstance;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)indexCount indexType:(MTLIndexType)indexType indexBuffer:(MTLGPUAddress)indexBuffer indexBufferLength:(NSUInteger)indexBufferLength;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)indexCount indexType:(MTLIndexType)indexType indexBuffer:(MTLGPUAddress)indexBuffer indexBufferLength:(NSUInteger)indexBufferLength instanceCount:(NSUInteger)instanceCount;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)indexCount indexType:(MTLIndexType)indexType indexBuffer:(MTLGPUAddress)indexBuffer indexBufferLength:(NSUInteger)indexBufferLength instanceCount:(NSUInteger)instanceCount baseVertex:(NSInteger)baseVertex baseInstance:(NSUInteger)baseInstance;
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType indirectBuffer:(MTLGPUAddress)indirectBuffer;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexType:(MTLIndexType)indexType indexBuffer:(MTLGPUAddress)indexBuffer indexBufferLength:(NSUInteger)indexBufferLength indirectBuffer:(MTLGPUAddress)indirectBuffer;
@end

@protocol MTL4CommandBuffer <NSObject>
@property (readonly) id<MTLDevice> device;
@property (copy, atomic) NSString *label;
- (void)beginCommandBufferWithAllocator:(id<MTL4CommandAllocator>)allocator;
- (void)beginCommandBufferWithAllocator:(id<MTL4CommandAllocator>)allocator options:(MTL4CommandBufferOptions *)options;
- (void)endCommandBuffer;
- (id<MTL4RenderCommandEncoder>)renderCommandEncoderWithDescriptor:(MTL4RenderPassDescriptor *)descriptor;
- (id<MTL4RenderCommandEncoder>)renderCommandEncoderWithDescriptor:(MTL4RenderPassDescriptor *)descriptor options:(MTL4RenderEncoderOptions)options;
- (id<MTL4ComputeCommandEncoder>)computeCommandEncoder;
- (id)machineLearningCommandEncoder;
- (void)useResidencySet:(id<MTLResidencySet>)residencySet;
- (void)useResidencySets:(const id<MTLResidencySet> *)residencySets count:(NSUInteger)count;
- (void)pushDebugGroup:(NSString *)string;
- (void)popDebugGroup;
@end

@protocol MTL4CommandQueue <NSObject>
@property (readonly) id<MTLDevice> device;
@property (readonly) NSString *label;
- (void)commit:(const id<MTL4CommandBuffer> *)commandBuffers count:(NSUInteger)count;
- (void)commit:(const id<MTL4CommandBuffer> *)commandBuffers count:(NSUInteger)count options:(MTL4CommitOptions *)options;
- (void)signalEvent:(id<MTLEvent>)event value:(uint64_t)value;
- (void)waitForEvent:(id<MTLEvent>)event value:(uint64_t)value;
- (void)signalDrawable:(id<MTLDrawable>)drawable;
- (void)waitForDrawable:(id<MTLDrawable>)drawable;
- (void)addResidencySet:(id<MTLResidencySet>)residencySet;
- (void)addResidencySets:(const id<MTLResidencySet> *)residencySets count:(NSUInteger)count;
- (void)removeResidencySet:(id<MTLResidencySet>)residencySet;
- (void)removeResidencySets:(const id<MTLResidencySet> *)residencySets count:(NSUInteger)count;
@end

/* --- Exported Metal 4 Descriptor Classes --- */

KMTL_EXPORT
@interface MTL4CommandAllocatorDescriptor : NSObject <NSCopying> {
    NSString *_label;
}
@property (copy, nonatomic) NSString *label;
@end

KMTL_EXPORT
@interface MTL4CommandQueueDescriptor : NSObject <NSCopying> {
    NSString *_label;
    KMTL_UNSAFE dispatch_queue_t _feedbackQueue;
}
@property (copy, nonatomic) NSString *label;
@property (nonatomic, assign) dispatch_queue_t feedbackQueue;
@end

KMTL_EXPORT
@interface MTL4CommandBufferOptions : NSObject <NSCopying> {
    id _logState;
}
@property (readwrite, nonatomic, retain) id logState;
@end

KMTL_EXPORT
@interface MTL4ArgumentTableDescriptor : NSObject <NSCopying> {
    NSUInteger _maxBufferBindCount;
    NSUInteger _maxTextureBindCount;
    NSUInteger _maxSamplerStateBindCount;
    BOOL _initializeBindings;
    BOOL _supportAttributeStrides;
    NSString *_label;
}
@property (readwrite, nonatomic) NSUInteger maxBufferBindCount;
@property (readwrite, nonatomic) NSUInteger maxTextureBindCount;
@property (readwrite, nonatomic) NSUInteger maxSamplerStateBindCount;
@property (readwrite, nonatomic) BOOL initializeBindings;
@property (readwrite, nonatomic) BOOL supportAttributeStrides;
@property (copy, nonatomic) NSString *label;
@end

KMTL_EXPORT
@interface MTL4CompilerDescriptor : NSObject <NSCopying> {
    NSString *_label;
    id _pipelineDataSetSerializer;
}
@property (copy, nonatomic) NSString *label;
@property (retain, nonatomic) id pipelineDataSetSerializer;
@end

KMTL_EXPORT
@interface MTL4CompilerTaskOptions : NSObject <NSCopying> {
    NSArray *_lookupArchives;
}
@property (copy, nonatomic) NSArray *lookupArchives;
@end

KMTL_EXPORT
@interface MTL4LibraryDescriptor : NSObject <NSCopying> {
    NSString *_source;
    MTLCompileOptions *_options;
    NSString *_name;
}
@property (copy, atomic) NSString *source;
@property (copy, atomic) MTLCompileOptions *options;
@property (copy, atomic) NSString *name;
@end

KMTL_EXPORT
@interface MTL4FunctionDescriptor : NSObject <NSCopying>
@end

KMTL_EXPORT
@interface MTL4LibraryFunctionDescriptor : MTL4FunctionDescriptor {
    NSString *_name;
    id<MTLLibrary> _library;
}
@property (copy, atomic) NSString *name;
@property (readwrite, nonatomic, retain) id<MTLLibrary> library;
@end

KMTL_EXPORT
@interface MTL4SpecializedFunctionDescriptor : MTL4FunctionDescriptor {
    MTL4FunctionDescriptor *_functionDescriptor;
    NSString *_specializedName;
    MTLFunctionConstantValues *_constantValues;
}
@property (copy, readwrite, nonatomic) MTL4FunctionDescriptor *functionDescriptor;
@property (copy, atomic) NSString *specializedName;
@property (copy, nonatomic) MTLFunctionConstantValues *constantValues;
@end

KMTL_EXPORT
@interface MTL4PipelineOptions : NSObject <NSCopying> {
    MTLShaderValidation _shaderValidation;
    MTL4ShaderReflection _shaderReflection;
}
@property (readwrite, nonatomic) MTLShaderValidation shaderValidation;
@property (readwrite, nonatomic) MTL4ShaderReflection shaderReflection;
@end

KMTL_EXPORT
@interface MTL4PipelineDescriptor : NSObject <NSCopying> {
    NSString *_label;
    MTL4PipelineOptions *_options;
}
@property (copy, nonatomic) NSString *label;
@property (readwrite, nonatomic, retain) MTL4PipelineOptions *options;
@end

KMTL_EXPORT
@interface MTL4ComputePipelineDescriptor : MTL4PipelineDescriptor {
    MTL4FunctionDescriptor *_computeFunctionDescriptor;
    BOOL _threadGroupSizeIsMultipleOfThreadExecutionWidth;
    NSUInteger _maxTotalThreadsPerThreadgroup;
    MTLSize _requiredThreadsPerThreadgroup;
    BOOL _supportBinaryLinking;
    id _staticLinkingDescriptor;
    MTL4IndirectCommandBufferSupportState _supportIndirectCommandBuffers;
}
@property (readwrite, nonatomic, copy) MTL4FunctionDescriptor *computeFunctionDescriptor;
@property (readwrite, nonatomic) BOOL threadGroupSizeIsMultipleOfThreadExecutionWidth;
@property (readwrite, nonatomic) NSUInteger maxTotalThreadsPerThreadgroup;
@property (readwrite, nonatomic) MTLSize requiredThreadsPerThreadgroup;
@property (readwrite, nonatomic) BOOL supportBinaryLinking;
@property (copy, nonatomic) id staticLinkingDescriptor;
@property (readwrite, nonatomic) MTL4IndirectCommandBufferSupportState supportIndirectCommandBuffers;
- (void)reset;
@end

KMTL_EXPORT
@interface MTL4RenderPipelineColorAttachmentDescriptor : NSObject <NSCopying> {
    MTLPixelFormat _pixelFormat;
    MTL4BlendState _blendingState;
    MTLBlendFactor _sourceRGBBlendFactor;
    MTLBlendFactor _destinationRGBBlendFactor;
    MTLBlendOperation _rgbBlendOperation;
    MTLBlendFactor _sourceAlphaBlendFactor;
    MTLBlendFactor _destinationAlphaBlendFactor;
    MTLBlendOperation _alphaBlendOperation;
    MTLColorWriteMask _writeMask;
}
@property (nonatomic) MTLPixelFormat pixelFormat;
@property (nonatomic) MTL4BlendState blendingState;
@property (nonatomic) MTLBlendFactor sourceRGBBlendFactor;
@property (nonatomic) MTLBlendFactor destinationRGBBlendFactor;
@property (nonatomic) MTLBlendOperation rgbBlendOperation;
@property (nonatomic) MTLBlendFactor sourceAlphaBlendFactor;
@property (nonatomic) MTLBlendFactor destinationAlphaBlendFactor;
@property (nonatomic) MTLBlendOperation alphaBlendOperation;
@property (nonatomic) MTLColorWriteMask writeMask;
- (void)reset;
@end

KMTL_EXPORT
@interface MTL4RenderPipelineColorAttachmentDescriptorArray : NSObject <NSCopying> {
    MTL4RenderPipelineColorAttachmentDescriptor *_items[KMTL_MAX_COLOR_ATTACHMENTS];
}
- (MTL4RenderPipelineColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex;
- (void)setObject:(MTL4RenderPipelineColorAttachmentDescriptor *)attachment atIndexedSubscript:(NSUInteger)attachmentIndex;
- (MTL4RenderPipelineColorAttachmentDescriptor *)kidoPeekAtIndex:(NSUInteger)index;
- (void)reset;
@end

KMTL_EXPORT
@interface MTL4RenderPipelineDescriptor : MTL4PipelineDescriptor {
    MTL4FunctionDescriptor *_vertexFunctionDescriptor;
    MTL4FunctionDescriptor *_fragmentFunctionDescriptor;
    MTLVertexDescriptor *_vertexDescriptor;
    NSUInteger _rasterSampleCount;
    MTL4AlphaToCoverageState _alphaToCoverageState;
    MTL4AlphaToOneState _alphaToOneState;
    BOOL _rasterizationEnabled;
    NSUInteger _maxVertexAmplificationCount;
    MTL4RenderPipelineColorAttachmentDescriptorArray *_colorAttachments;
    MTLPrimitiveTopologyClass _inputPrimitiveTopology;
    id _vertexStaticLinkingDescriptor;
    id _fragmentStaticLinkingDescriptor;
    BOOL _supportVertexBinaryLinking;
    BOOL _supportFragmentBinaryLinking;
    MTL4LogicalToPhysicalColorAttachmentMappingState _colorAttachmentMappingState;
    MTL4IndirectCommandBufferSupportState _supportIndirectCommandBuffers;
}
@property (readwrite, nonatomic, copy) MTL4FunctionDescriptor *vertexFunctionDescriptor;
@property (readwrite, nonatomic, copy) MTL4FunctionDescriptor *fragmentFunctionDescriptor;
@property (nonatomic, copy) MTLVertexDescriptor *vertexDescriptor;
@property (readwrite, nonatomic) NSUInteger rasterSampleCount;
@property (readwrite, nonatomic) MTL4AlphaToCoverageState alphaToCoverageState;
@property (readwrite, nonatomic) MTL4AlphaToOneState alphaToOneState;
@property (readwrite, nonatomic, getter=isRasterizationEnabled) BOOL rasterizationEnabled;
@property (readwrite, nonatomic) NSUInteger maxVertexAmplificationCount;
@property (readonly) MTL4RenderPipelineColorAttachmentDescriptorArray *colorAttachments;
@property (readwrite, nonatomic) MTLPrimitiveTopologyClass inputPrimitiveTopology;
@property (copy, nonatomic) id vertexStaticLinkingDescriptor;
@property (copy, nonatomic) id fragmentStaticLinkingDescriptor;
@property (readwrite, nonatomic) BOOL supportVertexBinaryLinking;
@property (readwrite, nonatomic) BOOL supportFragmentBinaryLinking;
@property (readwrite, nonatomic) MTL4LogicalToPhysicalColorAttachmentMappingState colorAttachmentMappingState;
@property (readwrite, nonatomic) MTL4IndirectCommandBufferSupportState supportIndirectCommandBuffers;
- (void)reset;
@end

enum {
    KMTL4_MAX_SAMPLE_POSITIONS = 8u,
    KMTL4_MAX_QUEUE_RESIDENCY_SETS = 32u,
    KMTL4_SLOT_NONE     = 0u,
    KMTL4_SLOT_ADDR     = 1u,
    KMTL4_SLOT_RESOURCE = 2u,
    KMTL4_SLOT_ACCEL    = 3u,
};

KMTL_EXPORT
@interface MTL4RenderPassDescriptor : NSObject <NSCopying> {
    MTLRenderPassColorAttachmentDescriptorArray *_colorAttachments;
    MTLRenderPassDepthAttachmentDescriptor *_depthAttachment;
    MTLRenderPassStencilAttachmentDescriptor *_stencilAttachment;
    NSUInteger _renderTargetArrayLength;
    NSUInteger _imageblockSampleLength;
    NSUInteger _threadgroupMemoryLength;
    NSUInteger _tileWidth;
    NSUInteger _tileHeight;
    NSUInteger _defaultRasterSampleCount;
    NSUInteger _renderTargetWidth;
    NSUInteger _renderTargetHeight;
    id _rasterizationRateMap;
    id<MTLBuffer> _visibilityResultBuffer;
    NSUInteger _visibilityResultType;
    BOOL _supportColorAttachmentMapping;
    MTLSamplePosition _samplePositions[KMTL4_MAX_SAMPLE_POSITIONS];
    NSUInteger _samplePositionCount;
}
@property (readonly) MTLRenderPassColorAttachmentDescriptorArray *colorAttachments;
@property (copy, nonatomic) MTLRenderPassDepthAttachmentDescriptor *depthAttachment;
@property (copy, nonatomic) MTLRenderPassStencilAttachmentDescriptor *stencilAttachment;
@property (nonatomic) NSUInteger renderTargetArrayLength;
@property (nonatomic) NSUInteger imageblockSampleLength;
@property (nonatomic) NSUInteger threadgroupMemoryLength;
@property (nonatomic) NSUInteger tileWidth;
@property (nonatomic) NSUInteger tileHeight;
@property (nonatomic) NSUInteger defaultRasterSampleCount;
@property (nonatomic) NSUInteger renderTargetWidth;
@property (nonatomic) NSUInteger renderTargetHeight;
@property (nonatomic, retain) id rasterizationRateMap;
@property (nonatomic, retain) id<MTLBuffer> visibilityResultBuffer;
@property (nonatomic) NSUInteger visibilityResultType;
@property (nonatomic) BOOL supportColorAttachmentMapping;
- (void)setSamplePositions:(const MTLSamplePosition *)positions count:(NSUInteger)count;
- (NSUInteger)getSamplePositions:(MTLSamplePosition *)positions count:(NSUInteger)count;
- (MTLRenderPassDepthAttachmentDescriptor *)kidoPeekDepthAttachment;
- (MTLRenderPassStencilAttachmentDescriptor *)kidoPeekStencilAttachment;
@end

KMTL_EXPORT
@interface MTL4CommitOptions : NSObject {
    NSMutableArray *_feedbackHandlers;
}
- (void)addFeedbackHandler:(MTL4CommitFeedbackHandler)block;
- (NSArray *)kidoCopyFeedbackHandlers;
@end

/* --- Pluggable Lowering Sink to kmtl_proto Stream --- */

typedef struct KidoMTL4LowerSink {
    void *ctx;
    BOOL (*appendCmd)(void *ctx, const void *cmd, size_t len);
    BOOL (*appendCmdExtra)(void *ctx, const void *hdr, size_t hdrLen,
                           const void *extra, size_t extraLen);
    void (*retainObj)(void *ctx, id obj);
    void (*recordSyncIn)(void *ctx, KidoMTLBuffer *buf);
    void (*recordWriteBack)(void *ctx, KidoMTLBuffer *buf, NSUInteger offset, NSUInteger len);
    void (*markEncoderEnded)(void *ctx, id encoder);
} KidoMTL4LowerSink;

/* --- Internal Concrete Metal 4 Classes --- */

@class KidoMTL4CommandBuffer;

@interface KidoMTL4CommandAllocator : NSObject <MTL4CommandAllocator> {
@package
    KidoMTLDevice *_device;
    NSString *_label;
    uint8_t *_buf;
    size_t _used;
    size_t _cap;
    id KMTL4_STRONG *_retained;
    size_t _retCount;
    size_t _retCap;
    uint64_t _epoch;
    KMTL_UNSAFE KidoMTL4CommandBuffer *_activeCmdBuf;
    pthread_mutex_t _lock;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device descriptor:(MTL4CommandAllocatorDescriptor *)descriptor;
- (BOOL)kidoAttachCommandBuffer:(KidoMTL4CommandBuffer *)cb outSliceStart:(size_t *)outStart outEpoch:(uint64_t *)outEpoch;
- (void)kidoDetachCommandBuffer:(KidoMTL4CommandBuffer *)cb outSliceEnd:(size_t *)outEnd;
- (BOOL)kidoAppendBytes:(const void *)bytes length:(size_t)len;
- (BOOL)kidoAppendCommand:(const void *)hdr headerLen:(size_t)hdrLen extra:(const void *)extra extraLen:(size_t)extraLen;
- (void)kidoRetainObject:(id)obj;
- (uint64_t)kidoEpoch;
- (const uint8_t *)kidoBytesAtOffset:(size_t)offset length:(size_t)len expectedEpoch:(uint64_t)epoch;
@end

__attribute__((visibility("hidden")))
BOOL KidoMTL4AllocatorAppendBytes(KidoMTL4CommandAllocator *alloc, const void *bytes, size_t len);
__attribute__((visibility("hidden")))
BOOL KidoMTL4AllocatorAppendCommand(KidoMTL4CommandAllocator *alloc,
                                    const void *hdr, size_t hdrLen,
                                    const void *extra, size_t extraLen);

typedef struct KidoMTL4ArgBufSlot {
    uint8_t kind;
    uint64_t handle;
    uint64_t offset;
    uint64_t stride;
    MTLGPUAddress rawAddr;
    uint64_t cachedBase;
    uint64_t cachedEnd;
    uint64_t cachedGen;
} KidoMTL4ArgBufSlot;

@interface KidoMTL4ArgumentTable : NSObject <MTL4ArgumentTable> {
    KidoMTLDevice *_device;
    NSString *_label;
    NSUInteger _maxBufferCount;
    NSUInteger _maxTextureCount;
    NSUInteger _maxSamplerCount;
    BOOL _supportAttributeStrides;
    KidoMTL4ArgBufSlot _bufSlots[KMTL_MAX_BUFFER_SLOTS];
    uint64_t _texHandles[KMTL_MAX_TEXTURE_SLOTS];
    uint64_t _sampHandles[KMTL_MAX_SAMPLER_SLOTS];
    uint32_t _bufBoundMask;
    uint32_t _bufDirtyMask;
    uint64_t _texBoundMask[2];
    uint64_t _texDirtyMask[2];
    uint16_t _sampBoundMask;
    uint16_t _sampDirtyMask;
    uint64_t _generation;
    uint64_t _bufGen;
    uint64_t _texGen;
    uint64_t _sampGen;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device
                    descriptor:(MTL4ArgumentTableDescriptor *)descriptor
                         error:(NSError **)error;
- (uint64_t)kidoGeneration;
- (uint64_t)kidoBufGen;
- (uint64_t)kidoTexGen;
- (uint64_t)kidoSampGen;
- (uint32_t)kidoBufBoundMask;
- (uint32_t)kidoBufDirtyMask;
- (uint64_t)kidoTexBoundMaskLow;
- (uint64_t)kidoTexBoundMaskHigh;
- (uint64_t)kidoTexDirtyMaskLow;
- (uint64_t)kidoTexDirtyMaskHigh;
- (uint16_t)kidoSampBoundMask;
- (uint16_t)kidoSampDirtyMask;
- (void)kidoClearDirtyMasks;
- (const KidoMTL4ArgBufSlot *)kidoBufferSlots;
- (const uint64_t *)kidoTextureHandles;
- (const uint64_t *)kidoSamplerHandles;
@end

@interface KidoMTL4CompilerTask : NSObject <MTL4CompilerTask> {
    id<MTL4Compiler> _compiler;
    int32_t _status;
    dispatch_group_t _group;
}
- (instancetype)initWithCompiler:(id<MTL4Compiler>)compiler;
- (void)kidoMarkCompiling;
- (void)kidoMarkFinished;
@end

@interface KidoMTL4Compiler : NSObject <MTL4Compiler> {
    KidoMTLDevice *_device;
    NSString *_label;
    id _pipelineDataSetSerializer;
    NSMutableDictionary *_computePsoCache;
    NSMutableDictionary *_renderPsoCache;
    pthread_mutex_t _cacheLock;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device
                    descriptor:(MTL4CompilerDescriptor *)descriptor
                         error:(NSError **)error;
@end

@interface KidoMTL4ComputeCommandEncoder : NSObject <MTL4ComputeCommandEncoder> {
    KMTL_UNSAFE KidoMTL4CommandBuffer *_cmdBuf;
    KidoMTLDevice *_device;
    KidoMTL4LowerSink _sink;
    NSString *_label;
    BOOL _ended;
    uint8_t _subMode; /* 0=none, 1=compute, 2=blit */
    MTLStages _stages;

    uint64_t _desiredPipelineHandle;
    uint64_t _emittedPipelineHandle;
    KidoMTL4ArgumentTable *_argTable;
    KMTL_UNSAFE KidoMTL4ArgumentTable *_emittedArgTable;
    uint64_t _emittedArgGen;
    uint64_t _emittedBufGen;
    uint64_t _emittedTexGen;
    uint64_t _emittedSampGen;

    uint32_t _emittedBufMask;
    uint8_t _emittedBufKind[KMTL_MAX_BUFFER_SLOTS];
    uint64_t _emittedBufHandle[KMTL_MAX_BUFFER_SLOTS];
    uint64_t _emittedBufOffset[KMTL_MAX_BUFFER_SLOTS];
    uint64_t _emittedTexMask[2];
    uint64_t _emittedTexHandle[KMTL_MAX_TEXTURE_SLOTS];
    uint16_t _emittedSampMask;
    uint64_t _emittedSampHandle[KMTL_MAX_SAMPLER_SLOTS];
}
- (instancetype)initWithCommandBuffer:(KidoMTL4CommandBuffer *)cmdBuf
                               device:(KidoMTLDevice *)device
                                 sink:(KidoMTL4LowerSink)sink;
- (void)buildAccelerationStructure:(id<MTLAccelerationStructure>)accelerationStructure
                        descriptor:(MTLAccelerationStructureDescriptor *)descriptor
                     scratchBuffer:(MTL4BufferRange)scratchBuffer;
@end

@interface KidoMTL4RenderCommandEncoder : NSObject <MTL4RenderCommandEncoder> {
    KMTL_UNSAFE KidoMTL4CommandBuffer *_cmdBuf;
    KidoMTLDevice *_device;
    KidoMTL4LowerSink _sink;
    NSString *_label;
    BOOL _ended;
    NSUInteger _tileWidth;
    NSUInteger _tileHeight;
    MTL4RenderEncoderOptions _options;

    uint64_t _boundPipelineHandle;
    BOOL _hasDepthStencil;
    uint64_t _boundDepthStencilHandle;
    BOOL _hasViewport;
    MTLViewport _lastViewport;
    BOOL _hasScissor;
    MTLScissorRect _lastScissor;
    BOOL _hasCullMode;
    MTLCullMode _cullMode;
    BOOL _hasWinding;
    MTLWinding _winding;
    BOOL _hasFillMode;
    MTLTriangleFillMode _fillMode;
    BOOL _hasDepthClip;
    MTLDepthClipMode _depthClip;
    BOOL _hasDepthBias;
    float _depthBias;
    float _slopeScale;
    float _depthClamp;
    BOOL _hasStencilRef;
    uint32_t _frontStencilRef;
    uint32_t _backStencilRef;
    BOOL _hasBlendColor;
    float _blendR, _blendG, _blendB, _blendA;

    KidoMTL4ArgumentTable *_vtxArgTable;
    KMTL_UNSAFE KidoMTL4ArgumentTable *_emittedVtxTable;
    uint64_t _emittedVtxGen;
    uint64_t _emittedVtxBufGen;
    uint64_t _emittedVtxTexGen;
    uint64_t _emittedVtxSampGen;
    uint32_t _emittedVtxBufMask;
    uint64_t _emittedVtxBufHandle[KMTL_MAX_BUFFER_SLOTS];
    uint64_t _emittedVtxBufOffset[KMTL_MAX_BUFFER_SLOTS];
    uint64_t _emittedVtxTexMask[2];
    uint64_t _emittedVtxTexHandle[KMTL_MAX_TEXTURE_SLOTS];
    uint16_t _emittedVtxSampMask;
    uint64_t _emittedVtxSampHandle[KMTL_MAX_SAMPLER_SLOTS];

    KidoMTL4ArgumentTable *_fragArgTable;
    KMTL_UNSAFE KidoMTL4ArgumentTable *_emittedFragTable;
    uint64_t _emittedFragGen;
    uint64_t _emittedFragBufGen;
    uint64_t _emittedFragTexGen;
    uint64_t _emittedFragSampGen;
    uint32_t _emittedFragBufMask;
    uint64_t _emittedFragBufHandle[KMTL_MAX_BUFFER_SLOTS];
    uint64_t _emittedFragBufOffset[KMTL_MAX_BUFFER_SLOTS];
    uint64_t _emittedFragTexMask[2];
    uint64_t _emittedFragTexHandle[KMTL_MAX_TEXTURE_SLOTS];
    uint16_t _emittedFragSampMask;
    uint64_t _emittedFragSampHandle[KMTL_MAX_SAMPLER_SLOTS];
    MTLLogicalToPhysicalColorAttachmentMap *_colorAttachmentMap;
}
- (instancetype)initWithCommandBuffer:(KidoMTL4CommandBuffer *)cmdBuf
                               device:(KidoMTLDevice *)device
                           descriptor:(MTL4RenderPassDescriptor *)descriptor
                              options:(MTL4RenderEncoderOptions)options
                                 sink:(KidoMTL4LowerSink)sink;
@end

enum {
    KMTL4_CB_IDLE     = 0u,
    KMTL4_CB_ENCODING = 1u,
    KMTL4_CB_ENDED    = 2u,
    KMTL4_INLINE_RESIDENCY = 8u,
};

@interface KidoMTL4CommandBuffer : NSObject <MTL4CommandBuffer> {
@package
    KidoMTLDevice *_device;
    NSString *_label;
    uint8_t _state;
    BOOL _overflow;
    KidoMTL4CommandAllocator *_allocator;
    uint64_t _allocatorEpoch;
    size_t _sliceStart;
    size_t _sliceLen;
    KMTL_UNSAFE id _activeEncoder;
    id _logState;
    id KMTL4_STRONG _inlineResidency[KMTL4_INLINE_RESIDENCY];
    NSUInteger _inlineResidencyCount;
    NSMutableArray *_extraResidency;
    NSMutableArray *_syncInBuffers;
    NSMutableArray *_writeBacks;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device;
- (BOOL)kidoIsReadyForCommit;
- (BOOL)kidoGetSlicePointer:(const uint8_t **)outPtr length:(size_t *)outLen;
- (void)kidoSyncInNoCopyBuffers;
- (void)kidoRunWriteBacks;
- (BOOL)kidoHasWriteBacks;
- (void)kidoEncoderEnded:(id)encoder;
@end

@interface KidoMTL4CommitFeedback : NSObject <MTL4CommitFeedback> {
    NSError *_error;
    CFTimeInterval _gpuStartTime;
    CFTimeInterval _gpuEndTime;
}
- (instancetype)initWithError:(NSError *)error
                 gpuStartTime:(CFTimeInterval)gpuStartTime
                   gpuEndTime:(CFTimeInterval)gpuEndTime;
@end

@interface KidoMTL4CommandQueue : NSObject <MTL4CommandQueue> {
    KidoMTLDevice *_device;
    uint64_t _handle;
    NSString *_label;
    dispatch_queue_t _feedbackQueue;
    BOOL _ownsFeedbackQueue;
    dispatch_queue_t _completionQueue;
    const struct kmtl_queue_completion *_compSlot;
    uint32_t _compGeneration;
    uint64_t _lastSubmittedSeq;
    uint64_t _completedSeq;
    uint8_t *_batchBuf;
    size_t _batchCap;
    NSMutableArray *_residencySets;
    NSMutableArray *_pendingWaits;
    pthread_mutex_t _lock;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device
                        handle:(uint64_t)handle
                completionSlot:(uint32_t)slotIndex
                    generation:(uint32_t)generation
                    descriptor:(MTL4CommandQueueDescriptor *)descriptor;
- (uint64_t)kidoHandle;
- (uint64_t)kidoLastSubmittedSeq;
- (BOOL)kidoWaitForSeq:(uint64_t)seq
           outGpuStart:(double *)outGpuStart
             outGpuEnd:(double *)outGpuEnd
          outErrorCode:(int32_t *)outErrorCode;
@end

/* --- Device Metal 4 Factory Category --- */

@interface KidoMTLDevice (Metal4)
- (id<MTL4CommandAllocator>)newCommandAllocator;
- (id<MTL4CommandAllocator>)newCommandAllocatorWithDescriptor:(MTL4CommandAllocatorDescriptor *)descriptor error:(NSError **)error;
- (id<MTL4CommandQueue>)newMTL4CommandQueue;
- (id<MTL4CommandQueue>)newMTL4CommandQueueWithDescriptor:(MTL4CommandQueueDescriptor *)descriptor error:(NSError **)error;
- (id<MTL4CommandBuffer>)newCommandBuffer;
- (id<MTL4ArgumentTable>)newArgumentTableWithDescriptor:(MTL4ArgumentTableDescriptor *)descriptor error:(NSError **)error;
- (id<MTL4Compiler>)newCompilerWithDescriptor:(MTL4CompilerDescriptor *)descriptor error:(NSError **)error;
@end
