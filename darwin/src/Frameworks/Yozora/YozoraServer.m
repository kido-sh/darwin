/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "YozoraServer.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

#if __has_feature(objc_arc)
#define YZ_RETAIN(x) (x)
#define YZ_RELEASE(x) ((void)(x))
#define YZ_AUTORELEASE(x) (x)
#define YZ_SUPER_DEALLOC() do {} while (0)
#else
#define YZ_RETAIN(x) [(x) retain]
#define YZ_RELEASE(x) [(x) release]
#define YZ_AUTORELEASE(x) [(x) autorelease]
#define YZ_SUPER_DEALLOC() [super dealloc]
#endif

#ifndef LOCAL_PEERTOKEN
#define LOCAL_PEERTOKEN 0x006
#endif

enum {
    kYzMaxPeers    = 128u,
    kYzReadChunk   = 16384u,
    kYzAudEuidIdx  = 1u,
    kYzAudEgidIdx  = 2u,
    kYzAudPidIdx   = 5u,
};

static BOOL yz_set_nonblock_and_nosigpipe(int fd)
{
    int fl = fcntl(fd, F_GETFL, 0);
    if (fl < 0 || fcntl(fd, F_SETFL, fl | O_NONBLOCK) < 0)
        return NO;
#ifdef SO_NOSIGPIPE
    int one = 1;
    (void)setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
    return YES;
}

static BOOL yz_read_peer_audit_token(int fd, audit_token_t *outTok, pid_t *outPid, uid_t *outUid, gid_t *outGid)
{
    if (!outTok)
        return NO;
    memset(outTok, 0, sizeof(*outTok));
    socklen_t len = (socklen_t)sizeof(*outTok);
    if (getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, outTok, &len) == 0 && len == sizeof(*outTok)) {
        if (outUid) *outUid = (uid_t)outTok->val[kYzAudEuidIdx];
        if (outGid) *outGid = (gid_t)outTok->val[kYzAudEgidIdx];
        if (outPid) *outPid = (pid_t)outTok->val[kYzAudPidIdx];
        return YES;
    }
    return NO;
}

@interface YozoraSurfaceState () {
    yz_rect_t _pendingDamage[YZ_MAX_DAMAGE];
    yz_rect_t _committedDamage[YZ_MAX_DAMAGE];
}
@end

@implementation YozoraSurfaceState

- (const yz_rect_t *)committedDamageRects { return _committedDamage; }

- (void)addPendingDamageRects:(const yz_rect_t *)rects count:(uint32_t)count
{
    if (!rects || count == 0)
        return;
    for (uint32_t i = 0; i < count && _pendingDamageCount < YZ_MAX_DAMAGE; i++) {
        _pendingDamage[_pendingDamageCount++] = rects[i];
    }
}

- (void)commitPending
{
    if (_hasPendingAttach) {
        _attached = _pendingAttach;
        _hasAttached = YES;
        _hasPendingAttach = NO;
    }
    _committedDamageCount = _pendingDamageCount;
    if (_committedDamageCount > 0) {
        memcpy(_committedDamage, _pendingDamage, (size_t)_committedDamageCount * sizeof(yz_rect_t));
    }
    _pendingDamageCount = 0;
    _commitCount++;
}

@end

@implementation YozoraMenuItemState
- (void)dealloc
{
    YZ_RELEASE(_keyEquiv);
    YZ_RELEASE(_title);
    YZ_SUPER_DEALLOC();
}
@end

@implementation YozoraWindowState
- (void)dealloc
{
    YZ_RELEASE(_title);
    YZ_RELEASE(_menuItems);
    YZ_SUPER_DEALLOC();
}
@end

@interface YozoraPeer () {
@public
    uint32_t _clientID;
    int _fd;
    BOOL _authenticated;
    audit_token_t _auditToken;
    pid_t _peerPID;
    uid_t _peerEUID;
    gid_t _peerEGID;
    NSString *_appID;
    NSMutableDictionary *_surfaces;
    NSMutableDictionary *_windows;
    NSMutableDictionary *_semanticDocs;
    NSString *_lastClipboardUTI;
    NSData *_lastClipboardData;
    yz_ime_anchor_t _lastIMEAnchor;
    NSUInteger _menuItemCount;
    BOOL _hasSemanticResult;
    yz_sem_result_t _lastSemanticResult;
    NSMutableData *_rxBuf;
    NSMutableArray *_txQueue; /* Bounded queue of framed NSData chunks (<= YZ_MAX_QUEUE). */
    size_t _txFrontOff;
    uint32_t _nextSeq;
    BOOL _closed;
}
- (instancetype)initWithClientID:(uint32_t)cid fd:(int)fd;
- (BOOL)enqueueFrameDomain:(uint16_t)domain
                        op:(uint16_t)op
                     flags:(uint16_t)flags
                     objID:(uint32_t)objID
                   payload:(const void *)payload
                payloadLen:(uint32_t)payloadLen;
- (BOOL)flushTx;
- (void)closeNow;
@end

@implementation YozoraPeer

@synthesize clientID = _clientID;
@synthesize fd = _fd;
@synthesize authenticated = _authenticated;
@synthesize auditToken = _auditToken;
@synthesize peerPID = _peerPID;
@synthesize peerEUID = _peerEUID;
@synthesize peerEGID = _peerEGID;
@synthesize appID = _appID;
@synthesize surfaces = _surfaces;
@synthesize windows = _windows;
@synthesize semanticDocs = _semanticDocs;
@synthesize lastClipboardUTI = _lastClipboardUTI;
@synthesize lastClipboardData = _lastClipboardData;
@synthesize lastIMEAnchor = _lastIMEAnchor;
@synthesize menuItemCount = _menuItemCount;
@synthesize hasSemanticResult = _hasSemanticResult;
@synthesize lastSemanticResult = _lastSemanticResult;

- (instancetype)initWithClientID:(uint32_t)cid fd:(int)fd
{
    self = [super init];
    if (self) {
        _clientID = cid;
        _fd = fd;
        _surfaces = [[NSMutableDictionary alloc] init];
        _windows = [[NSMutableDictionary alloc] init];
        _semanticDocs = [[NSMutableDictionary alloc] init];
        _rxBuf = [[NSMutableData alloc] init];
        _txQueue = [[NSMutableArray alloc] init];
        _nextSeq = 1u;
    }
    return self;
}

- (void)closeNow
{
    if (_fd >= 0) {
        close(_fd);
        _fd = -1;
    }
    _closed = YES;
}

- (void)dealloc
{
    [self closeNow];
    YZ_RELEASE(_appID);
    YZ_RELEASE(_surfaces);
    YZ_RELEASE(_windows);
    YZ_RELEASE(_semanticDocs);
    YZ_RELEASE(_lastClipboardUTI);
    YZ_RELEASE(_lastClipboardData);
    YZ_RELEASE(_rxBuf);
    YZ_RELEASE(_txQueue);
    YZ_SUPER_DEALLOC();
}

- (BOOL)enqueueFrameDomain:(uint16_t)domain
                        op:(uint16_t)op
                     flags:(uint16_t)flags
                     objID:(uint32_t)objID
                   payload:(const void *)payload
                payloadLen:(uint32_t)payloadLen
{
    if (_closed || _fd < 0 || payloadLen > YZ_MAX_PAYLOAD)
        return NO;
    /* Bounded per-client queue prevents slow-client DoS. */
    if (_txQueue.count >= YZ_MAX_QUEUE)
        return NO;

    yz_frame_hdr_t hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.magic = YZ_MAGIC;
    hdr.version = YZ_PROTO_VER;
    hdr.domain = domain;
    hdr.op = op;
    hdr.flags = flags;
    hdr.obj_id = objID;
    hdr.seq = _nextSeq++;
    hdr.payload_len = payloadLen;

    NSMutableData *frame = [NSMutableData dataWithCapacity:sizeof(hdr) + payloadLen];
    [frame appendBytes:&hdr length:sizeof(hdr)];
    if (payloadLen > 0 && payload)
        [frame appendBytes:payload length:payloadLen];
    [_txQueue addObject:frame];
    return [self flushTx];
}

- (BOOL)flushTx
{
    if (_closed || _fd < 0)
        return NO;
    while (_txQueue.count > 0) {
        NSData *front = _txQueue[0];
        const uint8_t *p = (const uint8_t *)front.bytes + _txFrontOff;
        size_t rem = front.length - _txFrontOff;
        ssize_t n = send(_fd, p, rem, 0);
        if (n > 0) {
            _txFrontOff += (size_t)n;
            if (_txFrontOff >= front.length) {
                [_txQueue removeObjectAtIndex:0];
                _txFrontOff = 0;
            }
        } else if (n < 0 && errno == EINTR) {
            continue;
        } else if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            return YES;
        } else {
            [self closeNow];
            return NO;
        }
    }
    return YES;
}

@end

@interface YozoraServer () {
    NSString *_socketPath;
    int _listenFD;
    BOOL _running;
    uint32_t _nextClientID;
    NSMutableDictionary *_peers; /* @(clientID) -> YozoraPeer */
}
@end

@implementation YozoraServer

@synthesize socketPath = _socketPath;
@synthesize running = _running;
@synthesize primaryOutput = _primaryOutput;
@synthesize appearance = _appearance;

- (instancetype)initWithSocketPath:(NSString *)path
{
    self = [super init];
    if (self) {
        if (path.length == 0) {
            const char *env = getenv(YZ_ENV_DISPLAY);
            path = (env && env[0]) ? [NSString stringWithUTF8String:env] : @"/tmp/yozora-0.sock";
        }
        _socketPath = [path copy];
        _listenFD = -1;
        _nextClientID = 1u;
        _peers = [[NSMutableDictionary alloc] init];

        memset(&_primaryOutput, 0, sizeof(_primaryOutput));
        _primaryOutput.output_id = 1u;
        _primaryOutput.scale_120 = YZ_SCALE_1X;
        _primaryOutput.logical_w = 1280u;
        _primaryOutput.logical_h = 800u;
        _primaryOutput.phys_w = 1280u;
        _primaryOutput.phys_h = 800u;
        _primaryOutput.min_frame_interval_ns = 16666667ULL;
        _primaryOutput.max_frame_interval_ns = 16666667ULL;
        _primaryOutput.vrr_enabled = 0u;
        _primaryOutput.color_space = YZ_CS_DISPLAY_P3;
        _primaryOutput.edr_headroom_milli = YZ_EDR_SDR_MILLI;

        memset(&_appearance, 0, sizeof(_appearance));
        _appearance.color_scheme = YZ_SCHEME_DARK;
        _appearance.density = YZ_DENSITY_REGULAR;
        _appearance.accent_rgba = 0x3B82F6FFu;
        _appearance.bg_rgba = 0x111318FFu;
        _appearance.fg_rgba = 0xF1F5F9FFu;
        _appearance.surface_rgba = 0x1E222BFFu;
        _appearance.corner_radius_q16 = 10u << 16;
        strlcpy(_appearance.font_hint, "SF Pro", sizeof(_appearance.font_hint));
    }
    return self;
}

- (void)dealloc
{
    [self stop];
    YZ_RELEASE(_socketPath);
    YZ_RELEASE(_peers);
    YZ_RELEASE(_onSurfaceCommit);
    YZ_RELEASE(_onSurfaceDestroy);
    YZ_RELEASE(_onWindowChange);
    YZ_RELEASE(_onMenuUpdate);
    YZ_RELEASE(_onPeerDisconnect);
    YZ_RELEASE(_onSemanticDiff);
    YZ_RELEASE(_onSemanticResult);
    YZ_RELEASE(_onSemanticQuery);
    YZ_SUPER_DEALLOC();
}

- (BOOL)start:(NSError **)errorOut
{
    if (_running)
        return YES;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) {
        if (errorOut)
            *errorOut = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
        return NO;
    }

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    const char *cpath = _socketPath.fileSystemRepresentation;
    if (!cpath || strlen(cpath) >= sizeof(addr.sun_path)) {
        close(fd);
        if (errorOut)
            *errorOut = [NSError errorWithDomain:NSPOSIXErrorDomain code:ENAMETOOLONG userInfo:nil];
        return NO;
    }
    strlcpy(addr.sun_path, cpath, sizeof(addr.sun_path));
    unlink(cpath);

    if (bind(fd, (struct sockaddr *)&addr, (socklen_t)sizeof(addr)) < 0 ||
        listen(fd, 16) < 0 ||
        !yz_set_nonblock_and_nosigpipe(fd)) {
        int err = errno;
        close(fd);
        unlink(cpath);
        if (errorOut)
            *errorOut = [NSError errorWithDomain:NSPOSIXErrorDomain code:err userInfo:nil];
        return NO;
    }
    chmod(cpath, 0600);

    _listenFD = fd;
    _running = YES;
    return YES;
}

- (void)stop
{
    if (_listenFD >= 0) {
        close(_listenFD);
        _listenFD = -1;
    }
    for (NSNumber *k in [_peers allKeys]) {
        YozoraPeer *p = _peers[k];
        [p closeNow];
    }
    [_peers removeAllObjects];
    if (_running && _socketPath.length > 0)
        unlink(_socketPath.fileSystemRepresentation);
    _running = NO;
}

- (NSArray *)connectedPeers { return [_peers allValues]; }
- (YozoraPeer *)peerForClientID:(uint32_t)clientID { return _peers[@(clientID)]; }

- (void)acceptPendingPeers
{
    while (_listenFD >= 0 && _peers.count < kYzMaxPeers) {
        int cfd = accept(_listenFD, NULL, NULL);
        if (cfd < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (!yz_set_nonblock_and_nosigpipe(cfd)) {
            close(cfd);
            continue;
        }

        audit_token_t tok;
        pid_t pid = 0;
        uid_t euid = 0;
        gid_t egid = 0;
        if (!yz_read_peer_audit_token(cfd, &tok, &pid, &euid, &egid)) {
            close(cfd);
            continue;
        }

        uint32_t cid = _nextClientID++;
        YozoraPeer *peer = YZ_AUTORELEASE([[YozoraPeer alloc] initWithClientID:cid fd:cfd]);
        peer->_authenticated = YES;
        peer->_auditToken = tok;
        peer->_peerPID = pid;
        peer->_peerEUID = euid;
        peer->_peerEGID = egid;
        _peers[@(cid)] = peer;
    }
}

- (void)dispatchFrame:(yz_frame_hdr_t)hdr payload:(const uint8_t *)pay fromPeer:(YozoraPeer *)peer
{
    switch ((enum yz_domain)hdr.domain) {
    case YZ_DOM_CORE: {
        if (hdr.op == YZ_OP_HELLO && hdr.payload_len == sizeof(yz_hello_t)) {
            yz_hello_t hi;
            memcpy(&hi, pay, sizeof(hi));
            hi.app_id[sizeof(hi.app_id) - 1] = '\0';
            YZ_RELEASE(peer->_appID);
            peer->_appID = [[NSString alloc] initWithUTF8String:hi.app_id];

            yz_welcome_t w;
            memset(&w, 0, sizeof(w));
            w.proto_ver = YZ_PROTO_VER;
            w.server_caps = 0xFFu;
            w.client_id = peer->_clientID;
            w.peer_pid = (int32_t)peer->_peerPID;
            w.peer_euid = (uint32_t)peer->_peerEUID;
            w.max_queue = YZ_MAX_QUEUE;
            [peer enqueueFrameDomain:YZ_DOM_CORE op:YZ_OP_WELCOME flags:0 objID:0 payload:&w payloadLen:sizeof(w)];
            [self sendOutputInfo:_primaryOutput toPeer:peer];
            [self sendAppearance:_appearance toPeer:peer];
        } else if (hdr.op == YZ_OP_PING) {
            [peer enqueueFrameDomain:YZ_DOM_CORE op:YZ_OP_PONG flags:0 objID:hdr.obj_id payload:pay payloadLen:hdr.payload_len];
        }
        break;
    }

    case YZ_DOM_SURFACE: {
        NSNumber *sk = @(hdr.obj_id);
        if (hdr.op == YZ_OP_SURF_CREATE && hdr.obj_id != 0) {
            if (!peer->_surfaces[sk] && peer->_surfaces.count >= 256u)
                break;
            YozoraSurfaceState *st = YZ_AUTORELEASE([[YozoraSurfaceState alloc] init]);
            st.surfaceID = hdr.obj_id;
            peer->_surfaces[sk] = st;
        } else if (hdr.op == YZ_OP_SURF_DESTROY) {
            [peer->_surfaces removeObjectForKey:sk];
            if (_onSurfaceDestroy)
                _onSurfaceDestroy(peer, hdr.obj_id);
        } else if (hdr.op == YZ_OP_SURF_ATTACH && hdr.payload_len == sizeof(yz_surf_attach_t)) {
            YozoraSurfaceState *st = peer->_surfaces[sk];
            if (st) {
                yz_surf_attach_t att;
                memcpy(&att, pay, sizeof(att));
                st.pendingAttach = att;
                st.hasPendingAttach = YES;
            }
        } else if (hdr.op == YZ_OP_SURF_DAMAGE && (hdr.payload_len % sizeof(yz_rect_t)) == 0) {
            YozoraSurfaceState *st = peer->_surfaces[sk];
            if (st) {
                uint32_t cnt = hdr.payload_len / (uint32_t)sizeof(yz_rect_t);
                [st addPendingDamageRects:(const yz_rect_t *)pay count:cnt];
            }
        } else if (hdr.op == YZ_OP_SURF_COMMIT) {
            YozoraSurfaceState *st = peer->_surfaces[sk];
            if (st) {
                [st commitPending];
                if (_onSurfaceCommit)
                    _onSurfaceCommit(peer, st);
            }
        }
        break;
    }

    case YZ_DOM_WINDOW: {
        NSNumber *wk = @(hdr.obj_id);
        if (hdr.op == YZ_OP_WIN_CREATE && hdr.obj_id != 0 && hdr.payload_len == sizeof(yz_win_config_t)) {
            /* Reject duplicate WIN_CREATE for an already-live windowID. */
            if (peer->_windows[wk] != nil)
                break;
            if (peer->_windows.count >= 128u)
                break;
            yz_win_config_t cfg;
            memcpy(&cfg, pay, sizeof(cfg));
            BOOL isSub = (cfg.flags & YZ_WIN_FLAG_SUBSURFACE) != 0u;
            /* Reject invalid role/subsurface combination. */
            if (cfg.role == YZ_WIN_STATUS_ITEM && isSub)
                break;
            if (isSub) {
                if (cfg.parent_win_id == 0u || cfg.parent_win_id == hdr.obj_id)
                    break;
                YozoraWindowState *pws = peer->_windows[@(cfg.parent_win_id)];
                if (!pws || (pws.config.flags & YZ_WIN_FLAG_SUBSURFACE) != 0u ||
                    pws.config.role == YZ_WIN_STATUS_ITEM)
                    break;
            }
            if (cfg.role == YZ_WIN_STATUS_ITEM) {
                NSUInteger siCount = 0u;
                for (YozoraWindowState *ew in [peer->_windows allValues]) {
                    if (ew.config.role == YZ_WIN_STATUS_ITEM)
                        siCount++;
                }
                if (siCount >= 32u)
                    break;
            }
            if (cfg.logical_bounds.w > 16384) cfg.logical_bounds.w = 16384;
            if (cfg.logical_bounds.h > 16384) cfg.logical_bounds.h = 16384;
            YozoraWindowState *ws = YZ_AUTORELEASE([[YozoraWindowState alloc] init]);
            ws.windowID = hdr.obj_id;
            ws.config = cfg;
            peer->_windows[wk] = ws;
            if (_onWindowChange)
                _onWindowChange(peer, ws, hdr.op);
        } else if (hdr.op == YZ_OP_WIN_DESTROY) {
            YozoraWindowState *old = YZ_RETAIN(peer->_windows[wk]);
            [peer->_windows removeObjectForKey:wk];
            if (old && _onWindowChange)
                _onWindowChange(peer, old, hdr.op);
            YZ_RELEASE(old);
        } else if (hdr.op == YZ_OP_WIN_CONFIG && hdr.payload_len == sizeof(yz_win_config_t)) {
            YozoraWindowState *ws = peer->_windows[wk];
            if (ws) {
                yz_win_config_t cfg;
                memcpy(&cfg, pay, sizeof(cfg));
                BOOL oldSub = (ws.config.flags & YZ_WIN_FLAG_SUBSURFACE) != 0u;
                BOOL newSub = (cfg.flags & YZ_WIN_FLAG_SUBSURFACE) != 0u;
                /* Disallow toggling status-item role or subsurface flag on an existing window. */
                if ((ws.config.role == YZ_WIN_STATUS_ITEM) != (cfg.role == YZ_WIN_STATUS_ITEM))
                    break;
                if (oldSub != newSub)
                    break;
                if (cfg.role == YZ_WIN_STATUS_ITEM && newSub)
                    break;
                if (newSub) {
                    if (cfg.parent_win_id == 0u || cfg.parent_win_id == hdr.obj_id)
                        break;
                    YozoraWindowState *pws = peer->_windows[@(cfg.parent_win_id)];
                    if (!pws || (pws.config.flags & YZ_WIN_FLAG_SUBSURFACE) != 0u ||
                        pws.config.role == YZ_WIN_STATUS_ITEM)
                        break;
                }
                if (cfg.logical_bounds.w > 16384) cfg.logical_bounds.w = 16384;
                if (cfg.logical_bounds.h > 16384) cfg.logical_bounds.h = 16384;
                ws.config = cfg;
                if (_onWindowChange)
                    _onWindowChange(peer, ws, hdr.op);
            }
        } else if (hdr.op == YZ_OP_WIN_TITLE) {
            YozoraWindowState *ws = peer->_windows[wk];
            if (ws) {
                ws.title = YZ_AUTORELEASE([[NSString alloc] initWithBytes:pay
                                                                   length:hdr.payload_len
                                                                 encoding:NSUTF8StringEncoding]);
                if (_onWindowChange)
                    _onWindowChange(peer, ws, hdr.op);
            }
        }
        break;
    }

    case YZ_DOM_MENU: {
        if (hdr.op == YZ_OP_MENU_SET && hdr.payload_len >= sizeof(yz_menu_hdr_t)) {
            yz_menu_hdr_t mh;
            memcpy(&mh, pay, sizeof(mh));
            uint32_t cap = mh.item_count > 512u ? 512u : mh.item_count;
            NSMutableArray *parsed = [NSMutableArray arrayWithCapacity:cap];
            size_t off = sizeof(mh);
            for (uint32_t i = 0u; i < cap; i++) {
                if (sizeof(yz_menu_item_t) > hdr.payload_len - off)
                    break;
                yz_menu_item_t rec;
                memcpy(&rec, pay + off, sizeof(rec));
                off += sizeof(rec);
                if (rec.title_len > hdr.payload_len - off)
                    break;
                YozoraMenuItemState *it = YZ_AUTORELEASE([[YozoraMenuItemState alloc] init]);
                it.itemID = rec.item_id;
                it.parentID = rec.parent_id;
                it.flags = rec.flags;
                it.keyMods = rec.key_mods;
                char ke[9];
                memcpy(ke, rec.key_equiv, sizeof(rec.key_equiv));
                ke[8] = '\0';
                it.keyEquiv = [NSString stringWithUTF8String:ke] ?: @"";
                if (rec.title_len > 0u) {
                    it.title = YZ_AUTORELEASE([[NSString alloc] initWithBytes:pay + off
                                                                       length:rec.title_len
                                                                     encoding:NSUTF8StringEncoding]) ?: @"";
                    off += rec.title_len;
                } else {
                    it.title = @"";
                }
                [parsed addObject:it];
            }
            peer->_menuItemCount = parsed.count;
            YozoraWindowState *ws = peer->_windows[@(hdr.obj_id)];
            if (ws)
                ws.menuItems = parsed;
            if (_onMenuUpdate)
                _onMenuUpdate(peer, hdr.obj_id, parsed);
        }
        break;
    }

    case YZ_DOM_INPUT: {
        if (hdr.op == YZ_OP_IME_ANCHOR && hdr.payload_len == sizeof(yz_ime_anchor_t)) {
            memcpy(&peer->_lastIMEAnchor, pay, sizeof(yz_ime_anchor_t));
        }
        break;
    }

    case YZ_DOM_DATA: {
        if (hdr.op == YZ_OP_DATA_OFFER && hdr.payload_len >= sizeof(yz_data_hdr_t)) {
            yz_data_hdr_t dh;
            memcpy(&dh, pay, sizeof(dh));
            if ((uint64_t)sizeof(dh) + dh.uti_len + dh.data_len <= hdr.payload_len) {
                YZ_RELEASE(peer->_lastClipboardUTI);
                YZ_RELEASE(peer->_lastClipboardData);
                peer->_lastClipboardUTI = [[NSString alloc] initWithBytes:pay + sizeof(dh)
                                                                   length:dh.uti_len
                                                                 encoding:NSUTF8StringEncoding];
                peer->_lastClipboardData = [[NSData alloc] initWithBytes:pay + sizeof(dh) + dh.uti_len
                                                                  length:dh.data_len];
            }
        }
        break;
    }

    case YZ_DOM_SEMANTIC: {
        if (hdr.op == YZ_OP_SEM_DIFF && hdr.payload_len > 0) {
            NSData *blob = [NSData dataWithBytes:pay length:hdr.payload_len];
            SuiseiDiff *diff = [SuiseiDocument decodeDiff:blob];
            if (diff) {
                NSNumber *wk = @(diff.windowID);
                SuiseiDocument *doc = peer->_semanticDocs[wk];
                if (!doc) {
                    doc = YZ_AUTORELEASE([[SuiseiDocument alloc] initWithAppID:peer->_appID windowID:diff.windowID]);
                    peer->_semanticDocs[wk] = doc;
                }
                if ([doc applyDiff:diff] && _onSemanticDiff)
                    _onSemanticDiff(peer, doc, diff);
            }
        } else if (hdr.op == YZ_OP_SEM_RESULT && hdr.payload_len == sizeof(yz_sem_result_t)) {
            memcpy(&peer->_lastSemanticResult, pay, sizeof(yz_sem_result_t));
            peer->_hasSemanticResult = YES;
            if (_onSemanticResult)
                _onSemanticResult(peer, peer->_lastSemanticResult);
        } else if (hdr.op == YZ_OP_SEM_QUERY) {
            NSData *qdata = (hdr.payload_len > 0) ? [NSData dataWithBytes:pay length:hdr.payload_len] : [NSData data];
            if (_onSemanticQuery)
                _onSemanticQuery(peer, hdr.obj_id, qdata);
        }
        break;
    }

    default:
        break;
    }
}

- (NSUInteger)drainPeer:(YozoraPeer *)peer
{
    NSUInteger handled = 0;
    uint8_t tmp[kYzReadChunk];
    for (;;) {
        ssize_t n = recv(peer->_fd, tmp, sizeof(tmp), 0);
        if (n > 0) {
            [peer->_rxBuf appendBytes:tmp length:(NSUInteger)n];
        } else if (n == 0) {
            [peer closeNow];
            break;
        } else if (errno == EINTR) {
            continue;
        } else if (errno == EAGAIN || errno == EWOULDBLOCK) {
            break;
        } else {
            [peer closeNow];
            break;
        }
    }

    while (peer->_rxBuf.length >= sizeof(yz_frame_hdr_t)) {
        yz_frame_hdr_t hdr;
        memcpy(&hdr, peer->_rxBuf.bytes, sizeof(hdr));
        if (hdr.magic != YZ_MAGIC || hdr.version != YZ_PROTO_VER || hdr.payload_len > YZ_MAX_PAYLOAD) {
            [peer closeNow];
            break;
        }
        size_t total = sizeof(hdr) + (size_t)hdr.payload_len;
        if (peer->_rxBuf.length < total)
            break;
        const uint8_t *pay = (const uint8_t *)peer->_rxBuf.bytes + sizeof(hdr);
        [self dispatchFrame:hdr payload:pay fromPeer:peer];
        [peer->_rxBuf replaceBytesInRange:NSMakeRange(0, total) withBytes:NULL length:0];
        handled++;
    }
    return handled;
}

- (NSUInteger)pollOnceTimeoutMs:(int)timeoutMs
{
    if (!_running || _listenFD < 0)
        return 0;

    NSArray *keys = [_peers allKeys];
    nfds_t nfds = (nfds_t)(1 + keys.count);
    struct pollfd *pfds = (struct pollfd *)calloc(nfds, sizeof(*pfds));
    if (!pfds)
        return 0;

    pfds[0].fd = _listenFD;
    pfds[0].events = POLLIN;
    for (NSUInteger i = 0; i < keys.count; i++) {
        YozoraPeer *p = _peers[keys[i]];
        pfds[1 + i].fd = p->_fd;
        pfds[1 + i].events = POLLIN | (p->_txQueue.count > 0 ? POLLOUT : 0);
    }

    int ready = poll(pfds, nfds, timeoutMs);
    NSUInteger handled = 0;
    if (ready > 0) {
        if (pfds[0].revents & POLLIN)
            [self acceptPendingPeers];

        for (NSUInteger i = 0; i < keys.count; i++) {
            YozoraPeer *p = _peers[keys[i]];
            if (!p) continue;
            short rev = pfds[1 + i].revents;
            if (rev & POLLOUT)
                [p flushTx];
            if (rev & (POLLIN | POLLHUP | POLLERR))
                handled += [self drainPeer:p];
            if (p->_closed) {
                YozoraPeer *closing = YZ_RETAIN(p);
                [_peers removeObjectForKey:keys[i]];
                if (_onPeerDisconnect)
                    _onPeerDisconnect(closing);
                YZ_RELEASE(closing);
            }
        }
    }
    free(pfds);
    return handled;
}

- (BOOL)sendOutputInfo:(yz_output_info_t)info toPeer:(YozoraPeer *)peer
{
    return peer && [peer enqueueFrameDomain:YZ_DOM_OUTPUT op:YZ_OP_OUT_INFO flags:0
                                      objID:info.output_id payload:&info payloadLen:sizeof(info)];
}

- (BOOL)sendFrameDone:(yz_surf_frame_done_t)done surfaceID:(uint32_t)surfID toPeer:(YozoraPeer *)peer
{
    return peer && [peer enqueueFrameDomain:YZ_DOM_SURFACE op:YZ_OP_SURF_FRAME_DONE flags:0
                                      objID:surfID payload:&done payloadLen:sizeof(done)];
}

- (BOOL)sendInputEvent:(yz_input_ev_t)ev toPeer:(YozoraPeer *)peer
{
    return peer && [peer enqueueFrameDomain:YZ_DOM_INPUT op:YZ_OP_IN_EVENT flags:0
                                      objID:ev.window_id payload:&ev payloadLen:sizeof(ev)];
}

- (BOOL)sendIMEPreedit:(NSString *)text
              windowID:(uint32_t)winID
                cursor:(uint32_t)cursor
              selStart:(uint32_t)selStart
                selEnd:(uint32_t)selEnd
             candCount:(uint16_t)candCount
                toPeer:(YozoraPeer *)peer
{
    if (!peer) return NO;
    NSData *utf8 = text ? [text dataUsingEncoding:NSUTF8StringEncoding] : [NSData data];
    yz_ime_preedit_t hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.window_id = winID;
    hdr.cursor_utf8 = cursor;
    hdr.sel_start = selStart;
    hdr.sel_end = selEnd;
    hdr.text_len = (uint16_t)(utf8.length > UINT16_MAX ? UINT16_MAX : utf8.length);
    hdr.cand_count = candCount;

    NSMutableData *buf = [NSMutableData dataWithBytes:&hdr length:sizeof(hdr)];
    if (hdr.text_len > 0)
        [buf appendBytes:utf8.bytes length:hdr.text_len];
    return [peer enqueueFrameDomain:YZ_DOM_INPUT op:YZ_OP_IME_PREEDIT flags:0
                              objID:winID payload:buf.bytes payloadLen:(uint32_t)buf.length];
}

- (BOOL)sendIMECommit:(NSString *)text windowID:(uint32_t)winID toPeer:(YozoraPeer *)peer
{
    if (!peer) return NO;
    NSData *utf8 = text ? [text dataUsingEncoding:NSUTF8StringEncoding] : [NSData data];
    yz_ime_commit_t hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.window_id = winID;
    hdr.text_len = (uint32_t)utf8.length;

    NSMutableData *buf = [NSMutableData dataWithBytes:&hdr length:sizeof(hdr)];
    if (hdr.text_len > 0)
        [buf appendBytes:utf8.bytes length:hdr.text_len];
    return [peer enqueueFrameDomain:YZ_DOM_INPUT op:YZ_OP_IME_COMMIT flags:0
                              objID:winID payload:buf.bytes payloadLen:(uint32_t)buf.length];
}

- (BOOL)sendAppearance:(yz_appear_t)appear toPeer:(YozoraPeer *)peer
{
    return peer && [peer enqueueFrameDomain:YZ_DOM_APPEARANCE op:YZ_OP_APPEAR_UPDATE flags:0
                                      objID:0 payload:&appear payloadLen:sizeof(appear)];
}

- (BOOL)sendWindowConfig:(yz_win_config_t)cfg windowID:(uint32_t)winID toPeer:(YozoraPeer *)peer
{
    return peer && [peer enqueueFrameDomain:YZ_DOM_WINDOW op:YZ_OP_WIN_CONFIG flags:0
                                      objID:winID payload:&cfg payloadLen:sizeof(cfg)];
}

- (BOOL)sendMenuInvoke:(uint32_t)itemID windowID:(uint32_t)winID toPeer:(YozoraPeer *)peer
{
    yz_menu_invoke_t inv = { .item_id = itemID, .reserved = 0u };
    return peer && [peer enqueueFrameDomain:YZ_DOM_MENU op:YZ_OP_MENU_INVOKE flags:0
                                      objID:winID payload:&inv payloadLen:sizeof(inv)];
}

- (BOOL)sendSemanticAction:(yz_sem_action_t)act value:(NSString *)val toPeer:(YozoraPeer *)peer
{
    if (!peer) return NO;
    NSData *utf8 = val ? [val dataUsingEncoding:NSUTF8StringEncoding] : nil;
    act.value_len = utf8 ? (uint32_t)utf8.length : 0u;
    NSMutableData *buf = [NSMutableData dataWithBytes:&act length:sizeof(act)];
    if (act.value_len > 0)
        [buf appendBytes:utf8.bytes length:act.value_len];
    return [peer enqueueFrameDomain:YZ_DOM_SEMANTIC op:YZ_OP_SEM_ACTION flags:0
                              objID:act.window_id payload:buf.bytes payloadLen:(uint32_t)buf.length];
}

- (BOOL)sendSemanticReply:(NSData *)payload reqID:(uint32_t)reqID toPeer:(YozoraPeer *)peer
{
    if (!peer) return NO;
    const void *bytes = (payload && payload.length > 0) ? payload.bytes : NULL;
    uint32_t len = payload ? (uint32_t)payload.length : 0u;
    return [peer enqueueFrameDomain:YZ_DOM_SEMANTIC op:YZ_OP_SEM_REPLY flags:0
                              objID:reqID payload:bytes payloadLen:len];
}

@end
