/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoCGInternal.h"
#import <Metal/Metal.h>

#include <math.h>
#include <stdlib.h>
#include <string.h>

enum {
    kKcgTypeContext   = 0x4B434707u,
    kKcgAaSamples     = 4,
    kKcgCurveSteps    = 16,
    kKcgRoundCapSteps = 8,
    kKcgMaxCross      = 512,
    kKcgMaxDim        = 16384u,
    kKcgMaxAlloc      = 256u * 1024u * 1024u,
};

static inline bool kcg_rect_finite(CGRect r)
{
    return isfinite(r.origin.x) && isfinite(r.origin.y) &&
           isfinite(r.size.width) && isfinite(r.size.height);
}

static inline void kcg_mark_dirty(KidoCGContext *ctx, int32_t x0, int32_t y0, int32_t x1, int32_t y1)
{
    if (!ctx) return;
    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x1 > (int32_t)ctx->_width) x1 = (int32_t)ctx->_width;
    if (y1 > (int32_t)ctx->_height) y1 = (int32_t)ctx->_height;
    if (x1 <= x0 || y1 <= y0) return;
    if (!ctx->_hasDirtyRect) {
        ctx->_hasDirtyRect = YES;
        ctx->_dirtyX0 = x0;
        ctx->_dirtyY0 = y0;
        ctx->_dirtyX1 = x1;
        ctx->_dirtyY1 = y1;
    } else {
        if (x0 < ctx->_dirtyX0) ctx->_dirtyX0 = x0;
        if (y0 < ctx->_dirtyY0) ctx->_dirtyY0 = y0;
        if (x1 > ctx->_dirtyX1) ctx->_dirtyX1 = x1;
        if (y1 > ctx->_dirtyY1) ctx->_dirtyY1 = y1;
    }
}

static KidoCGGlyphDrawCallback gKcgGlyphCB = NULL;

void KidoCGRegisterGlyphDrawCallback(KidoCGGlyphDrawCallback cb)
{
    gKcgGlyphCB = cb;
}

/* --- Graphics State --- */

@implementation KidoCGGState

- (instancetype)initWithWidth:(size_t)w height:(size_t)h
{
    self = [super init];
    if (self) {
        ctm = CGAffineTransformIdentity;
        fillRGBA[0] = 0.0f; fillRGBA[1] = 0.0f; fillRGBA[2] = 0.0f; fillRGBA[3] = 1.0f;
        strokeRGBA[0] = 0.0f; strokeRGBA[1] = 0.0f; strokeRGBA[2] = 0.0f; strokeRGBA[3] = 1.0f;
        alpha = 1.0;
        lineWidth = 1.0;
        lineCap = kCGLineCapButt;
        lineJoin = kCGLineJoinMiter;
        blendMode = kCGBlendModeNormal;
        clipRect = CGRectMake(0.0, 0.0, (CGFloat)w, (CGFloat)h);
        clipMask = NULL;
        clipMaskSize = 0u;
        textMode = kCGTextFill;
        allowsAntialiasing = YES;
        shouldAntialias = YES;
        allowsFontSmoothing = YES;
        shouldSmoothFonts = YES;
        allowsSubpixelPos = YES;
        shouldSubpixelPos = YES;
        allowsSubpixelQuant = YES;
        shouldSubpixelQuant = YES;
        font = nil;
        fontSize = 12.0;
    }
    return self;
}

- (void)dealloc
{
    free(clipMask);
    KCG_RELEASE(font);
    KCG_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    KidoCGGState *cp = [[KidoCGGState allocWithZone:zone] init];
    cp->ctm = ctm;
    memcpy(cp->fillRGBA, fillRGBA, sizeof(fillRGBA));
    memcpy(cp->strokeRGBA, strokeRGBA, sizeof(strokeRGBA));
    cp->alpha = alpha;
    cp->lineWidth = lineWidth;
    cp->lineCap = lineCap;
    cp->lineJoin = lineJoin;
    cp->blendMode = blendMode;
    cp->clipRect = clipRect;
    if (clipMask && clipMaskSize > 0u) {
        cp->clipMask = (uint8_t *)malloc(clipMaskSize);
        if (cp->clipMask) {
            memcpy(cp->clipMask, clipMask, clipMaskSize);
            cp->clipMaskSize = clipMaskSize;
        }
    }
    cp->textMode = textMode;
    cp->allowsAntialiasing = allowsAntialiasing;
    cp->shouldAntialias = shouldAntialias;
    cp->allowsFontSmoothing = allowsFontSmoothing;
    cp->shouldSmoothFonts = shouldSmoothFonts;
    cp->allowsSubpixelPos = allowsSubpixelPos;
    cp->shouldSubpixelPos = shouldSubpixelPos;
    cp->allowsSubpixelQuant = allowsSubpixelQuant;
    cp->shouldSubpixelQuant = shouldSubpixelQuant;
    cp->font = KCG_RETAIN(font);
    cp->fontSize = fontSize;
    return cp;
}

@end

/* --- Context Object --- */

@implementation KidoCGContext

- (CFTypeID)_cfTypeID { return kKcgTypeContext; }

- (void)dealloc
{
    if (_ownsData)
        free(_data);
    KCG_RELEASE(_colorSpace);
    KCG_RELEASE(_gstack);
    KCG_RELEASE(_gstate);
    KCG_RELEASE(_path);
    KCG_RELEASE(_metalTextSink);
    KCG_SUPER_DEALLOC();
}

@end

/* --- Pixel Blending & Rasterization Helpers --- */

static inline float kcg_clamp01(float v)
{
    if (!(v > 0.0f)) return 0.0f;
    return v > 1.0f ? 1.0f : v;
}

static inline uint8_t kcg_u8(float v)
{
    int iv = (int)(kcg_clamp01(v) * 255.0f + 0.5f);
    return (uint8_t)(iv < 0 ? 0 : (iv > 255 ? 255 : iv));
}

static void kcg_blend_pixel(KidoCGContext *ctx,
                            int32_t x,
                            int32_t y,
                            float sr,
                            float sg,
                            float sb,
                            float sa,
                            float cov)
{
    if (!ctx || !ctx->_data || cov <= 0.0f)
        return;
    if (x < 0 || y < 0 || (size_t)x >= ctx->_width || (size_t)y >= ctx->_height)
        return;

    KidoCGGState *gs = ctx->_gstate;
    if (x < (int32_t)floor(gs->clipRect.origin.x) ||
        y < (int32_t)floor(gs->clipRect.origin.y) ||
        x >= (int32_t)ceil(gs->clipRect.origin.x + gs->clipRect.size.width) ||
        y >= (int32_t)ceil(gs->clipRect.origin.y + gs->clipRect.size.height))
        return;

    if (gs->clipMask) {
        uint8_t m = gs->clipMask[(size_t)y * ctx->_width + (size_t)x];
        if (m == 0u) return;
        cov *= (float)m / 255.0f;
    }

    float effA = kcg_clamp01(sa * (float)gs->alpha * cov);
    float psr = sr * effA;
    float psg = sg * effA;
    float psb = sb * effA;

    CGImageAlphaInfo ai = (CGImageAlphaInfo)(ctx->_bitmapInfo & kCGBitmapAlphaInfoMask);
    if (ctx->_isAlphaOnly) {
        uint8_t *dst = ctx->_data + (size_t)y * ctx->_bytesPerRow + (size_t)x;
        float da = (float)(*dst) / 255.0f;
        float oa = (gs->blendMode == kCGBlendModeClear) ? (da * (1.0f - cov))
                 : (gs->blendMode == kCGBlendModeCopy) ? (effA + da * (1.0f - cov))
                 : (effA + da * (1.0f - effA));
        *dst = kcg_u8(oa);
        return;
    }
    if (ctx->_isGray8) {
        uint8_t *dst = ctx->_data + (size_t)y * ctx->_bytesPerRow + (size_t)x;
        float dg = (float)(*dst) / 255.0f;
        float sgLum = kcg_clamp01(0.2126f * sr + 0.7152f * sg + 0.0722f * sb);
        float og = 0.0f;
        switch (gs->blendMode) {
        case kCGBlendModeClear:
            og = dg * (1.0f - cov);
            break;
        case kCGBlendModeCopy:
            og = sgLum * effA + dg * (1.0f - cov);
            break;
        case kCGBlendModePlusLighter:
            og = kcg_clamp01(sgLum * effA + dg);
            break;
        case kCGBlendModeNormal:
        default:
            og = sgLum * effA + dg * (1.0f - effA);
            break;
        }
        *dst = kcg_u8(og);
        return;
    }

    uint8_t *px = ctx->_data + (size_t)y * ctx->_bytesPerRow + (size_t)x * 4u;
    float dr, dg, db, da;
    if (ctx->_isBGRA) {
        db = (float)px[0] / 255.0f;
        dg = (float)px[1] / 255.0f;
        dr = (float)px[2] / 255.0f;
        da = (float)px[3] / 255.0f;
    } else {
        dr = (float)px[0] / 255.0f;
        dg = (float)px[1] / 255.0f;
        db = (float)px[2] / 255.0f;
        da = (float)px[3] / 255.0f;
    }
    if (ai == kCGImageAlphaNoneSkipFirst || ai == kCGImageAlphaNoneSkipLast)
        da = 1.0f;

    float rr = 0.0f, rg = 0.0f, rb = 0.0f, ra = 0.0f;
    switch (gs->blendMode) {
    case kCGBlendModeClear:
        rr = dr * (1.0f - cov);
        rg = dg * (1.0f - cov);
        rb = db * (1.0f - cov);
        ra = da * (1.0f - cov);
        break;
    case kCGBlendModeCopy:
        rr = psr + dr * (1.0f - cov);
        rg = psg + dg * (1.0f - cov);
        rb = psb + db * (1.0f - cov);
        ra = effA + da * (1.0f - cov);
        break;
    case kCGBlendModeSourceIn:
        rr = psr * da; rg = psg * da; rb = psb * da; ra = effA * da;
        break;
    case kCGBlendModeSourceOut:
        rr = psr * (1.0f - da); rg = psg * (1.0f - da); rb = psb * (1.0f - da); ra = effA * (1.0f - da);
        break;
    case kCGBlendModeSourceAtop:
        rr = psr * da + dr * (1.0f - effA);
        rg = psg * da + dg * (1.0f - effA);
        rb = psb * da + db * (1.0f - effA);
        ra = da;
        break;
    case kCGBlendModeDestinationOver:
        rr = dr + psr * (1.0f - da);
        rg = dg + psg * (1.0f - da);
        rb = db + psb * (1.0f - da);
        ra = da + effA * (1.0f - da);
        break;
    case kCGBlendModePlusLighter:
        rr = kcg_clamp01(psr + dr);
        rg = kcg_clamp01(psg + dg);
        rb = kcg_clamp01(psb + db);
        ra = kcg_clamp01(effA + da);
        break;
    case kCGBlendModeNormal:
    default:
        rr = psr + dr * (1.0f - effA);
        rg = psg + dg * (1.0f - effA);
        rb = psb + db * (1.0f - effA);
        ra = effA + da * (1.0f - effA);
        break;
    }

    if (ai == kCGImageAlphaNoneSkipFirst || ai == kCGImageAlphaNoneSkipLast)
        ra = 1.0f;

    if (ctx->_isBGRA) {
        px[0] = kcg_u8(rb);
        px[1] = kcg_u8(rg);
        px[2] = kcg_u8(rr);
        px[3] = kcg_u8(ra);
    } else {
        px[0] = kcg_u8(rr);
        px[1] = kcg_u8(rg);
        px[2] = kcg_u8(rb);
        px[3] = kcg_u8(ra);
    }
}

typedef struct kcg_edge {
    double x0, y0;
    double x1, y1;
    int dir;
} kcg_edge_t;

typedef struct kcg_edge_list {
    kcg_edge_t *items;
    size_t count;
    size_t cap;
} kcg_edge_list_t;

static void kcg_edges_push(kcg_edge_list_t *list, double x0, double y0, double x1, double y1)
{
    if (fabs(y1 - y0) < 1e-6)
        return;
    if (list->count == list->cap) {
        size_t nc = list->cap ? (list->cap * 2u) : 64u;
        kcg_edge_t *ni = (kcg_edge_t *)realloc(list->items, nc * sizeof(kcg_edge_t));
        if (!ni) return;
        list->items = ni;
        list->cap = nc;
    }
    kcg_edge_t e;
    if (y0 < y1) {
        e.x0 = x0; e.y0 = y0; e.x1 = x1; e.y1 = y1; e.dir = 1;
    } else {
        e.x0 = x1; e.y0 = y1; e.x1 = x0; e.y1 = y0; e.dir = -1;
    }
    list->items[list->count++] = e;
}

static inline CGPoint kcg_to_dev(KidoCGContext *ctx, CGPoint p)
{
    CGPoint t = CGPointApplyAffineTransform(p, ctx->_gstate->ctm);
    return CGPointMake(t.x, (CGFloat)ctx->_height - t.y);
}

static void kcg_flatten_path_edges(KidoCGContext *ctx, KidoCGPath *path, kcg_edge_list_t *edges)
{
    CGPoint cur = CGPointZero;
    CGPoint start = CGPointZero;
    BOOL open = NO;

    for (size_t i = 0; i < path->_count; i++) {
        kcg_path_op_t *op = &path->_ops[i];
        switch (op->type) {
        case kCGPathElementMoveToPoint:
            if (open)
                kcg_edges_push(edges, cur.x, cur.y, start.x, start.y);
            cur = start = kcg_to_dev(ctx, op->pts[0]);
            open = YES;
            break;
        case kCGPathElementAddLineToPoint: {
            CGPoint p1 = kcg_to_dev(ctx, op->pts[0]);
            if (open)
                kcg_edges_push(edges, cur.x, cur.y, p1.x, p1.y);
            cur = p1;
            break;
        }
        case kCGPathElementAddQuadCurveToPoint: {
            CGPoint p0 = cur;
            CGPoint p1 = kcg_to_dev(ctx, op->pts[0]);
            CGPoint p2 = kcg_to_dev(ctx, op->pts[1]);
            CGPoint prev = p0;
            for (int s = 1; s <= kKcgCurveSteps; s++) {
                double t = (double)s / (double)kKcgCurveSteps;
                double mt = 1.0 - t;
                CGPoint q = CGPointMake(
                    mt * mt * p0.x + 2.0 * mt * t * p1.x + t * t * p2.x,
                    mt * mt * p0.y + 2.0 * mt * t * p1.y + t * t * p2.y
                );
                kcg_edges_push(edges, prev.x, prev.y, q.x, q.y);
                prev = q;
            }
            cur = p2;
            break;
        }
        case kCGPathElementAddCurveToPoint: {
            CGPoint p0 = cur;
            CGPoint p1 = kcg_to_dev(ctx, op->pts[0]);
            CGPoint p2 = kcg_to_dev(ctx, op->pts[1]);
            CGPoint p3 = kcg_to_dev(ctx, op->pts[2]);
            CGPoint prev = p0;
            for (int s = 1; s <= kKcgCurveSteps; s++) {
                double t = (double)s / (double)kKcgCurveSteps;
                double mt = 1.0 - t;
                double mt2 = mt * mt;
                double t2 = t * t;
                CGPoint q = CGPointMake(
                    mt2 * mt * p0.x + 3.0 * mt2 * t * p1.x + 3.0 * mt * t2 * p2.x + t2 * t * p3.x,
                    mt2 * mt * p0.y + 3.0 * mt2 * t * p1.y + 3.0 * mt * t2 * p2.y + t2 * t * p3.y
                );
                kcg_edges_push(edges, prev.x, prev.y, q.x, q.y);
                prev = q;
            }
            cur = p3;
            break;
        }
        case kCGPathElementCloseSubpath:
            if (open) {
                kcg_edges_push(edges, cur.x, cur.y, start.x, start.y);
                cur = start;
                open = NO;
            }
            break;
        }
    }
    if (open)
        kcg_edges_push(edges, cur.x, cur.y, start.x, start.y);
}

typedef struct kcg_cross {
    double x;
    int dir;
} kcg_cross_t;

static int kcg_cmp_cross(const void *a, const void *b)
{
    double xa = ((const kcg_cross_t *)a)->x;
    double xb = ((const kcg_cross_t *)b)->x;
    return (xa > xb) - (xa < xb);
}

static void kcg_rasterize_edges(KidoCGContext *ctx,
                                const kcg_edge_list_t *edges,
                                BOOL eoRule,
                                const float rgba[4],
                                uint8_t *outMask)
{
    if (!ctx || edges->count == 0u)
        return;

    double minY = (double)ctx->_height, maxY = 0.0;
    for (size_t i = 0; i < edges->count; i++) {
        if (edges->items[i].y0 < minY) minY = edges->items[i].y0;
        if (edges->items[i].y1 > maxY) maxY = edges->items[i].y1;
    }

    int32_t yStart = (int32_t)floor(fmax(minY, ctx->_gstate->clipRect.origin.y));
    int32_t yEnd = (int32_t)ceil(fmin(maxY, ctx->_gstate->clipRect.origin.y + ctx->_gstate->clipRect.size.height));
    if (yStart < 0) yStart = 0;
    if (yEnd > (int32_t)ctx->_height) yEnd = (int32_t)ctx->_height;
    if (yStart >= yEnd) return;

    float *rowCov = (float *)calloc(ctx->_width, sizeof(float));
    if (!rowCov) return;

    kcg_cross_t cross[kKcgMaxCross];
    const float sampleW = 1.0f / (float)kKcgAaSamples;

    for (int32_t y = yStart; y < yEnd; y++) {
        memset(rowCov, 0, ctx->_width * sizeof(float));
        int32_t rowMinX = (int32_t)ctx->_width;
        int32_t rowMaxX = -1;

        for (int s = 0; s < kKcgAaSamples; s++) {
            double sy = (double)y + ((double)s + 0.5) / (double)kKcgAaSamples;
            size_t nc = 0u;
            for (size_t i = 0; i < edges->count && nc < kKcgMaxCross; i++) {
                const kcg_edge_t *e = &edges->items[i];
                if (sy >= e->y0 && sy < e->y1) {
                    double t = (sy - e->y0) / (e->y1 - e->y0);
                    cross[nc].x = e->x0 + t * (e->x1 - e->x0);
                    cross[nc].dir = e->dir;
                    nc++;
                }
            }
            if (nc < 2u) continue;
            qsort(cross, nc, sizeof(kcg_cross_t), kcg_cmp_cross);

            int winding = 0;
            for (size_t i = 0; i + 1u < nc; i++) {
                winding += cross[i].dir;
                BOOL inside = eoRule ? ((winding & 1) != 0) : (winding != 0);
                if (!inside) continue;

                double x0 = cross[i].x;
                double x1 = cross[i + 1u].x;
                if (x1 <= 0.0 || x0 >= (double)ctx->_width) continue;
                if (x0 < 0.0) x0 = 0.0;
                if (x1 > (double)ctx->_width) x1 = (double)ctx->_width;

                int32_t ix0 = (int32_t)floor(x0);
                int32_t ix1 = (int32_t)floor(x1);
                if (ix0 < rowMinX) rowMinX = ix0;
                if (ix1 > rowMaxX) rowMaxX = ix1;

                if (ix0 == ix1) {
                    if (ix0 >= 0 && (size_t)ix0 < ctx->_width)
                        rowCov[ix0] += (float)(x1 - x0) * sampleW;
                } else {
                    if (ix0 >= 0 && (size_t)ix0 < ctx->_width)
                        rowCov[ix0] += (float)((double)(ix0 + 1) - x0) * sampleW;
                    for (int32_t px = ix0 + 1; px < ix1; px++) {
                        if (px >= 0 && (size_t)px < ctx->_width)
                            rowCov[px] += sampleW;
                    }
                    if (ix1 >= 0 && (size_t)ix1 < ctx->_width)
                        rowCov[ix1] += (float)(x1 - (double)ix1) * sampleW;
                }
            }
        }

        if (rowMinX < 0) rowMinX = 0;
        if (rowMaxX >= (int32_t)ctx->_width) rowMaxX = (int32_t)ctx->_width - 1;
        if (outMask) {
            uint8_t *dstRow = outMask + (size_t)y * ctx->_width;
            for (int32_t x = rowMinX; x <= rowMaxX; x++) {
                if (rowCov[x] > 0.0f)
                    dstRow[x] = kcg_u8(rowCov[x]);
            }
        } else {
            if (rowMinX <= rowMaxX)
                kcg_mark_dirty(ctx, rowMinX, y, rowMaxX + 1, y + 1);
            for (int32_t x = rowMinX; x <= rowMaxX; x++) {
                if (rowCov[x] > 0.0f)
                    kcg_blend_pixel(ctx, x, y, rgba[0], rgba[1], rgba[2], rgba[3], rowCov[x]);
            }
        }
    }
    free(rowCov);
}

static void kcg_push_quad_edges(kcg_edge_list_t *edges, CGPoint a, CGPoint b, CGPoint c, CGPoint d)
{
    kcg_edges_push(edges, a.x, a.y, b.x, b.y);
    kcg_edges_push(edges, b.x, b.y, c.x, c.y);
    kcg_edges_push(edges, c.x, c.y, d.x, d.y);
    kcg_edges_push(edges, d.x, d.y, a.x, a.y);
}

static void kcg_push_disk_edges(kcg_edge_list_t *edges, CGPoint c, double r)
{
    if (r <= 0.25) return;
    double step = (2.0 * M_PI) / (double)kKcgRoundCapSteps;
    CGPoint prev = CGPointMake(c.x + r, c.y);
    for (int i = 1; i <= kKcgRoundCapSteps; i++) {
        double a = step * (double)i;
        CGPoint cur = CGPointMake(c.x + r * cos(a), c.y + r * sin(a));
        kcg_edges_push(edges, prev.x, prev.y, cur.x, cur.y);
        prev = cur;
    }
}

static void kcg_stroke_segment(kcg_edge_list_t *edges, CGPoint p0, CGPoint p1, double hw, BOOL roundEnds)
{
    double dx = p1.x - p0.x;
    double dy = p1.y - p0.y;
    double len = hypot(dx, dy);
    if (len < 1e-6) {
        if (roundEnds) kcg_push_disk_edges(edges, p0, hw);
        return;
    }
    double nx = (-dy / len) * hw;
    double ny = (dx / len) * hw;
    CGPoint q0 = CGPointMake(p0.x + nx, p0.y + ny);
    CGPoint q1 = CGPointMake(p1.x + nx, p1.y + ny);
    CGPoint q2 = CGPointMake(p1.x - nx, p1.y - ny);
    CGPoint q3 = CGPointMake(p0.x - nx, p0.y - ny);
    kcg_push_quad_edges(edges, q0, q1, q2, q3);
    if (roundEnds) {
        kcg_push_disk_edges(edges, p0, hw);
        kcg_push_disk_edges(edges, p1, hw);
    }
}

static void kcg_build_stroke_edges(KidoCGContext *ctx, KidoCGPath *path, kcg_edge_list_t *edges)
{
    CGAffineTransform m = ctx->_gstate->ctm;
    double sx = hypot(m.a, m.b);
    double sy = hypot(m.c, m.d);
    double scale = (sx + sy) * 0.5;
    if (scale < 0.01) scale = 1.0;
    double hw = fmax(0.5, ctx->_gstate->lineWidth * scale * 0.5);
    BOOL roundEnds = (ctx->_gstate->lineCap == kCGLineCapRound || ctx->_gstate->lineJoin == kCGLineJoinRound);

    CGPoint cur = CGPointZero;
    CGPoint start = CGPointZero;
    BOOL open = NO;

    for (size_t i = 0; i < path->_count; i++) {
        kcg_path_op_t *op = &path->_ops[i];
        switch (op->type) {
        case kCGPathElementMoveToPoint:
            cur = start = kcg_to_dev(ctx, op->pts[0]);
            open = YES;
            break;
        case kCGPathElementAddLineToPoint: {
            CGPoint p1 = kcg_to_dev(ctx, op->pts[0]);
            if (open)
                kcg_stroke_segment(edges, cur, p1, hw, roundEnds);
            cur = p1;
            break;
        }
        case kCGPathElementAddQuadCurveToPoint: {
            CGPoint p0 = cur;
            CGPoint p1 = kcg_to_dev(ctx, op->pts[0]);
            CGPoint p2 = kcg_to_dev(ctx, op->pts[1]);
            CGPoint prev = p0;
            for (int s = 1; s <= kKcgCurveSteps; s++) {
                double t = (double)s / (double)kKcgCurveSteps;
                double mt = 1.0 - t;
                CGPoint q = CGPointMake(
                    mt * mt * p0.x + 2.0 * mt * t * p1.x + t * t * p2.x,
                    mt * mt * p0.y + 2.0 * mt * t * p1.y + t * t * p2.y
                );
                kcg_stroke_segment(edges, prev, q, hw, YES);
                prev = q;
            }
            cur = p2;
            break;
        }
        case kCGPathElementAddCurveToPoint: {
            CGPoint p0 = cur;
            CGPoint p1 = kcg_to_dev(ctx, op->pts[0]);
            CGPoint p2 = kcg_to_dev(ctx, op->pts[1]);
            CGPoint p3 = kcg_to_dev(ctx, op->pts[2]);
            CGPoint prev = p0;
            for (int s = 1; s <= kKcgCurveSteps; s++) {
                double t = (double)s / (double)kKcgCurveSteps;
                double mt = 1.0 - t;
                double mt2 = mt * mt;
                double t2 = t * t;
                CGPoint q = CGPointMake(
                    mt2 * mt * p0.x + 3.0 * mt2 * t * p1.x + 3.0 * mt * t2 * p2.x + t2 * t * p3.x,
                    mt2 * mt * p0.y + 3.0 * mt2 * t * p1.y + 3.0 * mt * t2 * p2.y + t2 * t * p3.y
                );
                kcg_stroke_segment(edges, prev, q, hw, YES);
                prev = q;
            }
            cur = p3;
            break;
        }
        case kCGPathElementCloseSubpath:
            if (open) {
                kcg_stroke_segment(edges, cur, start, hw, roundEnds);
                cur = start;
                open = NO;
            }
            break;
        }
    }
}

/* --- Public Bitmap Context API --- */

CFTypeID CGContextGetTypeID(void) { return kKcgTypeContext; }

CGContextRef CGBitmapContextCreate(void *data,
                                   size_t width,
                                   size_t height,
                                   size_t bitsPerComponent,
                                   size_t bytesPerRow,
                                   CGColorSpaceRef space,
                                   uint32_t bitmapInfo)
{
    if (width == 0u || height == 0u || width > kKcgMaxDim || height > kKcgMaxDim ||
        bitsPerComponent != 8u || (bitmapInfo & kCGBitmapFloatComponents) != 0u)
        return NULL;
    CGImageAlphaInfo ai = (CGImageAlphaInfo)(bitmapInfo & kCGBitmapAlphaInfoMask);
    if (ai > kCGImageAlphaOnly)
        return NULL;
    BOOL isAlphaOnly = (ai == kCGImageAlphaOnly);
    BOOL isMono = (space != NULL && CGColorSpaceGetModel(space) == kCGColorSpaceModelMonochrome);
    if (isAlphaOnly) {
        if (space != NULL && !isMono)
            return NULL;
    } else if (isMono) {
        if (ai != kCGImageAlphaNone)
            return NULL;
    } else {
        if (ai == kCGImageAlphaNone)
            return NULL;
    }
    BOOL isGray8 = (!isAlphaOnly && isMono && ai == kCGImageAlphaNone);
    size_t bpp = (isAlphaOnly || isGray8) ? 1u : 4u;
    size_t minRow = 0u;
    size_t totalBytes = 0u;
    size_t pixelCount = 0u;
    if (__builtin_mul_overflow(width, bpp, &minRow) ||
        __builtin_mul_overflow(width, height, &pixelCount))
        return NULL;
    if (bytesPerRow == 0u)
        bytesPerRow = minRow;
    if (bytesPerRow < minRow ||
        __builtin_mul_overflow(height, bytesPerRow, &totalBytes) ||
        totalBytes == 0u || totalBytes > kKcgMaxAlloc)
        return NULL;

    KidoCGContext *ctx = [[KidoCGContext alloc] init];
    if (data) {
        ctx->_data = (uint8_t *)data;
        ctx->_ownsData = NO;
    } else {
        ctx->_data = (uint8_t *)calloc(1u, totalBytes);
        if (!ctx->_data) {
            KCG_RELEASE(ctx);
            return NULL;
        }
        ctx->_ownsData = YES;
    }
    ctx->_width = width;
    ctx->_height = height;
    ctx->_bitsPerComponent = bitsPerComponent;
    ctx->_bytesPerRow = bytesPerRow;
    ctx->_bytesPerPixel = bpp;
    ctx->_colorSpace = space ? KCG_RETAIN(KCG_BRIDGE(KidoCGColorSpace *, space))
                             : (isAlphaOnly ? nil : KCG_BRIDGE_TRANSFER(KidoCGColorSpace *, CGColorSpaceCreateDeviceRGB()));
    ctx->_bitmapInfo = (CGBitmapInfo)bitmapInfo;
    ctx->_isGray8 = isGray8;
    ctx->_isAlphaOnly = isAlphaOnly;
    uint32_t byteOrder = bitmapInfo & kCGBitmapByteOrderMask;
    ctx->_isBGRA = (bpp == 4u &&
                    byteOrder == kCGBitmapByteOrder32Little &&
                    (ai == kCGImageAlphaPremultipliedFirst ||
                     ai == kCGImageAlphaFirst ||
                     ai == kCGImageAlphaNoneSkipFirst));
    ctx->_gstack = [[NSMutableArray alloc] init];
    ctx->_gstate = [[KidoCGGState alloc] initWithWidth:width height:height];
    ctx->_path = [[KidoCGPath alloc] init];
    ctx->_textMatrix = CGAffineTransformIdentity;
    ctx->_hasDirtyRect = YES;
    ctx->_dirtyX0 = 0;
    ctx->_dirtyY0 = 0;
    ctx->_dirtyX1 = (int32_t)width;
    ctx->_dirtyY1 = (int32_t)height;
    return (CGContextRef)KCG_BRIDGE_RETAIN(ctx);
}

void *CGBitmapContextGetData(CGContextRef c) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); return ctx ? ctx->_data : NULL; }
size_t CGBitmapContextGetWidth(CGContextRef c) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); return ctx ? ctx->_width : 0u; }
size_t CGBitmapContextGetHeight(CGContextRef c) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); return ctx ? ctx->_height : 0u; }
size_t CGBitmapContextGetBitsPerComponent(CGContextRef c) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); return ctx ? ctx->_bitsPerComponent : 0u; }
size_t CGBitmapContextGetBytesPerRow(CGContextRef c) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); return ctx ? ctx->_bytesPerRow : 0u; }
CGColorSpaceRef CGBitmapContextGetColorSpace(CGContextRef c) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); return ctx ? KCG_BRIDGE(CGColorSpaceRef, ctx->_colorSpace) : NULL; }
CGBitmapInfo CGBitmapContextGetBitmapInfo(CGContextRef c) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); return ctx ? ctx->_bitmapInfo : 0u; }
CGImageAlphaInfo CGBitmapContextGetAlphaInfo(CGContextRef c) { return (CGImageAlphaInfo)(CGBitmapContextGetBitmapInfo(c) & kCGBitmapAlphaInfoMask); }

CGImageRef CGBitmapContextCreateImage(CGContextRef c)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx || !ctx->_data) return NULL;
    size_t sz = ctx->_bytesPerRow * ctx->_height;
    CFDataRef cfData = CFDataCreate(kCFAllocatorDefault, ctx->_data, (CFIndex)sz);
    if (!cfData) return NULL;
    CGDataProviderRef prov = CGDataProviderCreateWithCFData(cfData);
    CFRelease(cfData);
    if (!prov) return NULL;
    size_t bpp = ctx->_bytesPerPixel * 8u;
    CGImageRef img = CGImageCreate(ctx->_width, ctx->_height, ctx->_bitsPerComponent, bpp,
                                   ctx->_bytesPerRow, KCG_BRIDGE(CGColorSpaceRef, ctx->_colorSpace),
                                   ctx->_bitmapInfo, prov, NULL, true, kCGRenderingIntentDefault);
    CGDataProviderRelease(prov);
    return img;
}

/* --- Context Retain/Release & State --- */

CGContextRef CGContextRetain(CGContextRef c)
{
    if (!c) return NULL;
    CFRetain((CFTypeRef)c);
    return c;
}

void CGContextRelease(CGContextRef c)
{
    if (c) CFRelease((CFTypeRef)c);
}

void CGContextSaveGState(CGContextRef c)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx) return;
    KidoCGGState *snap = [ctx->_gstate copy];
    [ctx->_gstack addObject:snap];
    KCG_RELEASE(snap);
}

void CGContextRestoreGState(CGContextRef c)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx || ctx->_gstack.count == 0u) return;
    KidoCGGState *top = KCG_RETAIN([ctx->_gstack lastObject]);
    [ctx->_gstack removeLastObject];
    KCG_RELEASE(ctx->_gstate);
    ctx->_gstate = top;
}

void CGContextScaleCTM(CGContextRef c, CGFloat sx, CGFloat sy)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->ctm = CGAffineTransformScale(ctx->_gstate->ctm, sx, sy);
}

void CGContextTranslateCTM(CGContextRef c, CGFloat tx, CGFloat ty)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->ctm = CGAffineTransformTranslate(ctx->_gstate->ctm, tx, ty);
}

void CGContextRotateCTM(CGContextRef c, CGFloat angle)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->ctm = CGAffineTransformRotate(ctx->_gstate->ctm, angle);
}

void CGContextConcatCTM(CGContextRef c, CGAffineTransform t)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->ctm = CGAffineTransformConcat(t, ctx->_gstate->ctm);
}

CGAffineTransform CGContextGetCTM(CGContextRef c)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    return ctx ? ctx->_gstate->ctm : CGAffineTransformIdentity;
}

void CGContextSetLineWidth(CGContextRef c, CGFloat width)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx && isfinite(width) && width >= 0.0) ctx->_gstate->lineWidth = width;
}

void CGContextSetLineCap(CGContextRef c, CGLineCap cap)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->lineCap = cap;
}

void CGContextSetLineJoin(CGContextRef c, CGLineJoin join)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->lineJoin = join;
}

void CGContextSetAlpha(CGContextRef c, CGFloat alpha)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->alpha = (!(alpha > 0.0)) ? 0.0 : (alpha > 1.0 ? 1.0 : alpha);
}

void CGContextSetBlendMode(CGContextRef c, CGBlendMode mode)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->blendMode = mode;
}

void CGContextSetFillColorWithColor(CGContextRef c, CGColorRef color)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    KidoCGColor *col = KCG_BRIDGE(KidoCGColor *, color);
    if (ctx && col) [col getRGBA:ctx->_gstate->fillRGBA];
}

void CGContextSetStrokeColorWithColor(CGContextRef c, CGColorRef color)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    KidoCGColor *col = KCG_BRIDGE(KidoCGColor *, color);
    if (ctx && col) [col getRGBA:ctx->_gstate->strokeRGBA];
}

void CGContextSetGrayFillColor(CGContextRef c, CGFloat g, CGFloat a)
{
    CGContextSetRGBFillColor(c, g, g, g, a);
}

void CGContextSetGrayStrokeColor(CGContextRef c, CGFloat g, CGFloat a)
{
    CGContextSetRGBStrokeColor(c, g, g, g, a);
}

void CGContextSetRGBFillColor(CGContextRef c, CGFloat r, CGFloat g, CGFloat b, CGFloat a)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx) return;
    ctx->_gstate->fillRGBA[0] = (float)r;
    ctx->_gstate->fillRGBA[1] = (float)g;
    ctx->_gstate->fillRGBA[2] = (float)b;
    ctx->_gstate->fillRGBA[3] = (float)a;
}

void CGContextSetRGBStrokeColor(CGContextRef c, CGFloat r, CGFloat g, CGFloat b, CGFloat a)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx) return;
    ctx->_gstate->strokeRGBA[0] = (float)r;
    ctx->_gstate->strokeRGBA[1] = (float)g;
    ctx->_gstate->strokeRGBA[2] = (float)b;
    ctx->_gstate->strokeRGBA[3] = (float)a;
}

/* --- Path Building & Drawing --- */

void CGContextBeginPath(CGContextRef c) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); if (ctx) [ctx->_path clear]; }
void CGContextMoveToPoint(CGContextRef c, CGFloat x, CGFloat y) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); if (ctx) CGPathMoveToPoint(KCG_BRIDGE(CGMutablePathRef, ctx->_path), NULL, x, y); }
void CGContextAddLineToPoint(CGContextRef c, CGFloat x, CGFloat y) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); if (ctx) CGPathAddLineToPoint(KCG_BRIDGE(CGMutablePathRef, ctx->_path), NULL, x, y); }
void CGContextAddQuadCurveToPoint(CGContextRef c, CGFloat cpx, CGFloat cpy, CGFloat x, CGFloat y) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); if (ctx) CGPathAddQuadCurveToPoint(KCG_BRIDGE(CGMutablePathRef, ctx->_path), NULL, cpx, cpy, x, y); }
void CGContextAddCurveToPoint(CGContextRef c, CGFloat cp1x, CGFloat cp1y, CGFloat cp2x, CGFloat cp2y, CGFloat x, CGFloat y) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); if (ctx) CGPathAddCurveToPoint(KCG_BRIDGE(CGMutablePathRef, ctx->_path), NULL, cp1x, cp1y, cp2x, cp2y, x, y); }
void CGContextClosePath(CGContextRef c) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); if (ctx) CGPathCloseSubpath(KCG_BRIDGE(CGMutablePathRef, ctx->_path)); }
void CGContextAddRect(CGContextRef c, CGRect r) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); if (ctx) CGPathAddRect(KCG_BRIDGE(CGMutablePathRef, ctx->_path), NULL, r); }
void CGContextAddEllipseInRect(CGContextRef c, CGRect r) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); if (ctx) CGPathAddEllipseInRect(KCG_BRIDGE(CGMutablePathRef, ctx->_path), NULL, r); }
void CGContextAddArc(CGContextRef c, CGFloat x, CGFloat y, CGFloat r, CGFloat sa, CGFloat ea, int cw) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); if (ctx) CGPathAddArc(KCG_BRIDGE(CGMutablePathRef, ctx->_path), NULL, x, y, r, sa, ea, cw != 0); }
void CGContextAddPath(CGContextRef c, CGPathRef p) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); if (ctx && p) CGPathAddPath(KCG_BRIDGE(CGMutablePathRef, ctx->_path), NULL, p); }
bool CGContextIsPathEmpty(CGContextRef c) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); return !ctx || CGPathIsEmpty(KCG_BRIDGE(CGPathRef, ctx->_path)); }
CGPoint CGContextGetPathCurrentPoint(CGContextRef c) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); return ctx ? CGPathGetCurrentPoint(KCG_BRIDGE(CGPathRef, ctx->_path)) : CGPointZero; }
CGRect CGContextGetPathBoundingBox(CGContextRef c) { KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c); return ctx ? CGPathGetBoundingBox(KCG_BRIDGE(CGPathRef, ctx->_path)) : CGRectNull; }

void CGContextDrawPath(CGContextRef c, CGPathDrawingMode mode)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx || ctx->_path->_count == 0u) return;

    if (mode == kCGPathFill || mode == kCGPathEOFill ||
        mode == kCGPathFillStroke || mode == kCGPathEOFillStroke) {
        kcg_edge_list_t edges = { NULL, 0u, 0u };
        kcg_flatten_path_edges(ctx, ctx->_path, &edges);
        BOOL eo = (mode == kCGPathEOFill || mode == kCGPathEOFillStroke);
        kcg_rasterize_edges(ctx, &edges, eo, ctx->_gstate->fillRGBA, NULL);
        free(edges.items);
    }
    if (mode == kCGPathStroke || mode == kCGPathFillStroke || mode == kCGPathEOFillStroke) {
        kcg_edge_list_t sedges = { NULL, 0u, 0u };
        kcg_build_stroke_edges(ctx, ctx->_path, &sedges);
        kcg_rasterize_edges(ctx, &sedges, NO, ctx->_gstate->strokeRGBA, NULL);
        free(sedges.items);
    }
    [ctx->_path clear];
}

void CGContextFillPath(CGContextRef c) { CGContextDrawPath(c, kCGPathFill); }
void CGContextEOFillPath(CGContextRef c) { CGContextDrawPath(c, kCGPathEOFill); }
void CGContextStrokePath(CGContextRef c) { CGContextDrawPath(c, kCGPathStroke); }

void CGContextFillRect(CGContextRef c, CGRect rect)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx || CGRectIsEmpty(rect) || !kcg_rect_finite(rect)) return;
    /* Fast path for axis-aligned CTM (no rotation/shear). */
    CGAffineTransform m = ctx->_gstate->ctm;
    if (fabs(m.b) < 1e-6 && fabs(m.c) < 1e-6 && !ctx->_gstate->clipMask) {
        CGPoint p0 = kcg_to_dev(ctx, rect.origin);
        CGPoint p1 = kcg_to_dev(ctx, CGPointMake(rect.origin.x + rect.size.width,
                                                 rect.origin.y + rect.size.height));
        double x0 = fmin(p0.x, p1.x), x1 = fmax(p0.x, p1.x);
        double y0 = fmin(p0.y, p1.y), y1 = fmax(p0.y, p1.y);
        CGRect cr = ctx->_gstate->clipRect;
        x0 = fmax(x0, fmax(cr.origin.x, 0.0));
        y0 = fmax(y0, fmax(cr.origin.y, 0.0));
        x1 = fmin(x1, fmin(cr.origin.x + cr.size.width, (double)ctx->_width));
        y1 = fmin(y1, fmin(cr.origin.y + cr.size.height, (double)ctx->_height));
        if (x1 <= x0 || y1 <= y0) return;
        int32_t ix0 = (int32_t)floor(x0), ix1 = (int32_t)ceil(x1);
        int32_t iy0 = (int32_t)floor(y0), iy1 = (int32_t)ceil(y1);
        if (ix0 < 0) ix0 = 0;
        if (iy0 < 0) iy0 = 0;
        if (ix1 > (int32_t)ctx->_width) ix1 = (int32_t)ctx->_width;
        if (iy1 > (int32_t)ctx->_height) iy1 = (int32_t)ctx->_height;
        if (ix1 <= ix0 || iy1 <= iy0) return;
        kcg_mark_dirty(ctx, ix0, iy0, ix1, iy1);

        const float *rgba = ctx->_gstate->fillRGBA;
        CGImageAlphaInfo ai = (CGImageAlphaInfo)(ctx->_bitmapInfo & kCGBitmapAlphaInfoMask);
        CGBlendMode bm = ctx->_gstate->blendMode;
        float effA = kcg_clamp01(rgba[3] * (float)ctx->_gstate->alpha);
        BOOL canFastSpan1 = (ctx->_data != NULL && ctx->_bytesPerPixel == 1u &&
                             (bm == kCGBlendModeClear ||
                              bm == kCGBlendModeCopy ||
                              (bm == kCGBlendModeNormal && effA >= 0.999f)));
        if (canFastSpan1) {
            uint8_t fillByte = 0u;
            if (bm != kCGBlendModeClear) {
                if (ctx->_isAlphaOnly) {
                    fillByte = kcg_u8(effA);
                } else {
                    float sgLum = kcg_clamp01(0.2126f * rgba[0] + 0.7152f * rgba[1] + 0.0722f * rgba[2]);
                    fillByte = kcg_u8(sgLum * effA);
                }
            }
            int32_t inX0 = (int32_t)ceil(x0);
            int32_t inX1 = (int32_t)floor(x1);
            int32_t inY0 = (int32_t)ceil(y0);
            int32_t inY1 = (int32_t)floor(y1);
            if (inX0 < ix0) inX0 = ix0;
            if (inX1 > ix1) inX1 = ix1;
            if (inY0 < iy0) inY0 = iy0;
            if (inY1 > iy1) inY1 = iy1;

            for (int32_t y = iy0; y < iy1; y++) {
                if (y >= inY0 && y < inY1 && inX1 > inX0) {
                    if (ix0 < inX0) {
                        float cx = (float)(fmin((double)(ix0 + 1), x1) - fmax((double)ix0, x0));
                        if (cx > 0.0f) kcg_blend_pixel(ctx, ix0, y, rgba[0], rgba[1], rgba[2], rgba[3], cx);
                    }
                    memset(ctx->_data + (size_t)y * ctx->_bytesPerRow + (size_t)inX0,
                           fillByte, (size_t)(inX1 - inX0));
                    if (inX1 < ix1) {
                        float cx = (float)(fmin((double)(inX1 + 1), x1) - fmax((double)inX1, x0));
                        if (cx > 0.0f) kcg_blend_pixel(ctx, inX1, y, rgba[0], rgba[1], rgba[2], rgba[3], cx);
                    }
                } else {
                    float cy = (float)(fmin((double)(y + 1), y1) - fmax((double)y, y0));
                    if (cy <= 0.0f) continue;
                    for (int32_t x = ix0; x < ix1; x++) {
                        float cx = (float)(fmin((double)(x + 1), x1) - fmax((double)x, x0));
                        if (cx > 0.0f)
                            kcg_blend_pixel(ctx, x, y, rgba[0], rgba[1], rgba[2], rgba[3], cx * cy);
                    }
                }
            }
            return;
        }
        BOOL canFastSpan = (ctx->_data != NULL && ctx->_bytesPerPixel == 4u &&
                            (bm == kCGBlendModeClear ||
                             bm == kCGBlendModeCopy ||
                             (bm == kCGBlendModeNormal && effA >= 0.999f)));
        if (canFastSpan) {
            uint8_t pxBytes[4];
            if (bm == kCGBlendModeClear) {
                uint8_t outA = (ai == kCGImageAlphaNoneSkipFirst || ai == kCGImageAlphaNoneSkipLast) ? 255u : 0u;
                pxBytes[0] = 0u; pxBytes[1] = 0u; pxBytes[2] = 0u; pxBytes[3] = outA;
            } else {
                float oa = (ai == kCGImageAlphaNoneSkipFirst || ai == kCGImageAlphaNoneSkipLast) ? 1.0f : effA;
                uint8_t ur = kcg_u8(rgba[0] * effA);
                uint8_t ug = kcg_u8(rgba[1] * effA);
                uint8_t ub = kcg_u8(rgba[2] * effA);
                uint8_t ua = kcg_u8(oa);
                if (ctx->_isBGRA) {
                    pxBytes[0] = ub; pxBytes[1] = ug; pxBytes[2] = ur; pxBytes[3] = ua;
                } else {
                    pxBytes[0] = ur; pxBytes[1] = ug; pxBytes[2] = ub; pxBytes[3] = ua;
                }
            }
            uint32_t packed = 0u;
            memcpy(&packed, pxBytes, sizeof(packed));

            int32_t inX0 = (int32_t)ceil(x0);
            int32_t inX1 = (int32_t)floor(x1);
            int32_t inY0 = (int32_t)ceil(y0);
            int32_t inY1 = (int32_t)floor(y1);
            if (inX0 < ix0) inX0 = ix0;
            if (inX1 > ix1) inX1 = ix1;
            if (inY0 < iy0) inY0 = iy0;
            if (inY1 > iy1) inY1 = iy1;

            for (int32_t y = iy0; y < iy1; y++) {
                if (y >= inY0 && y < inY1 && inX1 > inX0) {
                    if (ix0 < inX0) {
                        float cx = (float)(fmin((double)(ix0 + 1), x1) - fmax((double)ix0, x0));
                        if (cx > 0.0f) kcg_blend_pixel(ctx, ix0, y, rgba[0], rgba[1], rgba[2], rgba[3], cx);
                    }
                    uint8_t *rowPtr = ctx->_data + (size_t)y * ctx->_bytesPerRow + (size_t)inX0 * 4u;
                    int32_t n = inX1 - inX0;
                    if ((((uintptr_t)rowPtr) & 3u) == 0u) {
                        uint32_t *dst = (uint32_t *)(void *)rowPtr;
                        for (int32_t k = 0; k < n; k++)
                            dst[k] = packed;
                    } else {
                        for (int32_t k = 0; k < n; k++)
                            memcpy(rowPtr + (size_t)k * 4u, pxBytes, 4u);
                    }
                    if (inX1 < ix1) {
                        float cx = (float)(fmin((double)(inX1 + 1), x1) - fmax((double)inX1, x0));
                        if (cx > 0.0f) kcg_blend_pixel(ctx, inX1, y, rgba[0], rgba[1], rgba[2], rgba[3], cx);
                    }
                } else {
                    float cy = (float)(fmin((double)(y + 1), y1) - fmax((double)y, y0));
                    if (cy <= 0.0f) continue;
                    for (int32_t x = ix0; x < ix1; x++) {
                        float cx = (float)(fmin((double)(x + 1), x1) - fmax((double)x, x0));
                        if (cx > 0.0f)
                            kcg_blend_pixel(ctx, x, y, rgba[0], rgba[1], rgba[2], rgba[3], cx * cy);
                    }
                }
            }
            return;
        }

        for (int32_t y = iy0; y < iy1; y++) {
            float cy = (float)(fmin((double)(y + 1), y1) - fmax((double)y, y0));
            if (cy <= 0.0f) continue;
            for (int32_t x = ix0; x < ix1; x++) {
                float cx = (float)(fmin((double)(x + 1), x1) - fmax((double)x, x0));
                if (cx > 0.0f)
                    kcg_blend_pixel(ctx, x, y, rgba[0], rgba[1], rgba[2], rgba[3], cx * cy);
            }
        }
        return;
    }
    CGContextBeginPath(c);
    CGContextAddRect(c, rect);
    CGContextFillPath(c);
}

void CGContextStrokeRectWithWidth(CGContextRef c, CGRect rect, CGFloat width)
{
    CGContextSaveGState(c);
    CGContextSetLineWidth(c, width);
    CGContextBeginPath(c);
    CGContextAddRect(c, rect);
    CGContextStrokePath(c);
    CGContextRestoreGState(c);
}

void CGContextStrokeRect(CGContextRef c, CGRect rect)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx) return;
    CGContextStrokeRectWithWidth(c, rect, ctx->_gstate->lineWidth);
}

void CGContextClearRect(CGContextRef c, CGRect rect)
{
    CGContextSaveGState(c);
    CGContextSetBlendMode(c, kCGBlendModeClear);
    CGContextSetRGBFillColor(c, 0.0, 0.0, 0.0, 1.0);
    CGContextFillRect(c, rect);
    CGContextRestoreGState(c);
}

void CGContextFillEllipseInRect(CGContextRef c, CGRect rect)
{
    CGContextBeginPath(c);
    CGContextAddEllipseInRect(c, rect);
    CGContextFillPath(c);
}

void CGContextStrokeEllipseInRect(CGContextRef c, CGRect rect)
{
    CGContextBeginPath(c);
    CGContextAddEllipseInRect(c, rect);
    CGContextStrokePath(c);
}

/* --- Clipping --- */

static void kcg_apply_clip(CGContextRef c, BOOL eoRule)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx || ctx->_path->_count == 0u) return;

    size_t maskSz = 0u;
    if (__builtin_mul_overflow(ctx->_width, ctx->_height, &maskSz) ||
        maskSz == 0u || maskSz > kKcgMaxAlloc)
        return;
    uint8_t *tmp = (uint8_t *)calloc(1u, maskSz);
    if (!tmp) return;

    kcg_edge_list_t edges = { NULL, 0u, 0u };
    kcg_flatten_path_edges(ctx, ctx->_path, &edges);
    float dummy[4] = { 1.0f, 1.0f, 1.0f, 1.0f };
    kcg_rasterize_edges(ctx, &edges, eoRule, dummy, tmp);
    free(edges.items);

    if (ctx->_gstate->clipMask && ctx->_gstate->clipMaskSize == maskSz) {
        for (size_t i = 0; i < maskSz; i++)
            ctx->_gstate->clipMask[i] = (uint8_t)(((uint32_t)ctx->_gstate->clipMask[i] * (uint32_t)tmp[i] + 127u) / 255u);
        free(tmp);
    } else {
        free(ctx->_gstate->clipMask);
        ctx->_gstate->clipMask = tmp;
        ctx->_gstate->clipMaskSize = maskSz;
    }
    [ctx->_path clear];
}

void CGContextClip(CGContextRef c) { kcg_apply_clip(c, NO); }
void CGContextEOClip(CGContextRef c) { kcg_apply_clip(c, YES); }

void CGContextClipToRect(CGContextRef c, CGRect rect)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx) return;
    if (!kcg_rect_finite(rect)) {
        ctx->_gstate->clipRect = CGRectZero;
        return;
    }
    CGRect dev = CGRectApplyAffineTransform(rect, ctx->_gstate->ctm);
    CGFloat minY = (CGFloat)ctx->_height - (dev.origin.y + dev.size.height);
    CGRect devTopLeft = CGRectMake(dev.origin.x, minY, dev.size.width, dev.size.height);
    if (!kcg_rect_finite(devTopLeft)) {
        ctx->_gstate->clipRect = CGRectZero;
        return;
    }
    CGRect inter = CGRectIntersection(ctx->_gstate->clipRect, devTopLeft);
    ctx->_gstate->clipRect = CGRectIsNull(inter) ? CGRectZero : inter;
}

CGRect CGContextGetClipBoundingBox(CGContextRef c)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx) return CGRectNull;
    CGRect dr = ctx->_gstate->clipRect;
    CGRect cgR = CGRectMake(dr.origin.x, (CGFloat)ctx->_height - (dr.origin.y + dr.size.height),
                            dr.size.width, dr.size.height);
    return CGRectApplyAffineTransform(cgR, CGAffineTransformInvert(ctx->_gstate->ctm));
}

/* --- Image Drawing --- */

void CGContextDrawImage(CGContextRef c, CGRect rect, CGImageRef image)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    KidoCGImage *img = KCG_BRIDGE(KidoCGImage *, image);
    if (!ctx || !img || !img.provider || CGRectIsEmpty(rect) || !kcg_rect_finite(rect)) return;
    if (img.bitsPerComponent != 8u || img.width == 0u || img.height == 0u ||
        img.width > kKcgMaxDim || img.height > kKcgMaxDim)
        return;
    CGImageAlphaInfo ai = (CGImageAlphaInfo)(img.bitmapInfo & kCGBitmapAlphaInfoMask);
    BOOL srcAlphaOnly = (ai == kCGImageAlphaOnly);
    BOOL srcMono = (img.colorSpace != nil &&
                    CGColorSpaceGetModel(KCG_BRIDGE(CGColorSpaceRef, img.colorSpace)) == kCGColorSpaceModelMonochrome);
    BOOL srcGray8 = (!srcAlphaOnly && ((srcMono && ai == kCGImageAlphaNone) || img.bitsPerPixel == 8u));
    size_t srcBpp = (srcAlphaOnly || srcGray8) ? 1u : 4u;

    size_t minRow = 0u;
    size_t needBytes = 0u;
    if (__builtin_mul_overflow(img.width, srcBpp, &minRow) ||
        img.bytesPerRow < minRow ||
        __builtin_mul_overflow(img.height, img.bytesPerRow, &needBytes))
        return;

    const uint8_t *src = (const uint8_t *)[img.provider bytes];
    size_t srcLen = [img.provider length];
    if (!src || srcLen < needBytes) return;

    CGPoint p0 = kcg_to_dev(ctx, rect.origin);
    CGPoint p1 = kcg_to_dev(ctx, CGPointMake(rect.origin.x + rect.size.width,
                                             rect.origin.y + rect.size.height));
    double dx0 = fmin(p0.x, p1.x), dx1 = fmax(p0.x, p1.x);
    double dy0 = fmin(p0.y, p1.y), dy1 = fmax(p0.y, p1.y);
    double dw = dx1 - dx0, dh = dy1 - dy0;
    if (!isfinite(dw) || !isfinite(dh) || dw <= 0.0 || dh <= 0.0) return;

    uint32_t bo = img.bitmapInfo & kCGBitmapByteOrderMask;
    BOOL srcBGRA = (srcBpp == 4u && bo == kCGBitmapByteOrder32Little &&
                    (ai == kCGImageAlphaPremultipliedFirst || ai == kCGImageAlphaFirst || ai == kCGImageAlphaNoneSkipFirst));
    BOOL premul = (srcBpp == 4u && (ai == kCGImageAlphaPremultipliedFirst || ai == kCGImageAlphaPremultipliedLast));
    BOOL noAlpha = (ai == kCGImageAlphaNoneSkipFirst || ai == kCGImageAlphaNoneSkipLast || ai == kCGImageAlphaNone);

    int32_t ix0 = (int32_t)floor(fmax(dx0, 0.0));
    int32_t ix1 = (int32_t)ceil(fmin(dx1, (double)ctx->_width));
    int32_t iy0 = (int32_t)floor(fmax(dy0, 0.0));
    int32_t iy1 = (int32_t)ceil(fmin(dy1, (double)ctx->_height));
    kcg_mark_dirty(ctx, ix0, iy0, ix1, iy1);

    for (int32_t y = iy0; y < iy1; y++) {
        double v = ((double)y + 0.5 - dy0) / dh;
        size_t sy = (size_t)fmin(fmax(floor(v * (double)img.height), 0.0), (double)(img.height - 1u));
        const uint8_t *srow = src + sy * img.bytesPerRow;
        for (int32_t x = ix0; x < ix1; x++) {
            double u = ((double)x + 0.5 - dx0) / dw;
            size_t sx = (size_t)fmin(fmax(floor(u * (double)img.width), 0.0), (double)(img.width - 1u));
            float r, g, b, a;
            if (srcAlphaOnly) {
                r = 0.0f; g = 0.0f; b = 0.0f; a = (float)srow[sx] / 255.0f;
            } else if (srcGray8) {
                float lum = (float)srow[sx] / 255.0f;
                r = lum; g = lum; b = lum; a = 1.0f;
            } else {
                const uint8_t *sp = srow + sx * 4u;
                if (srcBGRA) {
                    b = (float)sp[0] / 255.0f; g = (float)sp[1] / 255.0f;
                    r = (float)sp[2] / 255.0f; a = noAlpha ? 1.0f : ((float)sp[3] / 255.0f);
                } else {
                    r = (float)sp[0] / 255.0f; g = (float)sp[1] / 255.0f;
                    b = (float)sp[2] / 255.0f; a = noAlpha ? 1.0f : ((float)sp[3] / 255.0f);
                }
                if (premul && a > 1e-4f) {
                    r = kcg_clamp01(r / a);
                    g = kcg_clamp01(g / a);
                    b = kcg_clamp01(b / a);
                }
            }
            kcg_blend_pixel(ctx, x, y, r, g, b, a, 1.0f);
        }
    }
}

/* --- Text State & Glyph Drawing --- */

void CGContextSetTextMatrix(CGContextRef c, CGAffineTransform t)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_textMatrix = t;
}

CGAffineTransform CGContextGetTextMatrix(CGContextRef c)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    return ctx ? ctx->_textMatrix : CGAffineTransformIdentity;
}

void CGContextSetTextPosition(CGContextRef c, CGFloat x, CGFloat y)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) {
        ctx->_textMatrix.tx = x;
        ctx->_textMatrix.ty = y;
    }
}

CGPoint CGContextGetTextPosition(CGContextRef c)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    return ctx ? CGPointMake(ctx->_textMatrix.tx, ctx->_textMatrix.ty) : CGPointZero;
}

void CGContextSetTextDrawingMode(CGContextRef c, CGTextDrawingMode mode)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->textMode = mode;
}

void CGContextSetAllowsAntialiasing(CGContextRef c, bool allowsAntialiasing)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->allowsAntialiasing = allowsAntialiasing ? YES : NO;
}

void CGContextSetShouldAntialias(CGContextRef c, bool shouldAntialias)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->shouldAntialias = shouldAntialias ? YES : NO;
}

void CGContextSetAllowsFontSmoothing(CGContextRef c, bool allowsFontSmoothing)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->allowsFontSmoothing = allowsFontSmoothing ? YES : NO;
}

void CGContextSetShouldSmoothFonts(CGContextRef c, bool shouldSmoothFonts)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->shouldSmoothFonts = shouldSmoothFonts ? YES : NO;
}

void CGContextSetAllowsFontSubpixelPositioning(CGContextRef c, bool allowsFontSubpixelPositioning)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->allowsSubpixelPos = allowsFontSubpixelPositioning ? YES : NO;
}

void CGContextSetShouldSubpixelPositionFonts(CGContextRef c, bool shouldSubpixelPositionFonts)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->shouldSubpixelPos = shouldSubpixelPositionFonts ? YES : NO;
}

void CGContextSetAllowsFontSubpixelQuantization(CGContextRef c, bool allowsFontSubpixelQuantization)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->allowsSubpixelQuant = allowsFontSubpixelQuantization ? YES : NO;
}

void CGContextSetShouldSubpixelQuantizeFonts(CGContextRef c, bool shouldSubpixelQuantizeFonts)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx) ctx->_gstate->shouldSubpixelQuant = shouldSubpixelQuantizeFonts ? YES : NO;
}

void CGContextSetFont(CGContextRef c, CGFontRef font)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx) return;
    KidoCGFont *nf = KCG_BRIDGE(KidoCGFont *, font);
    if (ctx->_gstate->font != nf) {
        KCG_RELEASE(ctx->_gstate->font);
        ctx->_gstate->font = KCG_RETAIN(nf);
    }
}

void CGContextSetFontSize(CGContextRef c, CGFloat size)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (ctx && size > 0.0) ctx->_gstate->fontSize = size;
}

void CGContextShowGlyphsAtPositions(CGContextRef c,
                                    const CGGlyph *glyphs,
                                    const CGPoint *positions,
                                    size_t count)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx || !glyphs || !positions || count == 0u) return;
    if (ctx->_gstate->textMode == kCGTextInvisible) return;
    if (gKcgGlyphCB) {
        gKcgGlyphCB(c, KCG_BRIDGE(CGFontRef, ctx->_gstate->font),
                    ctx->_gstate->fontSize, glyphs, positions, count);
    }
}

void CGContextFlush(CGContextRef c) { (void)c; }
void CGContextSynchronize(CGContextRef c) { (void)c; }

/* --- Kido SPI Helpers for CoreText & Metal --- */

void KidoCGContextGetFillRGBA(CGContextRef c, float outRGBA[4])
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!outRGBA) return;
    if (ctx)
        memcpy(outRGBA, ctx->_gstate->fillRGBA, 4u * sizeof(float));
    else {
        outRGBA[0] = outRGBA[1] = outRGBA[2] = 0.0f; outRGBA[3] = 1.0f;
    }
}

void KidoCGContextGetStrokeRGBA(CGContextRef c, float outRGBA[4])
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!outRGBA) return;
    if (ctx)
        memcpy(outRGBA, ctx->_gstate->strokeRGBA, 4u * sizeof(float));
    else {
        outRGBA[0] = outRGBA[1] = outRGBA[2] = 0.0f; outRGBA[3] = 1.0f;
    }
}

CGFloat KidoCGContextGetAlpha(CGContextRef c)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    return ctx ? ctx->_gstate->alpha : 1.0;
}

CGBlendMode KidoCGContextGetBlendMode(CGContextRef c)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    return ctx ? ctx->_gstate->blendMode : kCGBlendModeNormal;
}

CGRect KidoCGContextGetDeviceClipRect(CGContextRef c)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    return ctx ? ctx->_gstate->clipRect : CGRectZero;
}

CGTextDrawingMode KidoCGContextGetTextDrawingMode(CGContextRef c)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    return ctx ? ctx->_gstate->textMode : kCGTextFill;
}

uint32_t KidoCGContextGetTextRenderFlags(CGContextRef c)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx)
        return kKcgTxtFlagAA | kKcgTxtFlagSmooth | kKcgTxtFlagSubpixPos | kKcgTxtFlagSubpixQuant;
    KidoCGGState *gs = ctx->_gstate;
    uint32_t flags = 0u;
    if (gs->allowsAntialiasing && gs->shouldAntialias)
        flags |= kKcgTxtFlagAA;
    if (gs->allowsFontSmoothing && gs->shouldSmoothFonts)
        flags |= kKcgTxtFlagSmooth;
    if (gs->allowsSubpixelPos && gs->shouldSubpixelPos)
        flags |= kKcgTxtFlagSubpixPos;
    if (gs->allowsSubpixelQuant && gs->shouldSubpixelQuant)
        flags |= kKcgTxtFlagSubpixQuant;
    return flags;
}

void KidoCGContextBlendA8MaskFlipped(CGContextRef c,
                                     int32_t dstX,
                                     int32_t dstY,
                                     int32_t w,
                                     int32_t h,
                                     const uint8_t *mask,
                                     int32_t maskStride,
                                     bool flipY,
                                     const float rgba[4])
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx || ![ctx isKindOfClass:[KidoCGContext class]] ||
        !ctx->_data || !mask || !rgba || w <= 0 || h <= 0 ||
        w > (int32_t)kKcgMaxDim || h > (int32_t)kKcgMaxDim ||
        maskStride <= 0 || maskStride < w)
        return;

    KidoCGGState *gs = ctx->_gstate;
    int64_t clipX0 = (int64_t)floor(gs->clipRect.origin.x);
    int64_t clipY0 = (int64_t)floor(gs->clipRect.origin.y);
    int64_t clipX1 = (int64_t)ceil(gs->clipRect.origin.x + gs->clipRect.size.width);
    int64_t clipY1 = (int64_t)ceil(gs->clipRect.origin.y + gs->clipRect.size.height);
    if (clipX0 < 0) clipX0 = 0;
    if (clipY0 < 0) clipY0 = 0;
    if (clipX1 > (int64_t)ctx->_width) clipX1 = (int64_t)ctx->_width;
    if (clipY1 > (int64_t)ctx->_height) clipY1 = (int64_t)ctx->_height;

    int64_t x0 = (int64_t)dstX;
    int64_t y0 = (int64_t)dstY;
    int64_t x1 = x0 + (int64_t)w;
    int64_t y1 = y0 + (int64_t)h;
    if (x0 < clipX0) x0 = clipX0;
    if (y0 < clipY0) y0 = clipY0;
    if (x1 > clipX1) x1 = clipX1;
    if (y1 > clipY1) y1 = clipY1;
    if (x1 <= x0 || y1 <= y0)
        return;

    kcg_mark_dirty(ctx, (int32_t)x0, (int32_t)y0, (int32_t)x1, (int32_t)y1);
    BOOL doAA = (gs->allowsAntialiasing && gs->shouldAntialias);

    if (!gs->clipMask && gs->blendMode == kCGBlendModeNormal) {
        uint32_t sa8 = kcg_u8(rgba[3] * (float)gs->alpha);
        if (sa8 == 0u)
            return;

        if (ctx->_isGray8) {
            uint32_t lum8 = kcg_u8(0.2126f * rgba[0] + 0.7152f * rgba[1] + 0.0722f * rgba[2]);
            for (int64_t py = y0; py < y1; py++) {
                int64_t srcRowIdx = flipY ? ((int64_t)h - 1 - (py - (int64_t)dstY))
                                          : (py - (int64_t)dstY);
                const uint8_t *mrow = mask + (size_t)srcRowIdx * (size_t)maskStride + (size_t)(x0 - (int64_t)dstX);
                uint8_t *drow = ctx->_data + (size_t)py * ctx->_bytesPerRow + (size_t)x0;
                size_t count = (size_t)(x1 - x0);
                for (size_t k = 0u; k < count; k++) {
                    uint32_t m = mrow[k];
                    if (m == 0u) continue;
                    if (!doAA) {
                        if (m < 128u) continue;
                        m = 255u;
                    }
                    uint32_t a = (sa8 == 255u) ? m : ((m * sa8 + 127u) / 255u);
                    if (a == 255u) {
                        drow[k] = (uint8_t)lum8;
                    } else if (a > 0u) {
                        drow[k] = (uint8_t)((lum8 * a + (uint32_t)drow[k] * (255u - a) + 127u) / 255u);
                    }
                }
            }
            return;
        }

        if (ctx->_isAlphaOnly) {
            for (int64_t py = y0; py < y1; py++) {
                int64_t srcRowIdx = flipY ? ((int64_t)h - 1 - (py - (int64_t)dstY))
                                          : (py - (int64_t)dstY);
                const uint8_t *mrow = mask + (size_t)srcRowIdx * (size_t)maskStride + (size_t)(x0 - (int64_t)dstX);
                uint8_t *drow = ctx->_data + (size_t)py * ctx->_bytesPerRow + (size_t)x0;
                size_t count = (size_t)(x1 - x0);
                for (size_t k = 0u; k < count; k++) {
                    uint32_t m = mrow[k];
                    if (m == 0u) continue;
                    if (!doAA) {
                        if (m < 128u) continue;
                        m = 255u;
                    }
                    uint32_t a = (sa8 == 255u) ? m : ((m * sa8 + 127u) / 255u);
                    if (a > 0u)
                        drow[k] = (uint8_t)(a + ((uint32_t)drow[k] * (255u - a) + 127u) / 255u);
                }
            }
            return;
        }

        /* Fast integer premultiplied BGRA8 / RGBA8 glyph blend. */
        uint32_t sr8 = kcg_u8(rgba[0]);
        uint32_t sg8 = kcg_u8(rgba[1]);
        uint32_t sb8 = kcg_u8(rgba[2]);
        uint32_t c0 = ctx->_isBGRA ? sb8 : sr8;
        uint32_t c2 = ctx->_isBGRA ? sr8 : sb8;
        CGImageAlphaInfo ai = (CGImageAlphaInfo)(ctx->_bitmapInfo & kCGBitmapAlphaInfoMask);
        BOOL skipAlpha = (ai == kCGImageAlphaNoneSkipFirst || ai == kCGImageAlphaNoneSkipLast);

        for (int64_t py = y0; py < y1; py++) {
            int64_t srcRowIdx = flipY ? ((int64_t)h - 1 - (py - (int64_t)dstY))
                                      : (py - (int64_t)dstY);
            const uint8_t *mrow = mask + (size_t)srcRowIdx * (size_t)maskStride + (size_t)(x0 - (int64_t)dstX);
            uint8_t *drow = ctx->_data + (size_t)py * ctx->_bytesPerRow + (size_t)x0 * 4u;
            size_t count = (size_t)(x1 - x0);
            for (size_t k = 0u; k < count; k++) {
                uint32_t m = mrow[k];
                if (m == 0u) continue;
                if (!doAA) {
                    if (m < 128u) continue;
                    m = 255u;
                }
                uint32_t a = (sa8 == 255u) ? m : ((m * sa8 + 127u) / 255u);
                if (a == 0u) continue;
                uint8_t *px = drow + k * 4u;
                if (a == 255u) {
                    px[0] = (uint8_t)c0;
                    px[1] = (uint8_t)sg8;
                    px[2] = (uint8_t)c2;
                    px[3] = 255u;
                } else {
                    uint32_t invA = 255u - a;
                    px[0] = (uint8_t)((c0 * a + (uint32_t)px[0] * invA + 127u) / 255u);
                    px[1] = (uint8_t)((sg8 * a + (uint32_t)px[1] * invA + 127u) / 255u);
                    px[2] = (uint8_t)((c2 * a + (uint32_t)px[2] * invA + 127u) / 255u);
                    px[3] = skipAlpha ? 255u : (uint8_t)(a + ((uint32_t)px[3] * invA + 127u) / 255u);
                }
            }
        }
        return;
    }

    /* General fallback for non-normal blend modes or arbitrary path clipMask. */
    for (int64_t py = y0; py < y1; py++) {
        int64_t srcRowIdx = flipY ? ((int64_t)h - 1 - (py - (int64_t)dstY))
                                  : (py - (int64_t)dstY);
        const uint8_t *mrow = mask + (size_t)srcRowIdx * (size_t)maskStride + (size_t)(x0 - (int64_t)dstX);
        size_t count = (size_t)(x1 - x0);
        for (size_t k = 0u; k < count; k++) {
            uint8_t a = mrow[k];
            if (a == 0u) continue;
            if (!doAA) {
                if (a < 128u) continue;
                a = 255u;
            }
            kcg_blend_pixel(ctx, (int32_t)(x0 + (int64_t)k), (int32_t)py,
                            rgba[0], rgba[1], rgba[2], rgba[3],
                            (float)a / 255.0f);
        }
    }
}

void KidoCGContextBlendA8Mask(CGContextRef c,
                              int32_t dstX,
                              int32_t dstY,
                              int32_t w,
                              int32_t h,
                              const uint8_t *mask,
                              int32_t maskStride,
                              const float rgba[4])
{
    KidoCGContextBlendA8MaskFlipped(c, dstX, dstY, w, h, mask, maskStride, false, rgba);
}

void KidoCGContextBlendBGRA32Flipped(CGContextRef c,
                                     int32_t dstX,
                                     int32_t dstY,
                                     int32_t w,
                                     int32_t h,
                                     const uint8_t *pixels,
                                     int32_t stride,
                                     bool flipY)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx || ![ctx isKindOfClass:[KidoCGContext class]] ||
        !ctx->_data || !pixels || w <= 0 || h <= 0 ||
        w > (int32_t)kKcgMaxDim || h > (int32_t)kKcgMaxDim ||
        stride < w * 4)
        return;

    KidoCGGState *gs = ctx->_gstate;
    int64_t clipX0 = (int64_t)floor(gs->clipRect.origin.x);
    int64_t clipY0 = (int64_t)floor(gs->clipRect.origin.y);
    int64_t clipX1 = (int64_t)ceil(gs->clipRect.origin.x + gs->clipRect.size.width);
    int64_t clipY1 = (int64_t)ceil(gs->clipRect.origin.y + gs->clipRect.size.height);
    if (clipX0 < 0) clipX0 = 0;
    if (clipY0 < 0) clipY0 = 0;
    if (clipX1 > (int64_t)ctx->_width) clipX1 = (int64_t)ctx->_width;
    if (clipY1 > (int64_t)ctx->_height) clipY1 = (int64_t)ctx->_height;

    int64_t x0 = (int64_t)dstX;
    int64_t y0 = (int64_t)dstY;
    int64_t x1 = x0 + (int64_t)w;
    int64_t y1 = y0 + (int64_t)h;
    if (x0 < clipX0) x0 = clipX0;
    if (y0 < clipY0) y0 = clipY0;
    if (x1 > clipX1) x1 = clipX1;
    if (y1 > clipY1) y1 = clipY1;
    if (x1 <= x0 || y1 <= y0)
        return;

    kcg_mark_dirty(ctx, (int32_t)x0, (int32_t)y0, (int32_t)x1, (int32_t)y1);
    for (int64_t py = y0; py < y1; py++) {
        int64_t srcRowIdx = flipY ? ((int64_t)h - 1 - (py - (int64_t)dstY))
                                  : (py - (int64_t)dstY);
        const uint8_t *srow = pixels + (size_t)srcRowIdx * (size_t)stride + (size_t)(x0 - (int64_t)dstX) * 4u;
        size_t count = (size_t)(x1 - x0);
        for (size_t k = 0u; k < count; k++) {
            const uint8_t *sp = srow + k * 4u;
            uint8_t sa = sp[3];
            if (sa == 0u) continue;
            float fa = (float)sa / 255.0f;
            float fb = kcg_clamp01(((float)sp[0] / 255.0f) / fa);
            float fg = kcg_clamp01(((float)sp[1] / 255.0f) / fa);
            float fr = kcg_clamp01(((float)sp[2] / 255.0f) / fa);
            kcg_blend_pixel(ctx, (int32_t)(x0 + (int64_t)k), (int32_t)py, fr, fg, fb, fa, 1.0f);
        }
    }
}

void KidoCGContextSetMetalTextSink(CGContextRef c, id sink)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx) return;
    if (ctx->_metalTextSink != sink) {
        KCG_RELEASE(ctx->_metalTextSink);
        ctx->_metalTextSink = KCG_RETAIN(sink);
    }
}

id KidoCGContextGetMetalTextSink(CGContextRef c)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    return ctx ? ctx->_metalTextSink : nil;
}

BOOL KidoCGContextUploadToMTLTexture(CGContextRef c, id mtlTexture)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx || !ctx->_data || !mtlTexture) return NO;
    id<MTLTexture> tex = (id<MTLTexture>)mtlTexture;
    if (tex.width < ctx->_width || tex.height < ctx->_height)
        return NO;
    MTLRegion region = MTLRegionMake2D(0, 0, ctx->_width, ctx->_height);
    [tex replaceRegion:region
           mipmapLevel:0
             withBytes:ctx->_data
           bytesPerRow:ctx->_bytesPerRow];
    ctx->_hasDirtyRect = NO;
    return YES;
}

BOOL KidoCGContextUploadDirtyToMTLTexture(CGContextRef c, id mtlTexture)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx || !ctx->_data || !mtlTexture) return NO;
    id<MTLTexture> tex = (id<MTLTexture>)mtlTexture;
    if (tex.width < ctx->_width || tex.height < ctx->_height)
        return NO;
    if (!ctx->_hasDirtyRect)
        return YES;
    int32_t x0 = ctx->_dirtyX0 < 0 ? 0 : ctx->_dirtyX0;
    int32_t y0 = ctx->_dirtyY0 < 0 ? 0 : ctx->_dirtyY0;
    int32_t x1 = ctx->_dirtyX1 > (int32_t)ctx->_width ? (int32_t)ctx->_width : ctx->_dirtyX1;
    int32_t y1 = ctx->_dirtyY1 > (int32_t)ctx->_height ? (int32_t)ctx->_height : ctx->_dirtyY1;
    ctx->_hasDirtyRect = NO;
    if (x1 <= x0 || y1 <= y0)
        return YES;
    size_t bpp = ctx->_bytesPerPixel;
    const uint8_t *src = ctx->_data + (size_t)y0 * ctx->_bytesPerRow + (size_t)x0 * bpp;
    MTLRegion region = MTLRegionMake2D((NSUInteger)x0, (NSUInteger)y0,
                                       (NSUInteger)(x1 - x0), (NSUInteger)(y1 - y0));
    [tex replaceRegion:region
           mipmapLevel:0
             withBytes:src
           bytesPerRow:ctx->_bytesPerRow];
    return YES;
}

id KidoCGContextCreateMTLTexture(CGContextRef c, id mtlDevice)
{
    KidoCGContext *ctx = KCG_BRIDGE(KidoCGContext *, c);
    if (!ctx || !ctx->_data || !mtlDevice) return nil;
    id<MTLDevice> dev = (id<MTLDevice>)mtlDevice;
    MTLPixelFormat pf = (ctx->_bytesPerPixel == 1u) ? MTLPixelFormatR8Unorm
                      : (ctx->_isBGRA ? MTLPixelFormatBGRA8Unorm : MTLPixelFormatRGBA8Unorm);
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf
                                                                                  width:ctx->_width
                                                                                 height:ctx->_height
                                                                              mipmapped:NO];
    td.storageMode = MTLStorageModeShared;
    td.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> tex = [dev newTextureWithDescriptor:td];
    if (!tex) return nil;
    if (!KidoCGContextUploadToMTLTexture(c, tex)) {
        KCG_RELEASE(tex);
        return nil;
    }
    return KCG_AUTORELEASE(tex);
}
