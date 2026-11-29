/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef KIDO_OS_OVERLAY_SHIM_H
#define KIDO_OS_OVERLAY_SHIM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define NS_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#define NS_ASSUME_NONNULL_END   _Pragma("clang assume_nonnull end")

typedef enum : uint8_t {
    OS_LOG_TYPE_DEFAULT = 0x00,
    OS_LOG_TYPE_INFO    = 0x01,
    OS_LOG_TYPE_DEBUG   = 0x02,
    OS_LOG_TYPE_ERROR   = 0x10,
    OS_LOG_TYPE_FAULT   = 0x11,
} os_log_type_t;

NS_ASSUME_NONNULL_BEGIN

__attribute__((objc_root_class))
@interface NSObject
@end

@interface OS_os_log : NSObject
@end

typedef OS_os_log *os_log_t;

extern OS_os_log *kido_os_log_default(void);
extern OS_os_log *kido_os_log_disabled(void);
extern OS_os_log *kido_os_log_create(const char *subsystem, const char *category) __attribute__((ns_returns_retained));
extern bool kido_os_log_is_enabled(OS_os_log *log, os_log_type_t type);
extern void kido_os_log_emit_str(const void *dso, OS_os_log *log, os_log_type_t type, const char *message);

extern void *kido_unfair_lock_alloc(void);
extern void kido_unfair_lock_free(void *lock);
extern void kido_unfair_lock_lock(void *lock);
extern void kido_unfair_lock_unlock(void *lock);
extern bool kido_unfair_lock_trylock(void *lock);

NS_ASSUME_NONNULL_END

#endif /* KIDO_OS_OVERLAY_SHIM_H */
