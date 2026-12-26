/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#import <Foundation/Foundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOMapTypes.h>
#include <dispatch/dispatch.h>
#include <Block.h>
#include <pthread.h>
#include <stdint.h>
#include "kmtl_proto.h"

#define KMTL_EXPORT __attribute__((visibility("default")))

#if __has_feature(objc_arc)
#define KMTL_UNSAFE __unsafe_unretained
#else
#define KMTL_UNSAFE
#endif

/* --- Internal KidoMetal layout & default constants --- */

enum {
    KMTL_DEF_MAX_CBS    = 64u,
    KMTL_MAX_CONST_SIZE = 64u,
    KMTL_INLINE_STREAM  = 512u,
    KMTL_INLINE_RETAIN  = 4u,
    KMTL_CUBE_FACES     = 6u,
    KMTL_WIRE_ALIGN     = 8u,
    KMTL_BIND_NONE      = 0u,
    KMTL_BIND_BUF       = 1u,
    KMTL_BIND_BYTES     = 2u,
    KMTL_IOSURF_MAGIC   = 0x4B494F53u,
    KMTL_IOSURF_VER     = 1u,
};

/* Non-circular ABI prefix matching IOSurface.framework's kido_iosurface_abi_t. */
typedef struct kmtl_iosurf_abi {
    uintptr_t _cf_isa;
    uint64_t _cf_info;
    uint32_t magic;
    uint32_t version;
    uint32_t width;
    uint32_t height;
    uint32_t pixel_format;
    uint32_t bytes_per_row;
    uint32_t bytes_per_elem;
    uint32_t has_token;
    uint8_t token[KMTL_IOSURFACE_TOKEN_LEN];
} kmtl_iosurf_abi_t;

static inline size_t
KidoAlign8(size_t n)
{
    return (n + (KMTL_WIRE_ALIGN - 1u)) & ~(size_t)(KMTL_WIRE_ALIGN - 1u);
}

static inline uint32_t
KidoLo32(uint64_t v)
{
    return (uint32_t)(v & UINT32_MAX);
}

static inline uint32_t
KidoHi32(uint64_t v)
{
    return (uint32_t)(v >> 32);
}

/* --- Apple Metal ABI structs & enums (verified against macOS 26.5 SDK) --- */

typedef uint64_t MTLGPUAddress;
typedef uint64_t MTLTimestamp;

typedef struct {
    NSUInteger x, y, z;
} MTLOrigin;

typedef struct {
    NSUInteger width, height, depth;
} MTLSize;

typedef struct {
    MTLOrigin origin;
    MTLSize size;
} MTLRegion;

static inline MTLOrigin MTLOriginMake(NSUInteger x, NSUInteger y, NSUInteger z) {
    MTLOrigin o = { x, y, z };
    return o;
}

static inline MTLSize MTLSizeMake(NSUInteger width, NSUInteger height, NSUInteger depth) {
    MTLSize s = { width, height, depth };
    return s;
}

static inline MTLRegion MTLRegionMake1D(NSUInteger x, NSUInteger width) {
    MTLRegion r = { { x, 0, 0 }, { width, 1, 1 } };
    return r;
}

static inline MTLRegion MTLRegionMake2D(NSUInteger x, NSUInteger y, NSUInteger width, NSUInteger height) {
    MTLRegion r = { { x, y, 0 }, { width, height, 1 } };
    return r;
}

static inline MTLRegion MTLRegionMake3D(NSUInteger x, NSUInteger y, NSUInteger z,
                                        NSUInteger width, NSUInteger height, NSUInteger depth) {
    MTLRegion r = { { x, y, z }, { width, height, depth } };
    return r;
}

typedef struct {
    NSUInteger size;
    NSUInteger align;
} MTLSizeAndAlign;

typedef struct MTLResourceID {
    uint64_t _impl;
} MTLResourceID;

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

#define MTLResourceCPUCacheModeShift       0
#define MTLResourceCPUCacheModeMask        (0xfUL << MTLResourceCPUCacheModeShift)
#define MTLResourceStorageModeShift        4
#define MTLResourceStorageModeMask         (0xfUL << MTLResourceStorageModeShift)
#define MTLResourceHazardTrackingModeShift 8
#define MTLResourceHazardTrackingModeMask  (0x3UL << MTLResourceHazardTrackingModeShift)

typedef NS_OPTIONS(NSUInteger, MTLResourceOptions) {
    MTLResourceCPUCacheModeDefaultCache      = MTLCPUCacheModeDefaultCache << MTLResourceCPUCacheModeShift,
    MTLResourceCPUCacheModeWriteCombined     = MTLCPUCacheModeWriteCombined << MTLResourceCPUCacheModeShift,
    MTLResourceStorageModeShared             = MTLStorageModeShared << MTLResourceStorageModeShift,
    MTLResourceStorageModeManaged            = MTLStorageModeManaged << MTLResourceStorageModeShift,
    MTLResourceStorageModePrivate            = MTLStorageModePrivate << MTLResourceStorageModeShift,
    MTLResourceStorageModeMemoryless         = MTLStorageModeMemoryless << MTLResourceStorageModeShift,
    MTLResourceHazardTrackingModeDefault     = MTLHazardTrackingModeDefault << MTLResourceHazardTrackingModeShift,
    MTLResourceHazardTrackingModeUntracked   = MTLHazardTrackingModeUntracked << MTLResourceHazardTrackingModeShift,
    MTLResourceHazardTrackingModeTracked     = MTLHazardTrackingModeTracked << MTLResourceHazardTrackingModeShift,
};

typedef NS_ENUM(NSUInteger, MTLFeatureSet) {
    MTLFeatureSet_iOS_GPUFamily1_v1       = 0,
    MTLFeatureSet_iOS_GPUFamily5_v1       = 16,
    MTLFeatureSet_macOS_GPUFamily1_v1     = 10000,
    MTLFeatureSet_macOS_GPUFamily1_v2     = 10001,
    MTLFeatureSet_macOS_ReadWriteTextureTier2 = 10002,
    MTLFeatureSet_macOS_GPUFamily1_v3     = 10003,
    MTLFeatureSet_macOS_GPUFamily1_v4     = 10004,
    MTLFeatureSet_macOS_GPUFamily2_v1     = 10005,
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

    MTLGPUFamilyMac1 = 2001,
    MTLGPUFamilyMac2 = 2002,

    MTLGPUFamilyCommon1 = 3001,
    MTLGPUFamilyCommon2 = 3002,
    MTLGPUFamilyCommon3 = 3003,

    MTLGPUFamilyMacCatalyst1 = 4001,
    MTLGPUFamilyMacCatalyst2 = 4002,

    MTLGPUFamilyMetal3 = 5001,
    MTLGPUFamilyMetal4 = 5002,
};

typedef NS_ENUM(NSUInteger, MTLDeviceLocation) {
    MTLDeviceLocationBuiltIn     = 0,
    MTLDeviceLocationSlot        = 1,
    MTLDeviceLocationExternal    = 2,
    MTLDeviceLocationUnspecified = NSUIntegerMax,
};

typedef NS_OPTIONS(NSUInteger, MTLPipelineOption) {
    MTLPipelineOptionNone                    = 0,
    MTLPipelineOptionBindingInfo             = 1 << 0,
    MTLPipelineOptionBufferTypeInfo          = 1 << 1,
    MTLPipelineOptionFailOnBinaryArchiveMiss = 1 << 2,
};

typedef NS_ENUM(NSUInteger, MTLReadWriteTextureTier) {
    MTLReadWriteTextureTierNone = 0,
    MTLReadWriteTextureTier1    = 1,
    MTLReadWriteTextureTier2    = 2,
};

typedef NS_ENUM(NSUInteger, MTLArgumentBuffersTier) {
    MTLArgumentBuffersTier1 = 0,
    MTLArgumentBuffersTier2 = 1,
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

typedef NS_OPTIONS(NSUInteger, MTLFunctionOptions) {
    MTLFunctionOptionNone = 0,
    MTLFunctionOptionCompileToBinary = 1 << 0,
};

typedef NS_ENUM(NSUInteger, MTLLanguageVersion) {
    MTLLanguageVersion1_0 = (1 << 16),
    MTLLanguageVersion1_1 = (1 << 16) + 1,
    MTLLanguageVersion1_2 = (1 << 16) + 2,
    MTLLanguageVersion2_0 = (2 << 16),
    MTLLanguageVersion2_1 = (2 << 16) + 1,
    MTLLanguageVersion2_2 = (2 << 16) + 2,
    MTLLanguageVersion2_3 = (2 << 16) + 3,
    MTLLanguageVersion2_4 = (2 << 16) + 4,
    MTLLanguageVersion3_0 = (3 << 16) + 0,
    MTLLanguageVersion3_1 = (3 << 16) + 1,
    MTLLanguageVersion3_2 = (3 << 16) + 2,
    MTLLanguageVersion4_0 = (4 << 16) + 0,
    MTLLanguageVersion4_1 = (4 << 16) + 1,
};

typedef NS_ENUM(NSInteger, MTLLibraryType) {
    MTLLibraryTypeExecutable = 0,
    MTLLibraryTypeDynamic    = 1,
};

typedef NS_ENUM(NSInteger, MTLLibraryOptimizationLevel) {
    MTLLibraryOptimizationLevelDefault = 0,
    MTLLibraryOptimizationLevelSize    = 1,
};

typedef NS_ENUM(NSInteger, MTLCompileSymbolVisibility) {
    MTLCompileSymbolVisibilityDefault = 0,
    MTLCompileSymbolVisibilityHidden  = 1,
};

typedef NS_ENUM(NSInteger, MTLMathMode) {
    MTLMathModeSafe    = 0,
    MTLMathModeRelaxed = 1,
    MTLMathModeFast    = 2,
};

typedef NS_ENUM(NSInteger, MTLMathFloatingPointFunctions) {
    MTLMathFloatingPointFunctionsFast    = 0,
    MTLMathFloatingPointFunctionsPrecise = 1,
};

typedef NS_ENUM(NSUInteger, MTLLibraryError) {
    MTLLibraryErrorUnsupported      = 1,
    MTLLibraryErrorInternal         = 2,
    MTLLibraryErrorCompileFailure   = 3,
    MTLLibraryErrorCompileWarning   = 4,
    MTLLibraryErrorFunctionNotFound = 5,
    MTLLibraryErrorFileNotFound     = 6,
};

typedef NS_ENUM(NSUInteger, MTLCommandBufferStatus) {
    MTLCommandBufferStatusNotEnqueued = 0,
    MTLCommandBufferStatusEnqueued    = 1,
    MTLCommandBufferStatusCommitted   = 2,
    MTLCommandBufferStatusScheduled   = 3,
    MTLCommandBufferStatusCompleted   = 4,
    MTLCommandBufferStatusError       = 5,
};

typedef NS_ENUM(NSUInteger, MTLCommandBufferError) {
    MTLCommandBufferErrorNone            = 0,
    MTLCommandBufferErrorInternal        = 1,
    MTLCommandBufferErrorTimeout         = 2,
    MTLCommandBufferErrorPageFault       = 3,
    MTLCommandBufferErrorAccessRevoked   = 4,
    MTLCommandBufferErrorNotPermitted    = 7,
    MTLCommandBufferErrorOutOfMemory     = 8,
    MTLCommandBufferErrorInvalidResource = 9,
    MTLCommandBufferErrorMemoryless      = 10,
    MTLCommandBufferErrorDeviceRemoved   = 11,
    MTLCommandBufferErrorStackOverflow   = 12,
};

typedef NS_OPTIONS(NSUInteger, MTLCommandBufferErrorOption) {
    MTLCommandBufferErrorOptionNone                   = 0,
    MTLCommandBufferErrorOptionEncoderExecutionStatus = 1 << 0,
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
    MTLDataTypeNone     = 0,
    MTLDataTypeStruct   = 1,
    MTLDataTypeArray    = 2,
    MTLDataTypeFloat    = 3,
    MTLDataTypeFloat2   = 4,
    MTLDataTypeFloat3   = 5,
    MTLDataTypeFloat4   = 6,
    MTLDataTypeFloat2x2 = 7,
    MTLDataTypeFloat2x3 = 8,
    MTLDataTypeFloat2x4 = 9,
    MTLDataTypeFloat3x2 = 10,
    MTLDataTypeFloat3x3 = 11,
    MTLDataTypeFloat3x4 = 12,
    MTLDataTypeFloat4x2 = 13,
    MTLDataTypeFloat4x3 = 14,
    MTLDataTypeFloat4x4 = 15,
    MTLDataTypeHalf     = 16,
    MTLDataTypeHalf2    = 17,
    MTLDataTypeHalf3    = 18,
    MTLDataTypeHalf4    = 19,
    MTLDataTypeHalf2x2  = 20,
    MTLDataTypeHalf2x3  = 21,
    MTLDataTypeHalf2x4  = 22,
    MTLDataTypeHalf3x2  = 23,
    MTLDataTypeHalf3x3  = 24,
    MTLDataTypeHalf3x4  = 25,
    MTLDataTypeHalf4x2  = 26,
    MTLDataTypeHalf4x3  = 27,
    MTLDataTypeHalf4x4  = 28,
    MTLDataTypeInt      = 29,
    MTLDataTypeInt2     = 30,
    MTLDataTypeInt3     = 31,
    MTLDataTypeInt4     = 32,
    MTLDataTypeUInt     = 33,
    MTLDataTypeUInt2    = 34,
    MTLDataTypeUInt3    = 35,
    MTLDataTypeUInt4    = 36,
    MTLDataTypeShort    = 37,
    MTLDataTypeShort2   = 38,
    MTLDataTypeShort3   = 39,
    MTLDataTypeShort4   = 40,
    MTLDataTypeUShort   = 41,
    MTLDataTypeUShort2  = 42,
    MTLDataTypeUShort3  = 43,
    MTLDataTypeUShort4  = 44,
    MTLDataTypeChar     = 45,
    MTLDataTypeChar2    = 46,
    MTLDataTypeChar3    = 47,
    MTLDataTypeChar4    = 48,
    MTLDataTypeUChar    = 49,
    MTLDataTypeUChar2   = 50,
    MTLDataTypeUChar3   = 51,
    MTLDataTypeUChar4   = 52,
    MTLDataTypeBool     = 53,
    MTLDataTypeBool2    = 54,
    MTLDataTypeBool3    = 55,
    MTLDataTypeBool4    = 56,
    MTLDataTypeLong     = 81,
    MTLDataTypeLong2    = 82,
    MTLDataTypeLong3    = 83,
    MTLDataTypeLong4    = 84,
    MTLDataTypeULong    = 85,
    MTLDataTypeULong2   = 86,
    MTLDataTypeULong3   = 87,
    MTLDataTypeULong4   = 88,
    MTLDataTypeBFloat   = 121,
    MTLDataTypeBFloat2  = 122,
    MTLDataTypeBFloat3  = 123,
    MTLDataTypeBFloat4  = 124,
};

typedef void (^MTLDeviceNotificationHandler)(id device, NSString *notifyName);
typedef void (^MTLCommandBufferHandler)(id commandBuffer);
typedef void (^MTLNewLibraryCompletionHandler)(id library, NSError *error);
typedef void (^MTLNewComputePipelineStateCompletionHandler)(id pso, NSError *error);
typedef void (^MTLNewComputePipelineStateWithReflectionCompletionHandler)(id pso, id reflection, NSError *error);
typedef void (^MTLNewRenderPipelineStateCompletionHandler)(id pso, NSError *error);
typedef void (^MTLNewRenderPipelineStateReflectionCompletionHandler)(id pso, id reflection, NSError *error);
typedef void (^MTLSharedEventNotificationBlock)(id event, uint64_t value);

typedef double CFTimeInterval;
@protocol MTLDrawable;
typedef void (^MTLDrawablePresentedHandler)(id<MTLDrawable> drawable);

@protocol MTLDrawable <NSObject>
- (void)present;
- (void)presentAtTime:(CFTimeInterval)presentationTime;
- (void)presentAfterMinimumDuration:(CFTimeInterval)duration;
- (void)addPresentedHandler:(MTLDrawablePresentedHandler)block;
@property (readonly) CFTimeInterval presentedTime;
@property (readonly) NSUInteger drawableID;
@end

@protocol KidoMTLDrawableSPI <MTLDrawable>
- (uint64_t)kidoSurfaceHandle;
- (uint64_t)kidoDrawableID;
- (BOOL)kidoMarkScheduledForPresent;
- (BOOL)kidoHasPresentedHandlers;
- (void)kidoInvokePresentedHandlersWithTime:(double)presentedTime;
@end

/* --- Graphics ABI Enums & Structs (verified against macOS SDK) --- */

typedef NS_ENUM(NSUInteger, MTLPixelFormat) {
    MTLPixelFormatInvalid             = 0,
    MTLPixelFormatA8Unorm             = 1,
    MTLPixelFormatR8Unorm             = 10,
    MTLPixelFormatR8Unorm_sRGB        = 11,
    MTLPixelFormatR8Snorm             = 12,
    MTLPixelFormatR8Uint              = 13,
    MTLPixelFormatR8Sint              = 14,
    MTLPixelFormatR16Unorm            = 20,
    MTLPixelFormatR16Snorm            = 22,
    MTLPixelFormatR16Uint             = 23,
    MTLPixelFormatR16Sint             = 24,
    MTLPixelFormatR16Float            = 25,
    MTLPixelFormatRG8Unorm            = 30,
    MTLPixelFormatRG8Unorm_sRGB       = 31,
    MTLPixelFormatRG8Snorm            = 32,
    MTLPixelFormatRG8Uint             = 33,
    MTLPixelFormatRG8Sint             = 34,
    MTLPixelFormatR32Uint             = 53,
    MTLPixelFormatR32Sint             = 54,
    MTLPixelFormatR32Float            = 55,
    MTLPixelFormatRG16Unorm           = 60,
    MTLPixelFormatRG16Snorm           = 62,
    MTLPixelFormatRG16Uint            = 63,
    MTLPixelFormatRG16Sint            = 64,
    MTLPixelFormatRG16Float           = 65,
    MTLPixelFormatRGBA8Unorm          = 70,
    MTLPixelFormatRGBA8Unorm_sRGB     = 71,
    MTLPixelFormatRGBA8Snorm          = 72,
    MTLPixelFormatRGBA8Uint           = 73,
    MTLPixelFormatRGBA8Sint           = 74,
    MTLPixelFormatBGRA8Unorm          = 80,
    MTLPixelFormatBGRA8Unorm_sRGB     = 81,
    MTLPixelFormatRGB10A2Unorm        = 90,
    MTLPixelFormatRGB10A2Uint         = 91,
    MTLPixelFormatRG11B10Float        = 92,
    MTLPixelFormatRGB9E5Float         = 93,
    MTLPixelFormatBGR10A2Unorm        = 94,
    MTLPixelFormatRG32Uint            = 103,
    MTLPixelFormatRG32Sint            = 104,
    MTLPixelFormatRG32Float           = 105,
    MTLPixelFormatRGBA16Unorm         = 110,
    MTLPixelFormatRGBA16Snorm         = 112,
    MTLPixelFormatRGBA16Uint          = 113,
    MTLPixelFormatRGBA16Sint          = 114,
    MTLPixelFormatRGBA16Float         = 115,
    MTLPixelFormatRGBA32Uint          = 123,
    MTLPixelFormatRGBA32Sint          = 124,
    MTLPixelFormatRGBA32Float         = 125,
    MTLPixelFormatBC1_RGBA            = 130,
    MTLPixelFormatBC1_RGBA_sRGB       = 131,
    MTLPixelFormatBC2_RGBA            = 132,
    MTLPixelFormatBC2_RGBA_sRGB       = 133,
    MTLPixelFormatBC3_RGBA            = 134,
    MTLPixelFormatBC3_RGBA_sRGB       = 135,
    MTLPixelFormatBC4_RUnorm          = 140,
    MTLPixelFormatBC4_RSnorm          = 141,
    MTLPixelFormatBC5_RGUnorm         = 142,
    MTLPixelFormatBC5_RGSnorm         = 143,
    MTLPixelFormatBC6H_RGBFloat       = 150,
    MTLPixelFormatBC6H_RGBUfloat      = 151,
    MTLPixelFormatBC7_RGBAUnorm       = 152,
    MTLPixelFormatBC7_RGBAUnorm_sRGB  = 153,
    MTLPixelFormatEAC_RGBA8           = 178,
    MTLPixelFormatEAC_RGBA8_sRGB      = 179,
    MTLPixelFormatASTC_4x4_sRGB       = 186,
    MTLPixelFormatASTC_8x8_sRGB       = 194,
    MTLPixelFormatASTC_4x4_LDR        = 204,
    MTLPixelFormatASTC_8x8_LDR        = 212,
    MTLPixelFormatASTC_4x4_HDR        = 222,
    MTLPixelFormatASTC_8x8_HDR        = 230,
    MTLPixelFormatDepth16Unorm        = 250,
    MTLPixelFormatDepth32Float        = 252,
    MTLPixelFormatStencil8            = 253,
    MTLPixelFormatDepth24Unorm_Stencil8 = 255,
    MTLPixelFormatDepth32Float_Stencil8 = 260,
    MTLPixelFormatX32_Stencil8        = 261,
    MTLPixelFormatX24_Stencil8        = 262,
};

typedef NS_ENUM(NSUInteger, MTLTextureType) {
    MTLTextureType1D                   = 0,
    MTLTextureType1DArray              = 1,
    MTLTextureType2D                   = 2,
    MTLTextureType2DArray              = 3,
    MTLTextureType2DMultisample        = 4,
    MTLTextureTypeCube                 = 5,
    MTLTextureTypeCubeArray            = 6,
    MTLTextureType3D                   = 7,
    MTLTextureType2DMultisampleArray   = 8,
    MTLTextureTypeTextureBuffer        = 9,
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

static inline MTLTextureSwizzleChannels
MTLTextureSwizzleChannelsMake(MTLTextureSwizzle r, MTLTextureSwizzle g, MTLTextureSwizzle b, MTLTextureSwizzle a)
{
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
    MTLVertexStepFunctionConstant              = 0,
    MTLVertexStepFunctionPerVertex             = 1,
    MTLVertexStepFunctionPerInstance           = 2,
    MTLVertexStepFunctionPerPatch              = 3,
    MTLVertexStepFunctionPerPatchControlPoint  = 4,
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
    MTLStoreActionDontCare                  = 0,
    MTLStoreActionStore                     = 1,
    MTLStoreActionMultisampleResolve        = 2,
    MTLStoreActionStoreAndMultisampleResolve = 3,
    MTLStoreActionUnknown                   = 4,
    MTLStoreActionCustomSampleDepthStore    = 5,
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

typedef struct {
    double originX, originY, width, height, znear, zfar;
} MTLViewport;

typedef struct {
    NSUInteger x, y, width, height;
} MTLScissorRect;

typedef struct {
    double red;
    double green;
    double blue;
    double alpha;
} MTLClearColor;

static inline MTLClearColor
MTLClearColorMake(double red, double green, double blue, double alpha)
{
    MTLClearColor c = { red, green, blue, alpha };
    return c;
}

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

/* --- Exported C symbols & constants --- */

KMTL_EXPORT extern NSString *const MTLLibraryErrorDomain;
KMTL_EXPORT extern NSString *const MTLCommandBufferErrorDomain;
KMTL_EXPORT extern NSString *const MTLCommandBufferEncoderInfoErrorKey;
KMTL_EXPORT extern NSString *const MTLDeviceErrorDomain;
KMTL_EXPORT extern NSString *const MTLDeviceWasAddedNotification;
KMTL_EXPORT extern NSString *const MTLDeviceRemovalRequestedNotification;
KMTL_EXPORT extern NSString *const MTLDeviceWasRemovedNotification;

KMTL_EXPORT id MTLCreateSystemDefaultDevice(void);
KMTL_EXPORT NSArray *MTLCopyAllDevices(void);
KMTL_EXPORT NSArray *MTLCopyAllDevicesWithObserver(id *observer, MTLDeviceNotificationHandler handler);
KMTL_EXPORT void MTLRemoveDeviceObserver(id observer);

/* --- Public Exported Apple Metal Descriptor & Helper Classes --- */

KMTL_EXPORT
@interface MTLCompileOptions : NSObject <NSCopying> {
    NSDictionary *_preprocessorMacros;
    BOOL _fastMathEnabled;
    MTLMathMode _mathMode;
    MTLMathFloatingPointFunctions _mathFloatingPointFunctions;
    MTLLanguageVersion _languageVersion;
    MTLLibraryType _libraryType;
    NSString *_installName;
    NSArray *_libraries;
    BOOL _preserveInvariance;
    MTLLibraryOptimizationLevel _optimizationLevel;
    MTLCompileSymbolVisibility _compileSymbolVisibility;
    BOOL _allowReferencingUndefinedSymbols;
    NSUInteger _maxTotalThreadsPerThreadgroup;
    MTLSize _requiredThreadsPerThreadgroup;
    BOOL _enableLogging;
}
@property (nonatomic, copy) NSDictionary *preprocessorMacros;
@property (nonatomic) BOOL fastMathEnabled;
@property (nonatomic) MTLMathMode mathMode;
@property (nonatomic) MTLMathFloatingPointFunctions mathFloatingPointFunctions;
@property (nonatomic) MTLLanguageVersion languageVersion;
@property (nonatomic) MTLLibraryType libraryType;
@property (nonatomic, copy) NSString *installName;
@property (nonatomic, copy) NSArray *libraries;
@property (nonatomic) BOOL preserveInvariance;
@property (nonatomic) MTLLibraryOptimizationLevel optimizationLevel;
@property (nonatomic) MTLCompileSymbolVisibility compileSymbolVisibility;
@property (nonatomic) BOOL allowReferencingUndefinedSymbols;
@property (nonatomic) NSUInteger maxTotalThreadsPerThreadgroup;
@property (nonatomic) MTLSize requiredThreadsPerThreadgroup;
@property (nonatomic) BOOL enableLogging;
@end

typedef struct {
    uint32_t index;
    uint32_t dataType;
    uint32_t valueLen;
    uint8_t value[KMTL_MAX_CONST_SIZE];
} KidoFuncConstEntry;

KMTL_EXPORT
@interface MTLFunctionConstantValues : NSObject <NSCopying> {
    KidoFuncConstEntry *_entries;
    uint32_t _count;
    uint32_t _cap;
}
- (void)setConstantValue:(const void *)value type:(MTLDataType)type atIndex:(NSUInteger)index;
- (void)setConstantValues:(const void *)values type:(MTLDataType)type withRange:(NSRange)range;
- (void)setConstantValue:(const void *)value type:(MTLDataType)type withName:(NSString *)name;
- (void)reset;
- (uint32_t)kidoConstantCount;
- (const KidoFuncConstEntry *)kidoConstantEntries;
@end

typedef NS_ENUM(NSInteger, MTLHeapType) {
    MTLHeapTypeAutomatic = 0,
    MTLHeapTypePlacement = 1,
    MTLHeapTypeSparse    = 2,
};

KMTL_EXPORT
@interface MTLLinkedFunctions : NSObject <NSCopying> {
    NSArray *_functions;
    NSArray *_binaryFunctions;
    NSDictionary *_groups;
    NSArray *_privateFunctions;
}
+ (MTLLinkedFunctions *)linkedFunctions;
@property (nonatomic, copy) NSArray *functions;
@property (nonatomic, copy) NSArray *binaryFunctions;
@property (nonatomic, copy) NSDictionary *groups;
@property (nonatomic, copy) NSArray *privateFunctions;
@end

KMTL_EXPORT
@interface MTLComputePipelineDescriptor : NSObject <NSCopying> {
    NSString *_label;
    id _computeFunction;
    BOOL _threadGroupSizeIsMultipleOfThreadExecutionWidth;
    NSUInteger _maxTotalThreadsPerThreadgroup;
    BOOL _supportIndirectCommandBuffers;
    NSUInteger _maxCallStackDepth;
    MTLSize _requiredThreadsPerThreadgroup;
    MTLLinkedFunctions *_linkedFunctions;
    NSArray *_binaryArchives;
    NSArray *_insertLibraries;
    NSArray *_preloadedLibraries;
    BOOL _supportAddingBinaryFunctions;
}
@property (nonatomic, copy) NSString *label;
@property (nonatomic, retain) id computeFunction;
@property (nonatomic) BOOL threadGroupSizeIsMultipleOfThreadExecutionWidth;
@property (nonatomic) NSUInteger maxTotalThreadsPerThreadgroup;
@property (nonatomic) BOOL supportIndirectCommandBuffers;
@property (nonatomic) NSUInteger maxCallStackDepth;
@property (nonatomic) MTLSize requiredThreadsPerThreadgroup;
@property (nonatomic, copy) MTLLinkedFunctions *linkedFunctions;
@property (nonatomic, copy) NSArray *binaryArchives;
@property (nonatomic, copy) NSArray *insertLibraries;
@property (nonatomic, copy) NSArray *preloadedLibraries;
@property (nonatomic) BOOL supportAddingBinaryFunctions;
- (void)reset;
@end

KMTL_EXPORT
@interface MTLCommandBufferDescriptor : NSObject <NSCopying> {
    BOOL _retainedReferences;
    MTLCommandBufferErrorOption _errorOptions;
    id _logState;
}
@property (nonatomic) BOOL retainedReferences;
@property (nonatomic) MTLCommandBufferErrorOption errorOptions;
@property (nonatomic, retain) id logState;
@end

KMTL_EXPORT
@interface MTLCommandQueueDescriptor : NSObject <NSCopying> {
    NSUInteger _maxCommandBufferCount;
    id _logState;
}
@property (nonatomic) NSUInteger maxCommandBufferCount;
@property (nonatomic, retain) id logState;
@end

KMTL_EXPORT
@interface MTLFunctionDescriptor : NSObject <NSCopying> {
    NSString *_name;
    NSString *_specializedName;
    MTLFunctionConstantValues *_constantValues;
    MTLFunctionOptions _options;
    NSArray *_binaryArchives;
}
+ (MTLFunctionDescriptor *)functionDescriptor;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *specializedName;
@property (nonatomic, copy) MTLFunctionConstantValues *constantValues;
@property (nonatomic) MTLFunctionOptions options;
@property (nonatomic, copy) NSArray *binaryArchives;
@end

KMTL_EXPORT
@interface MTLIntersectionFunctionDescriptor : MTLFunctionDescriptor
@end

KMTL_EXPORT
@interface MTLComputePassDescriptor : NSObject <NSCopying> {
    MTLDispatchType _dispatchType;
}
+ (MTLComputePassDescriptor *)computePassDescriptor;
@property (nonatomic) MTLDispatchType dispatchType;
@end

KMTL_EXPORT
@interface MTLBlitPassDescriptor : NSObject <NSCopying>
+ (MTLBlitPassDescriptor *)blitPassDescriptor;
@end

KMTL_EXPORT
@interface MTLArchitecture : NSObject <NSCopying> {
    NSString *_name;
}
- (instancetype)initWithName:(NSString *)name;
@property (readonly) NSString *name;
@end

KMTL_EXPORT
@interface MTLSharedEventListener : NSObject {
    dispatch_queue_t _dispatchQueue;
}
- (instancetype)init;
- (instancetype)initWithDispatchQueue:(dispatch_queue_t)dispatchQueue;
@property (readonly) dispatch_queue_t dispatchQueue;
+ (MTLSharedEventListener *)sharedListener;
@end

KMTL_EXPORT
@interface MTLSharedEventHandle : NSObject {
    NSString *_label;
}
@property (readonly) NSString *label;
@end

KMTL_EXPORT
@interface MTLComputePipelineReflection : NSObject {
    NSArray *_bindings;
}
@property (readonly) NSArray *bindings;
@property (readonly) NSArray *arguments;
@end

KMTL_EXPORT
@interface MTLArgumentDescriptor : NSObject <NSCopying> {
    MTLDataType _dataType;
    NSUInteger _index;
    NSUInteger _arrayLength;
    NSUInteger _access;
    NSUInteger _textureType;
    NSUInteger _constantBlockAlignment;
}
+ (MTLArgumentDescriptor *)argumentDescriptor;
@property (nonatomic) MTLDataType dataType;
@property (nonatomic) NSUInteger index;
@property (nonatomic) NSUInteger arrayLength;
@property (nonatomic) NSUInteger access;
@property (nonatomic) NSUInteger textureType;
@property (nonatomic) NSUInteger constantBlockAlignment;
@end

KMTL_EXPORT
@interface MTLHeapDescriptor : NSObject <NSCopying> {
    NSUInteger _size;
    MTLStorageMode _storageMode;
    MTLCPUCacheMode _cpuCacheMode;
    MTLHazardTrackingMode _hazardTrackingMode;
    MTLResourceOptions _resourceOptions;
    MTLHeapType _type;
    NSInteger _sparsePageSize;
    NSInteger _maxCompatiblePlacementSparsePageSize;
}
@property (nonatomic) NSUInteger size;
@property (nonatomic) MTLStorageMode storageMode;
@property (nonatomic) MTLCPUCacheMode cpuCacheMode;
@property (nonatomic) MTLHazardTrackingMode hazardTrackingMode;
@property (nonatomic) MTLResourceOptions resourceOptions;
@property (nonatomic) MTLHeapType type;
@property (nonatomic) NSInteger sparsePageSize;
@property (nonatomic) NSInteger maxCompatiblePlacementSparsePageSize;
@end

/* --- Apple Metal Protocol Declarations (for conformsToProtocol:) --- */

@protocol MTLAllocation <NSObject>
@property (readonly) NSUInteger allocatedSize;
@end

@protocol MTLHeap <MTLAllocation>
@end

@protocol MTLResource <MTLAllocation>
@end

@protocol MTLBuffer <MTLResource>
@property (readonly) NSUInteger length;
- (void *)contents;
- (MTLGPUAddress)gpuAddress;
@end

@protocol MTLTexture <MTLResource>
- (MTLResourceID)gpuResourceID;
@end

@protocol MTLSamplerState <NSObject>
- (MTLResourceID)gpuResourceID;
@end

@protocol MTLDepthStencilState <NSObject>
@end

@protocol MTLLibrary <NSObject>
- (id)newFunctionWithName:(NSString *)functionName;
- (id)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)constantValues error:(NSError **)error;
@end

@protocol MTLFunction <NSObject>
@end

@protocol MTLComputePipelineState <MTLAllocation>
@end

@protocol MTLRenderPipelineState <MTLAllocation>
@end

@protocol MTLCommandQueue <NSObject>
@end

@protocol MTLCommandBuffer <NSObject>
@end

@protocol MTLCommandEncoder <NSObject>
@end

@protocol MTLComputeCommandEncoder <MTLCommandEncoder>
@end

@protocol MTLBlitCommandEncoder <MTLCommandEncoder>
@end

@protocol MTLRenderCommandEncoder <MTLCommandEncoder>
@end

/* --- Public Exported Graphics Descriptor Classes --- */

KMTL_EXPORT
@interface MTLTextureDescriptor : NSObject <NSCopying> {
    MTLTextureType _textureType;
    MTLPixelFormat _pixelFormat;
    NSUInteger _width;
    NSUInteger _height;
    NSUInteger _depth;
    NSUInteger _mipmapLevelCount;
    NSUInteger _sampleCount;
    NSUInteger _arrayLength;
    MTLResourceOptions _resourceOptions;
    MTLCPUCacheMode _cpuCacheMode;
    MTLStorageMode _storageMode;
    MTLHazardTrackingMode _hazardTrackingMode;
    MTLTextureUsage _usage;
    BOOL _allowGPUOptimizedContents;
    MTLTextureSwizzleChannels _swizzle;
    BOOL _hasCustomSwizzle;
}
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
- (BOOL)kidoHasCustomSwizzle;
@end

KMTL_EXPORT
@interface MTLSamplerDescriptor : NSObject <NSCopying> {
    MTLSamplerMinMagFilter _minFilter;
    MTLSamplerMinMagFilter _magFilter;
    MTLSamplerMipFilter _mipFilter;
    NSUInteger _maxAnisotropy;
    MTLSamplerAddressMode _sAddressMode;
    MTLSamplerAddressMode _tAddressMode;
    MTLSamplerAddressMode _rAddressMode;
    MTLSamplerBorderColor _borderColor;
    BOOL _normalizedCoordinates;
    float _lodMinClamp;
    float _lodMaxClamp;
    BOOL _lodAverage;
    MTLCompareFunction _compareFunction;
    BOOL _supportArgumentBuffers;
    NSString *_label;
}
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

KMTL_EXPORT
@interface MTLStencilDescriptor : NSObject <NSCopying> {
    MTLCompareFunction _stencilCompareFunction;
    MTLStencilOperation _stencilFailureOperation;
    MTLStencilOperation _depthFailureOperation;
    MTLStencilOperation _depthStencilPassOperation;
    uint32_t _readMask;
    uint32_t _writeMask;
}
@property (nonatomic) MTLCompareFunction stencilCompareFunction;
@property (nonatomic) MTLStencilOperation stencilFailureOperation;
@property (nonatomic) MTLStencilOperation depthFailureOperation;
@property (nonatomic) MTLStencilOperation depthStencilPassOperation;
@property (nonatomic) uint32_t readMask;
@property (nonatomic) uint32_t writeMask;
@end

KMTL_EXPORT
@interface MTLDepthStencilDescriptor : NSObject <NSCopying> {
    MTLCompareFunction _depthCompareFunction;
    BOOL _depthWriteEnabled;
    MTLStencilDescriptor *_frontFaceStencil;
    MTLStencilDescriptor *_backFaceStencil;
    NSString *_label;
}
@property (nonatomic) MTLCompareFunction depthCompareFunction;
@property (nonatomic, getter=isDepthWriteEnabled) BOOL depthWriteEnabled;
@property (nonatomic, copy) MTLStencilDescriptor *frontFaceStencil;
@property (nonatomic, copy) MTLStencilDescriptor *backFaceStencil;
@property (nonatomic, copy) NSString *label;
@end

KMTL_EXPORT
@interface MTLVertexAttributeDescriptor : NSObject <NSCopying> {
    MTLVertexFormat _format;
    NSUInteger _offset;
    NSUInteger _bufferIndex;
}
@property (nonatomic) MTLVertexFormat format;
@property (nonatomic) NSUInteger offset;
@property (nonatomic) NSUInteger bufferIndex;
@end

KMTL_EXPORT
@interface MTLVertexAttributeDescriptorArray : NSObject {
    MTLVertexAttributeDescriptor *_items[KMTL_MAX_VERTEX_ATTRS];
}
- (MTLVertexAttributeDescriptor *)objectAtIndexedSubscript:(NSUInteger)index;
- (void)setObject:(MTLVertexAttributeDescriptor *)attributeDesc atIndexedSubscript:(NSUInteger)index;
- (MTLVertexAttributeDescriptor *)kidoPeekAtIndex:(NSUInteger)index;
@end

KMTL_EXPORT
@interface MTLVertexBufferLayoutDescriptor : NSObject <NSCopying> {
    NSUInteger _stride;
    MTLVertexStepFunction _stepFunction;
    NSUInteger _stepRate;
}
@property (nonatomic) NSUInteger stride;
@property (nonatomic) MTLVertexStepFunction stepFunction;
@property (nonatomic) NSUInteger stepRate;
@end

KMTL_EXPORT
@interface MTLVertexBufferLayoutDescriptorArray : NSObject {
    MTLVertexBufferLayoutDescriptor *_items[KMTL_MAX_VERTEX_LAYOUTS];
}
- (MTLVertexBufferLayoutDescriptor *)objectAtIndexedSubscript:(NSUInteger)index;
- (void)setObject:(MTLVertexBufferLayoutDescriptor *)bufferDesc atIndexedSubscript:(NSUInteger)index;
- (MTLVertexBufferLayoutDescriptor *)kidoPeekAtIndex:(NSUInteger)index;
@end

KMTL_EXPORT
@interface MTLVertexDescriptor : NSObject <NSCopying> {
    MTLVertexBufferLayoutDescriptorArray *_layouts;
    MTLVertexAttributeDescriptorArray *_attributes;
}
+ (MTLVertexDescriptor *)vertexDescriptor;
@property (readonly) MTLVertexBufferLayoutDescriptorArray *layouts;
@property (readonly) MTLVertexAttributeDescriptorArray *attributes;
- (void)reset;
@end

KMTL_EXPORT
@interface MTLRenderPipelineColorAttachmentDescriptor : NSObject <NSCopying> {
    MTLPixelFormat _pixelFormat;
    BOOL _blendingEnabled;
    MTLBlendFactor _sourceRGBBlendFactor;
    MTLBlendFactor _destinationRGBBlendFactor;
    MTLBlendOperation _rgbBlendOperation;
    MTLBlendFactor _sourceAlphaBlendFactor;
    MTLBlendFactor _destinationAlphaBlendFactor;
    MTLBlendOperation _alphaBlendOperation;
    MTLColorWriteMask _writeMask;
}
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

KMTL_EXPORT
@interface MTLRenderPipelineColorAttachmentDescriptorArray : NSObject {
    MTLRenderPipelineColorAttachmentDescriptor *_items[KMTL_MAX_COLOR_ATTACHMENTS];
}
- (MTLRenderPipelineColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex;
- (void)setObject:(MTLRenderPipelineColorAttachmentDescriptor *)attachment atIndexedSubscript:(NSUInteger)attachmentIndex;
- (MTLRenderPipelineColorAttachmentDescriptor *)kidoPeekAtIndex:(NSUInteger)index;
@end

KMTL_EXPORT
@interface MTLRenderPipelineDescriptor : NSObject <NSCopying> {
    NSString *_label;
    id _vertexFunction;
    id _fragmentFunction;
    MTLVertexDescriptor *_vertexDescriptor;
    NSUInteger _rasterSampleCount;
    BOOL _alphaToCoverageEnabled;
    BOOL _alphaToOneEnabled;
    BOOL _rasterizationEnabled;
    MTLRenderPipelineColorAttachmentDescriptorArray *_colorAttachments;
    MTLPixelFormat _depthAttachmentPixelFormat;
    MTLPixelFormat _stencilAttachmentPixelFormat;
    MTLPrimitiveTopologyClass _inputPrimitiveTopology;
}
@property (nonatomic, copy) NSString *label;
@property (nonatomic, retain) id vertexFunction;
@property (nonatomic, retain) id fragmentFunction;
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

KMTL_EXPORT
@interface MTLLogicalToPhysicalColorAttachmentMap : NSObject <NSCopying> {
    NSUInteger _physicalIndices[KMTL_MAX_COLOR_ATTACHMENTS];
}
- (void)setPhysicalIndex:(NSUInteger)physicalIndex forLogicalIndex:(NSUInteger)logicalIndex;
- (NSUInteger)getPhysicalIndexForLogicalIndex:(NSUInteger)logicalIndex;
- (void)reset;
@end

KMTL_EXPORT
@interface MTLRenderPipelineReflection : NSObject {
    NSArray *_vertexBindings;
    NSArray *_fragmentBindings;
}
@property (readonly) NSArray *vertexBindings;
@property (readonly) NSArray *fragmentBindings;
@property (readonly) NSArray *vertexArguments;
@property (readonly) NSArray *fragmentArguments;
@end

KMTL_EXPORT
@interface MTLRenderPassAttachmentDescriptor : NSObject <NSCopying> {
    id _texture;
    NSUInteger _level;
    NSUInteger _slice;
    NSUInteger _depthPlane;
    id _resolveTexture;
    NSUInteger _resolveLevel;
    NSUInteger _resolveSlice;
    NSUInteger _resolveDepthPlane;
    MTLLoadAction _loadAction;
    MTLStoreAction _storeAction;
    MTLStoreActionOptions _storeActionOptions;
}
@property (nonatomic, retain) id texture;
@property (nonatomic) NSUInteger level;
@property (nonatomic) NSUInteger slice;
@property (nonatomic) NSUInteger depthPlane;
@property (nonatomic, retain) id resolveTexture;
@property (nonatomic) NSUInteger resolveLevel;
@property (nonatomic) NSUInteger resolveSlice;
@property (nonatomic) NSUInteger resolveDepthPlane;
@property (nonatomic) MTLLoadAction loadAction;
@property (nonatomic) MTLStoreAction storeAction;
@property (nonatomic) MTLStoreActionOptions storeActionOptions;
@end

KMTL_EXPORT
@interface MTLRenderPassColorAttachmentDescriptor : MTLRenderPassAttachmentDescriptor {
    MTLClearColor _clearColor;
}
@property (nonatomic) MTLClearColor clearColor;
@end

KMTL_EXPORT
@interface MTLRenderPassColorAttachmentDescriptorArray : NSObject {
    MTLRenderPassColorAttachmentDescriptor *_items[KMTL_MAX_COLOR_ATTACHMENTS];
}
- (MTLRenderPassColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex;
- (void)setObject:(MTLRenderPassColorAttachmentDescriptor *)attachment atIndexedSubscript:(NSUInteger)attachmentIndex;
- (MTLRenderPassColorAttachmentDescriptor *)kidoPeekAtIndex:(NSUInteger)index;
@end

KMTL_EXPORT
@interface MTLRenderPassDepthAttachmentDescriptor : MTLRenderPassAttachmentDescriptor {
    double _clearDepth;
    MTLMultisampleDepthResolveFilter _depthResolveFilter;
}
@property (nonatomic) double clearDepth;
@property (nonatomic) MTLMultisampleDepthResolveFilter depthResolveFilter;
@end

KMTL_EXPORT
@interface MTLRenderPassStencilAttachmentDescriptor : MTLRenderPassAttachmentDescriptor {
    uint32_t _clearStencil;
    MTLMultisampleStencilResolveFilter _stencilResolveFilter;
}
@property (nonatomic) uint32_t clearStencil;
@property (nonatomic) MTLMultisampleStencilResolveFilter stencilResolveFilter;
@end

KMTL_EXPORT
@interface MTLRenderPassDescriptor : NSObject <NSCopying> {
    MTLRenderPassColorAttachmentDescriptorArray *_colorAttachments;
    MTLRenderPassDepthAttachmentDescriptor *_depthAttachment;
    MTLRenderPassStencilAttachmentDescriptor *_stencilAttachment;
    NSUInteger _renderTargetWidth;
    NSUInteger _renderTargetHeight;
    NSUInteger _renderTargetArrayLength;
    NSUInteger _defaultRasterSampleCount;
}
+ (MTLRenderPassDescriptor *)renderPassDescriptor;
@property (readonly) MTLRenderPassColorAttachmentDescriptorArray *colorAttachments;
@property (nonatomic, copy) MTLRenderPassDepthAttachmentDescriptor *depthAttachment;
@property (nonatomic, copy) MTLRenderPassStencilAttachmentDescriptor *stencilAttachment;
@property (nonatomic) NSUInteger renderTargetWidth;
@property (nonatomic) NSUInteger renderTargetHeight;
@property (nonatomic) NSUInteger renderTargetArrayLength;
@property (nonatomic) NSUInteger defaultRasterSampleCount;
- (MTLRenderPassDepthAttachmentDescriptor *)kidoPeekDepthAttachment;
- (MTLRenderPassStencilAttachmentDescriptor *)kidoPeekStencilAttachment;
@end

@protocol MTLEvent <NSObject>
@end

@protocol MTLSharedEvent <MTLEvent>
@end

@protocol MTLFence <NSObject>
@end

@protocol MTLResidencySet <NSObject>
@property (readonly) id device;
@property (readonly) NSString *label;
@property (readonly) uint64_t allocatedSize;
@property (readonly, copy) NSArray *allAllocations;
@property (readonly) NSUInteger allocationCount;
- (void)requestResidency;
- (void)endResidency;
- (void)addAllocation:(id<MTLAllocation>)allocation;
- (void)addAllocations:(const id<MTLAllocation> *)allocations count:(NSUInteger)count;
- (void)removeAllocation:(id<MTLAllocation>)allocation;
- (void)removeAllocations:(const id<MTLAllocation> *)allocations count:(NSUInteger)count;
- (void)removeAllAllocations;
- (BOOL)containsAllocation:(id<MTLAllocation>)anAllocation;
- (void)commit;
@end

@protocol MTLDevice <NSObject>
@end

/* --- Internal Concrete Classes --- */

@class KidoMTLHeap;
@class KidoMTLBuffer;
@class KidoMTLTexture;
@class KidoMTLSamplerState;
@class KidoMTLDepthStencilState;
@class KidoMTLLibrary;
@class KidoMTLFunction;
@class KidoMTLComputePipelineState;
@class KidoMTLRenderPipelineState;
@class KidoMTLCommandQueue;
@class KidoMTLCommandBuffer;
@class KidoMTLRenderCommandEncoder;

typedef struct KidoMTLBufferRangeEntry {
    uint64_t baseAddr;
    uint64_t endAddr;
    uint64_t handle;
    KMTL_UNSAFE KidoMTLBuffer *buffer;
    uint8_t isAccelStruct;
} KidoMTLBufferRangeEntry;

typedef struct KidoMetalTransportOps {
    io_connect_t (*openControl)(void *ctx);
    io_connect_t (*openSlot)(void *ctx, uint32_t slotId, uint32_t expectedGen,
                             uint32_t *outSlotId, uint32_t *outGen);
    void (*closeConnect)(void *ctx, io_connect_t conn);
    kern_return_t (*rpc)(void *ctx, io_connect_t conn,
                         const struct kmtl_uc_call *call,
                         struct kmtl_resp_hdr *resp);
    BOOL (*mapBuffer)(void *ctx, io_connect_t conn, uint64_t handle,
                      mach_vm_address_t *outAddr, mach_vm_size_t *outSize);
    void (*unmapBuffer)(void *ctx, io_connect_t conn, uint64_t handle);
    kern_return_t (*waitTopology)(void *ctx, io_connect_t conn,
                                  uint64_t lastEpoch, uint32_t timeoutMs,
                                  uint64_t *outEpoch, uint32_t *outActive);
    BOOL (*mapCompletion)(void *ctx, io_connect_t conn,
                          mach_vm_address_t *outAddr, mach_vm_size_t *outSize,
                          uint32_t *outSlotCount);
    void *ctx;
} KidoMetalTransportOps;

__attribute__((visibility("hidden")))
void KidoMetalSetTransportOpsForTesting(const KidoMetalTransportOps *ops);
__attribute__((visibility("hidden")))
void KidoMetalResetRegistryForTesting(void);
__attribute__((visibility("hidden")))
NSString *KidoMTLArchitectureNameForDeviceInfo(const struct kmtl_device_info *info);
__attribute__((visibility("hidden")))
BOOL KidoMTLDeviceIsTranslatedBackend(const struct kmtl_device_info *info);

@interface KidoMTLDevice : NSObject <MTLDevice> {
    io_connect_t _connect;
    struct kmtl_device_info _info;
    uint32_t _slotId;
    uint32_t _slotGeneration;
    uint32_t _slotFlags;
    uint64_t _bar4Offset;
    uint64_t _bar4Size;
    uint64_t _privateVramBytes;
    uint64_t _leaseMinNs;
    int32_t _removed;
    int32_t _removalRequested;
    NSString *_name;
    MTLArchitecture *_architecture;
    uint64_t _currentAllocatedSize;
    BOOL _shouldMaximizeConcurrentCompilation;
    const struct kmtl_queue_completion *_completionSlots;
    mach_vm_size_t _completionMapSize;
    uint32_t _completionSlotCount;
    pthread_mutex_t _bufAddrLock;
    KidoMTLBufferRangeEntry *_bufRanges;
    size_t _bufRangeCount;
    size_t _bufRangeCap;
    uint64_t _nextGpuVA;
    uint64_t _bufAddrGen;
}
- (instancetype)initWithConnect:(io_connect_t)connect info:(const struct kmtl_device_info *)info;
- (instancetype)initWithConnect:(io_connect_t)connect slotInfo:(const struct kmtl_device_slot_info *)slotInfo;
- (io_connect_t)ioConnect;
- (const struct kmtl_device_info *)deviceInfo;
- (const struct kmtl_queue_completion *)kidoCompletionSlotAtIndex:(uint32_t)slotIndex;
- (uint32_t)kidoSlotId;
- (uint32_t)kidoSlotGeneration;
- (void)kidoMarkRemovalRequested;
- (void)kidoMarkRemoved;
- (BOOL)kidoIsRemoved;
- (kern_return_t)rpc:(struct kmtl_req_hdr *)req
               inBuf:(const void *)inBuf
               inLen:(uint32_t)inLen
                resp:(struct kmtl_resp_hdr *)resp
              outBuf:(void *)outBuf
              outCap:(uint32_t)outCap;
- (BOOL)mapBufferHandle:(uint64_t)handle outAddr:(mach_vm_address_t *)outAddr outSize:(mach_vm_size_t *)outSize;
- (void)unmapBufferHandle:(uint64_t)handle;
- (void)adjustAllocatedSize:(int64_t)delta;
- (id)newBufferWithLength:(NSUInteger)length options:(MTLResourceOptions)options;
- (BOOL)hasUnifiedMemory;
- (BOOL)supportsBCTextureCompression;
- (BOOL)isDepth24Stencil8PixelFormatSupported;
- (MTLSizeAndAlign)heapBufferSizeAndAlignWithLength:(NSUInteger)length options:(MTLResourceOptions)options;
- (MTLSizeAndAlign)heapTextureSizeAndAlignWithDescriptor:(MTLTextureDescriptor *)desc;
- (uint64_t)queryTimestampFrequency;
- (void)sampleTimestamps:(MTLTimestamp *)cpuTimestamp gpuTimestamp:(MTLTimestamp *)gpuTimestamp;
- (BOOL)supportsBFloat16;
- (BOOL)kidoSupportsGraphics;
- (BOOL)kidoSupportsMetal4;
- (BOOL)kidoSupportsDisplay;
- (BOOL)kidoSupportsIOSurface;
- (BOOL)kidoSupportsInput;
- (MTLGPUAddress)kidoRegisterBuffer:(KidoMTLBuffer *)buf
                          shmOffset:(uint64_t)shmOffset
                             length:(NSUInteger)length
                         alignedLen:(uint64_t)alignedLen;
- (void)kidoUnregisterBuffer:(KidoMTLBuffer *)buf;
- (uint64_t)kidoBufAddrGen;
- (BOOL)kidoResolveGPUAddress:(MTLGPUAddress)addr
                    outHandle:(uint64_t *)outHandle
                    outOffset:(uint64_t *)outOffset
                  outBaseAddr:(uint64_t *)outBaseAddr
                   outEndAddr:(uint64_t *)outEndAddr
                  outAddrGen:(uint64_t *)outAddrGen
                 outNoCopyBuf:(KidoMTLBuffer * __autoreleasing *)outNoCopyBuf;
- (BOOL)kidoResolveGPUAddress:(MTLGPUAddress)addr
                    outHandle:(uint64_t *)outHandle
                    outOffset:(uint64_t *)outOffset
                 outNoCopyBuf:(KidoMTLBuffer * __autoreleasing *)outNoCopyBuf;
- (MTLGPUAddress)kidoRegisterAccelStructHandle:(uint64_t)handle
                                          size:(uint64_t)size
                                 preferredAddr:(MTLGPUAddress)preferredAddr;
- (void)kidoUnregisterAccelStructHandle:(uint64_t)handle addr:(MTLGPUAddress)addr;
- (BOOL)kidoIsAccelStructHandle:(uint64_t)handle;
- (BOOL)kidoResolveGPUAddress:(MTLGPUAddress)addr
                    outHandle:(uint64_t *)outHandle
                    outOffset:(uint64_t *)outOffset
                  outBaseAddr:(uint64_t *)outBaseAddr
                   outEndAddr:(uint64_t *)outEndAddr
                  outAddrGen:(uint64_t *)outAddrGen
                 outNoCopyBuf:(KidoMTLBuffer * __autoreleasing *)outNoCopyBuf
             outIsAccelStruct:(BOOL *)outIsAccelStruct;
- (id)newLibraryWithSource:(NSString *)source options:(MTLCompileOptions *)options error:(NSError **)error;
- (id)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)descriptor error:(NSError **)error;
- (id)newCommandQueueWithMaxCommandBufferCount:(NSUInteger)maxCommandBufferCount;
- (BOOL)supportsRaytracing;
- (BOOL)supportsRaytracingFromRender;
- (uint64_t)kidoCreateSurfaceWithWidth:(uint32_t)width
                                height:(uint32_t)height
                           pixelFormat:(MTLPixelFormat)pixelFormat
                         drawableCount:(uint32_t)drawableCount
                       framebufferOnly:(BOOL)framebufferOnly
                    displaySyncEnabled:(BOOL)displaySync
                               outInfo:(struct kmtl_surface_info *)outInfo;
- (void)kidoDestroySurface:(uint64_t)surfaceId;
- (BOOL)kidoConfigureSurface:(uint64_t)surfaceId
                       width:(uint32_t)width
                      height:(uint32_t)height
                 pixelFormat:(MTLPixelFormat)pixelFormat
               drawableCount:(uint32_t)drawableCount
             framebufferOnly:(BOOL)framebufferOnly
          displaySyncEnabled:(BOOL)displaySync
                   queryOnly:(BOOL)queryOnly
                     outInfo:(struct kmtl_surface_info *)outInfo;
- (id)kidoAcquireDrawableForSurface:(uint64_t)surfaceId
                    framebufferOnly:(BOOL)framebufferOnly
                       allowTimeout:(BOOL)allowTimeout
                            outInfo:(struct kmtl_drawable_info *)outInfo;
- (BOOL)kidoPresentDrawableForSurface:(uint64_t)surfaceId
                           drawableId:(uint64_t)drawableId
                                flags:(uint32_t)flags
                         targetTimeNs:(uint64_t)targetTimeNs
                        minDurationNs:(uint64_t)minDurationNs
                   outPresentedTimeNs:(uint64_t *)outPresentedTimeNs
                        outStateFlags:(uint32_t *)outStateFlags;
- (BOOL)kidoExportTexture:(id)texture outInfo:(struct kmtl_iosurface_info *)outInfo;
- (id)kidoImportIOSurfaceToken:(const uint8_t *)token
                         usage:(MTLTextureUsage)usage
                       outInfo:(struct kmtl_iosurface_info *)outInfo;
- (BOOL)kidoPollInputEvents:(kmtl_input_event_t *)outEvents
                   maxCount:(uint32_t)maxCount
                    outResp:(kmtl_input_poll_resp_t *)outResp;
@end

@interface KidoMTLDevice (GraphicsRender)
- (id)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor error:(NSError **)error;
@end

KMTL_EXPORT
@interface MTLResidencySetDescriptor : NSObject <NSCopying> {
    NSString *_label;
    NSUInteger _initialCapacity;
}
@property (nonatomic, copy) NSString *label;
@property (nonatomic) NSUInteger initialCapacity;
@end

KMTL_EXPORT
@interface MTLCaptureDescriptor : NSObject <NSCopying> {
    id _captureObject;
    NSInteger _destination;
    NSURL *_outputURL;
}
@property (nonatomic, retain) id captureObject;
@property (nonatomic) NSInteger destination;
@property (nonatomic, copy) NSURL *outputURL;
@end

KMTL_EXPORT
@interface MTLCaptureManager : NSObject {
    BOOL _isCapturing;
}
+ (MTLCaptureManager *)sharedCaptureManager;
- (BOOL)supportsDestination:(NSInteger)destination;
- (BOOL)startCaptureWithDescriptor:(MTLCaptureDescriptor *)descriptor error:(NSError **)error;
- (void)startCaptureWithDevice:(id)device;
- (void)startCaptureWithCommandQueue:(id)commandQueue;
- (void)stopCapture;
@property (nonatomic, readonly) BOOL isCapturing;
@end

@interface KidoMTLResidencySet : NSObject <MTLResidencySet> {
    KidoMTLDevice *_device;
    NSString *_label;
    NSMutableArray *_pendingAllocations;
    NSMutableArray *_committedAllocations;
    uint64_t _committedAllocatedSize;
    BOOL _resident;
    pthread_mutex_t _lock;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device descriptor:(MTLResidencySetDescriptor *)desc;
- (BOOL)kidoIsResident;
- (NSArray *)kidoCopyCommittedAllocations;
@end

@interface KidoMTLHeap : NSObject <MTLHeap> {
    KidoMTLDevice *_device;
    NSString *_label;
    NSUInteger _size;
    NSUInteger _usedSize;
    MTLStorageMode _storageMode;
    MTLCPUCacheMode _cpuCacheMode;
    MTLHazardTrackingMode _hazardTrackingMode;
    MTLResourceOptions _resourceOptions;
    MTLHeapType _type;
    MTLPurgeableState _purgeableState;
    pthread_mutex_t _lock;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device descriptor:(MTLHeapDescriptor *)descriptor;
- (void)kidoReleaseBytes:(NSUInteger)bytes;
@end

@interface KidoMTLBuffer : NSObject <MTLBuffer> {
    KidoMTLDevice *_device;
    KidoMTLHeap *_heap;
    NSUInteger _heapOffset;
    NSUInteger _heapCharge;
    uint64_t _handle;
    uint64_t _shmOffset;
    uint64_t _alignedLen;
    NSUInteger _length;
    MTLGPUAddress _gpuAddress;
    mach_vm_address_t _mappedAddr;
    mach_vm_size_t _mappedSize;
    MTLResourceOptions _options;
    NSString *_label;
    void *_noCopyPtr;
    NSUInteger _noCopyLen;
    BOOL _noCopyInPlace;
    BOOL _noCopyWritable;
    void (^_deallocator)(void *, NSUInteger);
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device
                        handle:(uint64_t)handle
                     shmOffset:(uint64_t)shmOffset
                    alignedLen:(uint64_t)alignedLen
                        length:(NSUInteger)length
                    mappedAddr:(mach_vm_address_t)mappedAddr
                    mappedSize:(mach_vm_size_t)mappedSize
                       options:(MTLResourceOptions)options;
- (void)kidoAttachHeap:(KidoMTLHeap *)heap offset:(NSUInteger)offset charge:(NSUInteger)charge;
- (void)setNoCopyPointer:(void *)ptr length:(NSUInteger)len inPlace:(BOOL)inPlace writable:(BOOL)writable deallocator:(void (^)(void *, NSUInteger))deallocator;
- (BOOL)hasNoCopyPointer;
- (void)syncFromNoCopy;
- (void)syncToNoCopyOffset:(NSUInteger)offset length:(NSUInteger)len;
- (uint64_t)kidoHandle;
- (MTLGPUAddress)gpuAddress;
- (void *)contents;
- (NSUInteger)length;
@end

@interface KidoMTLLibrary : NSObject <MTLLibrary> {
    KidoMTLDevice *_device;
    uint64_t _handle;
    NSString *_label;
    MTLLibraryType _type;
    NSString *_installName;
    NSArray *_functionNames;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device handle:(uint64_t)handle functionNames:(NSArray *)functionNames;
- (uint64_t)kidoHandle;
@end

@interface KidoMTLFunction : NSObject <MTLFunction> {
    KidoMTLDevice *_device;
    uint64_t _handle;
    NSString *_name;
    NSString *_label;
    MTLFunctionType _functionType;
    MTLFunctionOptions _options;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device handle:(uint64_t)handle name:(NSString *)name;
- (instancetype)initWithDevice:(KidoMTLDevice *)device handle:(uint64_t)handle name:(NSString *)name functionType:(MTLFunctionType)functionType;
- (uint64_t)kidoHandle;
@end

@interface KidoMTLTexture : NSObject <MTLTexture> {
    KidoMTLDevice *_device;
    KidoMTLTexture *_parentTexture;
    uint64_t _handle;
    uint64_t _allocatedSize;
    MTLTextureType _textureType;
    MTLPixelFormat _pixelFormat;
    NSUInteger _width;
    NSUInteger _height;
    NSUInteger _depth;
    NSUInteger _mipmapLevelCount;
    NSUInteger _sampleCount;
    NSUInteger _arrayLength;
    MTLTextureUsage _usage;
    MTLResourceOptions _options;
    BOOL _allowGPUOptimizedContents;
    BOOL _swapchainOwned;
    BOOL _framebufferOnly;
    MTLTextureSwizzleChannels _swizzle;
    NSUInteger _parentRelativeLevel;
    NSUInteger _parentRelativeSlice;
    void *_iosurface;
    NSUInteger _iosurfacePlane;
    NSString *_label;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device
                        handle:(uint64_t)handle
                 allocatedSize:(uint64_t)allocatedSize
                    descriptor:(MTLTextureDescriptor *)desc
                        parent:(KidoMTLTexture *)parent
                 relativeLevel:(NSUInteger)relLevel
                 relativeSlice:(NSUInteger)relSlice;
- (instancetype)initSwapchainTextureWithDevice:(KidoMTLDevice *)device
                                        handle:(uint64_t)handle
                                         width:(NSUInteger)width
                                        height:(NSUInteger)height
                                   pixelFormat:(MTLPixelFormat)pixelFormat
                               framebufferOnly:(BOOL)framebufferOnly;
- (uint64_t)kidoHandle;
- (NSUInteger)width;
- (NSUInteger)height;
- (NSUInteger)depth;
- (NSUInteger)mipmapLevelCount;
- (NSUInteger)sampleCount;
- (NSUInteger)arrayLength;
- (MTLTextureType)textureType;
- (MTLPixelFormat)pixelFormat;
- (MTLStorageMode)storageMode;
- (MTLTextureUsage)usage;
- (void *)iosurface;
- (NSUInteger)iosurfacePlane;
- (void)kidoSetIOSurface:(void *)surface plane:(NSUInteger)plane;
@end

@interface KidoMTLSamplerState : NSObject <MTLSamplerState> {
    KidoMTLDevice *_device;
    uint64_t _handle;
    NSString *_label;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device handle:(uint64_t)handle label:(NSString *)label;
- (uint64_t)kidoHandle;
@end

@interface KidoMTLDepthStencilState : NSObject <MTLDepthStencilState> {
    KidoMTLDevice *_device;
    uint64_t _handle;
    NSString *_label;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device handle:(uint64_t)handle label:(NSString *)label;
- (uint64_t)kidoHandle;
@end

@interface KidoMTLRenderPipelineState : NSObject <MTLRenderPipelineState> {
    KidoMTLDevice *_device;
    uint64_t _handle;
    NSString *_label;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device handle:(uint64_t)handle label:(NSString *)label;
- (uint64_t)kidoHandle;
@end

@interface KidoMTLComputePipelineState : NSObject <MTLComputePipelineState> {
    KidoMTLDevice *_device;
    uint64_t _handle;
    NSString *_label;
    NSUInteger _maxTotalThreadsPerThreadgroup;
    NSUInteger _threadExecutionWidth;
    NSUInteger _staticThreadgroupMemoryLength;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device
                        handle:(uint64_t)handle
                    maxThreads:(NSUInteger)maxThreads
                     execWidth:(NSUInteger)execWidth
                   staticTgMem:(NSUInteger)staticTgMem
                         label:(NSString *)label;
- (uint64_t)kidoHandle;
@end

typedef struct {
    KMTL_UNSAFE KidoMTLCommandBuffer *cb;
    BOOL ready;
    BOOL waitingOnEvent;
} KidoPendingCommandBuffer;

@interface KidoMTLCommandQueue : NSObject <MTLCommandQueue> {
    KidoMTLDevice *_device;
    uint64_t _handle;
    NSString *_label;
    dispatch_queue_t _dispatchQueue;
    pthread_mutex_t _submitLock;
    pthread_cond_t _submitCond;
    KidoPendingCommandBuffer *_pending;
    size_t _pendingCount;
    size_t _pendingCap;
    uint64_t _lastSubmittedSeq;
    uint64_t _completedSeq;
    const struct kmtl_queue_completion *_compSlot;
    uint32_t _compGeneration;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device handle:(uint64_t)handle;
- (instancetype)initWithDevice:(KidoMTLDevice *)device
                        handle:(uint64_t)handle
                completionSlot:(uint32_t)slotIndex
                    generation:(uint32_t)generation;
- (uint64_t)kidoHandle;
- (dispatch_queue_t)kidoDispatchQueue;
- (uint64_t)kidoLastSubmittedSeq;
- (void)kidoRecordSubmittedSeq:(uint64_t)seq;
- (uint64_t)kidoCompletedSeq;
- (void)kidoAdvanceCompletedSeq:(uint64_t)seq;
- (BOOL)kidoPollCompletionNowForSeq:(uint64_t)seq
                        elidedEmpty:(BOOL)elidedEmpty
                          outStatus:(MTLCommandBufferStatus *)outStatus
                       outErrorCode:(int32_t *)outErrorCode
                        outGpuStart:(double *)outGpuStart
                          outGpuEnd:(double *)outGpuEnd;
- (BOOL)kidoWaitCompletionFastForSeq:(uint64_t)seq
                         elidedEmpty:(BOOL)elidedEmpty
                           outStatus:(MTLCommandBufferStatus *)outStatus
                        outErrorCode:(int32_t *)outErrorCode
                         outGpuStart:(double *)outGpuStart
                           outGpuEnd:(double *)outGpuEnd;
- (void)kidoEnqueueCommandBuffer:(KidoMTLCommandBuffer *)cb;
- (void)kidoRemoveUncommittedCommandBuffer:(KidoMTLCommandBuffer *)cb;
- (void)kidoCommitCommandBuffer:(KidoMTLCommandBuffer *)cb;
- (void)kidoWaitUntilSubmitted:(KidoMTLCommandBuffer *)cb;
- (void)kidoResumeAfterEventForCommandBuffer:(KidoMTLCommandBuffer *)cb;
@end

@interface KidoMTLCommandBuffer : NSObject <MTLCommandBuffer> {
    KidoMTLCommandQueue *_queue;
    KidoMTLDevice *_device;
    NSString *_label;
    BOOL _retainedReferences;
    MTLCommandBufferErrorOption _errorOptions;
    MTLCommandBufferStatus _status;
    NSError *_error;
    double _kernelStartTime;
    double _kernelEndTime;
    double _gpuStartTime;
    double _gpuEndTime;

    uint8_t *_stream;
    size_t _streamLen;
    size_t _streamCap;
    BOOL _streamOverflow;
    uint8_t _inlineStream[KMTL_INLINE_STREAM];

    id _inlineRetained[KMTL_INLINE_RETAIN];
    uint8_t _inlineRetainedCount;
    NSMutableArray *_retainedObjects;
    NSMutableArray *_syncInBuffers;
    NSMutableArray *_writeBackOps;
    NSMutableArray *_eventSteps;
    size_t _submittedStepIdx;
    size_t _submittedStreamOff;
    NSMutableArray *_signalEvents;
    NSMutableArray *_presentOps;
    BOOL _hasPresentedHandlers;
    KMTL_UNSAFE MTLCommandBufferHandler *_scheduledHandlers;
    size_t _scheduledCount;
    size_t _scheduledCap;
    KMTL_UNSAFE MTLCommandBufferHandler *_completedHandlers;
    size_t _completedCount;
    size_t _completedCap;

    pthread_mutex_t _lock;
    dispatch_group_t _doneGroup;
    BOOL _doneGroupEntered;
    BOOL _enqueued;
    BOOL _committed;
    BOOL _submittedToHost;
    BOOL _submitFailed;
    BOOL _asyncWaitStarted;
    BOOL _elidedEmpty;
    int32_t _finalized;
    uint64_t _commitSeq;
}
- (instancetype)initWithQueue:(KidoMTLCommandQueue *)queue
           retainedReferences:(BOOL)retainedReferences
                 errorOptions:(MTLCommandBufferErrorOption)errorOptions;
- (id)device;
- (void)kidoAppendBytes:(const void *)bytes length:(size_t)len;
- (void)kidoAppendCommand:(const void *)cmd length:(size_t)len;
- (void)kidoAppendCommand:(const void *)cmd headerLen:(size_t)hdrLen extra:(const void *)extra extraLen:(size_t)extraLen;
- (void)kidoRetainObject:(id)obj;
- (void)kidoRecordSyncIn:(KidoMTLBuffer *)buf;
- (void)kidoRecordWriteBack:(KidoMTLBuffer *)buf offset:(NSUInteger)offset length:(NSUInteger)length;
- (BOOL)kidoMarkEnqueuedLocked;
- (BOOL)kidoMarkCommittedLocked;
- (int)kidoPrepareNextSubmissionWithWaitEvent:(id *)outWaitEvent
                                    waitValue:(uint64_t *)outWaitValue
                                 interSeqOut:(uint64_t *)outInterSeq
                               interSigsOut:(NSArray **)outInterSigs
                               interFailOut:(BOOL *)outInterFail;
- (void)kidoCompleteIntermediateSliceSeq:(uint64_t)seq
                                 signals:(NSArray *)signals
                            submitFailed:(BOOL)submitFailed;
- (BOOL)kidoSubmitOnHostAndCheckNeedsAsyncWait:(uint64_t *)outSeq;
- (void)kidoStartAsyncWaitWithSeq:(uint64_t)seq;
- (BOOL)kidoIsSubmittedToHost;
@end

@interface KidoMTLComputeCommandEncoder : NSObject <MTLComputeCommandEncoder> {
    KidoMTLCommandBuffer *_cmdBuf;
    KidoMTLDevice *_device;
    NSString *_label;
    MTLDispatchType _dispatchType;
    BOOL _ended;
}
- (instancetype)initWithCommandBuffer:(KidoMTLCommandBuffer *)cmdBuf dispatchType:(MTLDispatchType)dispatchType;
@end

@interface KidoMTLBlitCommandEncoder : NSObject <MTLBlitCommandEncoder> {
    KidoMTLCommandBuffer *_cmdBuf;
    KidoMTLDevice *_device;
    NSString *_label;
    BOOL _ended;
}
- (instancetype)initWithCommandBuffer:(KidoMTLCommandBuffer *)cmdBuf;
@end

@interface KidoMTLRenderCommandEncoder : NSObject <MTLRenderCommandEncoder> {
    KidoMTLCommandBuffer *_cmdBuf;
    KidoMTLDevice *_device;
    NSString *_label;
    BOOL _ended;

    /* Dirty-state tracking to elide redundant commands from the wire stream. */
    uint64_t _boundPipelineHandle;
    BOOL _hasDepthStencil;
    uint64_t _boundDepthStencilHandle;

    BOOL _hasViewport;
    MTLViewport _lastViewport;
    BOOL _hasScissor;
    MTLScissorRect _lastScissor;

    BOOL _hasCullMode;
    MTLCullMode _cullMode;
    BOOL _hasWinding;
    MTLWinding _winding;
    BOOL _hasFillMode;
    MTLTriangleFillMode _fillMode;
    BOOL _hasDepthClip;
    MTLDepthClipMode _depthClip;
    BOOL _hasDepthBias;
    float _depthBias;
    float _slopeScale;
    float _depthClamp;
    BOOL _hasStencilRef;
    uint32_t _frontStencilRef;
    uint32_t _backStencilRef;
    BOOL _hasBlendColor;
    float _blendR, _blendG, _blendB, _blendA;

    uint8_t _vtxBufState[KMTL_MAX_BUFFER_SLOTS]; /* 0=unset, 1=buf, 2=bytes */
    uint64_t _vtxBufHandle[KMTL_MAX_BUFFER_SLOTS];
    uint64_t _vtxBufOffset[KMTL_MAX_BUFFER_SLOTS];

    uint8_t _fragBufState[KMTL_MAX_BUFFER_SLOTS];
    uint64_t _fragBufHandle[KMTL_MAX_BUFFER_SLOTS];
    uint64_t _fragBufOffset[KMTL_MAX_BUFFER_SLOTS];

    uint8_t _vtxTexValid[KMTL_MAX_TEXTURE_SLOTS];
    uint64_t _vtxTexHandle[KMTL_MAX_TEXTURE_SLOTS];
    uint8_t _fragTexValid[KMTL_MAX_TEXTURE_SLOTS];
    uint64_t _fragTexHandle[KMTL_MAX_TEXTURE_SLOTS];

    uint8_t _vtxSampValid[KMTL_MAX_SAMPLER_SLOTS];
    uint8_t _vtxSampHasLod[KMTL_MAX_SAMPLER_SLOTS];
    uint64_t _vtxSampHandle[KMTL_MAX_SAMPLER_SLOTS];
    float _vtxSampLodMin[KMTL_MAX_SAMPLER_SLOTS];
    float _vtxSampLodMax[KMTL_MAX_SAMPLER_SLOTS];

    uint8_t _fragSampValid[KMTL_MAX_SAMPLER_SLOTS];
    uint8_t _fragSampHasLod[KMTL_MAX_SAMPLER_SLOTS];
    uint64_t _fragSampHandle[KMTL_MAX_SAMPLER_SLOTS];
    float _fragSampLodMin[KMTL_MAX_SAMPLER_SLOTS];
    float _fragSampLodMax[KMTL_MAX_SAMPLER_SLOTS];

    id _lastRetainedIndexBuf;
    MTLLogicalToPhysicalColorAttachmentMap *_colorAttachmentMap;
}
- (instancetype)initWithCommandBuffer:(KidoMTLCommandBuffer *)cmdBuf
                           descriptor:(MTLRenderPassDescriptor *)descriptor;
@end

@interface KidoMTLEvent : NSObject <MTLEvent> {
    KidoMTLDevice *_device;
    NSString *_label;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device;
@end

typedef struct {
    uint64_t value;
    KMTL_UNSAFE dispatch_queue_t queue;
    KMTL_UNSAFE MTLSharedEventNotificationBlock block;
} KidoSharedEventWaiter;

@interface KidoMTLSharedEvent : KidoMTLEvent <MTLSharedEvent> {
    pthread_mutex_t _lock;
    pthread_cond_t _cond;
    uint64_t _signaledValue;
    KidoSharedEventWaiter *_waiters;
    size_t _waiterCount;
    size_t _waiterCap;
}
@property (readwrite) uint64_t signaledValue;
- (BOOL)waitUntilSignaledValue:(uint64_t)value timeoutMS:(uint64_t)milliseconds;
- (void)notifyListener:(MTLSharedEventListener *)listener atValue:(uint64_t)value block:(MTLSharedEventNotificationBlock)block;
- (MTLSharedEventHandle *)newSharedEventHandle;
@end

@interface KidoMTLFence : NSObject <MTLFence> {
    KidoMTLDevice *_device;
    NSString *_label;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device;
@end

__attribute__((visibility("hidden")))
NSError *KidoMakeError(NSString *domain, NSInteger code, const char *utf8, uint32_t len, NSString *fallback);
__attribute__((visibility("hidden")))
uint32_t KidoMTLDataTypeSize(MTLDataType type);
__attribute__((visibility("hidden")))
void KidoPixelFormatBlockInfo(MTLPixelFormat fmt, uint32_t *outBW, uint32_t *outBH, uint32_t *outBBytes);
__attribute__((visibility("hidden")))
BOOL KidoPixelFormatIsBC(MTLPixelFormat fmt);
__attribute__((visibility("hidden")))
MTLPixelFormat KidoBlitEffectivePixelFormat(MTLPixelFormat fmt, MTLBlitOption options);
__attribute__((visibility("hidden")))
BOOL KidoValidateTextureRegion(KidoMTLTexture *tex, MTLRegion region, NSUInteger level, NSUInteger slice);
__attribute__((visibility("hidden")))
BOOL KidoRegionTransferBytesChecked(MTLPixelFormat fmt, NSUInteger w, NSUInteger h, NSUInteger d,
                                    NSUInteger bytesPerRow, NSUInteger bytesPerImage, size_t *outBytes);
__attribute__((visibility("hidden")))
BOOL KidoTextureSizeAndAlignForDescriptor(MTLTextureDescriptor *desc, NSUInteger minAlign,
                                          MTLSizeAndAlign *outSizeAndAlign);

/* ========================================================================= */
/* Hardware Raytracing Acceleration Structures (Metal 3/4)                   */
/* ========================================================================= */

typedef struct _MTLPackedFloat3 {
    union {
        struct {
            float x;
            float y;
            float z;
        };
        float elements[3];
    };
} MTLPackedFloat3;

static inline MTLPackedFloat3 MTLPackedFloat3Make(float x, float y, float z) {
    MTLPackedFloat3 v;
    v.x = x;
    v.y = y;
    v.z = z;
    return v;
}

typedef struct _MTLPackedFloat4x3 {
    MTLPackedFloat3 columns[4];
} MTLPackedFloat4x3;

typedef struct {
    unsigned long accelerationStructureSize;
    unsigned long buildScratchBufferSize;
    unsigned long refitScratchBufferSize;
} MTLAccelerationStructureSizes;

typedef NS_OPTIONS(NSUInteger, MTLAccelerationStructureUsage) {
    MTLAccelerationStructureUsageNone                  = 0,
    MTLAccelerationStructureUsageRefit                 = (1UL << 0),
    MTLAccelerationStructureUsagePreferFastBuild       = (1UL << 1),
    MTLAccelerationStructureUsageExtendedLimits        = (1UL << 2),
    MTLAccelerationStructureUsagePreferFastIntersection = (1UL << 4),
    MTLAccelerationStructureUsageMinimizeMemory        = (1UL << 5),
};

typedef NS_OPTIONS(uint32_t, MTLAccelerationStructureInstanceOptions) {
    MTLAccelerationStructureInstanceOptionNone                                    = 0,
    MTLAccelerationStructureInstanceOptionDisableTriangleCulling                  = (1u << 0),
    MTLAccelerationStructureInstanceOptionTriangleFrontFacingWindingCounterClockwise = (1u << 1),
    MTLAccelerationStructureInstanceOptionOpaque                                  = (1u << 2),
    MTLAccelerationStructureInstanceOptionNonOpaque                               = (1u << 3),
};

typedef NS_ENUM(NSUInteger, MTLAccelerationStructureInstanceDescriptorType) {
    MTLAccelerationStructureInstanceDescriptorTypeDefault        = 0,
    MTLAccelerationStructureInstanceDescriptorTypeUserID         = 1,
    MTLAccelerationStructureInstanceDescriptorTypeMotion         = 2,
    MTLAccelerationStructureInstanceDescriptorTypeIndirect       = 3,
    MTLAccelerationStructureInstanceDescriptorTypeIndirectMotion = 4,
};

typedef NS_ENUM(NSUInteger, MTLAttributeFormat) {
    MTLAttributeFormatInvalid = 0,
    MTLAttributeFormatFloat   = 28,
    MTLAttributeFormatFloat2  = 29,
    MTLAttributeFormatFloat3  = 30,
    MTLAttributeFormatFloat4  = 31,
};

typedef NS_OPTIONS(NSUInteger, MTLAccelerationStructureRefitOptions) {
    MTLAccelerationStructureRefitOptionVertexData       = (1UL << 0),
    MTLAccelerationStructureRefitOptionPerPrimitiveData = (1UL << 1),
};

typedef struct {
    MTLPackedFloat4x3 transformationMatrix;
    MTLAccelerationStructureInstanceOptions options;
    uint32_t mask;
    uint32_t intersectionFunctionTableOffset;
    uint32_t accelerationStructureIndex;
} MTLAccelerationStructureInstanceDescriptor;

typedef struct {
    MTLPackedFloat4x3 transformationMatrix;
    MTLAccelerationStructureInstanceOptions options;
    uint32_t mask;
    uint32_t intersectionFunctionTableOffset;
    uint32_t accelerationStructureIndex;
    uint32_t userID;
} MTLAccelerationStructureUserIDInstanceDescriptor;

KMTL_EXPORT
@interface MTLAccelerationStructureDescriptor : NSObject <NSCopying> {
    MTLAccelerationStructureUsage _usage;
}
@property (nonatomic) MTLAccelerationStructureUsage usage;
@end

KMTL_EXPORT
@interface MTLAccelerationStructureGeometryDescriptor : NSObject <NSCopying> {
    NSUInteger _intersectionFunctionTableOffset;
    BOOL _opaque;
    BOOL _allowDuplicateIntersectionFunctionInvocation;
    NSString *_label;
    id _primitiveDataBuffer;
    NSUInteger _primitiveDataBufferOffset;
    NSUInteger _primitiveDataStride;
    NSUInteger _primitiveDataElementSize;
}
@property (nonatomic) NSUInteger intersectionFunctionTableOffset;
@property (nonatomic) BOOL opaque;
@property (nonatomic) BOOL allowDuplicateIntersectionFunctionInvocation;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, retain) id primitiveDataBuffer;
@property (nonatomic) NSUInteger primitiveDataBufferOffset;
@property (nonatomic) NSUInteger primitiveDataStride;
@property (nonatomic) NSUInteger primitiveDataElementSize;
@end

KMTL_EXPORT
@interface MTLAccelerationStructureTriangleGeometryDescriptor : MTLAccelerationStructureGeometryDescriptor {
    id _vertexBuffer;
    NSUInteger _vertexBufferOffset;
    MTLAttributeFormat _vertexFormat;
    NSUInteger _vertexStride;
    id _indexBuffer;
    NSUInteger _indexBufferOffset;
    MTLIndexType _indexType;
    NSUInteger _triangleCount;
    id _transformationMatrixBuffer;
    NSUInteger _transformationMatrixBufferOffset;
}
+ (instancetype)descriptor;
@property (nonatomic, retain) id vertexBuffer;
@property (nonatomic) NSUInteger vertexBufferOffset;
@property (nonatomic) MTLAttributeFormat vertexFormat;
@property (nonatomic) NSUInteger vertexStride;
@property (nonatomic, retain) id indexBuffer;
@property (nonatomic) NSUInteger indexBufferOffset;
@property (nonatomic) MTLIndexType indexType;
@property (nonatomic) NSUInteger triangleCount;
@property (nonatomic, retain) id transformationMatrixBuffer;
@property (nonatomic) NSUInteger transformationMatrixBufferOffset;
@end

KMTL_EXPORT
@interface MTLPrimitiveAccelerationStructureDescriptor : MTLAccelerationStructureDescriptor {
    NSArray *_geometryDescriptors;
}
+ (instancetype)descriptor;
@property (nonatomic, retain) NSArray *geometryDescriptors;
@end

KMTL_EXPORT
@interface MTLInstanceAccelerationStructureDescriptor : MTLAccelerationStructureDescriptor {
    id _instanceDescriptorBuffer;
    NSUInteger _instanceDescriptorBufferOffset;
    NSUInteger _instanceDescriptorStride;
    NSUInteger _instanceCount;
    NSArray *_instancedAccelerationStructures;
    MTLAccelerationStructureInstanceDescriptorType _instanceDescriptorType;
}
+ (instancetype)descriptor;
@property (nonatomic, retain) id instanceDescriptorBuffer;
@property (nonatomic) NSUInteger instanceDescriptorBufferOffset;
@property (nonatomic) NSUInteger instanceDescriptorStride;
@property (nonatomic) NSUInteger instanceCount;
@property (nonatomic, retain) NSArray *instancedAccelerationStructures;
@property (nonatomic) MTLAccelerationStructureInstanceDescriptorType instanceDescriptorType;
@end

@protocol MTLAccelerationStructure <MTLResource>
@property (readonly) NSUInteger size;
@property (readonly) MTLResourceID gpuResourceID;
@property (readonly) MTLGPUAddress gpuAddress;
@end

@protocol MTLAccelerationStructureCommandEncoder <MTLCommandEncoder>
- (void)endEncoding;
- (void)buildAccelerationStructure:(id<MTLAccelerationStructure>)accelerationStructure
                        descriptor:(MTLAccelerationStructureDescriptor *)descriptor
                     scratchBuffer:(id<MTLBuffer>)scratchBuffer
               scratchBufferOffset:(NSUInteger)scratchBufferOffset;
- (void)refitAccelerationStructure:(id<MTLAccelerationStructure>)sourceAccelerationStructure
                        descriptor:(MTLAccelerationStructureDescriptor *)descriptor
                       destination:(id<MTLAccelerationStructure>)destinationAccelerationStructure
                     scratchBuffer:(id<MTLBuffer>)scratchBuffer
               scratchBufferOffset:(NSUInteger)scratchBufferOffset;
- (void)refitAccelerationStructure:(id<MTLAccelerationStructure>)sourceAccelerationStructure
                        descriptor:(MTLAccelerationStructureDescriptor *)descriptor
                       destination:(id<MTLAccelerationStructure>)destinationAccelerationStructure
                     scratchBuffer:(id<MTLBuffer>)scratchBuffer
               scratchBufferOffset:(NSUInteger)scratchBufferOffset
                           options:(MTLAccelerationStructureRefitOptions)options;
- (void)copyAccelerationStructure:(id<MTLAccelerationStructure>)sourceAccelerationStructure
          toAccelerationStructure:(id<MTLAccelerationStructure>)destinationAccelerationStructure;
- (void)useResource:(id)resource usage:(MTLResourceUsage)usage;
- (void)useResources:(const id *)resources count:(NSUInteger)count usage:(MTLResourceUsage)usage;
- (void)updateFence:(id)fence;
- (void)waitForFence:(id)fence;
@end

@interface KidoMTLAccelerationStructure : NSObject <MTLAccelerationStructure> {
    KidoMTLDevice *_device;
    NSString *_label;
    uint64_t _handle;
    NSUInteger _size;
    MTLGPUAddress _gpuAddress;
}
- (instancetype)initWithDevice:(KidoMTLDevice *)device
                        handle:(uint64_t)handle
                          size:(NSUInteger)size
                    gpuAddress:(MTLGPUAddress)gpuAddress;
- (uint64_t)kidoHandle;
@end

@interface KidoMTLAccelerationStructureCommandEncoder : NSObject <MTLAccelerationStructureCommandEncoder> {
    KidoMTLCommandBuffer *_cmdBuf;
    KidoMTLDevice *_device;
    NSString *_label;
    BOOL _ended;
}
- (instancetype)initWithCommandBuffer:(KidoMTLCommandBuffer *)cmdBuf;
@end

@interface KidoMTLDevice (Raytracing)
- (MTLAccelerationStructureSizes)accelerationStructureSizesWithDescriptor:
    (MTLAccelerationStructureDescriptor *)descriptor;
- (id<MTLAccelerationStructure>)newAccelerationStructureWithSize:(NSUInteger)size;
- (id<MTLAccelerationStructure>)newAccelerationStructureWithDescriptor:
    (MTLAccelerationStructureDescriptor *)descriptor;
@end

@interface KidoMTLCommandBuffer (Raytracing)
- (id<MTLAccelerationStructureCommandEncoder>)accelerationStructureCommandEncoder;
@end

@interface KidoMTLComputeCommandEncoder (Raytracing)
- (void)setAccelerationStructure:(id<MTLAccelerationStructure>)accelerationStructure
                   atBufferIndex:(NSUInteger)bufferIndex;
@end

__attribute__((visibility("hidden")))
BOOL KidoSerializeAccelBuildDescriptor(
    MTLAccelerationStructureDescriptor *descriptor,
    BOOL requireBuffers,
    KidoMTLCommandBuffer *retainOnCmdBuf,
    struct kmtl_accel_build_desc *outDesc,
    void **outExtra,
    size_t *outExtraLen);
