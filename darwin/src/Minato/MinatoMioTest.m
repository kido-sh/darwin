/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host ASan+UBSan -Werror unit & integration test suite for:
 * - MinatoCompositor (multi-window z-order, focus, scale_120 HiDPI, drag, hit-test)
 * - Unified Suisei semantic UI tree (#xxxx Base36 tags, since_rev diffs, stale target)
 * - MioServer MCP JSON-RPC 2.0 over LOCAL_PEERTOKEN-authenticated Yozora UDS
 */
#import <Foundation/Foundation.h>
#import "MinatoState.h"
#import "../Mio/MioServer.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

@interface MinatoCompositor (TestPrivate)
- (void)handleWindowChangeForPeer:(YozoraPeer *)peer windowState:(YozoraWindowState *)ws op:(uint16_t)op;
@end

static void pumpAll(MinatoCompositor *comp, YozoraClient *c1, YozoraClient *c2, int rounds)
{
    for (int i = 0; i < rounds; i++) {
        [comp pollYozoraTimeoutMs:5];
        if (c1 && c1.connected) [c1 pollEventsTimeoutMs:5];
        if (c2 && c2.connected) [c2 pollEventsTimeoutMs:5];
    }
}

static NSDictionary *callMCP(MioServer *mio, NSDictionary *req)
{
    NSError *err = nil;
    NSData *inData = [NSJSONSerialization dataWithJSONObject:req options:0 error:&err];
    assert(inData != nil && err == nil);
    NSData *outData = [mio handleJSONRPCData:inData];
    if (!outData)
        return nil;
    id obj = [NSJSONSerialization JSONObjectWithData:outData options:0 error:&err];
    assert([obj isKindOfClass:[NSDictionary class]] && err == nil);
    return (NSDictionary *)obj;
}

static NSString *extractTagForLabel(NSString *yaml, NSString *label)
{
    NSString *needle = [NSString stringWithFormat:@"\"%@\"", label];
    NSArray *lines = [yaml componentsSeparatedByString:@"\n"];
    for (NSString *line in lines) {
        if (![line containsString:needle])
            continue;
        NSRange hash = [line rangeOfString:@"#"];
        if (hash.location == NSNotFound)
            continue;
        NSString *tail = [line substringFromIndex:hash.location];
        NSRange sp = [tail rangeOfString:@" "];
        return (sp.location == NSNotFound) ? tail : [tail substringToIndex:sp.location];
    }
    return nil;
}

int main(void)
{
    @autoreleasepool {
        char sockBuf[128];
        snprintf(sockBuf, sizeof(sockBuf), "/tmp/kido-minato-test-%d.sock", (int)getpid());
        NSString *sockPath = [NSString stringWithUTF8String:sockBuf];

        /* 1. Start MinatoCompositor with 1.25x HiDPI (scale_120=150 -> 1600x1000 phys). */
        MinatoCompositor *comp = [[MinatoCompositor alloc] initWithSocketPath:sockPath
                                                                 logicalWidth:1280u
                                                                logicalHeight:800u
                                                                     scale120:YZ_SCALE_125X];
        assert(comp.physWidth == 1600u && comp.physHeight == 1000u);
        NSError *err = nil;
        assert([comp start:&err] && err == nil);

        /* 2. Connect Client A (3D shader window) and Client B (interactive HUD window). */
        YozoraClient *cliA = [[YozoraClient alloc] initWithAppID:@"sh.kido.demo.shader"];
        YozoraClient *cliB = [[YozoraClient alloc] initWithAppID:@"sh.kido.demo.hud"];
        assert([cliA connectToPath:sockPath error:&err] && err == nil);
        assert([cliB connectToPath:sockPath error:&err] && err == nil);

        __block uint32_t cliAConfigMoves = 0;
        __block yz_rect_t cliALastBounds = {0, 0, 0, 0};
        cliA.onWindowConfig = ^(uint32_t wid, yz_win_config_t cfg) {
            (void)wid;
            cliAConfigMoves++;
            cliALastBounds = cfg.logical_bounds;
        };

        __block uint32_t cliBInputClicks = 0;
        __block int32_t cliBClickLocalX = -1, cliBClickLocalY = -1;
        cliB.onInputEvent = ^(yz_input_ev_t ev) {
            if (ev.type == KMTL_IN_EV_BTN_DOWN) {
                cliBInputClicks++;
                cliBClickLocalX = ev.x_q16 >> 16;
                cliBClickLocalY = ev.y_q16 >> 16;
            }
        };

        pumpAll(comp, cliA, cliB, 8);
        assert(cliA.clientID != 0 && cliB.clientID != 0);
        assert(cliA.outputInfo.scale_120 == YZ_SCALE_125X);
        assert(cliA.outputInfo.phys_w == 1600u && cliA.outputInfo.phys_h == 1000u);

        /* Attach 128-bit IOSurface tokens & create windows. */
        uint8_t tokA[YZ_TOKEN_LEN], tokB[YZ_TOKEN_LEN];
        for (uint32_t i = 0; i < YZ_TOKEN_LEN; i++) {
            tokA[i] = (uint8_t)(0x10u + i);
            tokB[i] = (uint8_t)(0xB0u + i);
        }

        uint32_t surfA = [cliA createSurface];
        assert([cliA attachSurface:surfA token:tokA width:560 height:400
                       pixelFormat:80 bytesPerRow:2240 scale120:YZ_SCALE_125X
                      acquireEvent:0 acquireValue:0 releaseEvent:0 releaseValue:0]);
        assert([cliA commitSurface:surfA]);
        yz_win_config_t wcfgA;
        memset(&wcfgA, 0, sizeof(wcfgA));
        wcfgA.role = YZ_WIN_NORMAL;
        wcfgA.style_mask = YZ_STYLE_TITLED | YZ_STYLE_CLOSABLE | YZ_STYLE_RESIZABLE;
        wcfgA.surface_id = surfA;
        wcfgA.logical_bounds = (yz_rect_t){ 60, 80, 560, 428 };
        wcfgA.scale_120 = YZ_SCALE_125X;
        uint32_t winA = [cliA createWindowWithConfig:wcfgA];
        assert([cliA setWindowTitle:@"Aurora 3D Metal" forWindow:winA]);

        uint32_t surfB = [cliB createSurface];
        assert([cliB attachSurface:surfB token:tokB width:500 height:360
                       pixelFormat:80 bytesPerRow:2000 scale120:YZ_SCALE_125X
                      acquireEvent:0 acquireValue:0 releaseEvent:0 releaseValue:0]);
        assert([cliB commitSurface:surfB]);
        yz_win_config_t wcfgB;
        memset(&wcfgB, 0, sizeof(wcfgB));
        wcfgB.role = YZ_WIN_NORMAL;
        wcfgB.style_mask = YZ_STYLE_TITLED | YZ_STYLE_CLOSABLE;
        wcfgB.surface_id = surfB;
        wcfgB.logical_bounds = (yz_rect_t){ 500, 140, 500, 388 };
        wcfgB.scale_120 = YZ_SCALE_125X;
        uint32_t winB = [cliB createWindowWithConfig:wcfgB];
        assert([cliB setWindowTitle:@"Minato Control HUD" forWindow:winB]);

        /* Publish Suisei semantic UI trees for both clients. */
        SuiseiDocument *docA = [[SuiseiDocument alloc] initWithAppID:@"sh.kido.demo.shader" windowID:winA];
        [docA upsertNodeWithParent:0ULL role:SUISEI_ROLE_CANVAS identifier:nil
                             label:@"Aurora 3D Canvas" value:@"frame=1" key:@"canvas_3d"
                            states:SUISEI_ST_READY actions:SUISEI_ACT_FOCUS
                            bounds:(suisei_rect_t){0, 0, 560, 400}];
        assert([cliA pushSemanticDiff:[docA commitRevision]]);

        SuiseiDocument *docB = [[SuiseiDocument alloc] initWithAppID:@"sh.kido.demo.hud" windowID:winB];
        uint64_t btnBID = [docB upsertNodeWithParent:0ULL role:SUISEI_ROLE_BUTTON identifier:nil
                                               label:@"Boost Counter" value:@"0" key:@"boost_btn"
                                              states:SUISEI_ST_READY
                                             actions:SUISEI_ACT_PRESS | SUISEI_ACT_FOCUS
                                              bounds:(suisei_rect_t){40, 220, 200, 64}];
        uint64_t lblBID = [docB upsertNodeWithParent:0ULL role:SUISEI_ROLE_LABEL identifier:nil
                                               label:@"Counter" value:@"0" key:@"counter_lbl"
                                              states:SUISEI_ST_READY actions:0u
                                              bounds:(suisei_rect_t){40, 120, 420, 48}];
        (void)lblBID;
        assert([cliB pushSemanticDiff:[docB commitRevision]]);

        __block int counterVal = 0;
        __unsafe_unretained YozoraClient *weakCliB = cliB;
        cliB.onSemanticAction = ^(yz_sem_action_t act, NSString *val) {
            (void)val;
            suisei_status_t st = [docB validateActionTarget:act.sem_id action:act.action expectedRev:act.expected_rev];
            if (st == SUISEI_OK && act.sem_id == btnBID) {
                counterVal++;
                NSString *vStr = [NSString stringWithFormat:@"%d", counterVal];
                [docB upsertNodeWithParent:0ULL role:SUISEI_ROLE_BUTTON identifier:nil
                                     label:@"Boost Counter" value:vStr key:@"boost_btn"
                                    states:SUISEI_ST_READY
                                   actions:SUISEI_ACT_PRESS | SUISEI_ACT_FOCUS
                                    bounds:(suisei_rect_t){40, 220, 200, 64}];
                [docB upsertNodeWithParent:0ULL role:SUISEI_ROLE_LABEL identifier:nil
                                     label:@"Counter" value:vStr key:@"counter_lbl"
                                    states:SUISEI_ST_READY actions:0u
                                    bounds:(suisei_rect_t){40, 120, 420, 48}];
                [weakCliB pushSemanticDiff:[docB commitRevision]];
            }
            yz_sem_result_t res = {
                .status = (int32_t)st,
                .window_id = act.window_id,
                .sem_id = act.sem_id,
                .current_rev = docB.rev,
            };
            [weakCliB replySemanticResult:res];
        };

        pumpAll(comp, cliA, cliB, 8);
        assert([comp windowsOrdered].count == 2u);
        MinatoWindow *mwA = [comp windowForClientID:cliA.clientID clientWinID:winA];
        MinatoWindow *mwB = [comp windowForClientID:cliB.clientID clientWinID:winB];
        assert(mwA != nil && mwB != nil);
        assert(mwB.focused && mwB.zOrder == 1u && mwA.zOrder == 0u);

        /* 3. Verify VirtioMetal raw input ring drag + click routing. */
        /* Drag Window A via its titlebar (x=200, y=92) by (+80, +45). */
        kmtl_input_event_t evDown = {.timestamp_ns = 1000, .type = KMTL_IN_EV_BTN_DOWN, .code = 0,
                                     .x_q16 = 200 << 16, .y_q16 = 92 << 16};
        kmtl_input_event_t evMove = {.timestamp_ns = 2000, .type = KMTL_IN_EV_PTR_MOVE, .code = 0,
                                     .x_q16 = 280 << 16, .y_q16 = 137 << 16};
        kmtl_input_event_t evUp   = {.timestamp_ns = 3000, .type = KMTL_IN_EV_BTN_UP, .code = 0,
                                     .x_q16 = 280 << 16, .y_q16 = 137 << 16};
        [comp processInputEvent:evDown];
        assert(comp.dragging && mwA.focused && mwA.zOrder == 1u);
        [comp processInputEvent:evMove];
        [comp processInputEvent:evUp];
        assert(!comp.dragging);
        assert(mwA.logicalBounds.x == 140 && mwA.logicalBounds.y == 125);
        pumpAll(comp, cliA, cliB, 4);
        assert(cliAConfigMoves >= 1u && cliALastBounds.x == 140 && cliALastBounds.y == 125);

        /* Click inside Client B's content area at (750, 300): raises B & forwards local (250, 132). */
        kmtl_input_event_t clickB = {.timestamp_ns = 4000, .type = KMTL_IN_EV_BTN_DOWN, .code = 0,
                                     .x_q16 = 750 << 16, .y_q16 = 300 << 16};
        [comp processInputEvent:clickB];
        pumpAll(comp, cliA, cliB, 4);
        assert(mwB.focused && cliBInputClicks == 1u);
        assert(cliBClickLocalX == 250 && cliBClickLocalY == (300 - (140 + kMnTitlebarH)));

        /* Record FPS telemetry samples. */
        for (int i = 0; i < 10; i++)
            [comp recordFrameDurationMs:16.5 + (double)(i % 3) * 0.1];
        assert(comp.telemetry.frames_composited == 10u);
        assert(comp.telemetry.fps > 55.0 && comp.telemetry.fps < 65.0);

        /* 4. Connect Mio OS-level MCP Server over Yozora UDS (LOCAL_PEERTOKEN authenticated). */
        comp.onActionWaitPump = ^{
            [cliA pollEventsTimeoutMs:2];
            [cliB pollEventsTimeoutMs:2];
        };
        MioServer *mio = [[MioServer alloc] initWithSocketPath:sockPath];
        mio.onWaitPump = ^{
            [comp pollYozoraTimeoutMs:2];
            [cliA pollEventsTimeoutMs:2];
            [cliB pollEventsTimeoutMs:2];
        };
        assert([mio connect:&err] && err == nil);
        assert(mio.client.verifiedPID == getpid());

        /* MCP initialize + notifications/initialized + tools/list. */
        NSDictionary *initResp = callMCP(mio, @{@"jsonrpc": @"2.0", @"id": @1, @"method": @"initialize", @"params": @{}});
        assert([initResp[@"result"][@"serverInfo"][@"name"] isEqualToString:@"mio"]);
        NSDictionary *notifResp = callMCP(mio, @{@"jsonrpc": @"2.0", @"method": @"notifications/initialized"});
        assert(notifResp == nil);

        NSDictionary *listResp = callMCP(mio, @{@"jsonrpc": @"2.0", @"id": @2, @"method": @"tools/list"});
        NSArray *tools = listResp[@"result"][@"tools"];
        assert(tools.count == 3u);

        /* MCP desktop_windows. */
        NSDictionary *winResp = callMCP(mio, @{
            @"jsonrpc": @"2.0", @"id": @3, @"method": @"tools/call",
            @"params": @{@"name": @"desktop_windows", @"arguments": @{}}
        });
        assert(![winResp[@"result"][@"isError"] boolValue]);
        NSDictionary *winStruct = winResp[@"result"][@"structuredContent"];
        NSArray *winArr = winStruct[@"windows"];
        assert(winArr.count == 2u);
        assert([winStruct[@"output"][@"scale_120"] unsignedIntValue] == YZ_SCALE_125X);
        assert([winArr[0][@"surface_token"] length] == 32u);

        /* MCP desktop_inspect (full snapshot). */
        NSDictionary *insp1 = callMCP(mio, @{
            @"jsonrpc": @"2.0", @"id": @4, @"method": @"tools/call",
            @"params": @{@"name": @"desktop_inspect", @"arguments": @{}}
        });
        assert(![insp1[@"result"][@"isError"] boolValue]);
        uint64_t rev1 = [insp1[@"result"][@"rev"] unsignedLongLongValue];
        NSString *yaml1 = insp1[@"result"][@"content"][0][@"text"];
        assert([yaml1 containsString:@"Aurora 3D Metal"]);
        assert([yaml1 containsString:@"Minato Control HUD"]);
        assert([yaml1 containsString:@"Boost Counter"]);

        NSString *winATag = extractTagForLabel(yaml1, @"Aurora 3D Metal");
        NSString *boostTag = extractTagForLabel(yaml1, @"Boost Counter");
        assert(winATag.length == 5u && [winATag hasPrefix:@"#"]);
        assert(boostTag.length == 5u && [boostTag hasPrefix:@"#"]);

        /* MCP desktop_act: move Window A to (100, 90) by #xxxx tag! */
        NSDictionary *moveResp = callMCP(mio, @{
            @"jsonrpc": @"2.0", @"id": @5, @"method": @"tools/call",
            @"params": @{
                @"name": @"desktop_act",
                @"arguments": @{@"tag": winATag, @"action": @"move", @"x": @100, @"y": @90}
            }
        });
        assert(![moveResp[@"result"][@"isError"] boolValue]);
        assert(mwA.logicalBounds.x == 100 && mwA.logicalBounds.y == 90);
        assert(mwA.focused);

        /* MCP desktop_act: invoke Boost Counter button in Client B by #xxxx tag! */
        NSDictionary *pressResp = callMCP(mio, @{
            @"jsonrpc": @"2.0", @"id": @6, @"method": @"tools/call",
            @"params": @{
                @"name": @"desktop_act",
                @"arguments": @{@"tag": boostTag, @"action": @"press"}
            }
        });
        assert(![pressResp[@"result"][@"isError"] boolValue]);
        assert(counterVal == 1);

        /* MCP desktop_inspect with since_rev=rev1 -> compact incremental diff! */
        NSDictionary *inspDiff = callMCP(mio, @{
            @"jsonrpc": @"2.0", @"id": @7, @"method": @"tools/call",
            @"params": @{@"name": @"desktop_inspect", @"arguments": @{@"since_rev": @(rev1)}}
        });
        NSString *yamlDiff = inspDiff[@"result"][@"content"][0][@"text"];
        NSString *sinceNeedle = [NSString stringWithFormat:@"since_rev: %llu\n", (unsigned long long)rev1];
        assert([yamlDiff containsString:sinceNeedle]);
        assert([yamlDiff containsString:@"val=\"1\""]);

        /* MCP desktop_act with stale/unknown #zzzz tag -> clean STALE_TARGET error. */
        NSDictionary *staleResp = callMCP(mio, @{
            @"jsonrpc": @"2.0", @"id": @8, @"method": @"tools/call",
            @"params": @{@"name": @"desktop_act", @"arguments": @{@"tag": @"#zzzz", @"action": @"press"}}
        });
        assert([staleResp[@"result"][@"isError"] boolValue]);
        assert([staleResp[@"result"][@"structuredContent"][@"status"] intValue] == SUISEI_ERR_STALE_TARGET);

        /* 4b. Tahoe full-content window + zero-copy child subsurface + Mio key injection! */
        uint32_t focusedBeforeSub = comp.focusedWindowID;
        assert(focusedBeforeSub == mwB.globalID);
        uint32_t subSurf = [cliB createSurface];
        assert(subSurf != 0u);
        yz_win_config_t subCfg;
        memset(&subCfg, 0, sizeof(subCfg));
        subCfg.role = YZ_WIN_NORMAL;
        subCfg.style_mask = YZ_STYLE_BORDERLESS;
        subCfg.flags = YZ_WIN_FLAG_NO_SHADOW | YZ_WIN_FLAG_SUBSURFACE;
        subCfg.parent_win_id = winB;
        subCfg.surface_id = subSurf;
        subCfg.logical_bounds = (yz_rect_t){ 300, 0, 820, 620 };
        subCfg.scale_120 = YZ_SCALE_2X;
        uint32_t subWin = [cliB createWindowWithConfig:subCfg];
        assert(subWin != 0u);
        pumpAll(comp, cliA, cliB, 6);

        assert([comp windowsOrdered].count == 2u); /* Subsurface NOT in top-level windowsOrdered */
        assert([comp subsurfacesForParent:mwB].count == 1u);
        assert(comp.focusedWindowID == focusedBeforeSub); /* Subsurface NEVER steals focus! */
        BOOL hitSubTitle = NO;
        MinatoWindow *hitParent = [comp hitTestX:(mwB.logicalBounds.x + 320)
                                               y:(mwB.logicalBounds.y + 40)
                                   outInTitlebar:&hitSubTitle];
        assert(hitParent == mwB); /* Subsurface is hit-transparent! */

        __block uint16_t rxKeyCode = 0u;
        __block int rxKeyDowns = 0;
        cliA.onInputEvent = ^(yz_input_ev_t ev) {
            if (ev.type == KMTL_IN_EV_KEY_DOWN) {
                rxKeyCode = ev.code;
                rxKeyDowns++;
            }
        };
        NSDictionary *keyResp = callMCP(mio, @{
            @"jsonrpc": @"2.0", @"id": @9, @"method": @"tools/call",
            @"params": @{
                @"name": @"desktop_act",
                @"arguments": @{@"tag": winATag, @"action": @"key", @"code": @51, @"flags": @0}
            }
        });
        assert(![keyResp[@"result"][@"isError"] boolValue]);
        pumpAll(comp, cliA, cliB, 6);
        assert(rxKeyDowns == 1 && rxKeyCode == 51u);

        /* 4c. Mio key action with missing or non-numeric code returns SUISEI_ERR_INVAL;
         * moveWindowID: on subsurface returns NO. */
        NSDictionary *badKey1 = callMCP(mio, @{
            @"jsonrpc": @"2.0", @"id": @10, @"method": @"tools/call",
            @"params": @{
                @"name": @"desktop_act",
                @"arguments": @{@"tag": winATag, @"action": @"key"}
            }
        });
        assert([badKey1[@"result"][@"isError"] boolValue]);
        assert([badKey1[@"result"][@"structuredContent"][@"status"] intValue] == SUISEI_ERR_INVAL);
        NSDictionary *badKey2 = callMCP(mio, @{
            @"jsonrpc": @"2.0", @"id": @11, @"method": @"tools/call",
            @"params": @{
                @"name": @"desktop_act",
                @"arguments": @{@"tag": winATag, @"action": @"key", @"code": @"oops"}
            }
        });
        assert([badKey2[@"result"][@"isError"] boolValue]);
        assert([badKey2[@"result"][@"structuredContent"][@"status"] intValue] == SUISEI_ERR_INVAL);

        MinatoWindow *subMw = [comp subsurfacesForParent:mwB].firstObject;
        assert(subMw != nil);
        assert(![comp moveWindowID:subMw.globalID toX:10 y:10]);

        /* 4d. Invalid subsurface creation & flag flips rejected by compositor! */
        /* Cross-peer parent: create a window on cliA with clientWinID absent from cliB. */
        yz_win_config_t extraACfg = wcfgA;
        extraACfg.logical_bounds = (yz_rect_t){ 40, 60, 200, 150 };
        uint32_t winA2 = [cliA createWindowWithConfig:extraACfg];
        uint32_t winA3 = [cliA createWindowWithConfig:extraACfg];
        pumpAll(comp, cliA, cliB, 6);
        yz_win_config_t crossSubCfg = subCfg;
        crossSubCfg.parent_win_id = winA3; /* Exists on cliA, NOT on cliB! */
        (void)[cliB createWindowWithConfig:crossSubCfg];
        /* Subsurface-of-subsurface (parent=subWin) must be rejected. */
        yz_win_config_t nestedSubCfg = subCfg;
        nestedSubCfg.parent_win_id = subWin;
        (void)[cliB createWindowWithConfig:nestedSubCfg];
        /* Missing parent (99999) and STATUS_ITEM | SUBSURFACE must be rejected. */
        yz_win_config_t orphanSubCfg = subCfg;
        orphanSubCfg.parent_win_id = 99999u;
        (void)[cliB createWindowWithConfig:orphanSubCfg];
        yz_win_config_t siSubCfg = subCfg;
        siSubCfg.role = YZ_WIN_STATUS_ITEM;
        (void)[cliB createWindowWithConfig:siSubCfg];
        /* Attempting to flip normal winB into subsurface via WIN_CONFIG must be rejected. */
        yz_win_config_t flipWinB = wcfgB;
        flipWinB.flags |= YZ_WIN_FLAG_SUBSURFACE;
        flipWinB.parent_win_id = winA3;
        assert([cliB updateWindowConfig:flipWinB forWindow:winB]);
        /* Attempting to clear subsurface flag on subWin via WIN_CONFIG must be rejected. */
        yz_win_config_t unSubCfg = subCfg;
        unSubCfg.flags = 0u;
        assert([cliB updateWindowConfig:unSubCfg forWindow:subWin]);
        pumpAll(comp, cliA, cliB, 6);
        assert([comp windowsOrdered].count == 4u);
        assert([comp subsurfacesOrdered].count == 1u);
        assert(![mwB isSubsurface] && [subMw isSubsurface]);
        assert([cliA destroyWindow:winA2]);
        assert([cliA destroyWindow:winA3]);
        pumpAll(comp, cliA, cliB, 6);
        assert([comp windowsOrdered].count == 2u);

        /* Direct duplicate WIN_CREATE guard inside MinatoCompositor. */
        YozoraPeer *peerB = [comp.server peerForClientID:mwB.clientID];
        YozoraWindowState *wsDup = [[YozoraWindowState alloc] init];
        wsDup.windowID = winB;
        yz_win_config_t dupCfgB = wcfgB;
        dupCfgB.logical_bounds.w = 1234;
        wsDup.config = dupCfgB;
        [comp handleWindowChangeForPeer:peerB windowState:wsDup op:YZ_OP_WIN_CREATE];
        assert(mwB.logicalBounds.w != 1234);
#if !__has_feature(objc_arc)
        [wsDup release];
#endif

        /* 4e. Full-content titled header 56pt drag vs click, borderless close guard,
         * and peer-disconnect single-fire onWindowDestroyed! */
        yz_win_config_t fcCfg;
        memset(&fcCfg, 0, sizeof(fcCfg));
        fcCfg.role = YZ_WIN_NORMAL;
        fcCfg.style_mask = YZ_STYLE_TITLED | YZ_STYLE_CLOSABLE | YZ_STYLE_FULL_CONTENT;
        fcCfg.logical_bounds = (yz_rect_t){ 200, 100, 500, 400 };
        uint32_t fcWin = [cliB createWindowWithConfig:fcCfg];
        assert(fcWin != 0u);
        yz_win_config_t blFcCfg = fcCfg;
        blFcCfg.style_mask = YZ_STYLE_BORDERLESS | YZ_STYLE_CLOSABLE | YZ_STYLE_FULL_CONTENT;
        blFcCfg.logical_bounds = (yz_rect_t){ 220, 120, 300, 200 };
        uint32_t blFcWin = [cliB createWindowWithConfig:blFcCfg];
        assert(blFcWin != 0u);
        pumpAll(comp, cliA, cliB, 6);
        MinatoWindow *mwFc = [comp windowForClientID:mwB.clientID clientWinID:fcWin];
        MinatoWindow *mwBlFc = [comp windowForClientID:mwB.clientID clientWinID:blFcWin];
        assert(mwFc != nil && mwBlFc != nil);

        /* Clicking floating close coordinates on borderless full-content window must NOT close it. */
        [comp focusWindowID:mwBlFc.globalID];
        [comp synthesizeClickAtX:(mwBlFc.logicalBounds.x + 24) y:(mwBlFc.logicalBounds.y + 28)];
        assert([comp windowForGlobalID:mwBlFc.globalID] == mwBlFc);
        assert([comp closeWindowID:mwBlFc.globalID]);

        /* Dragging full-content titled window from top 56pt unified header band moves it. */
        [comp focusWindowID:mwFc.globalID];
        int32_t fcX0 = mwFc.logicalBounds.x;
        int32_t fcY0 = mwFc.logicalBounds.y;
        kmtl_input_event_t dEv;
        memset(&dEv, 0, sizeof(dEv));
        dEv.type = KMTL_IN_EV_BTN_DOWN;
        dEv.x_q16 = (fcX0 + 180) << 16;
        dEv.y_q16 = (fcY0 + 24) << 16;
        [comp processInputEvent:dEv];
        dEv.type = KMTL_IN_EV_PTR_MOVE;
        dEv.x_q16 = (fcX0 + 220) << 16;
        dEv.y_q16 = (fcY0 + 54) << 16;
        [comp processInputEvent:dEv];
        dEv.type = KMTL_IN_EV_BTN_UP;
        [comp processInputEvent:dEv];
        assert(mwFc.logicalBounds.x == fcX0 + 40 && mwFc.logicalBounds.y == fcY0 + 30);
        assert([comp closeWindowID:mwFc.globalID]);

        /* 5. Disconnect Client A -> compositor cleans up window cleanly. */
        [cliA disconnect];
        pumpAll(comp, nil, cliB, 6);
        assert([comp windowsOrdered].count == 1u);

        /* Disconnecting Client B (parent + subsurface) fires onWindowDestroyed ONCE per window! */
        NSMutableDictionary *destroyCounts = [NSMutableDictionary dictionary];
        comp.onWindowDestroyed = ^(MinatoWindow *dw) {
            NSNumber *k = @(dw.globalID);
            NSUInteger c = [destroyCounts[k] unsignedIntegerValue];
            destroyCounts[k] = @(c + 1u);
        };
        uint32_t mwBGid = mwB.globalID;
        uint32_t subGid = subMw.globalID;
        [cliB disconnect];
        pumpAll(comp, nil, nil, 6);
        assert([comp windowsOrdered].count == 0u);
        assert([comp subsurfacesOrdered].count == 0u);
        assert([destroyCounts[@(mwBGid)] unsignedIntegerValue] == 1u);
        assert([destroyCounts[@(subGid)] unsignedIntegerValue] == 1u);

        printf("MinatoMioTest: PASS (scale_120=%u drag=(140,125)->(100,90) winA=%s btnB=%s counter=%d rev=%llu->%llu stale=OK)\n",
               comp.scale120, winATag.UTF8String, boostTag.UTF8String, counterVal,
               (unsigned long long)rev1, (unsigned long long)comp.unifiedDoc.rev);

        [mio disconnect];
        [cliB disconnect];
        [comp stop];

#if !__has_feature(objc_arc)
        [mio release];
        [docA release];
        [docB release];
        [cliA release];
        [cliB release];
        [comp release];
#endif
    }
    return 0;
}
