/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoMTL4Internal.h"
#include <stdlib.h>
#include <string.h>

enum {
    kMTL4SubNone        = 0u,
    kMTL4SubCompute     = 1u,
    kMTL4SubBlit        = 2u,
    kMTL4SubAccelStruct = 3u,
};

@implementation KidoMTL4ComputeCommandEncoder

- (instancetype)initWithCommandBuffer:(KidoMTL4CommandBuffer *)cmdBuf
                               device:(KidoMTLDevice *)device
                                 sink:(KidoMTL4LowerSink)sink
{
    self = [super init];
    if (self) {
        _cmdBuf = cmdBuf;
        _device = KMTL4_RETAIN(device);
        _sink = sink;
        _ended = NO;
        _subMode = kMTL4SubNone;
        _stages = 0;
    }
    return self;
}

- (void)dealloc
{
    if (!_ended)
        [self endEncoding];
    KMTL4_RELEASE(_argTable);
    KMTL4_RELEASE(_label);
    KMTL4_RELEASE(_device);
    KMTL4_SUPER_DEALLOC();
}

- (id<MTL4CommandBuffer>)commandBuffer { return _ended ? nil : _cmdBuf; }
- (MTLStages)stages { return _stages; }

- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label
{
    if (_label != label) {
        KMTL4_RELEASE(_label);
        _label = [label copy];
    }
}

/* --- Sub-pass Switching (Unifies Metal 4 Compute + Blit onto kmtl_proto) --- */

- (void)kidoResetEmittedComputeState
{
    _emittedPipelineHandle = 0;
    _emittedArgTable = nil;
    _emittedArgGen = 0;
    _emittedBufGen = 0;
    _emittedTexGen = 0;
    _emittedSampGen = 0;
    _emittedBufMask = 0;
    memset(_emittedBufKind, 0, sizeof(_emittedBufKind));
    _emittedTexMask[0] = 0;
    _emittedTexMask[1] = 0;
    _emittedSampMask = 0;
}

- (void)kidoEnsureSubMode:(uint8_t)target
{
    if (_subMode == target)
        return;
    if (_subMode != kMTL4SubNone) {
        struct kmtl_cmd_hdr endHdr;
        endHdr.op = KMTL_CMD_END_ENCODER;
        endHdr.flags = 0;
        endHdr.size = (uint32_t)sizeof(endHdr);
        _sink.appendCmd(_sink.ctx, &endHdr, sizeof(endHdr));
        if (_subMode == kMTL4SubCompute)
            [self kidoResetEmittedComputeState];
    }
    struct kmtl_cmd_hdr begHdr;
    if (target == kMTL4SubCompute)
        begHdr.op = KMTL_CMD_BEGIN_COMPUTE;
    else if (target == kMTL4SubAccelStruct)
        begHdr.op = KMTL_CMD_BEGIN_ACCEL_STRUCT;
    else
        begHdr.op = KMTL_CMD_BEGIN_BLIT;
    begHdr.flags = 0;
    begHdr.size = (uint32_t)sizeof(begHdr);
    _sink.appendCmd(_sink.ctx, &begHdr, sizeof(begHdr));
    _subMode = target;
}

- (void)kidoFlushComputeBindings
{
    if (_desiredPipelineHandle != 0 && _desiredPipelineHandle != _emittedPipelineHandle) {
        struct kmtl_cmd_set_pipeline pcmd;
        pcmd.hdr.op = KMTL_CMD_SET_PIPELINE;
        pcmd.hdr.flags = 0;
        pcmd.hdr.size = (uint32_t)sizeof(pcmd);
        pcmd.pso_handle = _desiredPipelineHandle;
        _sink.appendCmd(_sink.ctx, &pcmd, sizeof(pcmd));
        _emittedPipelineHandle = _desiredPipelineHandle;
    }

    KidoMTL4ArgumentTable *tbl = _argTable;
    if (!tbl)
        return;

    uint64_t gen = [tbl kidoGeneration];
    if (_emittedArgTable == tbl && _emittedArgGen == gen)
        return;

    BOOL sameTable = (_emittedArgTable == tbl);
    uint64_t bGen = [tbl kidoBufGen];
    if (!sameTable || _emittedBufGen != bGen) {
        const KidoMTL4ArgBufSlot *slots = [tbl kidoBufferSlots];
        uint32_t mask = [tbl kidoBufBoundMask] | _emittedBufMask;
        while (mask != 0) {
            uint32_t idx = (uint32_t)__builtin_ctz(mask);
            mask &= mask - 1u;
            uint32_t bit = (1u << idx);
            uint8_t wantKind = slots[idx].kind;
            uint64_t wantH = (wantKind != KMTL4_SLOT_NONE) ? slots[idx].handle : 0ULL;
            uint64_t wantOff = (wantH != 0 && wantKind != KMTL4_SLOT_ACCEL) ? slots[idx].offset : 0ULL;
            BOOL wasBound = (_emittedBufMask & bit) != 0;
            uint8_t prevKind = wasBound ? _emittedBufKind[idx] : KMTL4_SLOT_NONE;
            if (wasBound && prevKind == wantKind &&
                _emittedBufHandle[idx] == wantH && _emittedBufOffset[idx] == wantOff)
                continue;
            if (wantKind == KMTL4_SLOT_ACCEL) {
                struct kmtl_cmd_set_accel_struct acmd;
                acmd.hdr.op = KMTL_CMD_SET_COMPUTE_ACCEL_STRUCT;
                acmd.hdr.flags = 0;
                acmd.hdr.size = (uint32_t)sizeof(acmd);
                acmd.index = idx;
                acmd.reserved = 0;
                acmd.as_handle = wantH;
                _sink.appendCmd(_sink.ctx, &acmd, sizeof(acmd));
                _emittedBufKind[idx] = wantKind;
                _emittedBufHandle[idx] = wantH;
                _emittedBufOffset[idx] = 0;
                if (wantH != 0)
                    _emittedBufMask |= bit;
                else
                    _emittedBufMask &= ~bit;
            } else if (wasBound && prevKind == wantKind && wantH != 0 && _emittedBufHandle[idx] == wantH) {
                struct kmtl_cmd_set_buffer_offset ocmd;
                ocmd.hdr.op = KMTL_CMD_SET_BUFFER_OFFSET;
                ocmd.hdr.flags = 0;
                ocmd.hdr.size = (uint32_t)sizeof(ocmd);
                ocmd.index = idx;
                ocmd.reserved = 0;
                ocmd.offset = wantOff;
                _sink.appendCmd(_sink.ctx, &ocmd, sizeof(ocmd));
                _emittedBufOffset[idx] = wantOff;
            } else {
                struct kmtl_cmd_set_buffer bcmd;
                bcmd.hdr.op = KMTL_CMD_SET_BUFFER;
                bcmd.hdr.flags = 0;
                bcmd.hdr.size = (uint32_t)sizeof(bcmd);
                bcmd.index = idx;
                bcmd.reserved = 0;
                bcmd.buf_handle = wantH;
                bcmd.offset = wantOff;
                _sink.appendCmd(_sink.ctx, &bcmd, sizeof(bcmd));
                _emittedBufKind[idx] = wantKind;
                _emittedBufHandle[idx] = wantH;
                _emittedBufOffset[idx] = wantOff;
                if (wantH != 0)
                    _emittedBufMask |= bit;
                else
                    _emittedBufMask &= ~bit;
            }
        }
        _emittedBufGen = bGen;
    }

    uint64_t tGen = [tbl kidoTexGen];
    if (!sameTable || _emittedTexGen != tGen) {
        const uint64_t *texHandles = [tbl kidoTextureHandles];
        uint64_t masks[2] = {
            [tbl kidoTexBoundMaskLow] | _emittedTexMask[0],
            [tbl kidoTexBoundMaskHigh] | _emittedTexMask[1],
        };
        for (uint32_t w = 0; w < 2u; w++) {
            uint64_t m = masks[w];
            while (m != 0) {
                uint32_t bitIdx = (uint32_t)__builtin_ctzll(m);
                m &= m - 1ULL;
                uint32_t idx = (w << 6) | bitIdx;
                uint64_t bit = (1ULL << bitIdx);
                uint64_t wantH = texHandles[idx];
                BOOL wasBound = (_emittedTexMask[w] & bit) != 0;
                if (wasBound && _emittedTexHandle[idx] == wantH)
                    continue;
                if (!wasBound && wantH == 0)
                    continue;
                struct kmtl_cmd_set_texture tcmd;
                tcmd.hdr.op = KMTL_CMD_SET_COMPUTE_TEXTURE;
                tcmd.hdr.flags = 0;
                tcmd.hdr.size = (uint32_t)sizeof(tcmd);
                tcmd.index = idx;
                tcmd.reserved = 0;
                tcmd.tex_handle = wantH;
                _sink.appendCmd(_sink.ctx, &tcmd, sizeof(tcmd));
                _emittedTexHandle[idx] = wantH;
                if (wantH != 0)
                    _emittedTexMask[w] |= bit;
                else
                    _emittedTexMask[w] &= ~bit;
            }
        }
        _emittedTexGen = tGen;
    }

    uint64_t sGen = [tbl kidoSampGen];
    if (!sameTable || _emittedSampGen != sGen) {
        const uint64_t *sampHandles = [tbl kidoSamplerHandles];
        uint32_t mask = (uint32_t)[tbl kidoSampBoundMask] | (uint32_t)_emittedSampMask;
        while (mask != 0) {
            uint32_t idx = (uint32_t)__builtin_ctz(mask);
            mask &= mask - 1u;
            uint16_t bit = (uint16_t)(1u << idx);
            uint64_t wantH = sampHandles[idx];
            BOOL wasBound = (_emittedSampMask & bit) != 0;
            if (wasBound && _emittedSampHandle[idx] == wantH)
                continue;
            if (!wasBound && wantH == 0)
                continue;
            struct kmtl_cmd_set_sampler scmd;
            scmd.hdr.op = KMTL_CMD_SET_COMPUTE_SAMPLER;
            scmd.hdr.flags = 0;
            scmd.hdr.size = (uint32_t)sizeof(scmd);
            scmd.index = idx;
            scmd.flags = 0;
            scmd.sampler_handle = wantH;
            scmd.lod_min = 0.0f;
            scmd.lod_max = 0.0f;
            _sink.appendCmd(_sink.ctx, &scmd, sizeof(scmd));
            _emittedSampHandle[idx] = wantH;
            if (wantH != 0)
                _emittedSampMask |= bit;
            else
                _emittedSampMask &= (uint16_t)~bit;
        }
        _emittedSampGen = sGen;
    }

    _emittedArgTable = tbl;
    _emittedArgGen = gen;
}

/* --- Compute State & Dispatches --- */

- (void)setComputePipelineState:(id<MTLComputePipelineState>)state
{
    if (_ended || ![state isKindOfClass:[KidoMTLComputePipelineState class]])
        return;
    KidoMTLComputePipelineState *pso = (KidoMTLComputePipelineState *)state;
    _desiredPipelineHandle = [pso kidoHandle];
    _sink.retainObj(_sink.ctx, pso);
}

- (void)setThreadgroupMemoryLength:(NSUInteger)length atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_BUFFER_SLOTS || length > UINT32_MAX)
        return;
    [self kidoEnsureSubMode:kMTL4SubCompute];
    struct kmtl_cmd_set_tg_mem cmd;
    cmd.hdr.op = KMTL_CMD_SET_TG_MEM;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.length = (uint32_t)length;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)setImageblockWidth:(NSUInteger)width height:(NSUInteger)height
{
    (void)width;
    (void)height;
}

- (void)setArgumentTable:(id<MTL4ArgumentTable>)argumentTable
{
    if (_ended)
        return;
    if (argumentTable && ![argumentTable isKindOfClass:[KidoMTL4ArgumentTable class]])
        return;
    KidoMTL4ArgumentTable *tbl = (KidoMTL4ArgumentTable *)argumentTable;
    if (_argTable != tbl) {
        KMTL4_RELEASE(_argTable);
        _argTable = KMTL4_RETAIN(tbl);
    }
}

- (void)dispatchThreadgroups:(MTLSize)threadgroupsPerGrid
       threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup
{
    if (_ended)
        return;
    [self kidoEnsureSubMode:kMTL4SubCompute];
    [self kidoFlushComputeBindings];
    _stages |= MTLStageDispatch;

    struct kmtl_cmd_dispatch cmd;
    cmd.hdr.op = KMTL_CMD_DISPATCH_THREADGROUPS;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.gx = threadgroupsPerGrid.width;
    cmd.gy = threadgroupsPerGrid.height;
    cmd.gz = threadgroupsPerGrid.depth;
    cmd.tx = threadsPerThreadgroup.width;
    cmd.ty = threadsPerThreadgroup.height;
    cmd.tz = threadsPerThreadgroup.depth;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)dispatchThreads:(MTLSize)threadsPerGrid
  threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup
{
    if (_ended)
        return;
    [self kidoEnsureSubMode:kMTL4SubCompute];
    [self kidoFlushComputeBindings];
    _stages |= MTLStageDispatch;

    struct kmtl_cmd_dispatch cmd;
    cmd.hdr.op = KMTL_CMD_DISPATCH_THREADS;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.gx = threadsPerGrid.width;
    cmd.gy = threadsPerGrid.height;
    cmd.gz = threadsPerGrid.depth;
    cmd.tx = threadsPerThreadgroup.width;
    cmd.ty = threadsPerThreadgroup.height;
    cmd.tz = threadsPerThreadgroup.depth;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)dispatchThreadgroupsWithIndirectBuffer:(MTLGPUAddress)indirectBuffer
                         threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup
{
    if (_ended || indirectBuffer == 0 || (indirectBuffer & 3ULL) != 0)
        return;
    uint64_t h = 0;
    uint64_t off = 0;
    KidoMTLBuffer *ncBuf = nil;
    if (![_device kidoResolveGPUAddress:indirectBuffer outHandle:&h outOffset:&off outNoCopyBuf:&ncBuf])
        return;
    if (ncBuf)
        _sink.recordSyncIn(_sink.ctx, ncBuf);

    [self kidoEnsureSubMode:kMTL4SubCompute];
    [self kidoFlushComputeBindings];
    _stages |= MTLStageDispatch;

    struct kmtl_cmd_dispatch_indirect cmd;
    cmd.hdr.op = KMTL_CMD_DISPATCH_INDIRECT;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.buf_handle = h;
    cmd.offset = off;
    cmd.tx = threadsPerThreadgroup.width;
    cmd.ty = threadsPerThreadgroup.height;
    cmd.tz = threadsPerThreadgroup.depth;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

/* --- Unified Blit / Copy / Fill Operations --- */

- (void)copyFromBuffer:(id<MTLBuffer>)sourceBuffer
          sourceOffset:(NSUInteger)sourceOffset
              toBuffer:(id<MTLBuffer>)destinationBuffer
     destinationOffset:(NSUInteger)destinationOffset
                  size:(NSUInteger)size
{
    if (_ended || size == 0)
        return;
    if (![sourceBuffer isKindOfClass:[KidoMTLBuffer class]] ||
        ![destinationBuffer isKindOfClass:[KidoMTLBuffer class]])
        return;
    KidoMTLBuffer *src = (KidoMTLBuffer *)sourceBuffer;
    KidoMTLBuffer *dst = (KidoMTLBuffer *)destinationBuffer;
    if (sourceOffset > [src length] || size > [src length] - sourceOffset ||
        destinationOffset > [dst length] || size > [dst length] - destinationOffset)
        return;

    [self kidoEnsureSubMode:kMTL4SubBlit];
    _stages |= MTLStageBlit;
    _sink.retainObj(_sink.ctx, src);
    _sink.retainObj(_sink.ctx, dst);
    if ([src hasNoCopyPointer])
        _sink.recordSyncIn(_sink.ctx, src);
    if ([dst hasNoCopyPointer])
        _sink.recordWriteBack(_sink.ctx, dst, destinationOffset, size);

    struct kmtl_cmd_blit_copy cmd;
    cmd.hdr.op = KMTL_CMD_BLIT_COPY_BUFFER;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.src_handle = [src kidoHandle];
    cmd.src_offset = (uint64_t)sourceOffset;
    cmd.dst_handle = [dst kidoHandle];
    cmd.dst_offset = (uint64_t)destinationOffset;
    cmd.size = (uint64_t)size;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)fillBuffer:(id<MTLBuffer>)buffer range:(NSRange)range value:(uint8_t)value
{
    if (_ended || range.length == 0 || ![buffer isKindOfClass:[KidoMTLBuffer class]])
        return;
    KidoMTLBuffer *dst = (KidoMTLBuffer *)buffer;
    if (range.location > [dst length] || range.length > [dst length] - range.location)
        return;

    [self kidoEnsureSubMode:kMTL4SubBlit];
    _stages |= MTLStageBlit;
    _sink.retainObj(_sink.ctx, dst);
    if ([dst hasNoCopyPointer])
        _sink.recordWriteBack(_sink.ctx, dst, range.location, range.length);

    struct kmtl_cmd_blit_fill cmd;
    cmd.hdr.op = KMTL_CMD_BLIT_FILL_BUFFER;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.dst_handle = [dst kidoHandle];
    cmd.offset = (uint64_t)range.location;
    cmd.size = (uint64_t)range.length;
    cmd.value = value;
    memset(cmd.pad, 0, sizeof(cmd.pad));
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)copyFromBuffer:(id<MTLBuffer>)sourceBuffer
          sourceOffset:(NSUInteger)sourceOffset
     sourceBytesPerRow:(NSUInteger)sourceBytesPerRow
   sourceBytesPerImage:(NSUInteger)sourceBytesPerImage
            sourceSize:(MTLSize)sourceSize
             toTexture:(id<MTLTexture>)destinationTexture
      destinationSlice:(NSUInteger)destinationSlice
      destinationLevel:(NSUInteger)destinationLevel
     destinationOrigin:(MTLOrigin)destinationOrigin
               options:(MTLBlitOption)options
{
    if (_ended || ![sourceBuffer isKindOfClass:[KidoMTLBuffer class]] ||
        ![destinationTexture isKindOfClass:[KidoMTLTexture class]])
        return;
    KidoMTLBuffer *src = (KidoMTLBuffer *)sourceBuffer;
    KidoMTLTexture *dst = (KidoMTLTexture *)destinationTexture;
    MTLRegion dstRegion = { destinationOrigin, sourceSize };
    if (!KidoValidateTextureRegion(dst, dstRegion, destinationLevel, destinationSlice))
        return;
    MTLPixelFormat effFmt = KidoBlitEffectivePixelFormat([dst pixelFormat], options);
    size_t transferBytes = 0;
    if (!KidoRegionTransferBytesChecked(effFmt, sourceSize.width, sourceSize.height, sourceSize.depth,
                                        sourceBytesPerRow, sourceBytesPerImage, &transferBytes) ||
        transferBytes == 0)
        return;
    if (sourceOffset > [src length] || (uint64_t)sourceOffset > UINT64_MAX - (uint64_t)transferBytes)
        return;

    [self kidoEnsureSubMode:kMTL4SubBlit];
    _stages |= MTLStageBlit;
    _sink.retainObj(_sink.ctx, src);
    _sink.retainObj(_sink.ctx, dst);
    if ([src hasNoCopyPointer])
        _sink.recordSyncIn(_sink.ctx, src);

    struct kmtl_cmd_blit_buf_tex cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_BLIT_COPY_BUFFER_TO_TEXTURE;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.buf_handle = [src kidoHandle];
    cmd.buf_offset = (uint64_t)sourceOffset;
    cmd.bytes_per_row = (uint64_t)sourceBytesPerRow;
    cmd.bytes_per_image = (uint64_t)sourceBytesPerImage;
    cmd.tex_handle = [dst kidoHandle];
    cmd.slice = (uint32_t)destinationSlice;
    cmd.level = (uint32_t)destinationLevel;
    cmd.ox = (uint32_t)destinationOrigin.x;
    cmd.oy = (uint32_t)destinationOrigin.y;
    cmd.oz = (uint32_t)destinationOrigin.z;
    cmd.w = (uint32_t)sourceSize.width;
    cmd.h = (uint32_t)sourceSize.height;
    cmd.d = (uint32_t)sourceSize.depth;
    cmd.options = (uint32_t)options;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)copyFromBuffer:(id<MTLBuffer>)sourceBuffer
          sourceOffset:(NSUInteger)sourceOffset
     sourceBytesPerRow:(NSUInteger)sourceBytesPerRow
   sourceBytesPerImage:(NSUInteger)sourceBytesPerImage
            sourceSize:(MTLSize)sourceSize
             toTexture:(id<MTLTexture>)destinationTexture
      destinationSlice:(NSUInteger)destinationSlice
      destinationLevel:(NSUInteger)destinationLevel
     destinationOrigin:(MTLOrigin)destinationOrigin
{
    [self copyFromBuffer:sourceBuffer sourceOffset:sourceOffset
       sourceBytesPerRow:sourceBytesPerRow sourceBytesPerImage:sourceBytesPerImage
              sourceSize:sourceSize toTexture:destinationTexture
        destinationSlice:destinationSlice destinationLevel:destinationLevel
       destinationOrigin:destinationOrigin options:MTLBlitOptionNone];
}

- (void)copyFromTexture:(id<MTLTexture>)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
           sourceOrigin:(MTLOrigin)sourceOrigin
             sourceSize:(MTLSize)sourceSize
               toBuffer:(id<MTLBuffer>)destinationBuffer
      destinationOffset:(NSUInteger)destinationOffset
 destinationBytesPerRow:(NSUInteger)destinationBytesPerRow
destinationBytesPerImage:(NSUInteger)destinationBytesPerImage
                options:(MTLBlitOption)options
{
    if (_ended || ![sourceTexture isKindOfClass:[KidoMTLTexture class]] ||
        ![destinationBuffer isKindOfClass:[KidoMTLBuffer class]])
        return;
    KidoMTLTexture *src = (KidoMTLTexture *)sourceTexture;
    KidoMTLBuffer *dst = (KidoMTLBuffer *)destinationBuffer;
    MTLRegion srcRegion = { sourceOrigin, sourceSize };
    if (!KidoValidateTextureRegion(src, srcRegion, sourceLevel, sourceSlice))
        return;
    MTLPixelFormat effFmt = KidoBlitEffectivePixelFormat([src pixelFormat], options);
    size_t transferBytes = 0;
    if (!KidoRegionTransferBytesChecked(effFmt, sourceSize.width, sourceSize.height, sourceSize.depth,
                                        destinationBytesPerRow, destinationBytesPerImage, &transferBytes) ||
        transferBytes == 0)
        return;
    if (destinationOffset > [dst length] || (uint64_t)destinationOffset > UINT64_MAX - (uint64_t)transferBytes)
        return;

    [self kidoEnsureSubMode:kMTL4SubBlit];
    _stages |= MTLStageBlit;
    _sink.retainObj(_sink.ctx, src);
    _sink.retainObj(_sink.ctx, dst);
    if ([dst hasNoCopyPointer]) {
        NSUInteger rem = [dst length] - destinationOffset;
        NSUInteger wbLen = transferBytes < rem ? (NSUInteger)transferBytes : rem;
        if (wbLen > 0)
            _sink.recordWriteBack(_sink.ctx, dst, destinationOffset, wbLen);
    }

    struct kmtl_cmd_blit_buf_tex cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_BLIT_COPY_TEXTURE_TO_BUFFER;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.buf_handle = [dst kidoHandle];
    cmd.buf_offset = (uint64_t)destinationOffset;
    cmd.bytes_per_row = (uint64_t)destinationBytesPerRow;
    cmd.bytes_per_image = (uint64_t)destinationBytesPerImage;
    cmd.tex_handle = [src kidoHandle];
    cmd.slice = (uint32_t)sourceSlice;
    cmd.level = (uint32_t)sourceLevel;
    cmd.ox = (uint32_t)sourceOrigin.x;
    cmd.oy = (uint32_t)sourceOrigin.y;
    cmd.oz = (uint32_t)sourceOrigin.z;
    cmd.w = (uint32_t)sourceSize.width;
    cmd.h = (uint32_t)sourceSize.height;
    cmd.d = (uint32_t)sourceSize.depth;
    cmd.options = (uint32_t)options;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)copyFromTexture:(id<MTLTexture>)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
           sourceOrigin:(MTLOrigin)sourceOrigin
             sourceSize:(MTLSize)sourceSize
               toBuffer:(id<MTLBuffer>)destinationBuffer
      destinationOffset:(NSUInteger)destinationOffset
 destinationBytesPerRow:(NSUInteger)destinationBytesPerRow
destinationBytesPerImage:(NSUInteger)destinationBytesPerImage
{
    [self copyFromTexture:sourceTexture sourceSlice:sourceSlice sourceLevel:sourceLevel
             sourceOrigin:sourceOrigin sourceSize:sourceSize toBuffer:destinationBuffer
        destinationOffset:destinationOffset destinationBytesPerRow:destinationBytesPerRow
 destinationBytesPerImage:destinationBytesPerImage options:MTLBlitOptionNone];
}

- (void)copyFromTexture:(id<MTLTexture>)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
           sourceOrigin:(MTLOrigin)sourceOrigin
             sourceSize:(MTLSize)sourceSize
              toTexture:(id<MTLTexture>)destinationTexture
       destinationSlice:(NSUInteger)destinationSlice
       destinationLevel:(NSUInteger)destinationLevel
      destinationOrigin:(MTLOrigin)destinationOrigin
{
    if (_ended || ![sourceTexture isKindOfClass:[KidoMTLTexture class]] ||
        ![destinationTexture isKindOfClass:[KidoMTLTexture class]])
        return;
    KidoMTLTexture *src = (KidoMTLTexture *)sourceTexture;
    KidoMTLTexture *dst = (KidoMTLTexture *)destinationTexture;

    [self kidoEnsureSubMode:kMTL4SubBlit];
    _stages |= MTLStageBlit;
    _sink.retainObj(_sink.ctx, src);
    _sink.retainObj(_sink.ctx, dst);

    struct kmtl_cmd_blit_tex_tex cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_BLIT_COPY_TEXTURE_TO_TEXTURE;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.src_handle = [src kidoHandle];
    cmd.dst_handle = [dst kidoHandle];
    cmd.src_slice = (uint32_t)sourceSlice;
    cmd.src_level = (uint32_t)sourceLevel;
    cmd.src_x = (uint32_t)sourceOrigin.x;
    cmd.src_y = (uint32_t)sourceOrigin.y;
    cmd.src_z = (uint32_t)sourceOrigin.z;
    cmd.w = (uint32_t)sourceSize.width;
    cmd.h = (uint32_t)sourceSize.height;
    cmd.d = (uint32_t)sourceSize.depth;
    cmd.dst_slice = (uint32_t)destinationSlice;
    cmd.dst_level = (uint32_t)destinationLevel;
    cmd.dst_x = (uint32_t)destinationOrigin.x;
    cmd.dst_y = (uint32_t)destinationOrigin.y;
    cmd.dst_z = (uint32_t)destinationOrigin.z;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)copyFromTexture:(id<MTLTexture>)sourceTexture
            sourceSlice:(NSUInteger)sourceSlice
            sourceLevel:(NSUInteger)sourceLevel
              toTexture:(id<MTLTexture>)destinationTexture
       destinationSlice:(NSUInteger)destinationSlice
       destinationLevel:(NSUInteger)destinationLevel
             sliceCount:(NSUInteger)sliceCount
             levelCount:(NSUInteger)levelCount
{
    if (_ended || ![sourceTexture isKindOfClass:[KidoMTLTexture class]] ||
        ![destinationTexture isKindOfClass:[KidoMTLTexture class]])
        return;
    KidoMTLTexture *src = (KidoMTLTexture *)sourceTexture;
    MTLOrigin zero = { 0, 0, 0 };
    for (NSUInteger l = 0; l < levelCount; l++) {
        NSUInteger lvl = sourceLevel + l;
        NSUInteger w = [src width] >> lvl;
        NSUInteger h = [src height] >> lvl;
        NSUInteger d = [src depth] >> lvl;
        MTLSize sz = { w > 0 ? w : 1, h > 0 ? h : 1, d > 0 ? d : 1 };
        for (NSUInteger s = 0; s < sliceCount; s++) {
            [self copyFromTexture:sourceTexture sourceSlice:(sourceSlice + s) sourceLevel:lvl
                     sourceOrigin:zero sourceSize:sz
                        toTexture:destinationTexture destinationSlice:(destinationSlice + s)
                 destinationLevel:(destinationLevel + l) destinationOrigin:zero];
        }
    }
}

- (void)copyFromTexture:(id<MTLTexture>)sourceTexture toTexture:(id<MTLTexture>)destinationTexture
{
    if (_ended || ![sourceTexture isKindOfClass:[KidoMTLTexture class]])
        return;
    KidoMTLTexture *src = (KidoMTLTexture *)sourceTexture;
    NSUInteger slices = [src arrayLength];
    if ([src textureType] == MTLTextureTypeCube || [src textureType] == MTLTextureTypeCubeArray)
        slices *= KMTL_CUBE_FACES;
    [self copyFromTexture:sourceTexture sourceSlice:0 sourceLevel:0
                toTexture:destinationTexture destinationSlice:0 destinationLevel:0
               sliceCount:slices levelCount:[src mipmapLevelCount]];
}

- (void)generateMipmapsForTexture:(id<MTLTexture>)texture
{
    if (_ended || ![texture isKindOfClass:[KidoMTLTexture class]])
        return;
    KidoMTLTexture *tex = (KidoMTLTexture *)texture;
    [self kidoEnsureSubMode:kMTL4SubBlit];
    _stages |= MTLStageBlit;
    _sink.retainObj(_sink.ctx, tex);

    struct kmtl_cmd_blit_gen_mipmaps cmd;
    cmd.hdr.op = KMTL_CMD_BLIT_GENERATE_MIPMAPS;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.tex_handle = [tex kidoHandle];
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)texture { (void)texture; }
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level
{
    (void)texture; (void)slice; (void)level;
}
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)texture { (void)texture; }
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level
{
    (void)texture; (void)slice; (void)level;
}

/* --- Synchronization Barriers & Debug Markers --- */

- (void)kidoEmitBarrierWithVisibility:(MTL4VisibilityOptions)visibilityOptions
{
    if (_ended)
        return;
    if (_subMode != kMTL4SubCompute)
        return;
    uint32_t scope = (uint32_t)(MTLBarrierScopeBuffers | MTLBarrierScopeTextures);
    if (visibilityOptions == MTL4VisibilityOptionNone)
        scope = (uint32_t)MTLBarrierScopeBuffers;
    struct kmtl_cmd_barrier cmd;
    cmd.hdr.op = KMTL_CMD_MEMORY_BARRIER;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.scope = scope;
    cmd.reserved = 0;
    _sink.appendCmd(_sink.ctx, &cmd, sizeof(cmd));
}

- (void)barrierAfterQueueStages:(MTLStages)afterQueueStages
                   beforeStages:(MTLStages)beforeStages
              visibilityOptions:(MTL4VisibilityOptions)visibilityOptions
{
    (void)afterQueueStages;
    (void)beforeStages;
    [self kidoEmitBarrierWithVisibility:visibilityOptions];
}

- (void)barrierAfterStages:(MTLStages)afterStages
         beforeQueueStages:(MTLStages)beforeQueueStages
         visibilityOptions:(MTL4VisibilityOptions)visibilityOptions
{
    (void)afterStages;
    (void)beforeQueueStages;
    [self kidoEmitBarrierWithVisibility:visibilityOptions];
}

- (void)barrierAfterEncoderStages:(MTLStages)afterEncoderStages
              beforeEncoderStages:(MTLStages)beforeEncoderStages
                visibilityOptions:(MTL4VisibilityOptions)visibilityOptions
{
    (void)afterEncoderStages;
    (void)beforeEncoderStages;
    [self kidoEmitBarrierWithVisibility:visibilityOptions];
}

- (void)barrierAfterQueueStages:(MTLStages)afterQueueStages
                   beforeStages:(MTLStages)beforeStages
{
    [self barrierAfterQueueStages:afterQueueStages
                     beforeStages:beforeStages
                visibilityOptions:MTL4VisibilityOptionDevice];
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

- (void)buildAccelerationStructure:(id<MTLAccelerationStructure>)accelerationStructure
                        descriptor:(MTLAccelerationStructureDescriptor *)descriptor
                     scratchBuffer:(MTL4BufferRange)scratchBuffer
{
    if (_ended || !accelerationStructure || !descriptor || scratchBuffer.bufferAddress == 0)
        return;
    if (![_device supportsRaytracing])
        return;
    if (![accelerationStructure isKindOfClass:[KidoMTLAccelerationStructure class]])
        return;

    uint64_t scratchH = 0, scratchOff = 0;
    BOOL scratchIsAS = NO;
    if (![_device kidoResolveGPUAddress:scratchBuffer.bufferAddress
                              outHandle:&scratchH
                              outOffset:&scratchOff
                            outBaseAddr:NULL
                             outEndAddr:NULL
                            outAddrGen:NULL
                           outNoCopyBuf:NULL
                       outIsAccelStruct:&scratchIsAS] || scratchIsAS || scratchH == 0) {
        return;
    }

    struct kmtl_cmd_build_accel_struct cmd;
    memset(&cmd, 0, sizeof(cmd));
    void *extra = NULL;
    size_t extraLen = 0;
    if (!KidoSerializeAccelBuildDescriptor(descriptor, YES, nil, &cmd.desc, &extra, &extraLen))
        return;

    size_t totalSize = KidoAlign8(sizeof(cmd) + extraLen);
    if (totalSize > UINT32_MAX || totalSize > KMTL_MAX_CMD_PAYLOAD) {
        free(extra);
        return;
    }

    [self kidoEnsureSubMode:kMTL4SubAccelStruct];
    _stages |= MTLStageAccelerationStructure;

    if (_sink.retainObj)
        _sink.retainObj(_sink.ctx, accelerationStructure);

    cmd.hdr.op = KMTL_CMD_BUILD_ACCEL_STRUCT;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)totalSize;
    cmd.dst_as_handle = [(KidoMTLAccelerationStructure *)accelerationStructure kidoHandle];
    cmd.scratch_buf_handle = scratchH;
    cmd.scratch_buf_offset = scratchOff;
    _sink.appendCmdExtra(_sink.ctx, &cmd, sizeof(cmd), extra, extraLen);
    free(extra);
}
- (void)insertDebugSignpost:(NSString *)string { (void)string; }
- (void)pushDebugGroup:(NSString *)string { (void)string; }
- (void)popDebugGroup {}

- (void)endEncoding
{
    if (_ended)
        return;
    _ended = YES;
    if (_subMode != kMTL4SubNone) {
        struct kmtl_cmd_hdr hdr;
        hdr.op = KMTL_CMD_END_ENCODER;
        hdr.flags = 0;
        hdr.size = (uint32_t)sizeof(hdr);
        _sink.appendCmd(_sink.ctx, &hdr, sizeof(hdr));
        _subMode = kMTL4SubNone;
    }
    if (_sink.markEncoderEnded)
        _sink.markEncoderEnded(_sink.ctx, self);
}

@end
