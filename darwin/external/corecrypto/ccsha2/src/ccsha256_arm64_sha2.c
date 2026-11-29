/*
 * SPDX-License-Identifier: MPL-2.0
 * Copyright (c) 2026 The kido authors.
 *
 * ARMv8.0-A FEAT_SHA256 hardware-accelerated SHA-256 block compression.
 * Uses only caller-saved AdvSIMD registers (v0-v7, v16-v18), leaving
 * callee-saved d8-d15 untouched for both EL0 userland and EL1 kernel/kext.
 */

#include "ccsha2_internal.h"

#if CC_ARCH_ARM64 && CC_ENABLE_ASM && !CC_PLATFORM_LINUX && (CC_PLATFORM_XNU || CC_PLATFORM_DARWIN)

#define SHA256_4ROUNDS_SCHEDULE(w0, w1, w2, w3, koff) \
    "ldr      q2, [%[k], #" #koff "]\n\t"             \
    "add      v3.4s, " #w0 ".4s, v2.4s\n\t"           \
    "orr      v16.16b, v0.16b, v0.16b\n\t"            \
    "sha256h  q0, q1, v3.4s\n\t"                      \
    "sha256h2 q1, q16, v3.4s\n\t"                     \
    "sha256su0 " #w0 ".4s, " #w1 ".4s\n\t"            \
    "sha256su1 " #w0 ".4s, " #w2 ".4s, " #w3 ".4s\n\t"

#define SHA256_4ROUNDS_FINAL(w0, koff)                \
    "ldr      q2, [%[k], #" #koff "]\n\t"             \
    "add      v3.4s, " #w0 ".4s, v2.4s\n\t"           \
    "orr      v16.16b, v0.16b, v0.16b\n\t"            \
    "sha256h  q0, q1, v3.4s\n\t"                      \
    "sha256h2 q1, q16, v3.4s\n\t"

__attribute__((target("sha2")))
void ccsha256_arm64_sha2_compress(ccdigest_state_t state, size_t nblocks, const void *data)
{
    if (nblocks == 0) {
        return;
    }

    uint32_t *st = ccdigest_u32(state);
    const uint8_t *buf = (const uint8_t *)data;
    const uint32_t *k = ccsha256_K;

    __asm__ volatile(
        "ldp      q0, q1, [%[st]]\n\t"
        "1:\n\t"
        "orr      v17.16b, v0.16b, v0.16b\n\t"
        "orr      v18.16b, v1.16b, v1.16b\n\t"
        "ldp      q4, q5, [%[buf]]\n\t"
        "ldp      q6, q7, [%[buf], #32]\n\t"
        "add      %[buf], %[buf], #64\n\t"
        "rev32    v4.16b, v4.16b\n\t"
        "rev32    v5.16b, v5.16b\n\t"
        "rev32    v6.16b, v6.16b\n\t"
        "rev32    v7.16b, v7.16b\n\t"

        SHA256_4ROUNDS_SCHEDULE(v4, v5, v6, v7, 0)
        SHA256_4ROUNDS_SCHEDULE(v5, v6, v7, v4, 16)
        SHA256_4ROUNDS_SCHEDULE(v6, v7, v4, v5, 32)
        SHA256_4ROUNDS_SCHEDULE(v7, v4, v5, v6, 48)
        SHA256_4ROUNDS_SCHEDULE(v4, v5, v6, v7, 64)
        SHA256_4ROUNDS_SCHEDULE(v5, v6, v7, v4, 80)
        SHA256_4ROUNDS_SCHEDULE(v6, v7, v4, v5, 96)
        SHA256_4ROUNDS_SCHEDULE(v7, v4, v5, v6, 112)
        SHA256_4ROUNDS_SCHEDULE(v4, v5, v6, v7, 128)
        SHA256_4ROUNDS_SCHEDULE(v5, v6, v7, v4, 144)
        SHA256_4ROUNDS_SCHEDULE(v6, v7, v4, v5, 160)
        SHA256_4ROUNDS_SCHEDULE(v7, v4, v5, v6, 176)

        SHA256_4ROUNDS_FINAL(v4, 192)
        SHA256_4ROUNDS_FINAL(v5, 208)
        SHA256_4ROUNDS_FINAL(v6, 224)
        SHA256_4ROUNDS_FINAL(v7, 240)

        "add      v0.4s, v0.4s, v17.4s\n\t"
        "add      v1.4s, v1.4s, v18.4s\n\t"
        "subs     %[n], %[n], #1\n\t"
        "b.ne     1b\n\t"
        "stp      q0, q1, [%[st]]\n\t"
        : [buf] "+r"(buf), [n] "+r"(nblocks)
        : [st] "r"(st), [k] "r"(k)
        : "v0", "v1", "v2", "v3", "v4", "v5", "v6", "v7",
          "v16", "v17", "v18", "cc", "memory"
    );
}

const struct ccdigest_info ccsha256_arm64_sha2_di = {
    .output_size = CCSHA256_OUTPUT_SIZE,
    .state_size = CCSHA256_STATE_SIZE,
    .block_size = CCSHA256_BLOCK_SIZE,
    .oid_size = ccoid_sha256_len,
    .oid = ccoid_sha256,
    .initial_state = &ccsha256_initial_state,
    .compress = &ccsha256_arm64_sha2_compress,
    .final = &ccdigest_final_64be,

    .digest_impl_name = "ARM64-SHA2",
};

const struct ccdigest_info ccsha224_arm64_sha2_di = {
    .output_size = CCSHA224_OUTPUT_SIZE,
    .state_size = CCSHA256_STATE_SIZE,
    .block_size = CCSHA256_BLOCK_SIZE,
    .oid_size = ccoid_sha224_len,
    .oid = ccoid_sha224,
    .initial_state = &ccsha224_initial_state,
    .compress = &ccsha256_arm64_sha2_compress,
    .final = &ccdigest_final_64be,

    .digest_impl_name = "ARM64-SHA2",
};

#else
typedef int ccsha256_arm64_sha2_unused;
#endif
