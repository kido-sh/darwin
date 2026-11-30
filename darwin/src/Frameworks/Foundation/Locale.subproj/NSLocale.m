/*
 * Copyright (C) 2026, PureDarwin Project.
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

#import <Foundation/NSLocale.h>
#import <Foundation/NSString.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSZone.h>
#include <CoreFoundation/CFLocale.h>
#include <CoreFoundation/ForFoundationOnly.h>
#include <dispatch/dispatch.h>

extern Boolean _CFIsObjC(CFTypeID typeID, void *obj);

NSLocaleKey const NSLocaleIdentifier = @"kCFLocaleIdentifierKey";
NSLocaleKey const NSLocaleLanguageCode = @"kCFLocaleLanguageCodeKey";
NSLocaleKey const NSLocaleCountryCode = @"kCFLocaleCountryCodeKey";
NSLocaleKey const NSLocaleDecimalSeparator = @"kCFLocaleDecimalSeparatorKey";
NSLocaleKey const NSLocaleGroupingSeparator = @"kCFLocaleGroupingSeparatorKey";

@interface NSPlaceholderLocale : NSLocale
@end

@implementation NSPlaceholderLocale
- (id)retain { return self; }
- (oneway void)release {}
- (id)autorelease { return self; }
- (NSUInteger)retainCount { return NSUIntegerMax; }
@end

/* Bridged onto CFLocale, so instances are CF objects. */
@implementation NSLocale

+ (instancetype)allocWithZone:(NSZone *)zone {
    static NSPlaceholderLocale *placeholder;
    static dispatch_once_t once;

    if (self != [NSLocale class])
        return [super allocWithZone:zone];
    dispatch_once(&once, ^{
        placeholder = NSAllocateObject([NSPlaceholderLocale class], 0, NULL);
    });
    return (id)placeholder;
}

+ (NSLocale *)currentLocale {
    CFLocaleRef loc = CFLocaleCopyCurrent();
    return loc != NULL ? (NSLocale *)CFAutorelease(loc) : nil;
}

+ (NSLocale *)autoupdatingCurrentLocale {
    return [self currentLocale];
}

+ (NSLocale *)systemLocale {
    return (NSLocale *)CFLocaleGetSystem();
}

+ (instancetype)localeWithLocaleIdentifier:(NSString *)ident {
    if (ident == nil) return nil;
    CFLocaleRef loc = CFLocaleCreate(kCFAllocatorDefault, (CFStringRef)ident);
    return loc != NULL ? (NSLocale *)CFAutorelease(loc) : nil;
}

+ (NSArray *)preferredLanguages {
    CFArrayRef langs = CFLocaleCopyPreferredLanguages();
    return langs != NULL ? (NSArray *)CFAutorelease(langs) : nil;
}

+ (NSString *)canonicalLocaleIdentifierFromString:(NSString *)string {
    if (string == nil) return nil;
    CFStringRef res = CFLocaleCreateCanonicalLocaleIdentifierFromString(kCFAllocatorDefault, (CFStringRef)string);
    return res != NULL ? (NSString *)CFAutorelease(res) : nil;
}

- (instancetype)initWithLocaleIdentifier:(NSString *)identifier {
    [self release];
    if (identifier == nil) return nil;
    return (id)CFLocaleCreate(kCFAllocatorDefault, (CFStringRef)identifier);
}

- (NSString *)localeIdentifier {
    return (NSString *)CFLocaleGetIdentifier((CFLocaleRef)self);
}

- (id)objectForKey:(NSLocaleKey)key {
    return (id)CFLocaleGetValue((CFLocaleRef)self, (CFStringRef)key);
}

- (NSString *)languageCode {
    return [self objectForKey:NSLocaleLanguageCode];
}

- (NSString *)countryCode {
    return [self objectForKey:NSLocaleCountryCode];
}

- (NSString *)decimalSeparator {
    return [self objectForKey:NSLocaleDecimalSeparator];
}

- (NSString *)groupingSeparator {
    return [self objectForKey:NSLocaleGroupingSeparator];
}

- (NSString *)displayNameForKey:(NSLocaleKey)key value:(id)value {
    if (key == nil || value == nil) return nil;
    CFStringRef res = CFLocaleCopyDisplayNameForPropertyValue((CFLocaleRef)self, (CFStringRef)key, (CFStringRef)value);
    return res != NULL ? (NSString *)CFAutorelease(res) : nil;
}

- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    if (_CFIsObjC(CFLocaleGetTypeID(), (void *)self))
        return [self retain];
    return (id)CFRetain((CFTypeRef)self);
}

- (id)retain {
    if (_CFIsObjC(CFLocaleGetTypeID(), (void *)self))
        return [super retain];
    CFRetain((CFTypeRef)self);
    return self;
}

- (oneway void)release {
    if (_CFIsObjC(CFLocaleGetTypeID(), (void *)self)) {
        [super release];
        return;
    }
    CFRelease((CFTypeRef)self);
}

- (NSUInteger)retainCount {
    if (_CFIsObjC(CFLocaleGetTypeID(), (void *)self))
        return [super retainCount];
    return (NSUInteger)CFGetRetainCount((CFTypeRef)self);
}

@end

#if DEPLOYMENT_RUNTIME_OBJC
__attribute__((constructor))
static void __NSCFLocaleBridgeInit(void) {
    _CFRuntimeBridgeClasses(CFLocaleGetTypeID(), "NSLocale");
}
#endif
