/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Mac Catalyst UIKit.framework public umbrella header.
 */
#pragma once
#ifndef KIDO_UIKIT_H
#define KIDO_UIKIT_H

#import <Foundation/Foundation.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdint.h>
#include <stdbool.h>

#if defined(__has_include)
#if __has_include(<CoreGraphics/CoreGraphics.h>)
#import <CoreGraphics/CoreGraphics.h>
#endif
#if !defined(KIDO_UIKIT_BUILDING_INTERNAL) && __has_include(<QuartzCore/QuartzCore.h>)
#import <QuartzCore/QuartzCore.h>
#endif
#endif

#ifndef UIKIT_EXTERN
#define UIKIT_EXTERN __attribute__((visibility("default"))) extern
#endif

#ifndef UIKIT_EXPORT
#define UIKIT_EXPORT __attribute__((visibility("default")))
#endif

#ifndef KUI_NS_ENUM
#define KUI_NS_ENUM(_type, _name) \
    enum _name : _type _name; \
    enum __attribute__((enum_extensibility(closed))) _name : _type
#endif

#ifndef KUI_NS_OPTIONS
#define KUI_NS_OPTIONS(_type, _name) \
    enum _name : _type _name; \
    enum __attribute__((flag_enum, enum_extensibility(open))) _name : _type
#endif

#ifndef KUI_EXTENSIBLE_STRING_ENUM
#define KUI_EXTENSIBLE_STRING_ENUM __attribute__((swift_wrapper(struct)))
#endif

#ifndef KUI_REFINED_FOR_SWIFT
#define KUI_REFINED_FOR_SWIFT __attribute__((swift_private))
#endif

#ifdef __cplusplus
extern "C" {
#endif

NS_ASSUME_NONNULL_BEGIN

/* --- Basic Geometry Structs --- */

typedef struct UIEdgeInsets {
    CGFloat top;
    CGFloat left;
    CGFloat bottom;
    CGFloat right;
} UIEdgeInsets;

typedef struct NSDirectionalEdgeInsets {
    CGFloat top;
    CGFloat leading;
    CGFloat bottom;
    CGFloat trailing;
} NSDirectionalEdgeInsets;

typedef struct UIOffset {
    CGFloat horizontal;
    CGFloat vertical;
} UIOffset;

UIKIT_EXTERN const UIEdgeInsets UIEdgeInsetsZero;
UIKIT_EXTERN const NSDirectionalEdgeInsets NSDirectionalEdgeInsetsZero;
UIKIT_EXTERN const UIOffset UIOffsetZero;

static inline UIEdgeInsets UIEdgeInsetsMake(CGFloat top, CGFloat left, CGFloat bottom, CGFloat right)
{
    UIEdgeInsets r = { top, left, bottom, right };
    return r;
}

static inline NSDirectionalEdgeInsets NSDirectionalEdgeInsetsMake(
    CGFloat top, CGFloat leading, CGFloat bottom, CGFloat trailing)
{
    NSDirectionalEdgeInsets r = { top, leading, bottom, trailing };
    return r;
}

static inline UIOffset UIOffsetMake(CGFloat horizontal, CGFloat vertical)
{
    UIOffset o = { horizontal, vertical };
    return o;
}

/* --- Enums & Option Sets --- */

typedef uint64_t UIAccessibilityTraits;
typedef NSUInteger UIBackgroundTaskIdentifier;

typedef KUI_NS_OPTIONS(NSUInteger, UIAxis) {
    UIAxisNeither = 0,
    UIAxisHorizontal = 1UL << 0,
    UIAxisVertical = 1UL << 1,
    UIAxisBoth = (UIAxisHorizontal | UIAxisVertical),
};

typedef KUI_NS_OPTIONS(NSInteger, UIKeyModifierFlags) {
    UIKeyModifierAlphaShift = 1L << 16,
    UIKeyModifierShift      = 1L << 17,
    UIKeyModifierControl    = 1L << 18,
    UIKeyModifierAlternate  = 1L << 19,
    UIKeyModifierCommand    = 1L << 20,
    UIKeyModifierNumericPad = 1L << 21,
};

typedef KUI_NS_OPTIONS(NSUInteger, UIMenuElementAttributes) {
    UIMenuElementAttributesDisabled          = 1UL << 0,
    UIMenuElementAttributesDestructive       = 1UL << 1,
    UIMenuElementAttributesHidden            = 1UL << 2,
    UIMenuElementAttributesKeepsMenuPresented = 1UL << 3,
};

typedef KUI_NS_ENUM(NSInteger, UIMenuElementState) {
    UIMenuElementStateOff   = 0,
    UIMenuElementStateOn    = 1,
    UIMenuElementStateMixed = 2,
};

typedef KUI_NS_OPTIONS(NSUInteger, UIMenuOptions) {
    UIMenuOptionsDisplayInline  = 1UL << 0,
    UIMenuOptionsDestructive    = 1UL << 1,
    UIMenuOptionsSingleSelection = 1UL << 5,
    UIMenuOptionsDisplayAsPalette = 1UL << 7,
};

typedef KUI_NS_ENUM(NSInteger, UIMenuElementSize) {
    UIMenuElementSizeSmall     = 0,
    UIMenuElementSizeMedium    = 1,
    UIMenuElementSizeLarge     = 2,
    UIMenuElementSizeAutomatic = -1,
};

typedef KUI_NS_OPTIONS(NSUInteger, UIViewAutoresizing) {
    UIViewAutoresizingNone                 = 0,
    UIViewAutoresizingFlexibleLeftMargin   = 1UL << 0,
    UIViewAutoresizingFlexibleWidth        = 1UL << 1,
    UIViewAutoresizingFlexibleRightMargin  = 1UL << 2,
    UIViewAutoresizingFlexibleTopMargin    = 1UL << 3,
    UIViewAutoresizingFlexibleHeight       = 1UL << 4,
    UIViewAutoresizingFlexibleBottomMargin = 1UL << 5,
};

typedef KUI_NS_ENUM(NSInteger, UIViewContentMode) {
    UIViewContentModeScaleToFill = 0,
    UIViewContentModeScaleAspectFit = 1,
    UIViewContentModeScaleAspectFill = 2,
    UIViewContentModeRedraw = 3,
    UIViewContentModeCenter = 4,
    UIViewContentModeTop = 5,
    UIViewContentModeBottom = 6,
    UIViewContentModeLeft = 7,
    UIViewContentModeRight = 8,
    UIViewContentModeTopLeft = 9,
    UIViewContentModeTopRight = 10,
    UIViewContentModeBottomLeft = 11,
    UIViewContentModeBottomRight = 12,
};

typedef KUI_NS_ENUM(NSInteger, UIUserInterfaceStyle) {
    UIUserInterfaceStyleUnspecified = 0,
    UIUserInterfaceStyleLight       = 1,
    UIUserInterfaceStyleDark        = 2,
};

typedef KUI_NS_ENUM(NSInteger, UIUserInterfaceIdiom) {
    UIUserInterfaceIdiomUnspecified = -1,
    UIUserInterfaceIdiomPhone       = 0,
    UIUserInterfaceIdiomPad         = 1,
    UIUserInterfaceIdiomTV          = 2,
    UIUserInterfaceIdiomCarPlay     = 3,
    UIUserInterfaceIdiomMac         = 5,
};

typedef KUI_NS_ENUM(NSInteger, UIUserInterfaceSizeClass) {
    UIUserInterfaceSizeClassUnspecified = 0,
    UIUserInterfaceSizeClassCompact     = 1,
    UIUserInterfaceSizeClassRegular     = 2,
};

typedef KUI_NS_ENUM(NSInteger, UIGestureRecognizerState) {
    UIGestureRecognizerStatePossible  = 0,
    UIGestureRecognizerStateBegan     = 1,
    UIGestureRecognizerStateChanged   = 2,
    UIGestureRecognizerStateEnded     = 3,
    UIGestureRecognizerStateCancelled = 4,
    UIGestureRecognizerStateFailed    = 5,
    UIGestureRecognizerStateRecognized = UIGestureRecognizerStateEnded,
};

typedef KUI_NS_ENUM(NSInteger, UITouchPhase) {
    UITouchPhaseBegan         = 0,
    UITouchPhaseMoved         = 1,
    UITouchPhaseStationary    = 2,
    UITouchPhaseEnded         = 3,
    UITouchPhaseCancelled     = 4,
    UITouchPhaseRegionEntered = 5,
    UITouchPhaseRegionMoved   = 6,
    UITouchPhaseRegionExited  = 7,
};

typedef KUI_NS_ENUM(NSInteger, UIPressPhase) {
    UIPressPhaseBegan     = 0,
    UIPressPhaseChanged   = 1,
    UIPressPhaseStationary = 2,
    UIPressPhaseEnded     = 3,
    UIPressPhaseCancelled = 4,
};

typedef KUI_NS_ENUM(NSInteger, UIEventType) {
    UIEventTypeTouches = 0,
    UIEventTypeMotion  = 1,
    UIEventTypeRemoteControl = 2,
    UIEventTypePresses = 3,
    UIEventTypeScroll  = 10,
    UIEventTypeHover   = 11,
    UIEventTypeTransform = 14,
};

typedef KUI_NS_OPTIONS(NSInteger, UIEventButtonMask) {
    UIEventButtonMaskPrimary   = 1L << 0,
    UIEventButtonMaskSecondary = 1L << 1,
};

typedef KUI_NS_ENUM(NSInteger, UIBlurEffectStyle) {
    UIBlurEffectStyleExtraLight = 0,
    UIBlurEffectStyleLight      = 1,
    UIBlurEffectStyleDark       = 2,
    UIBlurEffectStyleRegular    = 4,
    UIBlurEffectStyleProminent  = 5,
    UIBlurEffectStyleSystemUltraThinMaterial = 6,
    UIBlurEffectStyleSystemThinMaterial      = 7,
    UIBlurEffectStyleSystemMaterial          = 8,
    UIBlurEffectStyleSystemThickMaterial     = 9,
    UIBlurEffectStyleSystemChromeMaterial    = 10,
};

typedef KUI_NS_ENUM(NSInteger, UIImpactFeedbackStyle) {
    UIImpactFeedbackStyleLight  = 0,
    UIImpactFeedbackStyleMedium = 1,
    UIImpactFeedbackStyleHeavy  = 2,
    UIImpactFeedbackStyleSoft   = 3,
    UIImpactFeedbackStyleRigid  = 4,
};

typedef KUI_NS_ENUM(NSInteger, UINotificationFeedbackType) {
    UINotificationFeedbackTypeSuccess = 0,
    UINotificationFeedbackTypeWarning = 1,
    UINotificationFeedbackTypeError   = 2,
};

typedef KUI_NS_ENUM(NSUInteger, UIDropOperation) {
    UIDropOperationCancel    = 0,
    UIDropOperationForbidden = 1,
    UIDropOperationCopy      = 2,
    UIDropOperationMove      = 3,
};

typedef KUI_NS_ENUM(NSInteger, UISceneActivationState) {
    UISceneActivationStateUnattached         = -1,
    UISceneActivationStateForegroundActive   = 0,
    UISceneActivationStateForegroundInactive = 1,
    UISceneActivationStateBackground         = 2,
};

typedef KUI_NS_ENUM(NSInteger, UIApplicationState) {
    UIApplicationStateActive     = 0,
    UIApplicationStateInactive   = 1,
    UIApplicationStateBackground = 2,
};

typedef KUI_NS_ENUM(NSInteger, UIActivityIndicatorViewStyle) {
    UIActivityIndicatorViewStyleMedium = 100,
    UIActivityIndicatorViewStyleLarge  = 101,
};

typedef KUI_NS_ENUM(NSInteger, UIButtonType) {
    UIButtonTypeCustom = 0,
    UIButtonTypeSystem = 1,
};

typedef KUI_NS_OPTIONS(NSUInteger, UIControlState) {
    UIControlStateNormal      = 0,
    UIControlStateHighlighted = 1UL << 0,
    UIControlStateDisabled    = 1UL << 1,
    UIControlStateSelected    = 1UL << 2,
};

typedef KUI_NS_OPTIONS(NSUInteger, UIControlEvents) {
    UIControlEventTouchDown       = 1UL << 0,
    UIControlEventTouchUpInside   = 1UL << 6,
    UIControlEventValueChanged    = 1UL << 12,
    UIControlEventPrimaryActionTriggered = 1UL << 13,
    UIControlEventEditingChanged  = 1UL << 17,
};

typedef KUI_NS_ENUM(NSInteger, UITextLayoutDirection) {
    UITextLayoutDirectionRight = 2,
    UITextLayoutDirectionLeft  = 3,
    UITextLayoutDirectionUp    = 4,
    UITextLayoutDirectionDown  = 5,
};

typedef KUI_NS_ENUM(NSInteger, UITextStorageDirection) {
    UITextStorageDirectionForward  = 0,
    UITextStorageDirectionBackward = 1,
};

typedef KUI_NS_ENUM(NSInteger, UITextGranularity) {
    UITextGranularityCharacter = 0,
    UITextGranularityWord      = 1,
    UITextGranularitySentence  = 2,
    UITextGranularityParagraph = 3,
    UITextGranularityLine      = 4,
    UITextGranularityDocument  = 5,
};

typedef NSString *UIMenuIdentifier KUI_EXTENSIBLE_STRING_ENUM;
typedef NSString *UIActionIdentifier KUI_EXTENSIBLE_STRING_ENUM;
typedef NSString *UIContentSizeCategory KUI_EXTENSIBLE_STRING_ENUM;
typedef NSString *UIFontTextStyle KUI_EXTENSIBLE_STRING_ENUM;
typedef NSString *UITextContentType KUI_EXTENSIBLE_STRING_ENUM;
typedef NSString *UISceneSessionRole KUI_EXTENSIBLE_STRING_ENUM;

/* --- Global Functions --- */

UIKIT_EXTERN int UIApplicationMain(int argc, char * _Nullable * _Nullable argv,
                                   NSString * _Nullable principalClassName,
                                   NSString * _Nullable delegateClassName);
UIKIT_EXTERN NSString *NSStringFromCGPoint(CGPoint point);
UIKIT_EXTERN NSString *NSStringFromCGRect(CGRect rect);
UIKIT_EXTERN NSString *NSStringFromCGSize(CGSize size);
UIKIT_EXTERN UIEventButtonMask UIEventButtonMaskForButtonNumber(NSInteger buttonNumber);
UIKIT_EXTERN void UIRectFill(CGRect rect);
UIKIT_EXTERN CGContextRef _Nullable UIGraphicsGetCurrentContext(void);
UIKIT_EXTERN void UIGraphicsPushContext(CGContextRef context);
UIKIT_EXTERN void UIGraphicsPopContext(void);

@class UIImage;
UIKIT_EXTERN NSData * _Nullable UIImagePNGRepresentation(UIImage *image);

/* --- Global Constants & Notifications --- */

UIKIT_EXTERN const UIAccessibilityTraits UIAccessibilityTraitUpdatesFrequently;
UIKIT_EXTERN const UIBackgroundTaskIdentifier UIBackgroundTaskInvalid;

UIKIT_EXTERN NSNotificationName const UIApplicationDidBecomeActiveNotification;
UIKIT_EXTERN NSNotificationName const UIApplicationDidEnterBackgroundNotification;
UIKIT_EXTERN NSNotificationName const UIApplicationWillEnterForegroundNotification;
UIKIT_EXTERN NSNotificationName const UIApplicationWillResignActiveNotification;

UIKIT_EXTERN NSNotificationName const UISceneDidActivateNotification;
UIKIT_EXTERN NSNotificationName const UISceneDidEnterBackgroundNotification;
UIKIT_EXTERN NSNotificationName const UISceneWillEnterForegroundNotification;
UIKIT_EXTERN NSNotificationName const UIScreenDidConnectNotification;
UIKIT_EXTERN NSNotificationName const UIScreenDidDisconnectNotification;
UIKIT_EXTERN NSNotificationName const UIWindowDidBecomeKeyNotification;

UIKIT_EXTERN NSNotificationName const UIKeyboardDidChangeFrameNotification;
UIKIT_EXTERN NSNotificationName const UIKeyboardWillChangeFrameNotification;
UIKIT_EXTERN NSString *const UIKeyboardAnimationDurationUserInfoKey;
UIKIT_EXTERN NSString *const UIKeyboardFrameEndUserInfoKey;

UIKIT_EXTERN UIContentSizeCategory const UIContentSizeCategoryExtraSmall;
UIKIT_EXTERN UIContentSizeCategory const UIContentSizeCategorySmall;
UIKIT_EXTERN UIContentSizeCategory const UIContentSizeCategoryMedium;
UIKIT_EXTERN UIContentSizeCategory const UIContentSizeCategoryLarge;
UIKIT_EXTERN UIContentSizeCategory const UIContentSizeCategoryExtraLarge;
UIKIT_EXTERN UIContentSizeCategory const UIContentSizeCategoryExtraExtraLarge;
UIKIT_EXTERN UIContentSizeCategory const UIContentSizeCategoryExtraExtraExtraLarge;
UIKIT_EXTERN UIContentSizeCategory const UIContentSizeCategoryAccessibilityMedium;
UIKIT_EXTERN UIContentSizeCategory const UIContentSizeCategoryAccessibilityLarge;
UIKIT_EXTERN UIContentSizeCategory const UIContentSizeCategoryAccessibilityExtraLarge;
UIKIT_EXTERN UIContentSizeCategory const UIContentSizeCategoryAccessibilityExtraExtraLarge;
UIKIT_EXTERN UIContentSizeCategory const UIContentSizeCategoryAccessibilityExtraExtraExtraLarge;

UIKIT_EXTERN UIFontTextStyle const UIFontTextStyleBody;
UIKIT_EXTERN UIFontTextStyle const UIFontTextStyleCaption1;
UIKIT_EXTERN UIFontTextStyle const UIFontTextStyleCaption2;
UIKIT_EXTERN UIFontTextStyle const UIFontTextStyleFootnote;
UIKIT_EXTERN UIFontTextStyle const UIFontTextStyleHeadline;
UIKIT_EXTERN UIFontTextStyle const UIFontTextStyleLargeTitle;
UIKIT_EXTERN UIFontTextStyle const UIFontTextStyleSubheadline;
UIKIT_EXTERN UIFontTextStyle const UIFontTextStyleTitle3;

UIKIT_EXTERN NSString *const UIKeyInputDelete;
UIKIT_EXTERN NSString *const UIKeyInputDownArrow;
UIKIT_EXTERN NSString *const UIKeyInputEscape;
UIKIT_EXTERN NSString *const UIKeyInputUpArrow;
UIKIT_EXTERN NSString *const UIKeyInputLeftArrow;
UIKIT_EXTERN NSString *const UIKeyInputRightArrow;

UIKIT_EXTERN UIMenuIdentifier const UIMenuAbout;
UIKIT_EXTERN UIMenuIdentifier const UIMenuApplication;
UIKIT_EXTERN UIMenuIdentifier const UIMenuAutoFill;
UIKIT_EXTERN UIMenuIdentifier const UIMenuClose;
UIKIT_EXTERN UIMenuIdentifier const UIMenuDocument;
UIKIT_EXTERN UIMenuIdentifier const UIMenuEdit;
UIKIT_EXTERN UIMenuIdentifier const UIMenuFile;
UIKIT_EXTERN UIMenuIdentifier const UIMenuFind;
UIKIT_EXTERN UIMenuIdentifier const UIMenuFormat;
UIKIT_EXTERN UIMenuIdentifier const UIMenuNewScene;
UIKIT_EXTERN UIMenuIdentifier const UIMenuOpen;
UIKIT_EXTERN UIMenuIdentifier const UIMenuOpenRecent;
UIKIT_EXTERN UIMenuIdentifier const UIMenuPreferences;
UIKIT_EXTERN UIMenuIdentifier const UIMenuSidebar;
UIKIT_EXTERN UIMenuIdentifier const UIMenuView;
UIKIT_EXTERN UIMenuIdentifier const UIMenuWindow;

UIKIT_EXTERN UITextContentType const UITextContentTypeOneTimeCode;

#ifdef __cplusplus
}
#endif

/* --- Forward Declarations & Protocols --- */

@class UIView, UIWindow, UIViewController, UIResponder, UIApplication;
@class UIScene, UIWindowScene, UISceneSession, UISceneConfiguration, UISceneActivationRequestOptions, UIOpenURLContext;
@class UIScreen, UIDevice, UITraitCollection;
@class UIColor, UIBezierPath, UIImage, UIFontMetrics;
@class UIEvent, UITouch, UIPress, UIGestureRecognizer;
@class UIMenuElement, UIAction, UICommand, UICommandAlternate, UIKeyCommand, UIMenu, UIDeferredMenuElement;
@class UIMenuSystem, UIMenuController, UIContextMenuConfiguration, UIContextMenuInteraction;
@class UIEditMenuConfiguration, UIEditMenuInteraction, UIBarButtonItemGroup;
@class UIPointerInteraction, UIPointerStyle, UIPointerRegion;
@class UITextPosition, UITextRange, UITextSelectionRect, UITextInputStringTokenizer, UITextField, UITextLoupeSession;

@protocol UIFocusEnvironment <NSObject>
@optional
@property (nonatomic, readonly, copy) NSArray *preferredFocusEnvironments;
@property (nonatomic, readonly, nullable) id<UIFocusEnvironment> parentFocusEnvironment;
- (void)setNeedsFocusUpdate;
- (void)updateFocusIfNeeded;
@end

@protocol UIInteraction <NSObject>
@property (nonatomic, readonly, nullable) UIView *view;
- (void)willMoveToView:(nullable UIView *)view;
- (void)didMoveToView:(nullable UIView *)view;
@end

@protocol UIMenuBuilder <NSObject>
@property (nonatomic, readonly) UIMenuSystem *system;
- (nullable UIMenu *)menuForIdentifier:(UIMenuIdentifier)identifier;
- (nullable UIAction *)actionForIdentifier:(UIActionIdentifier)identifier;
- (void)replaceMenuForIdentifier:(UIMenuIdentifier)replacedIdentifier withMenu:(UIMenu *)replacementMenu;
- (void)replaceChildrenOfMenuForIdentifier:(UIMenuIdentifier)parentIdentifier
                         fromChildrenBlock:(NSArray *(^)(NSArray *))childrenBlock;
- (void)insertSiblingMenu:(UIMenu *)siblingMenu beforeMenuForIdentifier:(UIMenuIdentifier)siblingIdentifier;
- (void)insertSiblingMenu:(UIMenu *)siblingMenu afterMenuForIdentifier:(UIMenuIdentifier)siblingIdentifier;
- (void)insertChildMenu:(UIMenu *)childMenu atStartOfMenuForIdentifier:(UIMenuIdentifier)parentIdentifier;
- (void)insertChildMenu:(UIMenu *)childMenu atEndOfMenuForIdentifier:(UIMenuIdentifier)parentIdentifier;
- (void)removeMenuForIdentifier:(UIMenuIdentifier)removedIdentifier;
@end

@protocol UITextInputTokenizer <NSObject>
- (nullable UITextRange *)rangeEnclosingPosition:(UITextPosition *)position
                                 withGranularity:(UITextGranularity)granularity
                                     inDirection:(NSInteger)direction;
- (BOOL)isPosition:(UITextPosition *)position
        atBoundary:(UITextGranularity)granularity
       inDirection:(NSInteger)direction;
- (nullable UITextPosition *)positionFromPosition:(UITextPosition *)position
                                       toBoundary:(UITextGranularity)granularity
                                      inDirection:(NSInteger)direction;
- (BOOL)isPosition:(UITextPosition *)position
    withinTextUnit:(UITextGranularity)granularity
       inDirection:(NSInteger)direction;
@end

@protocol UITextInput <NSObject>
@optional
- (BOOL)hasText;
- (void)insertText:(NSString *)text;
- (void)deleteBackward;
@property (nullable, copy) UITextRange *selectedTextRange;
@property (nullable, nonatomic, readonly) UITextRange *markedTextRange;
@property (nonatomic, readonly) UITextPosition *beginningOfDocument;
@property (nonatomic, readonly) UITextPosition *endOfDocument;
- (nullable NSString *)textInRange:(UITextRange *)range;
- (void)replaceRange:(UITextRange *)range withText:(NSString *)text;
- (void)setMarkedText:(nullable NSString *)markedText selectedRange:(NSRange)selectedRange;
- (void)unmarkText;
- (nullable UITextRange *)textRangeFromPosition:(UITextPosition *)fromPosition toPosition:(UITextPosition *)toPosition;
- (nullable UITextPosition *)positionFromPosition:(UITextPosition *)position offset:(NSInteger)offset;
- (NSComparisonResult)comparePosition:(UITextPosition *)position toPosition:(UITextPosition *)other;
- (NSInteger)offsetFromPosition:(UITextPosition *)from toPosition:(UITextPosition *)toPosition;
@end

@protocol UIApplicationDelegate <NSObject>
@optional
@property (nonatomic, retain, nullable) UIWindow *window;
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(nullable NSDictionary *)launchOptions;
- (void)applicationDidBecomeActive:(UIApplication *)application;
- (void)applicationWillResignActive:(UIApplication *)application;
- (void)applicationDidEnterBackground:(UIApplication *)application;
- (void)applicationWillEnterForeground:(UIApplication *)application;
- (void)applicationWillTerminate:(UIApplication *)application;
- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession
                                   options:(nullable id)options;
@end

@protocol UISceneDelegate <NSObject>
@optional
@property (nonatomic, retain, nullable) UIWindow *window;
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(nullable id)connectionOptions;
- (void)sceneDidDisconnect:(UIScene *)scene;
- (void)sceneDidBecomeActive:(UIScene *)scene;
- (void)sceneWillResignActive:(UIScene *)scene;
- (void)sceneWillEnterForeground:(UIScene *)scene;
- (void)sceneDidEnterBackground:(UIScene *)scene;
@end

/* --- Core Graphics & Appearance Classes --- */

UIKIT_EXPORT
@interface UIColor : NSObject <NSCopying>
+ (UIColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (UIColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha;
+ (UIColor *)colorWithHue:(CGFloat)hue saturation:(CGFloat)saturation brightness:(CGFloat)brightness alpha:(CGFloat)alpha;
+ (UIColor *)colorWithCGColor:(CGColorRef)cgColor;
+ (UIColor *)colorWithDynamicProvider:(UIColor *(^)(UITraitCollection *traitCollection))dynamicProvider;
- (instancetype)initWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
- (instancetype)initWithWhite:(CGFloat)white alpha:(CGFloat)alpha;
- (instancetype)initWithCGColor:(CGColorRef)cgColor;
- (UIColor *)colorWithAlphaComponent:(CGFloat)alpha;
- (UIColor *)resolvedColorWithTraitCollection:(UITraitCollection *)traitCollection;
- (BOOL)getRed:(nullable CGFloat *)red green:(nullable CGFloat *)green blue:(nullable CGFloat *)blue alpha:(nullable CGFloat *)alpha;
- (BOOL)getWhite:(nullable CGFloat *)white alpha:(nullable CGFloat *)alpha;
- (void)set;
- (void)setFill;
- (void)setStroke;
@property (nonatomic, readonly) CGColorRef CGColor;
+ (UIColor *)blackColor;
+ (UIColor *)whiteColor;
+ (UIColor *)clearColor;
+ (UIColor *)redColor;
+ (UIColor *)greenColor;
+ (UIColor *)blueColor;
+ (UIColor *)grayColor;
+ (UIColor *)darkGrayColor;
+ (UIColor *)lightGrayColor;
+ (UIColor *)cyanColor;
+ (UIColor *)yellowColor;
+ (UIColor *)magentaColor;
+ (UIColor *)orangeColor;
+ (UIColor *)purpleColor;
+ (UIColor *)brownColor;
+ (UIColor *)systemBackgroundColor;
+ (UIColor *)secondarySystemBackgroundColor;
+ (UIColor *)tertiarySystemBackgroundColor;
+ (UIColor *)labelColor;
+ (UIColor *)secondaryLabelColor;
+ (UIColor *)tertiaryLabelColor;
+ (UIColor *)separatorColor;
+ (UIColor *)tintColor;
+ (UIColor *)systemBlueColor;
+ (UIColor *)systemRedColor;
+ (UIColor *)systemGreenColor;
+ (UIColor *)systemOrangeColor;
+ (UIColor *)systemYellowColor;
+ (UIColor *)systemGrayColor;
@end

UIKIT_EXPORT
@interface UIBezierPath : NSObject <NSCopying>
+ (instancetype)bezierPath;
+ (instancetype)bezierPathWithRect:(CGRect)rect;
+ (instancetype)bezierPathWithOvalInRect:(CGRect)rect;
+ (instancetype)bezierPathWithRoundedRect:(CGRect)rect cornerRadius:(CGFloat)cornerRadius;
+ (instancetype)bezierPathWithCGPath:(CGPathRef)CGPath;
@property (nonatomic) CGPathRef CGPath;
@property (nonatomic) CGFloat lineWidth;
@property (nonatomic) CGFloat miterLimit;
@property (nonatomic) BOOL usesEvenOddFillRule;
@property (nonatomic, readonly, getter=isEmpty) BOOL empty;
@property (nonatomic, readonly) CGRect bounds;
@property (nonatomic, readonly) CGPoint currentPoint;
- (void)moveToPoint:(CGPoint)point;
- (void)addLineToPoint:(CGPoint)point;
- (void)addCurveToPoint:(CGPoint)endPoint controlPoint1:(CGPoint)cp1 controlPoint2:(CGPoint)cp2;
- (void)addQuadCurveToPoint:(CGPoint)endPoint controlPoint:(CGPoint)cp;
- (void)addArcWithCenter:(CGPoint)center radius:(CGFloat)radius startAngle:(CGFloat)startAngle endAngle:(CGFloat)endAngle clockwise:(BOOL)clockwise;
- (void)closePath;
- (void)removeAllPoints;
- (void)appendPath:(UIBezierPath *)bezierPath;
- (void)fill;
- (void)stroke;
- (void)addClip;
@end

UIKIT_EXPORT
@interface UIImage : NSObject
+ (nullable UIImage *)imageNamed:(NSString *)name;
+ (nullable UIImage *)systemImageNamed:(NSString *)name;
+ (nullable UIImage *)systemImageNamed:(NSString *)name withConfiguration:(nullable id)configuration;
+ (nullable UIImage *)imageWithData:(NSData *)data;
+ (nullable UIImage *)imageWithData:(NSData *)data scale:(CGFloat)scale;
+ (UIImage *)imageWithCGImage:(CGImageRef)cgImage;
+ (UIImage *)imageWithCGImage:(CGImageRef)cgImage scale:(CGFloat)scale orientation:(NSInteger)orientation;
- (instancetype)initWithCGImage:(CGImageRef)cgImage;
- (instancetype)initWithCGImage:(CGImageRef)cgImage scale:(CGFloat)scale orientation:(NSInteger)orientation;
- (nullable instancetype)initWithData:(NSData *)data;
- (nullable instancetype)initWithData:(NSData *)data scale:(CGFloat)scale;
@property (nonatomic, readonly) CGSize size;
@property (nonatomic, readonly) CGFloat scale;
@property (nonatomic, readonly, nullable) CGImageRef CGImage;
@property (nonatomic, readonly) NSInteger imageOrientation;
@property (nonatomic, readonly, copy, nullable) NSString *kidoSymbolName;
- (nullable NSData *)pngData;
- (void)drawInRect:(CGRect)rect;
- (void)drawAtPoint:(CGPoint)point;
@end

UIKIT_EXPORT
@interface UIGraphicsImageRendererFormat : NSObject <NSCopying>
+ (instancetype)defaultFormat;
+ (instancetype)preferredFormat;
@property (nonatomic) CGFloat scale;
@property (nonatomic) BOOL opaque;
@property (nonatomic) BOOL prefersExtendedRange;
@end

UIKIT_EXPORT
@interface UIGraphicsImageRendererContext : NSObject
@property (nonatomic, readonly) UIGraphicsImageRendererFormat *format;
@property (nonatomic, readonly, nullable) CGContextRef CGContext;
- (void)fillRect:(CGRect)rect;
- (void)strokeRect:(CGRect)rect;
- (void)clipToRect:(CGRect)rect;
@end

UIKIT_EXPORT
@interface UIGraphicsImageRenderer : NSObject
- (instancetype)initWithSize:(CGSize)size;
- (instancetype)initWithSize:(CGSize)size format:(UIGraphicsImageRendererFormat *)format;
- (instancetype)initWithBounds:(CGRect)bounds format:(UIGraphicsImageRendererFormat *)format;
- (UIImage *)imageWithActions:(void (^)(UIGraphicsImageRendererContext *rendererContext))actions;
- (NSData *)PNGDataWithActions:(void (^)(UIGraphicsImageRendererContext *rendererContext))actions;
@property (nonatomic, readonly) UIGraphicsImageRendererFormat *format;
@property (nonatomic, readonly) BOOL allowsImageOutput;
@end

UIKIT_EXPORT
@interface UIFontMetrics : NSObject
@property (class, readonly, strong) UIFontMetrics *defaultMetrics;
+ (instancetype)metricsForTextStyle:(UIFontTextStyle)textStyle;
- (instancetype)initForTextStyle:(UIFontTextStyle)textStyle;
- (CGFloat)scaledValueForValue:(CGFloat)value;
- (CGFloat)scaledValueForValue:(CGFloat)value compatibleWithTraitCollection:(nullable UITraitCollection *)traitCollection;
- (id)scaledFontForFont:(id)font;
- (id)scaledFontForFont:(id)font maximumPointSize:(CGFloat)maximumPointSize;
@end

UIKIT_EXPORT
@interface UITraitCollection : NSObject <NSCopying>
@property (class, nonatomic, readonly) UITraitCollection *currentTraitCollection;
+ (void)setCurrentTraitCollection:(UITraitCollection *)traitCollection;
+ (UITraitCollection *)traitCollectionWithUserInterfaceStyle:(UIUserInterfaceStyle)userInterfaceStyle;
+ (UITraitCollection *)traitCollectionWithDisplayScale:(CGFloat)scale;
+ (UITraitCollection *)traitCollectionWithUserInterfaceIdiom:(UIUserInterfaceIdiom)idiom;
+ (UITraitCollection *)traitCollectionWithPreferredContentSizeCategory:(UIContentSizeCategory)category;
+ (UITraitCollection *)traitCollectionWithTraitsFromCollections:(NSArray *)traitCollections;
@property (nonatomic, readonly) UIUserInterfaceStyle userInterfaceStyle;
@property (nonatomic, readonly) UIUserInterfaceIdiom userInterfaceIdiom;
@property (nonatomic, readonly) CGFloat displayScale;
@property (nonatomic, readonly) UIUserInterfaceSizeClass horizontalSizeClass;
@property (nonatomic, readonly) UIUserInterfaceSizeClass verticalSizeClass;
@property (nonatomic, readonly, copy) UIContentSizeCategory preferredContentSizeCategory;
- (BOOL)hasDifferentColorAppearanceComparedToTraitCollection:(nullable UITraitCollection *)traitCollection;
- (void)performAsCurrentTraitCollection:(void (^)(void))actions;
@end

UIKIT_EXPORT
@interface UIDevice : NSObject
@property (class, nonatomic, readonly) UIDevice *currentDevice;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *model;
@property (nonatomic, readonly, copy) NSString *systemName;
@property (nonatomic, readonly, copy) NSString *systemVersion;
@property (nonatomic, readonly) UIUserInterfaceIdiom userInterfaceIdiom;
@property (nonatomic, readonly, nullable) NSUUID *identifierForVendor;
@end

UIKIT_EXPORT
@interface UIScreen : NSObject
@property (class, nonatomic, readonly) UIScreen *mainScreen;
@property (class, nonatomic, readonly) NSArray *screens;
@property (nonatomic, readonly) CGRect bounds;
@property (nonatomic, readonly) CGRect nativeBounds;
@property (nonatomic, readonly) CGFloat scale;
@property (nonatomic, readonly) CGFloat nativeScale;
@property (nonatomic, readonly) NSInteger maximumFramesPerSecond;
@property (nonatomic, readonly) UITraitCollection *traitCollection;
- (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)sel;
@end

UIKIT_EXPORT
@interface UIPasteboard : NSObject
@property (class, nonatomic, readonly) UIPasteboard *generalPasteboard;
+ (nullable UIPasteboard *)pasteboardWithName:(NSString *)pasteboardName create:(BOOL)create;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly) NSInteger changeCount;
@property (nonatomic, copy, nullable) NSString *string;
@property (nonatomic, copy, nullable) NSArray *strings;
@property (nonatomic, copy, nullable) NSURL *URL;
@property (nonatomic, copy, nullable) NSArray *URLs;
@property (nonatomic, retain, nullable) UIImage *image;
@property (nonatomic, readonly) BOOL hasStrings;
@property (nonatomic, readonly) BOOL hasURLs;
@property (nonatomic, readonly) BOOL hasImages;
@property (nonatomic, readonly, copy) NSArray *pasteboardTypes;
- (nullable NSData *)dataForPasteboardType:(NSString *)pasteboardType;
- (void)setData:(NSData *)data forPasteboardType:(NSString *)pasteboardType;
- (nullable id)valueForPasteboardType:(NSString *)pasteboardType;
- (void)setValue:(id)value forPasteboardType:(NSString *)pasteboardType;
- (void)setItems:(NSArray *)items options:(NSDictionary *)options;
@end

UIKIT_EXPORT
@interface UIFeedbackGenerator : NSObject
- (void)prepare;
@end

UIKIT_EXPORT
@interface UIImpactFeedbackGenerator : UIFeedbackGenerator
- (instancetype)initWithStyle:(UIImpactFeedbackStyle)style;
- (void)impactOccurred;
- (void)impactOccurredWithIntensity:(CGFloat)intensity;
@end

UIKIT_EXPORT
@interface UINotificationFeedbackGenerator : UIFeedbackGenerator
- (void)notificationOccurred:(UINotificationFeedbackType)notificationType;
@end

UIKIT_EXPORT
@interface UIVisualEffect : NSObject <NSCopying>
@end

UIKIT_EXPORT
@interface UIBlurEffect : UIVisualEffect
+ (UIBlurEffect *)effectWithStyle:(UIBlurEffectStyle)style;
@property (nonatomic, readonly) UIBlurEffectStyle style;
@end

/* --- Events, Touches, Presses, Gestures, Pointer, Focus --- */

UIKIT_EXPORT
@interface UIEvent : NSObject
@property (nonatomic, readonly) UIEventType type;
@property (nonatomic, readonly) NSTimeInterval timestamp;
@property (nonatomic, readonly) UIKeyModifierFlags modifierFlags;
@property (nonatomic, readonly) UIEventButtonMask buttonMask;
@property (nonatomic, readonly, nullable) NSSet *allTouches;
- (nullable NSSet *)touchesForWindow:(UIWindow *)window;
- (nullable NSSet *)touchesForView:(UIView *)view;
@end

UIKIT_EXPORT
@interface UITouch : NSObject
@property (nonatomic, readonly) NSTimeInterval timestamp;
@property (nonatomic, readonly) UITouchPhase phase;
@property (nonatomic, readonly) NSUInteger tapCount;
@property (nonatomic, readonly, nullable) UIWindow *window;
@property (nonatomic, readonly, nullable) UIView *view;
- (CGPoint)locationInView:(nullable UIView *)view;
- (CGPoint)previousLocationInView:(nullable UIView *)view;
@end

UIKIT_EXPORT
@interface UIKey : NSObject <NSCopying>
@property (nonatomic, readonly, copy) NSString *characters;
@property (nonatomic, readonly, copy) NSString *charactersIgnoringModifiers;
@property (nonatomic, readonly) UIKeyModifierFlags modifierFlags;
@property (nonatomic, readonly) NSInteger keyCode;
@end

UIKIT_EXPORT
@interface UIPress : NSObject
@property (nonatomic, readonly) NSTimeInterval timestamp;
@property (nonatomic, readonly) UIPressPhase phase;
@property (nonatomic, readonly) NSInteger type;
@property (nonatomic, readonly, nullable) UIWindow *window;
@property (nonatomic, readonly, nullable) UIResponder *responder;
@property (nonatomic, readonly, nullable) UIKey *key;
@property (nonatomic, readonly) CGFloat force;
@end

UIKIT_EXPORT
@interface UIGestureRecognizer : NSObject
- (instancetype)initWithTarget:(nullable id)target action:(nullable SEL)action;
- (void)addTarget:(id)target action:(SEL)action;
- (void)removeTarget:(nullable id)target action:(nullable SEL)action;
@property (nonatomic) UIGestureRecognizerState state;
@property (nonatomic, assign, nullable) id delegate;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly, nullable) UIView *view;
@property (nonatomic) BOOL cancelsTouchesInView;
@property (nonatomic) BOOL delaysTouchesBegan;
@property (nonatomic) BOOL delaysTouchesEnded;
@property (nonatomic) UIKeyModifierFlags modifierFlags;
@property (nonatomic) UIEventButtonMask buttonMask;
- (CGPoint)locationInView:(nullable UIView *)view;
- (void)reset;
- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event;
- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event;
- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event;
- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event;
@end

UIKIT_EXPORT
@interface UITapGestureRecognizer : UIGestureRecognizer
@property (nonatomic) NSUInteger numberOfTapsRequired;
@property (nonatomic) NSUInteger numberOfTouchesRequired;
@property (nonatomic) UIEventButtonMask buttonMaskRequired;
@end

UIKIT_EXPORT
@interface UILongPressGestureRecognizer : UIGestureRecognizer
@property (nonatomic) NSUInteger numberOfTapsRequired;
@property (nonatomic) NSUInteger numberOfTouchesRequired;
@property (nonatomic) NSTimeInterval minimumPressDuration;
@property (nonatomic) CGFloat allowableMovement;
@end

UIKIT_EXPORT
@interface UIPanGestureRecognizer : UIGestureRecognizer
@property (nonatomic) NSUInteger minimumNumberOfTouches;
@property (nonatomic) NSUInteger maximumNumberOfTouches;
@property (nonatomic) NSUInteger allowedScrollTypesMask;
- (CGPoint)translationInView:(nullable UIView *)view;
- (void)setTranslation:(CGPoint)translation inView:(nullable UIView *)view;
- (CGPoint)velocityInView:(nullable UIView *)view;
@end

UIKIT_EXPORT
@interface UIPinchGestureRecognizer : UIGestureRecognizer
@property (nonatomic) CGFloat scale;
@property (nonatomic, readonly) CGFloat velocity;
@end

UIKIT_EXPORT
@interface UIHoverGestureRecognizer : UIGestureRecognizer
@end

UIKIT_EXPORT
@interface UIFocusSystem : NSObject
+ (nullable UIFocusSystem *)focusSystemForEnvironment:(id<UIFocusEnvironment>)environment KUI_REFINED_FOR_SWIFT;
@property (nonatomic, readonly, nullable) id focusedItem;
- (void)requestFocusUpdateToEnvironment:(id<UIFocusEnvironment>)environment;
- (void)updateFocusIfNeeded;
@end

UIKIT_EXPORT
@interface UIPointerRegion : NSObject <NSCopying>
+ (instancetype)regionWithRect:(CGRect)rect identifier:(nullable id)identifier;
@property (nonatomic, readonly) CGRect rect;
@property (nonatomic, readonly, nullable) id identifier;
@end

UIKIT_EXPORT KUI_REFINED_FOR_SWIFT
@interface UIPointerShape : NSObject <NSCopying>
+ (instancetype)shapeWithPath:(UIBezierPath *)path;
+ (instancetype)shapeWithRoundedRect:(CGRect)rect;
+ (instancetype)shapeWithRoundedRect:(CGRect)rect cornerRadius:(CGFloat)cornerRadius;
+ (instancetype)beamWithPreferredLength:(CGFloat)length axis:(UIAxis)axis;
@property (nonatomic, readonly) CGFloat kidoBeamLength;
@property (nonatomic, readonly) UIAxis kidoBeamAxis;
@property (nonatomic, readonly) CGRect kidoRect;
@property (nonatomic, readonly) CGFloat kidoCornerRadius;
@end

UIKIT_EXPORT
@interface UIPointerStyle : NSObject <NSCopying>
+ (instancetype)hiddenPointerStyle;
+ (instancetype)systemPointerStyle;
+ (instancetype)styleWithShape:(UIPointerShape *)shape constrainedAxes:(UIAxis)axes KUI_REFINED_FOR_SWIFT;
@property (nonatomic, retain, nullable) UIPointerShape *kidoShape;
@property (nonatomic, readonly) UIAxis kidoConstrainedAxes;
@property (nonatomic, readonly) BOOL kidoHidden;
@end

UIKIT_EXPORT
@interface UIPointerInteraction : NSObject <UIInteraction>
- (instancetype)initWithDelegate:(nullable id)delegate;
@property (nonatomic, readonly, assign, nullable) id delegate;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly, nullable) UIView *view;
- (void)invalidate;
@end

/* --- Menus, Actions, Commands --- */

UIKIT_EXPORT
@interface UIMenuElement : NSObject <NSCopying>
@property (nonatomic, readonly, copy) NSString *title;
@property (nonatomic, copy, nullable) NSString *subtitle;
@property (nonatomic, readonly, retain, nullable) UIImage *image;
@end

UIKIT_EXPORT
@interface UICommandAlternate : NSObject <NSCopying>
+ (instancetype)alternateWithTitle:(NSString *)title action:(SEL)action modifierFlags:(UIKeyModifierFlags)modifierFlags;
@property (nonatomic, readonly, copy) NSString *title;
@property (nonatomic, readonly) SEL action;
@property (nonatomic, readonly) UIKeyModifierFlags modifierFlags;
@end

UIKIT_EXPORT
@interface UIAction : UIMenuElement
+ (instancetype)actionWithTitle:(NSString *)title
                          image:(nullable UIImage *)image
                     identifier:(nullable UIActionIdentifier)identifier
                        handler:(void (^)(UIAction *action))handler KUI_REFINED_FOR_SWIFT;
+ (instancetype)actionWithHandler:(void (^)(UIAction *action))handler;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, retain, nullable) UIImage *image;
@property (nonatomic, copy, nullable) NSString *discoverabilityTitle;
@property (nonatomic, readonly, copy) UIActionIdentifier identifier;
@property (nonatomic) UIMenuElementAttributes attributes;
@property (nonatomic) UIMenuElementState state;
@property (nonatomic, readonly, nullable) id sender;
- (void)performWithSender:(nullable id)sender target:(nullable id)target;
@end

UIKIT_EXPORT
@interface UICommand : UIMenuElement
+ (instancetype)commandWithTitle:(NSString *)title
                           image:(nullable UIImage *)image
                          action:(SEL)action
                    propertyList:(nullable id)propertyList KUI_REFINED_FOR_SWIFT;
+ (instancetype)commandWithTitle:(NSString *)title
                           image:(nullable UIImage *)image
                          action:(SEL)action
                    propertyList:(nullable id)propertyList
                      alternates:(NSArray *)alternates KUI_REFINED_FOR_SWIFT;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, retain, nullable) UIImage *image;
@property (nonatomic, copy, nullable) NSString *discoverabilityTitle;
@property (nonatomic, readonly) SEL action;
@property (nonatomic, readonly, retain, nullable) id propertyList;
@property (nonatomic) UIMenuElementAttributes attributes;
@property (nonatomic) UIMenuElementState state;
@property (nonatomic, readonly, copy) NSArray *alternates;
@end

UIKIT_EXPORT
@interface UIKeyCommand : UICommand
+ (instancetype)commandWithTitle:(NSString *)title
                           image:(nullable UIImage *)image
                          action:(SEL)action
                           input:(NSString *)input
                   modifierFlags:(UIKeyModifierFlags)modifierFlags
                    propertyList:(nullable id)propertyList KUI_REFINED_FOR_SWIFT;
+ (instancetype)commandWithTitle:(NSString *)title
                           image:(nullable UIImage *)image
                          action:(SEL)action
                           input:(NSString *)input
                   modifierFlags:(UIKeyModifierFlags)modifierFlags
                    propertyList:(nullable id)propertyList
                      alternates:(NSArray *)alternates KUI_REFINED_FOR_SWIFT;
+ (instancetype)keyCommandWithInput:(NSString *)input
                      modifierFlags:(UIKeyModifierFlags)modifierFlags
                             action:(SEL)action;
@property (nonatomic, readonly, copy, nullable) NSString *input;
@property (nonatomic, readonly) UIKeyModifierFlags modifierFlags;
@property (nonatomic) BOOL wantsPriorityOverSystemBehavior;
@property (nonatomic) BOOL allowsAutomaticLocalization;
@property (nonatomic) BOOL allowsAutomaticMirroring;
@end

UIKIT_EXPORT
@interface UIMenu : UIMenuElement
+ (instancetype)menuWithChildren:(NSArray *)children;
+ (instancetype)menuWithTitle:(NSString *)title children:(NSArray *)children;
+ (instancetype)menuWithTitle:(NSString *)title
                        image:(nullable UIImage *)image
                   identifier:(nullable UIMenuIdentifier)identifier
                      options:(UIMenuOptions)options
                     children:(NSArray *)children KUI_REFINED_FOR_SWIFT;
- (UIMenu *)menuByReplacingChildren:(NSArray *)newChildren;
@property (nonatomic, readonly, copy) UIMenuIdentifier identifier;
@property (nonatomic, readonly) UIMenuOptions options;
@property (nonatomic) UIMenuElementSize preferredElementSize;
@property (nonatomic, readonly, copy) NSArray *children;
@end

UIKIT_EXPORT
@interface UIDeferredMenuElement : UIMenuElement
+ (instancetype)elementWithProvider:(void (^)(void (^completion)(NSArray *elements)))elementProvider;
+ (instancetype)elementWithUncachedProvider:(void (^)(void (^completion)(NSArray *elements)))elementProvider;
- (NSArray *)kidoResolveElements;
@end

UIKIT_EXPORT
@interface UIMenuSystem : NSObject
@property (class, nonatomic, readonly) UIMenuSystem *mainSystem;
@property (class, nonatomic, readonly) UIMenuSystem *contextSystem;
- (void)setNeedsRebuild;
- (void)setNeedsRevalidate;
- (void)kidoRebuildForResponder:(nullable UIResponder *)responder;
@property (nonatomic, readonly, nullable) UIMenu *kidoRootMenu;
@end

UIKIT_EXPORT
@interface UIMenuController : NSObject
@property (class, nonatomic, readonly) UIMenuController *sharedMenuController;
@property (nonatomic, getter=isMenuVisible) BOOL menuVisible;
@property (nonatomic, copy, nullable) NSArray *menuItems;
@property (nonatomic, readonly) CGRect menuFrame;
- (void)showMenuFromView:(UIView *)targetView rect:(CGRect)targetRect;
- (void)hideMenu;
- (void)hideMenuFromView:(UIView *)targetView;
- (void)update;
@end

UIKIT_EXPORT
@interface UIContextMenuConfiguration : NSObject
+ (instancetype)configurationWithIdentifier:(nullable id)identifier
                            previewProvider:(nullable UIViewController *(^)(void))previewProvider
                             actionProvider:(nullable UIMenu *(^)(NSArray *suggestedActions))actionProvider;
@property (nonatomic, readonly, copy, nullable) id identifier;
@property (nonatomic, readonly, copy, nullable) UIMenu *(^kidoActionProvider)(NSArray *);
@end

UIKIT_EXPORT
@interface UIContextMenuInteraction : NSObject <UIInteraction>
- (instancetype)initWithDelegate:(nullable id)delegate;
@property (nonatomic, readonly, assign, nullable) id delegate;
@property (nonatomic, readonly, nullable) UIView *view;
- (CGPoint)locationInView:(nullable UIView *)view;
- (void)dismissMenu;
@end

UIKIT_EXPORT
@interface UIEditMenuConfiguration : NSObject
+ (instancetype)configurationWithIdentifier:(nullable id)identifier sourcePoint:(CGPoint)sourcePoint KUI_REFINED_FOR_SWIFT;
@property (nonatomic, readonly, copy) id identifier KUI_REFINED_FOR_SWIFT;
@property (nonatomic, readonly) CGPoint sourcePoint;
@property (nonatomic) NSInteger preferredArrowDirection;
@end

UIKIT_EXPORT
@interface UIEditMenuInteraction : NSObject <UIInteraction>
- (instancetype)initWithDelegate:(nullable id)delegate;
@property (nonatomic, readonly, assign, nullable) id delegate;
@property (nonatomic, readonly, nullable) UIView *view;
- (void)presentEditMenuWithConfiguration:(UIEditMenuConfiguration *)configuration;
- (void)dismissMenu;
- (void)reloadVisibleMenu;
- (CGPoint)locationInView:(nullable UIView *)view;
@end

UIKIT_EXPORT
@interface UIBarButtonItemGroup : NSObject
- (instancetype)initWithBarButtonItems:(NSArray *)barButtonItems representativeItem:(nullable id)representativeItem;
@property (nonatomic, copy) NSArray *barButtonItems;
@property (nonatomic, retain, nullable) id representativeItem;
@property (nonatomic, getter=isHidden) BOOL hidden;
@end

/* --- Text Input Classes --- */

UIKIT_EXPORT
@interface UITextPosition : NSObject
@property (nonatomic) NSInteger kidoOffset;
+ (instancetype)kidoPositionWithOffset:(NSInteger)offset;
@end

UIKIT_EXPORT
@interface UITextRange : NSObject
@property (nonatomic, readonly, getter=isEmpty) BOOL empty;
@property (nonatomic, readonly) UITextPosition *start;
@property (nonatomic, readonly) UITextPosition *end;
+ (instancetype)kidoRangeWithStart:(UITextPosition *)start end:(UITextPosition *)end;
@end

UIKIT_EXPORT
@interface UITextSelectionRect : NSObject
@property (nonatomic, readonly) CGRect rect;
@property (nonatomic, readonly) NSInteger writingDirection;
@property (nonatomic, readonly) BOOL containsStart;
@property (nonatomic, readonly) BOOL containsEnd;
@property (nonatomic, readonly) BOOL isVertical;
@end

UIKIT_EXPORT
@interface UITextInputStringTokenizer : NSObject <UITextInputTokenizer>
- (instancetype)initWithTextInput:(id<UITextInput>)textInput;
@end

UIKIT_EXPORT
@interface UITextLoupeSession : NSObject
+ (nullable instancetype)beginLoupeSessionAtPoint:(CGPoint)point
                              fromSelectionWidgetView:(nullable UIView *)selectionWidget
                                               inView:(UIView *)interactionView;
- (void)moveToPoint:(CGPoint)point withCaretRect:(CGRect)caretRect tracksCaret:(BOOL)tracksCaret;
- (void)invalidate;
@end

/* --- Drag / Drop & Presenters --- */

UIKIT_EXPORT
@interface UIDragItem : NSObject
- (instancetype)initWithItemProvider:(id)itemProvider;
@property (nonatomic, readonly, retain) id itemProvider;
@property (nonatomic, retain, nullable) id localObject;
@end

UIKIT_EXPORT
@interface UIDropProposal : NSObject <NSCopying>
- (instancetype)initWithDropOperation:(UIDropOperation)operation;
@property (nonatomic, readonly) UIDropOperation operation;
@property (nonatomic, getter=isPrecise) BOOL precise;
@property (nonatomic) BOOL prefersFullSizePreview;
@end

UIKIT_EXPORT
@interface UIDropInteraction : NSObject <UIInteraction>
- (instancetype)initWithDelegate:(id)delegate;
@property (nonatomic, readonly, assign, nullable) id delegate;
@property (nonatomic) BOOL allowsSimultaneousDropSessions;
@property (nonatomic, readonly, nullable) UIView *view;
@end

/* --- Responder, View, Controls, ViewController --- */

UIKIT_EXPORT
@interface UIResponder : NSObject
@property (nonatomic, readonly, nullable) UIResponder *nextResponder;
@property (nonatomic, readonly) BOOL canBecomeFirstResponder;
@property (nonatomic, readonly) BOOL canResignFirstResponder;
@property (nonatomic, readonly) BOOL isFirstResponder;
@property (nonatomic, readonly, nullable) NSArray *keyCommands;
@property (nonatomic, readonly, nullable) NSUndoManager *undoManager;
- (BOOL)becomeFirstResponder;
- (BOOL)resignFirstResponder;
- (BOOL)canPerformAction:(SEL)action withSender:(nullable id)sender;
- (nullable id)targetForAction:(SEL)action withSender:(nullable id)sender;
- (void)buildMenuWithBuilder:(id<UIMenuBuilder>)builder;
- (void)validateCommand:(UICommand *)command;
- (void)touchesBegan:(NSSet *)touches withEvent:(nullable UIEvent *)event;
- (void)touchesMoved:(NSSet *)touches withEvent:(nullable UIEvent *)event;
- (void)touchesEnded:(NSSet *)touches withEvent:(nullable UIEvent *)event;
- (void)touchesCancelled:(NSSet *)touches withEvent:(nullable UIEvent *)event;
- (void)pressesBegan:(NSSet *)presses withEvent:(nullable UIEvent *)event;
- (void)pressesChanged:(NSSet *)presses withEvent:(nullable UIEvent *)event;
- (void)pressesEnded:(NSSet *)presses withEvent:(nullable UIEvent *)event;
- (void)pressesCancelled:(NSSet *)presses withEvent:(nullable UIEvent *)event;
@end

UIKIT_EXPORT
@interface UIView : UIResponder <UIFocusEnvironment>
+ (Class)layerClass;
- (instancetype)initWithFrame:(CGRect)frame;
@property (nonatomic, readonly, retain) CALayer *layer;
@property (nonatomic) CGRect frame;
@property (nonatomic) CGRect bounds;
@property (nonatomic) CGPoint center;
@property (nonatomic) CGAffineTransform transform;
@property (nonatomic) CGFloat alpha;
@property (nonatomic, getter=isHidden) BOOL hidden;
@property (nonatomic, getter=isOpaque) BOOL opaque;
@property (nonatomic) BOOL clipsToBounds;
@property (nonatomic, getter=isUserInteractionEnabled) BOOL userInteractionEnabled;
@property (nonatomic, retain, nullable) UIColor *backgroundColor;
@property (nonatomic, retain, nullable) UIColor *tintColor;
@property (nonatomic) UIViewAutoresizing autoresizingMask;
@property (nonatomic) BOOL translatesAutoresizingMaskIntoConstraints;
@property (nonatomic) UIViewContentMode contentMode;
@property (nonatomic) CGFloat contentScaleFactor;
@property (nonatomic) NSInteger tag;
@property (nonatomic) UIEdgeInsets layoutMargins;
@property (nonatomic, readonly) UIEdgeInsets safeAreaInsets;
@property (nonatomic, readonly) UITraitCollection *traitCollection;
@property (nonatomic, readonly, nullable) UIView *superview;
@property (nonatomic, readonly, copy) NSArray *subviews;
@property (nonatomic, readonly, nullable) UIWindow *window;
@property (nonatomic, copy) NSArray *gestureRecognizers;
@property (nonatomic, copy) NSArray *interactions;
@property (nonatomic, copy, nullable) NSString *accessibilityLabel;
@property (nonatomic, copy, nullable) NSString *accessibilityIdentifier;
@property (nonatomic) UIAccessibilityTraits accessibilityTraits;
@property (nonatomic) BOOL isAccessibilityElement;

- (void)addSubview:(UIView *)view;
- (void)insertSubview:(UIView *)view atIndex:(NSInteger)index;
- (void)insertSubview:(UIView *)view belowSubview:(UIView *)siblingSubview;
- (void)insertSubview:(UIView *)view aboveSubview:(UIView *)siblingSubview;
- (void)bringSubviewToFront:(UIView *)view;
- (void)sendSubviewToBack:(UIView *)view;
- (void)removeFromSuperview;
- (BOOL)isDescendantOfView:(UIView *)view;
- (nullable UIView *)viewWithTag:(NSInteger)tag;
- (void)didMoveToSuperview;
- (void)didMoveToWindow;
- (void)willMoveToSuperview:(nullable UIView *)newSuperview;
- (void)willMoveToWindow:(nullable UIWindow *)newWindow;

- (void)setNeedsLayout;
- (void)layoutIfNeeded;
- (void)layoutSubviews;
- (void)setNeedsDisplay;
- (void)setNeedsDisplayInRect:(CGRect)rect;
- (void)drawRect:(CGRect)rect;
- (CGSize)sizeThatFits:(CGSize)size;
- (void)sizeToFit;
- (void)traitCollectionDidChange:(nullable UITraitCollection *)previousTraitCollection;
- (void)safeAreaInsetsDidChange;

- (CGPoint)convertPoint:(CGPoint)point toView:(nullable UIView *)view;
- (CGPoint)convertPoint:(CGPoint)point fromView:(nullable UIView *)view;
- (CGRect)convertRect:(CGRect)rect toView:(nullable UIView *)view;
- (CGRect)convertRect:(CGRect)rect fromView:(nullable UIView *)view;
- (BOOL)pointInside:(CGPoint)point withEvent:(nullable UIEvent *)event;
- (nullable UIView *)hitTest:(CGPoint)point withEvent:(nullable UIEvent *)event;

- (void)addGestureRecognizer:(UIGestureRecognizer *)gestureRecognizer;
- (void)removeGestureRecognizer:(UIGestureRecognizer *)gestureRecognizer;
- (void)addInteraction:(id<UIInteraction>)interaction;
- (void)removeInteraction:(id<UIInteraction>)interaction;

+ (void)animateWithDuration:(NSTimeInterval)duration animations:(void (^)(void))animations;
+ (void)animateWithDuration:(NSTimeInterval)duration
                 animations:(void (^)(void))animations
                 completion:(void (^ _Nullable)(BOOL finished))completion;
+ (void)performWithoutAnimation:(void (^)(void))actionsWithoutAnimation;
@end

UIKIT_EXPORT
@interface UILabel : UIView
@property (nonatomic, copy, nullable) NSString *text;
@property (nonatomic, retain, nullable) id font;
@property (nonatomic, retain, nullable) UIColor *textColor;
@property (nonatomic) NSInteger numberOfLines;
@property (nonatomic) NSInteger textAlignment;
@property (nonatomic, copy, nullable) NSAttributedString *attributedText;
@end

UIKIT_EXPORT
@interface UIImageView : UIView
- (instancetype)initWithImage:(nullable UIImage *)image;
@property (nonatomic, retain, nullable) UIImage *image;
@property (nonatomic, getter=isHighlighted) BOOL highlighted;
@end

UIKIT_EXPORT
@interface UIButton : UIView
+ (instancetype)buttonWithType:(UIButtonType)buttonType;
- (void)setTitle:(nullable NSString *)title forState:(UIControlState)state;
- (nullable NSString *)titleForState:(UIControlState)state;
- (void)setTitleColor:(nullable UIColor *)color forState:(UIControlState)state;
- (void)setImage:(nullable UIImage *)image forState:(UIControlState)state;
- (void)addTarget:(nullable id)target action:(SEL)action forControlEvents:(UIControlEvents)controlEvents;
- (void)sendActionsForControlEvents:(UIControlEvents)controlEvents;
@property (nonatomic, readonly, nullable) UILabel *titleLabel;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, getter=isSelected) BOOL selected;
@property (nonatomic, getter=isHighlighted) BOOL highlighted;
@end

UIKIT_EXPORT
@interface UIScrollView : UIView
@property (nonatomic) CGPoint contentOffset;
@property (nonatomic) CGSize contentSize;
@property (nonatomic) UIEdgeInsets contentInset;
@property (nonatomic, assign, nullable) id delegate;
@property (nonatomic, getter=isScrollEnabled) BOOL scrollEnabled;
@property (nonatomic) BOOL showsHorizontalScrollIndicator;
@property (nonatomic) BOOL showsVerticalScrollIndicator;
@property (nonatomic) BOOL bounces;
- (void)setContentOffset:(CGPoint)contentOffset animated:(BOOL)animated;
@end

UIKIT_EXPORT
@interface UICollectionView : UIScrollView
- (instancetype)initWithFrame:(CGRect)frame collectionViewLayout:(nullable id)layout;
@property (nonatomic, retain, nullable) id collectionViewLayout;
@property (nonatomic, assign, nullable) id dataSource;
- (void)reloadData;
@end

UIKIT_EXPORT
@interface UIActivityIndicatorView : UIView
- (instancetype)initWithActivityIndicatorStyle:(UIActivityIndicatorViewStyle)style;
@property (nonatomic) UIActivityIndicatorViewStyle style;
@property (nonatomic) BOOL hidesWhenStopped;
@property (nonatomic, retain, nullable) UIColor *color;
@property (nonatomic, readonly, getter=isAnimating) BOOL animating;
- (void)startAnimating;
- (void)stopAnimating;
@end

UIKIT_EXPORT
@interface UIVisualEffectView : UIView
- (instancetype)initWithEffect:(nullable UIVisualEffect *)effect;
@property (nonatomic, copy, nullable) UIVisualEffect *effect;
@property (nonatomic, readonly, retain) UIView *contentView;
@end

UIKIT_EXPORT
@interface UITextField : UIView <UITextInput>
@property (nonatomic, copy, nullable) NSString *text;
@property (nonatomic, copy, nullable) NSString *placeholder;
@property (nonatomic, retain, nullable) id font;
@property (nonatomic, retain, nullable) UIColor *textColor;
@property (nonatomic, assign, nullable) id delegate;
@property (nonatomic, copy, nullable) UITextContentType textContentType;
@property (nonatomic, getter=isSecureTextEntry) BOOL secureTextEntry;
@property (nonatomic) NSInteger textAlignment;
@end

UIKIT_EXPORT
@interface UIViewController : UIResponder <UIFocusEnvironment>
- (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil;
@property (nonatomic, retain) UIView *view;
@property (nonatomic, readonly, retain, nullable) UIView *viewIfLoaded;
@property (nonatomic, readonly, getter=isViewLoaded) BOOL viewLoaded;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic) CGSize preferredContentSize;
@property (nonatomic, readonly) UITraitCollection *traitCollection;
@property (nonatomic, readonly, nullable) UIViewController *parentViewController;
@property (nonatomic, readonly, copy) NSArray *childViewControllers;
@property (nonatomic, readonly, nullable) UIViewController *presentedViewController;
@property (nonatomic, readonly, nullable) UIViewController *presentingViewController;
@property (nonatomic) NSInteger modalPresentationStyle;
- (void)loadView;
- (void)loadViewIfNeeded;
- (void)viewDidLoad;
- (void)viewWillAppear:(BOOL)animated;
- (void)viewDidAppear:(BOOL)animated;
- (void)viewWillDisappear:(BOOL)animated;
- (void)viewDidDisappear:(BOOL)animated;
- (void)viewWillLayoutSubviews;
- (void)viewDidLayoutSubviews;
- (void)addChildViewController:(UIViewController *)childController;
- (void)removeFromParentViewController;
- (void)willMoveToParentViewController:(nullable UIViewController *)parent;
- (void)didMoveToParentViewController:(nullable UIViewController *)parent;
- (void)presentViewController:(UIViewController *)viewControllerToPresent
                     animated:(BOOL)flag
                   completion:(void (^ _Nullable)(void))completion;
- (void)dismissViewControllerAnimated:(BOOL)flag
                           completion:(void (^ _Nullable)(void))completion;
@end

UIKIT_EXPORT
@interface UIDocumentPickerViewController : UIViewController
- (instancetype)initForOpeningContentTypes:(NSArray *)contentTypes;
- (instancetype)initForOpeningContentTypes:(NSArray *)contentTypes asCopy:(BOOL)asCopy;
- (instancetype)initForExportingURLs:(NSArray *)urls;
- (instancetype)initForExportingURLs:(NSArray *)urls asCopy:(BOOL)asCopy;
@property (nonatomic, assign, nullable) id delegate;
@property (nonatomic) BOOL allowsMultipleSelection;
@property (nonatomic, copy, nullable) NSURL *directoryURL;
@end

UIKIT_EXPORT
@interface UIActivityViewController : UIViewController
- (instancetype)initWithActivityItems:(NSArray *)activityItems applicationActivities:(nullable NSArray *)applicationActivities;
@property (nonatomic, copy, nullable) NSArray *excludedActivityTypes;
@end

/* --- Window, Scenes, and Application --- */

UIKIT_EXPORT
@interface UIWindow : UIView
- (instancetype)initWithWindowScene:(UIWindowScene *)windowScene;
@property (nonatomic, assign, nullable) UIWindowScene *windowScene;
@property (nonatomic, retain, nullable) UIScreen *screen;
@property (nonatomic, retain, nullable) UIViewController *rootViewController;
@property (nonatomic) CGFloat windowLevel;
@property (nonatomic, readonly, getter=isKeyWindow) BOOL keyWindow;
@property (nonatomic, readonly, nullable) UIResponder *kidoFirstResponder;
- (void)makeKeyWindow;
- (void)makeKeyAndVisible;
- (void)becomeKeyWindow;
- (void)resignKeyWindow;
- (void)sendEvent:(UIEvent *)event;
- (void)kidoCompositeIfNeeded;
@end

UIKIT_EXPORT
@interface UIOpenURLContext : NSObject
@property (nonatomic, readonly, copy) NSURL *URL;
@property (nonatomic, readonly, retain, nullable) id options;
@end

UIKIT_EXPORT
@interface UISceneConnectionOptions : NSObject
@property (nonatomic, readonly, copy) NSSet *URLContexts;
@property (nonatomic, readonly, copy) NSSet *userActivities;
@property (nonatomic, readonly, copy, nullable) NSString *sourceApplication;
@property (nonatomic, readonly, copy, nullable) NSString *handoffUserActivityType;
@property (nonatomic, readonly, retain, nullable) id shortcutItem;
@property (nonatomic, readonly, retain, nullable) id notificationResponse;
@end

UIKIT_EXPORT
@interface UISceneConfiguration : NSObject <NSCopying>
+ (instancetype)configurationWithName:(nullable NSString *)name sessionRole:(UISceneSessionRole)sessionRole;
- (instancetype)initWithName:(nullable NSString *)name sessionRole:(UISceneSessionRole)sessionRole;
@property (nonatomic, readonly, copy, nullable) NSString *name;
@property (nonatomic, readonly, copy) UISceneSessionRole role;
@property (nonatomic, nullable) Class sceneClass;
@property (nonatomic, nullable) Class delegateClass;
@end

UIKIT_EXPORT
@interface UISceneActivationRequestOptions : NSObject
@property (nonatomic, retain, nullable) UIScene *requestingScene;
@end

UIKIT_EXPORT
@interface UISceneSession : NSObject
@property (nonatomic, readonly, nullable) UIScene *scene;
@property (nonatomic, readonly, copy) UISceneSessionRole role;
@property (nonatomic, readonly, copy) UISceneConfiguration *configuration;
@property (nonatomic, readonly, copy) NSString *persistentIdentifier;
@property (nonatomic, retain, nullable) NSUserActivity *stateRestorationActivity;
@property (nonatomic, copy, nullable) NSDictionary *userInfo;
@end

UIKIT_EXPORT
@interface UIScene : UIResponder
- (instancetype)initWithSession:(UISceneSession *)session connectionOptions:(nullable id)connectionOptions;
@property (nonatomic, readonly, retain) UISceneSession *session;
@property (nonatomic, retain, nullable) id<UISceneDelegate> delegate;
@property (nonatomic, readonly) UISceneActivationState activationState;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *subtitle;
@end

UIKIT_EXPORT
@interface UIWindowScene : UIScene
@property (nonatomic, readonly, retain) UIScreen *screen;
@property (nonatomic, readonly, copy) NSArray *windows;
@property (nonatomic, readonly, nullable) UIWindow *keyWindow;
@property (nonatomic, readonly) UITraitCollection *traitCollection;
@property (nonatomic, readonly, nullable) id titlebar;
@end

UIKIT_EXPORT
@interface UIApplication : UIResponder
@property (class, nonatomic, readonly) UIApplication *sharedApplication;
@property (nonatomic, assign, nullable) id<UIApplicationDelegate> delegate;
@property (nonatomic, readonly, copy) NSArray *windows;
@property (nonatomic, readonly, nullable) UIWindow *keyWindow;
@property (nonatomic, readonly, copy) NSSet *connectedScenes;
@property (nonatomic, readonly, copy) NSSet *openSessions;
@property (nonatomic, readonly) UIApplicationState applicationState;
@property (nonatomic, readonly) BOOL supportsMultipleScenes;
@property (nonatomic, readonly) UIContentSizeCategory preferredContentSizeCategory;
- (BOOL)sendAction:(SEL)action to:(nullable id)target from:(nullable id)sender forEvent:(nullable UIEvent *)event;
- (UIBackgroundTaskIdentifier)beginBackgroundTaskWithName:(nullable NSString *)taskName expirationHandler:(void (^ _Nullable)(void))handler;
- (UIBackgroundTaskIdentifier)beginBackgroundTaskWithExpirationHandler:(void (^ _Nullable)(void))handler;
- (void)endBackgroundTask:(UIBackgroundTaskIdentifier)identifier;
- (void)openURL:(NSURL *)url options:(NSDictionary *)options completionHandler:(void (^ _Nullable)(BOOL success))completion;
- (BOOL)canOpenURL:(NSURL *)url;
- (void)requestSceneSessionActivation:(nullable UISceneSession *)sceneSession
                         userActivity:(nullable NSUserActivity *)userActivity
                              options:(nullable UISceneActivationRequestOptions *)options
                         errorHandler:(void (^ _Nullable)(NSError *error))errorHandler;
- (void)requestSceneSessionDestruction:(UISceneSession *)sceneSession
                               options:(nullable id)options
                          errorHandler:(void (^ _Nullable)(NSError *error))errorHandler;
- (void)kidoStopMainLoop;
@end

NS_ASSUME_NONNULL_END

#endif /* KIDO_UIKIT_H */
