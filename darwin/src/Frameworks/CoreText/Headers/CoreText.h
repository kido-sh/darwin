/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room CoreText.framework public umbrella header (Apple ABI compatible),
 * powered by HarfBuzz 15+ (hb-shape + hb-gpu Slug Metal MSL + hb-raster).
 */
#pragma once

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KCT_EXPORT __attribute__((visibility("default")))

/* --- Opaque CoreText Types --- */

#if !defined(__CTFONT__) && !defined(KIDO_CT_REFS_DEFINED)
#define KIDO_CT_REFS_DEFINED 1
typedef const struct __CTFont *CTFontRef;
typedef const struct __CTFontDescriptor *CTFontDescriptorRef;
typedef const struct __CTRun *CTRunRef;
typedef const struct __CTLine *CTLineRef;
typedef const struct __CTFramesetter *CTFramesetterRef;
typedef const struct __CTFrame *CTFrameRef;
#endif

/* --- String Attributes --- */

#ifndef __CTSTRINGATTRIBUTES__
KCT_EXPORT extern const CFStringRef kCTFontAttributeName;
KCT_EXPORT extern const CFStringRef kCTForegroundColorAttributeName;
KCT_EXPORT extern const CFStringRef kCTForegroundColorFromContextAttributeName;
KCT_EXPORT extern const CFStringRef kCTKernAttributeName;
KCT_EXPORT extern const CFStringRef kCTUnderlineStyleAttributeName;
#endif

/* --- Font Enums & API --- */

#ifndef __CTFONTDESCRIPTOR__
typedef CF_ENUM(uint32_t, CTFontOrientation) {
    kCTFontOrientationDefault    = 0,
    kCTFontOrientationHorizontal = 1,
    kCTFontOrientationVertical   = 2,
};

typedef CF_OPTIONS(uint32_t, CTFontOptions) {
    kCTFontOptionsDefault = 0,
    kCTFontOptionsPreventAutoActivation = 1u << 0,
    kCTFontOptionsPreferSystemFont = 1u << 2,
};

KCT_EXPORT extern const CFStringRef kCTFontNameAttribute;
KCT_EXPORT extern const CFStringRef kCTFontFamilyNameAttribute;
KCT_EXPORT extern const CFStringRef kCTFontSizeAttribute;

KCT_EXPORT CTFontDescriptorRef CTFontDescriptorCreateWithNameAndSize(CFStringRef name, CGFloat size);
KCT_EXPORT CTFontDescriptorRef CTFontDescriptorCreateWithAttributes(CFDictionaryRef attributes);
KCT_EXPORT CFTypeRef CTFontDescriptorCopyAttribute(CTFontDescriptorRef descriptor, CFStringRef attribute);
KCT_EXPORT CFTypeID CTFontDescriptorGetTypeID(void);
#endif

#ifndef __CTFONT__
typedef CF_ENUM(uint32_t, CTFontUIFontType) {
    kCTFontUIFontNone                     = (uint32_t)-1,
    kCTFontUIFontUser                     = 0,
    kCTFontUIFontUserFixedPitch           = 1,
    kCTFontUIFontSystem                   = 2,
    kCTFontUIFontEmphasizedSystem         = 3,
    kCTFontUIFontSmallSystem              = 4,
    kCTFontUIFontSmallEmphasizedSystem    = 5,
    kCTFontUIFontMiniSystem               = 6,
    kCTFontUIFontMiniEmphasizedSystem     = 7,
    kCTFontUIFontViews                    = 8,
    kCTFontUIFontApplication              = 9,
    kCTFontUIFontLabel                    = 10,
    kCTFontUIFontMenuTitle                = 11,
    kCTFontUIFontMenuItem                 = 12,
    kCTFontUIFontWindowTitle              = 15,
    kCTFontUIFontPushButton               = 16,
    kCTFontUIFontToolbar                  = 21,
};

KCT_EXPORT CTFontRef CTFontCreateWithName(CFStringRef name,
                                          CGFloat size,
                                          const CGAffineTransform *matrix);
KCT_EXPORT CTFontRef CTFontCreateWithNameAndOptions(CFStringRef name,
                                                    CGFloat size,
                                                    const CGAffineTransform *matrix,
                                                    CTFontOptions options);
KCT_EXPORT CTFontRef CTFontCreateWithFontDescriptor(CTFontDescriptorRef descriptor,
                                                    CGFloat size,
                                                    const CGAffineTransform *matrix);
KCT_EXPORT CTFontRef CTFontCreateWithGraphicsFont(CGFontRef graphicsFont,
                                                  CGFloat size,
                                                  const CGAffineTransform *matrix,
                                                  CTFontDescriptorRef attributes);
KCT_EXPORT CTFontRef CTFontCreateUIFontForLanguage(CTFontUIFontType uiType,
                                                   CGFloat size,
                                                   CFStringRef language);
KCT_EXPORT CTFontRef CTFontCreateCopyWithAttributes(CTFontRef font,
                                                    CGFloat size,
                                                    const CGAffineTransform *matrix,
                                                    CTFontDescriptorRef attributes);
KCT_EXPORT CTFontRef CTFontCreateForString(CTFontRef currentFont,
                                           CFStringRef string,
                                           CFRange range);

KCT_EXPORT CGFloat CTFontGetSize(CTFontRef font);
KCT_EXPORT CGAffineTransform CTFontGetMatrix(CTFontRef font);
KCT_EXPORT CGFloat CTFontGetAscent(CTFontRef font);
KCT_EXPORT CGFloat CTFontGetDescent(CTFontRef font);
KCT_EXPORT CGFloat CTFontGetLeading(CTFontRef font);
KCT_EXPORT CGFloat CTFontGetCapHeight(CTFontRef font);
KCT_EXPORT CGFloat CTFontGetXHeight(CTFontRef font);
KCT_EXPORT unsigned CTFontGetUnitsPerEm(CTFontRef font);
KCT_EXPORT CGRect CTFontGetBoundingBox(CTFontRef font);
KCT_EXPORT CFIndex CTFontGetGlyphCount(CTFontRef font);

KCT_EXPORT CFStringRef CTFontCopyPostScriptName(CTFontRef font);
KCT_EXPORT CFStringRef CTFontCopyFamilyName(CTFontRef font);
KCT_EXPORT CFStringRef CTFontCopyFullName(CTFontRef font);
KCT_EXPORT CFStringRef CTFontCopyDisplayName(CTFontRef font);
KCT_EXPORT CGFontRef CTFontCopyGraphicsFont(CTFontRef font, CTFontDescriptorRef *attributes);

KCT_EXPORT bool CTFontGetGlyphsForCharacters(CTFontRef font,
                                             const UniChar *characters,
                                             CGGlyph *glyphs,
                                             CFIndex count);
KCT_EXPORT double CTFontGetAdvancesForGlyphs(CTFontRef font,
                                             CTFontOrientation orientation,
                                             const CGGlyph *glyphs,
                                             CGSize *advances,
                                             CFIndex count);
KCT_EXPORT CGRect CTFontGetBoundingRectsForGlyphs(CTFontRef font,
                                                  CTFontOrientation orientation,
                                                  const CGGlyph *glyphs,
                                                  CGRect *boundingRects,
                                                  CFIndex count);
KCT_EXPORT CFTypeID CTFontGetTypeID(void);
#endif

/* --- CTRun API --- */

#ifndef __CTRUN__
KCT_EXPORT CFIndex CTRunGetGlyphCount(CTRunRef run);
KCT_EXPORT CFDictionaryRef CTRunGetAttributes(CTRunRef run);
KCT_EXPORT CFRange CTRunGetStringRange(CTRunRef run);
KCT_EXPORT const CGGlyph *CTRunGetGlyphsPtr(CTRunRef run);
KCT_EXPORT void CTRunGetGlyphs(CTRunRef run, CFRange range, CGGlyph *buffer);
KCT_EXPORT const CGPoint *CTRunGetPositionsPtr(CTRunRef run);
KCT_EXPORT void CTRunGetPositions(CTRunRef run, CFRange range, CGPoint *buffer);
KCT_EXPORT const CGSize *CTRunGetAdvancesPtr(CTRunRef run);
KCT_EXPORT void CTRunGetAdvances(CTRunRef run, CFRange range, CGSize *buffer);
KCT_EXPORT const CFIndex *CTRunGetStringIndicesPtr(CTRunRef run);
KCT_EXPORT void CTRunGetStringIndices(CTRunRef run, CFRange range, CFIndex *buffer);
KCT_EXPORT double CTRunGetTypographicBounds(CTRunRef run,
                                            CFRange range,
                                            CGFloat *ascent,
                                            CGFloat *descent,
                                            CGFloat *leading);
KCT_EXPORT void CTRunDraw(CTRunRef run, CGContextRef context, CFRange range);
KCT_EXPORT CFTypeID CTRunGetTypeID(void);
#endif

/* --- CTLine API --- */

#ifndef __CTLINE__
typedef CF_OPTIONS(CFOptionFlags, CTLineBoundsOptions) {
    kCTLineBoundsExcludeTypographicLeading  = 1UL << 0,
    kCTLineBoundsExcludeTypographicShifts   = 1UL << 1,
    kCTLineBoundsUseHangingPunctuation      = 1UL << 2,
    kCTLineBoundsUseGlyphPathBounds         = 1UL << 3,
    kCTLineBoundsUseOpticalBounds           = 1UL << 4,
};

KCT_EXPORT CTLineRef CTLineCreateWithAttributedString(CFAttributedStringRef attrString);
KCT_EXPORT CFIndex CTLineGetGlyphCount(CTLineRef line);
KCT_EXPORT CFArrayRef CTLineGetGlyphRuns(CTLineRef line);
KCT_EXPORT CFRange CTLineGetStringRange(CTLineRef line);
KCT_EXPORT double CTLineGetTypographicBounds(CTLineRef line,
                                             CGFloat *ascent,
                                             CGFloat *descent,
                                             CGFloat *leading);
KCT_EXPORT CGRect CTLineGetBoundsWithOptions(CTLineRef line, CTLineBoundsOptions options);
KCT_EXPORT CGFloat CTLineGetOffsetForStringIndex(CTLineRef line,
                                                 CFIndex charIndex,
                                                 CGFloat *secondaryOffset);
KCT_EXPORT CFIndex CTLineGetStringIndexForPosition(CTLineRef line, CGPoint position);
KCT_EXPORT void CTLineDraw(CTLineRef line, CGContextRef context);
KCT_EXPORT CFTypeID CTLineGetTypeID(void);
#endif

/* --- Kido CoreText HarfBuzz 15+ Slug Metal MSL SPI --- */

KCT_EXPORT void KidoCTRegisterFontSearchDir(const char *dirPath);
KCT_EXPORT bool KidoCTVerifyHarfBuzzSlugShader(void);

#ifdef __OBJC__
@interface KidoCTMetalSlugRenderer : NSObject
@property (nonatomic, readonly) id device;
@property (nonatomic, readonly) NSUInteger cachedGlyphCount;
@property (nonatomic, readonly) NSUInteger atlasTexelsUsed;
@property (nonatomic, readonly) NSUInteger atlasCapacityTexels;
@property (nonatomic, readonly) BOOL atlasResetPending;
@property (nonatomic, readonly) uint32_t vertexBufferRingSlot;
@property (nonatomic, readonly) NSUInteger queuedVertexCount;

- (instancetype)initWithDevice:(id)mtlDevice pixelFormat:(NSUInteger)pixelFormat;
- (void)beginFrameWithViewportWidth:(uint32_t)vpW height:(uint32_t)vpH;
- (void)enqueueLine:(CTLineRef)line
            originX:(float)devOriginX
            originY:(float)devOriginY
              scale:(float)scaleFactor
               rgba:(const float [4])rgba
           clipRect:(CGRect)devClipRect;
- (BOOL)encodeIntoRenderEncoder:(id)renderEncoder;
- (void)clearFrame;
- (void)setAtlasCapacityTexelsForTesting:(uint32_t)capTexels;
@end

/* Lightweight per-frame sink attached to a CGContext so CTLineDraw routes to GPU Slug! */
@interface KidoCTMetalSlugSink : NSObject
@property (nonatomic, retain) KidoCTMetalSlugRenderer *renderer;
@property (nonatomic) float scaleFactor;
@property (nonatomic) uint32_t targetHeightPx;
- (instancetype)initWithRenderer:(KidoCTMetalSlugRenderer *)renderer
                     scaleFactor:(float)scaleFactor
                  targetHeightPx:(uint32_t)targetHeightPx;
@end
#endif

#ifdef __cplusplus
}
#endif
