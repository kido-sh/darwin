/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMTLRender.h"
#import "KidoVirtioMTLDevice.h"
#import "KidoVirtioMTLResources.h"
#import "KidoVirtioMTLTexture.h"
#include <stdlib.h>
#include <string.h>

@interface NSObject (KidoVirtioMTLRenderPassSPI)
- (id)colorAttachments;
- (id)depthAttachment;
- (id)stencilAttachment;
- (id)visibilityResultBuffer;
- (id)objectAtIndexedSubscript:(NSUInteger)idx;
- (id)texture;
- (id)resolveTexture;
- (NSUInteger)level;
- (NSUInteger)slice;
- (NSUInteger)depthPlane;
- (NSUInteger)resolveLevel;
- (NSUInteger)resolveSlice;
- (NSUInteger)resolveDepthPlane;
- (NSUInteger)loadAction;
- (NSUInteger)storeAction;
- (NSUInteger)storeActionOptions;
- (MTLClearColor)clearColor;
- (double)clearDepth;
- (uint32_t)clearStencil;
- (NSUInteger)depthResolveFilter;
- (NSUInteger)stencilResolveFilter;
- (NSUInteger)renderTargetWidth;
- (NSUInteger)renderTargetHeight;
- (NSUInteger)renderTargetArrayLength;
- (NSUInteger)defaultRasterSampleCount;
@end

/* --- KidoVirtioMTLCommandBuffer (KidoVirtioMTLRenderPass) --- */

@implementation KidoVirtioMTLCommandBuffer (KidoVirtioMTLRenderPass)

- (void)kidoPrepareRenderAttachmentTexture:(id)tex
                                     level:(NSUInteger)level
                                     slice:(NSUInteger)slice
                                depthPlane:(NSUInteger)depthPlane
                            resolveTexture:(id)rtex
                              resolveLevel:(NSUInteger)rLevel
                              resolveSlice:(NSUInteger)rSlice
                         resolveDepthPlane:(NSUInteger)rDepthPlane
                                loadAction:(NSUInteger)loadAct
                               storeAction:(NSUInteger)storeAct
                              syncedLinear:(NSMutableArray *)syncedLinear
                               dirtyLinear:(NSMutableArray *)dirtyLinear
{
    BOOL storesTex = (storeAct != 0u && storeAct != 2u);
    BOOL resolvesTex = (rtex != nil && (storeAct == 2u || storeAct == 3u || storeAct == 4u));

    if (tex && [tex isKindOfClass:[KidoVirtioMTLTexture class]]) {
        KidoVirtioMTLTexture *kt = (KidoVirtioMTLTexture *)tex;
        if (loadAct == 1u) {
            [self kidoSyncIOSurfaceTextureForRead:kt];
        } else if (loadAct == 2u) {
            [self kidoRecordIOSurfaceGPUWritten:kt];
        }
        if (storesTex)
            [self kidoMarkIOSurfaceTextureWritten:kt];

        KidoVirtioMTLTexture *linRoot = [kt kidoLinearAliasRoot];
        if (linRoot) {
            BOOL fullTarget = (kt->_parent == nil &&
                               [linRoot kidoTotalSliceCount] == 1u &&
                               linRoot->_depth <= 1u &&
                               level == 0u && slice == 0u && depthPlane == 0u);
            BOOL needB2T = (loadAct == 1u) || (storesTex && !fullTarget);
            if (needB2T) {
                if (![syncedLinear containsObject:linRoot]) {
                    if ([self kidoEmitLinearTextureSync:linRoot
                                            texToBuffer:NO
                                    insertBeforeEncoder:NO
                                        wrapBlitEncoder:YES]) {
                        [syncedLinear addObject:linRoot];
                    }
                }
            } else if (fullTarget && ![syncedLinear containsObject:linRoot]) {
                [syncedLinear addObject:linRoot];
            }
            if (storesTex && ![dirtyLinear containsObject:linRoot])
                [dirtyLinear addObject:linRoot];
        }
    }

    if (resolvesTex && [rtex isKindOfClass:[KidoVirtioMTLTexture class]]) {
        KidoVirtioMTLTexture *krt = (KidoVirtioMTLTexture *)rtex;
        [self kidoMarkIOSurfaceTextureWritten:krt];
        KidoVirtioMTLTexture *rLinRoot = [krt kidoLinearAliasRoot];
        if (rLinRoot) {
            BOOL fullResolve = (krt->_parent == nil &&
                                [rLinRoot kidoTotalSliceCount] == 1u &&
                                rLinRoot->_depth <= 1u &&
                                rLevel == 0u && rSlice == 0u && rDepthPlane == 0u);
            if (!fullResolve && ![syncedLinear containsObject:rLinRoot]) {
                if ([self kidoEmitLinearTextureSync:rLinRoot
                                        texToBuffer:NO
                                insertBeforeEncoder:NO
                                    wrapBlitEncoder:YES]) {
                    [syncedLinear addObject:rLinRoot];
                }
            } else if (fullResolve && ![syncedLinear containsObject:rLinRoot]) {
                [syncedLinear addObject:rLinRoot];
            }
            if (![dirtyLinear containsObject:rLinRoot])
                [dirtyLinear addObject:rLinRoot];
        }
    }
}

- (BOOL)kidoEncodeBeginRenderPass:(id)renderPassDescriptor
                 outVisibilityBuf:(id *)outVisBuf
              outSyncedLinearTexs:(NSMutableArray *)syncedLinear
               outDirtyLinearTexs:(NSMutableArray *)dirtyLinear
{
    if (outVisBuf)
        *outVisBuf = nil;
    if (_activeEncoder || _status >= MTLCommandBufferStatusCommitted || !renderPassDescriptor)
        return NO;

    struct kmtl_cmd_begin_render_pass rp;
    struct kmtl_rp_color_attach colors[KMTL_MAX_COLOR_ATTACHMENTS];
    memset(&rp, 0, sizeof(rp));
    memset(colors, 0, sizeof(colors));

    id colorArr = KvmGetObj(renderPassDescriptor, @selector(colorAttachments));
    uint32_t colorCount = 0;
    for (uint32_t i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS && colorArr; i++) {
        id ca = [colorArr objectAtIndexedSubscript:i];
        id tex = KvmGetObj(ca, @selector(texture));
        if (!tex)
            continue;
        [self kidoRetainObject:tex];
        id rtex = KvmGetObj(ca, @selector(resolveTexture));
        if (rtex)
            [self kidoRetainObject:rtex];

        NSUInteger level = KvmGetUInt(ca, @selector(level), 0);
        NSUInteger slice = KvmGetUInt(ca, @selector(slice), 0);
        NSUInteger depthPlane = KvmGetUInt(ca, @selector(depthPlane), 0);
        NSUInteger rLevel = KvmGetUInt(ca, @selector(resolveLevel), 0);
        NSUInteger rSlice = KvmGetUInt(ca, @selector(resolveSlice), 0);
        NSUInteger rDepthPlane = KvmGetUInt(ca, @selector(resolveDepthPlane), 0);
        NSUInteger loadAct = KvmGetUInt(ca, @selector(loadAction), 0);
        NSUInteger storeAct = KvmGetUInt(ca, @selector(storeAction), 1);

        [self kidoPrepareRenderAttachmentTexture:tex
                                           level:level
                                           slice:slice
                                      depthPlane:depthPlane
                                  resolveTexture:rtex
                                    resolveLevel:rLevel
                                    resolveSlice:rSlice
                               resolveDepthPlane:rDepthPlane
                                      loadAction:loadAct
                                     storeAction:storeAct
                                    syncedLinear:syncedLinear
                                     dirtyLinear:dirtyLinear];

        struct kmtl_rp_color_attach *dst = &colors[i];
        dst->tex_handle = KvmResourceHandle(tex);
        dst->resolve_tex_handle = KvmResourceHandle(rtex);
        dst->level = (uint32_t)level;
        dst->slice = (uint32_t)slice;
        dst->depth_plane = (uint32_t)depthPlane;
        dst->resolve_level = (uint32_t)rLevel;
        dst->resolve_slice = (uint32_t)rSlice;
        dst->resolve_depth_plane = (uint32_t)rDepthPlane;
        dst->load_action = (uint16_t)loadAct;
        dst->store_action = (uint16_t)storeAct;
        dst->store_action_options = (uint32_t)KvmGetUInt(ca, @selector(storeActionOptions), 0);
        if ([ca respondsToSelector:@selector(clearColor)]) {
            MTLClearColor cc = ((MTLClearColor (*)(id, SEL))objc_msgSend)(ca, @selector(clearColor));
            dst->clear_r = cc.red;
            dst->clear_g = cc.green;
            dst->clear_b = cc.blue;
            dst->clear_a = cc.alpha;
        }
        colorCount = i + 1u;
    }

    id da = KvmGetObj(renderPassDescriptor, @selector(depthAttachment));
    id dtex = KvmGetObj(da, @selector(texture));
    if (dtex) {
        [self kidoRetainObject:dtex];
        id drtex = KvmGetObj(da, @selector(resolveTexture));
        if (drtex)
            [self kidoRetainObject:drtex];
        NSUInteger dLevel = KvmGetUInt(da, @selector(level), 0);
        NSUInteger dSlice = KvmGetUInt(da, @selector(slice), 0);
        NSUInteger dPlane = KvmGetUInt(da, @selector(depthPlane), 0);
        NSUInteger drLevel = KvmGetUInt(da, @selector(resolveLevel), 0);
        NSUInteger drSlice = KvmGetUInt(da, @selector(resolveSlice), 0);
        NSUInteger drPlane = KvmGetUInt(da, @selector(resolveDepthPlane), 0);
        NSUInteger dLoad = KvmGetUInt(da, @selector(loadAction), 2);
        NSUInteger dStore = KvmGetUInt(da, @selector(storeAction), 0);

        [self kidoPrepareRenderAttachmentTexture:dtex
                                           level:dLevel
                                           slice:dSlice
                                      depthPlane:dPlane
                                  resolveTexture:drtex
                                    resolveLevel:drLevel
                                    resolveSlice:drSlice
                               resolveDepthPlane:drPlane
                                      loadAction:dLoad
                                     storeAction:dStore
                                    syncedLinear:syncedLinear
                                     dirtyLinear:dirtyLinear];

        rp.depth.tex_handle = KvmResourceHandle(dtex);
        rp.depth.resolve_tex_handle = KvmResourceHandle(drtex);
        rp.depth.level = (uint32_t)dLevel;
        rp.depth.slice = (uint32_t)dSlice;
        rp.depth.depth_plane = (uint32_t)dPlane;
        rp.depth.load_action = (uint16_t)dLoad;
        rp.depth.store_action = (uint16_t)dStore;
        rp.depth.resolve_filter = (uint32_t)KvmGetUInt(da, @selector(depthResolveFilter), 0);
        if ([da respondsToSelector:@selector(clearDepth)])
            rp.depth.clear_depth = ((double (*)(id, SEL))objc_msgSend)(da, @selector(clearDepth));
        else
            rp.depth.clear_depth = 1.0;
    }

    id sa = KvmGetObj(renderPassDescriptor, @selector(stencilAttachment));
    id stex = KvmGetObj(sa, @selector(texture));
    if (stex) {
        [self kidoRetainObject:stex];
        id srtex = KvmGetObj(sa, @selector(resolveTexture));
        if (srtex)
            [self kidoRetainObject:srtex];
        NSUInteger sLevel = KvmGetUInt(sa, @selector(level), 0);
        NSUInteger sSlice = KvmGetUInt(sa, @selector(slice), 0);
        NSUInteger sPlane = KvmGetUInt(sa, @selector(depthPlane), 0);
        NSUInteger srLevel = KvmGetUInt(sa, @selector(resolveLevel), 0);
        NSUInteger srSlice = KvmGetUInt(sa, @selector(resolveSlice), 0);
        NSUInteger srPlane = KvmGetUInt(sa, @selector(resolveDepthPlane), 0);
        NSUInteger sLoad = KvmGetUInt(sa, @selector(loadAction), 2);
        NSUInteger sStore = KvmGetUInt(sa, @selector(storeAction), 0);

        [self kidoPrepareRenderAttachmentTexture:stex
                                           level:sLevel
                                           slice:sSlice
                                      depthPlane:sPlane
                                  resolveTexture:srtex
                                    resolveLevel:srLevel
                                    resolveSlice:srSlice
                               resolveDepthPlane:srPlane
                                      loadAction:sLoad
                                     storeAction:sStore
                                    syncedLinear:syncedLinear
                                     dirtyLinear:dirtyLinear];

        rp.stencil.tex_handle = KvmResourceHandle(stex);
        rp.stencil.resolve_tex_handle = KvmResourceHandle(srtex);
        rp.stencil.level = (uint32_t)sLevel;
        rp.stencil.slice = (uint32_t)sSlice;
        rp.stencil.depth_plane = (uint32_t)sPlane;
        rp.stencil.load_action = (uint16_t)sLoad;
        rp.stencil.store_action = (uint16_t)sStore;
        rp.stencil.resolve_filter = (uint32_t)KvmGetUInt(sa, @selector(stencilResolveFilter), 0);
        if ([sa respondsToSelector:@selector(clearStencil)])
            rp.stencil.clear_stencil = ((uint32_t (*)(id, SEL))objc_msgSend)(sa, @selector(clearStencil));
    }

    id visBuf = KvmGetObj(renderPassDescriptor, @selector(visibilityResultBuffer));
    if (visBuf) {
        [self kidoRetainObject:visBuf];
        KvmTrackBufferIfNoCopy(self, visBuf);
        if (outVisBuf)
            *outVisBuf = visBuf;
    }

    rp.color_count = colorCount;
    rp.rt_width = (uint32_t)KvmGetUInt(renderPassDescriptor, @selector(renderTargetWidth), 0);
    rp.rt_height = (uint32_t)KvmGetUInt(renderPassDescriptor, @selector(renderTargetHeight), 0);
    rp.rt_array_length = (uint32_t)KvmGetUInt(renderPassDescriptor, @selector(renderTargetArrayLength), 0);
    rp.default_sample_count = (uint32_t)KvmGetUInt(renderPassDescriptor, @selector(defaultRasterSampleCount), 1);

    size_t totalBytes = sizeof(rp) + (size_t)colorCount * sizeof(struct kmtl_rp_color_attach);
    rp.hdr.op = KMTL_CMD_BEGIN_RENDER_PASS;
    rp.hdr.size = (uint32_t)totalBytes;

    _curEncoderStartOffset = _streamLen;
    if (![self kidoAppendBytes:&rp length:sizeof(rp)])
        return NO;
    if (colorCount > 0 &&
        ![self kidoAppendBytes:colors length:(size_t)colorCount * sizeof(struct kmtl_rp_color_attach)])
        return NO;

    _activeEncoder = YES;
    return YES;
}

- (id)renderCommandEncoderWithDescriptor:(id)renderPassDescriptor
{
    id visBuf = nil;
    NSMutableArray *syncedLinear = [[NSMutableArray alloc] init];
    NSMutableArray *dirtyLinear = [[NSMutableArray alloc] init];
    if (![self kidoEncodeBeginRenderPass:renderPassDescriptor
                        outVisibilityBuf:&visBuf
                     outSyncedLinearTexs:syncedLinear
                      outDirtyLinearTexs:dirtyLinear]) {
        KVM_RELEASE(syncedLinear);
        KVM_RELEASE(dirtyLinear);
        return nil;
    }

    KidoVirtioMTLRenderCommandEncoder *enc = [[KidoVirtioMTLRenderCommandEncoder alloc] initWithCommandBuffer:self];
    if (enc) {
        if (visBuf)
            enc->_visibilityResultBuffer = KVM_RETAIN(visBuf);
        KVM_RELEASE(enc->_syncedReadLinearTexs);
        enc->_syncedReadLinearTexs = KVM_RETAIN(syncedLinear);
        KVM_RELEASE(enc->_dirtyWriteLinearTexs);
        enc->_dirtyWriteLinearTexs = KVM_RETAIN(dirtyLinear);
    }
    KVM_RELEASE(syncedLinear);
    KVM_RELEASE(dirtyLinear);
    return KVM_AUTORELEASE(enc);
}

- (id)parallelRenderCommandEncoderWithDescriptor:(id)renderPassDescriptor
{
    id visBuf = nil;
    NSMutableArray *syncedLinear = [[NSMutableArray alloc] init];
    NSMutableArray *dirtyLinear = [[NSMutableArray alloc] init];
    if (![self kidoEncodeBeginRenderPass:renderPassDescriptor
                        outVisibilityBuf:&visBuf
                     outSyncedLinearTexs:syncedLinear
                      outDirtyLinearTexs:dirtyLinear]) {
        KVM_RELEASE(syncedLinear);
        KVM_RELEASE(dirtyLinear);
        return nil;
    }

    KidoVirtioMTLParallelRenderCommandEncoder *enc =
        [[KidoVirtioMTLParallelRenderCommandEncoder alloc] initWithCommandBuffer:self
                                                             visibilityResultBuf:visBuf];
    if (enc) {
        KVM_RELEASE(enc->_syncedReadLinearTexs);
        enc->_syncedReadLinearTexs = KVM_RETAIN(syncedLinear);
        KVM_RELEASE(enc->_dirtyWriteLinearTexs);
        enc->_dirtyWriteLinearTexs = KVM_RETAIN(dirtyLinear);
    }
    KVM_RELEASE(syncedLinear);
    KVM_RELEASE(dirtyLinear);
    return KVM_AUTORELEASE(enc);
}

@end

/* --- KidoVirtioMTLRenderCommandEncoder --- */

@implementation KidoVirtioMTLRenderCommandEncoder

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (instancetype)initWithCommandBuffer:(KidoVirtioMTLCommandBuffer *)cb
{
    self = [super init];
    if (!self)
        return nil;
    _cb = KVM_RETAIN(cb);
    _visibilityResultBuffer = nil;
    memset(_vertexBufBaseOffsets, 0, sizeof(_vertexBufBaseOffsets));
    memset(_fragmentBufBaseOffsets, 0, sizeof(_fragmentBufBaseOffsets));
    memset(_curVertexTextures, 0, sizeof(_curVertexTextures));
    memset(_curFragmentTextures, 0, sizeof(_curFragmentTextures));
    _syncedReadLinearTexs = [[NSMutableArray alloc] init];
    _dirtyWriteLinearTexs = [[NSMutableArray alloc] init];
    _localStream = NULL;
    _localStreamLen = 0u;
    _localStreamCap = 0u;
    _localRetainedObjects = nil;
    _localNoCopyBuffers = nil;
    _localIOSurfaceReadTexs = nil;
    _localIOSurfaceWrittenTexs = nil;
    _localNeedB2TLinearTexs = nil;
    _usedRes = NULL;
    _usedResCount = 0u;
    _usedResCap = 0u;
    _isParallelChild = NO;
    _localEncodeFailed = NO;
    _ended = NO;
    _skipEndCommand = NO;
    return self;
}

- (instancetype)initParallelChildWithCommandBuffer:(KidoVirtioMTLCommandBuffer *)cb
                               visibilityResultBuf:(id)visBuf
{
    self = [self initWithCommandBuffer:cb];
    if (!self)
        return nil;
    _isParallelChild = YES;
    _skipEndCommand = YES;
    if (visBuf)
        _visibilityResultBuffer = KVM_RETAIN(visBuf);
    _localRetainedObjects = [[NSMutableArray alloc] init];
    _localNoCopyBuffers = [[NSMutableArray alloc] init];
    _localIOSurfaceReadTexs = [[NSMutableArray alloc] init];
    _localIOSurfaceWrittenTexs = [[NSMutableArray alloc] init];
    _localNeedB2TLinearTexs = [[NSMutableArray alloc] init];
    return self;
}

- (void)dealloc
{
    if (!_ended)
        [self endEncoding];
    free(_localStream);
    _localStream = NULL;
    _localStreamLen = 0u;
    _localStreamCap = 0u;
    KVM_RELEASE(_localRetainedObjects);
    _localRetainedObjects = nil;
    KVM_RELEASE(_localNoCopyBuffers);
    _localNoCopyBuffers = nil;
    KVM_RELEASE(_localIOSurfaceReadTexs);
    _localIOSurfaceReadTexs = nil;
    KVM_RELEASE(_localIOSurfaceWrittenTexs);
    _localIOSurfaceWrittenTexs = nil;
    KVM_RELEASE(_localNeedB2TLinearTexs);
    _localNeedB2TLinearTexs = nil;
    free(_usedRes);
    _usedRes = NULL;
    _usedResCount = 0u;
    _usedResCap = 0u;
    KVM_RELEASE(_syncedReadLinearTexs);
    _syncedReadLinearTexs = nil;
    KVM_RELEASE(_dirtyWriteLinearTexs);
    _dirtyWriteLinearTexs = nil;
    KVM_RELEASE(_visibilityResultBuffer);
    KVM_RELEASE(_label);
    KVM_RELEASE(_cb);
    KVM_SUPER_DEALLOC();
}

- (BOOL)kidoAppendCmdBytes:(const void *)bytes length:(size_t)len
{
    if (!_isParallelChild)
        return [_cb kidoAppendBytes:bytes length:len];
    if (!bytes || len == 0u)
        return YES;
    if (len > KMTL_MAX_CMD_PAYLOAD || _localStreamLen > KMTL_MAX_CMD_PAYLOAD - len) {
        _localEncodeFailed = YES;
        return NO;
    }
    size_t needed = _localStreamLen + len;
    if (needed > _localStreamCap) {
        size_t newCap = _localStreamCap ? _localStreamCap : 256u;
        while (newCap < needed) {
            if (newCap > KMTL_MAX_CMD_PAYLOAD / 2u) {
                newCap = KMTL_MAX_CMD_PAYLOAD;
                break;
            }
            newCap *= 2u;
        }
        if (newCap > KMTL_MAX_CMD_PAYLOAD)
            newCap = KMTL_MAX_CMD_PAYLOAD;
        uint8_t *grown = (uint8_t *)realloc(_localStream, newCap);
        if (!grown) {
            _localEncodeFailed = YES;
            return NO;
        }
        _localStream = grown;
        _localStreamCap = newCap;
    }
    memcpy(_localStream + _localStreamLen, bytes, len);
    _localStreamLen += len;
    return YES;
}

- (void)kidoEncodeSetBytesOp:(uint16_t)op
                       bytes:(const void *)bytes
                      length:(NSUInteger)length
                       index:(NSUInteger)index
{
    if (!bytes || length == 0u || length > KMTL_MAX_SET_BYTES || index >= KMTL_MAX_BUFFER_SLOTS)
        return;
    if (!_isParallelChild) {
        KvmEncodeSetBytes(_cb, op, bytes, length, index);
        return;
    }
    size_t padded = KvmAlign8((size_t)length);
    struct kmtl_cmd_set_bytes cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = op;
    cmd.hdr.size = (uint32_t)(sizeof(cmd) + padded);
    cmd.index = (uint32_t)index;
    cmd.length = (uint32_t)length;
    if (![self kidoAppendCmdBytes:&cmd length:sizeof(cmd)])
        return;
    (void)[self kidoAppendCmdBytes:bytes length:(size_t)length];
    if (padded > (size_t)length) {
        uint8_t pad[8] = { 0 };
        (void)[self kidoAppendCmdBytes:pad length:(padded - (size_t)length)];
    }
}

- (void)kidoRetainObj:(id)obj
{
    if (!obj)
        return;
    if (_isParallelChild)
        [_localRetainedObjects addObject:obj];
    else
        [_cb kidoRetainObject:obj];
}

- (void)kidoTrackNoCopy:(id)bufObj
{
    if (!_isParallelChild) {
        KvmTrackBufferIfNoCopy(_cb, bufObj);
        return;
    }
    if (!bufObj || ![bufObj isKindOfClass:[KidoVirtioMTLBuffer class]])
        return;
    KidoVirtioMTLBuffer *b = (KidoVirtioMTLBuffer *)bufObj;
    if (!b->_isGuestDmabuf && (b->_isNoCopy || b->_isOverflowShared) && ![_localNoCopyBuffers containsObject:b])
        [_localNoCopyBuffers addObject:b];
}

- (void)kidoNoteLinearAliasesOnDraw
{
    for (uint32_t i = 0u; i < KMTL_MAX_TEXTURE_SLOTS; i++) {
        id vt = _curVertexTextures[i];
        if (vt && [vt isKindOfClass:[KidoVirtioMTLTexture class]]) {
            KidoVirtioMTLTexture *linRoot = [(KidoVirtioMTLTexture *)vt kidoLinearAliasRoot];
            if (linRoot && (linRoot->_usage & 0x2u) != 0u &&
                ![_dirtyWriteLinearTexs containsObject:linRoot]) {
                [_dirtyWriteLinearTexs addObject:linRoot];
            }
        }
        id ft = _curFragmentTextures[i];
        if (ft && [ft isKindOfClass:[KidoVirtioMTLTexture class]]) {
            KidoVirtioMTLTexture *linRoot = [(KidoVirtioMTLTexture *)ft kidoLinearAliasRoot];
            if (linRoot && (linRoot->_usage & 0x2u) != 0u &&
                ![_dirtyWriteLinearTexs containsObject:linRoot]) {
                [_dirtyWriteLinearTexs addObject:linRoot];
            }
        }
    }
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLRenderCommandEncoder") == 0 ||
               strcmp(pn, "MTLRenderCommandEncoderSPI") == 0 ||
               strcmp(pn, "MTLCommandEncoder") == 0 ||
               strcmp(pn, "MTLCommandEncoderSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (id)device { return [_cb device]; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }

- (void)setRenderPipelineState:(id)pipelineState
{
    if (_ended || !pipelineState)
        return;
    [self kidoRetainObj:pipelineState];
    struct kmtl_cmd_set_state cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_RENDER_PIPELINE;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.state_handle = KvmResourceHandle(pipelineState);
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

- (void)setViewport:(MTLViewport)viewport
{
    if (_ended)
        return;
    struct kmtl_cmd_set_viewport cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_VIEWPORT;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.vp.origin_x = viewport.originX;
    cmd.vp.origin_y = viewport.originY;
    cmd.vp.width = viewport.width;
    cmd.vp.height = viewport.height;
    cmd.vp.znear = viewport.znear;
    cmd.vp.zfar = viewport.zfar;
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

- (void)setViewports:(const MTLViewport *)viewports count:(NSUInteger)count
{
    if (_ended || !viewports || count == 0 || count > KMTL_MAX_VIEWPORTS)
        return;
    struct kmtl_cmd_set_viewports cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_VIEWPORTS;
    cmd.hdr.size = (uint32_t)(sizeof(cmd) + count * sizeof(struct kmtl_viewport_data));
    cmd.count = (uint32_t)count;
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
    for (NSUInteger i = 0; i < count; i++) {
        struct kmtl_viewport_data d;
        d.origin_x = viewports[i].originX;
        d.origin_y = viewports[i].originY;
        d.width = viewports[i].width;
        d.height = viewports[i].height;
        d.znear = viewports[i].znear;
        d.zfar = viewports[i].zfar;
        [self kidoAppendCmdBytes:&d length:sizeof(d)];
    }
}

- (void)setScissorRect:(MTLScissorRect)rect
{
    if (_ended)
        return;
    struct kmtl_cmd_set_scissor cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_SCISSOR_RECT;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.rect.x = rect.x;
    cmd.rect.y = rect.y;
    cmd.rect.width = rect.width;
    cmd.rect.height = rect.height;
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

- (void)setScissorRects:(const MTLScissorRect *)scissorRects count:(NSUInteger)count
{
    if (_ended || !scissorRects || count == 0 || count > KMTL_MAX_SCISSORS)
        return;
    struct kmtl_cmd_set_scissors cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_SCISSOR_RECTS;
    cmd.hdr.size = (uint32_t)(sizeof(cmd) + count * sizeof(struct kmtl_scissor_data));
    cmd.count = (uint32_t)count;
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
    for (NSUInteger i = 0; i < count; i++) {
        struct kmtl_scissor_data d;
        d.x = scissorRects[i].x;
        d.y = scissorRects[i].y;
        d.width = scissorRects[i].width;
        d.height = scissorRects[i].height;
        [self kidoAppendCmdBytes:&d length:sizeof(d)];
    }
}

- (void)kidoEncodeU32:(uint16_t)op value:(uint32_t)val aux:(uint32_t)aux
{
    if (_ended)
        return;
    struct kmtl_cmd_set_u32 cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = op;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.value = val;
    cmd.aux = aux;
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

- (void)setCullMode:(NSUInteger)cullMode { [self kidoEncodeU32:KMTL_CMD_SET_CULL_MODE value:(uint32_t)cullMode aux:0]; }
- (void)setFrontFacingWinding:(NSUInteger)w { [self kidoEncodeU32:KMTL_CMD_SET_FRONT_FACING_WINDING value:(uint32_t)w aux:0]; }
- (void)setTriangleFillMode:(NSUInteger)m { [self kidoEncodeU32:KMTL_CMD_SET_TRIANGLE_FILL_MODE value:(uint32_t)m aux:0]; }
- (void)setDepthClipMode:(NSUInteger)m { [self kidoEncodeU32:KMTL_CMD_SET_DEPTH_CLIP_MODE value:(uint32_t)m aux:0]; }
- (void)setStencilReferenceValue:(uint32_t)v { [self kidoEncodeU32:KMTL_CMD_SET_STENCIL_REF value:v aux:v]; }
- (void)setStencilFrontReferenceValue:(uint32_t)f backReferenceValue:(uint32_t)b { [self kidoEncodeU32:KMTL_CMD_SET_STENCIL_REF value:f aux:b]; }

- (void)setDepthStencilState:(id)depthStencilState
{
    if (_ended)
        return;
    if (depthStencilState)
        [self kidoRetainObj:depthStencilState];
    struct kmtl_cmd_set_state cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_DEPTH_STENCIL_STATE;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.state_handle = KvmResourceHandle(depthStencilState);
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

- (void)setDepthBias:(float)depthBias slopeScale:(float)slopeScale clamp:(float)clamp
{
    if (_ended)
        return;
    struct kmtl_cmd_set_depth_bias cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_DEPTH_BIAS;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.depth_bias = depthBias;
    cmd.slope_scale = slopeScale;
    cmd.clamp = clamp;
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

- (void)setBlendColorRed:(float)red green:(float)green blue:(float)blue alpha:(float)alpha
{
    if (_ended)
        return;
    struct kmtl_cmd_set_blend_color cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_BLEND_COLOR;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.r = red;
    cmd.g = green;
    cmd.b = blue;
    cmd.a = alpha;
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

- (void)setVisibilityResultMode:(NSUInteger)mode offset:(NSUInteger)offset
{
    if (_ended)
        return;
    uint64_t bh = KvmResourceHandle(_visibilityResultBuffer);
    if (mode != KMTL_VISIBILITY_MODE_DISABLED && bh == 0)
        return;
    struct kmtl_cmd_set_visibility_mode cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_VISIBILITY_RESULT_MODE;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.mode = (uint32_t)mode;
    cmd.buf_handle = (mode == KMTL_VISIBILITY_MODE_DISABLED) ? 0ULL : bh;
    cmd.offset = (mode == KMTL_VISIBILITY_MODE_DISABLED)
        ? 0ULL
        : KvmAddBufferOffset(KvmBufferBaseOffset(_visibilityResultBuffer), offset);
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

- (void)setColorStoreAction:(NSUInteger)storeAction atIndex:(NSUInteger)colorAttachmentIndex { (void)storeAction; (void)colorAttachmentIndex; }
- (void)setColorStoreActionOptions:(NSUInteger)storeActionOptions atIndex:(NSUInteger)colorAttachmentIndex { (void)storeActionOptions; (void)colorAttachmentIndex; }
- (void)setDepthStoreAction:(NSUInteger)storeAction { (void)storeAction; }
- (void)setStencilStoreAction:(NSUInteger)storeAction { (void)storeAction; }
- (void)setDepthStoreActionOptions:(NSUInteger)storeActionOptions { (void)storeActionOptions; }
- (void)setStencilStoreActionOptions:(NSUInteger)storeActionOptions { (void)storeActionOptions; }

/* OpenGL-on-Metal render encoder SPI methods consumed by AppleMetalOpenGLRenderer. */
- (void)setDepthCleared {}
- (void)setStencilCleared {}
- (void)setLineWidth:(float)width { (void)width; }
- (void)setPointSize:(float)size { (void)size; }
- (void)setProvokingVertexMode:(NSUInteger)mode { (void)mode; }
- (void)setPrimitiveRestartEnabled:(BOOL)enabled index:(NSUInteger)index { (void)enabled; (void)index; }
- (void)setViewportTransformEnabled:(BOOL)enabled { (void)enabled; }
- (void)setColorResolveTexture:(id)texture slice:(NSUInteger)slice depthPlane:(NSUInteger)depthPlane
                         level:(NSUInteger)level atIndex:(NSUInteger)index
{
    (void)texture; (void)slice; (void)depthPlane; (void)level; (void)index;
}
- (void)setColorResolveTexture:(id)texture slice:(NSUInteger)slice depthPlane:(NSUInteger)depthPlane
                         level:(NSUInteger)level yInvert:(BOOL)yInvert atIndex:(NSUInteger)index
{
    (void)texture; (void)slice; (void)depthPlane; (void)level; (void)yInvert; (void)index;
}
- (void)setDepthResolveTexture:(id)texture slice:(NSUInteger)slice depthPlane:(NSUInteger)depthPlane
                         level:(NSUInteger)level
{
    (void)texture; (void)slice; (void)depthPlane; (void)level;
}
- (void)setDepthResolveTexture:(id)texture slice:(NSUInteger)slice depthPlane:(NSUInteger)depthPlane
                         level:(NSUInteger)level yInvert:(BOOL)yInvert
{
    (void)texture; (void)slice; (void)depthPlane; (void)level; (void)yInvert;
}
- (void)setStencilResolveTexture:(id)texture slice:(NSUInteger)slice depthPlane:(NSUInteger)depthPlane
                           level:(NSUInteger)level
{
    (void)texture; (void)slice; (void)depthPlane; (void)level;
}
- (void)setStencilResolveTexture:(id)texture slice:(NSUInteger)slice depthPlane:(NSUInteger)depthPlane
                           level:(NSUInteger)level yInvert:(BOOL)yInvert
{
    (void)texture; (void)slice; (void)depthPlane; (void)level; (void)yInvert;
}

- (void)kidoSetShaderBuffer:(uint16_t)op buffer:(id)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_BUFFER_SLOTS)
        return;
    uint64_t baseOff = 0ULL;
    if (buffer) {
        [self kidoRetainObj:buffer];
        [self kidoTrackNoCopy:buffer];
        KvmMarkHeapBufferRangeDirty(buffer, 0u, 0u);
        baseOff = KvmBufferBaseOffset(buffer);
    }
    if (op == KMTL_CMD_SET_VERTEX_BUFFER)
        _vertexBufBaseOffsets[index] = baseOff;
    else if (op == KMTL_CMD_SET_FRAGMENT_BUFFER)
        _fragmentBufBaseOffsets[index] = baseOff;

    struct kmtl_cmd_set_buffer cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = op;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.buf_handle = KvmResourceHandle(buffer);
    cmd.offset = KvmAddBufferOffset(baseOff, offset);
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

- (void)kidoSetShaderBufferOffset:(uint16_t)op offset:(NSUInteger)offset atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_BUFFER_SLOTS)
        return;
    uint64_t baseOff = 0ULL;
    if (op == KMTL_CMD_SET_VERTEX_BUFFER_OFFSET)
        baseOff = _vertexBufBaseOffsets[index];
    else if (op == KMTL_CMD_SET_FRAGMENT_BUFFER_OFFSET)
        baseOff = _fragmentBufBaseOffsets[index];
    struct kmtl_cmd_set_buffer_offset cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = op;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.offset = KvmAddBufferOffset(baseOff, offset);
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

- (void)kidoSetShaderTexture:(uint16_t)op texture:(id)texture atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_TEXTURE_SLOTS)
        return;
    if (op == KMTL_CMD_SET_VERTEX_TEXTURE)
        _curVertexTextures[index] = texture;
    else if (op == KMTL_CMD_SET_FRAGMENT_TEXTURE)
        _curFragmentTextures[index] = texture;

    if (texture) {
        [self kidoRetainObj:texture];
        if (_isParallelChild) {
            if ([texture isKindOfClass:[KidoVirtioMTLTexture class]]) {
                KidoVirtioMTLTexture *kt = (KidoVirtioMTLTexture *)texture;
                KidoVirtioMTLTexture *root = kt->_parent ? (KidoVirtioMTLTexture *)[kt->_parent rootResource] : kt;
                if (root && root->_iosurface) {
                    if (![_localIOSurfaceReadTexs containsObject:root])
                        [_localIOSurfaceReadTexs addObject:root];
                    BOOL shaderWritable = root->_iosurfaceCheckDMAContent
                        ? kt->_explicitShaderWrite
                        : ((kt->_usage & 0x2u) != 0u);
                    if (shaderWritable && ![_localIOSurfaceWrittenTexs containsObject:root])
                        [_localIOSurfaceWrittenTexs addObject:root];
                }
                KidoVirtioMTLTexture *linRoot = [kt kidoLinearAliasRoot];
                if (linRoot && ![_localNeedB2TLinearTexs containsObject:linRoot])
                    [_localNeedB2TLinearTexs addObject:linRoot];
            }
        } else {
            KvmSyncIOSurfaceTextureForRead(_cb, texture);
            if ([texture isKindOfClass:[KidoVirtioMTLTexture class]]) {
                KidoVirtioMTLTexture *kt = (KidoVirtioMTLTexture *)texture;
                KidoVirtioMTLTexture *root = kt->_parent ? (KidoVirtioMTLTexture *)[kt->_parent rootResource] : kt;
                BOOL shaderWritable = (root && root->_iosurfaceCheckDMAContent)
                    ? kt->_explicitShaderWrite
                    : ((kt->_usage & 0x2u) != 0u);
                if (shaderWritable) /* MTLTextureUsageShaderWrite */
                    [_cb kidoMarkIOSurfaceTextureWritten:kt];
                KidoVirtioMTLTexture *linRoot = [kt kidoLinearAliasRoot];
                if (linRoot && ![_syncedReadLinearTexs containsObject:linRoot]) {
                    if ([_cb kidoEmitLinearTextureSync:linRoot
                                           texToBuffer:NO
                                   insertBeforeEncoder:YES
                                       wrapBlitEncoder:YES]) {
                        [_syncedReadLinearTexs addObject:linRoot];
                    }
                }
            }
        }
    }
    struct kmtl_cmd_set_texture cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = op;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.tex_handle = KvmResourceHandle(texture);
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

- (void)kidoSetShaderSampler:(uint16_t)op sampler:(id)sampler lodClamp:(BOOL)hasClamp
                      lodMin:(float)lodMin lodMax:(float)lodMax atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_SAMPLER_SLOTS)
        return;
    if (sampler)
        [self kidoRetainObj:sampler];
    struct kmtl_cmd_set_sampler cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = op;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.flags = hasClamp ? KMTL_CMD_SAMPLER_FLAG_LOD_CLAMP : 0u;
    cmd.sampler_handle = KvmResourceHandle(sampler);
    cmd.lod_min = lodMin;
    cmd.lod_max = lodMax;
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

- (void)setVertexBuffer:(id)b offset:(NSUInteger)o atIndex:(NSUInteger)i { [self kidoSetShaderBuffer:KMTL_CMD_SET_VERTEX_BUFFER buffer:b offset:o atIndex:i]; }
- (void)setVertexBuffers:(const id *)b offsets:(const NSUInteger *)o withRange:(NSRange)r
{
    for (NSUInteger k = 0; b && k < r.length; k++)
        [self setVertexBuffer:b[k] offset:(o ? o[k] : 0u) atIndex:(r.location + k)];
}
- (void)setVertexBufferOffset:(NSUInteger)o atIndex:(NSUInteger)i { [self kidoSetShaderBufferOffset:KMTL_CMD_SET_VERTEX_BUFFER_OFFSET offset:o atIndex:i]; }
- (void)setVertexBuffer:(id)b offset:(NSUInteger)o attributeStride:(NSUInteger)st atIndex:(NSUInteger)i { (void)st; [self setVertexBuffer:b offset:o atIndex:i]; }
- (void)setVertexBuffers:(const id *)b offsets:(const NSUInteger *)o attributeStrides:(const NSUInteger *)st withRange:(NSRange)r { (void)st; [self setVertexBuffers:b offsets:o withRange:r]; }
- (void)setVertexBufferOffset:(NSUInteger)o attributeStride:(NSUInteger)st atIndex:(NSUInteger)i { (void)st; [self setVertexBufferOffset:o atIndex:i]; }
- (void)setVertexBytes:(const void *)b length:(NSUInteger)l atIndex:(NSUInteger)i
{
    if (!_ended && i < KMTL_MAX_BUFFER_SLOTS) {
        _vertexBufBaseOffsets[i] = 0ULL;
        [self kidoEncodeSetBytesOp:KMTL_CMD_SET_VERTEX_BYTES bytes:b length:l index:i];
    }
}
- (void)setVertexBytes:(const void *)b length:(NSUInteger)l attributeStride:(NSUInteger)st atIndex:(NSUInteger)i { (void)st; [self setVertexBytes:b length:l atIndex:i]; }
- (void)setVertexTexture:(id)t atIndex:(NSUInteger)i { [self kidoSetShaderTexture:KMTL_CMD_SET_VERTEX_TEXTURE texture:t atIndex:i]; }
- (void)setVertexTextures:(const id *)t withRange:(NSRange)r
{
    for (NSUInteger k = 0; t && k < r.length; k++)
        [self setVertexTexture:t[k] atIndex:(r.location + k)];
}
- (void)setVertexSamplerState:(id)s atIndex:(NSUInteger)i
{
    [self kidoSetShaderSampler:KMTL_CMD_SET_VERTEX_SAMPLER sampler:s lodClamp:NO lodMin:0.0f lodMax:0.0f atIndex:i];
}
- (void)setVertexSamplerStates:(const id *)s withRange:(NSRange)r
{
    for (NSUInteger k = 0; s && k < r.length; k++)
        [self setVertexSamplerState:s[k] atIndex:(r.location + k)];
}
- (void)setVertexSamplerState:(id)s lodMinClamp:(float)lo lodMaxClamp:(float)hi atIndex:(NSUInteger)i
{
    [self kidoSetShaderSampler:KMTL_CMD_SET_VERTEX_SAMPLER sampler:s lodClamp:YES lodMin:lo lodMax:hi atIndex:i];
}
- (void)setVertexSamplerStates:(const id *)s lodMinClamps:(const float *)lo lodMaxClamps:(const float *)hi withRange:(NSRange)r
{
    for (NSUInteger k = 0; s && k < r.length; k++)
        [self setVertexSamplerState:s[k] lodMinClamp:(lo ? lo[k] : 0.0f) lodMaxClamp:(hi ? hi[k] : 3.40282347e+38f) atIndex:(r.location + k)];
}

- (void)setFragmentBuffer:(id)b offset:(NSUInteger)o atIndex:(NSUInteger)i { [self kidoSetShaderBuffer:KMTL_CMD_SET_FRAGMENT_BUFFER buffer:b offset:o atIndex:i]; }
- (void)setFragmentBuffers:(const id *)b offsets:(const NSUInteger *)o withRange:(NSRange)r
{
    for (NSUInteger k = 0; b && k < r.length; k++)
        [self setFragmentBuffer:b[k] offset:(o ? o[k] : 0u) atIndex:(r.location + k)];
}
- (void)setFragmentBufferOffset:(NSUInteger)o atIndex:(NSUInteger)i { [self kidoSetShaderBufferOffset:KMTL_CMD_SET_FRAGMENT_BUFFER_OFFSET offset:o atIndex:i]; }
- (void)setFragmentBytes:(const void *)b length:(NSUInteger)l atIndex:(NSUInteger)i
{
    if (!_ended && i < KMTL_MAX_BUFFER_SLOTS) {
        _fragmentBufBaseOffsets[i] = 0ULL;
        [self kidoEncodeSetBytesOp:KMTL_CMD_SET_FRAGMENT_BYTES bytes:b length:l index:i];
    }
}
- (void)setFragmentTexture:(id)t atIndex:(NSUInteger)i { [self kidoSetShaderTexture:KMTL_CMD_SET_FRAGMENT_TEXTURE texture:t atIndex:i]; }
- (void)setFragmentTextures:(const id *)t withRange:(NSRange)r
{
    for (NSUInteger k = 0; t && k < r.length; k++)
        [self setFragmentTexture:t[k] atIndex:(r.location + k)];
}
- (void)setFragmentSamplerState:(id)s atIndex:(NSUInteger)i
{
    [self kidoSetShaderSampler:KMTL_CMD_SET_FRAGMENT_SAMPLER sampler:s lodClamp:NO lodMin:0.0f lodMax:0.0f atIndex:i];
}
- (void)setFragmentSamplerStates:(const id *)s withRange:(NSRange)r
{
    for (NSUInteger k = 0; s && k < r.length; k++)
        [self setFragmentSamplerState:s[k] atIndex:(r.location + k)];
}
- (void)setFragmentSamplerState:(id)s lodMinClamp:(float)lo lodMaxClamp:(float)hi atIndex:(NSUInteger)i
{
    [self kidoSetShaderSampler:KMTL_CMD_SET_FRAGMENT_SAMPLER sampler:s lodClamp:YES lodMin:lo lodMax:hi atIndex:i];
}
- (void)setFragmentSamplerStates:(const id *)s lodMinClamps:(const float *)lo lodMaxClamps:(const float *)hi withRange:(NSRange)r
{
    for (NSUInteger k = 0; s && k < r.length; k++)
        [self setFragmentSamplerState:s[k] lodMinClamp:(lo ? lo[k] : 0.0f) lodMaxClamp:(hi ? hi[k] : 3.40282347e+38f) atIndex:(r.location + k)];
}
- (void)setFragmentTexture:(id)texture atTextureIndex:(NSUInteger)texIndex samplerState:(id)sampler atSamplerIndex:(NSUInteger)sampIndex
{
    [self setFragmentTexture:texture atIndex:texIndex];
    [self setFragmentSamplerState:sampler atIndex:sampIndex];
}

- (void)drawPrimitives:(NSUInteger)primitiveType
           vertexStart:(NSUInteger)vertexStart
           vertexCount:(NSUInteger)vertexCount
{
    [self drawPrimitives:primitiveType vertexStart:vertexStart vertexCount:vertexCount instanceCount:1 baseInstance:0];
}

- (void)drawPrimitives:(NSUInteger)primitiveType
           vertexStart:(NSUInteger)vertexStart
           vertexCount:(NSUInteger)vertexCount
         instanceCount:(NSUInteger)instanceCount
{
    [self drawPrimitives:primitiveType vertexStart:vertexStart vertexCount:vertexCount instanceCount:instanceCount baseInstance:0];
}

- (void)drawPrimitives:(NSUInteger)primitiveType
           vertexStart:(NSUInteger)vertexStart
           vertexCount:(NSUInteger)vertexCount
         instanceCount:(NSUInteger)instanceCount
          baseInstance:(NSUInteger)baseInstance
{
    if (_ended)
        return;
    [self kidoNoteLinearAliasesOnDraw];
    struct kmtl_cmd_draw_primitives cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_DRAW_PRIMITIVES;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.primitive_type = (uint32_t)primitiveType;
    cmd.vertex_start = vertexStart;
    cmd.vertex_count = vertexCount;
    cmd.instance_count = instanceCount;
    cmd.base_instance = baseInstance;
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

- (void)drawPrimitives:(NSUInteger)primitiveType
        indirectBuffer:(id)indirectBuffer
  indirectBufferOffset:(NSUInteger)indirectBufferOffset
{
    if (_ended || !indirectBuffer)
        return;
    [self kidoRetainObj:indirectBuffer];
    [self kidoTrackNoCopy:indirectBuffer];
    [self kidoNoteLinearAliasesOnDraw];
    struct kmtl_cmd_draw_indirect cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_DRAW_PRIMITIVES_INDIRECT;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.primitive_type = (uint32_t)primitiveType;
    cmd.buf_handle = KvmResourceHandle(indirectBuffer);
    cmd.buf_offset = KvmAddBufferOffset(KvmBufferBaseOffset(indirectBuffer), indirectBufferOffset);
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

- (void)drawIndexedPrimitives:(NSUInteger)primitiveType
                   indexCount:(NSUInteger)indexCount
                    indexType:(NSUInteger)indexType
                  indexBuffer:(id)indexBuffer
            indexBufferOffset:(NSUInteger)indexBufferOffset
{
    [self drawIndexedPrimitives:primitiveType
                     indexCount:indexCount
                      indexType:indexType
                    indexBuffer:indexBuffer
              indexBufferOffset:indexBufferOffset
                  instanceCount:1
                     baseVertex:0
                   baseInstance:0];
}

- (void)drawIndexedPrimitives:(NSUInteger)primitiveType
                   indexCount:(NSUInteger)indexCount
                    indexType:(NSUInteger)indexType
                  indexBuffer:(id)indexBuffer
            indexBufferOffset:(NSUInteger)indexBufferOffset
                instanceCount:(NSUInteger)instanceCount
{
    [self drawIndexedPrimitives:primitiveType
                     indexCount:indexCount
                      indexType:indexType
                    indexBuffer:indexBuffer
              indexBufferOffset:indexBufferOffset
                  instanceCount:instanceCount
                     baseVertex:0
                   baseInstance:0];
}

- (void)drawIndexedPrimitives:(NSUInteger)primitiveType
                   indexCount:(NSUInteger)indexCount
                    indexType:(NSUInteger)indexType
                  indexBuffer:(id)indexBuffer
            indexBufferOffset:(NSUInteger)indexBufferOffset
                instanceCount:(NSUInteger)instanceCount
                   baseVertex:(NSInteger)baseVertex
                 baseInstance:(NSUInteger)baseInstance
{
    if (_ended || !indexBuffer)
        return;
    [self kidoRetainObj:indexBuffer];
    [self kidoTrackNoCopy:indexBuffer];
    [self kidoNoteLinearAliasesOnDraw];
    struct kmtl_cmd_draw_indexed cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_DRAW_INDEXED_PRIMITIVES;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.primitive_type = (uint32_t)primitiveType;
    cmd.index_type = (uint32_t)indexType;
    cmd.index_count = indexCount;
    cmd.index_buf_handle = KvmResourceHandle(indexBuffer);
    cmd.index_buf_offset = KvmAddBufferOffset(KvmBufferBaseOffset(indexBuffer), indexBufferOffset);
    cmd.instance_count = instanceCount;
    cmd.base_vertex = baseVertex;
    cmd.base_instance = baseInstance;
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

- (void)drawIndexedPrimitives:(NSUInteger)primitiveType
                    indexType:(NSUInteger)indexType
                  indexBuffer:(id)indexBuffer
            indexBufferOffset:(NSUInteger)indexBufferOffset
               indirectBuffer:(id)indirectBuffer
         indirectBufferOffset:(NSUInteger)indirectBufferOffset
{
    if (_ended || !indexBuffer || !indirectBuffer)
        return;
    [self kidoRetainObj:indexBuffer];
    [self kidoRetainObj:indirectBuffer];
    [self kidoTrackNoCopy:indexBuffer];
    [self kidoTrackNoCopy:indirectBuffer];
    [self kidoNoteLinearAliasesOnDraw];
    struct kmtl_cmd_draw_indexed_indirect cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_DRAW_INDEXED_PRIMITIVES_INDIRECT;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.primitive_type = (uint32_t)primitiveType;
    cmd.index_type = (uint32_t)indexType;
    cmd.index_buf_handle = KvmResourceHandle(indexBuffer);
    cmd.index_buf_offset = KvmAddBufferOffset(KvmBufferBaseOffset(indexBuffer), indexBufferOffset);
    cmd.indirect_buf_handle = KvmResourceHandle(indirectBuffer);
    cmd.indirect_buf_offset = KvmAddBufferOffset(KvmBufferBaseOffset(indirectBuffer), indirectBufferOffset);
    [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
}

static uint32_t
KvmRenderMapResourceUsage(NSUInteger usage)
{
    uint32_t u = 0u;
    if (usage & 1u) u |= KMTL_RES_USAGE_READ;
    if (usage & 2u) u |= KMTL_RES_USAGE_WRITE;
    if (usage & 4u) u |= KMTL_RES_USAGE_SAMPLE;
    return u ? u : KMTL_RES_USAGE_READ;
}

static uint32_t
KvmRenderMapStages(NSUInteger stages)
{
    uint32_t s = 0u;
    if (stages & 1u) s |= KMTL_RES_STAGE_VERTEX;
    if (stages & 2u) s |= KMTL_RES_STAGE_FRAGMENT;
    return s ? s : (KMTL_RES_STAGE_VERTEX | KMTL_RES_STAGE_FRAGMENT);
}

- (void)useResource:(id)resource usage:(NSUInteger)usage
{
    [self useResource:resource usage:usage stages:0u];
}

- (void)kidoRecordAndEmitUseResourceHandle:(uint64_t)h kind:(uint32_t)kind
                                     usage:(uint32_t)u stages:(uint32_t)st
{
    if (_ended || h == 0ULL || kind == 0u)
        return;
    KidoVirtioMTLDevice *dev = (KidoVirtioMTLDevice *)[self device];
    if (!dev || ![dev kidoSupportsGPUAddress])
        return;
    struct kmtl_cmd_use_resource cmd;
    int r = KvmUsedResMergeOrAppend(&_usedRes, &_usedResCount, &_usedResCap,
                                    h, kind, u, st, &cmd);
    if (r < 0) {
        if (_isParallelChild) _localEncodeFailed = YES;
        else _cb->_encodeFailed = YES;
    } else if (r > 0) {
        if (_isParallelChild || [_cb kidoTryConsumeUseResourceSlot])
            [self kidoAppendCmdBytes:&cmd length:sizeof(cmd)];
    }
}

- (void)kidoUseTexture:(KidoVirtioMTLTexture *)kt
                 usage:(uint32_t)mappedU
                stages:(uint32_t)mappedS
       onlySyncIfDirty:(BOOL)onlySyncIfDirty
{
    if (!kt)
        return;
    [self kidoRetainObj:kt];
    KidoVirtioMTLTexture *linRoot = [kt kidoLinearAliasRoot];
    if (linRoot && linRoot->_aliasBuf)
        [self kidoTrackNoCopy:linRoot->_aliasBuf];
    if (_isParallelChild) {
        KidoVirtioMTLTexture *root = kt->_parent ? (KidoVirtioMTLTexture *)[kt->_parent rootResource] : kt;
        if (root && root->_iosurface) {
            if ((mappedU & (KMTL_RES_USAGE_READ | KMTL_RES_USAGE_SAMPLE)) &&
                ![_localIOSurfaceReadTexs containsObject:root])
                [_localIOSurfaceReadTexs addObject:root];
            if ((mappedU & KMTL_RES_USAGE_WRITE) &&
                ![_localIOSurfaceWrittenTexs containsObject:root])
                [_localIOSurfaceWrittenTexs addObject:root];
        }
        if (linRoot) {
            if ((mappedU & (KMTL_RES_USAGE_READ | KMTL_RES_USAGE_SAMPLE)) &&
                (!onlySyncIfDirty || [linRoot kidoNeedsLinearAliasB2TSync]) &&
                ![_localNeedB2TLinearTexs containsObject:linRoot]) {
                [_localNeedB2TLinearTexs addObject:linRoot];
            }
            if ((mappedU & KMTL_RES_USAGE_WRITE) &&
                ![_dirtyWriteLinearTexs containsObject:linRoot])
                [_dirtyWriteLinearTexs addObject:linRoot];
        }
    } else {
        if (mappedU & (KMTL_RES_USAGE_READ | KMTL_RES_USAGE_SAMPLE))
            KvmSyncIOSurfaceTextureForRead(_cb, kt);
        if (mappedU & KMTL_RES_USAGE_WRITE)
            [_cb kidoMarkIOSurfaceTextureWritten:kt];
        if (linRoot) {
            if (mappedU & (KMTL_RES_USAGE_READ | KMTL_RES_USAGE_SAMPLE)) {
                if (!onlySyncIfDirty || [linRoot kidoNeedsLinearAliasB2TSync]) {
                    if (![_syncedReadLinearTexs containsObject:linRoot]) {
                        if ([_cb kidoEmitLinearTextureSync:linRoot
                                               texToBuffer:NO
                                       insertBeforeEncoder:YES
                                           wrapBlitEncoder:YES]) {
                            [_syncedReadLinearTexs addObject:linRoot];
                        }
                    }
                } else if (![_syncedReadLinearTexs containsObject:linRoot]) {
                    [_syncedReadLinearTexs addObject:linRoot];
                }
            }
            if ((mappedU & KMTL_RES_USAGE_WRITE) &&
                ![_dirtyWriteLinearTexs containsObject:linRoot])
                [_dirtyWriteLinearTexs addObject:linRoot];
        }
    }
    [self kidoRecordAndEmitUseResourceHandle:KvmResourceHandle(kt)
                                        kind:KMTL_RES_KIND_TEXTURE
                                       usage:mappedU
                                      stages:mappedS];
}

- (void)useResource:(id)resource usage:(NSUInteger)usage stages:(NSUInteger)stages
{
    if (_ended || !resource)
        return;
    uint32_t mappedU = KvmRenderMapResourceUsage(usage);
    uint32_t mappedS = KvmRenderMapStages(stages);
    if ([resource isKindOfClass:[KidoVirtioMTLBuffer class]]) {
        [self kidoRetainObj:resource];
        [self kidoTrackNoCopy:resource];
        if (mappedU & KMTL_RES_USAGE_WRITE)
            KvmMarkHeapBufferRangeDirty(resource, 0u, 0u);
        [self kidoRecordAndEmitUseResourceHandle:KvmResourceHandle(resource)
                                            kind:KMTL_RES_KIND_BUFFER
                                           usage:mappedU
                                          stages:mappedS];
    } else if ([resource isKindOfClass:[KidoVirtioMTLTexture class]]) {
        [self kidoUseTexture:(KidoVirtioMTLTexture *)resource
                       usage:mappedU
                      stages:mappedS
             onlySyncIfDirty:NO];
    } else {
        [self kidoRetainObj:resource];
    }
}

- (void)useResources:(const id *)resources count:(NSUInteger)count usage:(NSUInteger)usage
{
    [self useResources:resources count:count usage:usage stages:0u];
}

- (void)useResources:(const id *)resources count:(NSUInteger)count usage:(NSUInteger)usage stages:(NSUInteger)stages
{
    for (NSUInteger i = 0; resources && i < count; i++) {
        if (resources[i])
            [self useResource:resources[i] usage:usage stages:stages];
    }
}

- (void)useHeap:(id)heap
{
    [self useHeap:heap stages:0u];
}

- (void)useHeap:(id)heap stages:(NSUInteger)stages
{
    if (_ended || !heap)
        return;
    [self kidoRetainObj:heap];
    if ([heap isKindOfClass:[KidoVirtioMTLHeap class]]) {
        KidoVirtioMTLHeap *kh = (KidoVirtioMTLHeap *)heap;
        uint32_t mappedS = KvmRenderMapStages(stages);
        if (kh->_backingBuffer) {
            [self kidoTrackNoCopy:kh->_backingBuffer];
            [self kidoRecordAndEmitUseResourceHandle:kh->_backingBuffer->_handle
                                                kind:KMTL_RES_KIND_BUFFER
                                               usage:KMTL_RES_USAGE_READ
                                              stages:mappedS];
        }
        NSArray *liveTexs = [kh kidoCopyLiveTextures];
        for (id tex in liveTexs) {
            if ([tex isKindOfClass:[KidoVirtioMTLTexture class]]) {
                [self kidoUseTexture:(KidoVirtioMTLTexture *)tex
                               usage:(KMTL_RES_USAGE_READ | KMTL_RES_USAGE_SAMPLE)
                              stages:mappedS
                     onlySyncIfDirty:YES];
            }
        }
        KVM_RELEASE(liveTexs);
    }
}
- (void)useHeaps:(const id *)heaps count:(NSUInteger)count
{
    [self useHeaps:heaps count:count stages:0u];
}
- (void)useHeaps:(const id *)heaps count:(NSUInteger)count stages:(NSUInteger)stages
{
    for (NSUInteger i = 0; heaps && i < count; i++) {
        if (heaps[i])
            [self useHeap:heaps[i] stages:stages];
    }
}

- (void)updateFence:(id)fence afterStages:(NSUInteger)stages { (void)fence; (void)stages; }
- (void)waitForFence:(id)fence beforeStages:(NSUInteger)stages { (void)fence; (void)stages; }
- (void)memoryBarrierWithScope:(NSUInteger)scope afterStages:(NSUInteger)after beforeStages:(NSUInteger)before { (void)scope; (void)after; (void)before; }
- (void)memoryBarrierWithResources:(const id *)resources count:(NSUInteger)count afterStages:(NSUInteger)after beforeStages:(NSUInteger)before { (void)resources; (void)count; (void)after; (void)before; }
- (void)textureBarrier {}
- (void)pushDebugGroup:(NSString *)string { (void)string; }
- (void)popDebugGroup {}
- (void)insertDebugSignpost:(NSString *)string { (void)string; }

- (void)endEncoding
{
    if (_ended)
        return;
    _ended = YES;
    memset(_curVertexTextures, 0, sizeof(_curVertexTextures));
    memset(_curFragmentTextures, 0, sizeof(_curFragmentTextures));
    if (!_skipEndCommand) {
        [_cb kidoEmitEndAndFlushDirtyLinearTexs:_dirtyWriteLinearTexs];
        [_syncedReadLinearTexs removeAllObjects];
        [_cb kidoEndActiveEncoder];
    }
}

@end

/* --- KidoVirtioMTLParallelRenderCommandEncoder --- */

@implementation KidoVirtioMTLParallelRenderCommandEncoder

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (instancetype)initWithCommandBuffer:(KidoVirtioMTLCommandBuffer *)cb
                 visibilityResultBuf:(id)visBuf
{
    self = [super init];
    if (!self)
        return nil;
    _cb = KVM_RETAIN(cb);
    _visibilityResultBuffer = visBuf ? KVM_RETAIN(visBuf) : nil;
    pthread_mutex_init(&_lock, NULL);
    _childEncoders = [[NSMutableArray alloc] init];
    _syncedReadLinearTexs = [[NSMutableArray alloc] init];
    _dirtyWriteLinearTexs = [[NSMutableArray alloc] init];
    _ended = NO;
    return self;
}

- (void)dealloc
{
    if (!_ended)
        [self endEncoding];
    pthread_mutex_destroy(&_lock);
    KVM_RELEASE(_childEncoders);
    _childEncoders = nil;
    KVM_RELEASE(_syncedReadLinearTexs);
    _syncedReadLinearTexs = nil;
    KVM_RELEASE(_dirtyWriteLinearTexs);
    _dirtyWriteLinearTexs = nil;
    KVM_RELEASE(_visibilityResultBuffer);
    KVM_RELEASE(_label);
    KVM_RELEASE(_cb);
    KVM_SUPER_DEALLOC();
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLParallelRenderCommandEncoder") == 0 ||
               strcmp(pn, "MTLCommandEncoder") == 0 ||
               strcmp(pn, "MTLCommandEncoderSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (id)device { return [_cb device]; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }

- (id)renderCommandEncoder
{
    pthread_mutex_lock(&_lock);
    if (_ended) {
        pthread_mutex_unlock(&_lock);
        return nil;
    }
    KidoVirtioMTLRenderCommandEncoder *sub =
        [[KidoVirtioMTLRenderCommandEncoder alloc] initParallelChildWithCommandBuffer:_cb
                                                                  visibilityResultBuf:_visibilityResultBuffer];
    if (sub)
        [_childEncoders addObject:sub];
    pthread_mutex_unlock(&_lock);
    return KVM_AUTORELEASE(sub);
}

- (void)setColorStoreAction:(NSUInteger)storeAction atIndex:(NSUInteger)colorAttachmentIndex { (void)storeAction; (void)colorAttachmentIndex; }
- (void)setColorStoreActionOptions:(NSUInteger)storeActionOptions atIndex:(NSUInteger)colorAttachmentIndex { (void)storeActionOptions; (void)colorAttachmentIndex; }
- (void)setDepthStoreAction:(NSUInteger)storeAction { (void)storeAction; }
- (void)setStencilStoreAction:(NSUInteger)storeAction { (void)storeAction; }
- (void)setDepthStoreActionOptions:(NSUInteger)storeActionOptions { (void)storeActionOptions; }
- (void)setStencilStoreActionOptions:(NSUInteger)storeActionOptions { (void)storeActionOptions; }

/* OpenGL-on-Metal render encoder SPI methods consumed by AppleMetalOpenGLRenderer. */
- (void)setDepthCleared {}
- (void)setStencilCleared {}
- (void)setLineWidth:(float)width { (void)width; }
- (void)setPointSize:(float)size { (void)size; }
- (void)setProvokingVertexMode:(NSUInteger)mode { (void)mode; }
- (void)setPrimitiveRestartEnabled:(BOOL)enabled index:(NSUInteger)index { (void)enabled; (void)index; }
- (void)setViewportTransformEnabled:(BOOL)enabled { (void)enabled; }
- (void)setColorResolveTexture:(id)texture slice:(NSUInteger)slice depthPlane:(NSUInteger)depthPlane
                         level:(NSUInteger)level atIndex:(NSUInteger)index
{
    (void)texture; (void)slice; (void)depthPlane; (void)level; (void)index;
}
- (void)setColorResolveTexture:(id)texture slice:(NSUInteger)slice depthPlane:(NSUInteger)depthPlane
                         level:(NSUInteger)level yInvert:(BOOL)yInvert atIndex:(NSUInteger)index
{
    (void)texture; (void)slice; (void)depthPlane; (void)level; (void)yInvert; (void)index;
}
- (void)setDepthResolveTexture:(id)texture slice:(NSUInteger)slice depthPlane:(NSUInteger)depthPlane
                         level:(NSUInteger)level
{
    (void)texture; (void)slice; (void)depthPlane; (void)level;
}
- (void)setDepthResolveTexture:(id)texture slice:(NSUInteger)slice depthPlane:(NSUInteger)depthPlane
                         level:(NSUInteger)level yInvert:(BOOL)yInvert
{
    (void)texture; (void)slice; (void)depthPlane; (void)level; (void)yInvert;
}
- (void)setStencilResolveTexture:(id)texture slice:(NSUInteger)slice depthPlane:(NSUInteger)depthPlane
                           level:(NSUInteger)level
{
    (void)texture; (void)slice; (void)depthPlane; (void)level;
}
- (void)setStencilResolveTexture:(id)texture slice:(NSUInteger)slice depthPlane:(NSUInteger)depthPlane
                           level:(NSUInteger)level yInvert:(BOOL)yInvert
{
    (void)texture; (void)slice; (void)depthPlane; (void)level; (void)yInvert;
}
- (void)pushDebugGroup:(NSString *)string { (void)string; }
- (void)popDebugGroup {}
- (void)insertDebugSignpost:(NSString *)string { (void)string; }

- (void)endEncoding
{
    pthread_mutex_lock(&_lock);
    if (_ended) {
        pthread_mutex_unlock(&_lock);
        return;
    }
    _ended = YES;
    NSArray *children = [_childEncoders copy];
    [_childEncoders removeAllObjects];
    pthread_mutex_unlock(&_lock);

    /* Merge per-child command streams and alias sets in creation order, enforcing
     * the per-encoder residency cap across all children of this render pass. */
    KvmUsedResourceRec *mergedUsed = NULL;
    size_t mergedUsedCnt = 0u;
    size_t mergedUsedCap = 0u;
    for (id item in children) {
        KidoVirtioMTLRenderCommandEncoder *child = (KidoVirtioMTLRenderCommandEncoder *)item;
        if (child->_localEncodeFailed)
            _cb->_encodeFailed = YES;
        for (id obj in child->_localRetainedObjects)
            [_cb kidoRetainObject:obj];
        for (id buf in child->_localNoCopyBuffers)
            [_cb kidoTrackNoCopyBuffer:(KidoVirtioMTLBuffer *)buf];
        for (id tex in child->_localIOSurfaceReadTexs)
            [_cb kidoSyncIOSurfaceTextureForRead:tex];
        for (id tex in child->_localIOSurfaceWrittenTexs)
            [_cb kidoMarkIOSurfaceTextureWritten:(KidoVirtioMTLTexture *)tex];
        for (id lr in child->_localNeedB2TLinearTexs) {
            KidoVirtioMTLTexture *linRoot = (KidoVirtioMTLTexture *)lr;
            if (![_syncedReadLinearTexs containsObject:linRoot]) {
                if ([_cb kidoEmitLinearTextureSync:linRoot
                                       texToBuffer:NO
                               insertBeforeEncoder:YES
                                   wrapBlitEncoder:YES]) {
                    [_syncedReadLinearTexs addObject:linRoot];
                }
            }
        }
        if (child->_localStreamLen > 0u) {
            if (child->_usedResCount == 0u) {
                [_cb kidoAppendBytes:child->_localStream length:child->_localStreamLen];
            } else {
                size_t pos = 0u;
                while (pos + sizeof(struct kmtl_cmd_hdr) <= child->_localStreamLen) {
                    struct kmtl_cmd_hdr ch;
                    memcpy(&ch, child->_localStream + pos, sizeof(ch));
                    if (ch.size < sizeof(ch) || ch.size > child->_localStreamLen - pos) {
                        _cb->_encodeFailed = YES;
                        break;
                    }
                    if (ch.op == KMTL_CMD_USE_RESOURCE &&
                        ch.size == sizeof(struct kmtl_cmd_use_resource)) {
                        struct kmtl_cmd_use_resource inCmd;
                        struct kmtl_cmd_use_resource outCmd;
                        memcpy(&inCmd, child->_localStream + pos, sizeof(inCmd));
                        int r = KvmUsedResMergeOrAppend(&mergedUsed, &mergedUsedCnt, &mergedUsedCap,
                                                        inCmd.handle, inCmd.kind,
                                                        inCmd.usage, inCmd.stages, &outCmd);
                        if (r < 0) {
                            _cb->_encodeFailed = YES;
                            break;
                        }
                        if (r > 0 && [_cb kidoTryConsumeUseResourceSlot])
                            [_cb kidoAppendBytes:&outCmd length:sizeof(outCmd)];
                    } else {
                        [_cb kidoAppendBytes:(child->_localStream + pos) length:ch.size];
                    }
                    pos += ch.size;
                }
            }
        }
        for (id dr in child->_dirtyWriteLinearTexs) {
            if (![_dirtyWriteLinearTexs containsObject:dr])
                [_dirtyWriteLinearTexs addObject:dr];
        }
        free(child->_localStream);
        child->_localStream = NULL;
        child->_localStreamLen = 0u;
        child->_localStreamCap = 0u;
        [child->_localRetainedObjects removeAllObjects];
        [child->_localNoCopyBuffers removeAllObjects];
        [child->_localIOSurfaceReadTexs removeAllObjects];
        [child->_localIOSurfaceWrittenTexs removeAllObjects];
        [child->_localNeedB2TLinearTexs removeAllObjects];
        [child->_dirtyWriteLinearTexs removeAllObjects];
    }
    free(mergedUsed);
    KVM_RELEASE(children);

    [_cb kidoEmitEndAndFlushDirtyLinearTexs:_dirtyWriteLinearTexs];
    [_syncedReadLinearTexs removeAllObjects];
    [_cb kidoEndActiveEncoder];
}

@end
