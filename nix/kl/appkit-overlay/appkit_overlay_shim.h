/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef KIDO_APPKIT_OVERLAY_SHIM_H
#define KIDO_APPKIT_OVERLAY_SHIM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

@import Foundation;
@import CoreGraphics;

typedef struct NSEdgeInsets {
    CGFloat top;
    CGFloat left;
    CGFloat bottom;
    CGFloat right;
} NSEdgeInsets;

NS_ASSUME_NONNULL_BEGIN

@interface NSResponder : NSObject
@end

@interface NSColor : NSObject
+ (NSColor *)colorWithSRGBRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)clearColor;
+ (NSColor *)blackColor;
+ (NSColor *)whiteColor;
@end

@interface NSView : NSResponder
@property CGRect frame;
@property CGRect bounds;
@end

@interface NSViewController : NSResponder
@property (strong) NSView *view;
@end

@interface NSWindow : NSResponder
@end

@interface NSApplication : NSResponder
+ (NSApplication *)sharedApplication;
- (void)run;
- (void)terminate:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END

#endif /* KIDO_APPKIT_OVERLAY_SHIM_H */
