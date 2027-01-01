/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMTLComputeBlit.h"
#import "KidoVirtioMTLDevice.h"
#import "KidoVirtioMTLResources.h"
#import "KidoVirtioMTLTexture.h"
#include <stdlib.h>
#include <string.h>

/* --- KidoVirtioMTLComputeCommandEncoder --- */

@implementation KidoVirtioMTLComputeCommandEncoder

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (instancetype)initWithCommandBuffer:(KidoVirtioMTLCommandBuffer *)cb
{
    self = [super init];
    if (!self)
        return nil;
    _cb = KVM_RETAIN(cb);
    return self;
}

- (void)kidoFreeSavedBytes
{
    for (uint32_t hm = _curBytesHeapMask; hm != 0u; hm &= (hm - 1u)) {
        uint32_t i = (uint32_t)__builtin_ctz(hm);
        free(_curBytesHeap[i]);
        _curBytesHeap[i] = NULL;
        _curBytesHeapCap[i] = 0u;
    }
    _curBytesHeapMask = 0u;
}

- (const uint8_t *)kidoSavedBytesPtrAtIndex:(uint32_t)index
{
    if (!_curSlotIsBytes[index] || _curBytesLen[index] == 0u)
        return NULL;
    return (index < 8u && _curBytesLen[index] <= sizeof(_curBytesInline[0]))
               ? _curBytesInline[index]
               : _curBytesHeap[index];
}

- (void)dealloc
{
    if (!_ended)
        [self endEncoding];
    [self kidoFreeSavedBytes];
    KVM_RELEASE(_syncedReadLinearTexs);
    _syncedReadLinearTexs = nil;
    KVM_RELEASE(_dirtyWriteLinearTexs);
    _dirtyWriteLinearTexs = nil;
    KVM_RELEASE(_usedLinearReadTexs);
    _usedLinearReadTexs = nil;
    KVM_RELEASE(_usedLinearWriteTexs);
    _usedLinearWriteTexs = nil;
    free(_usedRes);
    _usedRes = NULL;
    _usedResCount = 0u;
    _usedResCap = 0u;
    KVM_RELEASE(_label);
    KVM_RELEASE(_cb);
    KVM_SUPER_DEALLOC();
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLComputeCommandEncoder") == 0 ||
               strcmp(pn, "MTLComputeCommandEncoderSPI") == 0 ||
               strcmp(pn, "MTLCommandEncoder") == 0 ||
               strcmp(pn, "MTLCommandEncoderSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (id)device { return [_cb device]; }
- (NSUInteger)dispatchType { return _dispatchType; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }

- (void)setComputePipelineState:(id)state
{
    if (_ended || !state)
        return;
    BOOL samePSO = (_curPSO == state);
    if (!samePSO || _hasDispatched)
        _psoEpoch++;
    if (samePSO)
        return;
    [_cb kidoRetainObject:state];
    _curPSO = state;
    struct kmtl_cmd_set_pipeline cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_PIPELINE;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.pso_handle = KvmResourceHandle(state);
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
}

- (void)setBuffer:(id)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_BUFFER_SLOTS)
        return;
    if (_curBufBound[index] && !_curSlotIsBytes[index] &&
        _curBuffers[index] == buffer && _curBufOffsets[index] == (uint64_t)offset) {
        return;
    }
    uint64_t baseOff = 0ULL;
    BOOL isHeapBuf = NO;
    if (buffer) {
        [_cb kidoRetainObject:buffer];
        KvmTrackBufferIfNoCopy(_cb, buffer);
        if ([buffer isKindOfClass:[KidoVirtioMTLBuffer class]]) {
            KidoVirtioMTLBuffer *kb = (KidoVirtioMTLBuffer *)buffer;
            baseOff = [kb kidoBaseOffset];
            isHeapBuf = (kb->_heap != nil);
        } else {
            baseOff = KvmBufferBaseOffset(buffer);
        }
    }
    if (isHeapBuf)
        _curHeapBufMask |= (1u << (uint32_t)index);
    else
        _curHeapBufMask &= ~(1u << (uint32_t)index);
    _curSlotIsBytesMask &= ~(1u << (uint32_t)index);
    _curBytesDispatchedMask &= ~(1u << (uint32_t)index);
    _curSlotIsBytes[index] = NO;
    _curBytesLen[index] = 0u;
    _curBufBound[index] = YES;
    _curBuffers[index] = buffer;
    _curBufOffsets[index] = (uint64_t)offset;
    _curBufBaseOffsets[index] = baseOff;

    struct kmtl_cmd_set_buffer cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_BUFFER;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.buf_handle = KvmResourceHandle(buffer);
    cmd.offset = KvmAddBufferOffset(baseOff, offset);
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
}

- (void)setBuffers:(const id *)buffers offsets:(const NSUInteger *)offsets withRange:(NSRange)range
{
    if (_ended || !buffers)
        return;
    for (NSUInteger i = 0; i < range.length; i++) {
        [self setBuffer:buffers[i] offset:(offsets ? offsets[i] : 0u) atIndex:(range.location + i)];
    }
}

- (void)setBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_BUFFER_SLOTS)
        return;
    if (_curBufBound[index] && !_curSlotIsBytes[index] &&
        _curBufOffsets[index] == (uint64_t)offset) {
        return;
    }
    _curBufOffsets[index] = (uint64_t)offset;
    struct kmtl_cmd_set_buffer_offset cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_BUFFER_OFFSET;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.offset = KvmAddBufferOffset(_curBufBaseOffsets[index], offset);
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
}

- (void)setBuffer:(id)buffer offset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
{
    (void)stride;
    [self setBuffer:buffer offset:offset atIndex:index];
}

- (void)setBuffers:(const id *)buffers offsets:(const NSUInteger *)offsets attributeStrides:(const NSUInteger *)strides withRange:(NSRange)range
{
    (void)strides;
    [self setBuffers:buffers offsets:offsets withRange:range];
}

- (void)setBufferOffset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
{
    (void)stride;
    [self setBufferOffset:offset atIndex:index];
}

- (void)setBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_BUFFER_SLOTS)
        return;
    uint32_t bit = 1u << (uint32_t)index;
    if (bytes && length > 0u && length <= KMTL_MAX_SET_BYTES) {
        /* Only suppress identical setBytes before any dispatch uses this slot;
         * a compute kernel may write through a device pointer bound via setBytes. */
        if (_curSlotIsBytes[index] && (_curBytesDispatchedMask & bit) == 0u &&
            _curBytesLen[index] == (uint32_t)length) {
            const uint8_t *prev = [self kidoSavedBytesPtrAtIndex:(uint32_t)index];
            if (prev && memcmp(prev, bytes, (size_t)length) == 0)
                return;
        }
        _curBuffers[index] = nil;
        _curHeapBufMask &= ~bit;
        _curBufOffsets[index] = 0ULL;
        _curBufBaseOffsets[index] = 0ULL;
        _curBufBound[index] = YES;
        if (index < 8u && length <= sizeof(_curBytesInline[0])) {
            memcpy(_curBytesInline[index], bytes, (size_t)length);
            _curBytesLen[index] = (uint32_t)length;
            _curSlotIsBytes[index] = YES;
        } else {
            if (_curBytesHeapCap[index] < (uint32_t)length) {
                uint8_t *nb = (uint8_t *)realloc(_curBytesHeap[index], (size_t)length);
                if (nb) {
                    _curBytesHeap[index] = nb;
                    _curBytesHeapCap[index] = (uint32_t)length;
                    _curBytesHeapMask |= bit;
                }
            }
            if (_curBytesHeap[index] && _curBytesHeapCap[index] >= (uint32_t)length) {
                memcpy(_curBytesHeap[index], bytes, (size_t)length);
                _curBytesLen[index] = (uint32_t)length;
                _curSlotIsBytes[index] = YES;
            } else {
                _curBytesLen[index] = 0u;
                _curSlotIsBytes[index] = NO;
            }
        }
        _curBytesDispatchedMask &= ~bit;
        if (_curSlotIsBytes[index])
            _curSlotIsBytesMask |= bit;
        else
            _curSlotIsBytesMask &= ~bit;
    } else {
        _curBuffers[index] = nil;
        _curHeapBufMask &= ~bit;
        _curBufOffsets[index] = 0ULL;
        _curBufBaseOffsets[index] = 0ULL;
        _curBufBound[index] = YES;
        _curBytesLen[index] = 0u;
        _curSlotIsBytes[index] = NO;
        _curSlotIsBytesMask &= ~bit;
        _curBytesDispatchedMask &= ~bit;
    }
    KvmEncodeSetBytes(_cb, KMTL_CMD_SET_BYTES, bytes, length, index);
}

- (void)setBytes:(const void *)bytes length:(NSUInteger)length attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
{
    (void)stride;
    [self setBytes:bytes length:length atIndex:index];
}

- (void)setTexture:(id)texture atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_TEXTURE_SLOTS)
        return;
    BOOL sameTex = (_curTexBound[index] && _curTextures[index] == texture);
    _curTextures[index] = texture;
    _curTexBound[index] = YES;
    _texBindEpoch[index] = _psoEpoch;
    _texBoundSinceLastDispatch[index] = (texture != nil);
    if (sameTex) {
        if (!texture)
            return;
        if ([texture isKindOfClass:[KidoVirtioMTLTexture class]]) {
            KidoVirtioMTLTexture *kt = (KidoVirtioMTLTexture *)texture;
            KidoVirtioMTLTexture *root = kt->_parent ? (KidoVirtioMTLTexture *)[kt->_parent rootResource] : kt;
            if (root && !root->_iosurface && !root->_aliasBuf && !root->_heap)
                return;
        }
    }
    if (texture) {
        [_cb kidoRetainObject:texture];
        KvmSyncIOSurfaceTextureForRead(_cb, texture);
        if ([texture isKindOfClass:[KidoVirtioMTLTexture class]]) {
            KidoVirtioMTLTexture *kt = (KidoVirtioMTLTexture *)texture;
            KidoVirtioMTLTexture *root = kt->_parent ? (KidoVirtioMTLTexture *)[kt->_parent rootResource] : kt;
            BOOL shaderWritable = (root && root->_iosurfaceCheckDMAContent)
                ? kt->_explicitShaderWrite
                : ((kt->_usage & 0x2u) != 0u);
            if (shaderWritable) /* ShaderWrite */
                [_cb kidoMarkIOSurfaceTextureWritten:kt];
            KidoVirtioMTLTexture *linRoot = [kt kidoLinearAliasRoot];
            if (linRoot) {
                _hasAnyLinearTex = YES;
                if (!_hasDispatched && ![_syncedReadLinearTexs containsObject:linRoot]) {
                    if ([_cb kidoEmitLinearTextureSync:linRoot
                                           texToBuffer:NO
                                   insertBeforeEncoder:YES
                                       wrapBlitEncoder:YES]) {
                        if (!_syncedReadLinearTexs)
                            _syncedReadLinearTexs = [[NSMutableArray alloc] init];
                        [_syncedReadLinearTexs addObject:linRoot];
                    }
                }
            }
        }
    }
    struct kmtl_cmd_set_texture cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_COMPUTE_TEXTURE;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.tex_handle = KvmResourceHandle(texture);
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
}

- (void)setTextures:(const id *)textures withRange:(NSRange)range
{
    if (_ended || !textures)
        return;
    for (NSUInteger i = 0; i < range.length; i++) {
        [self setTexture:textures[i] atIndex:(range.location + i)];
    }
}

- (void)setSamplerState:(id)sampler atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_SAMPLER_SLOTS)
        return;
    uint32_t bit = 1u << (uint32_t)index;
    if ((_curSamplerBoundMask & bit) != 0u && !_curSamplerHasClamp[index] &&
        _curSamplers[index] == sampler) {
        return;
    }
    if (sampler)
        [_cb kidoRetainObject:sampler];
    _curSamplerBoundMask |= bit;
    _curSamplers[index] = sampler;
    _curSamplerHasClamp[index] = NO;
    _curSamplerLodMin[index] = 0.0f;
    _curSamplerLodMax[index] = 0.0f;
    struct kmtl_cmd_set_sampler cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_COMPUTE_SAMPLER;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.sampler_handle = KvmResourceHandle(sampler);
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
}

- (void)setSamplerStates:(const id *)samplers withRange:(NSRange)range
{
    if (_ended || !samplers)
        return;
    for (NSUInteger i = 0; i < range.length; i++) {
        [self setSamplerState:samplers[i] atIndex:(range.location + i)];
    }
}

- (void)setSamplerState:(id)sampler
            lodMinClamp:(float)lodMinClamp
            lodMaxClamp:(float)lodMaxClamp
                atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_SAMPLER_SLOTS)
        return;
    uint32_t bit = 1u << (uint32_t)index;
    if ((_curSamplerBoundMask & bit) != 0u && _curSamplerHasClamp[index] &&
        _curSamplers[index] == sampler &&
        _curSamplerLodMin[index] == lodMinClamp &&
        _curSamplerLodMax[index] == lodMaxClamp) {
        return;
    }
    if (sampler)
        [_cb kidoRetainObject:sampler];
    _curSamplerBoundMask |= bit;
    _curSamplers[index] = sampler;
    _curSamplerHasClamp[index] = YES;
    _curSamplerLodMin[index] = lodMinClamp;
    _curSamplerLodMax[index] = lodMaxClamp;
    struct kmtl_cmd_set_sampler cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_COMPUTE_SAMPLER;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.flags = KMTL_CMD_SAMPLER_FLAG_LOD_CLAMP;
    cmd.sampler_handle = KvmResourceHandle(sampler);
    cmd.lod_min = lodMinClamp;
    cmd.lod_max = lodMaxClamp;
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
}

- (void)setSamplerStates:(const id *)samplers
            lodMinClamps:(const float *)lodMinClamps
            lodMaxClamps:(const float *)lodMaxClamps
               withRange:(NSRange)range
{
    if (_ended || !samplers)
        return;
    for (NSUInteger i = 0; i < range.length; i++) {
        float lo = lodMinClamps ? lodMinClamps[i] : 0.0f;
        float hi = lodMaxClamps ? lodMaxClamps[i] : 3.40282347e+38f;
        [self setSamplerState:samplers[i] lodMinClamp:lo lodMaxClamp:hi atIndex:(range.location + i)];
    }
}

- (void)setThreadgroupMemoryLength:(NSUInteger)length atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_BUFFER_SLOTS)
        return;
    uint32_t alignedLen = 0u;
    if (length > 0u) {
        if (length > (NSUInteger)(UINT32_MAX - 15u)) {
            _cb->_encodeFailed = YES;
            return;
        }
        alignedLen = (uint32_t)((length + 15u) & ~(NSUInteger)15u);
    }
    if (_curTgMemSet[index] && _curTgMem[index] == alignedLen)
        return;
    _curTgMem[index] = alignedLen;
    _curTgMemSet[index] = YES;
    struct kmtl_cmd_set_tg_mem cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_SET_TG_MEM;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.length = alignedLen;
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
}

- (void)kidoReplayComputeBindings
{
    if (_ended)
        return;
    if (_curPSO) {
        struct kmtl_cmd_set_pipeline cmd;
        memset(&cmd, 0, sizeof(cmd));
        cmd.hdr.op = KMTL_CMD_SET_PIPELINE;
        cmd.hdr.size = (uint32_t)sizeof(cmd);
        cmd.pso_handle = KvmResourceHandle(_curPSO);
        [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
    }
    for (uint32_t i = 0u; i < KMTL_MAX_BUFFER_SLOTS; i++) {
        const uint8_t *savedBytes = [self kidoSavedBytesPtrAtIndex:i];
        if (savedBytes && _curBytesLen[i] > 0u) {
            KvmEncodeSetBytes(_cb, KMTL_CMD_SET_BYTES, savedBytes, _curBytesLen[i], i);
        } else if (_curBuffers[i]) {
            struct kmtl_cmd_set_buffer cmd;
            memset(&cmd, 0, sizeof(cmd));
            cmd.hdr.op = KMTL_CMD_SET_BUFFER;
            cmd.hdr.size = (uint32_t)sizeof(cmd);
            cmd.index = i;
            cmd.buf_handle = KvmResourceHandle(_curBuffers[i]);
            cmd.offset = KvmAddBufferOffset(_curBufBaseOffsets[i], (NSUInteger)_curBufOffsets[i]);
            [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
        }
        if (_curTgMemSet[i]) {
            struct kmtl_cmd_set_tg_mem tg;
            memset(&tg, 0, sizeof(tg));
            tg.hdr.op = KMTL_CMD_SET_TG_MEM;
            tg.hdr.size = (uint32_t)sizeof(tg);
            tg.index = i;
            tg.length = _curTgMem[i];
            [_cb kidoAppendBytes:&tg length:sizeof(tg)];
        }
    }
    for (uint32_t i = 0u; i < KMTL_MAX_TEXTURE_SLOTS; i++) {
        if (_curTextures[i]) {
            struct kmtl_cmd_set_texture cmd;
            memset(&cmd, 0, sizeof(cmd));
            cmd.hdr.op = KMTL_CMD_SET_COMPUTE_TEXTURE;
            cmd.hdr.size = (uint32_t)sizeof(cmd);
            cmd.index = i;
            cmd.tex_handle = KvmResourceHandle(_curTextures[i]);
            [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
        }
    }
    for (uint32_t i = 0u; i < KMTL_MAX_SAMPLER_SLOTS; i++) {
        if (_curSamplers[i]) {
            struct kmtl_cmd_set_sampler cmd;
            memset(&cmd, 0, sizeof(cmd));
            cmd.hdr.op = KMTL_CMD_SET_COMPUTE_SAMPLER;
            cmd.hdr.size = (uint32_t)sizeof(cmd);
            cmd.index = i;
            cmd.flags = _curSamplerHasClamp[i] ? KMTL_CMD_SAMPLER_FLAG_LOD_CLAMP : 0u;
            cmd.sampler_handle = KvmResourceHandle(_curSamplers[i]);
            cmd.lod_min = _curSamplerLodMin[i];
            cmd.lod_max = _curSamplerLodMax[i];
            [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
        }
    }
    for (size_t i = 0u; i < _usedResCount; i++) {
        if (![_cb kidoTryConsumeUseResourceSlot])
            break;
        struct kmtl_cmd_use_resource cmd;
        memset(&cmd, 0, sizeof(cmd));
        cmd.hdr.op = KMTL_CMD_USE_RESOURCE;
        cmd.hdr.size = (uint32_t)sizeof(cmd);
        cmd.handle = _usedRes[i].handle;
        cmd.kind = _usedRes[i].kind;
        cmd.usage = _usedRes[i].usage;
        cmd.stages = _usedRes[i].stages;
        [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
    }
}

- (void)kidoPrepareLinearAliasesBeforeDispatchWithIndirectBuffer:(id)indirectBuf
{
    if (!_hasDispatched || !_hasAnyLinearTex)
        return;

    NSMutableArray *toFlushT2B = nil;
    NSMutableArray *toSyncB2T = nil;
    for (id item in _dirtyWriteLinearTexs) {
        KidoVirtioMTLTexture *dirtyRoot = (KidoVirtioMTLTexture *)item;
        BOOL conflict = (indirectBuf != nil && KvmResourcesAlias(dirtyRoot, indirectBuf));
        for (uint32_t s = 0u; !conflict && s < KMTL_MAX_BUFFER_SLOTS; s++) {
            if (_curBuffers[s] && KvmResourcesAlias(dirtyRoot, _curBuffers[s]))
                conflict = YES;
        }
        for (uint32_t t = 0u; !conflict && t < KMTL_MAX_TEXTURE_SLOTS; t++) {
            if (_curTextures[t] && [_curTextures[t] isKindOfClass:[KidoVirtioMTLTexture class]]) {
                KidoVirtioMTLTexture *otherRoot = [(KidoVirtioMTLTexture *)_curTextures[t] kidoLinearAliasRoot];
                if (otherRoot && otherRoot != dirtyRoot && KvmResourcesAlias(dirtyRoot, otherRoot))
                    conflict = YES;
            }
        }
        for (id uItem in _usedLinearReadTexs) {
            KidoVirtioMTLTexture *otherRoot = (KidoVirtioMTLTexture *)uItem;
            if (otherRoot && otherRoot != dirtyRoot && KvmResourcesAlias(dirtyRoot, otherRoot)) {
                conflict = YES;
                break;
            }
        }
        if (conflict) {
            if (!toFlushT2B)
                toFlushT2B = [[NSMutableArray alloc] init];
            if (![toFlushT2B containsObject:dirtyRoot])
                [toFlushT2B addObject:dirtyRoot];
        }
    }

    /* Fixed-point closure: every bound linear texture needing B->T forces any overlapping
     * dirty root (including itself) to flush T->B first, and every flushed dirty root forces
     * any overlapping bound linear texture to refresh B->T. */
    BOOL changed = YES;
    while (changed) {
        changed = NO;
        for (uint32_t t = 0u; t < KMTL_MAX_TEXTURE_SLOTS; t++) {
            if (!_curTextures[t] || ![_curTextures[t] isKindOfClass:[KidoVirtioMTLTexture class]])
                continue;
            KidoVirtioMTLTexture *linRoot = [(KidoVirtioMTLTexture *)_curTextures[t] kidoLinearAliasRoot];
            if (!linRoot)
                continue;
            BOOL needsSync = ![_syncedReadLinearTexs containsObject:linRoot];
            if (!needsSync && toFlushT2B) {
                for (id fItem in toFlushT2B) {
                    KidoVirtioMTLTexture *fr = (KidoVirtioMTLTexture *)fItem;
                    if (fr != linRoot && KvmResourcesAlias(fr, linRoot)) {
                        needsSync = YES;
                        break;
                    }
                }
            }
            if (needsSync) {
                if (!toSyncB2T)
                    toSyncB2T = [[NSMutableArray alloc] init];
                if (![toSyncB2T containsObject:linRoot]) {
                    [toSyncB2T addObject:linRoot];
                    changed = YES;
                }
            }
        }
        for (id uItem in _usedLinearReadTexs) {
            KidoVirtioMTLTexture *linRoot = (KidoVirtioMTLTexture *)uItem;
            BOOL needsSync = ![_syncedReadLinearTexs containsObject:linRoot];
            if (!needsSync && toFlushT2B) {
                for (id fItem in toFlushT2B) {
                    KidoVirtioMTLTexture *fr = (KidoVirtioMTLTexture *)fItem;
                    if (fr != linRoot && KvmResourcesAlias(fr, linRoot)) {
                        needsSync = YES;
                        break;
                    }
                }
            }
            if (needsSync) {
                if (!toSyncB2T)
                    toSyncB2T = [[NSMutableArray alloc] init];
                if (![toSyncB2T containsObject:linRoot]) {
                    [toSyncB2T addObject:linRoot];
                    changed = YES;
                }
            }
        }
        if (toSyncB2T) {
            for (id sItem in toSyncB2T) {
                KidoVirtioMTLTexture *sr = (KidoVirtioMTLTexture *)sItem;
                for (id dItem in _dirtyWriteLinearTexs) {
                    KidoVirtioMTLTexture *dr = (KidoVirtioMTLTexture *)dItem;
                    if (KvmResourcesAlias(dr, sr)) {
                        if (!toFlushT2B)
                            toFlushT2B = [[NSMutableArray alloc] init];
                        if (![toFlushT2B containsObject:dr]) {
                            [toFlushT2B addObject:dr];
                            changed = YES;
                        }
                    }
                }
            }
        }
    }

    if ((toFlushT2B && [toFlushT2B count] > 0u) || (toSyncB2T && [toSyncB2T count] > 0u)) {
        struct kmtl_cmd_hdr hdr;
        memset(&hdr, 0, sizeof(hdr));
        hdr.op = KMTL_CMD_END_ENCODER;
        hdr.size = (uint32_t)sizeof(hdr);
        BOOL splitOk = [_cb kidoAppendBytes:&hdr length:sizeof(hdr)];

        if (splitOk) {
            hdr.op = KMTL_CMD_BEGIN_BLIT;
            splitOk = [_cb kidoAppendBytes:&hdr length:sizeof(hdr)];
        }
        for (id item in toFlushT2B) {
            if (!splitOk)
                break;
            KidoVirtioMTLTexture *r = (KidoVirtioMTLTexture *)item;
            if ([_cb kidoEmitLinearTextureSync:r texToBuffer:YES insertBeforeEncoder:NO wrapBlitEncoder:NO]) {
                [_dirtyWriteLinearTexs removeObject:r];
                /* Invalidate any inactive overlapping linear textures so later dispatches re-sync. */
                for (NSInteger i = (NSInteger)[_syncedReadLinearTexs count] - 1; i >= 0; i--) {
                    KidoVirtioMTLTexture *other =
                        (KidoVirtioMTLTexture *)[_syncedReadLinearTexs objectAtIndex:(NSUInteger)i];
                    if (other != r && KvmResourcesAlias(other, r))
                        [_syncedReadLinearTexs removeObjectAtIndex:(NSUInteger)i];
                }
            } else {
                splitOk = NO;
                break;
            }
        }
        for (id item in toSyncB2T) {
            if (!splitOk)
                break;
            KidoVirtioMTLTexture *r = (KidoVirtioMTLTexture *)item;
            if ([_cb kidoEmitLinearTextureSync:r texToBuffer:NO insertBeforeEncoder:NO wrapBlitEncoder:NO]) {
                if (!_syncedReadLinearTexs)
                    _syncedReadLinearTexs = [[NSMutableArray alloc] init];
                if (![_syncedReadLinearTexs containsObject:r])
                    [_syncedReadLinearTexs addObject:r];
            } else {
                splitOk = NO;
                break;
            }
        }
        if (splitOk) {
            hdr.op = KMTL_CMD_END_ENCODER;
            splitOk = [_cb kidoAppendBytes:&hdr length:sizeof(hdr)];
        }
        if (splitOk) {
            _cb->_curEncoderStartOffset = _cb->_streamLen;
            hdr.op = KMTL_CMD_BEGIN_COMPUTE;
            hdr.flags = KvmNormalizeDispatchType(_dispatchType);
            hdr.size = (uint32_t)sizeof(hdr);
            splitOk = [_cb kidoAppendBytes:&hdr length:sizeof(hdr)];
        }
        if (splitOk)
            [self kidoReplayComputeBindings];
    }

    KVM_RELEASE(toFlushT2B);
    KVM_RELEASE(toSyncB2T);
}

- (void)kidoNoteLinearAliasesAfterDispatch
{
    _hasDispatched = YES;
    _curBytesDispatchedMask |= _curSlotIsBytesMask;
    if (!_hasAnyLinearTex) {
        for (uint32_t hm = _curHeapBufMask; hm != 0u; hm &= (hm - 1u)) {
            uint32_t s = (uint32_t)__builtin_ctz(hm);
            if (_curBuffers[s])
                KvmMarkHeapBufferRangeDirty(_curBuffers[s], 0u, 0u);
        }
        return;
    }
    for (uint32_t t = 0u; t < KMTL_MAX_TEXTURE_SLOTS; t++) {
        if (!_curTextures[t] || ![_curTextures[t] isKindOfClass:[KidoVirtioMTLTexture class]])
            continue;
        KidoVirtioMTLTexture *linRoot = [(KidoVirtioMTLTexture *)_curTextures[t] kidoLinearAliasRoot];
        if (linRoot && (linRoot->_usage & 0x2u) != 0u) {
            BOOL hasAliasingBuf = NO;
            for (uint32_t s = 0u; s < KMTL_MAX_BUFFER_SLOTS; s++) {
                if (_curBuffers[s] && KvmResourcesAlias(linRoot, _curBuffers[s])) {
                    hasAliasingBuf = YES;
                    break;
                }
            }
            /* Avoid clobbering newer writes to an aliasing buffer from a dangling texture slot
             * left over across a PSO change or untouched Read|Write slot from an earlier dispatch. */
            BOOL skipDangling = hasAliasingBuf &&
                (_texBindEpoch[t] != _psoEpoch ||
                 ((linRoot->_usage & 0x1u) != 0u && !_texBoundSinceLastDispatch[t]));
            if (!skipDangling && ![_dirtyWriteLinearTexs containsObject:linRoot]) {
                if (!_dirtyWriteLinearTexs)
                    _dirtyWriteLinearTexs = [[NSMutableArray alloc] init];
                [_dirtyWriteLinearTexs addObject:linRoot];
            }
        }
    }
    memset(_texBoundSinceLastDispatch, 0, sizeof(_texBoundSinceLastDispatch));
    for (id wItem in _usedLinearWriteTexs) {
        if (![_dirtyWriteLinearTexs containsObject:wItem]) {
            if (!_dirtyWriteLinearTexs)
                _dirtyWriteLinearTexs = [[NSMutableArray alloc] init];
            [_dirtyWriteLinearTexs addObject:wItem];
        }
    }
    /* If any buffer was bound in this dispatch, invalidate cached B->T read state for
     * linear textures aliasing that buffer range so subsequent dispatches re-sync. */
    for (uint32_t s = 0u; s < KMTL_MAX_BUFFER_SLOTS; s++) {
        if (!_curBuffers[s])
            continue;
        KvmMarkHeapBufferRangeDirty(_curBuffers[s], 0u, 0u);
        for (NSInteger i = (NSInteger)[_syncedReadLinearTexs count] - 1; i >= 0; i--) {
            KidoVirtioMTLTexture *r = (KidoVirtioMTLTexture *)[_syncedReadLinearTexs objectAtIndex:(NSUInteger)i];
            if (KvmResourcesAlias(r, _curBuffers[s]))
                [_syncedReadLinearTexs removeObjectAtIndex:(NSUInteger)i];
        }
    }
}

- (void)setImageblockWidth:(NSUInteger)width height:(NSUInteger)height { (void)width; (void)height; }
- (void)setStageInRegion:(MTLRegion)region { (void)region; }
- (void)setStageInRegionWithIndirectBuffer:(id)indirectBuffer indirectBufferOffset:(NSUInteger)offset
{
    (void)indirectBuffer; (void)offset;
}

- (void)dispatchThreadgroups:(MTLSize)threadgroupsPerGrid
       threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup
{
    if (_ended)
        return;
    [self kidoPrepareLinearAliasesBeforeDispatchWithIndirectBuffer:nil];
    struct kmtl_cmd_dispatch cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_DISPATCH_THREADGROUPS;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.gx = threadgroupsPerGrid.width;
    cmd.gy = threadgroupsPerGrid.height;
    cmd.gz = threadgroupsPerGrid.depth;
    cmd.tx = threadsPerThreadgroup.width;
    cmd.ty = threadsPerThreadgroup.height;
    cmd.tz = threadsPerThreadgroup.depth;
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
    [self kidoNoteLinearAliasesAfterDispatch];
}

- (void)dispatchThreads:(MTLSize)threadsPerGrid
  threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup
{
    if (_ended)
        return;
    [self kidoPrepareLinearAliasesBeforeDispatchWithIndirectBuffer:nil];
    struct kmtl_cmd_dispatch cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_DISPATCH_THREADS;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.gx = threadsPerGrid.width;
    cmd.gy = threadsPerGrid.height;
    cmd.gz = threadsPerGrid.depth;
    cmd.tx = threadsPerThreadgroup.width;
    cmd.ty = threadsPerThreadgroup.height;
    cmd.tz = threadsPerThreadgroup.depth;
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
    [self kidoNoteLinearAliasesAfterDispatch];
}

- (void)dispatchThreadgroupsWithIndirectBuffer:(id)indirectBuffer
                          indirectBufferOffset:(NSUInteger)indirectBufferOffset
                         threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup
{
    if (_ended || !indirectBuffer)
        return;
    [_cb kidoRetainObject:indirectBuffer];
    KvmTrackBufferIfNoCopy(_cb, indirectBuffer);
    [self kidoPrepareLinearAliasesBeforeDispatchWithIndirectBuffer:indirectBuffer];
    struct kmtl_cmd_dispatch_indirect cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_DISPATCH_INDIRECT;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.buf_handle = KvmResourceHandle(indirectBuffer);
    cmd.offset = KvmAddBufferOffset(KvmBufferBaseOffset(indirectBuffer), indirectBufferOffset);
    cmd.tx = threadsPerThreadgroup.width;
    cmd.ty = threadsPerThreadgroup.height;
    cmd.tz = threadsPerThreadgroup.depth;
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
    [self kidoNoteLinearAliasesAfterDispatch];
}

static uint32_t
KvmComputeMapResourceUsage(NSUInteger usage)
{
    uint32_t u = 0u;
    if (usage & 1u) u |= KMTL_RES_USAGE_READ;
    if (usage & 2u) u |= KMTL_RES_USAGE_WRITE;
    if (usage & 4u) u |= KMTL_RES_USAGE_SAMPLE;
    return u ? u : KMTL_RES_USAGE_READ;
}

- (void)kidoRecordAndEmitUseResourceHandle:(uint64_t)h kind:(uint32_t)kind usage:(uint32_t)u
{
    if (_ended || h == 0ULL || kind == 0u)
        return;
    KidoVirtioMTLDevice *dev = (KidoVirtioMTLDevice *)[self device];
    if (!dev || ![dev kidoSupportsGPUAddress])
        return;
    struct kmtl_cmd_use_resource cmd;
    int r = KvmUsedResMergeOrAppend(&_usedRes, &_usedResCount, &_usedResCap,
                                    h, kind, u, KMTL_RES_STAGE_COMPUTE, &cmd);
    if (r < 0) _cb->_encodeFailed = YES;
    else if (r > 0 && [_cb kidoTryConsumeUseResourceSlot]) [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
}

- (void)kidoUseTexture:(KidoVirtioMTLTexture *)kt
                 usage:(uint32_t)mapped
       onlySyncIfDirty:(BOOL)onlySyncIfDirty
{
    if (!kt)
        return;
    [_cb kidoRetainObject:kt];
    if (mapped & (KMTL_RES_USAGE_READ | KMTL_RES_USAGE_SAMPLE))
        KvmSyncIOSurfaceTextureForRead(_cb, kt);
    if (mapped & KMTL_RES_USAGE_WRITE)
        [_cb kidoMarkIOSurfaceTextureWritten:kt];
    KidoVirtioMTLTexture *linRoot = [kt kidoLinearAliasRoot];
    if (linRoot) {
        _hasAnyLinearTex = YES;
        if (linRoot->_aliasBuf)
            KvmTrackBufferIfNoCopy(_cb, linRoot->_aliasBuf);
        if (mapped & (KMTL_RES_USAGE_READ | KMTL_RES_USAGE_SAMPLE)) {
            if (![_usedLinearReadTexs containsObject:linRoot]) {
                if (!_usedLinearReadTexs)
                    _usedLinearReadTexs = [[NSMutableArray alloc] init];
                [_usedLinearReadTexs addObject:linRoot];
            }
            if (!onlySyncIfDirty || [linRoot kidoNeedsLinearAliasB2TSync]) {
                if (!_hasDispatched && ![_syncedReadLinearTexs containsObject:linRoot]) {
                    if ([_cb kidoEmitLinearTextureSync:linRoot
                                           texToBuffer:NO
                                   insertBeforeEncoder:YES
                                       wrapBlitEncoder:YES]) {
                        if (!_syncedReadLinearTexs)
                            _syncedReadLinearTexs = [[NSMutableArray alloc] init];
                        [_syncedReadLinearTexs addObject:linRoot];
                    }
                }
            } else if (![_syncedReadLinearTexs containsObject:linRoot]) {
                if (!_syncedReadLinearTexs)
                    _syncedReadLinearTexs = [[NSMutableArray alloc] init];
                [_syncedReadLinearTexs addObject:linRoot];
            }
        }
        if (mapped & KMTL_RES_USAGE_WRITE) {
            if (![_usedLinearWriteTexs containsObject:linRoot]) {
                if (!_usedLinearWriteTexs)
                    _usedLinearWriteTexs = [[NSMutableArray alloc] init];
                [_usedLinearWriteTexs addObject:linRoot];
            }
        }
    }
    [self kidoRecordAndEmitUseResourceHandle:KvmResourceHandle(kt)
                                        kind:KMTL_RES_KIND_TEXTURE
                                       usage:mapped];
}

- (void)useResource:(id)resource usage:(NSUInteger)usage
{
    if (_ended || !resource)
        return;
    uint32_t mapped = KvmComputeMapResourceUsage(usage);
    if ([resource isKindOfClass:[KidoVirtioMTLBuffer class]]) {
        [_cb kidoRetainObject:resource];
        KvmTrackBufferIfNoCopy(_cb, resource);
        if (mapped & KMTL_RES_USAGE_WRITE)
            KvmMarkHeapBufferRangeDirty(resource, 0u, 0u);
        [self kidoRecordAndEmitUseResourceHandle:KvmResourceHandle(resource)
                                            kind:KMTL_RES_KIND_BUFFER
                                           usage:mapped];
    } else if ([resource isKindOfClass:[KidoVirtioMTLTexture class]]) {
        [self kidoUseTexture:(KidoVirtioMTLTexture *)resource
                       usage:mapped
             onlySyncIfDirty:NO];
    } else {
        [_cb kidoRetainObject:resource];
    }
}

- (void)useResources:(const id *)resources count:(NSUInteger)count usage:(NSUInteger)usage
{
    for (NSUInteger i = 0; resources && i < count; i++) {
        if (resources[i])
            [self useResource:resources[i] usage:usage];
    }
}

- (void)useHeap:(id)heap
{
    if (_ended || !heap)
        return;
    [_cb kidoRetainObject:heap];
    if ([heap isKindOfClass:[KidoVirtioMTLHeap class]]) {
        KidoVirtioMTLHeap *kh = (KidoVirtioMTLHeap *)heap;
        if (kh->_backingBuffer) {
            KvmTrackBufferIfNoCopy(_cb, kh->_backingBuffer);
            [self kidoRecordAndEmitUseResourceHandle:kh->_backingBuffer->_handle
                                                kind:KMTL_RES_KIND_BUFFER
                                               usage:KMTL_RES_USAGE_READ];
        }
        NSArray *liveTexs = [kh kidoCopyLiveTextures];
        for (id tex in liveTexs) {
            if ([tex isKindOfClass:[KidoVirtioMTLTexture class]]) {
                [self kidoUseTexture:(KidoVirtioMTLTexture *)tex
                               usage:(KMTL_RES_USAGE_READ | KMTL_RES_USAGE_SAMPLE)
                     onlySyncIfDirty:YES];
            }
        }
        KVM_RELEASE(liveTexs);
    }
}

- (void)useHeaps:(const id *)heaps count:(NSUInteger)count
{
    for (NSUInteger i = 0; heaps && i < count; i++) {
        if (heaps[i])
            [self useHeap:heaps[i]];
    }
}

- (void)updateFence:(id)fence { (void)fence; }
- (void)waitForFence:(id)fence { (void)fence; }

- (void)memoryBarrierWithScope:(NSUInteger)scope
{
    if (_ended)
        return;
    struct kmtl_cmd_barrier cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_MEMORY_BARRIER;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.scope = (uint32_t)scope;
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
}

- (void)memoryBarrierWithResources:(const id *)resources count:(NSUInteger)count
{
    (void)resources; (void)count;
    [self memoryBarrierWithScope:3u]; /* Buffers | Textures */
}

- (void)pushDebugGroup:(NSString *)string { (void)string; }
- (void)popDebugGroup {}
- (void)insertDebugSignpost:(NSString *)string { (void)string; }

- (void)endEncoding
{
    if (_ended)
        return;
    _ended = YES;
    [_cb kidoEmitEndAndFlushDirtyLinearTexs:_dirtyWriteLinearTexs];
    [_syncedReadLinearTexs removeAllObjects];
    [self kidoFreeSavedBytes];
    _curPSO = nil;
    _curHeapBufMask = 0u;
    _curSamplerBoundMask = 0u;
    _curSlotIsBytesMask = 0u;
    _curBytesDispatchedMask = 0u;
    _hasAnyLinearTex = NO;
    [_cb kidoEndActiveEncoder];
}

@end

/* --- KidoVirtioMTLBlitCommandEncoder --- */

static BOOL
KvmCheckBufferRange(id bufObj, NSUInteger offset, NSUInteger size)
{
    if (!bufObj || ![bufObj isKindOfClass:[KidoVirtioMTLBuffer class]])
        return YES;
    KidoVirtioMTLBuffer *b = (KidoVirtioMTLBuffer *)bufObj;
    return (offset <= b->_length && size <= b->_length - offset);
}

static BOOL
KvmBlitFullyCoversLinearRoot(KidoVirtioMTLTexture *dt,
                             KidoVirtioMTLTexture *dRoot,
                             NSUInteger dstSlice,
                             NSUInteger dstLevel,
                             MTLOrigin dstOrigin,
                             MTLSize srcSize)
{
    if (!dt || !dRoot || dt->_parent != nil)
        return NO;
    if ([dRoot kidoTotalSliceCount] != 1u)
        return NO;
    NSUInteger effDepth = srcSize.depth > 0u ? srcSize.depth : 1u;
    NSUInteger rootDepth = dRoot->_depth > 0u ? dRoot->_depth : 1u;
    return (dstSlice == 0u &&
            dstLevel == 0u &&
            dstOrigin.x == 0u && dstOrigin.y == 0u && dstOrigin.z == 0u &&
            srcSize.width == dRoot->_width &&
            srcSize.height == dRoot->_height &&
            effDepth == rootDepth);
}

@implementation KidoVirtioMTLBlitCommandEncoder

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (instancetype)initWithCommandBuffer:(KidoVirtioMTLCommandBuffer *)cb
{
    self = [super init];
    if (!self)
        return nil;
    _cb = KVM_RETAIN(cb);
    return self;
}

- (void)dealloc
{
    if (!_ended)
        [self endEncoding];
    KVM_RELEASE(_freshLinearTexs);
    _freshLinearTexs = nil;
    KVM_RELEASE(_label);
    KVM_RELEASE(_cb);
    KVM_SUPER_DEALLOC();
}

- (void)kidoInvalidateFreshLinearForResource:(id)resObj
{
    if (!resObj || !_freshLinearTexs)
        return;
    for (NSInteger i = (NSInteger)[_freshLinearTexs count] - 1; i >= 0; i--) {
        KidoVirtioMTLTexture *r = (KidoVirtioMTLTexture *)[_freshLinearTexs objectAtIndex:(NSUInteger)i];
        if (KvmResourcesAlias(r, resObj))
            [_freshLinearTexs removeObjectAtIndex:(NSUInteger)i];
    }
}

- (void)kidoEnsureLinearTextureFreshForRead:(id)texObj
{
    if (!texObj || ![texObj isKindOfClass:[KidoVirtioMTLTexture class]])
        return;
    KidoVirtioMTLTexture *root = [(KidoVirtioMTLTexture *)texObj kidoLinearAliasRoot];
    if (!root || [_freshLinearTexs containsObject:root])
        return;
    if ([_cb kidoEmitLinearTextureSync:root texToBuffer:NO insertBeforeEncoder:NO wrapBlitEncoder:NO]) {
        if (!_freshLinearTexs)
            _freshLinearTexs = [[NSMutableArray alloc] init];
        [_freshLinearTexs addObject:root];
    }
}

- (void)kidoFlushLinearTextureWriteToBuffer:(id)texObj
{
    if (!texObj || ![texObj isKindOfClass:[KidoVirtioMTLTexture class]])
        return;
    KidoVirtioMTLTexture *root = [(KidoVirtioMTLTexture *)texObj kidoLinearAliasRoot];
    if (!root)
        return;
    if ([_cb kidoEmitLinearTextureSync:root texToBuffer:YES insertBeforeEncoder:NO wrapBlitEncoder:NO]) {
        [self kidoInvalidateFreshLinearForResource:root];
        if (!_freshLinearTexs)
            _freshLinearTexs = [[NSMutableArray alloc] init];
        [_freshLinearTexs addObject:root];
    }
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLBlitCommandEncoder") == 0 ||
               strcmp(pn, "MTLBlitCommandEncoderSPI") == 0 ||
               strcmp(pn, "MTLCommandEncoder") == 0 ||
               strcmp(pn, "MTLCommandEncoderSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (id)device { return [_cb device]; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }

- (void)copyFromBuffer:(id)sourceBuffer
          sourceOffset:(NSUInteger)sourceOffset
              toBuffer:(id)destinationBuffer
     destinationOffset:(NSUInteger)destinationOffset
                  size:(NSUInteger)size
{
    if (_ended || !sourceBuffer || !destinationBuffer || size == 0)
        return;
    if (!KvmCheckBufferRange(sourceBuffer, sourceOffset, size) ||
        !KvmCheckBufferRange(destinationBuffer, destinationOffset, size)) {
        return;
    }
    [_cb kidoRetainObject:sourceBuffer];
    [_cb kidoRetainObject:destinationBuffer];
    KvmTrackBufferIfNoCopy(_cb, sourceBuffer);
    KvmTrackBufferIfNoCopy(_cb, destinationBuffer);
    uint64_t dstHandle = KvmResourceHandle(destinationBuffer);
    struct kmtl_cmd_blit_copy cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_BLIT_COPY_BUFFER;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.src_handle = KvmResourceHandle(sourceBuffer);
    cmd.src_offset = KvmAddBufferOffset(KvmBufferBaseOffset(sourceBuffer), sourceOffset);
    cmd.dst_handle = dstHandle;
    cmd.dst_offset = KvmAddBufferOffset(KvmBufferBaseOffset(destinationBuffer), destinationOffset);
    cmd.size = size;
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
    KvmMarkHeapBufferRangeDirty(destinationBuffer, destinationOffset, size);
    [self kidoInvalidateFreshLinearForResource:destinationBuffer];
}

- (void)fillBuffer:(id)buffer range:(NSRange)range value:(uint8_t)value
{
    if (_ended || !buffer || range.length == 0)
        return;
    if (!KvmCheckBufferRange(buffer, range.location, range.length))
        return;
    [_cb kidoRetainObject:buffer];
    KvmTrackBufferIfNoCopy(_cb, buffer);
    uint64_t dstHandle = KvmResourceHandle(buffer);
    struct kmtl_cmd_blit_fill cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_BLIT_FILL_BUFFER;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.dst_handle = dstHandle;
    cmd.offset = KvmAddBufferOffset(KvmBufferBaseOffset(buffer), range.location);
    cmd.size = range.length;
    cmd.value = value;
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
    KvmMarkHeapBufferRangeDirty(buffer, range.location, range.length);
    [self kidoInvalidateFreshLinearForResource:buffer];
}

- (void)copyFromBuffer:(id)sourceBuffer
          sourceOffset:(NSUInteger)sourceOffset
     sourceBytesPerRow:(NSUInteger)sourceBytesPerRow
   sourceBytesPerImage:(NSUInteger)sourceBytesPerImage
            sourceSize:(MTLSize)sourceSize
             toTexture:(id)destinationTexture
      destinationSlice:(NSUInteger)destinationSlice
      destinationLevel:(NSUInteger)destinationLevel
     destinationOrigin:(MTLOrigin)destinationOrigin
{
    [self copyFromBuffer:sourceBuffer
            sourceOffset:sourceOffset
       sourceBytesPerRow:sourceBytesPerRow
     sourceBytesPerImage:sourceBytesPerImage
              sourceSize:sourceSize
               toTexture:destinationTexture
        destinationSlice:destinationSlice
        destinationLevel:destinationLevel
       destinationOrigin:destinationOrigin
                 options:0u];
}

- (void)copyFromBuffer:(id)sourceBuffer
          sourceOffset:(NSUInteger)sourceOffset
     sourceBytesPerRow:(NSUInteger)sourceBytesPerRow
   sourceBytesPerImage:(NSUInteger)sourceBytesPerImage
            sourceSize:(MTLSize)sourceSize
             toTexture:(id)destinationTexture
      destinationSlice:(NSUInteger)destinationSlice
      destinationLevel:(NSUInteger)destinationLevel
     destinationOrigin:(MTLOrigin)destinationOrigin
               options:(NSUInteger)options
{
    if (_ended || !sourceBuffer || !destinationTexture)
        return;
    if (!KvmCheckBufferRange(sourceBuffer, sourceOffset, 1u))
        return;
    [_cb kidoRetainObject:sourceBuffer];
    [_cb kidoRetainObject:destinationTexture];
    KvmTrackBufferIfNoCopy(_cb, sourceBuffer);
    if ([destinationTexture isKindOfClass:[KidoVirtioMTLTexture class]]) {
        KidoVirtioMTLTexture *dt = (KidoVirtioMTLTexture *)destinationTexture;
        KvmSyncIOSurfaceTextureForRead(_cb, dt);
        [_cb kidoMarkIOSurfaceTextureWritten:dt];
        KidoVirtioMTLTexture *dRoot = [dt kidoLinearAliasRoot];
        if (dRoot && !KvmBlitFullyCoversLinearRoot(dt, dRoot, destinationSlice, destinationLevel,
                                                   destinationOrigin, sourceSize)) {
            [self kidoEnsureLinearTextureFreshForRead:dRoot];
        }
    }
    struct kmtl_cmd_blit_buf_tex cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.buf_handle = KvmResourceHandle(sourceBuffer);
    cmd.buf_offset = KvmAddBufferOffset(KvmBufferBaseOffset(sourceBuffer), sourceOffset);
    cmd.bytes_per_row = sourceBytesPerRow;
    cmd.bytes_per_image = sourceBytesPerImage;
    cmd.tex_handle = KvmResourceHandle(destinationTexture);
    cmd.slice = (uint32_t)destinationSlice;
    cmd.level = (uint32_t)destinationLevel;
    cmd.ox = (uint32_t)destinationOrigin.x;
    cmd.oy = (uint32_t)destinationOrigin.y;
    cmd.oz = (uint32_t)destinationOrigin.z;
    cmd.w = (uint32_t)sourceSize.width;
    cmd.h = (uint32_t)sourceSize.height;
    cmd.d = (uint32_t)(sourceSize.depth > 0 ? sourceSize.depth : 1);
    cmd.options = (uint32_t)options;
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
    [self kidoFlushLinearTextureWriteToBuffer:destinationTexture];
}

- (void)copyFromTexture:(id)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
           sourceOrigin:(MTLOrigin)sourceOrigin
             sourceSize:(MTLSize)sourceSize
               toBuffer:(id)destinationBuffer
      destinationOffset:(NSUInteger)destinationOffset
 destinationBytesPerRow:(NSUInteger)destinationBytesPerRow
destinationBytesPerImage:(NSUInteger)destinationBytesPerImage
{
    [self copyFromTexture:sourceTexture
              sourceSlice:sourceSlice
              sourceLevel:sourceLevel
             sourceOrigin:sourceOrigin
               sourceSize:sourceSize
                 toBuffer:destinationBuffer
        destinationOffset:destinationOffset
   destinationBytesPerRow:destinationBytesPerRow
 destinationBytesPerImage:destinationBytesPerImage
                  options:0u];
}

- (void)copyFromTexture:(id)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
           sourceOrigin:(MTLOrigin)sourceOrigin
             sourceSize:(MTLSize)sourceSize
               toBuffer:(id)destinationBuffer
      destinationOffset:(NSUInteger)destinationOffset
 destinationBytesPerRow:(NSUInteger)destinationBytesPerRow
destinationBytesPerImage:(NSUInteger)destinationBytesPerImage
                options:(NSUInteger)options
{
    if (_ended || !sourceTexture || !destinationBuffer)
        return;
    if (!KvmCheckBufferRange(destinationBuffer, destinationOffset, 1u))
        return;
    [_cb kidoRetainObject:sourceTexture];
    [_cb kidoRetainObject:destinationBuffer];
    KvmSyncIOSurfaceTextureForRead(_cb, sourceTexture);
    [self kidoEnsureLinearTextureFreshForRead:sourceTexture];
    KvmTrackBufferIfNoCopy(_cb, destinationBuffer);
    uint64_t dstHandle = KvmResourceHandle(destinationBuffer);
    struct kmtl_cmd_blit_buf_tex cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.buf_handle = dstHandle;
    cmd.buf_offset = KvmAddBufferOffset(KvmBufferBaseOffset(destinationBuffer), destinationOffset);
    cmd.bytes_per_row = destinationBytesPerRow;
    cmd.bytes_per_image = destinationBytesPerImage;
    cmd.tex_handle = KvmResourceHandle(sourceTexture);
    cmd.slice = (uint32_t)sourceSlice;
    cmd.level = (uint32_t)sourceLevel;
    cmd.ox = (uint32_t)sourceOrigin.x;
    cmd.oy = (uint32_t)sourceOrigin.y;
    cmd.oz = (uint32_t)sourceOrigin.z;
    cmd.w = (uint32_t)sourceSize.width;
    cmd.h = (uint32_t)sourceSize.height;
    cmd.d = (uint32_t)(sourceSize.depth > 0 ? sourceSize.depth : 1);
    cmd.options = (uint32_t)options;
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
    KvmMarkHeapBufferRangeDirty(destinationBuffer, destinationOffset, 0u);
    [self kidoInvalidateFreshLinearForResource:destinationBuffer];
}

- (void)copyFromTexture:(id)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
           sourceOrigin:(MTLOrigin)sourceOrigin
             sourceSize:(MTLSize)sourceSize
              toTexture:(id)destinationTexture
       destinationSlice:(NSUInteger)destinationSlice
       destinationLevel:(NSUInteger)destinationLevel
      destinationOrigin:(MTLOrigin)destinationOrigin
{
    if (_ended || !sourceTexture || !destinationTexture)
        return;
    [_cb kidoRetainObject:sourceTexture];
    [_cb kidoRetainObject:destinationTexture];
    KvmSyncIOSurfaceTextureForRead(_cb, sourceTexture);
    [self kidoEnsureLinearTextureFreshForRead:sourceTexture];
    if ([destinationTexture isKindOfClass:[KidoVirtioMTLTexture class]]) {
        KidoVirtioMTLTexture *dt = (KidoVirtioMTLTexture *)destinationTexture;
        KvmSyncIOSurfaceTextureForRead(_cb, dt);
        [_cb kidoMarkIOSurfaceTextureWritten:dt];
        KidoVirtioMTLTexture *dRoot = [dt kidoLinearAliasRoot];
        if (dRoot && !KvmBlitFullyCoversLinearRoot(dt, dRoot, destinationSlice, destinationLevel,
                                                   destinationOrigin, sourceSize)) {
            [self kidoEnsureLinearTextureFreshForRead:dRoot];
        }
    }
    struct kmtl_cmd_blit_tex_tex cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_BLIT_COPY_TEXTURE_TO_TEXTURE;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.src_handle = KvmResourceHandle(sourceTexture);
    cmd.dst_handle = KvmResourceHandle(destinationTexture);
    cmd.src_slice = (uint32_t)sourceSlice;
    cmd.src_level = (uint32_t)sourceLevel;
    cmd.src_x = (uint32_t)sourceOrigin.x;
    cmd.src_y = (uint32_t)sourceOrigin.y;
    cmd.src_z = (uint32_t)sourceOrigin.z;
    cmd.w = (uint32_t)sourceSize.width;
    cmd.h = (uint32_t)sourceSize.height;
    cmd.d = (uint32_t)(sourceSize.depth > 0 ? sourceSize.depth : 1);
    cmd.dst_slice = (uint32_t)destinationSlice;
    cmd.dst_level = (uint32_t)destinationLevel;
    cmd.dst_x = (uint32_t)destinationOrigin.x;
    cmd.dst_y = (uint32_t)destinationOrigin.y;
    cmd.dst_z = (uint32_t)destinationOrigin.z;
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
    [self kidoFlushLinearTextureWriteToBuffer:destinationTexture];
}

- (void)copyFromTexture:(id)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
              toTexture:(id)destinationTexture
       destinationSlice:(NSUInteger)destinationSlice
       destinationLevel:(NSUInteger)destinationLevel
             sliceCount:(NSUInteger)sliceCount
             levelCount:(NSUInteger)levelCount
{
    if (_ended || ![sourceTexture isKindOfClass:[KidoVirtioMTLTexture class]] || !destinationTexture)
        return;
    KidoVirtioMTLTexture *st = (KidoVirtioMTLTexture *)sourceTexture;
    MTLOrigin zero = { 0, 0, 0 };
    for (NSUInteger sl = 0; sl < sliceCount; sl++) {
        for (NSUInteger lv = 0; lv < levelCount; lv++) {
            NSUInteger curLv = sourceLevel + lv;
            NSUInteger w = st->_width >> curLv; if (w == 0) w = 1;
            NSUInteger h = st->_height >> curLv; if (h == 0) h = 1;
            NSUInteger d = st->_depth >> curLv; if (d == 0) d = 1;
            MTLSize sz = { w, h, d };
            [self copyFromTexture:sourceTexture
                      sourceSlice:(sourceSlice + sl)
                      sourceLevel:curLv
                     sourceOrigin:zero
                       sourceSize:sz
                        toTexture:destinationTexture
                 destinationSlice:(destinationSlice + sl)
                 destinationLevel:(destinationLevel + lv)
                destinationOrigin:zero];
        }
    }
}

- (void)copyFromTexture:(id)sourceTexture toTexture:(id)destinationTexture
{
    if (_ended || ![sourceTexture isKindOfClass:[KidoVirtioMTLTexture class]] || !destinationTexture)
        return;
    KidoVirtioMTLTexture *st = (KidoVirtioMTLTexture *)sourceTexture;
    NSUInteger slices = st->_arrayLength > 0 ? st->_arrayLength : 1u;
    if (st->_textureType == MTLTextureTypeCube || st->_textureType == MTLTextureTypeCubeArray)
        slices *= 6u;
    NSUInteger levels = st->_mipmapLevelCount > 0 ? st->_mipmapLevelCount : 1u;
    [self copyFromTexture:sourceTexture
              sourceSlice:0
              sourceLevel:0
                toTexture:destinationTexture
         destinationSlice:0
         destinationLevel:0
               sliceCount:slices
               levelCount:levels];
}

- (void)generateMipmapsForTexture:(id)texture
{
    if (_ended || !texture)
        return;
    [_cb kidoRetainObject:texture];
    if ([texture isKindOfClass:[KidoVirtioMTLTexture class]]) {
        KvmSyncIOSurfaceTextureForRead(_cb, texture);
        [self kidoEnsureLinearTextureFreshForRead:texture];
        [_cb kidoMarkIOSurfaceTextureWritten:(KidoVirtioMTLTexture *)texture];
    }
    struct kmtl_cmd_blit_gen_mipmaps cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_BLIT_GENERATE_MIPMAPS;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.tex_handle = KvmResourceHandle(texture);
    [_cb kidoAppendBytes:&cmd length:sizeof(cmd)];
    [self kidoFlushLinearTextureWriteToBuffer:texture];
}

- (void)synchronizeResource:(id)resource
{
    if ([resource isKindOfClass:[KidoVirtioMTLTexture class]]) {
        KidoVirtioMTLTexture *kt = (KidoVirtioMTLTexture *)resource;
        [_cb kidoMarkIOSurfaceTextureNeedsCPUReadback:kt];
        KidoVirtioMTLTexture *linRoot = [kt kidoLinearAliasRoot];
        if (linRoot && linRoot->_aliasBuf)
            KvmTrackBufferIfNoCopy(_cb, linRoot->_aliasBuf);
    } else if ([resource isKindOfClass:[KidoVirtioMTLBuffer class]]) {
        KvmTrackBufferIfNoCopy(_cb, resource);
    }
}

- (void)synchronizeTexture:(id)texture slice:(NSUInteger)slice level:(NSUInteger)level
{
    (void)slice; (void)level;
    [self synchronizeResource:texture];
}

- (void)optimizeContentsForGPUAccess:(id)texture { (void)texture; }
- (void)optimizeContentsForGPUAccess:(id)texture slice:(NSUInteger)slice level:(NSUInteger)level { (void)texture; (void)slice; (void)level; }
- (void)optimizeContentsForCPUAccess:(id)texture { [self synchronizeResource:texture]; }
- (void)optimizeContentsForCPUAccess:(id)texture slice:(NSUInteger)slice level:(NSUInteger)level { (void)slice; (void)level; [self synchronizeResource:texture]; }
- (void)updateFence:(id)fence { (void)fence; }
- (void)waitForFence:(id)fence { (void)fence; }
- (void)pushDebugGroup:(NSString *)string { (void)string; }
- (void)popDebugGroup {}
- (void)insertDebugSignpost:(NSString *)string { (void)string; }

- (void)endEncoding
{
    if (_ended)
        return;
    _ended = YES;
    struct kmtl_cmd_hdr hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.op = KMTL_CMD_END_ENCODER;
    hdr.size = (uint32_t)sizeof(hdr);
    [_cb kidoAppendBytes:&hdr length:sizeof(hdr)];
    [_cb kidoEndActiveEncoder];
}

@end
