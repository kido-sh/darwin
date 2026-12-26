/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 The kido authors
 *
 * Clean-room public Metal.framework Objective-C header matching KidoDarwin's
 * open-source Metal.framework ABI.
 */

#ifndef _KIDO_METAL_H_
#define _KIDO_METAL_H_

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#import <Metal/MTLDrawable.h>
#endif
#include <dispatch/dispatch.h>
#include <stdint.h>
#include <stddef.h>
#include <Metal/MTLAccelerationStructureTypes.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef uint64_t MTLGPUAddress;
typedef uint64_t MTLTimestamp;

typedef struct {
    unsigned long x, y, z;
} MTLOrigin;

typedef struct {
    unsigned long width, height, depth;
} MTLSize;

typedef struct {
    MTLOrigin origin;
    MTLSize size;
} MTLRegion;

typedef struct {
    unsigned long size;
    unsigned long align;
} MTLSizeAndAlign;

typedef struct MTLResourceID {
    uint64_t _impl;
} MTLResourceID;

typedef struct {
    double originX, originY, width, height, znear, zfar;
} MTLViewport;

typedef struct {
    unsigned long x, y, width, height;
} MTLScissorRect;

typedef struct {
    double red;
    double green;
    double blue;
    double alpha;
} MTLClearColor;

typedef struct {
    uint32_t vertexCount;
    uint32_t instanceCount;
    uint32_t vertexStart;
    uint32_t baseInstance;
} MTLDrawPrimitivesIndirectArguments;

typedef struct {
    uint32_t indexCount;
    uint32_t instanceCount;
    uint32_t indexStart;
    int32_t  baseVertex;
    uint32_t baseInstance;
} MTLDrawIndexedPrimitivesIndirectArguments;

static inline MTLOrigin MTLOriginMake(unsigned long x, unsigned long y, unsigned long z) {
    MTLOrigin o = { x, y, z };
    return o;
}

static inline MTLSize MTLSizeMake(unsigned long width, unsigned long height, unsigned long depth) {
    MTLSize s = { width, height, depth };
    return s;
}

static inline MTLRegion MTLRegionMake1D(unsigned long x, unsigned long width) {
    MTLRegion r = { { x, 0, 0 }, { width, 1, 1 } };
    return r;
}

static inline MTLRegion MTLRegionMake2D(unsigned long x, unsigned long y,
                                        unsigned long width, unsigned long height) {
    MTLRegion r = { { x, y, 0 }, { width, height, 1 } };
    return r;
}

static inline MTLRegion MTLRegionMake3D(unsigned long x, unsigned long y, unsigned long z,
                                        unsigned long width, unsigned long height, unsigned long depth) {
    MTLRegion r = { { x, y, z }, { width, height, depth } };
    return r;
}

static inline MTLClearColor MTLClearColorMake(double red, double green, double blue, double alpha) {
    MTLClearColor c = { red, green, blue, alpha };
    return c;
}

#ifdef __OBJC__

typedef NS_ENUM(NSUInteger, MTLPurgeableState) {
    MTLPurgeableStateKeepCurrent = 1,
    MTLPurgeableStateNonVolatile = 2,
    MTLPurgeableStateVolatile    = 3,
    MTLPurgeableStateEmpty       = 4,
};

typedef NS_ENUM(NSUInteger, MTLCPUCacheMode) {
    MTLCPUCacheModeDefaultCache  = 0,
    MTLCPUCacheModeWriteCombined = 1,
};

typedef NS_ENUM(NSUInteger, MTLStorageMode) {
    MTLStorageModeShared     = 0,
    MTLStorageModeManaged    = 1,
    MTLStorageModePrivate    = 2,
    MTLStorageModeMemoryless = 3,
};

typedef NS_ENUM(NSUInteger, MTLHazardTrackingMode) {
    MTLHazardTrackingModeDefault   = 0,
    MTLHazardTrackingModeUntracked = 1,
    MTLHazardTrackingModeTracked   = 2,
};

typedef NS_OPTIONS(NSUInteger, MTLResourceOptions) {
    MTLResourceCPUCacheModeDefaultCache    = 0UL << 0,
    MTLResourceCPUCacheModeWriteCombined   = 1UL << 0,
    MTLResourceStorageModeShared           = 0UL << 4,
    MTLResourceStorageModeManaged          = 1UL << 4,
    MTLResourceStorageModePrivate          = 2UL << 4,
    MTLResourceStorageModeMemoryless       = 3UL << 4,
    MTLResourceHazardTrackingModeDefault   = 0UL << 8,
    MTLResourceHazardTrackingModeUntracked = 1UL << 8,
    MTLResourceHazardTrackingModeTracked   = 2UL << 8,
};

typedef NS_ENUM(NSInteger, MTLGPUFamily) {
    MTLGPUFamilyApple1  = 1001,
    MTLGPUFamilyApple2  = 1002,
    MTLGPUFamilyApple3  = 1003,
    MTLGPUFamilyApple4  = 1004,
    MTLGPUFamilyApple5  = 1005,
    MTLGPUFamilyApple6  = 1006,
    MTLGPUFamilyApple7  = 1007,
    MTLGPUFamilyApple8  = 1008,
    MTLGPUFamilyApple9  = 1009,
    MTLGPUFamilyApple10 = 1010,
    MTLGPUFamilyMac1    = 2001,
    MTLGPUFamilyMac2    = 2002,
    MTLGPUFamilyCommon1 = 3001,
    MTLGPUFamilyCommon2 = 3002,
    MTLGPUFamilyCommon3 = 3003,
    MTLGPUFamilyMetal3  = 5001,
    MTLGPUFamilyMetal4  = 5002,
};

typedef NS_OPTIONS(NSUInteger, MTLPipelineOption) {
    MTLPipelineOptionNone                    = 0,
    MTLPipelineOptionBindingInfo             = 1 << 0,
    MTLPipelineOptionBufferTypeInfo          = 1 << 1,
    MTLPipelineOptionFailOnBinaryArchiveMiss = 1 << 2,
};

typedef NS_ENUM(NSUInteger, MTLFunctionType) {
    MTLFunctionTypeVertex       = 1,
    MTLFunctionTypeFragment     = 2,
    MTLFunctionTypeKernel       = 3,
    MTLFunctionTypeVisible      = 5,
    MTLFunctionTypeIntersection = 6,
    MTLFunctionTypeMesh         = 7,
    MTLFunctionTypeObject       = 8,
};

typedef NS_ENUM(NSUInteger, MTLCommandBufferStatus) {
    MTLCommandBufferStatusNotEnqueued = 0,
    MTLCommandBufferStatusEnqueued    = 1,
    MTLCommandBufferStatusCommitted   = 2,
    MTLCommandBufferStatusScheduled   = 3,
    MTLCommandBufferStatusCompleted   = 4,
    MTLCommandBufferStatusError       = 5,
};

typedef NS_ENUM(NSUInteger, MTLDispatchType) {
    MTLDispatchTypeSerial     = 0,
    MTLDispatchTypeConcurrent = 1,
};

typedef NS_OPTIONS(NSUInteger, MTLResourceUsage) {
    MTLResourceUsageRead   = 1 << 0,
    MTLResourceUsageWrite  = 1 << 1,
    MTLResourceUsageSample = 1 << 2,
};

typedef NS_OPTIONS(NSUInteger, MTLBarrierScope) {
    MTLBarrierScopeBuffers       = 1 << 0,
    MTLBarrierScopeTextures      = 1 << 1,
    MTLBarrierScopeRenderTargets = 1 << 2,
};

typedef NS_OPTIONS(NSUInteger, MTLStages) {
    MTLStageVertex                = 1UL << 0,
    MTLStageFragment              = 1UL << 1,
    MTLStageTile                  = 1UL << 2,
    MTLStageObject                = 1UL << 3,
    MTLStageMesh                  = 1UL << 4,
    MTLStageResourceState         = 1UL << 26,
    MTLStageDispatch              = 1UL << 27,
    MTLStageBlit                  = 1UL << 28,
    MTLStageAccelerationStructure = 1UL << 29,
    MTLStageMachineLearning       = 1UL << 30,
    MTLStageAll                   = NSIntegerMax,
};

typedef NS_ENUM(NSInteger, MTLShaderValidation) {
    MTLShaderValidationDefault  = 0,
    MTLShaderValidationEnabled  = 1,
    MTLShaderValidationDisabled = 2,
};

typedef NS_ENUM(NSUInteger, MTLDataType) {
    MTLDataTypeNone   = 0,
    MTLDataTypeStruct = 1,
    MTLDataTypeArray  = 2,
    MTLDataTypeFloat  = 3,
    MTLDataTypeHalf   = 16,
    MTLDataTypeInt    = 29,
    MTLDataTypeUInt   = 33,
    MTLDataTypeShort  = 37,
    MTLDataTypeUShort = 41,
    MTLDataTypeChar   = 45,
    MTLDataTypeUChar  = 49,
    MTLDataTypeBool   = 53,
    MTLDataTypeLong   = 81,
    MTLDataTypeULong  = 85,
    MTLDataTypeBFloat = 121,
};

typedef NS_ENUM(NSUInteger, MTLLanguageVersion) {
    MTLLanguageVersion2_4 = (2 << 16) + 4,
    MTLLanguageVersion3_0 = (3 << 16) + 0,
    MTLLanguageVersion3_1 = (3 << 16) + 1,
    MTLLanguageVersion3_2 = (3 << 16) + 2,
    MTLLanguageVersion4_0 = (4 << 16) + 0,
    MTLLanguageVersion4_1 = (4 << 16) + 1,
};

typedef NS_ENUM(NSUInteger, MTLPixelFormat) {
    MTLPixelFormatInvalid               = 0,
    MTLPixelFormatA8Unorm               = 1,
    MTLPixelFormatR8Unorm               = 10,
    MTLPixelFormatR8Unorm_sRGB          = 11,
    MTLPixelFormatR8Snorm               = 12,
    MTLPixelFormatR8Uint                = 13,
    MTLPixelFormatR8Sint                = 14,
    MTLPixelFormatR16Unorm              = 20,
    MTLPixelFormatR16Snorm              = 22,
    MTLPixelFormatR16Uint               = 23,
    MTLPixelFormatR16Sint               = 24,
    MTLPixelFormatR16Float              = 25,
    MTLPixelFormatRG8Unorm              = 30,
    MTLPixelFormatRG8Unorm_sRGB         = 31,
    MTLPixelFormatRG8Snorm              = 32,
    MTLPixelFormatRG8Uint               = 33,
    MTLPixelFormatRG8Sint               = 34,
    MTLPixelFormatR32Uint               = 53,
    MTLPixelFormatR32Sint               = 54,
    MTLPixelFormatR32Float              = 55,
    MTLPixelFormatRG16Unorm             = 60,
    MTLPixelFormatRG16Snorm             = 62,
    MTLPixelFormatRG16Uint              = 63,
    MTLPixelFormatRG16Sint              = 64,
    MTLPixelFormatRG16Float             = 65,
    MTLPixelFormatRGBA8Unorm            = 70,
    MTLPixelFormatRGBA8Unorm_sRGB       = 71,
    MTLPixelFormatRGBA8Snorm            = 72,
    MTLPixelFormatRGBA8Uint             = 73,
    MTLPixelFormatRGBA8Sint             = 74,
    MTLPixelFormatBGRA8Unorm            = 80,
    MTLPixelFormatBGRA8Unorm_sRGB       = 81,
    MTLPixelFormatRGB10A2Unorm          = 90,
    MTLPixelFormatRGB10A2Uint           = 91,
    MTLPixelFormatRG11B10Float          = 92,
    MTLPixelFormatRGB9E5Float           = 93,
    MTLPixelFormatBGR10A2Unorm          = 94,
    MTLPixelFormatRG32Uint              = 103,
    MTLPixelFormatRG32Sint              = 104,
    MTLPixelFormatRG32Float             = 105,
    MTLPixelFormatRGBA16Unorm           = 110,
    MTLPixelFormatRGBA16Snorm           = 112,
    MTLPixelFormatRGBA16Uint            = 113,
    MTLPixelFormatRGBA16Sint            = 114,
    MTLPixelFormatRGBA16Float           = 115,
    MTLPixelFormatRGBA32Uint            = 123,
    MTLPixelFormatRGBA32Sint            = 124,
    MTLPixelFormatRGBA32Float           = 125,
    MTLPixelFormatBC1_RGBA              = 130,
    MTLPixelFormatBC1_RGBA_sRGB         = 131,
    MTLPixelFormatBC2_RGBA              = 132,
    MTLPixelFormatBC2_RGBA_sRGB         = 133,
    MTLPixelFormatBC3_RGBA              = 134,
    MTLPixelFormatBC3_RGBA_sRGB         = 135,
    MTLPixelFormatBC4_RUnorm            = 140,
    MTLPixelFormatBC4_RSnorm            = 141,
    MTLPixelFormatBC5_RGUnorm           = 142,
    MTLPixelFormatBC5_RGSnorm           = 143,
    MTLPixelFormatBC6H_RGBFloat         = 150,
    MTLPixelFormatBC6H_RGBUfloat        = 151,
    MTLPixelFormatBC7_RGBAUnorm         = 152,
    MTLPixelFormatBC7_RGBAUnorm_sRGB    = 153,
    MTLPixelFormatEAC_RGBA8             = 178,
    MTLPixelFormatEAC_RGBA8_sRGB        = 179,
    MTLPixelFormatASTC_4x4_sRGB         = 186,
    MTLPixelFormatASTC_8x8_sRGB         = 194,
    MTLPixelFormatASTC_4x4_LDR          = 204,
    MTLPixelFormatASTC_8x8_LDR          = 212,
    MTLPixelFormatASTC_4x4_HDR          = 222,
    MTLPixelFormatASTC_8x8_HDR          = 230,
    MTLPixelFormatDepth16Unorm          = 250,
    MTLPixelFormatDepth32Float          = 252,
    MTLPixelFormatStencil8              = 253,
    MTLPixelFormatDepth24Unorm_Stencil8 = 255,
    MTLPixelFormatDepth32Float_Stencil8 = 260,
    MTLPixelFormatX32_Stencil8          = 261,
    MTLPixelFormatX24_Stencil8          = 262,
};

typedef NS_ENUM(NSUInteger, MTLTextureType) {
    MTLTextureType1D                 = 0,
    MTLTextureType1DArray            = 1,
    MTLTextureType2D                 = 2,
    MTLTextureType2DArray            = 3,
    MTLTextureType2DMultisample      = 4,
    MTLTextureTypeCube               = 5,
    MTLTextureTypeCubeArray          = 6,
    MTLTextureType3D                 = 7,
    MTLTextureType2DMultisampleArray = 8,
    MTLTextureTypeTextureBuffer      = 9,
};

typedef NS_ENUM(uint8_t, MTLTextureSwizzle) {
    MTLTextureSwizzleZero  = 0,
    MTLTextureSwizzleOne   = 1,
    MTLTextureSwizzleRed   = 2,
    MTLTextureSwizzleGreen = 3,
    MTLTextureSwizzleBlue  = 4,
    MTLTextureSwizzleAlpha = 5,
};

typedef struct {
    MTLTextureSwizzle red;
    MTLTextureSwizzle green;
    MTLTextureSwizzle blue;
    MTLTextureSwizzle alpha;
} MTLTextureSwizzleChannels;

static inline MTLTextureSwizzleChannels MTLTextureSwizzleChannelsMake(
    MTLTextureSwizzle r, MTLTextureSwizzle g, MTLTextureSwizzle b, MTLTextureSwizzle a) {
    MTLTextureSwizzleChannels c = { r, g, b, a };
    return c;
}

typedef NS_OPTIONS(NSUInteger, MTLTextureUsage) {
    MTLTextureUsageUnknown         = 0x0000,
    MTLTextureUsageShaderRead      = 0x0001,
    MTLTextureUsageShaderWrite     = 0x0002,
    MTLTextureUsageRenderTarget    = 0x0004,
    MTLTextureUsagePixelFormatView = 0x0010,
    MTLTextureUsageShaderAtomic    = 0x0020,
};

typedef NS_ENUM(NSUInteger, MTLSamplerMinMagFilter) {
    MTLSamplerMinMagFilterNearest = 0,
    MTLSamplerMinMagFilterLinear  = 1,
};

typedef NS_ENUM(NSUInteger, MTLSamplerMipFilter) {
    MTLSamplerMipFilterNotMipmapped = 0,
    MTLSamplerMipFilterNearest      = 1,
    MTLSamplerMipFilterLinear       = 2,
};

typedef NS_ENUM(NSUInteger, MTLSamplerAddressMode) {
    MTLSamplerAddressModeClampToEdge        = 0,
    MTLSamplerAddressModeMirrorClampToEdge  = 1,
    MTLSamplerAddressModeRepeat             = 2,
    MTLSamplerAddressModeMirrorRepeat       = 3,
    MTLSamplerAddressModeClampToZero        = 4,
    MTLSamplerAddressModeClampToBorderColor = 5,
};

typedef NS_ENUM(NSUInteger, MTLSamplerBorderColor) {
    MTLSamplerBorderColorTransparentBlack = 0,
    MTLSamplerBorderColorOpaqueBlack      = 1,
    MTLSamplerBorderColorOpaqueWhite      = 2,
};

typedef NS_ENUM(NSUInteger, MTLCompareFunction) {
    MTLCompareFunctionNever        = 0,
    MTLCompareFunctionLess         = 1,
    MTLCompareFunctionEqual        = 2,
    MTLCompareFunctionLessEqual    = 3,
    MTLCompareFunctionGreater      = 4,
    MTLCompareFunctionNotEqual     = 5,
    MTLCompareFunctionGreaterEqual = 6,
    MTLCompareFunctionAlways       = 7,
};

typedef NS_ENUM(NSUInteger, MTLStencilOperation) {
    MTLStencilOperationKeep           = 0,
    MTLStencilOperationZero           = 1,
    MTLStencilOperationReplace        = 2,
    MTLStencilOperationIncrementClamp = 3,
    MTLStencilOperationDecrementClamp = 4,
    MTLStencilOperationInvert         = 5,
    MTLStencilOperationIncrementWrap  = 6,
    MTLStencilOperationDecrementWrap  = 7,
};

typedef NS_ENUM(NSUInteger, MTLVertexFormat) {
    MTLVertexFormatInvalid                = 0,
    MTLVertexFormatUChar2                 = 1,
    MTLVertexFormatUChar3                 = 2,
    MTLVertexFormatUChar4                 = 3,
    MTLVertexFormatChar2                  = 4,
    MTLVertexFormatChar3                  = 5,
    MTLVertexFormatChar4                  = 6,
    MTLVertexFormatUChar2Normalized       = 7,
    MTLVertexFormatUChar3Normalized       = 8,
    MTLVertexFormatUChar4Normalized       = 9,
    MTLVertexFormatChar2Normalized        = 10,
    MTLVertexFormatChar3Normalized        = 11,
    MTLVertexFormatChar4Normalized        = 12,
    MTLVertexFormatUShort2                = 13,
    MTLVertexFormatUShort3                = 14,
    MTLVertexFormatUShort4                = 15,
    MTLVertexFormatShort2                 = 16,
    MTLVertexFormatShort3                 = 17,
    MTLVertexFormatShort4                 = 18,
    MTLVertexFormatUShort2Normalized      = 19,
    MTLVertexFormatUShort3Normalized      = 20,
    MTLVertexFormatUShort4Normalized      = 21,
    MTLVertexFormatShort2Normalized       = 22,
    MTLVertexFormatShort3Normalized       = 23,
    MTLVertexFormatShort4Normalized       = 24,
    MTLVertexFormatHalf2                  = 25,
    MTLVertexFormatHalf3                  = 26,
    MTLVertexFormatHalf4                  = 27,
    MTLVertexFormatFloat                  = 28,
    MTLVertexFormatFloat2                 = 29,
    MTLVertexFormatFloat3                 = 30,
    MTLVertexFormatFloat4                 = 31,
    MTLVertexFormatInt                    = 32,
    MTLVertexFormatInt2                   = 33,
    MTLVertexFormatInt3                   = 34,
    MTLVertexFormatInt4                   = 35,
    MTLVertexFormatUInt                   = 36,
    MTLVertexFormatUInt2                  = 37,
    MTLVertexFormatUInt3                  = 38,
    MTLVertexFormatUInt4                  = 39,
    MTLVertexFormatInt1010102Normalized   = 40,
    MTLVertexFormatUInt1010102Normalized  = 41,
    MTLVertexFormatUChar4Normalized_BGRA  = 42,
    MTLVertexFormatUChar                  = 45,
    MTLVertexFormatChar                   = 46,
    MTLVertexFormatUCharNormalized        = 47,
    MTLVertexFormatCharNormalized         = 48,
    MTLVertexFormatUShort                 = 49,
    MTLVertexFormatShort                  = 50,
    MTLVertexFormatUShortNormalized       = 51,
    MTLVertexFormatShortNormalized        = 52,
    MTLVertexFormatHalf                   = 53,
    MTLVertexFormatFloatRG11B10           = 54,
    MTLVertexFormatFloatRGB9E5            = 55,
};

typedef NS_ENUM(NSUInteger, MTLVertexStepFunction) {
    MTLVertexStepFunctionConstant             = 0,
    MTLVertexStepFunctionPerVertex            = 1,
    MTLVertexStepFunctionPerInstance          = 2,
    MTLVertexStepFunctionPerPatch             = 3,
    MTLVertexStepFunctionPerPatchControlPoint = 4,
};

static const NSUInteger MTLBufferLayoutStrideDynamic = NSUIntegerMax;

typedef NS_ENUM(NSUInteger, MTLBlendFactor) {
    MTLBlendFactorZero                     = 0,
    MTLBlendFactorOne                      = 1,
    MTLBlendFactorSourceColor              = 2,
    MTLBlendFactorOneMinusSourceColor      = 3,
    MTLBlendFactorSourceAlpha              = 4,
    MTLBlendFactorOneMinusSourceAlpha      = 5,
    MTLBlendFactorDestinationColor         = 6,
    MTLBlendFactorOneMinusDestinationColor = 7,
    MTLBlendFactorDestinationAlpha         = 8,
    MTLBlendFactorOneMinusDestinationAlpha = 9,
    MTLBlendFactorSourceAlphaSaturated     = 10,
    MTLBlendFactorBlendColor               = 11,
    MTLBlendFactorOneMinusBlendColor       = 12,
    MTLBlendFactorBlendAlpha               = 13,
    MTLBlendFactorOneMinusBlendAlpha       = 14,
    MTLBlendFactorSource1Color             = 15,
    MTLBlendFactorOneMinusSource1Color     = 16,
    MTLBlendFactorSource1Alpha             = 17,
    MTLBlendFactorOneMinusSource1Alpha     = 18,
};

typedef NS_ENUM(NSUInteger, MTLBlendOperation) {
    MTLBlendOperationAdd             = 0,
    MTLBlendOperationSubtract        = 1,
    MTLBlendOperationReverseSubtract = 2,
    MTLBlendOperationMin             = 3,
    MTLBlendOperationMax             = 4,
};

typedef NS_OPTIONS(NSUInteger, MTLColorWriteMask) {
    MTLColorWriteMaskNone  = 0,
    MTLColorWriteMaskRed   = 0x1 << 3,
    MTLColorWriteMaskGreen = 0x1 << 2,
    MTLColorWriteMaskBlue  = 0x1 << 1,
    MTLColorWriteMaskAlpha = 0x1 << 0,
    MTLColorWriteMaskAll   = 0xf,
};

typedef NS_ENUM(NSUInteger, MTLPrimitiveTopologyClass) {
    MTLPrimitiveTopologyClassUnspecified = 0,
    MTLPrimitiveTopologyClassPoint       = 1,
    MTLPrimitiveTopologyClassLine        = 2,
    MTLPrimitiveTopologyClassTriangle    = 3,
};

typedef NS_ENUM(NSUInteger, MTLLoadAction) {
    MTLLoadActionDontCare = 0,
    MTLLoadActionLoad     = 1,
    MTLLoadActionClear    = 2,
};

typedef NS_ENUM(NSUInteger, MTLStoreAction) {
    MTLStoreActionDontCare                   = 0,
    MTLStoreActionStore                      = 1,
    MTLStoreActionMultisampleResolve         = 2,
    MTLStoreActionStoreAndMultisampleResolve = 3,
    MTLStoreActionUnknown                    = 4,
    MTLStoreActionCustomSampleDepthStore     = 5,
};

typedef NS_OPTIONS(NSUInteger, MTLStoreActionOptions) {
    MTLStoreActionOptionNone                  = 0,
    MTLStoreActionOptionCustomSamplePositions = 1 << 0,
};

typedef NS_ENUM(NSUInteger, MTLMultisampleDepthResolveFilter) {
    MTLMultisampleDepthResolveFilterSample0 = 0,
    MTLMultisampleDepthResolveFilterMin     = 1,
    MTLMultisampleDepthResolveFilterMax     = 2,
};

typedef NS_ENUM(NSUInteger, MTLMultisampleStencilResolveFilter) {
    MTLMultisampleStencilResolveFilterSample0             = 0,
    MTLMultisampleStencilResolveFilterDepthResolvedSample = 1,
};

typedef NS_ENUM(NSUInteger, MTLPrimitiveType) {
    MTLPrimitiveTypePoint         = 0,
    MTLPrimitiveTypeLine          = 1,
    MTLPrimitiveTypeLineStrip     = 2,
    MTLPrimitiveTypeTriangle      = 3,
    MTLPrimitiveTypeTriangleStrip = 4,
};

typedef NS_ENUM(NSUInteger, MTLIndexType) {
    MTLIndexTypeUInt16 = 0,
    MTLIndexTypeUInt32 = 1,
};

typedef NS_ENUM(NSUInteger, MTLCullMode) {
    MTLCullModeNone  = 0,
    MTLCullModeFront = 1,
    MTLCullModeBack  = 2,
};

typedef NS_ENUM(NSUInteger, MTLWinding) {
    MTLWindingClockwise        = 0,
    MTLWindingCounterClockwise = 1,
};

typedef NS_ENUM(NSUInteger, MTLDepthClipMode) {
    MTLDepthClipModeClip  = 0,
    MTLDepthClipModeClamp = 1,
};

typedef NS_ENUM(NSUInteger, MTLTriangleFillMode) {
    MTLTriangleFillModeFill  = 0,
    MTLTriangleFillModeLines = 1,
};

typedef NS_OPTIONS(NSUInteger, MTLRenderStages) {
    MTLRenderStageVertex   = (1UL << 0),
    MTLRenderStageFragment = (1UL << 1),
    MTLRenderStageTile     = (1UL << 2),
    MTLRenderStageObject   = (1UL << 3),
    MTLRenderStageMesh     = (1UL << 4),
};

typedef NS_OPTIONS(NSUInteger, MTLBlitOption) {
    MTLBlitOptionNone                    = 0,
    MTLBlitOptionDepthFromDepthStencil   = 1 << 0,
    MTLBlitOptionStencilFromDepthStencil = 1 << 1,
    MTLBlitOptionRowLinearPVRTC          = 1 << 2,
};

@protocol MTLDevice;
@protocol MTLBuffer;
@protocol MTLTexture;
@protocol MTLSamplerState;
@protocol MTLDepthStencilState;
@protocol MTLCommandQueue;
@protocol MTLCommandBuffer;
@protocol MTLCommandEncoder;
@protocol MTLComputeCommandEncoder;
@protocol MTLBlitCommandEncoder;
@protocol MTLRenderCommandEncoder;
@protocol MTLAccelerationStructure;
@protocol MTLAccelerationStructureCommandEncoder;
@protocol MTLLibrary;
@protocol MTLFunction;
@protocol MTLComputePipelineState;
@protocol MTLRenderPipelineState;
@protocol MTLEvent;
@protocol MTLSharedEvent;
@protocol MTLFence;

typedef void (^MTLDeviceNotificationHandler)(id<MTLDevice> device, NSString *notifyName);
typedef void (^MTLCommandBufferHandler)(id<MTLCommandBuffer> commandBuffer);
typedef void (^MTLNewRenderPipelineStateCompletionHandler)(id<MTLRenderPipelineState> renderPipelineState, NSError *error);

extern NSString *const MTLLibraryErrorDomain;
extern NSString *const MTLCommandBufferErrorDomain;
extern NSString *const MTLCommandBufferEncoderInfoErrorKey;
extern NSString *const MTLDeviceErrorDomain;
extern NSString *const MTLDeviceWasAddedNotification;
extern NSString *const MTLDeviceRemovalRequestedNotification;
extern NSString *const MTLDeviceWasRemovedNotification;

extern id<MTLDevice> MTLCreateSystemDefaultDevice(void);
extern NSArray<id<MTLDevice>> *MTLCopyAllDevices(void);
extern NSArray<id<MTLDevice>> *MTLCopyAllDevicesWithObserver(id *observer, MTLDeviceNotificationHandler handler);
extern void MTLRemoveDeviceObserver(id observer);

@interface MTLCompileOptions : NSObject <NSCopying>
@property (nonatomic, copy) NSDictionary *preprocessorMacros;
@property (nonatomic) BOOL fastMathEnabled;
@property (nonatomic) MTLLanguageVersion languageVersion;
@end

@interface MTLFunctionConstantValues : NSObject <NSCopying>
- (void)setConstantValue:(const void *)value type:(MTLDataType)type atIndex:(NSUInteger)index;
- (void)setConstantValues:(const void *)values type:(MTLDataType)type withRange:(NSRange)range;
- (void)setConstantValue:(const void *)value type:(MTLDataType)type withName:(NSString *)name;
- (void)reset;
@end

@interface MTLComputePipelineDescriptor : NSObject <NSCopying>
@property (nonatomic, copy) NSString *label;
@property (nonatomic, retain) id<MTLFunction> computeFunction;
@property (nonatomic) BOOL threadGroupSizeIsMultipleOfThreadExecutionWidth;
@property (nonatomic) NSUInteger maxTotalThreadsPerThreadgroup;
- (void)reset;
@end

@interface MTLTextureDescriptor : NSObject <NSCopying>
+ (MTLTextureDescriptor *)texture2DDescriptorWithPixelFormat:(MTLPixelFormat)pixelFormat
                                                       width:(NSUInteger)width
                                                      height:(NSUInteger)height
                                                   mipmapped:(BOOL)mipmapped;
+ (MTLTextureDescriptor *)textureCubeDescriptorWithPixelFormat:(MTLPixelFormat)pixelFormat
                                                          size:(NSUInteger)size
                                                     mipmapped:(BOOL)mipmapped;
+ (MTLTextureDescriptor *)textureBufferDescriptorWithPixelFormat:(MTLPixelFormat)pixelFormat
                                                           width:(NSUInteger)width
                                                 resourceOptions:(MTLResourceOptions)resourceOptions
                                                           usage:(MTLTextureUsage)usage;
@property (nonatomic) MTLTextureType textureType;
@property (nonatomic) MTLPixelFormat pixelFormat;
@property (nonatomic) NSUInteger width;
@property (nonatomic) NSUInteger height;
@property (nonatomic) NSUInteger depth;
@property (nonatomic) NSUInteger mipmapLevelCount;
@property (nonatomic) NSUInteger sampleCount;
@property (nonatomic) NSUInteger arrayLength;
@property (nonatomic) MTLResourceOptions resourceOptions;
@property (nonatomic) MTLCPUCacheMode cpuCacheMode;
@property (nonatomic) MTLStorageMode storageMode;
@property (nonatomic) MTLHazardTrackingMode hazardTrackingMode;
@property (nonatomic) MTLTextureUsage usage;
@property (nonatomic) BOOL allowGPUOptimizedContents;
@property (nonatomic) MTLTextureSwizzleChannels swizzle;
@end

@interface MTLSamplerDescriptor : NSObject <NSCopying>
@property (nonatomic) MTLSamplerMinMagFilter minFilter;
@property (nonatomic) MTLSamplerMinMagFilter magFilter;
@property (nonatomic) MTLSamplerMipFilter mipFilter;
@property (nonatomic) NSUInteger maxAnisotropy;
@property (nonatomic) MTLSamplerAddressMode sAddressMode;
@property (nonatomic) MTLSamplerAddressMode tAddressMode;
@property (nonatomic) MTLSamplerAddressMode rAddressMode;
@property (nonatomic) MTLSamplerBorderColor borderColor;
@property (nonatomic) BOOL normalizedCoordinates;
@property (nonatomic) float lodMinClamp;
@property (nonatomic) float lodMaxClamp;
@property (nonatomic) BOOL lodAverage;
@property (nonatomic) MTLCompareFunction compareFunction;
@property (nonatomic) BOOL supportArgumentBuffers;
@property (nonatomic, copy) NSString *label;
@end

@interface MTLStencilDescriptor : NSObject <NSCopying>
@property (nonatomic) MTLCompareFunction stencilCompareFunction;
@property (nonatomic) MTLStencilOperation stencilFailureOperation;
@property (nonatomic) MTLStencilOperation depthFailureOperation;
@property (nonatomic) MTLStencilOperation depthStencilPassOperation;
@property (nonatomic) uint32_t readMask;
@property (nonatomic) uint32_t writeMask;
@end

@interface MTLDepthStencilDescriptor : NSObject <NSCopying>
@property (nonatomic) MTLCompareFunction depthCompareFunction;
@property (nonatomic, getter=isDepthWriteEnabled) BOOL depthWriteEnabled;
@property (nonatomic, copy) MTLStencilDescriptor *frontFaceStencil;
@property (nonatomic, copy) MTLStencilDescriptor *backFaceStencil;
@property (nonatomic, copy) NSString *label;
@end

@interface MTLVertexAttributeDescriptor : NSObject <NSCopying>
@property (nonatomic) MTLVertexFormat format;
@property (nonatomic) NSUInteger offset;
@property (nonatomic) NSUInteger bufferIndex;
@end

@interface MTLVertexAttributeDescriptorArray : NSObject
- (MTLVertexAttributeDescriptor *)objectAtIndexedSubscript:(NSUInteger)index;
- (void)setObject:(MTLVertexAttributeDescriptor *)attributeDesc atIndexedSubscript:(NSUInteger)index;
@end

@interface MTLVertexBufferLayoutDescriptor : NSObject <NSCopying>
@property (nonatomic) NSUInteger stride;
@property (nonatomic) MTLVertexStepFunction stepFunction;
@property (nonatomic) NSUInteger stepRate;
@end

@interface MTLVertexBufferLayoutDescriptorArray : NSObject
- (MTLVertexBufferLayoutDescriptor *)objectAtIndexedSubscript:(NSUInteger)index;
- (void)setObject:(MTLVertexBufferLayoutDescriptor *)bufferDesc atIndexedSubscript:(NSUInteger)index;
@end

@interface MTLVertexDescriptor : NSObject <NSCopying>
+ (MTLVertexDescriptor *)vertexDescriptor;
@property (readonly) MTLVertexBufferLayoutDescriptorArray *layouts;
@property (readonly) MTLVertexAttributeDescriptorArray *attributes;
- (void)reset;
@end

@interface MTLRenderPipelineColorAttachmentDescriptor : NSObject <NSCopying>
@property (nonatomic) MTLPixelFormat pixelFormat;
@property (nonatomic, getter=isBlendingEnabled) BOOL blendingEnabled;
@property (nonatomic) MTLBlendFactor sourceRGBBlendFactor;
@property (nonatomic) MTLBlendFactor destinationRGBBlendFactor;
@property (nonatomic) MTLBlendOperation rgbBlendOperation;
@property (nonatomic) MTLBlendFactor sourceAlphaBlendFactor;
@property (nonatomic) MTLBlendFactor destinationAlphaBlendFactor;
@property (nonatomic) MTLBlendOperation alphaBlendOperation;
@property (nonatomic) MTLColorWriteMask writeMask;
@end

@interface MTLRenderPipelineColorAttachmentDescriptorArray : NSObject
- (MTLRenderPipelineColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex;
- (void)setObject:(MTLRenderPipelineColorAttachmentDescriptor *)attachment atIndexedSubscript:(NSUInteger)attachmentIndex;
@end

@interface MTLRenderPipelineDescriptor : NSObject <NSCopying>
@property (nonatomic, copy) NSString *label;
@property (nonatomic, retain) id<MTLFunction> vertexFunction;
@property (nonatomic, retain) id<MTLFunction> fragmentFunction;
@property (nonatomic, copy) MTLVertexDescriptor *vertexDescriptor;
@property (nonatomic) NSUInteger rasterSampleCount;
@property (nonatomic) NSUInteger sampleCount;
@property (nonatomic, getter=isAlphaToCoverageEnabled) BOOL alphaToCoverageEnabled;
@property (nonatomic, getter=isAlphaToOneEnabled) BOOL alphaToOneEnabled;
@property (nonatomic, getter=isRasterizationEnabled) BOOL rasterizationEnabled;
@property (readonly) MTLRenderPipelineColorAttachmentDescriptorArray *colorAttachments;
@property (nonatomic) MTLPixelFormat depthAttachmentPixelFormat;
@property (nonatomic) MTLPixelFormat stencilAttachmentPixelFormat;
@property (nonatomic) MTLPrimitiveTopologyClass inputPrimitiveTopology;
- (void)reset;
@end

@interface MTLLogicalToPhysicalColorAttachmentMap : NSObject <NSCopying>
- (void)setPhysicalIndex:(NSUInteger)physicalIndex forLogicalIndex:(NSUInteger)logicalIndex;
- (NSUInteger)getPhysicalIndexForLogicalIndex:(NSUInteger)logicalIndex;
- (void)reset;
@end

@interface MTLRenderPipelineReflection : NSObject
@property (readonly) NSArray *vertexBindings;
@property (readonly) NSArray *fragmentBindings;
@property (readonly) NSArray *vertexArguments;
@property (readonly) NSArray *fragmentArguments;
@end

@interface MTLRenderPassAttachmentDescriptor : NSObject <NSCopying>
@property (nonatomic, retain) id<MTLTexture> texture;
@property (nonatomic) NSUInteger level;
@property (nonatomic) NSUInteger slice;
@property (nonatomic) NSUInteger depthPlane;
@property (nonatomic, retain) id<MTLTexture> resolveTexture;
@property (nonatomic) NSUInteger resolveLevel;
@property (nonatomic) NSUInteger resolveSlice;
@property (nonatomic) NSUInteger resolveDepthPlane;
@property (nonatomic) MTLLoadAction loadAction;
@property (nonatomic) MTLStoreAction storeAction;
@property (nonatomic) MTLStoreActionOptions storeActionOptions;
@end

@interface MTLRenderPassColorAttachmentDescriptor : MTLRenderPassAttachmentDescriptor
@property (nonatomic) MTLClearColor clearColor;
@end

@interface MTLRenderPassColorAttachmentDescriptorArray : NSObject
- (MTLRenderPassColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex;
- (void)setObject:(MTLRenderPassColorAttachmentDescriptor *)attachment atIndexedSubscript:(NSUInteger)attachmentIndex;
@end

@interface MTLRenderPassDepthAttachmentDescriptor : MTLRenderPassAttachmentDescriptor
@property (nonatomic) double clearDepth;
@property (nonatomic) MTLMultisampleDepthResolveFilter depthResolveFilter;
@end

@interface MTLRenderPassStencilAttachmentDescriptor : MTLRenderPassAttachmentDescriptor
@property (nonatomic) uint32_t clearStencil;
@property (nonatomic) MTLMultisampleStencilResolveFilter stencilResolveFilter;
@end

@interface MTLRenderPassDescriptor : NSObject <NSCopying>
+ (MTLRenderPassDescriptor *)renderPassDescriptor;
@property (readonly) MTLRenderPassColorAttachmentDescriptorArray *colorAttachments;
@property (nonatomic, copy) MTLRenderPassDepthAttachmentDescriptor *depthAttachment;
@property (nonatomic, copy) MTLRenderPassStencilAttachmentDescriptor *stencilAttachment;
@property (nonatomic) NSUInteger renderTargetWidth;
@property (nonatomic) NSUInteger renderTargetHeight;
@property (nonatomic) NSUInteger renderTargetArrayLength;
@property (nonatomic) NSUInteger defaultRasterSampleCount;
@end

@interface MTLCommandBufferDescriptor : NSObject <NSCopying>
@property (nonatomic) BOOL retainedReferences;
@end

@interface MTLCommandQueueDescriptor : NSObject <NSCopying>
@property (nonatomic) NSUInteger maxCommandBufferCount;
@end

@interface MTLFunctionDescriptor : NSObject <NSCopying>
+ (MTLFunctionDescriptor *)functionDescriptor;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *specializedName;
@property (nonatomic, copy) MTLFunctionConstantValues *constantValues;
@end

@interface MTLComputePassDescriptor : NSObject <NSCopying>
+ (MTLComputePassDescriptor *)computePassDescriptor;
@property (nonatomic) MTLDispatchType dispatchType;
@end

@interface MTLBlitPassDescriptor : NSObject <NSCopying>
+ (MTLBlitPassDescriptor *)blitPassDescriptor;
@end

@interface MTLArchitecture : NSObject <NSCopying>
@property (readonly) NSString *name;
@end

@interface MTLSharedEventListener : NSObject
- (instancetype)init;
- (instancetype)initWithDispatchQueue:(dispatch_queue_t)dispatchQueue;
@property (readonly) dispatch_queue_t dispatchQueue;
+ (MTLSharedEventListener *)sharedListener;
@end

@interface MTLSharedEventHandle : NSObject
@property (readonly) NSString *label;
@end

@interface MTLCaptureDescriptor : NSObject <NSCopying>
@property (nonatomic, retain) id captureObject;
@property (nonatomic) NSInteger destination;
@property (nonatomic, copy) NSURL *outputURL;
@end

@interface MTLCaptureManager : NSObject
+ (MTLCaptureManager *)sharedCaptureManager;
- (BOOL)startCaptureWithDescriptor:(MTLCaptureDescriptor *)descriptor error:(NSError **)error;
- (void)stopCapture;
@property (nonatomic, readonly) BOOL isCapturing;
@end

@protocol MTLAllocation <NSObject>
@end

@protocol MTLResource <MTLAllocation>
@property (copy) NSString *label;
@property (readonly) id<MTLDevice> device;
@property (readonly) MTLStorageMode storageMode;
@property (readonly) MTLResourceOptions resourceOptions;
@property (readonly) NSUInteger allocatedSize;
@end

@protocol MTLBuffer <MTLResource>
@property (readonly) NSUInteger length;
- (void *)contents;
- (void)didModifyRange:(NSRange)range;
- (uint64_t)gpuAddress;
@end

@protocol MTLTexture <MTLResource>
@property (readonly) MTLTextureType textureType;
@property (readonly) MTLPixelFormat pixelFormat;
@property (readonly) NSUInteger width;
@property (readonly) NSUInteger height;
@property (readonly) NSUInteger depth;
@property (readonly) NSUInteger mipmapLevelCount;
@property (readonly) NSUInteger sampleCount;
@property (readonly) NSUInteger arrayLength;
@property (readonly) MTLTextureUsage usage;
@property (readonly) BOOL allowGPUOptimizedContents;
@property (readonly, getter=isFramebufferOnly) BOOL framebufferOnly;
@property (readonly) MTLTextureSwizzleChannels swizzle;
@property (readonly) MTLResourceID gpuResourceID;
@property (readonly) id<MTLTexture> parentTexture;
@property (readonly) NSUInteger parentRelativeLevel;
@property (readonly) NSUInteger parentRelativeSlice;
- (void)getBytes:(void *)pixelBytes bytesPerRow:(NSUInteger)bytesPerRow bytesPerImage:(NSUInteger)bytesPerImage fromRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level slice:(NSUInteger)slice;
- (void)getBytes:(void *)pixelBytes bytesPerRow:(NSUInteger)bytesPerRow fromRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level;
- (void)replaceRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level slice:(NSUInteger)slice withBytes:(const void *)pixelBytes bytesPerRow:(NSUInteger)bytesPerRow bytesPerImage:(NSUInteger)bytesPerImage;
- (void)replaceRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level withBytes:(const void *)pixelBytes bytesPerRow:(NSUInteger)bytesPerRow;
- (id<MTLTexture>)newTextureViewWithPixelFormat:(MTLPixelFormat)pixelFormat;
- (id<MTLTexture>)newTextureViewWithPixelFormat:(MTLPixelFormat)pixelFormat textureType:(MTLTextureType)textureType levels:(NSRange)levelRange slices:(NSRange)sliceRange;
- (id<MTLTexture>)newTextureViewWithPixelFormat:(MTLPixelFormat)pixelFormat textureType:(MTLTextureType)textureType levels:(NSRange)levelRange slices:(NSRange)sliceRange swizzle:(MTLTextureSwizzleChannels)swizzle;
@end

@protocol MTLSamplerState <NSObject>
@property (readonly) NSString *label;
@property (readonly) id<MTLDevice> device;
@property (readonly) MTLResourceID gpuResourceID;
@end

@protocol MTLDepthStencilState <NSObject>
@property (readonly) NSString *label;
@property (readonly) id<MTLDevice> device;
@end

@protocol MTLFunction <NSObject>
@property (readonly) NSString *name;
@property (readonly) id<MTLDevice> device;
@property (readonly) MTLFunctionType functionType;
@end

@protocol MTLLibrary <NSObject>
@property (readonly) id<MTLDevice> device;
@property (readonly) NSArray<NSString *> *functionNames;
- (id<MTLFunction>)newFunctionWithName:(NSString *)functionName;
- (id<MTLFunction>)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)constantValues error:(NSError **)error;
@end

@protocol MTLComputePipelineState <MTLAllocation>
@property (readonly) id<MTLDevice> device;
@property (readonly) NSUInteger maxTotalThreadsPerThreadgroup;
@property (readonly) NSUInteger threadExecutionWidth;
@property (readonly) NSUInteger staticThreadgroupMemoryLength;
@end

@protocol MTLRenderPipelineState <MTLAllocation>
@property (readonly) NSString *label;
@property (readonly) id<MTLDevice> device;
@end

@protocol MTLCommandEncoder <NSObject>
@property (readonly) id<MTLDevice> device;
@property (copy) NSString *label;
- (void)barrierAfterQueueStages:(MTLStages)afterQueueStages beforeStages:(MTLStages)beforeStages;
- (void)endEncoding;
@end

@protocol MTLComputeCommandEncoder <MTLCommandEncoder>
- (void)setComputePipelineState:(id<MTLComputePipelineState>)state;
- (void)setBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)setAccelerationStructure:(id<MTLAccelerationStructure>)accelerationStructure atBufferIndex:(NSUInteger)bufferIndex;
- (void)setTexture:(id<MTLTexture>)texture atIndex:(NSUInteger)index;
- (void)setTextures:(const id<MTLTexture> *)textures withRange:(NSRange)range;
- (void)setSamplerState:(id<MTLSamplerState>)sampler atIndex:(NSUInteger)index;
- (void)setSamplerState:(id<MTLSamplerState>)sampler lodMinClamp:(float)lodMinClamp lodMaxClamp:(float)lodMaxClamp atIndex:(NSUInteger)index;
- (void)setSamplerStates:(const id<MTLSamplerState> *)samplers withRange:(NSRange)range;
- (void)setThreadgroupMemoryLength:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)dispatchThreadgroups:(MTLSize)threadgroupsPerGrid threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup;
- (void)dispatchThreads:(MTLSize)threadsPerGrid threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup;
- (void)memoryBarrierWithScope:(MTLBarrierScope)scope;
- (void)memoryBarrierWithResources:(const id<MTLResource> *)resources count:(NSUInteger)count;
@end

@protocol MTLBlitCommandEncoder <MTLCommandEncoder>
- (void)copyFromBuffer:(id<MTLBuffer>)sourceBuffer sourceOffset:(NSUInteger)sourceOffset
              toBuffer:(id<MTLBuffer>)destinationBuffer destinationOffset:(NSUInteger)destinationOffset
                  size:(NSUInteger)size;
- (void)fillBuffer:(id<MTLBuffer>)buffer range:(NSRange)range value:(uint8_t)value;
- (void)copyFromBuffer:(id<MTLBuffer>)sourceBuffer sourceOffset:(NSUInteger)sourceOffset sourceBytesPerRow:(NSUInteger)sourceBytesPerRow sourceBytesPerImage:(NSUInteger)sourceBytesPerImage sourceSize:(MTLSize)sourceSize toTexture:(id<MTLTexture>)destinationTexture destinationSlice:(NSUInteger)destinationSlice destinationLevel:(NSUInteger)destinationLevel destinationOrigin:(MTLOrigin)destinationOrigin;
- (void)copyFromBuffer:(id<MTLBuffer>)sourceBuffer sourceOffset:(NSUInteger)sourceOffset sourceBytesPerRow:(NSUInteger)sourceBytesPerRow sourceBytesPerImage:(NSUInteger)sourceBytesPerImage sourceSize:(MTLSize)sourceSize toTexture:(id<MTLTexture>)destinationTexture destinationSlice:(NSUInteger)destinationSlice destinationLevel:(NSUInteger)destinationLevel destinationOrigin:(MTLOrigin)destinationOrigin options:(MTLBlitOption)options;
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel sourceOrigin:(MTLOrigin)sourceOrigin sourceSize:(MTLSize)sourceSize toBuffer:(id<MTLBuffer>)destinationBuffer destinationOffset:(NSUInteger)destinationOffset destinationBytesPerRow:(NSUInteger)destinationBytesPerRow destinationBytesPerImage:(NSUInteger)destinationBytesPerImage;
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel sourceOrigin:(MTLOrigin)sourceOrigin sourceSize:(MTLSize)sourceSize toBuffer:(id<MTLBuffer>)destinationBuffer destinationOffset:(NSUInteger)destinationOffset destinationBytesPerRow:(NSUInteger)destinationBytesPerRow destinationBytesPerImage:(NSUInteger)destinationBytesPerImage options:(MTLBlitOption)options;
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel sourceOrigin:(MTLOrigin)sourceOrigin sourceSize:(MTLSize)sourceSize toTexture:(id<MTLTexture>)destinationTexture destinationSlice:(NSUInteger)destinationSlice destinationLevel:(NSUInteger)destinationLevel destinationOrigin:(MTLOrigin)destinationOrigin;
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel toTexture:(id<MTLTexture>)destinationTexture destinationSlice:(NSUInteger)destinationSlice destinationLevel:(NSUInteger)destinationLevel sliceCount:(NSUInteger)sliceCount levelCount:(NSUInteger)levelCount;
- (void)copyFromTexture:(id<MTLTexture>)sourceTexture toTexture:(id<MTLTexture>)destinationTexture;
- (void)generateMipmapsForTexture:(id<MTLTexture>)texture;
- (void)synchronizeResource:(id<MTLResource>)resource;
- (void)synchronizeTexture:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level;
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)texture;
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level;
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)texture;
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level;
@end

@protocol MTLRenderCommandEncoder <MTLCommandEncoder>
- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)pipelineState;
- (void)setViewport:(MTLViewport)viewport;
- (void)setViewports:(const MTLViewport *)viewports count:(NSUInteger)count;
- (void)setScissorRect:(MTLScissorRect)rect;
- (void)setScissorRects:(const MTLScissorRect *)scissorRects count:(NSUInteger)count;
- (void)setCullMode:(MTLCullMode)cullMode;
- (void)setFrontFacingWinding:(MTLWinding)frontFacingWinding;
- (void)setTriangleFillMode:(MTLTriangleFillMode)fillMode;
- (void)setDepthStencilState:(id<MTLDepthStencilState>)depthStencilState;
- (void)setDepthBias:(float)depthBias slopeScale:(float)slopeScale clamp:(float)clamp;
- (void)setDepthClipMode:(MTLDepthClipMode)depthClipMode;
- (void)setStencilReferenceValue:(uint32_t)referenceValue;
- (void)setStencilFrontReferenceValue:(uint32_t)frontReferenceValue backReferenceValue:(uint32_t)backReferenceValue;
- (void)setBlendColorRed:(float)red green:(float)green blue:(float)blue alpha:(float)alpha;
- (void)setVertexBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setVertexBuffers:(const id<MTLBuffer> *)buffers offsets:(const NSUInteger *)offsets withRange:(NSRange)range;
- (void)setVertexBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setVertexBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)setVertexTexture:(id<MTLTexture>)texture atIndex:(NSUInteger)index;
- (void)setVertexTextures:(const id<MTLTexture> *)textures withRange:(NSRange)range;
- (void)setVertexSamplerState:(id<MTLSamplerState>)sampler atIndex:(NSUInteger)index;
- (void)setVertexSamplerState:(id<MTLSamplerState>)sampler lodMinClamp:(float)lodMinClamp lodMaxClamp:(float)lodMaxClamp atIndex:(NSUInteger)index;
- (void)setVertexSamplerStates:(const id<MTLSamplerState> *)samplers withRange:(NSRange)range;
- (void)setFragmentBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setFragmentBuffers:(const id<MTLBuffer> *)buffers offsets:(const NSUInteger *)offsets withRange:(NSRange)range;
- (void)setFragmentBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setFragmentBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)setFragmentTexture:(id<MTLTexture>)texture atIndex:(NSUInteger)index;
- (void)setFragmentTextures:(const id<MTLTexture> *)textures withRange:(NSRange)range;
- (void)setFragmentSamplerState:(id<MTLSamplerState>)sampler atIndex:(NSUInteger)index;
- (void)setFragmentSamplerState:(id<MTLSamplerState>)sampler lodMinClamp:(float)lodMinClamp lodMaxClamp:(float)lodMaxClamp atIndex:(NSUInteger)index;
- (void)setFragmentSamplerStates:(const id<MTLSamplerState> *)samplers withRange:(NSRange)range;
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount;
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount instanceCount:(NSUInteger)instanceCount;
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount instanceCount:(NSUInteger)instanceCount baseInstance:(NSUInteger)baseInstance;
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType indirectBuffer:(id<MTLBuffer>)indirectBuffer indirectBufferOffset:(NSUInteger)indirectBufferOffset;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)indexCount indexType:(MTLIndexType)indexType indexBuffer:(id<MTLBuffer>)indexBuffer indexBufferOffset:(NSUInteger)indexBufferOffset;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)indexCount indexType:(MTLIndexType)indexType indexBuffer:(id<MTLBuffer>)indexBuffer indexBufferOffset:(NSUInteger)indexBufferOffset instanceCount:(NSUInteger)instanceCount;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)indexCount indexType:(MTLIndexType)indexType indexBuffer:(id<MTLBuffer>)indexBuffer indexBufferOffset:(NSUInteger)indexBufferOffset instanceCount:(NSUInteger)instanceCount baseVertex:(NSInteger)baseVertex baseInstance:(NSUInteger)baseInstance;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexType:(MTLIndexType)indexType indexBuffer:(id<MTLBuffer>)indexBuffer indexBufferOffset:(NSUInteger)indexBufferOffset indirectBuffer:(id<MTLBuffer>)indirectBuffer indirectBufferOffset:(NSUInteger)indirectBufferOffset;
- (void)textureBarrier;
- (void)memoryBarrierWithScope:(MTLBarrierScope)scope afterStages:(MTLRenderStages)after beforeStages:(MTLRenderStages)before;
- (void)memoryBarrierWithResources:(const id<MTLResource> *)resources count:(NSUInteger)count afterStages:(MTLRenderStages)after beforeStages:(MTLRenderStages)before;
- (void)setColorAttachmentMap:(MTLLogicalToPhysicalColorAttachmentMap *)mapping;
@end

@protocol MTLEvent <NSObject>
@property (readonly) id<MTLDevice> device;
@property (copy) NSString *label;
@end

@protocol MTLSharedEvent <MTLEvent>
@property (readwrite) uint64_t signaledValue;
- (MTLSharedEventHandle *)newSharedEventHandle;
@end

@protocol MTLFence <NSObject>
@property (readonly) id<MTLDevice> device;
@property (copy) NSString *label;
@end

@protocol MTLCommandBuffer <NSObject>
@property (readonly) id<MTLDevice> device;
@property (readonly) id<MTLCommandQueue> commandQueue;
@property (readonly) MTLCommandBufferStatus status;
@property (readonly) NSError *error;
@property (readonly) double GPUStartTime;
@property (readonly) double GPUEndTime;
- (void)enqueue;
- (void)commit;
- (void)waitUntilScheduled;
- (void)waitUntilCompleted;
- (void)addScheduledHandler:(MTLCommandBufferHandler)block;
- (void)addCompletedHandler:(MTLCommandBufferHandler)block;
- (void)presentDrawable:(id<MTLDrawable>)drawable;
- (void)presentDrawable:(id<MTLDrawable>)drawable atTime:(CFTimeInterval)presentationTime;
- (void)presentDrawable:(id<MTLDrawable>)drawable afterMinimumDuration:(CFTimeInterval)duration;
- (id<MTLComputeCommandEncoder>)computeCommandEncoder;
- (id<MTLBlitCommandEncoder>)blitCommandEncoder;
- (id<MTLRenderCommandEncoder>)renderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)renderPassDescriptor;
- (id<MTLAccelerationStructureCommandEncoder>)accelerationStructureCommandEncoder;
- (void)encodeSignalEvent:(id<MTLEvent>)event value:(uint64_t)value;
- (void)encodeWaitForEvent:(id<MTLEvent>)event value:(uint64_t)value;
@end

@protocol MTLCommandQueue <NSObject>
@property (readonly) id<MTLDevice> device;
@property (copy) NSString *label;
- (id<MTLCommandBuffer>)commandBuffer;
- (id<MTLCommandBuffer>)commandBufferWithUnretainedReferences;
@end

@protocol MTLResidencySet;
@class MTLResidencySetDescriptor;
@class MTLAccelerationStructureDescriptor;
@protocol MTL4CommandAllocator;
@class MTL4CommandAllocatorDescriptor;
@protocol MTL4CommandQueue;
@class MTL4CommandQueueDescriptor;
@protocol MTL4CommandBuffer;
@protocol MTL4ArgumentTable;
@class MTL4ArgumentTableDescriptor;
@protocol MTL4Compiler;
@class MTL4CompilerDescriptor;

@protocol MTLDevice <NSObject>
@property (readonly) NSString *name;
@property (readonly) uint64_t registryID;
@property (readonly) MTLSize maxThreadsPerThreadgroup;
@property (readonly) BOOL hasUnifiedMemory;
@property (readonly, getter=isHeadless) BOOL headless;
@property (readonly, getter=isLowPower) BOOL lowPower;
@property (readonly, getter=isRemovable) BOOL removable;
@property (readonly) uint64_t recommendedMaxWorkingSetSize;
@property (readonly) NSUInteger maxBufferLength;
@property (readonly) NSUInteger maxThreadgroupMemoryLength;
@property (readonly) NSUInteger currentAllocatedSize;
@property (readonly) MTLArchitecture *architecture;
@property (readonly, getter=isDepth24Stencil8PixelFormatSupported) BOOL depth24Stencil8PixelFormatSupported;
@property (readonly) BOOL supports32BitFloatFiltering;
@property (readonly) BOOL supports32BitMSAA;
@property (readonly) BOOL supportsBCTextureCompression;
@property (readonly) BOOL supportsQueryTextureLOD;
@property (readonly) BOOL supportsRaytracing;
@property (readonly) BOOL supportsRaytracingFromRender;
- (BOOL)supportsFamily:(MTLGPUFamily)gpuFamily;
- (BOOL)supportsTextureSampleCount:(NSUInteger)sampleCount;
- (MTLSizeAndAlign)heapBufferSizeAndAlignWithLength:(NSUInteger)length options:(MTLResourceOptions)options;
- (MTLSizeAndAlign)heapTextureSizeAndAlignWithDescriptor:(MTLTextureDescriptor *)desc;
- (uint64_t)queryTimestampFrequency;
- (void)sampleTimestamps:(MTLTimestamp *)cpuTimestamp gpuTimestamp:(MTLTimestamp *)gpuTimestamp;
- (id<MTLCommandQueue>)newCommandQueue;
- (id<MTLCommandQueue>)newCommandQueueWithMaxCommandBufferCount:(NSUInteger)maxCommandBufferCount;
- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)length options:(MTLResourceOptions)options;
- (id<MTLBuffer>)newBufferWithBytes:(const void *)pointer length:(NSUInteger)length options:(MTLResourceOptions)options;
- (id<MTLBuffer>)newBufferWithBytesNoCopy:(void *)pointer length:(NSUInteger)length options:(MTLResourceOptions)options deallocator:(void (^)(void *pointer, NSUInteger length))deallocator;
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor;
- (id<MTLSamplerState>)newSamplerStateWithDescriptor:(MTLSamplerDescriptor *)descriptor;
- (id<MTLDepthStencilState>)newDepthStencilStateWithDescriptor:(MTLDepthStencilDescriptor *)descriptor;
- (id<MTLLibrary>)newLibraryWithSource:(NSString *)source options:(MTLCompileOptions *)options error:(NSError **)error;
- (id<MTLLibrary>)newLibraryWithData:(dispatch_data_t)data error:(NSError **)error;
- (id<MTLLibrary>)newLibraryWithFile:(NSString *)filepath error:(NSError **)error;
- (id<MTLLibrary>)newLibraryWithURL:(NSURL *)url error:(NSError **)error;
- (id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)computeFunction error:(NSError **)error;
- (id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)descriptor options:(NSUInteger)options reflection:(id *)reflection error:(NSError **)error;
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor error:(NSError **)error;
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor options:(MTLPipelineOption)options reflection:(MTLRenderPipelineReflection **)reflection error:(NSError **)error;
- (void)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor completionHandler:(MTLNewRenderPipelineStateCompletionHandler)completionHandler;
- (id<MTLEvent>)newEvent;
- (id<MTLSharedEvent>)newSharedEvent;
- (id<MTLFence>)newFence;
- (id<MTLResidencySet>)newResidencySetWithDescriptor:(MTLResidencySetDescriptor *)desc error:(NSError **)error;
- (id<MTL4CommandAllocator>)newCommandAllocator;
- (id<MTL4CommandAllocator>)newCommandAllocatorWithDescriptor:(MTL4CommandAllocatorDescriptor *)descriptor error:(NSError **)error;
- (id<MTL4CommandQueue>)newMTL4CommandQueue;
- (id<MTL4CommandQueue>)newMTL4CommandQueueWithDescriptor:(MTL4CommandQueueDescriptor *)descriptor error:(NSError **)error;
- (id<MTL4CommandBuffer>)newCommandBuffer;
- (id<MTL4ArgumentTable>)newArgumentTableWithDescriptor:(MTL4ArgumentTableDescriptor *)descriptor error:(NSError **)error;
- (id<MTL4Compiler>)newCompilerWithDescriptor:(MTL4CompilerDescriptor *)descriptor error:(NSError **)error;
- (MTLAccelerationStructureSizes)accelerationStructureSizesWithDescriptor:(MTLAccelerationStructureDescriptor *)descriptor;
- (id<MTLAccelerationStructure>)newAccelerationStructureWithSize:(NSUInteger)size;
- (id<MTLAccelerationStructure>)newAccelerationStructureWithDescriptor:(MTLAccelerationStructureDescriptor *)descriptor;
@end

#import <Metal/MTLAccelerationStructure.h>
#import <Metal/MTLAccelerationStructureCommandEncoder.h>
#import <Metal/MTLResidencySet.h>
#import <Metal/MTL4.h>

#endif /* __OBJC__ */

#ifdef __cplusplus
}
#endif

#endif /* _KIDO_METAL_H_ */
