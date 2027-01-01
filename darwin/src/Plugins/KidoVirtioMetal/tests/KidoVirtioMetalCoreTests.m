/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMetalTestCommon.h"
#import "KidoVirtioMTLGLDrawable.h"

static void
TestPixelFormats(void)
{
    const KidoVirtioMTLPixelFormatInfo *bgra = KidoVirtioMTLGetPixelFormatInfo(80u);
    assert(bgra != NULL && bgra->bytesPerBlock == 4u && bgra->isCompressed == 0u);
    const KidoVirtioMTLPixelFormatInfo *bc7 = KidoVirtioMTLGetPixelFormatInfo(152u);
    assert(bc7 != NULL && bc7->bytesPerBlock == 16u && bc7->blockWidth == 4u && bc7->isCompressed == 1u);
    const KidoVirtioMTLPixelFormatInfo *astc = KidoVirtioMTLGetPixelFormatInfo(204u);
    assert(astc != NULL && astc->bytesPerBlock == 16u && astc->blockWidth == 4u && astc->isCompressed == 1u);
    const KidoVirtioMTLPixelFormatInfo *d32s8 = KidoVirtioMTLGetPixelFormatInfo(260u);
    assert(d32s8 != NULL && d32s8->isDepth == 1u && d32s8->isStencil == 1u);
    const KidoVirtioMTLPixelFormatInfo *xr10 = KidoVirtioMTLGetPixelFormatInfo(552u);
    assert(xr10 != NULL && xr10->bytesPerBlock == 8u);
    const KidoVirtioMTLPixelFormatInfo *xr10srgb = KidoVirtioMTLGetPixelFormatInfo(553u);
    assert(xr10srgb != NULL && xr10srgb->bytesPerBlock == 8u);
    const KidoVirtioMTLPixelFormatInfo *bgr10xr = KidoVirtioMTLGetPixelFormatInfo(554u);
    assert(bgr10xr != NULL && bgr10xr->bytesPerBlock == 4u);
    const KidoVirtioMTLPixelFormatInfo *yuv8 = KidoVirtioMTLGetPixelFormatInfo(500u);
    assert(yuv8 != NULL && yuv8->isYUV == 1u && yuv8->bytesPerBlock == 1u);
    const KidoVirtioMTLPixelFormatInfo *yuv10 = KidoVirtioMTLGetPixelFormatInfo(505u);
    assert(yuv10 != NULL && yuv10->isYUV == 1u && yuv10->bytesPerBlock == 2u);
    assert(KidoVirtioMTLGetPixelFormatInfo(999999u) == NULL);

    assert(KidoVirtioMTLFourCCToPixelFormat(0x42475241u) == 80u);  /* 'BGRA' */
    assert(KidoVirtioMTLFourCCToPixelFormat(0x52474241u) == 70u);  /* 'RGBA' */
    assert(KidoVirtioMTLFourCCToPixelFormat(0x41424752u) == 0u);   /* 'ABGR' (not RGBA8Unorm) */
    assert(KidoVirtioMTLFourCCToPixelFormat(0x6C313052u) == 94u);  /* 'l10r' */
    assert(KidoVirtioMTLFourCCToPixelFormat(0x4C313052u) == 94u);  /* 'L10R' */
    assert(KidoVirtioMTLFourCCToPixelFormat(0x52476841u) == 115u); /* 'RGhA' */
    assert(KidoVirtioMTLFourCCToPixelFormat(0x52476641u) == 125u); /* 'RGfA' */
    assert(KidoVirtioMTLFourCCToPixelFormat(0x6C363472u) == 110u); /* 'l64r' */
    assert(KidoVirtioMTLFourCCToPixelFormat(0x77333072u) == 554u); /* 'w30r' -> BGR10_XR (4 bpp) */
    assert(KidoVirtioMTLFourCCToPixelFormat(0x77343061u) == 552u); /* 'w40a' -> BGRA10_XR (8 bpp) */
    assert(KidoVirtioMTLFourCCToPixelFormat(0x34323076u) == 500u); /* '420v' */
    assert(KidoVirtioMTLFourCCToPixelFormat(0x78343230u) == 505u); /* 'x420' */
    assert(KidoVirtioMTLFourCCToPixelFormat(0x12345678u) == 0u);
}

static void
TestRawAIRToMTLBWrapper(void)
{
    static const uint8_t kRawBC[] = { 'B', 'C', 0xC0u, 0xDEu, 0x11u, 0x22u, 0x33u, 0x44u };
    size_t outLen = 0;
    uint8_t *mtlb = KidoVirtioMTLWrapRawAIRToMTLB(kRawBC, sizeof(kRawBC), "frag_main", KVM_FN_TYPE_FRAGMENT, &outLen);
    assert(mtlb != NULL && outLen > 88u + sizeof(kRawBC));
    assert(memcmp(mtlb, "MTLB", 4u) == 0);
    uint64_t declaredSz = 0, fnOff = 0, fnSz = 0, bcOff = 0, bcSz = 0;
    memcpy(&declaredSz, mtlb + 16, 8);
    memcpy(&fnOff, mtlb + 24, 8);
    memcpy(&fnSz, mtlb + 32, 8);
    memcpy(&bcOff, mtlb + 72, 8);
    memcpy(&bcSz, mtlb + 80, 8);
    assert(declaredSz == outLen);
    assert(fnOff == 88u && fnSz > 0u);
    assert(bcOff >= fnOff + 4u + fnSz && bcSz == sizeof(kRawBC));
    assert(memcmp(mtlb + bcOff, kRawBC, sizeof(kRawBC)) == 0);
    uint32_t fnCount = 0;
    memcpy(&fnCount, mtlb + fnOff, 4);
    assert(fnCount == 1u);
    free(mtlb);
}

static void
TestCMPhotoCPUReadbackAndSupportsFamilyCache(void)
{
    @autoreleasepool {
        /* Exercise real IOSurfaceRef classification (with transportOps == NULL). */
        KidoVirtioMTLSetTransportOps(NULL);

        NSDictionary *cmphotoProps = @{
            KVM_BRIDGE(id, kIOSurfaceWidth): @(64),
            KVM_BRIDGE(id, kIOSurfaceHeight): @(64),
            KVM_BRIDGE(id, kIOSurfaceBytesPerElement): @(4),
            KVM_BRIDGE(id, kIOSurfacePixelFormat): @((uint32_t)'BGRA'),
        };
        IOSurfaceRef cmSurf = IOSurfaceCreate(KVM_BRIDGE(CFDictionaryRef, cmphotoProps));
        assert(cmSurf != NULL);
        IOSurfaceSetValue(cmSurf, CFSTR("IOSurfaceName"), CFSTR("CMPhoto RGB"));
        assert(KvmIOSurfaceNeedsCPUReadback((void *)cmSurf) == YES);

        NSMutableDictionary *cpOnlyProps = [cmphotoProps mutableCopy];
        cpOnlyProps[@"IOSurfaceName"] = @"CMPhoto";
        IOSurfaceRef cpOnlySurf = IOSurfaceCreate(KVM_BRIDGE(CFDictionaryRef, cpOnlyProps));
        assert(cpOnlySurf != NULL);
        assert(KvmIOSurfaceNeedsCPUReadback((void *)cpOnlySurf) == YES);
        KVM_RELEASE(cpOnlyProps);

        IOSurfaceRef qcSurf = IOSurfaceCreate(KVM_BRIDGE(CFDictionaryRef, cmphotoProps));
        assert(qcSurf != NULL);
        IOSurfaceSetValue(qcSurf, CFSTR("IOSurfaceName"), CFSTR("QuartzCore"));
        assert(KvmIOSurfaceNeedsCPUReadback((void *)qcSurf) == NO);

        NSMutableDictionary *dispProps = [cmphotoProps mutableCopy];
        dispProps[@"IsDisplayable"] = @YES;
        IOSurfaceRef dispSurf = IOSurfaceCreate(KVM_BRIDGE(CFDictionaryRef, dispProps));
        assert(dispSurf != NULL);
        IOSurfaceSetValue(dispSurf, CFSTR("IOSurfaceName"), CFSTR("CMPhoto RGB"));
        assert(KvmIOSurfaceNeedsCPUReadback((void *)dispSurf) == NO);
        KVM_RELEASE(dispProps);

        CFRelease(dispSurf);
        CFRelease(qcSurf);
        CFRelease(cpOnlySurf);
        CFRelease(cmSurf);

        /* Exercise repeated supportsFamily:1001/1002/1007 caller cache and sharedMemorySize cache. */
        MockBackend backend;
        memset(&backend, 0, sizeof(backend));
        KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
        KidoVirtioMTLSetTransportOps(&ops);

        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:1u];
        assert(dev != nil);
        uint64_t shm0 = ((uint64_t (*)(id, SEL))objc_msgSend)(dev, @selector(sharedMemorySize));
        BOOL fam7 = [dev supportsFamily:1007];
        assert(shm0 > 0u);
        for (int i = 0; i < 64; i++) {
            assert([dev supportsFamily:1001] == NO);
            assert([dev supportsFamily:1002] == NO);
            assert([dev supportsFamily:1007] == fam7);
            assert(((uint64_t (*)(id, SEL))objc_msgSend)(dev, @selector(sharedMemorySize)) == shm0);
        }
        KVM_RELEASE(dev);
        KidoVirtioMTLSetTransportOps(NULL);
    }
}

static void
TestCoreDevicePipelinesAndStream(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    for (uint8_t i = 0; i < KMTL_IOSURFACE_TOKEN_LEN; i++)
        backend.exportedToken[i] = (uint8_t)(0xA0u + i);

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        /* 1. Device init & _MTLDevice profile checks */
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x5555u options:0];
        assert(dev != nil);
        assert(backend.openCount == 1u);
        assert([dev featureProfile] == 10001u);
        assert([[dev name] isEqualToString:@"Kido Virtual Test GPU"]);
        assert([dev registryID] == 0xCAFE0001ULL);
        assert([dev hasUnifiedMemory] == YES);
        assert([dev supportsFamily:1007] == YES); /* Apple7 */
        assert([dev supportsFamily:2002] == YES); /* Mac2 */
        assert([dev supportsFamily:3001] == YES); /* Common1 */
        assert([dev supportsFamily:5001] == YES); /* Metal3 */
        assert([dev supportsTextureSampleCount:4] == YES);
        assert([dev supportsTextureSampleCount:8] == NO);

        uint64_t cpuTs = 0, gpuTs = 0;
        [dev sampleTimestamps:&cpuTs gpuTimestamp:&gpuTs];
        assert(cpuTs > 0 && gpuTs == cpuTs);

        /* 2. _MTLDevice library delegation & [fn bitcodeData] AIR extraction + caching */
        NSError *err = nil;
        id srcLib = [dev newLibraryWithSource:@"kernel void k_add() {}" options:nil error:&err];
        assert(srcLib != nil && gBaseLibSourceCalls == 1);
        id kfn = [srcLib newFunctionWithName:@"k_add"];
        assert(kfn != nil);

        id dataLib = [dev newLibraryWithData:NULL error:&err];
        assert(dataLib != nil && gBaseLibDataCalls == 1);
        id vfn = [dataLib newFunctionWithName:@"vs_main"];
        id ffn = [dataLib newFunctionWithName:@"fs_main"];

        KidoVirtioMTLComputePipelineState *cpso1 =
            [dev newComputePipelineStateWithFunction:kfn error:&err];
        assert(cpso1 != nil && err == nil);
        assert(backend.createLibDataCount == 1u);
        assert(backend.createFnCount == 1u);
        assert(backend.createComputePsoCount == 1u);
        assert([cpso1 maxTotalThreadsPerThreadgroup] == 1024u);
        assert([cpso1 threadExecutionWidth] == 32u);

        /* Second pipeline with same AIR bitcode + name must hit device function cache. */
        KidoVirtioMTLComputePipelineState *cpso2 =
            [dev newComputePipelineStateWithFunction:kfn error:&err];
        assert(cpso2 != nil);
        assert(backend.createLibDataCount == 1u);
        assert(backend.createFnCount == 1u);
        assert(backend.createComputePsoCount == 2u);

        /* 3. CoreImage compiler stitching reflection proxy (0x20000000) */
        KidoVirtioMTLCompiler *comp = [dev compiler];
        assert(comp != nil && [comp device] == dev);
        __block NSUInteger reflStatus = 99u;
        __block size_t reflSize = 0;
        [comp reflectionWithFunction:kfn
                             options:KVM_OPT_STITCHING_REFLECTION
                                sync:YES
                   completionHandler:^(NSUInteger status, id data, id rerr) {
                       reflStatus = status;
                       assert(rerr == nil && data != nil);
                       reflSize = dispatch_data_get_size(KVM_ID_TO_DISPATCH(data));
                   }];
        assert(reflStatus == 0u && reflSize >= 24u);

        __block NSUInteger badStatus = 0u;
        [comp reflectionWithFunction:kfn
                             options:0x0u
                                sync:YES
                   completionHandler:^(NSUInteger status, id data, id rerr) {
                       badStatus = status;
                       assert(data == nil && rerr != nil);
                   }];
        assert(badStatus == 1u);

        /* 4. Render pipeline serialization with vertex descriptor & blend state */
        MockRenderPipelineDesc *rpd = [[MockRenderPipelineDesc alloc] init];
        rpd.vertexFunction = vfn;
        rpd.fragmentFunction = ffn;
        rpd.label = @"TestRenderPSO";
        MockColorAttachDesc *ca0 = rpd.colorAttachments[0];
        ca0.pixelFormat = 80u;
        ca0.blendingEnabled = YES;
        MockVertexDesc *vd = [[MockVertexDesc alloc] init];
        ((MockVertexAttrDesc *)vd.attributes[0]).format = 30u; /* Float4 */
        ((MockVertexAttrDesc *)vd.attributes[0]).offset = 0u;
        ((MockVertexAttrDesc *)vd.attributes[0]).bufferIndex = 0u;
        ((MockVertexLayoutDesc *)vd.layouts[0]).stride = 16u;
        rpd.vertexDescriptor = vd;
        KidoVirtioMTLRenderPipelineState *rpso = [dev newRenderPipelineStateWithDescriptor:rpd error:&err];
        assert(rpso != nil && backend.createRenderPsoCount == 1u);
        assert([[rpso label] isEqualToString:@"TestRenderPSO"]);

        /* 5. Shared BAR4 SHM buffer + Private zero-BAR4 buffer */
        @autoreleasepool {
            KidoVirtioMTLBuffer *sharedBuf = [dev newBufferWithLength:256 options:(KMTL_STORAGE_MODE_SHARED << 4)];
            assert(sharedBuf != nil);
            assert([sharedBuf contents] == backend.shmPool);
            assert(backend.mapBufCount == 1u);
            memset([sharedBuf contents], 0x5A, 256);

            KidoVirtioMTLBuffer *privBuf = [dev newBufferWithLength:512 options:(KMTL_STORAGE_MODE_PRIVATE << 4)];
            assert(privBuf != nil);
            assert([privBuf contents] == NULL);
            assert(backend.mapBufCount == 1u); /* private skips BAR4 map */

            KVM_RELEASE(sharedBuf);
            KVM_RELEASE(privBuf);
        }
        assert(backend.unmapBufCount == 1u);
        assert(backend.destroyBufCount == 2u);

        /* 6. Texture creation, region upload/download, view, and IOSurface zero-copy token round-trip */
        MockTexDesc *td = [[MockTexDesc alloc] init];
        td.textureType = MTLTextureType2D;
        td.pixelFormat = 80u;
        td.width = 4u;
        td.height = 4u;
        td.depth = 1u;
        td.mipmapLevelCount = 1u;
        td.sampleCount = 1u;
        td.arrayLength = 1u;
        td.usage = 1u | 4u;

        KidoVirtioMTLTexture *tex = [dev newTextureWithDescriptor:td];
        assert(tex != nil && backend.createTexCount == 1u);

        uint8_t pxIn[64];
        for (int i = 0; i < 64; i++) pxIn[i] = (uint8_t)(i * 3 + 1);
        MTLRegion reg = { { 0, 0, 0 }, { 4, 4, 1 } };
        [tex replaceRegion:reg mipmapLevel:0 withBytes:pxIn bytesPerRow:16];
        assert(backend.replaceRegionCount == 1u);

        uint8_t pxOut[64];
        memset(pxOut, 0, sizeof(pxOut));
        [tex getBytes:pxOut bytesPerRow:16 fromRegion:reg mipmapLevel:0];
        assert(backend.getBytesCount == 1u);
        assert(memcmp(pxIn, pxOut, sizeof(pxIn)) == 0);

        KidoVirtioMTLTexture *texView = [tex newTextureViewWithPixelFormat:81u];
        assert(texView != nil && [texView pixelFormat] == 81u);

        /* Reject invalid pixel format */
        MockTexDesc *badTd = [[MockTexDesc alloc] init];
        badTd.pixelFormat = 999999u;
        badTd.width = 4u;
        badTd.height = 4u;
        assert([dev newTextureWithDescriptor:badTd] == nil);

        /* IOSurface zero-copy export -> import */
        MockIOSurface surf;
        memset(&surf, 0, sizeof(surf));
        surf.width = 64u;
        surf.height = 64u;
        surf.bpr = 256u;
        surf.fourcc = 0x42475241u; /* 'BGRA' */

        MockTexDesc *ioTd = [[MockTexDesc alloc] init];
        ioTd.textureType = MTLTextureType2D;
        ioTd.pixelFormat = 80u;
        ioTd.width = 64u;
        ioTd.height = 64u;
        ioTd.usage = 1u | 4u;

        KidoVirtioMTLTexture *ioTexA = [dev newTextureWithDescriptor:ioTd iosurface:&surf plane:0];
        assert(ioTexA != nil);
        assert(backend.exportIOSurfCount == 1u && backend.importIOSurfCount == 0u);
        assert(surf.hasToken == YES);
        assert(memcmp(surf.token, backend.exportedToken, KMTL_IOSURFACE_TOKEN_LEN) == 0);

        KidoVirtioMTLTexture *ioTexB = [dev newTextureWithDescriptor:ioTd iosurface:&surf plane:0];
        assert(ioTexB != nil);
        assert(backend.exportIOSurfCount == 1u && backend.importIOSurfCount == 1u);
        assert([ioTexB iosurface] == &surf);

        /* 7. Sampler & DepthStencil */
        MockSamplerDesc *sd = [[MockSamplerDesc alloc] init];
        sd.minFilter = 1u; sd.magFilter = 1u; sd.maxAnisotropy = 4u; sd.normalizedCoordinates = YES;
        KidoVirtioMTLSamplerState *samp = [dev newSamplerStateWithDescriptor:sd];
        assert(samp != nil);

        MockDepthStencilDesc *dsd = [[MockDepthStencilDesc alloc] init];
        dsd.depthCompareFunction = 1u;
        dsd.depthWriteEnabled = YES;
        KidoVirtioMTLDepthStencilState *ds = [dev newDepthStencilStateWithDescriptor:dsd];
        assert(ds != nil);

        /* 8. Full Compute + Render + Blit + Display Present command stream + lockless completion page */
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);
        KidoVirtioMTLBuffer *bufA = [dev newBufferWithLength:128 options:0];
        KidoVirtioMTLBuffer *bufB = [dev newBufferWithLength:128 options:0];

        struct kmtl_surface_info sinfo;
        uint64_t surfH = [dev kidoCreateDisplaySurfaceWidth:1920 height:1080 pixelFormat:80 drawableCount:3 flags:0 outInfo:&sinfo];
        assert(surfH != 0 && sinfo.width == 1920u && sinfo.height == 1080u);
        KidoVirtioMTLDrawable *drawable = [dev kidoAcquireDrawableForSurface:surfH];
        assert(drawable != nil && [drawable drawableID] == 77u);

        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        assert(cb != nil);

        /* Compute pass */
        KidoVirtioMTLComputeCommandEncoder *ce = [cb computeCommandEncoder];
        [ce setComputePipelineState:cpso1];
        [ce setBuffer:bufA offset:0 atIndex:0];
        uint32_t imm = 42u;
        [ce setBytes:&imm length:sizeof(imm) atIndex:1];
        [ce setTexture:tex atIndex:0];
        [ce setSamplerState:samp atIndex:0];
        [ce setThreadgroupMemoryLength:256 atIndex:0];
        MTLSize grid = { 4, 1, 1 }, tg = { 32, 1, 1 };
        [ce dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        [ce memoryBarrierWithScope:1];
        [ce endEncoding];

        /* Render pass */
        MockRenderPassDesc *rpDesc = [[MockRenderPassDesc alloc] init];
        ((MockRPColorAttach *)rpDesc.colorAttachments[0]).texture = [drawable texture];
        ((MockRPColorAttach *)rpDesc.colorAttachments[0]).loadAction = 2u;
        ((MockRPColorAttach *)rpDesc.colorAttachments[0]).storeAction = 1u;
        KidoVirtioMTLRenderCommandEncoder *re = [cb renderCommandEncoderWithDescriptor:rpDesc];
        [re setRenderPipelineState:rpso];
        MTLViewport vp = { 0.0, 0.0, 1920.0, 1080.0, 0.0, 1.0 };
        [re setViewport:vp];
        MTLScissorRect sc = { 0, 0, 1920, 1080 };
        [re setScissorRect:sc];
        [re setCullMode:2u];
        [re setDepthStencilState:ds];
        [re setVertexBuffer:bufA offset:0 atIndex:0];
        [re setFragmentTexture:ioTexB atIndex:0];
        [re drawPrimitives:3u vertexStart:0 vertexCount:3];
        [re endEncoding];

        /* Blit pass */
        KidoVirtioMTLBlitCommandEncoder *be = [cb blitCommandEncoder];
        [be copyFromBuffer:bufA sourceOffset:0 toBuffer:bufB destinationOffset:0 size:64];
        [be fillBuffer:bufB range:NSMakeRange(64, 32) value:0xEE];
        [be generateMipmapsForTexture:tex];
        [be endEncoding];

        /* Present drawable inside CB */
        [cb presentDrawable:drawable];

        /* Simulate host writing completion page seq=1 BEFORE waitUntilCompleted -> 0 WAIT_QUEUE RPCs! */
        backend.compSlots[0].gpu_start_ns = 10000000ULL;
        backend.compSlots[0].gpu_end_ns = 12000000ULL;
        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);

        [cb commit];
        [cb waitUntilCompleted];
        assert([cb status] == MTLCommandBufferStatusCompleted);
        assert(backend.commitCount == 1u);
        assert(backend.waitQueueCount == 0u); /* lockless completion page fast-path! */
        assert([cb GPUStartTime] > 0.0 && [cb GPUEndTime] > [cb GPUStartTime]);

        /* Verify opcode stream integrity */
        const uint32_t expectedOps[] = {
            KMTL_CMD_BEGIN_COMPUTE,
            KMTL_CMD_SET_PIPELINE,
            KMTL_CMD_SET_BUFFER,
            KMTL_CMD_SET_BYTES,
            KMTL_CMD_SET_COMPUTE_TEXTURE,
            KMTL_CMD_SET_COMPUTE_SAMPLER,
            KMTL_CMD_SET_TG_MEM,
            KMTL_CMD_DISPATCH_THREADGROUPS,
            KMTL_CMD_MEMORY_BARRIER,
            KMTL_CMD_END_ENCODER,
            KMTL_CMD_BEGIN_RENDER_PASS,
            KMTL_CMD_SET_RENDER_PIPELINE,
            KMTL_CMD_SET_VIEWPORT,
            KMTL_CMD_SET_SCISSOR_RECT,
            KMTL_CMD_SET_CULL_MODE,
            KMTL_CMD_SET_DEPTH_STENCIL_STATE,
            KMTL_CMD_SET_VERTEX_BUFFER,
            KMTL_CMD_SET_FRAGMENT_TEXTURE,
            KMTL_CMD_DRAW_PRIMITIVES,
            KMTL_CMD_END_ENCODER,
            KMTL_CMD_BEGIN_BLIT,
            KMTL_CMD_BLIT_COPY_BUFFER,
            KMTL_CMD_BLIT_FILL_BUFFER,
            KMTL_CMD_BLIT_GENERATE_MIPMAPS,
            KMTL_CMD_END_ENCODER,
            KMTL_CMD_PRESENT_DRAWABLE,
        };
        assert(backend.lastParsedCmdCount == sizeof(expectedOps) / sizeof(expectedOps[0]));
        for (size_t i = 0; i < sizeof(expectedOps) / sizeof(expectedOps[0]); i++) {
            assert(backend.lastParsedCmdOps[i] == expectedOps[i]);
        }

        /* Second CB where completion page lags behind -> falls back to KMTL_OP_WAIT_QUEUE */
        KidoVirtioMTLCommandBuffer *cb2 = [q commandBuffer];
        [cb2 commit];
        [cb2 waitUntilCompleted];
        assert([cb2 status] == MTLCommandBufferStatusCompleted);
        assert(backend.waitQueueCount == 1u);

        /* Verify globalTraceObjectID is implemented on Metal object classes (MPS / SkyLight) */
        id traceObjs[] = {dev, q, cb2, bufA, tex, samp, ds, cpso1, rpso};
        for (size_t i = 0; i < sizeof(traceObjs) / sizeof(traceObjs[0]); i++) {
            assert([traceObjs[i] respondsToSelector:@selector(globalTraceObjectID)]);
            uint64_t tid = ((uint64_t (*)(id, SEL))objc_msgSend)(traceObjs[i], @selector(globalTraceObjectID));
            assert(tid != 0);
        }

        [dev kidoDestroyDisplaySurface:surfH];

        KVM_RELEASE(rpDesc);
        KVM_RELEASE(bufA);
        KVM_RELEASE(bufB);
        KVM_RELEASE(q);
        KVM_RELEASE(ds);
        KVM_RELEASE(dsd);
        KVM_RELEASE(samp);
        KVM_RELEASE(sd);
        KVM_RELEASE(ioTexB);
        KVM_RELEASE(ioTexA);
        KVM_RELEASE(ioTd);
        KVM_RELEASE(badTd);
        KVM_RELEASE(texView);
        KVM_RELEASE(tex);
        KVM_RELEASE(td);
        KVM_RELEASE(rpso);
        KVM_RELEASE(vd);
        KVM_RELEASE(rpd);
        KVM_RELEASE(cpso2);
        KVM_RELEASE(cpso1);
        KVM_RELEASE(ffn);
        KVM_RELEASE(vfn);
        KVM_RELEASE(dataLib);
        KVM_RELEASE(kfn);
        KVM_RELEASE(srcLib);
        KVM_RELEASE(dev);
    }

    assert(backend.openCount == 1u && backend.closeCount == 1u);
    KidoVirtioMTLSetTransportOps(NULL);
}

typedef struct MockGLSurfaceState {
    uint32_t sid;
    uint32_t w;
    uint32_t h;
    uint32_t mode;
    uint32_t bound[KMTL_GL_SURF_MAX_BUFFERS];
    uint32_t clears;
} MockGLSurfaceState;

static MockGLSurfaceState gMockGLSurface;

static BOOL
MockGLQuery(void *ctx, io_connect_t conn, uint32_t sid,
            uint32_t *outW, uint32_t *outH, uint32_t *outMode)
{
    (void)ctx;
    (void)conn;
    if (sid != gMockGLSurface.sid)
        return NO;
    if (outW) *outW = gMockGLSurface.w;
    if (outH) *outH = gMockGLSurface.h;
    if (outMode) *outMode = gMockGLSurface.mode;
    return YES;
}

static BOOL
MockGLBind(void *ctx, io_connect_t conn, uint32_t sid,
           uint32_t index, uint32_t iosurfaceID)
{
    (void)ctx;
    (void)conn;
    if (sid != gMockGLSurface.sid || index >= KMTL_GL_SURF_MAX_BUFFERS || iosurfaceID == 0u)
        return NO;
    gMockGLSurface.bound[index] = iosurfaceID;
    return YES;
}

static void
MockGLClear(void *ctx, io_connect_t conn, uint32_t sid)
{
    (void)ctx;
    (void)conn;
    if (sid == gMockGLSurface.sid) {
        memset(gMockGLSurface.bound, 0, sizeof(gMockGLSurface.bound));
        gMockGLSurface.clears++;
    }
}

static void
TestGLDrawableSPIAndIOSurfaceBacking(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:1u];
        assert(dev != nil);

        KidoVirtioMTLGLDrawable *gl = [dev newGLDrawable];
        assert(gl != nil);
        assert([gl respondsToSelector:@selector(setDrawableSurface:mode:colorDepthMode:face:level:volatile:fixedSource:scaleOptions:scaledWidth:scaledHeight:)]);
        assert([gl respondsToSelector:@selector(lookupIOSurfaceAtIndex:)]);
        assert([gl respondsToSelector:@selector(clearDrawable)]);
        assert([gl respondsToSelector:@selector(setSwapRectX:y:w:h:)]);
        assert([gl respondsToSelector:@selector(setSwapInterval:limit:)]);
        assert([gl respondsToSelector:@selector(signalSharedEvent:value:operation:)]);
        assert([gl respondsToSelector:@selector(width)]);
        assert([gl respondsToSelector:@selector(height)]);
        assert([gl respondsToSelector:@selector(surfaceWidth)]);
        assert([gl respondsToSelector:@selector(surfaceHeight)]);
        assert([gl respondsToSelector:@selector(windowMode)]);

        assert([gl setSwapRectX:10u y:20u w:320u h:240u] == kIOReturnSuccess);
        assert([gl setSwapInterval:1 limit:1] == kIOReturnSuccess);

        /* Non-IOSurface CGS window surface ID falls back cleanly with scaled dims or 1x1. */
        int rc = [gl setDrawableSurface:0x7FFFFFFFu
                                   mode:0xC00ULL
                         colorDepthMode:4u
                                   face:0u
                                  level:0u
                               volatile:0u
                            fixedSource:0u
                           scaleOptions:0u
                            scaledWidth:640u
                           scaledHeight:480u];
        assert(rc == kIOReturnSuccess);
        assert([gl width] == 640u && [gl height] == 480u);
        assert([gl surfaceWidth] == 640u && [gl surfaceHeight] == 480u);
        assert([gl windowMode] == 0xC00ULL);
        assert([gl lookupIOSurfaceAtIndex:0u] == nil);

        /* Zero scaled dimensions clamp to 1x1 so renderer texture creation never divides by 0. */
        rc = [gl setDrawableSurface:0u
                               mode:0x400ULL
                     colorDepthMode:4u
                               face:0u
                              level:0u
                           volatile:0u
                        fixedSource:0u
                       scaleOptions:0u
                        scaledWidth:0u
                       scaledHeight:0u];
        assert(rc == kIOReturnSuccess);
        assert([gl width] == 1u && [gl height] == 1u);
        assert([gl windowMode] == 0x400ULL);

        /* Real global IOSurface ID populates exact dimensions and returns retained IOSurface. */
        KidoVirtioMTLSetTransportOps(NULL);
        NSDictionary *props = @{
            KVM_BRIDGE(id, kIOSurfaceWidth): @(128),
            KVM_BRIDGE(id, kIOSurfaceHeight): @(96),
            KVM_BRIDGE(id, kIOSurfaceBytesPerElement): @(4),
            KVM_BRIDGE(id, kIOSurfacePixelFormat): @((uint32_t)'BGRA'),
            @"IOSurfaceIsGlobal": @YES,
        };
        IOSurfaceRef surf = IOSurfaceCreate(KVM_BRIDGE(CFDictionaryRef, props));
        assert(surf != NULL);
        uint32_t sid = IOSurfaceGetID(surf);
        assert(sid != 0u);

        rc = [gl setDrawableSurface:sid
                               mode:0x24ULL
                     colorDepthMode:4u
                               face:0u
                              level:0u
                           volatile:0u
                        fixedSource:0u
                       scaleOptions:0u
                        scaledWidth:0u
                       scaledHeight:0u];
        assert(rc == kIOReturnSuccess);
        assert([gl width] == 128u && [gl height] == 96u);
        assert([gl surfaceWidth] == 128u && [gl surfaceHeight] == 96u);
        assert([gl windowMode] == 0x24ULL);

        id looked = [gl lookupIOSurfaceAtIndex:0u];
        assert(looked != nil);
        assert(IOSurfaceGetID(KVM_BRIDGE(IOSurfaceRef, looked)) == sid);
        KVM_RELEASE(looked);

        KidoVirtioMTLEvent *ev = [dev newSharedEvent];
        assert(ev != nil);
        assert([gl signalSharedEvent:ev value:42ULL operation:0u] == kIOReturnSuccess);
        assert([ev signaledValue] == 42ULL);
        KVM_RELEASE(ev);

        KidoVirtioMTLSetTransportOps(&ops);

        /* Verify ANGLE / WebKit.GPU MTLResourceSPI ownership methods on buffer, texture, and heap. */
        KidoVirtioMTLBuffer *spibuf = [dev newBufferWithLength:64 options:0];
        assert(spibuf != nil);
        assert(((int (*)(id, SEL, unsigned int))objc_msgSend)(spibuf, @selector(setOwnerWithIdentity:), 123u) == KERN_SUCCESS);
        assert(((int (*)(id, SEL))objc_msgSend)(spibuf, @selector(responsibleProcess)) == 0);
        assert(((NSUInteger (*)(id, SEL))objc_msgSend)(spibuf, @selector(unfilteredResourceOptions)) == 0u);
        KVM_RELEASE(spibuf);

        MockTexDesc *spitd = [[MockTexDesc alloc] init];
        spitd.textureType = MTLTextureType2D;
        spitd.width = 16; spitd.height = 16; spitd.depth = 1; spitd.pixelFormat = 80u;
        KidoVirtioMTLTexture *spitex = [dev newTextureWithDescriptor:spitd];
        assert(spitex != nil);
        assert(((int (*)(id, SEL, unsigned int))objc_msgSend)(spitex, @selector(setOwnerWithIdentity:), 123u) == KERN_SUCCESS);
        assert(((int (*)(id, SEL))objc_msgSend)(spitex, @selector(responsibleProcess)) == 0);
        assert(((unsigned int (*)(id, SEL))objc_msgSend)(spitex, @selector(swizzleKey)) == 0x05040302u);
        assert(((BOOL (*)(id, SEL))objc_msgSend)(spitex, @selector(canGenerateMipmapLevels)) == YES);
        KVM_RELEASE(spitex);
        KVM_RELEASE(spitd);

        KidoVirtioMTLHeap *spiheap = [dev newHeapWithDescriptor:nil];
        assert(spiheap != nil);
        assert(((int (*)(id, SEL, unsigned int))objc_msgSend)(spiheap, @selector(setOwnerWithIdentity:), 123u) == KERN_SUCCESS);
        assert(((int (*)(id, SEL))objc_msgSend)(spiheap, @selector(responsibleProcess)) == 0);
        KVM_RELEASE(spiheap);

        /* Verify DepthStencilState SPI accessors used by AppleMetalOpenGLRenderer. */
        MockDepthStencilDesc *dsd = [[MockDepthStencilDesc alloc] init];
        dsd.depthCompareFunction = 1u; /* MTLCompareFunctionLess */
        dsd.depthWriteEnabled = YES;
        KidoVirtioMTLDepthStencilState *dsState = [dev newDepthStencilStateWithDescriptor:dsd];
        assert(dsState != nil);
        assert([dsState readsDepth] == YES);
        assert([dsState writesDepth] == YES);
        assert([dsState readsStencil] == NO);
        assert([dsState writesStencil] == NO);
        KVM_RELEASE(dsState);
        dsd.depthCompareFunction = 7u; /* MTLCompareFunctionAlways */
        dsd.depthWriteEnabled = NO;
        KidoVirtioMTLDepthStencilState *dsAlways = [dev newDepthStencilStateWithDescriptor:dsd];
        assert(dsAlways != nil);
        assert([dsAlways readsDepth] == NO);
        assert([dsAlways writesDepth] == NO);
        KVM_RELEASE(dsAlways);
        KVM_RELEASE(dsd);

        assert([gl clearDrawable] == kIOReturnSuccess);
        assert([gl width] == 0u && [gl height] == 0u && [gl windowMode] == 0ULL);
        assert([gl lookupIOSurfaceAtIndex:0u] == nil);

        /* Verify kernel-shaped CGS surface path allocates and binds real BGRA backing IOSurfaces. */
        memset(&gMockGLSurface, 0, sizeof(gMockGLSurface));
        gMockGLSurface.sid = 258u;
        gMockGLSurface.w = 320u;
        gMockGLSurface.h = 240u;
        gMockGLSurface.mode = 0x4024u;

        KidoVirtioMTLTransportOps glOps = ops;
        glOps.iosurfaceGetID = NULL;
        glOps.iosurfaceGetMetadata = NULL;
        glOps.glSurfaceQuery = MockGLQuery;
        glOps.glSurfaceBindIOSurface = MockGLBind;
        glOps.glSurfaceClear = MockGLClear;
        KidoVirtioMTLSetTransportOps(&glOps);

        uint64_t qMode = 0ULL;
        unsigned int qW = 0u, qH = 0u;
        assert([dev getSurfaceMode:&qMode width:&qW height:&qH forId:258u] == kIOReturnSuccess);
        assert(qMode == 0x4024ULL && qW == 320u && qH == 240u);
        assert([dev getSurfaceMode:&qMode width:&qW height:&qH forId:999u] == kIOReturnNotFound);

        assert([gl setDrawableSurface:258u
                                 mode:0xc00ULL
                       colorDepthMode:4u
                                 face:0u
                                level:0u
                             volatile:0u
                          fixedSource:0u
                         scaleOptions:0u
                          scaledWidth:0u
                         scaledHeight:0u] == kIOReturnSuccess);
        assert([gl width] == 320u && [gl height] == 240u);
        assert([gl surfaceWidth] == 320u && [gl surfaceHeight] == 240u);

        id buf0 = [gl lookupIOSurfaceAtIndex:0u];
        id buf1 = [gl lookupIOSurfaceAtIndex:1u];
        assert(buf0 != nil && buf1 != nil && buf0 != buf1);
        assert(gMockGLSurface.bound[0] != 0u && gMockGLSurface.bound[1] != 0u);
        assert(gMockGLSurface.bound[0] != gMockGLSurface.bound[1]);
        id buf0Again = [gl lookupIOSurfaceAtIndex:0u];
        assert(buf0Again == buf0);
        KVM_RELEASE(buf0Again);
        KVM_RELEASE(buf1);
        KVM_RELEASE(buf0);

        assert([gl clearDrawable] == kIOReturnSuccess);
        assert(gMockGLSurface.clears == 1u);

        KidoVirtioMTLSetTransportOps(&ops);
        CFRelease(surf);
        KVM_RELEASE(gl);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static size_t
CollectBeginComputeFlags(const uint8_t *stream, uint32_t len, uint16_t *outFlags, size_t maxOut)
{
    size_t pos = 0u;
    size_t n = 0u;
    while (pos + sizeof(struct kmtl_cmd_hdr) <= (size_t)len) {
        struct kmtl_cmd_hdr hdr;
        memcpy(&hdr, stream + pos, sizeof(hdr));
        assert(hdr.size >= sizeof(hdr));
        assert(pos + hdr.size <= (size_t)len);
        if (hdr.op == KMTL_CMD_BEGIN_COMPUTE && n < maxOut)
            outFlags[n++] = hdr.flags;
        pos += hdr.size;
    }
    return n;
}

static void
TestComputeDispatchTypeWireFlags(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x77u];
        assert(dev != nil);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        /* 1. Default, explicit Serial, Concurrent, descriptor, and out-of-range clamping. */
        struct {
            NSUInteger reqType;
            BOOL useDesc;
            BOOL nilDesc;
            uint16_t expectedWire;
        } cases[] = {
            { MTLDispatchTypeSerial,     NO,  NO,  0u },
            { MTLDispatchTypeConcurrent, NO,  NO,  1u },
            { 2u,                        NO,  NO,  0u },
            { NSUIntegerMax,             NO,  NO,  0u },
            { MTLDispatchTypeSerial,     YES, NO,  0u },
            { MTLDispatchTypeConcurrent, YES, NO,  1u },
            { 99u,                       YES, NO,  0u },
            { 0u,                        YES, YES, 0u },
        };

        for (size_t ci = 0u; ci < sizeof(cases) / sizeof(cases[0]); ci++) {
            KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
            KidoVirtioMTLComputeCommandEncoder *ce = nil;
            if (cases[ci].useDesc) {
                MockComputePassDesc *cpd = nil;
                if (!cases[ci].nilDesc) {
                    cpd = [[MockComputePassDesc alloc] init];
                    cpd.dispatchType = cases[ci].reqType;
                }
                ce = [cb computeCommandEncoderWithDescriptor:cpd];
                KVM_RELEASE(cpd);
            } else {
                ce = [cb computeCommandEncoderWithDispatchType:cases[ci].reqType];
            }
            assert(ce != nil);
            assert([ce dispatchType] == (NSUInteger)cases[ci].expectedWire);
            [ce endEncoding];

            uint64_t nextSeq = backend.workerCommitSeq + 1ULL;
            __atomic_store_n(&backend.compSlots[0].completed_seq, nextSeq, __ATOMIC_RELEASE);
            [cb commit];
            [cb waitUntilCompleted];

            uint16_t flags[4] = { 0xFFFFu, 0xFFFFu, 0xFFFFu, 0xFFFFu };
            size_t cnt = CollectBeginComputeFlags(backend.lastStreamBytes, backend.lastStreamLen, flags, 4u);
            assert(cnt == 1u);
            assert(flags[0] == cases[ci].expectedWire);
        }

        /* 2. Mid-encoder linear-texture alias split preserves MTLDispatchTypeConcurrent
         *    on the reopened KMTL_CMD_BEGIN_COMPUTE header. */
        KidoVirtioMTLBuffer *buf = [dev newBufferWithLength:4096u options:0u];
        assert(buf != nil);
        MockTexDesc *ltd = [[MockTexDesc alloc] init];
        ltd.textureType = MTLTextureType2D;
        ltd.pixelFormat = 80u;
        ltd.width = 16u;
        ltd.height = 16u;
        ltd.depth = 1u;
        ltd.mipmapLevelCount = 1u;
        ltd.sampleCount = 1u;
        ltd.arrayLength = 1u;
        ltd.usage = 0x3u; /* ShaderRead | ShaderWrite */
        KidoVirtioMTLTexture *linTex = [buf newTextureWithDescriptor:ltd offset:0u bytesPerRow:64u];
        assert(linTex != nil);

        NSError *err = nil;
        id lib = [dev newLibraryWithSource:@"kernel void k() {}" options:nil error:&err];
        id fn = [lib newFunctionWithName:@"k"];
        id pso = [dev newComputePipelineStateWithFunction:fn error:&err];
        assert(pso != nil);

        KidoVirtioMTLCommandBuffer *cbSplit = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *ceSplit =
            [cbSplit computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];
        assert(ceSplit != nil && [ceSplit dispatchType] == MTLDispatchTypeConcurrent);
        [ceSplit setComputePipelineState:pso];
        [ceSplit setTexture:linTex atIndex:0u];
        MTLSize grid = { 1u, 1u, 1u }, tg = { 1u, 1u, 1u };
        [ceSplit dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        /* Binding the aliasing buffer for the second dispatch triggers a T->B blit split
         * and reopens the compute encoder. */
        [ceSplit setTexture:nil atIndex:0u];
        [ceSplit setBuffer:buf offset:0u atIndex:0u];
        [ceSplit dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        [ceSplit endEncoding];

        uint64_t splitSeq = backend.workerCommitSeq + 1ULL;
        __atomic_store_n(&backend.compSlots[0].completed_seq, splitSeq, __ATOMIC_RELEASE);
        [cbSplit commit];
        [cbSplit waitUntilCompleted];

        uint16_t splitFlags[4] = { 0xFFFFu, 0xFFFFu, 0xFFFFu, 0xFFFFu };
        size_t splitCnt = CollectBeginComputeFlags(backend.lastStreamBytes, backend.lastStreamLen, splitFlags, 4u);
        assert(splitCnt == 2u);
        assert(splitFlags[0] == 1u);
        assert(splitFlags[1] == 1u);

        KVM_RELEASE(pso);
        KVM_RELEASE(fn);
        KVM_RELEASE(lib);
        KVM_RELEASE(linTex);
        KVM_RELEASE(ltd);
        KVM_RELEASE(buf);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestHostAuthoritativeGPUAddressAndUseResource(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.enableGPUAddressFeat = YES;
    backend.enableGuestDmabufFeat = YES;
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x88u];
        assert(dev != nil);
        assert([dev kidoSupportsGPUAddress] == YES);

        KidoVirtioMTLBuffer *b1 = [dev newBufferWithLength:4096u options:0u];
        KidoVirtioMTLBuffer *b2 = [dev newBufferWithLength:8192u options:0u];
        assert(b1 != nil && b2 != nil);
        assert([b1 gpuAddress] == 0x800000000000ULL);
        assert([b2 gpuAddress] == 0x800000002000ULL);

        /* Heap sub-buffer inherits host-authoritative backing VA + exact offset. */
        MockHeapDesc *hd = [[MockHeapDesc alloc] init];
        hd.size = 16384u;
        KidoVirtioMTLHeap *heap = [dev newHeapWithDescriptor:hd];
        assert(heap != nil);
        KidoVirtioMTLBuffer *hb = [heap newBufferWithLength:1024u options:0u];
        assert(hb != nil);
        assert([hb gpuAddress] == [heap->_backingBuffer gpuAddress] + (uint64_t)[hb heapOffset]);

        MockTexDesc *htd = [[MockTexDesc alloc] init];
        htd.textureType = MTLTextureType2D;
        htd.pixelFormat = 80u;
        htd.width = 16u;
        htd.height = 16u;
        htd.depth = 1u;
        htd.mipmapLevelCount = 1u;
        htd.sampleCount = 1u;
        htd.arrayLength = 1u;
        htd.usage = 0x5u;
        KidoVirtioMTLTexture *htex = [heap newTextureWithDescriptor:htd];
        assert(htex != nil);

        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);
        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *ce = [cb computeCommandEncoder];
        [ce useResource:b1 usage:1u]; /* Read */
        [ce useResource:b1 usage:1u]; /* Duplicate -> coalesced */
        [ce useResource:b2 usage:3u]; /* Read | Write */
        [ce useHeap:heap];            /* Read-only backing + live heap texture Read|Sample */
        [ce endEncoding];

        MockTexDesc *ctd = [[MockTexDesc alloc] init];
        ctd.textureType = MTLTextureType2D;
        ctd.pixelFormat = 80u;
        ctd.width = 16u;
        ctd.height = 16u;
        ctd.depth = 1u;
        ctd.mipmapLevelCount = 1u;
        ctd.sampleCount = 1u;
        ctd.arrayLength = 1u;
        ctd.usage = 0x5u;
        KidoVirtioMTLTexture *rt = [dev newTextureWithDescriptor:ctd];
        assert(rt != nil);

        MockRenderPassDesc *rpd = [[MockRenderPassDesc alloc] init];
        MockRPColorAttach *ca = rpd.colorAttachments[0];
        ca.texture = rt;
        ca.loadAction = 2u;
        ca.storeAction = 1u;
        KidoVirtioMTLRenderCommandEncoder *re = [cb renderCommandEncoderWithDescriptor:rpd];
        [re useResource:b1 usage:1u stages:1u]; /* Vertex */
        [re useResource:b1 usage:1u stages:1u]; /* Duplicate -> coalesced */
        [re useResource:b2 usage:2u stages:2u]; /* Fragment */
        [re useResource:rt usage:4u stages:0u]; /* Sample, both stages */
        id heapsArr[1] = { heap };
        [re useHeaps:heapsArr count:1u stages:2u]; /* Fragment stage forwarded */
        [re endEncoding];

        uint64_t nextSeq = backend.workerCommitSeq + 1ULL;
        __atomic_store_n(&backend.compSlots[0].completed_seq, nextSeq, __ATOMIC_RELEASE);
        [cb commit];
        [cb waitUntilCompleted];
        [q finish];

        /* Parse emitted KMTL_CMD_USE_RESOURCE records from the command stream. */
        struct kmtl_cmd_use_resource recs[16];
        size_t nrec = 0u;
        size_t pos = 0u;
        while (pos + sizeof(struct kmtl_cmd_hdr) <= (size_t)backend.lastStreamLen) {
            struct kmtl_cmd_hdr hdr;
            memcpy(&hdr, backend.lastStreamBytes + pos, sizeof(hdr));
            assert(hdr.size >= sizeof(hdr) && pos + hdr.size <= (size_t)backend.lastStreamLen);
            if (hdr.op == KMTL_CMD_USE_RESOURCE) {
                assert(hdr.size == sizeof(struct kmtl_cmd_use_resource));
                assert(hdr.flags == 0u);
                assert(nrec < 16u);
                memcpy(&recs[nrec++], backend.lastStreamBytes + pos, sizeof(recs[0]));
            }
            pos += hdr.size;
        }
        assert(nrec == 9u);
        assert(recs[0].handle == b1->_handle && recs[0].kind == KMTL_RES_KIND_BUFFER &&
               recs[0].usage == KMTL_RES_USAGE_READ && recs[0].stages == KMTL_RES_STAGE_COMPUTE);
        assert(recs[1].handle == b2->_handle && recs[1].kind == KMTL_RES_KIND_BUFFER &&
               recs[1].usage == (KMTL_RES_USAGE_READ | KMTL_RES_USAGE_WRITE) &&
               recs[1].stages == KMTL_RES_STAGE_COMPUTE);
        assert(recs[2].handle == heap->_backingBuffer->_handle &&
               recs[2].kind == KMTL_RES_KIND_BUFFER &&
               recs[2].usage == KMTL_RES_USAGE_READ && recs[2].stages == KMTL_RES_STAGE_COMPUTE);
        assert(recs[3].handle == htex->_handle && recs[3].kind == KMTL_RES_KIND_TEXTURE &&
               recs[3].usage == (KMTL_RES_USAGE_READ | KMTL_RES_USAGE_SAMPLE) &&
               recs[3].stages == KMTL_RES_STAGE_COMPUTE);
        assert(recs[4].handle == b1->_handle && recs[4].kind == KMTL_RES_KIND_BUFFER &&
               recs[4].usage == KMTL_RES_USAGE_READ && recs[4].stages == KMTL_RES_STAGE_VERTEX);
        assert(recs[5].handle == b2->_handle && recs[5].kind == KMTL_RES_KIND_BUFFER &&
               recs[5].usage == KMTL_RES_USAGE_WRITE && recs[5].stages == KMTL_RES_STAGE_FRAGMENT);
        assert(recs[6].handle == rt->_handle && recs[6].kind == KMTL_RES_KIND_TEXTURE &&
               recs[6].usage == KMTL_RES_USAGE_SAMPLE &&
               recs[6].stages == (KMTL_RES_STAGE_VERTEX | KMTL_RES_STAGE_FRAGMENT));
        assert(recs[7].handle == heap->_backingBuffer->_handle &&
               recs[7].kind == KMTL_RES_KIND_BUFFER &&
               recs[7].usage == KMTL_RES_USAGE_READ && recs[7].stages == KMTL_RES_STAGE_FRAGMENT);
        assert(recs[8].handle == htex->_handle && recs[8].kind == KMTL_RES_KIND_TEXTURE &&
               recs[8].usage == (KMTL_RES_USAGE_READ | KMTL_RES_USAGE_SAMPLE) &&
               recs[8].stages == KMTL_RES_STAGE_FRAGMENT);

        /* Verify large guest-dmabuf buffer also receives host-authoritative gpuAddress. */
        uint64_t expectedGuestVA = backend.nextHostGuestVA;
        KidoVirtioMTLBuffer *gbuf = [dev newBufferWithLength:(2u << 20) options:0u];
        assert(gbuf != nil && gbuf->_isGuestDmabuf);
        assert([gbuf gpuAddress] == expectedGuestVA);
        KVM_RELEASE(gbuf);

        /* Verify fallback when an older guest kext rejects non-zero outCap on CREATE_BUFFER. */
        backend.rejectCreateBufferOutCap = YES;
        KidoVirtioMTLBuffer *fb = [dev newBufferWithLength:4096u options:KMTL_STORAGE_MODE_PRIVATE << KMTL_RESOURCE_STORAGE_MODE_SHIFT];
        assert(fb != nil);
        assert(dev->_kextRejectsCreateBufOut == 1);
        assert([dev kidoSupportsGPUAddress] == NO);
        KVM_RELEASE(fb);
        backend.rejectCreateBufferOutCap = NO;

        KVM_RELEASE(htex);
        KVM_RELEASE(htd);
        KVM_RELEASE(rpd);
        KVM_RELEASE(rt);
        KVM_RELEASE(ctd);
        KVM_RELEASE(q);
        KVM_RELEASE(hb);
        KVM_RELEASE(heap);
        KVM_RELEASE(hd);
        KVM_RELEASE(b2);
        KVM_RELEASE(b1);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestComputeBindingDeduplicationAndLazyArrays(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x109u];
        assert(dev != nil);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        NSError *err = nil;
        id lib = [dev newLibraryWithSource:@"kernel void k(device uint *b [[buffer(0)]]) {}"
                                   options:nil error:&err];
        assert(lib != nil);
        id fn = [lib newFunctionWithName:@"k"];
        id cpso = [dev newComputePipelineStateWithFunction:fn error:&err];
        assert(cpso != nil);
        KidoVirtioMTLBuffer *buf = [dev newBufferWithLength:256u options:0u];
        MockTexDesc *td = [[MockTexDesc alloc] init];
        td.textureType = MTLTextureType2D;
        td.pixelFormat = 70u;
        td.width = 4u;
        td.height = 4u;
        td.depth = 1u;
        td.mipmapLevelCount = 1u;
        td.sampleCount = 1u;
        td.arrayLength = 1u;
        td.usage = 1u;
        KidoVirtioMTLTexture *tex = [dev newTextureWithDescriptor:td];
        MockSamplerDesc *sd = [[MockSamplerDesc alloc] init];
        KidoVirtioMTLSamplerState *samp = [dev newSamplerStateWithDescriptor:sd];
        assert(buf != nil && tex != nil && samp != nil);

        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        /* Lazy command buffer arrays stay nil until actually needed. */
        assert(cb->_scheduledHandlers == nil && cb->_completedHandlers == nil);
        assert(cb->_writtenIOSurfaceTextures == nil && cb->_gpuWrittenIOSurfaceTextures == nil);

        KidoVirtioMTLComputeCommandEncoder *ce = [cb computeCommandEncoder];
        assert(ce->_syncedReadLinearTexs == nil && ce->_dirtyWriteLinearTexs == nil);
        assert(ce->_usedLinearReadTexs == nil && ce->_usedLinearWriteTexs == nil);

        [ce setComputePipelineState:cpso];
        [ce setComputePipelineState:cpso]; /* deduplicated */
        [ce setBuffer:buf offset:0u atIndex:0u];
        [ce setBuffer:buf offset:0u atIndex:0u]; /* deduplicated */
        [ce setBufferOffset:0u atIndex:0u]; /* deduplicated */
        uint32_t imm = 0x12345678u;
        [ce setBytes:&imm length:sizeof(imm) atIndex:1u];
        [ce setBytes:&imm length:sizeof(imm) atIndex:1u]; /* deduplicated before dispatch */
        [ce setTexture:tex atIndex:0u];
        [ce setTexture:tex atIndex:0u]; /* deduplicated */
        [ce setSamplerState:samp atIndex:0u];
        [ce setSamplerState:samp atIndex:0u]; /* deduplicated */

        MTLSize grid = { 1, 1, 1 }, tg = { 1, 1, 1 };
        [ce dispatchThreadgroups:grid threadsPerThreadgroup:tg];

        /* After a dispatch, rebinding identical setBytes MUST re-emit so writable
         * setBytes slots cannot expose GPU-mutated staging contents. */
        [ce setBytes:&imm length:sizeof(imm) atIndex:1u];
        [ce dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        [ce endEncoding];

        /* Post-end replay must be a safe no-op. */
        size_t lenAfterEnd = cb->_streamLen;
        [(id)ce performSelector:@selector(kidoReplayComputeBindings)];
        assert(cb->_streamLen == lenAfterEnd);

        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        [cb commit];
        [cb waitUntilCompleted];
        assert([cb status] == MTLCommandBufferStatusCompleted);

        const uint32_t expectedOps[] = {
            KMTL_CMD_BEGIN_COMPUTE,
            KMTL_CMD_SET_PIPELINE,
            KMTL_CMD_SET_BUFFER,
            KMTL_CMD_SET_BYTES,
            KMTL_CMD_SET_COMPUTE_TEXTURE,
            KMTL_CMD_SET_COMPUTE_SAMPLER,
            KMTL_CMD_DISPATCH_THREADGROUPS,
            KMTL_CMD_SET_BYTES,
            KMTL_CMD_DISPATCH_THREADGROUPS,
            KMTL_CMD_END_ENCODER,
        };
        assert(backend.lastParsedCmdCount == sizeof(expectedOps) / sizeof(expectedOps[0]));
        for (size_t i = 0u; i < sizeof(expectedOps) / sizeof(expectedOps[0]); i++) {
            assert(backend.lastParsedCmdOps[i] == expectedOps[i]);
        }

        KVM_RELEASE(samp);
        KVM_RELEASE(sd);
        KVM_RELEASE(tex);
        KVM_RELEASE(td);
        KVM_RELEASE(buf);
        KVM_RELEASE(cpso);
        KVM_RELEASE(fn);
        KVM_RELEASE(lib);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

void
KvmRunCoreTests(void)
{
    TestPixelFormats();
    TestRawAIRToMTLBWrapper();
    TestCoreDevicePipelinesAndStream();
    TestCMPhotoCPUReadbackAndSupportsFamilyCache();
    TestGLDrawableSPIAndIOSurfaceBacking();
    TestComputeDispatchTypeWireFlags();
    TestHostAuthoritativeGPUAddressAndUseResource();
    TestComputeBindingDeduplicationAndLazyArrays();
}
