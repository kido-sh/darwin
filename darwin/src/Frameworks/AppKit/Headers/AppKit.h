/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room AppKit.framework public umbrella header (Apple ABI
 * compatible). Standard macOS apps import ONLY <AppKit/AppKit.h>,
 * <CoreText/CoreText.h>, <CoreGraphics/CoreGraphics.h>,
 * <QuartzCore/QuartzCore.h>, <Metal/Metal.h>.
 */
#pragma once
#ifndef KIDO_APPKIT_H
#define KIDO_APPKIT_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KAK_EXPORT __attribute__((visibility("default")))

/* --- Standard AppKit Global Constants --- */

KAK_EXPORT extern NSAttributedStringKey const NSFontAttributeName;
KAK_EXPORT extern NSAttributedStringKey const NSForegroundColorAttributeName;
KAK_EXPORT extern NSAttributedStringKey const NSBackgroundColorAttributeName;
KAK_EXPORT extern NSAttributedStringKey const NSParagraphStyleAttributeName;
KAK_EXPORT extern NSString *const NSPasteboardTypeString;
KAK_EXPORT extern NSString *const NSAppearanceNameAqua;
KAK_EXPORT extern NSString *const NSAppearanceNameDarkAqua;
KAK_EXPORT extern NSString *const NSApplicationWillFinishLaunchingNotification;
KAK_EXPORT extern NSString *const NSApplicationDidFinishLaunchingNotification;
KAK_EXPORT extern NSString *const NSApplicationDidBecomeActiveNotification;
KAK_EXPORT extern NSString *const NSApplicationDidResignActiveNotification;
KAK_EXPORT extern NSString *const NSApplicationWillTerminateNotification;
KAK_EXPORT extern NSString *const NSWindowWillCloseNotification;
KAK_EXPORT extern NSString *const NSWindowDidBecomeKeyNotification;
KAK_EXPORT extern NSString *const NSWindowDidResizeNotification;
KAK_EXPORT extern NSString *const NSWindowDidMoveNotification;
KAK_EXPORT extern NSString *const NSControlTextDidChangeNotification;
KAK_EXPORT extern NSString *const NSTableViewSelectionDidChangeNotification;

typedef NSString *NSAccessibilityRole;
KAK_EXPORT extern NSAccessibilityRole const NSAccessibilityPopUpButtonRole;

typedef NSString *NSFontDescriptorSystemDesign;
KAK_EXPORT extern NSFontDescriptorSystemDesign const NSFontDescriptorSystemDesignDefault;
KAK_EXPORT extern NSFontDescriptorSystemDesign const NSFontDescriptorSystemDesignRounded;
KAK_EXPORT extern NSFontDescriptorSystemDesign const NSFontDescriptorSystemDesignSerif;
KAK_EXPORT extern NSFontDescriptorSystemDesign const NSFontDescriptorSystemDesignMonospaced;

/* --- Standard Apple ABI Typedefs & Enums --- */

typedef NSString *NSUserInterfaceItemIdentifier;
typedef NSString *NSStoryboardName;
typedef NSString *NSStoryboardSceneIdentifier;
typedef NSString *NSNibName;
typedef NSInteger NSWindowLevel;
typedef NSUInteger NSWindowCollectionBehavior;

enum {
    NSNormalWindowLevel      = 0,
    NSFloatingWindowLevel    = 3,
    NSSubmenuWindowLevel     = 3,
    NSTornOffMenuWindowLevel = 3,
    NSModalPanelWindowLevel  = 8,
    NSMainMenuWindowLevel    = 24,
    NSStatusWindowLevel      = 25,
    NSPopUpMenuWindowLevel   = 101,
    NSScreenSaverWindowLevel = 1000,
};

KAK_EXPORT extern const CGFloat NSVariableStatusItemLength;
KAK_EXPORT extern const CGFloat NSSquareStatusItemLength;

typedef NS_OPTIONS(NSUInteger, NSWindowStyleMask) {
    NSWindowStyleMaskBorderless            = 0,
    NSWindowStyleMaskTitled                = 1UL << 0,
    NSWindowStyleMaskClosable              = 1UL << 1,
    NSWindowStyleMaskMiniaturizable        = 1UL << 2,
    NSWindowStyleMaskResizable             = 1UL << 3,
    NSWindowStyleMaskUtilityWindow         = 1UL << 4,
    NSWindowStyleMaskDocModalWindow        = 1UL << 6,
    NSWindowStyleMaskNonactivatingPanel    = 1UL << 7,
    NSWindowStyleMaskHUDWindow             = 1UL << 13,
    NSWindowStyleMaskFullScreen            = 1UL << 14,
    NSWindowStyleMaskFullSizeContentView   = 1UL << 15,
};

typedef NS_ENUM(NSUInteger, NSBackingStoreType) {
    NSBackingStoreRetained    = 0,
    NSBackingStoreNonretained = 1,
    NSBackingStoreBuffered    = 2,
};

typedef NS_ENUM(NSInteger, NSApplicationActivationPolicy) {
    NSApplicationActivationPolicyRegular    = 0,
    NSApplicationActivationPolicyAccessory  = 1,
    NSApplicationActivationPolicyProhibited = 2,
};

typedef NS_OPTIONS(NSUInteger, NSAutoresizingMaskOptions) {
    NSViewNotSizable     = 0,
    NSViewMinXMargin     = 1UL << 0,
    NSViewWidthSizable   = 1UL << 1,
    NSViewMaxXMargin     = 1UL << 2,
    NSViewMinYMargin     = 1UL << 3,
    NSViewHeightSizable  = 1UL << 4,
    NSViewMaxYMargin     = 1UL << 5,
};

typedef NS_ENUM(NSUInteger, NSBezierPathElement) {
    NSBezierPathElementMoveTo    = 0,
    NSBezierPathElementLineTo    = 1,
    NSBezierPathElementCurveTo   = 2,
    NSBezierPathElementClosePath = 3,
    NSMoveToBezierPathElement    = 0,
    NSLineToBezierPathElement    = 1,
    NSCurveToBezierPathElement   = 2,
    NSClosePathBezierPathElement = 3,
};

typedef NS_ENUM(NSUInteger, NSWindingRule) {
    NSWindingRuleNonZero = 0,
    NSWindingRuleEvenOdd = 1,
};

typedef NS_ENUM(NSUInteger, NSLineCapStyle) {
    NSLineCapStyleButt   = 0,
    NSLineCapStyleRound  = 1,
    NSLineCapStyleSquare = 2,
};

typedef NS_ENUM(NSUInteger, NSLineJoinStyle) {
    NSLineJoinStyleMiter = 0,
    NSLineJoinStyleRound = 1,
    NSLineJoinStyleBevel = 2,
};

typedef NS_ENUM(NSInteger, NSLayoutAttribute) {
    NSLayoutAttributeLeft          = 1,
    NSLayoutAttributeRight         = 2,
    NSLayoutAttributeTop           = 3,
    NSLayoutAttributeBottom        = 4,
    NSLayoutAttributeLeading       = 5,
    NSLayoutAttributeTrailing      = 6,
    NSLayoutAttributeWidth         = 7,
    NSLayoutAttributeHeight        = 8,
    NSLayoutAttributeCenterX       = 9,
    NSLayoutAttributeCenterY       = 10,
    NSLayoutAttributeLastBaseline  = 11,
    NSLayoutAttributeFirstBaseline = 12,
    NSLayoutAttributeNotAnAttribute = 0,
};

typedef NS_ENUM(NSInteger, NSLayoutRelation) {
    NSLayoutRelationLessThanOrEqual    = -1,
    NSLayoutRelationEqual              = 0,
    NSLayoutRelationGreaterThanOrEqual = 1,
};

typedef NS_ENUM(NSInteger, NSUserInterfaceLayoutOrientation) {
    NSUserInterfaceLayoutOrientationHorizontal = 0,
    NSUserInterfaceLayoutOrientationVertical   = 1,
};

typedef NS_ENUM(NSUInteger, NSBorderType) {
    NSNoBorder     = 0,
    NSLineBorder   = 1,
    NSBezelBorder  = 2,
    NSGrooveBorder = 3,
};

typedef NS_ENUM(NSUInteger, NSEventType) {
    NSEventTypeLeftMouseDown      = 1,
    NSEventTypeLeftMouseUp        = 2,
    NSEventTypeRightMouseDown     = 3,
    NSEventTypeRightMouseUp       = 4,
    NSEventTypeMouseMoved         = 5,
    NSEventTypeLeftMouseDragged   = 6,
    NSEventTypeRightMouseDragged  = 7,
    NSEventTypeMouseEntered       = 8,
    NSEventTypeMouseExited        = 9,
    NSEventTypeKeyDown            = 10,
    NSEventTypeKeyUp              = 11,
    NSEventTypeFlagsChanged       = 12,
    NSEventTypeAppKitDefined      = 13,
    NSEventTypeSystemDefined      = 14,
    NSEventTypeApplicationDefined = 15,
    NSEventTypePeriodic           = 16,
    NSEventTypeCursorUpdate       = 17,
    NSEventTypeScrollWheel        = 22,
    NSEventTypeOtherMouseDown     = 25,
    NSEventTypeOtherMouseUp       = 26,
    NSEventTypeOtherMouseDragged  = 27,
};

typedef NS_OPTIONS(unsigned long long, NSEventMask) {
    NSEventMaskLeftMouseDown    = 1ULL << NSEventTypeLeftMouseDown,
    NSEventMaskLeftMouseUp      = 1ULL << NSEventTypeLeftMouseUp,
    NSEventMaskRightMouseDown   = 1ULL << NSEventTypeRightMouseDown,
    NSEventMaskRightMouseUp     = 1ULL << NSEventTypeRightMouseUp,
    NSEventMaskMouseMoved       = 1ULL << NSEventTypeMouseMoved,
    NSEventMaskLeftMouseDragged = 1ULL << NSEventTypeLeftMouseDragged,
    NSEventMaskKeyDown          = 1ULL << NSEventTypeKeyDown,
    NSEventMaskKeyUp            = 1ULL << NSEventTypeKeyUp,
    NSEventMaskFlagsChanged     = 1ULL << NSEventTypeFlagsChanged,
    NSEventMaskScrollWheel      = 1ULL << NSEventTypeScrollWheel,
    NSEventMaskAny              = 0xFFFFFFFFFFFFFFFFULL,
};

typedef NS_OPTIONS(NSUInteger, NSEventModifierFlags) {
    NSEventModifierFlagCapsLock = 1UL << 16,
    NSEventModifierFlagShift    = 1UL << 17,
    NSEventModifierFlagControl  = 1UL << 18,
    NSEventModifierFlagOption   = 1UL << 19,
    NSEventModifierFlagCommand  = 1UL << 20,
    NSEventModifierFlagFunction = 1UL << 23,
};

typedef NSInteger NSControlStateValue;
enum {
    NSControlStateValueMixed = -1,
    NSControlStateValueOff   = 0,
    NSControlStateValueOn    = 1,
};

typedef NS_ENUM(NSUInteger, NSBezelStyle) {
    NSBezelStyleAutomatic     = 0,
    NSBezelStylePush          = 1,
    NSBezelStyleFlexiblePush  = 2,
    NSBezelStyleRounded       = 1,
    NSBezelStyleRegularSquare = 2,
};

typedef NS_ENUM(NSUInteger, NSButtonType) {
    NSButtonTypeMomentaryLight  = 0,
    NSButtonTypePushOnPushOff   = 1,
    NSButtonTypeToggle          = 2,
    NSButtonTypeSwitch          = 3,
    NSButtonTypeRadio           = 4,
    NSButtonTypeMomentaryChange = 5,
    NSButtonTypeOnOff           = 6,
    NSButtonTypeMomentaryPushIn = 7,
};

typedef NS_ENUM(NSInteger, NSTextAlignment) {
    NSTextAlignmentLeft      = 0,
    NSTextAlignmentCenter    = 1,
    NSTextAlignmentRight     = 2,
    NSTextAlignmentJustified = 3,
    NSTextAlignmentNatural   = 4,
};

typedef CGFloat NSFontWeight;
KAK_EXPORT extern const NSFontWeight NSFontWeightUltraLight;
KAK_EXPORT extern const NSFontWeight NSFontWeightThin;
KAK_EXPORT extern const NSFontWeight NSFontWeightLight;
KAK_EXPORT extern const NSFontWeight NSFontWeightRegular;
KAK_EXPORT extern const NSFontWeight NSFontWeightMedium;
KAK_EXPORT extern const NSFontWeight NSFontWeightSemibold;
KAK_EXPORT extern const NSFontWeight NSFontWeightBold;
KAK_EXPORT extern const NSFontWeight NSFontWeightHeavy;
KAK_EXPORT extern const NSFontWeight NSFontWeightBlack;

@class NSApplication, NSWindow, NSView, NSEvent, NSMenu, NSMenuItem,
       NSScreen, NSColor, NSFont, NSGraphicsContext, NSPasteboard,
       NSAppearance, NSControl, NSButton, NSTextField, NSShadow,
       NSBezierPath, NSNib, NSStoryboard, NSViewController, NSWindowController,
       NSStatusBar, NSStatusItem, NSStatusBarButton, NSClipView, NSScrollView,
       NSTableView, NSTableColumn, NSTableCellView, NSPopUpButton, NSColorWell,
       NSStackView, NSLayoutConstraint, NSCell;

/* Global shared application pointer (Apple ABI). */
KAK_EXPORT extern NSApplication *NSApp;
KAK_EXPORT int NSApplicationMain(int argc, const char *argv[]);

/* --- NSResponder --- */

KAK_EXPORT
@interface NSResponder : NSObject <NSCoding>
@property (nonatomic, assign) NSResponder *nextResponder;
@property (nonatomic, readonly) BOOL acceptsFirstResponder;
- (instancetype)initWithCoder:(NSCoder *)coder;
- (void)encodeWithCoder:(NSCoder *)coder;
- (BOOL)becomeFirstResponder;
- (BOOL)resignFirstResponder;
- (void)mouseDown:(NSEvent *)event;
- (void)mouseDragged:(NSEvent *)event;
- (void)mouseUp:(NSEvent *)event;
- (void)rightMouseDown:(NSEvent *)event;
- (void)rightMouseUp:(NSEvent *)event;
- (void)mouseMoved:(NSEvent *)event;
- (void)mouseEntered:(NSEvent *)event;
- (void)mouseExited:(NSEvent *)event;
- (void)scrollWheel:(NSEvent *)event;
- (void)keyDown:(NSEvent *)event;
- (void)keyUp:(NSEvent *)event;
- (void)flagsChanged:(NSEvent *)event;
- (BOOL)performKeyEquivalent:(NSEvent *)event;
@end

/* --- NSEvent --- */

KAK_EXPORT
@interface NSEvent : NSObject
@property (nonatomic, readonly) NSEventType type;
@property (nonatomic, readonly) NSEventModifierFlags modifierFlags;
@property (nonatomic, readonly) NSTimeInterval timestamp;
@property (nonatomic, readonly, assign) NSWindow *window;
@property (nonatomic, readonly) NSInteger windowNumber;
@property (nonatomic, readonly) NSPoint locationInWindow;
@property (nonatomic, readonly) CGFloat deltaX;
@property (nonatomic, readonly) CGFloat deltaY;
@property (nonatomic, readonly) CGFloat scrollingDeltaX;
@property (nonatomic, readonly) CGFloat scrollingDeltaY;
@property (nonatomic, readonly, copy) NSString *characters;
@property (nonatomic, readonly, copy) NSString *charactersIgnoringModifiers;
@property (nonatomic, readonly) unsigned short keyCode;
@property (nonatomic, readonly) NSInteger clickCount;
@property (nonatomic, readonly) NSInteger buttonNumber;

+ (NSEvent *)mouseEventWithType:(NSEventType)type
                       location:(NSPoint)location
                  modifierFlags:(NSEventModifierFlags)flags
                      timestamp:(NSTimeInterval)time
                   windowNumber:(NSInteger)wNum
                        context:(NSGraphicsContext *)unusedContext
                    eventNumber:(NSInteger)eNum
                     clickCount:(NSInteger)cNum
                       pressure:(float)pressure;
+ (NSEvent *)keyEventWithType:(NSEventType)type
                     location:(NSPoint)location
                modifierFlags:(NSEventModifierFlags)flags
                    timestamp:(NSTimeInterval)time
                 windowNumber:(NSInteger)wNum
                      context:(NSGraphicsContext *)unusedContext
                   characters:(NSString *)keys
  charactersIgnoringModifiers:(NSString *)ukeys
                    isARepeat:(BOOL)flag
                      keyCode:(unsigned short)code;
+ (id)addGlobalMonitorForEventsMatchingMask:(NSEventMask)mask handler:(void (^)(NSEvent *event))block;
+ (id)addLocalMonitorForEventsMatchingMask:(NSEventMask)mask handler:(NSEvent *(^)(NSEvent *event))block;
+ (void)removeMonitor:(id)eventMonitor;
@end

/* --- NSColor --- */

KAK_EXPORT
@interface NSColor : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly) CGFloat redComponent;
@property (nonatomic, readonly) CGFloat greenComponent;
@property (nonatomic, readonly) CGFloat blueComponent;
@property (nonatomic, readonly) CGFloat alphaComponent;
@property (nonatomic, readonly) CGColorRef CGColor;

+ (NSColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithSRGBRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithCalibratedRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithDeviceRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha;
+ (NSColor *)colorWithCalibratedWhite:(CGFloat)white alpha:(CGFloat)alpha;
+ (NSColor *)colorWithCGColor:(CGColorRef)cgColor;
+ (NSColor *)colorWithName:(NSString *)colorName dynamicProvider:(NSColor *(^)(NSAppearance *appearance))dynamicProvider;
+ (NSColor *)whiteColor;
+ (NSColor *)blackColor;
+ (NSColor *)clearColor;
+ (NSColor *)redColor;
+ (NSColor *)greenColor;
+ (NSColor *)blueColor;
+ (NSColor *)yellowColor;
+ (NSColor *)cyanColor;
+ (NSColor *)magentaColor;
+ (NSColor *)orangeColor;
+ (NSColor *)purpleColor;
+ (NSColor *)brownColor;
+ (NSColor *)grayColor;
+ (NSColor *)darkGrayColor;
+ (NSColor *)lightGrayColor;
+ (NSColor *)labelColor;
+ (NSColor *)secondaryLabelColor;
+ (NSColor *)windowBackgroundColor;
+ (NSColor *)controlBackgroundColor;
+ (NSColor *)controlAccentColor;
+ (NSColor *)textColor;
+ (NSColor *)textBackgroundColor;
+ (NSColor *)separatorColor;
+ (NSColor *)selectedContentBackgroundColor;
- (NSColor *)colorWithAlphaComponent:(CGFloat)alpha;
- (NSColor *)colorUsingColorSpaceName:(NSString *)name;
- (void)set;
- (void)setFill;
- (void)setStroke;
@end

/* --- NSShadow --- */

KAK_EXPORT
@interface NSShadow : NSObject <NSCopying, NSCoding>
@property (nonatomic) NSSize shadowOffset;
@property (nonatomic) CGFloat shadowBlurRadius;
@property (nonatomic, copy) NSColor *shadowColor;
- (void)set;
@end

/* --- NSBezierPath & NSAffineTransform AppKit Category --- */

KAK_EXPORT
@interface NSBezierPath : NSObject <NSCopying, NSCoding>
@property (nonatomic) CGFloat lineWidth;
@property (nonatomic) NSLineCapStyle lineCapStyle;
@property (nonatomic) NSLineJoinStyle lineJoinStyle;
@property (nonatomic) NSWindingRule windingRule;
@property (nonatomic) CGFloat miterLimit;
@property (nonatomic) CGFloat flatness;
@property (nonatomic, readonly, getter=isEmpty) BOOL empty;
@property (nonatomic, readonly) NSPoint currentPoint;
@property (nonatomic, readonly) NSRect bounds;
@property (nonatomic, readonly) NSRect controlPointBounds;
@property (nonatomic, readonly) NSInteger elementCount;

+ (NSBezierPath *)bezierPath;
+ (NSBezierPath *)bezierPathWithRect:(NSRect)rect;
+ (NSBezierPath *)bezierPathWithOvalInRect:(NSRect)rect;
+ (NSBezierPath *)bezierPathWithRoundedRect:(NSRect)rect xRadius:(CGFloat)xRadius yRadius:(CGFloat)yRadius;
- (void)moveToPoint:(NSPoint)point;
- (void)lineToPoint:(NSPoint)point;
- (void)curveToPoint:(NSPoint)endPoint controlPoint1:(NSPoint)controlPoint1 controlPoint2:(NSPoint)controlPoint2;
- (void)relativeMoveToPoint:(NSPoint)point;
- (void)relativeLineToPoint:(NSPoint)point;
- (void)relativeCurveToPoint:(NSPoint)endPoint controlPoint1:(NSPoint)controlPoint1 controlPoint2:(NSPoint)controlPoint2;
- (void)closePath;
- (void)removeAllPoints;
- (void)appendBezierPath:(NSBezierPath *)path;
- (void)appendBezierPathWithRect:(NSRect)rect;
- (void)appendBezierPathWithOvalInRect:(NSRect)rect;
- (void)appendBezierPathWithRoundedRect:(NSRect)rect xRadius:(CGFloat)xRadius yRadius:(CGFloat)yRadius;
- (void)transformUsingAffineTransform:(NSAffineTransform *)transform;
- (void)fill;
- (void)stroke;
- (void)addClip;
- (void)setClip;
- (BOOL)containsPoint:(NSPoint)point;
- (NSBezierPathElement)elementAtIndex:(NSInteger)index associatedPoints:(NSPoint *)points;
- (NSBezierPathElement)elementAtIndex:(NSInteger)index;
- (CGPathRef)kidoCGPath;
@end

@interface NSAffineTransform (KidoAppKit)
- (NSBezierPath *)transformBezierPath:(NSBezierPath *)path;
- (void)concat;
- (void)set;
@end

/* --- NSFont --- */

@class UIFontDescriptor;

KAK_EXPORT
@interface NSFont : NSObject <NSCopying, NSCoding>
@property (nonatomic, readonly, copy) NSString *fontName;
@property (nonatomic, readonly, copy) NSString *familyName;
@property (nonatomic, readonly) CGFloat pointSize;
@property (nonatomic, readonly) CGFloat ascender;
@property (nonatomic, readonly) CGFloat descender;
@property (nonatomic, readonly) CGFloat leading;
@property (nonatomic, readonly) CGFloat capHeight;
@property (nonatomic, readonly) CGFloat xHeight;
@property (nonatomic, readonly) UIFontDescriptor *fontDescriptor;

+ (NSFont *)systemFontOfSize:(CGFloat)fontSize;
+ (NSFont *)systemFontOfSize:(CGFloat)fontSize weight:(NSFontWeight)weight;
+ (NSFont *)boldSystemFontOfSize:(CGFloat)fontSize;
+ (NSFont *)monospacedSystemFontOfSize:(CGFloat)fontSize weight:(NSFontWeight)weight;
+ (NSFont *)monospacedDigitSystemFontOfSize:(CGFloat)fontSize weight:(NSFontWeight)weight;
+ (NSFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize;
+ (NSFont *)fontWithDescriptor:(UIFontDescriptor *)descriptor size:(CGFloat)fontSize;
- (CTFontRef)kidoCTFontRef;
@end

/* --- NSImage & NSImageSymbolConfiguration --- */

typedef NS_ENUM(NSInteger, NSImageSymbolScale) {
    NSImageSymbolScaleSmall  = 1,
    NSImageSymbolScaleMedium = 2,
    NSImageSymbolScaleLarge  = 3,
};

typedef NS_ENUM(NSUInteger, NSCompositingOperation) {
    NSCompositingOperationClear           = 0,
    NSCompositingOperationCopy            = 1,
    NSCompositingOperationSourceOver      = 2,
    NSCompositingOperationSourceIn        = 3,
    NSCompositingOperationSourceOut       = 4,
    NSCompositingOperationSourceAtop      = 5,
    NSCompositingOperationDestinationOver = 6,
    NSCompositingOperationDestinationIn   = 7,
    NSCompositingOperationDestinationOut  = 8,
    NSCompositingOperationDestinationAtop = 9,
    NSCompositingOperationXOR             = 10,
    NSCompositingOperationPlusDarker      = 11,
    NSCompositingOperationPlusLighter     = 13,
};

KAK_EXPORT
@interface NSImageSymbolConfiguration : NSObject <NSCopying, NSCoding>
@property (nonatomic, readonly) CGFloat pointSize;
@property (nonatomic, readonly) NSFontWeight weight;
@property (nonatomic, readonly) NSImageSymbolScale scale;
+ (instancetype)configurationWithPointSize:(CGFloat)pointSize weight:(NSFontWeight)weight;
+ (instancetype)configurationWithPointSize:(CGFloat)pointSize
                                    weight:(NSFontWeight)weight
                                     scale:(NSImageSymbolScale)scale;
+ (instancetype)configurationWithScale:(NSImageSymbolScale)scale;
+ (instancetype)configurationWithTextStyle:(NSString *)style;
+ (instancetype)configurationWithHierarchicalColor:(NSColor *)hierarchicalColor;
+ (instancetype)configurationWithPaletteColors:(NSArray *)paletteColors;
- (instancetype)configurationByApplyingConfiguration:(NSImageSymbolConfiguration *)configuration;
@end

KAK_EXPORT
@interface NSImage : NSObject <NSCopying, NSCoding>
@property (nonatomic) NSSize size;
@property (nonatomic, getter=isTemplate) BOOL template;
@property (nonatomic, copy) NSString *accessibilityDescription;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, readonly, retain) NSImageSymbolConfiguration *symbolConfiguration;
+ (NSImage *)imageNamed:(NSString *)name;
+ (instancetype)imageWithSystemSymbolName:(NSString *)symbolName
                 accessibilityDescription:(NSString *)description;
+ (instancetype)imageWithSize:(NSSize)size
                      flipped:(BOOL)drawingHandlerShouldBeCalledWithFlippedContext
               drawingHandler:(BOOL (^)(NSRect dstRect))drawingHandler;
- (instancetype)initWithSize:(NSSize)size;
- (instancetype)initWithData:(NSData *)data;
- (instancetype)initWithContentsOfFile:(NSString *)fileName;
- (instancetype)initWithCGImage:(CGImageRef)cgImage size:(NSSize)size;
- (NSImage *)imageWithSymbolConfiguration:(NSImageSymbolConfiguration *)configuration;
- (CGImageRef)CGImageForProposedRect:(NSRect *)proposedDestRect
                             context:(NSGraphicsContext *)referenceContext
                               hints:(NSDictionary *)hints;
- (void)lockFocus;
- (void)lockFocusFlipped:(BOOL)flipped;
- (void)unlockFocus;
- (void)drawInRect:(NSRect)rect;
- (void)drawInRect:(NSRect)dstSpacePortionRect
          fromRect:(NSRect)srcSpacePortionRect
         operation:(NSCompositingOperation)op
          fraction:(CGFloat)delta;
- (void)drawInRect:(NSRect)dstSpacePortionRect
          fromRect:(NSRect)srcSpacePortionRect
         operation:(NSCompositingOperation)op
          fraction:(CGFloat)delta
    respectFlipped:(BOOL)respectContextIsFlipped
             hints:(NSDictionary *)hints;
- (void)drawAtPoint:(NSPoint)point
           fromRect:(NSRect)fromRect
          operation:(NSCompositingOperation)op
           fraction:(CGFloat)delta;
@end

@interface NSString (KidoAppKitDrawing)
- (NSSize)sizeWithAttributes:(NSDictionary *)attrs;
- (void)drawInRect:(NSRect)rect withAttributes:(NSDictionary *)attrs;
@end

/* --- NSAppearance --- */

KAK_EXPORT
@interface NSAppearance : NSObject
@property (nonatomic, readonly, copy) NSString *name;
+ (NSAppearance *)appearanceNamed:(NSString *)name;
+ (NSAppearance *)currentAppearance;
+ (void)setCurrentAppearance:(NSAppearance *)appearance;
- (NSString *)bestMatchFromAppearancesWithNames:(NSArray *)appearances;
@end

/* --- NSScreen --- */

KAK_EXPORT
@interface NSScreen : NSObject
@property (nonatomic, readonly) NSRect frame;
@property (nonatomic, readonly) NSRect visibleFrame;
@property (nonatomic, readonly) CGFloat backingScaleFactor;
+ (NSScreen *)mainScreen;
+ (NSArray *)screens;
@end

/* --- NSPasteboard --- */

KAK_EXPORT
@interface NSPasteboard : NSObject
+ (NSPasteboard *)generalPasteboard;
- (NSInteger)clearContents;
- (BOOL)setString:(NSString *)string forType:(NSString *)dataType;
- (NSString *)stringForType:(NSString *)dataType;
@end

/* --- NSGraphicsContext --- */

KAK_EXPORT
@interface NSGraphicsContext : NSObject
@property (nonatomic, readonly) CGContextRef CGContext;
@property (nonatomic, readonly, getter=isFlipped) BOOL flipped;
+ (NSGraphicsContext *)currentContext;
+ (void)setCurrentContext:(NSGraphicsContext *)context;
+ (NSGraphicsContext *)graphicsContextWithCGContext:(CGContextRef)graphicsPort flipped:(BOOL)initialFlippedState;
+ (void)saveGraphicsState;
+ (void)restoreGraphicsState;
- (void)flushGraphics;
@end

/* --- NSMenu / NSMenuItem --- */

KAK_EXPORT
@interface NSMenuItem : NSObject <NSCoding>
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) id target;
@property (nonatomic) SEL action;
@property (nonatomic, copy) NSString *keyEquivalent;
@property (nonatomic) NSEventModifierFlags keyEquivalentModifierMask;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic) NSControlStateValue state;
@property (nonatomic) NSInteger tag;
@property (nonatomic, readonly, getter=isSeparatorItem) BOOL separatorItem;
@property (nonatomic, retain) NSMenu *submenu;
@property (nonatomic, retain) id representedObject;
@property (nonatomic, getter=isHidden) BOOL hidden;
@property (nonatomic, assign) NSMenu *menu;
- (instancetype)initWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode;
+ (NSMenuItem *)separatorItem;
@end

KAK_EXPORT
@interface NSMenu : NSObject <NSCoding>
@property (nonatomic, copy) NSString *title;
@property (nonatomic, readonly, copy) NSArray *itemArray;
@property (nonatomic, readonly) NSInteger numberOfItems;
@property (nonatomic) BOOL autoenablesItems;
@property (nonatomic, assign) id delegate;
- (instancetype)initWithTitle:(NSString *)title;
- (void)addItem:(NSMenuItem *)newItem;
- (NSMenuItem *)addItemWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode;
- (void)insertItem:(NSMenuItem *)newItem atIndex:(NSInteger)index;
- (void)removeItem:(NSMenuItem *)item;
- (void)removeItemAtIndex:(NSInteger)index;
- (void)removeAllItems;
- (NSMenuItem *)itemAtIndex:(NSInteger)index;
- (NSMenuItem *)itemWithTitle:(NSString *)title;
- (NSMenuItem *)itemWithTag:(NSInteger)tag;
- (NSInteger)indexOfItem:(NSMenuItem *)item;
- (NSInteger)indexOfItemWithTitle:(NSString *)title;
- (BOOL)popUpMenuPositioningItem:(NSMenuItem *)item atLocation:(NSPoint)location inView:(NSView *)view;
@end

/* --- NSLayoutConstraint --- */

KAK_EXPORT
@interface NSLayoutConstraint : NSObject <NSCoding>
@property (nonatomic, assign) id firstItem;
@property (nonatomic) NSLayoutAttribute firstAttribute;
@property (nonatomic) NSLayoutRelation relation;
@property (nonatomic, assign) id secondItem;
@property (nonatomic) NSLayoutAttribute secondAttribute;
@property (nonatomic) CGFloat multiplier;
@property (nonatomic) CGFloat constant;
@property (nonatomic) float priority;
@property (nonatomic, getter=isActive) BOOL active;
+ (instancetype)constraintWithItem:(id)view1
                         attribute:(NSLayoutAttribute)attr1
                         relatedBy:(NSLayoutRelation)relation
                            toItem:(id)view2
                         attribute:(NSLayoutAttribute)attr2
                        multiplier:(CGFloat)multiplier
                          constant:(CGFloat)c;
+ (void)activateConstraints:(NSArray *)constraints;
+ (void)deactivateConstraints:(NSArray *)constraints;
@end

/* --- NSCell Hierarchy (NIB Compatibility) --- */

KAK_EXPORT
@interface NSCell : NSObject <NSCoding>
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *stringValue;
@property (nonatomic, retain) NSFont *font;
@property (nonatomic) NSTextAlignment alignment;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, getter=isEditable) BOOL editable;
@property (nonatomic, getter=isSelectable) BOOL selectable;
@property (nonatomic, getter=isBordered) BOOL bordered;
@property (nonatomic, getter=isBezeled) BOOL bezeled;
@property (nonatomic) NSControlStateValue state;
@property (nonatomic, assign) NSView *controlView;
@property (nonatomic, assign) id target;
@property (nonatomic) SEL action;
@end

KAK_EXPORT @interface NSActionCell : NSCell @end

KAK_EXPORT
@interface NSButtonCell : NSActionCell
@property (nonatomic) NSButtonType buttonType;
@property (nonatomic) NSBezelStyle bezelStyle;
@end

KAK_EXPORT
@interface NSPopUpButtonCell : NSButtonCell
@property (nonatomic, retain) NSMenu *menu;
@property (nonatomic, assign) NSMenuItem *selectedItem;
@end

KAK_EXPORT
@interface NSTextFieldCell : NSActionCell
@property (nonatomic) BOOL drawsBackground;
@property (nonatomic, retain) NSColor *textColor;
@property (nonatomic, retain) NSColor *backgroundColor;
@property (nonatomic, copy) NSString *placeholderString;
@end

KAK_EXPORT @interface NSTableHeaderCell : NSTextFieldCell @end

/* --- NSTrackingArea --- */

typedef NS_OPTIONS(NSUInteger, NSTrackingAreaOptions) {
    NSTrackingMouseEnteredAndExited     = 0x01,
    NSTrackingMouseMoved                = 0x02,
    NSTrackingCursorUpdate              = 0x04,
    NSTrackingActiveWhenFirstResponder  = 0x10,
    NSTrackingActiveInKeyWindow         = 0x20,
    NSTrackingActiveInActiveApp         = 0x40,
    NSTrackingActiveAlways              = 0x80,
    NSTrackingAssumeInside              = 0x100,
    NSTrackingInVisibleRect             = 0x200,
    NSTrackingEnabledDuringMouseDrag    = 0x400,
};

KAK_EXPORT
@interface NSTrackingArea : NSObject <NSCopying, NSCoding>
@property (nonatomic, readonly) NSRect rect;
@property (nonatomic, readonly) NSTrackingAreaOptions options;
@property (nonatomic, readonly, assign) id owner;
@property (nonatomic, readonly, copy) NSDictionary *userInfo;
- (instancetype)initWithRect:(NSRect)rect
                     options:(NSTrackingAreaOptions)options
                       owner:(id)owner
                    userInfo:(NSDictionary *)userInfo;
@end

typedef NS_ENUM(NSUInteger, NSFocusRingType) {
    NSFocusRingTypeDefault  = 0,
    NSFocusRingTypeNone     = 1,
    NSFocusRingTypeExterior = 2,
};

typedef NS_ENUM(NSInteger, NSWindowOrderingMode) {
    NSWindowAbove =  1,
    NSWindowBelow = -1,
    NSWindowOut   =  0,
};

/* --- NSView --- */

KAK_EXPORT
@interface NSView : NSResponder
@property (nonatomic) NSRect frame;
@property (nonatomic) NSRect bounds;
@property (nonatomic, readonly, getter=isFlipped) BOOL flipped;
@property (nonatomic, getter=isHidden) BOOL hidden;
@property (nonatomic) CGFloat alphaValue;
@property (nonatomic) NSInteger tag;
@property (nonatomic, copy) NSUserInterfaceItemIdentifier identifier;
@property (nonatomic, readonly, assign) NSView *superview;
@property (nonatomic, readonly, copy) NSArray *subviews;
@property (nonatomic, readonly, assign) NSWindow *window;
@property (nonatomic) BOOL wantsLayer;
@property (nonatomic, retain) CALayer *layer;
@property (nonatomic, retain) NSShadow *shadow;
@property (nonatomic) BOOL needsDisplay;
@property (nonatomic) NSAutoresizingMaskOptions autoresizingMask;
@property (nonatomic) BOOL translatesAutoresizingMaskIntoConstraints;
@property (nonatomic, readonly, copy) NSArray *constraints;
@property (nonatomic, readonly, copy) NSArray *trackingAreas;
@property (nonatomic, readonly) NSSize intrinsicContentSize;
@property (nonatomic, readonly) NSAppearance *effectiveAppearance;
@property (nonatomic) NSFocusRingType focusRingType;
@property (nonatomic, copy) NSString *accessibilityLabel;
@property (nonatomic, copy) NSAccessibilityRole accessibilityRole;
@property (nonatomic, retain) id accessibilityValue;
@property (nonatomic, readonly) BOOL mouseDownCanMoveWindow;

- (instancetype)initWithFrame:(NSRect)frameRect;
- (void)setFrameOrigin:(NSPoint)newOrigin;
- (void)setFrameSize:(NSSize)newSize;
- (void)setBoundsSize:(NSSize)newSize;
- (void)addSubview:(NSView *)view;
- (void)removeFromSuperview;
- (void)addConstraint:(NSLayoutConstraint *)constraint;
- (void)addConstraints:(NSArray *)constraints;
- (void)removeConstraint:(NSLayoutConstraint *)constraint;
- (void)addTrackingArea:(NSTrackingArea *)trackingArea;
- (void)removeTrackingArea:(NSTrackingArea *)trackingArea;
- (void)updateTrackingAreas;
- (void)invalidateIntrinsicContentSize;
- (void)viewDidChangeEffectiveAppearance;
- (BOOL)acceptsFirstMouse:(NSEvent *)event;
- (void)layout;
- (void)layoutSubtreeIfNeeded;
- (CALayer *)makeBackingLayer;
- (void)setNeedsDisplayInRect:(NSRect)invalidRect;
- (void)displayIfNeeded;
- (void)drawRect:(NSRect)dirtyRect;
- (NSView *)hitTest:(NSPoint)point;
- (NSPoint)convertPoint:(NSPoint)point fromView:(NSView *)view;
- (NSPoint)convertPoint:(NSPoint)point toView:(NSView *)view;
- (NSRect)convertRect:(NSRect)rect toView:(NSView *)view;
- (void)viewDidMoveToWindow;
@end

/* --- NSControl --- */

KAK_EXPORT
@interface NSControl : NSView
@property (nonatomic, assign) id target;
@property (nonatomic) SEL action;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, getter=isHighlighted) BOOL highlighted;
@property (nonatomic, copy) NSString *stringValue;
@property (nonatomic) int intValue;
@property (nonatomic) NSInteger integerValue;
@property (nonatomic) double doubleValue;
@property (nonatomic) float floatValue;
@property (nonatomic, retain) NSFont *font;
@property (nonatomic) NSTextAlignment alignment;
@property (nonatomic) NSUInteger lineBreakMode;
@property (nonatomic, retain) NSCell *cell;
- (BOOL)sendAction:(SEL)action to:(id)target;
- (void)performClick:(id)sender;
@end

/* --- NSButton --- */

KAK_EXPORT
@interface NSButton : NSControl
@property (nonatomic, copy) NSString *title;
@property (nonatomic, retain) NSImage *image;
@property (nonatomic, getter=isBordered) BOOL bordered;
@property (nonatomic) NSBezelStyle bezelStyle;
@property (nonatomic) NSButtonType buttonType;
@property (nonatomic) NSControlStateValue state;
@property (nonatomic, retain) NSColor *bezelColor;
+ (instancetype)buttonWithTitle:(NSString *)title target:(id)target action:(SEL)action;
+ (instancetype)checkboxWithTitle:(NSString *)title target:(id)target action:(SEL)action;
- (void)setButtonType:(NSButtonType)type;
@end

/* --- NSTextField --- */

@protocol NSTextFieldDelegate <NSObject>
@optional
- (void)controlTextDidChange:(NSNotification *)obj;
- (void)controlTextDidEndEditing:(NSNotification *)obj;
@end

KAK_EXPORT
@interface NSTextField : NSControl
@property (nonatomic, copy) NSString *placeholderString;
@property (nonatomic, getter=isEditable) BOOL editable;
@property (nonatomic, getter=isSelectable) BOOL selectable;
@property (nonatomic, getter=isBordered) BOOL bordered;
@property (nonatomic, getter=isBezeled) BOOL bezeled;
@property (nonatomic) BOOL drawsBackground;
@property (nonatomic, retain) NSColor *textColor;
@property (nonatomic, retain) NSColor *backgroundColor;
@property (nonatomic, assign) id<NSTextFieldDelegate> delegate;
+ (instancetype)labelWithString:(NSString *)stringValue;
+ (instancetype)textFieldWithString:(NSString *)stringValue;
@end

/* --- NSPopUpButton --- */

KAK_EXPORT
@interface NSPopUpButton : NSButton
@property (nonatomic, retain) NSMenu *menu;
@property (nonatomic) BOOL pullsDown;
@property (nonatomic, readonly, copy) NSArray *itemArray;
@property (nonatomic, readonly) NSInteger numberOfItems;
@property (nonatomic, readonly, copy) NSArray *itemTitles;
@property (nonatomic, readonly) NSInteger indexOfSelectedItem;
@property (nonatomic, readonly) NSMenuItem *selectedItem;
@property (nonatomic, readonly, copy) NSString *titleOfSelectedItem;

- (instancetype)initWithFrame:(NSRect)frameRect pullsDown:(BOOL)flag;
- (void)addItemWithTitle:(NSString *)title;
- (void)addItemsWithTitles:(NSArray *)itemTitles;
- (void)removeAllItems;
- (void)removeItemWithTitle:(NSString *)title;
- (void)removeItemAtIndex:(NSInteger)index;
- (void)selectItemAtIndex:(NSInteger)index;
- (void)selectItemWithTitle:(NSString *)title;
- (void)selectItem:(NSMenuItem *)item;
- (NSMenuItem *)itemAtIndex:(NSInteger)index;
- (NSString *)itemTitleAtIndex:(NSInteger)index;
@end

/* --- NSColorWell --- */

KAK_EXPORT
@interface NSColorWell : NSControl
@property (nonatomic, copy) NSColor *color;
@property (nonatomic, readonly, getter=isActive) BOOL active;
@property (nonatomic, getter=isBordered) BOOL bordered;
- (void)activate:(BOOL)exclusive;
- (void)deactivate;
- (void)drawWellInside:(NSRect)insideRect;
@end

/* --- NSClipView & NSScrollView --- */

KAK_EXPORT
@interface NSClipView : NSView
@property (nonatomic, retain) NSView *documentView;
@property (nonatomic) BOOL drawsBackground;
@property (nonatomic, copy) NSColor *backgroundColor;
@property (nonatomic, readonly) NSRect documentVisibleRect;
- (void)scrollToPoint:(NSPoint)newOrigin;
@end

KAK_EXPORT
@interface NSScrollView : NSView
@property (nonatomic, retain) NSClipView *contentView;
@property (nonatomic, retain) NSView *documentView;
@property (nonatomic) BOOL hasVerticalScroller;
@property (nonatomic) BOOL hasHorizontalScroller;
@property (nonatomic) BOOL autohidesScrollers;
@property (nonatomic) BOOL drawsBackground;
@property (nonatomic, copy) NSColor *backgroundColor;
@property (nonatomic) NSBorderType borderType;
@property (nonatomic, readonly) NSRect documentVisibleRect;
@end

/* --- NSTableColumn, NSTableCellView & NSTableView --- */

KAK_EXPORT
@interface NSTableColumn : NSObject <NSCoding>
@property (nonatomic, copy) NSUserInterfaceItemIdentifier identifier;
@property (nonatomic, copy) NSString *title;
@property (nonatomic) CGFloat width;
@property (nonatomic) CGFloat minWidth;
@property (nonatomic) CGFloat maxWidth;
@property (nonatomic, retain) NSTableHeaderCell *headerCell;
@property (nonatomic, retain) NSCell *dataCell;
@property (nonatomic, getter=isEditable) BOOL editable;
@property (nonatomic) NSUInteger resizingMask;
@property (nonatomic, assign) NSTableView *tableView;
- (instancetype)initWithIdentifier:(NSUserInterfaceItemIdentifier)identifier;
@end

KAK_EXPORT
@interface NSTableCellView : NSView
@property (nonatomic, assign) NSTextField *textField;
@property (nonatomic, assign) NSView *imageView;
@property (nonatomic, retain) id objectValue;
@end

@protocol NSTableViewDataSource <NSObject>
@optional
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView;
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
@end

@protocol NSTableViewDelegate <NSObject>
@optional
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
- (CGFloat)tableView:(NSTableView *)tableView heightOfRow:(NSInteger)row;
- (BOOL)tableView:(NSTableView *)tableView shouldSelectRow:(NSInteger)row;
- (void)tableViewSelectionDidChange:(NSNotification *)notification;
@end

KAK_EXPORT
@interface NSTableView : NSControl
@property (nonatomic, assign) id<NSTableViewDataSource> dataSource;
@property (nonatomic, assign) id<NSTableViewDelegate> delegate;
@property (nonatomic, readonly, copy) NSArray *tableColumns;
@property (nonatomic) CGFloat rowHeight;
@property (nonatomic) NSSize intercellSpacing;
@property (nonatomic, readonly) NSInteger numberOfRows;
@property (nonatomic, readonly) NSInteger selectedRow;
@property (nonatomic, readonly, copy) NSIndexSet *selectedRowIndexes;
@property (nonatomic, readonly) NSInteger clickedRow;
@property (nonatomic, readonly) NSInteger clickedColumn;
@property (nonatomic) SEL doubleAction;
@property (nonatomic, copy) NSColor *backgroundColor;
@property (nonatomic) BOOL usesAlternatingRowBackgroundColors;

- (void)addTableColumn:(NSTableColumn *)tableColumn;
- (void)removeTableColumn:(NSTableColumn *)tableColumn;
- (void)reloadData;
- (void)selectRowIndexes:(NSIndexSet *)indexes byExtendingSelection:(BOOL)extend;
- (void)deselectRow:(NSInteger)row;
- (void)deselectAll:(id)sender;
- (void)registerNib:(NSNib *)nib forIdentifier:(NSUserInterfaceItemIdentifier)identifier;
- (NSView *)makeViewWithIdentifier:(NSUserInterfaceItemIdentifier)identifier owner:(id)owner;
- (NSRect)rectOfRow:(NSInteger)row;
@end

/* --- NSStackView --- */

KAK_EXPORT
@interface NSStackView : NSView
@property (nonatomic) NSUserInterfaceLayoutOrientation orientation;
@property (nonatomic) CGFloat spacing;
@property (nonatomic, readonly, copy) NSArray *arrangedSubviews;
@property (nonatomic, readonly, copy) NSArray *views;
+ (instancetype)stackViewWithViews:(NSArray *)views;
- (void)addArrangedSubview:(NSView *)view;
- (void)removeArrangedSubview:(NSView *)view;
@end

/* --- NSNib, NSStoryboard, NSViewController & NSWindowController --- */

KAK_EXPORT
@interface NSNib : NSObject <NSCoding>
- (instancetype)initWithNibNamed:(NSNibName)nibName bundle:(NSBundle *)bundle;
- (instancetype)initWithNibData:(NSData *)nibData bundle:(NSBundle *)bundle;
- (BOOL)instantiateWithOwner:(id)owner topLevelObjects:(NSArray **)topLevelObjects;
@end

KAK_EXPORT
@interface NSStoryboard : NSObject
+ (NSStoryboard *)storyboardWithName:(NSStoryboardName)name bundle:(NSBundle *)storyboardBundleOrNil;
- (id)instantiateInitialController;
- (id)instantiateControllerWithIdentifier:(NSStoryboardSceneIdentifier)identifier;
@end

KAK_EXPORT
@interface NSViewController : NSResponder
@property (nonatomic, retain) NSView *view;
@property (nonatomic, readonly, getter=isViewLoaded) BOOL viewLoaded;
@property (nonatomic, readonly, copy) NSNibName nibName;
@property (nonatomic, readonly, retain) NSBundle *nibBundle;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, retain) NSStoryboard *storyboard;
@property (nonatomic, retain) id representedObject;

- (instancetype)initWithNibName:(NSNibName)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil;
- (void)loadView;
- (void)viewDidLoad;
- (void)viewWillAppear;
- (void)viewDidAppear;
- (void)viewWillDisappear;
- (void)viewDidDisappear;
@end

KAK_EXPORT
@interface NSWindowController : NSResponder
@property (nonatomic, retain) NSWindow *window;
@property (nonatomic, retain) NSViewController *contentViewController;
@property (nonatomic, retain) NSStoryboard *storyboard;
@property (nonatomic, readonly, copy) NSNibName windowNibName;
@property (nonatomic, readonly, getter=isWindowLoaded) BOOL windowLoaded;
@property (nonatomic) BOOL shouldCascadeWindows;

- (instancetype)initWithWindow:(NSWindow *)window;
- (instancetype)initWithWindowNibName:(NSNibName)windowNibName;
- (void)loadWindow;
- (void)windowDidLoad;
- (void)showWindow:(id)sender;
- (void)close;
@end

/* --- NSStatusBar & NSStatusItem --- */

KAK_EXPORT
@interface NSStatusBarButton : NSButton
@end

KAK_EXPORT
@interface NSStatusItem : NSObject
@property (nonatomic, readonly, assign) NSStatusBar *statusBar;
@property (nonatomic) CGFloat length;
@property (nonatomic, readonly) NSStatusBarButton *button;
@property (nonatomic, retain) NSView *view;
@property (nonatomic, retain) NSMenu *menu;
@property (nonatomic, getter=isVisible) BOOL visible;
@property (nonatomic) BOOL highlightMode;
@property (nonatomic, copy) NSString *autosaveName;
@property (nonatomic, copy) NSString *title;
- (void)popUpStatusItemMenu:(NSMenu *)menu;
@end

KAK_EXPORT
@interface NSStatusBar : NSObject
@property (nonatomic, readonly) CGFloat thickness;
+ (NSStatusBar *)systemStatusBar;
- (NSStatusItem *)statusItemWithLength:(CGFloat)length;
- (void)removeStatusItem:(NSStatusItem *)item;
@end

/* --- NSWindow --- */

@protocol NSWindowDelegate <NSObject>
@optional
- (void)windowDidResize:(NSNotification *)notification;
- (void)windowDidBecomeKey:(NSNotification *)notification;
- (void)windowDidMove:(NSNotification *)notification;
- (void)windowWillClose:(NSNotification *)notification;
- (BOOL)windowShouldClose:(NSWindow *)sender;
@end

KAK_EXPORT
@interface NSWindow : NSResponder
@property (nonatomic, copy) NSString *title;
@property (nonatomic, retain) NSView *contentView;
@property (nonatomic, retain) NSViewController *contentViewController;
@property (nonatomic, readonly) NSRect frame;
@property (nonatomic) NSWindowStyleMask styleMask;
@property (nonatomic) NSWindowLevel level;
@property (nonatomic, getter=isOpaque) BOOL opaque;
@property (nonatomic) BOOL hasShadow;
@property (nonatomic, getter=isMovableByWindowBackground) BOOL movableByWindowBackground;
@property (nonatomic) BOOL titlebarAppearsTransparent;
@property (nonatomic) BOOL ignoresMouseEvents;
@property (nonatomic) NSWindowCollectionBehavior collectionBehavior;
@property (nonatomic, readonly) CGFloat backingScaleFactor;
@property (nonatomic, readonly) NSScreen *screen;
@property (nonatomic, assign) id<NSWindowDelegate> delegate;
@property (nonatomic, retain) NSColor *backgroundColor;
@property (nonatomic, readonly, assign) NSResponder *firstResponder;
@property (nonatomic, readonly, getter=isKeyWindow) BOOL keyWindow;
@property (nonatomic, readonly, getter=isMainWindow) BOOL mainWindow;
@property (nonatomic, readonly) BOOL canBecomeKeyWindow;
@property (nonatomic, readonly) BOOL canBecomeMainWindow;
@property (nonatomic, readonly, getter=isVisible) BOOL visible;
@property (nonatomic, readonly) NSInteger windowNumber;
@property (nonatomic, retain) NSAppearance *appearance;
@property (nonatomic, readonly) NSAppearance *effectiveAppearance;
@property (nonatomic) NSSize contentAspectRatio;
@property (nonatomic) NSSize contentMinSize;
@property (nonatomic) NSSize contentMaxSize;
@property (nonatomic) NSSize minSize;
@property (nonatomic, getter=isReleasedWhenClosed) BOOL releasedWhenClosed;
@property (nonatomic, readonly, assign) NSWindow *parentWindow;

- (instancetype)initWithContentRect:(NSRect)contentRect
                          styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backingStoreType
                              defer:(BOOL)flag;
- (NSRect)contentRectForFrameRect:(NSRect)frameRect;
- (NSRect)frameRectForContentRect:(NSRect)contentRect;
- (NSRect)convertRectToScreen:(NSRect)rect;
- (void)setFrame:(NSRect)frameRect display:(BOOL)flag;
- (void)setFrameOrigin:(NSPoint)point;
- (void)setFrameSize:(NSSize)size;
- (void)setContentSize:(NSSize)size;
- (void)center;
- (void)makeKeyWindow;
- (void)makeKeyAndOrderFront:(id)sender;
- (void)orderFront:(id)sender;
- (void)orderFrontRegardless;
- (void)orderOut:(id)sender;
- (void)close;
- (void)addChildWindow:(NSWindow *)childWin ordered:(NSWindowOrderingMode)place;
- (void)removeChildWindow:(NSWindow *)childWin;
- (BOOL)makeFirstResponder:(NSResponder *)responder;
- (void)sendEvent:(NSEvent *)event;
- (void)display;
- (void)displayIfNeeded;
- (void)update;
@end

KAK_EXPORT
@interface NSPanel : NSWindow
@property (nonatomic, getter=isFloatingPanel) BOOL floatingPanel;
@property (nonatomic) BOOL becomesKeyOnlyIfNeeded;
@property (nonatomic) BOOL worksWhenModal;
@property (nonatomic) BOOL hidesOnDeactivate;
@end

/* --- NSApplication --- */

@protocol NSApplicationDelegate <NSObject>
@optional
- (void)applicationWillFinishLaunching:(NSNotification *)notification;
- (void)applicationDidFinishLaunching:(NSNotification *)notification;
- (void)applicationWillTerminate:(NSNotification *)notification;
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender;
@end

KAK_EXPORT
@interface NSApplication : NSResponder
@property (nonatomic, assign) id<NSApplicationDelegate> delegate;
@property (nonatomic, retain) NSMenu *mainMenu;
@property (nonatomic, readonly, copy) NSArray *windows;
@property (nonatomic, readonly, assign) NSWindow *keyWindow;
@property (nonatomic, readonly, assign) NSWindow *mainWindow;
@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, readonly, getter=isActive) BOOL active;
@property (nonatomic, retain) NSAppearance *appearance;
@property (nonatomic, readonly) NSAppearance *effectiveAppearance;
@property (nonatomic, retain) NSImage *applicationIconImage;

+ (NSApplication *)sharedApplication;
- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)activationPolicy;
- (NSApplicationActivationPolicy)activationPolicy;
- (void)activate;
- (void)activateIgnoringOtherApps:(BOOL)flag;
- (void)finishLaunching;
- (void)run;
- (void)stop:(id)sender;
- (void)terminate:(id)sender;
- (NSEvent *)nextEventMatchingMask:(NSEventMask)mask
                         untilDate:(NSDate *)expiration
                            inMode:(NSRunLoopMode)mode
                           dequeue:(BOOL)deqFlag;
- (void)sendEvent:(NSEvent *)event;
- (void)updateWindows;
- (void)postEvent:(NSEvent *)event atStart:(BOOL)flag;
@end

/* --- Catalyst Typography & Toolbar Compatibility (KidoAKCatalystCompat.m) --- */

typedef NS_ENUM(NSUInteger, NSLineBreakMode) {
    NSLineBreakByWordWrapping     = 0,
    NSLineBreakByCharWrapping     = 1,
    NSLineBreakByClipping         = 2,
    NSLineBreakByTruncatingHead   = 3,
    NSLineBreakByTruncatingTail   = 4,
    NSLineBreakByTruncatingMiddle = 5,
};

typedef NS_ENUM(NSInteger, NSWritingDirection) {
    NSWritingDirectionNatural     = -1,
    NSWritingDirectionLeftToRight = 0,
    NSWritingDirectionRightToLeft = 1,
};

KAK_EXPORT
@interface NSParagraphStyle : NSObject <NSCopying, NSMutableCopying, NSCoding>
@property (nonatomic, readonly) NSTextAlignment alignment;
@property (nonatomic, readonly) NSLineBreakMode lineBreakMode;
@property (nonatomic, readonly) CGFloat lineSpacing;
@property (nonatomic, readonly) CGFloat paragraphSpacing;
@property (nonatomic, readonly) CGFloat paragraphSpacingBefore;
@property (nonatomic, readonly) CGFloat firstLineHeadIndent;
@property (nonatomic, readonly) CGFloat headIndent;
@property (nonatomic, readonly) CGFloat tailIndent;
@property (nonatomic, readonly) CGFloat minimumLineHeight;
@property (nonatomic, readonly) CGFloat maximumLineHeight;
@property (nonatomic, readonly) CGFloat lineHeightMultiple;
@property (nonatomic, readonly) CGFloat defaultTabInterval;
@property (nonatomic, readonly) float hyphenationFactor;
@property (nonatomic, readonly) NSWritingDirection baseWritingDirection;
@property (nonatomic, readonly, copy) NSArray *tabStops;
+ (NSParagraphStyle *)defaultParagraphStyle;
@end

KAK_EXPORT
@interface NSMutableParagraphStyle : NSParagraphStyle
@property (nonatomic) NSTextAlignment alignment;
@property (nonatomic) NSLineBreakMode lineBreakMode;
@property (nonatomic) CGFloat lineSpacing;
@property (nonatomic) CGFloat paragraphSpacing;
@property (nonatomic) CGFloat paragraphSpacingBefore;
@property (nonatomic) CGFloat firstLineHeadIndent;
@property (nonatomic) CGFloat headIndent;
@property (nonatomic) CGFloat tailIndent;
@property (nonatomic) CGFloat minimumLineHeight;
@property (nonatomic) CGFloat maximumLineHeight;
@property (nonatomic) CGFloat lineHeightMultiple;
@property (nonatomic) CGFloat defaultTabInterval;
@property (nonatomic) float hyphenationFactor;
@property (nonatomic) NSWritingDirection baseWritingDirection;
@property (nonatomic, copy) NSArray *tabStops;
- (void)setParagraphStyle:(NSParagraphStyle *)obj;
@end

typedef NSString *NSToolbarIdentifier;
typedef NSString *NSToolbarItemIdentifier;

typedef NS_ENUM(NSUInteger, NSToolbarDisplayMode) {
    NSToolbarDisplayModeDefault      = 0,
    NSToolbarDisplayModeIconAndLabel = 1,
    NSToolbarDisplayModeIconOnly     = 2,
    NSToolbarDisplayModeLabelOnly    = 3,
};

typedef NS_ENUM(NSUInteger, NSToolbarSizeMode) {
    NSToolbarSizeModeDefault = 0,
    NSToolbarSizeModeRegular = 1,
    NSToolbarSizeModeSmall   = 2,
};

@class NSToolbar, NSToolbarItem;

@protocol NSToolbarDelegate <NSObject>
@optional
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
     itemForItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier
 willBeInsertedIntoToolbar:(BOOL)flag;
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar;
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar;
@end

KAK_EXPORT
@interface NSToolbarItem : NSObject <NSCopying>
@property (nonatomic, readonly, copy) NSToolbarItemIdentifier itemIdentifier;
@property (nonatomic, readonly, assign) NSToolbar *toolbar;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, copy) NSString *paletteLabel;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *toolTip;
@property (nonatomic, retain) id image;
@property (nonatomic, retain) NSView *view;
@property (nonatomic) NSSize minSize;
@property (nonatomic) NSSize maxSize;
@property (nonatomic) NSInteger visibilityPriority;
@property (nonatomic) NSInteger tag;
@property (nonatomic, assign) id target;
@property (nonatomic) SEL action;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic) BOOL autovalidates;
@property (nonatomic, getter=isNavigational) BOOL navigational;
@property (nonatomic, getter=isBordered) BOOL bordered;
@property (nonatomic, retain) NSMenuItem *menuFormRepresentation;
- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier;
- (void)validate;
@end

KAK_EXPORT
@interface NSToolbar : NSObject
@property (nonatomic, readonly, copy) NSToolbarIdentifier identifier;
@property (nonatomic) NSToolbarDisplayMode displayMode;
@property (nonatomic) NSToolbarSizeMode sizeMode;
@property (nonatomic) BOOL showsBaselineSeparator;
@property (nonatomic) BOOL allowsUserCustomization;
@property (nonatomic) BOOL allowsExtensionItems;
@property (nonatomic) BOOL autosavesConfiguration;
@property (nonatomic, getter=isVisible) BOOL visible;
@property (nonatomic, copy) NSToolbarItemIdentifier centeredItemIdentifier;
@property (nonatomic, copy) NSToolbarItemIdentifier selectedItemIdentifier;
@property (nonatomic, assign) id<NSToolbarDelegate> delegate;
@property (nonatomic, readonly, copy) NSArray *items;
@property (nonatomic, readonly, copy) NSArray *visibleItems;
- (instancetype)initWithIdentifier:(NSToolbarIdentifier)identifier;
- (void)insertItemWithItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier atIndex:(NSInteger)index;
- (void)removeItemAtIndex:(NSInteger)index;
- (void)validateVisibleItems;
- (NSDictionary *)configurationDictionary;
- (void)setConfigurationFromDictionary:(NSDictionary *)configDict;
@end

typedef CGFloat UIFontWeight;
KAK_EXPORT extern const UIFontWeight UIFontWeightUltraLight;
KAK_EXPORT extern const UIFontWeight UIFontWeightThin;
KAK_EXPORT extern const UIFontWeight UIFontWeightLight;
KAK_EXPORT extern const UIFontWeight UIFontWeightRegular;
KAK_EXPORT extern const UIFontWeight UIFontWeightMedium;
KAK_EXPORT extern const UIFontWeight UIFontWeightSemibold;
KAK_EXPORT extern const UIFontWeight UIFontWeightBold;
KAK_EXPORT extern const UIFontWeight UIFontWeightHeavy;
KAK_EXPORT extern const UIFontWeight UIFontWeightBlack;

typedef NS_OPTIONS(uint32_t, UIFontDescriptorSymbolicTraits) {
    UIFontDescriptorTraitItalic       = (1u << 0),
    UIFontDescriptorTraitBold         = (1u << 1),
    UIFontDescriptorTraitExpanded     = (1u << 5),
    UIFontDescriptorTraitCondensed    = (1u << 6),
    UIFontDescriptorTraitMonoSpace    = (1u << 10),
    UIFontDescriptorTraitVertical     = (1u << 11),
    UIFontDescriptorTraitUIOptimized  = (1u << 12),
    UIFontDescriptorTraitTightLeading = (1u << 15),
    UIFontDescriptorTraitLooseLeading = (1u << 16),
    UIFontDescriptorClassMask         = 0xF0000000u,
};

typedef NSString *UIFontDescriptorAttributeName;
typedef NSString *UIFontDescriptorTraitKey;
typedef NSString *UIFontDescriptorSystemDesign;
typedef NSString *UIFontTextStyle;

KAK_EXPORT extern UIFontDescriptorAttributeName const UIFontDescriptorFamilyAttribute;
KAK_EXPORT extern UIFontDescriptorAttributeName const UIFontDescriptorNameAttribute;
KAK_EXPORT extern UIFontDescriptorAttributeName const UIFontDescriptorFaceAttribute;
KAK_EXPORT extern UIFontDescriptorAttributeName const UIFontDescriptorSizeAttribute;
KAK_EXPORT extern UIFontDescriptorAttributeName const UIFontDescriptorTraitsAttribute;
KAK_EXPORT extern UIFontDescriptorAttributeName const UIFontDescriptorFeatureSettingsAttribute;

KAK_EXPORT extern UIFontDescriptorTraitKey const UIFontSymbolicTrait;
KAK_EXPORT extern UIFontDescriptorTraitKey const UIFontWeightTrait;
KAK_EXPORT extern UIFontDescriptorTraitKey const UIFontWidthTrait;
KAK_EXPORT extern UIFontDescriptorTraitKey const UIFontSlantTrait;

KAK_EXPORT extern UIFontDescriptorSystemDesign const UIFontDescriptorSystemDesignDefault;
KAK_EXPORT extern UIFontDescriptorSystemDesign const UIFontDescriptorSystemDesignRounded;
KAK_EXPORT extern UIFontDescriptorSystemDesign const UIFontDescriptorSystemDesignSerif;
KAK_EXPORT extern UIFontDescriptorSystemDesign const UIFontDescriptorSystemDesignMonospaced;

KAK_EXPORT
@interface UIFontDescriptor : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, copy) NSString *postscriptName;
@property (nonatomic, readonly) CGFloat pointSize;
@property (nonatomic, readonly) CGAffineTransform matrix;
@property (nonatomic, readonly) UIFontDescriptorSymbolicTraits symbolicTraits;
@property (nonatomic, readonly, copy) NSDictionary *fontAttributes;
+ (UIFontDescriptor *)fontDescriptorWithFontAttributes:(NSDictionary *)attributes;
+ (UIFontDescriptor *)fontDescriptorWithName:(NSString *)fontName size:(CGFloat)size;
+ (UIFontDescriptor *)fontDescriptorWithName:(NSString *)fontName matrix:(CGAffineTransform)matrix;
+ (UIFontDescriptor *)preferredFontDescriptorWithTextStyle:(UIFontTextStyle)style;
+ (UIFontDescriptor *)preferredFontDescriptorWithTextStyle:(UIFontTextStyle)style
                             compatibleWithTraitCollection:(id)traitCollection;
- (instancetype)initWithFontAttributes:(NSDictionary *)attributes;
- (id)objectForKey:(UIFontDescriptorAttributeName)anAttribute;
- (UIFontDescriptor *)fontDescriptorByAddingAttributes:(NSDictionary *)attributes;
- (UIFontDescriptor *)fontDescriptorWithSymbolicTraits:(UIFontDescriptorSymbolicTraits)symbolicTraits;
- (UIFontDescriptor *)fontDescriptorWithSize:(CGFloat)newPointSize;
- (UIFontDescriptor *)fontDescriptorWithMatrix:(CGAffineTransform)matrix;
- (UIFontDescriptor *)fontDescriptorWithFace:(NSString *)newFace;
- (UIFontDescriptor *)fontDescriptorWithFamily:(NSString *)newFamily;
- (UIFontDescriptor *)fontDescriptorWithDesign:(UIFontDescriptorSystemDesign)design;
- (NSArray *)matchingFontDescriptorsWithMandatoryKeys:(NSSet *)mandatoryKeys;
- (CTFontDescriptorRef)kidoCTFontDescriptorRef;
@end

KAK_EXPORT
@interface UIFont : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, copy) NSString *familyName;
@property (nonatomic, readonly, copy) NSString *fontName;
@property (nonatomic, readonly) CGFloat pointSize;
@property (nonatomic, readonly) CGFloat ascender;
@property (nonatomic, readonly) CGFloat descender;
@property (nonatomic, readonly) CGFloat capHeight;
@property (nonatomic, readonly) CGFloat xHeight;
@property (nonatomic, readonly) CGFloat lineHeight;
@property (nonatomic, readonly) CGFloat leading;
@property (nonatomic, readonly) UIFontDescriptor *fontDescriptor;
+ (UIFont *)systemFontOfSize:(CGFloat)fontSize;
+ (UIFont *)systemFontOfSize:(CGFloat)fontSize weight:(UIFontWeight)weight;
+ (UIFont *)boldSystemFontOfSize:(CGFloat)fontSize;
+ (UIFont *)italicSystemFontOfSize:(CGFloat)fontSize;
+ (UIFont *)monospacedSystemFontOfSize:(CGFloat)fontSize weight:(UIFontWeight)weight;
+ (UIFont *)monospacedDigitSystemFontOfSize:(CGFloat)fontSize weight:(UIFontWeight)weight;
+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style;
+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style
        compatibleWithTraitCollection:(id)traitCollection;
+ (UIFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize;
+ (UIFont *)fontWithDescriptor:(UIFontDescriptor *)descriptor size:(CGFloat)pointSize;
+ (NSArray *)familyNames;
+ (NSArray *)fontNamesForFamilyName:(NSString *)familyName;
+ (CGFloat)labelFontSize;
+ (CGFloat)buttonFontSize;
+ (CGFloat)smallSystemFontSize;
+ (CGFloat)systemFontSize;
- (UIFont *)fontWithSize:(CGFloat)fontSize;
- (CTFontRef)kidoCTFontRef;
@end

#ifdef __cplusplus
}
#endif
#endif /* KIDO_APPKIT_H */
