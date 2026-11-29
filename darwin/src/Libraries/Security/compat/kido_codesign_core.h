/*
 * kido_codesign_core.h - Bounds-checked Mach-O CodeDirectory, CMS cert chain,
 * and SecRequirement parser/evaluator core.
 *
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef KIDO_CODESIGN_CORE_H
#define KIDO_CODESIGN_CORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KIDO_CS_MAGIC_EMBEDDED_SIG   0xfade0cc0U
#define KIDO_CS_MAGIC_CODEDIRECTORY  0xfade0c02U
#define KIDO_CS_MAGIC_REQUIREMENTS   0xfade0c01U
#define KIDO_CS_MAGIC_ENTITLEMENTS   0xfade7171U
#define KIDO_CS_MAGIC_BLOBWRAPPER    0xfade0b01U

#define KIDO_CS_SLOT_CODEDIRECTORY   0x00000U
#define KIDO_CS_SLOT_REQUIREMENTS    0x00002U
#define KIDO_CS_SLOT_ENTITLEMENTS    0x00005U
#define KIDO_CS_SLOT_DER_ENTITLEMENTS 0x00007U
#define KIDO_CS_SLOT_ALT_CD_BASE     0x01000U
#define KIDO_CS_SLOT_ALT_CD_COUNT    5U
#define KIDO_CS_SLOT_SIGNATURE       0x10000U

#define KIDO_CS_HASHTYPE_SHA1             1U
#define KIDO_CS_HASHTYPE_SHA256           2U
#define KIDO_CS_HASHTYPE_SHA256_TRUNCATED 3U

#define KIDO_CS_FLAG_ADHOC           0x00000002U

#define KIDO_CS_MAX_FILE_SIZE        (256U * 1024U * 1024U)
#define KIDO_CS_MAX_IDENT_LEN        512U
#define KIDO_CS_MAX_TEAM_LEN         128U
#define KIDO_CS_MAX_CERTS            12U
#define KIDO_CS_MAX_CERT_OIDS        32U
#define KIDO_CS_MAX_OID_LEN          64U
#define KIDO_CS_MAX_FIELD_LEN        256U
#define KIDO_CS_MAX_REQ_LEN          16384U
#define KIDO_CS_MAX_REQ_DEPTH        64U

#define KIDO_CS_SHA1_LEN             20U
#define KIDO_CS_SHA256_LEN           32U
#define KIDO_CS_CDHASH_LEN           20U

typedef enum {
    KIDO_CS_OK = 0,
    KIDO_CS_ERR_PARAM,
    KIDO_CS_ERR_UNSIGNED,
    KIDO_CS_ERR_FORMAT,
    KIDO_CS_ERR_HASH_MISMATCH,
    KIDO_CS_ERR_REQ_SYNTAX,
    KIDO_CS_ERR_REQ_UNSUPPORTED,
    KIDO_CS_ERR_REQ_FAILED,
} kido_cs_status_t;

typedef void (*kido_cs_hash_fn)(uint8_t hash_type, const uint8_t *data, size_t len, uint8_t *out);

typedef struct {
    const uint8_t *cd;
    size_t cd_len;
    uint32_t version;
    uint32_t flags;
    uint32_t hash_offset;
    uint32_t n_special;
    uint32_t n_code;
    uint64_t code_limit;
    uint8_t hash_type;
    uint8_t hash_size;
    uint8_t page_shift;
    size_t page_size;
    char identifier[KIDO_CS_MAX_IDENT_LEN];
    char team_id[KIDO_CS_MAX_TEAM_LEN];
    uint8_t cdhash[KIDO_CS_SHA256_LEN];
    size_t cdhash_len;
} kido_cs_cd_t;

typedef enum {
    KIDO_CS_SLOT_ABSENT = 0,
    KIDO_CS_SLOT_SEALED_OK,
    KIDO_CS_SLOT_INVALID,
} kido_cs_slot_state_t;

typedef struct {
    const uint8_t *der;
    size_t der_len;
    const uint8_t *subject_der;
    size_t subject_der_len;
    const uint8_t *issuer_der;
    size_t issuer_der_len;
    char subject_cn[KIDO_CS_MAX_FIELD_LEN];
    char subject_ou[KIDO_CS_MAX_FIELD_LEN];
    char subject_o[KIDO_CS_MAX_FIELD_LEN];
    char ext_oids[KIDO_CS_MAX_CERT_OIDS][KIDO_CS_MAX_OID_LEN];
    size_t ext_oid_count;
    uint8_t sha1[KIDO_CS_SHA1_LEN];
    uint8_t sha256[KIDO_CS_SHA256_LEN];
    bool is_self_issued;
    bool has_basic_constraints;
    bool is_ca;
    bool has_pathlen;
    uint32_t pathlen;
    bool has_key_usage;
    bool ku_key_cert_sign;
    bool has_eku;
    bool eku_code_sign;
} kido_cs_cert_t;

typedef struct {
    kido_cs_cert_t certs[KIDO_CS_MAX_CERTS]; /* ordered: [0]=leaf .. [count-1]=root */
    size_t count;
    bool root_is_apple_ca;
} kido_cs_cert_chain_t;

typedef bool (*kido_cs_info_lookup_fn)(void *user_ctx, const char *key, char *out_buf, size_t out_cap);

typedef struct {
    const kido_cs_cd_t *cd;
    const kido_cs_cert_chain_t *chain;
    bool is_adhoc;
    bool cms_sig_valid;
    bool cert_chain_valid;
    bool root_is_trusted;
    const char *entitlements_xml;
    size_t entitlements_xml_len;
    kido_cs_info_lookup_fn info_lookup;
    void *info_user_ctx;
} kido_cs_eval_ctx_t;

#if defined(KIDO_CS_PUBLIC_API)
#define KIDO_CS_VIS
#else
#define KIDO_CS_VIS __attribute__((visibility("hidden")))
#endif

/* Extract Mach-O slice and embedded LC_CODE_SIGNATURE SuperBlob safely. */
KIDO_CS_VIS kido_cs_status_t kido_cs_find_macho_signature(
    const uint8_t *file_buf,
    size_t file_len,
    uint32_t want_cputype,
    const uint8_t **out_slice,
    size_t *out_slice_len,
    const uint8_t **out_sig,
    size_t *out_sig_len);

/* Locate a slot inside a CS_SuperBlob with strict overflow-safe bounds checks. */
KIDO_CS_VIS const uint8_t *kido_cs_find_blob(
    const uint8_t *sig,
    size_t sig_len,
    uint32_t slot,
    size_t *out_blob_len);

/* Parse a single CS_CodeDirectory blob with strict bounds and invariant checks. */
KIDO_CS_VIS kido_cs_status_t kido_cs_parse_single_cd(
    const uint8_t *cd,
    size_t cd_len,
    kido_cs_hash_fn hash_fn,
    kido_cs_cd_t *out_cd);

/* Parse slot 0 and strongest (SHA-256 preferred) CodeDirectory from a SuperBlob. */
KIDO_CS_VIS kido_cs_status_t kido_cs_parse_code_directories(
    const uint8_t *sig,
    size_t sig_len,
    kido_cs_hash_fn hash_fn,
    kido_cs_cd_t *out_best,
    kido_cs_cd_t *out_slot0);

/* Verify every code page hash in a parsed CodeDirectory against the Mach-O slice. */
KIDO_CS_VIS kido_cs_status_t kido_cs_verify_code_pages(
    const uint8_t *slice,
    size_t slice_len,
    const kido_cs_cd_t *cd,
    kido_cs_hash_fn hash_fn);

/* Extract and canonically order X.509 certificates from a CMS SignedData blob. */
KIDO_CS_VIS bool kido_cs_parse_cms_certs(
    const uint8_t *cms,
    size_t cms_len,
    kido_cs_hash_fn hash_fn,
    kido_cs_cert_chain_t *out_chain);

/* Validate X.509 chain CA constraints, keyCertSign, pathlen, leaf EKU, and self-issued root. */
KIDO_CS_VIS bool kido_cs_validate_cert_chain_constraints(const kido_cs_cert_chain_t *chain);

/* Tri-state verification of an embedded SuperBlob special slot against a CodeDirectory. */
KIDO_CS_VIS kido_cs_slot_state_t kido_cs_verify_embedded_slot(
    const uint8_t *sig,
    size_t sig_len,
    const kido_cs_cd_t *cd,
    uint32_t slot,
    kido_cs_hash_fn hash_fn);

/* Check whether a DER CDHashes2 attribute value (SEQUENCE { OID, OCTET STRING }) matches cdhash. */
KIDO_CS_VIS bool kido_cs_der_cdhash2_matches(
    const uint8_t *der,
    size_t der_len,
    const uint8_t *cdhash,
    size_t cdhash_len);

/* Check whether a CDHashes XML plist attribute contains the 20-byte cdhash prefix. */
KIDO_CS_VIS bool kido_cs_plist_cdhash_matches(
    const uint8_t *xml,
    size_t xml_len,
    const uint8_t cdhash20[KIDO_CS_CDHASH_LEN]);

/* Format an injection-safe designated requirement string from verified code signing state. */
KIDO_CS_VIS bool kido_cs_format_designated_requirement(
    const kido_cs_cd_t *cd,
    const kido_cs_cert_chain_t *chain,
    bool is_adhoc,
    char *out_buf,
    size_t out_cap);

/* Decompile a sealed embedded CSSLOT_REQUIREMENTS designated requirement blob if present. */
KIDO_CS_VIS bool kido_cs_extract_embedded_designated_requirement(
    const uint8_t *sig,
    size_t sig_len,
    char *out_buf,
    size_t out_cap);

/* Check whether a 32-byte SHA-256 digest matches an official Apple Root CA. */
KIDO_CS_VIS bool kido_cs_is_apple_root_sha256(const uint8_t sha256[KIDO_CS_SHA256_LEN]);

/* Validate requirement syntax without evaluating against any binary. */
KIDO_CS_VIS kido_cs_status_t kido_cs_validate_requirement_syntax(const char *req_str);

/* Evaluate a requirement string against parsed/verified code signing context. */
KIDO_CS_VIS kido_cs_status_t kido_cs_eval_requirement(
    const char *req_str,
    const kido_cs_eval_ctx_t *ctx);

#ifdef __cplusplus
}
#endif

#endif /* KIDO_CODESIGN_CORE_H */
