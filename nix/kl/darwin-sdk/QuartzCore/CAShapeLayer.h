/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 The kido authors
 *
 * Clean-room QuartzCore CAShapeLayer header for KidoDarwin darwin-sdk.
 */

#ifndef _KIDO_QUARTZCORE_CASHAPELAYER_H_
#define _KIDO_QUARTZCORE_CASHAPELAYER_H_

#include <QuartzCore/CALayer.h>

#ifdef __OBJC__
#import <Foundation/Foundation.h>

#if !defined(CGPATH_H_) && !defined(_KIDO_CGPATH_TYPEDEF_)
#define _KIDO_CGPATH_TYPEDEF_
typedef const struct CGPath *CGPathRef;
#endif

#if !defined(CGCOLOR_H_) && !defined(_KIDO_CGCOLOR_TYPEDEF_)
#define _KIDO_CGCOLOR_TYPEDEF_
typedef struct CGColor *CGColorRef;
#endif

typedef NSString *CAShapeLayerFillRule;
typedef NSString *CAShapeLayerLineCap;
typedef NSString *CAShapeLayerLineJoin;

extern CAShapeLayerFillRule const kCAFillRuleNonZero;
extern CAShapeLayerFillRule const kCAFillRuleEvenOdd;
extern CAShapeLayerLineJoin const kCALineJoinMiter;
extern CAShapeLayerLineJoin const kCALineJoinRound;
extern CAShapeLayerLineJoin const kCALineJoinBevel;
extern CAShapeLayerLineCap const kCALineCapButt;
extern CAShapeLayerLineCap const kCALineCapRound;
extern CAShapeLayerLineCap const kCALineCapSquare;

@interface CAShapeLayer : CALayer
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
@property (nonatomic, copy) NSArray<NSNumber *> *lineDashPattern;
@property (nonatomic) CGFloat lineDashPhase;
@end

#endif /* __OBJC__ */

#endif /* _KIDO_QUARTZCORE_CASHAPELAYER_H_ */
