/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#import <Foundation/Foundation.h>
#import "../Suisei/suisei_ir.h"
#include "yozora_proto.h"

@interface YozoraClient : NSObject
@property (nonatomic, readonly) BOOL connected;
@property (nonatomic, readonly) uint32_t clientID;
@property (nonatomic, readonly) pid_t verifiedPID;
@property (nonatomic, readonly) uid_t verifiedEUID;
@property (nonatomic, readonly) yz_output_info_t outputInfo;
@property (nonatomic, readonly) BOOL hasOutputInfo;
@property (nonatomic, readonly) yz_appear_t appearance;
@property (nonatomic, readonly) BOOL hasAppearance;

@property (nonatomic, copy) void (^onOutputInfo)(yz_output_info_t info);
@property (nonatomic, copy) void (^onFrameDone)(uint32_t surfaceID, yz_surf_frame_done_t done);
@property (nonatomic, copy) void (^onInputEvent)(yz_input_ev_t ev);
@property (nonatomic, copy) void (^onIMEPreedit)(uint32_t winID, NSString *text, uint32_t cursor, uint16_t candCount);
@property (nonatomic, copy) void (^onIMECommit)(uint32_t winID, NSString *text);
@property (nonatomic, copy) void (^onAppearance)(yz_appear_t appear);
@property (nonatomic, copy) void (^onWindowConfig)(uint32_t winID, yz_win_config_t config);
@property (nonatomic, copy) void (^onMenuInvoke)(uint32_t winID, uint32_t itemID);
@property (nonatomic, copy) void (^onSemanticAction)(yz_sem_action_t act, NSString *value);
@property (nonatomic, copy) void (^onSemanticReply)(uint32_t reqID, NSData *payload);

- (instancetype)initWithAppID:(NSString *)appID;
- (BOOL)connectToPath:(NSString *)socketPath error:(NSError **)errorOut;
- (BOOL)connectFromEnvironment:(NSError **)errorOut;
- (void)disconnect;

/* Pump incoming server frames (timeoutMs = 0 for non-blocking poll). */
- (NSUInteger)pollEventsTimeoutMs:(int)timeoutMs;

/* Surface domain. */
- (uint32_t)createSurface;
- (BOOL)destroySurface:(uint32_t)surfaceID;
- (BOOL)attachSurface:(uint32_t)surfaceID
                token:(const uint8_t [YZ_TOKEN_LEN])token
                width:(uint32_t)width
               height:(uint32_t)height
          pixelFormat:(uint32_t)pixelFormat
          bytesPerRow:(uint32_t)bytesPerRow
             scale120:(uint32_t)scale120
         acquireEvent:(uint64_t)acquireEventID
         acquireValue:(uint64_t)acquireValue
         releaseEvent:(uint64_t)releaseEventID
         releaseValue:(uint64_t)releaseValue;
- (BOOL)damageSurface:(uint32_t)surfaceID rects:(const yz_rect_t *)rects count:(uint32_t)count;
- (BOOL)commitSurface:(uint32_t)surfaceID;

/* Window domain. */
- (uint32_t)createWindowWithConfig:(yz_win_config_t)config;
- (BOOL)updateWindowConfig:(yz_win_config_t)config forWindow:(uint32_t)windowID;
- (BOOL)setWindowTitle:(NSString *)title forWindow:(uint32_t)windowID;
- (BOOL)destroyWindow:(uint32_t)windowID;

/* Menu domain. */
- (BOOL)setMenuItems:(const yz_menu_item_t *)items
              titles:(NSArray *)titles
               count:(uint32_t)count
           forWindow:(uint32_t)windowID;

/* IME & Data domains. */
- (BOOL)sendIMEAnchor:(yz_rect_t)caretRect forWindow:(uint32_t)windowID;
- (BOOL)offerClipboardUTI:(NSString *)uti data:(NSData *)payload;

/* Semantic (Suisei IR) domain. */
- (BOOL)pushSemanticDiff:(SuiseiDiff *)diff;
- (BOOL)replySemanticResult:(yz_sem_result_t)result;
- (uint32_t)sendSemanticQuery:(NSData *)payload;
@end
