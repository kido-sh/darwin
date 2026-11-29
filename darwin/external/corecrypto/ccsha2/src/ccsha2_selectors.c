/*
 * Copyright (C) 2026, Samuel Zormeister.
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

#include "ccsha2_internal.h"

#if CC_ARCH_ARM64 && CC_ENABLE_ASM && !CC_PLATFORM_LINUX && (CC_PLATFORM_XNU || CC_PLATFORM_DARWIN)
static int ccsha256_arm64_has_sha2(void)
{
#if CC_PLATFORM_XNU
    uint64_t isar0;
    __asm__ volatile("mrs %0, ID_AA64ISAR0_EL1" : "=r"(isar0));
    return ((isar0 >> 12) & 0xFU) >= 1U;
#else
    /* ARM64 commpage _COMM_PAGE_CPU_CAPABILITIES64 and kHasARMv8Crypto */
    const uint64_t caps = *(volatile const uint64_t *)(uintptr_t)0x0000000FFFFFC010ULL;
    return (caps & 0x01000000ULL) != 0;
#endif
}
#endif

const struct ccdigest_info *ccsha224_di(void)
{
#if CC_ARCH_ARM64 && CC_ENABLE_ASM && !CC_PLATFORM_LINUX && (CC_PLATFORM_XNU || CC_PLATFORM_DARWIN)
    if (ccsha256_arm64_has_sha2()) {
        return &ccsha224_arm64_sha2_di;
    }
#endif
    return &ccsha224_ltc_di;
}

const struct ccdigest_info *ccsha256_di(void)
{
#if CC_ARCH_ARM64 && CC_ENABLE_ASM && !CC_PLATFORM_LINUX && (CC_PLATFORM_XNU || CC_PLATFORM_DARWIN)
    if (ccsha256_arm64_has_sha2()) {
        return &ccsha256_arm64_sha2_di;
    }
#endif
    return &ccsha256_ltc_di;
}

const struct ccdigest_info *ccsha384_di(void)
{
    return &ccsha384_ltc_di;
}

const struct ccdigest_info *ccsha512_di(void)
{
    return &ccsha512_ltc_di;
}

const struct ccdigest_info *ccsha512_224_di(void)
{
    return &ccsha512_224_ltc_di;
}

const struct ccdigest_info *ccsha512_256_di(void)
{
    return &ccsha512_256_ltc_di;
}
