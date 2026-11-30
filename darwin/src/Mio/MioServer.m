/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "MioServer.h"
#import "MioJSON.h"

#include <time.h>

#if __has_feature(objc_arc)
#define MIO_RETAIN(x) (x)
#define MIO_RELEASE(x) ((void)(x))
#define MIO_AUTORELEASE(x) (x)
#define MIO_SUPER_DEALLOC() do {} while (0)
#else
#define MIO_RETAIN(x) [(x) retain]
#define MIO_RELEASE(x) [(x) release]
#define MIO_AUTORELEASE(x) [(x) autorelease]
#define MIO_SUPER_DEALLOC() [super dealloc]
#endif

static uint64_t mio_now_ns(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_UPTIME_RAW, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

@interface MioServer () {
    NSString *_socketPath;
    YozoraClient *_client;
    int _queryTimeoutMs;
    uint32_t _pendingReqID;
    BOOL _gotReply;
    NSData *_replyData;
}
@end

@implementation MioServer

@synthesize client = _client;
@synthesize queryTimeoutMs = _queryTimeoutMs;

- (instancetype)initWithSocketPath:(NSString *)socketPath
{
    self = [super init];
    if (self) {
        if (socketPath.length == 0) {
            const char *env = getenv(YZ_ENV_DISPLAY);
            socketPath = (env && env[0]) ? [NSString stringWithUTF8String:env] : @"/tmp/yozora-0.sock";
        }
        _socketPath = [socketPath copy];
        _queryTimeoutMs = kMioQueryTimeoutMs;
        _client = [[YozoraClient alloc] initWithAppID:@"sh.kido.mio"];

        __unsafe_unretained MioServer *weakSelf = self;
        _client.onSemanticReply = ^(uint32_t reqID, NSData *payload) {
            [weakSelf didReceiveReplyID:reqID payload:payload];
        };
    }
    return self;
}

- (void)dealloc
{
    [self disconnect];
    MIO_RELEASE(_onWaitPump);
    MIO_RELEASE(_replyData);
    MIO_RELEASE(_client);
    MIO_RELEASE(_socketPath);
    MIO_SUPER_DEALLOC();
}

- (BOOL)connected { return _client.connected; }

- (void)didReceiveReplyID:(uint32_t)reqID payload:(NSData *)payload
{
    if (reqID == _pendingReqID) {
        MIO_RELEASE(_replyData);
        _replyData = [payload copy];
        _gotReply = YES;
    }
}

- (BOOL)connect:(NSError **)errorOut
{
    if (_client.connected)
        return YES;
    if (![_client connectToPath:_socketPath error:errorOut])
        return NO;

    /* Complete HELLO/WELCOME handshake so audit token verification is confirmed. */
    uint64_t deadline = mio_now_ns() + (uint64_t)_queryTimeoutMs * 1000000ULL;
    while (_client.connected && _client.clientID == 0u && mio_now_ns() < deadline) {
        if (_onWaitPump)
            _onWaitPump();
        [_client pollEventsTimeoutMs:kMioPollSliceMs];
    }
    return _client.connected && _client.clientID != 0u;
}

- (void)disconnect
{
    [_client disconnect];
}

- (NSDictionary *)queryCompositor:(NSDictionary *)req
{
    if (!_client.connected || !req)
        return @{@"ok": @NO, @"error": @"not connected to Minato"};

    NSError *err = nil;
    NSData *payload = mio_json_encode(req);
    if (!payload)
        return @{@"ok": @NO, @"error": @"failed to encode query"};

    MIO_RELEASE(_replyData);
    _replyData = nil;
    _gotReply = NO;

    uint32_t reqID = [_client sendSemanticQuery:payload];
    if (reqID == 0u)
        return @{@"ok": @NO, @"error": @"failed to send Yozora semantic query"};
    _pendingReqID = reqID;

    uint64_t deadline = mio_now_ns() + (uint64_t)_queryTimeoutMs * 1000000ULL;
    while (_client.connected && !_gotReply && mio_now_ns() < deadline) {
        if (_onWaitPump)
            _onWaitPump();
        [_client pollEventsTimeoutMs:kMioPollSliceMs];
    }

    if (!_gotReply || !_replyData)
        return @{@"ok": @NO, @"error": @"timeout waiting for Minato reply"};

    id obj = [NSJSONSerialization JSONObjectWithData:_replyData options:0 error:&err];
    if (![obj isKindOfClass:[NSDictionary class]])
        return @{@"ok": @NO, @"error": @"malformed Minato reply"};
    return (NSDictionary *)obj;
}

- (NSDictionary *)rpcErrorID:(id)reqID code:(NSInteger)code message:(NSString *)msg
{
    return @{
        @"jsonrpc": @"2.0",
        @"id": reqID ?: [NSNull null],
        @"error": @{
            @"code": @(code),
            @"message": msg ?: @"error"
        }
    };
}

- (NSDictionary *)rpcResultID:(id)reqID result:(id)result
{
    return @{
        @"jsonrpc": @"2.0",
        @"id": reqID ?: [NSNull null],
        @"result": result ?: [NSDictionary dictionary]
    };
}

- (NSArray *)mcpToolDefinitions
{
    return @[
        @{
            @"name": @"desktop_inspect",
            @"description": @"Inspect the live unified Minato Suisei semantic UI tree as compact #xxxx YAML, or request an incremental diff with since_rev.",
            @"inputSchema": @{
                @"type": @"object",
                @"properties": @{
                    @"since_rev": @{
                        @"type": @"integer",
                        @"description": @"Prior revision number for incremental diff (0 = full snapshot)"
                    }
                }
            }
        },
        @{
            @"name": @"desktop_act",
            @"description": @"Route a semantic or window action (focus, move, drag, click, press, invoke, set_value, close) to Minato or a client control by #xxxx tag.",
            @"inputSchema": @{
                @"type": @"object",
                @"required": @[@"tag", @"action"],
                @"properties": @{
                    @"tag": @{@"type": @"string", @"description": @"Semantic #xxxx or #identifier tag"},
                    @"action": @{
                        @"type": @"string",
                        @"enum": @[@"focus", @"move", @"drag", @"click", @"press", @"invoke", @"set_value", @"key", @"close"]
                    },
                    @"x": @{@"type": @"integer"},
                    @"y": @{@"type": @"integer"},
                    @"dx": @{@"type": @"integer"},
                    @"dy": @{@"type": @"integer"},
                    @"code": @{@"type": @"integer"},
                    @"flags": @{@"type": @"integer"},
                    @"value": @{@"type": @"string"},
                    @"expected_rev": @{@"type": @"integer"}
                }
            }
        },
        @{
            @"name": @"desktop_windows",
            @"description": @"List active Minato desktop windows with logical bounds, z-order, focus state, PID, scale_120, and zero-copy IOSurface token metadata.",
            @"inputSchema": @{
                @"type": @"object",
                @"properties": [NSDictionary dictionary]
            }
        }
    ];
}

- (NSDictionary *)handleToolCall:(NSDictionary *)params reqID:(id)reqID
{
    if (![params isKindOfClass:[NSDictionary class]])
        return [self rpcErrorID:reqID code:-32602 message:@"invalid params"];

    NSString *name = [params[@"name"] isKindOfClass:[NSString class]] ? params[@"name"] : nil;
    NSDictionary *args = [params[@"arguments"] isKindOfClass:[NSDictionary class]] ? params[@"arguments"] : [NSDictionary dictionary];
    if (name.length == 0)
        return [self rpcErrorID:reqID code:-32602 message:@"missing tool name"];

    if ([name isEqualToString:@"desktop_inspect"]) {
        NSMutableDictionary *q = [NSMutableDictionary dictionaryWithObject:@"inspect" forKey:@"op"];
        if ([args[@"since_rev"] isKindOfClass:[NSNumber class]])
            q[@"since_rev"] = args[@"since_rev"];
        NSDictionary *rep = [self queryCompositor:q];
        BOOL ok = [rep[@"ok"] boolValue];
        NSString *text = ok ? ([rep[@"yaml"] isKindOfClass:[NSString class]] ? rep[@"yaml"] : @"")
                            : ([rep[@"error"] isKindOfClass:[NSString class]] ? rep[@"error"] : @"inspect failed");
        return [self rpcResultID:reqID result:@{
            @"content": @[@{@"type": @"text", @"text": text}],
            @"isError": (ok ? @NO : @YES),
            @"rev": rep[@"rev"] ?: @(0),
            @"since_rev": rep[@"since_rev"] ?: @(0)
        }];
    }

    if ([name isEqualToString:@"desktop_act"]) {
        NSMutableDictionary *q = [NSMutableDictionary dictionaryWithDictionary:args];
        q[@"op"] = @"act";
        NSDictionary *rep = [self queryCompositor:q];
        BOOL ok = [rep[@"ok"] boolValue];
        NSData *j = mio_json_encode(rep);
        NSString *txt = j ? MIO_AUTORELEASE([[NSString alloc] initWithData:j encoding:NSUTF8StringEncoding]) : @"{}";
        return [self rpcResultID:reqID result:@{
            @"content": @[@{@"type": @"text", @"text": txt}],
            @"isError": (ok ? @NO : @YES),
            @"structuredContent": rep
        }];
    }

    if ([name isEqualToString:@"desktop_windows"]) {
        NSDictionary *rep = [self queryCompositor:@{@"op": @"windows"}];
        BOOL ok = [rep[@"ok"] boolValue];
        NSData *j = mio_json_encode(rep);
        NSString *txt = j ? MIO_AUTORELEASE([[NSString alloc] initWithData:j encoding:NSUTF8StringEncoding]) : @"{}";
        return [self rpcResultID:reqID result:@{
            @"content": @[@{@"type": @"text", @"text": txt}],
            @"isError": (ok ? @NO : @YES),
            @"structuredContent": rep
        }];
    }

    return [self rpcErrorID:reqID code:-32601 message:[NSString stringWithFormat:@"unknown tool: %@", name]];
}

- (NSDictionary *)handleRPCObject:(NSDictionary *)rpc
{
    if (![rpc isKindOfClass:[NSDictionary class]])
        return [self rpcErrorID:nil code:-32600 message:@"invalid request"];

    id reqID = rpc[@"id"];
    NSString *method = [rpc[@"method"] isKindOfClass:[NSString class]] ? rpc[@"method"] : nil;
    if (method.length == 0)
        return [self rpcErrorID:reqID code:-32600 message:@"missing method"];

    /* JSON-RPC notifications (no id) produce no response. */
    if ([method hasPrefix:@"notifications/"] || (!reqID && [method isEqualToString:@"initialized"]))
        return nil;

    if ([method isEqualToString:@"initialize"]) {
        return [self rpcResultID:reqID result:@{
            @"protocolVersion": @"2024-11-05",
            @"capabilities": @{
                @"tools": [NSDictionary dictionary]
            },
            @"serverInfo": @{
                @"name": @"mio",
                @"version": @"0.1.0"
            }
        }];
    }

    if ([method isEqualToString:@"ping"])
        return [self rpcResultID:reqID result:[NSDictionary dictionary]];

    if ([method isEqualToString:@"tools/list"]) {
        return [self rpcResultID:reqID result:@{
            @"tools": [self mcpToolDefinitions]
        }];
    }

    if ([method isEqualToString:@"tools/call"]) {
        NSDictionary *params = [rpc[@"params"] isKindOfClass:[NSDictionary class]] ? rpc[@"params"] : nil;
        return [self handleToolCall:params reqID:reqID];
    }

    return [self rpcErrorID:reqID code:-32601 message:[NSString stringWithFormat:@"method not found: %@", method]];
}

- (NSData *)handleJSONRPCData:(NSData *)jsonData
{
    if (!jsonData || jsonData.length == 0)
        return nil;
    NSError *err = nil;
    id obj = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:&err];
    NSDictionary *resp = nil;
    if (![obj isKindOfClass:[NSDictionary class]]) {
        resp = [self rpcErrorID:nil code:-32700 message:@"parse error"];
    } else {
        resp = [self handleRPCObject:(NSDictionary *)obj];
    }
    if (!resp)
        return nil;
    return mio_json_encode(resp);
}

@end
