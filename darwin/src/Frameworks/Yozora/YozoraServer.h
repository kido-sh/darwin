/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#import <Foundation/Foundation.h>
#import <mach/message.h>
#import "../Suisei/suisei_ir.h"
#include "yozora_proto.h"

@interface YozoraSurfaceState : NSObject
@property (nonatomic) uint32_t surfaceID;
@property (nonatomic) BOOL hasAttached;
@property (nonatomic) yz_surf_attach_t attached;
@property (nonatomic) yz_surf_attach_t pendingAttach;
@property (nonatomic) BOOL hasPendingAttach;
@property (nonatomic) uint32_t pendingDamageCount;
@property (nonatomic) uint32_t committedDamageCount;
@property (nonatomic) uint64_t commitCount;
- (const yz_rect_t *)committedDamageRects;
- (void)addPendingDamageRects:(const yz_rect_t *)rects count:(uint32_t)count;
- (void)commitPending;
@end

@interface YozoraMenuItemState : NSObject
@property (nonatomic) uint32_t itemID;
@property (nonatomic) uint32_t parentID;
@property (nonatomic) uint32_t flags;
@property (nonatomic) uint32_t keyMods;
@property (nonatomic, copy) NSString *keyEquiv;
@property (nonatomic, copy) NSString *title;
@end

@interface YozoraWindowState : NSObject
@property (nonatomic) uint32_t windowID;
@property (nonatomic) yz_win_config_t config;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSArray *menuItems;
@end

@interface YozoraPeer : NSObject
@property (nonatomic, readonly) uint32_t clientID;
@property (nonatomic, readonly) int fd;
@property (nonatomic, readonly) BOOL authenticated;
@property (nonatomic, readonly) audit_token_t auditToken;
@property (nonatomic, readonly) pid_t peerPID;
@property (nonatomic, readonly) uid_t peerEUID;
@property (nonatomic, readonly) gid_t peerEGID;
@property (nonatomic, copy, readonly) NSString *appID;
/* Per-connection private object namespaces. */
@property (nonatomic, readonly) NSDictionary *surfaces;
@property (nonatomic, readonly) NSDictionary *windows;
@property (nonatomic, readonly) NSDictionary *semanticDocs;
@property (nonatomic, copy, readonly) NSString *lastClipboardUTI;
@property (nonatomic, copy, readonly) NSData *lastClipboardData;
@property (nonatomic, readonly) yz_ime_anchor_t lastIMEAnchor;
@property (nonatomic, readonly) NSUInteger menuItemCount;
@property (nonatomic, readonly) BOOL hasSemanticResult;
@property (nonatomic, readonly) yz_sem_result_t lastSemanticResult;
@end

@interface YozoraServer : NSObject
@property (nonatomic, copy, readonly) NSString *socketPath;
@property (nonatomic, readonly) BOOL running;
@property (nonatomic) yz_output_info_t primaryOutput;
@property (nonatomic) yz_appear_t appearance;

@property (nonatomic, copy) void (^onSurfaceCommit)(YozoraPeer *peer, YozoraSurfaceState *surface);
@property (nonatomic, copy) void (^onSurfaceDestroy)(YozoraPeer *peer, uint32_t surfaceID);
@property (nonatomic, copy) void (^onWindowChange)(YozoraPeer *peer, YozoraWindowState *window, uint16_t op);
@property (nonatomic, copy) void (^onMenuUpdate)(YozoraPeer *peer, uint32_t windowID, NSArray *items);
@property (nonatomic, copy) void (^onPeerDisconnect)(YozoraPeer *peer);
@property (nonatomic, copy) void (^onSemanticDiff)(YozoraPeer *peer, SuiseiDocument *doc, SuiseiDiff *diff);
@property (nonatomic, copy) void (^onSemanticResult)(YozoraPeer *peer, yz_sem_result_t result);
@property (nonatomic, copy) void (^onSemanticQuery)(YozoraPeer *peer, uint32_t reqID, NSData *payload);

- (instancetype)initWithSocketPath:(NSString *)path;
- (BOOL)start:(NSError **)errorOut;
- (void)stop;

/* Pump readable client sockets once (timeoutMs = 0 for non-blocking poll). */
- (NSUInteger)pollOnceTimeoutMs:(int)timeoutMs;

- (NSArray *)connectedPeers;
- (YozoraPeer *)peerForClientID:(uint32_t)clientID;

/* Compositor -> Client framed pushes (bounded per-client queue enforced). */
- (BOOL)sendOutputInfo:(yz_output_info_t)info toPeer:(YozoraPeer *)peer;
- (BOOL)sendFrameDone:(yz_surf_frame_done_t)done surfaceID:(uint32_t)surfID toPeer:(YozoraPeer *)peer;
- (BOOL)sendInputEvent:(yz_input_ev_t)ev toPeer:(YozoraPeer *)peer;
- (BOOL)sendIMEPreedit:(NSString *)text
              windowID:(uint32_t)winID
                cursor:(uint32_t)cursor
              selStart:(uint32_t)selStart
                selEnd:(uint32_t)selEnd
             candCount:(uint16_t)candCount
                toPeer:(YozoraPeer *)peer;
- (BOOL)sendIMECommit:(NSString *)text windowID:(uint32_t)winID toPeer:(YozoraPeer *)peer;
- (BOOL)sendAppearance:(yz_appear_t)appear toPeer:(YozoraPeer *)peer;
- (BOOL)sendWindowConfig:(yz_win_config_t)cfg windowID:(uint32_t)winID toPeer:(YozoraPeer *)peer;
- (BOOL)sendMenuInvoke:(uint32_t)itemID windowID:(uint32_t)winID toPeer:(YozoraPeer *)peer;
- (BOOL)sendSemanticAction:(yz_sem_action_t)act value:(NSString *)val toPeer:(YozoraPeer *)peer;
- (BOOL)sendSemanticReply:(NSData *)payload reqID:(uint32_t)reqID toPeer:(YozoraPeer *)peer;
@end
