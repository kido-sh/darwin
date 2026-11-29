/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include <stdbool.h>
#include <stdint.h>

extern unsigned char CFEqual(const void *cf1, const void *cf2);
extern unsigned long CFHash(const void *cf);

__attribute__((visibility("default")))
void _swift_FORCE_LOAD_$_swiftCoreFoundation(void) {}

__attribute__((visibility("hidden")))
bool kido_cf_equal(const void *a, const void *b)
{
    if (a == b)
        return true;
    if (!a || !b)
        return false;
    return CFEqual(a, b) != 0;
}

__attribute__((visibility("hidden")))
unsigned long kido_cf_hash(const void *a)
{
    return a ? CFHash(a) : 0UL;
}
