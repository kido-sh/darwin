/*
 * pd_security_codesign.c - dynamic and static code signing checks over the
 * Mach-O signature blob, audit-token peer lookup, and SecRequirement evaluation.
 *
 * Copyright (c) 2026 The PureDarwin Project
 * Copyright (c) 2026 The kido authors
 *
 * SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause
 */
/* OpenSSL first: libDER, under Security's headers, defines ASN1_* macros that clash with OpenSSL. */
#include <openssl/asn1.h>
#include <openssl/bio.h>
#include <openssl/cms.h>
#include <openssl/err.h>
#include <openssl/evp.h>
#include <openssl/objects.h>
#include <openssl/x509.h>
#include <openssl/x509v3.h>
typedef ASN1_BIT_STRING ossl_bit_string_t;

#include <CoreFoundation/CoreFoundation.h>
#include <CoreFoundation/CFRuntime.h>
#include <dispatch/dispatch.h>
#include <Security/Security.h>
#include "../apple/OSX/libsecurity_codesigning/lib/CSCommon.h"
#include "../apple/OSX/libsecurity_codesigning/lib/SecCode.h"
#include "../apple/OSX/libsecurity_codesigning/lib/SecStaticCode.h"
#include "../apple/OSX/libsecurity_codesigning/lib/SecRequirement.h"
#include "kido_codesign_core.h"

#include <CommonCrypto/CommonDigest.h>
#include <bsm/libbsm.h>
#include <dlfcn.h>
#include <errno.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/machine.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* Code signing info dictionary keys */
const CFStringRef kSecCodeInfoCertificates = CFSTR("certificates");
const CFStringRef kSecCodeInfoFlags = CFSTR("flags");
const CFStringRef kSecCodeInfoIdentifier = CFSTR("identifier");
const CFStringRef kSecCodeInfoMainExecutable = CFSTR("main-executable");
const CFStringRef kSecCodeInfoTeamIdentifier = CFSTR("teamid");
const CFStringRef kSecCodeInfoUnique = CFSTR("unique");
const CFStringRef kSecCodeInfoFormat = CFSTR("format");
const CFStringRef kSecCodeInfoSource = CFSTR("source");
const CFStringRef kSecCodeInfoDigestAlgorithm = CFSTR("digest-algorithm");
const CFStringRef kSecCodeInfoCMS = CFSTR("cms");
const CFStringRef kSecCodeInfoPList = CFSTR("info-plist");

/* Dynamic guest attribute keys */
const CFStringRef kSecGuestAttributeAudit = CFSTR("audit");
const CFStringRef kSecGuestAttributePid = CFSTR("pid");
const CFStringRef kSecGuestAttributeCanonical = CFSTR("canonical");
const CFStringRef kSecGuestAttributeHash = CFSTR("codedirectory-hash");
const CFStringRef kSecGuestAttributeMachPort = CFSTR("mach-port");
const CFStringRef kSecGuestAttributeArchitecture = CFSTR("architecture");
const CFStringRef kSecGuestAttributeSubarchitecture = CFSTR("subarchitecture");

#define kSecCSSigningInformationFlag   (1U << 1)
#define kSecCSDoNotValidateResFlag     (1U << 2)
#define kSecCSCheckExpirationFlag      (1U << 21)
#define KIDO_CS_OPS_CDHASH             5U

/* --- Proper CFRuntime types (leak-free finalize) --- */

struct __PDSecStaticCode {
    CFRuntimeBase base;
    CFURLRef bundle;
    CFURLRef executable;
};

struct __PDSecCode {
    CFRuntimeBase base;
    SecStaticCodeRef staticCode;
    pid_t pid;
    bool hasAuditToken;
    audit_token_t auditToken;
    char execPath[PROC_PIDPATHINFO_MAXSIZE];
};

struct __PDSecRequirement {
    CFRuntimeBase base;
    CFStringRef text;
};

static CFTypeID gStaticCodeTypeID;
static CFTypeID gCodeTypeID;
static CFTypeID gRequirementTypeID;

static void
staticCodeFinalize(CFTypeRef cf)
{
    struct __PDSecStaticCode *sc = (struct __PDSecStaticCode *)cf;
    if (sc->bundle) {
        CFRelease(sc->bundle);
        sc->bundle = NULL;
    }
    if (sc->executable) {
        CFRelease(sc->executable);
        sc->executable = NULL;
    }
}

static void
codeFinalize(CFTypeRef cf)
{
    struct __PDSecCode *c = (struct __PDSecCode *)cf;
    if (c->staticCode) {
        CFRelease(c->staticCode);
        c->staticCode = NULL;
    }
}

static void
requirementFinalize(CFTypeRef cf)
{
    struct __PDSecRequirement *r = (struct __PDSecRequirement *)cf;
    if (r->text) {
        CFRelease(r->text);
        r->text = NULL;
    }
}

static const CFRuntimeClass kStaticCodeClass = {
    0, "SecStaticCode", NULL, NULL, staticCodeFinalize, NULL, NULL, NULL, NULL
};
static const CFRuntimeClass kCodeClass = {
    0, "SecCode", NULL, NULL, codeFinalize, NULL, NULL, NULL, NULL
};
static const CFRuntimeClass kRequirementClass = {
    0, "SecRequirement", NULL, NULL, requirementFinalize, NULL, NULL, NULL, NULL
};

static void
registerCodeSignClasses(void)
{
    gStaticCodeTypeID = _CFRuntimeRegisterClass(&kStaticCodeClass);
    gCodeTypeID = _CFRuntimeRegisterClass(&kCodeClass);
    gRequirementTypeID = _CFRuntimeRegisterClass(&kRequirementClass);
}

static void
ensureCodeSignClasses(void)
{
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, registerCodeSignClasses);
}

CFTypeID
SecStaticCodeGetTypeID(void)
{
    ensureCodeSignClasses();
    return gStaticCodeTypeID;
}

CFTypeID
SecCodeGetTypeID(void)
{
    ensureCodeSignClasses();
    return gCodeTypeID;
}

CFTypeID
SecRequirementGetTypeID(void)
{
    ensureCodeSignClasses();
    return gRequirementTypeID;
}

static SecStaticCodeRef
createStaticCode(CFURLRef bundle, CFURLRef executable)
{
    ensureCodeSignClasses();
    struct __PDSecStaticCode *sc = (struct __PDSecStaticCode *)_CFRuntimeCreateInstance(
        kCFAllocatorDefault,
        gStaticCodeTypeID,
        sizeof(struct __PDSecStaticCode) - sizeof(CFRuntimeBase),
        NULL);
    if (!sc)
        return NULL;
    sc->bundle = (CFURLRef)CFRetain(bundle);
    sc->executable = (CFURLRef)CFRetain(executable);
    return (SecStaticCodeRef)sc;
}

static const struct __PDSecStaticCode *
resolveStaticCode(CFTypeRef ref)
{
    if (!ref)
        return NULL;
    ensureCodeSignClasses();
    CFTypeID tid = CFGetTypeID(ref);
    if (tid == gStaticCodeTypeID)
        return (const struct __PDSecStaticCode *)ref;
    if (tid == gCodeTypeID) {
        const struct __PDSecCode *dyn = (const struct __PDSecCode *)ref;
        if (dyn->staticCode && CFGetTypeID(dyn->staticCode) == gStaticCodeTypeID)
            return (const struct __PDSecStaticCode *)dyn->staticCode;
    }
    return NULL;
}

static const struct __PDSecCode *
asDynamicCode(SecCodeRef ref)
{
    if (!ref)
        return NULL;
    ensureCodeSignClasses();
    if (CFGetTypeID(ref) != gCodeTypeID)
        return NULL;
    return (const struct __PDSecCode *)ref;
}

static const struct __PDSecRequirement *
asRequirement(SecRequirementRef ref)
{
    if (!ref)
        return NULL;
    ensureCodeSignClasses();
    if (CFGetTypeID(ref) != gRequirementTypeID)
        return NULL;
    return (const struct __PDSecRequirement *)ref;
}

/* --- CommonCrypto hash callback for kido_codesign_core --- */

static void
ccHashCallback(uint8_t hash_type, const uint8_t *data, size_t len, uint8_t *out)
{
    if (hash_type == KIDO_CS_HASHTYPE_SHA1)
        CC_SHA1(data, (CC_LONG)len, out);
    else
        CC_SHA256(data, (CC_LONG)len, out);
}

static uint32_t
nativeCpuType(void)
{
#if defined(__arm64__) || defined(__aarch64__)
    return (uint32_t)CPU_TYPE_ARM64;
#else
    return (uint32_t)CPU_TYPE_X86_64;
#endif
}

/* --- File reading and bundle detection helpers --- */

static uint8_t *
readFileBounded(CFURLRef url, size_t *outLen)
{
    char p[PROC_PIDPATHINFO_MAXSIZE];
    struct stat st;
    int fd;

    if (!url || !outLen)
        return NULL;
    *outLen = 0;

    if (!CFURLGetFileSystemRepresentation(url, true, (UInt8 *)p, sizeof(p)))
        return NULL;
    fd = open(p, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0)
        return NULL;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) ||
        st.st_size <= 0 || (uint64_t)st.st_size > KIDO_CS_MAX_FILE_SIZE) {
        close(fd);
        return NULL;
    }
    size_t sz = (size_t)st.st_size;
    uint8_t *buf = (uint8_t *)malloc(sz);
    if (!buf) {
        close(fd);
        return NULL;
    }
    size_t got = 0;
    while (got < sz) {
        ssize_t n = pread(fd, buf + got, sz - got, (off_t)got);
        if (n <= 0) {
            free(buf);
            close(fd);
            return NULL;
        }
        got += (size_t)n;
    }
    close(fd);
    *outLen = sz;
    return buf;
}

static bool
hashFileURL(uint8_t hash_type, CFURLRef url, uint8_t *out)
{
    char p[PROC_PIDPATHINFO_MAXSIZE];
    struct stat st;
    int fd;

    if (!url || !out)
        return false;
    if (!CFURLGetFileSystemRepresentation(url, true, (UInt8 *)p, sizeof(p)))
        return false;
    fd = open(p, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0)
        return false;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) ||
        st.st_size < 0 || (uint64_t)st.st_size > KIDO_CS_MAX_FILE_SIZE) {
        close(fd);
        return false;
    }
    size_t sz = (size_t)st.st_size;
    uint8_t *buf = (uint8_t *)malloc(sz > 0 ? sz : 1U);
    if (!buf) {
        close(fd);
        return false;
    }
    size_t got = 0;
    while (got < sz) {
        ssize_t n = pread(fd, buf + got, sz - got, (off_t)got);
        if (n <= 0) {
            free(buf);
            close(fd);
            return false;
        }
        got += (size_t)n;
    }
    close(fd);
    ccHashCallback(hash_type, buf, sz, out);
    free(buf);
    return true;
}

/* Resolve enclosing .app/.framework bundle ONLY if execPath is its CFBundleExecutable. */
static SecStaticCodeRef
createStaticCodeFromExecPath(const char *execPath)
{
    if (!execPath || execPath[0] == '\0')
        return NULL;

    CFURLRef execURL = CFURLCreateFromFileSystemRepresentation(
        kCFAllocatorDefault, (const UInt8 *)execPath, (CFIndex)strlen(execPath), false);
    if (!execURL)
        return NULL;

    CFURLRef bundleURL = NULL;
    const char *marker = strstr(execPath, "/Contents/MacOS/");
    if (marker && marker > execPath) {
        size_t bundleLen = (size_t)(marker - execPath);
        CFURLRef cand = CFURLCreateFromFileSystemRepresentation(
            kCFAllocatorDefault, (const UInt8 *)execPath, (CFIndex)bundleLen, true);
        if (cand) {
            CFBundleRef b = CFBundleCreate(kCFAllocatorDefault, cand);
            if (b) {
                CFURLRef mainExec = CFBundleCopyExecutableURL(b);
                if (mainExec) {
                    char mainBuf[PROC_PIDPATHINFO_MAXSIZE];
                    if (CFURLGetFileSystemRepresentation(mainExec, true, (UInt8 *)mainBuf, sizeof(mainBuf)) &&
                        strcmp(mainBuf, execPath) == 0) {
                        bundleURL = (CFURLRef)CFRetain(cand);
                    }
                    CFRelease(mainExec);
                }
                CFRelease(b);
            }
            CFRelease(cand);
        }
    }

    SecStaticCodeRef sc = createStaticCode(bundleURL ? bundleURL : execURL, execURL);
    if (bundleURL)
        CFRelease(bundleURL);
    CFRelease(execURL);
    return sc;
}

/* --- Cryptographic CMS detached signature and X.509 chain verification --- */

static bool
cmsSignedAttrsBindAltCDHash(CMS_ContentInfo *cms, const kido_cs_cd_t *altCD)
{
    if (!cms || !altCD || altCD->cdhash_len < KIDO_CS_CDHASH_LEN)
        return false;

    STACK_OF(CMS_SignerInfo) *sis = CMS_get0_SignerInfos(cms);
    if (!sis || sk_CMS_SignerInfo_num(sis) != 1)
        return false;
    CMS_SignerInfo *si = sk_CMS_SignerInfo_value(sis, 0);
    if (!si)
        return false;

    /* 1.2.840.113635.100.9.2 (Apple CDHashes2): DER SEQUENCE { OID, OCTET STRING } */
    ASN1_OBJECT *oid2 = OBJ_txt2obj("1.2.840.113635.100.9.2", 1);
    if (oid2) {
        int loc = -1;
        while ((loc = CMS_signed_get_attr_by_OBJ(si, oid2, loc)) >= 0) {
            X509_ATTRIBUTE *attr = CMS_signed_get_attr(si, loc);
            if (!attr)
                continue;
            int cnt = X509_ATTRIBUTE_count(attr);
            for (int j = 0; j < cnt; j++) {
                ASN1_TYPE *at = X509_ATTRIBUTE_get0_type(attr, j);
                if (at && at->type == V_ASN1_SEQUENCE && at->value.sequence) {
                    const uint8_t *d = ASN1_STRING_get0_data(at->value.sequence);
                    int dl = ASN1_STRING_length(at->value.sequence);
                    if (d && dl > 0 &&
                        kido_cs_der_cdhash2_matches(d, (size_t)dl, altCD->cdhash, altCD->cdhash_len)) {
                        ASN1_OBJECT_free(oid2);
                        return true;
                    }
                }
            }
        }
        ASN1_OBJECT_free(oid2);
    }

    /* 1.2.840.113635.100.9.1 (Apple CDHashes): XML plist OCTET STRING with 20-byte <data> entries */
    ASN1_OBJECT *oid1 = OBJ_txt2obj("1.2.840.113635.100.9.1", 1);
    if (oid1) {
        int loc = -1;
        while ((loc = CMS_signed_get_attr_by_OBJ(si, oid1, loc)) >= 0) {
            X509_ATTRIBUTE *attr = CMS_signed_get_attr(si, loc);
            if (!attr)
                continue;
            int cnt = X509_ATTRIBUTE_count(attr);
            for (int j = 0; j < cnt; j++) {
                ASN1_TYPE *at = X509_ATTRIBUTE_get0_type(attr, j);
                if (at && at->type == V_ASN1_OCTET_STRING && at->value.octet_string) {
                    const uint8_t *d = ASN1_STRING_get0_data(at->value.octet_string);
                    int dl = ASN1_STRING_length(at->value.octet_string);
                    if (d && dl > 0 &&
                        kido_cs_plist_cdhash_matches(d, (size_t)dl, altCD->cdhash)) {
                        ASN1_OBJECT_free(oid1);
                        return true;
                    }
                }
            }
        }
        ASN1_OBJECT_free(oid1);
    }

    return false;
}

static bool
verifyLeafEKU(X509 *leaf)
{
    EXTENDED_KEY_USAGE *eku = (EXTENDED_KEY_USAGE *)X509_get_ext_d2i(
        leaf, NID_ext_key_usage, NULL, NULL);
    if (!eku)
        return true;

    bool allowed = false;
    int n = sk_ASN1_OBJECT_num(eku);
    for (int i = 0; i < n; i++) {
        ASN1_OBJECT *obj = sk_ASN1_OBJECT_value(eku, i);
        if (!obj)
            continue;
        if (OBJ_obj2nid(obj) == NID_code_sign) {
            allowed = true;
            break;
        }
        char oidBuf[64];
        int len = OBJ_obj2txt(oidBuf, (int)sizeof(oidBuf), obj, 1);
        if (len > 0 && strncmp(oidBuf, "1.2.840.113635.100.4.", 21) == 0) {
            allowed = true;
            break;
        }
    }
    EXTENDED_KEY_USAGE_free(eku);
    return allowed;
}

static bool
verifyCMSDetachedAndChain(
    const uint8_t *cmsDer,
    size_t cmsLen,
    const kido_cs_cd_t *slot0CD,
    const kido_cs_cd_t *bestCD,
    SecCSFlags flags,
    const kido_cs_cert_chain_t *chain,
    bool *outChainValid)
{
    if (outChainValid)
        *outChainValid = false;
    if (!cmsDer || cmsLen == 0 || !slot0CD || !slot0CD->cd || slot0CD->cd_len == 0 ||
        !bestCD || !bestCD->cd || !chain || chain->count == 0)
        return false;

    const unsigned char *p = cmsDer;
    CMS_ContentInfo *cms = d2i_CMS_ContentInfo(NULL, &p, (long)cmsLen);
    if (!cms || p != cmsDer + cmsLen) {
        if (cms)
            CMS_ContentInfo_free(cms);
        ERR_clear_error();
        return false;
    }

    /* Reject encapsulated CMS payloads; code signatures MUST be detached over slot 0 CD. */
    if (CMS_is_detached(cms) != 1) {
        CMS_ContentInfo_free(cms);
        ERR_clear_error();
        return false;
    }

    /* Require exactly one SignerInfo unconditionally before signature verification. */
    STACK_OF(CMS_SignerInfo) *sis = CMS_get0_SignerInfos(cms);
    if (!sis || sk_CMS_SignerInfo_num(sis) != 1) {
        CMS_ContentInfo_free(cms);
        ERR_clear_error();
        return false;
    }

    BIO *contentBio = BIO_new_mem_buf((const void *)slot0CD->cd, (int)slot0CD->cd_len);
    if (!contentBio) {
        CMS_ContentInfo_free(cms);
        ERR_clear_error();
        return false;
    }

    /* Cryptographically verify CMS SignedData signature over slot 0 CodeDirectory. */
    int ok = CMS_verify(cms, NULL, NULL, contentBio, NULL,
                        CMS_NO_SIGNER_CERT_VERIFY | CMS_BINARY);
    BIO_free(contentBio);
    if (ok != 1) {
        CMS_ContentInfo_free(cms);
        ERR_clear_error();
        return false;
    }

    /* Require exactly one signer matching ordered leaf chain->certs[0]. */
    bool signerMatchesLeaf = false;
    STACK_OF(X509) *signers = CMS_get0_signers(cms);
    if (signers) {
        if (sk_X509_num(signers) == 1) {
            X509 *signer = sk_X509_value(signers, 0);
            if (signer) {
                unsigned char *sder = NULL;
                int slen = i2d_X509(signer, &sder);
                if (slen > 0 && (size_t)slen == chain->certs[0].der_len &&
                    memcmp(sder, chain->certs[0].der, (size_t)slen) == 0) {
                    signerMatchesLeaf = true;
                }
                OPENSSL_free(sder);
            }
        }
        sk_X509_free(signers);
    }

    /* If an alternate CodeDirectory was selected as bestCD, it MUST be bound by CMS signed attrs. */
    bool altBound = true;
    if (signerMatchesLeaf && bestCD->cd != slot0CD->cd) {
        altBound = cmsSignedAttrsBindAltCDHash(cms, bestCD);
    }

    CMS_ContentInfo_free(cms);

    if (!signerMatchesLeaf || !altBound) {
        ERR_clear_error();
        return false;
    }

    /* Validate DER-level RFC 5280 CA constraints, keyCertSign, pathlen, leaf EKU, and self-issued root. */
    if (!kido_cs_validate_cert_chain_constraints(chain)) {
        ERR_clear_error();
        return true;
    }

    /* Cryptographically verify every signature link cert[i] <- cert[i+1] and LibreSSL X.509 constraints. */
    X509 *x509s[KIDO_CS_MAX_CERTS];
    memset(x509s, 0, sizeof(x509s));
    bool chainOk = true;
    bool checkExp = (flags & kSecCSCheckExpirationFlag) != 0;

    for (size_t i = 0; i < chain->count; i++) {
        const unsigned char *cp = chain->certs[i].der;
        x509s[i] = d2i_X509(NULL, &cp, (long)chain->certs[i].der_len);
        if (!x509s[i]) {
            chainOk = false;
            break;
        }
        if (checkExp) {
            const ASN1_TIME *nb = X509_get0_notBefore(x509s[i]);
            const ASN1_TIME *na = X509_get0_notAfter(x509s[i]);
            if (!nb || !na || X509_cmp_current_time(nb) >= 0 || X509_cmp_current_time(na) <= 0) {
                chainOk = false;
                break;
            }
        }
    }

    if (chainOk && chain->count > 1U && !verifyLeafEKU(x509s[0]))
        chainOk = false;

    for (size_t i = 0; chainOk && i + 1U < chain->count; i++) {
        X509 *child = x509s[i];
        X509 *issuer = x509s[i + 1U];

        if (X509_check_ca(issuer) <= 0 || X509_check_issued(issuer, child) != X509_V_OK) {
            chainOk = false;
            break;
        }

        BASIC_CONSTRAINTS *bc = (BASIC_CONSTRAINTS *)X509_get_ext_d2i(
            issuer, NID_basic_constraints, NULL, NULL);
        if (!bc || !bc->ca || (bc->pathlen && ASN1_INTEGER_get(bc->pathlen) < (long)i)) {
            chainOk = false;
        }
        if (bc)
            BASIC_CONSTRAINTS_free(bc);
        if (!chainOk)
            break;

        ossl_bit_string_t *ku = (ossl_bit_string_t *)X509_get_ext_d2i(
            issuer, NID_key_usage, NULL, NULL);
        if (ku) {
            if (ASN1_BIT_STRING_get_bit(ku, 5) != 1)
                chainOk = false;
            ASN1_BIT_STRING_free(ku);
        }
        if (!chainOk)
            break;

        EVP_PKEY *issuerKey = X509_get0_pubkey(issuer);
        if (!issuerKey || X509_verify(child, issuerKey) != 1) {
            chainOk = false;
            break;
        }
    }

    /* Chain MUST terminate at a self-issued root whose self-signature verifies. */
    if (chainOk) {
        if (!chain->certs[chain->count - 1U].is_self_issued) {
            chainOk = false;
        } else {
            EVP_PKEY *rootKey = X509_get0_pubkey(x509s[chain->count - 1U]);
            if (!rootKey || X509_verify(x509s[chain->count - 1U], rootKey) != 1)
                chainOk = false;
        }
    }

    /* Run full LibreSSL X509_STORE_CTX strict path validation for multi-cert chains. */
    if (chainOk && chain->count >= 2U) {
        X509_STORE *store = X509_STORE_new();
        STACK_OF(X509) *untrusted = sk_X509_new_null();
        X509_STORE_CTX *sctx = X509_STORE_CTX_new();
        if (!store || !untrusted || !sctx ||
            X509_STORE_add_cert(store, x509s[chain->count - 1U]) != 1) {
            chainOk = false;
        } else {
            for (size_t i = 1; i + 1U < chain->count; i++)
                sk_X509_push(untrusted, x509s[i]);
            if (X509_STORE_CTX_init(sctx, store, x509s[0], untrusted) != 1) {
                chainOk = false;
            } else {
                unsigned long vflags = X509_V_FLAG_X509_STRICT | X509_V_FLAG_IGNORE_CRITICAL;
                if (!checkExp)
                    vflags |= X509_V_FLAG_NO_CHECK_TIME;
                X509_STORE_CTX_set_flags(sctx, vflags);
                if (X509_verify_cert(sctx) != 1)
                    chainOk = false;
            }
        }
        if (sctx)
            X509_STORE_CTX_free(sctx);
        if (untrusted)
            sk_X509_free(untrusted);
        if (store)
            X509_STORE_free(store);
    }

    for (size_t i = 0; i < chain->count; i++) {
        if (x509s[i])
            X509_free(x509s[i]);
    }

    if (!chainOk)
        ERR_clear_error();
    if (outChainValid)
        *outChainValid = chainOk;
    return true;
}

/* --- Special slots and bundle Info.plist helpers --- */

static kido_cs_slot_state_t
checkSpecialSlot(
    const struct __PDSecStaticCode *code,
    const kido_cs_cd_t *cd,
    uint32_t slot,
    CFStringRef relative)
{
    static const uint8_t zero[KIDO_CS_SHA256_LEN];
    uint8_t actual[KIDO_CS_SHA256_LEN];

    if (!code || !cd || slot == 0)
        return KIDO_CS_SLOT_INVALID;
    if (slot > cd->n_special)
        return KIDO_CS_SLOT_ABSENT;
    size_t off = (size_t)cd->hash_offset - (size_t)slot * (size_t)cd->hash_size;
    const uint8_t *expected = cd->cd + off;
    if (memcmp(expected, zero, cd->hash_size) == 0)
        return KIDO_CS_SLOT_ABSENT;

    CFURLRef url = CFURLCreateCopyAppendingPathComponent(kCFAllocatorDefault, code->bundle, relative, false);
    if (!url)
        return KIDO_CS_SLOT_INVALID;
    uint8_t htype = (cd->hash_type == KIDO_CS_HASHTYPE_SHA1)
                        ? KIDO_CS_HASHTYPE_SHA1
                        : KIDO_CS_HASHTYPE_SHA256;
    bool ok = hashFileURL(htype, url, actual) && memcmp(actual, expected, cd->hash_size) == 0;
    CFRelease(url);
    return ok ? KIDO_CS_SLOT_SEALED_OK : KIDO_CS_SLOT_INVALID;
}

static bool
bundleInfoLookup(void *userCtx, const char *key, char *outBuf, size_t outCap)
{
    CFDictionaryRef plist = (CFDictionaryRef)userCtx;
    if (!plist || !key || !outBuf || outCap == 0)
        return false;
    CFStringRef cfKey = CFStringCreateWithCString(kCFAllocatorDefault, key, kCFStringEncodingUTF8);
    if (!cfKey)
        return false;
    CFTypeRef val = CFDictionaryGetValue(plist, cfKey);
    CFRelease(cfKey);
    if (!val)
        return false;
    if (CFGetTypeID(val) == CFStringGetTypeID()) {
        return CFStringGetCString((CFStringRef)val, outBuf, (CFIndex)outCap, kCFStringEncodingUTF8);
    }
    if (CFGetTypeID(val) == CFBooleanGetTypeID()) {
        snprintf(outBuf, outCap, "%s", CFBooleanGetValue((CFBooleanRef)val) ? "true" : "false");
        return true;
    }
    return false;
}

static CFDictionaryRef
copyBundleInfoPlist(const struct __PDSecStaticCode *code)
{
    if (!code || CFEqual(code->bundle, code->executable))
        return NULL;
    CFURLRef plistURL = CFURLCreateCopyAppendingPathComponent(
        kCFAllocatorDefault, code->bundle, CFSTR("Contents/Info.plist"), false);
    if (!plistURL)
        return NULL;
    size_t plen = 0;
    uint8_t *pbuf = readFileBounded(plistURL, &plen);
    CFRelease(plistURL);
    if (!pbuf)
        return NULL;
    CFDataRef data = CFDataCreateWithBytesNoCopy(
        kCFAllocatorDefault, pbuf, (CFIndex)plen, kCFAllocatorNull);
    CFPropertyListRef pl = data ? CFPropertyListCreateWithData(
        kCFAllocatorDefault, data, kCFPropertyListImmutable, NULL, NULL) : NULL;
    if (data)
        CFRelease(data);
    free(pbuf);
    if (pl && CFGetTypeID(pl) != CFDictionaryGetTypeID()) {
        CFRelease(pl);
        pl = NULL;
    }
    return (CFDictionaryRef)pl;
}

/* --- Audit token & process verification --- */

static bool
verifyAuditTokenProcess(const audit_token_t *tok, char *outPath, size_t outCap)
{
    if (!tok || !outPath || outCap < PROC_PIDPATHINFO_MAXSIZE)
        return false;

    pid_t pid = (pid_t)tok->val[5];
    if (pid <= 0)
        return false;

    audit_token_t tokCopy = *tok;
    int pathLen = proc_pidpath_audittoken(&tokCopy, outPath, (uint32_t)outCap);
    if (pathLen <= 0)
        return false;

    struct proc_bsdinfo binfo;
    memset(&binfo, 0, sizeof(binfo));
    int infoLen = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &binfo, (int)sizeof(binfo));
    if (infoLen != (int)sizeof(binfo))
        return false;

    /* Verify effective and real UID/GID match the presented audit token. */
    if (binfo.pbi_uid != tok->val[1] ||
        binfo.pbi_gid != tok->val[2] ||
        binfo.pbi_ruid != tok->val[3] ||
        binfo.pbi_rgid != tok->val[4])
        return false;

    return true;
}

static SecCodeRef
createDynamicCodeObject(const char *execPath, pid_t pid, const audit_token_t *tok)
{
    SecStaticCodeRef sc = createStaticCodeFromExecPath(execPath);
    if (!sc)
        return NULL;

    ensureCodeSignClasses();
    struct __PDSecCode *dyn = (struct __PDSecCode *)_CFRuntimeCreateInstance(
        kCFAllocatorDefault,
        gCodeTypeID,
        sizeof(struct __PDSecCode) - sizeof(CFRuntimeBase),
        NULL);
    if (!dyn) {
        CFRelease(sc);
        return NULL;
    }
    dyn->staticCode = sc;
    dyn->pid = pid;
    if (tok) {
        dyn->hasAuditToken = true;
        dyn->auditToken = *tok;
    } else {
        dyn->hasAuditToken = false;
        memset(&dyn->auditToken, 0, sizeof(dyn->auditToken));
    }
    snprintf(dyn->execPath, sizeof(dyn->execPath), "%s", execPath);
    return (SecCodeRef)dyn;
}

/* --- Public SecStaticCode API --- */

OSStatus
SecStaticCodeCreateWithPath(CFURLRef path, SecCSFlags flags, SecStaticCodeRef *staticCode)
{
    char p[PROC_PIDPATHINFO_MAXSIZE];
    struct stat st;
    CFURLRef executable = NULL;

    (void)flags;
    if (staticCode == NULL || path == NULL)
        return errSecParam;
    *staticCode = NULL;

    if (!CFURLGetFileSystemRepresentation(path, true, (UInt8 *)p, sizeof(p)) || stat(p, &st) != 0)
        return errSecCSStaticCodeNotFound;

    if (S_ISDIR(st.st_mode)) {
        CFBundleRef bundle = CFBundleCreate(kCFAllocatorDefault, path);
        if (bundle) {
            executable = CFBundleCopyExecutableURL(bundle);
            CFRelease(bundle);
        }
        if (executable == NULL)
            return errSecCSStaticCodeNotFound;
    } else {
        executable = (CFURLRef)CFRetain(path);
    }

    *staticCode = createStaticCode(path, executable);
    CFRelease(executable);
    return (*staticCode != NULL) ? errSecSuccess : errSecAllocate;
}

static OSStatus
checkStaticCodeValidityInternal(
    SecStaticCodeRef staticCode,
    SecCSFlags flags,
    SecRequirementRef requirement,
    const uint8_t *expectedCdhash20,
    CFErrorRef *errors)
{
    const struct __PDSecStaticCode *code = resolveStaticCode(staticCode);
    OSStatus status = errSecSuccess;
    uint8_t *fileBuf = NULL;
    size_t fileLen = 0;
    CFDictionaryRef infoPlist = NULL;

    if (errors)
        *errors = NULL;
    if (code == NULL) {
        status = errSecCSInvalidObjectRef;
        goto fail_err;
    }

    const struct __PDSecRequirement *reqObj = NULL;
    if (requirement != NULL) {
        reqObj = asRequirement(requirement);
        if (!reqObj || !reqObj->text) {
            status = errSecCSInvalidObjectRef;
            goto fail_err;
        }
    }

    fileBuf = readFileBounded(code->executable, &fileLen);
    if (!fileBuf) {
        status = errSecCSSignatureNotVerifiable;
        goto fail_err;
    }

    const uint8_t *slice = NULL;
    size_t sliceLen = 0;
    const uint8_t *sig = NULL;
    size_t sigLen = 0;
    kido_cs_status_t cst = kido_cs_find_macho_signature(
        fileBuf, fileLen, nativeCpuType(), &slice, &sliceLen, &sig, &sigLen);
    if (cst == KIDO_CS_ERR_UNSIGNED) {
        status = errSecCSUnsigned;
        goto out;
    }
    if (cst != KIDO_CS_OK) {
        status = errSecCSSignatureFailed;
        goto out;
    }

    kido_cs_cd_t bestCD, slot0CD;
    if (kido_cs_parse_code_directories(sig, sigLen, ccHashCallback, &bestCD, &slot0CD) != KIDO_CS_OK) {
        status = errSecCSSignatureFailed;
        goto out;
    }

    /* Cross-check dynamic kernel-reported CDHash against parsed on-disk binary when provided. */
    if (expectedCdhash20 != NULL) {
        bool matchesBest = (bestCD.cdhash_len >= KIDO_CS_CDHASH_LEN &&
                            memcmp(bestCD.cdhash, expectedCdhash20, KIDO_CS_CDHASH_LEN) == 0);
        bool matchesSlot0 = (slot0CD.cdhash_len >= KIDO_CS_CDHASH_LEN &&
                             memcmp(slot0CD.cdhash, expectedCdhash20, KIDO_CS_CDHASH_LEN) == 0);
        if (!matchesBest && !matchesSlot0) {
            status = errSecCSStaticCodeChanged;
            goto out;
        }
    }

    if (kido_cs_verify_code_pages(slice, sliceLen, &bestCD, ccHashCallback) != KIDO_CS_OK) {
        status = errSecCSSignatureFailed;
        goto out;
    }
    bool hasDistinctAltCD = (bestCD.cd != slot0CD.cd);
    if (hasDistinctAltCD &&
        kido_cs_verify_code_pages(slice, sliceLen, &slot0CD, ccHashCallback) != KIDO_CS_OK) {
        status = errSecCSSignatureFailed;
        goto out;
    }

    /* Tri-state verify sealed internal blobs (requirements slot 2, entitlements slot 5, DER entitlements slot 7).
     * Reject unsealed injected blobs AND verify against slot0CD whenever an alt CD is present. */
    kido_cs_slot_state_t reqSlotBest = kido_cs_verify_embedded_slot(
        sig, sigLen, &bestCD, KIDO_CS_SLOT_REQUIREMENTS, ccHashCallback);
    kido_cs_slot_state_t entSlotBest = kido_cs_verify_embedded_slot(
        sig, sigLen, &bestCD, KIDO_CS_SLOT_ENTITLEMENTS, ccHashCallback);
    kido_cs_slot_state_t derEntSlotBest = kido_cs_verify_embedded_slot(
        sig, sigLen, &bestCD, KIDO_CS_SLOT_DER_ENTITLEMENTS, ccHashCallback);
    if (reqSlotBest == KIDO_CS_SLOT_INVALID ||
        entSlotBest == KIDO_CS_SLOT_INVALID ||
        derEntSlotBest == KIDO_CS_SLOT_INVALID) {
        status = errSecCSSignatureFailed;
        goto out;
    }

    kido_cs_slot_state_t entSlotSealed = entSlotBest;
    if (hasDistinctAltCD) {
        kido_cs_slot_state_t reqSlot0 = kido_cs_verify_embedded_slot(
            sig, sigLen, &slot0CD, KIDO_CS_SLOT_REQUIREMENTS, ccHashCallback);
        kido_cs_slot_state_t entSlot0 = kido_cs_verify_embedded_slot(
            sig, sigLen, &slot0CD, KIDO_CS_SLOT_ENTITLEMENTS, ccHashCallback);
        kido_cs_slot_state_t derEntSlot0 = kido_cs_verify_embedded_slot(
            sig, sigLen, &slot0CD, KIDO_CS_SLOT_DER_ENTITLEMENTS, ccHashCallback);
        if (reqSlot0 == KIDO_CS_SLOT_INVALID ||
            entSlot0 == KIDO_CS_SLOT_INVALID ||
            derEntSlot0 == KIDO_CS_SLOT_INVALID) {
            status = errSecCSSignatureFailed;
            goto out;
        }
        if (entSlot0 != KIDO_CS_SLOT_SEALED_OK)
            entSlotSealed = KIDO_CS_SLOT_ABSENT;
    }

    /* Verify bundle Info.plist (slot 1) and CodeResources (slot 3); track positive slot 1 seal state. */
    kido_cs_slot_state_t infoSlotState = KIDO_CS_SLOT_ABSENT;
    if (!CFEqual(code->bundle, code->executable) && !(flags & kSecCSDoNotValidateResFlag)) {
        infoSlotState = checkSpecialSlot(code, &bestCD, 1U, CFSTR("Contents/Info.plist"));
        kido_cs_slot_state_t resSlotState = checkSpecialSlot(
            code, &bestCD, 3U, CFSTR("Contents/_CodeSignature/CodeResources"));
        if (infoSlotState == KIDO_CS_SLOT_INVALID || resSlotState == KIDO_CS_SLOT_INVALID) {
            status = errSecCSBadResource;
            goto out;
        }
        if (hasDistinctAltCD) {
            kido_cs_slot_state_t infoSlot0 = checkSpecialSlot(code, &slot0CD, 1U, CFSTR("Contents/Info.plist"));
            kido_cs_slot_state_t resSlot0 = checkSpecialSlot(
                code, &slot0CD, 3U, CFSTR("Contents/_CodeSignature/CodeResources"));
            if (infoSlot0 == KIDO_CS_SLOT_INVALID || resSlot0 == KIDO_CS_SLOT_INVALID) {
                status = errSecCSBadResource;
                goto out;
            }
            if (infoSlot0 != KIDO_CS_SLOT_SEALED_OK)
                infoSlotState = KIDO_CS_SLOT_ABSENT;
        }
    }

    bool isAdhoc = (bestCD.flags & KIDO_CS_FLAG_ADHOC) != 0;
    bool slot0IsAdhoc = (slot0CD.flags & KIDO_CS_FLAG_ADHOC) != 0;
    if (hasDistinctAltCD && isAdhoc != slot0IsAdhoc) {
        status = errSecCSSignatureFailed;
        goto out;
    }

    bool cmsSigValid = false;
    bool certChainValid = false;
    kido_cs_cert_chain_t chain;
    memset(&chain, 0, sizeof(chain));

    if (!isAdhoc) {
        size_t wrapLen = 0;
        const uint8_t *wrap = kido_cs_find_blob(sig, sigLen, KIDO_CS_SLOT_SIGNATURE, &wrapLen);
        if (wrap && wrapLen > 8U &&
            ((uint32_t)wrap[0] << 24 | (uint32_t)wrap[1] << 16 |
             (uint32_t)wrap[2] << 8 | (uint32_t)wrap[3]) == KIDO_CS_MAGIC_BLOBWRAPPER) {
            const uint8_t *cmsDer = wrap + 8U;
            size_t cmsLen = wrapLen - 8U;
            if (!kido_cs_parse_cms_certs(cmsDer, cmsLen, ccHashCallback, &chain) ||
                !verifyCMSDetachedAndChain(cmsDer, cmsLen, &slot0CD, &bestCD, flags,
                                           &chain, &certChainValid)) {
                status = errSecCSSignatureFailed;
                goto out;
            }
            cmsSigValid = true;
            if (!certChainValid) {
                status = errSecCSSignatureFailed;
                goto out;
            }
        } else {
            /* Non-ad-hoc CodeDirectory with missing/empty CMS blob is invalid. */
            status = errSecCSSignatureFailed;
            goto out;
        }
    }

    /* Default system trust policy: non-ad-hoc signatures without an explicit caller requirement
     * must chain to a pinned trusted root CA (reject untrusted self-signed certificates). */
    if (reqObj == NULL && !isAdhoc && !chain.root_is_apple_ca) {
        status = errSecCSSignatureFailed;
        goto out;
    }

    if (reqObj != NULL) {
        char reqBuf[KIDO_CS_MAX_REQ_LEN + 1U];
        if (!CFStringGetCString(reqObj->text, reqBuf, (CFIndex)sizeof(reqBuf), kCFStringEncodingUTF8)) {
            status = errSecCSReqInvalid;
            goto out;
        }

        /* ONLY expose entitlements XML when slot 5 was positively sealed by the verified CodeDirectory. */
        const char *entXml = NULL;
        size_t entXmlLen = 0;
        if (entSlotSealed == KIDO_CS_SLOT_SEALED_OK) {
            size_t entBlobLen = 0;
            const uint8_t *entBlob = kido_cs_find_blob(sig, sigLen, KIDO_CS_SLOT_ENTITLEMENTS, &entBlobLen);
            if (entBlob && entBlobLen > 8U &&
                ((uint32_t)entBlob[0] << 24 | (uint32_t)entBlob[1] << 16 |
                 (uint32_t)entBlob[2] << 8 | (uint32_t)entBlob[3]) == KIDO_CS_MAGIC_ENTITLEMENTS) {
                entXml = (const char *)(entBlob + 8U);
                entXmlLen = entBlobLen - 8U;
            }
        }

        /* ONLY expose bundle Info.plist when slot 1 was positively hash-verified against the CD. */
        if (infoSlotState == KIDO_CS_SLOT_SEALED_OK)
            infoPlist = copyBundleInfoPlist(code);

        kido_cs_eval_ctx_t evalCtx;
        memset(&evalCtx, 0, sizeof(evalCtx));
        evalCtx.cd = &bestCD;
        evalCtx.chain = &chain;
        evalCtx.is_adhoc = isAdhoc;
        evalCtx.cms_sig_valid = cmsSigValid;
        evalCtx.cert_chain_valid = certChainValid;
        evalCtx.root_is_trusted = chain.root_is_apple_ca;
        evalCtx.entitlements_xml = entXml;
        evalCtx.entitlements_xml_len = entXmlLen;
        evalCtx.info_lookup = infoPlist ? bundleInfoLookup : NULL;
        evalCtx.info_user_ctx = (void *)infoPlist;

        kido_cs_status_t rstat = kido_cs_eval_requirement(reqBuf, &evalCtx);
        if (rstat == KIDO_CS_ERR_REQ_SYNTAX)
            status = errSecCSReqInvalid;
        else if (rstat == KIDO_CS_ERR_REQ_UNSUPPORTED)
            status = errSecCSReqUnsupported;
        else if (rstat != KIDO_CS_OK)
            status = errSecCSReqFailed;
    }

out:
    if (infoPlist)
        CFRelease(infoPlist);
    free(fileBuf);
fail_err:
    if (status != errSecSuccess && errors)
        *errors = CFErrorCreate(kCFAllocatorDefault, kCFErrorDomainOSStatus, status, NULL);
    return status;
}

OSStatus
SecStaticCodeCheckValidityWithErrors(
    SecStaticCodeRef staticCode,
    SecCSFlags flags,
    SecRequirementRef requirement,
    CFErrorRef *errors)
{
    return checkStaticCodeValidityInternal(staticCode, flags, requirement, NULL, errors);
}

OSStatus
SecStaticCodeCheckValidity(SecStaticCodeRef staticCode, SecCSFlags flags, SecRequirementRef requirement)
{
    return SecStaticCodeCheckValidityWithErrors(staticCode, flags, requirement, NULL);
}

/* --- Public SecCode (dynamic) API --- */

OSStatus
SecCodeCopySelf(SecCSFlags flags, SecCodeRef *selfOut)
{
    (void)flags;
    if (selfOut == NULL)
        return errSecCSObjectRequired;
    *selfOut = NULL;

    audit_token_t tok;
    memset(&tok, 0, sizeof(tok));
    mach_msg_type_number_t cnt = TASK_AUDIT_TOKEN_COUNT;
    bool haveTok = (task_info(mach_task_self(), TASK_AUDIT_TOKEN, (task_info_t)&tok, &cnt) == KERN_SUCCESS);

    char pathBuf[PROC_PIDPATHINFO_MAXSIZE];
    memset(pathBuf, 0, sizeof(pathBuf));

    if (haveTok) {
        if (proc_pidpath_audittoken(&tok, pathBuf, sizeof(pathBuf)) <= 0) {
            haveTok = false;
        }
    }
    if (!haveTok) {
        if (proc_pidpath(getpid(), pathBuf, sizeof(pathBuf)) <= 0)
            return errSecCSNoSuchCode;
    }

    SecCodeRef dyn = createDynamicCodeObject(pathBuf, getpid(), haveTok ? &tok : NULL);
    if (!dyn)
        return errSecCSStaticCodeNotFound;

    *selfOut = dyn;
    return errSecSuccess;
}

OSStatus
SecCodeCopyGuestWithAttributes(
    SecCodeRef host,
    CFDictionaryRef attributes,
    SecCSFlags flags,
    SecCodeRef *guestOut)
{
    (void)flags;
    if (guestOut == NULL)
        return errSecCSObjectRequired;
    *guestOut = NULL;

    /* Non-NULL hosts are not supported unless NULL (kernel root of trust). */
    if (host != NULL) {
        if (!asDynamicCode(host))
            return errSecCSInvalidObjectRef;
        return errSecCSNoSuchCode;
    }

    if (attributes == NULL || CFDictionaryGetCount(attributes) == 0)
        return errSecCSUnsupportedGuestAttributes;

    CFTypeRef auditVal = CFDictionaryGetValue(attributes, kSecGuestAttributeAudit);
    CFTypeRef pidVal = CFDictionaryGetValue(attributes, kSecGuestAttributePid);
    char pathBuf[PROC_PIDPATHINFO_MAXSIZE];
    memset(pathBuf, 0, sizeof(pathBuf));

    if (auditVal != NULL) {
        if (CFGetTypeID(auditVal) != CFDataGetTypeID() ||
            CFDataGetLength((CFDataRef)auditVal) != (CFIndex)sizeof(audit_token_t))
            return errSecCSInvalidAttributeValues;

        audit_token_t tok;
        memcpy(&tok, CFDataGetBytePtr((CFDataRef)auditVal), sizeof(tok));
        pid_t pid = (pid_t)tok.val[5];

        if (pidVal != NULL) {
            int32_t reqPid = 0;
            if (CFGetTypeID(pidVal) != CFNumberGetTypeID() ||
                !CFNumberGetValue((CFNumberRef)pidVal, kCFNumberSInt32Type, &reqPid) ||
                reqPid != pid)
                return errSecCSInvalidAttributeValues;
        }

        if (!verifyAuditTokenProcess(&tok, pathBuf, sizeof(pathBuf)))
            return errSecCSNoSuchCode;

        SecCodeRef dyn = createDynamicCodeObject(pathBuf, pid, &tok);
        if (!dyn)
            return errSecCSStaticCodeNotFound;
        *guestOut = dyn;
        return errSecSuccess;
    }

    if (pidVal != NULL) {
        int32_t pid = 0;
        if (CFGetTypeID(pidVal) != CFNumberGetTypeID() ||
            !CFNumberGetValue((CFNumberRef)pidVal, kCFNumberSInt32Type, &pid))
            return errSecCSInvalidAttributeValues;
        if (pid <= 0)
            return errSecCSNoSuchCode;
        if (proc_pidpath(pid, pathBuf, sizeof(pathBuf)) <= 0)
            return errSecCSNoSuchCode;

        SecCodeRef dyn = createDynamicCodeObject(pathBuf, (pid_t)pid, NULL);
        if (!dyn)
            return errSecCSStaticCodeNotFound;
        *guestOut = dyn;
        return errSecSuccess;
    }

    return errSecCSUnsupportedGuestAttributes;
}

OSStatus
SecCodeCopyStaticCode(SecCodeRef code, SecCSFlags flags, SecStaticCodeRef *staticCodeOut)
{
    (void)flags;
    if (staticCodeOut == NULL)
        return errSecCSObjectRequired;
    *staticCodeOut = NULL;

    const struct __PDSecCode *dyn = asDynamicCode(code);
    if (!dyn || !dyn->staticCode)
        return errSecCSInvalidObjectRef;

    *staticCodeOut = (SecStaticCodeRef)CFRetain(dyn->staticCode);
    return errSecSuccess;
}

OSStatus
SecCodeCopyPath(SecStaticCodeRef staticCode, SecCSFlags flags, CFURLRef *pathOut)
{
    (void)flags;
    if (pathOut == NULL)
        return errSecCSObjectRequired;
    *pathOut = NULL;

    const struct __PDSecStaticCode *sc = resolveStaticCode(staticCode);
    if (!sc || !sc->bundle)
        return errSecCSInvalidObjectRef;

    *pathOut = (CFURLRef)CFRetain(sc->bundle);
    return errSecSuccess;
}

OSStatus
SecCodeCheckValidityWithErrors(
    SecCodeRef code,
    SecCSFlags flags,
    SecRequirementRef requirement,
    CFErrorRef *errors)
{
    if (errors)
        *errors = NULL;

    const struct __PDSecCode *dyn = asDynamicCode(code);
    if (!dyn || !dyn->staticCode) {
        if (errors)
            *errors = CFErrorCreate(kCFAllocatorDefault, kCFErrorDomainOSStatus, errSecCSInvalidObjectRef, NULL);
        return errSecCSInvalidObjectRef;
    }

    /* Re-verify dynamic process identity against its captured audit token or PID to resist PID/binary swap. */
    char livePath[PROC_PIDPATHINFO_MAXSIZE];
    memset(livePath, 0, sizeof(livePath));
    uint8_t kernelCdhash[KIDO_CS_CDHASH_LEN];
    const uint8_t *expectedCdhash = NULL;

    if (dyn->hasAuditToken) {
        if (!verifyAuditTokenProcess(&dyn->auditToken, livePath, sizeof(livePath))) {
            if (errors)
                *errors = CFErrorCreate(kCFAllocatorDefault, kCFErrorDomainOSStatus, errSecCSGuestInvalid, NULL);
            return errSecCSGuestInvalid;
        }
        if (strcmp(livePath, dyn->execPath) != 0) {
            if (errors)
                *errors = CFErrorCreate(kCFAllocatorDefault, kCFErrorDomainOSStatus, errSecCSStaticCodeChanged, NULL);
            return errSecCSStaticCodeChanged;
        }

        typedef int (*csops_at_fn)(pid_t, unsigned int, void *, size_t, audit_token_t *);
        csops_at_fn fn = (csops_at_fn)dlsym(RTLD_DEFAULT, "csops_audittoken");
        if (fn != NULL) {
            audit_token_t tokCopy = dyn->auditToken;
            memset(kernelCdhash, 0, sizeof(kernelCdhash));
            errno = 0;
            if (fn(dyn->pid, KIDO_CS_OPS_CDHASH, kernelCdhash, sizeof(kernelCdhash), &tokCopy) == 0) {
                expectedCdhash = kernelCdhash;
            } else if (errno == ESRCH) {
                if (errors)
                    *errors = CFErrorCreate(kCFAllocatorDefault, kCFErrorDomainOSStatus, errSecCSGuestInvalid, NULL);
                return errSecCSGuestInvalid;
            }
        }
    } else {
        if (dyn->pid <= 0 || proc_pidpath(dyn->pid, livePath, sizeof(livePath)) <= 0) {
            if (errors)
                *errors = CFErrorCreate(kCFAllocatorDefault, kCFErrorDomainOSStatus, errSecCSGuestInvalid, NULL);
            return errSecCSGuestInvalid;
        }
        if (strcmp(livePath, dyn->execPath) != 0) {
            if (errors)
                *errors = CFErrorCreate(kCFAllocatorDefault, kCFErrorDomainOSStatus, errSecCSStaticCodeChanged, NULL);
            return errSecCSStaticCodeChanged;
        }
    }

    return checkStaticCodeValidityInternal(dyn->staticCode, flags, requirement, expectedCdhash, errors);
}

OSStatus
SecCodeCheckValidity(SecCodeRef code, SecCSFlags flags, SecRequirementRef requirement)
{
    return SecCodeCheckValidityWithErrors(code, flags, requirement, NULL);
}

/* --- Signing information extraction --- */

OSStatus
SecCodeCopySigningInformation(SecStaticCodeRef code, SecCSFlags flags, CFDictionaryRef *information)
{
    const struct __PDSecStaticCode *c = resolveStaticCode(code);
    if (c == NULL || information == NULL)
        return errSecParam;
    *information = NULL;

    CFMutableDictionaryRef info = CFDictionaryCreateMutable(
        kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    if (!info)
        return errSecAllocate;

    CFDictionarySetValue(info, kSecCodeInfoMainExecutable, c->executable);
    CFDictionarySetValue(info, kSecCodeInfoSource, CFSTR("embedded"));
    CFDictionarySetValue(info, kSecCodeInfoFormat, CFSTR("Mach-O thin"));

    CFDictionaryRef plist = copyBundleInfoPlist(c);
    if (plist) {
        CFDictionarySetValue(info, kSecCodeInfoPList, plist);
        CFRelease(plist);
    }

    size_t fileLen = 0;
    uint8_t *fileBuf = readFileBounded(c->executable, &fileLen);
    if (!fileBuf) {
        CFRelease(info);
        return errSecCSSignatureNotVerifiable;
    }
    if (fileBuf) {
        const uint8_t *slice = NULL;
        size_t sliceLen = 0;
        const uint8_t *sig = NULL;
        size_t sigLen = 0;
        if (kido_cs_find_macho_signature(fileBuf, fileLen, nativeCpuType(),
                                         &slice, &sliceLen, &sig, &sigLen) == KIDO_CS_OK) {
            kido_cs_cd_t bestCD, slot0CD;
            if (kido_cs_parse_code_directories(sig, sigLen, ccHashCallback, &bestCD, &slot0CD) == KIDO_CS_OK) {
                int32_t csFlags = (int32_t)bestCD.flags;
                CFNumberRef flagsNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &csFlags);
                if (flagsNum) {
                    CFDictionarySetValue(info, kSecCodeInfoFlags, flagsNum);
                    CFRelease(flagsNum);
                }

                int32_t alg = (int32_t)bestCD.hash_type;
                CFNumberRef algNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &alg);
                if (algNum) {
                    CFDictionarySetValue(info, kSecCodeInfoDigestAlgorithm, algNum);
                    CFRelease(algNum);
                }

                if (bestCD.identifier[0] != '\0') {
                    CFStringRef ident = CFStringCreateWithCString(
                        kCFAllocatorDefault, bestCD.identifier, kCFStringEncodingUTF8);
                    if (ident) {
                        CFDictionarySetValue(info, kSecCodeInfoIdentifier, ident);
                        CFRelease(ident);
                    }
                }

                if (bestCD.team_id[0] != '\0') {
                    CFStringRef team = CFStringCreateWithCString(
                        kCFAllocatorDefault, bestCD.team_id, kCFStringEncodingUTF8);
                    if (team) {
                        CFDictionarySetValue(info, kSecCodeInfoTeamIdentifier, team);
                        CFRelease(team);
                    }
                }

                CFDataRef uniqueData = CFDataCreate(
                    kCFAllocatorDefault, bestCD.cdhash, KIDO_CS_CDHASH_LEN);
                if (uniqueData) {
                    CFDictionarySetValue(info, kSecCodeInfoUnique, uniqueData);
                    CFRelease(uniqueData);
                }

                if ((flags & kSecCSSigningInformationFlag) && !(bestCD.flags & KIDO_CS_FLAG_ADHOC)) {
                    size_t wrapLen = 0;
                    const uint8_t *wrap = kido_cs_find_blob(sig, sigLen, KIDO_CS_SLOT_SIGNATURE, &wrapLen);
                    if (wrap && wrapLen > 8U &&
                        ((uint32_t)wrap[0] << 24 | (uint32_t)wrap[1] << 16 |
                         (uint32_t)wrap[2] << 8 | (uint32_t)wrap[3]) == KIDO_CS_MAGIC_BLOBWRAPPER) {
                        const uint8_t *cmsDer = wrap + 8U;
                        size_t cmsLen = wrapLen - 8U;
                        kido_cs_cert_chain_t chain;
                        if (kido_cs_parse_cms_certs(cmsDer, cmsLen, ccHashCallback, &chain) &&
                            chain.count > 0) {
                            CFMutableArrayRef certs = CFArrayCreateMutable(
                                kCFAllocatorDefault, (CFIndex)chain.count, &kCFTypeArrayCallBacks);
                            if (certs) {
                                bool leafOk = true;
                                for (size_t i = 0; i < chain.count; i++) {
                                    CFDataRef der = CFDataCreate(
                                        kCFAllocatorDefault, chain.certs[i].der,
                                        (CFIndex)chain.certs[i].der_len);
                                    SecCertificateRef cert = der ? SecCertificateCreateWithData(
                                        kCFAllocatorDefault, der) : NULL;
                                    if (der)
                                        CFRelease(der);
                                    if (cert == NULL) {
                                        if (i == 0) {
                                            // Do not shift an intermediate into index 0 if the leaf fails to parse.
                                            leafOk = false;
                                            break;
                                        }
                                        continue;
                                    }
                                    CFArrayAppendValue(certs, cert);
                                    CFRelease(cert);
                                }
                                if (leafOk && CFArrayGetCount(certs) > 0)
                                    CFDictionarySetValue(info, kSecCodeInfoCertificates, certs);
                                CFRelease(certs);
                            }
                        }
                        CFDataRef cmsData = CFDataCreate(
                            kCFAllocatorDefault, cmsDer, (CFIndex)cmsLen);
                        if (cmsData) {
                            CFDictionarySetValue(info, kSecCodeInfoCMS, cmsData);
                            CFRelease(cmsData);
                        }
                    }
                }
            }
        }
        free(fileBuf);
    }

    *information = info;
    return errSecSuccess;
}

/* --- Identity preferences and trust settings --- */

SecIdentityRef
SecIdentityCopyPreferred(CFStringRef name, CFArrayRef keyUsage, CFArrayRef validIssuers)
{
    (void)name;
    (void)keyUsage;
    (void)validIssuers;
    return NULL;
}

OSStatus
SecTrustSettingsCopyTrustSettings(SecCertificateRef certRef, SecTrustSettingsDomain domain, CFArrayRef *trustSettings)
{
    if (trustSettings)
        *trustSettings = NULL;
    if (certRef == NULL || trustSettings == NULL)
        return errSecParam;
    if (domain != kSecTrustSettingsDomainSystem)
        return errSecItemNotFound;

    *trustSettings = CFArrayCreate(kCFAllocatorDefault, NULL, 0, &kCFTypeArrayCallBacks);
    return errSecSuccess;
}

/* --- SecRequirement API --- */

OSStatus
SecRequirementCreateWithStringAndErrors(
    CFStringRef text,
    SecCSFlags flags,
    CFErrorRef *errors,
    SecRequirementRef *requirement)
{
    (void)flags;
    if (errors)
        *errors = NULL;
    if (text == NULL || requirement == NULL) {
        if (errors)
            *errors = CFErrorCreate(kCFAllocatorDefault, kCFErrorDomainOSStatus, errSecParam, NULL);
        return errSecParam;
    }
    *requirement = NULL;

    char reqBuf[KIDO_CS_MAX_REQ_LEN + 1U];
    if (!CFStringGetCString(text, reqBuf, (CFIndex)sizeof(reqBuf), kCFStringEncodingUTF8)) {
        if (errors)
            *errors = CFErrorCreate(kCFAllocatorDefault, kCFErrorDomainOSStatus, errSecCSReqInvalid, NULL);
        return errSecCSReqInvalid;
    }

    if (kido_cs_validate_requirement_syntax(reqBuf) != KIDO_CS_OK) {
        if (errors)
            *errors = CFErrorCreate(kCFAllocatorDefault, kCFErrorDomainOSStatus, errSecCSReqInvalid, NULL);
        return errSecCSReqInvalid;
    }

    ensureCodeSignClasses();
    struct __PDSecRequirement *req = (struct __PDSecRequirement *)_CFRuntimeCreateInstance(
        kCFAllocatorDefault,
        gRequirementTypeID,
        sizeof(struct __PDSecRequirement) - sizeof(CFRuntimeBase),
        NULL);
    if (!req)
        return errSecAllocate;

    req->text = CFStringCreateCopy(kCFAllocatorDefault, text);
    if (!req->text) {
        CFRelease(req);
        return errSecAllocate;
    }
    *requirement = (SecRequirementRef)req;
    return errSecSuccess;
}

OSStatus
SecRequirementCreateWithString(CFStringRef text, SecCSFlags flags, SecRequirementRef *requirement)
{
    return SecRequirementCreateWithStringAndErrors(text, flags, NULL, requirement);
}

OSStatus
SecRequirementCopyString(SecRequirementRef requirement, SecCSFlags flags, CFStringRef *text)
{
    (void)flags;
    const struct __PDSecRequirement *req = asRequirement(requirement);
    if (req == NULL || text == NULL)
        return errSecParam;
    *text = CFStringCreateCopy(kCFAllocatorDefault, req->text);
    return (*text != NULL) ? errSecSuccess : errSecAllocate;
}

OSStatus
SecCodeCopyDesignatedRequirement(SecStaticCodeRef code, SecCSFlags flags, SecRequirementRef *requirement)
{
    (void)flags;
    const struct __PDSecStaticCode *sc = resolveStaticCode(code);
    if (sc == NULL || requirement == NULL)
        return errSecParam;
    *requirement = NULL;

    size_t fileLen = 0;
    uint8_t *fileBuf = readFileBounded(sc->executable, &fileLen);
    if (!fileBuf)
        return errSecCSSignatureNotVerifiable;

    const uint8_t *slice = NULL;
    size_t sliceLen = 0;
    const uint8_t *sig = NULL;
    size_t sigLen = 0;
    kido_cs_status_t cst = kido_cs_find_macho_signature(
        fileBuf, fileLen, nativeCpuType(), &slice, &sliceLen, &sig, &sigLen);
    if (cst == KIDO_CS_ERR_UNSIGNED) {
        free(fileBuf);
        return errSecCSUnsigned;
    }
    if (cst != KIDO_CS_OK) {
        free(fileBuf);
        return errSecCSSignatureFailed;
    }

    kido_cs_cd_t bestCD, slot0CD;
    if (kido_cs_parse_code_directories(sig, sigLen, ccHashCallback, &bestCD, &slot0CD) != KIDO_CS_OK) {
        free(fileBuf);
        return errSecCSSignatureFailed;
    }

    char reqBuf[KIDO_CS_MAX_REQ_LEN + 1U];
    bool haveReq = false;

    /* Prefer embedded sealed CSSLOT_REQUIREMENTS designated requirement when present and valid. */
    kido_cs_slot_state_t reqSlot = kido_cs_verify_embedded_slot(
        sig, sigLen, &bestCD, KIDO_CS_SLOT_REQUIREMENTS, ccHashCallback);
    if (reqSlot == KIDO_CS_SLOT_SEALED_OK) {
        if (bestCD.cd == slot0CD.cd ||
            kido_cs_verify_embedded_slot(sig, sigLen, &slot0CD, KIDO_CS_SLOT_REQUIREMENTS, ccHashCallback) == KIDO_CS_SLOT_SEALED_OK) {
            haveReq = kido_cs_extract_embedded_designated_requirement(sig, sigLen, reqBuf, sizeof(reqBuf));
        }
    }

    if (!haveReq) {
        bool isAdhoc = (bestCD.flags & KIDO_CS_FLAG_ADHOC) != 0;
        kido_cs_cert_chain_t chain;
        memset(&chain, 0, sizeof(chain));
        const kido_cs_cert_chain_t *chainPtr = NULL;

        if (!isAdhoc) {
            size_t wrapLen = 0;
            const uint8_t *wrap = kido_cs_find_blob(sig, sigLen, KIDO_CS_SLOT_SIGNATURE, &wrapLen);
            if (wrap && wrapLen > 8U &&
                ((uint32_t)wrap[0] << 24 | (uint32_t)wrap[1] << 16 |
                 (uint32_t)wrap[2] << 8 | (uint32_t)wrap[3]) == KIDO_CS_MAGIC_BLOBWRAPPER) {
                if (kido_cs_parse_cms_certs(wrap + 8U, wrapLen - 8U, ccHashCallback, &chain))
                    chainPtr = &chain;
            }
        }

        haveReq = kido_cs_format_designated_requirement(
            &bestCD, chainPtr, isAdhoc, reqBuf, sizeof(reqBuf));
    }

    free(fileBuf);
    if (!haveReq)
        return errSecCSSignatureFailed;

    CFStringRef text = CFStringCreateWithCString(kCFAllocatorDefault, reqBuf, kCFStringEncodingUTF8);
    if (!text)
        return errSecAllocate;
    OSStatus status = SecRequirementCreateWithString(text, kSecCSDefaultFlags, requirement);
    CFRelease(text);
    return status;
}

/* --- Trusted applications (macOS keychain ACL placeholder type) --- */

static CFTypeID trustedApplicationTypeID;
static const CFRuntimeClass trustedApplicationClass = {
    0, "SecTrustedApplication", NULL, NULL, NULL, NULL, NULL, NULL, NULL
};

static void
registerTrustedApplication(void)
{
    trustedApplicationTypeID = _CFRuntimeRegisterClass(&trustedApplicationClass);
}

CFTypeID
SecTrustedApplicationGetTypeID(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{ registerTrustedApplication(); });
    return trustedApplicationTypeID;
}

OSStatus
SecTrustedApplicationCopyRequirement(CFTypeRef appRef, SecRequirementRef *requirement)
{
    (void)appRef;
    if (requirement)
        *requirement = NULL;
    return errSecUnimplemented;
}

OSStatus
SecRequirementsCopyString(CFTypeRef input, uint32_t flags, CFStringRef *text)
{
    (void)input;
    (void)flags;
    if (text)
        *text = NULL;
    return errSecUnimplemented;
}
