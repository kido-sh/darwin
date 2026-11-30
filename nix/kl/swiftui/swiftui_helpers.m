/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Hidden ObjC/C runtime helpers for clean-room SwiftUI.framework:
 *   - Non-recursive pthread mutex & atomic ID generator
 *   - Dynamic NSColor / UIColor RGBA bridging
 *   - UserDefaults backing for @AppStorage
 *   - Native AppKit & UIKit subview builders + safe action trampolines
 */

#include "swiftui_helpers.h"
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <math.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#define KSUI_HIDDEN __attribute__((visibility("hidden")))

static void ksui_ensure_appkit(void) {
#if !defined(KIDO_SWIFTUI_HOST_TEST)
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (!objc_getClass("NSApplication")) {
            (void)dlopen("/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
                         RTLD_LAZY | RTLD_GLOBAL);
        }
    });
#endif
}

typedef const void *(__attribute__((swiftcall)) *ksui_get_type_mangled_fn)(
    const char *nameStart,
    size_t nameLength,
    const void *context,
    const void * const *genericArgs);

const void * _Nullable kido_sui_lookup_mangled_type(const uint8_t * _Nonnull nameStart,
                                                    size_t nameLength,
                                                    const void * _Nullable context,
                                                    const void * _Nullable genericArgs) {
    static ksui_get_type_mangled_fn fn = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *sym = dlsym(RTLD_DEFAULT, "swift_getTypeByMangledNameInContext");
        if (sym) {
            memcpy(&fn, &sym, sizeof(fn));
        }
    });
    if (!fn || !nameStart || nameLength == 0) {
        return NULL;
    }
    return fn((const char *)nameStart, nameLength, context, (const void * const *)genericArgs);
}

static const char kSuiActionAssocKey = 0;

/* --- Action trampoline attached to native buttons/controls via associated object --- */

KSUI_HIDDEN
@interface KidoSuiActionProxy : NSObject {
    void (^_tapBlock)(void);
    void (^_boolBlock)(bool);
    void (^_textBlock)(const char *);
}
- (instancetype)initWithTap:(void (^)(void))tap;
- (instancetype)initWithBool:(void (^)(bool))onBool;
- (instancetype)initWithText:(void (^)(const char *))onText;
- (void)handleTap:(id)sender;
- (void)handleToggle:(id)sender;
- (void)handleTextChange:(id)sender;
@end

@implementation KidoSuiActionProxy

- (instancetype)initWithTap:(void (^)(void))tap {
    self = [super init];
    if (self) {
        _tapBlock = [tap copy];
    }
    return self;
}

- (instancetype)initWithBool:(void (^)(bool))onBool {
    self = [super init];
    if (self) {
        _boolBlock = [onBool copy];
    }
    return self;
}

- (instancetype)initWithText:(void (^)(const char *))onText {
    self = [super init];
    if (self) {
        _textBlock = [onText copy];
    }
    return self;
}

- (void)dealloc {
    [_tapBlock release];
    [_boolBlock release];
    [_textBlock release];
    [super dealloc];
}

- (void)handleTap:(id)sender {
    (void)sender;
    [self retain];
    void (^blk)(void) = [_tapBlock retain];
    if (blk) {
        blk();
        [blk release];
    }
    [self release];
}

- (void)handleToggle:(id)sender {
    [self retain];
    void (^blk)(bool) = [_boolBlock retain];
    if (blk) {
        bool isOn = false;
        SEL selState = sel_registerName("state");
        if (sender && [sender respondsToSelector:selState]) {
            NSInteger st = ((NSInteger (*)(id, SEL))objc_msgSend)(sender, selState);
            isOn = (st != 0);
        }
        blk(isOn);
        [blk release];
    }
    [self release];
}

- (void)handleTextChange:(id)sender {
    [self retain];
    void (^blk)(const char *) = [_textBlock retain];
    if (blk) {
        @autoreleasepool {
            NSString *val = nil;
            SEL selStr = sel_registerName("stringValue");
            SEL selTxt = sel_registerName("text");
            if (sender && [sender respondsToSelector:selStr]) {
                val = ((NSString *(*)(id, SEL))objc_msgSend)(sender, selStr);
            } else if (sender && [sender respondsToSelector:selTxt]) {
                val = ((NSString *(*)(id, SEL))objc_msgSend)(sender, selTxt);
            }
            const char *utf8 = val ? [val UTF8String] : "";
            char *copy = strdup(utf8 ? utf8 : "");
            if (copy) {
                blk(copy);
                free(copy);
            }
        }
        [blk release];
    }
    [self release];
}

@end

/* --- Mutex & atomic IDs --- */

KSUI_HIDDEN
void *kido_sui_mutex_create(void) {
    pthread_mutex_t *m = (pthread_mutex_t *)calloc(1, sizeof(pthread_mutex_t));
    if (!m) {
        abort();
    }
    pthread_mutex_init(m, NULL);
    return (void *)m;
}

KSUI_HIDDEN
void kido_sui_mutex_destroy(void *m) {
    if (!m) {
        return;
    }
    pthread_mutex_t *mtx = (pthread_mutex_t *)m;
    pthread_mutex_destroy(mtx);
    free(mtx);
}

KSUI_HIDDEN
void kido_sui_mutex_lock(void *m) {
    pthread_mutex_lock((pthread_mutex_t *)m);
}

KSUI_HIDDEN
void kido_sui_mutex_unlock(void *m) {
    pthread_mutex_unlock((pthread_mutex_t *)m);
}

static _Atomic uint64_t g_sui_id_seq = 1;

KSUI_HIDDEN
uint64_t kido_sui_next_id(void) {
    return atomic_fetch_add_explicit(&g_sui_id_seq, 1, memory_order_relaxed);
}

KSUI_HIDDEN
uint64_t kido_sui_thread_id(void) {
    return (uint64_t)(uintptr_t)pthread_self();
}

/* --- Main-queue coalesced dispatch --- */

KSUI_HIDDEN
void kido_sui_main_async(void (*fn)(void *ctx), void *ctx) {
    dispatch_async_f(dispatch_get_main_queue(), ctx, fn);
}

KSUI_HIDDEN
bool kido_sui_is_main_thread(void) {
    return pthread_main_np() != 0;
}

/* --- NSColor / UIColor dynamic RGBA bridge --- */

KSUI_HIDDEN
kido_sui_rgba_t kido_sui_rgba_from_nscolor(id color) {
    kido_sui_rgba_t out = { 0.0, 0.0, 0.0, 1.0 };
    if (!color) {
        return out;
    }
    @autoreleasepool {
        id target = color;
        bool convertedOk = true;
        Class csCls = objc_getClass("NSColorSpace");
        SEL selSRGB = sel_registerName("sRGBColorSpace");
        SEL selUsingCS = sel_registerName("colorUsingColorSpace:");
        if (csCls && [csCls respondsToSelector:selSRGB] && [target respondsToSelector:selUsingCS]) {
            id srgb = ((id (*)(id, SEL))objc_msgSend)((id)csCls, selSRGB);
            if (srgb) {
                id conv = ((id (*)(id, SEL, id))objc_msgSend)(target, selUsingCS, srgb);
                if (conv) {
                    target = conv;
                } else {
                    convertedOk = false;
                }
            }
        }
        if (!convertedOk) {
            return out;
        }
        SEL selGet = sel_registerName("getRed:green:blue:alpha:");
        if ([target respondsToSelector:selGet]) {
            CGFloat r = 0, g = 0, b = 0, a = 1;
            ((void (*)(id, SEL, CGFloat *, CGFloat *, CGFloat *, CGFloat *))objc_msgSend)(
                target, selGet, &r, &g, &b, &a);
            out.r = isfinite((double)r) ? (double)r : 0.0;
            out.g = isfinite((double)g) ? (double)g : 0.0;
            out.b = isfinite((double)b) ? (double)b : 0.0;
            out.a = isfinite((double)a) ? (double)a : 1.0;
            return out;
        }
        SEL selR = sel_registerName("redComponent");
        SEL selG = sel_registerName("greenComponent");
        SEL selB = sel_registerName("blueComponent");
        SEL selA = sel_registerName("alphaComponent");
        if ([target respondsToSelector:selR] && [target respondsToSelector:selA]) {
            double r = (double)((CGFloat (*)(id, SEL))objc_msgSend)(target, selR);
            double g = (double)((CGFloat (*)(id, SEL))objc_msgSend)(target, selG);
            double b = (double)((CGFloat (*)(id, SEL))objc_msgSend)(target, selB);
            double a = (double)((CGFloat (*)(id, SEL))objc_msgSend)(target, selA);
            out.r = isfinite(r) ? r : 0.0;
            out.g = isfinite(g) ? g : 0.0;
            out.b = isfinite(b) ? b : 0.0;
            out.a = isfinite(a) ? a : 1.0;
        }
    }
    return out;
}

KSUI_HIDDEN
kido_sui_rgba_t kido_sui_rgba_from_uicolor(id color) {
    kido_sui_rgba_t out = { 0.0, 0.0, 0.0, 1.0 };
    if (!color) {
        return out;
    }
    @autoreleasepool {
        SEL selGet = sel_registerName("getRed:green:blue:alpha:");
        if ([color respondsToSelector:selGet]) {
            CGFloat r = 0, g = 0, b = 0, a = 1;
            BOOL ok = ((BOOL (*)(id, SEL, CGFloat *, CGFloat *, CGFloat *, CGFloat *))objc_msgSend)(
                color, selGet, &r, &g, &b, &a);
            if (ok) {
                out.r = isfinite((double)r) ? (double)r : 0.0;
                out.g = isfinite((double)g) ? (double)g : 0.0;
                out.b = isfinite((double)b) ? (double)b : 0.0;
                out.a = isfinite((double)a) ? (double)a : 1.0;
            }
        }
    }
    return out;
}

KSUI_HIDDEN
kido_sui_rgba_t kido_sui_rgba_from_named_color(const char *name, id bundle, bool *outFound) {
    kido_sui_rgba_t out = { 0.5, 0.5, 0.55, 1.0 };
    if (outFound) *outFound = false;
    if (!name || !name[0]) return out;
    @autoreleasepool {
        Class cls = objc_getClass("UIColor");
        if (cls) {
            NSString *nsName = [NSString stringWithUTF8String:name];
            SEL selNamed = sel_registerName("colorNamed:inBundle:compatibleWithTraitCollection:");
            id c = nil;
            if (nsName && [cls respondsToSelector:selNamed]) {
                c = ((id (*)(id, SEL, id, id, id))objc_msgSend)((id)cls, selNamed, nsName, bundle, nil);
            }
            if (c) {
                out = kido_sui_rgba_from_uicolor(c);
                if (outFound) *outFound = true;
            }
        }
    }
    return out;
}

KSUI_HIDDEN
bool kido_sui_ui_is_dark_mode(void) {
    @autoreleasepool {
        Class tcCls = objc_getClass("UITraitCollection");
        if (tcCls) {
            SEL selCur = sel_registerName("currentTraitCollection");
            if ([tcCls respondsToSelector:selCur]) {
                id tc = ((id (*)(id, SEL))objc_msgSend)((id)tcCls, selCur);
                SEL selStyle = sel_registerName("userInterfaceStyle");
                if (tc && [tc respondsToSelector:selStyle]) {
                    NSInteger st = ((NSInteger (*)(id, SEL))objc_msgSend)(tc, selStyle);
                    if (st == 1) return false; /* UIUserInterfaceStyleLight */
                    if (st == 2) return true;  /* UIUserInterfaceStyleDark */
                }
            }
        }
    }
    return true;
}

KSUI_HIDDEN
NSObject *kido_sui_nscolor_from_rgba(double r, double g, double b, double a) {
    NSObject *ret = nil;
    @autoreleasepool {
        Class cls = objc_getClass("NSColor");
        if (!cls) {
            ksui_ensure_appkit();
            cls = objc_getClass("NSColor");
        }
        if (cls) {
            double cr = isfinite(r) ? r : 0.0;
            double cg = isfinite(g) ? g : 0.0;
            double cb = isfinite(b) ? b : 0.0;
            double ca = isfinite(a) ? a : 1.0;
            SEL selSRGB = sel_registerName("colorWithSRGBRed:green:blue:alpha:");
            if ([cls respondsToSelector:selSRGB]) {
                id c = ((id (*)(id, SEL, CGFloat, CGFloat, CGFloat, CGFloat))objc_msgSend)(
                    (id)cls, selSRGB, (CGFloat)cr, (CGFloat)cg, (CGFloat)cb, (CGFloat)ca);
                if (c) {
                    ret = (NSObject *)[c retain];
                }
            } else {
                SEL selRed = sel_registerName("colorWithRed:green:blue:alpha:");
                if ([cls respondsToSelector:selRed]) {
                    id c = ((id (*)(id, SEL, CGFloat, CGFloat, CGFloat, CGFloat))objc_msgSend)(
                        (id)cls, selRed, (CGFloat)cr, (CGFloat)cg, (CGFloat)cb, (CGFloat)ca);
                    if (c) {
                        ret = (NSObject *)[c retain];
                    }
                }
            }
        }
    }
    return ret;
}

KSUI_HIDDEN
NSObject *kido_sui_uicolor_from_rgba(double r, double g, double b, double a) {
    NSObject *ret = nil;
    @autoreleasepool {
        Class cls = objc_getClass("UIColor");
        if (cls) {
            double cr = isfinite(r) ? r : 0.0;
            double cg = isfinite(g) ? g : 0.0;
            double cb = isfinite(b) ? b : 0.0;
            double ca = isfinite(a) ? a : 1.0;
            SEL selRed = sel_registerName("colorWithRed:green:blue:alpha:");
            if ([cls respondsToSelector:selRed]) {
                id c = ((id (*)(id, SEL, CGFloat, CGFloat, CGFloat, CGFloat))objc_msgSend)(
                    (id)cls, selRed, (CGFloat)cr, (CGFloat)cg, (CGFloat)cb, (CGFloat)ca);
                if (c) {
                    ret = (NSObject *)[c retain];
                }
            }
        }
    }
    return ret;
}

/* --- UserDefaults backing (synchronized fallback dictionary) --- */

static pthread_mutex_t g_sui_ud_mtx = PTHREAD_MUTEX_INITIALIZER;
static NSObject *g_sui_ud_fallback = nil;

KSUI_HIDDEN
NSObject *kido_sui_ud_standard(void) {
    Class cls = objc_getClass("NSUserDefaults");
    if (cls) {
        SEL sel = sel_registerName("standardUserDefaults");
        id ud = ((id (*)(id, SEL))objc_msgSend)((id)cls, sel);
        if (ud) {
            return (NSObject *)ud;
        }
    }
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        g_sui_ud_fallback = [[NSMutableDictionary alloc] init];
    });
    return g_sui_ud_fallback;
}

static NSString *ksui_nsstring(const char *s) {
    if (!s) {
        return @"";
    }
    NSString *ns = [NSString stringWithUTF8String:s];
    return ns ? ns : @"";
}

KSUI_HIDDEN
bool kido_sui_ud_has_key(id ud, const char *key) {
    if (!ud || !key) {
        return false;
    }
    bool res = false;
    bool useLock = (ud == g_sui_ud_fallback);
    if (useLock) {
        pthread_mutex_lock(&g_sui_ud_mtx);
    }
    @autoreleasepool {
        NSString *k = ksui_nsstring(key);
        SEL sel = sel_registerName("objectForKey:");
        if ([ud respondsToSelector:sel]) {
            res = (((id (*)(id, SEL, id))objc_msgSend)(ud, sel, k) != nil);
        }
    }
    if (useLock) {
        pthread_mutex_unlock(&g_sui_ud_mtx);
    }
    return res;
}

KSUI_HIDDEN
bool kido_sui_ud_get_bool(id ud, const char *key, bool fallback) {
    if (!ud || !key) {
        return fallback;
    }
    bool res = fallback;
    bool useLock = (ud == g_sui_ud_fallback);
    if (useLock) {
        pthread_mutex_lock(&g_sui_ud_mtx);
    }
    @autoreleasepool {
        NSString *k = ksui_nsstring(key);
        SEL selObj = sel_registerName("objectForKey:");
        id v = [ud respondsToSelector:selObj] ? ((id (*)(id, SEL, id))objc_msgSend)(ud, selObj, k) : nil;
        if (v != nil) {
            SEL sel = sel_registerName("boolForKey:");
            if ([ud respondsToSelector:sel]) {
                res = (((BOOL (*)(id, SEL, id))objc_msgSend)(ud, sel, k) != NO);
            } else if ([v respondsToSelector:sel_registerName("boolValue")]) {
                res = (((BOOL (*)(id, SEL))objc_msgSend)(v, sel_registerName("boolValue")) != NO);
            }
        }
    }
    if (useLock) {
        pthread_mutex_unlock(&g_sui_ud_mtx);
    }
    return res;
}

KSUI_HIDDEN
int64_t kido_sui_ud_get_int(id ud, const char *key, int64_t fallback) {
    if (!ud || !key) {
        return fallback;
    }
    int64_t res = fallback;
    bool useLock = (ud == g_sui_ud_fallback);
    if (useLock) {
        pthread_mutex_lock(&g_sui_ud_mtx);
    }
    @autoreleasepool {
        NSString *k = ksui_nsstring(key);
        SEL selObj = sel_registerName("objectForKey:");
        id v = [ud respondsToSelector:selObj] ? ((id (*)(id, SEL, id))objc_msgSend)(ud, selObj, k) : nil;
        if (v != nil) {
            SEL sel = sel_registerName("integerForKey:");
            if ([ud respondsToSelector:sel]) {
                res = (int64_t)((NSInteger (*)(id, SEL, id))objc_msgSend)(ud, sel, k);
            } else if ([v respondsToSelector:sel_registerName("longLongValue")]) {
                res = ((int64_t (*)(id, SEL))objc_msgSend)(v, sel_registerName("longLongValue"));
            }
        }
    }
    if (useLock) {
        pthread_mutex_unlock(&g_sui_ud_mtx);
    }
    return res;
}

KSUI_HIDDEN
double kido_sui_ud_get_double(id ud, const char *key, double fallback) {
    if (!ud || !key) {
        return fallback;
    }
    double res = fallback;
    bool useLock = (ud == g_sui_ud_fallback);
    if (useLock) {
        pthread_mutex_lock(&g_sui_ud_mtx);
    }
    @autoreleasepool {
        NSString *k = ksui_nsstring(key);
        SEL selObj = sel_registerName("objectForKey:");
        id v = [ud respondsToSelector:selObj] ? ((id (*)(id, SEL, id))objc_msgSend)(ud, selObj, k) : nil;
        if (v != nil) {
            SEL sel = sel_registerName("doubleForKey:");
            if ([ud respondsToSelector:sel]) {
                res = ((double (*)(id, SEL, id))objc_msgSend)(ud, sel, k);
            } else if ([v respondsToSelector:sel_registerName("doubleValue")]) {
                res = ((double (*)(id, SEL))objc_msgSend)(v, sel_registerName("doubleValue"));
            }
        }
    }
    if (useLock) {
        pthread_mutex_unlock(&g_sui_ud_mtx);
    }
    return res;
}

KSUI_HIDDEN
char *kido_sui_ud_copy_utf8(id ud, const char *key) {
    if (!ud || !key) {
        return NULL;
    }
    char *res = NULL;
    bool useLock = (ud == g_sui_ud_fallback);
    if (useLock) {
        pthread_mutex_lock(&g_sui_ud_mtx);
    }
    @autoreleasepool {
        NSString *k = ksui_nsstring(key);
        NSString *ns = nil;
        SEL sel = sel_registerName("stringForKey:");
        if ([ud respondsToSelector:sel]) {
            ns = ((NSString *(*)(id, SEL, id))objc_msgSend)(ud, sel, k);
        } else {
            SEL selObj = sel_registerName("objectForKey:");
            if ([ud respondsToSelector:selObj]) {
                id v = ((id (*)(id, SEL, id))objc_msgSend)(ud, selObj, k);
                if ([v isKindOfClass:[NSString class]]) {
                    ns = (NSString *)v;
                }
            }
        }
        if (ns) {
            const char *utf8 = [ns UTF8String];
            res = utf8 ? strdup(utf8) : NULL;
        }
    }
    if (useLock) {
        pthread_mutex_unlock(&g_sui_ud_mtx);
    }
    return res;
}

KSUI_HIDDEN
void kido_sui_ud_set_bool(id ud, const char *key, bool val) {
    if (!ud || !key) {
        return;
    }
    bool useLock = (ud == g_sui_ud_fallback);
    if (useLock) {
        pthread_mutex_lock(&g_sui_ud_mtx);
    }
    @autoreleasepool {
        NSString *k = ksui_nsstring(key);
        SEL sel = sel_registerName("setBool:forKey:");
        if ([ud respondsToSelector:sel]) {
            ((void (*)(id, SEL, BOOL, id))objc_msgSend)(ud, sel, val ? YES : NO, k);
        } else if ([ud respondsToSelector:sel_registerName("setObject:forKey:")]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(ud, sel_registerName("setObject:forKey:"),
                [NSNumber numberWithBool:val ? YES : NO], k);
        }
    }
    if (useLock) {
        pthread_mutex_unlock(&g_sui_ud_mtx);
    }
}

KSUI_HIDDEN
void kido_sui_ud_set_int(id ud, const char *key, int64_t val) {
    if (!ud || !key) {
        return;
    }
    bool useLock = (ud == g_sui_ud_fallback);
    if (useLock) {
        pthread_mutex_lock(&g_sui_ud_mtx);
    }
    @autoreleasepool {
        NSString *k = ksui_nsstring(key);
        SEL sel = sel_registerName("setInteger:forKey:");
        if ([ud respondsToSelector:sel]) {
            ((void (*)(id, SEL, NSInteger, id))objc_msgSend)(ud, sel, (NSInteger)val, k);
        } else if ([ud respondsToSelector:sel_registerName("setObject:forKey:")]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(ud, sel_registerName("setObject:forKey:"),
                [NSNumber numberWithLongLong:val], k);
        }
    }
    if (useLock) {
        pthread_mutex_unlock(&g_sui_ud_mtx);
    }
}

KSUI_HIDDEN
void kido_sui_ud_set_double(id ud, const char *key, double val) {
    if (!ud || !key) {
        return;
    }
    bool useLock = (ud == g_sui_ud_fallback);
    if (useLock) {
        pthread_mutex_lock(&g_sui_ud_mtx);
    }
    @autoreleasepool {
        NSString *k = ksui_nsstring(key);
        SEL sel = sel_registerName("setDouble:forKey:");
        if ([ud respondsToSelector:sel]) {
            ((void (*)(id, SEL, double, id))objc_msgSend)(ud, sel, val, k);
        } else if ([ud respondsToSelector:sel_registerName("setObject:forKey:")]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(ud, sel_registerName("setObject:forKey:"),
                [NSNumber numberWithDouble:val], k);
        }
    }
    if (useLock) {
        pthread_mutex_unlock(&g_sui_ud_mtx);
    }
}

KSUI_HIDDEN
void kido_sui_ud_set_string(id ud, const char *key, const char *val) {
    if (!ud || !key) {
        return;
    }
    bool useLock = (ud == g_sui_ud_fallback);
    if (useLock) {
        pthread_mutex_lock(&g_sui_ud_mtx);
    }
    @autoreleasepool {
        NSString *k = ksui_nsstring(key);
        if (!val) {
            SEL selRm = sel_registerName("removeObjectForKey:");
            if ([ud respondsToSelector:selRm]) {
                ((void (*)(id, SEL, id))objc_msgSend)(ud, selRm, k);
            }
        } else {
            NSString *s = ksui_nsstring(val);
            SEL sel = sel_registerName("setObject:forKey:");
            if ([ud respondsToSelector:sel]) {
                ((void (*)(id, SEL, id, id))objc_msgSend)(ud, sel, s, k);
            }
        }
    }
    if (useLock) {
        pthread_mutex_unlock(&g_sui_ud_mtx);
    }
}

/* --- Bundle localization & NSItemProvider --- */

KSUI_HIDDEN
char *kido_sui_localized_copy_utf8(id bundle, const char *key, const char *table) {
    char *out = NULL;
    @autoreleasepool {
        NSString *k = ksui_nsstring(key);
        id target = bundle;
        if (!target) {
            Class cls = objc_getClass("NSBundle");
            if (cls) {
                target = ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("mainBundle"));
            }
        }
        NSString *res = k;
        if (target) {
            SEL sel = sel_registerName("localizedStringForKey:value:table:");
            if ([target respondsToSelector:sel]) {
                NSString *tbl = table ? ksui_nsstring(table) : nil;
                NSString *loc = ((NSString *(*)(id, SEL, id, id, id))objc_msgSend)(
                    target, sel, k, k, tbl);
                if (loc) {
                    res = loc;
                }
            }
        }
        const char *utf8 = [res UTF8String];
        out = strdup(utf8 ? utf8 : "");
    }
    return out ? out : strdup("");
}

KSUI_HIDDEN
void kido_sui_free_utf8(char *ptr) {
    free(ptr);
}

KSUI_HIDDEN
bool kido_sui_item_provider_conforms(id provider, const char *uti) {
    if (!provider || !uti) {
        return false;
    }
    bool res = false;
    @autoreleasepool {
        SEL sel = sel_registerName("hasItemConformingToTypeIdentifier:");
        if ([provider respondsToSelector:sel]) {
            res = (((BOOL (*)(id, SEL, id))objc_msgSend)(provider, sel, ksui_nsstring(uti)) != NO);
        }
    }
    return res;
}

/* --- Shared CALayer style helper --- */

static void ksui_apply_layer_style(id layer, bool hasBg, id cgColorOwner, double radius, bool clip) {
    if (!layer) {
        return;
    }
    SEL selSetBG = sel_registerName("setBackgroundColor:");
    if ([layer respondsToSelector:selSetBG]) {
        if (hasBg && cgColorOwner) {
            SEL selCG = sel_registerName("CGColor");
            if ([cgColorOwner respondsToSelector:selCG]) {
                void *cg = ((void *(*)(id, SEL))objc_msgSend)(cgColorOwner, selCG);
                ((void (*)(id, SEL, void *))objc_msgSend)(layer, selSetBG, cg);
            }
        } else if (!hasBg) {
            ((void (*)(id, SEL, void *))objc_msgSend)(layer, selSetBG, NULL);
        }
    }
    double safeRad = (isfinite(radius) && radius > 0.0) ? radius : 0.0;
    SEL selRad = sel_registerName("setCornerRadius:");
    if ([layer respondsToSelector:selRad]) {
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(layer, selRad, (CGFloat)safeRad);
    }
    SEL selMasks = sel_registerName("setMasksToBounds:");
    if ([layer respondsToSelector:selMasks]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(layer, selMasks, (clip || safeRad > 0.0) ? YES : NO);
    }
}

/* --- Native AppKit builders --- */

KSUI_HIDDEN
void kido_sui_ak_apply_style(id view, CGRect frame, bool hasBg, kido_sui_rgba_t bg,
                             double radius, double alpha, bool hidden, bool clip) {
    if (!view) {
        return;
    }
    @autoreleasepool {
        SEL selFrame = sel_registerName("setFrame:");
        if ([view respondsToSelector:selFrame]) {
            ((void (*)(id, SEL, CGRect))objc_msgSend)(view, selFrame, frame);
        }
        double safeAlpha = isfinite(alpha) ? (alpha < 0.0 ? 0.0 : (alpha > 1.0 ? 1.0 : alpha)) : 1.0;
        SEL selAlpha = sel_registerName("setAlphaValue:");
        if ([view respondsToSelector:selAlpha]) {
            ((void (*)(id, SEL, CGFloat))objc_msgSend)(view, selAlpha, (CGFloat)safeAlpha);
        }
        SEL selHidden = sel_registerName("setHidden:");
        if ([view respondsToSelector:selHidden]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(view, selHidden, hidden ? YES : NO);
        }
        double safeRad = (isfinite(radius) && radius > 0.0) ? radius : 0.0;
        SEL selLayer = sel_registerName("layer");
        id existingLayer = [view respondsToSelector:selLayer]
            ? ((id (*)(id, SEL))objc_msgSend)(view, selLayer)
            : nil;
        if (hasBg || safeRad > 0.0 || clip || existingLayer != nil) {
            if (existingLayer == nil) {
                SEL selWants = sel_registerName("setWantsLayer:");
                if ([view respondsToSelector:selWants]) {
                    ((void (*)(id, SEL, BOOL))objc_msgSend)(view, selWants, YES);
                }
                existingLayer = [view respondsToSelector:selLayer]
                    ? ((id (*)(id, SEL))objc_msgSend)(view, selLayer)
                    : nil;
            }
            if (existingLayer != nil) {
                id nsColor = hasBg ? kido_sui_nscolor_from_rgba(bg.r, bg.g, bg.b, bg.a) : nil;
                ksui_apply_layer_style(existingLayer, hasBg, nsColor, safeRad, clip);
                [nsColor release];
            }
        }
    }
}

KSUI_HIDDEN
void kido_sui_ak_set_frame(id view, CGRect frame) {
    if (view && [view respondsToSelector:sel_registerName("setFrame:")]) {
        ((void (*)(id, SEL, CGRect))objc_msgSend)(view, sel_registerName("setFrame:"), frame);
    }
}

KSUI_HIDDEN
NSObject *kido_sui_ak_make_box(CGRect frame, kido_sui_rgba_t bg, double radius, double alpha, bool hidden) {
    Class cls = objc_getClass("NSView");
    if (!cls) {
        return nil;
    }
    id view = ((id (*)(id, SEL, CGRect))objc_msgSend)(
        ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc")),
        sel_registerName("initWithFrame:"), frame);
    if (view) {
        kido_sui_ak_apply_style(view, frame, bg.a > 0.0, bg, radius, alpha, hidden, radius > 0.0);
    }
    return (NSObject *)view;
}

KSUI_HIDDEN
NSObject *kido_sui_ak_make_label(CGRect frame, const char *text, double fontSize,
                                 int32_t weightIdx, kido_sui_rgba_t fg) {
    NSObject *ret = nil;
    @autoreleasepool {
        Class cls = objc_getClass("NSTextField");
        if (!cls) {
            return nil;
        }
        NSString *s = ksui_nsstring(text);
        id lbl = nil;
        SEL selLbl = sel_registerName("labelWithString:");
        if ([cls respondsToSelector:selLbl]) {
            lbl = [((id (*)(id, SEL, id))objc_msgSend)((id)cls, selLbl, s) retain];
        } else {
            lbl = ((id (*)(id, SEL, CGRect))objc_msgSend)(
                ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc")),
                sel_registerName("initWithFrame:"), frame);
            if (lbl && [lbl respondsToSelector:sel_registerName("setStringValue:")]) {
                ((void (*)(id, SEL, id))objc_msgSend)(lbl, sel_registerName("setStringValue:"), s);
            }
        }
        if (lbl) {
            if ([lbl respondsToSelector:sel_registerName("setFrame:")]) {
                ((void (*)(id, SEL, CGRect))objc_msgSend)(lbl, sel_registerName("setFrame:"), frame);
            }
            if ([lbl respondsToSelector:sel_registerName("setEditable:")]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(lbl, sel_registerName("setEditable:"), NO);
            }
            if ([lbl respondsToSelector:sel_registerName("setBordered:")]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(lbl, sel_registerName("setBordered:"), NO);
            }
            if ([lbl respondsToSelector:sel_registerName("setDrawsBackground:")]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(lbl, sel_registerName("setDrawsBackground:"), NO);
            }
            id color = kido_sui_nscolor_from_rgba(fg.r, fg.g, fg.b, fg.a);
            if (color && [lbl respondsToSelector:sel_registerName("setTextColor:")]) {
                ((void (*)(id, SEL, id))objc_msgSend)(lbl, sel_registerName("setTextColor:"), color);
            }
            [color release];
            Class fontCls = objc_getClass("NSFont");
            if (fontCls && isfinite(fontSize) && fontSize > 0.0) {
                id font = nil;
                SEL selBold = sel_registerName("boldSystemFontOfSize:");
                SEL selSys = sel_registerName("systemFontOfSize:");
                if (weightIdx >= 6 && [fontCls respondsToSelector:selBold]) {
                    font = ((id (*)(id, SEL, CGFloat))objc_msgSend)((id)fontCls, selBold, (CGFloat)fontSize);
                } else if ([fontCls respondsToSelector:selSys]) {
                    font = ((id (*)(id, SEL, CGFloat))objc_msgSend)((id)fontCls, selSys, (CGFloat)fontSize);
                }
                if (font && [lbl respondsToSelector:sel_registerName("setFont:")]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(lbl, sel_registerName("setFont:"), font);
                }
            }
            ret = (NSObject *)lbl;
        }
    }
    return ret;
}

KSUI_HIDDEN
NSObject *kido_sui_ak_make_button(CGRect frame, const char *title, void (^action)(void)) {
    NSObject *ret = nil;
    @autoreleasepool {
        Class cls = objc_getClass("NSButton");
        if (!cls) {
            return nil;
        }
        KidoSuiActionProxy *proxy = [[KidoSuiActionProxy alloc] initWithTap:action];
        id btn = nil;
        SEL selBtn = sel_registerName("buttonWithTitle:target:action:");
        if ([cls respondsToSelector:selBtn]) {
            btn = [((id (*)(id, SEL, id, id, SEL))objc_msgSend)(
                (id)cls, selBtn, ksui_nsstring(title), proxy, @selector(handleTap:)) retain];
        } else {
            btn = ((id (*)(id, SEL, CGRect))objc_msgSend)(
                ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc")),
                sel_registerName("initWithFrame:"), frame);
            if (btn) {
                if ([btn respondsToSelector:sel_registerName("setTitle:")]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(btn, sel_registerName("setTitle:"), ksui_nsstring(title));
                }
                if ([btn respondsToSelector:sel_registerName("setTarget:")]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(btn, sel_registerName("setTarget:"), proxy);
                }
                if ([btn respondsToSelector:sel_registerName("setAction:")]) {
                    ((void (*)(id, SEL, SEL))objc_msgSend)(btn, sel_registerName("setAction:"), @selector(handleTap:));
                }
            }
        }
        if (btn) {
            objc_setAssociatedObject(btn, &kSuiActionAssocKey, proxy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if ([btn respondsToSelector:sel_registerName("setFrame:")]) {
                ((void (*)(id, SEL, CGRect))objc_msgSend)(btn, sel_registerName("setFrame:"), frame);
            }
            ret = (NSObject *)btn;
        }
        [proxy release];
    }
    return ret;
}

KSUI_HIDDEN
NSObject *kido_sui_ak_make_toggle(CGRect frame, const char *title, bool isOn, void (^onChange)(bool)) {
    NSObject *ret = nil;
    @autoreleasepool {
        Class cls = objc_getClass("NSButton");
        if (!cls) {
            return nil;
        }
        KidoSuiActionProxy *proxy = [[KidoSuiActionProxy alloc] initWithBool:onChange];
        id btn = nil;
        SEL selChk = sel_registerName("checkboxWithTitle:target:action:");
        if ([cls respondsToSelector:selChk]) {
            btn = [((id (*)(id, SEL, id, id, SEL))objc_msgSend)(
                (id)cls, selChk, ksui_nsstring(title), proxy, @selector(handleToggle:)) retain];
        } else {
            btn = ((id (*)(id, SEL, CGRect))objc_msgSend)(
                ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc")),
                sel_registerName("initWithFrame:"), frame);
            if (btn) {
                if ([btn respondsToSelector:sel_registerName("setButtonType:")]) {
                    ((void (*)(id, SEL, NSUInteger))objc_msgSend)(btn, sel_registerName("setButtonType:"), 3UL);
                }
                if ([btn respondsToSelector:sel_registerName("setTitle:")]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(btn, sel_registerName("setTitle:"), ksui_nsstring(title));
                }
                if ([btn respondsToSelector:sel_registerName("setTarget:")]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(btn, sel_registerName("setTarget:"), proxy);
                }
                if ([btn respondsToSelector:sel_registerName("setAction:")]) {
                    ((void (*)(id, SEL, SEL))objc_msgSend)(btn, sel_registerName("setAction:"), @selector(handleToggle:));
                }
            }
        }
        if (btn) {
            objc_setAssociatedObject(btn, &kSuiActionAssocKey, proxy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if ([btn respondsToSelector:sel_registerName("setFrame:")]) {
                ((void (*)(id, SEL, CGRect))objc_msgSend)(btn, sel_registerName("setFrame:"), frame);
            }
            if ([btn respondsToSelector:sel_registerName("setState:")]) {
                ((void (*)(id, SEL, NSInteger))objc_msgSend)(btn, sel_registerName("setState:"), isOn ? 1 : 0);
            }
            ret = (NSObject *)btn;
        }
        [proxy release];
    }
    return ret;
}

KSUI_HIDDEN
NSObject *kido_sui_ak_make_textfield(CGRect frame, const char *text, const char *placeholder,
                                     void (^onChange)(const char *)) {
    NSObject *ret = nil;
    @autoreleasepool {
        Class cls = objc_getClass("NSTextField");
        if (!cls) {
            return nil;
        }
        id tf = ((id (*)(id, SEL, CGRect))objc_msgSend)(
            ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc")),
            sel_registerName("initWithFrame:"), frame);
        if (!tf) {
            return nil;
        }
        if ([tf respondsToSelector:sel_registerName("setStringValue:")]) {
            ((void (*)(id, SEL, id))objc_msgSend)(tf, sel_registerName("setStringValue:"), ksui_nsstring(text));
        }
        if ([tf respondsToSelector:sel_registerName("setPlaceholderString:")]) {
            ((void (*)(id, SEL, id))objc_msgSend)(tf, sel_registerName("setPlaceholderString:"), ksui_nsstring(placeholder));
        }
        if ([tf respondsToSelector:sel_registerName("setEditable:")]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(tf, sel_registerName("setEditable:"), YES);
        }
        KidoSuiActionProxy *proxy = [[KidoSuiActionProxy alloc] initWithText:onChange];
        objc_setAssociatedObject(tf, &kSuiActionAssocKey, proxy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if ([tf respondsToSelector:sel_registerName("setTarget:")]) {
            ((void (*)(id, SEL, id))objc_msgSend)(tf, sel_registerName("setTarget:"), proxy);
        }
        if ([tf respondsToSelector:sel_registerName("setAction:")]) {
            ((void (*)(id, SEL, SEL))objc_msgSend)(tf, sel_registerName("setAction:"), @selector(handleTextChange:));
        }
        [proxy release];
        ret = (NSObject *)tf;
    }
    return ret;
}

KSUI_HIDDEN
void kido_sui_ak_remove_subview(id view) {
    if (view && [view respondsToSelector:sel_registerName("removeFromSuperview")]) {
        ((void (*)(id, SEL))objc_msgSend)(view, sel_registerName("removeFromSuperview"));
    }
}

KSUI_HIDDEN
void kido_sui_ak_add_subview(id parent, id child) {
    if (parent && child && [parent respondsToSelector:sel_registerName("addSubview:")]) {
        ((void (*)(id, SEL, id))objc_msgSend)(parent, sel_registerName("addSubview:"), child);
    }
}

KSUI_HIDDEN
void kido_sui_ak_bring_to_front(id parent, id child) {
    if (!parent || !child) {
        return;
    }
    SEL selPos = sel_registerName("addSubview:positioned:relativeTo:");
    if ([parent respondsToSelector:selPos]) {
        [child retain];
        ((void (*)(id, SEL, id, NSInteger, id))objc_msgSend)(parent, selPos, child, 1, nil);
        [child release];
        return;
    }
    if ([child respondsToSelector:sel_registerName("removeFromSuperview")] &&
        [parent respondsToSelector:sel_registerName("addSubview:")]) {
        [child retain];
        ((void (*)(id, SEL))objc_msgSend)(child, sel_registerName("removeFromSuperview"));
        ((void (*)(id, SEL, id))objc_msgSend)(parent, sel_registerName("addSubview:"), child);
        [child release];
    }
}

KSUI_HIDDEN
void kido_sui_ak_set_needs_display(id view) {
    if (view && [view respondsToSelector:sel_registerName("setNeedsDisplay:")]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(view, sel_registerName("setNeedsDisplay:"), YES);
    }
}

KSUI_HIDDEN
void kido_sui_ak_trigger_button(id button) {
    if (!button) {
        return;
    }
    id proxy = [objc_getAssociatedObject(button, &kSuiActionAssocKey) retain];
    if (proxy && [proxy respondsToSelector:@selector(handleTap:)]) {
        [proxy handleTap:button];
    }
    [proxy release];
}

KSUI_HIDDEN
void kido_sui_ak_trigger_textfield(id field, const char *newText) {
    if (!field) {
        return;
    }
    @autoreleasepool {
        if (newText && [field respondsToSelector:sel_registerName("setStringValue:")]) {
            ((void (*)(id, SEL, id))objc_msgSend)(field, sel_registerName("setStringValue:"), ksui_nsstring(newText));
        }
        id proxy = [objc_getAssociatedObject(field, &kSuiActionAssocKey) retain];
        if (proxy && [proxy respondsToSelector:@selector(handleTextChange:)]) {
            [proxy handleTextChange:field];
        }
        [proxy release];
    }
}

KSUI_HIDDEN
void kido_sui_ak_run_app(id rootView, const char *title, double width, double height) {
    ksui_ensure_appkit();
    Class appCls = objc_getClass("NSApplication");
    Class winCls = objc_getClass("NSWindow");
    if (!appCls || !winCls) {
        return;
    }
    @autoreleasepool {
        id app = ((id (*)(id, SEL))objc_msgSend)((id)appCls, sel_registerName("sharedApplication"));
        if ([app respondsToSelector:sel_registerName("setActivationPolicy:")]) {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(app, sel_registerName("setActivationPolicy:"), 0);
        }
        double safeW = (isfinite(width) && width > 0.0) ? width : 800.0;
        double safeH = (isfinite(height) && height > 0.0) ? height : 600.0;
        CGRect rect = { { 100.0, 100.0 }, { safeW, safeH } };
        id win = ((id (*)(id, SEL, CGRect, NSUInteger, NSUInteger, BOOL))objc_msgSend)(
            ((id (*)(id, SEL))objc_msgSend)((id)winCls, sel_registerName("alloc")),
            sel_registerName("initWithContentRect:styleMask:backing:defer:"),
            rect, 15UL, 2UL, NO);
        if (win) {
            if ([win respondsToSelector:sel_registerName("setReleasedWhenClosed:")]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(win, sel_registerName("setReleasedWhenClosed:"), NO);
            }
            if ([win respondsToSelector:sel_registerName("setTitle:")]) {
                ((void (*)(id, SEL, id))objc_msgSend)(win, sel_registerName("setTitle:"), ksui_nsstring(title));
            }
            if (rootView && [win respondsToSelector:sel_registerName("setContentView:")]) {
                ((void (*)(id, SEL, id))objc_msgSend)(win, sel_registerName("setContentView:"), rootView);
            }
            if ([win respondsToSelector:sel_registerName("makeKeyAndOrderFront:")]) {
                ((void (*)(id, SEL, id))objc_msgSend)(win, sel_registerName("makeKeyAndOrderFront:"), nil);
            }
        }
        if ([app respondsToSelector:sel_registerName("run")]) {
            ((void (*)(id, SEL))objc_msgSend)(app, sel_registerName("run"));
        }
        [win release];
    }
}

/* --- Native UIKit builders --- */

KSUI_HIDDEN
void kido_sui_ui_apply_style(id view, CGRect frame, bool hasBg, kido_sui_rgba_t bg,
                             double radius, double alpha, bool hidden, bool clip, bool hitTest) {
    if (!view) {
        return;
    }
    @autoreleasepool {
        if ([view respondsToSelector:sel_registerName("setFrame:")]) {
            ((void (*)(id, SEL, CGRect))objc_msgSend)(view, sel_registerName("setFrame:"), frame);
        }
        double safeAlpha = isfinite(alpha) ? (alpha < 0.0 ? 0.0 : (alpha > 1.0 ? 1.0 : alpha)) : 1.0;
        if ([view respondsToSelector:sel_registerName("setAlpha:")]) {
            ((void (*)(id, SEL, CGFloat))objc_msgSend)(view, sel_registerName("setAlpha:"), (CGFloat)safeAlpha);
        }
        if ([view respondsToSelector:sel_registerName("setHidden:")]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(view, sel_registerName("setHidden:"), hidden ? YES : NO);
        }
        double safeRad = (isfinite(radius) && radius > 0.0) ? radius : 0.0;
        if ([view respondsToSelector:sel_registerName("setClipsToBounds:")]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(view, sel_registerName("setClipsToBounds:"), (clip || safeRad > 0.0) ? YES : NO);
        }
        if ([view respondsToSelector:sel_registerName("setUserInteractionEnabled:")]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(view, sel_registerName("setUserInteractionEnabled:"), hitTest ? YES : NO);
        }
        if ([view respondsToSelector:sel_registerName("setBackgroundColor:")]) {
            if (hasBg) {
                id uiColor = kido_sui_uicolor_from_rgba(bg.r, bg.g, bg.b, bg.a);
                ((void (*)(id, SEL, id))objc_msgSend)(view, sel_registerName("setBackgroundColor:"), uiColor);
                [uiColor release];
            } else {
                ((void (*)(id, SEL, id))objc_msgSend)(view, sel_registerName("setBackgroundColor:"), nil);
            }
        }
        if ([view respondsToSelector:sel_registerName("layer")]) {
            id layer = ((id (*)(id, SEL))objc_msgSend)(view, sel_registerName("layer"));
            if (layer) {
                ksui_apply_layer_style(layer, false, nil, safeRad, clip);
            }
        }
    }
}

KSUI_HIDDEN
NSObject *kido_sui_ui_make_styled_box(CGRect frame, kido_sui_rgba_t bg, kido_sui_rgba_t border,
                                      double borderW, double radius, double alpha, bool hidden, bool hitTest) {
    Class cls = objc_getClass("UIView");
    if (!cls) {
        return nil;
    }
    id view = ((id (*)(id, SEL, CGRect))objc_msgSend)(
        ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc")),
        sel_registerName("initWithFrame:"), frame);
    if (view) {
        kido_sui_ui_apply_style(view, frame, bg.a > 0.0, bg, radius, alpha, hidden, radius > 0.0, hitTest);
        if (isfinite(borderW) && borderW > 0.05 && border.a > 0.001) {
            @autoreleasepool {
                if ([view respondsToSelector:sel_registerName("layer")]) {
                    id layer = ((id (*)(id, SEL))objc_msgSend)(view, sel_registerName("layer"));
                    if (layer) {
                        SEL selBW = sel_registerName("setBorderWidth:");
                        if ([layer respondsToSelector:selBW]) {
                            ((void (*)(id, SEL, CGFloat))objc_msgSend)(layer, selBW, (CGFloat)borderW);
                        }
                        SEL selBC = sel_registerName("setBorderColor:");
                        if ([layer respondsToSelector:selBC]) {
                            id uiCol = kido_sui_uicolor_from_rgba(border.r, border.g, border.b, border.a);
                            if (uiCol && [uiCol respondsToSelector:sel_registerName("CGColor")]) {
                                void *cg = ((void *(*)(id, SEL))objc_msgSend)(uiCol, sel_registerName("CGColor"));
                                ((void (*)(id, SEL, void *))objc_msgSend)(layer, selBC, cg);
                            }
                            [uiCol release];
                        }
                    }
                }
            }
        }
    }
    return (NSObject *)view;
}

KSUI_HIDDEN
NSObject *kido_sui_ui_make_box(CGRect frame, kido_sui_rgba_t bg, double radius, double alpha, bool hidden) {
    kido_sui_rgba_t zero = { 0.0, 0.0, 0.0, 0.0 };
    return kido_sui_ui_make_styled_box(frame, bg, zero, 0.0, radius, alpha, hidden, false);
}

#if !defined(KIDO_SWIFTUI_HOST_TEST)
static CGFloat ksui_uifont_weight_for_idx(int32_t idx) {
    switch (idx) {
    case 0: return -0.80; /* ultraLight */
    case 1: return -0.60; /* thin */
    case 2: return -0.40; /* light */
    case 3: return  0.00; /* regular */
    case 4: return  0.23; /* medium */
    case 5: return  0.30; /* semibold */
    case 6: return  0.40; /* bold */
    case 7: return  0.56; /* heavy */
    default: return 0.62; /* black */
    }
}
#endif

KSUI_HIDDEN
NSObject *kido_sui_ui_make_label_ex(CGRect frame, const char *text, double fontSize,
                                    int32_t weightIdx, int32_t designIdx, kido_sui_rgba_t fg,
                                    int32_t lineLimit, int32_t alignment) {
    NSObject *ret = nil;
    @autoreleasepool {
        Class cls = objc_getClass("UILabel");
        if (!cls) {
            return nil;
        }
        id lbl = ((id (*)(id, SEL, CGRect))objc_msgSend)(
            ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc")),
            sel_registerName("initWithFrame:"), frame);
        if (lbl) {
            if ([lbl respondsToSelector:sel_registerName("setText:")]) {
                ((void (*)(id, SEL, id))objc_msgSend)(lbl, sel_registerName("setText:"), ksui_nsstring(text));
            }
            id color = kido_sui_uicolor_from_rgba(fg.r, fg.g, fg.b, fg.a);
            if (color && [lbl respondsToSelector:sel_registerName("setTextColor:")]) {
                ((void (*)(id, SEL, id))objc_msgSend)(lbl, sel_registerName("setTextColor:"), color);
            }
            [color release];
            if ([lbl respondsToSelector:sel_registerName("setNumberOfLines:")]) {
                ((void (*)(id, SEL, NSInteger))objc_msgSend)(lbl, sel_registerName("setNumberOfLines:"), (NSInteger)(lineLimit >= 0 ? lineLimit : 0));
            }
            if ([lbl respondsToSelector:sel_registerName("setTextAlignment:")]) {
                ((void (*)(id, SEL, NSInteger))objc_msgSend)(lbl, sel_registerName("setTextAlignment:"), (NSInteger)alignment);
            }
#if !defined(KIDO_SWIFTUI_HOST_TEST)
            Class fontCls = objc_getClass("UIFont");
            if (fontCls && isfinite(fontSize) && fontSize > 0.0) {
                id font = nil;
                CGFloat w = ksui_uifont_weight_for_idx(weightIdx);
                SEL selMono = sel_registerName("monospacedSystemFontOfSize:weight:");
                SEL selSysW = sel_registerName("systemFontOfSize:weight:");
                SEL selBold = sel_registerName("boldSystemFontOfSize:");
                SEL selSys = sel_registerName("systemFontOfSize:");
                if (designIdx == 3 && [fontCls respondsToSelector:selMono]) {
                    font = ((id (*)(id, SEL, CGFloat, CGFloat))objc_msgSend)((id)fontCls, selMono, (CGFloat)fontSize, w);
                } else if ([fontCls respondsToSelector:selSysW]) {
                    font = ((id (*)(id, SEL, CGFloat, CGFloat))objc_msgSend)((id)fontCls, selSysW, (CGFloat)fontSize, w);
                } else if (weightIdx >= 6 && [fontCls respondsToSelector:selBold]) {
                    font = ((id (*)(id, SEL, CGFloat))objc_msgSend)((id)fontCls, selBold, (CGFloat)fontSize);
                } else if ([fontCls respondsToSelector:selSys]) {
                    font = ((id (*)(id, SEL, CGFloat))objc_msgSend)((id)fontCls, selSys, (CGFloat)fontSize);
                }
                if (font && [lbl respondsToSelector:sel_registerName("setFont:")]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(lbl, sel_registerName("setFont:"), font);
                }
            }
#else
            (void)fontSize;
            (void)weightIdx;
            (void)designIdx;
#endif
            ret = (NSObject *)lbl;
        }
    }
    return ret;
}

KSUI_HIDDEN
NSObject *kido_sui_ui_make_label(CGRect frame, const char *text, double fontSize,
                                 int32_t weightIdx, kido_sui_rgba_t fg, int32_t lineLimit) {
    return kido_sui_ui_make_label_ex(frame, text, fontSize, weightIdx, 0, fg, lineLimit, 0);
}

KSUI_HIDDEN
NSObject *kido_sui_ui_make_button_ex(CGRect frame, const char *title, kido_sui_rgba_t fg,
                                     bool hasChild, void (^action)(void)) {
    NSObject *ret = nil;
    @autoreleasepool {
        Class cls = objc_getClass("UIButton");
        if (!cls) {
            return nil;
        }
        id btn = nil;
        SEL selType = sel_registerName("buttonWithType:");
        if ([cls respondsToSelector:selType]) {
            btn = [((id (*)(id, SEL, NSInteger))objc_msgSend)((id)cls, selType, 1) retain];
        } else {
            btn = ((id (*)(id, SEL, CGRect))objc_msgSend)(
                ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc")),
                sel_registerName("initWithFrame:"), frame);
        }
        if (btn) {
            if ([btn respondsToSelector:sel_registerName("setFrame:")]) {
                ((void (*)(id, SEL, CGRect))objc_msgSend)(btn, sel_registerName("setFrame:"), frame);
            }
            NSString *nsTitle = ksui_nsstring(title);
            if ([btn respondsToSelector:sel_registerName("setAccessibilityLabel:")] && nsTitle.length > 0) {
                ((void (*)(id, SEL, id))objc_msgSend)(btn, sel_registerName("setAccessibilityLabel:"), nsTitle);
            }
            if (!hasChild && [btn respondsToSelector:sel_registerName("setTitle:forState:")]) {
                ((void (*)(id, SEL, id, NSUInteger))objc_msgSend)(
                    btn, sel_registerName("setTitle:forState:"), nsTitle, 0UL);
            }
            id color = kido_sui_uicolor_from_rgba(fg.r, fg.g, fg.b, fg.a);
            if (color && [btn respondsToSelector:sel_registerName("setTitleColor:forState:")]) {
                ((void (*)(id, SEL, id, NSUInteger))objc_msgSend)(
                    btn, sel_registerName("setTitleColor:forState:"), color, 0UL);
            }
            [color release];
            KidoSuiActionProxy *proxy = [[KidoSuiActionProxy alloc] initWithTap:action];
            objc_setAssociatedObject(btn, &kSuiActionAssocKey, proxy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if ([btn respondsToSelector:sel_registerName("addTarget:action:forControlEvents:")]) {
                ((void (*)(id, SEL, id, SEL, NSUInteger))objc_msgSend)(
                    btn, sel_registerName("addTarget:action:forControlEvents:"),
                    proxy, @selector(handleTap:), 1UL << 6);
            }
            [proxy release];
            ret = (NSObject *)btn;
        }
    }
    return ret;
}

KSUI_HIDDEN
NSObject *kido_sui_ui_make_button(CGRect frame, const char *title, kido_sui_rgba_t fg, void (^action)(void)) {
    return kido_sui_ui_make_button_ex(frame, title, fg, false, action);
}

KSUI_HIDDEN
NSObject *kido_sui_ui_make_textfield(CGRect frame, const char *text, const char *placeholder,
                                     void (^onChange)(const char *)) {
    NSObject *ret = nil;
    @autoreleasepool {
        Class cls = objc_getClass("UITextField");
        if (!cls) {
            return nil;
        }
        id tf = ((id (*)(id, SEL, CGRect))objc_msgSend)(
            ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc")),
            sel_registerName("initWithFrame:"), frame);
        if (!tf) {
            return nil;
        }
        if ([tf respondsToSelector:sel_registerName("setText:")]) {
            ((void (*)(id, SEL, id))objc_msgSend)(tf, sel_registerName("setText:"), ksui_nsstring(text));
        }
        if ([tf respondsToSelector:sel_registerName("setPlaceholder:")]) {
            ((void (*)(id, SEL, id))objc_msgSend)(tf, sel_registerName("setPlaceholder:"), ksui_nsstring(placeholder));
        }
        KidoSuiActionProxy *proxy = [[KidoSuiActionProxy alloc] initWithText:onChange];
        objc_setAssociatedObject(tf, &kSuiActionAssocKey, proxy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if ([tf respondsToSelector:sel_registerName("addTarget:action:forControlEvents:")]) {
            ((void (*)(id, SEL, id, SEL, NSUInteger))objc_msgSend)(
                tf, sel_registerName("addTarget:action:forControlEvents:"),
                proxy, @selector(handleTextChange:), 1UL << 17);
        }
        [proxy release];
        ret = (NSObject *)tf;
    }
    return ret;
}

KSUI_HIDDEN
NSObject *kido_sui_ui_make_scrollview(CGRect frame, CGSize contentSize) {
    Class cls = objc_getClass("UIScrollView");
    if (!cls) {
        return nil;
    }
    id sv = ((id (*)(id, SEL, CGRect))objc_msgSend)(
        ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc")),
        sel_registerName("initWithFrame:"), frame);
    if (sv && [sv respondsToSelector:sel_registerName("setContentSize:")]) {
        ((void (*)(id, SEL, CGSize))objc_msgSend)(sv, sel_registerName("setContentSize:"), contentSize);
    }
    return (NSObject *)sv;
}

KSUI_HIDDEN
NSObject *kido_sui_ui_make_image_tinted(CGRect frame, id uiImage, const char *sysName, kido_sui_rgba_t tint) {
    NSObject *ret = nil;
    @autoreleasepool {
        Class ivCls = objc_getClass("UIImageView");
        if (!ivCls) {
            return nil;
        }
        id img = uiImage;
        if (!img && sysName) {
            Class imgCls = objc_getClass("UIImage");
            if (imgCls && [imgCls respondsToSelector:sel_registerName("systemImageNamed:")]) {
                img = ((id (*)(id, SEL, id))objc_msgSend)(
                    (id)imgCls, sel_registerName("systemImageNamed:"), ksui_nsstring(sysName));
            }
        }
        id iv = ((id (*)(id, SEL, CGRect))objc_msgSend)(
            ((id (*)(id, SEL))objc_msgSend)((id)ivCls, sel_registerName("alloc")),
            sel_registerName("initWithFrame:"), frame);
        if (iv) {
            if (img && [iv respondsToSelector:sel_registerName("setImage:")]) {
                ((void (*)(id, SEL, id))objc_msgSend)(iv, sel_registerName("setImage:"), img);
            }
            id color = kido_sui_uicolor_from_rgba(tint.r, tint.g, tint.b, tint.a);
            if (color && [iv respondsToSelector:sel_registerName("setTintColor:")]) {
                ((void (*)(id, SEL, id))objc_msgSend)(iv, sel_registerName("setTintColor:"), color);
            }
            [color release];
            ret = (NSObject *)iv;
        }
    }
    return ret;
}

KSUI_HIDDEN
NSObject *kido_sui_ui_make_image(CGRect frame, id uiImage, const char *sysName) {
    kido_sui_rgba_t defTint = { 0.92, 0.93, 0.96, 1.0 };
    return kido_sui_ui_make_image_tinted(frame, uiImage, sysName, defTint);
}

KSUI_HIDDEN
void kido_sui_ui_remove_subview(id view) {
    if (view && [view respondsToSelector:sel_registerName("removeFromSuperview")]) {
        ((void (*)(id, SEL))objc_msgSend)(view, sel_registerName("removeFromSuperview"));
    }
}

KSUI_HIDDEN
void kido_sui_ui_add_subview(id parent, id child) {
    if (parent && child && [parent respondsToSelector:sel_registerName("addSubview:")]) {
        ((void (*)(id, SEL, id))objc_msgSend)(parent, sel_registerName("addSubview:"), child);
    }
}

KSUI_HIDDEN
void kido_sui_ui_bring_to_front(id parent, id child) {
    if (parent && child && [parent respondsToSelector:sel_registerName("bringSubviewToFront:")]) {
        ((void (*)(id, SEL, id))objc_msgSend)(parent, sel_registerName("bringSubviewToFront:"), child);
    }
}

KSUI_HIDDEN
void kido_sui_ui_set_frame(id view, CGRect frame) {
    if (view && [view respondsToSelector:sel_registerName("setFrame:")]) {
        ((void (*)(id, SEL, CGRect))objc_msgSend)(view, sel_registerName("setFrame:"), frame);
    }
}

typedef struct { CGFloat top, left, bottom, right; } ksui_edge_insets_t;

KSUI_HIDDEN
void kido_sui_ui_get_safe_area_insets(id view, double *top, double *left, double *bottom, double *right) {
    if (top) *top = 0.0;
    if (left) *left = 0.0;
    if (bottom) *bottom = 0.0;
    if (right) *right = 0.0;
    if (!view) return;
    SEL sel = sel_registerName("safeAreaInsets");
    if ([view respondsToSelector:sel]) {
        ksui_edge_insets_t ins = ((ksui_edge_insets_t (*)(id, SEL))objc_msgSend)(view, sel);
        if (top && isfinite((double)ins.top)) *top = (double)ins.top;
        if (left && isfinite((double)ins.left)) *left = (double)ins.left;
        if (bottom && isfinite((double)ins.bottom)) *bottom = (double)ins.bottom;
        if (right && isfinite((double)ins.right)) *right = (double)ins.right;
    }
}

KSUI_HIDDEN
void kido_sui_ui_trigger_button(id button) {
    if (!button) {
        return;
    }
    id proxy = [objc_getAssociatedObject(button, &kSuiActionAssocKey) retain];
    if (proxy && [proxy respondsToSelector:@selector(handleTap:)]) {
        [proxy handleTap:button];
    }
    [proxy release];
}

KSUI_HIDDEN
void kido_sui_ui_trigger_textfield(id field, const char *newText) {
    if (!field) {
        return;
    }
    @autoreleasepool {
        if (newText && [field respondsToSelector:sel_registerName("setText:")]) {
            ((void (*)(id, SEL, id))objc_msgSend)(field, sel_registerName("setText:"), ksui_nsstring(newText));
        }
        id proxy = [objc_getAssociatedObject(field, &kSuiActionAssocKey) retain];
        if (proxy && [proxy respondsToSelector:@selector(handleTextChange:)]) {
            [proxy handleTextChange:field];
        }
        [proxy release];
    }
}
