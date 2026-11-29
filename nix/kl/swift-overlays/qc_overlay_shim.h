/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef KIDO_QC_OVERLAY_SHIM_H
#define KIDO_QC_OVERLAY_SHIM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef bool BOOL;
typedef double CGFloat;
typedef double CFTimeInterval;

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

extern const CATransform3D CATransform3DIdentity;
extern const CAFrameRateRange CAFrameRateRangeDefault;

extern CFTimeInterval CACurrentMediaTime(void);
extern BOOL CATransform3DIsIdentity(CATransform3D t);
extern BOOL CATransform3DEqualToTransform(CATransform3D a, CATransform3D b);
extern CATransform3D CATransform3DMakeTranslation(CGFloat tx, CGFloat ty, CGFloat tz);
extern CATransform3D CATransform3DMakeScale(CGFloat sx, CGFloat sy, CGFloat sz);
extern CATransform3D CATransform3DMakeRotation(CGFloat angle, CGFloat x, CGFloat y, CGFloat z);
extern CATransform3D CATransform3DConcat(CATransform3D a, CATransform3D b);
extern CAFrameRateRange CAFrameRateRangeMake(float minimum, float maximum, float preferred);
extern BOOL CAFrameRateRangeIsEqualToRange(CAFrameRateRange range, CAFrameRateRange other);

#define NS_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#define NS_ASSUME_NONNULL_END   _Pragma("clang assume_nonnull end")

NS_ASSUME_NONNULL_BEGIN

__attribute__((objc_root_class))
@interface NSObject
+ (instancetype)alloc;
- (instancetype)init;
@end

@interface CALayer : NSObject
+ (instancetype)layer;
@property CATransform3D transform;
@property float opacity;
@property CGFloat contentsScale;
@property (getter=isHidden) BOOL hidden;
- (void)setNeedsDisplay;
- (void)displayIfNeeded;
@end

NS_ASSUME_NONNULL_END

#endif /* KIDO_QC_OVERLAY_SHIM_H */
