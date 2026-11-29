/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef KIDO_DISPATCH_OVERLAY_SHIM_H
#define KIDO_DISPATCH_OVERLAY_SHIM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define NS_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#define NS_ASSUME_NONNULL_END   _Pragma("clang assume_nonnull end")
#define KIDO_SWIFT_NAME(n)      __attribute__((swift_name(#n)))
#define KIDO_RETURNS_RETAINED   __attribute__((ns_returns_retained))

typedef uint64_t dispatch_time_t;
typedef void (^dispatch_block_t)(void);

NS_ASSUME_NONNULL_BEGIN

@protocol NSObject
@end

__attribute__((objc_root_class))
@interface OS_object <NSObject>
@end

@interface OS_dispatch_object : OS_object
@end

KIDO_SWIFT_NAME(DispatchQueue)
@interface OS_dispatch_queue : OS_dispatch_object
@end

@interface OS_dispatch_queue_attr : OS_dispatch_object
@end

KIDO_SWIFT_NAME(DispatchGroup)
@interface OS_dispatch_group : OS_dispatch_object
@end

KIDO_SWIFT_NAME(DispatchSemaphore)
@interface OS_dispatch_semaphore : OS_dispatch_object
@end

KIDO_SWIFT_NAME(DispatchSourceProtocol)
@protocol OS_dispatch_source <NSObject>
@end

KIDO_SWIFT_NAME(DispatchSourceRead)
@protocol OS_dispatch_source_read <OS_dispatch_source>
@end

KIDO_SWIFT_NAME(DispatchSourceWrite)
@protocol OS_dispatch_source_write <OS_dispatch_source>
@end

KIDO_SWIFT_NAME(DispatchSourceSignal)
@protocol OS_dispatch_source_signal <OS_dispatch_source>
@end

KIDO_SWIFT_NAME(DispatchSourceProcess)
@protocol OS_dispatch_source_proc <OS_dispatch_source>
@end

KIDO_SWIFT_NAME(DispatchSourceFileSystemObject)
@protocol OS_dispatch_source_vnode <OS_dispatch_source>
@end

KIDO_SWIFT_NAME(DispatchSourceTimer)
@protocol OS_dispatch_source_timer <OS_dispatch_source>
@end

KIDO_SWIFT_NAME(DispatchSource)
@interface OS_dispatch_source : OS_dispatch_object
    <OS_dispatch_source,
     OS_dispatch_source_read,
     OS_dispatch_source_write,
     OS_dispatch_source_signal,
     OS_dispatch_source_proc,
     OS_dispatch_source_vnode,
     OS_dispatch_source_timer>
@end

@interface OS_dispatch_data : OS_dispatch_object
@end

/* C helper declarations mapped onto libSystem libdispatch exports. */
extern OS_dispatch_queue *kido_dispatch_get_main_queue(void);
extern OS_dispatch_queue *kido_dispatch_get_global_queue(long identifier, unsigned long flags);
extern OS_dispatch_queue *kido_dispatch_queue_create(
    const char *label,
    uint32_t qosClass,
    int relativePriority,
    bool concurrent,
    bool initiallyInactive,
    uint32_t autoreleaseFreq,
    OS_dispatch_queue * _Nullable target)
    KIDO_RETURNS_RETAINED
    KIDO_SWIFT_NAME(OS_dispatch_queue.init(__kidoLabel:qosClass:relativePriority:concurrent:initiallyInactive:autoreleaseFreq:target:));

extern void kido_dispatch_async(
    OS_dispatch_queue *queue,
    OS_dispatch_group * _Nullable group,
    uint32_t qosClass,
    int relativePriority,
    unsigned long flags,
    dispatch_block_t block);
extern void kido_dispatch_async_after(
    OS_dispatch_queue *queue,
    dispatch_time_t when,
    uint32_t qosClass,
    int relativePriority,
    unsigned long flags,
    dispatch_block_t block);
extern void kido_dispatch_sync_f(
    OS_dispatch_queue *queue,
    void * _Nullable context,
    void (*work)(void * _Nullable));

extern void kido_dispatch_queue_set_specific(
    OS_dispatch_queue *queue,
    const void *key,
    void * _Nullable context,
    void (* _Nullable destructor)(void * _Nullable));
extern void * _Nullable kido_dispatch_get_specific(const void *key);

extern OS_dispatch_group *kido_dispatch_group_create(void) KIDO_RETURNS_RETAINED;
extern void kido_dispatch_group_enter(OS_dispatch_group *group);
extern void kido_dispatch_group_leave(OS_dispatch_group *group);
extern long kido_dispatch_group_wait(OS_dispatch_group *group, dispatch_time_t timeout);
extern void kido_dispatch_group_notify(
    OS_dispatch_group *group,
    OS_dispatch_queue *queue,
    uint32_t qosClass,
    int relativePriority,
    unsigned long flags,
    dispatch_block_t block);

extern OS_dispatch_semaphore *kido_dispatch_semaphore_create(long value) KIDO_RETURNS_RETAINED;
extern long kido_dispatch_semaphore_wait(OS_dispatch_semaphore *sema, dispatch_time_t timeout);
extern long kido_dispatch_semaphore_signal(OS_dispatch_semaphore *sema);

extern dispatch_block_t kido_dispatch_block_create(
    uint32_t qosClass,
    int relativePriority,
    unsigned long flags,
    dispatch_block_t block) KIDO_RETURNS_RETAINED;
extern void kido_dispatch_block_perform(dispatch_block_t block);
extern void kido_dispatch_block_cancel(dispatch_block_t block);
extern long kido_dispatch_block_testcancel(dispatch_block_t block);
extern long kido_dispatch_block_wait(dispatch_block_t block, dispatch_time_t timeout);
extern void kido_dispatch_block_notify(dispatch_block_t block, OS_dispatch_queue *queue, dispatch_block_t notifyBlock);
extern void kido_dispatch_queue_async_block(OS_dispatch_queue *queue, dispatch_block_t block);
extern void kido_dispatch_queue_after_block(OS_dispatch_queue *queue, dispatch_time_t when, dispatch_block_t block);

extern dispatch_time_t kido_dispatch_time_now(void);
extern dispatch_time_t kido_dispatch_time_add(dispatch_time_t when, int64_t delta);

extern id<OS_dispatch_source_read> kido_dispatch_source_make_read(int32_t fd, OS_dispatch_queue * _Nullable queue) KIDO_RETURNS_RETAINED;
extern id<OS_dispatch_source_write> kido_dispatch_source_make_write(int32_t fd, OS_dispatch_queue * _Nullable queue) KIDO_RETURNS_RETAINED;
extern id<OS_dispatch_source_signal> kido_dispatch_source_make_signal(int32_t sig, OS_dispatch_queue * _Nullable queue) KIDO_RETURNS_RETAINED;
extern id<OS_dispatch_source_proc> kido_dispatch_source_make_proc(int32_t pid, unsigned long mask, OS_dispatch_queue * _Nullable queue) KIDO_RETURNS_RETAINED;
extern id<OS_dispatch_source_vnode> kido_dispatch_source_make_vnode(int32_t fd, unsigned long mask, OS_dispatch_queue * _Nullable queue) KIDO_RETURNS_RETAINED;
extern id<OS_dispatch_source_timer> kido_dispatch_source_make_timer(unsigned long flags, OS_dispatch_queue * _Nullable queue) KIDO_RETURNS_RETAINED;

extern void kido_dispatch_source_set_event_handler(
    id<OS_dispatch_source> source,
    uint32_t qosClass,
    int relativePriority,
    unsigned long flags,
    dispatch_block_t _Nullable handler);
extern void kido_dispatch_source_set_cancel_handler(
    id<OS_dispatch_source> source,
    uint32_t qosClass,
    int relativePriority,
    unsigned long flags,
    dispatch_block_t _Nullable handler);
extern void kido_dispatch_source_set_registration_handler(
    id<OS_dispatch_source> source,
    uint32_t qosClass,
    int relativePriority,
    unsigned long flags,
    dispatch_block_t _Nullable handler);
extern void kido_dispatch_source_cancel(id<OS_dispatch_source> source);
extern long kido_dispatch_source_testcancel(id<OS_dispatch_source> source);
extern void kido_dispatch_source_resume(id<OS_dispatch_source> source);
extern void kido_dispatch_source_suspend(id<OS_dispatch_source> source);
extern void kido_dispatch_source_activate(id<OS_dispatch_source> source);
extern void kido_dispatch_source_set_timer(
    id<OS_dispatch_source_timer> source,
    dispatch_time_t start,
    uint64_t interval,
    uint64_t leeway);

extern OS_dispatch_data *kido_dispatch_data_empty(void);
extern OS_dispatch_data *kido_dispatch_data_create(const void * _Nullable buffer, size_t size) KIDO_RETURNS_RETAINED;
extern size_t kido_dispatch_data_get_size(OS_dispatch_data *data);
extern void kido_dispatch_data_copy_bytes(OS_dispatch_data *data, void *dst, size_t maxBytes);

NS_ASSUME_NONNULL_END

#endif /* KIDO_DISPATCH_OVERLAY_SHIM_H */
