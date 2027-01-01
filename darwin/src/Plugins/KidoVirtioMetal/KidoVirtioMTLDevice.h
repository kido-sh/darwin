/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#pragma once

#import "KidoVirtioMTLInternal.h"

struct KidoVirtioMTLFuncCacheEntry;
struct KvmCompWatcher;

@interface KidoVirtioMTLArchitecture : NSObject
- (NSString *)name;
@end

KVM_EXPORT
@interface KidoVirtioMTLDevice : KVM_BASE_DEVICE_CLASS {
@public
    io_service_t _accelPort;
    io_connect_t _connect;
    uint64_t _registryID;
    struct kmtl_device_info _devInfo;
    BOOL _hasDevInfo;
    BOOL _supportsIOSurfacePageOff;
    int32_t _kextRejectsCreateBufOut;
    int _diffBufferSupport;
    uint32_t _deviceRemoved;

    void *_completionBase;
    size_t _completionSize;
    uint32_t _completionSlots;
    struct KvmCompWatcher *_compWatcher;

    KVM_UNSAFE id _wrapper;
    id _accelService;
    KidoVirtioMTLCompiler *_compiler;
    KidoVirtioMTLArchitecture *_architecture;

    pthread_mutex_t _lock;
    uint64_t _allocatedBytes;
    struct KidoVirtioMTLFuncCacheEntry *_funcCache;
    size_t _funcCacheCount;
    size_t _funcCacheCap;
}

- (instancetype)initWithAcceleratorPort:(mach_port_t)port;
- (instancetype)initWithAcceleratorPort:(mach_port_t)port options:(uint64_t)opts;

- (NSUInteger)featureProfile;
- (id)compiler;
- (id)architecture;
- (NSString *)vendorName;
- (NSString *)familyName;
- (NSString *)productName;
- (NSString *)name;
- (uint64_t)registryID;
- (BOOL)hasUnifiedMemory;
- (NSUInteger)maxBufferLength;
- (MTLSize)maxThreadsPerThreadgroup;
- (NSUInteger)maxThreadgroupMemoryLength;
- (BOOL)supportsFamily:(NSInteger)family;
- (BOOL)supportsFeatureSet:(NSUInteger)fs;
- (BOOL)supportsTextureSampleCount:(NSUInteger)count;
- (void)sampleTimestamps:(uint64_t *)cpuTimestamp gpuTimestamp:(uint64_t *)gpuTimestamp;

/* WindowServer / QuartzCore / CoreImage / WebKit alignment and limit SPIs */
- (BOOL)supportPriorityBand;
- (BOOL)supportDynamicAttributeStride;
- (BOOL)supportIndirectCommandBuffers;
- (BOOL)supportRayTracing;
- (BOOL)supportsBufferWithIOSurface;
- (BOOL)supportsSRGBwrites;
- (BOOL)supportsBGR10A2;
- (BOOL)supportsP3DisplaySpace;
- (BOOL)isFramebufferReadSupported;
- (BOOL)isFloat32FilteringSupported;
- (BOOL)supportsTextureSwizzle;
- (BOOL)supportsRasterOrderGroups;
- (id)deviceWrapper;
- (NSUInteger)linearTextureAlignmentBytes;
- (NSUInteger)iosurfaceTextureAlignmentBytes;
- (NSUInteger)iosurfaceReadOnlyTextureAlignmentBytes;
- (NSUInteger)minConstantBufferAlignmentBytes;
- (NSUInteger)minBufferNoCopyAlignmentBytes;
- (NSUInteger)deviceLinearTextureAlignmentBytes;
- (NSUInteger)deviceLinearReadOnlyTextureAlignmentBytes;
- (NSUInteger)linearTextureArrayAlignmentBytes;
- (NSUInteger)linearTextureArrayAlignmentSlice;
- (NSUInteger)minimumLinearTextureAlignmentForPixelFormat:(NSUInteger)pf;
- (NSUInteger)minimumTextureBufferAlignmentForPixelFormat:(NSUInteger)pf;
- (NSUInteger)maxTextureWidth1D;
- (NSUInteger)maxTextureWidth2D;
- (NSUInteger)maxTextureHeight2D;
- (NSUInteger)maxTextureWidth3D;
- (NSUInteger)maxTextureHeight3D;
- (NSUInteger)maxTextureDepth3D;
- (NSUInteger)maxTextureDimensionCube;
- (NSUInteger)maxTextureLayers;
- (NSUInteger)maxTextureBufferWidth;
- (NSUInteger)maxColorAttachments;
- (NSUInteger)maxFragmentTextures;
- (NSUInteger)maxVertexTextures;
- (NSUInteger)maxFragmentSamplers;
- (NSUInteger)maxVertexSamplers;
- (NSUInteger)maxFragmentBuffers;
- (NSUInteger)maxVertexBuffers;
- (NSUInteger)maxVertexAttributes;
- (NSUInteger)maxFramebufferStorageBits;
- (NSUInteger)maxViewportCount;
- (NSUInteger)maxFunctionConstantIndices;
- (NSUInteger)maxTotalComputeThreadsPerThreadgroup;
- (NSUInteger)maxComputeThreadgroupMemoryAlignmentBytes;
- (MTLSizeAndAlign)heapTextureSizeAndAlignWithDescriptor:(id)desc;
- (MTLSizeAndAlign)heapBufferSizeAndAlignWithLength:(NSUInteger)len options:(NSUInteger)opts;

- (BOOL)kidoSupportsGraphics;
- (BOOL)kidoSupportsDisplay;
- (BOOL)kidoSupportsIOSurface;
- (BOOL)kidoSupportsIOSurfacePageOff;
- (BOOL)kidoSupportsGPUAddress;
- (BOOL)kidoSupportsCompletionPage;
- (BOOL)kidoHasMappedCompletionPage;
- (BOOL)kidoCanSpinForCompletion;
- (void)kidoMarkDeviceRemoved;
- (BOOL)kidoIsDeviceRemoved;

- (id)newCommandQueue;
- (id)newCommandQueueWithMaxCommandBufferCount:(NSUInteger)maxCommandBufferCount;
- (id)newCommandQueueWithDescriptor:(id)descriptor;
- (id)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options;
- (id)newBufferWithBytes:(const void *)pointer length:(NSUInteger)length options:(NSUInteger)options;
- (id)newBufferWithBytesNoCopy:(void *)pointer
                        length:(NSUInteger)length
                       options:(NSUInteger)options
                   deallocator:(void (^)(void *pointer, NSUInteger length))deallocator;
- (id)newBufferWithIOSurface:(void *)iosurface;
- (id)newTextureWithDescriptor:(id)descriptor;
- (id)newSharedTextureWithDescriptor:(id)descriptor;
- (id)newSharedTextureWithHandle:(id)sharedHandle;
- (id)newSamplerStateWithDescriptor:(id)descriptor;
- (id)newDepthStencilStateWithDescriptor:(id)descriptor;
- (id)newFence;
- (id)newEvent;
- (id)newSharedEvent;
- (id)newSharedEventWithMachPort:(mach_port_t)port;
- (id)newSharedEventWithHandle:(id)sharedEventHandle;
- (id)newHeapWithDescriptor:(id)descriptor;
- (id)newGLDrawable;
- (int)getSurfaceMode:(uint64_t *)mode
                width:(unsigned int *)width
               height:(unsigned int *)height
                forId:(unsigned int)surfaceID;
- (id)newBinaryArchiveWithDescriptor:(id)descriptor error:(NSError **)error;
- (id)newBinaryArchiveWithDescriptor:(id)descriptor options:(NSUInteger)options error:(NSError **)error;
- (id)newPipelineLibraryWithFilePath:(NSString *)filepath error:(NSError **)error;
- (id)newDynamicLibrary:(id)library error:(NSError **)error;
- (id)newDynamicLibraryWithURL:(NSURL *)url error:(NSError **)error;
- (id)newDynamicLibraryFromURL:(NSURL *)url error:(NSError **)error;
- (id)newDynamicLibraryWithDescriptor:(id)descriptor error:(NSError **)error;
@end
