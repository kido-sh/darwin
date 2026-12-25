/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 The kido authors
 *
 * Clean-room public Metal.framework MTLResidencySet header.
 */

#ifndef _KIDO_MTL_RESIDENCY_SET_H_
#define _KIDO_MTL_RESIDENCY_SET_H_

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#include <stdint.h>

@protocol MTLDevice;
@protocol MTLAllocation;

@interface MTLResidencySetDescriptor : NSObject <NSCopying>
@property (nonatomic, copy) NSString *label;
@property (nonatomic) NSUInteger initialCapacity;
@end

@protocol MTLResidencySet <NSObject>
@property (readonly) id<MTLDevice> device;
@property (readonly) NSString *label;
@property (readonly) uint64_t allocatedSize;
@property (readonly, copy) NSArray<id<MTLAllocation>> *allAllocations;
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

#endif /* __OBJC__ */
#endif /* _KIDO_MTL_RESIDENCY_SET_H_ */
