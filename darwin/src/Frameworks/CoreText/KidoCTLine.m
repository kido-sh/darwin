/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoCTInternal.h"

#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

enum {
    kKctTypeRun  = 0x4B435403u,
    kKctTypeLine = 0x4B435404u,
};

@interface NSObject (KidoCTBridgedAppKit)
- (CTFontRef)kidoCTFontRef;
- (CGColorRef)CGColor;
@end

/* --- KidoCTRun --- */

@implementation KidoCTRun

- (CFTypeID)_cfTypeID { return kKctTypeRun; }

- (void)dealloc
{
    KCT_RELEASE(_font);
    KCT_RELEASE(_attributes);
    free(_glyphs);
    free(_positions);
    free(_advances);
    free(_stringIndices);
    KCT_SUPER_DEALLOC();
}

@end

/* --- KidoCTLine --- */

@implementation KidoCTLine

- (CFTypeID)_cfTypeID { return kKctTypeLine; }

- (void)dealloc
{
    KCT_RELEASE(_runs);
    KCT_SUPER_DEALLOC();
}

@end

/* --- CPU Analytic Rasterizer Fallback via HarfBuzz 15+ hb-raster (Zero FreeType!) --- */

void KidoCTRasterizeGlyphsCPU(CGContextRef ctx,
                              KidoCTFont *font,
                              const CGGlyph *glyphs,
                              const CGPoint *positions,
                              size_t count,
                              const float rgba[4])
{
    if (!ctx || !font || !font->_hbFont || !glyphs || !positions || count == 0u)
        return;

    CGAffineTransform ctm = CGContextGetCTM(ctx);
    CGPoint textPos = CGContextGetTextPosition(ctx);
    double sx = hypot(ctm.a, ctm.b);
    double sy = hypot(ctm.c, ctm.d);
    if (sx < 1e-4) sx = 1.0;
    if (sy < 1e-4) sy = 1.0;

    float scaleX = (float)([font scaleToPoints] * sx);
    float scaleY = (float)([font scaleToPoints] * sy);
    if (scaleX <= 0.0f || scaleY <= 0.0f) return;

    hb_raster_draw_t *rdraw = hb_raster_draw_create_or_fail();
    if (!rdraw) return;
    hb_raster_draw_set_transform(rdraw, scaleX, 0.0f, 0.0f, scaleY, 0.0f, 0.0f);

    size_t ctxH = CGBitmapContextGetHeight(ctx);

    for (size_t i = 0; i < count; i++) {
        CGGlyph gid = glyphs[i];
        if (gid == 0u) continue;

        hb_raster_draw_clear(rdraw);
        hb_raster_draw_glyph(rdraw, font->_hbFont, (hb_codepoint_t)gid);
        hb_raster_image_t *img = hb_raster_draw_render(rdraw);
        if (!img) continue;

        hb_raster_extents_t ext;
        hb_raster_image_get_extents(img, &ext);
        const uint8_t *buf = hb_raster_image_get_buffer(img);

        if (buf && ext.width > 0u && ext.height > 0u) {
            CGPoint userPt = CGPointMake(textPos.x + positions[i].x,
                                         textPos.y + positions[i].y);
            CGPoint devPt = CGPointApplyAffineTransform(userPt, ctm);
            double baseX = devPt.x;
            double baseY = (double)ctxH - devPt.y;

            int32_t dstX = (int32_t)llround(baseX) + ext.x_origin;
            int32_t dstYTop = (int32_t)llround(baseY) - (ext.y_origin + (int32_t)ext.height);

            /* Flip Y-up hb_raster image rows into top-down CGBitmapContext rows. */
            for (unsigned int r = 0u; r < ext.height; r++) {
                const uint8_t *srcRow = buf + (size_t)(ext.height - 1u - r) * (size_t)ext.stride;
                KidoCGContextBlendA8Mask(ctx, dstX, dstYTop + (int32_t)r,
                                         (int32_t)ext.width, 1, srcRow, (int32_t)ext.stride, rgba);
            }
        }
        hb_raster_draw_recycle_image(rdraw, img);
    }

    hb_raster_draw_destroy(rdraw);
}

static void kct_cg_glyph_callback(CGContextRef ctx,
                                  CGFontRef cgFont,
                                  CGFloat fontSize,
                                  const CGGlyph *glyphs,
                                  const CGPoint *positions,
                                  size_t count)
{
    KidoCTFont *f = KidoCTFontForCGFont(cgFont, fontSize > 0.0 ? fontSize : 13.0);
    float rgba[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    KidoCGContextGetFillRGBA(ctx, rgba);
    KidoCTRasterizeGlyphsCPU(ctx, f, glyphs, positions, count, rgba);
    KCT_RELEASE(f);
}

__attribute__((constructor))
static void kct_register_cg_bridge(void)
{
    KidoCGRegisterGlyphDrawCallback(kct_cg_glyph_callback);
}

/* --- Attribute Extraction Helpers --- */

static KidoCTFont *kct_extract_font(NSDictionary *attrs)
{
    id fobj = attrs ? attrs[KCT_BRIDGE(NSString *, kCTFontAttributeName)] : nil;
    if (fobj) {
        KidoCTFont *unwrapped = KidoCTUnwrapFont(KCT_BRIDGE(CTFontRef, fobj));
        if (unwrapped)
            return KCT_RETAIN(unwrapped);
    }
    return KidoCTFontCreateForSlot(KCT_SLOT_SANS, 13.0, 400.0f);
}

static BOOL kct_extract_color(NSDictionary *attrs, float outRGBA[4])
{
    if (!attrs) return NO;
    id useCtx = attrs[KCT_BRIDGE(NSString *, kCTForegroundColorFromContextAttributeName)];
    if ([useCtx isKindOfClass:[NSNumber class]] && [useCtx boolValue])
        return NO;

    id cobj = attrs[KCT_BRIDGE(NSString *, kCTForegroundColorAttributeName)];
    if (!cobj) cobj = attrs[@"NSColor"];
    if (!cobj) return NO;

    CGColorRef cg = NULL;
    if (CFGetTypeID((__bridge CFTypeRef)cobj) == CGColorGetTypeID()) {
        cg = (__bridge CGColorRef)cobj;
    } else if ([cobj respondsToSelector:@selector(CGColor)]) {
        cg = [cobj CGColor];
    }
    if (!cg) return NO;

    size_t n = CGColorGetNumberOfComponents(cg);
    const CGFloat *comps = CGColorGetComponents(cg);
    if (!comps || n == 0u) return NO;
    if (n == 2u) {
        outRGBA[0] = outRGBA[1] = outRGBA[2] = (float)comps[0];
        outRGBA[3] = (float)comps[1];
    } else if (n >= 4u) {
        outRGBA[0] = (float)comps[0];
        outRGBA[1] = (float)comps[1];
        outRGBA[2] = (float)comps[2];
        outRGBA[3] = (float)comps[3];
    } else {
        outRGBA[0] = outRGBA[1] = outRGBA[2] = 0.0f;
        outRGBA[3] = 1.0f;
    }
    return YES;
}

static BOOL kct_string_has_kana(NSString *s)
{
    NSUInteger n = s.length;
    for (NSUInteger i = 0u; i < n; i++) {
        unichar c = [s characterAtIndex:i];
        if ((c >= 0x3040u && c <= 0x30FFu) || (c >= 0x31F0u && c <= 0x31FFu))
            return YES;
    }
    return NO;
}

static KidoCTRun *kct_shape_subrun(NSString *fullStr,
                                   NSRange subRange,
                                   KidoCTFont *font,
                                   NSDictionary *attrs,
                                   CGFloat *ioPenX,
                                   BOOL hasColor,
                                   const float colorRGBA[4])
{
    if (!font || !font->_hbFont || subRange.length == 0u)
        return nil;
    if (subRange.length > (NSUInteger)INT_MAX)
        subRange.length = (NSUInteger)INT_MAX;

    size_t u16Bytes = 0u;
    if (__builtin_mul_overflow(subRange.length, sizeof(unichar), &u16Bytes))
        return nil;
    unichar *u16 = (unichar *)malloc(u16Bytes);
    if (!u16) return nil;
    [fullStr getCharacters:u16 range:subRange];

    hb_buffer_t *buf = hb_buffer_create();
    hb_buffer_add_utf16(buf, u16, (int)subRange.length, 0u, (int)subRange.length);
    hb_buffer_guess_segment_properties(buf);
    hb_shape(font->_hbFont, buf, NULL, 0u);
    free(u16);

    unsigned int gcount = 0u;
    const hb_glyph_info_t *infos = hb_buffer_get_glyph_infos(buf, &gcount);
    const hb_glyph_position_t *poss = hb_buffer_get_glyph_positions(buf, NULL);

    KidoCTRun *run = [[KidoCTRun alloc] init];
    run->_font = KCT_RETAIN(font);
    NSMutableDictionary *runAttrs = attrs ? [attrs mutableCopy] : [[NSMutableDictionary alloc] init];
    runAttrs[KCT_BRIDGE(NSString *, kCTFontAttributeName)] = font;
    run->_attributes = runAttrs;
    run->_stringRange = CFRangeMake((CFIndex)subRange.location, (CFIndex)subRange.length);
    run->_glyphCount = (CFIndex)gcount;
    run->_ascent = font->_ascent;
    run->_descent = font->_descent;
    run->_leading = font->_leading;
    run->_hasColor = hasColor;
    if (hasColor)
        memcpy(run->_colorRGBA, colorRGBA, 4u * sizeof(float));

    double scale = (double)[font scaleToPoints];
    double penX = (double)(*ioPenX);
    double startPenX = penX;

    if (gcount > 0u) {
        run->_glyphs = (CGGlyph *)calloc(gcount, sizeof(CGGlyph));
        run->_positions = (CGPoint *)calloc(gcount, sizeof(CGPoint));
        run->_advances = (CGSize *)calloc(gcount, sizeof(CGSize));
        run->_stringIndices = (CFIndex *)calloc(gcount, sizeof(CFIndex));
        if (!run->_glyphs || !run->_positions || !run->_advances || !run->_stringIndices) {
            run->_glyphCount = 0;
            hb_buffer_destroy(buf);
            KCT_RELEASE(run);
            return nil;
        }
        for (unsigned int i = 0u; i < gcount; i++) {
            run->_glyphs[i] = (CGGlyph)infos[i].codepoint;
            double ox = (double)poss[i].x_offset * scale;
            double oy = (double)poss[i].y_offset * scale;
            double ax = (double)poss[i].x_advance * scale;
            double ay = (double)poss[i].y_advance * scale;
            run->_positions[i] = CGPointMake(penX + ox, oy);
            run->_advances[i] = CGSizeMake(ax, ay);
            run->_stringIndices[i] = (CFIndex)(subRange.location + infos[i].cluster);
            penX += ax;
        }
    }

    run->_width = (CGFloat)(penX - startPenX);
    *ioPenX = (CGFloat)penX;
    hb_buffer_destroy(buf);
    return KCT_AUTORELEASE(run);
}

/* --- Public CTRun C ABI --- */

CFTypeID CTRunGetTypeID(void) { return kKctTypeRun; }

CFIndex CTRunGetGlyphCount(CTRunRef run)
{
    KidoCTRun *r = KCT_BRIDGE(KidoCTRun *, run);
    return r ? r->_glyphCount : 0;
}

CFDictionaryRef CTRunGetAttributes(CTRunRef run)
{
    KidoCTRun *r = KCT_BRIDGE(KidoCTRun *, run);
    return r ? KCT_BRIDGE(CFDictionaryRef, r->_attributes) : NULL;
}

CFRange CTRunGetStringRange(CTRunRef run)
{
    KidoCTRun *r = KCT_BRIDGE(KidoCTRun *, run);
    return r ? r->_stringRange : CFRangeMake(0, 0);
}

const CGGlyph *CTRunGetGlyphsPtr(CTRunRef run)
{
    KidoCTRun *r = KCT_BRIDGE(KidoCTRun *, run);
    return r ? r->_glyphs : NULL;
}

static void kct_clamp_range(CFIndex total, CFRange *r)
{
    if (total < 0) total = 0;
    if (r->location < 0) r->location = 0;
    if (r->location > total) r->location = total;
    if (r->length <= 0 || r->length > total - r->location)
        r->length = total - r->location;
}

void CTRunGetGlyphs(CTRunRef run, CFRange range, CGGlyph *buffer)
{
    KidoCTRun *r = KCT_BRIDGE(KidoCTRun *, run);
    if (!r || !buffer || r->_glyphCount <= 0) return;
    kct_clamp_range(r->_glyphCount, &range);
    if (range.length > 0)
        memcpy(buffer, r->_glyphs + range.location, (size_t)range.length * sizeof(CGGlyph));
}

const CGPoint *CTRunGetPositionsPtr(CTRunRef run)
{
    KidoCTRun *r = KCT_BRIDGE(KidoCTRun *, run);
    return r ? r->_positions : NULL;
}

void CTRunGetPositions(CTRunRef run, CFRange range, CGPoint *buffer)
{
    KidoCTRun *r = KCT_BRIDGE(KidoCTRun *, run);
    if (!r || !buffer || r->_glyphCount <= 0) return;
    kct_clamp_range(r->_glyphCount, &range);
    if (range.length > 0)
        memcpy(buffer, r->_positions + range.location, (size_t)range.length * sizeof(CGPoint));
}

const CGSize *CTRunGetAdvancesPtr(CTRunRef run)
{
    KidoCTRun *r = KCT_BRIDGE(KidoCTRun *, run);
    return r ? r->_advances : NULL;
}

void CTRunGetAdvances(CTRunRef run, CFRange range, CGSize *buffer)
{
    KidoCTRun *r = KCT_BRIDGE(KidoCTRun *, run);
    if (!r || !buffer || r->_glyphCount <= 0) return;
    kct_clamp_range(r->_glyphCount, &range);
    if (range.length > 0)
        memcpy(buffer, r->_advances + range.location, (size_t)range.length * sizeof(CGSize));
}

const CFIndex *CTRunGetStringIndicesPtr(CTRunRef run)
{
    KidoCTRun *r = KCT_BRIDGE(KidoCTRun *, run);
    return r ? r->_stringIndices : NULL;
}

void CTRunGetStringIndices(CTRunRef run, CFRange range, CFIndex *buffer)
{
    KidoCTRun *r = KCT_BRIDGE(KidoCTRun *, run);
    if (!r || !buffer || r->_glyphCount <= 0) return;
    kct_clamp_range(r->_glyphCount, &range);
    if (range.length > 0)
        memcpy(buffer, r->_stringIndices + range.location, (size_t)range.length * sizeof(CFIndex));
}

double CTRunGetTypographicBounds(CTRunRef run,
                                 CFRange range,
                                 CGFloat *ascent,
                                 CGFloat *descent,
                                 CGFloat *leading)
{
    KidoCTRun *r = KCT_BRIDGE(KidoCTRun *, run);
    if (!r) {
        if (ascent) *ascent = 0.0;
        if (descent) *descent = 0.0;
        if (leading) *leading = 0.0;
        return 0.0;
    }
    if (ascent) *ascent = r->_ascent;
    if (descent) *descent = r->_descent;
    if (leading) *leading = r->_leading;
    kct_clamp_range(r->_glyphCount, &range);
    double w = 0.0;
    for (CFIndex i = range.location; i < range.location + range.length; i++)
        w += (double)r->_advances[i].width;
    return w;
}

void CTRunDraw(CTRunRef run, CGContextRef context, CFRange range)
{
    KidoCTRun *r = KCT_BRIDGE(KidoCTRun *, run);
    if (!r || !context || r->_glyphCount <= 0) return;
    kct_clamp_range(r->_glyphCount, &range);
    if (range.length <= 0) return;

    float rgba[4];
    if (r->_hasColor)
        memcpy(rgba, r->_colorRGBA, sizeof(rgba));
    else
        KidoCGContextGetFillRGBA(context, rgba);

    KidoCTRasterizeGlyphsCPU(context, r->_font,
                             r->_glyphs + range.location,
                             r->_positions + range.location,
                             (size_t)range.length, rgba);
}

/* --- Public CTLine C ABI --- */

CFTypeID CTLineGetTypeID(void) { return kKctTypeLine; }

CTLineRef CTLineCreateWithAttributedString(CFAttributedStringRef attrString)
{
    KidoCTLine *line = [[KidoCTLine alloc] init];
    NSMutableArray *runs = [NSMutableArray array];

    if (attrString) {
        NSAttributedString *nsAttr = KCT_BRIDGE(NSAttributedString *, attrString);
        NSString *str = [nsAttr string];
        NSUInteger totalLen = str.length;
        line->_stringRange = CFRangeMake(0, (CFIndex)totalLen);

        BOOL preferJP = kct_string_has_kana(str);
        CGFloat penX = 0.0;
        NSUInteger idx = 0u;

        while (idx < totalLen) {
            NSRange effRange = NSMakeRange(0, 0);
            NSDictionary *attrs = [nsAttr attributesAtIndex:idx effectiveRange:&effRange];
            NSUInteger segEnd = effRange.location + effRange.length;
            if (segEnd <= idx) segEnd = totalLen;

            KidoCTFont *baseFont = kct_extract_font(attrs);
            float colorRGBA[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
            BOOL hasColor = kct_extract_color(attrs, colorRGBA);

            /* Sub-itemize by actual HarfBuzz glyph coverage (EN + ZH + JA seamlessly). */
            NSUInteger subStart = idx;
            KidoCTFont *curFont = nil;
            NSUInteger pos = idx;

            while (pos < segEnd) {
                NSUInteger cpStart = pos;
                unichar c1 = [str characterAtIndex:pos++];
                uint32_t cp = c1;
                if (c1 >= 0xD800u && c1 <= 0xDBFFu && pos < segEnd) {
                    unichar c2 = [str characterAtIndex:pos];
                    if (c2 >= 0xDC00u && c2 <= 0xDFFFu) {
                        cp = 0x10000u + (((uint32_t)(c1 - 0xD800u) << 10) | (uint32_t)(c2 - 0xDC00u));
                        pos++;
                    }
                }

                KidoCTFont *resolved = KidoCTFontResolveFallback(baseFont, cp, preferJP);
                BOOL sameFont = (curFont && resolved &&
                                 curFont->_faceKey == resolved->_faceKey &&
                                 curFont->_weightBucket == resolved->_weightBucket &&
                                 fabs(curFont->_size - resolved->_size) < 1e-3);
                if (!curFont) {
                    curFont = resolved; /* takes +1 */
                    subStart = cpStart;
                } else if (!sameFont) {
                    KidoCTRun *r = kct_shape_subrun(str, NSMakeRange(subStart, cpStart - subStart),
                                                    curFont, attrs, &penX, hasColor, colorRGBA);
                    if (r) [runs addObject:r];
                    KCT_RELEASE(curFont);
                    curFont = resolved; /* takes +1 */
                    subStart = cpStart;
                } else {
                    KCT_RELEASE(resolved);
                }
            }

            if (curFont && segEnd > subStart) {
                KidoCTRun *r = kct_shape_subrun(str, NSMakeRange(subStart, segEnd - subStart),
                                                curFont, attrs, &penX, hasColor, colorRGBA);
                if (r) [runs addObject:r];
            }
            KCT_RELEASE(curFont);
            KCT_RELEASE(baseFont);
            idx = segEnd;
        }
        line->_width = penX;
    }

    line->_runs = [runs copy];
    CFIndex totalGlyphs = 0;
    CGFloat maxAsc = 0.0, maxDesc = 0.0, maxLead = 0.0;
    for (KidoCTRun *r in line->_runs) {
        totalGlyphs += r->_glyphCount;
        if (r->_ascent > maxAsc) maxAsc = r->_ascent;
        if (r->_descent > maxDesc) maxDesc = r->_descent;
        if (r->_leading > maxLead) maxLead = r->_leading;
    }
    line->_glyphCount = totalGlyphs;
    line->_ascent = maxAsc;
    line->_descent = maxDesc;
    line->_leading = maxLead;

    return (CTLineRef)KCT_BRIDGE_RETAIN(line);
}

CFIndex CTLineGetGlyphCount(CTLineRef line)
{
    KidoCTLine *l = KCT_BRIDGE(KidoCTLine *, line);
    return l ? l->_glyphCount : 0;
}

CFArrayRef CTLineGetGlyphRuns(CTLineRef line)
{
    KidoCTLine *l = KCT_BRIDGE(KidoCTLine *, line);
    return l ? KCT_BRIDGE(CFArrayRef, l->_runs) : NULL;
}

CFRange CTLineGetStringRange(CTLineRef line)
{
    KidoCTLine *l = KCT_BRIDGE(KidoCTLine *, line);
    return l ? l->_stringRange : CFRangeMake(0, 0);
}

double CTLineGetTypographicBounds(CTLineRef line,
                                  CGFloat *ascent,
                                  CGFloat *descent,
                                  CGFloat *leading)
{
    KidoCTLine *l = KCT_BRIDGE(KidoCTLine *, line);
    if (!l) {
        if (ascent) *ascent = 0.0;
        if (descent) *descent = 0.0;
        if (leading) *leading = 0.0;
        return 0.0;
    }
    if (ascent) *ascent = l->_ascent;
    if (descent) *descent = l->_descent;
    if (leading) *leading = l->_leading;
    return (double)l->_width;
}

CGRect CTLineGetBoundsWithOptions(CTLineRef line, CTLineBoundsOptions options)
{
    (void)options;
    CGFloat asc = 0.0, desc = 0.0, lead = 0.0;
    double w = CTLineGetTypographicBounds(line, &asc, &desc, &lead);
    return CGRectMake(0.0, -desc, (CGFloat)w, asc + desc);
}

CGFloat CTLineGetOffsetForStringIndex(CTLineRef line, CFIndex charIndex, CGFloat *secondaryOffset)
{
    KidoCTLine *l = KCT_BRIDGE(KidoCTLine *, line);
    CGFloat x = 0.0;
    if (l) {
        BOOL found = NO;
        for (KidoCTRun *r in l->_runs) {
            for (CFIndex i = 0; i < r->_glyphCount; i++) {
                if (r->_stringIndices[i] >= charIndex) {
                    x = r->_positions[i].x;
                    found = YES;
                    break;
                }
            }
            if (found) break;
        }
        if (!found) x = l->_width;
    }
    if (secondaryOffset) *secondaryOffset = x;
    return x;
}

CFIndex CTLineGetStringIndexForPosition(CTLineRef line, CGPoint position)
{
    KidoCTLine *l = KCT_BRIDGE(KidoCTLine *, line);
    if (!l) return 0;
    CFIndex bestIdx = l->_stringRange.location + l->_stringRange.length;
    for (KidoCTRun *r in l->_runs) {
        for (CFIndex i = 0; i < r->_glyphCount; i++) {
            CGFloat mid = r->_positions[i].x + r->_advances[i].width * 0.5;
            if (position.x <= mid)
                return r->_stringIndices[i];
        }
    }
    return bestIdx;
}

void CTLineDraw(CTLineRef line, CGContextRef context)
{
    KidoCTLine *l = KCT_BRIDGE(KidoCTLine *, line);
    if (!l || !context) return;

    float fillRGBA[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    KidoCGContextGetFillRGBA(context, fillRGBA);
    float ctxAlpha = (float)KidoCGContextGetAlpha(context);
    fillRGBA[3] *= ctxAlpha;

    /* Primary GPU Path: route to HarfBuzz 15+ hb-gpu Slug Metal MSL when attached! */
    id sinkObj = KidoCGContextGetMetalTextSink(context);
    if (sinkObj && [sinkObj isKindOfClass:[KidoCTMetalSlugSink class]]) {
        KidoCTMetalSlugSink *sink = (KidoCTMetalSlugSink *)sinkObj;
        if (sink.renderer) {
            CGAffineTransform ctm = CGContextGetCTM(context);
            CGPoint textPos = CGContextGetTextPosition(context);
            CGPoint devPt = CGPointApplyAffineTransform(textPos, ctm);
            float scale = (float)hypot(ctm.a, ctm.b);
            if (scale < 1e-4f) scale = sink.scaleFactor > 0.0f ? sink.scaleFactor : 1.0f;
            uint32_t hPx = sink.targetHeightPx > 0u ? sink.targetHeightPx
                                                    : (uint32_t)CGBitmapContextGetHeight(context);
            float devY = (float)hPx - (float)devPt.y;
            CGRect devClip = KidoCGContextGetDeviceClipRect(context);
            [sink.renderer enqueueLine:line
                               originX:(float)devPt.x
                               originY:devY
                                 scale:scale
                                  rgba:fillRGBA
                              clipRect:devClip];
            return;
        }
    }

    /* Fallback CPU Path: HarfBuzz 15+ hb-raster analytic coverage into CGBitmapContext. */
    for (KidoCTRun *r in l->_runs) {
        if (r->_glyphCount <= 0) continue;
        float rgba[4];
        if (r->_hasColor) {
            rgba[0] = r->_colorRGBA[0];
            rgba[1] = r->_colorRGBA[1];
            rgba[2] = r->_colorRGBA[2];
            rgba[3] = r->_colorRGBA[3] * ctxAlpha;
        } else {
            memcpy(rgba, fillRGBA, sizeof(rgba));
        }
        KidoCTRasterizeGlyphsCPU(context, r->_font, r->_glyphs, r->_positions,
                                 (size_t)r->_glyphCount, rgba);
    }
}
