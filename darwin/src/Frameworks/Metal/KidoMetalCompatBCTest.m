/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host-runnable dual-mode (MRC + ARC) unit test suite for Metal 3/4 encoder
 * barriers, timestamp queries, unified-memory Managed vs Private storage modes,
 * logical-to-physical color attachment maps, compatibility SPI selectors, and
 * BC1..BC7 block-compressed guest texture ABI.
 */
#import "KidoMetalInternal.h"
#import "mtl4/KidoMTL4Internal.h"
#undef NDEBUG
#include <assert.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* --- Compile-Time Apple Metal ABI Parity Assertions --- */

_Static_assert(MTLPixelFormatRGB9E5Float == 93, "RGB9E5Float mismatch");
_Static_assert(MTLPixelFormatBC1_RGBA == 130, "BC1_RGBA mismatch");
_Static_assert(MTLPixelFormatBC1_RGBA_sRGB == 131, "BC1_RGBA_sRGB mismatch");
_Static_assert(MTLPixelFormatBC2_RGBA == 132, "BC2_RGBA mismatch");
_Static_assert(MTLPixelFormatBC2_RGBA_sRGB == 133, "BC2_RGBA_sRGB mismatch");
_Static_assert(MTLPixelFormatBC3_RGBA == 134, "BC3_RGBA mismatch");
_Static_assert(MTLPixelFormatBC3_RGBA_sRGB == 135, "BC3_RGBA_sRGB mismatch");
_Static_assert(MTLPixelFormatBC4_RUnorm == 140, "BC4_RUnorm mismatch");
_Static_assert(MTLPixelFormatBC4_RSnorm == 141, "BC4_RSnorm mismatch");
_Static_assert(MTLPixelFormatBC5_RGUnorm == 142, "BC5_RGUnorm mismatch");
_Static_assert(MTLPixelFormatBC5_RGSnorm == 143, "BC5_RGSnorm mismatch");
_Static_assert(MTLPixelFormatBC6H_RGBFloat == 150, "BC6H_RGBFloat mismatch");
_Static_assert(MTLPixelFormatBC6H_RGBUfloat == 151, "BC6H_RGBUfloat mismatch");
_Static_assert(MTLPixelFormatBC7_RGBAUnorm == 152, "BC7_RGBAUnorm mismatch");
_Static_assert(MTLPixelFormatBC7_RGBAUnorm_sRGB == 153, "BC7_RGBAUnorm_sRGB mismatch");
_Static_assert(MTLStorageModeShared == 0, "StorageModeShared mismatch");
_Static_assert(MTLStorageModeManaged == 1, "StorageModeManaged mismatch");
_Static_assert(MTLStorageModePrivate == 2, "StorageModePrivate mismatch");
_Static_assert(MTLStorageModeMemoryless == 3, "StorageModeMemoryless mismatch");
_Static_assert(MTLBarrierScopeBuffers == 1, "BarrierScopeBuffers mismatch");
_Static_assert(MTLBarrierScopeTextures == 2, "BarrierScopeTextures mismatch");
_Static_assert(MTLBarrierScopeRenderTargets == 4, "BarrierScopeRenderTargets mismatch");
_Static_assert(MTLRenderStageVertex == 1, "RenderStageVertex mismatch");
_Static_assert(MTLRenderStageFragment == 2, "RenderStageFragment mismatch");

@interface KidoMTLDevice (CompatTestDecls)
- (BOOL)supportsRaytracing;
- (BOOL)supportsRaytracingFromRender;
- (BOOL)supportsPrimitiveMotionBlur;
- (BOOL)supportsDynamicAttributeStride;
- (BOOL)supportsPlacementSparse;
- (BOOL)supportsNonUniformThreadgroupSize;
- (id)newBufferWithBytes:(const void *)pointer length:(NSUInteger)length options:(MTLResourceOptions)options;
- (id)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor;
- (id)newHeapWithDescriptor:(MTLHeapDescriptor *)descriptor;
- (id)newCommandQueue;
- (id<MTL4CommandAllocator>)newCommandAllocator;
- (id<MTL4CommandQueue>)newMTL4CommandQueue;
- (id<MTL4CommandBuffer>)newCommandBuffer;
@end

@interface KidoMTLHeap (CompatTestDecls)
- (MTLStorageMode)storageMode;
- (MTLResourceOptions)resourceOptions;
@end

@interface KidoMTLBuffer (CompatTestDecls)
- (MTLStorageMode)storageMode;
- (MTLResourceOptions)resourceOptions;
- (MTLCPUCacheMode)cpuCacheMode;
- (MTLHazardTrackingMode)hazardTrackingMode;
- (void)didModifyRange:(NSRange)range;
@end

@interface KidoMTLTexture (CompatTestDecls)
- (void)replaceRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level slice:(NSUInteger)slice withBytes:(const void *)pixelBytes bytesPerRow:(NSUInteger)bytesPerRow bytesPerImage:(NSUInteger)bytesPerImage;
- (void)replaceRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level withBytes:(const void *)pixelBytes bytesPerRow:(NSUInteger)bytesPerRow;
- (void)getBytes:(void *)pixelBytes bytesPerRow:(NSUInteger)bytesPerRow bytesPerImage:(NSUInteger)bytesPerImage fromRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level slice:(NSUInteger)slice;
- (void)getBytes:(void *)pixelBytes bytesPerRow:(NSUInteger)bytesPerRow fromRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level;
- (void)flushCompressionMetadata;
@end

@interface KidoMTLCommandQueue (CompatTestDecls)
- (id)commandBuffer;
@end

@interface KidoMTLCommandBuffer (CompatTestDecls)
- (id)renderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)desc;
- (id)computeCommandEncoder;
- (id)blitCommandEncoder;
- (void)commit;
- (void)waitUntilCompleted;
- (MTLCommandBufferStatus)status;
- (void)insertSplit;
- (void)addProtectedContentBarrier;
- (void)flushCompressionMetadata;
@end

@interface KidoMTLRenderCommandEncoder (CompatTestDecls)
- (void)memoryBarrierWithScope:(MTLBarrierScope)scope afterStages:(MTLRenderStages)after beforeStages:(MTLRenderStages)before;
- (void)memoryBarrierWithResources:(const id *)resources count:(NSUInteger)count afterStages:(MTLRenderStages)after beforeStages:(MTLRenderStages)before;
- (void)textureBarrier;
- (void)barrierAfterQueueStages:(MTLStages)afterQueueStages beforeStages:(MTLStages)beforeStages;
- (void)setColorAttachmentMap:(MTLLogicalToPhysicalColorAttachmentMap *)mapping;
- (void)insertSplit;
- (void)addProtectedContentBarrier;
- (void)flushCompressionMetadata;
- (void)endEncoding;
@end

@interface KidoMTLComputeCommandEncoder (CompatTestDecls)
- (void)memoryBarrierWithScope:(MTLBarrierScope)scope;
- (void)memoryBarrierWithResources:(const id *)resources count:(NSUInteger)count;
- (void)barrierAfterQueueStages:(MTLStages)afterStages beforeStages:(MTLStages)beforeStages;
- (void)insertSplit;
- (void)addProtectedContentBarrier;
- (void)flushCompressionMetadata;
- (void)endEncoding;
@end

@interface KidoMTLBlitCommandEncoder (CompatTestDecls)
- (void)copyFromBuffer:(id)src sourceOffset:(NSUInteger)off sourceBytesPerRow:(NSUInteger)bpr sourceBytesPerImage:(NSUInteger)bpi sourceSize:(MTLSize)sz toTexture:(id)dst destinationSlice:(NSUInteger)sl destinationLevel:(NSUInteger)lv destinationOrigin:(MTLOrigin)org;
- (void)copyFromBuffer:(id)src sourceOffset:(NSUInteger)off sourceBytesPerRow:(NSUInteger)bpr sourceBytesPerImage:(NSUInteger)bpi sourceSize:(MTLSize)sz toTexture:(id)dst destinationSlice:(NSUInteger)sl destinationLevel:(NSUInteger)lv destinationOrigin:(MTLOrigin)org options:(MTLBlitOption)options;
- (void)copyFromTexture:(id)src sourceSlice:(NSUInteger)sl sourceLevel:(NSUInteger)lv sourceOrigin:(MTLOrigin)org sourceSize:(MTLSize)sz toBuffer:(id)dst destinationOffset:(NSUInteger)off destinationBytesPerRow:(NSUInteger)bpr destinationBytesPerImage:(NSUInteger)bpi;
- (void)synchronizeResource:(id)resource;
- (void)synchronizeTexture:(id)texture slice:(NSUInteger)slice level:(NSUInteger)level;
- (void)optimizeContentsForGPUAccess:(id)texture;
- (void)optimizeContentsForGPUAccess:(id)texture slice:(NSUInteger)slice level:(NSUInteger)level;
- (void)optimizeContentsForCPUAccess:(id)texture;
- (void)optimizeContentsForCPUAccess:(id)texture slice:(NSUInteger)slice level:(NSUInteger)level;
- (void)barrierAfterQueueStages:(MTLStages)afterStages beforeStages:(MTLStages)beforeStages;
- (void)insertSplit;
- (void)addProtectedContentBarrier;
- (void)flushCompressionMetadata;
- (void)endEncoding;
@end

@interface KidoMTL4RenderCommandEncoder (CompatTestDecls)
- (void)barrierAfterQueueStages:(MTLStages)afterQueueStages beforeStages:(MTLStages)beforeStages;
- (void)textureBarrier;
- (void)insertSplit;
- (void)addProtectedContentBarrier;
- (void)flushCompressionMetadata;
@end

@interface KidoMTL4ComputeCommandEncoder (CompatTestDecls)
- (void)barrierAfterQueueStages:(MTLStages)afterQueueStages beforeStages:(MTLStages)beforeStages;
- (void)insertSplit;
- (void)addProtectedContentBarrier;
- (void)flushCompressionMetadata;
@end

@interface KidoMTL4CommandBuffer (CompatTestDecls)
- (void)insertSplit;
- (void)addProtectedContentBarrier;
- (void)flushCompressionMetadata;
@end

/* --- Mock Transport Capturing Wire Requests & Command Streams --- */

typedef struct {
    pthread_mutex_t lock;
    struct kmtl_device_slot_info slots[4];
    uint32_t slotCount;
    uint64_t nextHandle;
    uint64_t nextShmOffset;
    uint64_t nextSeq;
    uint8_t *dummyShm;
    size_t dummyShmLen;

    uint32_t createBufferCalls;
    uint64_t lastCreateBufferArg1;

    uint32_t createTextureCalls;
    struct kmtl_texture_desc lastTexDesc;

    uint32_t replaceRegionCalls;
    struct kmtl_tex_region_req lastReplaceReq;
    uint8_t lastReplaceSample[64];
    size_t lastReplaceSampleLen;

    uint32_t getBytesCalls;
    struct kmtl_tex_region_req lastGetBytesReq;

    uint32_t commitCalls;
    uint8_t *lastStream;
    size_t lastStreamLen;
    size_t lastStreamCap;
} CompatMockState;

static CompatMockState gMock;

static io_connect_t
mockOpenControl(void *ctx)
{
    (void)ctx;
    return (io_connect_t)0x9001u;
}

static io_connect_t
mockOpenSlot(void *ctx, uint32_t slotId, uint32_t expectedGen,
             uint32_t *outSlotId, uint32_t *outGen)
{
    (void)ctx;
    if (outSlotId) *outSlotId = slotId;
    if (outGen) *outGen = expectedGen;
    return (io_connect_t)(0x9100u + slotId);
}

static void
mockCloseConnect(void *ctx, io_connect_t conn)
{
    (void)ctx; (void)conn;
}

static BOOL
mockMapBuffer(void *ctx, io_connect_t conn, uint64_t handle,
              mach_vm_address_t *outAddr, mach_vm_size_t *outSize)
{
    (void)conn; (void)handle;
    CompatMockState *m = (CompatMockState *)ctx;
    *outAddr = (mach_vm_address_t)(uintptr_t)m->dummyShm;
    *outSize = (mach_vm_size_t)m->dummyShmLen;
    return YES;
}

static void
mockUnmapBuffer(void *ctx, io_connect_t conn, uint64_t handle)
{
    (void)ctx; (void)conn; (void)handle;
}

static kern_return_t
mockRPC(void *ctx, io_connect_t conn, const struct kmtl_uc_call *call, struct kmtl_resp_hdr *resp)
{
    (void)conn;
    CompatMockState *m = (CompatMockState *)ctx;
    memset(resp, 0, sizeof(*resp));

    pthread_mutex_lock(&m->lock);
    switch (call->req.opcode) {
    case KMTL_OP_LIST_DEVICES: {
        struct kmtl_list_devices_hdr hdr;
        hdr.topology_epoch = 1;
        hdr.count = m->slotCount;
        hdr.total_count = m->slotCount;
        size_t need = sizeof(hdr) + (size_t)m->slotCount * sizeof(struct kmtl_device_slot_info);
        assert(call->out_cap >= need);
        uint8_t *out = (uint8_t *)(uintptr_t)call->out_ptr;
        memcpy(out, &hdr, sizeof(hdr));
        memcpy(out + sizeof(hdr), m->slots,
               (size_t)m->slotCount * sizeof(struct kmtl_device_slot_info));
        resp->status = KMTL_OK;
        resp->extra_len = (uint32_t)need;
        break;
    }
    case KMTL_OP_CREATE_BUFFER: {
        m->createBufferCalls++;
        m->lastCreateBufferArg1 = call->req.arg1;
        uint32_t storage = (uint32_t)((call->req.arg1 & KMTL_RESOURCE_STORAGE_MODE_MASK) >>
                                      KMTL_RESOURCE_STORAGE_MODE_SHIFT);
        uint64_t aligned = (call->req.arg0 + 4095ULL) & ~4095ULL;
        if (aligned == 0) aligned = 4096ULL;
        resp->status = KMTL_OK;
        resp->handle = m->nextHandle++;
        if (storage == KMTL_STORAGE_MODE_PRIVATE) {
            resp->arg0 = KMTL_SHM_OFFSET_NONE;
        } else {
            resp->arg0 = m->nextShmOffset;
            m->nextShmOffset += aligned;
        }
        resp->arg1 = aligned;
        break;
    }
    case KMTL_OP_CREATE_TEXTURE: {
        m->createTextureCalls++;
        assert(call->in_len == sizeof(struct kmtl_texture_desc));
        memcpy(&m->lastTexDesc, (const void *)(uintptr_t)call->in_ptr, sizeof(m->lastTexDesc));
        resp->status = KMTL_OK;
        resp->handle = m->nextHandle++;
        resp->arg0 = 4096ULL;
        resp->arg1 = ((uint64_t)m->lastTexDesc.mipmap_level_count) |
                     ((uint64_t)m->lastTexDesc.sample_count << 32);
        break;
    }
    case KMTL_OP_TEXTURE_REPLACE_REGION: {
        m->replaceRegionCalls++;
        assert(call->in_len >= sizeof(struct kmtl_tex_region_req));
        const uint8_t *in = (const uint8_t *)(uintptr_t)call->in_ptr;
        memcpy(&m->lastReplaceReq, in, sizeof(m->lastReplaceReq));
        assert(call->in_len == sizeof(struct kmtl_tex_region_req) + m->lastReplaceReq.data_len);
        size_t copyN = (size_t)m->lastReplaceReq.data_len;
        if (copyN > sizeof(m->lastReplaceSample))
            copyN = sizeof(m->lastReplaceSample);
        memcpy(m->lastReplaceSample, in + sizeof(struct kmtl_tex_region_req), copyN);
        m->lastReplaceSampleLen = copyN;
        resp->status = KMTL_OK;
        break;
    }
    case KMTL_OP_TEXTURE_GET_BYTES: {
        m->getBytesCalls++;
        assert(call->in_len == sizeof(struct kmtl_tex_region_req));
        memcpy(&m->lastGetBytesReq, (const void *)(uintptr_t)call->in_ptr,
               sizeof(m->lastGetBytesReq));
        assert(call->out_cap >= m->lastGetBytesReq.data_len);
        if (call->out_ptr && m->lastGetBytesReq.data_len > 0) {
            memset((void *)(uintptr_t)call->out_ptr, 0x5A, (size_t)m->lastGetBytesReq.data_len);
        }
        resp->status = KMTL_OK;
        resp->extra_len = (uint32_t)m->lastGetBytesReq.data_len;
        break;
    }
    case KMTL_OP_CREATE_QUEUE:
        resp->status = KMTL_OK;
        resp->handle = m->nextHandle++;
        break;
    case KMTL_OP_COMMIT_COMMAND_BUFFER: {
        m->commitCalls++;
        if (call->in_len > m->lastStreamCap) {
            uint8_t *nb = (uint8_t *)realloc(m->lastStream, call->in_len);
            assert(nb != NULL);
            m->lastStream = nb;
            m->lastStreamCap = call->in_len;
        }
        if (call->in_len > 0)
            memcpy(m->lastStream, (const void *)(uintptr_t)call->in_ptr, call->in_len);
        m->lastStreamLen = call->in_len;
        resp->status = KMTL_OK;
        resp->arg0 = m->nextSeq++;
        break;
    }
    case KMTL_OP_WAIT_QUEUE:
        resp->status = KMTL_OK;
        resp->arg0 = 100;
        resp->arg1 = 200;
        break;
    case KMTL_OP_DESTROY_BUFFER:
    case KMTL_OP_DESTROY_TEXTURE:
    case KMTL_OP_DESTROY_QUEUE:
        resp->status = KMTL_OK;
        break;
    default:
        resp->status = KMTL_ERR_UNSUPP;
        break;
    }
    pthread_mutex_unlock(&m->lock);
    return KERN_SUCCESS;
}

static size_t
collectBarriers(const uint8_t *stream, size_t len, struct kmtl_cmd_barrier *out, size_t cap)
{
    size_t pos = 0;
    size_t count = 0;
    while (pos + sizeof(struct kmtl_cmd_hdr) <= len) {
        struct kmtl_cmd_hdr hdr;
        memcpy(&hdr, stream + pos, sizeof(hdr));
        assert(hdr.size >= sizeof(hdr));
        assert(pos + hdr.size <= len);
        if (hdr.op == KMTL_CMD_MEMORY_BARRIER) {
            assert(hdr.size == sizeof(struct kmtl_cmd_barrier));
            if (count < cap)
                memcpy(&out[count], stream + pos, sizeof(struct kmtl_cmd_barrier));
            count++;
        }
        pos += hdr.size;
    }
    assert(pos == len);
    return count;
}

static size_t
countCmdOp(const uint8_t *stream, size_t len, uint16_t targetOp)
{
    size_t pos = 0;
    size_t count = 0;
    while (pos + sizeof(struct kmtl_cmd_hdr) <= len) {
        struct kmtl_cmd_hdr hdr;
        memcpy(&hdr, stream + pos, sizeof(hdr));
        assert(hdr.size >= sizeof(hdr));
        assert(pos + hdr.size <= len);
        if (hdr.op == targetOp)
            count++;
        pos += hdr.size;
    }
    assert(pos == len);
    return count;
}

static void
setupMockSlots(void)
{
    memset(&gMock, 0, sizeof(gMock));
    pthread_mutex_init(&gMock.lock, NULL);
    gMock.nextHandle = 100;
    gMock.nextShmOffset = 4096;
    gMock.nextSeq = 1;
    gMock.dummyShmLen = 1024 * 1024;
    gMock.dummyShm = (uint8_t *)calloc(1, gMock.dummyShmLen);
    assert(gMock.dummyShm != NULL);

    /* Slot 0: UMA + Graphics + Mac2 + Metal3/4 (native Apple GPU profile) */
    gMock.slots[0].slot_id = 0;
    gMock.slots[0].generation = 1;
    gMock.slots[0].state = KMTL_SLOT_STATE_ONLINE;
    snprintf(gMock.slots[0].info.name, sizeof(gMock.slots[0].info.name), "Apple Silicon GPU");
    gMock.slots[0].info.host_page_size = 4096;
    gMock.slots[0].info.max_buffer_length = 1ULL << 30;
    gMock.slots[0].info.recommended_max_working_set_size = 1ULL << 31;
    gMock.slots[0].info.flags = KMTL_FEAT_UNIFIED_MEMORY | KMTL_FEAT_NATIVE_METALLIB |
                                KMTL_FEAT_GRAPHICS | KMTL_FEAT_DISPLAY;
    gMock.slots[0].info.gpu_family_mask = KMTL_FAM_APPLE7 | KMTL_FAM_COMMON3 |
                                          KMTL_FAM_MAC2 | KMTL_FAM_METAL3 | KMTL_FAM_METAL4;

    /* Slot 1: Non-UMA discrete graphics without Mac2 (translated Vulkan non-BC profile) */
    gMock.slots[1].slot_id = 1;
    gMock.slots[1].generation = 1;
    gMock.slots[1].state = KMTL_SLOT_STATE_ONLINE;
    snprintf(gMock.slots[1].info.name, sizeof(gMock.slots[1].info.name), "Vulkan Translated GPU");
    gMock.slots[1].info.host_page_size = 4096;
    gMock.slots[1].info.max_buffer_length = 1ULL << 30;
    gMock.slots[1].info.recommended_max_working_set_size = 1ULL << 30;
    gMock.slots[1].info.flags = KMTL_FEAT_GRAPHICS;
    gMock.slots[1].info.gpu_family_mask = KMTL_FAM_COMMON3 | KMTL_FAM_METAL3;

    /* Slot 2: Compute-only device (no KMTL_FEAT_GRAPHICS) with Mac2 bit */
    gMock.slots[2].slot_id = 2;
    gMock.slots[2].generation = 1;
    gMock.slots[2].state = KMTL_SLOT_STATE_ONLINE;
    snprintf(gMock.slots[2].info.name, sizeof(gMock.slots[2].info.name), "Compute Only GPU");
    gMock.slots[2].info.host_page_size = 4096;
    gMock.slots[2].info.max_buffer_length = 1ULL << 30;
    gMock.slots[2].info.recommended_max_working_set_size = 1ULL << 30;
    gMock.slots[2].info.flags = KMTL_FEAT_UNIFIED_MEMORY;
    gMock.slots[2].info.gpu_family_mask = KMTL_FAM_MAC2 | KMTL_FAM_COMMON3;

    gMock.slotCount = 3;
}

static void
testTimestampsAndCapabilities(KidoMTLDevice *umaDev, KidoMTLDevice *nonUmaNoBCDev, KidoMTLDevice *computeOnlyDev)
{
    /* Timestamp frequency MUST be 24 MHz (24000000ULL), never 0. */
    assert([umaDev queryTimestampFrequency] == 24000000ULL);
    assert([nonUmaNoBCDev queryTimestampFrequency] == 24000000ULL);
    assert([computeOnlyDev queryTimestampFrequency] == 24000000ULL);

    MTLTimestamp cpu1 = 0, gpu1 = 0, cpu2 = 0, gpu2 = 0;
    [umaDev sampleTimestamps:&cpu1 gpuTimestamp:&gpu1];
    [umaDev sampleTimestamps:&cpu2 gpuTimestamp:&gpu2];
    assert(cpu1 > 0 && gpu1 > 0);
    assert(cpu2 >= cpu1 && gpu2 >= gpu1);
    /* NULL-safe timestamp sampling */
    [umaDev sampleTimestamps:NULL gpuTimestamp:&gpu2];
    [umaDev sampleTimestamps:&cpu2 gpuTimestamp:NULL];
    [umaDev sampleTimestamps:NULL gpuTimestamp:NULL];

    /* Truthful hardware capability queries */
    assert([umaDev isDepth24Stencil8PixelFormatSupported] == NO);
    assert([nonUmaNoBCDev isDepth24Stencil8PixelFormatSupported] == NO);
    assert([computeOnlyDev isDepth24Stencil8PixelFormatSupported] == NO);

    assert([umaDev supportsBCTextureCompression] == YES);
    assert([nonUmaNoBCDev supportsBCTextureCompression] == NO);
    assert([computeOnlyDev supportsBCTextureCompression] == NO);

    assert([umaDev supportsRaytracing] == YES);
    assert([nonUmaNoBCDev supportsRaytracing] == NO);
    assert([umaDev supportsPrimitiveMotionBlur] == NO);
    assert([umaDev supportsDynamicAttributeStride] == NO);
    assert([umaDev supportsPlacementSparse] == NO);
    assert([umaDev supportsNonUniformThreadgroupSize] == YES);
}

static void
testBarriersAndColorAttachmentMap(KidoMTLDevice *dev)
{
    KidoMTLCommandQueue *q = (KidoMTLCommandQueue *)[dev newCommandQueue];
    assert(q != nil);

    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:64 height:64 mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    KidoMTLTexture *rt = (KidoMTLTexture *)[dev newTextureWithDescriptor:td];
    KidoMTLBuffer *buf = (KidoMTLBuffer *)[dev newBufferWithLength:4096 options:MTLResourceStorageModeShared];
    assert(rt != nil && buf != nil);

    /* 1. Render encoder: barrierAfterQueueStages:, textureBarrier, memoryBarrierWithScope:, resources */
    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = rt;
    rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;

    KidoMTLCommandBuffer *cb = (KidoMTLCommandBuffer *)[q commandBuffer];
    KidoMTLRenderCommandEncoder *renc = (KidoMTLRenderCommandEncoder *)[cb renderCommandEncoderWithDescriptor:rpd];
    assert(renc != nil);
    assert([renc respondsToSelector:@selector(barrierAfterQueueStages:beforeStages:)]);
    assert([renc respondsToSelector:@selector(textureBarrier)]);
    assert([renc respondsToSelector:@selector(setColorAttachmentMap:)]);
    assert([renc respondsToSelector:@selector(insertSplit)]);
    assert([renc respondsToSelector:@selector(addProtectedContentBarrier)]);
    assert([renc respondsToSelector:@selector(flushCompressionMetadata)]);

    /* Barrier 0: empty stages -> Fragment -> Vertex fallback, full render scope */
    [renc barrierAfterQueueStages:0 beforeStages:0];
    /* Barrier 1: non-render stages (Dispatch -> Blit) -> Fragment -> Vertex fallback */
    [renc barrierAfterQueueStages:MTLStageDispatch beforeStages:MTLStageBlit];
    /* Barrier 2: explicit render stages (Vertex -> Fragment) */
    [renc barrierAfterQueueStages:MTLStageVertex beforeStages:MTLStageFragment];
    /* Barrier 3: textureBarrier -> REAL Fragment -> Vertex texture/RT barrier */
    [renc textureBarrier];
    /* Barrier 4: memoryBarrierWithScope: Buffers only, Vertex -> Fragment */
    [renc memoryBarrierWithScope:MTLBarrierScopeBuffers afterStages:MTLRenderStageVertex beforeStages:MTLRenderStageFragment];
    /* Zero scope -> must emit nothing */
    [renc memoryBarrierWithScope:0 afterStages:MTLRenderStageFragment beforeStages:MTLRenderStageVertex];
    /* Barrier 5 & 6: resource-based barriers */
    id bufArr[1] = { buf };
    id texArr[1] = { rt };
    [renc memoryBarrierWithResources:bufArr count:1 afterStages:MTLRenderStageFragment beforeStages:MTLRenderStageVertex];
    [renc memoryBarrierWithResources:texArr count:1 afterStages:MTLRenderStageFragment beforeStages:MTLRenderStageVertex];

    /* Color attachment map class + encoder setter */
    MTLLogicalToPhysicalColorAttachmentMap *camap = [[MTLLogicalToPhysicalColorAttachmentMap alloc] init];
    assert([camap getPhysicalIndexForLogicalIndex:0] == 0);
    assert([camap getPhysicalIndexForLogicalIndex:7] == 7);
    assert([camap getPhysicalIndexForLogicalIndex:8] == NSNotFound);
    [camap setPhysicalIndex:3 forLogicalIndex:0];
    [camap setPhysicalIndex:99 forLogicalIndex:0]; /* OOB ignored */
    assert([camap getPhysicalIndexForLogicalIndex:0] == 3);
    MTLLogicalToPhysicalColorAttachmentMap *camapCopy = [camap copy];
    [camap reset];
    assert([camap getPhysicalIndexForLogicalIndex:0] == 0);
    assert([camapCopy getPhysicalIndexForLogicalIndex:0] == 3);
    [renc setColorAttachmentMap:camapCopy];
    [renc setColorAttachmentMap:nil];
    KMTL4_RELEASE(camapCopy);
    KMTL4_RELEASE(camap);

    /* Benign SPI selectors on render encoder and command buffer */
    [renc insertSplit];
    [renc addProtectedContentBarrier];
    [renc flushCompressionMetadata];
    [cb insertSplit];
    [cb addProtectedContentBarrier];
    [cb flushCompressionMetadata];
    [rt flushCompressionMetadata];

    [renc endEncoding];
    /* Post-endEncoding barrier must emit nothing */
    [renc textureBarrier];
    [renc barrierAfterQueueStages:MTLStageFragment beforeStages:MTLStageVertex];

    [cb commit];
    [cb waitUntilCompleted];
    assert([cb status] == MTLCommandBufferStatusCompleted);

    struct kmtl_cmd_barrier barriers[16];
    size_t nb = collectBarriers(gMock.lastStream, gMock.lastStreamLen, barriers, 16);
    assert(nb == 7);
    const uint32_t kFullRenderScope = (uint32_t)(MTLBarrierScopeBuffers | MTLBarrierScopeTextures | MTLBarrierScopeRenderTargets);
    const uint32_t kFragToVtx = (uint32_t)MTLRenderStageFragment | ((uint32_t)MTLRenderStageVertex << 16);
    const uint32_t kVtxToFrag = (uint32_t)MTLRenderStageVertex | ((uint32_t)MTLRenderStageFragment << 16);

    assert(barriers[0].scope == kFullRenderScope && barriers[0].reserved == kFragToVtx);
    assert(barriers[1].scope == kFullRenderScope && barriers[1].reserved == kFragToVtx);
    assert(barriers[2].scope == kFullRenderScope && barriers[2].reserved == kVtxToFrag);
    assert(barriers[3].scope == (uint32_t)(MTLBarrierScopeTextures | MTLBarrierScopeRenderTargets) &&
           barriers[3].reserved == kFragToVtx);
    assert(barriers[4].scope == (uint32_t)MTLBarrierScopeBuffers && barriers[4].reserved == kVtxToFrag);
    assert(barriers[5].scope == (uint32_t)MTLBarrierScopeBuffers && barriers[5].reserved == kFragToVtx);
    assert(barriers[6].scope == (uint32_t)(MTLBarrierScopeTextures | MTLBarrierScopeRenderTargets) &&
           barriers[6].reserved == kFragToVtx);

    /* 2. Compute encoder: barrierAfterQueueStages: emits Buffers|Textures; invalid RT scope dropped */
    KidoMTLCommandBuffer *cb2 = (KidoMTLCommandBuffer *)[q commandBuffer];
    KidoMTLComputeCommandEncoder *cenc = (KidoMTLComputeCommandEncoder *)[cb2 computeCommandEncoder];
    assert([cenc respondsToSelector:@selector(barrierAfterQueueStages:beforeStages:)]);
    assert([cenc respondsToSelector:@selector(insertSplit)]);
    assert([cenc respondsToSelector:@selector(addProtectedContentBarrier)]);
    assert([cenc respondsToSelector:@selector(flushCompressionMetadata)]);

    [cenc barrierAfterQueueStages:MTLStageDispatch beforeStages:MTLStageDispatch];
    [cenc memoryBarrierWithScope:MTLBarrierScopeRenderTargets]; /* invalid on compute -> ignored */
    [cenc memoryBarrierWithResources:bufArr count:1];
    [cenc memoryBarrierWithResources:texArr count:1];
    [cenc insertSplit];
    [cenc addProtectedContentBarrier];
    [cenc flushCompressionMetadata];
    [cenc endEncoding];
    [cenc barrierAfterQueueStages:MTLStageAll beforeStages:MTLStageAll]; /* post-end ignored */

    [cb2 commit];
    [cb2 waitUntilCompleted];
    nb = collectBarriers(gMock.lastStream, gMock.lastStreamLen, barriers, 16);
    assert(nb == 3);
    assert(barriers[0].scope == (uint32_t)(MTLBarrierScopeBuffers | MTLBarrierScopeTextures) && barriers[0].reserved == 0);
    assert(barriers[1].scope == (uint32_t)MTLBarrierScopeBuffers && barriers[1].reserved == 0);
    assert(barriers[2].scope == (uint32_t)MTLBarrierScopeTextures && barriers[2].reserved == 0);

    /* 3. Blit encoder: barrierAfterQueueStages:, synchronizeResource:, synchronizeTexture:, optimize*, SPI */
    KidoMTLCommandBuffer *cb3 = (KidoMTLCommandBuffer *)[q commandBuffer];
    KidoMTLBlitCommandEncoder *benc = (KidoMTLBlitCommandEncoder *)[cb3 blitCommandEncoder];
    assert([benc respondsToSelector:@selector(barrierAfterQueueStages:beforeStages:)]);
    assert([benc respondsToSelector:@selector(synchronizeResource:)]);
    assert([benc respondsToSelector:@selector(synchronizeTexture:slice:level:)]);
    assert([benc respondsToSelector:@selector(optimizeContentsForGPUAccess:)]);
    assert([benc respondsToSelector:@selector(optimizeContentsForCPUAccess:slice:level:)]);
    assert([benc respondsToSelector:@selector(insertSplit)]);
    assert([benc respondsToSelector:@selector(addProtectedContentBarrier)]);
    assert([benc respondsToSelector:@selector(flushCompressionMetadata)]);

    [benc barrierAfterQueueStages:MTLStageDispatch beforeStages:MTLStageBlit];
    [benc synchronizeResource:buf];
    [benc synchronizeResource:rt];
    [benc synchronizeResource:nil];
    [benc synchronizeTexture:rt slice:0 level:0];
    [benc synchronizeTexture:nil slice:0 level:0];
    [benc optimizeContentsForGPUAccess:rt];
    [benc optimizeContentsForGPUAccess:rt slice:0 level:0];
    [benc optimizeContentsForCPUAccess:rt];
    [benc optimizeContentsForCPUAccess:rt slice:0 level:0];
    [benc insertSplit];
    [benc addProtectedContentBarrier];
    [benc flushCompressionMetadata];
    [benc endEncoding];

    [cb3 commit];
    [cb3 waitUntilCompleted];
    assert(collectBarriers(gMock.lastStream, gMock.lastStreamLen, barriers, 16) == 0);

    /* 4. Metal 4 Render & Compute encoders: barriers + colorAttachmentMap + SPI */
    id<MTL4CommandAllocator> alloc4 = [dev newCommandAllocator];
    id<MTL4CommandQueue> q4 = [dev newMTL4CommandQueue];
    id<MTL4CommandBuffer> cb4 = [dev newCommandBuffer];
    assert(alloc4 != nil && q4 != nil && cb4 != nil);

    [cb4 beginCommandBufferWithAllocator:alloc4];
    [(KidoMTL4CommandBuffer *)cb4 insertSplit];
    [(KidoMTL4CommandBuffer *)cb4 addProtectedContentBarrier];
    [(KidoMTL4CommandBuffer *)cb4 flushCompressionMetadata];

    MTL4RenderPassDescriptor *rpd4 = [[MTL4RenderPassDescriptor alloc] init];
    rpd4.colorAttachments[0].texture = rt;
    rpd4.colorAttachments[0].loadAction = MTLLoadActionClear;
    rpd4.colorAttachments[0].storeAction = MTLStoreActionStore;
    KidoMTL4RenderCommandEncoder *renc4 = (KidoMTL4RenderCommandEncoder *)[cb4 renderCommandEncoderWithDescriptor:rpd4];
    assert(renc4 != nil);
    [renc4 barrierAfterQueueStages:MTLStageDispatch beforeStages:MTLStageVertex visibilityOptions:MTL4VisibilityOptionDevice];
    [renc4 barrierAfterQueueStages:0 beforeStages:0];
    [renc4 textureBarrier];
    MTLLogicalToPhysicalColorAttachmentMap *m4 = [[MTLLogicalToPhysicalColorAttachmentMap alloc] init];
    [m4 setPhysicalIndex:1 forLogicalIndex:0];
    [renc4 setColorAttachmentMap:m4];
    [renc4 setColorAttachmentMap:nil];
    KMTL4_RELEASE(m4);
    [renc4 insertSplit];
    [renc4 addProtectedContentBarrier];
    [renc4 flushCompressionMetadata];
    [renc4 endEncoding];
    KMTL4_RELEASE(rpd4);

    KidoMTL4ComputeCommandEncoder *cenc4 = (KidoMTL4ComputeCommandEncoder *)[cb4 computeCommandEncoder];
    assert(cenc4 != nil);
    [cenc4 setThreadgroupMemoryLength:64 atIndex:0]; /* enter compute sub-pass */
    [cenc4 barrierAfterQueueStages:MTLStageDispatch beforeStages:MTLStageDispatch];
    [cenc4 insertSplit];
    [cenc4 addProtectedContentBarrier];
    [cenc4 flushCompressionMetadata];
    [cenc4 endEncoding];
    [cb4 endCommandBuffer];

    id<MTL4CommandBuffer> batch[1] = { cb4 };
    [q4 commit:batch count:1];
    nb = collectBarriers(gMock.lastStream, gMock.lastStreamLen, barriers, 16);
    assert(nb == 4);
    assert(barriers[0].scope == kFullRenderScope && barriers[0].reserved == kFragToVtx);
    assert(barriers[1].scope == kFullRenderScope && barriers[1].reserved == kFragToVtx);
    assert(barriers[2].scope == (uint32_t)(MTLBarrierScopeTextures | MTLBarrierScopeRenderTargets) &&
           barriers[2].reserved == kFragToVtx);
    assert(barriers[3].scope == (uint32_t)(MTLBarrierScopeBuffers | MTLBarrierScopeTextures) &&
           barriers[3].reserved == 0);

    KMTL4_RELEASE(cb4);
    KMTL4_RELEASE(q4);
    KMTL4_RELEASE(alloc4);
    KMTL4_RELEASE(buf);
    KMTL4_RELEASE(rt);
    KMTL4_RELEASE(q);
}

static void
testStorageModeManagedVsPrivate(KidoMTLDevice *umaDev, KidoMTLDevice *nonUmaDev)
{
    /* --- UMA Device: Managed remaps to Shared; Private stays strictly Private --- */
    MTLResourceOptions managedOpts = MTLResourceStorageModeManaged |
                                     MTLResourceCPUCacheModeWriteCombined |
                                     MTLResourceHazardTrackingModeUntracked;
    KidoMTLBuffer *umaManagedBuf = (KidoMTLBuffer *)[umaDev newBufferWithLength:4096 options:managedOpts];
    assert(umaManagedBuf != nil);
    assert([umaManagedBuf storageMode] == MTLStorageModeShared);
    assert([umaManagedBuf cpuCacheMode] == MTLCPUCacheModeWriteCombined);
    assert([umaManagedBuf hazardTrackingMode] == MTLHazardTrackingModeUntracked);
    assert([umaManagedBuf contents] != NULL);
    uint32_t wireBufStorage = (uint32_t)((gMock.lastCreateBufferArg1 & KMTL_RESOURCE_STORAGE_MODE_MASK) >>
                                         KMTL_RESOURCE_STORAGE_MODE_SHIFT);
    assert(wireBufStorage == KMTL_STORAGE_MODE_SHARED);
    [umaManagedBuf didModifyRange:NSMakeRange(0, 256)];

    const uint8_t initBytes[16] = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16 };
    KidoMTLBuffer *umaManagedInit = (KidoMTLBuffer *)[umaDev newBufferWithBytes:initBytes
                                                                         length:sizeof(initBytes)
                                                                        options:MTLResourceStorageModeManaged];
    assert(umaManagedInit != nil);
    assert([umaManagedInit storageMode] == MTLStorageModeShared);
    assert(memcmp([umaManagedInit contents], initBytes, sizeof(initBytes)) == 0);

    /* Private buffer MUST remain Private (zero-BAR4, NULL contents, Private on wire) */
    KidoMTLBuffer *umaPrivBuf = (KidoMTLBuffer *)[umaDev newBufferWithLength:8192 options:MTLResourceStorageModePrivate];
    assert(umaPrivBuf != nil);
    assert([umaPrivBuf storageMode] == MTLStorageModePrivate);
    assert([umaPrivBuf contents] == NULL);
    wireBufStorage = (uint32_t)((gMock.lastCreateBufferArg1 & KMTL_RESOURCE_STORAGE_MODE_MASK) >>
                                KMTL_RESOURCE_STORAGE_MODE_SHIFT);
    assert(wireBufStorage == KMTL_STORAGE_MODE_PRIVATE);

    /* newBufferWithBytes: MUST reject Private */
    assert([umaDev newBufferWithBytes:initBytes length:sizeof(initBytes) options:MTLResourceStorageModePrivate] == nil);

    /* UMA Managed texture remaps to Shared and allows replaceRegion:/getBytes: */
    MTLTextureDescriptor *tdM = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                   width:8 height:8 mipmapped:NO];
    tdM.storageMode = MTLStorageModeManaged;
    KidoMTLTexture *umaManagedTex = (KidoMTLTexture *)[umaDev newTextureWithDescriptor:tdM];
    assert(umaManagedTex != nil);
    assert([umaManagedTex storageMode] == MTLStorageModeShared);
    assert(gMock.lastTexDesc.storage_mode == KMTL_STORAGE_MODE_SHARED);

    uint8_t px[8 * 8 * 4];
    memset(px, 0x33, sizeof(px));
    gMock.replaceRegionCalls = 0;
    [umaManagedTex replaceRegion:MTLRegionMake2D(0, 0, 8, 8) mipmapLevel:0 withBytes:px bytesPerRow:32];
    assert(gMock.replaceRegionCalls == 1);

    /* UMA Private texture MUST remain strictly Private and reject CPU replaceRegion/getBytes */
    MTLTextureDescriptor *tdP = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                   width:8 height:8 mipmapped:NO];
    tdP.storageMode = MTLStorageModePrivate;
    KidoMTLTexture *umaPrivTex = (KidoMTLTexture *)[umaDev newTextureWithDescriptor:tdP];
    assert(umaPrivTex != nil);
    assert([umaPrivTex storageMode] == MTLStorageModePrivate);
    assert(gMock.lastTexDesc.storage_mode == KMTL_STORAGE_MODE_PRIVATE);

    gMock.replaceRegionCalls = 0;
    gMock.getBytesCalls = 0;
    [umaPrivTex replaceRegion:MTLRegionMake2D(0, 0, 8, 8) mipmapLevel:0 withBytes:px bytesPerRow:32];
    [umaPrivTex getBytes:px bytesPerRow:32 fromRegion:MTLRegionMake2D(0, 0, 8, 8) mipmapLevel:0];
    assert(gMock.replaceRegionCalls == 0);
    assert(gMock.getBytesCalls == 0);

    /* Heap: Managed -> Shared on UMA; Private stays Private */
    MTLHeapDescriptor *hdM = [[MTLHeapDescriptor alloc] init];
    hdM.size = 16384;
    hdM.storageMode = MTLStorageModeManaged;
    KidoMTLHeap *heapM = (KidoMTLHeap *)[umaDev newHeapWithDescriptor:hdM];
    assert(heapM != nil && [heapM storageMode] == MTLStorageModeShared);
    MTLHeapDescriptor *hdP = [[MTLHeapDescriptor alloc] init];
    hdP.size = 16384;
    hdP.storageMode = MTLStorageModePrivate;
    KidoMTLHeap *heapP = (KidoMTLHeap *)[umaDev newHeapWithDescriptor:hdP];
    assert(heapP != nil && [heapP storageMode] == MTLStorageModePrivate);

    /* --- Non-UMA discrete device preserves Managed on wire --- */
    KidoMTLBuffer *discManagedBuf = (KidoMTLBuffer *)[nonUmaDev newBufferWithLength:4096
                                                                            options:MTLResourceStorageModeManaged];
    assert(discManagedBuf != nil);
    assert([discManagedBuf storageMode] == MTLStorageModeManaged);
    wireBufStorage = (uint32_t)((gMock.lastCreateBufferArg1 & KMTL_RESOURCE_STORAGE_MODE_MASK) >>
                                KMTL_RESOURCE_STORAGE_MODE_SHIFT);
    assert(wireBufStorage == KMTL_STORAGE_MODE_MANAGED);

    KidoMTLTexture *discManagedTex = (KidoMTLTexture *)[nonUmaDev newTextureWithDescriptor:tdM];
    assert(discManagedTex != nil);
    assert([discManagedTex storageMode] == MTLStorageModeManaged);
    assert(gMock.lastTexDesc.storage_mode == KMTL_STORAGE_MODE_MANAGED);
    gMock.replaceRegionCalls = 0;
    [discManagedTex replaceRegion:MTLRegionMake2D(0, 0, 8, 8) mipmapLevel:0 withBytes:px bytesPerRow:32];
    assert(gMock.replaceRegionCalls == 1);

    KMTL4_RELEASE(discManagedTex);
    KMTL4_RELEASE(discManagedBuf);
    KMTL4_RELEASE(heapP);
    KMTL4_RELEASE(hdP);
    KMTL4_RELEASE(heapM);
    KMTL4_RELEASE(hdM);
    KMTL4_RELEASE(umaPrivTex);
    KMTL4_RELEASE(umaManagedTex);
    KMTL4_RELEASE(umaPrivBuf);
    KMTL4_RELEASE(umaManagedInit);
    KMTL4_RELEASE(umaManagedBuf);
}

typedef struct {
    MTLPixelFormat fmt;
    uint32_t expectedBlockBytes;
} BCFormatCase;

static void
testBC1ToBC7GuestTextureABI(KidoMTLDevice *dev)
{
    static const BCFormatCase kBCFormats[14] = {
        { MTLPixelFormatBC1_RGBA,            8  },
        { MTLPixelFormatBC1_RGBA_sRGB,       8  },
        { MTLPixelFormatBC2_RGBA,            16 },
        { MTLPixelFormatBC2_RGBA_sRGB,       16 },
        { MTLPixelFormatBC3_RGBA,            16 },
        { MTLPixelFormatBC3_RGBA_sRGB,       16 },
        { MTLPixelFormatBC4_RUnorm,          8  },
        { MTLPixelFormatBC4_RSnorm,          8  },
        { MTLPixelFormatBC5_RGUnorm,         16 },
        { MTLPixelFormatBC5_RGSnorm,         16 },
        { MTLPixelFormatBC6H_RGBFloat,       16 },
        { MTLPixelFormatBC6H_RGBUfloat,      16 },
        { MTLPixelFormatBC7_RGBAUnorm,       16 },
        { MTLPixelFormatBC7_RGBAUnorm_sRGB,  16 },
    };

    KidoMTLCommandQueue *q = (KidoMTLCommandQueue *)[dev newCommandQueue];
    KidoMTLBuffer *stageBuf = (KidoMTLBuffer *)[dev newBufferWithLength:65536 options:MTLResourceStorageModeShared];
    id<MTL4CommandAllocator> alloc4 = [dev newCommandAllocator];
    id<MTL4CommandQueue> q4 = [dev newMTL4CommandQueue];
    id<MTL4CommandBuffer> cb4 = [dev newCommandBuffer];
    assert(q != nil && stageBuf != nil && alloc4 != nil && q4 != nil && cb4 != nil);

    /* Non-BC sanity check */
    assert(KidoPixelFormatIsBC(MTLPixelFormatRGBA8Unorm) == NO);
    assert(KidoPixelFormatIsBC(MTLPixelFormatASTC_4x4_LDR) == NO);

    uint8_t uploadBuf[4096];
    for (size_t i = 0; i < sizeof(uploadBuf); i++)
        uploadBuf[i] = (uint8_t)((i * 37u + 13u) & 0xFFu);

    for (size_t i = 0; i < 14; i++) {
        MTLPixelFormat fmt = kBCFormats[i].fmt;
        uint32_t bb = kBCFormats[i].expectedBlockBytes;

        assert(KidoPixelFormatIsBC(fmt) == YES);
        uint32_t bw = 0, bh = 0, bbytes = 0;
        KidoPixelFormatBlockInfo(fmt, &bw, &bh, &bbytes);
        assert(bw == 4 && bh == 4 && bbytes == bb);

        /* 1. Exact heapTextureSizeAndAlignWithDescriptor: on 64x64 1-mip */
        MTLTextureDescriptor *td64 = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt
                                                                                        width:64 height:64 mipmapped:NO];
        MTLSizeAndAlign sa64 = [dev heapTextureSizeAndAlignWithDescriptor:td64];
        assert(sa64.align == 256);
        assert(sa64.size == (NSUInteger)(16u * 16u * bb)); /* 2048 for 8B, 4096 for 16B */

        /* 2. Non-multiple-of-4 mipmapped texture: 13x11 -> mips 13x11, 6x5, 3x2, 1x1 */
        MTLTextureDescriptor *tdNPOT = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt
                                                                                          width:13 height:11 mipmapped:YES];
        assert(tdNPOT.mipmapLevelCount == 4);
        /* Blocks: mip0=4*3=12, mip1=2*2=4, mip2=1*1=1, mip3=1*1=1 -> 18 blocks */
        NSUInteger expectedNPOTRaw = 18u * bb;
        NSUInteger expectedNPOTAligned = (expectedNPOTRaw + 255u) & ~255u;
        MTLSizeAndAlign saNPOT = [dev heapTextureSizeAndAlignWithDescriptor:tdNPOT];
        assert(saNPOT.align == 256);
        assert(saNPOT.size == expectedNPOTAligned);

        KidoMTLTexture *tex = (KidoMTLTexture *)[dev newTextureWithDescriptor:tdNPOT];
        assert(tex != nil);
        assert([tex pixelFormat] == fmt);
        assert([tex width] == 13 && [tex height] == 11 && [tex mipmapLevelCount] == 4);
        assert(gMock.lastTexDesc.pixel_format == (uint32_t)fmt);

        /* 3. Upload every mip level via replaceRegion: and verify exact compressed byte count */
        const NSUInteger mipW[4] = { 13, 6, 3, 1 };
        const NSUInteger mipH[4] = { 11, 5, 2, 1 };
        const NSUInteger mipBlocksW[4] = { 4, 2, 1, 1 };
        const NSUInteger mipBlocksH[4] = { 3, 2, 1, 1 };

        for (NSUInteger lvl = 0; lvl < 4; lvl++) {
            NSUInteger rowBytes = mipBlocksW[lvl] * bb;
            NSUInteger expectedBytes = rowBytes * mipBlocksH[lvl];
            gMock.replaceRegionCalls = 0;
            [tex replaceRegion:MTLRegionMake2D(0, 0, mipW[lvl], mipH[lvl])
                   mipmapLevel:lvl
                     withBytes:uploadBuf
                   bytesPerRow:rowBytes];
            assert(gMock.replaceRegionCalls == 1);
            assert(gMock.lastReplaceReq.mipmap_level == (uint32_t)lvl);
            assert(gMock.lastReplaceReq.width == (uint32_t)mipW[lvl]);
            assert(gMock.lastReplaceReq.height == (uint32_t)mipH[lvl]);
            assert(gMock.lastReplaceReq.bytes_per_row == (uint64_t)rowBytes);
            assert(gMock.lastReplaceReq.data_len == (uint64_t)expectedBytes);
            assert(memcmp(gMock.lastReplaceSample, uploadBuf, gMock.lastReplaceSampleLen) == 0);
        }

        /* 4. Padded bytesPerRow on 13x11 mip 0: (blocksH - 1) * paddedBpr + rowMin */
        NSUInteger paddedBpr = 256;
        NSUInteger expectedPadded = (3u - 1u) * paddedBpr + (4u * bb);
        gMock.replaceRegionCalls = 0;
        [tex replaceRegion:MTLRegionMake2D(0, 0, 13, 11)
               mipmapLevel:0
                 withBytes:uploadBuf
               bytesPerRow:paddedBpr];
        assert(gMock.replaceRegionCalls == 1);
        assert(gMock.lastReplaceReq.data_len == (uint64_t)expectedPadded);

        /* 5. Readback via getBytes: on mip 0 */
        uint8_t readBack[512];
        memset(readBack, 0, sizeof(readBack));
        gMock.getBytesCalls = 0;
        [tex getBytes:readBack bytesPerRow:(4u * bb) fromRegion:MTLRegionMake2D(0, 0, 13, 11) mipmapLevel:0];
        assert(gMock.getBytesCalls == 1);
        assert(gMock.lastGetBytesReq.data_len == (uint64_t)(12u * bb));
        assert(readBack[0] == 0x5A && readBack[12u * bb - 1u] == 0x5A);

        /* 6. Blit copyFromBuffer:toTexture: and copyFromTexture:toBuffer: on all 4 mips */
        KidoMTLCommandBuffer *cb = (KidoMTLCommandBuffer *)[q commandBuffer];
        KidoMTLBlitCommandEncoder *benc = (KidoMTLBlitCommandEncoder *)[cb blitCommandEncoder];
        for (NSUInteger lvl = 0; lvl < 4; lvl++) {
            NSUInteger bpr = mipBlocksW[lvl] * bb;
            [benc copyFromBuffer:stageBuf sourceOffset:0 sourceBytesPerRow:bpr sourceBytesPerImage:0
                      sourceSize:MTLSizeMake(mipW[lvl], mipH[lvl], 1) toTexture:tex
                destinationSlice:0 destinationLevel:lvl destinationOrigin:MTLOriginMake(0, 0, 0)];
            [benc copyFromTexture:tex sourceSlice:0 sourceLevel:lvl sourceOrigin:MTLOriginMake(0, 0, 0)
                       sourceSize:MTLSizeMake(mipW[lvl], mipH[lvl], 1) toBuffer:stageBuf
                destinationOffset:0 destinationBytesPerRow:bpr destinationBytesPerImage:0];
        }
        [benc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) == 4);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER) == 4);

        /* 7. Metal 4 unified compute encoder blit copy for BC format */
        [alloc4 reset];
        [cb4 beginCommandBufferWithAllocator:alloc4];
        id<MTL4ComputeCommandEncoder> ce4 = [cb4 computeCommandEncoder];
        [ce4 copyFromBuffer:stageBuf sourceOffset:0 sourceBytesPerRow:(4u * bb) sourceBytesPerImage:0
                 sourceSize:MTLSizeMake(13, 11, 1) toTexture:tex
           destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
        [ce4 endEncoding];
        [cb4 endCommandBuffer];
        id<MTL4CommandBuffer> b4[1] = { cb4 };
        [q4 commit:b4 count:1];
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) == 1);

        KMTL4_RELEASE(tex);
    }

    /* Cube & 3D BC7 heap size tests */
    MTLTextureDescriptor *cubeBC7 = [MTLTextureDescriptor textureCubeDescriptorWithPixelFormat:MTLPixelFormatBC7_RGBAUnorm
                                                                                          size:32 mipmapped:NO];
    MTLSizeAndAlign saCube = [dev heapTextureSizeAndAlignWithDescriptor:cubeBC7];
    /* 32x32 BC7 = 8*8*16 = 1024 B/face * 6 faces = 6144 B */
    assert(saCube.align == 256 && saCube.size == 6144u);

    MTLTextureDescriptor *tex3dBC1 = [[MTLTextureDescriptor alloc] init];
    tex3dBC1.textureType = MTLTextureType3D;
    tex3dBC1.pixelFormat = MTLPixelFormatBC1_RGBA;
    tex3dBC1.width = 16;
    tex3dBC1.height = 16;
    tex3dBC1.depth = 4;
    tex3dBC1.mipmapLevelCount = 1;
    MTLSizeAndAlign sa3D = [dev heapTextureSizeAndAlignWithDescriptor:tex3dBC1];
    /* 16x16 BC1 = 4*4*8 = 128 B/slice * 4 slices = 512 B */
    assert(sa3D.align == 256 && sa3D.size == 512u);
    KMTL4_RELEASE(tex3dBC1);

    /* Chunked getBytes: for > 8 MiB BC7 texture (4096x4096 = 16 MiB -> 2 strips of 8 MiB) */
    MTLTextureDescriptor *td4kBC7 = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBC7_RGBAUnorm
                                                                                       width:4096 height:4096 mipmapped:NO];
    KidoMTLTexture *tex4kBC7 = (KidoMTLTexture *)[dev newTextureWithDescriptor:td4kBC7];
    assert(tex4kBC7 != nil);
    uint8_t *buf16m = (uint8_t *)calloc(1, 16u * 1024u * 1024u);
    assert(buf16m != NULL);
    gMock.getBytesCalls = 0;
    [tex4kBC7 getBytes:buf16m bytesPerRow:(1024u * 16u) fromRegion:MTLRegionMake2D(0, 0, 4096, 4096) mipmapLevel:0];
    assert(gMock.getBytesCalls == 2);
    assert(buf16m[0] == 0x5A && buf16m[16u * 1024u * 1024u - 1u] == 0x5A);
    free(buf16m);
    KMTL4_RELEASE(tex4kBC7);

    /* --- Fail-Closed Validation & Overflow Rejection Tests --- */

    /* Invalid BC texture types and sample counts rejected */
    MTLTextureDescriptor *badType = [[MTLTextureDescriptor alloc] init];
    badType.pixelFormat = MTLPixelFormatBC7_RGBAUnorm;
    badType.width = 16;
    badType.height = 16;
    badType.textureType = MTLTextureType1D;
    assert([dev newTextureWithDescriptor:badType] == nil);
    badType.textureType = MTLTextureTypeTextureBuffer;
    assert([dev newTextureWithDescriptor:badType] == nil);
    badType.textureType = MTLTextureType2DMultisample;
    badType.sampleCount = 4;
    assert([dev newTextureWithDescriptor:badType] == nil);
    badType.textureType = MTLTextureType2D;
    badType.sampleCount = 4;
    assert([dev newTextureWithDescriptor:badType] == nil);
    badType.sampleCount = 1;
    badType.mipmapLevelCount = 100; /* exceeds maxMips */
    assert([dev newTextureWithDescriptor:badType] == nil);
    KMTL4_RELEASE(badType);

    /* Overflowing heapTextureSizeAndAlignWithDescriptor: returns {0, 0} */
    MTLTextureDescriptor *ovfDesc = [[MTLTextureDescriptor alloc] init];
    ovfDesc.pixelFormat = MTLPixelFormatBC7_RGBAUnorm;
    ovfDesc.width = UINT32_MAX;
    ovfDesc.height = UINT32_MAX;
    ovfDesc.depth = 1;
    MTLSizeAndAlign saOvf = [dev heapTextureSizeAndAlignWithDescriptor:ovfDesc];
    assert(saOvf.size == 0 && saOvf.align == 0);
    assert([dev newTextureWithDescriptor:ovfDesc] == nil);
    ovfDesc.width = 16;
    ovfDesc.height = 16;
    ovfDesc.arrayLength = NSUIntegerMax;
    ovfDesc.textureType = MTLTextureTypeCubeArray;
    saOvf = [dev heapTextureSizeAndAlignWithDescriptor:ovfDesc];
    assert(saOvf.size == 0 && saOvf.align == 0);
    saOvf = [dev heapTextureSizeAndAlignWithDescriptor:nil];
    assert(saOvf.size == 0 && saOvf.align == 0);
    KMTL4_RELEASE(ovfDesc);

    /* Overflowing KidoRegionTransferBytesChecked cases */
    size_t outB = 12345;
    assert(KidoRegionTransferBytesChecked(MTLPixelFormatBC7_RGBAUnorm, 0, 16, 1, 64, 0, &outB) == NO);
    assert(KidoRegionTransferBytesChecked(MTLPixelFormatBC7_RGBAUnorm, 16, 16, 1, 32, 0, &outB) == NO); /* bpr < 64 */
    assert(KidoRegionTransferBytesChecked(MTLPixelFormatBC7_RGBAUnorm, 16, 16, 2, 64, 128, &outB) == NO); /* bpi < 256 */
    assert(KidoRegionTransferBytesChecked(MTLPixelFormatBC7_RGBAUnorm, NSUIntegerMax, 4, 1, 0, 0, &outB) == NO);
    assert(KidoRegionTransferBytesChecked(MTLPixelFormatBC7_RGBAUnorm, 16, NSUIntegerMax, 1, NSUIntegerMax, 0, &outB) == NO);
    assert(KidoRegionTransferBytesChecked(MTLPixelFormatBC1_RGBA, 16, 16, NSUIntegerMax, 32, NSUIntegerMax / 2, &outB) == NO);

    /* Misaligned BC region / OOB mip / undersized bpr rejected on replaceRegion & copyFromBuffer */
    MTLTextureDescriptor *tdCheck = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBC7_RGBAUnorm
                                                                                       width:13 height:11 mipmapped:YES];
    KidoMTLTexture *texCheck = (KidoMTLTexture *)[dev newTextureWithDescriptor:tdCheck];
    assert(texCheck != nil);

    gMock.replaceRegionCalls = 0;
    /* Misaligned origin (2,0) */
    [texCheck replaceRegion:MTLRegionMake2D(2, 0, 4, 4) mipmapLevel:0 withBytes:uploadBuf bytesPerRow:16];
    /* Non-block-aligned interior width (6 != edge 13) */
    [texCheck replaceRegion:MTLRegionMake2D(0, 0, 6, 4) mipmapLevel:0 withBytes:uploadBuf bytesPerRow:32];
    /* OOB mip level (4 >= 4, and 64 >= 64 shift guard) */
    [texCheck replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:4 withBytes:uploadBuf bytesPerRow:16];
    [texCheck replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:64 withBytes:uploadBuf bytesPerRow:16];
    /* OOB slice */
    [texCheck replaceRegion:MTLRegionMake2D(0, 0, 13, 11) mipmapLevel:0 slice:1 withBytes:uploadBuf bytesPerRow:64 bytesPerImage:0];
    /* Undersized bytesPerRow (16 < 64) */
    [texCheck replaceRegion:MTLRegionMake2D(0, 0, 13, 11) mipmapLevel:0 withBytes:uploadBuf bytesPerRow:16];
    assert(gMock.replaceRegionCalls == 0);

    /* Same invalid BC copies rejected on blit encoder -> 0 commands emitted */
    KidoMTLCommandBuffer *cbBad = (KidoMTLCommandBuffer *)[q commandBuffer];
    KidoMTLBlitCommandEncoder *bBad = (KidoMTLBlitCommandEncoder *)[cbBad blitCommandEncoder];
    [bBad copyFromBuffer:stageBuf sourceOffset:0 sourceBytesPerRow:16 sourceBytesPerImage:0
              sourceSize:MTLSizeMake(4, 4, 1) toTexture:texCheck
        destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(2, 0, 0)];
    [bBad copyFromBuffer:stageBuf sourceOffset:0 sourceBytesPerRow:16 sourceBytesPerImage:0
              sourceSize:MTLSizeMake(13, 11, 1) toTexture:texCheck
        destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
    [bBad copyFromBuffer:stageBuf sourceOffset:0 sourceBytesPerRow:64 sourceBytesPerImage:0
              sourceSize:MTLSizeMake(13, 11, 1) toTexture:texCheck
        destinationSlice:0 destinationLevel:4 destinationOrigin:MTLOriginMake(0, 0, 0)];
    [bBad endEncoding];
    [cbBad commit];
    [cbBad waitUntilCompleted];
    assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) == 0);

    KMTL4_RELEASE(texCheck);
    KMTL4_RELEASE(cb4);
    KMTL4_RELEASE(q4);
    KMTL4_RELEASE(alloc4);
    KMTL4_RELEASE(stageBuf);
    KMTL4_RELEASE(q);
}

int
main(void)
{
    @autoreleasepool {
        setupMockSlots();
        KidoMetalTransportOps ops;
        memset(&ops, 0, sizeof(ops));
        ops.openControl = mockOpenControl;
        ops.openSlot = mockOpenSlot;
        ops.closeConnect = mockCloseConnect;
        ops.rpc = mockRPC;
        ops.mapBuffer = mockMapBuffer;
        ops.unmapBuffer = mockUnmapBuffer;
        ops.ctx = &gMock;

        KidoMetalResetRegistryForTesting();
        KidoMetalSetTransportOpsForTesting(&ops);

        NSArray *devs = MTLCopyAllDevices();
        assert([devs count] == 3);
        KidoMTLDevice *umaDev = (KidoMTLDevice *)[devs objectAtIndex:0];
        KidoMTLDevice *nonUmaNoBCDev = (KidoMTLDevice *)[devs objectAtIndex:1];
        KidoMTLDevice *computeOnlyDev = (KidoMTLDevice *)[devs objectAtIndex:2];

        testTimestampsAndCapabilities(umaDev, nonUmaNoBCDev, computeOnlyDev);
        testBarriersAndColorAttachmentMap(umaDev);
        testStorageModeManagedVsPrivate(umaDev, nonUmaNoBCDev);
        testBC1ToBC7GuestTextureABI(umaDev);

        KMTL4_RELEASE(devs);
        KidoMetalResetRegistryForTesting();
        KidoMetalSetTransportOpsForTesting(NULL);

        free(gMock.lastStream);
        free(gMock.dummyShm);
        pthread_mutex_destroy(&gMock.lock);
    }
    printf("KidoMetalCompatBCTest: ok\n");
    return 0;
}
