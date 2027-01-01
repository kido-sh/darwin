/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMetalTestCommon.h"
#include "KidoVirtioMTLChunkHash.h"

static void
TestWindowServerAndCoherenceFallback(void)
{
    MockBackend fb;
    memset(&fb, 0, sizeof(fb));
    fb.disableIOSurfaceFeat = YES; /* Simulate kido-vk-worker without KMTL_FEAT_IOSURFACE */
    fb.overrideFamilyMask = KMTL_FAM_COMMON1 | KMTL_FAM_COMMON2 | KMTL_FAM_COMMON3 | KMTL_FAM_METAL3;

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&fb, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x6666u options:0];
        assert(dev != nil);

        /* Verify Mac2 compatibility when worker only advertises Common3 + Graphics. */
        assert([dev supportsFamily:2002] == YES);
        assert([dev supportsFamily:2001] == YES);
        assert([dev supportsFamily:3003] == YES);
        assert([dev supportsFamily:5001] == YES);

        /* Verify WindowServer / QuartzCore / CoreImage alignment & limit SPIs. */
        assert([dev iosurfaceTextureAlignmentBytes] == 16u);
        assert([dev iosurfaceReadOnlyTextureAlignmentBytes] == 16u);
        assert([dev minConstantBufferAlignmentBytes] == 256u);
        assert([dev minBufferNoCopyAlignmentBytes] >= 4096u);
        assert([dev maxColorAttachments] == 8u);
        assert([dev maxTextureWidth2D] == 16384u);
        assert([dev isFramebufferReadSupported] == YES);
        assert([dev supportsTextureSwizzle] == YES);
        assert([dev supportsP3DisplaySpace] == YES);
        assert([dev supportsBGR10A2] == YES);
        assert([dev supportsBufferWithIOSurface] == YES);

        /* CPU-coherent IOSurface fallback when KMTL_FEAT_IOSURFACE is absent. */
        uint8_t surfPixels[64];
        for (int i = 0; i < 64; i++) surfPixels[i] = (uint8_t)(0x10u + i);
        MockIOSurface cpuSurf;
        memset(&cpuSurf, 0, sizeof(cpuSurf));
        cpuSurf.width = 4u;
        cpuSurf.height = 4u;
        cpuSurf.bpr = 16u;
        cpuSurf.fourcc = 0x42475241u;
        cpuSurf.seed = 1u;
        cpuSurf.pixels = surfPixels;
        cpuSurf.allocSize = sizeof(surfPixels);

        MockTexDesc *ioTd = [[MockTexDesc alloc] init];
        ioTd.textureType = MTLTextureType2D;
        ioTd.pixelFormat = 80u;
        ioTd.width = 4u;
        ioTd.height = 4u;
        ioTd.usage = 0u; /* MTLTextureUsageUnknown -> normalized to Read|RT|View|Write */

        KidoVirtioMTLTexture *ioTex = [dev newTextureWithDescriptor:ioTd iosurface:&cpuSurf plane:0 slice:0];
        assert(ioTex != nil);
        assert(fb.exportIOSurfCount == 0u);
        assert((fb.lastTexUsage & (0x1u | 0x4u | 0x10u)) == (0x1u | 0x4u | 0x10u));

        /* Texture swizzle forwarding on creation and texture view. */
        MTLTextureSwizzleChannels sw = { 4u, 3u, 2u, 1u }; /* BGRA -> RGB1 */
        KidoVirtioMTLTexture *swView = [ioTex newTextureViewWithPixelFormat:80u
                                                                textureType:MTLTextureType2D
                                                                     levels:NSMakeRange(0, 1)
                                                                     slices:NSMakeRange(0, 1)
                                                                    swizzle:sw];
        assert(swView != nil);
        assert((fb.lastTexFlags & (KMTL_TEX_DESC_FLAG_VIEW | KMTL_TEX_DESC_FLAG_SWIZZLE)) ==
               (KMTL_TEX_DESC_FLAG_VIEW | KMTL_TEX_DESC_FLAG_SWIZZLE));
        assert(fb.lastTexSwizzle[0] == 4u && fb.lastTexSwizzle[3] == 1u);
        assert([swView swizzle].red == 4u && [swView swizzle].alpha == 1u);

        /* newBufferWithBytesNoCopy: preserves pointer, syncs didModifyRange:, runs deallocator. */
        __block void *deallocPtr = NULL;
        __block NSUInteger deallocLen = 0;
        uint8_t userMem[64];
        memset(userMem, 0x33, sizeof(userMem));
        @autoreleasepool {
            KidoVirtioMTLBuffer *nc = [dev newBufferWithBytesNoCopy:userMem
                                                             length:sizeof(userMem)
                                                            options:0
                                                        deallocator:^(void *ptr, NSUInteger len) {
                                                            deallocPtr = ptr;
                                                            deallocLen = len;
                                                        }];
            assert(nc != nil && [nc contents] == userMem);
            assert(nc->_noCopyReadOnly == NO);
            assert(fb.shmPool[0] == 0x33u);
            userMem[0] = 0x77u;
            [nc didModifyRange:NSMakeRange(0, 16)];
            assert(fb.shmPool[0] == 0x77u);
            KVM_RELEASE(nc);
        }
        assert(deallocPtr == userMem && deallocLen == sizeof(userMem));

        /* Fence, Event, SharedEvent (Mach memory entry round-trip), Heap. */
        KidoVirtioMTLFence *fence = [dev newFence];
        assert(fence != nil && [fence device] == dev);

        KidoVirtioMTLEvent *shEvA = [dev newSharedEvent];
        assert(shEvA != nil && [shEvA eventPort] != MACH_PORT_NULL);
        KidoVirtioMTLEvent *shEvB = [dev newSharedEventWithMachPort:[shEvA eventPort]];
        assert(shEvB != nil);
        [shEvA setSignaledValue:5ULL];
        assert([shEvB signaledValue] == 5ULL);
        assert([shEvB waitUntilSignaledValue:5ULL timeoutMS:10ULL] == YES);

        MockHeapDesc *hd = [[MockHeapDesc alloc] init];
        hd.size = 1024u * 1024u;
        KidoVirtioMTLHeap *heap = [dev newHeapWithDescriptor:hd];
        assert(heap != nil && [heap size] == 1024u * 1024u);
        KidoVirtioMTLBuffer *hBuf = [heap newBufferWithLength:256 options:0];
        assert(hBuf != nil && [hBuf heap] == heap);

        /* Render into CPU-backed IOSurface + visibility result + event signal. */
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueueWithDescriptor:nil];
        assert(q != nil && [q maxCommandBufferCount] == KVM_DEF_MAX_CBS);
        KidoVirtioMTLBuffer *visBuf = [dev newBufferWithLength:64 options:0];

        memset(fb.texShadow, 0xCC, 64);

        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        [cb encodeWaitForEvent:shEvB value:5ULL];
        [cb encodeSignalEvent:shEvA value:9ULL];

        MockRenderPassDesc *rpd = [[MockRenderPassDesc alloc] init];
        ((MockRPColorAttach *)rpd.colorAttachments[0]).texture = ioTex;
        ((MockRPColorAttach *)rpd.colorAttachments[0]).loadAction = 1u; /* Load -> CPU->GPU upload */
        ((MockRPColorAttach *)rpd.colorAttachments[0]).storeAction = 1u; /* Store -> GPU->CPU readback */
        rpd.visibilityResultBuffer = visBuf;

        KidoVirtioMTLRenderCommandEncoder *re = [cb renderCommandEncoderWithDescriptor:rpd];
        assert(re != nil);
        assert(fb.replaceRegionCount == 1u);
        memset(fb.texShadow, 0xDD, 64);
        [re setVisibilityResultMode:KMTL_VISIBILITY_MODE_COUNTING offset:8u];
        id vbufs[1] = { hBuf };
        NSUInteger voffs[1] = { 0 };
        [re setVertexBuffers:vbufs offsets:voffs withRange:NSMakeRange(0, 1)];
        [re drawPrimitives:3u indirectBuffer:hBuf indirectBufferOffset:0];
        [re endEncoding];

        [cb commit];
        assert([cb status] == MTLCommandBufferStatusCompleted);
        assert([shEvB signaledValue] == 9ULL);
        assert(fb.getBytesCount == 1u);
        assert(surfPixels[0] == 0xDDu && surfPixels[63] == 0xDDu);

        BOOL sawVis = NO, sawIndirect = NO;
        for (uint32_t i = 0; i < fb.lastParsedCmdCount; i++) {
            if (fb.lastParsedCmdOps[i] == KMTL_CMD_SET_VISIBILITY_RESULT_MODE) sawVis = YES;
            if (fb.lastParsedCmdOps[i] == KMTL_CMD_DRAW_PRIMITIVES_INDIRECT) sawIndirect = YES;
        }
        assert(sawVis && sawIndirect);

        /* BinaryArchive, PipelineLibrary, and FailOnBinaryArchiveMiss */
        NSError *archErr = nil;
        KidoVirtioMTLBinaryArchive *arch = [dev newBinaryArchiveWithDescriptor:nil error:&archErr];
        assert(arch != nil && archErr == nil && [arch device] == dev);
        assert([[arch keys] count] == 0u);
        assert([arch newSpecializedFunctionWithHash:NULL libraryPath:@"/System/Library/x"] == nil);
        [arch setLabel:@"rb-archive"];
        assert([[arch label] isEqualToString:@"rb-archive"]);

        KidoVirtioMTLPipelineLibrary *plib = [dev newPipelineLibraryWithFilePath:@"/tmp/none" error:&archErr];
        assert(plib != nil && archErr == nil && [plib device] == dev);
        assert([[plib pipelineNames] count] == 0u);
        NSError *plibErr = nil;
        assert([plib newRenderPipelineStateWithName:@"missing" options:0 reflection:NULL error:&plibErr] == nil);
        assert(plibErr != nil);

        MockRenderPipelineDesc *missRpd = [[MockRenderPipelineDesc alloc] init];
        MockVertexDesc *missVd = [[MockVertexDesc alloc] init];
        ((MockVertexAttrDesc *)missVd.attributes[0]).format = 28u;
        ((MockVertexLayoutDesc *)missVd.layouts[0]).stride = 16u;
        ((MockColorAttachDesc *)missRpd.colorAttachments[0]).pixelFormat = 80u;
        ((MockColorAttachDesc *)missRpd.colorAttachments[0]).blendingEnabled = YES;
        missRpd.vertexDescriptor = missVd;
        static const uint8_t kMinAIR[] = { 'B', 'C', 0xC0u, 0xDEu, 0x21u, 0x0Cu, 0x00u, 0x00u };
        NSData *minAirData = [NSData dataWithBytes:kMinAIR length:sizeof(kMinAIR)];
        MockMTLFunction *missVf = [[MockMTLFunction alloc] initWithName:@"v_miss" bitcode:minAirData];
        MockMTLFunction *missFf = [[MockMTLFunction alloc] initWithName:@"f_miss" bitcode:minAirData];
        missRpd.vertexFunction = missVf;
        missRpd.fragmentFunction = missFf;
        missRpd.binaryArchives = [NSArray arrayWithObject:arch];
        NSError *missErr = nil;
        id missedPso = [dev newRenderPipelineStateWithDescriptor:missRpd
                                                         options:KVM_OPT_FAIL_ON_ARCHIVE_MISS
                                                      reflection:NULL
                                                           error:&missErr];
        assert(missedPso == nil && missErr != nil && [missErr code] == 3);
        assert([arch addRenderPipelineFunctionsWithDescriptor:missRpd error:&missErr] == YES && missErr == nil);
        id hitPso = [dev newRenderPipelineStateWithDescriptor:missRpd
                                                      options:KVM_OPT_FAIL_ON_ARCHIVE_MISS
                                                   reflection:NULL
                                                        error:&missErr];
        assert(hitPso != nil && missErr == nil);
        KVM_RELEASE(hitPso);
        KVM_RELEASE(missFf);
        KVM_RELEASE(missVf);
        KVM_RELEASE(missVd);
        KVM_RELEASE(missRpd);

        /* Verify Private IOSurface texture is coerced to Shared on host for CPU coherence. */
        MockTexDesc *privIoTd = [[MockTexDesc alloc] init];
        privIoTd.textureType = MTLTextureType2D;
        privIoTd.pixelFormat = 115u; /* RGBA16Float */
        privIoTd.width = 4;
        privIoTd.height = 4;
        privIoTd.mipmapLevelCount = 1;
        privIoTd.sampleCount = 1;
        privIoTd.storageMode = MTLStorageModePrivate;
        privIoTd.usage = 4u;
        KidoVirtioMTLTexture *privIoTex = [dev newTextureWithDescriptor:privIoTd iosurface:&cpuSurf plane:0];
        assert(privIoTex != nil);
        assert([privIoTex storageMode] == MTLStorageModePrivate);
        assert(fb.lastTexStorageMode == MTLStorageModeShared);

        KidoVirtioMTLTexture *privIoView = [privIoTex newTextureViewWithPixelFormat:115u];
        assert(privIoView != nil);
        assert([privIoView storageMode] == MTLStorageModePrivate);
        assert(fb.lastTexStorageMode == MTLStorageModeShared);

        /* LoadActionClear on a fresh CPU-coherent IOSurface skips redundant pre-render upload. */
        uint32_t repBeforeClear = fb.replaceRegionCount;
        MockRenderPassDesc *clrRpd = [[MockRenderPassDesc alloc] init];
        ((MockRPColorAttach *)clrRpd.colorAttachments[0]).texture = privIoView;
        ((MockRPColorAttach *)clrRpd.colorAttachments[0]).loadAction = 2u; /* Clear */
        ((MockRPColorAttach *)clrRpd.colorAttachments[0]).storeAction = 0u; /* DontCare */
        KidoVirtioMTLCommandBuffer *cbClr = [q commandBuffer];
        KidoVirtioMTLRenderCommandEncoder *reClr = [cbClr renderCommandEncoderWithDescriptor:clrRpd];
        [reClr setFragmentTexture:privIoTex atIndex:0];
        [reClr endEncoding];
        [cbClr commit];
        assert(fb.replaceRegionCount == repBeforeClear);

        /* Large 4K RG8Unorm upload (17.69 MiB) and 1080p RGBA16F readback (16.59 MiB) chunk <= 4 MiB. */
        MockTexDesc *bigUpTd = [[MockTexDesc alloc] init];
        bigUpTd.textureType = MTLTextureType2D;
        bigUpTd.pixelFormat = 30u; /* RG8Unorm */
        bigUpTd.width = 3840u;
        bigUpTd.height = 2160u;
        bigUpTd.depth = 1u;
        bigUpTd.mipmapLevelCount = 1u;
        bigUpTd.sampleCount = 1u;
        bigUpTd.arrayLength = 1u;
        bigUpTd.usage = 1u;
        KidoVirtioMTLTexture *bigUpTex = [dev newTextureWithDescriptor:bigUpTd];
        assert(bigUpTex != nil);
        size_t bigUpBytes = 8192u * 2160u;
        uint8_t *bigUpBuf = (uint8_t *)calloc(1u, bigUpBytes);
        assert(bigUpBuf != NULL);
        uint32_t repBeforeBig = fb.replaceRegionCount;
        fb.maxReplaceDataLen = 0u;
        MTLRegion bigUpReg = { { 0, 0, 0 }, { 3840u, 2160u, 1u } };
        [bigUpTex replaceRegion:bigUpReg mipmapLevel:0 withBytes:bigUpBuf bytesPerRow:8192u];
        assert(fb.replaceRegionCount - repBeforeBig == 5u);
        assert(fb.maxReplaceDataLen > 0u &&
               fb.maxReplaceDataLen <= KVM_TEX_XFER_CHUNK - sizeof(struct kmtl_tex_region_req));
        free(bigUpBuf);

        MockTexDesc *bigRdTd = [[MockTexDesc alloc] init];
        bigRdTd.textureType = MTLTextureType2D;
        bigRdTd.pixelFormat = 115u; /* RGBA16Float */
        bigRdTd.width = 1920u;
        bigRdTd.height = 1080u;
        bigRdTd.depth = 1u;
        bigRdTd.mipmapLevelCount = 1u;
        bigRdTd.sampleCount = 1u;
        bigRdTd.arrayLength = 1u;
        bigRdTd.usage = 1u | 4u;
        KidoVirtioMTLTexture *bigRdTex = [dev newTextureWithDescriptor:bigRdTd];
        assert(bigRdTex != nil);
        size_t bigRdBytes = 15360u * 1080u;
        uint8_t *bigRdBuf = (uint8_t *)calloc(1u, bigRdBytes);
        assert(bigRdBuf != NULL);
        uint32_t getBeforeBig = fb.getBytesCount;
        fb.maxGetBytesDataLen = 0u;
        MTLRegion bigRdReg = { { 0, 0, 0 }, { 1920u, 1080u, 1u } };
        [bigRdTex getBytes:bigRdBuf bytesPerRow:15360u fromRegion:bigRdReg mipmapLevel:0];
        assert(fb.getBytesCount - getBeforeBig == 4u);
        assert(fb.maxGetBytesDataLen > 0u && fb.maxGetBytesDataLen <= KVM_TEX_XFER_CHUNK);
        assert(bigRdBuf[0] == 0xABu && bigRdBuf[bigRdBytes - 1u] == 0xABu);
        free(bigRdBuf);

        /* Parallel render command encoder */
        KidoVirtioMTLCommandBuffer *cbPar = [q commandBuffer];
        KidoVirtioMTLParallelRenderCommandEncoder *pre = [cbPar parallelRenderCommandEncoderWithDescriptor:rpd];
        assert(pre != nil);
        KidoVirtioMTLRenderCommandEncoder *sub1 = [pre renderCommandEncoder];
        [sub1 drawPrimitives:3u vertexStart:0 vertexCount:3];
        [sub1 endEncoding];
        [pre endEncoding];
        [cbPar commit];
        assert([cbPar status] == MTLCommandBufferStatusCompleted);

        KVM_RELEASE(bigRdTex);
        KVM_RELEASE(bigRdTd);
        KVM_RELEASE(bigUpTex);
        KVM_RELEASE(bigUpTd);
        KVM_RELEASE(clrRpd);
        KVM_RELEASE(privIoView);
        KVM_RELEASE(privIoTex);
        KVM_RELEASE(privIoTd);
        KVM_RELEASE(plib);
        KVM_RELEASE(arch);
        KVM_RELEASE(rpd);
        KVM_RELEASE(visBuf);
        KVM_RELEASE(q);
        KVM_RELEASE(hBuf);
        KVM_RELEASE(heap);
        KVM_RELEASE(hd);
        KVM_RELEASE(shEvB);
        KVM_RELEASE(shEvA);
        KVM_RELEASE(fence);
        KVM_RELEASE(swView);
        KVM_RELEASE(ioTex);
        KVM_RELEASE(ioTd);
        KVM_RELEASE(dev);
    }

    assert(fb.openCount == 1u && fb.closeCount == 1u);
    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestLinkedVisibleFunctionsAndTokenSeedCoherence(void)
{
    /* 1. Multi-function MTLB wrapper unit checks */
    const uint8_t bcFrag[12] = { 'B', 'C', 0xC0, 0xDE, 1, 2, 3, 4, 5, 6, 7, 8 };
    const uint8_t bcVisA[12] = { 'B', 'C', 0xC0, 0xDE, 0xAA, 0xBB, 0xCC, 0xDD, 9, 10, 11, 12 };
    const uint8_t bcVisB[12] = { 'B', 'C', 0xC0, 0xDE, 0x11, 0x22, 0x33, 0x44, 13, 14, 15, 16 };
    KidoVirtioMTLAIRFuncBlob blobs[2];
    blobs[0].bitcode = bcFrag;
    blobs[0].bitcodeLen = sizeof(bcFrag);
    blobs[0].fnName = "custom_effect_frag";
    blobs[0].mtlFnType = KVM_FN_TYPE_FRAGMENT;
    blobs[1].bitcode = bcVisA;
    blobs[1].bitcodeLen = sizeof(bcVisA);
    blobs[1].fnName = "custom_fn";
    blobs[1].mtlFnType = KVM_FN_TYPE_VISIBLE;

    size_t mtlbLen = 0u;
    uint8_t *mtlb = KidoVirtioMTLWrapAIRFunctionsToMTLB(blobs, 2u, &mtlbLen);
    assert(mtlb != NULL && mtlbLen > 92u);
    assert(memcmp(mtlb, "MTLB", 4u) == 0);
    uint32_t fnCount = 0u;
    uint64_t bcOff = 0ULL, bcSz = 0ULL;
    memcpy(&fnCount, mtlb + 88u, 4u);
    memcpy(&bcOff, mtlb + 72u, 8u);
    memcpy(&bcSz, mtlb + 80u, 8u);
    assert(fnCount == 2u);
    assert(bcSz == sizeof(bcFrag) + sizeof(bcVisA));
    assert(bcOff + bcSz == mtlbLen);
    assert(memcmp(mtlb + bcOff, bcFrag, sizeof(bcFrag)) == 0);
    assert(memcmp(mtlb + bcOff + sizeof(bcFrag), bcVisA, sizeof(bcVisA)) == 0);
    free(mtlb);

    /* 2. Render pipeline linkedFunctions bundling & cache key separation + tokenized IOSurface seed sync */
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.nextHandle = 7000u;

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, YES);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x7777u options:0];
        assert(dev != nil && [dev kidoSupportsIOSurface]);

        NSData *vData = [NSData dataWithBytes:bcFrag length:sizeof(bcFrag)];
        NSData *fData = [NSData dataWithBytes:bcFrag length:sizeof(bcFrag)];
        NSData *visAData = [NSData dataWithBytes:bcVisA length:sizeof(bcVisA)];
        NSData *visBData = [NSData dataWithBytes:bcVisB length:sizeof(bcVisB)];

        MockMTLFunction *vFn = [[MockMTLFunction alloc] initWithName:@"v_main" bitcode:vData functionType:KVM_FN_TYPE_VERTEX];
        MockMTLFunction *fFn = [[MockMTLFunction alloc] initWithName:@"f_custom" bitcode:fData functionType:KVM_FN_TYPE_FRAGMENT];
        MockMTLFunction *visA = [[MockMTLFunction alloc] initWithName:@"custom_fn" bitcode:visAData functionType:KVM_FN_TYPE_VISIBLE];
        MockMTLFunction *visB = [[MockMTLFunction alloc] initWithName:@"custom_fn" bitcode:visBData functionType:KVM_FN_TYPE_VISIBLE];

        MockLinkedFunctions *lfA = [[MockLinkedFunctions alloc] init];
        lfA.privateFunctions = [NSArray arrayWithObject:visA];
        MockLinkedFunctions *lfB = [[MockLinkedFunctions alloc] init];
        lfB.privateFunctions = [NSArray arrayWithObject:visB];

        MockVertexDesc *vd = [[MockVertexDesc alloc] init];
        ((MockVertexAttrDesc *)vd.attributes[0]).format = 29u;
        ((MockVertexLayoutDesc *)vd.layouts[0]).stride = 16u;

        MockRenderPipelineDesc *rpdA = [[MockRenderPipelineDesc alloc] init];
        rpdA.vertexFunction = vFn;
        rpdA.fragmentFunction = fFn;
        rpdA.vertexDescriptor = vd;
        rpdA.fragmentLinkedFunctions = lfA;
        ((MockColorAttachDesc *)rpdA.colorAttachments[0]).pixelFormat = 80u;
        ((MockColorAttachDesc *)rpdA.colorAttachments[0]).blendingEnabled = YES;

        NSError *err = nil;
        id rpsoA1 = [dev newRenderPipelineStateWithDescriptor:rpdA error:&err];
        assert(rpsoA1 != nil && err == nil);
        assert(backend.lastLibFnCount == 2u);
        uint32_t libsAfterA1 = backend.createLibDataCount;

        id rpsoA2 = [dev newRenderPipelineStateWithDescriptor:rpdA error:&err];
        assert(rpsoA2 != nil && backend.createLibDataCount == libsAfterA1);

        MockRenderPipelineDesc *rpdB = [[MockRenderPipelineDesc alloc] init];
        rpdB.vertexFunction = vFn;
        rpdB.fragmentFunction = fFn;
        rpdB.vertexDescriptor = vd;
        rpdB.fragmentLinkedFunctions = lfB;
        ((MockColorAttachDesc *)rpdB.colorAttachments[0]).pixelFormat = 80u;
        ((MockColorAttachDesc *)rpdB.colorAttachments[0]).blendingEnabled = YES;
        id rpsoB = [dev newRenderPipelineStateWithDescriptor:rpdB error:&err];
        assert(rpsoB != nil && err == nil);
        assert(backend.createLibDataCount == libsAfterA1 + 1u);
        assert(backend.lastLibFnCount == 2u);

        uint8_t *pixGpu = (uint8_t *)malloc(16384u);
        assert(pixGpu != NULL);
        memset(pixGpu, 0x11, 16384u);
        MockIOSurface surfGpu;
        memset(&surfGpu, 0, sizeof(surfGpu));
        surfGpu.width = 64u; surfGpu.height = 64u; surfGpu.bpr = 256u;
        surfGpu.fourcc = 0x42475241u;
        surfGpu.seed = 0u;
        surfGpu.pixels = pixGpu;
        surfGpu.allocSize = 16384u;

        MockTexDesc *td = [[MockTexDesc alloc] init];
        td.pixelFormat = 80u; td.width = 64u; td.height = 64u;
        td.storageMode = MTLStorageModePrivate; td.usage = 5u;

        KidoVirtioMTLTexture *texGpuExp = [dev newTextureWithDescriptor:td iosurface:&surfGpu plane:0];
        assert(texGpuExp != nil && texGpuExp->_hasIOSurfaceToken);
        assert(backend.lastTexStorageMode == MTLStorageModeShared);
        assert(backend.replaceRegionCount == 0u);
        KidoVirtioMTLTexture *texGpuImp = [dev newTextureWithDescriptor:td iosurface:&surfGpu plane:0];
        assert(texGpuImp != nil && texGpuImp->_hasIOSurfaceToken);
        [texGpuImp kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == 0u);

        uint8_t *pixCpu = (uint8_t *)malloc(16384u);
        assert(pixCpu != NULL);
        memset(pixCpu, 0x5A, 16384u);
        MockIOSurface surfCpu;
        memset(&surfCpu, 0, sizeof(surfCpu));
        surfCpu.width = 64u; surfCpu.height = 64u; surfCpu.bpr = 256u;
        surfCpu.fourcc = 0x42475241u;
        surfCpu.seed = 1u;
        surfCpu.pixels = pixCpu;
        surfCpu.allocSize = 16384u;

        KidoVirtioMTLTexture *texCpuExp = [dev newTextureWithDescriptor:td iosurface:&surfCpu plane:0];
        assert(texCpuExp != nil && texCpuExp->_hasIOSurfaceToken);
        assert(backend.replaceRegionCount == 1u);
        assert(surfCpu.hasSyncedSeed && surfCpu.syncedSeed == 1u);

        KidoVirtioMTLTexture *texCpuImp = [dev newTextureWithDescriptor:td iosurface:&surfCpu plane:0];
        assert(texCpuImp != nil && texCpuImp->_hasIOSurfaceToken);
        [texCpuImp kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == 1u);

        memset(pixCpu, 0xA5, 16384u);
        surfCpu.seed = 2u;
        [texCpuImp kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == 2u);
        assert(surfCpu.syncedSeed == 2u);
        [texCpuImp kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == 2u);

        surfCpu.seed = 3u;
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        MockRenderPassDesc *rp = [[MockRenderPassDesc alloc] init];
        ((MockRPColorAttach *)rp.colorAttachments[0]).texture = texCpuExp;
        ((MockRPColorAttach *)rp.colorAttachments[0]).loadAction = 2u;
        ((MockRPColorAttach *)rp.colorAttachments[0]).storeAction = 1u;
        KidoVirtioMTLRenderCommandEncoder *re = [cb renderCommandEncoderWithDescriptor:rp];
        [re endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        [cb commit];
        [cb waitUntilCompleted];
        assert(backend.getBytesCount == 0u);
        assert(surfCpu.syncedSeed == 3u);
        [texCpuImp kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == 2u);

        /* Multi-plane YCbCr IOSurface: distinct tokens, seed updates across planes on readback,
         * and independent per-plane upload on subsequent CPU write. */
        MockIOSurface surfYuv;
        memset(&surfYuv, 0, sizeof(surfYuv));
        surfYuv.width = 64u; surfYuv.height = 64u; surfYuv.bpr = 64u;
        surfYuv.fourcc = 0x34323076u; /* '420v' */
        surfYuv.seed = 1u;
        surfYuv.pixels = pixCpu;
        surfYuv.planeCount = 2u;
        surfYuv.planePixels[0] = pixCpu;
        surfYuv.planePixels[1] = pixCpu + 4096u;
        surfYuv.planeBpr[0] = 64u;
        surfYuv.planeBpr[1] = 64u;
        surfYuv.planeAllocSize[0] = 4096u;
        surfYuv.planeAllocSize[1] = 2048u;
        surfYuv.allocSize = 16384u;
        surfYuv.bumpSeedOnWriteUnlock = YES;

        MockTexDesc *tdY = [[MockTexDesc alloc] init];
        tdY.pixelFormat = 10u; /* R8Unorm */
        tdY.width = 64u; tdY.height = 64u;
        tdY.storageMode = MTLStorageModeShared; tdY.usage = 1u;
        MockTexDesc *tdCbCr = [[MockTexDesc alloc] init];
        tdCbCr.pixelFormat = 30u; /* RG8Unorm */
        tdCbCr.width = 32u; tdCbCr.height = 32u;
        tdCbCr.storageMode = MTLStorageModeShared; tdCbCr.usage = 1u;

        uint32_t expBeforeYuv = backend.exportIOSurfCount;
        uint32_t impBeforeYuv = backend.importIOSurfCount;
        uint32_t repBeforeYuv = backend.replaceRegionCount;
        KidoVirtioMTLTexture *texY = [dev newTextureWithDescriptor:tdY iosurface:&surfYuv plane:0];
        KidoVirtioMTLTexture *texCbCr = [dev newTextureWithDescriptor:tdCbCr iosurface:&surfYuv plane:1];
        assert(texY != nil && texCbCr != nil);
        assert(texY->_hasIOSurfaceToken && texCbCr->_hasIOSurfaceToken);
        assert(backend.exportIOSurfCount == expBeforeYuv + 2u);
        assert(backend.importIOSurfCount == impBeforeYuv);
        assert(backend.replaceRegionCount == repBeforeYuv + 2u);
        assert(surfYuv.planeHasToken[0] && surfYuv.planeHasToken[1]);
        assert(surfYuv.planeHasSyncedSeed[0] && surfYuv.planeSyncedSeed[0] == 1u);
        assert(surfYuv.planeHasSyncedSeed[1] && surfYuv.planeSyncedSeed[1] == 1u);

        /* Plane 0 CPU readback bumps surface-wide seed 1 -> 2; plane 1 synced seed advances too
         * so plane 1 does NOT spuriously overwrite GPU contents from stale CPU RAM. */
        uint32_t repBeforeYuvSync = backend.replaceRegionCount;
        [texY kidoSyncToIOSurfaceForce:YES];
        assert(surfYuv.seed == 2u);
        assert(surfYuv.planeSyncedSeed[0] == 2u && surfYuv.planeSyncedSeed[1] == 2u);
        [texCbCr kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == repBeforeYuvSync);

        /* Subsequent CPU write bumps seed 2 -> 3: both planes still upload independently. */
        surfYuv.seed = 3u;
        [texY kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == repBeforeYuvSync + 1u);
        [texCbCr kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == repBeforeYuvSync + 2u);

        /* RenderBox-style CPU-readback IOSurface with KMTL_FEAT_IOSURFACE active. */
        MockIOSurface surfRb;
        memset(&surfRb, 0, sizeof(surfRb));
        surfRb.width = 64u; surfRb.height = 64u; surfRb.bpr = 256u;
        surfRb.fourcc = 0x42475241u;
        surfRb.seed = 0u;
        surfRb.pixels = pixGpu;
        surfRb.allocSize = 16384u;
        surfRb.needsCPUReadback = YES;
        surfRb.bumpSeedOnWriteUnlock = YES;

        KidoVirtioMTLTexture *texRb = [dev newTextureWithDescriptor:td iosurface:&surfRb plane:0];
        assert(texRb != nil && texRb->_hasIOSurfaceToken && texRb->_iosurfaceNeedsCPUReadback);
        uint32_t repBeforeRb = backend.replaceRegionCount;
        uint32_t getBeforeRb = backend.getBytesCount;
        KidoVirtioMTLCommandBuffer *cbRb = [q commandBuffer];
        MockRenderPassDesc *rpRb = [[MockRenderPassDesc alloc] init];
        ((MockRPColorAttach *)rpRb.colorAttachments[0]).texture = texRb;
        ((MockRPColorAttach *)rpRb.colorAttachments[0]).loadAction = 2u;
        ((MockRPColorAttach *)rpRb.colorAttachments[0]).storeAction = 1u;
        KidoVirtioMTLRenderCommandEncoder *reRb = [cbRb renderCommandEncoderWithDescriptor:rpRb];
        [reRb endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 2ULL, __ATOMIC_RELEASE);
        [cbRb commit];
        [cbRb waitUntilCompleted];
        assert(backend.getBytesCount == getBeforeRb + 1u);
        assert(surfRb.seed == 1u && surfRb.planeSyncedSeed[0] == 1u);
        [texRb kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == repBeforeRb);

        KVM_RELEASE(rpRb);
        KVM_RELEASE(texRb);
        KVM_RELEASE(tdCbCr);
        KVM_RELEASE(tdY);

        free(pixCpu);
        free(pixGpu);

        KVM_RELEASE(rp);
        KVM_RELEASE(q);
        KVM_RELEASE(texCpuImp);
        KVM_RELEASE(texCpuExp);
        KVM_RELEASE(texGpuImp);
        KVM_RELEASE(texGpuExp);
        KVM_RELEASE(td);
        KVM_RELEASE(rpsoB);
        KVM_RELEASE(rpdB);
        KVM_RELEASE(rpsoA2);
        KVM_RELEASE(rpsoA1);
        KVM_RELEASE(rpdA);
        KVM_RELEASE(vd);
        KVM_RELEASE(lfB);
        KVM_RELEASE(lfA);
        KVM_RELEASE(visB);
        KVM_RELEASE(visA);
        KVM_RELEASE(fFn);
        KVM_RELEASE(vFn);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestTextureViewSwizzleAndPooledIOSurfaceImport(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    for (uint8_t i = 0; i < KMTL_IOSURFACE_TOKEN_LEN; i++)
        backend.exportedToken[i] = (uint8_t)(0xB0u + i);

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, YES);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x8888u options:0];
        assert(dev != nil);

        MockTexDesc *td = [[MockTexDesc alloc] init];
        td.textureType = MTLTextureType2D;
        td.pixelFormat = 10u; /* R8Unorm */
        td.width = 32u;
        td.height = 32u;
        td.depth = 1u;
        td.mipmapLevelCount = 1u;
        td.sampleCount = 1u;
        td.arrayLength = 1u;
        td.usage = 0x11u;
        MTLTextureSwizzleChannels bgraSw = { 4u, 3u, 2u, 5u };
        td.swizzle = bgraSw;
        KidoVirtioMTLTexture *parentTex = [dev newTextureWithDescriptor:td];
        assert(parentTex != nil);
        assert((backend.lastTexFlags & KMTL_TEX_DESC_FLAG_SWIZZLE) != 0u);

        KidoVirtioMTLTexture *inheritedView = [parentTex newTextureViewWithPixelFormat:1u];
        assert(inheritedView != nil);
        assert((backend.lastTexFlags & KMTL_TEX_DESC_FLAG_VIEW) != 0u);
        assert((backend.lastTexFlags & KMTL_TEX_DESC_FLAG_SWIZZLE) == 0u);
        MTLTextureSwizzleChannels inhSw = [inheritedView swizzle];
        assert(inhSw.red == 4u && inhSw.green == 3u && inhSw.blue == 2u && inhSw.alpha == 5u);

        MTLTextureSwizzleChannels overlaySw = { 3u, 2u, 0u, 1u };
        KidoVirtioMTLTexture *composedView =
            [parentTex newTextureViewWithPixelFormat:10u
                                         textureType:MTLTextureType2D
                                              levels:NSMakeRange(0, 1)
                                              slices:NSMakeRange(0, 1)
                                             swizzle:overlaySw];
        assert(composedView != nil);
        assert((backend.lastTexFlags & KMTL_TEX_DESC_FLAG_SWIZZLE) != 0u);
        assert(backend.lastTexSwizzle[0] == 3u && backend.lastTexSwizzle[1] == 2u &&
               backend.lastTexSwizzle[2] == 0u && backend.lastTexSwizzle[3] == 1u);
        MTLTextureSwizzleChannels compSw = [composedView swizzle];
        assert(compSw.red == 3u && compSw.green == 4u && compSw.blue == 0u && compSw.alpha == 1u);

        uint8_t *pix = (uint8_t *)calloc(1, 16384u);
        MockIOSurface surf;
        memset(&surf, 0, sizeof(surf));
        surf.width = 64u; surf.height = 64u; surf.bpr = 256u;
        surf.fourcc = 0x42475241u;
        surf.pixels = pix;
        surf.allocSize = 16384u;

        MockTexDesc *tdFull = [[MockTexDesc alloc] init];
        tdFull.textureType = MTLTextureType2D;
        tdFull.pixelFormat = 80u;
        tdFull.width = 64u;
        tdFull.height = 64u;
        tdFull.depth = 1u;
        tdFull.mipmapLevelCount = 1u;
        tdFull.sampleCount = 1u;
        tdFull.arrayLength = 1u;
        tdFull.usage = 0x15u;
        KidoVirtioMTLTexture *expTex = [dev newTextureWithDescriptor:tdFull iosurface:&surf plane:0];
        assert(expTex != nil && expTex->_hasIOSurfaceToken);

        MockTexDesc *tdSub = [[MockTexDesc alloc] init];
        tdSub.textureType = MTLTextureType2D;
        tdSub.pixelFormat = 80u;
        tdSub.width = 38u;
        tdSub.height = 26u;
        tdSub.depth = 1u;
        tdSub.mipmapLevelCount = 1u;
        tdSub.sampleCount = 1u;
        tdSub.arrayLength = 1u;
        tdSub.usage = 0x15u;
        uint32_t destroyBefore = backend.destroyTexCount;
        uint32_t createBefore = backend.createTexCount;
        uint32_t exportBefore = backend.exportIOSurfCount;
        uint8_t savedToken[KMTL_IOSURFACE_TOKEN_LEN];
        memcpy(savedToken, surf.token, KMTL_IOSURFACE_TOKEN_LEN);
        KidoVirtioMTLTexture *subTex = [dev newTextureWithDescriptor:tdSub iosurface:&surf plane:0];
        assert(subTex != nil);
        assert([subTex width] == 38u && [subTex height] == 26u);
        assert(!subTex->_hasIOSurfaceToken);
        assert(subTex->_iosurfaceNeedsUpload);
        assert(backend.destroyTexCount == destroyBefore + 1u);
        assert(backend.createTexCount == createBefore + 1u);
        assert(backend.exportIOSurfCount == exportBefore);
        assert(surf.hasToken);
        assert(memcmp(surf.token, savedToken, KMTL_IOSURFACE_TOKEN_LEN) == 0);

        MockTexDesc *tdSrgb = [[MockTexDesc alloc] init];
        tdSrgb.textureType = MTLTextureType2D;
        tdSrgb.pixelFormat = 81u;
        tdSrgb.width = 64u;
        tdSrgb.height = 64u;
        tdSrgb.depth = 1u;
        tdSrgb.mipmapLevelCount = 1u;
        tdSrgb.sampleCount = 1u;
        tdSrgb.arrayLength = 1u;
        tdSrgb.usage = 0x15u;
        uint32_t importBefore = backend.importIOSurfCount;
        uint32_t destroyBeforeSrgb = backend.destroyTexCount;
        KidoVirtioMTLTexture *srgbTex = [dev newTextureWithDescriptor:tdSrgb iosurface:&surf plane:0];
        assert(srgbTex != nil);
        assert(backend.importIOSurfCount == importBefore + 1u);
        assert(backend.exportIOSurfCount == exportBefore);
        assert(backend.destroyTexCount == destroyBeforeSrgb);
        assert([srgbTex pixelFormat] == 81u);
        assert([srgbTex parentTexture] != nil);
        assert([srgbTex iosurface] == &surf);
        assert((backend.lastTexFlags & KMTL_TEX_DESC_FLAG_VIEW) != 0u);

        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);
        uint32_t getBefore1 = backend.getBytesCount;
        KidoVirtioMTLCommandBuffer *cbSync = [q commandBuffer];
        KidoVirtioMTLBlitCommandEncoder *be = [cbSync blitCommandEncoder];
        [be synchronizeResource:expTex];
        [be endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        [cbSync commit];
        [cbSync waitUntilCompleted];
        assert(backend.getBytesCount == getBefore1 + 1u);
        assert(!expTex->_iosurfaceNeedsCPUReadback);

        uint32_t getBefore2 = backend.getBytesCount;
        KidoVirtioMTLCommandBuffer *cbGpu = [q commandBuffer];
        MockRenderPassDesc *rp = [[MockRenderPassDesc alloc] init];
        ((MockRPColorAttach *)rp.colorAttachments[0]).texture = expTex;
        ((MockRPColorAttach *)rp.colorAttachments[0]).loadAction = 2u;
        ((MockRPColorAttach *)rp.colorAttachments[0]).storeAction = 1u;
        KidoVirtioMTLRenderCommandEncoder *re = [cbGpu renderCommandEncoderWithDescriptor:rp];
        [re endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 2ULL, __ATOMIC_RELEASE);
        [cbGpu commit];
        [cbGpu waitUntilCompleted];
        assert(backend.getBytesCount == getBefore2);

        KVM_RELEASE(rp);
        KVM_RELEASE(q);
        KVM_RELEASE(srgbTex);
        KVM_RELEASE(tdSrgb);
        KVM_RELEASE(subTex);
        KVM_RELEASE(tdSub);
        KVM_RELEASE(expTex);
        KVM_RELEASE(tdFull);
        free(pix);
        KVM_RELEASE(composedView);
        KVM_RELEASE(inheritedView);
        KVM_RELEASE(parentTex);
        KVM_RELEASE(td);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestExternalDMAIOSurfaceCoherenceAndPoolReuse(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.enableKernelPageOff = YES;
    backend.matchExportedTexDescOnImport = YES;
    backend.exportedTexDesc.width = 64u;
    backend.exportedTexDesc.height = 64u;
    backend.exportedTexDesc.pixel_format = 10u;
    for (uint8_t i = 0; i < KMTL_IOSURFACE_TOKEN_LEN; i++)
        backend.exportedToken[i] = (uint8_t)(0xC0u + i);

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, YES);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x9999u options:0];
        assert(dev != nil);

        /* 1. Newly allocated zero-filled 420f IOSurface with seed == 0 performs zero initial upload,
         * then detects first DMA write (seed still 0) and subsequent pooled tile rewrites. */
        uint8_t *planeY = (uint8_t *)calloc(1, 64u * 64u);
        uint8_t *planeUV = (uint8_t *)calloc(1, 32u * 64u);
        assert(planeY != NULL && planeUV != NULL);

        MockIOSurface surfTile;
        memset(&surfTile, 0, sizeof(surfTile));
        surfTile.width = 64u; surfTile.height = 64u; surfTile.bpr = 64u;
        surfTile.fourcc = 0x34323066u; /* '420f' */
        surfTile.seed = 0u;
        surfTile.surfaceID = 42u;
        surfTile.planeCount = 2u;
        surfTile.pixels = planeY;
        surfTile.allocSize = 64u * 64u;
        surfTile.planePixels[0] = planeY;
        surfTile.planePixels[1] = planeUV;
        surfTile.planeBpr[0] = 64u;
        surfTile.planeBpr[1] = 64u;
        surfTile.planeAllocSize[0] = 64u * 64u;
        surfTile.planeAllocSize[1] = 32u * 64u;

        MockTexDesc *tdY = [[MockTexDesc alloc] init];
        tdY.textureType = MTLTextureType2D;
        tdY.pixelFormat = 10u; /* R8Unorm */
        tdY.width = 64u; tdY.height = 64u;
        tdY.storageMode = MTLStorageModeShared;
        tdY.usage = 1u; /* ShaderRead ONLY */

        MockTexDesc *tdUV = [[MockTexDesc alloc] init];
        tdUV.textureType = MTLTextureType2D;
        tdUV.pixelFormat = 30u; /* RG8Unorm */
        tdUV.width = 32u; tdUV.height = 32u;
        tdUV.storageMode = MTLStorageModeShared;
        tdUV.usage = 1u; /* ShaderRead ONLY */

        KidoVirtioMTLTexture *texY = [dev newTextureWithDescriptor:tdY iosurface:&surfTile plane:0];
        KidoVirtioMTLTexture *texUV = [dev newTextureWithDescriptor:tdUV iosurface:&surfTile plane:1];
        assert(texY != nil && texUV != nil);
        assert(texY->_hasIOSurfaceToken && texUV->_hasIOSurfaceToken);
        assert(texY->_iosurfaceCheckDMAContent && texUV->_iosurfaceCheckDMAContent);
        /* Declared usage preserves ShaderRead-only without forcing ShaderWrite. */
        assert([texY usage] == 1u && !texY->_explicitShaderWrite);
        assert([texUV usage] == 1u && !texUV->_explicitShaderWrite);
        /* Empty zero-filled surface needs zero initial uploads. */
        assert(backend.replaceRegionCount == 0u);

        /* DMA writes tile 0 into guest RAM while IOSurfaceGetSeed stays 0. */
        memset(planeY, 0x80, 64u * 64u);
        memset(planeUV, 0x7F, 32u * 64u);
        [texY kidoSyncFromIOSurfaceIfNeeded];
        [texUV kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == 2u);

        /* Re-reading unchanged tile 0 performs zero redundant uploads (same wrapper & imported wrapper). */
        [texY kidoSyncFromIOSurfaceIfNeeded];
        [texUV kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == 2u);

        KidoVirtioMTLTexture *texYImp = [dev newTextureWithDescriptor:tdY iosurface:&surfTile plane:0];
        assert(texYImp != nil && texYImp->_hasIOSurfaceToken && texYImp->_iosurfaceCheckDMAContent);
        [texYImp kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == 2u);

        /* Binding texY & texUV as fragment textures in a render pass (read-only) must NOT mark
         * the IOSurface GPU-dirty in kernel pageOff or suppress future pool-reuse DMA uploads. */
        MockIOSurface surfOut;
        memset(&surfOut, 0, sizeof(surfOut));
        uint8_t *outPix = (uint8_t *)calloc(1, 64u * 64u * 4u);
        assert(outPix != NULL);
        surfOut.width = 64u; surfOut.height = 64u; surfOut.bpr = 256u;
        surfOut.fourcc = 0x42475241u; /* 'BGRA' */
        surfOut.surfaceID = 43u;
        surfOut.pixels = outPix;
        surfOut.allocSize = 64u * 64u * 4u;
        MockTexDesc *tdOut = [[MockTexDesc alloc] init];
        tdOut.textureType = MTLTextureType2D;
        tdOut.pixelFormat = 80u;
        tdOut.width = 64u; tdOut.height = 64u;
        tdOut.storageMode = MTLStorageModePrivate;
        tdOut.usage = 5u;
        KidoVirtioMTLTexture *texOut = [dev newTextureWithDescriptor:tdOut iosurface:&surfOut plane:0];
        assert(texOut != nil && !texOut->_iosurfaceCheckDMAContent);

        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        MockRenderPassDesc *rp = [[MockRenderPassDesc alloc] init];
        ((MockRPColorAttach *)rp.colorAttachments[0]).texture = texOut;
        ((MockRPColorAttach *)rp.colorAttachments[0]).loadAction = 2u;
        ((MockRPColorAttach *)rp.colorAttachments[0]).storeAction = 1u;
        KidoVirtioMTLRenderCommandEncoder *re = [cb renderCommandEncoderWithDescriptor:rp];
        [re setFragmentTexture:texY atIndex:0];
        [re setFragmentTexture:texUV atIndex:1];
        [re endEncoding];
        uint32_t dirtyBefore = backend.markDirtyCount;
        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        [cb commit];
        [cb waitUntilCompleted];
        /* Only texOut (surfaceID 43) should be marked GPU-dirty; texY/texUV must stay clean. */
        assert(backend.markDirtyCount == dirtyBefore + 1u);
        assert(backend.lastDirtyReq.surface_id == 43u);
        assert(!texY->_iosurfaceGPUWritten && !texUV->_iosurfaceGPUWritten);

        /* Pool reuse: DMA writes tile 1 into the SAME IOSurface with seed STILL 0. */
        memset(planeY, 0xC4, 64u * 64u);
        memset(planeUV, 0x3A, 32u * 64u);
        [texYImp kidoSyncFromIOSurfaceIfNeeded];
        [texUV kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == 4u);
        /* Original wrapper sees cross-process synced hash updated by texYImp -> no duplicate upload. */
        [texY kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == 4u);

        /* 2. Pre-populated 444f HEIC tile (seed == 0 already containing non-zero DMA pixels
         * before Metal ever wraps it) uploads immediately on initial wrap. */
        uint8_t *tile444Y = (uint8_t *)malloc(64u * 64u);
        assert(tile444Y != NULL);
        memset(tile444Y, 0x62, 64u * 64u);
        MockIOSurface surf444;
        memset(&surf444, 0, sizeof(surf444));
        surf444.width = 64u; surf444.height = 64u; surf444.bpr = 64u;
        surf444.fourcc = 0x34343466u; /* '444f' */
        surf444.seed = 0u;
        surf444.planeCount = 2u;
        surf444.pixels = tile444Y;
        surf444.allocSize = 64u * 64u;
        uint32_t repBefore444 = backend.replaceRegionCount;
        tdY.usage = 0u; /* MTLTextureUsageUnknown */
        KidoVirtioMTLTexture *tex444 = [dev newTextureWithDescriptor:tdY iosurface:&surf444 plane:0];
        assert(tex444 != nil && tex444->_iosurfaceCheckDMAContent);
        assert(!tex444->_explicitShaderWrite);
        assert(backend.replaceRegionCount == repBefore444 + 1u);

        /* Binding usage=0 YUV texture in a compute encoder for read must NOT mark GPU-written. */
        KidoVirtioMTLCommandBuffer *cbComp = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *ce = [cbComp computeCommandEncoder];
        [ce setTexture:tex444 atIndex:0];
        [ce endEncoding];
        uint32_t dirtyBeforeComp = backend.markDirtyCount;
        __atomic_store_n(&backend.compSlots[0].completed_seq, 2ULL, __ATOMIC_RELEASE);
        [cbComp commit];
        [cbComp waitUntilCompleted];
        assert(backend.markDirtyCount == dirtyBeforeComp);
        assert(!tex444->_iosurfaceGPUWritten);

        /* Genuine GPU render-target write to tex444 sets GPU_WRITTEN and suppresses guest RAM lock. */
        KidoVirtioMTLCommandBuffer *cbWrite = [q commandBuffer];
        MockRenderPassDesc *rpYuv = [[MockRenderPassDesc alloc] init];
        ((MockRPColorAttach *)rpYuv.colorAttachments[0]).texture = tex444;
        ((MockRPColorAttach *)rpYuv.colorAttachments[0]).loadAction = 2u;
        ((MockRPColorAttach *)rpYuv.colorAttachments[0]).storeAction = 1u;
        KidoVirtioMTLRenderCommandEncoder *reYuv = [cbWrite renderCommandEncoderWithDescriptor:rpYuv];
        [reYuv endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 3ULL, __ATOMIC_RELEASE);
        [cbWrite commit];
        [cbWrite waitUntilCompleted];
        assert(tex444->_iosurfaceGPUWritten);
        surf444.seed = backend.nextPageOffSeed;
        surf444.planeSyncedSeed[0] = backend.nextPageOffSeed;
        uint32_t locksBefore = backend.lockBaseReadOnlyCount;
        uint32_t repBeforeGpu = backend.replaceRegionCount;
        memset(tile444Y, 0xEE, 64u * 64u);
        [tex444 kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.lockBaseReadOnlyCount == locksBefore);
        assert(backend.replaceRegionCount == repBeforeGpu);

        /* 3. Strided sub-rect non-exported fallback (hasToken == NO, bpr > tightRow):
         * padding bytes must be ignored, while active pixel changes re-upload on seed == 0. */
        uint8_t *stridedBuf = (uint8_t *)calloc(1, 32u * 128u);
        assert(stridedBuf != NULL);
        for (uint32_t row = 0; row < 32u; row++)
            memset(stridedBuf + row * 128u, 0x41, 40u);
        MockIOSurface surfSub;
        memset(&surfSub, 0, sizeof(surfSub));
        surfSub.width = 64u; surfSub.height = 64u; surfSub.bpr = 128u;
        surfSub.fourcc = 0x34323066u; /* '420f' */
        surfSub.seed = 0u;
        surfSub.pixels = stridedBuf;
        surfSub.allocSize = 32u * 128u;
        /* Export full token first so sub-rect wrap takes the non-exported dimMismatch path. */
        MockTexDesc *tdFull64 = [[MockTexDesc alloc] init];
        tdFull64.textureType = MTLTextureType2D; tdFull64.pixelFormat = 10u;
        tdFull64.width = 64u; tdFull64.height = 64u; tdFull64.usage = 1u;
        KidoVirtioMTLTexture *fullHold = [dev newTextureWithDescriptor:tdFull64 iosurface:&surfSub plane:0];
        assert(fullHold != nil && fullHold->_hasIOSurfaceToken);

        MockTexDesc *tdSub40 = [[MockTexDesc alloc] init];
        tdSub40.textureType = MTLTextureType2D; tdSub40.pixelFormat = 10u;
        tdSub40.width = 40u; tdSub40.height = 32u; tdSub40.usage = 1u;
        KidoVirtioMTLTexture *subTex = [dev newTextureWithDescriptor:tdSub40 iosurface:&surfSub plane:0];
        assert(subTex != nil && !subTex->_hasIOSurfaceToken && subTex->_iosurfaceCheckDMAContent);
        uint32_t repBeforeSub = backend.replaceRegionCount;
        [subTex kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == repBeforeSub + 1u);
        /* Mutating ONLY padding bytes [40..127] must NOT trigger a re-upload. */
        for (uint32_t row = 0; row < 32u; row++)
            memset(stridedBuf + row * 128u + 40u, 0xFE, 88u);
        [subTex kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == repBeforeSub + 1u);
        /* Mutating an active pixel byte with seed STILL 0 MUST trigger a re-upload. */
        stridedBuf[5u * 128u + 12u] = 0x99u;
        [subTex kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.replaceRegionCount == repBeforeSub + 2u);

        /* 4. Single-plane BGRA: displayable stays unchecked, non-displayable read-only checks DMA. */
        uint8_t *bgraPix = (uint8_t *)malloc(64u * 64u * 4u);
        assert(bgraPix != NULL);
        memset(bgraPix, 0x55, 64u * 64u * 4u);
        MockIOSurface surfBgraRo;
        memset(&surfBgraRo, 0, sizeof(surfBgraRo));
        surfBgraRo.width = 64u; surfBgraRo.height = 64u; surfBgraRo.bpr = 256u;
        surfBgraRo.fourcc = 0x42475241u;
        surfBgraRo.seed = 0u;
        surfBgraRo.pixels = bgraPix;
        surfBgraRo.allocSize = 64u * 64u * 4u;
        MockTexDesc *tdBgraRo = [[MockTexDesc alloc] init];
        tdBgraRo.textureType = MTLTextureType2D; tdBgraRo.pixelFormat = 80u;
        tdBgraRo.width = 64u; tdBgraRo.height = 64u; tdBgraRo.usage = 1u;
        uint32_t repBeforeBgra = backend.replaceRegionCount;
        KidoVirtioMTLTexture *texBgraRo = [dev newTextureWithDescriptor:tdBgraRo iosurface:&surfBgraRo plane:0];
        assert(texBgraRo != nil && texBgraRo->_iosurfaceCheckDMAContent);
        assert(backend.replaceRegionCount == repBeforeBgra + 1u);

        MockIOSurface surfDisp;
        memset(&surfDisp, 0, sizeof(surfDisp));
        surfDisp.width = 64u; surfDisp.height = 64u; surfDisp.bpr = 256u;
        surfDisp.fourcc = 0x42475241u;
        surfDisp.seed = 0u;
        surfDisp.isDisplayable = YES;
        surfDisp.pixels = bgraPix;
        surfDisp.allocSize = 64u * 64u * 4u;
        uint32_t repBeforeDisp = backend.replaceRegionCount;
        KidoVirtioMTLTexture *texDisp = [dev newTextureWithDescriptor:tdBgraRo iosurface:&surfDisp plane:0];
        assert(texDisp != nil && !texDisp->_iosurfaceCheckDMAContent);
        assert(backend.replaceRegionCount == repBeforeDisp);

        /* 5. Edge-case guards: strided hash invalid stride/overflow, cross-process
         * non-YUV GPU_WRITTEN -> CPU -> GPU sync, tight sub-rect readback, and
         * A8Unorm-over-R8Unorm read-only view _explicitShaderWrite clearing. */
        uint8_t tinyRow[16];
        memset(tinyRow, 0x33, sizeof(tinyRow));
        assert(KvmChunkHashStrided64(tinyRow, 8u, 2u, 4u) == 0ULL);
        assert(KvmChunkHashStrided64(tinyRow, 8u, 2u, 0u) == 0ULL);
        assert(KvmChunkHashStrided64(tinyRow, SIZE_MAX / 2u + 1u, 2u, SIZE_MAX / 2u + 1u) == 0ULL);

        /* Cross-process non-YUV wrapper imported while GPU_WRITTEN is set must remain
         * tracked so subsequent GPU writes update SyncState instead of leaving stale HAS_HASH. */
        [texBgraRo kidoMarkIOSurfaceGPUWritten];
        assert(texBgraRo->_iosurfaceGPUWritten);
        backend.exportedTexDesc.pixel_format = 80u;
        MockTexDesc *tdBgraImp = [[MockTexDesc alloc] init];
        tdBgraImp.textureType = MTLTextureType2D; tdBgraImp.pixelFormat = 80u;
        tdBgraImp.width = 64u; tdBgraImp.height = 64u; tdBgraImp.usage = 5u;
        KidoVirtioMTLTexture *texBgraImp = [dev newTextureWithDescriptor:tdBgraImp iosurface:&surfBgraRo plane:0];
        assert(texBgraImp != nil && texBgraImp->_iosurfaceCheckDMAContent && texBgraImp->_iosurfaceGPUWritten);
        /* CPU update clears GPU_WRITTEN via texBgraRo; texBgraImp GPU write restores it. */
        surfBgraRo.seed = 2u;
        memset(bgraPix, 0x77, 64u * 64u * 4u);
        [texBgraRo kidoSyncFromIOSurfaceIfNeeded];
        assert(!texBgraRo->_iosurfaceGPUWritten);
        [texBgraImp kidoMarkIOSurfaceGPUWritten];
        uint32_t locksAfterImpGpu = backend.lockBaseReadOnlyCount;
        [texBgraRo kidoSyncFromIOSurfaceIfNeeded];
        assert(backend.lockBaseReadOnlyCount == locksAfterImpGpu);

        /* Tightly allocated strided sub-rect ((h-1)*bpr + tightRow == allocSz < h*bpr)
         * must still read back and clear _iosurfaceGPUWritten on kidoSyncToIOSurfaceForce:YES. */
        surfSub.allocSize = 31u * 128u + 40u;
        subTex->_iosurfaceGPUWritten = YES;
        subTex->_iosurfaceNeedsCPUReadback = YES;
        [subTex kidoSyncToIOSurfaceForce:YES];
        assert(!subTex->_iosurfaceGPUWritten);
        assert(subTex->_iosurfaceHasSyncedHash);

        /* A8Unorm (1) view over an explicit-ShaderWrite R8Unorm (10) YUV texture clears
         * ShaderWrite so binding the view cannot mark the surface GPU-written. */
        backend.exportedTexDesc.pixel_format = 10u;
        MockTexDesc *tdR8Sw = [[MockTexDesc alloc] init];
        tdR8Sw.textureType = MTLTextureType2D; tdR8Sw.pixelFormat = 10u;
        tdR8Sw.width = 64u; tdR8Sw.height = 64u; tdR8Sw.usage = 3u; /* ShaderRead | ShaderWrite */
        KidoVirtioMTLTexture *texR8Sw = [dev newTextureWithDescriptor:tdR8Sw iosurface:&surf444 plane:0];
        assert(texR8Sw != nil && texR8Sw->_explicitShaderWrite);
        KidoVirtioMTLTexture *a8View = (KidoVirtioMTLTexture *)[texR8Sw newTextureViewWithPixelFormat:1u
                                                                                         textureType:MTLTextureType2D
                                                                                              levels:NSMakeRange(0, 1)
                                                                                              slices:NSMakeRange(0, 1)];
        assert(a8View != nil && !a8View->_explicitShaderWrite);

        KVM_RELEASE(a8View);
        KVM_RELEASE(texR8Sw);
        KVM_RELEASE(tdR8Sw);
        KVM_RELEASE(texBgraImp);
        KVM_RELEASE(tdBgraImp);
        KVM_RELEASE(texDisp);
        KVM_RELEASE(texBgraRo);
        KVM_RELEASE(tdBgraRo);
        KVM_RELEASE(subTex);
        KVM_RELEASE(tdSub40);
        KVM_RELEASE(fullHold);
        KVM_RELEASE(tdFull64);
        KVM_RELEASE(rpYuv);
        KVM_RELEASE(tex444);
        KVM_RELEASE(rp);
        KVM_RELEASE(q);
        KVM_RELEASE(texOut);
        KVM_RELEASE(tdOut);
        KVM_RELEASE(texYImp);
        KVM_RELEASE(texUV);
        KVM_RELEASE(texY);
        KVM_RELEASE(tdUV);
        KVM_RELEASE(tdY);
        free(bgraPix);
        free(stridedBuf);
        free(tile444Y);
        free(outPix);
        free(planeUV);
        free(planeY);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

void
KvmRunCoherenceTests(void)
{
    TestWindowServerAndCoherenceFallback();
    TestLinkedVisibleFunctionsAndTokenSeedCoherence();
    TestTextureViewSwizzleAndPooledIOSurfaceImport();
    TestExternalDMAIOSurfaceCoherenceAndPoolReuse();
}
