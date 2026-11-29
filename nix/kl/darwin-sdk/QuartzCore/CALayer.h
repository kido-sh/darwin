/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 The kido authors
 *
 * Clean-room QuartzCore CALayer header for KidoDarwin darwin-sdk.
 */

#ifndef _KIDO_QUARTZCORE_CALAYER_H_
#define _KIDO_QUARTZCORE_CALAYER_H_

#include <QuartzCore/CABase.h>

#ifdef __OBJC__
#import <Foundation/Foundation.h>

#if !defined(CGCOLOR_H_) && !defined(_KIDO_CGCOLOR_TYPEDEF_)
#define _KIDO_CGCOLOR_TYPEDEF_
typedef struct CGColor *CGColorRef;
#endif

@interface CALayer : NSObject
+ (instancetype)layer;
@property CGRect frame;
@property CGRect bounds;
@property CGPoint position;
@property CGPoint anchorPoint;
@property CGFloat contentsScale;
@property float opacity;
@property CGFloat cornerRadius;
@property (getter=isOpaque) BOOL opaque;
@property (getter=isHidden) BOOL hidden;
@property BOOL masksToBounds;
@property CGColorRef backgroundColor;
@property (copy) NSString *name;
@property (readonly) CALayer *superlayer;
@property (copy) NSArray<CALayer *> *sublayers;
@property (assign) id delegate;
- (void)addSublayer:(CALayer *)layer;
- (void)removeFromSuperlayer;
- (void)setNeedsDisplay;
- (BOOL)needsDisplay;
- (void)displayIfNeeded;
@end

#endif /* __OBJC__ */

#endif /* _KIDO_QUARTZCORE_CALAYER_H_ */
