/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoMetalInternal.h"
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <float.h>
#include <stdlib.h>
#include <string.h>

enum {
    kGfxErrorBufCap = 4096,
    kStencilMaskAll = 0xFFFFFFFFu,
};

static NSUInteger
KidoMipCountForDims(NSUInteger w, NSUInteger h, NSUInteger d)
{
    NSUInteger m = w > h ? w : h;
    if (d > m)
        m = d;
    NSUInteger levels = 1;
    while (m > 1) {
        m >>= 1;
        levels++;
    }
    return levels;
}

void
KidoPixelFormatBlockInfo(MTLPixelFormat fmt, uint32_t *outBW, uint32_t *outBH, uint32_t *outBBytes)
{
    *outBW = 1;
    *outBH = 1;
    switch (fmt) {
    case MTLPixelFormatA8Unorm:
    case MTLPixelFormatR8Unorm:
    case MTLPixelFormatR8Unorm_sRGB:
    case MTLPixelFormatR8Snorm:
    case MTLPixelFormatR8Uint:
    case MTLPixelFormatR8Sint:
    case MTLPixelFormatStencil8:
        *outBBytes = 1;
        return;
    case MTLPixelFormatR16Unorm:
    case MTLPixelFormatR16Snorm:
    case MTLPixelFormatR16Uint:
    case MTLPixelFormatR16Sint:
    case MTLPixelFormatR16Float:
    case MTLPixelFormatRG8Unorm:
    case MTLPixelFormatRG8Unorm_sRGB:
    case MTLPixelFormatRG8Snorm:
    case MTLPixelFormatRG8Uint:
    case MTLPixelFormatRG8Sint:
    case MTLPixelFormatDepth16Unorm:
        *outBBytes = 2;
        return;
    case MTLPixelFormatR32Uint:
    case MTLPixelFormatR32Sint:
    case MTLPixelFormatR32Float:
    case MTLPixelFormatRG16Unorm:
    case MTLPixelFormatRG16Snorm:
    case MTLPixelFormatRG16Uint:
    case MTLPixelFormatRG16Sint:
    case MTLPixelFormatRG16Float:
    case MTLPixelFormatRGBA8Unorm:
    case MTLPixelFormatRGBA8Unorm_sRGB:
    case MTLPixelFormatRGBA8Snorm:
    case MTLPixelFormatRGBA8Uint:
    case MTLPixelFormatRGBA8Sint:
    case MTLPixelFormatBGRA8Unorm:
    case MTLPixelFormatBGRA8Unorm_sRGB:
    case MTLPixelFormatRGB10A2Unorm:
    case MTLPixelFormatRGB10A2Uint:
    case MTLPixelFormatRG11B10Float:
    case MTLPixelFormatRGB9E5Float:
    case MTLPixelFormatBGR10A2Unorm:
    case MTLPixelFormatDepth32Float:
    case MTLPixelFormatDepth24Unorm_Stencil8:
    case MTLPixelFormatX24_Stencil8:
        *outBBytes = 4;
        return;
    case MTLPixelFormatRG32Uint:
    case MTLPixelFormatRG32Sint:
    case MTLPixelFormatRG32Float:
    case MTLPixelFormatRGBA16Unorm:
    case MTLPixelFormatRGBA16Snorm:
    case MTLPixelFormatRGBA16Uint:
    case MTLPixelFormatRGBA16Sint:
    case MTLPixelFormatRGBA16Float:
    case MTLPixelFormatDepth32Float_Stencil8:
    case MTLPixelFormatX32_Stencil8:
        *outBBytes = 8;
        return;
    case MTLPixelFormatRGBA32Uint:
    case MTLPixelFormatRGBA32Sint:
    case MTLPixelFormatRGBA32Float:
        *outBBytes = 16;
        return;
    case MTLPixelFormatBC1_RGBA:
    case MTLPixelFormatBC1_RGBA_sRGB:
    case MTLPixelFormatBC4_RUnorm:
    case MTLPixelFormatBC4_RSnorm:
        *outBW = 4;
        *outBH = 4;
        *outBBytes = 8;
        return;
    case MTLPixelFormatBC2_RGBA:
    case MTLPixelFormatBC2_RGBA_sRGB:
    case MTLPixelFormatBC3_RGBA:
    case MTLPixelFormatBC3_RGBA_sRGB:
    case MTLPixelFormatBC5_RGUnorm:
    case MTLPixelFormatBC5_RGSnorm:
    case MTLPixelFormatBC6H_RGBFloat:
    case MTLPixelFormatBC6H_RGBUfloat:
    case MTLPixelFormatBC7_RGBAUnorm:
    case MTLPixelFormatBC7_RGBAUnorm_sRGB:
    case MTLPixelFormatEAC_RGBA8:
    case MTLPixelFormatEAC_RGBA8_sRGB:
    case MTLPixelFormatASTC_4x4_sRGB:
    case MTLPixelFormatASTC_4x4_LDR:
    case MTLPixelFormatASTC_4x4_HDR:
        *outBW = 4;
        *outBH = 4;
        *outBBytes = 16;
        return;
    case MTLPixelFormatASTC_8x8_sRGB:
    case MTLPixelFormatASTC_8x8_LDR:
    case MTLPixelFormatASTC_8x8_HDR:
        *outBW = 8;
        *outBH = 8;
        *outBBytes = 16;
        return;
    default:
        *outBBytes = 4;
        return;
    }
}

BOOL
KidoPixelFormatIsBC(MTLPixelFormat fmt)
{
    switch (fmt) {
    case MTLPixelFormatBC1_RGBA:
    case MTLPixelFormatBC1_RGBA_sRGB:
    case MTLPixelFormatBC2_RGBA:
    case MTLPixelFormatBC2_RGBA_sRGB:
    case MTLPixelFormatBC3_RGBA:
    case MTLPixelFormatBC3_RGBA_sRGB:
    case MTLPixelFormatBC4_RUnorm:
    case MTLPixelFormatBC4_RSnorm:
    case MTLPixelFormatBC5_RGUnorm:
    case MTLPixelFormatBC5_RGSnorm:
    case MTLPixelFormatBC6H_RGBFloat:
    case MTLPixelFormatBC6H_RGBUfloat:
    case MTLPixelFormatBC7_RGBAUnorm:
    case MTLPixelFormatBC7_RGBAUnorm_sRGB:
        return YES;
    default:
        return NO;
    }
}

MTLPixelFormat
KidoBlitEffectivePixelFormat(MTLPixelFormat fmt, MTLBlitOption options)
{
    if (options & MTLBlitOptionStencilFromDepthStencil)
        return MTLPixelFormatStencil8;
    if ((options & MTLBlitOptionDepthFromDepthStencil) && fmt == MTLPixelFormatDepth32Float_Stencil8)
        return MTLPixelFormatDepth32Float;
    return fmt;
}

BOOL
KidoValidateTextureRegion(KidoMTLTexture *tex, MTLRegion region, NSUInteger level, NSUInteger slice)
{
    if (!tex || region.size.width == 0 || region.size.height == 0 || region.size.depth == 0)
        return NO;
    NSUInteger mipCount = [tex mipmapLevelCount];
    if (mipCount == 0 || level >= mipCount || level >= 64)
        return NO;
    NSUInteger totalSlices = [tex arrayLength];
    if (totalSlices == 0)
        totalSlices = 1;
    MTLTextureType tt = [tex textureType];
    if (tt == MTLTextureTypeCube || tt == MTLTextureTypeCubeArray) {
        if (totalSlices > NSUIntegerMax / KMTL_CUBE_FACES)
            return NO;
        totalSlices *= KMTL_CUBE_FACES;
    }
    if (slice >= totalSlices)
        return NO;

    NSUInteger mipW = [tex width] >> level;
    NSUInteger mipH = [tex height] >> level;
    NSUInteger mipD = [tex depth] >> level;
    if (mipW == 0) mipW = 1;
    if (mipH == 0) mipH = 1;
    if (mipD == 0) mipD = 1;

    if (region.origin.x > mipW || region.size.width > mipW - region.origin.x ||
        region.origin.y > mipH || region.size.height > mipH - region.origin.y ||
        region.origin.z > mipD || region.size.depth > mipD - region.origin.z)
        return NO;

    if (region.origin.x > UINT32_MAX || region.origin.y > UINT32_MAX || region.origin.z > UINT32_MAX ||
        region.size.width > UINT32_MAX || region.size.height > UINT32_MAX || region.size.depth > UINT32_MAX ||
        level > UINT32_MAX || slice > UINT32_MAX)
        return NO;

    uint32_t bw = 1, bh = 1, bbytes = 4;
    KidoPixelFormatBlockInfo([tex pixelFormat], &bw, &bh, &bbytes);
    if (bw > 1 || bh > 1) {
        if ((region.origin.x % bw) != 0 || (region.origin.y % bh) != 0)
            return NO;
        if ((region.size.width % bw) != 0 && (region.origin.x + region.size.width) != mipW)
            return NO;
        if ((region.size.height % bh) != 0 && (region.origin.y + region.size.height) != mipH)
            return NO;
    }
    return YES;
}

BOOL
KidoRegionTransferBytesChecked(MTLPixelFormat fmt, NSUInteger w, NSUInteger h, NSUInteger d,
                               NSUInteger bytesPerRow, NSUInteger bytesPerImage, size_t *outBytes)
{
    if (outBytes)
        *outBytes = 0;
    if (w == 0 || h == 0 || d == 0)
        return NO;

    uint32_t bw = 1, bh = 1, bbytes = 4;
    KidoPixelFormatBlockInfo(fmt, &bw, &bh, &bbytes);

    uint64_t blocksW = (((uint64_t)w - 1ULL) / (uint64_t)bw) + 1ULL;
    uint64_t blocksH = (((uint64_t)h - 1ULL) / (uint64_t)bh) + 1ULL;
    if (blocksW > UINT64_MAX / (uint64_t)bbytes)
        return NO;
    uint64_t rowMin = blocksW * (uint64_t)bbytes;

    uint64_t effBpr = 0;
    if (bytesPerRow == 0) {
        effBpr = rowMin;
    } else {
        if ((uint64_t)bytesPerRow < rowMin)
            return NO;
        effBpr = (uint64_t)bytesPerRow;
    }

    uint64_t imgBytes = rowMin;
    if (blocksH > 1ULL) {
        if ((blocksH - 1ULL) > UINT64_MAX / effBpr)
            return NO;
        uint64_t prevRows = (blocksH - 1ULL) * effBpr;
        if (prevRows > UINT64_MAX - rowMin)
            return NO;
        imgBytes = prevRows + rowMin;
    }

    uint64_t total = imgBytes;
    if (d > 1) {
        uint64_t effBpi = 0;
        if (bytesPerImage == 0) {
            if (blocksH > UINT64_MAX / effBpr)
                return NO;
            effBpi = blocksH * effBpr;
        } else {
            if ((uint64_t)bytesPerImage < imgBytes)
                return NO;
            effBpi = (uint64_t)bytesPerImage;
        }
        if (((uint64_t)d - 1ULL) > UINT64_MAX / effBpi)
            return NO;
        uint64_t prevSlices = ((uint64_t)d - 1ULL) * effBpi;
        if (prevSlices > UINT64_MAX - imgBytes)
            return NO;
        total = prevSlices + imgBytes;
    }

    if (total > (uint64_t)SIZE_MAX)
        return NO;
    if (outBytes)
        *outBytes = (size_t)total;
    return YES;
}

BOOL
KidoTextureSizeAndAlignForDescriptor(MTLTextureDescriptor *desc, NSUInteger minAlign,
                                     MTLSizeAndAlign *outSizeAndAlign)
{
    if (outSizeAndAlign) {
        outSizeAndAlign->size = 0;
        outSizeAndAlign->align = 0;
    }
    if (!desc || desc.pixelFormat == MTLPixelFormatInvalid ||
        desc.width == 0 || desc.height == 0 || desc.depth == 0)
        return NO;

    NSUInteger mips = desc.mipmapLevelCount > 0 ? desc.mipmapLevelCount : 1;
    NSUInteger samples = desc.sampleCount > 0 ? desc.sampleCount : 1;
    NSUInteger arrLen = desc.arrayLength > 0 ? desc.arrayLength : 1;
    NSUInteger maxMips = KidoMipCountForDims(desc.width, desc.height, desc.depth);
    if (mips > maxMips)
        return NO;

    uint64_t slices = (uint64_t)arrLen;
    if (desc.textureType == MTLTextureTypeCube || desc.textureType == MTLTextureTypeCubeArray) {
        if (slices > UINT64_MAX / (uint64_t)KMTL_CUBE_FACES)
            return NO;
        slices *= (uint64_t)KMTL_CUBE_FACES;
    }

    uint32_t bw = 1, bh = 1, bbytes = 4;
    KidoPixelFormatBlockInfo(desc.pixelFormat, &bw, &bh, &bbytes);

    uint64_t mw = (uint64_t)desc.width;
    uint64_t mh = (uint64_t)desc.height;
    uint64_t md = (uint64_t)desc.depth;
    uint64_t sliceBytes = 0;

    for (NSUInteger l = 0; l < mips; l++) {
        uint64_t blocksW = ((mw - 1ULL) / (uint64_t)bw) + 1ULL;
        uint64_t blocksH = ((mh - 1ULL) / (uint64_t)bh) + 1ULL;
        if (blocksW > UINT64_MAX / (uint64_t)bbytes)
            return NO;
        uint64_t rowBytes = blocksW * (uint64_t)bbytes;
        if (blocksH > UINT64_MAX / rowBytes)
            return NO;
        uint64_t planeBytes = blocksH * rowBytes;
        if (md > UINT64_MAX / planeBytes)
            return NO;
        uint64_t levelBytes = md * planeBytes;
        if ((uint64_t)samples > UINT64_MAX / levelBytes)
            return NO;
        levelBytes *= (uint64_t)samples;
        if (levelBytes > UINT64_MAX - sliceBytes)
            return NO;
        sliceBytes += levelBytes;

        if (mw > 1ULL) mw >>= 1;
        if (mh > 1ULL) mh >>= 1;
        if (md > 1ULL) md >>= 1;
    }

    if (slices > UINT64_MAX / sliceBytes)
        return NO;
    uint64_t total = slices * sliceBytes;

    uint64_t align = (minAlign >= 256u) ? (uint64_t)minAlign : 256ULL;
    /* Ensure align is a power of two. */
    if ((align & (align - 1ULL)) != 0)
        align = 256ULL;
    if (total > (uint64_t)NSUIntegerMax - (align - 1ULL))
        return NO;
    uint64_t alignedSize = (total + (align - 1ULL)) & ~(align - 1ULL);
    if (alignedSize == 0)
        alignedSize = align;

    if (outSizeAndAlign) {
        outSizeAndAlign->size = (NSUInteger)alignedSize;
        outSizeAndAlign->align = (NSUInteger)align;
    }
    return YES;
}

/* --- MTLTextureDescriptor --- */

@implementation MTLTextureDescriptor

@synthesize textureType = _textureType;
@synthesize pixelFormat = _pixelFormat;
@synthesize width = _width;
@synthesize height = _height;
@synthesize depth = _depth;
@synthesize mipmapLevelCount = _mipmapLevelCount;
@synthesize sampleCount = _sampleCount;
@synthesize arrayLength = _arrayLength;
@synthesize usage = _usage;
@synthesize allowGPUOptimizedContents = _allowGPUOptimizedContents;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _textureType = MTLTextureType2D;
        _pixelFormat = MTLPixelFormatRGBA8Unorm;
        _width = 1;
        _height = 1;
        _depth = 1;
        _mipmapLevelCount = 1;
        _sampleCount = 1;
        _arrayLength = 1;
        _storageMode = MTLStorageModeShared;
        _cpuCacheMode = MTLCPUCacheModeDefaultCache;
        _hazardTrackingMode = MTLHazardTrackingModeDefault;
        _resourceOptions = MTLResourceStorageModeShared;
        _usage = MTLTextureUsageShaderRead;
        _allowGPUOptimizedContents = YES;
        _swizzle = MTLTextureSwizzleChannelsMake(MTLTextureSwizzleRed,
                                                 MTLTextureSwizzleGreen,
                                                 MTLTextureSwizzleBlue,
                                                 MTLTextureSwizzleAlpha);
        _hasCustomSwizzle = NO;
    }
    return self;
}

+ (MTLTextureDescriptor *)texture2DDescriptorWithPixelFormat:(MTLPixelFormat)pixelFormat
                                                       width:(NSUInteger)width
                                                      height:(NSUInteger)height
                                                   mipmapped:(BOOL)mipmapped
{
    MTLTextureDescriptor *d = [[MTLTextureDescriptor alloc] init];
    d.textureType = MTLTextureType2D;
    d.pixelFormat = pixelFormat;
    d.width = width;
    d.height = height;
    d.depth = 1;
    d.mipmapLevelCount = mipmapped ? KidoMipCountForDims(width, height, 1) : 1;
    return [d autorelease];
}

+ (MTLTextureDescriptor *)textureCubeDescriptorWithPixelFormat:(MTLPixelFormat)pixelFormat
                                                          size:(NSUInteger)size
                                                     mipmapped:(BOOL)mipmapped
{
    MTLTextureDescriptor *d = [[MTLTextureDescriptor alloc] init];
    d.textureType = MTLTextureTypeCube;
    d.pixelFormat = pixelFormat;
    d.width = size;
    d.height = size;
    d.depth = 1;
    d.mipmapLevelCount = mipmapped ? KidoMipCountForDims(size, size, 1) : 1;
    return [d autorelease];
}

+ (MTLTextureDescriptor *)textureBufferDescriptorWithPixelFormat:(MTLPixelFormat)pixelFormat
                                                           width:(NSUInteger)width
                                                 resourceOptions:(MTLResourceOptions)resourceOptions
                                                           usage:(MTLTextureUsage)usage
{
    MTLTextureDescriptor *d = [[MTLTextureDescriptor alloc] init];
    d.textureType = MTLTextureTypeTextureBuffer;
    d.pixelFormat = pixelFormat;
    d.width = width;
    d.height = 1;
    d.depth = 1;
    d.resourceOptions = resourceOptions;
    d.usage = usage;
    return [d autorelease];
}

- (MTLStorageMode)storageMode { return _storageMode; }
- (void)setStorageMode:(MTLStorageMode)storageMode
{
    _storageMode = storageMode;
    _resourceOptions = (_resourceOptions & ~MTLResourceStorageModeMask) |
                       (((NSUInteger)storageMode << MTLResourceStorageModeShift) & MTLResourceStorageModeMask);
}

- (MTLCPUCacheMode)cpuCacheMode { return _cpuCacheMode; }
- (void)setCpuCacheMode:(MTLCPUCacheMode)cpuCacheMode
{
    _cpuCacheMode = cpuCacheMode;
    _resourceOptions = (_resourceOptions & ~MTLResourceCPUCacheModeMask) |
                       (((NSUInteger)cpuCacheMode << MTLResourceCPUCacheModeShift) & MTLResourceCPUCacheModeMask);
}

- (MTLHazardTrackingMode)hazardTrackingMode { return _hazardTrackingMode; }
- (void)setHazardTrackingMode:(MTLHazardTrackingMode)hazardTrackingMode
{
    _hazardTrackingMode = hazardTrackingMode;
    _resourceOptions = (_resourceOptions & ~MTLResourceHazardTrackingModeMask) |
                       (((NSUInteger)hazardTrackingMode << MTLResourceHazardTrackingModeShift) & MTLResourceHazardTrackingModeMask);
}

- (MTLResourceOptions)resourceOptions { return _resourceOptions; }
- (void)setResourceOptions:(MTLResourceOptions)resourceOptions
{
    _resourceOptions = resourceOptions;
    _storageMode = (MTLStorageMode)((resourceOptions & MTLResourceStorageModeMask) >> MTLResourceStorageModeShift);
    _cpuCacheMode = (MTLCPUCacheMode)((resourceOptions & MTLResourceCPUCacheModeMask) >> MTLResourceCPUCacheModeShift);
    _hazardTrackingMode = (MTLHazardTrackingMode)((resourceOptions & MTLResourceHazardTrackingModeMask) >> MTLResourceHazardTrackingModeShift);
}

- (MTLTextureSwizzleChannels)swizzle { return _swizzle; }
- (void)setSwizzle:(MTLTextureSwizzleChannels)swizzle
{
    _swizzle = swizzle;
    _hasCustomSwizzle = !(swizzle.red == MTLTextureSwizzleRed &&
                          swizzle.green == MTLTextureSwizzleGreen &&
                          swizzle.blue == MTLTextureSwizzleBlue &&
                          swizzle.alpha == MTLTextureSwizzleAlpha);
}

- (BOOL)kidoHasCustomSwizzle { return _hasCustomSwizzle; }

- (id)copyWithZone:(NSZone *)zone
{
    MTLTextureDescriptor *c = [[MTLTextureDescriptor allocWithZone:zone] init];
    c->_textureType = _textureType;
    c->_pixelFormat = _pixelFormat;
    c->_width = _width;
    c->_height = _height;
    c->_depth = _depth;
    c->_mipmapLevelCount = _mipmapLevelCount;
    c->_sampleCount = _sampleCount;
    c->_arrayLength = _arrayLength;
    c->_resourceOptions = _resourceOptions;
    c->_cpuCacheMode = _cpuCacheMode;
    c->_storageMode = _storageMode;
    c->_hazardTrackingMode = _hazardTrackingMode;
    c->_usage = _usage;
    c->_allowGPUOptimizedContents = _allowGPUOptimizedContents;
    c->_swizzle = _swizzle;
    c->_hasCustomSwizzle = _hasCustomSwizzle;
    return c;
}

@end

/* --- MTLSamplerDescriptor --- */

@implementation MTLSamplerDescriptor

@synthesize minFilter = _minFilter;
@synthesize magFilter = _magFilter;
@synthesize mipFilter = _mipFilter;
@synthesize maxAnisotropy = _maxAnisotropy;
@synthesize sAddressMode = _sAddressMode;
@synthesize tAddressMode = _tAddressMode;
@synthesize rAddressMode = _rAddressMode;
@synthesize borderColor = _borderColor;
@synthesize normalizedCoordinates = _normalizedCoordinates;
@synthesize lodMinClamp = _lodMinClamp;
@synthesize lodMaxClamp = _lodMaxClamp;
@synthesize lodAverage = _lodAverage;
@synthesize compareFunction = _compareFunction;
@synthesize supportArgumentBuffers = _supportArgumentBuffers;
@synthesize label = _label;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _minFilter = MTLSamplerMinMagFilterNearest;
        _magFilter = MTLSamplerMinMagFilterNearest;
        _mipFilter = MTLSamplerMipFilterNotMipmapped;
        _maxAnisotropy = 1;
        _sAddressMode = MTLSamplerAddressModeClampToEdge;
        _tAddressMode = MTLSamplerAddressModeClampToEdge;
        _rAddressMode = MTLSamplerAddressModeClampToEdge;
        _borderColor = MTLSamplerBorderColorTransparentBlack;
        _normalizedCoordinates = YES;
        _lodMinClamp = 0.0f;
        _lodMaxClamp = FLT_MAX;
        _lodAverage = NO;
        _compareFunction = MTLCompareFunctionNever;
        _supportArgumentBuffers = NO;
    }
    return self;
}

- (void)dealloc
{
    [_label release];
    [super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
    MTLSamplerDescriptor *c = [[MTLSamplerDescriptor allocWithZone:zone] init];
    c->_minFilter = _minFilter;
    c->_magFilter = _magFilter;
    c->_mipFilter = _mipFilter;
    c->_maxAnisotropy = _maxAnisotropy;
    c->_sAddressMode = _sAddressMode;
    c->_tAddressMode = _tAddressMode;
    c->_rAddressMode = _rAddressMode;
    c->_borderColor = _borderColor;
    c->_normalizedCoordinates = _normalizedCoordinates;
    c->_lodMinClamp = _lodMinClamp;
    c->_lodMaxClamp = _lodMaxClamp;
    c->_lodAverage = _lodAverage;
    c->_compareFunction = _compareFunction;
    c->_supportArgumentBuffers = _supportArgumentBuffers;
    c.label = _label;
    return c;
}

@end

/* --- MTLStencilDescriptor & MTLDepthStencilDescriptor --- */

@implementation MTLStencilDescriptor

@synthesize stencilCompareFunction = _stencilCompareFunction;
@synthesize stencilFailureOperation = _stencilFailureOperation;
@synthesize depthFailureOperation = _depthFailureOperation;
@synthesize depthStencilPassOperation = _depthStencilPassOperation;
@synthesize readMask = _readMask;
@synthesize writeMask = _writeMask;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _stencilCompareFunction = MTLCompareFunctionAlways;
        _stencilFailureOperation = MTLStencilOperationKeep;
        _depthFailureOperation = MTLStencilOperationKeep;
        _depthStencilPassOperation = MTLStencilOperationKeep;
        _readMask = kStencilMaskAll;
        _writeMask = kStencilMaskAll;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone
{
    MTLStencilDescriptor *c = [[MTLStencilDescriptor allocWithZone:zone] init];
    c->_stencilCompareFunction = _stencilCompareFunction;
    c->_stencilFailureOperation = _stencilFailureOperation;
    c->_depthFailureOperation = _depthFailureOperation;
    c->_depthStencilPassOperation = _depthStencilPassOperation;
    c->_readMask = _readMask;
    c->_writeMask = _writeMask;
    return c;
}

@end

@implementation MTLDepthStencilDescriptor

@synthesize depthCompareFunction = _depthCompareFunction;
@synthesize depthWriteEnabled = _depthWriteEnabled;
@synthesize frontFaceStencil = _frontFaceStencil;
@synthesize backFaceStencil = _backFaceStencil;
@synthesize label = _label;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _depthCompareFunction = MTLCompareFunctionAlways;
        _depthWriteEnabled = NO;
    }
    return self;
}

- (void)dealloc
{
    [_frontFaceStencil release];
    [_backFaceStencil release];
    [_label release];
    [super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
    MTLDepthStencilDescriptor *c = [[MTLDepthStencilDescriptor allocWithZone:zone] init];
    c->_depthCompareFunction = _depthCompareFunction;
    c->_depthWriteEnabled = _depthWriteEnabled;
    c.frontFaceStencil = _frontFaceStencil;
    c.backFaceStencil = _backFaceStencil;
    c.label = _label;
    return c;
}

@end

/* --- KidoMTLTexture --- */

@implementation KidoMTLTexture

- (instancetype)initWithDevice:(KidoMTLDevice *)device
                        handle:(uint64_t)handle
                 allocatedSize:(uint64_t)allocatedSize
                    descriptor:(MTLTextureDescriptor *)desc
                        parent:(KidoMTLTexture *)parent
                 relativeLevel:(NSUInteger)relLevel
                 relativeSlice:(NSUInteger)relSlice
{
    self = [super init];
    if (self) {
        _device = [device retain];
        _parentTexture = [parent retain];
        _handle = handle;
        _allocatedSize = allocatedSize;
        _textureType = desc.textureType;
        _pixelFormat = desc.pixelFormat;
        _width = desc.width;
        _height = desc.height;
        _depth = desc.depth;
        _mipmapLevelCount = desc.mipmapLevelCount;
        _sampleCount = desc.sampleCount;
        _arrayLength = desc.arrayLength;
        _usage = desc.usage;
        _options = desc.resourceOptions;
        _allowGPUOptimizedContents = desc.allowGPUOptimizedContents;
        _swizzle = desc.swizzle;
        _parentRelativeLevel = relLevel;
        _parentRelativeSlice = relSlice;
        _swapchainOwned = NO;
        _framebufferOnly = NO;
        if (!parent && allocatedSize > 0)
            [_device adjustAllocatedSize:(int64_t)allocatedSize];
    }
    return self;
}

- (instancetype)initSwapchainTextureWithDevice:(KidoMTLDevice *)device
                                        handle:(uint64_t)handle
                                         width:(NSUInteger)width
                                        height:(NSUInteger)height
                                   pixelFormat:(MTLPixelFormat)pixelFormat
                               framebufferOnly:(BOOL)framebufferOnly
{
    self = [super init];
    if (self) {
        _device = [device retain];
        _parentTexture = nil;
        _handle = handle;
        _allocatedSize = 0;
        _textureType = MTLTextureType2D;
        _pixelFormat = pixelFormat;
        _width = width;
        _height = height;
        _depth = 1;
        _mipmapLevelCount = 1;
        _sampleCount = 1;
        _arrayLength = 1;
        _usage = framebufferOnly
                     ? MTLTextureUsageRenderTarget
                     : (MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite);
        _options = framebufferOnly ? MTLResourceStorageModePrivate : MTLResourceStorageModeShared;
        _allowGPUOptimizedContents = YES;
        _swizzle = MTLTextureSwizzleChannelsMake(MTLTextureSwizzleRed,
                                                 MTLTextureSwizzleGreen,
                                                 MTLTextureSwizzleBlue,
                                                 MTLTextureSwizzleAlpha);
        _parentRelativeLevel = 0;
        _parentRelativeSlice = 0;
        _swapchainOwned = YES;
        _framebufferOnly = framebufferOnly;
    }
    return self;
}

- (void)dealloc
{
    if (!_swapchainOwned && _device && _handle != 0) {
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_DESTROY_TEXTURE;
        req.handle = _handle;
        [_device rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        if (!_parentTexture && _allocatedSize > 0)
            [_device adjustAllocatedSize:-(int64_t)_allocatedSize];
        _handle = 0;
    }
    [_parentTexture release];
    [_label release];
    [_device release];
    [super dealloc];
}

- (uint64_t)kidoHandle { return _handle; }
- (id)device { return _device; }
- (id)parentTexture { return _parentTexture; }
- (id)buffer { return nil; }
- (NSUInteger)bufferOffset { return 0; }
- (NSUInteger)bufferBytesPerRow { return 0; }
- (NSUInteger)parentRelativeLevel { return _parentRelativeLevel; }
- (NSUInteger)parentRelativeSlice { return _parentRelativeSlice; }
- (MTLTextureType)textureType { return _textureType; }
- (MTLPixelFormat)pixelFormat { return _pixelFormat; }
- (NSUInteger)width { return _width; }
- (NSUInteger)height { return _height; }
- (NSUInteger)depth { return _depth; }
- (NSUInteger)mipmapLevelCount { return _mipmapLevelCount; }
- (NSUInteger)sampleCount { return _sampleCount; }
- (NSUInteger)arrayLength { return _arrayLength; }
- (MTLTextureUsage)usage { return _usage; }
- (BOOL)allowGPUOptimizedContents { return _allowGPUOptimizedContents; }
- (BOOL)isFramebufferOnly { return _framebufferOnly; }
- (BOOL)isShareable { return _iosurface != NULL; }
- (void *)iosurface { return _iosurface; }
- (NSUInteger)iosurfacePlane { return _iosurfacePlane; }
- (void)kidoSetIOSurface:(void *)surface plane:(NSUInteger)plane
{
    _iosurface = surface;
    _iosurfacePlane = plane;
}
- (BOOL)isSparse { return NO; }
- (BOOL)isAliasable { return NO; }
- (void)makeAliasable {}
- (MTLPurgeableState)setPurgeableState:(MTLPurgeableState)state { (void)state; return MTLPurgeableStateNonVolatile; }
- (MTLTextureSwizzleChannels)swizzle { return _swizzle; }
- (NSUInteger)allocatedSize { return (NSUInteger)_allocatedSize; }
- (MTLResourceOptions)resourceOptions { return _options; }
- (MTLStorageMode)storageMode
{
    return (MTLStorageMode)((_options & MTLResourceStorageModeMask) >> MTLResourceStorageModeShift);
}
- (MTLCPUCacheMode)cpuCacheMode
{
    return (MTLCPUCacheMode)((_options & MTLResourceCPUCacheModeMask) >> MTLResourceCPUCacheModeShift);
}
- (MTLHazardTrackingMode)hazardTrackingMode
{
    MTLHazardTrackingMode m = (MTLHazardTrackingMode)((_options & MTLResourceHazardTrackingModeMask) >> MTLResourceHazardTrackingModeShift);
    return (m == MTLHazardTrackingModeDefault) ? MTLHazardTrackingModeTracked : m;
}
- (MTLResourceID)gpuResourceID { MTLResourceID r = { _handle }; return r; }
- (id)heap { return nil; }
- (NSUInteger)heapOffset { return 0; }
- (void)flushCompressionMetadata {}

- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label
{
    if (_label != label) {
        [_label release];
        _label = [label copy];
    }
}

- (void)replaceRegion:(MTLRegion)region
          mipmapLevel:(NSUInteger)level
                slice:(NSUInteger)slice
            withBytes:(const void *)pixelBytes
          bytesPerRow:(NSUInteger)bytesPerRow
        bytesPerImage:(NSUInteger)bytesPerImage
{
    if (!pixelBytes || !KidoValidateTextureRegion(self, region, level, slice))
        return;
    MTLStorageMode mode = [self storageMode];
    if (mode == MTLStorageModePrivate || mode == MTLStorageModeMemoryless)
        return;

    size_t dataLen = 0;
    if (!KidoRegionTransferBytesChecked(_pixelFormat, region.size.width, region.size.height,
                                        region.size.depth, bytesPerRow, bytesPerImage, &dataLen) ||
        dataLen == 0)
        return;

    size_t maxChunk = KMTL_MAX_IN_PAYLOAD - sizeof(struct kmtl_tex_region_req);

    /* Chunk across depth slices or block rows if transfer exceeds max RPC payload. */
    if (dataLen > maxChunk) {
        if (region.size.depth > 1) {
            uint32_t bw = 1, bh = 1, bbytes = 4;
            KidoPixelFormatBlockInfo(_pixelFormat, &bw, &bh, &bbytes);
            uint64_t blocksW = (((uint64_t)region.size.width - 1ULL) / (uint64_t)bw) + 1ULL;
            uint64_t blocksH = (((uint64_t)region.size.height - 1ULL) / (uint64_t)bh) + 1ULL;
            NSUInteger effBpr = bytesPerRow > 0 ? bytesPerRow : (NSUInteger)(blocksW * (uint64_t)bbytes);
            NSUInteger effBpi = bytesPerImage > 0 ? bytesPerImage : (NSUInteger)(blocksH * (uint64_t)effBpr);
            if (effBpi == 0)
                return;
            const uint8_t *p = (const uint8_t *)pixelBytes;
            for (NSUInteger z = 0; z < region.size.depth; z++) {
                MTLRegion sub = { { region.origin.x, region.origin.y, region.origin.z + z },
                                  { region.size.width, region.size.height, 1 } };
                [self replaceRegion:sub mipmapLevel:level slice:slice
                          withBytes:(p + z * effBpi) bytesPerRow:bytesPerRow bytesPerImage:0];
            }
            return;
        }
        uint32_t bw = 1, bh = 1, bbytes = 4;
        KidoPixelFormatBlockInfo(_pixelFormat, &bw, &bh, &bbytes);
        uint64_t blocksW = (((uint64_t)region.size.width - 1ULL) / (uint64_t)bw) + 1ULL;
        NSUInteger effBpr = bytesPerRow > 0 ? bytesPerRow : (NSUInteger)(blocksW * (uint64_t)bbytes);
        if (region.size.height > bh && effBpr > 0 && effBpr <= maxChunk) {
            NSUInteger maxBlockRows = maxChunk / effBpr;
            if (maxBlockRows == 0)
                return;
            NSUInteger stepRows = (maxBlockRows > NSUIntegerMax / (NSUInteger)bh)
                                      ? region.size.height
                                      : (maxBlockRows * (NSUInteger)bh);
            const uint8_t *src = (const uint8_t *)pixelBytes;
            NSUInteger yDone = 0;
            while (yDone < region.size.height) {
                NSUInteger rows = region.size.height - yDone;
                if (rows > stepRows)
                    rows = stepRows;
                MTLRegion sub = { { region.origin.x, region.origin.y + yDone, region.origin.z },
                                  { region.size.width, rows, region.size.depth } };
                NSUInteger srcOff = (yDone / (NSUInteger)bh) * effBpr;
                [self replaceRegion:sub mipmapLevel:level slice:slice
                          withBytes:(src + srcOff) bytesPerRow:effBpr bytesPerImage:0];
                yDone += rows;
            }
            return;
        }
        return;
    }

    size_t totalLen = sizeof(struct kmtl_tex_region_req) + dataLen;
    uint8_t *payload = (uint8_t *)malloc(totalLen);
    if (!payload)
        return;

    struct kmtl_tex_region_req rr;
    memset(&rr, 0, sizeof(rr));
    rr.x = (uint32_t)region.origin.x;
    rr.y = (uint32_t)region.origin.y;
    rr.z = (uint32_t)region.origin.z;
    rr.width = (uint32_t)region.size.width;
    rr.height = (uint32_t)region.size.height;
    rr.depth = (uint32_t)region.size.depth;
    rr.mipmap_level = (uint32_t)level;
    rr.slice = (uint32_t)slice;
    rr.bytes_per_row = (uint64_t)bytesPerRow;
    rr.bytes_per_image = (uint64_t)bytesPerImage;
    rr.data_len = (uint64_t)dataLen;

    memcpy(payload, &rr, sizeof(rr));
    memcpy(payload + sizeof(rr), pixelBytes, dataLen);

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_TEXTURE_REPLACE_REGION;
    req.handle = _handle;
    [_device rpc:&req inBuf:payload inLen:(uint32_t)totalLen resp:&resp outBuf:NULL outCap:0];
    free(payload);
}

- (void)replaceRegion:(MTLRegion)region
          mipmapLevel:(NSUInteger)level
            withBytes:(const void *)pixelBytes
          bytesPerRow:(NSUInteger)bytesPerRow
{
    [self replaceRegion:region mipmapLevel:level slice:0
              withBytes:pixelBytes bytesPerRow:bytesPerRow bytesPerImage:0];
}

- (void)getBytes:(void *)pixelBytes
     bytesPerRow:(NSUInteger)bytesPerRow
   bytesPerImage:(NSUInteger)bytesPerImage
      fromRegion:(MTLRegion)region
     mipmapLevel:(NSUInteger)level
           slice:(NSUInteger)slice
{
    if (!pixelBytes || !KidoValidateTextureRegion(self, region, level, slice))
        return;
    MTLStorageMode mode = [self storageMode];
    if (mode == MTLStorageModePrivate || mode == MTLStorageModeMemoryless)
        return;

    size_t dataLen = 0;
    if (!KidoRegionTransferBytesChecked(_pixelFormat, region.size.width, region.size.height,
                                        region.size.depth, bytesPerRow, bytesPerImage, &dataLen) ||
        dataLen == 0)
        return;

    /* Automatically chunk reads > KMTL_MAX_OUT_PAYLOAD (8 MiB) so 4K/8K textures succeed cleanly. */
    if (dataLen > KMTL_MAX_OUT_PAYLOAD) {
        if (region.size.depth > 1) {
            uint32_t bw = 1, bh = 1, bbytes = 4;
            KidoPixelFormatBlockInfo(_pixelFormat, &bw, &bh, &bbytes);
            uint64_t blocksW = (((uint64_t)region.size.width - 1ULL) / (uint64_t)bw) + 1ULL;
            uint64_t blocksH = (((uint64_t)region.size.height - 1ULL) / (uint64_t)bh) + 1ULL;
            NSUInteger effBpr = bytesPerRow > 0 ? bytesPerRow : (NSUInteger)(blocksW * (uint64_t)bbytes);
            NSUInteger effBpi = bytesPerImage > 0 ? bytesPerImage : (NSUInteger)(blocksH * (uint64_t)effBpr);
            if (effBpi == 0)
                return;
            uint8_t *dst = (uint8_t *)pixelBytes;
            for (NSUInteger z = 0; z < region.size.depth; z++) {
                MTLRegion sub = { { region.origin.x, region.origin.y, region.origin.z + z },
                                  { region.size.width, region.size.height, 1 } };
                [self getBytes:(dst + z * effBpi) bytesPerRow:bytesPerRow bytesPerImage:0
                    fromRegion:sub mipmapLevel:level slice:slice];
            }
            return;
        }
        uint32_t bw = 1, bh = 1, bbytes = 4;
        KidoPixelFormatBlockInfo(_pixelFormat, &bw, &bh, &bbytes);
        uint64_t blocksW = (((uint64_t)region.size.width - 1ULL) / (uint64_t)bw) + 1ULL;
        NSUInteger effBpr = bytesPerRow > 0 ? bytesPerRow : (NSUInteger)(blocksW * (uint64_t)bbytes);
        if (region.size.height > bh && effBpr > 0 && effBpr <= KMTL_MAX_OUT_PAYLOAD) {
            NSUInteger maxBlockRows = KMTL_MAX_OUT_PAYLOAD / effBpr;
            if (maxBlockRows == 0)
                return;
            NSUInteger stepRows = (maxBlockRows > NSUIntegerMax / (NSUInteger)bh)
                                      ? region.size.height
                                      : (maxBlockRows * (NSUInteger)bh);
            uint8_t *dst = (uint8_t *)pixelBytes;
            NSUInteger yDone = 0;
            while (yDone < region.size.height) {
                NSUInteger rows = region.size.height - yDone;
                if (rows > stepRows)
                    rows = stepRows;
                MTLRegion sub = { { region.origin.x, region.origin.y + yDone, region.origin.z },
                                  { region.size.width, rows, region.size.depth } };
                NSUInteger dstOff = (yDone / (NSUInteger)bh) * effBpr;
                [self getBytes:(dst + dstOff) bytesPerRow:effBpr bytesPerImage:0
                    fromRegion:sub mipmapLevel:level slice:slice];
                yDone += rows;
            }
            return;
        }
        return;
    }

    struct kmtl_tex_region_req rr;
    memset(&rr, 0, sizeof(rr));
    rr.x = (uint32_t)region.origin.x;
    rr.y = (uint32_t)region.origin.y;
    rr.z = (uint32_t)region.origin.z;
    rr.width = (uint32_t)region.size.width;
    rr.height = (uint32_t)region.size.height;
    rr.depth = (uint32_t)region.size.depth;
    rr.mipmap_level = (uint32_t)level;
    rr.slice = (uint32_t)slice;
    rr.bytes_per_row = (uint64_t)bytesPerRow;
    rr.bytes_per_image = (uint64_t)bytesPerImage;
    rr.data_len = (uint64_t)dataLen;

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_TEXTURE_GET_BYTES;
    req.handle = _handle;
    [_device rpc:&req inBuf:&rr inLen:(uint32_t)sizeof(rr) resp:&resp outBuf:pixelBytes outCap:(uint32_t)dataLen];
}

- (void)getBytes:(void *)pixelBytes
     bytesPerRow:(NSUInteger)bytesPerRow
      fromRegion:(MTLRegion)region
     mipmapLevel:(NSUInteger)level
{
    [self getBytes:pixelBytes bytesPerRow:bytesPerRow bytesPerImage:0
        fromRegion:region mipmapLevel:level slice:0];
}

- (id)newTextureViewWithPixelFormat:(MTLPixelFormat)pixelFormat
                        textureType:(MTLTextureType)textureType
                             levels:(NSRange)levelRange
                             slices:(NSRange)sliceRange
                            swizzle:(MTLTextureSwizzleChannels)swizzle
{
    if (![_device kidoSupportsGraphics] || levelRange.length == 0 || sliceRange.length == 0)
        return nil;
    NSUInteger parentSlices = _arrayLength > 0 ? _arrayLength : 1;
    if (_textureType == MTLTextureTypeCube || _textureType == MTLTextureTypeCubeArray)
        parentSlices *= KMTL_CUBE_FACES;
    if (levelRange.location >= _mipmapLevelCount ||
        levelRange.length > _mipmapLevelCount - levelRange.location ||
        levelRange.location >= 64 ||
        sliceRange.location >= parentSlices ||
        sliceRange.length > parentSlices - sliceRange.location)
        return nil;

    struct kmtl_texture_desc td;
    memset(&td, 0, sizeof(td));
    td.texture_type = (uint32_t)textureType;
    td.pixel_format = (uint32_t)pixelFormat;
    td.parent_handle = _handle;
    td.base_level = (uint32_t)levelRange.location;
    td.level_count = (uint32_t)levelRange.length;
    td.base_slice = (uint32_t)sliceRange.location;
    td.slice_count = (uint32_t)sliceRange.length;
    td.swizzle[0] = (uint8_t)swizzle.red;
    td.swizzle[1] = (uint8_t)swizzle.green;
    td.swizzle[2] = (uint8_t)swizzle.blue;
    td.swizzle[3] = (uint8_t)swizzle.alpha;
    td.flags = KMTL_TEX_DESC_FLAG_VIEW;
    if (!(swizzle.red == MTLTextureSwizzleRed &&
          swizzle.green == MTLTextureSwizzleGreen &&
          swizzle.blue == MTLTextureSwizzleBlue &&
          swizzle.alpha == MTLTextureSwizzleAlpha)) {
        td.flags |= KMTL_TEX_DESC_FLAG_SWIZZLE;
    }

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_TEXTURE;
    kern_return_t kr = [_device rpc:&req inBuf:&td inLen:(uint32_t)sizeof(td) resp:&resp outBuf:NULL outCap:0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0)
        return nil;

    MTLTextureDescriptor *vdesc = [[MTLTextureDescriptor alloc] init];
    vdesc.textureType = textureType;
    vdesc.pixelFormat = pixelFormat;
    NSUInteger w = _width >> levelRange.location;
    NSUInteger h = _height >> levelRange.location;
    NSUInteger d = _depth >> levelRange.location;
    vdesc.width = w > 0 ? w : 1;
    vdesc.height = h > 0 ? h : 1;
    vdesc.depth = d > 0 ? d : 1;
    vdesc.mipmapLevelCount = levelRange.length;
    vdesc.sampleCount = _sampleCount;
    vdesc.arrayLength = (textureType == MTLTextureTypeCube || textureType == MTLTextureTypeCubeArray)
                            ? (sliceRange.length / KMTL_CUBE_FACES ? sliceRange.length / KMTL_CUBE_FACES : 1)
                            : sliceRange.length;
    vdesc.resourceOptions = _options;
    vdesc.usage = _usage;
    vdesc.allowGPUOptimizedContents = _allowGPUOptimizedContents;
    vdesc.swizzle = swizzle;

    id view = [[KidoMTLTexture alloc] initWithDevice:_device
                                              handle:resp.handle
                                       allocatedSize:resp.arg0
                                          descriptor:vdesc
                                              parent:self
                                       relativeLevel:levelRange.location
                                       relativeSlice:sliceRange.location];
    [vdesc release];
    if (!view) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_TEXTURE;
        dreq.handle = resp.handle;
        [_device rpc:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
    }
    return view;
}

- (id)newTextureViewWithPixelFormat:(MTLPixelFormat)pixelFormat
                        textureType:(MTLTextureType)textureType
                             levels:(NSRange)levelRange
                             slices:(NSRange)sliceRange
{
    MTLTextureSwizzleChannels def = MTLTextureSwizzleChannelsMake(MTLTextureSwizzleRed,
                                                                  MTLTextureSwizzleGreen,
                                                                  MTLTextureSwizzleBlue,
                                                                  MTLTextureSwizzleAlpha);
    return [self newTextureViewWithPixelFormat:pixelFormat textureType:textureType
                                        levels:levelRange slices:sliceRange swizzle:def];
}

- (id)newTextureViewWithPixelFormat:(MTLPixelFormat)pixelFormat
{
    NSUInteger totalSlices = _arrayLength;
    if (_textureType == MTLTextureTypeCube || _textureType == MTLTextureTypeCubeArray)
        totalSlices *= KMTL_CUBE_FACES;
    return [self newTextureViewWithPixelFormat:pixelFormat
                                   textureType:_textureType
                                        levels:NSMakeRange(0, _mipmapLevelCount)
                                        slices:NSMakeRange(0, totalSlices)];
}

@end

/* --- KidoMTLSamplerState & KidoMTLDepthStencilState --- */

@implementation KidoMTLSamplerState

- (instancetype)initWithDevice:(KidoMTLDevice *)device handle:(uint64_t)handle label:(NSString *)label
{
    self = [super init];
    if (self) {
        _device = [device retain];
        _handle = handle;
        _label = [label copy];
    }
    return self;
}

- (void)dealloc
{
    if (_device && _handle != 0) {
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_DESTROY_SAMPLER;
        req.handle = _handle;
        [_device rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        _handle = 0;
    }
    [_label release];
    [_device release];
    [super dealloc];
}

- (uint64_t)kidoHandle { return _handle; }
- (id)device { return _device; }
- (NSString *)label { return _label; }
- (MTLResourceID)gpuResourceID { MTLResourceID r = { _handle }; return r; }

@end

@implementation KidoMTLDepthStencilState

- (instancetype)initWithDevice:(KidoMTLDevice *)device handle:(uint64_t)handle label:(NSString *)label
{
    self = [super init];
    if (self) {
        _device = [device retain];
        _handle = handle;
        _label = [label copy];
    }
    return self;
}

- (void)dealloc
{
    if (_device && _handle != 0) {
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_DESTROY_DEPTH_STENCIL;
        req.handle = _handle;
        [_device rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        _handle = 0;
    }
    [_label release];
    [_device release];
    [super dealloc];
}

- (uint64_t)kidoHandle { return _handle; }
- (id)device { return _device; }
- (NSString *)label { return _label; }

@end

/* --- KidoMTLDevice Graphics Resource Creation (Gated by KMTL_FEAT_GRAPHICS) --- */

@implementation KidoMTLDevice (GraphicsResources)

- (id)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor
{
    if (![self kidoSupportsGraphics] || !descriptor || descriptor.pixelFormat == MTLPixelFormatInvalid)
        return nil;
    if (descriptor.width == 0 || descriptor.height == 0 || descriptor.depth == 0)
        return nil;
    if (descriptor.width > UINT32_MAX || descriptor.height > UINT32_MAX ||
        descriptor.depth > UINT32_MAX || descriptor.mipmapLevelCount > UINT32_MAX ||
        descriptor.sampleCount > UINT32_MAX || descriptor.arrayLength > UINT32_MAX)
        return nil;

    NSUInteger effMips = descriptor.mipmapLevelCount > 0 ? descriptor.mipmapLevelCount : 1;
    NSUInteger effSamples = descriptor.sampleCount > 0 ? descriptor.sampleCount : 1;
    NSUInteger effArray = descriptor.arrayLength > 0 ? descriptor.arrayLength : 1;

    if (KidoPixelFormatIsBC(descriptor.pixelFormat)) {
        if (effSamples != 1)
            return nil;
        MTLTextureType tt = descriptor.textureType;
        if (tt == MTLTextureType1D || tt == MTLTextureType1DArray ||
            tt == MTLTextureType2DMultisample || tt == MTLTextureType2DMultisampleArray ||
            tt == MTLTextureTypeTextureBuffer)
            return nil;
    }

    MTLSizeAndAlign checkedSize;
    if (!KidoTextureSizeAndAlignForDescriptor(descriptor, 256u, &checkedSize))
        return nil;

    MTLStorageMode effStorage = descriptor.storageMode;
    MTLResourceOptions effOptions = descriptor.resourceOptions;
    if ([self hasUnifiedMemory] && effStorage == MTLStorageModeManaged) {
        effStorage = MTLStorageModeShared;
        effOptions = (effOptions & ~MTLResourceStorageModeMask) | MTLResourceStorageModeShared;
    }

    struct kmtl_texture_desc td;
    memset(&td, 0, sizeof(td));
    td.texture_type = (uint32_t)descriptor.textureType;
    td.pixel_format = (uint32_t)descriptor.pixelFormat;
    td.width = (uint32_t)descriptor.width;
    td.height = (uint32_t)descriptor.height;
    td.depth = (uint32_t)descriptor.depth;
    td.mipmap_level_count = (uint32_t)effMips;
    td.sample_count = (uint32_t)effSamples;
    td.array_length = (uint32_t)effArray;
    td.resource_options = (uint32_t)effOptions;
    td.storage_mode = (uint32_t)effStorage;
    td.usage = (uint32_t)descriptor.usage;
    td.allow_gpu_optimized = descriptor.allowGPUOptimizedContents ? 1u : 0u;
    if ([descriptor kidoHasCustomSwizzle]) {
        MTLTextureSwizzleChannels sw = descriptor.swizzle;
        td.swizzle[0] = (uint8_t)sw.red;
        td.swizzle[1] = (uint8_t)sw.green;
        td.swizzle[2] = (uint8_t)sw.blue;
        td.swizzle[3] = (uint8_t)sw.alpha;
        td.flags |= KMTL_TEX_DESC_FLAG_SWIZZLE;
    }

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_TEXTURE;

    kern_return_t kr = [self rpc:&req inBuf:&td inLen:(uint32_t)sizeof(td) resp:&resp outBuf:NULL outCap:0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0)
        return nil;

    MTLTextureDescriptor *descCopy = [descriptor copy];
    descCopy.resourceOptions = effOptions;
    descCopy.mipmapLevelCount = effMips;
    descCopy.sampleCount = effSamples;
    descCopy.arrayLength = effArray;
    uint32_t hostMips = KidoLo32(resp.arg1);
    uint32_t hostSamples = KidoHi32(resp.arg1);
    if (hostMips > 0) descCopy.mipmapLevelCount = hostMips;
    if (hostSamples > 0) descCopy.sampleCount = hostSamples;

    id tex = [[KidoMTLTexture alloc] initWithDevice:self
                                             handle:resp.handle
                                      allocatedSize:resp.arg0
                                         descriptor:descCopy
                                             parent:nil
                                      relativeLevel:0
                                      relativeSlice:0];
    [descCopy release];
    if (!tex) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_TEXTURE;
        dreq.handle = resp.handle;
        [self rpc:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
    }
    return tex;
}

- (id)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor
                     iosurface:(void *)iosurface
                         plane:(NSUInteger)plane
{
    if (![self kidoSupportsIOSurface] || !descriptor || !iosurface)
        return nil;

    kmtl_iosurf_abi_t *abi = (kmtl_iosurf_abi_t *)iosurface;
    if (abi->magic != KMTL_IOSURF_MAGIC || abi->version != KMTL_IOSURF_VER)
        return nil;

    if (__atomic_load_n(&abi->has_token, __ATOMIC_ACQUIRE) != 0u) {
        struct kmtl_iosurface_info info;
        memset(&info, 0, sizeof(info));
        KidoMTLTexture *imported = [self kidoImportIOSurfaceToken:abi->token
                                                            usage:descriptor.usage
                                                          outInfo:&info];
        if (!imported)
            return nil;
        [imported kidoSetIOSurface:iosurface plane:plane];
        return imported;
    }

    KidoMTLTexture *tex = [self newTextureWithDescriptor:descriptor];
    if (!tex)
        return nil;

    struct kmtl_iosurface_info info;
    memset(&info, 0, sizeof(info));
    if (![self kidoExportTexture:tex outInfo:&info]) {
        [tex release];
        return nil;
    }

    typedef bool (*kmtl_iosurf_set_tok_fn)(void *, const uint8_t *);
    static kmtl_iosurf_set_tok_fn sSetTok = NULL;
    static dispatch_once_t sTokOnce;
    dispatch_once(&sTokOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "KidoIOSurfaceSetToken");
        memcpy(&sSetTok, &p, sizeof(p));
    });
    abi->bytes_per_row = info.bytes_per_row;
    if (sSetTok) {
        (void)sSetTok(iosurface, info.token);
    } else {
        memcpy(abi->token, info.token, KMTL_IOSURFACE_TOKEN_LEN);
        __atomic_store_n(&abi->has_token, 1u, __ATOMIC_RELEASE);
    }
    [tex kidoSetIOSurface:iosurface plane:plane];
    return tex;
}

- (id)newSamplerStateWithDescriptor:(MTLSamplerDescriptor *)descriptor
{
    if (![self kidoSupportsGraphics] || !descriptor)
        return nil;

    struct kmtl_sampler_desc sd;
    memset(&sd, 0, sizeof(sd));
    sd.min_filter = (uint32_t)descriptor.minFilter;
    sd.mag_filter = (uint32_t)descriptor.magFilter;
    sd.mip_filter = (uint32_t)descriptor.mipFilter;
    sd.max_anisotropy = (uint32_t)(descriptor.maxAnisotropy > 0 ? descriptor.maxAnisotropy : 1);
    sd.s_address_mode = (uint32_t)descriptor.sAddressMode;
    sd.t_address_mode = (uint32_t)descriptor.tAddressMode;
    sd.r_address_mode = (uint32_t)descriptor.rAddressMode;
    sd.border_color = (uint32_t)descriptor.borderColor;
    sd.normalized_coordinates = descriptor.normalizedCoordinates ? 1u : 0u;
    sd.compare_function = (uint32_t)descriptor.compareFunction;
    sd.lod_min_clamp = descriptor.lodMinClamp;
    sd.lod_max_clamp = descriptor.lodMaxClamp;
    sd.lod_average = descriptor.lodAverage ? 1u : 0u;
    sd.support_argument_buffers = descriptor.supportArgumentBuffers ? 1u : 0u;

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_SAMPLER;

    kern_return_t kr = [self rpc:&req inBuf:&sd inLen:(uint32_t)sizeof(sd) resp:&resp outBuf:NULL outCap:0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0)
        return nil;

    id samp = [[KidoMTLSamplerState alloc] initWithDevice:self handle:resp.handle label:descriptor.label];
    if (!samp) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_SAMPLER;
        dreq.handle = resp.handle;
        [self rpc:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
    }
    return samp;
}

static void
KidoPackStencilDesc(MTLStencilDescriptor *src, struct kmtl_stencil_desc *dst)
{
    dst->stencil_compare_function = (uint32_t)src.stencilCompareFunction;
    dst->stencil_failure_operation = (uint32_t)src.stencilFailureOperation;
    dst->depth_failure_operation = (uint32_t)src.depthFailureOperation;
    dst->depth_stencil_pass_operation = (uint32_t)src.depthStencilPassOperation;
    dst->read_mask = src.readMask;
    dst->write_mask = src.writeMask;
}

- (id)newDepthStencilStateWithDescriptor:(MTLDepthStencilDescriptor *)descriptor
{
    if (![self kidoSupportsGraphics] || !descriptor)
        return nil;

    struct kmtl_depth_stencil_desc dsd;
    memset(&dsd, 0, sizeof(dsd));
    dsd.depth_compare_function = (uint32_t)descriptor.depthCompareFunction;
    dsd.depth_write_enabled = descriptor.isDepthWriteEnabled ? 1u : 0u;
    if (descriptor.frontFaceStencil) {
        dsd.has_front_stencil = 1u;
        KidoPackStencilDesc(descriptor.frontFaceStencil, &dsd.front_stencil);
    }
    if (descriptor.backFaceStencil) {
        dsd.has_back_stencil = 1u;
        KidoPackStencilDesc(descriptor.backFaceStencil, &dsd.back_stencil);
    }

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_DEPTH_STENCIL;

    kern_return_t kr = [self rpc:&req inBuf:&dsd inLen:(uint32_t)sizeof(dsd) resp:&resp outBuf:NULL outCap:0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0)
        return nil;

    id st = [[KidoMTLDepthStencilState alloc] initWithDevice:self handle:resp.handle label:descriptor.label];
    if (!st) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_DEPTH_STENCIL;
        dreq.handle = resp.handle;
        [self rpc:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
    }
    return st;
}

@end
