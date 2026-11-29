/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 The kido authors
 *
 * Clean-room QuartzCore CALayer header for KidoDarwin darwin-sdk.
 */

#ifndef _KIDO_QUARTZCORE_CALAYER_H_
#define _KIDO_QUARTZCORE_CALAYER_H_

#include <QuartzCore/CABase.h>
#include <QuartzCore/CATransform3D.h>
#include <QuartzCore/CAAnimation.h>

#ifdef __OBJC__
#import <Foundation/Foundation.h>

#if !defined(CGCOLOR_H_) && !defined(_KIDO_CGCOLOR_TYPEDEF_)
#define _KIDO_CGCOLOR_TYPEDEF_
typedef struct CGColor *CGColorRef;
#endif

typedef NSString *CALayerContentsGravity;

CA_EXTERN CALayerContentsGravity const kCAGravityCenter;
CA_EXTERN CALayerContentsGravity const kCAGravityTop;
CA_EXTERN CALayerContentsGravity const kCAGravityBottom;
CA_EXTERN CALayerContentsGravity const kCAGravityLeft;
CA_EXTERN CALayerContentsGravity const kCAGravityRight;
CA_EXTERN CALayerContentsGravity const kCAGravityTopLeft;
CA_EXTERN CALayerContentsGravity const kCAGravityTopRight;
CA_EXTERN CALayerContentsGravity const kCAGravityBottomLeft;
CA_EXTERN CALayerContentsGravity const kCAGravityBottomRight;
CA_EXTERN CALayerContentsGravity const kCAGravityResize;
CA_EXTERN CALayerContentsGravity const kCAGravityResizeAspect;
CA_EXTERN CALayerContentsGravity const kCAGravityResizeAspectFill;

@interface CALayer : NSObject
+ (instancetype)layer;
@property CGRect frame;
@property CGRect bounds;
@property CGPoint position;
@property CGPoint anchorPoint;
@property CGFloat contentsScale;
@property CGFloat zPosition;
@property CATransform3D transform;
@property float opacity;
@property CGFloat cornerRadius;
@property CGFloat borderWidth;
@property CGColorRef borderColor;
@property float shadowOpacity;
@property CGFloat shadowRadius;
@property CGSize shadowOffset;
@property CGColorRef shadowColor;
@property (getter=isOpaque) BOOL opaque;
@property (getter=isHidden) BOOL hidden;
@property BOOL masksToBounds;
@property (getter=isGeometryFlipped) BOOL geometryFlipped;
@property CGColorRef backgroundColor;
@property (retain) id contents;
@property (copy) CALayerContentsGravity contentsGravity;
@property (copy) NSDictionary *actions;
@property (copy) NSString *name;
@property (readonly) CALayer *superlayer;
@property (copy) NSArray<CALayer *> *sublayers;
@property (assign) id delegate;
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
- (NSArray<NSString *> *)animationKeys;
@end

#endif /* __OBJC__ */

#endif /* _KIDO_QUARTZCORE_CALAYER_H_ */
