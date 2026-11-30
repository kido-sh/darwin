/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoAppKitInternal.h"

#include <math.h>
#include <objc/message.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* --- Global Constants (Matching Apple AppKit String Values) --- */

NSAttributedStringKey const NSFontAttributeName = @"NSFont";
NSAttributedStringKey const NSForegroundColorAttributeName = @"NSColor";
NSAttributedStringKey const NSBackgroundColorAttributeName = @"NSBackgroundColor";
NSString *const NSPasteboardTypeString = @"public.utf8-plain-text";
NSString *const NSAppearanceNameAqua = @"NSAppearanceNameAqua";
NSString *const NSAppearanceNameDarkAqua = @"NSAppearanceNameDarkAqua";
NSString *const NSApplicationWillFinishLaunchingNotification = @"NSApplicationWillFinishLaunchingNotification";
NSString *const NSApplicationDidFinishLaunchingNotification = @"NSApplicationDidFinishLaunchingNotification";
NSString *const NSApplicationDidBecomeActiveNotification = @"NSApplicationDidBecomeActiveNotification";
NSString *const NSApplicationDidResignActiveNotification = @"NSApplicationDidResignActiveNotification";
NSString *const NSApplicationWillTerminateNotification = @"NSApplicationWillTerminateNotification";
NSString *const NSWindowWillCloseNotification = @"NSWindowWillCloseNotification";
NSString *const NSWindowDidBecomeKeyNotification = @"NSWindowDidBecomeKeyNotification";
NSString *const NSWindowDidResizeNotification = @"NSWindowDidResizeNotification";
NSString *const NSWindowDidMoveNotification = @"NSWindowDidMoveNotification";
NSString *const NSControlTextDidChangeNotification = @"NSControlTextDidChangeNotification";
NSString *const NSTableViewSelectionDidChangeNotification = @"NSTableViewSelectionDidChangeNotification";

NSAccessibilityRole const NSAccessibilityPopUpButtonRole = @"AXPopUpButton";

NSFontDescriptorSystemDesign const NSFontDescriptorSystemDesignDefault    = @"NSCTFontUIFontDesignDefault";
NSFontDescriptorSystemDesign const NSFontDescriptorSystemDesignRounded    = @"NSCTFontUIFontDesignRounded";
NSFontDescriptorSystemDesign const NSFontDescriptorSystemDesignSerif      = @"NSCTFontUIFontDesignSerif";
NSFontDescriptorSystemDesign const NSFontDescriptorSystemDesignMonospaced = @"NSCTFontUIFontDesignMonospaced";

const NSFontWeight NSFontWeightUltraLight = -0.80;
const NSFontWeight NSFontWeightThin       = -0.60;
const NSFontWeight NSFontWeightLight      = -0.40;
const NSFontWeight NSFontWeightRegular    =  0.00;
const NSFontWeight NSFontWeightMedium     =  0.23;
const NSFontWeight NSFontWeightSemibold   =  0.30;
const NSFontWeight NSFontWeightBold       =  0.40;
const NSFontWeight NSFontWeightHeavy      =  0.56;
const NSFontWeight NSFontWeightBlack      =  0.62;

/* --- NSResponder --- */

@implementation NSResponder

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super init];
    if (self && coder) {
        id nr = [coder decodeObjectForKey:@"NSNextResponder"];
        if ([nr isKindOfClass:[NSResponder class]])
            _nextResponder = (NSResponder *)nr;
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder { (void)coder; }

- (BOOL)acceptsFirstResponder { return NO; }
- (BOOL)becomeFirstResponder { return YES; }
- (BOOL)resignFirstResponder { return YES; }

- (void)mouseDown:(NSEvent *)event { if (_nextResponder) [_nextResponder mouseDown:event]; }
- (void)mouseDragged:(NSEvent *)event { if (_nextResponder) [_nextResponder mouseDragged:event]; }
- (void)mouseUp:(NSEvent *)event { if (_nextResponder) [_nextResponder mouseUp:event]; }
- (void)rightMouseDown:(NSEvent *)event { if (_nextResponder) [_nextResponder rightMouseDown:event]; }
- (void)rightMouseUp:(NSEvent *)event { if (_nextResponder) [_nextResponder rightMouseUp:event]; }
- (void)mouseMoved:(NSEvent *)event { if (_nextResponder) [_nextResponder mouseMoved:event]; }
- (void)mouseEntered:(NSEvent *)event { if (_nextResponder) [_nextResponder mouseEntered:event]; }
- (void)mouseExited:(NSEvent *)event { if (_nextResponder) [_nextResponder mouseExited:event]; }
- (void)scrollWheel:(NSEvent *)event { if (_nextResponder) [_nextResponder scrollWheel:event]; }
- (void)keyDown:(NSEvent *)event { if (_nextResponder) [_nextResponder keyDown:event]; }
- (void)keyUp:(NSEvent *)event { if (_nextResponder) [_nextResponder keyUp:event]; }
- (void)flagsChanged:(NSEvent *)event { if (_nextResponder) [_nextResponder flagsChanged:event]; }
- (BOOL)performKeyEquivalent:(NSEvent *)event { return _nextResponder ? [_nextResponder performKeyEquivalent:event] : NO; }

@end

/* --- NSEvent --- */

static NSString *kak_ascii_for_keycode(uint16_t code, BOOL shift)
{
    /* Standard macOS virtual keycodes (Carbon HIToolbox / Apple ADB layout). */
    switch (code) {
    case 0x00: return shift ? @"A" : @"a";
    case 0x0B: return shift ? @"B" : @"b";
    case 0x08: return shift ? @"C" : @"c";
    case 0x02: return shift ? @"D" : @"d";
    case 0x0E: return shift ? @"E" : @"e";
    case 0x03: return shift ? @"F" : @"f";
    case 0x05: return shift ? @"G" : @"g";
    case 0x04: return shift ? @"H" : @"h";
    case 0x22: return shift ? @"I" : @"i";
    case 0x26: return shift ? @"J" : @"j";
    case 0x28: return shift ? @"K" : @"k";
    case 0x25: return shift ? @"L" : @"l";
    case 0x2E: return shift ? @"M" : @"m";
    case 0x2D: return shift ? @"N" : @"n";
    case 0x1F: return shift ? @"O" : @"o";
    case 0x23: return shift ? @"P" : @"p";
    case 0x0C: return shift ? @"Q" : @"q";
    case 0x0F: return shift ? @"R" : @"r";
    case 0x01: return shift ? @"S" : @"s";
    case 0x11: return shift ? @"T" : @"t";
    case 0x20: return shift ? @"U" : @"u";
    case 0x09: return shift ? @"V" : @"v";
    case 0x0D: return shift ? @"W" : @"w";
    case 0x07: return shift ? @"X" : @"x";
    case 0x10: return shift ? @"Y" : @"y";
    case 0x06: return shift ? @"Z" : @"z";
    case 0x1D: return shift ? @")" : @"0";
    case 0x12: return shift ? @"!" : @"1";
    case 0x13: return shift ? @"@" : @"2";
    case 0x14: return shift ? @"#" : @"3";
    case 0x15: return shift ? @"$" : @"4";
    case 0x17: return shift ? @"%" : @"5";
    case 0x16: return shift ? @"^" : @"6";
    case 0x1A: return shift ? @"&" : @"7";
    case 0x1C: return shift ? @"*" : @"8";
    case 0x19: return shift ? @"(" : @"9";
    case 0x31: return @" ";
    case 0x24: return @"\r";
    case 0x30: return @"\t";
    case 0x33: return @"\x7F";
    case 0x35: return @"\x1B";
    case 0x1B: return shift ? @"_" : @"-";
    case 0x18: return shift ? @"+" : @"=";
    case 0x2B: return shift ? @"<" : @",";
    case 0x2F: return shift ? @">" : @".";
    case 0x2C: return shift ? @"?" : @"/";
    case 0x29: return shift ? @":" : @";";
    default:   return @"";
    }
}

@interface NSEvent () {
@public
    NSEventType _type;
    NSEventModifierFlags _modifierFlags;
    NSTimeInterval _timestamp;
    __unsafe_unretained NSWindow *_window;
    NSInteger _windowNumber;
    NSPoint _locationInWindow;
    CGFloat _deltaX;
    CGFloat _deltaY;
    CGFloat _scrollingDeltaX;
    CGFloat _scrollingDeltaY;
    NSString *_characters;
    NSString *_charactersIgnoringModifiers;
    unsigned short _keyCode;
    NSInteger _clickCount;
    NSInteger _buttonNumber;
}
@end

@implementation NSEvent

@synthesize type = _type;
@synthesize modifierFlags = _modifierFlags;
@synthesize timestamp = _timestamp;
@synthesize window = _window;
@synthesize windowNumber = _windowNumber;
@synthesize locationInWindow = _locationInWindow;
@synthesize deltaX = _deltaX;
@synthesize deltaY = _deltaY;
@synthesize scrollingDeltaX = _scrollingDeltaX;
@synthesize scrollingDeltaY = _scrollingDeltaY;
@synthesize characters = _characters;
@synthesize charactersIgnoringModifiers = _charactersIgnoringModifiers;
@synthesize keyCode = _keyCode;
@synthesize clickCount = _clickCount;
@synthesize buttonNumber = _buttonNumber;

- (void)dealloc
{
    KAK_RELEASE(_characters);
    KAK_RELEASE(_charactersIgnoringModifiers);
    KAK_SUPER_DEALLOC();
}

+ (NSEvent *)mouseEventWithType:(NSEventType)type
                       location:(NSPoint)location
                  modifierFlags:(NSEventModifierFlags)flags
                      timestamp:(NSTimeInterval)time
                   windowNumber:(NSInteger)wNum
                        context:(NSGraphicsContext *)unusedContext
                    eventNumber:(NSInteger)eNum
                     clickCount:(NSInteger)cNum
                       pressure:(float)pressure
{
    (void)unusedContext; (void)eNum; (void)pressure;
    NSEvent *e = [[NSEvent alloc] init];
    e->_type = type;
    e->_locationInWindow = location;
    e->_modifierFlags = flags;
    e->_timestamp = time;
    e->_windowNumber = wNum;
    e->_clickCount = cNum;
    e->_buttonNumber = (type == NSEventTypeRightMouseDown || type == NSEventTypeRightMouseUp) ? 1 : 0;
    return KAK_AUTORELEASE(e);
}

+ (NSEvent *)keyEventWithType:(NSEventType)type
                     location:(NSPoint)location
                modifierFlags:(NSEventModifierFlags)flags
                    timestamp:(NSTimeInterval)time
                 windowNumber:(NSInteger)wNum
                      context:(NSGraphicsContext *)unusedContext
                   characters:(NSString *)keys
  charactersIgnoringModifiers:(NSString *)ukeys
                    isARepeat:(BOOL)flag
                      keyCode:(unsigned short)code
{
    (void)unusedContext; (void)flag;
    NSEvent *e = [[NSEvent alloc] init];
    e->_type = type;
    e->_locationInWindow = location;
    e->_modifierFlags = flags;
    e->_timestamp = time;
    e->_windowNumber = wNum;
    e->_characters = [keys copy];
    e->_charactersIgnoringModifiers = [ukeys copy];
    e->_keyCode = code;
    return KAK_AUTORELEASE(e);
}

+ (id)addGlobalMonitorForEventsMatchingMask:(NSEventMask)mask handler:(void (^)(NSEvent *event))block
{
    (void)mask; (void)block;
    return KAK_AUTORELEASE([[NSObject alloc] init]);
}

+ (id)addLocalMonitorForEventsMatchingMask:(NSEventMask)mask handler:(NSEvent *(^)(NSEvent *event))block
{
    (void)mask; (void)block;
    return KAK_AUTORELEASE([[NSObject alloc] init]);
}

+ (void)removeMonitor:(id)eventMonitor
{
    (void)eventMonitor;
}

+ (NSEvent *)kidoEventFromYozora:(yz_input_ev_t)ev window:(NSWindow *)win
{
    static BOOL sLeftDown = NO;
    NSEvent *e = [[NSEvent alloc] init];
    e->_window = win;
    e->_windowNumber = win ? win.windowNumber : 0;
    e->_timestamp = (double)ev.timestamp_ns * 1e-9;

    /* Convert Yozora top-left window-local Q16 coords -> AppKit bottom-left window coords! */
    CGFloat lx = (CGFloat)ev.x_q16 / 65536.0;
    CGFloat lyTop = (CGFloat)ev.y_q16 / 65536.0;
    CGFloat contentH = win && win.contentView ? win.contentView.bounds.size.height : 0.0;
    e->_locationInWindow = NSMakePoint(lx, contentH - lyTop);
    e->_deltaX = (CGFloat)ev.dx_q16 / 65536.0;
    e->_deltaY = (CGFloat)ev.dy_q16 / 65536.0;
    e->_modifierFlags = (NSEventModifierFlags)(ev.flags & 0xFFFF0000u);

    switch ((enum kmtl_input_ev_type)ev.type) {
    case KMTL_IN_EV_BTN_DOWN:
        if (ev.code == 1u) {
            e->_type = NSEventTypeRightMouseDown;
            e->_buttonNumber = 1;
        } else {
            e->_type = NSEventTypeLeftMouseDown;
            e->_buttonNumber = 0;
            sLeftDown = YES;
        }
        e->_clickCount = 1;
        break;
    case KMTL_IN_EV_BTN_UP:
        if (ev.code == 1u) {
            e->_type = NSEventTypeRightMouseUp;
            e->_buttonNumber = 1;
        } else {
            e->_type = NSEventTypeLeftMouseUp;
            e->_buttonNumber = 0;
            sLeftDown = NO;
        }
        e->_clickCount = 1;
        break;
    case KMTL_IN_EV_PTR_MOVE:
        e->_type = sLeftDown ? NSEventTypeLeftMouseDragged : NSEventTypeMouseMoved;
        break;
    case KMTL_IN_EV_SCROLL:
        e->_type = NSEventTypeScrollWheel;
        e->_scrollingDeltaX = e->_deltaX;
        e->_scrollingDeltaY = e->_deltaY;
        break;
    case KMTL_IN_EV_KEY_DOWN: {
        e->_type = NSEventTypeKeyDown;
        e->_keyCode = ev.code;
        BOOL sh = (e->_modifierFlags & NSEventModifierFlagShift) != 0;
        e->_characters = [kak_ascii_for_keycode(ev.code, sh) copy];
        e->_charactersIgnoringModifiers = [kak_ascii_for_keycode(ev.code, NO) copy];
        break;
    }
    case KMTL_IN_EV_KEY_UP: {
        e->_type = NSEventTypeKeyUp;
        e->_keyCode = ev.code;
        BOOL sh = (e->_modifierFlags & NSEventModifierFlagShift) != 0;
        e->_characters = [kak_ascii_for_keycode(ev.code, sh) copy];
        e->_charactersIgnoringModifiers = [kak_ascii_for_keycode(ev.code, NO) copy];
        break;
    }
    case KMTL_IN_EV_MODIFIERS:
        e->_type = NSEventTypeFlagsChanged;
        e->_keyCode = ev.code;
        break;
    default:
        KAK_RELEASE(e);
        return nil;
    }
    return KAK_AUTORELEASE(e);
}

@end

/* --- NSColor --- */

static BOOL kak_parse_color_bytes(const uint8_t *bytes, NSUInteger len, double outC[4], int *outCount)
{
    if (!bytes || len == 0u || len > 256u)
        return NO;
    char buf[257];
    memcpy(buf, bytes, len);
    buf[len] = '\0';
    int n = sscanf(buf, " %lf %lf %lf %lf", &outC[0], &outC[1], &outC[2], &outC[3]);
    if (n <= 0)
        return NO;
    for (int i = 0; i < n; i++) {
        if (!isfinite(outC[i]))
            return NO;
    }
    if (outCount) *outCount = n;
    return YES;
}

@implementation NSColor {
    CGFloat _r, _g, _b, _a;
    CGColorRef _cgColor;
}

+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithR:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a
{
    self = [super init];
    if (self) {
        _r = r; _g = g; _b = b; _a = a;
        _cgColor = CGColorCreateGenericRGB(r, g, b, a);
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    CGFloat r = 0.0, g = 0.0, b = 0.0, a = 1.0;
    if (coder) {
        if ([coder containsValueForKey:@"kidoColorR"]) {
            r = (CGFloat)[coder decodeDoubleForKey:@"kidoColorR"];
            g = (CGFloat)[coder decodeDoubleForKey:@"kidoColorG"];
            b = (CGFloat)[coder decodeDoubleForKey:@"kidoColorB"];
            a = [coder containsValueForKey:@"kidoColorA"] ? (CGFloat)[coder decodeDoubleForKey:@"kidoColorA"] : 1.0;
        } else {
            NSInteger cs = [coder decodeIntegerForKey:@"NSColorSpace"];
            if (cs == 6) {
                /* Catalog / system semantic color (fallback to embedded NSColor or named color). */
                NSString *cname = [coder decodeObjectForKey:@"NSColorName"];
                NSColor *named = nil;
                if ([cname isKindOfClass:[NSString class]]) {
                    if ([cname isEqualToString:@"labelColor"] || [cname isEqualToString:@"textColor"] ||
                        [cname isEqualToString:@"controlTextColor"])
                        named = [NSColor labelColor];
                    else if ([cname isEqualToString:@"secondaryLabelColor"])
                        named = [NSColor secondaryLabelColor];
                    else if ([cname isEqualToString:@"controlBackgroundColor"] ||
                             [cname isEqualToString:@"textBackgroundColor"])
                        named = [NSColor controlBackgroundColor];
                    else if ([cname isEqualToString:@"windowBackgroundColor"])
                        named = [NSColor windowBackgroundColor];
                    else if ([cname isEqualToString:@"gridColor"] || [cname isEqualToString:@"separatorColor"])
                        named = [NSColor separatorColor];
                }
                if (!named) {
                    id inner = [coder decodeObjectForKey:@"NSColor"];
                    if ([inner isKindOfClass:[NSColor class]])
                        named = (NSColor *)inner;
                }
                if (named) {
                    r = named.redComponent;
                    g = named.greenComponent;
                    b = named.blueComponent;
                    a = named.alphaComponent;
                }
            } else {
                NSUInteger blen = 0u;
                double c[4] = { 0.0, 0.0, 0.0, 1.0 };
                int cnt = 0;
                const uint8_t *rgb = [coder decodeBytesForKey:@"NSRGB" returnedLength:&blen];
                if (rgb && kak_parse_color_bytes(rgb, blen, c, &cnt) && cnt >= 3) {
                    r = (CGFloat)c[0];
                    g = (CGFloat)c[1];
                    b = (CGFloat)c[2];
                    a = (cnt >= 4) ? (CGFloat)c[3] : 1.0;
                } else {
                    const uint8_t *w = [coder decodeBytesForKey:@"NSWhite" returnedLength:&blen];
                    if (w && kak_parse_color_bytes(w, blen, c, &cnt) && cnt >= 1) {
                        r = g = b = (CGFloat)c[0];
                        a = (cnt >= 2) ? (CGFloat)c[1] : 1.0;
                    } else {
                        const uint8_t *comps = [coder decodeBytesForKey:@"NSComponents" returnedLength:&blen];
                        if (comps && kak_parse_color_bytes(comps, blen, c, &cnt)) {
                            if (cnt == 1 || cnt == 2) {
                                r = g = b = (CGFloat)c[0];
                                a = (cnt == 2) ? (CGFloat)c[1] : 1.0;
                            } else if (cnt >= 3) {
                                r = (CGFloat)c[0];
                                g = (CGFloat)c[1];
                                b = (CGFloat)c[2];
                                a = (cnt >= 4) ? (CGFloat)c[3] : 1.0;
                            }
                        }
                    }
                }
            }
        }
    }
    if (!isfinite((double)r)) r = 0.0;
    if (!isfinite((double)g)) g = 0.0;
    if (!isfinite((double)b)) b = 0.0;
    if (!isfinite((double)a)) a = 1.0;
    return [self initWithR:r g:g b:b a:a];
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    if (!coder) return;
    [coder encodeInteger:1 forKey:@"NSColorSpace"];
    char buf[128];
    int n = snprintf(buf, sizeof(buf), "%.9g %.9g %.9g %.9g",
                     (double)_r, (double)_g, (double)_b, (double)_a);
    if (n > 0) {
        size_t len = (size_t)n < sizeof(buf) ? (size_t)n + 1u : sizeof(buf);
        [coder encodeBytes:(const uint8_t *)buf length:len forKey:@"NSRGB"];
    }
    [coder encodeDouble:(double)_r forKey:@"kidoColorR"];
    [coder encodeDouble:(double)_g forKey:@"kidoColorG"];
    [coder encodeDouble:(double)_b forKey:@"kidoColorB"];
    [coder encodeDouble:(double)_a forKey:@"kidoColorA"];
}

- (BOOL)isEqual:(id)other
{
    if (self == other) return YES;
    if (![other isKindOfClass:[NSColor class]]) return NO;
    NSColor *o = (NSColor *)other;
    return fabs(_r - o->_r) < 1e-5 && fabs(_g - o->_g) < 1e-5 &&
           fabs(_b - o->_b) < 1e-5 && fabs(_a - o->_a) < 1e-5;
}

- (NSUInteger)hash
{
    uint32_t ir = (uint32_t)llround(_r * 255.0);
    uint32_t ig = (uint32_t)llround(_g * 255.0);
    uint32_t ib = (uint32_t)llround(_b * 255.0);
    uint32_t ia = (uint32_t)llround(_a * 255.0);
    return (NSUInteger)((ir << 24) | (ig << 16) | (ib << 8) | ia);
}

- (void)dealloc
{
    if (_cgColor) CGColorRelease(_cgColor);
    KAK_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    return [[NSColor allocWithZone:zone] initWithR:_r g:_g b:_b a:_a];
}

- (CGFloat)redComponent { return _r; }
- (CGFloat)greenComponent { return _g; }
- (CGFloat)blueComponent { return _b; }
- (CGFloat)alphaComponent { return _a; }
- (CGColorRef)CGColor { return _cgColor; }

+ (NSColor *)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a
{
    return KAK_AUTORELEASE([[NSColor alloc] initWithR:r g:g b:b a:a]);
}
+ (NSColor *)colorWithSRGBRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a
{
    return [self colorWithRed:r green:g blue:b alpha:a];
}
+ (NSColor *)colorWithCalibratedRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a
{
    return [self colorWithRed:r green:g blue:b alpha:a];
}
+ (NSColor *)colorWithDeviceRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a
{
    return [self colorWithRed:r green:g blue:b alpha:a];
}
+ (NSColor *)colorWithWhite:(CGFloat)w alpha:(CGFloat)a
{
    return [self colorWithRed:w green:w blue:w alpha:a];
}
+ (NSColor *)colorWithCalibratedWhite:(CGFloat)w alpha:(CGFloat)a
{
    return [self colorWithRed:w green:w blue:w alpha:a];
}
+ (NSColor *)colorWithCGColor:(CGColorRef)cgColor
{
    if (!cgColor) return [self blackColor];
    size_t n = CGColorGetNumberOfComponents(cgColor);
    const CGFloat *c = CGColorGetComponents(cgColor);
    if (!c || n == 0u) return [self blackColor];
    if (n == 2u) return [self colorWithWhite:c[0] alpha:c[1]];
    return [self colorWithRed:c[0] green:(n > 1 ? c[1] : 0) blue:(n > 2 ? c[2] : 0) alpha:(n > 3 ? c[3] : 1)];
}

+ (NSColor *)colorWithName:(NSString *)colorName dynamicProvider:(NSColor *(^)(NSAppearance *appearance))dynamicProvider
{
    (void)colorName;
    if (dynamicProvider) {
        NSColor *c = dynamicProvider([NSAppearance currentAppearance]);
        if ([c isKindOfClass:[NSColor class]])
            return c;
    }
    return [self labelColor];
}

+ (NSColor *)whiteColor { return [self colorWithRed:1.0 green:1.0 blue:1.0 alpha:1.0]; }
+ (NSColor *)blackColor { return [self colorWithRed:0.0 green:0.0 blue:0.0 alpha:1.0]; }
+ (NSColor *)clearColor { return [self colorWithRed:0.0 green:0.0 blue:0.0 alpha:0.0]; }
+ (NSColor *)redColor { return [self colorWithRed:0.95 green:0.26 blue:0.24 alpha:1.0]; }
+ (NSColor *)greenColor { return [self colorWithRed:0.18 green:0.80 blue:0.44 alpha:1.0]; }
+ (NSColor *)blueColor { return [self colorWithRed:0.16 green:0.52 blue:0.98 alpha:1.0]; }
+ (NSColor *)yellowColor { return [self colorWithRed:0.98 green:0.84 blue:0.18 alpha:1.0]; }
+ (NSColor *)cyanColor { return [self colorWithRed:0.18 green:0.82 blue:0.94 alpha:1.0]; }
+ (NSColor *)magentaColor { return [self colorWithRed:0.88 green:0.26 blue:0.78 alpha:1.0]; }
+ (NSColor *)orangeColor { return [self colorWithRed:0.98 green:0.56 blue:0.18 alpha:1.0]; }
+ (NSColor *)purpleColor { return [self colorWithRed:0.64 green:0.34 blue:0.92 alpha:1.0]; }
+ (NSColor *)brownColor { return [self colorWithRed:0.60 green:0.42 blue:0.28 alpha:1.0]; }
+ (NSColor *)grayColor { return [self colorWithWhite:0.50 alpha:1.0]; }
+ (NSColor *)darkGrayColor { return [self colorWithWhite:0.28 alpha:1.0]; }
+ (NSColor *)lightGrayColor { return [self colorWithWhite:0.75 alpha:1.0]; }
+ (NSColor *)labelColor { return [self colorWithRed:0.93 green:0.95 blue:0.98 alpha:1.0]; }
+ (NSColor *)secondaryLabelColor { return [self colorWithRed:0.62 green:0.68 blue:0.78 alpha:1.0]; }
+ (NSColor *)windowBackgroundColor { return [self colorWithRed:0.095 green:0.112 blue:0.148 alpha:1.0]; }
+ (NSColor *)controlBackgroundColor { return [self colorWithRed:0.145 green:0.172 blue:0.228 alpha:1.0]; }
+ (NSColor *)controlAccentColor { return [self colorWithRed:0.22 green:0.58 blue:0.98 alpha:1.0]; }
+ (NSColor *)textColor { return [self labelColor]; }
+ (NSColor *)textBackgroundColor { return [self colorWithRed:0.070 green:0.086 blue:0.118 alpha:1.0]; }
+ (NSColor *)separatorColor { return [self colorWithRed:0.24 green:0.29 blue:0.38 alpha:0.85]; }
+ (NSColor *)selectedContentBackgroundColor { return [self colorWithRed:0.18 green:0.44 blue:0.82 alpha:1.0]; }

- (NSColor *)colorWithAlphaComponent:(CGFloat)alpha
{
    return [NSColor colorWithRed:_r green:_g blue:_b alpha:alpha];
}

- (NSColor *)colorUsingColorSpaceName:(NSString *)name
{
    (void)name;
    return self;
}

- (void)set { [self setFill]; [self setStroke]; }
- (void)setFill
{
    NSGraphicsContext *gc = [NSGraphicsContext currentContext];
    if (gc && gc.CGContext) CGContextSetRGBFillColor(gc.CGContext, _r, _g, _b, _a);
}
- (void)setStroke
{
    NSGraphicsContext *gc = [NSGraphicsContext currentContext];
    if (gc && gc.CGContext) CGContextSetRGBStrokeColor(gc.CGContext, _r, _g, _b, _a);
}

@end

/* --- NSFont (Backed Directly by CoreText / HarfBuzz 15+) --- */

@implementation NSFont {
    CTFontRef _ctFont;
    NSString *_fontName;
    NSString *_familyName;
}

- (instancetype)initWithCTFont:(CTFontRef)ctFont
{
    self = [super init];
    if (self) {
        _ctFont = ctFont ? (CTFontRef)CFRetain(ctFont) : CTFontCreateWithName(CFSTR("Inter"), 13.0, NULL);
        CFStringRef ps = CTFontCopyPostScriptName(_ctFont);
        CFStringRef fam = CTFontCopyFamilyName(_ctFont);
        _fontName = ps ? [(__bridge NSString *)ps copy] : @"Inter";
        _familyName = fam ? [(__bridge NSString *)fam copy] : @"Inter";
        if (ps) CFRelease(ps);
        if (fam) CFRelease(fam);
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    NSString *nm = [coder decodeObjectForKey:@"NSName"];
    CGFloat sz = [coder containsValueForKey:@"NSSize"] ? (CGFloat)[coder decodeDoubleForKey:@"NSSize"] : 13.0;
    if (!isfinite((double)sz) || sz <= 0.0 || sz > 4096.0) sz = 13.0;
    CFStringRef cfName = ([nm isKindOfClass:[NSString class]] && nm.length > 0u)
                             ? (__bridge CFStringRef)nm
                             : CFSTR("Inter");
    CTFontRef ct = CTFontCreateWithName(cfName, sz, NULL);
    self = [self initWithCTFont:ct];
    if (ct) CFRelease(ct);
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    if (_fontName) [coder encodeObject:_fontName forKey:@"NSName"];
    [coder encodeDouble:(double)[self pointSize] forKey:@"NSSize"];
}

- (void)dealloc
{
    if (_ctFont) CFRelease(_ctFont);
    KAK_RELEASE(_fontName);
    KAK_RELEASE(_familyName);
    KAK_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    return [[NSFont allocWithZone:zone] initWithCTFont:_ctFont];
}

- (CFTypeID)_cfTypeID { return CTFontGetTypeID(); }
- (CTFontRef)kidoCTFontRef { return _ctFont; }
- (NSString *)fontName { return _fontName; }
- (NSString *)familyName { return _familyName; }
- (CGFloat)pointSize { return CTFontGetSize(_ctFont); }
- (CGFloat)ascender { return CTFontGetAscent(_ctFont); }
- (CGFloat)descender { return -CTFontGetDescent(_ctFont); }
- (CGFloat)leading { return CTFontGetLeading(_ctFont); }
- (CGFloat)capHeight { return CTFontGetCapHeight(_ctFont); }
- (CGFloat)xHeight { return CTFontGetXHeight(_ctFont); }

+ (NSFont *)systemFontOfSize:(CGFloat)fontSize
{
    return [self systemFontOfSize:fontSize weight:NSFontWeightRegular];
}

+ (NSFont *)systemFontOfSize:(CGFloat)fontSize weight:(NSFontWeight)weight
{
    CGFloat sz = fontSize > 0.0 ? fontSize : 13.0;
    CFStringRef name = CFSTR("Inter");
    if (weight >= NSFontWeightBold) name = CFSTR("Inter-Bold");
    else if (weight >= NSFontWeightSemibold) name = CFSTR("Inter-Semibold");
    else if (weight >= NSFontWeightMedium) name = CFSTR("Inter-Medium");
    else if (weight <= NSFontWeightLight) name = CFSTR("Inter-Light");
    CTFontRef ct = CTFontCreateWithName(name, sz, NULL);
    NSFont *f = [[NSFont alloc] initWithCTFont:ct];
    if (ct) CFRelease(ct);
    return KAK_AUTORELEASE(f);
}

+ (NSFont *)boldSystemFontOfSize:(CGFloat)fontSize
{
    return [self systemFontOfSize:fontSize weight:NSFontWeightBold];
}

+ (NSFont *)monospacedSystemFontOfSize:(CGFloat)fontSize weight:(NSFontWeight)weight
{
    CGFloat sz = fontSize > 0.0 ? fontSize : 13.0;
    CFStringRef name = (weight >= NSFontWeightBold) ? CFSTR("JetBrainsMono-Bold") : CFSTR("JetBrainsMono");
    CTFontRef ct = CTFontCreateWithName(name, sz, NULL);
    NSFont *f = [[NSFont alloc] initWithCTFont:ct];
    if (ct) CFRelease(ct);
    return KAK_AUTORELEASE(f);
}

+ (NSFont *)monospacedDigitSystemFontOfSize:(CGFloat)fontSize weight:(NSFontWeight)weight
{
    return [self systemFontOfSize:fontSize weight:weight];
}

+ (NSFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize
{
    CGFloat sz = fontSize > 0.0 ? fontSize : 13.0;
    CTFontRef ct = CTFontCreateWithName(fontName ? (__bridge CFStringRef)fontName : CFSTR("Inter"), sz, NULL);
    NSFont *f = [[NSFont alloc] initWithCTFont:ct];
    if (ct) CFRelease(ct);
    return KAK_AUTORELEASE(f);
}

+ (NSFont *)fontWithDescriptor:(UIFontDescriptor *)descriptor size:(CGFloat)fontSize
{
    CTFontDescriptorRef ctDesc = descriptor ? [descriptor kidoCTFontDescriptorRef] : NULL;
    CGAffineTransform m = (descriptor && [descriptor respondsToSelector:@selector(matrix)])
        ? [descriptor matrix] : CGAffineTransformIdentity;
    const CGAffineTransform *mp = CGAffineTransformIsIdentity(m) ? NULL : &m;
    CGFloat sz = (isfinite((double)fontSize) && fontSize > 0.0) ? fontSize : 0.0;
    CTFontRef ct = CTFontCreateWithFontDescriptor(ctDesc, sz, mp);
    NSFont *f = [[NSFont alloc] initWithCTFont:ct];
    if (ct) CFRelease(ct);
    return KAK_AUTORELEASE(f);
}

- (UIFontDescriptor *)fontDescriptor
{
    CTFontDescriptorRef ctDesc = _ctFont ? CTFontCopyFontDescriptor(_ctFont) : NULL;
    if (!ctDesc)
        return [UIFontDescriptor fontDescriptorWithName:(_fontName ?: @"Inter") size:[self pointSize]];
    UIFontDescriptor *desc = [[UIFontDescriptor alloc] initWithCTFontDescriptor:ctDesc];
    CFRelease(ctDesc);
    return KAK_AUTORELEASE(desc);
}

@end

/* --- NSAppearance --- */

static NSAppearance *gCurrentAppearance = nil;

@implementation NSAppearance

- (instancetype)initWithName:(NSString *)name
{
    self = [super init];
    if (self)
        _name = [name copy];
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_name);
    KAK_SUPER_DEALLOC();
}

+ (NSAppearance *)appearanceNamed:(NSString *)name
{
    return KAK_AUTORELEASE([[NSAppearance alloc] initWithName:(name ?: NSAppearanceNameDarkAqua)]);
}

+ (NSAppearance *)currentAppearance
{
    if (!gCurrentAppearance)
        gCurrentAppearance = [[NSAppearance alloc] initWithName:NSAppearanceNameDarkAqua];
    return gCurrentAppearance;
}

+ (void)setCurrentAppearance:(NSAppearance *)appearance
{
    if (gCurrentAppearance != appearance) {
        KAK_RELEASE(gCurrentAppearance);
        gCurrentAppearance = KAK_RETAIN(appearance);
    }
}

- (NSString *)bestMatchFromAppearancesWithNames:(NSArray *)appearances
{
    if ([appearances containsObject:_name]) return _name;
    return appearances.count > 0u ? appearances[0] : _name;
}

@end

/* --- NSScreen (Backed by SkyLight -> Yozora Output Geometry) --- */

@implementation NSScreen

+ (NSScreen *)mainScreen
{
    static NSScreen *sMain = nil;
    if (!sMain) sMain = [[NSScreen alloc] init];
    return sMain;
}

+ (NSArray *)screens
{
    NSScreen *m = [self mainScreen];
    return m ? [NSArray arrayWithObject:m] : [NSArray array];
}

- (NSRect)frame
{
    CGRect b = CGDisplayBounds(CGMainDisplayID());
    return NSMakeRect(b.origin.x, b.origin.y, b.size.width, b.size.height);
}

- (NSRect)visibleFrame
{
    NSRect f = [self frame];
    CGFloat menuH = 26.0;
    if (f.size.height > menuH)
        f.size.height -= menuH;
    return f;
}

- (CGFloat)backingScaleFactor
{
    double s = CGDisplayBackingScaleFactor(CGMainDisplayID());
    return s > 0.0 ? (CGFloat)s : 1.0;
}

@end

/* --- NSPasteboard (Synced with Yozora DATA Domain) --- */

@implementation NSPasteboard {
    NSMutableDictionary *_store;
    NSInteger _changeCount;
}

+ (NSPasteboard *)generalPasteboard
{
    static NSPasteboard *sPB = nil;
    if (!sPB) sPB = [[NSPasteboard alloc] init];
    return sPB;
}

- (instancetype)init
{
    self = [super init];
    if (self) _store = [[NSMutableDictionary alloc] init];
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_store);
    KAK_SUPER_DEALLOC();
}

- (NSInteger)clearContents
{
    [_store removeAllObjects];
    return ++_changeCount;
}

- (BOOL)setString:(NSString *)string forType:(NSString *)dataType
{
    if (!string || !dataType) return NO;
    NSString *cp = [string copy];
    _store[dataType] = cp;
    KAK_RELEASE(cp);
    _changeCount++;
    YozoraClient *cli = KidoSkyLightGetYozoraClient(CGSMainConnectionID());
    if (cli && cli.connected) {
        NSData *utf8 = [string dataUsingEncoding:NSUTF8StringEncoding];
        if (utf8) [cli offerClipboardUTI:dataType data:utf8];
    }
    return YES;
}

- (NSString *)stringForType:(NSString *)dataType
{
    return dataType ? _store[dataType] : nil;
}

@end

/* --- NSGraphicsContext --- */

static pthread_key_t gGcStackKey;
static pthread_once_t gGcKeyOnce = PTHREAD_ONCE_INIT;

static void kak_gc_stack_destroy(void *ptr)
{
    if (ptr) {
#if __has_feature(objc_arc)
        CFBridgingRelease(ptr);
#else
        [(NSMutableArray *)ptr release];
#endif
    }
}

static void kak_gc_key_init(void)
{
    pthread_key_create(&gGcStackKey, kak_gc_stack_destroy);
}

static NSMutableArray *kak_gc_thread_stack(void)
{
    pthread_once(&gGcKeyOnce, kak_gc_key_init);
    void *raw = pthread_getspecific(gGcStackKey);
    if (!raw) {
        NSMutableArray *arr = [[NSMutableArray alloc] init];
#if __has_feature(objc_arc)
        raw = (void *)CFBridgingRetain(arr);
#else
        raw = (void *)arr;
#endif
        pthread_setspecific(gGcStackKey, raw);
    }
    return (__bridge NSMutableArray *)raw;
}

@implementation NSGraphicsContext {
    CGContextRef _cgContext;
    BOOL _flipped;
}

- (instancetype)initWithCGContext:(CGContextRef)ctx flipped:(BOOL)flipped
{
    self = [super init];
    if (self) {
        _cgContext = ctx ? CGContextRetain(ctx) : NULL;
        _flipped = flipped;
    }
    return self;
}

- (void)dealloc
{
    if (_cgContext) CGContextRelease(_cgContext);
    KAK_SUPER_DEALLOC();
}

- (CGContextRef)CGContext { return _cgContext; }
- (BOOL)isFlipped { return _flipped; }
- (void)flushGraphics { if (_cgContext) CGContextFlush(_cgContext); }

+ (NSGraphicsContext *)graphicsContextWithCGContext:(CGContextRef)ctx flipped:(BOOL)flipped
{
    return KAK_AUTORELEASE([[NSGraphicsContext alloc] initWithCGContext:ctx flipped:flipped]);
}

+ (NSGraphicsContext *)currentContext
{
    NSMutableArray *st = kak_gc_thread_stack();
    return st.count > 0u ? [st lastObject] : nil;
}

+ (void)setCurrentContext:(NSGraphicsContext *)context
{
    NSMutableArray *st = kak_gc_thread_stack();
    if (context) {
        if (st.count > 0u) [st removeLastObject];
        [st addObject:context];
    } else if (st.count > 0u) {
        [st removeLastObject];
    }
}

+ (void)saveGraphicsState
{
    NSMutableArray *st = kak_gc_thread_stack();
    NSGraphicsContext *cur = st.count > 0u ? [st lastObject] : nil;
    if (cur) {
        [st addObject:cur];
        if (cur.CGContext) CGContextSaveGState(cur.CGContext);
    }
}

+ (void)restoreGraphicsState
{
    NSMutableArray *st = kak_gc_thread_stack();
    if (st.count > 0u) {
        NSGraphicsContext *top = [st lastObject];
        if (top.CGContext) CGContextRestoreGState(top.CGContext);
        [st removeLastObject];
    }
}

@end

/* --- NSMenu / NSMenuItem --- */

@implementation NSMenuItem

- (instancetype)init
{
    return [self initWithTitle:@"" action:NULL keyEquivalent:@""];
}

- (instancetype)initWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode
{
    self = [super init];
    if (self) {
        _title = [string copy] ?: @"";
        _action = selector;
        _keyEquivalent = [charCode copy] ?: @"";
        _keyEquivalentModifierMask = NSEventModifierFlagCommand;
        _enabled = YES;
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    NSString *t = [coder decodeObjectForKey:@"NSTitle"];
    NSString *ke = [coder decodeObjectForKey:@"NSKeyEquiv"];
    NSString *actStr = [coder decodeObjectForKey:@"NSAction"];
    SEL act = ([actStr isKindOfClass:[NSString class]] && actStr.length > 0u)
                  ? NSSelectorFromString(actStr)
                  : NULL;
    self = [self initWithTitle:([t isKindOfClass:[NSString class]] ? t : @"")
                        action:act
                 keyEquivalent:([ke isKindOfClass:[NSString class]] ? ke : @"")];
    if (self) {
        _target = [coder decodeObjectForKey:@"NSTarget"];
        _separatorItem = [coder decodeBoolForKey:@"NSIsSeparator"];
        _enabled = ![coder decodeBoolForKey:@"NSIsDisabled"] && !_separatorItem;
        if ([coder containsValueForKey:@"NSState"])
            _state = [coder decodeIntegerForKey:@"NSState"];
        if ([coder containsValueForKey:@"NSTag"])
            _tag = [coder decodeIntegerForKey:@"NSTag"];
        id sub = [coder decodeObjectForKey:@"NSSubmenu"];
        if ([sub isKindOfClass:[NSMenu class]])
            _submenu = KAK_RETAIN((NSMenu *)sub);
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    if (_title) [coder encodeObject:_title forKey:@"NSTitle"];
    if (_keyEquivalent) [coder encodeObject:_keyEquivalent forKey:@"NSKeyEquiv"];
    [coder encodeBool:_separatorItem forKey:@"NSIsSeparator"];
    [coder encodeBool:!_enabled forKey:@"NSIsDisabled"];
    [coder encodeInteger:_state forKey:@"NSState"];
    [coder encodeInteger:_tag forKey:@"NSTag"];
    if (_submenu) [coder encodeObject:_submenu forKey:@"NSSubmenu"];
}

- (void)dealloc
{
    KAK_RELEASE(_title);
    KAK_RELEASE(_keyEquivalent);
    KAK_RELEASE(_submenu);
    KAK_RELEASE(_representedObject);
    KAK_SUPER_DEALLOC();
}

+ (NSMenuItem *)separatorItem
{
    NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];
    it->_separatorItem = YES;
    it->_enabled = NO;
    return KAK_AUTORELEASE(it);
}

@end

@implementation NSMenu {
    NSMutableArray *_items;
    NSMutableDictionary *_idToItem; /* @(uint32_t yzItemID) -> NSMenuItem */
}

- (instancetype)init { return [self initWithTitle:@""]; }

- (instancetype)initWithTitle:(NSString *)title
{
    self = [super init];
    if (self) {
        _title = [title copy] ?: @"";
        _items = [[NSMutableArray alloc] init];
        _idToItem = [[NSMutableDictionary alloc] init];
        _autoenablesItems = YES;
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    NSString *t = [coder decodeObjectForKey:@"NSTitle"];
    self = [self initWithTitle:([t isKindOfClass:[NSString class]] ? t : @"")];
    if (self) {
        NSArray *arr = [coder decodeObjectForKey:@"NSMenuItems"];
        if ([arr isKindOfClass:[NSArray class]]) {
            for (id it in arr) {
                if ([it isKindOfClass:[NSMenuItem class]])
                    [self addItem:(NSMenuItem *)it];
            }
        }
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    if (_title) [coder encodeObject:_title forKey:@"NSTitle"];
    [coder encodeObject:_items forKey:@"NSMenuItems"];
}

- (void)dealloc
{
    for (NSMenuItem *it in _items)
        it.menu = nil;
    KAK_RELEASE(_title);
    KAK_RELEASE(_items);
    KAK_RELEASE(_idToItem);
    KAK_SUPER_DEALLOC();
}

- (NSArray *)itemArray { return [NSArray arrayWithArray:_items]; }
- (NSInteger)numberOfItems { return (NSInteger)_items.count; }

- (void)addItem:(NSMenuItem *)newItem
{
    if (!newItem) return;
    newItem.menu = self;
    [_items addObject:newItem];
}

- (NSMenuItem *)addItemWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode
{
    NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:string action:selector keyEquivalent:charCode];
    [self addItem:it];
    return KAK_AUTORELEASE(it);
}

- (void)insertItem:(NSMenuItem *)newItem atIndex:(NSInteger)index
{
    if (!newItem) return;
    NSUInteger idx = (index <= 0) ? 0u : ((NSUInteger)index > _items.count ? _items.count : (NSUInteger)index);
    newItem.menu = self;
    [_items insertObject:newItem atIndex:idx];
}

- (void)removeItem:(NSMenuItem *)item
{
    if (!item) return;
    item.menu = nil;
    [_items removeObject:item];
    for (NSNumber *k in [_idToItem allKeys]) {
        if (_idToItem[k] == item)
            [_idToItem removeObjectForKey:k];
    }
}

- (void)removeItemAtIndex:(NSInteger)index
{
    if (index < 0 || (NSUInteger)index >= _items.count) return;
    NSMenuItem *it = _items[(NSUInteger)index];
    [self removeItem:it];
}

- (void)removeAllItems
{
    for (NSMenuItem *it in _items)
        it.menu = nil;
    [_items removeAllObjects];
    [_idToItem removeAllObjects];
}

- (NSMenuItem *)itemAtIndex:(NSInteger)index
{
    if (index < 0 || (NSUInteger)index >= _items.count) return nil;
    return _items[(NSUInteger)index];
}

- (NSMenuItem *)itemWithTitle:(NSString *)title
{
    if (!title) return nil;
    for (NSMenuItem *it in _items) {
        if ([it.title isEqualToString:title])
            return it;
    }
    return nil;
}

- (NSMenuItem *)itemWithTag:(NSInteger)tag
{
    for (NSMenuItem *it in _items) {
        if (it.tag == tag)
            return it;
    }
    return nil;
}

- (NSInteger)indexOfItem:(NSMenuItem *)item
{
    if (!item) return -1;
    NSUInteger idx = [_items indexOfObject:item];
    return (idx == NSNotFound) ? -1 : (NSInteger)idx;
}

- (NSInteger)indexOfItemWithTitle:(NSString *)title
{
    if (!title) return -1;
    for (NSUInteger i = 0u; i < _items.count; i++) {
        if ([((NSMenuItem *)_items[i]).title isEqualToString:title])
            return (NSInteger)i;
    }
    return -1;
}

- (BOOL)popUpMenuPositioningItem:(NSMenuItem *)item atLocation:(NSPoint)location inView:(NSView *)view
{
    (void)item; (void)location;
    if (view && view.window) {
        uint32_t yzWinID = [view.window kidoYozoraWindowID];
        if (yzWinID != 0u)
            [self kidoSyncToYozoraWindow:yzWinID];
    }
    return YES;
}

- (void)kidoSyncToYozoraWindow:(uint32_t)yzWinID
{
    if (yzWinID == 0u) return;
    YozoraClient *cli = KidoSkyLightGetYozoraClient(CGSMainConnectionID());
    if (!cli || !cli.connected) return;

    [_idToItem removeAllObjects];
    NSMutableArray *titles = [NSMutableArray array];
    NSMutableData *itemBuf = [NSMutableData data];
    uint32_t nextID = 1u;

    for (NSMenuItem *top in _items) {
        if (top.isHidden) continue;
        yz_menu_item_t rec;
        memset(&rec, 0, sizeof(rec));
        rec.item_id = nextID++;
        rec.parent_id = 0u;
        rec.flags = (top.isEnabled ? YZ_MENU_ENABLED : 0u) |
                    (top.state == NSControlStateValueOn ? YZ_MENU_CHECKED : 0u) |
                    (top.isSeparatorItem ? YZ_MENU_SEPARATOR : 0u) |
                    (top.submenu ? YZ_MENU_SUBMENU : 0u);
        if (top.keyEquivalent.length > 0u)
            strncpy(rec.key_equiv, top.keyEquivalent.UTF8String, sizeof(rec.key_equiv) - 1u);
        [itemBuf appendBytes:&rec length:sizeof(rec)];
        [titles addObject:(top.title ?: @"")];
        _idToItem[@(rec.item_id)] = top;

        uint32_t parentID = rec.item_id;
        if (top.submenu) {
            for (NSMenuItem *sub in top.submenu.itemArray) {
                if (sub.isHidden) continue;
                yz_menu_item_t srec;
                memset(&srec, 0, sizeof(srec));
                srec.item_id = nextID++;
                srec.parent_id = parentID;
                srec.flags = (sub.isEnabled ? YZ_MENU_ENABLED : 0u) |
                             (sub.state == NSControlStateValueOn ? YZ_MENU_CHECKED : 0u) |
                             (sub.isSeparatorItem ? YZ_MENU_SEPARATOR : 0u);
                if (sub.keyEquivalent.length > 0u)
                    strncpy(srec.key_equiv, sub.keyEquivalent.UTF8String, sizeof(srec.key_equiv) - 1u);
                [itemBuf appendBytes:&srec length:sizeof(srec)];
                [titles addObject:(sub.title ?: @"")];
                _idToItem[@(srec.item_id)] = sub;
            }
        }
    }

    [cli setMenuItems:(titles.count > 0u ? (const yz_menu_item_t *)itemBuf.bytes : NULL)
               titles:titles
                count:(uint32_t)titles.count
            forWindow:yzWinID];
}

- (BOOL)kidoInvokeItemID:(uint32_t)itemID
{
    NSMenuItem *it = _idToItem[@(itemID)];
    if (!it && itemID > 0u && itemID <= _items.count)
        it = _items[itemID - 1u];
    if (!it || it.isHidden || !it.isEnabled || it.isSeparatorItem || !it.action)
        return NO;
    id rec = it.target ?: (id)NSApp.keyWindow.firstResponder ?: (id)NSApp.keyWindow.delegate ?: (id)NSApp.delegate ?: (id)NSApp;
    if (rec && [rec respondsToSelector:it.action]) {
        ((void (*)(id, SEL, id))objc_msgSend)(rec, it.action, it);
        return YES;
    }
    if (NSApp.delegate && [NSApp.delegate respondsToSelector:it.action]) {
        ((void (*)(id, SEL, id))objc_msgSend)(NSApp.delegate, it.action, it);
        return YES;
    }
    if (NSApp && [NSApp respondsToSelector:it.action]) {
        ((void (*)(id, SEL, id))objc_msgSend)(NSApp, it.action, it);
        return YES;
    }
    return NO;
}

@end
