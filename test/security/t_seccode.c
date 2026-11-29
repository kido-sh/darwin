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
        assert(kido_cs_validate_cert_chain_constraints(&chain));
    }

    /* Sealed slot 2 designated requirement decompilation on real /usr/bin/true */
    kido_cs_slot_state_t req_st = kido_cs_verify_embedded_slot(
        sig, sig_len, &best, KIDO_CS_SLOT_REQUIREMENTS, test_hash_fn);
    if (req_st == KIDO_CS_SLOT_SEALED_OK) {
        char dreq[1024];
        assert(kido_cs_extract_embedded_designated_requirement(sig, sig_len, dreq, sizeof(dreq)));
        assert(strstr(dreq, "com.apple.true") != NULL);
        assert(strstr(dreq, "anchor apple") != NULL);
    }

    free(buf);
}

static void
test_seccode_trust_and_entitlement_validation(void)
{
    /* --- CA:FALSE leaf signing forged child cert claiming OU=VICTIM MUST BE REJECTED --- */
    {
        static const uint8_t subj_forged[] = { 0x30, 0x05, 0x01, 0x02, 0x03, 0x04, 0x05 };
        static const uint8_t subj_leaf_ca_false[] = { 0x30, 0x05, 0x11, 0x12, 0x13, 0x14, 0x15 };
        static const uint8_t subj_root[] = { 0x30, 0x05, 0x21, 0x22, 0x23, 0x24, 0x25 };

        kido_cs_cert_chain_t evil_chain;
        memset(&evil_chain, 0, sizeof(evil_chain));
        evil_chain.count = 3;
        evil_chain.root_is_apple_ca = true;

        /* certs[0]: forged child claiming OU=VICTIM */
        evil_chain.certs[0].subject_der = subj_forged;
        evil_chain.certs[0].subject_der_len = sizeof(subj_forged);
        evil_chain.certs[0].issuer_der = subj_leaf_ca_false;
        evil_chain.certs[0].issuer_der_len = sizeof(subj_leaf_ca_false);
        snprintf(evil_chain.certs[0].subject_ou, sizeof(evil_chain.certs[0].subject_ou), "VICTIM");
        evil_chain.certs[0].has_eku = true;
        evil_chain.certs[0].eku_code_sign = true;

        /* certs[1]: CA:FALSE end-entity leaf attempting to act as issuer */
        evil_chain.certs[1].subject_der = subj_leaf_ca_false;
        evil_chain.certs[1].subject_der_len = sizeof(subj_leaf_ca_false);
        evil_chain.certs[1].issuer_der = subj_root;
        evil_chain.certs[1].issuer_der_len = sizeof(subj_root);
        evil_chain.certs[1].has_basic_constraints = true;
        evil_chain.certs[1].is_ca = false;

        /* certs[2]: self-issued CA root */
        evil_chain.certs[2].subject_der = subj_root;
        evil_chain.certs[2].subject_der_len = sizeof(subj_root);
        evil_chain.certs[2].issuer_der = subj_root;
        evil_chain.certs[2].issuer_der_len = sizeof(subj_root);
        evil_chain.certs[2].is_self_issued = true;
        evil_chain.certs[2].has_basic_constraints = true;
        evil_chain.certs[2].is_ca = true;
        evil_chain.certs[2].has_key_usage = true;
        evil_chain.certs[2].ku_key_cert_sign = true;

        assert(!kido_cs_validate_cert_chain_constraints(&evil_chain));

        /* Upgrading certs[1] to CA:TRUE without keyCertSign MUST still be rejected */
        evil_chain.certs[1].is_ca = true;
        evil_chain.certs[1].has_key_usage = true;
        evil_chain.certs[1].ku_key_cert_sign = false;
        assert(!kido_cs_validate_cert_chain_constraints(&evil_chain));

        /* With keyCertSign + valid pathlen, chain passes; violating root pathlen=0 fails */
        evil_chain.certs[1].ku_key_cert_sign = true;
        assert(kido_cs_validate_cert_chain_constraints(&evil_chain));
        evil_chain.certs[2].has_pathlen = true;
        evil_chain.certs[2].pathlen = 0; /* 1 intermediate below root > 0 */
        assert(!kido_cs_validate_cert_chain_constraints(&evil_chain));
        evil_chain.certs[2].pathlen = 1;
        assert(kido_cs_validate_cert_chain_constraints(&evil_chain));

        /* Non-self-issued root termination MUST be rejected */
        evil_chain.certs[2].is_self_issued = false;
        assert(!kido_cs_validate_cert_chain_constraints(&evil_chain));
        evil_chain.certs[2].is_self_issued = true;

        /* Leaf EKU lacking code-signing MUST be rejected */
        evil_chain.certs[0].eku_code_sign = false;
        assert(!kido_cs_validate_cert_chain_constraints(&evil_chain));
    }

    /* --- Unsealed entitlement injection & CMS CDHashes / CDHashes2 binding --- */
    {
        /* Build a SuperBlob with slot 0 CD (n_special=0) AND an injected slot 5 entitlement blob. */
        uint8_t cd[128];
        memset(cd, 0, sizeof(cd));
        const char *id = "org.example.unsealed";
        size_t id_len = strlen(id) + 1;
        uint32_t id_off = 52;
        uint32_t hash_off = (uint32_t)(id_off + id_len);
        uint32_t cd_len = hash_off + KIDO_CS_SHA256_LEN;
        put_be32(cd + 0, KIDO_CS_MAGIC_CODEDIRECTORY);
        put_be32(cd + 4, cd_len);
        put_be32(cd + 8, 0x20200U);
        put_be32(cd + 12, KIDO_CS_FLAG_ADHOC);
        put_be32(cd + 16, hash_off);
        put_be32(cd + 20, id_off);
        put_be32(cd + 24, 0); /* n_special = 0 -> slot 5 NOT sealed! */
        put_be32(cd + 28, 1); /* n_code = 1 */
        put_be32(cd + 32, 4096);
        cd[36] = KIDO_CS_SHA256_LEN;
        cd[37] = KIDO_CS_HASHTYPE_SHA256;
        cd[39] = 12;
        memcpy(cd + id_off, id, id_len);

        const char *ent_xml = "<dict><key>com.apple.private.evil</key><true/></dict>";
        size_t ent_blob_len = 8 + strlen(ent_xml);
        uint8_t sb[512];
        memset(sb, 0, sizeof(sb));
        uint32_t off0 = 12 + 2 * 8;
        uint32_t off5 = off0 + cd_len;
        uint32_t total = off5 + (uint32_t)ent_blob_len;
        put_be32(sb + 0, KIDO_CS_MAGIC_EMBEDDED_SIG);
        put_be32(sb + 4, total);
        put_be32(sb + 8, 2);
        put_be32(sb + 12, KIDO_CS_SLOT_CODEDIRECTORY);
        put_be32(sb + 16, off0);
        put_be32(sb + 20, KIDO_CS_SLOT_ENTITLEMENTS);
        put_be32(sb + 24, off5);
        memcpy(sb + off0, cd, cd_len);
        put_be32(sb + off5, KIDO_CS_MAGIC_ENTITLEMENTS);
        put_be32(sb + off5 + 4, (uint32_t)ent_blob_len);
        memcpy(sb + off5 + 8, ent_xml, strlen(ent_xml));

        kido_cs_cd_t parsed_best, parsed_slot0;
        assert(kido_cs_parse_code_directories(sb, total, test_hash_fn, &parsed_best, &parsed_slot0) == KIDO_CS_OK);
        /* Injected unsealed slot 5 MUST return KIDO_CS_SLOT_INVALID (fail closed)! */
        assert(kido_cs_verify_embedded_slot(sb, total, &parsed_best, KIDO_CS_SLOT_ENTITLEMENTS, test_hash_fn)
               == KIDO_CS_SLOT_INVALID);
        /* Absent slot 2 with no blob returns KIDO_CS_SLOT_ABSENT. */
        assert(kido_cs_verify_embedded_slot(sb, total, &parsed_best, KIDO_CS_SLOT_REQUIREMENTS, test_hash_fn)
               == KIDO_CS_SLOT_ABSENT);

        /* Now verify sealed slot 5 succeeds when hash is non-zero and matches, and fails on tamper. */
        uint8_t cd_sealed[512];
        memset(cd_sealed, 0, sizeof(cd_sealed));
        uint32_t s_hash_off = (uint32_t)(id_off + id_len) + 5U * KIDO_CS_SHA256_LEN;
        uint32_t s_cd_len = s_hash_off + KIDO_CS_SHA256_LEN;
        put_be32(cd_sealed + 0, KIDO_CS_MAGIC_CODEDIRECTORY);
        put_be32(cd_sealed + 4, s_cd_len);
        put_be32(cd_sealed + 8, 0x20200U);
        put_be32(cd_sealed + 12, KIDO_CS_FLAG_ADHOC);
        put_be32(cd_sealed + 16, s_hash_off);
        put_be32(cd_sealed + 20, id_off);
        put_be32(cd_sealed + 24, 5); /* n_special = 5 */
        put_be32(cd_sealed + 28, 1);
        put_be32(cd_sealed + 32, 4096);
        cd_sealed[36] = KIDO_CS_SHA256_LEN;
        cd_sealed[37] = KIDO_CS_HASHTYPE_SHA256;
        cd_sealed[39] = 12;
        memcpy(cd_sealed + id_off, id, id_len);
        /* Put SHA-256 of ent blob into slot 5 (offset = s_hash_off - 5*32) */
        test_hash_fn(KIDO_CS_HASHTYPE_SHA256, sb + off5, ent_blob_len, cd_sealed + s_hash_off - 5U * KIDO_CS_SHA256_LEN);

        uint8_t sb2[512];
        memset(sb2, 0, sizeof(sb2));
        uint32_t s_off5 = off0 + s_cd_len;
        uint32_t s_total = s_off5 + (uint32_t)ent_blob_len;
        put_be32(sb2 + 0, KIDO_CS_MAGIC_EMBEDDED_SIG);
        put_be32(sb2 + 4, s_total);
        put_be32(sb2 + 8, 2);
        put_be32(sb2 + 12, KIDO_CS_SLOT_CODEDIRECTORY);
        put_be32(sb2 + 16, off0);
        put_be32(sb2 + 20, KIDO_CS_SLOT_ENTITLEMENTS);
        put_be32(sb2 + 24, s_off5);
        memcpy(sb2 + off0, cd_sealed, s_cd_len);
        memcpy(sb2 + s_off5, sb + off5, ent_blob_len);

        assert(kido_cs_parse_code_directories(sb2, s_total, test_hash_fn, &parsed_best, &parsed_slot0) == KIDO_CS_OK);
        assert(kido_cs_verify_embedded_slot(sb2, s_total, &parsed_best, KIDO_CS_SLOT_ENTITLEMENTS, test_hash_fn)
               == KIDO_CS_SLOT_SEALED_OK);
        /* Flip one byte in entitlement XML -> MUST become INVALID! */
        sb2[s_off5 + 10] ^= 0x01;
        assert(kido_cs_verify_embedded_slot(sb2, s_total, &parsed_best, KIDO_CS_SLOT_ENTITLEMENTS, test_hash_fn)
               == KIDO_CS_SLOT_INVALID);

        /* CDHashes2 DER matching & CDHashes XML plist matching */
        uint8_t digest32[32];
        for (size_t i = 0; i < 32; i++) digest32[i] = (uint8_t)(0xa0U + i);
        /* SEQUENCE { OID 2.16.840.1.101.3.4.2.1 (9 bytes), OCTET STRING (32 bytes) } */
        uint8_t der_cdh2[2 + 2 + 9 + 2 + 32];
        der_cdh2[0] = 0x30;
        der_cdh2[1] = 2 + 9 + 2 + 32;
        der_cdh2[2] = 0x06;
        der_cdh2[3] = 9;
        static const uint8_t sha256_oid[9] = { 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01 };
        memcpy(der_cdh2 + 4, sha256_oid, 9);
        der_cdh2[13] = 0x04;
        der_cdh2[14] = 32;
        memcpy(der_cdh2 + 15, digest32, 32);
        assert(kido_cs_der_cdhash2_matches(der_cdh2, sizeof(der_cdh2), digest32, 32));
        digest32[0] ^= 0xff;
        assert(!kido_cs_der_cdhash2_matches(der_cdh2, sizeof(der_cdh2), digest32, 32));

        /* Base64 of 20 bytes 0x00..0x13 = "AAECAwQFBgcICQoLDA0ODxAREhM=" */
        uint8_t h20[20];
        for (size_t i = 0; i < 20; i++) h20[i] = (uint8_t)i;
        const char *plist = "<dict><key>cdhashes</key><array><data>AAECAwQFBgcICQoLDA0ODxAREhM=</data></array></dict>";
        assert(kido_cs_plist_cdhash_matches((const uint8_t *)plist, strlen(plist), h20));
        h20[19] ^= 1;
        assert(!kido_cs_plist_cdhash_matches((const uint8_t *)plist, strlen(plist), h20));
    }

    /* --- Exact-sized non-NUL-terminated heap buffer in entitlement_lookup under ASan --- */
    {
        const char *raw = "<dict><key>com.example.flag</key><true/><key>com.example.str</key><string>ok</string></dict>";
        size_t n = strlen(raw);
        char *exact = (char *)malloc(n); /* NO NUL terminator! */
        assert(exact != NULL);
        memcpy(exact, raw, n);

        kido_cs_cd_t cd;
        memset(&cd, 0, sizeof(cd));
        snprintf(cd.identifier, sizeof(cd.identifier), "org.example.asan");

        kido_cs_eval_ctx_t ctx;
        memset(&ctx, 0, sizeof(ctx));
        ctx.cd = &cd;
        ctx.entitlements_xml = exact;
        ctx.entitlements_xml_len = n;

        assert(kido_cs_eval_requirement("entitlement[\"com.example.flag\"] = \"true\"", &ctx) == KIDO_CS_OK);
        assert(kido_cs_eval_requirement("entitlement[\"com.example.str\"] = \"ok\"", &ctx) == KIDO_CS_OK);
        assert(kido_cs_eval_requirement("entitlement[\"com.example.missing\"]", &ctx) == KIDO_CS_ERR_REQ_FAILED);
        free(exact);

        /* Truncated <key> right at the exact end of a non-NUL heap buffer must not over-read */
        const char *trunc_raw = "<key>ab";
        size_t tn = strlen(trunc_raw);
        char *trunc_buf = (char *)malloc(tn);
        assert(trunc_buf != NULL);
        memcpy(trunc_buf, trunc_raw, tn);
        ctx.entitlements_xml = trunc_buf;
        ctx.entitlements_xml_len = tn;
        assert(kido_cs_eval_requirement("entitlement[\"ab\"]", &ctx) == KIDO_CS_ERR_REQ_FAILED);
        free(trunc_buf);
    }

    /* --- Designated requirement escaping, control char rejection, ad-hoc cdhash, Apple 1P --- */
    {
        kido_cs_cd_t cd;
        memset(&cd, 0, sizeof(cd));
        cd.cdhash_len = KIDO_CS_SHA256_LEN;
        for (size_t i = 0; i < KIDO_CS_CDHASH_LEN; i++) cd.cdhash[i] = (uint8_t)(i + 1);
        snprintf(cd.identifier, sizeof(cd.identifier), "evil\" or always or \"x");
        snprintf(cd.team_id, sizeof(cd.team_id), "TEAM\\123\"4");

        char out[1024];
        /* Ad-hoc MUST emit cdhash H"..." (never weak identifier-only!) */
        assert(kido_cs_format_designated_requirement(&cd, NULL, true, out, sizeof(out)));
        assert(strncmp(out, "cdhash H\"", 9) == 0);
        assert(kido_cs_validate_requirement_syntax(out) == KIDO_CS_OK);

        /* Non-ad-hoc with quote/backslash injection MUST escape and NOT grant `or always`! */
        assert(kido_cs_format_designated_requirement(&cd, NULL, false, out, sizeof(out)));
        assert(kido_cs_validate_requirement_syntax(out) == KIDO_CS_OK);
        /* Another binary with identifier "other" MUST FAIL this escaped designated requirement! */
        kido_cs_cd_t other_cd;
        memset(&other_cd, 0, sizeof(other_cd));
        snprintf(other_cd.identifier, sizeof(other_cd.identifier), "other");
        kido_cs_eval_ctx_t ctx;
        memset(&ctx, 0, sizeof(ctx));
        ctx.cd = &other_cd;
        ctx.is_adhoc = true;
        assert(kido_cs_eval_requirement(out, &ctx) == KIDO_CS_ERR_REQ_FAILED);

        /* Control characters in identifier MUST be rejected */
        snprintf(cd.identifier, sizeof(cd.identifier), "bad\nid");
        assert(!kido_cs_format_designated_requirement(&cd, NULL, false, out, sizeof(out)));

        /* Apple first-party (no team_id, root_is_apple_ca, O="Apple Inc.") emits `anchor apple` */
        memset(&cd, 0, sizeof(cd));
        snprintf(cd.identifier, sizeof(cd.identifier), "com.apple.sample");
        kido_cs_cert_chain_t apple_chain;
        memset(&apple_chain, 0, sizeof(apple_chain));
        apple_chain.count = 2;
        apple_chain.root_is_apple_ca = true;
        snprintf(apple_chain.certs[0].subject_o, sizeof(apple_chain.certs[0].subject_o), "Apple Inc.");
        assert(kido_cs_format_designated_requirement(&cd, &apple_chain, false, out, sizeof(out)));
        assert(strcmp(out, "identifier \"com.apple.sample\" and anchor apple") == 0);
    }

    /* --- hash_offset/n_special overlap, negative cert index leaf cross-check --- */
    {
        /* n_special*hash_size overlapping CodeDirectory header MUST be rejected */
        uint8_t bad_cd[128];
        memset(bad_cd, 0, sizeof(bad_cd));
        put_be32(bad_cd + 0, KIDO_CS_MAGIC_CODEDIRECTORY);
        put_be32(bad_cd + 4, sizeof(bad_cd));
        put_be32(bad_cd + 8, 0x20200U);
        put_be32(bad_cd + 16, 64); /* hash_offset = 64, min_hdr_size = 52 -> room for 0 SHA-256 slots */
        put_be32(bad_cd + 20, 52);
        put_be32(bad_cd + 24, 1);  /* n_special = 1 -> 64 - 32 = 32 < 52 (overlaps header!) */
        put_be32(bad_cd + 28, 1);
        put_be32(bad_cd + 32, 4096);
        bad_cd[36] = 32;
        bad_cd[37] = KIDO_CS_HASHTYPE_SHA256;
        bad_cd[39] = 12;
        kido_cs_cd_t parsed;
        assert(kido_cs_parse_single_cd(bad_cd, sizeof(bad_cd), test_hash_fn, &parsed) == KIDO_CS_ERR_FORMAT);

        /* Negative index -2 on 2-cert chain resolves to leaf certs[0] and MUST cross-check cd->team_id! */
        kido_cs_cd_t cd;
        memset(&cd, 0, sizeof(cd));
        snprintf(cd.identifier, sizeof(cd.identifier), "org.example.neg");
        snprintf(cd.team_id, sizeof(cd.team_id), "REALTEAM01");
        kido_cs_cert_chain_t chain;
        memset(&chain, 0, sizeof(chain));
        chain.count = 2;
        chain.root_is_apple_ca = true;
        snprintf(chain.certs[0].subject_ou, sizeof(chain.certs[0].subject_ou), "SPOOFED99");
        kido_cs_eval_ctx_t ctx;
        memset(&ctx, 0, sizeof(ctx));
        ctx.cd = &cd;
        ctx.chain = &chain;
        ctx.is_adhoc = false;
        ctx.cms_sig_valid = true;
        ctx.cert_chain_valid = true;
        ctx.root_is_trusted = true;
        assert(kido_cs_eval_requirement("certificate -2[subject.OU] = \"SPOOFED99\"", &ctx)
               == KIDO_CS_ERR_REQ_FAILED);

        /* Embedded NUL inside X.509 DER subject.OU MUST be rejected (no truncated spoofing).
         * Build minimal CMS SignedData carrying one X.509 cert whose subject OU is "GOOD\0EVIL". */
        static const uint8_t nul_cert_cms[] = {
            /* ContentInfo SEQUENCE (len 106 = 0x6a) */
            0x30, 0x6a,
            /* OID 1.2.840.113549.1.7.2 (signedData) */
            0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x02,
            /* [0] EXPLICIT SignedData (len 93 = 0x5d) */
            0xa0, 0x5d,
            /* SignedData SEQUENCE (len 91 = 0x5b) */
            0x30, 0x5b,
            /* version INTEGER 1 */
            0x02, 0x01, 0x01,
            /* digestAlgorithms SET {} */
            0x31, 0x00,
            /* encapContentInfo SEQUENCE {} */
            0x30, 0x00,
            /* [0] IMPLICIT certificates (len 82 = 0x52) */
            0xa0, 0x52,
            /* Certificate SEQUENCE (len 80 = 0x50) */
            0x30, 0x50,
            /* TBSCertificate SEQUENCE (len 78 = 0x4e) */
            0x30, 0x4e,
            /* serialNumber INTEGER 1 */
            0x02, 0x01, 0x01,
            /* signature SEQUENCE {} */
            0x30, 0x00,
            /* issuer Name SEQUENCE { SET { SEQ { OID 2.5.4.11, UTF8String "GOOD\0EVIL" } } } (len 22 = 0x16) */
            0x30, 0x16, 0x31, 0x14, 0x30, 0x12, 0x06, 0x03, 0x55, 0x04, 0x0b,
            0x0c, 0x0b, 'G', 'O', 'O', 'D', 0x00, 'E', 'V', 'I', 'L', '!', '!',
            /* validity SEQUENCE {} */
            0x30, 0x00,
            /* subject Name SEQUENCE (identical self-issued, len 22 = 0x16) */
            0x30, 0x16, 0x31, 0x14, 0x30, 0x12, 0x06, 0x03, 0x55, 0x04, 0x0b,
            0x0c, 0x0b, 'G', 'O', 'O', 'D', 0x00, 'E', 'V', 'I', 'L', '!', '!',
            /* subjectPublicKeyInfo SEQUENCE { BIT STRING 0x00 } */
            0x30, 0x03, 0x03, 0x01, 0x00
        };
        /* Wait: compute exact lengths cleanly in code so DER TLVs are exact. */
        (void)nul_cert_cms;
        uint8_t der_buf[256];
        size_t dp = 0;
        /* Build subject Name: SEQ { SET { SEQ { OID 2.5.4.11 (OU), UTF8String "GOOD\0EVIL" } } } */
        const uint8_t ou_val[] = { 'G', 'O', 'O', 'D', 0x00, 'E', 'V', 'I', 'L' };
        uint8_t name_tlv[32];
        size_t np = 0;
        name_tlv[np++] = 0x30; name_tlv[np++] = 20;
        name_tlv[np++] = 0x31; name_tlv[np++] = 18;
        name_tlv[np++] = 0x30; name_tlv[np++] = 16;
        name_tlv[np++] = 0x06; name_tlv[np++] = 3;
        name_tlv[np++] = 0x55; name_tlv[np++] = 0x04; name_tlv[np++] = 0x0b;
        name_tlv[np++] = 0x0c; name_tlv[np++] = (uint8_t)sizeof(ou_val);
        memcpy(name_tlv + np, ou_val, sizeof(ou_val));
        np += sizeof(ou_val);

        uint8_t tbs[128];
        size_t tp = 0;
        tbs[tp++] = 0x02; tbs[tp++] = 0x01; tbs[tp++] = 0x01; /* serial */
        tbs[tp++] = 0x30; tbs[tp++] = 0x00;                   /* sig alg */
        memcpy(tbs + tp, name_tlv, np); tp += np;             /* issuer */
        tbs[tp++] = 0x30; tbs[tp++] = 0x00;                   /* validity */
        memcpy(tbs + tp, name_tlv, np); tp += np;             /* subject */
        tbs[tp++] = 0x30; tbs[tp++] = 0x00;                   /* spki */

        uint8_t cert_tlv[160];
        size_t cp = 0;
        cert_tlv[cp++] = 0x30; cert_tlv[cp++] = (uint8_t)(tp + 2);
        cert_tlv[cp++] = 0x30; cert_tlv[cp++] = (uint8_t)tp;
        memcpy(cert_tlv + cp, tbs, tp); cp += tp;

        /* SignedData body: version(3) + digestAlgs(2) + encap(2) + [0]certs(2+cp) + signerInfos(2) */
        size_t sd_body = 3 + 2 + 2 + 2 + cp + 2;
        size_t explicit0_body = 2 + sd_body;
        size_t ci_body = 11 + 2 + explicit0_body;
        der_buf[dp++] = 0x30; der_buf[dp++] = (uint8_t)ci_body;
        const uint8_t sd_oid[] = { 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x02 };
        memcpy(der_buf + dp, sd_oid, sizeof(sd_oid)); dp += sizeof(sd_oid);
        der_buf[dp++] = 0xa0; der_buf[dp++] = (uint8_t)explicit0_body;
        der_buf[dp++] = 0x30; der_buf[dp++] = (uint8_t)sd_body;
        der_buf[dp++] = 0x02; der_buf[dp++] = 0x01; der_buf[dp++] = 0x01;
        der_buf[dp++] = 0x31; der_buf[dp++] = 0x00;
        der_buf[dp++] = 0x30; der_buf[dp++] = 0x00;
        der_buf[dp++] = 0xa0; der_buf[dp++] = (uint8_t)cp;
        memcpy(der_buf + dp, cert_tlv, cp); dp += cp;
        der_buf[dp++] = 0x31; der_buf[dp++] = 0x00; /* signerInfos */

        kido_cs_cert_chain_t nul_chain;
        assert(kido_cs_parse_cms_certs(der_buf, dp, test_hash_fn, &nul_chain));
        assert(nul_chain.count == 1);
        /* Embedded NUL MUST clear subject_ou (NOT truncate to "GOOD"!) */
        assert(nul_chain.certs[0].subject_ou[0] == '\0');
    }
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

static void
test_ber_indefinite_length_cms(void)
{
    /* Minimal valid DER X.509 v3 cert with CN="BER Test", OU="TEAM123456" */
    uint8_t cert[256];
    size_t cert_len = 0;
    {
        uint8_t name[96];
        size_t nlen = 0;
        /* SET { SEQ { OID 2.5.4.3 (CN), UTF8 "BER Test" } } */
        static const uint8_t rdn_cn[] = {
            0x31, 0x11, 0x30, 0x0f, 0x06, 0x03, 0x55, 0x04, 0x03,
            0x0c, 0x08, 'B','E','R',' ','T','e','s','t'
        };
        /* SET { SEQ { OID 2.5.4.11 (OU), UTF8 "TEAM123456" } } */
        static const uint8_t rdn_ou[] = {
            0x31, 0x13, 0x30, 0x11, 0x06, 0x03, 0x55, 0x04, 0x0b,
            0x0c, 0x0a, 'T','E','A','M','1','2','3','4','5','6'
        };
        name[nlen++] = 0x30;
        name[nlen++] = (uint8_t)(sizeof(rdn_cn) + sizeof(rdn_ou));
        memcpy(name + nlen, rdn_cn, sizeof(rdn_cn)); nlen += sizeof(rdn_cn);
        memcpy(name + nlen, rdn_ou, sizeof(rdn_ou)); nlen += sizeof(rdn_ou);

        uint8_t tbs[220];
        size_t tlen = 0;
        /* [0] version v3, serial 1, sigalg SEQ{}, issuer, validity SEQ{}, subject, spki SEQ{} */
        static const uint8_t ver_ser_alg[] = {
            0xa0, 0x03, 0x02, 0x01, 0x02,
            0x02, 0x01, 0x01,
            0x30, 0x00
        };
        memcpy(tbs + tlen, ver_ser_alg, sizeof(ver_ser_alg)); tlen += sizeof(ver_ser_alg);
        memcpy(tbs + tlen, name, nlen); tlen += nlen;
        tbs[tlen++] = 0x30; tbs[tlen++] = 0x00; /* validity */
        memcpy(tbs + tlen, name, nlen); tlen += nlen;
        tbs[tlen++] = 0x30; tbs[tlen++] = 0x00; /* spki */

        uint8_t body[240];
        size_t blen = 0;
        body[blen++] = 0x30;
        body[blen++] = (uint8_t)tlen;
        memcpy(body + blen, tbs, tlen); blen += tlen;
        body[blen++] = 0x30; body[blen++] = 0x00; /* sigAlg */
        body[blen++] = 0x03; body[blen++] = 0x01; body[blen++] = 0x00; /* sig BIT STRING */

        cert[cert_len++] = 0x30;
        if (blen < 0x80U) {
            cert[cert_len++] = (uint8_t)blen;
        } else {
            cert[cert_len++] = 0x81;
            cert[cert_len++] = (uint8_t)blen;
        }
        memcpy(cert + cert_len, body, blen); cert_len += blen;
    }

    /* Wrap in BER indefinite-length ContentInfo -> [0] SignedData -> encapContentInfo -> [0] certs */
    uint8_t cms[512];
    size_t clen = 0;
    static const uint8_t ber_hdr[] = {
        0x30, 0x80,                                     /* ContentInfo (indefinite) */
        0x06, 0x09, 0x2a,0x86,0x48,0x86,0xf7,0x0d,0x01,0x07,0x02, /* signedData OID */
        0xa0, 0x80,                                     /* [0] EXPLICIT (indefinite) */
        0x30, 0x80,                                     /* SignedData (indefinite) */
        0x02, 0x01, 0x01,                               /* version = 1 */
        0x31, 0x00,                                     /* digestAlgorithms */
        0x30, 0x80, 0x06, 0x09, 0x2a,0x86,0x48,0x86,0xf7,0x0d,0x01,0x07,0x01, 0x00, 0x00,
        0xa0, 0x80                                      /* [0] IMPLICIT certs (indefinite) */
    };
    memcpy(cms + clen, ber_hdr, sizeof(ber_hdr)); clen += sizeof(ber_hdr);
    memcpy(cms + clen, cert, cert_len); clen += cert_len;
    /* Close [0] certs (EOC), append mandatory signerInfos SET {}, close SignedData / [0] / ContentInfo */
    cms[clen++] = 0x00; cms[clen++] = 0x00; /* end [0] certs */
    cms[clen++] = 0x31; cms[clen++] = 0x00; /* signerInfos */
    for (int i = 0; i < 6; i++)
        cms[clen++] = 0x00;

    kido_cs_cert_chain_t chain;
    assert(kido_cs_parse_cms_certs(cms, clen, test_hash_fn, &chain));
    assert(chain.count == 1);
    assert(strcmp(chain.certs[0].subject_cn, "BER Test") == 0);
    assert(strcmp(chain.certs[0].subject_ou, "TEAM123456") == 0);

    /* Reject truncated BER indefinite-length missing EOC */
    assert(!kido_cs_parse_cms_certs(cms, clen - 2, test_hash_fn, &chain));

    /* Reject trailing garbage after ContentInfo */
    uint8_t trail[520];
    memcpy(trail, cms, clen);
    trail[clen] = 0x00;
    assert(!kido_cs_parse_cms_certs(trail, clen + 1, test_hash_fn, &chain));

    /* Reject wrong contentType OID */
    uint8_t bad_oid[512];
    memcpy(bad_oid, cms, clen);
    bad_oid[12] = 0x03; /* 1.2.840.113549.1.7.3 instead of .2 */
    assert(!kido_cs_parse_cms_certs(bad_oid, clen, test_hash_fn, &chain));

    /* Reject missing signerInfos */
    uint8_t no_si[512];
    size_t nlen_si = 0;
    memcpy(no_si + nlen_si, ber_hdr, sizeof(ber_hdr)); nlen_si += sizeof(ber_hdr);
    memcpy(no_si + nlen_si, cert, cert_len); nlen_si += cert_len;
    for (int i = 0; i < 8; i++) no_si[nlen_si++] = 0x00;
    assert(!kido_cs_parse_cms_certs(no_si, nlen_si, test_hash_fn, &chain));

    /* Reject smuggled BER indefinite-length cert inside [0] certificates */
    uint8_t smuggled[512];
    size_t slen = 0;
    memcpy(smuggled + slen, ber_hdr, sizeof(ber_hdr)); slen += sizeof(ber_hdr);
    memcpy(smuggled + slen, cert, cert_len); slen += cert_len;
    /* Second element in [0] certs is a BER indefinite-length SEQUENCE: MUST fail closed! */
    static const uint8_t ber_cert[] = { 0x30, 0x80, 0x30, 0x00, 0x00, 0x00 };
    memcpy(smuggled + slen, ber_cert, sizeof(ber_cert)); slen += sizeof(ber_cert);
    smuggled[slen++] = 0x00; smuggled[slen++] = 0x00;
    smuggled[slen++] = 0x31; smuggled[slen++] = 0x00;
    for (int i = 0; i < 6; i++) smuggled[slen++] = 0x00;
    assert(!kido_cs_parse_cms_certs(smuggled, slen, test_hash_fn, &chain));

    /* Reject high-tag-number (0x1f) and tag-0x00 with non-zero length */
    uint8_t bad_hightag[] = { 0x30, 0x80, 0x1f, 0x20, 0x00, 0x00, 0x00 };
    assert(!kido_cs_parse_cms_certs(bad_hightag, sizeof(bad_hightag), test_hash_fn, &chain));
    uint8_t bad_tag0[] = { 0x30, 0x80, 0x00, 0x01, 0x42, 0x00, 0x00 };
    assert(!kido_cs_parse_cms_certs(bad_tag0, sizeof(bad_tag0), test_hash_fn, &chain));

    /* Reject illegal primitive tag (0x04 OCTET STRING) with indefinite length 0x80 */
    uint8_t bad_prim[] = { 0x30, 0x80, 0x04, 0x80, 0x00, 0x00, 0x00, 0x00 };
    assert(!kido_cs_parse_cms_certs(bad_prim, sizeof(bad_prim), test_hash_fn, &chain));

    /* Reject non-canonical DER lengths inside certificate (0x81 <128 and 0x82 0x00 xx) */
    uint8_t bad_der_len[512];
    size_t bdlen = 0;
    memcpy(bad_der_len + bdlen, ber_hdr, sizeof(ber_hdr)); bdlen += sizeof(ber_hdr);
    bad_der_len[bdlen++] = 0x30;
    bad_der_len[bdlen++] = 0x81;
    bad_der_len[bdlen++] = cert[1];
    memcpy(bad_der_len + bdlen, cert + 2, cert_len - 2); bdlen += (cert_len - 2);
    bad_der_len[bdlen++] = 0x00; bad_der_len[bdlen++] = 0x00;
    bad_der_len[bdlen++] = 0x31; bad_der_len[bdlen++] = 0x00;
    for (int i = 0; i < 6; i++) bad_der_len[bdlen++] = 0x00;
    assert(!kido_cs_parse_cms_certs(bad_der_len, bdlen, test_hash_fn, &chain));

    bdlen = 0;
    memcpy(bad_der_len + bdlen, ber_hdr, sizeof(ber_hdr)); bdlen += sizeof(ber_hdr);
    bad_der_len[bdlen++] = 0x30;
    bad_der_len[bdlen++] = 0x82;
    bad_der_len[bdlen++] = 0x00;
    bad_der_len[bdlen++] = cert[1];
    memcpy(bad_der_len + bdlen, cert + 2, cert_len - 2); bdlen += (cert_len - 2);
    bad_der_len[bdlen++] = 0x00; bad_der_len[bdlen++] = 0x00;
    bad_der_len[bdlen++] = 0x31; bad_der_len[bdlen++] = 0x00;
    for (int i = 0; i < 6; i++) bad_der_len[bdlen++] = 0x00;
    assert(!kido_cs_parse_cms_certs(bad_der_len, bdlen, test_hash_fn, &chain));

    /* Reject excessive BER nesting (> 16 levels) */
    uint8_t deep[64];
    size_t dpos = 0;
    for (int i = 0; i < 20; i++) { deep[dpos++] = 0x30; deep[dpos++] = 0x80; }
    for (int i = 0; i < 20 && dpos + 2 <= sizeof(deep); i++) { deep[dpos++] = 0x00; deep[dpos++] = 0x00; }
    assert(!kido_cs_parse_cms_certs(deep, dpos, test_hash_fn, &chain));
}

int
main(void)
{
    test_synthetic_valid_and_tampered();
    test_real_apple_system_binary();
    test_seccode_trust_and_entitlement_validation();
    test_requirement_syntax_and_depth();
    test_adversarial_truncated_and_corrupted_blobs();
    test_ber_indefinite_length_cms();
    printf("t_seccode: PASS\n");
    return 0;
}
