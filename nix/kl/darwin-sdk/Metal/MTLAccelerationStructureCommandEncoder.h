/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 The kido authors
 *
 * Clean-room Metal.framework acceleration structure command encoder protocol.
 */
#ifndef _KIDO_MTL_ACCELERATION_STRUCTURE_COMMAND_ENCODER_H_
#define _KIDO_MTL_ACCELERATION_STRUCTURE_COMMAND_ENCODER_H_

#ifdef __OBJC__
#import <Metal/MTLAccelerationStructure.h>

@protocol MTLCommandEncoder;
@protocol MTLBuffer;
@protocol MTLFence;
@protocol MTLResource;

typedef NS_OPTIONS(NSUInteger, MTLAccelerationStructureRefitOptions) {
    MTLAccelerationStructureRefitOptionVertexData        = (1UL << 0),
    MTLAccelerationStructureRefitOptionPerPrimitiveData  = (1UL << 1),
};

@protocol MTLAccelerationStructureCommandEncoder <MTLCommandEncoder>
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
- (void)useResource:(id<MTLResource>)resource usage:(MTLResourceUsage)usage;
- (void)useResources:(const id<MTLResource> *)resources count:(NSUInteger)count usage:(MTLResourceUsage)usage;
- (void)updateFence:(id<MTLFence>)fence;
- (void)waitForFence:(id<MTLFence>)fence;
@end

#endif /* __OBJC__ */

#endif /* _KIDO_MTL_ACCELERATION_STRUCTURE_COMMAND_ENCODER_H_ */
