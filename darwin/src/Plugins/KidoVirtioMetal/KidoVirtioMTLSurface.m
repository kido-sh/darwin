/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMTLSurface.h"
#import "KidoVirtioMTLTexture.h"
#import "KidoVirtioMTLTransport.h"
#include <string.h>

@interface NSObject (KidoVirtioMTLSurfaceSPI)
- (NSUInteger)textureType;
- (NSUInteger)pixelFormat;
- (NSUInteger)width;
- (NSUInteger)height;
- (NSUInteger)mipmapLevelCount;
- (NSUInteger)sampleCount;
- (NSUInteger)resourceOptions;
- (NSUInteger)storageMode;
- (NSUInteger)usage;
@end

/* --- KidoVirtioMTLDrawable --- */

@implementation KidoVirtioMTLDrawable

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
                 surfaceHandle:(uint64_t)surfaceHandle
                    drawableID:(uint64_t)drawableID
                       texture:(KidoVirtioMTLTexture *)texture
{
    self = [super init];
    if (!self)
        return nil;
    _device = KVM_RETAIN(device);
    _surfaceHandle = surfaceHandle;
    _drawableID = drawableID;
    _texture = KVM_RETAIN(texture);
    _presented = NO;
    return self;
}

- (void)dealloc
{
    KVM_RELEASE(_texture);
    KVM_RELEASE(_device);
    KVM_SUPER_DEALLOC();
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLDrawable") == 0 || strcmp(pn, "CAMetalDrawable") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (id)texture { return _texture; }
- (NSUInteger)drawableID { return (NSUInteger)_drawableID; }
- (uint64_t)kidoSurfaceHandle { return _surfaceHandle; }

- (void)kidoPresentWithFlags:(uint32_t)flags targetTimeNs:(uint64_t)targetNs minDurationNs:(uint64_t)minDurNs
{
    if (_presented || !_device || _surfaceHandle == 0 || _drawableID == 0)
        return;
    _presented = YES;

    struct kmtl_present_req preq;
    memset(&preq, 0, sizeof(preq));
    preq.drawable_id = _drawableID;
    preq.flags = flags;
    preq.target_time_ns = targetNs;
    preq.min_duration_ns = minDurNs;

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_PRESENT_DRAWABLE;
    req.handle = _surfaceHandle;

    [_device kidoRPC:&req inBuf:&preq inLen:(uint32_t)sizeof(preq) resp:&resp outBuf:NULL outCap:0];
}

- (void)present
{
    [self kidoPresentWithFlags:0u targetTimeNs:0u minDurationNs:0u];
}

- (void)presentAtTime:(double)presentationTime
{
    uint64_t ns = presentationTime > 0.0 ? (uint64_t)(presentationTime * 1e9) : 0ULL;
    [self kidoPresentWithFlags:KMTL_PRESENT_FLAG_AT_TIME targetTimeNs:ns minDurationNs:0u];
}

- (void)presentAfterMinimumDuration:(double)duration
{
    uint64_t ns = duration > 0.0 ? (uint64_t)(duration * 1e9) : 0ULL;
    [self kidoPresentWithFlags:KMTL_PRESENT_FLAG_AFTER_MIN_DUR targetTimeNs:0u minDurationNs:ns];
}

@end

/* --- KidoVirtioMTLDevice (KidoVirtioMTLSurface) --- */

typedef enum KidoIOSurfaceImportStatus {
    KidoIOSurfaceImportNone = 0,
    KidoIOSurfaceImportMatched = 1,
    KidoIOSurfaceImportDimMismatch = 2,
    KidoIOSurfaceImportFatalError = 3,
} KidoIOSurfaceImportStatus;

@implementation KidoVirtioMTLDevice (KidoVirtioMTLSurface)

- (void)kidoDestroyTextureHandle:(uint64_t)handle
{
    if (handle == 0)
        return;
    struct kmtl_req_hdr dreq;
    struct kmtl_resp_hdr dresp;
    memset(&dreq, 0, sizeof(dreq));
    memset(&dresp, 0, sizeof(dresp));
    dreq.opcode = KMTL_OP_DESTROY_TEXTURE;
    dreq.handle = handle;
    [self kidoRPC:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
}

- (id)kidoTryImportIOSurfaceTexture:(id)descriptor
                          iosurface:(void *)iosurface
                              plane:(NSUInteger)plane
                              surfW:(uint32_t)surfW
                              surfH:(uint32_t)surfH
                            surfBpr:(uint32_t)surfBpr
                         surfFourCC:(uint32_t)surfFourCC
                          outStatus:(KidoIOSurfaceImportStatus *)outStatus NS_RETURNS_RETAINED
{
    if (outStatus)
        *outStatus = KidoIOSurfaceImportNone;
    if (![self kidoSupportsIOSurface])
        return nil;

    uint8_t existingToken[KMTL_IOSURFACE_TOKEN_LEN];
    memset(existingToken, 0, sizeof(existingToken));
    if (!KvmIOSurfaceLookupToken(iosurface, plane, existingToken))
        return nil;

    uint32_t reqUsage = (uint32_t)KvmGetUInt(descriptor, @selector(usage), 0);
    struct kmtl_iosurface_import_req ireq;
    memset(&ireq, 0, sizeof(ireq));
    memcpy(ireq.token, existingToken, KMTL_IOSURFACE_TOKEN_LEN);
    ireq.usage_override = reqUsage;

    struct kmtl_iosurface_info info;
    memset(&info, 0, sizeof(info));

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_IMPORT_IOSURFACE;

    kern_return_t kr = [self kidoRPC:&req
                               inBuf:&ireq
                               inLen:(uint32_t)sizeof(ireq)
                                resp:&resp
                              outBuf:&info
                              outCap:(uint32_t)sizeof(info)];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0) {
        if (resp.status != KMTL_ERR_UNSUPP &&
            resp.status != KMTL_ERR_INVALID_HANDLE &&
            resp.status != KMTL_ERR_NOENT) {
            if (outStatus)
                *outStatus = KidoIOSurfaceImportFatalError;
        }
        return nil;
    }

    uint32_t reqW = (uint32_t)KvmGetUInt(descriptor, @selector(width), 0);
    uint32_t reqH = (uint32_t)KvmGetUInt(descriptor, @selector(height), 0);
    BOOL dimMismatch = ((reqW != 0u && info.width != 0u && reqW != info.width) ||
                        (reqH != 0u && info.height != 0u && reqH != info.height));
    if (dimMismatch) {
        /* Pooled IOSurfaces (e.g. CoreImage scratch surfaces) can be wrapped at
         * sub-rect dimensions. Destroy the mismatched import handle and signal the
         * caller to create a local non-exported texture without overwriting the
         * surface's stored full-size token. */
        [self kidoDestroyTextureHandle:resp.handle];
        if (outStatus)
            *outStatus = KidoIOSurfaceImportDimMismatch;
        return nil;
    }

    NSUInteger reqPF = KvmGetUInt(descriptor, @selector(pixelFormat), 0);
    MTLTextureSwizzleChannels reqSw = KvmGetSwizzle(descriptor);

    struct kmtl_texture_desc td;
    memset(&td, 0, sizeof(td));
    td.texture_type = info.texture_type ? info.texture_type : MTLTextureType2D;
    td.pixel_format = info.pixel_format ? info.pixel_format : (uint32_t)(reqPF ? reqPF : 80u);
    td.width = info.width > 0 ? info.width : (reqW ? reqW : (surfW ? surfW : 1u));
    td.height = info.height > 0 ? info.height : (reqH ? reqH : (surfH ? surfH : 1u));
    td.depth = 1u;
    td.mipmap_level_count = 1u;
    td.sample_count = 1u;
    td.array_length = 1u;
    td.storage_mode = info.storage_mode;
    td.usage = reqUsage ? reqUsage : (info.usage ? info.usage : 1u);

    KidoVirtioMTLTexture *tex = [[KidoVirtioMTLTexture alloc] initWithDevice:self
                                                                      handle:resp.handle
                                                               allocatedSize:resp.arg0
                                                                        desc:&td
                                                                      parent:nil];
    if (!tex) {
        [self kidoDestroyTextureHandle:resp.handle];
        if (outStatus)
            *outStatus = KidoIOSurfaceImportFatalError;
        return nil;
    }
    if (!KvmIOSurfaceIsKidoABI(iosurface) && !KidoVirtioMTLGetTransportOps()) {
        CFRetain((CFTypeRef)iosurface);
        tex->_iosurfaceRetained = YES;
    }
    tex->_iosurface = iosurface;
    tex->_iosurfacePlane = plane;
    tex->_iosurfaceBytesPerRow = info.bytes_per_row ? info.bytes_per_row : surfBpr;
    memcpy(tex->_iosurfaceToken, existingToken, KMTL_IOSURFACE_TOKEN_LEN);
    tex->_hasIOSurfaceToken = YES;
    tex->_explicitShaderWrite = ((reqUsage & 0x2u) != 0u);
    tex->_iosurfaceNeedsCPUReadback =
        [self kidoSupportsIOSurfacePageOff] ? NO : KvmIOSurfaceNeedsCPUReadback(iosurface);
    BOOL checkDMA = KvmIOSurfaceShouldCheckDMAContent(iosurface, plane, surfFourCC, reqUsage, NO);
    tex->_iosurfaceCheckDMAContent = checkDMA;
    if (checkDMA) {
        KvmIOSurfaceSyncState st;
        if (KvmIOSurfaceLookupSyncState(iosurface, plane, &st)) {
            tex->_iosurfaceGPUWritten = ((st.flags & KVM_IOSURF_SYNC_GPU_WRITTEN) != 0u);
            tex->_iosurfaceHasSyncedHash = ((st.flags & KVM_IOSURF_SYNC_HAS_HASH) != 0u);
            tex->_iosurfaceSyncedHash = st.contentHash;
        }
    }
    uint32_t syncedSeed = 0u;
    (void)KvmIOSurfaceLookupSyncedSeed(iosurface, plane, &syncedSeed);
    tex->_lastIOSurfaceSeed = syncedSeed;
    tex->_iosurfaceNeedsUpload = NO;
    __atomic_add_fetch(&_allocatedBytes, resp.arg0, __ATOMIC_RELAXED);

    BOOL needView = ((reqPF != 0u && td.pixel_format != 0u && reqPF != td.pixel_format) ||
                     !KvmSwizzleIsIdentity(reqSw));
    if (!needView) {
        if (outStatus)
            *outStatus = KidoIOSurfaceImportMatched;
        return tex;
    }

    NSUInteger viewPF = reqPF ? reqPF : (NSUInteger)td.pixel_format;
    NSRange lv = NSMakeRange(0, tex->_mipmapLevelCount > 0 ? tex->_mipmapLevelCount : 1);
    NSRange sl = NSMakeRange(0, tex->_arrayLength > 0 ? tex->_arrayLength : 1);
    id view = [tex newTextureViewWithPixelFormat:viewPF
                                     textureType:td.texture_type
                                          levels:lv
                                          slices:sl
                                         swizzle:reqSw];
    KVM_RELEASE(tex);
    if (view) {
        if (outStatus)
            *outStatus = KidoIOSurfaceImportMatched;
        return view;
    }

    if (outStatus)
        *outStatus = KidoIOSurfaceImportDimMismatch;
    return nil;
}

- (id)kidoCreateAndExportIOSurfaceTexture:(id)descriptor
                                iosurface:(void *)iosurface
                                    plane:(NSUInteger)plane
                                    surfW:(uint32_t)surfW
                                    surfH:(uint32_t)surfH
                                  surfBpr:(uint32_t)surfBpr
                               surfFourCC:(uint32_t)surfFourCC
                              allowExport:(BOOL)allowExport NS_RETURNS_RETAINED
{
    NSUInteger pf = KvmGetUInt(descriptor, @selector(pixelFormat), 0);
    if (pf == 0 && surfFourCC != 0)
        pf = KidoVirtioMTLFourCCToPixelFormat(surfFourCC);
    const KidoVirtioMTLPixelFormatInfo *fi = KidoVirtioMTLGetPixelFormatInfo(pf);
    if (!fi)
        return nil;

    uint32_t sampleCount = (uint32_t)KvmGetUInt(descriptor, @selector(sampleCount), 1);
    if (sampleCount == 0) sampleCount = 1u;
    uint32_t storageMode = (uint32_t)KvmGetUInt(descriptor, @selector(storageMode), MTLStorageModeShared);
    /*
     * IOSurface-backed textures may receive CPU pixels via replaceRegion: (even when
     * exported with KMTL_FEAT_IOSURFACE for GPU->GPU zero-copy sharing), so keep the
     * host backing Shared.
     */
    uint32_t hostStorageMode = storageMode;
    if (hostStorageMode == MTLStorageModePrivate || hostStorageMode == MTLStorageModeMemoryless) {
        hostStorageMode = MTLStorageModeShared;
    }
    uint32_t rawUsage = (uint32_t)KvmGetUInt(descriptor, @selector(usage), 1);
    uint32_t declaredUsage = KvmNormalizeTextureUsage(rawUsage, fi, hostStorageMode, sampleCount, NO);

    struct kmtl_texture_desc td;
    memset(&td, 0, sizeof(td));
    td.texture_type = (uint32_t)KvmGetUInt(descriptor, @selector(textureType), MTLTextureType2D);
    td.pixel_format = (uint32_t)pf;
    td.width = (uint32_t)KvmGetUInt(descriptor, @selector(width), surfW);
    if (td.width == 0) td.width = surfW;
    td.height = (uint32_t)KvmGetUInt(descriptor, @selector(height), surfH);
    if (td.height == 0) td.height = surfH;
    td.depth = 1u;
    td.mipmap_level_count = (uint32_t)KvmGetUInt(descriptor, @selector(mipmapLevelCount), 1);
    if (td.mipmap_level_count == 0) td.mipmap_level_count = 1u;
    td.sample_count = sampleCount;
    td.array_length = 1u;
    td.resource_options = (uint32_t)KvmGetUInt(descriptor, @selector(resourceOptions), 0);
    td.storage_mode = hostStorageMode;
    td.usage = KvmNormalizeTextureUsage(rawUsage, fi, hostStorageMode, sampleCount, YES);
    if (td.width == 0 || td.height == 0)
        return nil;

    MTLTextureSwizzleChannels sw = KvmGetSwizzle(descriptor);
    if (!KvmSwizzleIsIdentity(sw)) {
        td.flags |= KMTL_TEX_DESC_FLAG_SWIZZLE;
        td.swizzle[0] = sw.red;
        td.swizzle[1] = sw.green;
        td.swizzle[2] = sw.blue;
        td.swizzle[3] = sw.alpha;
    }

    struct kmtl_req_hdr creq;
    struct kmtl_resp_hdr cresp;
    memset(&creq, 0, sizeof(creq));
    memset(&cresp, 0, sizeof(cresp));
    creq.opcode = KMTL_OP_CREATE_TEXTURE;

    kern_return_t kr = [self kidoRPC:&creq inBuf:&td inLen:(uint32_t)sizeof(td) resp:&cresp outBuf:NULL outCap:0];
    if (kr != KERN_SUCCESS || cresp.status != KMTL_OK || cresp.handle == 0)
        return nil;

    /* Attempt zero-copy token export when permitted and KMTL_FEAT_IOSURFACE is advertised. */
    BOOL hasToken = NO;
    uint8_t tokenBuf[KMTL_IOSURFACE_TOKEN_LEN];
    memset(tokenBuf, 0, sizeof(tokenBuf));
    if (allowExport && [self kidoSupportsIOSurface]) {
        struct kmtl_iosurface_info expInfo;
        memset(&expInfo, 0, sizeof(expInfo));
        struct kmtl_req_hdr ereq;
        struct kmtl_resp_hdr eresp;
        memset(&ereq, 0, sizeof(ereq));
        memset(&eresp, 0, sizeof(eresp));
        ereq.opcode = KMTL_OP_EXPORT_IOSURFACE;
        ereq.handle = cresp.handle;

        kr = [self kidoRPC:&ereq
                     inBuf:NULL
                     inLen:0
                      resp:&eresp
                    outBuf:&expInfo
                    outCap:(uint32_t)sizeof(expInfo)];
        if (kr == KERN_SUCCESS && eresp.status == KMTL_OK && eresp.extra_len >= sizeof(expInfo)) {
            if (KvmIOSurfaceStoreToken(iosurface, plane, expInfo.token)) {
                memcpy(tokenBuf, expInfo.token, KMTL_IOSURFACE_TOKEN_LEN);
                hasToken = YES;
            }
        } else if (eresp.status != KMTL_ERR_UNSUPP) {
            [self kidoDestroyTextureHandle:cresp.handle];
            return nil;
        }
    }

    /* Construct texture bound to the IOSurface (zero-copy token or CPU-coherent fallback). */
    KidoVirtioMTLTexture *tex = [[KidoVirtioMTLTexture alloc] initWithDevice:self
                                                                      handle:cresp.handle
                                                               allocatedSize:cresp.arg0
                                                                        desc:&td
                                                                      parent:nil];
    if (!tex) {
        [self kidoDestroyTextureHandle:cresp.handle];
        return nil;
    }
    tex->_storageMode = storageMode;
    tex->_usage = declaredUsage;
    tex->_explicitShaderWrite = ((rawUsage & 0x2u) != 0u);
    if (!KvmIOSurfaceIsKidoABI(iosurface) && !KidoVirtioMTLGetTransportOps()) {
        CFRetain((CFTypeRef)iosurface);
        tex->_iosurfaceRetained = YES;
    }
    tex->_swizzle = sw;
    tex->_iosurface = iosurface;
    tex->_iosurfacePlane = plane;
    tex->_iosurfaceBytesPerRow = surfBpr;
    tex->_iosurfaceNeedsCPUReadback =
        (hasToken && [self kidoSupportsIOSurfacePageOff]) ? NO : KvmIOSurfaceNeedsCPUReadback(iosurface);
    BOOL checkDMA = KvmIOSurfaceShouldCheckDMAContent(iosurface, plane, surfFourCC, rawUsage, YES);
    tex->_iosurfaceCheckDMAContent = checkDMA;
    tex->_iosurfaceGPUWritten = NO;
    tex->_iosurfaceHasSyncedHash = NO;
    tex->_iosurfaceSyncedHash = 0ULL;
    if (hasToken) {
        uint32_t curSeed = KvmIOSurfaceGetSeed(iosurface);
        memcpy(tex->_iosurfaceToken, tokenBuf, KMTL_IOSURFACE_TOKEN_LEN);
        tex->_hasIOSurfaceToken = YES;
        tex->_iosurfaceNeedsUpload = NO;
        if (curSeed != 0u) {
            /* CPU already wrote guest RAM pixels before wrapping: upload once into
             * the shared host texture and record syncedSeed for subsequent 0-copy reuse. */
            tex->_lastIOSurfaceSeed = 0u;
            (void)KvmIOSurfaceStoreSyncedSeed(iosurface, plane, 0u);
            [tex kidoSyncFromIOSurfaceIfNeeded];
        } else if (checkDMA) {
            /* Fresh host texture starts zero-initialized. Record zeroHash so external DMA
             * writes that leave IOSurfaceGetSeed() == 0 upload immediately on wrap or reuse,
             * while truly empty allocations avoid redundant uploads. */
            uint64_t zeroHash = 0ULL;
            if ([tex kidoComputeZeroContentHash:&zeroHash]) {
                tex->_iosurfaceHasSyncedHash = YES;
                tex->_iosurfaceSyncedHash = zeroHash;
                KvmIOSurfaceSyncState zst;
                zst.version = KVM_IOSURF_SYNC_VERSION;
                zst.flags = KVM_IOSURF_SYNC_HAS_HASH;
                zst.contentHash = zeroHash;
                (void)KvmIOSurfaceStoreSyncState(iosurface, plane, &zst);
            }
            tex->_lastIOSurfaceSeed = 0u;
            (void)KvmIOSurfaceStoreSyncedSeed(iosurface, plane, 0u);
            [tex kidoSyncFromIOSurfaceIfNeeded];
        } else {
            tex->_lastIOSurfaceSeed = 0u;
            (void)KvmIOSurfaceStoreSyncedSeed(iosurface, plane, 0u);
        }
    } else {
        tex->_hasIOSurfaceToken = NO;
        tex->_lastIOSurfaceSeed = KvmIOSurfaceGetSeed(iosurface);
        tex->_iosurfaceNeedsUpload = YES;
    }
    __atomic_add_fetch(&_allocatedBytes, cresp.arg0, __ATOMIC_RELAXED);
    return tex;
}

- (id)newTextureWithDescriptor:(id)descriptor iosurface:(void *)iosurface plane:(NSUInteger)plane
{
    if (![self kidoSupportsGraphics] || !descriptor || !iosurface)
        return nil;

    uint32_t surfW = 0, surfH = 0, surfBpr = 0, surfFourCC = 0;
    (void)KvmIOSurfaceGetMetadata(iosurface, plane, &surfW, &surfH, &surfBpr, &surfFourCC);

    KidoIOSurfaceImportStatus status = KidoIOSurfaceImportNone;
    id imported = [self kidoTryImportIOSurfaceTexture:descriptor
                                            iosurface:iosurface
                                                plane:plane
                                                surfW:surfW
                                                surfH:surfH
                                              surfBpr:surfBpr
                                           surfFourCC:surfFourCC
                                            outStatus:&status];
    if (status == KidoIOSurfaceImportMatched)
        return imported;
    if (status == KidoIOSurfaceImportFatalError)
        return nil;

    BOOL allowExport = (status != KidoIOSurfaceImportDimMismatch);
    return [self kidoCreateAndExportIOSurfaceTexture:descriptor
                                           iosurface:iosurface
                                               plane:plane
                                               surfW:surfW
                                               surfH:surfH
                                             surfBpr:surfBpr
                                          surfFourCC:surfFourCC
                                         allowExport:allowExport];
}

- (id)newTextureWithDescriptor:(id)descriptor iosurface:(void *)iosurface plane:(NSUInteger)plane slice:(NSUInteger)slice
{
    if (slice != 0u)
        return nil;
    return [self newTextureWithDescriptor:descriptor iosurface:iosurface plane:plane];
}

- (id)newTextureWithDescriptor:(id)descriptor
                     iosurface:(void *)iosurface
                         plane:(NSUInteger)plane
                         slice:(NSUInteger)slice
                       options:(NSUInteger)options
{
    (void)options;
    return [self newTextureWithDescriptor:descriptor iosurface:iosurface plane:plane slice:slice];
}

- (uint64_t)kidoCreateDisplaySurfaceWidth:(uint32_t)width
                                   height:(uint32_t)height
                              pixelFormat:(uint32_t)pixelFormat
                            drawableCount:(uint32_t)drawableCount
                                    flags:(uint32_t)flags
                                  outInfo:(struct kmtl_surface_info *)outInfo
{
    if (![self kidoSupportsDisplay])
        return 0;

    struct kmtl_surface_desc sd;
    memset(&sd, 0, sizeof(sd));
    sd.width = width;
    sd.height = height;
    sd.pixel_format = pixelFormat ? pixelFormat : 80u;
    sd.drawable_count = drawableCount ? drawableCount : 3u;
    sd.flags = flags;

    struct kmtl_surface_info info;
    memset(&info, 0, sizeof(info));

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_SURFACE;

    kern_return_t kr = [self kidoRPC:&req
                               inBuf:&sd
                               inLen:(uint32_t)sizeof(sd)
                                resp:&resp
                              outBuf:&info
                              outCap:(uint32_t)sizeof(info)];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0)
        return 0;
    if (outInfo && resp.extra_len >= sizeof(info))
        *outInfo = info;
    return resp.handle;
}

- (void)kidoDestroyDisplaySurface:(uint64_t)surfaceHandle
{
    if (surfaceHandle == 0)
        return;
    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_DESTROY_SURFACE;
    req.handle = surfaceHandle;
    [self kidoRPC:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
}

- (KidoVirtioMTLDrawable *)kidoAcquireDrawableForSurface:(uint64_t)surfaceHandle
{
    if (![self kidoSupportsDisplay] || surfaceHandle == 0)
        return nil;

    struct kmtl_drawable_info dinfo;
    memset(&dinfo, 0, sizeof(dinfo));

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_ACQUIRE_DRAWABLE;
    req.handle = surfaceHandle;

    kern_return_t kr = [self kidoRPC:&req
                               inBuf:NULL
                               inLen:0
                                resp:&resp
                              outBuf:&dinfo
                              outCap:(uint32_t)sizeof(dinfo)];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK ||
        resp.extra_len < sizeof(dinfo) || dinfo.drawable_id == 0 || dinfo.texture_handle == 0)
        return nil;

    struct kmtl_texture_desc td;
    memset(&td, 0, sizeof(td));
    td.texture_type = MTLTextureType2D;
    td.pixel_format = dinfo.pixel_format ? dinfo.pixel_format : 80u;
    td.width = dinfo.width;
    td.height = dinfo.height;
    td.depth = 1u;
    td.mipmap_level_count = 1u;
    td.sample_count = 1u;
    td.array_length = 1u;
    td.storage_mode = MTLStorageModePrivate;
    td.usage = 4u; /* RenderTarget */

    KidoVirtioMTLTexture *tex = [[KidoVirtioMTLTexture alloc] initWithDevice:self
                                                                      handle:dinfo.texture_handle
                                                               allocatedSize:0
                                                                        desc:&td
                                                                      parent:nil];
    if (!tex)
        return nil;

    KidoVirtioMTLDrawable *drawable = [[KidoVirtioMTLDrawable alloc] initWithDevice:self
                                                                      surfaceHandle:surfaceHandle
                                                                         drawableID:dinfo.drawable_id
                                                                            texture:tex];
    KVM_RELEASE(tex);
    return KVM_AUTORELEASE(drawable);
}

@end
