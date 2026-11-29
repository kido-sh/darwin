/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoCTInternal.h"

#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

enum {
    kKctTypeRun        = 0x4B435403u,
    kKctTypeLine       = 0x4B435404u,
    kKctTypeTypesetter = 0x4B435406u,
    kKctMaxGlyphDim    = 4096u,
    kKctMaxFeatures    = 64u,
};

const CFStringRef kCTTypesetterOptionForcedEmbeddingLevel = CFSTR("CTTypesetterOptionForcedEmbeddingLevel");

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

/* --- KidoCTTypesetter --- */

@implementation KidoCTTypesetter

- (CFTypeID)_cfTypeID { return kKctTypeTypesetter; }

- (void)dealloc
{
    KCT_RELEASE(_attrString);
    KCT_SUPER_DEALLOC();
}

@end

/* --- Thread-Local Reusable HarfBuzz 15+ hb-raster Context (Zero Alloc/Glyph) --- */

typedef struct kct_tls_raster {
    hb_raster_draw_t *draw;
    hb_raster_paint_t *paint;
} kct_tls_raster_t;

static pthread_key_t gKctRasterKey;
static pthread_once_t gKctRasterOnce = PTHREAD_ONCE_INIT;
static kct_tls_raster_t *gKctMainRaster = NULL;
static pthread_mutex_t gKctRasterMainLock = PTHREAD_MUTEX_INITIALIZER;

static void kct_tls_raster_destroy(void *ptr)
{
    kct_tls_raster_t *r = (kct_tls_raster_t *)ptr;
    if (!r) return;
    pthread_mutex_lock(&gKctRasterMainLock);
    if (gKctMainRaster == r)
        gKctMainRaster = NULL;
    pthread_mutex_unlock(&gKctRasterMainLock);
    if (r->draw) hb_raster_draw_destroy(r->draw);
    if (r->paint) hb_raster_paint_destroy(r->paint);
    free(r);
}

__attribute__((destructor))
static void kct_tls_raster_fini(void)
{
    pthread_mutex_lock(&gKctRasterMainLock);
    kct_tls_raster_t *r = gKctMainRaster;
    gKctMainRaster = NULL;
    pthread_mutex_unlock(&gKctRasterMainLock);
    if (r) {
        if (r->draw) hb_raster_draw_destroy(r->draw);
        if (r->paint) hb_raster_paint_destroy(r->paint);
        free(r);
    }
}

static void kct_tls_raster_init_key(void)
{
    pthread_key_create(&gKctRasterKey, kct_tls_raster_destroy);
}

static kct_tls_raster_t *kct_tls_raster_get(void)
{
    pthread_once(&gKctRasterOnce, kct_tls_raster_init_key);
    kct_tls_raster_t *r = (kct_tls_raster_t *)pthread_getspecific(gKctRasterKey);
    if (!r) {
        r = (kct_tls_raster_t *)calloc(1u, sizeof(kct_tls_raster_t));
        if (!r) return NULL;
        r->draw = hb_raster_draw_create_or_fail();
        if (!r->draw) {
            free(r);
            return NULL;
        }
        pthread_setspecific(gKctRasterKey, r);
        if (pthread_main_np() != 0) {
            pthread_mutex_lock(&gKctRasterMainLock);
            gKctMainRaster = r;
            pthread_mutex_unlock(&gKctRasterMainLock);
        }
    }
    return r;
}

static inline uint8_t kct_u8_ch(float v)
{
    int iv = (int)((v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v)) * 255.0f + 0.5f);
    return (uint8_t)(iv < 0 ? 0 : (iv > 255 ? 255 : iv));
}

/* --- CPU Analytic Rasterizer via HarfBuzz 15+ hb-raster (Zero FreeType!) --- */

void KidoCTRasterizeGlyphsCPU(CGContextRef ctx,
                              KidoCTFont *font,
                              const CGGlyph *glyphs,
                              const CGPoint *positions,
                              size_t count,
                              const float rgba[4])
{
    if (!ctx || !font || !font->_hbFont || !glyphs || !positions || count == 0u || !rgba)
        return;
    if (KidoCGContextGetTextDrawingMode(ctx) == kCGTextInvisible)
        return;

    size_t ctxW = CGBitmapContextGetWidth(ctx);
    size_t ctxH = CGBitmapContextGetHeight(ctx);
    if (ctxW == 0u || ctxH == 0u)
        return;

    CGAffineTransform ctm = CGContextGetCTM(ctx);
    CGPoint textPos = CGContextGetTextPosition(ctx);
    CGAffineTransform M = CGAffineTransformConcat(font->_matrix, ctm);
    double ptScale = (double)[font scaleToPoints];
    if (!isfinite(ptScale) || ptScale <= 0.0)
        return;

    double xxD = M.a * ptScale;
    double yxD = M.b * ptScale;
    double xyD = M.c * ptScale;
    double yyD = M.d * ptScale;
    if (!isfinite(xxD) || !isfinite(yxD) || !isfinite(xyD) || !isfinite(yyD))
        return;
    double sx = hypot(xxD, yxD);
    double sy = hypot(xyD, yyD);
    if (sx < 1e-6 || sy < 1e-6 || sx > 4096.0 || sy > 4096.0)
        return;
    if (fabs(xxD * yyD - xyD * yxD) < 1e-12)
        return;

    float xx = (float)xxD;
    float yx = (float)yxD;
    float xy = (float)xyD;
    float yy = (float)yyD;

    kct_tls_raster_t *tls = kct_tls_raster_get();
    if (!tls || !tls->draw)
        return;
    hb_raster_draw_t *rdraw = tls->draw;

    uint32_t rflags = KidoCGContextGetTextRenderFlags(ctx);
    BOOL useSubpixPos = (rflags & kKcgTxtFlagSubpixPos) != 0u;
    BOOL useSubpixQuant = (rflags & kKcgTxtFlagSubpixQuant) != 0u;
    BOOL tryColor = ((font->_symbolicTraits & kCTFontTraitColorGlyphs) != 0u) &&
                    (CGBitmapContextGetBytesPerRow(ctx) >= ctxW * 4u);

    for (size_t i = 0; i < count; i++) {
        CGGlyph gid = glyphs[i];
        if (gid == 0u) continue;

        CGPoint userPt = CGPointMake(textPos.x + positions[i].x,
                                     textPos.y + positions[i].y);
        CGPoint devPt = CGPointApplyAffineTransform(userPt, ctm);
        if (!isfinite(devPt.x) || !isfinite(devPt.y) ||
            fabs(devPt.x) > 1048576.0 || fabs(devPt.y) > 1048576.0) {
            continue;
        }

        int32_t intX = 0;
        int32_t intY = 0;
        float fracX = 0.0f;
        float fracY = 0.0f;
        if (useSubpixPos) {
            double fx = floor(devPt.x);
            double fy = floor(devPt.y);
            intX = (int32_t)fx;
            intY = (int32_t)fy;
            fracX = (float)(devPt.x - fx);
            fracY = (float)(devPt.y - fy);
            if (useSubpixQuant) {
                fracX = floorf(fracX * 4.0f + 0.5f) * 0.25f;
                fracY = floorf(fracY * 4.0f + 0.5f) * 0.25f;
                if (fracX >= 1.0f) { fracX = 0.0f; intX += 1; }
                if (fracY >= 1.0f) { fracY = 0.0f; intY += 1; }
            }
        } else {
            intX = (int32_t)llround(devPt.x);
            intY = (int32_t)llround(devPt.y);
        }

        if (tryColor) {
            if (!tls->paint)
                tls->paint = hb_raster_paint_create_or_fail();
            if (tls->paint) {
                hb_raster_paint_clear(tls->paint);
                hb_raster_paint_set_transform(tls->paint, xx, yx, xy, yy, fracX, fracY);
                hb_color_t fg = HB_COLOR(kct_u8_ch(rgba[2]), kct_u8_ch(rgba[1]),
                                         kct_u8_ch(rgba[0]), kct_u8_ch(rgba[3]));
                hb_raster_paint_set_foreground(tls->paint, fg);
                if (hb_raster_paint_glyph_or_fail(tls->paint, font->_hbFont,
                                                  (hb_codepoint_t)gid)) {
                    hb_raster_image_t *cimg = hb_raster_paint_render(tls->paint);
                    if (cimg) {
                        hb_raster_extents_t cext;
                        hb_raster_image_get_extents(cimg, &cext);
                        const uint8_t *cbuf = hb_raster_image_get_buffer(cimg);
                        if (cbuf && cext.width > 0u && cext.height > 0u &&
                            cext.width <= kKctMaxGlyphDim && cext.height <= kKctMaxGlyphDim) {
                            int64_t dstX64 = (int64_t)intX + (int64_t)cext.x_origin;
                            int64_t dstY64 = (int64_t)ctxH - ((int64_t)intY + (int64_t)cext.y_origin + (int64_t)cext.height);
                            if (dstX64 >= (int64_t)(INT32_MIN / 2) && dstX64 <= (int64_t)(INT32_MAX / 2) &&
                                dstY64 >= (int64_t)(INT32_MIN / 2) && dstY64 <= (int64_t)(INT32_MAX / 2)) {
                                KidoCGContextBlendBGRA32Flipped(ctx, (int32_t)dstX64, (int32_t)dstY64,
                                                                (int32_t)cext.width, (int32_t)cext.height,
                                                                cbuf, (int32_t)cext.stride, true);
                            }
                            hb_raster_paint_recycle_image(tls->paint, cimg);
                            continue;
                        }
                        hb_raster_paint_recycle_image(tls->paint, cimg);
                    }
                }
            }
        }

        hb_raster_draw_clear(rdraw);
        hb_raster_draw_set_transform(rdraw, xx, yx, xy, yy, fracX, fracY);
        if (!hb_raster_draw_glyph_or_fail(rdraw, font->_hbFont, (hb_codepoint_t)gid))
            continue;
        hb_raster_image_t *img = hb_raster_draw_render(rdraw);
        if (!img) continue;

        hb_raster_extents_t ext;
        hb_raster_image_get_extents(img, &ext);
        const uint8_t *buf = hb_raster_image_get_buffer(img);

        if (buf && ext.width > 0u && ext.height > 0u &&
            ext.width <= kKctMaxGlyphDim && ext.height <= kKctMaxGlyphDim) {
            int64_t dstX64 = (int64_t)intX + (int64_t)ext.x_origin;
            int64_t dstY64 = (int64_t)ctxH - ((int64_t)intY + (int64_t)ext.y_origin + (int64_t)ext.height);
            if (dstX64 >= (int64_t)(INT32_MIN / 2) && dstX64 <= (int64_t)(INT32_MAX / 2) &&
                dstY64 >= (int64_t)(INT32_MIN / 2) && dstY64 <= (int64_t)(INT32_MAX / 2)) {
                KidoCGContextBlendA8MaskFlipped(ctx,
                                                (int32_t)dstX64,
                                                (int32_t)dstY64,
                                                (int32_t)ext.width,
                                                (int32_t)ext.height,
                                                buf,
                                                (int32_t)ext.stride,
                                                true,
                                                rgba);
            }
        }
        hb_raster_draw_recycle_image(rdraw, img);
    }
}

void CTFontDrawGlyphs(CTFontRef font,
                      const CGGlyph *glyphs,
                      const CGPoint *positions,
                      size_t count,
                      CGContextRef context)
{
    KidoCTFont *f = KidoCTUnwrapFont(font);
    if (!f || !glyphs || !positions || count == 0u || !context)
        return;
    float rgba[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    KidoCGContextGetFillRGBA(context, rgba);
    KidoCTRasterizeGlyphsCPU(context, f, glyphs, positions, count, rgba);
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

/* --- Attribute & Feature Extraction Helpers --- */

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

static unsigned int kct_collect_hb_features(KidoCTFont *font,
                                            NSDictionary *attrs,
                                            hb_feature_t outFeats[kKctMaxFeatures])
{
    unsigned int nf = 0u;
    NSArray *sources[2] = {
        font ? font->_featureSettings : nil,
        attrs ? attrs[KCT_BRIDGE(NSString *, kCTFontFeatureSettingsAttribute)] : nil,
    };
    NSString *tagKey = KCT_BRIDGE(NSString *, kCTFontOpenTypeFeatureTag);
    NSString *valKey = KCT_BRIDGE(NSString *, kCTFontOpenTypeFeatureValue);

    for (int s = 0; s < 2; s++) {
        NSArray *list = sources[s];
        if (![list isKindOfClass:[NSArray class]]) continue;
        for (id item in list) {
            if (nf >= kKctMaxFeatures) break;
            if (![item isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *d = (NSDictionary *)item;
            id tagObj = d[tagKey];
            id valObj = d[valKey];
            if (![tagObj isKindOfClass:[NSString class]]) continue;
            const char *utf8 = [(NSString *)tagObj UTF8String];
            if (!utf8 || strlen(utf8) == 0u) continue;
            hb_tag_t tag = hb_tag_from_string(utf8, (int)strlen(utf8));
            if (tag == HB_TAG_NONE) continue;
            uint32_t val = [valObj isKindOfClass:[NSNumber class]] ? [(NSNumber *)valObj unsignedIntValue] : 1u;
            outFeats[nf].tag = tag;
            outFeats[nf].value = val;
            outFeats[nf].start = HB_FEATURE_GLOBAL_START;
            outFeats[nf].end = HB_FEATURE_GLOBAL_END;
            nf++;
        }
    }
    return nf;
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
                                   int forcedEmbeddingLevel,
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
    if (forcedEmbeddingLevel >= 0) {
        hb_buffer_set_direction(buf, (forcedEmbeddingLevel & 1) ? HB_DIRECTION_RTL : HB_DIRECTION_LTR);
    }

    hb_feature_t feats[kKctMaxFeatures];
    unsigned int nfeats = kct_collect_hb_features(font, attrs, feats);
    hb_shape(font->_hbFont, buf, nfeats > 0u ? feats : NULL, nfeats);
    free(u16);

    BOOL isRTL = (hb_buffer_get_direction(buf) == HB_DIRECTION_RTL);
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

    CTRunStatus status = kCTRunStatusNoStatus;
    if (isRTL)
        status |= kCTRunStatusRightToLeft;
    if (!CGAffineTransformIsIdentity(font->_matrix))
        status |= kCTRunStatusHasNonIdentityMatrix;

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
        BOOL nonMono = NO;
        for (unsigned int i = 0u; i < gcount; i++) {
            run->_glyphs[i] = (CGGlyph)infos[i].codepoint;
            double ox = (double)poss[i].x_offset * scale;
            double oy = (double)poss[i].y_offset * scale;
            double ax = (double)poss[i].x_advance * scale;
            double ay = (double)poss[i].y_advance * scale;
            run->_positions[i] = CGPointMake(penX + ox, oy);
            run->_advances[i] = CGSizeMake(ax, ay);
            CFIndex sidx = (CFIndex)(subRange.location + infos[i].cluster);
            run->_stringIndices[i] = sidx;
            if (i > 0u) {
                CFIndex prev = run->_stringIndices[i - 1u];
                if ((!isRTL && sidx < prev) || (isRTL && sidx > prev))
                    nonMono = YES;
            }
            penX += ax;
        }
        if (nonMono)
            status |= kCTRunStatusNonMonotonic;
    }

    run->_status = status;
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

CTRunStatus CTRunGetStatus(CTRunRef run)
{
    KidoCTRun *r = KCT_BRIDGE(KidoCTRun *, run);
    return r ? r->_status : kCTRunStatusNoStatus;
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

/* --- Public CTLine & CTTypesetter C ABI --- */

CFTypeID CTLineGetTypeID(void) { return kKctTypeLine; }

CTLineRef KidoCTLineCreateWithRangeAndLevel(CFAttributedStringRef attrString,
                                            CFRange range,
                                            int forcedEmbeddingLevel)
{
    KidoCTLine *line = [[KidoCTLine alloc] init];
    NSMutableArray *runs = [NSMutableArray array];

    if (attrString) {
        NSAttributedString *nsAttr = KCT_BRIDGE(NSAttributedString *, attrString);
        NSString *str = [nsAttr string];
        NSUInteger totalLen = str.length;
        NSUInteger startLoc = (range.location >= 0 && (NSUInteger)range.location <= totalLen)
                                  ? (NSUInteger)range.location
                                  : totalLen;
        NSUInteger sliceLen = (range.length > 0 && (NSUInteger)range.length <= totalLen - startLoc)
                                  ? (NSUInteger)range.length
                                  : (totalLen - startLoc);
        NSUInteger endLoc = startLoc + sliceLen;
        line->_stringRange = CFRangeMake((CFIndex)startLoc, (CFIndex)sliceLen);

        NSString *sliceStr = (sliceLen > 0u) ? [str substringWithRange:NSMakeRange(startLoc, sliceLen)] : @"";
        BOOL preferJP = kct_string_has_kana(sliceStr);
        CGFloat penX = 0.0;
        NSUInteger idx = startLoc;

        while (idx < endLoc) {
            NSRange effRange = NSMakeRange(0, 0);
            NSDictionary *attrs = [nsAttr attributesAtIndex:idx effectiveRange:&effRange];
            NSUInteger segEnd = effRange.location + effRange.length;
            if (segEnd <= idx) segEnd = endLoc;
            if (segEnd > endLoc) segEnd = endLoc;

            KidoCTFont *baseFont = kct_extract_font(attrs);
            float colorRGBA[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
            BOOL hasColor = kct_extract_color(attrs, colorRGBA);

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
                    curFont = resolved;
                    subStart = cpStart;
                } else if (!sameFont) {
                    KidoCTRun *r = kct_shape_subrun(str, NSMakeRange(subStart, cpStart - subStart),
                                                    curFont, attrs, forcedEmbeddingLevel,
                                                    &penX, hasColor, colorRGBA);
                    if (r) [runs addObject:r];
                    KCT_RELEASE(curFont);
                    curFont = resolved;
                    subStart = cpStart;
                } else {
                    KCT_RELEASE(resolved);
                }
            }

            if (curFont && segEnd > subStart) {
                KidoCTRun *r = kct_shape_subrun(str, NSMakeRange(subStart, segEnd - subStart),
                                                curFont, attrs, forcedEmbeddingLevel,
                                                &penX, hasColor, colorRGBA);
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

CTLineRef CTLineCreateWithAttributedString(CFAttributedStringRef attrString)
{
    return KidoCTLineCreateWithRangeAndLevel(attrString, CFRangeMake(0, 0), -1);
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

    /* Primary GPU Path: route to HarfBuzz 15+ hb-gpu Slug Metal MSL when attached! */
    id sinkObj = KidoCGContextGetMetalTextSink(context);
    if (sinkObj && [sinkObj isKindOfClass:[KidoCTMetalSlugSink class]]) {
        KidoCTMetalSlugSink *sink = (KidoCTMetalSlugSink *)sinkObj;
        if (sink.renderer) {
            float slugRGBA[4] = { fillRGBA[0], fillRGBA[1], fillRGBA[2], fillRGBA[3] * ctxAlpha };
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
                                  rgba:slugRGBA
                              clipRect:devClip];
            return;
        }
    }

    /* Fallback CPU Path: HarfBuzz 15+ hb-raster analytic coverage into CGBitmapContext. */
    for (KidoCTRun *r in l->_runs) {
        if (r->_glyphCount <= 0) continue;
        float rgba[4];
        if (r->_hasColor)
            memcpy(rgba, r->_colorRGBA, sizeof(rgba));
        else
            memcpy(rgba, fillRGBA, sizeof(rgba));
        KidoCTRasterizeGlyphsCPU(context, r->_font, r->_glyphs, r->_positions,
                                 (size_t)r->_glyphCount, rgba);
    }
}

/* --- CTTypesetter --- */

CFTypeID CTTypesetterGetTypeID(void) { return kKctTypeTypesetter; }

CTTypesetterRef CTTypesetterCreateWithAttributedStringAndOptions(CFAttributedStringRef string,
                                                                 CFDictionaryRef options)
{
    if (!string) return NULL;
    KidoCTTypesetter *ts = [[KidoCTTypesetter alloc] init];
    ts.attrString = KCT_BRIDGE(NSAttributedString *, string);
    ts.forcedEmbeddingLevel = -1;
    if (options) {
        NSDictionary *opt = KCT_BRIDGE(NSDictionary *, options);
        id lvl = opt[KCT_BRIDGE(NSString *, kCTTypesetterOptionForcedEmbeddingLevel)];
        if ([lvl isKindOfClass:[NSNumber class]])
            ts.forcedEmbeddingLevel = [(NSNumber *)lvl intValue];
    }
    return (CTTypesetterRef)KCT_BRIDGE_RETAIN(ts);
}

CTTypesetterRef CTTypesetterCreateWithAttributedString(CFAttributedStringRef string)
{
    return CTTypesetterCreateWithAttributedStringAndOptions(string, NULL);
}

CTLineRef CTTypesetterCreateLine(CTTypesetterRef typesetter, CFRange stringRange)
{
    KidoCTTypesetter *ts = KCT_BRIDGE(KidoCTTypesetter *, typesetter);
    if (!ts || !ts.attrString) return NULL;
    return KidoCTLineCreateWithRangeAndLevel(KCT_BRIDGE(CFAttributedStringRef, ts.attrString),
                                             stringRange,
                                             ts.forcedEmbeddingLevel);
}
