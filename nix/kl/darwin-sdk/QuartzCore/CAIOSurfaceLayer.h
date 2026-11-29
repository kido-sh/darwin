/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 The kido authors
 *
 * Clean-room QuartzCore CAIOSurfaceLayer / IOSurfaceLayer header for KidoDarwin darwin-sdk.
 */

#ifndef _KIDO_QUARTZCORE_CAIOSURFACELAYER_H_
#define _KIDO_QUARTZCORE_CAIOSURFACELAYER_H_

#include <QuartzCore/CALayer.h>
#include <stdint.h>

typedef struct {
    void *surface;
    uint32_t width;
    uint32_t height;
    uint32_t pixelFormat;
    uint32_t bytesPerRow;
    uint32_t hasToken;
    uint8_t token[16];
    uint64_t surfaceGen;
} KidoCAIOSurfaceState;

CA_EXTERN void KidoCAIOSurfaceStateRelease(KidoCAIOSurfaceState *state);

#ifdef __OBJC__

@interface CAIOSurfaceLayer : CALayer
@property void *surface;
@property CGSize drawableSize;
@property BOOL wantsExtendedDynamicRangeContent;
- (void)kidoCopyIOSurfaceState:(KidoCAIOSurfaceState *)outState;
+ (void)kidoReleaseIOSurfaceState:(KidoCAIOSurfaceState *)state;
- (uint64_t)kidoSurfaceGeneration;
@end

@interface IOSurfaceLayer : CAIOSurfaceLayer
@end

#endif /* __OBJC__ */

#endif /* _KIDO_QUARTZCORE_CAIOSURFACELAYER_H_ */
