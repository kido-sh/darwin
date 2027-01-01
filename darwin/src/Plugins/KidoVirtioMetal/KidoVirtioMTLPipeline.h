/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#pragma once

#import "KidoVirtioMTLDevice.h"

@interface KidoVirtioMTLComputePipelineState : NSObject {
@public
    KidoVirtioMTLDevice *_device;
    uint64_t _handle;
    NSUInteger _maxTotalThreadsPerThreadgroup;
    NSUInteger _threadExecutionWidth;
    NSUInteger _staticThreadgroupMemoryLength;
    NSString *_label;
}
- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
                        handle:(uint64_t)handle
                    maxThreads:(NSUInteger)maxThreads
                     execWidth:(NSUInteger)execWidth
                   staticTgMem:(NSUInteger)staticTgMem;
- (uint64_t)kidoHandle;
- (id)device;
- (NSUInteger)maxTotalThreadsPerThreadgroup;
- (NSUInteger)threadExecutionWidth;
- (NSUInteger)staticThreadgroupMemoryLength;
- (NSUInteger)imageblockMemoryLengthForDimensions:(MTLSize)dims;
- (BOOL)supportIndirectCommandBuffers;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
@end

@interface KidoVirtioMTLRenderPipelineState : NSObject {
@public
    KidoVirtioMTLDevice *_device;
    uint64_t _handle;
    NSString *_label;
}
- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device handle:(uint64_t)handle;
- (uint64_t)kidoHandle;
- (id)device;
- (NSUInteger)maxTotalThreadsPerThreadgroup;
- (BOOL)threadgroupSizeMatchesTileSize;
- (BOOL)supportIndirectCommandBuffers;
- (NSUInteger)imageblockSampleLength;
- (NSUInteger)imageblockMemoryLengthForDimensions:(MTLSize)dims;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
@end

@interface KidoVirtioMTLDevice (KidoVirtioMTLPipeline)
- (id)newComputePipelineStateWithFunction:(id)computeFunction error:(NSError **)error;
- (id)newComputePipelineStateWithFunction:(id)computeFunction
                                  options:(NSUInteger)options
                               reflection:(id *)reflection
                                    error:(NSError **)error;
- (void)newComputePipelineStateWithFunction:(id)computeFunction
                          completionHandler:(void (^)(id, NSError *))completionHandler;
- (void)newComputePipelineStateWithFunction:(id)computeFunction
                                    options:(NSUInteger)options
                          completionHandler:(void (^)(id, id, NSError *))completionHandler;
- (id)newComputePipelineStateWithDescriptor:(id)descriptor error:(NSError **)error;
- (id)newComputePipelineStateWithDescriptor:(id)descriptor
                                    options:(NSUInteger)options
                                 reflection:(id *)reflection
                                      error:(NSError **)error;
- (void)newComputePipelineStateWithDescriptor:(id)descriptor
                            completionHandler:(void (^)(id, NSError *))completionHandler;
- (void)newComputePipelineStateWithDescriptor:(id)descriptor
                                      options:(NSUInteger)options
                            completionHandler:(void (^)(id, id, NSError *))completionHandler;
- (id)newRenderPipelineStateWithDescriptor:(id)descriptor error:(NSError **)error;
- (id)newRenderPipelineStateWithDescriptor:(id)descriptor
                                   options:(NSUInteger)options
                                reflection:(id *)reflection
                                     error:(NSError **)error;
- (void)newRenderPipelineStateWithDescriptor:(id)descriptor
                           completionHandler:(void (^)(id, NSError *))completionHandler;
- (void)newRenderPipelineStateWithDescriptor:(id)descriptor
                                     options:(NSUInteger)options
                           completionHandler:(void (^)(id, id, NSError *))completionHandler;
@end
