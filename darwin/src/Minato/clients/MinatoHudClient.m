/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Client B (minato-client-hud): Independent interactive Metal UI/HUD window
 * rendering 7-segment GPU digits, animated progress bar, and tactile rounded
 * buttons into an exported 128-bit zero-copy IOSurface texture, publishing
 * live Suisei semantic nodes (#xxxx Base36) actionable via pointer or Mio MCP.
 */
#define KIDO_IOSURFACE_NO_APPLE_ALIAS 1
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import "../../Frameworks/IOSurface/IOSurface.h"
#import "../../Frameworks/Suisei/suisei_ir.h"
#import "../../Frameworks/Yozora/YozoraClient.h"
#include "../../Frameworks/Metal/kmtl_proto.h"

#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

@interface NSObject (KidoClientBMetalSPI)
- (BOOL)kidoSupportsIOSurface;
- (BOOL)kidoExportTexture:(id)texture outInfo:(struct kmtl_iosurface_info *)outInfo;
@end

static volatile sig_atomic_t gCliBStop = 0;

static void cli_b_on_sig(int sig)
{
    (void)sig;
    gCliBStop = 1;
}

typedef struct {
    float size[2];
    float timeSec;
    float flash;
    int32_t counter;
    int32_t accentIdx;
    float pad[2];
} HudUniforms;

static NSString *const kHudClientMSL =
    @"#include <metal_stdlib>\n"
     "using namespace metal;\n"
     "struct HudU {\n"
     "  float2 size;\n"
     "  float timeSec;\n"
     "  float flash;\n"
     "  int counter;\n"
     "  int accentIdx;\n"
     "  float2 pad;\n"
     "};\n"
     "struct HudOut { float4 pos [[position]]; float2 px; };\n"
     "vertex HudOut hud_vs(uint vid [[vertex_id]], constant HudU &u [[buffer(0)]]) {\n"
     "  float2 c[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };\n"
     "  HudOut o;\n"
     "  o.pos = float4(c[vid], 0.0, 1.0);\n"
     "  float2 uv = float2(c[vid].x * 0.5 + 0.5, 0.5 - c[vid].y * 0.5);\n"
     "  o.px = uv * u.size;\n"
     "  return o;\n"
     "}\n"
     "static float sdRBox(float2 p, float2 b, float r) {\n"
     "  float2 q = abs(p) - b + float2(r);\n"
     "  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;\n"
     "}\n"
     "static float segH(float2 p, float w, float t) { return sdRBox(p, float2(w, t), t); }\n"
     "static float segV(float2 p, float h, float t) { return sdRBox(p, float2(t, h), t); }\n"
     "static float drawDigit(float2 p, int d) {\n"
     "  const int masks[10] = { 0x7E, 0x30, 0x6D, 0x79, 0x33, 0x5B, 0x5F, 0x70, 0x7F, 0x7B };\n"
     "  int m = masks[clamp(d, 0, 9)];\n"
     "  float best = 100.0;\n"
     "  float w = 12.0, h = 11.0, t = 2.6;\n"
     "  if (m & 0x40) best = min(best, segH(p - float2(0.0, -24.0), w, t));\n"
     "  if (m & 0x20) best = min(best, segV(p - float2(13.0, -12.0), h, t));\n"
     "  if (m & 0x10) best = min(best, segV(p - float2(13.0,  12.0), h, t));\n"
     "  if (m & 0x08) best = min(best, segH(p - float2(0.0,  24.0), w, t));\n"
     "  if (m & 0x04) best = min(best, segV(p - float2(-13.0, 12.0), h, t));\n"
     "  if (m & 0x02) best = min(best, segV(p - float2(-13.0,-12.0), h, t));\n"
     "  if (m & 0x01) best = min(best, segH(p - float2(0.0,   0.0), w, t));\n"
     "  return smoothstep(1.2, -0.8, best);\n"
     "}\n"
     "fragment float4 hud_fs(HudOut in [[stage_in]], constant HudU &u [[buffer(0)]]) {\n"
     "  float2 p = in.px;\n"
     "  float2 uv = p / max(u.size, float2(1.0));\n"
     "  float3 accent = (u.accentIdx == 1) ? float3(0.96, 0.64, 0.14) :\n"
     "                  (u.accentIdx == 2) ? float3(0.96, 0.28, 0.44) :\n"
     "                                       float3(0.14, 0.84, 0.56);\n"
     "  float3 bg = mix(float3(0.075, 0.095, 0.135), float3(0.055, 0.070, 0.105), uv.y);\n"
     "  float3 col = bg;\n"
     "\n"
     "  /* Top Counter Card (32, 24, 436, 108). */\n"
     "  float dCard = sdRBox(p - float2(250.0, 78.0), float2(218.0, 54.0), 12.0);\n"
     "  if (dCard < 0.0) {\n"
     "    col = float3(0.10, 0.13, 0.185);\n"
     "    if (dCard > -1.8) col = mix(col, accent, 0.45);\n"
     "  }\n"
     "  /* Two crisp 7-segment LED digits for counter (00..99). */\n"
     "  int val = clamp(u.counter, 0, 99);\n"
     "  float dig1 = drawDigit(p - float2(92.0, 78.0), val / 10);\n"
     "  float dig0 = drawDigit(p - float2(138.0, 78.0), val % 10);\n"
     "  float digMask = max(dig1, dig0);\n"
     "  col = mix(col, mix(accent, float3(1.0), 0.35 + 0.4 * u.flash), digMask);\n"
     "\n"
     "  /* 10 LED tally bars on right side of Counter Card. */\n"
     "  for (int i = 0; i < 10; i++) {\n"
     "    float bx = 200.0 + float(i) * 24.0;\n"
     "    float dBar = sdRBox(p - float2(bx, 78.0), float2(7.0, 26.0), 3.0);\n"
     "    if (dBar < 0.0) {\n"
     "      bool lit = (i < (u.counter % 11));\n"
     "      col = lit ? mix(accent, float3(1.0), 0.20) : float3(0.16, 0.20, 0.27);\n"
     "    }\n"
     "  }\n"
     "\n"
     "  /* Animated Progress Bar (32, 152, 436, 36). */\n"
     "  float dProgBg = sdRBox(p - float2(250.0, 170.0), float2(218.0, 18.0), 9.0);\n"
     "  if (dProgBg < 0.0) {\n"
     "    col = float3(0.11, 0.14, 0.20);\n"
     "    float frac = clamp(0.15 + float(u.counter % 10) * 0.095, 0.15, 1.0);\n"
     "    float fillW = 430.0 * frac;\n"
     "    float localX = p.x - 35.0;\n"
     "    if (localX >= 0.0 && localX <= fillW) {\n"
     "      float shimmer = 0.85 + 0.15 * sin(localX * 0.06 - u.timeSec * 4.5);\n"
     "      col = accent * shimmer;\n"
     "    }\n"
     "  }\n"
     "\n"
     "  /* Left Button: Boost Counter (32, 224, 206, 88). */\n"
     "  float2 b1C = float2(135.0, 268.0);\n"
     "  float dBtn1 = sdRBox(p - b1C, float2(103.0, 44.0), 12.0);\n"
     "  if (dBtn1 < 0.0) {\n"
     "    float3 base1 = mix(accent * 0.78, float3(1.0), 0.18 * u.flash);\n"
     "    col = mix(base1 * 0.85, base1 * 1.12, clamp(1.0 - (p.y - 224.0) / 88.0, 0.0, 1.0));\n"
     "    if (dBtn1 > -2.0) col = mix(col, float3(1.0), 0.35);\n"
     "    /* Bold plus (+) glyph in button center. */\n"
     "    float dPlus = min(sdRBox(p - b1C, float2(16.0, 4.0), 2.0),\n"
     "                      sdRBox(p - b1C, float2(4.0, 16.0), 2.0));\n"
     "    col = mix(col, float3(0.06, 0.08, 0.12), smoothstep(1.0, -0.5, dPlus));\n"
     "  }\n"
     "\n"
     "  /* Right Button: Cycle Accent (262, 224, 206, 88). */\n"
     "  float2 b2C = float2(365.0, 268.0);\n"
     "  float dBtn2 = sdRBox(p - b2C, float2(103.0, 44.0), 12.0);\n"
     "  if (dBtn2 < 0.0) {\n"
     "    col = float3(0.16, 0.21, 0.30);\n"
     "    if (dBtn2 > -2.0) col = mix(col, accent, 0.75);\n"
     "    float rRing = abs(length(p - b2C) - 14.0);\n"
     "    col = mix(col, accent, smoothstep(4.2, 2.6, rRing));\n"
     "    float rDot = length(p - b2C);\n"
     "    col = mix(col, float3(0.95, 0.97, 1.0), smoothstep(5.5, 4.0, rDot));\n"
     "  }\n"
     "  return float4(col, 1.0);\n"
     "}\n";

static NSString *accent_name(int idx)
{
    if (idx == 1) return @"amber";
    if (idx == 2) return @"rose";
    return @"emerald";
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        const char *envSock = getenv(YZ_ENV_DISPLAY);
        NSString *sockPath = (envSock && envSock[0])
                                 ? [NSString stringWithUTF8String:envSock]
                                 : @"/tmp/yozora-0.sock";
        int winX = 656, winY = 148, surfW = 500, surfH = 360;
        uint64_t maxFrames = 0ULL;

        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "--socket") == 0 && i + 1 < argc)
                sockPath = [NSString stringWithUTF8String:argv[++i]];
            else if (strcmp(argv[i], "--x") == 0 && i + 1 < argc)
                winX = atoi(argv[++i]);
            else if (strcmp(argv[i], "--y") == 0 && i + 1 < argc)
                winY = atoi(argv[++i]);
            else if (strcmp(argv[i], "--w") == 0 && i + 1 < argc)
                surfW = atoi(argv[++i]);
            else if (strcmp(argv[i], "--h") == 0 && i + 1 < argc)
                surfH = atoi(argv[++i]);
            else if (strcmp(argv[i], "--frames") == 0 && i + 1 < argc)
                maxFrames = (uint64_t)atoll(argv[++i]);
        }

        signal(SIGINT, cli_b_on_sig);
        signal(SIGTERM, cli_b_on_sig);
        signal(SIGPIPE, SIG_IGN);

        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (!dev || ![(id)dev respondsToSelector:@selector(kidoSupportsIOSurface)] ||
            ![(id)dev kidoSupportsIOSurface]) {
            fprintf(stderr, "minato-client-hud: Metal IOSurface sharing unavailable\n");
            return 1;
        }

        MTLTextureDescriptor *ctd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                       width:(NSUInteger)surfW
                                                                                      height:(NSUInteger)surfH
                                                                                   mipmapped:NO];
        ctd.storageMode = MTLStorageModePrivate;
        ctd.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        id<MTLTexture> colorTex = [dev newTextureWithDescriptor:ctd];

        struct kmtl_iosurface_info surfInfo;
        memset(&surfInfo, 0, sizeof(surfInfo));
        if (![(id)dev kidoExportTexture:colorTex outInfo:&surfInfo]) {
            fprintf(stderr, "minato-client-hud: kidoExportTexture failed\n");
            return 1;
        }

        KidoIOSurfaceRef ioSurf = KidoIOSurfaceCreateWithToken(surfInfo.token,
                                                               surfInfo.width,
                                                               surfInfo.height,
                                                               surfInfo.pixel_format,
                                                               surfInfo.bytes_per_row);
        uint8_t tok[YZ_TOKEN_LEN];
        memset(tok, 0, sizeof(tok));
        if (ioSurf)
            KidoIOSurfaceGetToken(ioSurf, tok);
        else
            memcpy(tok, surfInfo.token, YZ_TOKEN_LEN);

        NSError *err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:kHudClientMSL options:nil error:&err];
        if (!lib) {
            fprintf(stderr, "minato-client-hud: shader compile failed: %s\n",
                    err ? err.localizedDescription.UTF8String : "error");
            return 1;
        }
        id<MTLFunction> vs = [lib newFunctionWithName:@"hud_vs"];
        id<MTLFunction> fs = [lib newFunctionWithName:@"hud_fs"];
        MTLRenderPipelineDescriptor *pdesc = [[MTLRenderPipelineDescriptor alloc] init];
        pdesc.vertexFunction = vs;
        pdesc.fragmentFunction = fs;
        pdesc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        id<MTLRenderPipelineState> pso = [dev newRenderPipelineStateWithDescriptor:pdesc error:&err];
        id<MTLCommandQueue> queue = [dev newCommandQueue];

        YozoraClient *client = [[YozoraClient alloc] initWithAppID:@"sh.kido.demo.hud"];
        for (int attempt = 0; attempt < 50 && !client.connected && !gCliBStop; attempt++) {
            if ([client connectToPath:sockPath error:&err])
                break;
            usleep(50000);
        }
        if (!client.connected) {
            fprintf(stderr, "minato-client-hud: failed to connect to %s\n", sockPath.UTF8String);
            return 1;
        }
        for (int i = 0; i < 20 && client.clientID == 0; i++)
            [client pollEventsTimeoutMs:10];

        uint32_t surfID = [client createSurface];
        uint32_t scale120 = client.hasOutputInfo ? client.outputInfo.scale_120 : YZ_SCALE_1X;
        [client attachSurface:surfID
                        token:tok
                        width:surfInfo.width
                       height:surfInfo.height
                  pixelFormat:surfInfo.pixel_format
                  bytesPerRow:surfInfo.bytes_per_row
                     scale120:scale120
                 acquireEvent:0 acquireValue:0
                 releaseEvent:0 releaseValue:0];
        [client commitSurface:surfID];

        yz_win_config_t wcfg;
        memset(&wcfg, 0, sizeof(wcfg));
        wcfg.role = YZ_WIN_NORMAL;
        wcfg.style_mask = YZ_STYLE_TITLED | YZ_STYLE_CLOSABLE;
        wcfg.surface_id = surfID;
        wcfg.logical_bounds = (yz_rect_t){ winX, winY, surfW, surfH + 28 };
        wcfg.scale_120 = scale120;
        uint32_t winID = [client createWindowWithConfig:wcfg];
        [client setWindowTitle:@"Minato Control HUD" forWindow:winID];

        SuiseiDocument *semDoc = [[SuiseiDocument alloc] initWithAppID:@"sh.kido.demo.hud" windowID:winID];
        __block int32_t counter = 0;
        __block int32_t accentIdx = 0;
        __block float flash = 0.0f;
        __block uint64_t boostSemID = 0ULL;
        __block uint64_t accentSemID = 0ULL;

        __unsafe_unretained YozoraClient *weakClient = client;
        void (^publishSemantic)(void) = ^{
            NSString *cntStr = [NSString stringWithFormat:@"%d", counter];
            NSString *pctStr = [NSString stringWithFormat:@"%d%%", 15 + (counter % 10) * 9];
            [semDoc upsertNodeWithParent:0ULL role:SUISEI_ROLE_LABEL identifier:nil
                                   label:@"Counter" value:cntStr key:@"counter_lbl"
                                  states:SUISEI_ST_READY actions:0u
                                  bounds:(suisei_rect_t){32, 24, 436, 108}];
            [semDoc upsertNodeWithParent:0ULL role:SUISEI_ROLE_PROGRESS identifier:nil
                                   label:@"Power Level" value:pctStr key:@"power_bar"
                                  states:SUISEI_ST_READY actions:0u
                                  bounds:(suisei_rect_t){32, 152, 436, 36}];
            boostSemID = [semDoc upsertNodeWithParent:0ULL role:SUISEI_ROLE_BUTTON identifier:nil
                                                label:@"Boost Counter" value:cntStr key:@"boost_btn"
                                               states:SUISEI_ST_READY
                                              actions:SUISEI_ACT_PRESS | SUISEI_ACT_FOCUS
                                               bounds:(suisei_rect_t){32, 224, 206, 88}];
            accentSemID = [semDoc upsertNodeWithParent:0ULL role:SUISEI_ROLE_BUTTON identifier:nil
                                                 label:@"Cycle Accent" value:accent_name(accentIdx) key:@"accent_btn"
                                                states:SUISEI_ST_READY
                                               actions:SUISEI_ACT_PRESS | SUISEI_ACT_FOCUS
                                                bounds:(suisei_rect_t){262, 224, 206, 88}];
            [weakClient pushSemanticDiff:[semDoc commitRevision]];
        };
        publishSemantic();

        client.onInputEvent = ^(yz_input_ev_t ev) {
            if (ev.type != KMTL_IN_EV_BTN_DOWN)
                return;
            int32_t lx = ev.x_q16 >> 16;
            int32_t ly = ev.y_q16 >> 16;
            if (lx >= 32 && lx <= 238 && ly >= 224 && ly <= 312) {
                counter++;
                flash = 1.0f;
                publishSemantic();
            } else if (lx >= 262 && lx <= 468 && ly >= 224 && ly <= 312) {
                accentIdx = (accentIdx + 1) % 3;
                flash = 1.0f;
                publishSemantic();
            }
        };

        client.onSemanticAction = ^(yz_sem_action_t act, NSString *val) {
            (void)val;
            suisei_status_t st = [semDoc validateActionTarget:act.sem_id action:act.action expectedRev:act.expected_rev];
            if (st == SUISEI_OK) {
                if (act.sem_id == boostSemID) {
                    counter++;
                    flash = 1.0f;
                    publishSemantic();
                } else if (act.sem_id == accentSemID) {
                    accentIdx = (accentIdx + 1) % 3;
                    flash = 1.0f;
                    publishSemantic();
                }
            }
            yz_sem_result_t res = {
                .status = (int32_t)st,
                .window_id = act.window_id,
                .sem_id = act.sem_id,
                .current_rev = semDoc.rev,
            };
            [weakClient replySemanticResult:res];
        };

        printf("minato-client-hud: connected cid=%u win=%u surf=%u size=%ux%u\n",
               client.clientID, winID, surfID, surfInfo.width, surfInfo.height);
        fflush(stdout);

        double t0 = CACurrentMediaTime();
        uint64_t f = 0ULL;
        while (!gCliBStop && client.connected) {
            if (maxFrames > 0ULL && f >= maxFrames)
                break;
            @autoreleasepool {
                HudUniforms u;
                memset(&u, 0, sizeof(u));
                u.size[0] = (float)surfW;
                u.size[1] = (float)surfH;
                u.timeSec = (float)(CACurrentMediaTime() - t0);
                u.flash = flash;
                u.counter = counter;
                u.accentIdx = accentIdx;
                if (flash > 0.02f) flash *= 0.88f; else flash = 0.0f;

                MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
                rpd.colorAttachments[0].texture = colorTex;
                rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
                rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
                rpd.colorAttachments[0].clearColor = MTLClearColorMake(0.06, 0.08, 0.12, 1.0);

                id<MTLCommandBuffer> cb = [queue commandBuffer];
                id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
                MTLViewport vpt = { 0.0, 0.0, (double)surfW, (double)surfH, 0.0, 1.0 };
                [enc setViewport:vpt];
                [enc setRenderPipelineState:pso];
                [enc setVertexBytes:&u length:sizeof(u) atIndex:0];
                [enc setFragmentBytes:&u length:sizeof(u) atIndex:0];
                [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
                [enc endEncoding];
                [cb commit];
                [cb waitUntilCompleted];

                [client commitSurface:surfID];
                [client pollEventsTimeoutMs:12];
                f++;
            }
        }

        printf("minato-client-hud: stopped frames=%llu counter=%d accent=%s\n",
               (unsigned long long)f, counter, accent_name(accentIdx).UTF8String);
        fflush(stdout);
        [client disconnect];
        if (ioSurf)
            KidoIOSurfaceRelease(ioSurf);
#if !__has_feature(objc_arc)
        [semDoc release];
        [client release];
        [queue release];
        [pso release];
        [pdesc release];
        [fs release]; [vs release];
        [lib release];
        [colorTex release];
        [dev release];
#endif
    }
    return 0;
}
