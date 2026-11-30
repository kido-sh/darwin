/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef KIDO_SWIFTUI_HELPERS_H
#define KIDO_SWIFTUI_HELPERS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#if __has_feature(modules)
@import Foundation;
@import CoreGraphics;
#else
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct kido_sui_rgba {
    double r;
    double g;
    double b;
    double a;
} kido_sui_rgba_t;

/* Thread-safe non-recursive mutex, thread ID, & monotonic ID generator */
void * _Nonnull kido_sui_mutex_create(void);
void kido_sui_mutex_destroy(void * _Nonnull m);
void kido_sui_mutex_lock(void * _Nonnull m);
void kido_sui_mutex_unlock(void * _Nonnull m);
uint64_t kido_sui_next_id(void);
uint64_t kido_sui_thread_id(void);
const void * _Nullable kido_sui_lookup_mangled_type(const uint8_t * _Nonnull nameStart,
                                                    size_t nameLength,
                                                    const void * _Nullable context,
                                                    const void * _Nullable genericArgs);

/* Coalesced main-queue async trampoline */
void kido_sui_main_async(void (* _Nonnull fn)(void * _Nullable ctx), void * _Nullable ctx);
bool kido_sui_is_main_thread(void);

/* Color conversions (bridged dynamically to NSColor and UIColor) */
kido_sui_rgba_t kido_sui_rgba_from_nscolor(id _Nullable color);
kido_sui_rgba_t kido_sui_rgba_from_uicolor(id _Nullable color);
kido_sui_rgba_t kido_sui_rgba_from_named_color(const char * _Nonnull name, id _Nullable bundle, bool * _Nullable outFound);
bool kido_sui_ui_is_dark_mode(void);
NSObject * _Nullable kido_sui_nscolor_from_rgba(double r, double g, double b, double a)
    __attribute__((ns_returns_retained));
NSObject * _Nullable kido_sui_uicolor_from_rgba(double r, double g, double b, double a)
    __attribute__((ns_returns_retained));

/* UserDefaults backing for @AppStorage */
NSObject * _Nonnull kido_sui_ud_standard(void);
bool kido_sui_ud_has_key(id _Nonnull ud, const char * _Nonnull key);
bool kido_sui_ud_get_bool(id _Nonnull ud, const char * _Nonnull key, bool fallback);
int64_t kido_sui_ud_get_int(id _Nonnull ud, const char * _Nonnull key, int64_t fallback);
double kido_sui_ud_get_double(id _Nonnull ud, const char * _Nonnull key, double fallback);
char * _Nullable kido_sui_ud_copy_utf8(id _Nonnull ud, const char * _Nonnull key);
void kido_sui_ud_set_bool(id _Nonnull ud, const char * _Nonnull key, bool val);
void kido_sui_ud_set_int(id _Nonnull ud, const char * _Nonnull key, int64_t val);
void kido_sui_ud_set_double(id _Nonnull ud, const char * _Nonnull key, double val);
void kido_sui_ud_set_string(id _Nonnull ud, const char * _Nonnull key, const char * _Nullable val);

/* Bundle localization helper */
char * _Nonnull kido_sui_localized_copy_utf8(id _Nullable bundle,
                                             const char * _Nonnull key,
                                             const char * _Nullable table);
void kido_sui_free_utf8(char * _Nullable ptr);

/* NSItemProvider helper for DropInfo */
bool kido_sui_item_provider_conforms(id _Nonnull provider, const char * _Nonnull uti);

/* Native AppKit view factory & updater */
NSObject * _Nullable kido_sui_ak_make_box(CGRect frame, kido_sui_rgba_t bg, double radius, double alpha, bool hidden)
    __attribute__((ns_returns_retained));
NSObject * _Nullable kido_sui_ak_make_label(CGRect frame, const char * _Nonnull text, double fontSize, int32_t weightIdx, kido_sui_rgba_t fg)
    __attribute__((ns_returns_retained));
NSObject * _Nullable kido_sui_ak_make_button(CGRect frame, const char * _Nonnull title, void (^ _Nonnull action)(void))
    __attribute__((ns_returns_retained));
NSObject * _Nullable kido_sui_ak_make_toggle(CGRect frame, const char * _Nonnull title, bool isOn, void (^ _Nonnull onChange)(bool))
    __attribute__((ns_returns_retained));
NSObject * _Nullable kido_sui_ak_make_textfield(CGRect frame, const char * _Nonnull text, const char * _Nonnull placeholder, void (^ _Nonnull onChange)(const char * _Nonnull))
    __attribute__((ns_returns_retained));
void kido_sui_ak_apply_style(id _Nonnull view, CGRect frame, bool hasBg, kido_sui_rgba_t bg, double radius, double alpha, bool hidden, bool clip);
void kido_sui_ak_set_frame(id _Nonnull view, CGRect frame);
void kido_sui_ak_remove_subview(id _Nonnull view);
void kido_sui_ak_add_subview(id _Nonnull parent, id _Nonnull child);
void kido_sui_ak_bring_to_front(id _Nonnull parent, id _Nonnull child);
void kido_sui_ak_set_needs_display(id _Nonnull view);
void kido_sui_ak_run_app(id _Nonnull rootView, const char * _Nonnull title, double width, double height);

/* Native UIKit view factory & updater */
NSObject * _Nullable kido_sui_ui_make_box(CGRect frame, kido_sui_rgba_t bg, double radius, double alpha, bool hidden)
    __attribute__((ns_returns_retained));
NSObject * _Nullable kido_sui_ui_make_styled_box(CGRect frame, kido_sui_rgba_t bg, kido_sui_rgba_t border, double borderW, double radius, double alpha, bool hidden, bool hitTest)
    __attribute__((ns_returns_retained));
NSObject * _Nullable kido_sui_ui_make_label(CGRect frame, const char * _Nonnull text, double fontSize, int32_t weightIdx, kido_sui_rgba_t fg, int32_t lineLimit)
    __attribute__((ns_returns_retained));
NSObject * _Nullable kido_sui_ui_make_label_ex(CGRect frame, const char * _Nonnull text, double fontSize, int32_t weightIdx, int32_t designIdx, kido_sui_rgba_t fg, int32_t lineLimit, int32_t alignment)
    __attribute__((ns_returns_retained));
NSObject * _Nullable kido_sui_ui_make_button(CGRect frame, const char * _Nonnull title, kido_sui_rgba_t fg, void (^ _Nonnull action)(void))
    __attribute__((ns_returns_retained));
NSObject * _Nullable kido_sui_ui_make_button_ex(CGRect frame, const char * _Nonnull title, kido_sui_rgba_t fg, bool hasChild, void (^ _Nonnull action)(void))
    __attribute__((ns_returns_retained));
NSObject * _Nullable kido_sui_ui_make_textfield(CGRect frame, const char * _Nonnull text, const char * _Nonnull placeholder, void (^ _Nonnull onChange)(const char * _Nonnull))
    __attribute__((ns_returns_retained));
NSObject * _Nullable kido_sui_ui_make_scrollview(CGRect frame, CGSize contentSize)
    __attribute__((ns_returns_retained));
NSObject * _Nullable kido_sui_ui_make_image(CGRect frame, id _Nullable uiImage, const char * _Nullable sysName)
    __attribute__((ns_returns_retained));
NSObject * _Nullable kido_sui_ui_make_image_tinted(CGRect frame, id _Nullable uiImage, const char * _Nullable sysName, kido_sui_rgba_t tint)
    __attribute__((ns_returns_retained));
void kido_sui_ui_apply_style(id _Nonnull view, CGRect frame, bool hasBg, kido_sui_rgba_t bg, double radius, double alpha, bool hidden, bool clip, bool hitTest);
void kido_sui_ui_remove_subview(id _Nonnull view);
void kido_sui_ui_add_subview(id _Nonnull parent, id _Nonnull child);
void kido_sui_ui_bring_to_front(id _Nonnull parent, id _Nonnull child);
void kido_sui_ui_set_frame(id _Nonnull view, CGRect frame);
void kido_sui_ui_get_safe_area_insets(id _Nonnull view, double * _Nonnull top, double * _Nonnull left, double * _Nonnull bottom, double * _Nonnull right);
void kido_sui_ui_trigger_button(id _Nonnull button);
void kido_sui_ak_trigger_button(id _Nonnull button);
void kido_sui_ui_trigger_textfield(id _Nonnull field, const char * _Nonnull newText);
void kido_sui_ak_trigger_textfield(id _Nonnull field, const char * _Nonnull newText);

#ifdef __cplusplus
}
#endif

#endif /* KIDO_SWIFTUI_HELPERS_H */
