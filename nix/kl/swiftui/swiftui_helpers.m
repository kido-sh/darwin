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
#include <objc/message.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#define KSUI_HIDDEN __attribute__((visibility("hidden")))

static void ksui_ensure_appkit(void) {
#if !defined(KIDO_SWIFTUI_HOST_TEST)
    if (!objc_getClass("NSApplication")) {
        (void)dlopen("/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
                     RTLD_LAZY | RTLD_GLOBAL);
    }
#endif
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
    if (_tapBlock) {
        _tapBlock();
    }
}

- (void)handleToggle:(id)sender {
    if (_boolBlock) {
        bool isOn = false;
        SEL selState = sel_registerName("state");
        if (sender && [sender respondsToSelector:selState]) {
            NSInteger st = ((NSInteger (*)(id, SEL))objc_msgSend)(sender, selState);
            isOn = (st != 0);
        }
        _boolBlock(isOn);
    }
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

/* --- Main-queue coalesced dispatch --- */

KSUI_HIDDEN
void kido_sui_main_async(void (*fn)(void *ctx), void *ctx) {
    dispatch_async_f(dispatch_get_main_queue(), ctx, fn);
}

KSUI_HIDDEN
bool kido_sui_is_main_thread(void) {
    return pthread_main_np() != 0;
}

/* --- Runtime issues OSLog --- */

KSUI_HIDDEN
NSObject *kido_sui_runtime_issues_log(void) {
    Class logCls = objc_getClass("OS_os_log");
    if (logCls) {
        SEL selCreate = sel_registerName("new");
        static NSObject *s_log = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            s_log = ((NSObject *(*)(id, SEL))objc_msgSend)((id)logCls, selCreate);
        });
        if (s_log) {
            return s_log;
        }
    }
    static NSObject *s_fallback = nil;
    static dispatch_once_t onceFallback;
    dispatch_once(&onceFallback, ^{
        s_fallback = [[NSObject alloc] init];
    });
    return s_fallback;
}

/* --- NSColor / UIColor dynamic RGBA bridge --- */

KSUI_HIDDEN
kido_sui_rgba_t kido_sui_rgba_from_nscolor(id color) {
    kido_sui_rgba_t out = { 0.0, 0.0, 0.0, 1.0 };
    if (!color) {
        return out;
    }
    id target = color;
    Class csCls = objc_getClass("NSColorSpace");
    SEL selSRGB = sel_registerName("sRGBColorSpace");
    SEL selUsingCS = sel_registerName("colorUsingColorSpace:");
    if (csCls && [csCls respondsToSelector:selSRGB] && [target respondsToSelector:selUsingCS]) {
        id srgb = ((id (*)(id, SEL))objc_msgSend)((id)csCls, selSRGB);
        if (srgb) {
            id conv = ((id (*)(id, SEL, id))objc_msgSend)(target, selUsingCS, srgb);
            if (conv) {
                target = conv;
            }
        }
    }
    SEL selGet = sel_registerName("getRed:green:blue:alpha:");
    if ([target respondsToSelector:selGet]) {
        CGFloat r = 0, g = 0, b = 0, a = 1;
        ((void (*)(id, SEL, CGFloat *, CGFloat *, CGFloat *, CGFloat *))objc_msgSend)(
            target, selGet, &r, &g, &b, &a);
        out.r = (double)r;
        out.g = (double)g;
        out.b = (double)b;
        out.a = (double)a;
        return out;
    }
    SEL selR = sel_registerName("redComponent");
    SEL selG = sel_registerName("greenComponent");
    SEL selB = sel_registerName("blueComponent");
    SEL selA = sel_registerName("alphaComponent");
    if ([target respondsToSelector:selR] && [target respondsToSelector:selA]) {
        out.r = (double)((CGFloat (*)(id, SEL))objc_msgSend)(target, selR);
        out.g = (double)((CGFloat (*)(id, SEL))objc_msgSend)(target, selG);
        out.b = (double)((CGFloat (*)(id, SEL))objc_msgSend)(target, selB);
        out.a = (double)((CGFloat (*)(id, SEL))objc_msgSend)(target, selA);
    }
    return out;
}

KSUI_HIDDEN
kido_sui_rgba_t kido_sui_rgba_from_uicolor(id color) {
    kido_sui_rgba_t out = { 0.0, 0.0, 0.0, 1.0 };
    if (!color) {
        return out;
    }
    SEL selGet = sel_registerName("getRed:green:blue:alpha:");
    if ([color respondsToSelector:selGet]) {
        CGFloat r = 0, g = 0, b = 0, a = 1;
        BOOL ok = ((BOOL (*)(id, SEL, CGFloat *, CGFloat *, CGFloat *, CGFloat *))objc_msgSend)(
            color, selGet, &r, &g, &b, &a);
        if (ok) {
            out.r = (double)r;
            out.g = (double)g;
            out.b = (double)b;
            out.a = (double)a;
        }
    }
    return out;
}

KSUI_HIDDEN
NSObject *kido_sui_nscolor_from_rgba(double r, double g, double b, double a) {
    Class cls = objc_getClass("NSColor");
    if (!cls) {
        ksui_ensure_appkit();
        cls = objc_getClass("NSColor");
    }
    if (cls) {
        SEL selSRGB = sel_registerName("colorWithSRGBRed:green:blue:alpha:");
        if ([cls respondsToSelector:selSRGB]) {
            id c = ((id (*)(id, SEL, CGFloat, CGFloat, CGFloat, CGFloat))objc_msgSend)(
                (id)cls, selSRGB, (CGFloat)r, (CGFloat)g, (CGFloat)b, (CGFloat)a);
            if (c) {
                return (NSObject *)[c retain];
            }
        }
        SEL selRed = sel_registerName("colorWithRed:green:blue:alpha:");
        if ([cls respondsToSelector:selRed]) {
            id c = ((id (*)(id, SEL, CGFloat, CGFloat, CGFloat, CGFloat))objc_msgSend)(
                (id)cls, selRed, (CGFloat)r, (CGFloat)g, (CGFloat)b, (CGFloat)a);
            if (c) {
                return (NSObject *)[c retain];
            }
        }
    }
    return [[NSObject alloc] init];
}

KSUI_HIDDEN
NSObject *kido_sui_uicolor_from_rgba(double r, double g, double b, double a) {
    Class cls = objc_getClass("UIColor");
    if (cls) {
        SEL selRed = sel_registerName("colorWithRed:green:blue:alpha:");
        if ([cls respondsToSelector:selRed]) {
            id c = ((id (*)(id, SEL, CGFloat, CGFloat, CGFloat, CGFloat))objc_msgSend)(
                (id)cls, selRed, (CGFloat)r, (CGFloat)g, (CGFloat)b, (CGFloat)a);
            if (c) {
                return (NSObject *)[c retain];
            }
        }
    }
    return [[NSObject alloc] init];
}

/* --- UserDefaults backing --- */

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
    static NSObject *s_fallback = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s_fallback = [[NSMutableDictionary alloc] init];
    });
    return s_fallback;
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
    NSString *k = ksui_nsstring(key);
    SEL sel = sel_registerName("objectForKey:");
    if ([ud respondsToSelector:sel]) {
        return ((id (*)(id, SEL, id))objc_msgSend)(ud, sel, k) != nil;
    }
    return false;
}

KSUI_HIDDEN
bool kido_sui_ud_get_bool(id ud, const char *key, bool fallback) {
    if (!kido_sui_ud_has_key(ud, key)) {
        return fallback;
    }
    NSString *k = ksui_nsstring(key);
    SEL sel = sel_registerName("boolForKey:");
    if ([ud respondsToSelector:sel]) {
        return ((BOOL (*)(id, SEL, id))objc_msgSend)(ud, sel, k) != NO;
    }
    id v = ((id (*)(id, SEL, id))objc_msgSend)(ud, sel_registerName("objectForKey:"), k);
    return [v respondsToSelector:sel_registerName("boolValue")]
        ? (((BOOL (*)(id, SEL))objc_msgSend)(v, sel_registerName("boolValue")) != NO)
        : fallback;
}

KSUI_HIDDEN
int64_t kido_sui_ud_get_int(id ud, const char *key, int64_t fallback) {
    if (!kido_sui_ud_has_key(ud, key)) {
        return fallback;
    }
    NSString *k = ksui_nsstring(key);
    SEL sel = sel_registerName("integerForKey:");
    if ([ud respondsToSelector:sel]) {
        return (int64_t)((NSInteger (*)(id, SEL, id))objc_msgSend)(ud, sel, k);
    }
    id v = ((id (*)(id, SEL, id))objc_msgSend)(ud, sel_registerName("objectForKey:"), k);
    return [v respondsToSelector:sel_registerName("longLongValue")]
        ? ((int64_t (*)(id, SEL))objc_msgSend)(v, sel_registerName("longLongValue"))
        : fallback;
}

KSUI_HIDDEN
double kido_sui_ud_get_double(id ud, const char *key, double fallback) {
    if (!kido_sui_ud_has_key(ud, key)) {
        return fallback;
    }
    NSString *k = ksui_nsstring(key);
    SEL sel = sel_registerName("doubleForKey:");
    if ([ud respondsToSelector:sel]) {
        return ((double (*)(id, SEL, id))objc_msgSend)(ud, sel, k);
    }
    id v = ((id (*)(id, SEL, id))objc_msgSend)(ud, sel_registerName("objectForKey:"), k);
    return [v respondsToSelector:sel_registerName("doubleValue")]
        ? ((double (*)(id, SEL))objc_msgSend)(v, sel_registerName("doubleValue"))
        : fallback;
}

KSUI_HIDDEN
char *kido_sui_ud_copy_utf8(id ud, const char *key) {
    if (!kido_sui_ud_has_key(ud, key)) {
        return NULL;
    }
    NSString *k = ksui_nsstring(key);
    NSString *ns = nil;
    SEL sel = sel_registerName("stringForKey:");
    if ([ud respondsToSelector:sel]) {
        ns = ((NSString *(*)(id, SEL, id))objc_msgSend)(ud, sel, k);
    } else {
        id v = ((id (*)(id, SEL, id))objc_msgSend)(ud, sel_registerName("objectForKey:"), k);
        if ([v isKindOfClass:[NSString class]]) {
            ns = (NSString *)v;
        }
    }
    if (!ns) {
        return NULL;
    }
    const char *utf8 = [ns UTF8String];
    return utf8 ? strdup(utf8) : NULL;
}

KSUI_HIDDEN
void kido_sui_ud_set_bool(id ud, const char *key, bool val) {
    if (!ud || !key) {
        return;
    }
    NSString *k = ksui_nsstring(key);
    SEL sel = sel_registerName("setBool:forKey:");
    if ([ud respondsToSelector:sel]) {
        ((void (*)(id, SEL, BOOL, id))objc_msgSend)(ud, sel, val ? YES : NO, k);
    } else if ([ud respondsToSelector:sel_registerName("setObject:forKey:")]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(ud, sel_registerName("setObject:forKey:"),
            [NSNumber numberWithBool:val ? YES : NO], k);
    }
}

KSUI_HIDDEN
void kido_sui_ud_set_int(id ud, const char *key, int64_t val) {
    if (!ud || !key) {
        return;
    }
    NSString *k = ksui_nsstring(key);
    SEL sel = sel_registerName("setInteger:forKey:");
    if ([ud respondsToSelector:sel]) {
        ((void (*)(id, SEL, NSInteger, id))objc_msgSend)(ud, sel, (NSInteger)val, k);
    } else if ([ud respondsToSelector:sel_registerName("setObject:forKey:")]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(ud, sel_registerName("setObject:forKey:"),
            [NSNumber numberWithLongLong:val], k);
    }
}

KSUI_HIDDEN
void kido_sui_ud_set_double(id ud, const char *key, double val) {
    if (!ud || !key) {
        return;
    }
    NSString *k = ksui_nsstring(key);
    SEL sel = sel_registerName("setDouble:forKey:");
    if ([ud respondsToSelector:sel]) {
        ((void (*)(id, SEL, double, id))objc_msgSend)(ud, sel, val, k);
    } else if ([ud respondsToSelector:sel_registerName("setObject:forKey:")]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(ud, sel_registerName("setObject:forKey:"),
            [NSNumber numberWithDouble:val], k);
    }
}

KSUI_HIDDEN
void kido_sui_ud_set_string(id ud, const char *key, const char *val) {
    if (!ud || !key) {
        return;
    }
    NSString *k = ksui_nsstring(key);
    if (!val) {
        SEL selRm = sel_registerName("removeObjectForKey:");
        if ([ud respondsToSelector:selRm]) {
            ((void (*)(id, SEL, id))objc_msgSend)(ud, selRm, k);
        }
        return;
    }
    NSString *s = ksui_nsstring(val);
    SEL sel = sel_registerName("setObject:forKey:");
    if ([ud respondsToSelector:sel]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(ud, sel, s, k);
    }
}

/* --- Bundle localization & NSItemProvider --- */

KSUI_HIDDEN
char *kido_sui_localized_copy_utf8(id bundle, const char *key, const char *table) {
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
    return strdup(utf8 ? utf8 : "");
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
    SEL sel = sel_registerName("hasItemConformingToTypeIdentifier:");
    if ([provider respondsToSelector:sel]) {
        return ((BOOL (*)(id, SEL, id))objc_msgSend)(provider, sel, ksui_nsstring(uti)) != NO;
    }
    return false;
}

/* --- Shared CALayer style helper --- */

static void ksui_apply_layer_style(id layer, bool hasBg, id cgColorOwner, double radius, bool clip) {
    if (!layer) {
        return;
    }
    if (hasBg && cgColorOwner) {
        SEL selCG = sel_registerName("CGColor");
        SEL selSetBG = sel_registerName("setBackgroundColor:");
        if ([cgColorOwner respondsToSelector:selCG] && [layer respondsToSelector:selSetBG]) {
            void *cg = ((void *(*)(id, SEL))objc_msgSend)(cgColorOwner, selCG);
            ((void (*)(id, SEL, void *))objc_msgSend)(layer, selSetBG, cg);
        }
    }
    SEL selRad = sel_registerName("setCornerRadius:");
    if ([layer respondsToSelector:selRad]) {
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(layer, selRad, (CGFloat)radius);
    }
    SEL selMasks = sel_registerName("setMasksToBounds:");
    if ([layer respondsToSelector:selMasks]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(layer, selMasks, (clip || radius > 0.0) ? YES : NO);
    }
}

/* --- Native AppKit builders --- */

KSUI_HIDDEN
void kido_sui_ak_apply_style(id view, CGRect frame, bool hasBg, kido_sui_rgba_t bg,
                             double radius, double alpha, bool hidden, bool clip) {
    if (!view) {
        return;
    }
    SEL selFrame = sel_registerName("setFrame:");
    if ([view respondsToSelector:selFrame]) {
        ((void (*)(id, SEL, CGRect))objc_msgSend)(view, selFrame, frame);
    }
    SEL selAlpha = sel_registerName("setAlphaValue:");
    if ([view respondsToSelector:selAlpha]) {
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(view, selAlpha, (CGFloat)alpha);
    }
    SEL selHidden = sel_registerName("setHidden:");
    if ([view respondsToSelector:selHidden]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(view, selHidden, hidden ? YES : NO);
    }
    if (hasBg || radius > 0.0 || clip) {
        SEL selWants = sel_registerName("setWantsLayer:");
        if ([view respondsToSelector:selWants]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(view, selWants, YES);
        }
        SEL selLayer = sel_registerName("layer");
        if ([view respondsToSelector:selLayer]) {
            id layer = ((id (*)(id, SEL))objc_msgSend)(view, selLayer);
            id nsColor = hasBg ? kido_sui_nscolor_from_rgba(bg.r, bg.g, bg.b, bg.a) : nil;
            ksui_apply_layer_style(layer, hasBg, nsColor, radius, clip);
            [nsColor release];
        }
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
    if (!lbl) {
        return nil;
    }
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
    if ([lbl respondsToSelector:sel_registerName("setTextColor:")]) {
        ((void (*)(id, SEL, id))objc_msgSend)(lbl, sel_registerName("setTextColor:"), color);
    }
    [color release];
    Class fontCls = objc_getClass("NSFont");
    if (fontCls && fontSize > 0.0) {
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
    return (NSObject *)lbl;
}

KSUI_HIDDEN
NSObject *kido_sui_ak_make_button(CGRect frame, const char *title, void (^action)(void)) {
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
    }
    [proxy release];
    return (NSObject *)btn;
}

KSUI_HIDDEN
NSObject *kido_sui_ak_make_toggle(CGRect frame, const char *title, bool isOn, void (^onChange)(bool)) {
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
    }
    if (btn) {
        objc_setAssociatedObject(btn, &kSuiActionAssocKey, proxy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if ([btn respondsToSelector:sel_registerName("setFrame:")]) {
            ((void (*)(id, SEL, CGRect))objc_msgSend)(btn, sel_registerName("setFrame:"), frame);
        }
        if ([btn respondsToSelector:sel_registerName("setState:")]) {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(btn, sel_registerName("setState:"), isOn ? 1 : 0);
        }
    }
    [proxy release];
    return (NSObject *)btn;
}

KSUI_HIDDEN
NSObject *kido_sui_ak_make_textfield(CGRect frame, const char *text, const char *placeholder,
                                     void (^onChange)(const char *)) {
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
    [proxy release];
    return (NSObject *)tf;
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
    id proxy = objc_getAssociatedObject(button, &kSuiActionAssocKey);
    if (proxy && [proxy respondsToSelector:@selector(handleTap:)]) {
        [proxy handleTap:button];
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
    id app = ((id (*)(id, SEL))objc_msgSend)((id)appCls, sel_registerName("sharedApplication"));
    if ([app respondsToSelector:sel_registerName("setActivationPolicy:")]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(app, sel_registerName("setActivationPolicy:"), 0);
    }
    CGRect rect = { { 100.0, 100.0 }, { width > 0 ? width : 800.0, height > 0 ? height : 600.0 } };
    id win = ((id (*)(id, SEL, CGRect, NSUInteger, NSUInteger, BOOL))objc_msgSend)(
        ((id (*)(id, SEL))objc_msgSend)((id)winCls, sel_registerName("alloc")),
        sel_registerName("initWithContentRect:styleMask:backing:defer:"),
        rect, 15UL, 2UL, NO);
    if (win) {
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

/* --- Native UIKit builders --- */

KSUI_HIDDEN
void kido_sui_ui_apply_style(id view, CGRect frame, bool hasBg, kido_sui_rgba_t bg,
                             double radius, double alpha, bool hidden, bool clip, bool hitTest) {
    if (!view) {
        return;
    }
    if ([view respondsToSelector:sel_registerName("setFrame:")]) {
        ((void (*)(id, SEL, CGRect))objc_msgSend)(view, sel_registerName("setFrame:"), frame);
    }
    if ([view respondsToSelector:sel_registerName("setAlpha:")]) {
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(view, sel_registerName("setAlpha:"), (CGFloat)alpha);
    }
    if ([view respondsToSelector:sel_registerName("setHidden:")]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(view, sel_registerName("setHidden:"), hidden ? YES : NO);
    }
    if ([view respondsToSelector:sel_registerName("setClipsToBounds:")]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(view, sel_registerName("setClipsToBounds:"), (clip || radius > 0.0) ? YES : NO);
    }
    if ([view respondsToSelector:sel_registerName("setUserInteractionEnabled:")]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(view, sel_registerName("setUserInteractionEnabled:"), hitTest ? YES : NO);
    }
    id uiColor = nil;
    if (hasBg) {
        uiColor = kido_sui_uicolor_from_rgba(bg.r, bg.g, bg.b, bg.a);
        if ([view respondsToSelector:sel_registerName("setBackgroundColor:")]) {
            ((void (*)(id, SEL, id))objc_msgSend)(view, sel_registerName("setBackgroundColor:"), uiColor);
        }
    }
    if (radius > 0.0 || clip) {
        if ([view respondsToSelector:sel_registerName("layer")]) {
            id layer = ((id (*)(id, SEL))objc_msgSend)(view, sel_registerName("layer"));
            ksui_apply_layer_style(layer, false, nil, radius, clip);
        }
    }
    [uiColor release];
}

KSUI_HIDDEN
NSObject *kido_sui_ui_make_box(CGRect frame, kido_sui_rgba_t bg, double radius, double alpha, bool hidden) {
    Class cls = objc_getClass("UIView");
    if (!cls) {
        return nil;
    }
    id view = ((id (*)(id, SEL, CGRect))objc_msgSend)(
        ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc")),
        sel_registerName("initWithFrame:"), frame);
    if (view) {
        kido_sui_ui_apply_style(view, frame, bg.a > 0.0, bg, radius, alpha, hidden, radius > 0.0, true);
    }
    return (NSObject *)view;
}

KSUI_HIDDEN
NSObject *kido_sui_ui_make_label(CGRect frame, const char *text, double fontSize,
                                 int32_t weightIdx, kido_sui_rgba_t fg, int32_t lineLimit) {
    Class cls = objc_getClass("UILabel");
    if (!cls) {
        return nil;
    }
    id lbl = ((id (*)(id, SEL, CGRect))objc_msgSend)(
        ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc")),
        sel_registerName("initWithFrame:"), frame);
    if (!lbl) {
        return nil;
    }
    if ([lbl respondsToSelector:sel_registerName("setText:")]) {
        ((void (*)(id, SEL, id))objc_msgSend)(lbl, sel_registerName("setText:"), ksui_nsstring(text));
    }
    id color = kido_sui_uicolor_from_rgba(fg.r, fg.g, fg.b, fg.a);
    if ([lbl respondsToSelector:sel_registerName("setTextColor:")]) {
        ((void (*)(id, SEL, id))objc_msgSend)(lbl, sel_registerName("setTextColor:"), color);
    }
    [color release];
    if ([lbl respondsToSelector:sel_registerName("setNumberOfLines:")]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(lbl, sel_registerName("setNumberOfLines:"), (NSInteger)(lineLimit >= 0 ? lineLimit : 0));
    }
    Class fontCls = objc_getClass("UIFont");
    if (fontCls && fontSize > 0.0) {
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
    return (NSObject *)lbl;
}

KSUI_HIDDEN
NSObject *kido_sui_ui_make_button(CGRect frame, const char *title, kido_sui_rgba_t fg, void (^action)(void)) {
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
    if (!btn) {
        return nil;
    }
    if ([btn respondsToSelector:sel_registerName("setFrame:")]) {
        ((void (*)(id, SEL, CGRect))objc_msgSend)(btn, sel_registerName("setFrame:"), frame);
    }
    if ([btn respondsToSelector:sel_registerName("setTitle:forState:")]) {
        ((void (*)(id, SEL, id, NSUInteger))objc_msgSend)(
            btn, sel_registerName("setTitle:forState:"), ksui_nsstring(title), 0UL);
    }
    id color = kido_sui_uicolor_from_rgba(fg.r, fg.g, fg.b, fg.a);
    if ([btn respondsToSelector:sel_registerName("setTitleColor:forState:")]) {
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
    return (NSObject *)btn;
}

KSUI_HIDDEN
NSObject *kido_sui_ui_make_textfield(CGRect frame, const char *text, const char *placeholder,
                                     void (^onChange)(const char *)) {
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
    [proxy release];
    return (NSObject *)tf;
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
NSObject *kido_sui_ui_make_image(CGRect frame, id uiImage, const char *sysName) {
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
    if (iv && img && [iv respondsToSelector:sel_registerName("setImage:")]) {
        ((void (*)(id, SEL, id))objc_msgSend)(iv, sel_registerName("setImage:"), img);
    }
    return (NSObject *)iv;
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
void kido_sui_ui_set_frame(id view, CGRect frame) {
    if (view && [view respondsToSelector:sel_registerName("setFrame:")]) {
        ((void (*)(id, SEL, CGRect))objc_msgSend)(view, sel_registerName("setFrame:"), frame);
    }
}

KSUI_HIDDEN
void kido_sui_ui_trigger_button(id button) {
    if (!button) {
        return;
    }
    id proxy = objc_getAssociatedObject(button, &kSuiActionAssocKey);
    if (proxy && [proxy respondsToSelector:@selector(handleTap:)]) {
        [proxy handleTap:button];
    }
}
