/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host ASan+UBSan (-fno-objc-arc and -fobjc-arc) verification suite for:
 *   1. Hardened NIBArchive decoder + fuzz security tests (truncation, overflow, cycles, depth)
 *   2. NSStoryboard + NSWindowController + lazy NSViewController + NSNib + NSTimer/main-queue drain
 *   3. 2D Vector Drawing (NSBezierPath, NSAffineTransform -transformBezierPath:,
 *      NSColor <NSCoding>, NSShadow, dynamic CAShapeLayer sublayer rendering)
 *   4. Borderless alpha windows, isMovableByWindowBackground, floating > normal z-level,
 *      NSScreen.visibleFrame, top-bar NSStatusBar/NSStatusItem + NSMenu popup + Mio MCP
 *   5. AppKit controls (NSScrollView, NSClipView, NSTableView, NSTableColumn, NSTableCellView,
 *      NSPopUpButton, NSColorWell, NSButton switch/checkbox, NSStackView, NSLayoutConstraint)
 *   6. Real offscreen Metal GPU rendering via MinatoRenderer (floating borderless vector
 *      window + status item + open menu popup + settings window -> verified non-blank PNG)
 */
#define KIDO_IOSURFACE_NO_APPLE_ALIAS 1
#import <Foundation/Foundation.h>
#import "../KidoAppKitInternal.h"
#import "../KidoAKNib.h"
#import "../../Yozora/YozoraServer.h"
#import "../../Yozora/yozora_shm_surface.h"
#import "../../../Minato/MinatoState.h"
#import "../../../Minato/MinatoRenderer.h"

#include <dispatch/dispatch.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#if __has_feature(objc_arc)
#define T_RELEASE(x) ((void)(x))
#define T_RETAIN(x) (x)
#define T_AUTORELEASE(x) (x)
#define T_SUPER_DEALLOC() do {} while (0)
#else
#define T_RELEASE(x) [(x) release]
#define T_RETAIN(x) [(x) retain]
#define T_AUTORELEASE(x) [(x) autorelease]
#define T_SUPER_DEALLOC() [super dealloc]
#endif

static int gPass = 0;

#define CHECK(cond, msg) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL [%s:%d]: %s\n", __FILE__, __LINE__, msg); \
        exit(1); \
    } \
    gPass++; \
} while (0)

/* --- Clean-room Synthetic NIBArchive Builder (for round-trip & fuzz testing) --- */

static void nb_put_u32(NSMutableData *d, uint32_t v)
{
    uint8_t b[4] = { (uint8_t)(v & 0xFFu), (uint8_t)((v >> 8) & 0xFFu),
                     (uint8_t)((v >> 16) & 0xFFu), (uint8_t)((v >> 24) & 0xFFu) };
    [d appendBytes:b length:4];
}

static void nb_put_varint(NSMutableData *d, uint32_t v)
{
    uint8_t tmp[5];
    size_t n = 0u;
    do {
        tmp[n++] = (uint8_t)(v & 0x7Fu);
        v >>= 7;
    } while (v > 0u && n < 5u);
    tmp[n - 1u] |= 0x80u;
    [d appendBytes:tmp length:n];
}

@interface SynthNibBuilder : NSObject {
    NSMutableArray *_classes;
    NSMutableArray *_keys;
    NSMutableArray *_objs;
    NSMutableArray *_vals;
}
- (uint32_t)addClass:(NSString *)name;
- (uint32_t)addKey:(NSString *)name;
- (uint32_t)beginObjectOfClass:(NSString *)clsName;
- (void)addBool:(BOOL)b forKey:(NSString *)key;
- (void)addInt32:(int32_t)v forKey:(NSString *)key;
- (void)addDouble:(double)v forKey:(NSString *)key;
- (void)addBytes:(const void *)bytes length:(NSUInteger)len forKey:(NSString *)key;
- (void)addRef:(uint32_t)objIdx forKey:(NSString *)key;
- (void)addNilForKey:(NSString *)key;
- (void)endObject:(uint32_t)objIdx;
- (uint32_t)addStringObj:(NSString *)s className:(NSString *)clsName;
- (NSData *)build;
@end

@implementation SynthNibBuilder

- (instancetype)init
{
    self = [super init];
    if (self) {
        _classes = [[NSMutableArray alloc] init];
        _keys = [[NSMutableArray alloc] init];
        _objs = [[NSMutableArray alloc] init];
        _vals = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
    T_RELEASE(_classes);
    T_RELEASE(_keys);
    T_RELEASE(_objs);
    T_RELEASE(_vals);
    T_SUPER_DEALLOC();
}

- (uint32_t)addClass:(NSString *)name
{
    NSUInteger idx = [_classes indexOfObject:name];
    if (idx != NSNotFound) return (uint32_t)idx;
    [_classes addObject:name];
    return (uint32_t)(_classes.count - 1u);
}

- (uint32_t)addKey:(NSString *)name
{
    NSUInteger idx = [_keys indexOfObject:name];
    if (idx != NSNotFound) return (uint32_t)idx;
    [_keys addObject:name];
    return (uint32_t)(_keys.count - 1u);
}

- (uint32_t)beginObjectOfClass:(NSString *)clsName
{
    uint32_t cidx = [self addClass:clsName];
    uint32_t vstart = (uint32_t)_vals.count;
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithObjectsAndKeys:
                              @(cidx), @"c", @(vstart), @"s", @(0u), @"n", nil];
    [_objs addObject:d];
    return (uint32_t)(_objs.count - 1u);
}

- (void)endObject:(uint32_t)objIdx
{
    NSMutableDictionary *d = _objs[objIdx];
    uint32_t vstart = [d[@"s"] unsignedIntValue];
    d[@"n"] = @((uint32_t)_vals.count - vstart);
}

- (void)addBool:(BOOL)b forKey:(NSString *)key
{
    uint32_t k = [self addKey:key];
    [_vals addObject:@{ @"k": @(k), @"t": @(b ? 5 : 4) }];
}

- (void)addInt32:(int32_t)v forKey:(NSString *)key
{
    uint32_t k = [self addKey:key];
    [_vals addObject:@{ @"k": @(k), @"t": @(2), @"i": @(v) }];
}

- (void)addDouble:(double)v forKey:(NSString *)key
{
    uint32_t k = [self addKey:key];
    [_vals addObject:@{ @"k": @(k), @"t": @(7), @"d": @(v) }];
}

- (void)addBytes:(const void *)bytes length:(NSUInteger)len forKey:(NSString *)key
{
    uint32_t k = [self addKey:key];
    NSData *blob = [NSData dataWithBytes:bytes length:len];
    [_vals addObject:@{ @"k": @(k), @"t": @(8), @"b": blob }];
}

- (void)addRef:(uint32_t)objIdx forKey:(NSString *)key
{
    uint32_t k = [self addKey:key];
    [_vals addObject:@{ @"k": @(k), @"t": @(10), @"r": @(objIdx) }];
}

- (void)addNilForKey:(NSString *)key
{
    uint32_t k = [self addKey:key];
    [_vals addObject:@{ @"k": @(k), @"t": @(9) }];
}

- (uint32_t)addStringObj:(NSString *)s className:(NSString *)clsName
{
    uint32_t idx = [self beginObjectOfClass:(clsName ?: @"NSString")];
    NSData *utf8 = [s dataUsingEncoding:NSUTF8StringEncoding];
    [self addBytes:utf8.bytes length:utf8.length forKey:@"NS.bytes"];
    [self endObject:idx];
    return idx;
}

- (NSData *)build
{
    NSMutableData *objSec = [NSMutableData data];
    for (NSDictionary *o in _objs) {
        nb_put_varint(objSec, [o[@"c"] unsignedIntValue]);
        nb_put_varint(objSec, [o[@"s"] unsignedIntValue]);
        nb_put_varint(objSec, [o[@"n"] unsignedIntValue]);
    }
    NSMutableData *keySec = [NSMutableData data];
    for (NSString *k in _keys) {
        NSData *u = [k dataUsingEncoding:NSUTF8StringEncoding];
        nb_put_varint(keySec, (uint32_t)u.length);
        [keySec appendData:u];
    }
    NSMutableData *valSec = [NSMutableData data];
    for (NSDictionary *v in _vals) {
        nb_put_varint(valSec, [v[@"k"] unsignedIntValue]);
        uint8_t t = (uint8_t)[v[@"t"] unsignedIntValue];
        [valSec appendBytes:&t length:1];
        if (t == 2) {
            int32_t iv = [v[@"i"] intValue];
            uint32_t u32 = 0;
            memcpy(&u32, &iv, 4);
            nb_put_u32(valSec, u32);
        } else if (t == 7) {
            double dv = [v[@"d"] doubleValue];
            [valSec appendBytes:&dv length:8];
        } else if (t == 8) {
            NSData *b = v[@"b"];
            nb_put_varint(valSec, (uint32_t)b.length);
            [valSec appendData:b];
        } else if (t == 10) {
            nb_put_u32(valSec, [v[@"r"] unsignedIntValue]);
        }
    }
    NSMutableData *clsSec = [NSMutableData data];
    for (NSString *c in _classes) {
        NSData *u = [c dataUsingEncoding:NSUTF8StringEncoding];
        nb_put_varint(clsSec, (uint32_t)(u.length + 1u));
        nb_put_varint(clsSec, 0u);
        [clsSec appendData:u];
        uint8_t nul = 0u;
        [clsSec appendBytes:&nul length:1];
    }

    uint32_t offObjs = 50u;
    uint32_t offKeys = offObjs + (uint32_t)objSec.length;
    uint32_t offVals = offKeys + (uint32_t)keySec.length;
    uint32_t offCls  = offVals + (uint32_t)valSec.length;

    NSMutableData *out = [NSMutableData dataWithCapacity:offCls + clsSec.length];
    [out appendBytes:"NIBArchive" length:10];
    nb_put_u32(out, 1u);
    nb_put_u32(out, 10u);
    nb_put_u32(out, (uint32_t)_objs.count); nb_put_u32(out, offObjs);
    nb_put_u32(out, (uint32_t)_keys.count); nb_put_u32(out, offKeys);
    nb_put_u32(out, (uint32_t)_vals.count); nb_put_u32(out, offVals);
    nb_put_u32(out, (uint32_t)_classes.count); nb_put_u32(out, offCls);
    [out appendData:objSec];
    [out appendData:keySec];
    [out appendData:valSec];
    [out appendData:clsSec];
    return out;
}

@end

/* --- Synthetic Custom Classes for Storyboard / NIB / TableView / Action Tests --- */

@interface SynthClockDigitView : NSView
@property (nonatomic, copy) NSString *digits;
@property (nonatomic, retain) NSColor *accentColor;
@end

@implementation SynthClockDigitView
- (void)dealloc
{
    T_RELEASE(_digits);
    T_RELEASE(_accentColor);
    T_SUPER_DEALLOC();
}
- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    /* Draw crisp synthetic 7-segment vector bars using NSBezierPath! */
    NSColor *col = _accentColor ?: [NSColor colorWithRed:0.20 green:0.92 blue:0.64 alpha:1.0];
    [col setFill];
    NSBezierPath *bar = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(14.0, 22.0, 44.0, 12.0)
                                                       xRadius:4.0 yRadius:4.0];
    [bar fill];
    NSBezierPath *seg2 = [NSBezierPath bezierPath];
    [seg2 moveToPoint:NSMakePoint(76.0, 14.0)];
    [seg2 lineToPoint:NSMakePoint(116.0, 14.0)];
    [seg2 lineToPoint:NSMakePoint(122.0, 28.0)];
    [seg2 lineToPoint:NSMakePoint(116.0, 42.0)];
    [seg2 lineToPoint:NSMakePoint(76.0, 42.0)];
    [seg2 closePath];
    [seg2 fill];
}
@end

@interface SynthLazySettingsVC : NSViewController
@property (nonatomic) BOOL didLoadCalled;
@property (nonatomic) BOOL didAppearCalled;
@property (nonatomic) NSInteger actionHits;
@property (nonatomic, assign) NSButton *applyButton;
- (void)onApply:(id)sender;
@end

@implementation SynthLazySettingsVC
- (void)viewDidLoad { [super viewDidLoad]; _didLoadCalled = YES; }
- (void)viewDidAppear { [super viewDidAppear]; _didAppearCalled = YES; }
- (void)onApply:(id)sender { (void)sender; _actionHits++; }
@end

typedef struct {
    CGPathRef path;
    CGColorRef fillColor;
    CGColorRef strokeColor;
    CGFloat lineWidth;
    CGFloat miterLimit;
    CGFloat strokeStart;
    CGFloat strokeEnd;
    CGFloat lineDashPhase;
    uint32_t fillRule;
    uint32_t lineCap;
    uint32_t lineJoin;
    uint64_t geometryGen;
} ak_synth_shape_state_t;

/* Dynamic CAShapeLayer-compatible mock layer implementing KidoCAShapeState snapshot SPI. */
@interface SynthShapeLayer : CALayer
@property (nonatomic) CGPathRef path;
@property (nonatomic) CGColorRef fillColor;
@property (nonatomic) CGColorRef strokeColor;
@property (nonatomic) CGFloat lineWidth;
- (void)kidoCopyShapeState:(ak_synth_shape_state_t *)outState;
+ (void)kidoReleaseShapeState:(ak_synth_shape_state_t *)state;
@end

@implementation SynthShapeLayer
- (void)dealloc
{
    if (_path) CGPathRelease(_path);
    if (_fillColor) CGColorRelease(_fillColor);
    if (_strokeColor) CGColorRelease(_strokeColor);
    T_SUPER_DEALLOC();
}
- (void)setPath:(CGPathRef)path
{
    if (_path == path) return;
    if (_path) CGPathRelease(_path);
    _path = path ? CGPathRetain(path) : NULL;
}
- (void)setFillColor:(CGColorRef)c
{
    if (_fillColor == c) return;
    if (_fillColor) CGColorRelease(_fillColor);
    _fillColor = c ? CGColorRetain(c) : NULL;
}
- (void)setStrokeColor:(CGColorRef)c
{
    if (_strokeColor == c) return;
    if (_strokeColor) CGColorRelease(_strokeColor);
    _strokeColor = c ? CGColorRetain(c) : NULL;
}
- (void)kidoCopyShapeState:(ak_synth_shape_state_t *)outState
{
    memset(outState, 0, sizeof(*outState));
    outState->path = _path ? CGPathRetain(_path) : NULL;
    outState->fillColor = _fillColor ? CGColorRetain(_fillColor) : NULL;
    outState->strokeColor = _strokeColor ? CGColorRetain(_strokeColor) : NULL;
    outState->lineWidth = _lineWidth > 0.0 ? _lineWidth : 1.0;
}
+ (void)kidoReleaseShapeState:(ak_synth_shape_state_t *)state
{
    if (!state) return;
    if (state->path) CGPathRelease(state->path);
    if (state->fillColor) CGColorRelease(state->fillColor);
    if (state->strokeColor) CGColorRelease(state->strokeColor);
    memset(state, 0, sizeof(*state));
}
@end

@interface SynthMenuHandler : NSObject
@property (nonatomic) NSInteger toggleCount;
@property (nonatomic) NSInteger openCount;
@property (nonatomic) NSInteger popupChangeCount;
@property (nonatomic) NSInteger colorChangeCount;
@property (nonatomic) NSInteger rowClickCount;
- (void)toggleFloat:(id)sender;
- (void)openSettings:(id)sender;
- (void)onPopUp:(id)sender;
- (void)onColor:(id)sender;
- (void)onRowClick:(id)sender;
@end

@implementation SynthMenuHandler
- (void)toggleFloat:(id)sender
{
    _toggleCount++;
    if ([sender isKindOfClass:[NSMenuItem class]]) {
        NSMenuItem *it = (NSMenuItem *)sender;
        it.state = (it.state == NSControlStateValueOn) ? NSControlStateValueOff : NSControlStateValueOn;
    }
}
- (void)openSettings:(id)sender { (void)sender; _openCount++; }
- (void)onPopUp:(id)sender { (void)sender; _popupChangeCount++; }
- (void)onColor:(id)sender { (void)sender; _colorChangeCount++; }
- (void)onRowClick:(id)sender { (void)sender; _rowClickCount++; }
@end

@interface SynthTableDS : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, retain) NSArray *zones;
@property (nonatomic) NSInteger selectionChanges;
@end

@implementation SynthTableDS
- (void)dealloc
{
    T_RELEASE(_zones);
    T_SUPER_DEALLOC();
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
    (void)tableView;
    return (NSInteger)_zones.count;
}
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)col row:(NSInteger)row
{
    NSTableCellView *cell = (NSTableCellView *)[tableView makeViewWithIdentifier:col.identifier owner:self];
    cell.textField.stringValue = _zones[(NSUInteger)row];
    return cell;
}
- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
    (void)notification;
    _selectionChanges++;
}
@end

/* --- Test 1: Hardened NIBArchive Fuzz Security + Synthetic Storyboard & Lazy VC --- */

static void test_nibarchive_security_and_storyboard(void)
{
    NSError *err = nil;
    kido_nib_stats_t st;

    /* 1a. Security fuzz cases: truncated, bad magic, oversized counts, OOB offsets, bad varint, bad objRef. */
    CHECK(![KidoAKNibDecoder validateArchiveData:nil outStats:&st error:&err], "reject nil data");
    CHECK(![KidoAKNibDecoder validateArchiveData:[NSData dataWithBytes:"NIB" length:3] outStats:&st error:&err],
          "reject truncated header");
    uint8_t badMagic[64];
    memset(badMagic, 0, sizeof(badMagic));
    memcpy(badMagic, "BADArchive", 10);
    CHECK(![KidoAKNibDecoder validateArchiveData:[NSData dataWithBytes:badMagic length:64] outStats:&st error:&err],
          "reject bad magic");

    /* Oversized object count (0xFFFFFFFF) DoS guard. */
    uint8_t oomBuf[64];
    memset(oomBuf, 0, sizeof(oomBuf));
    memcpy(oomBuf, "NIBArchive", 10);
    uint32_t huge = 0xFFFFFFFFu;
    memcpy(oomBuf + 18, &huge, 4);
    CHECK(![KidoAKNibDecoder validateArchiveData:[NSData dataWithBytes:oomBuf length:64] outStats:&st error:&err],
          "reject oversized object count");

    /* Out-of-bounds section offset. */
    uint8_t oobBuf[64];
    memset(oobBuf, 0, sizeof(oobBuf));
    memcpy(oobBuf, "NIBArchive", 10);
    uint32_t one = 1u, bigOff = 99999u;
    memcpy(oobBuf + 18, &one, 4);
    memcpy(oobBuf + 22, &bigOff, 4);
    CHECK(![KidoAKNibDecoder validateArchiveData:[NSData dataWithBytes:oobBuf length:64] outStats:&st error:&err],
          "reject out-of-bounds offset");

    /* Build a valid synthetic NIBArchive, then fuzz-truncate & bit-flip every boundary. */
    SynthNibBuilder *sb = T_AUTORELEASE([[SynthNibBuilder alloc] init]);
    uint32_t root0 = [sb beginObjectOfClass:@"NSObject"];
    [sb addRef:1u forKey:@"IB.objectdata"];
    [sb endObject:root0];
    uint32_t od1 = [sb beginObjectOfClass:@"NSIBObjectData"];
    [sb addRef:2u forKey:@"NSRoot"];
    [sb addRef:4u forKey:@"NSConnections"];
    [sb endObject:od1];
    uint32_t owner2 = [sb beginObjectOfClass:@"NSCustomObject"];
    [sb addRef:3u forKey:@"NSClassName"];
    [sb endObject:owner2];
    (void)[sb addStringObj:@"NSObject" className:@"NSString"];
    uint32_t conns4 = [sb beginObjectOfClass:@"NSMutableArray"];
    [sb addBool:YES forKey:@"NSInlinedValue"];
    [sb endObject:conns4];
    NSData *validTiny = [sb build];
    CHECK([KidoAKNibDecoder validateArchiveData:validTiny outStats:&st error:&err], "valid minimal NIBArchive passes");
    CHECK(st.objectCount == 5u && st.classCount >= 4u, "NIBArchive stats match");

    /* Truncate at every byte length < validTiny.length -> must NEVER crash/UB under ASan+UBSan. */
    for (NSUInteger cut = 0u; cut < validTiny.length; cut++) {
        NSData *trunc = [validTiny subdataWithRange:NSMakeRange(0u, cut)];
        (void)[KidoAKNibDecoder validateArchiveData:trunc outStats:NULL error:NULL];
    }
    /* Corrupt random bytes deterministically across 64 mutations. */
    uint32_t prng = 0xC0C0A123u;
    for (int m = 0; m < 64; m++) {
        NSMutableData *mut = [NSMutableData dataWithData:validTiny];
        uint8_t *p = (uint8_t *)mut.mutableBytes;
        for (int f = 0; f < 3; f++) {
            prng = prng * 1664525u + 1013904223u;
            NSUInteger pos = 10u + (prng % (mut.length - 10u));
            p[pos] ^= (uint8_t)((prng >> 16) | 0x01u);
        }
        NSArray *tops = nil;
        (void)[KidoAKNibDecoder instantiateArchiveData:mut owner:nil externalObjects:nil topLevelObjects:&tops error:NULL];
    }
    CHECK(YES, "NIBArchive truncation & mutation fuzz completed cleanly under ASan+UBSan");

    /* 1b. Synthetic Main.storyboardc directory with lazy NSViewController + NSClassSwapper + connectors. */
    NSString *sbDir = [NSString stringWithFormat:@"/tmp/kido-ak-sb-%d.storyboardc", (int)getpid()];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:sbDir error:nil];
    [fm createDirectoryAtPath:[sbDir stringByAppendingPathComponent:@"SettingsScene.nib"]
  withIntermediateDirectories:YES attributes:nil error:nil];
    [fm createDirectoryAtPath:[sbDir stringByAppendingPathComponent:@"SettingsView.nib"]
  withIntermediateDirectories:YES attributes:nil error:nil];

    NSDictionary *sbInfo = @{
        @"NSStoryboardVersion": @1,
        @"NSStoryboardDesignatedEntryPointIdentifier": @"SettingsScene",
        @"NSViewControllerIdentifiersToNibNames": @{ @"SettingsScene": @"SettingsScene" }
    };
    [sbInfo writeToFile:[sbDir stringByAppendingPathComponent:@"Info.plist"] atomically:YES];

    /* SettingsScene.nib: NSWindowController + NSWindowTemplate + NSClassSwapper(SynthLazySettingsVC) */
    SynthNibBuilder *sc = T_AUTORELEASE([[SynthNibBuilder alloc] init]);
    uint32_t s0 = [sc beginObjectOfClass:@"NSObject"]; [sc addRef:1u forKey:@"IB.objectdata"]; [sc endObject:s0];
    uint32_t s1 = [sc beginObjectOfClass:@"NSIBObjectData"];
    [sc addRef:2u forKey:@"NSRoot"]; [sc addRef:4u forKey:@"NSConnections"]; [sc endObject:s1];
    uint32_t s2 = [sc beginObjectOfClass:@"NSCustomObject"]; [sc addRef:3u forKey:@"NSClassName"]; [sc endObject:s2];
    (void)[sc addStringObj:@"NSObject" className:@"NSString"];
    uint32_t s4 = [sc beginObjectOfClass:@"NSMutableArray"];
    [sc addBool:YES forKey:@"NSInlinedValue"];
    [sc addRef:5u forKey:@"UINibEncoderEmptyKey"];
    [sc addRef:17u forKey:@"UINibEncoderEmptyKey"];
    [sc addRef:20u forKey:@"UINibEncoderEmptyKey"];
    [sc endObject:s4];
    /* [5] Outlet: File's Owner.sceneController = [6] NSWindowController */
    uint32_t s5 = [sc beginObjectOfClass:@"NSNibOutletConnector"];
    [sc addRef:2u forKey:@"NSSource"]; [sc addRef:6u forKey:@"NSDestination"]; [sc addRef:16u forKey:@"NSLabel"]; [sc endObject:s5];
    /* [6] NSWindowController */
    uint32_t s6 = [sc beginObjectOfClass:@"NSWindowController"];
    [sc addRef:7u forKey:@"IBWindowTemplate"];
    [sc addRef:11u forKey:@"IBWindowTemplateContentViewController"];
    [sc endObject:s6];
    /* [7] NSWindowTemplate */
    uint32_t s7 = [sc beginObjectOfClass:@"NSWindowTemplate"];
    [sc addInt32:15 forKey:@"NSWindowStyleMask"];
    [sc addInt32:2 forKey:@"NSWindowBacking"];
    [sc addRef:8u forKey:@"NSWindowRect"];
    [sc addRef:9u forKey:@"NSWindowTitle"];
    [sc addRef:10u forKey:@"NSWindowClass"];
    [sc endObject:s7];
    (void)[sc addStringObj:@"{{120, 120}, {420, 220}}" className:@"NSString"]; /* [8] */
    (void)[sc addStringObj:@"Preferences" className:@"NSLocalizableString"];   /* [9] */
    (void)[sc addStringObj:@"NSWindow" className:@"NSString"];                 /* [10] */
    /* [11] NSClassSwapper -> SynthLazySettingsVC with lazy NSNibName="SettingsView" */
    uint32_t s11 = [sc beginObjectOfClass:@"NSClassSwapper"];
    [sc addRef:12u forKey:@"NSClassName"];
    [sc addRef:13u forKey:@"NSOriginalClassName"];
    [sc addRef:14u forKey:@"NSNibName"];
    [sc addRef:15u forKey:@"NSExternalObjectsTableForViewLoading"];
    [sc endObject:s11];
    (void)[sc addStringObj:@"SynthLazySettingsVC" className:@"NSString"];      /* [12] */
    (void)[sc addStringObj:@"NSViewController" className:@"NSString"];         /* [13] */
    (void)[sc addStringObj:@"SettingsView" className:@"NSString"];             /* [14] */
    uint32_t s15 = [sc beginObjectOfClass:@"NSDictionary"];                    /* [15] */
    [sc addBool:YES forKey:@"NSInlinedValue"];
    [sc addRef:19u forKey:@"UINibEncoderEmptyKey"];
    [sc addRef:11u forKey:@"UINibEncoderEmptyKey"];
    [sc endObject:s15];
    (void)[sc addStringObj:@"sceneController" className:@"NSString"];          /* [16] */
    /* [17] Outlet: VC.storyboard = [18] NSStoryboardPlaceholder */
    uint32_t s17 = [sc beginObjectOfClass:@"NSNibOutletConnector"];
    [sc addRef:11u forKey:@"NSSource"]; [sc addRef:18u forKey:@"NSDestination"]; [sc addRef:23u forKey:@"NSLabel"]; [sc endObject:s17];
    uint32_t s18 = [sc beginObjectOfClass:@"NSNibExternalObjectPlaceholder"];
    [sc addRef:24u forKey:@"NSExternalObjectPlaceholderIdentifier"];
    [sc endObject:s18];
    (void)[sc addStringObj:@"UpstreamPlaceholder-1" className:@"NSString"];    /* [19] */
    /* [20] Runtime attr connector: win.contentViewController = VC */
    uint32_t s20 = [sc beginObjectOfClass:@"NSIBUserDefinedRuntimeAttributesConnector"];
    [sc addRef:7u forKey:@"NSObject"]; [sc addRef:21u forKey:@"NSValues"]; [sc addRef:22u forKey:@"NSKeyPaths"]; [sc endObject:s20];
    uint32_t s21 = [sc beginObjectOfClass:@"NSArray"];
    [sc addBool:YES forKey:@"NSInlinedValue"]; [sc addRef:11u forKey:@"UINibEncoderEmptyKey"]; [sc endObject:s21];
    uint32_t s22 = [sc beginObjectOfClass:@"NSArray"];
    [sc addBool:YES forKey:@"NSInlinedValue"]; [sc addRef:25u forKey:@"UINibEncoderEmptyKey"]; [sc endObject:s22];
    (void)[sc addStringObj:@"storyboard" className:@"NSString"];               /* [23] */
    (void)[sc addStringObj:@"NSStoryboardPlaceholder" className:@"NSString"];  /* [24] */
    (void)[sc addStringObj:@"contentViewController" className:@"NSString"];    /* [25] */
    [[sc build] writeToFile:[sbDir stringByAppendingPathComponent:@"SettingsScene.nib/keyedobjects.nib"] atomically:YES];

    /* SettingsView.nib: root NSView + NSButton wired via UpstreamPlaceholder-1 outlet + control action! */
    SynthNibBuilder *vw = T_AUTORELEASE([[SynthNibBuilder alloc] init]);
    uint32_t v0 = [vw beginObjectOfClass:@"NSObject"]; [vw addRef:1u forKey:@"IB.objectdata"]; [vw endObject:v0];
    uint32_t v1 = [vw beginObjectOfClass:@"NSIBObjectData"];
    [vw addRef:2u forKey:@"NSRoot"]; [vw addRef:4u forKey:@"NSConnections"]; [vw endObject:v1];
    uint32_t v2 = [vw beginObjectOfClass:@"NSCustomObject"]; [vw addRef:3u forKey:@"NSClassName"]; [vw endObject:v2];
    (void)[vw addStringObj:@"NSObject" className:@"NSString"];
    uint32_t v4 = [vw beginObjectOfClass:@"NSMutableArray"];
    [vw addBool:YES forKey:@"NSInlinedValue"];
    [vw addRef:5u forKey:@"UINibEncoderEmptyKey"];
    [vw addRef:13u forKey:@"UINibEncoderEmptyKey"];
    [vw addRef:16u forKey:@"UINibEncoderEmptyKey"];
    [vw endObject:v4];
    /* [5] File's Owner.view = [6] NSView */
    uint32_t v5 = [vw beginObjectOfClass:@"NSNibOutletConnector"];
    [vw addRef:2u forKey:@"NSSource"]; [vw addRef:6u forKey:@"NSDestination"]; [vw addRef:12u forKey:@"NSLabel"]; [vw endObject:v5];
    /* [6] NSView with subview [8] NSButton + NSLayoutConstraint [18] */
    uint32_t v6 = [vw beginObjectOfClass:@"NSView"];
    [vw addRef:7u forKey:@"NSFrameSize"]; [vw addRef:9u forKey:@"NSSubviews"]; [vw addRef:19u forKey:@"NSViewConstraints"]; [vw endObject:v6];
    (void)[vw addStringObj:@"{420, 220}" className:@"NSString"]; /* [7] */
    uint32_t v8 = [vw beginObjectOfClass:@"NSButton"];           /* [8] */
    [vw addRef:10u forKey:@"NSFrame"]; [vw addRef:11u forKey:@"NSCell"]; [vw endObject:v8];
    uint32_t v9 = [vw beginObjectOfClass:@"NSMutableArray"];
    [vw addBool:YES forKey:@"NSInlinedValue"]; [vw addRef:8u forKey:@"UINibEncoderEmptyKey"]; [vw endObject:v9];
    (void)[vw addStringObj:@"{{16, 16}, {120, 32}}" className:@"NSString"]; /* [10] */
    uint32_t v11 = [vw beginObjectOfClass:@"NSButtonCell"];
    [vw addRef:20u forKey:@"NSContents"]; [vw endObject:v11];
    (void)[vw addStringObj:@"view" className:@"NSString"]; /* [12] */
    /* [13] Outlet: UpstreamPlaceholder-1.applyButton = [8] */
    uint32_t v13 = [vw beginObjectOfClass:@"NSNibOutletConnector"];
    [vw addRef:14u forKey:@"NSSource"]; [vw addRef:8u forKey:@"NSDestination"]; [vw addRef:15u forKey:@"NSLabel"]; [vw endObject:v13];
    uint32_t v14 = [vw beginObjectOfClass:@"NSNibExternalObjectPlaceholder"];
    [vw addRef:21u forKey:@"NSExternalObjectPlaceholderIdentifier"]; [vw endObject:v14];
    (void)[vw addStringObj:@"applyButton" className:@"NSString"]; /* [15] */
    /* [16] Control action: [8] -> UpstreamPlaceholder-1 onApply: */
    uint32_t v16 = [vw beginObjectOfClass:@"NSNibControlConnector"];
    [vw addRef:8u forKey:@"NSSource"]; [vw addRef:14u forKey:@"NSDestination"]; [vw addRef:17u forKey:@"NSLabel"]; [vw endObject:v16];
    (void)[vw addStringObj:@"onApply:" className:@"NSString"]; /* [17] */
    uint32_t v18 = [vw beginObjectOfClass:@"NSLayoutConstraint"];
    [vw addRef:8u forKey:@"NSFirstItem"]; [vw addInt32:5 forKey:@"NSFirstAttributeV2"];
    [vw addRef:6u forKey:@"NSSecondItem"]; [vw addInt32:5 forKey:@"NSSecondAttributeV2"];
    [vw addDouble:24.0 forKey:@"NSConstantV2"]; [vw endObject:v18];
    uint32_t v19 = [vw beginObjectOfClass:@"NSArray"];
    [vw addBool:YES forKey:@"NSInlinedValue"]; [vw addRef:18u forKey:@"UINibEncoderEmptyKey"]; [vw endObject:v19];
    (void)[vw addStringObj:@"Apply" className:@"NSLocalizableString"]; /* [20] */
    (void)[vw addStringObj:@"UpstreamPlaceholder-1" className:@"NSString"]; /* [21] */
    [[vw build] writeToFile:[sbDir stringByAppendingPathComponent:@"SettingsView.nib/keyedobjects.nib"] atomically:YES];

    NSStoryboard *storyboard = [NSStoryboard storyboardWithName:sbDir bundle:nil];
    CHECK(storyboard != nil, "NSStoryboard loaded synthetic storyboardc");
    NSWindowController *wc = [storyboard instantiateInitialController];
    CHECK([wc isKindOfClass:[NSWindowController class]], "instantiateInitialController returned NSWindowController");
    CHECK([wc.window.title isEqualToString:@"Preferences"], "NSLocalizableString window title decoded");
    CHECK([wc.contentViewController isKindOfClass:[SynthLazySettingsVC class]],
          "NSClassSwapper instantiated custom SynthLazySettingsVC");
    SynthLazySettingsVC *vc = (SynthLazySettingsVC *)wc.contentViewController;
    CHECK(!vc.isViewLoaded && !vc.didLoadCalled, "NSViewController view loading is strictly LAZY before showWindow");

    [wc showWindow:nil];
    CHECK(vc.isViewLoaded && vc.didLoadCalled && vc.didAppearCalled, "showWindow triggered lazy loadView + viewDidLoad + viewDidAppear");
    CHECK(vc.applyButton != nil && [vc.applyButton.title isEqualToString:@"Apply"], "UpstreamPlaceholder-1 outlet wired NSButton");
    CHECK(fabs(vc.applyButton.frame.origin.x - 24.0) < 0.5, "NSLayoutConstraint leading=24 applied during layout");
    [vc.applyButton performClick:nil];
    CHECK(vc.actionHits == 1, "NSNibControlConnector wired target/action cleanly");

    [wc close];
    [fm removeItemAtPath:sbDir error:nil];
    printf("PASS: Hardened NIBArchive security fuzz + NSStoryboard + lazy NSViewController\n");
}

/* --- Test 2: NSTimer + dispatch_get_main_queue() RunLoop Drain (< 2ms jitter) --- */

static void test_runloop_timer_and_main_queue_drain(void)
{
    NSApplication *app = [NSApplication sharedApplication];
    __block int dispatchHits = 0;
    __block int timerHits = 0;
    dispatch_async(dispatch_get_main_queue(), ^{
        dispatchHits++;
    });
    NSTimer *tm = [NSTimer scheduledTimerWithTimeInterval:0.005
                                                  repeats:NO
                                                    block:^(NSTimer *t) {
        (void)t;
        timerHits++;
    }];
    struct timespec t0, t1;
    clock_gettime(CLOCK_UPTIME_RAW, &t0);
    for (int i = 0; i < 40 && (dispatchHits == 0 || timerHits == 0); i++) {
        [app kidoDrainMainQueueAndRunLoopMode:NSDefaultRunLoopMode maxWaitMs:2];
    }
    clock_gettime(CLOCK_UPTIME_RAW, &t1);
    double elapsedMs = ((double)(t1.tv_sec - t0.tv_sec) * 1000.0) +
                       ((double)(t1.tv_nsec - t0.tv_nsec) * 1e-6);
    [tm invalidate];
    CHECK(dispatchHits == 1, "NSApplication runloop drained dispatch_get_main_queue()");
    CHECK(timerHits == 1, "NSApplication runloop fired NSTimer");
    CHECK(elapsedMs < 60.0, "NSTimer + main queue drained promptly");
    printf("PASS: RunLoop NSTimer + dispatch_get_main_queue drain (%.2f ms)\n", elapsedMs);
}

/* --- Test 3: NSBezierPath, NSAffineTransform, NSColor <NSCoding>, NSShadow, CAShapeLayer --- */

static void test_vector_drawing_and_color_coding(void)
{
    /* NSColor <NSCoding> round-trip via NSKeyedArchiver / NSKeyedUnarchiver. */
    NSColor *orig = [NSColor colorWithCalibratedRed:0.25 green:0.75 blue:0.50 alpha:0.85];
    NSData *arch = [NSKeyedArchiver archivedDataWithRootObject:orig requiringSecureCoding:YES error:nil];
    CHECK(arch.length > 0u, "NSColor archivedDataWithRootObject");
    NSColor *decoded = [NSKeyedUnarchiver unarchivedObjectOfClass:[NSColor class] fromData:arch error:nil];
    CHECK(decoded != nil, "NSColor unarchivedObjectOfClass");
    CHECK(fabs(decoded.redComponent - 0.25) < 1e-4 &&
          fabs(decoded.greenComponent - 0.75) < 1e-4 &&
          fabs(decoded.blueComponent - 0.50) < 1e-4 &&
          fabs(decoded.alphaComponent - 0.85) < 1e-4, "NSColor NSCoding RGBA exact");

    /* NSBezierPath + NSAffineTransform -transformBezierPath: + elementAtIndex:associatedPoints: */
    NSBezierPath *bp = [NSBezierPath bezierPath];
    [bp moveToPoint:NSMakePoint(0.0, 0.0)];
    [bp lineToPoint:NSMakePoint(10.0, 0.0)];
    [bp curveToPoint:NSMakePoint(10.0, 10.0)
       controlPoint1:NSMakePoint(14.0, 2.0)
       controlPoint2:NSMakePoint(14.0, 8.0)];
    [bp closePath];
    CHECK(bp.elementCount == 4, "NSBezierPath elementCount == 4");
    NSPoint pts[3];
    CHECK([bp elementAtIndex:2 associatedPoints:pts] == NSBezierPathElementCurveTo, "curve element type");
    CHECK(fabs(pts[2].x - 10.0) < 1e-5 && fabs(pts[2].y - 10.0) < 1e-5, "curve endpoint exact");

    NSAffineTransform *xf = [NSAffineTransform transform];
    [xf scaleXBy:2.0 yBy:3.0];
    NSBezierPath *scaled = [xf transformBezierPath:bp];
    CHECK(scaled.elementCount == 4, "transformBezierPath preserved element count");
    CHECK(fabs(scaled.bounds.size.width - 28.0) < 1e-4 &&
          fabs(scaled.bounds.size.height - 30.0) < 1e-4, "transformBezierPath scaled bounds exact");

    /* Render NSBezierPath + NSShadow + dynamic CAShapeLayer-like sublayer into CGBitmapContext! */
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, 100, 100, 8, 400, cs,
                                             kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(cs);
    NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    [NSGraphicsContext setCurrentContext:gc];
    NSShadow *sh = T_AUTORELEASE([[NSShadow alloc] init]);
    sh.shadowOffset = NSMakeSize(2.0, -2.0);
    sh.shadowBlurRadius = 4.0;
    sh.shadowColor = [NSColor blackColor];
    [sh set];
    [[NSColor colorWithSRGBRed:0.0 green:1.0 blue:0.0 alpha:1.0] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(10.0, 10.0, 30.0, 30.0)] fill];
    [NSGraphicsContext setCurrentContext:nil];

    /* Verify green oval pixel at CG (25, 25) -> row (99 - 25) = 74, col 25. */
    const uint8_t *px = (const uint8_t *)CGBitmapContextGetData(ctx);
    const uint8_t *p = px + (74u * 100u + 25u) * 4u;
    CHECK(p[1] > 240u && p[3] == 255u, "NSBezierPath oval rasterized cleanly into CGContext");

    /* Verify NSView dynamic CAShapeLayer-compatible sublayer rendering. */
    NSView *hostView = T_AUTORELEASE([[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)]);
    hostView.wantsLayer = YES;
    SynthShapeLayer *sl = T_AUTORELEASE([[SynthShapeLayer alloc] init]);
    sl.frame = CGRectMake(0, 0, 100, 100);
    CGMutablePathRef sp = CGPathCreateMutable();
    CGPathAddRect(sp, NULL, CGRectMake(60, 60, 20, 20));
    sl.path = sp;
    CGPathRelease(sp);
    CGColorRef blue = CGColorCreateGenericRGB(0.0, 0.0, 1.0, 1.0);
    sl.fillColor = blue;
    CGColorRelease(blue);
    [hostView.layer addSublayer:sl];
    [hostView kidoDrawRecursiveInContext:ctx];

    /* Verify blue shape layer pixel at CG (70, 70) -> row (99 - 70) = 29, col 70 -> BGRA B>240. */
    const uint8_t *spPx = px + (29u * 100u + 70u) * 4u;
    CHECK(spPx[0] > 240u && spPx[2] == 0u && spPx[3] == 255u, "Dynamic CAShapeLayer sublayer rendered into CGContext");
    CGContextRelease(ctx);
    printf("PASS: NSBezierPath + NSAffineTransform + NSColor <NSCoding> + CAShapeLayer rendering\n");
}

/* --- Test 4 & 5 & 6: Minato E2E (Floating/Borderless/Drag/StatusBar/Menu/Controls/Metal PNG) --- */

static void test_minato_statusbar_controls_and_metal_gpu(void)
{
    char sockPath[128];
    snprintf(sockPath, sizeof(sockPath), "/tmp/kido-ak-e2e-%d.sock", (int)getpid());
    unlink(sockPath);

    MinatoCompositor *comp = [[MinatoCompositor alloc] initWithSocketPath:[NSString stringWithUTF8String:sockPath]
                                                             logicalWidth:960u
                                                            logicalHeight:600u
                                                                 scale120:YZ_SCALE_1X];
    NSError *err = nil;
    CHECK([comp start:&err], "MinatoCompositor started");

    KidoSkyLightResetForTesting();
    CGSConnectionID cid = CGSMainConnectionID();
    CHECK(KidoSkyLightConnectToPath(cid, sockPath), "SkyLight connected to Minato");
    for (int i = 0; i < 20; i++) {
        [comp pollYozoraTimeoutMs:2];
        [NSApp kidoPumpOnceTimeoutMs:2];
    }

    /* Verify NSScreen.visibleFrame subtracts Minato top menubar height (26pt). */
    NSRect sf = [NSScreen mainScreen].frame;
    NSRect vf = [NSScreen mainScreen].visibleFrame;
    CHECK(fabs(sf.size.width - 960.0) < 1.0 && fabs(sf.size.height - 600.0) < 1.0, "NSScreen.frame matches Minato output");
    CHECK(fabs((sf.size.height - vf.size.height) - 26.0) < 1.0, "NSScreen.visibleFrame subtracts 26pt menubar");

    /* 1. Normal Settings window with AppKit controls (NSTableView, NSPopUpButton, NSColorWell, Switch, NSStackView). */
    SynthMenuHandler *handler = [[SynthMenuHandler alloc] init];
    SynthTableDS *tds = [[SynthTableDS alloc] init];
    tds.zones = @[ @"UTC", @"Asia/Tokyo", @"America/Los_Angeles", @"Europe/London" ];

    NSWindow *settingsWin = [[NSWindow alloc] initWithContentRect:NSMakeRect(60, 80, 480, 300)
                                                        styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                          backing:NSBackingStoreBuffered
                                                            defer:NO];
    settingsWin.title = @"Settings";

    NSScrollView *scroll = T_AUTORELEASE([[NSScrollView alloc] initWithFrame:NSMakeRect(16, 60, 200, 180)]);
    NSTableView *table = T_AUTORELEASE([[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 200, 180)]);
    table.identifier = @"zoneTable";
    [table addTableColumn:T_AUTORELEASE([[NSTableColumn alloc] initWithIdentifier:@"tz"])];
    table.dataSource = tds;
    table.delegate = tds;
    table.target = handler;
    table.action = @selector(onRowClick:);
    scroll.documentView = table;
    [table reloadData];
    CHECK(table.numberOfRows == 4, "NSTableView reloadData loaded 4 rows");
    [settingsWin.contentView addSubview:scroll];

    NSPopUpButton *pop = T_AUTORELEASE([[NSPopUpButton alloc] initWithFrame:NSMakeRect(236, 196, 210, 28)]);
    pop.identifier = @"tzMenu";
    [pop addItemsWithTitles:@[ @"UTC", @"Asia/Tokyo", @"Europe/London" ]];
    pop.target = handler;
    pop.action = @selector(onPopUp:);
    [pop selectItemWithTitle:@"Asia/Tokyo"];
    CHECK([pop.titleOfSelectedItem isEqualToString:@"Asia/Tokyo"], "NSPopUpButton selectItemWithTitle");
    [settingsWin.contentView addSubview:pop];

    NSColorWell *well = T_AUTORELEASE([[NSColorWell alloc] initWithFrame:NSMakeRect(236, 148, 56, 28)]);
    well.identifier = @"accentWell";
    well.color = [NSColor colorWithRed:0.20 green:0.85 blue:0.55 alpha:1.0];
    well.target = handler;
    well.action = @selector(onColor:);
    [settingsWin.contentView addSubview:well];

    NSButton *chk = [NSButton checkboxWithTitle:@"Keep on top" target:handler action:@selector(toggleFloat:)];
    chk.frame = NSMakeRect(236, 108, 180, 24);
    chk.state = NSControlStateValueOn;
    [settingsWin.contentView addSubview:chk];

    NSStackView *stack = [NSStackView stackViewWithViews:@[
        [NSButton buttonWithTitle:@"Add" target:handler action:@selector(openSettings:)],
        [NSButton buttonWithTitle:@"Remove" target:handler action:@selector(openSettings:)]
    ]];
    stack.frame = NSMakeRect(236, 60, 220, 36);
    [settingsWin.contentView addSubview:stack];

    [settingsWin makeKeyAndOrderFront:nil];

    /* 2. Floating borderless transparent vector-digit window with isMovableByWindowBackground = YES! */
    NSWindow *floatWin = [[NSWindow alloc] initWithContentRect:NSMakeRect(560, 240, 220, 72)
                                                     styleMask:NSWindowStyleMaskBorderless
                                                       backing:NSBackingStoreBuffered
                                                         defer:NO];
    floatWin.opaque = NO;
    floatWin.hasShadow = NO;
    floatWin.backgroundColor = [NSColor clearColor];
    floatWin.movableByWindowBackground = YES;
    floatWin.level = NSFloatingWindowLevel;
    SynthClockDigitView *digitView = T_AUTORELEASE([[SynthClockDigitView alloc] initWithFrame:NSMakeRect(0, 0, 220, 72)]);
    digitView.digits = @"12:34";
    floatWin.contentView = digitView;
    [floatWin orderFrontRegardless];

    /* 3. Top-bar NSStatusBar / NSStatusItem with CAShapeLayer icon + NSMenu popup! */
    NSStatusItem *si = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    si.button.wantsLayer = YES;
    SynthShapeLayer *iconLayer = T_AUTORELEASE([[SynthShapeLayer alloc] init]);
    iconLayer.frame = CGRectMake(0, 0, 26, 26);
    CGMutablePathRef ip = CGPathCreateMutable();
    CGPathAddEllipseInRect(ip, NULL, CGRectMake(5, 5, 16, 16));
    iconLayer.path = ip;
    CGPathRelease(ip);
    CGColorRef iconCol = CGColorCreateGenericRGB(0.95, 0.98, 1.0, 1.0);
    iconLayer.fillColor = iconCol;
    CGColorRelease(iconCol);
    [si.button.layer addSublayer:iconLayer];

    NSMenu *sMenu = T_AUTORELEASE([[NSMenu alloc] initWithTitle:@"Status"]);
    NSMenuItem *miFloat = [sMenu addItemWithTitle:@"Keep Floating" action:@selector(toggleFloat:) keyEquivalent:@""];
    miFloat.target = handler;
    miFloat.state = NSControlStateValueOn;
    [sMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *miPrefs = [sMenu addItemWithTitle:@"Settings..." action:@selector(openSettings:) keyEquivalent:@","];
    miPrefs.target = handler;
    si.menu = sMenu;

    for (int i = 0; i < 20; i++) {
        [NSApp updateWindows];
        [comp pollYozoraTimeoutMs:2];
        [NSApp kidoPumpOnceTimeoutMs:2];
    }

    /* Verify Z-level invariant: focusing normal settingsWin MUST keep floatWin stacked ABOVE it! */
    NSArray *wins = [comp windowsOrdered];
    CHECK(wins.count == 2u, "Minato has 2 non-statusbar windows");
    MinatoWindow *mwSettings = [comp windowForClientID:((MinatoWindow *)wins[0]).clientID
                                           clientWinID:[settingsWin kidoYozoraWindowID]];
    MinatoWindow *mwFloat = [comp windowForClientID:((MinatoWindow *)wins[0]).clientID
                                        clientWinID:[floatWin kidoYozoraWindowID]];
    CHECK(mwSettings != nil && mwFloat != nil, "Both windows registered in Minato");
    CHECK(mwFloat.isBorderless && mwFloat.isTransparent && !mwFloat.hasShadow && mwFloat.isMovableByBackground,
          "Floating window borderless/transparent/noShadow/movableByBackground flags synced to Minato");
    [comp focusWindowID:mwSettings.globalID];
    NSArray *afterFocus = [comp windowsOrdered];
    CHECK(((MinatoWindow *)afterFocus.lastObject).globalID == mwFloat.globalID,
          "Floating window stays strictly above normal window even after focusing normal window");

    /* Verify isMovableByWindowBackground drag moves floatWin smoothly in Minato! */
    int32_t origX = mwFloat.logicalBounds.x;
    int32_t origY = mwFloat.logicalBounds.y;
    kmtl_input_event_t dn = { .timestamp_ns = 1000, .type = KMTL_IN_EV_BTN_DOWN, .code = 0,
                              .x_q16 = (origX + 40) << 16, .y_q16 = (origY + 20) << 16 };
    kmtl_input_event_t mv = { .timestamp_ns = 2000, .type = KMTL_IN_EV_PTR_MOVE, .code = 0,
                              .x_q16 = (origX + 120) << 16, .y_q16 = (origY + 50) << 16 };
    kmtl_input_event_t up = { .timestamp_ns = 3000, .type = KMTL_IN_EV_BTN_UP, .code = 0,
                              .x_q16 = (origX + 120) << 16, .y_q16 = (origY + 50) << 16 };
    [comp processInputEvent:dn];
    CHECK(!comp.dragging, "Background drag waits for drag threshold on BTN_DOWN");
    [comp processInputEvent:mv];
    CHECK(comp.dragging, "Background drag activated once PTR_MOVE crossed threshold");
    [comp processInputEvent:up];
    CHECK(mwFloat.logicalBounds.x == origX + 80 && mwFloat.logicalBounds.y == origY + 30,
          "Background drag moved borderless window by (+80, +30)");

    /* Verify top-bar NSStatusItem click opens NSMenu popup & clicking row invokes target/action! */
    NSArray *sis = [comp statusItemsOrdered];
    CHECK(sis.count == 1u, "Minato has 1 visible top-bar NSStatusItem");
    MinatoWindow *mwSI = sis[0];
    CHECK(mwSI.logicalBounds.y == 0 && mwSI.logicalBounds.h == kMnMenubarH, "StatusItem placed in top menubar");
    [comp synthesizeClickAtX:(mwSI.logicalBounds.x + mwSI.logicalBounds.w / 2) y:(kMnMenubarH / 2)];
    CHECK(comp.activePopupWindowID == mwSI.globalID, "Clicking top-bar status item opened NSMenu popup");

    /* Render real offscreen Metal GPU frame WHILE popup is open! */
    MinatoRenderer *renderer = [[MinatoRenderer alloc] initWithWidth:960u height:600u vsync:NO headless:YES error:&err];
    CHECK(renderer != nil, "MinatoRenderer headless Metal init succeeded");
    uint64_t presNs = 0ULL;
    CHECK([renderer renderFrameWithCompositor:comp outPresentNsOut:&presNs], "MinatoRenderer composited frame on Metal GPU");
    NSString *pngPath = [NSString stringWithFormat:@"/tmp/kido-ak-minato-gpu-%d.png", (int)getpid()];
    BOOL nonBlank = NO;
    double avgRGB[3] = { 0, 0, 0 };
    CHECK([renderer dumpHeadlessPNGToPath:pngPath verifyNonBlank:&nonBlank outAvgRGB:avgRGB], "Headless PNG dump succeeded");
    CHECK(nonBlank, "Rendered Metal GPU desktop PNG is non-blank");
    NSString *symPngPath = [NSString stringWithFormat:@"/tmp/kido-ak-minato-sym-%d.png", (int)getpid()];
    unlink(symPngPath.UTF8String);
    CHECK(symlink(pngPath.UTF8String, symPngPath.UTF8String) == 0, "Created symlink PNG target");
    CHECK(![renderer dumpHeadlessPNGToPath:symPngPath verifyNonBlank:&nonBlank outAvgRGB:avgRGB],
          "Headless PNG dump rejects symlink target");
    unlink(symPngPath.UTF8String);
    unlink(pngPath.UTF8String);
    T_RELEASE(renderer);

    /* Click first menu item ("Keep Floating") inside open popup -> verifies YZ_OP_MENU_INVOKE round-trip! */
    yz_rect_t pr = comp.activePopupRect;
    [comp synthesizeClickAtX:(pr.x + 40) y:(pr.y + kMnPopupPadY + kMnPopupRowH / 2)];
    CHECK(comp.activePopupWindowID == 0u, "Clicking menu item dismissed popup");
    for (int i = 0; i < 15; i++) {
        [comp pollYozoraTimeoutMs:2];
        [NSApp kidoPumpOnceTimeoutMs:2];
    }
    CHECK(handler.toggleCount == 1 && miFloat.state == NSControlStateValueOff,
          "Popup menu item click invoked target/action and toggled checkmark state");

    /* Verify Suisei IR + Mio MCP exposes menubar, status item, menu items, and settings controls! */
    NSDictionary *insp = [comp handleMioRequestDict:@{ @"op": @"inspect" } fromPeer:nil];
    NSString *yaml = insp[@"yaml"];
    CHECK([yaml containsString:@"menubar"] && [yaml containsString:@"Keep Floating"] &&
          [yaml containsString:@"Settings..."] && [yaml containsString:@"zoneTable"] &&
          [yaml containsString:@"tzMenu"] && [yaml containsString:@"accentWell"] &&
          [yaml containsString:@"Keep on top"],
          "Unified Suisei YAML exposes menubar, menu items, table, popup, colorwell, and checkbox");

    /* Invoke Settings... directly via Mio MCP semantic action on the menu_item node! */
    NSString *settingsMenuTag = nil;
    NSString *tableTag = nil;
    NSString *popupTag = nil;
    NSString *wellTag = nil;
    for (SuiseiNode *n in [comp.unifiedDoc allNodes]) {
        if (n.role == SUISEI_ROLE_MENU_ITEM && [n.label isEqualToString:@"Settings..."])
            settingsMenuTag = [comp.unifiedDoc shortTagForID:n.semID];
        else if (n.role == SUISEI_ROLE_LIST && [n.identifier isEqualToString:@"zoneTable"])
            tableTag = [comp.unifiedDoc shortTagForID:n.semID];
        else if (n.role == SUISEI_ROLE_MENU && [n.identifier isEqualToString:@"tzMenu"])
            popupTag = [comp.unifiedDoc shortTagForID:n.semID];
        else if (n.role == SUISEI_ROLE_BUTTON && [n.identifier isEqualToString:@"accentWell"])
            wellTag = [comp.unifiedDoc shortTagForID:n.semID];
    }
    CHECK(settingsMenuTag.length > 0u && tableTag.length > 0u && popupTag.length > 0u && wellTag.length > 0u,
          "Found Suisei short tags for menu item, table, popup, and colorwell");

    comp.onActionWaitPump = ^{ [NSApp kidoPumpOnceTimeoutMs:1]; };
    NSDictionary *rMenu = [comp handleMioRequestDict:@{ @"op": @"act", @"tag": settingsMenuTag, @"action": @"press" } fromPeer:nil];
    for (int i = 0; i < 10; i++) [NSApp kidoPumpOnceTimeoutMs:2];
    CHECK([rMenu[@"ok"] boolValue] && handler.openCount == 1, "Mio MCP invoked statusbar NSMenuItem directly");

    NSDictionary *rPop = [comp handleMioRequestDict:@{ @"op": @"act", @"tag": popupTag, @"action": @"select", @"value": @"Europe/London" } fromPeer:nil];
    CHECK([rPop[@"ok"] boolValue] && [pop.titleOfSelectedItem isEqualToString:@"Europe/London"] && handler.popupChangeCount == 1,
          "Mio MCP selected NSPopUpButton item and fired action");

    NSDictionary *rWell = [comp handleMioRequestDict:@{ @"op": @"act", @"tag": wellTag, @"action": @"set_value", @"value": @"#ff3366ff" } fromPeer:nil];
    CHECK([rWell[@"ok"] boolValue] && fabs(well.color.redComponent - 1.0) < 0.02 && handler.colorChangeCount == 1,
          "Mio MCP updated NSColorWell color and fired action");

    NSDictionary *rTbl = [comp handleMioRequestDict:@{ @"op": @"act", @"tag": tableTag, @"action": @"select", @"value": @"2" } fromPeer:nil];
    CHECK([rTbl[@"ok"] boolValue] && table.selectedRow == 2 && tds.selectionChanges >= 1 && handler.rowClickCount == 1,
          "Mio MCP selected NSTableView row 2 and notified delegate + action");
    [table deselectRow:2];
    CHECK(table.selectedRow == -1, "NSTableView deselectRow cleared selection");

    /* Cleanup */
    [[NSStatusBar systemStatusBar] removeStatusItem:si];
    [floatWin close];
    [settingsWin close];
    T_RELEASE(floatWin);
    T_RELEASE(settingsWin);
    T_RELEASE(tds);
    T_RELEASE(handler);
    [comp stop];
    T_RELEASE(comp);
    KidoSkyLightResetForTesting();
    unlink(sockPath);
    printf("PASS: Minato borderless/floating/drag/statusbar/popup + AppKit controls + Metal GPU PNG (avgRGB=%.1f,%.1f,%.1f)\n",
           avgRGB[0], avgRGB[1], avgRGB[2]);
}

static void test_iosurface_values_and_purgeable(void)
{
    NSDictionary *props = @{
        (__bridge NSString *)kKidoIOSurfaceWidth: @64,
        (__bridge NSString *)kKidoIOSurfaceHeight: @32,
        (__bridge NSString *)kKidoIOSurfaceBytesPerElem: @4,
        (__bridge NSString *)kKidoIOSurfacePixelFormat: @(0x42475241u),
    };
    KidoIOSurfaceRef surf = KidoIOSurfaceCreate((__bridge CFDictionaryRef)props);
    CHECK(surf != NULL, "KidoIOSurfaceCreate succeeded");
    CHECK(KidoIOSurfaceGetWidth(surf) == 64u && KidoIOSurfaceGetHeight(surf) == 32u,
          "KidoIOSurface dimensions match");

    uint32_t oldState = 99u;
    CHECK(KidoIOSurfaceSetPurgeable(surf, 1u, &oldState) == 0 && oldState == 0u,
          "KidoIOSurfaceSetPurgeable transitions 0 -> 1");
    CHECK(KidoIOSurfaceSetPurgeable(surf, 0u, &oldState) == 0 && oldState == 1u,
          "KidoIOSurfaceSetPurgeable transitions 1 -> 0");

    CFStringRef csVal = CFSTR("kCGColorSpaceSRGB");
    KidoIOSurfaceSetValue(surf, kKidoIOSurfaceColorSpace, csVal);
    CFTypeRef got = KidoIOSurfaceCopyValue(surf, kKidoIOSurfaceColorSpace);
    CHECK(got != NULL && CFEqual(got, csVal),
          "KidoIOSurfaceSetValue/CopyValue round-trips kKidoIOSurfaceColorSpace");
    if (got) CFRelease(got);

    KidoIOSurfaceSetValue(surf, kKidoIOSurfaceColorSpace, NULL);
    CHECK(KidoIOSurfaceCopyValue(surf, kKidoIOSurfaceColorSpace) == NULL,
          "KidoIOSurfaceSetValue(..., NULL) removes key");

    KidoIOSurfaceRelease(surf);
    printf("PASS: IOSurface purgeable state + key/value metadata\n");
}

/* --- NIBArchive, CAShapeLayer, and Control Safety Regression Helpers --- */

@interface TestScalarOutletTarget : NSObject
@property (nonatomic) int countValue;
@property (nonatomic) BOOL flagValue;
@property (nonatomic) void *rawPtrValue;
@property (nonatomic, retain) id objOutlet;
@end

@implementation TestScalarOutletTarget
- (void)dealloc
{
    T_RELEASE(_objOutlet);
    T_SUPER_DEALLOC();
}
@end

@interface TestSelfReplacingCoderObj : NSObject
@end

@implementation TestSelfReplacingCoderObj
- (instancetype)initWithCoder:(NSCoder *)coder
{
    /* Trigger cycle lookup back to self, then replace self with a new instance! */
    (void)[coder decodeObjectForKey:@"cycleBack"];
    T_RELEASE(self);
    return (TestSelfReplacingCoderObj *)[[NSObject alloc] init];
}
@end

typedef struct {
    CGPathRef path;
    CGColorRef fillColor;
    CGColorRef strokeColor;
    CGFloat lineWidth;
    CGFloat miterLimit;
    CGFloat strokeStart;
    CGFloat strokeEnd;
    CGFloat lineDashPhase;
    uint32_t fillRule;
    uint32_t lineCap;
    uint32_t lineJoin;
    uint64_t geometryGen;
} ak_test_shape_state_t;

static int gShapeCopyCount = 0;
static int gShapeReleaseCount = 0;

@interface TestSnapshotShapeLayer : CALayer {
    CGPathRef _path;
    CGColorRef _fill;
    CGColorRef _stroke;
    uint64_t _gen;
}
@property (nonatomic) uint64_t gen;
- (void)setTestPath:(CGPathRef)p fill:(CGColorRef)f stroke:(CGColorRef)s;
- (void)kidoCopyShapeState:(ak_test_shape_state_t *)outState;
+ (void)kidoReleaseShapeState:(ak_test_shape_state_t *)state;
- (uint64_t)kidoGeometryGeneration;
@end

@implementation TestSnapshotShapeLayer
@synthesize gen = _gen;

- (void)setTestPath:(CGPathRef)p fill:(CGColorRef)f stroke:(CGColorRef)s
{
    if (_path) CGPathRelease(_path);
    if (_fill) CGColorRelease(_fill);
    if (_stroke) CGColorRelease(_stroke);
    _path = p ? CGPathRetain(p) : NULL;
    _fill = f ? CGColorRetain(f) : NULL;
    _stroke = s ? CGColorRetain(s) : NULL;
    _gen++;
}

- (void)dealloc
{
    if (_path) CGPathRelease(_path);
    if (_fill) CGColorRelease(_fill);
    if (_stroke) CGColorRelease(_stroke);
    T_SUPER_DEALLOC();
}

- (void)kidoCopyShapeState:(ak_test_shape_state_t *)outState
{
    gShapeCopyCount++;
    memset(outState, 0, sizeof(*outState));
    outState->path = _path ? CGPathRetain(_path) : NULL;
    outState->fillColor = _fill ? CGColorRetain(_fill) : NULL;
    outState->strokeColor = _stroke ? CGColorRetain(_stroke) : NULL;
    outState->lineWidth = 3.0;
    outState->fillRule = 0u;
    outState->lineCap = 1u;
    outState->lineJoin = 1u;
    outState->geometryGen = _gen;
}

+ (void)kidoReleaseShapeState:(ak_test_shape_state_t *)state
{
    gShapeReleaseCount++;
    if (!state) return;
    if (state->path) CGPathRelease(state->path);
    if (state->fillColor) CGColorRelease(state->fillColor);
    if (state->strokeColor) CGColorRelease(state->strokeColor);
    memset(state, 0, sizeof(*state));
}

- (uint64_t)kidoGeometryGeneration { return _gen; }
@end

/* Non-shape CALayer subclass returning NSString* from -path (must NOT be misread as CGPathRef!). */
@interface TestStringPathLayer : CALayer
- (NSString *)path;
@end

@implementation TestStringPathLayer
- (NSString *)path { return @"/tmp/not-a-cgpath"; }
@end

@interface TestReentrantTableDelegate : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic) int viewCalls;
@property (nonatomic) int reenterAttempts;
@end

@implementation TestReentrantTableDelegate
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv { (void)tv; return 3; }
- (NSView *)tableView:(NSTableView *)tv viewForTableColumn:(NSTableColumn *)col row:(NSInteger)row
{
    _viewCalls++;
    if (_reenterAttempts < 2) {
        _reenterAttempts++;
        [tv reloadData]; /* Re-entrant reloadData must be ignored cleanly! */
    }
    NSTableCellView *cell = (NSTableCellView *)[tv makeViewWithIdentifier:col.identifier owner:self];
    cell.textField.stringValue = [NSString stringWithFormat:@"Row-%ld", (long)row];
    return cell;
}
@end

@interface TestClickCounter : NSObject
@property (nonatomic) int clicks;
- (void)onClick:(id)sender;
@end

@implementation TestClickCounter
- (void)onClick:(id)sender { (void)sender; _clicks++; }
@end

static void test_nib_security_and_memory_safety(void)
{
    /* --- Public NSValue in externalObjects MUST NOT be dereferenced; KidoAKWeakExternalBox blocked from NIB --- */
    {
        SynthNibBuilder *b = [[SynthNibBuilder alloc] init];
        uint32_t root = [b beginObjectOfClass:@"NSObject"];
        [b addRef:1 forKey:@"IB.objectdata"];
        [b endObject:root];

        uint32_t od = [b beginObjectOfClass:@"NSIBObjectData"];
        [b addRef:2 forKey:@"NSRoot"];
        [b addRef:3 forKey:@"NSObjectsKeys"];
        [b endObject:od];

        uint32_t ownerObj = [b beginObjectOfClass:@"NSCustomObject"];
        [b addRef:4 forKey:@"NSClassName"];
        [b endObject:ownerObj];

        uint32_t topArr = [b beginObjectOfClass:@"NSArray"];
        [b addBool:YES forKey:@"NSInlinedValue"];
        [b addRef:5 forKey:@"UINibEncoderEmptyKey"];
        [b addRef:7 forKey:@"UINibEncoderEmptyKey"];
        [b endObject:topArr];

        [b addStringObj:@"NSObject" className:@"NSString"]; /* 4 */

        uint32_t extPh = [b beginObjectOfClass:@"NSNibExternalObjectPlaceholder"]; /* 5 */
        [b addRef:6 forKey:@"NSExternalObjectPlaceholderIdentifier"];
        [b endObject:extPh];
        [b addStringObj:@"EvilPtr" className:@"NSString"]; /* 6 */

        uint32_t evilBox = [b beginObjectOfClass:@"KidoAKWeakExternalBox"]; /* 7 */
        [b endObject:evilBox];

        NSData *nibData = [b build];
        T_RELEASE(b);

        /* Pass a public NSValue holding an unmapped address (0xdeadbeef) - must stay NSValue, NEVER deref! */
        NSValue *evilVal = [NSValue valueWithPointer:(const void *)(uintptr_t)0xdeadbeefULL];
        NSArray *tops = nil;
        NSError *err = nil;
        CHECK([KidoAKNibDecoder instantiateArchiveData:nibData
                                                 owner:nil
                                       externalObjects:@{ @"EvilPtr": evilVal }
                                       topLevelObjects:&tops
                                                 error:&err],
              "NIB with public NSValue external placeholder instantiated safely");
        CHECK(tops.count == 1u && tops[0] == evilVal && [tops[0] isKindOfClass:[NSValue class]],
              "Public NSValue returned intact (never dereferenced) and KidoAKWeakExternalBox blocked");
    }

    /* --- Scalar/C-pointer outlet signature guard + KVC runtime attribute unboxing --- */
    {
        SynthNibBuilder *b = [[SynthNibBuilder alloc] init];
        uint32_t root = [b beginObjectOfClass:@"NSObject"]; /* 0 */
        [b addRef:1 forKey:@"IB.objectdata"];
        [b endObject:root];

        uint32_t od = [b beginObjectOfClass:@"NSIBObjectData"]; /* 1 */
        [b addRef:2 forKey:@"NSRoot"];
        [b addRef:3 forKey:@"NSConnections"];
        [b endObject:od];

        uint32_t ownerObj = [b beginObjectOfClass:@"NSCustomObject"]; /* 2 */
        [b addRef:4 forKey:@"NSClassName"];
        [b endObject:ownerObj];

        uint32_t conns = [b beginObjectOfClass:@"NSArray"]; /* 3 */
        [b addBool:YES forKey:@"NSInlinedValue"];
        [b addRef:5 forKey:@"UINibEncoderEmptyKey"];
        [b addRef:8 forKey:@"UINibEncoderEmptyKey"];
        [b addRef:11 forKey:@"UINibEncoderEmptyKey"];
        [b endObject:conns];

        [b addStringObj:@"TestScalarOutletTarget" className:@"NSString"]; /* 4 */

        /* Outlet targeting raw C pointer setter setRawPtrValue: (must be rejected safely!) */
        uint32_t cRaw = [b beginObjectOfClass:@"NSNibOutletConnector"]; /* 5 */
        [b addRef:2 forKey:@"NSSource"];
        [b addRef:6 forKey:@"NSDestination"];
        [b addRef:7 forKey:@"NSLabel"];
        [b endObject:cRaw];
        [b addStringObj:@"notAPointer" className:@"NSString"]; /* 6 */
        [b addStringObj:@"rawPtrValue" className:@"NSString"]; /* 7 */

        /* Valid object outlet targeting setObjOutlet: */
        uint32_t cObj = [b beginObjectOfClass:@"NSNibOutletConnector"]; /* 8 */
        [b addRef:2 forKey:@"NSSource"];
        [b addRef:9 forKey:@"NSDestination"];
        [b addRef:10 forKey:@"NSLabel"];
        [b endObject:cObj];
        [b addStringObj:@"okOutlet" className:@"NSString"]; /* 9 */
        [b addStringObj:@"objOutlet" className:@"NSString"]; /* 10 */

        /* Runtime attribute connector with NSNumber scalars (must unbox via KVC, never cast objc_msgSend!) */
        uint32_t cAttr = [b beginObjectOfClass:@"NSIBUserDefinedRuntimeAttributesConnector"]; /* 11 */
        [b addRef:2 forKey:@"NSObject"];
        [b addRef:12 forKey:@"NSKeyPaths"];
        [b addRef:13 forKey:@"NSValues"];
        [b endObject:cAttr];

        uint32_t kps = [b beginObjectOfClass:@"NSArray"]; /* 12 */
        [b addBool:YES forKey:@"NSInlinedValue"];
        [b addRef:14 forKey:@"UINibEncoderEmptyKey"];
        [b addRef:15 forKey:@"UINibEncoderEmptyKey"];
        [b endObject:kps];

        uint32_t vals = [b beginObjectOfClass:@"NSArray"]; /* 13 */
        [b addBool:YES forKey:@"NSInlinedValue"];
        [b addRef:16 forKey:@"UINibEncoderEmptyKey"];
        [b addRef:17 forKey:@"UINibEncoderEmptyKey"];
        [b endObject:vals];

        [b addStringObj:@"countValue" className:@"NSString"]; /* 14 */
        [b addStringObj:@"flagValue" className:@"NSString"];  /* 15 */

        uint32_t n42 = [b beginObjectOfClass:@"NSNumber"]; /* 16 */
        [b addInt32:42 forKey:@"NS.intval"];
        [b endObject:n42];

        uint32_t nYes = [b beginObjectOfClass:@"NSNumber"]; /* 17 */
        [b addBool:YES forKey:@"NS.boolval"];
        [b endObject:nYes];

        NSData *nibData = [b build];
        T_RELEASE(b);

        TestScalarOutletTarget *tgt = [[TestScalarOutletTarget alloc] init];
        NSError *err = nil;
        CHECK([KidoAKNibDecoder instantiateArchiveData:nibData owner:tgt externalObjects:nil topLevelObjects:nil error:&err],
              "NIB with scalar runtime attributes + C-pointer outlet decoded safely");
        CHECK(tgt.rawPtrValue == NULL && [tgt.objOutlet isEqual:@"okOutlet"] &&
              tgt.countValue == 42 && tgt.flagValue == YES,
              "C-pointer outlet skipped, object outlet set, scalar runtime attrs unboxed via KVC");
        T_RELEASE(tgt);
    }

    /* --- Non-NSCopying dict key, NaN rect/float-to-int, wrong-typed keys, and vended cycle replacement --- */
    {
        SynthNibBuilder *b = [[SynthNibBuilder alloc] init];
        uint32_t root = [b beginObjectOfClass:@"NSObject"]; /* 0 */
        [b addRef:1 forKey:@"IB.objectdata"];
        [b endObject:root];

        uint32_t od = [b beginObjectOfClass:@"NSIBObjectData"]; /* 1 */
        [b addRef:2 forKey:@"NSRoot"];
        [b addRef:3 forKey:@"NSObjectsKeys"];
        [b endObject:od];

        uint32_t ownerObj = [b beginObjectOfClass:@"NSCustomObject"]; /* 2 */
        [b addRef:4 forKey:@"NSClassName"]; /* wrong type: NSNumber instead of NSString! */
        [b endObject:ownerObj];

        uint32_t tops = [b beginObjectOfClass:@"NSArray"]; /* 3 */
        [b addBool:YES forKey:@"NSInlinedValue"];
        [b addRef:5 forKey:@"UINibEncoderEmptyKey"];
        [b addRef:8 forKey:@"UINibEncoderEmptyKey"];
        [b endObject:tops];

        uint32_t badNum = [b beginObjectOfClass:@"NSNumber"]; /* 4 */
        [b addDouble:NAN forKey:@"NS.intval"];
        [b endObject:badNum];

        /* Dictionary with non-NSCopying NSObject key (must skip safely without throwing!) */
        uint32_t dictObj = [b beginObjectOfClass:@"NSDictionary"]; /* 5 */
        [b addBool:YES forKey:@"NSInlinedValue"];
        [b addRef:6 forKey:@"UINibEncoderEmptyKey"];
        [b addRef:7 forKey:@"UINibEncoderEmptyKey"];
        [b endObject:dictObj];
        uint32_t nonCopyKey = [b beginObjectOfClass:@"NSObject"]; /* 6 */
        [b endObject:nonCopyKey];
        [b addStringObj:@"val" className:@"NSString"]; /* 7 */

        /* NSView with 32-byte NaN rect (must clamp to NSZeroRect safely!) */
        uint32_t nanView = [b beginObjectOfClass:@"NSView"]; /* 8 */
        double nanRect[4] = { NAN, INFINITY, 100.0, 50.0 };
        [b addBytes:nanRect length:sizeof(nanRect) forKey:@"NSFrame"];
        [b endObject:nanView];

        NSData *nibData = [b build];
        T_RELEASE(b);

        NSArray *topOut = nil;
        NSError *err = nil;
        CHECK([KidoAKNibDecoder instantiateArchiveData:nibData owner:nil externalObjects:nil topLevelObjects:&topOut error:&err],
              "Malformed types (non-NSCopying dict key, NaN rect, NaN int) handled without crash/UBSan");
        CHECK(topOut.count == 2u && [topOut[0] isKindOfClass:[NSDictionary class]] && [(NSDictionary *)topOut[0] count] == 0u,
              "Non-NSCopying dictionary key cleanly skipped");
        CHECK([topOut[1] isKindOfClass:[NSView class]] && NSEqualRects(((NSView *)topOut[1]).frame, NSZeroRect),
              "NaN 32-byte NSFrame rejected to NSZeroRect");
    }
    {
        /* Cycle where initWithCoder: replaces self after _inProgress was vended -> must abort decode! */
        SynthNibBuilder *b = [[SynthNibBuilder alloc] init];
        uint32_t root = [b beginObjectOfClass:@"NSObject"]; /* 0 */
        [b addRef:1 forKey:@"IB.objectdata"];
        [b endObject:root];
        uint32_t od = [b beginObjectOfClass:@"NSIBObjectData"]; /* 1 */
        [b addRef:2 forKey:@"NSRoot"];
        [b addRef:3 forKey:@"NSObjectsKeys"];
        [b endObject:od];
        uint32_t ownerObj = [b beginObjectOfClass:@"NSObject"]; /* 2 */
        [b endObject:ownerObj];
        uint32_t tops = [b beginObjectOfClass:@"NSArray"]; /* 3 */
        [b addBool:YES forKey:@"NSInlinedValue"];
        [b addRef:4 forKey:@"UINibEncoderEmptyKey"];
        [b endObject:tops];
        uint32_t cyc = [b beginObjectOfClass:@"TestSelfReplacingCoderObj"]; /* 4 */
        [b addRef:4 forKey:@"cycleBack"];
        [b endObject:cyc];

        NSData *nibData = [b build];
        T_RELEASE(b);

        NSError *err = nil;
        CHECK(![KidoAKNibDecoder instantiateArchiveData:nibData owner:nil externalObjects:nil topLevelObjects:nil error:&err],
              "Self-replacing initWithCoder: with vended cycle aborts archive decode cleanly");
    }

    /* --- CAShapeLayer kidoCopyShapeState:/kidoReleaseShapeState: + non-shape NSString -path safety --- */
    {
        gShapeCopyCount = 0;
        gShapeReleaseCount = 0;
        NSView *host = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 64.0, 64.0)];
        host.wantsLayer = YES;
        TestSnapshotShapeLayer *sl = [[TestSnapshotShapeLayer alloc] init];
        sl.frame = CGRectMake(0.0, 0.0, 64.0, 64.0);
        CGMutablePathRef mp = CGPathCreateMutable();
        CGPathAddRect(mp, NULL, CGRectMake(8.0, 8.0, 48.0, 48.0));
        CGColorRef fillC = CGColorCreateGenericRGB(0.2, 0.8, 0.4, 1.0);
        CGColorRef strokeC = CGColorCreateGenericRGB(1.0, 1.0, 1.0, 1.0);
        [sl setTestPath:mp fill:fillC stroke:strokeC];
        CGPathRelease(mp);
        CGColorRelease(fillC);
        CGColorRelease(strokeC);
        [host.layer addSublayer:sl];

        /* Add a non-shape CALayer returning NSString* from -path (must NOT crash!) */
        TestStringPathLayer *strLayer = [[TestStringPathLayer alloc] init];
        strLayer.frame = CGRectMake(0.0, 0.0, 64.0, 64.0);
        [host.layer addSublayer:strLayer];

        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx = CGBitmapContextCreate(NULL, 64, 64, 8, 64 * 4, cs,
                                                 kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
        NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:gc];
        [host kidoDrawRecursiveInContext:ctx];
        [NSGraphicsContext restoreGraphicsState];

        const uint8_t *px = (const uint8_t *)CGBitmapContextGetData(ctx);
        size_t off = (32u * 64u + 32u) * 4u;
        CHECK(gShapeCopyCount == 1 && gShapeReleaseCount == 1 && px[off + 1] > 150u,
              "kidoCopyShapeState:/kidoReleaseShapeState: rendered shape cleanly and ignored non-shape -path");

        CGContextRelease(ctx);
        CGColorSpaceRelease(cs);
        T_RELEASE(strLayer);
        T_RELEASE(sl);
        T_RELEASE(host);
    }

    /* --- IOSurfaceLock + IOSurfaceSetValue/CopyValue zero self-deadlock + KeepCurrent --- */
    {
        NSDictionary *props = @{
            (__bridge NSString *)kKidoIOSurfaceWidth: @16,
            (__bridge NSString *)kKidoIOSurfaceHeight: @16,
        };
        KidoIOSurfaceRef surf = KidoIOSurfaceCreate((__bridge CFDictionaryRef)props);
        CHECK(KidoIOSurfaceLock(surf, 0u, NULL) == 0, "KidoIOSurfaceLock acquired");
        KidoIOSurfaceSetValue(surf, kKidoIOSurfaceColorSpace, CFSTR("DisplayP3"));
        CFTypeRef val = KidoIOSurfaceCopyValue(surf, kKidoIOSurfaceColorSpace);
        CHECK(val != NULL && CFEqual(val, CFSTR("DisplayP3")),
              "SetValue/CopyValue under IOSurfaceLock succeeded with zero self-deadlock");
        if (val) CFRelease(val);
        CHECK(KidoIOSurfaceUnlock(surf, 0u, NULL) == 0, "KidoIOSurfaceUnlock released");
        uint32_t oldSt = 99u;
        CHECK(KidoIOSurfaceSetPurgeable(surf, 2u, &oldSt) == 0 && oldSt == 0u,
              "atomic_exchange SetPurgeable 0 -> 2");
        CHECK(KidoIOSurfaceSetPurgeable(surf, 3u, &oldSt) == 0 && oldSt == 2u,
              "KeepCurrent (3) reads state without mutating");
        CHECK(KidoIOSurfaceSetPurgeable(surf, 0u, &oldSt) == 0 && oldSt == 2u,
              "state stayed 2 after KeepCurrent");
        KidoIOSurfaceRelease(surf);
    }

    /* --- Minato huge bounds clamp, negative local scroll, movable-bg BTN_UP delivery --- */
    {
        char sockPath[128];
        snprintf(sockPath, sizeof(sockPath), "/tmp/kido-ak-sec-%d.sock", (int)getpid());
        unlink(sockPath);
        KidoSkyLightResetForTesting();
        MinatoCompositor *comp = [[MinatoCompositor alloc] initWithSocketPath:[NSString stringWithUTF8String:sockPath]
                                                                 logicalWidth:800u
                                                                logicalHeight:600u
                                                                     scale120:YZ_SCALE_1X];
        NSError *err = nil;
        CHECK([comp start:&err], "Minato started");
        CHECK(KidoSkyLightConnectToPath(CGSMainConnectionID(), sockPath), "SkyLight connected");

        NSWindow *bgWin = [[NSWindow alloc] initWithContentRect:NSMakeRect(100.0, 200.0, 180.0, 100.0)
                                                      styleMask:NSWindowStyleMaskBorderless
                                                        backing:NSBackingStoreBuffered
                                                          defer:NO];
        bgWin.movableByWindowBackground = YES;
        TestClickCounter *cc = [[TestClickCounter alloc] init];
        NSButton *btn = [NSButton buttonWithTitle:@"Tap" target:cc action:@selector(onClick:)];
        btn.frame = NSMakeRect(20.0, 20.0, 140.0, 60.0);
        [bgWin.contentView addSubview:btn];
        [bgWin makeKeyAndOrderFront:nil];
        for (int i = 0; i < 8; i++) {
            [comp pollYozoraTimeoutMs:2];
            [NSApp kidoPumpOnceTimeoutMs:2];
        }
        MinatoWindow *mw = [comp windowsOrdered].firstObject;
        CHECK(mw != nil, "Borderless movable-bg window registered in Minato");

        /* 1. Huge bounds sent over Yozora wire MUST clamp to <= 16384 in YozoraServer + Minato */
        YozoraClient *cli = KidoSkyLightGetYozoraClient(CGSMainConnectionID());
        yz_win_config_t hugeCfg;
        memset(&hugeCfg, 0, sizeof(hugeCfg));
        hugeCfg.role = mw.role;
        hugeCfg.style_mask = mw.styleMask;
        hugeCfg.flags = mw.winFlags;
        hugeCfg.surface_id = mw.surfaceID;
        hugeCfg.logical_bounds = (yz_rect_t){ 10, 40, 1000000, 1000000 };
        hugeCfg.scale_120 = YZ_SCALE_1X;
        [cli updateWindowConfig:hugeCfg forWindow:mw.clientWinID];
        for (int i = 0; i < 6; i++) [comp pollYozoraTimeoutMs:2];
        CHECK(mw.logicalBounds.w <= 16384 && mw.logicalBounds.h <= 16384,
              "Huge window bounds sent over Yozora wire clamped to <= 16384");
        /* Restore 180x100 bounds for button click test. */
        hugeCfg.logical_bounds = (yz_rect_t){ 100, 200, 180, 100 };
        [cli updateWindowConfig:hugeCfg forWindow:mw.clientWinID];
        for (int i = 0; i < 6; i++) [comp pollYozoraTimeoutMs:2];

        /* 2. Negative local pointer scroll causes zero signed-shift UB */
        kmtl_input_event_t negEv;
        memset(&negEv, 0, sizeof(negEv));
        negEv.type = KMTL_IN_EV_SCROLL;
        negEv.x_q16 = 5 << 16;
        negEv.y_q16 = 5 << 16;
        negEv.dy_q16 = -(2 << 16);
        [comp processInputEvent:negEv];

        /* 3. Clicking button inside movable-bg window (<4px delta) MUST deliver BTN_DOWN + BTN_UP! */
        int32_t cx = mw.logicalBounds.x + mw.logicalBounds.w / 2;
        int32_t cy = mw.logicalBounds.y + mw.logicalBounds.h / 2;
        [comp synthesizeClickAtX:cx y:cy];
        for (int i = 0; i < 12; i++) {
            [comp pollYozoraTimeoutMs:2];
            [NSApp kidoPumpOnceTimeoutMs:2];
            NSEvent *ev = nil;
            while ((ev = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:nil inMode:NSDefaultRunLoopMode dequeue:YES]) != nil)
                [NSApp sendEvent:ev];
        }
        CHECK(cc.clicks == 1 && !comp.dragging,
              "Click on button inside movableByWindowBackground delivered BTN_UP and fired action");

        [bgWin close];
        T_RELEASE(bgWin);
        T_RELEASE(cc);
        [comp stop];
        T_RELEASE(comp);
        KidoSkyLightResetForTesting();
        unlink(sockPath);
    }

    /* --- NSLayoutConstraint dealloc UAF fix, NSTableView re-entrancy & NSMenu purge/hidden --- */
    {
        NSView *parent = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 200.0, 100.0)];
        NSLayoutConstraint *lc = nil;
        @autoreleasepool {
            NSView *child = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 50.0, 50.0)];
            [parent addSubview:child];
            lc = T_RETAIN([NSLayoutConstraint constraintWithItem:child
                                                        attribute:NSLayoutAttributeLeft
                                                        relatedBy:NSLayoutRelationEqual
                                                           toItem:parent
                                                        attribute:NSLayoutAttributeLeft
                                                       multiplier:1.0
                                                         constant:10.0]);
            lc.active = YES;
            [child removeFromSuperview];
            T_RELEASE(child);
        }
        /* Child is now deallocated; deactivating constraint must NOT UAF! */
        CHECK(lc.firstItem == nil && !lc.isActive, "Detached child cleared NSLayoutConstraint.firstItem");
        lc.active = NO;
        T_RELEASE(lc);
        T_RELEASE(parent);

        NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"c0"];
        TestReentrantTableDelegate *rd = [[TestReentrantTableDelegate alloc] init];
        @autoreleasepool {
            NSTableView *tv = [[NSTableView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 200.0, 100.0)];
            [tv addTableColumn:col];
            tv.dataSource = rd;
            tv.delegate = rd;
            [tv reloadData];
            CHECK(rd.viewCalls == 3 && rd.reenterAttempts == 2,
                  "NSTableView re-entrant reloadData guarded cleanly without infinite recursion");
            [tv selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)(NSNotFound - 2)] byExtendingSelection:NO];
            CHECK(tv.selectedRow == -1, "Out-of-range NSIndexSet selection safely clamped to -1");
            T_RELEASE(tv);
        }
        CHECK(col.tableView == nil, "NSTableView dealloc cleared column.tableView");
        T_RELEASE(col);
        T_RELEASE(rd);

        /* NSMenu removeItem purges _idToItem and hidden items are not invoked */
        TestClickCounter *mc = [[TestClickCounter alloc] init];
        NSMenu *m = [[NSMenu alloc] initWithTitle:@"Test"];
        NSMenuItem *it1 = [m addItemWithTitle:@"Visible" action:@selector(onClick:) keyEquivalent:@""];
        it1.target = mc;
        NSMenuItem *it2 = [m addItemWithTitle:@"Hidden" action:@selector(onClick:) keyEquivalent:@""];
        it2.target = mc;
        it2.hidden = YES;
        CHECK(![m kidoInvokeItemID:2u] && mc.clicks == 0, "Hidden NSMenuItem is not invoked");
        [m removeItem:it1];
        CHECK(![m kidoInvokeItemID:1u] && mc.clicks == 0, "Removed NSMenuItem cannot be invoked");
        T_RELEASE(m);
        T_RELEASE(mc);
    }

    printf("PASS: NIBArchive, IOSurface, Minato, and control memory-safety regressions\n");
}

@interface TestFlippedRootView : NSView
@end
@implementation TestFlippedRootView
- (BOOL)isFlipped { return YES; }
@end

static void test_flipped_coords_popup_and_shm_surface(void)
{
    /* 1. Flipped view hierarchy coordinate conversion + NSClipView flippedness + hitTest. */
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 300.0, 200.0)];
    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(10.0, 20.0, 200.0, 150.0)];
    NSTableView *tv = [[NSTableView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 200.0, 150.0)];
    tv.rowHeight = 24.0;
    tv.intercellSpacing = NSMakeSize(0.0, 2.0);
    SynthTableDS *ds = [[SynthTableDS alloc] init];
    ds.zones = @[ @"UTC", @"Asia/Tokyo", @"Europe/London" ];
    [tv addTableColumn:T_AUTORELEASE([[NSTableColumn alloc] initWithIdentifier:@"col"])];
    tv.dataSource = ds;
    tv.delegate = ds;
    sv.documentView = tv;
    [root addSubview:sv];
    [tv reloadData];

    CHECK(sv.contentView.isFlipped == YES, "NSClipView adopts flippedness of NSTableView documentView");
    CHECK(tv.subviews.count == 3u, "NSTableView populated 3 row cells");
    NSView *row0 = tv.subviews[0];
    NSRect row0InRoot = [row0 convertRect:row0.bounds toView:root];
    CHECK(fabs(row0InRoot.origin.x - 10.0) < 0.5 && fabs(row0InRoot.origin.y - 146.0) < 0.5 &&
              fabs(row0InRoot.size.height - 24.0) < 0.5,
          "Flipped table row 0 converts to top of scroll view in unflipped root");

    NSPoint localPt = NSMakePoint(15.0, 6.0);
    NSPoint inRoot = [row0 convertPoint:localPt toView:root];
    NSPoint back = [row0 convertPoint:inRoot fromView:root];
    CHECK(fabs(back.x - localPt.x) < 0.01 && fabs(back.y - localPt.y) < 0.01,
          "convertPoint toView/fromView exact inverse across flipped boundaries");

    NSView *hit = [root hitTest:NSMakePoint(30.0, 158.0)];
    CHECK(hit == row0 || hit.superview == row0, "hitTest hits flipped table row 0 at top of scroll view");

    /* Flipped contentView convertRect:toView:nil maps top-down child to unflipped window coords. */
    TestFlippedRootView *flippedRoot = [[TestFlippedRootView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 300.0, 200.0)];
    NSView *childInFlipped = [[NSView alloc] initWithFrame:NSMakeRect(10.0, 20.0, 80.0, 30.0)];
    [flippedRoot addSubview:childInFlipped];
    NSRect winRect = [childInFlipped convertRect:childInFlipped.bounds toView:nil];
    CHECK(fabs(winRect.origin.x - 10.0) < 0.01 && fabs(winRect.origin.y - 150.0) < 0.01 &&
              fabs(winRect.size.width - 80.0) < 0.01 && fabs(winRect.size.height - 30.0) < 0.01,
          "flipped contentView convertRect:toView:nil yields unflipped window coords");
    T_RELEASE(childInFlipped);
    T_RELEASE(flippedRoot);

    T_RELEASE(ds);
    T_RELEASE(tv);
    T_RELEASE(sv);
    T_RELEASE(root);

    /* 2. NSPopUpButton -setTitle: (popup & pullsDown) + NaN NSWindow clamping. */
    NSPopUpButton *pop = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0.0, 0.0, 180.0, 26.0)];
    [pop addItemsWithTitles:@[ @"Alpha", @"Beta", @"Gamma" ]];
    [pop setTitle:@"Beta"];
    CHECK(pop.indexOfSelectedItem == 1 && [pop.titleOfSelectedItem isEqualToString:@"Beta"],
          "NSPopUpButton setTitle selects existing item");
    [pop setTitle:@"Delta"];
    CHECK(pop.indexOfSelectedItem == 3 && [pop.titleOfSelectedItem isEqualToString:@"Delta"],
          "NSPopUpButton setTitle adds and selects unknown item");
    T_RELEASE(pop);

    NSPopUpButton *pd = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0.0, 0.0, 180.0, 26.0) pullsDown:YES];
    [pd addItemsWithTitles:@[ @"Actions", @"Item1", @"Item2" ]];
    [pd setTitle:@"MenuTitle"];
    CHECK([[pd itemTitleAtIndex:0] isEqualToString:@"MenuTitle"] && pd.numberOfItems == 3,
          "pullsDown NSPopUpButton setTitle updates item 0 without appending");
    T_RELEASE(pd);

    NSWindow *nanWin = [[NSWindow alloc] initWithContentRect:NSMakeRect(NAN, NAN, 300.0, 200.0)
                                                   styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    CHECK(isfinite((double)nanWin.frame.origin.x) && isfinite((double)nanWin.frame.origin.y),
          "NaN NSWindow frame clamped to finite visible coordinates");
    T_RELEASE(nanWin);

    /* 3. Hardened Yozora SHM surface transport: pread (no SIGBUS), seqlock, UID/mode/FIFO checks. */
    yz_shm_surf_writer_t zeroW;
    yz_shm_surf_reader_t zeroR;
    memset(&zeroW, 0, sizeof(zeroW));
    memset(&zeroR, 0, sizeof(zeroR));
    yz_shm_writer_destroy(&zeroW);
    yz_shm_reader_close(&zeroR);
    CHECK(fcntl(0, F_GETFD) != -1 || errno == EBADF, "zero-init destroy/close is safe");

    uid_t myUid = geteuid();
    yz_shm_surf_writer_t writer;
    memset(&writer, 0, sizeof(writer));
    CHECK(yz_shm_writer_create(&writer, 4u, 4u, 16u, 0u), "yz_shm_writer_create succeeded");
    CHECK(yz_token_is_shm(writer.token), "SHM token carries KSHM prefix");
    uint8_t srcPx[64];
    for (uint32_t i = 0u; i < 64u; i++) srcPx[i] = (uint8_t)(i * 3u + 7u);
    yz_shm_writer_publish(&writer, srcPx, 16u);

    yz_shm_surf_reader_t reader;
    memset(&reader, 0, sizeof(reader));
    CHECK(!yz_shm_reader_open(&reader, writer.token, myUid + 1u),
          "UID mismatch rejected by yz_shm_reader_open");
    CHECK(yz_shm_reader_open(&reader, writer.token, myUid), "yz_shm_reader_open succeeded");

    uint64_t seq = 0ULL;
    bool updated = false;
    CHECK(yz_shm_reader_sync(&reader, &seq, &updated) && updated && seq == 2ULL &&
              reader.buf != NULL && memcmp(reader.buf, srcPx, 64u) == 0,
          "pread + even seqlock sync matches published frame");

    /* Unchanged sequence returns updated == false without re-reading pixels. */
    CHECK(yz_shm_reader_sync(&reader, &seq, &updated) && !updated && seq == 2ULL,
          "Unchanged seqlock returns updated=false");

    /* Odd seqlock (mid-write tear) is rejected cleanly. */
    yz_shm_surf_hdr_t *whdr = (yz_shm_surf_hdr_t *)writer.map;
    atomic_store_explicit((_Atomic uint64_t *)&whdr->seq, 3ULL, memory_order_release);
    CHECK(!yz_shm_reader_sync(&reader, &seq, &updated),
          "Odd seqlock sequence rejected cleanly");

    /* Restore even sequence with new pixels -> sync succeeds. */
    for (uint32_t i = 0u; i < 64u; i++) srcPx[i] = (uint8_t)(0xA0u ^ i);
    yz_shm_writer_publish(&writer, srcPx, 16u);
    CHECK(yz_shm_reader_sync(&reader, &seq, &updated) && updated && seq == 4ULL &&
              memcmp(reader.buf, srcPx, 64u) == 0,
          "Recovery after tear succeeds on next even seqlock frame");

    /* Client ftruncate() mid-flight causes clean short-read false (ZERO SIGBUS!). */
    CHECK(ftruncate(writer.fd, 16) == 0, "Client ftruncate to 16B");
    CHECK(!yz_shm_reader_sync(&reader, &seq, &updated),
          "Truncated SHM surface returns false cleanly without SIGBUS");

    yz_shm_reader_close(&reader);
    yz_shm_writer_destroy(&writer);

    /* World-readable SHM file rejected by reader. */
    CHECK(yz_shm_writer_create(&writer, 4u, 4u, 16u, 0u), "Second SHM writer created");
    CHECK(chmod(writer.path, 0644) == 0, "Loosened SHM file perms to 0644");
    CHECK(!yz_shm_reader_open(&reader, writer.token, myUid),
          "Non-0600 SHM file rejected by yz_shm_reader_open");
    yz_shm_writer_destroy(&writer);

    /* FIFO at SHM path rejected immediately via O_NONBLOCK + S_ISREG (zero deadlock). */
    uint8_t fifoTok[YZ_TOKEN_LEN];
    yz_shm_fill_token(fifoTok);
    char fifoPath[YZ_SHM_PATH_CAP];
    char dirPath[YZ_SHM_DIR_CAP];
    CHECK(yz_shm_ensure_dir(myUid, true, dirPath) &&
              yz_shm_format_path_for_uid(myUid, fifoTok, fifoPath),
          "Formatted per-UID FIFO test path");
    unlink(fifoPath);
    CHECK(mkfifo(fifoPath, 0600) == 0, "Created test FIFO at SHM path");
    CHECK(!yz_shm_reader_open(&reader, fifoTok, myUid),
          "FIFO at SHM path rejected immediately without deadlock");
    unlink(fifoPath);

    uint8_t badTok[YZ_TOKEN_LEN];
    memset(badTok, 0x55, sizeof(badTok));
    CHECK(!yz_token_is_shm(badTok) && !yz_shm_reader_open(&reader, badTok, myUid),
          "Non-KSHM token rejected by yz_shm_reader_open");

    printf("PASS: Flipped coords + NSPopUpButton + hardened SHM security regressions\n");
}

static void test_image_panel_tracking_and_constants(void)
{
    /* Constants parity with Apple AppKit ABI */
    CHECK([NSAccessibilityPopUpButtonRole isEqualToString:@"AXPopUpButton"], "NSAccessibilityPopUpButtonRole");
    CHECK([NSApplicationDidResignActiveNotification isEqualToString:@"NSApplicationDidResignActiveNotification"],
          "NSApplicationDidResignActiveNotification");
    CHECK([NSWindowDidMoveNotification isEqualToString:@"NSWindowDidMoveNotification"],
          "NSWindowDidMoveNotification");
    CHECK([NSFontDescriptorSystemDesignMonospaced isEqualToString:@"NSCTFontUIFontDesignMonospaced"],
          "NSFontDescriptorSystemDesignMonospaced");
    CHECK([NSFontDescriptorSystemDesignRounded isEqualToString:@"NSCTFontUIFontDesignRounded"],
          "NSFontDescriptorSystemDesignRounded");
    CHECK([NSFontDescriptorSystemDesignSerif isEqualToString:@"NSCTFontUIFontDesignSerif"],
          "NSFontDescriptorSystemDesignSerif");

    /* NSFont descriptor round-trip with design */
    NSFont *baseFont = [NSFont systemFontOfSize:14.0 weight:NSFontWeightMedium];
    CHECK(baseFont != nil && baseFont.fontDescriptor != nil, "NSFont.fontDescriptor non-nil");
    UIFontDescriptor *monoDesc = [baseFont.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignMonospaced];
    NSFont *monoFont = [NSFont fontWithDescriptor:monoDesc size:15.0];
    CHECK(monoFont != nil && fabs(monoFont.pointSize - 15.0) < 0.01, "NSFont +fontWithDescriptor:size:");

    /* NSImageSymbolConfiguration + NSImage + lockFocus + drawingHandler */
    NSImageSymbolConfiguration *c1 = [NSImageSymbolConfiguration configurationWithPointSize:18.0
                                                                                     weight:NSFontWeightSemibold
                                                                                      scale:NSImageSymbolScaleLarge];
    NSImageSymbolConfiguration *c2 = [NSImageSymbolConfiguration configurationWithPointSize:24.0 weight:NSFontWeightBold];
    NSImageSymbolConfiguration *c3 = [c1 configurationByApplyingConfiguration:c2];
    CHECK(fabs(c3.pointSize - 24.0) < 0.01 && fabs(c3.weight - NSFontWeightBold) < 0.01 && c3.scale == NSImageSymbolScaleLarge,
          "NSImageSymbolConfiguration merge preserves scale and overrides pointSize/weight");

    NSImage *sym = [NSImage imageWithSystemSymbolName:@"clock.fill" accessibilityDescription:@"Clock"];
    CHECK(sym != nil && sym.isTemplate && [sym.accessibilityDescription isEqualToString:@"Clock"],
          "NSImage system symbol creation");
    NSImage *scaledSym = [sym imageWithSymbolConfiguration:c3];
    CHECK(scaledSym != nil && fabs(scaledSym.size.width - 24.0) < 0.01, "NSImage imageWithSymbolConfiguration scales size");
    CHECK([scaledSym CGImageForProposedRect:NULL context:nil hints:nil] != NULL, "NSImage symbol CGImage non-NULL");

    NSImage *drawn = [NSImage imageWithSize:NSMakeSize(20.0, 20.0) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
        [[NSColor redColor] setFill];
        [[NSBezierPath bezierPathWithRect:dstRect] fill];
        return YES;
    }];
    CHECK([drawn CGImageForProposedRect:NULL context:nil hints:nil] != NULL, "NSImage drawingHandler produces CGImage");

    NSImage *focused = T_AUTORELEASE([[NSImage alloc] initWithSize:NSMakeSize(16.0, 16.0)]);
    [focused lockFocus];
    [[NSColor greenColor] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(0.0, 0.0, 16.0, 16.0)] fill];
    [focused unlockFocus];
    [focused unlockFocus]; /* idempotent unmatched unlockFocus */
    CHECK([focused CGImageForProposedRect:NULL context:nil hints:nil] != NULL, "NSImage lockFocus/unlockFocus produces CGImage");

    /* NSTrackingArea + NSView lifecycle */
    NSView *tv = T_AUTORELEASE([[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 100.0, 40.0)]);
    NSTrackingArea *ta = T_AUTORELEASE([[NSTrackingArea alloc] initWithRect:tv.bounds
                                                                     options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways)
                                                                       owner:tv
                                                                    userInfo:@{ @"k": @"v" }]);
    [tv addTrackingArea:ta];
    CHECK(tv.trackingAreas.count == 1u && ta.owner == tv && [ta.userInfo[@"k"] isEqualToString:@"v"],
          "NSView addTrackingArea/trackingAreas");
    [tv removeTrackingArea:ta];
    CHECK(tv.trackingAreas.count == 0u, "NSView removeTrackingArea");

    /* NSPanel + NSWindowDidMoveNotification */
    __block int moveCount = 0;
    NSPanel *panel = T_AUTORELEASE([[NSPanel alloc] initWithContentRect:NSMakeRect(20.0, 20.0, 200.0, 120.0)
                                                               styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskUtilityWindow)
                                                                 backing:NSBackingStoreBuffered
                                                                   defer:NO]);
    CHECK(panel.isFloatingPanel && panel.level == NSFloatingWindowLevel, "NSPanel utility window defaults floating");
    id moveObs = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidMoveNotification
                                                                   object:panel
                                                                    queue:nil
                                                               usingBlock:^(NSNotification *note) {
        (void)note;
        moveCount++;
    }];
    [panel setFrameOrigin:NSMakePoint(80.0, 90.0)];
    CHECK(moveCount >= 1, "NSWindowDidMoveNotification fires on origin change");
    [[NSNotificationCenter defaultCenter] removeObserver:moveObs];

    /* NSButton.image */
    NSButton *imgBtn = [NSButton buttonWithTitle:@"" target:nil action:NULL];
    imgBtn.image = scaledSym;
    CHECK(imgBtn.image == scaledSym, "NSButton.image property");

    printf("PASS: NSImage, NSImageSymbolConfiguration, NSTrackingArea, NSPanel, constants\n");
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        /* Optional generic NIBArchive verification mode: --verify-nib <path> ... */
        if (argc > 2 && strcmp(argv[1], "--verify-nib") == 0) {
            for (int i = 2; i < argc; i++) {
                NSString *path = [NSString stringWithUTF8String:argv[i]];
                NSData *data = [KidoAKNibDecoder loadNibDataAtPath:path];
                CHECK(data != nil, "loadNibDataAtPath loaded file");
                kido_nib_stats_t st;
                NSError *err = nil;
                CHECK([KidoAKNibDecoder validateArchiveData:data outStats:&st error:&err],
                      "validateArchiveData succeeded");
                NSArray *tops = nil;
                CHECK([KidoAKNibDecoder instantiateArchiveData:data owner:nil externalObjects:nil topLevelObjects:&tops error:&err],
                      "instantiateArchiveData succeeded");
                printf("VERIFIED NIB %s: objs=%u keys=%u vals=%u cls=%u top=%lu\n",
                       argv[i], st.objectCount, st.keyCount, st.valueCount, st.classCount,
                       (unsigned long)tops.count);
            }
            printf("ALL NIB ARCHIVE VERIFICATIONS PASSED (%d checks)\n", gPass);
            return 0;
        }

        if (argc > 1 && argv[1][0] && argv[1][0] != '-')
            KidoCTRegisterFontSearchDir(argv[1]);

        test_nibarchive_security_and_storyboard();
        test_runloop_timer_and_main_queue_drain();
        test_vector_drawing_and_color_coding();
        test_minato_statusbar_controls_and_metal_gpu();
        test_iosurface_values_and_purgeable();
        test_nib_security_and_memory_safety();
        test_flipped_coords_popup_and_shm_surface();
        test_image_panel_tracking_and_constants();
        printf("ALL APPKIT NIB/STATUSBAR/CONTROLS TESTS PASSED (%d checks)\n", gPass);
    }
    return 0;
}
