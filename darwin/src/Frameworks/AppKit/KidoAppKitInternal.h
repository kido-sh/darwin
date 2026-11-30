/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#define KIDO_IOSURFACE_NO_APPLE_ALIAS 1
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import "../SkyLight/Headers/SkyLight.h"
#import "../IOSurface/IOSurface.h"
#import "../Suisei/suisei_ir.h"
#import "../Yozora/YozoraClient.h"
#include "../Metal/kmtl_proto.h"
#import "Headers/AppKit.h"

#if __has_feature(objc_arc)
#define KAK_RETAIN(x) (x)
#define KAK_RELEASE(x) ((void)(x))
#define KAK_AUTORELEASE(x) (x)
#define KAK_SUPER_DEALLOC() do {} while (0)
#else
#define KAK_RETAIN(x) [(x) retain]
#define KAK_RELEASE(x) [(x) release]
#define KAK_AUTORELEASE(x) [(x) autorelease]
#define KAK_SUPER_DEALLOC() [super dealloc]
#endif

@interface NSObject (KidoAKMetalSPI)
- (BOOL)kidoSupportsIOSurface;
- (BOOL)kidoExportTexture:(id)texture outInfo:(struct kmtl_iosurface_info *)outInfo;
@end

/* Shared CoreText label rendering helper (implemented in KidoAKView.m). */
void KidoAKDrawCTText(CGContextRef ctx,
                      NSString *text,
                      NSFont *font,
                      NSColor *color,
                      NSRect rect,
                      NSTextAlignment align);

/* Parse standard AppKit nib rect/size/point geometry strings ("{{x, y}, {w, h}}", "{w, h}"). */
BOOL KidoAKParseNibRectString(NSString *str, NSRect *outRect);
BOOL KidoAKParseNibSizeString(NSString *str, NSSize *outSize);
BOOL KidoAKParseNibPointString(NSString *str, NSPoint *outPoint);

/* Internal helpers across AppKit translation units. */

@interface NSEvent (KidoInternal)
+ (NSEvent *)kidoEventFromYozora:(yz_input_ev_t)ev window:(NSWindow *)win;
@end

@interface UIFontDescriptor (KidoInternal)
- (instancetype)initWithCTFontDescriptor:(CTFontDescriptorRef)ctDesc;
@end

@interface NSView (KidoInternal)
- (void)kidoSetSuperview:(NSView *)sv;
- (void)kidoSetWindow:(NSWindow *)win;
- (void)kidoDrawRecursiveInContext:(CGContextRef)ctx;
- (void)kidoCollectHostedMetalViews:(NSMutableArray *)outViews;
- (void)kidoMarkWindowNeedsComposite;
@end

@interface NSWindow (KidoInternal)
@property (nonatomic, readonly) CGSWindowID kidoCGSWindowID;
@property (nonatomic, readonly) uint32_t kidoYozoraWindowID;
@property (nonatomic, readonly) SuiseiDocument *kidoSuiseiDocument;
- (void)kidoConfigureYozoraRole:(uint32_t)role;
- (void)kidoMarkNeedsComposite;
- (void)kidoCompositeIfNeeded;
- (void)kidoPublishSemanticTree;
- (void)kidoHandleYozoraWindowConfig:(yz_win_config_t)cfg;
- (void)kidoHandleSemanticAction:(yz_sem_action_t)act value:(NSString *)val;
- (void)kidoSetKeyWindowFlag:(BOOL)isKey;
- (void)kidoNotifyHostedMetalPresented;
- (void)kidoWillRemoveView:(NSView *)view;
- (void)kidoAttachContentViewControllerViewIfNeeded;
@end

@interface NSMenu (KidoInternal)
- (void)kidoSyncToYozoraWindow:(uint32_t)yzWinID;
- (BOOL)kidoInvokeItemID:(uint32_t)itemID;
@end

@interface NSStatusBar (KidoInternal)
- (void)kidoUpdateStatusItems;
- (BOOL)kidoHandleMenuInvoke:(uint32_t)itemID forYozoraWindow:(uint32_t)yzWinID;
@end

@interface NSStoryboard (KidoInternal)
@property (nonatomic, readonly, copy) NSString *kidoStoryboardDirectory;
- (BOOL)kidoInstantiateMainMenu;
@end

@interface NSViewController (KidoInternal)
- (void)kidoSetExternalObjectsTable:(NSDictionary *)table;
- (void)kidoSetNibName:(NSString *)nibName;
@end

void KidoAKDetachConstraintsForView(NSView *view);

@interface NSApplication (KidoInternal)
- (void)kidoRegisterWindow:(NSWindow *)win;
- (void)kidoUnregisterWindow:(NSWindow *)win;
- (void)kidoSetKeyWindow:(NSWindow *)win;
- (void)kidoEnsureYozoraCallbacks;
- (void)kidoSyncMainMenuToWindow:(uint32_t)yzWinID;
- (void)kidoHandleMenuInvoke:(uint32_t)itemID forYozoraWindow:(uint32_t)yzWinID;
- (void)kidoPumpOnceTimeoutMs:(int)timeoutMs;
- (void)kidoDrainMainQueueAndRunLoopMode:(NSRunLoopMode)mode maxWaitMs:(int)waitMs;
@end

/* Hosted CAMetalLayer subview swapchain manager (zero conflicts with Minato display). */
@interface KidoAKMetalHost : NSObject
+ (void)installHooksOnce;
+ (void)hookCommandBufferClassForTesting:(Class)cls;
+ (void)bindLayer:(CAMetalLayer *)layer toView:(NSView *)view window:(NSWindow *)window;
+ (void)unbindLayer:(CAMetalLayer *)layer;
+ (BOOL)isLayerHosted:(CAMetalLayer *)layer;
+ (id<MTLTexture>)latestTextureForLayer:(CAMetalLayer *)layer;
+ (id<MTLTexture>)latestTextureForLayer:(CAMetalLayer *)layer
                           outWaitEvent:(id *)outEvent
                           outWaitValue:(uint64_t *)outValue;
+ (void)updateHostedLayerGeometry:(CAMetalLayer *)layer view:(NSView *)view scale:(CGFloat)scale;
@end
