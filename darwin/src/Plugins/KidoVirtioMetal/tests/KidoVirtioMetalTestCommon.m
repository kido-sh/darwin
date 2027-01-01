/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMetalTestCommon.h"
#import "KidoVirtioMTLChunkHash.h"

int gBaseLibSourceCalls = 0;
int gBaseLibDataCalls = 0;

@implementation MockMTLFunction
- (instancetype)initWithName:(NSString *)name bitcode:(NSData *)bitcode
{
    return [self initWithName:name bitcode:bitcode functionType:0u];
}
- (instancetype)initWithName:(NSString *)name bitcode:(NSData *)bitcode functionType:(NSUInteger)ft
{
    self = [super init];
    if (!self) return nil;
    _name = [name copy];
    _bitcode = [bitcode copy];
    _functionType = ft;
    return self;
}
- (void)dealloc
{
    KVM_RELEASE(_name);
    KVM_RELEASE(_bitcode);
    KVM_SUPER_DEALLOC();
}
- (NSString *)name { return _name; }
- (NSData *)bitcodeData { return _bitcode; }
- (NSUInteger)functionType { return _functionType; }
@end

@implementation MockLinkedFunctions
- (void)dealloc
{
    KVM_RELEASE(_functions);
    KVM_RELEASE(_privateFunctions);
    KVM_RELEASE(_binaryFunctions);
    KVM_RELEASE(_groups);
    KVM_SUPER_DEALLOC();
}
@end

@implementation MockMTLLibrary
- (instancetype)initWithAIR:(NSData *)air
{
    self = [super init];
    if (!self) return nil;
    _airBytes = [air copy];
    return self;
}
- (void)dealloc
{
    KVM_RELEASE(_airBytes);
    KVM_SUPER_DEALLOC();
}
- (id)newFunctionWithName:(NSString *)name
{
    return [[MockMTLFunction alloc] initWithName:name bitcode:_airBytes];
}
@end

@implementation KidoVirtioMTLBaseDevice
- (id)newLibraryWithSource:(NSString *)source options:(id)options error:(NSError **)error
{
    (void)source; (void)options; (void)error;
    gBaseLibSourceCalls++;
    static const uint8_t kSampleAIR[] = { 'B', 'C', 0xC0u, 0xDEu, 0x21u, 0x0Cu, 0x00u, 0x00u, 0xAAu, 0xBBu, 0xCCu, 0xDDu };
    NSData *air = [NSData dataWithBytes:kSampleAIR length:sizeof(kSampleAIR)];
    return [[MockMTLLibrary alloc] initWithAIR:air];
}
- (id)newLibraryWithData:(dispatch_data_t)data error:(NSError **)error
{
    (void)data; (void)error;
    gBaseLibDataCalls++;
    static const uint8_t kSampleMTLB[] = { 'M', 'T', 'L', 'B', 0x01u, 0x00u, 0x02u, 0x00u };
    NSData *air = [NSData dataWithBytes:kSampleMTLB length:sizeof(kSampleMTLB)];
    return [[MockMTLLibrary alloc] initWithAIR:air];
}
@end

@implementation MockTexDesc
- (instancetype)init
{
    self = [super init];
    if (!self) return nil;
    _swizzle = KvmIdentitySwizzle();
    return self;
}
@end

@implementation MockHeapDesc @end
@implementation MockSamplerDesc @end
@implementation MockStencilDesc @end

@implementation MockDepthStencilDesc
- (void)dealloc
{
    KVM_RELEASE(_frontFaceStencil);
    KVM_RELEASE(_backFaceStencil);
    KVM_SUPER_DEALLOC();
}
@end

@implementation MockColorAttachDesc @end
@implementation MockVertexAttrDesc @end
@implementation MockVertexLayoutDesc @end

@implementation MockVertexDesc
- (instancetype)init
{
    self = [super init];
    if (!self) return nil;
    _attributes = [[NSMutableArray alloc] init];
    _layouts = [[NSMutableArray alloc] init];
    for (int i = 0; i < 31; i++) {
        MockVertexAttrDesc *a = [[MockVertexAttrDesc alloc] init];
        MockVertexLayoutDesc *l = [[MockVertexLayoutDesc alloc] init];
        [_attributes addObject:a];
        [_layouts addObject:l];
        KVM_RELEASE(a);
        KVM_RELEASE(l);
    }
    return self;
}
- (void)dealloc { KVM_RELEASE(_attributes); KVM_RELEASE(_layouts); KVM_SUPER_DEALLOC(); }
@end

@implementation MockRenderPipelineDesc
- (instancetype)init
{
    self = [super init];
    if (!self) return nil;
    _rasterSampleCount = 1;
    _rasterizationEnabled = YES;
    _colorAttachments = [[NSMutableArray alloc] init];
    for (int i = 0; i < 8; i++) {
        MockColorAttachDesc *c = [[MockColorAttachDesc alloc] init];
        c.writeMask = 0xFu;
        [_colorAttachments addObject:c];
        KVM_RELEASE(c);
    }
    return self;
}
- (void)dealloc
{
    KVM_RELEASE(_vertexFunction);
    KVM_RELEASE(_fragmentFunction);
    KVM_RELEASE(_vertexLinkedFunctions);
    KVM_RELEASE(_fragmentLinkedFunctions);
    KVM_RELEASE(_vertexDescriptor);
    KVM_RELEASE(_colorAttachments);
    KVM_RELEASE(_binaryArchives);
    KVM_RELEASE(_label);
    KVM_SUPER_DEALLOC();
}
@end

@implementation MockRPColorAttach
- (void)dealloc { KVM_RELEASE(_texture); KVM_RELEASE(_resolveTexture); KVM_SUPER_DEALLOC(); }
@end

@implementation MockRPDepthAttach
- (void)dealloc { KVM_RELEASE(_texture); KVM_RELEASE(_resolveTexture); KVM_SUPER_DEALLOC(); }
@end

@implementation MockRPStencilAttach
- (void)dealloc { KVM_RELEASE(_texture); KVM_RELEASE(_resolveTexture); KVM_SUPER_DEALLOC(); }
@end

@implementation MockComputePassDesc @end

@implementation MockRenderPassDesc
- (instancetype)init
{
    self = [super init];
    if (!self) return nil;
    _colorAttachments = [[NSMutableArray alloc] init];
    for (int i = 0; i < 8; i++) {
        MockRPColorAttach *c = [[MockRPColorAttach alloc] init];
        [_colorAttachments addObject:c];
        KVM_RELEASE(c);
    }
    _depthAttachment = [[MockRPDepthAttach alloc] init];
    _stencilAttachment = [[MockRPStencilAttach alloc] init];
    _defaultRasterSampleCount = 1;
    return self;
}
- (void)dealloc
{
    KVM_RELEASE(_colorAttachments);
    KVM_RELEASE(_depthAttachment);
    KVM_RELEASE(_stencilAttachment);
    KVM_RELEASE(_visibilityResultBuffer);
    KVM_SUPER_DEALLOC();
}
@end

/* --- Mock VirtioMetal transport backend --- */

static kern_return_t
MockOpenService(void *ctx, io_service_t service, uint32_t type, io_connect_t *outConn)
{
    (void)service;
    MockBackend *b = (MockBackend *)ctx;
    assert(type == KMTL_UC_TYPE_DEFAULT);
    __atomic_fetch_add(&b->openCount, 1u, __ATOMIC_SEQ_CST);
    *outConn = (io_connect_t)0x1234u;
    return KERN_SUCCESS;
}

static void
MockCloseConnect(void *ctx, io_connect_t conn)
{
    MockBackend *b = (MockBackend *)ctx;
    assert(conn == (io_connect_t)0x1234u);
    __atomic_fetch_add(&b->closeCount, 1u, __ATOMIC_SEQ_CST);
}

static kern_return_t
MockMapBuffer(void *ctx, io_connect_t conn, uint64_t handle, void **outAddr, size_t *outSize)
{
    (void)conn;
    MockBackend *b = (MockBackend *)ctx;
    assert(handle != 0);
    b->mapBufCount++;
    *outAddr = b->shmPool;
    *outSize = 4096u;
    return KERN_SUCCESS;
}

static void
MockUnmapBuffer(void *ctx, io_connect_t conn, uint64_t handle)
{
    (void)conn;
    MockBackend *b = (MockBackend *)ctx;
    assert(handle != 0);
    b->unmapBufCount++;
}

static kern_return_t
MockMapCompletion(void *ctx, io_connect_t conn, void **outAddr, size_t *outSize, uint32_t *outSlots)
{
    (void)conn;
    MockBackend *b = (MockBackend *)ctx;
    *outAddr = b->compSlots;
    *outSize = sizeof(b->compSlots);
    *outSlots = 4u;
    return KERN_SUCCESS;
}

static BOOL
MockIOSurfaceLookup(void *ctx, void *iosurface, NSUInteger plane,
                    uint8_t outToken[KMTL_IOSURFACE_TOKEN_LEN])
{
    (void)ctx;
    MockIOSurface *s = (MockIOSurface *)iosurface;
    if (plane >= 4u)
        return NO;
    if (plane == 0u) {
        if (!s->hasToken && !s->planeHasToken[0])
            return NO;
        memcpy(outToken, s->planeHasToken[0] ? s->planeTokens[0] : s->token, KMTL_IOSURFACE_TOKEN_LEN);
        return YES;
    }
    if (!s->planeHasToken[plane])
        return NO;
    memcpy(outToken, s->planeTokens[plane], KMTL_IOSURFACE_TOKEN_LEN);
    return YES;
}

static BOOL
MockIOSurfaceStore(void *ctx, void *iosurface, NSUInteger plane,
                   const uint8_t token[KMTL_IOSURFACE_TOKEN_LEN])
{
    (void)ctx;
    MockIOSurface *s = (MockIOSurface *)iosurface;
    if (plane >= 4u)
        return NO;
    memcpy(s->planeTokens[plane], token, KMTL_IOSURFACE_TOKEN_LEN);
    s->planeHasToken[plane] = YES;
    if (plane == 0u) {
        memcpy(s->token, token, KMTL_IOSURFACE_TOKEN_LEN);
        s->hasToken = YES;
    }
    return YES;
}

static BOOL
MockIOSurfaceMeta(void *ctx, void *iosurface, NSUInteger plane,
                  uint32_t *outWidth, uint32_t *outHeight,
                  uint32_t *outBpr, uint32_t *outFourCC)
{
    (void)ctx;
    MockIOSurface *s = (MockIOSurface *)iosurface;
    if (outWidth) *outWidth = s->width;
    if (outHeight) *outHeight = s->height;
    if (outBpr) *outBpr = (plane < 4u && s->planeBpr[plane]) ? s->planeBpr[plane] : s->bpr;
    if (outFourCC) *outFourCC = s->fourcc;
    return YES;
}

static void *
MockIOSurfaceLockBase(void *ctx, void *iosurface, NSUInteger plane, BOOL readOnly,
                      uint32_t *outBytesPerRow, size_t *outAllocSize)
{
    MockBackend *b = (MockBackend *)ctx;
    if (b && readOnly)
        b->lockBaseReadOnlyCount++;
    MockIOSurface *s = (MockIOSurface *)iosurface;
    if (outBytesPerRow)
        *outBytesPerRow = (plane < 4u && s->planeBpr[plane]) ? s->planeBpr[plane] : s->bpr;
    if (outAllocSize)
        *outAllocSize = (plane < 4u && s->planeAllocSize[plane]) ? s->planeAllocSize[plane] : s->allocSize;
    if (plane < 4u && s->planePixels[plane])
        return s->planePixels[plane];
    return s->pixels;
}

static void
MockIOSurfaceUnlock(void *ctx, void *iosurface, BOOL readOnly)
{
    (void)ctx;
    MockIOSurface *s = (MockIOSurface *)iosurface;
    if (!readOnly && s && s->bumpSeedOnWriteUnlock)
        s->seed++;
}

static uint32_t
MockIOSurfaceGetSeed(void *ctx, void *iosurface)
{
    (void)ctx;
    MockIOSurface *s = (MockIOSurface *)iosurface;
    return s->seed;
}

static BOOL
MockIOSurfaceLookupSyncedSeed(void *ctx, void *iosurface, NSUInteger plane, uint32_t *outSeed)
{
    (void)ctx;
    MockIOSurface *s = (MockIOSurface *)iosurface;
    if (plane >= 4u)
        return NO;
    if (plane == 0u) {
        if (!s->hasSyncedSeed && !s->planeHasSyncedSeed[0])
            return NO;
        *outSeed = s->planeHasSyncedSeed[0] ? s->planeSyncedSeed[0] : s->syncedSeed;
        return YES;
    }
    if (!s->planeHasSyncedSeed[plane])
        return NO;
    *outSeed = s->planeSyncedSeed[plane];
    return YES;
}

static BOOL
MockIOSurfaceStoreSyncedSeed(void *ctx, void *iosurface, NSUInteger plane, uint32_t seed)
{
    (void)ctx;
    MockIOSurface *s = (MockIOSurface *)iosurface;
    if (plane >= 4u)
        return NO;
    s->planeHasSyncedSeed[plane] = YES;
    s->planeSyncedSeed[plane] = seed;
    if (plane == 0u) {
        s->hasSyncedSeed = YES;
        s->syncedSeed = seed;
    }
    return YES;
}

static BOOL
MockIOSurfaceNeedsCPUReadback(void *ctx, void *iosurface)
{
    (void)ctx;
    MockIOSurface *s = (MockIOSurface *)iosurface;
    return s ? s->needsCPUReadback : NO;
}

static size_t
MockIOSurfaceGetPlaneCount(void *ctx, void *iosurface)
{
    (void)ctx;
    MockIOSurface *s = (MockIOSurface *)iosurface;
    return s ? s->planeCount : 0u;
}

static BOOL
MockIOSurfaceLookupSyncState(void *ctx, void *iosurface, NSUInteger plane,
                             KvmIOSurfaceSyncState *outState)
{
    (void)ctx;
    MockIOSurface *s = (MockIOSurface *)iosurface;
    if (!s || !outState || plane >= 4u || !s->planeHasSyncState[plane])
        return NO;
    *outState = s->planeSyncState[plane];
    return YES;
}

static BOOL
MockIOSurfaceStoreSyncState(void *ctx, void *iosurface, NSUInteger plane,
                            const KvmIOSurfaceSyncState *state)
{
    (void)ctx;
    MockIOSurface *s = (MockIOSurface *)iosurface;
    if (!s || !state || plane >= 4u)
        return NO;
    s->planeHasSyncState[plane] = YES;
    s->planeSyncState[plane] = *state;
    return YES;
}

static BOOL
MockIOSurfaceIsDisplayable(void *ctx, void *iosurface)
{
    (void)ctx;
    MockIOSurface *s = (MockIOSurface *)iosurface;
    return s ? s->isDisplayable : NO;
}

static BOOL
MockIOSurfaceIsDMACandidateName(void *ctx, void *iosurface)
{
    (void)ctx;
    MockIOSurface *s = (MockIOSurface *)iosurface;
    return s ? s->isDMACandidateName : NO;
}

static uint32_t
MockIOSurfaceGetID(void *ctx, void *iosurface)
{
    (void)ctx;
    MockIOSurface *s = (MockIOSurface *)iosurface;
    if (s && s->zeroSurfaceID)
        return 0u;
    return (s && s->surfaceID) ? s->surfaceID : 1u;
}

static BOOL
MockProbeIOSurfacePageOff(void *ctx, io_connect_t conn)
{
    MockBackend *b = (MockBackend *)ctx;
    (void)conn;
    return b ? b->enableKernelPageOff : NO;
}

static kern_return_t
MockMarkIOSurfaceDirty(void *ctx, io_connect_t conn,
                       const struct kmtl_iosurface_dirty_req *req,
                       uint32_t *outNewSeed, uint64_t *outGen)
{
    MockBackend *b = (MockBackend *)ctx;
    (void)conn;
    if (!b || !b->enableKernelPageOff || !req)
        return kIOReturnUnsupported;
    b->markDirtyCount++;
    b->lastDirtyReq = *req;
    if (b->failMarkDirty)
        return kIOReturnNoResources;
    b->nextPageOffSeed++;
    b->nextPageOffGen++;
    if (outNewSeed) *outNewSeed = b->nextPageOffSeed;
    if (outGen) *outGen = b->nextPageOffGen;
    return KERN_SUCCESS;
}

static kern_return_t
MockRPC(void *ctx, io_connect_t conn, const struct kmtl_uc_call *call, struct kmtl_resp_hdr *resp)
{
    (void)conn;
    MockBackend *b = (MockBackend *)ctx;
    assert(call->req.magic == KMTL_MAGIC);
    assert(call->req.version == KMTL_PROTO_VERSION);

    memset(resp, 0, sizeof(*resp));
    resp->status = KMTL_OK;

    const uint8_t *inBuf = (const uint8_t *)(uintptr_t)call->in_ptr;
    uint8_t *outBuf = (uint8_t *)(uintptr_t)call->out_ptr;

    switch (call->req.opcode) {
    case KMTL_OP_GET_DEVICE_INFO: {
        struct kmtl_device_info info;
        memset(&info, 0, sizeof(info));
        strlcpy(info.name,
                b->appendVulkanSuffixToName ? "Kido Virtual Test GPU (Vulkan)" : "Kido Virtual Test GPU",
                sizeof(info.name));
        info.registry_id = 0xCAFE0001ULL;
        info.max_buffer_length = 256ULL * 1024ULL * 1024ULL;
        info.recommended_max_working_set_size = 2ULL * 1024ULL * 1024ULL * 1024ULL;
        info.shm_aperture_bytes = 64ULL * 1024ULL * 1024ULL;
        info.gpu_family_mask = b->overrideFamilyMask
            ? b->overrideFamilyMask
            : (KMTL_FAM_APPLE7 | KMTL_FAM_MAC2 | KMTL_FAM_COMMON1 | KMTL_FAM_COMMON2 | KMTL_FAM_COMMON3 | KMTL_FAM_METAL3);
        info.max_threads_per_threadgroup[0] = 1024u;
        info.max_threads_per_threadgroup[1] = 1024u;
        info.max_threads_per_threadgroup[2] = 64u;
        info.max_threadgroup_memory_length = 32768u;
        info.host_page_size = 16384u;
        info.flags = KMTL_FEAT_UNIFIED_MEMORY | KMTL_FEAT_NATIVE_METALLIB |
                     KMTL_FEAT_GRAPHICS |
                     (b->disableCompletionPageFeat ? 0u : KMTL_FEAT_COMPLETION_PAGE) |
                     KMTL_FEAT_DISPLAY | KMTL_FEAT_SHARED_OVERFLOW |
                     (b->disableIOSurfaceFeat ? 0u : KMTL_FEAT_IOSURFACE) |
                     (b->enableGuestDmabufFeat ? KMTL_FEAT_GUEST_DMABUF : 0u) |
                     (b->enableGPUAddressFeat ? KMTL_FEAT_GPU_ADDRESS : 0u);
        assert(call->out_cap >= sizeof(info));
        memcpy(outBuf, &info, sizeof(info));
        resp->extra_len = sizeof(info);
        break;
    }
    case KMTL_OP_CREATE_LIBRARY_DATA:
        assert(inBuf != NULL && call->in_len >= 8u);
        assert(inBuf[0] == 'M' && inBuf[1] == 'T' && inBuf[2] == 'L' && inBuf[3] == 'B');
        if (call->in_len >= 92u) {
            uint32_t fnCnt = 0u;
            memcpy(&fnCnt, inBuf + 88u, 4u);
            b->lastLibFnCount = fnCnt;
        }
        b->createLibDataCount++;
        resp->handle = ++b->nextHandle;
        break;
    case KMTL_OP_CREATE_FUNCTION: {
        assert(inBuf != NULL && call->in_len >= sizeof(struct kmtl_function_req));
        struct kmtl_function_req fr;
        memcpy(&fr, inBuf, sizeof(fr));
        assert(fr.name_len > 0);
        b->createFnCount++;
        resp->handle = ++b->nextHandle;
        break;
    }
    case KMTL_OP_CREATE_COMPUTE_PIPELINE:
        assert(call->req.handle != 0);
        b->createComputePsoCount++;
        resp->handle = ++b->nextHandle;
        resp->arg0 = (32ULL << 32) | 1024ULL;
        resp->arg1 = 1024ULL;
        break;
    case KMTL_OP_CREATE_RENDER_PIPELINE: {
        assert(inBuf != NULL && call->in_len >= sizeof(struct kmtl_render_pipeline_desc));
        struct kmtl_render_pipeline_desc rp;
        memcpy(&rp, inBuf, sizeof(rp));
        assert(rp.vertex_fn_handle != 0);
        assert(rp.fragment_fn_handle != 0);
        if (!b->allowFlexibleRenderPipeline) {
            assert(rp.num_vertex_attrs == 1u);
            assert(rp.num_vertex_layouts == 1u);
            assert(rp.color_attachments[0].pixel_format == 80u);
            assert(rp.color_attachments[0].blending_enabled == 1u);
        } else {
            assert(rp.color_attachments[0].pixel_format != 0u);
        }
        b->createRenderPsoCount++;
        resp->handle = ++b->nextHandle;
        break;
    }
    case KMTL_OP_CREATE_BUFFER: {
        if (b->rejectCreateBufferOutCap && call->out_cap != 0u) {
            return kIOReturnBadArgument;
        }
        if (b->failNextCreateBuffer) {
            b->failNextCreateBuffer = NO;
            resp->status = KMTL_ERR_NOSPC;
            break;
        }
        b->createBufCount++;
        resp->handle = ++b->nextHandle;
        uint32_t sm = (uint32_t)((call->req.arg1 & KMTL_RESOURCE_STORAGE_MODE_MASK) >> KMTL_RESOURCE_STORAGE_MODE_SHIFT);
        resp->arg0 = (sm == KMTL_STORAGE_MODE_PRIVATE || b->forceOverflowSharedBuffers)
            ? KMTL_SHM_OFFSET_NONE
            : 0ULL;
        resp->arg1 = call->req.arg0 > 4096ULL ? call->req.arg0 : 4096ULL;
        if (b->enableGPUAddressFeat && outBuf != NULL &&
            call->out_cap >= sizeof(struct kmtl_gpu_address_resp)) {
            if (b->nextHostGuestVA < 0x800000000000ULL)
                b->nextHostGuestVA = 0x800000000000ULL;
            struct kmtl_gpu_address_resp va;
            memset(&va, 0, sizeof(va));
            va.guest_va = b->nextHostGuestVA;
            b->nextHostGuestVA += ((call->req.arg0 + 4095ULL) & ~4095ULL) + 4096ULL;
            memcpy(outBuf, &va, sizeof(va));
            resp->extra_len = (uint32_t)sizeof(va);
        }
        break;
    }
    case KMTL_OP_DESTROY_BUFFER:
        __atomic_fetch_add(&b->destroyBufCount, 1u, __ATOMIC_SEQ_CST);
        break;
    case KMTL_OP_WRITE_BUFFER: {
        if (b->onWriteBufferEnter)
            b->onWriteBufferEnter(b, call, b->onWriteBufferCtx);
        if (b->failNextWriteBuffer) {
            b->failNextWriteBuffer = NO;
            resp->status = KMTL_ERR_IO;
            break;
        }
        uint64_t off = call->req.arg0;
        uint64_t len = call->req.arg1;
        assert(len == (uint64_t)call->in_len);
        assert(len == 0ULL || inBuf != NULL);
        if ((uint32_t)len > b->maxWriteBufChunk)
            b->maxWriteBufChunk = (uint32_t)len;
        if (b->overflowStore && off <= (uint64_t)b->overflowStoreLen &&
            len <= (uint64_t)b->overflowStoreLen - off) {
            if (len > 0ULL)
                memcpy(b->overflowStore + off, inBuf, (size_t)len);
        }
        b->writeBufCount++;
        b->writeBufBytes += len;
        break;
    }
    case KMTL_OP_READ_BUFFER: {
        if (b->onReadBufferEnter)
            b->onReadBufferEnter(b, call, b->onReadBufferCtx);
        if (b->failNextReadBuffer) {
            b->failNextReadBuffer = NO;
            resp->status = KMTL_ERR_IO;
            break;
        }
        uint64_t off = call->req.arg0;
        uint64_t len = call->req.arg1;
        assert(call->in_len == 0u);
        assert(len <= (uint64_t)call->out_cap);
        assert(len == 0ULL || outBuf != NULL);
        if ((uint32_t)len > b->maxReadBufChunk)
            b->maxReadBufChunk = (uint32_t)len;
        if (len > 0ULL) {
            if (b->overflowStore && off <= (uint64_t)b->overflowStoreLen &&
                len <= (uint64_t)b->overflowStoreLen - off) {
                memcpy(outBuf, b->overflowStore + off, (size_t)len);
            } else {
                memset(outBuf, 0, (size_t)len);
            }
        }
        resp->extra_len = (uint32_t)len;
        b->readBufCount++;
        b->readBufBytes += len;
        break;
    }
    case KMTL_OP_DIFF_BUFFER: {
        b->diffBufCount++;
        if (b->failNextDiffBuffer) {
            b->failNextDiffBuffer = NO;
            resp->status = KMTL_ERR_IO;
            break;
        }
        if (b->disableDiffBuffer) {
            resp->status = KMTL_ERR_UNSUPP;
            break;
        }
        assert(inBuf != NULL && call->in_len >= sizeof(struct kmtl_buf_diff_req));
        struct kmtl_buf_diff_req dreq;
        memcpy(&dreq, inBuf, sizeof(dreq));
        assert(dreq.chunk_bytes == KMTL_BUF_HASH_CHUNK_BYTES);
        uint64_t gen = b->overflowGpuWriteGen ? b->overflowGpuWriteGen : 1ULL;
        if (dreq.length == 0ULL) {
            resp->arg0 = 0ULL;
            resp->arg1 = gen;
            resp->extra_len = 0u;
            break;
        }
        uint64_t expectedChunks =
            (dreq.length + (uint64_t)dreq.chunk_bytes - 1ULL) / (uint64_t)dreq.chunk_bytes;
        assert(dreq.chunk_count == (uint32_t)expectedChunks);
        assert((uint64_t)call->in_len == sizeof(dreq) + expectedChunks * sizeof(uint64_t));
        uint32_t bmBytes = (uint32_t)((expectedChunks + 7ULL) / 8ULL);
        assert(call->out_cap >= bmBytes && outBuf != NULL);
        if (dreq.known_write_gen != 0ULL && dreq.known_write_gen == gen) {
            resp->arg0 = 0ULL;
            resp->arg1 = gen;
            resp->extra_len = 0u;
            break;
        }
        memset(outBuf, 0, bmBytes);
        const uint8_t *expHashes = inBuf + sizeof(dreq);
        uint64_t dirty = 0ULL;
        for (uint64_t ci = 0ULL; ci < expectedChunks; ci++) {
            uint64_t coff = ci * (uint64_t)KMTL_BUF_HASH_CHUNK_BYTES;
            uint64_t clen = dreq.length - coff;
            if (clen > (uint64_t)KMTL_BUF_HASH_CHUNK_BYTES)
                clen = (uint64_t)KMTL_BUF_HASH_CHUNK_BYTES;
            uint64_t expH = 0ULL;
            memcpy(&expH, expHashes + ci * sizeof(uint64_t), sizeof(expH));
            uint64_t curH = 0ULL;
            if (b->overflowStore &&
                dreq.offset + coff <= (uint64_t)b->overflowStoreLen &&
                clen <= (uint64_t)b->overflowStoreLen - (dreq.offset + coff)) {
                curH = KvmChunkHash64(b->overflowStore + dreq.offset + coff, (size_t)clen);
            } else {
                curH = KvmZeroChunkHash64((size_t)clen);
            }
            if (curH != expH) {
                outBuf[ci >> 3] |= (uint8_t)(1u << (ci & 7u));
                dirty++;
            }
        }
        resp->arg0 = dirty;
        resp->arg1 = gen;
        resp->extra_len = dirty > 0ULL ? bmBytes : 0u;
        break;
    }
    case KMTL_OP_CREATE_TEXTURE: {
        assert(inBuf != NULL && call->in_len == sizeof(struct kmtl_texture_desc));
        struct kmtl_texture_desc td;
        memcpy(&td, inBuf, sizeof(td));
        b->lastTexFlags = td.flags;
        memcpy(b->lastTexSwizzle, td.swizzle, 4u);
        b->lastTexUsage = td.usage;
        b->lastTexStorageMode = td.storage_mode;
        b->lastTexDesc = td;
        b->createTexCount++;
        resp->handle = ++b->nextHandle;
        resp->arg0 = 4096ULL;
        break;
    }
    case KMTL_OP_DESTROY_TEXTURE:
        __atomic_fetch_add(&b->destroyTexCount, 1u, __ATOMIC_SEQ_CST);
        break;
    case KMTL_OP_TEXTURE_REPLACE_REGION: {
        assert(inBuf != NULL && call->in_len >= sizeof(struct kmtl_tex_region_req));
        struct kmtl_tex_region_req tr;
        memcpy(&tr, inBuf, sizeof(tr));
        assert(call->in_len >= sizeof(tr) + tr.data_len);
        b->lastReplaceDataLen = tr.data_len;
        b->lastReplaceBpr = tr.bytes_per_row;
        if ((uint32_t)tr.data_len > b->maxReplaceDataLen)
            b->maxReplaceDataLen = (uint32_t)tr.data_len;
        if (tr.data_len <= sizeof(b->texShadow))
            memcpy(b->texShadow, inBuf + sizeof(tr), (size_t)tr.data_len);
        b->replaceRegionCount++;
        break;
    }
    case KMTL_OP_TEXTURE_GET_BYTES: {
        assert(inBuf != NULL && call->in_len == sizeof(struct kmtl_tex_region_req));
        struct kmtl_tex_region_req tr;
        memcpy(&tr, inBuf, sizeof(tr));
        assert(call->out_cap >= tr.data_len);
        b->lastGetBytesDataLen = tr.data_len;
        b->lastGetBytesBpr = tr.bytes_per_row;
        if ((uint32_t)tr.data_len > b->maxGetBytesDataLen)
            b->maxGetBytesDataLen = (uint32_t)tr.data_len;
        if (tr.data_len <= sizeof(b->texShadow))
            memcpy(outBuf, b->texShadow, (size_t)tr.data_len);
        else
            memset(outBuf, 0xAB, (size_t)tr.data_len);
        resp->extra_len = (uint32_t)tr.data_len;
        b->getBytesCount++;
        break;
    }
    case KMTL_OP_EXPORT_IOSURFACE: {
        struct kmtl_iosurface_info info;
        memset(&info, 0, sizeof(info));
        memcpy(info.token, b->exportedToken, KMTL_IOSURFACE_TOKEN_LEN);
        info.width = (b->matchExportedTexDescOnImport && b->exportedTexDesc.width)
            ? b->exportedTexDesc.width : 64u;
        info.height = (b->matchExportedTexDescOnImport && b->exportedTexDesc.height)
            ? b->exportedTexDesc.height : 64u;
        info.pixel_format = (b->matchExportedTexDescOnImport && b->exportedTexDesc.pixel_format)
            ? b->exportedTexDesc.pixel_format : 80u;
        info.bytes_per_row = (b->matchExportedTexDescOnImport && b->exportedTexDesc.width)
            ? 0u : 256u;
        info.texture_type = MTLTextureType2D;
        assert(call->out_cap >= sizeof(info));
        memcpy(outBuf, &info, sizeof(info));
        resp->extra_len = sizeof(info);
        b->exportIOSurfCount++;
        break;
    }
    case KMTL_OP_IMPORT_IOSURFACE: {
        assert(inBuf != NULL && call->in_len == sizeof(struct kmtl_iosurface_import_req));
        struct kmtl_iosurface_import_req ireq;
        memcpy(&ireq, inBuf, sizeof(ireq));
        assert(memcmp(ireq.token, b->exportedToken, KMTL_IOSURFACE_TOKEN_LEN) == 0);
        struct kmtl_iosurface_info info;
        memset(&info, 0, sizeof(info));
        memcpy(info.token, ireq.token, KMTL_IOSURFACE_TOKEN_LEN);
        info.width = (b->matchExportedTexDescOnImport && b->exportedTexDesc.width)
            ? b->exportedTexDesc.width : 64u;
        info.height = (b->matchExportedTexDescOnImport && b->exportedTexDesc.height)
            ? b->exportedTexDesc.height : 64u;
        info.pixel_format = (b->matchExportedTexDescOnImport && b->exportedTexDesc.pixel_format)
            ? b->exportedTexDesc.pixel_format : 80u;
        info.bytes_per_row = (b->matchExportedTexDescOnImport && b->exportedTexDesc.width)
            ? 0u : 256u;
        info.texture_type = MTLTextureType2D;
        info.usage = ireq.usage_override;
        memcpy(outBuf, &info, sizeof(info));
        resp->handle = ++b->nextHandle;
        resp->arg0 = 16384ULL;
        resp->extra_len = sizeof(info);
        b->importIOSurfCount++;
        break;
    }
    case KMTL_OP_CREATE_SAMPLER:
    case KMTL_OP_CREATE_DEPTH_STENCIL:
        resp->handle = ++b->nextHandle;
        break;
    case KMTL_OP_CREATE_QUEUE:
        resp->handle = ++b->nextHandle;
        if (b->overrideQueueSlotSet) {
            resp->arg0 = b->overrideQueueSlot;
        } else if (b->assignDistinctQueueSlots) {
            uint32_t slotId = ++b->nextQueueSlot;
            resp->arg0 = slotId;
            if (slotId >= 1u && slotId <= 4u)
                b->queueHandles[slotId - 1u] = resp->handle;
        } else {
            resp->arg0 = 1ULL; /* 1-based completion slot ID -> compSlots[0] */
        }
        resp->arg1 = b->queueSlotGen;
        break;
    case KMTL_OP_CREATE_SURFACE: {
        struct kmtl_surface_info si;
        memset(&si, 0, sizeof(si));
        si.width = 1920u;
        si.height = 1080u;
        si.pixel_format = 80u;
        si.drawable_count = 3u;
        memcpy(outBuf, &si, sizeof(si));
        resp->handle = ++b->nextHandle;
        resp->extra_len = sizeof(si);
        break;
    }
    case KMTL_OP_ACQUIRE_DRAWABLE: {
        struct kmtl_drawable_info di;
        memset(&di, 0, sizeof(di));
        di.drawable_id = 77u;
        di.texture_handle = ++b->nextHandle;
        di.width = 1920u;
        di.height = 1080u;
        di.pixel_format = 80u;
        memcpy(outBuf, &di, sizeof(di));
        resp->extra_len = sizeof(di);
        b->acquireDrawableCount++;
        break;
    }
    case KMTL_OP_PRESENT_DRAWABLE:
        b->presentDrawableCount++;
        break;
    case KMTL_OP_COMMIT_COMMAND_BUFFER: {
        if (b->onCommitEnter)
            b->onCommitEnter(b, call, b->onCommitCtx);
        __atomic_fetch_add(&b->commitCount, 1u, __ATOMIC_SEQ_CST);
        b->lastCommitFlags = call->req.arg0;
        if (b->failNextCommit) {
            b->failNextCommit = NO;
            resp->status = KMTL_ERR_INVAL;
            break;
        }
        b->lastParsedCmdCount = 0;
        b->lastStreamLen = (call->in_len <= sizeof(b->lastStreamBytes))
            ? call->in_len : (uint32_t)sizeof(b->lastStreamBytes);
        if (b->lastStreamLen > 0u && inBuf)
            memcpy(b->lastStreamBytes, inBuf, b->lastStreamLen);
        size_t pos = 0;
        while (pos < call->in_len) {
            assert(call->in_len - pos >= sizeof(struct kmtl_cmd_hdr));
            struct kmtl_cmd_hdr ch;
            memcpy(&ch, inBuf + pos, sizeof(ch));
            assert(ch.size >= sizeof(ch));
            assert((ch.size % 8u) == 0);
            assert(pos + ch.size <= call->in_len);
            if (b->lastParsedCmdCount < 64u)
                b->lastParsedCmdOps[b->lastParsedCmdCount++] = ch.op;
            pos += ch.size;
        }
        assert(pos == call->in_len);
        uint64_t seq = 0ULL;
        if (b->assignDistinctQueueSlots) {
            for (uint32_t qi = 0u; qi < 4u; qi++) {
                if (b->queueHandles[qi] == call->req.handle) {
                    seq = ++b->queueCommitSeq[qi];
                    break;
                }
            }
        }
        if (seq == 0ULL)
            seq = ++b->workerCommitSeq;
        if (call->req.arg0 & KMTL_COMMIT_WAIT_COMPLETED) {
            resp->arg0 = 1000000ULL;
            resp->arg1 = 2000000ULL;
        } else {
            resp->arg0 = seq;
            resp->arg1 = 0ULL;
        }
        break;
    }
    case KMTL_OP_WAIT_QUEUE:
        __atomic_fetch_add(&b->waitQueueCount, 1u, __ATOMIC_SEQ_CST);
        __atomic_store_n(&b->lastWaitSeq, call->req.arg0, __ATOMIC_SEQ_CST);
        resp->arg0 = 3000000ULL;
        resp->arg1 = 4000000ULL;
        break;
    case KMTL_OP_DESTROY_LIBRARY:
    case KMTL_OP_DESTROY_FUNCTION:
    case KMTL_OP_DESTROY_PIPELINE:
    case KMTL_OP_DESTROY_RENDER_PIPELINE:
    case KMTL_OP_DESTROY_SAMPLER:
    case KMTL_OP_DESTROY_DEPTH_STENCIL:
    case KMTL_OP_DESTROY_QUEUE:
    case KMTL_OP_DESTROY_SURFACE:
        break;
    default:
        assert(!"unexpected kmtl opcode in test");
        break;
    }
    return KERN_SUCCESS;
}

static kern_return_t
MockCreateGuestBufferWithVA(void *ctx, io_connect_t conn,
                            const struct kmtl_uc_create_guest_buf_req *req,
                            struct kmtl_resp_hdr *resp,
                            struct kmtl_gpu_address_resp *outVA)
{
    (void)conn;
    MockBackend *b = (MockBackend *)ctx;
    assert(req != NULL && resp != NULL);
    memset(resp, 0, sizeof(*resp));
    if (outVA)
        memset(outVA, 0, sizeof(*outVA));
    if (b->failNextCreateGuestBuffer) {
        b->failNextCreateGuestBuffer = NO;
        resp->status = KMTL_ERR_NOMEM;
        return KERN_SUCCESS;
    }
    b->createGuestBufCount++;
    b->createBufCount++;
    b->lastGuestBufAddr = req->user_addr;
    b->lastGuestBufLen = req->length;
    resp->status = KMTL_OK;
    resp->handle = b->nextHandle++;
    resp->arg0 = KMTL_SHM_OFFSET_NONE;
    resp->arg1 = (req->length + 16383ULL) & ~16383ULL;
    if (b->enableGPUAddressFeat && outVA != NULL) {
        if (b->nextHostGuestVA < 0x800000000000ULL)
            b->nextHostGuestVA = 0x800000000000ULL;
        outVA->guest_va = b->nextHostGuestVA;
        b->nextHostGuestVA += ((req->length + 4095ULL) & ~4095ULL) + 4096ULL;
        resp->extra_len = (uint32_t)sizeof(*outVA);
    }
    return KERN_SUCCESS;
}

static kern_return_t
MockCreateGuestBuffer(void *ctx, io_connect_t conn,
                      const struct kmtl_uc_create_guest_buf_req *req,
                      struct kmtl_resp_hdr *resp)
{
    return MockCreateGuestBufferWithVA(ctx, conn, req, resp, NULL);
}

KidoVirtioMTLTransportOps
KvmTestMakeTransportOps(MockBackend *backend, BOOL withSeedAndReadback)
{
    KidoVirtioMTLTransportOps ops;
    memset(&ops, 0, sizeof(ops));
    ops.ctx = backend;
    ops.openService = MockOpenService;
    ops.closeConnect = MockCloseConnect;
    ops.rpc = MockRPC;
    ops.mapBuffer = MockMapBuffer;
    ops.unmapBuffer = MockUnmapBuffer;
    ops.mapCompletion = MockMapCompletion;
    ops.iosurfaceLookupToken = MockIOSurfaceLookup;
    ops.iosurfaceStoreToken = MockIOSurfaceStore;
    ops.iosurfaceGetMetadata = MockIOSurfaceMeta;
    ops.iosurfaceLockBase = MockIOSurfaceLockBase;
    ops.iosurfaceUnlock = MockIOSurfaceUnlock;
    ops.iosurfaceGetSeed = MockIOSurfaceGetSeed;
    if (withSeedAndReadback) {
        ops.iosurfaceLookupSyncedSeed = MockIOSurfaceLookupSyncedSeed;
        ops.iosurfaceStoreSyncedSeed = MockIOSurfaceStoreSyncedSeed;
        ops.iosurfaceNeedsCPUReadback = MockIOSurfaceNeedsCPUReadback;
        ops.iosurfaceGetPlaneCount = MockIOSurfaceGetPlaneCount;
        ops.iosurfaceLookupSyncState = MockIOSurfaceLookupSyncState;
        ops.iosurfaceStoreSyncState = MockIOSurfaceStoreSyncState;
        ops.iosurfaceIsDisplayable = MockIOSurfaceIsDisplayable;
        ops.iosurfaceIsDMACandidateName = MockIOSurfaceIsDMACandidateName;
    }
    ops.iosurfaceGetID = MockIOSurfaceGetID;
    ops.probeIOSurfacePageOff = MockProbeIOSurfacePageOff;
    ops.markIOSurfaceDirty = MockMarkIOSurfaceDirty;
    ops.createGuestBuffer = MockCreateGuestBuffer;
    ops.createGuestBufferWithVA = MockCreateGuestBufferWithVA;
    return ops;
}
