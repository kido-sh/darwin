/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * C cryptographic helpers for clean-room CryptoKit.framework, backed by
 * CommonCrypto (SHA-256) and LibreSSL libcrypto (NIST P-256 EC/ECDSA).
 */
#include "cryptokit_shim.h"

#include <CommonCrypto/CommonDigest.h>
#include <openssl/bn.h>
#include <openssl/crypto.h>
#include <openssl/ec.h>
#include <openssl/ecdsa.h>
#include <openssl/err.h>
#include <openssl/obj_mac.h>
#include <openssl/x509.h>
#include <limits.h>
#include <string.h>

_Static_assert(sizeof(CC_SHA256_CTX) <= KIDO_SHA256_CTX_SIZE,
    "CC_SHA256_CTX exceeds KIDO_SHA256_CTX_SIZE");

void
kido_ck_zeroize(void *buf, size_t len)
{
    if (buf != NULL && len > 0)
        OPENSSL_cleanse(buf, len);
}

bool
kido_ck_ct_equal(const void *a, const void *b, size_t len)
{
    if (len == 0)
        return true;
    if (a == NULL || b == NULL)
        return false;
    return CRYPTO_memcmp(a, b, len) == 0;
}

void
kido_ck_sha256_init(void *ctx_buf)
{
    if (ctx_buf == NULL)
        return;
    CC_SHA256_CTX ctx;
    memset(&ctx, 0, sizeof(ctx));
    CC_SHA256_Init(&ctx);
    memcpy(ctx_buf, &ctx, sizeof(ctx));
    OPENSSL_cleanse(&ctx, sizeof(ctx));
}

void
kido_ck_sha256_update(void *ctx_buf, const void *data, size_t len)
{
    if (ctx_buf == NULL || data == NULL || len == 0)
        return;
    CC_SHA256_CTX ctx;
    memcpy(&ctx, ctx_buf, sizeof(ctx));
    const uint8_t *p = (const uint8_t *)data;
    size_t remaining = len;
    while (remaining > 0) {
        CC_LONG chunk = (remaining > (size_t)UINT_MAX) ? (CC_LONG)UINT_MAX : (CC_LONG)remaining;
        CC_SHA256_Update(&ctx, p, chunk);
        p += chunk;
        remaining -= (size_t)chunk;
    }
    memcpy(ctx_buf, &ctx, sizeof(ctx));
    OPENSSL_cleanse(&ctx, sizeof(ctx));
}

void
kido_ck_sha256_final(const void *ctx_buf, uint8_t *out32)
{
    if (ctx_buf == NULL || out32 == NULL)
        return;
    CC_SHA256_CTX copy;
    memcpy(&copy, ctx_buf, sizeof(copy));
    CC_SHA256_Final(out32, &copy);
    OPENSSL_cleanse(&copy, sizeof(copy));
}

static EC_KEY *
load_p256_priv(const uint8_t *priv32)
{
    if (priv32 == NULL)
        return NULL;
    EC_KEY *eckey = EC_KEY_new_by_curve_name(NID_X9_62_prime256v1);
    if (!eckey)
        return NULL;

    BIGNUM *priv = BN_bin2bn(priv32, 32, NULL);
    if (priv)
        BN_set_flags(priv, BN_FLG_CONSTTIME);
    const EC_GROUP *group = EC_KEY_get0_group(eckey);
    BIGNUM *order = BN_new();
    EC_POINT *pub = group ? EC_POINT_new(group) : NULL;

    if (!priv || !group || !order || !pub ||
        EC_GROUP_get_order(group, order, NULL) != 1 ||
        BN_is_zero(priv) || BN_cmp(priv, order) >= 0 ||
        EC_KEY_set_private_key(eckey, priv) != 1 ||
        EC_POINT_mul(group, pub, priv, NULL, NULL, NULL) != 1 ||
        EC_KEY_set_public_key(eckey, pub) != 1) {
        EC_POINT_free(pub);
        BN_free(order);
        BN_clear_free(priv);
        EC_KEY_free(eckey);
        ERR_clear_error();
        return NULL;
    }

    EC_POINT_free(pub);
    BN_free(order);
    BN_clear_free(priv);
    return eckey;
}

int32_t
kido_ck_p256_generate_priv(bool compact_representable, uint8_t *out32)
{
    if (out32 == NULL)
        return -1;
    EC_KEY *eckey = EC_KEY_new_by_curve_name(NID_X9_62_prime256v1);
    if (!eckey)
        return -1;
    if (EC_KEY_generate_key(eckey) != 1) {
        EC_KEY_free(eckey);
        ERR_clear_error();
        return -1;
    }

    const BIGNUM *priv = EC_KEY_get0_private_key(eckey);
    const EC_GROUP *group = EC_KEY_get0_group(eckey);
    const EC_POINT *pub = EC_KEY_get0_public_key(eckey);
    if (!priv || !group || !pub) {
        EC_KEY_free(eckey);
        ERR_clear_error();
        return -1;
    }

    BIGNUM *adjusted = NULL;
    const BIGNUM *selected = priv;

    if (compact_representable) {
        uint8_t comp[33];
        size_t clen = EC_POINT_point2oct(group, pub, POINT_CONVERSION_COMPRESSED,
            comp, sizeof(comp), NULL);
        if (clen != sizeof(comp)) {
            OPENSSL_cleanse(comp, sizeof(comp));
            EC_KEY_free(eckey);
            ERR_clear_error();
            return -1;
        }
        if (comp[0] == 0x03U) {
            /* Negate d -> order - d so the resulting public key has even Y (0x02). */
            BIGNUM *order = BN_new();
            adjusted = BN_new();
            if (adjusted)
                BN_set_flags(adjusted, BN_FLG_CONSTTIME);
            if (!order || !adjusted ||
                EC_GROUP_get_order(group, order, NULL) != 1 ||
                BN_sub(adjusted, order, priv) != 1 ||
                BN_is_zero(adjusted) || BN_cmp(adjusted, order) >= 0) {
                OPENSSL_cleanse(comp, sizeof(comp));
                BN_free(order);
                BN_clear_free(adjusted);
                EC_KEY_free(eckey);
                ERR_clear_error();
                return -1;
            }
            BN_free(order);
            selected = adjusted;
        }
        OPENSSL_cleanse(comp, sizeof(comp));
    }

    int n = BN_num_bytes(selected);
    if (n <= 0 || n > 32) {
        BN_clear_free(adjusted);
        EC_KEY_free(eckey);
        ERR_clear_error();
        return -1;
    }
    memset(out32, 0, 32);
    BN_bn2bin(selected, out32 + (32 - n));
    BN_clear_free(adjusted);
    EC_KEY_free(eckey);
    return 0;
}

int32_t
kido_ck_p256_validate_priv(const uint8_t *priv32)
{
    if (priv32 == NULL)
        return -1;
    EC_KEY *eckey = load_p256_priv(priv32);
    if (!eckey)
        return -1;
    EC_KEY_free(eckey);
    return 0;
}

int32_t
kido_ck_p256_pub_x963(const uint8_t *priv32, uint8_t *out65)
{
    if (priv32 == NULL || out65 == NULL)
        return -1;
    EC_KEY *eckey = load_p256_priv(priv32);
    if (!eckey)
        return -1;
    const EC_GROUP *group = EC_KEY_get0_group(eckey);
    const EC_POINT *pub = EC_KEY_get0_public_key(eckey);
    size_t n = EC_POINT_point2oct(group, pub, POINT_CONVERSION_UNCOMPRESSED, out65, 65, NULL);
    EC_KEY_free(eckey);
    if (n != 65) {
        ERR_clear_error();
        return -1;
    }
    return 0;
}

int32_t
kido_ck_p256_pub_spki_der(const uint8_t *priv32, uint8_t *out_buf, size_t out_cap, size_t *out_len)
{
    if (out_len == NULL)
        return -1;
    *out_len = 0;
    if (priv32 == NULL || out_buf == NULL || out_cap == 0)
        return -1;
    EC_KEY *eckey = load_p256_priv(priv32);
    if (!eckey)
        return -1;
    int der_len = i2d_EC_PUBKEY(eckey, NULL);
    if (der_len <= 0 || (size_t)der_len > out_cap) {
        EC_KEY_free(eckey);
        ERR_clear_error();
        return -1;
    }
    unsigned char *p = out_buf;
    int wrote = i2d_EC_PUBKEY(eckey, &p);
    EC_KEY_free(eckey);
    if (wrote <= 0 || (size_t)wrote > out_cap) {
        ERR_clear_error();
        return -1;
    }
    *out_len = (size_t)wrote;
    return 0;
}

int32_t
kido_ck_p256_ecdsa_sign_der(
    const uint8_t *priv32,
    const uint8_t *digest32,
    uint8_t *out_sig,
    size_t out_cap,
    size_t *out_len)
{
    if (out_len == NULL)
        return -1;
    *out_len = 0;
    if (priv32 == NULL || digest32 == NULL || out_sig == NULL || out_cap == 0)
        return -1;
    EC_KEY *eckey = load_p256_priv(priv32);
    if (!eckey)
        return -1;

    ECDSA_SIG *sig = ECDSA_do_sign(digest32, 32, eckey);
    EC_KEY_free(eckey);
    if (!sig) {
        ERR_clear_error();
        return -1;
    }

    int der_len = i2d_ECDSA_SIG(sig, NULL);
    if (der_len <= 0 || (size_t)der_len > out_cap) {
        ECDSA_SIG_free(sig);
        ERR_clear_error();
        return -1;
    }
    unsigned char *p = out_sig;
    int wrote = i2d_ECDSA_SIG(sig, &p);
    ECDSA_SIG_free(sig);
    if (wrote <= 0 || (size_t)wrote > out_cap) {
        ERR_clear_error();
        return -1;
    }
    *out_len = (size_t)wrote;
    return 0;
}
