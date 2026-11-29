/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host ASan+UBSan regression test for clean-room libcompression.dylib.
 */
#include "compression.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void
test_roundtrip(compression_algorithm alg, const char *name)
{
    const size_t n = 64 * 1024 + 137;
    uint8_t *src = (uint8_t *)malloc(n);
    uint8_t *enc = (uint8_t *)malloc(n + 4096);
    uint8_t *dec = (uint8_t *)malloc(n + 64);
    assert(src && enc && dec);

    for (size_t i = 0; i < n; i++) {
        src[i] = (uint8_t)((i < n / 2) ? ('A' + (i % 7)) : ((i * 131U) & 0xFFU));
    }

    assert(compression_encode_scratch_buffer_size(alg) > 0);
    assert(compression_decode_scratch_buffer_size(alg) > 0);

    size_t enc_len = compression_encode_buffer(enc, n + 4096, src, n, NULL, alg);
    assert(enc_len > 0 && enc_len < n);

    memset(dec, 0xCC, n + 64);
    size_t dec_len = compression_decode_buffer(dec, n + 64, enc, enc_len, NULL, alg);
    assert(dec_len == n);
    assert(memcmp(dec, src, n) == 0);

    /* Destination too small on encode must fail cleanly with 0. */
    assert(compression_encode_buffer(enc, 4, src, n, NULL, alg) == 0);

    /* Truncated input on decode must fail cleanly with 0. */
    assert(compression_decode_buffer(dec, n, enc, enc_len / 3, NULL, alg) == 0);

    /* Corrupt input must fail cleanly with 0. */
    uint8_t garbage[32];
    memset(garbage, 0xFF, sizeof(garbage));
    assert(compression_decode_buffer(dec, n, garbage, sizeof(garbage), NULL, alg) == 0);

    free(src);
    free(enc);
    free(dec);
    printf("PASS %s roundtrip (in=%zu -> enc=%zu)\n", name, n, enc_len);
}

static void
test_edge_cases(void)
{
    uint8_t buf[64];
    uint8_t out[64];

    assert(compression_encode_scratch_buffer_size(COMPRESSION_LZFSE) == 0);
    assert(compression_decode_scratch_buffer_size(COMPRESSION_LZFSE) == 0);
    assert(compression_encode_buffer(NULL, 64, buf, 10, NULL, COMPRESSION_ZLIB) == 0);
    assert(compression_encode_buffer(out, 0, buf, 10, NULL, COMPRESSION_ZLIB) == 0);
    assert(compression_encode_buffer(out, 64, NULL, 10, NULL, COMPRESSION_ZLIB) == 0);
    assert(compression_decode_buffer(NULL, 64, buf, 10, NULL, COMPRESSION_ZLIB) == 0);
    assert(compression_decode_buffer(out, 0, buf, 10, NULL, COMPRESSION_ZLIB) == 0);
    assert(compression_decode_buffer(out, 64, NULL, 10, NULL, COMPRESSION_ZLIB) == 0);
    assert(compression_decode_buffer(out, 64, buf, 0, NULL, COMPRESSION_ZLIB) == 0);
    assert(compression_encode_buffer(out, 64, buf, 10, NULL, COMPRESSION_LZFSE) == 0);
    assert(compression_decode_buffer(out, 64, buf, 10, NULL, COMPRESSION_LZFSE) == 0);

    /* Small payload + exact-size decode buffer. */
    const char *msg = "hello clean-room compression!";
    size_t mlen = strlen(msg);
    size_t elen = compression_encode_buffer(out, sizeof(out), (const uint8_t *)msg, mlen, NULL, COMPRESSION_ZLIB);
    assert(elen > 0);
    size_t dlen = compression_decode_buffer(buf, mlen, out, elen, NULL, COMPRESSION_ZLIB);
    assert(dlen == mlen && memcmp(buf, msg, mlen) == 0);

    /* Zero-progress / truncated raw deflate and tiny output buffers must terminate cleanly. */
    for (size_t trunc = 1; trunc < elen; trunc++) {
        assert(compression_decode_buffer(buf, sizeof(buf), out, trunc, NULL, COMPRESSION_ZLIB) == 0);
    }
    /* Truncated stream with smaller dst than uncompressed payload must never infinite-loop. */
    assert(compression_decode_buffer(buf, 4, out, elen, NULL, COMPRESSION_ZLIB) == 4);
    /* Empty input raw deflate roundtrip + tiny dst failure on encode. */
    size_t empty_enc = compression_encode_buffer(out, sizeof(out), (const uint8_t *)"", 0, NULL, COMPRESSION_ZLIB);
    assert(empty_enc > 0);
    assert(compression_encode_buffer(out, 1, (const uint8_t *)msg, mlen, NULL, COMPRESSION_ZLIB) == 0);

    printf("PASS edge cases\n");
}

int
main(void)
{
    test_edge_cases();
    test_roundtrip(COMPRESSION_ZLIB, "COMPRESSION_ZLIB");
    test_roundtrip(COMPRESSION_LZMA, "COMPRESSION_LZMA");
    printf("ALL libcompression tests PASSED\n");
    return 0;
}
