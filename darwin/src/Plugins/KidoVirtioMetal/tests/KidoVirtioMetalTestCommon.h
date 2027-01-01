/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#pragma once

#import "KidoVirtioMTLInternal.h"
#import "KidoVirtioMTLDevice.h"
#import "KidoVirtioMTLTransport.h"
#import "KidoVirtioMTLCompletion.h"
#import "KidoVirtioMTLLibrary.h"
#import "KidoVirtioMTLPipeline.h"
#import "KidoVirtioMTLResources.h"
#import "KidoVirtioMTLTexture.h"
#import "KidoVirtioMTLSurface.h"
#import "KidoVirtioMTLCommand.h"
#import "KidoVirtioMTLComputeBlit.h"
#import "KidoVirtioMTLRender.h"
#import <IOSurface/IOSurface.h>
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern int gBaseLibSourceCalls;
extern int gBaseLibDataCalls;

@interface MockMTLFunction : NSObject {
@public
    NSString *_name;
    NSData *_bitcode;
    NSUInteger _functionType;
}
- (instancetype)initWithName:(NSString *)name bitcode:(NSData *)bitcode;
- (instancetype)initWithName:(NSString *)name bitcode:(NSData *)bitcode functionType:(NSUInteger)ft;
- (NSString *)name;
- (NSData *)bitcodeData;
- (NSUInteger)functionType;
@end

@interface MockLinkedFunctions : NSObject
@property (nonatomic, retain) NSArray *functions;
@property (nonatomic, retain) NSArray *privateFunctions;
@property (nonatomic, retain) NSArray *binaryFunctions;
@property (nonatomic, retain) NSDictionary *groups;
@end

@interface MockMTLLibrary : NSObject {
@public
    NSData *_airBytes;
}
- (instancetype)initWithAIR:(NSData *)air;
- (id)newFunctionWithName:(NSString *)name;
@end

@interface MockTexDesc : NSObject
@property (nonatomic) NSUInteger textureType;
@property (nonatomic) NSUInteger pixelFormat;
@property (nonatomic) NSUInteger width;
@property (nonatomic) NSUInteger height;
@property (nonatomic) NSUInteger depth;
@property (nonatomic) NSUInteger mipmapLevelCount;
@property (nonatomic) NSUInteger sampleCount;
@property (nonatomic) NSUInteger arrayLength;
@property (nonatomic) NSUInteger resourceOptions;
@property (nonatomic) NSUInteger storageMode;
@property (nonatomic) NSUInteger usage;
@property (nonatomic) BOOL allowGPUOptimizedContents;
@property (nonatomic) MTLTextureSwizzleChannels swizzle;
@end

@interface MockHeapDesc : NSObject
@property (nonatomic) NSUInteger size;
@property (nonatomic) NSUInteger storageMode;
@property (nonatomic) NSUInteger cpuCacheMode;
@property (nonatomic) NSUInteger hazardTrackingMode;
@property (nonatomic) NSUInteger type;
@end

@interface MockSamplerDesc : NSObject
@property (nonatomic) NSUInteger minFilter;
@property (nonatomic) NSUInteger magFilter;
@property (nonatomic) NSUInteger mipFilter;
@property (nonatomic) NSUInteger maxAnisotropy;
@property (nonatomic) NSUInteger sAddressMode;
@property (nonatomic) NSUInteger tAddressMode;
@property (nonatomic) NSUInteger rAddressMode;
@property (nonatomic) NSUInteger borderColor;
@property (nonatomic) BOOL normalizedCoordinates;
@property (nonatomic) NSUInteger compareFunction;
@property (nonatomic) float lodMinClamp;
@property (nonatomic) float lodMaxClamp;
@property (nonatomic) BOOL lodAverage;
@property (nonatomic) BOOL supportArgumentBuffers;
@end

@interface MockStencilDesc : NSObject
@property (nonatomic) NSUInteger stencilCompareFunction;
@property (nonatomic) NSUInteger stencilFailureOperation;
@property (nonatomic) NSUInteger depthFailureOperation;
@property (nonatomic) NSUInteger depthStencilPassOperation;
@property (nonatomic) uint32_t readMask;
@property (nonatomic) uint32_t writeMask;
@end

@interface MockDepthStencilDesc : NSObject
@property (nonatomic) NSUInteger depthCompareFunction;
@property (nonatomic, getter=isDepthWriteEnabled) BOOL depthWriteEnabled;
@property (nonatomic, retain) MockStencilDesc *frontFaceStencil;
@property (nonatomic, retain) MockStencilDesc *backFaceStencil;
@end

@interface MockColorAttachDesc : NSObject
@property (nonatomic) NSUInteger pixelFormat;
@property (nonatomic) NSUInteger writeMask;
@property (nonatomic, getter=isBlendingEnabled) BOOL blendingEnabled;
@property (nonatomic) NSUInteger rgbBlendOperation;
@property (nonatomic) NSUInteger alphaBlendOperation;
@property (nonatomic) NSUInteger sourceRGBBlendFactor;
@property (nonatomic) NSUInteger destinationRGBBlendFactor;
@property (nonatomic) NSUInteger sourceAlphaBlendFactor;
@property (nonatomic) NSUInteger destinationAlphaBlendFactor;
@end

@interface MockVertexAttrDesc : NSObject
@property (nonatomic) NSUInteger format;
@property (nonatomic) NSUInteger offset;
@property (nonatomic) NSUInteger bufferIndex;
@end

@interface MockVertexLayoutDesc : NSObject
@property (nonatomic) NSUInteger stride;
@property (nonatomic) NSUInteger stepFunction;
@property (nonatomic) NSUInteger stepRate;
@end

@interface MockVertexDesc : NSObject
@property (nonatomic, retain) NSMutableArray *attributes;
@property (nonatomic, retain) NSMutableArray *layouts;
@end

@interface MockRenderPipelineDesc : NSObject
@property (nonatomic, retain) id vertexFunction;
@property (nonatomic, retain) id fragmentFunction;
@property (nonatomic, retain) MockLinkedFunctions *vertexLinkedFunctions;
@property (nonatomic, retain) MockLinkedFunctions *fragmentLinkedFunctions;
@property (nonatomic, retain) MockVertexDesc *vertexDescriptor;
@property (nonatomic, retain) NSMutableArray *colorAttachments;
@property (nonatomic) NSUInteger rasterSampleCount;
@property (nonatomic) NSUInteger depthAttachmentPixelFormat;
@property (nonatomic) NSUInteger stencilAttachmentPixelFormat;
@property (nonatomic) NSUInteger inputPrimitiveTopology;
@property (nonatomic, getter=isAlphaToCoverageEnabled) BOOL alphaToCoverageEnabled;
@property (nonatomic, getter=isAlphaToOneEnabled) BOOL alphaToOneEnabled;
@property (nonatomic, getter=isRasterizationEnabled) BOOL rasterizationEnabled;
@property (nonatomic, retain) NSArray *binaryArchives;
@property (nonatomic, copy) NSString *label;
@end

@interface MockRPColorAttach : NSObject
@property (nonatomic, retain) id texture;
@property (nonatomic, retain) id resolveTexture;
@property (nonatomic) NSUInteger level;
@property (nonatomic) NSUInteger slice;
@property (nonatomic) NSUInteger depthPlane;
@property (nonatomic) NSUInteger resolveLevel;
@property (nonatomic) NSUInteger resolveSlice;
@property (nonatomic) NSUInteger resolveDepthPlane;
@property (nonatomic) NSUInteger loadAction;
@property (nonatomic) NSUInteger storeAction;
@property (nonatomic) NSUInteger storeActionOptions;
@property (nonatomic) MTLClearColor clearColor;
@end

@interface MockRPDepthAttach : NSObject
@property (nonatomic, retain) id texture;
@property (nonatomic, retain) id resolveTexture;
@property (nonatomic) NSUInteger level;
@property (nonatomic) NSUInteger slice;
@property (nonatomic) NSUInteger depthPlane;
@property (nonatomic) NSUInteger resolveLevel;
@property (nonatomic) NSUInteger resolveSlice;
@property (nonatomic) NSUInteger resolveDepthPlane;
@property (nonatomic) NSUInteger loadAction;
@property (nonatomic) NSUInteger storeAction;
@property (nonatomic) NSUInteger depthResolveFilter;
@property (nonatomic) double clearDepth;
@end

@interface MockRPStencilAttach : NSObject
@property (nonatomic, retain) id texture;
@property (nonatomic, retain) id resolveTexture;
@property (nonatomic) NSUInteger level;
@property (nonatomic) NSUInteger slice;
@property (nonatomic) NSUInteger depthPlane;
@property (nonatomic) NSUInteger resolveLevel;
@property (nonatomic) NSUInteger resolveSlice;
@property (nonatomic) NSUInteger resolveDepthPlane;
@property (nonatomic) NSUInteger loadAction;
@property (nonatomic) NSUInteger storeAction;
@property (nonatomic) NSUInteger stencilResolveFilter;
@property (nonatomic) uint32_t clearStencil;
@end

@interface MockComputePassDesc : NSObject
@property (nonatomic) NSUInteger dispatchType;
@end

@interface MockRenderPassDesc : NSObject
@property (nonatomic, retain) NSMutableArray *colorAttachments;
@property (nonatomic, retain) MockRPDepthAttach *depthAttachment;
@property (nonatomic, retain) MockRPStencilAttach *stencilAttachment;
@property (nonatomic, retain) id visibilityResultBuffer;
@property (nonatomic) NSUInteger renderTargetWidth;
@property (nonatomic) NSUInteger renderTargetHeight;
@property (nonatomic) NSUInteger renderTargetArrayLength;
@property (nonatomic) NSUInteger defaultRasterSampleCount;
@end

typedef struct MockIOSurface {
    uint32_t width;
    uint32_t height;
    uint32_t bpr;
    uint32_t fourcc;
    uint32_t surfaceID;
    uint32_t seed;
    BOOL hasSyncedSeed;
    uint32_t syncedSeed;
    BOOL planeHasSyncedSeed[4];
    uint32_t planeSyncedSeed[4];
    uint8_t *pixels;
    size_t allocSize;
    size_t planeCount;
    uint8_t *planePixels[4];
    uint32_t planeBpr[4];
    size_t planeAllocSize[4];
    BOOL planeHasSyncState[4];
    KvmIOSurfaceSyncState planeSyncState[4];
    BOOL isDisplayable;
    BOOL isDMACandidateName;
    BOOL hasToken;
    uint8_t token[KMTL_IOSURFACE_TOKEN_LEN];
    BOOL planeHasToken[4];
    uint8_t planeTokens[4][KMTL_IOSURFACE_TOKEN_LEN];
    BOOL needsCPUReadback;
    BOOL bumpSeedOnWriteUnlock;
    BOOL zeroSurfaceID;
} MockIOSurface;

typedef struct MockBackend MockBackend;
typedef void (*MockCommitHookFn)(MockBackend *b, const struct kmtl_uc_call *call, void *hookCtx);

struct MockBackend {
    uint64_t nextHandle;
    uint32_t openCount;
    uint32_t closeCount;
    uint32_t createLibDataCount;
    uint32_t createFnCount;
    uint32_t createComputePsoCount;
    uint32_t createRenderPsoCount;
    uint32_t createBufCount;
    uint32_t destroyBufCount;
    uint32_t writeBufCount;
    uint32_t readBufCount;
    uint32_t diffBufCount;
    uint64_t writeBufBytes;
    uint64_t readBufBytes;
    uint32_t maxWriteBufChunk;
    uint32_t maxReadBufChunk;
    uint32_t mapBufCount;
    uint32_t unmapBufCount;
    uint32_t createTexCount;
    uint32_t destroyTexCount;
    uint32_t exportIOSurfCount;
    uint32_t importIOSurfCount;
    uint32_t replaceRegionCount;
    uint32_t getBytesCount;
    uint32_t commitCount;
    uint32_t waitQueueCount;
    uint32_t acquireDrawableCount;
    uint32_t presentDrawableCount;
    uint32_t lastTexFlags;
    uint8_t lastTexSwizzle[4];
    uint32_t lastTexUsage;
    uint32_t lastTexStorageMode;
    struct kmtl_texture_desc lastTexDesc;
    uint32_t lastLibFnCount;
    uint32_t maxReplaceDataLen;
    uint32_t maxGetBytesDataLen;
    uint64_t lastReplaceDataLen;
    uint64_t lastReplaceBpr;
    uint64_t lastGetBytesDataLen;
    uint64_t lastGetBytesBpr;
    BOOL disableIOSurfaceFeat;
    BOOL disableCompletionPageFeat;
    BOOL enableKernelPageOff;
    BOOL failMarkDirty;
    uint32_t markDirtyCount;
    uint32_t lockBaseReadOnlyCount;
    struct kmtl_iosurface_dirty_req lastDirtyReq;
    uint32_t nextPageOffSeed;
    uint64_t nextPageOffGen;
    uint64_t overrideFamilyMask;
    uint64_t workerCommitSeq;
    uint64_t lastCommitFlags;
    uint64_t lastWaitSeq;
    BOOL failNextCommit;
    BOOL failNextCreateBuffer;
    BOOL forceOverflowSharedBuffers;
    BOOL failNextWriteBuffer;
    BOOL failNextReadBuffer;
    BOOL failNextDiffBuffer;
    BOOL disableDiffBuffer;
    BOOL enableGuestDmabufFeat;
    BOOL enableGPUAddressFeat;
    BOOL rejectCreateBufferOutCap;
    uint64_t nextHostGuestVA;
    BOOL failNextCreateGuestBuffer;
    uint32_t createGuestBufCount;
    uint64_t lastGuestBufAddr;
    uint64_t lastGuestBufLen;
    uint64_t overflowGpuWriteGen;
    BOOL appendVulkanSuffixToName;
    BOOL allowFlexibleRenderPipeline;

    BOOL assignDistinctQueueSlots;
    uint32_t nextQueueSlot;
    BOOL overrideQueueSlotSet;
    uint64_t overrideQueueSlot;
    uint32_t queueSlotGen;
    uint64_t queueHandles[4];
    uint64_t queueCommitSeq[4];

    MockCommitHookFn onCommitEnter;
    void *onCommitCtx;
    MockCommitHookFn onReadBufferEnter;
    void *onReadBufferCtx;
    MockCommitHookFn onWriteBufferEnter;
    void *onWriteBufferCtx;

    uint32_t lastParsedCmdOps[64];
    uint32_t lastParsedCmdCount;
    uint8_t lastStreamBytes[8192];
    uint32_t lastStreamLen;

    uint8_t shmPool[65536];
    uint8_t *overflowStore;
    size_t overflowStoreLen;
    struct kmtl_queue_completion compSlots[4];
    uint8_t texShadow[256];
    uint8_t exportedToken[KMTL_IOSURFACE_TOKEN_LEN];
    BOOL matchExportedTexDescOnImport;
    struct kmtl_texture_desc exportedTexDesc;
};

KidoVirtioMTLTransportOps KvmTestMakeTransportOps(MockBackend *backend, BOOL withSeedAndReadback);

void KvmRunCoreTests(void);
void KvmRunCoherenceTests(void);
void KvmRunTransferTests(void);
void KvmRunCompletionTests(void);
void KvmRunGLIRTests(void);
void KvmRunHeapAliasingTests(void);
