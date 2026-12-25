/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift 6.4 (SE-0504) task cancellation shield runtime ABI shim
 * for libswift_Concurrency.dylib.
 */
#ifndef KIDO_SWIFT64_CONCURRENCY_SHIM_H
#define KIDO_SWIFT64_CONCURRENCY_SHIM_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(__has_attribute)
#if __has_attribute(swiftcall)
#define KIDO_SWIFT_CC __attribute__((swiftcall))
#else
#define KIDO_SWIFT_CC
#endif
#else
#define KIDO_SWIFT_CC
#endif

#define KIDO_SWIFT_EXPORT __attribute__((visibility("default")))

/* Flag bit matching UnsafeCurrentTask._isCancelled(ignoreTaskCancellationShield:). */
#define KIDO_SWIFT_TASK_CANCEL_IGNORE_SHIELD ((uint64_t)1u << 0)

/*
 * Push a cancellation shield onto the current Swift AsyncTask.
 * Returns true if this call installed the shield (and the caller must pair it
 * with swift_task_cancellationShieldPop), or false if there is no active task
 * or the task already has an active cancellation shield.
 */
KIDO_SWIFT_EXPORT KIDO_SWIFT_CC
bool swift_task_cancellationShieldPush(void);

/*
 * Pop the active cancellation shield from the current Swift AsyncTask.
 * Safe no-op if called outside a task or without an active shield.
 */
KIDO_SWIFT_EXPORT KIDO_SWIFT_CC
void swift_task_cancellationShieldPop(void);

/*
 * Query whether the given Swift AsyncTask currently has an active cancellation
 * shield. Returns false for NULL.
 */
KIDO_SWIFT_EXPORT KIDO_SWIFT_CC
bool swift_task_hasActiveCancellationShield(void *task);

/*
 * Query cancellation status for the given Swift AsyncTask with option flags.
 * When (flags & KIDO_SWIFT_TASK_CANCEL_IGNORE_SHIELD) == 0 and the task has an
 * active cancellation shield, returns false; otherwise returns the task's
 * underlying cancellation status.
 */
KIDO_SWIFT_EXPORT KIDO_SWIFT_CC
bool swift_task_isCancelledWithFlags(void *task, uint64_t flags);

#ifdef KIDO_SWIFT64_SHIM_TESTING
typedef void *(*kido_swift_current_task_fn)(void);
typedef bool (*kido_swift_is_cancelled_fn)(void *task);

void kido_swift64_shim_set_hooks_for_testing(kido_swift_current_task_fn current_fn,
                                             kido_swift_is_cancelled_fn cancelled_fn);
void kido_swift64_shim_reset_for_testing(void);
uint64_t kido_swift64_shim_active_count_for_testing(void);
#endif

#ifdef __cplusplus
}
#endif

#endif /* KIDO_SWIFT64_CONCURRENCY_SHIM_H */
