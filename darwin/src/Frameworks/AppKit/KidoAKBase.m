/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoAppKitInternal.h"

#include <math.h>
#include <pthread.h>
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
NSString *const NSApplicationWillTerminateNotification = @"NSApplicationWillTerminateNotification";
NSString *const NSWindowWillCloseNotification = @"NSWindowWillCloseNotification";
NSString *const NSWindowDidBecomeKeyNotification = @"NSWindowDidBecomeKeyNotification";
NSString *const NSWindowDidResizeNotification = @"NSWindowDidResizeNotification";
NSString *const NSControlTextDidChangeNotification = @"NSControlTextDidChangeNotification";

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

- (BOOL)acceptsFirstResponder { return NO; }
- (BOOL)becomeFirstResponder { return YES; }
- (BOOL)resignFirstResponder { return YES; }

- (void)mouseDown:(NSEvent *)event { if (_nextResponder) [_nextResponder mouseDown:event]; }
- (void)mouseDragged:(NSEvent *)event { if (_nextResponder) [_nextResponder mouseDragged:event]; }
- (void)mouseUp:(NSEvent *)event { if (_nextResponder) [_nextResponder mouseUp:event]; }
- (void)rightMouseDown:(NSEvent *)event { if (_nextResponder) [_nextResponder rightMouseDown:event]; }
- (void)rightMouseUp:(NSEvent *)event { if (_nextResponder) [_nextResponder rightMouseUp:event]; }
- (void)mouseMoved:(NSEvent *)event { if (_nextResponder) [_nextResponder mouseMoved:event]; }
- (void)scrollWheel:(NSEvent *)event { if (_nextResponder) [_nextResponder scrollWheel:event]; }
- (void)keyDown:(NSEvent *)event { if (_nextResponder) [_nextResponder keyDown:event]; }
- (void)keyUp:(NSEvent *)event { if (_nextResponder) [_nextResponder keyUp:event]; }
- (void)flagsChanged:(NSEvent *)event { if (_nextResponder) [_nextResponder flagsChanged:event]; }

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

@implementation NSColor {
    CGFloat _r, _g, _b, _a;
    CGColorRef _cgColor;
}

- (instancetype)initWithR:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a
{
    self = [super init];
    if (self) {
        _r = r; _g = g; _b = b; _a = a;
        _cgColor = CGColorCreateGenericRGB(r, g, b, a);
    }
    return self;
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
+ (NSColor *)colorWithWhite:(CGFloat)w alpha:(CGFloat)a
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

+ (NSColor *)whiteColor { return [self colorWithRed:1.0 green:1.0 blue:1.0 alpha:1.0]; }
+ (NSColor *)blackColor { return [self colorWithRed:0.0 green:0.0 blue:0.0 alpha:1.0]; }
+ (NSColor *)clearColor { return [self colorWithRed:0.0 green:0.0 blue:0.0 alpha:0.0]; }
+ (NSColor *)redColor { return [self colorWithRed:0.95 green:0.26 blue:0.24 alpha:1.0]; }
+ (NSColor *)greenColor { return [self colorWithRed:0.18 green:0.80 blue:0.44 alpha:1.0]; }
+ (NSColor *)blueColor { return [self colorWithRed:0.16 green:0.52 blue:0.98 alpha:1.0]; }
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

- (NSColor *)colorWithAlphaComponent:(CGFloat)alpha
{
    return [NSColor colorWithRed:_r green:_g blue:_b alpha:alpha];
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

+ (NSFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize
{
    CGFloat sz = fontSize > 0.0 ? fontSize : 13.0;
    CTFontRef ct = CTFontCreateWithName(fontName ? (__bridge CFStringRef)fontName : CFSTR("Inter"), sz, NULL);
    NSFont *f = [[NSFont alloc] initWithCTFont:ct];
    if (ct) CFRelease(ct);
    return KAK_AUTORELEASE(f);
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

- (void)dealloc
{
    KAK_RELEASE(_title);
    KAK_RELEASE(_keyEquivalent);
    KAK_RELEASE(_submenu);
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
}

- (instancetype)init { return [self initWithTitle:@""]; }

- (instancetype)initWithTitle:(NSString *)title
{
    self = [super init];
    if (self) {
        _title = [title copy] ?: @"";
        _items = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_title);
    KAK_RELEASE(_items);
    KAK_SUPER_DEALLOC();
}

- (NSArray *)itemArray { return [NSArray arrayWithArray:_items]; }

- (void)addItem:(NSMenuItem *)newItem
{
    if (newItem) [_items addObject:newItem];
}

- (NSMenuItem *)addItemWithTitle:(NSString *)string action:(SEL)selector keyEquivalent:(NSString *)charCode
{
    NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:string action:selector keyEquivalent:charCode];
    [_items addObject:it];
    return KAK_AUTORELEASE(it);
}

- (void)removeAllItems { [_items removeAllObjects]; }

@end
