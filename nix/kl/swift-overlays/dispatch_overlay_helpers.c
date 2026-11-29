/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include <Block.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

typedef uint64_t dispatch_time_t;
typedef void *dispatch_queue_t;
typedef void *dispatch_queue_attr_t;
typedef void *dispatch_group_t;
typedef void *dispatch_semaphore_t;
typedef void *dispatch_source_t;
typedef void *dispatch_data_t;
typedef const void *dispatch_source_type_t;
typedef void (^dispatch_block_t)(void);

extern char _dispatch_main_q[];
extern char _dispatch_queue_attr_concurrent[];
extern char _dispatch_data_empty[];
extern char _dispatch_source_type_read[];
extern char _dispatch_source_type_write[];
extern char _dispatch_source_type_signal[];
extern char _dispatch_source_type_proc[];
extern char _dispatch_source_type_vnode[];
extern char _dispatch_source_type_timer[];

extern dispatch_queue_t dispatch_get_global_queue(long identifier, unsigned long flags);
extern dispatch_queue_attr_t dispatch_queue_attr_make_with_qos_class(
    dispatch_queue_attr_t attr, unsigned int qos_class, int relative_priority);
extern dispatch_queue_attr_t dispatch_queue_attr_make_initially_inactive(dispatch_queue_attr_t attr);
extern dispatch_queue_attr_t dispatch_queue_attr_make_with_autorelease_frequency(
    dispatch_queue_attr_t attr, unsigned long frequency);
extern dispatch_queue_t dispatch_queue_create_with_target(
    const char *label, dispatch_queue_attr_t attr, dispatch_queue_t target)
    __asm__("_dispatch_queue_create_with_target$V2");

extern void dispatch_async(dispatch_queue_t queue, dispatch_block_t block);
extern void dispatch_after(dispatch_time_t when, dispatch_queue_t queue, dispatch_block_t block);
extern void dispatch_sync_f(dispatch_queue_t queue, void *context, void (*work)(void *));
extern void dispatch_queue_set_specific(
    dispatch_queue_t queue, const void *key, void *context, void (*destructor)(void *));
extern void *dispatch_get_specific(const void *key);

extern dispatch_group_t dispatch_group_create(void);
extern void dispatch_group_enter(dispatch_group_t group);
extern void dispatch_group_leave(dispatch_group_t group);
extern long dispatch_group_wait(dispatch_group_t group, dispatch_time_t timeout);
extern void dispatch_group_notify(dispatch_group_t group, dispatch_queue_t queue, dispatch_block_t block);
extern void dispatch_group_async(dispatch_group_t group, dispatch_queue_t queue, dispatch_block_t block);

extern dispatch_semaphore_t dispatch_semaphore_create(long value);
extern long dispatch_semaphore_wait(dispatch_semaphore_t dsema, dispatch_time_t timeout);
extern long dispatch_semaphore_signal(dispatch_semaphore_t dsema);

extern dispatch_block_t dispatch_block_create_with_qos_class(
    unsigned long flags, unsigned int qos_class, int relative_priority, dispatch_block_t block);
extern void dispatch_block_perform(unsigned long flags, dispatch_block_t block);
extern void dispatch_block_cancel(dispatch_block_t block);
extern long dispatch_block_testcancel(dispatch_block_t block);
extern long dispatch_block_wait(dispatch_block_t block, dispatch_time_t timeout);
extern void dispatch_block_notify(dispatch_block_t block, dispatch_queue_t queue, dispatch_block_t notification_block);

extern dispatch_time_t dispatch_time(dispatch_time_t when, int64_t delta);

extern dispatch_source_t dispatch_source_create(
    dispatch_source_type_t type, uintptr_t handle, unsigned long mask, dispatch_queue_t queue);
extern void dispatch_source_set_event_handler(dispatch_source_t source, dispatch_block_t handler);
extern void dispatch_source_set_cancel_handler(dispatch_source_t source, dispatch_block_t handler);
extern void dispatch_source_set_registration_handler(dispatch_source_t source, dispatch_block_t handler);
extern void dispatch_source_cancel(dispatch_source_t source);
extern long dispatch_source_testcancel(dispatch_source_t source);
extern void dispatch_resume(void *object);
extern void dispatch_suspend(void *object);
extern void dispatch_activate(void *object);
extern void dispatch_source_set_timer(
    dispatch_source_t source, dispatch_time_t start, uint64_t interval, uint64_t leeway);

extern dispatch_data_t dispatch_data_create(
    const void *buffer, size_t size, dispatch_queue_t queue, dispatch_block_t destructor);
extern size_t dispatch_data_get_size(dispatch_data_t data);
extern bool dispatch_data_apply(
    dispatch_data_t data,
    bool (^applier)(dispatch_data_t region, size_t offset, const void *buffer, size_t size));

extern void *objc_retain(void *obj);
extern void objc_release(void *obj);

__attribute__((visibility("default")))
void _swift_FORCE_LOAD_$_swiftDispatch(void) {}

static dispatch_block_t
wrap_block_if_needed(uint32_t qosClass, int relativePriority, unsigned long flags, dispatch_block_t block)
{
    if (!block)
        return NULL;
    if (qosClass == 0 && flags == 0)
        return Block_copy(block);
    return dispatch_block_create_with_qos_class(flags, qosClass, relativePriority, block);
}

__attribute__((visibility("hidden")))
dispatch_queue_t kido_dispatch_get_main_queue(void)
{
    return (dispatch_queue_t)_dispatch_main_q;
}

__attribute__((visibility("hidden")))
dispatch_queue_t kido_dispatch_get_global_queue(long identifier, unsigned long flags)
{
    return dispatch_get_global_queue(identifier, flags);
}

__attribute__((visibility("hidden")))
dispatch_queue_t kido_dispatch_queue_create(
    const char *label,
    uint32_t qosClass,
    int relativePriority,
    bool concurrent,
    bool initiallyInactive,
    uint32_t autoreleaseFreq,
    dispatch_queue_t target)
{
    dispatch_queue_attr_t attr = concurrent ? (dispatch_queue_attr_t)_dispatch_queue_attr_concurrent : NULL;
    if (initiallyInactive)
        attr = dispatch_queue_attr_make_initially_inactive(attr);
    if (autoreleaseFreq != 0)
        attr = dispatch_queue_attr_make_with_autorelease_frequency(attr, (unsigned long)autoreleaseFreq);
    if (qosClass != 0)
        attr = dispatch_queue_attr_make_with_qos_class(attr, qosClass, relativePriority);
    return dispatch_queue_create_with_target(label ? label : "", attr, target);
}

__attribute__((visibility("hidden")))
void kido_dispatch_async(
    dispatch_queue_t queue,
    dispatch_group_t group,
    uint32_t qosClass,
    int relativePriority,
    unsigned long flags,
    dispatch_block_t block)
{
    dispatch_block_t b = wrap_block_if_needed(qosClass, relativePriority, flags, block);
    if (!b)
        return;
    if (group)
        dispatch_group_async(group, queue, b);
    else
        dispatch_async(queue, b);
    Block_release(b);
}

__attribute__((visibility("hidden")))
void kido_dispatch_async_after(
    dispatch_queue_t queue,
    dispatch_time_t when,
    uint32_t qosClass,
    int relativePriority,
    unsigned long flags,
    dispatch_block_t block)
{
    dispatch_block_t b = wrap_block_if_needed(qosClass, relativePriority, flags, block);
    if (!b)
        return;
    dispatch_after(when, queue, b);
    Block_release(b);
}

__attribute__((visibility("hidden")))
void kido_dispatch_sync_f(dispatch_queue_t queue, void *context, void (*work)(void *))
{
    dispatch_sync_f(queue, context, work);
}

__attribute__((visibility("hidden")))
void kido_dispatch_queue_set_specific(
    dispatch_queue_t queue, const void *key, void *context, void (*destructor)(void *))
{
    dispatch_queue_set_specific(queue, key, context, destructor);
}

__attribute__((visibility("hidden")))
void *kido_dispatch_get_specific(const void *key)
{
    return dispatch_get_specific(key);
}

__attribute__((visibility("hidden")))
dispatch_group_t kido_dispatch_group_create(void)
{
    return dispatch_group_create();
}

__attribute__((visibility("hidden")))
void kido_dispatch_group_enter(dispatch_group_t group)
{
    dispatch_group_enter(group);
}

__attribute__((visibility("hidden")))
void kido_dispatch_group_leave(dispatch_group_t group)
{
    dispatch_group_leave(group);
}

__attribute__((visibility("hidden")))
long kido_dispatch_group_wait(dispatch_group_t group, dispatch_time_t timeout)
{
    return dispatch_group_wait(group, timeout);
}

__attribute__((visibility("hidden")))
void kido_dispatch_group_notify(
    dispatch_group_t group,
    dispatch_queue_t queue,
    uint32_t qosClass,
    int relativePriority,
    unsigned long flags,
    dispatch_block_t block)
{
    dispatch_block_t b = wrap_block_if_needed(qosClass, relativePriority, flags, block);
    if (!b)
        return;
    dispatch_group_notify(group, queue, b);
    Block_release(b);
}

__attribute__((visibility("hidden")))
dispatch_semaphore_t kido_dispatch_semaphore_create(long value)
{
    return dispatch_semaphore_create(value);
}

__attribute__((visibility("hidden")))
long kido_dispatch_semaphore_wait(dispatch_semaphore_t sema, dispatch_time_t timeout)
{
    return dispatch_semaphore_wait(sema, timeout);
}

__attribute__((visibility("hidden")))
long kido_dispatch_semaphore_signal(dispatch_semaphore_t sema)
{
    return dispatch_semaphore_signal(sema);
}

__attribute__((visibility("hidden")))
dispatch_block_t kido_dispatch_block_create(
    uint32_t qosClass, int relativePriority, unsigned long flags, dispatch_block_t block)
{
    return dispatch_block_create_with_qos_class(flags, qosClass, relativePriority, block);
}

__attribute__((visibility("hidden")))
void kido_dispatch_block_perform(dispatch_block_t block)
{
    if (block)
        block();
}

__attribute__((visibility("hidden")))
void kido_dispatch_block_cancel(dispatch_block_t block)
{
    if (block)
        dispatch_block_cancel(block);
}

__attribute__((visibility("hidden")))
long kido_dispatch_block_testcancel(dispatch_block_t block)
{
    return block ? dispatch_block_testcancel(block) : 0;
}

__attribute__((visibility("hidden")))
long kido_dispatch_block_wait(dispatch_block_t block, dispatch_time_t timeout)
{
    return block ? dispatch_block_wait(block, timeout) : 0;
}

__attribute__((visibility("hidden")))
void kido_dispatch_block_notify(dispatch_block_t block, dispatch_queue_t queue, dispatch_block_t notifyBlock)
{
    if (block && queue && notifyBlock)
        dispatch_block_notify(block, queue, notifyBlock);
}

__attribute__((visibility("hidden")))
void kido_dispatch_queue_async_block(dispatch_queue_t queue, dispatch_block_t block)
{
    if (queue && block)
        dispatch_async(queue, block);
}

__attribute__((visibility("hidden")))
void kido_dispatch_queue_after_block(dispatch_queue_t queue, dispatch_time_t when, dispatch_block_t block)
{
    if (queue && block)
        dispatch_after(when, queue, block);
}

__attribute__((visibility("hidden")))
dispatch_time_t kido_dispatch_time_now(void)
{
    return dispatch_time(0ULL, 0LL);
}

__attribute__((visibility("hidden")))
dispatch_time_t kido_dispatch_time_add(dispatch_time_t when, int64_t delta)
{
    return dispatch_time(when, delta);
}

__attribute__((visibility("hidden")))
dispatch_source_t kido_dispatch_source_make_read(int32_t fd, dispatch_queue_t queue)
{
    return dispatch_source_create((dispatch_source_type_t)_dispatch_source_type_read, (uintptr_t)fd, 0, queue);
}

__attribute__((visibility("hidden")))
dispatch_source_t kido_dispatch_source_make_write(int32_t fd, dispatch_queue_t queue)
{
    return dispatch_source_create((dispatch_source_type_t)_dispatch_source_type_write, (uintptr_t)fd, 0, queue);
}

__attribute__((visibility("hidden")))
dispatch_source_t kido_dispatch_source_make_signal(int32_t sig, dispatch_queue_t queue)
{
    return dispatch_source_create((dispatch_source_type_t)_dispatch_source_type_signal, (uintptr_t)sig, 0, queue);
}

__attribute__((visibility("hidden")))
dispatch_source_t kido_dispatch_source_make_proc(int32_t pid, unsigned long mask, dispatch_queue_t queue)
{
    return dispatch_source_create((dispatch_source_type_t)_dispatch_source_type_proc, (uintptr_t)pid, mask, queue);
}

__attribute__((visibility("hidden")))
dispatch_source_t kido_dispatch_source_make_vnode(int32_t fd, unsigned long mask, dispatch_queue_t queue)
{
    return dispatch_source_create((dispatch_source_type_t)_dispatch_source_type_vnode, (uintptr_t)fd, mask, queue);
}

__attribute__((visibility("hidden")))
dispatch_source_t kido_dispatch_source_make_timer(unsigned long flags, dispatch_queue_t queue)
{
    return dispatch_source_create((dispatch_source_type_t)_dispatch_source_type_timer, 0, flags, queue);
}

__attribute__((visibility("hidden")))
void kido_dispatch_source_set_event_handler(
    dispatch_source_t source, uint32_t qosClass, int relativePriority, unsigned long flags, dispatch_block_t handler)
{
    if (!handler) {
        dispatch_source_set_event_handler(source, NULL);
        return;
    }
    dispatch_block_t b = wrap_block_if_needed(qosClass, relativePriority, flags, handler);
    dispatch_source_set_event_handler(source, b);
    if (b) Block_release(b);
}

__attribute__((visibility("hidden")))
void kido_dispatch_source_set_cancel_handler(
    dispatch_source_t source, uint32_t qosClass, int relativePriority, unsigned long flags, dispatch_block_t handler)
{
    if (!handler) {
        dispatch_source_set_cancel_handler(source, NULL);
        return;
    }
    dispatch_block_t b = wrap_block_if_needed(qosClass, relativePriority, flags, handler);
    dispatch_source_set_cancel_handler(source, b);
    if (b) Block_release(b);
}

__attribute__((visibility("hidden")))
void kido_dispatch_source_set_registration_handler(
    dispatch_source_t source, uint32_t qosClass, int relativePriority, unsigned long flags, dispatch_block_t handler)
{
    if (!handler) {
        dispatch_source_set_registration_handler(source, NULL);
        return;
    }
    dispatch_block_t b = wrap_block_if_needed(qosClass, relativePriority, flags, handler);
    dispatch_source_set_registration_handler(source, b);
    if (b) Block_release(b);
}

__attribute__((visibility("hidden")))
void kido_dispatch_source_cancel(dispatch_source_t source)
{
    dispatch_source_cancel(source);
}

__attribute__((visibility("hidden")))
long kido_dispatch_source_testcancel(dispatch_source_t source)
{
    return dispatch_source_testcancel(source);
}

__attribute__((visibility("hidden")))
void kido_dispatch_source_resume(dispatch_source_t source)
{
    dispatch_resume(source);
}

__attribute__((visibility("hidden")))
void kido_dispatch_source_suspend(dispatch_source_t source)
{
    dispatch_suspend(source);
}

__attribute__((visibility("hidden")))
void kido_dispatch_source_activate(dispatch_source_t source)
{
    dispatch_activate(source);
}

__attribute__((visibility("hidden")))
void kido_dispatch_source_set_timer(
    dispatch_source_t source, dispatch_time_t start, uint64_t interval, uint64_t leeway)
{
    dispatch_source_set_timer(source, start, interval, leeway);
}

__attribute__((visibility("hidden")))
dispatch_data_t kido_dispatch_data_empty(void)
{
    return (dispatch_data_t)_dispatch_data_empty;
}

__attribute__((visibility("hidden")))
dispatch_data_t kido_dispatch_data_create(const void *buffer, size_t size)
{
    if (!buffer || size == 0)
        return (dispatch_data_t)_dispatch_data_empty;
    return dispatch_data_create(buffer, size, NULL, NULL);
}

__attribute__((visibility("hidden")))
size_t kido_dispatch_data_get_size(dispatch_data_t data)
{
    return data ? dispatch_data_get_size(data) : 0;
}

__attribute__((visibility("hidden")))
void kido_dispatch_data_copy_bytes(dispatch_data_t data, void *dst, size_t maxBytes)
{
    if (!data || !dst || maxBytes == 0)
        return;
    uint8_t *out = (uint8_t *)dst;
    dispatch_data_apply(data, ^bool(dispatch_data_t region, size_t offset, const void *buf, size_t size) {
        (void)region;
        if (offset >= maxBytes)
            return false;
        size_t n = size;
        if (n > maxBytes - offset)
            n = maxBytes - offset;
        memcpy(out + offset, buf, n);
        return true;
    });
}
