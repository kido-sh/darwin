/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMetalTestCommon.h"
#include <unistd.h>

static void
TestAsyncBar4CompletionAndWorkerSeq(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.appendVulkanSuffixToName = YES;

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x42u];
        assert(dev != nil);
        /* Trailing " (Vulkan)" suffix is stripped cleanly from device name. */
        assert([[dev name] isEqualToString:@"Kido Virtual Test GPU"]);
        assert([dev kidoHasMappedCompletionPage]);

        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        /* 1. Rejected commit must NOT leave a sequence gap for subsequent waiters. */
        backend.failNextCommit = YES;
        __block int errHandlerCalls = 0;
        KidoVirtioMTLCommandBuffer *cbErr = [q commandBuffer];
        [cbErr addCompletedHandler:^(id buf) {
            assert([(KidoVirtioMTLCommandBuffer *)buf status] == MTLCommandBufferStatusError);
            assert([(KidoVirtioMTLCommandBuffer *)buf error] != nil);
            __atomic_fetch_add(&errHandlerCalls, 1, __ATOMIC_SEQ_CST);
        }];
        [cbErr commit];
        assert([cbErr status] == MTLCommandBufferStatusError);
        assert(errHandlerCalls == 1);
        assert(backend.workerCommitSeq == 0ULL);

        /* 2. Async commit with completedHandler submits WITHOUT WAIT_COMPLETED and
         *    adopts worker-issued seq=1, firing handler off the submit path once BAR4 advances. */
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        __block int asyncCalls = 0;
        __block double seenGpuEnd = 0.0;
        KidoVirtioMTLCommandBuffer *cbAsync = [q commandBuffer];
        [cbAsync addCompletedHandler:^(id buf) {
            KidoVirtioMTLCommandBuffer *b = (KidoVirtioMTLCommandBuffer *)buf;
            assert([b status] == MTLCommandBufferStatusCompleted);
            seenGpuEnd = [b GPUEndTime];
            __atomic_fetch_add(&asyncCalls, 1, __ATOMIC_SEQ_CST);
            dispatch_semaphore_signal(sem);
        }];
        [cbAsync commit];
        assert((backend.lastCommitFlags & KMTL_COMMIT_WAIT_COMPLETED) == 0ULL);
        assert(cbAsync->_commitSeq == 1ULL);
        assert(backend.workerCommitSeq == 1ULL);
        assert([cbAsync status] == MTLCommandBufferStatusScheduled);
        assert(__atomic_load_n(&asyncCalls, __ATOMIC_SEQ_CST) == 0);

        /* Advance BAR4 completion page -> watcher wakes and fires handler with 0 WAIT_QUEUE RPCs. */
        backend.compSlots[0].gpu_start_ns = 5000000ULL;
        backend.compSlots[0].gpu_end_ns = 7500000ULL;
        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);

        long waitRc = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC));
        assert(waitRc == 0);
        assert(__atomic_load_n(&asyncCalls, __ATOMIC_SEQ_CST) == 1);
        assert(seenGpuEnd > 0.007);
        assert(backend.waitQueueCount == 0u);

        /* Calling waitUntilCompleted after async completion must be an idempotent no-op. */
        [cbAsync waitUntilCompleted];
        assert(__atomic_load_n(&asyncCalls, __ATOMIC_SEQ_CST) == 1);
        assert(backend.waitQueueCount == 0u);

        /* 3. Second async commit adopts worker seq=2 and propagates BAR4 completion error cleanly. */
        dispatch_semaphore_t errSem = dispatch_semaphore_create(0);
        __block int errCalls2 = 0;
        KidoVirtioMTLCommandBuffer *cbAsyncErr = [q commandBuffer];
        [cbAsyncErr addCompletedHandler:^(id buf) {
            KidoVirtioMTLCommandBuffer *b = (KidoVirtioMTLCommandBuffer *)buf;
            assert([b status] == MTLCommandBufferStatusError);
            assert([b error] != nil);
            __atomic_fetch_add(&errCalls2, 1, __ATOMIC_SEQ_CST);
            dispatch_semaphore_signal(errSem);
        }];
        [cbAsyncErr commit];
        assert((backend.lastCommitFlags & KMTL_COMMIT_WAIT_COMPLETED) == 0ULL);
        assert(cbAsyncErr->_commitSeq == 2ULL);
        backend.compSlots[0].last_error = KMTL_ERR_GPU;
        __atomic_store_n(&backend.compSlots[0].error_seq, 2ULL, __ATOMIC_RELEASE);
        __atomic_store_n(&backend.compSlots[0].completed_seq, 2ULL, __ATOMIC_RELEASE);
        assert(dispatch_semaphore_wait(errSem, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        assert(__atomic_load_n(&errCalls2, __ATOMIC_SEQ_CST) == 1);

        KVM_RELEASE(q);
        KVM_RELEASE(dev);
#if !__has_feature(objc_arc)
        dispatch_release(sem);
        dispatch_release(errSem);
#endif
    }

    for (int i = 0; i < 200; i++) {
        if (__atomic_load_n(&backend.closeCount, __ATOMIC_SEQ_CST) == 1u)
            break;
        usleep(10000);
    }
    assert(__atomic_load_n(&backend.openCount, __ATOMIC_SEQ_CST) == 1u &&
           __atomic_load_n(&backend.closeCount, __ATOMIC_SEQ_CST) == 1u);
    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestMultiQueueOneBasedSlotsAndNullSlotFallback(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.assignDistinctQueueSlots = YES;

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x101u];
        assert(dev != nil);

        /* 1-based slot indexing contract: 0 and >_completionSlots return NULL, 1..4 map to [0..3]. */
        assert([dev kidoCompletionSlotForQueueIndex:0u] == NULL);
        assert([dev kidoCompletionSlotForQueueIndex:1u] == &backend.compSlots[0]);
        assert([dev kidoCompletionSlotForQueueIndex:2u] == &backend.compSlots[1]);
        assert([dev kidoCompletionSlotForQueueIndex:4u] == &backend.compSlots[3]);
        assert([dev kidoCompletionSlotForQueueIndex:5u] == NULL);

        KidoVirtioMTLCommandQueue *q1 = [dev newCommandQueue];
        KidoVirtioMTLCommandQueue *q2 = [dev newCommandQueue];
        assert(q1 != nil && q2 != nil);
        assert([q1 kidoCompletionSlotIndex] == 1u);
        assert([q2 kidoCompletionSlotIndex] == 2u);

        dispatch_semaphore_t sem1 = dispatch_semaphore_create(0);
        dispatch_semaphore_t sem2 = dispatch_semaphore_create(0);
        __block int done1 = 0;
        __block int done2 = 0;

        KidoVirtioMTLCommandBuffer *cb1 = [q1 commandBuffer];
        [cb1 addCompletedHandler:^(id buf) {
            assert([(KidoVirtioMTLCommandBuffer *)buf status] == MTLCommandBufferStatusCompleted);
            __atomic_store_n(&done1, 1, __ATOMIC_SEQ_CST);
            dispatch_semaphore_signal(sem1);
        }];
        KidoVirtioMTLCommandBuffer *cb2 = [q2 commandBuffer];
        [cb2 addCompletedHandler:^(id buf) {
            assert([(KidoVirtioMTLCommandBuffer *)buf status] == MTLCommandBufferStatusCompleted);
            __atomic_store_n(&done2, 1, __ATOMIC_SEQ_CST);
            dispatch_semaphore_signal(sem2);
        }];

        [cb1 commit];
        [cb2 commit];
        assert(cb1->_commitSeq == 1ULL && cb2->_commitSeq == 1ULL);

        /* Advance ONLY slot[1] (queue 2): queue 2 completes while queue 1 stays Scheduled. */
        __atomic_store_n(&backend.compSlots[1].completed_seq, 1ULL, __ATOMIC_RELEASE);
        assert(dispatch_semaphore_wait(sem2, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        assert(__atomic_load_n(&done2, __ATOMIC_SEQ_CST) == 1);
        usleep(5000);
        assert(__atomic_load_n(&done1, __ATOMIC_SEQ_CST) == 0);
        assert([cb1 status] == MTLCommandBufferStatusScheduled);

        /* Advance slot[0] (queue 1): queue 1 now completes with 0 WAIT_QUEUE RPCs. */
        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        assert(dispatch_semaphore_wait(sem1, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        assert(__atomic_load_n(&done1, __ATOMIC_SEQ_CST) == 1);
        assert(__atomic_load_n(&backend.waitQueueCount, __ATOMIC_SEQ_CST) == 0u);

        /* Queue with slot 0 (NULL slot): post-commit handler routes through blocking WAIT_QUEUE,
         * never silently reporting completion without waiting. */
        backend.overrideQueueSlotSet = YES;
        backend.overrideQueueSlot = 0ULL;
        KidoVirtioMTLCommandQueue *qNone = [dev newCommandQueue];
        assert(qNone != nil && [qNone kidoCompletionSlotIndex] == 0u);

        dispatch_semaphore_t semNone = dispatch_semaphore_create(0);
        KidoVirtioMTLCommandBuffer *cbNone = [qNone commandBuffer];
        [cbNone commit];
        assert((backend.lastCommitFlags & KMTL_COMMIT_WAIT_COMPLETED) == 0ULL);
        [cbNone addCompletedHandler:^(id buf) {
            assert([(KidoVirtioMTLCommandBuffer *)buf status] == MTLCommandBufferStatusCompleted);
            dispatch_semaphore_signal(semNone);
        }];
        assert(dispatch_semaphore_wait(semNone, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        assert(__atomic_load_n(&backend.waitQueueCount, __ATOMIC_SEQ_CST) == 1u);

        KVM_RELEASE(qNone);
        KVM_RELEASE(q2);
        KVM_RELEASE(q1);
        KVM_RELEASE(dev);
#if !__has_feature(objc_arc)
        dispatch_release(sem1);
        dispatch_release(sem2);
        dispatch_release(semNone);
#endif
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestStickyErrorSeqNonPoisoning(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));

    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x102u];
        assert(dev != nil);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        dispatch_semaphore_t sem1 = dispatch_semaphore_create(0);
        dispatch_semaphore_t sem2 = dispatch_semaphore_create(0);
        __block MTLCommandBufferStatus st1 = MTLCommandBufferStatusNotEnqueued;
        __block MTLCommandBufferStatus st2 = MTLCommandBufferStatusNotEnqueued;
        __block int done1 = 0;
        __block int done2 = 0;

        KidoVirtioMTLCommandBuffer *cb1 = [q commandBuffer];
        [cb1 addCompletedHandler:^(id buf) {
            st1 = [(KidoVirtioMTLCommandBuffer *)buf status];
            __atomic_store_n(&done1, 1, __ATOMIC_SEQ_CST);
            dispatch_semaphore_signal(sem1);
        }];
        KidoVirtioMTLCommandBuffer *cb2 = [q commandBuffer];
        [cb2 addCompletedHandler:^(id buf) {
            st2 = [(KidoVirtioMTLCommandBuffer *)buf status];
            __atomic_store_n(&done2, 1, __ATOMIC_SEQ_CST);
            dispatch_semaphore_signal(sem2);
        }];

        [cb1 commit];
        [cb2 commit];
        assert(cb1->_commitSeq == 1ULL && cb2->_commitSeq == 2ULL);

        /* Setting error_seq=1 before completed_seq reaches 1 must NOT finalize either CB early. */
        backend.compSlots[0].last_error = KMTL_ERR_GPU;
        __atomic_store_n(&backend.compSlots[0].error_seq, 1ULL, __ATOMIC_RELEASE);
        usleep(5000);
        assert(__atomic_load_n(&done1, __ATOMIC_SEQ_CST) == 0);
        assert(__atomic_load_n(&done2, __ATOMIC_SEQ_CST) == 0);

        /* Advancing completed_seq=1 fails ONLY seq 1; seq 2 stays pending. */
        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        assert(dispatch_semaphore_wait(sem1, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        assert(st1 == MTLCommandBufferStatusError && [cb1 error] != nil);
        usleep(5000);
        assert(__atomic_load_n(&done2, __ATOMIC_SEQ_CST) == 0);

        /* Advancing completed_seq=2 with sticky error_seq=1 completes seq 2 OK (no poisoning). */
        __atomic_store_n(&backend.compSlots[0].completed_seq, 2ULL, __ATOMIC_RELEASE);
        assert(dispatch_semaphore_wait(sem2, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        assert(st2 == MTLCommandBufferStatusCompleted && [cb2 error] == nil);

        /* Synchronous fast-path waitUntilCompleted on seq 3 with sticky error_seq=1 also succeeds. */
        KidoVirtioMTLCommandBuffer *cb3 = [q commandBuffer];
        [cb3 commit];
        assert(cb3->_commitSeq == 3ULL);
        __atomic_store_n(&backend.compSlots[0].completed_seq, 3ULL, __ATOMIC_RELEASE);
        [cb3 waitUntilCompleted];
        assert([cb3 status] == MTLCommandBufferStatusCompleted && [cb3 error] == nil);
        assert(__atomic_load_n(&backend.waitQueueCount, __ATOMIC_SEQ_CST) == 0u);

        KVM_RELEASE(q);
        KVM_RELEASE(dev);
#if !__has_feature(objc_arc)
        dispatch_release(sem1);
        dispatch_release(sem2);
#endif
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

static void
TestWatcherLastRefDeallocAndBackoff(void)
{
    /* 1. Watcher dropping the last reference to finalized CB -> queue -> device must NOT deadlock. */
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x103u];
        assert(dev != nil);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        [cb addCompletedHandler:^(id buf) { (void)buf; }];
        [cb commit];

        /* Finalize synchronously while cb is still queued in watcher's pending array. */
        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        [cb waitUntilCompleted];
        assert([cb status] == MTLCommandBufferStatusCompleted);

        /* Release all user references to cb, q, and dev; watcher may hold the final ref. */
        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    /* Wait up to 2s for watcher to release final references and close device cleanly. */
    for (int i = 0; i < 200; i++) {
        if (__atomic_load_n(&backend.closeCount, __ATOMIC_SEQ_CST) == 1u)
            break;
        usleep(10000);
    }
    assert(__atomic_load_n(&backend.closeCount, __ATOMIC_SEQ_CST) == 1u);

    /* 2. Jobs exceeding 5 ms (old 40-poll threshold) must NOT trigger blocking WAIT_QUEUE. */
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x104u];
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        __block int fired = 0;

        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        [cb addCompletedHandler:^(id buf) {
            assert([(KidoVirtioMTLCommandBuffer *)buf status] == MTLCommandBufferStatusCompleted);
            __atomic_store_n(&fired, 1, __ATOMIC_SEQ_CST);
            dispatch_semaphore_signal(sem);
        }];
        [cb commit];

        /* Hold BAR4 at 0 for 25 ms (> 5x old 5 ms fallback): must keep polling, 0 WAIT_QUEUE! */
        usleep(25000);
        assert(__atomic_load_n(&fired, __ATOMIC_SEQ_CST) == 0);
        assert(__atomic_load_n(&backend.waitQueueCount, __ATOMIC_SEQ_CST) == 0u);

        __atomic_store_n(&backend.compSlots[0].completed_seq, 1ULL, __ATOMIC_RELEASE);
        assert(dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        assert(__atomic_load_n(&fired, __ATOMIC_SEQ_CST) == 1);
        assert(__atomic_load_n(&backend.waitQueueCount, __ATOMIC_SEQ_CST) == 0u);

        KVM_RELEASE(q);
        KVM_RELEASE(dev);
#if !__has_feature(objc_arc)
        dispatch_release(sem);
#endif
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

typedef struct CommitRaceCtx {
    KVM_UNSAFE dispatch_semaphore_t enteredRpc;
    KVM_UNSAFE dispatch_semaphore_t releaseRpc;
} CommitRaceCtx;

static void
OnCommitEnterPause(MockBackend *b, const struct kmtl_uc_call *call, void *hookCtx)
{
    (void)b; (void)call;
    CommitRaceCtx *rc = (CommitRaceCtx *)hookCtx;
    dispatch_semaphore_signal(rc->enteredRpc);
    (void)dispatch_semaphore_wait(rc->releaseRpc, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC));
}

typedef struct WaiterThreadCtx {
    KVM_UNSAFE KidoVirtioMTLCommandBuffer *cb;
    KVM_UNSAFE dispatch_semaphore_t started;
    KVM_UNSAFE dispatch_semaphore_t done;
    MTLCommandBufferStatus observedStatus;
    BOOL hasError;
} WaiterThreadCtx;

static void *
ConcurrentWaiterMain(void *arg)
{
    WaiterThreadCtx *wc = (WaiterThreadCtx *)arg;
    @autoreleasepool {
        dispatch_semaphore_signal(wc->started);
        [wc->cb waitUntilCompleted];
        wc->observedStatus = [wc->cb status];
        wc->hasError = ([wc->cb error] != nil);
        dispatch_semaphore_signal(wc->done);
    }
    return NULL;
}

static void
TestCommitSeqOrderingAndConcurrentWaitRace(void)
{
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x105u];
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];

        /* 1. committedHandler calling waitUntilCompleted sees published _commitSeq == 1 (not 0). */
        __block uint64_t seqInCommitted = 0ULL;
        KidoVirtioMTLCommandBuffer *cb1 = [q commandBuffer];
        [cb1 addCommittedHandler:^(id buf) {
            KidoVirtioMTLCommandBuffer *b = (KidoVirtioMTLCommandBuffer *)buf;
            seqInCommitted = b->_commitSeq;
            [b waitUntilCompleted];
        }];
        [cb1 commit];
        assert(seqInCommitted == 1ULL);
        assert(__atomic_load_n(&backend.waitQueueCount, __ATOMIC_SEQ_CST) == 1u);
        assert(__atomic_load_n(&backend.lastWaitSeq, __ATOMIC_SEQ_CST) == 1ULL);
        assert([cb1 status] == MTLCommandBufferStatusCompleted);

        /* 2. Concurrent waitUntilCompleted during in-flight commit RPC waits for RPC failure. */
        dispatch_semaphore_t enteredRpc = dispatch_semaphore_create(0);
        dispatch_semaphore_t releaseRpc = dispatch_semaphore_create(0);
        dispatch_semaphore_t commitDone = dispatch_semaphore_create(0);
        dispatch_semaphore_t waiterStarted = dispatch_semaphore_create(0);
        dispatch_semaphore_t waiterDone = dispatch_semaphore_create(0);

        CommitRaceCtx rctx;
        rctx.enteredRpc = enteredRpc;
        rctx.releaseRpc = releaseRpc;
        backend.onCommitEnter = OnCommitEnterPause;
        backend.onCommitCtx = &rctx;
        backend.failNextCommit = YES;

        KidoVirtioMTLCommandBuffer *cbFail = [q commandBuffer];
        WaiterThreadCtx wctx;
        memset(&wctx, 0, sizeof(wctx));
        wctx.cb = cbFail;
        wctx.started = waiterStarted;
        wctx.done = waiterDone;

        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [cbFail commit];
            dispatch_semaphore_signal(commitDone);
        });
        assert(dispatch_semaphore_wait(enteredRpc, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);

        pthread_t wt;
        assert(pthread_create(&wt, NULL, ConcurrentWaiterMain, &wctx) == 0);
        assert(dispatch_semaphore_wait(waiterStarted, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        /* Give waiter time to enter waitUntilCompleted while commit RPC is blocked. */
        usleep(10000);
        assert(dispatch_semaphore_wait(waiterDone, DISPATCH_TIME_NOW) != 0);

        dispatch_semaphore_signal(releaseRpc);
        assert(dispatch_semaphore_wait(waiterDone, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        assert(dispatch_semaphore_wait(commitDone, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        pthread_join(wt, NULL);
        assert(wctx.observedStatus == MTLCommandBufferStatusError && wctx.hasError == YES);

        /* 3. Concurrent waitUntilCompleted during in-flight async commit waits for real seq=2. */
        KidoVirtioMTLCommandBuffer *cbOk = [q commandBuffer];
        memset(&wctx, 0, sizeof(wctx));
        wctx.cb = cbOk;
        wctx.started = waiterStarted;
        wctx.done = waiterDone;

        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [cbOk commit];
            dispatch_semaphore_signal(commitDone);
        });
        assert(dispatch_semaphore_wait(enteredRpc, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);

        assert(pthread_create(&wt, NULL, ConcurrentWaiterMain, &wctx) == 0);
        assert(dispatch_semaphore_wait(waiterStarted, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        usleep(10000);
        assert(dispatch_semaphore_wait(waiterDone, DISPATCH_TIME_NOW) != 0);

        dispatch_semaphore_signal(releaseRpc);
        assert(dispatch_semaphore_wait(waiterDone, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        assert(dispatch_semaphore_wait(commitDone, dispatch_time(DISPATCH_TIME_NOW, 2LL * NSEC_PER_SEC)) == 0);
        pthread_join(wt, NULL);
        assert(wctx.observedStatus == MTLCommandBufferStatusCompleted && wctx.hasError == NO);
        assert(__atomic_load_n(&backend.lastWaitSeq, __ATOMIC_SEQ_CST) == 2ULL);

        backend.onCommitEnter = NULL;
        backend.onCommitCtx = NULL;

        KVM_RELEASE(q);
        KVM_RELEASE(dev);
#if !__has_feature(objc_arc)
        dispatch_release(enteredRpc);
        dispatch_release(releaseRpc);
        dispatch_release(commitDone);
        dispatch_release(waiterStarted);
        dispatch_release(waiterDone);
#endif
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

typedef struct SpinSignalCtx {
    struct kmtl_queue_completion *slot;
    uint64_t targetSeq;
    uint64_t delayTicks;
    uint32_t ready;
    uint32_t go;
    uint64_t goStartTicks;
    uint64_t storeElapsedTicks;
} SpinSignalCtx;

static void *
Bar4DelayedSignalMain(void *arg)
{
    SpinSignalCtx *sc = (SpinSignalCtx *)arg;
    __atomic_store_n(&sc->ready, 1u, __ATOMIC_RELEASE);
    while (__atomic_load_n(&sc->go, __ATOMIC_ACQUIRE) == 0u)
        KvmCpuRelax();
    uint64_t t0 = mach_absolute_time();
    while ((mach_absolute_time() - t0) < sc->delayTicks)
        KvmCpuRelax();
    __atomic_store_n(&sc->slot->gpu_start_ns, 11000000ULL, __ATOMIC_RELAXED);
    __atomic_store_n(&sc->slot->gpu_end_ns, 12500000ULL, __ATOMIC_RELAXED);
    __atomic_store_n(&sc->slot->completed_seq, sc->targetSeq, __ATOMIC_RELEASE);
    sc->storeElapsedTicks = mach_absolute_time() - sc->goStartTicks;
    return NULL;
}

typedef struct SharedEventSignalCtx {
    KVM_UNSAFE KidoVirtioMTLEvent *ev;
    uint64_t targetVal;
    uint64_t delayTicks;
    uint32_t ready;
    uint32_t go;
    uint64_t goStartTicks;
    uint64_t storeElapsedTicks;
} SharedEventSignalCtx;

static void *
SharedEventDelayedSignalMain(void *arg)
{
    SharedEventSignalCtx *sc = (SharedEventSignalCtx *)arg;
    __atomic_store_n(&sc->ready, 1u, __ATOMIC_RELEASE);
    while (__atomic_load_n(&sc->go, __ATOMIC_ACQUIRE) == 0u)
        KvmCpuRelax();
    uint64_t t0 = mach_absolute_time();
    while ((mach_absolute_time() - t0) < sc->delayTicks)
        KvmCpuRelax();
    [sc->ev setSignaledValue:sc->targetVal];
    sc->storeElapsedTicks = mach_absolute_time() - sc->goStartTicks;
    return NULL;
}

static uint64_t
TestTicksToUs(uint64_t ticks)
{
    mach_timebase_info_data_t tb;
    KvmGetMachTimebase(&tb);
    uint64_t ns = (uint64_t)(((unsigned __int128)ticks * (unsigned __int128)tb.numer) /
                             (unsigned __int128)tb.denom);
    return ns / 1000ULL;
}

static void
TestBar4BoundedSpinHitAndFallback(void)
{
    /* 1. BAR4 fast-spin catches a sequence advance inside the <=100 us window with 0 WAIT_QUEUE RPCs. */
    MockBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.queueSlotGen = 3u;
    backend.compSlots[0].generation = 3u;
    KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&backend, NO);
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x106u];
        assert(dev != nil && [dev kidoCanSpinForCompletion]);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil && [q kidoCompletionGeneration] == 3u);

        BOOL observedSpinHit = NO;
        for (int attempt = 0; attempt < 8 && !observedSpinHit; attempt++) {
            uint32_t beforeWaitRpc = __atomic_load_n(&backend.waitQueueCount, __ATOMIC_SEQ_CST);
            KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
            [cb commit];
            uint64_t seq = cb->_commitSeq;
            assert(seq > 0ULL);

            SpinSignalCtx sc;
            memset(&sc, 0, sizeof(sc));
            sc.slot = &backend.compSlots[0];
            sc.targetSeq = seq;
            sc.delayTicks = KvmUsToMachTicks(3ULL);

            pthread_t th;
            assert(pthread_create(&th, NULL, Bar4DelayedSignalMain, &sc) == 0);
            while (__atomic_load_n(&sc.ready, __ATOMIC_ACQUIRE) == 0u)
                KvmCpuRelax();
            sc.goStartTicks = mach_absolute_time();
            __atomic_store_n(&sc.go, 1u, __ATOMIC_RELEASE);

            [cb waitUntilCompleted];
            pthread_join(th, NULL);

            assert([cb status] == MTLCommandBufferStatusCompleted);
            uint32_t afterWaitRpc = __atomic_load_n(&backend.waitQueueCount, __ATOMIC_SEQ_CST);
            uint64_t storeUs = TestTicksToUs(sc.storeElapsedTicks);
            if (storeUs < 25ULL) {
                assert(afterWaitRpc == beforeWaitRpc);
                assert([cb GPUStartTime] > 0.010 && [cb GPUEndTime] > [cb GPUStartTime]);
                observedSpinHit = YES;
            }
        }
        assert(observedSpinHit);

        /* 2. When sequence does NOT advance within 100 us, spin terminates and falls back to WAIT_QUEUE. */
        uint32_t waitBefore = __atomic_load_n(&backend.waitQueueCount, __ATOMIC_SEQ_CST);
        KidoVirtioMTLCommandBuffer *cbFallback = [q commandBuffer];
        [cbFallback commit];
        uint64_t tStart = mach_absolute_time();
        [cbFallback waitUntilCompleted];
        uint64_t elapsedUs = TestTicksToUs(mach_absolute_time() - tStart);
        assert([cbFallback status] == MTLCommandBufferStatusCompleted);
        assert(__atomic_load_n(&backend.waitQueueCount, __ATOMIC_SEQ_CST) == waitBefore + 1u);
        assert(elapsedUs >= 30ULL && elapsedUs < 50000ULL);

        /* 3. Slot generation mismatch aborts spin immediately and falls back to WAIT_QUEUE. */
        uint32_t waitGenBefore = __atomic_load_n(&backend.waitQueueCount, __ATOMIC_SEQ_CST);
        KidoVirtioMTLCommandBuffer *cbGen = [q commandBuffer];
        [cbGen commit];
        __atomic_store_n(&backend.compSlots[0].generation, 0u, __ATOMIC_RELEASE);
        [cbGen waitUntilCompleted];
        assert([cbGen status] == MTLCommandBufferStatusCompleted);
        assert(__atomic_load_n(&backend.waitQueueCount, __ATOMIC_SEQ_CST) == waitGenBefore + 1u);

        /* 4. Shared event spin avoids 500 us sleep when signaled within the spin window. */
        KidoVirtioMTLEvent *shEv = [dev newSharedEvent];
        assert(shEv != nil);
        BOOL observedEventSpinHit = NO;
        for (int attempt = 0; attempt < 8 && !observedEventSpinHit; attempt++) {
            uint64_t targetVal = (uint64_t)(attempt + 1);
            SharedEventSignalCtx esc;
            memset(&esc, 0, sizeof(esc));
            esc.ev = shEv;
            esc.targetVal = targetVal;
            esc.delayTicks = KvmUsToMachTicks(3ULL);

            pthread_t th;
            assert(pthread_create(&th, NULL, SharedEventDelayedSignalMain, &esc) == 0);
            while (__atomic_load_n(&esc.ready, __ATOMIC_ACQUIRE) == 0u)
                KvmCpuRelax();
            esc.goStartTicks = mach_absolute_time();
            __atomic_store_n(&esc.go, 1u, __ATOMIC_RELEASE);

            uint64_t evStart = mach_absolute_time();
            BOOL ok = [shEv waitUntilSignaledValue:targetVal timeoutMS:100ULL];
            uint64_t evElapsedUs = TestTicksToUs(mach_absolute_time() - evStart);
            pthread_join(th, NULL);
            assert(ok);
            if (TestTicksToUs(esc.storeElapsedTicks) < 25ULL && evElapsedUs < 250ULL)
                observedEventSpinHit = YES;
        }
        assert(observedEventSpinHit);
        KVM_RELEASE(shEv);

        /* 5. Device removal latched via BAR4 last_error returns immediately with 0 WAIT_QUEUE RPCs. */
        __atomic_store_n(&backend.compSlots[0].generation, 3u, __ATOMIC_RELEASE);
        uint32_t waitRemBefore = __atomic_load_n(&backend.waitQueueCount, __ATOMIC_SEQ_CST);
        KidoVirtioMTLCommandBuffer *cbRem = [q commandBuffer];
        [cbRem commit];
        __atomic_store_n(&backend.compSlots[0].last_error, KMTL_ERR_DEV_REMOVED, __ATOMIC_RELEASE);
        [cbRem waitUntilCompleted];
        assert([cbRem status] == MTLCommandBufferStatusError);
        assert([[cbRem error] code] == KMTL_ERR_DEV_REMOVED);
        assert([dev kidoIsDeviceRemoved]);
        assert(![dev kidoCanSpinForCompletion]);
        assert(__atomic_load_n(&backend.waitQueueCount, __ATOMIC_SEQ_CST) == waitRemBefore);

        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    /* 6. Zero spin when KMTL_FEAT_COMPLETION_PAGE is unavailable. */
    memset(&backend, 0, sizeof(backend));
    backend.disableCompletionPageFeat = YES;
    KidoVirtioMTLSetTransportOps(&ops);

    @autoreleasepool {
        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:0x107u];
        assert(dev != nil);
        assert(![dev kidoSupportsCompletionPage]);
        assert(![dev kidoHasMappedCompletionPage]);
        assert(![dev kidoCanSpinForCompletion]);
        KidoVirtioMTLCommandQueue *q = [dev newCommandQueue];
        assert(q != nil);

        KidoVirtioMTLCommandBuffer *cb = [q commandBuffer];
        [cb commit];
        [cb waitUntilCompleted];
        assert([cb status] == MTLCommandBufferStatusCompleted);
        assert(__atomic_load_n(&backend.waitQueueCount, __ATOMIC_SEQ_CST) == 1u);

        KVM_RELEASE(q);
        KVM_RELEASE(dev);
    }

    KidoVirtioMTLSetTransportOps(NULL);
}

void
KvmRunCompletionTests(void)
{
    TestAsyncBar4CompletionAndWorkerSeq();
    TestMultiQueueOneBasedSlotsAndNullSlotFallback();
    TestStickyErrorSeqNonPoisoning();
    TestWatcherLastRefDeallocAndBackoff();
    TestCommitSeqOrderingAndConcurrentWaitRace();
    TestBar4BoundedSpinHitAndFallback();
}
