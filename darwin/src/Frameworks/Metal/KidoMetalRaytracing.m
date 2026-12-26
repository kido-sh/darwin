/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Metal 3/4 hardware raytracing acceleration structure API
 * (MTLAccelerationStructure, descriptors, command encoder, and compute binding),
 * dual-mode MRC + ARC safe and truthfully gated on KMTL_FEAT_RAYTRACING.
 */
#import "KidoMetalInternal.h"
#include <stdlib.h>
#include <string.h>

#if __has_feature(objc_arc)
#define KRT_RETAIN(x)        (x)
#define KRT_RELEASE(x)       do { (void)(x); } while (0)
#define KRT_AUTORELEASE(x)   (x)
#define KRT_SUPER_DEALLOC()  do {} while (0)
#else
#define KRT_RETAIN(x)        [(x) retain]
#define KRT_RELEASE(x)       do { [(x) release]; } while (0)
#define KRT_AUTORELEASE(x)   [(x) autorelease]
#define KRT_SUPER_DEALLOC()  [super dealloc]
#endif

static uint32_t KidoMapAccelUsage(MTLAccelerationStructureUsage usage)
{
    uint32_t out = 0u;
    if ((usage & MTLAccelerationStructureUsageRefit) != 0)
        out |= KMTL_AS_USAGE_REFIT;
    if ((usage & MTLAccelerationStructureUsagePreferFastBuild) != 0)
        out |= KMTL_AS_USAGE_PREFER_FAST_BUILD;
    if ((usage & MTLAccelerationStructureUsagePreferFastIntersection) != 0)
        out |= KMTL_AS_USAGE_PREFER_FAST_TRACE;
    if ((usage & MTLAccelerationStructureUsageMinimizeMemory) != 0)
        out |= KMTL_AS_USAGE_MINIMIZE_MEMORY;
    return out;
}

static uint32_t KidoAccelVertexFormatBytes(MTLAttributeFormat fmt)
{
    switch (fmt) {
    case MTLAttributeFormatFloat:  return 4u;
    case MTLAttributeFormatFloat2: return 8u;
    case MTLAttributeFormatFloat3: return 12u;
    case MTLAttributeFormatFloat4: return 16u;
    default: return 0u;
    }
}

/* ========================================================================= */
/* Descriptor Classes                                                        */
/* ========================================================================= */

@implementation MTLAccelerationStructureDescriptor

- (instancetype)init
{
    self = [super init];
    if (self) {
        _usage = MTLAccelerationStructureUsageNone;
    }
    return self;
}

- (MTLAccelerationStructureUsage)usage { return _usage; }
- (void)setUsage:(MTLAccelerationStructureUsage)usage { _usage = usage; }

- (id)copyWithZone:(NSZone *)zone
{
    MTLAccelerationStructureDescriptor *copy = [[[self class] allocWithZone:zone] init];
    if (copy) {
        copy->_usage = _usage;
    }
    return copy;
}

@end

@implementation MTLAccelerationStructureGeometryDescriptor

- (instancetype)init
{
    self = [super init];
    if (self) {
        _opaque = YES;
        _allowDuplicateIntersectionFunctionInvocation = YES;
    }
    return self;
}

- (void)dealloc
{
    KRT_RELEASE(_label);
    KRT_RELEASE(_primitiveDataBuffer);
    KRT_SUPER_DEALLOC();
}

- (NSUInteger)intersectionFunctionTableOffset { return _intersectionFunctionTableOffset; }
- (void)setIntersectionFunctionTableOffset:(NSUInteger)v { _intersectionFunctionTableOffset = v; }
- (BOOL)opaque { return _opaque; }
- (void)setOpaque:(BOOL)v { _opaque = v; }
- (BOOL)allowDuplicateIntersectionFunctionInvocation { return _allowDuplicateIntersectionFunctionInvocation; }
- (void)setAllowDuplicateIntersectionFunctionInvocation:(BOOL)v { _allowDuplicateIntersectionFunctionInvocation = v; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label
{
    if (_label != label) {
        KRT_RELEASE(_label);
        _label = [label copy];
    }
}
- (id)primitiveDataBuffer { return _primitiveDataBuffer; }
- (void)setPrimitiveDataBuffer:(id)buf
{
    if (_primitiveDataBuffer != buf) {
        KRT_RELEASE(_primitiveDataBuffer);
        _primitiveDataBuffer = KRT_RETAIN(buf);
    }
}
- (NSUInteger)primitiveDataBufferOffset { return _primitiveDataBufferOffset; }
- (void)setPrimitiveDataBufferOffset:(NSUInteger)v { _primitiveDataBufferOffset = v; }
- (NSUInteger)primitiveDataStride { return _primitiveDataStride; }
- (void)setPrimitiveDataStride:(NSUInteger)v { _primitiveDataStride = v; }
- (NSUInteger)primitiveDataElementSize { return _primitiveDataElementSize; }
- (void)setPrimitiveDataElementSize:(NSUInteger)v { _primitiveDataElementSize = v; }

- (id)copyWithZone:(NSZone *)zone
{
    MTLAccelerationStructureGeometryDescriptor *copy = [[[self class] allocWithZone:zone] init];
    if (copy) {
        copy->_intersectionFunctionTableOffset = _intersectionFunctionTableOffset;
        copy->_opaque = _opaque;
        copy->_allowDuplicateIntersectionFunctionInvocation = _allowDuplicateIntersectionFunctionInvocation;
        copy->_label = [_label copy];
        copy->_primitiveDataBuffer = KRT_RETAIN(_primitiveDataBuffer);
        copy->_primitiveDataBufferOffset = _primitiveDataBufferOffset;
        copy->_primitiveDataStride = _primitiveDataStride;
        copy->_primitiveDataElementSize = _primitiveDataElementSize;
    }
    return copy;
}

@end

@implementation MTLAccelerationStructureTriangleGeometryDescriptor

+ (instancetype)descriptor
{
    return KRT_AUTORELEASE([[self alloc] init]);
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _vertexFormat = MTLAttributeFormatFloat3;
        _vertexStride = 0;
        _indexType = MTLIndexTypeUInt32;
        _triangleCount = 0;
    }
    return self;
}

- (void)dealloc
{
    KRT_RELEASE(_vertexBuffer);
    KRT_RELEASE(_indexBuffer);
    KRT_RELEASE(_transformationMatrixBuffer);
    KRT_SUPER_DEALLOC();
}

- (id)vertexBuffer { return _vertexBuffer; }
- (void)setVertexBuffer:(id)buf
{
    if (_vertexBuffer != buf) {
        KRT_RELEASE(_vertexBuffer);
        _vertexBuffer = KRT_RETAIN(buf);
    }
}
- (NSUInteger)vertexBufferOffset { return _vertexBufferOffset; }
- (void)setVertexBufferOffset:(NSUInteger)v { _vertexBufferOffset = v; }
- (MTLAttributeFormat)vertexFormat { return _vertexFormat; }
- (void)setVertexFormat:(MTLAttributeFormat)v { _vertexFormat = v; }
- (NSUInteger)vertexStride { return _vertexStride; }
- (void)setVertexStride:(NSUInteger)v { _vertexStride = v; }
- (id)indexBuffer { return _indexBuffer; }
- (void)setIndexBuffer:(id)buf
{
    if (_indexBuffer != buf) {
        KRT_RELEASE(_indexBuffer);
        _indexBuffer = KRT_RETAIN(buf);
    }
}
- (NSUInteger)indexBufferOffset { return _indexBufferOffset; }
- (void)setIndexBufferOffset:(NSUInteger)v { _indexBufferOffset = v; }
- (MTLIndexType)indexType { return _indexType; }
- (void)setIndexType:(MTLIndexType)v { _indexType = v; }
- (NSUInteger)triangleCount { return _triangleCount; }
- (void)setTriangleCount:(NSUInteger)v { _triangleCount = v; }
- (id)transformationMatrixBuffer { return _transformationMatrixBuffer; }
- (void)setTransformationMatrixBuffer:(id)buf
{
    if (_transformationMatrixBuffer != buf) {
        KRT_RELEASE(_transformationMatrixBuffer);
        _transformationMatrixBuffer = KRT_RETAIN(buf);
    }
}
- (NSUInteger)transformationMatrixBufferOffset { return _transformationMatrixBufferOffset; }
- (void)setTransformationMatrixBufferOffset:(NSUInteger)v { _transformationMatrixBufferOffset = v; }

- (id)copyWithZone:(NSZone *)zone
{
    MTLAccelerationStructureTriangleGeometryDescriptor *copy = [super copyWithZone:zone];
    if (copy) {
        copy->_vertexBuffer = KRT_RETAIN(_vertexBuffer);
        copy->_vertexBufferOffset = _vertexBufferOffset;
        copy->_vertexFormat = _vertexFormat;
        copy->_vertexStride = _vertexStride;
        copy->_indexBuffer = KRT_RETAIN(_indexBuffer);
        copy->_indexBufferOffset = _indexBufferOffset;
        copy->_indexType = _indexType;
        copy->_triangleCount = _triangleCount;
        copy->_transformationMatrixBuffer = KRT_RETAIN(_transformationMatrixBuffer);
        copy->_transformationMatrixBufferOffset = _transformationMatrixBufferOffset;
    }
    return copy;
}

@end

@implementation MTLPrimitiveAccelerationStructureDescriptor

+ (instancetype)descriptor
{
    return KRT_AUTORELEASE([[self alloc] init]);
}

- (void)dealloc
{
    KRT_RELEASE(_geometryDescriptors);
    KRT_SUPER_DEALLOC();
}

- (NSArray *)geometryDescriptors { return _geometryDescriptors; }
- (void)setGeometryDescriptors:(NSArray *)geoms
{
    if (_geometryDescriptors != geoms) {
        KRT_RELEASE(_geometryDescriptors);
        _geometryDescriptors = [geoms copy];
    }
}

- (id)copyWithZone:(NSZone *)zone
{
    MTLPrimitiveAccelerationStructureDescriptor *copy = [super copyWithZone:zone];
    if (copy) {
        copy->_geometryDescriptors = [_geometryDescriptors copy];
    }
    return copy;
}

@end

@implementation MTLInstanceAccelerationStructureDescriptor

+ (instancetype)descriptor
{
    return KRT_AUTORELEASE([[self alloc] init]);
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _instanceDescriptorType = MTLAccelerationStructureInstanceDescriptorTypeDefault;
    }
    return self;
}

- (void)dealloc
{
    KRT_RELEASE(_instanceDescriptorBuffer);
    KRT_RELEASE(_instancedAccelerationStructures);
    KRT_SUPER_DEALLOC();
}

- (id)instanceDescriptorBuffer { return _instanceDescriptorBuffer; }
- (void)setInstanceDescriptorBuffer:(id)buf
{
    if (_instanceDescriptorBuffer != buf) {
        KRT_RELEASE(_instanceDescriptorBuffer);
        _instanceDescriptorBuffer = KRT_RETAIN(buf);
    }
}
- (NSUInteger)instanceDescriptorBufferOffset { return _instanceDescriptorBufferOffset; }
- (void)setInstanceDescriptorBufferOffset:(NSUInteger)v { _instanceDescriptorBufferOffset = v; }
- (NSUInteger)instanceDescriptorStride { return _instanceDescriptorStride; }
- (void)setInstanceDescriptorStride:(NSUInteger)v { _instanceDescriptorStride = v; }
- (NSUInteger)instanceCount { return _instanceCount; }
- (void)setInstanceCount:(NSUInteger)v { _instanceCount = v; }
- (NSArray *)instancedAccelerationStructures { return _instancedAccelerationStructures; }
- (void)setInstancedAccelerationStructures:(NSArray *)arr
{
    if (_instancedAccelerationStructures != arr) {
        KRT_RELEASE(_instancedAccelerationStructures);
        _instancedAccelerationStructures = [arr copy];
    }
}
- (MTLAccelerationStructureInstanceDescriptorType)instanceDescriptorType { return _instanceDescriptorType; }
- (void)setInstanceDescriptorType:(MTLAccelerationStructureInstanceDescriptorType)v { _instanceDescriptorType = v; }

- (id)copyWithZone:(NSZone *)zone
{
    MTLInstanceAccelerationStructureDescriptor *copy = [super copyWithZone:zone];
    if (copy) {
        copy->_instanceDescriptorBuffer = KRT_RETAIN(_instanceDescriptorBuffer);
        copy->_instanceDescriptorBufferOffset = _instanceDescriptorBufferOffset;
        copy->_instanceDescriptorStride = _instanceDescriptorStride;
        copy->_instanceCount = _instanceCount;
        copy->_instancedAccelerationStructures = [_instancedAccelerationStructures copy];
        copy->_instanceDescriptorType = _instanceDescriptorType;
    }
    return copy;
}

@end

/* ========================================================================= */
/* Acceleration Structure Serialization Helper                               */
/* ========================================================================= */

BOOL KidoSerializeAccelBuildDescriptor(
    MTLAccelerationStructureDescriptor *descriptor,
    BOOL requireBuffers,
    KidoMTLCommandBuffer *retainOnCmdBuf,
    struct kmtl_accel_build_desc *outDesc,
    void **outExtra,
    size_t *outExtraLen)
{
    if (!descriptor || !outDesc || !outExtra || !outExtraLen)
        return NO;
    memset(outDesc, 0, sizeof(*outDesc));
    *outExtra = NULL;
    *outExtraLen = 0;

    outDesc->usage_flags = KidoMapAccelUsage([descriptor usage]);

    if ([descriptor isKindOfClass:[MTLPrimitiveAccelerationStructureDescriptor class]]) {
        MTLPrimitiveAccelerationStructureDescriptor *pdesc =
            (MTLPrimitiveAccelerationStructureDescriptor *)descriptor;
        NSArray *geoms = [pdesc geometryDescriptors];
        NSUInteger gcount = geoms ? [geoms count] : 0;
        if (gcount == 0 || gcount > KMTL_MAX_AS_GEOMETRIES)
            return NO;

        struct kmtl_accel_tri_geom *arr = (struct kmtl_accel_tri_geom *)calloc(
            (size_t)gcount, sizeof(struct kmtl_accel_tri_geom));
        if (!arr)
            return NO;

        for (NSUInteger i = 0; i < gcount; i++) {
            id gObj = [geoms objectAtIndex:i];
            if (![gObj isKindOfClass:[MTLAccelerationStructureTriangleGeometryDescriptor class]]) {
                free(arr);
                return NO;
            }
            MTLAccelerationStructureTriangleGeometryDescriptor *tg =
                (MTLAccelerationStructureTriangleGeometryDescriptor *)gObj;
            NSUInteger triCount = [tg triangleCount];
            if (triCount == 0 || triCount > (NSUInteger)UINT32_MAX) {
                free(arr);
                return NO;
            }
            uint32_t fmtBytes = KidoAccelVertexFormatBytes([tg vertexFormat]);
            if (fmtBytes == 0) {
                free(arr);
                return NO;
            }
            NSUInteger stride = [tg vertexStride];
            if (stride == 0)
                stride = fmtBytes;
            if (stride < fmtBytes || stride > (NSUInteger)UINT32_MAX) {
                free(arr);
                return NO;
            }

            uint64_t vHandle = 0;
            uint64_t vLen = 0;
            id vBuf = [tg vertexBuffer];
            if (vBuf) {
                if (![vBuf isKindOfClass:[KidoMTLBuffer class]]) {
                    free(arr);
                    return NO;
                }
                KidoMTLBuffer *kvb = (KidoMTLBuffer *)vBuf;
                vHandle = [kvb kidoHandle];
                vLen = (uint64_t)[kvb length];
                if (retainOnCmdBuf) {
                    [retainOnCmdBuf kidoRetainObject:kvb];
                    if ([kvb hasNoCopyPointer])
                        [retainOnCmdBuf kidoRecordSyncIn:kvb];
                }
            } else if (requireBuffers) {
                free(arr);
                return NO;
            }

            uint64_t iHandle = 0;
            id iBuf = [tg indexBuffer];
            if (iBuf) {
                if (![iBuf isKindOfClass:[KidoMTLBuffer class]]) {
                    free(arr);
                    return NO;
                }
                KidoMTLBuffer *kib = (KidoMTLBuffer *)iBuf;
                iHandle = [kib kidoHandle];
                if (retainOnCmdBuf) {
                    [retainOnCmdBuf kidoRetainObject:kib];
                    if ([kib hasNoCopyPointer])
                        [retainOnCmdBuf kidoRecordSyncIn:kib];
                }
            }

            uint64_t tHandle = 0;
            id tBuf = [tg transformationMatrixBuffer];
            if (tBuf) {
                if (![tBuf isKindOfClass:[KidoMTLBuffer class]]) {
                    free(arr);
                    return NO;
                }
                KidoMTLBuffer *ktb = (KidoMTLBuffer *)tBuf;
                tHandle = [ktb kidoHandle];
                if (retainOnCmdBuf) {
                    [retainOnCmdBuf kidoRetainObject:ktb];
                    if ([ktb hasNoCopyPointer])
                        [retainOnCmdBuf kidoRecordSyncIn:ktb];
                }
            }

            uint32_t vCount = 0;
            uint64_t vOff = (uint64_t)[tg vertexBufferOffset];
            if (vLen > vOff && stride > 0) {
                uint64_t avail = (vLen - vOff) / (uint64_t)stride;
                vCount = (avail > (uint64_t)UINT32_MAX) ? UINT32_MAX : (uint32_t)avail;
            }

            arr[i].vertex_buf_handle = vHandle;
            arr[i].vertex_buf_offset = vOff;
            arr[i].vertex_stride = (uint32_t)stride;
            arr[i].vertex_format = (uint32_t)[tg vertexFormat];
            arr[i].triangle_count = (uint32_t)triCount;
            arr[i].index_type = ([tg indexType] == MTLIndexTypeUInt16) ? 0u : 1u;
            arr[i].index_buf_handle = iHandle;
            arr[i].index_buf_offset = (uint64_t)[tg indexBufferOffset];
            arr[i].transform_buf_handle = tHandle;
            arr[i].transform_buf_offset = (uint64_t)[tg transformationMatrixBufferOffset];
            arr[i].geom_flags = ([tg opaque] ? KMTL_AS_GEOM_FLAG_OPAQUE : 0u)
                | (![tg allowDuplicateIntersectionFunctionInvocation]
                    ? KMTL_AS_GEOM_FLAG_NO_DUPLICATE_ANY_HIT : 0u);
            arr[i].vertex_count = vCount;
        }

        outDesc->kind = KMTL_AS_KIND_BOTTOM;
        outDesc->geometry_count = (uint32_t)gcount;
        *outExtra = arr;
        *outExtraLen = (size_t)gcount * sizeof(struct kmtl_accel_tri_geom);
        return YES;
    }

    if ([descriptor isKindOfClass:[MTLInstanceAccelerationStructureDescriptor class]]) {
        MTLInstanceAccelerationStructureDescriptor *idesc =
            (MTLInstanceAccelerationStructureDescriptor *)descriptor;
        NSUInteger instCount = [idesc instanceCount];
        if (instCount > KMTL_MAX_AS_INSTANCES)
            return NO;

        MTLAccelerationStructureInstanceDescriptorType dtype = [idesc instanceDescriptorType];
        if (dtype != MTLAccelerationStructureInstanceDescriptorTypeDefault &&
            dtype != MTLAccelerationStructureInstanceDescriptorTypeUserID) {
            return NO;
        }
        uint32_t minStride = (dtype == MTLAccelerationStructureInstanceDescriptorTypeUserID)
            ? (uint32_t)sizeof(MTLAccelerationStructureUserIDInstanceDescriptor)
            : (uint32_t)sizeof(MTLAccelerationStructureInstanceDescriptor);
        NSUInteger stride = [idesc instanceDescriptorStride];
        if (stride == 0)
            stride = minStride;
        if (stride < minStride || stride > (NSUInteger)UINT32_MAX)
            return NO;

        uint64_t instBufHandle = 0;
        id instBuf = [idesc instanceDescriptorBuffer];
        if (instBuf) {
            if (![instBuf isKindOfClass:[KidoMTLBuffer class]])
                return NO;
            KidoMTLBuffer *kib = (KidoMTLBuffer *)instBuf;
            instBufHandle = [kib kidoHandle];
            if (retainOnCmdBuf) {
                [retainOnCmdBuf kidoRetainObject:kib];
                if ([kib hasNoCopyPointer])
                    [retainOnCmdBuf kidoRecordSyncIn:kib];
            }
        } else if (requireBuffers && instCount > 0) {
            return NO;
        }

        NSArray *blasArr = [idesc instancedAccelerationStructures];
        NSUInteger blasCount = blasArr ? [blasArr count] : 0;
        if (blasCount > KMTL_MAX_AS_BLAS_REFS)
            return NO;

        uint64_t *blasHandles = NULL;
        size_t blasLen = 0;
        if (requireBuffers && blasCount > 0) {
            blasHandles = (uint64_t *)calloc((size_t)blasCount, sizeof(uint64_t));
            if (!blasHandles)
                return NO;
            for (NSUInteger i = 0; i < blasCount; i++) {
                id bObj = [blasArr objectAtIndex:i];
                if (![bObj isKindOfClass:[KidoMTLAccelerationStructure class]]) {
                    free(blasHandles);
                    return NO;
                }
                KidoMTLAccelerationStructure *kas = (KidoMTLAccelerationStructure *)bObj;
                blasHandles[i] = [kas kidoHandle];
                if (retainOnCmdBuf)
                    [retainOnCmdBuf kidoRetainObject:kas];
            }
            blasLen = (size_t)blasCount * sizeof(uint64_t);
        }

        outDesc->kind = KMTL_AS_KIND_TOP;
        outDesc->instance_count = (uint32_t)instCount;
        outDesc->instance_buf_handle = instBufHandle;
        outDesc->instance_buf_offset = (uint64_t)[idesc instanceDescriptorBufferOffset];
        outDesc->instance_stride = (uint32_t)stride;
        outDesc->instance_desc_type = (uint32_t)dtype;
        outDesc->blas_count = requireBuffers ? (uint32_t)blasCount : 0u;
        *outExtra = blasHandles;
        *outExtraLen = blasLen;
        return YES;
    }

    return NO;
}

/* ========================================================================= */
/* KidoMTLAccelerationStructure                                              */
/* ========================================================================= */

@implementation KidoMTLAccelerationStructure

- (instancetype)initWithDevice:(KidoMTLDevice *)device
                        handle:(uint64_t)handle
                          size:(NSUInteger)size
                    gpuAddress:(MTLGPUAddress)gpuAddress
{
    self = [super init];
    if (self) {
        _device = KRT_RETAIN(device);
        _handle = handle;
        _size = size;
        _gpuAddress = [_device kidoRegisterAccelStructHandle:handle
                                                        size:(uint64_t)size
                                               preferredAddr:gpuAddress];
        [_device adjustAllocatedSize:(int64_t)size];
    }
    return self;
}

- (void)dealloc
{
    if (_device && _handle != 0) {
        [_device kidoUnregisterAccelStructHandle:_handle addr:_gpuAddress];
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        req.opcode = KMTL_OP_DESTROY_ACCEL_STRUCT;
        req.handle = _handle;
        [_device rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        [_device adjustAllocatedSize:-(int64_t)_size];
    }
    KRT_RELEASE(_label);
    KRT_RELEASE(_device);
    KRT_SUPER_DEALLOC();
}

- (uint64_t)kidoHandle { return _handle; }
- (id<MTLDevice>)device { return _device; }
- (NSUInteger)size { return _size; }
- (NSUInteger)allocatedSize { return _size; }
- (MTLStorageMode)storageMode { return MTLStorageModePrivate; }
- (MTLCPUCacheMode)cpuCacheMode { return MTLCPUCacheModeDefaultCache; }
- (MTLHazardTrackingMode)hazardTrackingMode { return MTLHazardTrackingModeDefault; }
- (MTLResourceOptions)resourceOptions { return MTLResourceStorageModePrivate; }
- (id)heap { return nil; }
- (NSUInteger)heapOffset { return 0; }
- (MTLPurgeableState)setPurgeableState:(MTLPurgeableState)state { (void)state; return MTLPurgeableStateNonVolatile; }
- (void)makeAliasable {}
- (BOOL)isAliasable { return NO; }
- (MTLResourceID)gpuResourceID
{
    MTLResourceID rid;
    rid._impl = _handle;
    return rid;
}
- (MTLGPUAddress)gpuAddress { return _gpuAddress; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label
{
    if (_label != label) {
        KRT_RELEASE(_label);
        _label = [label copy];
    }
}

@end

/* ========================================================================= */
/* KidoMTLAccelerationStructureCommandEncoder                                */
/* ========================================================================= */

@implementation KidoMTLAccelerationStructureCommandEncoder

- (instancetype)initWithCommandBuffer:(KidoMTLCommandBuffer *)cmdBuf
{
    self = [super init];
    if (self) {
        _cmdBuf = KRT_RETAIN(cmdBuf);
        _device = KRT_RETAIN((KidoMTLDevice *)[cmdBuf device]);
        _ended = NO;
        struct kmtl_cmd_hdr hdr;
        hdr.op = KMTL_CMD_BEGIN_ACCEL_STRUCT;
        hdr.flags = 0;
        hdr.size = (uint32_t)sizeof(hdr);
        [_cmdBuf kidoAppendCommand:&hdr length:sizeof(hdr)];
    }
    return self;
}

- (void)dealloc
{
    if (!_ended)
        [self endEncoding];
    KRT_RELEASE(_label);
    KRT_RELEASE(_device);
    KRT_RELEASE(_cmdBuf);
    KRT_SUPER_DEALLOC();
}

- (id<MTLDevice>)device { return _device; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label
{
    if (_label != label) {
        KRT_RELEASE(_label);
        _label = [label copy];
    }
}

- (void)buildAccelerationStructure:(id<MTLAccelerationStructure>)accelerationStructure
                        descriptor:(MTLAccelerationStructureDescriptor *)descriptor
                     scratchBuffer:(id<MTLBuffer>)scratchBuffer
               scratchBufferOffset:(NSUInteger)scratchBufferOffset
{
    if (_ended || !accelerationStructure || !descriptor || !scratchBuffer)
        return;
    if (![accelerationStructure isKindOfClass:[KidoMTLAccelerationStructure class]] ||
        ![scratchBuffer isKindOfClass:[KidoMTLBuffer class]])
        return;

    KidoMTLAccelerationStructure *dstAS = (KidoMTLAccelerationStructure *)accelerationStructure;
    KidoMTLBuffer *scratchBuf = (KidoMTLBuffer *)scratchBuffer;
    if (scratchBufferOffset > [scratchBuf length])
        return;

    struct kmtl_cmd_build_accel_struct cmd;
    memset(&cmd, 0, sizeof(cmd));
    void *extra = NULL;
    size_t extraLen = 0;
    if (!KidoSerializeAccelBuildDescriptor(descriptor, YES, _cmdBuf, &cmd.desc, &extra, &extraLen))
        return;

    size_t totalSize = KidoAlign8(sizeof(cmd) + extraLen);
    if (totalSize > UINT32_MAX || totalSize > KMTL_MAX_CMD_PAYLOAD) {
        free(extra);
        return;
    }

    [_cmdBuf kidoRetainObject:dstAS];
    [_cmdBuf kidoRetainObject:scratchBuf];

    cmd.hdr.op = KMTL_CMD_BUILD_ACCEL_STRUCT;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)totalSize;
    cmd.dst_as_handle = [dstAS kidoHandle];
    cmd.scratch_buf_handle = [scratchBuf kidoHandle];
    cmd.scratch_buf_offset = (uint64_t)scratchBufferOffset;
    [_cmdBuf kidoAppendCommand:&cmd headerLen:sizeof(cmd) extra:extra extraLen:extraLen];
    free(extra);
}

- (void)refitAccelerationStructure:(id<MTLAccelerationStructure>)sourceAccelerationStructure
                        descriptor:(MTLAccelerationStructureDescriptor *)descriptor
                       destination:(id<MTLAccelerationStructure>)destinationAccelerationStructure
                     scratchBuffer:(id<MTLBuffer>)scratchBuffer
               scratchBufferOffset:(NSUInteger)scratchBufferOffset
{
    id<MTLAccelerationStructure> target = destinationAccelerationStructure ?: sourceAccelerationStructure;
    [self buildAccelerationStructure:target
                          descriptor:descriptor
                       scratchBuffer:scratchBuffer
                 scratchBufferOffset:scratchBufferOffset];
}

- (void)refitAccelerationStructure:(id<MTLAccelerationStructure>)sourceAccelerationStructure
                        descriptor:(MTLAccelerationStructureDescriptor *)descriptor
                       destination:(id<MTLAccelerationStructure>)destinationAccelerationStructure
                     scratchBuffer:(id<MTLBuffer>)scratchBuffer
               scratchBufferOffset:(NSUInteger)scratchBufferOffset
                           options:(MTLAccelerationStructureRefitOptions)options
{
    (void)options;
    [self refitAccelerationStructure:sourceAccelerationStructure
                          descriptor:descriptor
                         destination:destinationAccelerationStructure
                       scratchBuffer:scratchBuffer
                 scratchBufferOffset:scratchBufferOffset];
}

- (void)copyAccelerationStructure:(id<MTLAccelerationStructure>)sourceAccelerationStructure
          toAccelerationStructure:(id<MTLAccelerationStructure>)destinationAccelerationStructure
{
    (void)sourceAccelerationStructure;
    (void)destinationAccelerationStructure;
}

- (void)useResource:(id)resource usage:(MTLResourceUsage)usage
{
    (void)usage;
    if (!_ended && resource)
        [_cmdBuf kidoRetainObject:resource];
}

- (void)useResources:(const id *)resources count:(NSUInteger)count usage:(MTLResourceUsage)usage
{
    (void)usage;
    if (_ended || !resources)
        return;
    for (NSUInteger i = 0; i < count; i++) {
        if (resources[i])
            [_cmdBuf kidoRetainObject:resources[i]];
    }
}

- (void)updateFence:(id)fence { (void)fence; }
- (void)waitForFence:(id)fence { (void)fence; }
- (void)barrierAfterQueueStages:(MTLStages)afterQueueStages beforeStages:(MTLStages)beforeStages
{
    (void)afterQueueStages;
    (void)beforeStages;
}
- (void)insertDebugSignpost:(NSString *)string { (void)string; }
- (void)pushDebugGroup:(NSString *)string { (void)string; }
- (void)popDebugGroup {}

- (void)endEncoding
{
    if (_ended)
        return;
    _ended = YES;
    struct kmtl_cmd_hdr hdr;
    hdr.op = KMTL_CMD_END_ENCODER;
    hdr.flags = 0;
    hdr.size = (uint32_t)sizeof(hdr);
    [_cmdBuf kidoAppendCommand:&hdr length:sizeof(hdr)];
}

@end

/* ========================================================================= */
/* Device, CommandBuffer, and ComputeEncoder Raytracing Categories           */
/* ========================================================================= */

@implementation KidoMTLDevice (Raytracing)

- (MTLAccelerationStructureSizes)accelerationStructureSizesWithDescriptor:
    (MTLAccelerationStructureDescriptor *)descriptor
{
    MTLAccelerationStructureSizes zero = { 0, 0, 0 };
    if (![self supportsRaytracing] || !descriptor)
        return zero;

    struct kmtl_accel_build_desc desc;
    void *extra = NULL;
    size_t extraLen = 0;
    if (!KidoSerializeAccelBuildDescriptor(descriptor, NO, nil, &desc, &extra, &extraLen))
        return zero;

    size_t payloadLen = sizeof(desc) + extraLen;
    if (payloadLen > KMTL_MAX_IN_PAYLOAD) {
        free(extra);
        return zero;
    }

    uint8_t *payload = (uint8_t *)malloc(payloadLen);
    if (!payload) {
        free(extra);
        return zero;
    }
    memcpy(payload, &desc, sizeof(desc));
    if (extraLen > 0)
        memcpy(payload + sizeof(desc), extra, extraLen);
    free(extra);

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    struct kmtl_accel_sizes outSizes;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    memset(&outSizes, 0, sizeof(outSizes));
    req.opcode = KMTL_OP_GET_ACCEL_BUILD_SIZES;

    kern_return_t kr = [self rpc:&req
                           inBuf:payload
                           inLen:(uint32_t)payloadLen
                            resp:&resp
                          outBuf:&outSizes
                          outCap:(uint32_t)sizeof(outSizes)];
    free(payload);

    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.extra_len < sizeof(outSizes))
        return zero;

    MTLAccelerationStructureSizes res;
    res.accelerationStructureSize = (unsigned long)outSizes.acceleration_structure_size;
    res.buildScratchBufferSize = (unsigned long)outSizes.build_scratch_size;
    res.refitScratchBufferSize = (unsigned long)outSizes.refit_scratch_size;
    return res;
}

- (id<MTLAccelerationStructure>)newAccelerationStructureWithSize:(NSUInteger)size
{
    if (![self supportsRaytracing] || size == 0)
        return nil;

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_ACCEL_STRUCT;
    req.arg0 = (uint64_t)size;
    req.arg1 = KMTL_AS_KIND_GENERIC;

    kern_return_t kr = [self rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0)
        return nil;

    NSUInteger allocSize = (resp.arg1 > 0) ? (NSUInteger)resp.arg1 : size;
    return [[KidoMTLAccelerationStructure alloc] initWithDevice:self
                                                         handle:resp.handle
                                                           size:allocSize
                                                     gpuAddress:(MTLGPUAddress)resp.arg0];
}

- (id<MTLAccelerationStructure>)newAccelerationStructureWithDescriptor:
    (MTLAccelerationStructureDescriptor *)descriptor
{
    MTLAccelerationStructureSizes sizes = [self accelerationStructureSizesWithDescriptor:descriptor];
    if (sizes.accelerationStructureSize == 0)
        return nil;
    return [self newAccelerationStructureWithSize:(NSUInteger)sizes.accelerationStructureSize];
}

@end

@implementation KidoMTLCommandBuffer (Raytracing)

- (id<MTLAccelerationStructureCommandEncoder>)accelerationStructureCommandEncoder
{
    if (![_device supportsRaytracing])
        return nil;
    if (_status != MTLCommandBufferStatusNotEnqueued)
        return nil;
    KidoMTLAccelerationStructureCommandEncoder *enc =
        [[KidoMTLAccelerationStructureCommandEncoder alloc] initWithCommandBuffer:self];
    return KRT_AUTORELEASE(enc);
}

@end

@implementation KidoMTLComputeCommandEncoder (Raytracing)

- (void)setAccelerationStructure:(id<MTLAccelerationStructure>)accelerationStructure
                   atBufferIndex:(NSUInteger)bufferIndex
{
    if (_ended || bufferIndex >= KMTL_MAX_BUFFER_SLOTS)
        return;
    uint64_t handle = 0;
    if (accelerationStructure) {
        if (![accelerationStructure isKindOfClass:[KidoMTLAccelerationStructure class]])
            return;
        KidoMTLAccelerationStructure *kas = (KidoMTLAccelerationStructure *)accelerationStructure;
        [_cmdBuf kidoRetainObject:kas];
        handle = [kas kidoHandle];
    }
    struct kmtl_cmd_set_accel_struct cmd;
    cmd.hdr.op = KMTL_CMD_SET_COMPUTE_ACCEL_STRUCT;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)bufferIndex;
    cmd.reserved = 0;
    cmd.as_handle = handle;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

@end
