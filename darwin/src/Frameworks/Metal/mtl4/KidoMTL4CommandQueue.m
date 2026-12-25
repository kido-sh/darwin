/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoMTL4Internal.h"
#include <stdlib.h>
#include <string.h>

enum {
    kMTL4QueueErrBufCap = 512u,
    kMTL4WaitTimeoutMs  = 5000u,
    kMTL4BatchInitCap   = 16384u,
};

static const double kMTL4SecPerNs = 1e-9;

static MTL4CommandQueueError
KidoMapMTL4QueueError(kern_return_t kr, int32_t status)
{
    if (status == KMTL_ERR_DEV_REMOVED ||
        kr == kIOReturnNotAttached ||
        kr == kIOReturnNoDevice)
        return MTL4CommandQueueErrorDeviceRemoved;
    if (kr == kIOReturnTimeout)
        return MTL4CommandQueueErrorTimeout;
    if (status == KMTL_ERR_NOMEM)
        return MTL4CommandQueueErrorOutOfMemory;
    if (status == KMTL_ERR_PERM)
        return MTL4CommandQueueErrorNotPermitted;
    return MTL4CommandQueueErrorInternal;
}

/* --- KidoMTL4CommitFeedback --- */

@implementation KidoMTL4CommitFeedback

- (instancetype)initWithError:(NSError *)error
                 gpuStartTime:(CFTimeInterval)gpuStartTime
                   gpuEndTime:(CFTimeInterval)gpuEndTime
{
    self = [super init];
    if (self) {
        _error = KMTL4_RETAIN(error);
        _gpuStartTime = gpuStartTime;
        _gpuEndTime = gpuEndTime;
    }
    return self;
}

- (void)dealloc
{
    KMTL4_RELEASE(_error);
    KMTL4_SUPER_DEALLOC();
}

- (NSError *)error { return _error; }
- (CFTimeInterval)GPUStartTime { return _gpuStartTime; }
- (CFTimeInterval)GPUEndTime { return _gpuEndTime; }

@end

@interface KidoMTL4EventWaitEntry : NSObject {
@public
    KidoMTLSharedEvent *event;
    uint64_t value;
}
@end

@implementation KidoMTL4EventWaitEntry
- (void)dealloc
{
    KMTL4_RELEASE(event);
    KMTL4_SUPER_DEALLOC();
}
@end

/* --- KidoMTL4CommandQueue --- */

@implementation KidoMTL4CommandQueue

- (instancetype)initWithDevice:(KidoMTLDevice *)device
                        handle:(uint64_t)handle
                completionSlot:(uint32_t)slotIndex
                    generation:(uint32_t)generation
                    descriptor:(MTL4CommandQueueDescriptor *)descriptor
{
    self = [super init];
    if (self) {
        _device = KMTL4_RETAIN(device);
        _handle = handle;
        _label = [descriptor.label copy];
        if (descriptor && descriptor.feedbackQueue) {
            _feedbackQueue = descriptor.feedbackQueue;
            KMTL4_DISPATCH_RETAIN(_feedbackQueue);
            _ownsFeedbackQueue = NO;
        } else {
            _feedbackQueue = dispatch_queue_create("sh.kido.metal.mtl4.feedback", DISPATCH_QUEUE_SERIAL);
            _ownsFeedbackQueue = YES;
        }
        _completionQueue = dispatch_queue_create("sh.kido.metal.mtl4.comp", DISPATCH_QUEUE_SERIAL);
        if (slotIndex > 0 && generation > 0) {
            _compSlot = [device kidoCompletionSlotAtIndex:slotIndex];
            _compGeneration = _compSlot ? generation : 0;
        }
        _residencySets = [[NSMutableArray alloc] init];
        _pendingWaits = [[NSMutableArray alloc] init];
        pthread_mutex_init(&_lock, NULL);
    }
    return self;
}

- (void)dealloc
{
    pthread_mutex_lock(&_lock);
    [_pendingWaits removeAllObjects];
    free(_batchBuf);
    _batchBuf = NULL;
    _batchCap = 0;
    pthread_mutex_unlock(&_lock);
    pthread_mutex_destroy(&_lock);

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

    KMTL4_DISPATCH_RELEASE(_completionQueue);
    _completionQueue = NULL;
    KMTL4_DISPATCH_RELEASE(_feedbackQueue);
    _feedbackQueue = NULL;
    KMTL4_RELEASE(_pendingWaits);
    KMTL4_RELEASE(_residencySets);
    KMTL4_RELEASE(_label);
    KMTL4_RELEASE(_device);
    KMTL4_SUPER_DEALLOC();
}

- (id<MTLDevice>)device { return _device; }
- (NSString *)label { return _label; }
- (uint64_t)kidoHandle { return _handle; }

- (uint64_t)kidoLastSubmittedSeq
{
    return __atomic_load_n(&_lastSubmittedSeq, __ATOMIC_ACQUIRE);
}

- (void)kidoRecordSubmittedSeq:(uint64_t)seq
{
    uint64_t cur = __atomic_load_n(&_lastSubmittedSeq, __ATOMIC_RELAXED);
    while (seq > cur) {
        if (__atomic_compare_exchange_n(&_lastSubmittedSeq, &cur, seq, 0,
                                        __ATOMIC_RELEASE, __ATOMIC_RELAXED))
            break;
    }
}

- (BOOL)kidoWaitForSeq:(uint64_t)seq
           outGpuStart:(double *)outGpuStart
             outGpuEnd:(double *)outGpuEnd
          outErrorCode:(int32_t *)outErrorCode
{
    if (outGpuStart) *outGpuStart = 0.0;
    if (outGpuEnd) *outGpuEnd = 0.0;
    if (outErrorCode) *outErrorCode = KMTL_OK;

    if (seq == 0)
        return YES;

    const struct kmtl_queue_completion *slot = _compSlot;
    if (slot) {
        uint64_t hwSeq = __atomic_load_n(&slot->completed_seq, __ATOMIC_ACQUIRE);
        uint32_t gen = __atomic_load_n(&slot->generation, __ATOMIC_ACQUIRE);
        int32_t lastErr = __atomic_load_n(&slot->last_error, __ATOMIC_RELAXED);
        if (gen == _compGeneration && hwSeq >= seq) {
            uint64_t errSeq = __atomic_load_n(&slot->error_seq, __ATOMIC_RELAXED);
            if (lastErr != KMTL_OK && (lastErr == KMTL_ERR_DEV_REMOVED || errSeq == seq)) {
                if (outErrorCode) *outErrorCode = lastErr;
                return NO;
            }
            if (outGpuStart)
                *outGpuStart = (double)__atomic_load_n(&slot->gpu_start_ns, __ATOMIC_RELAXED) * kMTL4SecPerNs;
            if (outGpuEnd)
                *outGpuEnd = (double)__atomic_load_n(&slot->gpu_end_ns, __ATOMIC_RELAXED) * kMTL4SecPerNs;
            return YES;
        }
    }

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_WAIT_QUEUE;
    req.handle = _handle;
    req.arg0 = seq;
    req.arg1 = KMTL_COMMIT_WAIT_COMPLETED;

    kern_return_t kr = [_device rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK) {
        if (outErrorCode)
            *outErrorCode = (kr != KERN_SUCCESS) ? KMTL_ERR_IO : resp.status;
        return NO;
    }
    if (outGpuStart)
        *outGpuStart = (double)resp.arg0 * kMTL4SecPerNs;
    if (outGpuEnd)
        *outGpuEnd = (double)resp.arg1 * kMTL4SecPerNs;
    return YES;
}

- (void)kidoDispatchFeedbackHandlers:(NSArray *)handlers
                               error:(NSError *)error
                            gpuStart:(CFTimeInterval)gpuStart
                              gpuEnd:(CFTimeInterval)gpuEnd
{
    if (!handlers || [handlers count] == 0)
        return;
    KidoMTL4CommitFeedback *fb = [[KidoMTL4CommitFeedback alloc] initWithError:error
                                                                 gpuStartTime:gpuStart
                                                                   gpuEndTime:gpuEnd];
    NSArray *hCopy = KMTL4_RETAIN(handlers);
    dispatch_async(_feedbackQueue, ^{
        @autoreleasepool {
            NSUInteger n = [hCopy count];
            for (NSUInteger i = 0; i < n; i++) {
                MTL4CommitFeedbackHandler fn = (MTL4CommitFeedbackHandler)[hCopy objectAtIndex:i];
                if (fn)
                    fn(fb);
            }
            KMTL4_RELEASE(hCopy);
            KMTL4_RELEASE(fb);
        }
    });
}

- (BOOL)kidoSubmitBufferPtr:(const uint8_t *)ptr
                     length:(size_t)len
                     outSeq:(uint64_t *)outSeq
                   outError:(NSError **)outError
{
    char errBuf[kMTL4QueueErrBufCap];
    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_COMMIT_COMMAND_BUFFER;
    req.handle = _handle;
    req.arg0 = 0;

    kern_return_t kr = [_device rpc:&req
                              inBuf:ptr
                              inLen:(uint32_t)len
                               resp:&resp
                             outBuf:errBuf
                             outCap:kMTL4QueueErrBufCap];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK) {
        if (outError) {
            MTL4CommandQueueError code = KidoMapMTL4QueueError(kr, resp.status);
            NSString *fallback = (code == MTL4CommandQueueErrorDeviceRemoved)
                ? @"GPU device was removed"
                : @"Metal 4 command batch submission failed";
            *outError = KidoMakeError(MTL4CommandQueueErrorDomain, code, errBuf, resp.extra_len, fallback);
        }
        return NO;
    }
    if (outSeq)
        *outSeq = resp.arg0;
    [self kidoRecordSubmittedSeq:resp.arg0];
    return YES;
}

- (BOOL)kidoEnsureBatchCapLocked:(size_t)needed
{
    if (needed > KMTL_MAX_CMD_PAYLOAD)
        return NO;
    if (needed <= _batchCap)
        return YES;
    size_t nc = _batchCap ? _batchCap : kMTL4BatchInitCap;
    while (nc < needed) {
        if (nc >= KMTL_MAX_CMD_PAYLOAD) {
            nc = KMTL_MAX_CMD_PAYLOAD;
            break;
        }
        nc = (nc > KMTL_MAX_CMD_PAYLOAD / 2u) ? KMTL_MAX_CMD_PAYLOAD : (nc * 2u);
    }
    if (nc < needed)
        return NO;
    uint8_t *nb = (uint8_t *)realloc(_batchBuf, nc);
    if (!nb)
        return NO;
    _batchBuf = nb;
    _batchCap = nc;
    return YES;
}

- (void)commit:(const id<MTL4CommandBuffer> *)commandBuffers
         count:(NSUInteger)count
       options:(MTL4CommitOptions *)options
{
    NSArray *handlers = options ? [options kidoCopyFeedbackHandlers] : nil;

    if (!commandBuffers || count == 0) {
        if (handlers) {
            [self kidoDispatchFeedbackHandlers:handlers error:nil gpuStart:0.0 gpuEnd:0.0];
            KMTL4_RELEASE(handlers);
        }
        return;
    }

    if ([_device kidoIsRemoved]) {
        if (handlers) {
            NSError *err = KidoMakeError(MTL4CommandQueueErrorDomain, MTL4CommandQueueErrorDeviceRemoved,
                                         NULL, 0, @"GPU device was removed");
            [self kidoDispatchFeedbackHandlers:handlers error:err gpuStart:0.0 gpuEnd:0.0];
            KMTL4_RELEASE(handlers);
        }
        return;
    }

    /* Upfront fail-closed validation of every command buffer in the batch. */
    const uint8_t *firstPtr = NULL;
    const uint8_t *prevEnd = NULL;
    size_t totalBytes = 0;
    BOOL contiguous = YES;
    BOOL hasWriteBacks = NO;

    for (NSUInteger i = 0; i < count; i++) {
        id obj = commandBuffers[i];
        if (!obj || ![obj isKindOfClass:[KidoMTL4CommandBuffer class]]) {
            if (handlers) {
                NSError *err = KidoMakeError(MTL4CommandQueueErrorDomain, MTL4CommandQueueErrorInternal,
                                             NULL, 0, @"invalid MTL4CommandBuffer in commit batch");
                [self kidoDispatchFeedbackHandlers:handlers error:err gpuStart:0.0 gpuEnd:0.0];
                KMTL4_RELEASE(handlers);
            }
            return;
        }
        KidoMTL4CommandBuffer *cb = (KidoMTL4CommandBuffer *)obj;
        if ([cb device] != _device) {
            if (handlers) {
                NSError *err = KidoMakeError(MTL4CommandQueueErrorDomain, MTL4CommandQueueErrorNotPermitted,
                                             NULL, 0, @"command buffer belongs to a different device");
                [self kidoDispatchFeedbackHandlers:handlers error:err gpuStart:0.0 gpuEnd:0.0];
                KMTL4_RELEASE(handlers);
            }
            return;
        }
        const uint8_t *ptr = NULL;
        size_t len = 0;
        if (![cb kidoGetSlicePointer:&ptr length:&len]) {
            if (handlers) {
                NSError *err = KidoMakeError(MTL4CommandQueueErrorDomain, MTL4CommandQueueErrorInternal,
                                             NULL, 0, @"command buffer not ended, overflowed, or allocator reset");
                [self kidoDispatchFeedbackHandlers:handlers error:err gpuStart:0.0 gpuEnd:0.0];
                KMTL4_RELEASE(handlers);
            }
            return;
        }
        if ([cb kidoHasWriteBacks])
            hasWriteBacks = YES;
        if (len > 0) {
            if (len > SIZE_MAX - totalBytes) {
                contiguous = NO;
            } else {
                totalBytes += len;
            }
            if (!firstPtr) {
                firstPtr = ptr;
                prevEnd = ptr + len;
            } else if (contiguous && ptr == prevEnd) {
                prevEnd = ptr + len;
            } else {
                contiguous = NO;
            }
        }
    }

    /* Drain any queued waitForEvent:value: prerequisites before submitting to host. */
    NSArray *waitsToDrain = nil;
    pthread_mutex_lock(&_lock);
    if ([_pendingWaits count] > 0) {
        waitsToDrain = [_pendingWaits copy];
        [_pendingWaits removeAllObjects];
    }
    pthread_mutex_unlock(&_lock);

    NSUInteger waitCount = [waitsToDrain count];
    for (NSUInteger i = 0; i < waitCount; i++) {
        KidoMTL4EventWaitEntry *we = (KidoMTL4EventWaitEntry *)[waitsToDrain objectAtIndex:i];
        [we->event waitUntilSignaledValue:we->value timeoutMS:kMTL4WaitTimeoutMs];
    }
    KMTL4_RELEASE(waitsToDrain);

    for (NSUInteger i = 0; i < count; i++)
        [(KidoMTL4CommandBuffer *)commandBuffers[i] kidoSyncInNoCopyBuffers];

    uint64_t finalSeq = [self kidoLastSubmittedSeq];
    NSError *submitErr = nil;
    BOOL ok = YES;

    if (totalBytes == 0 && !hasWriteBacks) {
        /* Empty batch fast path: elide host RPC cleanly. */
    } else if (contiguous && totalBytes <= KMTL_MAX_CMD_PAYLOAD) {
        /* Zero-copy single batched RPC directly from allocator arena memory. */
        ok = [self kidoSubmitBufferPtr:firstPtr length:totalBytes outSeq:&finalSeq outError:&submitErr];
    } else {
        /* Non-contiguous batch across allocators: coalesce into reusable staging buffer. */
        pthread_mutex_lock(&_lock);
        size_t staged = 0;
        for (NSUInteger i = 0; i < count && ok; i++) {
            KidoMTL4CommandBuffer *cb = (KidoMTL4CommandBuffer *)commandBuffers[i];
            const uint8_t *ptr = NULL;
            size_t len = 0;
            if (![cb kidoGetSlicePointer:&ptr length:&len] || len == 0)
                continue;
            if (len > KMTL_MAX_CMD_PAYLOAD) {
                ok = NO;
                submitErr = KidoMakeError(MTL4CommandQueueErrorDomain, MTL4CommandQueueErrorOutOfMemory,
                                          NULL, 0, @"command buffer exceeds maximum payload size");
                break;
            }
            if (staged > 0 && len > KMTL_MAX_CMD_PAYLOAD - staged) {
                ok = [self kidoSubmitBufferPtr:_batchBuf length:staged outSeq:&finalSeq outError:&submitErr];
                staged = 0;
                if (!ok)
                    break;
            }
            if (![self kidoEnsureBatchCapLocked:(staged + len)]) {
                ok = NO;
                submitErr = KidoMakeError(MTL4CommandQueueErrorDomain, MTL4CommandQueueErrorOutOfMemory,
                                          NULL, 0, @"failed to allocate command batch staging buffer");
                break;
            }
            memcpy(_batchBuf + staged, ptr, len);
            staged += len;
        }
        if (ok && staged > 0)
            ok = [self kidoSubmitBufferPtr:_batchBuf length:staged outSeq:&finalSeq outError:&submitErr];
        pthread_mutex_unlock(&_lock);
    }

    if (!ok) {
        if (handlers) {
            [self kidoDispatchFeedbackHandlers:handlers error:submitErr gpuStart:0.0 gpuEnd:0.0];
            KMTL4_RELEASE(handlers);
        }
        return;
    }

    if (hasWriteBacks || handlers) {
        NSMutableArray *wbList = nil;
        if (hasWriteBacks) {
            wbList = [[NSMutableArray alloc] initWithCapacity:count];
            for (NSUInteger i = 0; i < count; i++) {
                KidoMTL4CommandBuffer *cb = (KidoMTL4CommandBuffer *)commandBuffers[i];
                if ([cb kidoHasWriteBacks])
                    [wbList addObject:cb];
            }
        }
        KidoMTL4CommandQueue *selfHold = KMTL4_RETAIN(self);
        NSArray *hHold = handlers; /* already owned */
        dispatch_async(_completionQueue, ^{
            @autoreleasepool {
                double gs = 0.0, ge = 0.0;
                int32_t errCode = KMTL_OK;
                BOOL doneOk = [selfHold kidoWaitForSeq:finalSeq
                                           outGpuStart:&gs
                                             outGpuEnd:&ge
                                          outErrorCode:&errCode];
                if (doneOk && wbList) {
                    NSUInteger wn = [wbList count];
                    for (NSUInteger i = 0; i < wn; i++)
                        [(KidoMTL4CommandBuffer *)[wbList objectAtIndex:i] kidoRunWriteBacks];
                }
                if (hHold) {
                    NSError *waitErr = nil;
                    if (!doneOk) {
                        MTL4CommandQueueError code = KidoMapMTL4QueueError(KERN_SUCCESS, errCode);
                        waitErr = KidoMakeError(MTL4CommandQueueErrorDomain, code, NULL, 0,
                                                @"GPU execution error during Metal 4 commit");
                    }
                    [selfHold kidoDispatchFeedbackHandlers:hHold error:waitErr gpuStart:gs gpuEnd:ge];
                    KMTL4_RELEASE(hHold);
                }
                KMTL4_RELEASE(wbList);
                KMTL4_RELEASE(selfHold);
            }
        });
    }
}

- (void)commit:(const id<MTL4CommandBuffer> *)commandBuffers count:(NSUInteger)count
{
    [self commit:commandBuffers count:count options:nil];
}

/* --- Queue-Level Event & Drawable Synchronization --- */

- (void)signalEvent:(id<MTLEvent>)event value:(uint64_t)value
{
    if (!event || ![event isKindOfClass:[KidoMTLSharedEvent class]])
        return;
    KidoMTLSharedEvent *se = (KidoMTLSharedEvent *)event;
    uint64_t targetSeq = [self kidoLastSubmittedSeq];
    if (targetSeq == 0) {
        se.signaledValue = value;
        return;
    }

    const struct kmtl_queue_completion *slot = _compSlot;
    if (slot) {
        uint64_t hwSeq = __atomic_load_n(&slot->completed_seq, __ATOMIC_ACQUIRE);
        uint32_t gen = __atomic_load_n(&slot->generation, __ATOMIC_ACQUIRE);
        if (gen == _compGeneration && hwSeq >= targetSeq) {
            se.signaledValue = value;
            return;
        }
    }

    KidoMTL4CommandQueue *selfHold = KMTL4_RETAIN(self);
    KidoMTLSharedEvent *evHold = KMTL4_RETAIN(se);
    dispatch_async(_completionQueue, ^{
        @autoreleasepool {
            [selfHold kidoWaitForSeq:targetSeq outGpuStart:NULL outGpuEnd:NULL outErrorCode:NULL];
            evHold.signaledValue = value;
            KMTL4_RELEASE(evHold);
            KMTL4_RELEASE(selfHold);
        }
    });
}

- (void)waitForEvent:(id<MTLEvent>)event value:(uint64_t)value
{
    if (!event || ![event isKindOfClass:[KidoMTLSharedEvent class]])
        return;
    KidoMTLSharedEvent *se = (KidoMTLSharedEvent *)event;
    if (se.signaledValue >= value)
        return;

    KidoMTL4EventWaitEntry *we = [[KidoMTL4EventWaitEntry alloc] init];
    if (!we)
        return;
    we->event = KMTL4_RETAIN(se);
    we->value = value;

    pthread_mutex_lock(&_lock);
    [_pendingWaits addObject:we];
    pthread_mutex_unlock(&_lock);
    KMTL4_RELEASE(we);
}

- (void)waitForDrawable:(id<MTLDrawable>)drawable
{
    (void)drawable;
}

- (void)signalDrawable:(id<MTLDrawable>)drawable
{
    if (!drawable || ![_device kidoSupportsDisplay])
        return;
    if (![drawable conformsToProtocol:@protocol(KidoMTLDrawableSPI)])
        return;
    id<KidoMTLDrawableSPI> spi = (id<KidoMTLDrawableSPI>)drawable;
    if (![spi kidoMarkScheduledForPresent])
        return;

    struct kmtl_cmd_present_drawable cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_PRESENT_DRAWABLE;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.surface_handle = [spi kidoSurfaceHandle];
    cmd.drawable_id = [spi kidoDrawableID];

    uint64_t seq = 0;
    [self kidoSubmitBufferPtr:(const uint8_t *)&cmd length:sizeof(cmd) outSeq:&seq outError:NULL];
}

/* --- Queue-Level Residency Set Management (Max 32 Unique Sets) --- */

- (void)addResidencySet:(id<MTLResidencySet>)residencySet
{
    if (!residencySet)
        return;
    pthread_mutex_lock(&_lock);
    if (![_residencySets containsObject:residencySet] &&
        [_residencySets count] < KMTL4_MAX_QUEUE_RESIDENCY_SETS) {
        [_residencySets addObject:residencySet];
    }
    pthread_mutex_unlock(&_lock);
}

- (void)addResidencySets:(const id<MTLResidencySet> *)residencySets count:(NSUInteger)count
{
    if (!residencySets || count == 0)
        return;
    pthread_mutex_lock(&_lock);
    for (NSUInteger i = 0; i < count; i++) {
        id rs = residencySets[i];
        if (rs && ![_residencySets containsObject:rs] &&
            [_residencySets count] < KMTL4_MAX_QUEUE_RESIDENCY_SETS) {
            [_residencySets addObject:rs];
        }
    }
    pthread_mutex_unlock(&_lock);
}

- (void)removeResidencySet:(id<MTLResidencySet>)residencySet
{
    if (!residencySet)
        return;
    pthread_mutex_lock(&_lock);
    [_residencySets removeObject:residencySet];
    pthread_mutex_unlock(&_lock);
}

- (void)removeResidencySets:(const id<MTLResidencySet> *)residencySets count:(NSUInteger)count
{
    if (!residencySets || count == 0)
        return;
    pthread_mutex_lock(&_lock);
    for (NSUInteger i = 0; i < count; i++) {
        if (residencySets[i])
            [_residencySets removeObject:residencySets[i]];
    }
    pthread_mutex_unlock(&_lock);
}

@end
