/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMetalTestCommon.h"
#include <sys/mman.h>
#include <unistd.h>

static void
TestSubRectTextureTransfersAndReadOnlyNoCopy(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, YES);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x9999u options:0];
        assert(dev != nil);

        MockTexDesc *td = [[MockTexDesc alloc] init];
        td.textureType = MTLTextureType2D;
        td.pixelFormat = 80u; /* BGRA8Unorm, 4 bpp */
        td.width = 16u;
        td.height = 16u;
        td.depth = 1u;
        td.mipmapLevelCount = 1u;
        td.sampleCount = 1u;
        td.arrayLength = 1u;
        td.usage = 1u | 4u;
        KidoVirtioMTLTexture *tex = [dev newTextureWithDescriptor:td];
        assert(tex != nil);

        /* Exact sub-rect replaceRegion: 2x2 BGRA8 (tight_row=8) with bpr=64 -> exact size 72 B.
         * Under ASan, allocating exactly 72 B catches any bpr * rows (128 B) overrun immediately. */
        size_t exactUploadLen = (2u - 1u) * 64u + 8u; /* 72 bytes */
        uint8_t *tightUp = (uint8_t *)malloc(exactUploadLen);
        assert(tightUp != NULL);
        memset(tightUp, 0xCC, exactUploadLen);
        for (size_t i = 0; i < 8u; i++) {
            tightUp[i] = (uint8_t)(0x10u + i);
            tightUp[64u + i] = (uint8_t)(0x20u + i);
        }
        MTLRegion subReg = { { 14u, 14u, 0u }, { 2u, 2u, 1u } };
        [tex replaceRegion:subReg mipmapLevel:0 withBytes:tightUp bytesPerRow:64u];
        assert(backend.lastReplaceDataLen == exactUploadLen);
        assert(backend.lastReplaceBpr == 64u);
        free(tightUp);

        /* Single-row sub-rect replaceRegion: 2x1 BGRA8 (tight_row=8) with bpr=64 -> exact size 8 B. */
        uint8_t *oneRow = (uint8_t *)malloc(8u);
        assert(oneRow != NULL);
        memset(oneRow, 0x7E, 8u);
        MTLRegion oneRowReg = { { 14u, 15u, 0u }, { 2u, 1u, 1u } };
        [tex replaceRegion:oneRowReg mipmapLevel:0 withBytes:oneRow bytesPerRow:64u];
        assert(backend.lastReplaceDataLen == 8u);
        free(oneRow);

        /* Strided sub-rect getBytes: 2x2 BGRA8 (tight_row=8) with bpr=64 into exact 72 B buffer.
         * Row gap [8..63] holds sentinel 0x55 and must remain completely untouched. */
        for (size_t i = 0; i < 16u; i++)
            backend.texShadow[i] = (uint8_t)(0xA0u + i);
        uint8_t *stridedDst = (uint8_t *)malloc(exactUploadLen);
        assert(stridedDst != NULL);
        memset(stridedDst, 0x55, exactUploadLen);
        [tex getBytes:stridedDst bytesPerRow:64u fromRegion:subReg mipmapLevel:0];
        assert(backend.lastGetBytesBpr == 8u);
        assert(backend.lastGetBytesDataLen == 16u);
        for (size_t i = 0; i < 8u; i++) {
            assert(stridedDst[i] == (uint8_t)(0xA0u + i));
            assert(stridedDst[64u + i] == (uint8_t)(0xA8u + i));
        }
        for (size_t i = 8u; i < 64u; i++) {
            assert(stridedDst[i] == 0x55u);
        }
        free(stridedDst);

        /* Read-only mmap noCopy buffer must NOT fault on completion write-back and stays async. */
        size_t pageSz = (size_t)getpagesize();
        void *roPage = mmap(NULL, pageSz, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        assert(roPage != MAP_FAILED);
        memset(roPage, 0x42, pageSz);
        assert(mprotect(roPage, pageSz, PROT_READ) == 0);

        KidoVirtioMTLBuffer *roBuf = [dev newBufferWithBytesNoCopy:roPage
                                                            length:256u
                                                           options:0u
                                                       deallocator:nil];
        assert(roBuf != nil);
        assert(roBuf->_isNoCopy == YES && roBuf->_noCopyReadOnly == YES);
        assert(backend.shmPool[0] == 0x42u);

        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *ce = [cb computeCommandEncoder];
        [ce setBuffer:roBuf offset:0 atIndex:0];
        [ce endEncoding];
        /* Simulate GPU modifying SHM contents; completion must skip memcpy to PROT_READ page. */
        backend.shmPool[0] = 0x99u;
        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        [cb commit];
        assert((backend.lastCommitFlags & KMTL_COMMIT_WAIT_COMPLETED) == 0ULL);
        [cb waitUntilCompleted];
        assert([cb status] == MTLCommandBufferStatusCompleted);
        assert(((const uint8_t *)roPage)[0] == 0x42u);

        KVM_RELEASE(q);
        KVM_RELEASE(roBuf);
        assert(munmap(roPage, pageSz) == 0);
        KVM_RELEASE(tex);
        KVM_RELEASE(td);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestIOSurfaceCommitAcceptShaderWriteAndBlitSync(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    for (uint8_t i = 0; i < KMTL_IOSURFACE_TOKEN_LEN; i++)
        backend.exportedToken[i] = (uint8_t)(0xC0u + i);

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, YES);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0xAAAAu options:0];
        assert(dev != nil);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        uint8_t *pix = (uint8_t *)calloc(1u, 16384u);
        assert(pix != NULL);
        MockIOSurface surf;
        memset(&surf, 0, sizeof(surf));
        surf.width = 64u; surf.height = 64u; surf.bpr = 256u;
        surf.fourcc = 0x42475241u;
        surf.seed = 1u;
        surf.pixels = pix;
        surf.allocSize = 16384u;

        MockTexDesc *td = [[MockTexDesc alloc] init];
        td.textureType = MTLTextureType2D;
        td.pixelFormat = 80u;
        td.width = 64u;
        td.height = 64u;
        td.usage = 0x1u | 0x2u | 0x4u; /* ShaderRead | ShaderWrite | RenderTarget */

        KidoVirtioMTLTexture *tex = [dev newTextureWithDescriptor:td iosurface:&surf plane:0];
        assert(tex != nil && tex->_hasIOSurfaceToken && surf.syncedSeed == 1u);

        /* 1. Uncommitted CB must NOT mark IOSurface GPU-written at encode time. */
        surf.seed = 5u;
        @autoreleasepool {
            KidoVirtioMTLCommandBuffer *cbDrop = [q commandBuffer];
            MockRenderPassDesc *rp = [[MockRenderPassDesc alloc] init];
            ((MockRPColorAttach *)rp.colorAttachments[0]).texture = tex;
            ((MockRPColorAttach *)rp.colorAttachments[0]).loadAction = 2u;
            ((MockRPColorAttach *)rp.colorAttachments[0]).storeAction = 1u;
            KidoVirtioMTLRenderCommandEncoder *re = [cbDrop renderCommandEncoderWithDescriptor:rp];
            [re endEncoding];
            KVM_RELEASE(rp);
        }
        assert(surf.syncedSeed == 1u);

        /* 2. Rejected commit must NOT mark IOSurface GPU-written. */
        backend.failNextCommit = YES;
        {
            KidoVirtioMTLCommandBuffer *cbFail = [q commandBuffer];
            MockRenderPassDesc *rp = [[MockRenderPassDesc alloc] init];
            ((MockRPColorAttach *)rp.colorAttachments[0]).texture = tex;
            ((MockRPColorAttach *)rp.colorAttachments[0]).loadAction = 2u;
            ((MockRPColorAttach *)rp.colorAttachments[0]).storeAction = 1u;
            KidoVirtioMTLRenderCommandEncoder *re = [cbFail renderCommandEncoderWithDescriptor:rp];
            [re endEncoding];
            [cbFail commit];
            assert([cbFail status] == MTLCommandBufferStatusError);
            KVM_RELEASE(rp);
        }
        assert(surf.syncedSeed == 1u);

        /* 3. Accepted commit marks GPU-written BEFORE committedHandler fires. */
        MockIOSurface *surfPtr = &surf;
        __block uint32_t seedSeenInCommittedHandler = 0u;
        {
            KidoVirtioMTLCommandBuffer *cbOk = [q commandBuffer];
            [cbOk addCommittedHandler:^(id buf) {
                (void)buf;
                seedSeenInCommittedHandler = surfPtr->syncedSeed;
            }];
            MockRenderPassDesc *rp = [[MockRenderPassDesc alloc] init];
            ((MockRPColorAttach *)rp.colorAttachments[0]).texture = tex;
            ((MockRPColorAttach *)rp.colorAttachments[0]).loadAction = 2u;
            ((MockRPColorAttach *)rp.colorAttachments[0]).storeAction = 1u;
            KidoVirtioMTLRenderCommandEncoder *re = [cbOk renderCommandEncoderWithDescriptor:rp];
            [re endEncoding];
            __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
            [cbOk commit];
            [cbOk waitUntilCompleted];
            KVM_RELEASE(rp);
        }
        assert(seedSeenInCommittedHandler == 5u && surf.syncedSeed == 5u);

        /* 4. Render vertex and fragment ShaderWrite textures are marked written & read back when needed. */
        MockIOSurface surfRw;
        memset(&surfRw, 0, sizeof(surfRw));
        surfRw.width = 64u; surfRw.height = 64u; surfRw.bpr = 256u;
        surfRw.fourcc = 0x42475241u;
        surfRw.seed = 0u;
        surfRw.pixels = pix;
        surfRw.allocSize = 16384u;
        surfRw.needsCPUReadback = YES;
        KidoVirtioMTLTexture *texFragSw = [dev newTextureWithDescriptor:td iosurface:&surfRw plane:0];
        assert(texFragSw != nil);

        MockTexDesc *rtTd = [[MockTexDesc alloc] init];
        rtTd.textureType = MTLTextureType2D; rtTd.pixelFormat = 80u;
        rtTd.width = 64u; rtTd.height = 64u; rtTd.depth = 1u; rtTd.usage = 4u;
        KidoVirtioMTLTexture *rtTex = [dev newTextureWithDescriptor:rtTd];
        assert(rtTex != nil);

        uint32_t getBeforeFragSw = backend.getBytesCount;
        {
            KidoVirtioMTLCommandBuffer *cbSw = [q commandBuffer];
            MockRenderPassDesc *rp = [[MockRenderPassDesc alloc] init];
            ((MockRPColorAttach *)rp.colorAttachments[0]).texture = rtTex;
            ((MockRPColorAttach *)rp.colorAttachments[0]).loadAction = 2u;
            ((MockRPColorAttach *)rp.colorAttachments[0]).storeAction = 1u;
            KidoVirtioMTLRenderCommandEncoder *re = [cbSw renderCommandEncoderWithDescriptor:rp];
            [re setFragmentTexture:texFragSw atIndex:0];
            [re endEncoding];
            [cbSw commit];
            [cbSw waitUntilCompleted];
            KVM_RELEASE(rp);
        }
        assert(backend.getBytesCount == getBeforeFragSw + 1u);

        uint32_t getBeforeVertSw = backend.getBytesCount;
        {
            KidoVirtioMTLCommandBuffer *cbSw = [q commandBuffer];
            MockRenderPassDesc *rp = [[MockRenderPassDesc alloc] init];
            ((MockRPColorAttach *)rp.colorAttachments[0]).texture = rtTex;
            ((MockRPColorAttach *)rp.colorAttachments[0]).loadAction = 2u;
            ((MockRPColorAttach *)rp.colorAttachments[0]).storeAction = 1u;
            KidoVirtioMTLRenderCommandEncoder *re = [cbSw renderCommandEncoderWithDescriptor:rp];
            [re setVertexTexture:texFragSw atIndex:0];
            [re endEncoding];
            [cbSw commit];
            [cbSw waitUntilCompleted];
            KVM_RELEASE(rp);
        }
        assert(backend.getBytesCount == getBeforeVertSw + 1u);

        /* 5. Blit destinations (copyFromBuffer, copyFromTexture, generateMipmaps) sync from CPU
         *    BEFORE marking GPU-written so partial blits preserve untouched CPU pixels. */
        KidoVirtioMTLBuffer *srcBuf = [dev newBufferWithLength:256u options:0u];
        surf.seed = 6u; /* CPU dirtied full surface; syncedSeed is still 5 */
        uint32_t repBeforeBlit1 = backend.replaceRegionCount;
        {
            KidoVirtioMTLCommandBuffer *cbB1 = [q commandBuffer];
            KidoVirtioMTLBlitCommandEncoder *be = [cbB1 blitCommandEncoder];
            MTLSize sz = { 8u, 8u, 1u };
            MTLOrigin org = { 0u, 0u, 0u };
            [be copyFromBuffer:srcBuf sourceOffset:0 sourceBytesPerRow:32 sourceBytesPerImage:0
                    sourceSize:sz toTexture:tex destinationSlice:0 destinationLevel:0 destinationOrigin:org];
            [be endEncoding];
            assert(backend.replaceRegionCount == repBeforeBlit1 + 1u);
            __atomic_store_n(&backend.compSlots[0].completed_seq, 2ULL, __ATOMIC_RELEASE);
            [cbB1 commit];
            [cbB1 waitUntilCompleted];
        }
        assert(surf.syncedSeed == 6u);

        surf.seed = 7u;
        uint32_t repBeforeBlit2 = backend.replaceRegionCount;
        {
            KidoVirtioMTLCommandBuffer *cbB2 = [q commandBuffer];
            KidoVirtioMTLBlitCommandEncoder *be = [cbB2 blitCommandEncoder];
            MTLSize sz = { 8u, 8u, 1u };
            MTLOrigin org = { 0u, 0u, 0u };
            [be copyFromTexture:rtTex sourceSlice:0 sourceLevel:0 sourceOrigin:org sourceSize:sz
                      toTexture:tex destinationSlice:0 destinationLevel:0 destinationOrigin:org];
            [be endEncoding];
            assert(backend.replaceRegionCount == repBeforeBlit2 + 1u);
            __atomic_store_n(&backend.compSlots[0].completed_seq, 3ULL, __ATOMIC_RELEASE);
            [cbB2 commit];
            [cbB2 waitUntilCompleted];
        }
        assert(surf.syncedSeed == 7u);

        surf.seed = 8u;
        uint32_t repBeforeBlit3 = backend.replaceRegionCount;
        {
            KidoVirtioMTLCommandBuffer *cbB3 = [q commandBuffer];
            KidoVirtioMTLBlitCommandEncoder *be = [cbB3 blitCommandEncoder];
            [be generateMipmapsForTexture:tex];
            [be endEncoding];
            assert(backend.replaceRegionCount == repBeforeBlit3 + 1u);
            __atomic_store_n(&backend.compSlots[0].completed_seq, 4ULL, __ATOMIC_RELEASE);
            [cbB3 commit];
            [cbB3 waitUntilCompleted];
        }
        assert(surf.syncedSeed == 8u);

        KVM_RELEASE(srcBuf);
        KVM_RELEASE(rtTex);
        KVM_RELEASE(rtTd);
        KVM_RELEASE(texFragSw);
        KVM_RELEASE(tex);
        KVM_RELEASE(td);
        free(pix);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    for (int i = 0; i < 200; i++) {
        if (__atomic_load_n(&backend.closeCount, __ATOMIC_SEQ_CST) == 1u)
            break;
        usleep(10000);
    }
    assert(__atomic_load_n(&backend.openCount, __ATOMIC_SEQ_CST) == 1u &&
           __atomic_load_n(&backend.closeCount, __ATOMIC_SEQ_CST) == 1u);
    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestIOSurfaceKernelPageOffCapabilityAndAsyncCommit(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.nextHandle = 1;
    backend.enableKernelPageOff = YES;
    backend.nextPageOffSeed = 10u;
    for (uint8_t i = 0; i < KMTL_IOSURFACE_TOKEN_LEN; i++)
        backend.exportedToken[i] = (uint8_t)(0xC0u + i);

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, YES);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x1001];
        assert(dev != nil);
        assert([dev kidoSupportsIOSurfacePageOff]);

        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        uint8_t *pix = (uint8_t *)calloc(1u, 64u * 64u * 4u);
        assert(pix != NULL);
        MockIOSurface surf;
        memset(&surf, 0, sizeof(surf));
        surf.width = 64u;
        surf.height = 64u;
        surf.bpr = 256u;
        surf.fourcc = 0x42475241u;
        surf.surfaceID = 777u;
        surf.pixels = pix;
        surf.allocSize = 64u * 64u * 4u;
        /* Even when legacy allowlist would say YES, kernel pageOff disables eager readback. */
        surf.needsCPUReadback = YES;

        MockTexDesc *td = [[MockTexDesc alloc] init];
        td.textureType = MTLTextureType2D;
        td.pixelFormat = 80u;
        td.width = 64u;
        td.height = 64u;
        td.depth = 1u;
        td.usage = 0x1u | 0x2u | 0x4u;

        KidoVirtioMTLTexture *tex = [dev newTextureWithDescriptor:td iosurface:&surf plane:0];
        assert(tex != nil);
        assert(tex->_hasIOSurfaceToken);
        assert(!tex->_iosurfaceNeedsCPUReadback);

        /* 1. Uncommitted CB must NOT mark IOSurface dirty in kernel. */
        {
            KidoVirtioMTLCommandBuffer *cbUn = [q commandBuffer];
            MockRenderPassDesc *rp = [[MockRenderPassDesc alloc] init];
            ((MockRPColorAttach *)rp.colorAttachments[0]).texture = tex;
            ((MockRPColorAttach *)rp.colorAttachments[0]).loadAction = 2u;
            ((MockRPColorAttach *)rp.colorAttachments[0]).storeAction = 1u;
            KidoVirtioMTLRenderCommandEncoder *re = [cbUn renderCommandEncoderWithDescriptor:rp];
            [re endEncoding];
            KVM_RELEASE(rp);
        }
        assert(backend.markDirtyCount == 0u);

        /* 2. Failed commit must NOT mark IOSurface dirty in kernel. */
        backend.failNextCommit = YES;
        {
            KidoVirtioMTLCommandBuffer *cbFail = [q commandBuffer];
            MockRenderPassDesc *rp = [[MockRenderPassDesc alloc] init];
            ((MockRPColorAttach *)rp.colorAttachments[0]).texture = tex;
            ((MockRPColorAttach *)rp.colorAttachments[0]).loadAction = 2u;
            ((MockRPColorAttach *)rp.colorAttachments[0]).storeAction = 1u;
            KidoVirtioMTLRenderCommandEncoder *re = [cbFail renderCommandEncoderWithDescriptor:rp];
            [re endEncoding];
            [cbFail commit];
            [cbFail waitUntilCompleted];
            assert(cbFail.status == MTLCommandBufferStatusError);
            KVM_RELEASE(rp);
        }
        assert(backend.markDirtyCount == 0u);

        /* 3. Accepted commit stays 100% async (0 WAIT_COMPLETED, 0 userspace getBytes),
         *    notifies kernel pageOff with exact metadata/token, and adopts kernel seed. */
        uint32_t getBefore = backend.getBytesCount;
        {
            KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
            MockRenderPassDesc *rp = [[MockRenderPassDesc alloc] init];
            ((MockRPColorAttach *)rp.colorAttachments[0]).texture = tex;
            ((MockRPColorAttach *)rp.colorAttachments[0]).loadAction = 2u;
            ((MockRPColorAttach *)rp.colorAttachments[0]).storeAction = 1u;
            KidoVirtioMTLRenderCommandEncoder *re = [cb renderCommandEncoderWithDescriptor:rp];
            [re endEncoding];
            __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
            [cb commit];
            assert((backend.lastCommitFlags & KMTL_COMMIT_WAIT_COMPLETED) == 0ULL);
            [cb waitUntilCompleted];
            KVM_RELEASE(rp);
        }
        assert(backend.getBytesCount == getBefore);
        assert(backend.markDirtyCount == 1u);
        assert(backend.lastDirtyReq.surface_id == 777u);
        assert(backend.lastDirtyReq.plane == 0u);
        assert(backend.lastDirtyReq.pixel_format == 80u);
        assert(backend.lastDirtyReq.width == 64u && backend.lastDirtyReq.height == 64u);
        assert(backend.lastDirtyReq.bytes_per_row == 256u);
        assert(backend.lastDirtyReq.bytes_per_element == 4u);
        assert(memcmp(backend.lastDirtyReq.token, backend.exportedToken, KMTL_IOSURFACE_TOKEN_LEN) == 0);
        assert(tex->_lastIOSurfaceSeed == 11u);

        /* 4. Explicit synchronizeResource: triggers a single read-only lock without userspace getBytes. */
        uint32_t roLocksBefore = backend.lockBaseReadOnlyCount;
        {
            KidoVirtioMTLCommandBuffer *cbSync = [q commandBuffer];
            KidoVirtioMTLBlitCommandEncoder *be = [cbSync blitCommandEncoder];
            [be synchronizeResource:tex];
            [be endEncoding];
            [cbSync commit];
            [cbSync waitUntilCompleted];
        }
        assert(backend.getBytesCount == getBefore);
        assert(backend.lockBaseReadOnlyCount == roLocksBefore + 1u);

        /* 5. Failed kidoMarkIOSurfaceDirty falls back to CPU readback so GPU->CPU sync is never lost. */
        backend.failMarkDirty = YES;
        memset(pix, 0x00, 64u * 64u * 4u);
        uint32_t getBeforeFail = backend.getBytesCount;
        uint32_t markBeforeFail = backend.markDirtyCount;
        {
            KidoVirtioMTLCommandBuffer *cbMarkFail = [q commandBuffer];
            MockRenderPassDesc *rp = [[MockRenderPassDesc alloc] init];
            ((MockRPColorAttach *)rp.colorAttachments[0]).texture = tex;
            ((MockRPColorAttach *)rp.colorAttachments[0]).loadAction = 2u;
            ((MockRPColorAttach *)rp.colorAttachments[0]).storeAction = 1u;
            KidoVirtioMTLRenderCommandEncoder *re = [cbMarkFail renderCommandEncoderWithDescriptor:rp];
            [re endEncoding];
            __atomic_store_n(&backend.compSlots[0].completed_seq, 2ULL, __ATOMIC_RELEASE);
            [cbMarkFail commit];
            [cbMarkFail waitUntilCompleted];
            KVM_RELEASE(rp);
        }
        assert(backend.markDirtyCount == markBeforeFail + 1u);
        assert(tex->_iosurfaceNeedsCPUReadback == YES);
        assert(backend.getBytesCount == getBeforeFail + 1u);
        assert(pix[0] == 0xABu);

        /* Direct kidoSyncToIOSurfaceForce:NO still performs CPU readback while fallback is active. */
        uint32_t getBeforeDirect = backend.getBytesCount;
        [tex kidoSyncToIOSurfaceForce:NO];
        assert(backend.getBytesCount == getBeforeDirect + 1u);

        /* Subsequent successful kidoMarkIOSurfaceDirty restores zero-copy pageOff path. */
        backend.failMarkDirty = NO;
        uint32_t getBeforeRecover = backend.getBytesCount;
        [tex kidoMarkIOSurfaceGPUWritten];
        assert(tex->_iosurfaceNeedsCPUReadback == NO);
        [tex kidoSyncToIOSurfaceForce:NO];
        assert(backend.getBytesCount == getBeforeRecover);

        /* Missing global IOSurface ID (sid == 0) also enables CPU readback fallback. */
        surf.zeroSurfaceID = YES;
        uint32_t markBeforeZero = backend.markDirtyCount;
        [tex kidoMarkIOSurfaceGPUWritten];
        assert(backend.markDirtyCount == markBeforeZero);
        assert(tex->_iosurfaceNeedsCPUReadback == YES);
        [tex kidoSyncToIOSurfaceForce:NO];
        assert(backend.getBytesCount == getBeforeRecover + 1u);

        KVM_RELEASE(tex);
        KVM_RELEASE(td);
        free(pix);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    for (int i = 0; i < 200; i++) {
        if (__atomic_load_n(&backend.closeCount, __ATOMIC_SEQ_CST) == 1u)
            break;
        usleep(10000);
    }
    assert(__atomic_load_n(&backend.openCount, __ATOMIC_SEQ_CST) == 1u &&
           __atomic_load_n(&backend.closeCount, __ATOMIC_SEQ_CST) == 1u);
    KidoVirtioMTLSetTransportOps(NULL);
}

void
KvmRunTransferTests(void)
{
    TestSubRectTextureTransfersAndReadOnlyNoCopy();
    TestIOSurfaceCommitAcceptShaderWriteAndBlitSync();
    TestIOSurfaceKernelPageOffCapabilityAndAsyncCommit();
}
