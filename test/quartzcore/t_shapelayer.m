/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host ASan+UBSan unit test for QuartzCore CAShapeLayer and CALayer extensions.
 * Compiled against the real KidoQuartzCore.m in both MRC and ARC callers.
 */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <objc/runtime.h>
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

#import "../../darwin/src/Frameworks/QuartzCore/KidoQuartzCoreInternal.h"

/* Stub Metal symbol referenced by CAMetalLayer (unused in CAShapeLayer tests). */
id MTLCreateSystemDefaultDevice(void) { return nil; }

static void
test_shapelayer_defaults(void)
{
    CAShapeLayer *layer = [CAShapeLayer layer];
    assert(layer != nil);
    assert([layer isKindOfClass:[CALayer class]]);
    assert([layer isKindOfClass:[CAShapeLayer class]]);
    assert(layer.path == NULL);
    assert(layer.fillColor != NULL); /* default opaque black when CoreGraphics is loaded */
    assert(layer.strokeColor == NULL);
    assert(fabs(layer.lineWidth - 1.0) < 1e-9);
    assert(fabs(layer.miterLimit - 10.0) < 1e-9);
    assert(fabs(layer.strokeStart - 0.0) < 1e-9);
    assert(fabs(layer.strokeEnd - 1.0) < 1e-9);
    assert(fabs(layer.lineDashPhase - 0.0) < 1e-9);
    assert([layer.lineCap isEqualToString:kCALineCapButt]);
    assert([layer.lineJoin isEqualToString:kCALineJoinMiter]);
    assert([layer.fillRule isEqualToString:kCAFillRuleNonZero]);
    assert(layer.lineDashPattern == nil);
    assert([layer kidoGeometryGeneration] == 1);
    assert([layer kidoNeedsRasterize] == YES);
}

static void
test_shapelayer_path_copy_and_state(void)
{
    CAShapeLayer *layer = [[CAShapeLayer alloc] init];
    [layer kidoClearNeedsRasterize];
    assert([layer kidoNeedsRasterize] == NO);

    CGMutablePathRef mp = CGPathCreateMutable();
    CGPathMoveToPoint(mp, NULL, 10.0, 20.0);
    CGPathAddLineToPoint(mp, NULL, 110.0, 20.0);
    CGPathAddLineToPoint(mp, NULL, 110.0, 70.0);
    CGPathCloseSubpath(mp);

    uint64_t g0 = [layer kidoGeometryGeneration];
    layer.path = mp;
    assert([layer kidoGeometryGeneration] == g0 + 1);
    assert([layer kidoNeedsRasterize] == YES);
    assert(layer.path != NULL);
    /* Mutating mp afterwards must NOT change the copied path stored on the layer. */
    CGRect beforeBox = CGPathGetBoundingBox(layer.path);
    CGPathAddLineToPoint(mp, NULL, 500.0, 500.0);
    CGRect afterBox = CGPathGetBoundingBox(layer.path);
    assert(fabs(beforeBox.size.width - afterBox.size.width) < 1e-6);
    assert(fabs(beforeBox.size.height - afterBox.size.height) < 1e-6);
    assert(fabs(afterBox.size.width - 100.0) < 1e-6);
    assert(fabs(afterBox.size.height - 50.0) < 1e-6);
    CGPathRelease(mp);

    CGColorRef fill = CGColorCreateGenericRGB(0.2, 0.8, 0.4, 1.0);
    CGColorRef stroke = CGColorCreateGenericRGB(1.0, 0.5, 0.0, 0.75);
    layer.fillColor = fill;
    layer.strokeColor = stroke;
    CGColorRelease(fill);
    CGColorRelease(stroke);

    layer.lineWidth = 3.5;
    layer.miterLimit = 6.0;
    layer.lineCap = kCALineCapRound;
    layer.lineJoin = kCALineJoinBevel;
    layer.fillRule = kCAFillRuleEvenOdd;
    layer.strokeStart = 0.1;
    layer.strokeEnd = 0.9;
    layer.lineDashPattern = [NSArray arrayWithObjects:[NSNumber numberWithInt:4], [NSNumber numberWithInt:2], nil];
    layer.lineDashPhase = 1.5;

    KidoCAShapeState st;
    memset(&st, 0, sizeof(st));
    [layer kidoCopyShapeState:&st];
    assert(st.path == layer.path);
    assert(st.fillColor == layer.fillColor);
    assert(st.strokeColor == layer.strokeColor);
    assert(fabs(st.lineWidth - 3.5) < 1e-9);
    assert(fabs(st.miterLimit - 6.0) < 1e-9);
    assert(fabs(st.strokeStart - 0.1) < 1e-9);
    assert(fabs(st.strokeEnd - 0.9) < 1e-9);
    assert(fabs(st.lineDashPhase - 1.5) < 1e-9);
    assert(st.fillRule == kKidoFillEvenOdd);
    assert(st.lineCap == kKidoCapRound);
    assert(st.lineJoin == kKidoJoinBevel);
    assert(st.geometryGen > g0 + 5);

    /* Reset nullable properties cleanly */
    layer.path = NULL;
    layer.fillColor = NULL;
    layer.strokeColor = NULL;
    layer.lineCap = nil;
    layer.lineJoin = nil;
    layer.fillRule = nil;
    layer.lineDashPattern = nil;
    assert(layer.path == NULL);
    assert(layer.fillColor == NULL);
    assert(layer.strokeColor == NULL);
    assert([layer.lineCap isEqualToString:kCALineCapButt]);
    assert([layer.lineJoin isEqualToString:kCALineJoinMiter]);
    assert([layer.fillRule isEqualToString:kCAFillRuleNonZero]);

#if !__has_feature(objc_arc)
    [layer release];
#else
    layer = nil;
#endif

    /* Snapshot retains CG handles even after layer reset and deallocation */
    assert(st.path != NULL);
    CGRect snapBox = CGPathGetBoundingBox(st.path);
    assert(fabs(snapBox.size.width - 100.0) < 1e-6);
    assert(fabs(snapBox.size.height - 50.0) < 1e-6);
    assert(st.fillColor != NULL);
    assert(st.strokeColor != NULL);
    [CAShapeLayer kidoReleaseShapeState:&st];
    assert(st.path == NULL && st.fillColor == NULL && st.strokeColor == NULL);
    /* Second release is a safe no-op */
    KidoCAShapeStateRelease(&st);
}

static void
test_calayer_hierarchy_and_props(void)
{
    CALayer *root = [CALayer layer];
    CAShapeLayer *child = [CAShapeLayer layer];
    root.frame = CGRectMake(10.0, 20.0, 200.0, 100.0);
    assert(fabs(root.position.x - 110.0) < 1e-6);
    assert(fabs(root.position.y - 70.0) < 1e-6);
    root.opacity = 0.5f;
    root.cornerRadius = 8.0;
    root.masksToBounds = YES;
    CGColorRef bg = CGColorCreateGenericRGB(0.1, 0.1, 0.1, 1.0);
    root.backgroundColor = bg;
    CGColorRelease(bg);
    assert(root.backgroundColor != NULL);

    [root addSublayer:child];
    assert(child.superlayer == root);
    assert([[root sublayers] count] == 1);

    /* Self-assignment of sublayers must not UAF or drop child */
    NSArray *copySubs = [root sublayers];
    [root setSublayers:copySubs];
    assert(child.superlayer == root);
    assert([[root sublayers] count] == 1);
    Ivar subIvar = class_getInstanceVariable([CALayer class], "_sublayers");
    assert(subIvar != NULL);
    NSArray *rawSubs = (NSArray *)object_getIvar(root, subIvar);
    assert(rawSubs != nil);
    [root setSublayers:rawSubs];
    assert(child.superlayer == root);
    assert([[root sublayers] count] == 1);

    [child setNeedsDisplay];
    assert([child needsDisplay] == YES);
    assert([child kidoNeedsRasterize] == YES);
    [child displayIfNeeded];
    assert([child needsDisplay] == NO);
    [child removeFromSuperlayer];
    assert(child.superlayer == nil);
}

int
main(void)
{
    @autoreleasepool {
        test_shapelayer_defaults();
        test_shapelayer_path_copy_and_state();
        test_calayer_hierarchy_and_props();
    }
    printf("t_shapelayer (%s): PASS\n",
#if __has_feature(objc_arc)
           "ARC"
#else
           "MRC"
#endif
    );
    return 0;
}
