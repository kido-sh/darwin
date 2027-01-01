/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#pragma once

#import "KidoVirtioMTLInternal.h"

BOOL KvmMemoryRangeIsWritable(const void *ptr, size_t length);
uint64_t KvmNextAllocationID(void);
BOOL KvmResourcesAlias(id a, id b);
BOOL KvmResourceAliasesAll(id selfObj, const id *resources, NSUInteger count);
BOOL KvmResourceAliasesAny(id selfObj, const id *resources, NSUInteger count);
BOOL KvmComputeLinearTextureLayout(id descriptor,
                                   NSUInteger bytesPerRow,
                                   NSUInteger bytesPerImage,
                                   NSUInteger *outEffBpr,
                                   NSUInteger *outEffBpi,
                                   NSUInteger *outSpan,
                                   NSUInteger *outOffAlign);
void *KvmAllocOverflowBacking(size_t length, size_t *outAllocSize);
void KvmFreeOverflowBacking(void *ptr, size_t allocSize);

typedef struct KvmHeapRange {
    NSUInteger offset;
    NSUInteger size;
} KvmHeapRange;

enum {
    KVM_WEAK_TEX_SLAB_CAP = 64u,
};

typedef struct KvmWeakTexSlot {
    void *weakPtr;
    uint64_t rangeStart;
    uint64_t rangeEnd;
    uint64_t dirtyGen;
} KvmWeakTexSlot;

typedef struct KvmWeakTexSlab {
    struct KvmWeakTexSlab *next;
    uint64_t occupiedMask;
    KvmWeakTexSlot slots[KVM_WEAK_TEX_SLAB_CAP];
} KvmWeakTexSlab;

typedef struct KvmByteRange {
    uint64_t start;
    uint64_t end;
} KvmByteRange;

enum {
    KVM_RANGE_SET_INLINE_CAP = 4u,
};

typedef struct KvmByteRangeSet {
    KvmByteRange *items;
    size_t count;
    size_t cap;
    KvmByteRange inlineItems[KVM_RANGE_SET_INLINE_CAP];
} KvmByteRangeSet;

@interface KidoVirtioMTLBuffer : NSObject {
@public
    KidoVirtioMTLDevice *_device;
    KidoVirtioMTLBuffer *_backingBuffer;
    uint64_t _handle;
    uint64_t _allocationID;
    uint64_t _shmOffset;
    uint64_t _gpuAddress;
    uint64_t _parentGPUAddress;
    uint64_t _parentGPUSize;
    void *_contents;
    size_t _mappedSize;
    NSUInteger _length;
    NSUInteger _resourceOptions;
    NSUInteger _purgeableState;
    NSString *_label;
    BOOL _isNoCopy;
    BOOL _noCopyReadOnly;
    void *_noCopyPtr;
    void (^_deallocator)(void *, NSUInteger);
    BOOL _isOverflowShared;
    size_t _overflowAllocSize;
    BOOL _isGuestDmabuf;
    size_t _guestDmabufAllocSize;
    BOOL _overflowNeedsUpload;
    BOOL _hostDirtyBeforeHashInit;
    uint64_t _gpuWriteGen;
    uint64_t *_chunkHashes;
    uint8_t *_chunkHashValidBits;
    size_t _chunkHashCount;
    BOOL _chunkHashesValid;
    uint64_t _syncedHostWriteGen;
    KvmByteRangeSet _exposedRanges;
    KvmByteRangeSet _gpuDirtyRanges;
    pthread_mutex_t _overflowLock;
    void *_iosurface;
    BOOL _iosurfaceRetained;
    BOOL _iosurfaceReadOnly;
    KidoVirtioMTLHeap *_heap;
    NSUInteger _heapOffset;
    NSUInteger _heapAllocSize;
    BOOL _heapRangeActive;
    BOOL _aliasable;
}
- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
                        handle:(uint64_t)handle
                     shmOffset:(uint64_t)shmOffset
                        length:(NSUInteger)length
                       options:(NSUInteger)options
                      contents:(void *)contents
                    mappedSize:(size_t)mappedSize;
- (instancetype)initWithHeap:(KidoVirtioMTLHeap *)heap
               backingBuffer:(KidoVirtioMTLBuffer *)backingBuffer
                      offset:(NSUInteger)offset
                      length:(NSUInteger)length
                   allocSize:(NSUInteger)allocSize
                     options:(NSUInteger)options;
- (void *)kidoRawCPUContents;
- (void *)contents;
- (NSUInteger)length;
- (NSUInteger)allocatedSize;
- (uint64_t)gpuAddress;
- (uint64_t)kidoHandle;
- (uint64_t)kidoBaseOffset;
- (void *)iosurface;
- (void *)_aneIOSurface;
- (NSUInteger)resourceIndex;
- (uint64_t)parentGPUAddress;
- (void)setParentGPUAddress:(uint64_t)addr;
- (uint64_t)parentGPUSize;
- (void)setParentGPUSize:(uint64_t)size;
- (uint64_t)allocationID;
- (BOOL)isComplete;
- (BOOL)isWriteComplete;
- (BOOL)isPurgeable;
- (void)waitUntilComplete;
- (BOOL)doesAliasResource:(id)resource;
- (BOOL)doesAliasAllResources:(const id *)resources count:(NSUInteger)count;
- (BOOL)doesAliasAnyResources:(const id *)resources count:(NSUInteger)count;
- (void)didModifyRange:(NSRange)range;
- (NSUInteger)storageMode;
- (NSUInteger)cpuCacheMode;
- (NSUInteger)hazardTrackingMode;
- (NSUInteger)resourceOptions;
- (NSUInteger)protectionOptions;
- (id)heap;
- (NSUInteger)heapOffset;
- (BOOL)isAliasable;
- (void)makeAliasable;
- (NSUInteger)setPurgeableState:(NSUInteger)state;
- (void)setResponsibleProcess:(int)pid;
- (id)newTextureWithDescriptor:(id)descriptor offset:(NSUInteger)offset bytesPerRow:(NSUInteger)bytesPerRow;
- (id)newLinearTextureWithDescriptor:(id)descriptor
                              offset:(NSUInteger)offset
                         bytesPerRow:(NSUInteger)bytesPerRow
                       bytesPerImage:(NSUInteger)bytesPerImage;
- (id)device;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
@end

@interface KidoVirtioMTLBuffer (Overflow)
- (void)kidoInitOverflowState;
- (void)kidoDestroyOverflowState;
- (void)kidoConfigureOverflowBackingWithAllocSize:(size_t)allocSize;
- (void)kidoMarkOverflowInitialDataDirty;
- (void)kidoAttachOverflowExternalBacking;
- (BOOL)kidoOverflowPrepareContentsAccessAtOffset:(uint64_t)relOff length:(size_t)len;
- (void)kidoOverflowDidModifyLocation:(NSUInteger)location length:(size_t)len;
- (BOOL)kidoSyncNoCopyToSHM;
- (BOOL)kidoSyncSHMToNoCopy;
- (void)kidoNoteOverflowGPUCommit;
- (BOOL)kidoOverflowNeedsSyncReadback;
@end

@interface KidoVirtioMTLSamplerState : NSObject {
@public
    KidoVirtioMTLDevice *_device;
    uint64_t _handle;
    NSString *_label;
}
- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device handle:(uint64_t)handle;
- (uint64_t)kidoHandle;
- (MTLResourceID)gpuResourceID;
- (id)device;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
@end

@interface KidoVirtioMTLDepthStencilState : NSObject {
@public
    KidoVirtioMTLDevice *_device;
    uint64_t _handle;
    NSString *_label;
    BOOL _readsDepth;
    BOOL _writesDepth;
    BOOL _readsStencil;
    BOOL _writesStencil;
}
- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device handle:(uint64_t)handle;
- (uint64_t)kidoHandle;
- (id)device;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
- (BOOL)readsDepth;
- (BOOL)writesDepth;
- (BOOL)readsStencil;
- (BOOL)writesStencil;
@end

@interface KidoVirtioMTLFence : NSObject {
@public
    KidoVirtioMTLDevice *_device;
    NSString *_label;
}
- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device;
- (id)device;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
@end

@interface KidoVirtioMTLEvent : NSObject {
@public
    KidoVirtioMTLDevice *_device;
    volatile uint64_t _localValue;
    volatile uint64_t *_sharedValuePtr;
    void *_sharedPage;
    mach_port_t _memEntryPort;
    BOOL _isShared;
    uint64_t _traceID;
    pthread_mutex_t _lock;
    pthread_cond_t _cond;
    NSString *_label;
}
- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device;
- (BOOL)kidoMakeSharedWithPort:(mach_port_t)port;
- (void)kidoRaiseSignaledValue:(uint64_t)value;
- (id)device;
- (uint64_t)signaledValue;
- (void)setSignaledValue:(uint64_t)value;
- (mach_port_t)eventPort;
- (uint64_t)labelTraceID;
- (id)newSharedEventHandle;
- (void)notifyListener:(id)listener atValue:(uint64_t)value block:(void (^)(id, uint64_t))block;
- (BOOL)waitUntilSignaledValue:(uint64_t)value timeoutMS:(uint64_t)ms;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
@end

@interface KidoVirtioMTLHeap : NSObject {
@public
    KidoVirtioMTLDevice *_device;
    KidoVirtioMTLBuffer *_backingBuffer;
    pthread_mutex_t _lock;
    KvmHeapRange *_freeRanges;
    size_t _freeCount;
    size_t _freeCap;
    KvmHeapRange *_placedRanges;
    size_t _placedCount;
    size_t _placedCap;
    BOOL _placementStatsDirty;
    pthread_mutex_t _liveTexLock;
    KvmWeakTexSlab *_liveTexSlabs;
    NSUInteger _size;
    NSUInteger _usedSize;
    NSUInteger _storageMode;
    NSUInteger _cpuCacheMode;
    NSUInteger _hazardTrackingMode;
    NSUInteger _type;
    NSUInteger _purgeableState;
    NSString *_label;
}
- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device descriptor:(id)descriptor;
- (void)kidoReleaseRangeOffset:(NSUInteger)offset size:(NSUInteger)size;
- (void)kidoMakeResourceAliasableActiveFlag:(BOOL *)activeFlag
                              aliasableFlag:(BOOL *)aliasableFlag
                                     offset:(NSUInteger)offset
                                       size:(NSUInteger)allocSize;
- (BOOL)kidoIsResourceAliasableFlag:(const BOOL *)aliasableFlag;
- (void)kidoUntrackLiveTextureSlab:(KvmWeakTexSlab *)slab slot:(uint8_t)slot;
- (void)kidoMarkLinearTexturesDirtyInRangeStart:(uint64_t)start
                                            end:(uint64_t)end
                                       skipSlab:(KvmWeakTexSlab *)skipSlab
                                       skipSlot:(uint8_t)skipSlot;
- (NSArray *)kidoCopyLiveTextures NS_RETURNS_RETAINED;
- (id)device;
- (NSUInteger)size;
- (NSUInteger)usedSize;
- (NSUInteger)currentAllocatedSize;
- (NSUInteger)maxAvailableSizeWithAlignment:(NSUInteger)alignment;
- (NSUInteger)storageMode;
- (NSUInteger)cpuCacheMode;
- (NSUInteger)hazardTrackingMode;
- (NSUInteger)protectionOptions;
- (NSUInteger)type;
- (NSUInteger)setPurgeableState:(NSUInteger)state;
- (id)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options;
- (id)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options offset:(NSUInteger)offset;
- (id)newTextureWithDescriptor:(id)descriptor;
- (id)newTextureWithDescriptor:(id)descriptor offset:(NSUInteger)offset;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
@end

@interface KidoVirtioMTLBinaryArchive : NSObject {
@public
    KidoVirtioMTLDevice *_device;
    NSString *_label;
    NSUInteger _options;
    BOOL _filled;
}
- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device options:(NSUInteger)options;
- (id)device;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
- (NSUInteger)options;
- (NSArray *)keys;
- (BOOL)addComputePipelineFunctionsWithDescriptor:(id)descriptor error:(NSError **)error;
- (BOOL)addComputePipelineFunctionsWithDescriptor:(id)descriptor options:(NSUInteger)options error:(NSError **)error;
- (BOOL)addRenderPipelineFunctionsWithDescriptor:(id)descriptor error:(NSError **)error;
- (BOOL)addRenderPipelineFunctionsWithDescriptor:(id)descriptor options:(NSUInteger)options error:(NSError **)error;
- (BOOL)addTileRenderPipelineFunctionsWithDescriptor:(id)descriptor error:(NSError **)error;
- (BOOL)addTileRenderPipelineFunctionsWithDescriptor:(id)descriptor options:(NSUInteger)options error:(NSError **)error;
- (BOOL)addMeshRenderPipelineFunctionsWithDescriptor:(id)descriptor error:(NSError **)error;
- (BOOL)addFunctionWithDescriptor:(id)descriptor library:(id)library error:(NSError **)error;
- (BOOL)addLibraryWithDescriptor:(id)descriptor error:(NSError **)error;
- (BOOL)serializeToURL:(NSURL *)url error:(NSError **)error;
- (BOOL)serializeToURL:(NSURL *)url options:(NSUInteger)options error:(NSError **)error;
- (id)newSpecializedFunctionWithHash:(const void *)hash libraryPath:(NSString *)libraryPath;
@end

@interface KidoVirtioMTLPipelineLibrary : NSObject {
@public
    KidoVirtioMTLDevice *_device;
    NSString *_label;
    BOOL _disableRunTimeCompilation;
}
- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device;
- (id)device;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
- (NSArray *)pipelineNames;
- (BOOL)disableRunTimeCompilation;
- (void)setDisableRunTimeCompilation:(BOOL)disable;
- (id)newRenderPipelineStateWithName:(NSString *)name options:(NSUInteger)options reflection:(id *)reflection error:(NSError **)error;
- (id)newComputePipelineStateWithName:(NSString *)name options:(NSUInteger)options reflection:(id *)reflection error:(NSError **)error;
- (id)newRenderPipelineDescriptorWithName:(NSString *)name error:(NSError **)error;
- (id)newComputePipelineDescriptorWithName:(NSString *)name error:(NSError **)error;
@end
