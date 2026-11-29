/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include <arpa/inet.h>
#include <dispatch/dispatch.h>
#include <objc/NSObject.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

@interface KidoSecProtocolStub : NSObject
@end

@implementation KidoSecProtocolStub
- (id)retain {
    return self;
}
- (oneway void)release {
}
- (id)autorelease {
    return self;
}
@end

static id g_sec_options_singleton = nil;
static id g_sec_metadata_singleton = nil;

static void
kido_nw_init_singletons(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        g_sec_options_singleton = [[KidoSecProtocolStub alloc] init];
        g_sec_metadata_singleton = [[KidoSecProtocolStub alloc] init];
    });
}

id
kido_nw_create_sec_protocol_options(void)
{
    kido_nw_init_singletons();
    return g_sec_options_singleton;
}

id
kido_nw_create_sec_protocol_metadata(void)
{
    kido_nw_init_singletons();
    return g_sec_metadata_singleton;
}

void
kido_nw_dispatch_async(dispatch_queue_t queue, void (^block)(void))
{
    if (queue != NULL && block != NULL) {
        dispatch_async(queue, block);
    }
}

bool
kido_nw_parse_ipv4(const char *str, uint8_t *out4)
{
    if (str == NULL || out4 == NULL)
        return false;
    struct in_addr addr;
    if (inet_pton(AF_INET, str, &addr) != 1)
        return false;
    memcpy(out4, &addr, 4);
    return true;
}

bool
kido_nw_parse_ipv6(const char *str, uint8_t *out16)
{
    if (str == NULL || out16 == NULL)
        return false;
    struct in6_addr addr;
    if (inet_pton(AF_INET6, str, &addr) != 1)
        return false;
    memcpy(out16, &addr, 16);
    return true;
}

void *
kido_nw_lock_create(void)
{
    pthread_mutex_t *m = (pthread_mutex_t *)calloc(1, sizeof(pthread_mutex_t));
    if (m != NULL) {
        pthread_mutex_init(m, NULL);
    }
    return m;
}

void
kido_nw_lock_destroy(void *lock)
{
    if (lock != NULL) {
        pthread_mutex_t *m = (pthread_mutex_t *)lock;
        pthread_mutex_destroy(m);
        free(m);
    }
}

void
kido_nw_lock_lock(void *lock)
{
    if (lock != NULL) {
        pthread_mutex_lock((pthread_mutex_t *)lock);
    }
}

void
kido_nw_lock_unlock(void *lock)
{
    if (lock != NULL) {
        pthread_mutex_unlock((pthread_mutex_t *)lock);
    }
}
