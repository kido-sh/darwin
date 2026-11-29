/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 The kido authors
 *
 * Clean-room QuartzCore CATransaction header for KidoDarwin darwin-sdk.
 */

#ifndef _KIDO_QUARTZCORE_CATRANSACTION_H_
#define _KIDO_QUARTZCORE_CATRANSACTION_H_

#include <QuartzCore/CABase.h>
#include <QuartzCore/CAAnimation.h>

#ifdef __OBJC__
#import <Foundation/Foundation.h>

CA_EXTERN NSString *const kCATransactionAnimationDuration;
CA_EXTERN NSString *const kCATransactionDisableActions;
CA_EXTERN NSString *const kCATransactionAnimationTimingFunction;
CA_EXTERN NSString *const kCATransactionCompletionBlock;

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

#endif /* __OBJC__ */

#endif /* _KIDO_QUARTZCORE_CATRANSACTION_H_ */
