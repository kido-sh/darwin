/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room AppKit 2D vector drawing: NSBezierPath (backed by CoreGraphics
 * CGPath + 4x AA rasterizer), NSShadow, and NSAffineTransform (KidoAppKit).
 */
#import "KidoAppKitInternal.h"

#include <math.h>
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
