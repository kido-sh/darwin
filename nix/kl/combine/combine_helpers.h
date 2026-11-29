/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef KIDO_COMBINE_HELPERS_H
#define KIDO_COMBINE_HELPERS_H

#include <stdint.h>

void * _Nonnull kido_combine_mutex_create(void);
void kido_combine_mutex_destroy(void * _Nonnull mutex);
void kido_combine_mutex_lock(void * _Nonnull mutex);
void kido_combine_mutex_unlock(void * _Nonnull mutex);
uint64_t kido_combine_next_id(void);

#endif /* KIDO_COMBINE_HELPERS_H */
