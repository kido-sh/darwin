/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host ASan+UBSan unit and adversarial fuzz test for KidoDarwin's clean-room
 * Mach-O CodeDirectory, CMS certificate chain, and SecRequirement engine
 * (darwin/src/Libraries/Security/compat/kido_codesign_core.c).
 */
#include <CommonCrypto/CommonDigest.h>
#include <assert.h>
#include <mach-o/loader.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define KIDO_CS_PUBLIC_API 1
#include "../../darwin/src/Libraries/Security/compat/kido_codesign_core.h"

static void
test_hash_fn(uint8_t hash_type, const uint8_t *data, size_t len, uint8_t *out)
{
    if (hash_type == KIDO_CS_HASHTYPE_SHA1) {
        CC_SHA1(data, (CC_LONG)len, out);
    } else if (hash_type == KIDO_CS_HASHTYPE_SHA256) {
        CC_SHA256(data, (CC_LONG)len, out);
    } else if (hash_type == KIDO_CS_HASHTYPE_SHA256_TRUNCATED) {
        uint8_t full[32];
        CC_SHA256(data, (CC_LONG)len, full);
        memcpy(out, full, 20);
    }
}

static void
put_be32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)(v);
}

static uint8_t *
read_whole_file(const char *path, size_t *out_len)
{
    FILE *fp = fopen(path, "rb");
    if (!fp)
        return NULL;
    if (fseek(fp, 0, SEEK_END) != 0) {
        fclose(fp);
        return NULL;
    }
    long sz = ftell(fp);
    if (sz <= 0 || fseek(fp, 0, SEEK_SET) != 0) {
        fclose(fp);
        return NULL;
    }
    uint8_t *buf = (uint8_t *)malloc((size_t)sz);
    assert(buf != NULL);
    size_t got = fread(buf, 1, (size_t)sz, fp);
    fclose(fp);
    assert(got == (size_t)sz);
    *out_len = (size_t)sz;
    return buf;
}

/* Build a minimal valid synthetic arm64 Mach-O with an embedded SuperBlob + CodeDirectory. */
static uint8_t *
build_synthetic_signed_macho(
    const char *ident,
    const char *team_id,
    uint32_t flags,
    bool tamper_code_byte,
    bool add_spoofed_alt_cd,
    size_t *out_len)
{
    const size_t code_limit = 4096; /* 1 page */
    const size_t ident_len = strlen(ident) + 1;
    const size_t team_len = (team_id && team_id[0]) ? (strlen(team_id) + 1) : 0;

    /* CodeDirectory v0x20200 (has teamOffset at +48). Header size = 52 bytes. */
    const uint32_t cd_hdr_len = 52;
    const uint32_t ident_off = cd_hdr_len;
    const uint32_t team_off = team_len ? (uint32_t)(ident_off + ident_len) : 0;
    const uint32_t hash_off = (uint32_t)(ident_off + ident_len + team_len);
    const uint32_t cd_len = hash_off + 32; /* 1 SHA-256 page hash */

    const uint32_t alt_cd_len = add_spoofed_alt_cd ? cd_len : 0;
    const uint32_t blob_count = add_spoofed_alt_cd ? 2 : 1;
    const uint32_t sb_hdr_len = 12 + blob_count * 8;
    const uint32_t sb_len = sb_hdr_len + cd_len + alt_cd_len;
    const size_t total_len = code_limit + sb_len;

    uint8_t *buf = (uint8_t *)calloc(1, total_len);
    assert(buf != NULL);

    struct mach_header_64 *mh = (struct mach_header_64 *)buf;
    mh->magic = MH_MAGIC_64;
    mh->cputype = CPU_TYPE_ARM64;
    mh->cpusubtype = CPU_SUBTYPE_ARM64_ALL;
    mh->filetype = MH_EXECUTE;
    mh->ncmds = 1;
    mh->sizeofcmds = sizeof(struct linkedit_data_command);

    struct linkedit_data_command *lc = (struct linkedit_data_command *)(buf + sizeof(*mh));
    lc->cmd = LC_CODE_SIGNATURE;
    lc->cmdsize = sizeof(*lc);
    lc->dataoff = (uint32_t)code_limit;
    lc->datasize = sb_len;

    /* Fill deterministic payload in the first page. */
    for (size_t i = sizeof(*mh) + sizeof(*lc); i < code_limit; i++) {
        buf[i] = (uint8_t)((i * 37U + 13U) & 0xffU);
    }

    uint8_t page_hash[32];
    test_hash_fn(KIDO_CS_HASHTYPE_SHA256, buf, code_limit, page_hash);

    if (tamper_code_byte) {
        buf[code_limit - 1] ^= 0x55U;
    }

    uint8_t *sb = buf + code_limit;
    put_be32(sb + 0, KIDO_CS_MAGIC_EMBEDDED_SIG);
    put_be32(sb + 4, sb_len);
    put_be32(sb + 8, blob_count);
    put_be32(sb + 12, KIDO_CS_SLOT_CODEDIRECTORY);
    put_be32(sb + 16, sb_hdr_len);
    if (add_spoofed_alt_cd) {
        put_be32(sb + 20, KIDO_CS_SLOT_ALT_CD_BASE);
        put_be32(sb + 24, sb_hdr_len + cd_len);
    }

    uint8_t *cd = sb + sb_hdr_len;
    put_be32(cd + 0, KIDO_CS_MAGIC_CODEDIRECTORY);
    put_be32(cd + 4, cd_len);
    put_be32(cd + 8, 0x20200U);
    put_be32(cd + 12, flags);
    put_be32(cd + 16, hash_off);
    put_be32(cd + 20, ident_off);
    put_be32(cd + 24, 0); /* nSpecialSlots */
    put_be32(cd + 28, 1); /* nCodeSlots */
    put_be32(cd + 32, (uint32_t)code_limit);
    cd[36] = 32; /* hashSize */
    cd[37] = KIDO_CS_HASHTYPE_SHA256;
    cd[38] = 0;  /* platform */
    cd[39] = 12; /* pageSize = 1 << 12 = 4096 */
    put_be32(cd + 40, 0);
    put_be32(cd + 44, 0);
    put_be32(cd + 48, team_off);
    memcpy(cd + ident_off, ident, ident_len);
    if (team_len) {
        memcpy(cd + team_off, team_id, team_len);
    }
    memcpy(cd + hash_off, page_hash, 32);

    if (add_spoofed_alt_cd) {
        uint8_t *alt = cd + cd_len;
        memcpy(alt, cd, cd_len);
        /* Spoof identifier in alternate CD slot (must be rejected!). */
        alt[ident_off] ^= 0x01U;
    }

    *out_len = total_len;
    return buf;
}

static void
test_synthetic_valid_and_tampered(void)
{
    size_t len = 0;
    uint8_t *buf = build_synthetic_signed_macho(
        "org.example.helper", "TEAM987654", KIDO_CS_FLAG_ADHOC, false, false, &len);

    const uint8_t *slice = NULL, *sig = NULL;
    size_t slice_len = 0, sig_len = 0;
    assert(kido_cs_find_macho_signature(buf, len, CPU_TYPE_ARM64,
                                        &slice, &slice_len, &sig, &sig_len) == KIDO_CS_OK);

    kido_cs_cd_t best, slot0;
    assert(kido_cs_parse_code_directories(sig, sig_len, test_hash_fn, &best, &slot0) == KIDO_CS_OK);
    assert(strcmp(best.identifier, "org.example.helper") == 0);
    assert(strcmp(best.team_id, "TEAM987654") == 0);
    assert(best.hash_type == KIDO_CS_HASHTYPE_SHA256);
    assert(best.cdhash_len == 32);
    assert(kido_cs_verify_code_pages(slice, slice_len, &best, test_hash_fn) == KIDO_CS_OK);

    /* Requirement checks against ad-hoc synthetic binary */
    kido_cs_eval_ctx_t ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.cd = &best;
    ctx.is_adhoc = true;

    assert(kido_cs_eval_requirement("identifier \"org.example.helper\"", &ctx) == KIDO_CS_OK);
    assert(kido_cs_eval_requirement("identifier \"org.example.wrong\"", &ctx) == KIDO_CS_ERR_REQ_FAILED);
    assert(kido_cs_eval_requirement("not identifier \"org.example.wrong\"", &ctx) == KIDO_CS_OK);
    assert(kido_cs_eval_requirement("!identifier \"org.example.helper\"", &ctx) == KIDO_CS_ERR_REQ_FAILED);
    /* Ad-hoc binary MUST fail anchor apple generic and leaf cert OU checks! */
    assert(kido_cs_eval_requirement("anchor apple generic", &ctx) == KIDO_CS_ERR_REQ_FAILED);
    assert(kido_cs_eval_requirement(
               "identifier \"org.example.helper\" and anchor apple generic", &ctx) == KIDO_CS_ERR_REQ_FAILED);
    assert(kido_cs_eval_requirement(
               "certificate leaf[subject.OU] = \"TEAM987654\"", &ctx) == KIDO_CS_ERR_REQ_FAILED);

    /* With verified Apple-anchored chain (simulated), OU match succeeds and wrong OU fails */
    kido_cs_cert_chain_t chain;
    memset(&chain, 0, sizeof(chain));
    chain.count = 2;
    chain.root_is_apple_ca = true;
    snprintf(chain.certs[0].subject_ou, sizeof(chain.certs[0].subject_ou), "TEAM987654");
    snprintf(chain.certs[0].subject_cn, sizeof(chain.certs[0].subject_cn), "Developer ID Application: Example");
    snprintf(chain.certs[0].ext_oids[0], sizeof(chain.certs[0].ext_oids[0]), "1.2.840.113635.100.6.1.13");
    chain.certs[0].ext_oid_count = 1;
    snprintf(chain.certs[1].subject_cn, sizeof(chain.certs[1].subject_cn), "Apple Root CA");
    ctx.chain = &chain;
    ctx.is_adhoc = false;
    ctx.cms_sig_valid = true;
    ctx.cert_chain_valid = true;
    ctx.root_is_trusted = true;

    const char *complex_req =
        "(identifier \"org.example.helper\" or identifier \"org.example.alt\") "
        "and anchor apple generic "
        "and certificate leaf[subject.OU] = \"TEAM987654\" "
        "and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */";
    assert(kido_cs_eval_requirement(complex_req, &ctx) == KIDO_CS_OK);

    /* Wrong team OU MUST be rejected */
    assert(kido_cs_eval_requirement(
               "identifier \"org.example.helper\" and anchor apple generic "
               "and certificate leaf[subject.OU] = \"EVILTEAM99\"",
               &ctx) == KIDO_CS_ERR_REQ_FAILED);

    /* If CMS signature was invalid, anchor apple generic MUST be rejected */
    ctx.cms_sig_valid = false;
    assert(kido_cs_eval_requirement("anchor apple generic", &ctx) == KIDO_CS_ERR_REQ_FAILED);
    assert(kido_cs_eval_requirement(
               "certificate leaf[subject.OU] = \"TEAM987654\"", &ctx) == KIDO_CS_ERR_REQ_FAILED);

    /* Unverified/untrusted root MUST fail anchor apple generic */
    ctx.cms_sig_valid = true;
    chain.root_is_apple_ca = false;
    assert(kido_cs_eval_requirement("anchor apple generic", &ctx) == KIDO_CS_ERR_REQ_FAILED);
    assert(kido_cs_eval_requirement("anchor trusted", &ctx) == KIDO_CS_OK);
    ctx.root_is_trusted = false;
    assert(kido_cs_eval_requirement("anchor trusted", &ctx) == KIDO_CS_ERR_REQ_FAILED);

    free(buf);

    /* Tampered code page MUST fail hash verification */
    uint8_t *tampered = build_synthetic_signed_macho(
        "org.example.helper", "TEAM987654", KIDO_CS_FLAG_ADHOC, true, false, &len);
    assert(kido_cs_find_macho_signature(tampered, len, CPU_TYPE_ARM64,
                                        &slice, &slice_len, &sig, &sig_len) == KIDO_CS_OK);
    assert(kido_cs_parse_code_directories(sig, sig_len, test_hash_fn, &best, &slot0) == KIDO_CS_OK);
    assert(kido_cs_verify_code_pages(slice, slice_len, &best, test_hash_fn) == KIDO_CS_ERR_HASH_MISMATCH);
    free(tampered);

    /* Spoofed alternate CodeDirectory with mismatched identifier MUST be rejected */
    uint8_t *spoofed = build_synthetic_signed_macho(
        "org.example.helper", "TEAM987654", KIDO_CS_FLAG_ADHOC, false, true, &len);
    assert(kido_cs_find_macho_signature(spoofed, len, CPU_TYPE_ARM64,
                                        &slice, &slice_len, &sig, &sig_len) == KIDO_CS_OK);
    assert(kido_cs_parse_code_directories(sig, sig_len, test_hash_fn, &best, &slot0) == KIDO_CS_ERR_FORMAT);
    free(spoofed);
}

static void
test_real_apple_system_binary(void)
{
    size_t len = 0;
    uint8_t *buf = read_whole_file("/usr/bin/true", &len);
    if (!buf)
        return;

    const uint8_t *slice = NULL, *sig = NULL;
    size_t slice_len = 0, sig_len = 0;
    assert(kido_cs_find_macho_signature(buf, len, CPU_TYPE_ARM64,
                                        &slice, &slice_len, &sig, &sig_len) == KIDO_CS_OK);

    kido_cs_cd_t best, slot0;
    assert(kido_cs_parse_code_directories(sig, sig_len, test_hash_fn, &best, &slot0) == KIDO_CS_OK);
    assert(strcmp(best.identifier, "com.apple.true") == 0);
    assert(kido_cs_verify_code_pages(slice, slice_len, &best, test_hash_fn) == KIDO_CS_OK);

    size_t cms_len = 0;
    const uint8_t *cms = kido_cs_find_blob(sig, sig_len, KIDO_CS_SLOT_SIGNATURE, &cms_len);
    if (cms && cms_len > 8) {
        kido_cs_cert_chain_t chain;
        assert(kido_cs_parse_cms_certs(cms + 8, cms_len - 8, test_hash_fn, &chain));
        assert(chain.count >= 2);
        assert(chain.root_is_apple_ca);
    }

    free(buf);
}

static void
test_requirement_syntax_and_depth(void)
{
    assert(kido_cs_validate_requirement_syntax("identifier \"com.example.foo\"") == KIDO_CS_OK);
    assert(kido_cs_validate_requirement_syntax("") == KIDO_CS_ERR_REQ_SYNTAX);
    assert(kido_cs_validate_requirement_syntax("identifier \"unterminated") == KIDO_CS_ERR_REQ_SYNTAX);
    assert(kido_cs_validate_requirement_syntax("identifier \"a\" and") == KIDO_CS_ERR_REQ_SYNTAX);
    assert(kido_cs_validate_requirement_syntax("unknown_keyword") == KIDO_CS_ERR_REQ_SYNTAX);

    /* Deeply nested parentheses (> KIDO_CS_MAX_REQ_DEPTH) must fail cleanly without stack overflow */
    char deep[512];
    size_t pos = 0;
    for (int i = 0; i < 80; i++) deep[pos++] = '(';
    const char *inner = "identifier \"a\"";
    memcpy(deep + pos, inner, strlen(inner));
    pos += strlen(inner);
    for (int i = 0; i < 80; i++) deep[pos++] = ')';
    deep[pos] = '\0';
    assert(kido_cs_validate_requirement_syntax(deep) == KIDO_CS_ERR_REQ_SYNTAX);
}

static void
test_adversarial_truncated_and_corrupted_blobs(void)
{
    size_t valid_len = 0;
    uint8_t *valid = build_synthetic_signed_macho(
        "org.example.fuzz", "TEAM111111", KIDO_CS_FLAG_ADHOC, false, false, &valid_len);

    /* 1. Every prefix truncation of the entire Mach-O must never read OOB. */
    for (size_t cut = 0; cut < valid_len; cut += (cut < 128 ? 1 : 17)) {
        uint8_t *trunc = (uint8_t *)malloc(cut ? cut : 1);
        assert(trunc != NULL);
        if (cut > 0)
            memcpy(trunc, valid, cut);
        const uint8_t *sl = NULL, *sg = NULL;
        size_t sl_len = 0, sg_len = 0;
        if (kido_cs_find_macho_signature(trunc, cut, CPU_TYPE_ARM64,
                                         &sl, &sl_len, &sg, &sg_len) == KIDO_CS_OK) {
            kido_cs_cd_t b, s0;
            if (kido_cs_parse_code_directories(sg, sg_len, test_hash_fn, &b, &s0) == KIDO_CS_OK) {
                (void)kido_cs_verify_code_pages(sl, sl_len, &b, test_hash_fn);
            }
        }
        free(trunc);
    }

    /* 2. Deterministic mutation fuzzing of SuperBlob, CodeDirectory, and CMS DER parser. */
    uint32_t rng = 0x12345678U;
    uint8_t mut[256];
    for (int iter = 0; iter < 1500; iter++) {
        size_t n = (size_t)(rng % sizeof(mut));
        for (size_t j = 0; j < n; j++) {
            rng = rng * 1664525U + 1013904223U;
            mut[j] = (uint8_t)(rng >> 24);
        }
        /* Occasionally stamp valid magics to penetrate deeper into parsers. */
        if (n >= 16 && (iter % 3) == 0) {
            put_be32(mut, KIDO_CS_MAGIC_EMBEDDED_SIG);
            put_be32(mut + 4, (uint32_t)n);
        } else if (n >= 44 && (iter % 3) == 1) {
            put_be32(mut, KIDO_CS_MAGIC_CODEDIRECTORY);
            put_be32(mut + 4, (uint32_t)n);
        }
        kido_cs_cd_t b, s0;
        (void)kido_cs_parse_code_directories(mut, n, test_hash_fn, &b, &s0);
        (void)kido_cs_parse_single_cd(mut, n, test_hash_fn, &b);
        kido_cs_cert_chain_t chain;
        (void)kido_cs_parse_cms_certs(mut, n, test_hash_fn, &chain);
    }

    /* 3. Explicit integer overflow / huge ncmds / cmdsize == 0 attacks */
    uint8_t evil[128];
    memset(evil, 0, sizeof(evil));
    struct mach_header_64 *mh = (struct mach_header_64 *)evil;
    mh->magic = MH_MAGIC_64;
    mh->cputype = CPU_TYPE_ARM64;
    mh->ncmds = 0xffffffffU;
    mh->sizeofcmds = 0xffffffffU;
    const uint8_t *sl = NULL, *sg = NULL;
    size_t sl_len = 0, sg_len = 0;
    assert(kido_cs_find_macho_signature(evil, sizeof(evil), CPU_TYPE_ARM64,
                                        &sl, &sl_len, &sg, &sg_len) == KIDO_CS_ERR_FORMAT);

    /* cmdsize == 0 must not loop infinitely */
    mh->ncmds = 1;
    mh->sizeofcmds = 16;
    assert(kido_cs_find_macho_signature(evil, sizeof(evil), CPU_TYPE_ARM64,
                                        &sl, &sl_len, &sg, &sg_len) == KIDO_CS_ERR_FORMAT);

    /* pageShift >= 32 must not shift UB */
    uint8_t bad_cd[64];
    memset(bad_cd, 0, sizeof(bad_cd));
    put_be32(bad_cd + 0, KIDO_CS_MAGIC_CODEDIRECTORY);
    put_be32(bad_cd + 4, sizeof(bad_cd));
    put_be32(bad_cd + 8, 0x20200U);
    put_be32(bad_cd + 16, 48);
    put_be32(bad_cd + 20, 44);
    bad_cd[36] = 32;
    bad_cd[37] = KIDO_CS_HASHTYPE_SHA256;
    bad_cd[39] = 63; /* illegal huge page shift */
    kido_cs_cd_t parsed;
    assert(kido_cs_parse_single_cd(bad_cd, sizeof(bad_cd), test_hash_fn, &parsed) == KIDO_CS_ERR_FORMAT);

    free(valid);
}

int
main(void)
{
    test_synthetic_valid_and_tampered();
    test_real_apple_system_binary();
    test_requirement_syntax_and_depth();
    test_adversarial_truncated_and_corrupted_blobs();
    printf("t_seccode: PASS\n");
    return 0;
}
