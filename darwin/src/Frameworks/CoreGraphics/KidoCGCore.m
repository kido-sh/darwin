/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoCGInternal.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {
    kKcgTypeColorSpace   = 0x4B434701u,
    kKcgTypeColor        = 0x4B434702u,
    kKcgTypeDataProvider = 0x4B434703u,
    kKcgTypeImage        = 0x4B434704u,
    kKcgTypePath         = 0x4B434705u,
    kKcgTypeFont         = 0x4B434706u,
    kKcgTypeEvent        = 0x4B434708u,
    kKcgInitPathCap      = 32u,
    kKcgMaxDim           = 16384u,
    kKcgMaxPathOps       = 1048576u,
    kKcgMaxArcSteps      = 256,
};

extern uint64_t KidoSkyLightGetCurrentModifierFlags(void);

static inline bool kcg_rect_finite_core(CGRect r)
{
    return isfinite(r.origin.x) && isfinite(r.origin.y) &&
           isfinite(r.size.width) && isfinite(r.size.height);
}

/* --- Geometry Constants & Functions --- */

const CGPoint CGPointZero = { 0.0, 0.0 };
const CGSize CGSizeZero = { 0.0, 0.0 };
const CGRect CGRectZero = { { 0.0, 0.0 }, { 0.0, 0.0 } };
const CGRect CGRectNull = { { INFINITY, INFINITY }, { 0.0, 0.0 } };
const CGRect CGRectInfinite = { { -INFINITY, -INFINITY }, { INFINITY, INFINITY } };

bool CGRectIsNull(CGRect rect)
{
    return isinf(rect.origin.x) && rect.origin.x > 0.0;
}

bool CGRectIsInfinite(CGRect rect)
{
    if (CGRectIsNull(rect))
        return false;
    return isinf(rect.size.width) || isinf(rect.size.height);
}

CGRect CGRectStandardize(CGRect rect)
{
    if (CGRectIsNull(rect))
        return rect;
    if (rect.size.width < 0.0) {
        rect.origin.x += rect.size.width;
        rect.size.width = -rect.size.width;
    }
    if (rect.size.height < 0.0) {
        rect.origin.y += rect.size.height;
        rect.size.height = -rect.size.height;
    }
    return rect;
}

bool CGRectIsEmpty(CGRect rect)
{
    return CGRectIsNull(rect) || rect.size.width == 0.0 || rect.size.height == 0.0;
}

CGFloat CGRectGetMinX(CGRect rect)
{
    if (CGRectIsNull(rect)) return INFINITY;
    CGRect s = CGRectStandardize(rect);
    return s.origin.x;
}

CGFloat CGRectGetMidX(CGRect rect)
{
    if (CGRectIsNull(rect)) return INFINITY;
    CGRect s = CGRectStandardize(rect);
    if (isinf(s.origin.x) && s.origin.x < 0.0 && isinf(s.size.width) && s.size.width > 0.0)
        return 0.0;
    return s.origin.x + s.size.width * 0.5;
}

CGFloat CGRectGetMaxX(CGRect rect)
{
    if (CGRectIsNull(rect)) return INFINITY;
    CGRect s = CGRectStandardize(rect);
    if (isinf(s.origin.x) && s.origin.x < 0.0 && isinf(s.size.width) && s.size.width > 0.0)
        return INFINITY;
    return s.origin.x + s.size.width;
}

CGFloat CGRectGetMinY(CGRect rect)
{
    if (CGRectIsNull(rect)) return INFINITY;
    CGRect s = CGRectStandardize(rect);
    return s.origin.y;
}

CGFloat CGRectGetMidY(CGRect rect)
{
    if (CGRectIsNull(rect)) return INFINITY;
    CGRect s = CGRectStandardize(rect);
    if (isinf(s.origin.y) && s.origin.y < 0.0 && isinf(s.size.height) && s.size.height > 0.0)
        return 0.0;
    return s.origin.y + s.size.height * 0.5;
}

CGFloat CGRectGetMaxY(CGRect rect)
{
    if (CGRectIsNull(rect)) return INFINITY;
    CGRect s = CGRectStandardize(rect);
    if (isinf(s.origin.y) && s.origin.y < 0.0 && isinf(s.size.height) && s.size.height > 0.0)
        return INFINITY;
    return s.origin.y + s.size.height;
}

CGFloat CGRectGetWidth(CGRect rect) { return CGRectIsNull(rect) ? 0.0 : fabs(rect.size.width); }
CGFloat CGRectGetHeight(CGRect rect) { return CGRectIsNull(rect) ? 0.0 : fabs(rect.size.height); }

bool CGPointEqualToPoint(CGPoint a, CGPoint b) { return a.x == b.x && a.y == b.y; }
bool CGSizeEqualToSize(CGSize a, CGSize b) { return a.width == b.width && a.height == b.height; }

bool CGRectEqualToRect(CGRect a, CGRect b)
{
    if (CGRectIsNull(a) && CGRectIsNull(b))
        return true;
    if (CGRectIsNull(a) || CGRectIsNull(b))
        return false;
    CGRect sa = CGRectStandardize(a);
    CGRect sb = CGRectStandardize(b);
    return CGPointEqualToPoint(sa.origin, sb.origin) && CGSizeEqualToSize(sa.size, sb.size);
}

CGRect CGRectOffset(CGRect rect, CGFloat dx, CGFloat dy)
{
    if (CGRectIsNull(rect))
        return rect;
    rect.origin.x += dx;
    rect.origin.y += dy;
    return rect;
}

CGRect CGRectInset(CGRect rect, CGFloat dx, CGFloat dy)
{
    if (CGRectIsNull(rect))
        return rect;
    CGRect s = CGRectStandardize(rect);
    s.origin.x += dx;
    s.origin.y += dy;
    s.size.width -= dx * 2.0;
    s.size.height -= dy * 2.0;
    if (s.size.width < 0.0 || s.size.height < 0.0)
        return CGRectNull;
    return s;
}

CGRect CGRectIntegral(CGRect rect)
{
    if (CGRectIsNull(rect))
        return rect;
    CGRect s = CGRectStandardize(rect);
    CGFloat minX = floor(s.origin.x);
    CGFloat minY = floor(s.origin.y);
    CGFloat maxX = ceil(s.origin.x + s.size.width);
    CGFloat maxY = ceil(s.origin.y + s.size.height);
    return CGRectMake(minX, minY, maxX - minX, maxY - minY);
}

CGRect CGRectUnion(CGRect r1, CGRect r2)
{
    if (CGRectIsNull(r1)) return r2;
    if (CGRectIsNull(r2)) return r1;
    if (CGRectIsInfinite(r1) || CGRectIsInfinite(r2))
        return CGRectInfinite;
    CGFloat x0 = fmin(CGRectGetMinX(r1), CGRectGetMinX(r2));
    CGFloat y0 = fmin(CGRectGetMinY(r1), CGRectGetMinY(r2));
    CGFloat x1 = fmax(CGRectGetMaxX(r1), CGRectGetMaxX(r2));
    CGFloat y1 = fmax(CGRectGetMaxY(r1), CGRectGetMaxY(r2));
    return CGRectMake(x0, y0, x1 - x0, y1 - y0);
}

CGRect CGRectIntersection(CGRect r1, CGRect r2)
{
    if (CGRectIsNull(r1) || CGRectIsNull(r2))
        return CGRectNull;
    if (CGRectIsInfinite(r1) && CGRectIsInfinite(r2))
        return CGRectInfinite;
    if (CGRectIsInfinite(r1))
        return CGRectStandardize(r2);
    if (CGRectIsInfinite(r2))
        return CGRectStandardize(r1);
    CGFloat x0 = fmax(CGRectGetMinX(r1), CGRectGetMinX(r2));
    CGFloat y0 = fmax(CGRectGetMinY(r1), CGRectGetMinY(r2));
    CGFloat x1 = fmin(CGRectGetMaxX(r1), CGRectGetMaxX(r2));
    CGFloat y1 = fmin(CGRectGetMaxY(r1), CGRectGetMaxY(r2));
    if (x1 < x0 || y1 < y0)
        return CGRectNull;
    return CGRectMake(x0, y0, x1 - x0, y1 - y0);
}

bool CGRectContainsPoint(CGRect rect, CGPoint point)
{
    if (CGRectIsEmpty(rect))
        return false;
    return point.x >= CGRectGetMinX(rect) && point.x < CGRectGetMaxX(rect) &&
           point.y >= CGRectGetMinY(rect) && point.y < CGRectGetMaxY(rect);
}

bool CGRectContainsRect(CGRect rect1, CGRect rect2)
{
    if (CGRectIsNull(rect1) || CGRectIsNull(rect2))
        return false;
    return CGRectEqualToRect(CGRectUnion(rect1, rect2), rect1);
}

bool CGRectIntersectsRect(CGRect rect1, CGRect rect2)
{
    return !CGRectIsEmpty(CGRectIntersection(rect1, rect2));
}

/* --- Affine Transform --- */

const CGAffineTransform CGAffineTransformIdentity = { 1.0, 0.0, 0.0, 1.0, 0.0, 0.0 };

CGAffineTransform CGAffineTransformMake(CGFloat a, CGFloat b, CGFloat c,
                                        CGFloat d, CGFloat tx, CGFloat ty)
{
    CGAffineTransform t = { a, b, c, d, tx, ty };
    return t;
}

CGAffineTransform CGAffineTransformMakeTranslation(CGFloat tx, CGFloat ty)
{
    return CGAffineTransformMake(1.0, 0.0, 0.0, 1.0, tx, ty);
}

CGAffineTransform CGAffineTransformMakeScale(CGFloat sx, CGFloat sy)
{
    return CGAffineTransformMake(sx, 0.0, 0.0, sy, 0.0, 0.0);
}

CGAffineTransform CGAffineTransformMakeRotation(CGFloat angle)
{
    CGFloat c = cos(angle);
    CGFloat s = sin(angle);
    return CGAffineTransformMake(c, s, -s, c, 0.0, 0.0);
}

bool CGAffineTransformEqualToTransform(CGAffineTransform t1, CGAffineTransform t2)
{
    return t1.a == t2.a && t1.b == t2.b && t1.c == t2.c &&
           t1.d == t2.d && t1.tx == t2.tx && t1.ty == t2.ty;
}

bool CGAffineTransformIsIdentity(CGAffineTransform t)
{
    return CGAffineTransformEqualToTransform(t, CGAffineTransformIdentity);
}

CGAffineTransform CGAffineTransformConcat(CGAffineTransform t1, CGAffineTransform t2)
{
    return CGAffineTransformMake(
        t1.a * t2.a + t1.b * t2.c,
        t1.a * t2.b + t1.b * t2.d,
        t1.c * t2.a + t1.d * t2.c,
        t1.c * t2.b + t1.d * t2.d,
        t1.tx * t2.a + t1.ty * t2.c + t2.tx,
        t1.tx * t2.b + t1.ty * t2.d + t2.ty
    );
}

CGAffineTransform CGAffineTransformTranslate(CGAffineTransform t, CGFloat tx, CGFloat ty)
{
    return CGAffineTransformConcat(CGAffineTransformMakeTranslation(tx, ty), t);
}

CGAffineTransform CGAffineTransformScale(CGAffineTransform t, CGFloat sx, CGFloat sy)
{
    return CGAffineTransformConcat(CGAffineTransformMakeScale(sx, sy), t);
}

CGAffineTransform CGAffineTransformRotate(CGAffineTransform t, CGFloat angle)
{
    return CGAffineTransformConcat(CGAffineTransformMakeRotation(angle), t);
}

CGAffineTransform CGAffineTransformInvert(CGAffineTransform t)
{
    CGFloat det = t.a * t.d - t.b * t.c;
    if (fabs(det) < 1e-12)
        return t;
    CGFloat inv = 1.0 / det;
    return CGAffineTransformMake(
        t.d * inv,
        -t.b * inv,
        -t.c * inv,
        t.a * inv,
        (t.c * t.ty - t.d * t.tx) * inv,
        (t.b * t.tx - t.a * t.ty) * inv
    );
}

CGPoint CGPointApplyAffineTransform(CGPoint p, CGAffineTransform t)
{
    return CGPointMake(t.a * p.x + t.c * p.y + t.tx,
                       t.b * p.x + t.d * p.y + t.ty);
}

CGSize CGSizeApplyAffineTransform(CGSize s, CGAffineTransform t)
{
    return CGSizeMake(t.a * s.width + t.c * s.height,
                      t.b * s.width + t.d * s.height);
}

CGRect CGRectApplyAffineTransform(CGRect rect, CGAffineTransform t)
{
    if (CGRectIsNull(rect))
        return rect;
    CGPoint p0 = CGPointApplyAffineTransform(CGPointMake(CGRectGetMinX(rect), CGRectGetMinY(rect)), t);
    CGPoint p1 = CGPointApplyAffineTransform(CGPointMake(CGRectGetMaxX(rect), CGRectGetMinY(rect)), t);
    CGPoint p2 = CGPointApplyAffineTransform(CGPointMake(CGRectGetMinX(rect), CGRectGetMaxY(rect)), t);
    CGPoint p3 = CGPointApplyAffineTransform(CGPointMake(CGRectGetMaxX(rect), CGRectGetMaxY(rect)), t);
    CGFloat minX = fmin(fmin(p0.x, p1.x), fmin(p2.x, p3.x));
    CGFloat maxX = fmax(fmax(p0.x, p1.x), fmax(p2.x, p3.x));
    CGFloat minY = fmin(fmin(p0.y, p1.y), fmin(p2.y, p3.y));
    CGFloat maxY = fmax(fmax(p0.y, p1.y), fmax(p2.y, p3.y));
    return CGRectMake(minX, minY, maxX - minX, maxY - minY);
}

/* --- ColorSpace --- */

const CFStringRef kCGColorSpaceGenericGray = CFSTR("kCGColorSpaceGenericGray");
const CFStringRef kCGColorSpaceGenericGrayGamma2_2 = CFSTR("kCGColorSpaceGenericGrayGamma2_2");
const CFStringRef kCGColorSpaceLinearGray = CFSTR("kCGColorSpaceLinearGray");
const CFStringRef kCGColorSpaceExtendedGray = CFSTR("kCGColorSpaceExtendedGray");
const CFStringRef kCGColorSpaceExtendedLinearGray = CFSTR("kCGColorSpaceExtendedLinearGray");
const CFStringRef kCGColorSpaceGenericRGB = CFSTR("kCGColorSpaceGenericRGB");
const CFStringRef kCGColorSpaceSRGB = CFSTR("kCGColorSpaceSRGB");
const CFStringRef kCGColorSpaceLinearSRGB = CFSTR("kCGColorSpaceLinearSRGB");
const CFStringRef kCGColorSpaceDisplayP3 = CFSTR("kCGColorSpaceDisplayP3");
const CFStringRef kCGColorSpaceExtendedSRGB = CFSTR("kCGColorSpaceExtendedSRGB");
const CFStringRef kCGColorSpaceExtendedLinearSRGB = CFSTR("kCGColorSpaceExtendedLinearSRGB");

@implementation KidoCGColorSpace
- (CFTypeID)_cfTypeID { return kKcgTypeColorSpace; }
- (void)dealloc
{
    KCG_RELEASE(_name);
    KCG_SUPER_DEALLOC();
}
@end

CFTypeID CGColorSpaceGetTypeID(void) { return kKcgTypeColorSpace; }

CGColorSpaceRef CGColorSpaceCreateDeviceGray(void)
{
    KidoCGColorSpace *cs = [[KidoCGColorSpace alloc] init];
    cs.model = kCGColorSpaceModelMonochrome;
    cs.numComponents = 1u;
    cs.name = @"kCGColorSpaceGenericGray";
    return (CGColorSpaceRef)KCG_BRIDGE_RETAIN(cs);
}

CGColorSpaceRef CGColorSpaceCreateDeviceRGB(void)
{
    KidoCGColorSpace *cs = [[KidoCGColorSpace alloc] init];
    cs.model = kCGColorSpaceModelRGB;
    cs.numComponents = 3u;
    cs.name = @"kCGColorSpaceSRGB";
    return (CGColorSpaceRef)KCG_BRIDGE_RETAIN(cs);
}

static BOOL kcg_name_is_monochrome(NSString *ns)
{
    if (!ns) return NO;
    return [ns isEqualToString:@"kCGColorSpaceGenericGray"] ||
           [ns isEqualToString:@"kCGColorSpaceGenericGrayGamma2_2"] ||
           [ns isEqualToString:@"kCGColorSpaceLinearGray"] ||
           [ns isEqualToString:@"kCGColorSpaceExtendedGray"] ||
           [ns isEqualToString:@"kCGColorSpaceExtendedLinearGray"] ||
           [ns rangeOfString:@"Gray" options:NSCaseInsensitiveSearch].location != NSNotFound;
}

CGColorSpaceRef CGColorSpaceCreateWithName(CFStringRef name)
{
    if (!name)
        return NULL;
    NSString *ns = KCG_BRIDGE(NSString *, name);
    KidoCGColorSpace *cs = [[KidoCGColorSpace alloc] init];
    cs.name = ns;
    if (kcg_name_is_monochrome(ns)) {
        cs.model = kCGColorSpaceModelMonochrome;
        cs.numComponents = 1u;
    } else {
        cs.model = kCGColorSpaceModelRGB;
        cs.numComponents = 3u;
    }
    return (CGColorSpaceRef)KCG_BRIDGE_RETAIN(cs);
}

CGColorSpaceRef CGColorSpaceRetain(CGColorSpaceRef space)
{
    if (!space) return NULL;
    CFRetain((CFTypeRef)space);
    return space;
}

void CGColorSpaceRelease(CGColorSpaceRef space)
{
    if (space)
        CFRelease((CFTypeRef)space);
}

size_t CGColorSpaceGetNumberOfComponents(CGColorSpaceRef space)
{
    KidoCGColorSpace *cs = KCG_BRIDGE(KidoCGColorSpace *, space);
    return cs ? cs.numComponents : 0u;
}

CGColorSpaceModel CGColorSpaceGetModel(CGColorSpaceRef space)
{
    KidoCGColorSpace *cs = KCG_BRIDGE(KidoCGColorSpace *, space);
    return cs ? cs.model : kCGColorSpaceModelUnknown;
}

CFStringRef CGColorSpaceGetName(CGColorSpaceRef space)
{
    KidoCGColorSpace *cs = KCG_BRIDGE(KidoCGColorSpace *, space);
    return cs ? KCG_BRIDGE(CFStringRef, cs.name) : NULL;
}

CFPropertyListRef CGColorSpaceCopyPropertyList(CGColorSpaceRef space)
{
    KidoCGColorSpace *cs = KCG_BRIDGE(KidoCGColorSpace *, space);
    if (!cs || cs.name.length == 0u)
        return NULL;
    return (CFPropertyListRef)CFStringCreateCopy(kCFAllocatorDefault,
                                                 KCG_BRIDGE(CFStringRef, cs.name));
}

/* --- Color --- */

@implementation KidoCGColor
- (CFTypeID)_cfTypeID { return kKcgTypeColor; }
- (void)dealloc
{
    KCG_RELEASE(_colorSpace);
    KCG_SUPER_DEALLOC();
}
- (void)getRGBA:(float [4])outRGBA
{
    if (!outRGBA) return;
    if (_numComponents == 2u) {
        float g = (float)_components[0];
        outRGBA[0] = g;
        outRGBA[1] = g;
        outRGBA[2] = g;
        outRGBA[3] = (float)_components[1];
    } else if (_numComponents >= 4u) {
        outRGBA[0] = (float)_components[0];
        outRGBA[1] = (float)_components[1];
        outRGBA[2] = (float)_components[2];
        outRGBA[3] = (float)_components[3];
    } else {
        outRGBA[0] = outRGBA[1] = outRGBA[2] = 0.0f;
        outRGBA[3] = 1.0f;
    }
}
- (BOOL)isEqual:(id)other
{
    if (self == other) return YES;
    if (![other isKindOfClass:[KidoCGColor class]]) return NO;
    KidoCGColor *o = (KidoCGColor *)other;
    if (_numComponents != o->_numComponents) return NO;
    for (size_t i = 0; i < _numComponents; i++) {
        if (fabs(_components[i] - o->_components[i]) > 1e-6)
            return NO;
    }
    return YES;
}
@end

CFTypeID CGColorGetTypeID(void) { return kKcgTypeColor; }

CGColorRef CGColorCreate(CGColorSpaceRef space, const CGFloat *components)
{
    if (!space || !components)
        return NULL;
    KidoCGColorSpace *cs = KCG_BRIDGE(KidoCGColorSpace *, space);
    size_t n = cs.numComponents + 1u;
    if (n > 5u) n = 5u;
    KidoCGColor *col = [[KidoCGColor alloc] init];
    col.colorSpace = cs;
    col.numComponents = n;
    for (size_t i = 0; i < n; i++)
        col->_components[i] = components[i];
    return (CGColorRef)KCG_BRIDGE_RETAIN(col);
}

CGColorRef CGColorCreateGenericGray(CGFloat gray, CGFloat alpha)
{
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
    CGFloat comps[2] = { gray, alpha };
    CGColorRef c = CGColorCreate(cs, comps);
    CGColorSpaceRelease(cs);
    return c;
}

CGColorRef CGColorCreateGenericRGB(CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha)
{
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[4] = { red, green, blue, alpha };
    CGColorRef c = CGColorCreate(cs, comps);
    CGColorSpaceRelease(cs);
    return c;
}

CGColorRef CGColorCreateSRGB(CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha)
{
    return CGColorCreateGenericRGB(red, green, blue, alpha);
}

CGColorRef CGColorCreateCopy(CGColorRef color)
{
    KidoCGColor *c = KCG_BRIDGE(KidoCGColor *, color);
    if (!c) return NULL;
    return CGColorCreate(KCG_BRIDGE(CGColorSpaceRef, c.colorSpace), c->_components);
}

CGColorRef CGColorCreateCopyWithAlpha(CGColorRef color, CGFloat alpha)
{
    KidoCGColor *c = KCG_BRIDGE(KidoCGColor *, color);
    if (!c || c.numComponents == 0u) return NULL;
    CGFloat comps[5];
    memcpy(comps, c->_components, sizeof(comps));
    comps[c.numComponents - 1u] = alpha;
    return CGColorCreate(KCG_BRIDGE(CGColorSpaceRef, c.colorSpace), comps);
}

CGColorRef CGColorRetain(CGColorRef color)
{
    if (!color) return NULL;
    CFRetain((CFTypeRef)color);
    return color;
}

void CGColorRelease(CGColorRef color)
{
    if (color) CFRelease((CFTypeRef)color);
}

bool CGColorEqualToColor(CGColorRef color1, CGColorRef color2)
{
    if (color1 == color2) return true;
    if (!color1 || !color2) return false;
    return [KCG_BRIDGE(KidoCGColor *, color1) isEqual:KCG_BRIDGE(KidoCGColor *, color2)] ? true : false;
}

size_t CGColorGetNumberOfComponents(CGColorRef color)
{
    KidoCGColor *c = KCG_BRIDGE(KidoCGColor *, color);
    return c ? c.numComponents : 0u;
}

const CGFloat *CGColorGetComponents(CGColorRef color)
{
    KidoCGColor *c = KCG_BRIDGE(KidoCGColor *, color);
    return c ? c->_components : NULL;
}

CGFloat CGColorGetAlpha(CGColorRef color)
{
    KidoCGColor *c = KCG_BRIDGE(KidoCGColor *, color);
    if (!c || c.numComponents == 0u) return 0.0;
    return c->_components[c.numComponents - 1u];
}

CGColorSpaceRef CGColorGetColorSpace(CGColorRef color)
{
    KidoCGColor *c = KCG_BRIDGE(KidoCGColor *, color);
    return c ? KCG_BRIDGE(CGColorSpaceRef, c.colorSpace) : NULL;
}

/* --- DataProvider --- */

@implementation KidoCGDataProvider
- (CFTypeID)_cfTypeID { return kKcgTypeDataProvider; }
- (const void *)bytes { return _ownedData ? _ownedData.bytes : _bytes; }
- (size_t)length { return _ownedData ? _ownedData.length : _size; }
- (void)dealloc
{
    if (_releaseCB && _bytes)
        _releaseCB(_info, _bytes, _size);
    KCG_RELEASE(_ownedData);
    KCG_SUPER_DEALLOC();
}
@end

CFTypeID CGDataProviderGetTypeID(void) { return kKcgTypeDataProvider; }

CGDataProviderRef CGDataProviderCreateWithData(void *info,
                                               const void *data,
                                               size_t size,
                                               CGDataProviderReleaseDataCallback releaseData)
{
    KidoCGDataProvider *p = [[KidoCGDataProvider alloc] init];
    p->_info = info;
    p->_bytes = data;
    p->_size = size;
    p->_releaseCB = releaseData;
    return (CGDataProviderRef)KCG_BRIDGE_RETAIN(p);
}

CGDataProviderRef CGDataProviderCreateWithCFData(CFDataRef data)
{
    if (!data) return NULL;
    KidoCGDataProvider *p = [[KidoCGDataProvider alloc] init];
    p->_ownedData = [KCG_BRIDGE(NSData *, data) copy];
    return (CGDataProviderRef)KCG_BRIDGE_RETAIN(p);
}

CGDataProviderRef CGDataProviderCreateWithFilename(const char *filename)
{
    if (!filename || !filename[0]) return NULL;
    NSString *path = [NSString stringWithUTF8String:filename];
    NSData *d = [NSData dataWithContentsOfFile:path];
    if (!d) return NULL;
    KidoCGDataProvider *p = [[KidoCGDataProvider alloc] init];
    p->_ownedData = KCG_RETAIN(d);
    return (CGDataProviderRef)KCG_BRIDGE_RETAIN(p);
}

CFDataRef CGDataProviderCopyData(CGDataProviderRef provider)
{
    KidoCGDataProvider *p = KCG_BRIDGE(KidoCGDataProvider *, provider);
    if (!p) return NULL;
    const void *b = [p bytes];
    size_t n = [p length];
    return CFDataCreate(kCFAllocatorDefault, (const UInt8 *)b, (CFIndex)n);
}

CGDataProviderRef CGDataProviderRetain(CGDataProviderRef provider)
{
    if (!provider) return NULL;
    CFRetain((CFTypeRef)provider);
    return provider;
}

void CGDataProviderRelease(CGDataProviderRef provider)
{
    if (provider) CFRelease((CFTypeRef)provider);
}

/* --- Image --- */

@implementation KidoCGImage
- (CFTypeID)_cfTypeID { return kKcgTypeImage; }
- (void)dealloc
{
    KCG_RELEASE(_colorSpace);
    KCG_RELEASE(_provider);
    KCG_SUPER_DEALLOC();
}
@end

CFTypeID CGImageGetTypeID(void) { return kKcgTypeImage; }

CGImageRef CGImageCreate(size_t width,
                         size_t height,
                         size_t bitsPerComponent,
                         size_t bitsPerPixel,
                         size_t bytesPerRow,
                         CGColorSpaceRef space,
                         CGBitmapInfo bitmapInfo,
                         CGDataProviderRef provider,
                         const CGFloat *decode,
                         bool shouldInterpolate,
                         CGColorRenderingIntent intent)
{
    (void)decode;
    (void)intent;
    if (width == 0u || height == 0u || width > kKcgMaxDim || height > kKcgMaxDim ||
        bitsPerComponent != 8u || !provider)
        return NULL;
    size_t bppBytes = (bitsPerPixel == 8u) ? 1u : 4u;
    size_t minRow = 0u;
    size_t totalBytes = 0u;
    if (__builtin_mul_overflow(width, bppBytes, &minRow) ||
        bytesPerRow < minRow ||
        __builtin_mul_overflow(height, bytesPerRow, &totalBytes))
        return NULL;
    KidoCGImage *img = [[KidoCGImage alloc] init];
    img.width = width;
    img.height = height;
    img.bitsPerComponent = bitsPerComponent;
    img.bitsPerPixel = bitsPerPixel;
    img.bytesPerRow = bytesPerRow;
    img.colorSpace = KCG_BRIDGE(KidoCGColorSpace *, space);
    img.bitmapInfo = bitmapInfo;
    img.provider = KCG_BRIDGE(KidoCGDataProvider *, provider);
    img.shouldInterpolate = shouldInterpolate ? YES : NO;
    return (CGImageRef)KCG_BRIDGE_RETAIN(img);
}

CGImageRef CGImageCreateCopy(CGImageRef image)
{
    KidoCGImage *src = KCG_BRIDGE(KidoCGImage *, image);
    if (!src) return NULL;
    return CGImageCreate(src.width, src.height, src.bitsPerComponent, src.bitsPerPixel,
                         src.bytesPerRow, KCG_BRIDGE(CGColorSpaceRef, src.colorSpace),
                         src.bitmapInfo, KCG_BRIDGE(CGDataProviderRef, src.provider),
                         NULL, src.shouldInterpolate ? true : false, kCGRenderingIntentDefault);
}

CGImageRef CGImageRetain(CGImageRef image)
{
    if (!image) return NULL;
    CFRetain((CFTypeRef)image);
    return image;
}

void CGImageRelease(CGImageRef image)
{
    if (image) CFRelease((CFTypeRef)image);
}

size_t CGImageGetWidth(CGImageRef image) { KidoCGImage *i = KCG_BRIDGE(KidoCGImage *, image); return i ? i.width : 0u; }
size_t CGImageGetHeight(CGImageRef image) { KidoCGImage *i = KCG_BRIDGE(KidoCGImage *, image); return i ? i.height : 0u; }
size_t CGImageGetBitsPerComponent(CGImageRef image) { KidoCGImage *i = KCG_BRIDGE(KidoCGImage *, image); return i ? i.bitsPerComponent : 0u; }
size_t CGImageGetBitsPerPixel(CGImageRef image) { KidoCGImage *i = KCG_BRIDGE(KidoCGImage *, image); return i ? i.bitsPerPixel : 0u; }
size_t CGImageGetBytesPerRow(CGImageRef image) { KidoCGImage *i = KCG_BRIDGE(KidoCGImage *, image); return i ? i.bytesPerRow : 0u; }
CGColorSpaceRef CGImageGetColorSpace(CGImageRef image) { KidoCGImage *i = KCG_BRIDGE(KidoCGImage *, image); return i ? KCG_BRIDGE(CGColorSpaceRef, i.colorSpace) : NULL; }
CGBitmapInfo CGImageGetBitmapInfo(CGImageRef image) { KidoCGImage *i = KCG_BRIDGE(KidoCGImage *, image); return i ? i.bitmapInfo : 0u; }
CGImageAlphaInfo CGImageGetAlphaInfo(CGImageRef image) { return (CGImageAlphaInfo)(CGImageGetBitmapInfo(image) & kCGBitmapAlphaInfoMask); }
CGDataProviderRef CGImageGetDataProvider(CGImageRef image) { KidoCGImage *i = KCG_BRIDGE(KidoCGImage *, image); return i ? KCG_BRIDGE(CGDataProviderRef, i.provider) : NULL; }

/* --- Path --- */

static CGPoint kcg_xf(CGPoint p, const CGAffineTransform *m)
{
    return m ? CGPointApplyAffineTransform(p, *m) : p;
}

@implementation KidoCGPath

- (CFTypeID)_cfTypeID { return kKcgTypePath; }

- (void)dealloc
{
    free(_ops);
    KCG_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    KidoCGPath *cp = [[KidoCGPath allocWithZone:zone] init];
    if (_count > 0u) {
        cp->_ops = (kcg_path_op_t *)malloc(_count * sizeof(kcg_path_op_t));
        if (cp->_ops) {
            memcpy(cp->_ops, _ops, _count * sizeof(kcg_path_op_t));
            cp->_count = _count;
            cp->_cap = _count;
        }
    }
    cp->_current = _current;
    cp->_subStart = _subStart;
    cp->_hasCurrent = _hasCurrent;
    return cp;
}

- (void)clear
{
    _count = 0u;
    _current = CGPointZero;
    _subStart = CGPointZero;
    _hasCurrent = NO;
}

- (void)appendOp:(CGPathElementType)type p0:(CGPoint)p0 p1:(CGPoint)p1 p2:(CGPoint)p2
{
    if (_count >= kKcgMaxPathOps)
        return;
    if (_count == _cap) {
        size_t ncap = _cap ? (_cap * 2u) : kKcgInitPathCap;
        if (ncap > kKcgMaxPathOps) ncap = kKcgMaxPathOps;
        if (ncap <= _count) return;
        size_t allocBytes = 0u;
        if (__builtin_mul_overflow(ncap, sizeof(kcg_path_op_t), &allocBytes))
            return;
        kcg_path_op_t *na = (kcg_path_op_t *)realloc(_ops, allocBytes);
        if (!na) return;
        _ops = na;
        _cap = ncap;
    }
    kcg_path_op_t *op = &_ops[_count++];
    op->type = type;
    op->pts[0] = p0;
    op->pts[1] = p1;
    op->pts[2] = p2;
    switch (type) {
    case kCGPathElementMoveToPoint:
        _current = p0;
        _subStart = p0;
        _hasCurrent = YES;
        break;
    case kCGPathElementAddLineToPoint:
        _current = p0;
        _hasCurrent = YES;
        break;
    case kCGPathElementAddQuadCurveToPoint:
        _current = p1;
        _hasCurrent = YES;
        break;
    case kCGPathElementAddCurveToPoint:
        _current = p2;
        _hasCurrent = YES;
        break;
    case kCGPathElementCloseSubpath:
        _current = _subStart;
        break;
    }
}

@end

CFTypeID CGPathGetTypeID(void) { return kKcgTypePath; }

CGMutablePathRef CGPathCreateMutable(void)
{
    KidoCGPath *p = [[KidoCGPath alloc] init];
    return (CGMutablePathRef)KCG_BRIDGE_RETAIN(p);
}

CGPathRef CGPathCreateCopy(CGPathRef path)
{
    KidoCGPath *p = KCG_BRIDGE(KidoCGPath *, path);
    if (!p) return NULL;
    KidoCGPath *cp = [p copy];
    return (CGPathRef)KCG_BRIDGE_RETAIN(cp);
}

CGMutablePathRef CGPathCreateMutableCopy(CGPathRef path)
{
    return (CGMutablePathRef)CGPathCreateCopy(path);
}

CGPathRef CGPathCreateCopyByTransformingPath(CGPathRef path, const CGAffineTransform *transform)
{
    if (!path) return NULL;
    CGMutablePathRef dst = CGPathCreateMutable();
    if (!dst) return NULL;
    CGPathAddPath(dst, transform, path);
    return dst;
}

CGMutablePathRef CGPathCreateMutableCopyByTransformingPath(CGPathRef path, const CGAffineTransform *transform)
{
    return (CGMutablePathRef)CGPathCreateCopyByTransformingPath(path, transform);
}

size_t KidoCGPathGetElementCount(CGPathRef path)
{
    KidoCGPath *p = KCG_BRIDGE(KidoCGPath *, path);
    return p ? p->_count : 0u;
}

bool KidoCGPathGetElementAtIndex(CGPathRef path,
                                 size_t index,
                                 CGPathElementType *outType,
                                 CGPoint outPoints[3])
{
    KidoCGPath *p = KCG_BRIDGE(KidoCGPath *, path);
    if (!p || index >= p->_count)
        return false;
    kcg_path_op_t op = p->_ops[index];
    if (outType)
        *outType = op.type;
    if (outPoints) {
        outPoints[0] = op.pts[0];
        outPoints[1] = op.pts[1];
        outPoints[2] = op.pts[2];
    }
    return true;
}

CGPathRef CGPathCreateWithRect(CGRect rect, const CGAffineTransform *transform)
{
    CGMutablePathRef p = CGPathCreateMutable();
    CGPathAddRect(p, transform, rect);
    return p;
}

CGPathRef CGPathCreateWithEllipseInRect(CGRect rect, const CGAffineTransform *transform)
{
    CGMutablePathRef p = CGPathCreateMutable();
    CGPathAddEllipseInRect(p, transform, rect);
    return p;
}

CGPathRef CGPathCreateWithRoundedRect(CGRect rect,
                                      CGFloat cornerWidth,
                                      CGFloat cornerHeight,
                                      const CGAffineTransform *transform)
{
    CGMutablePathRef p = CGPathCreateMutable();
    CGPathAddRoundedRect(p, transform, rect, cornerWidth, cornerHeight);
    return p;
}

CGPathRef CGPathRetain(CGPathRef path)
{
    if (!path) return NULL;
    CFRetain((CFTypeRef)path);
    return path;
}

void CGPathRelease(CGPathRef path)
{
    if (path) CFRelease((CFTypeRef)path);
}

bool CGPathIsEmpty(CGPathRef path)
{
    KidoCGPath *p = KCG_BRIDGE(KidoCGPath *, path);
    return !p || p->_count == 0u;
}

CGPoint CGPathGetCurrentPoint(CGPathRef path)
{
    KidoCGPath *p = KCG_BRIDGE(KidoCGPath *, path);
    return (p && p->_hasCurrent) ? p->_current : CGPointZero;
}

CGRect CGPathGetBoundingBox(CGPathRef path)
{
    KidoCGPath *p = KCG_BRIDGE(KidoCGPath *, path);
    if (!p || p->_count == 0u)
        return CGRectNull;
    CGFloat minX = INFINITY, minY = INFINITY;
    CGFloat maxX = -INFINITY, maxY = -INFINITY;
    for (size_t i = 0; i < p->_count; i++) {
        kcg_path_op_t *op = &p->_ops[i];
        size_t npts = 0;
        if (op->type == kCGPathElementMoveToPoint || op->type == kCGPathElementAddLineToPoint) npts = 1;
        else if (op->type == kCGPathElementAddQuadCurveToPoint) npts = 2;
        else if (op->type == kCGPathElementAddCurveToPoint) npts = 3;
        for (size_t k = 0; k < npts; k++) {
            minX = fmin(minX, op->pts[k].x);
            minY = fmin(minY, op->pts[k].y);
            maxX = fmax(maxX, op->pts[k].x);
            maxY = fmax(maxY, op->pts[k].y);
        }
    }
    if (minX > maxX || minY > maxY)
        return CGRectNull;
    return CGRectMake(minX, minY, maxX - minX, maxY - minY);
}

static inline void kcg_bbox_include(double v, double *ioMin, double *ioMax)
{
    if (!isfinite(v)) return;
    if (v < *ioMin) *ioMin = v;
    if (v > *ioMax) *ioMax = v;
}

static void kcg_bbox_quad_1d(double p0, double p1, double p2, double *ioMin, double *ioMax)
{
    kcg_bbox_include(p0, ioMin, ioMax);
    kcg_bbox_include(p2, ioMin, ioMax);
    double denom = p0 - 2.0 * p1 + p2;
    if (fabs(denom) > 1e-12) {
        double t = (p0 - p1) / denom;
        if (t > 0.0 && t < 1.0) {
            double mt = 1.0 - t;
            kcg_bbox_include(mt * mt * p0 + 2.0 * mt * t * p1 + t * t * p2, ioMin, ioMax);
        }
    }
}

static void kcg_bbox_cubic_1d(double p0, double p1, double p2, double p3, double *ioMin, double *ioMax)
{
    kcg_bbox_include(p0, ioMin, ioMax);
    kcg_bbox_include(p3, ioMin, ioMax);
    double a = 3.0 * (-p0 + 3.0 * p1 - 3.0 * p2 + p3);
    double b = 6.0 * (p0 - 2.0 * p1 + p2);
    double c = 3.0 * (p1 - p0);
    double roots[2];
    int nroots = 0;
    if (fabs(a) < 1e-12) {
        if (fabs(b) > 1e-12)
            roots[nroots++] = -c / b;
    } else {
        double disc = b * b - 4.0 * a * c;
        if (disc >= 0.0) {
            double s = sqrt(disc);
            roots[nroots++] = (-b - s) / (2.0 * a);
            if (s > 0.0)
                roots[nroots++] = (-b + s) / (2.0 * a);
        }
    }
    for (int i = 0; i < nroots; i++) {
        double t = roots[i];
        if (t > 0.0 && t < 1.0) {
            double mt = 1.0 - t;
            double v = mt * mt * mt * p0 +
                       3.0 * mt * mt * t * p1 +
                       3.0 * mt * t * t * p2 +
                       t * t * t * p3;
            kcg_bbox_include(v, ioMin, ioMax);
        }
    }
}

CGRect CGPathGetPathBoundingBox(CGPathRef path)
{
    KidoCGPath *p = KCG_BRIDGE(KidoCGPath *, path);
    if (!p || p->_count == 0u)
        return CGRectNull;
    double minX = INFINITY, minY = INFINITY;
    double maxX = -INFINITY, maxY = -INFINITY;
    CGPoint cur = CGPointZero;
    CGPoint subStart = CGPointZero;
    BOOL hasCur = NO;

    for (size_t i = 0; i < p->_count; i++) {
        const kcg_path_op_t *op = &p->_ops[i];
        switch (op->type) {
        case kCGPathElementMoveToPoint:
            cur = subStart = op->pts[0];
            hasCur = YES;
            kcg_bbox_include(cur.x, &minX, &maxX);
            kcg_bbox_include(cur.y, &minY, &maxY);
            break;
        case kCGPathElementAddLineToPoint:
            if (hasCur) {
                kcg_bbox_include(cur.x, &minX, &maxX);
                kcg_bbox_include(cur.y, &minY, &maxY);
            }
            cur = op->pts[0];
            hasCur = YES;
            kcg_bbox_include(cur.x, &minX, &maxX);
            kcg_bbox_include(cur.y, &minY, &maxY);
            break;
        case kCGPathElementAddQuadCurveToPoint: {
            CGPoint p0 = hasCur ? cur : CGPointZero;
            kcg_bbox_quad_1d(p0.x, op->pts[0].x, op->pts[1].x, &minX, &maxX);
            kcg_bbox_quad_1d(p0.y, op->pts[0].y, op->pts[1].y, &minY, &maxY);
            cur = op->pts[1];
            hasCur = YES;
            break;
        }
        case kCGPathElementAddCurveToPoint: {
            CGPoint p0 = hasCur ? cur : CGPointZero;
            kcg_bbox_cubic_1d(p0.x, op->pts[0].x, op->pts[1].x, op->pts[2].x, &minX, &maxX);
            kcg_bbox_cubic_1d(p0.y, op->pts[0].y, op->pts[1].y, op->pts[2].y, &minY, &maxY);
            cur = op->pts[2];
            hasCur = YES;
            break;
        }
        case kCGPathElementCloseSubpath:
            cur = subStart;
            break;
        }
    }
    if (minX > maxX || minY > maxY)
        return CGRectNull;
    return CGRectMake((CGFloat)minX, (CGFloat)minY, (CGFloat)(maxX - minX), (CGFloat)(maxY - minY));
}

void CGPathApply(CGPathRef path, void *info, CGPathApplierFunction function)
{
    KidoCGPath *p = KCG_BRIDGE(KidoCGPath *, path);
    if (!p || !function) return;
    for (size_t i = 0; i < p->_count; i++) {
        CGPathElement el;
        el.type = p->_ops[i].type;
        el.points = p->_ops[i].pts;
        function(info, &el);
    }
}

void CGPathMoveToPoint(CGMutablePathRef path, const CGAffineTransform *m, CGFloat x, CGFloat y)
{
    KidoCGPath *p = KCG_BRIDGE(KidoCGPath *, path);
    if (!p) return;
    [p appendOp:kCGPathElementMoveToPoint p0:kcg_xf(CGPointMake(x, y), m) p1:CGPointZero p2:CGPointZero];
}

void CGPathAddLineToPoint(CGMutablePathRef path, const CGAffineTransform *m, CGFloat x, CGFloat y)
{
    KidoCGPath *p = KCG_BRIDGE(KidoCGPath *, path);
    if (!p) return;
    [p appendOp:kCGPathElementAddLineToPoint p0:kcg_xf(CGPointMake(x, y), m) p1:CGPointZero p2:CGPointZero];
}

void CGPathAddQuadCurveToPoint(CGMutablePathRef path, const CGAffineTransform *m,
                               CGFloat cpx, CGFloat cpy, CGFloat x, CGFloat y)
{
    KidoCGPath *p = KCG_BRIDGE(KidoCGPath *, path);
    if (!p) return;
    [p appendOp:kCGPathElementAddQuadCurveToPoint
             p0:kcg_xf(CGPointMake(cpx, cpy), m)
             p1:kcg_xf(CGPointMake(x, y), m)
             p2:CGPointZero];
}

void CGPathAddCurveToPoint(CGMutablePathRef path, const CGAffineTransform *m,
                           CGFloat cp1x, CGFloat cp1y, CGFloat cp2x, CGFloat cp2y,
                           CGFloat x, CGFloat y)
{
    KidoCGPath *p = KCG_BRIDGE(KidoCGPath *, path);
    if (!p) return;
    [p appendOp:kCGPathElementAddCurveToPoint
             p0:kcg_xf(CGPointMake(cp1x, cp1y), m)
             p1:kcg_xf(CGPointMake(cp2x, cp2y), m)
             p2:kcg_xf(CGPointMake(x, y), m)];
}

void CGPathCloseSubpath(CGMutablePathRef path)
{
    KidoCGPath *p = KCG_BRIDGE(KidoCGPath *, path);
    if (!p) return;
    [p appendOp:kCGPathElementCloseSubpath p0:CGPointZero p1:CGPointZero p2:CGPointZero];
}

void CGPathAddRect(CGMutablePathRef path, const CGAffineTransform *m, CGRect rect)
{
    if (!path || CGRectIsNull(rect) || !kcg_rect_finite_core(rect)) return;
    CGRect r = CGRectStandardize(rect);
    CGFloat x0 = r.origin.x, y0 = r.origin.y;
    CGFloat x1 = x0 + r.size.width, y1 = y0 + r.size.height;
    CGPathMoveToPoint(path, m, x0, y0);
    CGPathAddLineToPoint(path, m, x1, y0);
    CGPathAddLineToPoint(path, m, x1, y1);
    CGPathAddLineToPoint(path, m, x0, y1);
    CGPathCloseSubpath(path);
}

void CGPathAddRoundedRect(CGMutablePathRef path, const CGAffineTransform *m,
                          CGRect rect, CGFloat cw, CGFloat ch)
{
    if (!path || CGRectIsNull(rect) || !kcg_rect_finite_core(rect) || !isfinite(cw) || !isfinite(ch)) return;
    CGRect r = CGRectStandardize(rect);
    if (cw <= 0.0 || ch <= 0.0) {
        CGPathAddRect(path, m, r);
        return;
    }
    if (cw > r.size.width * 0.5) cw = r.size.width * 0.5;
    if (ch > r.size.height * 0.5) ch = r.size.height * 0.5;
    static const CGFloat kKappa = 0.5522847498307933984;
    CGFloat kx = cw * kKappa;
    CGFloat ky = ch * kKappa;
    CGFloat x0 = r.origin.x, y0 = r.origin.y;
    CGFloat x1 = x0 + r.size.width, y1 = y0 + r.size.height;

    CGPathMoveToPoint(path, m, x0 + cw, y0);
    CGPathAddLineToPoint(path, m, x1 - cw, y0);
    CGPathAddCurveToPoint(path, m, x1 - cw + kx, y0, x1, y0 + ch - ky, x1, y0 + ch);
    CGPathAddLineToPoint(path, m, x1, y1 - ch);
    CGPathAddCurveToPoint(path, m, x1, y1 - ch + ky, x1 - cw + kx, y1, x1 - cw, y1);
    CGPathAddLineToPoint(path, m, x0 + cw, y1);
    CGPathAddCurveToPoint(path, m, x0 + cw - kx, y1, x0, y1 - ch + ky, x0, y1 - ch);
    CGPathAddLineToPoint(path, m, x0, y0 + ch);
    CGPathAddCurveToPoint(path, m, x0, y0 + ch - ky, x0 + cw - kx, y0, x0 + cw, y0);
    CGPathCloseSubpath(path);
}

void CGPathAddEllipseInRect(CGMutablePathRef path, const CGAffineTransform *m, CGRect rect)
{
    if (!path || CGRectIsNull(rect) || !kcg_rect_finite_core(rect)) return;
    CGRect r = CGRectStandardize(rect);
    CGPathAddRoundedRect(path, m, r, r.size.width * 0.5, r.size.height * 0.5);
}

void CGPathAddArc(CGMutablePathRef path, const CGAffineTransform *m,
                  CGFloat x, CGFloat y, CGFloat radius,
                  CGFloat startAngle, CGFloat endAngle, bool clockwise)
{
    if (!path || !isfinite(x) || !isfinite(y) || !isfinite(radius) ||
        !isfinite(startAngle) || !isfinite(endAngle) || radius <= 0.0)
        return;
    const CGFloat twoPi = 2.0 * M_PI;
    CGFloat sweep = endAngle - startAngle;
    if (!isfinite(sweep))
        return;
    if (clockwise) {
        if (sweep > 0.0) {
            sweep = fmod(sweep, twoPi);
            if (sweep > 0.0) sweep -= twoPi;
        } else if (sweep < -twoPi) {
            sweep = -twoPi;
        }
    } else {
        if (sweep < 0.0) {
            sweep = fmod(sweep, twoPi);
            if (sweep < 0.0) sweep += twoPi;
        } else if (sweep > twoPi) {
            sweep = twoPi;
        }
    }
    int steps = (int)ceil(fabs(sweep) / (M_PI / 16.0));
    if (steps < 1) steps = 1;
    if (steps > kKcgMaxArcSteps) steps = kKcgMaxArcSteps;
    KidoCGPath *p = KCG_BRIDGE(KidoCGPath *, path);
    CGFloat sx = x + radius * cos(startAngle);
    CGFloat sy = y + radius * sin(startAngle);
    if (p->_count == 0u || !p->_hasCurrent)
        CGPathMoveToPoint(path, m, sx, sy);
    else
        CGPathAddLineToPoint(path, m, sx, sy);
    for (int i = 1; i <= steps; i++) {
        CGFloat a = startAngle + sweep * ((CGFloat)i / (CGFloat)steps);
        CGPathAddLineToPoint(path, m, x + radius * cos(a), y + radius * sin(a));
    }
}

void CGPathAddPath(CGMutablePathRef path1, const CGAffineTransform *m, CGPathRef path2)
{
    KidoCGPath *p1 = KCG_BRIDGE(KidoCGPath *, path1);
    KidoCGPath *p2 = KCG_BRIDGE(KidoCGPath *, path2);
    if (!p1 || !p2 || p2->_count == 0u) return;

    size_t srcCount = p2->_count;
    kcg_path_op_t *snap = NULL;
    const kcg_path_op_t *srcOps = p2->_ops;
    if (p1 == p2) {
        size_t bytes = 0u;
        if (__builtin_mul_overflow(srcCount, sizeof(kcg_path_op_t), &bytes))
            return;
        snap = (kcg_path_op_t *)malloc(bytes);
        if (!snap) return;
        memcpy(snap, p2->_ops, bytes);
        srcOps = snap;
    }

    for (size_t i = 0; i < srcCount; i++) {
        kcg_path_op_t op = srcOps[i];
        switch (op.type) {
        case kCGPathElementMoveToPoint:
            [p1 appendOp:op.type p0:kcg_xf(op.pts[0], m) p1:CGPointZero p2:CGPointZero];
            break;
        case kCGPathElementAddLineToPoint:
            [p1 appendOp:op.type p0:kcg_xf(op.pts[0], m) p1:CGPointZero p2:CGPointZero];
            break;
        case kCGPathElementAddQuadCurveToPoint:
            [p1 appendOp:op.type p0:kcg_xf(op.pts[0], m) p1:kcg_xf(op.pts[1], m) p2:CGPointZero];
            break;
        case kCGPathElementAddCurveToPoint:
            [p1 appendOp:op.type p0:kcg_xf(op.pts[0], m) p1:kcg_xf(op.pts[1], m) p2:kcg_xf(op.pts[2], m)];
            break;
        case kCGPathElementCloseSubpath:
            [p1 appendOp:op.type p0:CGPointZero p1:CGPointZero p2:CGPointZero];
            break;
        }
    }
    free(snap);
}

bool CGPathContainsPoint(CGPathRef path, const CGAffineTransform *m, CGPoint point, bool eoFill)
{
    CGRect bb = CGPathGetBoundingBox(path);
    if (m) bb = CGRectApplyAffineTransform(bb, *m);
    if (!CGRectContainsPoint(bb, point))
        return false;
    KidoCGPath *p = KCG_BRIDGE(KidoCGPath *, path);
    if (!p || p->_count == 0u) return false;
    int winding = 0;
    CGPoint cur = CGPointZero;
    CGPoint start = CGPointZero;
    for (size_t i = 0; i < p->_count; i++) {
        kcg_path_op_t *op = &p->_ops[i];
        CGPoint a = cur, b = cur;
        bool seg = false;
        if (op->type == kCGPathElementMoveToPoint) {
            cur = start = kcg_xf(op->pts[0], m);
        } else if (op->type == kCGPathElementAddLineToPoint) {
            b = kcg_xf(op->pts[0], m);
            cur = b;
            seg = true;
        } else if (op->type == kCGPathElementAddQuadCurveToPoint) {
            b = kcg_xf(op->pts[1], m);
            cur = b;
            seg = true;
        } else if (op->type == kCGPathElementAddCurveToPoint) {
            b = kcg_xf(op->pts[2], m);
            cur = b;
            seg = true;
        } else if (op->type == kCGPathElementCloseSubpath) {
            b = start;
            cur = start;
            seg = true;
        }
        if (seg && a.y != b.y) {
            bool up = b.y > a.y;
            CGFloat y0 = up ? a.y : b.y;
            CGFloat y1 = up ? b.y : a.y;
            if (point.y >= y0 && point.y < y1) {
                CGFloat xInt = a.x + (point.y - a.y) * (b.x - a.x) / (b.y - a.y);
                if (xInt > point.x)
                    winding += up ? 1 : -1;
            }
        }
    }
    return eoFill ? ((winding & 1) != 0) : (winding != 0);
}

/* --- Font --- */

@implementation KidoCGFont
- (CFTypeID)_cfTypeID { return kKcgTypeFont; }
- (void)dealloc
{
    KCG_RELEASE(_provider);
    KCG_RELEASE(_psName);
    KCG_RELEASE(_fullName);
    KCG_SUPER_DEALLOC();
}
@end

CFTypeID CGFontGetTypeID(void) { return kKcgTypeFont; }

CGFontRef CGFontCreateWithDataProvider(CGDataProviderRef provider)
{
    if (!provider) return NULL;
    KidoCGFont *f = [[KidoCGFont alloc] init];
    f.provider = KCG_BRIDGE(KidoCGDataProvider *, provider);
    f.unitsPerEm = 1000;
    f.ascent = 800;
    f.descent = -200;
    f.leading = 0;
    f.psName = @"KidoFont";
    f.fullName = @"KidoFont";
    return (CGFontRef)KCG_BRIDGE_RETAIN(f);
}

CGFontRef CGFontCreateWithFontName(CFStringRef name)
{
    KidoCGFont *f = [[KidoCGFont alloc] init];
    NSString *ns = name ? KCG_BRIDGE(NSString *, name) : @"Inter";
    f.psName = ns;
    f.fullName = ns;
    f.unitsPerEm = 1000;
    f.ascent = 800;
    f.descent = -200;
    f.leading = 0;
    return (CGFontRef)KCG_BRIDGE_RETAIN(f);
}

CGFontRef CGFontRetain(CGFontRef font)
{
    if (!font) return NULL;
    CFRetain((CFTypeRef)font);
    return font;
}

void CGFontRelease(CGFontRef font)
{
    if (font) CFRelease((CFTypeRef)font);
}

CFStringRef CGFontCopyPostScriptName(CGFontRef font)
{
    KidoCGFont *f = KCG_BRIDGE(KidoCGFont *, font);
    if (!f || !f.psName) return NULL;
    return CFStringCreateCopy(kCFAllocatorDefault, KCG_BRIDGE(CFStringRef, f.psName));
}

CFStringRef CGFontCopyFullName(CGFontRef font)
{
    KidoCGFont *f = KCG_BRIDGE(KidoCGFont *, font);
    if (!f || !f.fullName) return NULL;
    return CFStringCreateCopy(kCFAllocatorDefault, KCG_BRIDGE(CFStringRef, f.fullName));
}

int CGFontGetUnitsPerEm(CGFontRef font) { KidoCGFont *f = KCG_BRIDGE(KidoCGFont *, font); return f ? f.unitsPerEm : 0; }
int CGFontGetAscent(CGFontRef font) { KidoCGFont *f = KCG_BRIDGE(KidoCGFont *, font); return f ? f.ascent : 0; }
int CGFontGetDescent(CGFontRef font) { KidoCGFont *f = KCG_BRIDGE(KidoCGFont *, font); return f ? f.descent : 0; }
int CGFontGetLeading(CGFontRef font) { KidoCGFont *f = KCG_BRIDGE(KidoCGFont *, font); return f ? f.leading : 0; }
size_t CGFontGetNumberOfGlyphs(CGFontRef font) { KidoCGFont *f = KCG_BRIDGE(KidoCGFont *, font); return f ? f.glyphCount : 0u; }

CFDataRef KidoCGFontCopyRawData(CGFontRef font)
{
    KidoCGFont *f = KCG_BRIDGE(KidoCGFont *, font);
    if (!f || !f.provider) return NULL;
    return CGDataProviderCopyData(KCG_BRIDGE(CGDataProviderRef, f.provider));
}

void KidoCGFontSetMetrics(CGFontRef font,
                          int upem,
                          int ascent,
                          int descent,
                          int leading,
                          size_t glyphCount,
                          CFStringRef psName,
                          CFStringRef fullName)
{
    KidoCGFont *f = KCG_BRIDGE(KidoCGFont *, font);
    if (!f) return;
    if (upem > 0) f.unitsPerEm = upem;
    f.ascent = ascent;
    f.descent = descent;
    f.leading = leading;
    f.glyphCount = glyphCount;
    if (psName) f.psName = KCG_BRIDGE(NSString *, psName);
    if (fullName) f.fullName = KCG_BRIDGE(NSString *, fullName);
}

/* --- CGEvent (Thread-Safe SkyLight / Yozora Modifier State) --- */

@implementation KidoCGEvent
- (CFTypeID)_cfTypeID { return kKcgTypeEvent; }
@end

CFTypeID CGEventGetTypeID(void) { return kKcgTypeEvent; }

CGEventRef CGEventCreate(CGEventSourceRef source)
{
    (void)source;
    KidoCGEvent *ev = [[KidoCGEvent alloc] init];
    if (!ev) return NULL;
    ev->_flags = (CGEventFlags)KidoSkyLightGetCurrentModifierFlags();
    return (CGEventRef)KCG_BRIDGE_RETAIN(ev);
}

CGEventFlags CGEventGetFlags(CGEventRef event)
{
    KidoCGEvent *ev = KCG_BRIDGE(KidoCGEvent *, event);
    return ev ? ev->_flags : 0ULL;
}

void CGEventSetFlags(CGEventRef event, CGEventFlags flags)
{
    KidoCGEvent *ev = KCG_BRIDGE(KidoCGEvent *, event);
    if (ev) ev->_flags = flags;
}
