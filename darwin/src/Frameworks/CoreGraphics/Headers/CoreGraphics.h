/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room CoreGraphics.framework public umbrella header (Apple ABI compatible).
 */
#pragma once
#ifndef KIDO_COREGRAPHICS_H
#define KIDO_COREGRAPHICS_H

#include <CoreFoundation/CoreFoundation.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#if __has_include(<CoreFoundation/CFCGTypes.h>)
#include <CoreFoundation/CFCGTypes.h>
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define KCG_EXPORT __attribute__((visibility("default")))

/* --- Basic Geometry Types & Constants --- */

#ifndef CGFLOAT_DEFINED
#define CGFLOAT_DEFINED 1
#if defined(__LP64__) && __LP64__
typedef double CGFloat;
#define CGFLOAT_MIN 2.2250738585072014e-308
#define CGFLOAT_MAX 1.7976931348623157e+308
#define CGFLOAT_IS_DOUBLE 1
#else
typedef float CGFloat;
#define CGFLOAT_MIN 1.17549435e-38F
#define CGFLOAT_MAX 3.40282347e+38F
#define CGFLOAT_IS_DOUBLE 0
#endif
#endif

#if !defined(__COREFOUNDATION_CFCGTYPES__) && !defined(CGGEOMETRY_H_)
struct CGPoint { CGFloat x; CGFloat y; };
typedef struct CGPoint CGPoint;
struct CGSize { CGFloat width; CGFloat height; };
typedef struct CGSize CGSize;
struct CGVector { CGFloat dx; CGFloat dy; };
typedef struct CGVector CGVector;
struct CGRect { CGPoint origin; CGSize size; };
typedef struct CGRect CGRect;
typedef CF_ENUM(uint32_t, CGRectEdge) {
    CGRectMinXEdge = 0,
    CGRectMinYEdge = 1,
    CGRectMaxXEdge = 2,
    CGRectMaxYEdge = 3,
};
struct CGAffineTransform {
    CGFloat a, b, c, d, tx, ty;
};
typedef struct CGAffineTransform CGAffineTransform;
#endif

#ifndef CGGEOMETRY_H_
KCG_EXPORT extern const CGPoint CGPointZero;
KCG_EXPORT extern const CGSize CGSizeZero;
KCG_EXPORT extern const CGRect CGRectZero;
KCG_EXPORT extern const CGRect CGRectNull;
KCG_EXPORT extern const CGRect CGRectInfinite;

static inline CGPoint CGPointMake(CGFloat x, CGFloat y) { CGPoint p = { x, y }; return p; }
static inline CGSize CGSizeMake(CGFloat w, CGFloat h) { CGSize s = { w, h }; return s; }
static inline CGRect CGRectMake(CGFloat x, CGFloat y, CGFloat w, CGFloat h)
{
    CGRect r = { { x, y }, { w, h } };
    return r;
}

KCG_EXPORT CGFloat CGRectGetMinX(CGRect rect);
KCG_EXPORT CGFloat CGRectGetMidX(CGRect rect);
KCG_EXPORT CGFloat CGRectGetMaxX(CGRect rect);
KCG_EXPORT CGFloat CGRectGetMinY(CGRect rect);
KCG_EXPORT CGFloat CGRectGetMidY(CGRect rect);
KCG_EXPORT CGFloat CGRectGetMaxY(CGRect rect);
KCG_EXPORT CGFloat CGRectGetWidth(CGRect rect);
KCG_EXPORT CGFloat CGRectGetHeight(CGRect rect);
KCG_EXPORT bool CGPointEqualToPoint(CGPoint a, CGPoint b);
KCG_EXPORT bool CGSizeEqualToSize(CGSize a, CGSize b);
KCG_EXPORT bool CGRectEqualToRect(CGRect a, CGRect b);
KCG_EXPORT CGRect CGRectStandardize(CGRect rect);
KCG_EXPORT bool CGRectIsEmpty(CGRect rect);
KCG_EXPORT bool CGRectIsNull(CGRect rect);
KCG_EXPORT bool CGRectIsInfinite(CGRect rect);
KCG_EXPORT CGRect CGRectInset(CGRect rect, CGFloat dx, CGFloat dy);
KCG_EXPORT CGRect CGRectIntegral(CGRect rect);
KCG_EXPORT CGRect CGRectUnion(CGRect r1, CGRect r2);
KCG_EXPORT CGRect CGRectIntersection(CGRect r1, CGRect r2);
KCG_EXPORT CGRect CGRectOffset(CGRect rect, CGFloat dx, CGFloat dy);
KCG_EXPORT bool CGRectContainsPoint(CGRect rect, CGPoint point);
KCG_EXPORT bool CGRectContainsRect(CGRect rect1, CGRect rect2);
KCG_EXPORT bool CGRectIntersectsRect(CGRect rect1, CGRect rect2);
#endif

/* --- Affine Transform --- */

#ifndef CGAFFINETRANSFORM_H_
KCG_EXPORT extern const CGAffineTransform CGAffineTransformIdentity;

KCG_EXPORT CGAffineTransform CGAffineTransformMake(CGFloat a, CGFloat b, CGFloat c,
                                                   CGFloat d, CGFloat tx, CGFloat ty);
KCG_EXPORT CGAffineTransform CGAffineTransformMakeTranslation(CGFloat tx, CGFloat ty);
KCG_EXPORT CGAffineTransform CGAffineTransformMakeScale(CGFloat sx, CGFloat sy);
KCG_EXPORT CGAffineTransform CGAffineTransformMakeRotation(CGFloat angle);
KCG_EXPORT bool CGAffineTransformIsIdentity(CGAffineTransform t);
KCG_EXPORT CGAffineTransform CGAffineTransformTranslate(CGAffineTransform t, CGFloat tx, CGFloat ty);
KCG_EXPORT CGAffineTransform CGAffineTransformScale(CGAffineTransform t, CGFloat sx, CGFloat sy);
KCG_EXPORT CGAffineTransform CGAffineTransformRotate(CGAffineTransform t, CGFloat angle);
KCG_EXPORT CGAffineTransform CGAffineTransformInvert(CGAffineTransform t);
KCG_EXPORT CGAffineTransform CGAffineTransformConcat(CGAffineTransform t1, CGAffineTransform t2);
KCG_EXPORT bool CGAffineTransformEqualToTransform(CGAffineTransform t1, CGAffineTransform t2);
KCG_EXPORT CGPoint CGPointApplyAffineTransform(CGPoint point, CGAffineTransform t);
KCG_EXPORT CGSize CGSizeApplyAffineTransform(CGSize size, CGAffineTransform t);
KCG_EXPORT CGRect CGRectApplyAffineTransform(CGRect rect, CGAffineTransform t);
#endif

/* --- Opaque Reference Types --- */

#if !defined(CGCOLORSPACE_H_) && !defined(KIDO_CG_REFS_DEFINED)
#define KIDO_CG_REFS_DEFINED 1
typedef struct CGColorSpace *CGColorSpaceRef;
#ifndef _KIDO_CGCOLOR_TYPEDEF_
#define _KIDO_CGCOLOR_TYPEDEF_
typedef struct CGColor *CGColorRef;
#endif
typedef struct CGDataProvider *CGDataProviderRef;
typedef struct CGDataConsumer *CGDataConsumerRef;
typedef struct CGImage *CGImageRef;
typedef struct CGLayer *CGLayerRef;
#ifndef _KIDO_CGPATH_TYPEDEF_
#define _KIDO_CGPATH_TYPEDEF_
typedef const struct CGPath *CGPathRef;
#endif
typedef struct CGPath *CGMutablePathRef;
typedef struct CGFont *CGFontRef;
typedef struct CGContext *CGContextRef;
typedef uint16_t CGGlyph;
typedef uint32_t CGOpenGLDisplayMask;
#endif

/* --- ColorSpace --- */

#ifndef CGCOLORSPACE_H_
typedef CF_ENUM(int32_t, CGColorSpaceModel) {
    kCGColorSpaceModelUnknown = -1,
    kCGColorSpaceModelMonochrome = 0,
    kCGColorSpaceModelRGB = 1,
    kCGColorSpaceModelCMYK = 2,
    kCGColorSpaceModelLab = 3,
    kCGColorSpaceModelDeviceN = 4,
    kCGColorSpaceModelIndexed = 5,
    kCGColorSpaceModelPattern = 6,
    kCGColorSpaceModelXYZ = 7,
};

KCG_EXPORT extern const CFStringRef kCGColorSpaceGenericGray;
KCG_EXPORT extern const CFStringRef kCGColorSpaceGenericGrayGamma2_2;
KCG_EXPORT extern const CFStringRef kCGColorSpaceLinearGray;
KCG_EXPORT extern const CFStringRef kCGColorSpaceExtendedGray;
KCG_EXPORT extern const CFStringRef kCGColorSpaceExtendedLinearGray;
KCG_EXPORT extern const CFStringRef kCGColorSpaceGenericRGB;
KCG_EXPORT extern const CFStringRef kCGColorSpaceSRGB;
KCG_EXPORT extern const CFStringRef kCGColorSpaceLinearSRGB;
KCG_EXPORT extern const CFStringRef kCGColorSpaceDisplayP3;
KCG_EXPORT extern const CFStringRef kCGColorSpaceExtendedSRGB;
KCG_EXPORT extern const CFStringRef kCGColorSpaceExtendedLinearSRGB;

KCG_EXPORT CGColorSpaceRef CGColorSpaceCreateDeviceGray(void);
KCG_EXPORT CGColorSpaceRef CGColorSpaceCreateDeviceRGB(void);
KCG_EXPORT CGColorSpaceRef CGColorSpaceCreateWithName(CFStringRef name);
KCG_EXPORT CGColorSpaceRef CGColorSpaceRetain(CGColorSpaceRef space);
KCG_EXPORT void CGColorSpaceRelease(CGColorSpaceRef space);
KCG_EXPORT size_t CGColorSpaceGetNumberOfComponents(CGColorSpaceRef space);
KCG_EXPORT CGColorSpaceModel CGColorSpaceGetModel(CGColorSpaceRef space);
KCG_EXPORT CFStringRef CGColorSpaceGetName(CGColorSpaceRef space);
KCG_EXPORT CFPropertyListRef CGColorSpaceCopyPropertyList(CGColorSpaceRef space);
KCG_EXPORT CFTypeID CGColorSpaceGetTypeID(void);
#endif

/* --- Color --- */

#ifndef CGCOLOR_H_
KCG_EXPORT CGColorRef CGColorCreate(CGColorSpaceRef space, const CGFloat *components);
KCG_EXPORT CGColorRef CGColorCreateGenericGray(CGFloat gray, CGFloat alpha);
KCG_EXPORT CGColorRef CGColorCreateGenericRGB(CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha);
KCG_EXPORT CGColorRef CGColorCreateSRGB(CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha);
KCG_EXPORT CGColorRef CGColorCreateCopy(CGColorRef color);
KCG_EXPORT CGColorRef CGColorCreateCopyWithAlpha(CGColorRef color, CGFloat alpha);
KCG_EXPORT CGColorRef CGColorRetain(CGColorRef color);
KCG_EXPORT void CGColorRelease(CGColorRef color);
KCG_EXPORT bool CGColorEqualToColor(CGColorRef color1, CGColorRef color2);
KCG_EXPORT size_t CGColorGetNumberOfComponents(CGColorRef color);
KCG_EXPORT const CGFloat *CGColorGetComponents(CGColorRef color);
KCG_EXPORT CGFloat CGColorGetAlpha(CGColorRef color);
KCG_EXPORT CGColorSpaceRef CGColorGetColorSpace(CGColorRef color);
KCG_EXPORT CFTypeID CGColorGetTypeID(void);
#endif

/* --- DataProvider --- */

#ifndef CGDATAPROVIDER_H_
typedef void (*CGDataProviderReleaseDataCallback)(void *info, const void *data, size_t size);

KCG_EXPORT CGDataProviderRef CGDataProviderCreateWithData(void *info,
                                                          const void *data,
                                                          size_t size,
                                                          CGDataProviderReleaseDataCallback releaseData);
KCG_EXPORT CGDataProviderRef CGDataProviderCreateWithCFData(CFDataRef data);
KCG_EXPORT CGDataProviderRef CGDataProviderCreateWithFilename(const char *filename);
KCG_EXPORT CFDataRef CGDataProviderCopyData(CGDataProviderRef provider);
KCG_EXPORT CGDataProviderRef CGDataProviderRetain(CGDataProviderRef provider);
KCG_EXPORT void CGDataProviderRelease(CGDataProviderRef provider);
KCG_EXPORT CFTypeID CGDataProviderGetTypeID(void);
#endif

/* --- Image & Bitmap Info --- */

#ifndef CGIMAGE_H_
typedef CF_ENUM(uint32_t, CGImageAlphaInfo) {
    kCGImageAlphaNone               = 0,
    kCGImageAlphaPremultipliedLast  = 1,
    kCGImageAlphaPremultipliedFirst = 2,
    kCGImageAlphaLast               = 3,
    kCGImageAlphaFirst              = 4,
    kCGImageAlphaNoneSkipLast       = 5,
    kCGImageAlphaNoneSkipFirst      = 6,
    kCGImageAlphaOnly               = 7,
};

typedef CF_ENUM(uint32_t, CGImageByteOrderInfo) {
    kCGImageByteOrderMask     = 0x7000u,
    kCGImageByteOrderDefault  = (0u << 12),
    kCGImageByteOrder16Little = (1u << 12),
    kCGImageByteOrder32Little = (2u << 12),
    kCGImageByteOrder16Big    = (3u << 12),
    kCGImageByteOrder32Big    = (4u << 12),
    kCGImageByteOrder16Host   = kCGImageByteOrder16Little,
    kCGImageByteOrder32Host   = kCGImageByteOrder32Little,
};

typedef CF_OPTIONS(uint32_t, CGBitmapInfo) {
    kCGBitmapAlphaInfoMask     = 0x1Fu,
    kCGBitmapFloatInfoMask     = 0xF00u,
    kCGBitmapFloatComponents   = (1u << 8),
    kCGBitmapByteOrderMask     = 0x7000u,
    kCGBitmapByteOrderDefault  = kCGImageByteOrderDefault,
    kCGBitmapByteOrder16Little = kCGImageByteOrder16Little,
    kCGBitmapByteOrder32Little = kCGImageByteOrder32Little,
    kCGBitmapByteOrder16Big    = kCGImageByteOrder16Big,
    kCGBitmapByteOrder32Big    = kCGImageByteOrder32Big,
    kCGBitmapByteOrder16Host   = kCGImageByteOrder16Host,
    kCGBitmapByteOrder32Host   = kCGImageByteOrder32Host,
};

typedef CF_ENUM(int32_t, CGColorRenderingIntent) {
    kCGRenderingIntentDefault = 0,
    kCGRenderingIntentAbsoluteColorimetric = 1,
    kCGRenderingIntentRelativeColorimetric = 2,
    kCGRenderingIntentPerceptual = 3,
    kCGRenderingIntentSaturation = 4,
};

KCG_EXPORT CGImageRef CGImageCreate(size_t width,
                                    size_t height,
                                    size_t bitsPerComponent,
                                    size_t bitsPerPixel,
                                    size_t bytesPerRow,
                                    CGColorSpaceRef space,
                                    CGBitmapInfo bitmapInfo,
                                    CGDataProviderRef provider,
                                    const CGFloat *decode,
                                    bool shouldInterpolate,
                                    CGColorRenderingIntent intent);
KCG_EXPORT CGImageRef CGImageCreateCopy(CGImageRef image);
KCG_EXPORT CGImageRef CGImageRetain(CGImageRef image);
KCG_EXPORT void CGImageRelease(CGImageRef image);
KCG_EXPORT size_t CGImageGetWidth(CGImageRef image);
KCG_EXPORT size_t CGImageGetHeight(CGImageRef image);
KCG_EXPORT size_t CGImageGetBitsPerComponent(CGImageRef image);
KCG_EXPORT size_t CGImageGetBitsPerPixel(CGImageRef image);
KCG_EXPORT size_t CGImageGetBytesPerRow(CGImageRef image);
KCG_EXPORT CGColorSpaceRef CGImageGetColorSpace(CGImageRef image);
KCG_EXPORT CGImageAlphaInfo CGImageGetAlphaInfo(CGImageRef image);
KCG_EXPORT CGBitmapInfo CGImageGetBitmapInfo(CGImageRef image);
KCG_EXPORT CGDataProviderRef CGImageGetDataProvider(CGImageRef image);
KCG_EXPORT CFTypeID CGImageGetTypeID(void);
#endif

/* --- Path --- */

#ifndef CGPATH_H_
typedef CF_ENUM(int32_t, CGLineJoin) {
    kCGLineJoinMiter = 0,
    kCGLineJoinRound = 1,
    kCGLineJoinBevel = 2,
};

typedef CF_ENUM(int32_t, CGLineCap) {
    kCGLineCapButt = 0,
    kCGLineCapRound = 1,
    kCGLineCapSquare = 2,
};

typedef CF_ENUM(int32_t, CGPathElementType) {
    kCGPathElementMoveToPoint = 0,
    kCGPathElementAddLineToPoint = 1,
    kCGPathElementAddQuadCurveToPoint = 2,
    kCGPathElementAddCurveToPoint = 3,
    kCGPathElementCloseSubpath = 4,
};

typedef struct CGPathElement {
    CGPathElementType type;
    CGPoint *points;
} CGPathElement;

typedef void (*CGPathApplierFunction)(void *info, const CGPathElement *element);

KCG_EXPORT CGMutablePathRef CGPathCreateMutable(void);
KCG_EXPORT CGPathRef CGPathCreateCopy(CGPathRef path);
KCG_EXPORT CGMutablePathRef CGPathCreateMutableCopy(CGPathRef path);
KCG_EXPORT CGPathRef CGPathCreateCopyByTransformingPath(CGPathRef path, const CGAffineTransform *transform);
KCG_EXPORT CGMutablePathRef CGPathCreateMutableCopyByTransformingPath(CGPathRef path, const CGAffineTransform *transform);
KCG_EXPORT CGPathRef CGPathCreateWithRect(CGRect rect, const CGAffineTransform *transform);
KCG_EXPORT CGPathRef CGPathCreateWithEllipseInRect(CGRect rect, const CGAffineTransform *transform);
KCG_EXPORT CGPathRef CGPathCreateWithRoundedRect(CGRect rect,
                                                 CGFloat cornerWidth,
                                                 CGFloat cornerHeight,
                                                 const CGAffineTransform *transform);
KCG_EXPORT CGPathRef CGPathRetain(CGPathRef path);
KCG_EXPORT void CGPathRelease(CGPathRef path);
KCG_EXPORT bool CGPathIsEmpty(CGPathRef path);
KCG_EXPORT CGPoint CGPathGetCurrentPoint(CGPathRef path);
KCG_EXPORT CGRect CGPathGetBoundingBox(CGPathRef path);
KCG_EXPORT CGRect CGPathGetPathBoundingBox(CGPathRef path);
KCG_EXPORT bool CGPathContainsPoint(CGPathRef path,
                                    const CGAffineTransform *m,
                                    CGPoint point,
                                    bool eoFill);
KCG_EXPORT void CGPathApply(CGPathRef path, void *info, CGPathApplierFunction function);
KCG_EXPORT void CGPathMoveToPoint(CGMutablePathRef path, const CGAffineTransform *m, CGFloat x, CGFloat y);
KCG_EXPORT void CGPathAddLineToPoint(CGMutablePathRef path, const CGAffineTransform *m, CGFloat x, CGFloat y);
KCG_EXPORT void CGPathAddQuadCurveToPoint(CGMutablePathRef path, const CGAffineTransform *m,
                                          CGFloat cpx, CGFloat cpy, CGFloat x, CGFloat y);
KCG_EXPORT void CGPathAddCurveToPoint(CGMutablePathRef path, const CGAffineTransform *m,
                                      CGFloat cp1x, CGFloat cp1y, CGFloat cp2x, CGFloat cp2y,
                                      CGFloat x, CGFloat y);
KCG_EXPORT void CGPathCloseSubpath(CGMutablePathRef path);
KCG_EXPORT void CGPathAddRect(CGMutablePathRef path, const CGAffineTransform *m, CGRect rect);
KCG_EXPORT void CGPathAddRoundedRect(CGMutablePathRef path, const CGAffineTransform *m,
                                     CGRect rect, CGFloat cornerWidth, CGFloat cornerHeight);
KCG_EXPORT void CGPathAddEllipseInRect(CGMutablePathRef path, const CGAffineTransform *m, CGRect rect);
KCG_EXPORT void CGPathAddArc(CGMutablePathRef path, const CGAffineTransform *m,
                             CGFloat x, CGFloat y, CGFloat radius,
                             CGFloat startAngle, CGFloat endAngle, bool clockwise);
KCG_EXPORT void CGPathAddPath(CGMutablePathRef path1, const CGAffineTransform *m, CGPathRef path2);
KCG_EXPORT CFTypeID CGPathGetTypeID(void);
#endif

/* --- Font --- */

#ifndef CGFONT_H_
KCG_EXPORT CGFontRef CGFontCreateWithDataProvider(CGDataProviderRef provider);
KCG_EXPORT CGFontRef CGFontCreateWithFontName(CFStringRef name);
KCG_EXPORT CGFontRef CGFontRetain(CGFontRef font);
KCG_EXPORT void CGFontRelease(CGFontRef font);
KCG_EXPORT CFStringRef CGFontCopyPostScriptName(CGFontRef font);
KCG_EXPORT CFStringRef CGFontCopyFullName(CGFontRef font);
KCG_EXPORT int CGFontGetUnitsPerEm(CGFontRef font);
KCG_EXPORT int CGFontGetAscent(CGFontRef font);
KCG_EXPORT int CGFontGetDescent(CGFontRef font);
KCG_EXPORT int CGFontGetLeading(CGFontRef font);
KCG_EXPORT size_t CGFontGetNumberOfGlyphs(CGFontRef font);
KCG_EXPORT CFTypeID CGFontGetTypeID(void);
#endif

/* --- Context & Bitmap Context --- */

#ifndef CGCONTEXT_H_
typedef CF_ENUM(int32_t, CGPathDrawingMode) {
    kCGPathFill = 0,
    kCGPathEOFill = 1,
    kCGPathStroke = 2,
    kCGPathFillStroke = 3,
    kCGPathEOFillStroke = 4,
};

typedef CF_ENUM(int32_t, CGTextDrawingMode) {
    kCGTextFill = 0,
    kCGTextStroke = 1,
    kCGTextFillStroke = 2,
    kCGTextInvisible = 3,
    kCGTextFillClip = 4,
    kCGTextStrokeClip = 5,
    kCGTextFillStrokeClip = 6,
    kCGTextClip = 7,
};

typedef CF_ENUM(int32_t, CGBlendMode) {
    kCGBlendModeNormal = 0,
    kCGBlendModeMultiply = 1,
    kCGBlendModeScreen = 2,
    kCGBlendModeOverlay = 3,
    kCGBlendModeDarken = 4,
    kCGBlendModeLighten = 5,
    kCGBlendModeColorDodge = 6,
    kCGBlendModeColorBurn = 7,
    kCGBlendModeSoftLight = 8,
    kCGBlendModeHardLight = 9,
    kCGBlendModeDifference = 10,
    kCGBlendModeExclusion = 11,
    kCGBlendModeHue = 12,
    kCGBlendModeSaturation = 13,
    kCGBlendModeColor = 14,
    kCGBlendModeLuminosity = 15,
    kCGBlendModeClear = 16,
    kCGBlendModeCopy = 17,
    kCGBlendModeSourceIn = 18,
    kCGBlendModeSourceOut = 19,
    kCGBlendModeSourceAtop = 20,
    kCGBlendModeDestinationOver = 21,
    kCGBlendModeDestinationIn = 22,
    kCGBlendModeDestinationOut = 23,
    kCGBlendModeDestinationAtop = 24,
    kCGBlendModeXOR = 25,
    kCGBlendModePlusDarker = 26,
    kCGBlendModePlusLighter = 27,
};

KCG_EXPORT CGContextRef CGContextRetain(CGContextRef c);
KCG_EXPORT void CGContextRelease(CGContextRef c);
KCG_EXPORT CFTypeID CGContextGetTypeID(void);

KCG_EXPORT void CGContextSaveGState(CGContextRef c);
KCG_EXPORT void CGContextRestoreGState(CGContextRef c);
KCG_EXPORT void CGContextScaleCTM(CGContextRef c, CGFloat sx, CGFloat sy);
KCG_EXPORT void CGContextTranslateCTM(CGContextRef c, CGFloat tx, CGFloat ty);
KCG_EXPORT void CGContextRotateCTM(CGContextRef c, CGFloat angle);
KCG_EXPORT void CGContextConcatCTM(CGContextRef c, CGAffineTransform transform);
KCG_EXPORT CGAffineTransform CGContextGetCTM(CGContextRef c);

KCG_EXPORT void CGContextSetLineWidth(CGContextRef c, CGFloat width);
KCG_EXPORT void CGContextSetLineCap(CGContextRef c, CGLineCap cap);
KCG_EXPORT void CGContextSetLineJoin(CGContextRef c, CGLineJoin join);
KCG_EXPORT void CGContextSetAlpha(CGContextRef c, CGFloat alpha);
KCG_EXPORT void CGContextSetBlendMode(CGContextRef c, CGBlendMode mode);
KCG_EXPORT void CGContextSetFillColorWithColor(CGContextRef c, CGColorRef color);
KCG_EXPORT void CGContextSetStrokeColorWithColor(CGContextRef c, CGColorRef color);
KCG_EXPORT void CGContextSetGrayFillColor(CGContextRef c, CGFloat gray, CGFloat alpha);
KCG_EXPORT void CGContextSetGrayStrokeColor(CGContextRef c, CGFloat gray, CGFloat alpha);
KCG_EXPORT void CGContextSetRGBFillColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha);
KCG_EXPORT void CGContextSetRGBStrokeColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha);

KCG_EXPORT void CGContextBeginPath(CGContextRef c);
KCG_EXPORT void CGContextMoveToPoint(CGContextRef c, CGFloat x, CGFloat y);
KCG_EXPORT void CGContextAddLineToPoint(CGContextRef c, CGFloat x, CGFloat y);
KCG_EXPORT void CGContextAddQuadCurveToPoint(CGContextRef c, CGFloat cpx, CGFloat cpy, CGFloat x, CGFloat y);
KCG_EXPORT void CGContextAddCurveToPoint(CGContextRef c, CGFloat cp1x, CGFloat cp1y,
                                         CGFloat cp2x, CGFloat cp2y, CGFloat x, CGFloat y);
KCG_EXPORT void CGContextClosePath(CGContextRef c);
KCG_EXPORT void CGContextAddRect(CGContextRef c, CGRect rect);
KCG_EXPORT void CGContextAddEllipseInRect(CGContextRef c, CGRect rect);
KCG_EXPORT void CGContextAddArc(CGContextRef c, CGFloat x, CGFloat y, CGFloat radius,
                                CGFloat startAngle, CGFloat endAngle, int clockwise);
KCG_EXPORT void CGContextAddPath(CGContextRef c, CGPathRef path);
KCG_EXPORT bool CGContextIsPathEmpty(CGContextRef c);
KCG_EXPORT CGPoint CGContextGetPathCurrentPoint(CGContextRef c);
KCG_EXPORT CGRect CGContextGetPathBoundingBox(CGContextRef c);

KCG_EXPORT void CGContextDrawPath(CGContextRef c, CGPathDrawingMode mode);
KCG_EXPORT void CGContextFillPath(CGContextRef c);
KCG_EXPORT void CGContextEOFillPath(CGContextRef c);
KCG_EXPORT void CGContextStrokePath(CGContextRef c);
KCG_EXPORT void CGContextFillRect(CGContextRef c, CGRect rect);
KCG_EXPORT void CGContextStrokeRect(CGContextRef c, CGRect rect);
KCG_EXPORT void CGContextStrokeRectWithWidth(CGContextRef c, CGRect rect, CGFloat width);
KCG_EXPORT void CGContextClearRect(CGContextRef c, CGRect rect);
KCG_EXPORT void CGContextFillEllipseInRect(CGContextRef c, CGRect rect);
KCG_EXPORT void CGContextStrokeEllipseInRect(CGContextRef c, CGRect rect);

KCG_EXPORT void CGContextClip(CGContextRef c);
KCG_EXPORT void CGContextEOClip(CGContextRef c);
KCG_EXPORT void CGContextClipToRect(CGContextRef c, CGRect rect);
KCG_EXPORT CGRect CGContextGetClipBoundingBox(CGContextRef c);

KCG_EXPORT void CGContextDrawImage(CGContextRef c, CGRect rect, CGImageRef image);

KCG_EXPORT void CGContextSetTextMatrix(CGContextRef c, CGAffineTransform t);
KCG_EXPORT CGAffineTransform CGContextGetTextMatrix(CGContextRef c);
KCG_EXPORT void CGContextSetTextPosition(CGContextRef c, CGFloat x, CGFloat y);
KCG_EXPORT CGPoint CGContextGetTextPosition(CGContextRef c);
KCG_EXPORT void CGContextSetTextDrawingMode(CGContextRef c, CGTextDrawingMode mode);
KCG_EXPORT void CGContextSetAllowsAntialiasing(CGContextRef c, bool allowsAntialiasing);
KCG_EXPORT void CGContextSetShouldAntialias(CGContextRef c, bool shouldAntialias);
KCG_EXPORT void CGContextSetAllowsFontSmoothing(CGContextRef c, bool allowsFontSmoothing);
KCG_EXPORT void CGContextSetShouldSmoothFonts(CGContextRef c, bool shouldSmoothFonts);
KCG_EXPORT void CGContextSetAllowsFontSubpixelPositioning(CGContextRef c, bool allowsFontSubpixelPositioning);
KCG_EXPORT void CGContextSetShouldSubpixelPositionFonts(CGContextRef c, bool shouldSubpixelPositionFonts);
KCG_EXPORT void CGContextSetAllowsFontSubpixelQuantization(CGContextRef c, bool allowsFontSubpixelQuantization);
KCG_EXPORT void CGContextSetShouldSubpixelQuantizeFonts(CGContextRef c, bool shouldSubpixelQuantizeFonts);
KCG_EXPORT void CGContextSetFont(CGContextRef c, CGFontRef font);
KCG_EXPORT void CGContextSetFontSize(CGContextRef c, CGFloat size);
KCG_EXPORT void CGContextShowGlyphsAtPositions(CGContextRef c,
                                               const CGGlyph *glyphs,
                                               const CGPoint *positions,
                                               size_t count);

KCG_EXPORT void CGContextFlush(CGContextRef c);
KCG_EXPORT void CGContextSynchronize(CGContextRef c);
#endif

#ifndef CGBITMAPCONTEXT_H_
KCG_EXPORT CGContextRef CGBitmapContextCreate(void *data,
                                              size_t width,
                                              size_t height,
                                              size_t bitsPerComponent,
                                              size_t bytesPerRow,
                                              CGColorSpaceRef space,
                                              uint32_t bitmapInfo);
KCG_EXPORT void *CGBitmapContextGetData(CGContextRef context);
KCG_EXPORT size_t CGBitmapContextGetWidth(CGContextRef context);
KCG_EXPORT size_t CGBitmapContextGetHeight(CGContextRef context);
KCG_EXPORT size_t CGBitmapContextGetBitsPerComponent(CGContextRef context);
KCG_EXPORT size_t CGBitmapContextGetBytesPerRow(CGContextRef context);
KCG_EXPORT CGColorSpaceRef CGBitmapContextGetColorSpace(CGContextRef context);
KCG_EXPORT CGImageAlphaInfo CGBitmapContextGetAlphaInfo(CGContextRef context);
KCG_EXPORT CGBitmapInfo CGBitmapContextGetBitmapInfo(CGContextRef context);
KCG_EXPORT CGImageRef CGBitmapContextCreateImage(CGContextRef context);
#endif

/* --- Events (Modifiers Backed by SkyLight / Yozora Input State) --- */

#if !defined(CGEVENTTYPES_H_) && !defined(KIDO_CGEVENT_DEFINED)
#define KIDO_CGEVENT_DEFINED 1
typedef struct __CGEvent *CGEventRef;
typedef struct __CGEventSource *CGEventSourceRef;
typedef CF_OPTIONS(uint64_t, CGEventFlags) {
    kCGEventFlagMaskAlphaShift   = 0x00010000ULL,
    kCGEventFlagMaskShift        = 0x00020000ULL,
    kCGEventFlagMaskControl      = 0x00040000ULL,
    kCGEventFlagMaskAlternate    = 0x00080000ULL,
    kCGEventFlagMaskCommand      = 0x00100000ULL,
    kCGEventFlagMaskNumericPad   = 0x00200000ULL,
    kCGEventFlagMaskHelp         = 0x00400000ULL,
    kCGEventFlagMaskSecondaryFn  = 0x00800000ULL,
    kCGEventFlagMaskNonCoalesced = 0x00000100ULL,
};
#endif

#ifndef CGEVENT_H_
KCG_EXPORT CGEventRef CGEventCreate(CGEventSourceRef source);
KCG_EXPORT CGEventFlags CGEventGetFlags(CGEventRef event);
KCG_EXPORT void CGEventSetFlags(CGEventRef event, CGEventFlags flags);
KCG_EXPORT CFTypeID CGEventGetTypeID(void);
#endif

/* --- Display Geometry Forwarding (Backed by SkyLight -> Yozora) --- */

#if !defined(CGDIRECTDISPLAY_H_) && !defined(KIDO_CGDIRECTDISPLAY_DEFINED)
#define KIDO_CGDIRECTDISPLAY_DEFINED 1
typedef uint32_t CGDirectDisplayID;
#endif
#ifndef CGDIRECTDISPLAY_H_
KCG_EXPORT CGDirectDisplayID CGMainDisplayID(void);
KCG_EXPORT CGRect CGDisplayBounds(CGDirectDisplayID display);
KCG_EXPORT size_t CGDisplayPixelsWide(CGDirectDisplayID display);
KCG_EXPORT size_t CGDisplayPixelsHigh(CGDirectDisplayID display);
#endif

/* --- Kido SPI: CoreText / AppKit / Metal / IOSurface Integration --- */

typedef void (*KidoCGGlyphDrawCallback)(CGContextRef ctx,
                                        CGFontRef font,
                                        CGFloat fontSize,
                                        const CGGlyph *glyphs,
                                        const CGPoint *positions,
                                        size_t count);

KCG_EXPORT void KidoCGRegisterGlyphDrawCallback(KidoCGGlyphDrawCallback cb);
KCG_EXPORT size_t KidoCGPathGetElementCount(CGPathRef path);
KCG_EXPORT bool KidoCGPathGetElementAtIndex(CGPathRef path,
                                            size_t index,
                                            CGPathElementType *outType,
                                            CGPoint outPoints[3]);
KCG_EXPORT void KidoCGContextGetFillRGBA(CGContextRef c, float outRGBA[4]);
KCG_EXPORT void KidoCGContextGetStrokeRGBA(CGContextRef c, float outRGBA[4]);
KCG_EXPORT CGFloat KidoCGContextGetAlpha(CGContextRef c);
KCG_EXPORT CGBlendMode KidoCGContextGetBlendMode(CGContextRef c);
KCG_EXPORT CGRect KidoCGContextGetDeviceClipRect(CGContextRef c);
enum {
    kKcgTxtFlagAA          = 1u << 0,
    kKcgTxtFlagSmooth      = 1u << 1,
    kKcgTxtFlagSubpixPos   = 1u << 2,
    kKcgTxtFlagSubpixQuant = 1u << 3,
};

KCG_EXPORT CGTextDrawingMode KidoCGContextGetTextDrawingMode(CGContextRef c);
KCG_EXPORT uint32_t KidoCGContextGetTextRenderFlags(CGContextRef c);
KCG_EXPORT void KidoCGContextBlendA8Mask(CGContextRef c,
                                         int32_t dstX,
                                         int32_t dstY,
                                         int32_t w,
                                         int32_t h,
                                         const uint8_t *mask,
                                         int32_t maskStride,
                                         const float rgba[4]);
KCG_EXPORT void KidoCGContextBlendA8MaskFlipped(CGContextRef c,
                                                int32_t dstX,
                                                int32_t dstY,
                                                int32_t w,
                                                int32_t h,
                                                const uint8_t *mask,
                                                int32_t maskStride,
                                                bool flipY,
                                                const float rgba[4]);
KCG_EXPORT void KidoCGContextBlendBGRA32Flipped(CGContextRef c,
                                                int32_t dstX,
                                                int32_t dstY,
                                                int32_t w,
                                                int32_t h,
                                                const uint8_t *pixels,
                                                int32_t stride,
                                                bool flipY);

/* Internal CGFont font-data accessor for CoreText HarfBuzz integration. */
KCG_EXPORT CFDataRef KidoCGFontCopyRawData(CGFontRef font);
KCG_EXPORT void KidoCGFontSetMetrics(CGFontRef font,
                                     int upem,
                                     int ascent,
                                     int descent,
                                     int leading,
                                     size_t glyphCount,
                                     CFStringRef psName,
                                     CFStringRef fullName);

#ifdef __OBJC__
/* Attach/query an opaque GPU text collector (e.g. KidoCTMetalSlugBatch) on a CGContext. */
KCG_EXPORT void KidoCGContextSetMetalTextSink(CGContextRef c, id sink);
KCG_EXPORT id KidoCGContextGetMetalTextSink(CGContextRef c);
/* Upload CGBitmapContext pixels into an MTLTexture (or create one on MTLDevice). */
KCG_EXPORT BOOL KidoCGContextUploadToMTLTexture(CGContextRef c, id mtlTexture);
KCG_EXPORT BOOL KidoCGContextUploadDirtyToMTLTexture(CGContextRef c, id mtlTexture);
KCG_EXPORT id KidoCGContextCreateMTLTexture(CGContextRef c, id mtlDevice);
#endif

#ifdef __cplusplus
}
#endif
#endif /* KIDO_COREGRAPHICS_H */
