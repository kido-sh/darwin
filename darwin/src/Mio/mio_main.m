/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * mio-mcp: OS-level MCP server binary over stdio (JSON-RPC 2.0, newline or
 * Content-Length framed) connected to Minato over LOCAL_PEERTOKEN Yozora UDS.
 */
#import <Foundation/Foundation.h>
#import "MioServer.h"

#include <ctype.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {
    kMioLineCap = 65536u,
};

static void mio_write_reply(NSData *resp, BOOL contentLengthFramed)
{
    if (!resp)
        return;
    if (contentLengthFramed) {
        fprintf(stdout, "Content-Length: %lu\r\n\r\n", (unsigned long)resp.length);
        fwrite(resp.bytes, 1, resp.length, stdout);
    } else {
        fwrite(resp.bytes, 1, resp.length, stdout);
        fputc('\n', stdout);
    }
    fflush(stdout);
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        NSString *sockPath = nil;
        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "--socket") == 0 && i + 1 < argc) {
                sockPath = [NSString stringWithUTF8String:argv[++i]];
            } else if (strcmp(argv[i], "--help") == 0 || strcmp(argv[i], "-h") == 0) {
                fprintf(stderr, "usage: mio-mcp [--socket PATH]\n");
                return 0;
            }
        }

        signal(SIGPIPE, SIG_IGN);

        MioServer *mio = [[MioServer alloc] initWithSocketPath:sockPath];
        NSError *err = nil;
        if (![mio connect:&err]) {
            fprintf(stderr, "mio-mcp: failed to connect to Minato Yozora socket: %s\n",
                    err ? err.localizedDescription.UTF8String : "handshake failed");
            return 1;
        }

        char *lineBuf = (char *)malloc(kMioLineCap);
        if (!lineBuf)
            return 1;

        while (fgets(lineBuf, (int)kMioLineCap, stdin) != NULL) {
            @autoreleasepool {
                size_t len = strlen(lineBuf);
                while (len > 0 && (lineBuf[len - 1] == '\n' || lineBuf[len - 1] == '\r'))
                    lineBuf[--len] = '\0';
                if (len == 0)
                    continue;

                if (strncasecmp(lineBuf, "Content-Length:", 15) == 0) {
                    long clen = atol(lineBuf + 15);
                    /* Consume remaining headers until blank line. */
                    while (fgets(lineBuf, (int)kMioLineCap, stdin) != NULL) {
                        size_t hlen = strlen(lineBuf);
                        while (hlen > 0 && (lineBuf[hlen - 1] == '\n' || lineBuf[hlen - 1] == '\r'))
                            lineBuf[--hlen] = '\0';
                        if (hlen == 0)
                            break;
                    }
                    if (clen <= 0 || clen > (long)YZ_MAX_PAYLOAD)
                        continue;
                    char *body = (char *)malloc((size_t)clen);
                    if (!body)
                        break;
                    size_t got = fread(body, 1, (size_t)clen, stdin);
                    if (got == (size_t)clen) {
                        NSData *inData = [NSData dataWithBytesNoCopy:body length:got freeWhenDone:YES];
                        NSData *outData = [mio handleJSONRPCData:inData];
                        mio_write_reply(outData, YES);
                    } else {
                        free(body);
                        break;
                    }
                } else {
                    NSData *inData = [NSData dataWithBytes:lineBuf length:len];
                    NSData *outData = [mio handleJSONRPCData:inData];
                    mio_write_reply(outData, NO);
                }
            }
        }

        free(lineBuf);
        [mio disconnect];
#if !__has_feature(objc_arc)
        [mio release];
#endif
    }
    return 0;
}
