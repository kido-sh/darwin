/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef KIDO_CRYPTOKIT_SHIM_H
#define KIDO_CRYPTOKIT_SHIM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define KIDO_SHA256_CTX_SIZE 128

_Pragma("clang assume_nonnull begin")

void kido_ck_zeroize(void * _Nullable buf, size_t len);
bool kido_ck_ct_equal(const void * _Nullable a, const void * _Nullable b, size_t len);

void kido_ck_sha256_init(void *ctx_buf);
void kido_ck_sha256_update(void *ctx_buf, const void * _Nullable data, size_t len);
void kido_ck_sha256_final(const void *ctx_buf, uint8_t *out32);

/* P-256 operations backed by LibreSSL libcrypto. */
int32_t kido_ck_p256_generate_priv(bool compact_representable, uint8_t *out32);
int32_t kido_ck_p256_validate_priv(const uint8_t *priv32);
int32_t kido_ck_p256_pub_x963(const uint8_t *priv32, uint8_t *out65);
int32_t kido_ck_p256_pub_spki_der(const uint8_t *priv32, uint8_t *out_buf, size_t out_cap, size_t *out_len);
int32_t kido_ck_p256_ecdsa_sign_der(
    const uint8_t *priv32,
    const uint8_t *digest32,
    uint8_t *out_sig,
    size_t out_cap,
    size_t *out_len);

_Pragma("clang assume_nonnull end")

#endif /* KIDO_CRYPTOKIT_SHIM_H */
