/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef KIDO_OBJC_OVERLAY_SHIM_H
#define KIDO_OBJC_OVERLAY_SHIM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef bool BOOL;
typedef unsigned long NSUInteger;

#define NS_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#define NS_ASSUME_NONNULL_END   _Pragma("clang assume_nonnull end")

extern const char *sel_getName(const void * _Nonnull sel);
extern const void * _Nonnull sel_registerName(const char * _Nonnull str);
extern bool sel_isEqual(const void * _Nonnull lhs, const void * _Nonnull rhs);
extern void * _Nullable objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void * _Nullable pool);

NS_ASSUME_NONNULL_BEGIN

@protocol NSObject
- (BOOL)isEqual:(nullable id)object;
@property (readonly) NSUInteger hash;
@end

__attribute__((objc_root_class))
@interface NSObject <NSObject>
+ (instancetype)alloc;
- (instancetype)init;
@end

NS_ASSUME_NONNULL_END

#endif /* KIDO_OBJC_OVERLAY_SHIM_H */
