/*
 * Copyright (C) 2026, PureDarwin Project.
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

#import <Foundation/NSKeyValueObserving.h>
#import <Foundation/NSKeyValueCoding.h>
#import <Foundation/NSString.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSIndexSet.h>
#import <Foundation/NSDictionary.h>
#if __has_include(<Foundation/NSNumber.h>)
#import <Foundation/NSNumber.h>
#else
#import <Foundation/NSValue.h>
#endif
#import <Foundation/NSNull.h>
#import <Foundation/NSSet.h>
#import <Foundation/NSGeometry.h>
#import <Foundation/NSRange.h>
#import <Foundation/NSAffineTransform.h>
#import <Foundation/NSObjCRuntime.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <ctype.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

NSKeyValueChangeKey const NSKeyValueChangeKindKey = @"kind";
NSKeyValueChangeKey const NSKeyValueChangeNewKey = @"new";
NSKeyValueChangeKey const NSKeyValueChangeOldKey = @"old";
NSKeyValueChangeKey const NSKeyValueChangeIndexesKey = @"indexes";
NSKeyValueChangeKey const NSKeyValueChangeNotificationIsPriorKey = @"notificationIsPrior";

enum {
    kKvoInitCap      = 16,
    kKvoNameBufLen   = 256,
    kKvoTypeBufLen   = 128,
    kKvoPrefixLen    = 15, /* strlen("NSKVONotifying_") */
};

static const char kKvoClassPrefix[] = "NSKVONotifying_";

/* --- Recursive KVO mutex --- */

static pthread_mutex_t gKvoMutex;
static pthread_once_t gKvoMutexOnce = PTHREAD_ONCE_INIT;

static void kvoInitMutex(void) {
    pthread_mutexattr_t attr;
    pthread_mutexattr_init(&attr);
    pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&gKvoMutex, &attr);
    pthread_mutexattr_destroy(&attr);
}

static inline void kvoLock(void) {
    pthread_once(&gKvoMutexOnce, kvoInitMutex);
    pthread_mutex_lock(&gKvoMutex);
}

static inline void kvoUnlock(void) {
    pthread_mutex_unlock(&gKvoMutex);
}

/* --- Dynamic KVO subclass and swizzled setter registry --- */

typedef struct {
    SEL setter;
    NSString *key;
} kvo_setter_entry_t;

typedef struct {
    Class origClass;
    Class kvoClass;
    kvo_setter_entry_t *setters;
    size_t setterCount;
    size_t setterCap;
} kvo_class_record_t;

typedef struct {
    void *object;
    NSMutableArray *list;
} kvo_obj_entry_t;

static kvo_class_record_t *gKvoClasses = NULL;
static size_t gKvoClassCount = 0;
static size_t gKvoClassCap = 0;

static kvo_obj_entry_t *gKvoObjects = NULL;
static size_t gKvoObjectCount = 0;
static size_t gKvoObjectCap = 0;

static kvo_class_record_t *kvoFindRecordByOrigLocked(Class origClass) {
    for (size_t i = 0; i < gKvoClassCount; i++) {
        if (gKvoClasses[i].origClass == origClass) {
            return &gKvoClasses[i];
        }
    }
    return NULL;
}

static kvo_class_record_t *kvoFindRecordByKvoLocked(Class kvoClass) {
    for (size_t i = 0; i < gKvoClassCount; i++) {
        if (gKvoClasses[i].kvoClass == kvoClass) {
            return &gKvoClasses[i];
        }
    }
    return NULL;
}

static Class kvoLookupOriginalClass(Class cls) {
    Class orig = Nil;
    kvoLock();
    kvo_class_record_t *rec = kvoFindRecordByKvoLocked(cls);
    if (rec != NULL) {
        orig = rec->origClass;
    }
    kvoUnlock();
    return orig;
}

static BOOL kvoRecordHasSetterLocked(const kvo_class_record_t *rec, SEL setter) {
    for (size_t i = 0; i < rec->setterCount; i++) {
        if (rec->setters[i].setter == setter) {
            return YES;
        }
    }
    return NO;
}

static BOOL kvoRecordAddSetterLocked(kvo_class_record_t *rec, SEL setter, NSString *key) {
    if (kvoRecordHasSetterLocked(rec, setter)) {
        return NO;
    }
    if (rec->setterCount == rec->setterCap) {
        size_t newCap = rec->setterCap ? (rec->setterCap * 2) : kKvoInitCap;
        kvo_setter_entry_t *grown = (kvo_setter_entry_t *)realloc(
            rec->setters, newCap * sizeof(kvo_setter_entry_t));
        if (grown == NULL) {
            return NO;
        }
        rec->setters = grown;
        rec->setterCap = newCap;
    }
    rec->setters[rec->setterCount].setter = setter;
    rec->setters[rec->setterCount].key = [key copy];
    rec->setterCount++;
    return YES;
}

static NSString *kvoCopyKeyForSetter(Class cls, SEL setter) {
    NSString *result = nil;
    kvoLock();
    kvo_class_record_t *rec = kvoFindRecordByKvoLocked(cls);
    if (rec != NULL) {
        for (size_t i = 0; i < rec->setterCount; i++) {
            if (rec->setters[i].setter == setter) {
                result = [rec->setters[i].key retain];
                break;
            }
        }
    }
    kvoUnlock();
    if (result != nil) {
        return result;
    }

    const char *raw = sel_getName(setter);
    if (raw == NULL || strncmp(raw, "set", 3) != 0) {
        return nil;
    }
    size_t len = strlen(raw);
    if (len < 5 || raw[len - 1] != ':') {
        return nil;
    }
    size_t keyLen = len - 4;
    char stackBuf[kKvoNameBufLen];
    char *buf = (keyLen + 1 <= sizeof(stackBuf)) ? stackBuf : (char *)malloc(keyLen + 1);
    if (buf == NULL) {
        return nil;
    }
    buf[0] = (char)tolower((unsigned char)raw[3]);
    if (keyLen > 1) {
        memcpy(buf + 1, raw + 4, keyLen - 1);
    }
    buf[keyLen] = '\0';
    result = [[NSString alloc] initWithUTF8String:buf];
    if (buf != stackBuf) {
        free(buf);
    }
    return result;
}

BOOL _pdKVOClassHasSwizzledSetter(Class cls, SEL setter) {
    BOOL found = NO;
    kvoLock();
    kvo_class_record_t *rec = kvoFindRecordByKvoLocked(cls);
    if (rec != NULL) {
        found = kvoRecordHasSetterLocked(rec, setter);
    }
    kvoUnlock();
    return found;
}

/* --- Per-object observation side table --- */

static NSMutableArray *kvoObservationsForObjectLocked(id object, BOOL create) {
    void *ptr = (void *)object;
    for (size_t i = 0; i < gKvoObjectCount; i++) {
        if (gKvoObjects[i].object == ptr) {
            return gKvoObjects[i].list;
        }
    }
    if (!create) {
        return nil;
    }
    if (gKvoObjectCount == gKvoObjectCap) {
        size_t newCap = gKvoObjectCap ? (gKvoObjectCap * 2) : kKvoInitCap;
        kvo_obj_entry_t *grown = (kvo_obj_entry_t *)realloc(
            gKvoObjects, newCap * sizeof(kvo_obj_entry_t));
        if (grown == NULL) {
            return nil;
        }
        gKvoObjects = grown;
        gKvoObjectCap = newCap;
    }
    NSMutableArray *list = [[NSMutableArray alloc] init];
    gKvoObjects[gKvoObjectCount].object = ptr;
    gKvoObjects[gKvoObjectCount].list = list;
    gKvoObjectCount++;
    return list;
}

static NSMutableArray *kvoDetachObjectListLocked(id object) {
    void *ptr = (void *)object;
    for (size_t i = 0; i < gKvoObjectCount; i++) {
        if (gKvoObjects[i].object == ptr) {
            NSMutableArray *list = gKvoObjects[i].list;
            gKvoObjectCount--;
            if (i < gKvoObjectCount) {
                gKvoObjects[i] = gKvoObjects[gKvoObjectCount];
            }
            return list; /* transfers +1 ownership */
        }
    }
    return nil;
}

/* --- Nested key-path bridge and observation entry --- */

@class NSKVOObservation;

@interface NSKVOPathBridge : NSObject {
@public
    __unsafe_unretained id _rootObject;
    __unsafe_unretained NSObject *_observer;
    NSString *_fullKeyPath;
    NSString *_tailKeyPath;
    NSKeyValueObservingOptions _options;
    void *_context;
    __unsafe_unretained id _target;
    BOOL _attached;
}
- (void)attachToTarget:(id)target;
- (void)detach;
@end

@implementation NSKVOPathBridge

- (void)attachToTarget:(id)target {
    if (_attached && _target == target) {
        return;
    }
    [self detach];
    if (target != nil) {
        _target = target;
        _attached = YES;
        NSKeyValueObservingOptions forwardOpts = _options & ~NSKeyValueObservingOptionInitial;
        [_target addObserver:self forKeyPath:_tailKeyPath options:forwardOpts context:NULL];
    }
}

- (void)detach {
    if (_attached && _target != nil) {
        id oldTarget = _target;
        _target = nil;
        _attached = NO;
        [oldTarget removeObserver:self forKeyPath:_tailKeyPath context:NULL];
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    (void)keyPath;
    (void)object;
    (void)context;
    [_observer observeValueForKeyPath:_fullKeyPath ofObject:_rootObject change:change context:_context];
}

- (void)dealloc {
    [self detach];
    [_fullKeyPath release];
    [_tailKeyPath release];
    [super dealloc];
}

@end

@interface NSKVOObservation : NSObject {
@public
    __unsafe_unretained NSObject *_observer;
    NSString *_keyPath;
    NSString *_headKey;
    NSString *_tailKeyPath;
    NSKeyValueObservingOptions _options;
    void *_context;
    id _priorValue;
    BOOL _hasPriorValue;
    NSKVOPathBridge *_bridge;
}
@end

@implementation NSKVOObservation

- (void)dealloc {
    [_bridge detach];
    [_bridge release];
    [_keyPath release];
    [_headKey release];
    [_tailKeyPath release];
    [_priorValue release];
    [super dealloc];
}

@end

/* --- Dynamic KVO class overrides and typed setter trampolines --- */

static Class kvo_class(id self, SEL _cmd) {
    (void)_cmd;
    Class cur = object_getClass(self);
    Class orig = kvoLookupOriginalClass(cur);
    return orig != Nil ? orig : class_getSuperclass(cur);
}

static BOOL kvo_isKVOA(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    return YES;
}

static void kvo_dealloc(id self, SEL _cmd) {
    Class cur = object_getClass(self);
    Class orig = Nil;
    NSMutableArray *removed = nil;

    kvoLock();
    kvo_class_record_t *rec = kvoFindRecordByKvoLocked(cur);
    if (rec != NULL) {
        orig = rec->origClass;
    }
    removed = kvoDetachObjectListLocked(self);
    kvoUnlock();

    if (removed != nil) {
        NSUInteger n = [removed count];
        for (NSUInteger i = 0; i < n; i++) {
            NSKVOObservation *entry = [removed objectAtIndex:i];
            [entry->_bridge detach];
        }
        [removed release];
    }

    if (orig != Nil) {
        object_setClass(self, orig);
    } else {
        orig = class_getSuperclass(cur);
    }
    struct objc_super sup = { self, orig };
    ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, _cmd);
}

#define KVO_DEFINE_SETTER(NAME, TYPE)                                                \
static void NAME(id self, SEL _cmd, TYPE value) {                                    \
    Class cur = object_getClass(self);                                               \
    Class orig = kvoLookupOriginalClass(cur);                                        \
    if (orig == Nil) {                                                               \
        orig = class_getSuperclass(cur);                                             \
    }                                                                                \
    NSString *key = kvoCopyKeyForSetter(cur, _cmd);                                  \
    [self retain];                                                                   \
    if (key != nil) {                                                                \
        [self willChangeValueForKey:key];                                            \
    }                                                                                \
    struct objc_super sup = { self, orig };                                          \
    ((void (*)(struct objc_super *, SEL, TYPE))objc_msgSendSuper)(&sup, _cmd, value);\
    if (key != nil) {                                                                \
        [self didChangeValueForKey:key];                                             \
        [key release];                                                               \
    }                                                                                \
    [self release];                                                                  \
}

KVO_DEFINE_SETTER(kvo_set_id, id)
KVO_DEFINE_SETTER(kvo_set_bool, bool)
KVO_DEFINE_SETTER(kvo_set_char, char)
KVO_DEFINE_SETTER(kvo_set_uchar, unsigned char)
KVO_DEFINE_SETTER(kvo_set_short, short)
KVO_DEFINE_SETTER(kvo_set_ushort, unsigned short)
KVO_DEFINE_SETTER(kvo_set_int, int)
KVO_DEFINE_SETTER(kvo_set_uint, unsigned int)
KVO_DEFINE_SETTER(kvo_set_long, long)
KVO_DEFINE_SETTER(kvo_set_ulong, unsigned long)
KVO_DEFINE_SETTER(kvo_set_llong, long long)
KVO_DEFINE_SETTER(kvo_set_ullong, unsigned long long)
KVO_DEFINE_SETTER(kvo_set_float, float)
KVO_DEFINE_SETTER(kvo_set_double, double)
KVO_DEFINE_SETTER(kvo_set_ptr, void *)
KVO_DEFINE_SETTER(kvo_set_point, NSPoint)
KVO_DEFINE_SETTER(kvo_set_size, NSSize)
KVO_DEFINE_SETTER(kvo_set_rect, NSRect)
KVO_DEFINE_SETTER(kvo_set_range, NSRange)
KVO_DEFINE_SETTER(kvo_set_affine, NSAffineTransformStruct)

#undef KVO_DEFINE_SETTER

static IMP kvoTrampolineForEncoding(const char *enc) {
    if (enc == NULL) {
        return NULL;
    }
    while (*enc == 'r' || *enc == 'n' || *enc == 'N' ||
           *enc == 'o' || *enc == 'O' || *enc == 'R' || *enc == 'V') {
        enc++;
    }
    switch (enc[0]) {
        case '@':
        case '#': return (IMP)kvo_set_id;
        case 'B': return (IMP)kvo_set_bool;
        case 'c': return (IMP)kvo_set_char;
        case 'C': return (IMP)kvo_set_uchar;
        case 's': return (IMP)kvo_set_short;
        case 'S': return (IMP)kvo_set_ushort;
        case 'i': return (IMP)kvo_set_int;
        case 'I': return (IMP)kvo_set_uint;
        case 'l': return (IMP)kvo_set_long;
        case 'L': return (IMP)kvo_set_ulong;
        case 'q': return (IMP)kvo_set_llong;
        case 'Q': return (IMP)kvo_set_ullong;
        case 'f': return (IMP)kvo_set_float;
        case 'd': return (IMP)kvo_set_double;
        case '^':
        case '*':
        case ':': return (IMP)kvo_set_ptr;
        case '{':
            if (strncmp(enc, "{CGPoint=", 9) == 0 || strncmp(enc, "{_NSPoint=", 10) == 0)
                return (IMP)kvo_set_point;
            if (strncmp(enc, "{CGSize=", 8) == 0 || strncmp(enc, "{_NSSize=", 9) == 0)
                return (IMP)kvo_set_size;
            if (strncmp(enc, "{CGRect=", 8) == 0 || strncmp(enc, "{_NSRect=", 9) == 0)
                return (IMP)kvo_set_rect;
            if (strncmp(enc, "{_NSRange=", 10) == 0)
                return (IMP)kvo_set_range;
            if (strncmp(enc, "{CGAffineTransform=", 19) == 0 ||
                strncmp(enc, "{_NSAffineTransformStruct=", 26) == 0)
                return (IMP)kvo_set_affine;
            return NULL;
        default:
            return NULL;
    }
}

static SEL kvoSetterSelectorForKey(NSString *key) {
    const char *raw = [key UTF8String];
    if (raw == NULL || raw[0] == '\0') {
        return NULL;
    }
    size_t len = strlen(raw);
    char stackBuf[kKvoNameBufLen];
    char *buf = (len + 6 <= sizeof(stackBuf)) ? stackBuf : (char *)malloc(len + 6);
    if (buf == NULL) {
        return NULL;
    }
    snprintf(buf, len + 6, "set%c%s:", toupper((unsigned char)raw[0]), raw + 1);
    SEL sel = sel_registerName(buf);
    if (buf != stackBuf) {
        free(buf);
    }
    return sel;
}

static kvo_class_record_t *kvoEnsureSubclassLocked(Class origClass) {
    kvo_class_record_t *rec = kvoFindRecordByOrigLocked(origClass);
    if (rec != NULL) {
        return rec;
    }
    const char *origName = class_getName(origClass);
    if (origName == NULL) {
        return NULL;
    }
    size_t nameLen = kKvoPrefixLen + strlen(origName) + 1;
    char stackName[kKvoNameBufLen];
    char *kvoName = (nameLen <= sizeof(stackName)) ? stackName : (char *)malloc(nameLen);
    if (kvoName == NULL) {
        return NULL;
    }
    snprintf(kvoName, nameLen, "%s%s", kKvoClassPrefix, origName);

    Class kvoClass = objc_lookUpClass(kvoName);
    if (kvoClass == Nil) {
        kvoClass = objc_allocateClassPair(origClass, kvoName, 0);
        if (kvoClass != Nil) {
            class_addMethod(kvoClass, @selector(class), (IMP)kvo_class, "#@:");
            class_addMethod(kvoClass, @selector(dealloc), (IMP)kvo_dealloc, "v@:");
            class_addMethod(kvoClass, sel_registerName("_isKVOA"), (IMP)kvo_isKVOA, "B@:");
            objc_registerClassPair(kvoClass);
        }
    }
    if (kvoName != stackName) {
        free(kvoName);
    }
    if (kvoClass == Nil) {
        return NULL;
    }

    if (gKvoClassCount == gKvoClassCap) {
        size_t newCap = gKvoClassCap ? (gKvoClassCap * 2) : kKvoInitCap;
        kvo_class_record_t *grown = (kvo_class_record_t *)realloc(
            gKvoClasses, newCap * sizeof(kvo_class_record_t));
        if (grown == NULL) {
            return NULL;
        }
        gKvoClasses = grown;
        gKvoClassCap = newCap;
    }
    rec = &gKvoClasses[gKvoClassCount++];
    memset(rec, 0, sizeof(*rec));
    rec->origClass = origClass;
    rec->kvoClass = kvoClass;
    return rec;
}

static void kvoInstallSetterForKey(Class origClass, Class kvoClass, NSString *key) {
    if (key == nil || [key length] == 0) {
        return;
    }
    if (![origClass automaticallyNotifiesObserversForKey:key]) {
        return;
    }
    SEL setter = kvoSetterSelectorForKey(key);
    if (setter == NULL) {
        return;
    }
    Method m = class_getInstanceMethod(origClass, setter);
    if (m == NULL || method_getNumberOfArguments(m) != 3) {
        return;
    }
    char argType[kKvoTypeBufLen];
    memset(argType, 0, sizeof(argType));
    method_getArgumentType(m, 2, argType, sizeof(argType));
    IMP trampoline = kvoTrampolineForEncoding(argType);
    if (trampoline == NULL) {
        return;
    }
    const char *types = method_getTypeEncoding(m);

    kvoLock();
    kvo_class_record_t *rec = kvoFindRecordByKvoLocked(kvoClass);
    if (rec != NULL && !kvoRecordHasSetterLocked(rec, setter)) {
        if (class_addMethod(kvoClass, setter, trampoline, types)) {
            kvoRecordAddSetterLocked(rec, setter, key);
        }
    }
    kvoUnlock();
}

static void kvoEnsureSwizzledForKey(id object, NSString *headKey) {
    if (object == nil || headKey == nil || [headKey length] == 0) {
        return;
    }

    Class curClass = object_getClass(object);
    if (curClass == Nil || class_isMetaClass(curClass)) {
        return;
    }

    Class origClass = Nil;
    Class kvoClass = Nil;
    kvoLock();
    kvo_class_record_t *existing = kvoFindRecordByKvoLocked(curClass);
    if (existing != NULL) {
        origClass = existing->origClass;
        kvoClass = existing->kvoClass;
    } else {
        origClass = curClass;
        kvo_class_record_t *rec = kvoEnsureSubclassLocked(origClass);
        if (rec != NULL) {
            kvoClass = rec->kvoClass;
        }
    }
    kvoUnlock();

    if (kvoClass == Nil || origClass == Nil) {
        return;
    }

    kvoInstallSetterForKey(origClass, kvoClass, headKey);

    NSSet *affecting = [origClass keyPathsForValuesAffectingValueForKey:headKey];
    if (affecting != nil) {
        NSArray *keys = [affecting allObjects];
        NSUInteger n = [keys count];
        for (NSUInteger i = 0; i < n; i++) {
            NSString *dep = [keys objectAtIndex:i];
            NSRange dot = [dep rangeOfString:@"."];
            NSString *depHead = (dot.location != NSNotFound) ? [dep substringToIndex:dot.location] : dep;
            kvoInstallSetterForKey(origClass, kvoClass, depHead);
        }
    }

    kvoLock();
    if (object_getClass(object) == origClass) {
        object_setClass(object, kvoClass);
    }
    kvoUnlock();
}

/* --- Dependent key table --- */

static NSMutableDictionary *dependentKeysByClass(void) {
    static NSMutableDictionary *shared = nil;

    if (shared == nil)
        shared = [[NSMutableDictionary alloc] init];
    return shared;
}

static BOOL observationMatches(id object, NSKVOObservation *entry, NSString *key) {
    if ([entry->_headKey isEqualToString:key])
        return YES;
    return [[[object class] keyPathsForValuesAffectingValueForKey:entry->_headKey] containsObject:key];
}

@implementation NSObject (NSKeyValueObserving)

+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
    if (key != nil && [key length] > 0) {
        const char *raw = [key UTF8String];
        if (raw != NULL && raw[0] != '\0') {
            char buf[kKvoNameBufLen];
            if (strlen(raw) + 34 < sizeof(buf)) {
                snprintf(buf, sizeof(buf), "automaticallyNotifiesObserversOf%c%s",
                         toupper((unsigned char)raw[0]), raw + 1);
                SEL sel = sel_getUid(buf);
                if (sel != NULL && [self respondsToSelector:sel]) {
                    return ((BOOL (*)(id, SEL))objc_msgSend)(self, sel);
                }
            }
        }
    }
    return YES;
}

+ (void)setKeys:(NSArray *)keys triggerChangeNotificationsForDependentKey:(NSString *)dependentKey {
    kvoLock();
    NSString *name = NSStringFromClass(self);
    NSMutableDictionary *table = [dependentKeysByClass() objectForKey:name];

    if (table == nil) {
        table = [NSMutableDictionary dictionary];
        [dependentKeysByClass() setObject:table forKey:name];
    }
    NSMutableSet *affecting = [table objectForKey:dependentKey];

    if (affecting == nil) {
        affecting = [NSMutableSet set];
        [table setObject:affecting forKey:dependentKey];
    }
    [affecting addObjectsFromArray:keys];
    kvoUnlock();
}

+ (NSSet *)keyPathsForValuesAffectingValueForKey:(NSString *)key {
    NSMutableSet *result = nil;

    kvoLock();
    for (Class c = self; c != Nil; c = class_getSuperclass(c)) {
        NSSet *keys = [[dependentKeysByClass() objectForKey:NSStringFromClass(c)] objectForKey:key];

        if (keys == nil)
            continue;
        if (result == nil)
            result = [NSMutableSet set];
        [result unionSet:keys];
    }
    kvoUnlock();

    if ([key length] > 0) {
        NSString *name = [NSString stringWithFormat:@"keyPathsForValuesAffecting%@%@",
                                   [[key substringToIndex:1] uppercaseString], [key substringFromIndex:1]];
        SEL selector = NSSelectorFromString(name);

        if ([self respondsToSelector:selector]) {
            NSSet *keys = ((NSSet *(*)(id, SEL))objc_msgSend)(self, selector);

            if (keys != nil) {
                if (result == nil)
                    result = [NSMutableSet set];
                [result unionSet:keys];
            }
        }
    }
    return result;
}

- (void)addObserver:(NSObject *)observer
         forKeyPath:(NSString *)keyPath
            options:(NSKeyValueObservingOptions)options
            context:(void *)context {
    if (observer == nil || keyPath == nil || [keyPath length] == 0) {
        return;
    }

    NSRange dot = [keyPath rangeOfString:@"."];
    NSString *headKey = (dot.location != NSNotFound) ? [keyPath substringToIndex:dot.location] : keyPath;
    NSString *tailKey = (dot.location != NSNotFound) ? [keyPath substringFromIndex:dot.location + 1] : nil;

    NSKVOObservation *entry = [[NSKVOObservation alloc] init];
    entry->_observer = observer;
    entry->_keyPath = [keyPath copy];
    entry->_headKey = [headKey copy];
    entry->_tailKeyPath = [tailKey copy];
    entry->_options = options;
    entry->_context = context;

    if (tailKey != nil && [tailKey length] > 0) {
        NSKVOPathBridge *bridge = [[NSKVOPathBridge alloc] init];
        bridge->_rootObject = self;
        bridge->_observer = observer;
        bridge->_fullKeyPath = [keyPath copy];
        bridge->_tailKeyPath = [tailKey copy];
        bridge->_options = options;
        bridge->_context = context;
        entry->_bridge = bridge;
    }

    kvoEnsureSwizzledForKey(self, headKey);

    kvoLock();
    NSMutableArray *list = kvoObservationsForObjectLocked(self, YES);
    [list addObject:entry];
    kvoUnlock();

    if (entry->_bridge != nil) {
        id child = [self valueForKey:headKey];
        [entry->_bridge attachToTarget:child];
    }
    [entry release];

    if (options & NSKeyValueObservingOptionInitial) {
        NSMutableDictionary *change = [NSMutableDictionary dictionary];

        [change setObject:[NSNumber numberWithUnsignedInteger:NSKeyValueChangeSetting]
                   forKey:NSKeyValueChangeKindKey];
        if (options & NSKeyValueObservingOptionNew) {
            id value = [self valueForKeyPath:keyPath];
            [change setObject:(value != nil ? value : (id)[NSNull null])
                       forKey:NSKeyValueChangeNewKey];
        }
        [observer observeValueForKeyPath:keyPath ofObject:self change:change context:context];
    }
}

- (void)_pdRemoveObserver:(NSObject *)observer
               forKeyPath:(NSString *)keyPath
             matchContext:(BOOL)matchContext
                  context:(void *)context {
    NSKVOObservation *removedEntry = nil;
    BOOL becameEmpty = NO;
    Class restoreClass = Nil;

    kvoLock();
    NSMutableArray *list = kvoObservationsForObjectLocked(self, NO);
    NSUInteger i = [list count];

    while (i-- > 0) {
        NSKVOObservation *entry = [list objectAtIndex:i];
        BOOL ctxOk = !matchContext || (entry->_context == context);
        if (entry->_observer == observer && [entry->_keyPath isEqualToString:keyPath] && ctxOk) {
            removedEntry = [entry retain];
            [list removeObjectAtIndex:i];
            break;
        }
    }
    if (list != nil && [list count] == 0) {
        NSMutableArray *emptyList = kvoDetachObjectListLocked(self);
        [emptyList release];
        becameEmpty = YES;
        kvo_class_record_t *rec = kvoFindRecordByKvoLocked(object_getClass(self));
        if (rec != NULL) {
            restoreClass = rec->origClass;
        }
    }
    kvoUnlock();

    if (removedEntry != nil) {
        [removedEntry->_bridge detach];
        [removedEntry release];
    }
    if (becameEmpty && restoreClass != Nil) {
        kvoLock();
        if (kvoObservationsForObjectLocked(self, NO) == nil) {
            kvo_class_record_t *rec = kvoFindRecordByKvoLocked(object_getClass(self));
            if (rec != NULL && rec->origClass == restoreClass) {
                object_setClass(self, restoreClass);
            }
        }
        kvoUnlock();
    }
}

- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)keyPath {
    [self _pdRemoveObserver:observer forKeyPath:keyPath matchContext:NO context:NULL];
}

- (void)removeObserver:(NSObject *)observer
            forKeyPath:(NSString *)keyPath
               context:(void *)context {
    [self _pdRemoveObserver:observer forKeyPath:keyPath matchContext:YES context:context];
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    (void)keyPath;
    (void)object;
    (void)change;
    (void)context;
}

- (void)willChangeValueForKey:(NSString *)key {
    if (key == nil) {
        return;
    }
    kvoLock();
    NSMutableArray *stored = kvoObservationsForObjectLocked(self, NO);
    NSArray *list = (stored != nil) ? [stored copy] : nil;
    kvoUnlock();

    if (list == nil) {
        return;
    }

    NSUInteger count = [list count];
    for (NSUInteger i = 0; i < count; i++) {
        NSKVOObservation *entry = [list objectAtIndex:i];

        if (!observationMatches(self, entry, key)) {
            continue;
        }
        if (entry->_options & NSKeyValueObservingOptionOld) {
            [entry->_priorValue release];
            entry->_priorValue = [[self valueForKeyPath:entry->_keyPath] retain];
            entry->_hasPriorValue = YES;
        }
        if (entry->_bridge != nil && [entry->_headKey isEqualToString:key]) {
            [entry->_bridge detach];
        }
        if (entry->_options & NSKeyValueObservingOptionPrior) {
            NSMutableDictionary *change = [NSMutableDictionary dictionary];

            [change setObject:[NSNumber numberWithUnsignedInteger:NSKeyValueChangeSetting]
                       forKey:NSKeyValueChangeKindKey];
            [change setObject:[NSNumber numberWithBool:YES]
                       forKey:NSKeyValueChangeNotificationIsPriorKey];
            if ((entry->_options & NSKeyValueObservingOptionOld) && entry->_hasPriorValue) {
                [change setObject:(entry->_priorValue != nil ? entry->_priorValue : (id)[NSNull null])
                           forKey:NSKeyValueChangeOldKey];
            }
            [entry->_observer observeValueForKeyPath:entry->_keyPath
                                            ofObject:self
                                              change:change
                                             context:entry->_context];
        }
    }
    [list release];
}

- (void)didChangeValueForKey:(NSString *)key {
    if (key == nil) {
        return;
    }
    kvoLock();
    NSMutableArray *stored = kvoObservationsForObjectLocked(self, NO);
    NSArray *list = (stored != nil) ? [stored copy] : nil;
    kvoUnlock();

    if (list == nil) {
        return;
    }

    NSUInteger count = [list count];
    for (NSUInteger i = 0; i < count; i++) {
        NSKVOObservation *entry = [list objectAtIndex:i];

        if (!observationMatches(self, entry, key)) {
            continue;
        }
        if (entry->_bridge != nil && [entry->_headKey isEqualToString:key]) {
            id newChild = [self valueForKey:entry->_headKey];
            [entry->_bridge attachToTarget:newChild];
        }

        NSMutableDictionary *change = [NSMutableDictionary dictionary];
        [change setObject:[NSNumber numberWithUnsignedInteger:NSKeyValueChangeSetting]
                   forKey:NSKeyValueChangeKindKey];

        if (entry->_options & NSKeyValueObservingOptionOld) {
            if (entry->_hasPriorValue) {
                [change setObject:(entry->_priorValue != nil ? entry->_priorValue : (id)[NSNull null])
                           forKey:NSKeyValueChangeOldKey];
            }
            [entry->_priorValue release];
            entry->_priorValue = nil;
            entry->_hasPriorValue = NO;
        }
        if (entry->_options & NSKeyValueObservingOptionNew) {
            id value = [self valueForKeyPath:entry->_keyPath];
            [change setObject:(value != nil ? value : (id)[NSNull null])
                       forKey:NSKeyValueChangeNewKey];
        }
        [entry->_observer observeValueForKeyPath:entry->_keyPath
                                        ofObject:self
                                          change:change
                                         context:entry->_context];
    }
    [list release];
}

@end

@implementation NSArray (NSKeyValueObserverRegistration)

- (void)addObserver:(NSObject *)observer
 toObjectsAtIndexes:(NSIndexSet *)indexes
         forKeyPath:(NSString *)keyPath
            options:(NSKeyValueObservingOptions)options
            context:(void *)context {
    NSUInteger i;

    for (i = [indexes firstIndex]; i != NSNotFound; i = [indexes indexGreaterThanIndex:i])
        [[self objectAtIndex:i] addObserver:observer forKeyPath:keyPath options:options context:context];
}

- (void)removeObserver:(NSObject *)observer
  fromObjectsAtIndexes:(NSIndexSet *)indexes
            forKeyPath:(NSString *)keyPath
               context:(void *)context {
    NSUInteger i;

    for (i = [indexes firstIndex]; i != NSNotFound; i = [indexes indexGreaterThanIndex:i])
        [[self objectAtIndex:i] removeObserver:observer forKeyPath:keyPath context:context];
}

- (void)removeObserver:(NSObject *)observer
  fromObjectsAtIndexes:(NSIndexSet *)indexes
            forKeyPath:(NSString *)keyPath {
    NSUInteger i;

    for (i = [indexes firstIndex]; i != NSNotFound; i = [indexes indexGreaterThanIndex:i])
        [[self objectAtIndex:i] removeObserver:observer forKeyPath:keyPath];
}

@end
