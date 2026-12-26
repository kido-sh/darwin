/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host-runnable MRC + ARC unit tests for Metal 3/4 hardware raytracing
 * acceleration structures, descriptors, build/bind command streams,
 * Metal 4 argument table integration, and fail-closed capability gating.
 */
#import "KidoMetalInternal.h"
#import "mtl4/KidoMTL4Internal.h"
#undef NDEBUG
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* --- Compile-Time Apple Metal Raytracing ABI Parity Assertions --- */

_Static_assert(sizeof(MTLPackedFloat3) == 12, "MTLPackedFloat3 must be 12 bytes");
_Static_assert(sizeof(MTLPackedFloat4x3) == 48, "MTLPackedFloat4x3 must be 48 bytes");
_Static_assert(sizeof(MTLAccelerationStructureSizes) == 24, "MTLAccelerationStructureSizes must be 24 bytes");
_Static_assert(sizeof(MTLAccelerationStructureInstanceDescriptor) == 64,
               "MTLAccelerationStructureInstanceDescriptor must be 64 bytes");
_Static_assert(sizeof(MTLAccelerationStructureUserIDInstanceDescriptor) == 68,
               "MTLAccelerationStructureUserIDInstanceDescriptor must be 68 bytes");
_Static_assert(MTLAccelerationStructureInstanceOptionDisableTriangleCulling == (1u << 0), "disable cull bit");
_Static_assert(MTLAccelerationStructureInstanceOptionTriangleFrontFacingWindingCounterClockwise == (1u << 1), "ccw bit");
_Static_assert(MTLAccelerationStructureInstanceOptionOpaque == (1u << 2), "opaque bit");
_Static_assert(MTLAccelerationStructureInstanceOptionNonOpaque == (1u << 3), "non-opaque bit");

@interface KidoMTLDevice (RTTestHelpers)
- (BOOL)supportsRaytracing;
- (BOOL)supportsRaytracingFromRender;
- (id)newCommandQueue;
- (id)newLibraryWithSource:(NSString *)src options:(MTLCompileOptions *)opts error:(NSError **)err;
- (id)newComputePipelineStateWithFunction:(id)fn error:(NSError **)err;
@end

@interface KidoMTLCommandQueue (RTTestHelpers)
- (id)commandBuffer;
@end

@interface KidoMTLCommandBuffer (RTTestHelpers)
- (id)computeCommandEncoder;
- (void)commit;
- (void)waitUntilCompleted;
@end

@interface KidoMTLComputeCommandEncoder (RTTestHelpers)
- (void)setComputePipelineState:(id)pso;
- (void)setBuffer:(id)buf offset:(NSUInteger)off atIndex:(NSUInteger)idx;
- (void)dispatchThreads:(MTLSize)grid threadsPerThreadgroup:(MTLSize)tg;
- (void)endEncoding;
@end

typedef struct {
    uint64_t nextHandle;
    uint32_t getSizesCalls;
    uint32_t createASCalls;
    uint32_t destroyASCalls;
    uint32_t lastSizeQueryKind;
    uint32_t lastSizeQueryGeomCount;
    uint32_t lastSizeQueryInstCount;
    uint32_t commitCount;
    uint8_t lastStream[16384];
    size_t lastStreamLen;
    struct kmtl_queue_completion compSlots[KMTL_MAX_COMPLETION_SLOTS];
} MockRTTransport;

static kern_return_t mock_rpc(void *ctx, io_connect_t conn,
                              const struct kmtl_uc_call *call,
                              struct kmtl_resp_hdr *resp)
{
    (void)conn;
    MockRTTransport *m = (MockRTTransport *)ctx;
    memset(resp, 0, sizeof(*resp));
    resp->status = KMTL_OK;

    switch (call->req.opcode) {
    case KMTL_OP_CREATE_BUFFER:
    case KMTL_OP_CREATE_QUEUE:
    case KMTL_OP_CREATE_LIBRARY_SOURCE:
    case KMTL_OP_CREATE_FUNCTION:
    case KMTL_OP_CREATE_COMPUTE_PIPELINE:
        resp->handle = ++m->nextHandle;
        resp->arg0 = KMTL_SHM_OFFSET_NONE;
        resp->arg1 = (call->req.arg0 > 0) ? call->req.arg0 : 4096ULL;
        if (call->req.opcode == KMTL_OP_CREATE_QUEUE)
            resp->arg0 = 0;
        if (call->req.opcode == KMTL_OP_CREATE_COMPUTE_PIPELINE) {
            resp->arg0 = 256;
            resp->arg1 = 16;
        }
        return KERN_SUCCESS;

    case KMTL_OP_DESTROY_BUFFER:
    case KMTL_OP_DESTROY_QUEUE:
    case KMTL_OP_DESTROY_LIBRARY:
    case KMTL_OP_DESTROY_FUNCTION:
    case KMTL_OP_DESTROY_PIPELINE:
    case KMTL_OP_WAIT_QUEUE:
        return KERN_SUCCESS;

    case KMTL_OP_GET_ACCEL_BUILD_SIZES: {
        m->getSizesCalls++;
        if (call->in_len < sizeof(struct kmtl_accel_build_desc) ||
            call->out_cap < sizeof(struct kmtl_accel_sizes) ||
            call->in_ptr == 0 || call->out_ptr == 0) {
            resp->status = KMTL_ERR_INVAL;
            return KERN_SUCCESS;
        }
        struct kmtl_accel_build_desc desc;
        memcpy(&desc, (const void *)(uintptr_t)call->in_ptr, sizeof(desc));
        m->lastSizeQueryKind = desc.kind;
        m->lastSizeQueryGeomCount = desc.geometry_count;
        m->lastSizeQueryInstCount = desc.instance_count;
        struct kmtl_accel_sizes sz;
        memset(&sz, 0, sizeof(sz));
        if (desc.kind == KMTL_AS_KIND_BOTTOM) {
            sz.acceleration_structure_size = 4096ULL * (uint64_t)(desc.geometry_count ? desc.geometry_count : 1u);
            sz.build_scratch_size = 32768ULL;
            sz.refit_scratch_size = 8192ULL;
        } else if (desc.kind == KMTL_AS_KIND_TOP) {
            sz.acceleration_structure_size = 2048ULL + 256ULL * (uint64_t)desc.instance_count;
            sz.build_scratch_size = 16384ULL;
            sz.refit_scratch_size = 4096ULL;
        } else {
            resp->status = KMTL_ERR_INVAL;
            return KERN_SUCCESS;
        }
        memcpy((void *)(uintptr_t)call->out_ptr, &sz, sizeof(sz));
        resp->extra_len = (uint32_t)sizeof(sz);
        return KERN_SUCCESS;
    }

    case KMTL_OP_CREATE_ACCEL_STRUCT:
        m->createASCalls++;
        if (call->req.arg0 == 0) {
            resp->status = KMTL_ERR_INVAL;
            return KERN_SUCCESS;
        }
        resp->handle = ++m->nextHandle;
        resp->arg0 = 0x700000000000ULL + (resp->handle << 16);
        resp->arg1 = (call->req.arg0 + 255ULL) & ~255ULL;
        return KERN_SUCCESS;

    case KMTL_OP_DESTROY_ACCEL_STRUCT:
        m->destroyASCalls++;
        return KERN_SUCCESS;

    case KMTL_OP_COMMIT_COMMAND_BUFFER:
        m->commitCount++;
        if (call->in_ptr != 0 && call->in_len <= sizeof(m->lastStream)) {
            memcpy(m->lastStream, (const void *)(uintptr_t)call->in_ptr, call->in_len);
            m->lastStreamLen = call->in_len;
        }
        resp->arg0 = m->commitCount;
        m->compSlots[0].scheduled_seq = m->commitCount;
        m->compSlots[0].completed_seq = m->commitCount;
        return KERN_SUCCESS;

    default:
        resp->status = KMTL_ERR_UNSUPP;
        return KERN_SUCCESS;
    }
}

static BOOL mock_map_comp(void *ctx, io_connect_t conn,
                          mach_vm_address_t *outAddr, mach_vm_size_t *outSize,
                          uint32_t *outSlotCount)
{
    (void)conn;
    MockRTTransport *m = (MockRTTransport *)ctx;
    *outAddr = (mach_vm_address_t)(uintptr_t)m->compSlots;
    *outSize = sizeof(m->compSlots);
    *outSlotCount = KMTL_MAX_COMPLETION_SLOTS;
    return YES;
}

static void mock_close(void *ctx, io_connect_t conn) { (void)ctx; (void)conn; }

static KidoMTLDevice *make_device(uint32_t flags, const char *name)
{
    struct kmtl_device_info info;
    memset(&info, 0, sizeof(info));
    snprintf(info.name, sizeof(info.name), "%s", name);
    info.max_buffer_length = 256ULL << 20;
    info.recommended_max_working_set_size = 1ULL << 30;
    info.gpu_family_mask = KMTL_FAM_COMMON3 | KMTL_FAM_METAL3 | KMTL_FAM_METAL4;
    info.max_threads_per_threadgroup[0] = 1024;
    info.max_threads_per_threadgroup[1] = 1024;
    info.max_threads_per_threadgroup[2] = 1024;
    info.max_threadgroup_memory_length = 32768;
    info.host_page_size = 4096;
    info.flags = flags;
    return [[KidoMTLDevice alloc] initWithConnect:(io_connect_t)1 info:&info];
}

static void test_capability_gating_fail_closed(MockRTTransport *mt)
{
    KidoMTLDevice *noRtDev = make_device(
        KMTL_FEAT_UNIFIED_MEMORY | KMTL_FEAT_GRAPHICS | KMTL_FEAT_COMPLETION_PAGE,
        "Vulkan Non-RT GPU");
    assert(![noRtDev supportsRaytracing]);
    assert(![noRtDev supportsRaytracingFromRender]);

    MTLPrimitiveAccelerationStructureDescriptor *pdesc =
        [MTLPrimitiveAccelerationStructureDescriptor descriptor];
    MTLAccelerationStructureTriangleGeometryDescriptor *tri =
        [MTLAccelerationStructureTriangleGeometryDescriptor descriptor];
    tri.triangleCount = 1;
    pdesc.geometryDescriptors = @[ tri ];

    MTLAccelerationStructureSizes sz = [noRtDev accelerationStructureSizesWithDescriptor:pdesc];
    assert(sz.accelerationStructureSize == 0);
    assert(sz.buildScratchBufferSize == 0);
    assert(mt->getSizesCalls == 0);

    assert([noRtDev newAccelerationStructureWithSize:4096] == nil);
    assert([noRtDev newAccelerationStructureWithDescriptor:pdesc] == nil);
    assert(mt->createASCalls == 0);

    id q = [noRtDev newCommandQueue];
    id cb = [q commandBuffer];
    assert([(KidoMTLCommandBuffer *)cb accelerationStructureCommandEncoder] == nil);

#if !__has_feature(objc_arc)
    [q release];
    [noRtDev release];
#endif
}

static void test_metal3_blas_tlas_and_compute_bind(MockRTTransport *mt)
{
    uint32_t destroyedBefore = mt->destroyASCalls;
    @autoreleasepool {
    KidoMTLDevice *rtDev = make_device(
        KMTL_FEAT_UNIFIED_MEMORY | KMTL_FEAT_GRAPHICS |
        KMTL_FEAT_COMPLETION_PAGE | KMTL_FEAT_RAYTRACING,
        "Vulkan RT GPU");
    assert([rtDev supportsRaytracing]);
    assert([rtDev supportsRaytracingFromRender]);

    id vbuf = [rtDev newBufferWithLength:4096 options:MTLResourceStorageModePrivate];
    id ibuf = [rtDev newBufferWithLength:1024 options:MTLResourceStorageModePrivate];
    id instBuf = [rtDev newBufferWithLength:4096 options:MTLResourceStorageModePrivate];
    id scratchBuf = [rtDev newBufferWithLength:65536 options:MTLResourceStorageModePrivate];
    id rayBuf = [rtDev newBufferWithLength:4096 options:MTLResourceStorageModePrivate];
    id hitBuf = [rtDev newBufferWithLength:4096 options:MTLResourceStorageModePrivate];
    assert(vbuf && ibuf && instBuf && scratchBuf && rayBuf && hitBuf);

    /* 1. BLAS size query + create */
    MTLAccelerationStructureTriangleGeometryDescriptor *tri =
        [MTLAccelerationStructureTriangleGeometryDescriptor descriptor];
    tri.vertexBuffer = vbuf;
    tri.vertexBufferOffset = 0;
    tri.vertexFormat = MTLAttributeFormatFloat3;
    tri.vertexStride = 12;
    tri.indexBuffer = ibuf;
    tri.indexBufferOffset = 0;
    tri.indexType = MTLIndexTypeUInt32;
    tri.triangleCount = 2;
    tri.opaque = YES;

    MTLPrimitiveAccelerationStructureDescriptor *blasDesc =
        [MTLPrimitiveAccelerationStructureDescriptor descriptor];
    blasDesc.usage = MTLAccelerationStructureUsagePreferFastIntersection;
    blasDesc.geometryDescriptors = @[ tri ];

    MTLPrimitiveAccelerationStructureDescriptor *blasCopy = [blasDesc copy];
    assert(blasCopy.usage == MTLAccelerationStructureUsagePreferFastIntersection);
    assert([blasCopy.geometryDescriptors count] == 1);

    MTLAccelerationStructureSizes blasSizes = [rtDev accelerationStructureSizesWithDescriptor:blasDesc];
    assert(blasSizes.accelerationStructureSize == 4096);
    assert(blasSizes.buildScratchBufferSize == 32768);
    assert(mt->lastSizeQueryKind == KMTL_AS_KIND_BOTTOM);
    assert(mt->lastSizeQueryGeomCount == 1);

    id<MTLAccelerationStructure> blas = [rtDev newAccelerationStructureWithSize:blasSizes.accelerationStructureSize];
    assert(blas != nil);
    assert(blas.size == 4096);
    assert(blas.gpuAddress != 0);
    assert(blas.gpuResourceID._impl != 0);
    assert([rtDev kidoIsAccelStructHandle:blas.gpuResourceID._impl]);

    /* 2. TLAS size query + create */
    MTLInstanceAccelerationStructureDescriptor *tlasDesc =
        [MTLInstanceAccelerationStructureDescriptor descriptor];
    tlasDesc.instanceDescriptorBuffer = instBuf;
    tlasDesc.instanceDescriptorBufferOffset = 0;
    tlasDesc.instanceDescriptorStride = sizeof(MTLAccelerationStructureUserIDInstanceDescriptor);
    tlasDesc.instanceDescriptorType = MTLAccelerationStructureInstanceDescriptorTypeUserID;
    tlasDesc.instanceCount = 2;
    tlasDesc.instancedAccelerationStructures = @[ blas ];

    MTLAccelerationStructureSizes tlasSizes = [rtDev accelerationStructureSizesWithDescriptor:tlasDesc];
    assert(tlasSizes.accelerationStructureSize == 2048 + 512);
    assert(tlasSizes.buildScratchBufferSize == 16384);
    assert(mt->lastSizeQueryKind == KMTL_AS_KIND_TOP);
    assert(mt->lastSizeQueryInstCount == 2);

    id<MTLAccelerationStructure> tlas = [rtDev newAccelerationStructureWithDescriptor:tlasDesc];
    assert(tlas != nil);
    assert(tlas.gpuResourceID._impl != 0);

    /* 3. Encode BLAS + TLAS build + compute RT dispatch in one command buffer */
    id queue = [rtDev newCommandQueue];
    id cb = [queue commandBuffer];
    id<MTLAccelerationStructureCommandEncoder> asEnc =
        [(KidoMTLCommandBuffer *)cb accelerationStructureCommandEncoder];
    assert(asEnc != nil);
    [asEnc buildAccelerationStructure:blas descriptor:blasDesc scratchBuffer:scratchBuf scratchBufferOffset:0];
    [asEnc buildAccelerationStructure:tlas descriptor:tlasDesc scratchBuffer:scratchBuf scratchBufferOffset:32768];
    [asEnc endEncoding];

    KidoMTLComputeCommandEncoder *compEnc = [cb computeCommandEncoder];
    assert(compEnc != nil);
    [compEnc setAccelerationStructure:tlas atBufferIndex:0];
    [compEnc setBuffer:rayBuf offset:0 atIndex:1];
    [compEnc setBuffer:hitBuf offset:0 atIndex:2];
    [compEnc dispatchThreads:MTLSizeMake(64, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    [compEnc endEncoding];

    [cb commit];
    [cb waitUntilCompleted];

    /* Parse emitted wire stream and verify exact opcodes + payloads */
    size_t pos = 0;
    uint32_t beginAS = 0, buildBLAS = 0, buildTLAS = 0, setAS = 0, dispatches = 0;
    while (pos + sizeof(struct kmtl_cmd_hdr) <= mt->lastStreamLen) {
        struct kmtl_cmd_hdr hdr;
        memcpy(&hdr, mt->lastStream + pos, sizeof(hdr));
        assert(hdr.size >= sizeof(hdr) && pos + hdr.size <= mt->lastStreamLen);
        if (hdr.op == KMTL_CMD_BEGIN_ACCEL_STRUCT) {
            beginAS++;
        } else if (hdr.op == KMTL_CMD_BUILD_ACCEL_STRUCT) {
            struct kmtl_cmd_build_accel_struct bcmd;
            memcpy(&bcmd, mt->lastStream + pos, sizeof(bcmd));
            if (bcmd.desc.kind == KMTL_AS_KIND_BOTTOM) {
                buildBLAS++;
                assert(bcmd.dst_as_handle == [(KidoMTLAccelerationStructure *)blas kidoHandle]);
                assert(bcmd.desc.geometry_count == 1);
                struct kmtl_accel_tri_geom g;
                memcpy(&g, mt->lastStream + pos + sizeof(bcmd), sizeof(g));
                assert(g.triangle_count == 2);
                assert(g.vertex_stride == 12);
                assert(g.vertex_format == MTLAttributeFormatFloat3);
                assert((g.geom_flags & KMTL_AS_GEOM_FLAG_OPAQUE) != 0);
            } else if (bcmd.desc.kind == KMTL_AS_KIND_TOP) {
                buildTLAS++;
                assert(bcmd.dst_as_handle == [(KidoMTLAccelerationStructure *)tlas kidoHandle]);
                assert(bcmd.desc.instance_count == 2);
                assert(bcmd.desc.blas_count == 1);
                assert(bcmd.desc.instance_desc_type == KMTL_AS_INST_DESC_USER_ID);
                uint64_t blasRef = 0;
                memcpy(&blasRef, mt->lastStream + pos + sizeof(bcmd), sizeof(blasRef));
                assert(blasRef == [(KidoMTLAccelerationStructure *)blas kidoHandle]);
            }
        } else if (hdr.op == KMTL_CMD_SET_COMPUTE_ACCEL_STRUCT) {
            struct kmtl_cmd_set_accel_struct scmd;
            memcpy(&scmd, mt->lastStream + pos, sizeof(scmd));
            assert(scmd.index == 0);
            assert(scmd.as_handle == [(KidoMTLAccelerationStructure *)tlas kidoHandle]);
            setAS++;
        } else if (hdr.op == KMTL_CMD_DISPATCH_THREADS) {
            dispatches++;
        }
        pos += hdr.size;
    }
    assert(pos == mt->lastStreamLen);
    assert(beginAS == 1 && buildBLAS == 1 && buildTLAS == 1 && setAS == 1 && dispatches == 1);

    /* 4. Metal 4 MTL4ArgumentTable + MTL4ComputeCommandEncoder RT integration */
    MTL4ArgumentTableDescriptor *atDesc = [[MTL4ArgumentTableDescriptor alloc] init];
    atDesc.maxBufferBindCount = 4;
    NSError *err = nil;
    KidoMTL4ArgumentTable *argTbl = (KidoMTL4ArgumentTable *)[rtDev newArgumentTableWithDescriptor:atDesc error:&err];
    assert(argTbl != nil && err == nil);

    /* Bind via MTLResourceID (setResource:atBufferIndex:) AND test via setAddress:atIndex: */
    [argTbl setResource:tlas.gpuResourceID atBufferIndex:0];
    [argTbl setAddress:[(KidoMTLBuffer *)rayBuf gpuAddress] atIndex:1];
    [argTbl setAddress:[(KidoMTLBuffer *)hitBuf gpuAddress] atIndex:2];

    KidoMTL4CommandAllocator *alloc = (KidoMTL4CommandAllocator *)[rtDev newCommandAllocator];
    KidoMTL4CommandBuffer *cb4 = (KidoMTL4CommandBuffer *)[rtDev newCommandBuffer];
    KidoMTL4CommandQueue *q4 = (KidoMTL4CommandQueue *)[rtDev newMTL4CommandQueue];
    assert(alloc && cb4 && q4);

    [cb4 beginCommandBufferWithAllocator:alloc];
    KidoMTL4ComputeCommandEncoder *enc4 = (KidoMTL4ComputeCommandEncoder *)[cb4 computeCommandEncoder];
    assert(enc4 != nil);
    [enc4 buildAccelerationStructure:tlas
                          descriptor:tlasDesc
                       scratchBuffer:MTL4BufferRangeMake([(KidoMTLBuffer *)scratchBuf gpuAddress], 32768)];
    assert((enc4.stages & MTLStageAccelerationStructure) != 0);
    [enc4 setArgumentTable:argTbl];
    [enc4 dispatchThreads:MTLSizeMake(32, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

    /* Also test rebinding via gpuAddress (setAddress:as.gpuAddress atIndex:0) */
    [argTbl setAddress:blas.gpuAddress atIndex:0];
    [enc4 dispatchThreads:MTLSizeMake(16, 1, 1) threadsPerThreadgroup:MTLSizeMake(16, 1, 1)];
    [enc4 endEncoding];
    [cb4 endCommandBuffer];

    id<MTL4CommandBuffer> cbs[1] = { cb4 };
    [q4 commit:cbs count:1];

    /* Verify MTL4 stream emitted BEGIN_ACCEL_STRUCT, BUILD_ACCEL_STRUCT, BEGIN_COMPUTE, 2x SET_COMPUTE_ACCEL_STRUCT */
    pos = 0;
    uint32_t m4BeginAS = 0, m4BuildAS = 0, m4SetAS = 0;
    uint64_t m4Handles[2] = { 0, 0 };
    while (pos + sizeof(struct kmtl_cmd_hdr) <= mt->lastStreamLen) {
        struct kmtl_cmd_hdr hdr;
        memcpy(&hdr, mt->lastStream + pos, sizeof(hdr));
        assert(hdr.size >= sizeof(hdr) && pos + hdr.size <= mt->lastStreamLen);
        if (hdr.op == KMTL_CMD_BEGIN_ACCEL_STRUCT) m4BeginAS++;
        else if (hdr.op == KMTL_CMD_BUILD_ACCEL_STRUCT) m4BuildAS++;
        else if (hdr.op == KMTL_CMD_SET_COMPUTE_ACCEL_STRUCT) {
            struct kmtl_cmd_set_accel_struct scmd;
            memcpy(&scmd, mt->lastStream + pos, sizeof(scmd));
            if (m4SetAS < 2) m4Handles[m4SetAS] = scmd.as_handle;
            m4SetAS++;
        }
        pos += hdr.size;
    }
    assert(pos == mt->lastStreamLen);
    assert(m4BeginAS == 1 && m4BuildAS == 1 && m4SetAS == 2);
    assert(m4Handles[0] == [(KidoMTLAccelerationStructure *)tlas kidoHandle]);
    assert(m4Handles[1] == [(KidoMTLAccelerationStructure *)blas kidoHandle]);

    /* 5. Negative / invalid descriptor checks fail closed */
    MTLPrimitiveAccelerationStructureDescriptor *badDesc =
        [MTLPrimitiveAccelerationStructureDescriptor descriptor];
    badDesc.geometryDescriptors = @[];
    MTLAccelerationStructureSizes badSz = [rtDev accelerationStructureSizesWithDescriptor:badDesc];
    assert(badSz.accelerationStructureSize == 0);
    assert([rtDev newAccelerationStructureWithSize:0] == nil);

#if !__has_feature(objc_arc)
    [q4 release];
    [cb4 release];
    [alloc release];
    [argTbl release];
    [atDesc release];
    [queue release];
    [blasCopy release];
    [tlas release];
    [blas release];
    [hitBuf release];
    [rayBuf release];
    [scratchBuf release];
    [instBuf release];
    [ibuf release];
    [vbuf release];
    [rtDev release];
#else
    tlas = nil;
    blas = nil;
    q4 = nil;
    cb4 = nil;
    alloc = nil;
    argTbl = nil;
    queue = nil;
#endif
    }
    assert(mt->destroyASCalls == destroyedBefore + 2);
}

int main(void)
{
    @autoreleasepool {
        MockRTTransport mt;
        memset(&mt, 0, sizeof(mt));
        KidoMetalTransportOps ops;
        memset(&ops, 0, sizeof(ops));
        ops.rpc = mock_rpc;
        ops.mapCompletion = mock_map_comp;
        ops.closeConnect = mock_close;
        ops.ctx = &mt;
        KidoMetalSetTransportOpsForTesting(&ops);

        test_capability_gating_fail_closed(&mt);
        test_metal3_blas_tlas_and_compute_bind(&mt);

        KidoMetalSetTransportOpsForTesting(NULL);
    }
    printf("KidoMetalRaytracingTest (%s): ALL PASSED\n",
#if __has_feature(objc_arc)
           "ARC"
#else
           "MRC"
#endif
    );
    return 0;
}
