/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMTLTransport.h"
#include <dlfcn.h>
#include <mach/mach.h>
#include <string.h>

static const KidoVirtioMTLTransportOps *sTransportOps = NULL;

void
KidoVirtioMTLSetTransportOps(const KidoVirtioMTLTransportOps *ops)
{
    sTransportOps = ops;
}

const KidoVirtioMTLTransportOps *
KidoVirtioMTLGetTransportOps(void)
{
    return sTransportOps;
}

kern_return_t
KvmTransportOpenService(io_service_t port, io_connect_t *outConn)
{
    if (!outConn)
        return kIOReturnBadArgument;
    *outConn = MACH_PORT_NULL;
    if (sTransportOps && sTransportOps->openService)
        return sTransportOps->openService(sTransportOps->ctx, port, KMTL_UC_TYPE_DEFAULT, outConn);
    if (port == MACH_PORT_NULL)
        return KERN_FAILURE;

    /* Negotiate client capabilities (Shared overflow + guest-GPA zero-copy) via deferred slot open,
     * falling back transparently to legacy KMTL_UC_TYPE_DEFAULT if unsupported. */
    io_connect_t conn = MACH_PORT_NULL;
    kern_return_t kr = IOServiceOpen(port, mach_task_self(), KMTL_UC_TYPE_SLOT_DEFERRED, &conn);
    if (kr == KERN_SUCCESS && conn != MACH_PORT_NULL) {
        const uint64_t clientCaps =
            KMTL_CLIENT_CAP_SHARED_OVERFLOW | KMTL_CLIENT_CAP_GUEST_DMABUF |
            KMTL_CLIENT_CAP_GPU_ADDRESS;
        uint64_t inScalars[3] = { 0ULL, 0ULL, clientCaps };
        uint64_t outScalars[2] = { 0ULL, 0ULL };
        uint32_t outCount = 2u;
        kr = IOConnectCallScalarMethod(conn, KMTL_UC_SELECTOR_OPEN_SLOT_FILTERED,
                                       inScalars, 3u, outScalars, &outCount);
        if (kr == KERN_SUCCESS) {
            *outConn = conn;
            return KERN_SUCCESS;
        }
        IOServiceClose(conn);
    }
    return IOServiceOpen(port, mach_task_self(), KMTL_UC_TYPE_DEFAULT, outConn);
}

void
KvmTransportCloseConnect(io_connect_t conn)
{
    if (conn == MACH_PORT_NULL)
        return;
    if (sTransportOps && sTransportOps->closeConnect) {
        sTransportOps->closeConnect(sTransportOps->ctx, conn);
    } else {
        IOServiceClose(conn);
    }
}

kern_return_t
KvmTransportMapCompletion(io_connect_t conn, void **outAddr,
                          size_t *outSize, uint32_t *outSlots)
{
    if (conn == MACH_PORT_NULL || !outAddr || !outSize || !outSlots)
        return kIOReturnBadArgument;
    if (sTransportOps && sTransportOps->mapCompletion)
        return sTransportOps->mapCompletion(sTransportOps->ctx, conn, outAddr, outSize, outSlots);

    uint64_t outScalars[3] = { 0, 0, 0 };
    uint32_t outCount = 3;
    kern_return_t kr = IOConnectCallScalarMethod(conn, KMTL_UC_SELECTOR_MAP_COMPLETION,
                                                 NULL, 0, outScalars, &outCount);
    if (kr == KERN_SUCCESS && outCount >= 2) {
        *outAddr = (void *)(uintptr_t)outScalars[0];
        *outSize = (size_t)outScalars[1];
        *outSlots = (outCount >= 3) ? (uint32_t)outScalars[2] : (uint32_t)(*outSize / KMTL_COMPLETION_SLOT_SIZE);
        return KERN_SUCCESS;
    }
    return (kr != KERN_SUCCESS) ? kr : kIOReturnVMError;
}

BOOL
KvmTransportProbeIOSurfacePageOff(io_connect_t conn)
{
    if (conn == MACH_PORT_NULL)
        return NO;
    if (getenv("KIDO_NO_PAGEOFF"))
        return NO;
    if (sTransportOps)
        return sTransportOps->probeIOSurfacePageOff
            ? sTransportOps->probeIOSurfacePageOff(sTransportOps->ctx, conn)
            : NO;

    uint64_t enabled = 0ULL;
    uint32_t outCount = 1u;
    kern_return_t kr = IOConnectCallScalarMethod(conn, KMTL_UC_SELECTOR_GET_PAGEOFF_STATS,
                                                 NULL, 0u, &enabled, &outCount);
    return (kr == KERN_SUCCESS && outCount >= 1u && enabled != 0ULL);
}

kern_return_t
KvmTransportMarkIOSurfaceDirty(io_connect_t conn,
                               const struct kmtl_iosurface_dirty_req *req,
                               uint32_t *outNewSeed, uint64_t *outGen)
{
    if (outNewSeed) *outNewSeed = 0u;
    if (outGen) *outGen = 0ULL;
    if (conn == MACH_PORT_NULL || !req)
        return kIOReturnBadArgument;
    if (sTransportOps)
        return sTransportOps->markIOSurfaceDirty
            ? sTransportOps->markIOSurfaceDirty(sTransportOps->ctx, conn, req, outNewSeed, outGen)
            : kIOReturnUnsupported;

    uint64_t outScalars[2] = { 0ULL, 0ULL };
    uint32_t outCount = 2u;
    kern_return_t kr = IOConnectCallMethod(conn, KMTL_UC_SELECTOR_MARK_IOSURFACE_DIRTY,
                                           NULL, 0u, req, sizeof(*req),
                                           outScalars, &outCount, NULL, NULL);
    if (kr == KERN_SUCCESS) {
        if (outNewSeed && outCount >= 1u)
            *outNewSeed = (uint32_t)outScalars[0];
        if (outGen && outCount >= 2u)
            *outGen = outScalars[1];
    }
    return kr;
}

kern_return_t
KvmTransportCreateGuestBufferWithVA(io_connect_t conn,
                                    const struct kmtl_uc_create_guest_buf_req *req,
                                    struct kmtl_resp_hdr *resp,
                                    struct kmtl_gpu_address_resp *outVA)
{
    if (outVA)
        memset(outVA, 0, sizeof(*outVA));
    if (conn == MACH_PORT_NULL || !req || !resp)
        return kIOReturnBadArgument;
    memset(resp, 0, sizeof(*resp));
    if (sTransportOps) {
        if (sTransportOps->createGuestBufferWithVA)
            return sTransportOps->createGuestBufferWithVA(sTransportOps->ctx, conn, req, resp, outVA);
        return sTransportOps->createGuestBuffer
            ? sTransportOps->createGuestBuffer(sTransportOps->ctx, conn, req, resp)
            : kIOReturnUnsupported;
    }
    struct {
        struct kmtl_resp_hdr resp;
        struct kmtl_gpu_address_resp va;
    } outBuf;
    memset(&outBuf, 0, sizeof(outBuf));
    size_t respSize = outVA ? sizeof(outBuf) : sizeof(outBuf.resp);
    kern_return_t kr = IOConnectCallStructMethod(conn, KMTL_UC_SELECTOR_CREATE_GUEST_BUFFER,
                                                 req, sizeof(*req), &outBuf, &respSize);
    if (kr != KERN_SUCCESS || respSize < sizeof(*resp))
        return (kr != KERN_SUCCESS) ? kr : kIOReturnIOError;
    *resp = outBuf.resp;
    if (outVA && respSize >= sizeof(outBuf) && outBuf.resp.extra_len >= sizeof(outBuf.va))
        *outVA = outBuf.va;
    return KERN_SUCCESS;
}

kern_return_t
KvmTransportCreateGuestBuffer(io_connect_t conn,
                              const struct kmtl_uc_create_guest_buf_req *req,
                              struct kmtl_resp_hdr *resp)
{
    return KvmTransportCreateGuestBufferWithVA(conn, req, resp, NULL);
}

/* Dynamic IOSurface runtime lookup for stock macOS IOSurfaceRef metadata, tokens, and CPU backing. */
typedef CFTypeRef (*kvm_iosurf_copy_val_fn)(void *, CFStringRef);
typedef void (*kvm_iosurf_set_val_fn)(void *, CFStringRef, CFTypeRef);
typedef size_t (*kvm_iosurf_size_fn)(void *);
typedef size_t (*kvm_iosurf_plane_size_fn)(void *, size_t);
typedef uint32_t (*kvm_iosurf_u32_fn)(void *);
typedef kern_return_t (*kvm_iosurf_lock_fn)(void *, uint32_t, uint32_t *);
typedef void *(*kvm_iosurf_base_fn)(void *);
typedef void *(*kvm_iosurf_plane_base_fn)(void *, size_t);

BOOL
KvmIOSurfaceIsKidoABI(void *iosurface)
{
    if (!iosurface)
        return NO;
    /* Stock macOS IOSurfaceRef is a 16-byte ObjC object; check isa before reading offset 16. */
    static Class sAppleIOSurfaceCls = Nil;
    static Class (*sObjGetClass)(id) = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        sAppleIOSurfaceCls = objc_getClass("IOSurface");
        void *p = dlsym(RTLD_DEFAULT, "object_getClass");
        memcpy(&sObjGetClass, &p, sizeof(p));
    });
    if (sAppleIOSurfaceCls && sObjGetClass &&
        sObjGetClass(KVM_BRIDGE(id, iosurface)) == sAppleIOSurfaceCls) {
        return NO;
    }
    kvm_kido_iosurf_abi_t *abi = (kvm_kido_iosurf_abi_t *)iosurface;
    return (abi->magic == KVM_IOSURF_MAGIC && abi->version == KVM_IOSURF_VER);
}

uint32_t
KvmIOSurfaceGetID(void *iosurface)
{
    if (!iosurface)
        return 0u;
    if (sTransportOps)
        return sTransportOps->iosurfaceGetID
            ? sTransportOps->iosurfaceGetID(sTransportOps->ctx, iosurface)
            : 0u;
    if (KvmIOSurfaceIsKidoABI(iosurface))
        return 0u;

    static kvm_iosurf_u32_fn sGetID = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceGetID");
        memcpy(&sGetID, &p, sizeof(p));
    });
    return sGetID ? sGetID(iosurface) : 0u;
}

static CFStringRef
KvmIOSurfaceTokenKeyForPlane(NSUInteger plane)
{
    switch (plane) {
    case 0: return CFSTR("KidoVirtioMetalToken");
    case 1: return CFSTR("KidoVirtioMetalTokenP1");
    case 2: return CFSTR("KidoVirtioMetalTokenP2");
    case 3: return CFSTR("KidoVirtioMetalTokenP3");
    default: return NULL;
    }
}

static CFStringRef
KvmIOSurfaceSeedKeyForPlane(NSUInteger plane)
{
    switch (plane) {
    case 0: return CFSTR("KidoIOSurfaceSyncedSeed");
    case 1: return CFSTR("KidoIOSurfaceSyncedSeedP1");
    case 2: return CFSTR("KidoIOSurfaceSyncedSeedP2");
    case 3: return CFSTR("KidoIOSurfaceSyncedSeedP3");
    default: return NULL;
    }
}

BOOL
KvmIOSurfaceLookupToken(void *iosurface, NSUInteger plane,
                        uint8_t outToken[KMTL_IOSURFACE_TOKEN_LEN])
{
    if (!iosurface || !outToken)
        return NO;
    if (sTransportOps && sTransportOps->iosurfaceLookupToken)
        return sTransportOps->iosurfaceLookupToken(sTransportOps->ctx, iosurface, plane, outToken);

    if (KvmIOSurfaceIsKidoABI(iosurface)) {
        if (plane != 0)
            return NO;
        kvm_kido_iosurf_abi_t *abi = (kvm_kido_iosurf_abi_t *)iosurface;
        if (__atomic_load_n(&abi->has_token, __ATOMIC_ACQUIRE) != 0u) {
            memcpy(outToken, abi->token, KMTL_IOSURFACE_TOKEN_LEN);
            return YES;
        }
        return NO;
    }

    CFStringRef key = KvmIOSurfaceTokenKeyForPlane(plane);
    if (!key)
        return NO;

    static kvm_iosurf_copy_val_fn sCopyVal = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceCopyValue");
        memcpy(&sCopyVal, &p, sizeof(p));
    });
    if (!sCopyVal)
        return NO;

    CFTypeRef val = sCopyVal(iosurface, key);
    if (!val)
        return NO;
    BOOL ok = NO;
    if (CFGetTypeID(val) == CFDataGetTypeID() &&
        CFDataGetLength((CFDataRef)val) == KMTL_IOSURFACE_TOKEN_LEN) {
        CFDataGetBytes((CFDataRef)val, CFRangeMake(0, KMTL_IOSURFACE_TOKEN_LEN), outToken);
        ok = YES;
    }
    CFRelease(val);
    return ok;
}

BOOL
KvmIOSurfaceStoreToken(void *iosurface, NSUInteger plane,
                       const uint8_t token[KMTL_IOSURFACE_TOKEN_LEN])
{
    if (!iosurface || !token)
        return NO;
    if (sTransportOps && sTransportOps->iosurfaceStoreToken)
        return sTransportOps->iosurfaceStoreToken(sTransportOps->ctx, iosurface, plane, token);

    if (KvmIOSurfaceIsKidoABI(iosurface)) {
        if (plane != 0)
            return NO;
        kvm_kido_iosurf_abi_t *abi = (kvm_kido_iosurf_abi_t *)iosurface;
        memcpy(abi->token, token, KMTL_IOSURFACE_TOKEN_LEN);
        __atomic_store_n(&abi->has_token, 1u, __ATOMIC_RELEASE);
        return YES;
    }

    CFStringRef key = KvmIOSurfaceTokenKeyForPlane(plane);
    if (!key)
        return NO;

    static kvm_iosurf_set_val_fn sSetVal = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceSetValue");
        memcpy(&sSetVal, &p, sizeof(p));
    });
    if (!sSetVal)
        return NO;

    CFDataRef data = CFDataCreate(kCFAllocatorDefault, token, KMTL_IOSURFACE_TOKEN_LEN);
    if (!data)
        return NO;
    sSetVal(iosurface, key, data);
    CFRelease(data);
    return YES;
}

BOOL
KvmIOSurfaceGetMetadata(void *iosurface, NSUInteger plane,
                        uint32_t *outWidth, uint32_t *outHeight,
                        uint32_t *outBytesPerRow, uint32_t *outFourCC)
{
    if (!iosurface)
        return NO;
    if (sTransportOps && sTransportOps->iosurfaceGetMetadata) {
        return sTransportOps->iosurfaceGetMetadata(sTransportOps->ctx, iosurface, plane,
                                                   outWidth, outHeight, outBytesPerRow, outFourCC);
    }

    if (KvmIOSurfaceIsKidoABI(iosurface)) {
        kvm_kido_iosurf_abi_t *abi = (kvm_kido_iosurf_abi_t *)iosurface;
        if (outWidth) *outWidth = abi->width;
        if (outHeight) *outHeight = abi->height;
        if (outBytesPerRow) *outBytesPerRow = abi->bytes_per_row;
        if (outFourCC) *outFourCC = abi->pixel_format;
        return YES;
    }

    static kvm_iosurf_size_fn sGetW = NULL;
    static kvm_iosurf_size_fn sGetH = NULL;
    static kvm_iosurf_size_fn sGetBpr = NULL;
    static kvm_iosurf_size_fn sGetPlaneCnt = NULL;
    static kvm_iosurf_plane_size_fn sGetPW = NULL;
    static kvm_iosurf_plane_size_fn sGetPH = NULL;
    static kvm_iosurf_plane_size_fn sGetPBpr = NULL;
    static kvm_iosurf_u32_fn sGetPF = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p;
        p = dlsym(RTLD_DEFAULT, "IOSurfaceGetWidth"); memcpy(&sGetW, &p, sizeof(p));
        p = dlsym(RTLD_DEFAULT, "IOSurfaceGetHeight"); memcpy(&sGetH, &p, sizeof(p));
        p = dlsym(RTLD_DEFAULT, "IOSurfaceGetBytesPerRow"); memcpy(&sGetBpr, &p, sizeof(p));
        p = dlsym(RTLD_DEFAULT, "IOSurfaceGetPlaneCount"); memcpy(&sGetPlaneCnt, &p, sizeof(p));
        p = dlsym(RTLD_DEFAULT, "IOSurfaceGetWidthOfPlane"); memcpy(&sGetPW, &p, sizeof(p));
        p = dlsym(RTLD_DEFAULT, "IOSurfaceGetHeightOfPlane"); memcpy(&sGetPH, &p, sizeof(p));
        p = dlsym(RTLD_DEFAULT, "IOSurfaceGetBytesPerRowOfPlane"); memcpy(&sGetPBpr, &p, sizeof(p));
        p = dlsym(RTLD_DEFAULT, "IOSurfaceGetPixelFormat"); memcpy(&sGetPF, &p, sizeof(p));
    });
    if (!sGetW || !sGetH)
        return NO;

    size_t pCnt = sGetPlaneCnt ? sGetPlaneCnt(iosurface) : 0u;
    BOOL usePlane = (pCnt > 0u && plane < pCnt && sGetPW && sGetPH);
    size_t w = usePlane ? sGetPW(iosurface, plane) : sGetW(iosurface);
    size_t h = usePlane ? sGetPH(iosurface, plane) : sGetH(iosurface);
    size_t bpr = (usePlane && sGetPBpr) ? sGetPBpr(iosurface, plane) : (sGetBpr ? sGetBpr(iosurface) : 0);
    uint32_t pf = sGetPF ? sGetPF(iosurface) : 0;
    if (outWidth) *outWidth = (uint32_t)w;
    if (outHeight) *outHeight = (uint32_t)h;
    if (outBytesPerRow) *outBytesPerRow = (uint32_t)bpr;
    if (outFourCC) *outFourCC = pf;
    return (w > 0 && h > 0);
}

void *
KvmIOSurfaceLockBase(void *iosurface, NSUInteger plane, BOOL readOnly,
                     uint32_t *outBytesPerRow, size_t *outAllocSize)
{
    if (!iosurface)
        return NULL;
    if (sTransportOps && sTransportOps->iosurfaceLockBase) {
        return sTransportOps->iosurfaceLockBase(sTransportOps->ctx, iosurface, plane, readOnly,
                                                outBytesPerRow, outAllocSize);
    }
    if (KvmIOSurfaceIsKidoABI(iosurface))
        return NULL;

    static kvm_iosurf_lock_fn sLock = NULL;
    static kvm_iosurf_lock_fn sUnlock = NULL;
    static kvm_iosurf_size_fn sGetPlaneCnt = NULL;
    static kvm_iosurf_size_fn sGetAllocSz = NULL;
    static kvm_iosurf_size_fn sGetBpr = NULL;
    static kvm_iosurf_plane_size_fn sGetPBpr = NULL;
    static kvm_iosurf_base_fn sGetBase = NULL;
    static kvm_iosurf_plane_base_fn sGetPBase = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p;
        p = dlsym(RTLD_DEFAULT, "IOSurfaceLock"); memcpy(&sLock, &p, sizeof(p));
        p = dlsym(RTLD_DEFAULT, "IOSurfaceUnlock"); memcpy(&sUnlock, &p, sizeof(p));
        p = dlsym(RTLD_DEFAULT, "IOSurfaceGetPlaneCount"); memcpy(&sGetPlaneCnt, &p, sizeof(p));
        p = dlsym(RTLD_DEFAULT, "IOSurfaceGetAllocSize"); memcpy(&sGetAllocSz, &p, sizeof(p));
        p = dlsym(RTLD_DEFAULT, "IOSurfaceGetBytesPerRow"); memcpy(&sGetBpr, &p, sizeof(p));
        p = dlsym(RTLD_DEFAULT, "IOSurfaceGetBytesPerRowOfPlane"); memcpy(&sGetPBpr, &p, sizeof(p));
        p = dlsym(RTLD_DEFAULT, "IOSurfaceGetBaseAddress"); memcpy(&sGetBase, &p, sizeof(p));
        p = dlsym(RTLD_DEFAULT, "IOSurfaceGetBaseAddressOfPlane"); memcpy(&sGetPBase, &p, sizeof(p));
    });
    if (!sLock || !sGetBase)
        return NULL;

    uint32_t opts = readOnly ? 1u : 0u; /* kIOSurfaceLockReadOnly = 1 */
    if (sLock(iosurface, opts, NULL) != KERN_SUCCESS)
        return NULL;

    size_t pCnt = sGetPlaneCnt ? sGetPlaneCnt(iosurface) : 0u;
    void *base0 = sGetBase(iosurface);
    void *base = (pCnt > 0u && plane < pCnt && sGetPBase)
        ? sGetPBase(iosurface, plane)
        : base0;
    if (!base) {
        if (sUnlock)
            sUnlock(iosurface, opts, NULL);
        return NULL;
    }

    size_t totalSz = sGetAllocSz ? sGetAllocSz(iosurface) : 0u;
    size_t remSz = totalSz;
    if (totalSz > 0u && base0) {
        if ((uintptr_t)base < (uintptr_t)base0) {
            if (sUnlock)
                sUnlock(iosurface, opts, NULL);
            return NULL;
        }
        size_t planeOff = (size_t)((uintptr_t)base - (uintptr_t)base0);
        if (planeOff >= totalSz) {
            if (sUnlock)
                sUnlock(iosurface, opts, NULL);
            return NULL;
        }
        remSz = totalSz - planeOff;
    }

    if (outBytesPerRow) {
        size_t bpr = (pCnt > 0u && plane < pCnt && sGetPBpr)
            ? sGetPBpr(iosurface, plane)
            : (sGetBpr ? sGetBpr(iosurface) : 0u);
        *outBytesPerRow = (uint32_t)bpr;
    }
    if (outAllocSize)
        *outAllocSize = remSz;
    return base;
}

void
KvmIOSurfaceUnlock(void *iosurface, BOOL readOnly)
{
    if (!iosurface)
        return;
    if (sTransportOps && sTransportOps->iosurfaceUnlock) {
        sTransportOps->iosurfaceUnlock(sTransportOps->ctx, iosurface, readOnly);
        return;
    }
    if (KvmIOSurfaceIsKidoABI(iosurface))
        return;

    static kvm_iosurf_lock_fn sUnlock = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceUnlock");
        memcpy(&sUnlock, &p, sizeof(p));
    });
    if (sUnlock)
        sUnlock(iosurface, readOnly ? 1u : 0u, NULL);
}

uint32_t
KvmIOSurfaceGetSeed(void *iosurface)
{
    if (!iosurface)
        return 0u;
    if (sTransportOps)
        return sTransportOps->iosurfaceGetSeed
            ? sTransportOps->iosurfaceGetSeed(sTransportOps->ctx, iosurface)
            : 0u;
    if (KvmIOSurfaceIsKidoABI(iosurface))
        return 0u;

    static kvm_iosurf_u32_fn sGetSeed = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceGetSeed");
        memcpy(&sGetSeed, &p, sizeof(p));
    });
    return sGetSeed ? sGetSeed(iosurface) : 0u;
}

BOOL
KvmIOSurfaceLookupSyncedSeed(void *iosurface, NSUInteger plane, uint32_t *outSeed)
{
    if (!iosurface || !outSeed)
        return NO;
    if (sTransportOps)
        return sTransportOps->iosurfaceLookupSyncedSeed
            ? sTransportOps->iosurfaceLookupSyncedSeed(sTransportOps->ctx, iosurface, plane, outSeed)
            : NO;
    if (KvmIOSurfaceIsKidoABI(iosurface))
        return NO;

    CFStringRef key = KvmIOSurfaceSeedKeyForPlane(plane);
    if (!key)
        return NO;

    static kvm_iosurf_copy_val_fn sCopyVal = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceCopyValue");
        memcpy(&sCopyVal, &p, sizeof(p));
    });
    if (!sCopyVal)
        return NO;

    CFTypeRef val = sCopyVal(iosurface, key);
    if (!val)
        return NO;
    BOOL ok = NO;
    if (CFGetTypeID(val) == CFDataGetTypeID() &&
        CFDataGetLength((CFDataRef)val) == (CFIndex)sizeof(uint32_t)) {
        uint8_t raw[4];
        CFDataGetBytes((CFDataRef)val, CFRangeMake(0, (CFIndex)sizeof(raw)), raw);
        uint32_t s = (uint32_t)raw[0] | ((uint32_t)raw[1] << 8) |
                     ((uint32_t)raw[2] << 16) | ((uint32_t)raw[3] << 24);
        *outSeed = s;
        ok = YES;
    }
    CFRelease(val);
    return ok;
}

BOOL
KvmIOSurfaceStoreSyncedSeed(void *iosurface, NSUInteger plane, uint32_t seed)
{
    if (!iosurface)
        return NO;
    if (sTransportOps)
        return sTransportOps->iosurfaceStoreSyncedSeed
            ? sTransportOps->iosurfaceStoreSyncedSeed(sTransportOps->ctx, iosurface, plane, seed)
            : NO;
    if (KvmIOSurfaceIsKidoABI(iosurface))
        return NO;

    CFStringRef key = KvmIOSurfaceSeedKeyForPlane(plane);
    if (!key)
        return NO;

    static kvm_iosurf_set_val_fn sSetVal = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceSetValue");
        memcpy(&sSetVal, &p, sizeof(p));
    });
    if (!sSetVal)
        return NO;

    uint8_t raw[4];
    raw[0] = (uint8_t)(seed & 0xFFu);
    raw[1] = (uint8_t)((seed >> 8) & 0xFFu);
    raw[2] = (uint8_t)((seed >> 16) & 0xFFu);
    raw[3] = (uint8_t)((seed >> 24) & 0xFFu);
    CFDataRef data = CFDataCreate(kCFAllocatorDefault, raw, (CFIndex)sizeof(raw));
    if (!data)
        return NO;
    sSetVal(iosurface, key, data);
    CFRelease(data);
    return YES;
}

static int
KvmClassifyIOSurfaceName(const char *s)
{
    if (!s)
        return 0;
    if (strncmp(s, "QuartzCore", 10) == 0 ||
        strncmp(s, "CoreAnimation", 13) == 0 ||
        strncmp(s, "CAMetalLayer", 12) == 0 ||
        strncmp(s, "SkyLight", 8) == 0) {
        return -1;
    }
    if (strncmp(s, "RenderBox", 9) == 0 ||
        strncmp(s, "CoreImage", 9) == 0 ||
        strncmp(s, "IconServices", 12) == 0 ||
        strncmp(s, "CGImage", 7) == 0 ||
        strncmp(s, "CIImage", 7) == 0 ||
        strncmp(s, "CMPhoto", 7) == 0 ||
        strncmp(s, "VideoToolbox", 12) == 0 ||
        strncmp(s, "ImageIO", 7) == 0 ||
        strncmp(s, "AppleJPEG", 9) == 0) {
        return 1;
    }
    return 0;
}

BOOL
KvmIOSurfaceNeedsCPUReadback(void *iosurface)
{
    if (!iosurface)
        return NO;
    if (sTransportOps)
        return sTransportOps->iosurfaceNeedsCPUReadback
            ? sTransportOps->iosurfaceNeedsCPUReadback(sTransportOps->ctx, iosurface)
            : NO;
    if (KvmIOSurfaceIsKidoABI(iosurface))
        return NO;

    const char *prog = getprogname();
    if (prog && strcmp(prog, "WindowServer") == 0)
        return NO;

    static kvm_iosurf_copy_val_fn sCopyVal = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceCopyValue");
        memcpy(&sCopyVal, &p, sizeof(p));
    });
    if (!sCopyVal)
        return NO;

    /* Displayable surfaces (CAMetalLayer, QuartzCore, SkyLight) stay 100% GPU zero-copy. */
    int cpNameClass = 0;
    CFTypeRef cp = sCopyVal(iosurface, CFSTR("CreationProperties"));
    if (cp) {
        BOOL isDisp = NO;
        id cpObj = KVM_BRIDGE(id, cp);
        if ([cpObj isKindOfClass:[NSDictionary class]]) {
            id dval = [(NSDictionary *)cpObj objectForKey:@"IsDisplayable"];
            if (dval && [dval respondsToSelector:@selector(boolValue)] && [dval boolValue])
                isDisp = YES;
            id cpName = [(NSDictionary *)cpObj objectForKey:@"IOSurfaceName"];
            if (cpName && [cpName isKindOfClass:[NSString class]])
                cpNameClass = KvmClassifyIOSurfaceName([(NSString *)cpName UTF8String]);
        }
        CFRelease(cp);
        if (isDisp)
            return NO;
    }

    CFTypeRef name = sCopyVal(iosurface, CFSTR("IOSurfaceName"));
    if (name) {
        int nameClass = 0;
        id nameObj = KVM_BRIDGE(id, name);
        if ([nameObj isKindOfClass:[NSString class]])
            nameClass = KvmClassifyIOSurfaceName([(NSString *)nameObj UTF8String]);
        CFRelease(name);
        if (nameClass < 0)
            return NO;
        if (nameClass > 0)
            return YES;
    }
    if (cpNameClass < 0)
        return NO;
    if (cpNameClass > 0)
        return YES;

    if (prog && (strcmp(prog, "iconservicesagent") == 0 || strcmp(prog, "iconservicesd") == 0))
        return YES;

    return NO;
}

static CFStringRef
KvmIOSurfaceSyncStateKeyForPlane(NSUInteger plane)
{
    switch (plane) {
    case 0: return CFSTR("KidoIOSurfaceSyncState");
    case 1: return CFSTR("KidoIOSurfaceSyncStateP1");
    case 2: return CFSTR("KidoIOSurfaceSyncStateP2");
    case 3: return CFSTR("KidoIOSurfaceSyncStateP3");
    default: return NULL;
    }
}

size_t
KvmIOSurfaceGetPlaneCount(void *iosurface)
{
    if (!iosurface)
        return 0u;
    if (sTransportOps) {
        return sTransportOps->iosurfaceGetPlaneCount
            ? sTransportOps->iosurfaceGetPlaneCount(sTransportOps->ctx, iosurface)
            : 0u;
    }
    if (KvmIOSurfaceIsKidoABI(iosurface))
        return 0u;

    static kvm_iosurf_size_fn sGetPlaneCnt = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceGetPlaneCount");
        memcpy(&sGetPlaneCnt, &p, sizeof(p));
    });
    return sGetPlaneCnt ? sGetPlaneCnt(iosurface) : 0u;
}

BOOL
KvmIOSurfaceLookupSyncState(void *iosurface, NSUInteger plane, KvmIOSurfaceSyncState *outState)
{
    if (!iosurface || !outState)
        return NO;
    memset(outState, 0, sizeof(*outState));
    if (sTransportOps) {
        return sTransportOps->iosurfaceLookupSyncState
            ? sTransportOps->iosurfaceLookupSyncState(sTransportOps->ctx, iosurface, plane, outState)
            : NO;
    }
    if (KvmIOSurfaceIsKidoABI(iosurface))
        return NO;

    CFStringRef key = KvmIOSurfaceSyncStateKeyForPlane(plane);
    if (!key)
        return NO;

    static kvm_iosurf_copy_val_fn sCopyVal = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceCopyValue");
        memcpy(&sCopyVal, &p, sizeof(p));
    });
    if (!sCopyVal)
        return NO;

    CFTypeRef val = sCopyVal(iosurface, key);
    if (!val)
        return NO;
    BOOL ok = NO;
    if (CFGetTypeID(val) == CFDataGetTypeID() && CFDataGetLength((CFDataRef)val) == 16) {
        uint8_t raw[16];
        CFDataGetBytes((CFDataRef)val, CFRangeMake(0, 16), raw);
        uint32_t ver = (uint32_t)raw[0] | ((uint32_t)raw[1] << 8) |
                       ((uint32_t)raw[2] << 16) | ((uint32_t)raw[3] << 24);
        if (ver == KVM_IOSURF_SYNC_VERSION) {
            uint32_t fl = (uint32_t)raw[4] | ((uint32_t)raw[5] << 8) |
                          ((uint32_t)raw[6] << 16) | ((uint32_t)raw[7] << 24);
            uint64_t h = 0ULL;
            for (int i = 0; i < 8; i++)
                h |= ((uint64_t)raw[8 + i]) << (i * 8);
            outState->version = ver;
            outState->flags = fl;
            outState->contentHash = h;
            ok = YES;
        }
    }
    CFRelease(val);
    return ok;
}

BOOL
KvmIOSurfaceStoreSyncState(void *iosurface, NSUInteger plane, const KvmIOSurfaceSyncState *state)
{
    if (!iosurface || !state)
        return NO;
    if (sTransportOps) {
        return sTransportOps->iosurfaceStoreSyncState
            ? sTransportOps->iosurfaceStoreSyncState(sTransportOps->ctx, iosurface, plane, state)
            : NO;
    }
    if (KvmIOSurfaceIsKidoABI(iosurface))
        return NO;

    CFStringRef key = KvmIOSurfaceSyncStateKeyForPlane(plane);
    if (!key)
        return NO;

    static kvm_iosurf_set_val_fn sSetVal = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceSetValue");
        memcpy(&sSetVal, &p, sizeof(p));
    });
    if (!sSetVal)
        return NO;

    uint8_t raw[16];
    raw[0] = (uint8_t)(state->version & 0xFFu);
    raw[1] = (uint8_t)((state->version >> 8) & 0xFFu);
    raw[2] = (uint8_t)((state->version >> 16) & 0xFFu);
    raw[3] = (uint8_t)((state->version >> 24) & 0xFFu);
    raw[4] = (uint8_t)(state->flags & 0xFFu);
    raw[5] = (uint8_t)((state->flags >> 8) & 0xFFu);
    raw[6] = (uint8_t)((state->flags >> 16) & 0xFFu);
    raw[7] = (uint8_t)((state->flags >> 24) & 0xFFu);
    for (int i = 0; i < 8; i++)
        raw[8 + i] = (uint8_t)((state->contentHash >> (i * 8)) & 0xFFu);

    CFDataRef data = CFDataCreate(kCFAllocatorDefault, raw, 16);
    if (!data)
        return NO;
    sSetVal(iosurface, key, data);
    CFRelease(data);
    return YES;
}

static BOOL
KvmNameMatchesDMACandidate(const char *s)
{
    if (!s)
        return NO;
    return (strncmp(s, "VideoToolbox", 12) == 0 ||
            strncmp(s, "CMPhoto", 7) == 0 ||
            strncmp(s, "AppleJPEG", 9) == 0 ||
            strncmp(s, "ImageIO", 7) == 0 ||
            strncmp(s, "CoreVideo", 9) == 0);
}

BOOL
KvmIOSurfaceIsDisplayable(void *iosurface)
{
    if (!iosurface)
        return NO;
    if (sTransportOps) {
        return sTransportOps->iosurfaceIsDisplayable
            ? sTransportOps->iosurfaceIsDisplayable(sTransportOps->ctx, iosurface)
            : NO;
    }
    if (KvmIOSurfaceIsKidoABI(iosurface))
        return NO;

    static kvm_iosurf_copy_val_fn sCopyVal = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceCopyValue");
        memcpy(&sCopyVal, &p, sizeof(p));
    });
    if (!sCopyVal)
        return NO;

    BOOL isDisp = NO;
    CFTypeRef cp = sCopyVal(iosurface, CFSTR("CreationProperties"));
    if (cp) {
        id cpObj = KVM_BRIDGE(id, cp);
        if ([cpObj isKindOfClass:[NSDictionary class]]) {
            id dval = [(NSDictionary *)cpObj objectForKey:@"IsDisplayable"];
            if (dval && [dval respondsToSelector:@selector(boolValue)] && [dval boolValue])
                isDisp = YES;
            id cpName = [(NSDictionary *)cpObj objectForKey:@"IOSurfaceName"];
            if (!isDisp && cpName && [cpName isKindOfClass:[NSString class]] &&
                KvmClassifyIOSurfaceName([(NSString *)cpName UTF8String]) < 0) {
                isDisp = YES;
            }
        }
        CFRelease(cp);
    }
    if (isDisp)
        return YES;

    CFTypeRef name = sCopyVal(iosurface, CFSTR("IOSurfaceName"));
    if (name) {
        id nameObj = KVM_BRIDGE(id, name);
        if ([nameObj isKindOfClass:[NSString class]] &&
            KvmClassifyIOSurfaceName([(NSString *)nameObj UTF8String]) < 0) {
            isDisp = YES;
        }
        CFRelease(name);
    }
    return isDisp;
}

BOOL
KvmIOSurfaceIsDMACandidateName(void *iosurface)
{
    if (!iosurface)
        return NO;
    if (sTransportOps) {
        return sTransportOps->iosurfaceIsDMACandidateName
            ? sTransportOps->iosurfaceIsDMACandidateName(sTransportOps->ctx, iosurface)
            : NO;
    }
    if (KvmIOSurfaceIsKidoABI(iosurface))
        return NO;

    static kvm_iosurf_copy_val_fn sCopyVal = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "IOSurfaceCopyValue");
        memcpy(&sCopyVal, &p, sizeof(p));
    });
    if (!sCopyVal)
        return NO;

    BOOL match = NO;
    CFTypeRef name = sCopyVal(iosurface, CFSTR("IOSurfaceName"));
    if (name) {
        id nameObj = KVM_BRIDGE(id, name);
        if ([nameObj isKindOfClass:[NSString class]] &&
            KvmNameMatchesDMACandidate([(NSString *)nameObj UTF8String])) {
            match = YES;
        }
        CFRelease(name);
    }
    if (match)
        return YES;

    CFTypeRef cp = sCopyVal(iosurface, CFSTR("CreationProperties"));
    if (cp) {
        id cpObj = KVM_BRIDGE(id, cp);
        if ([cpObj isKindOfClass:[NSDictionary class]]) {
            id cpName = [(NSDictionary *)cpObj objectForKey:@"IOSurfaceName"];
            if (cpName && [cpName isKindOfClass:[NSString class]] &&
                KvmNameMatchesDMACandidate([(NSString *)cpName UTF8String])) {
                match = YES;
            }
        }
        CFRelease(cp);
    }
    return match;
}

BOOL
KvmFourCCIsYUV(uint32_t fourcc)
{
    switch (fourcc) {
    case 0x34323076u: /* '420v' */
    case 0x34323066u: /* '420f' */
    case 0x34323276u: /* '422v' */
    case 0x34323266u: /* '422f' */
    case 0x34343476u: /* '444v' */
    case 0x34343466u: /* '444f' */
    case 0x78343230u: /* 'x420' */
    case 0x78663230u: /* 'xf20' */
    case 0x78343232u: /* 'x422' */
    case 0x78663232u: /* 'xf22' */
    case 0x78343434u: /* 'x444' */
    case 0x78663434u: /* 'xf44' */
    case 0x32767579u: /* '2vuy' */
    case 0x79757673u: /* 'yuvs' */
    case 0x79343230u: /* 'y420' */
    case 0x61327679u: /* 'a2vy' */
    case 0x70343230u: /* 'p420' */
    case 0x26343230u: /* '&420' */
    case 0x26343266u: /* '&42f' */
    case 0x26783230u: /* '&x20' */
    case 0x26786630u: /* '&xf0' */
        return YES;
    default:
        return NO;
    }
}

BOOL
KvmIOSurfaceShouldCheckDMAContent(void *iosurface, NSUInteger plane,
                                  uint32_t fourcc, uint32_t rawUsage,
                                  BOOL isInitialExport)
{
    if (!iosurface || KvmIOSurfaceIsKidoABI(iosurface))
        return NO;
    /* Planar and YCbCr IOSurfaces are the primary output targets of paravirtualized
     * video/HEIC decoders that DMA into guest RAM without incrementing IOSurfaceGetSeed. */
    if (plane > 0u || KvmIOSurfaceGetPlaneCount(iosurface) >= 2u || KvmFourCCIsYUV(fourcc))
        return YES;
    if (KvmIOSurfaceIsDisplayable(iosurface))
        return NO;
    if (KvmIOSurfaceIsDMACandidateName(iosurface))
        return YES;
    if (isInitialExport) {
        /* First-ever Metal wrapper of a non-displayable surface requested strictly read-only
         * (no ShaderWrite, no RenderTarget): data must originate from CPU or external DMA. */
        if (rawUsage != 0u && (rawUsage & (0x2u | 0x4u)) == 0u)
            return YES;
    } else {
        /* Preserve DMA content tracking across processes whenever a valid sync record
         * already exists so every wrapper keeps GPU_WRITTEN and content-hash coherent. */
        KvmIOSurfaceSyncState st;
        if (KvmIOSurfaceLookupSyncState(iosurface, plane, &st)) {
            return YES;
        }
    }
    return NO;
}

/* --- KidoVirtioMTLDevice (KidoVirtioMTLTransport) --- */

@implementation KidoVirtioMTLDevice (KidoVirtioMTLTransport)

- (kern_return_t)kidoRPC:(struct kmtl_req_hdr *)req
                   inBuf:(const void *)inBuf
                   inLen:(uint32_t)inLen
                    resp:(struct kmtl_resp_hdr *)resp
                  outBuf:(void *)outBuf
                  outCap:(uint32_t)outCap
{
    if (!req || !resp || _connect == MACH_PORT_NULL)
        return kIOReturnNotOpen;

    struct kmtl_uc_call call;
    memset(&call, 0, sizeof(call));
    call.req = *req;
    call.req.magic = KMTL_MAGIC;
    call.req.version = KMTL_PROTO_VERSION;
    call.in_ptr = (uint64_t)(uintptr_t)inBuf;
    call.in_len = inLen;
    call.out_ptr = (uint64_t)(uintptr_t)outBuf;
    call.out_cap = outCap;

    if (sTransportOps && sTransportOps->rpc) {
        kern_return_t kr = sTransportOps->rpc(sTransportOps->ctx, _connect, &call, resp);
        if (kr == kIOReturnNotAttached || kr == kIOReturnNoDevice || kr == kIOReturnNotOpen ||
            (kr == KERN_SUCCESS && resp->status == KMTL_ERR_DEV_REMOVED)) {
            [self kidoMarkDeviceRemoved];
        }
        return kr;
    }

    size_t respSize = sizeof(*resp);
    kern_return_t kr = IOConnectCallStructMethod(_connect, KMTL_UC_SELECTOR_RPC,
                                                 &call, sizeof(call),
                                                 resp, &respSize);
    if (kr == kIOReturnNotAttached || kr == kIOReturnNoDevice || kr == kIOReturnNotOpen) {
        [self kidoMarkDeviceRemoved];
        return kr;
    }
    if (kr != KERN_SUCCESS || respSize < sizeof(*resp))
        return (kr != KERN_SUCCESS) ? kr : kIOReturnIOError;
    if (resp->status == KMTL_ERR_DEV_REMOVED)
        [self kidoMarkDeviceRemoved];
    return KERN_SUCCESS;
}

- (kern_return_t)kidoMapBuffer:(uint64_t)handle outAddr:(void **)outAddr outSize:(size_t *)outSize
{
    if (_connect == MACH_PORT_NULL || handle == 0 || !outAddr || !outSize)
        return kIOReturnBadArgument;

    if (sTransportOps && sTransportOps->mapBuffer)
        return sTransportOps->mapBuffer(sTransportOps->ctx, _connect, handle, outAddr, outSize);

    uint64_t inScalar = handle;
    uint64_t outScalars[2] = { 0, 0 };
    uint32_t outCount = 2;
    /* Prefer selector 8 (allowlisted by arm64 IOAccelerator sandbox message filter), falling back to 1. */
    static uint32_t sMapSelector = KMTL_UC_SELECTOR_MAP_BUFFER_FILTERED;
    uint32_t sel = __atomic_load_n(&sMapSelector, __ATOMIC_RELAXED);
    kern_return_t kr = IOConnectCallScalarMethod(_connect, sel,
                                                 &inScalar, 1, outScalars, &outCount);
    if (kr == kIOReturnUnsupported && sel == KMTL_UC_SELECTOR_MAP_BUFFER_FILTERED) {
        __atomic_store_n(&sMapSelector, KMTL_UC_SELECTOR_MAP_BUFFER, __ATOMIC_RELAXED);
        outCount = 2;
        kr = IOConnectCallScalarMethod(_connect, KMTL_UC_SELECTOR_MAP_BUFFER,
                                       &inScalar, 1, outScalars, &outCount);
    }
    if (kr != KERN_SUCCESS || outCount < 2)
        return (kr != KERN_SUCCESS) ? kr : kIOReturnVMError;
    *outAddr = (void *)(uintptr_t)outScalars[0];
    *outSize = (size_t)outScalars[1];
    return KERN_SUCCESS;
}

- (void)kidoUnmapBuffer:(uint64_t)handle
{
    if (_connect == MACH_PORT_NULL || handle == 0)
        return;
    if (sTransportOps && sTransportOps->unmapBuffer) {
        sTransportOps->unmapBuffer(sTransportOps->ctx, _connect, handle);
        return;
    }
    uint64_t inScalar = handle;
    IOConnectCallScalarMethod(_connect, KMTL_UC_SELECTOR_UNMAP_BUFFER, &inScalar, 1, NULL, NULL);
}

- (kern_return_t)kidoMarkIOSurfaceDirty:(const struct kmtl_iosurface_dirty_req *)req
                             outNewSeed:(uint32_t *)outNewSeed
                                 outGen:(uint64_t *)outGen
{
    if (_connect == MACH_PORT_NULL || !req)
        return kIOReturnNotOpen;
    return KvmTransportMarkIOSurfaceDirty(_connect, req, outNewSeed, outGen);
}

- (BOOL)kidoQueryGLSurface:(uint32_t)surfaceID
                  outWidth:(uint32_t *)outWidth
                 outHeight:(uint32_t *)outHeight
                   outMode:(uint32_t *)outMode
{
    if (outWidth) *outWidth = 0u;
    if (outHeight) *outHeight = 0u;
    if (outMode) *outMode = 0u;
    if (_connect == MACH_PORT_NULL || surfaceID == 0u)
        return NO;
    if (sTransportOps && sTransportOps->glSurfaceQuery) {
        return sTransportOps->glSurfaceQuery(sTransportOps->ctx, _connect, surfaceID,
                                             outWidth, outHeight, outMode);
    }
    if (sTransportOps)
        return NO;

    uint64_t inScalars[2] = { KMTL_GL_SURF_OP_QUERY, (uint64_t)surfaceID };
    uint64_t outScalars[4] = { 0, 0, 0, 0 };
    uint32_t outCount = 4u;
    kern_return_t kr = IOConnectCallScalarMethod(_connect, KMTL_UC_SELECTOR_GL_SURFACE_OP,
                                                 inScalars, 2u, outScalars, &outCount);
    if (kr != KERN_SUCCESS || outCount < 4u || outScalars[3] == 0u)
        return NO;
    if (outWidth) *outWidth = (uint32_t)outScalars[0];
    if (outHeight) *outHeight = (uint32_t)outScalars[1];
    if (outMode) *outMode = (uint32_t)outScalars[2];
    return YES;
}

- (BOOL)kidoBindGLSurface:(uint32_t)surfaceID
                    index:(uint32_t)index
              iosurfaceID:(uint32_t)iosurfaceID
{
    if (_connect == MACH_PORT_NULL || surfaceID == 0u || iosurfaceID == 0u)
        return NO;
    if (sTransportOps && sTransportOps->glSurfaceBindIOSurface) {
        return sTransportOps->glSurfaceBindIOSurface(sTransportOps->ctx, _connect,
                                                     surfaceID, index, iosurfaceID);
    }
    if (sTransportOps)
        return NO;

    uint64_t inScalars[4] = {
        KMTL_GL_SURF_OP_BIND_IOSURFACE,
        (uint64_t)surfaceID,
        (uint64_t)index,
        (uint64_t)iosurfaceID,
    };
    uint64_t outScalar = 0u;
    uint32_t outCount = 1u;
    kern_return_t kr = IOConnectCallScalarMethod(_connect, KMTL_UC_SELECTOR_GL_SURFACE_OP,
                                                 inScalars, 4u, &outScalar, &outCount);
    return (kr == KERN_SUCCESS && outCount >= 1u && outScalar != 0u);
}

- (void)kidoClearGLSurface:(uint32_t)surfaceID
{
    if (_connect == MACH_PORT_NULL || surfaceID == 0u)
        return;
    if (sTransportOps && sTransportOps->glSurfaceClear) {
        sTransportOps->glSurfaceClear(sTransportOps->ctx, _connect, surfaceID);
        return;
    }
    if (sTransportOps)
        return;

    uint64_t inScalars[2] = { KMTL_GL_SURF_OP_CLEAR, (uint64_t)surfaceID };
    IOConnectCallScalarMethod(_connect, KMTL_UC_SELECTOR_GL_SURFACE_OP,
                              inScalars, 2u, NULL, NULL);
}

- (kern_return_t)kidoCreateGuestBuffer:(const struct kmtl_uc_create_guest_buf_req *)req
                                  resp:(struct kmtl_resp_hdr *)resp
                         outGPUAddress:(uint64_t *)outGPUAddress
{
    if (outGPUAddress)
        *outGPUAddress = 0ULL;
    if (_connect == MACH_PORT_NULL || !req || !resp)
        return kIOReturnNotOpen;
    struct kmtl_gpu_address_resp vaResp;
    memset(&vaResp, 0, sizeof(vaResp));
    kern_return_t kr = KvmTransportCreateGuestBufferWithVA(_connect, req, resp,
                                                           outGPUAddress ? &vaResp : NULL);
    if (kr == KERN_SUCCESS && outGPUAddress && vaResp.guest_va != 0ULL)
        *outGPUAddress = vaResp.guest_va;
    return kr;
}

- (kern_return_t)kidoCreateGuestBuffer:(const struct kmtl_uc_create_guest_buf_req *)req
                                  resp:(struct kmtl_resp_hdr *)resp
{
    return [self kidoCreateGuestBuffer:req resp:resp outGPUAddress:NULL];
}

- (struct kmtl_queue_completion *)kidoCompletionSlotForQueueIndex:(uint32_t)slotIndex
{
    /* Host returns 1-based slot IDs (0 = no completion slot). */
    if (!_completionBase || slotIndex == 0u || slotIndex > _completionSlots)
        return NULL;
    size_t offset = (size_t)(slotIndex - 1u) * KMTL_COMPLETION_SLOT_SIZE;
    if (offset + sizeof(struct kmtl_queue_completion) > _completionSize)
        return NULL;
    return (struct kmtl_queue_completion *)((uint8_t *)_completionBase + offset);
}

- (NSError *)kidoErrorWithCode:(NSInteger)code message:(const char *)msg
{
    NSString *desc = [NSString stringWithUTF8String:(msg ? msg : "KidoVirtioMetal error")];
    NSDictionary *info = [NSDictionary dictionaryWithObject:desc forKey:NSLocalizedDescriptionKey];
    return [NSError errorWithDomain:@"MTLLibraryErrorDomain" code:code userInfo:info];
}

@end
