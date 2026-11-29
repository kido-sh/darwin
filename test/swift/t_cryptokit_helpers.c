/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host ASan+UBSan regression test for CryptoKit C cryptographic helpers
 * (CommonCrypto SHA-256, constant-time compare, zeroization, and NIST P-256).
 */
#include "cryptokit_shim.h"

#include <openssl/ec.h>
#include <openssl/ecdsa.h>
#include <openssl/x509.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>

static void
test_ct_equal_and_zeroize(void)
{
    uint8_t a[32], b[32];
    for (size_t i = 0; i < sizeof(a); i++) {
        a[i] = (uint8_t)(i + 1U);
        b[i] = (uint8_t)(i + 1U);
    }
    assert(kido_ck_ct_equal(a, b, sizeof(a)));
    assert(kido_ck_ct_equal(NULL, NULL, 0));
    assert(!kido_ck_ct_equal(NULL, b, sizeof(b)));
    assert(!kido_ck_ct_equal(a, NULL, sizeof(a)));

    b[0] ^= 0x01U;
    assert(!kido_ck_ct_equal(a, b, sizeof(a)));
    b[0] ^= 0x01U;
    b[31] ^= 0x80U;
    assert(!kido_ck_ct_equal(a, b, sizeof(a)));

    kido_ck_zeroize(a, sizeof(a));
    for (size_t i = 0; i < sizeof(a); i++)
        assert(a[i] == 0);
    kido_ck_zeroize(NULL, 16);

    printf("PASS constant-time compare and zeroize\n");
}

static void
test_sha256_vectors(void)
{
    uint8_t ctx[KIDO_SHA256_CTX_SIZE];
    uint8_t out1[32], out2[32];

    /* SHA-256("") = e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 */
    static const uint8_t exp_empty[32] = {
        0xe3, 0xb0, 0xc4, 0x42, 0x98, 0xfc, 0x1c, 0x14,
        0x9a, 0xfb, 0xf4, 0xc8, 0x99, 0x6f, 0xb9, 0x24,
        0x27, 0xae, 0x41, 0xe4, 0x64, 0x9b, 0x93, 0x4c,
        0xa4, 0x95, 0x99, 0x1b, 0x78, 0x52, 0xb8, 0x55
    };
    kido_ck_sha256_init(ctx);
    kido_ck_sha256_final(ctx, out1);
    assert(kido_ck_ct_equal(out1, exp_empty, 32));

    /* Non-destructive finalize: updating after finalize must hash "abc" accurately. */
    static const uint8_t exp_abc[32] = {
        0xba, 0x78, 0x16, 0xbf, 0x8f, 0x01, 0xcf, 0xea,
        0x41, 0x41, 0x40, 0xde, 0x5d, 0xae, 0x22, 0x23,
        0xb0, 0x03, 0x61, 0xa3, 0x96, 0x17, 0x7a, 0x9c,
        0xb4, 0x10, 0xff, 0x61, 0xf2, 0x00, 0x15, 0xad
    };
    kido_ck_sha256_update(ctx, "a", 1);
    kido_ck_sha256_update(ctx, NULL, 0);
    kido_ck_sha256_update(ctx, "bc", 2);
    kido_ck_sha256_final(ctx, out1);
    kido_ck_sha256_final(ctx, out2);
    assert(kido_ck_ct_equal(out1, exp_abc, 32));
    assert(kido_ck_ct_equal(out2, exp_abc, 32));

    printf("PASS SHA-256 FIPS 180-4 vectors + non-destructive finalize\n");
}

static void
test_p256_sign_verify(void)
{
    uint8_t zero[32];
    memset(zero, 0, sizeof(zero));
    assert(kido_ck_p256_validate_priv(zero) != 0);

    uint8_t ones[32];
    memset(ones, 0xFF, sizeof(ones));
    assert(kido_ck_p256_validate_priv(ones) != 0);

    /* compactRepresentable=true MUST always produce a public key with even Y. */
    for (int iter = 0; iter < 16; iter++) {
        uint8_t cpriv[32];
        uint8_t cx963[65];
        assert(kido_ck_p256_generate_priv(true, cpriv) == 0);
        assert(kido_ck_p256_validate_priv(cpriv) == 0);
        assert(kido_ck_p256_pub_x963(cpriv, cx963) == 0);
        assert(cx963[0] == 0x04U);
        /* Uncompressed x963 = 0x04 || X(32) || Y(32); even Y means LSB of Y (cx963[64]) is 0. */
        assert((cx963[64] & 1U) == 0U);
    }

    uint8_t priv[32];
    assert(kido_ck_p256_generate_priv(false, priv) == 0);
    assert(kido_ck_p256_validate_priv(priv) == 0);

    uint8_t x963[65];
    assert(kido_ck_p256_pub_x963(priv, x963) == 0);
    assert(x963[0] == 0x04U);

    uint8_t spki[128];
    size_t spki_len = 0;
    assert(kido_ck_p256_pub_spki_der(priv, spki, sizeof(spki), &spki_len) == 0);
    assert(spki_len > 64 && spki_len <= sizeof(spki));

    uint8_t digest[32];
    uint8_t ctx[KIDO_SHA256_CTX_SIZE];
    kido_ck_sha256_init(ctx);
    kido_ck_sha256_update(ctx, "p256-test-message", 17);
    kido_ck_sha256_final(ctx, digest);

    uint8_t sig_der[128];
    size_t sig_len = 0;
    assert(kido_ck_p256_ecdsa_sign_der(priv, digest, sig_der, sizeof(sig_der), &sig_len) == 0);
    assert(sig_len > 8 && sig_len <= sizeof(sig_der));

    /* Verify DER SPKI public key and DER ECDSA signature independently via OpenSSL. */
    const unsigned char *p = spki;
    EC_KEY *pub_ec = d2i_EC_PUBKEY(NULL, &p, (long)spki_len);
    assert(pub_ec != NULL);
    assert(ECDSA_verify(0, digest, 32, sig_der, (int)sig_len, pub_ec) == 1);

    /* Tampered digest must fail verification. */
    digest[0] ^= 0x01;
    assert(ECDSA_verify(0, digest, 32, sig_der, (int)sig_len, pub_ec) != 1);
    EC_KEY_free(pub_ec);

    printf("PASS P-256 keygen (compact+non-compact), x963, SPKI DER, and ECDSA sign/verify\n");
}

int
main(void)
{
    test_ct_equal_and_zeroize();
    test_sha256_vectors();
    test_p256_sign_verify();
    printf("ALL CryptoKit helper tests PASSED\n");
    return 0;
}
