/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoMTL4Internal.h"
#include <stdlib.h>

@interface KidoMTL4WriteBackEntry : NSObject {
@public
    KidoMTLBuffer *buf;
    NSUInteger offset;
    NSUInteger length;
}
@end

@implementation KidoMTL4WriteBackEntry
- (void)dealloc
{
    KMTL4_RELEASE(buf);
    KMTL4_SUPER_DEALLOC();
}
@end

static BOOL
KidoMTL4SinkAppendCmd(void *ctx, const void *cmd, size_t len)
{
    KidoMTL4CommandBuffer *cb = KMTL4_BRIDGE(KidoMTL4CommandBuffer *, ctx);
    if (__builtin_expect(!cb || cb->_state != KMTL4_CB_ENCODING || cb->_overflow || !cb->_allocator, 0))
        return NO;
    if (__builtin_expect(!KidoMTL4AllocatorAppendBytes(cb->_allocator, cmd, len), 0)) {
        cb->_overflow = YES;
        return NO;
    }
    return YES;
}

static BOOL
KidoMTL4SinkAppendCmdExtra(void *ctx, const void *hdr, size_t hdrLen,
                           const void *extra, size_t extraLen)
{
    KidoMTL4CommandBuffer *cb = KMTL4_BRIDGE(KidoMTL4CommandBuffer *, ctx);
    if (__builtin_expect(!cb || cb->_state != KMTL4_CB_ENCODING || cb->_overflow || !cb->_allocator, 0))
        return NO;
    if (__builtin_expect(!KidoMTL4AllocatorAppendCommand(cb->_allocator, hdr, hdrLen, extra, extraLen), 0)) {
        cb->_overflow = YES;
        return NO;
    }
    return YES;
}

static void
KidoMTL4SinkRetainObj(void *ctx, id obj)
{
    KidoMTL4CommandBuffer *cb = KMTL4_BRIDGE(KidoMTL4CommandBuffer *, ctx);
    if (!cb || !obj || !cb->_allocator)
        return;
    [cb->_allocator kidoRetainObject:obj];
}

static void
KidoMTL4SinkRecordSyncIn(void *ctx, KidoMTLBuffer *buf)
{
    KidoMTL4CommandBuffer *cb = KMTL4_BRIDGE(KidoMTL4CommandBuffer *, ctx);
    if (!cb || !buf)
        return;
    if (!cb->_syncInBuffers)
        cb->_syncInBuffers = [[NSMutableArray alloc] init];
    if (![cb->_syncInBuffers containsObject:buf])
        [cb->_syncInBuffers addObject:buf];
}

static void
KidoMTL4SinkRecordWriteBack(void *ctx, KidoMTLBuffer *buf, NSUInteger offset, NSUInteger len)
{
    KidoMTL4CommandBuffer *cb = KMTL4_BRIDGE(KidoMTL4CommandBuffer *, ctx);
    if (!cb || !buf || len == 0)
        return;
    if (!cb->_writeBacks)
        cb->_writeBacks = [[NSMutableArray alloc] init];
    KidoMTL4WriteBackEntry *e = [[KidoMTL4WriteBackEntry alloc] init];
    if (!e)
        return;
    e->buf = KMTL4_RETAIN(buf);
    e->offset = offset;
    e->length = len;
    [cb->_writeBacks addObject:e];
    KMTL4_RELEASE(e);
}

static void
KidoMTL4SinkMarkEncoderEnded(void *ctx, id encoder)
{
    KidoMTL4CommandBuffer *cb = KMTL4_BRIDGE(KidoMTL4CommandBuffer *, ctx);
    if (cb)
        [cb kidoEncoderEnded:encoder];
}

@implementation KidoMTL4CommandBuffer

- (instancetype)initWithDevice:(KidoMTLDevice *)device
{
    self = [super init];
    if (self) {
        _device = KMTL4_RETAIN(device);
        _state = KMTL4_CB_IDLE;
    }
    return self;
}

- (void)kidoClearTransientState
{
    for (NSUInteger i = 0; i < _inlineResidencyCount; i++) {
        KMTL4_RELEASE(_inlineResidency[i]);
        _inlineResidency[i] = nil;
    }
    _inlineResidencyCount = 0;
    if (_extraResidency)
        [_extraResidency removeAllObjects];
    if (_syncInBuffers)
        [_syncInBuffers removeAllObjects];
    if (_writeBacks)
        [_writeBacks removeAllObjects];
    KMTL4_RELEASE(_logState);
    _logState = nil;
}

- (void)dealloc
{
    if (_state == KMTL4_CB_ENCODING)
        [self endCommandBuffer];
    [self kidoClearTransientState];
    KMTL4_RELEASE(_writeBacks);
    KMTL4_RELEASE(_extraResidency);
    KMTL4_RELEASE(_syncInBuffers);
    KMTL4_RELEASE(_allocator);
    KMTL4_RELEASE(_label);
    KMTL4_RELEASE(_device);
    KMTL4_SUPER_DEALLOC();
}

- (id<MTLDevice>)device { return _device; }

- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label
{
    if (_label != label) {
        KMTL4_RELEASE(_label);
        _label = [label copy];
    }
}

- (KidoMTL4LowerSink)kidoMakeSink
{
    KidoMTL4LowerSink s;
    s.ctx = KMTL4_BRIDGE(void *, self);
    s.appendCmd = KidoMTL4SinkAppendCmd;
    s.appendCmdExtra = KidoMTL4SinkAppendCmdExtra;
    s.retainObj = KidoMTL4SinkRetainObj;
    s.recordSyncIn = KidoMTL4SinkRecordSyncIn;
    s.recordWriteBack = KidoMTL4SinkRecordWriteBack;
    s.markEncoderEnded = KidoMTL4SinkMarkEncoderEnded;
    return s;
}

- (void)beginCommandBufferWithAllocator:(id<MTL4CommandAllocator>)allocator
                                options:(MTL4CommandBufferOptions *)options
{
    if (_state == KMTL4_CB_ENCODING)
        return;
    if (!allocator || ![allocator isKindOfClass:[KidoMTL4CommandAllocator class]]) {
        _state = KMTL4_CB_IDLE;
        return;
    }
    KidoMTL4CommandAllocator *alloc = (KidoMTL4CommandAllocator *)allocator;
    if ([alloc device] != _device) {
        _state = KMTL4_CB_IDLE;
        return;
    }

    size_t sliceStart = 0;
    uint64_t epoch = 0;
    if (![alloc kidoAttachCommandBuffer:self outSliceStart:&sliceStart outEpoch:&epoch]) {
        _state = KMTL4_CB_IDLE;
        return;
    }

    [self kidoClearTransientState];
    if (_allocator != alloc) {
        KMTL4_RELEASE(_allocator);
        _allocator = KMTL4_RETAIN(alloc);
    }
    if (options && options.logState)
        _logState = KMTL4_RETAIN(options.logState);

    _allocatorEpoch = epoch;
    _sliceStart = sliceStart;
    _sliceLen = 0;
    _overflow = NO;
    _activeEncoder = nil;
    _state = KMTL4_CB_ENCODING;
}

- (void)beginCommandBufferWithAllocator:(id<MTL4CommandAllocator>)allocator
{
    [self beginCommandBufferWithAllocator:allocator options:nil];
}

- (void)endCommandBuffer
{
    if (_state != KMTL4_CB_ENCODING)
        return;
    if (_activeEncoder) {
        id enc = _activeEncoder;
        _activeEncoder = nil;
        [enc endEncoding];
    }
    size_t sliceEnd = _sliceStart;
    if (_allocator)
        [_allocator kidoDetachCommandBuffer:self outSliceEnd:&sliceEnd];
    _sliceLen = (sliceEnd >= _sliceStart) ? (sliceEnd - _sliceStart) : 0;
    _state = KMTL4_CB_ENDED;
}

- (void)kidoEncoderEnded:(id)encoder
{
    if (_activeEncoder == encoder)
        _activeEncoder = nil;
}

- (id<MTL4ComputeCommandEncoder>)computeCommandEncoder
{
    if (_state != KMTL4_CB_ENCODING || _activeEncoder != nil || _overflow)
        return nil;
    KidoMTL4ComputeCommandEncoder *enc =
        [[KidoMTL4ComputeCommandEncoder alloc] initWithCommandBuffer:self
                                                              device:_device
                                                                sink:[self kidoMakeSink]];
    if (!enc)
        return nil;
    _activeEncoder = enc;
    return KMTL4_AUTORELEASE(enc);
}

- (id<MTL4RenderCommandEncoder>)renderCommandEncoderWithDescriptor:(MTL4RenderPassDescriptor *)descriptor
                                                           options:(MTL4RenderEncoderOptions)options
{
    if (_state != KMTL4_CB_ENCODING || _activeEncoder != nil || _overflow ||
        !descriptor || ![_device kidoSupportsGraphics])
        return nil;
    KidoMTL4RenderCommandEncoder *enc =
        [[KidoMTL4RenderCommandEncoder alloc] initWithCommandBuffer:self
                                                             device:_device
                                                         descriptor:descriptor
                                                            options:options
                                                               sink:[self kidoMakeSink]];
    if (!enc)
        return nil;
    _activeEncoder = enc;
    return KMTL4_AUTORELEASE(enc);
}

- (id<MTL4RenderCommandEncoder>)renderCommandEncoderWithDescriptor:(MTL4RenderPassDescriptor *)descriptor
{
    return [self renderCommandEncoderWithDescriptor:descriptor options:MTL4RenderEncoderOptionNone];
}

- (id)machineLearningCommandEncoder
{
    /* Never fake ML/NAX command encoding on core compute/graphics backends. */
    return nil;
}

- (void)useResidencySet:(id<MTLResidencySet>)residencySet
{
    if (_state != KMTL4_CB_ENCODING || !residencySet)
        return;
    for (NSUInteger i = 0; i < _inlineResidencyCount; i++) {
        if (_inlineResidency[i] == residencySet)
            return;
    }
    if (_inlineResidencyCount < KMTL4_INLINE_RESIDENCY) {
        _inlineResidency[_inlineResidencyCount++] = KMTL4_RETAIN(residencySet);
        return;
    }
    if (!_extraResidency)
        _extraResidency = [[NSMutableArray alloc] init];
    if (![_extraResidency containsObject:residencySet])
        [_extraResidency addObject:residencySet];
}

- (void)useResidencySets:(const id<MTLResidencySet> *)residencySets count:(NSUInteger)count
{
    if (_state != KMTL4_CB_ENCODING || !residencySets || count == 0)
        return;
    for (NSUInteger i = 0; i < count; i++)
        [self useResidencySet:residencySets[i]];
}

- (void)insertSplit {}
- (void)addProtectedContentBarrier {}
- (void)flushCompressionMetadata {}
- (void)pushDebugGroup:(NSString *)string { (void)string; }
- (void)popDebugGroup {}

/* --- Queue Submission Helpers --- */

- (BOOL)kidoIsReadyForCommit
{
    if (_state != KMTL4_CB_ENDED || _overflow || !_allocator)
        return NO;
    return ([_allocator kidoEpoch] == _allocatorEpoch);
}

- (BOOL)kidoGetSlicePointer:(const uint8_t **)outPtr length:(size_t *)outLen
{
    if (![self kidoIsReadyForCommit])
        return NO;
    if (_sliceLen == 0) {
        if (outPtr) *outPtr = NULL;
        if (outLen) *outLen = 0;
        return YES;
    }
    const uint8_t *ptr = [_allocator kidoBytesAtOffset:_sliceStart
                                                length:_sliceLen
                                         expectedEpoch:_allocatorEpoch];
    if (!ptr)
        return NO;
    if (outPtr) *outPtr = ptr;
    if (outLen) *outLen = _sliceLen;
    return YES;
}

- (void)kidoSyncInNoCopyBuffers
{
    NSUInteger n = [_syncInBuffers count];
    for (NSUInteger i = 0; i < n; i++) {
        KidoMTLBuffer *b = (KidoMTLBuffer *)[_syncInBuffers objectAtIndex:i];
        [b syncFromNoCopy];
    }
}

- (BOOL)kidoHasWriteBacks
{
    return [_writeBacks count] > 0;
}

- (void)kidoRunWriteBacks
{
    NSUInteger n = [_writeBacks count];
    for (NSUInteger i = 0; i < n; i++) {
        KidoMTL4WriteBackEntry *wb = (KidoMTL4WriteBackEntry *)[_writeBacks objectAtIndex:i];
        if (wb && wb->buf && wb->length > 0)
            [wb->buf syncToNoCopyOffset:wb->offset length:wb->length];
    }
}

@end
