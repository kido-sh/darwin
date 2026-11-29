/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Darwin libcompression implementation backed by zlib and liblzma.
 * Per Darwin libcompression semantics, COMPRESSION_ZLIB uses raw RFC 1951
 * deflate streams (windowBits = -15) and COMPRESSION_LZMA uses XZ containers.
 */
#include "compression.h"

#include <limits.h>
#include <lzma.h>
#include <string.h>
#include <zlib.h>

#define KIDO_COMP_SCRATCH_ZLIB   (64U * 1024U)
#define KIDO_COMP_SCRATCH_LZMA   (256U * 1024U)
#define KIDO_COMP_LZMA_MEMLIMIT  (256ULL * 1024ULL * 1024ULL)

size_t
compression_encode_scratch_buffer_size(compression_algorithm algorithm)
{
    switch (algorithm) {
    case COMPRESSION_ZLIB:
        return KIDO_COMP_SCRATCH_ZLIB;
    case COMPRESSION_LZMA:
        return KIDO_COMP_SCRATCH_LZMA;
    default:
        return 0;
    }
}

size_t
compression_decode_scratch_buffer_size(compression_algorithm algorithm)
{
    switch (algorithm) {
    case COMPRESSION_ZLIB:
        return KIDO_COMP_SCRATCH_ZLIB;
    case COMPRESSION_LZMA:
        return KIDO_COMP_SCRATCH_LZMA;
    default:
        return 0;
    }
}

static size_t
encode_raw_zlib(uint8_t *dst, size_t dst_size, const uint8_t *src, size_t src_size)
{
    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    if (deflateInit2(&strm, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8,
            Z_DEFAULT_STRATEGY) != Z_OK) {
        return 0;
    }

    size_t in_off = 0;
    size_t out_off = 0;
    int ret = Z_OK;

    while (ret != Z_STREAM_END) {
        if (strm.avail_in == 0 && in_off < src_size) {
            size_t chunk = src_size - in_off;
            if (chunk > (size_t)UINT_MAX)
                chunk = (size_t)UINT_MAX;
            strm.next_in = (Bytef *)(uintptr_t)(src + in_off);
            strm.avail_in = (uInt)chunk;
            in_off += chunk;
        }

        if (strm.avail_out == 0) {
            if (out_off >= dst_size) {
                deflateEnd(&strm);
                return 0;
            }
            size_t chunk = dst_size - out_off;
            if (chunk > (size_t)UINT_MAX)
                chunk = (size_t)UINT_MAX;
            strm.next_out = dst + out_off;
            strm.avail_out = (uInt)chunk;
        }

        uInt in_before = strm.avail_in;
        uInt out_before = strm.avail_out;
        int flush = (in_off >= src_size) ? Z_FINISH : Z_NO_FLUSH;
        ret = deflate(&strm, flush);
        out_off += (size_t)(out_before - strm.avail_out);
        int made_progress = (strm.avail_in != in_before) || (strm.avail_out != out_before);

        if (ret == Z_STREAM_END)
            break;
        if (ret != Z_OK && ret != Z_BUF_ERROR) {
            deflateEnd(&strm);
            return 0;
        }
        if (ret == Z_BUF_ERROR && !made_progress) {
            deflateEnd(&strm);
            return 0;
        }
    }

    deflateEnd(&strm);
    return out_off;
}

static size_t
decode_raw_zlib(uint8_t *dst, size_t dst_size, const uint8_t *src, size_t src_size)
{
    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    if (inflateInit2(&strm, -MAX_WBITS) != Z_OK)
        return 0;

    size_t in_off = 0;
    size_t out_off = 0;
    int ret = Z_OK;

    while (ret != Z_STREAM_END) {
        if (strm.avail_in == 0 && in_off < src_size) {
            size_t chunk = src_size - in_off;
            if (chunk > (size_t)UINT_MAX)
                chunk = (size_t)UINT_MAX;
            strm.next_in = (Bytef *)(uintptr_t)(src + in_off);
            strm.avail_in = (uInt)chunk;
            in_off += chunk;
        }

        if (strm.avail_out == 0) {
            if (out_off >= dst_size) {
                /* Destination full before stream finished; return dst_size per Darwin contract. */
                inflateEnd(&strm);
                return dst_size;
            }
            size_t chunk = dst_size - out_off;
            if (chunk > (size_t)UINT_MAX)
                chunk = (size_t)UINT_MAX;
            strm.next_out = dst + out_off;
            strm.avail_out = (uInt)chunk;
        }

        uInt in_before = strm.avail_in;
        uInt out_before = strm.avail_out;
        ret = inflate(&strm, Z_NO_FLUSH);
        out_off += (size_t)(out_before - strm.avail_out);
        int made_progress = (strm.avail_in != in_before) || (strm.avail_out != out_before);

        if (ret == Z_STREAM_END)
            break;
        if (ret == Z_BUF_ERROR && !made_progress) {
            inflateEnd(&strm);
            return (out_off >= dst_size) ? dst_size : 0;
        }
        if (ret != Z_OK && ret != Z_BUF_ERROR) {
            inflateEnd(&strm);
            return 0;
        }
    }

    inflateEnd(&strm);
    return out_off;
}

size_t
compression_encode_buffer(
    uint8_t *dst_buffer,
    size_t dst_size,
    const uint8_t *src_buffer,
    size_t src_size,
    void *scratch_buffer,
    compression_algorithm algorithm)
{
    (void)scratch_buffer;
    if (dst_buffer == NULL || dst_size == 0)
        return 0;
    if (src_size > 0 && src_buffer == NULL)
        return 0;

    switch (algorithm) {
    case COMPRESSION_ZLIB:
        return encode_raw_zlib(dst_buffer, dst_size, src_buffer, src_size);

    case COMPRESSION_LZMA: {
        size_t out_pos = 0;
        lzma_ret r = lzma_easy_buffer_encode(
            6, LZMA_CHECK_CRC64, NULL,
            src_buffer ? src_buffer : (const uint8_t *)"", src_size,
            dst_buffer, &out_pos, dst_size);
        return (r == LZMA_OK) ? out_pos : 0;
    }

    default:
        return 0;
    }
}

size_t
compression_decode_buffer(
    uint8_t *dst_buffer,
    size_t dst_size,
    const uint8_t *src_buffer,
    size_t src_size,
    void *scratch_buffer,
    compression_algorithm algorithm)
{
    (void)scratch_buffer;
    if (dst_buffer == NULL || dst_size == 0 || src_buffer == NULL || src_size == 0)
        return 0;

    switch (algorithm) {
    case COMPRESSION_ZLIB:
        return decode_raw_zlib(dst_buffer, dst_size, src_buffer, src_size);

    case COMPRESSION_LZMA: {
        uint64_t memlimit = KIDO_COMP_LZMA_MEMLIMIT;
        size_t in_pos = 0;
        size_t out_pos = 0;
        lzma_ret r = lzma_stream_buffer_decode(
            &memlimit, 0, NULL,
            src_buffer, &in_pos, src_size,
            dst_buffer, &out_pos, dst_size);
        return (r == LZMA_OK) ? out_pos : 0;
    }

    default:
        return 0;
    }
}
