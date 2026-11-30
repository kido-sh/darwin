/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host-runnable End-to-End integration test for Yozora/IOSurface/Suisei desktop stack:
 * - Clean-room IOSurface.framework (properties, lock/use-count, 128-bit token & XPC bridge)
 * - Real UDS YozoraServer + YozoraClient with Darwin LOCAL_PEERTOKEN (audit_token_t) auth
 * - Rational scale_120=150 (1.25x) + uncapped 240Hz (4166667 ns) VRR + Display P3 + EDR
 * - Zero-copy 128-bit IOSurface capability token + MTLSharedEvent acquire/release sync
 * - Window roles/tiling/safeAreaInsets, Menu, Appearance, Clipboard UTI, Input + CJK IME
 * - Per-connection private object namespace isolation across two concurrent clients
 * - Suisei Semantic UI IR incremental diffs (since_rev), #xxxx Base36 IDs, stale target, MCP YAML
 */
#define KIDO_IOSURFACE_NO_APPLE_ALIAS 1
#import "../IOSurface/IOSurface.h"
#import "../Suisei/suisei_ir.h"
#import "YozoraClient.h"
#import "YozoraServer.h"

#include <assert.h>
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

_Static_assert(sizeof(yz_frame_hdr_t) == 24, "yz_frame_hdr_t ABI");
_Static_assert(sizeof(yz_hello_t) == 64, "yz_hello_t ABI");
_Static_assert(sizeof(yz_welcome_t) == 32, "yz_welcome_t ABI");
_Static_assert(sizeof(yz_output_info_t) == 64, "yz_output_info_t ABI");
_Static_assert(sizeof(yz_surf_attach_t) == 72, "yz_surf_attach_t ABI");
_Static_assert(sizeof(yz_surf_frame_done_t) == 32, "yz_surf_frame_done_t ABI");
_Static_assert(sizeof(yz_win_config_t) == 64, "yz_win_config_t ABI");
_Static_assert(sizeof(yz_menu_item_t) == 32, "yz_menu_item_t ABI");
_Static_assert(sizeof(yz_input_ev_t) == 40, "yz_input_ev_t ABI");
_Static_assert(sizeof(yz_appear_t) == 72, "yz_appear_t ABI");
_Static_assert(sizeof(yz_sem_action_t) == 32, "yz_sem_action_t ABI");
_Static_assert(sizeof(yz_sem_result_t) == 24, "yz_sem_result_t ABI");
_Static_assert(sizeof(suisei_diff_hdr_t) == 32, "suisei_diff_hdr_t ABI");
_Static_assert(sizeof(suisei_op_rec_t) == 56, "suisei_op_rec_t ABI");

static BOOL sendRawFrame(int fd, uint16_t domain, uint16_t op, uint32_t objID,
                         const void *payload, uint32_t payLen)
{
    yz_frame_hdr_t hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.magic = YZ_MAGIC;
    hdr.version = YZ_PROTO_VER;
    hdr.domain = domain;
    hdr.op = op;
    hdr.obj_id = objID;
    hdr.payload_len = payLen;
    if (write(fd, &hdr, sizeof(hdr)) != (ssize_t)sizeof(hdr))
        return NO;
    if (payLen > 0u && payload) {
        if (write(fd, payload, payLen) != (ssize_t)payLen)
            return NO;
    }
    return YES;
}

static void pumpBoth(YozoraServer *srv, YozoraClient *c1, YozoraClient *c2, int rounds)
{
    for (int i = 0; i < rounds; i++) {
        [srv pollOnceTimeoutMs:10];
        if (c1 && c1.connected) [c1 pollEventsTimeoutMs:10];
        if (c2 && c2.connected) [c2 pollEventsTimeoutMs:10];
    }
}

static BOOL isFourCharBase36Tag(NSString *tag)
{
    if (!tag || tag.length != 5)
        return NO;
    const char *s = tag.UTF8String;
    if (s[0] != '#')
        return NO;
    for (int i = 1; i < 5; i++) {
        if (!((s[i] >= '0' && s[i] <= '9') || (s[i] >= 'a' && s[i] <= 'z')))
            return NO;
    }
    return YES;
}

static void testIOSurfaceFramework(uint8_t outToken[KIDO_IOSURF_TOK_LEN])
{
    int32_t w = 1600, h = 1000, bpe = 4, pf = 0x42475241;
    CFNumberRef nw = CFNumberCreate(NULL, kCFNumberSInt32Type, &w);
    CFNumberRef nh = CFNumberCreate(NULL, kCFNumberSInt32Type, &h);
    CFNumberRef nb = CFNumberCreate(NULL, kCFNumberSInt32Type, &bpe);
    CFNumberRef np = CFNumberCreate(NULL, kCFNumberSInt32Type, &pf);
    const void *keys[4] = {kKidoIOSurfaceWidth, kKidoIOSurfaceHeight, kKidoIOSurfaceBytesPerElem, kKidoIOSurfacePixelFormat};
    const void *vals[4] = {nw, nh, nb, np};
    CFDictionaryRef props = CFDictionaryCreate(NULL, keys, vals, 4,
                                               &kCFTypeDictionaryKeyCallBacks,
                                               &kCFTypeDictionaryValueCallBacks);
    KidoIOSurfaceRef s = KidoIOSurfaceCreate(props);
    CFRelease(props);
    CFRelease(nw); CFRelease(nh); CFRelease(nb); CFRelease(np);
    assert(s != NULL);

    assert(KidoIOSurfaceGetWidth(s) == 1600);
    assert(KidoIOSurfaceGetHeight(s) == 1000);
    assert(KidoIOSurfaceGetPixelFormat(s) == 0x42475241u);
    assert(KidoIOSurfaceGetBytesPerRow(s) == 6400);
    assert(KidoIOSurfaceGetBytesPerElem(s) == 4);
    assert(KidoIOSurfaceGetAllocSize(s) == 6400000);
    assert(KidoIOSurfaceGetBaseAddress(s) != NULL);
    assert(KidoIOSurfaceGetID(s) != 0);

    uint32_t seed0 = 0, seed1 = 0;
    assert(KidoIOSurfaceLock(s, 0, &seed0) == 0);
    memset(KidoIOSurfaceGetBaseAddress(s), 0xAB, 64);
    assert(KidoIOSurfaceUnlock(s, 0, &seed1) == 0);
    assert(seed1 == seed0 + 1u);

    assert(!KidoIOSurfaceIsInUse(s));
    KidoIOSurfaceIncUseCount(s);
    assert(KidoIOSurfaceIsInUse(s));
    KidoIOSurfaceDecUseCount(s);
    assert(!KidoIOSurfaceIsInUse(s));

    /* Mint deterministic test capability token & round-trip through XPC envelope. */
    uint8_t tok[KIDO_IOSURF_TOK_LEN];
    for (uint32_t i = 0; i < KIDO_IOSURF_TOK_LEN; i++)
        tok[i] = (uint8_t)(0xA0u + i);
    assert(!KidoIOSurfaceHasToken(s));
    assert(KidoIOSurfaceSetToken(s, tok));
    assert(KidoIOSurfaceHasToken(s));

    void *xobj = KidoIOSurfaceCreateXPCObject(s);
    assert(xobj != NULL);
    KidoIOSurfaceRef imported = KidoIOSurfaceLookupFromXPC(xobj);
    assert(imported != NULL);
    assert(KidoIOSurfaceGetWidth(imported) == 1600);
    assert(KidoIOSurfaceGetHeight(imported) == 1000);
    assert(KidoIOSurfaceGetBytesPerRow(imported) == 6400);
    uint8_t gotTok[KIDO_IOSURF_TOK_LEN] = {0};
    assert(KidoIOSurfaceGetToken(imported, gotTok));
    assert(memcmp(gotTok, tok, KIDO_IOSURF_TOK_LEN) == 0);
    memcpy(outToken, tok, KIDO_IOSURF_TOK_LEN);

    KidoIOSurfaceReleaseXPCObject(xobj);
    KidoIOSurfaceRelease(imported);
    KidoIOSurfaceRelease(s);
}

int main(void)
{
    @autoreleasepool {
        typedef struct { uint8_t b[KIDO_IOSURF_TOK_LEN]; } yz_tok16_t;
        yz_tok16_t surfToken = {{0}};
        testIOSurfaceFramework(surfToken.b);

        char sockPath[128];
        snprintf(sockPath, sizeof(sockPath), "/tmp/kido-yz-e2e-%d.sock", (int)getpid());
        NSString *sockNS = [NSString stringWithUTF8String:sockPath];

        /* 1. Start real YozoraServer with 1.25x (scale_120=150) & 240Hz VRR + Display P3 + 2.0x EDR. */
        YozoraServer *server = [[YozoraServer alloc] initWithSocketPath:sockNS];
        yz_output_info_t outInfo;
        memset(&outInfo, 0, sizeof(outInfo));
        outInfo.output_id = 1u;
        outInfo.scale_120 = YZ_SCALE_125X; /* 150 -> 1.25x exact rational scale */
        outInfo.logical_w = 1280u;
        outInfo.logical_h = 800u;
        outInfo.phys_w = yz_scale_phys(1280u, YZ_SCALE_125X); /* 1600 */
        outInfo.phys_h = yz_scale_phys(800u, YZ_SCALE_125X);  /* 1000 */
        outInfo.min_frame_interval_ns = 4166667ULL;           /* 240 Hz */
        outInfo.max_frame_interval_ns = 20833333ULL;          /* 48 Hz VRR floor */
        outInfo.target_present_time_ns = 1000000000ULL;
        outInfo.vrr_enabled = 1u;
        outInfo.color_space = YZ_CS_DISPLAY_P3;
        outInfo.edr_headroom_milli = 2000u; /* 2.0x EDR headroom */
        assert(outInfo.phys_w == 1600u && outInfo.phys_h == 1000u);
        server.primaryOutput = outInfo;

        __block BOOL serverSawCommit = NO;
        __block uint64_t serverLastSemRev = 0;
        server.onSurfaceCommit = ^(YozoraPeer *peer, YozoraSurfaceState *surf) {
            (void)peer;
            serverSawCommit = YES;
            assert(surf.hasAttached);
            assert(memcmp(surf.attached.iosurface_token, surfToken.b, YZ_TOKEN_LEN) == 0);
            assert(surf.attached.width == 1600u && surf.attached.height == 1000u);
            assert(surf.attached.scale_120 == YZ_SCALE_125X);
            assert(surf.attached.acquire_event_id == 101ULL && surf.attached.acquire_value == 7ULL);
            assert(surf.attached.release_event_id == 102ULL && surf.attached.release_value == 8ULL);
            assert(surf.committedDamageCount == 2u);
        };
        server.onSemanticDiff = ^(YozoraPeer *peer, SuiseiDocument *doc, SuiseiDiff *diff) {
            (void)peer;
            (void)diff;
            serverLastSemRev = doc.rev;
        };

        NSError *err = nil;
        assert([server start:&err] && err == nil);

        /* 2. Connect Client 1 (via YOZORA_DISPLAY env!) & Client 2 (namespace isolation check). */
        setenv(YZ_ENV_DISPLAY, sockPath, 1);
        YozoraClient *client = [[YozoraClient alloc] initWithAppID:@"sh.kido.settings"];
        assert([client connectFromEnvironment:&err] && err == nil);

        YozoraClient *client2 = [[YozoraClient alloc] initWithAppID:@"sh.kido.other"];
        assert([client2 connectToPath:sockNS error:&err] && err == nil);

        __block BOOL gotFrameDone = NO;
        __block yz_surf_frame_done_t frameDoneRec = {0};
        __block NSUInteger gotInputCount = 0;
        __block NSString *gotPreedit = nil;
        __block uint16_t gotCands = 0;
        __block NSString *gotCommit = nil;

        client.onFrameDone = ^(uint32_t sid, yz_surf_frame_done_t done) {
            assert(sid == 1u);
            gotFrameDone = YES;
            frameDoneRec = done;
        };
        client.onInputEvent = ^(yz_input_ev_t ev) {
            assert(ev.timestamp_ns >= 5000000ULL);
            gotInputCount++;
        };
        client.onIMEPreedit = ^(uint32_t winID, NSString *text, uint32_t cursor, uint16_t cands) {
            (void)winID; (void)cursor;
            gotPreedit = [text copy];
            gotCands = cands;
        };
        client.onIMECommit = ^(uint32_t winID, NSString *text) {
            (void)winID;
            gotCommit = [text copy];
        };

        pumpBoth(server, client, client2, 8);

        /* 3. Verify Darwin LOCAL_PEERTOKEN auth + OUTPUT (scale_120=150, 240Hz) + APPEARANCE. */
        assert(client.clientID != 0 && client2.clientID != 0 && client.clientID != client2.clientID);
        assert(client.verifiedPID == getpid());
        assert(client.verifiedEUID == geteuid());
        YozoraPeer *peer1 = [server peerForClientID:client.clientID];
        assert(peer1 != nil && peer1.authenticated);
        assert(peer1.peerPID == getpid() && peer1.peerEUID == geteuid());
        assert([peer1.appID isEqualToString:@"sh.kido.settings"]);

        assert(client.hasOutputInfo);
        assert(client.outputInfo.scale_120 == 150u);
        assert(client.outputInfo.phys_w == 1600u && client.outputInfo.phys_h == 1000u);
        assert(client.outputInfo.min_frame_interval_ns == 4166667ULL);
        assert(client.outputInfo.vrr_enabled == 1u);
        assert(client.outputInfo.color_space == YZ_CS_DISPLAY_P3);
        assert(client.outputInfo.edr_headroom_milli == 2000u);
        assert(client.hasAppearance);
        assert(client.appearance.color_scheme == YZ_SCHEME_DARK);

        /* 4. SURFACE attach (128-bit IOSurface token + MTLSharedEvent sync) + damage + commit + frame done. */
        uint32_t surf1 = [client createSurface];
        uint32_t surf2 = [client2 createSurface];
        assert(surf1 == 1u && surf2 == 1u); /* Per-connection private object namespace! */

        assert([client attachSurface:surf1
                               token:surfToken.b
                               width:1600u
                              height:1000u
                         pixelFormat:0x42475241u
                         bytesPerRow:6400u
                            scale120:YZ_SCALE_125X
                        acquireEvent:101ULL
                        acquireValue:7ULL
                        releaseEvent:102ULL
                        releaseValue:8ULL]);
        yz_rect_t dmg[2] = {{0, 0, 1600, 64}, {100, 200, 320, 240}};
        assert([client damageSurface:surf1 rects:dmg count:2u]);
        assert([client commitSurface:surf1]);
        pumpBoth(server, client, client2, 6);

        assert(serverSawCommit);
        YozoraPeer *peer2 = [server peerForClientID:client2.clientID];
        YozoraSurfaceState *p2Surf = peer2.surfaces[@(1u)];
        assert(p2Surf != nil && !p2Surf.hasAttached); /* Client 2's obj_id=1 untouched by Client 1! */

        yz_surf_frame_done_t fd = {
            .target_present_time_ns = 1004166667ULL,
            .min_frame_interval_ns = 4166667ULL,
            .release_value = 8ULL,
        };
        assert([server sendFrameDone:fd surfaceID:surf1 toPeer:peer1]);
        pumpBoth(server, client, client2, 4);
        assert(gotFrameDone && frameDoneRec.min_frame_interval_ns == 4166667ULL && frameDoneRec.release_value == 8ULL);

        /* 5. WINDOW + MENU + DATA (UTI clipboard) + INPUT + CJK IME. */
        yz_win_config_t wcfg;
        memset(&wcfg, 0, sizeof(wcfg));
        wcfg.role = YZ_WIN_NORMAL;
        wcfg.style_mask = YZ_STYLE_TITLED | YZ_STYLE_CLOSABLE | YZ_STYLE_RESIZABLE;
        wcfg.tiled = YZ_TILED_LEFT;
        wcfg.surface_id = surf1;
        wcfg.logical_bounds = (yz_rect_t){0, 0, 1280, 800};
        wcfg.phys_w = 1600u;
        wcfg.phys_h = 1000u;
        wcfg.scale_120 = YZ_SCALE_125X;
        wcfg.safe_insets = (yz_insets_t){28, 0, 0, 0};
        uint32_t winID = [client createWindowWithConfig:wcfg];
        assert(winID != 0);
        assert([client setWindowTitle:@"Minato Settings" forWindow:winID]);

        yz_menu_item_t mitems[2];
        memset(mitems, 0, sizeof(mitems));
        mitems[0].item_id = 1u; mitems[0].flags = YZ_MENU_ENABLED | YZ_MENU_SUBMENU;
        mitems[1].item_id = 2u; mitems[1].parent_id = 1u; mitems[1].flags = YZ_MENU_ENABLED;
        strlcpy(mitems[1].key_equiv, "s", sizeof(mitems[1].key_equiv));
        NSArray *menuTitles = @[@"File", @"Save"];
        assert([client setMenuItems:mitems titles:menuTitles count:2u forWindow:winID]);

        NSData *clipData = [@"hello-yozora" dataUsingEncoding:NSUTF8StringEncoding];
        assert([client offerClipboardUTI:@"public.utf8-plain-text" data:clipData]);
        yz_rect_t caret = {24, 60, 2, 18};
        assert([client sendIMEAnchor:caret forWindow:winID]);
        pumpBoth(server, client, client2, 6);

        YozoraWindowState *ws = peer1.windows[@(winID)];
        assert(ws != nil && [ws.title isEqualToString:@"Minato Settings"]);
        assert(ws.config.tiled == YZ_TILED_LEFT && ws.config.safe_insets.top == 28u);
        assert(peer1.menuItemCount == 2u);
        assert([peer1.lastClipboardUTI isEqualToString:@"public.utf8-plain-text"]);
        assert([peer1.lastClipboardData isEqualToData:clipData]);
        assert(peer1.lastIMEAnchor.caret_rect.x == 24 && peer1.lastIMEAnchor.caret_rect.y == 60);

        yz_input_ev_t kev = {.timestamp_ns = 5000000ULL, .window_id = winID, .type = 1, .code = 13};
        yz_input_ev_t mev = {.timestamp_ns = 5400000ULL, .window_id = winID, .type = 4, .dx_q16 = 65536};
        assert([server sendInputEvent:kev toPeer:peer1]);
        assert([server sendInputEvent:mev toPeer:peer1]);
        /* Test real multi-byte UTF-8 CJK IME preedit + commit using ASCII hex escapes. */
        NSString *cjkCommit = [NSString stringWithUTF8String:"\xE6\x97\xA5\xE6\x9C\xAC\xE8\xAA\x9E"];
        assert([server sendIMEPreedit:@"nihongo" windowID:winID cursor:7 selStart:0 selEnd:7 candCount:5 toPeer:peer1]);
        assert([server sendIMECommit:cjkCommit windowID:winID toPeer:peer1]);
        pumpBoth(server, client, client2, 6);
        assert(gotInputCount == 2u);
        assert([gotPreedit isEqualToString:@"nihongo"] && gotCands == 5u);
        assert([gotCommit isEqualToString:cjkCommit]);

        /* 6. SUISEI Semantic UI IR: rev 1 snapshot -> rev 2 incremental diff -> stale target -> MCP YAML! */
        SuiseiDocument *clientDoc = [[SuiseiDocument alloc] initWithAppID:@"sh.kido.settings" windowID:winID];
        uint64_t rootID = [clientDoc upsertNodeWithParent:0
                                                     role:SUISEI_ROLE_WINDOW
                                               identifier:@"main"
                                                    label:@"Minato Settings"
                                                    value:nil
                                                      key:nil
                                                   states:SUISEI_ST_READY
                                                  actions:SUISEI_ACT_CLOSE
                                                   bounds:(suisei_rect_t){0, 0, 1280, 800}];
        uint64_t saveID = [clientDoc upsertNodeWithParent:rootID
                                                     role:SUISEI_ROLE_BUTTON
                                               identifier:@"save_btn"
                                                    label:@"Save"
                                                    value:nil
                                                      key:nil
                                                   states:SUISEI_ST_READY
                                                  actions:SUISEI_ACT_PRESS | SUISEI_ACT_FOCUS
                                                   bounds:(suisei_rect_t){1160, 748, 96, 32}];
        uint64_t searchID = [clientDoc upsertNodeWithParent:rootID
                                                       role:SUISEI_ROLE_TEXT_FIELD
                                                 identifier:nil /* Auto 4-char Base36 #xxxx! */
                                                      label:@"Search"
                                                      value:@""
                                                        key:@"search_input"
                                                     states:SUISEI_ST_READY | SUISEI_ST_FOCUSED
                                                    actions:SUISEI_ACT_FOCUS | SUISEI_ACT_SET_VALUE
                                                     bounds:(suisei_rect_t){20, 56, 320, 28}];
        uint64_t bannerID = [clientDoc upsertNodeWithParent:rootID
                                                       role:SUISEI_ROLE_STATUS
                                                 identifier:nil
                                                      label:@"Update Banner"
                                                      value:nil
                                                        key:@"banner"
                                                     states:SUISEI_ST_READY
                                                    actions:0
                                                     bounds:(suisei_rect_t){20, 16, 400, 24}];

        NSString *searchTag = [clientDoc shortTagForID:searchID];
        assert(isFourCharBase36Tag(searchTag));
        assert([[clientDoc shortTagForID:saveID] isEqualToString:@"#save_btn"]);

        SuiseiDiff *diff1 = [clientDoc commitRevision];
        assert(diff1.sinceRev == 0 && diff1.rev == 1 && diff1.ops.count == 4);
        assert([client pushSemanticDiff:diff1]);
        pumpBoth(server, client, client2, 6);
        assert(serverLastSemRev == 1ULL);

        /* Mutate search field -> busy + value="kido", remove banner -> commit rev 2 incremental diff! */
        uint64_t searchID2 = [clientDoc upsertNodeWithParent:rootID
                                                        role:SUISEI_ROLE_TEXT_FIELD
                                                  identifier:nil
                                                       label:@"Search"
                                                       value:@"kido"
                                                         key:@"search_input"
                                                      states:SUISEI_ST_BUSY | SUISEI_ST_FOCUSED
                                                     actions:SUISEI_ACT_FOCUS | SUISEI_ACT_SET_VALUE
                                                      bounds:(suisei_rect_t){20, 56, 320, 28}];
        assert(searchID2 == searchID); /* Stable semantic ID survives sibling removal & value update! */
        assert([clientDoc removeNode:bannerID]);

        SuiseiDiff *diff2 = [clientDoc commitRevision];
        assert(diff2.sinceRev == 1 && diff2.rev == 2 && diff2.ops.count == 2); /* Only 1 upsert + 1 remove! */
        assert([client pushSemanticDiff:diff2]);
        pumpBoth(server, client, client2, 6);
        assert(serverLastSemRev == 2ULL);

        SuiseiDocument *mirror = peer1.semanticDocs[@(winID)];
        assert(mirror != nil && mirror.rev == 2ULL);
        assert([mirror nodeForID:bannerID] == nil);
        assert([[mirror nodeForID:searchID].value isEqualToString:@"kido"]);
        assert(([mirror nodeForID:searchID].states & SUISEI_ST_BUSY) != 0);
        assert([[mirror shortTagForID:searchID] isEqualToString:searchTag]);

        /* Verify compact MCP YAML serialization (full snapshot + incremental since_rev diff). */
        NSString *yamlFull = [mirror toMCPYAML];
        NSString *yamlDiff = [mirror diffToMCPYAML:[mirror diffSinceRev:1ULL]];
        assert([yamlFull containsString:@"rev: 2\n"]);
        assert([yamlFull containsString:@"#save_btn"]);
        assert([yamlFull containsString:searchTag]);
        assert([yamlFull containsString:@"val=\"kido\""]);
        assert([yamlDiff containsString:@"since_rev: 1\nrev: 2\n"]);
        assert([yamlDiff containsString:@"remove #"]);

        /* Verify SEM_ACTION -> STALE_TARGET safety when targeting removed bannerID! */
        __unsafe_unretained YozoraClient *weakClient = client;
        client.onSemanticAction = ^(yz_sem_action_t act, NSString *val) {
            (void)val;
            suisei_status_t st = [clientDoc validateActionTarget:act.sem_id
                                                          action:act.action
                                                     expectedRev:act.expected_rev];
            yz_sem_result_t res = {
                .status = (int32_t)st,
                .window_id = act.window_id,
                .sem_id = act.sem_id,
                .current_rev = clientDoc.rev,
            };
            assert([weakClient replySemanticResult:res]);
        };

        yz_sem_action_t staleAct = {
            .sem_id = bannerID,
            .expected_rev = 1ULL,
            .window_id = winID,
            .action = SUISEI_ACT_PRESS,
        };
        assert([server sendSemanticAction:staleAct value:nil toPeer:peer1]);
        pumpBoth(server, client, client2, 6);
        assert(peer1.hasSemanticResult);
        assert(peer1.lastSemanticResult.status == SUISEI_ERR_STALE_TARGET);
        assert(peer1.lastSemanticResult.current_rev == 2ULL);

        /* 7. Subsurface, duplicate WIN_CREATE, and role-transition validation! */
        {
            int rfd = socket(AF_UNIX, SOCK_STREAM, 0);
            assert(rfd >= 0);
            struct sockaddr_un raddr;
            memset(&raddr, 0, sizeof(raddr));
            raddr.sun_family = AF_UNIX;
            strlcpy(raddr.sun_path, sockPath, sizeof(raddr.sun_path));
            assert(connect(rfd, (struct sockaddr *)&raddr, sizeof(raddr)) == 0);
            yz_hello_t rhello;
            memset(&rhello, 0, sizeof(rhello));
            rhello.proto_ver = YZ_PROTO_VER;
            strlcpy(rhello.app_id, "sh.kido.rawsec", sizeof(rhello.app_id));
            assert(sendRawFrame(rfd, YZ_DOM_CORE, YZ_OP_HELLO, 0u, &rhello, sizeof(rhello)));
            pumpBoth(server, client, client2, 4);

            YozoraPeer *rawPeer = nil;
            for (YozoraPeer *p in [server connectedPeers]) {
                if ([p.appID isEqualToString:@"sh.kido.rawsec"])
                    rawPeer = p;
            }
            assert(rawPeer != nil);

            /* Create valid parent window id=100 and status item id=101. */
            yz_win_config_t pCfg;
            memset(&pCfg, 0, sizeof(pCfg));
            pCfg.role = YZ_WIN_NORMAL;
            pCfg.style_mask = YZ_STYLE_TITLED | YZ_STYLE_CLOSABLE;
            pCfg.logical_bounds = (yz_rect_t){ 20, 40, 640, 480 };
            assert(sendRawFrame(rfd, YZ_DOM_WINDOW, YZ_OP_WIN_CREATE, 100u, &pCfg, sizeof(pCfg)));
            yz_win_config_t siCfg;
            memset(&siCfg, 0, sizeof(siCfg));
            siCfg.role = YZ_WIN_STATUS_ITEM;
            siCfg.logical_bounds = (yz_rect_t){ 0, 0, 28, 28 };
            assert(sendRawFrame(rfd, YZ_DOM_WINDOW, YZ_OP_WIN_CREATE, 101u, &siCfg, sizeof(siCfg)));
            pumpBoth(server, client, client2, 4);
            assert(rawPeer.windows[@100] != nil && rawPeer.windows[@101] != nil);

            /* Duplicate WIN_CREATE on id=100 must be rejected (bounds unchanged). */
            yz_win_config_t dupCfg = pCfg;
            dupCfg.logical_bounds.w = 999;
            assert(sendRawFrame(rfd, YZ_DOM_WINDOW, YZ_OP_WIN_CREATE, 100u, &dupCfg, sizeof(dupCfg)));
            /* Subsurface flag flip via WIN_CONFIG on normal window id=100 must be rejected. */
            yz_win_config_t flipCfg = pCfg;
            flipCfg.flags = YZ_WIN_FLAG_SUBSURFACE;
            flipCfg.parent_win_id = 100u;
            assert(sendRawFrame(rfd, YZ_DOM_WINDOW, YZ_OP_WIN_CONFIG, 100u, &flipCfg, sizeof(flipCfg)));
            /* STATUS_ITEM | SUBSURFACE must be rejected (id=102). */
            yz_win_config_t badCombo = siCfg;
            badCombo.flags = YZ_WIN_FLAG_SUBSURFACE;
            badCombo.parent_win_id = 100u;
            assert(sendRawFrame(rfd, YZ_DOM_WINDOW, YZ_OP_WIN_CREATE, 102u, &badCombo, sizeof(badCombo)));
            /* Subsurface with parent=0 (id=103), self-parent (id=104), missing parent (id=105),
             * status-item parent (id=106) must all be rejected. */
            yz_win_config_t subBad;
            memset(&subBad, 0, sizeof(subBad));
            subBad.role = YZ_WIN_NORMAL;
            subBad.flags = YZ_WIN_FLAG_SUBSURFACE;
            subBad.parent_win_id = 0u;
            assert(sendRawFrame(rfd, YZ_DOM_WINDOW, YZ_OP_WIN_CREATE, 103u, &subBad, sizeof(subBad)));
            subBad.parent_win_id = 104u;
            assert(sendRawFrame(rfd, YZ_DOM_WINDOW, YZ_OP_WIN_CREATE, 104u, &subBad, sizeof(subBad)));
            subBad.parent_win_id = 9999u;
            assert(sendRawFrame(rfd, YZ_DOM_WINDOW, YZ_OP_WIN_CREATE, 105u, &subBad, sizeof(subBad)));
            subBad.parent_win_id = 101u;
            assert(sendRawFrame(rfd, YZ_DOM_WINDOW, YZ_OP_WIN_CREATE, 106u, &subBad, sizeof(subBad)));
            /* Valid subsurface (id=107, parent=100) must succeed; subsurface-of-subsurface (id=108) rejected. */
            yz_win_config_t subGood = subBad;
            subGood.parent_win_id = 100u;
            subGood.logical_bounds = (yz_rect_t){ 10, 10, 200, 150 };
            assert(sendRawFrame(rfd, YZ_DOM_WINDOW, YZ_OP_WIN_CREATE, 107u, &subGood, sizeof(subGood)));
            pumpBoth(server, client, client2, 4);
            yz_win_config_t subNested = subBad;
            subNested.parent_win_id = 107u;
            assert(sendRawFrame(rfd, YZ_DOM_WINDOW, YZ_OP_WIN_CREATE, 108u, &subNested, sizeof(subNested)));
            /* Attempt clearing subsurface flag on id=107 via WIN_CONFIG must be rejected. */
            yz_win_config_t unSub = subGood;
            unSub.flags = 0u;
            assert(sendRawFrame(rfd, YZ_DOM_WINDOW, YZ_OP_WIN_CONFIG, 107u, &unSub, sizeof(unSub)));
            pumpBoth(server, client, client2, 4);

            assert(((YozoraWindowState *)rawPeer.windows[@100]).config.logical_bounds.w == 640);
            assert((((YozoraWindowState *)rawPeer.windows[@100]).config.flags & YZ_WIN_FLAG_SUBSURFACE) == 0u);
            assert(rawPeer.windows[@102] == nil);
            assert(rawPeer.windows[@103] == nil);
            assert(rawPeer.windows[@104] == nil);
            assert(rawPeer.windows[@105] == nil);
            assert(rawPeer.windows[@106] == nil);
            assert(rawPeer.windows[@107] != nil);
            assert((((YozoraWindowState *)rawPeer.windows[@107]).config.flags & YZ_WIN_FLAG_SUBSURFACE) != 0u);
            assert(rawPeer.windows[@108] == nil);
            close(rfd);
            pumpBoth(server, client, client2, 4);
        }

        [client2 disconnect];
        [client disconnect];
        [server stop];

        printf("YozoraE2ETest: PASS (peer_pid=%d scale_120=%u hz=240 iosurf=OK ime=OK suisei_rev=%llu tag=%s)\n",
               (int)client.verifiedPID, client.outputInfo.scale_120,
               (unsigned long long)mirror.rev, searchTag.UTF8String);

#if !__has_feature(objc_arc)
        [gotPreedit release];
        [gotCommit release];
        [clientDoc release];
        [client2 release];
        [client release];
        [server release];
#endif
    }
    return 0;
}
