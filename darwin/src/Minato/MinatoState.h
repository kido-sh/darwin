/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Minato v0 compositor state: multi-window z-order manager, scale_120 HiDPI
 * geometry, raw input routing & window drag, unified Suisei semantic
 * UI tree, and authenticated Mio control RPC over Yozora UDS.
 */
#pragma once

#import <Foundation/Foundation.h>
#import "../Frameworks/Suisei/suisei_ir.h"
#import "../Frameworks/Yozora/YozoraServer.h"
#include "../Frameworks/Metal/kmtl_proto.h"

enum {
    kMnMenubarH      = 26,
    kMnTitlebarH     = 28,
    kMnBorderPx      = 1,
    kMnMinWinW       = 120,
    kMnMinWinH       = 80,
    kMnMinFreeWinDim = 16,
    kMnPopupW        = 210,
    kMnPopupRowH     = 24,
    kMnPopupSepH     = 9,
    kMnPopupPadY     = 6,
    kMnCloseBtnX     = 18,
    kMnCloseBtnY     = 14,
    kMnCloseBtnR     = 8,
    kMnFrameHistCap  = 256u,
    kMnActWaitMs     = 250,
    kMnActPollStepMs = 2,
};

typedef struct minato_telemetry {
    uint64_t frames_composited;
    double fps;
    double avg_frame_ms;
    double p50_frame_ms;
    double p99_frame_ms;
    uint32_t input_tier;
    uint64_t input_events;
    uint64_t input_coalesced;
} minato_telemetry_t;

@interface MinatoWindow : NSObject
@property (nonatomic) uint32_t globalID;
@property (nonatomic) uint32_t clientID;
@property (nonatomic) uint32_t clientWinID;
@property (nonatomic) uint32_t parentClientWinID;
@property (nonatomic) uint32_t surfaceID;
@property (nonatomic) pid_t peerPID;
@property (nonatomic) uid_t peerEUID;
@property (nonatomic, copy) NSString *appID;
@property (nonatomic, copy) NSString *title;
@property (nonatomic) yz_rect_t logicalBounds;
@property (nonatomic) uint32_t styleMask;
@property (nonatomic) uint32_t role;
@property (nonatomic) uint32_t winFlags;
@property (nonatomic) int32_t windowLevel;
@property (nonatomic) uint32_t scale120;
@property (nonatomic) uint32_t zOrder;
@property (nonatomic) BOOL focused;
@property (nonatomic) BOOL visible;
@property (nonatomic) BOOL hasSurface;
@property (nonatomic) uint32_t surfPhysW;
@property (nonatomic) uint32_t surfPhysH;
@property (nonatomic) uint32_t surfPixelFormat;
@property (nonatomic) uint32_t surfBytesPerRow;
@property (nonatomic) uint64_t commitCount;
@property (nonatomic) uint64_t tokenVersion;
@property (nonatomic, retain) id importedTexture;
@property (nonatomic) uint64_t importedTokenVersion;
@property (nonatomic, copy) NSArray *menuItems;

- (const uint8_t *)surfaceTokenBytes;
- (void)setSurfaceTokenBytes:(const uint8_t [YZ_TOKEN_LEN])token;
- (NSString *)surfaceTokenHex;
- (int32_t)titlebarHeight;
- (yz_rect_t)contentBounds;
- (BOOL)isBorderless;
- (BOOL)isTransparent;
- (BOOL)hasShadow;
- (BOOL)isMovableByBackground;
- (BOOL)isStatusItem;
- (BOOL)isSubsurface;
- (BOOL)isFullContent;
@end

@interface MinatoCompositor : NSObject
@property (nonatomic, readonly) YozoraServer *server;
@property (nonatomic, readonly) SuiseiDocument *unifiedDoc;
@property (nonatomic, readonly) uint32_t logicalWidth;
@property (nonatomic, readonly) uint32_t logicalHeight;
@property (nonatomic, readonly) uint32_t physWidth;
@property (nonatomic, readonly) uint32_t physHeight;
@property (nonatomic, readonly) uint32_t scale120;
@property (nonatomic, readonly) uint32_t focusedWindowID;
@property (nonatomic, readonly) int32_t pointerX;
@property (nonatomic, readonly) int32_t pointerY;
@property (nonatomic, readonly) BOOL dragging;
@property (nonatomic, readonly) BOOL needsComposite;
@property (nonatomic, readonly) uint32_t activePopupWindowID;
@property (nonatomic, readonly) yz_rect_t activePopupRect;
@property (nonatomic, readonly) int32_t hoveredPopupIndex;
@property (nonatomic, readonly) minato_telemetry_t telemetry;
@property (nonatomic, copy) void (^onWindowDestroyed)(MinatoWindow *window);
@property (nonatomic, copy) void (^onActionWaitPump)(void);

- (instancetype)initWithSocketPath:(NSString *)socketPath
                      logicalWidth:(uint32_t)logicalW
                     logicalHeight:(uint32_t)logicalH
                          scale120:(uint32_t)scale120;

- (BOOL)start:(NSError **)errorOut;
- (void)stop;
- (NSUInteger)pollYozoraTimeoutMs:(int)timeoutMs;

/* Window management (windowsOrdered returns bottom-to-top z-order). */
- (NSArray *)windowsOrdered;
- (NSArray *)statusItemsOrdered;
- (NSArray *)subsurfacesOrdered;
- (NSArray *)subsurfacesForParent:(MinatoWindow *)parent;
- (NSArray *)activePopupItems;
- (void)dismissActivePopup;
- (MinatoWindow *)windowForGlobalID:(uint32_t)globalID;
- (MinatoWindow *)windowForClientID:(uint32_t)clientID clientWinID:(uint32_t)clientWinID;
- (BOOL)focusWindowID:(uint32_t)globalID;
- (BOOL)moveWindowID:(uint32_t)globalID toX:(int32_t)x y:(int32_t)y;
- (BOOL)closeWindowID:(uint32_t)globalID;
- (MinatoWindow *)hitTestX:(int32_t)x y:(int32_t)y outInTitlebar:(BOOL *)outTitlebar;

/* VirtioMetal raw input ring event ingestion (KMTL_OP_POLL_INPUT). */
- (void)recordInputMetaTier:(uint32_t)tier coalesced:(uint64_t)coalesced;
- (void)processInputEvent:(kmtl_input_event_t)ev;
- (void)synthesizeClickAtX:(int32_t)x y:(int32_t)y;
- (void)synthesizeKeyCode:(uint16_t)code flags:(uint32_t)flags;

/* Notify clients of completed compositor frame. */
- (void)notifyFramePresentedTimeNs:(uint64_t)presentNs;
- (void)recordFrameDurationMs:(double)frameMs;
- (void)clearNeedsComposite;

/* Unified Suisei tree & Mio control query entrypoints. */
- (void)rebuildUnifiedSemanticTree;
- (NSDictionary *)handleMioRequestDict:(NSDictionary *)req fromPeer:(YozoraPeer *)peer;
@end
