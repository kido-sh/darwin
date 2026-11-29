/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>

__attribute__((objc_root_class))
@interface NSObject
@end

__attribute__((visibility("default")))
@interface OS_os_log : NSObject
@end

@implementation OS_os_log
@end

typedef uint8_t os_log_type_t;
typedef void *os_log_t;

extern char _os_log_default[];
extern char _os_log_disabled[];
extern os_log_t os_log_create(const char *subsystem, const char *category);
extern bool os_log_type_enabled(os_log_t oslog, os_log_type_t type);
extern void _os_log_internal(void *dso, os_log_t log, os_log_type_t type, const char *message, ...);

typedef struct { uint32_t _os_unfair_lock_opaque; } kido_unfair_lock_s;
extern void os_unfair_lock_lock(kido_unfair_lock_s *lock);
extern void os_unfair_lock_unlock(kido_unfair_lock_s *lock);
extern bool os_unfair_lock_trylock(kido_unfair_lock_s *lock);

__attribute__((visibility("default")))
void _swift_FORCE_LOAD_$_swiftos(void) {}

__attribute__((visibility("hidden")))
void *kido_os_log_default(void)
{
    return (void *)_os_log_default;
}

__attribute__((visibility("hidden")))
void *kido_os_log_disabled(void)
{
    return (void *)_os_log_disabled;
}

__attribute__((visibility("hidden")))
void *kido_os_log_create(const char *subsystem, const char *category)
{
    os_log_t l = os_log_create(subsystem ? subsystem : "", category ? category : "");
    return l ? l : (void *)_os_log_default;
}

__attribute__((visibility("hidden")))
bool kido_os_log_is_enabled(void *log, os_log_type_t type)
{
    return os_log_type_enabled(log ? log : (void *)_os_log_default, type);
}

__attribute__((visibility("hidden")))
void kido_os_log_emit_str(const void *dso, void *log, os_log_type_t type, const char *message)
{
    if (!message)
        return;
    os_log_t target = log ? log : (void *)_os_log_default;
    if (!os_log_type_enabled(target, type))
        return;
    _os_log_internal((void *)(uintptr_t)dso, target, type, "%s", message);
}

__attribute__((visibility("hidden")))
void *kido_unfair_lock_alloc(void)
{
    return calloc(1, sizeof(kido_unfair_lock_s));
}

__attribute__((visibility("hidden")))
void kido_unfair_lock_free(void *lock)
{
    free(lock);
}

__attribute__((visibility("hidden")))
void kido_unfair_lock_lock(void *lock)
{
    if (lock)
        os_unfair_lock_lock((kido_unfair_lock_s *)lock);
}

__attribute__((visibility("hidden")))
void kido_unfair_lock_unlock(void *lock)
{
    if (lock)
        os_unfair_lock_unlock((kido_unfair_lock_s *)lock);
}

__attribute__((visibility("hidden")))
bool kido_unfair_lock_trylock(void *lock)
{
    return lock ? os_unfair_lock_trylock((kido_unfair_lock_s *)lock) : false;
}
