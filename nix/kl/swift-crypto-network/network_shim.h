/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef KIDO_NETWORK_SHIM_H
#define KIDO_NETWORK_SHIM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define NS_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#define NS_ASSUME_NONNULL_END   _Pragma("clang assume_nonnull end")

NS_ASSUME_NONNULL_BEGIN

@protocol NSObject
@end

__attribute__((objc_root_class))
@interface OS_object <NSObject>
@end

@interface OS_dispatch_object : OS_object
@end

@interface OS_dispatch_queue : OS_dispatch_object
@end

@protocol OS_sec_protocol_options <NSObject>
@end

@protocol OS_sec_protocol_metadata <NSObject>
@end

extern id<OS_sec_protocol_options> kido_nw_create_sec_protocol_options(void);
extern id<OS_sec_protocol_metadata> kido_nw_create_sec_protocol_metadata(void);
extern void kido_nw_dispatch_async(OS_dispatch_queue *queue, void (^block)(void));
extern bool kido_nw_parse_ipv4(const char *str, uint8_t *out4);
extern bool kido_nw_parse_ipv6(const char *str, uint8_t *out16);
extern void *kido_nw_lock_create(void);
extern void kido_nw_lock_destroy(void *lock);
extern void kido_nw_lock_lock(void *lock);
extern void kido_nw_lock_unlock(void *lock);

NS_ASSUME_NONNULL_END

#endif /* KIDO_NETWORK_SHIM_H */
