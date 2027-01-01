/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMTLDevice.h"
#import "KidoVirtioMTLCommand.h"
#import "KidoVirtioMTLCompletion.h"
#import "KidoVirtioMTLGLDrawable.h"
#import "KidoVirtioMTLLibrary.h"
#import "KidoVirtioMTLResources.h"
#import "KidoVirtioMTLTexture.h"
#import "KidoVirtioMTLTransport.h"
#include <dlfcn.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <unistd.h>

static void
KvmStripVulkanSuffix(char *name)
{
    static const char kSuffix[] = " (Vulkan)";
    const size_t suffixLen = sizeof(kSuffix) - 1u;
    if (!name)
        return;
    size_t len = strlen(name);
    if (len > suffixLen && strcmp(name + (len - suffixLen), kSuffix) == 0)
        name[len - suffixLen] = '\0';
}

@interface NSObject (KidoVirtioMTLDeviceSPI)
- (NSString *)label;
- (NSUInteger)textureType;
- (NSUInteger)pixelFormat;
- (NSUInteger)width;
- (NSUInteger)height;
- (NSUInteger)depth;
- (NSUInteger)mipmapLevelCount;
- (NSUInteger)sampleCount;
- (NSUInteger)arrayLength;
- (NSUInteger)resourceOptions;
- (NSUInteger)storageMode;
- (NSUInteger)usage;
- (BOOL)allowGPUOptimizedContents;
- (NSUInteger)minFilter;
- (NSUInteger)magFilter;
- (NSUInteger)mipFilter;
- (NSUInteger)maxAnisotropy;
- (NSUInteger)sAddressMode;
- (NSUInteger)tAddressMode;
- (NSUInteger)rAddressMode;
- (NSUInteger)borderColor;
- (BOOL)normalizedCoordinates;
- (NSUInteger)compareFunction;
- (float)lodMinClamp;
- (float)lodMaxClamp;
- (BOOL)lodAverage;
- (BOOL)supportArgumentBuffers;
- (NSUInteger)depthCompareFunction;
- (BOOL)isDepthWriteEnabled;
- (id)frontFaceStencil;
- (id)backFaceStencil;
- (NSUInteger)stencilCompareFunction;
- (NSUInteger)stencilFailureOperation;
- (NSUInteger)depthFailureOperation;
- (NSUInteger)depthStencilPassOperation;
- (uint32_t)readMask;
- (uint32_t)writeMask;
- (NSUInteger)maxCommandBufferCount;
- (mach_port_t)eventPort;
- (id)_deviceWrapper;
@end

static BOOL
KvmCalledBy(const void *addr, const char *libName, const char *symPrefix)
{
    Dl_info info;
    if (!addr || !dladdr(addr, &info) || !info.dli_fname)
        return NO;
    const char *base = info.dli_fname;
    for (const char *p = base; *p; p++) {
        if (*p == '/')
            base = p + 1;
    }
    if (strcmp(base, libName) != 0)
        return NO;
    if (!symPrefix)
        return YES;
    return info.dli_sname && strstr(info.dli_sname, symPrefix) != NULL;
}

/* Lockless direct-mapped cache for hot supportsFamily: caller checks.
 * ARM64 return addresses are 4-byte aligned, so bits 0..1 encode validity/result:
 * 0 = empty, addr|1 = cached NO, addr|3 = cached YES. */
#define KVM_CALLER_CACHE_SIZE 64u

static BOOL
KvmCalledByMetalPFOrANGLE(const void *addr)
{
    static uintptr_t sCache[KVM_CALLER_CACHE_SIZE];
    uintptr_t a = (uintptr_t)addr;
    if (a != 0u && (a & 3u) == 0u) {
        size_t idx = ((a >> 2) ^ (a >> 10)) & (KVM_CALLER_CACHE_SIZE - 1u);
        uintptr_t entry = __atomic_load_n(&sCache[idx], __ATOMIC_RELAXED);
        if ((entry & ~(uintptr_t)3u) == a && (entry & 1u) != 0u)
            return (entry & 2u) != 0u;
        BOOL res = KvmCalledBy(addr, "Metal", "MTLPixelFormatGetInfo") ||
                   KvmCalledBy(addr, "libANGLE-shared.dylib", NULL);
        __atomic_store_n(&sCache[idx], a | (res ? 3u : 1u), __ATOMIC_RELAXED);
        return res;
    }
    return KvmCalledBy(addr, "Metal", "MTLPixelFormatGetInfo") ||
           KvmCalledBy(addr, "libANGLE-shared.dylib", NULL);
}

static BOOL
KvmCalledByOpenGL(const void *addr)
{
    static uintptr_t sCache[KVM_CALLER_CACHE_SIZE];
    uintptr_t a = (uintptr_t)addr;
    if (a != 0u && (a & 3u) == 0u) {
        size_t idx = ((a >> 2) ^ (a >> 10)) & (KVM_CALLER_CACHE_SIZE - 1u);
        uintptr_t entry = __atomic_load_n(&sCache[idx], __ATOMIC_RELAXED);
        if ((entry & ~(uintptr_t)3u) == a && (entry & 1u) != 0u)
            return (entry & 2u) != 0u;
        BOOL res = KvmCalledBy(addr, "AppleMetalOpenGLRenderer", NULL);
        __atomic_store_n(&sCache[idx], a | (res ? 3u : 1u), __ATOMIC_RELAXED);
        return res;
    }
    return KvmCalledBy(addr, "AppleMetalOpenGLRenderer", NULL);
}

static void
KvmFillStencilDesc(struct kmtl_stencil_desc *out, id st)
{
    if (!out || !st)
        return;
    out->stencil_compare_function = (uint32_t)KvmGetUInt(st, @selector(stencilCompareFunction), 7);
    out->stencil_failure_operation = (uint32_t)KvmGetUInt(st, @selector(stencilFailureOperation), 0);
    out->depth_failure_operation = (uint32_t)KvmGetUInt(st, @selector(depthFailureOperation), 0);
    out->depth_stencil_pass_operation = (uint32_t)KvmGetUInt(st, @selector(depthStencilPassOperation), 0);
    out->read_mask = (uint32_t)KvmGetUInt(st, @selector(readMask), 0xFFFFFFFFu);
    out->write_mask = (uint32_t)KvmGetUInt(st, @selector(writeMask), 0xFFFFFFFFu);
}

/* --- KidoVirtioMTLArchitecture --- */

@implementation KidoVirtioMTLArchitecture
- (NSString *)name { return @"kido_virtiometal_gpu1"; }
@end

/* --- KidoVirtioMTLDevice --- */

@implementation KidoVirtioMTLDevice

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (instancetype)initWithAcceleratorPort:(mach_port_t)port
{
    return [self initWithAcceleratorPort:port options:0];
}

- (instancetype)initWithAcceleratorPort:(mach_port_t)port options:(uint64_t)opts
{
    (void)opts;
    if (getenv("KIDO_NO_VIRTIOMETAL"))
        return nil;

    /* Do not release self before [super init], as -[_MTLDevice dealloc] expects initialized state. */
    self = [super init];
    if (!self)
        return nil;

    pthread_mutex_init(&_lock, NULL);
    _compWatcher = NULL;
    _accelPort = port;
    _connect = MACH_PORT_NULL;
    _registryID = 0;
    memset(&_devInfo, 0, sizeof(_devInfo));
    _hasDevInfo = NO;
    _supportsIOSurfacePageOff = NO;
    _kextRejectsCreateBufOut = 0;
    _deviceRemoved = 0u;
    _completionBase = NULL;
    _completionSize = 0;
    _completionSlots = 0;
    _wrapper = nil;
    _accelService = nil;
    _compiler = nil;
    _architecture = nil;
    _allocatedBytes = 0;
    _funcCache = NULL;
    _funcCacheCount = 0;
    _funcCacheCap = 0;

    kern_return_t kr = KvmTransportOpenService(port, &_connect);
    if (kr != KERN_SUCCESS || _connect == MACH_PORT_NULL) {
        KVM_RELEASE(self);
        return nil;
    }

    if (port != MACH_PORT_NULL && !KidoVirtioMTLGetTransportOps()) {
        IORegistryEntryGetRegistryEntryID(port, &_registryID);
    }

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_GET_DEVICE_INFO;

    if ([self kidoRPC:&req
                inBuf:NULL
                inLen:0
                 resp:&resp
               outBuf:&_devInfo
               outCap:(uint32_t)sizeof(_devInfo)] == KERN_SUCCESS &&
        resp.status == KMTL_OK &&
        resp.extra_len >= sizeof(_devInfo)) {
        _devInfo.name[sizeof(_devInfo.name) - 1u] = '\0';
        KvmStripVulkanSuffix(_devInfo.name);
        _hasDevInfo = YES;
        if (_registryID == 0 && _devInfo.registry_id != 0)
            _registryID = _devInfo.registry_id;
    } else {
        strlcpy(_devInfo.name, "Kido VirtioMetal GPU", sizeof(_devInfo.name));
        _devInfo.flags = KMTL_FEAT_UNIFIED_MEMORY | KMTL_FEAT_GRAPHICS;
        _devInfo.max_buffer_length = 512ULL * 1024ULL * 1024ULL;
        _devInfo.recommended_max_working_set_size = 2ULL * 1024ULL * 1024ULL * 1024ULL;
        _devInfo.max_threads_per_threadgroup[0] = KVM_DEF_TG_MAX_XY;
        _devInfo.max_threads_per_threadgroup[1] = KVM_DEF_TG_MAX_XY;
        _devInfo.max_threads_per_threadgroup[2] = KVM_DEF_TG_MAX_Z;
        _devInfo.max_threadgroup_memory_length = KVM_DEF_TG_MEM;
        _devInfo.gpu_family_mask = KMTL_FAM_COMMON1 | KMTL_FAM_COMMON2 | KMTL_FAM_COMMON3 | KMTL_FAM_MAC2 | KMTL_FAM_METAL3;
    }

    /* Probe native kernel IOSurfaceDeviceCache::pageOff() capability. */
    if ([self kidoSupportsIOSurface]) {
        _supportsIOSurfacePageOff = KvmTransportProbeIOSurfacePageOff(_connect);
    }

    /* Map lockless BAR4 completion page if supported by host device. */
    if ([self kidoSupportsCompletionPage]) {
        void *cAddr = NULL;
        size_t cSize = 0;
        uint32_t cSlots = 0;
        if (KvmTransportMapCompletion(_connect, &cAddr, &cSize, &cSlots) == KERN_SUCCESS &&
            cAddr && cSize >= KMTL_COMPLETION_SLOT_SIZE) {
            _completionBase = cAddr;
            _completionSize = cSize;
            _completionSlots = cSlots;
        }
    }

    return self;
}

- (void)dealloc
{
    [self kidoMarkDeviceRemoved];

    struct KvmCompWatcher *w = _compWatcher;
    _compWatcher = NULL;
    KvmCompWatcherShutdown(w);

    [self kidoDestroyFunctionCache];

    if (_connect != MACH_PORT_NULL) {
        KvmTransportCloseConnect(_connect);
        _connect = MACH_PORT_NULL;
    }

    KVM_RELEASE(_compiler);
    _compiler = nil;
    KVM_RELEASE(_architecture);
    _architecture = nil;
    KVM_RELEASE(_accelService);
    _accelService = nil;
    pthread_mutex_destroy(&_lock);
    KVM_SUPER_DEALLOC();
}

/* --- _MTLDevice SPI hooks and device metadata --- */

- (void)_setDeviceWrapper:(id)wrapper { _wrapper = wrapper; }
- (id)_deviceWrapper { return _wrapper ? [_wrapper _deviceWrapper] : self; }
- (id)deviceWrapper { return self; }
- (void)_setAcceleratorService:(id)svc { id r = svc ? KVM_RETAIN(svc) : nil; KVM_RELEASE(_accelService); _accelService = r; }
- (id)_acceleratorService { return _accelService; }
- (mach_port_t)acceleratorPort { return _accelPort; }
- (void)_purgeDevice {}
- (void)initFeatureQueries {}
- (NSUInteger)featureProfile { return KVM_FEATURE_PROFILE_FROZEN; }

- (id)compiler
{
    pthread_mutex_lock(&_lock);
    if (!_compiler) {
        _compiler = [[KidoVirtioMTLCompiler alloc] init];
        _compiler->_device = self;
    }
    KidoVirtioMTLCompiler *c = _compiler;
    pthread_mutex_unlock(&_lock);
    return c;
}

- (id)architecture
{
    pthread_mutex_lock(&_lock);
    if (!_architecture)
        _architecture = [[KidoVirtioMTLArchitecture alloc] init];
    KidoVirtioMTLArchitecture *a = _architecture;
    pthread_mutex_unlock(&_lock);
    return a;
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLDevice") == 0 || strcmp(pn, "MTLDeviceSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (NSString *)vendorName { return @"Kido"; }
- (NSString *)familyName { return @"VirtioMetal"; }
- (NSString *)productName { return [NSString stringWithUTF8String:_devInfo.name]; }
- (NSString *)name { return [self productName]; }
- (uint64_t)registryID { return _registryID ? _registryID : 0x4B4D544C0001ULL; }

- (BOOL)kidoSupportsGraphics { return (_devInfo.flags & KMTL_FEAT_GRAPHICS) != 0; }
- (BOOL)kidoSupportsDisplay { return (_devInfo.flags & KMTL_FEAT_DISPLAY) != 0; }
- (BOOL)kidoSupportsIOSurface { return (_devInfo.flags & KMTL_FEAT_IOSURFACE) != 0; }
- (BOOL)kidoSupportsIOSurfacePageOff { return _supportsIOSurfacePageOff; }
- (BOOL)kidoSupportsCompletionPage { return (_devInfo.flags & KMTL_FEAT_COMPLETION_PAGE) != 0; }
- (BOOL)kidoHasMappedCompletionPage { return (_completionBase != NULL && _completionSlots > 0u); }
- (void)kidoMarkDeviceRemoved { __atomic_store_n(&_deviceRemoved, 1u, __ATOMIC_RELEASE); }
- (BOOL)kidoIsDeviceRemoved { return __atomic_load_n(&_deviceRemoved, __ATOMIC_ACQUIRE) != 0u; }
- (BOOL)kidoCanSpinForCompletion
{
    return (_connect != MACH_PORT_NULL &&
            _completionBase != NULL &&
            _completionSlots > 0u &&
            [self kidoSupportsCompletionPage] &&
            __atomic_load_n(&_deviceRemoved, __ATOMIC_ACQUIRE) == 0u);
}

- (BOOL)hasUnifiedMemory { return (_devInfo.flags & KMTL_FEAT_UNIFIED_MEMORY) != 0; }
- (BOOL)isLowPower { return NO; }
- (BOOL)isHeadless { return ![self kidoSupportsDisplay]; }
- (BOOL)isRemovable { return NO; }
- (BOOL)isDepth24Stencil8PixelFormatSupported { return YES; }
- (BOOL)isBCTextureCompressionSupported { return YES; }
- (BOOL)supportsBCTextureCompression { return YES; }
- (BOOL)supports32BitFloatFiltering { return YES; }
- (BOOL)isFloat32FilteringSupported { return YES; }
- (BOOL)supports32BitMSAA { return YES; }
- (BOOL)supportsQueryTextureLOD { return YES; }
- (BOOL)supportsNonUniformThreadgroupSize { return YES; }
- (BOOL)supportsRaytracing { return (_devInfo.flags & KMTL_FEAT_RAYTRACING) != 0; }
- (BOOL)supportRayTracing { return [self supportsRaytracing]; }
- (BOOL)supportsFunctionPointers { return NO; }
- (BOOL)supportsFunctionPointersFromRender { return NO; }
- (BOOL)supportsDynamicLibraries { return NO; }
- (BOOL)supportsPullModelInterpolation { return NO; }
- (BOOL)supportsShaderBarycentricCoordinates { return NO; }
- (BOOL)supportsPrimitiveMotionBlur { return NO; }
- (BOOL)areRasterOrderGroupsSupported { return NO; }
- (BOOL)supportsRasterOrderGroups { return NO; }
- (BOOL)areProgrammableSamplePositionsSupported { return NO; }
- (BOOL)areBarycentricCoordsSupported { return NO; }
- (BOOL)supportPriorityBand { return NO; }
- (BOOL)supportDynamicAttributeStride { return NO; }
- (BOOL)supportIndirectCommandBuffers { return NO; }
- (BOOL)supportsBufferWithIOSurface { return YES; }
- (BOOL)supportsSRGBwrites { return YES; }
- (BOOL)supportsBGR10A2 { return YES; }
- (BOOL)supportsP3DisplaySpace { return YES; }
- (BOOL)isFramebufferReadSupported { return [self kidoSupportsGraphics]; }
- (BOOL)supportsTextureSwizzle { return [self kidoSupportsGraphics]; }
- (NSUInteger)readWriteTextureSupport { return 1u; }
- (NSUInteger)argumentBuffersSupport { return 0u; }
- (NSUInteger)maxArgumentBufferSamplerCount { return KMTL_MAX_SAMPLER_SLOTS; }
- (NSUInteger)location { return 0u; }
- (NSUInteger)locationNumber { return 0u; }
- (uint64_t)maxTransferRate { return 0u; }
- (uint64_t)peerGroupID { return 0u; }
- (uint32_t)peerCount { return 0u; }
- (uint32_t)peerIndex { return 0u; }
- (id)counterSets { return nil; }
- (BOOL)supportsCounterSampling:(NSUInteger)pt { (void)pt; return NO; }

/* Alignment and resource limit SPIs required by WindowServer, QuartzCore, and CoreImage. */
- (NSUInteger)linearTextureAlignmentBytes { return 64u; }
- (NSUInteger)iosurfaceTextureAlignmentBytes { return 16u; }
- (NSUInteger)iosurfaceReadOnlyTextureAlignmentBytes { return 16u; }
- (NSUInteger)minConstantBufferAlignmentBytes { return 256u; }
- (NSUInteger)minBufferNoCopyAlignmentBytes { return (NSUInteger)vm_page_size; }
- (NSUInteger)deviceLinearTextureAlignmentBytes { return 64u; }
- (NSUInteger)deviceLinearReadOnlyTextureAlignmentBytes { return 64u; }
- (NSUInteger)linearTextureArrayAlignmentBytes { return 64u; }
- (NSUInteger)linearTextureArrayAlignmentSlice { return 64u; }
- (NSUInteger)minimumLinearTextureAlignmentForPixelFormat:(NSUInteger)pf { (void)pf; return 64u; }
- (NSUInteger)minimumTextureBufferAlignmentForPixelFormat:(NSUInteger)pf { (void)pf; return 64u; }
- (NSUInteger)maxTextureWidth1D { return KVM_MAX_TEX_DIM_2D; }
- (NSUInteger)maxTextureWidth2D { return KVM_MAX_TEX_DIM_2D; }
- (NSUInteger)maxTextureHeight2D { return KVM_MAX_TEX_DIM_2D; }
- (NSUInteger)maxTextureWidth3D { return KVM_MAX_TEX_DIM_3D; }
- (NSUInteger)maxTextureHeight3D { return KVM_MAX_TEX_DIM_3D; }
- (NSUInteger)maxTextureDepth3D { return KVM_MAX_TEX_DIM_3D; }
- (NSUInteger)maxTextureDimensionCube { return KVM_MAX_TEX_DIM_2D; }
- (NSUInteger)maxTextureLayers { return KVM_MAX_TEX_DIM_3D; }
- (NSUInteger)maxTextureBufferWidth { return 65536u; }
- (NSUInteger)maxColorAttachments { return KMTL_MAX_COLOR_ATTACHMENTS; }
- (NSUInteger)maxFragmentTextures { return 16u; }
- (NSUInteger)maxVertexTextures { return 16u; }
- (NSUInteger)maxFragmentSamplers { return KMTL_MAX_SAMPLER_SLOTS; }
- (NSUInteger)maxVertexSamplers { return KMTL_MAX_SAMPLER_SLOTS; }
- (NSUInteger)maxFragmentBuffers { return KMTL_MAX_BUFFER_SLOTS; }
- (NSUInteger)maxVertexBuffers { return KMTL_MAX_BUFFER_SLOTS; }
- (NSUInteger)maxVertexAttributes { return KMTL_MAX_VERTEX_ATTRS; }
- (NSUInteger)maxFramebufferStorageBits { return KMTL_MAX_COLOR_ATTACHMENTS * 128u; }
- (NSUInteger)maxViewportCount { return KMTL_MAX_VIEWPORTS; }
- (NSUInteger)maxFunctionConstantIndices { return 65535u; }
- (NSUInteger)maxTotalComputeThreadsPerThreadgroup { return [self maxThreadsPerThreadgroup].width; }
- (NSUInteger)maxComputeThreadgroupMemoryAlignmentBytes { return 16u; }

- (MTLSizeAndAlign)heapTextureSizeAndAlignWithDescriptor:(id)desc
{
    NSUInteger w = KvmGetUInt(desc, @selector(width), 256u);
    NSUInteger h = KvmGetUInt(desc, @selector(height), 256u);
    NSUInteger d = KvmGetUInt(desc, @selector(depth), 1u);
    NSUInteger arr = KvmGetUInt(desc, @selector(arrayLength), 1u);
    NSUInteger mips = KvmGetUInt(desc, @selector(mipmapLevelCount), 1u);
    NSUInteger samples = KvmGetUInt(desc, @selector(sampleCount), 1u);
    NSUInteger tt = KvmGetUInt(desc, @selector(textureType), MTLTextureType2D);
    NSUInteger pf = KvmGetUInt(desc, @selector(pixelFormat), 80u);
    const KidoVirtioMTLPixelFormatInfo *fi = KidoVirtioMTLGetPixelFormatInfo(pf);
    uint64_t bpb = fi && fi->bytesPerBlock > 0u ? (uint64_t)fi->bytesPerBlock : 4ULL;
    uint64_t bw = fi && fi->blockWidth > 0u ? (uint64_t)fi->blockWidth : 1ULL;
    uint64_t bh = fi && fi->blockHeight > 0u ? (uint64_t)fi->blockHeight : 1ULL;
    if (w == 0u) w = 1u;
    if (h == 0u) h = 1u;
    if (d == 0u) d = 1u;
    if (arr == 0u) arr = 1u;
    if (mips == 0u) mips = 1u;
    if (samples == 0u) samples = 1u;

    /* Clamp mipmap level count to the maximum possible chain depth to avoid shift UB. */
    NSUInteger maxDim = w;
    if (h > maxDim) maxDim = h;
    if (d > maxDim) maxDim = d;
    NSUInteger maxMips = 1u;
    for (NSUInteger tmp = maxDim; tmp > 1u; tmp >>= 1u)
        maxMips++;
    if (mips > maxMips)
        mips = maxMips;

    uint64_t arr64 = (uint64_t)arr;
    if (tt == MTLTextureTypeCube || tt == MTLTextureTypeCubeArray) {
        if (arr64 > UINT64_MAX / 6ULL)
            arr64 = UINT64_MAX;
        else
            arr64 *= 6ULL;
    }

    uint64_t total = 0ULL;
    BOOL overflow = NO;
    NSUInteger mw = w;
    NSUInteger mh = h;
    NSUInteger md = d;
    for (NSUInteger lv = 0u; lv < mips; lv++) {
        uint64_t mw64 = (uint64_t)mw;
        uint64_t mh64 = (uint64_t)mh;
        uint64_t md64 = (uint64_t)md;
        if (mw64 > UINT64_MAX - (bw - 1ULL) || mh64 > UINT64_MAX - (bh - 1ULL)) {
            overflow = YES;
            break;
        }
        uint64_t wBlocks = (mw64 + bw - 1ULL) / bw;
        uint64_t hBlocks = (mh64 + bh - 1ULL) / bh;
        if (wBlocks > UINT64_MAX / bpb) {
            overflow = YES;
            break;
        }
        uint64_t rawRow = wBlocks * bpb;
        if (rawRow > UINT64_MAX - 63ULL) {
            overflow = YES;
            break;
        }
        uint64_t row = (rawRow + 63ULL) & ~63ULL;
        if (row > 0ULL && hBlocks > UINT64_MAX / row) {
            overflow = YES;
            break;
        }
        uint64_t slice2d = row * hBlocks;
        if (slice2d > 0ULL && md64 > UINT64_MAX / slice2d) {
            overflow = YES;
            break;
        }
        uint64_t lvlBytes = slice2d * md64;
        if (lvlBytes > UINT64_MAX - total) {
            overflow = YES;
            break;
        }
        total += lvlBytes;

        mw = (mw > 1u) ? (mw >> 1u) : 1u;
        mh = (mh > 1u) ? (mh >> 1u) : 1u;
        md = (md > 1u) ? (md >> 1u) : 1u;
    }

    if (overflow) {
        total = (uint64_t)NSUIntegerMax;
    } else {
        uint64_t samp64 = (uint64_t)samples;
        if (arr64 > UINT64_MAX / samp64) {
            total = (uint64_t)NSUIntegerMax;
        } else {
            uint64_t mult = arr64 * samp64;
            if (mult > 0ULL && total <= UINT64_MAX / mult)
                total *= mult;
            else
                total = (uint64_t)NSUIntegerMax;
        }
    }

    uint64_t aligned = (total <= UINT64_MAX - 63ULL)
        ? ((total + 63ULL) & ~63ULL)
        : (uint64_t)NSUIntegerMax;
    NSUInteger sz = (aligned > (uint64_t)NSUIntegerMax) ? NSUIntegerMax : (NSUInteger)aligned;
    MTLSizeAndAlign sa = { sz > 0u ? sz : 4096u, 64u };
    return sa;
}

- (MTLSizeAndAlign)heapBufferSizeAndAlignWithLength:(NSUInteger)len options:(NSUInteger)opts
{
    (void)opts;
    NSUInteger aligned;
    if (len == 0u)
        aligned = 256u;
    else if (len > NSUIntegerMax - 255u)
        aligned = NSUIntegerMax;
    else
        aligned = (len + 255u) & ~(NSUInteger)255u;
    MTLSizeAndAlign sa = { aligned, 256u };
    return sa;
}

- (NSUInteger)maxBufferLength
{
    return _devInfo.max_buffer_length > 0 ? (NSUInteger)_devInfo.max_buffer_length : (512UL * 1024UL * 1024UL);
}

- (uint64_t)recommendedMaxWorkingSetSize
{
    if (_devInfo.recommended_max_working_set_size > 0)
        return _devInfo.recommended_max_working_set_size;
    return [self sharedMemorySize];
}

- (uint64_t)sharedMemorySize
{
    static uint64_t sSharedMem = 0;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        uint64_t mem = 0;
        size_t len = sizeof(mem);
        if (sysctlbyname("hw.memsize", &mem, &len, NULL, 0) != 0 || mem == 0)
            mem = 4ULL << 30;
        sSharedMem = (mem / 4ULL) * 3ULL;
    });
    return sSharedMem;
}

- (uint64_t)dedicatedMemorySize { return 0; }
- (NSUInteger)currentAllocatedSize { return (NSUInteger)__atomic_load_n(&_allocatedBytes, __ATOMIC_RELAXED); }

- (MTLSize)maxThreadsPerThreadgroup
{
    MTLSize s;
    s.width = _devInfo.max_threads_per_threadgroup[0] ? _devInfo.max_threads_per_threadgroup[0] : KVM_DEF_TG_MAX_XY;
    s.height = _devInfo.max_threads_per_threadgroup[1] ? _devInfo.max_threads_per_threadgroup[1] : KVM_DEF_TG_MAX_XY;
    s.depth = _devInfo.max_threads_per_threadgroup[2] ? _devInfo.max_threads_per_threadgroup[2] : KVM_DEF_TG_MAX_Z;
    return s;
}

- (NSUInteger)maxThreadgroupMemoryLength
{
    return _devInfo.max_threadgroup_memory_length ? _devInfo.max_threadgroup_memory_length : KVM_DEF_TG_MEM;
}

- (NSUInteger)maxComputeBuffers { return KMTL_MAX_BUFFER_SLOTS; }
- (NSUInteger)maxComputeTextures { return KMTL_MAX_TEXTURE_SLOTS; }
- (NSUInteger)maxComputeSamplers { return KMTL_MAX_SAMPLER_SLOTS; }
- (NSUInteger)maxComputeThreadgroupMemory { return [self maxThreadgroupMemoryLength]; }

- (BOOL)supportsFamily:(NSInteger)family
{
    uint64_t m = _devInfo.gpu_family_mask;
    switch (family) {
    case 1001:
        if (m & KMTL_FAM_APPLE1) return YES;
        return [self kidoSupportsGraphics] &&
               KvmCalledByMetalPFOrANGLE(__builtin_return_address(0));
    case 1002:
        if (m & KMTL_FAM_APPLE2) return YES;
        return [self kidoSupportsGraphics] &&
               KvmCalledByMetalPFOrANGLE(__builtin_return_address(0));
    case 1003: return (m & KMTL_FAM_APPLE3) != 0;
    case 1004: return (m & KMTL_FAM_APPLE4) != 0;
    case 1005: return (m & KMTL_FAM_APPLE5) != 0;
    case 1006: return (m & KMTL_FAM_APPLE6) != 0;
    case 1007:
        if (m & KMTL_FAM_APPLE7) return YES;
        return [self kidoSupportsGraphics] &&
               KvmCalledByOpenGL(__builtin_return_address(0));
    case 1008: return (m & KMTL_FAM_APPLE8) != 0;
    case 1009: return (m & KMTL_FAM_APPLE9) != 0;
    case 1010: return (m & KMTL_FAM_APPLE10) != 0;
    case 2001: /* MTLGPUFamilyMac1 */
    case 2002: /* MTLGPUFamilyMac2 */
        return ((m & KMTL_FAM_MAC2) != 0) ||
               ([self kidoSupportsGraphics] && (m & KMTL_FAM_COMMON3) != 0);
    case 3001: return (m & KMTL_FAM_COMMON1) != 0 || m == 0;
    case 3002: return (m & KMTL_FAM_COMMON2) != 0;
    case 3003: return (m & KMTL_FAM_COMMON3) != 0;
    case 5001: return (m & KMTL_FAM_METAL3) != 0;
    case 5002: return (m & KMTL_FAM_METAL4) != 0;
    default: return NO;
    }
}

- (BOOL)supportsFeatureSet:(NSUInteger)fs
{
    if (fs == 10000u || fs == 10001u || fs == 10003u || fs == 10004u || fs == 10005u)
        return [self supportsFamily:2002];
    return NO;
}

- (BOOL)supportsTextureSampleCount:(NSUInteger)count
{
    return count == 1u || count == 2u || count == 4u;
}

- (BOOL)supportsVertexAmplificationCount:(NSUInteger)count { return count == 1u; }

- (void)getDefaultSamplePositions:(MTLSamplePosition *)positions count:(NSUInteger)count
{
    static const float p2[2][2] = { { 0.25f, 0.25f }, { 0.75f, 0.75f } };
    static const float p4[4][2] = { { 0.375f, 0.125f }, { 0.875f, 0.375f }, { 0.125f, 0.625f }, { 0.625f, 0.875f } };
    for (NSUInteger i = 0; positions && i < count; i++) {
        if (count == 2u) {
            positions[i].x = p2[i][0];
            positions[i].y = p2[i][1];
        } else if (count == 4u) {
            positions[i].x = p4[i][0];
            positions[i].y = p4[i][1];
        } else {
            positions[i].x = 0.5f;
            positions[i].y = 0.5f;
        }
    }
}

- (void)sampleTimestamps:(uint64_t *)cpuTimestamp gpuTimestamp:(uint64_t *)gpuTimestamp
{
    static mach_timebase_info_data_t tb = { 0, 0 };
    if (tb.denom == 0)
        mach_timebase_info(&tb);
    uint64_t t = mach_absolute_time();
    uint64_t ns = tb.denom ? (uint64_t)(((unsigned __int128)t * tb.numer) / tb.denom) : t;
    if (cpuTimestamp) *cpuTimestamp = ns;
    if (gpuTimestamp) *gpuTimestamp = ns;
}

/* --- Core command queue and resource factories --- */

- (id)newCommandQueue
{
    return [self newCommandQueueWithMaxCommandBufferCount:KVM_DEF_MAX_CBS];
}

- (id)newCommandQueueWithMaxCommandBufferCount:(NSUInteger)maxCommandBufferCount
{
    NSUInteger count = maxCommandBufferCount > 0 ? maxCommandBufferCount : KVM_DEF_MAX_CBS;
    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_QUEUE;
    req.arg0 = (uint64_t)count;

    kern_return_t kr = [self kidoRPC:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0)
        return nil;

    uint32_t slotIdx = (resp.arg0 > 0ULL && resp.arg0 <= UINT32_MAX) ? (uint32_t)resp.arg0 : 0u;
    uint32_t slotGen = (resp.arg1 > 0ULL && resp.arg1 <= UINT32_MAX) ? (uint32_t)resp.arg1 : 0u;
    return [[KidoVirtioMTLCommandQueue alloc] initWithDevice:self
                                                      handle:resp.handle
                                         completionSlotIndex:slotIdx
                                        completionGeneration:slotGen
                                                maxCmdBufCnt:count];
}

- (id)newCommandQueueWithDescriptor:(id)descriptor
{
    NSUInteger maxCount = KvmGetUInt(descriptor, @selector(maxCommandBufferCount), KVM_DEF_MAX_CBS);
    return [self newCommandQueueWithMaxCommandBufferCount:maxCount];
}

- (BOOL)kidoSupportsGuestDmabuf
{
    return ((_devInfo.flags & KMTL_FEAT_GUEST_DMABUF) != 0u &&
            getenv("KIDO_NO_GUEST_DMABUF") == NULL);
}

- (BOOL)kidoSupportsGPUAddress
{
    return (_devInfo.flags & KMTL_FEAT_GPU_ADDRESS) != 0u &&
           __atomic_load_n(&_kextRejectsCreateBufOut, __ATOMIC_ACQUIRE) == 0;
}

- (KidoVirtioMTLBuffer *)kidoNewGuestDmabufBufferWithBacking:(void *)backing
                                                   allocSize:(size_t)allocSize
                                                      length:(NSUInteger)length
                                                     options:(NSUInteger)options
                                                    isNoCopy:(BOOL)isNoCopy
                                                   noCopyPtr:(void *)noCopyPtr
                                                 deallocator:(void (^)(void *, NSUInteger))deallocator
{
    if (!backing || length == 0u || ![self kidoSupportsGuestDmabuf])
        return nil;

    struct kmtl_uc_create_guest_buf_req greq;
    struct kmtl_resp_hdr resp;
    memset(&greq, 0, sizeof(greq));
    memset(&resp, 0, sizeof(resp));
    greq.user_addr = (uint64_t)(uintptr_t)backing;
    greq.length = (uint64_t)length;
    greq.options = (uint64_t)(options & ~(NSUInteger)KMTL_RESOURCE_STORAGE_MODE_MASK);

    uint64_t hostGuestVA = 0ULL;
    BOOL wantGuestVA = [self kidoSupportsGPUAddress];
    kern_return_t kr = [self kidoCreateGuestBuffer:&greq
                                              resp:&resp
                                     outGPUAddress:wantGuestVA ? &hostGuestVA : NULL];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0ULL)
        return nil;

    __atomic_add_fetch(&_allocatedBytes, (uint64_t)length, __ATOMIC_RELAXED);
    KidoVirtioMTLBuffer *buf = [[KidoVirtioMTLBuffer alloc] initWithDevice:self
                                                                    handle:resp.handle
                                                                 shmOffset:KMTL_SHM_OFFSET_NONE
                                                                    length:length
                                                                   options:options
                                                                  contents:backing
                                                                mappedSize:allocSize];
    if (!buf) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_BUFFER;
        dreq.handle = resp.handle;
        [self kidoRPC:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
        if (_allocatedBytes >= length)
            __atomic_sub_fetch(&_allocatedBytes, (uint64_t)length, __ATOMIC_RELAXED);
        return nil;
    }

    if (wantGuestVA) {
        if (hostGuestVA != 0ULL) {
            buf->_gpuAddress = hostGuestVA;
        } else {
            __atomic_store_n(&_kextRejectsCreateBufOut, 1, __ATOMIC_RELEASE);
        }
    }
    buf->_isGuestDmabuf = YES;
    buf->_guestDmabufAllocSize = isNoCopy ? 0u : allocSize;
    if (isNoCopy) {
        buf->_isNoCopy = YES;
        buf->_noCopyReadOnly = NO;
        buf->_noCopyPtr = noCopyPtr;
        if (deallocator)
            buf->_deallocator = [deallocator copy];
    }
    return buf;
}

- (id)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options
{
    if (length == 0 || length > [self maxBufferLength])
        return nil;

    uint32_t storageMode = (uint32_t)((options & KMTL_RESOURCE_STORAGE_MODE_MASK) >> KMTL_RESOURCE_STORAGE_MODE_SHIFT);
    const NSUInteger kGuestDmabufThreshold = 1u << 20; /* 1 MiB */

    /* Direct zero-copy guest-GPA udmabuf path for large Shared/Managed allocations. */
    if (storageMode != KMTL_STORAGE_MODE_PRIVATE &&
        storageMode != KMTL_STORAGE_MODE_MEMORYLESS &&
        length >= kGuestDmabufThreshold &&
        [self kidoSupportsGuestDmabuf]) {
        size_t allocSz = 0u;
        void *backing = KvmAllocOverflowBacking((size_t)length, &allocSz);
        if (backing) {
            KidoVirtioMTLBuffer *gbuf = [self kidoNewGuestDmabufBufferWithBacking:backing
                                                                        allocSize:allocSz
                                                                           length:length
                                                                          options:options
                                                                         isNoCopy:NO
                                                                        noCopyPtr:NULL
                                                                      deallocator:nil];
            if (gbuf)
                return gbuf;
            KvmFreeOverflowBacking(backing, allocSz);
        }
    }

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    struct kmtl_gpu_address_resp vaResp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    memset(&vaResp, 0, sizeof(vaResp));
    req.opcode = KMTL_OP_CREATE_BUFFER;
    req.arg0 = (uint64_t)length;
    req.arg1 = (uint64_t)options;

    BOOL wantVA = [self kidoSupportsGPUAddress];
    kern_return_t kr = [self kidoRPC:&req
                               inBuf:NULL
                               inLen:0
                                resp:&resp
                              outBuf:wantVA ? &vaResp : NULL
                              outCap:wantVA ? (uint32_t)sizeof(vaResp) : 0u];
    if (wantVA && kr == kIOReturnBadArgument) {
        /* Older guest kernel extension rejects non-zero outCap on CREATE_BUFFER; retry once. */
        __atomic_store_n(&_kextRejectsCreateBufOut, 1, __ATOMIC_RELEASE);
        wantVA = NO;
        memset(&resp, 0, sizeof(resp));
        memset(&vaResp, 0, sizeof(vaResp));
        kr = [self kidoRPC:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0u];
    }
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0) {
        if (storageMode != KMTL_STORAGE_MODE_PRIVATE &&
            storageMode != KMTL_STORAGE_MODE_MEMORYLESS &&
            [self kidoSupportsGuestDmabuf]) {
            size_t allocSz = 0u;
            void *backing = KvmAllocOverflowBacking((size_t)length, &allocSz);
            if (backing) {
                KidoVirtioMTLBuffer *gbuf = [self kidoNewGuestDmabufBufferWithBacking:backing
                                                                            allocSize:allocSz
                                                                               length:length
                                                                              options:options
                                                                             isNoCopy:NO
                                                                            noCopyPtr:NULL
                                                                          deallocator:nil];
                if (gbuf)
                    return gbuf;
                KvmFreeOverflowBacking(backing, allocSz);
            }
        }
        return nil;
    }

    void *mappedAddr = NULL;
    size_t mappedSize = 0;
    size_t overflowAllocSize = 0;
    BOOL isOverflowShared = NO;
    uint64_t shmOffset = resp.arg0;

    if (shmOffset != KMTL_SHM_OFFSET_NONE && storageMode != KMTL_STORAGE_MODE_PRIVATE) {
        kr = [self kidoMapBuffer:resp.handle outAddr:&mappedAddr outSize:&mappedSize];
        if (kr != KERN_SUCCESS || !mappedAddr) {
            struct kmtl_req_hdr dreq;
            struct kmtl_resp_hdr dresp;
            memset(&dreq, 0, sizeof(dreq));
            memset(&dresp, 0, sizeof(dresp));
            dreq.opcode = KMTL_OP_DESTROY_BUFFER;
            dreq.handle = resp.handle;
            [self kidoRPC:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
            return nil;
        }
    } else if (shmOffset == KMTL_SHM_OFFSET_NONE && storageMode != KMTL_STORAGE_MODE_PRIVATE) {
        /* Prefer zero-copy guest-GPA udmabuf over copy-based overflow when BAR4 is full. */
        if (storageMode != KMTL_STORAGE_MODE_MEMORYLESS && [self kidoSupportsGuestDmabuf]) {
            size_t allocSz = 0u;
            void *backing = KvmAllocOverflowBacking((size_t)length, &allocSz);
            if (backing) {
                KidoVirtioMTLBuffer *gbuf = [self kidoNewGuestDmabufBufferWithBacking:backing
                                                                            allocSize:allocSz
                                                                               length:length
                                                                              options:options
                                                                             isNoCopy:NO
                                                                            noCopyPtr:NULL
                                                                          deallocator:nil];
                if (gbuf) {
                    struct kmtl_req_hdr dreq;
                    struct kmtl_resp_hdr dresp;
                    memset(&dreq, 0, sizeof(dreq));
                    memset(&dresp, 0, sizeof(dresp));
                    dreq.opcode = KMTL_OP_DESTROY_BUFFER;
                    dreq.handle = resp.handle;
                    [self kidoRPC:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
                    return gbuf;
                }
                KvmFreeOverflowBacking(backing, allocSz);
            }
        }
        /* BAR4 SHM overflow fallback: page-aligned demand-paged zero guest-RAM CPU backing,
         * synced to/from host VkDeviceMemory via KMTL_OP_WRITE_BUFFER / KMTL_OP_READ_BUFFER. */
        size_t allocSz = 0u;
        void *backing = KvmAllocOverflowBacking((size_t)length, &allocSz);
        if (!backing) {
            struct kmtl_req_hdr dreq;
            struct kmtl_resp_hdr dresp;
            memset(&dreq, 0, sizeof(dreq));
            memset(&dresp, 0, sizeof(dresp));
            dreq.opcode = KMTL_OP_DESTROY_BUFFER;
            dreq.handle = resp.handle;
            [self kidoRPC:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
            return nil;
        }
        mappedAddr = backing;
        mappedSize = allocSz;
        overflowAllocSize = allocSz;
        isOverflowShared = YES;
    }

    __atomic_add_fetch(&_allocatedBytes, (uint64_t)length, __ATOMIC_RELAXED);
    KidoVirtioMTLBuffer *buf = [[KidoVirtioMTLBuffer alloc] initWithDevice:self
                                                                    handle:resp.handle
                                                                 shmOffset:shmOffset
                                                                    length:length
                                                                   options:options
                                                                  contents:mappedAddr
                                                                mappedSize:mappedSize];
    if (!buf) {
        if (!isOverflowShared && mappedAddr && shmOffset != KMTL_SHM_OFFSET_NONE) {
            [self kidoUnmapBuffer:resp.handle];
        }
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_BUFFER;
        dreq.handle = resp.handle;
        [self kidoRPC:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
        if (isOverflowShared && mappedAddr && overflowAllocSize > 0u) {
            KvmFreeOverflowBacking(mappedAddr, overflowAllocSize);
        }
        if (_allocatedBytes >= length)
            __atomic_sub_fetch(&_allocatedBytes, (uint64_t)length, __ATOMIC_RELAXED);
        return nil;
    }
    if (wantVA) {
        if (resp.extra_len >= sizeof(vaResp) && vaResp.guest_va != 0ULL) {
            buf->_gpuAddress = vaResp.guest_va;
        } else {
            __atomic_store_n(&_kextRejectsCreateBufOut, 1, __ATOMIC_RELEASE);
        }
    }
    if (isOverflowShared) {
        [buf kidoConfigureOverflowBackingWithAllocSize:overflowAllocSize];
    }
    return buf;
}

- (id)newBufferWithBytes:(const void *)pointer length:(NSUInteger)length options:(NSUInteger)options
{
    KidoVirtioMTLBuffer *buf = [self newBufferWithLength:length options:options];
    if (!buf)
        return nil;
    if (pointer && length > 0 && buf->_contents) {
        memcpy(buf->_contents, pointer, length);
        [buf kidoMarkOverflowInitialDataDirty];
    }
    return buf;
}

- (id)newBufferWithBytesNoCopy:(void *)pointer
                        length:(NSUInteger)length
                       options:(NSUInteger)options
                   deallocator:(void (^)(void *, NSUInteger))deallocator
{
    if (!pointer || length == 0)
        return nil;
    uint32_t storageMode = (uint32_t)((options & KMTL_RESOURCE_STORAGE_MODE_MASK) >> KMTL_RESOURCE_STORAGE_MODE_SHIFT);
    BOOL writable = KvmMemoryRangeIsWritable(pointer, length);
    if (writable &&
        storageMode != KMTL_STORAGE_MODE_PRIVATE &&
        storageMode != KMTL_STORAGE_MODE_MEMORYLESS &&
        [self kidoSupportsGuestDmabuf]) {
        KidoVirtioMTLBuffer *gbuf = [self kidoNewGuestDmabufBufferWithBacking:pointer
                                                                    allocSize:0u
                                                                       length:length
                                                                      options:options
                                                                     isNoCopy:YES
                                                                    noCopyPtr:pointer
                                                                  deallocator:deallocator];
        if (gbuf)
            return gbuf;
    }
    /* Keep backing buffer CPU-mappable in BAR4 SHM (or BAR4-overflow VRAM) so pointer stays coherent. */
    NSUInteger shmOpts = options & ~(NSUInteger)KMTL_RESOURCE_STORAGE_MODE_MASK;
    KidoVirtioMTLBuffer *buf = [self newBufferWithLength:length options:shmOpts];
    if (!buf)
        return nil;
    if (buf->_isGuestDmabuf && buf->_contents) {
        /* Large NoCopy fallback copied into an owned guest-dmabuf backing: keep _isNoCopy copy behavior
         * only if needed; clear _isGuestDmabuf? No: keep _isNoCopy sync against _contents directly. */
        memcpy(buf->_contents, pointer, length);
        buf->_isGuestDmabuf = NO;
        buf->_isOverflowShared = NO;
        /* Keep _guestDmabufAllocSize intact so dealloc frees the owned mmap backing. */
    } else if (buf->_isOverflowShared) {
        [buf kidoAttachOverflowExternalBacking];
    } else if (buf->_contents) {
        memcpy(buf->_contents, pointer, length);
    }
    buf->_resourceOptions = options;
    buf->_isNoCopy = YES;
    buf->_noCopyReadOnly = !writable;
    buf->_noCopyPtr = pointer;
    if (deallocator)
        buf->_deallocator = [deallocator copy];
    return buf;
}

- (id)newBufferWithIOSurface:(void *)iosurface
{
    if (!iosurface)
        return nil;
    BOOL readOnly = NO;
    size_t allocSz = 0;
    void *base = KvmIOSurfaceLockBase(iosurface, 0u, NO, NULL, &allocSz);
    if (!base) {
        readOnly = YES;
        base = KvmIOSurfaceLockBase(iosurface, 0u, YES, NULL, &allocSz);
    }
    if (!base || allocSz == 0) {
        if (base)
            KvmIOSurfaceUnlock(iosurface, readOnly);
        return nil;
    }

    KidoVirtioMTLBuffer *buf = [self newBufferWithLength:allocSz options:0u];
    if (!buf) {
        KvmIOSurfaceUnlock(iosurface, readOnly);
        return nil;
    }
    if (buf->_isGuestDmabuf && buf->_contents) {
        memcpy(buf->_contents, base, allocSz);
        buf->_isGuestDmabuf = NO;
        buf->_isOverflowShared = NO;
    } else if (buf->_isOverflowShared) {
        [buf kidoAttachOverflowExternalBacking];
    } else if (buf->_contents) {
        memcpy(buf->_contents, base, allocSz);
    }
    if (!KvmIOSurfaceIsKidoABI(iosurface) && !KidoVirtioMTLGetTransportOps()) {
        CFRetain((CFTypeRef)iosurface);
        buf->_iosurfaceRetained = YES;
    }
    buf->_iosurface = iosurface;
    buf->_iosurfaceReadOnly = readOnly;
    buf->_isNoCopy = YES;
    buf->_noCopyReadOnly = readOnly || !KvmMemoryRangeIsWritable(base, allocSz);
    buf->_noCopyPtr = base;
    return buf;
}

- (id)newTextureWithDescriptor:(id)descriptor
{
    if (![self kidoSupportsGraphics] || !descriptor)
        return nil;

    NSUInteger pf = KvmGetUInt(descriptor, @selector(pixelFormat), 0);
    const KidoVirtioMTLPixelFormatInfo *fi = KidoVirtioMTLGetPixelFormatInfo(pf);
    if (!fi)
        return nil;

    NSUInteger tt = KvmGetUInt(descriptor, @selector(textureType), MTLTextureType2D);
    NSUInteger w = KvmGetUInt(descriptor, @selector(width), 0);
    NSUInteger h = KvmGetUInt(descriptor, @selector(height), 1);
    NSUInteger d = KvmGetUInt(descriptor, @selector(depth), 1);
    NSUInteger maxDim = (tt == MTLTextureType3D) ? KVM_MAX_TEX_DIM_3D : KVM_MAX_TEX_DIM_2D;
    if (w == 0 || h == 0 || d == 0 || w > maxDim || h > maxDim || d > KVM_MAX_TEX_DIM_3D)
        return nil;

    uint32_t sampleCount = (uint32_t)KvmGetUInt(descriptor, @selector(sampleCount), 1);
    if (sampleCount == 0) sampleCount = 1u;
    uint32_t storageMode = (uint32_t)KvmGetUInt(descriptor, @selector(storageMode), MTLStorageModeShared);
    uint32_t rawUsage = (uint32_t)KvmGetUInt(descriptor, @selector(usage), 1);

    struct kmtl_texture_desc td;
    memset(&td, 0, sizeof(td));
    td.texture_type = (uint32_t)tt;
    td.pixel_format = (uint32_t)pf;
    td.width = (uint32_t)w;
    td.height = (uint32_t)h;
    td.depth = (uint32_t)d;
    td.mipmap_level_count = (uint32_t)KvmGetUInt(descriptor, @selector(mipmapLevelCount), 1);
    if (td.mipmap_level_count == 0) td.mipmap_level_count = 1u;
    td.sample_count = sampleCount;
    td.array_length = (uint32_t)KvmGetUInt(descriptor, @selector(arrayLength), 1);
    if (td.array_length == 0) td.array_length = 1u;
    td.resource_options = (uint32_t)KvmGetUInt(descriptor, @selector(resourceOptions), 0);
    td.storage_mode = storageMode;
    td.usage = KvmNormalizeTextureUsage(rawUsage, fi, storageMode, sampleCount, NO);
    td.allow_gpu_optimized = KvmGetBool(descriptor, @selector(allowGPUOptimizedContents), YES) ? 1u : 0u;

    MTLTextureSwizzleChannels sw = KvmGetSwizzle(descriptor);
    if (!KvmSwizzleIsIdentity(sw)) {
        td.flags |= KMTL_TEX_DESC_FLAG_SWIZZLE;
        td.swizzle[0] = sw.red;
        td.swizzle[1] = sw.green;
        td.swizzle[2] = sw.blue;
        td.swizzle[3] = sw.alpha;
    }

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_TEXTURE;

    kern_return_t kr = [self kidoRPC:&req
                               inBuf:&td
                               inLen:(uint32_t)sizeof(td)
                                resp:&resp
                              outBuf:NULL
                              outCap:0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0)
        return nil;

    __atomic_add_fetch(&_allocatedBytes, resp.arg0, __ATOMIC_RELAXED);
    KidoVirtioMTLTexture *tex = [[KidoVirtioMTLTexture alloc] initWithDevice:self
                                                                      handle:resp.handle
                                                               allocatedSize:resp.arg0
                                                                        desc:&td
                                                                      parent:nil];
    if (tex)
        tex->_swizzle = sw;
    return tex;
}

- (id)newSharedTextureWithDescriptor:(id)descriptor
{
    return [self newTextureWithDescriptor:descriptor];
}

- (id)newSharedTextureWithHandle:(id)sharedHandle
{
    (void)sharedHandle;
    return nil;
}

- (id)newSamplerStateWithDescriptor:(id)descriptor
{
    if (![self kidoSupportsGraphics] || !descriptor)
        return nil;

    struct kmtl_sampler_desc sd;
    memset(&sd, 0, sizeof(sd));
    sd.min_filter = (uint32_t)KvmGetUInt(descriptor, @selector(minFilter), 0);
    sd.mag_filter = (uint32_t)KvmGetUInt(descriptor, @selector(magFilter), 0);
    sd.mip_filter = (uint32_t)KvmGetUInt(descriptor, @selector(mipFilter), 0);
    NSUInteger aniso = KvmGetUInt(descriptor, @selector(maxAnisotropy), 1);
    sd.max_anisotropy = (uint32_t)(aniso > 0 ? aniso : 1);
    sd.s_address_mode = (uint32_t)KvmGetUInt(descriptor, @selector(sAddressMode), 0);
    sd.t_address_mode = (uint32_t)KvmGetUInt(descriptor, @selector(tAddressMode), 0);
    sd.r_address_mode = (uint32_t)KvmGetUInt(descriptor, @selector(rAddressMode), 0);
    sd.border_color = (uint32_t)KvmGetUInt(descriptor, @selector(borderColor), 0);
    sd.normalized_coordinates = KvmGetBool(descriptor, @selector(normalizedCoordinates), YES) ? 1u : 0u;
    sd.compare_function = (uint32_t)KvmGetUInt(descriptor, @selector(compareFunction), 0);
    sd.lod_min_clamp = KvmGetFloat(descriptor, @selector(lodMinClamp), 0.0f);
    sd.lod_max_clamp = KvmGetFloat(descriptor, @selector(lodMaxClamp), 3.40282347e+38f);
    sd.lod_average = KvmGetBool(descriptor, @selector(lodAverage), NO) ? 1u : 0u;
    sd.support_argument_buffers = KvmGetBool(descriptor, @selector(supportArgumentBuffers), NO) ? 1u : 0u;

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_SAMPLER;

    kern_return_t kr = [self kidoRPC:&req inBuf:&sd inLen:(uint32_t)sizeof(sd) resp:&resp outBuf:NULL outCap:0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0)
        return nil;

    return [[KidoVirtioMTLSamplerState alloc] initWithDevice:self handle:resp.handle];
}

- (id)newDepthStencilStateWithDescriptor:(id)descriptor
{
    if (![self kidoSupportsGraphics] || !descriptor)
        return nil;

    struct kmtl_depth_stencil_desc ds;
    memset(&ds, 0, sizeof(ds));
    ds.depth_compare_function = (uint32_t)KvmGetUInt(descriptor, @selector(depthCompareFunction), 7);
    ds.depth_write_enabled = KvmGetBool(descriptor, @selector(isDepthWriteEnabled), NO) ? 1u : 0u;
    id front = KvmGetObj(descriptor, @selector(frontFaceStencil));
    id back = KvmGetObj(descriptor, @selector(backFaceStencil));
    if (front) {
        ds.has_front_stencil = 1u;
        KvmFillStencilDesc(&ds.front_stencil, front);
    }
    if (back) {
        ds.has_back_stencil = 1u;
        KvmFillStencilDesc(&ds.back_stencil, back);
    }

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_DEPTH_STENCIL;

    kern_return_t kr = [self kidoRPC:&req inBuf:&ds inLen:(uint32_t)sizeof(ds) resp:&resp outBuf:NULL outCap:0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0)
        return nil;

    KidoVirtioMTLDepthStencilState *st =
        [[KidoVirtioMTLDepthStencilState alloc] initWithDevice:self handle:resp.handle];
    if (st) {
        st->_readsDepth = (ds.depth_compare_function != 7u);
        st->_writesDepth = (ds.depth_write_enabled != 0u);
        st->_readsStencil =
            (ds.has_front_stencil && ds.front_stencil.stencil_compare_function != 7u) ||
            (ds.has_back_stencil && ds.back_stencil.stencil_compare_function != 7u);
        st->_writesStencil =
            (ds.has_front_stencil && ds.front_stencil.write_mask != 0u &&
             (ds.front_stencil.stencil_failure_operation != 0u ||
              ds.front_stencil.depth_failure_operation != 0u ||
              ds.front_stencil.depth_stencil_pass_operation != 0u)) ||
            (ds.has_back_stencil && ds.back_stencil.write_mask != 0u &&
             (ds.back_stencil.stencil_failure_operation != 0u ||
              ds.back_stencil.depth_failure_operation != 0u ||
              ds.back_stencil.depth_stencil_pass_operation != 0u));
    }
    return st;
}

- (id)newFence
{
    return [[KidoVirtioMTLFence alloc] initWithDevice:self];
}

- (id)newEvent
{
    return [[KidoVirtioMTLEvent alloc] initWithDevice:self];
}

- (id)newSharedEvent
{
    KidoVirtioMTLEvent *ev = [[KidoVirtioMTLEvent alloc] initWithDevice:self];
    if (!ev)
        return nil;
    if (![ev kidoMakeSharedWithPort:MACH_PORT_NULL]) {
        KVM_RELEASE(ev);
        return nil;
    }
    return ev;
}

- (id)newSharedEventWithMachPort:(mach_port_t)port
{
    if (port == MACH_PORT_NULL)
        return nil;
    KidoVirtioMTLEvent *ev = [[KidoVirtioMTLEvent alloc] initWithDevice:self];
    if (!ev)
        return nil;
    if (![ev kidoMakeSharedWithPort:port]) {
        KVM_RELEASE(ev);
        return nil;
    }
    return ev;
}

- (id)newSharedEventWithHandle:(id)sharedEventHandle
{
    if (!sharedEventHandle || ![sharedEventHandle respondsToSelector:@selector(eventPort)])
        return nil;
    mach_port_t port = [sharedEventHandle eventPort];
    KidoVirtioMTLEvent *ev = [self newSharedEventWithMachPort:port];
    if (ev && [sharedEventHandle respondsToSelector:@selector(label)]) {
        NSString *lbl = [sharedEventHandle label];
        if (lbl)
            [ev setLabel:lbl];
    }
    return ev;
}

- (id)newHeapWithDescriptor:(id)descriptor
{
    return [[KidoVirtioMTLHeap alloc] initWithDevice:self descriptor:descriptor];
}

- (id)newGLDrawable
{
    return [[KidoVirtioMTLGLDrawable alloc] initWithDevice:self];
}

- (unsigned int)gpuCoreCount
{
    return 10u;
}

- (int)getSurfaceMode:(uint64_t *)mode
                width:(unsigned int *)width
               height:(unsigned int *)height
                forId:(unsigned int)surfaceID
{
    uint32_t w = 0u;
    uint32_t h = 0u;
    uint32_t m = 0u;
    if (![self kidoQueryGLSurface:surfaceID outWidth:&w outHeight:&h outMode:&m])
        return kIOReturnNotFound;
    if (mode) *mode = (uint64_t)m;
    if (width) *width = w;
    if (height) *height = h;
    return kIOReturnSuccess;
}

- (id)newBinaryArchiveWithDescriptor:(id)descriptor error:(NSError **)error
{
    return [self newBinaryArchiveWithDescriptor:descriptor options:0u error:error];
}

- (id)newBinaryArchiveWithDescriptor:(id)descriptor options:(NSUInteger)options error:(NSError **)error
{
    if (error)
        *error = nil;
    KidoVirtioMTLBinaryArchive *archive =
        [[KidoVirtioMTLBinaryArchive alloc] initWithDevice:self options:options];
    if (!archive) {
        if (error)
            *error = [self kidoErrorWithCode:3 message:"failed allocating binary archive"];
        return nil;
    }
    NSString *lbl = KvmGetObj(descriptor, @selector(label));
    if (lbl)
        [archive setLabel:lbl];
    return archive;
}

- (id)newPipelineLibraryWithFilePath:(NSString *)filepath error:(NSError **)error
{
    (void)filepath;
    if (error)
        *error = nil;
    return [[KidoVirtioMTLPipelineLibrary alloc] initWithDevice:self];
}

- (id)newDynamicLibrary:(id)library error:(NSError **)error
{
    (void)library;
    if (error)
        *error = [self kidoErrorWithCode:1 message:"dynamic libraries are unsupported"];
    return nil;
}

- (id)newDynamicLibraryWithURL:(NSURL *)url error:(NSError **)error
{
    (void)url;
    if (error)
        *error = [self kidoErrorWithCode:1 message:"dynamic libraries are unsupported"];
    return nil;
}

- (id)newDynamicLibraryFromURL:(NSURL *)url error:(NSError **)error
{
    return [self newDynamicLibraryWithURL:url error:error];
}

- (id)newDynamicLibraryWithDescriptor:(id)descriptor error:(NSError **)error
{
    (void)descriptor;
    if (error)
        *error = [self kidoErrorWithCode:1 message:"dynamic libraries are unsupported"];
    return nil;
}

@end
