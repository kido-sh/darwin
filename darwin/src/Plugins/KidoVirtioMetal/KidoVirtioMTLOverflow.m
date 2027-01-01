/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMTLResources.h"
#import "KidoVirtioMTLChunkHash.h"
#import "KidoVirtioMTLDevice.h"
#import "KidoVirtioMTLTransport.h"
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

/*
 * BAR4-overflow shared buffer backing and chunk-hash delta synchronization.
 *
 * When a shared/managed buffer exceeds BAR4 SHM capacity (KMTL_SHM_OFFSET_NONE),
 * CPU contents live in demand-paged anonymous guest memory (or caller noCopy
 * storage) and synchronize lazily with host device memory via 64 KiB dual-CRC32
 * chunk digests, mach_vm_page_range_query unmaterialized-page skipping, and
 * KMTL_OP_DIFF_BUFFER host readback bitmaps.
 *
 * Coherence invariants:
 * - CPU-exposed byte ranges and unsynced GPU-written byte ranges are tracked on
 *   the root overflow buffer as coalesced sorted [start, end) interval sets so
 *   disjoint heap sub-buffers never clobber sibling CPU writes or GPU output.
 * - Per-chunk digest validity is stored in an explicit bitset rather than XOR
 *   poisoning so repeated partial transfers are idempotent.
 * - Transfers snapshot/receive through a bounce buffer before hashing so
 *   concurrent CPU writes during an RPC are never absorbed into chunk hashes
 *   and dropped on the next upload. (Copy-based 64 KiB chunk readback remains
 *   chunk-granular for concurrent writes inside the same 64 KiB chunk until
 *   guest-GPA zero-copy replaces copy-based overflow.)
 */

void *
KvmAllocOverflowBacking(size_t length, size_t *outAllocSize)
{
    if (outAllocSize)
        *outAllocSize = 0u;
    if (length == 0u)
        return NULL;
    long pg = sysconf(_SC_PAGESIZE);
    size_t pageSize = (pg > 0) ? (size_t)pg : 16384u;
    if (length > SIZE_MAX - (pageSize - 1u))
        return NULL;
    size_t allocSz = (length + (pageSize - 1u)) & ~(pageSize - 1u);
    if (allocSz == 0u)
        return NULL;
    void *backing = mmap(NULL, allocSz, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (backing == MAP_FAILED)
        return NULL;
    if (outAllocSize)
        *outAllocSize = allocSz;
    return backing;
}

void
KvmFreeOverflowBacking(void *ptr, size_t allocSize)
{
    if (ptr != NULL && allocSize > 0u)
        munmap(ptr, allocSize);
}

/* --- Coalesced sorted [start, end) byte-interval set --- */

static void
KvmRangeSetInit(KvmByteRangeSet *set)
{
    set->items = set->inlineItems;
    set->count = 0u;
    set->cap = (size_t)KVM_RANGE_SET_INLINE_CAP;
}

static void
KvmRangeSetDestroy(KvmByteRangeSet *set)
{
    if (set->items && set->items != set->inlineItems)
        free(set->items);
    set->items = set->inlineItems;
    set->count = 0u;
    set->cap = (size_t)KVM_RANGE_SET_INLINE_CAP;
}

static BOOL
KvmRangeSetEnsureCap(KvmByteRangeSet *set, size_t needed)
{
    if (needed <= set->cap)
        return YES;
    size_t ncap = set->cap ? (set->cap * 2u) : (size_t)KVM_RANGE_SET_INLINE_CAP;
    while (ncap < needed) {
        if (ncap > SIZE_MAX / 2u)
            return NO;
        ncap *= 2u;
    }
    if (ncap > SIZE_MAX / sizeof(KvmByteRange))
        return NO;
    KvmByteRange *buf;
    if (set->items == set->inlineItems) {
        buf = (KvmByteRange *)malloc(ncap * sizeof(KvmByteRange));
        if (!buf)
            return NO;
        if (set->count > 0u)
            memcpy(buf, set->inlineItems, set->count * sizeof(KvmByteRange));
    } else {
        buf = (KvmByteRange *)realloc(set->items, ncap * sizeof(KvmByteRange));
        if (!buf)
            return NO;
    }
    set->items = buf;
    set->cap = ncap;
    return YES;
}

static BOOL
KvmRangeSetAdd(KvmByteRangeSet *set, uint64_t start, uint64_t end)
{
    if (start >= end)
        return YES;
    size_t i = 0u;
    while (i < set->count && set->items[i].end < start)
        i++;
    size_t j = i;
    uint64_t mergedStart = start;
    uint64_t mergedEnd = end;
    while (j < set->count && set->items[j].start <= mergedEnd) {
        if (set->items[j].start < mergedStart)
            mergedStart = set->items[j].start;
        if (set->items[j].end > mergedEnd)
            mergedEnd = set->items[j].end;
        j++;
    }
    if (i < j) {
        set->items[i].start = mergedStart;
        set->items[i].end = mergedEnd;
        size_t removeCnt = j - i - 1u;
        if (removeCnt > 0u) {
            memmove(&set->items[i + 1u], &set->items[j],
                    (set->count - j) * sizeof(KvmByteRange));
            set->count -= removeCnt;
        }
        return YES;
    }
    if (!KvmRangeSetEnsureCap(set, set->count + 1u))
        return NO;
    if (i < set->count) {
        memmove(&set->items[i + 1u], &set->items[i],
                (set->count - i) * sizeof(KvmByteRange));
    }
    set->items[i].start = start;
    set->items[i].end = end;
    set->count++;
    return YES;
}

static void
KvmRangeSetRemove(KvmByteRangeSet *set, uint64_t start, uint64_t end)
{
    if (start >= end || set->count == 0u)
        return;
    size_t i = 0u;
    while (i < set->count) {
        if (set->items[i].end <= start) {
            i++;
            continue;
        }
        if (set->items[i].start >= end)
            break;
        if (start <= set->items[i].start && end >= set->items[i].end) {
            memmove(&set->items[i], &set->items[i + 1u],
                    (set->count - i - 1u) * sizeof(KvmByteRange));
            set->count--;
        } else if (start > set->items[i].start && end < set->items[i].end) {
            if (!KvmRangeSetEnsureCap(set, set->count + 1u))
                return; /* Conservatively keep interval on OOM. */
            memmove(&set->items[i + 2u], &set->items[i + 1u],
                    (set->count - i - 1u) * sizeof(KvmByteRange));
            set->items[i + 1u].start = end;
            set->items[i + 1u].end = set->items[i].end;
            set->items[i].end = start;
            set->count++;
            break;
        } else if (start <= set->items[i].start) {
            set->items[i].start = end;
            break;
        } else {
            set->items[i].end = start;
            i++;
        }
    }
}

static BOOL
KvmRangeSetOverlaps(const KvmByteRangeSet *set, uint64_t start, uint64_t end)
{
    if (start >= end)
        return NO;
    for (size_t i = 0u; i < set->count; i++) {
        if (set->items[i].end <= start)
            continue;
        if (set->items[i].start >= end)
            return NO;
        return YES;
    }
    return NO;
}

static BOOL
KvmRangeSetCollectIntersection(const KvmByteRangeSet *set,
                               uint64_t start,
                               uint64_t end,
                               KvmByteRangeSet *out)
{
    if (start >= end)
        return YES;
    for (size_t i = 0u; i < set->count; i++) {
        if (set->items[i].end <= start)
            continue;
        if (set->items[i].start >= end)
            break;
        uint64_t s = (set->items[i].start > start) ? set->items[i].start : start;
        uint64_t e = (set->items[i].end < end) ? set->items[i].end : end;
        if (s < e) {
            if (!KvmRangeSetAdd(out, s, e))
                return NO;
        }
    }
    return YES;
}

/* --- Chunk alignment & digest-validity bitmap helpers --- */

static BOOL
KvmRangeIsChunkAligned(uint64_t devOff, size_t len, size_t rootLen)
{
    if (len == 0u || devOff > (uint64_t)rootLen || len > rootLen - (size_t)devOff)
        return NO;
    if ((devOff % (uint64_t)KMTL_BUF_HASH_CHUNK_BYTES) != 0ULL)
        return NO;
    return ((len % (size_t)KMTL_BUF_HASH_CHUNK_BYTES) == 0u) ||
           ((size_t)devOff + len == rootLen);
}

static inline BOOL
KvmChunkIsValid(const KidoVirtioMTLBuffer *root, size_t idx)
{
    if (!root || !root->_chunkHashesValid || !root->_chunkHashValidBits || idx >= root->_chunkHashCount)
        return NO;
    return ((root->_chunkHashValidBits[idx >> 3] >> (idx & 7u)) & 1u) != 0u;
}

static inline void
KvmChunkSetValid(KidoVirtioMTLBuffer *root, size_t idx)
{
    if (!root || !root->_chunkHashValidBits || idx >= root->_chunkHashCount)
        return;
    root->_chunkHashValidBits[idx >> 3] |= (uint8_t)(1u << (idx & 7u));
}

static inline void
KvmChunkClearValid(KidoVirtioMTLBuffer *root, size_t idx)
{
    if (!root || !root->_chunkHashValidBits || idx >= root->_chunkHashCount)
        return;
    root->_chunkHashValidBits[idx >> 3] &= (uint8_t)~(1u << (idx & 7u));
}

static void
KvmInvalidateChunkRange(KidoVirtioMTLBuffer *root, uint64_t devOff, size_t len)
{
    if (!root || len == 0u)
        return;
    root->_hostDirtyBeforeHashInit = YES;
    root->_syncedHostWriteGen = 0ULL;
    if (!root->_chunkHashesValid || !root->_chunkHashValidBits || root->_chunkHashCount == 0u)
        return;
    size_t first = (size_t)(devOff / (uint64_t)KMTL_BUF_HASH_CHUNK_BYTES);
    if (first >= root->_chunkHashCount)
        return;
    size_t last = (size_t)((devOff + (uint64_t)len - 1ULL) / (uint64_t)KMTL_BUF_HASH_CHUNK_BYTES);
    if (last >= root->_chunkHashCount)
        last = root->_chunkHashCount - 1u;
    for (size_t c = first; c <= last; c++)
        KvmChunkClearValid(root, c);
}

static uint8_t *
KvmEnsureBounceBuf(uint8_t **bufPtr, size_t *capPtr, size_t needed)
{
    if (needed == 0u)
        return *bufPtr;
    if (*bufPtr && *capPtr >= needed)
        return *bufPtr;
    uint8_t *nb = (uint8_t *)realloc(*bufPtr, needed);
    if (!nb)
        return NULL;
    *bufPtr = nb;
    *capPtr = needed;
    return nb;
}

@implementation KidoVirtioMTLBuffer (Overflow)

- (void)kidoInitOverflowState
{
    _isOverflowShared = NO;
    _overflowAllocSize = 0u;
    _overflowNeedsUpload = NO;
    _hostDirtyBeforeHashInit = NO;
    _gpuWriteGen = 0ULL;
    _chunkHashes = NULL;
    _chunkHashValidBits = NULL;
    _chunkHashCount = 0u;
    _chunkHashesValid = NO;
    _syncedHostWriteGen = 1ULL;
    KvmRangeSetInit(&_exposedRanges);
    KvmRangeSetInit(&_gpuDirtyRanges);
}

- (void)kidoDestroyOverflowState
{
    free(_chunkHashes);
    _chunkHashes = NULL;
    free(_chunkHashValidBits);
    _chunkHashValidBits = NULL;
    _chunkHashCount = 0u;
    _chunkHashesValid = NO;
    KvmRangeSetDestroy(&_exposedRanges);
    KvmRangeSetDestroy(&_gpuDirtyRanges);
}

- (void)kidoConfigureOverflowBackingWithAllocSize:(size_t)allocSize
{
    pthread_mutex_lock(&_overflowLock);
    _isOverflowShared = YES;
    _overflowAllocSize = allocSize;
    pthread_mutex_unlock(&_overflowLock);
}

- (void)kidoMarkOverflowInitialDataDirty
{
    if (!_isOverflowShared)
        return;
    KidoVirtioMTLBuffer *root = _backingBuffer ? _backingBuffer : self;
    pthread_mutex_lock(&root->_overflowLock);
    root->_overflowNeedsUpload = YES;
    pthread_mutex_unlock(&root->_overflowLock);
}

- (void)kidoAttachOverflowExternalBacking
{
    if (!_isOverflowShared)
        return;
    KidoVirtioMTLBuffer *root = _backingBuffer ? _backingBuffer : self;
    pthread_mutex_lock(&root->_overflowLock);
    if (_contents && _overflowAllocSize > 0u) {
        KvmFreeOverflowBacking(_contents, _overflowAllocSize);
        _contents = NULL;
        _overflowAllocSize = 0u;
    }
    if (_length > 0u) {
        uint64_t baseOff = [self kidoBaseOffset];
        (void)KvmRangeSetAdd(&root->_exposedRanges, baseOff, baseOff + (uint64_t)_length);
    }
    root->_overflowNeedsUpload = YES;
    pthread_mutex_unlock(&root->_overflowLock);
}

- (BOOL)kidoWriteOverflowBytes:(const uint8_t *)src
                     devOffset:(uint64_t)devOff
                        length:(size_t)len
{
    uint64_t h = [self kidoHandle];
    if (!_device || h == 0ULL || (!src && len > 0u))
        return NO;
    size_t done = 0u;
    while (done < len) {
        size_t chunk = len - done;
        if (chunk > (size_t)KVM_BUF_XFER_CHUNK)
            chunk = (size_t)KVM_BUF_XFER_CHUNK;
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_WRITE_BUFFER;
        req.handle = h;
        req.arg0 = devOff + (uint64_t)done;
        req.arg1 = (uint64_t)chunk;
        kern_return_t kr = [_device kidoRPC:&req
                                      inBuf:(src + done)
                                      inLen:(uint32_t)chunk
                                       resp:&resp
                                     outBuf:NULL
                                     outCap:0u];
        if (kr != KERN_SUCCESS || resp.status != KMTL_OK)
            return NO;
        done += chunk;
    }
    return YES;
}

- (BOOL)kidoReadOverflowBytes:(uint8_t *)dst
                    devOffset:(uint64_t)devOff
                       length:(size_t)len
{
    uint64_t h = [self kidoHandle];
    if (!_device || h == 0ULL || (!dst && len > 0u))
        return NO;
    size_t done = 0u;
    while (done < len) {
        size_t chunk = len - done;
        if (chunk > (size_t)KVM_BUF_XFER_CHUNK)
            chunk = (size_t)KVM_BUF_XFER_CHUNK;
        if (chunk > (size_t)KMTL_MAX_OUT_PAYLOAD)
            chunk = (size_t)KMTL_MAX_OUT_PAYLOAD;
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_READ_BUFFER;
        req.handle = h;
        req.arg0 = devOff + (uint64_t)done;
        req.arg1 = (uint64_t)chunk;
        kern_return_t kr = [_device kidoRPC:&req
                                      inBuf:NULL
                                      inLen:0u
                                       resp:&resp
                                     outBuf:(dst + done)
                                     outCap:(uint32_t)chunk];
        if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.extra_len < (uint32_t)chunk)
            return NO;
        done += chunk;
    }
    return YES;
}

- (BOOL)kidoEnsureChunkHashesLocked
{
    if (_chunkHashesValid && _chunkHashes != NULL && _chunkHashValidBits != NULL)
        return YES;
    if (_length == 0u)
        return NO;
    size_t cnt = ((size_t)_length + (size_t)KMTL_BUF_HASH_CHUNK_BYTES - 1u) /
                 (size_t)KMTL_BUF_HASH_CHUNK_BYTES;
    if (cnt == 0u || cnt > (size_t)KMTL_BUF_DIFF_MAX_CHUNKS)
        return NO;
    size_t bmBytes = (cnt + 7u) / 8u;
    uint64_t *arr = (uint64_t *)calloc(cnt, sizeof(uint64_t));
    uint8_t *vbits = (uint8_t *)calloc(bmBytes, 1u);
    if (!arr || !vbits) {
        free(arr);
        free(vbits);
        return NO;
    }
    if (!_hostDirtyBeforeHashInit) {
        uint64_t zFull = KvmZeroChunkHash64((size_t)KMTL_BUF_HASH_CHUNK_BYTES);
        for (size_t i = 0u; i + 1u < cnt; i++)
            arr[i] = zFull;
        size_t lastLen = (size_t)_length - (cnt - 1u) * (size_t)KMTL_BUF_HASH_CHUNK_BYTES;
        arr[cnt - 1u] = KvmZeroChunkHash64(lastLen);
        memset(vbits, 0xFF, bmBytes);
        if ((cnt & 7u) != 0u)
            vbits[bmBytes - 1u] = (uint8_t)((1u << (cnt & 7u)) - 1u);
    } else {
        /* Host contents may already be non-zero; leave all chunk digests unknown. */
        _syncedHostWriteGen = 0ULL;
    }
    free(_chunkHashes);
    free(_chunkHashValidBits);
    _chunkHashes = arr;
    _chunkHashValidBits = vbits;
    _chunkHashCount = cnt;
    _chunkHashesValid = YES;
    return YES;
}

- (BOOL)kidoFlushUploadRunLocked:(KidoVirtioMTLBuffer *)root
                             ptr:(const uint8_t *)ptr
                       devOffset:(uint64_t)devOff
                          length:(size_t)len
                      firstChunk:(size_t)firstChunk
                        runStart:(size_t)runStart
                        runCount:(size_t)runCount
                          bounce:(uint8_t **)bouncePtr
                       bounceCap:(size_t *)bounceCapPtr
{
    const size_t chunkSz = (size_t)KMTL_BUF_HASH_CHUNK_BYTES;
    size_t runOff = runStart * chunkSz;
    size_t runLen = runCount * chunkSz;
    if (runLen > len - runOff)
        runLen = len - runOff;

    /* Snapshot into bounce buffer before hashing and sending so concurrent CPU
     * writes cannot race between transfer and digest recording. */
    uint8_t *bounce = KvmEnsureBounceBuf(bouncePtr, bounceCapPtr, runLen);
    if (bounce) {
        memcpy(bounce, ptr + runOff, runLen);
        if (![self kidoWriteOverflowBytes:bounce
                                devOffset:(devOff + (uint64_t)runOff)
                                   length:runLen]) {
            KvmInvalidateChunkRange(root, devOff + (uint64_t)runOff, runLen);
            return NO;
        }
        for (size_t k = 0u; k < runCount; k++) {
            size_t kOff = k * chunkSz;
            size_t kLen = runLen - kOff;
            if (kLen > chunkSz)
                kLen = chunkSz;
            root->_chunkHashes[firstChunk + runStart + k] = KvmChunkHash64(bounce + kOff, kLen);
            KvmChunkSetValid(root, firstChunk + runStart + k);
        }
        return YES;
    }

    /* OOM fallback: upload directly and leave chunks unknown rather than hashing live RAM. */
    BOOL ok = [self kidoWriteOverflowBytes:(ptr + runOff)
                                 devOffset:(devOff + (uint64_t)runOff)
                                    length:runLen];
    KvmInvalidateChunkRange(root, devOff + (uint64_t)runOff, runLen);
    return ok;
}

- (BOOL)kidoUploadOverflowDeltaLocked:(KidoVirtioMTLBuffer *)root
                                  ptr:(const uint8_t *)ptr
                            devOffset:(uint64_t)devOff
                               length:(size_t)len
{
    if (len == 0u)
        return YES;
    if (!KvmRangeIsChunkAligned(devOff, len, (size_t)root->_length) ||
        ![root kidoEnsureChunkHashesLocked]) {
        BOOL ok = [self kidoWriteOverflowBytes:ptr devOffset:devOff length:len];
        KvmInvalidateChunkRange(root, devOff, len);
        return ok;
    }

    const size_t chunkSz = (size_t)KMTL_BUF_HASH_CHUNK_BYTES;
    const size_t firstChunk = (size_t)(devOff / (uint64_t)chunkSz);
    const size_t chunkCount = (len + chunkSz - 1u) / chunkSz;
    int rawPageSize = getpagesize();
    const size_t pageSize = (rawPageSize > 0) ? (size_t)rawPageSize : 4096u;
    const BOOL canQueryPages =
        (self == root && !_isNoCopy && root->_overflowAllocSize > 0u &&
         devOff == 0ULL && ptr == (const uint8_t *)root->_contents &&
         pageSize >= 4096u && pageSize <= chunkSz && (chunkSz % pageSize) == 0u &&
         ((uintptr_t)ptr % pageSize) == 0u);

    enum {
        kWinChunks = KVM_BUF_XFER_CHUNK / KMTL_BUF_HASH_CHUNK_BYTES,
        kMaxWinPages = KVM_BUF_XFER_CHUNK / 4096u
    };
    int pageDisp[kMaxWinPages];
    uint8_t *bounce = NULL;
    size_t bounceCap = 0u;
    BOOL ok = YES;

    size_t wChunk = 0u;
    while (wChunk < chunkCount && ok) {
        size_t wChunks = chunkCount - wChunk;
        if (wChunks > (size_t)kWinChunks)
            wChunks = (size_t)kWinChunks;

        size_t winByteOff = wChunk * chunkSz;
        size_t winRawLen = len - winByteOff;
        if (winRawLen > wChunks * chunkSz)
            winRawLen = wChunks * chunkSz;

        BOOL hasDisp = NO;
        size_t queriedPages = 0u;
        if (canQueryPages && winByteOff < root->_overflowAllocSize) {
            size_t winAligned = (winRawLen + pageSize - 1u) & ~(pageSize - 1u);
            size_t availAlloc = root->_overflowAllocSize - winByteOff;
            if (winAligned > availAlloc)
                winAligned = availAlloc;
            size_t needPages = winAligned / pageSize;
            if (needPages > 0u && needPages <= (size_t)kMaxWinPages) {
                mach_vm_size_t dispCnt = (mach_vm_size_t)needPages;
                kern_return_t qkr = mach_vm_page_range_query(
                    mach_task_self(),
                    (mach_vm_offset_t)(uintptr_t)(ptr + winByteOff),
                    (mach_vm_size_t)winAligned,
                    (mach_vm_address_t)(uintptr_t)pageDisp,
                    &dispCnt);
                if (qkr == KERN_SUCCESS && (size_t)dispCnt >= needPages) {
                    hasDisp = YES;
                    queriedPages = needPages;
                }
            }
        }

        size_t runStart = 0u;
        size_t runCount = 0u;
        for (size_t j = 0u; j < wChunks; j++) {
            size_t ci = wChunk + j;
            size_t cOff = ci * chunkSz;
            size_t cLen = len - cOff;
            if (cLen > chunkSz)
                cLen = chunkSz;

            BOOL dirty = !KvmChunkIsValid(root, firstChunk + ci);
            if (!dirty) {
                BOOL unmaterialized = NO;
                if (hasDisp) {
                    size_t p0 = (j * chunkSz) / pageSize;
                    size_t p1 = (j * chunkSz + cLen + pageSize - 1u) / pageSize;
                    if (p1 <= queriedPages) {
                        unmaterialized = YES;
                        for (size_t p = p0; p < p1; p++) {
                            if (pageDisp[p] != 0) {
                                unmaterialized = NO;
                                break;
                            }
                        }
                    }
                }
                uint64_t curHash = unmaterialized
                    ? KvmZeroChunkHash64(cLen)
                    : KvmChunkHash64(ptr + cOff, cLen);
                dirty = (curHash != root->_chunkHashes[firstChunk + ci]);
            }

            if (dirty) {
                if (runCount == 0u)
                    runStart = ci;
                runCount++;
            } else if (runCount > 0u) {
                ok = [self kidoFlushUploadRunLocked:root
                                                ptr:ptr
                                          devOffset:devOff
                                             length:len
                                         firstChunk:firstChunk
                                           runStart:runStart
                                           runCount:runCount
                                             bounce:&bounce
                                          bounceCap:&bounceCap];
                if (!ok)
                    break;
                runCount = 0u;
            }
        }

        if (ok && runCount > 0u) {
            ok = [self kidoFlushUploadRunLocked:root
                                            ptr:ptr
                                      devOffset:devOff
                                         length:len
                                     firstChunk:firstChunk
                                       runStart:runStart
                                       runCount:runCount
                                         bounce:&bounce
                                      bounceCap:&bounceCap];
        }

        wChunk += wChunks;
    }

    free(bounce);
    return ok;
}

- (BOOL)kidoReadOverflowFullAndRefreshLocked:(KidoVirtioMTLBuffer *)root
                                         dst:(uint8_t *)dst
                                   devOffset:(uint64_t)devOff
                                      length:(size_t)len
{
    if (len == 0u)
        return YES;

    if (!KvmRangeIsChunkAligned(devOff, len, (size_t)root->_length)) {
        if (![self kidoReadOverflowBytes:dst devOffset:devOff length:len])
            return NO;
        KvmInvalidateChunkRange(root, devOff, len);
        return YES;
    }

    const size_t chunkSz = (size_t)KMTL_BUF_HASH_CHUNK_BYTES;
    size_t maxStep = (size_t)KVM_BUF_XFER_CHUNK;
    if (maxStep > (size_t)KMTL_MAX_OUT_PAYLOAD)
        maxStep = (size_t)KMTL_MAX_OUT_PAYLOAD;
    maxStep = (maxStep / chunkSz) * chunkSz;
    if (maxStep == 0u)
        maxStep = chunkSz;

    BOOL hasHashes = [root kidoEnsureChunkHashesLocked];
    if (!hasHashes)
        root->_hostDirtyBeforeHashInit = YES;

    uint8_t *bounce = NULL;
    size_t bounceCap = 0u;
    size_t done = 0u;
    while (done < len) {
        size_t step = len - done;
        if (step > maxStep)
            step = maxStep;

        uint8_t *b = hasHashes ? KvmEnsureBounceBuf(&bounce, &bounceCap, step) : NULL;
        if (b) {
            if (![self kidoReadOverflowBytes:b devOffset:(devOff + (uint64_t)done) length:step]) {
                free(bounce);
                return NO;
            }
            size_t firstChunk = (size_t)((devOff + (uint64_t)done) / (uint64_t)chunkSz);
            size_t stepChunks = (step + chunkSz - 1u) / chunkSz;
            for (size_t ci = 0u; ci < stepChunks; ci++) {
                size_t cOff = ci * chunkSz;
                size_t cLen = step - cOff;
                if (cLen > chunkSz)
                    cLen = chunkSz;
                root->_chunkHashes[firstChunk + ci] = KvmChunkHash64(b + cOff, cLen);
                KvmChunkSetValid(root, firstChunk + ci);
            }
            memcpy(dst + done, b, step);
        } else {
            if (![self kidoReadOverflowBytes:(dst + done) devOffset:(devOff + (uint64_t)done) length:step]) {
                free(bounce);
                return NO;
            }
            KvmInvalidateChunkRange(root, devOff + (uint64_t)done, step);
        }
        done += step;
    }

    free(bounce);
    return YES;
}

- (BOOL)kidoReadOverflowDeltaLocked:(KidoVirtioMTLBuffer *)root
                                dst:(uint8_t *)dst
                          devOffset:(uint64_t)devOff
                             length:(size_t)len
{
    if (len == 0u)
        return YES;
    uint64_t h = [self kidoHandle];
    if (!_device || h == 0ULL)
        return NO;

    int diffSup = __atomic_load_n(&_device->_diffBufferSupport, __ATOMIC_RELAXED);
    if (diffSup < 0 ||
        !KvmRangeIsChunkAligned(devOff, len, (size_t)root->_length) ||
        ![root kidoEnsureChunkHashesLocked]) {
        return [self kidoReadOverflowFullAndRefreshLocked:root dst:dst devOffset:devOff length:len];
    }

    const size_t chunkSz = (size_t)KMTL_BUF_HASH_CHUNK_BYTES;
    const size_t firstChunk = (size_t)(devOff / (uint64_t)chunkSz);
    const size_t chunkCount = (len + chunkSz - 1u) / chunkSz;
    const BOOL isFullRoot = (firstChunk == 0u && chunkCount == root->_chunkHashCount);
    const size_t diffInLen = sizeof(struct kmtl_buf_diff_req) + chunkCount * sizeof(uint64_t);
    const size_t bmBytes = (chunkCount + 7u) / 8u;
    if (chunkCount == 0u || chunkCount > (size_t)KMTL_BUF_DIFF_MAX_CHUNKS ||
        diffInLen > (size_t)KMTL_MAX_IN_PAYLOAD || bmBytes > (size_t)KMTL_MAX_OUT_PAYLOAD) {
        return [self kidoReadOverflowFullAndRefreshLocked:root dst:dst devOffset:devOff length:len];
    }

    BOOL anyUnknown = NO;
    for (size_t ci = 0u; ci < chunkCount; ci++) {
        if (!KvmChunkIsValid(root, firstChunk + ci)) {
            anyUnknown = YES;
            break;
        }
    }

    uint8_t stackIn[sizeof(struct kmtl_buf_diff_req) + 64u * sizeof(uint64_t)];
    uint8_t *inBuf = (diffInLen <= sizeof(stackIn)) ? stackIn : (uint8_t *)malloc(diffInLen);
    uint8_t stackBm[4096];
    uint8_t *bmBuf = (bmBytes <= sizeof(stackBm)) ? stackBm : (uint8_t *)malloc(bmBytes);
    if (!inBuf || !bmBuf) {
        if (inBuf && inBuf != stackIn)
            free(inBuf);
        if (bmBuf && bmBuf != stackBm)
            free(bmBuf);
        return [self kidoReadOverflowFullAndRefreshLocked:root dst:dst devOffset:devOff length:len];
    }

    struct kmtl_buf_diff_req dreq;
    memset(&dreq, 0, sizeof(dreq));
    dreq.offset = devOff;
    dreq.length = (uint64_t)len;
    dreq.chunk_bytes = (uint32_t)chunkSz;
    dreq.chunk_count = (uint32_t)chunkCount;
    /* Only allow host write-gen short-circuit on a full-root diff where every chunk digest is valid. */
    dreq.known_write_gen = (isFullRoot && !anyUnknown) ? root->_syncedHostWriteGen : 0ULL;
    memcpy(inBuf, &dreq, sizeof(dreq));
    memcpy(inBuf + sizeof(dreq), root->_chunkHashes + firstChunk, chunkCount * sizeof(uint64_t));

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_DIFF_BUFFER;
    req.handle = h;

    kern_return_t kr = [_device kidoRPC:&req
                                  inBuf:inBuf
                                  inLen:(uint32_t)diffInLen
                                   resp:&resp
                                 outBuf:bmBuf
                                 outCap:(uint32_t)bmBytes];
    if (inBuf != stackIn)
        free(inBuf);

    if (kr != KERN_SUCCESS || resp.status == KMTL_ERR_UNSUPP) {
        if (bmBuf != stackBm)
            free(bmBuf);
        if (resp.status == KMTL_ERR_UNSUPP ||
            (kr != KERN_SUCCESS && diffSup == 0)) {
            __atomic_store_n(&_device->_diffBufferSupport, -1, __ATOMIC_RELAXED);
            return [self kidoReadOverflowFullAndRefreshLocked:root dst:dst devOffset:devOff length:len];
        }
        return NO;
    }
    if (resp.status != KMTL_OK) {
        if (bmBuf != stackBm)
            free(bmBuf);
        return NO;
    }

    __atomic_store_n(&_device->_diffBufferSupport, 1, __ATOMIC_RELAXED);
    uint64_t dirtyCount = resp.arg0;
    uint64_t hostWriteGen = resp.arg1;

    if (dirtyCount == 0ULL && !anyUnknown) {
        if (bmBuf != stackBm)
            free(bmBuf);
        if (isFullRoot && hostWriteGen != 0ULL)
            root->_syncedHostWriteGen = hostWriteGen;
        return YES;
    }

    if (dirtyCount > 0ULL && resp.extra_len < (uint32_t)bmBytes) {
        if (bmBuf != stackBm)
            free(bmBuf);
        return [self kidoReadOverflowFullAndRefreshLocked:root dst:dst devOffset:devOff length:len];
    }

    if (dirtyCount == 0ULL)
        memset(bmBuf, 0, bmBytes);
    if (anyUnknown) {
        for (size_t ci = 0u; ci < chunkCount; ci++) {
            if (!KvmChunkIsValid(root, firstChunk + ci))
                bmBuf[ci >> 3] |= (uint8_t)(1u << (ci & 7u));
        }
    }

    const size_t maxRunChunks = (size_t)(KVM_BUF_XFER_CHUNK / KMTL_BUF_HASH_CHUNK_BYTES);
    uint8_t *bounce = NULL;
    size_t bounceCap = 0u;
    size_t ci = 0u;
    while (ci < chunkCount) {
        if (((bmBuf[ci >> 3] >> (ci & 7u)) & 1u) == 0u) {
            ci++;
            continue;
        }
        size_t runStart = ci;
        while (ci < chunkCount &&
               (ci - runStart) < maxRunChunks &&
               (((bmBuf[ci >> 3] >> (ci & 7u)) & 1u) != 0u)) {
            ci++;
        }
        size_t runEnd = ci;
        size_t runOff = runStart * chunkSz;
        size_t runLen = (runEnd - runStart) * chunkSz;
        if (runLen > len - runOff)
            runLen = len - runOff;

        /* Receive into bounce buffer and hash before copying to live guest RAM
         * so concurrent CPU writes cannot be absorbed into _chunkHashes. */
        uint8_t *b = KvmEnsureBounceBuf(&bounce, &bounceCap, runLen);
        if (b) {
            if (![self kidoReadOverflowBytes:b
                                   devOffset:(devOff + (uint64_t)runOff)
                                      length:runLen]) {
                free(bounce);
                if (bmBuf != stackBm)
                    free(bmBuf);
                return NO;
            }
            for (size_t k = runStart; k < runEnd; k++) {
                size_t relOff = (k - runStart) * chunkSz;
                size_t kLen = runLen - relOff;
                if (kLen > chunkSz)
                    kLen = chunkSz;
                root->_chunkHashes[firstChunk + k] = KvmChunkHash64(b + relOff, kLen);
                KvmChunkSetValid(root, firstChunk + k);
            }
            memcpy(dst + runOff, b, runLen);
        } else {
            if (![self kidoReadOverflowBytes:(dst + runOff)
                                   devOffset:(devOff + (uint64_t)runOff)
                                      length:runLen]) {
                free(bounce);
                if (bmBuf != stackBm)
                    free(bmBuf);
                return NO;
            }
            KvmInvalidateChunkRange(root, devOff + (uint64_t)runOff, runLen);
        }
    }

    free(bounce);
    if (bmBuf != stackBm)
        free(bmBuf);
    if (isFullRoot && hostWriteGen != 0ULL)
        root->_syncedHostWriteGen = hostWriteGen;
    return YES;
}

- (BOOL)kidoOverflowPrepareContentsAccessAtOffset:(uint64_t)relOff length:(size_t)len
{
    if (!_isOverflowShared || len == 0u || relOff >= (uint64_t)_length)
        return YES;
    size_t avail = (size_t)((uint64_t)_length - relOff);
    if (len > avail)
        len = avail;

    KidoVirtioMTLBuffer *root = _backingBuffer ? _backingBuffer : self;
    uint8_t *rootBase = (uint8_t *)[root kidoRawCPUContents];
    if (!rootBase)
        return YES;

    uint64_t absStart = [self kidoBaseOffset] + relOff;
    uint64_t absEnd = absStart + (uint64_t)len;
    if (absEnd > (uint64_t)root->_length)
        absEnd = (uint64_t)root->_length;
    if (absStart >= absEnd)
        return YES;

    pthread_mutex_lock(&root->_overflowLock);
    BOOL ok = YES;
    if (!_iosurfaceReadOnly && !_noCopyReadOnly) {
        KvmByteRangeSet toRead;
        KvmRangeSetInit(&toRead);
        BOOL collected = KvmRangeSetCollectIntersection(&root->_gpuDirtyRanges, absStart, absEnd, &toRead);
        if (!collected) {
            /* OOM collecting split ranges: sync the requested span directly. */
            ok = [root kidoReadOverflowDeltaLocked:root
                                               dst:(rootBase + absStart)
                                         devOffset:absStart
                                            length:(size_t)(absEnd - absStart)];
            if (ok)
                KvmRangeSetRemove(&root->_gpuDirtyRanges, absStart, absEnd);
        } else {
            for (size_t i = 0u; i < toRead.count; i++) {
                uint64_t s = toRead.items[i].start;
                uint64_t e = toRead.items[i].end;
                if (![root kidoReadOverflowDeltaLocked:root
                                                   dst:(rootBase + s)
                                             devOffset:s
                                                length:(size_t)(e - s)]) {
                    ok = NO;
                    break;
                }
                KvmRangeSetRemove(&root->_gpuDirtyRanges, s, e);
            }
        }
        KvmRangeSetDestroy(&toRead);
    }

    if (ok) {
        if (!KvmRangeSetAdd(&root->_exposedRanges, absStart, absEnd)) {
            /* Conservatively mark full root exposed on range-set OOM. */
            root->_exposedRanges.count = 0u;
            root->_exposedRanges.items[0].start = 0ULL;
            root->_exposedRanges.items[0].end = (uint64_t)root->_length;
            root->_exposedRanges.count = 1u;
        }
    }
    pthread_mutex_unlock(&root->_overflowLock);
    return ok;
}

- (void)kidoOverflowDidModifyLocation:(NSUInteger)location length:(size_t)len
{
    void *ptr = [self kidoRawCPUContents];
    if (!ptr || len == 0u)
        return;
    KidoVirtioMTLBuffer *root = _backingBuffer ? _backingBuffer : self;
    pthread_mutex_lock(&root->_overflowLock);

    uint64_t baseOff = [self kidoBaseOffset];
    uint64_t absStart = baseOff + (uint64_t)location;
    const uint64_t chunkSz = (uint64_t)KMTL_BUF_HASH_CHUNK_BYTES;
    const size_t maxStep = (size_t)KVM_BUF_XFER_CHUNK;

    /* Seed chunk hashes while host is still known-zero so untouched chunks keep valid zero hashes. */
    BOOL hasHashes = [root kidoEnsureChunkHashesLocked];
    if (!hasHashes)
        root->_hostDirtyBeforeHashInit = YES;

    uint8_t *bounce = NULL;
    size_t bounceCap = 0u;
    size_t done = 0u;
    while (done < len) {
        uint64_t stepStart = absStart + (uint64_t)done;
        size_t remain = len - done;
        size_t step = (remain > maxStep) ? maxStep : remain;
        /* Keep multi-step transfers aligned to 64 KiB chunk end boundaries so
         * interior chunks are never split across two bounce snapshots. */
        if (step < remain) {
            uint64_t stepEndRaw = stepStart + (uint64_t)step;
            uint64_t alignedEnd = (stepEndRaw / chunkSz) * chunkSz;
            if (alignedEnd > stepStart)
                step = (size_t)(alignedEnd - stepStart);
        }
        uint64_t stepEnd = stepStart + (uint64_t)step;

        uint8_t *b = KvmEnsureBounceBuf(&bounce, &bounceCap, step);
        const uint8_t *srcBuf = b ? b : ((const uint8_t *)ptr + location + done);
        if (b)
            memcpy(b, (const uint8_t *)ptr + location + done, step);

        if (![self kidoWriteOverflowBytes:srcBuf devOffset:stepStart length:step]) {
            KvmInvalidateChunkRange(root, stepStart, step);
            break;
        }

        KvmRangeSetRemove(&root->_gpuDirtyRanges, stepStart, stepEnd);

        if (hasHashes && b && root->_chunkHashesValid && root->_chunkHashes) {
            size_t first = (size_t)(stepStart / chunkSz);
            size_t last = (size_t)((stepEnd - 1ULL) / chunkSz);
            if (last >= root->_chunkHashCount)
                last = root->_chunkHashCount - 1u;
            for (size_t c = first; c <= last; c++) {
                uint64_t cStart = (uint64_t)c * chunkSz;
                uint64_t cLen = (uint64_t)root->_length - cStart;
                if (cLen > chunkSz)
                    cLen = chunkSz;
                uint64_t cEnd = cStart + cLen;
                if (cStart >= stepStart && cEnd <= stepEnd) {
                    const uint8_t *cPtr = b + (size_t)(cStart - stepStart);
                    root->_chunkHashes[c] = KvmChunkHash64(cPtr, (size_t)cLen);
                    KvmChunkSetValid(root, c);
                } else {
                    KvmInvalidateChunkRange(root, cStart, (size_t)cLen);
                }
            }
        } else {
            KvmInvalidateChunkRange(root, stepStart, step);
        }

        done += step;
    }

    free(bounce);
    pthread_mutex_unlock(&root->_overflowLock);
}

- (BOOL)kidoSyncNoCopyToSHM
{
    if (_isGuestDmabuf)
        return YES;
    if (_isOverflowShared) {
        if (_length == 0u)
            return YES;
        KidoVirtioMTLBuffer *root = _backingBuffer ? _backingBuffer : self;
        uint8_t *rootBase = (uint8_t *)[root kidoRawCPUContents];
        if (!rootBase)
            return YES;

        uint64_t absStart = [self kidoBaseOffset];
        uint64_t absEnd = absStart + (uint64_t)_length;
        if (absEnd > (uint64_t)root->_length)
            absEnd = (uint64_t)root->_length;
        if (absStart >= absEnd)
            return YES;

        pthread_mutex_lock(&root->_overflowLock);
        BOOL ok = YES;
        if (self == root && root->_overflowNeedsUpload) {
            ok = [root kidoUploadOverflowDeltaLocked:root
                                                 ptr:rootBase
                                           devOffset:0ULL
                                              length:(size_t)root->_length];
            if (ok)
                root->_overflowNeedsUpload = NO;
        } else if (_isNoCopy || root->_overflowNeedsUpload) {
            ok = [root kidoUploadOverflowDeltaLocked:root
                                                 ptr:(rootBase + absStart)
                                           devOffset:absStart
                                              length:(size_t)(absEnd - absStart)];
        } else {
            KvmByteRangeSet toUpload;
            KvmRangeSetInit(&toUpload);
            BOOL collected = KvmRangeSetCollectIntersection(&root->_exposedRanges, absStart, absEnd, &toUpload);
            if (!collected) {
                if (KvmRangeSetOverlaps(&root->_exposedRanges, absStart, absEnd)) {
                    ok = [root kidoUploadOverflowDeltaLocked:root
                                                         ptr:(rootBase + absStart)
                                                   devOffset:absStart
                                                      length:(size_t)(absEnd - absStart)];
                }
            } else {
                for (size_t i = 0u; i < toUpload.count; i++) {
                    uint64_t s = toUpload.items[i].start;
                    uint64_t e = toUpload.items[i].end;
                    if (![root kidoUploadOverflowDeltaLocked:root
                                                         ptr:(rootBase + s)
                                                   devOffset:s
                                                      length:(size_t)(e - s)]) {
                        ok = NO;
                        break;
                    }
                }
            }
            KvmRangeSetDestroy(&toUpload);
        }
        pthread_mutex_unlock(&root->_overflowLock);
        return ok;
    }
    if (_isNoCopy && _noCopyPtr && _contents && _length > 0) {
        memcpy(_contents, _noCopyPtr, _length);
    }
    return YES;
}

- (void)kidoNoteOverflowGPUCommit
{
    if (!_isOverflowShared || _length == 0u)
        return;
    KidoVirtioMTLBuffer *root = _backingBuffer ? _backingBuffer : self;
    uint64_t absStart = [self kidoBaseOffset];
    uint64_t absEnd = absStart + (uint64_t)_length;
    if (absEnd > (uint64_t)root->_length)
        absEnd = (uint64_t)root->_length;
    if (absStart >= absEnd)
        return;

    pthread_mutex_lock(&root->_overflowLock);
    root->_gpuWriteGen++;
    if (!root->_chunkHashesValid)
        root->_hostDirtyBeforeHashInit = YES;
    if (!KvmRangeSetAdd(&root->_gpuDirtyRanges, absStart, absEnd)) {
        /* Conservatively mark full root GPU-dirty on range-set OOM. */
        root->_gpuDirtyRanges.count = 0u;
        root->_gpuDirtyRanges.items[0].start = 0ULL;
        root->_gpuDirtyRanges.items[0].end = (uint64_t)root->_length;
        root->_gpuDirtyRanges.count = 1u;
    }
    pthread_mutex_unlock(&root->_overflowLock);
}

- (BOOL)kidoOverflowNeedsSyncReadback
{
    if (_isGuestDmabuf)
        return NO;
    if (!_isOverflowShared)
        return (!_iosurfaceReadOnly && !_noCopyReadOnly);
    if (_iosurfaceReadOnly || _noCopyReadOnly || _length == 0u)
        return NO;
    KidoVirtioMTLBuffer *root = _backingBuffer ? _backingBuffer : self;
    uint64_t absStart = [self kidoBaseOffset];
    uint64_t absEnd = absStart + (uint64_t)_length;
    if (absEnd > (uint64_t)root->_length)
        absEnd = (uint64_t)root->_length;
    pthread_mutex_lock(&root->_overflowLock);
    BOOL exposed = _isNoCopy || KvmRangeSetOverlaps(&root->_exposedRanges, absStart, absEnd);
    pthread_mutex_unlock(&root->_overflowLock);
    return exposed;
}

- (BOOL)kidoSyncSHMToNoCopy
{
    if (_isGuestDmabuf)
        return YES;
    if (_isOverflowShared) {
        if (_length == 0u || _iosurfaceReadOnly || _noCopyReadOnly)
            return YES;
        KidoVirtioMTLBuffer *root = _backingBuffer ? _backingBuffer : self;
        uint8_t *rootBase = (uint8_t *)[root kidoRawCPUContents];
        if (!rootBase)
            return YES;

        uint64_t absStart = [self kidoBaseOffset];
        uint64_t absEnd = absStart + (uint64_t)_length;
        if (absEnd > (uint64_t)root->_length)
            absEnd = (uint64_t)root->_length;
        if (absStart >= absEnd)
            return YES;

        pthread_mutex_lock(&root->_overflowLock);
        BOOL ok = YES;
        KvmByteRangeSet dirtyRanges;
        KvmRangeSetInit(&dirtyRanges);
        BOOL collectedDirty = KvmRangeSetCollectIntersection(&root->_gpuDirtyRanges, absStart, absEnd, &dirtyRanges);
        if (!collectedDirty) {
            if (KvmRangeSetOverlaps(&root->_gpuDirtyRanges, absStart, absEnd) &&
                (_isNoCopy || KvmRangeSetOverlaps(&root->_exposedRanges, absStart, absEnd))) {
                ok = [root kidoReadOverflowDeltaLocked:root
                                                   dst:(rootBase + absStart)
                                             devOffset:absStart
                                                length:(size_t)(absEnd - absStart)];
                if (ok)
                    KvmRangeSetRemove(&root->_gpuDirtyRanges, absStart, absEnd);
            }
        } else {
            for (size_t i = 0u; i < dirtyRanges.count && ok; i++) {
                uint64_t ds = dirtyRanges.items[i].start;
                uint64_t de = dirtyRanges.items[i].end;
                if (_isNoCopy) {
                    if (![root kidoReadOverflowDeltaLocked:root
                                                       dst:(rootBase + ds)
                                                 devOffset:ds
                                                    length:(size_t)(de - ds)]) {
                        ok = NO;
                        break;
                    }
                    KvmRangeSetRemove(&root->_gpuDirtyRanges, ds, de);
                } else {
                    KvmByteRangeSet expDirty;
                    KvmRangeSetInit(&expDirty);
                    BOOL collectedExp = KvmRangeSetCollectIntersection(&root->_exposedRanges, ds, de, &expDirty);
                    if (!collectedExp) {
                        if (KvmRangeSetOverlaps(&root->_exposedRanges, ds, de)) {
                            if (![root kidoReadOverflowDeltaLocked:root
                                                               dst:(rootBase + ds)
                                                         devOffset:ds
                                                            length:(size_t)(de - ds)]) {
                                ok = NO;
                            } else {
                                KvmRangeSetRemove(&root->_gpuDirtyRanges, ds, de);
                            }
                        }
                    } else {
                        for (size_t j = 0u; j < expDirty.count; j++) {
                            uint64_t s = expDirty.items[j].start;
                            uint64_t e = expDirty.items[j].end;
                            if (![root kidoReadOverflowDeltaLocked:root
                                                               dst:(rootBase + s)
                                                         devOffset:s
                                                            length:(size_t)(e - s)]) {
                                ok = NO;
                                break;
                            }
                            KvmRangeSetRemove(&root->_gpuDirtyRanges, s, e);
                        }
                    }
                    KvmRangeSetDestroy(&expDirty);
                }
            }
        }
        KvmRangeSetDestroy(&dirtyRanges);
        pthread_mutex_unlock(&root->_overflowLock);
        return ok;
    }
    if (_isNoCopy && _noCopyPtr && _contents && _length > 0 && !_iosurfaceReadOnly && !_noCopyReadOnly) {
        memcpy(_noCopyPtr, _contents, _length);
    }
    return YES;
}

@end
