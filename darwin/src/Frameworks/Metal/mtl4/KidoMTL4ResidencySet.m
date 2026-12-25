/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoMTL4Internal.h"

@implementation KidoMTLResidencySet

- (instancetype)initWithDevice:(KidoMTLDevice *)device descriptor:(MTLResidencySetDescriptor *)desc
{
    self = [super init];
    if (self) {
        _device = KMTL4_RETAIN(device);
        _label = [desc.label copy];
        NSUInteger cap = desc ? desc.initialCapacity : 0;
        if (cap > 65536u)
            cap = 65536u;
        _pendingAllocations = cap > 0
            ? [[NSMutableArray alloc] initWithCapacity:cap]
            : [[NSMutableArray alloc] init];
        _committedAllocations = [[NSMutableArray alloc] init];
        _committedAllocatedSize = 0;
        _resident = NO;
        pthread_mutex_init(&_lock, NULL);
    }
    return self;
}

- (void)dealloc
{
    pthread_mutex_destroy(&_lock);
    KMTL4_RELEASE(_pendingAllocations);
    KMTL4_RELEASE(_committedAllocations);
    KMTL4_RELEASE(_label);
    KMTL4_RELEASE(_device);
    KMTL4_SUPER_DEALLOC();
}

- (id)device { return _device; }
- (NSString *)label { return _label; }

- (uint64_t)allocatedSize
{
    pthread_mutex_lock(&_lock);
    uint64_t sz = _committedAllocatedSize;
    pthread_mutex_unlock(&_lock);
    return sz;
}

- (NSUInteger)allocationCount
{
    pthread_mutex_lock(&_lock);
    NSUInteger n = [_pendingAllocations count];
    pthread_mutex_unlock(&_lock);
    return n;
}

- (NSArray *)allAllocations
{
    pthread_mutex_lock(&_lock);
    NSArray *copy = [_pendingAllocations copy];
    pthread_mutex_unlock(&_lock);
    return KMTL4_AUTORELEASE(copy);
}

- (BOOL)containsAllocation:(id<MTLAllocation>)allocation
{
    if (!allocation)
        return NO;
    pthread_mutex_lock(&_lock);
    BOOL found = [_pendingAllocations containsObject:allocation];
    pthread_mutex_unlock(&_lock);
    return found;
}

- (void)addAllocation:(id<MTLAllocation>)allocation
{
    if (!allocation)
        return;
    pthread_mutex_lock(&_lock);
    if (![_pendingAllocations containsObject:allocation])
        [_pendingAllocations addObject:allocation];
    pthread_mutex_unlock(&_lock);
}

- (void)addAllocations:(const id<MTLAllocation> *)allocations count:(NSUInteger)count
{
    if (!allocations || count == 0)
        return;
    pthread_mutex_lock(&_lock);
    for (NSUInteger i = 0; i < count; i++) {
        id alloc = allocations[i];
        if (alloc && ![_pendingAllocations containsObject:alloc])
            [_pendingAllocations addObject:alloc];
    }
    pthread_mutex_unlock(&_lock);
}

- (void)removeAllocation:(id<MTLAllocation>)allocation
{
    if (!allocation)
        return;
    pthread_mutex_lock(&_lock);
    [_pendingAllocations removeObject:allocation];
    pthread_mutex_unlock(&_lock);
}

- (void)removeAllocations:(const id<MTLAllocation> *)allocations count:(NSUInteger)count
{
    if (!allocations || count == 0)
        return;
    pthread_mutex_lock(&_lock);
    for (NSUInteger i = 0; i < count; i++) {
        if (allocations[i])
            [_pendingAllocations removeObject:allocations[i]];
    }
    pthread_mutex_unlock(&_lock);
}

- (void)removeAllAllocations
{
    pthread_mutex_lock(&_lock);
    [_pendingAllocations removeAllObjects];
    pthread_mutex_unlock(&_lock);
}

- (void)commit
{
    pthread_mutex_lock(&_lock);
    [_committedAllocations setArray:_pendingAllocations];
    uint64_t total = 0;
    NSUInteger n = [_committedAllocations count];
    for (NSUInteger i = 0; i < n; i++) {
        id alloc = [_committedAllocations objectAtIndex:i];
        if ([alloc respondsToSelector:@selector(allocatedSize)]) {
            uint64_t sz = (uint64_t)[alloc allocatedSize];
            if (sz > UINT64_MAX - total) {
                total = UINT64_MAX;
                break;
            }
            total += sz;
        }
    }
    _committedAllocatedSize = total;
    pthread_mutex_unlock(&_lock);
}

- (void)requestResidency
{
    pthread_mutex_lock(&_lock);
    _resident = YES;
    pthread_mutex_unlock(&_lock);
}

- (void)endResidency
{
    pthread_mutex_lock(&_lock);
    _resident = NO;
    pthread_mutex_unlock(&_lock);
}

- (BOOL)kidoIsResident
{
    pthread_mutex_lock(&_lock);
    BOOL r = _resident;
    pthread_mutex_unlock(&_lock);
    return r;
}

- (NSArray *)kidoCopyCommittedAllocations
{
    pthread_mutex_lock(&_lock);
    NSArray *copy = [_committedAllocations copy];
    pthread_mutex_unlock(&_lock);
    return copy;
}

@end
