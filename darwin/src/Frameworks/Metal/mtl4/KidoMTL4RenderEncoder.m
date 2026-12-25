/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoMTL4Internal.h"
#include <string.h>

enum {
    kMTL4StencilSepFaces   = 1u,
    kMTL4RenderStagesMask  = MTLRenderStageVertex | MTLRenderStageFragment |
                             MTLRenderStageTile | MTLRenderStageObject |
                             MTLRenderStageMesh,
    kMTL4RenderBarrierMask = MTLBarrierScopeBuffers | MTLBarrierScopeTextures |
                             MTLBarrierScopeRenderTargets,
};

@implementation KidoMTL4RenderCommandEncoder

- (instancetype)initWithCommandBuffer:(KidoMTL4CommandBuffer *)cmdBuf
                               device:(KidoMTLDevice *)device
                           descriptor:(MTL4RenderPassDescriptor *)descriptor
                              options:(MTL4RenderEncoderOptions)options
                                 sink:(KidoMTL4LowerSink)sink
{
    self = [super init];
    if (self) {
        _cmdBuf = cmdBuf;
        _device = KMTL4_RETAIN(device);
        _sink = sink;
        _options = options;
        _tileWidth = descriptor ? descriptor.tileWidth : 0;
        _tileHeight = descriptor ? descriptor.tileHeight : 0;

        struct kmtl_rp_color_attach colors[KMTL_MAX_COLOR_ATTACHMENTS];
        memset(colors, 0, sizeof(colors));
        uint32_t maxColorIdx = 0;
        if (descriptor) {
            MTLRenderPassColorAttachmentDescriptorArray *arr = descriptor.colorAttachments;
            for (uint32_t i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS; i++) {
                MTLRenderPassColorAttachmentDescriptor *ca = [arr kidoPeekAtIndex:i];
                if (!ca || !ca.texture || ![ca.texture isKindOfClass:[KidoMTLTexture class]])
                    continue;
                KidoMTLTexture *tex = (KidoMTLTexture *)ca.texture;
                _sink.retainObj(_sink.ctx, tex);
                colors[i].tex_handle = [tex kidoHandle];
                colors[i].level = (uint32_t)ca.level;
                colors[i].slice = (uint32_t)ca.slice;
                colors[i].depth_plane = (uint32_t)ca.depthPlane;
                colors[i].load_action = (uint16_t)ca.loadAction;
                colors[i].store_action = (uint16_t)ca.storeAction;
                colors[i].store_action_options = (uint32_t)ca.storeActionOptions;
                MTLClearColor cc = ca.clearColor;
                colors[i].clear_r = cc.red;
                colors[i].clear_g = cc.green;
                colors[i].clear_b = cc.blue;
                colors[i].clear_a = cc.alpha;
                if (ca.resolveTexture && [ca.resolveTexture isKindOfClass:[KidoMTLTexture class]]) {
                    KidoMTLTexture *rt = (KidoMTLTexture *)ca.resolveTexture;
                    _sink.retainObj(_sink.ctx, rt);
                    colors[i].resolve_tex_handle = [rt kidoHandle];
                    colors[i].resolve_level = (uint32_t)ca.resolveLevel;
                    colors[i].resolve_slice = (uint32_t)ca.resolveSlice;
                    colors[i].resolve_depth_plane = (uint32_t)ca.resolveDepthPlane;
                }
                maxColorIdx = i + 1u;
            }
        }

        struct kmtl_cmd_begin_render_pass cmd;
        memset(&cmd, 0, sizeof(cmd));
        size_t extraLen = (size_t)maxColorIdx * sizeof(struct kmtl_rp_color_attach);
        cmd.hdr.op = KMTL_CMD_BEGIN_RENDER_PASS;
        cmd.hdr.flags = 0;
        cmd.hdr.size = (uint32_t)(sizeof(cmd) + extraLen);
        cmd.color_count = maxColorIdx;
        if (descriptor) {
            cmd.rt_width = (uint32_t)descriptor.renderTargetWidth;
            cmd.rt_height = (uint32_t)descriptor.renderTargetHeight;
            cmd.rt_array_length = (uint32_t)descriptor.renderTargetArrayLength;
            cmd.default_sample_count = (uint32_t)descriptor.defaultRasterSampleCount;

            MTLRenderPassDepthAttachmentDescriptor *da = [descriptor kidoPeekDepthAttachment];
            if (da && da.texture && [da.texture isKindOfClass:[KidoMTLTexture class]]) {
                KidoMTLTexture *dtex = (KidoMTLTexture *)da.texture;
                _sink.retainObj(_sink.ctx, dtex);
                cmd.depth.tex_handle = [dtex kidoHandle];
                cmd.depth.level = (uint32_t)da.level;
                cmd.depth.slice = (uint32_t)da.slice;
                cmd.depth.depth_plane = (uint32_t)da.depthPlane;
                cmd.depth.load_action = (uint16_t)da.loadAction;
                cmd.depth.store_action = (uint16_t)da.storeAction;
                cmd.depth.resolve_filter = (uint32_t)da.depthResolveFilter;
                cmd.depth.clear_depth = da.clearDepth;
                if (da.resolveTexture && [da.resolveTexture isKindOfClass:[KidoMTLTexture class]]) {
                    KidoMTLTexture *rt = (KidoMTLTexture *)da.resolveTexture;
                    _sink.retainObj(_sink.ctx, rt);
                    cmd.depth.resolve_tex_handle = [rt kidoHandle];
                    cmd.depth.resolve_level = (uint32_t)da.resolveLevel;
                    cmd.depth.resolve_slice = (uint32_t)da.resolveSlice;
                    cmd.depth.resolve_depth_plane = (uint32_t)da.resolveDepthPlane;
                }
            }

            MTLRenderPassStencilAttachmentDescriptor *sa = [descriptor kidoPeekStencilAttachment];
            if (sa && sa.texture && [sa.texture isKindOfClass:[KidoMTLTexture class]]) {
                KidoMTLTexture *stex = (KidoMTLTexture *)sa.texture;
                _sink.retainObj(_sink.ctx, stex);
                cmd.stencil.tex_handle = [stex kidoHandle];
                cmd.stencil.level = (uint32_t)sa.level;
                cmd.stencil.slice = (uint32_t)sa.slice;
                cmd.stencil.depth_plane = (uint32_t)sa.depthPlane;
                cmd.stencil.load_action = (uint16_t)sa.loadAction;
                cmd.stencil.store_action = (uint16_t)sa.storeAction;
                cmd.stencil.resolve_filter = (uint32_t)sa.stencilResolveFilter;
                cmd.stencil.clear_stencil = sa.clearStencil;
                if (sa.resolveTexture && [sa.resolveTexture isKindOfClass:[KidoMTLTexture class]]) {
                    KidoMTLTexture *rt = (KidoMTLTexture *)sa.resolveTexture;
                    _sink.retainObj(_sink.ctx, rt);
                    cmd.stencil.resolve_tex_handle = [rt kidoHandle];
                    cmd.stencil.resolve_level = (uint32_t)sa.resolveLevel;
                    cmd.stencil.resolve_slice = (uint32_t)sa.resolveSlice;
                    cmd.stencil.resolve_depth_plane = (uint32_t)sa.resolveDepthPlane;
                }
            }
        }

        if (extraLen > 0)
            _sink.appendCmdExtra(_sink.ctx, &cmd, sizeof(cmd), colors, extraLen);
        else
            _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
    }
    return self;
}

- (void)dealloc
{
    if (!_ended)
        [self endEncoding];
    KMTL4_RELEASE(_colorAttachmentMap);
    KMTL4_RELEASE(_vtxArgTable);
    KMTL4_RELEASE(_fragArgTable);
    KMTL4_RELEASE(_label);
    KMTL4_RELEASE(_device);
    KMTL4_SUPER_DEALLOC();
}

- (id<MTL4CommandBuffer>)commandBuffer { return _ended ? nil : _cmdBuf; }
- (NSUInteger)tileWidth { return _tileWidth; }
- (NSUInteger)tileHeight { return _tileHeight; }

- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label
{
    if (_label != label) {
        KMTL4_RELEASE(_label);
        _label = [label copy];
    }
}

/* --- Pipeline & Rasterizer State (Dirty-Deduplicated) --- */

- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)pipelineState
{
    if (_ended || ![pipelineState isKindOfClass:[KidoMTLRenderPipelineState class]])
        return;
    KidoMTLRenderPipelineState *pso = (KidoMTLRenderPipelineState *)pipelineState;
    uint64_t h = [pso kidoHandle];
    if (h == _boundPipelineHandle)
        return;
    _boundPipelineHandle = h;
    _sink.retainObj(_sink.ctx, pso);
    struct kmtl_cmd_set_state cmd;
    cmd.hdr.op = KMTL_CMD_SET_RENDER_PIPELINE;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.state_handle = h;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)setDepthStencilState:(id<MTLDepthStencilState>)depthStencilState
{
    if (_ended)
        return;
    uint64_t h = 0;
    if (depthStencilState) {
        if (![depthStencilState isKindOfClass:[KidoMTLDepthStencilState class]])
            return;
        h = [(KidoMTLDepthStencilState *)depthStencilState kidoHandle];
    }
    if (_hasDepthStencil && _boundDepthStencilHandle == h)
        return;
    _hasDepthStencil = YES;
    _boundDepthStencilHandle = h;
    if (depthStencilState)
        _sink.retainObj(_sink.ctx, depthStencilState);
    struct kmtl_cmd_set_state cmd;
    cmd.hdr.op = KMTL_CMD_SET_DEPTH_STENCIL_STATE;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.state_handle = h;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)setViewport:(MTLViewport)viewport
{
    if (_ended)
        return;
    if (_hasViewport && memcmp(&_lastViewport, &viewport, sizeof(viewport)) == 0)
        return;
    _hasViewport = YES;
    _lastViewport = viewport;
    struct kmtl_cmd_set_viewport cmd;
    cmd.hdr.op = KMTL_CMD_SET_VIEWPORT;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.vp.origin_x = viewport.originX;
    cmd.vp.origin_y = viewport.originY;
    cmd.vp.width = viewport.width;
    cmd.vp.height = viewport.height;
    cmd.vp.znear = viewport.znear;
    cmd.vp.zfar = viewport.zfar;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)setViewports:(const MTLViewport *)viewports count:(NSUInteger)count
{
    if (_ended || !viewports || count == 0 || count > KMTL_MAX_VIEWPORTS)
        return;
    if (count == 1) {
        [self setViewport:viewports[0]];
        return;
    }
    _hasViewport = NO;
    struct kmtl_viewport_data vps[KMTL_MAX_VIEWPORTS];
    for (NSUInteger i = 0; i < count; i++) {
        vps[i].origin_x = viewports[i].originX;
        vps[i].origin_y = viewports[i].originY;
        vps[i].width = viewports[i].width;
        vps[i].height = viewports[i].height;
        vps[i].znear = viewports[i].znear;
        vps[i].zfar = viewports[i].zfar;
    }
    size_t extraLen = count * sizeof(struct kmtl_viewport_data);
    struct kmtl_cmd_set_viewports cmd;
    cmd.hdr.op = KMTL_CMD_SET_VIEWPORTS;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)(sizeof(cmd) + extraLen);
    cmd.count = (uint32_t)count;
    cmd.reserved = 0;
    _sink.appendCmdExtra(_sink.ctx, &cmd, sizeof(cmd), vps, extraLen);
}

- (void)setScissorRect:(MTLScissorRect)rect
{
    if (_ended)
        return;
    if (_hasScissor && memcmp(&_lastScissor, &rect, sizeof(rect)) == 0)
        return;
    _hasScissor = YES;
    _lastScissor = rect;
    struct kmtl_cmd_set_scissor cmd;
    cmd.hdr.op = KMTL_CMD_SET_SCISSOR_RECT;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.rect.x = (uint64_t)rect.x;
    cmd.rect.y = (uint64_t)rect.y;
    cmd.rect.width = (uint64_t)rect.width;
    cmd.rect.height = (uint64_t)rect.height;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)setScissorRects:(const MTLScissorRect *)scissorRects count:(NSUInteger)count
{
    if (_ended || !scissorRects || count == 0 || count > KMTL_MAX_SCISSORS)
        return;
    if (count == 1) {
        [self setScissorRect:scissorRects[0]];
        return;
    }
    _hasScissor = NO;
    struct kmtl_scissor_data scs[KMTL_MAX_SCISSORS];
    for (NSUInteger i = 0; i < count; i++) {
        scs[i].x = (uint64_t)scissorRects[i].x;
        scs[i].y = (uint64_t)scissorRects[i].y;
        scs[i].width = (uint64_t)scissorRects[i].width;
        scs[i].height = (uint64_t)scissorRects[i].height;
    }
    size_t extraLen = count * sizeof(struct kmtl_scissor_data);
    struct kmtl_cmd_set_scissors cmd;
    cmd.hdr.op = KMTL_CMD_SET_SCISSOR_RECTS;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)(sizeof(cmd) + extraLen);
    cmd.count = (uint32_t)count;
    cmd.reserved = 0;
    _sink.appendCmdExtra(_sink.ctx, &cmd, sizeof(cmd), scs, extraLen);
}

- (void)setCullMode:(MTLCullMode)cullMode
{
    if (_ended)
        return;
    if (_hasCullMode && _cullMode == cullMode)
        return;
    _hasCullMode = YES;
    _cullMode = cullMode;
    struct kmtl_cmd_set_u32 cmd;
    cmd.hdr.op = KMTL_CMD_SET_CULL_MODE;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.value = (uint32_t)cullMode;
    cmd.aux = 0;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)setFrontFacingWinding:(MTLWinding)frontFacingWinding
{
    if (_ended)
        return;
    if (_hasWinding && _winding == frontFacingWinding)
        return;
    _hasWinding = YES;
    _winding = frontFacingWinding;
    struct kmtl_cmd_set_u32 cmd;
    cmd.hdr.op = KMTL_CMD_SET_FRONT_FACING_WINDING;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.value = (uint32_t)frontFacingWinding;
    cmd.aux = 0;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)setTriangleFillMode:(MTLTriangleFillMode)fillMode
{
    if (_ended)
        return;
    if (_hasFillMode && _fillMode == fillMode)
        return;
    _hasFillMode = YES;
    _fillMode = fillMode;
    struct kmtl_cmd_set_u32 cmd;
    cmd.hdr.op = KMTL_CMD_SET_TRIANGLE_FILL_MODE;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.value = (uint32_t)fillMode;
    cmd.aux = 0;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)setDepthClipMode:(MTLDepthClipMode)depthClipMode
{
    if (_ended)
        return;
    if (_hasDepthClip && _depthClip == depthClipMode)
        return;
    _hasDepthClip = YES;
    _depthClip = depthClipMode;
    struct kmtl_cmd_set_u32 cmd;
    cmd.hdr.op = KMTL_CMD_SET_DEPTH_CLIP_MODE;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.value = (uint32_t)depthClipMode;
    cmd.aux = 0;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)setDepthBias:(float)depthBias slopeScale:(float)slopeScale clamp:(float)clamp
{
    if (_ended)
        return;
    if (_hasDepthBias && _depthBias == depthBias && _slopeScale == slopeScale && _depthClamp == clamp)
        return;
    _hasDepthBias = YES;
    _depthBias = depthBias;
    _slopeScale = slopeScale;
    _depthClamp = clamp;
    struct kmtl_cmd_set_depth_bias cmd;
    cmd.hdr.op = KMTL_CMD_SET_DEPTH_BIAS;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.depth_bias = depthBias;
    cmd.slope_scale = slopeScale;
    cmd.clamp = clamp;
    cmd.reserved = 0;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)setDepthTestMinBound:(float)minBound maxBound:(float)maxBound
{
    (void)minBound;
    (void)maxBound;
}

- (void)setStencilReferenceValue:(uint32_t)referenceValue
{
    if (_ended)
        return;
    if (_hasStencilRef && _frontStencilRef == referenceValue && _backStencilRef == referenceValue)
        return;
    _hasStencilRef = YES;
    _frontStencilRef = referenceValue;
    _backStencilRef = referenceValue;
    struct kmtl_cmd_set_u32 cmd;
    cmd.hdr.op = KMTL_CMD_SET_STENCIL_REF;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.value = referenceValue;
    cmd.aux = referenceValue;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)setStencilFrontReferenceValue:(uint32_t)frontReferenceValue
                   backReferenceValue:(uint32_t)backReferenceValue
{
    if (_ended)
        return;
    if (_hasStencilRef && _frontStencilRef == frontReferenceValue && _backStencilRef == backReferenceValue)
        return;
    _hasStencilRef = YES;
    _frontStencilRef = frontReferenceValue;
    _backStencilRef = backReferenceValue;
    struct kmtl_cmd_set_u32 cmd;
    cmd.hdr.op = KMTL_CMD_SET_STENCIL_REF;
    cmd.hdr.flags = kMTL4StencilSepFaces;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.value = frontReferenceValue;
    cmd.aux = backReferenceValue;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)setBlendColorRed:(float)red green:(float)green blue:(float)blue alpha:(float)alpha
{
    if (_ended)
        return;
    if (_hasBlendColor && _blendR == red && _blendG == green && _blendB == blue && _blendA == alpha)
        return;
    _hasBlendColor = YES;
    _blendR = red;
    _blendG = green;
    _blendB = blue;
    _blendA = alpha;
    struct kmtl_cmd_set_blend_color cmd;
    cmd.hdr.op = KMTL_CMD_SET_BLEND_COLOR;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.r = red;
    cmd.g = green;
    cmd.b = blue;
    cmd.a = alpha;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)setColorStoreAction:(MTLStoreAction)storeAction atIndex:(NSUInteger)colorAttachmentIndex
{
    (void)storeAction; (void)colorAttachmentIndex;
}
- (void)setDepthStoreAction:(MTLStoreAction)storeAction { (void)storeAction; }
- (void)setStencilStoreAction:(MTLStoreAction)storeAction { (void)storeAction; }

- (void)setColorAttachmentMap:(MTLLogicalToPhysicalColorAttachmentMap *)mapping
{
    if (_ended)
        return;
    if (_colorAttachmentMap != mapping) {
        KMTL4_RELEASE(_colorAttachmentMap);
        _colorAttachmentMap = [mapping copy];
    }
}

/* --- Argument Table Binding & Dirty-Bitmask Stage Flushing --- */

- (void)setArgumentTable:(id<MTL4ArgumentTable>)argumentTable atStages:(MTLRenderStages)stages
{
    if (_ended)
        return;
    if (argumentTable && ![argumentTable isKindOfClass:[KidoMTL4ArgumentTable class]])
        return;
    KidoMTL4ArgumentTable *tbl = (KidoMTL4ArgumentTable *)argumentTable;
    if (stages & MTLRenderStageVertex) {
        if (_vtxArgTable != tbl) {
            KMTL4_RELEASE(_vtxArgTable);
            _vtxArgTable = KMTL4_RETAIN(tbl);
        }
    }
    if (stages & MTLRenderStageFragment) {
        if (_fragArgTable != tbl) {
            KMTL4_RELEASE(_fragArgTable);
            _fragArgTable = KMTL4_RETAIN(tbl);
        }
    }
}

- (void)kidoFlushStageTable:(KidoMTL4ArgumentTable *)tbl
                     isFrag:(BOOL)isFrag
               emittedTable:(KMTL_UNSAFE KidoMTL4ArgumentTable **)pEmittedTbl
                 emittedGen:(uint64_t *)pEmittedGen
              emittedBufGen:(uint64_t *)pEmittedBufGen
              emittedTexGen:(uint64_t *)pEmittedTexGen
             emittedSampGen:(uint64_t *)pEmittedSampGen
             emittedBufMask:(uint32_t *)pBufMask
          emittedBufHandles:(uint64_t *)bufHandles
          emittedBufOffsets:(uint64_t *)bufOffsets
             emittedTexMask:(uint64_t *)texMask
          emittedTexHandles:(uint64_t *)texHandles
            emittedSampMask:(uint16_t *)pSampMask
         emittedSampHandles:(uint64_t *)sampHandles
{
    if (!tbl)
        return;

    uint64_t gen = [tbl kidoGeneration];
    if (*pEmittedTbl == tbl && *pEmittedGen == gen)
        return;

    BOOL sameTable = (*pEmittedTbl == tbl);
    uint16_t opSetBuf = isFrag ? KMTL_CMD_SET_FRAGMENT_BUFFER : KMTL_CMD_SET_VERTEX_BUFFER;
    uint16_t opSetBufOff = isFrag ? KMTL_CMD_SET_FRAGMENT_BUFFER_OFFSET : KMTL_CMD_SET_VERTEX_BUFFER_OFFSET;
    uint16_t opSetTex = isFrag ? KMTL_CMD_SET_FRAGMENT_TEXTURE : KMTL_CMD_SET_VERTEX_TEXTURE;
    uint16_t opSetSamp = isFrag ? KMTL_CMD_SET_FRAGMENT_SAMPLER : KMTL_CMD_SET_VERTEX_SAMPLER;

    uint64_t bGen = [tbl kidoBufGen];
    if (!sameTable || *pEmittedBufGen != bGen) {
        const KidoMTL4ArgBufSlot *slots = [tbl kidoBufferSlots];
        uint32_t mask = [tbl kidoBufBoundMask] | *pBufMask;
        while (mask != 0) {
            uint32_t idx = (uint32_t)__builtin_ctz(mask);
            mask &= mask - 1u;
            uint32_t bit = (1u << idx);
            uint64_t wantH = (slots[idx].kind != KMTL4_SLOT_NONE) ? slots[idx].handle : 0ULL;
            uint64_t wantOff = (wantH != 0) ? slots[idx].offset : 0ULL;
            BOOL wasBound = (*pBufMask & bit) != 0;
            if (wasBound && bufHandles[idx] == wantH && bufOffsets[idx] == wantOff)
                continue;
            if (wasBound && wantH != 0 && bufHandles[idx] == wantH) {
                struct kmtl_cmd_set_buffer_offset ocmd;
                ocmd.hdr.op = opSetBufOff;
                ocmd.hdr.flags = 0;
                ocmd.hdr.size = (uint32_t)sizeof(ocmd);
                ocmd.index = idx;
                ocmd.reserved = 0;
                ocmd.offset = wantOff;
                _sink.appendCmd(_sink.ctx, &ocmd, sizeof(ocmd));
                bufOffsets[idx] = wantOff;
            } else {
                struct kmtl_cmd_set_buffer bcmd;
                bcmd.hdr.op = opSetBuf;
                bcmd.hdr.flags = 0;
                bcmd.hdr.size = (uint32_t)sizeof(bcmd);
                bcmd.index = idx;
                bcmd.reserved = 0;
                bcmd.buf_handle = wantH;
                bcmd.offset = wantOff;
                _sink.appendCmd(_sink.ctx, &bcmd, sizeof(bcmd));
                bufHandles[idx] = wantH;
                bufOffsets[idx] = wantOff;
                if (wantH != 0)
                    *pBufMask |= bit;
                else
                    *pBufMask &= ~bit;
            }
        }
        *pEmittedBufGen = bGen;
    }

    uint64_t tGen = [tbl kidoTexGen];
    if (!sameTable || *pEmittedTexGen != tGen) {
        const uint64_t *tHandles = [tbl kidoTextureHandles];
        uint64_t masks[2] = {
            [tbl kidoTexBoundMaskLow] | texMask[0],
            [tbl kidoTexBoundMaskHigh] | texMask[1],
        };
        for (uint32_t w = 0; w < 2u; w++) {
            uint64_t m = masks[w];
            while (m != 0) {
                uint32_t bitIdx = (uint32_t)__builtin_ctzll(m);
                m &= m - 1ULL;
                uint32_t idx = (w << 6) | bitIdx;
                uint64_t bit = (1ULL << bitIdx);
                uint64_t wantH = tHandles[idx];
                BOOL wasBound = (texMask[w] & bit) != 0;
                if (wasBound && texHandles[idx] == wantH)
                    continue;
                if (!wasBound && wantH == 0)
                    continue;
                struct kmtl_cmd_set_texture tcmd;
                tcmd.hdr.op = opSetTex;
                tcmd.hdr.flags = 0;
                tcmd.hdr.size = (uint32_t)sizeof(tcmd);
                tcmd.index = idx;
                tcmd.reserved = 0;
                tcmd.tex_handle = wantH;
                _sink.appendCmd(_sink.ctx, &tcmd, sizeof(tcmd));
                texHandles[idx] = wantH;
                if (wantH != 0)
                    texMask[w] |= bit;
                else
                    texMask[w] &= ~bit;
            }
        }
        *pEmittedTexGen = tGen;
    }

    uint64_t sGen = [tbl kidoSampGen];
    if (!sameTable || *pEmittedSampGen != sGen) {
        const uint64_t *sHandles = [tbl kidoSamplerHandles];
        uint32_t mask = (uint32_t)[tbl kidoSampBoundMask] | (uint32_t)*pSampMask;
        while (mask != 0) {
            uint32_t idx = (uint32_t)__builtin_ctz(mask);
            mask &= mask - 1u;
            uint16_t bit = (uint16_t)(1u << idx);
            uint64_t wantH = sHandles[idx];
            BOOL wasBound = (*pSampMask & bit) != 0;
            if (wasBound && sampHandles[idx] == wantH)
                continue;
            if (!wasBound && wantH == 0)
                continue;
            struct kmtl_cmd_set_sampler scmd;
            scmd.hdr.op = opSetSamp;
            scmd.hdr.flags = 0;
            scmd.hdr.size = (uint32_t)sizeof(scmd);
            scmd.index = idx;
            scmd.flags = 0;
            scmd.sampler_handle = wantH;
            scmd.lod_min = 0.0f;
            scmd.lod_max = 0.0f;
            _sink.appendCmd(_sink.ctx, &scmd, sizeof(scmd));
            sampHandles[idx] = wantH;
            if (wantH != 0)
                *pSampMask |= bit;
            else
                *pSampMask &= (uint16_t)~bit;
        }
        *pEmittedSampGen = sGen;
    }

    *pEmittedTbl = tbl;
    *pEmittedGen = gen;
}

- (void)kidoFlushRenderArgumentTables
{
    if (_vtxArgTable) {
        [self kidoFlushStageTable:_vtxArgTable
                           isFrag:NO
                     emittedTable:&_emittedVtxTable
                       emittedGen:&_emittedVtxGen
                    emittedBufGen:&_emittedVtxBufGen
                    emittedTexGen:&_emittedVtxTexGen
                   emittedSampGen:&_emittedVtxSampGen
                   emittedBufMask:&_emittedVtxBufMask
                emittedBufHandles:_emittedVtxBufHandle
                emittedBufOffsets:_emittedVtxBufOffset
                   emittedTexMask:_emittedVtxTexMask
                emittedTexHandles:_emittedVtxTexHandle
                  emittedSampMask:&_emittedVtxSampMask
               emittedSampHandles:_emittedVtxSampHandle];
    }
    if (_fragArgTable) {
        [self kidoFlushStageTable:_fragArgTable
                           isFrag:YES
                     emittedTable:&_emittedFragTable
                       emittedGen:&_emittedFragGen
                    emittedBufGen:&_emittedFragBufGen
                    emittedTexGen:&_emittedFragTexGen
                   emittedSampGen:&_emittedFragSampGen
                   emittedBufMask:&_emittedFragBufMask
                emittedBufHandles:_emittedFragBufHandle
                emittedBufOffsets:_emittedFragBufOffset
                   emittedTexMask:_emittedFragTexMask
                emittedTexHandles:_emittedFragTexHandle
                  emittedSampMask:&_emittedFragSampMask
               emittedSampHandles:_emittedFragSampHandle];
    }
}

/* --- Draw Calls --- */

- (void)drawPrimitives:(MTLPrimitiveType)primitiveType
           vertexStart:(NSUInteger)vertexStart
           vertexCount:(NSUInteger)vertexCount
         instanceCount:(NSUInteger)instanceCount
          baseInstance:(NSUInteger)baseInstance
{
    if (_ended || instanceCount == 0)
        return;
    [self kidoFlushRenderArgumentTables];
    struct kmtl_cmd_draw_primitives cmd;
    cmd.hdr.op = KMTL_CMD_DRAW_PRIMITIVES;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.primitive_type = (uint32_t)primitiveType;
    cmd.reserved = 0;
    cmd.vertex_start = (uint64_t)vertexStart;
    cmd.vertex_count = (uint64_t)vertexCount;
    cmd.instance_count = (uint64_t)instanceCount;
    cmd.base_instance = (uint64_t)baseInstance;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)drawPrimitives:(MTLPrimitiveType)primitiveType
           vertexStart:(NSUInteger)vertexStart
           vertexCount:(NSUInteger)vertexCount
         instanceCount:(NSUInteger)instanceCount
{
    [self drawPrimitives:primitiveType vertexStart:vertexStart vertexCount:vertexCount
           instanceCount:instanceCount baseInstance:0];
}

- (void)drawPrimitives:(MTLPrimitiveType)primitiveType
           vertexStart:(NSUInteger)vertexStart
           vertexCount:(NSUInteger)vertexCount
{
    [self drawPrimitives:primitiveType vertexStart:vertexStart vertexCount:vertexCount
           instanceCount:1 baseInstance:0];
}

- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType
                   indexCount:(NSUInteger)indexCount
                    indexType:(MTLIndexType)indexType
                  indexBuffer:(MTLGPUAddress)indexBuffer
            indexBufferLength:(NSUInteger)indexBufferLength
                instanceCount:(NSUInteger)instanceCount
                   baseVertex:(NSInteger)baseVertex
                 baseInstance:(NSUInteger)baseInstance
{
    if (_ended || instanceCount == 0 || indexBuffer == 0)
        return;
    NSUInteger elemAlign = (indexType == MTLIndexTypeUInt16) ? 2u : 4u;
    if ((indexBuffer & (uint64_t)(elemAlign - 1u)) != 0 ||
        (indexBufferLength & (elemAlign - 1u)) != 0)
        return;

    uint64_t idxHandle = 0;
    uint64_t idxOffset = 0;
    KidoMTLBuffer *ncBuf = nil;
    if (![_device kidoResolveGPUAddress:indexBuffer outHandle:&idxHandle outOffset:&idxOffset outNoCopyBuf:&ncBuf])
        return;
    if (ncBuf)
        _sink.recordSyncIn(_sink.ctx, ncBuf);

    [self kidoFlushRenderArgumentTables];

    struct kmtl_cmd_draw_indexed cmd;
    cmd.hdr.op = KMTL_CMD_DRAW_INDEXED_PRIMITIVES;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.primitive_type = (uint32_t)primitiveType;
    cmd.index_type = (uint32_t)indexType;
    cmd.index_count = (uint64_t)indexCount;
    cmd.index_buf_handle = idxHandle;
    cmd.index_buf_offset = idxOffset;
    cmd.instance_count = (uint64_t)instanceCount;
    cmd.base_vertex = (int64_t)baseVertex;
    cmd.base_instance = (uint64_t)baseInstance;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType
                   indexCount:(NSUInteger)indexCount
                    indexType:(MTLIndexType)indexType
                  indexBuffer:(MTLGPUAddress)indexBuffer
            indexBufferLength:(NSUInteger)indexBufferLength
                instanceCount:(NSUInteger)instanceCount
{
    [self drawIndexedPrimitives:primitiveType indexCount:indexCount indexType:indexType
                    indexBuffer:indexBuffer indexBufferLength:indexBufferLength
                  instanceCount:instanceCount baseVertex:0 baseInstance:0];
}

- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType
                   indexCount:(NSUInteger)indexCount
                    indexType:(MTLIndexType)indexType
                  indexBuffer:(MTLGPUAddress)indexBuffer
            indexBufferLength:(NSUInteger)indexBufferLength
{
    [self drawIndexedPrimitives:primitiveType indexCount:indexCount indexType:indexType
                    indexBuffer:indexBuffer indexBufferLength:indexBufferLength
                  instanceCount:1 baseVertex:0 baseInstance:0];
}

- (void)drawPrimitives:(MTLPrimitiveType)primitiveType
        indirectBuffer:(MTLGPUAddress)indirectBuffer
{
    if (_ended || indirectBuffer == 0 || (indirectBuffer & 3ULL) != 0)
        return;
    uint64_t indHandle = 0;
    uint64_t indOffset = 0;
    KidoMTLBuffer *ncBuf = nil;
    if (![_device kidoResolveGPUAddress:indirectBuffer outHandle:&indHandle outOffset:&indOffset outNoCopyBuf:&ncBuf])
        return;
    if (ncBuf)
        _sink.recordSyncIn(_sink.ctx, ncBuf);

    [self kidoFlushRenderArgumentTables];

    struct kmtl_cmd_draw_indirect cmd;
    cmd.hdr.op = KMTL_CMD_DRAW_PRIMITIVES_INDIRECT;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.primitive_type = (uint32_t)primitiveType;
    cmd.reserved = 0;
    cmd.buf_handle = indHandle;
    cmd.buf_offset = indOffset;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType
                    indexType:(MTLIndexType)indexType
                  indexBuffer:(MTLGPUAddress)indexBuffer
            indexBufferLength:(NSUInteger)indexBufferLength
               indirectBuffer:(MTLGPUAddress)indirectBuffer
{
    if (_ended || indexBuffer == 0 || indirectBuffer == 0 || (indirectBuffer & 3ULL) != 0)
        return;
    NSUInteger elemAlign = (indexType == MTLIndexTypeUInt16) ? 2u : 4u;
    if ((indexBuffer & (uint64_t)(elemAlign - 1u)) != 0 ||
        (indexBufferLength & (elemAlign - 1u)) != 0)
        return;

    uint64_t idxHandle = 0, idxOffset = 0;
    uint64_t indHandle = 0, indOffset = 0;
    KidoMTLBuffer *ncIdx = nil, *ncInd = nil;
    if (![_device kidoResolveGPUAddress:indexBuffer outHandle:&idxHandle outOffset:&idxOffset outNoCopyBuf:&ncIdx])
        return;
    if (![_device kidoResolveGPUAddress:indirectBuffer outHandle:&indHandle outOffset:&indOffset outNoCopyBuf:&ncInd])
        return;
    if (ncIdx)
        _sink.recordSyncIn(_sink.ctx, ncIdx);
    if (ncInd)
        _sink.recordSyncIn(_sink.ctx, ncInd);

    [self kidoFlushRenderArgumentTables];

    struct kmtl_cmd_draw_indexed_indirect cmd;
    cmd.hdr.op = KMTL_CMD_DRAW_INDEXED_PRIMITIVES_INDIRECT;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.primitive_type = (uint32_t)primitiveType;
    cmd.index_type = (uint32_t)indexType;
    cmd.index_buf_handle = idxHandle;
    cmd.index_buf_offset = idxOffset;
    cmd.indirect_buf_handle = indHandle;
    cmd.indirect_buf_offset = indOffset;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

/* --- Synchronization & Debug Markers --- */

- (void)kidoEmitRenderBarrierAfter:(MTLStages)afterStages
                            before:(MTLStages)beforeStages
                             scope:(MTLBarrierScope)scope
{
    if (_ended)
        return;
    uint32_t validScope = (uint32_t)(scope & (MTLBarrierScope)kMTL4RenderBarrierMask);
    if (validScope == 0)
        return;
    uint32_t afterR = (uint32_t)(afterStages & (MTLStages)kMTL4RenderStagesMask);
    uint32_t beforeR = (uint32_t)(beforeStages & (MTLStages)kMTL4RenderStagesMask);
    if (afterR == 0)
        afterR = (uint32_t)MTLRenderStageFragment;
    if (beforeR == 0)
        beforeR = (uint32_t)MTLRenderStageVertex;

    struct kmtl_cmd_barrier cmd;
    cmd.hdr.op = KMTL_CMD_MEMORY_BARRIER;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.scope = validScope;
    cmd.reserved = (afterR & 0xFFFFu) | ((beforeR & 0xFFFFu) << 16);
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)barrierAfterQueueStages:(MTLStages)afterQueueStages
                   beforeStages:(MTLStages)beforeStages
              visibilityOptions:(MTL4VisibilityOptions)visibilityOptions
{
    MTLBarrierScope scope = (visibilityOptions == MTL4VisibilityOptionNone)
        ? (MTLBarrierScopeBuffers | MTLBarrierScopeTextures)
        : (MTLBarrierScope)kMTL4RenderBarrierMask;
    [self kidoEmitRenderBarrierAfter:afterQueueStages before:beforeStages scope:scope];
}

- (void)barrierAfterStages:(MTLStages)afterStages
         beforeQueueStages:(MTLStages)beforeQueueStages
         visibilityOptions:(MTL4VisibilityOptions)visibilityOptions
{
    MTLBarrierScope scope = (visibilityOptions == MTL4VisibilityOptionNone)
        ? (MTLBarrierScopeBuffers | MTLBarrierScopeTextures)
        : (MTLBarrierScope)kMTL4RenderBarrierMask;
    [self kidoEmitRenderBarrierAfter:afterStages before:beforeQueueStages scope:scope];
}

- (void)barrierAfterEncoderStages:(MTLStages)afterEncoderStages
              beforeEncoderStages:(MTLStages)beforeEncoderStages
                visibilityOptions:(MTL4VisibilityOptions)visibilityOptions
{
    MTLBarrierScope scope = (visibilityOptions == MTL4VisibilityOptionNone)
        ? (MTLBarrierScopeBuffers | MTLBarrierScopeTextures)
        : (MTLBarrierScope)kMTL4RenderBarrierMask;
    [self kidoEmitRenderBarrierAfter:afterEncoderStages before:beforeEncoderStages scope:scope];
}

- (void)barrierAfterQueueStages:(MTLStages)afterQueueStages
                   beforeStages:(MTLStages)beforeStages
{
    [self kidoEmitRenderBarrierAfter:afterQueueStages
                              before:beforeStages
                               scope:(MTLBarrierScope)kMTL4RenderBarrierMask];
}

- (void)textureBarrier
{
    [self kidoEmitRenderBarrierAfter:MTLStageFragment
                              before:MTLStageVertex
                               scope:(MTLBarrierScopeTextures | MTLBarrierScopeRenderTargets)];
}

- (void)updateFence:(id<MTLFence>)fence afterEncoderStages:(MTLStages)afterEncoderStages
{
    (void)fence; (void)afterEncoderStages;
}

- (void)waitForFence:(id<MTLFence>)fence beforeEncoderStages:(MTLStages)beforeEncoderStages
{
    (void)fence; (void)beforeEncoderStages;
}

- (void)insertSplit {}
- (void)addProtectedContentBarrier {}
- (void)flushCompressionMetadata {}
- (void)insertDebugSignpost:(NSString *)string { (void)string; }
- (void)pushDebugGroup:(NSString *)string { (void)string; }
- (void)popDebugGroup {}

- (void)endEncoding
{
    if (_ended)
        return;
    _ended = YES;
    struct kmtl_cmd_hdr hdr;
    hdr.op = KMTL_CMD_END_ENCODER;
    hdr.flags = 0;
    hdr.size = (uint32_t)sizeof(hdr);
    _sink.appendCmd(_sink.ctx, &hdr, sizeof(hdr));
    if (_sink.markEncoderEnded)
        _sink.markEncoderEnded(_sink.ctx, self);
}

@end
