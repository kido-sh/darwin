/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Internal declarations and MRC/ARC helpers for clean-room Catalyst UIKit.
 */
#pragma once
#ifndef KIDO_UIKIT_INTERNAL_H
#define KIDO_UIKIT_INTERNAL_H

#define KIDO_UIKIT_BUILDING_INTERNAL 1
#import "../QuartzCore/KidoQuartzCoreInternal.h"
#import "Headers/UIKit.h"
#include "../Yozora/yozora_proto.h"
#include "../Suisei/suisei_ir.h"

#include <dlfcn.h>
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#if __has_feature(objc_arc)
#define KUI_RETAIN(x)         (x)
#define KUI_HOLD(x)           do { (void)(x); } while (0)
#define KUI_RELEASE(x)        do { (void)(x); } while (0)
#define KUI_AUTORELEASE(x)    (x)
#define KUI_COPY(x)           [(x) copy]
#define KUI_SUPER_DEALLOC()   do {} while (0)
#define KUI_BRIDGE_CAST(T, x) ((__bridge T)(x))
#else
#define KUI_RETAIN(x)         ([(x) retain])
#define KUI_HOLD(x)           do { [(x) retain]; } while (0)
#define KUI_RELEASE(x)        do { [(x) release]; } while (0)
#define KUI_AUTORELEASE(x)    ([(x) autorelease])
#define KUI_COPY(x)           ([(x) copy])
#define KUI_SUPER_DEALLOC()   ([super dealloc])
#define KUI_BRIDGE_CAST(T, x) ((T)(x))
#endif

/* Inline geometry literals avoid hard symbol dependencies on weak-linked CoreGraphics. */
#define KUI_POINT_ZERO  ((CGPoint){0.0, 0.0})
#define KUI_SIZE_ZERO   ((CGSize){0.0, 0.0})
#define KUI_RECT_ZERO   ((CGRect){{0.0, 0.0}, {0.0, 0.0}})
#define KUI_XFORM_IDENT ((CGAffineTransform){1.0, 0.0, 0.0, 1.0, 0.0, 0.0})

/* Weak-linked CoreGraphics / IOSurface / Yozora dynamic probes so UIKit runs
 * full native Metal/Yozora/CoreGraphics in desktop images and degrades cleanly
 * in headless images where optional GUI frameworks are absent. */
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnullability-completeness"
typedef struct kido_ui_cg_vtable {
    int probed;
    CGColorSpaceRef (*createDeviceRGB)(void);
    void (*releaseColorSpace)(CGColorSpaceRef);
    CGColorRef (*createColor)(CGColorSpaceRef, const CGFloat *);
    void (*releaseColor)(CGColorRef);
    CGColorRef (*retainColor)(CGColorRef);
    const CGFloat *(*colorGetComponents)(CGColorRef);
    size_t (*colorGetNumComponents)(CGColorRef);
    CGContextRef (*createBitmapCtx)(void *, size_t, size_t, size_t, size_t, CGColorSpaceRef, uint32_t);
    void (*releaseContext)(CGContextRef);
    CGImageRef (*bitmapCreateImage)(CGContextRef);
    void *(*bitmapGetData)(CGContextRef);
    size_t (*bitmapGetWidth)(CGContextRef);
    size_t (*bitmapGetHeight)(CGContextRef);
    size_t (*bitmapGetBytesPerRow)(CGContextRef);
    void (*ctxFillRect)(CGContextRef, CGRect);
    void (*ctxStrokeRect)(CGContextRef, CGRect);
    void (*ctxClipToRect)(CGContextRef, CGRect);
    void (*ctxSetRGBFill)(CGContextRef, CGFloat, CGFloat, CGFloat, CGFloat);
    void (*ctxSetRGBStroke)(CGContextRef, CGFloat, CGFloat, CGFloat, CGFloat);
    void (*ctxSetLineWidth)(CGContextRef, CGFloat);
    void (*ctxAddPath)(CGContextRef, CGPathRef);
    void (*ctxFillPath)(CGContextRef);
    void (*ctxEOFillPath)(CGContextRef);
    void (*ctxStrokePath)(CGContextRef);
    void (*ctxClip)(CGContextRef);
    void (*ctxEOClip)(CGContextRef);
    void (*ctxDrawImage)(CGContextRef, CGRect, CGImageRef);
    void (*ctxSaveGState)(CGContextRef);
    void (*ctxRestoreGState)(CGContextRef);
    void (*ctxScaleCTM)(CGContextRef, CGFloat, CGFloat);
    void (*ctxTranslateCTM)(CGContextRef, CGFloat, CGFloat);
    CGMutablePathRef (*pathCreateMutable)(void);
    CGMutablePathRef (*pathCreateMutableCopy)(CGPathRef);
    void (*pathRelease)(CGPathRef);
    void (*pathMoveTo)(CGMutablePathRef, const CGAffineTransform *, CGFloat, CGFloat);
    void (*pathAddLineTo)(CGMutablePathRef, const CGAffineTransform *, CGFloat, CGFloat);
    void (*pathAddCurveTo)(CGMutablePathRef, const CGAffineTransform *, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat);
    void (*pathAddQuadTo)(CGMutablePathRef, const CGAffineTransform *, CGFloat, CGFloat, CGFloat, CGFloat);
    void (*pathAddArc)(CGMutablePathRef, const CGAffineTransform *, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, bool);
    void (*pathAddRect)(CGMutablePathRef, const CGAffineTransform *, CGRect);
    void (*pathAddEllipse)(CGMutablePathRef, const CGAffineTransform *, CGRect);
    void (*pathAddPath)(CGMutablePathRef, const CGAffineTransform *, CGPathRef);
    void (*pathCloseSubpath)(CGMutablePathRef);
    CGRect (*pathGetBoundingBox)(CGPathRef);
    bool (*pathIsEmpty)(CGPathRef);
    CGImageRef (*imageRetain)(CGImageRef);
    void (*imageRelease)(CGImageRef);
    size_t (*imageGetWidth)(CGImageRef);
    size_t (*imageGetHeight)(CGImageRef);
} kido_ui_cg_vtable_t;
#pragma clang diagnostic pop

NS_ASSUME_NONNULL_BEGIN

const kido_ui_cg_vtable_t *kui_cg(void);

/* Yozora clipboard bridge hook provided by KidoUIWindowApp.m */
void kui_yozora_offer_clipboard(NSString *uti, NSData *payload);

/* Internal helpers across UIKit translation units */

@interface UIImage (KidoInternal)
- (instancetype)initWithKidoRGBA8Bytes:(const uint8_t * _Nullable)rgba
                                 width:(uint32_t)w
                                height:(uint32_t)h
                                 scale:(CGFloat)scale
                               cgImage:(nullable CGImageRef)cgImg;
- (BOOL)kidoCopyRGBA8Pixels:(uint8_t * _Nullable * _Nonnull)outPixels width:(uint32_t *)outW height:(uint32_t *)outH;
@end

@interface UITouch (KidoInternal)
- (instancetype)initWithKidoWindow:(nullable UIWindow *)window
                              view:(nullable UIView *)view
                          location:(CGPoint)loc
                      prevLocation:(CGPoint)prevLoc
                             phase:(UITouchPhase)phase
                          tapCount:(NSUInteger)tapCount
                         timestamp:(NSTimeInterval)ts;
@end

@interface UIKey (KidoInternal)
- (instancetype)initWithKidoCharacters:(NSString *)chars
                       ignoringModChars:(NSString *)ignChars
                          modifierFlags:(UIKeyModifierFlags)mods
                                keyCode:(NSInteger)keyCode;
@end

@interface UIPress (KidoInternal)
- (instancetype)initWithKidoWindow:(nullable UIWindow *)window
                         responder:(nullable UIResponder *)resp
                               key:(nullable UIKey *)key
                             phase:(UIPressPhase)phase
                         timestamp:(NSTimeInterval)ts;
@end

@interface UIEvent (KidoInternal)
- (instancetype)initWithKidoType:(UIEventType)type
                       timestamp:(NSTimeInterval)ts
                   modifierFlags:(UIKeyModifierFlags)mods
                      buttonMask:(UIEventButtonMask)btnMask
                         touches:(nullable NSSet *)touches;
@end

@interface UIGestureRecognizer (KidoInternal)
- (void)kidoSetView:(nullable UIView *)view;
- (void)kidoSetLocation:(CGPoint)pt;
- (void)kidoInvokeTargets;
@end

@interface UIView (KidoInternal)
- (void)kidoSetWindow:(nullable UIWindow *)window;
- (void)kidoSetNextResponderController:(nullable UIViewController *)vc;
- (void)kidoSetSafeAreaInsets:(UIEdgeInsets)insets;
- (void)kidoSetTraitCollection:(UITraitCollection *)tc;
- (nullable CAIOSurfaceLayer *)kidoFindIOSurfaceLayer;
- (void)kidoRenderIntoCGContext:(CGContextRef)ctx;
@end

@interface UIWindow (KidoInternal)
- (void)kidoSetFirstResponder:(nullable UIResponder *)responder;
- (uint32_t)kidoYozoraWindowID;
- (void)kidoHandleYozoraInputEvent:(yz_input_ev_t)ev;
- (void)kidoHandleYozoraWindowConfig:(yz_win_config_t)cfg;
- (void)kidoHandleYozoraIMECommit:(NSString *)text;
- (void)kidoHandleYozoraMenuInvoke:(uint32_t)itemID;
- (void)kidoHandleSuiseiAction:(yz_sem_action_t)act value:(nullable NSString *)value;
- (void)kidoSyncMenusToYozora;
@end

@interface UIMenu (KidoInternal)
- (void)kidoFlattenIntoYozoraItems:(NSMutableData *)itemsBuf
                            titles:(NSMutableArray *)titles
                          idToElem:(NSMutableDictionary *)idMap
                          parentID:(uint32_t)parentID
                            nextID:(uint32_t *)nextID;
@end

@interface UIMenuSystem (KidoInternal)
- (void)kidoSyncToYozoraClient:(id)client windowID:(uint32_t)winID;
- (BOOL)kidoInvokeItemID:(uint32_t)itemID sender:(nullable id)sender;
@end

@interface UIScene (KidoInternal)
- (void)kidoSetActivationState:(UISceneActivationState)state;
@end

@interface UISceneSession (KidoInternal)
- (instancetype)initWithKidoRole:(UISceneSessionRole)role configuration:(UISceneConfiguration *)cfg;
- (void)kidoSetScene:(nullable UIScene *)scene;
@end

@interface UIWindowScene (KidoInternal)
- (void)kidoRegisterWindow:(UIWindow *)window;
- (void)kidoUnregisterWindow:(UIWindow *)window;
- (void)kidoSetKeyWindow:(nullable UIWindow *)window;
@end

@interface UIApplication (KidoInternal)
- (void)kidoRegisterWindow:(UIWindow *)window;
- (void)kidoUnregisterWindow:(UIWindow *)window;
- (void)kidoSetKeyWindow:(nullable UIWindow *)window;
- (void)kidoRegisterScene:(UIScene *)scene;
- (nullable id)kidoYozoraClient;
- (void)kidoEnsureYozoraConnected;
- (void)kidoRunMainLoop;
@end

NS_ASSUME_NONNULL_END

#endif /* KIDO_UIKIT_INTERNAL_H */
