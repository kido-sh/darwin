/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoMetalInternal.h"
#include <mach/mach_time.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

enum {
    kCmdErrorBufCap         = 512,
    kFlushBatchCap          = 32,
    kUserCompletionSpinUs   = 250,
    kKidoSubmitFinal        = 0,
    kKidoSubmitDeferWait    = 1,
    kKidoSubmitIntermediate = 2,
    kInitPendingCap         = 16,
    kInitHandlerCap         = 4,
    kMinHeapStream          = 4096,
    kNsPerUs                = 1000,
};

static const double kSecPerNs = 1e-9;
static const double kNsPerSec = 1e9;

static inline void
KidoCpuYield(void)
{
#if defined(__aarch64__)
    asm volatile("yield" ::: "memory");
#else
    asm volatile("" ::: "memory");
#endif
}

static uint64_t
KidoUsToMachTicks(uint64_t us)
{
    static mach_timebase_info_data_t sTimebase;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        mach_timebase_info(&sTimebase);
        if (sTimebase.numer == 0 || sTimebase.denom == 0) {
            sTimebase.numer = 1;
            sTimebase.denom = 1;
        }
    });
    uint64_t ns = us * (uint64_t)kNsPerUs;
    return (uint64_t)(((__uint128_t)ns * sTimebase.denom) / sTimebase.numer);
}

typedef struct {
    KidoMTLCommandBuffer *cb;
    uint64_t seq;
    BOOL needAsync;
} KidoFlushedItem;

static double
KidoNowSeconds(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_UPTIME_RAW, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * kSecPerNs;
}

static NSInteger
KidoMapCommandBufferErrorCode(kern_return_t kr, int32_t status)
{
    if (status == KMTL_ERR_DEV_REMOVED ||
        kr == kIOReturnNotAttached ||
        kr == kIOReturnNoDevice)
        return MTLCommandBufferErrorDeviceRemoved;
    if (kr == kIOReturnTimeout)
        return MTLCommandBufferErrorTimeout;
    if (status == KMTL_ERR_NOMEM)
        return MTLCommandBufferErrorOutOfMemory;
    if (status == KMTL_ERR_PERM)
        return MTLCommandBufferErrorNotPermitted;
    return MTLCommandBufferErrorInternal;
}

/* --- KidoMTLCommandQueue --- */

@implementation KidoMTLCommandQueue

- (instancetype)initWithDevice:(KidoMTLDevice *)device
                        handle:(uint64_t)handle
                completionSlot:(uint32_t)slotIndex
                    generation:(uint32_t)generation
{
    self = [super init];
    if (self) {
        _device = [device retain];
        _handle = handle;
        if (slotIndex > 0 && generation > 0) {
            _compSlot = [device kidoCompletionSlotAtIndex:slotIndex];
            _compGeneration = _compSlot ? generation : 0;
        }
        _dispatchQueue = dispatch_queue_create("sh.kido.metal.cmdq", DISPATCH_QUEUE_SERIAL);
        pthread_mutex_init(&_submitLock, NULL);
        pthread_cond_init(&_submitCond, NULL);
    }
    return self;
}

- (instancetype)initWithDevice:(KidoMTLDevice *)device handle:(uint64_t)handle
{
    return [self initWithDevice:device handle:handle completionSlot:0 generation:0];
}

- (void)dealloc
{
    /*
     * Do NOT dispatch_sync(_dispatchQueue, ^{}): the final async wait block on _dispatchQueue
     * can release the last reference to cb -> _queue, invoking dealloc on _dispatchQueue itself.
     */
    if (_dispatchQueue) {
        dispatch_release(_dispatchQueue);
        _dispatchQueue = NULL;
    }
    pthread_mutex_lock(&_submitLock);
    free(_pending);
    _pending = NULL;
    _pendingCount = 0;
    _pendingCap = 0;
    pthread_mutex_unlock(&_submitLock);
    pthread_cond_destroy(&_submitCond);
    pthread_mutex_destroy(&_submitLock);

    if (_device && _handle != 0) {
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_DESTROY_QUEUE;
        req.handle = _handle;
        [_device rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        _handle = 0;
    }
    [_label release];
    [_device release];
    [super dealloc];
}

- (BOOL)kidoAppendPendingLocked:(KidoMTLCommandBuffer *)cb ready:(BOOL)ready
{
    if (_pendingCount == _pendingCap) {
        size_t nc = _pendingCap ? (_pendingCap * 2) : kInitPendingCap;
        if (nc < _pendingCap)
            return NO;
        KidoPendingCommandBuffer *np = (KidoPendingCommandBuffer *)realloc(
            _pending, sizeof(KidoPendingCommandBuffer) * nc);
        if (!np)
            return NO;
        _pending = np;
        _pendingCap = nc;
    }
    _pending[_pendingCount].cb = cb;
    _pending[_pendingCount].ready = ready;
    _pending[_pendingCount].waitingOnEvent = NO;
    _pendingCount++;
    return YES;
}

/*
 * Pops and submits ready heads in fixed stack-allocated batches (zero heap allocation -> no OOM leak).
 * If the head has an unsatisfied encodeWaitForEvent:, defers asynchronously via notifyListener so we
 * never block while holding _submitLock or before dispatching earlier async waiters.
 * Must be called with _submitLock held; returns with _submitLock unlocked.
 */
- (void)kidoFlushAndUnlock
{
    for (;;) {
        KidoFlushedItem batch[kFlushBatchCap];
        size_t count = 0;
        KidoMTLSharedEvent *deferredEvent = nil;
        uint64_t deferredValue = 0;
        KidoMTLCommandBuffer *deferredCB = nil;
        KidoMTLCommandBuffer *interCB = nil;
        uint64_t interSeq = 0;
        NSArray *interSigs = nil;
        BOOL interFail = NO;

        while (count < kFlushBatchCap && _pendingCount > 0 && _pending[0].ready) {
            if (_pending[0].waitingOnEvent)
                break;
            KidoMTLCommandBuffer *head = _pending[0].cb;
            id waitEvObj = nil;
            uint64_t waitVal = 0;
            uint64_t sliceSeq = 0;
            NSArray *sliceSigs = nil;
            BOOL sliceFail = NO;
            int act = [head kidoPrepareNextSubmissionWithWaitEvent:&waitEvObj
                                                         waitValue:&waitVal
                                                      interSeqOut:&sliceSeq
                                                    interSigsOut:&sliceSigs
                                                    interFailOut:&sliceFail];
            if (act == kKidoSubmitDeferWait) {
                _pending[0].waitingOnEvent = YES;
                deferredEvent = (KidoMTLSharedEvent *)waitEvObj;
                deferredValue = waitVal;
                deferredCB = [head retain];
                break;
            }
            if (act == kKidoSubmitIntermediate) {
                _pending[0].waitingOnEvent = YES;
                interCB = [head retain];
                interSeq = sliceSeq;
                interSigs = sliceSigs;
                interFail = sliceFail;
                break;
            }

            _pendingCount--;
            if (_pendingCount > 0)
                memmove(&_pending[0], &_pending[1], _pendingCount * sizeof(KidoPendingCommandBuffer));

            uint64_t seq = 0;
            BOOL asyncNeeded = [head kidoSubmitOnHostAndCheckNeedsAsyncWait:&seq];
            batch[count].cb = head;
            batch[count].seq = seq;
            batch[count].needAsync = asyncNeeded;
            count++;
        }

        BOOL moreReady = (!deferredEvent && !interCB && _pendingCount > 0 && _pending[0].ready && !_pending[0].waitingOnEvent);
        if (count > 0)
            pthread_cond_broadcast(&_submitCond);
        pthread_mutex_unlock(&_submitLock);

        for (size_t i = 0; i < count; i++) {
            if (batch[i].needAsync)
                [batch[i].cb kidoStartAsyncWaitWithSeq:batch[i].seq];
            [batch[i].cb release];
        }

        if (interCB) {
            [self retain];
            dispatch_async([self kidoDispatchQueue], ^{
                @autoreleasepool {
                    [interCB kidoCompleteIntermediateSliceSeq:interSeq
                                                      signals:interSigs
                                                 submitFailed:interFail];
                    [interSigs release];
                    [self kidoResumeAfterEventForCommandBuffer:interCB];
                    [interCB release];
                    [self release];
                }
            });
            return;
        }

        if (deferredEvent) {
            [self retain];
            [deferredEvent notifyListener:nil atValue:deferredValue block:^(id ev, uint64_t v) {
                (void)ev;
                (void)v;
                [self kidoResumeAfterEventForCommandBuffer:deferredCB];
                [deferredCB release];
                [self release];
            }];
            [deferredEvent release];
            return;
        }

        if (!moreReady)
            return;
        pthread_mutex_lock(&_submitLock);
    }
}

- (void)kidoResumeAfterEventForCommandBuffer:(KidoMTLCommandBuffer *)cb
{
    pthread_mutex_lock(&_submitLock);
    if (_pendingCount > 0 && _pending[0].cb == cb)
        _pending[0].waitingOnEvent = NO;
    [self kidoFlushAndUnlock];
}

/* Strict lock order everywhere: _submitLock -> cb->_lock. */
- (void)kidoEnqueueCommandBuffer:(KidoMTLCommandBuffer *)cb
{
    [cb retain];
    pthread_mutex_lock(&_submitLock);
    if ([cb kidoMarkEnqueuedLocked]) {
        BOOL found = NO;
        for (size_t i = 0; i < _pendingCount; i++) {
            if (_pending[i].cb == cb) {
                found = YES;
                break;
            }
        }
        if (!found)
            [self kidoAppendPendingLocked:cb ready:NO];
    }
    pthread_mutex_unlock(&_submitLock);
    [cb release];
}

- (void)kidoRemoveUncommittedCommandBuffer:(KidoMTLCommandBuffer *)cb
{
    pthread_mutex_lock(&_submitLock);
    BOOL removed = NO;
    for (size_t i = 0; i < _pendingCount; i++) {
        if (_pending[i].cb == cb && !_pending[i].ready) {
            _pendingCount--;
            if (i < _pendingCount)
                memmove(&_pending[i], &_pending[i + 1], (_pendingCount - i) * sizeof(KidoPendingCommandBuffer));
            removed = YES;
            break;
        }
    }
    if (removed)
        pthread_cond_broadcast(&_submitCond);
    [self kidoFlushAndUnlock];
}

- (void)kidoCommitCommandBuffer:(KidoMTLCommandBuffer *)cb
{
    [cb retain];
    pthread_mutex_lock(&_submitLock);
    if (![cb kidoMarkCommittedLocked]) {
        pthread_mutex_unlock(&_submitLock);
        [cb release];
        return;
    }

    BOOL found = NO;
    for (size_t i = 0; i < _pendingCount; i++) {
        if (_pending[i].cb == cb) {
            if (!_pending[i].ready) {
                [cb retain];
                _pending[i].ready = YES;
            }
            found = YES;
            break;
        }
    }
    if (!found) {
        [cb retain];
        if (![self kidoAppendPendingLocked:cb ready:YES]) {
            /* Preserve FIFO ordering on OOM by waiting for earlier enqueued CBs to drain. */
            while (_pendingCount > 0)
                pthread_cond_wait(&_submitCond, &_submitLock);
            uint64_t seq = 0;
            BOOL asyncNeeded = [cb kidoSubmitOnHostAndCheckNeedsAsyncWait:&seq];
            pthread_cond_broadcast(&_submitCond);
            pthread_mutex_unlock(&_submitLock);
            if (asyncNeeded)
                [cb kidoStartAsyncWaitWithSeq:seq];
            [cb release];
            [cb release];
            return;
        }
    }

    [self kidoFlushAndUnlock];
    [cb release];
}

- (void)kidoWaitUntilSubmitted:(KidoMTLCommandBuffer *)cb
{
    pthread_mutex_lock(&_submitLock);
    while (![cb kidoIsSubmittedToHost])
        pthread_cond_wait(&_submitCond, &_submitLock);
    pthread_mutex_unlock(&_submitLock);
}

- (uint64_t)kidoHandle { return _handle; }
- (dispatch_queue_t)kidoDispatchQueue { return _dispatchQueue; }
- (uint64_t)kidoLastSubmittedSeq { return __atomic_load_n(&_lastSubmittedSeq, __ATOMIC_ACQUIRE); }
- (void)kidoRecordSubmittedSeq:(uint64_t)seq
{
    uint64_t cur = __atomic_load_n(&_lastSubmittedSeq, __ATOMIC_RELAXED);
    while (seq > cur) {
        if (__atomic_compare_exchange_n(&_lastSubmittedSeq, &cur, seq, 0,
                                        __ATOMIC_RELEASE, __ATOMIC_RELAXED))
            break;
    }
}
- (uint64_t)kidoCompletedSeq
{
    uint64_t localSeq = __atomic_load_n(&_completedSeq, __ATOMIC_ACQUIRE);
    if (_compSlot) {
        uint64_t hwSeq = __atomic_load_n(&_compSlot->completed_seq, __ATOMIC_ACQUIRE);
        uint32_t gen = __atomic_load_n(&_compSlot->generation, __ATOMIC_ACQUIRE);
        int32_t err = __atomic_load_n(&_compSlot->last_error, __ATOMIC_RELAXED);
        if (gen == _compGeneration && err == KMTL_OK && hwSeq > localSeq)
            return hwSeq;
    }
    return localSeq;
}
- (void)kidoAdvanceCompletedSeq:(uint64_t)seq
{
    uint64_t cur = __atomic_load_n(&_completedSeq, __ATOMIC_RELAXED);
    while (seq > cur) {
        if (__atomic_compare_exchange_n(&_completedSeq, &cur, seq, 0,
                                        __ATOMIC_RELEASE, __ATOMIC_RELAXED))
            break;
    }
}

- (BOOL)kidoPollCompletionNowForSeq:(uint64_t)seq
                        elidedEmpty:(BOOL)elidedEmpty
                          outStatus:(MTLCommandBufferStatus *)outStatus
                       outErrorCode:(int32_t *)outErrorCode
                        outGpuStart:(double *)outGpuStart
                          outGpuEnd:(double *)outGpuEnd
{
    const struct kmtl_queue_completion *slot = _compSlot;
    if (!slot || seq == 0)
        return NO;

    uint64_t hwSeq = __atomic_load_n(&slot->completed_seq, __ATOMIC_ACQUIRE);
    uint32_t gen = __atomic_load_n(&slot->generation, __ATOMIC_ACQUIRE);
    int32_t lastErr = __atomic_load_n(&slot->last_error, __ATOMIC_RELAXED);

    if (gen != _compGeneration) {
        if (lastErr == KMTL_ERR_DEV_REMOVED) {
            [_device kidoMarkRemoved];
            if (outStatus) *outStatus = MTLCommandBufferStatusError;
            if (outErrorCode) *outErrorCode = KMTL_ERR_DEV_REMOVED;
            if (outGpuStart) *outGpuStart = 0.0;
            if (outGpuEnd) *outGpuEnd = 0.0;
            return YES;
        }
        return NO;
    }

    if (hwSeq < seq) {
        if (lastErr == KMTL_ERR_DEV_REMOVED) {
            [_device kidoMarkRemoved];
            if (outStatus) *outStatus = MTLCommandBufferStatusError;
            if (outErrorCode) *outErrorCode = KMTL_ERR_DEV_REMOVED;
            if (outGpuStart) *outGpuStart = 0.0;
            if (outGpuEnd) *outGpuEnd = 0.0;
            return YES;
        }
        return NO;
    }

    uint64_t errSeq = __atomic_load_n(&slot->error_seq, __ATOMIC_RELAXED);
    if (lastErr == KMTL_ERR_DEV_REMOVED) {
        [_device kidoMarkRemoved];
        if (outStatus) *outStatus = MTLCommandBufferStatusError;
        if (outErrorCode) *outErrorCode = KMTL_ERR_DEV_REMOVED;
        if (outGpuStart) *outGpuStart = 0.0;
        if (outGpuEnd) *outGpuEnd = 0.0;
        return YES;
    }

    if (lastErr != KMTL_OK && errSeq > 0 && errSeq <= seq) {
        if (!elidedEmpty)
            return NO; /* Fall back to WAIT_QUEUE for exact per-seq error string. */
        /* Prior CB failed on GPU, queue drained past seq; elided empty sync CB succeeds. */
    } else {
        [self kidoAdvanceCompletedSeq:hwSeq];
    }

    if (outStatus) *outStatus = MTLCommandBufferStatusCompleted;
    if (outErrorCode) *outErrorCode = KMTL_OK;
    if (outGpuStart) *outGpuStart = (double)__atomic_load_n(&slot->gpu_start_ns, __ATOMIC_RELAXED) * kSecPerNs;
    if (outGpuEnd) *outGpuEnd = (double)__atomic_load_n(&slot->gpu_end_ns, __ATOMIC_RELAXED) * kSecPerNs;
    return YES;
}

- (BOOL)kidoWaitCompletionFastForSeq:(uint64_t)seq
                         elidedEmpty:(BOOL)elidedEmpty
                           outStatus:(MTLCommandBufferStatus *)outStatus
                        outErrorCode:(int32_t *)outErrorCode
                         outGpuStart:(double *)outGpuStart
                           outGpuEnd:(double *)outGpuEnd
{
    if (!_compSlot || seq == 0)
        return NO;

    /* 1. Immediate lockless BAR4 check (~5 ns, zero VM exit). */
    if ([self kidoPollCompletionNowForSeq:seq
                              elidedEmpty:elidedEmpty
                                outStatus:outStatus
                             outErrorCode:outErrorCode
                              outGpuStart:outGpuStart
                                outGpuEnd:outGpuEnd])
        return YES;

    /* 2. Bounded ~40 us userspace spin on cache-coherent BAR4 slot (~100-300 ns wakeup). */
    uint64_t deadline = mach_absolute_time() + KidoUsToMachTicks(kUserCompletionSpinUs);
    const struct kmtl_queue_completion *slot = _compSlot;
    for (;;) {
        uint64_t hwSeq = __atomic_load_n(&slot->completed_seq, __ATOMIC_ACQUIRE);
        uint32_t gen = __atomic_load_n(&slot->generation, __ATOMIC_ACQUIRE);
        if (hwSeq >= seq || gen != _compGeneration) {
            return [self kidoPollCompletionNowForSeq:seq
                                         elidedEmpty:elidedEmpty
                                           outStatus:outStatus
                                        outErrorCode:outErrorCode
                                         outGpuStart:outGpuStart
                                           outGpuEnd:outGpuEnd];
        }
        if (mach_absolute_time() >= deadline)
            return NO;
        KidoCpuYield();
    }
}
- (id)device { return _device; }

- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label
{
    if (_label != label) {
        [_label release];
        _label = [label copy];
    }
}

- (id)commandBuffer
{
    return [[[KidoMTLCommandBuffer alloc] initWithQueue:self
                                     retainedReferences:YES
                                           errorOptions:MTLCommandBufferErrorOptionNone] autorelease];
}

- (id)commandBufferWithUnretainedReferences
{
    return [[[KidoMTLCommandBuffer alloc] initWithQueue:self
                                     retainedReferences:NO
                                           errorOptions:MTLCommandBufferErrorOptionNone] autorelease];
}

- (id)commandBufferWithDescriptor:(MTLCommandBufferDescriptor *)descriptor
{
    BOOL retainRefs = descriptor ? descriptor.retainedReferences : YES;
    MTLCommandBufferErrorOption errOpts = descriptor ? descriptor.errorOptions : MTLCommandBufferErrorOptionNone;
    return [[[KidoMTLCommandBuffer alloc] initWithQueue:self
                                     retainedReferences:retainRefs
                                           errorOptions:errOpts] autorelease];
}

- (void)insertDebugCaptureBoundary {}
- (void)addResidencySet:(id)residencySet { (void)residencySet; }
- (void)addResidencySets:(const id *)residencySets count:(NSUInteger)count { (void)residencySets; (void)count; }
- (void)removeResidencySet:(id)residencySet { (void)residencySet; }
- (void)removeResidencySets:(const id *)residencySets count:(NSUInteger)count { (void)residencySets; (void)count; }

@end

/* --- KidoMTLCommandBuffer Helpers --- */

@interface KidoWriteBackOp : NSObject {
@public
    KidoMTLBuffer *buffer;
    NSUInteger offset;
    NSUInteger length;
}
@end

@implementation KidoWriteBackOp
- (void)dealloc { [buffer release]; [super dealloc]; }
@end

@interface KidoEventOp : NSObject {
@public
    BOOL isWait;
    size_t streamOffset;
    KidoMTLSharedEvent *event;
    uint64_t value;
}
@end

@implementation KidoEventOp
- (void)dealloc { [event release]; [super dealloc]; }
@end

@interface KidoPresentOp : NSObject {
@public
    id drawable;
    uint64_t surfaceHandle;
    uint64_t drawableId;
    uint32_t flags;
    uint64_t targetTimeNs;
    uint64_t minDurationNs;
}
@end

@implementation KidoPresentOp
- (void)dealloc { [drawable release]; [super dealloc]; }
@end

/* --- KidoMTLCommandBuffer --- */

@implementation KidoMTLCommandBuffer

- (instancetype)initWithQueue:(KidoMTLCommandQueue *)queue
           retainedReferences:(BOOL)retainedReferences
                 errorOptions:(MTLCommandBufferErrorOption)errorOptions
{
    self = [super init];
    if (self) {
        _queue = [queue retain];
        _device = [(KidoMTLDevice *)[queue device] retain];
        _retainedReferences = retainedReferences;
        _errorOptions = errorOptions;
        _status = MTLCommandBufferStatusNotEnqueued;
        _stream = _inlineStream;
        _streamCap = sizeof(_inlineStream);
        pthread_mutex_init(&_lock, NULL);
    }
    return self;
}

- (void)dealloc
{
    if (_enqueued && !_committed && _queue)
        [_queue kidoRemoveUncommittedCommandBuffer:self];

    for (size_t i = 0; i < _scheduledCount; i++)
        Block_release(_scheduledHandlers[i]);
    free(_scheduledHandlers);
    for (size_t i = 0; i < _completedCount; i++)
        Block_release(_completedHandlers[i]);
    free(_completedHandlers);

    if (_stream && _stream != _inlineStream)
        free(_stream);
    if (_doneGroup)
        dispatch_release(_doneGroup);
    pthread_mutex_destroy(&_lock);
    for (uint8_t i = 0; i < _inlineRetainedCount; i++)
        [_inlineRetained[i] release];
    [_presentOps release];
    [_signalEvents release];
    [_eventSteps release];
    [_writeBackOps release];
    [_syncInBuffers release];
    [_retainedObjects release];
    [_error release];
    [_label release];
    [_queue release];
    [_device release];
    [super dealloc];
}

- (id)device { return _device; }
- (id)commandQueue { return _queue; }
- (BOOL)retainedReferences { return _retainedReferences; }
- (MTLCommandBufferErrorOption)errorOptions { return _errorOptions; }
- (double)kernelStartTime { return _kernelStartTime; }
- (double)kernelEndTime { return _kernelEndTime; }
- (double)GPUStartTime { return _gpuStartTime; }
- (double)GPUEndTime { return _gpuEndTime; }
- (id)logs { return nil; }

- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label
{
    if (_label != label) {
        [_label release];
        _label = [label copy];
    }
}

- (MTLCommandBufferStatus)status
{
    MTLCommandBufferStatus fast = __atomic_load_n(&_status, __ATOMIC_ACQUIRE);
    if (fast == MTLCommandBufferStatusCompleted || fast == MTLCommandBufferStatusError)
        return fast;

    NSMutableArray *releaseRetained = nil;
    id inlineDrop[KMTL_INLINE_RETAIN];
    uint8_t inlineDropN = 0;
    pthread_mutex_lock(&_lock);
    MTLCommandBufferStatus s = _status;
    if (s == MTLCommandBufferStatusScheduled && _submittedToHost && !_submitFailed &&
        !_asyncWaitStarted && _commitSeq > 0 &&
        _scheduledCount == 0 && _completedCount == 0 && !_hasPresentedHandlers &&
        [_writeBackOps count] == 0 && [_signalEvents count] == 0) {
        MTLCommandBufferStatus pSt = MTLCommandBufferStatusScheduled;
        int32_t pErr = KMTL_OK;
        double gStart = 0.0, gEnd = 0.0;
        if ([_queue kidoPollCompletionNowForSeq:_commitSeq
                                    elidedEmpty:_elidedEmpty
                                      outStatus:&pSt
                                   outErrorCode:&pErr
                                    outGpuStart:&gStart
                                      outGpuEnd:&gEnd]) {
            if (pSt == MTLCommandBufferStatusCompleted) {
                s = MTLCommandBufferStatusCompleted;
                _gpuStartTime = gStart;
                _gpuEndTime = gEnd;
                _kernelEndTime = KidoNowSeconds();
                __atomic_store_n(&_status, s, __ATOMIC_RELEASE);
                __atomic_store_n(&_finalized, 1, __ATOMIC_RELEASE);
                inlineDropN = _inlineRetainedCount;
                for (uint8_t i = 0; i < inlineDropN; i++)
                    inlineDrop[i] = _inlineRetained[i];
                _inlineRetainedCount = 0;
                releaseRetained = _retainedObjects;
                _retainedObjects = nil;
            } else if (pSt == MTLCommandBufferStatusError) {
                s = MTLCommandBufferStatusError;
                NSInteger code = KidoMapCommandBufferErrorCode(KERN_SUCCESS, pErr);
                [_error release];
                _error = [KidoMakeError(MTLCommandBufferErrorDomain, code, NULL, 0,
                                        @"GPU device was removed") retain];
                _kernelEndTime = KidoNowSeconds();
                __atomic_store_n(&_status, s, __ATOMIC_RELEASE);
                __atomic_store_n(&_finalized, 1, __ATOMIC_RELEASE);
                inlineDropN = _inlineRetainedCount;
                for (uint8_t i = 0; i < inlineDropN; i++)
                    inlineDrop[i] = _inlineRetained[i];
                _inlineRetainedCount = 0;
                releaseRetained = _retainedObjects;
                _retainedObjects = nil;
            }
        } else if (_commitSeq <= [_queue kidoCompletedSeq]) {
            s = MTLCommandBufferStatusCompleted;
            _kernelEndTime = KidoNowSeconds();
            __atomic_store_n(&_status, s, __ATOMIC_RELEASE);
            __atomic_store_n(&_finalized, 1, __ATOMIC_RELEASE);
            inlineDropN = _inlineRetainedCount;
            for (uint8_t i = 0; i < inlineDropN; i++)
                inlineDrop[i] = _inlineRetained[i];
            _inlineRetainedCount = 0;
            releaseRetained = _retainedObjects;
            _retainedObjects = nil;
        }
    }
    pthread_mutex_unlock(&_lock);
    for (uint8_t i = 0; i < inlineDropN; i++)
        [inlineDrop[i] release];
    [releaseRetained release];
    return s;
}

- (NSError *)error
{
    pthread_mutex_lock(&_lock);
    NSError *e = [[_error retain] autorelease];
    pthread_mutex_unlock(&_lock);
    return e;
}

- (void)kidoRetainObject:(id)obj
{
    if (!obj)
        return;
    pthread_mutex_lock(&_lock);
    if (_retainedReferences && !_committed) {
        if (_inlineRetainedCount < KMTL_INLINE_RETAIN) {
            _inlineRetained[_inlineRetainedCount++] = [obj retain];
        } else {
            if (!_retainedObjects)
                _retainedObjects = [[NSMutableArray alloc] init];
            [_retainedObjects addObject:obj];
        }
    }
    pthread_mutex_unlock(&_lock);
}

- (void)kidoRecordSyncIn:(KidoMTLBuffer *)buf
{
    if (!buf || ![buf hasNoCopyPointer])
        return;
    pthread_mutex_lock(&_lock);
    if (!_committed) {
        if (!_syncInBuffers)
            _syncInBuffers = [[NSMutableArray alloc] init];
        if (![_syncInBuffers containsObject:buf])
            [_syncInBuffers addObject:buf];
    }
    pthread_mutex_unlock(&_lock);
}

- (void)kidoRecordWriteBack:(KidoMTLBuffer *)buf offset:(NSUInteger)offset length:(NSUInteger)length
{
    if (!buf || ![buf hasNoCopyPointer] || length == 0)
        return;
    pthread_mutex_lock(&_lock);
    if (!_committed) {
        if (!_writeBackOps)
            _writeBackOps = [[NSMutableArray alloc] init];
        BOOL dup = NO;
        NSUInteger n = [_writeBackOps count];
        for (NSUInteger i = 0; i < n; i++) {
            KidoWriteBackOp *ex = (KidoWriteBackOp *)[_writeBackOps objectAtIndex:i];
            if (ex->buffer == buf && ex->offset <= offset &&
                ex->length >= (offset - ex->offset) &&
                (ex->length - (offset - ex->offset)) >= length) {
                dup = YES;
                break;
            }
        }
        if (!dup) {
            KidoWriteBackOp *op = [[KidoWriteBackOp alloc] init];
            op->buffer = [buf retain];
            op->offset = offset;
            op->length = length;
            [_writeBackOps addObject:op];
            [op release];
        }
    }
    pthread_mutex_unlock(&_lock);
}

- (void)kidoAppendBytesLocked:(const void *)bytes length:(size_t)len
{
    if (len == 0 || _committed || _streamOverflow)
        return;
    if (len > KMTL_MAX_CMD_PAYLOAD || _streamLen > KMTL_MAX_CMD_PAYLOAD - len) {
        _streamOverflow = YES;
        return;
    }
    if (_streamLen + len > _streamCap) {
        size_t newCap = _streamCap >= kMinHeapStream ? (_streamCap * 2) : kMinHeapStream;
        while (newCap < _streamLen + len)
            newCap *= 2;
        if (newCap > KMTL_MAX_CMD_PAYLOAD)
            newCap = KMTL_MAX_CMD_PAYLOAD;
        uint8_t *nb = NULL;
        if (_stream == _inlineStream) {
            nb = (uint8_t *)malloc(newCap);
            if (nb && _streamLen > 0)
                memcpy(nb, _inlineStream, _streamLen);
        } else {
            nb = (uint8_t *)realloc(_stream, newCap);
        }
        if (!nb) {
            _streamOverflow = YES;
            return;
        }
        _stream = nb;
        _streamCap = newCap;
    }
    memcpy(_stream + _streamLen, bytes, len);
    _streamLen += len;
}

- (void)kidoAppendBytes:(const void *)bytes length:(size_t)len
{
    if (len == 0)
        return;
    pthread_mutex_lock(&_lock);
    [self kidoAppendBytesLocked:bytes length:len];
    pthread_mutex_unlock(&_lock);
}

- (void)kidoAppendCommand:(const void *)cmd length:(size_t)len
{
    [self kidoAppendBytes:cmd length:len];
}

- (void)kidoAppendCommand:(const void *)cmd headerLen:(size_t)hdrLen extra:(const void *)extra extraLen:(size_t)extraLen
{
    size_t padded = KidoAlign8(hdrLen + extraLen);
    size_t pad = padded - (hdrLen + extraLen);
    if (padded == 0)
        return;
    pthread_mutex_lock(&_lock);
    if (_committed || _streamOverflow) {
        pthread_mutex_unlock(&_lock);
        return;
    }
    if (padded > KMTL_MAX_CMD_PAYLOAD || _streamLen > KMTL_MAX_CMD_PAYLOAD - padded) {
        _streamOverflow = YES;
        pthread_mutex_unlock(&_lock);
        return;
    }
    if (_streamLen + padded > _streamCap) {
        size_t newCap = _streamCap >= kMinHeapStream ? (_streamCap * 2) : kMinHeapStream;
        while (newCap < _streamLen + padded)
            newCap *= 2;
        if (newCap > KMTL_MAX_CMD_PAYLOAD)
            newCap = KMTL_MAX_CMD_PAYLOAD;
        uint8_t *nb = NULL;
        if (_stream == _inlineStream) {
            nb = (uint8_t *)malloc(newCap);
            if (nb && _streamLen > 0)
                memcpy(nb, _inlineStream, _streamLen);
        } else {
            nb = (uint8_t *)realloc(_stream, newCap);
        }
        if (!nb) {
            _streamOverflow = YES;
            pthread_mutex_unlock(&_lock);
            return;
        }
        _stream = nb;
        _streamCap = newCap;
    }
    uint8_t *dst = _stream + _streamLen;
    if (hdrLen > 0)
        memcpy(dst, cmd, hdrLen);
    if (extra && extraLen > 0)
        memcpy(dst + hdrLen, extra, extraLen);
    if (pad > 0)
        memset(dst + hdrLen + extraLen, 0, pad);
    _streamLen += padded;
    pthread_mutex_unlock(&_lock);
}

- (BOOL)kidoMarkEnqueuedLocked
{
    pthread_mutex_lock(&_lock);
    BOOL did = NO;
    if (!_enqueued && !_committed) {
        _enqueued = YES;
        if (_status == MTLCommandBufferStatusNotEnqueued)
            __atomic_store_n(&_status, MTLCommandBufferStatusEnqueued, __ATOMIC_RELEASE);
        did = YES;
    }
    pthread_mutex_unlock(&_lock);
    return did;
}

- (BOOL)kidoMarkCommittedLocked
{
    pthread_mutex_lock(&_lock);
    if (_committed) {
        pthread_mutex_unlock(&_lock);
        return NO;
    }
    if (_presentOps && [_presentOps count] > 0) {
        NSUInteger n = [_presentOps count];
        for (NSUInteger i = 0; i < n; i++) {
            KidoPresentOp *op = (KidoPresentOp *)[_presentOps objectAtIndex:i];
            struct kmtl_cmd_present_drawable cmd;
            memset(&cmd, 0, sizeof(cmd));
            cmd.hdr.op = KMTL_CMD_PRESENT_DRAWABLE;
            cmd.hdr.size = (uint32_t)sizeof(cmd);
            cmd.surface_handle = op->surfaceHandle;
            cmd.drawable_id = op->drawableId;
            cmd.flags = op->flags;
            cmd.target_time_ns = op->targetTimeNs;
            cmd.min_duration_ns = op->minDurationNs;
            [self kidoAppendBytesLocked:&cmd length:sizeof(cmd)];
            if ([op->drawable respondsToSelector:@selector(kidoHasPresentedHandlers)] &&
                [(id<KidoMTLDrawableSPI>)op->drawable kidoHasPresentedHandlers]) {
                _hasPresentedHandlers = YES;
            }
        }
    }
    _committed = YES;
    _enqueued = YES;
    __atomic_store_n(&_status, MTLCommandBufferStatusCommitted, __ATOMIC_RELEASE);
    _kernelStartTime = KidoNowSeconds();
    pthread_mutex_unlock(&_lock);
    return YES;
}

- (void)enqueue
{
    [_queue kidoEnqueueCommandBuffer:self];
}

- (void)addScheduledHandler:(MTLCommandBufferHandler)block
{
    if (!block)
        return;
    MTLCommandBufferHandler copied = Block_copy(block);
    BOOL invokeNow = NO;

    pthread_mutex_lock(&_lock);
    if (_status >= MTLCommandBufferStatusScheduled) {
        invokeNow = YES;
    } else {
        if (_scheduledCount == _scheduledCap) {
            size_t nc = _scheduledCap ? (_scheduledCap * 2) : kInitHandlerCap;
            MTLCommandBufferHandler *na = (MTLCommandBufferHandler *)realloc(
                _scheduledHandlers, sizeof(MTLCommandBufferHandler) * nc);
            if (na) {
                _scheduledHandlers = na;
                _scheduledCap = nc;
            }
        }
        if (_scheduledCount < _scheduledCap) {
            _scheduledHandlers[_scheduledCount++] = copied;
            copied = NULL;
        }
    }
    pthread_mutex_unlock(&_lock);

    if (invokeNow && copied) {
        [self retain];
        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            @autoreleasepool {
                copied(self);
                Block_release(copied);
                [self release];
            }
        });
    } else if (copied) {
        Block_release(copied);
    }
}

- (void)addCompletedHandler:(MTLCommandBufferHandler)block
{
    if (!block)
        return;
    MTLCommandBufferHandler copied = Block_copy(block);
    BOOL invokeNow = NO;
    BOOL startAsync = NO;
    uint64_t seq = 0;

    pthread_mutex_lock(&_lock);
    if (_status == MTLCommandBufferStatusCompleted || _status == MTLCommandBufferStatusError) {
        invokeNow = YES;
    } else {
        if (_completedCount == _completedCap) {
            size_t nc = _completedCap ? (_completedCap * 2) : kInitHandlerCap;
            MTLCommandBufferHandler *na = (MTLCommandBufferHandler *)realloc(
                _completedHandlers, sizeof(MTLCommandBufferHandler) * nc);
            if (na) {
                _completedHandlers = na;
                _completedCap = nc;
            }
        }
        if (_completedCount < _completedCap) {
            _completedHandlers[_completedCount++] = copied;
            copied = NULL;
            if (_submittedToHost && !_submitFailed && !_asyncWaitStarted && _commitSeq > 0) {
                _asyncWaitStarted = YES;
                if (!_doneGroup)
                    _doneGroup = dispatch_group_create();
                if (!_doneGroupEntered) {
                    _doneGroupEntered = YES;
                    dispatch_group_enter(_doneGroup);
                }
                seq = _commitSeq;
                startAsync = YES;
            }
        }
    }
    pthread_mutex_unlock(&_lock);

    if (startAsync)
        [self kidoStartAsyncWaitWithSeq:seq];

    if (invokeNow && copied) {
        [self retain];
        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            @autoreleasepool {
                copied(self);
                Block_release(copied);
                [self release];
            }
        });
    } else if (copied) {
        Block_release(copied);
    }
}

- (BOOL)kidoIsSubmittedToHost
{
    pthread_mutex_lock(&_lock);
    BOOL s = _submittedToHost;
    pthread_mutex_unlock(&_lock);
    return s;
}

- (void)kidoFinalizeWithStatus:(MTLCommandBufferStatus)finalStatus
                         error:(NSError *)err
                      gpuStart:(double)gpuStart
                        gpuEnd:(double)gpuEnd
{
    double kernEnd = KidoNowSeconds();

    NSArray *wbList = nil;
    NSArray *sigList = nil;
    NSArray *presList = nil;
    NSMutableArray *releaseRetained = nil;
    id inlineDrop[KMTL_INLINE_RETAIN];
    uint8_t inlineDropN = 0;
    MTLCommandBufferHandler *schedList = NULL;
    size_t schedN = 0;
    MTLCommandBufferHandler *compList = NULL;
    size_t compN = 0;

    pthread_mutex_lock(&_lock);
    wbList = _writeBackOps;
    _writeBackOps = nil;
    sigList = _signalEvents;
    _signalEvents = nil;
    presList = _presentOps;
    _presentOps = nil;
    pthread_mutex_unlock(&_lock);

    if (finalStatus == MTLCommandBufferStatusCompleted) {
        NSUInteger wbCount = [wbList count];
        for (NSUInteger i = 0; i < wbCount; i++) {
            KidoWriteBackOp *op = (KidoWriteBackOp *)[wbList objectAtIndex:i];
            [op->buffer syncToNoCopyOffset:op->offset length:op->length];
        }
    }
    [wbList release];

    pthread_mutex_lock(&_lock);
    _kernelEndTime = kernEnd;
    _gpuStartTime = gpuStart;
    _gpuEndTime = gpuEnd;
    if (err) {
        [_error release];
        _error = err;
    }
    __atomic_store_n(&_status, finalStatus, __ATOMIC_RELEASE);
    schedList = _scheduledHandlers;
    schedN = _scheduledCount;
    _scheduledHandlers = NULL;
    _scheduledCount = 0;
    _scheduledCap = 0;
    compList = _completedHandlers;
    compN = _completedCount;
    _completedHandlers = NULL;
    _completedCount = 0;
    _completedCap = 0;
    inlineDropN = _inlineRetainedCount;
    for (uint8_t i = 0; i < inlineDropN; i++)
        inlineDrop[i] = _inlineRetained[i];
    _inlineRetainedCount = 0;
    releaseRetained = _retainedObjects;
    _retainedObjects = nil;
    pthread_mutex_unlock(&_lock);

    if (finalStatus == MTLCommandBufferStatusCompleted) {
        NSUInteger sigCount = [sigList count];
        for (NSUInteger i = 0; i < sigCount; i++) {
            KidoEventOp *op = (KidoEventOp *)[sigList objectAtIndex:i];
            op->event.signaledValue = op->value;
        }
        NSUInteger presCount = [presList count];
        for (NSUInteger i = 0; i < presCount; i++) {
            KidoPresentOp *op = (KidoPresentOp *)[presList objectAtIndex:i];
            if ([op->drawable respondsToSelector:@selector(kidoInvokePresentedHandlersWithTime:)]) {
                [(id<KidoMTLDrawableSPI>)op->drawable kidoInvokePresentedHandlersWithTime:kernEnd];
            }
        }
    }
    [sigList release];
    [presList release];

    for (size_t i = 0; i < schedN; i++) {
        schedList[i](self);
        Block_release(schedList[i]);
    }
    free(schedList);

    for (size_t i = 0; i < compN; i++) {
        compList[i](self);
        Block_release(compList[i]);
    }
    free(compList);

    for (uint8_t i = 0; i < inlineDropN; i++)
        [inlineDrop[i] release];
    [releaseRetained release];
    __atomic_store_n(&_finalized, 1, __ATOMIC_RELEASE);
}

- (void)kidoSignalDoneGroup
{
    dispatch_group_t grp = NULL;
    BOOL shouldLeave = NO;
    pthread_mutex_lock(&_lock);
    _asyncWaitStarted = NO;
    if (_doneGroupEntered && _doneGroup) {
        grp = _doneGroup;
        dispatch_retain(grp);
        _doneGroupEntered = NO;
        shouldLeave = YES;
    }
    pthread_mutex_unlock(&_lock);
    if (shouldLeave && grp) {
        dispatch_group_leave(grp);
        dispatch_release(grp);
    }
}

- (void)kidoWaitAndFinalizeSeq:(uint64_t)seq
{
    NSError *err = nil;
    MTLCommandBufferStatus finalStatus = MTLCommandBufferStatusCompleted;
    double gpuStart = 0.0;
    double gpuEnd = 0.0;

    pthread_mutex_lock(&_lock);
    BOOL failed = _submitFailed;
    BOOL isElided = _elidedEmpty;
    MTLCommandBufferStatus curStatus = _status;
    pthread_mutex_unlock(&_lock);

    if (failed) {
        [self kidoFinalizeWithStatus:curStatus error:nil gpuStart:0.0 gpuEnd:0.0];
        [self kidoSignalDoneGroup];
        return;
    }

    if (seq == 0) {
        [self kidoFinalizeWithStatus:MTLCommandBufferStatusCompleted error:nil gpuStart:0.0 gpuEnd:0.0];
        [self kidoSignalDoneGroup];
        return;
    }

    int32_t fastErrCode = KMTL_OK;
    if ([_queue kidoWaitCompletionFastForSeq:seq
                                 elidedEmpty:isElided
                                   outStatus:&finalStatus
                                outErrorCode:&fastErrCode
                                 outGpuStart:&gpuStart
                                   outGpuEnd:&gpuEnd]) {
        if (finalStatus == MTLCommandBufferStatusError) {
            NSInteger code = KidoMapCommandBufferErrorCode(KERN_SUCCESS, fastErrCode);
            NSString *fallback = (code == MTLCommandBufferErrorDeviceRemoved)
                ? @"GPU device was removed"
                : @"GPU command buffer execution failed";
            err = [KidoMakeError(MTLCommandBufferErrorDomain, code, NULL, 0, fallback) retain];
        }
        [self kidoFinalizeWithStatus:finalStatus error:err gpuStart:gpuStart gpuEnd:gpuEnd];
        [self kidoSignalDoneGroup];
        return;
    }

    char errBuf[kCmdErrorBufCap];
    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_WAIT_QUEUE;
    req.handle = [_queue kidoHandle];
    req.arg0   = seq;

    kern_return_t kr = [_device rpc:&req
                              inBuf:NULL
                              inLen:0
                               resp:&resp
                             outBuf:errBuf
                             outCap:kCmdErrorBufCap];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK) {
        if (isElided && kr == KERN_SUCCESS && resp.status == KMTL_ERR_GPU) {
            /* Prior CB on queue failed on GPU; queue has drained past seq and this empty sync CB has no commands. */
            finalStatus = MTLCommandBufferStatusCompleted;
        } else {
            finalStatus = MTLCommandBufferStatusError;
            NSInteger code = KidoMapCommandBufferErrorCode(kr, resp.status);
            NSString *fallback = (code == MTLCommandBufferErrorDeviceRemoved)
                ? @"GPU device was removed"
                : @"GPU command buffer execution failed";
            err = [KidoMakeError(MTLCommandBufferErrorDomain, code, errBuf, resp.extra_len,
                                 fallback) retain];
        }
    } else {
        gpuStart = (double)resp.arg0 * kSecPerNs;
        gpuEnd   = (double)resp.arg1 * kSecPerNs;
        uint64_t cleanUpTo = (resp.handle > 0 && resp.handle <= seq) ? (resp.handle - 1) : seq;
        if (cleanUpTo > 0)
            [_queue kidoAdvanceCompletedSeq:cleanUpTo];
    }

    [self kidoFinalizeWithStatus:finalStatus error:err gpuStart:gpuStart gpuEnd:gpuEnd];
    [self kidoSignalDoneGroup];
}

- (void)kidoStartAsyncWaitWithSeq:(uint64_t)seq
{
    [self retain];
    dispatch_async([_queue kidoDispatchQueue], ^{
        @autoreleasepool {
            [self kidoWaitAndFinalizeSeq:seq];
            [self release];
        }
    });
}

- (int)kidoPrepareNextSubmissionWithWaitEvent:(id *)outWaitEvent
                                    waitValue:(uint64_t *)outWaitValue
                                 interSeqOut:(uint64_t *)outInterSeq
                               interSigsOut:(NSArray **)outInterSigs
                               interFailOut:(BOOL *)outInterFail
{
    pthread_mutex_lock(&_lock);
    if (_submitFailed || !_eventSteps || _submittedStepIdx >= [_eventSteps count]) {
        pthread_mutex_unlock(&_lock);
        return kKidoSubmitFinal;
    }

    NSUInteger stepCount = [_eventSteps count];
    size_t idx = _submittedStepIdx;
    while (idx < stepCount) {
        KidoEventOp *op = (KidoEventOp *)[_eventSteps objectAtIndex:idx];
        if (!op->isWait) {
            idx++;
            continue;
        }

        size_t sliceEnd = op->streamOffset <= _streamLen ? op->streamOffset : _streamLen;
        BOOL hasPriorWork = (idx > _submittedStepIdx) || (sliceEnd > _submittedStreamOff);
        if (hasPriorWork) {
            /* Submit earlier encoders and signals before deferring on this wait. */
            size_t sliceLen = sliceEnd - _submittedStreamOff;
            uint8_t *sliceCopy = NULL;
            if (sliceLen > 0 && _stream) {
                sliceCopy = (uint8_t *)malloc(sliceLen);
                if (sliceCopy)
                    memcpy(sliceCopy, _stream + _submittedStreamOff, sliceLen);
            }
            BOOL overflow = _streamOverflow || (sliceLen > 0 && !sliceCopy);
            NSMutableArray *sigs = nil;
            if (idx > _submittedStepIdx) {
                sigs = [[NSMutableArray alloc] initWithCapacity:(idx - _submittedStepIdx)];
                for (size_t s = _submittedStepIdx; s < idx; s++)
                    [sigs addObject:[_eventSteps objectAtIndex:s]];
            }
            NSArray *syncInList = _syncInBuffers;
            _syncInBuffers = nil;
            _submittedStreamOff = sliceEnd;
            _submittedStepIdx = idx;
            pthread_mutex_unlock(&_lock);

            NSUInteger syncCount = [syncInList count];
            for (NSUInteger i = 0; i < syncCount; i++) {
                KidoMTLBuffer *b = (KidoMTLBuffer *)[syncInList objectAtIndex:i];
                [b syncFromNoCopy];
            }
            [syncInList release];

            NSError *err = nil;
            uint64_t seq = 0;
            BOOL ok = YES;
            if ([_device kidoIsRemoved]) {
                ok = NO;
                err = [KidoMakeError(MTLCommandBufferErrorDomain, MTLCommandBufferErrorDeviceRemoved,
                                     NULL, 0, @"GPU device was removed") retain];
            } else if (overflow) {
                ok = NO;
                err = [KidoMakeError(MTLCommandBufferErrorDomain, MTLCommandBufferErrorOutOfMemory,
                                     NULL, 0, @"command stream exceeded maximum payload size") retain];
            } else {
                char errBuf[kCmdErrorBufCap];
                struct kmtl_req_hdr req;
                struct kmtl_resp_hdr resp;
                memset(&req, 0, sizeof(req));
                memset(&resp, 0, sizeof(resp));
                req.opcode = KMTL_OP_COMMIT_COMMAND_BUFFER;
                req.handle = [_queue kidoHandle];
                req.arg0   = 0;
                kern_return_t kr = [_device rpc:&req
                                          inBuf:sliceCopy
                                          inLen:(uint32_t)sliceLen
                                           resp:&resp
                                         outBuf:errBuf
                                         outCap:kCmdErrorBufCap];
                if (kr != KERN_SUCCESS || resp.status != KMTL_OK) {
                    ok = NO;
                    NSInteger code = KidoMapCommandBufferErrorCode(kr, resp.status);
                    NSString *fallback = (code == MTLCommandBufferErrorDeviceRemoved)
                        ? @"GPU device was removed"
                        : @"GPU command buffer submission failed";
                    err = [KidoMakeError(MTLCommandBufferErrorDomain, code, errBuf, resp.extra_len,
                                         fallback) retain];
                } else {
                    seq = resp.arg0;
                    [_queue kidoRecordSubmittedSeq:seq];
                }
            }
            free(sliceCopy);

            if (!ok) {
                pthread_mutex_lock(&_lock);
                _submitFailed = YES;
                [_error release];
                _error = err;
                __atomic_store_n(&_status, MTLCommandBufferStatusError, __ATOMIC_RELEASE);
                pthread_mutex_unlock(&_lock);
            }
            if (outInterSeq) *outInterSeq = seq;
            if (outInterSigs) *outInterSigs = sigs;
            else [sigs release];
            if (outInterFail) *outInterFail = !ok;
            return kKidoSubmitIntermediate;
        }

        if ([op->event signaledValue] >= op->value) {
            _submittedStepIdx = idx + 1;
            idx++;
            continue;
        }
        if (outWaitEvent)
            *outWaitEvent = [op->event retain];
        if (outWaitValue)
            *outWaitValue = op->value;
        pthread_mutex_unlock(&_lock);
        return kKidoSubmitDeferWait;
    }

    /* No waits remain: move trailing signals to _signalEvents for final completion. */
    if (_submittedStepIdx < stepCount) {
        for (size_t s = _submittedStepIdx; s < stepCount; s++) {
            KidoEventOp *op = (KidoEventOp *)[_eventSteps objectAtIndex:s];
            if (!op->isWait) {
                if (!_signalEvents)
                    _signalEvents = [[NSMutableArray alloc] init];
                [_signalEvents addObject:op];
            }
        }
    }
    _submittedStepIdx = stepCount;
    pthread_mutex_unlock(&_lock);
    return kKidoSubmitFinal;
}

- (void)kidoCompleteIntermediateSliceSeq:(uint64_t)seq
                                 signals:(NSArray *)signals
                            submitFailed:(BOOL)submitFailed
{
    if (submitFailed)
        return;

    MTLCommandBufferStatus fastStatus = MTLCommandBufferStatusCompleted;
    int32_t fastErrCode = KMTL_OK;
    double g0 = 0.0, g1 = 0.0;
    BOOL fastResolved = [_queue kidoWaitCompletionFastForSeq:seq
                                                 elidedEmpty:NO
                                                   outStatus:&fastStatus
                                                outErrorCode:&fastErrCode
                                                 outGpuStart:&g0
                                                   outGpuEnd:&g1];
    if (fastResolved) {
        if (fastStatus == MTLCommandBufferStatusError) {
            NSInteger code = KidoMapCommandBufferErrorCode(KERN_SUCCESS, fastErrCode);
            NSString *fallback = (code == MTLCommandBufferErrorDeviceRemoved)
                ? @"GPU device was removed"
                : @"GPU command buffer execution failed";
            NSError *err = [KidoMakeError(MTLCommandBufferErrorDomain, code, NULL, 0, fallback) retain];
            pthread_mutex_lock(&_lock);
            _submitFailed = YES;
            [_error release];
            _error = err;
            __atomic_store_n(&_status, MTLCommandBufferStatusError, __ATOMIC_RELEASE);
            pthread_mutex_unlock(&_lock);
            return;
        }
    } else {
        char errBuf[kCmdErrorBufCap];
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_WAIT_QUEUE;
        req.handle = [_queue kidoHandle];
        req.arg0   = seq;

        kern_return_t kr = [_device rpc:&req
                                  inBuf:NULL
                                  inLen:0
                                   resp:&resp
                                 outBuf:errBuf
                                 outCap:kCmdErrorBufCap];
        if (kr != KERN_SUCCESS || resp.status != KMTL_OK) {
            NSInteger code = KidoMapCommandBufferErrorCode(kr, resp.status);
            NSString *fallback = (code == MTLCommandBufferErrorDeviceRemoved)
                ? @"GPU device was removed"
                : @"GPU command buffer execution failed";
            NSError *err = [KidoMakeError(MTLCommandBufferErrorDomain, code, errBuf, resp.extra_len,
                                          fallback) retain];
            pthread_mutex_lock(&_lock);
            _submitFailed = YES;
            [_error release];
            _error = err;
            __atomic_store_n(&_status, MTLCommandBufferStatusError, __ATOMIC_RELEASE);
            pthread_mutex_unlock(&_lock);
            return;
        }

        uint64_t cleanUpTo = (resp.handle > 0 && resp.handle <= seq) ? (resp.handle - 1) : seq;
        if (cleanUpTo > 0)
            [_queue kidoAdvanceCompletedSeq:cleanUpTo];
    }

    NSUInteger sigCount = [signals count];
    for (NSUInteger i = 0; i < sigCount; i++) {
        KidoEventOp *op = (KidoEventOp *)[signals objectAtIndex:i];
        op->event.signaledValue = op->value;
    }
}

- (BOOL)kidoSubmitOnHostAndCheckNeedsAsyncWait:(uint64_t *)outSeq
{
    *outSeq = 0;

    uint8_t *streamPtr = NULL;
    BOOL streamOnHeap = NO;
    size_t streamOff = 0;
    size_t streamLen = 0;
    BOOL overflow = NO;
    BOOL alreadyFailed = NO;
    BOOL hasWriteBack = NO;
    NSArray *stepsList = nil;
    NSArray *syncInList = nil;

    pthread_mutex_lock(&_lock);
    streamPtr = _stream;
    streamOnHeap = (_stream != NULL && _stream != _inlineStream);
    streamOff = _submittedStreamOff <= _streamLen ? _submittedStreamOff : _streamLen;
    streamLen = _streamLen - streamOff;
    overflow = _streamOverflow;
    alreadyFailed = _submitFailed;
    hasWriteBack = ([_writeBackOps count] > 0);
    if (streamOnHeap) {
        _stream = NULL;
        _streamCap = 0;
    }
    _streamLen = 0;
    _submittedStreamOff = 0;
    stepsList = _eventSteps;
    _eventSteps = nil;
    syncInList = _syncInBuffers;
    _syncInBuffers = nil;
    pthread_mutex_unlock(&_lock);

    [stepsList release];

    /* Upload any fallback (non-in-place) no-copy buffers before GPU execution. */
    if (!alreadyFailed) {
        NSUInteger syncCount = [syncInList count];
        for (NSUInteger i = 0; i < syncCount; i++) {
            KidoMTLBuffer *b = (KidoMTLBuffer *)[syncInList objectAtIndex:i];
            [b syncFromNoCopy];
        }
    }
    [syncInList release];

    NSError *err = nil;
    uint64_t seq = 0;
    BOOL ok = !alreadyFailed;
    BOOL elidedEmpty = NO;
    BOOL completedNow = NO;
    double fastGpuStart = 0.0;
    double fastGpuEnd = 0.0;

    if (!ok) {
        /* Error already stored from failed intermediate slice. */
    } else if ([_device kidoIsRemoved]) {
        ok = NO;
        err = [KidoMakeError(MTLCommandBufferErrorDomain, MTLCommandBufferErrorDeviceRemoved,
                             NULL, 0, @"GPU device was removed") retain];
    } else if (overflow) {
        ok = NO;
        err = [KidoMakeError(MTLCommandBufferErrorDomain, MTLCommandBufferErrorOutOfMemory,
                             NULL, 0, @"command stream exceeded maximum payload size") retain];
    } else if (streamLen == 0 && !hasWriteBack) {
        /*
         * Pure empty sync or guest-side shared-event barrier (e.g. MLX mx::synchronize()
         * and CommandEncoder::signal_event()): elide the host KMTL_OP_COMMIT_COMMAND_BUFFER
         * RPC and bind directly to the queue's last submitted seq.
         */
        elidedEmpty = YES;
        seq = [_queue kidoLastSubmittedSeq];
        if (seq == 0) {
            completedNow = YES;
        } else {
            MTLCommandBufferStatus pSt = MTLCommandBufferStatusScheduled;
            int32_t pErr = KMTL_OK;
            if ([_queue kidoPollCompletionNowForSeq:seq
                                        elidedEmpty:YES
                                          outStatus:&pSt
                                       outErrorCode:&pErr
                                        outGpuStart:&fastGpuStart
                                          outGpuEnd:&fastGpuEnd]) {
                if (pSt == MTLCommandBufferStatusError) {
                    ok = NO;
                    NSInteger code = KidoMapCommandBufferErrorCode(KERN_SUCCESS, pErr);
                    err = [KidoMakeError(MTLCommandBufferErrorDomain, code, NULL, 0,
                                         @"GPU device was removed") retain];
                } else if (pSt == MTLCommandBufferStatusCompleted) {
                    completedNow = YES;
                }
            }
        }
    } else {
        char errBuf[kCmdErrorBufCap];
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_COMMIT_COMMAND_BUFFER;
        req.handle = [_queue kidoHandle];
        req.arg0   = 0; /* Pipelined async commit */

        kern_return_t kr = [_device rpc:&req
                                  inBuf:(streamLen > 0 ? (streamPtr + streamOff) : NULL)
                                  inLen:(uint32_t)streamLen
                                   resp:&resp
                                 outBuf:errBuf
                                 outCap:kCmdErrorBufCap];
        if (kr != KERN_SUCCESS || resp.status != KMTL_OK) {
            ok = NO;
            NSInteger code = KidoMapCommandBufferErrorCode(kr, resp.status);
            NSString *fallback = (code == MTLCommandBufferErrorDeviceRemoved)
                ? @"GPU device was removed"
                : @"GPU command buffer submission failed";
            err = [KidoMakeError(MTLCommandBufferErrorDomain, code, errBuf, resp.extra_len,
                                 fallback) retain];
        } else {
            seq = resp.arg0;
            [_queue kidoRecordSubmittedSeq:seq];
        }
    }

    if (streamOnHeap)
        free(streamPtr);

    BOOL needAsync = NO;
    NSMutableArray *dropWB = nil;
    NSMutableArray *dropSig = nil;
    NSMutableArray *dropRet = nil;
    id inlineDrop[KMTL_INLINE_RETAIN];
    uint8_t inlineDropN = 0;

    pthread_mutex_lock(&_lock);
    _commitSeq = seq;
    _elidedEmpty = elidedEmpty;
    _submittedToHost = YES;
    if (!ok) {
        _submitFailed = YES;
        if (err) {
            [_error release];
            _error = err;
        }
        __atomic_store_n(&_status, MTLCommandBufferStatusError, __ATOMIC_RELEASE);
        _kernelEndTime = KidoNowSeconds();
        if (_scheduledCount > 0 || _completedCount > 0) {
            _asyncWaitStarted = YES;
            if (!_doneGroup)
                _doneGroup = dispatch_group_create();
            if (!_doneGroupEntered) {
                _doneGroupEntered = YES;
                dispatch_group_enter(_doneGroup);
            }
            needAsync = YES;
        } else {
            dropWB = _writeBackOps;
            _writeBackOps = nil;
            dropSig = _signalEvents;
            _signalEvents = nil;
            inlineDropN = _inlineRetainedCount;
            for (uint8_t i = 0; i < inlineDropN; i++)
                inlineDrop[i] = _inlineRetained[i];
            _inlineRetainedCount = 0;
            dropRet = _retainedObjects;
            _retainedObjects = nil;
            __atomic_store_n(&_finalized, 1, __ATOMIC_RELEASE);
        }
    } else if (completedNow && _scheduledCount == 0 && _completedCount == 0 && !_hasPresentedHandlers &&
               [_writeBackOps count] == 0 && [_signalEvents count] == 0) {
        _kernelEndTime = KidoNowSeconds();
        _gpuStartTime = fastGpuStart;
        _gpuEndTime = fastGpuEnd;
        __atomic_store_n(&_status, MTLCommandBufferStatusCompleted, __ATOMIC_RELEASE);
        inlineDropN = _inlineRetainedCount;
        for (uint8_t i = 0; i < inlineDropN; i++)
            inlineDrop[i] = _inlineRetained[i];
        _inlineRetainedCount = 0;
        dropRet = _retainedObjects;
        _retainedObjects = nil;
        __atomic_store_n(&_finalized, 1, __ATOMIC_RELEASE);
    } else {
        __atomic_store_n(&_status, MTLCommandBufferStatusScheduled, __ATOMIC_RELEASE);
        if (_scheduledCount > 0 || _completedCount > 0 || _hasPresentedHandlers ||
            [_writeBackOps count] > 0 || [_signalEvents count] > 0) {
            _asyncWaitStarted = YES;
            if (!_doneGroup)
                _doneGroup = dispatch_group_create();
            if (!_doneGroupEntered) {
                _doneGroupEntered = YES;
                dispatch_group_enter(_doneGroup);
            }
            needAsync = YES;
        }
    }
    pthread_mutex_unlock(&_lock);

    [dropWB release];
    [dropSig release];
    for (uint8_t i = 0; i < inlineDropN; i++)
        [inlineDrop[i] release];
    [dropRet release];

    *outSeq = seq;
    return needAsync;
}

- (void)commit
{
    [_queue kidoCommitCommandBuffer:self];
}

- (void)waitUntilScheduled
{
    pthread_mutex_lock(&_lock);
    if (!_committed) {
        pthread_mutex_unlock(&_lock);
        return;
    }
    BOOL submitted = _submittedToHost;
    pthread_mutex_unlock(&_lock);

    if (!submitted)
        [_queue kidoWaitUntilSubmitted:self];
}

- (void)waitUntilCompleted
{
    if (__atomic_load_n(&_finalized, __ATOMIC_ACQUIRE))
        return;

    dispatch_group_t waitGrp = NULL;
    pthread_mutex_lock(&_lock);
    if (!_committed) {
        pthread_mutex_unlock(&_lock);
        return;
    }
    if (_status == MTLCommandBufferStatusCompleted || _status == MTLCommandBufferStatusError) {
        if (_asyncWaitStarted) {
            if (!_doneGroup)
                _doneGroup = dispatch_group_create();
            if (!_doneGroupEntered) {
                _doneGroupEntered = YES;
                dispatch_group_enter(_doneGroup);
            }
            waitGrp = _doneGroup;
            dispatch_retain(waitGrp);
        }
        pthread_mutex_unlock(&_lock);
        if (waitGrp) {
            dispatch_group_wait(waitGrp, DISPATCH_TIME_FOREVER);
            dispatch_release(waitGrp);
        }
        return;
    }
    BOOL submitted = _submittedToHost;
    pthread_mutex_unlock(&_lock);

    if (!submitted)
        [_queue kidoWaitUntilSubmitted:self];

    uint64_t seq = 0;

    pthread_mutex_lock(&_lock);
    if (_status == MTLCommandBufferStatusCompleted || _status == MTLCommandBufferStatusError) {
        if (_asyncWaitStarted) {
            if (!_doneGroup)
                _doneGroup = dispatch_group_create();
            if (!_doneGroupEntered) {
                _doneGroupEntered = YES;
                dispatch_group_enter(_doneGroup);
            }
            waitGrp = _doneGroup;
            dispatch_retain(waitGrp);
        }
        pthread_mutex_unlock(&_lock);
        if (waitGrp) {
            dispatch_group_wait(waitGrp, DISPATCH_TIME_FOREVER);
            dispatch_release(waitGrp);
        }
        return;
    }
    if (_asyncWaitStarted) {
        if (!_doneGroup)
            _doneGroup = dispatch_group_create();
        if (!_doneGroupEntered) {
            _doneGroupEntered = YES;
            dispatch_group_enter(_doneGroup);
        }
        waitGrp = _doneGroup;
        dispatch_retain(waitGrp);
    } else {
        _asyncWaitStarted = YES;
        seq = _commitSeq;
    }
    pthread_mutex_unlock(&_lock);

    if (waitGrp) {
        dispatch_group_wait(waitGrp, DISPATCH_TIME_FOREVER);
        dispatch_release(waitGrp);
    } else {
        [self kidoWaitAndFinalizeSeq:seq];
    }
}

- (id)computeCommandEncoderWithDispatchType:(MTLDispatchType)dispatchType
{
    return [[[KidoMTLComputeCommandEncoder alloc] initWithCommandBuffer:self dispatchType:dispatchType] autorelease];
}

- (id)computeCommandEncoder
{
    return [self computeCommandEncoderWithDispatchType:MTLDispatchTypeSerial];
}

- (id)computeCommandEncoderWithDescriptor:(MTLComputePassDescriptor *)descriptor
{
    MTLDispatchType dt = descriptor ? descriptor.dispatchType : MTLDispatchTypeSerial;
    return [self computeCommandEncoderWithDispatchType:dt];
}

- (id)blitCommandEncoder
{
    return [[[KidoMTLBlitCommandEncoder alloc] initWithCommandBuffer:self] autorelease];
}

- (id)blitCommandEncoderWithDescriptor:(MTLBlitPassDescriptor *)descriptor
{
    (void)descriptor;
    return [self blitCommandEncoder];
}

- (id)renderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)renderPassDescriptor
{
    if (![_device kidoSupportsGraphics] || !renderPassDescriptor)
        return nil;
    return [[[KidoMTLRenderCommandEncoder alloc] initWithCommandBuffer:self descriptor:renderPassDescriptor] autorelease];
}

- (void)encodeSignalEvent:(id)event value:(uint64_t)value
{
    if ([event isKindOfClass:[KidoMTLSharedEvent class]]) {
        KidoEventOp *op = [[KidoEventOp alloc] init];
        op->isWait = NO;
        op->event = (KidoMTLSharedEvent *)[event retain];
        op->value = value;
        pthread_mutex_lock(&_lock);
        if (!_committed) {
            op->streamOffset = _streamLen;
            if (!_eventSteps)
                _eventSteps = [[NSMutableArray alloc] init];
            [_eventSteps addObject:op];
        }
        pthread_mutex_unlock(&_lock);
        [op release];
    }
}

- (void)encodeWaitForEvent:(id)event value:(uint64_t)value
{
    if ([event isKindOfClass:[KidoMTLSharedEvent class]]) {
        KidoEventOp *op = [[KidoEventOp alloc] init];
        op->isWait = YES;
        op->event = (KidoMTLSharedEvent *)[event retain];
        op->value = value;
        pthread_mutex_lock(&_lock);
        if (!_committed) {
            op->streamOffset = _streamLen;
            if (!_eventSteps)
                _eventSteps = [[NSMutableArray alloc] init];
            [_eventSteps addObject:op];
        }
        pthread_mutex_unlock(&_lock);
        [op release];
    }
}

- (void)kidoRecordPresentDrawable:(id)drawable
                            flags:(uint32_t)flags
                     targetTimeNs:(uint64_t)targetTimeNs
                    minDurationNs:(uint64_t)minDurationNs
{
    if (!drawable || ![_device kidoSupportsDisplay])
        return;
    if (![drawable respondsToSelector:@selector(kidoSurfaceHandle)] ||
        ![drawable respondsToSelector:@selector(kidoDrawableID)])
        return;

    id<KidoMTLDrawableSPI> spi = (id<KidoMTLDrawableSPI>)drawable;
    uint64_t surfaceHandle = [spi kidoSurfaceHandle];
    uint64_t drawableId = [spi kidoDrawableID];
    if (surfaceHandle == 0 || drawableId == 0)
        return;

    if ([spi respondsToSelector:@selector(kidoMarkScheduledForPresent)]) {
        if (![spi kidoMarkScheduledForPresent])
            return;
    }

    KidoPresentOp *op = [[KidoPresentOp alloc] init];
    op->drawable = [drawable retain];
    op->surfaceHandle = surfaceHandle;
    op->drawableId = drawableId;
    op->flags = flags;
    op->targetTimeNs = targetTimeNs;
    op->minDurationNs = minDurationNs;

    pthread_mutex_lock(&_lock);
    if (!_committed) {
        if (!_presentOps)
            _presentOps = [[NSMutableArray alloc] init];
        [_presentOps addObject:op];
    }
    pthread_mutex_unlock(&_lock);
    [op release];
    [self kidoRetainObject:drawable];
}

- (void)presentDrawable:(id)drawable
{
    [self kidoRecordPresentDrawable:drawable flags:0 targetTimeNs:0 minDurationNs:0];
}

- (void)presentDrawable:(id)drawable atTime:(CFTimeInterval)presentationTime
{
    uint64_t ns = (presentationTime > 0.0) ? (uint64_t)(presentationTime * kNsPerSec) : 0;
    [self kidoRecordPresentDrawable:drawable
                              flags:KMTL_PRESENT_FLAG_AT_TIME
                       targetTimeNs:ns
                      minDurationNs:0];
}

- (void)presentDrawable:(id)drawable afterMinimumDuration:(CFTimeInterval)duration
{
    uint64_t ns = (duration > 0.0) ? (uint64_t)(duration * kNsPerSec) : 0;
    [self kidoRecordPresentDrawable:drawable
                              flags:KMTL_PRESENT_FLAG_AFTER_MIN_DUR
                       targetTimeNs:0
                      minDurationNs:ns];
}

- (void)insertSplit {}
- (void)addProtectedContentBarrier {}
- (void)flushCompressionMetadata {}
- (void)pushDebugGroup:(NSString *)string { (void)string; }
- (void)popDebugGroup {}
- (void)useResidencySet:(id)residencySet { (void)residencySet; }
- (void)useResidencySets:(const id *)residencySets count:(NSUInteger)count { (void)residencySets; (void)count; }

@end

/* --- KidoMTLComputeCommandEncoder --- */

@implementation KidoMTLComputeCommandEncoder

- (instancetype)initWithCommandBuffer:(KidoMTLCommandBuffer *)cmdBuf dispatchType:(MTLDispatchType)dispatchType
{
    self = [super init];
    if (self) {
        _cmdBuf = [cmdBuf retain];
        _device = [(KidoMTLDevice *)[cmdBuf device] retain];
        _dispatchType = dispatchType;
        struct kmtl_cmd_hdr hdr;
        hdr.op    = KMTL_CMD_BEGIN_COMPUTE;
        hdr.flags = (uint16_t)dispatchType;
        hdr.size  = (uint32_t)sizeof(hdr);
        [_cmdBuf kidoAppendCommand:&hdr length:sizeof(hdr)];
    }
    return self;
}

- (void)dealloc
{
    if (!_ended)
        [self endEncoding];
    [_label release];
    [_cmdBuf release];
    [_device release];
    [super dealloc];
}

- (id)device { return _device; }
- (MTLDispatchType)dispatchType { return _dispatchType; }

- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label
{
    if (_label != label) {
        [_label release];
        _label = [label copy];
    }
}

- (void)setComputePipelineState:(id)state
{
    if (_ended || ![state isKindOfClass:[KidoMTLComputePipelineState class]])
        return;
    KidoMTLComputePipelineState *pso = (KidoMTLComputePipelineState *)state;
    [_cmdBuf kidoRetainObject:pso];
    struct kmtl_cmd_set_pipeline cmd;
    cmd.hdr.op     = KMTL_CMD_SET_PIPELINE;
    cmd.hdr.flags  = 0;
    cmd.hdr.size   = (uint32_t)sizeof(cmd);
    cmd.pso_handle = [pso kidoHandle];
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setBuffer:(id)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_BUFFER_SLOTS)
        return;
    uint64_t handle = 0;
    if (buffer) {
        if (![buffer isKindOfClass:[KidoMTLBuffer class]])
            return;
        KidoMTLBuffer *kbuf = (KidoMTLBuffer *)buffer;
        [_cmdBuf kidoRetainObject:kbuf];
        if ([kbuf hasNoCopyPointer]) {
            [_cmdBuf kidoRecordSyncIn:kbuf];
            [_cmdBuf kidoRecordWriteBack:kbuf offset:0 length:[kbuf length]];
        }
        handle = [kbuf kidoHandle];
    }
    struct kmtl_cmd_set_buffer cmd;
    cmd.hdr.op     = KMTL_CMD_SET_BUFFER;
    cmd.hdr.flags  = 0;
    cmd.hdr.size   = (uint32_t)sizeof(cmd);
    cmd.index      = (uint32_t)index;
    cmd.reserved   = 0;
    cmd.buf_handle = handle;
    cmd.offset     = (uint64_t)offset;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setBuffer:(id)buffer offset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
{
    (void)stride;
    [self setBuffer:buffer offset:offset atIndex:index];
}

- (void)setBuffers:(const id *)buffers offsets:(const NSUInteger *)offsets withRange:(NSRange)range
{
    if (_ended || !buffers || !offsets)
        return;
    for (NSUInteger i = 0; i < range.length; i++) {
        [self setBuffer:buffers[i] offset:offsets[i] atIndex:(range.location + i)];
    }
}

- (void)setBuffers:(const id *)buffers offsets:(const NSUInteger *)offsets attributeStrides:(const NSUInteger *)strides withRange:(NSRange)range
{
    (void)strides;
    [self setBuffers:buffers offsets:offsets withRange:range];
}

- (void)setBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_BUFFER_SLOTS)
        return;
    struct kmtl_cmd_set_buffer_offset cmd;
    cmd.hdr.op    = KMTL_CMD_SET_BUFFER_OFFSET;
    cmd.hdr.flags = 0;
    cmd.hdr.size  = (uint32_t)sizeof(cmd);
    cmd.index     = (uint32_t)index;
    cmd.reserved  = 0;
    cmd.offset    = (uint64_t)offset;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setBufferOffset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
{
    (void)stride;
    [self setBufferOffset:offset atIndex:index];
}

- (void)setBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index
{
    if (_ended || !bytes || index >= KMTL_MAX_BUFFER_SLOTS || length == 0 || length > KMTL_MAX_SET_BYTES)
        return;
    struct kmtl_cmd_set_bytes cmd;
    size_t padded = KidoAlign8(sizeof(cmd) + (size_t)length);
    cmd.hdr.op    = KMTL_CMD_SET_BYTES;
    cmd.hdr.flags = 0;
    cmd.hdr.size  = (uint32_t)padded;
    cmd.index     = (uint32_t)index;
    cmd.length    = (uint32_t)length;
    [_cmdBuf kidoAppendCommand:&cmd headerLen:sizeof(cmd) extra:bytes extraLen:(size_t)length];
}

- (void)setBytes:(const void *)bytes length:(NSUInteger)length attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
{
    (void)stride;
    [self setBytes:bytes length:length atIndex:index];
}

- (void)setThreadgroupMemoryLength:(NSUInteger)length atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_BUFFER_SLOTS || length > UINT32_MAX)
        return;
    struct kmtl_cmd_set_tg_mem cmd;
    cmd.hdr.op    = KMTL_CMD_SET_TG_MEM;
    cmd.hdr.flags = 0;
    cmd.hdr.size  = (uint32_t)sizeof(cmd);
    cmd.index     = (uint32_t)index;
    cmd.length    = (uint32_t)length;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setTexture:(id)texture atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_TEXTURE_SLOTS)
        return;
    uint64_t h = 0;
    if (texture) {
        if (![texture isKindOfClass:[KidoMTLTexture class]])
            return;
        [_cmdBuf kidoRetainObject:texture];
        h = [(KidoMTLTexture *)texture kidoHandle];
    }
    struct kmtl_cmd_set_texture cmd;
    cmd.hdr.op = KMTL_CMD_SET_COMPUTE_TEXTURE;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.reserved = 0;
    cmd.tex_handle = h;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setTextures:(const id *)textures withRange:(NSRange)range
{
    if (_ended || !textures)
        return;
    for (NSUInteger i = 0; i < range.length; i++)
        [self setTexture:textures[i] atIndex:(range.location + i)];
}

- (void)kidoSetComputeSampler:(id)sampler hasLod:(BOOL)hasLod min:(float)lodMin max:(float)lodMax atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_SAMPLER_SLOTS)
        return;
    uint64_t h = 0;
    if (sampler) {
        if (![sampler isKindOfClass:[KidoMTLSamplerState class]])
            return;
        [_cmdBuf kidoRetainObject:sampler];
        h = [(KidoMTLSamplerState *)sampler kidoHandle];
    }
    struct kmtl_cmd_set_sampler cmd;
    cmd.hdr.op = KMTL_CMD_SET_COMPUTE_SAMPLER;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.flags = hasLod ? KMTL_CMD_SAMPLER_FLAG_LOD_CLAMP : 0u;
    cmd.sampler_handle = h;
    cmd.lod_min = lodMin;
    cmd.lod_max = lodMax;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setSamplerState:(id)sampler atIndex:(NSUInteger)index
{
    [self kidoSetComputeSampler:sampler hasLod:NO min:0.0f max:0.0f atIndex:index];
}

- (void)setSamplerState:(id)sampler lodMinClamp:(float)lodMinClamp lodMaxClamp:(float)lodMaxClamp atIndex:(NSUInteger)index
{
    [self kidoSetComputeSampler:sampler hasLod:YES min:lodMinClamp max:lodMaxClamp atIndex:index];
}

- (void)setSamplerStates:(const id *)samplers withRange:(NSRange)range
{
    if (_ended || !samplers)
        return;
    for (NSUInteger i = 0; i < range.length; i++)
        [self setSamplerState:samplers[i] atIndex:(range.location + i)];
}

- (void)dispatchThreadgroups:(MTLSize)threadgroupsPerGrid threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup
{
    if (_ended)
        return;
    struct kmtl_cmd_dispatch cmd;
    cmd.hdr.op    = KMTL_CMD_DISPATCH_THREADGROUPS;
    cmd.hdr.flags = 0;
    cmd.hdr.size  = (uint32_t)sizeof(cmd);
    cmd.gx = threadgroupsPerGrid.width;
    cmd.gy = threadgroupsPerGrid.height;
    cmd.gz = threadgroupsPerGrid.depth;
    cmd.tx = threadsPerThreadgroup.width;
    cmd.ty = threadsPerThreadgroup.height;
    cmd.tz = threadsPerThreadgroup.depth;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)dispatchThreads:(MTLSize)threadsPerGrid threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup
{
    if (_ended)
        return;
    struct kmtl_cmd_dispatch cmd;
    cmd.hdr.op    = KMTL_CMD_DISPATCH_THREADS;
    cmd.hdr.flags = 0;
    cmd.hdr.size  = (uint32_t)sizeof(cmd);
    cmd.gx = threadsPerGrid.width;
    cmd.gy = threadsPerGrid.height;
    cmd.gz = threadsPerGrid.depth;
    cmd.tx = threadsPerThreadgroup.width;
    cmd.ty = threadsPerThreadgroup.height;
    cmd.tz = threadsPerThreadgroup.depth;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)dispatchThreadgroupsWithIndirectBuffer:(id)indirectBuffer
                          indirectBufferOffset:(NSUInteger)indirectBufferOffset
                         threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup
{
    if (_ended || ![indirectBuffer isKindOfClass:[KidoMTLBuffer class]])
        return;
    KidoMTLBuffer *ibuf = (KidoMTLBuffer *)indirectBuffer;
    [_cmdBuf kidoRetainObject:ibuf];
    if ([ibuf hasNoCopyPointer])
        [_cmdBuf kidoRecordSyncIn:ibuf];
    struct kmtl_cmd_dispatch_indirect cmd;
    cmd.hdr.op     = KMTL_CMD_DISPATCH_INDIRECT;
    cmd.hdr.flags  = 0;
    cmd.hdr.size   = (uint32_t)sizeof(cmd);
    cmd.buf_handle = [ibuf kidoHandle];
    cmd.offset     = (uint64_t)indirectBufferOffset;
    cmd.tx = threadsPerThreadgroup.width;
    cmd.ty = threadsPerThreadgroup.height;
    cmd.tz = threadsPerThreadgroup.depth;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)memoryBarrierWithScope:(MTLBarrierScope)scope
{
    if (_ended)
        return;
    uint32_t validScope = (uint32_t)(scope & (MTLBarrierScopeBuffers | MTLBarrierScopeTextures));
    if (validScope == 0)
        return;
    struct kmtl_cmd_barrier cmd;
    cmd.hdr.op    = KMTL_CMD_MEMORY_BARRIER;
    cmd.hdr.flags = 0;
    cmd.hdr.size  = (uint32_t)sizeof(cmd);
    cmd.scope     = validScope;
    cmd.reserved  = 0;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)memoryBarrierWithResources:(const id *)resources count:(NSUInteger)count
{
    if (_ended || !resources || count == 0)
        return;
    MTLBarrierScope scope = 0;
    for (NSUInteger i = 0; i < count; i++) {
        id r = resources[i];
        if ([r isKindOfClass:[KidoMTLBuffer class]])
            scope |= MTLBarrierScopeBuffers;
        else if ([r isKindOfClass:[KidoMTLTexture class]])
            scope |= MTLBarrierScopeTextures;
    }
    if (scope == 0)
        scope = MTLBarrierScopeBuffers | MTLBarrierScopeTextures;
    [self memoryBarrierWithScope:scope];
}

- (void)useResource:(id)resource usage:(MTLResourceUsage)usage
{
    (void)usage;
    if (resource)
        [_cmdBuf kidoRetainObject:resource];
}

- (void)useResources:(const id *)resources count:(NSUInteger)count usage:(MTLResourceUsage)usage
{
    (void)usage;
    if (!resources)
        return;
    for (NSUInteger i = 0; i < count; i++) {
        if (resources[i])
            [_cmdBuf kidoRetainObject:resources[i]];
    }
}

- (void)useHeap:(id)heap { (void)heap; }
- (void)useHeaps:(const id *)heaps count:(NSUInteger)count { (void)heaps; (void)count; }
- (void)updateFence:(id)fence { (void)fence; }
- (void)waitForFence:(id)fence { (void)fence; }
- (void)barrierAfterQueueStages:(MTLStages)afterStages beforeStages:(MTLStages)beforeStages
{
    (void)afterStages;
    (void)beforeStages;
    [self memoryBarrierWithScope:(MTLBarrierScopeBuffers | MTLBarrierScopeTextures)];
}
- (void)insertSplit {}
- (void)addProtectedContentBarrier {}
- (void)flushCompressionMetadata {}
- (void)insertDebugSignpost:(NSString *)string { (void)string; }
- (void)pushDebugGroup:(NSString *)string { (void)string; }
- (void)popDebugGroup {}

- (void)endEncoding
{
    if (_ended)
        return;
    _ended = YES;
    struct kmtl_cmd_hdr hdr;
    hdr.op    = KMTL_CMD_END_ENCODER;
    hdr.flags = 0;
    hdr.size  = (uint32_t)sizeof(hdr);
    [_cmdBuf kidoAppendCommand:&hdr length:sizeof(hdr)];
}

@end

/* --- KidoMTLBlitCommandEncoder --- */

@implementation KidoMTLBlitCommandEncoder

- (instancetype)initWithCommandBuffer:(KidoMTLCommandBuffer *)cmdBuf
{
    self = [super init];
    if (self) {
        _cmdBuf = [cmdBuf retain];
        _device = [(KidoMTLDevice *)[cmdBuf device] retain];
        struct kmtl_cmd_hdr hdr;
        hdr.op    = KMTL_CMD_BEGIN_BLIT;
        hdr.flags = 0;
        hdr.size  = (uint32_t)sizeof(hdr);
        [_cmdBuf kidoAppendCommand:&hdr length:sizeof(hdr)];
    }
    return self;
}

- (void)dealloc
{
    if (!_ended)
        [self endEncoding];
    [_label release];
    [_cmdBuf release];
    [_device release];
    [super dealloc];
}

- (id)device { return _device; }

- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label
{
    if (_label != label) {
        [_label release];
        _label = [label copy];
    }
}

- (void)copyFromBuffer:(id)sourceBuffer
          sourceOffset:(NSUInteger)sourceOffset
              toBuffer:(id)destinationBuffer
     destinationOffset:(NSUInteger)destinationOffset
                  size:(NSUInteger)size
{
    if (_ended)
        return;
    if (![sourceBuffer isKindOfClass:[KidoMTLBuffer class]] ||
        ![destinationBuffer isKindOfClass:[KidoMTLBuffer class]])
        return;
    KidoMTLBuffer *src = (KidoMTLBuffer *)sourceBuffer;
    KidoMTLBuffer *dst = (KidoMTLBuffer *)destinationBuffer;
    [_cmdBuf kidoRetainObject:src];
    [_cmdBuf kidoRetainObject:dst];
    if ([src hasNoCopyPointer])
        [_cmdBuf kidoRecordSyncIn:src];
    [_cmdBuf kidoRecordWriteBack:dst offset:destinationOffset length:size];

    struct kmtl_cmd_blit_copy cmd;
    cmd.hdr.op     = KMTL_CMD_BLIT_COPY_BUFFER;
    cmd.hdr.flags  = 0;
    cmd.hdr.size   = (uint32_t)sizeof(cmd);
    cmd.src_handle = [src kidoHandle];
    cmd.src_offset = (uint64_t)sourceOffset;
    cmd.dst_handle = [dst kidoHandle];
    cmd.dst_offset = (uint64_t)destinationOffset;
    cmd.size       = (uint64_t)size;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)fillBuffer:(id)buffer range:(NSRange)range value:(uint8_t)value
{
    if (_ended || ![buffer isKindOfClass:[KidoMTLBuffer class]])
        return;
    KidoMTLBuffer *dst = (KidoMTLBuffer *)buffer;
    [_cmdBuf kidoRetainObject:dst];
    [_cmdBuf kidoRecordWriteBack:dst offset:range.location length:range.length];

    struct kmtl_cmd_blit_fill cmd;
    cmd.hdr.op     = KMTL_CMD_BLIT_FILL_BUFFER;
    cmd.hdr.flags  = 0;
    cmd.hdr.size   = (uint32_t)sizeof(cmd);
    cmd.dst_handle = [dst kidoHandle];
    cmd.offset     = (uint64_t)range.location;
    cmd.size       = (uint64_t)range.length;
    cmd.value      = value;
    memset(cmd.pad, 0, sizeof(cmd.pad));
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)copyFromBuffer:(id)sourceBuffer
          sourceOffset:(NSUInteger)sourceOffset
     sourceBytesPerRow:(NSUInteger)sourceBytesPerRow
   sourceBytesPerImage:(NSUInteger)sourceBytesPerImage
            sourceSize:(MTLSize)sourceSize
             toTexture:(id)destinationTexture
      destinationSlice:(NSUInteger)destinationSlice
      destinationLevel:(NSUInteger)destinationLevel
     destinationOrigin:(MTLOrigin)destinationOrigin
               options:(MTLBlitOption)options
{
    if (_ended || ![sourceBuffer isKindOfClass:[KidoMTLBuffer class]] ||
        ![destinationTexture isKindOfClass:[KidoMTLTexture class]])
        return;
    KidoMTLBuffer *src = (KidoMTLBuffer *)sourceBuffer;
    KidoMTLTexture *dst = (KidoMTLTexture *)destinationTexture;
    MTLRegion dstRegion = { destinationOrigin, sourceSize };
    if (!KidoValidateTextureRegion(dst, dstRegion, destinationLevel, destinationSlice))
        return;
    MTLPixelFormat effFmt = KidoBlitEffectivePixelFormat([dst pixelFormat], options);
    size_t transferBytes = 0;
    if (!KidoRegionTransferBytesChecked(effFmt, sourceSize.width, sourceSize.height, sourceSize.depth,
                                        sourceBytesPerRow, sourceBytesPerImage, &transferBytes) ||
        transferBytes == 0)
        return;
    if (sourceOffset > [src length] || (uint64_t)sourceOffset > UINT64_MAX - (uint64_t)transferBytes)
        return;
    [_cmdBuf kidoRetainObject:src];
    [_cmdBuf kidoRetainObject:dst];
    if ([src hasNoCopyPointer])
        [_cmdBuf kidoRecordSyncIn:src];

    struct kmtl_cmd_blit_buf_tex cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.buf_handle = [src kidoHandle];
    cmd.buf_offset = (uint64_t)sourceOffset;
    cmd.bytes_per_row = (uint64_t)sourceBytesPerRow;
    cmd.bytes_per_image = (uint64_t)sourceBytesPerImage;
    cmd.tex_handle = [dst kidoHandle];
    cmd.slice = (uint32_t)destinationSlice;
    cmd.level = (uint32_t)destinationLevel;
    cmd.ox = (uint32_t)destinationOrigin.x;
    cmd.oy = (uint32_t)destinationOrigin.y;
    cmd.oz = (uint32_t)destinationOrigin.z;
    cmd.w = (uint32_t)sourceSize.width;
    cmd.h = (uint32_t)sourceSize.height;
    cmd.d = (uint32_t)sourceSize.depth;
    cmd.options = (uint32_t)options;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)copyFromBuffer:(id)sourceBuffer
          sourceOffset:(NSUInteger)sourceOffset
     sourceBytesPerRow:(NSUInteger)sourceBytesPerRow
   sourceBytesPerImage:(NSUInteger)sourceBytesPerImage
            sourceSize:(MTLSize)sourceSize
             toTexture:(id)destinationTexture
      destinationSlice:(NSUInteger)destinationSlice
      destinationLevel:(NSUInteger)destinationLevel
     destinationOrigin:(MTLOrigin)destinationOrigin
{
    [self copyFromBuffer:sourceBuffer sourceOffset:sourceOffset
       sourceBytesPerRow:sourceBytesPerRow sourceBytesPerImage:sourceBytesPerImage
              sourceSize:sourceSize toTexture:destinationTexture
        destinationSlice:destinationSlice destinationLevel:destinationLevel
       destinationOrigin:destinationOrigin options:MTLBlitOptionNone];
}

- (void)copyFromTexture:(id)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
           sourceOrigin:(MTLOrigin)sourceOrigin
             sourceSize:(MTLSize)sourceSize
               toBuffer:(id)destinationBuffer
      destinationOffset:(NSUInteger)destinationOffset
 destinationBytesPerRow:(NSUInteger)destinationBytesPerRow
destinationBytesPerImage:(NSUInteger)destinationBytesPerImage
                options:(MTLBlitOption)options
{
    if (_ended || ![sourceTexture isKindOfClass:[KidoMTLTexture class]] ||
        ![destinationBuffer isKindOfClass:[KidoMTLBuffer class]])
        return;
    KidoMTLTexture *src = (KidoMTLTexture *)sourceTexture;
    KidoMTLBuffer *dst = (KidoMTLBuffer *)destinationBuffer;
    MTLRegion srcRegion = { sourceOrigin, sourceSize };
    if (!KidoValidateTextureRegion(src, srcRegion, sourceLevel, sourceSlice))
        return;
    MTLPixelFormat effFmt = KidoBlitEffectivePixelFormat([src pixelFormat], options);
    size_t transferBytes = 0;
    if (!KidoRegionTransferBytesChecked(effFmt, sourceSize.width, sourceSize.height, sourceSize.depth,
                                        destinationBytesPerRow, destinationBytesPerImage, &transferBytes) ||
        transferBytes == 0)
        return;
    if (destinationOffset > [dst length] || (uint64_t)destinationOffset > UINT64_MAX - (uint64_t)transferBytes)
        return;
    [_cmdBuf kidoRetainObject:src];
    [_cmdBuf kidoRetainObject:dst];
    if ([dst hasNoCopyPointer]) {
        NSUInteger rem = [dst length] - destinationOffset;
        NSUInteger wbLen = transferBytes < rem ? (NSUInteger)transferBytes : rem;
        if (wbLen > 0)
            [_cmdBuf kidoRecordWriteBack:dst offset:destinationOffset length:wbLen];
    }

    struct kmtl_cmd_blit_buf_tex cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.buf_handle = [dst kidoHandle];
    cmd.buf_offset = (uint64_t)destinationOffset;
    cmd.bytes_per_row = (uint64_t)destinationBytesPerRow;
    cmd.bytes_per_image = (uint64_t)destinationBytesPerImage;
    cmd.tex_handle = [src kidoHandle];
    cmd.slice = (uint32_t)sourceSlice;
    cmd.level = (uint32_t)sourceLevel;
    cmd.ox = (uint32_t)sourceOrigin.x;
    cmd.oy = (uint32_t)sourceOrigin.y;
    cmd.oz = (uint32_t)sourceOrigin.z;
    cmd.w = (uint32_t)sourceSize.width;
    cmd.h = (uint32_t)sourceSize.height;
    cmd.d = (uint32_t)sourceSize.depth;
    cmd.options = (uint32_t)options;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)copyFromTexture:(id)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
           sourceOrigin:(MTLOrigin)sourceOrigin
             sourceSize:(MTLSize)sourceSize
               toBuffer:(id)destinationBuffer
      destinationOffset:(NSUInteger)destinationOffset
 destinationBytesPerRow:(NSUInteger)destinationBytesPerRow
destinationBytesPerImage:(NSUInteger)destinationBytesPerImage
{
    [self copyFromTexture:sourceTexture sourceSlice:sourceSlice sourceLevel:sourceLevel
             sourceOrigin:sourceOrigin sourceSize:sourceSize toBuffer:destinationBuffer
        destinationOffset:destinationOffset destinationBytesPerRow:destinationBytesPerRow
 destinationBytesPerImage:destinationBytesPerImage options:MTLBlitOptionNone];
}

- (void)copyFromTexture:(id)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
           sourceOrigin:(MTLOrigin)sourceOrigin
             sourceSize:(MTLSize)sourceSize
              toTexture:(id)destinationTexture
       destinationSlice:(NSUInteger)destinationSlice
       destinationLevel:(NSUInteger)destinationLevel
      destinationOrigin:(MTLOrigin)destinationOrigin
{
    if (_ended || ![sourceTexture isKindOfClass:[KidoMTLTexture class]] ||
        ![destinationTexture isKindOfClass:[KidoMTLTexture class]])
        return;
    KidoMTLTexture *src = (KidoMTLTexture *)sourceTexture;
    KidoMTLTexture *dst = (KidoMTLTexture *)destinationTexture;
    [_cmdBuf kidoRetainObject:src];
    [_cmdBuf kidoRetainObject:dst];

    struct kmtl_cmd_blit_tex_tex cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_BLIT_COPY_TEXTURE_TO_TEXTURE;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.src_handle = [src kidoHandle];
    cmd.dst_handle = [dst kidoHandle];
    cmd.src_slice = (uint32_t)sourceSlice;
    cmd.src_level = (uint32_t)sourceLevel;
    cmd.src_x = (uint32_t)sourceOrigin.x;
    cmd.src_y = (uint32_t)sourceOrigin.y;
    cmd.src_z = (uint32_t)sourceOrigin.z;
    cmd.w = (uint32_t)sourceSize.width;
    cmd.h = (uint32_t)sourceSize.height;
    cmd.d = (uint32_t)sourceSize.depth;
    cmd.dst_slice = (uint32_t)destinationSlice;
    cmd.dst_level = (uint32_t)destinationLevel;
    cmd.dst_x = (uint32_t)destinationOrigin.x;
    cmd.dst_y = (uint32_t)destinationOrigin.y;
    cmd.dst_z = (uint32_t)destinationOrigin.z;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)copyFromTexture:(id)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
              toTexture:(id)destinationTexture
       destinationSlice:(NSUInteger)destinationSlice
       destinationLevel:(NSUInteger)destinationLevel
             sliceCount:(NSUInteger)sliceCount
             levelCount:(NSUInteger)levelCount
{
    if (_ended || ![sourceTexture isKindOfClass:[KidoMTLTexture class]] ||
        ![destinationTexture isKindOfClass:[KidoMTLTexture class]])
        return;
    KidoMTLTexture *src = (KidoMTLTexture *)sourceTexture;
    MTLOrigin zero = { 0, 0, 0 };
    for (NSUInteger l = 0; l < levelCount; l++) {
        NSUInteger lvl = sourceLevel + l;
        NSUInteger w = [src width] >> lvl;
        NSUInteger h = [src height] >> lvl;
        NSUInteger d = [src depth] >> lvl;
        MTLSize sz = { w > 0 ? w : 1, h > 0 ? h : 1, d > 0 ? d : 1 };
        for (NSUInteger s = 0; s < sliceCount; s++) {
            [self copyFromTexture:sourceTexture sourceSlice:(sourceSlice + s) sourceLevel:lvl
                     sourceOrigin:zero sourceSize:sz
                        toTexture:destinationTexture destinationSlice:(destinationSlice + s)
                 destinationLevel:(destinationLevel + l) destinationOrigin:zero];
        }
    }
}

- (void)copyFromTexture:(id)sourceTexture toTexture:(id)destinationTexture
{
    if (![sourceTexture isKindOfClass:[KidoMTLTexture class]])
        return;
    KidoMTLTexture *src = (KidoMTLTexture *)sourceTexture;
    NSUInteger slices = [src arrayLength];
    if ([src textureType] == MTLTextureTypeCube || [src textureType] == MTLTextureTypeCubeArray)
        slices *= KMTL_CUBE_FACES;
    [self copyFromTexture:sourceTexture sourceSlice:0 sourceLevel:0
                toTexture:destinationTexture destinationSlice:0 destinationLevel:0
               sliceCount:slices levelCount:[src mipmapLevelCount]];
}

- (void)generateMipmapsForTexture:(id)texture
{
    if (_ended || ![texture isKindOfClass:[KidoMTLTexture class]])
        return;
    KidoMTLTexture *tex = (KidoMTLTexture *)texture;
    [_cmdBuf kidoRetainObject:tex];
    struct kmtl_cmd_blit_gen_mipmaps cmd;
    cmd.hdr.op = KMTL_CMD_BLIT_GENERATE_MIPMAPS;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.tex_handle = [tex kidoHandle];
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)synchronizeResource:(id)resource { (void)resource; }
- (void)synchronizeTexture:(id)texture slice:(NSUInteger)slice level:(NSUInteger)level
{
    (void)texture;
    (void)slice;
    (void)level;
}
- (void)optimizeContentsForGPUAccess:(id)texture { (void)texture; }
- (void)optimizeContentsForGPUAccess:(id)texture slice:(NSUInteger)slice level:(NSUInteger)level
{
    (void)texture;
    (void)slice;
    (void)level;
}
- (void)optimizeContentsForCPUAccess:(id)texture { (void)texture; }
- (void)optimizeContentsForCPUAccess:(id)texture slice:(NSUInteger)slice level:(NSUInteger)level
{
    (void)texture;
    (void)slice;
    (void)level;
}
- (void)barrierAfterQueueStages:(MTLStages)afterStages beforeStages:(MTLStages)beforeStages
{
    (void)afterStages;
    (void)beforeStages;
}
- (void)updateFence:(id)fence { (void)fence; }
- (void)waitForFence:(id)fence { (void)fence; }
- (void)insertSplit {}
- (void)addProtectedContentBarrier {}
- (void)flushCompressionMetadata {}
- (void)insertDebugSignpost:(NSString *)string { (void)string; }
- (void)pushDebugGroup:(NSString *)string { (void)string; }
- (void)popDebugGroup {}

- (void)endEncoding
{
    if (_ended)
        return;
    _ended = YES;
    struct kmtl_cmd_hdr hdr;
    hdr.op    = KMTL_CMD_END_ENCODER;
    hdr.flags = 0;
    hdr.size  = (uint32_t)sizeof(hdr);
    [_cmdBuf kidoAppendCommand:&hdr length:sizeof(hdr)];
}

@end
