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
#include <openssl/bio.h>
#include <openssl/cms.h>
#include <openssl/evp.h>
#include <openssl/x509.h>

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
    fd = open(p, O_RDONLY);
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
    fd = open(p, O_RDONLY);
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
verifyCMSDetachedAndChain(
    const uint8_t *cmsDer,
    size_t cmsLen,
    const uint8_t *slot0CD,
    size_t slot0CDLen,
    const kido_cs_cert_chain_t *chain,
    bool *outChainValid)
{
    if (outChainValid)
        *outChainValid = false;
    if (!cmsDer || cmsLen == 0 || !slot0CD || slot0CDLen == 0 || !chain || chain->count == 0)
        return false;

    const unsigned char *p = cmsDer;
    CMS_ContentInfo *cms = d2i_CMS_ContentInfo(NULL, &p, (long)cmsLen);
    if (!cms)
        return false;

    BIO *contentBio = BIO_new_mem_buf((const void *)slot0CD, (int)slot0CDLen);
    if (!contentBio) {
        CMS_ContentInfo_free(cms);
        return false;
    }

    /* Cryptographically verify CMS SignedData signature over slot 0 CodeDirectory. */
    int ok = CMS_verify(cms, NULL, NULL, contentBio, NULL,
                        CMS_NO_SIGNER_CERT_VERIFY | CMS_BINARY);
    BIO_free(contentBio);
    if (ok != 1) {
        CMS_ContentInfo_free(cms);
        return false;
    }

    /* Confirm the actual CMS signer certificate matches ordered leaf chain->certs[0]. */
    bool signerMatchesLeaf = false;
    STACK_OF(X509) *signers = CMS_get0_signers(cms);
    if (signers && sk_X509_num(signers) > 0) {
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
        sk_X509_free(signers);
    }
    CMS_ContentInfo_free(cms);

    if (!signerMatchesLeaf)
        return false;

    /* Cryptographically verify every signature link cert[i] <- cert[i+1] in the chain. */
    X509 *x509s[KIDO_CS_MAX_CERTS];
    memset(x509s, 0, sizeof(x509s));
    bool chainOk = true;

    for (size_t i = 0; i < chain->count; i++) {
        const unsigned char *cp = chain->certs[i].der;
        x509s[i] = d2i_X509(NULL, &cp, (long)chain->certs[i].der_len);
        if (!x509s[i]) {
            chainOk = false;
            break;
        }
    }

    for (size_t i = 0; chainOk && i + 1U < chain->count; i++) {
        EVP_PKEY *issuerKey = X509_get0_pubkey(x509s[i + 1U]);
        if (!issuerKey || X509_verify(x509s[i], issuerKey) != 1) {
            chainOk = false;
        }
    }

    /* Self-issued root must also verify its own signature. */
    if (chainOk && chain->certs[chain->count - 1U].is_self_issued) {
        EVP_PKEY *rootKey = X509_get0_pubkey(x509s[chain->count - 1U]);
        if (!rootKey || X509_verify(x509s[chain->count - 1U], rootKey) != 1) {
            chainOk = false;
        }
    }

    for (size_t i = 0; i < chain->count; i++) {
        if (x509s[i])
            X509_free(x509s[i]);
    }

    if (outChainValid)
        *outChainValid = chainOk;
    return true;
}

/* --- Special slots and bundle Info.plist helpers --- */

static bool
checkSpecialSlot(
    const struct __PDSecStaticCode *code,
    const kido_cs_cd_t *cd,
    uint32_t slot,
    CFStringRef relative)
{
    static const uint8_t zero[KIDO_CS_SHA256_LEN];
    uint8_t actual[KIDO_CS_SHA256_LEN];

    if (slot == 0 || slot > cd->n_special)
        return true;
    size_t off = (size_t)cd->hash_offset - (size_t)slot * (size_t)cd->hash_size;
    const uint8_t *expected = cd->cd + off;
    if (memcmp(expected, zero, cd->hash_size) == 0)
        return true;

    CFURLRef url = CFURLCreateCopyAppendingPathComponent(kCFAllocatorDefault, code->bundle, relative, false);
    if (!url)
        return false;
    uint8_t htype = (cd->hash_type == KIDO_CS_HASHTYPE_SHA1)
                        ? KIDO_CS_HASHTYPE_SHA1
                        : KIDO_CS_HASHTYPE_SHA256;
    bool ok = hashFileURL(htype, url, actual) && memcmp(actual, expected, cd->hash_size) == 0;
    CFRelease(url);
    return ok;
}

static bool
checkEmbeddedSpecialSlot(
    const uint8_t *sig,
    size_t sigLen,
    const kido_cs_cd_t *cd,
    uint32_t slot)
{
    static const uint8_t zero[KIDO_CS_SHA256_LEN];
    uint8_t actual[KIDO_CS_SHA256_LEN];

    if (slot == 0 || slot > cd->n_special)
        return true;
    size_t off = (size_t)cd->hash_offset - (size_t)slot * (size_t)cd->hash_size;
    const uint8_t *expected = cd->cd + off;
    if (memcmp(expected, zero, cd->hash_size) == 0)
        return true;

    size_t blobLen = 0;
    const uint8_t *blob = kido_cs_find_blob(sig, sigLen, slot, &blobLen);
    if (!blob)
        return false;
    uint8_t htype = (cd->hash_type == KIDO_CS_HASHTYPE_SHA1)
                        ? KIDO_CS_HASHTYPE_SHA1
                        : KIDO_CS_HASHTYPE_SHA256;
    ccHashCallback(htype, blob, blobLen, actual);
    return memcmp(actual, expected, cd->hash_size) == 0;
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

OSStatus
SecStaticCodeCheckValidityWithErrors(
    SecStaticCodeRef staticCode,
    SecCSFlags flags,
    SecRequirementRef requirement,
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

    if (kido_cs_verify_code_pages(slice, sliceLen, &bestCD, ccHashCallback) != KIDO_CS_OK) {
        status = errSecCSSignatureFailed;
        goto out;
    }
    if (bestCD.cd != slot0CD.cd &&
        kido_cs_verify_code_pages(slice, sliceLen, &slot0CD, ccHashCallback) != KIDO_CS_OK) {
        status = errSecCSSignatureFailed;
        goto out;
    }

    /* Verify sealed internal blobs (requirements slot 2, entitlements slot 5). */
    if (!checkEmbeddedSpecialSlot(sig, sigLen, &bestCD, KIDO_CS_SLOT_REQUIREMENTS) ||
        !checkEmbeddedSpecialSlot(sig, sigLen, &bestCD, KIDO_CS_SLOT_ENTITLEMENTS)) {
        status = errSecCSSignatureFailed;
        goto out;
    }

    /* Verify bundle Info.plist (slot 1) and CodeResources (slot 3). */
    if (!CFEqual(code->bundle, code->executable) && !(flags & kSecCSDoNotValidateResFlag)) {
        if (!checkSpecialSlot(code, &bestCD, 1U, CFSTR("Contents/Info.plist")) ||
            !checkSpecialSlot(code, &bestCD, 3U, CFSTR("Contents/_CodeSignature/CodeResources"))) {
            status = errSecCSBadResource;
            goto out;
        }
    }

    bool isAdhoc = (bestCD.flags & KIDO_CS_FLAG_ADHOC) != 0;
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
                !verifyCMSDetachedAndChain(cmsDer, cmsLen, slot0CD.cd, slot0CD.cd_len,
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

    if (reqObj != NULL) {
        char reqBuf[KIDO_CS_MAX_REQ_LEN + 1U];
        if (!CFStringGetCString(reqObj->text, reqBuf, (CFIndex)sizeof(reqBuf), kCFStringEncodingUTF8)) {
            status = errSecCSReqInvalid;
            goto out;
        }

        const char *entXml = NULL;
        size_t entXmlLen = 0;
        size_t entBlobLen = 0;
        const uint8_t *entBlob = kido_cs_find_blob(sig, sigLen, KIDO_CS_SLOT_ENTITLEMENTS, &entBlobLen);
        if (entBlob && entBlobLen > 8U &&
            ((uint32_t)entBlob[0] << 24 | (uint32_t)entBlob[1] << 16 |
             (uint32_t)entBlob[2] << 8 | (uint32_t)entBlob[3]) == KIDO_CS_MAGIC_ENTITLEMENTS) {
            entXml = (const char *)(entBlob + 8U);
            entXmlLen = entBlobLen - 8U;
        }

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

    /* Re-verify dynamic process identity against its captured audit token to resist PID/binary swap. */
    if (dyn->hasAuditToken) {
        char livePath[PROC_PIDPATHINFO_MAXSIZE];
        memset(livePath, 0, sizeof(livePath));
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
    }

    return SecStaticCodeCheckValidityWithErrors(dyn->staticCode, flags, requirement, errors);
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
                                for (size_t i = 0; i < chain.count; i++) {
                                    CFDataRef der = CFDataCreate(
                                        kCFAllocatorDefault, chain.certs[i].der,
                                        (CFIndex)chain.certs[i].der_len);
                                    if (der) {
                                        SecCertificateRef cert = SecCertificateCreateWithData(
                                            kCFAllocatorDefault, der);
                                        if (cert) {
                                            CFArrayAppendValue(certs, cert);
                                            CFRelease(cert);
                                        }
                                        CFRelease(der);
                                    }
                                }
                                if (CFArrayGetCount(certs) > 0)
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
    CFDictionaryRef info = NULL;
    CFStringRef identifier, team, text;
    OSStatus status;

    if (requirement == NULL)
        return errSecParam;
    *requirement = NULL;

    status = SecCodeCopySigningInformation(code, flags, &info);
    if (status != errSecSuccess)
        return status;

    identifier = (CFStringRef)CFDictionaryGetValue(info, kSecCodeInfoIdentifier);
    if (identifier == NULL) {
        CFRelease(info);
        return errSecCSUnsigned;
    }

    team = (CFStringRef)CFDictionaryGetValue(info, kSecCodeInfoTeamIdentifier);
    if (team != NULL && CFStringGetLength(team) > 0) {
        text = CFStringCreateWithFormat(
            kCFAllocatorDefault, NULL,
            CFSTR("identifier \"%@\" and anchor apple generic and certificate leaf[subject.OU] = \"%@\""),
            identifier, team);
    } else {
        text = CFStringCreateWithFormat(kCFAllocatorDefault, NULL, CFSTR("identifier \"%@\""), identifier);
    }
    CFRelease(info);
    if (!text)
        return errSecAllocate;

    status = SecRequirementCreateWithString(text, kSecCSDefaultFlags, requirement);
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
