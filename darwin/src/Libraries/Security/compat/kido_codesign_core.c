/*
 * kido_codesign_core.c - Bounds-checked Mach-O CodeDirectory, CMS cert chain,
 * and SecRequirement parser/evaluator core.
 *
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "kido_codesign_core.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Mach-O constants (declared locally so host and target builds share 100% identical logic). */
#define KIDO_FAT_MAGIC        0xcafebabeU
#define KIDO_FAT_MAGIC_64     0xcafebabfU
#define KIDO_MH_MAGIC_64      0xfeedfacfU
#define KIDO_LC_CODE_SIG      0x0000001dU
#define KIDO_FAT_ARCH_SIZE    20U
#define KIDO_FAT_ARCH_64_SIZE 32U
#define KIDO_MH_64_SIZE       32U
#define KIDO_LC_HDR_SIZE      8U
#define KIDO_LINKEDIT_SIZE    16U

#define KIDO_CD_MIN_SIZE      44U
#define KIDO_CD_V20200        0x20200U
#define KIDO_CD_V20300        0x20300U
#define KIDO_CD_MIN_V20200    52U
#define KIDO_CD_MIN_V20300    64U
#define KIDO_MIN_PAGE_SHIFT   12U
#define KIDO_MAX_PAGE_SHIFT   30U

/* Official Apple Root CA SHA-256 certificate fingerprints (G1, G2, G3). */
static const uint8_t kAppleRootSha256[3][KIDO_CS_SHA256_LEN] = {
    /* Apple Root CA (G1) */
    {
        0xb0, 0xb1, 0x73, 0x0e, 0xcb, 0xc7, 0xff, 0x45,
        0x05, 0x14, 0x2c, 0x49, 0xf1, 0x29, 0x5e, 0x6e,
        0xda, 0x6b, 0xca, 0xed, 0x7e, 0x2c, 0x68, 0xc5,
        0xbe, 0x91, 0xb5, 0xa1, 0x10, 0x01, 0xf0, 0x24
    },
    /* Apple Root CA - G2 */
    {
        0xc2, 0xb9, 0xb0, 0x42, 0xdd, 0x57, 0x83, 0x0e,
        0x7d, 0x11, 0x7d, 0xac, 0x55, 0xac, 0x8a, 0xe1,
        0x94, 0x07, 0xd3, 0x8e, 0x41, 0xd8, 0x8f, 0x32,
        0x15, 0xbc, 0x3a, 0x89, 0x04, 0x44, 0xa0, 0x50
    },
    /* Apple Root CA - G3 */
    {
        0x63, 0x34, 0x3a, 0xbf, 0xb8, 0x9a, 0x6a, 0x03,
        0xeb, 0xb5, 0x7e, 0x9b, 0x3f, 0x5f, 0xa7, 0xbe,
        0x7c, 0x4f, 0x5c, 0x75, 0x6f, 0x30, 0x17, 0xb3,
        0xa8, 0xc4, 0x88, 0xc3, 0x65, 0x3e, 0x91, 0x79
    }
};

static inline uint32_t
rd_be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8)  | (uint32_t)p[3];
}

static inline uint64_t
rd_be64(const uint8_t *p)
{
    return ((uint64_t)rd_be32(p) << 32) | (uint64_t)rd_be32(p + 4);
}

static inline uint32_t
rd_le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

bool
kido_cs_is_apple_root_sha256(const uint8_t sha256[KIDO_CS_SHA256_LEN])
{
    if (!sha256)
        return false;
    for (size_t i = 0; i < 3; i++) {
        uint8_t diff = 0;
        for (size_t j = 0; j < KIDO_CS_SHA256_LEN; j++)
            diff |= (uint8_t)(sha256[j] ^ kAppleRootSha256[i][j]);
        if (diff == 0)
            return true;
    }
    return false;
}

kido_cs_status_t
kido_cs_find_macho_signature(
    const uint8_t *file_buf,
    size_t file_len,
    uint32_t want_cputype,
    const uint8_t **out_slice,
    size_t *out_slice_len,
    const uint8_t **out_sig,
    size_t *out_sig_len)
{
    if (!file_buf || file_len < KIDO_MH_64_SIZE ||
        !out_slice || !out_slice_len || !out_sig || !out_sig_len)
        return KIDO_CS_ERR_PARAM;

    *out_slice = NULL;
    *out_slice_len = 0;
    *out_sig = NULL;
    *out_sig_len = 0;

    const uint8_t *slice = file_buf;
    size_t slice_len = file_len;
    uint32_t be_magic = rd_be32(file_buf);

    if (be_magic == KIDO_FAT_MAGIC || be_magic == KIDO_FAT_MAGIC_64) {
        size_t entry_sz = (be_magic == KIDO_FAT_MAGIC) ? KIDO_FAT_ARCH_SIZE : KIDO_FAT_ARCH_64_SIZE;
        uint32_t nfat = rd_be32(file_buf + 4);
        size_t max_nfat = (file_len - 8U) / entry_sz;
        if (nfat == 0 || (size_t)nfat > max_nfat)
            return KIDO_CS_ERR_FORMAT;

        slice = NULL;
        slice_len = 0;
        const uint8_t *fallback_slice = NULL;
        size_t fallback_len = 0;

        for (uint32_t i = 0; i < nfat; i++) {
            const uint8_t *ent = file_buf + 8U + (size_t)i * entry_sz;
            uint32_t cputype = rd_be32(ent);
            uint64_t off64, sz64;
            if (be_magic == KIDO_FAT_MAGIC) {
                off64 = rd_be32(ent + 8);
                sz64 = rd_be32(ent + 12);
            } else {
                off64 = rd_be64(ent + 8);
                sz64 = rd_be64(ent + 16);
            }
            if (off64 > (uint64_t)file_len || sz64 > (uint64_t)file_len - off64)
                return KIDO_CS_ERR_FORMAT;
            if (sz64 < KIDO_MH_64_SIZE)
                continue;
            if (cputype == want_cputype) {
                slice = file_buf + (size_t)off64;
                slice_len = (size_t)sz64;
                break;
            }
            if (!fallback_slice) {
                fallback_slice = file_buf + (size_t)off64;
                fallback_len = (size_t)sz64;
            }
        }
        if (!slice) {
            if (!fallback_slice)
                return KIDO_CS_ERR_FORMAT;
            slice = fallback_slice;
            slice_len = fallback_len;
        }
    }

    if (slice_len < KIDO_MH_64_SIZE || rd_le32(slice) != KIDO_MH_MAGIC_64)
        return KIDO_CS_ERR_FORMAT;

    uint32_t ncmds = rd_le32(slice + 16);
    uint32_t sizeofcmds = rd_le32(slice + 20);
    if ((uint64_t)sizeofcmds > (uint64_t)(slice_len - KIDO_MH_64_SIZE))
        return KIDO_CS_ERR_FORMAT;

    size_t pos = KIDO_MH_64_SIZE;
    size_t end = KIDO_MH_64_SIZE + (size_t)sizeofcmds;

    for (uint32_t i = 0; i < ncmds; i++) {
        if (pos > end || end - pos < KIDO_LC_HDR_SIZE)
            return KIDO_CS_ERR_FORMAT;
        uint32_t cmd = rd_le32(slice + pos);
        uint32_t cmdsize = rd_le32(slice + pos + 4);
        if (cmdsize < KIDO_LC_HDR_SIZE || (size_t)cmdsize > end - pos)
            return KIDO_CS_ERR_FORMAT;

        if (cmd == KIDO_LC_CODE_SIG) {
            if (cmdsize < KIDO_LINKEDIT_SIZE)
                return KIDO_CS_ERR_FORMAT;
            uint32_t dataoff = rd_le32(slice + pos + 8);
            uint32_t datasize = rd_le32(slice + pos + 12);
            if (datasize < 12U)
                return KIDO_CS_ERR_FORMAT;
            if ((uint64_t)dataoff > (uint64_t)slice_len ||
                (uint64_t)datasize > (uint64_t)slice_len - (uint64_t)dataoff)
                return KIDO_CS_ERR_FORMAT;

            *out_slice = slice;
            *out_slice_len = slice_len;
            *out_sig = slice + dataoff;
            *out_sig_len = datasize;
            return KIDO_CS_OK;
        }
        pos += (size_t)cmdsize;
    }

    *out_slice = slice;
    *out_slice_len = slice_len;
    return KIDO_CS_ERR_UNSIGNED;
}

const uint8_t *
kido_cs_find_blob(
    const uint8_t *sig,
    size_t sig_len,
    uint32_t slot,
    size_t *out_blob_len)
{
    if (!sig || sig_len < 12U || !out_blob_len)
        return NULL;
    *out_blob_len = 0;

    if (rd_be32(sig) != KIDO_CS_MAGIC_EMBEDDED_SIG)
        return NULL;

    uint32_t total_len = rd_be32(sig + 4);
    if (total_len < 12U || (size_t)total_len > sig_len)
        return NULL;
    size_t eff_len = (size_t)total_len;

    uint32_t count = rd_be32(sig + 8);
    if ((size_t)count > (eff_len - 12U) / 8U)
        return NULL;

    for (uint32_t i = 0; i < count; i++) {
        size_t idx_off = 12U + (size_t)i * 8U;
        uint32_t type = rd_be32(sig + idx_off);
        uint32_t off = rd_be32(sig + idx_off + 4);
        if (type != slot)
            continue;
        if ((uint64_t)off > (uint64_t)eff_len || (uint64_t)(eff_len - off) < 8U)
            return NULL;
        uint32_t inner_len = rd_be32(sig + off + 4);
        if (inner_len < 8U || (uint64_t)inner_len > (uint64_t)(eff_len - off))
            return NULL;
        *out_blob_len = (size_t)inner_len;
        return sig + off;
    }
    return NULL;
}

static bool
copy_bounded_cstring(const uint8_t *buf, size_t buf_len, uint32_t off, char *dst, size_t dst_cap)
{
    if (!buf || !dst || dst_cap == 0 || (size_t)off >= buf_len)
        return false;
    const uint8_t *start = buf + off;
    size_t avail = buf_len - (size_t)off;
    const void *nul = memchr(start, 0, avail);
    if (!nul)
        return false;
    size_t len = (size_t)((const uint8_t *)nul - start);
    if (len == 0 || len >= dst_cap)
        return false;
    memcpy(dst, start, len);
    dst[len] = '\0';
    return true;
}

kido_cs_status_t
kido_cs_parse_single_cd(
    const uint8_t *cd,
    size_t cd_len,
    kido_cs_hash_fn hash_fn,
    kido_cs_cd_t *out_cd)
{
    if (!cd || !out_cd || cd_len < KIDO_CD_MIN_SIZE)
        return KIDO_CS_ERR_FORMAT;

    memset(out_cd, 0, sizeof(*out_cd));
    if (rd_be32(cd) != KIDO_CS_MAGIC_CODEDIRECTORY)
        return KIDO_CS_ERR_FORMAT;

    uint32_t blob_len = rd_be32(cd + 4);
    if (blob_len < KIDO_CD_MIN_SIZE || (size_t)blob_len > cd_len)
        return KIDO_CS_ERR_FORMAT;

    uint32_t version = rd_be32(cd + 8);
    uint32_t flags = rd_be32(cd + 12);
    uint32_t hash_offset = rd_be32(cd + 16);
    uint32_t ident_offset = rd_be32(cd + 20);
    uint32_t n_special = rd_be32(cd + 24);
    uint32_t n_code = rd_be32(cd + 28);
    uint32_t code_limit32 = rd_be32(cd + 32);
    uint8_t hash_size = cd[36];
    uint8_t hash_type = cd[37];
    uint8_t page_shift = cd[39];

    /* Validate hash type and exact expected digest length. */
    if (hash_type == KIDO_CS_HASHTYPE_SHA1) {
        if (hash_size != KIDO_CS_SHA1_LEN)
            return KIDO_CS_ERR_FORMAT;
    } else if (hash_type == KIDO_CS_HASHTYPE_SHA256) {
        if (hash_size != KIDO_CS_SHA256_LEN)
            return KIDO_CS_ERR_FORMAT;
    } else if (hash_type == KIDO_CS_HASHTYPE_SHA256_TRUNCATED) {
        if (hash_size != KIDO_CS_SHA1_LEN)
            return KIDO_CS_ERR_FORMAT;
    } else {
        return KIDO_CS_ERR_FORMAT;
    }

    /* Validate pageShift against shift UB and absurd page sizes. */
    size_t page_size = 0;
    if (page_shift != 0) {
        if (page_shift < KIDO_MIN_PAGE_SHIFT || page_shift > KIDO_MAX_PAGE_SHIFT)
            return KIDO_CS_ERR_FORMAT;
        page_size = (size_t)1U << page_shift;
    }

    /* Overflow-safe bounds check for special and code hash arrays:
     * special hashes live at [hash_offset - n_special*hash_size, hash_offset)
     * and must never overlap the CodeDirectory header. */
    size_t min_hdr_size = KIDO_CD_MIN_SIZE;
    if (version >= KIDO_CD_V20300 && blob_len >= KIDO_CD_MIN_V20300)
        min_hdr_size = KIDO_CD_MIN_V20300;
    else if (version >= KIDO_CD_V20200 && blob_len >= KIDO_CD_MIN_V20200)
        min_hdr_size = KIDO_CD_MIN_V20200;

    if ((size_t)hash_offset < min_hdr_size || (size_t)hash_offset > (size_t)blob_len)
        return KIDO_CS_ERR_FORMAT;
    if ((uint64_t)n_special > (uint64_t)(hash_offset - min_hdr_size) / (uint64_t)hash_size)
        return KIDO_CS_ERR_FORMAT;
    if ((uint64_t)n_code > (uint64_t)(blob_len - hash_offset) / (uint64_t)hash_size)
        return KIDO_CS_ERR_FORMAT;

    uint64_t code_limit = (uint64_t)code_limit32;
    if (version >= KIDO_CD_V20300 && blob_len >= KIDO_CD_MIN_V20300) {
        uint64_t cl64 = rd_be64(cd + 56);
        if (cl64 != 0)
            code_limit = cl64;
    }

    if (ident_offset != 0) {
        if (ident_offset < KIDO_CD_MIN_SIZE ||
            !copy_bounded_cstring(cd, blob_len, ident_offset,
                                  out_cd->identifier, sizeof(out_cd->identifier)))
            return KIDO_CS_ERR_FORMAT;
    }

    if (version >= KIDO_CD_V20200 && blob_len >= KIDO_CD_MIN_V20200) {
        uint32_t team_offset = rd_be32(cd + 48);
        if (team_offset != 0) {
            if (team_offset < KIDO_CD_MIN_V20200 ||
                !copy_bounded_cstring(cd, blob_len, team_offset,
                                      out_cd->team_id, sizeof(out_cd->team_id)))
                return KIDO_CS_ERR_FORMAT;
        }
    }

    out_cd->cd = cd;
    out_cd->cd_len = (size_t)blob_len;
    out_cd->version = version;
    out_cd->flags = flags;
    out_cd->hash_offset = hash_offset;
    out_cd->n_special = n_special;
    out_cd->n_code = n_code;
    out_cd->code_limit = code_limit;
    out_cd->hash_type = hash_type;
    out_cd->hash_size = hash_size;
    out_cd->page_shift = page_shift;
    out_cd->page_size = page_size;

    if (hash_fn) {
        uint8_t digest[KIDO_CS_SHA256_LEN];
        uint8_t htype = (hash_type == KIDO_CS_HASHTYPE_SHA1)
                            ? KIDO_CS_HASHTYPE_SHA1
                            : KIDO_CS_HASHTYPE_SHA256;
        hash_fn(htype, cd, (size_t)blob_len, digest);
        out_cd->cdhash_len = (htype == KIDO_CS_HASHTYPE_SHA1)
                                 ? KIDO_CS_SHA1_LEN
                                 : KIDO_CS_SHA256_LEN;
        memcpy(out_cd->cdhash, digest, out_cd->cdhash_len);
    }

    return KIDO_CS_OK;
}

kido_cs_status_t
kido_cs_parse_code_directories(
    const uint8_t *sig,
    size_t sig_len,
    kido_cs_hash_fn hash_fn,
    kido_cs_cd_t *out_best,
    kido_cs_cd_t *out_slot0)
{
    if (!sig || !out_best || !out_slot0)
        return KIDO_CS_ERR_PARAM;

    size_t cd0_len = 0;
    const uint8_t *cd0 = kido_cs_find_blob(sig, sig_len, KIDO_CS_SLOT_CODEDIRECTORY, &cd0_len);
    if (!cd0)
        return KIDO_CS_ERR_FORMAT;

    kido_cs_status_t st = kido_cs_parse_single_cd(cd0, cd0_len, hash_fn, out_slot0);
    if (st != KIDO_CS_OK)
        return st;

    *out_best = *out_slot0;

    for (uint32_t s = KIDO_CS_SLOT_ALT_CD_BASE;
         s < KIDO_CS_SLOT_ALT_CD_BASE + KIDO_CS_SLOT_ALT_CD_COUNT; s++) {
        size_t alt_len = 0;
        const uint8_t *alt = kido_cs_find_blob(sig, sig_len, s, &alt_len);
        if (!alt)
            continue;
        kido_cs_cd_t parsed;
        if (kido_cs_parse_single_cd(alt, alt_len, hash_fn, &parsed) != KIDO_CS_OK)
            return KIDO_CS_ERR_FORMAT;
        /* Anti-tamper invariant: every alternate CD MUST agree on identifier, teamID, and ad-hoc flag. */
        if (strcmp(parsed.identifier, out_slot0->identifier) != 0 ||
            strcmp(parsed.team_id, out_slot0->team_id) != 0 ||
            (parsed.flags & KIDO_CS_FLAG_ADHOC) != (out_slot0->flags & KIDO_CS_FLAG_ADHOC)) {
            return KIDO_CS_ERR_FORMAT;
        }
        if (out_best->hash_type != KIDO_CS_HASHTYPE_SHA256 &&
            parsed.hash_type == KIDO_CS_HASHTYPE_SHA256) {
            *out_best = parsed;
        }
    }

    return KIDO_CS_OK;
}

kido_cs_status_t
kido_cs_verify_code_pages(
    const uint8_t *slice,
    size_t slice_len,
    const kido_cs_cd_t *cd,
    kido_cs_hash_fn hash_fn)
{
    if (!slice || !cd || !hash_fn)
        return KIDO_CS_ERR_PARAM;

    if (cd->code_limit > (uint64_t)slice_len)
        return KIDO_CS_ERR_FORMAT;

    if (cd->code_limit == 0) {
        return (cd->n_code == 0) ? KIDO_CS_OK : KIDO_CS_ERR_FORMAT;
    }

    size_t page = (cd->page_shift != 0) ? cd->page_size : (size_t)cd->code_limit;
    if (page == 0)
        return KIDO_CS_ERR_FORMAT;

    uint64_t expected_pages = (cd->code_limit + (uint64_t)page - 1U) / (uint64_t)page;
    if ((uint64_t)cd->n_code != expected_pages)
        return KIDO_CS_ERR_FORMAT;

    uint8_t htype = (cd->hash_type == KIDO_CS_HASHTYPE_SHA1)
                        ? KIDO_CS_HASHTYPE_SHA1
                        : KIDO_CS_HASHTYPE_SHA256;
    uint8_t digest[KIDO_CS_SHA256_LEN];

    for (uint32_t i = 0; i < cd->n_code; i++) {
        uint64_t start64 = (uint64_t)i * (uint64_t)page;
        if (start64 >= cd->code_limit)
            return KIDO_CS_ERR_FORMAT;
        uint64_t rem = cd->code_limit - start64;
        size_t chunk = (rem < (uint64_t)page) ? (size_t)rem : page;
        hash_fn(htype, slice + (size_t)start64, chunk, digest);
        const uint8_t *expected = cd->cd + cd->hash_offset + (size_t)i * cd->hash_size;
        if (memcmp(digest, expected, cd->hash_size) != 0)
            return KIDO_CS_ERR_HASH_MISMATCH;
    }

    return KIDO_CS_OK;
}

/* --- Bounds-checked DER & X.509 certificate chain parser --- */

static bool
der_read_tlv(
    const uint8_t **p,
    const uint8_t *end,
    uint8_t *out_tag,
    const uint8_t **out_val,
    size_t *out_len)
{
    const uint8_t *q = *p;
    if (q >= end || (size_t)(end - q) < 2U)
        return false;
    uint8_t tag = *q++;
    /* Reject tag 0x00 (reserved EOC marker) and multi-octet high-tag numbers. */
    if (tag == 0x00U || (tag & 0x1fU) == 0x1fU)
        return false;
    uint8_t lb = *q++;
    size_t len = 0;
    if ((lb & 0x80U) == 0) {
        len = lb;
    } else {
        size_t n = (size_t)(lb & 0x7fU);
        if (n == 0 || n > 4U || (size_t)(end - q) < n)
            return false;
        /* Canonical DER: no leading zero length octet, and long form only for >= 128. */
        if (q[0] == 0x00U)
            return false;
        for (size_t i = 0; i < n; i++)
            len = (len << 8) | (size_t)(*q++);
        if (n == 1U && len < 0x80U)
            return false;
    }
    if ((size_t)(end - q) < len)
        return false;
    *out_tag = tag;
    *out_val = q;
    *out_len = len;
    *p = q + len;
    return true;
}

/*
 * Bounds-checked BER TLV reader supporting indefinite-length constructed
 * encodings (length byte 0x80 terminated by 0x00 0x00 EOC), as emitted by
 * macOS codesign CMS SignedData envelopes. Individual X.509 certificates
 * continue to use strict der_read_tlv().
 */
#define KIDO_BER_MAX_DEPTH 16U

static bool
ber_read_tlv_depth(
    const uint8_t **p,
    const uint8_t *end,
    uint8_t *out_tag,
    const uint8_t **out_val,
    size_t *out_len,
    unsigned int depth)
{
    if (depth > KIDO_BER_MAX_DEPTH)
        return false;
    const uint8_t *q = *p;
    if (q >= end || (size_t)(end - q) < 2U)
        return false;
    uint8_t tag = *q++;
    /* Reject tag 0x00 (reserved for EOC) and multi-octet high-tag numbers. */
    if (tag == 0x00U || (tag & 0x1fU) == 0x1fU)
        return false;
    uint8_t lb = *q++;

    if (lb != 0x80U) {
        size_t len = 0;
        if ((lb & 0x80U) == 0) {
            len = lb;
        } else {
            size_t n = (size_t)(lb & 0x7fU);
            if (n == 0 || n > 4U || (size_t)(end - q) < n)
                return false;
            for (size_t i = 0; i < n; i++)
                len = (len << 8) | (size_t)(*q++);
        }
        if ((size_t)(end - q) < len)
            return false;
        *out_tag = tag;
        *out_val = q;
        *out_len = len;
        *p = q + len;
        return true;
    }

    /* Indefinite-length encoding is only legal on constructed tags (bit 5 set). */
    if ((tag & 0x20U) == 0)
        return false;

    const uint8_t *content_start = q;
    while (q < end) {
        if ((size_t)(end - q) >= 2U && q[0] == 0x00U && q[1] == 0x00U) {
            *out_tag = tag;
            *out_val = content_start;
            *out_len = (size_t)(q - content_start);
            *p = q + 2U;
            return true;
        }
        uint8_t ctag = 0;
        const uint8_t *cval = NULL;
        size_t clen = 0;
        if (!ber_read_tlv_depth(&q, end, &ctag, &cval, &clen, depth + 1U))
            return false;
    }
    return false;
}

static bool
ber_read_tlv(
    const uint8_t **p,
    const uint8_t *end,
    uint8_t *out_tag,
    const uint8_t **out_val,
    size_t *out_len)
{
    return ber_read_tlv_depth(p, end, out_tag, out_val, out_len, 0U);
}

static bool
decode_oid_string(const uint8_t *oid, size_t len, char *out, size_t out_cap)
{
    if (!oid || len == 0 || !out || out_cap < 8U)
        return false;
    unsigned int first = oid[0] / 40U;
    unsigned int second = oid[0] % 40U;
    if (first > 2U) {
        first = 2U;
        second = oid[0] - 80U;
    }
    int n = snprintf(out, out_cap, "%u.%u", first, second);
    if (n < 0 || (size_t)n >= out_cap)
        return false;
    size_t pos = (size_t)n;

    size_t i = 1;
    while (i < len) {
        uint64_t val = 0;
        bool terminated = false;
        for (int shift_cnt = 0; shift_cnt < 9 && i < len; shift_cnt++) {
            uint8_t b = oid[i++];
            val = (val << 7) | (uint64_t)(b & 0x7fU);
            if ((b & 0x80U) == 0) {
                terminated = true;
                break;
            }
        }
        if (!terminated)
            return false;
        int w = snprintf(out + pos, out_cap - pos, ".%llu", (unsigned long long)val);
        if (w < 0 || (size_t)w >= out_cap - pos)
            return false;
        pos += (size_t)w;
    }
    return true;
}

static void
copy_der_string(const uint8_t *val, size_t len, char *dst, size_t dst_cap)
{
    if (!val || !dst || dst_cap == 0)
        return;
    /* Reject embedded NUL bytes to prevent truncated subject field spoofing. */
    if (len > 0 && memchr(val, '\0', len) != NULL) {
        dst[0] = '\0';
        return;
    }
    if (len >= dst_cap) {
        dst[0] = '\0';
        return;
    }
    memcpy(dst, val, len);
    dst[len] = '\0';
}

/* Parse X.509 Name (SEQUENCE OF SET OF SEQUENCE { OID, value }) for CN, OU, O. */
static void
parse_x509_subject_attrs(const uint8_t *name_val, size_t name_len, kido_cs_cert_t *cert)
{
    const uint8_t *p = name_val;
    const uint8_t *end = name_val + name_len;
    while (p < end) {
        uint8_t set_tag = 0;
        const uint8_t *set_val = NULL;
        size_t set_len = 0;
        if (!der_read_tlv(&p, end, &set_tag, &set_val, &set_len) || set_tag != 0x31U)
            break;
        const uint8_t *sp = set_val;
        const uint8_t *send = set_val + set_len;
        while (sp < send) {
            uint8_t seq_tag = 0;
            const uint8_t *seq_val = NULL;
            size_t seq_len = 0;
            if (!der_read_tlv(&sp, send, &seq_tag, &seq_val, &seq_len) || seq_tag != 0x30U)
                break;
            const uint8_t *ap = seq_val;
            const uint8_t *aend = seq_val + seq_len;
            uint8_t oid_tag = 0, val_tag = 0;
            const uint8_t *oid_v = NULL, *str_v = NULL;
            size_t oid_l = 0, str_l = 0;
            if (!der_read_tlv(&ap, aend, &oid_tag, &oid_v, &oid_l) || oid_tag != 0x06U)
                continue;
            if (!der_read_tlv(&ap, aend, &val_tag, &str_v, &str_l))
                continue;
            /* X.500 attribute types: 2.5.4.3 (CN), 2.5.4.10 (O), 2.5.4.11 (OU). */
            if (oid_l == 3U && oid_v[0] == 0x55U && oid_v[1] == 0x04U) {
                if (oid_v[2] == 0x03U && cert->subject_cn[0] == '\0')
                    copy_der_string(str_v, str_l, cert->subject_cn, sizeof(cert->subject_cn));
                else if (oid_v[2] == 0x0aU && cert->subject_o[0] == '\0')
                    copy_der_string(str_v, str_l, cert->subject_o, sizeof(cert->subject_o));
                else if (oid_v[2] == 0x0bU && cert->subject_ou[0] == '\0')
                    copy_der_string(str_v, str_l, cert->subject_ou, sizeof(cert->subject_ou));
            }
        }
    }
}

static void
parse_basic_constraints(const uint8_t *ext_val, size_t ext_len, kido_cs_cert_t *cert)
{
    const uint8_t *p = ext_val;
    const uint8_t *end = ext_val + ext_len;
    uint8_t tag = 0;
    const uint8_t *seq_val = NULL;
    size_t seq_len = 0;
    if (!der_read_tlv(&p, end, &tag, &seq_val, &seq_len) || tag != 0x30U)
        return;
    cert->has_basic_constraints = true;
    const uint8_t *sp = seq_val;
    const uint8_t *send = seq_val + seq_len;
    if (sp < send) {
        const uint8_t *v = NULL;
        size_t l = 0;
        if (!der_read_tlv(&sp, send, &tag, &v, &l))
            return;
        if (tag == 0x01U && l == 1U) {
            cert->is_ca = (v[0] != 0);
            if (sp < send) {
                if (der_read_tlv(&sp, send, &tag, &v, &l) && tag == 0x02U && l >= 1U && l <= 4U && (v[0] & 0x80U) == 0) {
                    uint32_t pl = 0;
                    for (size_t k = 0; k < l; k++)
                        pl = (pl << 8) | (uint32_t)v[k];
                    cert->has_pathlen = true;
                    cert->pathlen = pl;
                }
            }
        }
    }
}

static void
parse_key_usage(const uint8_t *ext_val, size_t ext_len, kido_cs_cert_t *cert)
{
    const uint8_t *p = ext_val;
    const uint8_t *end = ext_val + ext_len;
    uint8_t tag = 0;
    const uint8_t *bs = NULL;
    size_t bs_len = 0;
    if (!der_read_tlv(&p, end, &tag, &bs, &bs_len) || tag != 0x03U || bs_len < 1U)
        return;
    uint8_t unused = bs[0];
    if (unused > 7U)
        return;
    cert->has_key_usage = true;
    /* X.509 KeyUsage BIT STRING is MSB-first: bit 5 (keyCertSign) is (bs[1] & 0x04). */
    size_t total_bits = (bs_len - 1U) * 8U;
    if (total_bits > unused && (total_bits - unused) > 5U && bs_len >= 2U) {
        cert->ku_key_cert_sign = (bs[1] & 0x04U) != 0;
    }
}

static void
parse_ext_key_usage(const uint8_t *ext_val, size_t ext_len, kido_cs_cert_t *cert)
{
    const uint8_t *p = ext_val;
    const uint8_t *end = ext_val + ext_len;
    uint8_t tag = 0;
    const uint8_t *seq_val = NULL;
    size_t seq_len = 0;
    if (!der_read_tlv(&p, end, &tag, &seq_val, &seq_len) || tag != 0x30U)
        return;
    cert->has_eku = true;
    const uint8_t *sp = seq_val;
    const uint8_t *send = seq_val + seq_len;
    while (sp < send) {
        const uint8_t *v = NULL;
        size_t l = 0;
        if (!der_read_tlv(&sp, send, &tag, &v, &l) || tag != 0x06U)
            break;
        char oid_str[KIDO_CS_MAX_OID_LEN];
        if (decode_oid_string(v, l, oid_str, sizeof(oid_str))) {
            if (strcmp(oid_str, "1.3.6.1.5.5.7.3.3") == 0 ||
                strncmp(oid_str, "1.2.840.113635.100.4.", 21) == 0) {
                cert->eku_code_sign = true;
            }
        }
    }
}

static void
parse_x509_extensions(const uint8_t *ext_wrap, size_t ext_wrap_len, kido_cs_cert_t *cert)
{
    const uint8_t *p = ext_wrap;
    const uint8_t *end = ext_wrap + ext_wrap_len;
    uint8_t seq_tag = 0;
    const uint8_t *seq_val = NULL;
    size_t seq_len = 0;
    if (!der_read_tlv(&p, end, &seq_tag, &seq_val, &seq_len) || seq_tag != 0x30U)
        return;

    const uint8_t *ep = seq_val;
    const uint8_t *eend = seq_val + seq_len;
    while (ep < eend) {
        uint8_t item_tag = 0;
        const uint8_t *item_val = NULL;
        size_t item_len = 0;
        if (!der_read_tlv(&ep, eend, &item_tag, &item_val, &item_len) || item_tag != 0x30U)
            break;
        const uint8_t *ip = item_val;
        const uint8_t *iend = item_val + item_len;
        uint8_t oid_tag = 0;
        const uint8_t *oid_v = NULL;
        size_t oid_l = 0;
        if (!der_read_tlv(&ip, iend, &oid_tag, &oid_v, &oid_l) || oid_tag != 0x06U)
            continue;
        char oid_str[KIDO_CS_MAX_OID_LEN];
        if (!decode_oid_string(oid_v, oid_l, oid_str, sizeof(oid_str)))
            continue;
        if (cert->ext_oid_count < KIDO_CS_MAX_CERT_OIDS) {
            snprintf(cert->ext_oids[cert->ext_oid_count], KIDO_CS_MAX_OID_LEN, "%s", oid_str);
            cert->ext_oid_count++;
        }
        /* Optional critical BOOLEAN (0x01), then extnValue OCTET STRING (0x04). */
        uint8_t next_tag = 0;
        const uint8_t *next_val = NULL;
        size_t next_len = 0;
        if (!der_read_tlv(&ip, iend, &next_tag, &next_val, &next_len))
            continue;
        if (next_tag == 0x01U) {
            if (!der_read_tlv(&ip, iend, &next_tag, &next_val, &next_len))
                continue;
        }
        if (next_tag != 0x04U)
            continue;
        if (strcmp(oid_str, "2.5.29.19") == 0)
            parse_basic_constraints(next_val, next_len, cert);
        else if (strcmp(oid_str, "2.5.29.15") == 0)
            parse_key_usage(next_val, next_len, cert);
        else if (strcmp(oid_str, "2.5.29.37") == 0)
            parse_ext_key_usage(next_val, next_len, cert);
    }
}

static bool
parse_x509_cert(const uint8_t *der, size_t der_len, kido_cs_hash_fn hash_fn, kido_cs_cert_t *cert)
{
    memset(cert, 0, sizeof(*cert));
    cert->der = der;
    cert->der_len = der_len;

    const uint8_t *p = der;
    const uint8_t *end = der + der_len;
    uint8_t tag = 0;
    const uint8_t *cert_val = NULL;
    size_t cert_len = 0;
    if (!der_read_tlv(&p, end, &tag, &cert_val, &cert_len) || tag != 0x30U)
        return false;

    const uint8_t *cp = cert_val;
    const uint8_t *cend = cert_val + cert_len;
    const uint8_t *tbs_val = NULL;
    size_t tbs_len = 0;
    if (!der_read_tlv(&cp, cend, &tag, &tbs_val, &tbs_len) || tag != 0x30U)
        return false;

    const uint8_t *tp = tbs_val;
    const uint8_t *tend = tbs_val + tbs_len;
    const uint8_t *fld_val = NULL;
    size_t fld_len = 0;

    /* Optional [0] version */
    const uint8_t *save = tp;
    if (!der_read_tlv(&tp, tend, &tag, &fld_val, &fld_len))
        return false;
    if (tag != 0xa0U)
        tp = save;

    /* serialNumber, signature */
    if (!der_read_tlv(&tp, tend, &tag, &fld_val, &fld_len))
        return false;
    if (!der_read_tlv(&tp, tend, &tag, &fld_val, &fld_len))
        return false;

    /* issuer */
    const uint8_t *issuer_start = tp;
    if (!der_read_tlv(&tp, tend, &tag, &fld_val, &fld_len) || tag != 0x30U)
        return false;
    cert->issuer_der = issuer_start;
    cert->issuer_der_len = (size_t)(tp - issuer_start);

    /* validity */
    if (!der_read_tlv(&tp, tend, &tag, &fld_val, &fld_len) || tag != 0x30U)
        return false;

    /* subject */
    const uint8_t *subj_start = tp;
    const uint8_t *subj_val = NULL;
    size_t subj_len = 0;
    if (!der_read_tlv(&tp, tend, &tag, &subj_val, &subj_len) || tag != 0x30U)
        return false;
    cert->subject_der = subj_start;
    cert->subject_der_len = (size_t)(tp - subj_start);
    parse_x509_subject_attrs(subj_val, subj_len, cert);

    /* subjectPublicKeyInfo */
    if (!der_read_tlv(&tp, tend, &tag, &fld_val, &fld_len) || tag != 0x30U)
        return false;

    /* Optional issuerUniqueID [1], subjectUniqueID [2], extensions [3] */
    while (tp < tend) {
        if (!der_read_tlv(&tp, tend, &tag, &fld_val, &fld_len))
            break;
        if (tag == 0xa3U) {
            parse_x509_extensions(fld_val, fld_len, cert);
            break;
        }
    }

    cert->is_self_issued = (cert->subject_der_len == cert->issuer_der_len &&
                            memcmp(cert->subject_der, cert->issuer_der, cert->subject_der_len) == 0);

    if (hash_fn) {
        hash_fn(KIDO_CS_HASHTYPE_SHA1, der, der_len, cert->sha1);
        hash_fn(KIDO_CS_HASHTYPE_SHA256, der, der_len, cert->sha256);
    }
    return true;
}

static bool
der_eq(const uint8_t *a, size_t alen, const uint8_t *b, size_t blen)
{
    return alen > 0 && alen == blen && memcmp(a, b, alen) == 0;
}

bool
kido_cs_parse_cms_certs(
    const uint8_t *cms,
    size_t cms_len,
    kido_cs_hash_fn hash_fn,
    kido_cs_cert_chain_t *out_chain)
{
    if (!cms || cms_len == 0 || !out_chain)
        return false;

    memset(out_chain, 0, sizeof(*out_chain));

    /* ContentInfo { contentType OID, [0] EXPLICIT SignedData { version, digestAlgs, encapContent, [0] certs, [1] crls?, signerInfos } } */
    static const uint8_t oid_signed_data[9] = {
        0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x02
    };
    const uint8_t *p = cms;
    const uint8_t *end = cms + cms_len;
    uint8_t tag = 0;
    const uint8_t *val = NULL;
    size_t len = 0;

    if (!ber_read_tlv(&p, end, &tag, &val, &len) || tag != 0x30U || p != end)
        return false;
    p = val;
    end = val + len;

    /* contentType MUST be id-signedData (1.2.840.113549.1.7.2) */
    if (!ber_read_tlv(&p, end, &tag, &val, &len) || tag != 0x06U ||
        len != sizeof(oid_signed_data) || memcmp(val, oid_signed_data, sizeof(oid_signed_data)) != 0)
        return false;
    /* [0] EXPLICIT SignedData (must exhaust ContentInfo) */
    if (!ber_read_tlv(&p, end, &tag, &val, &len) || tag != 0xa0U || p != end)
        return false;
    p = val;
    end = val + len;

    /* SignedData SEQUENCE (must exhaust [0] EXPLICIT) */
    if (!ber_read_tlv(&p, end, &tag, &val, &len) || tag != 0x30U || p != end)
        return false;
    p = val;
    end = val + len;

    /* Mandatory fields: version (INTEGER), digestAlgorithms (SET), encapContentInfo (SEQUENCE) */
    if (!ber_read_tlv(&p, end, &tag, &val, &len) || tag != 0x02U)
        return false;
    if (!ber_read_tlv(&p, end, &tag, &val, &len) || tag != 0x31U)
        return false;
    if (!ber_read_tlv(&p, end, &tag, &val, &len) || tag != 0x30U)
        return false;

    /* [0] IMPLICIT certificates */
    if (!ber_read_tlv(&p, end, &tag, &val, &len) || tag != 0xa0U)
        return false;

    kido_cs_cert_t raw[KIDO_CS_MAX_CERTS];
    size_t raw_count = 0;

    const uint8_t *cp = val;
    const uint8_t *cend = val + len;
    while (cp < cend) {
        if (raw_count >= KIDO_CS_MAX_CERTS)
            return false;
        const uint8_t *cstart = cp;
        uint8_t ctag = 0;
        const uint8_t *cval = NULL;
        size_t clen = 0;
        /* Every certificate MUST be a strict DER SEQUENCE and parse cleanly. */
        if (!der_read_tlv(&cp, cend, &ctag, &cval, &clen) || ctag != 0x30U)
            return false;
        if (!parse_x509_cert(cstart, (size_t)(cp - cstart), hash_fn, &raw[raw_count]))
            return false;
        raw_count++;
    }

    if (raw_count == 0 || cp != cend)
        return false;

    /* Optional [1] IMPLICIT crls, then mandatory signerInfos (SET), exhausting SignedData. */
    if (!ber_read_tlv(&p, end, &tag, &val, &len))
        return false;
    if (tag == 0xa1U) {
        if (!ber_read_tlv(&p, end, &tag, &val, &len))
            return false;
    }
    if (tag != 0x31U || p != end)
        return false;

    /* Order chain from leaf ([0]) to root ([count-1]).
     * Leaf is a certificate whose subject is not the issuer of any other cert in the set. */
    size_t leaf_idx = raw_count;
    for (size_t i = 0; i < raw_count; i++) {
        if (raw[i].is_self_issued && raw_count > 1)
            continue;
        bool issues_other = false;
        for (size_t j = 0; j < raw_count; j++) {
            if (i == j)
                continue;
            if (der_eq(raw[j].issuer_der, raw[j].issuer_der_len,
                       raw[i].subject_der, raw[i].subject_der_len)) {
                issues_other = true;
                break;
            }
        }
        if (!issues_other) {
            leaf_idx = i;
            break;
        }
    }
    if (leaf_idx == raw_count)
        leaf_idx = 0;

    bool used[KIDO_CS_MAX_CERTS];
    memset(used, 0, sizeof(used));

    size_t cur = leaf_idx;
    while (out_chain->count < raw_count) {
        out_chain->certs[out_chain->count++] = raw[cur];
        used[cur] = true;
        if (raw[cur].is_self_issued)
            break;
        size_t next = raw_count;
        for (size_t j = 0; j < raw_count; j++) {
            if (!used[j] &&
                der_eq(raw[cur].issuer_der, raw[cur].issuer_der_len,
                       raw[j].subject_der, raw[j].subject_der_len)) {
                next = j;
                break;
            }
        }
        if (next == raw_count)
            break;
        cur = next;
    }

    if (out_chain->count > 0 && hash_fn) {
        const kido_cs_cert_t *root = &out_chain->certs[out_chain->count - 1U];
        out_chain->root_is_apple_ca = kido_cs_is_apple_root_sha256(root->sha256);
    }

    return out_chain->count > 0;
}

bool
kido_cs_validate_cert_chain_constraints(const kido_cs_cert_chain_t *chain)
{
    if (!chain || chain->count == 0 || chain->count > KIDO_CS_MAX_CERTS)
        return false;

    /* Chain MUST terminate at a self-issued root certificate. */
    const kido_cs_cert_t *root = &chain->certs[chain->count - 1U];
    if (!root->is_self_issued)
        return false;

    /* Leaf EKU check: if an EKU extension is present on a non-root leaf, it must allow code signing. */
    const kido_cs_cert_t *leaf = &chain->certs[0];
    if (chain->count > 1U && leaf->has_eku && !leaf->eku_code_sign)
        return false;

    /* Validate every issuer link certs[i] <- certs[i+1] against RFC 5280 CA constraints. */
    for (size_t i = 0; i + 1U < chain->count; i++) {
        const kido_cs_cert_t *child = &chain->certs[i];
        const kido_cs_cert_t *issuer = &chain->certs[i + 1U];
        if (!der_eq(child->issuer_der, child->issuer_der_len,
                    issuer->subject_der, issuer->subject_der_len))
            return false;
        /* Issuer MUST be a CA (BasicConstraints cA=TRUE). Reject CA:FALSE or missing BC. */
        if (!issuer->has_basic_constraints || !issuer->is_ca)
            return false;
        /* If KeyUsage is present on issuer, keyCertSign bit MUST be set. */
        if (issuer->has_key_usage && !issuer->ku_key_cert_sign)
            return false;
        /* pathLenConstraint limits intermediate CAs below this issuer (count = i). */
        if (issuer->has_pathlen && i > (size_t)issuer->pathlen)
            return false;
    }

    return true;
}

kido_cs_slot_state_t
kido_cs_verify_embedded_slot(
    const uint8_t *sig,
    size_t sig_len,
    const kido_cs_cd_t *cd,
    uint32_t slot,
    kido_cs_hash_fn hash_fn)
{
    static const uint8_t zero[KIDO_CS_SHA256_LEN];
    uint8_t actual[KIDO_CS_SHA256_LEN];

    if (!sig || !cd || !hash_fn || slot == 0)
        return KIDO_CS_SLOT_INVALID;

    size_t blob_len = 0;
    const uint8_t *blob = kido_cs_find_blob(sig, sig_len, slot, &blob_len);

    bool has_nonzero_hash = false;
    const uint8_t *expected = NULL;
    if (slot <= cd->n_special) {
        size_t off = (size_t)cd->hash_offset - (size_t)slot * (size_t)cd->hash_size;
        expected = cd->cd + off;
        if (memcmp(expected, zero, cd->hash_size) != 0)
            has_nonzero_hash = true;
    }

    if (!has_nonzero_hash) {
        /* Fail closed if an unsealed blob is injected into a slot not covered by CD. */
        return (blob != NULL) ? KIDO_CS_SLOT_INVALID : KIDO_CS_SLOT_ABSENT;
    }

    if (!blob || blob_len == 0)
        return KIDO_CS_SLOT_INVALID;

    uint8_t htype = (cd->hash_type == KIDO_CS_HASHTYPE_SHA1)
                        ? KIDO_CS_HASHTYPE_SHA1
                        : KIDO_CS_HASHTYPE_SHA256;
    hash_fn(htype, blob, blob_len, actual);
    return (memcmp(actual, expected, cd->hash_size) == 0)
               ? KIDO_CS_SLOT_SEALED_OK
               : KIDO_CS_SLOT_INVALID;
}

bool
kido_cs_der_cdhash2_matches(
    const uint8_t *der,
    size_t der_len,
    const uint8_t *cdhash,
    size_t cdhash_len)
{
    if (!der || der_len == 0 || !cdhash || cdhash_len == 0)
        return false;
    const uint8_t *p = der;
    const uint8_t *end = der + der_len;
    uint8_t tag = 0;
    const uint8_t *seq_val = NULL;
    size_t seq_len = 0;
    if (!der_read_tlv(&p, end, &tag, &seq_val, &seq_len) || tag != 0x30U)
        return false;
    const uint8_t *sp = seq_val;
    const uint8_t *send = seq_val + seq_len;
    const uint8_t *oid_v = NULL;
    size_t oid_l = 0;
    if (!der_read_tlv(&sp, send, &tag, &oid_v, &oid_l) || tag != 0x06U)
        return false;
    const uint8_t *dig_v = NULL;
    size_t dig_l = 0;
    if (!der_read_tlv(&sp, send, &tag, &dig_v, &dig_l) || tag != 0x04U)
        return false;
    if (dig_l == cdhash_len && memcmp(dig_v, cdhash, cdhash_len) == 0)
        return true;
    if (cdhash_len >= KIDO_CS_CDHASH_LEN && dig_l == KIDO_CS_CDHASH_LEN &&
        memcmp(dig_v, cdhash, KIDO_CS_CDHASH_LEN) == 0)
        return true;
    return false;
}

static const char *
bounded_find(const char *hay, const char *end, const char *needle, size_t needle_len)
{
    if (!hay || !end || !needle || hay > end)
        return NULL;
    if (needle_len == 0)
        return hay;
    size_t avail = (size_t)(end - hay);
    if (avail < needle_len)
        return NULL;
    size_t limit = avail - needle_len;
    for (size_t i = 0; i <= limit; i++) {
        if (hay[i] == needle[0] && memcmp(hay + i, needle, needle_len) == 0)
            return hay + i;
    }
    return NULL;
}

static int
b64_val(unsigned char c)
{
    if (c >= 'A' && c <= 'Z') return (int)(c - 'A');
    if (c >= 'a' && c <= 'z') return (int)(c - 'a' + 26);
    if (c >= '0' && c <= '9') return (int)(c - '0' + 52);
    if (c == '+') return 62;
    if (c == '/') return 63;
    return -1;
}

static size_t
b64_decode_bounded(const char *src, size_t src_len, uint8_t *dst, size_t dst_cap)
{
    uint32_t acc = 0;
    int bits = 0;
    size_t out = 0;
    for (size_t i = 0; i < src_len; i++) {
        unsigned char c = (unsigned char)src[i];
        if (isspace(c))
            continue;
        if (c == '=')
            break;
        int v = b64_val(c);
        if (v < 0)
            return 0;
        acc = (acc << 6) | (uint32_t)v;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            if (out >= dst_cap)
                return 0;
            dst[out++] = (uint8_t)((acc >> bits) & 0xffU);
        }
    }
    return out;
}

bool
kido_cs_plist_cdhash_matches(
    const uint8_t *xml,
    size_t xml_len,
    const uint8_t cdhash20[KIDO_CS_CDHASH_LEN])
{
    if (!xml || xml_len == 0 || !cdhash20)
        return false;
    const char *p = (const char *)xml;
    const char *end = p + xml_len;
    while (p < end) {
        const char *ds = bounded_find(p, end, "<data>", 6U);
        if (!ds)
            break;
        const char *val = ds + 6U;
        const char *de = bounded_find(val, end, "</data>", 7U);
        if (!de)
            break;
        uint8_t raw[64];
        size_t n = b64_decode_bounded(val, (size_t)(de - val), raw, sizeof(raw));
        if (n >= KIDO_CS_CDHASH_LEN && memcmp(raw, cdhash20, KIDO_CS_CDHASH_LEN) == 0)
            return true;
        p = de + 7U;
    }
    return false;
}

static bool
escape_req_string(const char *src, char *dst, size_t dst_cap)
{
    if (!src || !dst || dst_cap == 0)
        return false;
    size_t out = 0;
    for (const unsigned char *p = (const unsigned char *)src; *p != '\0'; p++) {
        if (*p < 0x20U || *p == 0x7fU)
            return false;
        if (*p == '\\' || *p == '"') {
            if (out + 2U >= dst_cap)
                return false;
            dst[out++] = '\\';
            dst[out++] = (char)*p;
        } else {
            if (out + 1U >= dst_cap)
                return false;
            dst[out++] = (char)*p;
        }
    }
    dst[out] = '\0';
    return true;
}

bool
kido_cs_format_designated_requirement(
    const kido_cs_cd_t *cd,
    const kido_cs_cert_chain_t *chain,
    bool is_adhoc,
    char *out_buf,
    size_t out_cap)
{
    static const char hex[] = "0123456789abcdef";
    if (!cd || !out_buf || out_cap < 64U)
        return false;
    out_buf[0] = '\0';

    if (is_adhoc) {
        if (cd->cdhash_len < KIDO_CS_CDHASH_LEN)
            return false;
        char hstr[KIDO_CS_CDHASH_LEN * 2U + 1U];
        for (size_t i = 0; i < KIDO_CS_CDHASH_LEN; i++) {
            hstr[i * 2U] = hex[cd->cdhash[i] >> 4];
            hstr[i * 2U + 1U] = hex[cd->cdhash[i] & 0x0fU];
        }
        hstr[KIDO_CS_CDHASH_LEN * 2U] = '\0';
        int n = snprintf(out_buf, out_cap, "cdhash H\"%s\"", hstr);
        return n > 0 && (size_t)n < out_cap;
    }

    if (cd->identifier[0] == '\0')
        return false;

    char esc_id[KIDO_CS_MAX_IDENT_LEN * 2U];
    if (!escape_req_string(cd->identifier, esc_id, sizeof(esc_id)))
        return false;

    if (cd->team_id[0] != '\0') {
        char esc_team[KIDO_CS_MAX_TEAM_LEN * 2U];
        if (!escape_req_string(cd->team_id, esc_team, sizeof(esc_team)))
            return false;
        int n = snprintf(
            out_buf, out_cap,
            "identifier \"%s\" and anchor apple generic and certificate leaf[subject.OU] = \"%s\"",
            esc_id, esc_team);
        return n > 0 && (size_t)n < out_cap;
    }

    if (chain && chain->count > 0 && chain->root_is_apple_ca &&
        strcmp(chain->certs[0].subject_o, "Apple Inc.") == 0) {
        int n = snprintf(out_buf, out_cap, "identifier \"%s\" and anchor apple", esc_id);
        return n > 0 && (size_t)n < out_cap;
    }

    if (chain && chain->count > 0) {
        char hstr[KIDO_CS_SHA1_LEN * 2U + 1U];
        for (size_t i = 0; i < KIDO_CS_SHA1_LEN; i++) {
            hstr[i * 2U] = hex[chain->certs[0].sha1[i] >> 4];
            hstr[i * 2U + 1U] = hex[chain->certs[0].sha1[i] & 0x0fU];
        }
        hstr[KIDO_CS_SHA1_LEN * 2U] = '\0';
        int n = snprintf(out_buf, out_cap,
                         "identifier \"%s\" and certificate leaf = H\"%s\"", esc_id, hstr);
        return n > 0 && (size_t)n < out_cap;
    }

    return false;
}

/* --- Bounds-checked CS_Requirement binary bytecode decompiler (slot 2 designated req) --- */

typedef struct {
    const uint8_t *buf;
    size_t len;
    size_t pos;
    char *out;
    size_t out_cap;
    size_t out_len;
    unsigned int depth;
} req_decomp_t;

static bool
decomp_append(req_decomp_t *d, const char *s)
{
    size_t n = strlen(s);
    if (n >= d->out_cap - d->out_len)
        return false;
    memcpy(d->out + d->out_len, s, n);
    d->out_len += n;
    d->out[d->out_len] = '\0';
    return true;
}

static bool
decomp_append_quoted(req_decomp_t *d, const uint8_t *s, size_t n)
{
    if (n >= KIDO_CS_MAX_IDENT_LEN)
        return false;
    char tmp[KIDO_CS_MAX_IDENT_LEN];
    if (n > 0 && memchr(s, '\0', n) != NULL)
        return false;
    memcpy(tmp, s, n);
    tmp[n] = '\0';
    char esc[KIDO_CS_MAX_IDENT_LEN * 2U];
    if (!escape_req_string(tmp, esc, sizeof(esc)))
        return false;
    return decomp_append(d, "\"") && decomp_append(d, esc) && decomp_append(d, "\"");
}

static bool
decomp_append_hex(req_decomp_t *d, const uint8_t *b, size_t n)
{
    static const char hex[] = "0123456789abcdef";
    if (n == 0 || n > KIDO_CS_SHA256_LEN)
        return false;
    char hstr[KIDO_CS_SHA256_LEN * 2U + 4U];
    hstr[0] = 'H';
    hstr[1] = '"';
    for (size_t i = 0; i < n; i++) {
        hstr[2U + i * 2U] = hex[b[i] >> 4];
        hstr[2U + i * 2U + 1U] = hex[b[i] & 0x0fU];
    }
    hstr[2U + n * 2U] = '"';
    hstr[3U + n * 2U] = '\0';
    return decomp_append(d, hstr);
}

static bool
decomp_read_u32(req_decomp_t *d, uint32_t *out)
{
    if (d->pos + 4U > d->len)
        return false;
    *out = rd_be32(d->buf + d->pos);
    d->pos += 4U;
    return true;
}

static bool
decomp_read_data(req_decomp_t *d, const uint8_t **out_ptr, size_t *out_len)
{
    uint32_t n = 0;
    if (!decomp_read_u32(d, &n))
        return false;
    size_t padded = ((size_t)n + 3U) & ~(size_t)3U;
    if (padded < (size_t)n || padded > d->len - d->pos)
        return false;
    *out_ptr = d->buf + d->pos;
    *out_len = (size_t)n;
    d->pos += padded;
    return true;
}

static bool
decomp_append_slot(req_decomp_t *d, int32_t slot)
{
    char num[32];
    if (slot == 0)
        return decomp_append(d, "certificate leaf");
    if (slot == -1)
        return decomp_append(d, "certificate root");
    snprintf(num, sizeof(num), "certificate %d", (int)slot);
    return decomp_append(d, num);
}

static bool
decomp_match(req_decomp_t *d)
{
    uint32_t op = 0;
    if (!decomp_read_u32(d, &op))
        return false;
    if (op == 0U) /* matchExists */
        return decomp_append(d, " /* exists */");
    if (op == 1U) { /* matchEqual */
        const uint8_t *v = NULL;
        size_t vl = 0;
        if (!decomp_read_data(d, &v, &vl))
            return false;
        return decomp_append(d, " = ") && decomp_append_quoted(d, v, vl);
    }
    return false;
}

static bool
decomp_expr(req_decomp_t *d)
{
    if (++d->depth > KIDO_CS_MAX_REQ_DEPTH)
        return false;

    uint32_t op = 0;
    if (!decomp_read_u32(d, &op))
        return false;

    bool ok = false;
    switch (op) {
    case 0U: /* opFalse */
        ok = decomp_append(d, "never");
        break;
    case 1U: /* opTrue */
        ok = decomp_append(d, "always");
        break;
    case 2U: { /* opIdent */
        const uint8_t *v = NULL;
        size_t vl = 0;
        ok = decomp_read_data(d, &v, &vl) &&
             decomp_append(d, "identifier ") &&
             decomp_append_quoted(d, v, vl);
        break;
    }
    case 3U: /* opAppleAnchor */
        ok = decomp_append(d, "anchor apple");
        break;
    case 4U: { /* opAnchorHash */
        uint32_t slot_u = 0;
        const uint8_t *h = NULL;
        size_t hl = 0;
        ok = decomp_read_u32(d, &slot_u) &&
             decomp_read_data(d, &h, &hl) &&
             decomp_append_slot(d, (int32_t)slot_u) &&
             decomp_append(d, " = ") &&
             decomp_append_hex(d, h, hl);
        break;
    }
    case 5U: { /* opInfoKeyValue */
        const uint8_t *k = NULL, *v = NULL;
        size_t kl = 0, vl = 0;
        ok = decomp_read_data(d, &k, &kl) &&
             decomp_read_data(d, &v, &vl) &&
             decomp_append(d, "info[") &&
             decomp_append_quoted(d, k, kl) &&
             decomp_append(d, "] = ") &&
             decomp_append_quoted(d, v, vl);
        break;
    }
    case 6U: /* opAnd */
        ok = decomp_append(d, "(") && decomp_expr(d) &&
             decomp_append(d, " and ") && decomp_expr(d) &&
             decomp_append(d, ")");
        break;
    case 7U: /* opOr */
        ok = decomp_append(d, "(") && decomp_expr(d) &&
             decomp_append(d, " or ") && decomp_expr(d) &&
             decomp_append(d, ")");
        break;
    case 8U: { /* opCDHash */
        const uint8_t *h = NULL;
        size_t hl = 0;
        ok = decomp_read_data(d, &h, &hl) &&
             decomp_append(d, "cdhash ") &&
             decomp_append_hex(d, h, hl);
        break;
    }
    case 9U: /* opNot */
        ok = decomp_append(d, "(not ") && decomp_expr(d) && decomp_append(d, ")");
        break;
    case 10U: { /* opInfoKeyField */
        const uint8_t *k = NULL;
        size_t kl = 0;
        ok = decomp_read_data(d, &k, &kl) &&
             decomp_append(d, "info[") &&
             decomp_append_quoted(d, k, kl) &&
             decomp_append(d, "]") &&
             decomp_match(d);
        break;
    }
    case 11U: { /* opCertField */
        uint32_t slot_u = 0;
        const uint8_t *f = NULL;
        size_t fl = 0;
        char fname[KIDO_CS_MAX_FIELD_LEN];
        if (!decomp_read_u32(d, &slot_u) || !decomp_read_data(d, &f, &fl) ||
            fl == 0 || fl >= sizeof(fname) || memchr(f, '\0', fl) != NULL)
            break;
        memcpy(fname, f, fl);
        fname[fl] = '\0';
        for (size_t i = 0; i < fl; i++) {
            unsigned char ch = (unsigned char)fname[i];
            if (!(isalnum(ch) || ch == '.' || ch == '_' || ch == '-'))
                goto done_expr;
        }
        ok = decomp_append_slot(d, (int32_t)slot_u) &&
             decomp_append(d, "[") &&
             decomp_append(d, fname) &&
             decomp_append(d, "]") &&
             decomp_match(d);
        break;
    }
    case 14U: { /* opCertGeneric */
        uint32_t slot_u = 0;
        const uint8_t *oid_b = NULL;
        size_t oid_l = 0;
        char oid_str[KIDO_CS_MAX_OID_LEN];
        if (!decomp_read_u32(d, &slot_u) || !decomp_read_data(d, &oid_b, &oid_l) ||
            !decode_oid_string(oid_b, oid_l, oid_str, sizeof(oid_str)))
            break;
        ok = decomp_append_slot(d, (int32_t)slot_u) &&
             decomp_append(d, "[field.") &&
             decomp_append(d, oid_str) &&
             decomp_append(d, "]") &&
             decomp_match(d);
        break;
    }
    case 15U: /* opAppleGenericAnchor */
        ok = decomp_append(d, "anchor apple generic");
        break;
    case 16U: { /* opEntitlementField */
        const uint8_t *k = NULL;
        size_t kl = 0;
        ok = decomp_read_data(d, &k, &kl) &&
             decomp_append(d, "entitlement[") &&
             decomp_append_quoted(d, k, kl) &&
             decomp_append(d, "]") &&
             decomp_match(d);
        break;
    }
    default:
        ok = false;
        break;
    }

done_expr:
    d->depth--;
    return ok;
}

bool
kido_cs_extract_embedded_designated_requirement(
    const uint8_t *sig,
    size_t sig_len,
    char *out_buf,
    size_t out_cap)
{
    if (!sig || sig_len == 0 || !out_buf || out_cap < 32U)
        return false;
    out_buf[0] = '\0';

    size_t reqs_len = 0;
    const uint8_t *reqs = kido_cs_find_blob(sig, sig_len, KIDO_CS_SLOT_REQUIREMENTS, &reqs_len);
    if (!reqs || reqs_len < 12U)
        return false;
    if (rd_be32(reqs) != KIDO_CS_MAGIC_REQUIREMENTS)
        return false;
    uint32_t total_len = rd_be32(reqs + 4U);
    uint32_t count = rd_be32(reqs + 8U);
    if ((size_t)total_len > reqs_len || total_len < 12U || count > 64U)
        return false;
    if ((size_t)count > (total_len - 12U) / 8U)
        return false;

    for (uint32_t i = 0; i < count; i++) {
        uint32_t rtype = rd_be32(reqs + 12U + (size_t)i * 8U);
        uint32_t roff = rd_be32(reqs + 16U + (size_t)i * 8U);
        if (rtype != 3U) /* kSecDesignatedRequirementType */
            continue;
        if ((size_t)roff + 12U > (size_t)total_len)
            return false;
        const uint8_t *rb = reqs + roff;
        uint32_t rmagic = rd_be32(rb);
        uint32_t rlen = rd_be32(rb + 4U);
        uint32_t rkind = rd_be32(rb + 8U);
        if (rmagic != 0xfade0c00U || rkind != 1U || rlen < 12U ||
            (size_t)rlen > (size_t)total_len - (size_t)roff)
            return false;

        req_decomp_t d;
        memset(&d, 0, sizeof(d));
        d.buf = rb + 12U;
        d.len = (size_t)rlen - 12U;
        d.pos = 0;
        d.out = out_buf;
        d.out_cap = out_cap;
        d.out_len = 0;
        out_buf[0] = '\0';

        if (!decomp_expr(&d) || d.pos != d.len || d.out_len == 0) {
            out_buf[0] = '\0';
            return false;
        }
        return kido_cs_validate_requirement_syntax(out_buf) == KIDO_CS_OK;
    }

    return false;
}

/* --- Minimal bounded XML plist lookup for CSSLOT_ENTITLEMENTS --- */

static bool
entitlement_lookup(const char *xml, size_t xml_len, const char *key,
                   bool *out_exists, char *out_val, size_t out_cap)
{
    if (out_exists) *out_exists = false;
    if (out_val && out_cap > 0) out_val[0] = '\0';
    if (!xml || xml_len == 0 || !key || key[0] == '\0')
        return false;

    size_t klen = strlen(key);
    const char *p = xml;
    const char *end = xml + xml_len;

    while (p < end) {
        const char *kt = bounded_find(p, end, "<key>", 5U);
        if (!kt)
            break;
        const char *kstart = kt + 5U;
        const char *kend = bounded_find(kstart, end, "</key>", 6U);
        if (!kend)
            break;
        if ((size_t)(kend - kstart) == klen && memcmp(kstart, key, klen) == 0) {
            if (out_exists) *out_exists = true;
            const char *vp = kend + 6U;
            while (vp < end && isspace((unsigned char)*vp))
                vp++;
            if (vp + 7U <= end && memcmp(vp, "<true/>", 7U) == 0) {
                if (out_val && out_cap >= 5U) memcpy(out_val, "true", 5U);
            } else if (vp + 8U <= end && memcmp(vp, "<false/>", 8U) == 0) {
                if (out_val && out_cap >= 6U) memcpy(out_val, "false", 6U);
            } else if (vp + 8U <= end && memcmp(vp, "<string>", 8U) == 0) {
                const char *vs = vp + 8U;
                const char *ve = bounded_find(vs, end, "</string>", 9U);
                if (ve && out_val && out_cap > 0) {
                    size_t n = (size_t)(ve - vs);
                    if (n >= out_cap) n = out_cap - 1U;
                    memcpy(out_val, vs, n);
                    out_val[n] = '\0';
                }
            }
            return true;
        }
        p = kend + 6U;
    }
    return false;
}

/* --- Recursive-descent SecRequirement lexer, parser, and evaluator --- */

typedef enum {
    TOK_EOF = 0,
    TOK_IDENT,
    TOK_STRING,
    TOK_HEX,
    TOK_INT,
    TOK_LPAREN,
    TOK_RPAREN,
    TOK_LBRACKET,
    TOK_RBRACKET,
    TOK_EQ,
    TOK_NEQ,
    TOK_BANG,
    TOK_ERROR
} req_tok_kind_t;

typedef struct {
    req_tok_kind_t kind;
    char text[KIDO_CS_MAX_IDENT_LEN];
    int64_t ival;
    uint8_t hex[KIDO_CS_SHA256_LEN];
    size_t hex_len;
} req_tok_t;

typedef struct {
    const char *src;
    size_t len;
    size_t pos;
    req_tok_t cur;
    const kido_cs_eval_ctx_t *ctx; /* NULL when syntax-checking only */
    kido_cs_status_t err;
    unsigned int depth;
} req_parser_t;

static int
hex_nibble(char c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
    if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
    return -1;
}

static void
req_next(req_parser_t *p)
{
    memset(&p->cur, 0, sizeof(p->cur));

    /* Skip whitespace and C-style comments */
    for (;;) {
        while (p->pos < p->len && isspace((unsigned char)p->src[p->pos]))
            p->pos++;
        if (p->pos + 1U < p->len && p->src[p->pos] == '/' && p->src[p->pos + 1U] == '*') {
            p->pos += 2U;
            bool closed = false;
            while (p->pos + 1U < p->len) {
                if (p->src[p->pos] == '*' && p->src[p->pos + 1U] == '/') {
                    p->pos += 2U;
                    closed = true;
                    break;
                }
                p->pos++;
            }
            if (!closed) {
                p->cur.kind = TOK_ERROR;
                return;
            }
            continue;
        }
        break;
    }

    if (p->pos >= p->len) {
        p->cur.kind = TOK_EOF;
        return;
    }

    char c = p->src[p->pos];
    if (c == '(') { p->pos++; p->cur.kind = TOK_LPAREN; return; }
    if (c == ')') { p->pos++; p->cur.kind = TOK_RPAREN; return; }
    if (c == '[') { p->pos++; p->cur.kind = TOK_LBRACKET; return; }
    if (c == ']') { p->pos++; p->cur.kind = TOK_RBRACKET; return; }
    if (c == '=') {
        p->pos++;
        if (p->pos < p->len && p->src[p->pos] == '=')
            p->pos++;
        p->cur.kind = TOK_EQ;
        return;
    }
    if (c == '!') {
        p->pos++;
        if (p->pos < p->len && p->src[p->pos] == '=') {
            p->pos++;
            p->cur.kind = TOK_NEQ;
            return;
        }
        p->cur.kind = TOK_BANG;
        return;
    }

    /* Hex literal H"..." */
    if ((c == 'H' || c == 'h') && p->pos + 1U < p->len && p->src[p->pos + 1U] == '"') {
        p->pos += 2U;
        size_t nhex = 0;
        uint8_t hi = 0;
        bool have_hi = false;
        while (p->pos < p->len && p->src[p->pos] != '"') {
            char hc = p->src[p->pos++];
            if (isspace((unsigned char)hc))
                continue;
            int nib = hex_nibble(hc);
            if (nib < 0) {
                p->cur.kind = TOK_ERROR;
                return;
            }
            if (!have_hi) {
                hi = (uint8_t)nib;
                have_hi = true;
            } else {
                if (nhex >= sizeof(p->cur.hex)) {
                    p->cur.kind = TOK_ERROR;
                    return;
                }
                p->cur.hex[nhex++] = (uint8_t)((hi << 4) | (uint8_t)nib);
                have_hi = false;
            }
        }
        if (p->pos >= p->len || p->src[p->pos] != '"' || have_hi || nhex == 0) {
            p->cur.kind = TOK_ERROR;
            return;
        }
        p->pos++;
        p->cur.kind = TOK_HEX;
        p->cur.hex_len = nhex;
        return;
    }

    /* Quoted string "..." */
    if (c == '"') {
        p->pos++;
        size_t out = 0;
        while (p->pos < p->len && p->src[p->pos] != '"') {
            char sc = p->src[p->pos++];
            if (sc == '\\') {
                if (p->pos >= p->len) {
                    p->cur.kind = TOK_ERROR;
                    return;
                }
                sc = p->src[p->pos++];
            }
            if (out + 1U >= sizeof(p->cur.text)) {
                p->cur.kind = TOK_ERROR;
                return;
            }
            p->cur.text[out++] = sc;
        }
        if (p->pos >= p->len || p->src[p->pos] != '"') {
            p->cur.kind = TOK_ERROR;
            return;
        }
        p->pos++;
        p->cur.text[out] = '\0';
        p->cur.kind = TOK_STRING;
        return;
    }

    /* Signed integer (for certificate position e.g. 0, 1, -1) */
    if (isdigit((unsigned char)c) ||
        (c == '-' && p->pos + 1U < p->len && isdigit((unsigned char)p->src[p->pos + 1U]))) {
        bool neg = false;
        if (c == '-') {
            neg = true;
            p->pos++;
        }
        int64_t v = 0;
        while (p->pos < p->len && isdigit((unsigned char)p->src[p->pos])) {
            int d = p->src[p->pos++] - '0';
            if (v > 1000000) {
                p->cur.kind = TOK_ERROR;
                return;
            }
            v = v * 10 + d;
        }
        p->cur.ival = neg ? -v : v;
        p->cur.kind = TOK_INT;
        return;
    }

    /* Bare identifier / dotted attribute (e.g. subject.OU, field.1.2.840..., and, or, not) */
    if (isalpha((unsigned char)c) || c == '_') {
        size_t out = 0;
        while (p->pos < p->len) {
            char ic = p->src[p->pos];
            if (isalnum((unsigned char)ic) || ic == '_' || ic == '.' || ic == '-') {
                if (out + 1U >= sizeof(p->cur.text)) {
                    p->cur.kind = TOK_ERROR;
                    return;
                }
                p->cur.text[out++] = ic;
                p->pos++;
            } else {
                break;
            }
        }
        p->cur.text[out] = '\0';
        p->cur.kind = TOK_IDENT;
        return;
    }

    p->cur.kind = TOK_ERROR;
}

static bool req_is_kw(const req_parser_t *p, const char *kw)
{
    return p->cur.kind == TOK_IDENT && strcmp(p->cur.text, kw) == 0;
}

static bool parse_or(req_parser_t *p);

static const kido_cs_cert_t *
select_cert(const kido_cs_eval_ctx_t *ctx, int64_t pos)
{
    if (!ctx || !ctx->chain || ctx->chain->count == 0)
        return NULL;
    if (ctx->is_adhoc || !ctx->cms_sig_valid || !ctx->cert_chain_valid)
        return NULL;
    if (pos < 0) {
        int64_t idx = (int64_t)ctx->chain->count + pos;
        if (idx < 0 || (size_t)idx >= ctx->chain->count)
            return NULL;
        return &ctx->chain->certs[(size_t)idx];
    }
    if ((size_t)pos >= ctx->chain->count)
        return NULL;
    return &ctx->chain->certs[(size_t)pos];
}

static bool
cert_has_oid(const kido_cs_cert_t *cert, const char *oid)
{
    if (!cert || !oid)
        return false;
    for (size_t i = 0; i < cert->ext_oid_count; i++) {
        if (strcmp(cert->ext_oids[i], oid) == 0)
            return true;
    }
    return false;
}

static bool
parse_atom(req_parser_t *p)
{
    if (p->err != KIDO_CS_OK)
        return false;

    if (req_is_kw(p, "always")) {
        req_next(p);
        return true;
    }
    if (req_is_kw(p, "never")) {
        req_next(p);
        return false;
    }

    if (req_is_kw(p, "identifier")) {
        req_next(p);
        if (p->cur.kind == TOK_EQ)
            req_next(p);
        if (p->cur.kind != TOK_STRING && p->cur.kind != TOK_IDENT) {
            p->err = KIDO_CS_ERR_REQ_SYNTAX;
            return false;
        }
        char want[KIDO_CS_MAX_IDENT_LEN];
        memcpy(want, p->cur.text, sizeof(want));
        req_next(p);
        if (!p->ctx)
            return true;
        if (!p->ctx->cd || p->ctx->cd->identifier[0] == '\0')
            return false;
        return strcmp(p->ctx->cd->identifier, want) == 0;
    }

    if (req_is_kw(p, "cdhash")) {
        req_next(p);
        if (p->cur.kind == TOK_EQ)
            req_next(p);
        if (p->cur.kind != TOK_HEX) {
            p->err = KIDO_CS_ERR_REQ_SYNTAX;
            return false;
        }
        uint8_t want[KIDO_CS_SHA256_LEN];
        size_t wlen = p->cur.hex_len;
        memcpy(want, p->cur.hex, wlen);
        req_next(p);
        if (!p->ctx)
            return true;
        if (!p->ctx->cd || p->ctx->cd->cdhash_len < wlen ||
            (wlen != KIDO_CS_CDHASH_LEN && wlen != KIDO_CS_SHA256_LEN))
            return false;
        return memcmp(p->ctx->cd->cdhash, want, wlen) == 0;
    }

    if (req_is_kw(p, "anchor")) {
        req_next(p);
        if (req_is_kw(p, "apple")) {
            req_next(p);
            bool generic = false;
            if (req_is_kw(p, "generic")) {
                generic = true;
                req_next(p);
            }
            if (!p->ctx)
                return true;
            if (p->ctx->is_adhoc || !p->ctx->cms_sig_valid || !p->ctx->cert_chain_valid ||
                !p->ctx->chain || p->ctx->chain->count == 0 || !p->ctx->chain->root_is_apple_ca)
                return false;
            if (generic)
                return true;
            /* Strict `anchor apple`: leaf must be Apple first-party (O="Apple Inc." and no 3rd-party team). */
            const kido_cs_cert_t *leaf = &p->ctx->chain->certs[0];
            if (strcmp(leaf->subject_o, "Apple Inc.") != 0)
                return false;
            if (p->ctx->cd && p->ctx->cd->team_id[0] != '\0')
                return false;
            return true;
        }
        if (req_is_kw(p, "trusted")) {
            req_next(p);
            if (!p->ctx)
                return true;
            return !p->ctx->is_adhoc && p->ctx->cms_sig_valid &&
                   p->ctx->cert_chain_valid && p->ctx->root_is_trusted;
        }
        p->err = KIDO_CS_ERR_REQ_SYNTAX;
        return false;
    }

    if (req_is_kw(p, "certificate")) {
        req_next(p);
        int64_t pos = 0;
        if (req_is_kw(p, "leaf")) {
            pos = 0;
            req_next(p);
        } else if (req_is_kw(p, "root")) {
            pos = -1;
            req_next(p);
        } else if (p->cur.kind == TOK_INT) {
            pos = p->cur.ival;
            req_next(p);
        } else {
            p->err = KIDO_CS_ERR_REQ_SYNTAX;
            return false;
        }

        /* Form 1: certificate leaf = H"..." */
        if (p->cur.kind == TOK_EQ) {
            req_next(p);
            if (p->cur.kind != TOK_HEX) {
                p->err = KIDO_CS_ERR_REQ_SYNTAX;
                return false;
            }
            uint8_t want[KIDO_CS_SHA256_LEN];
            size_t wlen = p->cur.hex_len;
            memcpy(want, p->cur.hex, wlen);
            req_next(p);
            if (!p->ctx)
                return true;
            const kido_cs_cert_t *c = select_cert(p->ctx, pos);
            if (!c)
                return false;
            if (wlen == KIDO_CS_SHA1_LEN)
                return memcmp(c->sha1, want, KIDO_CS_SHA1_LEN) == 0;
            if (wlen == KIDO_CS_SHA256_LEN)
                return memcmp(c->sha256, want, KIDO_CS_SHA256_LEN) == 0;
            return false;
        }

        /* Form 2: certificate <pos>[<field>] (= "str" | != "str" | exists) */
        if (p->cur.kind != TOK_LBRACKET) {
            p->err = KIDO_CS_ERR_REQ_SYNTAX;
            return false;
        }
        req_next(p);
        if (p->cur.kind != TOK_IDENT && p->cur.kind != TOK_STRING) {
            p->err = KIDO_CS_ERR_REQ_SYNTAX;
            return false;
        }
        char field[KIDO_CS_MAX_FIELD_LEN];
        snprintf(field, sizeof(field), "%s", p->cur.text);
        req_next(p);
        if (p->cur.kind != TOK_RBRACKET) {
            p->err = KIDO_CS_ERR_REQ_SYNTAX;
            return false;
        }
        req_next(p);

        /* Bare `certificate <pos>[<field>]` (often followed by comment `exists`) or explicit `exists` */
        if (p->cur.kind != TOK_EQ && p->cur.kind != TOK_NEQ) {
            if (req_is_kw(p, "exists"))
                req_next(p);
            if (!p->ctx)
                return true;
            const kido_cs_cert_t *c = select_cert(p->ctx, pos);
            if (!c)
                return false;
            if (strcmp(field, "subject.OU") == 0)
                return c->subject_ou[0] != '\0';
            if (strcmp(field, "subject.CN") == 0)
                return c->subject_cn[0] != '\0';
            if (strcmp(field, "subject.O") == 0)
                return c->subject_o[0] != '\0';
            if (strncmp(field, "field.", 6) == 0)
                return cert_has_oid(c, field + 6);
            return false;
        }

        bool is_eq = (p->cur.kind == TOK_EQ);
        req_next(p);

        if (p->cur.kind != TOK_STRING && p->cur.kind != TOK_IDENT) {
            p->err = KIDO_CS_ERR_REQ_SYNTAX;
            return false;
        }
        char want[KIDO_CS_MAX_FIELD_LEN];
        snprintf(want, sizeof(want), "%s", p->cur.text);
        req_next(p);

        if (!p->ctx)
            return true;

        const kido_cs_cert_t *c = select_cert(p->ctx, pos);
        if (!c)
            return false;

        const char *actual = NULL;
        if (strcmp(field, "subject.OU") == 0) {
            actual = c->subject_ou;
            /* Cross-check CodeDirectory team_id consistency whenever evaluating the leaf cert. */
            bool is_leaf = (p->ctx->chain && p->ctx->chain->count > 0 && c == &p->ctx->chain->certs[0]);
            if (is_eq && is_leaf && p->ctx->cd && p->ctx->cd->team_id[0] != '\0' &&
                strcmp(p->ctx->cd->team_id, want) != 0)
                return false;
        } else if (strcmp(field, "subject.CN") == 0) {
            actual = c->subject_cn;
        } else if (strcmp(field, "subject.O") == 0) {
            actual = c->subject_o;
        } else {
            return false;
        }

        if (actual[0] == '\0')
            return false;
        bool eq = (strcmp(actual, want) == 0);
        return is_eq ? eq : !eq;
    }

    if (req_is_kw(p, "entitlement") || req_is_kw(p, "info")) {
        bool is_ent = req_is_kw(p, "entitlement");
        req_next(p);
        if (p->cur.kind != TOK_LBRACKET) {
            p->err = KIDO_CS_ERR_REQ_SYNTAX;
            return false;
        }
        req_next(p);
        if (p->cur.kind != TOK_STRING && p->cur.kind != TOK_IDENT) {
            p->err = KIDO_CS_ERR_REQ_SYNTAX;
            return false;
        }
        char key[KIDO_CS_MAX_FIELD_LEN];
        snprintf(key, sizeof(key), "%s", p->cur.text);
        req_next(p);
        if (p->cur.kind != TOK_RBRACKET) {
            p->err = KIDO_CS_ERR_REQ_SYNTAX;
            return false;
        }
        req_next(p);

        if (p->cur.kind != TOK_EQ && p->cur.kind != TOK_NEQ) {
            if (req_is_kw(p, "exists"))
                req_next(p);
            if (!p->ctx)
                return true;
            if (is_ent) {
                bool exists = false;
                entitlement_lookup(p->ctx->entitlements_xml, p->ctx->entitlements_xml_len,
                                   key, &exists, NULL, 0);
                return exists;
            }
            if (p->ctx->info_lookup) {
                char tmp[KIDO_CS_MAX_FIELD_LEN];
                return p->ctx->info_lookup(p->ctx->info_user_ctx, key, tmp, sizeof(tmp));
            }
            return false;
        }

        bool is_eq = (p->cur.kind == TOK_EQ);
        req_next(p);

        if (p->cur.kind != TOK_STRING && p->cur.kind != TOK_IDENT) {
            p->err = KIDO_CS_ERR_REQ_SYNTAX;
            return false;
        }
        char want[KIDO_CS_MAX_FIELD_LEN];
        snprintf(want, sizeof(want), "%s", p->cur.text);
        req_next(p);

        if (!p->ctx)
            return true;

        char actual[KIDO_CS_MAX_FIELD_LEN];
        actual[0] = '\0';
        bool found = false;
        if (is_ent) {
            entitlement_lookup(p->ctx->entitlements_xml, p->ctx->entitlements_xml_len,
                               key, &found, actual, sizeof(actual));
        } else if (p->ctx->info_lookup) {
            found = p->ctx->info_lookup(p->ctx->info_user_ctx, key, actual, sizeof(actual));
        }
        if (!found)
            return false;
        bool eq = (strcmp(actual, want) == 0);
        return is_eq ? eq : !eq;
    }

    p->err = KIDO_CS_ERR_REQ_SYNTAX;
    return false;
}

static bool
parse_unary(req_parser_t *p)
{
    if (p->err != KIDO_CS_OK)
        return false;
    if (p->depth >= KIDO_CS_MAX_REQ_DEPTH) {
        p->err = KIDO_CS_ERR_REQ_SYNTAX;
        return false;
    }

    if (p->cur.kind == TOK_BANG || req_is_kw(p, "not")) {
        req_next(p);
        p->depth++;
        bool v = parse_unary(p);
        p->depth--;
        return !v;
    }

    if (p->cur.kind == TOK_LPAREN) {
        req_next(p);
        p->depth++;
        bool v = parse_or(p);
        p->depth--;
        if (p->err != KIDO_CS_OK)
            return false;
        if (p->cur.kind != TOK_RPAREN) {
            p->err = KIDO_CS_ERR_REQ_SYNTAX;
            return false;
        }
        req_next(p);
        return v;
    }

    return parse_atom(p);
}

static bool
parse_and(req_parser_t *p)
{
    bool lhs = parse_unary(p);
    while (p->err == KIDO_CS_OK && req_is_kw(p, "and")) {
        req_next(p);
        /* Always parse rhs so syntax errors in dead branches are still caught! */
        bool rhs = parse_unary(p);
        lhs = lhs && rhs;
    }
    return lhs;
}

static bool
parse_or(req_parser_t *p)
{
    bool lhs = parse_and(p);
    while (p->err == KIDO_CS_OK && req_is_kw(p, "or")) {
        req_next(p);
        bool rhs = parse_and(p);
        lhs = lhs || rhs;
    }
    return lhs;
}

static kido_cs_status_t
run_requirement(const char *req_str, const kido_cs_eval_ctx_t *ctx)
{
    if (!req_str)
        return KIDO_CS_ERR_PARAM;
    size_t len = strlen(req_str);
    if (len == 0 || len > KIDO_CS_MAX_REQ_LEN)
        return KIDO_CS_ERR_REQ_SYNTAX;

    req_parser_t parser;
    memset(&parser, 0, sizeof(parser));
    parser.src = req_str;
    parser.len = len;
    parser.ctx = ctx;
    parser.err = KIDO_CS_OK;

    req_next(&parser);
    if (parser.cur.kind == TOK_EOF || parser.cur.kind == TOK_ERROR)
        return KIDO_CS_ERR_REQ_SYNTAX;

    bool matched = parse_or(&parser);
    if (parser.err != KIDO_CS_OK)
        return parser.err;
    if (parser.cur.kind != TOK_EOF)
        return KIDO_CS_ERR_REQ_SYNTAX;

    if (!ctx)
        return KIDO_CS_OK;
    return matched ? KIDO_CS_OK : KIDO_CS_ERR_REQ_FAILED;
}

kido_cs_status_t
kido_cs_validate_requirement_syntax(const char *req_str)
{
    return run_requirement(req_str, NULL);
}

kido_cs_status_t
kido_cs_eval_requirement(const char *req_str, const kido_cs_eval_ctx_t *ctx)
{
    if (!ctx)
        return KIDO_CS_ERR_PARAM;
    return run_requirement(req_str, ctx);
}
