/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "MinatoState.h"
#import "../Mio/MioJSON.h"

#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#if __has_feature(objc_arc)
#define MN_RETAIN(x) (x)
#define MN_RELEASE(x) ((void)(x))
#define MN_AUTORELEASE(x) (x)
#define MN_SUPER_DEALLOC() do {} while (0)
#else
#define MN_RETAIN(x) [(x) retain]
#define MN_RELEASE(x) [(x) release]
#define MN_AUTORELEASE(x) [(x) autorelease]
#define MN_SUPER_DEALLOC() [super dealloc]
#endif

enum {
    kMnRouteDesktop  = 1u,
    kMnRouteWindow   = 2u,
    kMnRouteTitlebar = 3u,
    kMnRouteClient   = 4u,
};

static uint64_t mn_now_ns(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_UPTIME_RAW, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static int mn_cmp_double(const void *a, const void *b)
{
    double da = *(const double *)a;
    double db = *(const double *)b;
    return (da > db) - (da < db);
}

static BOOL mn_rect_contains(yz_rect_t r, int32_t x, int32_t y)
{
    return x >= r.x && y >= r.y && x < (r.x + r.w) && y < (r.y + r.h);
}

static uint32_t mn_parse_suisei_action(NSString *name)
{
    if (!name) return 0u;
    if ([name isEqualToString:@"press"] || [name isEqualToString:@"invoke"] ||
        [name isEqualToString:@"click"])
        return SUISEI_ACT_PRESS;
    if ([name isEqualToString:@"focus"])
        return SUISEI_ACT_FOCUS;
    if ([name isEqualToString:@"set_value"])
        return SUISEI_ACT_SET_VALUE;
    if ([name isEqualToString:@"scroll"])
        return SUISEI_ACT_SCROLL;
    if ([name isEqualToString:@"expand"])
        return SUISEI_ACT_EXPAND;
    if ([name isEqualToString:@"close"])
        return SUISEI_ACT_CLOSE;
    if ([name isEqualToString:@"menu"])
        return SUISEI_ACT_MENU;
    if ([name isEqualToString:@"select"])
        return SUISEI_ACT_SELECT;
    return 0u;
}

@interface MinatoSemRoute : NSObject
@property (nonatomic) uint32_t kind;
@property (nonatomic) uint32_t windowGlobalID;
@property (nonatomic) uint32_t clientID;
@property (nonatomic) uint32_t clientWinID;
@property (nonatomic) uint64_t clientSemID;
@property (nonatomic) uint64_t clientRev;
@property (nonatomic) suisei_rect_t screenBounds;
@end

@implementation MinatoSemRoute
@end

@interface MinatoWindow () {
    uint8_t _surfaceToken[YZ_TOKEN_LEN];
}
@end

@implementation MinatoWindow

- (void)dealloc
{
    MN_RELEASE(_appID);
    MN_RELEASE(_title);
    MN_RELEASE(_importedTexture);
    MN_SUPER_DEALLOC();
}

- (const uint8_t *)surfaceTokenBytes { return _surfaceToken; }

- (void)setSurfaceTokenBytes:(const uint8_t [YZ_TOKEN_LEN])token
{
    if (!token)
        return;
    if (!_hasSurface || memcmp(_surfaceToken, token, YZ_TOKEN_LEN) != 0) {
        memcpy(_surfaceToken, token, YZ_TOKEN_LEN);
        _tokenVersion++;
    }
    _hasSurface = YES;
}

- (NSString *)surfaceTokenHex
{
    if (!_hasSurface)
        return @"";
    char hex[YZ_TOKEN_LEN * 2u + 1u];
    static const char kHex[] = "0123456789abcdef";
    for (uint32_t i = 0; i < YZ_TOKEN_LEN; i++) {
        hex[i * 2u] = kHex[(_surfaceToken[i] >> 4) & 0xFu];
        hex[i * 2u + 1u] = kHex[_surfaceToken[i] & 0xFu];
    }
    hex[YZ_TOKEN_LEN * 2u] = '\0';
    return [NSString stringWithUTF8String:hex];
}

- (int32_t)titlebarHeight
{
    if ((_styleMask & YZ_STYLE_BORDERLESS) != 0)
        return 0;
    if ((_styleMask & YZ_STYLE_TITLED) == 0)
        return 0;
    return kMnTitlebarH;
}

- (yz_rect_t)contentBounds
{
    int32_t th = [self titlebarHeight];
    int32_t ch = _logicalBounds.h > th ? (_logicalBounds.h - th) : 0;
    yz_rect_t r = { _logicalBounds.x, _logicalBounds.y + th, _logicalBounds.w, ch };
    return r;
}

@end

@interface MinatoCompositor () {
    YozoraServer *_server;
    SuiseiDocument *_unifiedDoc;
    NSMutableArray *_windows;        /* Bottom-to-top z-order MinatoWindow* */
    NSMutableSet *_liveSemIDs;       /* @(uint64_t) currently in _unifiedDoc */
    NSMutableDictionary *_semRoutes; /* @(uint64_t) -> MinatoSemRoute* */

    uint32_t _logicalWidth;
    uint32_t _logicalHeight;
    uint32_t _physWidth;
    uint32_t _physHeight;
    uint32_t _scale120;
    uint32_t _nextGlobalWinID;
    uint32_t _focusedWindowID;

    int32_t _pointerX;
    int32_t _pointerY;
    BOOL _dragging;
    uint32_t _dragWinID;
    int32_t _dragStartPtrX;
    int32_t _dragStartPtrY;
    int32_t _dragOrigWinX;
    int32_t _dragOrigWinY;

    BOOL _needsComposite;
    minato_telemetry_t _telemetry;
    double _frameHist[kMnFrameHistCap];
    uint32_t _frameHistPos;
    uint32_t _frameHistCount;

    BOOL _waitingSemResult;
    uint32_t _waitClientID;
    uint64_t _waitSemID;
    BOOL _gotSemResult;
    yz_sem_result_t _semResult;
}
@end

@implementation MinatoCompositor

@synthesize server = _server;
@synthesize unifiedDoc = _unifiedDoc;
@synthesize logicalWidth = _logicalWidth;
@synthesize logicalHeight = _logicalHeight;
@synthesize physWidth = _physWidth;
@synthesize physHeight = _physHeight;
@synthesize scale120 = _scale120;
@synthesize focusedWindowID = _focusedWindowID;
@synthesize pointerX = _pointerX;
@synthesize pointerY = _pointerY;
@synthesize dragging = _dragging;
@synthesize needsComposite = _needsComposite;
@synthesize telemetry = _telemetry;

- (instancetype)initWithSocketPath:(NSString *)socketPath
                      logicalWidth:(uint32_t)logicalW
                     logicalHeight:(uint32_t)logicalH
                          scale120:(uint32_t)scale120
{
    self = [super init];
    if (self) {
        _logicalWidth = logicalW > 0 ? logicalW : 1280u;
        _logicalHeight = logicalH > 0 ? logicalH : 720u;
        _scale120 = scale120 > 0 ? scale120 : YZ_SCALE_1X;
        _physWidth = yz_scale_phys(_logicalWidth, _scale120);
        _physHeight = yz_scale_phys(_logicalHeight, _scale120);
        _nextGlobalWinID = 1u;
        _pointerX = (int32_t)(_logicalWidth / 2u);
        _pointerY = (int32_t)(_logicalHeight / 2u);
        _needsComposite = YES;
        _telemetry.input_tier = KMTL_INPUT_TIER_FRAME_SYNC;

        _windows = [[NSMutableArray alloc] init];
        _liveSemIDs = [[NSMutableSet alloc] init];
        _semRoutes = [[NSMutableDictionary alloc] init];
        _unifiedDoc = [[SuiseiDocument alloc] initWithAppID:@"sh.kido.minato" windowID:0u];

        _server = [[YozoraServer alloc] initWithSocketPath:socketPath];
        yz_output_info_t outInfo = _server.primaryOutput;
        outInfo.output_id = 1u;
        outInfo.scale_120 = _scale120;
        outInfo.logical_w = _logicalWidth;
        outInfo.logical_h = _logicalHeight;
        outInfo.phys_w = _physWidth;
        outInfo.phys_h = _physHeight;
        outInfo.min_frame_interval_ns = 16666667ULL;
        outInfo.max_frame_interval_ns = 16666667ULL;
        outInfo.vrr_enabled = 1u;
        outInfo.color_space = YZ_CS_DISPLAY_P3;
        outInfo.edr_headroom_milli = YZ_EDR_SDR_MILLI;
        _server.primaryOutput = outInfo;

        [self bindServerCallbacks];
        [self rebuildUnifiedSemanticTree];
    }
    return self;
}

- (void)dealloc
{
    [_server stop];
    MN_RELEASE(_onWindowDestroyed);
    MN_RELEASE(_onActionWaitPump);
    MN_RELEASE(_server);
    MN_RELEASE(_unifiedDoc);
    MN_RELEASE(_windows);
    MN_RELEASE(_liveSemIDs);
    MN_RELEASE(_semRoutes);
    MN_SUPER_DEALLOC();
}

- (void)bindServerCallbacks
{
    __unsafe_unretained MinatoCompositor *weakSelf = self;

    _server.onWindowChange = ^(YozoraPeer *peer, YozoraWindowState *ws, uint16_t op) {
        [weakSelf handleWindowChangeForPeer:peer windowState:ws op:op];
    };
    _server.onSurfaceCommit = ^(YozoraPeer *peer, YozoraSurfaceState *surf) {
        [weakSelf handleSurfaceCommitForPeer:peer surface:surf];
    };
    _server.onSurfaceDestroy = ^(YozoraPeer *peer, uint32_t surfaceID) {
        [weakSelf handleSurfaceDestroyForPeer:peer surfaceID:surfaceID];
    };
    _server.onPeerDisconnect = ^(YozoraPeer *peer) {
        [weakSelf handlePeerDisconnect:peer];
    };
    _server.onSemanticDiff = ^(YozoraPeer *peer, SuiseiDocument *doc, SuiseiDiff *diff) {
        (void)peer;
        (void)doc;
        (void)diff;
        [weakSelf rebuildUnifiedSemanticTree];
    };
    _server.onSemanticResult = ^(YozoraPeer *peer, yz_sem_result_t result) {
        [weakSelf handleSemanticResult:result fromPeer:peer];
    };
    _server.onSemanticQuery = ^(YozoraPeer *peer, uint32_t reqID, NSData *payload) {
        [weakSelf handleSemanticQuery:payload reqID:reqID fromPeer:peer];
    };
}

- (BOOL)start:(NSError **)errorOut { return [_server start:errorOut]; }
- (void)stop { [_server stop]; }
- (NSUInteger)pollYozoraTimeoutMs:(int)timeoutMs { return [_server pollOnceTimeoutMs:timeoutMs]; }
- (NSArray *)windowsOrdered { return [NSArray arrayWithArray:_windows]; }
- (void)clearNeedsComposite { _needsComposite = NO; }

- (void)syncZOrderAndFocus
{
    uint32_t count = (uint32_t)_windows.count;
    for (uint32_t i = 0; i < count; i++) {
        MinatoWindow *w = _windows[i];
        w.zOrder = i;
        w.focused = (w.globalID == _focusedWindowID);
    }
}

- (MinatoWindow *)windowForGlobalID:(uint32_t)globalID
{
    for (MinatoWindow *w in _windows) {
        if (w.globalID == globalID)
            return w;
    }
    return nil;
}

- (MinatoWindow *)windowForClientID:(uint32_t)clientID clientWinID:(uint32_t)clientWinID
{
    for (MinatoWindow *w in _windows) {
        if (w.clientID == clientID && w.clientWinID == clientWinID)
            return w;
    }
    return nil;
}

- (void)clampBounds:(yz_rect_t *)b
{
    if (b->w < kMnMinWinW) b->w = kMnMinWinW;
    if (b->h < kMnMinWinH) b->h = kMnMinWinH;
    int32_t minX = -(b->w - 64);
    int32_t maxX = (int32_t)_logicalWidth - 64;
    int32_t minY = kMnMenubarH;
    int32_t maxY = (int32_t)_logicalHeight - kMnTitlebarH;
    if (b->x < minX) b->x = minX;
    if (b->x > maxX) b->x = maxX;
    if (b->y < minY) b->y = minY;
    if (b->y > maxY) b->y = maxY;
}

- (void)applySurfaceState:(YozoraSurfaceState *)surf toWindow:(MinatoWindow *)w
{
    if (!surf || !w || !surf.hasAttached)
        return;
    yz_surf_attach_t att = surf.attached;
    [w setSurfaceTokenBytes:att.iosurface_token];
    w.surfPhysW = att.width;
    w.surfPhysH = att.height;
    w.surfPixelFormat = att.pixel_format;
    w.surfBytesPerRow = att.bytes_per_row;
    w.commitCount = surf.commitCount;
    if (att.scale_120 > 0)
        w.scale120 = att.scale_120;
    _needsComposite = YES;
}

- (void)handleWindowChangeForPeer:(YozoraPeer *)peer windowState:(YozoraWindowState *)ws op:(uint16_t)op
{
    if (!peer || !ws)
        return;
    if (op == YZ_OP_WIN_CREATE) {
        MinatoWindow *w = [self windowForClientID:peer.clientID clientWinID:ws.windowID];
        if (!w) {
            w = MN_AUTORELEASE([[MinatoWindow alloc] init]);
            w.globalID = _nextGlobalWinID++;
            w.clientID = peer.clientID;
            w.clientWinID = ws.windowID;
            w.peerPID = peer.peerPID;
            w.appID = peer.appID ?: @"sh.kido.client";
            w.visible = YES;
            [_windows addObject:w];
        }
        w.surfaceID = ws.config.surface_id;
        w.role = ws.config.role;
        w.styleMask = ws.config.style_mask ? ws.config.style_mask : (YZ_STYLE_TITLED | YZ_STYLE_CLOSABLE);
        w.scale120 = ws.config.scale_120 ? ws.config.scale_120 : _scale120;
        yz_rect_t b = ws.config.logical_bounds;
        if (b.w <= 0) b.w = 480;
        if (b.h <= 0) b.h = 320;
        if (b.x == 0 && b.y == 0) {
            int32_t cascade = (int32_t)((w.globalID - 1u) % 6u) * 36;
            b.x = 64 + cascade;
            b.y = kMnMenubarH + 36 + cascade;
        }
        [self clampBounds:&b];
        w.logicalBounds = b;
        w.title = ws.title.length > 0 ? ws.title : (w.title ?: w.appID);

        if (w.surfaceID != 0) {
            YozoraSurfaceState *st = peer.surfaces[@(w.surfaceID)];
            if (st)
                [self applySurfaceState:st toWindow:w];
        }

        _focusedWindowID = w.globalID;
        [self syncZOrderAndFocus];
        _needsComposite = YES;
        [self rebuildUnifiedSemanticTree];
    } else if (op == YZ_OP_WIN_TITLE) {
        MinatoWindow *w = [self windowForClientID:peer.clientID clientWinID:ws.windowID];
        if (w) {
            w.title = ws.title ?: @"";
            _needsComposite = YES;
            [self rebuildUnifiedSemanticTree];
        }
    } else if (op == YZ_OP_WIN_DESTROY) {
        MinatoWindow *w = [self windowForClientID:peer.clientID clientWinID:ws.windowID];
        if (w)
            [self removeWindowObject:w];
    }
}

- (void)removeWindowObject:(MinatoWindow *)w
{
    if (!w)
        return;
    MinatoWindow *retained = MN_RETAIN(w);
    if (_dragging && _dragWinID == retained.globalID)
        _dragging = NO;
    [_windows removeObject:retained];
    if (_focusedWindowID == retained.globalID) {
        MinatoWindow *top = _windows.count > 0 ? _windows[_windows.count - 1u] : nil;
        _focusedWindowID = top ? top.globalID : 0u;
    }
    [self syncZOrderAndFocus];
    if (_onWindowDestroyed)
        _onWindowDestroyed(retained);
    retained.importedTexture = nil;
    MN_RELEASE(retained);
    _needsComposite = YES;
    [self rebuildUnifiedSemanticTree];
}

- (void)handleSurfaceCommitForPeer:(YozoraPeer *)peer surface:(YozoraSurfaceState *)surf
{
    if (!peer || !surf)
        return;
    BOOL updated = NO;
    for (MinatoWindow *w in _windows) {
        if (w.clientID == peer.clientID && w.surfaceID == surf.surfaceID) {
            [self applySurfaceState:surf toWindow:w];
            updated = YES;
        }
    }
    if (updated)
        _needsComposite = YES;
}

- (void)handleSurfaceDestroyForPeer:(YozoraPeer *)peer surfaceID:(uint32_t)surfaceID
{
    if (!peer)
        return;
    for (MinatoWindow *w in _windows) {
        if (w.clientID == peer.clientID && w.surfaceID == surfaceID) {
            w.hasSurface = NO;
            w.importedTexture = nil;
            _needsComposite = YES;
        }
    }
}

- (void)handlePeerDisconnect:(YozoraPeer *)peer
{
    if (!peer)
        return;
    NSMutableArray *toRemove = [NSMutableArray array];
    for (MinatoWindow *w in _windows) {
        if (w.clientID == peer.clientID)
            [toRemove addObject:w];
    }
    for (MinatoWindow *w in toRemove)
        [self removeWindowObject:w];
}

- (void)handleSemanticResult:(yz_sem_result_t)result fromPeer:(YozoraPeer *)peer
{
    if (!peer || !_waitingSemResult)
        return;
    if (peer.clientID == _waitClientID && result.sem_id == _waitSemID) {
        _semResult = result;
        _gotSemResult = YES;
    }
}

- (BOOL)focusWindowID:(uint32_t)globalID
{
    MinatoWindow *w = [self windowForGlobalID:globalID];
    if (!w)
        return NO;
    MinatoWindow *retained = MN_RETAIN(w);
    [_windows removeObject:retained];
    [_windows addObject:retained];
    MN_RELEASE(retained);
    _focusedWindowID = globalID;
    [self syncZOrderAndFocus];
    _needsComposite = YES;
    [self rebuildUnifiedSemanticTree];
    return YES;
}

- (BOOL)moveWindowID:(uint32_t)globalID toX:(int32_t)x y:(int32_t)y
{
    MinatoWindow *w = [self windowForGlobalID:globalID];
    if (!w)
        return NO;
    yz_rect_t b = w.logicalBounds;
    b.x = x;
    b.y = y;
    [self clampBounds:&b];
    w.logicalBounds = b;
    _needsComposite = YES;

    YozoraPeer *peer = [_server peerForClientID:w.clientID];
    if (peer) {
        yz_win_config_t cfg;
        memset(&cfg, 0, sizeof(cfg));
        cfg.role = w.role;
        cfg.style_mask = w.styleMask;
        cfg.surface_id = w.surfaceID;
        cfg.logical_bounds = b;
        cfg.scale_120 = w.scale120;
        cfg.phys_w = yz_scale_phys((uint32_t)b.w, w.scale120);
        cfg.phys_h = yz_scale_phys((uint32_t)b.h, w.scale120);
        cfg.safe_insets.top = (uint16_t)[w titlebarHeight];
        [_server sendWindowConfig:cfg windowID:w.clientWinID toPeer:peer];
    }
    [self rebuildUnifiedSemanticTree];
    return YES;
}

- (BOOL)closeWindowID:(uint32_t)globalID
{
    MinatoWindow *w = [self windowForGlobalID:globalID];
    if (!w)
        return NO;
    [self removeWindowObject:w];
    return YES;
}

- (MinatoWindow *)hitTestX:(int32_t)x y:(int32_t)y outInTitlebar:(BOOL *)outTitlebar
{
    if (outTitlebar)
        *outTitlebar = NO;
    for (NSInteger i = (NSInteger)_windows.count - 1; i >= 0; i--) {
        MinatoWindow *w = _windows[(NSUInteger)i];
        if (!w.visible)
            continue;
        if (mn_rect_contains(w.logicalBounds, x, y)) {
            int32_t th = [w titlebarHeight];
            if (outTitlebar)
                *outTitlebar = (th > 0 && y < w.logicalBounds.y + th);
            return w;
        }
    }
    return nil;
}

- (void)recordInputMetaTier:(uint32_t)tier coalesced:(uint64_t)coalesced
{
    _telemetry.input_tier = tier;
    _telemetry.input_coalesced = coalesced;
}

- (void)forwardInput:(kmtl_input_event_t)ev toWindow:(MinatoWindow *)w localX:(int32_t)lx localY:(int32_t)ly
{
    if (!w)
        return;
    YozoraPeer *peer = [_server peerForClientID:w.clientID];
    if (!peer)
        return;
    yz_input_ev_t outEv;
    memset(&outEv, 0, sizeof(outEv));
    outEv.timestamp_ns = ev.timestamp_ns ? ev.timestamp_ns : mn_now_ns();
    outEv.window_id = w.clientWinID;
    outEv.type = ev.type;
    outEv.code = ev.code;
    outEv.flags = ev.flags;
    outEv.x_q16 = lx << 16;
    outEv.y_q16 = ly << 16;
    outEv.dx_q16 = ev.dx_q16;
    outEv.dy_q16 = ev.dy_q16;
    [_server sendInputEvent:outEv toPeer:peer];
}

- (void)processInputEvent:(kmtl_input_event_t)ev
{
    _telemetry.input_events++;

    if (ev.type == KMTL_IN_EV_PTR_MOVE || ev.type == KMTL_IN_EV_BTN_DOWN ||
        ev.type == KMTL_IN_EV_BTN_UP || ev.type == KMTL_IN_EV_SCROLL) {
        if (ev.x_q16 != 0 || ev.y_q16 != 0 || (ev.dx_q16 == 0 && ev.dy_q16 == 0)) {
            _pointerX = ev.x_q16 >> 16;
            _pointerY = ev.y_q16 >> 16;
        } else {
            _pointerX += (ev.dx_q16 >> 16);
            _pointerY += (ev.dy_q16 >> 16);
        }
        if (_pointerX < 0) _pointerX = 0;
        if (_pointerY < 0) _pointerY = 0;
        if (_pointerX >= (int32_t)_logicalWidth) _pointerX = (int32_t)_logicalWidth - 1;
        if (_pointerY >= (int32_t)_logicalHeight) _pointerY = (int32_t)_logicalHeight - 1;
        _needsComposite = YES;
    }

    switch ((enum kmtl_input_ev_type)ev.type) {
    case KMTL_IN_EV_BTN_DOWN: {
        BOOL inTitle = NO;
        MinatoWindow *hit = [self hitTestX:_pointerX y:_pointerY outInTitlebar:&inTitle];
        if (!hit)
            break;
        [self focusWindowID:hit.globalID];
        if (inTitle && ev.code == 0u) {
            int32_t closeCx = hit.logicalBounds.x + kMnCloseBtnX;
            int32_t closeCy = hit.logicalBounds.y + kMnCloseBtnY;
            int32_t dx = _pointerX - closeCx;
            int32_t dy = _pointerY - closeCy;
            if ((hit.styleMask & YZ_STYLE_CLOSABLE) &&
                (dx * dx + dy * dy <= kMnCloseBtnR * kMnCloseBtnR)) {
                [self closeWindowID:hit.globalID];
            } else {
                _dragging = YES;
                _dragWinID = hit.globalID;
                _dragStartPtrX = _pointerX;
                _dragStartPtrY = _pointerY;
                _dragOrigWinX = hit.logicalBounds.x;
                _dragOrigWinY = hit.logicalBounds.y;
            }
        } else {
            yz_rect_t cb = [hit contentBounds];
            [self forwardInput:ev toWindow:hit localX:(_pointerX - cb.x) localY:(_pointerY - cb.y)];
        }
        break;
    }

    case KMTL_IN_EV_PTR_MOVE: {
        if (_dragging) {
            int32_t nx = _dragOrigWinX + (_pointerX - _dragStartPtrX);
            int32_t ny = _dragOrigWinY + (_pointerY - _dragStartPtrY);
            [self moveWindowID:_dragWinID toX:nx y:ny];
        } else {
            BOOL inTitle = NO;
            MinatoWindow *hit = [self hitTestX:_pointerX y:_pointerY outInTitlebar:&inTitle];
            if (hit && !inTitle) {
                yz_rect_t cb = [hit contentBounds];
                [self forwardInput:ev toWindow:hit localX:(_pointerX - cb.x) localY:(_pointerY - cb.y)];
            }
        }
        break;
    }

    case KMTL_IN_EV_BTN_UP: {
        if (_dragging && ev.code == 0u) {
            _dragging = NO;
            _dragWinID = 0u;
        } else {
            BOOL inTitle = NO;
            MinatoWindow *hit = [self hitTestX:_pointerX y:_pointerY outInTitlebar:&inTitle];
            if (hit && !inTitle) {
                yz_rect_t cb = [hit contentBounds];
                [self forwardInput:ev toWindow:hit localX:(_pointerX - cb.x) localY:(_pointerY - cb.y)];
            }
        }
        break;
    }

    case KMTL_IN_EV_KEY_DOWN:
    case KMTL_IN_EV_KEY_UP:
    case KMTL_IN_EV_MODIFIERS:
    case KMTL_IN_EV_SCROLL: {
        MinatoWindow *foc = [self windowForGlobalID:_focusedWindowID];
        if (foc) {
            yz_rect_t cb = [foc contentBounds];
            [self forwardInput:ev toWindow:foc localX:(_pointerX - cb.x) localY:(_pointerY - cb.y)];
        }
        break;
    }

    default:
        break;
    }
}

- (void)notifyFramePresentedTimeNs:(uint64_t)presentNs
{
    uint64_t ts = presentNs ? presentNs : mn_now_ns();
    yz_surf_frame_done_t done;
    memset(&done, 0, sizeof(done));
    done.target_present_time_ns = ts + _server.primaryOutput.min_frame_interval_ns;
    done.min_frame_interval_ns = _server.primaryOutput.min_frame_interval_ns;

    for (MinatoWindow *w in _windows) {
        if (!w.hasSurface || w.surfaceID == 0)
            continue;
        YozoraPeer *peer = [_server peerForClientID:w.clientID];
        if (peer)
            [_server sendFrameDone:done surfaceID:w.surfaceID toPeer:peer];
    }
}

- (void)recordFrameDurationMs:(double)frameMs
{
    if (frameMs < 0.0)
        frameMs = 0.0;
    _telemetry.frames_composited++;
    _frameHist[_frameHistPos] = frameMs;
    _frameHistPos = (_frameHistPos + 1u) % kMnFrameHistCap;
    if (_frameHistCount < kMnFrameHistCap)
        _frameHistCount++;

    double sum = 0.0;
    double sorted[kMnFrameHistCap];
    for (uint32_t i = 0; i < _frameHistCount; i++) {
        sum += _frameHist[i];
        sorted[i] = _frameHist[i];
    }
    qsort(sorted, _frameHistCount, sizeof(double), mn_cmp_double);
    double avg = _frameHistCount > 0 ? (sum / (double)_frameHistCount) : 0.0;
    _telemetry.avg_frame_ms = avg;
    _telemetry.fps = (avg > 0.0001) ? (1000.0 / avg) : 0.0;
    _telemetry.p50_frame_ms = sorted[_frameHistCount / 2u];
    _telemetry.p99_frame_ms = sorted[(_frameHistCount * 99u) / 100u];
}

- (void)rebuildUnifiedSemanticTree
{
    NSMutableSet *nextIDs = [NSMutableSet set];
    [_semRoutes removeAllObjects];

    NSString *deskVal = [NSString stringWithFormat:@"%ux%u@%.2fx wins=%lu",
                         _logicalWidth, _logicalHeight,
                         (double)_scale120 / (double)YZ_SCALE_BASE,
                         (unsigned long)_windows.count];
    uint64_t deskID = [_unifiedDoc upsertNodeWithParent:0ULL
                                                   role:SUISEI_ROLE_GROUP
                                             identifier:@"desktop"
                                                  label:@"Minato Desktop"
                                                  value:deskVal
                                                    key:@"desktop_root"
                                                 states:SUISEI_ST_READY
                                                actions:0u
                                                 bounds:(suisei_rect_t){0, 0, (int32_t)_logicalWidth, (int32_t)_logicalHeight}];
    [nextIDs addObject:@(deskID)];
    MinatoSemRoute *deskRoute = MN_AUTORELEASE([[MinatoSemRoute alloc] init]);
    deskRoute.kind = kMnRouteDesktop;
    deskRoute.screenBounds = (suisei_rect_t){0, 0, (int32_t)_logicalWidth, (int32_t)_logicalHeight};
    _semRoutes[@(deskID)] = deskRoute;

    for (MinatoWindow *w in _windows) {
        NSString *wKey = [NSString stringWithFormat:@"win_%u", w.globalID];
        NSString *wVal = [NSString stringWithFormat:@"z=%u pid=%d app=%@",
                          w.zOrder, (int)w.peerPID, w.appID ?: @""];
        uint32_t wStates = SUISEI_ST_READY | (w.focused ? SUISEI_ST_FOCUSED : 0u);
        uint32_t wActs = SUISEI_ACT_FOCUS | SUISEI_ACT_SELECT |
                         ((w.styleMask & YZ_STYLE_CLOSABLE) ? SUISEI_ACT_CLOSE : 0u);
        suisei_rect_t wb = {
            w.logicalBounds.x, w.logicalBounds.y, w.logicalBounds.w, w.logicalBounds.h
        };
        uint64_t wNodeID = [_unifiedDoc upsertNodeWithParent:deskID
                                                        role:SUISEI_ROLE_WINDOW
                                                  identifier:nil
                                                       label:(w.title.length > 0 ? w.title : w.appID)
                                                       value:wVal
                                                         key:wKey
                                                      states:wStates
                                                     actions:wActs
                                                      bounds:wb];
        [nextIDs addObject:@(wNodeID)];
        MinatoSemRoute *wRoute = MN_AUTORELEASE([[MinatoSemRoute alloc] init]);
        wRoute.kind = kMnRouteWindow;
        wRoute.windowGlobalID = w.globalID;
        wRoute.clientID = w.clientID;
        wRoute.clientWinID = w.clientWinID;
        wRoute.screenBounds = wb;
        _semRoutes[@(wNodeID)] = wRoute;

        int32_t th = [w titlebarHeight];
        if (th > 0) {
            suisei_rect_t tb = { wb.x, wb.y, wb.w, th };
            uint64_t tbID = [_unifiedDoc upsertNodeWithParent:wNodeID
                                                         role:SUISEI_ROLE_TOOLBAR
                                                   identifier:nil
                                                        label:@"Titlebar"
                                                        value:w.title
                                                          key:[NSString stringWithFormat:@"tb_%u", w.globalID]
                                                       states:wStates
                                                      actions:SUISEI_ACT_FOCUS | SUISEI_ACT_PRESS
                                                       bounds:tb];
            [nextIDs addObject:@(tbID)];
            MinatoSemRoute *tbRoute = MN_AUTORELEASE([[MinatoSemRoute alloc] init]);
            tbRoute.kind = kMnRouteTitlebar;
            tbRoute.windowGlobalID = w.globalID;
            tbRoute.clientID = w.clientID;
            tbRoute.clientWinID = w.clientWinID;
            tbRoute.screenBounds = tb;
            _semRoutes[@(tbID)] = tbRoute;
        }

        /* Merge client's live SuiseiDocument subtree under this compositor window node. */
        YozoraPeer *peer = [_server peerForClientID:w.clientID];
        SuiseiDocument *clientDoc = peer ? peer.semanticDocs[@(w.clientWinID)] : nil;
        if (clientDoc) {
            yz_rect_t cb = [w contentBounds];
            NSMutableDictionary *clientToUnified = [NSMutableDictionary dictionary];
            NSArray *nodes = [clientDoc allNodes];
            for (SuiseiNode *cn in nodes) {
                uint64_t parentUnified = wNodeID;
                if (cn.parentID != 0) {
                    NSNumber *mapped = clientToUnified[@(cn.parentID)];
                    if (mapped)
                        parentUnified = mapped.unsignedLongLongValue;
                }
                suisei_rect_t sb = {
                    cb.x + cn.bounds.x,
                    cb.y + cn.bounds.y,
                    cn.bounds.w,
                    cn.bounds.h
                };
                NSString *cKey = [NSString stringWithFormat:@"c%u_w%u_%llu",
                                  w.clientID, w.clientWinID, (unsigned long long)cn.semID];
                uint64_t uID = [_unifiedDoc upsertNodeWithParent:parentUnified
                                                            role:cn.role
                                                      identifier:cn.identifier
                                                           label:cn.label
                                                           value:cn.value
                                                             key:cKey
                                                          states:cn.states
                                                         actions:cn.actions
                                                          bounds:sb];
                clientToUnified[@(cn.semID)] = @(uID);
                [nextIDs addObject:@(uID)];

                MinatoSemRoute *cr = MN_AUTORELEASE([[MinatoSemRoute alloc] init]);
                cr.kind = kMnRouteClient;
                cr.windowGlobalID = w.globalID;
                cr.clientID = w.clientID;
                cr.clientWinID = w.clientWinID;
                cr.clientSemID = cn.semID;
                cr.clientRev = clientDoc.rev;
                cr.screenBounds = sb;
                _semRoutes[@(uID)] = cr;
            }
        }
    }

    for (NSNumber *oldID in [_liveSemIDs allObjects]) {
        if (![nextIDs containsObject:oldID])
            [_unifiedDoc removeNode:oldID.unsignedLongLongValue];
    }
    [_liveSemIDs removeAllObjects];
    for (NSNumber *nid in [nextIDs allObjects])
        [_liveSemIDs addObject:nid];

    SuiseiDiff *diff = [_unifiedDoc commitRevision];
    (void)diff;
}

- (NSDictionary *)handleMioInspect:(NSDictionary *)req
{
    uint64_t sinceRev = 0ULL;
    NSNumber *sr = req[@"since_rev"];
    if ([sr isKindOfClass:[NSNumber class]])
        sinceRev = sr.unsignedLongLongValue;

    NSString *yaml = nil;
    if (sinceRev > 0ULL) {
        SuiseiDiff *diff = [_unifiedDoc diffSinceRev:sinceRev];
        yaml = [_unifiedDoc diffToMCPYAML:diff];
    } else {
        yaml = [_unifiedDoc toMCPYAML];
    }
    return @{
        @"ok": @YES,
        @"rev": @(_unifiedDoc.rev),
        @"since_rev": @(sinceRev),
        @"yaml": yaml ?: @""
    };
}

- (NSDictionary *)handleMioWindows
{
    NSMutableArray *list = [NSMutableArray arrayWithCapacity:_windows.count];
    for (MinatoWindow *w in _windows) {
        uint64_t winSemID = 0ULL;
        for (NSNumber *k in _semRoutes) {
            MinatoSemRoute *r = _semRoutes[k];
            if (r.kind == kMnRouteWindow && r.windowGlobalID == w.globalID) {
                winSemID = k.unsignedLongLongValue;
                break;
            }
        }
        NSString *tag = winSemID ? [_unifiedDoc shortTagForID:winSemID] : @"";
        [list addObject:@{
            @"id": @(w.globalID),
            @"tag": tag ?: @"",
            @"client_id": @(w.clientID),
            @"client_window_id": @(w.clientWinID),
            @"surface_id": @(w.surfaceID),
            @"pid": @(w.peerPID),
            @"app_id": w.appID ?: @"",
            @"title": w.title ?: @"",
            @"x": @(w.logicalBounds.x),
            @"y": @(w.logicalBounds.y),
            @"w": @(w.logicalBounds.w),
            @"h": @(w.logicalBounds.h),
            @"z": @(w.zOrder),
            @"focused": @(w.focused),
            @"scale_120": @(w.scale120),
            @"has_surface": @(w.hasSurface),
            @"surface_w": @(w.surfPhysW),
            @"surface_h": @(w.surfPhysH),
            @"surface_token": [w surfaceTokenHex],
            @"commits": @(w.commitCount)
        }];
    }
    return @{
        @"ok": @YES,
        @"rev": @(_unifiedDoc.rev),
        @"focused_window": @(_focusedWindowID),
        @"output": @{
            @"logical_w": @(_logicalWidth),
            @"logical_h": @(_logicalHeight),
            @"phys_w": @(_physWidth),
            @"phys_h": @(_physHeight),
            @"scale_120": @(_scale120),
            @"frames": @(_telemetry.frames_composited),
            @"fps": @(_telemetry.fps),
            @"avg_frame_ms": @(_telemetry.avg_frame_ms),
            @"p50_frame_ms": @(_telemetry.p50_frame_ms),
            @"p99_frame_ms": @(_telemetry.p99_frame_ms),
            @"input_tier": @(_telemetry.input_tier),
            @"input_events": @(_telemetry.input_events)
        },
        @"windows": list
    };
}

- (void)synthesizeClickAtX:(int32_t)x y:(int32_t)y
{
    uint64_t t = mn_now_ns();
    kmtl_input_event_t mv = {
        .timestamp_ns = t,
        .type = KMTL_IN_EV_PTR_MOVE,
        .code = 0u,
        .flags = KMTL_INPUT_FLAG_SYNTHETIC,
        .x_q16 = x << 16,
        .y_q16 = y << 16,
    };
    kmtl_input_event_t dn = {
        .timestamp_ns = t + 1000ULL,
        .type = KMTL_IN_EV_BTN_DOWN,
        .code = 0u,
        .flags = KMTL_INPUT_FLAG_SYNTHETIC,
        .x_q16 = x << 16,
        .y_q16 = y << 16,
    };
    kmtl_input_event_t up = {
        .timestamp_ns = t + 2000ULL,
        .type = KMTL_IN_EV_BTN_UP,
        .code = 0u,
        .flags = KMTL_INPUT_FLAG_SYNTHETIC,
        .x_q16 = x << 16,
        .y_q16 = y << 16,
    };
    [self processInputEvent:mv];
    [self processInputEvent:dn];
    [self processInputEvent:up];
}

- (NSDictionary *)handleMioAct:(NSDictionary *)req
{
    NSString *tag = [req[@"tag"] isKindOfClass:[NSString class]] ? req[@"tag"] : nil;
    NSString *action = [req[@"action"] isKindOfClass:[NSString class]] ? req[@"action"] : nil;
    if (action.length == 0) {
        return @{@"ok": @NO, @"status": @(SUISEI_ERR_INVAL), @"error": @"missing action"};
    }

    uint64_t expectedRev = 0ULL;
    if ([req[@"expected_rev"] isKindOfClass:[NSNumber class]])
        expectedRev = [req[@"expected_rev"] unsignedLongLongValue];

    uint64_t semID = tag.length > 0 ? [_unifiedDoc semIDForTag:tag] : 0ULL;
    MinatoSemRoute *route = semID ? _semRoutes[@(semID)] : nil;

    if (!route && [req[@"window_id"] isKindOfClass:[NSNumber class]]) {
        uint32_t gid = [req[@"window_id"] unsignedIntValue];
        for (NSNumber *k in _semRoutes) {
            MinatoSemRoute *r = _semRoutes[k];
            if (r.kind == kMnRouteWindow && r.windowGlobalID == gid) {
                semID = k.unsignedLongLongValue;
                route = r;
                break;
            }
        }
    }

    if (!route) {
        return @{
            @"ok": @NO,
            @"status": @(SUISEI_ERR_STALE_TARGET),
            @"rev": @(_unifiedDoc.rev),
            @"error": @"target tag not found or stale"
        };
    }

    MinatoWindow *win = [self windowForGlobalID:route.windowGlobalID];
    if (route.kind == kMnRouteWindow || route.kind == kMnRouteTitlebar) {
        if (!win) {
            return @{@"ok": @NO, @"status": @(SUISEI_ERR_STALE_TARGET), @"rev": @(_unifiedDoc.rev)};
        }
        if ([action isEqualToString:@"focus"] || [action isEqualToString:@"select"]) {
            [self focusWindowID:win.globalID];
        } else if ([action isEqualToString:@"move"] || [action isEqualToString:@"drag"]) {
            [self focusWindowID:win.globalID];
            int32_t nx = win.logicalBounds.x;
            int32_t ny = win.logicalBounds.y;
            if ([req[@"x"] isKindOfClass:[NSNumber class]])
                nx = [req[@"x"] intValue];
            else if ([req[@"dx"] isKindOfClass:[NSNumber class]])
                nx += [req[@"dx"] intValue];
            if ([req[@"y"] isKindOfClass:[NSNumber class]])
                ny = [req[@"y"] intValue];
            else if ([req[@"dy"] isKindOfClass:[NSNumber class]])
                ny += [req[@"dy"] intValue];
            [self moveWindowID:win.globalID toX:nx y:ny];
        } else if ([action isEqualToString:@"click"] || [action isEqualToString:@"press"]) {
            int32_t cx = [req[@"x"] isKindOfClass:[NSNumber class]]
                             ? [req[@"x"] intValue]
                             : (route.screenBounds.x + route.screenBounds.w / 2);
            int32_t cy = [req[@"y"] isKindOfClass:[NSNumber class]]
                             ? [req[@"y"] intValue]
                             : (route.screenBounds.y + route.screenBounds.h / 2);
            [self synthesizeClickAtX:cx y:cy];
        } else if ([action isEqualToString:@"close"]) {
            [self closeWindowID:win.globalID];
            return @{@"ok": @YES, @"status": @(SUISEI_OK), @"rev": @(_unifiedDoc.rev), @"closed": @(route.windowGlobalID)};
        } else {
            return @{@"ok": @NO, @"status": @(SUISEI_ERR_INVAL), @"error": @"unsupported window action"};
        }
        return @{
            @"ok": @YES,
            @"status": @(SUISEI_OK),
            @"rev": @(_unifiedDoc.rev),
            @"window_id": @(win.globalID),
            @"x": @(win.logicalBounds.x),
            @"y": @(win.logicalBounds.y),
            @"w": @(win.logicalBounds.w),
            @"h": @(win.logicalBounds.h)
        };
    }

    if (route.kind == kMnRouteClient) {
        if (win)
            [self focusWindowID:win.globalID];

        if ([action isEqualToString:@"move"] || [action isEqualToString:@"drag"]) {
            if (!win)
                return @{@"ok": @NO, @"status": @(SUISEI_ERR_STALE_TARGET), @"rev": @(_unifiedDoc.rev)};
            int32_t nx = [req[@"x"] isKindOfClass:[NSNumber class]] ? [req[@"x"] intValue]
                         : win.logicalBounds.x + ([req[@"dx"] isKindOfClass:[NSNumber class]] ? [req[@"dx"] intValue] : 0);
            int32_t ny = [req[@"y"] isKindOfClass:[NSNumber class]] ? [req[@"y"] intValue]
                         : win.logicalBounds.y + ([req[@"dy"] isKindOfClass:[NSNumber class]] ? [req[@"dy"] intValue] : 0);
            [self moveWindowID:win.globalID toX:nx y:ny];
            return @{@"ok": @YES, @"status": @(SUISEI_OK), @"rev": @(_unifiedDoc.rev), @"window_id": @(win.globalID)};
        }

        YozoraPeer *targetPeer = [_server peerForClientID:route.clientID];
        if (!targetPeer) {
            return @{@"ok": @NO, @"status": @(SUISEI_ERR_STALE_TARGET), @"rev": @(_unifiedDoc.rev)};
        }

        uint32_t actBit = mn_parse_suisei_action(action);
        NSString *valStr = [req[@"value"] isKindOfClass:[NSString class]] ? req[@"value"] : nil;

        yz_sem_action_t sa;
        memset(&sa, 0, sizeof(sa));
        sa.sem_id = route.clientSemID;
        sa.expected_rev = (expectedRev != 0ULL && expectedRev != _unifiedDoc.rev) ? expectedRev : route.clientRev;
        sa.window_id = route.clientWinID;
        sa.action = actBit ? actBit : SUISEI_ACT_PRESS;

        _waitingSemResult = YES;
        _waitClientID = route.clientID;
        _waitSemID = route.clientSemID;
        _gotSemResult = NO;
        memset(&_semResult, 0, sizeof(_semResult));

        BOOL sent = [_server sendSemanticAction:sa value:valStr toPeer:targetPeer];
        if (!sent) {
            _waitingSemResult = NO;
            return @{@"ok": @NO, @"status": @(SUISEI_ERR_NOENT), @"rev": @(_unifiedDoc.rev)};
        }

        /* Pump Yozora briefly so live client responds with SEM_RESULT + updated SuiseiDiff. */
        uint64_t deadlineNs = mn_now_ns() + (uint64_t)kMnActWaitMs * 1000000ULL;
        while (!_gotSemResult && mn_now_ns() < deadlineNs) {
            if (_onActionWaitPump)
                _onActionWaitPump();
            [_server pollOnceTimeoutMs:kMnActPollStepMs];
        }
        /* One extra non-blocking drain to ingest any trailing SuiseiDiff accompanying SEM_RESULT. */
        [_server pollOnceTimeoutMs:0];
        _waitingSemResult = NO;

        if (_gotSemResult) {
            return @{
                @"ok": (_semResult.status == SUISEI_OK ? @YES : @NO),
                @"status": @(_semResult.status),
                @"rev": @(_unifiedDoc.rev),
                @"client_rev": @(_semResult.current_rev),
                @"window_id": @(route.windowGlobalID)
            };
        }

        /* Fallback: if client did not implement SEM_RESULT yet, report dispatched. */
        return @{
            @"ok": @YES,
            @"status": @(SUISEI_OK),
            @"rev": @(_unifiedDoc.rev),
            @"dispatched": @YES,
            @"window_id": @(route.windowGlobalID)
        };
    }

    return @{@"ok": @NO, @"status": @(SUISEI_ERR_INVAL), @"rev": @(_unifiedDoc.rev)};
}

- (NSDictionary *)handleMioRequestDict:(NSDictionary *)req fromPeer:(YozoraPeer *)peer
{
    if (peer) {
        uid_t myUid = geteuid();
        if (!peer.authenticated || (peer.peerEUID != myUid && peer.peerEUID != 0u)) {
            return @{@"ok": @NO, @"error": @"unauthorized peer"};
        }
    }
    if (![req isKindOfClass:[NSDictionary class]])
        return @{@"ok": @NO, @"error": @"invalid request"};
    NSString *op = [req[@"op"] isKindOfClass:[NSString class]] ? req[@"op"] : nil;
    if ([op isEqualToString:@"inspect"])
        return [self handleMioInspect:req];
    if ([op isEqualToString:@"windows"])
        return [self handleMioWindows];
    if ([op isEqualToString:@"act"])
        return [self handleMioAct:req];
    return @{@"ok": @NO, @"error": @"unknown op"};
}

- (void)handleSemanticQuery:(NSData *)payload reqID:(uint32_t)reqID fromPeer:(YozoraPeer *)peer
{
    if (!peer)
        return;
    NSError *err = nil;
    id obj = (payload && payload.length > 0)
                 ? [NSJSONSerialization JSONObjectWithData:payload options:0 error:&err]
                 : nil;
    NSDictionary *reply = [self handleMioRequestDict:([obj isKindOfClass:[NSDictionary class]] ? obj : nil)
                                            fromPeer:peer];
    NSData *outData = mio_json_encode(reply);
    if (!outData)
        outData = [@"{\"ok\":false,\"error\":\"encode failed\"}" dataUsingEncoding:NSUTF8StringEncoding];
    [_server sendSemanticReply:outData reqID:reqID toPeer:peer];
}

@end
