/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMTLTexture.h"
#import "KidoVirtioMTLDevice.h"
#import "KidoVirtioMTLResources.h"
#import "KidoVirtioMTLTransport.h"
#include "KidoVirtioMTLChunkHash.h"
#include <stdlib.h>
#include <string.h>

/* Apple Metal pixel format table aligned with Metal SDK and kido-vk-worker vk_gfx_util.c. */
static const KidoVirtioMTLPixelFormatInfo kPixelFormats[] = {
    /* 8-bit formats */
    {   1u,  1u, 1u, 1u, 0u, 0u, 0u, 0u }, /* A8Unorm */
    {  10u,  1u, 1u, 1u, 0u, 0u, 0u, 0u }, /* R8Unorm */
    {  11u,  1u, 1u, 1u, 0u, 0u, 0u, 0u }, /* R8Unorm_sRGB */
    {  12u,  1u, 1u, 1u, 0u, 0u, 0u, 0u }, /* R8Snorm */
    {  13u,  1u, 1u, 1u, 0u, 0u, 0u, 0u }, /* R8Uint */
    {  14u,  1u, 1u, 1u, 0u, 0u, 0u, 0u }, /* R8Sint */

    /* 16-bit formats */
    {  20u,  2u, 1u, 1u, 0u, 0u, 0u, 0u }, /* R16Unorm */
    {  22u,  2u, 1u, 1u, 0u, 0u, 0u, 0u }, /* R16Snorm */
    {  23u,  2u, 1u, 1u, 0u, 0u, 0u, 0u }, /* R16Uint */
    {  24u,  2u, 1u, 1u, 0u, 0u, 0u, 0u }, /* R16Sint */
    {  25u,  2u, 1u, 1u, 0u, 0u, 0u, 0u }, /* R16Float */
    {  30u,  2u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RG8Unorm */
    {  31u,  2u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RG8Unorm_sRGB */
    {  32u,  2u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RG8Snorm */
    {  33u,  2u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RG8Uint */
    {  34u,  2u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RG8Sint */
    {  40u,  2u, 1u, 1u, 0u, 0u, 0u, 0u }, /* B5G6R5Unorm */
    {  41u,  2u, 1u, 1u, 0u, 0u, 0u, 0u }, /* A1BGR5Unorm */
    {  42u,  2u, 1u, 1u, 0u, 0u, 0u, 0u }, /* ABGR4Unorm */
    {  43u,  2u, 1u, 1u, 0u, 0u, 0u, 0u }, /* BGR5A1Unorm */

    /* 32-bit formats */
    {  53u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* R32Uint */
    {  54u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* R32Sint */
    {  55u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* R32Float */
    {  60u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RG16Unorm */
    {  62u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RG16Snorm */
    {  63u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RG16Uint */
    {  64u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RG16Sint */
    {  65u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RG16Float */
    {  70u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGBA8Unorm */
    {  71u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGBA8Unorm_sRGB */
    {  72u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGBA8Snorm */
    {  73u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGBA8Uint */
    {  74u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGBA8Sint */
    {  80u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* BGRA8Unorm */
    {  81u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* BGRA8Unorm_sRGB */
    {  90u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGB10A2Unorm */
    {  91u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGB10A2Uint */
    {  92u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RG11B10Float */
    {  93u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGB9E5Float */
    {  94u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* BGR10A2Unorm */

    /* Apple XR10 extended-range sRGB formats */
    { 552u,  8u, 1u, 1u, 0u, 0u, 0u, 0u }, /* BGRA10_XR */
    { 553u,  8u, 1u, 1u, 0u, 0u, 0u, 0u }, /* BGRA10_XR_sRGB */
    { 554u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* BGR10_XR */
    { 555u,  4u, 1u, 1u, 0u, 0u, 0u, 0u }, /* BGR10_XR_sRGB */

    /* 64-bit formats */
    { 103u,  8u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RG32Uint */
    { 104u,  8u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RG32Sint */
    { 105u,  8u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RG32Float */
    { 110u,  8u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGBA16Unorm */
    { 112u,  8u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGBA16Snorm */
    { 113u,  8u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGBA16Uint */
    { 114u,  8u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGBA16Sint */
    { 115u,  8u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGBA16Float */

    /* 128-bit formats */
    { 123u, 16u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGBA32Uint */
    { 124u, 16u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGBA32Sint */
    { 125u, 16u, 1u, 1u, 0u, 0u, 0u, 0u }, /* RGBA32Float */

    /* BC compressed formats */
    { 130u,  8u, 4u, 4u, 0u, 0u, 1u, 0u }, /* BC1_RGBA */
    { 131u,  8u, 4u, 4u, 0u, 0u, 1u, 0u }, /* BC1_RGBA_sRGB */
    { 132u, 16u, 4u, 4u, 0u, 0u, 1u, 0u }, /* BC2_RGBA */
    { 133u, 16u, 4u, 4u, 0u, 0u, 1u, 0u }, /* BC2_RGBA_sRGB */
    { 134u, 16u, 4u, 4u, 0u, 0u, 1u, 0u }, /* BC3_RGBA */
    { 135u, 16u, 4u, 4u, 0u, 0u, 1u, 0u }, /* BC3_RGBA_sRGB */
    { 140u,  8u, 4u, 4u, 0u, 0u, 1u, 0u }, /* BC4_RUnorm */
    { 141u,  8u, 4u, 4u, 0u, 0u, 1u, 0u }, /* BC4_RSnorm */
    { 142u, 16u, 4u, 4u, 0u, 0u, 1u, 0u }, /* BC5_RGUnorm */
    { 143u, 16u, 4u, 4u, 0u, 0u, 1u, 0u }, /* BC5_RGSnorm */
    { 150u, 16u, 4u, 4u, 0u, 0u, 1u, 0u }, /* BC6H_RGBFloat */
    { 151u, 16u, 4u, 4u, 0u, 0u, 1u, 0u }, /* BC6H_RGBUfloat */
    { 152u, 16u, 4u, 4u, 0u, 0u, 1u, 0u }, /* BC7_RGBAUnorm */
    { 153u, 16u, 4u, 4u, 0u, 0u, 1u, 0u }, /* BC7_RGBAUnorm_sRGB */

    /* EAC / ETC2 / ASTC compressed formats */
    { 178u, 16u, 4u, 4u, 0u, 0u, 1u, 0u }, /* EAC_RGBA8 */
    { 179u, 16u, 4u, 4u, 0u, 0u, 1u, 0u }, /* EAC_RGBA8_sRGB */
    { 186u, 16u, 4u, 4u, 0u, 0u, 1u, 0u }, /* ASTC_4x4_sRGB */
    { 194u, 16u, 8u, 8u, 0u, 0u, 1u, 0u }, /* ASTC_8x8_sRGB */
    { 204u, 16u, 4u, 4u, 0u, 0u, 1u, 0u }, /* ASTC_4x4_LDR */
    { 212u, 16u, 8u, 8u, 0u, 0u, 1u, 0u }, /* ASTC_8x8_LDR */

    /* Packed 4:2:2 YUV formats */
    { 240u,  2u, 1u, 1u, 0u, 0u, 0u, 1u }, /* GBGR422 */
    { 241u,  2u, 1u, 1u, 0u, 0u, 0u, 1u }, /* BGRG422 */

    /* Depth and stencil formats */
    { 250u,  2u, 1u, 1u, 1u, 0u, 0u, 0u }, /* Depth16Unorm */
    { 252u,  4u, 1u, 1u, 1u, 0u, 0u, 0u }, /* Depth32Float */
    { 253u,  1u, 1u, 1u, 0u, 1u, 0u, 0u }, /* Stencil8 */
    { 255u,  4u, 1u, 1u, 1u, 1u, 0u, 0u }, /* Depth24Unorm_Stencil8 */
    { 260u,  8u, 1u, 1u, 1u, 1u, 0u, 0u }, /* Depth32Float_Stencil8 */

    /* IOSurface 2-plane YCbCr formats */
    { 500u,  1u, 1u, 1u, 0u, 0u, 0u, 1u }, /* YCBCR8_420_2P */
    { 505u,  2u, 1u, 1u, 0u, 0u, 0u, 1u }, /* YCBCR10_420_2P */
};

const KidoVirtioMTLPixelFormatInfo *
KidoVirtioMTLGetPixelFormatInfo(NSUInteger pixelFormat)
{
    size_t count = sizeof(kPixelFormats) / sizeof(kPixelFormats[0]);
    for (size_t i = 0; i < count; i++) {
        if (kPixelFormats[i].pixelFormat == pixelFormat)
            return &kPixelFormats[i];
    }
    return NULL;
}

NSUInteger
KidoVirtioMTLFourCCToPixelFormat(uint32_t fourcc)
{
    switch (fourcc) {
    case 0x42475241u: /* 'BGRA' */
        return 80u;   /* MTLPixelFormatBGRA8Unorm */
    case 0x52474241u: /* 'RGBA' */
        return 70u;   /* MTLPixelFormatRGBA8Unorm */
    case 0x6C313052u: /* 'l10r' (kCVPixelFormatType_ARGB2101010LEPacked) */
    case 0x4C313052u: /* 'L10R' */
        return 94u;   /* MTLPixelFormatBGR10A2Unorm */
    case 0x5231304Bu: /* 'R10K' */
    case 0x72323130u: /* 'r210' */
        return 90u;   /* MTLPixelFormatRGB10A2Unorm */
    case 0x77333072u: /* 'w30r' (kCVPixelFormatType_30RGBLEPackedWideGamut, 4 bpp) */
        return 554u;  /* MTLPixelFormatBGR10_XR */
    case 0x77343061u: /* 'w40a' (kCVPixelFormatType_40ARGBLEWideGamut, 8 bpp) */
        return 552u;  /* MTLPixelFormatBGRA10_XR */
    case 0x52476841u: /* 'RGhA' (kCVPixelFormatType_64RGBAHalf) */
        return 115u;  /* MTLPixelFormatRGBA16Float */
    case 0x52476641u: /* 'RGfA' (kCVPixelFormatType_128RGBAFloat) */
        return 125u;  /* MTLPixelFormatRGBA32Float */
    case 0x6C363472u: /* 'l64r' (kCVPixelFormatType_64RGBALE) */
        return 110u;  /* MTLPixelFormatRGBA16Unorm */
    case 0x34323076u: /* '420v' */
    case 0x34323066u: /* '420f' */
        return 500u;  /* MTL_FMT_YCBCR8_420_2P */
    case 0x78343230u: /* 'x420' */
    case 0x78663230u: /* 'xf20' */
        return 505u;  /* MTL_FMT_YCBCR10_420_2P */
    case 0x4C303038u: /* 'L008' */
        return 10u;   /* MTLPixelFormatR8Unorm */
    case 0x32433038u: /* '2C08' */
        return 30u;   /* MTLPixelFormatRG8Unorm */
    case 0x4C303136u: /* 'L016' */
        return 20u;   /* MTLPixelFormatR16Unorm */
    case 0x32433136u: /* '2C16' */
        return 60u;   /* MTLPixelFormatRG16Unorm */
    default:
        return 0u;
    }
}

uint32_t
KvmNormalizeTextureUsage(uint32_t usage, const KidoVirtioMTLPixelFormatInfo *fi,
                         uint32_t storageMode, uint32_t sampleCount, BOOL forIOSurface)
{
    if (usage == 0u) {
        /* MTLTextureUsageUnknown means all valid usages for the pixel format. */
        if (fi && fi->isCompressed)
            usage = 0x1u | 0x10u; /* ShaderRead | PixelFormatView */
        else if (fi && (fi->isDepth || fi->isStencil))
            usage = 0x1u | 0x4u | 0x10u;
        else
            usage = 0x1u | 0x4u | 0x10u | ((storageMode != MTLStorageModeMemoryless && sampleCount == 1u) ? 0x2u : 0u);
    }
    if (forIOSurface && fi && !fi->isCompressed) {
        usage |= 0x1u | 0x4u | 0x10u;
        if (!fi->isDepth && !fi->isStencil &&
            storageMode != MTLStorageModeMemoryless && sampleCount == 1u) {
            usage |= 0x2u;
        }
    }
    return usage;
}

typedef struct KvmRegionLayout {
    uint64_t tightRow;
    uint64_t rowStride;
    uint64_t imgStride;
    uint64_t hBlocks;
    uint64_t blockH;
    uint64_t depth;
    size_t totalLen;
} KvmRegionLayout;

static BOOL
KvmComputeRegionLayout(NSUInteger pixelFormat, MTLRegion region,
                       NSUInteger bytesPerRow, NSUInteger bytesPerImage,
                       KvmRegionLayout *out)
{
    if (!out || region.size.width == 0u || region.size.height == 0u)
        return NO;

    const KidoVirtioMTLPixelFormatInfo *fi = KidoVirtioMTLGetPixelFormatInfo(pixelFormat);
    uint64_t bw = fi ? fi->blockWidth : 1u;
    uint64_t bh = fi ? fi->blockHeight : 1u;
    uint64_t bpb = fi ? fi->bytesPerBlock : 4u;

    uint64_t wBlocks = ((uint64_t)region.size.width + bw - 1u) / bw;
    uint64_t hBlocks = ((uint64_t)region.size.height + bh - 1u) / bh;
    uint64_t depth = region.size.depth > 0u ? (uint64_t)region.size.depth : 1u;
    if (wBlocks == 0u || hBlocks == 0u || wBlocks > UINT64_MAX / bpb)
        return NO;

    uint64_t tightRow = wBlocks * bpb;
    uint64_t rowStride = bytesPerRow > 0u ? (uint64_t)bytesPerRow : tightRow;
    if (hBlocks > 1u && rowStride < tightRow)
        return NO;
    if (hBlocks > 1u && rowStride > UINT64_MAX / (hBlocks - 1u))
        return NO;

    uint64_t priorRows = (hBlocks > 1u) ? ((hBlocks - 1u) * rowStride) : 0u;
    if (priorRows > UINT64_MAX - tightRow)
        return NO;
    uint64_t imgTightLen = priorRows + tightRow;

    uint64_t imgStride = 0u;
    if (bytesPerImage > 0u) {
        imgStride = (uint64_t)bytesPerImage;
    } else {
        if (rowStride > UINT64_MAX / hBlocks)
            return NO;
        imgStride = rowStride * hBlocks;
    }
    if (depth > 1u && imgStride < imgTightLen)
        return NO;
    if (depth > 1u && imgStride > UINT64_MAX / (depth - 1u))
        return NO;

    uint64_t priorSlices = (depth > 1u) ? ((depth - 1u) * imgStride) : 0u;
    if (priorSlices > UINT64_MAX - imgTightLen)
        return NO;
    uint64_t total = priorSlices + imgTightLen;
    if (total == 0u || total > (uint64_t)SIZE_MAX)
        return NO;

    out->tightRow = tightRow;
    out->rowStride = rowStride;
    out->imgStride = imgStride;
    out->hBlocks = hBlocks;
    out->blockH = bh;
    out->depth = depth;
    out->totalLen = (size_t)total;
    return YES;
}

static BOOL
KvmComputePlaneSpan(KidoVirtioMTLTexture *root, uint32_t effBpr,
                    uint64_t *outTightRow, uint64_t *outHBlocks,
                    uint64_t *outNeededBytes)
{
    if (!root || effBpr == 0u || root->_width == 0u || root->_height == 0u)
        return NO;
    const KidoVirtioMTLPixelFormatInfo *fi = KidoVirtioMTLGetPixelFormatInfo(root->_pixelFormat);
    uint64_t bw = fi ? fi->blockWidth : 1u;
    uint64_t bh = fi ? fi->blockHeight : 1u;
    uint64_t bpb = fi ? fi->bytesPerBlock : 4u;
    if (bw == 0u || bh == 0u || bpb == 0u)
        return NO;

    uint64_t wBlocks = ((uint64_t)root->_width + bw - 1u) / bw;
    uint64_t hBlocks = ((uint64_t)root->_height + bh - 1u) / bh;
    if (wBlocks == 0u || hBlocks == 0u || wBlocks > UINT64_MAX / bpb)
        return NO;
    uint64_t tightRow = wBlocks * bpb;
    if ((uint64_t)effBpr < tightRow)
        return NO;
    if (hBlocks > 1u && (uint64_t)effBpr > UINT64_MAX / (hBlocks - 1u))
        return NO;
    uint64_t prior = (hBlocks > 1u) ? ((hBlocks - 1u) * (uint64_t)effBpr) : 0u;
    if (prior > UINT64_MAX - tightRow)
        return NO;
    uint64_t needed = prior + tightRow;
    if (tightRow > (uint64_t)SIZE_MAX || hBlocks > (uint64_t)SIZE_MAX ||
        tightRow > (uint64_t)SIZE_MAX / hBlocks) {
        return NO;
    }

    if (outTightRow) *outTightRow = tightRow;
    if (outHBlocks) *outHBlocks = hBlocks;
    if (outNeededBytes) *outNeededBytes = needed;
    return YES;
}

static void
KvmStoreSyncedSeedAcrossPlanes(KidoVirtioMTLTexture *root, uint32_t seed,
                               BOOL onlyMatchingPreSeed, uint32_t preSeed)
{
    if (!root || !root->_iosurface || !root->_hasIOSurfaceToken)
        return;
    (void)KvmIOSurfaceStoreSyncedSeed(root->_iosurface, root->_iosurfacePlane, seed);
    uint8_t tok[KMTL_IOSURFACE_TOKEN_LEN];
    for (NSUInteger p = 0u; p < 4u; p++) {
        if (p == root->_iosurfacePlane)
            continue;
        if (!KvmIOSurfaceLookupToken(root->_iosurface, p, tok))
            continue;
        if (onlyMatchingPreSeed) {
            uint32_t otherSeed = 0u;
            if (KvmIOSurfaceLookupSyncedSeed(root->_iosurface, p, &otherSeed) &&
                otherSeed != preSeed) {
                continue;
            }
        }
        (void)KvmIOSurfaceStoreSyncedSeed(root->_iosurface, p, seed);
    }
}

/* --- KidoVirtioMTLTexture --- */

@implementation KidoVirtioMTLTexture

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
                        handle:(uint64_t)handle
                 allocatedSize:(uint64_t)allocatedSize
                          desc:(const struct kmtl_texture_desc *)desc
                        parent:(KidoVirtioMTLTexture *)parent
{
    self = [super init];
    if (!self)
        return nil;

    _device = KVM_RETAIN(device);
    _parent = parent ? KVM_RETAIN(parent) : nil;
    _parentBuffer = nil;
    _parentBufferOffset = 0;
    _parentBufferBytesPerRow = 0;
    _parentBufferBytesPerImage = 0;
    _aliasBuf = nil;
    _aliasBufOffset = 0;
    _aliasBufBytesPerRow = 0;
    _aliasBufBytesPerImage = 0;
    _aliasBufSpan = 0;
    _heap = nil;
    _heapOffset = 0;
    _heapAllocSize = 0;
    _heapRangeActive = NO;
    _aliasable = NO;
    _heapLiveSlab = NULL;
    _heapLiveSlot = 0u;
    _linearAliasSyncedGen = 0ULL;
    _linearAliasLocalDirtyGen = 0ULL;
    _handle = handle;
    _allocationID = KvmNextAllocationID();
    _allocatedSize = allocatedSize;
    _purgeableState = 2u; /* MTLPurgeableStateNonVolatile */
    _swizzle = KvmIdentitySwizzle();
    if (desc) {
        _textureType = desc->texture_type;
        _pixelFormat = desc->pixel_format;
        _width = desc->width;
        _height = desc->height;
        _depth = desc->depth;
        _mipmapLevelCount = desc->mipmap_level_count;
        _sampleCount = desc->sample_count;
        _arrayLength = desc->array_length;
        _usage = desc->usage;
        _storageMode = desc->storage_mode;
        _resourceOptions = desc->resource_options;
        _parentRelativeLevel = desc->base_level;
        _parentRelativeSlice = desc->base_slice;
        if (desc->flags & KMTL_TEX_DESC_FLAG_SWIZZLE) {
            _swizzle.red = desc->swizzle[0];
            _swizzle.green = desc->swizzle[1];
            _swizzle.blue = desc->swizzle[2];
            _swizzle.alpha = desc->swizzle[3];
        }
    }
    _iosurface = NULL;
    _iosurfaceRetained = NO;
    _iosurfacePlane = 0;
    _iosurfaceBytesPerRow = 0;
    _lastIOSurfaceSeed = 0;
    _iosurfaceNeedsUpload = NO;
    _hasIOSurfaceToken = NO;
    _iosurfaceNeedsCPUReadback = NO;
    _explicitShaderWrite = ((_usage & 0x2u) != 0u);
    _iosurfaceCheckDMAContent = NO;
    _iosurfaceGPUWritten = NO;
    _iosurfaceHasSyncedHash = NO;
    _iosurfaceSyncedHash = 0ULL;
    memset(_iosurfaceToken, 0, sizeof(_iosurfaceToken));
    _label = nil;
    return self;
}

- (void)dealloc
{
    if (_heap && _heapLiveSlab) {
        KvmWeakTexSlab *slab = _heapLiveSlab;
        uint8_t slot = _heapLiveSlot;
        _heapLiveSlab = NULL;
        _heapLiveSlot = 0u;
        [_heap kidoUntrackLiveTextureSlab:slab slot:slot];
    }

    if (_heap && _heapRangeActive) {
        _heapRangeActive = NO;
        [_heap kidoReleaseRangeOffset:_heapOffset size:_heapAllocSize];
    }

    if (_device && _handle != 0) {
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_DESTROY_TEXTURE;
        req.handle = _handle;
        [_device kidoRPC:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        if (_device->_allocatedBytes >= _allocatedSize)
            __atomic_sub_fetch(&_device->_allocatedBytes, _allocatedSize, __ATOMIC_RELAXED);
        _handle = 0;
    }

    if (_iosurface && _iosurfaceRetained && !KvmIOSurfaceIsKidoABI(_iosurface) && !KidoVirtioMTLGetTransportOps()) {
        CFRelease((CFTypeRef)_iosurface);
    }
    _iosurface = NULL;
    _iosurfaceRetained = NO;

    KVM_RELEASE(_label);
    _label = nil;
    KVM_RELEASE(_aliasBuf);
    _aliasBuf = nil;
    KVM_RELEASE(_heap);
    _heap = nil;
    KVM_RELEASE(_parentBuffer);
    _parentBuffer = nil;
    KVM_RELEASE(_parent);
    _parent = nil;
    KVM_RELEASE(_device);
    _device = nil;
    KVM_SUPER_DEALLOC();
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLTexture") == 0 ||
               strcmp(pn, "MTLTextureSPI") == 0 ||
               strcmp(pn, "MTLResource") == 0 ||
               strcmp(pn, "MTLResourceSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (uint64_t)kidoHandle { return _handle; }

- (NSUInteger)kidoTotalSliceCount
{
    NSUInteger slices = _arrayLength > 0u ? _arrayLength : 1u;
    if (_textureType == MTLTextureTypeCube || _textureType == MTLTextureTypeCubeArray) {
        if (slices > NSUIntegerMax / 6u)
            return NSUIntegerMax;
        slices *= 6u;
    }
    return slices;
}

- (KidoVirtioMTLTexture *)kidoLinearAliasRoot
{
    KidoVirtioMTLTexture *root = _parent ? (KidoVirtioMTLTexture *)[_parent rootResource] : self;
    if (!root || !root->_aliasBuf || root->_handle == 0ULL)
        return nil;
    if ([root->_aliasBuf kidoHandle] == 0ULL || root->_sampleCount > 1u ||
        root->_storageMode == MTLStorageModeMemoryless)
        return nil;
    return root;
}

- (uint64_t)kidoLinearAliasCurrentDirtyGen
{
    KidoVirtioMTLTexture *root = [self kidoLinearAliasRoot];
    if (!root)
        return 0ULL;
    if (root->_heapLiveSlab) {
        return __atomic_load_n(&root->_heapLiveSlab->slots[root->_heapLiveSlot].dirtyGen,
                               __ATOMIC_ACQUIRE);
    }
    return __atomic_load_n(&root->_linearAliasLocalDirtyGen, __ATOMIC_ACQUIRE);
}

- (BOOL)kidoNeedsLinearAliasB2TSync
{
    KidoVirtioMTLTexture *root = [self kidoLinearAliasRoot];
    if (!root)
        return NO;
    uint64_t curGen = [root kidoLinearAliasCurrentDirtyGen];
    uint64_t syncedGen = __atomic_load_n(&root->_linearAliasSyncedGen, __ATOMIC_ACQUIRE);
    return curGen != syncedGen;
}

- (void)kidoMarkLinearAliasSyncedToGen:(uint64_t)gen
{
    KidoVirtioMTLTexture *root = [self kidoLinearAliasRoot];
    if (!root)
        return;
    uint64_t prev = __atomic_load_n(&root->_linearAliasSyncedGen, __ATOMIC_RELAXED);
    while (gen > prev) {
        if (__atomic_compare_exchange_n(&root->_linearAliasSyncedGen, &prev, gen,
                                        true, __ATOMIC_RELEASE, __ATOMIC_RELAXED)) {
            break;
        }
    }
}

- (void)kidoMarkLinearAliasDirty
{
    KidoVirtioMTLTexture *root = [self kidoLinearAliasRoot];
    if (!root)
        return;
    if (root->_heapLiveSlab) {
        __atomic_add_fetch(&root->_heapLiveSlab->slots[root->_heapLiveSlot].dirtyGen,
                           1ULL, __ATOMIC_RELEASE);
    } else {
        __atomic_add_fetch(&root->_linearAliasLocalDirtyGen, 1ULL, __ATOMIC_RELEASE);
    }
}

- (BOOL)kidoBuildLinearAliasSyncToBuffer:(BOOL)texToBuf
                         wrapBlitEncoder:(BOOL)wrapBlit
                                outBytes:(uint8_t **)outBytes
                                  outLen:(size_t *)outLen
{
    if (!outBytes || !outLen)
        return NO;
    *outBytes = NULL;
    *outLen = 0u;

    KidoVirtioMTLTexture *root = [self kidoLinearAliasRoot];
    if (!root)
        return NO;

    KidoVirtioMTLBuffer *buf = root->_aliasBuf;
    uint64_t bufHandle = [buf kidoHandle];
    uint64_t baseOff = [buf kidoBaseOffset] + (uint64_t)root->_aliasBufOffset;
    uint64_t texHandle = root->_handle;
    if (bufHandle == 0ULL || texHandle == 0ULL)
        return NO;

    NSUInteger slices = [root kidoTotalSliceCount];
    NSUInteger depth = root->_depth > 0u ? root->_depth : 1u;
    uint64_t bpr = (uint64_t)root->_aliasBufBytesPerRow;
    uint64_t bpi = (uint64_t)root->_aliasBufBytesPerImage;

    BOOL splitDepthSlices = (depth > 1u && bpr > 0ULL && (bpi % bpr) != 0ULL);
    size_t cmdCount = splitDepthSlices ? (size_t)(slices * depth) : (size_t)slices;
    if (cmdCount == 0u || cmdCount > 65536u)
        return NO;

    size_t hdrBytes = wrapBlit ? (2u * sizeof(struct kmtl_cmd_hdr)) : 0u;
    size_t bodyBytes = cmdCount * sizeof(struct kmtl_cmd_blit_buf_tex);
    size_t totalBytes = hdrBytes + bodyBytes;
    uint8_t *raw = (uint8_t *)malloc(totalBytes);
    if (!raw)
        return NO;

    size_t pos = 0u;
    if (wrapBlit) {
        struct kmtl_cmd_hdr bh;
        memset(&bh, 0, sizeof(bh));
        bh.op = KMTL_CMD_BEGIN_BLIT;
        bh.size = (uint32_t)sizeof(bh);
        memcpy(raw + pos, &bh, sizeof(bh));
        pos += sizeof(bh);
    }

    uint16_t op = texToBuf ? KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER
                           : KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE;
    if (splitDepthSlices) {
        for (NSUInteger s = 0u; s < slices; s++) {
            for (NSUInteger z = 0u; z < depth; z++) {
                struct kmtl_cmd_blit_buf_tex cmd;
                memset(&cmd, 0, sizeof(cmd));
                cmd.hdr.op = op;
                cmd.hdr.size = (uint32_t)sizeof(cmd);
                cmd.buf_handle = bufHandle;
                cmd.buf_offset = baseOff + ((uint64_t)(s * depth + z)) * bpi;
                cmd.bytes_per_row = bpr;
                cmd.bytes_per_image = 0ULL;
                cmd.tex_handle = texHandle;
                cmd.slice = (uint32_t)s;
                cmd.level = 0u;
                cmd.ox = 0u;
                cmd.oy = 0u;
                cmd.oz = (uint32_t)z;
                cmd.w = (uint32_t)root->_width;
                cmd.h = (uint32_t)root->_height;
                cmd.d = 1u;
                memcpy(raw + pos, &cmd, sizeof(cmd));
                pos += sizeof(cmd);
            }
        }
    } else {
        uint64_t sliceStride = (depth > 1u) ? (bpi * (uint64_t)depth) : bpi;
        for (NSUInteger s = 0u; s < slices; s++) {
            struct kmtl_cmd_blit_buf_tex cmd;
            memset(&cmd, 0, sizeof(cmd));
            cmd.hdr.op = op;
            cmd.hdr.size = (uint32_t)sizeof(cmd);
            cmd.buf_handle = bufHandle;
            cmd.buf_offset = baseOff + (uint64_t)s * sliceStride;
            cmd.bytes_per_row = bpr;
            cmd.bytes_per_image = (depth > 1u) ? bpi : 0ULL;
            cmd.tex_handle = texHandle;
            cmd.slice = (uint32_t)s;
            cmd.level = 0u;
            cmd.ox = 0u;
            cmd.oy = 0u;
            cmd.oz = 0u;
            cmd.w = (uint32_t)root->_width;
            cmd.h = (uint32_t)root->_height;
            cmd.d = (uint32_t)depth;
            memcpy(raw + pos, &cmd, sizeof(cmd));
            pos += sizeof(cmd);
        }
    }

    if (wrapBlit) {
        struct kmtl_cmd_hdr eh;
        memset(&eh, 0, sizeof(eh));
        eh.op = KMTL_CMD_END_ENCODER;
        eh.size = (uint32_t)sizeof(eh);
        memcpy(raw + pos, &eh, sizeof(eh));
        pos += sizeof(eh);
    }

    *outBytes = raw;
    *outLen = pos;
    return YES;
}

- (id)device { return _device; }
- (NSUInteger)textureType { return _textureType; }
- (NSUInteger)pixelFormat { return _pixelFormat; }
- (NSUInteger)width { return _width; }
- (NSUInteger)height { return _height; }
- (NSUInteger)depth { return _depth; }
- (NSUInteger)mipmapLevelCount { return _mipmapLevelCount; }
- (NSUInteger)sampleCount { return _sampleCount; }
- (NSUInteger)arrayLength { return _arrayLength; }
- (NSUInteger)usage { return _usage; }
- (NSUInteger)storageMode { return _storageMode; }
- (NSUInteger)cpuCacheMode { return _resourceOptions & 0x0Fu; }
- (NSUInteger)hazardTrackingMode { return (_resourceOptions & 0x300u) >> 8; }
- (NSUInteger)resourceOptions { return _resourceOptions; }
- (NSUInteger)unfilteredResourceOptions { return _resourceOptions; }
- (NSUInteger)protectionOptions { return 0u; }
- (NSUInteger)allocatedSize { return (NSUInteger)_allocatedSize; }

- (NSUInteger)bytesPerRow
{
    if (_iosurfaceBytesPerRow > 0)
        return _iosurfaceBytesPerRow;
    if (_parentBufferBytesPerRow > 0)
        return _parentBufferBytesPerRow;
    const KidoVirtioMTLPixelFormatInfo *fi = KidoVirtioMTLGetPixelFormatInfo(_pixelFormat);
    NSUInteger bpb = fi ? fi->bytesPerBlock : 4u;
    NSUInteger bw = fi ? fi->blockWidth : 1u;
    return ((_width + bw - 1u) / bw) * bpb;
}

- (id)parentTexture { return _parent; }
- (NSUInteger)parentRelativeLevel { return _parentRelativeLevel; }
- (NSUInteger)parentRelativeSlice { return _parentRelativeSlice; }
- (id)rootResource { return _parent ? [_parent rootResource] : self; }
- (id)buffer { return _parent ? [_parent buffer] : _parentBuffer; }
- (NSUInteger)bufferOffset { return _parent ? [_parent bufferOffset] : _parentBufferOffset; }
- (NSUInteger)bufferBytesPerRow { return _parent ? [_parent bufferBytesPerRow] : _parentBufferBytesPerRow; }
- (id)heap { return _parent ? [_parent heap] : _heap; }
- (NSUInteger)heapOffset
{
    if (_parent)
        return [_parent heapOffset];
    return (_heap && _heap->_type == 1u) ? _heapOffset : 0u;
}
- (BOOL)isAliasable
{
    if (_parent)
        return [_parent isAliasable];
    if (_parentBuffer)
        return [_parentBuffer isAliasable];
    if (_heap)
        return [_heap kidoIsResourceAliasableFlag:&_aliasable];
    return _aliasable;
}

- (void)makeAliasable
{
    if (_parent || _parentBuffer)
        return;
    if (_heap) {
        [_heap kidoMakeResourceAliasableActiveFlag:&_heapRangeActive
                                     aliasableFlag:&_aliasable
                                            offset:_heapOffset
                                              size:_heapAllocSize];
    }
}

- (BOOL)isFramebufferOnly { return NO; }
- (BOOL)isShareable { return _iosurface != NULL; }
- (uint64_t)allocationID { return _allocationID; }
- (NSUInteger)resourceIndex { return (NSUInteger)_handle; }
- (BOOL)isComplete { return YES; }
- (BOOL)isWriteComplete { return YES; }
- (BOOL)isPurgeable { return _purgeableState == 3u || _purgeableState == 4u; }
- (void)waitUntilComplete {}
- (BOOL)doesAliasResource:(id)resource { return KvmResourcesAlias(self, resource); }
- (BOOL)doesAliasAllResources:(const id *)resources count:(NSUInteger)count
{
    return KvmResourceAliasesAll(self, resources, count);
}
- (BOOL)doesAliasAnyResources:(const id *)resources count:(NSUInteger)count
{
    return KvmResourceAliasesAny(self, resources, count);
}
- (void)didModifyData {}

- (NSUInteger)setPurgeableState:(NSUInteger)state
{
    NSUInteger prev = _purgeableState;
    if (state >= 2u && state <= 4u)
        _purgeableState = state;
    return prev;
}
- (int)responsibleProcess { return 0; }
- (void)setResponsibleProcess:(int)pid { (void)pid; }
- (int)setOwnerWithIdentity:(unsigned int)task_id_token { (void)task_id_token; return KERN_SUCCESS; }
- (MTLResourceID)gpuResourceID { MTLResourceID rid = { _handle }; return rid; }
- (MTLTextureSwizzleChannels)swizzle { return _swizzle; }
- (unsigned int)swizzleKey
{
    return ((unsigned int)_swizzle.red) |
           ((unsigned int)_swizzle.green << 8) |
           ((unsigned int)_swizzle.blue << 16) |
           ((unsigned int)_swizzle.alpha << 24);
}
- (BOOL)canGenerateMipmapLevels { return YES; }
- (void *)iosurface { return _parent ? [_parent iosurface] : _iosurface; }
- (NSUInteger)iosurfacePlane { return _parent ? [_parent iosurfacePlane] : _iosurfacePlane; }
- (NSString *)label { return _label; }

- (void)setLabel:(NSString *)label
{
    NSString *copy = [label copy];
    KVM_RELEASE(_label);
    _label = copy;
}

- (BOOL)kidoComputeZeroContentHash:(uint64_t *)outHash
{
    if (!outHash || _width == 0u || _height == 0u)
        return NO;
    const KidoVirtioMTLPixelFormatInfo *fi = KidoVirtioMTLGetPixelFormatInfo(_pixelFormat);
    uint64_t bw = fi ? fi->blockWidth : 1u;
    uint64_t bh = fi ? fi->blockHeight : 1u;
    uint64_t bpb = fi ? fi->bytesPerBlock : 4u;
    if (bw == 0u || bh == 0u || bpb == 0u)
        return NO;
    uint64_t wBlocks = ((uint64_t)_width + bw - 1u) / bw;
    uint64_t hBlocks = ((uint64_t)_height + bh - 1u) / bh;
    if (wBlocks == 0u || hBlocks == 0u || wBlocks > UINT64_MAX / bpb)
        return NO;
    uint64_t tightRow = wBlocks * bpb;
    if (tightRow > (uint64_t)SIZE_MAX / hBlocks)
        return NO;
    *outHash = KvmZeroChunkHash64((size_t)(tightRow * hBlocks));
    return YES;
}

- (void)kidoMarkIOSurfaceGPUWritten
{
    KidoVirtioMTLTexture *root = _parent ? (KidoVirtioMTLTexture *)[_parent rootResource] : self;
    if (!root || !root->_iosurface)
        return;

    root->_iosurfaceGPUWritten = YES;
    root->_iosurfaceHasSyncedHash = NO;
    root->_iosurfaceSyncedHash = 0ULL;
    if (root->_hasIOSurfaceToken && root->_iosurfaceCheckDMAContent) {
        KvmIOSurfaceSyncState gst;
        gst.version = KVM_IOSURF_SYNC_VERSION;
        gst.flags = KVM_IOSURF_SYNC_GPU_WRITTEN;
        gst.contentHash = 0ULL;
        (void)KvmIOSurfaceStoreSyncState(root->_iosurface, root->_iosurfacePlane, &gst);
    }

    if (root->_hasIOSurfaceToken && root->_device && [root->_device kidoSupportsIOSurfacePageOff]) {
        uint32_t sid = KvmIOSurfaceGetID(root->_iosurface);
        if (sid != 0u) {
            const KidoVirtioMTLPixelFormatInfo *fi = KidoVirtioMTLGetPixelFormatInfo(root->_pixelFormat);
            struct kmtl_iosurface_dirty_req dreq;
            memset(&dreq, 0, sizeof(dreq));
            dreq.surface_id = sid;
            dreq.plane = (uint32_t)root->_iosurfacePlane;
            dreq.pixel_format = (uint32_t)root->_pixelFormat;
            dreq.width = (uint32_t)root->_width;
            dreq.height = (uint32_t)root->_height;
            dreq.bytes_per_row = (uint32_t)[root bytesPerRow];
            dreq.bytes_per_element = (uint32_t)(fi ? fi->bytesPerBlock : 4u);
            dreq.flags = 0u;
            memcpy(dreq.token, root->_iosurfaceToken, KMTL_IOSURFACE_TOKEN_LEN);

            uint32_t newSeed = 0u;
            uint64_t gen = 0ULL;
            if ([root->_device kidoMarkIOSurfaceDirty:&dreq outNewSeed:&newSeed outGen:&gen] == KERN_SUCCESS) {
                root->_lastIOSurfaceSeed = newSeed;
                root->_iosurfaceNeedsUpload = NO;
                root->_iosurfaceNeedsCPUReadback = NO;
                return;
            }
        }
        /* Kernel pageOff dirty-mark failed or surface lacks a global ID: fall back
         * to userspace CPU readback so GPU-to-CPU sync is never lost. */
        root->_iosurfaceNeedsCPUReadback = YES;
    }

    uint32_t curSeed = KvmIOSurfaceGetSeed(root->_iosurface);
    root->_lastIOSurfaceSeed = curSeed;
    root->_iosurfaceNeedsUpload = NO;
    KvmStoreSyncedSeedAcrossPlanes(root, curSeed, NO, 0u);
}

- (void)kidoSyncFromIOSurfaceIfNeeded
{
    KidoVirtioMTLTexture *root = _parent ? (KidoVirtioMTLTexture *)[_parent rootResource] : self;
    if (!root || !root->_iosurface)
        return;

    uint32_t curSeed = KvmIOSurfaceGetSeed(root->_iosurface);
    BOOL seedChanged = NO;
    BOOL forceUpload = NO;
    BOOL checkContent = NO;
    BOOL haveSyncedHash = root->_iosurfaceHasSyncedHash;
    uint64_t syncedHash = root->_iosurfaceSyncedHash;

    if (root->_hasIOSurfaceToken) {
        uint32_t syncedSeed = root->_lastIOSurfaceSeed;
        (void)KvmIOSurfaceLookupSyncedSeed(root->_iosurface, root->_iosurfacePlane, &syncedSeed);
        if (curSeed != syncedSeed) {
            seedChanged = YES;
        } else {
            root->_lastIOSurfaceSeed = syncedSeed;
            if (!root->_iosurfaceCheckDMAContent)
                return;
            BOOL gpuWritten = root->_iosurfaceGPUWritten;
            KvmIOSurfaceSyncState st;
            if (KvmIOSurfaceLookupSyncState(root->_iosurface, root->_iosurfacePlane, &st)) {
                gpuWritten = ((st.flags & KVM_IOSURF_SYNC_GPU_WRITTEN) != 0u);
                haveSyncedHash = ((st.flags & KVM_IOSURF_SYNC_HAS_HASH) != 0u);
                syncedHash = st.contentHash;
                root->_iosurfaceGPUWritten = gpuWritten;
                root->_iosurfaceHasSyncedHash = haveSyncedHash;
                root->_iosurfaceSyncedHash = syncedHash;
            }
            if (gpuWritten)
                return;
            checkContent = YES;
        }
    } else if (root->_iosurfaceNeedsUpload) {
        forceUpload = YES;
    } else if (curSeed != root->_lastIOSurfaceSeed) {
        seedChanged = YES;
    } else {
        if (!root->_iosurfaceCheckDMAContent || root->_iosurfaceGPUWritten)
            return;
        checkContent = YES;
    }

    uint32_t bpr = 0;
    size_t allocSz = 0;
    void *base = KvmIOSurfaceLockBase(root->_iosurface, root->_iosurfacePlane, YES, &bpr, &allocSz);
    if (!base)
        return;

    uint32_t effBpr = bpr ? bpr : root->_iosurfaceBytesPerRow;
    uint64_t tightRow = 0ULL, hBlocks = 0ULL, neededBytes = 0ULL;
    BOOL spanOK = KvmComputePlaneSpan(root, effBpr, &tightRow, &hBlocks, &neededBytes) &&
                  (allocSz == 0u || neededBytes <= (uint64_t)allocSz);

    uint64_t curHash = 0ULL;
    BOOL haveCurHash = NO;
    if (spanOK && root->_iosurfaceCheckDMAContent) {
        curHash = KvmChunkHashStrided64((const uint8_t *)base,
                                        (size_t)tightRow,
                                        (size_t)hBlocks,
                                        (size_t)effBpr);
        haveCurHash = YES;
    }

    BOOL needUpload = (seedChanged || forceUpload);
    if (!needUpload && checkContent) {
        if (!haveCurHash || !haveSyncedHash || curHash != syncedHash)
            needUpload = YES;
    }

    if (needUpload && spanOK) {
        MTLRegion r = { { 0, 0, 0 }, { root->_width, root->_height, 1 } };
        [root replaceRegion:r mipmapLevel:0 slice:0 withBytes:base bytesPerRow:effBpr bytesPerImage:0];
        root->_lastIOSurfaceSeed = curSeed;
        root->_iosurfaceNeedsUpload = NO;
        root->_iosurfaceGPUWritten = NO;
        if (haveCurHash) {
            root->_iosurfaceHasSyncedHash = YES;
            root->_iosurfaceSyncedHash = curHash;
        }
        if (root->_hasIOSurfaceToken) {
            (void)KvmIOSurfaceStoreSyncedSeed(root->_iosurface, root->_iosurfacePlane, curSeed);
            if (root->_iosurfaceCheckDMAContent && haveCurHash) {
                KvmIOSurfaceSyncState st;
                st.version = KVM_IOSURF_SYNC_VERSION;
                st.flags = KVM_IOSURF_SYNC_HAS_HASH;
                st.contentHash = curHash;
                (void)KvmIOSurfaceStoreSyncState(root->_iosurface, root->_iosurfacePlane, &st);
            }
        }
    }
    KvmIOSurfaceUnlock(root->_iosurface, YES);
}

- (void)kidoSyncToIOSurface
{
    [self kidoSyncToIOSurfaceForce:NO];
}

- (void)kidoSyncToIOSurfaceForce:(BOOL)force
{
    KidoVirtioMTLTexture *root = _parent ? (KidoVirtioMTLTexture *)[_parent rootResource] : self;
    if (!root || !root->_iosurface)
        return;
    if (root->_hasIOSurfaceToken && root->_device && [root->_device kidoSupportsIOSurfacePageOff] &&
        !root->_iosurfaceNeedsCPUReadback) {
        if (!force)
            return;
        /* Explicit synchronizeResource: triggers a single kernel pageOff without duplicate getBytes. */
        void *base = KvmIOSurfaceLockBase(root->_iosurface, root->_iosurfacePlane, YES, NULL, NULL);
        if (base)
            KvmIOSurfaceUnlock(root->_iosurface, YES);
        return;
    }
    if (root->_hasIOSurfaceToken && !root->_iosurfaceNeedsCPUReadback && !force)
        return;

    uint32_t preSeed = KvmIOSurfaceGetSeed(root->_iosurface);
    uint32_t bpr = 0;
    size_t allocSz = 0;
    void *base = KvmIOSurfaceLockBase(root->_iosurface, root->_iosurfacePlane, NO, &bpr, &allocSz);
    if (!base)
        return;

    uint32_t effBpr = bpr ? bpr : root->_iosurfaceBytesPerRow;
    uint64_t readbackHash = 0ULL;
    BOOL haveReadbackHash = NO;
    uint64_t tightRow = 0ULL, hBlocks = 0ULL, neededBytes = 0ULL;
    if (KvmComputePlaneSpan(root, effBpr, &tightRow, &hBlocks, &neededBytes) &&
        (allocSz == 0u || neededBytes <= (uint64_t)allocSz)) {
        MTLRegion r = { { 0, 0, 0 }, { root->_width, root->_height, 1 } };
        [root getBytes:base bytesPerRow:effBpr bytesPerImage:0 fromRegion:r mipmapLevel:0 slice:0];
        if (root->_iosurfaceCheckDMAContent) {
            readbackHash = KvmChunkHashStrided64((const uint8_t *)base,
                                                 (size_t)tightRow,
                                                 (size_t)hBlocks,
                                                 (size_t)effBpr);
            haveReadbackHash = YES;
        }
    }
    KvmIOSurfaceUnlock(root->_iosurface, NO);
    uint32_t newSeed = KvmIOSurfaceGetSeed(root->_iosurface);
    root->_lastIOSurfaceSeed = newSeed;
    root->_iosurfaceNeedsUpload = NO;
    if (haveReadbackHash) {
        root->_iosurfaceGPUWritten = NO;
        root->_iosurfaceHasSyncedHash = YES;
        root->_iosurfaceSyncedHash = readbackHash;
        if (root->_hasIOSurfaceToken) {
            KvmIOSurfaceSyncState st;
            st.version = KVM_IOSURF_SYNC_VERSION;
            st.flags = KVM_IOSURF_SYNC_HAS_HASH;
            st.contentHash = readbackHash;
            (void)KvmIOSurfaceStoreSyncState(root->_iosurface, root->_iosurfacePlane, &st);
        }
    }
    KvmStoreSyncedSeedAcrossPlanes(root, newSeed, YES, preSeed);
}

- (void)kidoReplaceRegionChunk:(MTLRegion)region
                   mipmapLevel:(NSUInteger)level
                         slice:(NSUInteger)slice
                     withBytes:(const void *)pixelBytes
                   bytesPerRow:(NSUInteger)bytesPerRow
                 bytesPerImage:(NSUInteger)bytesPerImage
                       dataLen:(size_t)dataLen
{
    size_t totalLen = sizeof(struct kmtl_tex_region_req) + dataLen;
    uint8_t *payload = (uint8_t *)malloc(totalLen);
    if (!payload)
        return;

    struct kmtl_tex_region_req hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.x = (uint32_t)region.origin.x;
    hdr.y = (uint32_t)region.origin.y;
    hdr.z = (uint32_t)region.origin.z;
    hdr.width = (uint32_t)region.size.width;
    hdr.height = (uint32_t)region.size.height;
    hdr.depth = (uint32_t)(region.size.depth > 0 ? region.size.depth : 1);
    hdr.mipmap_level = (uint32_t)level;
    hdr.slice = (uint32_t)slice;
    hdr.bytes_per_row = (uint64_t)bytesPerRow;
    hdr.bytes_per_image = (uint64_t)bytesPerImage;
    hdr.data_len = (uint64_t)dataLen;

    memcpy(payload, &hdr, sizeof(hdr));
    memcpy(payload + sizeof(hdr), pixelBytes, dataLen);

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_TEXTURE_REPLACE_REGION;
    req.handle = _handle;

    [_device kidoRPC:&req inBuf:payload inLen:(uint32_t)totalLen resp:&resp outBuf:NULL outCap:0];
    free(payload);
}

- (BOOL)kidoCopyLinearAliasBufferRegion:(MTLRegion)region
                            mipmapLevel:(NSUInteger)level
                                  slice:(NSUInteger)slice
                             pixelBytes:(void *)pixelBytes
                                 layout:(const KvmRegionLayout *)layout
                               toBuffer:(BOOL)toBuffer
{
    if (!pixelBytes || !layout || layout->depth == 0ULL || layout->hBlocks == 0ULL)
        return NO;

    /* Validate region against this texture (or texture view) first. */
    NSUInteger selfMips = _mipmapLevelCount > 0u ? _mipmapLevelCount : 1u;
    NSUInteger selfSlices = [self kidoTotalSliceCount];
    NSUInteger selfDepth = _depth > 0u ? _depth : 1u;
    if (level >= selfMips || slice >= selfSlices)
        return NO;
    if (region.origin.x > _width || region.size.width > _width - region.origin.x ||
        region.origin.y > _height || region.size.height > _height - region.origin.y ||
        region.origin.z > selfDepth || layout->depth > (uint64_t)(selfDepth - region.origin.z)) {
        return NO;
    }

    NSUInteger effLevel = level;
    NSUInteger effSlice = slice;
    KidoVirtioMTLTexture *cur = self;
    while (cur->_parent) {
        if (effLevel > NSUIntegerMax - cur->_parentRelativeLevel ||
            effSlice > NSUIntegerMax - cur->_parentRelativeSlice) {
            return NO;
        }
        effLevel += cur->_parentRelativeLevel;
        effSlice += cur->_parentRelativeSlice;
        cur = cur->_parent;
    }
    KidoVirtioMTLTexture *root = cur;
    if (!root || !root->_aliasBuf || effLevel != 0u)
        return NO;

    /* Never write into a read-only noCopy or read-only IOSurface backing buffer. */
    if (toBuffer && (root->_aliasBuf->_noCopyReadOnly || root->_aliasBuf->_iosurfaceReadOnly))
        return NO;

    void *bufBase = [root->_aliasBuf kidoRawCPUContents];
    if (!bufBase)
        return NO;

    NSUInteger rootSlices = [root kidoTotalSliceCount];
    NSUInteger rootDepth = root->_depth > 0u ? root->_depth : 1u;
    if (effSlice >= rootSlices ||
        region.origin.x > root->_width || region.size.width > root->_width - region.origin.x ||
        region.origin.y > root->_height || region.size.height > root->_height - region.origin.y ||
        region.origin.z > rootDepth || layout->depth > (uint64_t)(rootDepth - region.origin.z)) {
        return NO;
    }

    const KidoVirtioMTLPixelFormatInfo *selfFi = KidoVirtioMTLGetPixelFormatInfo(_pixelFormat);
    const KidoVirtioMTLPixelFormatInfo *rootFi = KidoVirtioMTLGetPixelFormatInfo(root->_pixelFormat);
    if (!selfFi || !rootFi ||
        selfFi->bytesPerBlock != rootFi->bytesPerBlock ||
        selfFi->blockWidth != rootFi->blockWidth ||
        selfFi->blockHeight != rootFi->blockHeight) {
        return NO;
    }

    uint64_t bw = rootFi->blockWidth;
    uint64_t bh = rootFi->blockHeight;
    uint64_t bpb = rootFi->bytesPerBlock;
    if (bw == 0ULL || bh == 0ULL || (region.origin.x % bw) != 0ULL || (region.origin.y % bh) != 0ULL)
        return NO;

    uint64_t dstBpr = (uint64_t)root->_aliasBufBytesPerRow;
    uint64_t dstBpi = (uint64_t)root->_aliasBufBytesPerImage;
    uint64_t bufLen = (uint64_t)root->_aliasBuf->_length;
    uint64_t baseOff = (uint64_t)root->_aliasBufOffset;
    uint64_t aliasSpan = (uint64_t)root->_aliasBufSpan;
    if (aliasSpan == 0ULL || baseOff > bufLen || aliasSpan > bufLen - baseOff)
        return NO;
    uint64_t limitEnd = baseOff + aliasSpan;

    /* Pre-validate all slice/z/row byte offsets against [baseOff, baseOff + aliasSpan]
     * before mutating any destination bytes. */
    uint64_t sliceStride = dstBpi;
    if (rootDepth > 1u) {
        if (dstBpi > UINT64_MAX / (uint64_t)rootDepth)
            return NO;
        sliceStride = dstBpi * (uint64_t)rootDepth;
    }
    if (sliceStride > 0ULL && (uint64_t)effSlice > UINT64_MAX / sliceStride)
        return NO;
    uint64_t sliceByte = (uint64_t)effSlice * sliceStride;
    if (baseOff > UINT64_MAX - sliceByte)
        return NO;
    uint64_t sliceBase = baseOff + sliceByte;

    uint64_t maxZIdx = (uint64_t)region.origin.z + (layout->depth - 1ULL);
    if (dstBpi > 0ULL && maxZIdx > UINT64_MAX / dstBpi)
        return NO;
    uint64_t maxZByte = maxZIdx * dstBpi;

    uint64_t maxYBlock = ((uint64_t)region.origin.y / bh) + (layout->hBlocks - 1ULL);
    if (dstBpr > 0ULL && maxYBlock > UINT64_MAX / dstBpr)
        return NO;
    uint64_t maxRowByte = maxYBlock * dstBpr;

    uint64_t xBlock = (uint64_t)region.origin.x / bw;
    if (xBlock > UINT64_MAX / bpb)
        return NO;
    uint64_t xByte = xBlock * bpb;

    if (sliceBase > UINT64_MAX - maxZByte ||
        sliceBase + maxZByte > UINT64_MAX - maxRowByte ||
        sliceBase + maxZByte + maxRowByte > UINT64_MAX - xByte) {
        return NO;
    }
    uint64_t maxByteOff = sliceBase + maxZByte + maxRowByte + xByte;
    if (maxByteOff > limitEnd || layout->tightRow > limitEnd - maxByteOff)
        return NO;

    if (root->_aliasBuf->_isOverflowShared) {
        if (![root->_aliasBuf kidoOverflowPrepareContentsAccessAtOffset:baseOff length:(size_t)aliasSpan])
            return NO;
    }

    uint64_t minMod = UINT64_MAX;
    uint64_t maxMod = 0ULL;

    for (uint64_t z = 0ULL; z < layout->depth; z++) {
        uint8_t *userZ = (uint8_t *)pixelBytes + (size_t)(z * layout->imgStride);
        uint64_t zOff = sliceBase + ((uint64_t)region.origin.z + z) * dstBpi;
        for (uint64_t r = 0ULL; r < layout->hBlocks; r++) {
            uint64_t yBlock = ((uint64_t)region.origin.y / bh) + r;
            uint64_t byteOff = zOff + yBlock * dstBpr + xByte;

            uint8_t *userRow = userZ + (size_t)(r * layout->rowStride);
            uint8_t *bufRow = (uint8_t *)bufBase + (size_t)byteOff;
            if (toBuffer) {
                memcpy(bufRow, userRow, (size_t)layout->tightRow);
                if (byteOff < minMod) minMod = byteOff;
                if (byteOff + layout->tightRow > maxMod) maxMod = byteOff + layout->tightRow;
            } else {
                memcpy(userRow, bufRow, (size_t)layout->tightRow);
            }
        }
    }

    if (toBuffer && !root->_aliasBuf->_isGuestDmabuf &&
        (root->_aliasBuf->_isNoCopy || root->_aliasBuf->_isOverflowShared) && maxMod > minMod) {
        [root->_aliasBuf didModifyRange:NSMakeRange((NSUInteger)minMod, (NSUInteger)(maxMod - minMod))];
    }
    return YES;
}

- (void)replaceRegion:(MTLRegion)region
          mipmapLevel:(NSUInteger)level
                slice:(NSUInteger)slice
            withBytes:(const void *)pixelBytes
          bytesPerRow:(NSUInteger)bytesPerRow
        bytesPerImage:(NSUInteger)bytesPerImage
{
    if (!_device || _handle == 0 || !pixelBytes)
        return;
    KvmRegionLayout layout;
    if (!KvmComputeRegionLayout(_pixelFormat, region, bytesPerRow, bytesPerImage, &layout))
        return;

    /* Mirror CPU texture uploads directly into the aliased backing buffer when CPU-mapped. */
    BOOL mirroredToAliasBuf = [self kidoCopyLinearAliasBufferRegion:region
                                                        mipmapLevel:level
                                                              slice:slice
                                                         pixelBytes:(void *)pixelBytes
                                                             layout:&layout
                                                           toBuffer:YES];
    KidoVirtioMTLTexture *linRoot = [self kidoLinearAliasRoot];
    if (linRoot) {
        [linRoot kidoMarkLinearAliasDirty];
        if (mirroredToAliasBuf && linRoot->_heap &&
            linRoot->_aliasBuf == linRoot->_heap->_backingBuffer &&
            linRoot->_aliasBufSpan > 0u) {
            uint64_t start = (uint64_t)linRoot->_aliasBufOffset;
            uint64_t end = ((uint64_t)linRoot->_aliasBufSpan > UINT64_MAX - start)
                ? UINT64_MAX
                : (start + (uint64_t)linRoot->_aliasBufSpan);
            [linRoot->_heap kidoMarkLinearTexturesDirtyInRangeStart:start
                                                                end:end
                                                           skipSlab:linRoot->_heapLiveSlab
                                                           skipSlot:linRoot->_heapLiveSlot];
        }
    }

    /* Keep each upload RPC <= 4 MiB so 16 KiB guest page scatter-gather fits VirtIO indirect tables. */
    size_t maxChunk = (size_t)KVM_TEX_XFER_CHUNK - sizeof(struct kmtl_tex_region_req);
    if (maxChunk > (size_t)KMTL_MAX_IN_PAYLOAD - sizeof(struct kmtl_tex_region_req))
        maxChunk = (size_t)KMTL_MAX_IN_PAYLOAD - sizeof(struct kmtl_tex_region_req);
    if (layout.totalLen <= maxChunk) {
        [self kidoReplaceRegionChunk:region
                         mipmapLevel:level
                               slice:slice
                           withBytes:pixelBytes
                         bytesPerRow:(NSUInteger)layout.rowStride
                       bytesPerImage:(layout.depth > 1u ? (NSUInteger)layout.imgStride : 0u)
                             dataLen:layout.totalLen];
        return;
    }

    /* Split oversized 2D/3D transfers into horizontal block-row strips fitting within maxChunk. */
    if (layout.tightRow == 0u || layout.tightRow > maxChunk)
        return;
    uint64_t maxBlockRows = 1u;
    if (layout.rowStride > 0u && maxChunk > layout.tightRow)
        maxBlockRows = 1u + (maxChunk - layout.tightRow) / layout.rowStride;
    uint64_t stripH = maxBlockRows * layout.blockH;

    for (NSUInteger z = 0; z < (NSUInteger)layout.depth; z++) {
        const uint8_t *zPtr = (const uint8_t *)pixelBytes + (size_t)((uint64_t)z * layout.imgStride);
        NSUInteger yOff = 0;
        while (yOff < region.size.height) {
            NSUInteger rem = region.size.height - yOff;
            NSUInteger curH = (rem < stripH) ? rem : (NSUInteger)stripH;
            uint64_t curBlocks = ((uint64_t)curH + layout.blockH - 1u) / layout.blockH;
            size_t chunkLen = (size_t)(((curBlocks > 1u) ? ((curBlocks - 1u) * layout.rowStride) : 0u) +
                                       layout.tightRow);
            MTLRegion sub = {
                { region.origin.x, region.origin.y + yOff, region.origin.z + z },
                { region.size.width, curH, 1u }
            };
            const uint8_t *srcPtr = zPtr + (size_t)(((uint64_t)yOff / layout.blockH) * layout.rowStride);
            [self kidoReplaceRegionChunk:sub
                             mipmapLevel:level
                                   slice:slice
                               withBytes:srcPtr
                             bytesPerRow:(NSUInteger)layout.rowStride
                           bytesPerImage:0
                                 dataLen:chunkLen];
            yOff += curH;
        }
    }
}

- (void)replaceRegion:(MTLRegion)region
          mipmapLevel:(NSUInteger)level
            withBytes:(const void *)pixelBytes
          bytesPerRow:(NSUInteger)bytesPerRow
{
    [self replaceRegion:region
            mipmapLevel:level
                  slice:0
              withBytes:pixelBytes
            bytesPerRow:bytesPerRow
          bytesPerImage:0];
}

- (void)kidoGetBytesChunk:(void *)pixelBytes
              bytesPerRow:(NSUInteger)bytesPerRow
            bytesPerImage:(NSUInteger)bytesPerImage
               fromRegion:(MTLRegion)region
              mipmapLevel:(NSUInteger)level
                    slice:(NSUInteger)slice
                  dataLen:(size_t)dataLen
{
    struct kmtl_tex_region_req hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.x = (uint32_t)region.origin.x;
    hdr.y = (uint32_t)region.origin.y;
    hdr.z = (uint32_t)region.origin.z;
    hdr.width = (uint32_t)region.size.width;
    hdr.height = (uint32_t)region.size.height;
    hdr.depth = (uint32_t)(region.size.depth > 0 ? region.size.depth : 1);
    hdr.mipmap_level = (uint32_t)level;
    hdr.slice = (uint32_t)slice;
    hdr.bytes_per_row = (uint64_t)bytesPerRow;
    hdr.bytes_per_image = (uint64_t)bytesPerImage;
    hdr.data_len = (uint64_t)dataLen;

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_TEXTURE_GET_BYTES;
    req.handle = _handle;

    [_device kidoRPC:&req
               inBuf:&hdr
               inLen:(uint32_t)sizeof(hdr)
                resp:&resp
              outBuf:pixelBytes
              outCap:(uint32_t)dataLen];
}

- (void)getBytes:(void *)pixelBytes
     bytesPerRow:(NSUInteger)bytesPerRow
   bytesPerImage:(NSUInteger)bytesPerImage
      fromRegion:(MTLRegion)region
     mipmapLevel:(NSUInteger)level
           slice:(NSUInteger)slice
{
    if (!_device || _handle == 0 || !pixelBytes)
        return;
    KvmRegionLayout layout;
    if (!KvmComputeRegionLayout(_pixelFormat, region, bytesPerRow, bytesPerImage, &layout))
        return;

    /* For CPU-mapped linear buffer-backed textures, the backing buffer is kept coherent across
     * all CPU and GPU writes so direct readback reflects both buffer and texture updates. */
    if ([self kidoCopyLinearAliasBufferRegion:region
                                  mipmapLevel:level
                                        slice:slice
                                   pixelBytes:pixelBytes
                                       layout:&layout
                                     toBuffer:NO]) {
        return;
    }

    /* Keep each readback RPC <= 4 MiB so 16 KiB guest page scatter-gather fits VirtIO indirect tables. */
    size_t maxChunk = (size_t)KVM_TEX_XFER_CHUNK;
    if (maxChunk > (size_t)KMTL_MAX_OUT_PAYLOAD)
        maxChunk = (size_t)KMTL_MAX_OUT_PAYLOAD;

    BOOL tightlyPacked = (layout.rowStride == layout.tightRow) &&
                         (layout.depth == 1u || layout.imgStride == layout.tightRow * layout.hBlocks);

    if (tightlyPacked && layout.totalLen <= maxChunk) {
        [self kidoGetBytesChunk:pixelBytes
                    bytesPerRow:(NSUInteger)layout.tightRow
                  bytesPerImage:(layout.depth > 1u ? (NSUInteger)layout.imgStride : 0u)
                     fromRegion:region
                    mipmapLevel:level
                          slice:slice
                        dataLen:layout.totalLen];
        return;
    }

    if (layout.tightRow == 0u || layout.tightRow > maxChunk)
        return;
    uint64_t maxBlockRows = maxChunk / layout.tightRow;
    if (maxBlockRows == 0u)
        return;
    uint64_t stripH = maxBlockRows * layout.blockH;

    if (tightlyPacked) {
        for (NSUInteger z = 0; z < (NSUInteger)layout.depth; z++) {
            uint8_t *zPtr = (uint8_t *)pixelBytes + (size_t)((uint64_t)z * layout.imgStride);
            NSUInteger yOff = 0;
            while (yOff < region.size.height) {
                NSUInteger rem = region.size.height - yOff;
                NSUInteger curH = (rem < stripH) ? rem : (NSUInteger)stripH;
                uint64_t curBlocks = ((uint64_t)curH + layout.blockH - 1u) / layout.blockH;
                size_t chunkLen = (size_t)(curBlocks * layout.tightRow);
                MTLRegion sub = {
                    { region.origin.x, region.origin.y + yOff, region.origin.z + z },
                    { region.size.width, curH, 1u }
                };
                uint8_t *dstPtr = zPtr + (size_t)(((uint64_t)yOff / layout.blockH) * layout.tightRow);
                [self kidoGetBytesChunk:dstPtr
                            bytesPerRow:(NSUInteger)layout.tightRow
                          bytesPerImage:0
                             fromRegion:sub
                            mipmapLevel:level
                                  slice:slice
                                dataLen:chunkLen];
                yOff += curH;
            }
        }
        return;
    }

    /* Strided sub-rect readback: receive into a tightly packed staging buffer and scatter
     * row-by-row so neither row gaps nor bytes past (rows - 1) * bpr + tight_row are touched. */
    uint64_t allocRows = (layout.hBlocks < maxBlockRows) ? layout.hBlocks : maxBlockRows;
    size_t packedCap = (size_t)(allocRows * layout.tightRow);
    uint8_t *packed = (uint8_t *)malloc(packedCap);
    if (!packed)
        return;

    for (NSUInteger z = 0; z < (NSUInteger)layout.depth; z++) {
        uint8_t *zPtr = (uint8_t *)pixelBytes + (size_t)((uint64_t)z * layout.imgStride);
        NSUInteger yOff = 0;
        while (yOff < region.size.height) {
            NSUInteger rem = region.size.height - yOff;
            NSUInteger curH = (rem < stripH) ? rem : (NSUInteger)stripH;
            uint64_t curBlocks = ((uint64_t)curH + layout.blockH - 1u) / layout.blockH;
            size_t chunkLen = (size_t)(curBlocks * layout.tightRow);
            MTLRegion sub = {
                { region.origin.x, region.origin.y + yOff, region.origin.z + z },
                { region.size.width, curH, 1u }
            };
            [self kidoGetBytesChunk:packed
                        bytesPerRow:(NSUInteger)layout.tightRow
                      bytesPerImage:0
                         fromRegion:sub
                        mipmapLevel:level
                              slice:slice
                            dataLen:chunkLen];
            uint8_t *dstStrip = zPtr + (size_t)(((uint64_t)yOff / layout.blockH) * layout.rowStride);
            for (uint64_t r = 0u; r < curBlocks; r++) {
                memcpy(dstStrip + (size_t)(r * layout.rowStride),
                       packed + (size_t)(r * layout.tightRow),
                       (size_t)layout.tightRow);
            }
            yOff += curH;
        }
    }
    free(packed);
}

- (void)getBytes:(void *)pixelBytes
     bytesPerRow:(NSUInteger)bytesPerRow
      fromRegion:(MTLRegion)region
     mipmapLevel:(NSUInteger)level
{
    [self getBytes:pixelBytes
       bytesPerRow:bytesPerRow
     bytesPerImage:0
        fromRegion:region
       mipmapLevel:level
             slice:0];
}

- (id)newTextureViewWithPixelFormat:(NSUInteger)pixelFormat
{
    NSRange levels = NSMakeRange(0, _mipmapLevelCount > 0 ? _mipmapLevelCount : 1);
    NSRange slices = NSMakeRange(0, [self kidoTotalSliceCount]);
    return [self newTextureViewWithPixelFormat:pixelFormat
                                   textureType:_textureType
                                        levels:levels
                                        slices:slices
                                       swizzle:KvmIdentitySwizzle()];
}

- (id)newTextureViewWithPixelFormat:(NSUInteger)pixelFormat
                        textureType:(NSUInteger)textureType
                             levels:(NSRange)levelRange
                             slices:(NSRange)sliceRange
{
    return [self newTextureViewWithPixelFormat:pixelFormat
                                   textureType:textureType
                                        levels:levelRange
                                        slices:sliceRange
                                       swizzle:KvmIdentitySwizzle()];
}

- (id)newTextureViewWithPixelFormat:(NSUInteger)pixelFormat
                        textureType:(NSUInteger)textureType
                             levels:(NSRange)levelRange
                             slices:(NSRange)sliceRange
                            swizzle:(MTLTextureSwizzleChannels)swizzle
{
    if (!_device || _handle == 0 || !KidoVirtioMTLGetPixelFormatInfo(pixelFormat))
        return nil;

    uint32_t sliceCount = (uint32_t)(sliceRange.length > 0 ? sliceRange.length : 1);
    BOOL isCubeView = (textureType == MTLTextureTypeCube || textureType == MTLTextureTypeCubeArray);
    if (isCubeView && (sliceCount % 6u) != 0u)
        return nil;

    uint32_t hostStorageMode = (uint32_t)_storageMode;
    KidoVirtioMTLTexture *rootTex = _parent ? (KidoVirtioMTLTexture *)[_parent rootResource] : self;
    if (rootTex && rootTex->_iosurface &&
        (hostStorageMode == MTLStorageModePrivate || hostStorageMode == MTLStorageModeMemoryless)) {
        hostStorageMode = MTLStorageModeShared;
    }

    uint32_t viewUsage = (uint32_t)_usage;
    if (pixelFormat == 1u && _pixelFormat == 10u)
        viewUsage &= ~(0x2u | 0x4u);

    struct kmtl_texture_desc td;
    memset(&td, 0, sizeof(td));
    td.texture_type = (uint32_t)textureType;
    td.pixel_format = (uint32_t)pixelFormat;
    td.width = (uint32_t)(_width >> levelRange.location);
    if (td.width == 0) td.width = 1u;
    td.height = (uint32_t)(_height >> levelRange.location);
    if (td.height == 0) td.height = 1u;
    td.depth = (uint32_t)(_depth >> levelRange.location);
    if (td.depth == 0) td.depth = 1u;
    td.mipmap_level_count = (uint32_t)(levelRange.length > 0 ? levelRange.length : 1);
    td.sample_count = (uint32_t)_sampleCount;
    td.array_length = isCubeView ? (sliceCount / 6u) : sliceCount;
    td.resource_options = (uint32_t)_resourceOptions;
    td.storage_mode = hostStorageMode;
    td.usage = viewUsage;
    td.parent_handle = _handle;
    td.base_level = (uint32_t)levelRange.location;
    td.level_count = td.mipmap_level_count;
    td.base_slice = (uint32_t)sliceRange.location;
    td.slice_count = sliceCount;
    td.flags = KMTL_TEX_DESC_FLAG_VIEW;
    if (!KvmSwizzleIsIdentity(swizzle)) {
        td.flags |= KMTL_TEX_DESC_FLAG_SWIZZLE;
        td.swizzle[0] = swizzle.red;
        td.swizzle[1] = swizzle.green;
        td.swizzle[2] = swizzle.blue;
        td.swizzle[3] = swizzle.alpha;
    }

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_TEXTURE;

    kern_return_t kr = [_device kidoRPC:&req
                                  inBuf:&td
                                  inLen:(uint32_t)sizeof(td)
                                   resp:&resp
                                 outBuf:NULL
                                 outCap:0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0)
        return nil;

    KidoVirtioMTLTexture *view = [[KidoVirtioMTLTexture alloc] initWithDevice:_device
                                                                      handle:resp.handle
                                                               allocatedSize:0
                                                                        desc:&td
                                                                      parent:self];
    if (view) {
        view->_storageMode = _storageMode;
        view->_explicitShaderWrite = (_explicitShaderWrite && ((viewUsage & 0x2u) != 0u));
        view->_swizzle = KvmComposeSwizzle(_swizzle, swizzle);
    }
    return view;
}

@end
