/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#import <Foundation/Foundation.h>
#include <CoreFoundation/CoreFoundation.h>
#include <Block.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <stdint.h>
#include "kmtl_proto.h"

#define KCA_EXPORT __attribute__((visibility("default")))

#ifdef __cplusplus
extern "C" {
#endif

#if !defined(CGPATH_H_) && !defined(_KIDO_CGPATH_TYPEDEF_)
#define _KIDO_CGPATH_TYPEDEF_
typedef const struct CGPath *CGPathRef;
#endif

#if !defined(CGCOLOR_H_) && !defined(_KIDO_CGCOLOR_TYPEDEF_)
#define _KIDO_CGCOLOR_TYPEDEF_
typedef struct CGColor *CGColorRef;
#endif

typedef struct CATransform3D {
    CGFloat m11, m12, m13, m14;
    CGFloat m21, m22, m23, m24;
    CGFloat m31, m32, m33, m34;
    CGFloat m41, m42, m43, m44;
} CATransform3D;

typedef struct CAFrameRateRange {
    float minimum;
    float maximum;
    float preferred;
} CAFrameRateRange;

KCA_EXPORT extern const CATransform3D CATransform3DIdentity;
KCA_EXPORT extern const CAFrameRateRange CAFrameRateRangeDefault;

KCA_EXPORT BOOL CATransform3DIsIdentity(CATransform3D t);
KCA_EXPORT BOOL CATransform3DEqualToTransform(CATransform3D a, CATransform3D b);
KCA_EXPORT CATransform3D CATransform3DMakeTranslation(CGFloat tx, CGFloat ty, CGFloat tz);
KCA_EXPORT CATransform3D CATransform3DMakeScale(CGFloat sx, CGFloat sy, CGFloat sz);
KCA_EXPORT CATransform3D CATransform3DMakeRotation(CGFloat angle, CGFloat x, CGFloat y, CGFloat z);
KCA_EXPORT CATransform3D CATransform3DConcat(CATransform3D a, CATransform3D b);

KCA_EXPORT CAFrameRateRange CAFrameRateRangeMake(float minimum, float maximum, float preferred);
KCA_EXPORT BOOL CAFrameRateRangeIsEqualToRange(CAFrameRateRange range, CAFrameRateRange other);

typedef NSString *CAShapeLayerFillRule;
typedef NSString *CAShapeLayerLineCap;
typedef NSString *CAShapeLayerLineJoin;
typedef NSString *CALayerContentsGravity;
typedef NSString *CAMediaTimingFunctionName;
typedef NSString *CAMediaTimingFillMode;

KCA_EXPORT extern CAShapeLayerFillRule const kCAFillRuleNonZero;
KCA_EXPORT extern CAShapeLayerFillRule const kCAFillRuleEvenOdd;
KCA_EXPORT extern CAShapeLayerLineJoin const kCALineJoinMiter;
KCA_EXPORT extern CAShapeLayerLineJoin const kCALineJoinRound;
KCA_EXPORT extern CAShapeLayerLineJoin const kCALineJoinBevel;
KCA_EXPORT extern CAShapeLayerLineCap const kCALineCapButt;
KCA_EXPORT extern CAShapeLayerLineCap const kCALineCapRound;
KCA_EXPORT extern CAShapeLayerLineCap const kCALineCapSquare;

KCA_EXPORT extern CALayerContentsGravity const kCAGravityCenter;
KCA_EXPORT extern CALayerContentsGravity const kCAGravityTop;
KCA_EXPORT extern CALayerContentsGravity const kCAGravityBottom;
KCA_EXPORT extern CALayerContentsGravity const kCAGravityLeft;
KCA_EXPORT extern CALayerContentsGravity const kCAGravityRight;
KCA_EXPORT extern CALayerContentsGravity const kCAGravityTopLeft;
KCA_EXPORT extern CALayerContentsGravity const kCAGravityTopRight;
KCA_EXPORT extern CALayerContentsGravity const kCAGravityBottomLeft;
KCA_EXPORT extern CALayerContentsGravity const kCAGravityBottomRight;
KCA_EXPORT extern CALayerContentsGravity const kCAGravityResize;
KCA_EXPORT extern CALayerContentsGravity const kCAGravityResizeAspect;
KCA_EXPORT extern CALayerContentsGravity const kCAGravityResizeAspectFill;

KCA_EXPORT extern CAMediaTimingFunctionName const kCAMediaTimingFunctionLinear;
KCA_EXPORT extern CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseIn;
KCA_EXPORT extern CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseOut;
KCA_EXPORT extern CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseInEaseOut;
KCA_EXPORT extern CAMediaTimingFunctionName const kCAMediaTimingFunctionDefault;

KCA_EXPORT extern CAMediaTimingFillMode const kCAFillModeForwards;
KCA_EXPORT extern CAMediaTimingFillMode const kCAFillModeBackwards;
KCA_EXPORT extern CAMediaTimingFillMode const kCAFillModeBoth;
KCA_EXPORT extern CAMediaTimingFillMode const kCAFillModeRemoved;

KCA_EXPORT extern NSString *const kCATransactionAnimationDuration;
KCA_EXPORT extern NSString *const kCATransactionDisableActions;
KCA_EXPORT extern NSString *const kCATransactionAnimationTimingFunction;
KCA_EXPORT extern NSString *const kCATransactionCompletionBlock;

enum {
    kKidoFillNonZero  = 0,
    kKidoFillEvenOdd  = 1,
    kKidoCapButt      = 0,
    kKidoCapRound     = 1,
    kKidoCapSquare    = 2,
    kKidoJoinMiter    = 0,
    kKidoJoinRound    = 1,
    kKidoJoinBevel    = 2,
};

typedef struct {
    CGPathRef path;
    CGColorRef fillColor;
    CGColorRef strokeColor;
    CGFloat lineWidth;
    CGFloat miterLimit;
    CGFloat strokeStart;
    CGFloat strokeEnd;
    CGFloat lineDashPhase;
    uint32_t fillRule;
    uint32_t lineCap;
    uint32_t lineJoin;
    uint64_t geometryGen;
} KidoCAShapeState;

typedef struct {
    void *surface;        /* retained IOSurfaceRef; release via KidoCAIOSurfaceStateRelease */
    uint32_t width;
    uint32_t height;
    uint32_t pixelFormat;
    uint32_t bytesPerRow;
    uint32_t hasToken;
    uint8_t token[16];
    uint64_t surfaceGen;
} KidoCAIOSurfaceState;

KCA_EXPORT CFTimeInterval CACurrentMediaTime(void);
KCA_EXPORT void KidoCAShapeStateRelease(KidoCAShapeState *state);
KCA_EXPORT void KidoCAIOSurfaceStateRelease(KidoCAIOSurfaceState *state);

#ifdef __cplusplus
}
#endif

typedef NSUInteger KidoMTLPixelFormat;

enum {
    KidoMTLPixelFormatBGRA8Unorm = 80,
};

extern id MTLCreateSystemDefaultDevice(void);

@protocol MTLDrawable;
typedef void (^MTLDrawablePresentedHandler)(id<MTLDrawable> drawable);

@protocol MTLDrawable <NSObject>
- (void)present;
- (void)presentAtTime:(CFTimeInterval)presentationTime;
- (void)presentAfterMinimumDuration:(CFTimeInterval)duration;
- (void)addPresentedHandler:(MTLDrawablePresentedHandler)block;
@property (readonly) CFTimeInterval presentedTime;
@property (readonly) NSUInteger drawableID;
@end

@class CAMetalLayer;
@class CAAnimation;
@class CAMediaTimingFunction;

@protocol CAMetalDrawable <MTLDrawable>
@property (readonly) id texture;
@property (readonly) CAMetalLayer *layer;
@end

@protocol KidoMTLDrawableSPI <MTLDrawable>
- (uint64_t)kidoSurfaceHandle;
- (uint64_t)kidoDrawableID;
- (BOOL)kidoMarkScheduledForPresent;
- (BOOL)kidoHasPresentedHandlers;
- (void)kidoInvokePresentedHandlersWithTime:(double)presentedTime;
@end

@interface NSObject (KidoMetalDisplaySPI)
- (BOOL)kidoSupportsDisplay;
- (uint64_t)kidoCreateSurfaceWithWidth:(uint32_t)width
                                height:(uint32_t)height
                           pixelFormat:(NSUInteger)pixelFormat
                         drawableCount:(uint32_t)drawableCount
                       framebufferOnly:(BOOL)framebufferOnly
                    displaySyncEnabled:(BOOL)displaySync
                               outInfo:(struct kmtl_surface_info *)outInfo;
- (void)kidoDestroySurface:(uint64_t)surfaceId;
- (BOOL)kidoConfigureSurface:(uint64_t)surfaceId
                       width:(uint32_t)width
                      height:(uint32_t)height
                 pixelFormat:(NSUInteger)pixelFormat
               drawableCount:(uint32_t)drawableCount
             framebufferOnly:(BOOL)framebufferOnly
          displaySyncEnabled:(BOOL)displaySync
                   queryOnly:(BOOL)queryOnly
                     outInfo:(struct kmtl_surface_info *)outInfo;
- (id)kidoAcquireDrawableForSurface:(uint64_t)surfaceId
                    framebufferOnly:(BOOL)framebufferOnly
                       allowTimeout:(BOOL)allowTimeout
                            outInfo:(struct kmtl_drawable_info *)outInfo;
- (BOOL)kidoPresentDrawableForSurface:(uint64_t)surfaceId
                           drawableId:(uint64_t)drawableId
                                flags:(uint32_t)flags
                         targetTimeNs:(uint64_t)targetTimeNs
                        minDurationNs:(uint64_t)minDurationNs
                   outPresentedTimeNs:(uint64_t *)outPresentedTimeNs
                        outStateFlags:(uint32_t *)outStateFlags;
@end

KCA_EXPORT
@interface CAMediaTimingFunction : NSObject {
    float _c1x;
    float _c1y;
    float _c2x;
    float _c2y;
}
+ (instancetype)functionWithName:(CAMediaTimingFunctionName)name;
+ (instancetype)functionWithControlPoints:(float)c1x :(float)c1y :(float)c2x :(float)c2y;
- (instancetype)initWithControlPoints:(float)c1x :(float)c1y :(float)c2x :(float)c2y;
- (void)getControlPointAtIndex:(size_t)idx values:(float[2])ptr;
@end

KCA_EXPORT
@interface CAAnimation : NSObject <NSCopying> {
    CFTimeInterval _beginTime;
    CFTimeInterval _duration;
    float _speed;
    CFTimeInterval _timeOffset;
    float _repeatCount;
    CFTimeInterval _repeatDuration;
    BOOL _autoreverses;
    CAMediaTimingFillMode _fillMode;
    CAMediaTimingFunction *_timingFunction;
    id _delegate;
    BOOL _removedOnCompletion;
}
+ (instancetype)animation;
@property (nonatomic) CFTimeInterval beginTime;
@property (nonatomic) CFTimeInterval duration;
@property (nonatomic) float speed;
@property (nonatomic) CFTimeInterval timeOffset;
@property (nonatomic) float repeatCount;
@property (nonatomic) CFTimeInterval repeatDuration;
@property (nonatomic) BOOL autoreverses;
@property (nonatomic, copy) CAMediaTimingFillMode fillMode;
@property (nonatomic, retain) CAMediaTimingFunction *timingFunction;
@property (nonatomic, retain) id delegate;
@property (nonatomic, getter=isRemovedOnCompletion) BOOL removedOnCompletion;
@end

KCA_EXPORT
@interface CAPropertyAnimation : CAAnimation {
    NSString *_keyPath;
    BOOL _additive;
    BOOL _cumulative;
}
+ (instancetype)animationWithKeyPath:(NSString *)path;
@property (nonatomic, copy) NSString *keyPath;
@property (nonatomic, getter=isAdditive) BOOL additive;
@property (nonatomic, getter=isCumulative) BOOL cumulative;
@end

KCA_EXPORT
@interface CABasicAnimation : CAPropertyAnimation {
    id _fromValue;
    id _toValue;
    id _byValue;
}
@property (nonatomic, retain) id fromValue;
@property (nonatomic, retain) id toValue;
@property (nonatomic, retain) id byValue;
@end

KCA_EXPORT
@interface CATransaction : NSObject
+ (void)begin;
+ (void)commit;
+ (void)flush;
+ (CFTimeInterval)animationDuration;
+ (void)setAnimationDuration:(CFTimeInterval)dur;
+ (CAMediaTimingFunction *)animationTimingFunction;
+ (void)setAnimationTimingFunction:(CAMediaTimingFunction *)function;
+ (BOOL)disableActions;
+ (void)setDisableActions:(BOOL)flag;
+ (void (^)(void))completionBlock;
+ (void)setCompletionBlock:(void (^)(void))block;
+ (id)valueForKey:(NSString *)key;
+ (void)setValue:(id)anObject forKey:(NSString *)key;
@end

KCA_EXPORT
@interface CALayer : NSObject {
    pthread_mutex_t _contentsLock;
    CGRect _frame;
    CGRect _bounds;
    CGPoint _position;
    CGPoint _anchorPoint;
    CGFloat _contentsScale;
    CGFloat _zPosition;
    CATransform3D _transform;
    float _opacity;
    CGFloat _cornerRadius;
    CGFloat _borderWidth;
    CGColorRef _borderColor;
    float _shadowOpacity;
    CGFloat _shadowRadius;
    CGSize _shadowOffset;
    CGColorRef _shadowColor;
    BOOL _opaque;
    BOOL _hidden;
    BOOL _masksToBounds;
    BOOL _geometryFlipped;
    BOOL _needsDisplay;
    BOOL _needsDisplayOnBoundsChange;
    BOOL _needsLayout;
    CGColorRef _backgroundColor;
    void *_contentsRaw;
    BOOL _contentsIsIOSurface;
    uint64_t _contentsGen;
    CALayerContentsGravity _contentsGravity;
    NSDictionary *_actions;
    NSMutableDictionary *_animations;
    NSString *_name;
    CALayer *_superlayer;
    NSMutableArray *_sublayers;
    id _delegate;
}
+ (instancetype)layer;
@property (nonatomic) CGRect frame;
@property (nonatomic) CGRect bounds;
@property (nonatomic) CGPoint position;
@property (nonatomic) CGPoint anchorPoint;
@property (nonatomic) CGFloat contentsScale;
@property (nonatomic) CGFloat zPosition;
@property (nonatomic) CATransform3D transform;
@property (nonatomic) float opacity;
@property (nonatomic) CGFloat cornerRadius;
@property (nonatomic) CGFloat borderWidth;
@property (nonatomic) CGColorRef borderColor;
@property (nonatomic) float shadowOpacity;
@property (nonatomic) CGFloat shadowRadius;
@property (nonatomic) CGSize shadowOffset;
@property (nonatomic) CGColorRef shadowColor;
@property (nonatomic, getter=isOpaque) BOOL opaque;
@property (nonatomic, getter=isHidden) BOOL hidden;
@property (nonatomic) BOOL masksToBounds;
@property (nonatomic, getter=isGeometryFlipped) BOOL geometryFlipped;
@property (nonatomic) CGColorRef backgroundColor;
@property (nonatomic, retain) id contents;
@property (nonatomic, copy) CALayerContentsGravity contentsGravity;
@property (nonatomic) BOOL needsDisplayOnBoundsChange;
- (id)actionForKey:(NSString *)event;
@property (nonatomic, copy) NSDictionary *actions;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, readonly) CALayer *superlayer;
@property (nonatomic, copy) NSArray *sublayers;
@property (nonatomic, assign) id delegate;
- (void)addSublayer:(CALayer *)layer;
- (void)insertSublayer:(CALayer *)layer atIndex:(unsigned)idx;
- (void)insertSublayer:(CALayer *)layer below:(CALayer *)sibling;
- (void)insertSublayer:(CALayer *)layer above:(CALayer *)sibling;
- (void)removeFromSuperlayer;
- (void)setNeedsDisplay;
- (BOOL)needsDisplay;
- (void)displayIfNeeded;
- (void)display;
- (void)setNeedsLayout;
- (BOOL)needsLayout;
- (void)layoutIfNeeded;
- (void)layoutSublayers;
- (void)addAnimation:(CAAnimation *)anim forKey:(NSString *)key;
- (void)removeAnimationForKey:(NSString *)key;
- (void)removeAllAnimations;
- (CAAnimation *)animationForKey:(NSString *)key;
- (NSArray *)animationKeys;
- (CGPoint)convertPoint:(CGPoint)p fromLayer:(CALayer *)l;
- (CGPoint)convertPoint:(CGPoint)p toLayer:(CALayer *)l;
- (CGRect)convertRect:(CGRect)r fromLayer:(CALayer *)l;
- (CGRect)convertRect:(CGRect)r toLayer:(CALayer *)l;
- (BOOL)kidoCopyContentsIOSurfaceState:(KidoCAIOSurfaceState *)outState;
@end

KCA_EXPORT
@interface CAIOSurfaceLayer : CALayer {
    pthread_mutex_t _surfaceLock;
    void *_surface;
    uint64_t _surfaceGen;
    CGSize _drawableSize;
    BOOL _wantsExtendedDynamicRangeContent;
}
@property (nonatomic) void *surface;
@property (nonatomic) CGSize drawableSize;
@property (nonatomic) BOOL wantsExtendedDynamicRangeContent;
- (void)kidoCopyIOSurfaceState:(KidoCAIOSurfaceState *)outState;
+ (void)kidoReleaseIOSurfaceState:(KidoCAIOSurfaceState *)state;
- (uint64_t)kidoSurfaceGeneration;
@end

typedef struct {
    CFRunLoopRef rl;
    CFStringRef mode;
} kca_dl_reg_t;

KCA_EXPORT
@interface CADisplayLink : NSObject {
    pthread_mutex_t _lock;
    id _target;
    SEL _selector;
    kca_dl_reg_t *_regs;
    size_t _regCount;
    size_t _regCap;
    CFRunLoopSourceRef _rlSource;
    void *_timerSource; /* dispatch_source_t retained while active */
    CFTimeInterval _timestamp;
    CFTimeInterval _duration;
    CFTimeInterval _targetTimestamp;
    NSInteger _preferredFramesPerSecond;
    CAFrameRateRange _preferredFrameRateRange;
    BOOL _paused;
    BOOL _invalidated;
    BOOL _scheduled;
}
+ (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)sel;
- (void)addToRunLoop:(NSRunLoop *)runloop forMode:(NSRunLoopMode)mode;
- (void)removeFromRunLoop:(NSRunLoop *)runloop forMode:(NSRunLoopMode)mode;
- (void)invalidate;
@property (readonly, nonatomic) CFTimeInterval timestamp;
@property (readonly, nonatomic) CFTimeInterval duration;
@property (readonly, nonatomic) CFTimeInterval targetTimestamp;
@property (getter=isPaused, nonatomic) BOOL paused;
@property (nonatomic) NSInteger preferredFramesPerSecond;
@property (nonatomic) CAFrameRateRange preferredFrameRateRange;
@end

KCA_EXPORT
@interface CAShapeLayer : CALayer {
    pthread_mutex_t _shapeLock;
    CGPathRef _path;
    CGColorRef _fillColor;
    CGColorRef _strokeColor;
    CGFloat _lineWidth;
    CGFloat _miterLimit;
    CAShapeLayerLineCap _lineCap;
    CAShapeLayerLineJoin _lineJoin;
    CAShapeLayerFillRule _fillRule;
    CGFloat _strokeStart;
    CGFloat _strokeEnd;
    NSArray *_lineDashPattern;
    CGFloat _lineDashPhase;
    uint64_t _geometryGen;
    BOOL _needsRasterize;
}
@property (nonatomic) CGPathRef path;
@property (nonatomic) CGColorRef fillColor;
@property (nonatomic) CGColorRef strokeColor;
@property (nonatomic) CGFloat lineWidth;
@property (nonatomic, copy) CAShapeLayerLineCap lineCap;
@property (nonatomic, copy) CAShapeLayerLineJoin lineJoin;
@property (nonatomic) CGFloat miterLimit;
@property (nonatomic, copy) CAShapeLayerFillRule fillRule;
@property (nonatomic) CGFloat strokeStart;
@property (nonatomic) CGFloat strokeEnd;
@property (nonatomic, copy) NSArray *lineDashPattern;
@property (nonatomic) CGFloat lineDashPhase;
- (void)kidoCopyShapeState:(KidoCAShapeState *)outState;
+ (void)kidoReleaseShapeState:(KidoCAShapeState *)state;
- (uint64_t)kidoGeometryGeneration;
- (BOOL)kidoNeedsRasterize;
- (void)kidoClearNeedsRasterize;
@end

KCA_EXPORT
@interface CAMetalLayer : CALayer {
    pthread_mutex_t _layerLock;
    id _device;
    id _surfaceDevice;
    uint64_t _surfaceHandle;
    NSUInteger _pixelFormat;
    BOOL _framebufferOnly;
    CGSize _drawableSize;
    BOOL _userSetDrawableSize;
    NSUInteger _maximumDrawableCount;
    BOOL _presentsWithTransaction;
    BOOL _displaySyncEnabled;
    BOOL _allowsNextDrawableTimeout;
    BOOL _wantsExtendedDynamicRangeContent;
    BOOL _dirty;
    struct kmtl_surface_info _lastInfo;
    uint32_t _lastStateFlags;
}
@property (nonatomic, retain) id device;
@property (nonatomic, readonly) id preferredDevice;
@property (nonatomic) NSUInteger pixelFormat;
@property (nonatomic) BOOL framebufferOnly;
@property (nonatomic) CGSize drawableSize;
@property (nonatomic) NSUInteger maximumDrawableCount;
@property (nonatomic) BOOL presentsWithTransaction;
@property (nonatomic) BOOL displaySyncEnabled;
@property (nonatomic) BOOL allowsNextDrawableTimeout;
@property (nonatomic) BOOL wantsExtendedDynamicRangeContent;
- (id<CAMetalDrawable>)nextDrawable;
- (BOOL)kidoWindowClosed;
- (CGSize)kidoWindowSize;
- (CGSize)kidoBackingSize;
- (BOOL)kidoRefreshDisplayState;
@end

@interface KidoCAMetalDrawable : NSObject <CAMetalDrawable, KidoMTLDrawableSPI> {
    id _device;
    CAMetalLayer *_layer;
    id _texture;
    uint64_t _surfaceHandle;
    uint64_t _drawableId;
    CFTimeInterval _presentedTime;
    int32_t _presented;
    int32_t _handlersFired;
    pthread_mutex_t _lock;
    MTLDrawablePresentedHandler __unsafe_unretained *_handlers;
    size_t _handlerCount;
    size_t _handlerCap;
}
- (instancetype)initWithDevice:(id)device
                         layer:(CAMetalLayer *)layer
                       texture:(id)texture
                 surfaceHandle:(uint64_t)surfaceHandle
                    drawableID:(uint64_t)drawableId;
@end
