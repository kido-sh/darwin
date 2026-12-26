/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 The kido authors
 *
 * Clean-room Metal.framework acceleration structure descriptors and protocol.
 */
#ifndef _KIDO_MTL_ACCELERATION_STRUCTURE_H_
#define _KIDO_MTL_ACCELERATION_STRUCTURE_H_

#include <Metal/MTLAccelerationStructureTypes.h>

#ifdef __OBJC__
#import <Foundation/Foundation.h>

@protocol MTLDevice;
@protocol MTLBuffer;
@protocol MTLResource;
@protocol MTLAccelerationStructure;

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

@interface MTLAccelerationStructureDescriptor : NSObject <NSCopying>
@property (nonatomic) MTLAccelerationStructureUsage usage;
@end

@interface MTLAccelerationStructureGeometryDescriptor : NSObject <NSCopying>
@property (nonatomic) NSUInteger intersectionFunctionTableOffset;
@property (nonatomic) BOOL opaque;
@property (nonatomic) BOOL allowDuplicateIntersectionFunctionInvocation;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, retain) id<MTLBuffer> primitiveDataBuffer;
@property (nonatomic) NSUInteger primitiveDataBufferOffset;
@property (nonatomic) NSUInteger primitiveDataStride;
@property (nonatomic) NSUInteger primitiveDataElementSize;
@end

@interface MTLAccelerationStructureTriangleGeometryDescriptor : MTLAccelerationStructureGeometryDescriptor
+ (instancetype)descriptor;
@property (nonatomic, retain) id<MTLBuffer> vertexBuffer;
@property (nonatomic) NSUInteger vertexBufferOffset;
@property (nonatomic) MTLAttributeFormat vertexFormat;
@property (nonatomic) NSUInteger vertexStride;
@property (nonatomic, retain) id<MTLBuffer> indexBuffer;
@property (nonatomic) NSUInteger indexBufferOffset;
@property (nonatomic) MTLIndexType indexType;
@property (nonatomic) NSUInteger triangleCount;
@property (nonatomic, retain) id<MTLBuffer> transformationMatrixBuffer;
@property (nonatomic) NSUInteger transformationMatrixBufferOffset;
@end

@interface MTLPrimitiveAccelerationStructureDescriptor : MTLAccelerationStructureDescriptor
+ (instancetype)descriptor;
@property (nonatomic, retain) NSArray<MTLAccelerationStructureGeometryDescriptor *> *geometryDescriptors;
@end

@interface MTLInstanceAccelerationStructureDescriptor : MTLAccelerationStructureDescriptor
+ (instancetype)descriptor;
@property (nonatomic, retain) id<MTLBuffer> instanceDescriptorBuffer;
@property (nonatomic) NSUInteger instanceDescriptorBufferOffset;
@property (nonatomic) NSUInteger instanceDescriptorStride;
@property (nonatomic) NSUInteger instanceCount;
@property (nonatomic, retain) NSArray<id<MTLAccelerationStructure>> *instancedAccelerationStructures;
@property (nonatomic) MTLAccelerationStructureInstanceDescriptorType instanceDescriptorType;
@end

@protocol MTLAccelerationStructure <MTLResource>
@property (readonly) NSUInteger size;
@property (readonly) MTLResourceID gpuResourceID;
@property (readonly) MTLGPUAddress gpuAddress;
@end

#endif /* __OBJC__ */

#endif /* _KIDO_MTL_ACCELERATION_STRUCTURE_H_ */
