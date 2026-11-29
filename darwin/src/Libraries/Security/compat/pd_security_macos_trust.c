// pd_security_macos_trust.c - the macOS keychain's side of trust evaluation
// Copyright (c) 2026 The PureDarwin Project, SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause

// no keychains or stored trust settings, so these answer as an empty keychain and trust comes from the root store
#include <CoreFoundation/CoreFoundation.h>
#include <CoreFoundation/CFRuntime.h>
#include <Security/Security.h>
#include <Security/SecTask.h>
#include "../apple/OSX/libsecurity_codesigning/lib/CSCommon.h"
#include "../apple/OSX/libsecurity_codesigning/lib/SecCode.h"
#include "../apple/OSX/libsecurity_codesigning/lib/SecRequirement.h"
#include <mach/message.h>
#include <stdbool.h>

CFArrayRef SecItemCopyParentCertificates_osx(SecCertificateRef certificate, void *context)
{
    return NULL;
}

SecCertificateRef SecItemCopyStoredCertificate(SecCertificateRef certificate, void *context)
{
    return NULL;
}

// keychain change notifications invalidate trustd's caches, no keychain sends any
void SecTrustLegacySourcesListenForKeychainEvents(void)
{
}

// macOS 12's replacement for the index getters, which Go's crypto/x509 binds at launch
CFArrayRef SecTrustCopyCertificateChain(SecTrustRef trust)
{
    CFIndex count = SecTrustGetCertificateCount(trust);
    CFMutableArrayRef chain;

    if (count <= 0)
        return NULL;
    chain = CFArrayCreateMutable(kCFAllocatorDefault, count, &kCFTypeArrayCallBacks);
    for (CFIndex i = 0; chain != NULL && i < count; i++) {
        SecCertificateRef cert = SecTrustGetCertificateAtIndex(trust, i);
        if (cert != NULL)
            CFArrayAppendValue(chain, cert);
    }
    return chain;
}

OSStatus SecTrustSettingsCopyCertificatesForUserAdminDomains(CFArrayRef *certArray)
{
    if (certArray)
        *certArray = NULL;
    return errSecNoTrustSettings;
}

OSStatus SecTrustSettingsCopyTrustSettings_Cached(SecCertificateRef certRef, uint32_t domain, CFArrayRef *trustSettings)
{
    if (trustSettings)
        *trustSettings = NULL;
    return errSecItemNotFound;
}

bool SecTrustSettingsUserAdminDomainsContain(SecCertificateRef certRef)
{
    return false;
}

/* Matches the leading layout of struct __SecTask in apple/sectask/SecTask.c. */
struct pd_sectask_prefix {
    CFRuntimeBase base;
    audit_token_t token;
};

/* Validate a SecTask against a code signing requirement via real SecCode evaluation. */
OSStatus SecTaskValidateForRequirement(void *task, CFStringRef requirement)
{
    if (task == NULL || requirement == NULL)
        return errSecParam;
    if (CFGetTypeID(task) != SecTaskGetTypeID())
        return errSecCSInvalidObjectRef;

    const struct pd_sectask_prefix *st = (const struct pd_sectask_prefix *)task;
    CFDataRef auditData = CFDataCreate(kCFAllocatorDefault, (const UInt8 *)&st->token, sizeof(audit_token_t));
    if (auditData == NULL)
        return errSecAllocate;

    CFMutableDictionaryRef attrs = CFDictionaryCreateMutable(
        kCFAllocatorDefault, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    if (attrs == NULL) {
        CFRelease(auditData);
        return errSecAllocate;
    }
    CFDictionarySetValue(attrs, kSecGuestAttributeAudit, auditData);
    CFRelease(auditData);

    SecCodeRef code = NULL;
    SecRequirementRef req = NULL;
    OSStatus status = SecCodeCopyGuestWithAttributes(NULL, attrs, kSecCSDefaultFlags, &code);
    CFRelease(attrs);

    if (status == errSecSuccess)
        status = SecRequirementCreateWithString(requirement, kSecCSDefaultFlags, &req);
    if (status == errSecSuccess)
        status = SecCodeCheckValidity(code, kSecCSDefaultFlags, req);

    if (req)
        CFRelease(req);
    if (code)
        CFRelease(code);
    return status;
}

// PowerLog records energy events, which nothing collects here
void SecPLLogRegisteredEvent(CFStringRef eventName, CFDictionaryRef eventDictionary)
{
}
