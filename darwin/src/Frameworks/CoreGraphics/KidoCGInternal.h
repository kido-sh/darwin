/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#import <Foundation/Foundation.h>
#include "Headers/CoreGraphics.h"

#if __has_feature(objc_arc)
#define KCG_RETAIN(x) (x)
#define KCG_RELEASE(x) ((void)(x))
#define KCG_AUTORELEASE(x) (x)
#define KCG_SUPER_DEALLOC() do {} while (0)
#define KCG_BRIDGE_RETAIN(x) ((__bridge_retained void *)(x))
#define KCG_BRIDGE(T, x) ((__bridge T)(x))
#define KCG_BRIDGE_TRANSFER(T, x) ((__bridge_transfer T)(x))
#else
#define KCG_RETAIN(x) [(x) retain]
#define KCG_RELEASE(x) [(x) release]
#define KCG_AUTORELEASE(x) [(x) autorelease]
#define KCG_SUPER_DEALLOC() [super dealloc]
#define KCG_BRIDGE_RETAIN(x) ((void *)(x))
#define KCG_BRIDGE(T, x) ((T)(x))
#define KCG_BRIDGE_TRANSFER(T, x) ((T)(x))
#endif

typedef struct kcg_path_op {
    CGPathElementType type;
    CGPoint pts[3];
} kcg_path_op_t;

@interface KidoCGColorSpace : NSObject
@property (nonatomic) CGColorSpaceModel model;
@property (nonatomic) size_t numComponents;
@property (nonatomic, copy) NSString *name;
@end

@interface KidoCGColor : NSObject {
@public
    CGFloat _components[5];
}
@property (nonatomic, retain) KidoCGColorSpace *colorSpace;
@property (nonatomic) size_t numComponents;
- (void)getRGBA:(float [4])outRGBA;
@end

@interface KidoCGDataProvider : NSObject {
@public
    void *_info;
    const void *_bytes;
    size_t _size;
    CGDataProviderReleaseDataCallback _releaseCB;
    NSData *_ownedData;
}
- (const void *)bytes;
- (size_t)length;
@end

@interface KidoCGImage : NSObject
@property (nonatomic) size_t width;
@property (nonatomic) size_t height;
@property (nonatomic) size_t bitsPerComponent;
@property (nonatomic) size_t bitsPerPixel;
@property (nonatomic) size_t bytesPerRow;
@property (nonatomic, retain) KidoCGColorSpace *colorSpace;
@property (nonatomic) CGBitmapInfo bitmapInfo;
@property (nonatomic, retain) KidoCGDataProvider *provider;
@property (nonatomic) BOOL shouldInterpolate;
@end

@interface KidoCGPath : NSObject <NSCopying> {
@public
    kcg_path_op_t *_ops;
    size_t _count;
    size_t _cap;
    CGPoint _current;
    CGPoint _subStart;
    BOOL _hasCurrent;
}
- (void)appendOp:(CGPathElementType)type p0:(CGPoint)p0 p1:(CGPoint)p1 p2:(CGPoint)p2;
- (void)clear;
@end

@interface KidoCGFont : NSObject
@property (nonatomic, retain) KidoCGDataProvider *provider;
@property (nonatomic, copy) NSString *psName;
@property (nonatomic, copy) NSString *fullName;
@property (nonatomic) int unitsPerEm;
@property (nonatomic) int ascent;
@property (nonatomic) int descent;
@property (nonatomic) int leading;
@property (nonatomic) size_t glyphCount;
@end

@interface KidoCGEvent : NSObject {
@public
    CGEventFlags _flags;
}
@end

@interface KidoCGGState : NSObject <NSCopying> {
@public
    CGAffineTransform ctm;
    float fillRGBA[4];
    float strokeRGBA[4];
    CGFloat alpha;
    CGFloat lineWidth;
    CGLineCap lineCap;
    CGLineJoin lineJoin;
    CGBlendMode blendMode;
    CGRect clipRect;
    uint8_t *clipMask;
    size_t clipMaskSize;
    CGTextDrawingMode textMode;
    BOOL allowsAntialiasing;
    BOOL shouldAntialias;
    BOOL allowsFontSmoothing;
    BOOL shouldSmoothFonts;
    BOOL allowsSubpixelPos;
    BOOL shouldSubpixelPos;
    BOOL allowsSubpixelQuant;
    BOOL shouldSubpixelQuant;
    KidoCGFont *font;
    CGFloat fontSize;
}
@end

@interface KidoCGContext : NSObject {
@public
    uint8_t *_data;
    BOOL _ownsData;
    size_t _width;
    size_t _height;
    size_t _bitsPerComponent;
    size_t _bytesPerRow;
    size_t _bytesPerPixel;
    KidoCGColorSpace *_colorSpace;
    CGBitmapInfo _bitmapInfo;
    BOOL _isBGRA;
    BOOL _isGray8;
    BOOL _isAlphaOnly;
    NSMutableArray *_gstack;
    KidoCGGState *_gstate;
    KidoCGPath *_path;
    CGAffineTransform _textMatrix;
    id _metalTextSink;
    BOOL _hasDirtyRect;
    int32_t _dirtyX0;
    int32_t _dirtyY0;
    int32_t _dirtyX1;
    int32_t _dirtyY1;
}
@end
