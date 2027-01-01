/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMTLResources.h"
#import "KidoVirtioMTLDevice.h"
#import "KidoVirtioMTLTexture.h"
#include <stdlib.h>
#include <string.h>

extern void *kvm_objc_initWeak(void **location, void *val) __asm__("_objc_initWeak");
extern void *kvm_objc_loadWeakRetained(void **location) __asm__("_objc_loadWeakRetained");
extern void kvm_objc_destroyWeak(void **location) __asm__("_objc_destroyWeak");

static inline void
KvmReleaseRetainedVoidPtr(void *ptr)
{
    if (!ptr)
        return;
#if __has_feature(objc_arc)
    id obj = (__bridge_transfer id)ptr;
    (void)obj;
#else
    [(id)ptr release];
#endif
}

@interface NSObject (KidoVirtioMTLHeapDescriptorSPI)
- (NSUInteger)size;
- (NSUInteger)type;
- (NSUInteger)storageMode;
- (NSUInteger)cpuCacheMode;
- (NSUInteger)hazardTrackingMode;
@end

/* --- KidoVirtioMTLHeap --- */

enum {
    KVM_HEAP_TYPE_AUTOMATIC = 0u,
    KVM_HEAP_TYPE_PLACEMENT = 1u,
};

static BOOL
KvmAlignUpUInt(NSUInteger val, NSUInteger align, NSUInteger *out)
{
    if (align <= 1u) {
        *out = val;
        return YES;
    }
    NSUInteger rem = val % align;
    if (rem == 0u) {
        *out = val;
        return YES;
    }
    NSUInteger add = align - rem;
    if (val > NSUIntegerMax - add)
        return NO;
    *out = val + add;
    return YES;
}

static int
KvmCompareHeapRange(const void *a, const void *b)
{
    const KvmHeapRange *ra = (const KvmHeapRange *)a;
    const KvmHeapRange *rb = (const KvmHeapRange *)b;
    if (ra->offset < rb->offset) return -1;
    if (ra->offset > rb->offset) return 1;
    if (ra->size < rb->size) return -1;
    if (ra->size > rb->size) return 1;
    return 0;
}

@implementation KidoVirtioMTLHeap

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device descriptor:(id)descriptor
{
    self = [super init];
    if (!self)
        return nil;

    pthread_mutex_init(&_lock, NULL);
    pthread_mutex_init(&_liveTexLock, NULL);
    _liveTexSlabs = NULL;
    _size = 64UL * 1024UL * 1024UL;
    _usedSize = 0u;
    _storageMode = MTLStorageModePrivate;
    _cpuCacheMode = 0u;
    _hazardTrackingMode = 0u;
    _type = KVM_HEAP_TYPE_AUTOMATIC;
    _purgeableState = 2u; /* MTLPurgeableStateNonVolatile */
    _backingBuffer = nil;
    _freeRanges = NULL;
    _freeCount = 0u;
    _freeCap = 0u;
    _placedRanges = NULL;
    _placedCount = 0u;
    _placedCap = 0u;
    _placementStatsDirty = NO;

    if (!device) {
        KVM_RELEASE(self);
        return nil;
    }
    _device = KVM_RETAIN(device);

    if (descriptor) {
        if ([descriptor respondsToSelector:@selector(size)]) {
            NSUInteger s = ((NSUInteger (*)(id, SEL))objc_msgSend)(descriptor, @selector(size));
            if (s == 0u) {
                KVM_RELEASE(self);
                return nil;
            }
            _size = s;
        }
        if ([descriptor respondsToSelector:@selector(storageMode)])
            _storageMode = ((NSUInteger (*)(id, SEL))objc_msgSend)(descriptor, @selector(storageMode));
        if ([descriptor respondsToSelector:@selector(cpuCacheMode)])
            _cpuCacheMode = ((NSUInteger (*)(id, SEL))objc_msgSend)(descriptor, @selector(cpuCacheMode));
        if ([descriptor respondsToSelector:@selector(hazardTrackingMode)])
            _hazardTrackingMode = ((NSUInteger (*)(id, SEL))objc_msgSend)(descriptor, @selector(hazardTrackingMode));
        if ([descriptor respondsToSelector:@selector(type)])
            _type = ((NSUInteger (*)(id, SEL))objc_msgSend)(descriptor, @selector(type));
    }

    NSUInteger backingOpts = (_cpuCacheMode & 0x0Fu) |
                             ((_storageMode & 0x0Fu) << 4) |
                             ((_hazardTrackingMode & 0x03u) << 8);
    _backingBuffer = [_device newBufferWithLength:_size options:backingOpts];
    if (!_backingBuffer) {
        KVM_RELEASE(self);
        return nil;
    }

    _freeCap = 8u;
    _freeRanges = (KvmHeapRange *)malloc(_freeCap * sizeof(KvmHeapRange));
    if (!_freeRanges) {
        KVM_RELEASE(self);
        return nil;
    }
    _freeRanges[0].offset = 0u;
    _freeRanges[0].size = _size;
    _freeCount = 1u;
    return self;
}

- (void)dealloc
{
    free(_freeRanges);
    _freeRanges = NULL;
    free(_placedRanges);
    _placedRanges = NULL;
    KvmWeakTexSlab *slab = _liveTexSlabs;
    _liveTexSlabs = NULL;
    while (slab) {
        KvmWeakTexSlab *next = slab->next;
        uint64_t mask = slab->occupiedMask;
        while (mask != 0ULL) {
            unsigned idx = (unsigned)__builtin_ctzll(mask);
            mask &= (mask - 1ULL);
            kvm_objc_destroyWeak(&slab->slots[idx].weakPtr);
        }
        free(slab);
        slab = next;
    }
    pthread_mutex_destroy(&_liveTexLock);
    pthread_mutex_destroy(&_lock);
    KVM_RELEASE(_backingBuffer);
    _backingBuffer = nil;
    KVM_RELEASE(_label);
    _label = nil;
    KVM_RELEASE(_device);
    _device = nil;
    KVM_SUPER_DEALLOC();
}

- (BOOL)kidoEnsureFreeCapacityLocked:(size_t)needed
{
    if (needed <= _freeCap)
        return YES;
    size_t ncap = _freeCap ? (_freeCap * 2u) : 8u;
    while (ncap < needed)
        ncap *= 2u;
    KvmHeapRange *grown = (KvmHeapRange *)realloc(_freeRanges, ncap * sizeof(KvmHeapRange));
    if (!grown)
        return NO;
    _freeRanges = grown;
    _freeCap = ncap;
    return YES;
}

- (BOOL)kidoEnsurePlacedCapacityLocked:(size_t)needed
{
    if (needed <= _placedCap)
        return YES;
    size_t ncap = _placedCap ? (_placedCap * 2u) : 8u;
    while (ncap < needed)
        ncap *= 2u;
    KvmHeapRange *grown = (KvmHeapRange *)realloc(_placedRanges, ncap * sizeof(KvmHeapRange));
    if (!grown)
        return NO;
    _placedRanges = grown;
    _placedCap = ncap;
    return YES;
}

- (void)kidoEnsurePlacementStatsLocked
{
    if (!_placementStatsDirty)
        return;

    if (_placedCount == 0u) {
        _usedSize = 0u;
        _placementStatsDirty = NO;
        return;
    }

    if (_placedCount > 1u)
        qsort(_placedRanges, _placedCount, sizeof(KvmHeapRange), KvmCompareHeapRange);

    NSUInteger used = 0u;
    size_t i = 0u;
    while (i < _placedCount) {
        NSUInteger segStart = _placedRanges[i].offset;
        NSUInteger segEnd = segStart + _placedRanges[i].size;
        i++;
        while (i < _placedCount && _placedRanges[i].offset <= segEnd) {
            NSUInteger candEnd = _placedRanges[i].offset + _placedRanges[i].size;
            if (candEnd > segEnd)
                segEnd = candEnd;
            i++;
        }
        used += (segEnd - segStart);
    }

    _usedSize = used;
    _placementStatsDirty = NO;
}

- (NSUInteger)kidoPlacementMaxAvailableLocked:(NSUInteger)alignment
{
    [self kidoEnsurePlacementStatsLocked];

    if (_placedCount == 0u) {
        NSUInteger aligned = 0u;
        if (KvmAlignUpUInt(0u, alignment, &aligned) && aligned < _size)
            return _size - aligned;
        return 0u;
    }

    NSUInteger maxAvail = 0u;
    NSUInteger cursor = 0u;
    size_t i = 0u;
    while (i < _placedCount) {
        NSUInteger segStart = _placedRanges[i].offset;
        NSUInteger segEnd = segStart + _placedRanges[i].size;
        i++;
        while (i < _placedCount && _placedRanges[i].offset <= segEnd) {
            NSUInteger candEnd = _placedRanges[i].offset + _placedRanges[i].size;
            if (candEnd > segEnd)
                segEnd = candEnd;
            i++;
        }
        if (segStart > cursor) {
            NSUInteger aligned = 0u;
            if (KvmAlignUpUInt(cursor, alignment, &aligned) && aligned < segStart) {
                NSUInteger gap = segStart - aligned;
                if (gap > maxAvail)
                    maxAvail = gap;
            }
        }
        if (segEnd > cursor)
            cursor = segEnd;
    }
    if (_size > cursor) {
        NSUInteger aligned = 0u;
        if (KvmAlignUpUInt(cursor, alignment, &aligned) && aligned < _size) {
            NSUInteger gap = _size - aligned;
            if (gap > maxAvail)
                maxAvail = gap;
        }
    }
    return maxAvail;
}

- (BOOL)kidoAllocAutoSize:(NSUInteger)allocSize alignment:(NSUInteger)alignment outOffset:(NSUInteger *)outOffset
{
    if (allocSize == 0u || allocSize > _size || !outOffset)
        return NO;

    pthread_mutex_lock(&_lock);
    for (size_t i = 0u; i < _freeCount; i++) {
        NSUInteger rStart = _freeRanges[i].offset;
        NSUInteger rEnd = rStart + _freeRanges[i].size;
        NSUInteger aligned = 0u;
        if (!KvmAlignUpUInt(rStart, alignment, &aligned))
            continue;
        if (aligned > rEnd || allocSize > rEnd - aligned)
            continue;

        NSUInteger leftLen = aligned - rStart;
        NSUInteger allocEnd = aligned + allocSize;
        NSUInteger rightLen = rEnd - allocEnd;

        if (leftLen > 0u && rightLen > 0u) {
            if (![self kidoEnsureFreeCapacityLocked:_freeCount + 1u]) {
                pthread_mutex_unlock(&_lock);
                return NO;
            }
            memmove(&_freeRanges[i + 2u], &_freeRanges[i + 1u],
                    (_freeCount - i - 1u) * sizeof(KvmHeapRange));
            _freeRanges[i].offset = rStart;
            _freeRanges[i].size = leftLen;
            _freeRanges[i + 1u].offset = allocEnd;
            _freeRanges[i + 1u].size = rightLen;
            _freeCount++;
        } else if (leftLen > 0u) {
            _freeRanges[i].offset = rStart;
            _freeRanges[i].size = leftLen;
        } else if (rightLen > 0u) {
            _freeRanges[i].offset = allocEnd;
            _freeRanges[i].size = rightLen;
        } else {
            memmove(&_freeRanges[i], &_freeRanges[i + 1u],
                    (_freeCount - i - 1u) * sizeof(KvmHeapRange));
            _freeCount--;
        }

        _usedSize += allocSize;
        *outOffset = aligned;
        pthread_mutex_unlock(&_lock);
        return YES;
    }
    pthread_mutex_unlock(&_lock);
    return NO;
}

- (BOOL)kidoRecordPlacementOffset:(NSUInteger)offset size:(NSUInteger)allocSize
{
    if (allocSize == 0u || offset > _size || allocSize > _size - offset)
        return NO;

    pthread_mutex_lock(&_lock);
    if (![self kidoEnsurePlacedCapacityLocked:_placedCount + 1u]) {
        pthread_mutex_unlock(&_lock);
        return NO;
    }
    _placedRanges[_placedCount].offset = offset;
    _placedRanges[_placedCount].size = allocSize;
    _placedCount++;
    _placementStatsDirty = YES;
    pthread_mutex_unlock(&_lock);
    return YES;
}

- (BOOL)kidoReleaseRangeLockedOffset:(NSUInteger)offset size:(NSUInteger)allocSize
{
    if (allocSize == 0u || offset > _size || allocSize > _size - offset)
        return YES;

    if (_type == KVM_HEAP_TYPE_PLACEMENT) {
        for (size_t i = _placedCount; i > 0u; i--) {
            size_t idx = i - 1u;
            if (_placedRanges[idx].offset == offset && _placedRanges[idx].size == allocSize) {
                _placedCount--;
                if (idx < _placedCount)
                    _placedRanges[idx] = _placedRanges[_placedCount];
                _placementStatsDirty = YES;
                break;
            }
        }
        return YES;
    }

    /* Automatic heap: binary search sorted free list, coalesce adjacent/overlapping
     * intervals in place, and update _usedSize incrementally in O(1) per merged entry. */
    size_t lo = 0u;
    size_t hi = _freeCount;
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2u;
        if (_freeRanges[mid].offset < offset)
            lo = mid + 1u;
        else
            hi = mid;
    }

    NSUInteger newEnd = offset + allocSize;
    size_t mergeStart = lo;
    if (lo > 0u) {
        NSUInteger prevEnd = _freeRanges[lo - 1u].offset + _freeRanges[lo - 1u].size;
        if (prevEnd >= offset)
            mergeStart = lo - 1u;
    }

    size_t mergeEnd = lo;
    while (mergeEnd < _freeCount && _freeRanges[mergeEnd].offset <= newEnd)
        mergeEnd++;

    NSUInteger mergedOff = offset;
    NSUInteger mergedEnd = newEnd;
    NSUInteger oldFree = 0u;
    if (mergeStart < mergeEnd) {
        if (_freeRanges[mergeStart].offset < mergedOff)
            mergedOff = _freeRanges[mergeStart].offset;
        NSUInteger lastEnd = _freeRanges[mergeEnd - 1u].offset + _freeRanges[mergeEnd - 1u].size;
        if (lastEnd > mergedEnd)
            mergedEnd = lastEnd;
        for (size_t k = mergeStart; k < mergeEnd; k++)
            oldFree += _freeRanges[k].size;
    }

    NSUInteger newFree = mergedEnd - mergedOff;
    if (mergeStart == mergeEnd) {
        if (![self kidoEnsureFreeCapacityLocked:_freeCount + 1u])
            return NO;
        if (mergeStart < _freeCount) {
            memmove(&_freeRanges[mergeStart + 1u], &_freeRanges[mergeStart],
                    (_freeCount - mergeStart) * sizeof(KvmHeapRange));
        }
        _freeRanges[mergeStart].offset = mergedOff;
        _freeRanges[mergeStart].size = newFree;
        _freeCount++;
    } else {
        _freeRanges[mergeStart].offset = mergedOff;
        _freeRanges[mergeStart].size = newFree;
        size_t removed = (mergeEnd - mergeStart) - 1u;
        if (removed > 0u) {
            if (mergeEnd < _freeCount) {
                memmove(&_freeRanges[mergeStart + 1u], &_freeRanges[mergeEnd],
                        (_freeCount - mergeEnd) * sizeof(KvmHeapRange));
            }
            _freeCount -= removed;
        }
    }

    NSUInteger addedFree = (newFree > oldFree) ? (newFree - oldFree) : 0u;
    _usedSize = (_usedSize > addedFree) ? (_usedSize - addedFree) : 0u;
    return YES;
}

- (void)kidoReleaseRangeOffset:(NSUInteger)offset size:(NSUInteger)allocSize
{
    pthread_mutex_lock(&_lock);
    (void)[self kidoReleaseRangeLockedOffset:offset size:allocSize];
    pthread_mutex_unlock(&_lock);
}

- (void)kidoMakeResourceAliasableActiveFlag:(BOOL *)activeFlag
                              aliasableFlag:(BOOL *)aliasableFlag
                                     offset:(NSUInteger)offset
                                       size:(NSUInteger)allocSize
{
    pthread_mutex_lock(&_lock);
    if (activeFlag && *activeFlag) {
        if ([self kidoReleaseRangeLockedOffset:offset size:allocSize]) {
            *activeFlag = NO;
            if (aliasableFlag)
                *aliasableFlag = YES;
        }
    } else if (aliasableFlag) {
        *aliasableFlag = YES;
    }
    pthread_mutex_unlock(&_lock);
}

- (BOOL)kidoIsResourceAliasableFlag:(const BOOL *)aliasableFlag
{
    pthread_mutex_lock(&_lock);
    BOOL val = aliasableFlag ? *aliasableFlag : NO;
    pthread_mutex_unlock(&_lock);
    return val;
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLHeap") == 0 || strcmp(pn, "MTLHeapSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (id)device { return _device; }
- (NSUInteger)size { return _size; }

- (NSUInteger)usedSize
{
    pthread_mutex_lock(&_lock);
    if (_type == KVM_HEAP_TYPE_PLACEMENT)
        [self kidoEnsurePlacementStatsLocked];
    NSUInteger u = _usedSize;
    pthread_mutex_unlock(&_lock);
    return u;
}

- (NSUInteger)currentAllocatedSize
{
    return _backingBuffer ? [_backingBuffer allocatedSize] : _size;
}

- (NSUInteger)maxAvailableSizeWithAlignment:(NSUInteger)alignment
{
    NSUInteger align = alignment > 0u ? alignment : 1u;
    NSUInteger maxAvail = 0u;
    pthread_mutex_lock(&_lock);
    if (_type == KVM_HEAP_TYPE_PLACEMENT) {
        maxAvail = [self kidoPlacementMaxAvailableLocked:align];
    } else {
        for (size_t i = 0u; i < _freeCount; i++) {
            NSUInteger rStart = _freeRanges[i].offset;
            NSUInteger rEnd = rStart + _freeRanges[i].size;
            NSUInteger aligned = 0u;
            if (KvmAlignUpUInt(rStart, align, &aligned) && aligned < rEnd) {
                NSUInteger avail = rEnd - aligned;
                if (avail > maxAvail)
                    maxAvail = avail;
            }
        }
    }
    pthread_mutex_unlock(&_lock);
    return maxAvail;
}

- (NSUInteger)storageMode { return _storageMode; }
- (NSUInteger)cpuCacheMode { return _cpuCacheMode; }
- (NSUInteger)hazardTrackingMode { return _hazardTrackingMode; }
- (NSUInteger)protectionOptions { return 0u; }
- (NSUInteger)type { return _type; }

- (NSUInteger)setPurgeableState:(NSUInteger)state
{
    NSUInteger prev = _purgeableState;
    if (state >= 2u && state <= 4u)
        _purgeableState = state;
    return prev;
}

- (int)responsibleProcess { return 0; }
- (void)setResponsibleProcess:(int)pid { (void)pid; }
- (int)setOwnerWithIdentity:(unsigned int)task_id_token { (void)task_id_token; return KERN_SUCCESS; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }

- (id)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options
{
    if (!_backingBuffer || _type != KVM_HEAP_TYPE_AUTOMATIC || length == 0u || length > _size)
        return nil;

    MTLSizeAndAlign sa = [_device heapBufferSizeAndAlignWithLength:length options:options];
    NSUInteger allocSize = sa.size >= length ? sa.size : length;
    NSUInteger align = sa.align > 0u ? sa.align : 256u;
    if (allocSize > _size)
        allocSize = length;

    NSUInteger offset = 0u;
    if (![self kidoAllocAutoSize:allocSize alignment:align outOffset:&offset])
        return nil;

    NSUInteger effOpts = (options & ~(NSUInteger)KMTL_RESOURCE_STORAGE_MODE_MASK) |
                         ((_storageMode & 0x0Fu) << KMTL_RESOURCE_STORAGE_MODE_SHIFT);
    KidoVirtioMTLBuffer *buf = [[KidoVirtioMTLBuffer alloc] initWithHeap:self
                                                           backingBuffer:_backingBuffer
                                                                  offset:offset
                                                                  length:length
                                                               allocSize:allocSize
                                                                 options:effOpts];
    if (!buf) {
        [self kidoReleaseRangeOffset:offset size:allocSize];
        return nil;
    }
    return buf;
}

- (id)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options offset:(NSUInteger)offset
{
    if (!_backingBuffer || _type != KVM_HEAP_TYPE_PLACEMENT || length == 0u)
        return nil;

    MTLSizeAndAlign sa = [_device heapBufferSizeAndAlignWithLength:length options:options];
    NSUInteger align = sa.align > 0u ? sa.align : 256u;
    NSUInteger allocSize = sa.size >= length ? sa.size : length;
    if (align > 1u && (offset % align) != 0u)
        return nil;
    if (offset > _size || allocSize > _size - offset)
        return nil;

    if (![self kidoRecordPlacementOffset:offset size:allocSize])
        return nil;

    NSUInteger effOpts = (options & ~(NSUInteger)KMTL_RESOURCE_STORAGE_MODE_MASK) |
                         ((_storageMode & 0x0Fu) << KMTL_RESOURCE_STORAGE_MODE_SHIFT);
    KidoVirtioMTLBuffer *buf = [[KidoVirtioMTLBuffer alloc] initWithHeap:self
                                                           backingBuffer:_backingBuffer
                                                                  offset:offset
                                                                  length:length
                                                               allocSize:allocSize
                                                                 options:effOpts];
    if (!buf) {
        [self kidoReleaseRangeOffset:offset size:allocSize];
        return nil;
    }
    return buf;
}

- (void)kidoAttachHeapLinearAliasIfApplicable:(KidoVirtioMTLTexture *)tex
                                   descriptor:(id)descriptor
                                       offset:(NSUInteger)offset
{
    if (!tex || !_backingBuffer || !descriptor)
        return;
    /* Only alias directly to the heap backing buffer when caller explicitly requests linear layout
     * (allowGPUOptimizedContents == NO) or for single-mip uncompressed linear-compatible textures
     * placed on a placement heap so buffer<->texture placement aliasing stays coherent. */
    BOOL allowOpt = KvmGetBool(descriptor, @selector(allowGPUOptimizedContents), YES);
    if (allowOpt && _type != KVM_HEAP_TYPE_PLACEMENT)
        return;
    if (tex->_mipmapLevelCount > 1u || tex->_storageMode == MTLStorageModeMemoryless)
        return;

    const KidoVirtioMTLPixelFormatInfo *fi = KidoVirtioMTLGetPixelFormatInfo(tex->_pixelFormat);
    if (!fi || fi->isCompressed || (fi->isDepth && fi->isStencil))
        return;

    NSUInteger w = tex->_width > 0u ? tex->_width : 1u;
    NSUInteger bw = fi->blockWidth > 0u ? fi->blockWidth : 1u;
    NSUInteger bpb = fi->bytesPerBlock > 0u ? fi->bytesPerBlock : 4u;
    NSUInteger minRow = ((w + bw - 1u) / bw) * bpb;
    NSUInteger row = (minRow + 63u) & ~(NSUInteger)63u;
    if (row % bpb != 0u)
        row = minRow;

    NSUInteger effBpr = 0u, effBpi = 0u, span = 0u, offAlign = 1u;
    if (!KvmComputeLinearTextureLayout(descriptor, row, 0u, &effBpr, &effBpi, &span, &offAlign))
        return;
    if (offset > _backingBuffer->_length || span > _backingBuffer->_length - offset)
        return;
    if (offAlign > 1u && (offset % offAlign) != 0u)
        return;

    tex->_aliasBuf = KVM_RETAIN(_backingBuffer);
    tex->_aliasBufOffset = offset;
    tex->_aliasBufBytesPerRow = effBpr;
    tex->_aliasBufBytesPerImage = effBpi;
    tex->_aliasBufSpan = span;
    tex->_linearAliasLocalDirtyGen = 1ULL;
    tex->_linearAliasSyncedGen = 0ULL;
}

- (void)kidoTrackLiveTexture:(KidoVirtioMTLTexture *)tex
{
    if (!tex)
        return;

    uint64_t rangeStart = 0ULL;
    uint64_t rangeEnd = 0ULL;
    uint64_t initDirtyGen = 0ULL;
    if (tex->_aliasBuf && tex->_aliasBuf == _backingBuffer && tex->_aliasBufSpan > 0u) {
        rangeStart = (uint64_t)tex->_aliasBufOffset;
        rangeEnd = ((uint64_t)tex->_aliasBufSpan > UINT64_MAX - rangeStart)
            ? UINT64_MAX
            : (rangeStart + (uint64_t)tex->_aliasBufSpan);
        initDirtyGen = 1ULL;
    }

    pthread_mutex_lock(&_liveTexLock);
    KvmWeakTexSlab **tailPtr = &_liveTexSlabs;
    KvmWeakTexSlab *target = NULL;
    uint8_t freeSlot = 0u;
    for (KvmWeakTexSlab *s = _liveTexSlabs; s != NULL; s = s->next) {
        if (s->occupiedMask != ~0ULL) {
            target = s;
            freeSlot = (uint8_t)__builtin_ctzll(~s->occupiedMask);
            break;
        }
        tailPtr = &s->next;
    }
    if (!target) {
        target = (KvmWeakTexSlab *)calloc(1u, sizeof(KvmWeakTexSlab));
        if (!target) {
            pthread_mutex_unlock(&_liveTexLock);
            return;
        }
        *tailPtr = target;
        freeSlot = 0u;
    }

    KvmWeakTexSlot *slot = &target->slots[freeSlot];
    slot->weakPtr = NULL;
    slot->rangeStart = rangeStart;
    slot->rangeEnd = rangeEnd;
    __atomic_store_n(&slot->dirtyGen, initDirtyGen, __ATOMIC_RELEASE);
    tex->_heapLiveSlab = target;
    tex->_heapLiveSlot = freeSlot;
    kvm_objc_initWeak(&slot->weakPtr, KVM_BRIDGE(void *, tex));
    target->occupiedMask |= (1ULL << freeSlot);
    pthread_mutex_unlock(&_liveTexLock);
}

- (void)kidoUntrackLiveTextureSlab:(KvmWeakTexSlab *)slab slot:(uint8_t)slot
{
    if (!slab || slot >= KVM_WEAK_TEX_SLAB_CAP)
        return;
    pthread_mutex_lock(&_liveTexLock);
    if ((slab->occupiedMask & (1ULL << slot)) != 0ULL) {
        kvm_objc_destroyWeak(&slab->slots[slot].weakPtr);
        slab->slots[slot].rangeStart = 0ULL;
        slab->slots[slot].rangeEnd = 0ULL;
        __atomic_store_n(&slab->slots[slot].dirtyGen, 0ULL, __ATOMIC_RELEASE);
        slab->occupiedMask &= ~(1ULL << slot);
    }
    pthread_mutex_unlock(&_liveTexLock);
}

- (void)kidoMarkLinearTexturesDirtyInRangeStart:(uint64_t)start
                                            end:(uint64_t)end
                                       skipSlab:(KvmWeakTexSlab *)skipSlab
                                       skipSlot:(uint8_t)skipSlot
{
    if (start >= end)
        return;
    pthread_mutex_lock(&_liveTexLock);
    for (KvmWeakTexSlab *s = _liveTexSlabs; s != NULL; s = s->next) {
        uint64_t mask = s->occupiedMask;
        while (mask != 0ULL) {
            unsigned idx = (unsigned)__builtin_ctzll(mask);
            mask &= (mask - 1ULL);
            if (s == skipSlab && idx == (unsigned)skipSlot)
                continue;
            KvmWeakTexSlot *slot = &s->slots[idx];
            if (slot->rangeEnd > slot->rangeStart &&
                slot->rangeStart < end && start < slot->rangeEnd) {
                __atomic_add_fetch(&slot->dirtyGen, 1ULL, __ATOMIC_RELEASE);
            }
        }
    }
    pthread_mutex_unlock(&_liveTexLock);
}

- (NSArray *)kidoCopyLiveTextures NS_RETURNS_RETAINED
{
    void *stackSnap[64];
    void **snapped = stackSnap;
    size_t snapCount = 0u;
    size_t snapCap = sizeof(stackSnap) / sizeof(stackSnap[0]);
    void *oomPending = NULL;
    BOOL allocFailed = NO;

    /* Snapshot strong +1 references under dedicated _liveTexLock and perform
     * all ObjC container allocations and releases strictly outside the lock
     * so concurrent texture deallocation can never re-enter any heap mutex. */
    pthread_mutex_lock(&_liveTexLock);
    for (KvmWeakTexSlab *s = _liveTexSlabs; s != NULL && !allocFailed; s = s->next) {
        uint64_t mask = s->occupiedMask;
        while (mask != 0ULL) {
            unsigned idx = (unsigned)__builtin_ctzll(mask);
            mask &= (mask - 1ULL);
            void *p = kvm_objc_loadWeakRetained(&s->slots[idx].weakPtr);
            if (!p)
                continue;
            if (snapCount == snapCap) {
                size_t ncap = snapCap * 2u;
                void **grown = NULL;
                if (snapped == stackSnap) {
                    grown = (void **)malloc(ncap * sizeof(void *));
                    if (grown)
                        memcpy(grown, stackSnap, snapCount * sizeof(void *));
                } else {
                    grown = (void **)realloc(snapped, ncap * sizeof(void *));
                }
                if (!grown) {
                    oomPending = p;
                    allocFailed = YES;
                    break;
                }
                snapped = grown;
                snapCap = ncap;
            }
            snapped[snapCount++] = p;
        }
    }
    pthread_mutex_unlock(&_liveTexLock);

    if (oomPending)
        KvmReleaseRetainedVoidPtr(oomPending);

    NSMutableArray *ret = [[NSMutableArray alloc] initWithCapacity:snapCount];
    for (size_t i = 0u; i < snapCount; i++) {
#if __has_feature(objc_arc)
        id obj = (__bridge_transfer id)snapped[i];
        if (ret && obj)
            [ret addObject:obj];
#else
        id obj = (id)snapped[i];
        if (ret && obj)
            [ret addObject:obj];
        [obj release];
#endif
    }
    if (snapped != stackSnap)
        free(snapped);
    return ret ? (NSArray *)ret : [[NSArray alloc] init];
}

- (id)newTextureWithDescriptor:(id)descriptor
{
    if (!_backingBuffer || !descriptor || _type != KVM_HEAP_TYPE_AUTOMATIC)
        return nil;

    MTLSizeAndAlign sa = [_device heapTextureSizeAndAlignWithDescriptor:descriptor];
    NSUInteger allocSize = sa.size > 0u ? sa.size : 4096u;
    NSUInteger align = sa.align > 0u ? sa.align : 64u;
    if (allocSize > _size)
        return nil;

    NSUInteger offset = 0u;
    if (![self kidoAllocAutoSize:allocSize alignment:align outOffset:&offset])
        return nil;

    KidoVirtioMTLTexture *tex = [_device newTextureWithDescriptor:descriptor];
    if (!tex) {
        [self kidoReleaseRangeOffset:offset size:allocSize];
        return nil;
    }

    tex->_heap = KVM_RETAIN(self);
    tex->_heapOffset = offset;
    tex->_heapAllocSize = allocSize;
    tex->_heapRangeActive = YES;
    [self kidoAttachHeapLinearAliasIfApplicable:tex descriptor:descriptor offset:offset];
    [self kidoTrackLiveTexture:tex];
    return tex;
}

- (id)newTextureWithDescriptor:(id)descriptor offset:(NSUInteger)offset
{
    if (!_backingBuffer || !descriptor || _type != KVM_HEAP_TYPE_PLACEMENT)
        return nil;

    MTLSizeAndAlign sa = [_device heapTextureSizeAndAlignWithDescriptor:descriptor];
    NSUInteger allocSize = sa.size > 0u ? sa.size : 4096u;
    NSUInteger align = sa.align > 0u ? sa.align : 64u;
    if (align > 1u && (offset % align) != 0u)
        return nil;
    if (offset > _size || allocSize > _size - offset)
        return nil;

    if (![self kidoRecordPlacementOffset:offset size:allocSize])
        return nil;

    KidoVirtioMTLTexture *tex = [_device newTextureWithDescriptor:descriptor];
    if (!tex) {
        [self kidoReleaseRangeOffset:offset size:allocSize];
        return nil;
    }

    tex->_heap = KVM_RETAIN(self);
    tex->_heapOffset = offset;
    tex->_heapAllocSize = allocSize;
    tex->_heapRangeActive = YES;
    [self kidoAttachHeapLinearAliasIfApplicable:tex descriptor:descriptor offset:offset];
    [self kidoTrackLiveTexture:tex];
    return tex;
}

@end
