/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMetalTestCommon.h"
#import "KidoVirtioMTLChunkHash.h"
#include <pthread.h>
#include <sys/mman.h>
#include <unistd.h>

typedef struct ParsedCmd {
    uint16_t op;
    uint32_t offset;
    uint32_t size;
} ParsedCmd;

static size_t
ParseCommittedStream(const MockBackend *b, ParsedCmd *outCmds, size_t maxCmds)
{
    size_t count = 0u;
    size_t pos = 0u;
    while (pos + sizeof(struct kmtl_cmd_hdr) <= b->lastStreamLen) {
        struct kmtl_cmd_hdr hdr;
        memcpy(&hdr, b->lastStreamBytes + pos, sizeof(hdr));
        assert(hdr.size >= sizeof(hdr));
        assert(pos + hdr.size <= b->lastStreamLen);
        if (count < maxCmds) {
            outCmds[count].op = hdr.op;
            outCmds[count].offset = (uint32_t)pos;
            outCmds[count].size = hdr.size;
        }
        count++;
        pos += hdr.size;
    }
    assert(pos == b->lastStreamLen);
    return count;
}

static void
TestBufferAndResourceSPISelectors(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x901u];
        assert(dev != nil);

        KidoVirtioMTLBuffer *bufA = [dev newBufferWithLength:1024 options:(KMTL_STORAGE_MODE_SHARED << 4)];
        KidoVirtioMTLBuffer *bufB = [dev newBufferWithLength:1024 options:(KMTL_STORAGE_MODE_PRIVATE << 4)];
        assert(bufA != nil && bufB != nil);

        /* MTLBufferSPI selectors */
        assert([bufA iosurface] == NULL);
        assert([bufA _aneIOSurface] == NULL);
        assert([bufA resourceIndex] == (NSUInteger)[bufA kidoHandle]);
        assert([bufA parentGPUAddress] == 0ULL);
        assert([bufA parentGPUSize] == 0ULL);
        [bufA setParentGPUAddress:0x12340000ULL];
        [bufA setParentGPUSize:4096ULL];
        assert([bufA parentGPUAddress] == 0x12340000ULL);
        assert([bufA parentGPUSize] == 4096ULL);

        /* IOSurface-backed buffer exposes iosurface while keeping _aneIOSurface NULL. */
        uint8_t surfBytes[256];
        memset(surfBytes, 0x22, sizeof(surfBytes));
        MockIOSurface iosurf;
        memset(&iosurf, 0, sizeof(iosurf));
        iosurf.width = 8u;
        iosurf.height = 8u;
        iosurf.bpr = 32u;
        iosurf.fourcc = 0x42475241u;
        iosurf.pixels = surfBytes;
        iosurf.allocSize = sizeof(surfBytes);
        KidoVirtioMTLBuffer *ioBuf = [dev newBufferWithIOSurface:&iosurf];
        assert(ioBuf != nil);
        assert([ioBuf iosurface] == &iosurf);
        assert([ioBuf _aneIOSurface] == NULL);

        /* MTLResourceSPI selectors */
        assert([bufA allocationID] != 0ULL);
        assert([bufB allocationID] != 0ULL);
        assert([bufA allocationID] != [bufB allocationID]);
        assert([bufA isComplete] == YES);
        assert([bufA isWriteComplete] == YES);
        [bufA waitUntilComplete];

        /* Purgeable state transitions match Metal contract (returns previous state). */
        assert([bufA isPurgeable] == NO);
        assert([bufA setPurgeableState:1u] == 2u); /* KeepCurrent -> NonVolatile */
        assert([bufA isPurgeable] == NO);
        assert([bufA setPurgeableState:3u] == 2u); /* Volatile */
        assert([bufA isPurgeable] == YES);
        assert([bufA setPurgeableState:4u] == 3u); /* Empty */
        assert([bufA isPurgeable] == YES);
        assert([bufA setPurgeableState:2u] == 4u); /* NonVolatile */
        assert([bufA isPurgeable] == NO);

        /* Aliasing queries on standalone vs linear-texture-backed resources. */
        assert([bufA doesAliasResource:bufA] == YES);
        assert([bufA doesAliasResource:bufB] == NO);
        assert([bufA doesAliasResource:nil] == NO);

        MockTexDesc *td = [[MockTexDesc alloc] init];
        td.textureType = MTLTextureType2D;
        td.pixelFormat = 70u; /* RGBA8Unorm */
        td.width = 8u;
        td.height = 8u;
        td.depth = 1u;
        td.mipmapLevelCount = 1u;
        td.sampleCount = 1u;
        td.arrayLength = 1u;
        td.usage = 1u | 2u;

        KidoVirtioMTLTexture *linTex =
            [bufA newLinearTextureWithDescriptor:td offset:64u bytesPerRow:32u bytesPerImage:0u];
        assert(linTex != nil);
        assert([linTex allocationID] != 0ULL);
        assert([linTex allocationID] != [bufA allocationID]);
        assert([linTex isPurgeable] == NO);
        assert([linTex setPurgeableState:3u] == 2u);
        assert([linTex isPurgeable] == YES);

        assert([bufA doesAliasResource:linTex] == YES);
        assert([linTex doesAliasResource:bufA] == YES);
        assert([linTex doesAliasResource:bufB] == NO);

        KidoVirtioMTLTexture *view = [linTex newTextureViewWithPixelFormat:71u];
        assert(view != nil);
        assert([view doesAliasResource:bufA] == YES);
        assert([view doesAliasResource:linTex] == YES);
        assert([view doesAliasResource:bufB] == NO);

        id bothAlias[2] = { bufA, linTex };
        id mixedAlias[2] = { bufB, linTex };
        assert([view doesAliasAllResources:bothAlias count:2u] == YES);
        assert([view doesAliasAllResources:mixedAlias count:2u] == NO);
        assert([view doesAliasAnyResources:mixedAlias count:2u] == YES);
        assert([view doesAliasAllResources:NULL count:0u] == NO);
        assert([view doesAliasAnyResources:bothAlias count:0u] == NO);

        KVM_RELEASE(view);
        KVM_RELEASE(linTex);
        KVM_RELEASE(td);
        KVM_RELEASE(ioBuf);
        KVM_RELEASE(bufB);
        KVM_RELEASE(bufA);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestHeapBackingBufferAllocatorAndBaseOffsetPropagation(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x902u];
        assert(dev != nil);

        /* 1. Fail-closed heap creation on zero size or backing buffer OOM. */
        MockHeapDesc *zeroHd = [[MockHeapDesc alloc] init];
        zeroHd.size = 0u;
        assert([dev newHeapWithDescriptor:zeroHd] == nil);
        KVM_RELEASE(zeroHd);

        MockHeapDesc *oomHd = [[MockHeapDesc alloc] init];
        oomHd.size = 4096u;
        oomHd.storageMode = MTLStorageModePrivate;
        backend.failNextCreateBuffer = YES;
        assert([dev newHeapWithDescriptor:oomHd] == nil);
        assert(backend.createBufCount == 0u);
        KVM_RELEASE(oomHd);

        /* 2. Automatic heap: single backing buffer, interval allocator, coalesce on makeAliasable/dealloc. */
        MockHeapDesc *autoHd = [[MockHeapDesc alloc] init];
        autoHd.size = 2048u;
        autoHd.storageMode = MTLStorageModeShared;
        autoHd.type = 0u; /* MTLHeapTypeAutomatic */

        KidoVirtioMTLHeap *autoHeap = [dev newHeapWithDescriptor:autoHd];
        assert(autoHeap != nil);
        assert(backend.createBufCount == 1u);
        assert([autoHeap size] == 2048u);
        assert([autoHeap usedSize] == 0u);
        assert([autoHeap maxAvailableSizeWithAlignment:256u] == 2048u);

        /* Placement offset API rejected on Automatic heap. */
        assert([autoHeap newBufferWithLength:256u options:0u offset:0u] == nil);

        KidoVirtioMTLBuffer *a1 = [autoHeap newBufferWithLength:512u options:0u];
        KidoVirtioMTLBuffer *a2 = [autoHeap newBufferWithLength:512u options:0u];
        KidoVirtioMTLBuffer *a3 = [autoHeap newBufferWithLength:512u options:0u];
        KidoVirtioMTLBuffer *a4 = [autoHeap newBufferWithLength:512u options:0u];
        assert(a1 != nil && a2 != nil && a3 != nil && a4 != nil);
        /* Zero extra backend buffers created for sub-allocations. */
        assert(backend.createBufCount == 1u);
        /* Public heapOffset is 0 on MTLHeapTypeAutomatic per MTLResource.h; internal kidoBaseOffset holds true offset. */
        assert([a1 heapOffset] == 0u && [a2 heapOffset] == 0u &&
               [a3 heapOffset] == 0u && [a4 heapOffset] == 0u);
        assert([a1 kidoBaseOffset] == 0ULL && [a2 kidoBaseOffset] == 512ULL &&
               [a3 kidoBaseOffset] == 1024ULL && [a4 kidoBaseOffset] == 1536ULL);
        assert([a1 kidoHandle] == [autoHeap->_backingBuffer kidoHandle]);
        assert([a2 gpuAddress] == [autoHeap->_backingBuffer gpuAddress] + 512ULL);
        assert([a2 parentGPUAddress] == [autoHeap->_backingBuffer gpuAddress]);
        assert([a2 parentGPUSize] == 2048ULL);
        assert([a2 contents] == (uint8_t *)[autoHeap->_backingBuffer contents] + 512u);
        assert([a1 doesAliasResource:a2] == NO);
        assert([autoHeap usedSize] == 2048u);
        assert([autoHeap maxAvailableSizeWithAlignment:256u] == 0u);
        assert([autoHeap newBufferWithLength:256u options:0u] == nil);

        /* Reclaim a2 and a3 via makeAliasable + dealloc -> coalesces into contiguous 1024B hole. */
        [a2 makeAliasable];
        assert([a2 isAliasable] == YES);
        assert([autoHeap usedSize] == 1536u);
        assert([autoHeap maxAvailableSizeWithAlignment:256u] == 512u);
        KVM_RELEASE(a3);
        a3 = nil;
        assert([autoHeap usedSize] == 1024u);
        assert([autoHeap maxAvailableSizeWithAlignment:256u] == 1024u);

        KidoVirtioMTLBuffer *bigMid = [autoHeap newBufferWithLength:1024u options:0u];
        assert(bigMid != nil);
        assert([bigMid heapOffset] == 0u);
        assert([bigMid kidoBaseOffset] == 512ULL);
        assert([autoHeap usedSize] == 2048u);

        /* Double release after makeAliasable must not corrupt usedSize; heap released before sub-buffers stays alive. */
        uint32_t destroyBefore = __atomic_load_n(&backend.destroyBufCount, __ATOMIC_SEQ_CST);
        KVM_RELEASE(a2);
        a2 = nil;
        assert([autoHeap usedSize] == 2048u);
        KVM_RELEASE(autoHeap);
        autoHeap = nil;
        assert(__atomic_load_n(&backend.destroyBufCount, __ATOMIC_SEQ_CST) == destroyBefore); /* Backing buffer still held by live sub-buffers! */
        KVM_RELEASE(a1);
        a1 = nil;
        KVM_RELEASE(a4);
        a4 = nil;
        KVM_RELEASE(bigMid);
        bigMid = nil;
        assert(__atomic_load_n(&backend.destroyBufCount, __ATOMIC_SEQ_CST) == destroyBefore + 1u);
        KVM_RELEASE(autoHd);

        /* 3. Placement heap: honors explicit offsets, allows overlap, propagates kidoBaseOffset on wire. */
        MockHeapDesc *placeHd = [[MockHeapDesc alloc] init];
        placeHd.size = 4096u;
        placeHd.storageMode = MTLStorageModeShared;
        placeHd.type = 1u; /* MTLHeapTypePlacement */

        KidoVirtioMTLHeap *placeHeap = [dev newHeapWithDescriptor:placeHd];
        assert(placeHeap != nil);
        KidoVirtioMTLBuffer *pA = [placeHeap newBufferWithLength:512u options:0u offset:256u];
        KidoVirtioMTLBuffer *pB = [placeHeap newBufferWithLength:512u options:0u offset:1024u];
        KidoVirtioMTLBuffer *pOverlap = [placeHeap newBufferWithLength:512u options:0u offset:512u];
        assert(pA != nil && pB != nil && pOverlap != nil);
        assert([pA heapOffset] == 256u && [pB heapOffset] == 1024u && [pOverlap heapOffset] == 512u);
        assert([pA doesAliasResource:pOverlap] == YES);
        assert([pA doesAliasResource:pB] == NO);
        /* Out-of-bounds and overflow offsets fail closed. */
        assert([placeHeap newBufferWithLength:512u options:0u offset:3840u] == nil);
        assert([placeHeap newBufferWithLength:512u options:0u offset:NSUIntegerMax - 16u] == nil);
        /* Union of [256,768) U [512,1024) U [1024,1536) = [256,1536) -> 1280 bytes used. */
        assert([placeHeap usedSize] == 1280u);
        assert([placeHeap maxAvailableSizeWithAlignment:256u] == 4096u - 1536u);

        [pOverlap makeAliasable];
        assert([placeHeap usedSize] == 1024u);
        KVM_RELEASE(pOverlap);

        /* Verify kidoBaseOffset propagation across Compute, Render, and Blit encoders on wire. */
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];

        KidoVirtioMTLComputeCommandEncoder *ce = [cb computeCommandEncoder];
        [ce setBuffer:pA offset:32u atIndex:0u];
        [ce setBufferOffset:64u atIndex:0u];
        MTLSize tg = { 1u, 1u, 1u };
        [ce dispatchThreadgroupsWithIndirectBuffer:pB indirectBufferOffset:16u threadsPerThreadgroup:tg];
        [ce endEncoding];

        MockTexDesc *rtDesc = [[MockTexDesc alloc] init];
        rtDesc.textureType = MTLTextureType2D;
        rtDesc.pixelFormat = 80u;
        rtDesc.width = 4u;
        rtDesc.height = 4u;
        rtDesc.depth = 1u;
        rtDesc.mipmapLevelCount = 1u;
        rtDesc.sampleCount = 1u;
        rtDesc.arrayLength = 1u;
        rtDesc.usage = 4u;
        KidoVirtioMTLTexture *rtTex = [dev newTextureWithDescriptor:rtDesc];
        assert(rtTex != nil);

        MockRenderPassDesc *rpd = [[MockRenderPassDesc alloc] init];
        ((MockRPColorAttach *)rpd.colorAttachments[0]).texture = rtTex;
        ((MockRPColorAttach *)rpd.colorAttachments[0]).loadAction = 2u;
        ((MockRPColorAttach *)rpd.colorAttachments[0]).storeAction = 1u;
        rpd.visibilityResultBuffer = pB;

        KidoVirtioMTLRenderCommandEncoder *re = [cb renderCommandEncoderWithDescriptor:rpd];
        [re setVisibilityResultMode:KMTL_VISIBILITY_MODE_COUNTING offset:8u];
        [re setVertexBuffer:pA offset:16u atIndex:0u];
        [re setVertexBufferOffset:48u atIndex:0u];
        [re setFragmentBuffer:pB offset:24u atIndex:1u];
        [re setFragmentBufferOffset:80u atIndex:1u];
        [re drawPrimitives:3u indirectBuffer:pA indirectBufferOffset:12u];
        [re drawIndexedPrimitives:3u indexCount:3u indexType:0u indexBuffer:pB indexBufferOffset:20u];
        [re drawIndexedPrimitives:3u indexType:0u indexBuffer:pA indexBufferOffset:28u
                   indirectBuffer:pB indirectBufferOffset:36u];
        [re endEncoding];

        KidoVirtioMTLBlitCommandEncoder *be = [cb blitCommandEncoder];
        [be copyFromBuffer:pA sourceOffset:16u toBuffer:pB destinationOffset:32u size:64u];
        [be fillBuffer:pB range:NSMakeRange(48u, 32u) value:0x55u];
        MTLSize csz = { 4u, 4u, 1u };
        MTLOrigin corg = { 0u, 0u, 0u };
        [be copyFromBuffer:pA sourceOffset:16u sourceBytesPerRow:16u sourceBytesPerImage:0u
                sourceSize:csz toTexture:rtTex destinationSlice:0u destinationLevel:0u destinationOrigin:corg];
        [be copyFromTexture:rtTex sourceSlice:0u sourceLevel:0u sourceOrigin:corg sourceSize:csz
                   toBuffer:pB destinationOffset:64u destinationBytesPerRow:16u destinationBytesPerImage:0u];
        [be endEncoding];

        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        [cb commit];
        [cb waitUntilCompleted];
        assert([cb status] == MTLCommandBufferStatusCompleted);

        ParsedCmd cmds[64];
        size_t nCmds = ParseCommittedStream(&backend, cmds, 64u);
        uint32_t verified = 0u;
        for (size_t i = 0u; i < nCmds; i++) {
            const uint8_t *p = backend.lastStreamBytes + cmds[i].offset;
            switch (cmds[i].op) {
            case KMTL_CMD_SET_BUFFER: {
                struct kmtl_cmd_set_buffer c; memcpy(&c, p, sizeof(c));
                assert(c.offset == 256u + 32u);
                verified |= (1u << 0);
                break;
            }
            case KMTL_CMD_SET_BUFFER_OFFSET: {
                struct kmtl_cmd_set_buffer_offset c; memcpy(&c, p, sizeof(c));
                assert(c.offset == 256u + 64u);
                verified |= (1u << 1);
                break;
            }
            case KMTL_CMD_DISPATCH_INDIRECT: {
                struct kmtl_cmd_dispatch_indirect c; memcpy(&c, p, sizeof(c));
                assert(c.offset == 1024u + 16u);
                verified |= (1u << 2);
                break;
            }
            case KMTL_CMD_SET_VISIBILITY_RESULT_MODE: {
                struct kmtl_cmd_set_visibility_mode c; memcpy(&c, p, sizeof(c));
                assert(c.offset == 1024u + 8u);
                verified |= (1u << 3);
                break;
            }
            case KMTL_CMD_SET_VERTEX_BUFFER: {
                struct kmtl_cmd_set_buffer c; memcpy(&c, p, sizeof(c));
                assert(c.offset == 256u + 16u);
                verified |= (1u << 4);
                break;
            }
            case KMTL_CMD_SET_VERTEX_BUFFER_OFFSET: {
                struct kmtl_cmd_set_buffer_offset c; memcpy(&c, p, sizeof(c));
                assert(c.offset == 256u + 48u);
                verified |= (1u << 5);
                break;
            }
            case KMTL_CMD_SET_FRAGMENT_BUFFER: {
                struct kmtl_cmd_set_buffer c; memcpy(&c, p, sizeof(c));
                assert(c.offset == 1024u + 24u);
                verified |= (1u << 6);
                break;
            }
            case KMTL_CMD_SET_FRAGMENT_BUFFER_OFFSET: {
                struct kmtl_cmd_set_buffer_offset c; memcpy(&c, p, sizeof(c));
                assert(c.offset == 1024u + 80u);
                verified |= (1u << 7);
                break;
            }
            case KMTL_CMD_DRAW_PRIMITIVES_INDIRECT: {
                struct kmtl_cmd_draw_indirect c; memcpy(&c, p, sizeof(c));
                assert(c.buf_offset == 256u + 12u);
                verified |= (1u << 8);
                break;
            }
            case KMTL_CMD_DRAW_INDEXED_PRIMITIVES: {
                struct kmtl_cmd_draw_indexed c; memcpy(&c, p, sizeof(c));
                assert(c.index_buf_offset == 1024u + 20u);
                verified |= (1u << 9);
                break;
            }
            case KMTL_CMD_DRAW_INDEXED_PRIMITIVES_INDIRECT: {
                struct kmtl_cmd_draw_indexed_indirect c; memcpy(&c, p, sizeof(c));
                assert(c.index_buf_offset == 256u + 28u);
                assert(c.indirect_buf_offset == 1024u + 36u);
                verified |= (1u << 10);
                break;
            }
            case KMTL_CMD_BLIT_COPY_BUFFER: {
                struct kmtl_cmd_blit_copy c; memcpy(&c, p, sizeof(c));
                assert(c.src_offset == 256u + 16u && c.dst_offset == 1024u + 32u);
                verified |= (1u << 11);
                break;
            }
            case KMTL_CMD_BLIT_FILL_BUFFER: {
                struct kmtl_cmd_blit_fill c; memcpy(&c, p, sizeof(c));
                assert(c.offset == 1024u + 48u);
                verified |= (1u << 12);
                break;
            }
            case KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE: {
                struct kmtl_cmd_blit_buf_tex c; memcpy(&c, p, sizeof(c));
                assert(c.buf_offset == 256u + 16u);
                verified |= (1u << 13);
                break;
            }
            case KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER: {
                struct kmtl_cmd_blit_buf_tex c; memcpy(&c, p, sizeof(c));
                assert(c.buf_offset == 1024u + 64u);
                verified |= (1u << 14);
                break;
            }
            default:
                break;
            }
        }
        assert(verified == ((1u << 15) - 1u));

        KVM_RELEASE(rpd);
        KVM_RELEASE(rtTex);
        KVM_RELEASE(rtDesc);
        KVM_RELEASE(q);
        KVM_RELEASE(pB);
        KVM_RELEASE(pA);
        KVM_RELEASE(placeHeap);
        KVM_RELEASE(placeHd);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestCommandBufferFinalizeReleasesTemporaryResources(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x903u];
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(dev != nil && q != nil);

        /* Outer pool stays live (simulating tight C++ loop holding completed autoreleased CBs). */
        uint8_t userMem[128];
        memset(userMem, 0x11, sizeof(userMem));
        __block int deallocCount = 0;

        /* 1. Sync completion via waitUntilCompleted releases temporary texture & noCopy buffer immediately. */
        KidoVirtioMTLCommandBuffer *cb1 = [q commandBuffer];
        @autoreleasepool {
            MockTexDesc *td = [[MockTexDesc alloc] init];
            td.textureType = MTLTextureType2D;
            td.pixelFormat = 70u;
            td.width = 16u;
            td.height = 16u;
            td.depth = 1u;
            td.mipmapLevelCount = 1u;
            td.sampleCount = 1u;
            td.arrayLength = 1u;
            td.usage = 1u | 2u;
            KidoVirtioMTLTexture *tmpTex = [dev newTextureWithDescriptor:td];
            KidoVirtioMTLBuffer *tmpNoCopy = [dev newBufferWithBytesNoCopy:userMem
                                                                    length:sizeof(userMem)
                                                                   options:0u
                                                               deallocator:^(void *ptr, NSUInteger len) {
                                                                   (void)ptr; (void)len;
                                                                   __atomic_fetch_add(&deallocCount, 1, __ATOMIC_SEQ_CST);
                                                               }];
            assert(tmpTex != nil && tmpNoCopy != nil);
            KidoVirtioMTLComputeCommandEncoder *ce = [cb1 computeCommandEncoder];
            [ce setTexture:tmpTex atIndex:0u];
            [ce setBuffer:tmpNoCopy offset:0u atIndex:0u];
            [ce endEncoding];

            KVM_RELEASE(tmpNoCopy);
            KVM_RELEASE(tmpTex);
            KVM_RELEASE(td);
        }

        /* Before commit/completion, cb1 still retains temporary texture and noCopy buffer. */
        assert(backend.destroyTexCount == 0u);
        assert(__atomic_load_n(&deallocCount, __ATOMIC_SEQ_CST) == 0);
        assert([cb1->_retainedObjects count] > 0u);
        assert([cb1->_touchedNoCopyBuffers count] > 0u);

        [cb1 commit];
        [cb1 waitUntilCompleted];
        assert([cb1 status] == MTLCommandBufferStatusCompleted);

        /* While cb1 is STILL alive in outer pool, all retained temporaries MUST already be freed! */
        assert([cb1->_retainedObjects count] == 0u);
        assert([cb1->_touchedNoCopyBuffers count] == 0u);
        assert(backend.destroyTexCount == 1u);
        assert(__atomic_load_n(&deallocCount, __ATOMIC_SEQ_CST) == 1);

        /* 2. Failed commit path also releases all temporary resources immediately. */
        backend.failNextCommit = YES;
        KidoVirtioMTLCommandBuffer *cbErr = [q commandBuffer];
        @autoreleasepool {
            MockTexDesc *td = [[MockTexDesc alloc] init];
            td.textureType = MTLTextureType2D;
            td.pixelFormat = 70u;
            td.width = 8u;
            td.height = 8u;
            td.depth = 1u;
            td.mipmapLevelCount = 1u;
            td.sampleCount = 1u;
            td.arrayLength = 1u;
            td.usage = 1u;
            KidoVirtioMTLTexture *tmpTex = [dev newTextureWithDescriptor:td];
            KidoVirtioMTLComputeCommandEncoder *ce = [cbErr computeCommandEncoder];
            [ce setTexture:tmpTex atIndex:0u];
            [ce endEncoding];
            KVM_RELEASE(tmpTex);
            KVM_RELEASE(td);
        }
        assert(backend.destroyTexCount == 1u);
        [cbErr commit];
        assert([cbErr status] == MTLCommandBufferStatusError);
        assert([cbErr->_retainedObjects count] == 0u);
        assert(backend.destroyTexCount == 2u);

        /* 3. Async completion via BAR4 watcher releases temporary textures immediately without pool drain. */
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        KidoVirtioMTLCommandBuffer *cbAsync = [q commandBuffer];
        @autoreleasepool {
            MockTexDesc *td = [[MockTexDesc alloc] init];
            td.textureType = MTLTextureType2D;
            td.pixelFormat = 70u;
            td.width = 8u;
            td.height = 8u;
            td.depth = 1u;
            td.mipmapLevelCount = 1u;
            td.sampleCount = 1u;
            td.arrayLength = 1u;
            td.usage = 1u;
            KidoVirtioMTLTexture *tmpTex = [dev newTextureWithDescriptor:td];
            KidoVirtioMTLComputeCommandEncoder *ce = [cbAsync computeCommandEncoder];
            [ce setTexture:tmpTex atIndex:0u];
            [ce endEncoding];
            KVM_RELEASE(tmpTex);
            KVM_RELEASE(td);
        }
        [cbAsync addCompletedHandler:^(id buf) {
            (void)buf;
            dispatch_semaphore_signal(sem);
        }];
        [cbAsync commit];
        assert(__atomic_load_n(&backend.destroyTexCount, __ATOMIC_SEQ_CST) == 2u);
        __atomic_store_n(&backend.compSlots[0].completed_seq, cbAsync->_commitSeq, __ATOMIC_RELEASE);
        assert(dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        /* Wait briefly for watcher to finish post-handler release of retainedSnap. */
        for (int i = 0; i < 100 && __atomic_load_n(&backend.destroyTexCount, __ATOMIC_SEQ_CST) < 3u; i++)
            usleep(1000);
        assert(__atomic_load_n(&backend.destroyTexCount, __ATOMIC_SEQ_CST) == 3u);
        assert([cbAsync->_retainedObjects count] == 0u);

#if !__has_feature(objc_arc)
        dispatch_release(sem);
#endif
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestLinearTextureAndHeapTextureAliasingCoherence(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x904u];
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(dev != nil && q != nil);

        /* 1. CPU coherence: buf.contents <-> linear texture replaceRegion:/getBytes: + views. */
        KidoVirtioMTLBuffer *sharedBuf = [dev newBufferWithLength:4096u options:(KMTL_STORAGE_MODE_SHARED << 4)];
        assert(sharedBuf != nil);
        uint8_t *bufPtr = (uint8_t *)[sharedBuf contents];
        memset(bufPtr, 0, 4096u);

        MockTexDesc *td = [[MockTexDesc alloc] init];
        td.textureType = MTLTextureType2D;
        td.pixelFormat = 70u; /* RGBA8Unorm (4 bpp) */
        td.width = 4u;
        td.height = 4u;
        td.depth = 1u;
        td.mipmapLevelCount = 1u;
        td.sampleCount = 1u;
        td.arrayLength = 1u;
        td.usage = 1u | 2u; /* ShaderRead | ShaderWrite */

        /* Invalid linear texture specs fail closed. */
        assert([sharedBuf newLinearTextureWithDescriptor:td offset:2u bytesPerRow:64u bytesPerImage:0u] == nil); /* misaligned */
        assert([sharedBuf newLinearTextureWithDescriptor:td offset:0u bytesPerRow:8u bytesPerImage:0u] == nil);  /* bpr < minRow */
        assert([sharedBuf newLinearTextureWithDescriptor:td offset:4080u bytesPerRow:64u bytesPerImage:0u] == nil); /* OOB */

        /* Valid strided linear texture at offset 128, bytesPerRow 64 (tight row = 16). */
        KidoVirtioMTLTexture *linTex =
            [sharedBuf newLinearTextureWithDescriptor:td offset:128u bytesPerRow:64u bytesPerImage:0u];
        assert(linTex != nil);
        assert([linTex buffer] == sharedBuf);
        assert([linTex bufferOffset] == 128u);
        assert([linTex bufferBytesPerRow] == 64u);

        /* Write to backing buffer CPU memory -> getBytes: reads updated pixels without RPC. */
        for (NSUInteger y = 0u; y < 4u; y++) {
            for (NSUInteger x = 0u; x < 16u; x++)
                bufPtr[128u + y * 64u + x] = (uint8_t)(0x40u + y * 16u + x);
        }
        uint32_t getBefore = backend.getBytesCount;
        uint8_t readBack[64];
        memset(readBack, 0, sizeof(readBack));
        MTLRegion fullReg = { { 0u, 0u, 0u }, { 4u, 4u, 1u } };
        [linTex getBytes:readBack bytesPerRow:16u fromRegion:fullReg mipmapLevel:0u];
        assert(backend.getBytesCount == getBefore); /* Served directly from coherent backing buffer. */
        for (NSUInteger y = 0u; y < 4u; y++) {
            for (NSUInteger x = 0u; x < 16u; x++)
                assert(readBack[y * 16u + x] == (uint8_t)(0x40u + y * 16u + x));
        }

        /* Write via replaceRegion: on a texture view -> immediately visible in backing buffer. */
        KidoVirtioMTLTexture *linView = [linTex newTextureViewWithPixelFormat:71u];
        assert(linView != nil);
        assert([linView buffer] == sharedBuf);
        assert([linView bufferOffset] == 128u);
        assert([linView bufferBytesPerRow] == 64u);
        uint8_t writePx[64];
        for (NSUInteger i = 0u; i < 64u; i++)
            writePx[i] = (uint8_t)(0xA0u + i);
        [linView replaceRegion:fullReg mipmapLevel:0u withBytes:writePx bytesPerRow:16u];
        for (NSUInteger y = 0u; y < 4u; y++) {
            assert(memcmp(bufPtr + 128u + y * 64u, writePx + y * 16u, 16u) == 0);
        }

        /* 2. GPU Compute aliasing on Private heap sub-buffers (MPSGraph + Gaussian Blur pattern):
         *    Pass 1 writes B1 -> Pass 2 reads T1(aliases B1, ReadOnly) & writes T2(aliases B2, ShaderWrite) ->
         *    Pass 3 reads B2. Verify exact B1->T1 before Pass 2 and T2->B2 after Pass 2 with heap base offsets! */
        MockHeapDesc *privHd = [[MockHeapDesc alloc] init];
        privHd.size = 8192u;
        privHd.storageMode = MTLStorageModePrivate;
        privHd.type = 0u;
        KidoVirtioMTLHeap *privHeap = [dev newHeapWithDescriptor:privHd];
        assert(privHeap != nil);

        KidoVirtioMTLBuffer *b1 = [privHeap newBufferWithLength:1024u options:(KMTL_STORAGE_MODE_PRIVATE << 4)];
        KidoVirtioMTLBuffer *b2 = [privHeap newBufferWithLength:1024u options:(KMTL_STORAGE_MODE_PRIVATE << 4)];
        assert(b1 != nil && b2 != nil);
        assert([b1 heapOffset] == 0u && [b2 heapOffset] == 0u);
        assert([b1 kidoBaseOffset] == 0ULL && [b2 kidoBaseOffset] == 1024ULL);

        MockTexDesc *roTd = [[MockTexDesc alloc] init];
        roTd.textureType = MTLTextureType2D;
        roTd.pixelFormat = 70u;
        roTd.width = 4u;
        roTd.height = 4u;
        roTd.depth = 1u;
        roTd.mipmapLevelCount = 1u;
        roTd.sampleCount = 1u;
        roTd.arrayLength = 1u;
        roTd.storageMode = MTLStorageModePrivate;
        roTd.usage = 1u; /* ShaderRead ONLY */

        MockTexDesc *woTd = [[MockTexDesc alloc] init];
        woTd.textureType = MTLTextureType2D;
        woTd.pixelFormat = 70u;
        woTd.width = 4u;
        woTd.height = 4u;
        woTd.depth = 1u;
        woTd.mipmapLevelCount = 1u;
        woTd.sampleCount = 1u;
        woTd.arrayLength = 1u;
        woTd.storageMode = MTLStorageModePrivate;
        woTd.usage = 2u; /* ShaderWrite */

        KidoVirtioMTLTexture *t1 = [b1 newLinearTextureWithDescriptor:roTd offset:64u bytesPerRow:64u bytesPerImage:0u];
        KidoVirtioMTLTexture *t2 = [b2 newLinearTextureWithDescriptor:woTd offset:128u bytesPerRow:64u bytesPerImage:0u];
        assert(t1 != nil && t2 != nil);
        assert([t1 heap] == privHeap && [t1 heapOffset] == 0u && [t1 bufferOffset] == 64u && t1->_heapOffset == 64u);
        assert([t2 heap] == privHeap && [t2 heapOffset] == 0u && [t2 bufferOffset] == 128u && t2->_heapOffset == 1024u + 128u);

        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        MTLSize grid = { 1u, 1u, 1u }, tg = { 1u, 1u, 1u };

        /* Pass 1: writes b1 */
        KidoVirtioMTLComputeCommandEncoder *ce1 = [cb computeCommandEncoder];
        [ce1 setBuffer:b1 offset:0u atIndex:0u];
        [ce1 dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        [ce1 endEncoding];

        /* Pass 2: reads t1 (aliases b1) and writes t2 (aliases b2) */
        KidoVirtioMTLComputeCommandEncoder *ce2 = [cb computeCommandEncoder];
        [ce2 setTexture:t1 atIndex:0u];
        [ce2 setTexture:t2 atIndex:1u];
        [ce2 dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        [ce2 endEncoding];

        /* Pass 3: reads b2 */
        KidoVirtioMTLComputeCommandEncoder *ce3 = [cb computeCommandEncoder];
        [ce3 setBuffer:b2 offset:0u atIndex:0u];
        [ce3 dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        [ce3 endEncoding];

        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        [cb commit];
        [cb waitUntilCompleted];
        assert([cb status] == MTLCommandBufferStatusCompleted);

        ParsedCmd cmds[64];
        size_t nCmds = ParseCommittedStream(&backend, cmds, 64u);
        int idxComp1 = -1, idxB2T1 = -1, idxComp2 = -1, idxT2B2 = -1, idxComp3 = -1;
        int t2bCount = 0;
        for (size_t i = 0u; i < nCmds; i++) {
            const uint8_t *p = backend.lastStreamBytes + cmds[i].offset;
            if (cmds[i].op == KMTL_CMD_BEGIN_COMPUTE) {
                if (idxComp1 < 0) idxComp1 = (int)i;
                else if (idxComp2 < 0) idxComp2 = (int)i;
                else if (idxComp3 < 0) idxComp3 = (int)i;
            } else if (cmds[i].op == KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) {
                struct kmtl_cmd_blit_buf_tex c; memcpy(&c, p, sizeof(c));
                if (c.tex_handle == [t1 kidoHandle]) {
                    assert(c.buf_handle == [b1 kidoHandle]);
                    assert(c.buf_offset == 64ULL);
                    assert(c.bytes_per_row == 64ULL);
                    idxB2T1 = (int)i;
                }
            } else if (cmds[i].op == KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER) {
                struct kmtl_cmd_blit_buf_tex c; memcpy(&c, p, sizeof(c));
                t2bCount++;
                assert(c.tex_handle == [t2 kidoHandle]);
                assert(c.buf_handle == [b2 kidoHandle]);
                assert(c.buf_offset == 1024ULL + 128ULL);
                assert(c.bytes_per_row == 64ULL);
                idxT2B2 = (int)i;
            }
        }
        assert(idxComp1 >= 0 && idxB2T1 > idxComp1 && idxComp2 > idxB2T1 &&
               idxT2B2 > idxComp2 && idxComp3 > idxT2B2);
        /* Read-only t1 must NOT generate a T->B copy; only ShaderWrite t2 does. */
        assert(t2bCount == 1);

        /* 3. Multi-dispatch inside a SINGLE compute encoder:
         *    Dispatch 1 writes t2 (aliases b2) -> Dispatch 2 reads b2 -> mid-encoder split flushes t2->b2! */
        KidoVirtioMTLCommandBuffer *cbMulti = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *ceM = [cbMulti computeCommandEncoder];
        [ceM setTexture:t2 atIndex:0u];
        [ceM dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        [ceM setTexture:nil atIndex:0u];
        [ceM setBuffer:b2 offset:0u atIndex:0u];
        [ceM dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        [ceM endEncoding];

        __atomic_store_n(&backend.compSlots[0].completed_seq, 2ULL, __ATOMIC_RELEASE);
        [cbMulti commit];
        [cbMulti waitUntilCompleted];

        nCmds = ParseCommittedStream(&backend, cmds, 64u);
        int d1Idx = -1, midT2B = -1, d2Idx = -1;
        for (size_t i = 0u; i < nCmds; i++) {
            if (cmds[i].op == KMTL_CMD_DISPATCH_THREADGROUPS) {
                if (d1Idx < 0) d1Idx = (int)i;
                else d2Idx = (int)i;
            } else if (cmds[i].op == KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER) {
                midT2B = (int)i;
            }
        }
        assert(d1Idx >= 0 && midT2B > d1Idx && d2Idx > midT2B);

        /* 4. Render pass: Clear+Store color attachment skips B->T and emits T->B after END_ENCODER;
         *    Fragment-bound linear texture splices B->T before BEGIN_RENDER_PASS. */
        KidoVirtioMTLCommandBuffer *cbRen = [q commandBuffer];
        MockRenderPassDesc *rpd = [[MockRenderPassDesc alloc] init];
        ((MockRPColorAttach *)rpd.colorAttachments[0]).texture = t2;
        ((MockRPColorAttach *)rpd.colorAttachments[0]).loadAction = 2u; /* Clear */
        ((MockRPColorAttach *)rpd.colorAttachments[0]).storeAction = 1u; /* Store */
        KidoVirtioMTLRenderCommandEncoder *re = [cbRen renderCommandEncoderWithDescriptor:rpd];
        [re setFragmentTexture:t1 atIndex:0u];
        [re drawPrimitives:3u vertexStart:0u vertexCount:3u];
        [re endEncoding];

        __atomic_store_n(&backend.compSlots[0].completed_seq, 3ULL, __ATOMIC_RELEASE);
        [cbRen commit];
        [cbRen waitUntilCompleted];

        nCmds = ParseCommittedStream(&backend, cmds, 64u);
        int b2tBeforeRP = -1, rpIdx = -1, t2bAfterRP = -1;
        for (size_t i = 0u; i < nCmds; i++) {
            const uint8_t *p = backend.lastStreamBytes + cmds[i].offset;
            if (cmds[i].op == KMTL_CMD_BEGIN_RENDER_PASS) {
                rpIdx = (int)i;
            } else if (cmds[i].op == KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) {
                struct kmtl_cmd_blit_buf_tex c; memcpy(&c, p, sizeof(c));
                assert(c.tex_handle == [t1 kidoHandle]); /* Clear target t2 skipped B->T! */
                b2tBeforeRP = (int)i;
            } else if (cmds[i].op == KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER) {
                struct kmtl_cmd_blit_buf_tex c; memcpy(&c, p, sizeof(c));
                assert(c.tex_handle == [t2 kidoHandle]);
                t2bAfterRP = (int)i;
            }
        }
        assert(b2tBeforeRP >= 0 && rpIdx > b2tBeforeRP && t2bAfterRP > rpIdx);

        /* 5. Blit pass: fillBuffer(b1) -> copyFromTexture(t1 -> dst) emits B1->T1 inline before copy. */
        KidoVirtioMTLCommandBuffer *cbBlit = [q commandBuffer];
        KidoVirtioMTLBlitCommandEncoder *be = [cbBlit blitCommandEncoder];
        [be fillBuffer:b1 range:NSMakeRange(0u, 512u) value:0x77u];
        MTLOrigin zOrg = { 0u, 0u, 0u };
        MTLSize tSz = { 4u, 4u, 1u };
        [be copyFromTexture:t1 sourceSlice:0u sourceLevel:0u sourceOrigin:zOrg sourceSize:tSz
                   toBuffer:sharedBuf destinationOffset:0u destinationBytesPerRow:16u destinationBytesPerImage:0u];
        [be endEncoding];

        __atomic_store_n(&backend.compSlots[0].completed_seq, 4ULL, __ATOMIC_RELEASE);
        [cbBlit commit];
        [cbBlit waitUntilCompleted];

        nCmds = ParseCommittedStream(&backend, cmds, 64u);
        int fillIdx = -1, inlineB2T = -1, userT2B = -1;
        for (size_t i = 0u; i < nCmds; i++) {
            if (cmds[i].op == KMTL_CMD_BLIT_FILL_BUFFER) fillIdx = (int)i;
            else if (cmds[i].op == KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) inlineB2T = (int)i;
            else if (cmds[i].op == KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER) userT2B = (int)i;
        }
        assert(fillIdx >= 0 && inlineB2T > fillIdx && userT2B > inlineB2T);

        /* 6. Placement heap texture aliasing: heap-placed buffer & texture at offset 256 alias coherently. */
        MockHeapDesc *pTexHd = [[MockHeapDesc alloc] init];
        pTexHd.size = 4096u;
        pTexHd.storageMode = MTLStorageModePrivate;
        pTexHd.type = 1u; /* MTLHeapTypePlacement */
        KidoVirtioMTLHeap *pTexHeap = [dev newHeapWithDescriptor:pTexHd];
        assert(pTexHeap != nil);

        KidoVirtioMTLBuffer *hpBuf = [pTexHeap newBufferWithLength:1024u
                                                           options:(KMTL_STORAGE_MODE_PRIVATE << 4)
                                                            offset:256u];
        KidoVirtioMTLTexture *hpTex = [pTexHeap newTextureWithDescriptor:woTd offset:256u];
        assert(hpBuf != nil && hpTex != nil);
        assert([hpTex buffer] == nil); /* Direct heap texture keeps buffer == nil per Metal spec. */
        assert([hpTex heap] == pTexHeap && [hpTex heapOffset] == 256u);
        assert([hpBuf doesAliasResource:hpTex] == YES);
        assert([hpTex doesAliasResource:hpBuf] == YES);

        KidoVirtioMTLCommandBuffer *cbPlace = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *ceP = [cbPlace computeCommandEncoder];
        [ceP setTexture:hpTex atIndex:0u];
        [ceP dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        [ceP endEncoding];

        __atomic_store_n(&backend.compSlots[0].completed_seq, 5ULL, __ATOMIC_RELEASE);
        [cbPlace commit];
        [cbPlace waitUntilCompleted];

        nCmds = ParseCommittedStream(&backend, cmds, 64u);
        BOOL sawPlaceT2B = NO;
        for (size_t i = 0u; i < nCmds; i++) {
            if (cmds[i].op == KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER) {
                struct kmtl_cmd_blit_buf_tex c;
                memcpy(&c, backend.lastStreamBytes + cmds[i].offset, sizeof(c));
                if (c.tex_handle == [hpTex kidoHandle] &&
                    c.buf_handle == [hpBuf kidoHandle] &&
                    c.buf_offset == 256ULL) {
                    sawPlaceT2B = YES;
                }
            }
        }
        assert(sawPlaceT2B);

        KVM_RELEASE(hpTex);
        KVM_RELEASE(hpBuf);
        KVM_RELEASE(pTexHeap);
        KVM_RELEASE(pTexHd);
        KVM_RELEASE(rpd);
        KVM_RELEASE(t2);
        KVM_RELEASE(t1);
        KVM_RELEASE(woTd);
        KVM_RELEASE(roTd);
        KVM_RELEASE(b2);
        KVM_RELEASE(b1);
        KVM_RELEASE(privHeap);
        KVM_RELEASE(privHd);
        KVM_RELEASE(linView);
        KVM_RELEASE(linTex);
        KVM_RELEASE(td);
        KVM_RELEASE(sharedBuf);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static MockTexDesc *
MakeTexDesc2D(NSUInteger pf, NSUInteger w, NSUInteger h, NSUInteger usage)
{
    MockTexDesc *td = [[MockTexDesc alloc] init];
    td.textureType = MTLTextureType2D;
    td.pixelFormat = pf;
    td.width = w;
    td.height = h;
    td.depth = 1u;
    td.mipmapLevelCount = 1u;
    td.sampleCount = 1u;
    td.arrayLength = 1u;
    td.usage = usage;
    return td;
}

static void
TestAsyncHeapCommitRetainsHeapIntervalsUntilCompletion(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x911u];
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        MockHeapDesc *hd = [[MockHeapDesc alloc] init];
        hd.size = 2048u;
        hd.storageMode = MTLStorageModePrivate;
        hd.type = 0u; /* MTLHeapTypeAutomatic */
        KidoVirtioMTLHeap *heap = [dev newHeapWithDescriptor:hd];
        assert(heap != nil);

        uint64_t committedSeq = 0ULL;
        /* Async commit WITHOUT completedHandler, signalEvent, or IOSurface must retain heap range
         * until BAR4 completion advances past _commitSeq. */
        @autoreleasepool {
            KidoVirtioMTLBuffer *tmpBuf = [heap newBufferWithLength:1024u options:(KMTL_STORAGE_MODE_PRIVATE << 4)];
            assert(tmpBuf != nil);
            assert([heap usedSize] == 1024u);

            KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
            KidoVirtioMTLBlitCommandEncoder *be = [cb blitCommandEncoder];
            [be fillBuffer:tmpBuf range:NSMakeRange(0u, 256u) value:0x33u];
            [be endEncoding];
            [cb commit];
            committedSeq = cb->_commitSeq;
            assert(committedSeq > 0ULL);
            assert(cb->_hasHeapResources == YES);
            assert(cb->_asyncEnqueued == YES);
            KVM_RELEASE(tmpBuf);
        }

        /* While GPU has not completed, the interval must remain allocated (never recycled early). */
        usleep(5000);
        assert([heap usedSize] == 1024u);
        assert([heap maxAvailableSizeWithAlignment:256u] == 1024u);

        /* Advance BAR4 completion sequence -> watcher finalizes CB and reclaims the heap interval. */
        __atomic_store_n(&backend.compSlots[0].completed_seq, committedSeq, __ATOMIC_RELEASE);
        for (int i = 0; i < 200 && [heap usedSize] != 0u; i++)
            usleep(1000);
        assert([heap usedSize] == 0u);
        assert([heap maxAvailableSizeWithAlignment:256u] == 2048u);

        KVM_RELEASE(heap);
        KVM_RELEASE(hd);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestComputeMidEncoderSplitFlushesDirtyTextureBeforeReload(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x912u];
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        KidoVirtioMTLBuffer *bufB = [dev newBufferWithLength:4096u options:(KMTL_STORAGE_MODE_SHARED << 4)];
        KidoVirtioMTLBuffer *bufC = [dev newBufferWithLength:4096u options:(KMTL_STORAGE_MODE_SHARED << 4)];
        MockTexDesc *td = MakeTexDesc2D(70u, 4u, 4u, 1u | 2u); /* ShaderRead | ShaderWrite */
        KidoVirtioMTLTexture *texT = [bufB newLinearTextureWithDescriptor:td offset:0u bytesPerRow:64u bytesPerImage:0u];
        assert(texT != nil);

        static const uint8_t kAIR[] = { 'B', 'C', 0xC0u, 0xDEu, 0x21u, 0x0Cu, 0x00u, 0x00u };
        MockMTLFunction *fn = [[MockMTLFunction alloc] initWithName:@"k_main"
                                                            bitcode:[NSData dataWithBytes:kAIR length:sizeof(kAIR)]
                                                       functionType:3u];
        NSError *err = nil;
        KidoVirtioMTLComputePipelineState *pso = [dev newComputePipelineStateWithFunction:fn error:&err];
        assert(pso != nil);

        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *ce = [cb computeCommandEncoder];
        MTLSize grid = { 1u, 1u, 1u }, tg = { 1u, 1u, 1u };
        uint32_t inlineVal = 0xDEADBEEFu;

        /* Dispatch 1 binds aliasing buffer B and explicitly binds Read|Write texture T. */
        [ce setComputePipelineState:pso];
        [ce setBuffer:bufB offset:128u atIndex:0u];
        [ce setBytes:&inlineVal length:sizeof(inlineVal) atIndex:2u];
        [ce setTexture:texT atIndex:0u];
        [ce dispatchThreadgroups:grid threadsPerThreadgroup:tg];

        /* Dispatch 2 switches buffer slot 0 to unrelated buffer C while keeping T bound. */
        [ce setBuffer:bufC offset:256u atIndex:0u];
        [ce dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        [ce endEncoding];

        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        [cb commit];
        [cb waitUntilCompleted];
        assert([cb status] == MTLCommandBufferStatusCompleted);

        ParsedCmd cmds[64];
        size_t nCmds = ParseCommittedStream(&backend, cmds, 64u);
        int d1Idx = -1, t2bIdx = -1, b2tAfterD1 = -1, d2Idx = -1;
        BOOL replayedPSO = NO, replayedBytes = NO, replayedBufC = NO;
        for (size_t i = 0u; i < nCmds; i++) {
            const uint8_t *p = backend.lastStreamBytes + cmds[i].offset;
            if (cmds[i].op == KMTL_CMD_DISPATCH_THREADGROUPS) {
                if (d1Idx < 0) d1Idx = (int)i;
                else d2Idx = (int)i;
            } else if (d1Idx >= 0 && d2Idx < 0) {
                if (cmds[i].op == KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER) {
                    t2bIdx = (int)i;
                } else if (cmds[i].op == KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) {
                    b2tAfterD1 = (int)i;
                } else if (cmds[i].op == KMTL_CMD_SET_PIPELINE) {
                    struct kmtl_cmd_set_pipeline c; memcpy(&c, p, sizeof(c));
                    if (c.pso_handle == [pso kidoHandle]) replayedPSO = YES;
                } else if (cmds[i].op == KMTL_CMD_SET_BYTES) {
                    struct kmtl_cmd_set_bytes c; memcpy(&c, p, sizeof(c));
                    uint32_t v = 0u;
                    memcpy(&v, p + sizeof(c), sizeof(v));
                    if (c.index == 2u && c.length == 4u && v == inlineVal) replayedBytes = YES;
                } else if (cmds[i].op == KMTL_CMD_SET_BUFFER) {
                    struct kmtl_cmd_set_buffer c; memcpy(&c, p, sizeof(c));
                    if (c.index == 0u && c.buf_handle == [bufC kidoHandle] && c.offset == 256ULL)
                        replayedBufC = YES;
                }
            }
        }
        /* Dirty T must be flushed T->B BEFORE B->T reloads it, and compute bindings must replay. */
        assert(d1Idx >= 0 && t2bIdx > d1Idx && b2tAfterD1 > t2bIdx && d2Idx > b2tAfterD1);
        assert(replayedPSO && replayedBytes && replayedBufC);

        KVM_RELEASE(pso);
        KVM_RELEASE(fn);
        KVM_RELEASE(texT);
        KVM_RELEASE(td);
        KVM_RELEASE(bufC);
        KVM_RELEASE(bufB);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestPartialSliceBlitAndRenderPreserveUntouchedSlices(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x913u];
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        KidoVirtioMTLBuffer *buf = [dev newBufferWithLength:4096u options:(KMTL_STORAGE_MODE_SHARED << 4)];
        KidoVirtioMTLBuffer *srcBuf = [dev newBufferWithLength:512u options:(KMTL_STORAGE_MODE_SHARED << 4)];

        MockTexDesc *arrTd = MakeTexDesc2D(70u, 4u, 4u, 1u | 2u | 4u);
        arrTd.textureType = MTLTextureType2DArray;
        arrTd.arrayLength = 2u;
        KidoVirtioMTLTexture *arrTex = [buf newLinearTextureWithDescriptor:arrTd offset:0u bytesPerRow:64u bytesPerImage:256u];
        assert(arrTex != nil);

        /* 1. Blit copy to slice 1 of a 2-slice linear array must pre-sync B->T before the copy. */
        KidoVirtioMTLCommandBuffer *cb1 = [q commandBuffer];
        KidoVirtioMTLBlitCommandEncoder *be = [cb1 blitCommandEncoder];
        MTLOrigin zOrg = { 0u, 0u, 0u };
        MTLSize fullSz = { 4u, 4u, 1u };
        [be copyFromBuffer:srcBuf sourceOffset:0u sourceBytesPerRow:16u sourceBytesPerImage:0u
                sourceSize:fullSz toTexture:arrTex destinationSlice:1u destinationLevel:0u destinationOrigin:zOrg];
        [be endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        [cb1 commit];
        [cb1 waitUntilCompleted];

        ParsedCmd cmds[64];
        size_t nCmds = ParseCommittedStream(&backend, cmds, 64u);
        int preSyncCount = 0, userCopyIdx = -1, flushT2BIdx = -1;
        for (size_t i = 0u; i < nCmds; i++) {
            const uint8_t *p = backend.lastStreamBytes + cmds[i].offset;
            if (cmds[i].op == KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) {
                struct kmtl_cmd_blit_buf_tex c; memcpy(&c, p, sizeof(c));
                if (c.buf_handle == [buf kidoHandle]) preSyncCount++;
                else if (c.buf_handle == [srcBuf kidoHandle]) userCopyIdx = (int)i;
            } else if (cmds[i].op == KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER) {
                flushT2BIdx = (int)i;
            }
        }
        assert(preSyncCount == 2 && userCopyIdx > 0 && flushT2BIdx > userCopyIdx);

        /* 1b. Blit copy to a single-slice texture view of slice 1 must also pre-sync B->T before the copy. */
        KidoVirtioMTLTexture *slice1View =
            [arrTex newTextureViewWithPixelFormat:70u
                                      textureType:MTLTextureType2D
                                           levels:NSMakeRange(0u, 1u)
                                           slices:NSMakeRange(1u, 1u)];
        assert(slice1View != nil);
        KidoVirtioMTLCommandBuffer *cb1b = [q commandBuffer];
        KidoVirtioMTLBlitCommandEncoder *be1b = [cb1b blitCommandEncoder];
        [be1b copyFromBuffer:srcBuf sourceOffset:0u sourceBytesPerRow:16u sourceBytesPerImage:0u
                  sourceSize:fullSz toTexture:slice1View destinationSlice:0u destinationLevel:0u destinationOrigin:zOrg];
        [be1b endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 2ULL, __ATOMIC_RELEASE);
        [cb1b commit];
        [cb1b waitUntilCompleted];
        nCmds = ParseCommittedStream(&backend, cmds, 64u);
        int viewPreSync = 0;
        for (size_t i = 0u; i < nCmds; i++) {
            const uint8_t *p = backend.lastStreamBytes + cmds[i].offset;
            if (cmds[i].op == KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) {
                struct kmtl_cmd_blit_buf_tex c; memcpy(&c, p, sizeof(c));
                if (c.buf_handle == [buf kidoHandle]) viewPreSync++;
            }
        }
        assert(viewPreSync == 2);
        KVM_RELEASE(slice1View);

        /* 2. Render Clear+Store targeting slice 1 of a 2-slice array must pre-sync B->T before RP. */
        KidoVirtioMTLCommandBuffer *cb2 = [q commandBuffer];
        MockRenderPassDesc *rpd = [[MockRenderPassDesc alloc] init];
        MockRPColorAttach *ca = rpd.colorAttachments[0];
        ca.texture = arrTex;
        ca.slice = 1u;
        ca.loadAction = 2u; /* Clear */
        ca.storeAction = 1u; /* Store */

        /* Non-resolve storeAction (1 = Store) with resolveTexture must NOT flush resolveTexture. */
        MockTexDesc *rTd = MakeTexDesc2D(70u, 4u, 4u, 1u | 2u | 4u);
        KidoVirtioMTLTexture *resTex = [buf newLinearTextureWithDescriptor:rTd offset:1024u bytesPerRow:64u bytesPerImage:0u];
        assert(resTex != nil);
        ca.resolveTexture = resTex;

        KidoVirtioMTLRenderCommandEncoder *re = [cb2 renderCommandEncoderWithDescriptor:rpd];
        [re drawPrimitives:3u vertexStart:0u vertexCount:3u];
        [re endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 3ULL, __ATOMIC_RELEASE);
        [cb2 commit];
        [cb2 waitUntilCompleted];

        nCmds = ParseCommittedStream(&backend, cmds, 64u);
        int b2tBeforeRP = 0, rpIdx = -1;
        BOOL sawResTexT2B = NO, sawArrTexT2B = NO;
        for (size_t i = 0u; i < nCmds; i++) {
            const uint8_t *p = backend.lastStreamBytes + cmds[i].offset;
            if (cmds[i].op == KMTL_CMD_BEGIN_RENDER_PASS) {
                rpIdx = (int)i;
            } else if (cmds[i].op == KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE && rpIdx < 0) {
                struct kmtl_cmd_blit_buf_tex c; memcpy(&c, p, sizeof(c));
                if (c.tex_handle == [arrTex kidoHandle]) b2tBeforeRP++;
            } else if (cmds[i].op == KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER) {
                struct kmtl_cmd_blit_buf_tex c; memcpy(&c, p, sizeof(c));
                if (c.tex_handle == [arrTex kidoHandle]) sawArrTexT2B = YES;
                if (c.tex_handle == [resTex kidoHandle]) sawResTexT2B = YES;
            }
        }
        assert(rpIdx > 0 && b2tBeforeRP == 2 && sawArrTexT2B && !sawResTexT2B);

        /* 3. Resolve storeAction (2 = MultisampleResolve) targeting slice 1 of arrTex pre-syncs and flushes. */
        MockTexDesc *msaaTd = MakeTexDesc2D(70u, 4u, 4u, 4u);
        msaaTd.textureType = MTLTextureType2DMultisample;
        msaaTd.sampleCount = 4u;
        KidoVirtioMTLTexture *msaaTex = [dev newTextureWithDescriptor:msaaTd];
        assert(msaaTex != nil);

        KidoVirtioMTLCommandBuffer *cb3 = [q commandBuffer];
        MockRenderPassDesc *rpd3 = [[MockRenderPassDesc alloc] init];
        MockRPColorAttach *ca3 = rpd3.colorAttachments[0];
        ca3.texture = msaaTex;
        ca3.resolveTexture = arrTex;
        ca3.resolveSlice = 1u;
        ca3.loadAction = 2u; /* Clear */
        ca3.storeAction = 2u; /* MultisampleResolve */
        KidoVirtioMTLRenderCommandEncoder *re3 = [cb3 renderCommandEncoderWithDescriptor:rpd3];
        [re3 drawPrimitives:3u vertexStart:0u vertexCount:3u];
        [re3 endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 4ULL, __ATOMIC_RELEASE);
        [cb3 commit];
        [cb3 waitUntilCompleted];

        nCmds = ParseCommittedStream(&backend, cmds, 64u);
        int resB2T = 0, resT2B = 0;
        rpIdx = -1;
        for (size_t i = 0u; i < nCmds; i++) {
            const uint8_t *p = backend.lastStreamBytes + cmds[i].offset;
            if (cmds[i].op == KMTL_CMD_BEGIN_RENDER_PASS) rpIdx = (int)i;
            else if (cmds[i].op == KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE && rpIdx < 0) {
                struct kmtl_cmd_blit_buf_tex c; memcpy(&c, p, sizeof(c));
                if (c.tex_handle == [arrTex kidoHandle]) resB2T++;
            } else if (cmds[i].op == KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER && rpIdx >= 0) {
                struct kmtl_cmd_blit_buf_tex c; memcpy(&c, p, sizeof(c));
                if (c.tex_handle == [arrTex kidoHandle]) resT2B++;
            }
        }
        assert(rpIdx > 0 && resB2T == 2 && resT2B == 2);

        KVM_RELEASE(rpd3);
        KVM_RELEASE(msaaTex);
        KVM_RELEASE(msaaTd);
        KVM_RELEASE(resTex);
        KVM_RELEASE(rTd);
        KVM_RELEASE(rpd);
        KVM_RELEASE(arrTex);
        KVM_RELEASE(arrTd);
        KVM_RELEASE(srcBuf);
        KVM_RELEASE(buf);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestRenderDepthAndStencilAttachmentLinearAliasSync(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x914u];
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        MockHeapDesc *hd = [[MockHeapDesc alloc] init];
        hd.size = 8192u;
        hd.storageMode = MTLStorageModePrivate;
        hd.type = 1u; /* MTLHeapTypePlacement */
        KidoVirtioMTLHeap *heap = [dev newHeapWithDescriptor:hd];
        assert(heap != nil);

        MockTexDesc *dTd = MakeTexDesc2D(252u, 4u, 4u, 1u | 4u); /* Depth32Float */
        dTd.storageMode = MTLStorageModePrivate;
        MockTexDesc *sTd = MakeTexDesc2D(253u, 4u, 4u, 1u | 4u); /* Stencil8 */
        sTd.storageMode = MTLStorageModePrivate;

        KidoVirtioMTLTexture *depthTex = [heap newTextureWithDescriptor:dTd offset:0u];
        KidoVirtioMTLTexture *stencilTex = [heap newTextureWithDescriptor:sTd offset:1024u];
        assert(depthTex != nil && stencilTex != nil);
        assert([depthTex kidoLinearAliasRoot] == depthTex);
        assert([stencilTex kidoLinearAliasRoot] == stencilTex);

        /* Pass 1: Clear + Store depth and stencil -> T->B emitted for both after END_ENCODER. */
        KidoVirtioMTLCommandBuffer *cb1 = [q commandBuffer];
        MockRenderPassDesc *rpd1 = [[MockRenderPassDesc alloc] init];
        rpd1.depthAttachment.texture = depthTex;
        rpd1.depthAttachment.loadAction = 2u; /* Clear */
        rpd1.depthAttachment.storeAction = 1u; /* Store */
        rpd1.stencilAttachment.texture = stencilTex;
        rpd1.stencilAttachment.loadAction = 2u; /* Clear */
        rpd1.stencilAttachment.storeAction = 1u; /* Store */
        KidoVirtioMTLRenderCommandEncoder *re1 = [cb1 renderCommandEncoderWithDescriptor:rpd1];
        [re1 drawPrimitives:3u vertexStart:0u vertexCount:3u];
        [re1 endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        [cb1 commit];
        [cb1 waitUntilCompleted];

        ParsedCmd cmds[64];
        size_t nCmds = ParseCommittedStream(&backend, cmds, 64u);
        BOOL sawDepthT2B = NO, sawStencilT2B = NO, sawAnyB2T = NO;
        for (size_t i = 0u; i < nCmds; i++) {
            const uint8_t *p = backend.lastStreamBytes + cmds[i].offset;
            if (cmds[i].op == KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) sawAnyB2T = YES;
            if (cmds[i].op == KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER) {
                struct kmtl_cmd_blit_buf_tex c; memcpy(&c, p, sizeof(c));
                if (c.tex_handle == [depthTex kidoHandle] && c.buf_offset == 0ULL) sawDepthT2B = YES;
                if (c.tex_handle == [stencilTex kidoHandle] && c.buf_offset == 1024ULL) sawStencilT2B = YES;
            }
        }
        assert(!sawAnyB2T && sawDepthT2B && sawStencilT2B);

        /* Pass 2: Load + DontCare depth and stencil -> B->T emitted before RP, no T->B after. */
        KidoVirtioMTLCommandBuffer *cb2 = [q commandBuffer];
        MockRenderPassDesc *rpd2 = [[MockRenderPassDesc alloc] init];
        rpd2.depthAttachment.texture = depthTex;
        rpd2.depthAttachment.loadAction = 1u; /* Load */
        rpd2.depthAttachment.storeAction = 0u; /* DontCare */
        rpd2.stencilAttachment.texture = stencilTex;
        rpd2.stencilAttachment.loadAction = 1u; /* Load */
        rpd2.stencilAttachment.storeAction = 0u; /* DontCare */
        KidoVirtioMTLRenderCommandEncoder *re2 = [cb2 renderCommandEncoderWithDescriptor:rpd2];
        [re2 drawPrimitives:3u vertexStart:0u vertexCount:3u];
        [re2 endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 2ULL, __ATOMIC_RELEASE);
        [cb2 commit];
        [cb2 waitUntilCompleted];

        nCmds = ParseCommittedStream(&backend, cmds, 64u);
        BOOL sawDepthB2T = NO, sawStencilB2T = NO, sawAnyT2B = NO;
        for (size_t i = 0u; i < nCmds; i++) {
            const uint8_t *p = backend.lastStreamBytes + cmds[i].offset;
            if (cmds[i].op == KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER) sawAnyT2B = YES;
            if (cmds[i].op == KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) {
                struct kmtl_cmd_blit_buf_tex c; memcpy(&c, p, sizeof(c));
                if (c.tex_handle == [depthTex kidoHandle] && c.buf_offset == 0ULL) sawDepthB2T = YES;
                if (c.tex_handle == [stencilTex kidoHandle] && c.buf_offset == 1024ULL) sawStencilB2T = YES;
            }
        }
        assert(sawDepthB2T && sawStencilB2T && !sawAnyT2B);

        KVM_RELEASE(rpd2);
        KVM_RELEASE(rpd1);
        KVM_RELEASE(stencilTex);
        KVM_RELEASE(depthTex);
        KVM_RELEASE(sTd);
        KVM_RELEASE(dTd);
        KVM_RELEASE(heap);
        KVM_RELEASE(hd);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestComputeFlushInvalidatesInactiveAliasesAndLatchesStreamOverflow(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x915u];
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        KidoVirtioMTLBuffer *buf = [dev newBufferWithLength:4096u options:(KMTL_STORAGE_MODE_SHARED << 4)];
        MockTexDesc *roTd = MakeTexDesc2D(70u, 4u, 4u, 1u);
        MockTexDesc *woTd = MakeTexDesc2D(70u, 4u, 4u, 2u);
        /* Two overlapping linear textures on the same buffer range. */
        KidoVirtioMTLTexture *texA = [buf newLinearTextureWithDescriptor:roTd offset:0u bytesPerRow:64u bytesPerImage:0u];
        KidoVirtioMTLTexture *texB = [buf newLinearTextureWithDescriptor:woTd offset:0u bytesPerRow:64u bytesPerImage:0u];
        assert(texA != nil && texB != nil);

        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *ce = [cb computeCommandEncoder];
        MTLSize grid = { 1u, 1u, 1u }, tg = { 1u, 1u, 1u };

        /* Dispatch 1: binds texA (synced) and writes texB (dirty). */
        [ce setTexture:texA atIndex:0u];
        [ce setTexture:texB atIndex:1u];
        [ce dispatchThreadgroups:grid threadsPerThreadgroup:tg];

        /* Dispatch 2: unbinds texA (now inactive!) and binds another overlapping texture/buffer to flush texB->B. */
        [ce setTexture:nil atIndex:0u];
        [ce setTexture:nil atIndex:1u];
        [ce setBuffer:buf offset:0u atIndex:0u];
        [ce dispatchThreadgroups:grid threadsPerThreadgroup:tg];

        /* Dispatch 3: unbinds buf and rebinds texA -> must re-sync B->T because texB flush invalidated texA. */
        [ce setBuffer:nil offset:0u atIndex:0u];
        [ce setTexture:texA atIndex:0u];
        [ce dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        [ce endEncoding];

        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        [cb commit];
        [cb waitUntilCompleted];

        ParsedCmd cmds[64];
        size_t nCmds = ParseCommittedStream(&backend, cmds, 64u);
        int dispatches = 0;
        BOOL sawB2TBeforeD3 = NO;
        for (size_t i = 0u; i < nCmds; i++) {
            if (cmds[i].op == KMTL_CMD_DISPATCH_THREADGROUPS) {
                dispatches++;
            } else if (dispatches == 2 && cmds[i].op == KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) {
                struct kmtl_cmd_blit_buf_tex c;
                memcpy(&c, backend.lastStreamBytes + cmds[i].offset, sizeof(c));
                if (c.tex_handle == [texA kidoHandle])
                    sawB2TBeforeD3 = YES;
            }
        }
        assert(dispatches == 3 && sawB2TBeforeD3);

        /* Stream-cap overflow must latch _encodeFailed and fail commit without submitting corrupt stream. */
        KidoVirtioMTLCommandBuffer *cbOvf = [q commandBuffer];
        uint32_t commitsBefore = backend.commitCount;
        uint8_t dummy[16] = { 0 };
        cbOvf->_streamLen = KMTL_MAX_CMD_PAYLOAD - 4u;
        assert([cbOvf kidoAppendBytes:dummy length:sizeof(dummy)] == NO);
        assert(cbOvf->_encodeFailed == YES);
        [cbOvf commit];
        assert([cbOvf status] == MTLCommandBufferStatusError);
        assert(backend.commitCount == commitsBefore);

        KVM_RELEASE(texB);
        KVM_RELEASE(texA);
        KVM_RELEASE(woTd);
        KVM_RELEASE(roTd);
        KVM_RELEASE(buf);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestRenderBindUnbindAndComputeDanglingSlotAvoidClobber(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x916u];
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        KidoVirtioMTLBuffer *buf = [dev newBufferWithLength:4096u options:(KMTL_STORAGE_MODE_SHARED << 4)];
        MockTexDesc *rwTd = MakeTexDesc2D(70u, 4u, 4u, 1u | 2u); /* ShaderRead | ShaderWrite */
        KidoVirtioMTLTexture *texRW = [buf newLinearTextureWithDescriptor:rwTd offset:0u bytesPerRow:64u bytesPerImage:0u];
        MockTexDesc *rtTd = MakeTexDesc2D(80u, 4u, 4u, 4u);
        KidoVirtioMTLTexture *rtTex = [dev newTextureWithDescriptor:rtTd];
        assert(texRW != nil && rtTex != nil);

        /* 1. Render: bind then unbind ShaderWrite linear texture BEFORE draw -> no T->B flush. */
        KidoVirtioMTLCommandBuffer *cbR1 = [q commandBuffer];
        MockRenderPassDesc *rpd = [[MockRenderPassDesc alloc] init];
        ((MockRPColorAttach *)rpd.colorAttachments[0]).texture = rtTex;
        ((MockRPColorAttach *)rpd.colorAttachments[0]).loadAction = 2u;
        ((MockRPColorAttach *)rpd.colorAttachments[0]).storeAction = 1u;
        KidoVirtioMTLRenderCommandEncoder *re1 = [cbR1 renderCommandEncoderWithDescriptor:rpd];
        [re1 setFragmentTexture:texRW atIndex:0u];
        [re1 setFragmentTexture:nil atIndex:0u];
        [re1 setFragmentBuffer:buf offset:0u atIndex:0u];
        [re1 drawPrimitives:3u vertexStart:0u vertexCount:3u];
        [re1 endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        [cbR1 commit];
        [cbR1 waitUntilCompleted];

        ParsedCmd cmds[64];
        size_t nCmds = ParseCommittedStream(&backend, cmds, 64u);
        for (size_t i = 0u; i < nCmds; i++)
            assert(cmds[i].op != KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER);

        /* 2. Render: draw WHILE texRW is bound, then unbind -> T->B IS flushed at endEncoding. */
        KidoVirtioMTLCommandBuffer *cbR2 = [q commandBuffer];
        KidoVirtioMTLRenderCommandEncoder *re2 = [cbR2 renderCommandEncoderWithDescriptor:rpd];
        [re2 setFragmentTexture:texRW atIndex:0u];
        [re2 drawPrimitives:3u vertexStart:0u vertexCount:3u];
        [re2 setFragmentTexture:nil atIndex:0u];
        [re2 endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 2ULL, __ATOMIC_RELEASE);
        [cbR2 commit];
        [cbR2 waitUntilCompleted];

        nCmds = ParseCommittedStream(&backend, cmds, 64u);
        BOOL sawT2B = NO;
        for (size_t i = 0u; i < nCmds; i++) {
            if (cmds[i].op == KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER) sawT2B = YES;
        }
        assert(sawT2B);

        /* 3. Compute: dangling Read|Write texture across PSO change while Dispatch 2 writes aliasing buffer B
         *    must NOT emit T->B after Dispatch 2 (would overwrite B's new output). */
        static const uint8_t kAIR[] = { 'B', 'C', 0xC0u, 0xDEu, 0x21u, 0x0Cu, 0x00u, 0x00u };
        MockMTLFunction *fn1 = [[MockMTLFunction alloc] initWithName:@"k1"
                                                             bitcode:[NSData dataWithBytes:kAIR length:sizeof(kAIR)]
                                                        functionType:3u];
        MockMTLFunction *fn2 = [[MockMTLFunction alloc] initWithName:@"k2"
                                                             bitcode:[NSData dataWithBytes:kAIR length:sizeof(kAIR)]
                                                        functionType:3u];
        NSError *err = nil;
        KidoVirtioMTLComputePipelineState *pso1 = [dev newComputePipelineStateWithFunction:fn1 error:&err];
        KidoVirtioMTLComputePipelineState *pso2 = [dev newComputePipelineStateWithFunction:fn2 error:&err];
        assert(pso1 != nil && pso2 != nil);

        KidoVirtioMTLCommandBuffer *cbC = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *ce = [cbC computeCommandEncoder];
        MTLSize grid = { 1u, 1u, 1u }, tg = { 1u, 1u, 1u };
        [ce setComputePipelineState:pso1];
        [ce setTexture:texRW atIndex:0u];
        [ce dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        /* Switch PSO, leave texRW dangling in slot 0, bind aliasing buffer buf to write buf. */
        [ce setComputePipelineState:pso2];
        [ce setBuffer:buf offset:0u atIndex:0u];
        [ce dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        [ce endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 3ULL, __ATOMIC_RELEASE);
        [cbC commit];
        [cbC waitUntilCompleted];

        nCmds = ParseCommittedStream(&backend, cmds, 64u);
        int d1Idx = -1, d2Idx = -1;
        BOOL sawT2BBetween = NO, sawT2BAfterD2 = NO;
        for (size_t i = 0u; i < nCmds; i++) {
            if (cmds[i].op == KMTL_CMD_DISPATCH_THREADGROUPS) {
                if (d1Idx < 0) d1Idx = (int)i;
                else d2Idx = (int)i;
            } else if (cmds[i].op == KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER) {
                if (d1Idx >= 0 && d2Idx < 0) sawT2BBetween = YES;
                if (d2Idx >= 0) sawT2BAfterD2 = YES;
            }
        }
        assert(d1Idx >= 0 && d2Idx > d1Idx && sawT2BBetween && !sawT2BAfterD2);

        KVM_RELEASE(pso2);
        KVM_RELEASE(pso1);
        KVM_RELEASE(fn2);
        KVM_RELEASE(fn1);
        KVM_RELEASE(rpd);
        KVM_RELEASE(rtTex);
        KVM_RELEASE(rtTd);
        KVM_RELEASE(texRW);
        KVM_RELEASE(rwTd);
        KVM_RELEASE(buf);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestReadOnlyNoCopyLinearReplaceRegionAndSubBufferBlitBounds(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x917u];
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];

        /* 1. PROT_READ noCopy buffer + linear texture replaceRegion: must never fault. */
        size_t pageSz = (size_t)getpagesize();
        void *roMem = mmap(NULL, pageSz, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
        assert(roMem != MAP_FAILED);
        memset(roMem, 0x5A, pageSz);
        assert(mprotect(roMem, pageSz, PROT_READ) == 0);

        KidoVirtioMTLBuffer *roBuf = [dev newBufferWithBytesNoCopy:roMem length:pageSz options:0u deallocator:nil];
        assert(roBuf != nil);
        assert(roBuf->_noCopyReadOnly == YES);

        MockTexDesc *td = MakeTexDesc2D(70u, 4u, 4u, 1u | 2u);
        KidoVirtioMTLTexture *roTex = [roBuf newLinearTextureWithDescriptor:td offset:0u bytesPerRow:64u bytesPerImage:0u];
        assert(roTex != nil);

        uint8_t uploadPx[64];
        memset(uploadPx, 0xCC, sizeof(uploadPx));
        MTLRegion reg = { { 0u, 0u, 0u }, { 4u, 4u, 1u } };
        uint32_t repBefore = backend.replaceRegionCount;
        [roTex replaceRegion:reg mipmapLevel:0u withBytes:uploadPx bytesPerRow:16u];
        assert(backend.replaceRegionCount == repBefore + 1u);
        assert(((const uint8_t *)roMem)[0] == 0x5Au); /* Read-only mapping untouched. */

        KVM_RELEASE(roTex);
        KVM_RELEASE(roBuf);
        munmap(roMem, pageSz);

        /* 2. Heap sub-buffer OOB replaceRegion: and OOB blit copy/fill must never clobber adjacent allocation. */
        MockHeapDesc *hd = [[MockHeapDesc alloc] init];
        hd.size = 2048u;
        hd.storageMode = MTLStorageModeShared;
        hd.type = 0u;
        KidoVirtioMTLHeap *heap = [dev newHeapWithDescriptor:hd];
        assert(heap != nil);

        KidoVirtioMTLBuffer *bLeft = [heap newBufferWithLength:512u options:0u];
        KidoVirtioMTLBuffer *bRight = [heap newBufferWithLength:512u options:0u];
        assert(bLeft != nil && bRight != nil);
        memset([bLeft contents], 0x11, 512u);
        memset([bRight contents], 0xEE, 512u);

        KidoVirtioMTLTexture *tLeft = [bLeft newLinearTextureWithDescriptor:td offset:0u bytesPerRow:64u bytesPerImage:0u];
        assert(tLeft != nil);
        /* OOB slice / y-origin must fail pre-validation with zero bytes written into bLeft or bRight. */
        MTLRegion oobReg = { { 0u, 2u, 0u }, { 4u, 4u, 1u } };
        [tLeft replaceRegion:oobReg mipmapLevel:0u withBytes:uploadPx bytesPerRow:16u];
        [tLeft replaceRegion:reg mipmapLevel:0u slice:1u withBytes:uploadPx bytesPerRow:16u bytesPerImage:0u];
        for (size_t i = 0u; i < 512u; i++) {
            assert(((const uint8_t *)[bLeft contents])[i] == 0x11u);
            assert(((const uint8_t *)[bRight contents])[i] == 0xEEu);
        }

        /* OOB blit copyFromBuffer: and fillBuffer: on sub-buffer must be rejected (0 commands emitted). */
        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        KidoVirtioMTLBlitCommandEncoder *be = [cb blitCommandEncoder];
        [be copyFromBuffer:bLeft sourceOffset:0u toBuffer:bLeft destinationOffset:256u size:512u];
        [be fillBuffer:bLeft range:NSMakeRange(400u, 256u) value:0x99u];
        [be endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        [cb commit];
        [cb waitUntilCompleted];

        ParsedCmd cmds[32];
        size_t nCmds = ParseCommittedStream(&backend, cmds, 32u);
        for (size_t i = 0u; i < nCmds; i++) {
            assert(cmds[i].op != KMTL_CMD_BLIT_COPY_BUFFER);
            assert(cmds[i].op != KMTL_CMD_BLIT_FILL_BUFFER);
        }

        KVM_RELEASE(tLeft);
        KVM_RELEASE(bRight);
        KVM_RELEASE(bLeft);
        KVM_RELEASE(heap);
        KVM_RELEASE(hd);
        KVM_RELEASE(td);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

typedef struct ParallelWorkerCtx {
    KVM_UNSAFE KidoVirtioMTLRenderCommandEncoder *child;
    KVM_UNSAFE KidoVirtioMTLTexture *tex;
    KVM_UNSAFE KidoVirtioMTLBuffer *buf;
    uint32_t marker;
} ParallelWorkerCtx;

static void *
ParallelChildWorkerThread(void *arg)
{
    ParallelWorkerCtx *ctx = (ParallelWorkerCtx *)arg;
    @autoreleasepool {
        [ctx->child setFragmentTexture:ctx->tex atIndex:0u];
        [ctx->child setVertexBuffer:ctx->buf offset:0u atIndex:0u];
        [ctx->child setVertexBytes:&ctx->marker length:sizeof(ctx->marker) atIndex:1u];
        [ctx->child drawPrimitives:3u vertexStart:0u vertexCount:3u];
        [ctx->child endEncoding];
    }
    return NULL;
}

static void
TestParallelRenderCommandEncoderConcurrentChildren(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x918u];
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        MockTexDesc *rtTd = MakeTexDesc2D(80u, 8u, 8u, 4u);
        KidoVirtioMTLTexture *rtTex = [dev newTextureWithDescriptor:rtTd];
        MockTexDesc *linTd = MakeTexDesc2D(70u, 4u, 4u, 1u | 2u);

        KidoVirtioMTLBuffer *bufs[4];
        KidoVirtioMTLTexture *texs[4];
        for (int i = 0; i < 4; i++) {
            bufs[i] = [dev newBufferWithLength:1024u options:(KMTL_STORAGE_MODE_SHARED << 4)];
            texs[i] = [bufs[i] newLinearTextureWithDescriptor:linTd offset:0u bytesPerRow:64u bytesPerImage:0u];
            assert(bufs[i] != nil && texs[i] != nil);
        }

        MockRenderPassDesc *rpd = [[MockRenderPassDesc alloc] init];
        ((MockRPColorAttach *)rpd.colorAttachments[0]).texture = rtTex;
        ((MockRPColorAttach *)rpd.colorAttachments[0]).loadAction = 2u;
        ((MockRPColorAttach *)rpd.colorAttachments[0]).storeAction = 1u;

        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        KidoVirtioMTLParallelRenderCommandEncoder *pe = [cb parallelRenderCommandEncoderWithDescriptor:rpd];
        assert(pe != nil);

        ParallelWorkerCtx ctxs[4];
        pthread_t threads[4];
        for (int i = 0; i < 4; i++) {
            ctxs[i].child = KVM_RETAIN([pe renderCommandEncoder]);
            assert(ctxs[i].child != nil);
            ctxs[i].tex = texs[i];
            ctxs[i].buf = bufs[i];
            ctxs[i].marker = 0x100u + (uint32_t)i;
        }
        /* Encode on all 4 child encoders concurrently on separate threads. */
        for (int i = 0; i < 4; i++)
            assert(pthread_create(&threads[i], NULL, ParallelChildWorkerThread, &ctxs[i]) == 0);
        for (int i = 0; i < 4; i++) {
            pthread_join(threads[i], NULL);
            KVM_RELEASE(ctxs[i].child);
        }

        [pe endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        [cb commit];
        [cb waitUntilCompleted];
        assert([cb status] == MTLCommandBufferStatusCompleted);

        ParsedCmd cmds[64];
        size_t nCmds = ParseCommittedStream(&backend, cmds, 64u);
        int rpIdx = -1, b2tCount = 0, t2bCount = 0, markerCount = 0;
        uint32_t markers[4] = { 0, 0, 0, 0 };
        for (size_t i = 0u; i < nCmds; i++) {
            const uint8_t *p = backend.lastStreamBytes + cmds[i].offset;
            if (cmds[i].op == KMTL_CMD_BEGIN_RENDER_PASS) {
                rpIdx = (int)i;
            } else if (cmds[i].op == KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) {
                assert(rpIdx < 0); /* All B->T must precede BEGIN_RENDER_PASS. */
                b2tCount++;
            } else if (cmds[i].op == KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER) {
                assert(rpIdx >= 0); /* All T->B must follow END_ENCODER. */
                t2bCount++;
            } else if (cmds[i].op == KMTL_CMD_SET_VERTEX_BYTES) {
                struct kmtl_cmd_set_bytes c; memcpy(&c, p, sizeof(c));
                uint32_t m = 0u;
                memcpy(&m, p + sizeof(c), sizeof(m));
                assert(markerCount < 4);
                markers[markerCount++] = m;
            }
        }
        assert(rpIdx > 0 && b2tCount == 4 && t2bCount == 4 && markerCount == 4);
        /* Verify child streams merged in strict child-creation order. */
        for (int i = 0; i < 4; i++)
            assert(markers[i] == 0x100u + (uint32_t)i);

        for (int i = 0; i < 4; i++) {
            KVM_RELEASE(texs[i]);
            KVM_RELEASE(bufs[i]);
        }
        KVM_RELEASE(rpd);
        KVM_RELEASE(linTd);
        KVM_RELEASE(rtTex);
        KVM_RELEASE(rtTd);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

typedef struct FinalizeWaiterCtx {
    KVM_UNSAFE KidoVirtioMTLCommandBuffer *cb;
    KVM_UNSAFE dispatch_semaphore_t enteredWait;
    KVM_UNSAFE dispatch_semaphore_t waiterDone;
} FinalizeWaiterCtx;

static void *
FinalizeWaiterThread(void *arg)
{
    FinalizeWaiterCtx *ctx = (FinalizeWaiterCtx *)arg;
    @autoreleasepool {
        dispatch_semaphore_signal(ctx->enteredWait);
        [ctx->cb waitUntilCompleted];
        dispatch_semaphore_signal(ctx->waiterDone);
    }
    return NULL;
}

static void
TestFinalizeBroadcastsBeforeNoCopyDeallocatorAndHoldsSelfAlive(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x919u];
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];

        /* 1. Deallocator waiting on a thread blocked in waitUntilCompleted must NOT deadlock. */
        uint8_t userMem[64];
        memset(userMem, 0x22, sizeof(userMem));
        dispatch_semaphore_t enteredWait = dispatch_semaphore_create(0);
        dispatch_semaphore_t waiterDone = dispatch_semaphore_create(0);
        __block BOOL deallocSawWaiterDone = NO;

        KidoVirtioMTLCommandBuffer *cb = KVM_RETAIN([q commandBuffer]);
        @autoreleasepool {
            KidoVirtioMTLBuffer *nc = [dev newBufferWithBytesNoCopy:userMem
                                                             length:sizeof(userMem)
                                                            options:0u
                                                        deallocator:^(void *ptr, NSUInteger len) {
                                                            (void)ptr; (void)len;
                                                            /* Wait for the waitUntilCompleted thread to wake up! */
                                                            long rc = dispatch_semaphore_wait(
                                                                waiterDone,
                                                                dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC));
                                                            deallocSawWaiterDone = (rc == 0);
                                                        }];
            assert(nc != nil);
            KidoVirtioMTLBlitCommandEncoder *be = [cb blitCommandEncoder];
            [be fillBuffer:nc range:NSMakeRange(0u, 32u) value:0x44u];
            [be endEncoding];
            KVM_RELEASE(nc);
        }

        /* Simulate in-flight finalization by spawning waiter while we finalize on this thread. */
        [cb addCompletedHandler:^(id buf) {
            (void)buf;
            /* Hold finalizing state briefly until waiter enters waitUntilCompleted. */
            (void)dispatch_semaphore_wait(enteredWait, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC));
            usleep(5000);
        }];

        FinalizeWaiterCtx wctx = { cb, enteredWait, waiterDone };
        pthread_t waiterThr;
        /* Mark CB already committed with seq=1 so waiter joins _finalizing -> _finalized wait. */
        pthread_mutex_lock(&cb->_stateLock);
        cb->_status = MTLCommandBufferStatusScheduled;
        cb->_commitSeq = 1ULL;
        pthread_mutex_unlock(&cb->_stateLock);

        assert(pthread_create(&waiterThr, NULL, FinalizeWaiterThread, &wctx) == 0);
        [cb kidoFinalizeWithError:KMTL_OK gpuStart:1.0 gpuEnd:2.0];
        pthread_join(waiterThr, NULL);
        assert(deallocSawWaiterDone == YES);
        KVM_RELEASE(cb);

        /* 2. Finalizing a CB whose last strong reference is released inside its own completedHandler
         *    must not UAF when locking _stateLock afterward. */
        __block KidoVirtioMTLCommandBuffer *lastRefCB = [[KidoVirtioMTLCommandBuffer alloc] initWithQueue:q];
        [lastRefCB addCompletedHandler:^(id buf) {
            (void)buf;
            KidoVirtioMTLCommandBuffer *drop = lastRefCB;
            lastRefCB = nil;
            KVM_RELEASE(drop);
        }];
        [lastRefCB kidoFinalizeWithError:KMTL_OK gpuStart:1.0 gpuEnd:2.0];
        assert(lastRefCB == nil);

#if !__has_feature(objc_arc)
        dispatch_release(enteredWait);
        dispatch_release(waiterDone);
#endif
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestHeapSizingOverflowLinearAdmissionAndPlacementRules(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x91Au];

        /* 1. Sizing overflow & mipmap >= 64 shift safety. */
        MockTexDesc *bigTd = MakeTexDesc2D(70u, 16u, 16u, 1u);
        bigTd.mipmapLevelCount = 128u;
        MTLSizeAndAlign saMip = [dev heapTextureSizeAndAlignWithDescriptor:bigTd];
        assert(saMip.size >= 16u * 64u && saMip.align == 64u);

        bigTd.textureType = MTLTextureTypeCubeArray;
        bigTd.width = 4096u;
        bigTd.height = 4096u;
        bigTd.arrayLength = NSUIntegerMax / 2u;
        bigTd.sampleCount = 4u;
        MTLSizeAndAlign saOvf = [dev heapTextureSizeAndAlignWithDescriptor:bigTd];
        assert(saOvf.size == NSUIntegerMax && saOvf.align == 64u);

        MTLSizeAndAlign saBufOvf = [dev heapBufferSizeAndAlignWithLength:(NSUIntegerMax - 10u) options:0u];
        assert(saBufOvf.size == NSUIntegerMax && saBufOvf.align == 256u);

        /* 2. Linear texture admission rejects mipmapLevelCount > 1, MSAA, and misaligned Depth16 slice stride. */
        KidoVirtioMTLBuffer *buf = [dev newBufferWithLength:8192u options:(KMTL_STORAGE_MODE_SHARED << 4)];
        MockTexDesc *badMip = MakeTexDesc2D(70u, 4u, 4u, 1u);
        badMip.mipmapLevelCount = 2u;
        assert([buf newLinearTextureWithDescriptor:badMip offset:0u bytesPerRow:64u bytesPerImage:0u] == nil);

        MockTexDesc *badMsaa = MakeTexDesc2D(70u, 4u, 4u, 1u);
        badMsaa.textureType = MTLTextureType2DMultisample;
        badMsaa.sampleCount = 1u;
        assert([buf newLinearTextureWithDescriptor:badMsaa offset:0u bytesPerRow:64u bytesPerImage:0u] == nil);

        MockTexDesc *d16Arr = MakeTexDesc2D(250u, 3u, 1u, 1u); /* Depth16Unorm: 2 bpp, offAlign = 4 */
        d16Arr.textureType = MTLTextureType2DArray;
        d16Arr.arrayLength = 2u;
        /* bytesPerImage = 6 is multiple of bpb (2) but NOT offAlign (4) -> must reject! */
        assert([buf newLinearTextureWithDescriptor:d16Arr offset:0u bytesPerRow:6u bytesPerImage:6u] == nil);
        KidoVirtioMTLTexture *d16Ok = [buf newLinearTextureWithDescriptor:d16Arr offset:0u bytesPerRow:8u bytesPerImage:8u];
        assert(d16Ok != nil);

        /* 3. Placement heap rejects non-offset allocators & misaligned offsets, and reserves sa.size. */
        MockHeapDesc *phd = [[MockHeapDesc alloc] init];
        phd.size = 4096u;
        phd.storageMode = MTLStorageModePrivate;
        phd.type = 1u; /* MTLHeapTypePlacement */
        KidoVirtioMTLHeap *pHeap = [dev newHeapWithDescriptor:phd];
        assert(pHeap != nil);

        assert([pHeap newBufferWithLength:256u options:0u] == nil);
        assert([pHeap newTextureWithDescriptor:bigTd] == nil);
        assert([pHeap newBufferWithLength:256u options:0u offset:16u] == nil); /* misaligned < 256 */
        MockTexDesc *okTd = MakeTexDesc2D(70u, 4u, 4u, 1u);
        assert([pHeap newTextureWithDescriptor:okTd offset:16u] == nil); /* misaligned < 64 */

        KidoVirtioMTLBuffer *pSmall = [pHeap newBufferWithLength:100u options:0u offset:0u];
        assert(pSmall != nil);
        assert([pSmall length] == 100u);
        assert([pSmall allocatedSize] == 256u);
        assert([pHeap usedSize] == 256u);

        /* 4. Texture view and buffer-backed texture delegate isAliasable to parent. */
        KidoVirtioMTLBuffer *pLinBuf = [pHeap newBufferWithLength:1024u options:0u offset:512u];
        KidoVirtioMTLTexture *pLinTex = [pLinBuf newLinearTextureWithDescriptor:okTd offset:0u bytesPerRow:64u bytesPerImage:0u];
        KidoVirtioMTLTexture *pLinView = [pLinTex newTextureViewWithPixelFormat:71u];
        assert(pLinTex != nil && pLinView != nil);
        assert([pLinBuf isAliasable] == NO && [pLinTex isAliasable] == NO && [pLinView isAliasable] == NO);
        [pLinBuf makeAliasable];
        assert([pLinBuf isAliasable] == YES && [pLinTex isAliasable] == YES && [pLinView isAliasable] == YES);

        /* 5. Private buffer gpuAddress uses 4 GiB per-handle stride (no collision at offset >= 64 KiB). */
        KidoVirtioMTLBuffer *priv1 = [dev newBufferWithLength:131072u options:(KMTL_STORAGE_MODE_PRIVATE << 4)];
        KidoVirtioMTLBuffer *priv2 = [dev newBufferWithLength:131072u options:(KMTL_STORAGE_MODE_PRIVATE << 4)];
        assert(priv1 != nil && priv2 != nil);
        assert([priv2 gpuAddress] >= [priv1 gpuAddress] + 131072ULL);

        KVM_RELEASE(priv2);
        KVM_RELEASE(priv1);
        KVM_RELEASE(pLinView);
        KVM_RELEASE(pLinTex);
        KVM_RELEASE(pLinBuf);
        KVM_RELEASE(pSmall);
        KVM_RELEASE(okTd);
        KVM_RELEASE(pHeap);
        KVM_RELEASE(phd);
        KVM_RELEASE(d16Ok);
        KVM_RELEASE(d16Arr);
        KVM_RELEASE(badMsaa);
        KVM_RELEASE(badMip);
        KVM_RELEASE(buf);
        KVM_RELEASE(bigTd);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
OverflowGpuMutateCommitHook(MockBackend *b, const struct kmtl_uc_call *call, void *hookCtx)
{
    (void)call;
    uint8_t xorVal = *(const uint8_t *)hookCtx;
    if (b->overflowStore && b->overflowStoreLen >= 16u) {
        b->overflowStore[0] ^= xorVal;
        b->overflowStore[15] ^= xorVal;
        b->overflowStore[b->overflowStoreLen - 1u] ^= xorVal;
    }
}

static void
TestThreadgroupMemoryLengthAlignment(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x950u];
        assert(dev != nil);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        /* Encode 0B, 1B, 4B, 15B, 16B, 17B, and 32B threadgroup lengths and verify 16B round-up. */
        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc = [cb computeCommandEncoder];
        [enc setThreadgroupMemoryLength:0u atIndex:0u];
        [enc setThreadgroupMemoryLength:1u atIndex:1u];
        [enc setThreadgroupMemoryLength:4u atIndex:2u];
        [enc setThreadgroupMemoryLength:15u atIndex:3u];
        [enc setThreadgroupMemoryLength:16u atIndex:4u];
        [enc setThreadgroupMemoryLength:17u atIndex:5u];
        [enc setThreadgroupMemoryLength:32u atIndex:6u];
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        assert([cb status] == MTLCommandBufferStatusCompleted);

        const uint32_t expected[7] = { 0u, 16u, 16u, 16u, 16u, 32u, 32u };
        ParsedCmd cmds[32];
        size_t n = ParseCommittedStream(&backend, cmds, 32u);
        uint32_t seen = 0u;
        for (size_t i = 0u; i < n; i++) {
            if (cmds[i].op == KMTL_CMD_SET_TG_MEM) {
                struct kmtl_cmd_set_tg_mem c;
                memcpy(&c, backend.lastStreamBytes + cmds[i].offset, sizeof(c));
                assert(c.index == seen);
                assert(c.length == expected[seen]);
                seen++;
            }
        }
        assert(seen == 7u);

        /* Overflow near UINT32_MAX - 15 must fail the command buffer cleanly instead of wrapping. */
        KidoVirtioMTLCommandBuffer *badCb = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *badEnc = [badCb computeCommandEncoder];
        [badEnc setThreadgroupMemoryLength:(NSUInteger)(UINT32_MAX - 3u) atIndex:1u];
        [badEnc endEncoding];
        [badCb commit];
        [badCb waitUntilCompleted];
        assert([badCb status] == MTLCommandBufferStatusError);

        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestBar4OverflowSharedBufferLifecycleAndSync(void)
{
    const size_t kBigLen = 5u * 1024u * 1024u; /* 5 MiB (> 4 MiB KVM_BUF_XFER_CHUNK) */
    uint8_t *hostStore = (uint8_t *)calloc(1u, kBigLen);
    assert(hostStore != NULL);

    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.forceOverflowSharedBuffers = YES;
    backend.disableDiffBuffer = YES; /* Exercise full-buffer fallback <= 4 MiB chunking path. */
    backend.overflowStore = hostStore;
    backend.overflowStoreLen = kBigLen;
    uint8_t gpuXor = 0x5Au;
    backend.onCommitEnter = OverflowGpuMutateCommitHook;
    backend.onCommitCtx = &gpuXor;

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    __block BOOL deallocCalled = NO;
    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x951u];
        assert(dev != nil);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        /* 1. Large 5 MiB BAR4-overflow Shared buffer: no BAR4 mapBuffer RPC, lazy GPU-only pass. */
        KidoVirtioMTLBuffer *bigBuf = [dev newBufferWithLength:kBigLen options:0u];
        assert(bigBuf != nil);
        assert(bigBuf->_isOverflowShared == YES);
        assert(bigBuf->_shmOffset == KMTL_SHM_OFFSET_NONE);
        assert(backend.mapBufCount == 0u);

        /* Commit without calling [bigBuf contents]: 0 uploads, 0 eager readbacks; GPU mutates hostStore. */
        KidoVirtioMTLCommandBuffer *cb1 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc1 = [cb1 computeCommandEncoder];
        [enc1 setBuffer:bigBuf offset:0u atIndex:0u];
        [enc1 endEncoding];
        [cb1 commit];
        [cb1 waitUntilCompleted];
        assert([cb1 status] == MTLCommandBufferStatusCompleted);
        assert(backend.writeBufCount == 0u);
        assert(backend.readBufCount == 0u);
        assert(hostStore[0] == 0x5Au && hostStore[15] == 0x5Au && hostStore[kBigLen - 1u] == 0x5Au);

        /* First [bigBuf contents] falls back cleanly when host returns KMTL_ERR_UNSUPP for DIFF_BUFFER,
         * downloading in <= 4 MiB chunks (2 RPCs: 4 MiB + 1 MiB) and caching fallback on device. */
        uint8_t *bigPtr = (uint8_t *)[bigBuf contents];
        assert(bigPtr != NULL);
        assert(backend.diffBufCount == 1u);
        assert(backend.readBufCount == 2u);
        assert(backend.maxReadBufChunk == (uint32_t)KVM_BUF_XFER_CHUNK);
        assert(bigPtr[0] == 0x5Au && bigPtr[15] == 0x5Au && bigPtr[kBigLen - 1u] == 0x5Au);

        /* 2. Full 5 MiB CPU write -> commit uploads in <= 4 MiB coalesced chunks (2 RPCs: 4 MiB + 1 MiB),
         *    GPU XORs, completion reads back via cached fallback (2 chunks, 0 extra DIFF_BUFFER calls). */
        memset(bigPtr, 0x44, kBigLen);
        bigPtr[0] = 0x11u;
        bigPtr[15] = 0x22u;
        bigPtr[kBigLen - 1u] = 0x33u;

        KidoVirtioMTLCommandBuffer *cb2 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc2 = [cb2 computeCommandEncoder];
        [enc2 setBuffer:bigBuf offset:0u atIndex:0u];
        [enc2 endEncoding];
        [cb2 commit];
        [cb2 waitUntilCompleted];
        assert([cb2 status] == MTLCommandBufferStatusCompleted);
        assert(backend.diffBufCount == 1u);
        assert(backend.writeBufCount == 2u);
        assert(backend.maxWriteBufChunk == (uint32_t)KVM_BUF_XFER_CHUNK);
        assert(backend.readBufCount == 4u);
        assert(bigPtr[0] == (0x11u ^ 0x5Au));
        assert(bigPtr[15] == (0x22u ^ 0x5Au));
        assert(bigPtr[kBigLen - 1u] == (0x33u ^ 0x5Au));

        /* 3. didModifyRange: uploads just the modified sub-range. */
        uint32_t prevWrites = backend.writeBufCount;
        bigPtr[100] = 0x7Eu;
        [bigBuf didModifyRange:NSMakeRange(100u, 16u)];
        assert(backend.writeBufCount == prevWrites + 1u);
        assert(hostStore[100] == 0x7Eu);

        /* 4. newBufferWithBytes: uploads initial data on first commit even without [contents]. */
        memset(hostStore, 0, 4096u);
        uint8_t initData[64];
        memset(initData, 0xA5, sizeof(initData));
        KidoVirtioMTLBuffer *initBuf = [dev newBufferWithBytes:initData length:sizeof(initData) options:0u];
        assert(initBuf != nil && initBuf->_isOverflowShared == YES);
        prevWrites = backend.writeBufCount;
        KidoVirtioMTLCommandBuffer *cb3 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc3 = [cb3 computeCommandEncoder];
        [enc3 setBuffer:initBuf offset:0u atIndex:0u];
        [enc3 endEncoding];
        [cb3 commit];
        [cb3 waitUntilCompleted];
        assert([cb3 status] == MTLCommandBufferStatusCompleted);
        assert(backend.writeBufCount == prevWrites + 1u);
        assert(hostStore[0] == (0xA5u ^ 0x5Au));
        assert(hostStore[1] == 0xA5u);

        /* 5. newBufferWithBytesNoCopy: on overflow buffer avoids redundant mmap and runs deallocator. */
        uint8_t *userMem = (uint8_t *)calloc(1u, 4096u);
        assert(userMem != NULL);
        userMem[0] = 0xC3u;
        KidoVirtioMTLBuffer *ncBuf =
            [dev newBufferWithBytesNoCopy:userMem
                                   length:4096u
                                  options:0u
                              deallocator:^(void *p, NSUInteger l) {
                                  assert(p == userMem && l == 4096u);
                                  deallocCalled = YES;
                                  free(p);
                              }];
        assert(ncBuf != nil && ncBuf->_isOverflowShared == YES);
        assert(ncBuf->_contents == NULL && ncBuf->_overflowAllocSize == 0u);
        assert([ncBuf contents] == userMem);
        KidoVirtioMTLCommandBuffer *cb4 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc4 = [cb4 computeCommandEncoder];
        [enc4 setBuffer:ncBuf offset:0u atIndex:0u];
        [enc4 endEncoding];
        [cb4 commit];
        [cb4 waitUntilCompleted];
        assert([cb4 status] == MTLCommandBufferStatusCompleted);
        assert(userMem[0] == (0xC3u ^ 0x5Au));

        /* 6. Overflow Shared MTLHeap sub-buffer syncs at exact heapOffset. */
        memset(hostStore, 0, 8192u);
        MockHeapDesc *hd = [[MockHeapDesc alloc] init];
        hd.size = 4096u;
        hd.storageMode = MTLStorageModeShared;
        hd.type = 1u; /* MTLHeapTypePlacement */
        KidoVirtioMTLHeap *ovHeap = [dev newHeapWithDescriptor:hd];
        assert(ovHeap != nil && ovHeap->_backingBuffer->_isOverflowShared == YES);
        KidoVirtioMTLBuffer *subBuf = [ovHeap newBufferWithLength:256u options:0u offset:512u];
        assert(subBuf != nil && subBuf->_isOverflowShared == YES);
        uint8_t *subPtr = (uint8_t *)[subBuf contents];
        assert(subPtr != NULL);
        subPtr[0] = 0x6Du;
        KidoVirtioMTLCommandBuffer *cb5 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc5 = [cb5 computeCommandEncoder];
        [enc5 setBuffer:subBuf offset:0u atIndex:0u];
        [enc5 endEncoding];
        [cb5 commit];
        [cb5 waitUntilCompleted];
        assert([cb5 status] == MTLCommandBufferStatusCompleted);
        assert(hostStore[512] == 0x6Du);

        /* 7. Upload RPC failure fails command buffer cleanly without submitting stale GPU data. */
        bigPtr[0] ^= 0xFFu; /* ensure chunk 0 is dirty so commit issues WRITE_BUFFER */
        backend.failNextWriteBuffer = YES;
        uint32_t commitsBefore = backend.commitCount;
        KidoVirtioMTLCommandBuffer *cbFail = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *encFail = [cbFail computeCommandEncoder];
        [encFail setBuffer:bigBuf offset:0u atIndex:0u];
        [encFail endEncoding];
        [cbFail commit];
        [cbFail waitUntilCompleted];
        assert([cbFail status] == MTLCommandBufferStatusError);
        assert(backend.commitCount == commitsBefore);

        KVM_RELEASE(subBuf);
        KVM_RELEASE(ovHeap);
        KVM_RELEASE(hd);
        KVM_RELEASE(ncBuf);
        KVM_RELEASE(initBuf);
        KVM_RELEASE(bigBuf);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    /* Every created overflow buffer was cleanly destroyed, and BAR4 unmap was never called. */
    assert(deallocCalled == YES);
    assert(backend.createBufCount == backend.destroyBufCount);
    assert(backend.mapBufCount == 0u);
    assert(backend.unmapBufCount == 0u);
    free(hostStore);
    KidoVirtioMTLSetTransportOps(NULL);
}

typedef struct DeltaGpuAction {
    BOOL doWrite;
    size_t writeOffset;
    size_t writeLen;
    uint8_t fillByte;
} DeltaGpuAction;

static void
OverflowDeltaGpuCommitHook(MockBackend *b, const struct kmtl_uc_call *call, void *hookCtx)
{
    (void)call;
    DeltaGpuAction *act = (DeltaGpuAction *)hookCtx;
    if (!act || !act->doWrite || !b->overflowStore)
        return;
    if (act->writeOffset <= b->overflowStoreLen &&
        act->writeLen <= b->overflowStoreLen - act->writeOffset) {
        memset(b->overflowStore + act->writeOffset, act->fillByte, act->writeLen);
        if (b->overflowGpuWriteGen < 2ULL)
            b->overflowGpuWriteGen = 2ULL;
        else
            b->overflowGpuWriteGen++;
    }
}

static void
TestBar4OverflowDeltaChunkSyncAndReadbackSkip(void)
{
    /* Verify hardware vs software dual-CRC32 chunk hash bit-exactness across edge lengths. */
    {
        static const size_t kLens[] = { 0u, 1u, 7u, 8u, 15u, 16u, 63u, 4097u, 65535u, 65536u };
        uint8_t *sample = (uint8_t *)malloc(65536u);
        assert(sample != NULL);
        for (size_t i = 0u; i < 65536u; i++)
            sample[i] = (uint8_t)((i * 29u + 5u) & 0xFFu);
        for (size_t k = 0u; k < sizeof(kLens) / sizeof(kLens[0]); k++) {
            assert(KvmChunkHash64(sample, kLens[k]) == KvmChunkHashSW64(sample, kLens[k]));
        }
        memset(sample, 0, 65536u);
        assert(KvmZeroChunkHash64(65536u) == KvmChunkHashSW64(sample, 65536u));
        assert(KvmZeroChunkHash64(32768u) == KvmChunkHashSW64(sample, 32768u));
        free(sample);
    }

    const size_t kBufLen = 8u * 1024u * 1024u; /* 8 MiB = 128 x 64 KiB chunks */
    const size_t kChunk = (size_t)KMTL_BUF_HASH_CHUNK_BYTES;
    uint8_t *hostStore = (uint8_t *)calloc(1u, kBufLen);
    assert(hostStore != NULL);

    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.forceOverflowSharedBuffers = YES;
    backend.overflowStore = hostStore;
    backend.overflowStoreLen = kBufLen;
    backend.overflowGpuWriteGen = 1ULL;

    DeltaGpuAction gpuAct;
    memset(&gpuAct, 0, sizeof(gpuAct));
    backend.onCommitEnter = OverflowDeltaGpuCommitHook;
    backend.onCommitCtx = &gpuAct;

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x952u];
        assert(dev != nil);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        KidoVirtioMTLBuffer *buf = [dev newBufferWithLength:kBufLen options:0u];
        assert(buf != nil && buf->_isOverflowShared == YES);
        uint8_t *ptr = (uint8_t *)[buf contents];
        assert(ptr != NULL);
        assert(backend.readBufCount == 0u && backend.writeBufCount == 0u);

        /* 1. Initial CPU edit: write only 16 bytes at offset 3 MiB (chunk 48);
         *    untouched anonymous chunks must upload 0 bytes -> exactly 1 chunk (64 KiB) uploaded!
         *    GPU performs read-only pass (gpuWriteGen unchanged) -> 0 READ_BUFFER bytes! */
        const size_t kEditOff = 3u * 1024u * 1024u + 128u;
        for (size_t i = 0u; i < 16u; i++)
            ptr[kEditOff + i] = (uint8_t)(0xA0u + i);
        gpuAct.doWrite = NO;

        KidoVirtioMTLCommandBuffer *cb1 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc1 = [cb1 computeCommandEncoder];
        [enc1 setBuffer:buf offset:0u atIndex:0u];
        [enc1 endEncoding];
        [cb1 commit];
        [cb1 waitUntilCompleted];
        assert([cb1 status] == MTLCommandBufferStatusCompleted);
        assert(backend.writeBufCount == 1u);
        assert(backend.writeBufBytes == (uint64_t)kChunk);
        assert(backend.diffBufCount == 1u);
        assert(backend.readBufCount == 0u);
        assert(backend.readBufBytes == 0ULL);
        for (size_t i = 0u; i < 16u; i++)
            assert(hostStore[kEditOff + i] == (uint8_t)(0xA0u + i));

        /* 2. Repeated CBs with 0 CPU edits and read-only GPU -> 0 WRITE_BUFFER and 0 READ_BUFFER bytes! */
        for (int iter = 0; iter < 3; iter++) {
            KidoVirtioMTLCommandBuffer *cbRo = [q commandBuffer];
            KidoVirtioMTLComputeCommandEncoder *encRo = [cbRo computeCommandEncoder];
            [encRo setBuffer:buf offset:0u atIndex:0u];
            [encRo endEncoding];
            [cbRo commit];
            [cbRo waitUntilCompleted];
            assert([cbRo status] == MTLCommandBufferStatusCompleted);
        }
        assert(backend.writeBufCount == 1u);
        assert(backend.writeBufBytes == (uint64_t)kChunk);
        assert(backend.readBufCount == 0u);
        assert(backend.readBufBytes == 0ULL);

        /* 3. GPU mutates ONLY 1 chunk at offset 5 MiB (chunk 80), 0 CPU edits:
         *    0 WRITE_BUFFER bytes, DIFF_BUFFER flags 1 chunk, downloads ONLY 64 KiB! */
        const size_t kGpuOff = 5u * 1024u * 1024u + 64u;
        gpuAct.doWrite = YES;
        gpuAct.writeOffset = kGpuOff;
        gpuAct.writeLen = 256u;
        gpuAct.fillByte = 0x7Cu;

        KidoVirtioMTLCommandBuffer *cb2 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc2 = [cb2 computeCommandEncoder];
        [enc2 setBuffer:buf offset:0u atIndex:0u];
        [enc2 endEncoding];
        [cb2 commit];
        [cb2 waitUntilCompleted];
        assert([cb2 status] == MTLCommandBufferStatusCompleted);
        assert(backend.writeBufCount == 1u);
        assert(backend.writeBufBytes == (uint64_t)kChunk);
        assert(backend.readBufCount == 1u);
        assert(backend.readBufBytes == (uint64_t)kChunk);
        for (size_t i = 0u; i < 256u; i++)
            assert(ptr[kGpuOff + i] == 0x7Cu);
        assert(ptr[kGpuOff - 1u] == 0u);
        assert(ptr[kGpuOff + 256u] == 0u);

        /* 4. Next CB with 0 CPU edits and 0 GPU writes must NOT re-upload the GPU-produced chunk 80! */
        gpuAct.doWrite = NO;
        KidoVirtioMTLCommandBuffer *cb3 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc3 = [cb3 computeCommandEncoder];
        [enc3 setBuffer:buf offset:0u atIndex:0u];
        [enc3 endEncoding];
        [cb3 commit];
        [cb3 waitUntilCompleted];
        assert([cb3 status] == MTLCommandBufferStatusCompleted);
        assert(backend.writeBufCount == 1u);
        assert(backend.writeBufBytes == (uint64_t)kChunk);
        assert(backend.readBufCount == 1u);
        assert(backend.readBufBytes == (uint64_t)kChunk);

        /* 5. Overlapping CPU write + GPU write on chunk 80 + adjacent chunk 81 coalesced into 1 RPC:
         *    CPU modifies chunks 80 and 81 (128 KiB coalesced upload), GPU overwrites chunk 80 with 0xE3. */
        ptr[kGpuOff + 10u] = 0x19u;
        ptr[kGpuOff + kChunk + 10u] = 0x2Au;
        gpuAct.doWrite = YES;
        gpuAct.writeOffset = kGpuOff;
        gpuAct.writeLen = 32u;
        gpuAct.fillByte = 0xE3u;

        uint32_t wBefore = backend.writeBufCount;
        uint64_t wbBefore = backend.writeBufBytes;
        uint32_t rBefore = backend.readBufCount;
        uint64_t rbBefore = backend.readBufBytes;
        KidoVirtioMTLCommandBuffer *cb4 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc4 = [cb4 computeCommandEncoder];
        [enc4 setBuffer:buf offset:0u atIndex:0u];
        [enc4 endEncoding];
        [cb4 commit];
        [cb4 waitUntilCompleted];
        assert([cb4 status] == MTLCommandBufferStatusCompleted);
        /* Chunks 80 & 81 coalesced into 1 contiguous 128 KiB WRITE_BUFFER RPC. */
        assert(backend.writeBufCount == wBefore + 1u);
        assert(backend.writeBufBytes == wbBefore + 2ULL * (uint64_t)kChunk);
        /* Only chunk 80 changed on GPU -> 1 contiguous 64 KiB READ_BUFFER RPC. */
        assert(backend.readBufCount == rBefore + 1u);
        assert(backend.readBufBytes == rbBefore + (uint64_t)kChunk);
        for (size_t i = 0u; i < 32u; i++)
            assert(ptr[kGpuOff + i] == 0xE3u);
        assert(ptr[kGpuOff + 32u] == 0x7Cu);
        assert(ptr[kGpuOff + kChunk + 10u] == 0x2Au);
        assert(hostStore[kGpuOff + kChunk + 10u] == 0x2Au);

        KVM_RELEASE(buf);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    assert(backend.createBufCount == backend.destroyBufCount);
    free(hostStore);
    KidoVirtioMTLSetTransportOps(NULL);
}

typedef struct ReadbackStatusProbe {
    KidoVirtioMTLCommandBuffer *cb;
    MTLCommandBufferStatus observedStatus;
    uint32_t callCount;
} ReadbackStatusProbe;

static void
ReadbackStatusCheckHook(MockBackend *b, const struct kmtl_uc_call *call, void *hookCtx)
{
    (void)b;
    (void)call;
    ReadbackStatusProbe *p = (ReadbackStatusProbe *)hookCtx;
    if (!p || !p->cb)
        return;
    p->observedStatus = [p->cb status];
    p->callCount++;
}

typedef struct ConcurrentWriteMutator {
    uint8_t *guestBytePtr;
    uint8_t valueToWrite;
    BOOL armed;
} ConcurrentWriteMutator;

static void
ConcurrentGuestWriteHook(MockBackend *b, const struct kmtl_uc_call *call, void *hookCtx)
{
    (void)b;
    (void)call;
    ConcurrentWriteMutator *m = (ConcurrentWriteMutator *)hookCtx;
    if (m && m->armed && m->guestBytePtr) {
        *m->guestBytePtr = m->valueToWrite;
        m->armed = NO;
    }
}

static void
TestBar4OverflowHeapSiblingCoherenceAndAliasing(void)
{
    const size_t kHeapLen = 256u * 1024u; /* 4 x 64 KiB chunks */
    uint8_t *hostStore = (uint8_t *)calloc(1u, kHeapLen);
    assert(hostStore != NULL);

    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.forceOverflowSharedBuffers = YES;
    backend.overflowStore = hostStore;
    backend.overflowStoreLen = kHeapLen;
    backend.overflowGpuWriteGen = 1ULL;

    DeltaGpuAction gpuAct;
    memset(&gpuAct, 0, sizeof(gpuAct));
    backend.onCommitEnter = OverflowDeltaGpuCommitHook;
    backend.onCommitCtx = &gpuAct;

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x953u];
        assert(dev != nil);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        MockHeapDesc *hd = [[MockHeapDesc alloc] init];
        hd.size = kHeapLen;
        hd.storageMode = MTLStorageModeShared;
        hd.type = 1u; /* MTLHeapTypePlacement */
        KidoVirtioMTLHeap *heap = [dev newHeapWithDescriptor:hd];
        assert(heap != nil && heap->_backingBuffer->_isOverflowShared == YES);

        /* 1. Two 256 B sibling sub-buffers sharing chunk 0:
         *    subA = [0, 256), subB = [512, 768).
         *    GPU writes 0xAA to subA while neither is exposed; then CPU exposes subB and writes 0xBB.
         *    Submitting CB2 with both subA and subB must NOT overwrite subA's 0xAA with zeros,
         *    and calling [subB contents] after another GPU write to subA must NOT clobber subB's CPU writes. */
        KidoVirtioMTLBuffer *subA = [heap newBufferWithLength:256u options:0u offset:0u];
        KidoVirtioMTLBuffer *subB = [heap newBufferWithLength:256u options:0u offset:512u];
        assert(subA != nil && subB != nil);

        gpuAct.doWrite = YES;
        gpuAct.writeOffset = 0u;
        gpuAct.writeLen = 256u;
        gpuAct.fillByte = 0xAAu;
        KidoVirtioMTLCommandBuffer *cb1 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc1 = [cb1 computeCommandEncoder];
        [enc1 setBuffer:subA offset:0u atIndex:0u];
        [enc1 endEncoding];
        [cb1 commit];
        [cb1 waitUntilCompleted];
        assert([cb1 status] == MTLCommandBufferStatusCompleted);
        assert(hostStore[0] == 0xAAu && hostStore[255] == 0xAAu);
        assert(backend.readBufCount == 0u);

        /* Expose subB only and write 0xBB on CPU. */
        uint8_t *ptrB = (uint8_t *)[subB contents];
        assert(ptrB != NULL);
        assert(backend.readBufCount == 0u);
        memset(ptrB, 0xBB, 256u);

        /* CB2 touches subA (unexposed GPU-written) and subB (exposed CPU-written). */
        gpuAct.doWrite = NO;
        KidoVirtioMTLCommandBuffer *cb2 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc2 = [cb2 computeCommandEncoder];
        [enc2 setBuffer:subA offset:0u atIndex:0u];
        [enc2 setBuffer:subB offset:0u atIndex:1u];
        [enc2 endEncoding];
        [cb2 commit];
        [cb2 waitUntilCompleted];
        assert([cb2 status] == MTLCommandBufferStatusCompleted);
        /* subA's GPU output on host must be preserved; subB's CPU writes must be uploaded. */
        assert(hostStore[0] == 0xAAu && hostStore[255] == 0xAAu);
        assert(hostStore[512] == 0xBBu && hostStore[767] == 0xBBu);

        /* Write new unuploaded CPU data 0xCC to subB, then run GPU write 0xDD to subA. */
        memset(ptrB, 0xCC, 256u);
        gpuAct.doWrite = YES;
        gpuAct.writeOffset = 0u;
        gpuAct.writeLen = 256u;
        gpuAct.fillByte = 0xDDu;
        KidoVirtioMTLCommandBuffer *cb3 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc3 = [cb3 computeCommandEncoder];
        [enc3 setBuffer:subA offset:0u atIndex:0u];
        [enc3 endEncoding];
        [cb3 commit];
        [cb3 waitUntilCompleted];
        assert([cb3 status] == MTLCommandBufferStatusCompleted);

        /* Re-calling [subB contents] must preserve unuploaded 0xCC (never download host 0xBB over it). */
        uint8_t *ptrB2 = (uint8_t *)[subB contents];
        assert(ptrB2 == ptrB);
        assert(ptrB2[0] == 0xCCu && ptrB2[255] == 0xCCu);

        /* Calling [subA contents] downloads subA's 0xDD without touching subB's 0xCC. */
        uint8_t *ptrA = (uint8_t *)[subA contents];
        assert(ptrA != NULL);
        assert(ptrA[0] == 0xDDu && ptrA[255] == 0xDDu);
        assert(ptrB2[0] == 0xCCu && ptrB2[255] == 0xCCu);

        /* 2. Disjoint 64 KiB chunk-aligned sub-buffers + useHeap:
         *    subC = [64 KiB, 128 KiB) GPU-written (unexposed),
         *    subD = [128 KiB, 192 KiB) CPU-written (exposed).
         *    useHeap: must upload subD without clobbering subC's host GPU output. */
        const size_t kChunk = (size_t)KMTL_BUF_HASH_CHUNK_BYTES;
        KidoVirtioMTLBuffer *subC = [heap newBufferWithLength:kChunk options:0u offset:kChunk];
        KidoVirtioMTLBuffer *subD = [heap newBufferWithLength:kChunk options:0u offset:(2u * kChunk)];
        assert(subC != nil && subD != nil);

        gpuAct.doWrite = YES;
        gpuAct.writeOffset = kChunk;
        gpuAct.writeLen = 128u;
        gpuAct.fillByte = 0x55u;
        KidoVirtioMTLCommandBuffer *cb4 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc4 = [cb4 computeCommandEncoder];
        [enc4 setBuffer:subC offset:0u atIndex:0u];
        [enc4 endEncoding];
        [cb4 commit];
        [cb4 waitUntilCompleted];
        assert([cb4 status] == MTLCommandBufferStatusCompleted);
        assert(hostStore[kChunk] == 0x55u);

        uint8_t *ptrD = (uint8_t *)[subD contents];
        assert(ptrD != NULL);
        memset(ptrD, 0x66, 128u);

        gpuAct.doWrite = NO;
        KidoVirtioMTLCommandBuffer *cb5 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc5 = [cb5 computeCommandEncoder];
        [enc5 useHeap:heap];
        [enc5 endEncoding];
        [cb5 commit];
        [cb5 waitUntilCompleted];
        assert([cb5 status] == MTLCommandBufferStatusCompleted);
        assert(hostStore[kChunk] == 0x55u && hostStore[kChunk + 127u] == 0x55u);
        assert(hostStore[2u * kChunk] == 0x66u && hostStore[2u * kChunk + 127u] == 0x66u);

        uint8_t *ptrC = (uint8_t *)[subC contents];
        assert(ptrC != NULL && ptrC[0] == 0x55u && ptrC[127] == 0x55u);

        /* 3. Placement-heap aliased (overlapping) sub-buffers:
         *    alias1 and alias2 overlap at [192 KiB, 192 KiB + 4096). */
        KidoVirtioMTLBuffer *alias1 = [heap newBufferWithLength:4096u options:0u offset:(3u * kChunk)];
        KidoVirtioMTLBuffer *alias2 = [heap newBufferWithLength:4096u options:0u offset:(3u * kChunk)];
        assert(alias1 != nil && alias2 != nil);
        uint8_t *pAlias1 = (uint8_t *)[alias1 contents];
        assert(pAlias1 != NULL);
        pAlias1[0] = 0x91u;
        pAlias1[4095] = 0x92u;

        gpuAct.doWrite = NO;
        KidoVirtioMTLCommandBuffer *cb6 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc6 = [cb6 computeCommandEncoder];
        [enc6 setBuffer:alias2 offset:0u atIndex:0u];
        [enc6 endEncoding];
        [cb6 commit];
        [cb6 waitUntilCompleted];
        assert([cb6 status] == MTLCommandBufferStatusCompleted);
        assert(hostStore[3u * kChunk] == 0x91u && hostStore[3u * kChunk + 4095u] == 0x92u);

        /* 4. Late async finalization after [contents] + new CPU write must NOT overwrite newer CPU data. */
        KidoVirtioMTLBuffer *asyncSub = [heap newBufferWithLength:256u options:0u offset:(3u * kChunk + 4096u)];
        assert(asyncSub != nil);
        gpuAct.doWrite = YES;
        gpuAct.writeOffset = 3u * kChunk + 4096u;
        gpuAct.writeLen = 256u;
        gpuAct.fillByte = 0x71u;

        KidoVirtioMTLCommandBuffer *cbAsync = KVM_RETAIN([q commandBuffer]);
        KidoVirtioMTLComputeCommandEncoder *encAsync = [cbAsync computeCommandEncoder];
        [encAsync setBuffer:asyncSub offset:0u atIndex:0u];
        [encAsync endEncoding];
        [cbAsync commit]; /* Unexposed -> async commit, not yet finalized. */
        assert([cbAsync status] == MTLCommandBufferStatusScheduled);

        /* Expose asyncSub and overwrite with newer CPU data before cbAsync finalizes. */
        uint8_t *pAsync = (uint8_t *)[asyncSub contents];
        assert(pAsync != NULL && pAsync[0] == 0x71u);
        memset(pAsync, 0x82, 256u);

        /* Now finalize cbAsync: must NOT overwrite 0x82 with old host 0x71. */
        [cbAsync waitUntilCompleted];
        assert([cbAsync status] == MTLCommandBufferStatusCompleted);
        assert(pAsync[0] == 0x82u && pAsync[255] == 0x82u);
        KVM_RELEASE(cbAsync);
        KVM_RELEASE(asyncSub);

        KVM_RELEASE(alias2);
        KVM_RELEASE(alias1);
        KVM_RELEASE(subD);
        KVM_RELEASE(subC);
        KVM_RELEASE(subB);
        KVM_RELEASE(subA);
        KVM_RELEASE(heap);
        KVM_RELEASE(hd);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    assert(backend.createBufCount == backend.destroyBufCount);
    free(hostStore);
    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestBar4OverflowIdempotentInvalidationAndLateHashInit(void)
{
    const size_t kChunk = (size_t)KMTL_BUF_HASH_CHUNK_BYTES;
    const size_t kBufLen = 2u * kChunk; /* 128 KiB */
    uint8_t *hostStore = (uint8_t *)calloc(1u, kBufLen);
    assert(hostStore != NULL);

    /* Verify dual-CRC32 known-answer test vectors documented in kmtl_proto.h. */
    {
        static const uint8_t kVec[] = "123456789";
        assert(KvmChunkHash64(NULL, 0u) == 0x0000000000000000ULL);
        assert(KvmChunkHash64(kVec, 9u) == 0xCBF43926E3069283ULL);
        assert(KvmChunkHashSW64(kVec, 9u) == 0xCBF43926E3069283ULL);
        assert(KvmZeroChunkHash64(kChunk) == 0xD7978EEB72C0C4A4ULL);
    }

    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.forceOverflowSharedBuffers = YES;
    backend.overflowStore = hostStore;
    backend.overflowStoreLen = kBufLen;
    backend.overflowGpuWriteGen = 1ULL;

    DeltaGpuAction gpuAct;
    memset(&gpuAct, 0, sizeof(gpuAct));
    backend.onCommitEnter = OverflowDeltaGpuCommitHook;
    backend.onCommitCtx = &gpuAct;

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x954u];
        assert(dev != nil);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        /* 1. Double partial didModifyRange: in the same 64 KiB chunk followed by clear-to-zero
         *    must NOT cancel invalidation back to a stale zero hash. */
        KidoVirtioMTLBuffer *buf = [dev newBufferWithLength:kBufLen options:0u];
        assert(buf != nil && buf->_isOverflowShared == YES);
        uint8_t *ptr = (uint8_t *)[buf contents];
        assert(ptr != NULL);

        memset(ptr, 0x3Au, 32u);
        [buf didModifyRange:NSMakeRange(0u, 32u)];
        assert(hostStore[0] == 0x3Au);

        memset(ptr + 64u, 0x4Bu, 32u);
        [buf didModifyRange:NSMakeRange(64u, 32u)];
        assert(hostStore[64] == 0x4Bu);

        /* Clear chunk 0 back to all zeros without calling didModifyRange:, then commit. */
        memset(ptr, 0, kChunk);
        uint32_t wBefore = backend.writeBufCount;
        KidoVirtioMTLCommandBuffer *cb1 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc1 = [cb1 computeCommandEncoder];
        [enc1 setBuffer:buf offset:0u atIndex:0u];
        [enc1 endEncoding];
        [cb1 commit];
        [cb1 waitUntilCompleted];
        assert([cb1 status] == MTLCommandBufferStatusCompleted);
        assert(backend.writeBufCount == wBefore + 1u);
        assert(hostStore[0] == 0u && hostStore[64] == 0u);

        /* 2. Late chunk-hash allocation after an unaligned transfer on a fresh heap:
         *    sub-buffer at [512, 768) writes non-zero bytes before _chunkHashes exists;
         *    then guest clears to zero and a chunk-aligned upload (useHeap:) must upload zeros. */
        memset(hostStore, 0, kBufLen);
        MockHeapDesc *hd = [[MockHeapDesc alloc] init];
        hd.size = kBufLen;
        hd.storageMode = MTLStorageModeShared;
        hd.type = 1u;
        KidoVirtioMTLHeap *heap = [dev newHeapWithDescriptor:hd];
        assert(heap != nil);
        KidoVirtioMTLBuffer *unalignedSub = [heap newBufferWithLength:256u options:0u offset:512u];
        assert(unalignedSub != nil);
        uint8_t *uPtr = (uint8_t *)[unalignedSub contents];
        assert(uPtr != NULL);
        memset(uPtr, 0x7Fu, 256u);

        KidoVirtioMTLCommandBuffer *cb2 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc2 = [cb2 computeCommandEncoder];
        [enc2 setBuffer:unalignedSub offset:0u atIndex:0u];
        [enc2 endEncoding];
        [cb2 commit];
        [cb2 waitUntilCompleted];
        assert([cb2 status] == MTLCommandBufferStatusCompleted);
        assert(hostStore[512] == 0x7Fu);
        assert(heap->_backingBuffer->_chunkHashesValid == NO);

        /* Expose full chunk 0, clear to zero, and trigger first chunk-hash allocation via useHeap:. */
        uint8_t *rootPtr = (uint8_t *)[heap->_backingBuffer contents];
        assert(rootPtr != NULL);
        memset(rootPtr, 0, kChunk);

        KidoVirtioMTLCommandBuffer *cb3 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc3 = [cb3 computeCommandEncoder];
        [enc3 useHeap:heap];
        [enc3 endEncoding];
        [cb3 commit];
        [cb3 waitUntilCompleted];
        assert([cb3 status] == MTLCommandBufferStatusCompleted);
        assert(hostStore[512] == 0u && hostStore[767] == 0u);

        KVM_RELEASE(unalignedSub);
        KVM_RELEASE(heap);
        KVM_RELEASE(hd);
        KVM_RELEASE(buf);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    assert(backend.createBufCount == backend.destroyBufCount);
    free(hostStore);
    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestBar4OverflowReadbackErrorsOrderingConcurrentWriteAndDealloc(void)
{
    const size_t kChunk = (size_t)KMTL_BUF_HASH_CHUNK_BYTES;
    const size_t kBufLen = 2u * kChunk; /* 128 KiB */
    uint8_t *hostStore = (uint8_t *)calloc(1u, kBufLen);
    assert(hostStore != NULL);

    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.forceOverflowSharedBuffers = YES;
    backend.overflowStore = hostStore;
    backend.overflowStoreLen = kBufLen;
    backend.overflowGpuWriteGen = 1ULL;

    DeltaGpuAction gpuAct;
    memset(&gpuAct, 0, sizeof(gpuAct));
    backend.onCommitEnter = OverflowDeltaGpuCommitHook;
    backend.onCommitCtx = &gpuAct;

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x955u];
        assert(dev != nil);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        KidoVirtioMTLBuffer *buf = [dev newBufferWithLength:kBufLen options:0u];
        assert(buf != nil);
        uint8_t *ptr = (uint8_t *)[buf contents];
        assert(ptr != NULL);

        /* 1. During READ_BUFFER inside finalization, command buffer status must NOT yet be Completed. */
        gpuAct.doWrite = YES;
        gpuAct.writeOffset = 0u;
        gpuAct.writeLen = 64u;
        gpuAct.fillByte = 0x21u;

        KidoVirtioMTLCommandBuffer *cb1 = [q commandBuffer];
        ReadbackStatusProbe probe = { cb1, MTLCommandBufferStatusNotEnqueued, 0u };
        backend.onReadBufferEnter = ReadbackStatusCheckHook;
        backend.onReadBufferCtx = &probe;

        KidoVirtioMTLComputeCommandEncoder *enc1 = [cb1 computeCommandEncoder];
        [enc1 setBuffer:buf offset:0u atIndex:0u];
        [enc1 endEncoding];
        [cb1 commit];
        [cb1 waitUntilCompleted];
        backend.onReadBufferEnter = NULL;
        backend.onReadBufferCtx = NULL;

        assert(probe.callCount == 1u);
        assert(probe.observedStatus != MTLCommandBufferStatusCompleted);
        assert([cb1 status] == MTLCommandBufferStatusCompleted);
        assert(ptr[0] == 0x21u);

        /* 2. READ_BUFFER failure during finalization propagates MTLCommandBufferStatusError + NSError. */
        gpuAct.doWrite = YES;
        gpuAct.writeOffset = 0u;
        gpuAct.writeLen = 64u;
        gpuAct.fillByte = 0x32u;
        backend.failNextReadBuffer = YES;

        __block MTLCommandBufferStatus handlerStatus = MTLCommandBufferStatusNotEnqueued;
        __block BOOL handlerSawError = NO;
        KidoVirtioMTLCommandBuffer *cb2 = [q commandBuffer];
        [cb2 addCompletedHandler:^(id c) {
            handlerStatus = [(KidoVirtioMTLCommandBuffer *)c status];
            handlerSawError = ([(KidoVirtioMTLCommandBuffer *)c error] != nil);
        }];
        KidoVirtioMTLComputeCommandEncoder *enc2 = [cb2 computeCommandEncoder];
        [enc2 setBuffer:buf offset:0u atIndex:0u];
        [enc2 endEncoding];
        [cb2 commit];
        [cb2 waitUntilCompleted];
        assert([cb2 status] == MTLCommandBufferStatusError);
        assert([cb2 error] != nil);
        assert(handlerStatus == MTLCommandBufferStatusError);
        assert(handlerSawError == YES);

        /* Retry [buf contents] recovers the GPU-dirty range once transport succeeds. */
        uint8_t *retryPtr = (uint8_t *)[buf contents];
        assert(retryPtr == ptr && retryPtr[0] == 0x32u);

        /* 3. DIFF_BUFFER I/O failure also fails command buffer with MTLCommandBufferStatusError. */
        gpuAct.doWrite = YES;
        gpuAct.writeOffset = 0u;
        gpuAct.writeLen = 64u;
        gpuAct.fillByte = 0x43u;
        backend.failNextDiffBuffer = YES;

        KidoVirtioMTLCommandBuffer *cb3 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc3 = [cb3 computeCommandEncoder];
        [enc3 setBuffer:buf offset:0u atIndex:0u];
        [enc3 endEncoding];
        [cb3 commit];
        [cb3 waitUntilCompleted];
        assert([cb3 status] == MTLCommandBufferStatusError);
        assert([cb3 error] != nil);
        assert(((uint8_t *)[buf contents])[0] == 0x43u);

        /* 4. Concurrent CPU write during didModifyRange: WRITE_BUFFER is NOT absorbed into
         *    _chunkHashes and IS uploaded on the next commit (bounce-buffer hashing invariant). */
        memset(ptr + kChunk, 0x54u, kChunk);
        ConcurrentWriteMutator wMut = { &ptr[kChunk + 1024u], 0xEEu, YES };
        backend.onWriteBufferEnter = ConcurrentGuestWriteHook;
        backend.onWriteBufferCtx = &wMut;
        [buf didModifyRange:NSMakeRange(kChunk, kChunk)];
        backend.onWriteBufferEnter = NULL;
        backend.onWriteBufferCtx = NULL;
        assert(wMut.armed == NO);
        /* Host received the pre-mutation bounce snapshot (0x54); live guest RAM now holds 0xEE. */
        assert(hostStore[kChunk + 1024u] == 0x54u);
        assert(ptr[kChunk + 1024u] == 0xEEu);

        /* Next commit must detect 0xEE against bounce-hashed chunk 1 and upload it to host. */
        gpuAct.doWrite = NO;
        uint32_t wBefore = backend.writeBufCount;
        KidoVirtioMTLCommandBuffer *cb5 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc5 = [cb5 computeCommandEncoder];
        [enc5 setBuffer:buf offset:0u atIndex:0u];
        [enc5 endEncoding];
        [cb5 commit];
        [cb5 waitUntilCompleted];
        assert([cb5 status] == MTLCommandBufferStatusCompleted);
        assert(backend.writeBufCount == wBefore + 1u);
        assert(hostStore[kChunk + 1024u] == 0xEEu);

        /* 4b. Concurrent CPU write during delta upload WRITE_BUFFER is also not lost on next commit. */
        ptr[kChunk + 2048u] = 0x77u;
        ConcurrentWriteMutator uMut = { &ptr[kChunk + 2048u], 0x88u, YES };
        backend.onWriteBufferEnter = ConcurrentGuestWriteHook;
        backend.onWriteBufferCtx = &uMut;
        KidoVirtioMTLCommandBuffer *cb5b = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc5b = [cb5b computeCommandEncoder];
        [enc5b setBuffer:buf offset:0u atIndex:0u];
        [enc5b endEncoding];
        [cb5b commit];
        [cb5b waitUntilCompleted];
        backend.onWriteBufferEnter = NULL;
        backend.onWriteBufferCtx = NULL;
        assert(hostStore[kChunk + 2048u] == 0x77u);
        assert(ptr[kChunk + 2048u] == 0x88u);

        uint32_t wBefore2 = backend.writeBufCount;
        KidoVirtioMTLCommandBuffer *cb5c = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc5c = [cb5c computeCommandEncoder];
        [enc5c setBuffer:buf offset:0u atIndex:0u];
        [enc5c endEncoding];
        [cb5c commit];
        [cb5c waitUntilCompleted];
        assert([cb5c status] == MTLCommandBufferStatusCompleted);
        assert(backend.writeBufCount == wBefore2 + 1u);
        assert(hostStore[kChunk + 2048u] == 0x88u);

        /* 5. Failed commit RPC does NOT bump _gpuWriteGen or dirty _gpuDirtyRanges. */
        uint64_t genBefore = buf->_gpuWriteGen;
        ptr[0] = 0x99u;
        backend.failNextCommit = YES;
        KidoVirtioMTLCommandBuffer *cbFail = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *encFail = [cbFail computeCommandEncoder];
        [encFail setBuffer:buf offset:0u atIndex:0u];
        [encFail endEncoding];
        [cbFail commit];
        [cbFail waitUntilCompleted];
        assert([cbFail status] == MTLCommandBufferStatusError);
        assert(buf->_gpuWriteGen == genBefore);
        uint32_t readsBefore = backend.readBufCount;
        assert(((uint8_t *)[buf contents])[0] == 0x99u);
        assert(backend.readBufCount == readsBefore);

        /* 6. dealloc destroys host handle (KMTL_OP_DESTROY_BUFFER) BEFORE freeing guest backing. */
        uint8_t *ncMem = (uint8_t *)calloc(1u, 4096u);
        assert(ncMem != NULL);
        MockBackend *backendPtr = &backend;
        __block uint32_t destroysAtDealloc = 0u;
        uint32_t destroysBefore = backend.destroyBufCount;
        @autoreleasepool {
            KidoVirtioMTLBuffer *ncBuf =
                [dev newBufferWithBytesNoCopy:ncMem
                                       length:4096u
                                      options:0u
                                  deallocator:^(void *p, NSUInteger l) {
                                      (void)l;
                                      destroysAtDealloc = backendPtr->destroyBufCount;
                                      free(p);
                                  }];
            assert(ncBuf != nil && ncBuf->_isOverflowShared == YES);
            KVM_RELEASE(ncBuf);
        }
        assert(destroysAtDealloc == destroysBefore + 1u);

        KVM_RELEASE(buf);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    assert(backend.createBufCount == backend.destroyBufCount);
    free(hostStore);
    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestGuestDmabufZeroCopySharedBuffersAndFallback(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.nextHandle = 900ULL;
    backend.enableGuestDmabufFeat = YES;

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:1u];
        assert(dev != nil);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        /* 1. Large Shared buffer (>= 1 MiB) routes directly to guest-dmabuf with 0 BAR4 map/sync RPCs. */
        const NSUInteger kBigLen = 2u << 20;
        KidoVirtioMTLBuffer *big = [dev newBufferWithLength:kBigLen options:0u];
        assert(big != nil && big->_isGuestDmabuf == YES && big->_isOverflowShared == NO);
        assert(big->_shmOffset == KMTL_SHM_OFFSET_NONE);
        assert(backend.createGuestBufCount == 1u);
        assert(backend.mapBufCount == 0u);
        uint8_t *bp = (uint8_t *)[big contents];
        assert(bp != NULL);
        bp[0] = 0x5Au;
        bp[kBigLen - 1u] = 0xA5u;

        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *enc = [cb computeCommandEncoder];
        [enc setBuffer:big offset:0u atIndex:0u];
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        assert([cb status] == MTLCommandBufferStatusCompleted);
        assert(backend.writeBufCount == 0u && backend.readBufCount == 0u && backend.diffBufCount == 0u);
        assert(((uint8_t *)[big contents])[0] == 0x5Au);
        assert(backend.readBufCount == 0u && backend.diffBufCount == 0u);

        /* 2. Writable Shared newBufferWithBytesNoCopy uses caller pointer directly with 0 copies/RPCs,
         *    and DESTROY_BUFFER completes strictly BEFORE caller deallocator runs. */
        uint8_t *ncMem = (uint8_t *)calloc(1u, 16384u);
        assert(ncMem != NULL);
        ncMem[0] = 0x33u;
        MockBackend *backendPtr = &backend;
        __block uint32_t destroysAtDealloc = 0u;
        uint32_t destroysBefore = backend.destroyBufCount;
        @autoreleasepool {
            KidoVirtioMTLBuffer *nc = [dev newBufferWithBytesNoCopy:ncMem
                                                             length:16384u
                                                            options:0u
                                                        deallocator:^(void *p, NSUInteger l) {
                                                            (void)l;
                                                            destroysAtDealloc = backendPtr->destroyBufCount;
                                                            free(p);
                                                        }];
            assert(nc != nil && nc->_isGuestDmabuf == YES && nc->_isNoCopy == YES);
            assert([nc contents] == ncMem);
            assert(backend.createGuestBufCount == 2u);
            assert(backend.lastGuestBufAddr == (uint64_t)(uintptr_t)ncMem);

            KidoVirtioMTLCommandBuffer *cb2 = [q commandBuffer];
            KidoVirtioMTLComputeCommandEncoder *enc2 = [cb2 computeCommandEncoder];
            [enc2 setBuffer:nc offset:0u atIndex:0u];
            [enc2 endEncoding];
            [cb2 commit];
            [cb2 waitUntilCompleted];
            assert(backend.writeBufCount == 0u && backend.readBufCount == 0u && backend.diffBufCount == 0u);
            KVM_RELEASE(nc);
        }
        assert(destroysAtDealloc == destroysBefore + 1u);

        /* 3. Graceful fallback to BAR4/overflow when host rejects guest-dmabuf (e.g. udmabuf limit). */
        backend.failNextCreateGuestBuffer = YES;
        KidoVirtioMTLBuffer *fb = [dev newBufferWithLength:kBigLen options:0u];
        assert(fb != nil && fb->_isGuestDmabuf == NO);

        /* 4. Small Shared buffer (< 1 MiB) continues using BAR4 SHM when available. */
        uint32_t guestCntBefore = backend.createGuestBufCount;
        KidoVirtioMTLBuffer *small = [dev newBufferWithLength:4096u options:0u];
        assert(small != nil && small->_isGuestDmabuf == NO);
        assert(backend.createGuestBufCount == guestCntBefore);

        KVM_RELEASE(small);
        KVM_RELEASE(fb);
        KVM_RELEASE(big);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    assert(backend.createBufCount == backend.destroyBufCount);
    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestPlacementHeapLazyStatsOverlapsAliasableAndBurst(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.nextHandle = 950ULL;

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:1u];
        assert(dev != nil);

        /* 1. Overlapping, nested, and duplicate placement intervals with lazy stats refresh. */
        MockHeapDesc *hd = [[MockHeapDesc alloc] init];
        hd.size = 4096u;
        hd.storageMode = MTLStorageModeShared;
        hd.type = 1u; /* MTLHeapTypePlacement */

        KidoVirtioMTLHeap *heap = [dev newHeapWithDescriptor:hd];
        assert(heap != nil);
        assert(heap->_placementStatsDirty == NO);
        assert([heap usedSize] == 0u);
        assert([heap maxAvailableSizeWithAlignment:256u] == 4096u);
        assert([heap maxAvailableSizeWithAlignment:0u] == 4096u);

        KidoVirtioMTLBuffer *b1 = [heap newBufferWithLength:512u options:0u offset:0u];
        assert(b1 != nil);
        assert(heap->_placementStatsDirty == YES);

        KidoVirtioMTLBuffer *b2 = [heap newBufferWithLength:768u options:0u offset:256u];
        KidoVirtioMTLBuffer *b3 = [heap newBufferWithLength:768u options:0u offset:256u];
        KidoVirtioMTLBuffer *b4 = [heap newBufferWithLength:256u options:0u offset:256u];
        KidoVirtioMTLBuffer *b5 = [heap newBufferWithLength:512u options:0u offset:2048u];
        assert(b2 != nil && b3 != nil && b4 != nil && b5 != nil);
        assert(heap->_placementStatsDirty == YES);

        /* Union: [0, 1024) U [2048, 2560) = 1536 bytes. */
        assert([heap usedSize] == 1536u);
        assert(heap->_placementStatsDirty == NO);
        assert([heap maxAvailableSizeWithAlignment:256u] == 1536u);
        assert([heap maxAvailableSizeWithAlignment:512u] == 1536u);
        assert([heap maxAvailableSizeWithAlignment:1024u] == 1024u);
        assert([heap maxAvailableSizeWithAlignment:2048u] == 0u);
        assert(heap->_placementStatsDirty == NO);

        /* Removing one copy of duplicate [256, 1024) preserves union until second copy is released. */
        [b2 makeAliasable];
        assert(heap->_placementStatsDirty == YES);
        assert([heap usedSize] == 1536u);
        assert(heap->_placementStatsDirty == NO);
        KVM_RELEASE(b2);
        b2 = nil;
        assert(heap->_placementStatsDirty == NO);
        assert([heap usedSize] == 1536u);

        /* Querying maxAvailableSizeWithAlignment first also refreshes _usedSize and clears dirty. */
        [b3 makeAliasable];
        assert(heap->_placementStatsDirty == YES);
        /* Union is now [0, 512) U [256, 512) U [2048, 2560) = 1024; gaps [512, 2048) & [2560, 4096). */
        assert([heap maxAvailableSizeWithAlignment:256u] == 1536u);
        assert(heap->_placementStatsDirty == NO);
        assert([heap usedSize] == 1024u);
        KVM_RELEASE(b3);
        b3 = nil;

        /* Release b1 via dealloc: nested b4 [256, 512) remains active alongside b5 [2048, 2560). */
        KVM_RELEASE(b1);
        b1 = nil;
        assert(heap->_placementStatsDirty == YES);
        assert([heap usedSize] == 768u);
        assert([heap maxAvailableSizeWithAlignment:256u] == 1536u);
        assert([heap maxAvailableSizeWithAlignment:512u] == 1536u);

        [b4 makeAliasable];
        assert(heap->_placementStatsDirty == YES);
        assert([heap usedSize] == 512u);
        assert([heap maxAvailableSizeWithAlignment:256u] == 2048u);
        assert([heap maxAvailableSizeWithAlignment:2048u] == 2048u);
        KVM_RELEASE(b4);
        b4 = nil;

        KVM_RELEASE(b5);
        b5 = nil;
        assert(heap->_placementStatsDirty == YES);
        assert([heap usedSize] == 0u);
        assert(heap->_placementStatsDirty == NO);
        assert([heap maxAvailableSizeWithAlignment:256u] == 4096u);

        KVM_RELEASE(heap);
        KVM_RELEASE(hd);

        /* 2. Burst of overlapping placement allocs, makeAliasable, and frees verified against a bitmap. */
        const NSUInteger kSlot = 256u;
        const NSUInteger kNumSlots = 1024u; /* 256 KiB placement heap */
        const NSUInteger kBurstHeapSize = kNumSlots * kSlot;
        const NSUInteger kBurstCount = 512u;

        MockHeapDesc *bhd = [[MockHeapDesc alloc] init];
        bhd.size = kBurstHeapSize;
        bhd.storageMode = MTLStorageModePrivate;
        bhd.type = 1u;

        KidoVirtioMTLHeap *bHeap = [dev newHeapWithDescriptor:bhd];
        assert(bHeap != nil);

        NSMutableArray *bufs = [[NSMutableArray alloc] initWithCapacity:kBurstCount];
        NSUInteger *offsets = (NSUInteger *)calloc(kBurstCount, sizeof(NSUInteger));
        NSUInteger *sizes = (NSUInteger *)calloc(kBurstCount, sizeof(NSUInteger));
        uint8_t *active = (uint8_t *)calloc(kBurstCount, sizeof(uint8_t));
        uint16_t *slotRef = (uint16_t *)calloc(kNumSlots, sizeof(uint16_t));
        assert(offsets && sizes && active && slotRef);

        uint32_t rng = 0x12345678u;
        for (NSUInteger i = 0u; i < kBurstCount; i++) {
            rng = rng * 1664525u + 1013904223u;
            NSUInteger spanSlots = 1u + ((rng >> 16) % 6u); /* 256 B .. 1536 B */
            rng = rng * 1664525u + 1013904223u;
            NSUInteger startSlot = (rng >> 12) % (kNumSlots - spanSlots + 1u);
            NSUInteger off = startSlot * kSlot;
            NSUInteger len = spanSlots * kSlot;
            KidoVirtioMTLBuffer *b = [bHeap newBufferWithLength:len options:0u offset:off];
            assert(b != nil);
            [bufs addObject:b];
            KVM_RELEASE(b);
            offsets[i] = startSlot;
            sizes[i] = spanSlots;
            active[i] = 1u;
            for (NSUInteger s = startSlot; s < startSlot + spanSlots; s++)
                slotRef[s]++;
        }
        assert(bHeap->_placementStatsDirty == YES);

        /* Free ~1/3 via makeAliasable and ~1/3 via release in interleaved non-LIFO order before querying. */
        for (NSUInteger i = 0u; i < kBurstCount; i += 3u) {
            KidoVirtioMTLBuffer *b = [bufs objectAtIndex:i];
            [b makeAliasable];
            active[i] = 0u;
            for (NSUInteger s = offsets[i]; s < offsets[i] + sizes[i]; s++)
                slotRef[s]--;
        }
        for (NSUInteger i = 1u; i < kBurstCount; i += 3u) {
            [bufs replaceObjectAtIndex:i withObject:[NSNull null]];
            active[i] = 0u;
            for (NSUInteger s = offsets[i]; s < offsets[i] + sizes[i]; s++)
                slotRef[s]--;
        }
        assert(bHeap->_placementStatsDirty == YES);

        /* Compute exact ground-truth usedSize and maxAvailableSizeWithAlignment(256 and 1024). */
        NSUInteger expUsed = 0u;
        NSUInteger expMax256 = 0u;
        NSUInteger expMax1024 = 0u;
        NSUInteger runStart = 0u;
        BOOL inGap = NO;
        for (NSUInteger s = 0u; s <= kNumSlots; s++) {
            BOOL occ = (s < kNumSlots) ? (slotRef[s] > 0u) : YES;
            if (s < kNumSlots && occ)
                expUsed += kSlot;
            if (!occ && !inGap) {
                runStart = s * kSlot;
                inGap = YES;
            } else if (occ && inGap) {
                NSUInteger runEnd = s * kSlot;
                NSUInteger g256 = runEnd - runStart;
                if (g256 > expMax256)
                    expMax256 = g256;
                NSUInteger a1024 = (runStart + 1023u) & ~(NSUInteger)1023u;
                if (a1024 < runEnd && (runEnd - a1024) > expMax1024)
                    expMax1024 = runEnd - a1024;
                inGap = NO;
            }
        }

        assert([bHeap usedSize] == expUsed);
        assert(bHeap->_placementStatsDirty == NO);
        assert([bHeap maxAvailableSizeWithAlignment:256u] == expMax256);
        assert([bHeap maxAvailableSizeWithAlignment:1024u] == expMax1024);

        /* Release all remaining burst allocations and confirm empty stats. */
        [bufs removeAllObjects];
        assert(bHeap->_placementStatsDirty == YES);
        assert([bHeap usedSize] == 0u);
        assert(bHeap->_placementStatsDirty == NO);
        assert([bHeap maxAvailableSizeWithAlignment:256u] == kBurstHeapSize);
        assert([bHeap maxAvailableSizeWithAlignment:1024u] == kBurstHeapSize);

        free(slotRef);
        free(active);
        free(sizes);
        free(offsets);
        KVM_RELEASE(bufs);
        KVM_RELEASE(bHeap);
        KVM_RELEASE(bhd);
        KVM_RELEASE(dev);
    }

    assert(backend.createBufCount == backend.destroyBufCount);
    KidoVirtioMTLSetTransportOps(NULL);
}

static inline void *
KvmTestTransferRetainedToVoid(id obj)
{
    if (!obj)
        return NULL;
#if __has_feature(objc_arc)
    return (__bridge_retained void *)obj;
#else
    return (void *)[obj retain];
#endif
}

static inline void
KvmTestReleaseVoid(void *ptr)
{
    if (!ptr)
        return;
#if __has_feature(objc_arc)
    id obj = (__bridge_transfer id)ptr;
    (void)obj;
#else
    [(id)ptr release];
#endif
}

enum {
    KVM_CONC_TEX_SLOTS = 32u,
};

typedef struct HeapLiveTexStressCtx {
    KVM_UNSAFE KidoVirtioMTLHeap *heap;
    void *volatile *slots;
    volatile int *done;
    uint32_t seed;
} HeapLiveTexStressCtx;

static void *
HeapLiveTexReleaserThread(void *arg)
{
    HeapLiveTexStressCtx *ctx = (HeapLiveTexStressCtx *)arg;
    uint32_t idx = ctx->seed;
    @autoreleasepool {
        while (!__atomic_load_n(ctx->done, __ATOMIC_ACQUIRE)) {
            void *p = __atomic_exchange_n(&ctx->slots[idx % KVM_CONC_TEX_SLOTS],
                                          NULL, __ATOMIC_ACQ_REL);
            if (p)
                KvmTestReleaseVoid(p);
            idx++;
        }
        for (uint32_t i = 0u; i < KVM_CONC_TEX_SLOTS; i++) {
            void *p = __atomic_exchange_n(&ctx->slots[i], NULL, __ATOMIC_ACQ_REL);
            if (p)
                KvmTestReleaseVoid(p);
        }
    }
    return NULL;
}

static void *
HeapLiveTexEnumeratorThread(void *arg)
{
    HeapLiveTexStressCtx *ctx = (HeapLiveTexStressCtx *)arg;
    while (!__atomic_load_n(ctx->done, __ATOMIC_ACQUIRE)) {
        @autoreleasepool {
            NSArray *snap = [ctx->heap kidoCopyLiveTextures];
            assert(snap != nil);
            for (id item in snap) {
                assert([item isKindOfClass:[KidoVirtioMTLTexture class]]);
                assert([(KidoVirtioMTLTexture *)item kidoHandle] != 0ULL);
            }
            KVM_RELEASE(snap);
        }
    }
    return NULL;
}

static void *
HeapRangeLockContenderThread(void *arg)
{
    HeapLiveTexStressCtx *ctx = (HeapLiveTexStressCtx *)arg;
    while (!__atomic_load_n(ctx->done, __ATOMIC_ACQUIRE)) {
        (void)[ctx->heap usedSize];
        (void)[ctx->heap maxAvailableSizeWithAlignment:64u];
    }
    return NULL;
}

static void
TestHeapConcurrentLiveTextureDeallocAndEnumeration(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x931u];
        assert(dev != nil);

        MockHeapDesc *hd = [[MockHeapDesc alloc] init];
        hd.size = 4u * 1024u * 1024u;
        hd.storageMode = MTLStorageModePrivate;
        hd.type = 0u; /* MTLHeapTypeAutomatic */
        KidoVirtioMTLHeap *heap = [dev newHeapWithDescriptor:hd];
        assert(heap != nil);

        MockTexDesc *td = MakeTexDesc2D(70u, 4u, 4u, 1u);
        td.storageMode = MTLStorageModePrivate;

        void *volatile slots[KVM_CONC_TEX_SLOTS];
        memset((void *)slots, 0, sizeof(slots));
        volatile int done = 0;

        HeapLiveTexStressCtx relCtx = { heap, slots, &done, 1u };
        HeapLiveTexStressCtx enumCtxA = { heap, slots, &done, 2u };
        HeapLiveTexStressCtx enumCtxB = { heap, slots, &done, 3u };
        HeapLiveTexStressCtx lockCtx = { heap, slots, &done, 4u };

        pthread_t thRel, thEnumA, thEnumB, thLock;
        assert(pthread_create(&thRel, NULL, HeapLiveTexReleaserThread, &relCtx) == 0);
        assert(pthread_create(&thEnumA, NULL, HeapLiveTexEnumeratorThread, &enumCtxA) == 0);
        assert(pthread_create(&thEnumB, NULL, HeapLiveTexEnumeratorThread, &enumCtxB) == 0);
        assert(pthread_create(&thLock, NULL, HeapRangeLockContenderThread, &lockCtx) == 0);

        /* Exercise >64 slab capacity and rapid concurrent dealloc while enumerating and locking. */
        for (uint32_t i = 0u; i < 400u; i++) {
            @autoreleasepool {
                KidoVirtioMTLTexture *tex = [heap newTextureWithDescriptor:td];
                assert(tex != nil);
                void *old = __atomic_exchange_n(&slots[i % KVM_CONC_TEX_SLOTS],
                                                KvmTestTransferRetainedToVoid(tex),
                                                __ATOMIC_ACQ_REL);
                KVM_RELEASE(tex);
                if (old)
                    KvmTestReleaseVoid(old);
            }
        }

        __atomic_store_n(&done, 1, __ATOMIC_RELEASE);
        pthread_join(thRel, NULL);
        pthread_join(thEnumA, NULL);
        pthread_join(thEnumB, NULL);
        pthread_join(thLock, NULL);

        for (uint32_t i = 0u; i < KVM_CONC_TEX_SLOTS; i++) {
            void *p = __atomic_exchange_n(&slots[i], NULL, __ATOMIC_ACQ_REL);
            if (p)
                KvmTestReleaseVoid(p);
        }

        NSArray *afterSnap = [heap kidoCopyLiveTextures];
        assert([afterSnap count] == 0u);
        KVM_RELEASE(afterSnap);
        assert([heap usedSize] == 0u);
        assert([heap maxAvailableSizeWithAlignment:64u] == [heap size]);
        assert(backend.createTexCount == __atomic_load_n(&backend.destroyTexCount, __ATOMIC_SEQ_CST));

        /* Verify reclaimed slab slots are cleanly reused for subsequent allocations. */
        @autoreleasepool {
            KidoVirtioMTLTexture *reuseTex = [heap newTextureWithDescriptor:td];
            assert(reuseTex != nil);
            NSArray *reuseSnap = [heap kidoCopyLiveTextures];
            assert([reuseSnap count] == 1u && [reuseSnap objectAtIndex:0u] == reuseTex);
            KVM_RELEASE(reuseSnap);
            reuseSnap = nil;
            KVM_RELEASE(reuseTex);
            reuseTex = nil;
        }

        NSArray *finalSnap = [heap kidoCopyLiveTextures];
        assert([finalSnap count] == 0u);
        KVM_RELEASE(finalSnap);

        KVM_RELEASE(td);
        KVM_RELEASE(heap);
        KVM_RELEASE(hd);
        KVM_RELEASE(dev);
    }

    assert(backend.createBufCount == backend.destroyBufCount);
    assert(backend.createTexCount == __atomic_load_n(&backend.destroyTexCount, __ATOMIC_SEQ_CST));
    KidoVirtioMTLSetTransportOps(NULL);
}

static uint32_t
CountB2TBlitsForHandle(const MockBackend *b, uint64_t texHandle)
{
    uint32_t count = 0u;
    size_t pos = 0u;
    while (pos + sizeof(struct kmtl_cmd_hdr) <= (size_t)b->lastStreamLen) {
        struct kmtl_cmd_hdr hdr;
        memcpy(&hdr, b->lastStreamBytes + pos, sizeof(hdr));
        assert(hdr.size >= sizeof(hdr) && pos + hdr.size <= (size_t)b->lastStreamLen);
        if (hdr.op == KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) {
            struct kmtl_cmd_blit_buf_tex c;
            memcpy(&c, b->lastStreamBytes + pos, sizeof(c));
            if (c.tex_handle == texHandle)
                count++;
        }
        pos += hdr.size;
    }
    return count;
}

static void
TestPlacementHeapLinearTextureDirtyTrackingOnUseHeap(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.enableGPUAddressFeat = YES;
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x932u];
        assert(dev != nil);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        MockHeapDesc *hd = [[MockHeapDesc alloc] init];
        hd.size = 16384u;
        hd.storageMode = MTLStorageModeShared;
        hd.type = 1u; /* MTLHeapTypePlacement */
        KidoVirtioMTLHeap *heap = [dev newHeapWithDescriptor:hd];
        assert(heap != nil);

        MockTexDesc *td = MakeTexDesc2D(70u, 4u, 4u, 1u);
        td.storageMode = MTLStorageModeShared;

        /* texA and texAOverlap share offset 0; texB lives at disjoint offset 4096. */
        KidoVirtioMTLTexture *texA = [heap newTextureWithDescriptor:td offset:0u];
        KidoVirtioMTLTexture *texAOverlap = [heap newTextureWithDescriptor:td offset:0u];
        KidoVirtioMTLTexture *texB = [heap newTextureWithDescriptor:td offset:4096u];
        KidoVirtioMTLBuffer *subBufA = [heap newBufferWithLength:1024u options:0u offset:0u];
        assert(texA != nil && texAOverlap != nil && texB != nil && subBufA != nil);
        assert([texA kidoLinearAliasRoot] == texA);
        assert([texAOverlap kidoLinearAliasRoot] == texAOverlap);
        assert([texB kidoLinearAliasRoot] == texB);

        MockTexDesc *rtTd = MakeTexDesc2D(80u, 4u, 4u, 4u);
        KidoVirtioMTLTexture *rtTex = [dev newTextureWithDescriptor:rtTd];
        assert(rtTex != nil);
        MockRenderPassDesc *rpd = [[MockRenderPassDesc alloc] init];
        ((MockRPColorAttach *)rpd.colorAttachments[0]).texture = rtTex;
        ((MockRPColorAttach *)rpd.colorAttachments[0]).loadAction = 2u;
        ((MockRPColorAttach *)rpd.colorAttachments[0]).storeAction = 1u;

        /* 1. Initial useHeap: syncs every newly created placement-heap linear texture once. */
        uint64_t seq = 1ULL;
        KidoVirtioMTLCommandBuffer *cb1 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *ce1 = [cb1 computeCommandEncoder];
        [ce1 useHeap:heap];
        [ce1 endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, seq++, __ATOMIC_RELEASE);
        [cb1 commit];
        [cb1 waitUntilCompleted];
        assert(CountB2TBlitsForHandle(&backend, [texA kidoHandle]) == 1u);
        assert(CountB2TBlitsForHandle(&backend, [texAOverlap kidoHandle]) == 1u);
        assert(CountB2TBlitsForHandle(&backend, [texB kidoHandle]) == 1u);

        /* 2. Subsequent compute and render useHeap: without writes skip redundant B->T copies. */
        KidoVirtioMTLCommandBuffer *cb2 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *ce2 = [cb2 computeCommandEncoder];
        [ce2 useHeap:heap];
        MTLSize grid = { 1u, 1u, 1u }, tg = { 1u, 1u, 1u };
        [ce2 dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        [ce2 dispatchThreadgroups:grid threadsPerThreadgroup:tg];
        [ce2 endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, seq++, __ATOMIC_RELEASE);
        [cb2 commit];
        [cb2 waitUntilCompleted];
        assert(CountB2TBlitsForHandle(&backend, [texA kidoHandle]) == 0u);
        assert(CountB2TBlitsForHandle(&backend, [texAOverlap kidoHandle]) == 0u);
        assert(CountB2TBlitsForHandle(&backend, [texB kidoHandle]) == 0u);

        KidoVirtioMTLCommandBuffer *cb3 = [q commandBuffer];
        KidoVirtioMTLRenderCommandEncoder *re3 = [cb3 renderCommandEncoderWithDescriptor:rpd];
        [re3 useHeap:heap];
        [re3 endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, seq++, __ATOMIC_RELEASE);
        [cb3 commit];
        [cb3 waitUntilCompleted];
        assert(CountB2TBlitsForHandle(&backend, [texA kidoHandle]) == 0u);
        assert(CountB2TBlitsForHandle(&backend, [texAOverlap kidoHandle]) == 0u);
        assert(CountB2TBlitsForHandle(&backend, [texB kidoHandle]) == 0u);

        /* 3. replaceRegion: on texA re-marks texA and overlapping texAOverlap dirty,
         *    leaving disjoint texB clean. */
        uint8_t px[64];
        memset(px, 0xA5, sizeof(px));
        MTLRegion fullReg = { { 0u, 0u, 0u }, { 4u, 4u, 1u } };
        [texA replaceRegion:fullReg mipmapLevel:0u withBytes:px bytesPerRow:16u];

        KidoVirtioMTLCommandBuffer *cb4 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *ce4 = [cb4 computeCommandEncoder];
        [ce4 useHeap:heap];
        [ce4 endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, seq++, __ATOMIC_RELEASE);
        [cb4 commit];
        [cb4 waitUntilCompleted];
        assert(CountB2TBlitsForHandle(&backend, [texA kidoHandle]) == 1u);
        assert(CountB2TBlitsForHandle(&backend, [texAOverlap kidoHandle]) == 1u);
        assert(CountB2TBlitsForHandle(&backend, [texB kidoHandle]) == 0u);

        KidoVirtioMTLCommandBuffer *cb5 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *ce5 = [cb5 computeCommandEncoder];
        [ce5 useHeap:heap];
        [ce5 endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, seq++, __ATOMIC_RELEASE);
        [cb5 commit];
        [cb5 waitUntilCompleted];
        assert(CountB2TBlitsForHandle(&backend, [texA kidoHandle]) == 0u);
        assert(CountB2TBlitsForHandle(&backend, [texAOverlap kidoHandle]) == 0u);
        assert(CountB2TBlitsForHandle(&backend, [texB kidoHandle]) == 0u);

        /* 4. CPU map write via overlapping sub-buffer contents re-marks texA & texAOverlap
         *    dirty for render useHeap:, while disjoint texB remains clean. */
        uint8_t *bufPtr = (uint8_t *)[subBufA contents];
        assert(bufPtr != NULL);
        bufPtr[0] = 0x5Au;

        KidoVirtioMTLCommandBuffer *cb6 = [q commandBuffer];
        KidoVirtioMTLRenderCommandEncoder *re6 = [cb6 renderCommandEncoderWithDescriptor:rpd];
        [re6 useHeap:heap];
        [re6 endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, seq++, __ATOMIC_RELEASE);
        [cb6 commit];
        [cb6 waitUntilCompleted];
        assert(CountB2TBlitsForHandle(&backend, [texA kidoHandle]) == 1u);
        assert(CountB2TBlitsForHandle(&backend, [texAOverlap kidoHandle]) == 1u);
        assert(CountB2TBlitsForHandle(&backend, [texB kidoHandle]) == 0u);

        KidoVirtioMTLCommandBuffer *cb7 = [q commandBuffer];
        KidoVirtioMTLRenderCommandEncoder *re7 = [cb7 renderCommandEncoderWithDescriptor:rpd];
        [re7 useHeap:heap];
        [re7 endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, seq++, __ATOMIC_RELEASE);
        [cb7 commit];
        [cb7 waitUntilCompleted];
        assert(CountB2TBlitsForHandle(&backend, [texA kidoHandle]) == 0u);
        assert(CountB2TBlitsForHandle(&backend, [texAOverlap kidoHandle]) == 0u);
        assert(CountB2TBlitsForHandle(&backend, [texB kidoHandle]) == 0u);

        [q finish];
        KVM_RELEASE(rpd);
        KVM_RELEASE(rtTex);
        KVM_RELEASE(rtTd);
        KVM_RELEASE(subBufA);
        KVM_RELEASE(texB);
        KVM_RELEASE(texAOverlap);
        KVM_RELEASE(texA);
        KVM_RELEASE(td);
        KVM_RELEASE(heap);
        KVM_RELEASE(hd);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    assert(backend.createBufCount == backend.destroyBufCount);
    assert(backend.createTexCount == __atomic_load_n(&backend.destroyTexCount, __ATOMIC_SEQ_CST));
    KidoVirtioMTLSetTransportOps(NULL);
}

typedef struct ResidencyAuditStats {
    uint32_t totalUseResCmds;
    uint32_t maxDistinctPerEnc;
    uint32_t lastEncDistinct;
    uint32_t b2tCount;
    BOOL sawUseHeapCmd;
    BOOL sawHeapKind;
    uint64_t expectedBackingHandle;
    BOOL sawBackingFirst;
    uint32_t backingMergedUsage;
    uint32_t requiredStageMask;
    BOOL allStagesMatched;
} ResidencyAuditStats;

static void
ResidencyAuditCommitHook(MockBackend *b, const struct kmtl_uc_call *call, void *hookCtx)
{
    (void)b;
    ResidencyAuditStats *st = (ResidencyAuditStats *)hookCtx;
    const uint8_t *buf = (const uint8_t *)(uintptr_t)call->in_ptr;
    size_t len = (size_t)call->in_len;
    size_t pos = 0u;

    uint64_t encKeys[KMTL_MAX_USE_RESOURCES_PER_ENC + 16u];
    uint32_t encDistinct = 0u;
    BOOL firstUseInEnc = YES;

    st->totalUseResCmds = 0u;
    st->maxDistinctPerEnc = 0u;
    st->lastEncDistinct = 0u;
    st->b2tCount = 0u;
    st->sawUseHeapCmd = NO;
    st->sawHeapKind = NO;
    st->sawBackingFirst = NO;
    st->backingMergedUsage = 0u;
    st->allStagesMatched = YES;

    while (pos + sizeof(struct kmtl_cmd_hdr) <= len) {
        struct kmtl_cmd_hdr hdr;
        memcpy(&hdr, buf + pos, sizeof(hdr));
        assert(hdr.size >= sizeof(hdr) && pos + hdr.size <= len);

        if (hdr.op == KMTL_CMD_BEGIN_COMPUTE ||
            hdr.op == KMTL_CMD_BEGIN_RENDER_PASS ||
            hdr.op == KMTL_CMD_BEGIN_BLIT) {
            encDistinct = 0u;
            firstUseInEnc = YES;
        } else if (hdr.op == KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE) {
            st->b2tCount++;
        } else if (hdr.op == KMTL_CMD_USE_HEAP) {
            st->sawUseHeapCmd = YES;
        } else if (hdr.op == KMTL_CMD_USE_RESOURCE) {
            assert(hdr.size == sizeof(struct kmtl_cmd_use_resource));
            assert(hdr.flags == 0u);
            struct kmtl_cmd_use_resource c;
            memcpy(&c, buf + pos, sizeof(c));
            assert(c.reserved == 0u && c.handle != 0ULL);
            if (c.kind == KMTL_RES_KIND_HEAP)
                st->sawHeapKind = YES;
            if (st->requiredStageMask != 0u && c.stages != st->requiredStageMask)
                st->allStagesMatched = NO;
            if (firstUseInEnc) {
                firstUseInEnc = NO;
                if (c.kind == KMTL_RES_KIND_BUFFER && c.handle == st->expectedBackingHandle)
                    st->sawBackingFirst = YES;
            }
            if (c.kind == KMTL_RES_KIND_BUFFER && c.handle == st->expectedBackingHandle)
                st->backingMergedUsage |= c.usage;

            uint64_t viewKey = (c.handle & 0x3FFFFFFFFFFFFFFFULL) | ((uint64_t)c.kind << 62);
            BOOL seen = NO;
            for (uint32_t vi = 0u; vi < encDistinct; vi++) {
                if (encKeys[vi] == viewKey) {
                    seen = YES;
                    break;
                }
            }
            if (!seen) {
                assert(encDistinct < KMTL_MAX_USE_RESOURCES_PER_ENC + 16u);
                encKeys[encDistinct++] = viewKey;
                if (encDistinct > st->maxDistinctPerEnc)
                    st->maxDistinctPerEnc = encDistinct;
                st->lastEncDistinct = encDistinct;
            }
            st->totalUseResCmds++;
        }
        pos += hdr.size;
    }
    assert(pos == len);
}

static void
TestLargeHeapResidencyBoundedWithinProtocolLimit(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.enableGPUAddressFeat = YES;

    ResidencyAuditStats audit;
    memset(&audit, 0, sizeof(audit));
    backend.onCommitEnter = ResidencyAuditCommitHook;
    backend.onCommitCtx = &audit;

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x933u];
        assert(dev != nil);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        MockHeapDesc *hd = [[MockHeapDesc alloc] init];
        hd.size = 16384u;
        hd.storageMode = MTLStorageModePrivate;
        hd.type = 1u; /* MTLHeapTypePlacement */
        KidoVirtioMTLHeap *heap1 = [dev newHeapWithDescriptor:hd];
        KidoVirtioMTLHeap *heap2 = [dev newHeapWithDescriptor:hd];
        assert(heap1 != nil && heap2 != nil);

        MockTexDesc *td = MakeTexDesc2D(70u, 4u, 4u, 1u);
        td.storageMode = MTLStorageModePrivate;

        const NSUInteger kNumHeap1Tex = KMTL_MAX_USE_RESOURCES_PER_ENC + 200u;
        const NSUInteger kNumHeap2Tex = 700u;
        NSMutableArray *heap1Texs = [[NSMutableArray alloc] initWithCapacity:kNumHeap1Tex];
        NSMutableArray *heap2Texs = [[NSMutableArray alloc] initWithCapacity:kNumHeap2Tex];
        for (NSUInteger i = 0u; i < kNumHeap1Tex; i++) {
            KidoVirtioMTLTexture *t = [heap1 newTextureWithDescriptor:td offset:0u];
            assert(t != nil);
            [heap1Texs addObject:t];
            KVM_RELEASE(t);
        }
        for (NSUInteger i = 0u; i < kNumHeap2Tex; i++) {
            KidoVirtioMTLTexture *t = [heap2 newTextureWithDescriptor:td offset:0u];
            assert(t != nil);
            [heap2Texs addObject:t];
            KVM_RELEASE(t);
        }

        /* 1. Compute encoder with >1024 live heap textures stays bounded at 1024 distinct views,
         *    prioritizes the heap backing buffer, and still merges usage upgrades on it. */
        uint64_t seq = 1ULL;
        audit.expectedBackingHandle = heap1->_backingBuffer->_handle;
        audit.requiredStageMask = KMTL_RES_STAGE_COMPUTE;

        KidoVirtioMTLCommandBuffer *cb1 = [q commandBuffer];
        KidoVirtioMTLComputeCommandEncoder *ce1 = [cb1 computeCommandEncoder];
        [ce1 useHeap:heap1];
        [ce1 useResource:heap1->_backingBuffer usage:3u]; /* Upgrade READ -> READ|WRITE */
        [ce1 endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, seq++, __ATOMIC_RELEASE);
        [cb1 commit];
        [cb1 waitUntilCompleted];

        assert([cb1 status] == MTLCommandBufferStatusCompleted);
        assert(cb1->_encodeFailed == NO);
        assert(!audit.sawUseHeapCmd && !audit.sawHeapKind);
        assert(audit.maxDistinctPerEnc == KMTL_MAX_USE_RESOURCES_PER_ENC);
        assert(audit.totalUseResCmds == KMTL_MAX_USE_RESOURCES_PER_ENC + 1u);
        assert(audit.sawBackingFirst == YES);
        assert(audit.backingMergedUsage == (KMTL_RES_USAGE_READ | KMTL_RES_USAGE_WRITE));
        assert(audit.allStagesMatched == YES);
        assert(audit.b2tCount == kNumHeap1Tex);

        /* 2. Render encoder with >1024 live heap textures stays bounded at 1024 distinct views,
         *    forwards Fragment stage, and emits 0 redundant B->T copies on untouched textures. */
        MockTexDesc *rtTd = MakeTexDesc2D(80u, 4u, 4u, 4u);
        KidoVirtioMTLTexture *rtTex = [dev newTextureWithDescriptor:rtTd];
        assert(rtTex != nil);
        MockRenderPassDesc *rpd = [[MockRenderPassDesc alloc] init];
        ((MockRPColorAttach *)rpd.colorAttachments[0]).texture = rtTex;
        ((MockRPColorAttach *)rpd.colorAttachments[0]).loadAction = 2u;
        ((MockRPColorAttach *)rpd.colorAttachments[0]).storeAction = 1u;

        audit.expectedBackingHandle = heap1->_backingBuffer->_handle;
        audit.requiredStageMask = KMTL_RES_STAGE_FRAGMENT;

        KidoVirtioMTLCommandBuffer *cb2 = [q commandBuffer];
        KidoVirtioMTLRenderCommandEncoder *re2 = [cb2 renderCommandEncoderWithDescriptor:rpd];
        [re2 useHeap:heap1 stages:2u];
        [re2 endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, seq++, __ATOMIC_RELEASE);
        [cb2 commit];
        [cb2 waitUntilCompleted];

        assert([cb2 status] == MTLCommandBufferStatusCompleted);
        assert(cb2->_encodeFailed == NO);
        assert(!audit.sawUseHeapCmd && !audit.sawHeapKind);
        assert(audit.maxDistinctPerEnc == KMTL_MAX_USE_RESOURCES_PER_ENC);
        assert(audit.totalUseResCmds == KMTL_MAX_USE_RESOURCES_PER_ENC);
        assert(audit.sawBackingFirst == YES);
        assert(audit.allStagesMatched == YES);
        assert(audit.b2tCount == 0u);

        /* 3. Parallel render encoder merging two children (>1024 combined distinct resources)
         *    stays bounded at KMTL_MAX_USE_RESOURCES_PER_ENC across the merged render pass. */
        audit.expectedBackingHandle = heap2->_backingBuffer->_handle;
        audit.requiredStageMask = 0u;

        KidoVirtioMTLCommandBuffer *cb3 = [q commandBuffer];
        KidoVirtioMTLParallelRenderCommandEncoder *pe = [cb3 parallelRenderCommandEncoderWithDescriptor:rpd];
        KidoVirtioMTLRenderCommandEncoder *sub0 = [pe renderCommandEncoder];
        KidoVirtioMTLRenderCommandEncoder *sub1 = [pe renderCommandEncoder];
        [sub0 useHeap:heap2 stages:1u];
        [sub0 endEncoding];
        [sub1 useHeap:heap1 stages:2u];
        [sub1 endEncoding];
        [pe endEncoding];
        __atomic_store_n(&backend.compSlots[0].completed_seq, seq++, __ATOMIC_RELEASE);
        [cb3 commit];
        [cb3 waitUntilCompleted];

        assert([cb3 status] == MTLCommandBufferStatusCompleted);
        assert(cb3->_encodeFailed == NO);
        assert(!audit.sawUseHeapCmd && !audit.sawHeapKind);
        assert(audit.maxDistinctPerEnc == KMTL_MAX_USE_RESOURCES_PER_ENC);
        assert(audit.totalUseResCmds == KMTL_MAX_USE_RESOURCES_PER_ENC);
        assert(audit.sawBackingFirst == YES);

        [q finish];
        KVM_RELEASE(rpd);
        KVM_RELEASE(rtTex);
        KVM_RELEASE(rtTd);
        KVM_RELEASE(heap2Texs);
        KVM_RELEASE(heap1Texs);
        KVM_RELEASE(td);
        KVM_RELEASE(heap2);
        KVM_RELEASE(heap1);
        KVM_RELEASE(hd);
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    assert(backend.createBufCount == backend.destroyBufCount);
    assert(backend.createTexCount == __atomic_load_n(&backend.destroyTexCount, __ATOMIC_SEQ_CST));
    KidoVirtioMTLSetTransportOps(NULL);
}

static void
AssertAutoHeapFreeListInvariants(KidoVirtioMTLHeap *heap)
{
    NSUInteger freeSum = 0u;
    for (size_t i = 0u; i < heap->_freeCount; i++) {
        assert(heap->_freeRanges[i].size > 0u);
        assert(heap->_freeRanges[i].offset + heap->_freeRanges[i].size <= heap->_size);
        if (i > 0u) {
            NSUInteger prevEnd = heap->_freeRanges[i - 1u].offset + heap->_freeRanges[i - 1u].size;
            assert(prevEnd < heap->_freeRanges[i].offset);
        }
        freeSum += heap->_freeRanges[i].size;
    }
    assert(freeSum + heap->_usedSize == heap->_size);
}

static void
TestAutomaticHeapBinarySearchCoalesceAndUsedSizeAccounting(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x911u];
        assert(dev != nil);

        MockHeapDesc *hd = [[MockHeapDesc alloc] init];
        hd.size = 64u * 256u;
        hd.storageMode = MTLStorageModePrivate;
        hd.type = 0u; /* MTLHeapTypeAutomatic */

        KidoVirtioMTLHeap *heap = [dev newHeapWithDescriptor:hd];
        assert(heap != nil);
        AssertAutoHeapFreeListInvariants(heap);

        /* Allocate 64 contiguous 256B blocks filling the entire heap. */
        KidoVirtioMTLBuffer *blocks[64];
        for (size_t i = 0u; i < 64u; i++) {
            blocks[i] = [heap newBufferWithLength:256u options:(KMTL_STORAGE_MODE_PRIVATE << 4)];
            assert(blocks[i] != nil);
            assert([blocks[i] kidoBaseOffset] == i * 256u);
        }
        assert([heap usedSize] == 64u * 256u);
        assert(heap->_freeCount == 0u);
        AssertAutoHeapFreeListInvariants(heap);

        /* Free every odd block in reverse order (pure insertions, no coalescing). */
        for (size_t k = 63u; k < 64u; k -= 2u) {
            [blocks[k] makeAliasable];
            AssertAutoHeapFreeListInvariants(heap);
            if (k < 2u)
                break;
        }
        assert(heap->_freeCount == 32u);
        assert([heap usedSize] == 32u * 256u);

        /* Duplicate / overlapping release of already-free subranges must be a no-op. */
        [heap kidoReleaseRangeOffset:256u size:256u];
        [heap kidoReleaseRangeOffset:3u * 256u + 64u size:128u];
        assert(heap->_freeCount == 32u);
        assert([heap usedSize] == 32u * 256u);
        AssertAutoHeapFreeListInvariants(heap);

        /* Free block 0 (right-merge into block 1), then bridge even blocks across middle. */
        [blocks[0] makeAliasable];
        assert(heap->_freeCount == 32u);
        assert(heap->_freeRanges[0].offset == 0u && heap->_freeRanges[0].size == 512u);
        AssertAutoHeapFreeListInvariants(heap);

        for (size_t k = 2u; k < 64u; k += 2u) {
            [blocks[k] makeAliasable];
            AssertAutoHeapFreeListInvariants(heap);
        }
        assert(heap->_freeCount == 1u);
        assert(heap->_freeRanges[0].offset == 0u && heap->_freeRanges[0].size == 64u * 256u);
        assert([heap usedSize] == 0u);
        assert([heap maxAvailableSizeWithAlignment:256u] == 64u * 256u);

        /* Reallocate a multi-block span, then test multi-interval spanning release. */
        KidoVirtioMTLBuffer *s0 = [heap newBufferWithLength:2048u options:(KMTL_STORAGE_MODE_PRIVATE << 4)];
        KidoVirtioMTLBuffer *s1 = [heap newBufferWithLength:2048u options:(KMTL_STORAGE_MODE_PRIVATE << 4)];
        KidoVirtioMTLBuffer *s2 = [heap newBufferWithLength:2048u options:(KMTL_STORAGE_MODE_PRIVATE << 4)];
        assert(s0 != nil && s1 != nil && s2 != nil);
        [s1 makeAliasable];
        assert([heap usedSize] == 4096u);
        AssertAutoHeapFreeListInvariants(heap);
        /* Direct range release spanning s0 + already-free s1 + first half of s2. */
        [heap kidoReleaseRangeOffset:0u size:5120u];
        assert([heap usedSize] == 1024u);
        AssertAutoHeapFreeListInvariants(heap);

        [s2 makeAliasable];
        KVM_RELEASE(s2); s2 = nil;
        KVM_RELEASE(s1); s1 = nil;
        KVM_RELEASE(s0); s0 = nil;
        for (size_t i = 0u; i < 64u; i++) {
            KVM_RELEASE(blocks[i]);
            blocks[i] = nil;
        }
        assert([heap usedSize] == 0u);
        assert(heap->_freeCount == 1u);
        AssertAutoHeapFreeListInvariants(heap);

        KVM_RELEASE(heap);
        KVM_RELEASE(hd);
        KVM_RELEASE(dev);
    }

    assert(backend.createBufCount == backend.destroyBufCount);
    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestCubeTextureViewDescriptors(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x912u];
        assert(dev != nil);

        /* Cube texture view defaults to all 6 cube faces with array_length == 1. */
        MockTexDesc *cubeTd = [[MockTexDesc alloc] init];
        cubeTd.textureType = MTLTextureTypeCube;
        cubeTd.pixelFormat = 70u; /* RGBA8Unorm */
        cubeTd.width = 16u;
        cubeTd.height = 16u;
        cubeTd.depth = 1u;
        cubeTd.mipmapLevelCount = 3u;
        cubeTd.sampleCount = 1u;
        cubeTd.arrayLength = 1u;
        cubeTd.usage = 1u | 0x10u; /* ShaderRead | PixelFormatView */
        KidoVirtioMTLTexture *cube = [dev newTextureWithDescriptor:cubeTd];
        assert(cube != nil && [cube arrayLength] == 1u && [cube kidoTotalSliceCount] == 6u);

        KidoVirtioMTLTexture *cubeView = [cube newTextureViewWithPixelFormat:71u];
        assert(cubeView != nil);
        assert(backend.lastTexDesc.texture_type == MTLTextureTypeCube);
        assert(backend.lastTexDesc.slice_count == 6u && backend.lastTexDesc.array_length == 1u);
        assert([cubeView arrayLength] == 1u && [cubeView kidoTotalSliceCount] == 6u);

        /* Non-multiple-of-6 slice count for a cube view fails closed. */
        assert([cube newTextureViewWithPixelFormat:71u
                                       textureType:MTLTextureTypeCube
                                            levels:NSMakeRange(0u, 1u)
                                            slices:NSMakeRange(0u, 3u)] == nil);

        /* Single 2D face view of cube preserves exact base_slice and 1 slice. */
        KidoVirtioMTLTexture *faceView = [cube newTextureViewWithPixelFormat:70u
                                                                 textureType:MTLTextureType2D
                                                                      levels:NSMakeRange(1u, 1u)
                                                                      slices:NSMakeRange(4u, 1u)];
        assert(faceView != nil);
        assert(backend.lastTexDesc.texture_type == MTLTextureType2D);
        assert(backend.lastTexDesc.base_level == 1u && backend.lastTexDesc.base_slice == 4u);
        assert(backend.lastTexDesc.slice_count == 1u && backend.lastTexDesc.array_length == 1u);

        /* CubeArray texture view sends 6 * arrayLength slices and preserves arrayLength. */
        MockTexDesc *cubeArrTd = [[MockTexDesc alloc] init];
        cubeArrTd.textureType = MTLTextureTypeCubeArray;
        cubeArrTd.pixelFormat = 70u;
        cubeArrTd.width = 8u;
        cubeArrTd.height = 8u;
        cubeArrTd.depth = 1u;
        cubeArrTd.mipmapLevelCount = 1u;
        cubeArrTd.sampleCount = 1u;
        cubeArrTd.arrayLength = 2u;
        cubeArrTd.usage = 1u | 0x10u;
        KidoVirtioMTLTexture *cubeArr = [dev newTextureWithDescriptor:cubeArrTd];
        assert(cubeArr != nil && [cubeArr kidoTotalSliceCount] == 12u);

        KidoVirtioMTLTexture *cubeArrView = [cubeArr newTextureViewWithPixelFormat:71u];
        assert(cubeArrView != nil);
        assert(backend.lastTexDesc.texture_type == MTLTextureTypeCubeArray);
        assert(backend.lastTexDesc.slice_count == 12u && backend.lastTexDesc.array_length == 2u);
        assert([cubeArrView arrayLength] == 2u && [cubeArrView kidoTotalSliceCount] == 12u);

        KVM_RELEASE(cubeArrView);
        KVM_RELEASE(cubeArr);
        KVM_RELEASE(cubeArrTd);
        KVM_RELEASE(faceView);
        KVM_RELEASE(cubeView);
        KVM_RELEASE(cube);
        KVM_RELEASE(cubeTd);
        KVM_RELEASE(dev);
    }

    assert(backend.createTexCount == __atomic_load_n(&backend.destroyTexCount, __ATOMIC_SEQ_CST));
    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestA8OverR8TextureViewDescriptors(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x913u];
        assert(dev != nil);

        /* A8Unorm view over renderable R8Unorm parent strips ShaderWrite | RenderTarget. */
        MockTexDesc *r8Td = [[MockTexDesc alloc] init];
        r8Td.textureType = MTLTextureType2D;
        r8Td.pixelFormat = 10u; /* R8Unorm */
        r8Td.width = 16u;
        r8Td.height = 16u;
        r8Td.depth = 1u;
        r8Td.mipmapLevelCount = 1u;
        r8Td.sampleCount = 1u;
        r8Td.arrayLength = 1u;
        r8Td.usage = 0x17u; /* ShaderRead | ShaderWrite | RenderTarget | PixelFormatView */
        KidoVirtioMTLTexture *r8Tex = [dev newTextureWithDescriptor:r8Td];
        assert(r8Tex != nil);

        KidoVirtioMTLTexture *a8View = [r8Tex newTextureViewWithPixelFormat:1u]; /* A8Unorm */
        assert(a8View != nil);
        assert(backend.lastTexDesc.pixel_format == 1u);
        assert(backend.lastTexDesc.usage == 0x11u);
        assert([a8View usage] == 0x11u);

        KVM_RELEASE(a8View);
        KVM_RELEASE(r8Tex);
        KVM_RELEASE(r8Td);
        KVM_RELEASE(dev);
    }

    assert(backend.createTexCount == __atomic_load_n(&backend.destroyTexCount, __ATOMIC_SEQ_CST));
    KidoVirtioMTLSetTransportOps(NULL);
}

void
KvmRunHeapAliasingTests(void)
{
    TestBufferAndResourceSPISelectors();
    TestHeapBackingBufferAllocatorAndBaseOffsetPropagation();
    TestCommandBufferFinalizeReleasesTemporaryResources();
    TestLinearTextureAndHeapTextureAliasingCoherence();
    TestAsyncHeapCommitRetainsHeapIntervalsUntilCompletion();
    TestComputeMidEncoderSplitFlushesDirtyTextureBeforeReload();
    TestPartialSliceBlitAndRenderPreserveUntouchedSlices();
    TestRenderDepthAndStencilAttachmentLinearAliasSync();
    TestComputeFlushInvalidatesInactiveAliasesAndLatchesStreamOverflow();
    TestRenderBindUnbindAndComputeDanglingSlotAvoidClobber();
    TestReadOnlyNoCopyLinearReplaceRegionAndSubBufferBlitBounds();
    TestParallelRenderCommandEncoderConcurrentChildren();
    TestFinalizeBroadcastsBeforeNoCopyDeallocatorAndHoldsSelfAlive();
    TestHeapSizingOverflowLinearAdmissionAndPlacementRules();
    TestThreadgroupMemoryLengthAlignment();
    TestBar4OverflowSharedBufferLifecycleAndSync();
    TestBar4OverflowDeltaChunkSyncAndReadbackSkip();
    TestBar4OverflowHeapSiblingCoherenceAndAliasing();
    TestBar4OverflowIdempotentInvalidationAndLateHashInit();
    TestBar4OverflowReadbackErrorsOrderingConcurrentWriteAndDealloc();
    TestGuestDmabufZeroCopySharedBuffersAndFallback();
    TestPlacementHeapLazyStatsOverlapsAliasableAndBurst();
    TestHeapConcurrentLiveTextureDeallocAndEnumeration();
    TestPlacementHeapLinearTextureDirtyTrackingOnUseHeap();
    TestLargeHeapResidencyBoundedWithinProtocolLimit();
    TestAutomaticHeapBinarySearchCoalesceAndUsedSizeAccounting();
    TestCubeTextureViewDescriptors();
    TestA8OverR8TextureViewDescriptors();
}
