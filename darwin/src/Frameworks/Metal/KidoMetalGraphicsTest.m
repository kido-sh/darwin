/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host-runnable MRC unit tests for KidoMetal 3D graphics:
 * descriptors, per-device KMTL_FEAT_GRAPHICS gating, dirty-state deduplication,
 * render/blit/compute command stream packing, chunked getBytes, and same-CB
 * MTLSharedEvent signal-then-wait without deadlock.
 */
#import "KidoMetalInternal.h"
#include <assert.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>

@interface KidoMTLDevice (GfxTestMethods)
- (MTLArchitecture *)architecture;
- (id)newBufferWithLength:(NSUInteger)length options:(MTLResourceOptions)options;
- (id)newCommandQueue;
- (id)newLibraryWithSource:(NSString *)source options:(MTLCompileOptions *)options error:(NSError **)error;
- (id)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor;
- (id)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor iosurface:(void *)iosurface plane:(NSUInteger)plane;
- (id)newSamplerStateWithDescriptor:(MTLSamplerDescriptor *)descriptor;
- (id)newDepthStencilStateWithDescriptor:(MTLDepthStencilDescriptor *)descriptor;
- (id)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor error:(NSError **)error;
- (id)newSharedEvent;
@end

@interface KidoMTLLibrary (GfxTestMethods)
- (id)newFunctionWithName:(NSString *)name;
@end

@interface KidoMTLFunction (GfxTestMethods)
- (MTLFunctionType)functionType;
@end

@interface KidoMTLTexture (GfxTestMethods)
- (void)replaceRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level withBytes:(const void *)pixelBytes bytesPerRow:(NSUInteger)bytesPerRow;
- (void)getBytes:(void *)pixelBytes bytesPerRow:(NSUInteger)bytesPerRow fromRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level;
- (id)newTextureViewWithPixelFormat:(MTLPixelFormat)pixelFormat;
@end

@interface KidoMTLCommandQueue (GfxTestMethods)
- (id)commandBuffer;
@end

@interface KidoMTLCommandBuffer (GfxTestMethods)
- (id)renderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)desc;
- (id)computeCommandEncoder;
- (id)blitCommandEncoder;
- (void)encodeSignalEvent:(id)event value:(uint64_t)value;
- (void)encodeWaitForEvent:(id)event value:(uint64_t)value;
- (void)addScheduledHandler:(MTLCommandBufferHandler)block;
- (void)addCompletedHandler:(MTLCommandBufferHandler)block;
- (void)commit;
- (void)waitUntilCompleted;
- (MTLCommandBufferStatus)status;
- (NSError *)error;
- (double)GPUStartTime;
- (double)GPUEndTime;
@end

@interface KidoMTLRenderCommandEncoder (GfxTestMethods)
- (void)setRenderPipelineState:(id)pso;
- (void)setDepthStencilState:(id)ds;
- (void)setViewport:(MTLViewport)vp;
- (void)setScissorRect:(MTLScissorRect)r;
- (void)setCullMode:(MTLCullMode)m;
- (void)setFrontFacingWinding:(MTLWinding)w;
- (void)setTriangleFillMode:(MTLTriangleFillMode)m;
- (void)setDepthClipMode:(MTLDepthClipMode)m;
- (void)setDepthBias:(float)b slopeScale:(float)s clamp:(float)c;
- (void)setStencilReferenceValue:(uint32_t)v;
- (void)setBlendColorRed:(float)r green:(float)g blue:(float)b alpha:(float)a;
- (void)setVertexBuffer:(id)b offset:(NSUInteger)off atIndex:(NSUInteger)idx;
- (void)setVertexBufferOffset:(NSUInteger)off atIndex:(NSUInteger)idx;
- (void)setVertexBytes:(const void *)bytes length:(NSUInteger)len atIndex:(NSUInteger)idx;
- (void)setVertexTexture:(id)t atIndex:(NSUInteger)idx;
- (void)setVertexSamplerState:(id)s atIndex:(NSUInteger)idx;
- (void)setFragmentBuffer:(id)b offset:(NSUInteger)off atIndex:(NSUInteger)idx;
- (void)setFragmentBytes:(const void *)bytes length:(NSUInteger)len atIndex:(NSUInteger)idx;
- (void)setFragmentTexture:(id)t atIndex:(NSUInteger)idx;
- (void)setFragmentSamplerState:(id)s atIndex:(NSUInteger)idx;
- (void)drawPrimitives:(MTLPrimitiveType)pt vertexStart:(NSUInteger)vs vertexCount:(NSUInteger)vc;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)pt indexCount:(NSUInteger)ic indexType:(MTLIndexType)it indexBuffer:(id)ib indexBufferOffset:(NSUInteger)off instanceCount:(NSUInteger)inst baseVertex:(NSInteger)bv baseInstance:(NSUInteger)bi;
- (void)drawPrimitives:(MTLPrimitiveType)pt indirectBuffer:(id)ib indirectBufferOffset:(NSUInteger)off;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)pt indexType:(MTLIndexType)it indexBuffer:(id)idxb indexBufferOffset:(NSUInteger)idxOff indirectBuffer:(id)indb indirectBufferOffset:(NSUInteger)indOff;
- (void)endEncoding;
@end

@interface KidoMTLComputeCommandEncoder (GfxTestMethods)
- (void)setTexture:(id)t atIndex:(NSUInteger)idx;
- (void)setSamplerState:(id)s atIndex:(NSUInteger)idx;
- (void)endEncoding;
@end

@interface KidoMTLBlitCommandEncoder (GfxTestMethods)
- (void)copyFromBuffer:(id)src sourceOffset:(NSUInteger)off sourceBytesPerRow:(NSUInteger)bpr sourceBytesPerImage:(NSUInteger)bpi sourceSize:(MTLSize)sz toTexture:(id)dst destinationSlice:(NSUInteger)sl destinationLevel:(NSUInteger)lv destinationOrigin:(MTLOrigin)org;
- (void)copyFromTexture:(id)src sourceSlice:(NSUInteger)sl sourceLevel:(NSUInteger)lv sourceOrigin:(MTLOrigin)org sourceSize:(MTLSize)sz toBuffer:(id)dst destinationOffset:(NSUInteger)off destinationBytesPerRow:(NSUInteger)bpr destinationBytesPerImage:(NSUInteger)bpi;
- (void)copyFromTexture:(id)src sourceSlice:(NSUInteger)sl sourceLevel:(NSUInteger)lv sourceOrigin:(MTLOrigin)org sourceSize:(MTLSize)sz toTexture:(id)dst destinationSlice:(NSUInteger)dsl destinationLevel:(NSUInteger)dlv destinationOrigin:(MTLOrigin)dorg;
- (void)generateMipmapsForTexture:(id)t;
- (void)endEncoding;
@end

typedef struct {
    pthread_mutex_t lock;
    struct kmtl_device_slot_info slots[4];
    uint32_t slotCount;
    uint64_t nextHandle;
    uint64_t nextSeq;
    uint32_t gfxRpcCount;
    uint32_t getBytesCalls;
    uint32_t commitCount;
    uint32_t waitQueueCount;
    uint32_t mapCompletionCalls;
    uint32_t nextCompSlot;
    uint32_t lastLanguageVersion;
    BOOL failWaitWithGpuError;
    uint8_t *lastStream;
    size_t lastStreamLen;
    uint8_t fakeShmPage[16384];
    struct kmtl_queue_completion compPage[KMTL_MAX_COMPLETION_SLOTS];
} GfxMock;

static GfxMock gMock;

static io_connect_t mockOpenControl(void *ctx) { (void)ctx; return (io_connect_t)0x100u; }
static io_connect_t mockOpenSlot(void *ctx, uint32_t slotId, uint32_t expectedGen,
                                 uint32_t *outSlotId, uint32_t *outGen)
{
    (void)expectedGen;
    GfxMock *m = (GfxMock *)ctx;
    pthread_mutex_lock(&m->lock);
    for (uint32_t i = 0; i < m->slotCount; i++) {
        if (m->slots[i].slot_id == slotId) {
            if (outSlotId) *outSlotId = slotId;
            if (outGen) *outGen = m->slots[i].generation;
            pthread_mutex_unlock(&m->lock);
            return (io_connect_t)(0x200u + slotId);
        }
    }
    pthread_mutex_unlock(&m->lock);
    return MACH_PORT_NULL;
}
static void mockCloseConnect(void *ctx, io_connect_t conn) { (void)ctx; (void)conn; }
static BOOL mockMapBuffer(void *ctx, io_connect_t conn, uint64_t handle,
                          mach_vm_address_t *outAddr, mach_vm_size_t *outSize)
{
    GfxMock *m = (GfxMock *)ctx;
    (void)conn; (void)handle;
    *outAddr = (mach_vm_address_t)(uintptr_t)m->fakeShmPage;
    *outSize = sizeof(m->fakeShmPage);
    return YES;
}
static void mockUnmapBuffer(void *ctx, io_connect_t conn, uint64_t handle) { (void)ctx; (void)conn; (void)handle; }
static BOOL mockMapCompletion(void *ctx, io_connect_t conn,
                              mach_vm_address_t *outAddr, mach_vm_size_t *outSize,
                              uint32_t *outSlotCount)
{
    GfxMock *m = (GfxMock *)ctx;
    (void)conn;
    pthread_mutex_lock(&m->lock);
    m->mapCompletionCalls++;
    pthread_mutex_unlock(&m->lock);
    *outAddr = (mach_vm_address_t)(uintptr_t)m->compPage;
    *outSize = sizeof(m->compPage);
    *outSlotCount = KMTL_MAX_COMPLETION_SLOTS;
    return YES;
}
static kern_return_t mockWaitTopology(void *ctx, io_connect_t conn, uint64_t lastEpoch, uint32_t timeoutMs,
                                      uint64_t *outEpoch, uint32_t *outActive)
{
    (void)ctx; (void)conn; (void)timeoutMs;
    if (outEpoch) *outEpoch = lastEpoch;
    if (outActive) *outActive = 2;
    return kIOReturnTimeout;
}

static kern_return_t
mockRPC(void *ctx, io_connect_t conn, const struct kmtl_uc_call *call, struct kmtl_resp_hdr *resp)
{
    GfxMock *m = (GfxMock *)ctx;
    (void)conn;
    memset(resp, 0, sizeof(*resp));
    pthread_mutex_lock(&m->lock);
    switch (call->req.opcode) {
    case KMTL_OP_LIST_DEVICES: {
        uint8_t *out = (uint8_t *)(uintptr_t)call->out_ptr;
        struct kmtl_list_devices_hdr hdr = { 1, m->slotCount, m->slotCount };
        memcpy(out, &hdr, sizeof(hdr));
        memcpy(out + sizeof(hdr), m->slots, m->slotCount * sizeof(struct kmtl_device_slot_info));
        resp->status = KMTL_OK;
        resp->extra_len = (uint32_t)(sizeof(hdr) + m->slotCount * sizeof(struct kmtl_device_slot_info));
        resp->arg0 = 1;
        resp->arg1 = m->slotCount;
        break;
    }
    case KMTL_OP_CREATE_BUFFER: {
        resp->status = KMTL_OK;
        resp->handle = ++m->nextHandle;
        resp->arg0 = 0;
        resp->arg1 = (call->req.arg0 + 16383ULL) & ~16383ULL;
        break;
    }
    case KMTL_OP_CREATE_LIBRARY_SOURCE: {
        if (call->in_len >= sizeof(struct kmtl_compile_opts)) {
            struct kmtl_compile_opts co;
            memcpy(&co, (const void *)(uintptr_t)call->in_ptr, sizeof(co));
            m->lastLanguageVersion = co.language_version;
        }
        resp->status = KMTL_OK;
        resp->handle = ++m->nextHandle;
        break;
    }
    case KMTL_OP_CREATE_FUNCTION: {
        const uint8_t *in = (const uint8_t *)(uintptr_t)call->in_ptr;
        struct kmtl_function_req fr;
        memcpy(&fr, in, sizeof(fr));
        const char *nm = (const char *)(in + sizeof(fr));
        resp->status = KMTL_OK;
        resp->handle = ++m->nextHandle;
        if (fr.name_len >= 4 && memcmp(nm, "vert", 4) == 0)
            resp->arg0 = MTLFunctionTypeVertex;
        else if (fr.name_len >= 4 && memcmp(nm, "frag", 4) == 0)
            resp->arg0 = MTLFunctionTypeFragment;
        else
            resp->arg0 = MTLFunctionTypeKernel;
        break;
    }
    case KMTL_OP_CREATE_QUEUE:
        resp->status = KMTL_OK;
        resp->handle = ++m->nextHandle;
        if (conn == (io_connect_t)0x200u && m->nextCompSlot < KMTL_MAX_COMPLETION_SLOTS) {
            uint32_t idx = m->nextCompSlot++;
            memset(&m->compPage[idx], 0, sizeof(m->compPage[idx]));
            __atomic_store_n(&m->compPage[idx].generation, 1u, __ATOMIC_RELEASE);
            resp->arg0 = (uint64_t)(idx + 1u);
            resp->arg1 = 1ULL;
        }
        break;
    case KMTL_OP_CREATE_TEXTURE: {
        m->gfxRpcCount++;
        const struct kmtl_texture_desc *td = (const struct kmtl_texture_desc *)(uintptr_t)call->in_ptr;
        assert(call->in_len == sizeof(struct kmtl_texture_desc));
        resp->status = KMTL_OK;
        resp->handle = ++m->nextHandle;
        resp->arg0 = (td->storage_mode == KMTL_STORAGE_MODE_MEMORYLESS) ? 0ULL : 4096ULL;
        resp->arg1 = ((uint64_t)(td->mipmap_level_count ?: 1) & 0xFFFFFFFFULL) |
                     (((uint64_t)(td->sample_count ?: 1) & 0xFFFFFFFFULL) << 32);
        break;
    }
    case KMTL_OP_CREATE_SAMPLER:
        m->gfxRpcCount++;
        assert(call->in_len == sizeof(struct kmtl_sampler_desc));
        resp->status = KMTL_OK;
        resp->handle = ++m->nextHandle;
        break;
    case KMTL_OP_CREATE_DEPTH_STENCIL:
        m->gfxRpcCount++;
        assert(call->in_len == sizeof(struct kmtl_depth_stencil_desc));
        resp->status = KMTL_OK;
        resp->handle = ++m->nextHandle;
        break;
    case KMTL_OP_CREATE_RENDER_PIPELINE: {
        m->gfxRpcCount++;
        const struct kmtl_render_pipeline_desc *rpd = (const struct kmtl_render_pipeline_desc *)(uintptr_t)call->in_ptr;
        assert(call->in_len >= sizeof(struct kmtl_render_pipeline_desc));
        assert(rpd->vertex_fn_handle != 0);
        assert(rpd->num_vertex_attrs == 2);
        assert(rpd->num_vertex_layouts == 1);
        assert(rpd->color_attachments[0].pixel_format == MTLPixelFormatRGBA8Unorm);
        assert(rpd->color_attachments[0].blending_enabled == 1);
        assert(rpd->depth_pixel_format == MTLPixelFormatDepth32Float);
        assert(rpd->raster_sample_count == 4);
        resp->status = KMTL_OK;
        resp->handle = ++m->nextHandle;
        break;
    }
    case KMTL_OP_TEXTURE_REPLACE_REGION:
        m->gfxRpcCount++;
        assert(call->in_len > sizeof(struct kmtl_tex_region_req));
        resp->status = KMTL_OK;
        break;
    case KMTL_OP_TEXTURE_GET_BYTES: {
        m->gfxRpcCount++;
        m->getBytesCalls++;
        const struct kmtl_tex_region_req *rr = (const struct kmtl_tex_region_req *)(uintptr_t)call->in_ptr;
        assert(call->in_len == sizeof(struct kmtl_tex_region_req));
        assert(rr->data_len <= KMTL_MAX_OUT_PAYLOAD);
        assert(rr->data_len <= call->out_cap);
        uint8_t *out = (uint8_t *)(uintptr_t)call->out_ptr;
        memset(out, (int)(rr->y & 0xFFu), (size_t)rr->data_len);
        resp->status = KMTL_OK;
        resp->extra_len = (uint32_t)rr->data_len;
        break;
    }
    case KMTL_OP_EXPORT_IOSURFACE: {
        struct kmtl_iosurface_info info;
        memset(&info, 0, sizeof(info));
        for (uint32_t i = 0; i < KMTL_IOSURFACE_TOKEN_LEN; i++)
            info.token[i] = (uint8_t)(0x50u + i);
        info.width = 64u;
        info.height = 64u;
        info.pixel_format = (uint32_t)MTLPixelFormatBGRA8Unorm;
        info.bytes_per_row = 256u;
        info.texture_type = (uint32_t)MTLTextureType2D;
        info.storage_mode = KMTL_STORAGE_MODE_PRIVATE;
        info.usage = (uint32_t)(MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget);
        memcpy((void *)(uintptr_t)call->out_ptr, &info, sizeof(info));
        resp->status = KMTL_OK;
        resp->handle = call->req.handle;
        resp->extra_len = (uint32_t)sizeof(info);
        break;
    }
    case KMTL_OP_IMPORT_IOSURFACE: {
        const struct kmtl_iosurface_import_req *ir =
            (const struct kmtl_iosurface_import_req *)(uintptr_t)call->in_ptr;
        uint8_t expected[KMTL_IOSURFACE_TOKEN_LEN];
        for (uint32_t i = 0; i < KMTL_IOSURFACE_TOKEN_LEN; i++)
            expected[i] = (uint8_t)(0x50u + i);
        if (call->in_len != sizeof(*ir) || memcmp(ir->token, expected, sizeof(expected)) != 0) {
            resp->status = KMTL_ERR_INVALID_HANDLE;
            break;
        }
        struct kmtl_iosurface_info info;
        memset(&info, 0, sizeof(info));
        memcpy(info.token, expected, sizeof(expected));
        info.width = 64u;
        info.height = 64u;
        info.pixel_format = (uint32_t)MTLPixelFormatBGRA8Unorm;
        info.bytes_per_row = 256u;
        info.texture_type = (uint32_t)MTLTextureType2D;
        info.storage_mode = KMTL_STORAGE_MODE_PRIVATE;
        info.usage = (uint32_t)(MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget);
        memcpy((void *)(uintptr_t)call->out_ptr, &info, sizeof(info));
        resp->status = KMTL_OK;
        resp->handle = ++m->nextHandle;
        resp->arg0 = 16384ULL;
        resp->arg1 = 1ULL | (1ULL << 32);
        resp->extra_len = (uint32_t)sizeof(info);
        break;
    }
    case KMTL_OP_POLL_INPUT: {
        kmtl_input_poll_resp_t pr;
        memset(&pr, 0, sizeof(pr));
        pr.caps.tier = KMTL_INPUT_TIER_RAW_HID;
        pr.caps.source_max_hz = 0u;
        pr.caps.ring_capacity = 2048u;
        pr.caps.cap_flags = KMTL_INPUT_CAP_REL_PTR | KMTL_INPUT_CAP_SCROLL;
        kmtl_input_event_t evs[2];
        memset(evs, 0, sizeof(evs));
        evs[0].timestamp_ns = 1000000ULL;
        evs[0].type = KMTL_IN_EV_KEY_DOWN;
        evs[0].code = 12u;
        evs[0].flags = KMTL_INPUT_FLAG_RAW;
        evs[1].timestamp_ns = 1500000ULL;
        evs[1].type = KMTL_IN_EV_PTR_MOVE;
        evs[1].dx_q16 = 65536;
        evs[1].flags = KMTL_INPUT_FLAG_RAW;
        uint32_t cnt = (call->req.arg0 >= 2u) ? 2u : (uint32_t)call->req.arg0;
        pr.count = cnt;
        pr.pending = 2u - cnt;
        uint8_t *out = (uint8_t *)(uintptr_t)call->out_ptr;
        memcpy(out, &pr, sizeof(pr));
        if (cnt > 0)
            memcpy(out + sizeof(pr), evs, cnt * sizeof(kmtl_input_event_t));
        resp->status = KMTL_OK;
        resp->arg0 = cnt;
        resp->arg1 = pr.pending;
        resp->extra_len = (uint32_t)(sizeof(pr) + cnt * sizeof(kmtl_input_event_t));
        break;
    }
    case KMTL_OP_COMMIT_COMMAND_BUFFER: {
        m->commitCount++;
        free(m->lastStream);
        m->lastStream = NULL;
        m->lastStreamLen = call->in_len;
        if (call->in_len > 0) {
            m->lastStream = (uint8_t *)malloc(call->in_len);
            memcpy(m->lastStream, (const void *)(uintptr_t)call->in_ptr, call->in_len);
        }
        resp->status = KMTL_OK;
        resp->arg0 = ++m->nextSeq;
        break;
    }
    case KMTL_OP_WAIT_QUEUE:
        m->waitQueueCount++;
        if (m->failWaitWithGpuError) {
            resp->status = KMTL_ERR_GPU;
            const char *msg = "mock GPU fault";
            uint32_t mlen = (uint32_t)strlen(msg);
            if (call->out_ptr && call->out_cap >= mlen) {
                memcpy((void *)(uintptr_t)call->out_ptr, msg, mlen);
                resp->extra_len = mlen;
            }
        } else {
            resp->status = KMTL_OK;
            resp->handle = 0;
        }
        break;
    case KMTL_OP_DESTROY_BUFFER:
    case KMTL_OP_DESTROY_LIBRARY:
    case KMTL_OP_DESTROY_FUNCTION:
    case KMTL_OP_DESTROY_QUEUE:
    case KMTL_OP_DESTROY_TEXTURE:
    case KMTL_OP_DESTROY_SAMPLER:
    case KMTL_OP_DESTROY_DEPTH_STENCIL:
    case KMTL_OP_DESTROY_RENDER_PIPELINE:
        resp->status = KMTL_OK;
        break;
    default:
        resp->status = KMTL_ERR_UNSUPP;
        break;
    }
    pthread_mutex_unlock(&m->lock);
    return KERN_SUCCESS;
}

static struct kmtl_device_slot_info
makeSlot(uint32_t slotId, const char *name, uint32_t featFlags)
{
    struct kmtl_device_slot_info s;
    memset(&s, 0, sizeof(s));
    s.slot_id = slotId;
    s.generation = 1;
    s.state = KMTL_SLOT_STATE_ONLINE;
    s.bar4_size = 512ULL << 20;
    s.private_vram_bytes = 16ULL << 30;
    strlcpy(s.info.name, name, sizeof(s.info.name));
    s.info.registry_id = 0x106B0000ULL + slotId;
    s.info.max_buffer_length = 4ULL << 30;
    s.info.recommended_max_working_set_size = 16ULL << 30;
    s.info.shm_aperture_bytes = s.bar4_size;
    s.info.gpu_family_mask = KMTL_FAM_APPLE9 | KMTL_FAM_COMMON3 | KMTL_FAM_METAL3;
    s.info.max_threads_per_threadgroup[0] = 1024;
    s.info.max_threads_per_threadgroup[1] = 1024;
    s.info.max_threads_per_threadgroup[2] = 64;
    s.info.max_threadgroup_memory_length = 32768;
    s.info.host_page_size = 16384;
    s.info.flags = featFlags;
    return s;
}

static uint32_t
countCmdOp(const uint8_t *buf, size_t len, uint16_t targetOp)
{
    uint32_t n = 0;
    size_t pos = 0;
    while (pos + sizeof(struct kmtl_cmd_hdr) <= len) {
        struct kmtl_cmd_hdr h;
        memcpy(&h, buf + pos, sizeof(h));
        assert(h.size >= sizeof(h) && (h.size & 7u) == 0 && pos + h.size <= len);
        if (h.op == targetOp)
            n++;
        pos += h.size;
    }
    assert(pos == len);
    return n;
}

typedef struct {
    KidoMTLSharedEvent *event;
    BOOL sawOne;
} WaiterThreadCtx;

static void *
sharedEventHelperThread(void *arg)
{
    WaiterThreadCtx *ctx = (WaiterThreadCtx *)arg;
    BOOL ok = [ctx->event waitUntilSignaledValue:1 timeoutMS:3000];
    ctx->sawOne = ok;
    if (ok)
        ctx->event.signaledValue = 2;
    return NULL;
}

typedef struct {
    struct kmtl_queue_completion *slot;
    uint64_t targetSeq;
    uint64_t gpuStartNs;
    uint64_t gpuEndNs;
    int32_t ready;
    int32_t go;
} AsyncCompCtx;

static void *
asyncCompleteThread(void *arg)
{
    AsyncCompCtx *c = (AsyncCompCtx *)arg;
    __atomic_store_n(&c->ready, 1, __ATOMIC_RELEASE);
    while (!__atomic_load_n(&c->go, __ATOMIC_ACQUIRE)) {
        asm volatile("" ::: "memory");
    }
    /* Brief ~2 us delay so waitUntilCompleted enters the userspace BAR4 spin loop. */
    for (volatile int i = 0; i < 200; i++) {}
    __atomic_store_n(&c->slot->gpu_start_ns, c->gpuStartNs, __ATOMIC_RELAXED);
    __atomic_store_n(&c->slot->gpu_end_ns, c->gpuEndNs, __ATOMIC_RELAXED);
    __atomic_store_n(&c->slot->completed_seq, c->targetSeq, __ATOMIC_RELEASE);
    return NULL;
}

int
main(void)
{
    @autoreleasepool {
        memset(&gMock, 0, sizeof(gMock));
        pthread_mutex_init(&gMock.lock, NULL);

        gMock.slots[0] = makeSlot(0, "Kido Virtual GPU (Graphics)",
                                  KMTL_FEAT_UNIFIED_MEMORY | KMTL_FEAT_MULTI_DEVICE |
                                  KMTL_FEAT_GRAPHICS | KMTL_FEAT_COMPLETION_PAGE |
                                  KMTL_FEAT_IOSURFACE | KMTL_FEAT_INPUT);
        gMock.slots[1] = makeSlot(1, "H200 Compute-Only", KMTL_FEAT_UNIFIED_MEMORY | KMTL_FEAT_MULTI_DEVICE);
        gMock.slotCount = 2;

        KidoMetalTransportOps ops = {
            .openControl = mockOpenControl,
            .openSlot = mockOpenSlot,
            .closeConnect = mockCloseConnect,
            .rpc = mockRPC,
            .mapBuffer = mockMapBuffer,
            .unmapBuffer = mockUnmapBuffer,
            .waitTopology = mockWaitTopology,
            .mapCompletion = mockMapCompletion,
            .ctx = &gMock,
        };
        KidoMetalSetTransportOpsForTesting(&ops);
        KidoMetalResetRegistryForTesting();

        NSArray *devs = MTLCopyAllDevices();
        assert([devs count] == 2);
        KidoMTLDevice *gfxDev = (KidoMTLDevice *)[devs objectAtIndex:0];
        KidoMTLDevice *computeDev = (KidoMTLDevice *)[devs objectAtIndex:1];
        assert([gfxDev kidoSupportsGraphics] == YES);
        assert([computeDev kidoSupportsGraphics] == NO);

        /* 1. Compute-only device cleanly rejects all graphics APIs with 0 graphics RPCs. */
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:64 height:64 mipmapped:YES];
        assert(td.mipmapLevelCount == 7);
        td.storageMode = MTLStorageModePrivate;
        assert((td.resourceOptions & MTLResourceStorageModeMask) == MTLResourceStorageModePrivate);

        uint32_t rpcBefore = gMock.gfxRpcCount;
        assert([computeDev newTextureWithDescriptor:td] == nil);
        MTLSamplerDescriptor *sd = [[[MTLSamplerDescriptor alloc] init] autorelease];
        assert([computeDev newSamplerStateWithDescriptor:sd] == nil);
        MTLDepthStencilDescriptor *dsd = [[[MTLDepthStencilDescriptor alloc] init] autorelease];
        assert([computeDev newDepthStencilStateWithDescriptor:dsd] == nil);

        MTLRenderPipelineDescriptor *rpd = [[[MTLRenderPipelineDescriptor alloc] init] autorelease];
        NSError *err = nil;
        assert([computeDev newRenderPipelineStateWithDescriptor:rpd error:&err] == nil);
        assert(err != nil && [[err domain] isEqualToString:MTLLibraryErrorDomain]);
        assert([err code] == MTLLibraryErrorUnsupported);

        KidoMTLCommandQueue *cq = (KidoMTLCommandQueue *)[computeDev newCommandQueue];
        KidoMTLCommandBuffer *ccb = (KidoMTLCommandBuffer *)[cq commandBuffer];
        MTLRenderPassDescriptor *passDesc = [MTLRenderPassDescriptor renderPassDescriptor];
        assert([ccb renderCommandEncoderWithDescriptor:passDesc] == nil);
        assert(gMock.gfxRpcCount == rpcBefore);
        [cq release];

        /* 2. Graphics-capable device creates all resources and checks functionType. */
        id lib = [gfxDev newLibraryWithSource:@"vertex void vert() {} fragment void frag() {}" options:nil error:&err];
        assert(lib != nil);
        KidoMTLFunction *vfn = (KidoMTLFunction *)[lib newFunctionWithName:@"vert_main"];
        KidoMTLFunction *ffn = (KidoMTLFunction *)[lib newFunctionWithName:@"frag_main"];
        assert([vfn functionType] == MTLFunctionTypeVertex);
        assert([ffn functionType] == MTLFunctionTypeFragment);

        MTLTextureDescriptor *msaaDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:128 height:128 mipmapped:NO];
        msaaDesc.textureType = MTLTextureType2DMultisample;
        msaaDesc.sampleCount = 4;
        msaaDesc.storageMode = MTLStorageModePrivate;
        msaaDesc.usage = MTLTextureUsageRenderTarget;
        KidoMTLTexture *msaaTex = (KidoMTLTexture *)[gfxDev newTextureWithDescriptor:msaaDesc];
        assert(msaaTex != nil && [msaaTex sampleCount] == 4);

        MTLTextureDescriptor *resDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:128 height:128 mipmapped:NO];
        resDesc.storageMode = MTLStorageModeShared;
        resDesc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        KidoMTLTexture *resTex = (KidoMTLTexture *)[gfxDev newTextureWithDescriptor:resDesc];
        assert(resTex != nil);

        MTLTextureDescriptor *depthDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:128 height:128 mipmapped:NO];
        depthDesc.textureType = MTLTextureType2DMultisample;
        depthDesc.sampleCount = 4;
        depthDesc.storageMode = MTLStorageModeMemoryless;
        depthDesc.usage = MTLTextureUsageRenderTarget;
        KidoMTLTexture *depthTex = (KidoMTLTexture *)[gfxDev newTextureWithDescriptor:depthDesc];
        assert(depthTex != nil && [depthTex storageMode] == MTLStorageModeMemoryless);

        KidoMTLTexture *viewTex = (KidoMTLTexture *)[resTex newTextureViewWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB];
        assert(viewTex != nil && [viewTex pixelFormat] == MTLPixelFormatRGBA8Unorm_sRGB);

        sd.minFilter = MTLSamplerMinMagFilterLinear;
        sd.magFilter = MTLSamplerMinMagFilterLinear;
        sd.mipFilter = MTLSamplerMipFilterLinear;
        KidoMTLSamplerState *samp = (KidoMTLSamplerState *)[gfxDev newSamplerStateWithDescriptor:sd];
        assert(samp != nil);

        dsd.depthCompareFunction = MTLCompareFunctionLess;
        dsd.depthWriteEnabled = YES;
        KidoMTLDepthStencilState *dsState = (KidoMTLDepthStencilState *)[gfxDev newDepthStencilStateWithDescriptor:dsd];
        assert(dsState != nil);

        MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];
        vd.attributes[0].format = MTLVertexFormatFloat3;
        vd.attributes[0].offset = 0;
        vd.attributes[0].bufferIndex = 0;
        vd.attributes[1].format = MTLVertexFormatFloat2;
        vd.attributes[1].offset = 12;
        vd.attributes[1].bufferIndex = 0;
        vd.layouts[0].stride = 20;
        vd.layouts[0].stepFunction = MTLVertexStepFunctionPerVertex;
        vd.layouts[0].stepRate = 1;

        rpd.vertexFunction = vfn;
        rpd.fragmentFunction = ffn;
        rpd.vertexDescriptor = vd;
        rpd.rasterSampleCount = 4;
        rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
        rpd.colorAttachments[0].blendingEnabled = YES;
        rpd.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
        rpd.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        rpd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        KidoMTLRenderPipelineState *pso = (KidoMTLRenderPipelineState *)[gfxDev newRenderPipelineStateWithDescriptor:rpd error:&err];
        assert(pso != nil && err == nil);

        /* 3. Dirty-state deduplication + command stream packing verification. */
        KidoMTLBuffer *vbuf = (KidoMTLBuffer *)[gfxDev newBufferWithLength:4096 options:MTLResourceStorageModeShared];
        KidoMTLBuffer *ibuf = (KidoMTLBuffer *)[gfxDev newBufferWithLength:4096 options:MTLResourceStorageModeShared];
        KidoMTLBuffer *indBuf = (KidoMTLBuffer *)[gfxDev newBufferWithLength:256 options:MTLResourceStorageModeShared];
        KidoMTLCommandQueue *gq = (KidoMTLCommandQueue *)[gfxDev newCommandQueue];
        KidoMTLCommandBuffer *cb = (KidoMTLCommandBuffer *)[gq commandBuffer];

        MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
        rp.colorAttachments[0].texture = msaaTex;
        rp.colorAttachments[0].resolveTexture = resTex;
        rp.colorAttachments[0].loadAction = MTLLoadActionClear;
        rp.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve;
        rp.colorAttachments[0].clearColor = MTLClearColorMake(0.1, 0.2, 0.3, 1.0);
        rp.depthAttachment.texture = depthTex;
        rp.depthAttachment.loadAction = MTLLoadActionClear;
        rp.depthAttachment.storeAction = MTLStoreActionDontCare;
        rp.depthAttachment.clearDepth = 1.0;

        KidoMTLRenderCommandEncoder *renc = (KidoMTLRenderCommandEncoder *)[cb renderCommandEncoderWithDescriptor:rp];
        assert(renc != nil);

        MTLViewport vp = { 0, 0, 128, 128, 0.0, 1.0 };
        MTLScissorRect sc = { 0, 0, 128, 128 };
        for (int i = 0; i < 10; i++) {
            /* Repeat identical state 10 times; dirty-state tracking must emit each ONLY ONCE. */
            [renc setRenderPipelineState:pso];
            [renc setDepthStencilState:dsState];
            [renc setViewport:vp];
            [renc setScissorRect:sc];
            [renc setCullMode:MTLCullModeBack];
            [renc setFrontFacingWinding:MTLWindingCounterClockwise];
            [renc setTriangleFillMode:MTLTriangleFillModeFill];
            [renc setDepthClipMode:MTLDepthClipModeClip];
            [renc setDepthBias:0.5f slopeScale:1.0f clamp:0.0f];
            [renc setStencilReferenceValue:7];
            [renc setBlendColorRed:1.0f green:0.5f blue:0.25f alpha:1.0f];
            [renc setVertexBuffer:vbuf offset:0 atIndex:0];
            [renc setFragmentTexture:resTex atIndex:0];
            [renc setFragmentSamplerState:samp atIndex:0];
        }
        /* Changing only the offset of an already-bound buffer must emit SET_VERTEX_BUFFER_OFFSET. */
        [renc setVertexBuffer:vbuf offset:64 atIndex:0];
        [renc setVertexBufferOffset:64 atIndex:0]; /* Duplicate offset elided. */
        float uData[4] = { 1, 2, 3, 4 };
        [renc setVertexBytes:uData length:sizeof(uData) atIndex:1];
        [renc setFragmentBytes:uData length:sizeof(uData) atIndex:0];
        [renc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [renc drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:6 indexType:MTLIndexTypeUInt16
                        indexBuffer:ibuf indexBufferOffset:0 instanceCount:2 baseVertex:0 baseInstance:0];
        [renc drawPrimitives:MTLPrimitiveTypeTriangle indirectBuffer:indBuf indirectBufferOffset:0];
        [renc drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexType:MTLIndexTypeUInt16
                        indexBuffer:ibuf indexBufferOffset:0 indirectBuffer:indBuf indirectBufferOffset:16];
        [renc endEncoding];

        /* Add compute texture/sampler + blit texture ops in the SAME command buffer. */
        KidoMTLComputeCommandEncoder *cenc = (KidoMTLComputeCommandEncoder *)[cb computeCommandEncoder];
        [cenc setTexture:resTex atIndex:0];
        [cenc setSamplerState:samp atIndex:0];
        [cenc endEncoding];

        KidoMTLBlitCommandEncoder *benc = (KidoMTLBlitCommandEncoder *)[cb blitCommandEncoder];
        [benc copyFromBuffer:vbuf sourceOffset:0 sourceBytesPerRow:512 sourceBytesPerImage:0
                  sourceSize:MTLSizeMake(128, 128, 1) toTexture:resTex destinationSlice:0 destinationLevel:0
           destinationOrigin:MTLOriginMake(0, 0, 0)];
        [benc copyFromTexture:resTex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                   sourceSize:MTLSizeMake(128, 128, 1) toBuffer:ibuf destinationOffset:0
       destinationBytesPerRow:512 destinationBytesPerImage:0];
        [benc copyFromTexture:resTex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                   sourceSize:MTLSizeMake(64, 64, 1) toTexture:viewTex destinationSlice:0 destinationLevel:0
            destinationOrigin:MTLOriginMake(0, 0, 0)];
        [benc generateMipmapsForTexture:resTex];
        [benc endEncoding];

        [cb commit];
        [cb waitUntilCompleted];
        assert([cb status] == MTLCommandBufferStatusCompleted);

        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_BEGIN_RENDER_PASS) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_RENDER_PIPELINE) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_DEPTH_STENCIL_STATE) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_VIEWPORT) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_SCISSOR_RECT) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_CULL_MODE) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_FRONT_FACING_WINDING) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_TRIANGLE_FILL_MODE) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_DEPTH_CLIP_MODE) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_DEPTH_BIAS) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_STENCIL_REF) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_BLEND_COLOR) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_VERTEX_BUFFER) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_VERTEX_BUFFER_OFFSET) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_VERTEX_BYTES) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_FRAGMENT_BYTES) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_FRAGMENT_TEXTURE) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_FRAGMENT_SAMPLER) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_DRAW_PRIMITIVES) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_DRAW_INDEXED_PRIMITIVES) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_DRAW_PRIMITIVES_INDIRECT) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_DRAW_INDEXED_PRIMITIVES_INDIRECT) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_COMPUTE_TEXTURE) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_SET_COMPUTE_SAMPLER) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_BLIT_COPY_TEXTURE_TO_TEXTURE) == 1);
        assert(countCmdOp(gMock.lastStream, gMock.lastStreamLen, KMTL_CMD_BLIT_GENERATE_MIPMAPS) == 1);

        /* 4. Chunked getBytes for > 8 MiB 4K texture automatically splits into <= 8 MiB strips. */
        MTLTextureDescriptor *bigDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:2048 height:1536 mipmapped:NO];
        bigDesc.storageMode = MTLStorageModeShared;
        KidoMTLTexture *bigTex = (KidoMTLTexture *)[gfxDev newTextureWithDescriptor:bigDesc];
        assert(bigTex != nil);
        size_t bigBytes = 2048u * 1536u * 4u; /* 12 MiB > 8 MiB KMTL_MAX_OUT_PAYLOAD */
        uint8_t *readBuf = (uint8_t *)calloc(1, bigBytes);
        assert(readBuf != NULL);
        gMock.getBytesCalls = 0;
        [bigTex getBytes:readBuf bytesPerRow:(2048 * 4) fromRegion:MTLRegionMake2D(0, 0, 2048, 1536) mipmapLevel:0];
        assert(gMock.getBytesCalls == 2);
        assert(readBuf[0] == 0);
        assert(readBuf[(1024u * 2048u * 4u)] == (uint8_t)(1024u & 0xFFu));
        free(readBuf);
        [bigTex release];

        /* 5. Same-CommandBuffer MTLSharedEvent signal-then-wait must NOT deadlock! */
        KidoMTLSharedEvent *ev1 = (KidoMTLSharedEvent *)[gfxDev newSharedEvent];
        KidoMTLCommandBuffer *evCb1 = (KidoMTLCommandBuffer *)[gq commandBuffer];
        [evCb1 encodeSignalEvent:ev1 value:1];
        [evCb1 encodeWaitForEvent:ev1 value:1];
        [evCb1 commit];
        [evCb1 waitUntilCompleted];
        assert([evCb1 status] == MTLCommandBufferStatusCompleted);
        assert(ev1.signaledValue == 1);
        [ev1 release];

        KidoMTLSharedEvent *ev2 = (KidoMTLSharedEvent *)[gfxDev newSharedEvent];
        WaiterThreadCtx wctx = { .event = ev2, .sawOne = NO };
        pthread_t th;
        assert(pthread_create(&th, NULL, sharedEventHelperThread, &wctx) == 0);

        uint32_t commitsBefore = gMock.commitCount;
        KidoMTLCommandBuffer *evCb2 = (KidoMTLCommandBuffer *)[gq commandBuffer];
        KidoMTLRenderCommandEncoder *ePre = (KidoMTLRenderCommandEncoder *)[evCb2 renderCommandEncoderWithDescriptor:rp];
        [ePre setRenderPipelineState:pso];
        [ePre drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [ePre endEncoding];
        [evCb2 encodeSignalEvent:ev2 value:1];
        [evCb2 encodeWaitForEvent:ev2 value:2];
        KidoMTLRenderCommandEncoder *ePost = (KidoMTLRenderCommandEncoder *)[evCb2 renderCommandEncoderWithDescriptor:rp];
        [ePost setRenderPipelineState:pso];
        [ePost drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
        [ePost endEncoding];
        [evCb2 encodeSignalEvent:ev2 value:3];
        [evCb2 commit];
        [evCb2 waitUntilCompleted];
        pthread_join(th, NULL);

        assert(wctx.sawOne == YES);
        assert([evCb2 status] == MTLCommandBufferStatusCompleted);
        assert(ev2.signaledValue == 3);
        assert(gMock.commitCount == commitsBefore + 2); /* Pre-wait slice + post-wait slice. */
        [ev2 release];

        /* 6. Empty sync CB elision + BAR4 atomic completion page fast path. */
        assert(gMock.mapCompletionCalls == 1); /* Only slot 0 advertises KMTL_FEAT_COMPLETION_PAGE. */
        KidoMTLCommandQueue *llq = (KidoMTLCommandQueue *)[gfxDev newCommandQueue];
        assert(llq != nil);
        uint32_t llSlotIdx = gMock.nextCompSlot - 1;
        struct kmtl_queue_completion *llSlot = &gMock.compPage[llSlotIdx];

        /* 6a. Empty CB on fresh queue (lastSubmittedSeq == 0): 0 COMMIT and 0 WAIT_QUEUE RPCs! */
        uint32_t c0 = gMock.commitCount;
        uint32_t w0 = gMock.waitQueueCount;
        KidoMTLCommandBuffer *emptyIdle = (KidoMTLCommandBuffer *)[llq commandBuffer];
        [emptyIdle commit];
        assert([emptyIdle status] == MTLCommandBufferStatusCompleted);
        [emptyIdle waitUntilCompleted];
        assert(gMock.commitCount == c0);
        assert(gMock.waitQueueCount == w0);

        /* 6b. Empty CB on fresh queue with scheduled+completed handlers still invokes both with 0 RPCs! */
        __block int schedFired = 0;
        __block int compFired = 0;
        KidoMTLCommandBuffer *emptyWithHandlers = (KidoMTLCommandBuffer *)[llq commandBuffer];
        [emptyWithHandlers addScheduledHandler:^(id c) { (void)c; __atomic_add_fetch(&schedFired, 1, __ATOMIC_RELAXED); }];
        [emptyWithHandlers addCompletedHandler:^(id c) { (void)c; __atomic_add_fetch(&compFired, 1, __ATOMIC_RELAXED); }];
        [emptyWithHandlers commit];
        [emptyWithHandlers waitUntilCompleted];
        assert([emptyWithHandlers status] == MTLCommandBufferStatusCompleted);
        assert(schedFired == 1 && compFired == 1);
        assert(gMock.commitCount == c0);
        assert(gMock.waitQueueCount == w0);

        /* 6c. Non-empty CB + async BAR4 completion spin wakeup (0 WAIT_QUEUE RPCs) + timing + status! */
        KidoMTLCommandBuffer *workCB = (KidoMTLCommandBuffer *)[llq commandBuffer];
        KidoMTLComputeCommandEncoder *wenc = (KidoMTLComputeCommandEncoder *)[workCB computeCommandEncoder];
        [wenc endEncoding];
        [workCB commit];
        assert(gMock.commitCount == c0 + 1);
        uint64_t workSeq = gMock.nextSeq;

        /* Unwaited status is Scheduled before host updates BAR4, then Completed with 0 WAIT_QUEUE RPCs! */
        assert([workCB status] == MTLCommandBufferStatusScheduled);
        AsyncCompCtx actx = {
            .slot = llSlot,
            .targetSeq = workSeq,
            .gpuStartNs = 1000000000ULL,
            .gpuEndNs   = 1000500000ULL,
            .ready = 0,
            .go = 0,
        };
        pthread_t cth;
        assert(pthread_create(&cth, NULL, asyncCompleteThread, &actx) == 0);
        while (!__atomic_load_n(&actx.ready, __ATOMIC_ACQUIRE)) {}
        __atomic_store_n(&actx.go, 1, __ATOMIC_RELEASE);
        [workCB waitUntilCompleted];
        pthread_join(cth, NULL);
        assert([workCB status] == MTLCommandBufferStatusCompleted);
        assert(gMock.waitQueueCount == w0); /* Zero WAIT_QUEUE RPCs! */
        assert([workCB GPUStartTime] == 1.0);
        assert([workCB GPUEndTime] > 1.0004 && [workCB GPUEndTime] < 1.0006);

        /* 6d. MLX pattern: empty sync CB after already-completed work completes with 0 COMMIT & 0 WAIT_QUEUE RPCs! */
        KidoMTLCommandBuffer *mlxSync = (KidoMTLCommandBuffer *)[llq commandBuffer];
        [mlxSync commit];
        assert([mlxSync status] == MTLCommandBufferStatusCompleted);
        [mlxSync waitUntilCompleted];
        assert(gMock.commitCount == c0 + 1);
        assert(gMock.waitQueueCount == w0);

        /* 6e. Unwaited status poll transitions Scheduled -> Completed directly from BAR4 with 0 WAIT_QUEUE RPCs! */
        KidoMTLCommandBuffer *pollCB = (KidoMTLCommandBuffer *)[llq commandBuffer];
        KidoMTLComputeCommandEncoder *penc = (KidoMTLComputeCommandEncoder *)[pollCB computeCommandEncoder];
        [penc endEncoding];
        [pollCB commit];
        uint64_t pollSeq = gMock.nextSeq;
        assert([pollCB status] == MTLCommandBufferStatusScheduled);
        __atomic_store_n(&llSlot->completed_seq, pollSeq, __ATOMIC_RELEASE);
        assert([pollCB status] == MTLCommandBufferStatusCompleted);
        [pollCB waitUntilCompleted];
        assert(gMock.waitQueueCount == w0);

        /* 6f. BAR4 GPU error triggers WAIT_QUEUE fallback to recover exact NSError message! */
        KidoMTLCommandBuffer *errCB = (KidoMTLCommandBuffer *)[llq commandBuffer];
        KidoMTLComputeCommandEncoder *eenc = (KidoMTLComputeCommandEncoder *)[errCB computeCommandEncoder];
        [eenc endEncoding];
        [errCB commit];
        uint64_t errSeq = gMock.nextSeq;
        gMock.failWaitWithGpuError = YES;
        __atomic_store_n(&llSlot->error_seq, errSeq, __ATOMIC_RELAXED);
        __atomic_store_n(&llSlot->last_error, KMTL_ERR_GPU, __ATOMIC_RELAXED);
        __atomic_store_n(&llSlot->completed_seq, errSeq, __ATOMIC_RELEASE);
        [errCB waitUntilCompleted];
        assert([errCB status] == MTLCommandBufferStatusError);
        assert([errCB error] != nil);
        assert(gMock.waitQueueCount == w0 + 1);
        gMock.failWaitWithGpuError = NO;

        /* 6g. Legacy queue without KMTL_FEAT_COMPLETION_PAGE cleanly falls back to WAIT_QUEUE! */
        KidoMTLCommandQueue *legacyQ = (KidoMTLCommandQueue *)[computeDev newCommandQueue];
        KidoMTLCommandBuffer *legacyCB = (KidoMTLCommandBuffer *)[legacyQ commandBuffer];
        KidoMTLComputeCommandEncoder *lenc = (KidoMTLComputeCommandEncoder *)[legacyCB computeCommandEncoder];
        [lenc endEncoding];
        uint32_t wl0 = gMock.waitQueueCount;
        [legacyCB commit];
        [legacyCB waitUntilCompleted];
        assert([legacyCB status] == MTLCommandBufferStatusCompleted);
        assert(gMock.waitQueueCount == wl0 + 1);
        [legacyQ release];

        /* 6h. MLX pattern: empty CB with encodeSignalEvent elides host COMMIT RPC and signals cleanly! */
        KidoMTLCommandQueue *evQ = (KidoMTLCommandQueue *)[gfxDev newCommandQueue];
        assert(evQ != nil);
        uint32_t evSlotIdx = gMock.nextCompSlot - 1;
        struct kmtl_queue_completion *evSlot = &gMock.compPage[evSlotIdx];
        KidoMTLSharedEvent *shEv = (KidoMTLSharedEvent *)[gfxDev newSharedEvent];
        assert(shEv != nil);
        uint32_t cEv0 = gMock.commitCount;
        uint32_t wEv0 = gMock.waitQueueCount;
        /* First: signal event on idle queue -> 0 COMMIT RPCs, 0 WAIT_QUEUE RPCs! */
        KidoMTLCommandBuffer *sigIdleCB = (KidoMTLCommandBuffer *)[evQ commandBuffer];
        [sigIdleCB encodeSignalEvent:shEv value:1];
        [sigIdleCB commit];
        [sigIdleCB waitUntilCompleted];
        assert(gMock.commitCount == cEv0);
        assert(gMock.waitQueueCount == wEv0);
        assert([shEv signaledValue] == 1);
        assert([sigIdleCB status] == MTLCommandBufferStatusCompleted);

        /* Second: real work CB followed by empty encodeSignalEvent CB -> only 1 COMMIT RPC total! */
        KidoMTLCommandBuffer *workEvCB = (KidoMTLCommandBuffer *)[evQ commandBuffer];
        KidoMTLComputeCommandEncoder *evWenc = (KidoMTLComputeCommandEncoder *)[workEvCB computeCommandEncoder];
        [evWenc endEncoding];
        [workEvCB commit];
        uint64_t workEvSeq = gMock.nextSeq;
        assert(gMock.commitCount == cEv0 + 1);

        KidoMTLCommandBuffer *sigAfterCB = (KidoMTLCommandBuffer *)[evQ commandBuffer];
        [sigAfterCB encodeSignalEvent:shEv value:2];
        [sigAfterCB commit];
        assert(gMock.commitCount == cEv0 + 1); /* Elided empty signal-only CB! */
        __atomic_store_n(&evSlot->completed_seq, workEvSeq, __ATOMIC_RELEASE);
        [sigAfterCB waitUntilCompleted];
        assert(gMock.commitCount == cEv0 + 1);
        assert(gMock.waitQueueCount == wEv0);
        assert([shEv signaledValue] == 2);
        assert([sigAfterCB status] == MTLCommandBufferStatusCompleted);
        [shEv release];
        [evQ release];

        [llq release];

        /* 7. Cross-Process IOSurface & Raw Input SPI on KidoMTLDevice. */
        assert([gfxDev kidoSupportsIOSurface]);
        assert([gfxDev kidoSupportsInput]);
        assert(![computeDev kidoSupportsIOSurface]);
        assert(![computeDev kidoSupportsInput]);

        kmtl_iosurf_abi_t surfA;
        memset(&surfA, 0, sizeof(surfA));
        surfA.magic = KMTL_IOSURF_MAGIC;
        surfA.version = KMTL_IOSURF_VER;
        surfA.width = 64u;
        surfA.height = 64u;
        surfA.pixel_format = 0x42475241u;
        surfA.bytes_per_row = 256u;
        surfA.bytes_per_elem = 4u;

        MTLTextureDescriptor *ioTD = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                        width:64
                                                                                       height:64
                                                                                    mipmapped:NO];
        assert([computeDev newTextureWithDescriptor:ioTD iosurface:&surfA plane:0] == nil);
        KidoMTLTexture *ioTexA = [gfxDev newTextureWithDescriptor:ioTD iosurface:&surfA plane:0];
        assert(ioTexA != nil);
        assert(surfA.has_token == 1u);
        assert([ioTexA iosurface] == &surfA && [ioTexA iosurfacePlane] == 0);

        kmtl_iosurf_abi_t surfB = surfA;
        KidoMTLTexture *ioTexB = [gfxDev newTextureWithDescriptor:ioTD iosurface:&surfB plane:0];
        assert(ioTexB != nil && [ioTexB kidoHandle] != [ioTexA kidoHandle]);
        assert([ioTexB iosurface] == &surfB);

        uint8_t badTok[KMTL_IOSURFACE_TOKEN_LEN] = { 0xFFu };
        assert([gfxDev kidoImportIOSurfaceToken:badTok usage:MTLTextureUsageShaderRead outInfo:NULL] == nil);
        [ioTexB release];
        [ioTexA release];

        kmtl_input_event_t inEvs[4];
        kmtl_input_poll_resp_t inResp;
        memset(&inResp, 0, sizeof(inResp));
        assert([gfxDev kidoPollInputEvents:inEvs maxCount:4 outResp:&inResp]);
        assert(inResp.caps.tier == KMTL_INPUT_TIER_RAW_HID && inResp.caps.source_max_hz == 0u);
        assert(inResp.count == 2u && inResp.pending == 0u);
        assert(inEvs[0].type == KMTL_IN_EV_KEY_DOWN && inEvs[0].code == 12u);
        assert(inEvs[1].type == KMTL_IN_EV_PTR_MOVE && inEvs[1].dx_q16 == 65536);

        /* 8. Architecture name mapping (native Apple Silicon vs Vulkan/WebGPU)
         *    and MTLLanguageVersion4_1 enum + wire forwarding. */
        {
            struct kmtl_device_info di;
            memset(&di, 0, sizeof(di));
            const uint64_t famA7 = KMTL_FAM_APPLE1 | KMTL_FAM_APPLE7 | KMTL_FAM_COMMON3 | KMTL_FAM_MAC2;
            const uint64_t famA8 = famA7 | KMTL_FAM_APPLE8;
            const uint64_t famA9 = famA8 | KMTL_FAM_APPLE9 | KMTL_FAM_METAL3;
            const uint64_t famA10 = famA9 | KMTL_FAM_APPLE10 | KMTL_FAM_METAL4;
            const uint32_t nativeFlags = KMTL_FEAT_UNIFIED_MEMORY | KMTL_FEAT_NATIVE_METALLIB;

            /* Native desktop Apple Silicon pass-through maps to g13..g18 + g/s/d. */
            di.flags = nativeFlags;
            di.gpu_family_mask = famA7;
            strlcpy(di.name, "Apple M1", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"applegpu_g13g"]);

            di.gpu_family_mask = famA8;
            strlcpy(di.name, "Apple M2 Pro", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"applegpu_g14s"]);

            di.gpu_family_mask = famA9;
            strlcpy(di.name, "Apple M3", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"applegpu_g15g"]);
            strlcpy(di.name, "Apple M4 Max", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"applegpu_g16s"]);

            di.gpu_family_mask = famA10;
            strlcpy(di.name, "Apple M5", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"applegpu_g17g"]);
            strlcpy(di.name, "Apple M5 Pro", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"applegpu_g17s"]);
            strlcpy(di.name, "Apple M5 Ultra", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"applegpu_g17d"]);
            strlcpy(di.name, "Apple M6", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"applegpu_g18g"]);
            strlcpy(di.name, "Apple M6 Pro", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"applegpu_g18s"]);
            strlcpy(di.name, "Apple M6 Ultra", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"applegpu_g18d"]);

            /* Generic desktop fallback with KMTL_FAM_MAC2 reports desktop 'g', not mobile 'p'. */
            strlcpy(di.name, "Apple Silicon GPU", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"applegpu_g17g"]);

            /* Capability masking caps chip generation to gpu_family_mask ceiling (NAX off). */
            di.gpu_family_mask = famA9;
            strlcpy(di.name, "Apple M5 Pro", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"applegpu_g16s"]);

            /* Mobile Apple A-series and non-Mac2 Apple10 stay on mobile 'p' (NAX off on G17). */
            di.gpu_family_mask = KMTL_FAM_APPLE10 | KMTL_FAM_COMMON3 | KMTL_FAM_METAL4;
            strlcpy(di.name, "Apple A18 Pro", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"applegpu_g17p"]);

            /* Non-pass-through backends (Vulkan, WebGPU, air2, or missing native metallib)
             * MUST NEVER report a NAX-enabled desktop G17/G18 architecture. */
            di.flags = nativeFlags;
            di.gpu_family_mask = KMTL_FAM_COMMON1 | KMTL_FAM_COMMON2 | KMTL_FAM_COMMON3 | KMTL_FAM_METAL3;
            strlcpy(di.name, "Generic GPU (Vulkan)", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"kido_vulkan_gpu"]);

            strlcpy(di.name, "kido WebGPU Virtual Metal GPU", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"kido_vulkan_gpu"]);

            /* Translated backend name stays kido_vulkan_gpu even if Apple family bits are set. */
            di.gpu_family_mask = famA10;
            strlcpy(di.name, "Apple M5 (Vulkan)", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"kido_vulkan_gpu"]);
            strlcpy(di.name, "Apple M6 (Honeykrisp) (Vulkan)", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"kido_vulkan_gpu"]);

            /* Missing KMTL_FEAT_NATIVE_METALLIB stays strictly NAX-off ('g17p'). */
            di.flags = KMTL_FEAT_UNIFIED_MEMORY;
            di.gpu_family_mask = famA10;
            strlcpy(di.name, "Apple M5 Pro", sizeof(di.name));
            assert([KidoMTLArchitectureNameForDeviceInfo(&di) isEqualToString:@"applegpu_g17p"]);

            /* NULL info safety and KidoMTLDevice.architecture property plumbing. */
            assert([KidoMTLArchitectureNameForDeviceInfo(NULL) isEqualToString:@"kido_vulkan_gpu"]);
            di.flags = nativeFlags;
            di.gpu_family_mask = famA10;
            strlcpy(di.name, "Apple M5 Pro", sizeof(di.name));
            KidoMTLDevice *nativeDev = [[KidoMTLDevice alloc] initWithConnect:MACH_PORT_NULL info:&di];
            assert(nativeDev != nil);
            assert([[nativeDev architecture].name isEqualToString:@"applegpu_g17s"]);
            [nativeDev release];

            /* MTLLanguageVersion4_1 enum value, MTLCompileOptions copy, and RPC wire forwarding. */
            assert((NSUInteger)MTLLanguageVersion4_1 == (((NSUInteger)4u << 16) | 1u));
            MTLCompileOptions *opts41 = [[MTLCompileOptions alloc] init];
            opts41.languageVersion = MTLLanguageVersion4_1;
            assert(opts41.languageVersion == MTLLanguageVersion4_1);
            MTLCompileOptions *opts41Copy = [opts41 copy];
            assert(opts41Copy.languageVersion == MTLLanguageVersion4_1);
            NSError *lib41Err = nil;
            gMock.lastLanguageVersion = 0;
            id lib41 = [gfxDev newLibraryWithSource:@"kernel void k() {}" options:opts41Copy error:&lib41Err];
            assert(lib41 != nil && lib41Err == nil);
            assert(gMock.lastLanguageVersion == (uint32_t)MTLLanguageVersion4_1);
            [lib41 release];
            [opts41Copy release];
            [opts41 release];
        }

        [gq release];
        [indBuf release];
        [ibuf release];
        [vbuf release];
        [pso release];
        [dsState release];
        [samp release];
        [viewTex release];
        [depthTex release];
        [resTex release];
        [msaaTex release];
        [ffn release];
        [vfn release];
        [lib release];
        [devs release];

        free(gMock.lastStream);
        gMock.lastStream = NULL;
        KidoMetalResetRegistryForTesting();
        KidoMetalSetTransportOpsForTesting(NULL);
        pthread_mutex_destroy(&gMock.lock);
    }
    printf("KidoMetalGraphicsTest: ok\n");
    return 0;
}
