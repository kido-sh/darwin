/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host ASan+UBSan unit test for QuartzCore CAIOSurfaceLayer / IOSurfaceLayer,
 * CADisplayLink, CABasicAnimation / CAMediaTimingFunction, CATransaction,
 * CATransform3D, and CAFrameRateRange. Compiled in BOTH MRC and ARC modes.
 */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <assert.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#import "../../darwin/src/Frameworks/QuartzCore/KidoQuartzCoreInternal.h"

/* Stub Metal symbol referenced by CAMetalLayer (unused in these tests). */
id MTLCreateSystemDefaultDevice(void) { return nil; }

/* Synthetic KidoIOSurface ABI hooks exported to dlsym(RTLD_DEFAULT, ...) in KidoQuartzCore.m */
typedef struct __TestKidoIOSurface {
    uint32_t magic;
    uint32_t version;
    uint32_t width;
    uint32_t height;
    uint32_t pixel_format;
    uint32_t bytes_per_row;
    uint32_t bytes_per_elem;
    uint32_t has_token;
    uint8_t token[16];
    _Atomic int32_t refcount;
} test_kido_iosurface_t;

static _Atomic int32_t gLiveSurfaces = 0;

__attribute__((visibility("default")))
void *
KidoIOSurfaceRetain(void *surface)
{
    if (!surface)
        return NULL;
    test_kido_iosurface_t *s = (test_kido_iosurface_t *)surface;
    atomic_fetch_add(&s->refcount, 1);
    return surface;
}

__attribute__((visibility("default")))
void
KidoIOSurfaceRelease(void *surface)
{
    if (!surface)
        return;
    test_kido_iosurface_t *s = (test_kido_iosurface_t *)surface;
    if (atomic_fetch_sub(&s->refcount, 1) == 1) {
        atomic_fetch_sub(&gLiveSurfaces, 1);
        free(s);
    }
}

static test_kido_iosurface_t *
create_synthetic_surface(uint32_t w, uint32_t h, const uint8_t token[16])
{
    test_kido_iosurface_t *s = (test_kido_iosurface_t *)calloc(1, sizeof(*s));
    assert(s != NULL);
    s->magic = 0x4B494F53u; /* "KIOS" */
    s->version = 1u;
    s->width = w;
    s->height = h;
    s->pixel_format = 0x42475241u; /* 'BGRA' */
    s->bytes_per_row = w * 4;
    s->bytes_per_elem = 4;
    s->has_token = 1u;
    memcpy(s->token, token, 16);
    atomic_store(&s->refcount, 1);
    atomic_fetch_add(&gLiveSurfaces, 1);
    return s;
}

static void
test_iosurface_layer_zero_copy(void)
{
    assert(atomic_load(&gLiveSurfaces) == 0);

    static const uint8_t tok1[16] = {
        0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88,
        0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff, 0x00
    };
    static const uint8_t tok2[16] = {
        0xde, 0xad, 0xbe, 0xef, 0xca, 0xfe, 0xba, 0xbe,
        0x01, 0x23, 0x45, 0x67, 0x89, 0xab, 0xcd, 0xef
    };

    test_kido_iosurface_t *s1 = create_synthetic_surface(1920, 1080, tok1);
    test_kido_iosurface_t *s2 = create_synthetic_surface(2560, 1440, tok2);

    @autoreleasepool {
        IOSurfaceLayer *layer = [IOSurfaceLayer layer];
        assert(layer != nil);
        assert([layer isKindOfClass:[CAIOSurfaceLayer class]]);
        assert([layer isKindOfClass:[CALayer class]]);

        uint64_t g0 = [layer kidoSurfaceGeneration];
        layer.surface = (void *)s1;
        assert(layer.surface == (void *)s1);
        assert([layer kidoSurfaceGeneration] == g0 + 1);
        assert(atomic_load(&s1->refcount) == 2);

        KidoCAIOSurfaceState st;
        memset(&st, 0, sizeof(st));
        [layer kidoCopyIOSurfaceState:&st];
        assert(st.surface == (void *)s1);
        assert(st.width == 1920);
        assert(st.height == 1080);
        assert(st.bytesPerRow == 1920 * 4);
        assert(st.pixelFormat == 0x42475241u);
        assert(st.hasToken == 1u);
        assert(memcmp(st.token, tok1, 16) == 0);
        assert(st.surfaceGen == g0 + 1);
        assert(atomic_load(&s1->refcount) == 3);

        /* Routing via CALayer.contents must also retain and update generation. */
        layer.contents = (__bridge id)(void *)s2;
        assert(layer.surface == (void *)s2);
        assert(atomic_load(&s1->refcount) == 2); /* only caller + st hold s1 */
        assert(atomic_load(&s2->refcount) == 2); /* caller + layer hold s2 */

        /* Verify snapshot still holds s1 safely after swap. */
        KidoCAIOSurfaceStateRelease(&st);
        assert(st.surface == NULL);
        assert(atomic_load(&s1->refcount) == 1);
        /* Second release must be a safe no-op. */
        KidoCAIOSurfaceStateRelease(&st);

        /* Clearing contents releases s2. */
        layer.contents = nil;
        assert(layer.surface == NULL);
        assert(atomic_load(&s2->refcount) == 1);
    }

    KidoIOSurfaceRelease(s1);
    KidoIOSurfaceRelease(s2);
    assert(atomic_load(&gLiveSurfaces) == 0);
}

@interface DisplayLinkProbe : NSObject {
@public
    int _ticks;
    int _invalidateAt;
    CFTimeInterval _lastTs;
    CFTimeInterval _lastTargetTs;
    CFTimeInterval _lastDuration;
    BOOL _monotonicOk;
}
- (void)onFrame:(CADisplayLink *)link;
@end

@implementation DisplayLinkProbe
- (instancetype)init
{
    self = [super init];
    if (self) {
        _monotonicOk = YES;
        _invalidateAt = 3;
    }
    return self;
}

- (void)onFrame:(CADisplayLink *)link
{
    _ticks++;
    CFTimeInterval ts = link.timestamp;
    CFTimeInterval target = link.targetTimestamp;
    CFTimeInterval dur = link.duration;
    if (ts <= 0.0 || target <= ts || dur <= 0.0) {
        _monotonicOk = NO;
    }
    if (_lastTs > 0.0 && ts < _lastTs) {
        _monotonicOk = NO;
    }
    _lastTs = ts;
    _lastTargetTs = target;
    _lastDuration = dur;
    if (_ticks >= _invalidateAt) {
        /* Test re-entrant invalidate directly inside display link callback. */
        [link invalidate];
        CFRunLoopStop(CFRunLoopGetCurrent());
    }
}
@end

static void
test_display_link(void)
{
    @autoreleasepool {
        DisplayLinkProbe *probe = [[DisplayLinkProbe alloc] init];
        CADisplayLink *dl = [CADisplayLink displayLinkWithTarget:probe selector:@selector(onFrame:)];
        assert(dl != nil);
        dl.preferredFrameRateRange = CAFrameRateRangeMake(60.0f, 120.0f, 120.0f);
        assert(CAFrameRateRangeIsEqualToRange(
            dl.preferredFrameRateRange, CAFrameRateRangeMake(60.0f, 120.0f, 120.0f)));
        assert(dl.paused == NO);

        [dl addToRunLoop:[NSRunLoop currentRunLoop] forMode:NSRunLoopCommonModes];
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1.0, false);

        assert(probe->_ticks == 3);
        assert(probe->_monotonicOk == YES);
        assert(probe->_lastDuration > 0.0 && probe->_lastDuration <= 0.02);

        /* Second invalidate after already invalidated must be safe. */
        [dl invalidate];

        /* Paused link should not fire while paused. */
        DisplayLinkProbe *pausedProbe = [[DisplayLinkProbe alloc] init];
        pausedProbe->_invalidateAt = 1;
        CADisplayLink *dl2 = [CADisplayLink displayLinkWithTarget:pausedProbe selector:@selector(onFrame:)];
        dl2.paused = YES;
        [dl2 addToRunLoop:[NSRunLoop currentRunLoop] forMode:NSRunLoopCommonModes];
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
        assert(pausedProbe->_ticks == 0);
        [dl2 invalidate];

#if !__has_feature(objc_arc)
        [probe release];
        [pausedProbe release];
#endif
    }
}

static void
test_animations_transactions_and_transforms(void)
{
    @autoreleasepool {
        /* CATransform3D math */
        assert(CATransform3DIsIdentity(CATransform3DIdentity));
        CATransform3D t = CATransform3DMakeTranslation(10.0, 20.0, 30.0);
        assert(!CATransform3DIsIdentity(t));
        assert(fabs(t.m41 - 10.0) < 1e-9 && fabs(t.m42 - 20.0) < 1e-9 && fabs(t.m43 - 30.0) < 1e-9);
        CATransform3D s = CATransform3DMakeScale(2.0, 3.0, 4.0);
        CATransform3D c = CATransform3DConcat(s, t);
        assert(fabs(c.m11 - 2.0) < 1e-9 && fabs(c.m22 - 3.0) < 1e-9 && fabs(c.m33 - 4.0) < 1e-9);
        assert(fabs(c.m41 - 10.0) < 1e-9);

        /* CAMediaTimingFunction + CABasicAnimation + CALayer animation dictionary */
        CAMediaTimingFunction *tf = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        assert(tf != nil);
        float pt[2] = { 0, 0 };
        [tf getControlPointAtIndex:1 values:pt];
        assert(fabsf(pt[0] - 0.42f) < 1e-4f);

        CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"opacity"];
        anim.fromValue = [NSNumber numberWithFloat:0.0f];
        anim.toValue = [NSNumber numberWithFloat:1.0f];
        anim.duration = 0.35;
        anim.timingFunction = tf;
        CABasicAnimation *animCopy = [anim copy];
        assert([animCopy.keyPath isEqualToString:@"opacity"]);
        assert(fabs(animCopy.duration - 0.35) < 1e-9);
#if !__has_feature(objc_arc)
        [animCopy release];
#endif

        CALayer *layer = [CALayer layer];
        layer.contentsGravity = kCAGravityTopLeft;
        assert([layer.contentsGravity isEqualToString:kCAGravityTopLeft]);
        [layer addAnimation:anim forKey:@"fade"];
        assert([layer animationForKey:@"fade"] != nil);
        assert([[layer animationKeys] count] == 1);
        [layer removeAnimationForKey:@"fade"];
        assert([layer animationForKey:@"fade"] == nil);

        /* Nested CATransaction stack + re-entrant completion block */
        __block int order = 0;
        __block int innerOrder = 0;
        __block int outerOrder = 0;
        __block int nestedInCompletion = 0;

        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [CATransaction setAnimationDuration:0.5];
        [CATransaction setCompletionBlock:^{
            outerOrder = ++order;
            [CATransaction begin];
            [CATransaction setCompletionBlock:^{
                nestedInCompletion = ++order;
            }];
            [CATransaction commit];
        }];
        assert([CATransaction disableActions] == YES);
        assert(fabs([CATransaction animationDuration] - 0.5) < 1e-9);

        [CATransaction begin];
        assert([CATransaction disableActions] == YES); /* inherited from outer */
        [CATransaction setDisableActions:NO];
        [CATransaction setAnimationDuration:0.125];
        [CATransaction setCompletionBlock:^{
            innerOrder = ++order;
        }];
        assert([CATransaction disableActions] == NO);
        assert(fabs([CATransaction animationDuration] - 0.125) < 1e-9);
        [CATransaction commit];

        /* Inner completion fired immediately on inner commit; outer still active */
        assert(innerOrder == 1);
        assert(outerOrder == 0);
        assert([CATransaction disableActions] == YES);
        assert(fabs([CATransaction animationDuration] - 0.5) < 1e-9);

        [CATransaction commit];
        assert(outerOrder == 2);
        assert(nestedInCompletion == 3);
        assert([CATransaction disableActions] == NO);
        assert(fabs([CATransaction animationDuration] - 0.25) < 1e-9);
    }
}

int
main(void)
{
    test_iosurface_layer_zero_copy();
    test_display_link();
    test_animations_transactions_and_transforms();
    printf("t_iosurface_displaylink (%s): PASS\n",
#if __has_feature(objc_arc)
           "ARC"
#else
           "MRC"
#endif
    );
    return 0;
}
