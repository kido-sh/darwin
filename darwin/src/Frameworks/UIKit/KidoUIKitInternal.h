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

#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#if __has_feature(objc_arc)
#define KUI_RETAIN(x)           (x)
#define KUI_HOLD_LOCAL(n, x)    __attribute__((objc_precise_lifetime)) id n = (x)
#define KUI_DROP_LOCAL(n)       do { (void)(n); } while (0)
#define KUI_RELEASE(x)          do { (void)(x); } while (0)
#define KUI_AUTORELEASE(x)      (x)
#define KUI_COPY(x)             [(x) copy]
#define KUI_SUPER_DEALLOC()     do {} while (0)
#define KUI_BRIDGE_CAST(T, x)   ((__bridge T)(x))
#else
#define KUI_RETAIN(x)           ([(x) retain])
#define KUI_HOLD_LOCAL(n, x)    id n = [(x) retain]
#define KUI_DROP_LOCAL(n)       do { [(n) release]; } while (0)
#define KUI_RELEASE(x)          do { [(x) release]; } while (0)
#define KUI_AUTORELEASE(x)      ([(x) autorelease])
#define KUI_COPY(x)             ([(x) copy])
#define KUI_SUPER_DEALLOC()     ([super dealloc])
#define KUI_BRIDGE_CAST(T, x)   ((T)(x))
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
    CGContextRef (*retainContext)(CGContextRef);
    void (*releaseContext)(CGContextRef);
    CGImageRef (*bitmapCreateImage)(CGContextRef);
    void *(*bitmapGetData)(CGContextRef);
    size_t (*bitmapGetWidth)(CGContextRef);
    size_t (*bitmapGetHeight)(CGContextRef);
    size_t (*bitmapGetBytesPerRow)(CGContextRef);
    void (*ctxFillRect)(CGContextRef, CGRect);
    void (*ctxClearRect)(CGContextRef, CGRect);
    void (*ctxStrokeRect)(CGContextRef, CGRect);
    void (*ctxClipToRect)(CGContextRef, CGRect);
    void (*ctxSetRGBFill)(CGContextRef, CGFloat, CGFloat, CGFloat, CGFloat);
    void (*ctxSetRGBStroke)(CGContextRef, CGFloat, CGFloat, CGFloat, CGFloat);
    void (*ctxSetLineWidth)(CGContextRef, CGFloat);
    void (*ctxSetLineCap)(CGContextRef, int32_t);
    void (*ctxSetLineJoin)(CGContextRef, int32_t);
    void (*ctxSetAlpha)(CGContextRef, CGFloat);
    void (*ctxBeginPath)(CGContextRef);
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
    void (*ctxSetTextMatrix)(CGContextRef, CGAffineTransform);
    void (*ctxSetTextPosition)(CGContextRef, CGFloat, CGFloat);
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

typedef struct kido_ui_ct_vtable {
    int probed;
    CFTypeRef (*lineCreateWithAttrStr)(CFAttributedStringRef);
    void (*lineDraw)(CFTypeRef, CGContextRef);
    double (*lineGetTypographicBounds)(CFTypeRef, CGFloat *, CGFloat *, CGFloat *);
    CFTypeRef (*fontCreateWithName)(CFStringRef, CGFloat, const CGAffineTransform *);
    CFStringRef fontAttrName;
    CFStringRef fgColorAttrName;
} kido_ui_ct_vtable_t;
#pragma clang diagnostic pop

enum {
    kUiMaxTreeDepth = 128u,
};

static inline double kui_clamp_d(double v, double lo, double hi, double fallback)
{
    if (!isfinite(v))
        return fallback;
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

static inline int32_t kui_clamp_i32(double v, double fallback)
{
    double c = kui_clamp_d(v, -2147483000.0, 2147483000.0, fallback);
    return (int32_t)llround(c);
}

NS_ASSUME_NONNULL_BEGIN

const kido_ui_cg_vtable_t *kui_cg(void);
const kido_ui_ct_vtable_t *kui_ct(void);

/* Map KMTL/Yozora wire modifier bits to Apple UIKeyModifierFlags bits. */
UIKeyModifierFlags kui_map_modifiers(uint32_t rawMods);
/* Map macOS virtual keycode (Carbon kVK_*) to Apple UIKeyboardHIDUsage (USB HID 0x07). */
UIKIT_EXPORT NSInteger kui_hid_usage_for_vk(uint16_t vk);

/* Yozora clipboard bridge hook provided by KidoUIWindowApp.m */
void kui_yozora_offer_clipboard(NSString *uti, NSData *payload);

/* Internal helpers across UIKit translation units */

@class UILayoutGuide, UIKeyboardLayoutGuide, UITextInputAssistantItem, UIPopoverPresentationController;
@class UISceneSizeRestrictions, UIWindowSceneGeometry, UITitlebar;

@interface NSValue (KidoUIGeometry)
+ (NSValue *)valueWithCGPoint:(CGPoint)point;
+ (NSValue *)valueWithCGSize:(CGSize)size;
+ (NSValue *)valueWithCGRect:(CGRect)rect;
@property (nonatomic, readonly) CGPoint CGPointValue;
@property (nonatomic, readonly) CGSize CGSizeValue;
@property (nonatomic, readonly) CGRect CGRectValue;
@end

@interface UIColor ()
+ (nullable UIColor *)colorNamed:(NSString *)name;
+ (nullable UIColor *)colorNamed:(NSString *)name
                        inBundle:(nullable NSBundle *)bundle
   compatibleWithTraitCollection:(nullable UITraitCollection *)traitCollection;
- (instancetype)initWithDynamicProvider:(UIColor *(^)(UITraitCollection *traitCollection))dynamicProvider;
+ (UIColor *)systemGroupedBackgroundColor;
+ (UIColor *)secondarySystemGroupedBackgroundColor;
+ (UIColor *)tertiarySystemGroupedBackgroundColor;
+ (UIColor *)placeholderTextColor;
+ (UIColor *)systemFillColor;
+ (UIColor *)secondarySystemFillColor;
+ (UIColor *)tertiarySystemFillColor;
+ (UIColor *)quaternarySystemFillColor;
@end

@interface UIScreen ()
@property (nonatomic, readonly) id coordinateSpace;
- (CGPoint)convertPoint:(CGPoint)point toCoordinateSpace:(id)coordinateSpace;
- (CGPoint)convertPoint:(CGPoint)point fromCoordinateSpace:(id)coordinateSpace;
- (CGRect)convertRect:(CGRect)rect toCoordinateSpace:(id)coordinateSpace;
- (CGRect)convertRect:(CGRect)rect fromCoordinateSpace:(id)coordinateSpace;
- (void)kidoUpdateWithLogicalWidth:(CGFloat)w height:(CGFloat)h scale:(CGFloat)scale maxFPS:(NSInteger)fps;
@end

@interface UIPasteboard ()
@property (nonatomic, copy, nullable) NSArray *itemProviders;
- (BOOL)containsPasteboardTypes:(NSArray *)pasteboardTypes;
@end

@interface UIGestureRecognizer ()
@property (nonatomic, copy, nullable) NSArray *allowedTouchTypes;
@end

@interface UITextLoupeSession ()
- (void)moveToPoint:(CGPoint)point withCaretRect:(CGRect)caretRect trackingCaret:(BOOL)tracksCaret;
@end

UIKIT_EXPORT
@interface UITextInputAssistantItem : NSObject
@property (nonatomic, copy) NSArray *leadingBarButtonGroups;
@property (nonatomic, copy) NSArray *trailingBarButtonGroups;
@end

UIKIT_EXPORT
@interface UILayoutGuide : NSObject
@property (nonatomic, assign, nullable) UIView *owningView;
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, readonly) CGRect layoutFrame;
@property (nonatomic, readonly) id leadingAnchor;
@property (nonatomic, readonly) id trailingAnchor;
@property (nonatomic, readonly) id leftAnchor;
@property (nonatomic, readonly) id rightAnchor;
@property (nonatomic, readonly) id topAnchor;
@property (nonatomic, readonly) id bottomAnchor;
@property (nonatomic, readonly) id widthAnchor;
@property (nonatomic, readonly) id heightAnchor;
@property (nonatomic, readonly) id centerXAnchor;
@property (nonatomic, readonly) id centerYAnchor;
@end

UIKIT_EXPORT
@interface UIKeyboardLayoutGuide : UILayoutGuide
@property (nonatomic) BOOL followsUndockedKeyboard;
@end

UIKIT_EXPORT
@interface UIPopoverPresentationController : NSObject
@property (nonatomic, assign, nullable) UIView *sourceView;
@property (nonatomic) CGRect sourceRect;
@property (nonatomic) NSUInteger permittedArrowDirections;
@end

@interface UIResponder ()
@property (nonatomic, readonly, retain, nullable) UIView *inputAccessoryView;
@property (nonatomic, readonly, retain) UITextInputAssistantItem *inputAssistantItem;
- (void)reloadInputViews;
@end

@interface UIView ()
@property (nonatomic) BOOL insetsLayoutMarginsFromSafeArea;
@property (nonatomic) BOOL preservesSuperviewLayoutMargins;
@property (nonatomic, readonly, retain) UILayoutGuide *safeAreaLayoutGuide;
@property (nonatomic, readonly, retain) UIKeyboardLayoutGuide *keyboardLayoutGuide;
@property (nonatomic) UIUserInterfaceStyle overrideUserInterfaceStyle;
@property (nonatomic, readonly) NSInteger effectiveUserInterfaceLayoutDirection;
@property (nonatomic, retain, nullable) id focusEffect;
@property (nonatomic, readonly) id coordinateSpace;
@property (nonatomic, readonly) id leadingAnchor;
@property (nonatomic, readonly) id trailingAnchor;
@property (nonatomic, readonly) id leftAnchor;
@property (nonatomic, readonly) id rightAnchor;
@property (nonatomic, readonly) id topAnchor;
@property (nonatomic, readonly) id bottomAnchor;
@property (nonatomic, readonly) id widthAnchor;
@property (nonatomic, readonly) id heightAnchor;
@property (nonatomic, readonly) id centerXAnchor;
@property (nonatomic, readonly) id centerYAnchor;
@property (nonatomic, readonly, copy) NSArray *constraints;
@property (nonatomic, copy, nullable) NSString *accessibilityValue;
- (void)addConstraint:(id)constraint;
- (void)removeConstraint:(id)constraint;
- (void)setContentHuggingPriority:(float)priority forAxis:(NSInteger)axis;
- (float)contentHuggingPriorityForAxis:(NSInteger)axis;
- (void)setContentCompressionResistancePriority:(float)priority forAxis:(NSInteger)axis;
- (float)contentCompressionResistancePriorityForAxis:(NSInteger)axis;
- (BOOL)drawViewHierarchyInRect:(CGRect)rect afterScreenUpdates:(BOOL)afterUpdates;
- (CGPoint)convertPoint:(CGPoint)point toCoordinateSpace:(id)coordinateSpace;
- (CGPoint)convertPoint:(CGPoint)point fromCoordinateSpace:(id)coordinateSpace;
- (CGRect)convertRect:(CGRect)rect toCoordinateSpace:(id)coordinateSpace;
- (CGRect)convertRect:(CGRect)rect fromCoordinateSpace:(id)coordinateSpace;
+ (void)animateWithDuration:(NSTimeInterval)duration
                      delay:(NSTimeInterval)delay
                    options:(NSUInteger)options
                 animations:(void (^)(void))animations
                 completion:(void (^ _Nullable)(BOOL finished))completion;
+ (void)animateWithDuration:(NSTimeInterval)duration
                      delay:(NSTimeInterval)delay
     usingSpringWithDamping:(CGFloat)dampingRatio
      initialSpringVelocity:(CGFloat)velocity
                    options:(NSUInteger)options
                 animations:(void (^)(void))animations
                 completion:(void (^ _Nullable)(BOOL finished))completion;
@end

@interface UIButton ()
@property (nonatomic) BOOL showsMenuAsPrimaryAction;
@property (nonatomic, copy, nullable) UIMenu *menu;
@end

@interface UICollectionView ()
@property (nonatomic, assign, nullable) id dropDelegate;
@property (nonatomic) BOOL allowsMultipleSelection;
@end

@interface UITextField ()
@property (nonatomic, copy, nullable) NSAttributedString *attributedText;
@property (nonatomic, assign, nullable) id inputDelegate;
@property (nonatomic) NSInteger borderStyle;
@property (nonatomic) NSInteger clearButtonMode;
@property (nonatomic) NSInteger autocapitalizationType;
@property (nonatomic) NSInteger autocorrectionType;
@property (nonatomic) NSInteger spellCheckingType;
@property (nonatomic) NSInteger smartQuotesType;
@property (nonatomic) NSInteger smartDashesType;
@property (nonatomic) NSInteger smartInsertDeleteType;
@property (nonatomic) NSInteger inlinePredictionType;
@property (nonatomic) NSInteger returnKeyType;
@property (nonatomic) BOOL enablesReturnKeyAutomatically;
- (nullable UITextPosition *)closestPositionToPoint:(CGPoint)point;
@end

@interface UIViewController ()
@property (nonatomic, readonly, getter=isBeingPresented) BOOL beingPresented;
@property (nonatomic, readonly, getter=isBeingDismissed) BOOL beingDismissed;
@property (nonatomic) NSInteger modalTransitionStyle;
@property (nonatomic, readonly, nullable) UIPopoverPresentationController *popoverPresentationController;
@property (nonatomic, readonly, nullable) id transitionCoordinator;
@end

UIKIT_EXPORT
@interface UISceneSizeRestrictions : NSObject
@property (nonatomic) CGSize minimumSize;
@property (nonatomic) CGSize maximumSize;
@property (nonatomic) BOOL allowsFullScreen;
@end

UIKIT_EXPORT
@interface UIWindowSceneGeometry : NSObject <NSCopying>
@property (nonatomic, readonly) CGRect systemFrame;
@end

UIKIT_EXPORT
@interface UITitlebar : NSObject
@property (nonatomic) NSInteger titleVisibility;
@property (nonatomic, retain, nullable) id toolbar;
@property (nonatomic) NSInteger toolbarStyle;
@property (nonatomic) NSInteger separatorStyle;
@end

@interface UIWindowScene ()
@property (nonatomic, readonly, nullable) UISceneSizeRestrictions *sizeRestrictions;
@property (nonatomic, readonly) UIWindowSceneGeometry *effectiveGeometry;
@end

@interface UIImage (KidoInternal)
- (instancetype)initWithKidoRGBA8Bytes:(const uint8_t * _Nullable)rgba
                                 width:(uint32_t)w
                                height:(uint32_t)h
                                 scale:(CGFloat)scale
                               cgImage:(nullable CGImageRef)cgImg;
- (BOOL)kidoCopyRGBA8Pixels:(uint8_t * _Nullable * _Nonnull)outPixels width:(uint32_t *)outW height:(uint32_t *)outH;
- (void)kidoDrawInRect:(CGRect)rect withTintColor:(nullable UIColor *)tint inContext:(CGContextRef)ctx;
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
@property (nonatomic) BOOL kidoReachedWindow;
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

@interface UIFocusSystem (KidoInternal)
+ (void)kidoClearFocusedItemIfMatches:(id)item;
@end

@interface UIView (KidoInternal)
- (void)kidoSetWindow:(nullable UIWindow *)window;
- (void)kidoSetNextResponderController:(nullable UIViewController *)vc;
- (nullable UIViewController *)kidoNextResponderController;
- (void)kidoSetSafeAreaInsets:(UIEdgeInsets)insets;
- (void)kidoSetTraitCollection:(UITraitCollection *)tc;
- (void)kidoMarkWindowDirty;
- (void)kidoSolveLayoutConstraints;
- (void)kidoLayoutConstraintDidActivate:(id)constraint;
- (void)kidoLayoutConstraintDidDeactivate:(id)constraint;
- (nullable CAIOSurfaceLayer *)kidoFindIOSurfaceLayer;
- (nullable CAIOSurfaceLayer *)kidoFindIOSurfaceLayerDepth:(uint32_t)depth;
- (void)kidoRenderIntoCGContext:(CGContextRef)ctx;
- (void)kidoRenderIntoCGContext:(CGContextRef)ctx depth:(uint32_t)depth;
@end

@interface UITitlebar (KidoInternal)
- (void)kidoSetWindowScene:(nullable UIWindowScene *)scene;
@end

@interface UIWindow (KidoInternal)
- (void)kidoSetFirstResponder:(nullable UIResponder *)responder;
- (void)kidoClearFirstResponderIfMatches:(UIResponder *)responder;
- (void)kidoViewWillDetach:(UIView *)view;
- (void)kidoClearWindowScene:(UIWindowScene *)scene;
- (void)kidoTitlebarDidChange;
- (void)kidoMarkNeedsComposite;
- (BOOL)kidoNeedsComposite;
- (NSUInteger)kidoSoftwareRenderCount;
- (void)kidoCompositeWithClient:(id)cli surfaceID:(uint32_t)surfID;
- (uint32_t)kidoYozoraWindowID;
- (uint32_t)kidoSubsurfaceWindowID;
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
- (void)kidoFlattenIntoYozoraItems:(NSMutableData *)itemsBuf
                            titles:(NSMutableArray *)titles
                          idToElem:(NSMutableDictionary *)idMap
                          parentID:(uint32_t)parentID
                            nextID:(uint32_t *)nextID
                             depth:(uint32_t)depth;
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
- (void)kidoClearResponderIfMatches:(UIResponder *)responder;
- (void)kidoRegisterScene:(UIScene *)scene;
- (nullable id)kidoYozoraClient;
- (void)kidoEnsureYozoraConnected;
- (void)kidoRunMainLoop;
@end

UIColor * _Nullable KidoUILookupCarColorAtPath(NSString *name, NSString *carPath);

NS_ASSUME_NONNULL_END

#endif /* KIDO_UIKIT_INTERNAL_H */
