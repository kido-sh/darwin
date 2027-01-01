/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#pragma once

#import "KidoVirtioMTLDevice.h"

#define KVM_IOSURF_SYNC_VERSION     1u
#define KVM_IOSURF_SYNC_HAS_HASH    (1u << 0)
#define KVM_IOSURF_SYNC_GPU_WRITTEN (1u << 1)

/* Per-plane cross-process coherence state for external-DMA IOSurfaces. */
typedef struct KvmIOSurfaceSyncState {
    uint32_t version;
    uint32_t flags;
    uint64_t contentHash;
} KvmIOSurfaceSyncState;

/* Mockable transport and platform ops for host ASan+UBSan unit testing. */
typedef struct KidoVirtioMTLTransportOps {
    void *ctx;
    kern_return_t (*openService)(void *ctx, io_service_t service, uint32_t type, io_connect_t *outConn);
    void (*closeConnect)(void *ctx, io_connect_t conn);
    kern_return_t (*rpc)(void *ctx, io_connect_t conn, const struct kmtl_uc_call *call,
                         struct kmtl_resp_hdr *resp);
    kern_return_t (*mapBuffer)(void *ctx, io_connect_t conn, uint64_t handle,
                               void **outAddr, size_t *outSize);
    void (*unmapBuffer)(void *ctx, io_connect_t conn, uint64_t handle);
    kern_return_t (*mapCompletion)(void *ctx, io_connect_t conn,
                                   void **outAddr, size_t *outSize, uint32_t *outSlots);
    BOOL (*iosurfaceLookupToken)(void *ctx, void *iosurface, NSUInteger plane,
                                 uint8_t outToken[KMTL_IOSURFACE_TOKEN_LEN]);
    BOOL (*iosurfaceStoreToken)(void *ctx, void *iosurface, NSUInteger plane,
                                const uint8_t token[KMTL_IOSURFACE_TOKEN_LEN]);
    BOOL (*iosurfaceGetMetadata)(void *ctx, void *iosurface, NSUInteger plane,
                                 uint32_t *outWidth, uint32_t *outHeight,
                                 uint32_t *outBytesPerRow, uint32_t *outFourCC);
    /* Optional CPU backing accessors for IOSurface coherence tests. */
    void *(*iosurfaceLockBase)(void *ctx, void *iosurface, NSUInteger plane, BOOL readOnly,
                               uint32_t *outBytesPerRow, size_t *outAllocSize);
    void (*iosurfaceUnlock)(void *ctx, void *iosurface, BOOL readOnly);
    uint32_t (*iosurfaceGetSeed)(void *ctx, void *iosurface);
    BOOL (*iosurfaceLookupSyncedSeed)(void *ctx, void *iosurface, NSUInteger plane, uint32_t *outSeed);
    BOOL (*iosurfaceStoreSyncedSeed)(void *ctx, void *iosurface, NSUInteger plane, uint32_t seed);
    BOOL (*iosurfaceNeedsCPUReadback)(void *ctx, void *iosurface);
    size_t (*iosurfaceGetPlaneCount)(void *ctx, void *iosurface);
    BOOL (*iosurfaceLookupSyncState)(void *ctx, void *iosurface, NSUInteger plane,
                                     KvmIOSurfaceSyncState *outState);
    BOOL (*iosurfaceStoreSyncState)(void *ctx, void *iosurface, NSUInteger plane,
                                    const KvmIOSurfaceSyncState *state);
    BOOL (*iosurfaceIsDisplayable)(void *ctx, void *iosurface);
    BOOL (*iosurfaceIsDMACandidateName)(void *ctx, void *iosurface);
    uint32_t (*iosurfaceGetID)(void *ctx, void *iosurface);
    BOOL (*probeIOSurfacePageOff)(void *ctx, io_connect_t conn);
    kern_return_t (*markIOSurfaceDirty)(void *ctx, io_connect_t conn,
                                        const struct kmtl_iosurface_dirty_req *req,
                                        uint32_t *outNewSeed, uint64_t *outGen);
    BOOL (*glSurfaceQuery)(void *ctx, io_connect_t conn, uint32_t sid,
                           uint32_t *outWidth, uint32_t *outHeight, uint32_t *outMode);
    BOOL (*glSurfaceBindIOSurface)(void *ctx, io_connect_t conn, uint32_t sid,
                                   uint32_t index, uint32_t iosurfaceID);
    void (*glSurfaceClear)(void *ctx, io_connect_t conn, uint32_t sid);
    kern_return_t (*createGuestBuffer)(void *ctx, io_connect_t conn,
                                       const struct kmtl_uc_create_guest_buf_req *req,
                                       struct kmtl_resp_hdr *resp);
    kern_return_t (*createGuestBufferWithVA)(void *ctx, io_connect_t conn,
                                             const struct kmtl_uc_create_guest_buf_req *req,
                                             struct kmtl_resp_hdr *resp,
                                             struct kmtl_gpu_address_resp *outVA);
} KidoVirtioMTLTransportOps;

KVM_EXPORT void KidoVirtioMTLSetTransportOps(const KidoVirtioMTLTransportOps *ops);
const KidoVirtioMTLTransportOps *KidoVirtioMTLGetTransportOps(void);

/* Low-level IOKit userclient connection and BAR4 mapping helpers. */
kern_return_t KvmTransportOpenService(io_service_t port, io_connect_t *outConn);
void KvmTransportCloseConnect(io_connect_t conn);
kern_return_t KvmTransportMapCompletion(io_connect_t conn, void **outAddr,
                                        size_t *outSize, uint32_t *outSlots);
BOOL KvmTransportProbeIOSurfacePageOff(io_connect_t conn);
kern_return_t KvmTransportMarkIOSurfaceDirty(io_connect_t conn,
                                             const struct kmtl_iosurface_dirty_req *req,
                                             uint32_t *outNewSeed, uint64_t *outGen);
kern_return_t KvmTransportCreateGuestBuffer(io_connect_t conn,
                                            const struct kmtl_uc_create_guest_buf_req *req,
                                            struct kmtl_resp_hdr *resp);
kern_return_t KvmTransportCreateGuestBufferWithVA(io_connect_t conn,
                                                  const struct kmtl_uc_create_guest_buf_req *req,
                                                  struct kmtl_resp_hdr *resp,
                                                  struct kmtl_gpu_address_resp *outVA);

/* IOSurface runtime metadata, 128-bit token, and CPU backing helpers. */
BOOL KvmIOSurfaceIsKidoABI(void *iosurface);
uint32_t KvmIOSurfaceGetID(void *iosurface);
BOOL KvmIOSurfaceLookupToken(void *iosurface, NSUInteger plane,
                             uint8_t outToken[KMTL_IOSURFACE_TOKEN_LEN]);
BOOL KvmIOSurfaceStoreToken(void *iosurface, NSUInteger plane,
                            const uint8_t token[KMTL_IOSURFACE_TOKEN_LEN]);
BOOL KvmIOSurfaceGetMetadata(void *iosurface, NSUInteger plane,
                             uint32_t *outWidth, uint32_t *outHeight,
                             uint32_t *outBytesPerRow, uint32_t *outFourCC);
void *KvmIOSurfaceLockBase(void *iosurface, NSUInteger plane, BOOL readOnly,
                           uint32_t *outBytesPerRow, size_t *outAllocSize);
void KvmIOSurfaceUnlock(void *iosurface, BOOL readOnly);
uint32_t KvmIOSurfaceGetSeed(void *iosurface);
BOOL KvmIOSurfaceLookupSyncedSeed(void *iosurface, NSUInteger plane, uint32_t *outSeed);
BOOL KvmIOSurfaceStoreSyncedSeed(void *iosurface, NSUInteger plane, uint32_t seed);
BOOL KvmIOSurfaceNeedsCPUReadback(void *iosurface);
size_t KvmIOSurfaceGetPlaneCount(void *iosurface);
BOOL KvmIOSurfaceLookupSyncState(void *iosurface, NSUInteger plane, KvmIOSurfaceSyncState *outState);
BOOL KvmIOSurfaceStoreSyncState(void *iosurface, NSUInteger plane, const KvmIOSurfaceSyncState *state);
BOOL KvmIOSurfaceIsDisplayable(void *iosurface);
BOOL KvmIOSurfaceIsDMACandidateName(void *iosurface);
BOOL KvmFourCCIsYUV(uint32_t fourcc);
BOOL KvmIOSurfaceShouldCheckDMAContent(void *iosurface, NSUInteger plane,
                                       uint32_t fourcc, uint32_t rawUsage,
                                       BOOL isInitialExport);

@interface KidoVirtioMTLDevice (KidoVirtioMTLTransport)
- (kern_return_t)kidoRPC:(struct kmtl_req_hdr *)req
                   inBuf:(const void *)inBuf
                   inLen:(uint32_t)inLen
                    resp:(struct kmtl_resp_hdr *)resp
                  outBuf:(void *)outBuf
                  outCap:(uint32_t)outCap;
- (kern_return_t)kidoMapBuffer:(uint64_t)handle outAddr:(void **)outAddr outSize:(size_t *)outSize;
- (void)kidoUnmapBuffer:(uint64_t)handle;
- (kern_return_t)kidoCreateGuestBuffer:(const struct kmtl_uc_create_guest_buf_req *)req
                                  resp:(struct kmtl_resp_hdr *)resp;
- (kern_return_t)kidoCreateGuestBuffer:(const struct kmtl_uc_create_guest_buf_req *)req
                                  resp:(struct kmtl_resp_hdr *)resp
                         outGPUAddress:(uint64_t *)outGPUAddress;
- (kern_return_t)kidoMarkIOSurfaceDirty:(const struct kmtl_iosurface_dirty_req *)req
                             outNewSeed:(uint32_t *)outNewSeed
                                 outGen:(uint64_t *)outGen;
- (BOOL)kidoQueryGLSurface:(uint32_t)surfaceID
                  outWidth:(uint32_t *)outWidth
                 outHeight:(uint32_t *)outHeight
                   outMode:(uint32_t *)outMode;
- (BOOL)kidoBindGLSurface:(uint32_t)surfaceID
                    index:(uint32_t)index
              iosurfaceID:(uint32_t)iosurfaceID;
- (void)kidoClearGLSurface:(uint32_t)surfaceID;
- (struct kmtl_queue_completion *)kidoCompletionSlotForQueueIndex:(uint32_t)slotIndex;
- (NSError *)kidoErrorWithCode:(NSInteger)code message:(const char *)msg;
@end
