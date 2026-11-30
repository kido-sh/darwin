/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room AppKit 2D vector drawing: NSBezierPath (backed by CoreGraphics
 * CGPath + 4x AA rasterizer), NSShadow, and NSAffineTransform (KidoAppKit).
 */
#import "KidoAppKitInternal.h"

#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <math.h>
#include <objc/message.h>
#include <string.h>

/* --- NSShadow --- */

@implementation NSShadow

- (instancetype)init
{
    self = [super init];
    if (self) {
        _shadowOffset = NSZeroSize;
        _shadowBlurRadius = 0.0;
        _shadowColor = nil;
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [self init];
    if (self) {
        if ([coder containsValueForKey:@"NSShadowHoriz"])
            _shadowOffset.width = (CGFloat)[coder decodeDoubleForKey:@"NSShadowHoriz"];
        if ([coder containsValueForKey:@"NSShadowVert"])
            _shadowOffset.height = (CGFloat)[coder decodeDoubleForKey:@"NSShadowVert"];
        if ([coder containsValueForKey:@"NSShadowBlurRadius"])
            _shadowBlurRadius = (CGFloat)[coder decodeDoubleForKey:@"NSShadowBlurRadius"];
        id col = [coder decodeObjectForKey:@"NSShadowColor"];
        if ([col isKindOfClass:[NSColor class]])
            _shadowColor = [col copy];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    [coder encodeDouble:(double)_shadowOffset.width forKey:@"NSShadowHoriz"];
    [coder encodeDouble:(double)_shadowOffset.height forKey:@"NSShadowVert"];
    [coder encodeDouble:(double)_shadowBlurRadius forKey:@"NSShadowBlurRadius"];
    if (_shadowColor)
        [coder encodeObject:_shadowColor forKey:@"NSShadowColor"];
}

- (void)dealloc
{
    KAK_RELEASE(_shadowColor);
    KAK_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    NSShadow *s = [[NSShadow allocWithZone:zone] init];
    s.shadowOffset = _shadowOffset;
    s.shadowBlurRadius = _shadowBlurRadius;
    s.shadowColor = _shadowColor;
    return s;
}

- (void)set
{
    /* Safe no-op on current graphics state (drop shadows are optional in software CG pass). */
}

@end

/* --- NSBezierPath --- */

static CGAffineTransform kak_cg_from_ns_transform(NSAffineTransform *t)
{
    if (!t)
        return CGAffineTransformIdentity;
    NSAffineTransformStruct m = [t transformStruct];
    return CGAffineTransformMake(m.m11, m.m12, m.m21, m.m22, m.tX, m.tY);
}

@implementation NSBezierPath {
    CGMutablePathRef _path;
    CGFloat _lineWidth;
    NSLineCapStyle _lineCapStyle;
    NSLineJoinStyle _lineJoinStyle;
    NSWindingRule _windingRule;
    CGFloat _miterLimit;
    CGFloat _flatness;
}

@synthesize lineWidth = _lineWidth;
@synthesize lineCapStyle = _lineCapStyle;
@synthesize lineJoinStyle = _lineJoinStyle;
@synthesize windingRule = _windingRule;
@synthesize miterLimit = _miterLimit;
@synthesize flatness = _flatness;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _path = CGPathCreateMutable();
        _lineWidth = 1.0;
        _lineCapStyle = NSLineCapStyleButt;
        _lineJoinStyle = NSLineJoinStyleMiter;
        _windingRule = NSWindingRuleNonZero;
        _miterLimit = 10.0;
        _flatness = 0.6;
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [self init];
    if (self) {
        if ([coder containsValueForKey:@"NSLineWidth"])
            _lineWidth = (CGFloat)[coder decodeDoubleForKey:@"NSLineWidth"];
        if ([coder containsValueForKey:@"NSWindingRule"])
            _windingRule = (NSWindingRule)[coder decodeIntegerForKey:@"NSWindingRule"];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    [coder encodeDouble:(double)_lineWidth forKey:@"NSLineWidth"];
    [coder encodeInteger:(NSInteger)_windingRule forKey:@"NSWindingRule"];
}

- (void)dealloc
{
    if (_path) CGPathRelease(_path);
    KAK_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    NSBezierPath *cp = [[NSBezierPath allocWithZone:zone] init];
    if (cp->_path) CGPathRelease(cp->_path);
    cp->_path = _path ? CGPathCreateMutableCopy(_path) : CGPathCreateMutable();
    cp->_lineWidth = _lineWidth;
    cp->_lineCapStyle = _lineCapStyle;
    cp->_lineJoinStyle = _lineJoinStyle;
    cp->_windingRule = _windingRule;
    cp->_miterLimit = _miterLimit;
    cp->_flatness = _flatness;
    return cp;
}

- (CGPathRef)kidoCGPath { return _path; }

+ (NSBezierPath *)bezierPath
{
    return KAK_AUTORELEASE([[NSBezierPath alloc] init]);
}

+ (NSBezierPath *)bezierPathWithRect:(NSRect)rect
{
    NSBezierPath *p = [self bezierPath];
    [p appendBezierPathWithRect:rect];
    return p;
}

+ (NSBezierPath *)bezierPathWithOvalInRect:(NSRect)rect
{
    NSBezierPath *p = [self bezierPath];
    [p appendBezierPathWithOvalInRect:rect];
    return p;
}

+ (NSBezierPath *)bezierPathWithRoundedRect:(NSRect)rect xRadius:(CGFloat)xRadius yRadius:(CGFloat)yRadius
{
    NSBezierPath *p = [self bezierPath];
    [p appendBezierPathWithRoundedRect:rect xRadius:xRadius yRadius:yRadius];
    return p;
}

- (BOOL)isEmpty { return !_path || CGPathIsEmpty(_path); }

- (NSPoint)currentPoint
{
    if (!_path || CGPathIsEmpty(_path))
        return NSZeroPoint;
    CGPoint pt = CGPathGetCurrentPoint(_path);
    return NSMakePoint(pt.x, pt.y);
}

- (NSRect)bounds
{
    if (!_path || CGPathIsEmpty(_path))
        return NSZeroRect;
    CGRect bb = CGPathGetBoundingBox(_path);
    if (CGRectIsNull(bb))
        return NSZeroRect;
    return NSMakeRect(bb.origin.x, bb.origin.y, bb.size.width, bb.size.height);
}

- (NSRect)controlPointBounds { return [self bounds]; }

- (NSInteger)elementCount
{
    return _path ? (NSInteger)KidoCGPathGetElementCount(_path) : 0;
}

- (NSBezierPathElement)elementAtIndex:(NSInteger)index associatedPoints:(NSPoint *)points
{
    if (!_path || index < 0)
        return NSBezierPathElementMoveTo;
    CGPathElementType cgType = kCGPathElementMoveToPoint;
    CGPoint pts[3] = { CGPointZero, CGPointZero, CGPointZero };
    if (!KidoCGPathGetElementAtIndex(_path, (size_t)index, &cgType, pts))
        return NSBezierPathElementMoveTo;

    switch (cgType) {
    case kCGPathElementMoveToPoint:
        if (points) points[0] = NSMakePoint(pts[0].x, pts[0].y);
        return NSBezierPathElementMoveTo;
    case kCGPathElementAddLineToPoint:
        if (points) points[0] = NSMakePoint(pts[0].x, pts[0].y);
        return NSBezierPathElementLineTo;
    case kCGPathElementAddQuadCurveToPoint:
        if (points) {
            /* Degree-elevate quad (cp, end) to cubic for NSBezierPath callers. */
            points[0] = NSMakePoint(pts[0].x, pts[0].y);
            points[1] = NSMakePoint(pts[0].x, pts[0].y);
            points[2] = NSMakePoint(pts[1].x, pts[1].y);
        }
        return NSBezierPathElementCurveTo;
    case kCGPathElementAddCurveToPoint:
        if (points) {
            points[0] = NSMakePoint(pts[0].x, pts[0].y);
            points[1] = NSMakePoint(pts[1].x, pts[1].y);
            points[2] = NSMakePoint(pts[2].x, pts[2].y);
        }
        return NSBezierPathElementCurveTo;
    case kCGPathElementCloseSubpath:
        return NSBezierPathElementClosePath;
    }
    return NSBezierPathElementMoveTo;
}

- (NSBezierPathElement)elementAtIndex:(NSInteger)index
{
    return [self elementAtIndex:index associatedPoints:NULL];
}

- (void)moveToPoint:(NSPoint)point
{
    if (_path) CGPathMoveToPoint(_path, NULL, point.x, point.y);
}

- (void)lineToPoint:(NSPoint)point
{
    if (_path) CGPathAddLineToPoint(_path, NULL, point.x, point.y);
}

- (void)curveToPoint:(NSPoint)endPoint controlPoint1:(NSPoint)cp1 controlPoint2:(NSPoint)cp2
{
    if (_path) CGPathAddCurveToPoint(_path, NULL, cp1.x, cp1.y, cp2.x, cp2.y, endPoint.x, endPoint.y);
}

- (void)relativeMoveToPoint:(NSPoint)point
{
    NSPoint cur = [self currentPoint];
    [self moveToPoint:NSMakePoint(cur.x + point.x, cur.y + point.y)];
}

- (void)relativeLineToPoint:(NSPoint)point
{
    NSPoint cur = [self currentPoint];
    [self lineToPoint:NSMakePoint(cur.x + point.x, cur.y + point.y)];
}

- (void)relativeCurveToPoint:(NSPoint)endPoint controlPoint1:(NSPoint)cp1 controlPoint2:(NSPoint)cp2
{
    NSPoint cur = [self currentPoint];
    [self curveToPoint:NSMakePoint(cur.x + endPoint.x, cur.y + endPoint.y)
         controlPoint1:NSMakePoint(cur.x + cp1.x, cur.y + cp1.y)
         controlPoint2:NSMakePoint(cur.x + cp2.x, cur.y + cp2.y)];
}

- (void)closePath
{
    if (_path) CGPathCloseSubpath(_path);
}

- (void)removeAllPoints
{
    if (_path) CGPathRelease(_path);
    _path = CGPathCreateMutable();
}

- (void)appendBezierPath:(NSBezierPath *)path
{
    if (_path && path && path->_path)
        CGPathAddPath(_path, NULL, path->_path);
}

- (void)appendBezierPathWithRect:(NSRect)rect
{
    if (_path) CGPathAddRect(_path, NULL, NSRectToCGRect(rect));
}

- (void)appendBezierPathWithOvalInRect:(NSRect)rect
{
    if (_path) CGPathAddEllipseInRect(_path, NULL, NSRectToCGRect(rect));
}

- (void)appendBezierPathWithRoundedRect:(NSRect)rect xRadius:(CGFloat)xRadius yRadius:(CGFloat)yRadius
{
    if (_path) CGPathAddRoundedRect(_path, NULL, NSRectToCGRect(rect), xRadius, yRadius);
}

- (void)transformUsingAffineTransform:(NSAffineTransform *)transform
{
    if (!_path || !transform)
        return;
    CGAffineTransform m = kak_cg_from_ns_transform(transform);
    CGMutablePathRef xformed = CGPathCreateMutableCopyByTransformingPath(_path, &m);
    if (xformed) {
        CGPathRelease(_path);
        _path = xformed;
    }
}

- (BOOL)containsPoint:(NSPoint)point
{
    if (!_path || CGPathIsEmpty(_path))
        return NO;
    return CGPathContainsPoint(_path, NULL, CGPointMake(point.x, point.y),
                               _windingRule == NSWindingRuleEvenOdd) ? YES : NO;
}

- (void)fill
{
    if (!_path || CGPathIsEmpty(_path))
        return;
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    if (!ctx) return;
    CGContextBeginPath(ctx);
    CGContextAddPath(ctx, _path);
    if (_windingRule == NSWindingRuleEvenOdd)
        CGContextEOFillPath(ctx);
    else
        CGContextFillPath(ctx);
}

- (void)stroke
{
    if (!_path || CGPathIsEmpty(_path))
        return;
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    if (!ctx) return;
    CGContextSaveGState(ctx);
    CGContextSetLineWidth(ctx, _lineWidth);
    CGContextSetLineCap(ctx, (CGLineCap)_lineCapStyle);
    CGContextSetLineJoin(ctx, (CGLineJoin)_lineJoinStyle);
    CGContextBeginPath(ctx);
    CGContextAddPath(ctx, _path);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);
}

- (void)addClip
{
    if (!_path || CGPathIsEmpty(_path))
        return;
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    if (!ctx) return;
    CGContextBeginPath(ctx);
    CGContextAddPath(ctx, _path);
    if (_windingRule == NSWindingRuleEvenOdd)
        CGContextEOClip(ctx);
    else
        CGContextClip(ctx);
}

- (void)setClip
{
    [self addClip];
}

@end

/* --- NSAffineTransform (KidoAppKit) --- */

@implementation NSAffineTransform (KidoAppKit)

- (NSBezierPath *)transformBezierPath:(NSBezierPath *)path
{
    if (!path)
        return nil;
    NSBezierPath *copy = KAK_AUTORELEASE([path copy]);
    [copy transformUsingAffineTransform:self];
    return copy;
}

- (void)concat
{
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    if (!ctx) return;
    CGContextConcatCTM(ctx, kak_cg_from_ns_transform(self));
}

- (void)set
{
    [self concat];
}

@end

/* --- NSImageSymbolConfiguration --- */

enum {
    kAkImgMaxDim = 4096,
};

static CGFloat kak_clamp_img_dim(CGFloat v)
{
    if (!isfinite((double)v) || v <= 0.0)
        return 0.0;
    return v > (CGFloat)kAkImgMaxDim ? (CGFloat)kAkImgMaxDim : v;
}

@interface NSImageSymbolConfiguration () {
    CGFloat _pointSize;
    NSFontWeight _weight;
    NSImageSymbolScale _scale;
    BOOL _hasPointSize;
    BOOL _hasWeight;
    BOOL _hasScale;
    NSColor *_hierarchicalColor;
    NSArray *_paletteColors;
}
@end

@implementation NSImageSymbolConfiguration

@synthesize pointSize = _pointSize;
@synthesize weight = _weight;
@synthesize scale = _scale;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _pointSize = 0.0;
        _weight = NSFontWeightRegular;
        _scale = NSImageSymbolScaleMedium;
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [self init];
    if (self && coder) {
        if ([coder containsValueForKey:@"NSPointSize"]) {
            CGFloat ps = (CGFloat)[coder decodeDoubleForKey:@"NSPointSize"];
            if (isfinite((double)ps) && ps > 0.0) {
                _pointSize = fmin(ps, 1024.0);
                _hasPointSize = YES;
            }
        }
        if ([coder containsValueForKey:@"NSWeight"]) {
            CGFloat w = (CGFloat)[coder decodeDoubleForKey:@"NSWeight"];
            if (isfinite((double)w)) {
                _weight = w;
                _hasWeight = YES;
            }
        }
        if ([coder containsValueForKey:@"NSScale"]) {
            _scale = (NSImageSymbolScale)[coder decodeIntegerForKey:@"NSScale"];
            _hasScale = YES;
        }
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    if (!coder) return;
    if (_hasPointSize) [coder encodeDouble:(double)_pointSize forKey:@"NSPointSize"];
    if (_hasWeight) [coder encodeDouble:(double)_weight forKey:@"NSWeight"];
    if (_hasScale) [coder encodeInteger:(NSInteger)_scale forKey:@"NSScale"];
}

- (void)dealloc
{
    KAK_RELEASE(_hierarchicalColor);
    KAK_RELEASE(_paletteColors);
    KAK_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    NSImageSymbolConfiguration *cp = [[NSImageSymbolConfiguration allocWithZone:zone] init];
    cp->_pointSize = _pointSize;
    cp->_weight = _weight;
    cp->_scale = _scale;
    cp->_hasPointSize = _hasPointSize;
    cp->_hasWeight = _hasWeight;
    cp->_hasScale = _hasScale;
    cp->_hierarchicalColor = _hierarchicalColor ? [_hierarchicalColor copy] : nil;
    cp->_paletteColors = _paletteColors ? [_paletteColors copy] : nil;
    return cp;
}

+ (instancetype)configurationWithPointSize:(CGFloat)pointSize weight:(NSFontWeight)weight
{
    NSImageSymbolConfiguration *c = [[self alloc] init];
    if (isfinite((double)pointSize) && pointSize > 0.0) {
        c->_pointSize = fmin(pointSize, 1024.0);
        c->_hasPointSize = YES;
    }
    if (isfinite((double)weight)) {
        c->_weight = weight;
        c->_hasWeight = YES;
    }
    return KAK_AUTORELEASE(c);
}

+ (instancetype)configurationWithPointSize:(CGFloat)pointSize
                                    weight:(NSFontWeight)weight
                                     scale:(NSImageSymbolScale)scale
{
    NSImageSymbolConfiguration *c = [self configurationWithPointSize:pointSize weight:weight];
    c->_scale = scale;
    c->_hasScale = YES;
    return c;
}

+ (instancetype)configurationWithScale:(NSImageSymbolScale)scale
{
    NSImageSymbolConfiguration *c = [[self alloc] init];
    c->_scale = scale;
    c->_hasScale = YES;
    return KAK_AUTORELEASE(c);
}

+ (instancetype)configurationWithTextStyle:(NSString *)style
{
    CGFloat sz = 13.0;
    if ([style isKindOfClass:[NSString class]]) {
        if ([style rangeOfString:@"Title"].location != NSNotFound) sz = 18.0;
        else if ([style rangeOfString:@"Headline"].location != NSNotFound) sz = 14.0;
        else if ([style rangeOfString:@"Caption"].location != NSNotFound) sz = 11.0;
    }
    return [self configurationWithPointSize:sz weight:NSFontWeightRegular];
}

+ (instancetype)configurationWithHierarchicalColor:(NSColor *)hierarchicalColor
{
    NSImageSymbolConfiguration *c = [[self alloc] init];
    if ([hierarchicalColor isKindOfClass:[NSColor class]])
        c->_hierarchicalColor = [hierarchicalColor copy];
    return KAK_AUTORELEASE(c);
}

+ (instancetype)configurationWithPaletteColors:(NSArray *)paletteColors
{
    NSImageSymbolConfiguration *c = [[self alloc] init];
    if ([paletteColors isKindOfClass:[NSArray class]])
        c->_paletteColors = [paletteColors copy];
    return KAK_AUTORELEASE(c);
}

- (instancetype)configurationByApplyingConfiguration:(NSImageSymbolConfiguration *)configuration
{
    NSImageSymbolConfiguration *out = [self copy];
    if (configuration) {
        if (configuration->_hasPointSize) {
            out->_pointSize = configuration->_pointSize;
            out->_hasPointSize = YES;
        }
        if (configuration->_hasWeight) {
            out->_weight = configuration->_weight;
            out->_hasWeight = YES;
        }
        if (configuration->_hasScale) {
            out->_scale = configuration->_scale;
            out->_hasScale = YES;
        }
        if (configuration->_hierarchicalColor) {
            KAK_RELEASE(out->_hierarchicalColor);
            out->_hierarchicalColor = [configuration->_hierarchicalColor copy];
        }
        if (configuration->_paletteColors) {
            KAK_RELEASE(out->_paletteColors);
            out->_paletteColors = [configuration->_paletteColors copy];
        }
    }
    return KAK_AUTORELEASE(out);
}

@end

/* --- NSImage --- */

static CGImageRef kak_render_symbol_cgimage(NSString *symbolName, NSSize sz, NSImageSymbolConfiguration *cfg)
{
    CGFloat w = kak_clamp_img_dim(sz.width);
    CGFloat h = kak_clamp_img_dim(sz.height);
    if (w < 1.0) w = (cfg && cfg.pointSize > 1.0) ? cfg.pointSize : 16.0;
    if (h < 1.0) h = w;
    size_t pw = (size_t)ceil(w * 2.0);
    size_t ph = (size_t)ceil(h * 2.0);
    if (pw < 1u) pw = 1u;
    if (ph < 1u) ph = 1u;
    if (pw > (size_t)kAkImgMaxDim) pw = (size_t)kAkImgMaxDim;
    if (ph > (size_t)kAkImgMaxDim) ph = (size_t)kAkImgMaxDim;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, pw, ph, 8u, pw * 4u, cs,
                                             kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;

    CGContextScaleCTM(ctx, 2.0, 2.0);
    CGContextSetRGBStrokeColor(ctx, 0.92, 0.94, 0.98, 1.0);
    CGContextSetRGBFillColor(ctx, 0.92, 0.94, 0.98, 1.0);
    CGFloat lw = fmax(1.2, fmin(w, h) * 0.10);
    CGContextSetLineWidth(ctx, lw);
    CGContextSetLineCap(ctx, kCGLineCapRound);

    CGRect box = CGRectInset(CGRectMake(0.0, 0.0, w, h), lw, lw);
    CGFloat cx = CGRectGetMidX(box);
    CGFloat cy = CGRectGetMidY(box);
    CGFloat r = fmin(box.size.width, box.size.height) * 0.45;
    NSString *sym = [symbolName isKindOfClass:[NSString class]] ? symbolName : @"";

    if ([sym rangeOfString:@"clock"].location != NSNotFound) {
        CGContextStrokeEllipseInRect(ctx, CGRectMake(cx - r, cy - r, r * 2.0, r * 2.0));
        CGContextBeginPath(ctx);
        CGContextMoveToPoint(ctx, cx, cy);
        CGContextAddLineToPoint(ctx, cx, cy + r * 0.58);
        CGContextMoveToPoint(ctx, cx, cy);
        CGContextAddLineToPoint(ctx, cx + r * 0.45, cy);
        CGContextStrokePath(ctx);
    } else if ([sym rangeOfString:@"plus"].location != NSNotFound) {
        CGContextBeginPath(ctx);
        CGContextMoveToPoint(ctx, cx - r * 0.7, cy);
        CGContextAddLineToPoint(ctx, cx + r * 0.7, cy);
        CGContextMoveToPoint(ctx, cx, cy - r * 0.7);
        CGContextAddLineToPoint(ctx, cx, cy + r * 0.7);
        CGContextStrokePath(ctx);
    } else if ([sym rangeOfString:@"minus"].location != NSNotFound) {
        CGContextBeginPath(ctx);
        CGContextMoveToPoint(ctx, cx - r * 0.7, cy);
        CGContextAddLineToPoint(ctx, cx + r * 0.7, cy);
        CGContextStrokePath(ctx);
    } else if ([sym rangeOfString:@"xmark"].location != NSNotFound) {
        CGContextBeginPath(ctx);
        CGContextMoveToPoint(ctx, cx - r * 0.6, cy - r * 0.6);
        CGContextAddLineToPoint(ctx, cx + r * 0.6, cy + r * 0.6);
        CGContextMoveToPoint(ctx, cx - r * 0.6, cy + r * 0.6);
        CGContextAddLineToPoint(ctx, cx + r * 0.6, cy - r * 0.6);
        CGContextStrokePath(ctx);
    } else if ([sym rangeOfString:@"checkmark"].location != NSNotFound) {
        CGContextBeginPath(ctx);
        CGContextMoveToPoint(ctx, cx - r * 0.6, cy);
        CGContextAddLineToPoint(ctx, cx - r * 0.1, cy - r * 0.45);
        CGContextAddLineToPoint(ctx, cx + r * 0.65, cy + r * 0.5);
        CGContextStrokePath(ctx);
    } else {
        CGContextStrokeEllipseInRect(ctx, CGRectMake(cx - r, cy - r, r * 2.0, r * 2.0));
        CGContextFillEllipseInRect(ctx, CGRectMake(cx - r * 0.25, cy - r * 0.25, r * 0.5, r * 0.5));
    }

    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return img;
}

@implementation NSImage {
    NSSize _size;
    BOOL _template;
    NSString *_accessibilityDescription;
    NSString *_name;
    NSString *_symbolName;
    NSImageSymbolConfiguration *_symbolConfiguration;
    CGImageRef _cgImage;
    BOOL (^_drawingHandler)(NSRect dstRect);
    BOOL _drawingHandlerFlipped;
    CGContextRef _focusCtx;
    NSGraphicsContext *_prevFocusGC;
    BOOL _focusLocked;
}

@synthesize size = _size;
@synthesize template = _template;
@synthesize accessibilityDescription = _accessibilityDescription;
@synthesize name = _name;
@synthesize symbolConfiguration = _symbolConfiguration;

- (instancetype)init
{
    return [self initWithSize:NSZeroSize];
}

- (instancetype)initWithSize:(NSSize)size
{
    self = [super init];
    if (self) {
        _size = NSMakeSize(kak_clamp_img_dim(size.width), kak_clamp_img_dim(size.height));
    }
    return self;
}

- (instancetype)initWithData:(NSData *)data
{
    (void)data;
    return [self initWithSize:NSZeroSize];
}

- (instancetype)initWithContentsOfFile:(NSString *)fileName
{
    (void)fileName;
    return [self initWithSize:NSZeroSize];
}

- (instancetype)initWithCGImage:(CGImageRef)cgImage size:(NSSize)size
{
    NSSize useSz = size;
    if (cgImage && (useSz.width <= 0.0 || useSz.height <= 0.0)) {
        useSz = NSMakeSize((CGFloat)CGImageGetWidth(cgImage), (CGFloat)CGImageGetHeight(cgImage));
    }
    self = [self initWithSize:useSz];
    if (self && cgImage) {
        _cgImage = CGImageRetain(cgImage);
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    NSSize sz = NSZeroSize;
    if (coder && [coder containsValueForKey:@"NSSize"])
        sz = [coder decodeSizeForKey:@"NSSize"];
    self = [self initWithSize:sz];
    if (self && coder) {
        id nm = [coder decodeObjectForKey:@"NSName"];
        if ([nm isKindOfClass:[NSString class]])
            _name = [nm copy];
        _template = [coder decodeBoolForKey:@"NSIsTemplate"];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    if (!coder) return;
    [coder encodeSize:_size forKey:@"NSSize"];
    if (_name) [coder encodeObject:_name forKey:@"NSName"];
    [coder encodeBool:_template forKey:@"NSIsTemplate"];
}

- (void)dealloc
{
    if (_focusLocked)
        [self unlockFocus];
    if (_cgImage) CGImageRelease(_cgImage);
    KAK_RELEASE(_accessibilityDescription);
    KAK_RELEASE(_name);
    KAK_RELEASE(_symbolName);
    KAK_RELEASE(_symbolConfiguration);
    KAK_RELEASE(_drawingHandler);
    KAK_RELEASE(_prevFocusGC);
    KAK_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    NSImage *cp = [[NSImage allocWithZone:zone] initWithSize:_size];
    cp->_template = _template;
    cp->_accessibilityDescription = _accessibilityDescription ? [_accessibilityDescription copy] : nil;
    cp->_name = _name ? [_name copy] : nil;
    cp->_symbolName = _symbolName ? [_symbolName copy] : nil;
    cp->_symbolConfiguration = _symbolConfiguration ? [_symbolConfiguration copy] : nil;
    if (_cgImage) cp->_cgImage = CGImageRetain(_cgImage);
    if (_drawingHandler) cp->_drawingHandler = [_drawingHandler copy];
    cp->_drawingHandlerFlipped = _drawingHandlerFlipped;
    return cp;
}

+ (NSImage *)imageNamed:(NSString *)name
{
    if (![name isKindOfClass:[NSString class]] || name.length == 0u)
        return nil;
    NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(16.0, 16.0)];
    img->_name = [name copy];
    return KAK_AUTORELEASE(img);
}

+ (instancetype)imageWithSystemSymbolName:(NSString *)symbolName
                 accessibilityDescription:(NSString *)description
{
    if (![symbolName isKindOfClass:[NSString class]] || symbolName.length == 0u)
        return nil;
    NSImage *img = [[self alloc] initWithSize:NSMakeSize(16.0, 16.0)];
    img->_symbolName = [symbolName copy];
    img->_accessibilityDescription = description ? [description copy] : nil;
    img->_template = YES;
    img->_cgImage = kak_render_symbol_cgimage(symbolName, img->_size, nil);
    return KAK_AUTORELEASE(img);
}

+ (instancetype)imageWithSize:(NSSize)size
                      flipped:(BOOL)drawingHandlerShouldBeCalledWithFlippedContext
               drawingHandler:(BOOL (^)(NSRect dstRect))drawingHandler
{
    NSImage *img = [[self alloc] initWithSize:size];
    img->_drawingHandlerFlipped = drawingHandlerShouldBeCalledWithFlippedContext;
    if (drawingHandler)
        img->_drawingHandler = [drawingHandler copy];
    return KAK_AUTORELEASE(img);
}

- (NSImage *)imageWithSymbolConfiguration:(NSImageSymbolConfiguration *)configuration
{
    NSImage *cp = [self copy];
    if (configuration) {
        NSImageSymbolConfiguration *merged = cp->_symbolConfiguration
            ? KAK_RETAIN([cp->_symbolConfiguration configurationByApplyingConfiguration:configuration])
            : [configuration copy];
        KAK_RELEASE(cp->_symbolConfiguration);
        cp->_symbolConfiguration = merged;
        if (cp->_symbolConfiguration.pointSize > 0.0) {
            CGFloat s = kak_clamp_img_dim(cp->_symbolConfiguration.pointSize);
            if (s > 0.0)
                cp->_size = NSMakeSize(s, s);
        }
        if (cp->_symbolName) {
            if (cp->_cgImage) CGImageRelease(cp->_cgImage);
            cp->_cgImage = kak_render_symbol_cgimage(cp->_symbolName, cp->_size, cp->_symbolConfiguration);
        }
    }
    return KAK_AUTORELEASE(cp);
}

- (CGImageRef)kidoEnsureCGImageForSize:(NSSize)sz
{
    if (_cgImage)
        return _cgImage;
    if (!_drawingHandler)
        return NULL;
    CGFloat w = kak_clamp_img_dim(sz.width > 0.0 ? sz.width : _size.width);
    CGFloat h = kak_clamp_img_dim(sz.height > 0.0 ? sz.height : _size.height);
    if (w < 1.0 || h < 1.0)
        return NULL;
    size_t pw = (size_t)ceil(w * 2.0);
    size_t ph = (size_t)ceil(h * 2.0);
    if (pw > (size_t)kAkImgMaxDim) pw = (size_t)kAkImgMaxDim;
    if (ph > (size_t)kAkImgMaxDim) ph = (size_t)kAkImgMaxDim;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, pw, ph, 8u, pw * 4u, cs,
                                             kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;
    CGContextScaleCTM(ctx, 2.0, 2.0);
    if (_drawingHandlerFlipped) {
        CGContextTranslateCTM(ctx, 0.0, h);
        CGContextScaleCTM(ctx, 1.0, -1.0);
    }
    NSGraphicsContext *prev = KAK_RETAIN([NSGraphicsContext currentContext]);
    NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:_drawingHandlerFlipped];
    [NSGraphicsContext setCurrentContext:gc];
    (void)_drawingHandler(NSMakeRect(0.0, 0.0, w, h));
    [NSGraphicsContext setCurrentContext:prev];
    KAK_RELEASE(prev);
    _cgImage = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return _cgImage;
}

- (CGImageRef)CGImageForProposedRect:(NSRect *)proposedDestRect
                             context:(NSGraphicsContext *)referenceContext
                               hints:(NSDictionary *)hints
{
    (void)referenceContext; (void)hints;
    NSSize sz = (proposedDestRect && proposedDestRect->size.width > 0.0 && proposedDestRect->size.height > 0.0)
        ? proposedDestRect->size : _size;
    return [self kidoEnsureCGImageForSize:sz];
}

- (void)lockFocus
{
    [self lockFocusFlipped:NO];
}

- (void)lockFocusFlipped:(BOOL)flipped
{
    if (_focusLocked) return;
    CGFloat w = kak_clamp_img_dim(_size.width);
    CGFloat h = kak_clamp_img_dim(_size.height);
    if (w < 1.0) w = 16.0;
    if (h < 1.0) h = 16.0;
    size_t pw = (size_t)ceil(w * 2.0);
    size_t ph = (size_t)ceil(h * 2.0);
    if (pw > (size_t)kAkImgMaxDim) pw = (size_t)kAkImgMaxDim;
    if (ph > (size_t)kAkImgMaxDim) ph = (size_t)kAkImgMaxDim;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    _focusCtx = CGBitmapContextCreate(NULL, pw, ph, 8u, pw * 4u, cs,
                                      kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (!_focusCtx) return;
    CGContextScaleCTM(_focusCtx, 2.0, 2.0);
    if (flipped) {
        CGContextTranslateCTM(_focusCtx, 0.0, h);
        CGContextScaleCTM(_focusCtx, 1.0, -1.0);
    }
    if (_cgImage)
        CGContextDrawImage(_focusCtx, CGRectMake(0.0, 0.0, w, h), _cgImage);
    NSGraphicsContext *prevNext = KAK_RETAIN([NSGraphicsContext currentContext]);
    NSGraphicsContext *prevOld = _prevFocusGC;
    _prevFocusGC = prevNext;
    KAK_RELEASE(prevOld);
    NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithCGContext:_focusCtx flipped:flipped];
    [NSGraphicsContext setCurrentContext:gc];
    _focusLocked = YES;
}

- (void)unlockFocus
{
    if (!_focusLocked) return;
    _focusLocked = NO;
    [NSGraphicsContext setCurrentContext:_prevFocusGC];
    KAK_RELEASE(_prevFocusGC);
    _prevFocusGC = nil;
    if (_focusCtx) {
        CGImageRef nextImg = CGBitmapContextCreateImage(_focusCtx);
        if (nextImg) {
            if (_cgImage) CGImageRelease(_cgImage);
            _cgImage = nextImg;
        }
        CGContextRelease(_focusCtx);
        _focusCtx = NULL;
    }
}

- (void)drawInRect:(NSRect)rect
{
    [self drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
}

- (void)drawInRect:(NSRect)dstSpacePortionRect
          fromRect:(NSRect)srcSpacePortionRect
         operation:(NSCompositingOperation)op
          fraction:(CGFloat)delta
{
    (void)srcSpacePortionRect; (void)op;
    if (!isfinite((double)dstSpacePortionRect.size.width) ||
        !isfinite((double)dstSpacePortionRect.size.height) ||
        dstSpacePortionRect.size.width <= 0.0 ||
        dstSpacePortionRect.size.height <= 0.0)
        return;
    NSGraphicsContext *gc = [NSGraphicsContext currentContext];
    CGContextRef ctx = gc ? gc.CGContext : NULL;
    if (!ctx) return;

    CGContextSaveGState(ctx);
    if (isfinite((double)delta) && delta >= 0.0 && delta < 1.0)
        CGContextSetAlpha(ctx, delta);

    if (_drawingHandler && !_cgImage) {
        CGContextTranslateCTM(ctx, dstSpacePortionRect.origin.x, dstSpacePortionRect.origin.y);
        if (_drawingHandlerFlipped != gc.isFlipped) {
            CGContextTranslateCTM(ctx, 0.0, dstSpacePortionRect.size.height);
            CGContextScaleCTM(ctx, 1.0, -1.0);
        }
        (void)_drawingHandler(NSMakeRect(0.0, 0.0, dstSpacePortionRect.size.width, dstSpacePortionRect.size.height));
        CGContextRestoreGState(ctx);
        return;
    }

    CGImageRef img = [self kidoEnsureCGImageForSize:dstSpacePortionRect.size];
    if (img) {
        if (gc.isFlipped) {
            CGContextTranslateCTM(ctx, dstSpacePortionRect.origin.x,
                                  dstSpacePortionRect.origin.y + dstSpacePortionRect.size.height);
            CGContextScaleCTM(ctx, 1.0, -1.0);
            CGContextDrawImage(ctx, CGRectMake(0.0, 0.0, dstSpacePortionRect.size.width, dstSpacePortionRect.size.height), img);
        } else {
            CGContextDrawImage(ctx, NSRectToCGRect(dstSpacePortionRect), img);
        }
    }
    CGContextRestoreGState(ctx);
}

- (void)drawAtPoint:(NSPoint)point
           fromRect:(NSRect)fromRect
          operation:(NSCompositingOperation)op
           fraction:(CGFloat)delta
{
    NSSize sz = (fromRect.size.width > 0.0 && fromRect.size.height > 0.0) ? fromRect.size : _size;
    [self drawInRect:NSMakeRect(point.x, point.y, sz.width, sz.height)
            fromRect:fromRect
           operation:op
            fraction:delta];
}

- (void)drawInRect:(NSRect)dstSpacePortionRect
          fromRect:(NSRect)srcSpacePortionRect
         operation:(NSCompositingOperation)op
          fraction:(CGFloat)delta
    respectFlipped:(BOOL)respectContextIsFlipped
             hints:(NSDictionary *)hints
{
    (void)respectContextIsFlipped; (void)hints;
    [self drawInRect:dstSpacePortionRect fromRect:srcSpacePortionRect operation:op fraction:delta];
}

@end

/* --- NSString (KidoAppKitDrawing) --- */

static NSFont *kak_resolve_attr_font(NSDictionary *attrs)
{
    id raw = attrs ? attrs[NSFontAttributeName] : nil;
    if ([raw isKindOfClass:[NSFont class]])
        return (NSFont *)raw;
    if (raw && [raw respondsToSelector:@selector(fontName)] && [raw respondsToSelector:@selector(pointSize)]) {
        NSString *name = [raw fontName];
        CGFloat sz = ((CGFloat (*)(id, SEL))objc_msgSend)(raw, @selector(pointSize));
        if (name.length > 0u && isfinite((double)sz) && sz > 0.0) {
            NSFont *f = [NSFont fontWithName:name size:sz];
            if (f) return f;
        }
        if (isfinite((double)sz) && sz > 0.0)
            return [NSFont systemFontOfSize:sz];
    }
    return [NSFont systemFontOfSize:13.0];
}

static NSColor *kak_resolve_attr_color(NSDictionary *attrs)
{
    id raw = attrs ? attrs[NSForegroundColorAttributeName] : nil;
    if ([raw isKindOfClass:[NSColor class]])
        return (NSColor *)raw;
    if (raw && [raw respondsToSelector:@selector(getRed:green:blue:alpha:)]) {
        CGFloat r = 0.0, g = 0.0, b = 0.0, a = 1.0;
        if (((BOOL (*)(id, SEL, CGFloat *, CGFloat *, CGFloat *, CGFloat *))objc_msgSend)(
                raw, @selector(getRed:green:blue:alpha:), &r, &g, &b, &a)) {
            return [NSColor colorWithRed:r green:g blue:b alpha:a];
        }
    }
    return [NSColor labelColor];
}

static CGContextRef kak_current_drawing_cgcontext(void)
{
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    if (ctx) return ctx;
    typedef CGContextRef (*kui_get_ctx_fn)(void);
    static kui_get_ctx_fn sUiGetCtx = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        void *p = dlsym(RTLD_DEFAULT, "UIGraphicsGetCurrentContext");
        memcpy(&sUiGetCtx, &p, sizeof(p));
    });
    return sUiGetCtx ? sUiGetCtx() : NULL;
}

@implementation NSString (KidoAppKitDrawing)

- (NSSize)sizeWithAttributes:(NSDictionary *)attrs
{
    if (self.length == 0u) return NSZeroSize;
    NSFont *font = kak_resolve_attr_font(attrs);
    NSDictionary *useAttrs = @{ NSFontAttributeName: font };
    NSAttributedString *as = [[NSAttributedString alloc] initWithString:self attributes:useAttrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)as);
    KAK_RELEASE(as);
    if (!line) return NSZeroSize;
    CGFloat asc = 0.0, desc = 0.0, lead = 0.0;
    double w = CTLineGetTypographicBounds(line, &asc, &desc, &lead);
    CFRelease(line);
    if (!isfinite(w) || w < 0.0) w = 0.0;
    CGFloat h = asc + desc + lead;
    if (!isfinite((double)h) || h < 0.0) h = font.pointSize;
    return NSMakeSize((CGFloat)w, h);
}

- (CGRect)boundingRectWithSize:(CGSize)size
                       options:(NSInteger)options
                    attributes:(NSDictionary *)attrs
                       context:(id)context
{
    (void)options;
    (void)context;
    NSSize sz = [self sizeWithAttributes:attrs];
    CGFloat maxW = (isfinite((double)size.width) && size.width > 0.0) ? size.width : 1e9;
    CGFloat maxH = (isfinite((double)size.height) && size.height > 0.0) ? size.height : 1e9;
    CGFloat w = sz.width;
    CGFloat h = sz.height;
    if (w > maxW && maxW > 1.0 && (options & 1)) {
        double lines = ceil((double)w / (double)maxW);
        if (!isfinite(lines) || lines < 1.0) lines = 1.0;
        w = maxW;
        h = (CGFloat)fmin((double)maxH, (double)sz.height * lines);
    }
    return CGRectMake(0.0, 0.0, w, h);
}

- (void)drawInRect:(NSRect)rect withAttributes:(NSDictionary *)attrs
{
    if (self.length == 0u) return;
    CGContextRef ctx = kak_current_drawing_cgcontext();
    if (!ctx) return;
    NSFont *font = kak_resolve_attr_font(attrs);
    NSColor *col = kak_resolve_attr_color(attrs);
    NSTextAlignment align = NSTextAlignmentLeft;
    id ps = attrs[NSParagraphStyleAttributeName];
    if ([ps isKindOfClass:[NSParagraphStyle class]])
        align = [(NSParagraphStyle *)ps alignment];
    KidoAKDrawCTText(ctx, self, font, col, rect, align);
}

- (void)drawAtPoint:(CGPoint)point withAttributes:(NSDictionary *)attrs
{
    if (self.length == 0u) return;
    NSSize sz = [self sizeWithAttributes:attrs];
    [self drawInRect:NSMakeRect(point.x, point.y, sz.width, sz.height) withAttributes:attrs];
}

@end
