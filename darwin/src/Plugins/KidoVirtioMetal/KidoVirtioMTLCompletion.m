/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMTLCompletion.h"
#import "KidoVirtioMTLCommand.h"
#import "KidoVirtioMTLTransport.h"
#include <stdlib.h>
#include <sys/time.h>
#include <time.h>

enum {
    KVM_WATCHER_STALL_FALLBACK_NS = 2000000000ULL, /* 2 s stall before blocking WAIT_QUEUE */
};

struct KvmCompWatcher {
    pthread_mutex_t lock;
    pthread_cond_t cond;
    pthread_t thread;
    BOOL threadStarted;
    BOOL stop;
    BOOL detachedCleanup;
    void *pendingArray; /* retained CFMutableArrayRef / NSMutableArray* */
};

static NSMutableArray *
KvmWatcherPending(struct KvmCompWatcher *w)
{
    return KVM_BRIDGE(NSMutableArray *, w->pendingArray);
}

static uint64_t
KvmWatcherNowNs(void)
{
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) == 0) {
        return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
    }
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (uint64_t)tv.tv_sec * 1000000000ULL + (uint64_t)tv.tv_usec * 1000ULL;
}

static void
KvmWatcherDestroy(struct KvmCompWatcher *w)
{
    if (!w)
        return;
    if (w->pendingArray) {
        CFRelease((CFTypeRef)w->pendingArray);
        w->pendingArray = NULL;
    }
    pthread_cond_destroy(&w->cond);
    pthread_mutex_destroy(&w->lock);
    free(w);
}

void
KvmCompWatcherShutdown(struct KvmCompWatcher *w)
{
    if (!w)
        return;
    pthread_mutex_lock(&w->lock);
    BOOL started = w->threadStarted;
    w->stop = YES;
    BOOL onSelf = started && pthread_equal(w->thread, pthread_self());
    if (onSelf)
        w->detachedCleanup = YES;
    pthread_cond_broadcast(&w->cond);
    pthread_mutex_unlock(&w->lock);

    if (started) {
        if (onSelf) {
            pthread_detach(w->thread);
        } else {
            pthread_join(w->thread, NULL);
            KvmWatcherDestroy(w);
        }
    } else {
        KvmWatcherDestroy(w);
    }
}

static void *
KvmCompletionWatcherMain(void *arg)
{
    struct KvmCompWatcher *w = (struct KvmCompWatcher *)arg;
    uint32_t idlePolls = 0u;
    uint64_t stallStartNs = 0ULL;
    BOOL detachedDestroy = NO;

    for (;;) {
        @autoreleasepool {
            NSMutableArray *readyCBs = nil;
            NSMutableArray *droppedCBs = nil;
            double *readyStart = NULL;
            double *readyEnd = NULL;
            int32_t *readyErr = NULL;
            size_t readyCount = 0u;
            size_t readyCap = 0u;
            KidoVirtioMTLCommandBuffer *blockingCB = nil;
            BOOL shouldExit = NO;

            pthread_mutex_lock(&w->lock);
            NSMutableArray *pending = KvmWatcherPending(w);
            while (!w->stop && (!pending || [pending count] == 0u)) {
                idlePolls = 0u;
                stallStartNs = 0ULL;
                pthread_cond_wait(&w->cond, &w->lock);
            }

            if (w->stop && (!pending || [pending count] == 0u)) {
                shouldExit = YES;
                detachedDestroy = w->detachedCleanup;
            } else if (pending && [pending count] > 0u) {
                NSUInteger idx = 0u;
                while (idx < [pending count]) {
                    KidoVirtioMTLCommandBuffer *cb =
                        (KidoVirtioMTLCommandBuffer *)[pending objectAtIndex:idx];
                    if ([cb kidoIsFinalized]) {
                        /* Defer release until w->lock is unlocked to avoid re-entrant dealloc deadlock. */
                        if (!droppedCBs)
                            droppedCBs = [[NSMutableArray alloc] init];
                        [droppedCBs addObject:cb];
                        [pending removeObjectAtIndex:idx];
                        continue;
                    }

                    KidoVirtioMTLDevice *dev = (KidoVirtioMTLDevice *)[cb->_queue device];
                    struct kmtl_queue_completion *slot =
                        [dev kidoCompletionSlotForQueueIndex:cb->_queue->_completionSlotIndex];
                    if (!slot) {
                        /* NULL slot cannot poll locklessly; route to blocking wait outside w->lock. */
                        if (!blockingCB) {
                            blockingCB = KVM_RETAIN(cb);
                            [pending removeObjectAtIndex:idx];
                            continue;
                        }
                        idx++;
                        continue;
                    }

                    BOOL slotDone = NO;
                    int32_t errCode = KMTL_OK;
                    double gs = 0.0;
                    double ge = 0.0;
                    uint64_t done = __atomic_load_n(&slot->completed_seq, __ATOMIC_ACQUIRE);
                    int32_t lastErr = __atomic_load_n(&slot->last_error, __ATOMIC_RELAXED);
                    uint32_t expectedGen = cb->_queue->_completionGeneration;
                    if (lastErr == KMTL_ERR_DEV_REMOVED) {
                        [dev kidoMarkDeviceRemoved];
                        slotDone = YES;
                        errCode = KMTL_ERR_DEV_REMOVED;
                    } else if (expectedGen != 0u &&
                               __atomic_load_n(&slot->generation, __ATOMIC_ACQUIRE) != expectedGen) {
                        if (!blockingCB) {
                            blockingCB = KVM_RETAIN(cb);
                            [pending removeObjectAtIndex:idx];
                            continue;
                        }
                        idx++;
                        continue;
                    } else if (done >= cb->_commitSeq) {
                        uint64_t errSeq = __atomic_load_n(&slot->error_seq, __ATOMIC_ACQUIRE);
                        slotDone = YES;
                        gs = (double)__atomic_load_n(&slot->gpu_start_ns, __ATOMIC_RELAXED) * 1e-9;
                        ge = (double)__atomic_load_n(&slot->gpu_end_ns, __ATOMIC_RELAXED) * 1e-9;
                        if (errSeq == cb->_commitSeq) {
                            errCode = (lastErr != KMTL_OK) ? lastErr : KMTL_ERR_GPU;
                        }
                    }

                    if (slotDone) {
                        if (!readyCBs)
                            readyCBs = [[NSMutableArray alloc] init];
                        if (readyCount == readyCap) {
                            size_t ncap = readyCap ? (readyCap * 2u) : 8u;
                            double *ns = (double *)realloc(readyStart, ncap * sizeof(double));
                            double *ne = (double *)realloc(readyEnd, ncap * sizeof(double));
                            int32_t *ner = (int32_t *)realloc(readyErr, ncap * sizeof(int32_t));
                            if (!ns || !ne || !ner) {
                                if (ns) readyStart = ns;
                                if (ne) readyEnd = ne;
                                if (ner) readyErr = ner;
                                if (!blockingCB) {
                                    blockingCB = KVM_RETAIN(cb);
                                    [pending removeObjectAtIndex:idx];
                                }
                                break;
                            }
                            readyStart = ns;
                            readyEnd = ne;
                            readyErr = ner;
                            readyCap = ncap;
                        }
                        [readyCBs addObject:cb];
                        readyStart[readyCount] = gs;
                        readyEnd[readyCount] = ge;
                        readyErr[readyCount] = errCode;
                        readyCount++;
                        [pending removeObjectAtIndex:idx];
                    } else {
                        idx++;
                    }
                }

                if (readyCount == 0u && !blockingCB && [pending count] > 0u) {
                    if (w->stop) {
                        KidoVirtioMTLCommandBuffer *oldest =
                            (KidoVirtioMTLCommandBuffer *)[pending objectAtIndex:0u];
                        blockingCB = KVM_RETAIN(oldest);
                        [pending removeObjectAtIndex:0u];
                        idlePolls = 0u;
                        stallStartNs = 0ULL;
                    } else {
                        uint64_t nowNs = KvmWatcherNowNs();
                        if (stallStartNs == 0ULL)
                            stallStartNs = nowNs;
                        if (nowNs >= stallStartNs &&
                            (nowNs - stallStartNs) >= KVM_WATCHER_STALL_FALLBACK_NS) {
                            KidoVirtioMTLCommandBuffer *oldest =
                                (KidoVirtioMTLCommandBuffer *)[pending objectAtIndex:0u];
                            blockingCB = KVM_RETAIN(oldest);
                            [pending removeObjectAtIndex:0u];
                            idlePolls = 0u;
                            stallStartNs = 0ULL;
                        } else {
                            uint64_t waitUs;
                            if (idlePolls < 10u)
                                waitUs = 15ULL;
                            else if (idlePolls < 30u)
                                waitUs = 50ULL;
                            else if (idlePolls < 60u)
                                waitUs = 150ULL;
                            else
                                waitUs = 500ULL;
                            if (idlePolls < 1000u)
                                idlePolls++;
                            struct timeval tv;
                            gettimeofday(&tv, NULL);
                            uint64_t totalUs = (uint64_t)tv.tv_usec + waitUs;
                            struct timespec ts;
                            ts.tv_sec = tv.tv_sec + (time_t)(totalUs / 1000000ULL);
                            ts.tv_nsec = (long)((totalUs % 1000000ULL) * 1000ULL);
                            pthread_cond_timedwait(&w->cond, &w->lock, &ts);
                        }
                    }
                } else {
                    idlePolls = 0u;
                    stallStartNs = 0ULL;
                }
            }
            pthread_mutex_unlock(&w->lock);

            for (size_t i = 0u; i < readyCount; i++) {
                KidoVirtioMTLCommandBuffer *cb =
                    (KidoVirtioMTLCommandBuffer *)[readyCBs objectAtIndex:i];
                [cb kidoFinalizeWithError:readyErr[i] gpuStart:readyStart[i] gpuEnd:readyEnd[i]];
            }
            free(readyStart);
            free(readyEnd);
            free(readyErr);
            KVM_RELEASE(readyCBs);
            readyCBs = nil;

            if (blockingCB) {
                [blockingCB waitUntilCompleted];
                KVM_RELEASE(blockingCB);
                blockingCB = nil;
            }

            KVM_RELEASE(droppedCBs);
            droppedCBs = nil;

            if (shouldExit)
                break;
        }
    }

    if (detachedDestroy)
        KvmWatcherDestroy(w);
    return NULL;
}

@implementation KidoVirtioMTLDevice (KidoVirtioMTLCompletion)

- (void)kidoEnqueueAsyncCompletion:(id)cmdBuf
{
    if (!cmdBuf)
        return;

    pthread_mutex_lock(&_lock);
    struct KvmCompWatcher *w = _compWatcher;
    if (!w) {
        w = (struct KvmCompWatcher *)calloc(1u, sizeof(*w));
        if (w) {
            pthread_mutex_init(&w->lock, NULL);
            pthread_cond_init(&w->cond, NULL);
            NSMutableArray *arr = [[NSMutableArray alloc] init];
            w->pendingArray = (void *)CFRetain(KVM_BRIDGE(CFTypeRef, arr));
            KVM_RELEASE(arr);
            _compWatcher = w;
        }
    }
    pthread_mutex_unlock(&_lock);

    if (!w) {
        [(KidoVirtioMTLCommandBuffer *)cmdBuf waitUntilCompleted];
        return;
    }

    pthread_mutex_lock(&w->lock);
    if (w->stop) {
        pthread_mutex_unlock(&w->lock);
        [(KidoVirtioMTLCommandBuffer *)cmdBuf waitUntilCompleted];
        return;
    }
    if (!w->threadStarted) {
        if (pthread_create(&w->thread, NULL, KvmCompletionWatcherMain, w) == 0) {
            w->threadStarted = YES;
        } else {
            pthread_mutex_unlock(&w->lock);
            [(KidoVirtioMTLCommandBuffer *)cmdBuf waitUntilCompleted];
            return;
        }
    }
    [KvmWatcherPending(w) addObject:cmdBuf];
    pthread_cond_signal(&w->cond);
    pthread_mutex_unlock(&w->lock);
}

- (void)kidoDrainAsyncCompletionsForQueue:(id)queue
{
    if (!queue)
        return;
    pthread_mutex_lock(&_lock);
    struct KvmCompWatcher *w = _compWatcher;
    pthread_mutex_unlock(&_lock);
    if (!w)
        return;

    NSMutableArray *toDrain = nil;
    pthread_mutex_lock(&w->lock);
    NSMutableArray *pending = KvmWatcherPending(w);
    if (pending && [pending count] > 0u) {
        toDrain = [[NSMutableArray alloc] init];
        for (NSInteger i = (NSInteger)[pending count] - 1; i >= 0; i--) {
            KidoVirtioMTLCommandBuffer *cb =
                (KidoVirtioMTLCommandBuffer *)[pending objectAtIndex:(NSUInteger)i];
            if (cb->_queue == queue) {
                [toDrain addObject:cb];
                [pending removeObjectAtIndex:(NSUInteger)i];
            }
        }
    }
    pthread_mutex_unlock(&w->lock);

    if (toDrain) {
        /* Drain in submission order (reverse of backward removal). */
        for (NSInteger i = (NSInteger)[toDrain count] - 1; i >= 0; i--) {
            KidoVirtioMTLCommandBuffer *cb =
                (KidoVirtioMTLCommandBuffer *)[toDrain objectAtIndex:(NSUInteger)i];
            [cb waitUntilCompleted];
        }
        KVM_RELEASE(toDrain);
    }
}

@end
