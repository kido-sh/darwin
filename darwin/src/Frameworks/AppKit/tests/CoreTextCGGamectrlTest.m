/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host ASan+UBSan (-fno-objc-arc and -fobjc-arc) comprehensive test suite and
 * glyph rasterization microbenchmark for clean-room:
 *   1. CoreText.framework (60-symbol HarfBuzz 15+ ABI, zero FreeType)
 *   2. CoreGraphics.framework (45-symbol ABI + Gray8/BGRA8/Bezier/CGEvent)
 *   3. AppKit.framework Catalyst typography & toolbar compatibility (11 symbols)
 *   4. GameController.framework (GCKeyboard, GCKeyboardInput, HID feed)
 */
#define KIDO_IOSURFACE_NO_APPLE_ALIAS 1
#import <Foundation/Foundation.h>
#import "../KidoAppKitInternal.h"
#import "../../GameController/Headers/GameController.h"

#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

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

static double now_us(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

@interface TestToolbarDelegate : NSObject <NSToolbarDelegate>
@property (nonatomic) int createdCount;
@end

@implementation TestToolbarDelegate
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
     itemForItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier
 willBeInsertedIntoToolbar:(BOOL)flag
{
    (void)toolbar;
    (void)flag;
    _createdCount++;
    NSToolbarItem *it = [[NSToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
    it.label = [@"Item:" stringByAppendingString:itemIdentifier];
#if __has_feature(objc_arc)
    return it;
#else
    return [it autorelease];
#endif
}
@end

static void test_coregraphics_full(void)
{
    /* 1. CGRect geometry & null/empty/negative edge cases */
    CHECK(CGRectIsNull(CGRectNull), "CGRectNull isNull");
    CHECK(CGRectIsEmpty(CGRectNull), "CGRectNull isEmpty");
    CHECK(CGRectGetWidth(CGRectNull) == 0.0 && CGRectGetHeight(CGRectNull) == 0.0, "CGRectNull size 0");
    CHECK(isinf(CGRectGetMinX(CGRectNull)) && isinf(CGRectGetMaxY(CGRectNull)), "CGRectNull min/max inf");

    CGRect r1 = CGRectMake(10.0, 20.0, 100.0, 40.0);
    CGRect rNeg = CGRectMake(110.0, 60.0, -100.0, -40.0);
    CHECK(CGRectEqualToRect(r1, rNeg), "CGRectEqualToRect standardized");
    CHECK(CGRectEqualToRect(CGRectNull, CGRectNull), "CGRectEqualToRect null");
    CHECK(!CGRectEqualToRect(r1, CGRectNull), "CGRectEqualToRect non-null vs null");
    CHECK(fabs(CGRectGetMinX(rNeg) - 10.0) < 1e-6, "CGRectGetMinX");
    CHECK(fabs(CGRectGetMidX(rNeg) - 60.0) < 1e-6, "CGRectGetMidX");
    CHECK(fabs(CGRectGetMaxX(rNeg) - 110.0) < 1e-6, "CGRectGetMaxX");
    CHECK(fabs(CGRectGetMinY(rNeg) - 20.0) < 1e-6, "CGRectGetMinY");
    CHECK(fabs(CGRectGetMidY(rNeg) - 40.0) < 1e-6, "CGRectGetMidY");
    CHECK(fabs(CGRectGetMaxY(rNeg) - 60.0) < 1e-6, "CGRectGetMaxY");
    CHECK(fabs(CGRectGetWidth(rNeg) - 100.0) < 1e-6, "CGRectGetWidth");
    CHECK(fabs(CGRectGetHeight(rNeg) - 40.0) < 1e-6, "CGRectGetHeight");
    CHECK(CGRectContainsPoint(rNeg, CGPointMake(50.0, 30.0)), "CGRectContainsPoint inside");
    CHECK(!CGRectContainsPoint(rNeg, CGPointMake(110.0, 30.0)), "CGRectContainsPoint right edge");

    CGRect ins = CGRectInset(r1, 5.0, 10.0);
    CHECK(CGRectEqualToRect(ins, CGRectMake(15.0, 30.0, 90.0, 20.0)), "CGRectInset normal");
    CHECK(CGRectIsNull(CGRectInset(r1, 60.0, 0.0)), "CGRectInset over-inset -> null");
    CHECK(CGRectIsNull(CGRectInset(CGRectNull, 1.0, 1.0)), "CGRectInset null -> null");

    CGRect r2 = CGRectMake(50.0, 40.0, 100.0, 50.0);
    CGRect inter = CGRectIntersection(r1, r2);
    CHECK(CGRectEqualToRect(inter, CGRectMake(50.0, 40.0, 60.0, 20.0)), "CGRectIntersection overlap");
    CHECK(CGRectIsNull(CGRectIntersection(r1, CGRectMake(200.0, 0.0, 10.0, 10.0))), "CGRectIntersection disjoint");
    CHECK(CGRectIsNull(CGRectIntersection(r1, CGRectNull)), "CGRectIntersection null");
    CGRect uni = CGRectUnion(r1, r2);
    CHECK(CGRectEqualToRect(uni, CGRectMake(10.0, 20.0, 140.0, 70.0)), "CGRectUnion normal");
    CHECK(CGRectEqualToRect(CGRectUnion(CGRectNull, r1), r1), "CGRectUnion null");

    /* 2. CGAffineTransformScale & Translate */
    CGAffineTransform tr = CGAffineTransformTranslate(CGAffineTransformIdentity, 10.0, 20.0);
    tr = CGAffineTransformScale(tr, 2.0, 3.0);
    CGPoint tp = CGPointApplyAffineTransform(CGPointMake(4.0, 5.0), tr);
    CHECK(fabs(tp.x - 18.0) < 1e-6 && fabs(tp.y - 35.0) < 1e-6, "CGAffineTransformScale+Translate");

    /* 3. CGColorSpaceCreateWithName(DisplayP3, LinearGray) + CopyPropertyList */
    CGColorSpaceRef p3 = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3);
    CHECK(p3 != NULL, "DisplayP3 created");
    CHECK(CGColorSpaceGetModel(p3) == kCGColorSpaceModelRGB &&
          CGColorSpaceGetNumberOfComponents(p3) == 3u, "DisplayP3 RGB 3 comps");
    CFPropertyListRef plP3 = CGColorSpaceCopyPropertyList(p3);
    CHECK(plP3 != NULL, "DisplayP3 CopyPropertyList non-null");
    CFRelease(plP3);

    CGColorSpaceRef lg = CGColorSpaceCreateWithName(kCGColorSpaceLinearGray);
    CHECK(lg != NULL, "LinearGray created");
    CHECK(CGColorSpaceGetModel(lg) == kCGColorSpaceModelMonochrome &&
          CGColorSpaceGetNumberOfComponents(lg) == 1u, "LinearGray Mono 1 comp");
    CFPropertyListRef plLG = CGColorSpaceCopyPropertyList(lg);
    CHECK(plLG != NULL, "LinearGray CopyPropertyList non-null");
    CFRelease(plLG);

    /* 4. CGBitmapContextCreate Gray8 + BGRA8 + overflow rejection */
    CHECK(CGBitmapContextCreate(NULL, SIZE_MAX, 16, 8, 64, lg, kCGImageAlphaNone) == NULL, "overflow width rejected");
    CHECK(CGBitmapContextCreate(NULL, 64, 64, 8, 16, lg, kCGImageAlphaNone) == NULL, "short row Gray8 rejected");
    CHECK(CGBitmapContextCreate(NULL, 64, 64, 8, 64, p3,
                                kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst) == NULL,
          "short row BGRA8 rejected");
    CHECK(CGBitmapContextCreate(NULL, 16385, 16, 8, 16385, lg, kCGImageAlphaNone) == NULL, "dim cap rejected");

    uint8_t grayBuf[32 * 32];
    memset(grayBuf, 0, sizeof(grayBuf));
    CGContextRef gCtx = CGBitmapContextCreate(grayBuf, 32, 32, 8, 32, lg, kCGImageAlphaNone);
    CHECK(gCtx != NULL, "Gray8 CGBitmapContextCreate");
    CGContextSetGrayFillColor(gCtx, 0.5, 1.0);
    CGContextSetGrayStrokeColor(gCtx, 1.0, 1.0);
    CGContextSetLineWidth(gCtx, 2.0);
    CGContextSetTextDrawingMode(gCtx, kCGTextFill);
    CGContextSetAllowsAntialiasing(gCtx, true);
    CGContextSetShouldAntialias(gCtx, true);
    CGContextSetAllowsFontSmoothing(gCtx, true);
    CGContextSetShouldSmoothFonts(gCtx, true);
    CGContextSetAllowsFontSubpixelPositioning(gCtx, true);
    CGContextSetShouldSubpixelPositionFonts(gCtx, true);
    CGContextSetAllowsFontSubpixelQuantization(gCtx, false);
    CGContextSetShouldSubpixelQuantizeFonts(gCtx, false);
    CGContextFillRect(gCtx, CGRectMake(4.0, 4.0, 16.0, 16.0));
    /* Row for CG y=10 is 32 - 1 - 10 = 21 */
    uint8_t gPx = grayBuf[21u * 32u + 10u];
    CHECK(gPx >= 126u && gPx <= 129u, "Gray8 fill mid-gray exact");
    CHECK(grayBuf[0] == 0u, "Gray8 outside fill untouched");
    CGContextRelease(gCtx);

    CGContextRef cCtx = CGBitmapContextCreate(NULL, 32, 32, 8, 0, p3,
                                              kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CHECK(cCtx != NULL && CGBitmapContextGetBytesPerRow(cCtx) == 128u, "BGRA8 NULL auto-alloc");
    CGContextScaleCTM(cCtx, 2.0, 2.0);
    CGContextTranslateCTM(cCtx, 2.0, 2.0);
    CGContextSetRGBFillColor(cCtx, 0.0, 1.0, 0.0, 1.0);
    CGContextSetRGBStrokeColor(cCtx, 0.0, 0.0, 1.0, 1.0);
    CGContextFillRect(cCtx, CGRectMake(0.0, 0.0, 8.0, 8.0));
    const uint8_t *cd = (const uint8_t *)CGBitmapContextGetData(cCtx);
    /* Transformed rect: x in [4, 20), y in [4, 20); CG y=10 -> row 21, col 10 -> green BGRA=(0,255,0,255) */
    const uint8_t *gp = cd + (21u * 32u + 10u) * 4u;
    CHECK(gp[0] == 0u && gp[1] == 255u && gp[2] == 0u && gp[3] == 255u, "BGRA8 scaled+translated fill");
    CGContextRelease(cCtx);
    CGColorSpaceRelease(p3);
    CGColorSpaceRelease(lg);

    /* 5. CGPathGetPathBoundingBox exact Bezier extrema */
    CGMutablePathRef emptyP = CGPathCreateMutable();
    CHECK(CGRectIsNull(CGPathGetPathBoundingBox(emptyP)), "Empty path bbox is CGRectNull");
    CGPathRelease(emptyP);

    CGMutablePathRef quadP = CGPathCreateMutable();
    CGPathMoveToPoint(quadP, NULL, 0.0, 0.0);
    CGPathAddQuadCurveToPoint(quadP, NULL, 50.0, 100.0, 100.0, 0.0);
    CGRect hullQ = CGPathGetBoundingBox(quadP);
    CGRect tightQ = CGPathGetPathBoundingBox(quadP);
    CHECK(fabs(hullQ.size.height - 100.0) < 1e-5, "Quad control-point hull height 100");
    CHECK(fabs(tightQ.size.height - 50.0) < 1e-5 && fabs(tightQ.size.width - 100.0) < 1e-5,
          "Quad tight path bbox height 50");
    CGPathRelease(quadP);

    CGMutablePathRef cubicP = CGPathCreateMutable();
    CGPathMoveToPoint(cubicP, NULL, 0.0, 0.0);
    CGPathAddCurveToPoint(cubicP, NULL, 0.0, 100.0, 100.0, 100.0, 100.0, 0.0);
    CGRect tightC = CGPathGetPathBoundingBox(cubicP);
    CHECK(fabs(tightC.size.height - 75.0) < 1e-5 && fabs(tightC.size.width - 100.0) < 1e-5,
          "Cubic tight path bbox height 75");
    CGPathRelease(cubicP);

    /* 6. CGEventCreate & CGEventGetFlags (SkyLight modifier state) */
    KidoSkyLightResetForTesting();
    CGEventRef ev0 = CGEventCreate(NULL);
    CHECK(ev0 != NULL && CGEventGetFlags(ev0) == 0ULL, "CGEvent default flags 0");
    CFRelease(ev0);
    CGEventFlags modMask = kCGEventFlagMaskShift | kCGEventFlagMaskCommand;
    KidoSkyLightSetCurrentModifierFlags((uint64_t)modMask);
    CGEventRef ev1 = CGEventCreate(NULL);
    CHECK(ev1 != NULL && CGEventGetFlags(ev1) == modMask, "CGEvent live modifier flags");
    CFRelease(ev1);
    KidoSkyLightSetCurrentModifierFlags(0ULL);

    /* 7. CGSSetWindowBackgroundBlurRadius */
    CGSConnectionID cid = CGSMainConnectionID();
    CGRect wb = CGRectMake(0.0, 0.0, 320.0, 240.0);
    CGSRegionObj rgn = NULL;
    CHECK(CGSNewRegionWithRect(&wb, &rgn) == kCGErrorSuccess, "CGSNewRegionWithRect");
    CGSWindowID wid = 0u;
    CHECK(CGSNewWindow(cid, kCGSBackingBuffered, 0.0f, 0.0f, rgn, &wid) == kCGErrorSuccess, "CGSNewWindow");
    CHECK(CGSSetWindowBackgroundBlurRadius(cid, wid, 24) == kCGErrorSuccess, "CGSSetWindowBackgroundBlurRadius");
    CHECK(KidoSkyLightGetWindowBlurRadius(cid, wid) == 24, "Blur radius persisted");
    CHECK(CGSSetWindowBackgroundBlurRadius(cid, 999999u, 12) == kCGErrorIllegalArgument, "Invalid wid blur rejected");
    CGSReleaseWindow(cid, wid);
    CGSReleaseRegion(rgn);
    KidoSkyLightResetForTesting();
}

static void test_coretext_full(const char *fontDir)
{
    KidoCTRegisterFontSearchDir(fontDir);

    /* 1. Font creation, names, metrics, traits, OpenType tables */
    CTFontRef mono = CTFontCreateWithName(CFSTR("JetBrainsMono"), 16.0, NULL);
    CHECK(mono != NULL, "CTFontCreateWithName JetBrainsMono");
    CHECK(fabs(CTFontGetSize(mono) - 16.0) < 1e-6, "CTFontGetSize 16");
    CHECK(CTFontGetUnitsPerEm(mono) >= 1000u, "CTFontGetUnitsPerEm");
    CHECK(CTFontGetGlyphCount(mono) > 200, "CTFontGetGlyphCount > 200");
    CHECK(CTFontGetAscent(mono) > 8.0 && CTFontGetDescent(mono) > 1.0, "Ascent/Descent positive");
    CHECK(CTFontGetCapHeight(mono) > 6.0 && CTFontGetXHeight(mono) > 4.0, "CapHeight/XHeight positive");
    CHECK(CTFontGetLeading(mono) >= 0.0, "Leading non-negative");
    CHECK((CTFontGetSymbolicTraits(mono) & kCTFontTraitMonoSpace) != 0u, "JetBrainsMono has MonoSpace trait");

    CFStringRef ps = CTFontCopyPostScriptName(mono);
    CFStringRef fam = CTFontCopyFamilyName(mono);
    CFStringRef disp = CTFontCopyDisplayName(mono);
    CHECK(ps != NULL && CFStringGetLength(ps) > 0, "CTFontCopyPostScriptName");
    CHECK(fam != NULL && CFStringGetLength(fam) > 0, "CTFontCopyFamilyName");
    CHECK(disp != NULL && CFStringGetLength(disp) > 0, "CTFontCopyDisplayName");
    CFRelease(ps); CFRelease(fam); CFRelease(disp);

    /* Raw OpenType table extraction via HarfBuzz hb_face_reference_table */
    CFDataRef headTbl = CTFontCopyTable(mono, 0x68656164u /* 'head' */, kCTFontTableOptionNoOptions);
    CHECK(headTbl != NULL && CFDataGetLength(headTbl) >= 54, "CTFontCopyTable('head') valid");
    const UInt8 *hb = CFDataGetBytePtr(headTbl);
    uint32_t headMagic = ((uint32_t)hb[12] << 24) | ((uint32_t)hb[13] << 16) |
                         ((uint32_t)hb[14] << 8) | (uint32_t)hb[15];
    CHECK(headMagic == 0x5F0F3CF5u, "OpenType head table magic 0x5F0F3CF5");
    CFRelease(headTbl);

    CFDataRef os2Tbl = CTFontCopyTable(mono, 0x4F532F32u /* 'OS/2' */, kCTFontTableOptionNoOptions);
    CHECK(os2Tbl != NULL && CFDataGetLength(os2Tbl) >= 64, "CTFontCopyTable('OS/2') valid");
    CFRelease(os2Tbl);

    CFDataRef noTbl = CTFontCopyTable(mono, 0x5A5A5A5Au /* 'ZZZZ' */, kCTFontTableOptionNoOptions);
    CHECK(noTbl == NULL, "CTFontCopyTable absent table returns NULL");

    /* 2. CTFontCopyAttribute: Variation Axes, CharacterSet, Traits, Family, Style, Size */
    CTFontRef inter = CTFontCreateWithName(CFSTR("Inter"), 18.0, NULL);
    CHECK(inter != NULL, "CTFontCreateWithName Inter");
    CHECK((CTFontGetSymbolicTraits(inter) & kCTFontTraitMonoSpace) == 0u, "Inter not monospace");

    CFArrayRef axes = (CFArrayRef)CTFontCopyAttribute(inter, kCTFontVariationAxesAttribute);
    CHECK(axes != NULL && CFArrayGetCount(axes) >= 1, "Inter variable axes present");
    BOOL foundWght = NO;
    for (CFIndex i = 0; i < CFArrayGetCount(axes); i++) {
        CFDictionaryRef ax = (CFDictionaryRef)CFArrayGetValueAtIndex(axes, i);
        CFNumberRef idNum = (CFNumberRef)CFDictionaryGetValue(ax, kCTFontVariationAxisIdentifierKey);
        CFStringRef axName = (CFStringRef)CFDictionaryGetValue(ax, kCTFontVariationAxisNameKey);
        CFNumberRef defNum = (CFNumberRef)CFDictionaryGetValue(ax, kCTFontVariationAxisDefaultValueKey);
        CHECK(idNum != NULL && axName != NULL && defNum != NULL, "Variation axis dict keys valid");
        uint32_t tag = 0u;
        CFNumberGetValue(idNum, kCFNumberSInt32Type, &tag);
        if (tag == 0x77676874u /* 'wght' */)
            foundWght = YES;
    }
    CHECK(foundWght, "Inter has 'wght' variation axis");
    CFRelease(axes);

    CFCharacterSetRef interCS = (CFCharacterSetRef)CTFontCopyAttribute(inter, kCTFontCharacterSetAttribute);
    CHECK(interCS != NULL, "CTFontCopyAttribute CharacterSet");
    CHECK(CFCharacterSetIsLongCharacterMember(interCS, (UTF32Char)'A'), "Inter charset has 'A'");
    CHECK(!CFCharacterSetIsLongCharacterMember(interCS, 0x4E2Du), "Inter charset lacks CJK U+4E2D");
    CFRelease(interCS);

    CFStringRef styleAttr = (CFStringRef)CTFontCopyAttribute(inter, kCTFontStyleNameAttribute);
    CFNumberRef szAttr = (CFNumberRef)CTFontCopyAttribute(inter, kCTFontSizeAttribute);
    CFDictionaryRef trAttr = (CFDictionaryRef)CTFontCopyAttribute(inter, kCTFontTraitsAttribute);
    CHECK(styleAttr != NULL && szAttr != NULL && trAttr != NULL, "Style/Size/Traits attributes present");
    CHECK(CFDictionaryGetValue(trAttr, kCTFontSymbolicTrait) != NULL, "Traits dict has kCTFontSymbolicTrait");
    CFRelease(styleAttr); CFRelease(szAttr); CFRelease(trAttr);

    /* 3. Font descriptors, variations, copy-with-attributes */
    CTFontDescriptorRef baseDesc = CTFontCopyFontDescriptor(inter);
    CHECK(baseDesc != NULL, "CTFontCopyFontDescriptor");
    CFStringRef descFam = (CFStringRef)CTFontDescriptorCopyAttribute(baseDesc, kCTFontFamilyNameAttribute);
    CHECK(descFam != NULL && CFStringGetLength(descFam) > 0, "CTFontDescriptorCopyAttribute family");
    CFRelease(descFam);

    int32_t wghtTag = 0x77676874; /* 'wght' */
    CFNumberRef wghtTagNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &wghtTag);
    CTFontDescriptorRef heavyDesc = CTFontDescriptorCreateCopyWithVariation(baseDesc, wghtTagNum, 800.0);
    CHECK(heavyDesc != NULL, "CTFontDescriptorCreateCopyWithVariation");
    CFRelease(wghtTagNum);

    CTFontRef heavyFont = CTFontCreateWithFontDescriptor(heavyDesc, 18.0, NULL);
    CHECK(heavyFont != NULL, "CTFontCreateWithFontDescriptor with variation");
    CHECK((CTFontGetSymbolicTraits(heavyFont) & kCTFontTraitBold) != 0u, "Varied wght=800 sets Bold trait");
    CFDictionaryRef varAttr = (CFDictionaryRef)CTFontCopyAttribute(heavyFont, kCTFontVariationAttribute);
    CHECK(varAttr != NULL, "CTFontCopyAttribute kCTFontVariationAttribute present");
    CFRelease(varAttr);

    NSDictionary *addAttrs = @{
        (__bridge NSString *)kCTFontSizeAttribute: @(24.0),
    };
    CTFontDescriptorRef biggerDesc = CTFontDescriptorCreateCopyWithAttributes(heavyDesc, (__bridge CFDictionaryRef)addAttrs);
    CTFontRef biggerFont = CTFontCreateCopyWithAttributes(heavyFont, 24.0, NULL, biggerDesc);
    CHECK(biggerFont != NULL && fabs(CTFontGetSize(biggerFont) - 24.0) < 1e-6, "CTFontCreateCopyWithAttributes size 24");
    CFRelease(biggerFont);
    CFRelease(biggerDesc);
    CFRelease(heavyFont);
    CFRelease(heavyDesc);
    CFRelease(baseDesc);

    /* 4. CTFontManagerCreateFontDescriptorFromData (live in-memory font loading!) */
    NSString *monoPath = [NSString stringWithFormat:@"%s/JetBrainsMono.ttf", fontDir];
    NSData *rawFontData = [NSData dataWithContentsOfFile:monoPath];
    CHECK(rawFontData != NULL && rawFontData.length > 10000u, "Loaded JetBrainsMono.ttf raw bytes");
    CTFontDescriptorRef memDesc = CTFontManagerCreateFontDescriptorFromData((__bridge CFDataRef)rawFontData);
    CHECK(memDesc != NULL, "CTFontManagerCreateFontDescriptorFromData valid TTF");
    CTFontRef memFont = CTFontCreateWithFontDescriptor(memDesc, 20.0, NULL);
    CHECK(memFont != NULL && CTFontGetGlyphCount(memFont) > 200, "Live font created from in-memory descriptor");
    CHECK((CTFontGetSymbolicTraits(memFont) & kCTFontTraitMonoSpace) != 0u, "In-memory font preserves MonoSpace trait");
    CFDataRef memHead = CTFontCopyTable(memFont, 0x68656164u, 0u);
    CHECK(memHead != NULL && CFDataGetLength(memHead) >= 54, "In-memory font CTFontCopyTable works");
    CFRelease(memHead);
    CFRelease(memFont);
    CFRelease(memDesc);

    const uint8_t garbage[16] = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16 };
    CFDataRef badData = CFDataCreate(kCFAllocatorDefault, garbage, sizeof(garbage));
    CHECK(CTFontManagerCreateFontDescriptorFromData(badData) == NULL, "Corrupt font data rejected cleanly");
    CFRelease(badData);

    /* 5. CTFontCollection */
    CTFontCollectionRef allColl = CTFontCollectionCreateWithFontDescriptors(NULL, NULL);
    CFArrayRef allMatches = CTFontCollectionCreateMatchingFontDescriptors(allColl);
    CHECK(allMatches != NULL && CFArrayGetCount(allMatches) >= 4, "FontCollection NULL query returns >= 4 fonts");
    CFRelease(allMatches);
    CFRelease(allColl);

    NSDictionary *qDict = @{ (__bridge NSString *)kCTFontFamilyNameAttribute: @"Menlo" };
    CTFontDescriptorRef qDesc = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)qDict);
    CTFontDescriptorRef qArrBuf[1] = { qDesc };
    CFArrayRef qArr = CFArrayCreate(kCFAllocatorDefault, (const void **)qArrBuf, 1, &kCFTypeArrayCallBacks);
    CTFontCollectionRef monoColl = CTFontCollectionCreateWithFontDescriptors(qArr, NULL);
    CFArrayRef monoMatches = CTFontCollectionCreateMatchingFontDescriptors(monoColl);
    CHECK(monoMatches != NULL && CFArrayGetCount(monoMatches) >= 1, "FontCollection Menlo matches monospace");
    CFRelease(monoMatches);
    CFRelease(monoColl);
    CFRelease(qArr);
    CFRelease(qDesc);

    /* 6. CTFontGetGlyphsForCharacters (ASCII + UTF-16 surrogate pair + CJK) & CTFontCreateForString */
    UniChar asciiChars[5] = { 'H', 'e', 'l', 'l', 'o' };
    CGGlyph asciiGlyphs[5] = { 0 };
    CHECK(CTFontGetGlyphsForCharacters(mono, asciiChars, asciiGlyphs, 5), "ASCII glyphs mapped");
    CHECK(asciiGlyphs[0] != 0 && asciiGlyphs[4] != 0, "ASCII glyph IDs non-zero");

    CGSize advs[5];
    double totAdv = CTFontGetAdvancesForGlyphs(mono, kCTFontOrientationHorizontal, asciiGlyphs, advs, 5);
    CHECK(totAdv > 20.0 && fabs(advs[0].width - advs[1].width) < 1e-3, "Monospace equal advances");
    double vAdv = CTFontGetAdvancesForGlyphs(mono, kCTFontOrientationVertical, asciiGlyphs, advs, 5);
    CHECK(vAdv > 20.0, "Vertical advances positive");

    CGRect bboxes[5];
    CGRect unionBB = CTFontGetBoundingRectsForGlyphs(mono, kCTFontOrientationDefault, asciiGlyphs, bboxes, 5);
    CHECK(!CGRectIsNull(unionBB) && unionBB.size.width > 1.0 && unionBB.size.height > 4.0,
          "CTFontGetBoundingRectsForGlyphs non-empty");

    /* Surrogate pair decoding check (U+1F600 = D83D DE00): low surrogate slot must be set to 0 */
    UniChar surrChars[3] = { 'A', 0xD83Du, 0xDE00u };
    CGGlyph surrGlyphs[3] = { 99, 99, 99 };
    (void)CTFontGetGlyphsForCharacters(inter, surrChars, surrGlyphs, 3);
    CHECK(surrGlyphs[0] != 0 && surrGlyphs[2] == 0, "UTF-16 surrogate pair zeroes low-surrogate slot");

    /* CJK fallback via CTFontCreateForString */
    NSString *zhStr = @"中文测试";
    CTFontRef zhFont = CTFontCreateForString(mono, (__bridge CFStringRef)zhStr, CFRangeMake(0, (CFIndex)zhStr.length));
    CHECK(zhFont != NULL && zhFont != mono, "CTFontCreateForString switches to CJK SC fallback");
    UniChar zhChars[2] = { 0x4E2Du, 0x6587u };
    CGGlyph zhGlyphs[2] = { 0 };
    CHECK(CTFontGetGlyphsForCharacters(zhFont, zhChars, zhGlyphs, 2), "CJK SC fallback maps U+4E2D U+6587");
    CFCharacterSetRef zhCS = (CFCharacterSetRef)CTFontCopyAttribute(zhFont, kCTFontCharacterSetAttribute);
    CHECK(zhCS != NULL && CFCharacterSetIsLongCharacterMember(zhCS, 0x4E2Du), "CJK SC charset contains U+4E2D");
    CFRelease(zhCS);
    CFRelease(zhFont);

    NSString *jaStr = @"こんにちは";
    CTFontRef jaFont = CTFontCreateForString(inter, (__bridge CFStringRef)jaStr, CFRangeMake(0, (CFIndex)jaStr.length));
    CHECK(jaFont != NULL && jaFont != inter, "CTFontCreateForString switches to CJK JP fallback");
    UniChar jaChar = 0x3053u;
    CGGlyph jaGlyph = 0;
    CHECK(CTFontGetGlyphsForCharacters(jaFont, &jaChar, &jaGlyph, 1), "CJK JP fallback maps Hiragana");
    CFRelease(jaFont);

    /* 7. CTTypesetter, CTLine, CTRun (LTR, RTL, OpenType features) */
    NSDictionary *runAttrs = @{ (__bridge NSString *)kCTFontAttributeName: (__bridge id)mono };
    NSAttributedString *asLtr = [[NSAttributedString alloc] initWithString:@"Hello -> World" attributes:runAttrs];
    NSDictionary *tsOptsLtr = @{ (__bridge NSString *)kCTTypesetterOptionForcedEmbeddingLevel: @(0) };
    CTTypesetterRef tsLtr = CTTypesetterCreateWithAttributedStringAndOptions((__bridge CFAttributedStringRef)asLtr,
                                                                             (__bridge CFDictionaryRef)tsOptsLtr);
    CHECK(tsLtr != NULL, "CTTypesetterCreateWithAttributedStringAndOptions LTR");
    CTLineRef lineLtr = CTTypesetterCreateLine(tsLtr, CFRangeMake(0, 0));
    CHECK(lineLtr != NULL && CTLineGetGlyphCount(lineLtr) > 0, "CTTypesetterCreateLine LTR glyphs > 0");
    CFArrayRef runs = CTLineGetGlyphRuns(lineLtr);
    CHECK(runs != NULL && CFArrayGetCount(runs) >= 1, "CTLineGetGlyphRuns >= 1");
    CTRunRef run0 = (CTRunRef)CFArrayGetValueAtIndex(runs, 0);
    CFIndex gc = CTRunGetGlyphCount(run0);
    CHECK(gc > 0, "CTRunGetGlyphCount > 0");
    CHECK((CTRunGetStatus(run0) & kCTRunStatusRightToLeft) == 0u, "LTR run has no RTL flag");
    const CGGlyph *gPtr = CTRunGetGlyphsPtr(run0);
    const CGSize *aPtr = CTRunGetAdvancesPtr(run0);
    const CGPoint *pPtr = CTRunGetPositionsPtr(run0);
    const CFIndex *iPtr = CTRunGetStringIndicesPtr(run0);
    CHECK(gPtr != NULL && aPtr != NULL && pPtr != NULL && iPtr != NULL, "CTRunGet*Ptr non-NULL");
    CGGlyph gCopy[32]; CGSize aCopy[32]; CGPoint pCopy[32]; CFIndex iCopy[32];
    CFIndex copyN = gc < 32 ? gc : 32;
    CTRunGetGlyphs(run0, CFRangeMake(0, copyN), gCopy);
    CTRunGetAdvances(run0, CFRangeMake(0, copyN), aCopy);
    CTRunGetPositions(run0, CFRangeMake(0, copyN), pCopy);
    CTRunGetStringIndices(run0, CFRangeMake(0, copyN), iCopy);
    CHECK(gCopy[0] == gPtr[0] && fabs(aCopy[0].width - aPtr[0].width) < 1e-6 &&
          fabs(pCopy[0].x - pPtr[0].x) < 1e-6 && iCopy[0] == iPtr[0], "CTRun copy vs ptr parity");
    CFRelease(lineLtr);
    CFRelease(tsLtr);

    /* RTL embedding level */
    NSDictionary *tsOptsRtl = @{ (__bridge NSString *)kCTTypesetterOptionForcedEmbeddingLevel: @(1) };
    CTTypesetterRef tsRtl = CTTypesetterCreateWithAttributedStringAndOptions((__bridge CFAttributedStringRef)asLtr,
                                                                             (__bridge CFDictionaryRef)tsOptsRtl);
    CTLineRef lineRtl = CTTypesetterCreateLine(tsRtl, CFRangeMake(0, 5));
    CFArrayRef rtlRuns = CTLineGetGlyphRuns(lineRtl);
    CTRunRef rtlRun0 = (CTRunRef)CFArrayGetValueAtIndex(rtlRuns, 0);
    CHECK((CTRunGetStatus(rtlRun0) & kCTRunStatusRightToLeft) != 0u, "RTL forced level sets RightToLeft status");
    CFRelease(lineRtl);
    CFRelease(tsRtl);
    T_RELEASE(asLtr);

    /* OpenType feature toggle (liga=0 vs liga=1 on JetBrainsMono "->") */
    NSDictionary *featOff = @{
        (__bridge NSString *)kCTFontOpenTypeFeatureTag: @"liga",
        (__bridge NSString *)kCTFontOpenTypeFeatureValue: @(0),
    };
    NSDictionary *featAttrs = @{
        (__bridge NSString *)kCTFontFeatureSettingsAttribute: @[ featOff ],
    };
    CTFontDescriptorRef featDesc = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)featAttrs);
    CTFontRef monoNoLiga = CTFontCreateCopyWithAttributes(mono, 16.0, NULL, featDesc);
    CFArrayRef fAttrCheck = (CFArrayRef)CTFontCopyAttribute(monoNoLiga, kCTFontFeatureSettingsAttribute);
    CHECK(fAttrCheck != NULL && CFArrayGetCount(fAttrCheck) == 1, "FeatureSettings preserved on copied font");
    CFRelease(fAttrCheck);
    NSAttributedString *asNoLiga = [[NSAttributedString alloc]
        initWithString:@"->"
            attributes:@{ (__bridge NSString *)kCTFontAttributeName: (__bridge id)monoNoLiga }];
    CTTypesetterRef tsNL = CTTypesetterCreateWithAttributedStringAndOptions((__bridge CFAttributedStringRef)asNoLiga, NULL);
    CTLineRef lineNL = CTTypesetterCreateLine(tsNL, CFRangeMake(0, 2));
    CHECK(CTLineGetGlyphCount(lineNL) == 2, "liga=0 keeps 2 glyphs for '->'");
    CFRelease(lineNL); CFRelease(tsNL); T_RELEASE(asNoLiga);
    CFRelease(monoNoLiga); CFRelease(featDesc);

    /* 8. CTFontDrawGlyphs real antialiased rasterization: Gray8 + BGRA8 + clipping + OOB */
    CGColorSpaceRef lg = CGColorSpaceCreateWithName(kCGColorSpaceLinearGray);
    uint8_t atlasGray[64 * 64];
    memset(atlasGray, 0, sizeof(atlasGray));
    CGContextRef gCtx = CGBitmapContextCreate(atlasGray, 64, 64, 8, 64, lg, kCGImageAlphaNone);
    CGContextSetGrayFillColor(gCtx, 1.0, 1.0);
    UniChar hgChars[2] = { 'H', 'g' };
    CGGlyph hgGlyphs[2] = { 0 };
    CTFontGetGlyphsForCharacters(mono, hgChars, hgGlyphs, 2);
    CGPoint hgPos[2] = { CGPointMake(6.0, 20.0), CGPointMake(20.0, 20.0) };
    CTFontRef mono32 = CTFontCreateCopyWithAttributes(mono, 32.0, NULL, NULL);
    CTFontDrawGlyphs(mono32, hgGlyphs, hgPos, 2, gCtx);

    int grayNonZero = 0, grayPartialAA = 0, grayFull = 0;
    for (int i = 0; i < 64 * 64; i++) {
        if (atlasGray[i] > 0u) grayNonZero++;
        if (atlasGray[i] > 0u && atlasGray[i] < 255u) grayPartialAA++;
        if (atlasGray[i] == 255u) grayFull++;
    }
    CHECK(grayNonZero > 100, "Gray8 CTFontDrawGlyphs produced > 100 covered pixels");
    CHECK(grayPartialAA > 20, "Gray8 CTFontDrawGlyphs produced antialiased edge pixels");
    CHECK(grayFull > 40, "Gray8 CTFontDrawGlyphs produced solid interior pixels");

    /* Aliased mode produces strictly binary 0 or 255 pixels */
    memset(atlasGray, 0, sizeof(atlasGray));
    CGContextSetShouldAntialias(gCtx, false);
    CTFontDrawGlyphs(mono32, hgGlyphs, hgPos, 1, gCtx);
    int aliasedPartial = 0, aliasedFull = 0;
    for (int i = 0; i < 64 * 64; i++) {
        if (atlasGray[i] > 0u && atlasGray[i] < 255u) aliasedPartial++;
        if (atlasGray[i] == 255u) aliasedFull++;
    }
    CHECK(aliasedFull > 40 && aliasedPartial == 0, "Aliased mode binary coverage");

    /* Invisible text mode draws nothing */
    memset(atlasGray, 0, sizeof(atlasGray));
    CGContextSetShouldAntialias(gCtx, true);
    CGContextSetTextDrawingMode(gCtx, kCGTextInvisible);
    CTFontDrawGlyphs(mono32, hgGlyphs, hgPos, 2, gCtx);
    int invisSum = 0;
    for (int i = 0; i < 64 * 64; i++) invisSum += atlasGray[i];
    CHECK(invisSum == 0, "kCGTextInvisible writes 0 pixels");

    /* Bounds clipping and OOB / non-finite stress test (zero OOB writes under ASan!) */
    CGContextSetTextDrawingMode(gCtx, kCGTextFill);
    CGContextClipToRect(gCtx, CGRectMake(16.0, 16.0, 16.0, 16.0));
    CGPoint edgePos[5] = {
        CGPointMake(-12.0, -12.0),
        CGPointMake(60.0, 60.0),
        CGPointMake(18.0, 18.0),
        CGPointMake(1e9, -1e9),
        CGPointMake(NAN, INFINITY),
    };
    CGGlyph edgeG[5] = { hgGlyphs[0], hgGlyphs[0], hgGlyphs[0], hgGlyphs[0], hgGlyphs[0] };
    CTFontDrawGlyphs(mono32, edgeG, edgePos, 5, gCtx);
    /* Verify top 16 rows (CG y in [48..64), buffer rows [0..16)) remain completely untouched */
    int oobClip = 0;
    for (int y = 0; y < 16; y++)
        for (int x = 0; x < 64; x++)
            if (atlasGray[y * 64 + x] != 0u) oobClip++;
    CHECK(oobClip == 0, "CTFontDrawGlyphs honors clip rect with zero OOB writes");
    CGContextRelease(gCtx);
    CGColorSpaceRelease(lg);

    /* 32-bit BGRA8 premultiplied Retina 2x CTM + subpixel positioning */
    CGColorSpaceRef p3 = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3);
    uint8_t atlasBGRA[128 * 128 * 4];
    memset(atlasBGRA, 0, sizeof(atlasBGRA));
    CGContextRef bgraCtx = CGBitmapContextCreate(atlasBGRA, 128, 128, 8, 128 * 4, p3,
                                                 kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGContextScaleCTM(bgraCtx, 2.0, 2.0);
    CGContextSetRGBFillColor(bgraCtx, 0.2, 0.8, 0.4, 1.0);
    CGPoint spPos = CGPointMake(8.25, 16.5);
    CTFontDrawGlyphs(mono, hgGlyphs, &spPos, 1, bgraCtx);
    int bgraCov = 0, bgraOrderOk = 0;
    for (int i = 0; i < 128 * 128; i++) {
        const uint8_t *px = atlasBGRA + i * 4;
        if (px[3] > 0u) {
            bgraCov++;
            if (px[1] >= px[0] && px[0] >= px[2]) bgraOrderOk++;
        }
    }
    CHECK(bgraCov > 80 && bgraOrderOk == bgraCov, "BGRA8 Retina 2x subpixel glyph rasterization");
    CGContextRelease(bgraCtx);
    CGColorSpaceRelease(p3);

    /* 9. CTFontDrawGlyphs rasterization microbenchmark (10,000 glyphs Gray8 + BGRA8) */
    CGGlyph benchGlyphs[95];
    for (int c = 0; c < 95; c++) {
        UniChar uc = (UniChar)(32 + c);
        CTFontGetGlyphsForCharacters(mono, &uc, &benchGlyphs[c], 1);
    }
    CGColorSpaceRef bGrayCS = CGColorSpaceCreateWithName(kCGColorSpaceLinearGray);
    CGContextRef bGrayCtx = CGBitmapContextCreate(NULL, 128, 128, 8, 128, bGrayCS, kCGImageAlphaNone);
    CGContextSetGrayFillColor(bGrayCtx, 1.0, 1.0);
    CGPoint bp = CGPointMake(16.0, 32.0);
    /* Warmup */
    for (int i = 0; i < 200; i++)
        CTFontDrawGlyphs(mono, &benchGlyphs[i % 95], &bp, 1, bGrayCtx);
    const int kBenchN = 10000;
    double t0 = now_us();
    for (int i = 0; i < kBenchN; i++)
        CTFontDrawGlyphs(mono, &benchGlyphs[i % 95], &bp, 1, bGrayCtx);
    double grayUsPerGlyph = (now_us() - t0) / (double)kBenchN;
    CGContextRelease(bGrayCtx);
    CGColorSpaceRelease(bGrayCS);

    CGColorSpaceRef bRgbCS = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3);
    CGContextRef bRgbCtx = CGBitmapContextCreate(NULL, 128, 128, 8, 128 * 4, bRgbCS,
                                                 kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGContextSetRGBFillColor(bRgbCtx, 1.0, 1.0, 1.0, 1.0);
    double t1 = now_us();
    for (int i = 0; i < kBenchN; i++)
        CTFontDrawGlyphs(mono, &benchGlyphs[i % 95], &bp, 1, bRgbCtx);
    double bgraUsPerGlyph = (now_us() - t1) / (double)kBenchN;
    CGContextRelease(bRgbCtx);
    CGColorSpaceRelease(bRgbCS);

    printf("BENCH CTFontDrawGlyphs (16pt mono, N=%d): Gray8=%.2f us/glyph, BGRA8=%.2f us/glyph\n",
           kBenchN, grayUsPerGlyph, bgraUsPerGlyph);

    CFRelease(mono32);
    CFRelease(inter);
    CFRelease(mono);
}

static void test_appkit_catalyst_compat(void)
{
    /* 1. Attribute names & weight constants */
    CHECK([NSFontAttributeName isEqualToString:@"NSFont"], "NSFontAttributeName");
    CHECK([NSForegroundColorAttributeName isEqualToString:@"NSColor"], "NSForegroundColorAttributeName");
    CHECK([NSParagraphStyleAttributeName isEqualToString:@"NSParagraphStyle"], "NSParagraphStyleAttributeName");
    CHECK(UIFontWeightRegular == 0.0 && UIFontWeightSemibold > UIFontWeightRegular &&
          UIFontWeightBold > UIFontWeightSemibold, "UIFontWeight ordering");

    /* 2. NSParagraphStyle & NSMutableParagraphStyle */
    NSParagraphStyle *defPS = [NSParagraphStyle defaultParagraphStyle];
    CHECK(defPS != nil && defPS.alignment == NSTextAlignmentNatural, "defaultParagraphStyle");
    NSMutableParagraphStyle *mps = [defPS mutableCopy];
    mps.alignment = NSTextAlignmentCenter;
    mps.lineBreakMode = NSLineBreakByTruncatingTail;
    mps.lineSpacing = 4.0;
    mps.minimumLineHeight = 18.0;
    mps.maximumLineHeight = 24.0;
    NSParagraphStyle *immCopy = [mps copy];
    CHECK(immCopy.alignment == NSTextAlignmentCenter &&
          immCopy.lineBreakMode == NSLineBreakByTruncatingTail &&
          fabs(immCopy.lineSpacing - 4.0) < 1e-6 &&
          [immCopy isEqual:mps], "NSParagraphStyle copy/equality");
    T_RELEASE(immCopy);
    T_RELEASE(mps);

    /* 3. NSToolbar & NSToolbarItem */
    NSToolbar *tb = [[NSToolbar alloc] initWithIdentifier:@"MainToolbar"];
    TestToolbarDelegate *del = [[TestToolbarDelegate alloc] init];
    tb.delegate = del;
    tb.displayMode = NSToolbarDisplayModeIconOnly;
    tb.showsBaselineSeparator = NO;
    tb.allowsUserCustomization = YES;
    [tb insertItemWithItemIdentifier:@"NewTab" atIndex:0];
    [tb insertItemWithItemIdentifier:@"Split" atIndex:1];
    CHECK(tb.items.count == 2u && del.createdCount == 2, "NSToolbar delegate item creation");
    NSToolbarItem *it0 = tb.items[0];
    CHECK([it0.itemIdentifier isEqualToString:@"NewTab"] && it0.toolbar == tb, "NSToolbarItem linked to toolbar");
    CHECK([it0.label isEqualToString:@"Item:NewTab"], "NSToolbarItem label");
    [tb validateVisibleItems];
    [tb removeItemAtIndex:0];
    CHECK(tb.items.count == 1u && it0.toolbar == nil, "NSToolbarItem detached on remove");
    T_RELEASE(tb);
    T_RELEASE(del);

    /* 4. UIFont & UIFontDescriptor + toll-free CTFontRef bridge */
    UIFont *sysF = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    CHECK(sysF != nil && fabs(sysF.pointSize - 15.0) < 1e-6, "UIFont systemFontOfSize:weight:");
    CHECK(sysF.ascender > 0.0 && sysF.descender < 0.0 && sysF.lineHeight > 10.0, "UIFont metrics");
    CHECK(sysF.capHeight > 0.0 && sysF.xHeight > 0.0, "UIFont cap/xHeight");

    UIFont *monoF = [UIFont monospacedSystemFontOfSize:13.0 weight:UIFontWeightBold];
    CHECK(monoF != nil && fabs(monoF.pointSize - 13.0) < 1e-6, "UIFont monospacedSystemFontOfSize:weight:");
    /* Verify toll-free bridge to CoreText! */
    CTFontRef bridged = (__bridge CTFontRef)monoF;
    CHECK(CFGetTypeID(bridged) == CTFontGetTypeID(), "UIFont toll-free CFTypeID == CTFontGetTypeID");
    CHECK((CTFontGetSymbolicTraits(bridged) & kCTFontTraitMonoSpace) != 0u, "Bridged UIFont mono trait");
    CHECK((CTFontGetSymbolicTraits(bridged) & kCTFontTraitBold) != 0u, "Bridged UIFont bold trait");

    UIFontDescriptor *fd = [UIFontDescriptor fontDescriptorWithFontAttributes:@{
        UIFontDescriptorFamilyAttribute: @"Inter",
        UIFontDescriptorSizeAttribute: @(16.0),
    }];
    UIFontDescriptor *fdMono = [fd fontDescriptorWithSymbolicTraits:(UIFontDescriptorTraitMonoSpace | UIFontDescriptorTraitBold)];
    CHECK((fdMono.symbolicTraits & UIFontDescriptorTraitMonoSpace) != 0u, "UIFontDescriptor symbolicTraits");
    UIFontDescriptor *fdBig = [fdMono fontDescriptorByAddingAttributes:@{ UIFontDescriptorSizeAttribute: @(22.0) }];
    CHECK(fabs(fdBig.pointSize - 22.0) < 1e-6, "UIFontDescriptor fontDescriptorByAddingAttributes");
    UIFont *fromDesc = [UIFont fontWithDescriptor:fdBig size:0.0];
    CHECK(fromDesc != nil && fabs(fromDesc.pointSize - 22.0) < 1e-6, "UIFont fontWithDescriptor:size:");
    UIFontDescriptor *roundTrip = fromDesc.fontDescriptor;
    CHECK(roundTrip != nil && roundTrip.fontAttributes.count > 0u, "UIFont.fontDescriptor round-trip");
}

static void *gc_stress_worker(void *arg)
{
    int tid = *(int *)arg;
    GCKeyCode code = (tid & 1) ? GCKeyCodeKeyB : GCKeyCodeKeyC;
    for (int i = 0; i < 500; i++) {
        KidoGCKeyboardFeedKeyState(code, YES);
        KidoGCKeyboardFeedKeyState(code, NO);
    }
    return NULL;
}

static void test_gamecontroller(void)
{
    KidoGCKeyboardResetForTesting();
    CHECK([GCKeyboardDidConnectNotification isEqualToString:@"GCKeyboardDidConnectNotification"],
          "GCKeyboardDidConnectNotification");
    CHECK([GCKeyboardDidDisconnectNotification isEqualToString:@"GCKeyboardDidDisconnectNotification"],
          "GCKeyboardDidDisconnectNotification");

    GCKeyboard *kb = [GCKeyboard coalescedKeyboard];
    CHECK(kb != nil && kb == [GCKeyboard coalescedKeyboard], "GCKeyboard coalescedKeyboard singleton");
    GCKeyboardInput *input = kb.keyboardInput;
    CHECK(input != nil && !input.isAnyKeyPressed, "GCKeyboardInput initially idle");

    __block int cbCount = 0;
    __block GCKeyCode lastCode = 0;
    __block BOOL lastPressed = NO;
    input.keyChangedHandler = ^(GCKeyboardInput *keyboard, GCControllerButtonInput *key, GCKeyCode keyCode, BOOL pressed) {
        (void)keyboard;
        (void)key;
        cbCount++;
        lastCode = keyCode;
        lastPressed = pressed;
    };

    KidoGCKeyboardFeedKeyState(GCKeyCodeKeyA, YES);
    GCControllerButtonInput *btnA = [input buttonForKeyCode:GCKeyCodeKeyA];
    CHECK(btnA != nil && btnA.isPressed && fabs(btnA.value - 1.0f) < 1e-6f, "KeyA pressed");
    CHECK(input.isAnyKeyPressed, "isAnyKeyPressed true");
    CHECK(cbCount == 1 && lastCode == GCKeyCodeKeyA && lastPressed == YES, "keyChangedHandler fired down");

    KidoGCKeyboardFeedKeyState(GCKeyCodeLeftShift, YES);
    KidoGCKeyboardFeedKeyState(GCKeyCodeKeyA, NO);
    CHECK(!btnA.isPressed && fabs(btnA.value) < 1e-6f, "KeyA released");
    CHECK(input.isAnyKeyPressed, "isAnyKeyPressed still true while LeftShift held");

    KidoGCKeyboardFeedKeyState(GCKeyCodeLeftShift, NO);
    CHECK(!input.isAnyKeyPressed, "isAnyKeyPressed false when all released");
    CHECK(cbCount == 4 && lastCode == GCKeyCodeLeftShift && lastPressed == NO, "keyChangedHandler count=4");

    /* Concurrent multi-threaded feed + query stress test (no races/deadlocks) */
    input.keyChangedHandler = nil;
    pthread_t th[2];
    int ids[2] = { 0, 1 };
    pthread_create(&th[0], NULL, gc_stress_worker, &ids[0]);
    pthread_create(&th[1], NULL, gc_stress_worker, &ids[1]);
    for (int i = 0; i < 400; i++) {
        (void)input.isAnyKeyPressed;
        (void)[input buttonForKeyCode:GCKeyCodeKeyB];
    }
    pthread_join(th[0], NULL);
    pthread_join(th[1], NULL);
    CHECK(!input.isAnyKeyPressed, "Post-stress keyboard cleanly idle");
    KidoGCKeyboardResetForTesting();
}

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        const char *fontDir = (argc > 1 && argv[1][0]) ? argv[1] : getenv("KIDO_FONT_DIR");
        if (!fontDir || !fontDir[0]) {
            fprintf(stderr, "Usage: %s <font-dir>\n", argv[0]);
            return 2;
        }
        test_coregraphics_full();
        test_coretext_full(fontDir);
        test_appkit_catalyst_compat();
        test_gamecontroller();
        printf("PASS: CoreTextCGGamectrlTest (%s) - %d/%d assertions passed!\n",
#if __has_feature(objc_arc)
               "ARC",
#else
               "MRC",
#endif
               gPassCount, gPassCount);
    }
    return 0;
}
