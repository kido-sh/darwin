/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "YozoraClient.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#if __has_feature(objc_arc)
#define YZC_RELEASE(x) ((void)(x))
#define YZC_AUTORELEASE(x) (x)
#define YZC_SUPER_DEALLOC() do {} while (0)
#else
#define YZC_RELEASE(x) [(x) release]
#define YZC_AUTORELEASE(x) [(x) autorelease]
#define YZC_SUPER_DEALLOC() [super dealloc]
#endif

enum {
    kYzcReadChunk = 16384u,
};

@interface YozoraClient () {
    pthread_mutex_t _txLock;
    pthread_mutex_t _rxLock;
    NSString *_appID;
    int _fd;
    BOOL _connected;
    uint32_t _clientID;
    pid_t _verifiedPID;
    uid_t _verifiedEUID;
    uint32_t _nextObjID;
    uint32_t _nextSeq;
    uint32_t _nextOfferID;
    yz_output_info_t _outputInfo;
    BOOL _hasOutputInfo;
    yz_appear_t _appearance;
    BOOL _hasAppearance;
    NSMutableData *_rxBuf;
}
@end

@implementation YozoraClient

@synthesize connected = _connected;
@synthesize clientID = _clientID;
@synthesize verifiedPID = _verifiedPID;
@synthesize verifiedEUID = _verifiedEUID;
@synthesize outputInfo = _outputInfo;
@synthesize hasOutputInfo = _hasOutputInfo;
@synthesize appearance = _appearance;
@synthesize hasAppearance = _hasAppearance;

- (instancetype)initWithAppID:(NSString *)appID
{
    self = [super init];
    if (self) {
        pthread_mutex_init(&_txLock, NULL);
        pthread_mutex_init(&_rxLock, NULL);
        _appID = [appID.length > 0 ? appID : @"sh.kido.client" copy];
        _fd = -1;
        _nextObjID = 1u;
        _nextSeq = 1u;
        _nextOfferID = 1u;
        _rxBuf = [[NSMutableData alloc] init];
    }
    return self;
}

- (void)dealloc
{
    [self disconnect];
    YZC_RELEASE(_appID);
    YZC_RELEASE(_rxBuf);
    YZC_RELEASE(_onOutputInfo);
    YZC_RELEASE(_onFrameDone);
    YZC_RELEASE(_onInputEvent);
    YZC_RELEASE(_onIMEPreedit);
    YZC_RELEASE(_onIMECommit);
    YZC_RELEASE(_onAppearance);
    YZC_RELEASE(_onWindowConfig);
    YZC_RELEASE(_onMenuInvoke);
    YZC_RELEASE(_onSemanticAction);
    YZC_RELEASE(_onSemanticReply);
    pthread_mutex_destroy(&_rxLock);
    pthread_mutex_destroy(&_txLock);
    YZC_SUPER_DEALLOC();
}

- (BOOL)sendAllBytesLocked:(const uint8_t *)buf length:(size_t)len
{
    if (_fd < 0)
        return NO;
    size_t sent = 0;
    while (sent < len) {
        ssize_t n = send(_fd, buf + sent, len - sent, 0);
        if (n > 0) {
            sent += (size_t)n;
        } else if (n < 0 && errno == EINTR) {
            continue;
        } else if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            struct pollfd pfd = {.fd = _fd, .events = POLLOUT};
            if (poll(&pfd, 1, 1000) <= 0)
                return NO;
        } else {
            return NO;
        }
    }
    return YES;
}

- (BOOL)sendFrameLockedDomain:(uint16_t)domain
                           op:(uint16_t)op
                        flags:(uint16_t)flags
                        objID:(uint32_t)objID
                      payload:(const void *)payload
                   payloadLen:(uint32_t)payloadLen
{
    if (!_connected || _fd < 0 || payloadLen > YZ_MAX_PAYLOAD)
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

    if (![self sendAllBytesLocked:(const uint8_t *)&hdr length:sizeof(hdr)])
        return NO;
    if (payloadLen > 0 && payload)
        return [self sendAllBytesLocked:(const uint8_t *)payload length:payloadLen];
    return YES;
}

- (BOOL)sendFrameDomain:(uint16_t)domain
                     op:(uint16_t)op
                  flags:(uint16_t)flags
                  objID:(uint32_t)objID
                payload:(const void *)payload
             payloadLen:(uint32_t)payloadLen
{
    pthread_mutex_lock(&_txLock);
    BOOL ok = [self sendFrameLockedDomain:domain op:op flags:flags
                                    objID:objID payload:payload payloadLen:payloadLen];
    pthread_mutex_unlock(&_txLock);
    return ok;
}

- (uint32_t)allocNextObjID
{
    pthread_mutex_lock(&_txLock);
    uint32_t oid = _nextObjID++;
    pthread_mutex_unlock(&_txLock);
    return oid;
}

- (uint32_t)allocNextOfferID
{
    pthread_mutex_lock(&_txLock);
    uint32_t oid = _nextOfferID++;
    pthread_mutex_unlock(&_txLock);
    return oid;
}

- (BOOL)connectToPath:(NSString *)socketPath error:(NSError **)errorOut
{
    pthread_mutex_lock(&_txLock);
    if (_connected) {
        pthread_mutex_unlock(&_txLock);
        return YES;
    }
    if (socketPath.length == 0) {
        pthread_mutex_unlock(&_txLock);
        if (errorOut)
            *errorOut = [NSError errorWithDomain:NSPOSIXErrorDomain code:EINVAL userInfo:nil];
        return NO;
    }

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) {
        int err = errno;
        pthread_mutex_unlock(&_txLock);
        if (errorOut)
            *errorOut = [NSError errorWithDomain:NSPOSIXErrorDomain code:err userInfo:nil];
        return NO;
    }
#ifdef SO_NOSIGPIPE
    int one = 1;
    (void)setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    const char *cpath = socketPath.fileSystemRepresentation;
    if (!cpath || strlen(cpath) >= sizeof(addr.sun_path)) {
        close(fd);
        pthread_mutex_unlock(&_txLock);
        if (errorOut)
            *errorOut = [NSError errorWithDomain:NSPOSIXErrorDomain code:ENAMETOOLONG userInfo:nil];
        return NO;
    }
    strlcpy(addr.sun_path, cpath, sizeof(addr.sun_path));

    if (connect(fd, (struct sockaddr *)&addr, (socklen_t)sizeof(addr)) < 0) {
        int err = errno;
        close(fd);
        pthread_mutex_unlock(&_txLock);
        if (errorOut)
            *errorOut = [NSError errorWithDomain:NSPOSIXErrorDomain code:err userInfo:nil];
        return NO;
    }

    int fl = fcntl(fd, F_GETFL, 0);
    if (fl >= 0)
        (void)fcntl(fd, F_SETFL, fl | O_NONBLOCK);

    _fd = fd;
    _connected = YES;

    yz_hello_t hi;
    memset(&hi, 0, sizeof(hi));
    hi.proto_ver = YZ_PROTO_VER;
    hi.client_caps = 0xFFu;
    strlcpy(hi.app_id, _appID.UTF8String ?: "sh.kido.client", sizeof(hi.app_id));
    BOOL sentHi = [self sendFrameLockedDomain:YZ_DOM_CORE op:YZ_OP_HELLO flags:0
                                        objID:0 payload:&hi payloadLen:sizeof(hi)];
    pthread_mutex_unlock(&_txLock);
    if (!sentHi) {
        [self disconnect];
        if (errorOut)
            *errorOut = [NSError errorWithDomain:NSPOSIXErrorDomain code:EIO userInfo:nil];
        return NO;
    }
    return YES;
}

- (BOOL)connectFromEnvironment:(NSError **)errorOut
{
    const char *env = getenv(YZ_ENV_DISPLAY);
    NSString *path = (env && env[0]) ? [NSString stringWithUTF8String:env] : @"/tmp/yozora-0.sock";
    return [self connectToPath:path error:errorOut];
}

- (void)disconnect
{
    pthread_mutex_lock(&_rxLock);
    pthread_mutex_lock(&_txLock);
    if (_fd >= 0) {
        close(_fd);
        _fd = -1;
    }
    _connected = NO;
    [_rxBuf setLength:0];
    pthread_mutex_unlock(&_txLock);
    pthread_mutex_unlock(&_rxLock);
}

- (void)handleIncomingFrame:(yz_frame_hdr_t)hdr payload:(const uint8_t *)pay
{
    switch ((enum yz_domain)hdr.domain) {
    case YZ_DOM_CORE: {
        if (hdr.op == YZ_OP_WELCOME && hdr.payload_len == sizeof(yz_welcome_t)) {
            yz_welcome_t w;
            memcpy(&w, pay, sizeof(w));
            _clientID = w.client_id;
            _verifiedPID = (pid_t)w.peer_pid;
            _verifiedEUID = (uid_t)w.peer_euid;
        }
        break;
    }

    case YZ_DOM_OUTPUT: {
        if (hdr.op == YZ_OP_OUT_INFO && hdr.payload_len == sizeof(yz_output_info_t)) {
            memcpy(&_outputInfo, pay, sizeof(_outputInfo));
            _hasOutputInfo = YES;
            if (_onOutputInfo)
                _onOutputInfo(_outputInfo);
        }
        break;
    }

    case YZ_DOM_SURFACE: {
        if (hdr.op == YZ_OP_SURF_FRAME_DONE && hdr.payload_len == sizeof(yz_surf_frame_done_t)) {
            yz_surf_frame_done_t done;
            memcpy(&done, pay, sizeof(done));
            if (_onFrameDone)
                _onFrameDone(hdr.obj_id, done);
        }
        break;
    }

    case YZ_DOM_INPUT: {
        if (hdr.op == YZ_OP_IN_EVENT && hdr.payload_len == sizeof(yz_input_ev_t)) {
            yz_input_ev_t ev;
            memcpy(&ev, pay, sizeof(ev));
            if (_onInputEvent)
                _onInputEvent(ev);
        } else if (hdr.op == YZ_OP_IME_PREEDIT && hdr.payload_len >= sizeof(yz_ime_preedit_t)) {
            yz_ime_preedit_t pe;
            memcpy(&pe, pay, sizeof(pe));
            if ((size_t)sizeof(pe) + pe.text_len <= hdr.payload_len && _onIMEPreedit) {
                NSString *txt = YZC_AUTORELEASE([[NSString alloc] initWithBytes:pay + sizeof(pe)
                                                                         length:pe.text_len
                                                                       encoding:NSUTF8StringEncoding]);
                _onIMEPreedit(pe.window_id, txt ?: @"", pe.cursor_utf8, pe.cand_count);
            }
        } else if (hdr.op == YZ_OP_IME_COMMIT && hdr.payload_len >= sizeof(yz_ime_commit_t)) {
            yz_ime_commit_t cm;
            memcpy(&cm, pay, sizeof(cm));
            if ((size_t)sizeof(cm) + cm.text_len <= hdr.payload_len && _onIMECommit) {
                NSString *txt = YZC_AUTORELEASE([[NSString alloc] initWithBytes:pay + sizeof(cm)
                                                                         length:cm.text_len
                                                                       encoding:NSUTF8StringEncoding]);
                _onIMECommit(cm.window_id, txt ?: @"");
            }
        }
        break;
    }

    case YZ_DOM_APPEARANCE: {
        if (hdr.op == YZ_OP_APPEAR_UPDATE && hdr.payload_len == sizeof(yz_appear_t)) {
            memcpy(&_appearance, pay, sizeof(_appearance));
            _hasAppearance = YES;
            if (_onAppearance)
                _onAppearance(_appearance);
        }
        break;
    }

    case YZ_DOM_WINDOW: {
        if (hdr.op == YZ_OP_WIN_CONFIG && hdr.payload_len == sizeof(yz_win_config_t)) {
            yz_win_config_t cfg;
            memcpy(&cfg, pay, sizeof(cfg));
            if (_onWindowConfig)
                _onWindowConfig(hdr.obj_id, cfg);
        }
        break;
    }

    case YZ_DOM_MENU: {
        if (hdr.op == YZ_OP_MENU_INVOKE && hdr.payload_len == sizeof(yz_menu_invoke_t)) {
            yz_menu_invoke_t inv;
            memcpy(&inv, pay, sizeof(inv));
            if (_onMenuInvoke)
                _onMenuInvoke(hdr.obj_id, inv.item_id);
        }
        break;
    }

    case YZ_DOM_SEMANTIC: {
        if (hdr.op == YZ_OP_SEM_ACTION && hdr.payload_len >= sizeof(yz_sem_action_t)) {
            yz_sem_action_t act;
            memcpy(&act, pay, sizeof(act));
            if ((size_t)sizeof(act) + act.value_len <= hdr.payload_len && _onSemanticAction) {
                NSString *val = nil;
                if (act.value_len > 0) {
                    val = YZC_AUTORELEASE([[NSString alloc] initWithBytes:pay + sizeof(act)
                                                                   length:act.value_len
                                                                 encoding:NSUTF8StringEncoding]);
                }
                _onSemanticAction(act, val);
            }
        } else if (hdr.op == YZ_OP_SEM_REPLY) {
            if (_onSemanticReply) {
                NSData *rdata = (hdr.payload_len > 0) ? [NSData dataWithBytes:pay length:hdr.payload_len] : [NSData data];
                _onSemanticReply(hdr.obj_id, rdata);
            }
        }
        break;
    }

    default:
        break;
    }
}

- (NSUInteger)pollEventsTimeoutMs:(int)timeoutMs
{
    pthread_mutex_lock(&_txLock);
    int fd = _fd;
    BOOL conn = _connected;
    pthread_mutex_unlock(&_txLock);
    if (!conn || fd < 0)
        return 0;

    struct pollfd pfd = {.fd = fd, .events = POLLIN};
    int r = poll(&pfd, 1, timeoutMs);

    NSMutableArray *frames = [NSMutableArray array];
    BOOL needDisconnect = NO;

    pthread_mutex_lock(&_rxLock);
    if (r > 0 && (pfd.revents & (POLLIN | POLLHUP | POLLERR))) {
        uint8_t tmp[kYzcReadChunk];
        for (;;) {
            ssize_t n = recv(fd, tmp, sizeof(tmp), 0);
            if (n > 0) {
                [_rxBuf appendBytes:tmp length:(NSUInteger)n];
            } else if (n == 0) {
                needDisconnect = YES;
                break;
            } else if (errno == EINTR) {
                continue;
            } else if (errno == EAGAIN || errno == EWOULDBLOCK) {
                break;
            } else {
                needDisconnect = YES;
                break;
            }
        }
    }

    while (_rxBuf.length >= sizeof(yz_frame_hdr_t)) {
        yz_frame_hdr_t hdr;
        memcpy(&hdr, _rxBuf.bytes, sizeof(hdr));
        if (hdr.magic != YZ_MAGIC || hdr.version != YZ_PROTO_VER || hdr.payload_len > YZ_MAX_PAYLOAD) {
            needDisconnect = YES;
            break;
        }
        size_t total = sizeof(hdr) + (size_t)hdr.payload_len;
        if (_rxBuf.length < total)
            break;
        NSData *frameCopy = [NSData dataWithBytes:_rxBuf.bytes length:total];
        if (frameCopy)
            [frames addObject:frameCopy];
        [_rxBuf replaceBytesInRange:NSMakeRange(0, total) withBytes:NULL length:0];
    }
    pthread_mutex_unlock(&_rxLock);

    if (needDisconnect)
        [self disconnect];

    NSUInteger handled = 0;
    for (NSData *frame in frames) {
        if (frame.length < sizeof(yz_frame_hdr_t))
            continue;
        yz_frame_hdr_t hdr;
        memcpy(&hdr, frame.bytes, sizeof(hdr));
        const uint8_t *pay = (const uint8_t *)frame.bytes + sizeof(hdr);
        [self handleIncomingFrame:hdr payload:pay];
        handled++;
    }
    return handled;
}

- (uint32_t)createSurface
{
    uint32_t sid = [self allocNextObjID];
    if (![self sendFrameDomain:YZ_DOM_SURFACE op:YZ_OP_SURF_CREATE flags:0 objID:sid payload:NULL payloadLen:0])
        return 0;
    return sid;
}

- (BOOL)destroySurface:(uint32_t)surfaceID
{
    return [self sendFrameDomain:YZ_DOM_SURFACE op:YZ_OP_SURF_DESTROY flags:0 objID:surfaceID payload:NULL payloadLen:0];
}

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
         releaseValue:(uint64_t)releaseValue
{
    if (surfaceID == 0 || !token)
        return NO;
    yz_surf_attach_t att;
    memset(&att, 0, sizeof(att));
    memcpy(att.iosurface_token, token, YZ_TOKEN_LEN);
    att.width = width;
    att.height = height;
    att.pixel_format = pixelFormat;
    att.bytes_per_row = bytesPerRow;
    att.scale_120 = scale120 ? scale120 : YZ_SCALE_1X;
    att.acquire_event_id = acquireEventID;
    att.acquire_value = acquireValue;
    att.release_event_id = releaseEventID;
    att.release_value = releaseValue;
    return [self sendFrameDomain:YZ_DOM_SURFACE op:YZ_OP_SURF_ATTACH flags:0
                           objID:surfaceID payload:&att payloadLen:sizeof(att)];
}

- (BOOL)damageSurface:(uint32_t)surfaceID rects:(const yz_rect_t *)rects count:(uint32_t)count
{
    if (surfaceID == 0 || !rects || count == 0 || count > YZ_MAX_DAMAGE)
        return NO;
    return [self sendFrameDomain:YZ_DOM_SURFACE op:YZ_OP_SURF_DAMAGE flags:0
                           objID:surfaceID payload:rects payloadLen:(uint32_t)(count * sizeof(yz_rect_t))];
}

- (BOOL)commitSurface:(uint32_t)surfaceID
{
    return [self sendFrameDomain:YZ_DOM_SURFACE op:YZ_OP_SURF_COMMIT flags:0
                           objID:surfaceID payload:NULL payloadLen:0];
}

- (uint32_t)createWindowWithConfig:(yz_win_config_t)config
{
    uint32_t wid = [self allocNextObjID];
    if (![self sendFrameDomain:YZ_DOM_WINDOW op:YZ_OP_WIN_CREATE flags:0
                         objID:wid payload:&config payloadLen:sizeof(config)])
        return 0;
    return wid;
}

- (BOOL)updateWindowConfig:(yz_win_config_t)config forWindow:(uint32_t)windowID
{
    if (windowID == 0u)
        return NO;
    return [self sendFrameDomain:YZ_DOM_WINDOW op:YZ_OP_WIN_CONFIG flags:0
                           objID:windowID payload:&config payloadLen:sizeof(config)];
}

- (BOOL)setWindowTitle:(NSString *)title forWindow:(uint32_t)windowID
{
    NSData *utf8 = title ? [title dataUsingEncoding:NSUTF8StringEncoding] : [NSData data];
    return [self sendFrameDomain:YZ_DOM_WINDOW op:YZ_OP_WIN_TITLE flags:0
                           objID:windowID payload:utf8.bytes payloadLen:(uint32_t)utf8.length];
}

- (BOOL)destroyWindow:(uint32_t)windowID
{
    return [self sendFrameDomain:YZ_DOM_WINDOW op:YZ_OP_WIN_DESTROY flags:0
                           objID:windowID payload:NULL payloadLen:0];
}

- (BOOL)setMenuItems:(const yz_menu_item_t *)items
              titles:(NSArray *)titles
               count:(uint32_t)count
           forWindow:(uint32_t)windowID
{
    if (count > 512u || (count > 0u && !items))
        return NO;
    yz_menu_hdr_t mh = {.item_count = count, .reserved = 0};
    NSMutableData *buf = [NSMutableData dataWithBytes:&mh length:sizeof(mh)];
    for (uint32_t i = 0; i < count; i++) {
        yz_menu_item_t it = items[i];
        NSString *t = (titles && i < titles.count) ? titles[i] : @"";
        NSData *utf8 = [t dataUsingEncoding:NSUTF8StringEncoding];
        it.title_len = (uint16_t)(utf8.length > UINT16_MAX ? UINT16_MAX : utf8.length);
        [buf appendBytes:&it length:sizeof(it)];
        if (it.title_len > 0)
            [buf appendBytes:utf8.bytes length:it.title_len];
    }
    return [self sendFrameDomain:YZ_DOM_MENU op:YZ_OP_MENU_SET flags:0
                           objID:windowID payload:buf.bytes payloadLen:(uint32_t)buf.length];
}

- (BOOL)sendIMEAnchor:(yz_rect_t)caretRect forWindow:(uint32_t)windowID
{
    yz_ime_anchor_t anc;
    memset(&anc, 0, sizeof(anc));
    anc.window_id = windowID;
    anc.caret_rect = caretRect;
    return [self sendFrameDomain:YZ_DOM_INPUT op:YZ_OP_IME_ANCHOR flags:0
                           objID:windowID payload:&anc payloadLen:sizeof(anc)];
}

- (BOOL)offerClipboardUTI:(NSString *)uti data:(NSData *)payload
{
    NSData *utiData = uti ? [uti dataUsingEncoding:NSUTF8StringEncoding] : [NSData data];
    yz_data_hdr_t dh;
    memset(&dh, 0, sizeof(dh));
    dh.offer_id = [self allocNextOfferID];
    dh.uti_len = (uint32_t)utiData.length;
    dh.data_len = payload ? (uint32_t)payload.length : 0u;

    NSMutableData *buf = [NSMutableData dataWithBytes:&dh length:sizeof(dh)];
    if (dh.uti_len > 0) [buf appendBytes:utiData.bytes length:dh.uti_len];
    if (dh.data_len > 0) [buf appendBytes:payload.bytes length:dh.data_len];
    return [self sendFrameDomain:YZ_DOM_DATA op:YZ_OP_DATA_OFFER flags:0
                           objID:dh.offer_id payload:buf.bytes payloadLen:(uint32_t)buf.length];
}

- (BOOL)pushSemanticDiff:(SuiseiDiff *)diff
{
    NSData *blob = [SuiseiDocument encodeDiff:diff];
    if (!blob)
        return NO;
    return [self sendFrameDomain:YZ_DOM_SEMANTIC op:YZ_OP_SEM_DIFF flags:0
                           objID:diff.windowID payload:blob.bytes payloadLen:(uint32_t)blob.length];
}

- (BOOL)replySemanticResult:(yz_sem_result_t)result
{
    return [self sendFrameDomain:YZ_DOM_SEMANTIC op:YZ_OP_SEM_RESULT flags:0
                           objID:result.window_id payload:&result payloadLen:sizeof(result)];
}

- (uint32_t)sendSemanticQuery:(NSData *)payload
{
    uint32_t reqID = [self allocNextObjID];
    const void *bytes = (payload && payload.length > 0) ? payload.bytes : NULL;
    uint32_t len = payload ? (uint32_t)payload.length : 0u;
    if (![self sendFrameDomain:YZ_DOM_SEMANTIC op:YZ_OP_SEM_QUERY flags:0
                         objID:reqID payload:bytes payloadLen:len])
        return 0;
    return reqID;
}

@end
