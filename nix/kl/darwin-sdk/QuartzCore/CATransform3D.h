/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 The kido authors
 *
 * Clean-room QuartzCore CATransform3D header for KidoDarwin darwin-sdk.
 */

#ifndef _KIDO_QUARTZCORE_CATRANSFORM3D_H_
#define _KIDO_QUARTZCORE_CATRANSFORM3D_H_

#include <QuartzCore/CABase.h>

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#endif

typedef struct CATransform3D {
    CGFloat m11, m12, m13, m14;
    CGFloat m21, m22, m23, m24;
    CGFloat m31, m32, m33, m34;
    CGFloat m41, m42, m43, m44;
} CATransform3D;

CA_EXTERN const CATransform3D CATransform3DIdentity;

#ifdef __OBJC__
CA_EXTERN BOOL CATransform3DIsIdentity(CATransform3D t);
CA_EXTERN BOOL CATransform3DEqualToTransform(CATransform3D a, CATransform3D b);
#else
CA_EXTERN bool CATransform3DIsIdentity(CATransform3D t);
CA_EXTERN bool CATransform3DEqualToTransform(CATransform3D a, CATransform3D b);
#endif
CA_EXTERN CATransform3D CATransform3DMakeTranslation(CGFloat tx, CGFloat ty, CGFloat tz);
CA_EXTERN CATransform3D CATransform3DMakeScale(CGFloat sx, CGFloat sy, CGFloat sz);
CA_EXTERN CATransform3D CATransform3DMakeRotation(CGFloat angle, CGFloat x, CGFloat y, CGFloat z);
CA_EXTERN CATransform3D CATransform3DConcat(CATransform3D a, CATransform3D b);

#endif /* _KIDO_QUARTZCORE_CATRANSFORM3D_H_ */
