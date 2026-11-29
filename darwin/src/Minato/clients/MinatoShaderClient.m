/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Client A (minato-client-shader): Independent Metal 3D shader window rendering
 * a live rotating Phong-shaded iridescent torus + faceted cube into a zero-copy
 * exported 128-bit IOSurface texture composited by Minato over Yozora.
 */
#define KIDO_IOSURFACE_NO_APPLE_ALIAS 1
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import "../../Frameworks/IOSurface/IOSurface.h"
#import "../../Frameworks/Suisei/suisei_ir.h"
#import "../../Frameworks/Yozora/YozoraClient.h"
#include "../../Frameworks/Metal/kmtl_proto.h"

#include <math.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

@interface NSObject (KidoClientAMetalSPI)
- (BOOL)kidoSupportsIOSurface;
- (BOOL)kidoExportTexture:(id)texture outInfo:(struct kmtl_iosurface_info *)outInfo;
@end

static volatile sig_atomic_t gCliAStop = 0;

static void cli_a_on_sig(int sig)
{
    (void)sig;
    gCliAStop = 1;
}

typedef struct {
    float pos[3];
    float normal[3];
    float color[3];
} ShaderVtx;

typedef struct {
    float mvp[16];
    float model[16];
    float lightDir[4];
    float eyePos[4];
} ShaderUni;

static void m4_ident(float m[16])
{
    memset(m, 0, 16 * sizeof(float));
    m[0] = m[5] = m[10] = m[15] = 1.0f;
}

static void m4_mul(float out[16], const float a[16], const float b[16])
{
    float r[16];
    for (int col = 0; col < 4; col++) {
        for (int row = 0; row < 4; row++) {
            r[col * 4 + row] =
                a[0 * 4 + row] * b[col * 4 + 0] +
                a[1 * 4 + row] * b[col * 4 + 1] +
                a[2 * 4 + row] * b[col * 4 + 2] +
                a[3 * 4 + row] * b[col * 4 + 3];
        }
    }
    memcpy(out, r, sizeof(r));
}

static void m4_persp(float m[16], float fovY, float aspect, float zn, float zf)
{
    memset(m, 0, 16 * sizeof(float));
    float ys = 1.0f / tanf(fovY * 0.5f);
    float xs = ys / aspect;
    float zs = zf / (zn - zf);
    m[0] = xs; m[5] = ys; m[10] = zs; m[11] = -1.0f; m[14] = zn * zs;
}

static void m4_trans(float m[16], float x, float y, float z)
{
    m4_ident(m);
    m[12] = x; m[13] = y; m[14] = z;
}

static void m4_rot_x(float m[16], float a)
{
    m4_ident(m);
    float c = cosf(a), s = sinf(a);
    m[5] = c; m[6] = s; m[9] = -s; m[10] = c;
}

static void m4_rot_y(float m[16], float a)
{
    m4_ident(m);
    float c = cosf(a), s = sinf(a);
    m[0] = c; m[2] = -s; m[8] = s; m[10] = c;
}

static void m4_rot_z(float m[16], float a)
{
    m4_ident(m);
    float c = cosf(a), s = sinf(a);
    m[0] = c; m[1] = s; m[4] = -s; m[5] = c;
}

static void build_torus(float R, float r, int segU, int segV,
                        ShaderVtx **outV, uint32_t *outVC,
                        uint16_t **outI, uint32_t *outIC)
{
    uint32_t vc = (uint32_t)((segU + 1) * (segV + 1));
    uint32_t ic = (uint32_t)(segU * segV * 6);
    ShaderVtx *v = (ShaderVtx *)calloc(vc, sizeof(ShaderVtx));
    uint16_t *idx = (uint16_t *)calloc(ic, sizeof(uint16_t));
    uint32_t k = 0;
    for (int i = 0; i <= segU; i++) {
        float u = (float)i / (float)segU * (float)(2.0 * M_PI);
        float cu = cosf(u), su = sinf(u);
        for (int j = 0; j <= segV; j++) {
            float vt = (float)j / (float)segV * (float)(2.0 * M_PI);
            float cv = cosf(vt), sv = sinf(vt);
            v[k].pos[0] = (R + r * cv) * cu;
            v[k].pos[1] = (R + r * cv) * su;
            v[k].pos[2] = r * sv;
            v[k].normal[0] = cv * cu;
            v[k].normal[1] = cv * su;
            v[k].normal[2] = sv;
            v[k].color[0] = 0.56f + 0.42f * cosf(u + 0.0f);
            v[k].color[1] = 0.56f + 0.42f * cosf(u + 2.094f);
            v[k].color[2] = 0.60f + 0.38f * cosf(u + 4.188f);
            k++;
        }
    }
    uint32_t p = 0;
    int stride = segV + 1;
    for (int i = 0; i < segU; i++) {
        for (int j = 0; j < segV; j++) {
            uint16_t a = (uint16_t)(i * stride + j);
            uint16_t b = (uint16_t)((i + 1) * stride + j);
            uint16_t c = (uint16_t)((i + 1) * stride + (j + 1));
            uint16_t d = (uint16_t)(i * stride + (j + 1));
            idx[p++] = a; idx[p++] = b; idx[p++] = c;
            idx[p++] = a; idx[p++] = c; idx[p++] = d;
        }
    }
    *outV = v; *outVC = vc; *outI = idx; *outIC = ic;
}

static void build_cube(float half, ShaderVtx **outV, uint32_t *outVC,
                       uint16_t **outI, uint32_t *outIC)
{
    static const float fn[6][3] = {
        {0, 0, 1}, {0, 0, -1}, {1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}
    };
    static const float fc[6][3] = {
        {0.96f, 0.32f, 0.30f}, {0.18f, 0.84f, 0.54f}, {0.26f, 0.58f, 0.98f},
        {0.98f, 0.78f, 0.22f}, {0.84f, 0.36f, 0.96f}, {0.20f, 0.90f, 0.94f}
    };
    static const float fq[6][4][3] = {
        {{-1,-1, 1}, { 1,-1, 1}, { 1, 1, 1}, {-1, 1, 1}},
        {{ 1,-1,-1}, {-1,-1,-1}, {-1, 1,-1}, { 1, 1,-1}},
        {{ 1,-1, 1}, { 1,-1,-1}, { 1, 1,-1}, { 1, 1, 1}},
        {{-1,-1,-1}, {-1,-1, 1}, {-1, 1, 1}, {-1, 1,-1}},
        {{-1, 1, 1}, { 1, 1, 1}, { 1, 1,-1}, {-1, 1,-1}},
        {{-1,-1,-1}, { 1,-1,-1}, { 1,-1, 1}, {-1,-1, 1}}
    };
    ShaderVtx *v = (ShaderVtx *)calloc(24, sizeof(ShaderVtx));
    uint16_t *idx = (uint16_t *)calloc(36, sizeof(uint16_t));
    for (int f = 0; f < 6; f++) {
        for (int k = 0; k < 4; k++) {
            ShaderVtx *d = &v[f * 4 + k];
            d->pos[0] = fq[f][k][0] * half;
            d->pos[1] = fq[f][k][1] * half;
            d->pos[2] = fq[f][k][2] * half;
            d->normal[0] = fn[f][0]; d->normal[1] = fn[f][1]; d->normal[2] = fn[f][2];
            d->color[0] = fc[f][0]; d->color[1] = fc[f][1]; d->color[2] = fc[f][2];
        }
        uint16_t base = (uint16_t)(f * 4);
        idx[f * 6 + 0] = base + 0; idx[f * 6 + 1] = base + 1; idx[f * 6 + 2] = base + 2;
        idx[f * 6 + 3] = base + 0; idx[f * 6 + 4] = base + 2; idx[f * 6 + 5] = base + 3;
    }
    *outV = v; *outVC = 24; *outI = idx; *outIC = 36;
}

static NSString *const kShaderClientMSL =
    @"#include <metal_stdlib>\n"
     "using namespace metal;\n"
     "struct BgOut { float4 pos [[position]]; float2 uv; };\n"
     "vertex BgOut bg_vs(uint vid [[vertex_id]]) {\n"
     "  float2 p[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };\n"
     "  BgOut o; o.pos = float4(p[vid], 0.9999, 1.0); o.uv = p[vid] * 0.5 + 0.5; return o;\n"
     "}\n"
     "fragment float4 bg_fs(BgOut in [[stage_in]], constant float4 &tp [[buffer(0)]]) {\n"
     "  float2 c = in.uv - float2(0.5 + 0.08 * sin(tp.x * 0.6), 0.52);\n"
     "  float d = length(c * float2(1.25, 1.0));\n"
     "  float3 topC = float3(0.07, 0.11, 0.24);\n"
     "  float3 botC = float3(0.03, 0.04, 0.10);\n"
     "  float3 glow = float3(0.16, 0.26, 0.48) * exp(-d * d * 4.2);\n"
     "  float3 col = mix(botC, topC, clamp(in.uv.y, 0.0, 1.0)) + glow;\n"
     "  return float4(col, 1.0);\n"
     "}\n"
     "struct VIn { float3 pos [[attribute(0)]]; float3 nrm [[attribute(1)]]; float3 col [[attribute(2)]]; };\n"
     "struct Uni { float4x4 mvp; float4x4 model; float4 lightDir; float4 eyePos; };\n"
     "struct VOut { float4 pos [[position]]; float3 wp; float3 wn; float3 col; };\n"
     "vertex VOut mesh_vs(VIn in [[stage_in]], constant Uni &u [[buffer(1)]]) {\n"
     "  VOut o;\n"
     "  o.pos = u.mvp * float4(in.pos, 1.0);\n"
     "  o.wp = (u.model * float4(in.pos, 1.0)).xyz;\n"
     "  o.wn = normalize((u.model * float4(in.nrm, 0.0)).xyz);\n"
     "  o.col = in.col;\n"
     "  return o;\n"
     "}\n"
     "fragment float4 mesh_fs(VOut in [[stage_in]], constant Uni &u [[buffer(1)]]) {\n"
     "  float3 N = normalize(in.wn);\n"
     "  float3 L = normalize(u.lightDir.xyz);\n"
     "  float3 V = normalize(u.eyePos.xyz - in.wp);\n"
     "  float3 H = normalize(L + V);\n"
     "  float ndl = max(dot(N, L), 0.0);\n"
     "  float spec = pow(max(dot(N, H), 0.0), 42.0);\n"
     "  float rim = pow(1.0 - max(dot(N, V), 0.0), 2.8);\n"
     "  float hemi = 0.5 * N.y + 0.5;\n"
     "  float3 amb = mix(float3(0.10, 0.12, 0.22), float3(0.28, 0.34, 0.46), hemi);\n"
     "  float3 col = in.col * (amb + 0.90 * ndl) + float3(0.80, 0.88, 1.0) * (0.50 * spec + 0.30 * rim);\n"
     "  return float4(clamp(col, 0.0, 1.0), 1.0);\n"
     "}\n";

int main(int argc, char **argv)
{
    @autoreleasepool {
        const char *envSock = getenv(YZ_ENV_DISPLAY);
        NSString *sockPath = (envSock && envSock[0])
                                 ? [NSString stringWithUTF8String:envSock]
                                 : @"/tmp/yozora-0.sock";
        int winX = 48, winY = 66, surfW = 560, surfH = 400;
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

        signal(SIGINT, cli_a_on_sig);
        signal(SIGTERM, cli_a_on_sig);
        signal(SIGPIPE, SIG_IGN);

        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (!dev || ![(id)dev respondsToSelector:@selector(kidoSupportsIOSurface)] ||
            ![(id)dev kidoSupportsIOSurface]) {
            fprintf(stderr, "minato-client-shader: Metal IOSurface sharing unavailable\n");
            return 1;
        }

        /* Create private Metal render target + depth texture and export 128-bit IOSurface token. */
        MTLTextureDescriptor *ctd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                       width:(NSUInteger)surfW
                                                                                      height:(NSUInteger)surfH
                                                                                   mipmapped:NO];
        ctd.storageMode = MTLStorageModePrivate;
        ctd.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        id<MTLTexture> colorTex = [dev newTextureWithDescriptor:ctd];

        MTLTextureDescriptor *dtd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float
                                                                                       width:(NSUInteger)surfW
                                                                                      height:(NSUInteger)surfH
                                                                                   mipmapped:NO];
        dtd.storageMode = MTLStorageModePrivate;
        dtd.usage = MTLTextureUsageRenderTarget;
        id<MTLTexture> depthTex = [dev newTextureWithDescriptor:dtd];

        struct kmtl_iosurface_info surfInfo;
        memset(&surfInfo, 0, sizeof(surfInfo));
        if (![(id)dev kidoExportTexture:colorTex outInfo:&surfInfo]) {
            fprintf(stderr, "minato-client-shader: kidoExportTexture failed\n");
            return 1;
        }

        /* Exercise clean-room IOSurface.framework capability token wrapper. */
        KidoIOSurfaceRef ioSurf = KidoIOSurfaceCreateWithToken(surfInfo.token,
                                                               surfInfo.width,
                                                               surfInfo.height,
                                                               surfInfo.pixel_format,
                                                               surfInfo.bytes_per_row);
        uint8_t tok[YZ_TOKEN_LEN];
        memset(tok, 0, sizeof(tok));
        if (ioSurf) {
            KidoIOSurfaceGetToken(ioSurf, tok);
        } else {
            memcpy(tok, surfInfo.token, YZ_TOKEN_LEN);
        }

        /* Compile shaders & build 3D torus + cube geometry. */
        NSError *err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:kShaderClientMSL options:nil error:&err];
        if (!lib) {
            fprintf(stderr, "minato-client-shader: shader compile failed: %s\n",
                    err ? err.localizedDescription.UTF8String : "error");
            return 1;
        }
        id<MTLFunction> bgVS = [lib newFunctionWithName:@"bg_vs"];
        id<MTLFunction> bgFS = [lib newFunctionWithName:@"bg_fs"];
        id<MTLFunction> meshVS = [lib newFunctionWithName:@"mesh_vs"];
        id<MTLFunction> meshFS = [lib newFunctionWithName:@"mesh_fs"];

        MTLRenderPipelineDescriptor *bgDesc = [[MTLRenderPipelineDescriptor alloc] init];
        bgDesc.vertexFunction = bgVS;
        bgDesc.fragmentFunction = bgFS;
        bgDesc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        bgDesc.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        id<MTLRenderPipelineState> bgPSO = [dev newRenderPipelineStateWithDescriptor:bgDesc error:&err];

        MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];
        vd.attributes[0].format = MTLVertexFormatFloat3;
        vd.attributes[0].offset = offsetof(ShaderVtx, pos);
        vd.attributes[0].bufferIndex = 0;
        vd.attributes[1].format = MTLVertexFormatFloat3;
        vd.attributes[1].offset = offsetof(ShaderVtx, normal);
        vd.attributes[1].bufferIndex = 0;
        vd.attributes[2].format = MTLVertexFormatFloat3;
        vd.attributes[2].offset = offsetof(ShaderVtx, color);
        vd.attributes[2].bufferIndex = 0;
        vd.layouts[0].stride = sizeof(ShaderVtx);
        vd.layouts[0].stepFunction = MTLVertexStepFunctionPerVertex;

        MTLRenderPipelineDescriptor *meshDesc = [[MTLRenderPipelineDescriptor alloc] init];
        meshDesc.vertexFunction = meshVS;
        meshDesc.fragmentFunction = meshFS;
        meshDesc.vertexDescriptor = vd;
        meshDesc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        meshDesc.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        id<MTLRenderPipelineState> meshPSO = [dev newRenderPipelineStateWithDescriptor:meshDesc error:&err];

        MTLDepthStencilDescriptor *bgDs = [[MTLDepthStencilDescriptor alloc] init];
        bgDs.depthCompareFunction = MTLCompareFunctionAlways;
        bgDs.depthWriteEnabled = NO;
        id<MTLDepthStencilState> bgDSS = [dev newDepthStencilStateWithDescriptor:bgDs];

        MTLDepthStencilDescriptor *meshDs = [[MTLDepthStencilDescriptor alloc] init];
        meshDs.depthCompareFunction = MTLCompareFunctionLess;
        meshDs.depthWriteEnabled = YES;
        id<MTLDepthStencilState> meshDSS = [dev newDepthStencilStateWithDescriptor:meshDs];

        ShaderVtx *tV = NULL; uint32_t tVC = 0; uint16_t *tI = NULL; uint32_t tIC = 0;
        build_torus(1.18f, 0.38f, 44, 24, &tV, &tVC, &tI, &tIC);
        id<MTLBuffer> torusVB = [dev newBufferWithBytes:tV length:tVC * sizeof(ShaderVtx) options:MTLResourceStorageModeShared];
        id<MTLBuffer> torusIB = [dev newBufferWithBytes:tI length:tIC * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        free(tV); free(tI);

        ShaderVtx *cV = NULL; uint32_t cVC = 0; uint16_t *cI = NULL; uint32_t cIC = 0;
        build_cube(0.48f, &cV, &cVC, &cI, &cIC);
        id<MTLBuffer> cubeVB = [dev newBufferWithBytes:cV length:cVC * sizeof(ShaderVtx) options:MTLResourceStorageModeShared];
        id<MTLBuffer> cubeIB = [dev newBufferWithBytes:cI length:cIC * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        free(cV); free(cI);

        id<MTLCommandQueue> queue = [dev newCommandQueue];

        /* Connect to Minato over Yozora UDS. */
        YozoraClient *client = [[YozoraClient alloc] initWithAppID:@"sh.kido.demo.shader"];
        for (int attempt = 0; attempt < 50 && !client.connected && !gCliAStop; attempt++) {
            if ([client connectToPath:sockPath error:&err])
                break;
            usleep(50000);
        }
        if (!client.connected) {
            fprintf(stderr, "minato-client-shader: failed to connect to %s\n", sockPath.UTF8String);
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
        wcfg.style_mask = YZ_STYLE_TITLED | YZ_STYLE_CLOSABLE | YZ_STYLE_RESIZABLE;
        wcfg.surface_id = surfID;
        wcfg.logical_bounds = (yz_rect_t){ winX, winY, surfW, surfH + 28 };
        wcfg.scale_120 = scale120;
        uint32_t winID = [client createWindowWithConfig:wcfg];
        [client setWindowTitle:@"Aurora 3D Metal" forWindow:winID];

        SuiseiDocument *semDoc = [[SuiseiDocument alloc] initWithAppID:@"sh.kido.demo.shader" windowID:winID];
        __block BOOL turbo = NO;
        uint64_t canvasSemID = [semDoc upsertNodeWithParent:0ULL
                                                       role:SUISEI_ROLE_CANVAS
                                                 identifier:nil
                                                      label:@"Aurora 3D Torus"
                                                      value:@"speed=normal"
                                                        key:@"aurora_canvas"
                                                     states:SUISEI_ST_READY
                                                    actions:SUISEI_ACT_PRESS | SUISEI_ACT_FOCUS
                                                     bounds:(suisei_rect_t){0, 0, surfW, surfH}];
        [client pushSemanticDiff:[semDoc commitRevision]];

        __unsafe_unretained YozoraClient *weakClient = client;
        client.onInputEvent = ^(yz_input_ev_t ev) {
            if (ev.type == KMTL_IN_EV_BTN_DOWN)
                turbo = !turbo;
        };
        client.onSemanticAction = ^(yz_sem_action_t act, NSString *val) {
            (void)val;
            suisei_status_t st = [semDoc validateActionTarget:act.sem_id action:act.action expectedRev:act.expected_rev];
            if (st == SUISEI_OK && act.sem_id == canvasSemID) {
                turbo = !turbo;
                [semDoc upsertNodeWithParent:0ULL
                                        role:SUISEI_ROLE_CANVAS
                                  identifier:nil
                                       label:@"Aurora 3D Torus"
                                       value:(turbo ? @"speed=turbo" : @"speed=normal")
                                         key:@"aurora_canvas"
                                      states:SUISEI_ST_READY
                                     actions:SUISEI_ACT_PRESS | SUISEI_ACT_FOCUS
                                      bounds:(suisei_rect_t){0, 0, surfW, surfH}];
                [weakClient pushSemanticDiff:[semDoc commitRevision]];
            }
            yz_sem_result_t res = {
                .status = (int32_t)st,
                .window_id = act.window_id,
                .sem_id = act.sem_id,
                .current_rev = semDoc.rev,
            };
            [weakClient replySemanticResult:res];
        };

        printf("minato-client-shader: connected cid=%u win=%u surf=%u size=%ux%u\n",
               client.clientID, winID, surfID, surfInfo.width, surfInfo.height);
        fflush(stdout);

        float angle = 0.65f;
        uint64_t f = 0ULL;
        while (!gCliAStop && client.connected) {
            if (maxFrames > 0ULL && f >= maxFrames)
                break;
            @autoreleasepool {
                angle += turbo ? 0.085f : 0.035f;
                float aspect = (float)surfW / (float)(surfH > 0 ? surfH : 1);
                float proj[16], view[16], vp[16];
                m4_persp(proj, 0.80f, aspect, 0.1f, 50.0f);
                m4_trans(view, 0.0f, 0.0f, -4.2f);
                m4_mul(vp, proj, view);

                float rx[16], ry[16], rz[16], rot[16], tModel[16];
                m4_rot_x(rx, angle * 0.65f + 0.45f);
                m4_rot_y(ry, angle * 0.95f);
                m4_rot_z(rz, angle * 0.25f);
                m4_mul(rot, ry, rx);
                m4_mul(tModel, rz, rot);

                ShaderUni uTorus;
                m4_mul(uTorus.mvp, vp, tModel);
                memcpy(uTorus.model, tModel, sizeof(tModel));
                uTorus.lightDir[0] = 0.55f; uTorus.lightDir[1] = 0.78f; uTorus.lightDir[2] = 0.65f; uTorus.lightDir[3] = 0.0f;
                uTorus.eyePos[0] = 0.0f; uTorus.eyePos[1] = 0.0f; uTorus.eyePos[2] = 4.2f; uTorus.eyePos[3] = 1.0f;

                float crx[16], cry[16], cModel[16];
                m4_rot_x(crx, -angle * 1.25f + 0.5f);
                m4_rot_y(cry, angle * 1.55f + 0.3f);
                m4_mul(cModel, cry, crx);

                ShaderUni uCube;
                m4_mul(uCube.mvp, vp, cModel);
                memcpy(uCube.model, cModel, sizeof(cModel));
                memcpy(uCube.lightDir, uTorus.lightDir, sizeof(uCube.lightDir));
                memcpy(uCube.eyePos, uTorus.eyePos, sizeof(uCube.eyePos));

                MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
                rpd.colorAttachments[0].texture = colorTex;
                rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
                rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
                rpd.colorAttachments[0].clearColor = MTLClearColorMake(0.03, 0.05, 0.11, 1.0);
                rpd.depthAttachment.texture = depthTex;
                rpd.depthAttachment.loadAction = MTLLoadActionClear;
                rpd.depthAttachment.storeAction = MTLStoreActionDontCare;
                rpd.depthAttachment.clearDepth = 1.0;

                id<MTLCommandBuffer> cb = [queue commandBuffer];
                id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
                MTLViewport vpt = { 0.0, 0.0, (double)surfW, (double)surfH, 0.0, 1.0 };
                [enc setViewport:vpt];

                float tp[4] = { angle, turbo ? 1.0f : 0.0f, 0.0f, 0.0f };
                [enc setRenderPipelineState:bgPSO];
                [enc setDepthStencilState:bgDSS];
                [enc setCullMode:MTLCullModeNone];
                [enc setFragmentBytes:tp length:sizeof(tp) atIndex:0];
                [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];

                [enc setRenderPipelineState:meshPSO];
                [enc setDepthStencilState:meshDSS];
                [enc setFrontFacingWinding:MTLWindingCounterClockwise];
                [enc setCullMode:MTLCullModeBack];

                [enc setVertexBuffer:torusVB offset:0 atIndex:0];
                [enc setVertexBytes:&uTorus length:sizeof(uTorus) atIndex:1];
                [enc setFragmentBytes:&uTorus length:sizeof(uTorus) atIndex:1];
                [enc drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:tIC indexType:MTLIndexTypeUInt16
                               indexBuffer:torusIB indexBufferOffset:0];

                [enc setVertexBuffer:cubeVB offset:0 atIndex:0];
                [enc setVertexBytes:&uCube length:sizeof(uCube) atIndex:1];
                [enc setFragmentBytes:&uCube length:sizeof(uCube) atIndex:1];
                [enc drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:cIC indexType:MTLIndexTypeUInt16
                               indexBuffer:cubeIB indexBufferOffset:0];

                [enc endEncoding];
                [cb commit];
                [cb waitUntilCompleted];

                [client commitSurface:surfID];
                [client pollEventsTimeoutMs:12];
                f++;
            }
        }

        printf("minato-client-shader: stopped frames=%llu\n", (unsigned long long)f);
        fflush(stdout);
        [client disconnect];
        if (ioSurf)
            KidoIOSurfaceRelease(ioSurf);
#if !__has_feature(objc_arc)
        [semDoc release];
        [client release];
        [queue release];
        [cubeIB release]; [cubeVB release];
        [torusIB release]; [torusVB release];
        [meshDSS release]; [bgDSS release];
        [meshPSO release]; [bgPSO release];
        [meshDesc release]; [bgDesc release];
        [meshDs release]; [bgDs release];
        [meshFS release]; [meshVS release];
        [bgFS release]; [bgVS release];
        [lib release];
        [depthTex release]; [colorTex release];
        [dev release];
#endif
    }
    return 0;
}
