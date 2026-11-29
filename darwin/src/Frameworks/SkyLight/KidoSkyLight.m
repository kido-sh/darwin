/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#define KIDO_IOSURFACE_NO_APPLE_ALIAS 1
#import <Foundation/Foundation.h>
#import "../Yozora/YozoraClient.h"
#import "../IOSurface/IOSurface.h"
#import "Headers/SkyLight.h"

#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

#if __has_feature(objc_arc)
#define KSL_RETAIN(x) (x)
#define KSL_RELEASE(x) ((void)(x))
#define KSL_AUTORELEASE(x) (x)
#define KSL_SUPER_DEALLOC() do {} while (0)
#else
#define KSL_RETAIN(x) [(x) retain]
#define KSL_RELEASE(x) [(x) release]
#define KSL_AUTORELEASE(x) [(x) autorelease]
#define KSL_SUPER_DEALLOC() [super dealloc]
#endif

enum {
    kKslMainConnID  = 1,
    kKslMainDispID  = 1u,
    kKslDefDispW    = 1280u,
    kKslDefDispH    = 720u,
    kKslInitPollCnt = 20,
    kKslInitPollMs  = 5,
    kKslRegionMagic = 0x52474E53u, /* "SGNR" */
};

typedef struct ksl_region {
    uint32_t magic;
    CGRect rect;
} ksl_region_t;

@interface KidoSLSurface : NSObject
@property (nonatomic) CGSSurfaceID sid;
@property (nonatomic) uint32_t yzSurfaceID;
@property (nonatomic) uint32_t width;
@property (nonatomic) uint32_t height;
@property (nonatomic) uint32_t pixelFormat;
@property (nonatomic) uint32_t bytesPerRow;
@property (nonatomic) uint32_t scale120;
@property (nonatomic) BOOL hasToken;
- (const uint8_t *)tokenBytes;
- (void)setTokenBytes:(const uint8_t [YZ_TOKEN_LEN])token;
@end

@implementation KidoSLSurface {
    uint8_t _token[YZ_TOKEN_LEN];
}
- (const uint8_t *)tokenBytes { return _token; }
- (void)setTokenBytes:(const uint8_t [YZ_TOKEN_LEN])token
{
    if (token) {
        memcpy(_token, token, YZ_TOKEN_LEN);
        _hasToken = YES;
    }
}
@end

@interface KidoSLWindow : NSObject
@property (nonatomic) CGSWindowID wid;
@property (nonatomic) uint32_t yzWindowID;
@property (nonatomic) CGRect bounds;
@property (nonatomic) uint32_t styleMask;
@property (nonatomic) uint32_t role;
@property (nonatomic) uint32_t winFlags;
@property (nonatomic) int32_t level;
@property (nonatomic) int32_t blurRadius;
@property (nonatomic) int backingType;
@property (nonatomic) BOOL ordered;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, retain) NSMutableDictionary *surfaces;
@property (nonatomic) CGSSurfaceID primarySid;
@end

@implementation KidoSLWindow

- (instancetype)init
{
    self = [super init];
    if (self) {
        _styleMask = YZ_STYLE_TITLED | YZ_STYLE_CLOSABLE;
        _role = YZ_WIN_NORMAL;
        _surfaces = [[NSMutableDictionary alloc] init];
    }
    return self;
}

- (void)dealloc
{
    KSL_RELEASE(_title);
    KSL_RELEASE(_surfaces);
    KSL_SUPER_DEALLOC();
}

@end

@interface KidoSLConnection : NSObject
@property (nonatomic) CGSConnectionID cid;
@property (nonatomic, retain) YozoraClient *client;
@property (nonatomic, retain) NSMutableDictionary *windows;
@property (nonatomic) CGSWindowID nextWid;
@property (nonatomic) CGSSurfaceID nextSid;
@property (nonatomic) BOOL attemptedEnvConnect;
@end

@implementation KidoSLConnection

- (instancetype)initWithCID:(CGSConnectionID)cid appID:(NSString *)appID
{
    self = [super init];
    if (self) {
        _cid = cid;
        _client = [[YozoraClient alloc] initWithAppID:(appID.length > 0 ? appID : @"sh.kido.appkit")];
        _windows = [[NSMutableDictionary alloc] init];
        _nextWid = 1u;
        _nextSid = 1u;
    }
    return self;
}

- (void)dealloc
{
    [_client disconnect];
    KSL_RELEASE(_client);
    KSL_RELEASE(_windows);
    KSL_SUPER_DEALLOC();
}

@end

static pthread_mutex_t gKslLock = PTHREAD_MUTEX_INITIALIZER;
static KidoSLConnection *gKslMainConn = nil;
static uint64_t gKslConnGen = 0ULL;
static _Atomic uint64_t gKslModFlags = 0ULL;
static char gKslAppID[64] = "sh.kido.appkit";

static void ksl_pump_handshake_unlocked(YozoraClient *cli)
{
    if (!cli || !cli.connected)
        return;
    for (int i = 0; i < kKslInitPollCnt && !cli.hasOutputInfo; i++)
        [cli pollEventsTimeoutMs:kKslInitPollMs];
}

static KidoSLConnection *ksl_ensure_main_conn_locked(YozoraClient **outNeedEnvCli)
{
    if (outNeedEnvCli) *outNeedEnvCli = nil;
    if (!gKslMainConn) {
        NSString *appID = [NSString stringWithUTF8String:gKslAppID];
        gKslMainConn = [[KidoSLConnection alloc] initWithCID:kKslMainConnID appID:appID];
        gKslConnGen++;
    }
    if (!gKslMainConn.client.connected && !gKslMainConn.attemptedEnvConnect) {
        gKslMainConn.attemptedEnvConnect = YES;
        const char *env = getenv(YZ_ENV_DISPLAY);
        if (env && env[0] && outNeedEnvCli)
            *outNeedEnvCli = KSL_RETAIN(gKslMainConn.client);
    }
    return gKslMainConn;
}

static void ksl_finish_env_connect_unlocked(YozoraClient *cli)
{
    if (!cli) return;
    NSError *err = nil;
    if ([cli connectFromEnvironment:&err])
        ksl_pump_handshake_unlocked(cli);
    KSL_RELEASE(cli);
}

static KidoSLConnection *ksl_lookup_conn_locked(CGSConnectionID cid)
{
    KidoSLConnection *conn = ksl_ensure_main_conn_locked(NULL);
    if (cid == 0 || cid == conn.cid)
        return conn;
    return nil;
}

static yz_win_config_t ksl_build_win_config(KidoSLConnection *conn, KidoSLWindow *win)
{
    uint32_t scale120 = (conn && conn.client.hasOutputInfo && conn.client.outputInfo.scale_120 > 0)
                            ? conn.client.outputInfo.scale_120
                            : YZ_SCALE_1X;
    uint32_t surfID = 0u;
    if (win.primarySid != 0u) {
        KidoSLSurface *s = win.surfaces[@(win.primarySid)];
        if (s)
            surfID = s.yzSurfaceID;
    }
    yz_win_config_t cfg;
    memset(&cfg, 0, sizeof(cfg));
    cfg.role = win.role;
    cfg.style_mask = win.styleMask;
    uint32_t wf = win.winFlags & ~(YZ_WIN_FLAG_FLOATING | YZ_WIN_FLAG_STATUS_LEVEL | YZ_WIN_FLAG_POPUP_LEVEL);
    if (win.level >= 100)
        wf |= YZ_WIN_FLAG_POPUP_LEVEL;
    else if (win.level >= 25)
        wf |= YZ_WIN_FLAG_STATUS_LEVEL;
    else if (win.level >= 3)
        wf |= YZ_WIN_FLAG_FLOATING;
    cfg.flags = wf;
    cfg.surface_id = surfID;
    cfg.logical_bounds.x = (int32_t)llround(win.bounds.origin.x);
    cfg.logical_bounds.y = (int32_t)llround(win.bounds.origin.y);
    cfg.logical_bounds.w = (int32_t)llround(win.bounds.size.width);
    cfg.logical_bounds.h = (int32_t)llround(win.bounds.size.height);
    cfg.scale_120 = scale120;
    cfg.phys_w = yz_scale_phys((uint32_t)(cfg.logical_bounds.w > 0 ? cfg.logical_bounds.w : 1), scale120);
    cfg.phys_h = yz_scale_phys((uint32_t)(cfg.logical_bounds.h > 0 ? cfg.logical_bounds.h : 1), scale120);
    return cfg;
}

static void ksl_sync_ordered_window_locked(KidoSLConnection *conn, KidoSLWindow *win, BOOL updateExisting)
{
    if (!conn || !win || !conn.client.connected || !win.ordered)
        return;
    yz_win_config_t cfg = ksl_build_win_config(conn, win);
    if (win.yzWindowID == 0u) {
        win.yzWindowID = [conn.client createWindowWithConfig:cfg];
        if (win.yzWindowID != 0u && win.title.length > 0)
            [conn.client setWindowTitle:win.title forWindow:win.yzWindowID];
    } else if (updateExisting) {
        [conn.client updateWindowConfig:cfg forWindow:win.yzWindowID];
    }
}

/* --- Region Helpers --- */

CGError CGSNewRegionWithRect(const CGRect *rect, CGSRegionObj *outRegion)
{
    if (!rect || !outRegion)
        return kCGErrorIllegalArgument;
    ksl_region_t *r = (ksl_region_t *)calloc(1, sizeof(ksl_region_t));
    if (!r)
        return kCGErrorCannotComplete;
    r->magic = kKslRegionMagic;
    r->rect = *rect;
    *outRegion = (CGSRegionObj)r;
    return kCGErrorSuccess;
}

CGError CGSReleaseRegion(CGSRegionObj region)
{
    if (!region)
        return kCGErrorSuccess;
    ksl_region_t *r = (ksl_region_t *)region;
    if (r->magic != kKslRegionMagic)
        return kCGErrorIllegalArgument;
    r->magic = 0u;
    free(r);
    return kCGErrorSuccess;
}

CGError CGSGetRegionBounds(CGSRegionObj region, CGRect *outRect)
{
    if (!region || !outRect)
        return kCGErrorIllegalArgument;
    const ksl_region_t *r = (const ksl_region_t *)region;
    if (r->magic != kKslRegionMagic)
        return kCGErrorIllegalArgument;
    *outRect = r->rect;
    return kCGErrorSuccess;
}

/* --- Connection Management --- */

CGSConnectionID CGSMainConnectionID(void)
{
    YozoraClient *needEnv = nil;
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_ensure_main_conn_locked(&needEnv);
    CGSConnectionID cid = conn ? conn.cid : 0;
    pthread_mutex_unlock(&gKslLock);
    ksl_finish_env_connect_unlocked(needEnv);
    return cid;
}

SLSConnectionID SLSMainConnectionID(void) { return CGSMainConnectionID(); }
CGSConnectionID CGSDefaultConnectionForThread(void) { return CGSMainConnectionID(); }
SLSConnectionID SLSDefaultConnectionForThread(void) { return CGSMainConnectionID(); }

/* --- Window Lifecycle & Geometry --- */

CGError CGSNewWindow(CGSConnectionID cid,
                     int backingType,
                     float x,
                     float y,
                     CGSRegionObj region,
                     CGSWindowID *outWid)
{
    if (!outWid)
        return kCGErrorIllegalArgument;
    CGRect shape = { { 0.0, 0.0 }, { 480.0, 320.0 } };
    if (region) {
        if (CGSGetRegionBounds(region, &shape) != kCGErrorSuccess)
            return kCGErrorIllegalArgument;
    }

    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    if (!conn) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorInvalidConnection;
    }
    KidoSLWindow *win = KSL_AUTORELEASE([[KidoSLWindow alloc] init]);
    win.wid = conn.nextWid++;
    win.backingType = backingType;
    win.bounds = (CGRect){
        { (CGFloat)x + shape.origin.x, (CGFloat)y + shape.origin.y },
        { shape.size.width > 0.0 ? shape.size.width : 1.0,
          shape.size.height > 0.0 ? shape.size.height : 1.0 }
    };
    conn.windows[@(win.wid)] = win;
    *outWid = win.wid;
    pthread_mutex_unlock(&gKslLock);
    return kCGErrorSuccess;
}

CGError SLSNewWindow(SLSConnectionID cid, int backingType, float x, float y,
                     SLSRegionObj region, SLSWindowID *outWid)
{
    return CGSNewWindow(cid, backingType, x, y, region, outWid);
}

CGError CGSReleaseWindow(CGSConnectionID cid, CGSWindowID wid)
{
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    if (!conn) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorInvalidConnection;
    }
    KidoSLWindow *win = conn.windows[@(wid)];
    if (!win) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorIllegalArgument;
    }
    if (conn.client.connected) {
        if (win.yzWindowID != 0u) {
            [conn.client destroyWindow:win.yzWindowID];
            win.yzWindowID = 0u;
        }
        for (NSNumber *sk in [win.surfaces allKeys]) {
            KidoSLSurface *s = win.surfaces[sk];
            if (s.yzSurfaceID != 0u) {
                [conn.client destroySurface:s.yzSurfaceID];
                s.yzSurfaceID = 0u;
            }
        }
    }
    [conn.windows removeObjectForKey:@(wid)];
    pthread_mutex_unlock(&gKslLock);
    return kCGErrorSuccess;
}

CGError SLSReleaseWindow(SLSConnectionID cid, SLSWindowID wid)
{
    return CGSReleaseWindow(cid, wid);
}

CGError CGSOrderWindow(CGSConnectionID cid,
                       CGSWindowID wid,
                       CGSWindowOrderingMode place,
                       CGSWindowID relativeToWindowID)
{
    (void)relativeToWindowID;
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    if (!conn) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorInvalidConnection;
    }
    KidoSLWindow *win = conn.windows[@(wid)];
    if (!win) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorIllegalArgument;
    }
    if (place == kCGSOrderOut) {
        win.ordered = NO;
        if (conn.client.connected && win.yzWindowID != 0u) {
            [conn.client destroyWindow:win.yzWindowID];
            win.yzWindowID = 0u;
        }
    } else {
        win.ordered = YES;
        ksl_sync_ordered_window_locked(conn, win, NO);
    }
    pthread_mutex_unlock(&gKslLock);
    return kCGErrorSuccess;
}

CGError SLSOrderWindow(SLSConnectionID cid, SLSWindowID wid,
                       CGSWindowOrderingMode place, SLSWindowID relativeToWindowID)
{
    return CGSOrderWindow(cid, wid, place, relativeToWindowID);
}

CGError CGSMoveWindow(CGSConnectionID cid, CGSWindowID wid, const CGPoint *point)
{
    if (!point)
        return kCGErrorIllegalArgument;
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    if (!conn) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorInvalidConnection;
    }
    KidoSLWindow *win = conn.windows[@(wid)];
    if (!win) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorIllegalArgument;
    }
    CGRect b = win.bounds;
    b.origin = *point;
    win.bounds = b;
    if (win.ordered && conn.client.connected)
        ksl_sync_ordered_window_locked(conn, win, YES);
    pthread_mutex_unlock(&gKslLock);
    return kCGErrorSuccess;
}

CGError SLSMoveWindow(SLSConnectionID cid, SLSWindowID wid, const CGPoint *point)
{
    return CGSMoveWindow(cid, wid, point);
}

CGError CGSSetWindowShape(CGSConnectionID cid,
                          CGSWindowID wid,
                          float xOffset,
                          float yOffset,
                          CGSRegionObj shape)
{
    if (!shape)
        return kCGErrorIllegalArgument;
    CGRect r;
    if (CGSGetRegionBounds(shape, &r) != kCGErrorSuccess)
        return kCGErrorIllegalArgument;

    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    if (!conn) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorInvalidConnection;
    }
    KidoSLWindow *win = conn.windows[@(wid)];
    if (!win) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorIllegalArgument;
    }
    win.bounds = (CGRect){
        { (CGFloat)xOffset + r.origin.x, (CGFloat)yOffset + r.origin.y },
        { r.size.width > 0.0 ? r.size.width : 1.0,
          r.size.height > 0.0 ? r.size.height : 1.0 }
    };
    if (win.ordered && conn.client.connected)
        ksl_sync_ordered_window_locked(conn, win, YES);
    pthread_mutex_unlock(&gKslLock);
    return kCGErrorSuccess;
}

CGError SLSSetWindowShape(SLSConnectionID cid, SLSWindowID wid,
                          float xOffset, float yOffset, SLSRegionObj shape)
{
    return CGSSetWindowShape(cid, wid, xOffset, yOffset, shape);
}

CGError CGSSetWindowTitle(CGSConnectionID cid, CGSWindowID wid, CFStringRef title)
{
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    if (!conn) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorInvalidConnection;
    }
    KidoSLWindow *win = conn.windows[@(wid)];
    if (!win) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorIllegalArgument;
    }
    NSString *nsTitle = title ? (__bridge NSString *)title : @"";
    win.title = nsTitle;
    if (conn.client.connected && win.yzWindowID != 0u)
        [conn.client setWindowTitle:nsTitle forWindow:win.yzWindowID];
    pthread_mutex_unlock(&gKslLock);
    return kCGErrorSuccess;
}

CGError SLSSetWindowTitle(SLSConnectionID cid, SLSWindowID wid, CFStringRef title)
{
    return CGSSetWindowTitle(cid, wid, title);
}

CGError CGSGetWindowBounds(CGSConnectionID cid, CGSWindowID wid, CGRect *outBounds)
{
    if (!outBounds)
        return kCGErrorIllegalArgument;
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    if (!conn) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorInvalidConnection;
    }
    KidoSLWindow *win = conn.windows[@(wid)];
    if (!win) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorIllegalArgument;
    }
    *outBounds = win.bounds;
    pthread_mutex_unlock(&gKslLock);
    return kCGErrorSuccess;
}

CGError SLSGetWindowBounds(SLSConnectionID cid, SLSWindowID wid, CGRect *outBounds)
{
    return CGSGetWindowBounds(cid, wid, outBounds);
}

/* --- Surface Binding & Flushing --- */

CGError CGSAddSurface(CGSConnectionID cid, CGSWindowID wid, CGSSurfaceID *outSid)
{
    if (!outSid)
        return kCGErrorIllegalArgument;
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    if (!conn) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorInvalidConnection;
    }
    KidoSLWindow *win = conn.windows[@(wid)];
    if (!win) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorIllegalArgument;
    }
    KidoSLSurface *surf = KSL_AUTORELEASE([[KidoSLSurface alloc] init]);
    surf.sid = conn.nextSid++;
    if (conn.client.connected)
        surf.yzSurfaceID = [conn.client createSurface];
    win.surfaces[@(surf.sid)] = surf;
    if (win.primarySid == 0u)
        win.primarySid = surf.sid;
    *outSid = surf.sid;
    pthread_mutex_unlock(&gKslLock);
    return kCGErrorSuccess;
}

CGError SLSAddSurface(SLSConnectionID cid, SLSWindowID wid, SLSSurfaceID *outSid)
{
    return CGSAddSurface(cid, wid, outSid);
}

CGError CGSRemoveSurface(CGSConnectionID cid, CGSWindowID wid, CGSSurfaceID sid)
{
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    if (!conn) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorInvalidConnection;
    }
    KidoSLWindow *win = conn.windows[@(wid)];
    if (!win) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorIllegalArgument;
    }
    KidoSLSurface *surf = win.surfaces[@(sid)];
    if (!surf) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorIllegalArgument;
    }
    if (conn.client.connected && surf.yzSurfaceID != 0u)
        [conn.client destroySurface:surf.yzSurfaceID];
    [win.surfaces removeObjectForKey:@(sid)];
    if (win.primarySid == sid)
        win.primarySid = 0u;
    pthread_mutex_unlock(&gKslLock);
    return kCGErrorSuccess;
}

CGError SLSRemoveSurface(SLSConnectionID cid, SLSWindowID wid, SLSSurfaceID sid)
{
    return CGSRemoveSurface(cid, wid, sid);
}

CGError KidoSkyLightBindSurfaceWithSync(CGSConnectionID cid,
                                        CGSWindowID wid,
                                        CGSSurfaceID sid,
                                        uint32_t width,
                                        uint32_t height,
                                        uint32_t pixelFormat,
                                        uint32_t bytesPerRow,
                                        uint32_t scale120,
                                        const uint8_t token[16],
                                        uint64_t acquireEventID,
                                        uint64_t acquireValue)
{
    if (!token || width == 0u || height == 0u)
        return kCGErrorIllegalArgument;
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    if (!conn) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorInvalidConnection;
    }
    KidoSLWindow *win = conn.windows[@(wid)];
    KidoSLSurface *surf = win ? win.surfaces[@(sid)] : nil;
    if (!surf) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorIllegalArgument;
    }
    surf.width = width;
    surf.height = height;
    surf.pixelFormat = pixelFormat;
    surf.bytesPerRow = bytesPerRow;
    surf.scale120 = scale120 ? scale120 : YZ_SCALE_1X;
    [surf setTokenBytes:token];

    if (conn.client.connected) {
        if (surf.yzSurfaceID == 0u)
            surf.yzSurfaceID = [conn.client createSurface];
        if (surf.yzSurfaceID != 0u) {
            [conn.client attachSurface:surf.yzSurfaceID
                                 token:token
                                 width:width
                                height:height
                           pixelFormat:pixelFormat
                           bytesPerRow:bytesPerRow
                              scale120:surf.scale120
                          acquireEvent:acquireEventID
                          acquireValue:acquireValue
                          releaseEvent:0ULL
                          releaseValue:0ULL];
        }
    }
    pthread_mutex_unlock(&gKslLock);
    return kCGErrorSuccess;
}

CGError CGSBindSurface(CGSConnectionID cid,
                       CGSWindowID wid,
                       CGSSurfaceID sid,
                       uint32_t width,
                       uint32_t height,
                       uint32_t pixelFormat,
                       uint32_t bytesPerRow,
                       uint32_t scale120,
                       const uint8_t token[16])
{
    return KidoSkyLightBindSurfaceWithSync(cid, wid, sid, width, height, pixelFormat,
                                           bytesPerRow, scale120, token, 0ULL, 0ULL);
}

CGError SLSBindSurface(SLSConnectionID cid, SLSWindowID wid, SLSSurfaceID sid,
                       uint32_t width, uint32_t height, uint32_t pixelFormat,
                       uint32_t bytesPerRow, uint32_t scale120, const uint8_t token[16])
{
    return CGSBindSurface(cid, wid, sid, width, height, pixelFormat, bytesPerRow, scale120, token);
}

CGError CGSFlushSurface(CGSConnectionID cid,
                        CGSWindowID wid,
                        CGSSurfaceID sid,
                        const CGRect *damageRect)
{
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    if (!conn) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorInvalidConnection;
    }
    KidoSLWindow *win = conn.windows[@(wid)];
    KidoSLSurface *surf = win ? win.surfaces[@(sid)] : nil;
    if (!surf) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorIllegalArgument;
    }
    if (conn.client.connected && surf.yzSurfaceID != 0u) {
        if (damageRect && damageRect->size.width > 0.0 && damageRect->size.height > 0.0) {
            yz_rect_t dr = {
                (int32_t)floor(damageRect->origin.x),
                (int32_t)floor(damageRect->origin.y),
                (int32_t)ceil(damageRect->size.width),
                (int32_t)ceil(damageRect->size.height)
            };
            [conn.client damageSurface:surf.yzSurfaceID rects:&dr count:1u];
        }
        [conn.client commitSurface:surf.yzSurfaceID];
    }
    pthread_mutex_unlock(&gKslLock);
    return kCGErrorSuccess;
}

CGError SLSFlushSurface(SLSConnectionID cid, SLSWindowID wid, SLSSurfaceID sid,
                        const CGRect *damageRect)
{
    return CGSFlushSurface(cid, wid, sid, damageRect);
}

/* --- Display Geometry --- */

CGDirectDisplayID CGMainDisplayID(void)
{
    return kKslMainDispID;
}

CGRect CGDisplayBounds(CGDirectDisplayID display)
{
    (void)display;
    uint32_t w = kKslDefDispW;
    uint32_t h = kKslDefDispH;
    YozoraClient *needEnv = nil;
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_ensure_main_conn_locked(&needEnv);
    YozoraClient *cli = conn ? KSL_RETAIN(conn.client) : nil;
    pthread_mutex_unlock(&gKslLock);

    ksl_finish_env_connect_unlocked(needEnv);
    if (cli && cli.hasOutputInfo) {
        if (cli.outputInfo.logical_w > 0u)
            w = cli.outputInfo.logical_w;
        if (cli.outputInfo.logical_h > 0u)
            h = cli.outputInfo.logical_h;
    }
    KSL_RELEASE(cli);
    CGRect r = { { 0.0, 0.0 }, { (CGFloat)w, (CGFloat)h } };
    return r;
}

size_t CGDisplayPixelsWide(CGDirectDisplayID display)
{
    CGRect r = CGDisplayBounds(display);
    return (size_t)llround(r.size.width);
}

size_t CGDisplayPixelsHigh(CGDirectDisplayID display)
{
    CGRect r = CGDisplayBounds(display);
    return (size_t)llround(r.size.height);
}

double CGDisplayBackingScaleFactor(CGDirectDisplayID display)
{
    (void)display;
    uint32_t scale120 = YZ_SCALE_1X;
    YozoraClient *needEnv = nil;
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_ensure_main_conn_locked(&needEnv);
    YozoraClient *cli = conn ? KSL_RETAIN(conn.client) : nil;
    pthread_mutex_unlock(&gKslLock);

    ksl_finish_env_connect_unlocked(needEnv);
    if (cli && cli.hasOutputInfo && cli.outputInfo.scale_120 > 0u)
        scale120 = cli.outputInfo.scale_120;
    KSL_RELEASE(cli);
    return (double)scale120 / (double)YZ_SCALE_BASE;
}

/* --- Kido Internal Bridge Helpers --- */

CGError KidoSkyLightSetWindowStyle(CGSConnectionID cid,
                                   CGSWindowID wid,
                                   uint32_t styleMask,
                                   uint32_t role)
{
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    KidoSLWindow *win = conn ? conn.windows[@(wid)] : nil;
    if (!win) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorIllegalArgument;
    }
    win.styleMask = styleMask;
    win.role = role;
    if (win.ordered && conn.client.connected)
        ksl_sync_ordered_window_locked(conn, win, YES);
    pthread_mutex_unlock(&gKslLock);
    return kCGErrorSuccess;
}

CGError KidoSkyLightSetWindowFlags(CGSConnectionID cid,
                                   CGSWindowID wid,
                                   uint32_t winFlags)
{
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    KidoSLWindow *win = conn ? conn.windows[@(wid)] : nil;
    if (!win) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorIllegalArgument;
    }
    win.winFlags = winFlags;
    if (win.ordered && conn.client.connected)
        ksl_sync_ordered_window_locked(conn, win, YES);
    pthread_mutex_unlock(&gKslLock);
    return kCGErrorSuccess;
}

CGError CGSSetWindowLevel(CGSConnectionID cid, CGSWindowID wid, int32_t level)
{
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    KidoSLWindow *win = conn ? conn.windows[@(wid)] : nil;
    if (!win) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorIllegalArgument;
    }
    win.level = level;
    if (win.ordered && conn.client.connected)
        ksl_sync_ordered_window_locked(conn, win, YES);
    pthread_mutex_unlock(&gKslLock);
    return kCGErrorSuccess;
}

CGError SLSSetWindowLevel(SLSConnectionID cid, SLSWindowID wid, int32_t level)
{
    return CGSSetWindowLevel(cid, wid, level);
}

CGError CGSSetWindowBackgroundBlurRadius(CGSConnectionID cid, CGSWindowID wid, int32_t radius)
{
    if (radius < 0)
        radius = 0;
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    if (!conn) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorInvalidConnection;
    }
    KidoSLWindow *win = conn.windows[@(wid)];
    if (!win) {
        pthread_mutex_unlock(&gKslLock);
        return kCGErrorIllegalArgument;
    }
    win.blurRadius = radius;
    pthread_mutex_unlock(&gKslLock);
    return kCGErrorSuccess;
}

CGError SLSSetWindowBackgroundBlurRadius(SLSConnectionID cid, SLSWindowID wid, int32_t radius)
{
    return CGSSetWindowBackgroundBlurRadius(cid, wid, radius);
}

int32_t KidoSkyLightGetWindowBlurRadius(CGSConnectionID cid, CGSWindowID wid)
{
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    KidoSLWindow *win = conn ? conn.windows[@(wid)] : nil;
    int32_t r = win ? win.blurRadius : 0;
    pthread_mutex_unlock(&gKslLock);
    return r;
}

void KidoSkyLightSetCurrentModifierFlags(uint64_t flags)
{
    __c11_atomic_store(&gKslModFlags, flags, __ATOMIC_RELEASE);
}

uint64_t KidoSkyLightGetCurrentModifierFlags(void)
{
    return __c11_atomic_load(&gKslModFlags, __ATOMIC_ACQUIRE);
}

uint32_t KidoSkyLightGetYozoraWindowID(CGSConnectionID cid, CGSWindowID wid)
{
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    KidoSLWindow *win = conn ? conn.windows[@(wid)] : nil;
    uint32_t yzID = win ? win.yzWindowID : 0u;
    pthread_mutex_unlock(&gKslLock);
    return yzID;
}

uint32_t KidoSkyLightGetYozoraSurfaceID(CGSConnectionID cid, CGSWindowID wid, CGSSurfaceID sid)
{
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    KidoSLWindow *win = conn ? conn.windows[@(wid)] : nil;
    KidoSLSurface *s = win ? win.surfaces[@(sid)] : nil;
    uint32_t yzID = s ? s.yzSurfaceID : 0u;
    pthread_mutex_unlock(&gKslLock);
    return yzID;
}

CGSWindowID KidoSkyLightWindowForYozoraID(CGSConnectionID cid, uint32_t yzWinID)
{
    if (yzWinID == 0u)
        return 0u;
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    CGSWindowID found = 0u;
    if (conn) {
        for (NSNumber *wk in [conn.windows allKeys]) {
            KidoSLWindow *w = conn.windows[wk];
            if (w.yzWindowID == yzWinID) {
                found = w.wid;
                break;
            }
        }
    }
    pthread_mutex_unlock(&gKslLock);
    return found;
}

bool KidoSkyLightConnectToPath(CGSConnectionID cid, const char *socketPath)
{
    if (!socketPath || !socketPath[0])
        return false;
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    if (!conn) {
        pthread_mutex_unlock(&gKslLock);
        return false;
    }
    if (conn.client.connected) {
        pthread_mutex_unlock(&gKslLock);
        return true;
    }
    conn.attemptedEnvConnect = YES;
    YozoraClient *cli = KSL_RETAIN(conn.client);
    pthread_mutex_unlock(&gKslLock);

    NSError *err = nil;
    NSString *path = [NSString stringWithUTF8String:socketPath];
    BOOL ok = [cli connectToPath:path error:&err];
    if (ok)
        ksl_pump_handshake_unlocked(cli);
    KSL_RELEASE(cli);
    return ok ? true : false;
}

void KidoSkyLightSetAppID(const char *appID)
{
    if (!appID || !appID[0])
        return;
    pthread_mutex_lock(&gKslLock);
    strncpy(gKslAppID, appID, sizeof(gKslAppID) - 1u);
    gKslAppID[sizeof(gKslAppID) - 1u] = '\0';
    pthread_mutex_unlock(&gKslLock);
}

uint32_t KidoSkyLightGetScale120(CGSConnectionID cid)
{
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    uint32_t s = (conn && conn.client.hasOutputInfo && conn.client.outputInfo.scale_120 > 0u)
                     ? conn.client.outputInfo.scale_120
                     : YZ_SCALE_1X;
    pthread_mutex_unlock(&gKslLock);
    return s;
}

uint64_t KidoSkyLightGetConnectionGeneration(CGSConnectionID cid)
{
    (void)cid;
    pthread_mutex_lock(&gKslLock);
    uint64_t gen = gKslMainConn ? gKslConnGen : 0ULL;
    pthread_mutex_unlock(&gKslLock);
    return gen;
}

YozoraClient *KidoSkyLightGetYozoraClient(CGSConnectionID cid)
{
    pthread_mutex_lock(&gKslLock);
    KidoSLConnection *conn = ksl_lookup_conn_locked(cid);
    YozoraClient *cli = conn && conn.client ? KSL_AUTORELEASE(KSL_RETAIN(conn.client)) : nil;
    pthread_mutex_unlock(&gKslLock);
    return cli;
}

void KidoSkyLightResetForTesting(void)
{
    __c11_atomic_store(&gKslModFlags, 0ULL, __ATOMIC_RELEASE);
    pthread_mutex_lock(&gKslLock);
    if (gKslMainConn) {
        KSL_RELEASE(gKslMainConn);
        gKslMainConn = nil;
    }
    pthread_mutex_unlock(&gKslLock);
}
