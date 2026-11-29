/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 The kido authors
 *
 * Clean-room QuartzCore CADisplayLink and CAFrameRateRange header for KidoDarwin darwin-sdk.
 */

#ifndef _KIDO_QUARTZCORE_CADISPLAYLINK_H_
#define _KIDO_QUARTZCORE_CADISPLAYLINK_H_

#include <QuartzCore/CABase.h>

typedef struct CAFrameRateRange {
    float minimum;
    float maximum;
    float preferred;
} CAFrameRateRange;

CA_EXTERN const CAFrameRateRange CAFrameRateRangeDefault;
CA_EXTERN CAFrameRateRange CAFrameRateRangeMake(float minimum, float maximum, float preferred);
#ifdef __OBJC__
#import <Foundation/Foundation.h>
CA_EXTERN BOOL CAFrameRateRangeIsEqualToRange(CAFrameRateRange range, CAFrameRateRange other);

@interface CADisplayLink : NSObject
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
#else
CA_EXTERN bool CAFrameRateRangeIsEqualToRange(CAFrameRateRange range, CAFrameRateRange other);
#endif /* __OBJC__ */

#endif /* _KIDO_QUARTZCORE_CADISPLAYLINK_H_ */
