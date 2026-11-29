/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "combine_helpers.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>

static _Atomic uint64_t gKidoCombineIdSeq = 1ULL;

void *kido_combine_mutex_create(void)
{
    pthread_mutex_t *m = (pthread_mutex_t *)malloc(sizeof(pthread_mutex_t));
    if (!m) {
        abort();
    }
    if (pthread_mutex_init(m, NULL) != 0) {
        free(m);
        abort();
    }
    return m;
}

void kido_combine_mutex_destroy(void *mutex)
{
    pthread_mutex_t *m = (pthread_mutex_t *)mutex;
    (void)pthread_mutex_destroy(m);
    free(m);
}

void kido_combine_mutex_lock(void *mutex)
{
    if (pthread_mutex_lock((pthread_mutex_t *)mutex) != 0) {
        abort();
    }
}

void kido_combine_mutex_unlock(void *mutex)
{
    if (pthread_mutex_unlock((pthread_mutex_t *)mutex) != 0) {
        abort();
    }
}

uint64_t kido_combine_next_id(void)
{
    return atomic_fetch_add_explicit(&gKidoCombineIdSeq, 1ULL, memory_order_relaxed);
}
