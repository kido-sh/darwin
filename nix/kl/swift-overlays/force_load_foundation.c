/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include <pthread.h>
#include <stdlib.h>

extern void NSLog(void *format, ...);

__attribute__((visibility("default")))
void _swift_FORCE_LOAD_$_swiftFoundation(void) {}

__attribute__((visibility("hidden")))
void kido_nslog_fmt_cstr(void *fmtNSString, const char *utf8)
{
    if (fmtNSString && utf8)
        NSLog(fmtNSString, utf8);
}

__attribute__((visibility("hidden")))
void *kido_fnd_mutex_create(void)
{
    pthread_mutex_t *m = (pthread_mutex_t *)calloc(1, sizeof(pthread_mutex_t));
    if (!m || pthread_mutex_init(m, NULL) != 0)
        abort();
    return (void *)m;
}

__attribute__((visibility("hidden")))
void kido_fnd_mutex_destroy(void *m)
{
    if (!m)
        return;
    pthread_mutex_destroy((pthread_mutex_t *)m);
    free(m);
}

__attribute__((visibility("hidden")))
void kido_fnd_mutex_lock(void *m)
{
    if (!m || pthread_mutex_lock((pthread_mutex_t *)m) != 0)
        abort();
}

__attribute__((visibility("hidden")))
void kido_fnd_mutex_unlock(void *m)
{
    if (!m || pthread_mutex_unlock((pthread_mutex_t *)m) != 0)
        abort();
}
