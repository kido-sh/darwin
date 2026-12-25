/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host-runnable unit tests for the clean-room Swift 6.4 (SE-0504) task
 * cancellation shield runtime ABI shim (kido_swift64_concurrency_shim.c).
 */
#define KIDO_SWIFT64_SHIM_TESTING 1
#include "../../nix/kl/swift-runtime/kido_swift64_concurrency_shim.h"

#include <assert.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

typedef struct {
    _Atomic bool cancelled;
} FakeAsyncTask;

static _Thread_local FakeAsyncTask *tls_current_task = NULL;

static void *
mock_current_task(void)
{
    return (void *)tls_current_task;
}

static bool
mock_is_cancelled(void *task)
{
    FakeAsyncTask *t = (FakeAsyncTask *)task;
    return t ? atomic_load_explicit(&t->cancelled, memory_order_acquire) : false;
}

typedef struct {
    FakeAsyncTask *task;
    bool observed_active;
    bool observed_cancelled_shielded;
    bool observed_cancelled_ignoring_shield;
    bool observed_active_after_pop;
} MigrationCtx;

static void *
migration_worker(void *arg)
{
    MigrationCtx *ctx = (MigrationCtx *)arg;
    tls_current_task = ctx->task;
    ctx->observed_active = swift_task_hasActiveCancellationShield(ctx->task);
    ctx->observed_cancelled_shielded = swift_task_isCancelledWithFlags(ctx->task, 0u);
    ctx->observed_cancelled_ignoring_shield =
        swift_task_isCancelledWithFlags(ctx->task, KIDO_SWIFT_TASK_CANCEL_IGNORE_SHIELD);
    swift_task_cancellationShieldPop();
    ctx->observed_active_after_pop = swift_task_hasActiveCancellationShield(ctx->task);
    tls_current_task = NULL;
    return NULL;
}

enum {
    kStressThreads = 8,
    kStressTasksPerThread = 128,
};

typedef struct {
    FakeAsyncTask tasks[kStressTasksPerThread];
    int thread_id;
} StressArg;

static void *
stress_worker(void *arg)
{
    StressArg *sa = (StressArg *)arg;
    for (int round = 0; round < 3; round++) {
        for (int i = 0; i < kStressTasksPerThread; i++) {
            atomic_store_explicit(&sa->tasks[i].cancelled, (i & 1) != 0, memory_order_release);
            tls_current_task = &sa->tasks[i];
            assert(swift_task_cancellationShieldPush() == true);
            assert(swift_task_cancellationShieldPush() == false);
            assert(swift_task_hasActiveCancellationShield(&sa->tasks[i]) == true);
            assert(swift_task_isCancelledWithFlags(&sa->tasks[i], 0u) == false);
            assert(swift_task_isCancelledWithFlags(&sa->tasks[i],
                                                   KIDO_SWIFT_TASK_CANCEL_IGNORE_SHIELD) ==
                   ((i & 1) != 0));
        }
        for (int i = kStressTasksPerThread - 1; i >= 0; i--) {
            tls_current_task = &sa->tasks[i];
            assert(swift_task_hasActiveCancellationShield(&sa->tasks[i]) == true);
            swift_task_cancellationShieldPop();
            assert(swift_task_hasActiveCancellationShield(&sa->tasks[i]) == false);
            assert(swift_task_isCancelledWithFlags(&sa->tasks[i], 0u) == ((i & 1) != 0));
        }
    }
    tls_current_task = NULL;
    return NULL;
}

int
main(void)
{
    kido_swift64_shim_set_hooks_for_testing(mock_current_task, mock_is_cancelled);
    kido_swift64_shim_reset_for_testing();

    /* 1. Outside any Swift Task (current task == NULL). */
    tls_current_task = NULL;
    assert(swift_task_cancellationShieldPush() == false);
    assert(kido_swift64_shim_active_count_for_testing() == 0);
    swift_task_cancellationShieldPop();
    assert(kido_swift64_shim_active_count_for_testing() == 0);
    assert(swift_task_hasActiveCancellationShield(NULL) == false);
    assert(swift_task_isCancelledWithFlags(NULL, 0u) == false);
    assert(swift_task_isCancelledWithFlags(NULL, KIDO_SWIFT_TASK_CANCEL_IGNORE_SHIELD) == false);

    /* 2. Single task nesting (SE-0504 didInstallShield semantics) & defensive underflow. */
    FakeAsyncTask t1 = { false };
    tls_current_task = &t1;
    assert(swift_task_hasActiveCancellationShield(&t1) == false);

    bool outer = swift_task_cancellationShieldPush();
    assert(outer == true);
    assert(kido_swift64_shim_active_count_for_testing() == 1);
    assert(swift_task_hasActiveCancellationShield(&t1) == true);

    bool inner = swift_task_cancellationShieldPush();
    assert(inner == false);
    assert(kido_swift64_shim_active_count_for_testing() == 1);
    assert(swift_task_hasActiveCancellationShield(&t1) == true);

    /* Inner scope sees didInstallShield == false so it does not pop; shield stays active. */
    if (inner)
        swift_task_cancellationShieldPop();
    assert(swift_task_hasActiveCancellationShield(&t1) == true);

    /* Outer scope sees didInstallShield == true and pops the shield. */
    if (outer)
        swift_task_cancellationShieldPop();
    assert(swift_task_hasActiveCancellationShield(&t1) == false);
    assert(kido_swift64_shim_active_count_for_testing() == 0);

    /* Defensive underflow pop must be a safe no-op. */
    swift_task_cancellationShieldPop();
    assert(kido_swift64_shim_active_count_for_testing() == 0);
    assert(swift_task_hasActiveCancellationShield(&t1) == false);

    /* 3. Cancellation suppression vs ignoreTaskCancellationShield flag. */
    atomic_store_explicit(&t1.cancelled, true, memory_order_release);
    assert(swift_task_isCancelledWithFlags(&t1, 0u) == true);
    assert(swift_task_isCancelledWithFlags(&t1, KIDO_SWIFT_TASK_CANCEL_IGNORE_SHIELD) == true);

    assert(swift_task_cancellationShieldPush() == true);
    assert(swift_task_isCancelledWithFlags(&t1, 0u) == false);
    assert(swift_task_isCancelledWithFlags(&t1, KIDO_SWIFT_TASK_CANCEL_IGNORE_SHIELD) == true);

    /* Separate unshielded task on the same process is unaffected. */
    FakeAsyncTask t2 = { true };
    assert(swift_task_hasActiveCancellationShield(&t2) == false);
    assert(swift_task_isCancelledWithFlags(&t2, 0u) == true);

    /* 4. Cross-thread task suspension/resume preserves per-task shield state. */
    tls_current_task = &t2;
    assert(swift_task_hasActiveCancellationShield(&t2) == false);
    MigrationCtx mctx = { &t1, false, true, false, true };
    pthread_t mthr;
    assert(pthread_create(&mthr, NULL, migration_worker, &mctx) == 0);
    assert(pthread_join(mthr, NULL) == 0);
    assert(mctx.observed_active == true);
    assert(mctx.observed_cancelled_shielded == false);
    assert(mctx.observed_cancelled_ignoring_shield == true);
    assert(mctx.observed_active_after_pop == false);
    assert(kido_swift64_shim_active_count_for_testing() == 0);

    /* 5. Multi-threaded stress test exceeding inline shard capacity (1,024 concurrent tasks). */
    StressArg *sargs = (StressArg *)calloc(kStressThreads, sizeof(StressArg));
    assert(sargs != NULL);
    pthread_t thrs[kStressThreads];
    for (int i = 0; i < kStressThreads; i++) {
        sargs[i].thread_id = i;
        assert(pthread_create(&thrs[i], NULL, stress_worker, &sargs[i]) == 0);
    }
    for (int i = 0; i < kStressThreads; i++)
        assert(pthread_join(thrs[i], NULL) == 0);
    free(sargs);
    assert(kido_swift64_shim_active_count_for_testing() == 0);

    kido_swift64_shim_reset_for_testing();
    printf("t_swift64_cancellation_shield: ok\n");
    return 0;
}
