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
    kMnRouteDesktop    = 1u,
    kMnRouteWindow     = 2u,
    kMnRouteTitlebar   = 3u,
    kMnRouteClient     = 4u,
    kMnRouteStatusItem = 5u,
    kMnRouteMenuItem   = 6u,
};

static int32_t mn_level_from_flags(uint32_t role, uint32_t flags)
{
    if (role == YZ_WIN_POPUP || (flags & YZ_WIN_FLAG_POPUP_LEVEL))
        return 101;
    if (role == YZ_WIN_STATUS_ITEM || (flags & YZ_WIN_FLAG_STATUS_LEVEL))
        return 25;
    if (flags & YZ_WIN_FLAG_FLOATING)
        return 3;
    return 0;
}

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
    int64_t rx = (int64_t)r.x;
    int64_t ry = (int64_t)r.y;
    int64_t rw = (int64_t)r.w;
    int64_t rh = (int64_t)r.h;
    int64_t px = (int64_t)x;
    int64_t py = (int64_t)y;
    return rw > 0 && rh > 0 && px >= rx && py >= ry && px < (rx + rw) && py < (ry + rh);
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
@property (nonatomic) uint32_t menuItemID;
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
    MN_RELEASE(_menuItems);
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
    if ([self isSubsurface] || [self isFullContent])
        return 0;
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

- (BOOL)isBorderless { return (_styleMask & YZ_STYLE_BORDERLESS) != 0u || _role == YZ_WIN_STATUS_ITEM || [self isSubsurface]; }
- (BOOL)isTransparent { return (_winFlags & YZ_WIN_FLAG_TRANSPARENT) != 0u || _role == YZ_WIN_STATUS_ITEM; }
- (BOOL)hasShadow { return (_winFlags & YZ_WIN_FLAG_NO_SHADOW) == 0u && _role != YZ_WIN_STATUS_ITEM && ![self isSubsurface]; }
- (BOOL)isMovableByBackground { return (_winFlags & YZ_WIN_FLAG_MOVABLE_BG) != 0u && _role != YZ_WIN_STATUS_ITEM && ![self isSubsurface]; }
- (BOOL)isStatusItem { return _role == YZ_WIN_STATUS_ITEM; }
- (BOOL)isSubsurface { return (_winFlags & YZ_WIN_FLAG_SUBSURFACE) != 0u; }
- (BOOL)isFullContent { return (_styleMask & YZ_STYLE_FULL_CONTENT) != 0u; }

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
    BOOL _bgDragPending;
    BOOL _dragFromBg;
    uint32_t _dragWinID;
    int32_t _dragStartPtrX;
    int32_t _dragStartPtrY;
    int32_t _dragOrigWinX;
    int32_t _dragOrigWinY;

    BOOL _needsComposite;
    uint32_t _activePopupWindowID;
    yz_rect_t _activePopupRect;
    int32_t _hoveredPopupIndex;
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
@synthesize activePopupWindowID = _activePopupWindowID;
@synthesize activePopupRect = _activePopupRect;
@synthesize hoveredPopupIndex = _hoveredPopupIndex;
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
        _hoveredPopupIndex = -1;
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
    _server.onMenuUpdate = ^(YozoraPeer *peer, uint32_t winID, NSArray *items) {
        [weakSelf handleMenuUpdateForPeer:peer windowID:winID items:items];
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
- (NSArray *)windowsOrdered
{
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:_windows.count];
    for (MinatoWindow *w in _windows) {
        if (![w isStatusItem] && ![w isSubsurface])
            [out addObject:w];
    }
    return out;
}

- (NSArray *)statusItemsOrdered
{
    NSMutableArray *out = [NSMutableArray array];
    for (MinatoWindow *w in _windows) {
        if ([w isStatusItem] && w.visible)
            [out addObject:w];
    }
    return out;
}

- (NSArray *)subsurfacesOrdered
{
    NSMutableArray *out = [NSMutableArray array];
    for (MinatoWindow *w in _windows) {
        if ([w isSubsurface] && w.visible)
            [out addObject:w];
    }
    return out;
}

- (NSArray *)subsurfacesForParent:(MinatoWindow *)parent
{
    if (!parent || [parent isSubsurface] || [parent isStatusItem])
        return [NSArray array];
    NSMutableArray *out = [NSMutableArray array];
    for (MinatoWindow *w in _windows) {
        if ([w isSubsurface] && w.visible &&
            w.clientID == parent.clientID &&
            w.parentClientWinID == parent.clientWinID) {
            [out addObject:w];
        }
    }
    return out;
}

- (NSArray *)activePopupItems
{
    if (_activePopupWindowID == 0u)
        return [NSArray array];
    MinatoWindow *w = [self windowForGlobalID:_activePopupWindowID];
    if (!w || w.menuItems.count == 0u)
        return [NSArray array];
    NSMutableArray *top = [NSMutableArray arrayWithCapacity:w.menuItems.count];
    for (YozoraMenuItemState *it in w.menuItems) {
        if (it.parentID == 0u)
            [top addObject:it];
    }
    return top;
}

- (void)dismissActivePopup
{
    if (_activePopupWindowID != 0u) {
        _activePopupWindowID = 0u;
        _activePopupRect = (yz_rect_t){ 0, 0, 0, 0 };
        _hoveredPopupIndex = -1;
        _needsComposite = YES;
        [self rebuildUnifiedSemanticTree];
    }
}

- (void)recomputeActivePopupRect
{
    if (_activePopupWindowID == 0u) {
        _activePopupRect = (yz_rect_t){ 0, 0, 0, 0 };
        return;
    }
    MinatoWindow *w = [self windowForGlobalID:_activePopupWindowID];
    NSArray *items = [self activePopupItems];
    if (!w || items.count == 0u) {
        _activePopupWindowID = 0u;
        _activePopupRect = (yz_rect_t){ 0, 0, 0, 0 };
        _hoveredPopupIndex = -1;
        return;
    }
    int32_t h = kMnPopupPadY * 2;
    for (YozoraMenuItemState *it in items)
        h += (it.flags & YZ_MENU_SEPARATOR) ? kMnPopupSepH : kMnPopupRowH;
    int32_t pw = kMnPopupW;
    int32_t px = w.logicalBounds.x + w.logicalBounds.w - pw;
    if (px < 4) px = 4;
    if (px + pw > (int32_t)_logicalWidth - 4)
        px = (int32_t)_logicalWidth - pw - 4;
    int32_t py = kMnMenubarH + 2;
    _activePopupRect = (yz_rect_t){ px, py, pw, h };
}

- (void)layoutStatusItems
{
    int32_t cursorX = (int32_t)_logicalWidth - 38;
    for (MinatoWindow *w in _windows) {
        if (![w isStatusItem] || !w.visible)
            continue;
        int32_t iw = w.logicalBounds.w > 0 ? w.logicalBounds.w : kMnMenubarH;
        if (iw < 18) iw = 18;
        if (iw > 180) iw = 180;
        cursorX -= iw;
        if (cursorX < 48) cursorX = 48;
        w.logicalBounds = (yz_rect_t){ cursorX, 0, iw, kMnMenubarH };
        cursorX -= 6;
    }
    [self recomputeActivePopupRect];
}

- (void)clearNeedsComposite { _needsComposite = NO; }

- (void)syncZOrderAndFocus
{
    /* Stable insertion sort by windowLevel so floating/status/popup windows stay above normal windows. */
    NSUInteger n = _windows.count;
    for (NSUInteger i = 1u; i < n; i++) {
        MinatoWindow *key = MN_RETAIN(_windows[i]);
        NSInteger j = (NSInteger)i - 1;
        while (j >= 0 && ((MinatoWindow *)_windows[(NSUInteger)j]).windowLevel > key.windowLevel) {
            _windows[(NSUInteger)(j + 1)] = _windows[(NSUInteger)j];
            j--;
        }
        _windows[(NSUInteger)(j + 1)] = key;
        MN_RELEASE(key);
    }
    for (uint32_t i = 0; i < (uint32_t)_windows.count; i++) {
        MinatoWindow *w = _windows[i];
        w.zOrder = i;
        w.focused = (![w isStatusItem] && ![w isSubsurface] && w.globalID == _focusedWindowID);
    }
    [self layoutStatusItems];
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

- (void)clampBounds:(yz_rect_t *)b forWindow:(MinatoWindow *)w
{
    if (w && [w isSubsurface]) {
        if (b->w < 1) b->w = 1;
        if (b->h < 1) b->h = 1;
        if (b->w > 16384) b->w = 16384;
        if (b->h > 16384) b->h = 16384;
        if (b->x < -16384) b->x = -16384;
        if (b->y < -16384) b->y = -16384;
        if (b->x > 16384) b->x = 16384;
        if (b->y > 16384) b->y = 16384;
        return;
    }
    BOOL freeSz = w && ([w isBorderless] || [w isStatusItem]);
    int32_t minW = freeSz ? kMnMinFreeWinDim : kMnMinWinW;
    int32_t minH = freeSz ? kMnMinFreeWinDim : kMnMinWinH;
    if (b->w < minW) b->w = minW;
    if (b->h < minH) b->h = minH;
    if (b->w > 16384) b->w = 16384;
    if (b->h > 16384) b->h = 16384;
    if (w && [w isStatusItem]) {
        if (b->w > 512) b->w = 512;
        b->y = 0;
        b->h = kMnMenubarH;
        return;
    }
    int32_t marginX = (b->w > 64) ? (b->w - 64) : (b->w / 2);
    int32_t minX = -marginX;
    int32_t maxX = (int32_t)_logicalWidth - (b->w > 64 ? 64 : b->w);
    int32_t minY = kMnMenubarH;
    int32_t maxY = (int32_t)_logicalHeight - (freeSz ? 16 : kMnTitlebarH);
    if (b->x < minX) b->x = minX;
    if (b->x > maxX) b->x = maxX;
    if (b->y < minY) b->y = minY;
    if (b->y > maxY) b->y = maxY;
}

- (void)handleMenuUpdateForPeer:(YozoraPeer *)peer windowID:(uint32_t)winID items:(NSArray *)items
{
    if (!peer)
        return;
    MinatoWindow *w = [self windowForClientID:peer.clientID clientWinID:winID];
    if (!w)
        return;
    w.menuItems = items ?: [NSArray array];
    if (_activePopupWindowID == w.globalID)
        [self recomputeActivePopupRect];
    _needsComposite = YES;
    [self rebuildUnifiedSemanticTree];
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
    if (op == YZ_OP_WIN_CREATE || op == YZ_OP_WIN_CONFIG) {
        MinatoWindow *w = [self windowForClientID:peer.clientID clientWinID:ws.windowID];
        BOOL isSub = (ws.config.flags & YZ_WIN_FLAG_SUBSURFACE) != 0u;
        BOOL isStatus = (ws.config.role == YZ_WIN_STATUS_ITEM);
        if (isStatus && isSub)
            return;
        if (isSub) {
            if (ws.config.parent_win_id == 0u || ws.config.parent_win_id == ws.windowID)
                return;
            MinatoWindow *parent = [self windowForClientID:peer.clientID clientWinID:ws.config.parent_win_id];
            if (!parent || [parent isSubsurface] || [parent isStatusItem])
                return;
        }
        BOOL created = NO;
        if (op == YZ_OP_WIN_CREATE) {
            /* Reject duplicate WIN_CREATE when windowID already exists. */
            if (w != nil)
                return;
            NSUInteger peerWinCount = 0u;
            NSUInteger peerSiCount = 0u;
            for (MinatoWindow *ew in _windows) {
                if (ew.clientID == peer.clientID) {
                    peerWinCount++;
                    if ([ew isStatusItem]) peerSiCount++;
                }
            }
            if (peerWinCount >= 128u)
                return;
            if (isStatus && peerSiCount >= 32u)
                return;
            w = MN_AUTORELEASE([[MinatoWindow alloc] init]);
            w.globalID = _nextGlobalWinID++;
            w.clientID = peer.clientID;
            w.clientWinID = ws.windowID;
            w.peerPID = peer.peerPID;
            w.peerEUID = peer.peerEUID;
            w.appID = peer.appID ?: @"sh.kido.client";
            w.visible = YES;
            [_windows addObject:w];
            created = YES;
        } else {
            if (!w)
                return;
            /* Disallow status-item or subsurface role transitions on existing windows. */
            if ([w isStatusItem] != isStatus)
                return;
            if ([w isSubsurface] != isSub)
                return;
        }
        w.surfaceID = ws.config.surface_id;
        w.parentClientWinID = ws.config.parent_win_id;
        w.role = ws.config.role;
        w.styleMask = ws.config.style_mask ? ws.config.style_mask : (YZ_STYLE_TITLED | YZ_STYLE_CLOSABLE);
        w.winFlags = ws.config.flags;
        w.windowLevel = mn_level_from_flags(w.role, w.winFlags);
        w.scale120 = ws.config.scale_120 ? ws.config.scale_120 : _scale120;
        yz_rect_t b = ws.config.logical_bounds;
        if (b.w <= 0) b.w = [w isStatusItem] ? kMnMenubarH : ([w isSubsurface] ? 1 : 480);
        if (b.h <= 0) b.h = [w isStatusItem] ? kMnMenubarH : ([w isSubsurface] ? 1 : 320);
        if (created && ![w isStatusItem] && ![w isSubsurface] && b.x == 0 && b.y == 0) {
            int32_t cascade = (int32_t)((w.globalID - 1u) % 6u) * 36;
            b.x = 64 + cascade;
            b.y = kMnMenubarH + 36 + cascade;
        }
        [self clampBounds:&b forWindow:w];
        w.logicalBounds = b;
        w.title = ws.title.length > 0 ? ws.title : (w.title ?: w.appID);
        if (ws.menuItems.count > 0u)
            w.menuItems = ws.menuItems;

        if (w.surfaceID != 0) {
            YozoraSurfaceState *st = peer.surfaces[@(w.surfaceID)];
            if (st)
                [self applySurfaceState:st toWindow:w];
        }

        if (created && ![w isStatusItem] && ![w isSubsurface])
            _focusedWindowID = w.globalID;
        [self syncZOrderAndFocus];
        _needsComposite = YES;
        if (![w isSubsurface])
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
    if (![_windows containsObject:retained]) {
        MN_RELEASE(retained);
        return;
    }
    if ((_dragging || _bgDragPending) && _dragWinID == retained.globalID) {
        _dragging = NO;
        _bgDragPending = NO;
        _dragFromBg = NO;
        _dragWinID = 0u;
    }
    if (_activePopupWindowID == retained.globalID)
        [self dismissActivePopup];
    [_windows removeObject:retained];
    if (![retained isSubsurface]) {
        NSMutableArray *childSubs = [NSMutableArray array];
        for (MinatoWindow *cand in _windows) {
            if ([cand isSubsurface] &&
                cand.clientID == retained.clientID &&
                cand.parentClientWinID == retained.clientWinID) {
                [childSubs addObject:cand];
            }
        }
        for (MinatoWindow *sub in childSubs) {
            [_windows removeObject:sub];
            if (_onWindowDestroyed)
                _onWindowDestroyed(sub);
            sub.importedTexture = nil;
        }
    }
    if (_focusedWindowID == retained.globalID) {
        MinatoWindow *top = nil;
        for (NSInteger i = (NSInteger)_windows.count - 1; i >= 0; i--) {
            MinatoWindow *cand = _windows[(NSUInteger)i];
            if (![cand isStatusItem] && ![cand isSubsurface]) {
                top = cand;
                break;
            }
        }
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
    if (!w || [w isStatusItem] || [w isSubsurface])
        return NO;
    MinatoWindow *retained = MN_RETAIN(w);
    [_windows removeObject:retained];
    /* Insert at top of same windowLevel band (never lift normal window above floating). */
    NSUInteger ins = _windows.count;
    for (NSUInteger i = 0u; i < _windows.count; i++) {
        MinatoWindow *cur = _windows[i];
        if (cur.windowLevel > retained.windowLevel) {
            ins = i;
            break;
        }
    }
    [_windows insertObject:retained atIndex:ins];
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
    if (!w || [w isSubsurface])
        return NO;
    yz_rect_t b = w.logicalBounds;
    b.x = x;
    b.y = y;
    [self clampBounds:&b forWindow:w];
    w.logicalBounds = b;
    _needsComposite = YES;

    YozoraPeer *peer = [_server peerForClientID:w.clientID];
    if (peer) {
        yz_win_config_t cfg;
        memset(&cfg, 0, sizeof(cfg));
        cfg.role = w.role;
        cfg.style_mask = w.styleMask;
        cfg.flags = w.winFlags;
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
        if (!w.visible || [w isStatusItem] || [w isSubsurface])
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

- (MinatoWindow *)hitTestStatusItemX:(int32_t)x y:(int32_t)y
{
    if (y < 0 || y >= kMnMenubarH)
        return nil;
    for (MinatoWindow *w in _windows) {
        if (!w.visible || ![w isStatusItem])
            continue;
        if (mn_rect_contains(w.logicalBounds, x, y))
            return w;
    }
    return nil;
}

- (int32_t)popupItemIndexAtX:(int32_t)x y:(int32_t)y
{
    if (_activePopupWindowID == 0u || !mn_rect_contains(_activePopupRect, x, y))
        return -1;
    NSArray *items = [self activePopupItems];
    int32_t curY = _activePopupRect.y + kMnPopupPadY;
    for (NSUInteger i = 0u; i < items.count; i++) {
        YozoraMenuItemState *it = items[i];
        int32_t rh = (it.flags & YZ_MENU_SEPARATOR) ? kMnPopupSepH : kMnPopupRowH;
        if (y >= curY && y < curY + rh)
            return (it.flags & YZ_MENU_SEPARATOR) ? -1 : (int32_t)i;
        curY += rh;
    }
    return -1;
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
    if (lx < -32768) lx = -32768;
    if (lx > 32767) lx = 32767;
    if (ly < -32768) ly = -32768;
    if (ly > 32767) ly = 32767;
    outEv.x_q16 = (int32_t)((uint32_t)lx << 16);
    outEv.y_q16 = (int32_t)((uint32_t)ly << 16);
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
        /* 1. Active statusbar popup menu click handling. */
        if (_activePopupWindowID != 0u) {
            int32_t rowIdx = [self popupItemIndexAtX:_pointerX y:_pointerY];
            if (rowIdx >= 0) {
                MinatoWindow *owner = [self windowForGlobalID:_activePopupWindowID];
                NSArray *items = [self activePopupItems];
                if (owner && (NSUInteger)rowIdx < items.count) {
                    YozoraMenuItemState *it = items[(NSUInteger)rowIdx];
                    if ((it.flags & YZ_MENU_ENABLED) && !(it.flags & YZ_MENU_SEPARATOR)) {
                        YozoraPeer *peer = [_server peerForClientID:owner.clientID];
                        if (peer)
                            [_server sendMenuInvoke:it.itemID windowID:owner.clientWinID toPeer:peer];
                    }
                }
                [self dismissActivePopup];
                break;
            }
            if (mn_rect_contains(_activePopupRect, _pointerX, _pointerY))
                break;
            MinatoWindow *siSame = [self hitTestStatusItemX:_pointerX y:_pointerY];
            uint32_t prevPopup = _activePopupWindowID;
            [self dismissActivePopup];
            if (siSame && siSame.globalID == prevPopup)
                break;
        }

        /* 2. Top-bar NSStatusItem hit test. */
        MinatoWindow *siHit = [self hitTestStatusItemX:_pointerX y:_pointerY];
        if (siHit) {
            if (siHit.menuItems.count > 0u) {
                _activePopupWindowID = siHit.globalID;
                _hoveredPopupIndex = -1;
                [self recomputeActivePopupRect];
                _needsComposite = YES;
                [self rebuildUnifiedSemanticTree];
            } else {
                [self forwardInput:ev toWindow:siHit
                            localX:(_pointerX - siHit.logicalBounds.x)
                            localY:(_pointerY - siHit.logicalBounds.y)];
            }
            break;
        }

        /* 3. Regular / floating window hit test. */
        BOOL inTitle = NO;
        MinatoWindow *hit = [self hitTestX:_pointerX y:_pointerY outInTitlebar:&inTitle];
        if (!hit)
            break;
        [self focusWindowID:hit.globalID];
        BOOL hasFloatingTrafficLights = [hit isFullContent] && ![hit isBorderless] &&
                                        ((hit.styleMask & YZ_STYLE_TITLED) != 0u);
        if (!inTitle && ev.code == 0u && hasFloatingTrafficLights) {
            int32_t closeCx = hit.logicalBounds.x + 24;
            int32_t closeCy = hit.logicalBounds.y + 28;
            int64_t dx = (int64_t)_pointerX - (int64_t)closeCx;
            int64_t dy = (int64_t)_pointerY - (int64_t)closeCy;
            if ((hit.styleMask & YZ_STYLE_CLOSABLE) &&
                (dx * dx + dy * dy <= (int64_t)kMnCloseBtnR * (int64_t)kMnCloseBtnR)) {
                [self closeWindowID:hit.globalID];
                break;
            }
        }
        BOOL inFullContentHeader = !inTitle && hasFloatingTrafficLights &&
                                   (_pointerY >= hit.logicalBounds.y &&
                                    _pointerY < hit.logicalBounds.y + 56);
        if (inTitle && ev.code == 0u) {
            int32_t closeCx = hit.logicalBounds.x + kMnCloseBtnX;
            int32_t closeCy = hit.logicalBounds.y + kMnCloseBtnY;
            int64_t dx = (int64_t)_pointerX - (int64_t)closeCx;
            int64_t dy = (int64_t)_pointerY - (int64_t)closeCy;
            if ((hit.styleMask & YZ_STYLE_CLOSABLE) &&
                (dx * dx + dy * dy <= (int64_t)kMnCloseBtnR * (int64_t)kMnCloseBtnR)) {
                [self closeWindowID:hit.globalID];
            } else {
                _dragging = YES;
                _bgDragPending = NO;
                _dragFromBg = NO;
                _dragWinID = hit.globalID;
                _dragStartPtrX = _pointerX;
                _dragStartPtrY = _pointerY;
                _dragOrigWinX = hit.logicalBounds.x;
                _dragOrigWinY = hit.logicalBounds.y;
            }
        } else if (ev.code == 0u && ([hit isMovableByBackground] || inFullContentHeader)) {
            _dragging = NO;
            _bgDragPending = YES;
            _dragFromBg = YES;
            _dragWinID = hit.globalID;
            _dragStartPtrX = _pointerX;
            _dragStartPtrY = _pointerY;
            _dragOrigWinX = hit.logicalBounds.x;
            _dragOrigWinY = hit.logicalBounds.y;
            yz_rect_t cb = [hit contentBounds];
            [self forwardInput:ev toWindow:hit localX:(_pointerX - cb.x) localY:(_pointerY - cb.y)];
        } else {
            yz_rect_t cb = [hit contentBounds];
            [self forwardInput:ev toWindow:hit localX:(_pointerX - cb.x) localY:(_pointerY - cb.y)];
        }
        break;
    }

    case KMTL_IN_EV_PTR_MOVE: {
        if (_activePopupWindowID != 0u) {
            int32_t nh = [self popupItemIndexAtX:_pointerX y:_pointerY];
            if (nh != _hoveredPopupIndex) {
                _hoveredPopupIndex = nh;
                _needsComposite = YES;
            }
        }
        if (_bgDragPending && !_dragging) {
            int64_t ddx = (int64_t)_pointerX - (int64_t)_dragStartPtrX;
            int64_t ddy = (int64_t)_pointerY - (int64_t)_dragStartPtrY;
            if (ddx * ddx + ddy * ddy >= 16) {
                _dragging = YES;
                _bgDragPending = NO;
            }
        }
        if (_dragging) {
            int64_t nx64 = (int64_t)_dragOrigWinX + ((int64_t)_pointerX - (int64_t)_dragStartPtrX);
            int64_t ny64 = (int64_t)_dragOrigWinY + ((int64_t)_pointerY - (int64_t)_dragStartPtrY);
            if (nx64 < -32768) nx64 = -32768;
            if (nx64 > 32767) nx64 = 32767;
            if (ny64 < -32768) ny64 = -32768;
            if (ny64 > 32767) ny64 = 32767;
            [self moveWindowID:_dragWinID toX:(int32_t)nx64 y:(int32_t)ny64];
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
        if ((_dragging || _bgDragPending) && ev.code == 0u) {
            BOOL wasBg = _dragFromBg;
            uint32_t bid = _dragWinID;
            _dragging = NO;
            _bgDragPending = NO;
            _dragFromBg = NO;
            _dragWinID = 0u;
            if (wasBg && bid != 0u) {
                MinatoWindow *bw = [self windowForGlobalID:bid];
                if (bw) {
                    yz_rect_t cb = [bw contentBounds];
                    [self forwardInput:ev toWindow:bw localX:(_pointerX - cb.x) localY:(_pointerY - cb.y)];
                }
            }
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

    NSUInteger topLevelCount = 0u;
    for (MinatoWindow *w in _windows) {
        if (![w isSubsurface])
            topLevelCount++;
    }
    NSString *deskVal = [NSString stringWithFormat:@"%ux%u@%.2fx wins=%lu",
                         _logicalWidth, _logicalHeight,
                         (double)_scale120 / (double)YZ_SCALE_BASE,
                         (unsigned long)topLevelCount];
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

    /* Expose top Menubar + NSStatusItem entries and attached NSMenuItem actions to Suisei/Mio MCP. */
    NSArray *statusItems = [self statusItemsOrdered];
    if (statusItems.count > 0u) {
        uint64_t mbID = [_unifiedDoc upsertNodeWithParent:deskID
                                                     role:SUISEI_ROLE_MENUBAR
                                               identifier:@"menubar"
                                                    label:@"Menubar"
                                                    value:[NSString stringWithFormat:@"items=%lu", (unsigned long)statusItems.count]
                                                      key:@"menubar_root"
                                                   states:SUISEI_ST_READY
                                                  actions:0u
                                                   bounds:(suisei_rect_t){0, 0, (int32_t)_logicalWidth, kMnMenubarH}];
        [nextIDs addObject:@(mbID)];
        for (MinatoWindow *si in statusItems) {
            BOOL expanded = (_activePopupWindowID == si.globalID);
            suisei_rect_t sib = { si.logicalBounds.x, si.logicalBounds.y, si.logicalBounds.w, si.logicalBounds.h };
            uint32_t siStates = SUISEI_ST_READY | (expanded ? SUISEI_ST_EXPANDED : 0u);
            uint64_t siNodeID = [_unifiedDoc upsertNodeWithParent:mbID
                                                             role:SUISEI_ROLE_STATUS
                                                       identifier:si.appID
                                                            label:(si.title.length > 0 ? si.title : si.appID)
                                                            value:(expanded ? @"open" : @"closed")
                                                              key:[NSString stringWithFormat:@"status_%u", si.globalID]
                                                           states:siStates
                                                          actions:SUISEI_ACT_PRESS | SUISEI_ACT_MENU
                                                           bounds:sib];
            [nextIDs addObject:@(siNodeID)];
            MinatoSemRoute *siRoute = MN_AUTORELEASE([[MinatoSemRoute alloc] init]);
            siRoute.kind = kMnRouteStatusItem;
            siRoute.windowGlobalID = si.globalID;
            siRoute.clientID = si.clientID;
            siRoute.clientWinID = si.clientWinID;
            siRoute.screenBounds = sib;
            _semRoutes[@(siNodeID)] = siRoute;

            int32_t rowY = kMnMenubarH + kMnPopupPadY;
            for (YozoraMenuItemState *mi in si.menuItems) {
                if (mi.parentID != 0u || (mi.flags & YZ_MENU_SEPARATOR)) {
                    if (mi.parentID == 0u) rowY += kMnPopupSepH;
                    continue;
                }
                uint32_t mStates = SUISEI_ST_READY;
                if (!(mi.flags & YZ_MENU_ENABLED)) mStates |= SUISEI_ST_DISABLED;
                if (mi.flags & YZ_MENU_CHECKED) mStates |= SUISEI_ST_CHECKED;
                suisei_rect_t mb = { sib.x, rowY, kMnPopupW, kMnPopupRowH };
                rowY += kMnPopupRowH;
                uint64_t miNodeID = [_unifiedDoc upsertNodeWithParent:siNodeID
                                                                 role:SUISEI_ROLE_MENU_ITEM
                                                           identifier:nil
                                                                label:(mi.title.length > 0 ? mi.title : @"Item")
                                                                value:(mi.flags & YZ_MENU_CHECKED) ? @"checked" : @""
                                                                  key:[NSString stringWithFormat:@"mi_%u_%u", si.globalID, mi.itemID]
                                                               states:mStates
                                                              actions:(mi.flags & YZ_MENU_ENABLED) ? SUISEI_ACT_PRESS : 0u
                                                               bounds:mb];
                [nextIDs addObject:@(miNodeID)];
                MinatoSemRoute *miRoute = MN_AUTORELEASE([[MinatoSemRoute alloc] init]);
                miRoute.kind = kMnRouteMenuItem;
                miRoute.windowGlobalID = si.globalID;
                miRoute.clientID = si.clientID;
                miRoute.clientWinID = si.clientWinID;
                miRoute.menuItemID = mi.itemID;
                miRoute.screenBounds = mb;
                _semRoutes[@(miNodeID)] = miRoute;
            }
        }
    }

    for (MinatoWindow *w in _windows) {
        if ([w isStatusItem] || [w isSubsurface])
            continue;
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
            @"parent_window_id": @(w.parentClientWinID),
            @"is_subsurface": @([w isSubsurface]),
            @"is_full_content": @([w isFullContent]),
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

- (void)synthesizeKeyCode:(uint16_t)code flags:(uint32_t)flags
{
    uint64_t t = mn_now_ns();
    kmtl_input_event_t dn = {
        .timestamp_ns = t,
        .type = KMTL_IN_EV_KEY_DOWN,
        .code = code,
        .flags = flags | KMTL_INPUT_FLAG_SYNTHETIC,
    };
    kmtl_input_event_t up = {
        .timestamp_ns = t + 1000ULL,
        .type = KMTL_IN_EV_KEY_UP,
        .code = code,
        .flags = flags | KMTL_INPUT_FLAG_SYNTHETIC,
    };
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
    if (route.kind == kMnRouteStatusItem) {
        if (!win)
            return @{@"ok": @NO, @"status": @(SUISEI_ERR_STALE_TARGET), @"rev": @(_unifiedDoc.rev)};
        if (_activePopupWindowID == win.globalID) {
            [self dismissActivePopup];
        } else {
            _activePopupWindowID = win.globalID;
            _hoveredPopupIndex = -1;
            [self recomputeActivePopupRect];
            _needsComposite = YES;
            [self rebuildUnifiedSemanticTree];
        }
        return @{
            @"ok": @YES,
            @"status": @(SUISEI_OK),
            @"rev": @(_unifiedDoc.rev),
            @"window_id": @(win.globalID),
            @"popup_open": @(_activePopupWindowID == win.globalID)
        };
    }

    if (route.kind == kMnRouteMenuItem) {
        YozoraPeer *targetPeer = [_server peerForClientID:route.clientID];
        if (!targetPeer)
            return @{@"ok": @NO, @"status": @(SUISEI_ERR_STALE_TARGET), @"rev": @(_unifiedDoc.rev)};
        BOOL sent = [_server sendMenuInvoke:route.menuItemID windowID:route.clientWinID toPeer:targetPeer];
        [self dismissActivePopup];
        return @{
            @"ok": sent ? @YES : @NO,
            @"status": @(sent ? SUISEI_OK : SUISEI_ERR_NOENT),
            @"rev": @(_unifiedDoc.rev),
            @"menu_item_id": @(route.menuItemID)
        };
    }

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
        } else if ([action isEqualToString:@"key"]) {
            if (![req[@"code"] isKindOfClass:[NSNumber class]]) {
                return @{@"ok": @NO, @"status": @(SUISEI_ERR_INVAL), @"rev": @(_unifiedDoc.rev), @"error": @"missing or non-numeric key code"};
            }
            long long rawCode = [req[@"code"] longLongValue];
            if (rawCode < 0 || rawCode > 65535) {
                return @{@"ok": @NO, @"status": @(SUISEI_ERR_INVAL), @"rev": @(_unifiedDoc.rev), @"error": @"key code out of range"};
            }
            [self focusWindowID:win.globalID];
            uint16_t kc = (uint16_t)rawCode;
            uint32_t fl = [req[@"flags"] isKindOfClass:[NSNumber class]]
                              ? (uint32_t)[req[@"flags"] unsignedIntValue] : 0u;
            [self synthesizeKeyCode:kc flags:fl];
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
