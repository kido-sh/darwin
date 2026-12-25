/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift 6.4 (SE-0504) task cancellation shield runtime ABI shim
 * for libswift_Concurrency.dylib.
 *
 * Keeps per-AsyncTask active shield membership in a sharded, mutex-guarded
 * table with an atomic active-count fast path so unshielded queries avoid
 * locking and shielded tasks preserve their shield state across async thread
 * hops. Built strictly within portable ARMv8.0-A (zero LSE/PAC/FP16).
 */
#include "kido_swift64_concurrency_shim.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdlib.h>

enum {
    kShieldShardCount   = 16u,
    kShieldInlineCap    = 8u,
    kShieldInitialHeap  = 16u,
};

typedef struct {
    pthread_mutex_t lock;
    const void *inline_tasks[kShieldInlineCap];
    size_t inline_count;
    const void **heap_tasks;
    size_t heap_count;
    size_t heap_cap;
} KidoShieldShard;

static KidoShieldShard g_shards[kShieldShardCount] = {
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
    { PTHREAD_MUTEX_INITIALIZER, { NULL }, 0, NULL, 0, 0 },
};

static _Atomic uint64_t g_active_shield_count = 0;

#ifdef KIDO_SWIFT64_SHIM_TESTING
static kido_swift_current_task_fn g_test_current_fn = NULL;
static kido_swift_is_cancelled_fn g_test_cancelled_fn = NULL;

void
kido_swift64_shim_set_hooks_for_testing(kido_swift_current_task_fn current_fn,
                                        kido_swift_is_cancelled_fn cancelled_fn)
{
    g_test_current_fn = current_fn;
    g_test_cancelled_fn = cancelled_fn;
}

void
kido_swift64_shim_reset_for_testing(void)
{
    for (size_t i = 0; i < kShieldShardCount; i++) {
        pthread_mutex_lock(&g_shards[i].lock);
        g_shards[i].inline_count = 0;
        free(g_shards[i].heap_tasks);
        g_shards[i].heap_tasks = NULL;
        g_shards[i].heap_count = 0;
        g_shards[i].heap_cap = 0;
        pthread_mutex_unlock(&g_shards[i].lock);
    }
    atomic_store_explicit(&g_active_shield_count, 0, memory_order_release);
}

uint64_t
kido_swift64_shim_active_count_for_testing(void)
{
    return atomic_load_explicit(&g_active_shield_count, memory_order_acquire);
}

static inline void *
kido_current_task(void)
{
    return g_test_current_fn ? g_test_current_fn() : NULL;
}

static inline bool
kido_raw_task_is_cancelled(void *task)
{
    return g_test_cancelled_fn ? g_test_cancelled_fn(task) : false;
}
#else
extern KIDO_SWIFT_CC void *swift_task_getCurrent(void);
extern KIDO_SWIFT_CC bool swift_task_isCancelled(void *task);

static inline void *
kido_current_task(void)
{
    return swift_task_getCurrent();
}

static inline bool
kido_raw_task_is_cancelled(void *task)
{
    return swift_task_isCancelled(task);
}
#endif

static inline KidoShieldShard *
kido_shard_for_task(const void *task)
{
    uint64_t h = ((uint64_t)(uintptr_t)task >> 4) * 11400714819323198485ULL;
    return &g_shards[(size_t)(h >> 60) & (kShieldShardCount - 1u)];
}

static bool
kido_shard_contains_locked(const KidoShieldShard *s, const void *task)
{
    for (size_t i = 0; i < s->inline_count; i++) {
        if (s->inline_tasks[i] == task)
            return true;
    }
    for (size_t i = 0; i < s->heap_count; i++) {
        if (s->heap_tasks[i] == task)
            return true;
    }
    return false;
}

static bool
kido_shard_insert_locked(KidoShieldShard *s, const void *task)
{
    if (kido_shard_contains_locked(s, task))
        return false;

    if (s->inline_count < kShieldInlineCap) {
        s->inline_tasks[s->inline_count++] = task;
        return true;
    }

    if (s->heap_count == s->heap_cap) {
        size_t next_cap = s->heap_cap ? (s->heap_cap * 2u) : kShieldInitialHeap;
        if (next_cap < s->heap_cap || next_cap > SIZE_MAX / sizeof(const void *))
            return false;
        const void **grown = (const void **)realloc(s->heap_tasks, next_cap * sizeof(const void *));
        if (!grown)
            return false;
        s->heap_tasks = grown;
        s->heap_cap = next_cap;
    }
    s->heap_tasks[s->heap_count++] = task;
    return true;
}

static bool
kido_shard_remove_locked(KidoShieldShard *s, const void *task)
{
    for (size_t i = 0; i < s->inline_count; i++) {
        if (s->inline_tasks[i] == task) {
            s->inline_tasks[i] = s->inline_tasks[--s->inline_count];
            s->inline_tasks[s->inline_count] = NULL;
            return true;
        }
    }
    for (size_t i = 0; i < s->heap_count; i++) {
        if (s->heap_tasks[i] == task) {
            s->heap_tasks[i] = s->heap_tasks[--s->heap_count];
            s->heap_tasks[s->heap_count] = NULL;
            if (s->heap_count == 0 && s->heap_tasks != NULL) {
                free(s->heap_tasks);
                s->heap_tasks = NULL;
                s->heap_cap = 0;
            }
            return true;
        }
    }
    return false;
}

KIDO_SWIFT_EXPORT KIDO_SWIFT_CC bool
swift_task_cancellationShieldPush(void)
{
    void *task = kido_current_task();
    if (!task)
        return false;

    KidoShieldShard *shard = kido_shard_for_task(task);
    pthread_mutex_lock(&shard->lock);
    bool installed = kido_shard_insert_locked(shard, task);
    if (installed)
        atomic_fetch_add_explicit(&g_active_shield_count, 1, memory_order_release);
    pthread_mutex_unlock(&shard->lock);
    return installed;
}

KIDO_SWIFT_EXPORT KIDO_SWIFT_CC void
swift_task_cancellationShieldPop(void)
{
    void *task = kido_current_task();
    if (!task)
        return;

    if (atomic_load_explicit(&g_active_shield_count, memory_order_acquire) == 0)
        return;

    KidoShieldShard *shard = kido_shard_for_task(task);
    pthread_mutex_lock(&shard->lock);
    if (kido_shard_remove_locked(shard, task))
        atomic_fetch_sub_explicit(&g_active_shield_count, 1, memory_order_release);
    pthread_mutex_unlock(&shard->lock);
}

KIDO_SWIFT_EXPORT KIDO_SWIFT_CC bool
swift_task_hasActiveCancellationShield(void *task)
{
    if (!task)
        return false;

    if (atomic_load_explicit(&g_active_shield_count, memory_order_acquire) == 0)
        return false;

    KidoShieldShard *shard = kido_shard_for_task(task);
    pthread_mutex_lock(&shard->lock);
    bool active = kido_shard_contains_locked(shard, task);
    pthread_mutex_unlock(&shard->lock);
    return active;
}

KIDO_SWIFT_EXPORT KIDO_SWIFT_CC bool
swift_task_isCancelledWithFlags(void *task, uint64_t flags)
{
    if (!task)
        return false;

    if ((flags & KIDO_SWIFT_TASK_CANCEL_IGNORE_SHIELD) == 0 &&
        swift_task_hasActiveCancellationShield(task)) {
        return false;
    }
    return kido_raw_task_is_cancelled(task);
}
