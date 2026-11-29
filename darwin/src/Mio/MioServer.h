/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Mio: OS-level MCP (JSON-RPC 2.0) server connecting to Minato over
 * LOCAL_PEERTOKEN-authenticated Yozora UDS.
 */
#pragma once

#import <Foundation/Foundation.h>
#import "../Frameworks/Yozora/YozoraClient.h"

enum {
    kMioQueryTimeoutMs = 2000,
    kMioPollSliceMs    = 10,
};

@interface MioServer : NSObject
@property (nonatomic, readonly) YozoraClient *client;
@property (nonatomic, readonly) BOOL connected;
@property (nonatomic) int queryTimeoutMs;
/* Optional hook for single-process unit tests to pump server sockets while awaiting reply. */
@property (nonatomic, copy) void (^onWaitPump)(void);

- (instancetype)initWithSocketPath:(NSString *)socketPath;
- (BOOL)connect:(NSError **)errorOut;
- (void)disconnect;

/* Send a raw Mio control dict over Yozora UDS and await reply dict. */
- (NSDictionary *)queryCompositor:(NSDictionary *)req;

/* Handle one JSON-RPC 2.0 request object and return response dict (nil for notifications). */
- (NSDictionary *)handleRPCObject:(NSDictionary *)rpc;

/* Handle one JSON-RPC 2.0 UTF-8 payload and return UTF-8 JSON response bytes (nil for notifications). */
- (NSData *)handleJSONRPCData:(NSData *)jsonData;
@end
