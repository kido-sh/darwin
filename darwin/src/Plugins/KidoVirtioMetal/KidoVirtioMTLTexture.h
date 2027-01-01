/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#pragma once

#import "KidoVirtioMTLInternal.h"

struct KvmWeakTexSlab;

/* Pixel format descriptor entry. */
typedef struct KidoVirtioMTLPixelFormatInfo {
    uint32_t pixelFormat;
    uint16_t bytesPerBlock;
    uint8_t blockWidth;
    uint8_t blockHeight;
    uint8_t isDepth;
    uint8_t isStencil;
    uint8_t isCompressed;
    uint8_t isYUV;
} KidoVirtioMTLPixelFormatInfo;

const KidoVirtioMTLPixelFormatInfo *KidoVirtioMTLGetPixelFormatInfo(NSUInteger pixelFormat);
NSUInteger KidoVirtioMTLFourCCToPixelFormat(uint32_t fourcc);
uint32_t KvmNormalizeTextureUsage(uint32_t usage, const KidoVirtioMTLPixelFormatInfo *fi,
                                  uint32_t storageMode, uint32_t sampleCount, BOOL forIOSurface);

@interface KidoVirtioMTLTexture : NSObject {
@public
    KidoVirtioMTLDevice *_device;
    KidoVirtioMTLTexture *_parent;
    KidoVirtioMTLBuffer *_parentBuffer;
    NSUInteger _parentBufferOffset;
    NSUInteger _parentBufferBytesPerRow;
    NSUInteger _parentBufferBytesPerImage;
    KidoVirtioMTLBuffer *_aliasBuf;
    NSUInteger _aliasBufOffset;
    NSUInteger _aliasBufBytesPerRow;
    NSUInteger _aliasBufBytesPerImage;
    NSUInteger _aliasBufSpan;
    KidoVirtioMTLHeap *_heap;
    NSUInteger _heapOffset;
    NSUInteger _heapAllocSize;
    BOOL _heapRangeActive;
    BOOL _aliasable;
    struct KvmWeakTexSlab *_heapLiveSlab;
    uint8_t _heapLiveSlot;
    uint64_t _linearAliasSyncedGen;
    uint64_t _linearAliasLocalDirtyGen;
    uint64_t _handle;
    uint64_t _allocationID;
    uint64_t _allocatedSize;
    NSUInteger _textureType;
    NSUInteger _pixelFormat;
    NSUInteger _width;
    NSUInteger _height;
    NSUInteger _depth;
    NSUInteger _mipmapLevelCount;
    NSUInteger _sampleCount;
    NSUInteger _arrayLength;
    NSUInteger _usage;
    NSUInteger _storageMode;
    NSUInteger _resourceOptions;
    NSUInteger _purgeableState;
    NSUInteger _parentRelativeLevel;
    NSUInteger _parentRelativeSlice;
    MTLTextureSwizzleChannels _swizzle;
    void *_iosurface;
    BOOL _iosurfaceRetained;
    NSUInteger _iosurfacePlane;
    uint32_t _iosurfaceBytesPerRow;
    uint32_t _lastIOSurfaceSeed;
    BOOL _iosurfaceNeedsUpload;
    uint8_t _iosurfaceToken[KMTL_IOSURFACE_TOKEN_LEN];
    BOOL _hasIOSurfaceToken;
    BOOL _iosurfaceNeedsCPUReadback;
    BOOL _explicitShaderWrite;
    BOOL _iosurfaceCheckDMAContent;
    BOOL _iosurfaceGPUWritten;
    BOOL _iosurfaceHasSyncedHash;
    uint64_t _iosurfaceSyncedHash;
    NSString *_label;
}
- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
                        handle:(uint64_t)handle
                 allocatedSize:(uint64_t)allocatedSize
                          desc:(const struct kmtl_texture_desc *)desc
                        parent:(KidoVirtioMTLTexture *)parent;
- (uint64_t)kidoHandle;
- (NSUInteger)kidoTotalSliceCount;
- (KidoVirtioMTLTexture *)kidoLinearAliasRoot;
- (uint64_t)kidoLinearAliasCurrentDirtyGen;
- (BOOL)kidoNeedsLinearAliasB2TSync;
- (void)kidoMarkLinearAliasSyncedToGen:(uint64_t)gen;
- (void)kidoMarkLinearAliasDirty;
- (BOOL)kidoBuildLinearAliasSyncToBuffer:(BOOL)texToBuf
                         wrapBlitEncoder:(BOOL)wrapBlit
                                outBytes:(uint8_t **)outBytes
                                  outLen:(size_t *)outLen;
- (id)device;
- (NSUInteger)textureType;
- (NSUInteger)pixelFormat;
- (NSUInteger)width;
- (NSUInteger)height;
- (NSUInteger)depth;
- (NSUInteger)mipmapLevelCount;
- (NSUInteger)sampleCount;
- (NSUInteger)arrayLength;
- (NSUInteger)usage;
- (NSUInteger)storageMode;
- (NSUInteger)cpuCacheMode;
- (NSUInteger)hazardTrackingMode;
- (NSUInteger)resourceOptions;
- (NSUInteger)protectionOptions;
- (NSUInteger)allocatedSize;
- (NSUInteger)bytesPerRow;
- (id)parentTexture;
- (NSUInteger)parentRelativeLevel;
- (NSUInteger)parentRelativeSlice;
- (id)rootResource;
- (id)buffer;
- (NSUInteger)bufferOffset;
- (NSUInteger)bufferBytesPerRow;
- (id)heap;
- (NSUInteger)heapOffset;
- (BOOL)isAliasable;
- (void)makeAliasable;
- (BOOL)isFramebufferOnly;
- (BOOL)isShareable;
- (uint64_t)allocationID;
- (NSUInteger)resourceIndex;
- (BOOL)isComplete;
- (BOOL)isWriteComplete;
- (BOOL)isPurgeable;
- (void)waitUntilComplete;
- (BOOL)doesAliasResource:(id)resource;
- (BOOL)doesAliasAllResources:(const id *)resources count:(NSUInteger)count;
- (BOOL)doesAliasAnyResources:(const id *)resources count:(NSUInteger)count;
- (void)didModifyData;
- (NSUInteger)setPurgeableState:(NSUInteger)state;
- (void)setResponsibleProcess:(int)pid;
- (MTLResourceID)gpuResourceID;
- (MTLTextureSwizzleChannels)swizzle;
- (void *)iosurface;
- (NSUInteger)iosurfacePlane;
- (void)kidoSyncFromIOSurfaceIfNeeded;
- (void)kidoSyncToIOSurface;
- (void)kidoSyncToIOSurfaceForce:(BOOL)force;
- (void)kidoMarkIOSurfaceGPUWritten;
- (BOOL)kidoComputeZeroContentHash:(uint64_t *)outHash;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
- (void)replaceRegion:(MTLRegion)region
          mipmapLevel:(NSUInteger)level
                slice:(NSUInteger)slice
            withBytes:(const void *)pixelBytes
          bytesPerRow:(NSUInteger)bytesPerRow
        bytesPerImage:(NSUInteger)bytesPerImage;
- (void)replaceRegion:(MTLRegion)region
          mipmapLevel:(NSUInteger)level
            withBytes:(const void *)pixelBytes
          bytesPerRow:(NSUInteger)bytesPerRow;
- (void)getBytes:(void *)pixelBytes
     bytesPerRow:(NSUInteger)bytesPerRow
   bytesPerImage:(NSUInteger)bytesPerImage
      fromRegion:(MTLRegion)region
     mipmapLevel:(NSUInteger)level
           slice:(NSUInteger)slice;
- (void)getBytes:(void *)pixelBytes
     bytesPerRow:(NSUInteger)bytesPerRow
      fromRegion:(MTLRegion)region
     mipmapLevel:(NSUInteger)level;
- (id)newTextureViewWithPixelFormat:(NSUInteger)pixelFormat;
- (id)newTextureViewWithPixelFormat:(NSUInteger)pixelFormat
                        textureType:(NSUInteger)textureType
                             levels:(NSRange)levelRange
                             slices:(NSRange)sliceRange;
- (id)newTextureViewWithPixelFormat:(NSUInteger)pixelFormat
                        textureType:(NSUInteger)textureType
                             levels:(NSRange)levelRange
                             slices:(NSRange)sliceRange
                            swizzle:(MTLTextureSwizzleChannels)swizzle;
@end
