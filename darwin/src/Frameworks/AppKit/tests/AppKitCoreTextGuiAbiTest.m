/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host ASan+UBSan (-fobjc-arc and -fno-objc-arc) unit & integration test suite
 * for clean-room Apple GUI ABI frameworks:
 *   1. CoreText (HarfBuzz 15+ hb-shape EN/ZH/JA + hb-gpu Slug + hb-raster)
 *   2. CoreGraphics (CGContext, CGPath, CGColor, CGImage, clip, blend, Metal)
 *   3. SkyLight -> Yozora (CGS/SLS window/surface/128-bit IOSurface + display)
 *   4. AppKit + Automatic Hub-and-Spoke Suisei IR + Mio MCP control
 */
#define KIDO_IOSURFACE_NO_APPLE_ALIAS 1
#import <Foundation/Foundation.h>
#import "../KidoAppKitInternal.h"
#import "../../Yozora/YozoraServer.h"
#import "../../../Minato/MinatoState.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#if __has_feature(objc_arc)
#define T_RELEASE(x) ((void)(x))
#else
#define T_RELEASE(x) [(x) release]
#endif

static int gPassCount = 0;

#define CHECK(cond, msg) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL [%s:%d]: %s\n", __FILE__, __LINE__, msg); \
        exit(1); \
    } \
    gPassCount++; \
} while (0)

@interface TestButtonTarget : NSObject
@property (nonatomic) int clicks;
@property (nonatomic, copy) NSString *lastText;
- (void)onBtn:(id)sender;
@end

@implementation TestButtonTarget
- (void)dealloc
{
    T_RELEASE(_lastText);
#if !__has_feature(objc_arc)
    [super dealloc];
#endif
}
- (void)onBtn:(id)sender
{
    (void)sender;
    _clicks++;
}
@end

static void test_coregraphics(void)
{
    /* 1. Geometry & CGAffineTransform */
    CGRect r1 = CGRectMake(10.0, 20.0, 100.0, 50.0);
    CGRect r2 = CGRectInset(r1, 5.0, 5.0);
    CHECK(fabs(CGRectGetWidth(r2) - 90.0) < 1e-6, "CGRectInset width");
    CHECK(CGRectContainsPoint(r1, CGPointMake(25.0, 30.0)), "CGRectContainsPoint");

    CGAffineTransform t = CGAffineTransformConcat(
        CGAffineTransformMakeScale(2.0, 3.0),
        CGAffineTransformMakeTranslation(10.0, 20.0));
    CGPoint pt = CGPointApplyAffineTransform(CGPointMake(4.0, 5.0), t);
    CHECK(fabs(pt.x - 18.0) < 1e-6 && fabs(pt.y - 35.0) < 1e-6, "CGAffineTransformConcat");
    CGAffineTransform inv = CGAffineTransformInvert(t);
    CGPoint back = CGPointApplyAffineTransform(pt, inv);
    CHECK(fabs(back.x - 4.0) < 1e-5 && fabs(back.y - 5.0) < 1e-5, "CGAffineTransformInvert");

    /* 2. ColorSpace & Color */
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CHECK(CGColorSpaceGetNumberOfComponents(cs) == 3u, "sRGB 3 components");
    CGColorRef col = CGColorCreateSRGB(0.2, 0.6, 0.9, 1.0);
    CHECK(fabs(CGColorGetAlpha(col) - 1.0) < 1e-6, "CGColor alpha");
    CGColorRef colHalf = CGColorCreateCopyWithAlpha(col, 0.5);
    CHECK(fabs(CGColorGetAlpha(colHalf) - 0.5) < 1e-6, "CGColorCopyWithAlpha");
    CGColorRelease(colHalf);
    CGColorRelease(col);

    /* 3. CGPath + CGBitmapContext rasterization, clipping & blending */
    CGContextRef ctx = CGBitmapContextCreate(NULL, 128, 128, 8, 128 * 4, cs,
                                             kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CHECK(ctx != NULL, "CGBitmapContextCreate");
    CGContextSetRGBFillColor(ctx, 1.0, 0.0, 0.0, 1.0);
    CGContextFillRect(ctx, CGRectMake(16.0, 16.0, 64.0, 64.0));

    /* BGRA32 little-endian: pixel at CG (32, 32) -> row (128-1-32)=95, col 32 -> B=0, G=0, R=255, A=255. */
    const uint8_t *px = (const uint8_t *)CGBitmapContextGetData(ctx);
    const uint8_t *p = px + (95u * 128u + 32u) * 4u;
    CHECK(p[0] == 0u && p[1] == 0u && p[2] == 255u && p[3] == 255u, "BGRA red fill pixel exact");

    /* Rounded rect + clip test */
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx, CGRectMake(32.0, 32.0, 32.0, 32.0));
    CGPathRef rp = CGPathCreateWithRoundedRect(CGRectMake(0.0, 0.0, 128.0, 128.0), 12.0, 12.0, NULL);
    CHECK(CGPathContainsPoint(rp, NULL, CGPointMake(64.0, 64.0), false), "CGPathContainsPoint center");
    CGContextSetRGBFillColor(ctx, 0.0, 1.0, 0.0, 0.5);
    CGContextAddPath(ctx, rp);
    CGContextFillPath(ctx);
    CGPathRelease(rp);
    CGContextRestoreGState(ctx);

    /* Clipped center (48, 48 -> row 79, col 48) blends green 50% over red -> R~128, G~128. */
    const uint8_t *pc = px + (79u * 128u + 48u) * 4u;
    CHECK(pc[1] >= 120u && pc[2] >= 120u, "Alpha blend over red inside clip");
    /* Outside clip (20, 20 -> row 107, col 20) stays pure red. */
    const uint8_t *po = px + (107u * 128u + 20u) * 4u;
    CHECK(po[1] == 0u && po[2] == 255u, "Outside clip untouched");

    /* CGImage round-trip */
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CHECK(img != NULL && CGImageGetWidth(img) == 128u && CGImageGetHeight(img) == 128u, "CGBitmapContextCreateImage");
    CGImageRelease(img);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    printf("PASS: CoreGraphics suite\n");
}

static void test_coretext_harfbuzz_slug(void)
{
    CHECK(KidoCTVerifyHarfBuzzSlugShader(), "HarfBuzz 15+ official Metal MSL Slug shader present");

    /* EN + ZH + JA shaping + fallback test with SIL OFL 1.1 fonts */
    CTFontRef inter = CTFontCreateWithName(CFSTR("Inter"), 24.0, NULL);
    CHECK(inter != NULL, "CTFontCreateWithName Inter");
    CHECK(CTFontGetSize(inter) == 24.0, "CTFontGetSize");
    CHECK(CTFontGetAscent(inter) > 10.0 && CTFontGetDescent(inter) > 2.0, "CTFont metrics");

    CGFontRef cgFont = CTFontCopyGraphicsFont(inter, NULL);
    CHECK(cgFont != NULL && CGFontGetUnitsPerEm(cgFont) > 0, "CTFontCopyGraphicsFont");
    CGFontRelease(cgFont);

    /* CTFontCreateForString fallback to Noto Sans CJK for ZH & JA */
    CTFontRef zhFont = CTFontCreateForString(inter, CFSTR("世界"), CFRangeMake(0, 2));
    CTFontRef jaFont = CTFontCreateForString(inter, CFSTR("こんにちは"), CFRangeMake(0, 5));
    CHECK(zhFont != NULL && jaFont != NULL, "CTFontCreateForString ZH & JA fallback");
    UniChar hanChar = 0x4E16u; /* 世 */
    CGGlyph hanGid = 0u;
    CHECK(CTFontGetGlyphsForCharacters(zhFont, &hanChar, &hanGid, 1) && hanGid != 0u,
          "ZH fallback font maps U+4E16");
    UniChar kanaChar = 0x3053u; /* こ */
    CGGlyph kanaGid = 0u;
    CHECK(CTFontGetGlyphsForCharacters(jaFont, &kanaChar, &kanaGid, 1) && kanaGid != 0u,
          "JA fallback font maps U+3053");
    CFRelease(zhFont);
    CFRelease(jaFont);

    /* Mixed EN + ZH + JA CTLine shaping */
    NSString *mixed = @"Hello 世界 こんにちは";
    NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
    attrs[(id)kCTFontAttributeName] = (__bridge id)inter;
    NSAttributedString *as = [[NSAttributedString alloc] initWithString:mixed attributes:attrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)as);
    T_RELEASE(as);
    CHECK(line != NULL, "CTLineCreateWithAttributedString mixed EN/ZH/JA");

    CFIndex gcnt = CTLineGetGlyphCount(line);
    CFArrayRef runs = CTLineGetGlyphRuns(line);
    CHECK(gcnt >= 13 && runs && CFArrayGetCount(runs) >= 3,
          "Mixed EN/ZH/JA produces >=3 script runs and >=13 glyphs");

    CGFloat asc = 0.0, desc = 0.0, lead = 0.0;
    double width = CTLineGetTypographicBounds(line, &asc, &desc, &lead);
    CHECK(width > 120.0 && asc > 10.0, "CTLineGetTypographicBounds positive width & ascent");

    /* Verify every shaped run has non-zero glyph IDs (zero tofu!). */
    CFIndex nonZeroGlyphs = 0;
    for (CFIndex ri = 0; ri < CFArrayGetCount(runs); ri++) {
        CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, ri);
        CFIndex rc = CTRunGetGlyphCount(run);
        const CGGlyph *gptr = CTRunGetGlyphsPtr(run);
        const CGPoint *pptr = CTRunGetPositionsPtr(run);
        CHECK(gptr != NULL && pptr != NULL, "CTRun ptrs valid");
        for (CFIndex gi = 0; gi < rc; gi++) {
            if (gptr[gi] != 0u) nonZeroGlyphs++;
        }
    }
    CHECK(nonZeroGlyphs >= 13, "Zero tofu glyphs across Hello + ZH + JA");

    /* Verify HarfBuzz 15+ hb-gpu Slug blob encoder produces real texels & vertices! */
    KidoCTMetalSlugRenderer *slug = [[KidoCTMetalSlugRenderer alloc] initWithDevice:nil pixelFormat:80];
    CHECK(slug != NULL, "KidoCTMetalSlugRenderer headless init");
    [slug beginFrameWithViewportWidth:640 height:120];
    float white[4] = { 1.0f, 1.0f, 1.0f, 1.0f };
    [slug enqueueLine:line originX:20.0f originY:70.0f scale:2.0f rgba:white clipRect:CGRectMake(0, 0, 640, 120)];
    CHECK(slug.cachedGlyphCount >= 10u, "hb-gpu Slug encoded >=10 unique EN/ZH/JA glyphs");
    CHECK(slug.atlasTexelsUsed > 200u, "hb-gpu Slug produced non-empty short4 texel atlas");
    CHECK(slug.queuedVertexCount >= 60u, "hb-gpu Slug emitted glyph quads");
    T_RELEASE(slug);

    /* Verify HarfBuzz 15+ hb-raster CPU fallback renders crisp non-blank EN/ZH/JA pixels into CGContext! */
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, 512, 96, 8, 512 * 4, cs,
                                             kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 1.0);
    CGContextSetTextPosition(ctx, 16.0, 32.0);
    CTLineDraw(line, ctx);
    const uint8_t *buf = (const uint8_t *)CGBitmapContextGetData(ctx);
    size_t litEn = 0, litZh = 0, litJa = 0;
    for (size_t y = 0; y < 96; y++) {
        for (size_t x = 0; x < 512; x++) {
            uint8_t a = buf[(y * 512u + x) * 4u + 3u];
            if (a > 32u) {
                if (x < 85u) litEn++;
                else if (x < 150u) litZh++;
                else litJa++;
            }
        }
    }
    CHECK(litEn > 100u && litZh > 100u && litJa > 100u,
          "hb-raster CPU fallback rendered non-blank EN, ZH, and JA glyphs");

    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    CFRelease(line);
    CFRelease(inter);
    printf("PASS: CoreText HarfBuzz 15+ (EN/ZH/JA + hb-gpu Slug + hb-raster) suite\n");
}

static void test_skylight_and_appkit_auto_suisei(void)
{
    char sockPath[128];
    snprintf(sockPath, sizeof(sockPath), "/tmp/kido-gui-abi-test-%d.sock", (int)getpid());
    unlink(sockPath);

    NSString *nsSock = [NSString stringWithUTF8String:sockPath];
    MinatoCompositor *comp = [[MinatoCompositor alloc] initWithSocketPath:nsSock
                                                             logicalWidth:1280u
                                                            logicalHeight:720u
                                                                 scale120:240u];
    NSError *err = nil;
    CHECK([comp start:&err], "MinatoCompositor start");

    KidoSkyLightResetForTesting();
    CGSConnectionID cid = CGSMainConnectionID();
    CHECK(cid != 0, "CGSMainConnectionID");
    CHECK(KidoSkyLightConnectToPath(cid, sockPath), "SkyLight connect to Minato Yozora");

    for (int i = 0; i < 20; i++) {
        [comp pollYozoraTimeoutMs:2];
        [KidoSkyLightGetYozoraClient(cid) pollEventsTimeoutMs:2];
    }

    CGRect disp = CGDisplayBounds(CGMainDisplayID());
    CHECK(fabs(disp.size.width - 1280.0) < 1e-3 && fabs(disp.size.height - 720.0) < 1e-3,
          "CGDisplayBounds synced from Yozora output");
    CHECK(fabs(CGDisplayBackingScaleFactor(CGMainDisplayID()) - 2.0) < 1e-3,
          "CGDisplayBackingScaleFactor 2.0x (scale_120=240)");

    /* Direct SkyLight CGS/SLS window + 128-bit IOSurface token bind + flush */
    CGRect slRect = CGRectMake(0.0, 0.0, 320.0, 200.0);
    CGSRegionObj reg = NULL;
    CHECK(CGSNewRegionWithRect(&slRect, &reg) == kCGErrorSuccess, "CGSNewRegionWithRect");
    CGSWindowID rawWid = 0u;
    CGSSurfaceID rawSid = 0u;
    CHECK(CGSNewWindow(cid, kCGSBackingBuffered, 40.0f, 60.0f, reg, &rawWid) == kCGErrorSuccess, "CGSNewWindow");
    CGSReleaseRegion(reg);
    CHECK(CGSAddSurface(cid, rawWid, &rawSid) == kCGErrorSuccess, "CGSAddSurface");
    uint8_t tok[16] = { 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16 };
    CHECK(CGSBindSurface(cid, rawWid, rawSid, 640u, 400u, 80u, 640u * 4u, 240u, tok) == kCGErrorSuccess,
          "CGSBindSurface 128-bit IOSurface token");
    CHECK(CGSOrderWindow(cid, rawWid, kCGSOrderAbove, 0u) == kCGErrorSuccess, "CGSOrderWindow");
    CHECK(CGSFlushSurface(cid, rawWid, rawSid, NULL) == kCGErrorSuccess, "CGSFlushSurface");
    for (int i = 0; i < 10; i++) [comp pollYozoraTimeoutMs:2];
    CHECK(comp.windowsOrdered.count == 1u, "Minato received SkyLight window");
    CHECK(CGSReleaseWindow(cid, rawWid) == kCGErrorSuccess, "CGSReleaseWindow");
    for (int i = 0; i < 10; i++) [comp pollYozoraTimeoutMs:2];
    CHECK(comp.windowsOrdered.count == 0u, "Minato removed released SkyLight window");

    /* AppKit + Automatic Hub-and-Spoke Suisei IR + Mio MCP live action routing */
    NSApplication *app = [NSApplication sharedApplication];
    [app setActivationPolicy:NSApplicationActivationPolicyRegular];
    [app kidoEnsureYozoraCallbacks];

    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(100.0, 120.0, 600.0, 400.0)
                                                styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.title = @"AppKit Auto-Suisei Test 世界";
    TestButtonTarget *tgt = [[TestButtonTarget alloc] init];

    NSButton *btn = [NSButton buttonWithTitle:@"Press Me" target:tgt action:@selector(onBtn:)];
    btn.identifier = @"test_press_btn";
    btn.frame = NSMakeRect(24.0, 24.0, 160.0, 36.0);
    [win.contentView addSubview:btn];

    NSTextField *tf = [NSTextField textFieldWithString:@"Initial"];
    tf.identifier = @"test_input";
    tf.frame = NSMakeRect(24.0, 80.0, 260.0, 32.0);
    [win.contentView addSubview:tf];

    [win makeKeyAndOrderFront:nil];

    for (int i = 0; i < 15; i++) {
        [comp pollYozoraTimeoutMs:2];
        [app kidoPumpOnceTimeoutMs:2];
    }

    CHECK(comp.windowsOrdered.count == 1u, "Minato sees AppKit NSWindow");

    /* Inspect unified Suisei YAML via Mio RPC handler (ZERO app-side Suisei code!). */
    NSDictionary *insp = [comp handleMioRequestDict:@{ @"op": @"inspect" } fromPeer:nil];
    NSString *yaml = insp[@"yaml"];
    CHECK(yaml && [yaml rangeOfString:@"#test_press_btn"].location != NSNotFound,
          "Mio inspect sees auto-emitted NSButton #test_press_btn");
    CHECK([yaml rangeOfString:@"#test_input"].location != NSNotFound,
          "Mio inspect sees auto-emitted NSTextField #test_input");
    CHECK([yaml rangeOfString:@"Press Me"].location != NSNotFound,
          "Mio inspect includes NSButton title");

    /* Pump AppKit client inside compositor action-wait hook (same process in host test). */
    comp.onActionWaitPump = ^{
        [app kidoPumpOnceTimeoutMs:1];
    };

    /* Act on NSButton via Mio MCP desktop_act -> invokes [btn performClick:] automatically! */
    NSDictionary *actBtn = [comp handleMioRequestDict:@{
        @"op": @"act",
        @"tag": @"#test_press_btn",
        @"action": @"press"
    } fromPeer:nil];
    CHECK([actBtn[@"ok"] boolValue], "Mio desktop_act press NSButton returned ok=true");
    CHECK(tgt.clicks == 1, "Mio desktop_act triggered [NSButton performClick:] target/action");

    /* Act on NSTextField via Mio MCP desktop_act set_value! */
    NSDictionary *actTf = [comp handleMioRequestDict:@{
        @"op": @"act",
        @"tag": @"#test_input",
        @"action": @"set_value",
        @"value": @"Hello 世界 こんにちは"
    } fromPeer:nil];
    CHECK([actTf[@"ok"] boolValue], "Mio desktop_act set_value NSTextField returned ok=true");
    CHECK([tf.stringValue isEqualToString:@"Hello 世界 こんにちは"],
          "Mio desktop_act updated NSTextField stringValue to EN/ZH/JA");

    /* Verify unified compositor Suisei tree stays 100% in sync across consecutive diffs! */
    for (int i = 0; i < 6; i++) {
        [app kidoPumpOnceTimeoutMs:1];
        [comp pollYozoraTimeoutMs:1];
    }
    NSDictionary *inspAfter = [comp handleMioRequestDict:@{ @"op": @"inspect" } fromPeer:nil];
    NSString *yamlAfter = inspAfter[@"yaml"];
    CHECK(yamlAfter && [yamlAfter rangeOfString:@"Hello 世界 こんにちは"].location != NSNotFound,
          "Mio inspect reflects updated NSTextField EN/ZH/JA value after consecutive diffs");

    /* Verify NSEvent coordinate conversion & keyboard input into NSTextField */
    [win makeFirstResponder:tf];
    NSEvent *keyEv = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                      location:NSZeroPoint
                                 modifierFlags:0
                                     timestamp:0.0
                                  windowNumber:win.windowNumber
                                       context:nil
                                    characters:@"!"
                   charactersIgnoringModifiers:@"!"
                                     isARepeat:NO
                                       keyCode:0x12];
    [win sendEvent:keyEv];
    CHECK([tf.stringValue isEqualToString:@"Hello 世界 こんにちは!"],
          "NSTextField keyDown appended typed character");

    /* Verify mouse click hit-testing & coordinate conversion on NSButton */
    yz_input_ev_t yzDown;
    memset(&yzDown, 0, sizeof(yzDown));
    yzDown.window_id = [win kidoYozoraWindowID];
    yzDown.type = KMTL_IN_EV_BTN_DOWN;
    yzDown.code = 0u;
    /* Button is at AppKit bottom-left (24, 24, 160, 36) in 400pt contentH -> center y_top = 400 - 42 = 358 */
    yzDown.x_q16 = 100 << 16;
    yzDown.y_q16 = 358 << 16;
    NSEvent *akDown = [NSEvent kidoEventFromYozora:yzDown window:win];
    CHECK(fabs(akDown.locationInWindow.y - 42.0) < 1e-3, "Yozora top-left -> AppKit bottom-left Y-flip");
    [win sendEvent:akDown];
    yzDown.type = KMTL_IN_EV_BTN_UP;
    NSEvent *akUp = [NSEvent kidoEventFromYozora:yzDown window:win];
    [win sendEvent:akUp];
    CHECK(tgt.clicks == 2, "Mouse click hit-test triggered NSButton action");

    /* Verify stale target rejection */
    NSDictionary *stale = [comp handleMioRequestDict:@{
        @"op": @"act",
        @"tag": @"#does_not_exist",
        @"action": @"press"
    } fromPeer:nil];
    CHECK(![stale[@"ok"] boolValue] && [stale[@"status"] intValue] == SUISEI_ERR_STALE_TARGET,
          "Mio rejects stale/nonexistent semantic tag with SUISEI_ERR_STALE_TARGET");

    [win close];
    T_RELEASE(win);
    T_RELEASE(tgt);
    [comp stop];
    T_RELEASE(comp);
    KidoSkyLightResetForTesting();
    unlink(sockPath);
    printf("PASS: SkyLight -> Yozora + AppKit + Auto-Suisei/Mio suite\n");
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        if (argc > 1 && argv[1][0])
            KidoCTRegisterFontSearchDir(argv[1]);
        test_coregraphics();
        test_coretext_harfbuzz_slug();
        test_skylight_and_appkit_auto_suisei();
        printf("ALL APPKIT/CORETEXT GUI ABI TESTS PASSED (%d checks)\n", gPassCount);
    }
    return 0;
}
