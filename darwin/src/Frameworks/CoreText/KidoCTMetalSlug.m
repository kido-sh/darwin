/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * HarfBuzz 15+ hb-gpu Slug Metal MSL GPU Text Renderer.
 * Encodes glyph quadratic Bezier curves once into RGBA16I (short4) texel blobs
 * in a shared MTLBuffer atlas and evaluates exact mathematical curve winding
 * coverage per pixel via HarfBuzz's official Metal MSL Slug shaders.
 */
#import "KidoCTInternal.h"
#import <Metal/Metal.h>

#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {
    kSlugTexelBytes   = 8u,              /* sizeof(int16_t[4]) == short4 */
    kSlugAtlasTexels  = 256u * 1024u,    /* 2 MiB shared Metal atlas buffer */
    kSlugVertRingCnt  = 3u,
    kSlugInitVertCap  = 2048u,
    kSlugInitBatchCap = 64u,
    kSlugMaxVertCap   = 1048576u,
};

static pthread_mutex_t gSlugPsoLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableDictionary *gSlugPsoCache = nil;

typedef struct kct_slug_vert {
    float x, y;
    float tx, ty;
    float nx, ny;
    float emPerPos;
    uint32_t glyphLoc;
    float r, g, b, a;
} kct_slug_vert_t; /* 48 bytes */

typedef struct kct_slug_uniforms {
    float mvp[16];
    float viewport[2];
    float stemDarken;
    float pad;
} kct_slug_uniforms_t; /* 80 bytes */

typedef struct kct_slug_glyph {
    float minX, minY, maxX, maxY;
    float upem;
    uint32_t atlasOffset;
    BOOL empty;
} kct_slug_glyph_t;

typedef struct kct_slug_batch {
    uint32_t vertStart;
    uint32_t vertCount;
    MTLScissorRect scissor;
} kct_slug_batch_t;

static NSString *const kKidoSlugWrapperMSL =
    @"\n"
     "struct KidoSlugVert {\n"
     "  float2 pos;\n"
     "  float2 tex;\n"
     "  float2 norm;\n"
     "  float emPerPos;\n"
     "  uint glyphLoc;\n"
     "  float4 color;\n"
     "};\n"
     "struct KidoSlugUniforms {\n"
     "  float4x4 mvp;\n"
     "  float2 viewport;\n"
     "  float stemDarken;\n"
     "  float pad;\n"
     "};\n"
     "struct KidoSlugOut {\n"
     "  float4 pos [[position]];\n"
     "  float2 tex;\n"
     "  uint glyphLoc [[flat]];\n"
     "  float4 color;\n"
     "};\n"
     "vertex KidoSlugOut kido_slug_vs(uint vid [[vertex_id]],\n"
     "                                device const KidoSlugVert *verts [[buffer(0)]],\n"
     "                                constant KidoSlugUniforms &u [[buffer(1)]]) {\n"
     "  KidoSlugVert v = verts[vid];\n"
     "  float2 pos = v.pos;\n"
     "  float2 tex = v.tex;\n"
     "  float4 jac = float4(v.emPerPos, 0.0, 0.0, -v.emPerPos);\n"
     "  hb_gpu_dilate(pos, tex, v.norm, jac, u.mvp, u.viewport);\n"
     "  KidoSlugOut o;\n"
     "  o.pos = u.mvp * float4(pos, 0.0, 1.0);\n"
     "  o.tex = tex;\n"
     "  o.glyphLoc = v.glyphLoc;\n"
     "  o.color = v.color;\n"
     "  return o;\n"
     "}\n"
     "fragment float4 kido_slug_fs(KidoSlugOut in [[stage_in]],\n"
     "                             device const short4 *atlas [[buffer(0)]],\n"
     "                             constant KidoSlugUniforms &u [[buffer(1)]]) {\n"
     "  float cov = hb_gpu_draw(in.tex, in.glyphLoc, atlas);\n"
     "  if (cov <= 0.001) discard_fragment();\n"
     "  if (u.stemDarken > 0.5 && cov < 0.999) {\n"
     "    float brightness = dot(in.color.rgb, float3(0.299, 0.587, 0.114));\n"
     "    float ppem = hb_gpu_ppem(in.tex, in.glyphLoc, atlas);\n"
     "    cov = hb_gpu_stem_darken(cov, brightness, ppem);\n"
     "  }\n"
     "  return float4(in.color.rgb, in.color.a * cov);\n"
     "}\n";

bool KidoCTVerifyHarfBuzzSlugShader(void)
{
    const char *vc = hb_gpu_shader_source(HB_GPU_SHADER_STAGE_VERTEX, HB_GPU_SHADER_LANG_MSL);
    const char *fc = hb_gpu_shader_source(HB_GPU_SHADER_STAGE_FRAGMENT, HB_GPU_SHADER_LANG_MSL);
    const char *fd = hb_gpu_draw_shader_source(HB_GPU_SHADER_STAGE_FRAGMENT, HB_GPU_SHADER_LANG_MSL);
    return (vc && vc[0] && fc && fc[0] && fd && fd[0]);
}

@interface KidoCTMetalSlugRenderer () {
    id<MTLDevice> _device;
    id<MTLRenderPipelineState> _pso;
    id<MTLBuffer> _atlasBuf;
    uint8_t *_atlasCPU;
    uint32_t _atlasCapTexels;
    uint32_t _atlasCursor;
    uint32_t _atlasUploaded;
    BOOL _atlasResetPending;
    hb_gpu_draw_t *_gpuDraw;
    NSMutableDictionary *_glyphCache; /* @(uint64_t key) -> NSData(kct_slug_glyph_t) */

    kct_slug_vert_t *_verts;
    uint32_t _vertCount;
    uint32_t _vertCap;
    id<MTLBuffer> _vertBufs[kSlugVertRingCnt];
    uint32_t _vertBufCaps[kSlugVertRingCnt];
    uint32_t _vertSlot;

    kct_slug_batch_t *_batches;
    uint32_t _batchCount;
    uint32_t _batchCap;

    uint32_t _vpW;
    uint32_t _vpH;
}
@end

@implementation KidoCTMetalSlugRenderer

- (instancetype)initWithDevice:(id)mtlDevice pixelFormat:(NSUInteger)pixelFormat
{
    self = [super init];
    if (self) {
        _device = KCT_RETAIN((id<MTLDevice>)mtlDevice);
        _glyphCache = [[NSMutableDictionary alloc] init];
        _gpuDraw = hb_gpu_draw_create_or_fail();
        _atlasCapTexels = kSlugAtlasTexels;
        _atlasCPU = (uint8_t *)calloc(_atlasCapTexels, kSlugTexelBytes);
        _atlasCursor = 0u;
        _atlasUploaded = 0u;
        _atlasResetPending = NO;
        _vertSlot = 0u;

        if (_device) {
            _atlasBuf = [_device newBufferWithLength:(NSUInteger)_atlasCapTexels * kSlugTexelBytes
                                             options:MTLResourceStorageModeShared];
            if (![self buildPipelineWithPixelFormat:(MTLPixelFormat)pixelFormat]) {
                KCT_RELEASE(self);
                return nil;
            }
        }
    }
    return self;
}

- (void)dealloc
{
    if (_gpuDraw) hb_gpu_draw_destroy(_gpuDraw);
    free(_atlasCPU);
    free(_verts);
    free(_batches);
    KCT_RELEASE(_glyphCache);
    for (uint32_t i = 0u; i < kSlugVertRingCnt; i++)
        KCT_RELEASE(_vertBufs[i]);
    KCT_RELEASE(_atlasBuf);
    KCT_RELEASE(_pso);
    KCT_RELEASE(_device);
    KCT_SUPER_DEALLOC();
}

- (id)device { return _device; }
- (NSUInteger)cachedGlyphCount { return _glyphCache.count; }
- (NSUInteger)atlasTexelsUsed { return (NSUInteger)_atlasCursor; }
- (NSUInteger)atlasCapacityTexels { return (NSUInteger)_atlasCapTexels; }
- (BOOL)atlasResetPending { return _atlasResetPending; }
- (uint32_t)vertexBufferRingSlot { return _vertSlot; }
- (NSUInteger)queuedVertexCount { return (NSUInteger)_vertCount; }

- (void)setAtlasCapacityTexelsForTesting:(uint32_t)capTexels
{
    if (capTexels == 0u || capTexels > kSlugAtlasTexels)
        return;
    _atlasCapTexels = capTexels;
    if (_atlasCursor > _atlasCapTexels)
        _atlasCursor = _atlasCapTexels;
    if (_atlasUploaded > _atlasCursor)
        _atlasUploaded = _atlasCursor;
}

- (void)cacheSlugFailureForKey:(NSString *)cacheKey
{
    pthread_mutex_lock(&gSlugPsoLock);
    if (!gSlugPsoCache)
        gSlugPsoCache = [[NSMutableDictionary alloc] init];
    gSlugPsoCache[cacheKey] = [NSNull null];
    pthread_mutex_unlock(&gSlugPsoLock);
}

- (BOOL)buildPipelineWithPixelFormat:(MTLPixelFormat)pf
{
    MTLPixelFormat usePf = pf ? pf : MTLPixelFormatBGRA8Unorm;
    NSString *cacheKey = [NSString stringWithFormat:@"%p_%lu", (__bridge void *)_device, (unsigned long)usePf];
    pthread_mutex_lock(&gSlugPsoLock);
    id cached = gSlugPsoCache ? gSlugPsoCache[cacheKey] : nil;
    if (cached == [NSNull null]) {
        pthread_mutex_unlock(&gSlugPsoLock);
        return NO;
    }
    if (cached) {
        _pso = KCT_RETAIN(cached);
        pthread_mutex_unlock(&gSlugPsoLock);
        return YES;
    }
    pthread_mutex_unlock(&gSlugPsoLock);

    const char *vc = hb_gpu_shader_source(HB_GPU_SHADER_STAGE_VERTEX, HB_GPU_SHADER_LANG_MSL);
    const char *vd = hb_gpu_draw_shader_source(HB_GPU_SHADER_STAGE_VERTEX, HB_GPU_SHADER_LANG_MSL);
    const char *fc = hb_gpu_shader_source(HB_GPU_SHADER_STAGE_FRAGMENT, HB_GPU_SHADER_LANG_MSL);
    const char *fd = hb_gpu_draw_shader_source(HB_GPU_SHADER_STAGE_FRAGMENT, HB_GPU_SHADER_LANG_MSL);
    if (!vc || !fc || !fd) {
        [self cacheSlugFailureForKey:cacheKey];
        return NO;
    }

    NSString *src = [NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\n%s\n%s\n%s\n%s\n%@",
                     vc, vd ? vd : "", fc, fd, kKidoSlugWrapperMSL];
    NSError *err = nil;
    id<MTLLibrary> lib = [_device newLibraryWithSource:src options:nil error:&err];
    if (!lib) {
        if (getenv("KIDO_CORETEXT_DEBUG"))
            fprintf(stderr, "CoreText Slug MSL compile failed: %s\n",
                    err ? err.localizedDescription.UTF8String : "unknown");
        [self cacheSlugFailureForKey:cacheKey];
        return NO;
    }
    id<MTLFunction> vs = [lib newFunctionWithName:@"kido_slug_vs"];
    id<MTLFunction> fs = [lib newFunctionWithName:@"kido_slug_fs"];
    if (!vs || !fs) {
        if (getenv("KIDO_CORETEXT_DEBUG"))
            fprintf(stderr, "CoreText Slug functions unavailable; falling back to hb-raster\n");
        KCT_RELEASE(vs);
        KCT_RELEASE(fs);
        KCT_RELEASE(lib);
        [self cacheSlugFailureForKey:cacheKey];
        return NO;
    }
    MTLRenderPipelineDescriptor *desc = [[MTLRenderPipelineDescriptor alloc] init];
    desc.vertexFunction = vs;
    desc.fragmentFunction = fs;
    desc.colorAttachments[0].pixelFormat = usePf;
    desc.colorAttachments[0].blendingEnabled = YES;
    desc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
    desc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    desc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
    desc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;

    _pso = [_device newRenderPipelineStateWithDescriptor:desc error:&err];
    KCT_RELEASE(desc);
    KCT_RELEASE(vs);
    KCT_RELEASE(fs);
    KCT_RELEASE(lib);
    if (!_pso) {
        if (getenv("KIDO_CORETEXT_DEBUG"))
            fprintf(stderr, "CoreText Slug PSO failed: %s\n",
                    err ? err.localizedDescription.UTF8String : "unknown");
        [self cacheSlugFailureForKey:cacheKey];
        return NO;
    }

    pthread_mutex_lock(&gSlugPsoLock);
    if (!gSlugPsoCache)
        gSlugPsoCache = [[NSMutableDictionary alloc] init];
    gSlugPsoCache[cacheKey] = _pso;
    pthread_mutex_unlock(&gSlugPsoLock);
    return YES;
}

- (void)beginFrameWithViewportWidth:(uint32_t)vpW height:(uint32_t)vpH
{
    _vpW = vpW > 0u ? vpW : 1u;
    _vpH = vpH > 0u ? vpH : 1u;
    _vertCount = 0u;
    _batchCount = 0u;
    if (_atlasResetPending) {
        /* Deferred atlas reset at clean frame boundary (never mid-frame). */
        [_glyphCache removeAllObjects];
        _atlasCursor = 0u;
        _atlasUploaded = 0u;
        _atlasResetPending = NO;
    }
}

- (void)clearFrame
{
    _vertCount = 0u;
    _batchCount = 0u;
}

- (BOOL)lookupGlyph:(CGGlyph)gid inFont:(KidoCTFont *)font outInfo:(kct_slug_glyph_t *)outInfo
{
    if (!font || !font->_hbFont || !_gpuDraw || !outInfo)
        return NO;

    uint64_t key = [font slugCacheKeyForGlyph:gid];
    NSNumber *keyNum = @(key);
    NSData *cached = _glyphCache[keyNum];
    if (cached && cached.length == sizeof(kct_slug_glyph_t)) {
        memcpy(outInfo, cached.bytes, sizeof(kct_slug_glyph_t));
        return YES;
    }

    hb_gpu_draw_clear(_gpuDraw);
    hb_gpu_draw_glyph(_gpuDraw, font->_hbFont, (hb_codepoint_t)gid);
    hb_glyph_extents_t ext;
    memset(&ext, 0, sizeof(ext));
    hb_blob_t *blob = hb_gpu_draw_encode(_gpuDraw, &ext);
    unsigned int byteLen = blob ? hb_blob_get_length(blob) : 0u;
    unsigned int texels = byteLen / kSlugTexelBytes;

    kct_slug_glyph_t info;
    memset(&info, 0, sizeof(info));
    info.minX = (float)ext.x_bearing;
    info.maxX = (float)(ext.x_bearing + ext.width);
    info.maxY = (float)ext.y_bearing;
    info.minY = (float)(ext.y_bearing + ext.height);
    info.upem = (float)(font->_upem > 0u ? font->_upem : 1000u);
    info.empty = (texels == 0u);

    BOOL skippedFull = NO;
    if (!info.empty) {
        if (!_atlasCPU || texels > _atlasCapTexels || texels > _atlasCapTexels - _atlasCursor) {
            /* Never reset mid-frame: earlier vertices still reference [0.._atlasCursor). */
            _atlasResetPending = YES;
            info.empty = YES;
            skippedFull = YES;
        } else {
            const char *data = hb_blob_get_data(blob, NULL);
            if (data) {
                memcpy(_atlasCPU + (size_t)_atlasCursor * kSlugTexelBytes,
                       data, (size_t)texels * kSlugTexelBytes);
                info.atlasOffset = _atlasCursor;
                _atlasCursor += texels;
            } else {
                info.empty = YES;
            }
        }
    }

    if (blob)
        hb_gpu_draw_recycle_blob(_gpuDraw, blob);

    if (!skippedFull)
        _glyphCache[keyNum] = [NSData dataWithBytes:&info length:sizeof(info)];
    *outInfo = info;
    return YES;
}

- (void)pushVertex:(kct_slug_vert_t)v
{
    if (_vertCount >= kSlugMaxVertCap)
        return;
    if (_vertCount == _vertCap) {
        uint32_t nc = _vertCap ? (_vertCap * 2u) : kSlugInitVertCap;
        if (nc > kSlugMaxVertCap) nc = kSlugMaxVertCap;
        if (nc <= _vertCount) return;
        size_t bytes = 0u;
        if (__builtin_mul_overflow((size_t)nc, sizeof(kct_slug_vert_t), &bytes))
            return;
        kct_slug_vert_t *nv = (kct_slug_vert_t *)realloc(_verts, bytes);
        if (!nv) return;
        _verts = nv;
        _vertCap = nc;
    }
    _verts[_vertCount++] = v;
}

- (void)enqueueLine:(CTLineRef)line
            originX:(float)devOriginX
            originY:(float)devOriginY
              scale:(float)scaleFactor
               rgba:(const float [4])rgba
           clipRect:(CGRect)devClipRect
{
    KidoCTLine *l = KCT_BRIDGE(KidoCTLine *, line);
    if (!l || !rgba || _vpW == 0u || _vpH == 0u) return;
    if (scaleFactor <= 0.0f) scaleFactor = 1.0f;

    /* Empty or non-finite clip rect clips everything (never expand to full viewport). */
    if (CGRectIsNull(devClipRect) ||
        !isfinite(devClipRect.origin.x) || !isfinite(devClipRect.origin.y) ||
        !isfinite(devClipRect.size.width) || !isfinite(devClipRect.size.height) ||
        devClipRect.size.width <= 0.0 || devClipRect.size.height <= 0.0)
        return;

    /* Clamp scissor rect strictly inside viewport bounds. */
    int32_t sx0 = (int32_t)floor(devClipRect.origin.x);
    int32_t sy0 = (int32_t)floor(devClipRect.origin.y);
    int32_t sx1 = (int32_t)ceil(devClipRect.origin.x + devClipRect.size.width);
    int32_t sy1 = (int32_t)ceil(devClipRect.origin.y + devClipRect.size.height);
    if (sx0 < 0) sx0 = 0;
    if (sy0 < 0) sy0 = 0;
    if (sx1 > (int32_t)_vpW) sx1 = (int32_t)_vpW;
    if (sy1 > (int32_t)_vpH) sy1 = (int32_t)_vpH;
    if (sx1 <= sx0 || sy1 <= sy0) return;

    MTLScissorRect sc = {
        (NSUInteger)sx0, (NSUInteger)sy0,
        (NSUInteger)(sx1 - sx0), (NSUInteger)(sy1 - sy0)
    };

    uint32_t batchStart = _vertCount;

    for (KidoCTRun *r in l->_runs) {
        if (!r->_font || r->_glyphCount <= 0) continue;
        float col[4];
        if (r->_hasColor) {
            col[0] = r->_colorRGBA[0];
            col[1] = r->_colorRGBA[1];
            col[2] = r->_colorRGBA[2];
            col[3] = r->_colorRGBA[3];
        } else {
            memcpy(col, rgba, sizeof(col));
        }

        double pxSize = (double)r->_font->_size * (double)scaleFactor;

        for (CFIndex i = 0; i < r->_glyphCount; i++) {
            CGGlyph gid = r->_glyphs[i];
            if (gid == 0u) continue;

            kct_slug_glyph_t gi;
            if (![self lookupGlyph:gid inFont:r->_font outInfo:&gi] || gi.empty)
                continue;

            double gScale = pxSize / (double)gi.upem;
            if (gScale <= 1e-6) continue;
            float emPerPos = (float)(1.0 / gScale);

            double gx = (double)devOriginX + (double)r->_positions[i].x * (double)scaleFactor;
            double gy = (double)devOriginY - (double)r->_positions[i].y * (double)scaleFactor;

            kct_slug_vert_t v[4];
            for (int ci = 0; ci < 4; ci++) {
                int cx = (ci >> 1) & 1;
                int cy = ci & 1;
                double ex = (1 - cx) * (double)gi.minX + cx * (double)gi.maxX;
                double ey = (1 - cy) * (double)gi.minY + cy * (double)gi.maxY;
                v[ci].x = (float)(gx + gScale * ex);
                v[ci].y = (float)(gy - gScale * ey);
                v[ci].tx = (float)ex;
                v[ci].ty = (float)ey;
                v[ci].nx = cx ? 1.0f : -1.0f;
                v[ci].ny = cy ? -1.0f : 1.0f;
                v[ci].emPerPos = emPerPos;
                v[ci].glyphLoc = gi.atlasOffset;
                v[ci].r = col[0];
                v[ci].g = col[1];
                v[ci].b = col[2];
                v[ci].a = col[3];
            }

            [self pushVertex:v[0]];
            [self pushVertex:v[1]];
            [self pushVertex:v[2]];
            [self pushVertex:v[1]];
            [self pushVertex:v[2]];
            [self pushVertex:v[3]];
        }
    }

    uint32_t added = _vertCount - batchStart;
    if (added == 0u) return;

    /* Coalesce consecutive batches with identical scissor rects into one draw call. */
    if (_batchCount > 0u) {
        kct_slug_batch_t *prev = &_batches[_batchCount - 1u];
        if (prev->scissor.x == sc.x && prev->scissor.y == sc.y &&
            prev->scissor.width == sc.width && prev->scissor.height == sc.height &&
            prev->vertStart + prev->vertCount == batchStart) {
            prev->vertCount += added;
            return;
        }
    }

    if (_batchCount == _batchCap) {
        uint32_t nc = _batchCap ? (_batchCap * 2u) : kSlugInitBatchCap;
        kct_slug_batch_t *nb = (kct_slug_batch_t *)realloc(_batches, (size_t)nc * sizeof(kct_slug_batch_t));
        if (!nb) return;
        _batches = nb;
        _batchCap = nc;
    }
    _batches[_batchCount].vertStart = batchStart;
    _batches[_batchCount].vertCount = added;
    _batches[_batchCount].scissor = sc;
    _batchCount++;
}

- (BOOL)encodeIntoRenderEncoder:(id)renderEncoder
{
    if (!renderEncoder || !_pso || !_atlasBuf || _vertCount == 0u || _batchCount == 0u)
        return NO;

    /* Upload ONLY newly appended atlas slice [_atlasUploaded.._atlasCursor). */
    if (_atlasCursor > _atlasUploaded && _atlasCPU) {
        size_t offBytes = (size_t)_atlasUploaded * kSlugTexelBytes;
        size_t lenBytes = (size_t)(_atlasCursor - _atlasUploaded) * kSlugTexelBytes;
        memcpy((uint8_t *)[_atlasBuf contents] + offBytes, _atlasCPU + offBytes, lenBytes);
        _atlasUploaded = _atlasCursor;
    }

    /* Triple-buffered vertex buffer ring so in-flight GPU reads never race CPU writes. */
    uint32_t slot = _vertSlot % kSlugVertRingCnt;
    _vertSlot = (slot + 1u) % kSlugVertRingCnt;
    if (!_vertBufs[slot] || _vertBufCaps[slot] < _vertCount) {
        KCT_RELEASE(_vertBufs[slot]);
        uint32_t cap = _vertCount > kSlugInitVertCap ? _vertCount : kSlugInitVertCap;
        _vertBufs[slot] = [_device newBufferWithLength:(NSUInteger)cap * sizeof(kct_slug_vert_t)
                                               options:MTLResourceStorageModeShared];
        _vertBufCaps[slot] = _vertBufs[slot] ? cap : 0u;
    }
    id<MTLBuffer> vbuf = _vertBufs[slot];
    if (!vbuf) return NO;
    memcpy([vbuf contents], _verts, (size_t)_vertCount * sizeof(kct_slug_vert_t));

    /* Column-major orthographic matrix mapping top-left pixels [0..vpW]x[0..vpH] -> Metal NDC. */
    kct_slug_uniforms_t u;
    memset(&u, 0, sizeof(u));
    u.mvp[0]  =  2.0f / (float)_vpW;
    u.mvp[5]  = -2.0f / (float)_vpH;
    u.mvp[10] =  1.0f;
    u.mvp[12] = -1.0f;
    u.mvp[13] =  1.0f;
    u.mvp[15] =  1.0f;
    u.viewport[0] = (float)_vpW;
    u.viewport[1] = (float)_vpH;
    u.stemDarken = 1.0f;

    id<MTLRenderCommandEncoder> enc = (id<MTLRenderCommandEncoder>)renderEncoder;
    [enc setRenderPipelineState:_pso];
    [enc setViewport:(MTLViewport){ 0.0, 0.0, (double)_vpW, (double)_vpH, 0.0, 1.0 }];
    [enc setVertexBuffer:vbuf offset:0 atIndex:0];
    [enc setVertexBytes:&u length:sizeof(u) atIndex:1];
    [enc setFragmentBuffer:_atlasBuf offset:0 atIndex:0];
    [enc setFragmentBytes:&u length:sizeof(u) atIndex:1];

    for (uint32_t i = 0u; i < _batchCount; i++) {
        kct_slug_batch_t *b = &_batches[i];
        if (b->vertCount == 0u) continue;
        [enc setScissorRect:b->scissor];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle
                vertexStart:(NSUInteger)b->vertStart
                vertexCount:(NSUInteger)b->vertCount];
    }
    /* Restore full viewport scissor after text batches. */
    [enc setScissorRect:(MTLScissorRect){ 0u, 0u, (NSUInteger)_vpW, (NSUInteger)_vpH }];
    return YES;
}

@end

@implementation KidoCTMetalSlugSink

- (instancetype)initWithRenderer:(KidoCTMetalSlugRenderer *)renderer
                     scaleFactor:(float)scaleFactor
                  targetHeightPx:(uint32_t)targetHeightPx
{
    self = [super init];
    if (self) {
        _renderer = KCT_RETAIN(renderer);
        _scaleFactor = scaleFactor > 0.0f ? scaleFactor : 1.0f;
        _targetHeightPx = targetHeightPx;
    }
    return self;
}

- (void)dealloc
{
    KCT_RELEASE(_renderer);
    KCT_SUPER_DEALLOC();
}

@end
