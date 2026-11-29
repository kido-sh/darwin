/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room AppKit.framework public umbrella header (Apple ABI compatible).
 * Standard macOS apps import ONLY <AppKit/AppKit.h>, <CoreText/CoreText.h>,
 * <CoreGraphics/CoreGraphics.h>, <QuartzCore/QuartzCore.h>, <Metal/Metal.h>.
 */
#pragma once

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
KAK_EXPORT extern NSString *const NSPasteboardTypeString;
KAK_EXPORT extern NSString *const NSAppearanceNameAqua;
KAK_EXPORT extern NSString *const NSAppearanceNameDarkAqua;
KAK_EXPORT extern NSString *const NSApplicationWillFinishLaunchingNotification;
KAK_EXPORT extern NSString *const NSApplicationDidFinishLaunchingNotification;
KAK_EXPORT extern NSString *const NSApplicationWillTerminateNotification;
KAK_EXPORT extern NSString *const NSWindowWillCloseNotification;
KAK_EXPORT extern NSString *const NSWindowDidBecomeKeyNotification;
KAK_EXPORT extern NSString *const NSWindowDidResizeNotification;
KAK_EXPORT extern NSString *const NSControlTextDidChangeNotification;

/* --- Standard Apple ABI Enums --- */

typedef NS_OPTIONS(NSUInteger, NSWindowStyleMask) {
    NSWindowStyleMaskBorderless            = 0,
    NSWindowStyleMaskTitled                = 1UL << 0,
    NSWindowStyleMaskClosable              = 1UL << 1,
    NSWindowStyleMaskMiniaturizable        = 1UL << 2,
    NSWindowStyleMaskResizable             = 1UL << 3,
    NSWindowStyleMaskUtilityWindow         = 1UL << 4,
    NSWindowStyleMaskDocModalWindow        = 1UL << 6,
    NSWindowStyleMaskNonactivatingPanel    = 1UL << 7,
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
    NSBezelStyleAutomatic    = 0,
    NSBezelStylePush         = 1,
    NSBezelStyleFlexiblePush = 2,
    NSBezelStyleRounded      = 1,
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
       NSAppearance, NSControl, NSButton, NSTextField;

/* Global shared application pointer (Apple ABI). */
KAK_EXPORT extern NSApplication *NSApp;
KAK_EXPORT int NSApplicationMain(int argc, const char *argv[]);

/* --- NSResponder --- */

KAK_EXPORT
@interface NSResponder : NSObject
@property (nonatomic, assign) NSResponder *nextResponder;
@property (nonatomic, readonly) BOOL acceptsFirstResponder;
- (BOOL)becomeFirstResponder;
- (BOOL)resignFirstResponder;
- (void)mouseDown:(NSEvent *)event;
- (void)mouseDragged:(NSEvent *)event;
- (void)mouseUp:(NSEvent *)event;
- (void)rightMouseDown:(NSEvent *)event;
- (void)rightMouseUp:(NSEvent *)event;
- (void)mouseMoved:(NSEvent *)event;
- (void)scrollWheel:(NSEvent *)event;
- (void)keyDown:(NSEvent *)event;
- (void)keyUp:(NSEvent *)event;
- (void)flagsChanged:(NSEvent *)event;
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
@end

/* --- NSColor --- */

KAK_EXPORT
@interface NSColor : NSObject <NSCopying>
@property (nonatomic, readonly) CGFloat redComponent;
@property (nonatomic, readonly) CGFloat greenComponent;
@property (nonatomic, readonly) CGFloat blueComponent;
@property (nonatomic, readonly) CGFloat alphaComponent;
@property (nonatomic, readonly) CGColorRef CGColor;

+ (NSColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithSRGBRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithCalibratedRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha;
+ (NSColor *)colorWithCGColor:(CGColorRef)cgColor;
+ (NSColor *)whiteColor;
+ (NSColor *)blackColor;
+ (NSColor *)clearColor;
+ (NSColor *)redColor;
+ (NSColor *)greenColor;
+ (NSColor *)blueColor;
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
- (NSColor *)colorWithAlphaComponent:(CGFloat)alpha;
- (void)set;
- (void)setFill;
- (void)setStroke;
@end

/* --- NSFont --- */

KAK_EXPORT
@interface NSFont : NSObject <NSCopying>
@property (nonatomic, readonly, copy) NSString *fontName;
@property (nonatomic, readonly, copy) NSString *familyName;
@property (nonatomic, readonly) CGFloat pointSize;
@property (nonatomic, readonly) CGFloat ascender;
@property (nonatomic, readonly) CGFloat descender;
@property (nonatomic, readonly) CGFloat leading;
@property (nonatomic, readonly) CGFloat capHeight;
@property (nonatomic, readonly) CGFloat xHeight;

+ (NSFont *)systemFontOfSize:(CGFloat)fontSize;
+ (NSFont *)systemFontOfSize:(CGFloat)fontSize weight:(NSFontWeight)weight;
+ (NSFont *)boldSystemFontOfSize:(CGFloat)fontSize;
+ (NSFont *)monospacedSystemFontOfSize:(CGFloat)fontSize weight:(NSFontWeight)weight;
+ (NSFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize;
- (CTFontRef)kidoCTFontRef;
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
@interface NSMenuItem : NSObject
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
- (instancetype)initWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode;
+ (NSMenuItem *)separatorItem;
@end

KAK_EXPORT
@interface NSMenu : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, readonly, copy) NSArray *itemArray;
- (instancetype)initWithTitle:(NSString *)title;
- (void)addItem:(NSMenuItem *)newItem;
- (NSMenuItem *)addItemWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode;
- (void)removeAllItems;
@end

/* --- NSView --- */

KAK_EXPORT
@interface NSView : NSResponder
@property (nonatomic) NSRect frame;
@property (nonatomic) NSRect bounds;
@property (nonatomic, readonly, getter=isFlipped) BOOL flipped;
@property (nonatomic, getter=isHidden) BOOL hidden;
@property (nonatomic) CGFloat alphaValue;
@property (nonatomic) NSInteger tag;
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, readonly, assign) NSView *superview;
@property (nonatomic, readonly, copy) NSArray *subviews;
@property (nonatomic, readonly, assign) NSWindow *window;
@property (nonatomic) BOOL wantsLayer;
@property (nonatomic, retain) CALayer *layer;
@property (nonatomic) BOOL needsDisplay;

- (instancetype)initWithFrame:(NSRect)frameRect;
- (void)addSubview:(NSView *)view;
- (void)removeFromSuperview;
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
- (BOOL)sendAction:(SEL)action to:(id)target;
- (void)performClick:(id)sender;
@end

/* --- NSButton --- */

KAK_EXPORT
@interface NSButton : NSControl
@property (nonatomic, copy) NSString *title;
@property (nonatomic) NSBezelStyle bezelStyle;
@property (nonatomic) NSButtonType buttonType;
@property (nonatomic) NSControlStateValue state;
@property (nonatomic, retain) NSColor *bezelColor;
+ (instancetype)buttonWithTitle:(NSString *)title target:(id)target action:(SEL)action;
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

/* --- NSWindow --- */

@protocol NSWindowDelegate <NSObject>
@optional
- (void)windowDidResize:(NSNotification *)notification;
- (void)windowDidBecomeKey:(NSNotification *)notification;
- (void)windowWillClose:(NSNotification *)notification;
- (BOOL)windowShouldClose:(NSWindow *)sender;
@end

KAK_EXPORT
@interface NSWindow : NSResponder
@property (nonatomic, copy) NSString *title;
@property (nonatomic, retain) NSView *contentView;
@property (nonatomic, readonly) NSRect frame;
@property (nonatomic, readonly) NSWindowStyleMask styleMask;
@property (nonatomic, readonly) CGFloat backingScaleFactor;
@property (nonatomic, readonly) NSScreen *screen;
@property (nonatomic, assign) id<NSWindowDelegate> delegate;
@property (nonatomic, retain) NSColor *backgroundColor;
@property (nonatomic, readonly, assign) NSResponder *firstResponder;
@property (nonatomic, readonly, getter=isKeyWindow) BOOL keyWindow;
@property (nonatomic, readonly, getter=isMainWindow) BOOL mainWindow;
@property (nonatomic, readonly, getter=isVisible) BOOL visible;
@property (nonatomic, readonly) NSInteger windowNumber;
@property (nonatomic, retain) NSAppearance *appearance;

- (instancetype)initWithContentRect:(NSRect)contentRect
                          styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backingStoreType
                              defer:(BOOL)flag;
- (NSRect)contentRectForFrameRect:(NSRect)frameRect;
- (NSRect)frameRectForContentRect:(NSRect)contentRect;
- (void)setFrame:(NSRect)frameRect display:(BOOL)flag;
- (void)setContentSize:(NSSize)size;
- (void)center;
- (void)makeKeyAndOrderFront:(id)sender;
- (void)orderFront:(id)sender;
- (void)orderOut:(id)sender;
- (void)close;
- (BOOL)makeFirstResponder:(NSResponder *)responder;
- (void)sendEvent:(NSEvent *)event;
- (void)display;
- (void)displayIfNeeded;
- (void)update;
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

+ (NSApplication *)sharedApplication;
- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)activationPolicy;
- (NSApplicationActivationPolicy)activationPolicy;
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

#ifdef __cplusplus
}
#endif
