/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "MinatoRenderer.h"
#include "../Frameworks/Yozora/yozora_shm_surface.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#if __has_feature(objc_arc)
#define MNR_RETAIN(x) (x)
#define MNR_RELEASE(x) ((void)(x))
#define MNR_SUPER_DEALLOC() do {} while (0)
#else
#define MNR_RETAIN(x) [(x) retain]
#define MNR_RELEASE(x) [(x) release]
#define MNR_SUPER_DEALLOC() [super dealloc]
#endif

@interface NSObject (KidoIOSurfaceInputMetalSPI)
- (BOOL)kidoSupportsDisplay;
- (BOOL)kidoSupportsIOSurface;
- (BOOL)kidoSupportsInput;
- (BOOL)kidoExportTexture:(id)texture outInfo:(struct kmtl_iosurface_info *)outInfo;
- (id)kidoImportIOSurfaceToken:(const uint8_t *)token
                         usage:(MTLTextureUsage)usage
                       outInfo:(struct kmtl_iosurface_info *)outInfo NS_RETURNS_RETAINED;
- (BOOL)kidoPollInputEvents:(kmtl_input_event_t *)outEvents
                   maxCount:(uint32_t)maxCount
                    outResp:(kmtl_input_poll_resp_t *)outResp;
@end

enum {
    kMnrMaxInBatch       = 64u,
    kMnrShadowPadPx      = 56,
    kMnrCornerRadPx      = 20,
    kMnrMaxDimPx         = 16384u,
    kMnrShmMaxEntries    = 64u,
    kMnrShmMaxPerPeer    = 16u,
    kMnrShmMaxTotalBytes = 256u * 1024u * 1024u,
};

typedef struct {
    float screenSize[2];
    float timeSec;
    float menubarH;
    float scaleFactor;
    float winCount;
    float pad[2];
} MinatoBgUniforms;

typedef struct {
    float screenSize[2];
    float shadowPad;
    float cornerRadius;
    float winRect[4];    /* x, y, w, h in logical pixels */
    float params[4];     /* titleH, focused, closable, drawTrafficOverlay */
    float accent[4];     /* r, g, b, a */
} MinatoChromeUniforms;

typedef struct {
    float screenSize[2];
    float cornerRadius;
    float hasTexture;
    float contentRect[4]; /* x, y, w, h in logical pixels */
    float clipRect[4];    /* parent window clip rect x, y, w, h */
    float clipFlags[4];   /* clipTop, isPremul, pad, pad */
} MinatoQuadUniforms;

typedef struct {
    float screenSize[2];
    float cursorPos[2];
    float dragging;
    float pad[3];
} MinatoCursorUniforms;

typedef struct {
    float screenSize[2];
    float cornerRadius;
    float pad;
    float rect[4];
    float color[4];
} MinatoBoxUniforms;

static uint64_t mnr_uptime_ns(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_UPTIME_RAW, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static NSString *const kMinatoShadersMSL =
    @"#include <metal_stdlib>\n"
     "using namespace metal;\n"
     "\n"
     "struct BgU {\n"
     "  float2 screenSize;\n"
     "  float timeSec;\n"
     "  float menubarH;\n"
     "  float scaleFactor;\n"
     "  float winCount;\n"
     "  float2 pad;\n"
     "};\n"
     "struct BgOut {\n"
     "  float4 pos [[position]];\n"
     "  float2 px;\n"
     "};\n"
     "vertex BgOut bg_vs(uint vid [[vertex_id]], constant BgU &u [[buffer(0)]]) {\n"
     "  float2 clip[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };\n"
     "  BgOut o;\n"
     "  o.pos = float4(clip[vid], 0.0, 1.0);\n"
     "  float2 uv = float2(clip[vid].x * 0.5 + 0.5, 0.5 - clip[vid].y * 0.5);\n"
     "  o.px = uv * u.screenSize;\n"
     "  return o;\n"
     "}\n"
     "fragment float4 bg_fs(BgOut in [[stage_in]], constant BgU &u [[buffer(0)]]) {\n"
     "  float2 uv = in.px / max(u.screenSize, float2(1.0));\n"
     "  /* Understated macOS 26 Tahoe dark studio backdrop (no dot-grid or neon orbs). */\n"
     "  float3 topCol = float3(0.082, 0.088, 0.106);\n"
     "  float3 midCol = float3(0.102, 0.110, 0.136);\n"
     "  float3 botCol = float3(0.062, 0.066, 0.082);\n"
     "  float3 col = mix(topCol, midCol, smoothstep(0.0, 0.50, uv.y));\n"
     "  col = mix(col, botCol, smoothstep(0.50, 1.0, uv.y));\n"
     "  float2 c1 = (uv - float2(0.30, 0.34)) * float2(1.25, 1.0);\n"
     "  col += float3(0.022, 0.028, 0.044) * exp(-dot(c1, c1) * 4.5);\n"
     "  float2 c2 = (uv - float2(0.75, 0.65)) * float2(1.30, 1.0);\n"
     "  col += float3(0.024, 0.020, 0.036) * exp(-dot(c2, c2) * 5.0);\n"
     "  /* Subtle translucent dark top menubar. */\n"
     "  if (in.px.y < u.menubarH) {\n"
     "    float3 bar = float3(0.095, 0.098, 0.110);\n"
     "    col = mix(col, bar, 0.72);\n"
     "    if (in.px.y >= u.menubarH - 0.75) {\n"
     "      col = mix(col, float3(1.0, 1.0, 1.0), 0.08);\n"
     "    }\n"
     "  }\n"
     "  return float4(col, 1.0);\n"
     "}\n"
     "\n"
     "float sdRoundedBox(float2 p, float2 b, float r) {\n"
     "  float2 q = abs(p) - b + float2(r);\n"
     "  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;\n"
     "}\n"
     "\n"
     "struct ChromeU {\n"
     "  float2 screenSize;\n"
     "  float shadowPad;\n"
     "  float cornerRadius;\n"
     "  float4 winRect;\n"
     "  float4 params;\n"
     "  float4 accent;\n"
     "};\n"
     "struct ChromeOut {\n"
     "  float4 pos [[position]];\n"
     "  float2 localPx;\n"
     "};\n"
     "vertex ChromeOut chrome_vs(uint vid [[vertex_id]], constant ChromeU &u [[buffer(0)]]) {\n"
     "  float2 corners[6] = {\n"
     "    float2(0.0, 0.0), float2(1.0, 0.0), float2(1.0, 1.0),\n"
     "    float2(0.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)\n"
     "  };\n"
     "  float pad = u.shadowPad;\n"
     "  float2 qMin = u.winRect.xy - float2(pad);\n"
     "  float2 qSize = u.winRect.zw + float2(pad * 2.0);\n"
     "  float2 px = qMin + corners[vid] * qSize;\n"
     "  float2 ndc = float2((px.x / u.screenSize.x) * 2.0 - 1.0,\n"
     "                      1.0 - (px.y / u.screenSize.y) * 2.0);\n"
     "  ChromeOut o;\n"
     "  o.pos = float4(ndc, 0.0, 1.0);\n"
     "  o.localPx = px - u.winRect.xy;\n"
     "  return o;\n"
     "}\n"
     "fragment float4 chrome_fs(ChromeOut in [[stage_in]], constant ChromeU &u [[buffer(0)]]) {\n"
     "  float2 halfSz = u.winRect.zw * 0.5;\n"
     "  float2 p = in.localPx - halfSz;\n"
     "  float d = sdRoundedBox(p, halfSz, u.cornerRadius);\n"
     "  float focused = u.params.y;\n"
     "  float titleH = u.params.x;\n"
     "  if (d > 0.0) {\n"
     "    /* Deep realistic macOS 26 multi-layer ambient + contact window shadow. */\n"
     "    float2 sp1 = p - float2(0.0, focused > 0.5 ? 16.0 : 9.0);\n"
     "    float sd1 = sdRoundedBox(sp1, halfSz, u.cornerRadius);\n"
     "    float shWide = exp(-max(sd1, 0.0) / (focused > 0.5 ? 24.0 : 14.0)) * (focused > 0.5 ? 0.48 : 0.24);\n"
     "    float2 sp2 = p - float2(0.0, 3.0);\n"
     "    float sd2 = sdRoundedBox(sp2, halfSz, u.cornerRadius);\n"
     "    float shTight = exp(-max(sd2, 0.0) / 6.5) * (focused > 0.5 ? 0.30 : 0.16);\n"
     "    float shAlpha = clamp(shWide + shTight, 0.0, 0.72);\n"
     "    return float4(0.0, 0.0, 0.0, shAlpha);\n"
     "  }\n"
     "  float3 bodyCol = float3(0.110, 0.110, 0.118);\n"
     "  float3 col = bodyCol;\n"
     "  if (titleH > 0.5 && in.localPx.y < titleH) {\n"
     "    float t = clamp(in.localPx.y / titleH, 0.0, 1.0);\n"
     "    float3 barTop = focused > 0.5 ? float3(0.155, 0.155, 0.165) : float3(0.125, 0.125, 0.133);\n"
     "    float3 barBot = focused > 0.5 ? float3(0.130, 0.130, 0.138) : float3(0.115, 0.115, 0.122);\n"
     "    col = mix(barTop, barBot, t);\n"
     "    if (in.localPx.y >= titleH - 0.8) {\n"
     "      col = mix(col, float3(1.0, 1.0, 1.0), 0.07);\n"
     "    }\n"
     "    float cy = titleH * 0.5;\n"
     "    float dRed = length(in.localPx - float2(20.0, cy));\n"
     "    float dYel = length(in.localPx - float2(40.0, cy));\n"
     "    float dGrn = length(in.localPx - float2(60.0, cy));\n"
     "    float3 muted = float3(0.28, 0.28, 0.30);\n"
     "    float3 cRed = focused > 0.5 ? float3(1.0, 0.373, 0.341) : muted;\n"
     "    float3 cYel = focused > 0.5 ? float3(0.996, 0.737, 0.180) : muted;\n"
     "    float3 cGrn = focused > 0.5 ? float3(0.157, 0.784, 0.251) : muted;\n"
     "    col = mix(col, cRed, smoothstep(6.2, 5.4, dRed));\n"
     "    col = mix(col, cYel, smoothstep(6.2, 5.4, dYel));\n"
     "    col = mix(col, cGrn, smoothstep(6.2, 5.4, dGrn));\n"
     "  }\n"
     "  float edgeAlpha = smoothstep(0.5, -0.5, d);\n"
     "  return float4(col, edgeAlpha);\n"
     "}\n"
     "\n"
     "/* Post-content macOS 26 Tahoe overlay: floating traffic lights + 1px glass inner rim. */\n"
     "fragment float4 overlay_fs(ChromeOut in [[stage_in]], constant ChromeU &u [[buffer(0)]]) {\n"
     "  float2 halfSz = u.winRect.zw * 0.5;\n"
     "  float2 p = in.localPx - halfSz;\n"
     "  float d = sdRoundedBox(p, halfSz, u.cornerRadius);\n"
     "  if (d > 0.6) discard_fragment();\n"
     "  float focused = u.params.y;\n"
     "  float drawTraffic = u.params.w;\n"
     "  float4 outCol = float4(0.0, 0.0, 0.0, 0.0);\n"
     "  /* Subtle 1px translucent glass inner highlight rim (stronger on top curve). */\n"
     "  float innerRim = smoothstep(-1.4, -0.55, d) * smoothstep(0.45, -0.25, d);\n"
     "  if (innerRim > 0.001) {\n"
     "    float topBoost = smoothstep(40.0, 0.0, in.localPx.y);\n"
     "    float rimAlpha = innerRim * (focused > 0.5 ? (0.11 + 0.08 * topBoost) : 0.07);\n"
     "    outCol = float4(1.0, 1.0, 1.0, rimAlpha);\n"
     "  }\n"
     "  /* Crisp macOS 26 traffic lights floating inside full-content top-left header. */\n"
     "  if (drawTraffic > 0.5 && in.localPx.x < 92.0 && in.localPx.y < 54.0) {\n"
     "    float cy = 28.0;\n"
     "    float3 muted = float3(0.30, 0.30, 0.33);\n"
     "    float3 cRed = focused > 0.5 ? float3(1.0, 0.373, 0.341) : muted;\n"
     "    float3 cYel = focused > 0.5 ? float3(0.996, 0.737, 0.180) : muted;\n"
     "    float3 cGrn = focused > 0.5 ? float3(0.157, 0.784, 0.251) : muted;\n"
     "    float2 centers[3] = { float2(24.0, cy), float2(44.0, cy), float2(64.0, cy) };\n"
     "    float3 cols[3] = { cRed, cYel, cGrn };\n"
     "    for (int i = 0; i < 3; i++) {\n"
     "      float dist = length(in.localPx - centers[i]);\n"
     "      float m = smoothstep(6.3, 5.5, dist);\n"
     "      if (m > 0.001) {\n"
     "        float spec = smoothstep(5.8, 4.4, dist) * smoothstep(4.2, 5.5, dist) * 0.14;\n"
     "        float3 dc = cols[i] + float3(spec);\n"
     "        outCol = float4(mix(outCol.rgb, dc, m), max(outCol.a, m));\n"
     "      }\n"
     "    }\n"
     "  }\n"
     "  if (outCol.a <= 0.001) discard_fragment();\n"
     "  return outCol;\n"
     "}\n"
     "\n"
     "struct QuadU {\n"
     "  float2 screenSize;\n"
     "  float cornerRadius;\n"
     "  float hasTexture;\n"
     "  float4 contentRect;\n"
     "  float4 clipRect;\n"
     "  float4 clipFlags;\n"
     "};\n"
     "struct QuadOut {\n"
     "  float4 pos [[position]];\n"
     "  float2 uv;\n"
     "  float2 screenPx;\n"
     "};\n"
     "vertex QuadOut quad_vs(uint vid [[vertex_id]], constant QuadU &u [[buffer(0)]]) {\n"
     "  float2 corners[6] = {\n"
     "    float2(0.0, 0.0), float2(1.0, 0.0), float2(1.0, 1.0),\n"
     "    float2(0.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)\n"
     "  };\n"
     "  float2 uv = corners[vid];\n"
     "  float2 px = u.contentRect.xy + uv * u.contentRect.zw;\n"
     "  float2 ndc = float2((px.x / u.screenSize.x) * 2.0 - 1.0,\n"
     "                      1.0 - (px.y / u.screenSize.y) * 2.0);\n"
     "  QuadOut o;\n"
     "  o.pos = float4(ndc, 0.0, 1.0);\n"
     "  o.uv = uv;\n"
     "  o.screenPx = px;\n"
     "  return o;\n"
     "}\n"
     "fragment float4 quad_fs(QuadOut in [[stage_in]],\n"
     "                        constant QuadU &u [[buffer(0)]],\n"
     "                        texture2d<float> tex [[texture(0)]],\n"
     "                        sampler samp [[sampler(0)]]) {\n"
     "  float4 sampleCol = (u.hasTexture > 0.5)\n"
     "      ? tex.sample(samp, in.uv)\n"
     "      : float4(0.11, 0.11, 0.12, 1.0);\n"
     "  float clipMask = 1.0;\n"
     "  float r = max(u.cornerRadius, 0.0);\n"
     "  float2 csz = u.clipRect.zw;\n"
     "  if (csz.x > 0.0 && csz.y > 0.0) {\n"
     "    float2 lp = in.screenPx - u.clipRect.xy;\n"
     "    if (lp.x < 0.0 || lp.y < 0.0 || lp.x > csz.x || lp.y > csz.y) {\n"
     "      clipMask = 0.0;\n"
     "    } else if (r > 0.5 && csz.x > 1.0 && csz.y > 1.0) {\n"
     "      if (u.clipFlags.x > 0.5) {\n"
     "        /* Clip all 4 corners to parent Tahoe rounded window card. */\n"
     "        float d = sdRoundedBox(lp - csz * 0.5, csz * 0.5, r);\n"
     "        clipMask = smoothstep(0.5, -0.5, d);\n"
     "      } else {\n"
     "        /* Standard titled window: clip bottom two corners only. */\n"
     "        if (lp.y > csz.y - r) {\n"
     "          float2 cL = float2(r, csz.y - r);\n"
     "          float2 cR = float2(csz.x - r, csz.y - r);\n"
     "          if (lp.x < r) {\n"
     "            clipMask = smoothstep(r + 0.5, r - 0.5, length(lp - cL));\n"
     "          } else if (lp.x > csz.x - r) {\n"
     "            clipMask = smoothstep(r + 0.5, r - 0.5, length(lp - cR));\n"
     "          }\n"
     "        }\n"
     "      }\n"
     "    }\n"
     "  }\n"
     "  if (u.clipFlags.y > 0.5) {\n"
     "    return sampleCol * clipMask;\n"
     "  }\n"
     "  return float4(sampleCol.rgb, sampleCol.a * clipMask);\n"
     "}\n"
     "\n"
     "struct CursorU {\n"
     "  float2 screenSize;\n"
     "  float2 cursorPos;\n"
     "  float dragging;\n"
     "  float3 pad;\n"
     "};\n"
     "struct CursorOut {\n"
     "  float4 pos [[position]];\n"
     "  float2 localPx;\n"
     "};\n"
     "vertex CursorOut cursor_vs(uint vid [[vertex_id]], constant CursorU &u [[buffer(0)]]) {\n"
     "  float2 corners[6] = {\n"
     "    float2(0.0, 0.0), float2(1.0, 0.0), float2(1.0, 1.0),\n"
     "    float2(0.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)\n"
     "  };\n"
     "  float2 px = u.cursorPos + corners[vid] * float2(20.0, 24.0);\n"
     "  float2 ndc = float2((px.x / u.screenSize.x) * 2.0 - 1.0,\n"
     "                      1.0 - (px.y / u.screenSize.y) * 2.0);\n"
     "  CursorOut o;\n"
     "  o.pos = float4(ndc, 0.0, 1.0);\n"
     "  o.localPx = corners[vid] * float2(20.0, 24.0);\n"
     "  return o;\n"
     "}\n"
     "fragment float4 cursor_fs(CursorOut in [[stage_in]], constant CursorU &u [[buffer(0)]]) {\n"
     "  float2 p = in.localPx;\n"
     "  /* Crisp triangular pointer silhouette. */\n"
     "  bool inArrow = (p.x >= 1.0 && p.y >= 1.0 && p.y <= 18.0 && p.x <= p.y * 0.78 && (p.y <= 13.5 || p.x <= 6.5));\n"
     "  bool inCore  = (p.x >= 2.2 && p.y >= 3.2 && p.y <= 16.4 && p.x <= p.y * 0.68 && (p.y <= 12.2 || p.x <= 5.2));\n"
     "  if (!inArrow) discard_fragment();\n"
     "  float3 fillCol = u.dragging > 0.5 ? float3(0.38, 0.72, 1.0) : float3(0.98, 0.99, 1.0);\n"
     "  return inCore ? float4(fillCol, 1.0) : float4(0.05, 0.06, 0.09, 0.95);\n"
     "}\n"
     "\n"
     "struct BoxU {\n"
     "  float2 screenSize;\n"
     "  float cornerRadius;\n"
     "  float pad;\n"
     "  float4 rect;\n"
     "  float4 color;\n"
     "};\n"
     "struct BoxOut {\n"
     "  float4 pos [[position]];\n"
     "  float2 localPx;\n"
     "};\n"
     "vertex BoxOut box_vs(uint vid [[vertex_id]], constant BoxU &u [[buffer(0)]]) {\n"
     "  float2 corners[6] = {\n"
     "    float2(0.0, 0.0), float2(1.0, 0.0), float2(1.0, 1.0),\n"
     "    float2(0.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)\n"
     "  };\n"
     "  float2 px = u.rect.xy + corners[vid] * u.rect.zw;\n"
     "  float2 ndc = float2((px.x / u.screenSize.x) * 2.0 - 1.0,\n"
     "                      1.0 - (px.y / u.screenSize.y) * 2.0);\n"
     "  BoxOut o;\n"
     "  o.pos = float4(ndc, 0.0, 1.0);\n"
     "  o.localPx = corners[vid] * u.rect.zw;\n"
     "  return o;\n"
     "}\n"
     "fragment float4 box_fs(BoxOut in [[stage_in]], constant BoxU &u [[buffer(0)]]) {\n"
     "  float2 hs = u.rect.zw * 0.5;\n"
     "  float d = sdRoundedBox(in.localPx - hs, hs, u.cornerRadius);\n"
     "  float a = smoothstep(0.6, -0.6, d) * u.color.a;\n"
     "  if (a <= 0.001) discard_fragment();\n"
     "  return float4(u.color.rgb, a);\n"
     "}\n";

/* --- Minimal self-contained uncompressed RGBA PNG encoder (zero external libs) --- */

static uint32_t mnr_crc32(const uint8_t *data, size_t len)
{
    uint32_t crc = 0xFFFFFFFFu;
    for (size_t i = 0; i < len; i++) {
        crc ^= (uint32_t)data[i];
        for (int b = 0; b < 8; b++)
            crc = (crc >> 1) ^ (0xEDB88320u & (uint32_t)(-(int32_t)(crc & 1u)));
    }
    return crc ^ 0xFFFFFFFFu;
}

static uint32_t mnr_adler32(const uint8_t *data, size_t len)
{
    uint32_t a = 1u, b = 0u;
    for (size_t i = 0; i < len; i++) {
        a = (a + data[i]) % 65521u;
        b = (b + a) % 65521u;
    }
    return (b << 16) | a;
}

static void mnr_put_be32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)((v >> 24) & 0xFFu);
    p[1] = (uint8_t)((v >> 16) & 0xFFu);
    p[2] = (uint8_t)((v >> 8) & 0xFFu);
    p[3] = (uint8_t)(v & 0xFFu);
}

static void mnr_png_chunk(NSMutableData *out, const char type[4], const uint8_t *data, uint32_t len)
{
    uint8_t hdr[8];
    mnr_put_be32(hdr, len);
    memcpy(hdr + 4, type, 4);
    [out appendBytes:hdr length:8];
    if (len > 0 && data)
        [out appendBytes:data length:len];
    NSMutableData *crcBuf = [NSMutableData dataWithCapacity:4 + len];
    [crcBuf appendBytes:type length:4];
    if (len > 0 && data)
        [crcBuf appendBytes:data length:len];
    uint8_t crcBytes[4];
    mnr_put_be32(crcBytes, mnr_crc32((const uint8_t *)crcBuf.bytes, crcBuf.length));
    [out appendBytes:crcBytes length:4];
}

static BOOL mnr_write_all_fd(int fd, const uint8_t *buf, size_t len)
{
    size_t done = 0u;
    while (done < len) {
        ssize_t nw = write(fd, buf + done, len - done);
        if (nw < 0) {
            if (errno == EINTR)
                continue;
            return NO;
        }
        if (nw == 0)
            return NO;
        done += (size_t)nw;
    }
    return YES;
}

static BOOL mnr_write_bgra_png(const char *path, const uint8_t *bgra, uint32_t w, uint32_t h, uint32_t bpr)
{
    if (!path || !path[0] || !bgra || w == 0u || h == 0u ||
        w > kMnrMaxDimPx || h > kMnrMaxDimPx ||
        (uint64_t)bpr < (uint64_t)w * 4ULL) {
        return NO;
    }
    struct stat targetSt;
    if (lstat(path, &targetSt) == 0 && S_ISLNK(targetSt.st_mode))
        return NO;

    uint64_t rowBytes64 = 1ULL + (uint64_t)w * 4ULL;
    uint64_t rawLen64 = rowBytes64 * (uint64_t)h;
    if (rawLen64 > (uint64_t)(256u * 1024u * 1024u))
        return NO;
    size_t rowBytes = (size_t)rowBytes64;
    size_t rawLen = (size_t)rawLen64;
    uint8_t *raw = (uint8_t *)malloc(rawLen);
    if (!raw)
        return NO;
    for (uint32_t y = 0; y < h; y++) {
        uint8_t *dst = raw + (size_t)y * rowBytes;
        const uint8_t *src = bgra + (size_t)y * (size_t)bpr;
        dst[0] = 0u; /* Filter None */
        for (uint32_t x = 0; x < w; x++) {
            dst[1u + (size_t)x * 4u + 0u] = src[(size_t)x * 4u + 2u]; /* R */
            dst[1u + (size_t)x * 4u + 1u] = src[(size_t)x * 4u + 1u]; /* G */
            dst[1u + (size_t)x * 4u + 2u] = src[(size_t)x * 4u + 0u]; /* B */
            dst[1u + (size_t)x * 4u + 3u] = 255u;                     /* A */
        }
    }

    /* Zlib stored blocks (65535B max per block). */
    NSMutableData *zbuf = [NSMutableData dataWithCapacity:rawLen + (rawLen / 65535u + 2u) * 5u + 6u];
    uint8_t zhdr[2] = { 0x78u, 0x01u };
    [zbuf appendBytes:zhdr length:2];
    size_t pos = 0;
    while (pos < rawLen) {
        size_t chunk = rawLen - pos;
        if (chunk > 65535u) chunk = 65535u;
        uint8_t bfinal = (pos + chunk >= rawLen) ? 1u : 0u;
        uint16_t clen = (uint16_t)chunk;
        uint16_t nlen = (uint16_t)(~clen);
        uint8_t bhdr[5] = {
            bfinal,
            (uint8_t)(clen & 0xFFu), (uint8_t)(clen >> 8),
            (uint8_t)(nlen & 0xFFu), (uint8_t)(nlen >> 8)
        };
        [zbuf appendBytes:bhdr length:5];
        [zbuf appendBytes:raw + pos length:chunk];
        pos += chunk;
    }
    uint8_t adlerBytes[4];
    mnr_put_be32(adlerBytes, mnr_adler32(raw, rawLen));
    [zbuf appendBytes:adlerBytes length:4];
    free(raw);

    NSMutableData *png = [NSMutableData dataWithCapacity:zbuf.length + 128u];
    static const uint8_t kSig[8] = { 137, 80, 78, 71, 13, 10, 26, 10 };
    [png appendBytes:kSig length:8];

    uint8_t ihdr[13];
    mnr_put_be32(ihdr + 0, w);
    mnr_put_be32(ihdr + 4, h);
    ihdr[8] = 8u;  /* bit depth */
    ihdr[9] = 6u;  /* RGBA */
    ihdr[10] = 0u;
    ihdr[11] = 0u;
    ihdr[12] = 0u;
    mnr_png_chunk(png, "IHDR", ihdr, 13u);
    mnr_png_chunk(png, "IDAT", (const uint8_t *)zbuf.bytes, (uint32_t)zbuf.length);
    mnr_png_chunk(png, "IEND", NULL, 0u);

    static _Atomic uint64_t gPngNonce = 0ULL;
    char tmpPath[1024];
    int fd = -1;
    for (int attempt = 0; attempt < 4; attempt++) {
        uint64_t seq = atomic_fetch_add_explicit(&gPngNonce, 1ULL, memory_order_relaxed) + 1ULL;
        int n = snprintf(tmpPath, sizeof(tmpPath), "%s.tmp.%ld.%llu",
                         path, (long)getpid(), (unsigned long long)seq);
        if (n <= 0 || (size_t)n >= sizeof(tmpPath))
            return NO;
        fd = open(tmpPath, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd >= 0)
            break;
        if (errno != EEXIST)
            break;
    }
    if (fd < 0)
        return NO;

    BOOL wrote = mnr_write_all_fd(fd, (const uint8_t *)png.bytes, png.length);
    if (close(fd) != 0)
        wrote = NO;
    if (!wrote) {
        unlink(tmpPath);
        return NO;
    }
    if (lstat(path, &targetSt) == 0 && S_ISLNK(targetSt.st_mode)) {
        unlink(tmpPath);
        return NO;
    }
    if (rename(tmpPath, path) != 0) {
        unlink(tmpPath);
        return NO;
    }
    return YES;
}

@interface MinatoShmSurfaceEntry : NSObject {
@public
    yz_shm_surf_reader_t _reader;
    id<MTLTexture> _texture;
    uint32_t _clientID;
    size_t _bufBytes;
}
@end

@implementation MinatoShmSurfaceEntry

- (instancetype)init
{
    self = [super init];
    if (self) {
        _reader.fd = -1;
    }
    return self;
}

- (void)dealloc
{
    yz_shm_reader_close(&_reader);
    MNR_RELEASE(_texture);
    MNR_SUPER_DEALLOC();
}

@end

@interface MinatoRenderer () {
    id<MTLDevice> _device;
    id<MTLCommandQueue> _queue;
    CAMetalLayer *_metalLayer;
    id<MTLTexture> _headlessTex;
    id<MTLRenderPipelineState> _bgPSO;
    id<MTLRenderPipelineState> _chromePSO;
    id<MTLRenderPipelineState> _overlayPSO;
    id<MTLRenderPipelineState> _quadPSO;
    id<MTLRenderPipelineState> _premulQuadPSO;
    id<MTLRenderPipelineState> _boxPSO;
    id<MTLRenderPipelineState> _cursorPSO;
    id<MTLSamplerState> _sampler;
    id<MTLTexture> _fallbackTex;
    NSMutableDictionary *_importCache; /* NSData(16B IOSurface token) -> id<MTLTexture> */
    NSMutableDictionary *_shmCache;    /* NSData(16B SHM token) -> MinatoShmSurfaceEntry */
    size_t _shmTotalBytes;
    id<MTLCommandBuffer> _lastCB;
    BOOL _headlessMode;
    uint32_t _physWidth;
    uint32_t _physHeight;
    uint64_t _startNs;
}
@end

@implementation MinatoRenderer

@synthesize device = _device;
@synthesize metalLayer = _metalLayer;
@synthesize headlessMode = _headlessMode;
@synthesize physWidth = _physWidth;
@synthesize physHeight = _physHeight;

- (id<MTLRenderPipelineState>)buildPSOFromLib:(id<MTLLibrary>)lib
                                           vs:(NSString *)vsName
                                           fs:(NSString *)fsName
                                        blend:(BOOL)blend
                                       premul:(BOOL)premul
                                        error:(NSError **)errorOut
{
    id<MTLFunction> vs = [lib newFunctionWithName:vsName];
    id<MTLFunction> fs = [lib newFunctionWithName:fsName];
    if (!vs || !fs) {
        MNR_RELEASE(vs);
        MNR_RELEASE(fs);
        return nil;
    }
    MTLRenderPipelineDescriptor *desc = [[MTLRenderPipelineDescriptor alloc] init];
    desc.vertexFunction = vs;
    desc.fragmentFunction = fs;
    desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    if (blend) {
        desc.colorAttachments[0].blendingEnabled = YES;
        desc.colorAttachments[0].sourceRGBBlendFactor = premul ? MTLBlendFactorOne : MTLBlendFactorSourceAlpha;
        desc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        desc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
        desc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
        desc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        desc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
    }
    id<MTLRenderPipelineState> pso = [_device newRenderPipelineStateWithDescriptor:desc error:errorOut];
    MNR_RELEASE(desc);
    MNR_RELEASE(vs);
    MNR_RELEASE(fs);
    return pso;
}

- (instancetype)initWithWidth:(uint32_t)physW
                       height:(uint32_t)physH
                        vsync:(BOOL)vsync
                     headless:(BOOL)headless
                        error:(NSError **)errorOut
{
    self = [super init];
    if (self) {
        _physWidth = physW > 0 ? physW : 1280u;
        _physHeight = physH > 0 ? physH : 720u;
        _headlessMode = headless;
        _startNs = mnr_uptime_ns();

        _device = MTLCreateSystemDefaultDevice();
        if (!_device) {
            if (errorOut)
                *errorOut = [NSError errorWithDomain:@"Minato" code:1 userInfo:@{NSLocalizedDescriptionKey: @"no Metal device"}];
            MNR_RELEASE(self);
            return nil;
        }
        _queue = [_device newCommandQueue];
        if (!_queue) {
            MNR_RELEASE(self);
            return nil;
        }

        BOOL hasKidoDisp = [(id)_device respondsToSelector:@selector(kidoSupportsDisplay)];
        if (!_headlessMode && hasKidoDisp && ![(id)_device kidoSupportsDisplay]) {
            _headlessMode = YES;
        }

        if (!_headlessMode) {
            _metalLayer = MNR_RETAIN([CAMetalLayer layer]);
            _metalLayer.device = _device;
            _metalLayer.pixelFormat = MTLPixelFormatBGRA8Unorm;
            _metalLayer.framebufferOnly = YES;
            _metalLayer.maximumDrawableCount = 3;
            _metalLayer.displaySyncEnabled = vsync;
            CGSize dsz = { (CGFloat)_physWidth, (CGFloat)_physHeight };
            _metalLayer.drawableSize = dsz;
        } else {
            MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                          width:_physWidth
                                                                                         height:_physHeight
                                                                                      mipmapped:NO];
            td.storageMode = MTLStorageModePrivate;
            td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
            _headlessTex = [_device newTextureWithDescriptor:td];
        }

        NSError *err = nil;
        id<MTLLibrary> lib = [_device newLibraryWithSource:kMinatoShadersMSL options:nil error:&err];
        if (!lib) {
            if (errorOut) *errorOut = err;
            MNR_RELEASE(self);
            return nil;
        }
        _bgPSO = [self buildPSOFromLib:lib vs:@"bg_vs" fs:@"bg_fs" blend:NO premul:NO error:&err];
        _chromePSO = [self buildPSOFromLib:lib vs:@"chrome_vs" fs:@"chrome_fs" blend:YES premul:NO error:&err];
        _overlayPSO = [self buildPSOFromLib:lib vs:@"chrome_vs" fs:@"overlay_fs" blend:YES premul:NO error:&err];
        _quadPSO = [self buildPSOFromLib:lib vs:@"quad_vs" fs:@"quad_fs" blend:YES premul:NO error:&err];
        _premulQuadPSO = [self buildPSOFromLib:lib vs:@"quad_vs" fs:@"quad_fs" blend:YES premul:YES error:&err];
        _boxPSO = [self buildPSOFromLib:lib vs:@"box_vs" fs:@"box_fs" blend:YES premul:NO error:&err];
        _cursorPSO = [self buildPSOFromLib:lib vs:@"cursor_vs" fs:@"cursor_fs" blend:YES premul:NO error:&err];
        MNR_RELEASE(lib);
        if (!_bgPSO || !_chromePSO || !_overlayPSO || !_quadPSO || !_premulQuadPSO || !_boxPSO || !_cursorPSO) {
            if (errorOut) *errorOut = err;
            MNR_RELEASE(self);
            return nil;
        }

        MTLSamplerDescriptor *sd = [[MTLSamplerDescriptor alloc] init];
        sd.minFilter = MTLSamplerMinMagFilterLinear;
        sd.magFilter = MTLSamplerMinMagFilterLinear;
        sd.sAddressMode = MTLSamplerAddressModeClampToEdge;
        sd.tAddressMode = MTLSamplerAddressModeClampToEdge;
        _sampler = [_device newSamplerStateWithDescriptor:sd];
        MNR_RELEASE(sd);

        MTLTextureDescriptor *ftd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                       width:4
                                                                                      height:4
                                                                                   mipmapped:NO];
        ftd.storageMode = MTLStorageModeShared;
        ftd.usage = MTLTextureUsageShaderRead;
        _fallbackTex = [_device newTextureWithDescriptor:ftd];
        uint32_t px[16];
        for (int i = 0; i < 16; i++) px[i] = 0xFF282018u;
        [_fallbackTex replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 withBytes:px bytesPerRow:16];
        _importCache = [[NSMutableDictionary alloc] init];
        _shmCache = [[NSMutableDictionary alloc] init];
    }
    return self;
}

- (void)dealloc
{
    [self waitIdle];
    MNR_RELEASE(_shmCache);
    MNR_RELEASE(_importCache);
    MNR_RELEASE(_lastCB);
    MNR_RELEASE(_fallbackTex);
    MNR_RELEASE(_sampler);
    MNR_RELEASE(_cursorPSO);
    MNR_RELEASE(_boxPSO);
    MNR_RELEASE(_premulQuadPSO);
    MNR_RELEASE(_quadPSO);
    MNR_RELEASE(_overlayPSO);
    MNR_RELEASE(_chromePSO);
    MNR_RELEASE(_bgPSO);
    MNR_RELEASE(_headlessTex);
    MNR_RELEASE(_metalLayer);
    MNR_RELEASE(_queue);
    MNR_RELEASE(_device);
    MNR_SUPER_DEALLOC();
}

- (void)waitIdle
{
    if (_lastCB) {
        [_lastCB waitUntilCompleted];
        MNR_RELEASE(_lastCB);
        _lastCB = nil;
    }
}

- (NSUInteger)pollInputIntoCompositor:(MinatoCompositor *)compositor
{
    if (!compositor)
        return 0;
    if (![(id)_device respondsToSelector:@selector(kidoSupportsInput)] ||
        ![(id)_device kidoSupportsInput]) {
        return 0;
    }
    kmtl_input_event_t evs[kMnrMaxInBatch];
    kmtl_input_poll_resp_t resp;
    memset(&resp, 0, sizeof(resp));
    if (![(id)_device kidoPollInputEvents:evs maxCount:kMnrMaxInBatch outResp:&resp])
        return 0;
    [compositor recordInputMetaTier:resp.caps.tier coalesced:resp.coalesced_count];
    for (uint32_t i = 0; i < resp.count; i++)
        [compositor processInputEvent:evs[i]];
    return resp.count;
}

- (void)removeShmEntryForKey:(NSData *)tokKey
{
    if (!tokKey)
        return;
    MinatoShmSurfaceEntry *entry = _shmCache[tokKey];
    if (!entry)
        return;
    if (_shmTotalBytes >= entry->_bufBytes)
        _shmTotalBytes -= entry->_bufBytes;
    else
        _shmTotalBytes = 0u;
    [_shmCache removeObjectForKey:tokKey];
}

- (void)invalidateSurfaceForWindow:(MinatoWindow *)window
{
    if (!window || !window.hasSurface)
        return;
    const uint8_t *tok = [window surfaceTokenBytes];
    if (!tok)
        return;
    NSData *tokKey = [NSData dataWithBytes:tok length:YZ_TOKEN_LEN];
    if (yz_token_is_shm(tok))
        [self removeShmEntryForKey:tokKey];
    else
        [_importCache removeObjectForKey:tokKey];
}

- (void)sweepStaleSurfaceCachesForWindows:(NSArray *)windows
                              subsurfaces:(NSArray *)subsurfaces
                              statusItems:(NSArray *)statusItems
{
    NSMutableSet *liveTokens = [NSMutableSet setWithCapacity:windows.count + subsurfaces.count + statusItems.count];
    for (MinatoWindow *w in windows) {
        if (w.hasSurface)
            [liveTokens addObject:[NSData dataWithBytes:[w surfaceTokenBytes] length:YZ_TOKEN_LEN]];
    }
    for (MinatoWindow *sub in subsurfaces) {
        if (sub.hasSurface)
            [liveTokens addObject:[NSData dataWithBytes:[sub surfaceTokenBytes] length:YZ_TOKEN_LEN]];
    }
    for (MinatoWindow *si in statusItems) {
        if (si.hasSurface)
            [liveTokens addObject:[NSData dataWithBytes:[si surfaceTokenBytes] length:YZ_TOKEN_LEN]];
    }
    if (_shmCache.count > 0u) {
        NSArray *keys = [_shmCache allKeys];
        for (NSData *k in keys) {
            if (![liveTokens containsObject:k])
                [self removeShmEntryForKey:k];
        }
    }
    if (_importCache.count > 0u) {
        NSArray *keys = [_importCache allKeys];
        for (NSData *k in keys) {
            if (![liveTokens containsObject:k])
                [_importCache removeObjectForKey:k];
        }
    }
}

- (void)syncImportedTexturesForWindows:(NSArray *)windows
{
    BOOL hasIOSurf = [(id)_device respondsToSelector:@selector(kidoSupportsIOSurface)] &&
                     [(id)_device kidoSupportsIOSurface];

    for (MinatoWindow *w in windows) {
        if (!w.hasSurface)
            continue;
        const uint8_t *tok = [w surfaceTokenBytes];
        if (yz_token_is_shm(tok)) {
            NSData *tokKey = [NSData dataWithBytes:tok length:YZ_TOKEN_LEN];
            MinatoShmSurfaceEntry *entry = _shmCache[tokKey];
            if (!entry) {
                NSUInteger peerCount = 0u;
                for (NSData *k in _shmCache) {
                    MinatoShmSurfaceEntry *existing = _shmCache[k];
                    if (existing && existing->_clientID == w.clientID)
                        peerCount++;
                }
                if (_shmCache.count < kMnrShmMaxEntries && peerCount < kMnrShmMaxPerPeer) {
                    MinatoShmSurfaceEntry *ne = [[MinatoShmSurfaceEntry alloc] init];
                    if (yz_shm_reader_open(&ne->_reader, tok, w.peerEUID)) {
                        size_t needBytes = ne->_reader.buf_size;
                        if (needBytes <= (size_t)kMnrShmMaxTotalBytes &&
                            _shmTotalBytes <= (size_t)kMnrShmMaxTotalBytes - needBytes) {
                            ne->_clientID = w.clientID;
                            ne->_bufBytes = needBytes;
                            _shmTotalBytes += needBytes;
                            _shmCache[tokKey] = ne;
                            entry = ne;
                        } else {
                            yz_shm_reader_close(&ne->_reader);
                        }
                    }
                    MNR_RELEASE(ne);
                }
            }
            if (entry) {
                uint64_t curSeq = 0ULL;
                bool updated = false;
                if (yz_shm_reader_sync(&entry->_reader, &curSeq, &updated)) {
                    if (!entry->_texture) {
                        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                                      width:entry->_reader.width
                                                                                                     height:entry->_reader.height
                                                                                                  mipmapped:NO];
                        td.storageMode = MTLStorageModeShared;
                        td.usage = MTLTextureUsageShaderRead;
                        entry->_texture = [_device newTextureWithDescriptor:td];
                        updated = true;
                    }
                    if (entry->_texture && updated && entry->_reader.buf) {
                        [entry->_texture replaceRegion:MTLRegionMake2D(0, 0, entry->_reader.width, entry->_reader.height)
                                           mipmapLevel:0
                                             withBytes:entry->_reader.buf
                                           bytesPerRow:entry->_reader.bytes_per_row];
                    }
                }
                if (entry->_texture) {
                    w.importedTexture = entry->_texture;
                    w.importedTokenVersion = w.tokenVersion;
                }
            }
            continue;
        }
        if (!hasIOSurf)
            continue;
        if (w.importedTexture && w.importedTokenVersion == w.tokenVersion)
            continue;
        NSData *tokKey = [NSData dataWithBytes:tok length:YZ_TOKEN_LEN];
        id cachedTex = _importCache[tokKey];
        if (cachedTex) {
            w.importedTexture = cachedTex;
            w.importedTokenVersion = w.tokenVersion;
            continue;
        }
        struct kmtl_iosurface_info info;
        memset(&info, 0, sizeof(info));
        id tex = [(id)_device kidoImportIOSurfaceToken:tok
                                                 usage:MTLTextureUsageShaderRead
                                               outInfo:&info];
        if (tex) {
            if (_importCache.count >= 32u)
                [_importCache removeAllObjects];
            _importCache[tokKey] = tex;
            w.importedTexture = tex;
            w.importedTokenVersion = w.tokenVersion;
            MNR_RELEASE(tex);
        }
    }
}

- (BOOL)renderFrameWithCompositor:(MinatoCompositor *)compositor
                  outPresentNsOut:(uint64_t *)outPresentNs
{
    @autoreleasepool {
        id<CAMetalDrawable> drawable = nil;
        id<MTLTexture> targetTex = nil;

        if (_headlessMode) {
            targetTex = _headlessTex;
        } else {
            drawable = [_metalLayer nextDrawable];
            if (!drawable || !drawable.texture)
                return NO;
            targetTex = drawable.texture;
        }

        NSUInteger tw = targetTex.width;
        NSUInteger th = targetTex.height;
        NSArray *windows = [compositor windowsOrdered];
        NSArray *subsurfaces = [compositor subsurfacesOrdered];
        NSArray *statusItems = [compositor statusItemsOrdered];
        [self syncImportedTexturesForWindows:windows];
        [self syncImportedTexturesForWindows:subsurfaces];
        [self syncImportedTexturesForWindows:statusItems];

        MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
        rpd.colorAttachments[0].texture = targetTex;
        rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
        rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        rpd.colorAttachments[0].clearColor = MTLClearColorMake(0.04, 0.06, 0.11, 1.0);

        id<MTLCommandBuffer> cb = [_queue commandBuffer];
        id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
        MTLViewport vp = { 0.0, 0.0, (double)tw, (double)th, 0.0, 1.0 };
        [enc setViewport:vp];

        float nowSec = (float)((double)(mnr_uptime_ns() - _startNs) * 1e-9);
        float logW = (float)compositor.logicalWidth;
        float logH = (float)compositor.logicalHeight;

        /* 1. Desktop wallpaper + top Minato menubar. */
        MinatoBgUniforms bgU;
        memset(&bgU, 0, sizeof(bgU));
        bgU.screenSize[0] = logW;
        bgU.screenSize[1] = logH;
        bgU.timeSec = nowSec;
        bgU.menubarH = (float)kMnMenubarH;
        bgU.scaleFactor = (float)compositor.scale120 / (float)YZ_SCALE_BASE;
        bgU.winCount = (float)windows.count;

        [enc setRenderPipelineState:_bgPSO];
        [enc setVertexBytes:&bgU length:sizeof(bgU) atIndex:0];
        [enc setFragmentBytes:&bgU length:sizeof(bgU) atIndex:0];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];

        /* 2. Composite every window bottom-to-top (normal < floating < status). */
        for (MinatoWindow *w in windows) {
            if (!w.visible)
                continue;
            yz_rect_t wb = w.logicalBounds;
            int32_t titleH = [w titlebarHeight];
            BOOL isFullContent = [w isFullContent];
            BOOL borderlessAlpha = [w isBorderless] && ([w isTransparent] || ![w hasShadow]);
            float cornerRad = [w isBorderless] ? 0.0f : (float)kMnrCornerRadPx;

            if (!borderlessAlpha) {
                MinatoChromeUniforms chU;
                memset(&chU, 0, sizeof(chU));
                chU.screenSize[0] = logW;
                chU.screenSize[1] = logH;
                chU.shadowPad = [w hasShadow] ? (float)kMnrShadowPadPx : 0.0f;
                chU.cornerRadius = cornerRad;
                chU.winRect[0] = (float)wb.x;
                chU.winRect[1] = (float)wb.y;
                chU.winRect[2] = (float)wb.w;
                chU.winRect[3] = (float)wb.h;
                chU.params[0] = (float)titleH;
                chU.params[1] = w.focused ? 1.0f : 0.0f;
                chU.params[2] = (w.styleMask & YZ_STYLE_CLOSABLE) ? 1.0f : 0.0f;
                chU.params[3] = 0.0f;
                chU.accent[0] = 0.23f;
                chU.accent[1] = 0.56f;
                chU.accent[2] = 0.98f;
                chU.accent[3] = 1.0f;

                [enc setRenderPipelineState:_chromePSO];
                [enc setVertexBytes:&chU length:sizeof(chU) atIndex:0];
                [enc setFragmentBytes:&chU length:sizeof(chU) atIndex:0];
                [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
            }

            yz_rect_t cbRect = [w contentBounds];
            NSArray *subs = [compositor subsurfacesForParent:w];
            yz_rect_t clipBounds = (isFullContent || [w isBorderless]) ? wb : cbRect;
            int32_t clipY0 = clipBounds.y < kMnMenubarH ? kMnMenubarH : clipBounds.y;
            int32_t clipY1 = clipBounds.y + clipBounds.h;
            int32_t clipH = clipY1 > clipY0 ? (clipY1 - clipY0) : 0;

            /* 2a. Composite attached zero-copy child subsurfaces behind parent UI surface. */
            if (subs.count > 0u && clipBounds.w > 0 && clipH > 0) {
                double sx = (logW > 0.0f) ? ((double)tw / (double)logW) : 1.0;
                double sy = (logH > 0.0f) ? ((double)th / (double)logH) : 1.0;
                int64_t px0 = (int64_t)floor((double)clipBounds.x * sx);
                int64_t py0 = (int64_t)floor((double)clipY0 * sy);
                int64_t px1 = (int64_t)ceil((double)(clipBounds.x + clipBounds.w) * sx);
                int64_t py1 = (int64_t)ceil((double)(clipY0 + clipH) * sy);
                if (px0 < 0) px0 = 0;
                if (py0 < 0) py0 = 0;
                if (px1 > (int64_t)tw) px1 = (int64_t)tw;
                if (py1 > (int64_t)th) py1 = (int64_t)th;
                if (px1 > px0 && py1 > py0) {
                    MTLScissorRect sc = {
                        (NSUInteger)px0,
                        (NSUInteger)py0,
                        (NSUInteger)(px1 - px0),
                        (NSUInteger)(py1 - py0)
                    };
                    [enc setScissorRect:sc];
                    for (MinatoWindow *sub in subs) {
                        if (!sub.importedTexture)
                            continue;
                        yz_rect_t sb = sub.logicalBounds;
                        if (sb.w <= 0 || sb.h <= 0)
                            continue;
                        MinatoQuadUniforms sU;
                        memset(&sU, 0, sizeof(sU));
                        sU.screenSize[0] = logW;
                        sU.screenSize[1] = logH;
                        sU.cornerRadius = borderlessAlpha ? 0.0f : cornerRad;
                        sU.hasTexture = 1.0f;
                        sU.contentRect[0] = (float)(cbRect.x + sb.x);
                        sU.contentRect[1] = (float)(cbRect.y + sb.y);
                        sU.contentRect[2] = (float)sb.w;
                        sU.contentRect[3] = (float)sb.h;
                        sU.clipRect[0] = (float)clipBounds.x;
                        sU.clipRect[1] = (float)clipY0;
                        sU.clipRect[2] = (float)clipBounds.w;
                        sU.clipRect[3] = (float)clipH;
                        sU.clipFlags[0] = isFullContent ? 1.0f : 0.0f;
                        sU.clipFlags[1] = [sub isTransparent] ? 1.0f : 0.0f;

                        [enc setRenderPipelineState:([sub isTransparent] ? _premulQuadPSO : _quadPSO)];
                        [enc setVertexBytes:&sU length:sizeof(sU) atIndex:0];
                        [enc setFragmentBytes:&sU length:sizeof(sU) atIndex:0];
                        [enc setFragmentTexture:sub.importedTexture atIndex:0];
                        [enc setFragmentSamplerState:_sampler atIndex:0];
                        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
                    }
                    MTLScissorRect fullSc = { 0u, 0u, tw, th };
                    [enc setScissorRect:fullSc];
                }
            }

            /* 2b. Composite parent window UI surface on top (premul alpha reveals subsurfaces). */
            if (cbRect.w > 0 && cbRect.h > 0 && (w.importedTexture || subs.count == 0u)) {
                BOOL usePremul = [w isTransparent] || (subs.count > 0u);
                MinatoQuadUniforms qU;
                memset(&qU, 0, sizeof(qU));
                qU.screenSize[0] = logW;
                qU.screenSize[1] = logH;
                qU.cornerRadius = borderlessAlpha ? 0.0f : cornerRad;
                qU.hasTexture = w.importedTexture ? 1.0f : 0.0f;
                if (borderlessAlpha || isFullContent) {
                    qU.contentRect[0] = (float)cbRect.x;
                    qU.contentRect[1] = (float)cbRect.y;
                    qU.contentRect[2] = (float)cbRect.w;
                    qU.contentRect[3] = (float)cbRect.h;
                } else {
                    qU.contentRect[0] = (float)(cbRect.x + kMnBorderPx);
                    qU.contentRect[1] = (float)cbRect.y;
                    qU.contentRect[2] = (float)(cbRect.w > 2 * kMnBorderPx ? cbRect.w - 2 * kMnBorderPx : cbRect.w);
                    qU.contentRect[3] = (float)(cbRect.h > kMnBorderPx ? cbRect.h - kMnBorderPx : cbRect.h);
                }
                qU.clipRect[0] = (float)clipBounds.x;
                qU.clipRect[1] = (float)clipBounds.y;
                qU.clipRect[2] = (float)clipBounds.w;
                qU.clipRect[3] = (float)clipBounds.h;
                qU.clipFlags[0] = isFullContent ? 1.0f : 0.0f;
                qU.clipFlags[1] = usePremul ? 1.0f : 0.0f;

                [enc setRenderPipelineState:(usePremul ? _premulQuadPSO : _quadPSO)];
                [enc setVertexBytes:&qU length:sizeof(qU) atIndex:0];
                [enc setFragmentBytes:&qU length:sizeof(qU) atIndex:0];
                [enc setFragmentTexture:(w.importedTexture ?: _fallbackTex) atIndex:0];
                [enc setFragmentSamplerState:_sampler atIndex:0];
                [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
            }

            /* 2c. Post-content Tahoe glass rim + floating traffic lights for full-content windows. */
            if (!borderlessAlpha && ![w isBorderless]) {
                MinatoChromeUniforms ovU;
                memset(&ovU, 0, sizeof(ovU));
                ovU.screenSize[0] = logW;
                ovU.screenSize[1] = logH;
                ovU.shadowPad = 1.0f;
                ovU.cornerRadius = cornerRad;
                ovU.winRect[0] = (float)wb.x;
                ovU.winRect[1] = (float)wb.y;
                ovU.winRect[2] = (float)wb.w;
                ovU.winRect[3] = (float)wb.h;
                ovU.params[0] = (float)titleH;
                ovU.params[1] = w.focused ? 1.0f : 0.0f;
                ovU.params[2] = (w.styleMask & YZ_STYLE_CLOSABLE) ? 1.0f : 0.0f;
                ovU.params[3] = (isFullContent && ![w isBorderless] && (w.styleMask & YZ_STYLE_TITLED)) ? 1.0f : 0.0f;
                [enc setRenderPipelineState:_overlayPSO];
                [enc setVertexBytes:&ovU length:sizeof(ovU) atIndex:0];
                [enc setFragmentBytes:&ovU length:sizeof(ovU) atIndex:0];
                [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
            }
        }

        /* 2b. Composite top-bar NSStatusItem surfaces (right side of Minato menubar). */
        for (MinatoWindow *si in statusItems) {
            yz_rect_t sb = si.logicalBounds;
            if (compositor.activePopupWindowID == si.globalID) {
                MinatoBoxUniforms pillU = {
                    { logW, logH }, 5.0f, 0.0f,
                    { (float)sb.x - 2.0f, 2.0f, (float)sb.w + 4.0f, (float)kMnMenubarH - 4.0f },
                    { 0.24f, 0.48f, 0.88f, 0.75f }
                };
                [enc setRenderPipelineState:_boxPSO];
                [enc setVertexBytes:&pillU length:sizeof(pillU) atIndex:0];
                [enc setFragmentBytes:&pillU length:sizeof(pillU) atIndex:0];
                [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
            }
            if (si.importedTexture && sb.w > 0 && sb.h > 0) {
                MinatoQuadUniforms qU;
                memset(&qU, 0, sizeof(qU));
                qU.screenSize[0] = logW;
                qU.screenSize[1] = logH;
                qU.cornerRadius = 0.0f;
                qU.hasTexture = 1.0f;
                qU.contentRect[0] = (float)sb.x;
                qU.contentRect[1] = (float)sb.y;
                qU.contentRect[2] = (float)sb.w;
                qU.contentRect[3] = (float)sb.h;
                [enc setRenderPipelineState:_premulQuadPSO];
                [enc setVertexBytes:&qU length:sizeof(qU) atIndex:0];
                [enc setFragmentBytes:&qU length:sizeof(qU) atIndex:0];
                [enc setFragmentTexture:si.importedTexture atIndex:0];
                [enc setFragmentSamplerState:_sampler atIndex:0];
                [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
            } else if (sb.w > 0 && sb.h > 0) {
                MinatoBoxUniforms dotU = {
                    { logW, logH }, 4.0f, 0.0f,
                    { (float)sb.x + (float)sb.w * 0.5f - 5.0f, (float)sb.h * 0.5f - 5.0f, 10.0f, 10.0f },
                    { 0.85f, 0.90f, 0.98f, 0.92f }
                };
                [enc setRenderPipelineState:_boxPSO];
                [enc setVertexBytes:&dotU length:sizeof(dotU) atIndex:0];
                [enc setFragmentBytes:&dotU length:sizeof(dotU) atIndex:0];
                [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
            }
        }

        /* 2c. Render active statusbar NSMenu popup dropdown above all windows. */
        if (compositor.activePopupWindowID != 0u) {
            yz_rect_t pr = compositor.activePopupRect;
            NSArray *pItems = [compositor activePopupItems];
            if (pr.w > 0 && pr.h > 0 && pItems.count > 0u) {
                [enc setRenderPipelineState:_boxPSO];
                MinatoBoxUniforms borderU = {
                    { logW, logH }, 8.0f, 0.0f,
                    { (float)pr.x - 1.0f, (float)pr.y - 1.0f, (float)pr.w + 2.0f, (float)pr.h + 2.0f },
                    { 0.30f, 0.38f, 0.54f, 0.90f }
                };
                [enc setVertexBytes:&borderU length:sizeof(borderU) atIndex:0];
                [enc setFragmentBytes:&borderU length:sizeof(borderU) atIndex:0];
                [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];

                MinatoBoxUniforms bgMenuU = {
                    { logW, logH }, 7.0f, 0.0f,
                    { (float)pr.x, (float)pr.y, (float)pr.w, (float)pr.h },
                    { 0.11f, 0.14f, 0.20f, 0.96f }
                };
                [enc setVertexBytes:&bgMenuU length:sizeof(bgMenuU) atIndex:0];
                [enc setFragmentBytes:&bgMenuU length:sizeof(bgMenuU) atIndex:0];
                [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];

                int32_t curY = pr.y + kMnPopupPadY;
                for (NSUInteger idx = 0u; idx < pItems.count; idx++) {
                    YozoraMenuItemState *it = pItems[idx];
                    if (it.flags & YZ_MENU_SEPARATOR) {
                        MinatoBoxUniforms sepU = {
                            { logW, logH }, 0.5f, 0.0f,
                            { (float)pr.x + 10.0f, (float)curY + 4.0f, (float)pr.w - 20.0f, 1.0f },
                            { 0.32f, 0.38f, 0.50f, 0.65f }
                        };
                        [enc setVertexBytes:&sepU length:sizeof(sepU) atIndex:0];
                        [enc setFragmentBytes:&sepU length:sizeof(sepU) atIndex:0];
                        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
                        curY += kMnPopupSepH;
                        continue;
                    }
                    if ((int32_t)idx == compositor.hoveredPopupIndex && (it.flags & YZ_MENU_ENABLED)) {
                        MinatoBoxUniforms hiU = {
                            { logW, logH }, 5.0f, 0.0f,
                            { (float)pr.x + 5.0f, (float)curY + 1.0f, (float)pr.w - 10.0f, (float)kMnPopupRowH - 2.0f },
                            { 0.22f, 0.52f, 0.94f, 0.92f }
                        };
                        [enc setVertexBytes:&hiU length:sizeof(hiU) atIndex:0];
                        [enc setFragmentBytes:&hiU length:sizeof(hiU) atIndex:0];
                        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
                    }
                    if (it.flags & YZ_MENU_CHECKED) {
                        MinatoBoxUniforms chkU = {
                            { logW, logH }, 3.0f, 0.0f,
                            { (float)pr.x + 12.0f, (float)curY + 8.0f, 8.0f, 8.0f },
                            { 0.32f, 0.86f, 0.58f, 1.0f }
                        };
                        [enc setVertexBytes:&chkU length:sizeof(chkU) atIndex:0];
                        [enc setFragmentBytes:&chkU length:sizeof(chkU) atIndex:0];
                        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
                    }
                    MinatoBoxUniforms lblU = {
                        { logW, logH }, 2.0f, 0.0f,
                        { (float)pr.x + 28.0f, (float)curY + 9.0f,
                          fminf((float)pr.w - 42.0f, fmaxf(32.0f, (float)it.title.length * 6.5f)), 5.0f },
                        { 0.84f, 0.88f, 0.95f, 0.85f }
                    };
                    if (!(it.flags & YZ_MENU_ENABLED)) {
                        lblU.color[0] = 0.45f;
                        lblU.color[1] = 0.49f;
                        lblU.color[2] = 0.58f;
                        lblU.color[3] = 0.65f;
                    }
                    [enc setVertexBytes:&lblU length:sizeof(lblU) atIndex:0];
                    [enc setFragmentBytes:&lblU length:sizeof(lblU) atIndex:0];
                    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
                    curY += kMnPopupRowH;
                }
            }
        }

        /* 3. Pointer cursor overlay. */
        MinatoCursorUniforms curU;
        memset(&curU, 0, sizeof(curU));
        curU.screenSize[0] = logW;
        curU.screenSize[1] = logH;
        curU.cursorPos[0] = (float)compositor.pointerX;
        curU.cursorPos[1] = (float)compositor.pointerY;
        curU.dragging = compositor.dragging ? 1.0f : 0.0f;

        [enc setRenderPipelineState:_cursorPSO];
        [enc setVertexBytes:&curU length:sizeof(curU) atIndex:0];
        [enc setFragmentBytes:&curU length:sizeof(curU) atIndex:0];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];

        [enc endEncoding];

        if (drawable)
            [cb presentDrawable:drawable];
        [cb commit];

        MNR_RELEASE(_lastCB);
        _lastCB = MNR_RETAIN(cb);
        [self sweepStaleSurfaceCachesForWindows:windows subsurfaces:subsurfaces statusItems:statusItems];

        if (outPresentNs)
            *outPresentNs = mnr_uptime_ns();
        return YES;
    }
}

- (BOOL)dumpHeadlessPNGToPath:(NSString *)path
              verifyNonBlank:(BOOL *)outNonBlank
                   outAvgRGB:(double [3])outAvgRGB
{
    if (!_headlessMode || !_headlessTex || path.length == 0)
        return NO;
    [self waitIdle];

    uint32_t w = (uint32_t)_headlessTex.width;
    uint32_t h = (uint32_t)_headlessTex.height;
    if (w == 0u || h == 0u || w > kMnrMaxDimPx || h > kMnrMaxDimPx)
        return NO;
    uint64_t bpr64 = (((uint64_t)w * 4ULL) + 255ULL) & ~255ULL;
    uint64_t total64 = bpr64 * (uint64_t)h;
    if (bpr64 > (uint64_t)UINT32_MAX || total64 > (uint64_t)kMnrShmMaxTotalBytes)
        return NO;
    uint32_t bpr = (uint32_t)bpr64;
    size_t total = (size_t)total64;

    id<MTLBuffer> readBuf = [_device newBufferWithLength:total options:MTLResourceStorageModeShared];
    if (!readBuf)
        return NO;

    id<MTLCommandBuffer> cb = [_queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
    [blit copyFromTexture:_headlessTex
              sourceSlice:0
              sourceLevel:0
             sourceOrigin:MTLOriginMake(0, 0, 0)
               sourceSize:MTLSizeMake(w, h, 1)
                 toBuffer:readBuf
        destinationOffset:0
   destinationBytesPerRow:bpr
 destinationBytesPerImage:total];
    [blit endEncoding];
    [cb commit];
    [cb waitUntilCompleted];

    const uint8_t *px = (const uint8_t *)[readBuf contents];
    double sumR = 0.0, sumG = 0.0, sumB = 0.0;
    uint64_t nonZero = 0;
    for (uint32_t y = 0; y < h; y++) {
        const uint8_t *row = px + (size_t)y * (size_t)bpr;
        for (uint32_t x = 0; x < w; x++) {
            uint8_t b = row[x * 4u + 0u];
            uint8_t g = row[x * 4u + 1u];
            uint8_t r = row[x * 4u + 2u];
            sumR += r; sumG += g; sumB += b;
            if (r > 16 || g > 16 || b > 16)
                nonZero++;
        }
    }
    double n = (double)w * (double)h;
    if (outAvgRGB) {
        outAvgRGB[0] = sumR / n;
        outAvgRGB[1] = sumG / n;
        outAvgRGB[2] = sumB / n;
    }
    if (outNonBlank)
        *outNonBlank = (nonZero > (uint64_t)(n * 0.1));

    BOOL ok = mnr_write_bgra_png(path.fileSystemRepresentation, px, w, h, bpr);
    MNR_RELEASE(readBuf);
    return ok;
}

@end
