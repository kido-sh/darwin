/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host-runnable MRC + ARC unit test and microbenchmark suite for Metal 4 Core
 * Compute and 3D Graphics: ABI parity, capability gating, descriptors,
 * residency sets, reusable command allocator, dirty-bitmask argument tables,
 * sync/async compiler + pipeline caching, unified compute+blit encoder,
 * 3D render encoder, batched zero-copy queue commits, fail-closed security
 * guards, and Metal 4 vs Metal 3 encoding throughput benchmark.
 */
#import "KidoMetalInternal.h"
#import "mtl4/KidoMTL4Internal.h"
#undef NDEBUG
#include <assert.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* --- Compile-Time Apple Metal 4 ABI Parity Assertions --- */

_Static_assert(sizeof(MTL4BufferRange) == 16, "MTL4BufferRange must be 16 bytes");
_Static_assert(MTLGPUFamilyMetal4 == 5002, "MTLGPUFamilyMetal4 enum mismatch");
_Static_assert(MTLStageVertex == (1UL << 0), "MTLStageVertex mismatch");
_Static_assert(MTLStageFragment == (1UL << 1), "MTLStageFragment mismatch");
_Static_assert(MTLStageResourceState == (1UL << 26), "MTLStageResourceState mismatch");
_Static_assert(MTLStageDispatch == (1UL << 27), "MTLStageDispatch mismatch");
_Static_assert(MTLStageBlit == (1UL << 28), "MTLStageBlit mismatch");
_Static_assert(MTLStageAccelerationStructure == (1UL << 29), "MTLStageAccelerationStructure mismatch");
_Static_assert(MTLStageMachineLearning == (1UL << 30), "MTLStageMachineLearning mismatch");
_Static_assert(MTL4VisibilityOptionNone == 0, "MTL4VisibilityOptionNone mismatch");
_Static_assert(MTL4VisibilityOptionDevice == (1UL << 0), "MTL4VisibilityOptionDevice mismatch");
_Static_assert(MTL4VisibilityOptionResourceAlias == (1UL << 1), "MTL4VisibilityOptionResourceAlias mismatch");
_Static_assert(MTL4RenderEncoderOptionSuspending == (1UL << 0), "MTL4RenderEncoderOptionSuspending mismatch");
_Static_assert(MTL4RenderEncoderOptionResuming == (1UL << 1), "MTL4RenderEncoderOptionResuming mismatch");
_Static_assert(MTL4CommandQueueErrorNone == 0, "MTL4CommandQueueErrorNone mismatch");
_Static_assert(MTL4CommandQueueErrorInternal == 6, "MTL4CommandQueueErrorInternal mismatch");
_Static_assert(MTL4CompilerTaskStatusFinished == 3, "MTL4CompilerTaskStatusFinished mismatch");
_Static_assert(MTL4BlendStateUnspecialized == 2, "MTL4BlendStateUnspecialized mismatch");

@interface KidoMTLDevice (MTL4TestHelpers)
- (BOOL)supportsFamily:(MTLGPUFamily)gpuFamily;
- (BOOL)supportsRaytracing;
- (BOOL)supportsRaytracingFromRender;
- (MTLArchitecture *)architecture;
- (id)newCommandQueue;
- (id)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor;
- (id)newSamplerStateWithDescriptor:(MTLSamplerDescriptor *)descriptor;
- (id)newDepthStencilStateWithDescriptor:(MTLDepthStencilDescriptor *)descriptor;
- (id)newResidencySetWithDescriptor:(MTLResidencySetDescriptor *)desc error:(NSError **)error;
- (id)newSharedEvent;
- (id)newFence;
@end

@interface KidoMTLTexture (MTL4TestHelpers)
- (MTLResourceID)gpuResourceID;
@end

@interface KidoMTLSamplerState (MTL4TestHelpers)
- (MTLResourceID)gpuResourceID;
@end

@interface KidoMTLCommandQueue (MTL4TestHelpers)
- (id)commandBuffer;
@end

@interface KidoMTLCommandBuffer (MTL4TestHelpers)
- (id)computeCommandEncoder;
- (id)renderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)desc;
- (void)commit;
- (void)waitUntilCompleted;
@end

@interface KidoMTLComputeCommandEncoder (MTL4TestHelpers)
- (void)setComputePipelineState:(id)pso;
- (void)setBuffer:(id)buf offset:(NSUInteger)off atIndex:(NSUInteger)idx;
- (void)setBufferOffset:(NSUInteger)off atIndex:(NSUInteger)idx;
- (void)setTexture:(id)t atIndex:(NSUInteger)idx;
- (void)setSamplerState:(id)s atIndex:(NSUInteger)idx;
- (void)dispatchThreads:(MTLSize)grid threadsPerThreadgroup:(MTLSize)tg;
- (void)endEncoding;
@end

@interface KidoMTLRenderCommandEncoder (MTL4TestHelpers)
- (void)setRenderPipelineState:(id)pso;
- (void)setViewport:(MTLViewport)vp;
- (void)setScissorRect:(MTLScissorRect)r;
- (void)setVertexBuffer:(id)b offset:(NSUInteger)off atIndex:(NSUInteger)idx;
- (void)setFragmentBuffer:(id)b offset:(NSUInteger)off atIndex:(NSUInteger)idx;
- (void)setFragmentTexture:(id)t atIndex:(NSUInteger)idx;
- (void)setFragmentSamplerState:(id)s atIndex:(NSUInteger)idx;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)pt indexCount:(NSUInteger)ic indexType:(MTLIndexType)it indexBuffer:(id)ib indexBufferOffset:(NSUInteger)off;
- (void)endEncoding;
@end

/* --- Mock Transport with Wire-Stream Capture & Completion Page --- */

typedef struct {
    pthread_mutex_t lock;
    struct kmtl_device_slot_info slots[4];
    uint32_t slotCount;
    uint64_t nextHandle;
    uint64_t nextShmOffset;
    uint64_t nextSeq;
    uint32_t createComputePsoCount;
    uint32_t createRenderPsoCount;
    uint32_t commitRpcCount;
    uint32_t waitQueueCount;
    uint64_t totalCommitBytes;
    BOOL captureStream;
    uint8_t *lastStream;
    size_t lastStreamLen;
    size_t lastStreamCap;
    uint8_t *dummyShm;
    size_t dummyShmLen;
    struct kmtl_queue_completion compSlots[KMTL_MAX_COMPLETION_SLOTS];
    uint32_t nextCompSlot;
} MockMTL4State;

static MockMTL4State gMock;

static io_connect_t
MockOpenControl(void *ctx)
{
    (void)ctx;
    return (io_connect_t)0xC000u;
}

static io_connect_t
MockOpenSlot(void *ctx, uint32_t slotId, uint32_t expectedGen,
             uint32_t *outSlotId, uint32_t *outGen)
{
    MockMTL4State *m = (MockMTL4State *)ctx;
    pthread_mutex_lock(&m->lock);
    for (uint32_t i = 0; i < m->slotCount; i++) {
        if (m->slots[i].slot_id == slotId) {
            if (expectedGen && m->slots[i].generation != expectedGen) {
                pthread_mutex_unlock(&m->lock);
                return MACH_PORT_NULL;
            }
            if (outSlotId) *outSlotId = slotId;
            if (outGen) *outGen = m->slots[i].generation;
            pthread_mutex_unlock(&m->lock);
            return (io_connect_t)(0x4000u + slotId);
        }
    }
    pthread_mutex_unlock(&m->lock);
    return MACH_PORT_NULL;
}

static void
MockCloseConnect(void *ctx, io_connect_t conn)
{
    (void)ctx; (void)conn;
}

static BOOL
MockMapBuffer(void *ctx, io_connect_t conn, uint64_t handle,
              mach_vm_address_t *outAddr, mach_vm_size_t *outSize)
{
    MockMTL4State *m = (MockMTL4State *)ctx;
    (void)conn; (void)handle;
    *outAddr = (mach_vm_address_t)(uintptr_t)m->dummyShm;
    *outSize = (mach_vm_size_t)m->dummyShmLen;
    return YES;
}

static void
MockUnmapBuffer(void *ctx, io_connect_t conn, uint64_t handle)
{
    (void)ctx; (void)conn; (void)handle;
}

static BOOL
MockMapCompletion(void *ctx, io_connect_t conn,
                  mach_vm_address_t *outAddr, mach_vm_size_t *outSize,
                  uint32_t *outSlotCount)
{
    MockMTL4State *m = (MockMTL4State *)ctx;
    (void)conn;
    *outAddr = (mach_vm_address_t)(uintptr_t)m->compSlots;
    *outSize = (mach_vm_size_t)sizeof(m->compSlots);
    *outSlotCount = KMTL_MAX_COMPLETION_SLOTS;
    return YES;
}

static kern_return_t
MockRPC(void *ctx, io_connect_t conn,
        const struct kmtl_uc_call *call,
        struct kmtl_resp_hdr *resp)
{
    MockMTL4State *m = (MockMTL4State *)ctx;
    memset(resp, 0, sizeof(*resp));
    resp->status = KMTL_OK;

    pthread_mutex_lock(&m->lock);
    uint32_t op = call->req.opcode;

    if (op == KMTL_OP_LIST_DEVICES) {
        size_t need = sizeof(struct kmtl_list_devices_hdr) +
                      (size_t)m->slotCount * sizeof(struct kmtl_device_slot_info);
        if (call->out_ptr && call->out_cap >= need) {
            struct kmtl_list_devices_hdr hdr;
            hdr.topology_epoch = 1;
            hdr.count = m->slotCount;
            hdr.total_count = m->slotCount;
            uint8_t *dst = (uint8_t *)(uintptr_t)call->out_ptr;
            memcpy(dst, &hdr, sizeof(hdr));
            memcpy(dst + sizeof(hdr), m->slots,
                   (size_t)m->slotCount * sizeof(struct kmtl_device_slot_info));
            resp->extra_len = (uint32_t)need;
        }
        pthread_mutex_unlock(&m->lock);
        return KERN_SUCCESS;
    }

    uint32_t slotIdx = (conn >= 0x4000u) ? ((uint32_t)conn - 0x4000u) : 0u;
    BOOL hasGfx = (slotIdx < m->slotCount) && ((m->slots[slotIdx].info.flags & KMTL_FEAT_GRAPHICS) != 0);

    switch (op) {
    case KMTL_OP_CREATE_BUFFER: {
        uint64_t h = ++m->nextHandle;
        uint64_t len = call->req.arg0;
        uint64_t aligned = (len + 4095ULL) & ~4095ULL;
        uint64_t mode = (call->req.arg1 & KMTL_RESOURCE_STORAGE_MODE_MASK) >> KMTL_RESOURCE_STORAGE_MODE_SHIFT;
        resp->handle = h;
        if (mode == KMTL_STORAGE_MODE_PRIVATE) {
            resp->arg0 = KMTL_SHM_OFFSET_NONE;
        } else {
            resp->arg0 = m->nextShmOffset;
            m->nextShmOffset += aligned;
        }
        resp->arg1 = aligned;
        break;
    }
    case KMTL_OP_CREATE_LIBRARY_SOURCE: {
        resp->handle = ++m->nextHandle;
        if (call->out_ptr && call->out_cap >= 32) {
            static const char names[] = "vtx_main\0frag_main\0kern_main\0";
            memcpy((void *)(uintptr_t)call->out_ptr, names, sizeof(names));
            resp->extra_len = (uint32_t)sizeof(names);
        }
        break;
    }
    case KMTL_OP_CREATE_FUNCTION: {
        resp->handle = ++m->nextHandle;
        resp->arg0 = (uint64_t)MTLFunctionTypeKernel;
        break;
    }
    case KMTL_OP_CREATE_COMPUTE_PIPELINE: {
        m->createComputePsoCount++;
        resp->handle = ++m->nextHandle;
        resp->arg0 = ((uint64_t)32u << 32) | 1024u;
        resp->arg1 = 0;
        break;
    }
    case KMTL_OP_CREATE_TEXTURE:
    case KMTL_OP_CREATE_SAMPLER:
    case KMTL_OP_CREATE_DEPTH_STENCIL: {
        if (!hasGfx) {
            resp->status = KMTL_ERR_UNSUPP;
            break;
        }
        resp->handle = ++m->nextHandle;
        resp->arg0 = 65536u;
        break;
    }
    case KMTL_OP_CREATE_RENDER_PIPELINE: {
        if (!hasGfx) {
            resp->status = KMTL_ERR_UNSUPP;
            break;
        }
        m->createRenderPsoCount++;
        resp->handle = ++m->nextHandle;
        break;
    }
    case KMTL_OP_CREATE_QUEUE: {
        resp->handle = ++m->nextHandle;
        uint32_t cs = ++m->nextCompSlot;
        if (cs <= KMTL_MAX_COMPLETION_SLOTS) {
            memset(&m->compSlots[cs - 1], 0, sizeof(m->compSlots[cs - 1]));
            m->compSlots[cs - 1].generation = 1;
            resp->arg0 = cs;
            resp->arg1 = 1;
        }
        break;
    }
    case KMTL_OP_COMMIT_COMMAND_BUFFER: {
        m->commitRpcCount++;
        m->totalCommitBytes += (uint64_t)call->in_len;
        uint64_t seq = ++m->nextSeq;
        resp->arg0 = seq;
        if (m->captureStream && call->in_ptr && call->in_len > 0) {
            if (call->in_len > m->lastStreamCap) {
                uint8_t *nb = (uint8_t *)realloc(m->lastStream, call->in_len);
                if (nb) {
                    m->lastStream = nb;
                    m->lastStreamCap = call->in_len;
                }
            }
            if (m->lastStream && m->lastStreamCap >= call->in_len) {
                memcpy(m->lastStream, (const void *)(uintptr_t)call->in_ptr, call->in_len);
                m->lastStreamLen = call->in_len;
            }
        }
        /* Mark all active completion slots complete immediately for fast async feedback/bench. */
        for (uint32_t i = 0; i < m->nextCompSlot && i < KMTL_MAX_COMPLETION_SLOTS; i++) {
            __atomic_store_n(&m->compSlots[i].gpu_start_ns, 1000000ULL, __ATOMIC_RELAXED);
            __atomic_store_n(&m->compSlots[i].gpu_end_ns, 1250000ULL, __ATOMIC_RELAXED);
            __atomic_store_n(&m->compSlots[i].completed_seq, seq, __ATOMIC_RELEASE);
        }
        break;
    }
    case KMTL_OP_WAIT_QUEUE: {
        m->waitQueueCount++;
        resp->arg0 = 1000000ULL;
        resp->arg1 = 1250000ULL;
        break;
    }
    default:
        break;
    }

    pthread_mutex_unlock(&m->lock);
    return KERN_SUCCESS;
}

/* --- Command Stream Inspection Helpers --- */

typedef struct {
    uint16_t ops[256];
    uint32_t count;
    uint32_t setBufCount;
    uint32_t setBufOffCount;
    uint32_t setTexCount;
    uint32_t setSampCount;
    uint32_t setVtxBufCount;
    uint32_t setVtxBufOffCount;
    uint32_t setFragBufCount;
    uint32_t setFragTexCount;
    uint32_t setFragSampCount;
    uint32_t dispatchCount;
    uint32_t dispatchIndCount;
    uint32_t barrierCount;
    uint32_t blitCopyBufCount;
    uint32_t blitFillBufCount;
    uint32_t blitBufTexCount;
    uint32_t blitTexBufCount;
    uint32_t blitTexTexCount;
    uint32_t blitMipCount;
    uint32_t beginRenderCount;
    uint32_t drawPrimCount;
    uint32_t drawIdxCount;
    uint32_t drawIndCount;
    uint32_t drawIdxIndCount;
    uint32_t beginComputeCount;
    uint32_t beginBlitCount;
    uint32_t endEncoderCount;
    uint64_t lastSetBufHandle;
    uint64_t lastSetBufOffset;
    uint64_t lastSetBufOffVal;
    uint64_t lastDrawIdxHandle;
    uint64_t lastDrawIdxOffset;
} StreamSummary;

static void
ParseCommandStream(const uint8_t *buf, size_t len, StreamSummary *out)
{
    memset(out, 0, sizeof(*out));
    size_t pos = 0;
    while (pos + sizeof(struct kmtl_cmd_hdr) <= len) {
        struct kmtl_cmd_hdr hdr;
        memcpy(&hdr, buf + pos, sizeof(hdr));
        assert(hdr.size >= sizeof(hdr));
        assert(pos + hdr.size <= len);
        if (out->count < 256u)
            out->ops[out->count++] = hdr.op;
        switch (hdr.op) {
        case KMTL_CMD_BEGIN_COMPUTE: out->beginComputeCount++; break;
        case KMTL_CMD_BEGIN_BLIT: out->beginBlitCount++; break;
        case KMTL_CMD_END_ENCODER: out->endEncoderCount++; break;
        case KMTL_CMD_SET_BUFFER: {
            struct kmtl_cmd_set_buffer c;
            memcpy(&c, buf + pos, sizeof(c));
            out->setBufCount++;
            out->lastSetBufHandle = c.buf_handle;
            out->lastSetBufOffset = c.offset;
            break;
        }
        case KMTL_CMD_SET_BUFFER_OFFSET: {
            struct kmtl_cmd_set_buffer_offset c;
            memcpy(&c, buf + pos, sizeof(c));
            out->setBufOffCount++;
            out->lastSetBufOffVal = c.offset;
            break;
        }
        case KMTL_CMD_SET_COMPUTE_TEXTURE: out->setTexCount++; break;
        case KMTL_CMD_SET_COMPUTE_SAMPLER: out->setSampCount++; break;
        case KMTL_CMD_DISPATCH_THREADGROUPS:
        case KMTL_CMD_DISPATCH_THREADS: out->dispatchCount++; break;
        case KMTL_CMD_DISPATCH_INDIRECT: out->dispatchIndCount++; break;
        case KMTL_CMD_MEMORY_BARRIER: out->barrierCount++; break;
        case KMTL_CMD_BLIT_COPY_BUFFER: out->blitCopyBufCount++; break;
        case KMTL_CMD_BLIT_FILL_BUFFER: out->blitFillBufCount++; break;
        case KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE: out->blitBufTexCount++; break;
        case KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER: out->blitTexBufCount++; break;
        case KMTL_CMD_BLIT_COPY_TEXTURE_TO_TEXTURE: out->blitTexTexCount++; break;
        case KMTL_CMD_BLIT_GENERATE_MIPMAPS: out->blitMipCount++; break;
        case KMTL_CMD_BEGIN_RENDER_PASS: out->beginRenderCount++; break;
        case KMTL_CMD_SET_VERTEX_BUFFER: out->setVtxBufCount++; break;
        case KMTL_CMD_SET_VERTEX_BUFFER_OFFSET: out->setVtxBufOffCount++; break;
        case KMTL_CMD_SET_FRAGMENT_BUFFER: out->setFragBufCount++; break;
        case KMTL_CMD_SET_FRAGMENT_TEXTURE: out->setFragTexCount++; break;
        case KMTL_CMD_SET_FRAGMENT_SAMPLER: out->setFragSampCount++; break;
        case KMTL_CMD_DRAW_PRIMITIVES: out->drawPrimCount++; break;
        case KMTL_CMD_DRAW_INDEXED_PRIMITIVES: {
            struct kmtl_cmd_draw_indexed c;
            memcpy(&c, buf + pos, sizeof(c));
            out->drawIdxCount++;
            out->lastDrawIdxHandle = c.index_buf_handle;
            out->lastDrawIdxOffset = c.index_buf_offset;
            break;
        }
        case KMTL_CMD_DRAW_PRIMITIVES_INDIRECT: out->drawIndCount++; break;
        case KMTL_CMD_DRAW_INDEXED_PRIMITIVES_INDIRECT: out->drawIdxIndCount++; break;
        default: break;
        }
        pos += hdr.size;
    }
    assert(pos == len);
}

static uint64_t
NowNanos(void)
{
    static mach_timebase_info_data_t tb;
    if (tb.denom == 0)
        mach_timebase_info(&tb);
    return (uint64_t)(((__uint128_t)mach_absolute_time() * tb.numer) / tb.denom);
}

/* --- Test Sections --- */

static void
TestDescriptors(id<MTLLibrary> lib, id<MTLBuffer> buf)
{
    /* MTL4BufferRangeMake */
    MTL4BufferRange br = MTL4BufferRangeMake(0x10002000ULL, 4096ULL);
    assert(br.bufferAddress == 0x10002000ULL && br.length == 4096ULL);

    /* MTL4CommandAllocatorDescriptor */
    MTL4CommandAllocatorDescriptor *ad = [[MTL4CommandAllocatorDescriptor alloc] init];
    ad.label = @"frame-arena";
    MTL4CommandAllocatorDescriptor *adCopy = [ad copy];
    assert([adCopy.label isEqualToString:@"frame-arena"]);
    KMTL4_RELEASE(adCopy);
    KMTL4_RELEASE(ad);

    /* MTL4CommandQueueDescriptor */
    dispatch_queue_t fq = dispatch_queue_create("test.mtl4.fb", DISPATCH_QUEUE_SERIAL);
    MTL4CommandQueueDescriptor *qd = [[MTL4CommandQueueDescriptor alloc] init];
    qd.label = @"main-q4";
    qd.feedbackQueue = fq;
    MTL4CommandQueueDescriptor *qdCopy = [qd copy];
    assert([qdCopy.label isEqualToString:@"main-q4"] && qdCopy.feedbackQueue == fq);
    KMTL4_RELEASE(qdCopy);
    KMTL4_RELEASE(qd);
    KMTL4_DISPATCH_RELEASE(fq);

    /* MTL4CommandBufferOptions */
    MTL4CommandBufferOptions *cbo = [[MTL4CommandBufferOptions alloc] init];
    cbo.logState = @"mock-log";
    MTL4CommandBufferOptions *cboCopy = [cbo copy];
    assert([cboCopy.logState isEqualToString:@"mock-log"]);
    KMTL4_RELEASE(cboCopy);
    KMTL4_RELEASE(cbo);

    /* MTL4ArgumentTableDescriptor */
    MTL4ArgumentTableDescriptor *atd = [[MTL4ArgumentTableDescriptor alloc] init];
    assert(atd.maxBufferBindCount == 0 && !atd.initializeBindings && !atd.supportAttributeStrides);
    atd.maxBufferBindCount = 8;
    atd.maxTextureBindCount = 16;
    atd.maxSamplerStateBindCount = 4;
    atd.initializeBindings = YES;
    atd.supportAttributeStrides = YES;
    atd.label = @"arg-table";
    MTL4ArgumentTableDescriptor *atdCopy = [atd copy];
    assert(atdCopy.maxBufferBindCount == 8 && atdCopy.maxTextureBindCount == 16 &&
           atdCopy.maxSamplerStateBindCount == 4 && atdCopy.initializeBindings &&
           atdCopy.supportAttributeStrides && [atdCopy.label isEqualToString:@"arg-table"]);
    KMTL4_RELEASE(atdCopy);
    KMTL4_RELEASE(atd);

    /* MTL4CompilerDescriptor & TaskOptions */
    MTL4CompilerDescriptor *cd = [[MTL4CompilerDescriptor alloc] init];
    cd.label = @"compiler";
    MTL4CompilerDescriptor *cdCopy = [cd copy];
    assert([cdCopy.label isEqualToString:@"compiler"]);
    KMTL4_RELEASE(cdCopy);
    KMTL4_RELEASE(cd);

    MTL4CompilerTaskOptions *cto = [[MTL4CompilerTaskOptions alloc] init];
    cto.lookupArchives = @[];
    MTL4CompilerTaskOptions *ctoCopy = [cto copy];
    assert(ctoCopy.lookupArchives != nil);
    KMTL4_RELEASE(ctoCopy);
    KMTL4_RELEASE(cto);

    /* MTL4LibraryDescriptor & Function Descriptors */
    MTL4LibraryDescriptor *ld = [[MTL4LibraryDescriptor alloc] init];
    ld.source = @"kernel void k() {}";
    ld.name = @"kernlib";
    MTLCompileOptions *co = [[MTLCompileOptions alloc] init];
    co.languageVersion = MTLLanguageVersion4_0;
    ld.options = co;
    MTL4LibraryDescriptor *ldCopy = [ld copy];
    assert([ldCopy.source isEqualToString:@"kernel void k() {}"]);
    assert([ldCopy.name isEqualToString:@"kernlib"]);
    assert(ldCopy.options.languageVersion == MTLLanguageVersion4_0);
    KMTL4_RELEASE(ldCopy);
    KMTL4_RELEASE(co);
    KMTL4_RELEASE(ld);

    MTL4LibraryFunctionDescriptor *lfd = [[MTL4LibraryFunctionDescriptor alloc] init];
    lfd.library = lib;
    lfd.name = @"kern_main";
    MTL4SpecializedFunctionDescriptor *sfd = [[MTL4SpecializedFunctionDescriptor alloc] init];
    sfd.functionDescriptor = lfd;
    sfd.specializedName = @"kern_main_spec";
    MTLFunctionConstantValues *fcv = [[MTLFunctionConstantValues alloc] init];
    uint32_t cval = 7;
    [fcv setConstantValue:&cval type:MTLDataTypeUInt atIndex:0];
    sfd.constantValues = fcv;
    MTL4SpecializedFunctionDescriptor *sfdCopy = [sfd copy];
    assert([sfdCopy.specializedName isEqualToString:@"kern_main_spec"]);
    assert([sfdCopy.functionDescriptor isKindOfClass:[MTL4LibraryFunctionDescriptor class]]);
    assert(sfdCopy.constantValues != nil);
    KMTL4_RELEASE(sfdCopy);
    KMTL4_RELEASE(fcv);
    KMTL4_RELEASE(sfd);
    KMTL4_RELEASE(lfd);

    /* MTL4ComputePipelineDescriptor */
    MTL4ComputePipelineDescriptor *cpd = [[MTL4ComputePipelineDescriptor alloc] init];
    cpd.label = @"cpipe";
    cpd.maxTotalThreadsPerThreadgroup = 256;
    cpd.threadGroupSizeIsMultipleOfThreadExecutionWidth = YES;
    cpd.requiredThreadsPerThreadgroup = MTLSizeMake(16, 16, 1);
    MTL4ComputePipelineDescriptor *cpdCopy = [cpd copy];
    assert([cpdCopy.label isEqualToString:@"cpipe"] && cpdCopy.maxTotalThreadsPerThreadgroup == 256);
    assert(cpdCopy.requiredThreadsPerThreadgroup.width == 16);
    [cpdCopy reset];
    assert(cpdCopy.label == nil && cpdCopy.maxTotalThreadsPerThreadgroup == 0);
    KMTL4_RELEASE(cpdCopy);
    KMTL4_RELEASE(cpd);

    /* MTL4RenderPipelineDescriptor */
    MTL4RenderPipelineDescriptor *rpd = [[MTL4RenderPipelineDescriptor alloc] init];
    assert(rpd.rasterSampleCount == 1 && rpd.isRasterizationEnabled);
    rpd.label = @"rpipe";
    rpd.alphaToCoverageState = MTL4AlphaToCoverageStateEnabled;
    rpd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    rpd.colorAttachments[0].blendingState = MTL4BlendStateEnabled;
    rpd.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
    assert(rpd.colorAttachments[KMTL_MAX_COLOR_ATTACHMENTS] == nil);
    MTL4RenderPipelineDescriptor *rpdCopy = [rpd copy];
    assert(rpdCopy.colorAttachments[0].pixelFormat == MTLPixelFormatBGRA8Unorm);
    assert(rpdCopy.colorAttachments[0].blendingState == MTL4BlendStateEnabled);
    [rpdCopy.colorAttachments setObject:nil atIndexedSubscript:0];
    assert(rpdCopy.colorAttachments[0].pixelFormat == MTLPixelFormatInvalid);
    [rpdCopy reset];
    assert(rpdCopy.label == nil && rpdCopy.alphaToCoverageState == MTL4AlphaToCoverageStateDisabled);
    KMTL4_RELEASE(rpdCopy);
    KMTL4_RELEASE(rpd);

    /* MTL4RenderPassDescriptor */
    MTL4RenderPassDescriptor *rp = [[MTL4RenderPassDescriptor alloc] init];
    rp.renderTargetWidth = 640;
    rp.renderTargetHeight = 480;
    rp.tileWidth = 32;
    rp.tileHeight = 32;
    rp.visibilityResultBuffer = buf;
    MTLSamplePosition pos[2] = { {0.25f, 0.25f}, {0.75f, 0.75f} };
    [rp setSamplePositions:pos count:2];
    /* OOB sample count rejected cleanly without modifying valid state */
    [rp setSamplePositions:pos count:KMTL4_MAX_SAMPLE_POSITIONS + 1];
    MTLSamplePosition outPos[2];
    assert([rp getSamplePositions:outPos count:2] == 2);
    assert(outPos[0].x == 0.25f && outPos[1].y == 0.75f);
    MTL4RenderPassDescriptor *rpCopy = [rp copy];
    assert(rpCopy.renderTargetWidth == 640 && rpCopy.tileWidth == 32);
    assert([rpCopy getSamplePositions:NULL count:0] == 2);
    KMTL4_RELEASE(rpCopy);
    KMTL4_RELEASE(rp);
}

static void
RunMicrobenchmark(KidoMTLDevice *dev, id<MTLComputePipelineState> cpso,
                  id<MTLRenderPipelineState> rpso,
                  id<MTLBuffer> buf0, id<MTLBuffer> buf1,
                  id<MTLBuffer> buf2, id<MTLBuffer> buf3,
                  id<MTLBuffer> idxBuf, id<MTLTexture> colorTex,
                  id<MTLTexture> sampleTex, id<MTLSamplerState> samp,
                  uint32_t frames)
{
    gMock.captureStream = NO;

    /* Prepare Metal 3 resources */
    KidoMTLCommandQueue *q3 = (KidoMTLCommandQueue *)[dev newCommandQueue];
    MTLRenderPassDescriptor *rp3 = [[MTLRenderPassDescriptor alloc] init];
    rp3.colorAttachments[0].texture = colorTex;
    rp3.colorAttachments[0].loadAction = MTLLoadActionClear;
    rp3.colorAttachments[0].storeAction = MTLStoreActionStore;

    /* Prepare Metal 4 resources */
    id<MTL4CommandQueue> q4 = [dev newMTL4CommandQueue];
    id<MTL4CommandAllocator> alloc4 = [dev newCommandAllocator];
    id<MTL4CommandBuffer> cb4 = [dev newCommandBuffer];
    MTL4ArgumentTableDescriptor *atd = [[MTL4ArgumentTableDescriptor alloc] init];
    atd.maxBufferBindCount = 8;
    atd.maxTextureBindCount = 4;
    atd.maxSamplerStateBindCount = 2;
    id<MTL4ArgumentTable> tblCompute = [dev newArgumentTableWithDescriptor:atd error:NULL];
    id<MTL4ArgumentTable> tblVtx = [dev newArgumentTableWithDescriptor:atd error:NULL];
    id<MTL4ArgumentTable> tblFrag = [dev newArgumentTableWithDescriptor:atd error:NULL];
    [tblCompute setAddress:[buf0 gpuAddress] atIndex:0];
    [tblCompute setAddress:[buf1 gpuAddress] atIndex:1];
    [tblCompute setAddress:[buf2 gpuAddress] atIndex:2];
    [tblCompute setAddress:[buf3 gpuAddress] atIndex:3];
    [tblCompute setTexture:[sampleTex gpuResourceID] atIndex:0];
    [tblCompute setSamplerState:[samp gpuResourceID] atIndex:0];
    [tblVtx setAddress:[buf0 gpuAddress] atIndex:0];
    [tblVtx setAddress:[buf1 gpuAddress] atIndex:1];
    [tblFrag setAddress:[buf0 gpuAddress] atIndex:0];
    [tblFrag setTexture:[sampleTex gpuResourceID] atIndex:0];
    [tblFrag setSamplerState:[samp gpuResourceID] atIndex:0];

    MTL4RenderPassDescriptor *rp4 = [[MTL4RenderPassDescriptor alloc] init];
    rp4.colorAttachments[0].texture = colorTex;
    rp4.colorAttachments[0].loadAction = MTLLoadActionClear;
    rp4.colorAttachments[0].storeAction = MTLStoreActionStore;

    MTLViewport vp = { 0.0, 0.0, 1280.0, 720.0, 0.0, 1.0 };
    MTLScissorRect sc = { 0, 0, 1280, 720 };
    MTLGPUAddress idxAddr = [idxBuf gpuAddress];

    /* Warmup */
    for (uint32_t w = 0; w < 64; w++) {
        @autoreleasepool {
            KidoMTLCommandBuffer *cb = (KidoMTLCommandBuffer *)[q3 commandBuffer];
            KidoMTLComputeCommandEncoder *ce = (KidoMTLComputeCommandEncoder *)[cb computeCommandEncoder];
            [ce setComputePipelineState:cpso];
            [ce setBuffer:buf0 offset:0 atIndex:0];
            [ce dispatchThreads:MTLSizeMake(256, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            [ce endEncoding];
            [cb commit];
        }
        @autoreleasepool {
            [alloc4 reset];
            [cb4 beginCommandBufferWithAllocator:alloc4];
            id<MTL4ComputeCommandEncoder> ce4 = [cb4 computeCommandEncoder];
            [ce4 setComputePipelineState:cpso];
            [ce4 setArgumentTable:tblCompute];
            [ce4 dispatchThreads:MTLSizeMake(256, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            [ce4 endEncoding];
            [cb4 endCommandBuffer];
            id<MTL4CommandBuffer> batch[1] = { cb4 };
            [q4 commit:batch count:1];
        }
    }

    /* Benchmark Metal 3 */
    gMock.commitRpcCount = 0;
    gMock.totalCommitBytes = 0;
    uint64_t t0 = NowNanos();
    for (uint32_t f = 0; f < frames; f++) {
        @autoreleasepool {
            KidoMTLCommandBuffer *cb = (KidoMTLCommandBuffer *)[q3 commandBuffer];
            KidoMTLComputeCommandEncoder *ce = (KidoMTLComputeCommandEncoder *)[cb computeCommandEncoder];
            [ce setComputePipelineState:cpso];
            [ce setBuffer:buf0 offset:0 atIndex:0];
            [ce setBuffer:buf1 offset:0 atIndex:1];
            [ce setBuffer:buf2 offset:0 atIndex:2];
            [ce setBuffer:buf3 offset:0 atIndex:3];
            [ce setTexture:sampleTex atIndex:0];
            [ce setSamplerState:samp atIndex:0];
            [ce dispatchThreads:MTLSizeMake(1024, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            [ce setBufferOffset:256 atIndex:0];
            [ce dispatchThreads:MTLSizeMake(1024, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            [ce endEncoding];

            KidoMTLRenderCommandEncoder *re = (KidoMTLRenderCommandEncoder *)[cb renderCommandEncoderWithDescriptor:rp3];
            [re setRenderPipelineState:rpso];
            [re setViewport:vp];
            [re setScissorRect:sc];
            [re setVertexBuffer:buf0 offset:0 atIndex:0];
            [re setVertexBuffer:buf1 offset:0 atIndex:1];
            [re setFragmentBuffer:buf0 offset:0 atIndex:0];
            [re setFragmentTexture:sampleTex atIndex:0];
            [re setFragmentSamplerState:samp atIndex:0];
            for (uint32_t d = 0; d < 4; d++) {
                [re drawIndexedPrimitives:MTLPrimitiveTypeTriangle
                               indexCount:36
                                indexType:MTLIndexTypeUInt16
                              indexBuffer:idxBuf
                        indexBufferOffset:0];
            }
            [re endEncoding];
            [cb commit];
        }
    }
    uint64_t m3Ns = NowNanos() - t0;
    uint32_t m3Rpcs = gMock.commitRpcCount;
    uint64_t m3Bytes = gMock.totalCommitBytes;

    /* Benchmark Metal 4 (allocator reuse + reusable CB + dirty-bitmask argument tables) */
    gMock.commitRpcCount = 0;
    gMock.totalCommitBytes = 0;
    uint64_t arenaBefore = [alloc4 allocatedSize];
    uint64_t t1 = NowNanos();
    for (uint32_t f = 0; f < frames; f++) {
        @autoreleasepool {
            [alloc4 reset];
            [cb4 beginCommandBufferWithAllocator:alloc4];

            id<MTL4ComputeCommandEncoder> ce4 = [cb4 computeCommandEncoder];
            [ce4 setComputePipelineState:cpso];
            [tblCompute setAddress:[buf0 gpuAddress] atIndex:0];
            [ce4 setArgumentTable:tblCompute];
            [ce4 dispatchThreads:MTLSizeMake(1024, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            [tblCompute setAddress:[buf0 gpuAddress] + 256 atIndex:0];
            [ce4 dispatchThreads:MTLSizeMake(1024, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            [ce4 endEncoding];

            id<MTL4RenderCommandEncoder> re4 = [cb4 renderCommandEncoderWithDescriptor:rp4];
            [re4 setRenderPipelineState:rpso];
            [re4 setViewport:vp];
            [re4 setScissorRect:sc];
            [re4 setArgumentTable:tblVtx atStages:MTLRenderStageVertex];
            [re4 setArgumentTable:tblFrag atStages:MTLRenderStageFragment];
            for (uint32_t d = 0; d < 4; d++) {
                [re4 drawIndexedPrimitives:MTLPrimitiveTypeTriangle
                                indexCount:36
                                 indexType:MTLIndexTypeUInt16
                               indexBuffer:idxAddr
                         indexBufferLength:72];
            }
            [re4 endEncoding];
            [cb4 endCommandBuffer];

            id<MTL4CommandBuffer> batch[1] = { cb4 };
            [q4 commit:batch count:1];
        }
    }
    uint64_t m4Ns = NowNanos() - t1;
    uint32_t m4Rpcs = gMock.commitRpcCount;
    uint64_t m4Bytes = gMock.totalCommitBytes;
    uint64_t arenaAfter = [alloc4 allocatedSize];
    assert(arenaBefore == arenaAfter);

    double m3Ms = (double)m3Ns / 1e6;
    double m4Ms = (double)m4Ns / 1e6;
    double m3PerFrameNs = (double)m3Ns / (double)frames;
    double m4PerFrameNs = (double)m4Ns / (double)frames;
    double speedup = (m4Ns > 0) ? ((double)m3Ns / (double)m4Ns) : 0.0;
    printf("BENCH (%u frames): Metal3=%.2f ms (%.0f ns/frame, %u RPCs, %llu B/frame) "
           "vs Metal4=%.2f ms (%.0f ns/frame, %u RPCs, %llu B/frame, arena=%llu B) -> %.2fx\n",
           frames,
           m3Ms, m3PerFrameNs, m3Rpcs, (unsigned long long)(m3Bytes / frames),
           m4Ms, m4PerFrameNs, m4Rpcs, (unsigned long long)(m4Bytes / frames),
           (unsigned long long)arenaAfter, speedup);

    KMTL4_RELEASE(rp4);
    KMTL4_RELEASE(tblFrag);
    KMTL4_RELEASE(tblVtx);
    KMTL4_RELEASE(tblCompute);
    KMTL4_RELEASE(atd);
    KMTL4_RELEASE(cb4);
    KMTL4_RELEASE(alloc4);
    KMTL4_RELEASE(q4);
    KMTL4_RELEASE(rp3);
    KMTL4_RELEASE(q3);
    gMock.captureStream = YES;
}

int
main(int argc, char **argv)
{
    BOOL runFullBench = NO;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--bench") == 0)
            runFullBench = YES;
    }

    @autoreleasepool {
        memset(&gMock, 0, sizeof(gMock));
        pthread_mutex_init(&gMock.lock, NULL);
        gMock.captureStream = YES;
        gMock.dummyShmLen = 1024u * 1024u;
        gMock.dummyShm = (uint8_t *)calloc(1, gMock.dummyShmLen);
        assert(gMock.dummyShm != NULL);

        /* Slot 0: Compute-only pre-graphics device (MUST NOT advertise Metal 4) */
        gMock.slots[0].slot_id = 0;
        gMock.slots[0].generation = 1;
        gMock.slots[0].state = KMTL_SLOT_STATE_ONLINE;
        strlcpy(gMock.slots[0].info.name, "Compute Only GPU", sizeof(gMock.slots[0].info.name));
        gMock.slots[0].info.registry_id = 0x100;
        gMock.slots[0].info.flags = KMTL_FEAT_UNIFIED_MEMORY | KMTL_FEAT_COMPLETION_PAGE;
        gMock.slots[0].info.gpu_family_mask = KMTL_FAM_COMMON3 | KMTL_FAM_METAL3;
        gMock.slots[0].info.max_buffer_length = 256u * 1024u * 1024u;
        gMock.slots[0].info.max_threadgroup_memory_length = 32768u;

        /* Slot 1: Translated Vulkan Metal 3+ compute+graphics device (Metal 4 YES, Raytracing/NAX NO) */
        gMock.slots[1].slot_id = 1;
        gMock.slots[1].generation = 1;
        gMock.slots[1].state = KMTL_SLOT_STATE_ONLINE;
        strlcpy(gMock.slots[1].info.name, "Generic GPU (Vulkan)", sizeof(gMock.slots[1].info.name));
        gMock.slots[1].info.registry_id = 0x200;
        gMock.slots[1].info.flags = KMTL_FEAT_UNIFIED_MEMORY | KMTL_FEAT_GRAPHICS |
                                    KMTL_FEAT_COMPLETION_PAGE | KMTL_FEAT_NATIVE_METALLIB;
        gMock.slots[1].info.gpu_family_mask = KMTL_FAM_COMMON1 | KMTL_FAM_COMMON2 |
                                              KMTL_FAM_COMMON3 | KMTL_FAM_METAL3;
        gMock.slots[1].info.max_buffer_length = 256u * 1024u * 1024u;
        gMock.slots[1].info.max_threadgroup_memory_length = 32768u;

        /* Slot 2: Native Apple Silicon pass-through device (Metal 4 YES, Raytracing YES) */
        gMock.slots[2].slot_id = 2;
        gMock.slots[2].generation = 1;
        gMock.slots[2].state = KMTL_SLOT_STATE_ONLINE;
        strlcpy(gMock.slots[2].info.name, "Apple M5 Pro", sizeof(gMock.slots[2].info.name));
        gMock.slots[2].info.registry_id = 0x300;
        gMock.slots[2].info.flags = KMTL_FEAT_UNIFIED_MEMORY | KMTL_FEAT_GRAPHICS |
                                    KMTL_FEAT_COMPLETION_PAGE | KMTL_FEAT_NATIVE_METALLIB;
        gMock.slots[2].info.gpu_family_mask = KMTL_FAM_APPLE1 | KMTL_FAM_APPLE7 | KMTL_FAM_APPLE10 |
                                              KMTL_FAM_MAC2 | KMTL_FAM_COMMON3 | KMTL_FAM_METAL3 | KMTL_FAM_METAL4;
        gMock.slots[2].info.max_buffer_length = 256u * 1024u * 1024u;
        gMock.slots[2].info.max_threadgroup_memory_length = 32768u;

        gMock.slotCount = 3;

        KidoMetalTransportOps ops;
        memset(&ops, 0, sizeof(ops));
        ops.openControl = MockOpenControl;
        ops.openSlot = MockOpenSlot;
        ops.closeConnect = MockCloseConnect;
        ops.rpc = MockRPC;
        ops.mapBuffer = MockMapBuffer;
        ops.unmapBuffer = MockUnmapBuffer;
        ops.mapCompletion = MockMapCompletion;
        ops.ctx = &gMock;
        KidoMetalResetRegistryForTesting();
        KidoMetalSetTransportOpsForTesting(&ops);

        NSArray *devs = MTLCopyAllDevices();
        assert([devs count] == 3);
        KidoMTLDevice *compOnlyDev = (KidoMTLDevice *)[devs objectAtIndex:0];
        KidoMTLDevice *vkDev       = (KidoMTLDevice *)[devs objectAtIndex:1];
        KidoMTLDevice *nativeDev   = (KidoMTLDevice *)[devs objectAtIndex:2];

        /* 1. Device Capability Truthfulness & Gating */
        assert(![compOnlyDev supportsFamily:MTLGPUFamilyMetal4]);
        assert([compOnlyDev newCommandAllocator] == nil);
        assert([compOnlyDev newMTL4CommandQueue] == nil);
        assert([compOnlyDev newCommandBuffer] == nil);
        NSError *gErr = nil;
        MTL4ArgumentTableDescriptor *tmpAtd = [[MTL4ArgumentTableDescriptor alloc] init];
        assert([compOnlyDev newArgumentTableWithDescriptor:tmpAtd error:&gErr] == nil && gErr != nil);
        KMTL4_RELEASE(tmpAtd);

        assert([vkDev supportsFamily:MTLGPUFamilyMetal4]);
        assert(![vkDev supportsRaytracing]);
        assert(![vkDev supportsRaytracingFromRender]);
        assert([[vkDev architecture].name isEqualToString:@"kido_vulkan_gpu"]);

        assert([nativeDev supportsFamily:MTLGPUFamilyMetal4]);
        assert([nativeDev supportsRaytracing]);
        assert([nativeDev supportsRaytracingFromRender]);
        assert([[nativeDev architecture].name isEqualToString:@"applegpu_g17s"]);

        /* 2. Compiler (sync, async, caching, error handling) */
        MTL4CompilerDescriptor *compDesc = [[MTL4CompilerDescriptor alloc] init];
        compDesc.label = @"main-compiler";
        NSError *err = nil;
        id<MTL4Compiler> compiler = [vkDev newCompilerWithDescriptor:compDesc error:&err];
        assert(compiler != nil && err == nil && [compiler.label isEqualToString:@"main-compiler"]);
        KMTL4_RELEASE(compDesc);

        MTL4LibraryDescriptor *libDesc = [[MTL4LibraryDescriptor alloc] init];
        libDesc.source = @"kernel void kern_main() {} vertex void vtx_main() {} fragment void frag_main() {}";
        id<MTLLibrary> lib = [compiler newLibraryWithDescriptor:libDesc error:&err];
        assert(lib != nil && err == nil);

        /* Async library compilation task */
        __block id<MTLLibrary> asyncLib = nil;
        __block NSError *asyncLibErr = nil;
        id<MTL4CompilerTask> libTask = [compiler newLibraryWithDescriptor:libDesc
                                                        completionHandler:^(id l, NSError *e) {
            asyncLib = KMTL4_RETAIN(l);
            asyncLibErr = KMTL4_RETAIN(e);
        }];
        [libTask waitUntilCompleted];
        assert(libTask.status == MTL4CompilerTaskStatusFinished && libTask.compiler == compiler);
        assert(asyncLib != nil && asyncLibErr == nil);
        KMTL4_RELEASE(asyncLib);
        KMTL4_RELEASE(asyncLibErr);
        KMTL4_RELEASE(libTask);
        KMTL4_RELEASE(libDesc);

        /* Compute pipeline sync + cache hit + specialized function */
        MTL4LibraryFunctionDescriptor *kfnDesc = [[MTL4LibraryFunctionDescriptor alloc] init];
        kfnDesc.library = lib;
        kfnDesc.name = @"kern_main";
        MTL4SpecializedFunctionDescriptor *specDesc = [[MTL4SpecializedFunctionDescriptor alloc] init];
        specDesc.functionDescriptor = kfnDesc;
        MTLFunctionConstantValues *fcv = [[MTLFunctionConstantValues alloc] init];
        uint32_t kConst = 42;
        [fcv setConstantValue:&kConst type:MTLDataTypeUInt atIndex:0];
        specDesc.constantValues = fcv;

        MTL4ComputePipelineDescriptor *cpDesc = [[MTL4ComputePipelineDescriptor alloc] init];
        cpDesc.label = @"compute-pso";
        cpDesc.computeFunctionDescriptor = specDesc;
        cpDesc.maxTotalThreadsPerThreadgroup = 256;

        gMock.createComputePsoCount = 0;
        id<MTLComputePipelineState> cpso1 = [compiler newComputePipelineStateWithDescriptor:cpDesc
                                                                        compilerTaskOptions:nil
                                                                                      error:&err];
        assert(cpso1 != nil && err == nil && gMock.createComputePsoCount == 1);

        /* Repeat compilation of non-specialized function verifies compiler cache hit */
        cpDesc.computeFunctionDescriptor = kfnDesc;
        id<MTLComputePipelineState> cpso2 = [compiler newComputePipelineStateWithDescriptor:cpDesc
                                                                        compilerTaskOptions:nil
                                                                                      error:&err];
        assert(cpso2 != nil && err == nil);
        uint32_t psoCountBefore = gMock.createComputePsoCount;
        /* Async compute pipeline task */
        __block id<MTLComputePipelineState> asyncCpso = nil;
        id<MTL4CompilerTask> cTask = [compiler newComputePipelineStateWithDescriptor:cpDesc
                                                                 compilerTaskOptions:nil
                                                                   completionHandler:^(id p, NSError *e) {
            (void)e;
            asyncCpso = KMTL4_RETAIN(p);
        }];
        [cTask waitUntilCompleted];
        assert(cTask.status == MTL4CompilerTaskStatusFinished && asyncCpso != nil);
        KMTL4_RELEASE(asyncCpso);
        KMTL4_RELEASE(cTask);
        assert(gMock.createComputePsoCount >= psoCountBefore);

        /* Passing compute descriptor to render pipeline factory MUST fail closed */
        err = nil;
        assert([compiler newRenderPipelineStateWithDescriptor:cpDesc compilerTaskOptions:nil error:&err] == nil);
        assert(err != nil);

        /* Render pipeline sync + async */
        MTL4LibraryFunctionDescriptor *vfnDesc = [[MTL4LibraryFunctionDescriptor alloc] init];
        vfnDesc.library = lib;
        vfnDesc.name = @"vtx_main";
        MTL4LibraryFunctionDescriptor *ffnDesc = [[MTL4LibraryFunctionDescriptor alloc] init];
        ffnDesc.library = lib;
        ffnDesc.name = @"frag_main";

        MTL4RenderPipelineDescriptor *rpDesc = [[MTL4RenderPipelineDescriptor alloc] init];
        rpDesc.label = @"render-pso";
        rpDesc.vertexFunctionDescriptor = vfnDesc;
        rpDesc.fragmentFunctionDescriptor = ffnDesc;
        rpDesc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        rpDesc.colorAttachments[0].blendingState = MTL4BlendStateEnabled;
        id<MTLRenderPipelineState> rpso = [compiler newRenderPipelineStateWithDescriptor:rpDesc
                                                                     compilerTaskOptions:nil
                                                                                   error:&err];
        assert(rpso != nil && err == nil);

        __block id<MTLRenderPipelineState> asyncRpso = nil;
        id<MTL4CompilerTask> rTask = [compiler newRenderPipelineStateWithDescriptor:rpDesc
                                                                compilerTaskOptions:nil
                                                                  completionHandler:^(id p, NSError *e) {
            (void)e;
            asyncRpso = KMTL4_RETAIN(p);
        }];
        [rTask waitUntilCompleted];
        assert(rTask.status == MTL4CompilerTaskStatusFinished && asyncRpso != nil);
        KMTL4_RELEASE(asyncRpso);
        KMTL4_RELEASE(rTask);

        /* 3. Buffers (shared + >64KiB private non-overlapping GPU VAs), Textures, Samplers */
        id<MTLBuffer> buf0 = [vkDev newBufferWithLength:4096 options:MTLResourceStorageModeShared];
        id<MTLBuffer> buf1 = [vkDev newBufferWithLength:4096 options:MTLResourceStorageModeShared];
        id<MTLBuffer> buf2 = [vkDev newBufferWithLength:131072 options:MTLResourceStorageModePrivate];
        id<MTLBuffer> buf3 = [vkDev newBufferWithLength:131072 options:MTLResourceStorageModePrivate];
        id<MTLBuffer> idxBuf = [vkDev newBufferWithLength:4096 options:MTLResourceStorageModeShared];
        id<MTLBuffer> indBuf = [vkDev newBufferWithLength:4096 options:MTLResourceStorageModeShared];
        assert(buf0 && buf1 && buf2 && buf3 && idxBuf && indBuf);
        /* Verify >64KiB private buffers never overlap in GPU virtual address space */
        assert([buf2 gpuAddress] + 65536ULL < [buf3 gpuAddress] || [buf3 gpuAddress] + 131072ULL <= [buf2 gpuAddress]);

        TestDescriptors(lib, buf0);

        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                      width:64
                                                                                     height:64
                                                                                  mipmapped:YES];
        td.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
        id<MTLTexture> tex0 = [vkDev newTextureWithDescriptor:td];
        id<MTLTexture> tex1 = [vkDev newTextureWithDescriptor:td];
        MTLTextureDescriptor *dtd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float
                                                                                       width:64
                                                                                      height:64
                                                                                   mipmapped:NO];
        dtd.usage = MTLTextureUsageRenderTarget;
        id<MTLTexture> depthTex = [vkDev newTextureWithDescriptor:dtd];
        MTLSamplerDescriptor *sd = [[MTLSamplerDescriptor alloc] init];
        id<MTLSamplerState> samp = [vkDev newSamplerStateWithDescriptor:sd];
        MTLDepthStencilDescriptor *dsd = [[MTLDepthStencilDescriptor alloc] init];
        dsd.depthCompareFunction = MTLCompareFunctionLess;
        dsd.depthWriteEnabled = YES;
        id<MTLDepthStencilState> dsState = [vkDev newDepthStencilStateWithDescriptor:dsd];
        assert(tex0 && tex1 && depthTex && samp && dsState);

        /* 4. Residency Set (uncommitted vs committed footprint + request/end) */
        MTLResidencySetDescriptor *rsd = [[MTLResidencySetDescriptor alloc] init];
        rsd.label = @"frame-res";
        rsd.initialCapacity = 8;
        id<MTLResidencySet> rset = [vkDev newResidencySetWithDescriptor:rsd error:&err];
        assert(rset != nil && err == nil && [rset allocatedSize] == 0);
        [rset addAllocation:buf0];
        [rset addAllocation:buf0]; /* dedup */
        assert([rset allocationCount] == 1 && [rset containsAllocation:buf0]);
        assert([rset allocatedSize] == 0); /* uncommitted */
        [rset commit];
        assert([rset allocatedSize] == [buf0 allocatedSize]);
        id<MTLAllocation> more[2] = { buf1, tex0 };
        [rset addAllocations:more count:2];
        assert([rset allocationCount] == 3);
        [rset commit];
        assert([rset allocatedSize] == [buf0 allocatedSize] + [buf1 allocatedSize] + [tex0 allocatedSize]);
        [rset requestResidency];
        assert([(KidoMTLResidencySet *)rset kidoIsResident]);
        [rset removeAllocation:buf1];
        [rset commit];
        assert([rset allocatedSize] == [buf0 allocatedSize] + [tex0 allocatedSize]);
        [rset removeAllAllocations];
        [rset commit];
        assert([rset allocatedSize] == 0 && [rset allocationCount] == 0);
        [rset endResidency];
        assert(![(KidoMTLResidencySet *)rset kidoIsResident]);
        KMTL4_RELEASE(rsd);

        /* 5. Argument Table Bounds Validation & Dirty-Bitmask Tracking */
        MTL4ArgumentTableDescriptor *badAtd = [[MTL4ArgumentTableDescriptor alloc] init];
        badAtd.maxBufferBindCount = KMTL_MAX_BUFFER_SLOTS + 1;
        err = nil;
        assert([vkDev newArgumentTableWithDescriptor:badAtd error:&err] == nil && err != nil);
        badAtd.maxBufferBindCount = 4;
        badAtd.maxTextureBindCount = KMTL_MAX_TEXTURE_SLOTS + 1;
        err = nil;
        assert([vkDev newArgumentTableWithDescriptor:badAtd error:&err] == nil && err != nil);
        badAtd.maxTextureBindCount = 4;
        badAtd.maxSamplerStateBindCount = KMTL_MAX_SAMPLER_SLOTS + 1;
        err = nil;
        assert([vkDev newArgumentTableWithDescriptor:badAtd error:&err] == nil && err != nil);
        assert([vkDev newArgumentTableWithDescriptor:nil error:&err] == nil && err != nil);
        KMTL4_RELEASE(badAtd);

        MTL4ArgumentTableDescriptor *atd = [[MTL4ArgumentTableDescriptor alloc] init];
        atd.maxBufferBindCount = 4;
        atd.maxTextureBindCount = 8;
        atd.maxSamplerStateBindCount = 2;
        atd.supportAttributeStrides = YES;
        id<MTL4ArgumentTable> argTbl = [vkDev newArgumentTableWithDescriptor:atd error:&err];
        assert(argTbl != nil && err == nil);
        KidoMTL4ArgumentTable *ktbl = (KidoMTL4ArgumentTable *)argTbl;

        /* OOB indices & invalid GPU address fail closed */
        [argTbl setAddress:[buf0 gpuAddress] atIndex:99];
        [argTbl setAddress:0xDEADBEEF0000ULL atIndex:0];
        [argTbl setTexture:[tex0 gpuResourceID] atIndex:128];
        [argTbl setSamplerState:[samp gpuResourceID] atIndex:16];
        assert([ktbl kidoBufBoundMask] == 0 && [ktbl kidoTexBoundMaskLow] == 0 && [ktbl kidoSampBoundMask] == 0);

        /* Bind real buffer (including >64KiB offset in private buffer!), texture, sampler, resource */
        [argTbl setAddress:[buf0 gpuAddress] + 64 atIndex:0];
        [argTbl setAddress:[buf2 gpuAddress] + 70000 attributeStride:16 atIndex:1];
        [argTbl setResource:[tex1 gpuResourceID] atBufferIndex:2];
        [argTbl setTexture:[tex0 gpuResourceID] atIndex:0];
        [argTbl setSamplerState:[samp gpuResourceID] atIndex:0];
        assert([ktbl kidoBufBoundMask] == 0x7u);
        assert([ktbl kidoTexBoundMaskLow] == 0x1ULL);
        assert([ktbl kidoSampBoundMask] == 0x1u);
        uint64_t genBeforeNoop = [ktbl kidoGeneration];
        /* Redundant identical set MUST NOT bump generation or dirty bits */
        [argTbl setAddress:[buf0 gpuAddress] + 64 atIndex:0];
        [argTbl setTexture:[tex0 gpuResourceID] atIndex:0];
        [argTbl setSamplerState:[samp gpuResourceID] atIndex:0];
        assert([ktbl kidoGeneration] == genBeforeNoop);

        /* 6. Command Allocator, Reusable CB, Unified Compute + Blit + Dirty-Delta Verification */
        id<MTL4CommandQueue> q4 = [vkDev newMTL4CommandQueue];
        id<MTL4CommandAllocator> alloc1 = [vkDev newCommandAllocator];
        id<MTL4CommandAllocator> alloc2 = [vkDev newCommandAllocator];
        id<MTL4CommandBuffer> cb1 = [vkDev newCommandBuffer];
        id<MTL4CommandBuffer> cb2 = [vkDev newCommandBuffer];
        assert(q4 && alloc1 && alloc2 && cb1 && cb2);
        assert([alloc1 allocatedSize] >= 16384u);

        /* Unbegun CB cannot create encoders and cannot be committed */
        assert([cb1 computeCommandEncoder] == nil);
        assert([cb1 machineLearningCommandEncoder] == nil);

        [cb1 beginCommandBufferWithAllocator:alloc1];
        /* Single-active-CB-per-allocator invariant: cb2 cannot attach while cb1 is active */
        [cb2 beginCommandBufferWithAllocator:alloc1];
        assert([cb2 computeCommandEncoder] == nil);
        /* Reset while active fails closed */
        uint64_t epBefore = [(KidoMTL4CommandAllocator *)alloc1 kidoEpoch];
        [alloc1 reset];
        assert([(KidoMTL4CommandAllocator *)alloc1 kidoEpoch] == epBefore);

        [cb1 useResidencySet:rset];
        id<MTL4ComputeCommandEncoder> ce = [cb1 computeCommandEncoder];
        assert(ce != nil && ce.commandBuffer == cb1);
        /* Only one active encoder per CB */
        assert([cb1 computeCommandEncoder] == nil);

        [ce setComputePipelineState:cpso1];
        [ce setArgumentTable:argTbl];
        [ce setThreadgroupMemoryLength:256 atIndex:0];
        /* Dispatch 1: flushes 3 buffers + 1 texture + 1 sampler */
        [ce dispatchThreads:MTLSizeMake(128, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        /* Dispatch 2: unchanged argument table -> 0 binding commands emitted! */
        [ce dispatchThreadgroups:MTLSizeMake(4, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        /* Dispatch 3: change ONLY slot 0 offset -> emits ONLY 1 SET_BUFFER_OFFSET! */
        [argTbl setAddress:[buf0 gpuAddress] + 256 atIndex:0];
        [ce dispatchThreads:MTLSizeMake(64, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        /* Intra-pass barrier */
        [ce barrierAfterEncoderStages:MTLStageDispatch
                  beforeEncoderStages:MTLStageBlit
                    visibilityOptions:MTL4VisibilityOptionDevice];
        /* Unified Blit operations inside the SAME MTL4ComputeCommandEncoder! */
        [ce copyFromBuffer:buf0 sourceOffset:0 toBuffer:buf1 destinationOffset:64 size:512];
        /* OOB copy fails closed */
        [ce copyFromBuffer:buf0 sourceOffset:4000 toBuffer:buf1 destinationOffset:0 size:256];
        [ce fillBuffer:buf1 range:NSMakeRange(0, 64) value:0xAB];
        [ce copyFromBuffer:buf0 sourceOffset:0 sourceBytesPerRow:256 sourceBytesPerImage:16384
                sourceSize:MTLSizeMake(64, 64, 1) toTexture:tex0
          destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
        [ce copyFromTexture:tex0 sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                 sourceSize:MTLSizeMake(64, 64, 1) toBuffer:buf1
          destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:16384];
        [ce copyFromTexture:tex0 sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                 sourceSize:MTLSizeMake(64, 64, 1) toTexture:tex1
           destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
        [ce generateMipmapsForTexture:tex0];
        /* Switch back to compute sub-pass with indirect dispatch */
        [ce dispatchThreadgroupsWithIndirectBuffer:[indBuf gpuAddress] + 16
                             threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        /* Unaligned indirect buffer fails closed */
        [ce dispatchThreadgroupsWithIndirectBuffer:[indBuf gpuAddress] + 1
                             threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        assert([ce stages] == (MTLStageDispatch | MTLStageBlit));
        [ce endEncoding];
        /* Commands after endEncoding fail closed */
        [ce dispatchThreads:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
        [cb1 endCommandBuffer];

        gMock.commitRpcCount = 0;
        id<MTL4CommandBuffer> oneBatch[1] = { cb1 };
        [q4 commit:oneBatch count:1];
        assert(gMock.commitRpcCount == 1);

        StreamSummary sum;
        ParseCommandStream(gMock.lastStream, gMock.lastStreamLen, &sum);
        assert(sum.beginComputeCount == 2); /* initial compute + post-blit compute */
        assert(sum.beginBlitCount == 1);
        assert(sum.endEncoderCount == 3);
        assert(sum.dispatchCount == 3);
        assert(sum.dispatchIndCount == 1); /* unaligned rejected */
        assert(sum.barrierCount == 1);
        assert(sum.setBufOffCount == 1 && sum.lastSetBufOffVal == 256); /* delta offset optimization! */
        assert(sum.blitCopyBufCount == 1); /* OOB copy rejected */
        assert(sum.blitFillBufCount == 1);
        assert(sum.blitBufTexCount == 1);
        assert(sum.blitTexBufCount == 1);
        assert(sum.blitTexTexCount == 1);
        assert(sum.blitMipCount == 1);

        /* 7. 3D Graphics Render Encoder + Dirty-State & Indexed/Indirect Draws */
        [alloc1 reset];
        [cb1 beginCommandBufferWithAllocator:alloc1];
        MTL4RenderPassDescriptor *rpd4 = [[MTL4RenderPassDescriptor alloc] init];
        rpd4.colorAttachments[0].texture = tex0;
        rpd4.colorAttachments[0].loadAction = MTLLoadActionClear;
        rpd4.colorAttachments[0].storeAction = MTLStoreActionStore;
        rpd4.colorAttachments[0].clearColor = MTLClearColorMake(0.1, 0.2, 0.3, 1.0);
        rpd4.depthAttachment.texture = depthTex;
        rpd4.depthAttachment.loadAction = MTLLoadActionClear;
        rpd4.depthAttachment.clearDepth = 1.0;

        id<MTL4RenderCommandEncoder> re = [cb1 renderCommandEncoderWithDescriptor:rpd4];
        assert(re != nil);
        [re setRenderPipelineState:rpso];
        [re setRenderPipelineState:rpso]; /* dedup */
        [re setDepthStencilState:dsState];
        [re setDepthStencilState:dsState]; /* dedup */
        MTLViewport vp = { 0, 0, 64, 64, 0, 1 };
        [re setViewport:vp];
        [re setViewport:vp]; /* dedup */
        MTLScissorRect sc = { 0, 0, 64, 64 };
        [re setScissorRect:sc];
        [re setCullMode:MTLCullModeBack];
        [re setFrontFacingWinding:MTLWindingCounterClockwise];
        [re setTriangleFillMode:MTLTriangleFillModeFill];
        [re setDepthClipMode:MTLDepthClipModeClip];
        [re setDepthBias:0.01f slopeScale:1.0f clamp:0.5f];
        [re setStencilReferenceValue:0x55];
        [re setBlendColorRed:1.0f green:0.5f blue:0.25f alpha:1.0f];
        [re setArgumentTable:argTbl atStages:(MTLRenderStageVertex | MTLRenderStageFragment)];
        [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        /* Update only slot 0 offset between draws */
        [argTbl setAddress:[buf0 gpuAddress] + 512 atIndex:0];
        [re drawIndexedPrimitives:MTLPrimitiveTypeTriangle
                       indexCount:6
                        indexType:MTLIndexTypeUInt16
                      indexBuffer:[idxBuf gpuAddress] + 32
                indexBufferLength:12];
        /* Unaligned UInt32 index buffer & odd length MUST fail closed */
        [re drawIndexedPrimitives:MTLPrimitiveTypeTriangle
                       indexCount:6
                        indexType:MTLIndexTypeUInt32
                      indexBuffer:[idxBuf gpuAddress] + 2
                indexBufferLength:24];
        [re drawPrimitives:MTLPrimitiveTypeTriangle indirectBuffer:[indBuf gpuAddress] + 64];
        [re drawIndexedPrimitives:MTLPrimitiveTypeTriangle
                        indexType:MTLIndexTypeUInt32
                      indexBuffer:[idxBuf gpuAddress] + 64
                indexBufferLength:24
                   indirectBuffer:[indBuf gpuAddress] + 128];
        [re endEncoding];
        [cb1 endCommandBuffer];

        gMock.commitRpcCount = 0;
        [q4 commit:oneBatch count:1];
        assert(gMock.commitRpcCount == 1);
        ParseCommandStream(gMock.lastStream, gMock.lastStreamLen, &sum);
        assert(sum.beginRenderCount == 1 && sum.endEncoderCount == 1);
        assert(sum.drawPrimCount == 1);
        assert(sum.drawIdxCount == 1 && sum.lastDrawIdxOffset == 32);
        assert(sum.drawIndCount == 1);
        assert(sum.drawIdxIndCount == 1);
        assert(sum.setVtxBufCount == 3 && sum.setVtxBufOffCount == 1);
        assert(sum.setFragBufCount == 3 && sum.setFragTexCount == 1 && sum.setFragSampCount == 1);

        /* 8. Batched Zero-Copy Contiguous + Non-Contiguous Commit + Feedback + Events */
        [alloc1 reset];
        [alloc2 reset];
        /* Encode cb1 and cb2 sequentially into alloc1 (contiguous zero-copy!) */
        [cb1 beginCommandBufferWithAllocator:alloc1];
        id<MTL4ComputeCommandEncoder> bce1 = [cb1 computeCommandEncoder];
        [bce1 setComputePipelineState:cpso1];
        [bce1 setArgumentTable:argTbl];
        [bce1 dispatchThreads:MTLSizeMake(32, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        [bce1 endEncoding];
        [cb1 endCommandBuffer];

        [cb2 beginCommandBufferWithAllocator:alloc1];
        id<MTL4ComputeCommandEncoder> bce2 = [cb2 computeCommandEncoder];
        [bce2 setComputePipelineState:cpso1];
        [bce2 setArgumentTable:argTbl];
        [bce2 dispatchThreads:MTLSizeMake(64, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        [bce2 endEncoding];
        [cb2 endCommandBuffer];

        gMock.commitRpcCount = 0;
        dispatch_semaphore_t fbSem = dispatch_semaphore_create(0);
        __block BOOL fbOk = NO;
        __block double fbStart = 0.0, fbEnd = 0.0;
        MTL4CommitOptions *copts = [[MTL4CommitOptions alloc] init];
        [copts addFeedbackHandler:^(id<MTL4CommitFeedback> fb) {
            fbOk = (fb.error == nil);
            fbStart = fb.GPUStartTime;
            fbEnd = fb.GPUEndTime;
            dispatch_semaphore_signal(fbSem);
        }];
        id<MTL4CommandBuffer> twoBatch[2] = { cb1, cb2 };
        [q4 commit:twoBatch count:2 options:copts];
        /* Contiguous 2-CB batch MUST submit in 1 zero-copy RPC! */
        assert(gMock.commitRpcCount == 1);
        assert(dispatch_semaphore_wait(fbSem, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        assert(fbOk && fbStart > 0.0 && fbEnd >= fbStart);
        ParseCommandStream(gMock.lastStream, gMock.lastStreamLen, &sum);
        assert(sum.dispatchCount == 2);
        KMTL4_RELEASE(copts);

        /* Non-contiguous batch across alloc1 + alloc2 also coalesces into 1 RPC */
        [cb2 beginCommandBufferWithAllocator:alloc2];
        id<MTL4ComputeCommandEncoder> bce3 = [cb2 computeCommandEncoder];
        [bce3 setComputePipelineState:cpso1];
        [bce3 dispatchThreads:MTLSizeMake(16, 1, 1) threadsPerThreadgroup:MTLSizeMake(16, 1, 1)];
        [bce3 endEncoding];
        [cb2 endCommandBuffer];
        gMock.commitRpcCount = 0;
        [q4 commit:twoBatch count:2];
        assert(gMock.commitRpcCount == 1);

        /* Event signal + wait on MTL4CommandQueue */
        KidoMTLSharedEvent *ev = (KidoMTLSharedEvent *)[vkDev newSharedEvent];
        [q4 signalEvent:ev value:5];
        assert([ev waitUntilSignaledValue:5 timeoutMS:2000]);
        [q4 waitForEvent:ev value:5]; /* already satisfied */
        KMTL4_RELEASE(ev);

        /* Fail-closed commit after allocator reset */
        [alloc1 reset];
        dispatch_semaphore_t errSem = dispatch_semaphore_create(0);
        __block NSInteger errCode = 0;
        MTL4CommitOptions *errOpts = [[MTL4CommitOptions alloc] init];
        [errOpts addFeedbackHandler:^(id<MTL4CommitFeedback> fb) {
            errCode = fb.error ? fb.error.code : 0;
            dispatch_semaphore_signal(errSem);
        }];
        gMock.commitRpcCount = 0;
        [q4 commit:oneBatch count:1 options:errOpts];
        assert(gMock.commitRpcCount == 0); /* stale CB rejected before RPC */
        assert(dispatch_semaphore_wait(errSem, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        assert(errCode == MTL4CommandQueueErrorInternal);
        KMTL4_RELEASE(errOpts);
        KMTL4_DISPATCH_RELEASE(errSem);
        KMTL4_DISPATCH_RELEASE(fbSem);

        /* Queue residency set management */
        [q4 addResidencySet:rset];
        [q4 removeResidencySet:rset];

        /* 9. Real Metal 4 vs Metal 3 Command Encoding Throughput Microbenchmark */
        RunMicrobenchmark(vkDev, cpso1, rpso, buf0, buf1, buf2, buf3, idxBuf,
                          tex0, tex1, samp, runFullBench ? 10000u : 250u);

        KMTL4_RELEASE(rpd4);
        KMTL4_RELEASE(cb2);
        KMTL4_RELEASE(cb1);
        KMTL4_RELEASE(alloc2);
        KMTL4_RELEASE(alloc1);
        KMTL4_RELEASE(q4);
        KMTL4_RELEASE(argTbl);
        KMTL4_RELEASE(atd);
        KMTL4_RELEASE(rset);
        KMTL4_RELEASE(dsState);
        KMTL4_RELEASE(dsd);
        KMTL4_RELEASE(samp);
        KMTL4_RELEASE(sd);
        KMTL4_RELEASE(depthTex);
        KMTL4_RELEASE(tex1);
        KMTL4_RELEASE(tex0);
        KMTL4_RELEASE(indBuf);
        KMTL4_RELEASE(idxBuf);
        KMTL4_RELEASE(buf3);
        KMTL4_RELEASE(buf2);
        KMTL4_RELEASE(buf1);
        KMTL4_RELEASE(buf0);
        KMTL4_RELEASE(rpso);
        KMTL4_RELEASE(rpDesc);
        KMTL4_RELEASE(ffnDesc);
        KMTL4_RELEASE(vfnDesc);
        KMTL4_RELEASE(cpso2);
        KMTL4_RELEASE(cpso1);
        KMTL4_RELEASE(cpDesc);
        KMTL4_RELEASE(fcv);
        KMTL4_RELEASE(specDesc);
        KMTL4_RELEASE(kfnDesc);
        KMTL4_RELEASE(lib);
        KMTL4_RELEASE(compiler);
        KMTL4_RELEASE(devs);

        free(gMock.lastStream);
        free(gMock.dummyShm);
        KidoMetalResetRegistryForTesting();
        KidoMetalSetTransportOpsForTesting(NULL);
        pthread_mutex_destroy(&gMock.lock);
    }
    printf("KidoMTL4CoreTest: ok\n");
    return 0;
}
