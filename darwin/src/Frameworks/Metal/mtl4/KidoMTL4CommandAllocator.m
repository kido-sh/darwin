/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoMTL4Internal.h"
#include <stdlib.h>
#include <string.h>

enum {
    kMTL4ArenaInitCap    = 16384u,
    kMTL4RetainInitCap   = 32u,
    kMTL4MaxRetainedObjs = 65536u,
};

@implementation KidoMTL4CommandAllocator

- (instancetype)initWithDevice:(KidoMTLDevice *)device
                    descriptor:(MTL4CommandAllocatorDescriptor *)descriptor
{
    self = [super init];
    if (self) {
        _device = KMTL4_RETAIN(device);
        _label = [descriptor.label copy];
        _buf = (uint8_t *)malloc(kMTL4ArenaInitCap);
        if (!_buf) {
            KMTL4_RELEASE(self);
            return nil;
        }
        _used = 0;
        _cap = kMTL4ArenaInitCap;
        _retained = NULL;
        _retCount = 0;
        _retCap = 0;
        _epoch = 1;
        _activeCmdBuf = nil;
        pthread_mutex_init(&_lock, NULL);
    }
    return self;
}

- (void)kidoReleaseRetainedLocked
{
    for (size_t i = 0; i < _retCount; i++) {
        KMTL4_RELEASE(_retained[i]);
        _retained[i] = nil;
    }
    _retCount = 0;
}

- (void)dealloc
{
    pthread_mutex_lock(&_lock);
    [self kidoReleaseRetainedLocked];
    free(_retained);
    _retained = NULL;
    _retCap = 0;
    free(_buf);
    _buf = NULL;
    _used = 0;
    _cap = 0;
    _activeCmdBuf = nil;
    pthread_mutex_unlock(&_lock);
    pthread_mutex_destroy(&_lock);
    KMTL4_RELEASE(_label);
    KMTL4_RELEASE(_device);
    KMTL4_SUPER_DEALLOC();
}

- (id<MTLDevice>)device { return _device; }
- (NSString *)label { return _label; }

- (uint64_t)allocatedSize
{
    pthread_mutex_lock(&_lock);
    uint64_t sz = (uint64_t)_cap;
    pthread_mutex_unlock(&_lock);
    return sz;
}

- (uint64_t)kidoEpoch
{
    pthread_mutex_lock(&_lock);
    uint64_t ep = _epoch;
    pthread_mutex_unlock(&_lock);
    return ep;
}

- (void)reset
{
    pthread_mutex_lock(&_lock);
    /* Fail closed if a command buffer is still actively encoding into this arena. */
    if (_activeCmdBuf != nil) {
        pthread_mutex_unlock(&_lock);
        return;
    }
    [self kidoReleaseRetainedLocked];
    _used = 0;
    _epoch++;
    pthread_mutex_unlock(&_lock);
}

- (BOOL)kidoAttachCommandBuffer:(KidoMTL4CommandBuffer *)cb
                  outSliceStart:(size_t *)outStart
                       outEpoch:(uint64_t *)outEpoch
{
    if (!cb)
        return NO;
    pthread_mutex_lock(&_lock);
    if (_activeCmdBuf != nil) {
        pthread_mutex_unlock(&_lock);
        return NO;
    }
    _activeCmdBuf = cb;
    if (outStart)
        *outStart = _used;
    if (outEpoch)
        *outEpoch = _epoch;
    pthread_mutex_unlock(&_lock);
    return YES;
}

- (void)kidoDetachCommandBuffer:(KidoMTL4CommandBuffer *)cb outSliceEnd:(size_t *)outEnd
{
    pthread_mutex_lock(&_lock);
    if (_activeCmdBuf == cb) {
        if (outEnd)
            *outEnd = _used;
        _activeCmdBuf = nil;
    } else if (outEnd) {
        *outEnd = 0;
    }
    pthread_mutex_unlock(&_lock);
}

static BOOL
KidoMTL4ArenaEnsure(KidoMTL4CommandAllocator *alloc, size_t addLen)
{
    if (addLen > KMTL_MAX_CMD_PAYLOAD || alloc->_used > KMTL_MAX_CMD_PAYLOAD - addLen)
        return NO;
    size_t needed = alloc->_used + addLen;
    if (__builtin_expect(needed <= alloc->_cap, 1))
        return YES;

    size_t newCap = alloc->_cap ? alloc->_cap : kMTL4ArenaInitCap;
    while (newCap < needed) {
        if (newCap >= KMTL_MAX_CMD_PAYLOAD) {
            newCap = KMTL_MAX_CMD_PAYLOAD;
            break;
        }
        if (newCap > KMTL_MAX_CMD_PAYLOAD / 2u)
            newCap = KMTL_MAX_CMD_PAYLOAD;
        else
            newCap *= 2u;
    }
    if (newCap < needed)
        return NO;

    uint8_t *nb = (uint8_t *)realloc(alloc->_buf, newCap);
    if (!nb)
        return NO;
    alloc->_buf = nb;
    alloc->_cap = newCap;
    return YES;
}

BOOL
KidoMTL4AllocatorAppendBytes(KidoMTL4CommandAllocator *alloc, const void *bytes, size_t len)
{
    if (!alloc)
        return NO;
    if (!bytes || len == 0)
        return YES;
    if (!KidoMTL4ArenaEnsure(alloc, len))
        return NO;
    memcpy(alloc->_buf + alloc->_used, bytes, len);
    alloc->_used += len;
    return YES;
}

BOOL
KidoMTL4AllocatorAppendCommand(KidoMTL4CommandAllocator *alloc,
                               const void *hdr, size_t hdrLen,
                               const void *extra, size_t extraLen)
{
    if (!alloc || !hdr || hdrLen == 0)
        return NO;
    if (extraLen > KMTL_MAX_CMD_PAYLOAD || hdrLen > KMTL_MAX_CMD_PAYLOAD - extraLen)
        return NO;
    size_t total = hdrLen + extraLen;
    size_t padded = KidoAlign8(total);
    if (padded < total || !KidoMTL4ArenaEnsure(alloc, padded))
        return NO;
    memcpy(alloc->_buf + alloc->_used, hdr, hdrLen);
    if (extra && extraLen > 0)
        memcpy(alloc->_buf + alloc->_used + hdrLen, extra, extraLen);
    if (padded > total)
        memset(alloc->_buf + alloc->_used + total, 0, padded - total);
    alloc->_used += padded;
    return YES;
}

- (BOOL)kidoAppendBytes:(const void *)bytes length:(size_t)len
{
    return KidoMTL4AllocatorAppendBytes(self, bytes, len);
}

- (BOOL)kidoAppendCommand:(const void *)hdr
                headerLen:(size_t)hdrLen
                    extra:(const void *)extra
                 extraLen:(size_t)extraLen
{
    return KidoMTL4AllocatorAppendCommand(self, hdr, hdrLen, extra, extraLen);
}

- (void)kidoRetainObject:(id)obj
{
    if (!obj)
        return;
    /* Fast dedup against the tail entry to avoid redundant retains in tight draw/dispatch loops. */
    if (_retCount > 0 && _retained[_retCount - 1] == obj)
        return;
    if (_retCount >= kMTL4MaxRetainedObjs)
        return;
    if (_retCount == _retCap) {
        size_t nc = _retCap ? (_retCap * 2u) : kMTL4RetainInitCap;
        if (nc > kMTL4MaxRetainedObjs)
            nc = kMTL4MaxRetainedObjs;
        if (nc <= _retCap || nc > (SIZE_MAX / sizeof(id)))
            return;
        id KMTL4_STRONG *nr = (id KMTL4_STRONG *)calloc(nc, sizeof(id));
        if (!nr)
            return;
        for (size_t i = 0; i < _retCount; i++) {
            nr[i] = _retained[i];
            _retained[i] = nil;
        }
        free(_retained);
        _retained = nr;
        _retCap = nc;
    }
    _retained[_retCount++] = KMTL4_RETAIN(obj);
}

- (const uint8_t *)kidoBytesAtOffset:(size_t)offset
                              length:(size_t)len
                       expectedEpoch:(uint64_t)epoch
{
    pthread_mutex_lock(&_lock);
    if (_epoch != epoch || !_buf || offset > _used || len > _used - offset) {
        pthread_mutex_unlock(&_lock);
        return NULL;
    }
    const uint8_t *ptr = _buf + offset;
    pthread_mutex_unlock(&_lock);
    return ptr;
}

@end
