/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMTLCommand.h"
#import "KidoVirtioMTLCompletion.h"
#import "KidoVirtioMTLComputeBlit.h"
#import "KidoVirtioMTLDevice.h"
#import "KidoVirtioMTLPipeline.h"
#import "KidoVirtioMTLResources.h"
#import "KidoVirtioMTLSurface.h"
#import "KidoVirtioMTLTexture.h"
#import "KidoVirtioMTLTransport.h"
#include <mach/mach_time.h>
#include <stdlib.h>
#include <string.h>

@interface NSObject (KidoVirtioMTLCommandSPI)
- (BOOL)retainedReferences;
- (NSUInteger)errorOptions;
- (NSUInteger)dispatchType;
@end

uint64_t
KvmResourceHandle(id obj)
{
    if (!obj)
        return 0;
    if ([obj isKindOfClass:[KidoVirtioMTLBuffer class]])
        return [(KidoVirtioMTLBuffer *)obj kidoHandle];
    if ([obj isKindOfClass:[KidoVirtioMTLTexture class]])
        return [(KidoVirtioMTLTexture *)obj kidoHandle];
    if ([obj isKindOfClass:[KidoVirtioMTLSamplerState class]])
        return [(KidoVirtioMTLSamplerState *)obj kidoHandle];
    if ([obj isKindOfClass:[KidoVirtioMTLDepthStencilState class]])
        return [(KidoVirtioMTLDepthStencilState *)obj kidoHandle];
    if ([obj isKindOfClass:[KidoVirtioMTLComputePipelineState class]])
        return [(KidoVirtioMTLComputePipelineState *)obj kidoHandle];
    if ([obj isKindOfClass:[KidoVirtioMTLRenderPipelineState class]])
        return [(KidoVirtioMTLRenderPipelineState *)obj kidoHandle];
    return 0;
}

uint64_t
KvmBufferBaseOffset(id obj)
{
    if (!obj || ![obj isKindOfClass:[KidoVirtioMTLBuffer class]])
        return 0ULL;
    return [(KidoVirtioMTLBuffer *)obj kidoBaseOffset];
}

void
KvmTrackBufferIfNoCopy(KidoVirtioMTLCommandBuffer *cb, id bufObj)
{
    if (!cb || !bufObj || ![bufObj isKindOfClass:[KidoVirtioMTLBuffer class]])
        return;
    KidoVirtioMTLBuffer *b = (KidoVirtioMTLBuffer *)bufObj;
    if (!b->_isGuestDmabuf && (b->_isNoCopy || b->_isOverflowShared))
        [cb kidoTrackNoCopyBuffer:b];
}

void
KvmMarkHeapBufferRangeDirty(id bufObj, NSUInteger relOffset, NSUInteger len)
{
    if (!bufObj || ![bufObj isKindOfClass:[KidoVirtioMTLBuffer class]])
        return;
    KidoVirtioMTLBuffer *b = (KidoVirtioMTLBuffer *)bufObj;
    if (!b->_heap || b->_length == 0u || relOffset >= b->_length)
        return;
    NSUInteger avail = b->_length - relOffset;
    NSUInteger effLen = (len == 0u || len > avail) ? avail : len;
    uint64_t start = (uint64_t)b->_heapOffset + (uint64_t)relOffset;
    uint64_t end = ((uint64_t)effLen > UINT64_MAX - start)
        ? UINT64_MAX
        : (start + (uint64_t)effLen);
    [b->_heap kidoMarkLinearTexturesDirtyInRangeStart:start
                                                  end:end
                                             skipSlab:NULL
                                             skipSlot:0u];
}

void
KvmSyncIOSurfaceTextureForRead(KidoVirtioMTLCommandBuffer *cb, id texObj)
{
    if (cb) {
        [cb kidoSyncIOSurfaceTextureForRead:texObj];
    } else if (texObj && [texObj isKindOfClass:[KidoVirtioMTLTexture class]]) {
        [(KidoVirtioMTLTexture *)texObj kidoSyncFromIOSurfaceIfNeeded];
    }
}

void
KvmEncodeSetBytes(KidoVirtioMTLCommandBuffer *cb, uint16_t op,
                  const void *bytes, NSUInteger length, NSUInteger index)
{
    if (!cb || !bytes || length == 0 || length > KMTL_MAX_SET_BYTES || index >= KMTL_MAX_BUFFER_SLOTS)
        return;

    size_t padded = KvmAlign8((size_t)length);
    struct kmtl_cmd_set_bytes cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = op;
    cmd.hdr.size = (uint32_t)(sizeof(cmd) + padded);
    cmd.index = (uint32_t)index;
    cmd.length = (uint32_t)length;

    if (![cb kidoAppendBytes:&cmd length:sizeof(cmd)])
        return;
    [cb kidoAppendBytes:bytes length:(size_t)length];
    if (padded > (size_t)length) {
        uint8_t pad[8] = { 0 };
        [cb kidoAppendBytes:pad length:(padded - (size_t)length)];
    }
}

static double
KvmMonotonicSeconds(void)
{
    mach_timebase_info_data_t tb;
    KvmGetMachTimebase(&tb);
    uint64_t t = mach_absolute_time();
    uint64_t ns = (uint64_t)(((unsigned __int128)t * tb.numer) / tb.denom);
    return (double)ns * 1e-9;
}

/* --- KidoVirtioMTLCommandQueue --- */

@implementation KidoVirtioMTLCommandQueue

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
                        handle:(uint64_t)handle
           completionSlotIndex:(uint32_t)slotIndex
                  maxCmdBufCnt:(NSUInteger)maxCmdBufCnt
{
    return [self initWithDevice:device
                         handle:handle
            completionSlotIndex:slotIndex
           completionGeneration:0u
                   maxCmdBufCnt:maxCmdBufCnt];
}

- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
                        handle:(uint64_t)handle
           completionSlotIndex:(uint32_t)slotIndex
          completionGeneration:(uint32_t)generation
                  maxCmdBufCnt:(NSUInteger)maxCmdBufCnt
{
    self = [super init];
    if (!self)
        return nil;

    _device = KVM_RETAIN(device);
    _handle = handle;
    _completionSlotIndex = slotIndex;
    _completionGeneration = generation;
    _maxCommandBufferCount = maxCmdBufCnt > 0 ? maxCmdBufCnt : KVM_DEF_MAX_CBS;
    _gpuPriority = 2u; /* MTLGPUPriorityNormal */
    _backgroundGPUPriority = 4u; /* MTLGPUPriorityLow */
    _skipRender = NO;
    _lastSubmittedSeq = 0u;
    pthread_mutex_init(&_lock, NULL);
    return self;
}

- (void)dealloc
{
    if (_device && _handle != 0) {
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_DESTROY_QUEUE;
        req.handle = _handle;
        [_device kidoRPC:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        _handle = 0;
    }
    pthread_mutex_destroy(&_lock);
    KVM_RELEASE(_label);
    KVM_RELEASE(_device);
    KVM_SUPER_DEALLOC();
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLCommandQueue") == 0 || strcmp(pn, "MTLCommandQueueSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (uint64_t)kidoHandle { return _handle; }
- (uint32_t)kidoCompletionSlotIndex { return _completionSlotIndex; }
- (uint32_t)kidoCompletionGeneration { return _completionGeneration; }
- (id)device { return _device; }
- (NSUInteger)maxCommandBufferCount { return _maxCommandBufferCount; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }

- (id)commandBuffer
{
    return KVM_AUTORELEASE([[KidoVirtioMTLCommandBuffer alloc] initWithQueue:self]);
}

- (id)commandBufferWithDescriptor:(id)descriptor
{
    KidoVirtioMTLCommandBuffer *cb = [[KidoVirtioMTLCommandBuffer alloc] initWithQueue:self];
    if (cb && descriptor) {
        cb->_retainedReferences = KvmGetBool(descriptor, @selector(retainedReferences), YES);
        cb->_errorOptions = KvmGetUInt(descriptor, @selector(errorOptions), 0);
    }
    return KVM_AUTORELEASE(cb);
}

- (id)commandBufferWithUnretainedReferences
{
    KidoVirtioMTLCommandBuffer *cb = [[KidoVirtioMTLCommandBuffer alloc] initWithQueue:self];
    if (cb)
        cb->_retainedReferences = NO;
    return KVM_AUTORELEASE(cb);
}

- (BOOL)setGPUPriority:(NSUInteger)priority { _gpuPriority = priority; return YES; }
- (BOOL)setGPUPriority:(NSUInteger)priority offset:(unsigned short)offset { (void)offset; _gpuPriority = priority; return YES; }
- (NSUInteger)getGPUPriority { return _gpuPriority; }
- (BOOL)setBackgroundGPUPriority:(NSUInteger)priority { _backgroundGPUPriority = priority; return YES; }
- (BOOL)setBackgroundGPUPriority:(NSUInteger)priority offset:(unsigned short)offset { (void)offset; _backgroundGPUPriority = priority; return YES; }
- (NSUInteger)getBackgroundGPUPriority { return _backgroundGPUPriority; }
- (void)setSubmissionQueue:(id)queue { (void)queue; }
- (void)setCompletionQueue:(id)queue { (void)queue; }
- (void)setSkipRender:(BOOL)skip { _skipRender = skip; }
- (BOOL)skipRender { return _skipRender; }
- (void)insertDebugCaptureBoundary {}
- (void)addResidencySet:(id)residencySet { (void)residencySet; }
- (void)addResidencySets:(const id *)residencySets count:(NSUInteger)count { (void)residencySets; (void)count; }
- (void)removeResidencySet:(id)residencySet { (void)residencySet; }
- (void)removeResidencySets:(const id *)residencySets count:(NSUInteger)count { (void)residencySets; (void)count; }

- (void)finish
{
    pthread_mutex_lock(&_lock);
    uint64_t lastSeq = _lastSubmittedSeq;
    pthread_mutex_unlock(&_lock);
    if (lastSeq > 0)
        (void)[self kidoWaitSequence:lastSeq outGpuStart:NULL outGpuEnd:NULL outError:NULL];
    [_device kidoDrainAsyncCompletionsForQueue:self];
}

- (void)kidoRecordSubmittedSeq:(uint64_t)seq
{
    if (seq == 0)
        return;
    pthread_mutex_lock(&_lock);
    if (seq > _lastSubmittedSeq)
        _lastSubmittedSeq = seq;
    pthread_mutex_unlock(&_lock);
}

- (BOOL)kidoWaitSequence:(uint64_t)seq
              outGpuStart:(double *)outGpuStart
                outGpuEnd:(double *)outGpuEnd
                 outError:(int32_t *)outError
{
    if (!_device || _handle == 0 || seq == 0)
        return YES;

    /* Lockless BAR4 completion page fast-path with short bounded monotonic spin (<= 100 us)
     * before falling back to a blocking KMTL_OP_WAIT_QUEUE RPC. */
    struct kmtl_queue_completion *slot =
        [_device kidoCompletionSlotForQueueIndex:_completionSlotIndex];
    if (slot) {
        uint64_t startTicks = 0ULL;
        uint64_t spinTicks = 0ULL;
        for (;;) {
            uint64_t done = __atomic_load_n(&slot->completed_seq, __ATOMIC_ACQUIRE);
            if (_completionGeneration != 0u) {
                uint32_t gen = __atomic_load_n(&slot->generation, __ATOMIC_ACQUIRE);
                if (gen != _completionGeneration) {
                    int32_t le = __atomic_load_n(&slot->last_error, __ATOMIC_RELAXED);
                    if (le == KMTL_ERR_DEV_REMOVED) {
                        [_device kidoMarkDeviceRemoved];
                        if (outGpuStart)
                            *outGpuStart = 0.0;
                        if (outGpuEnd)
                            *outGpuEnd = 0.0;
                        if (outError)
                            *outError = KMTL_ERR_DEV_REMOVED;
                        return NO;
                    }
                    break;
                }
            }
            if (done >= seq) {
                if (_completionGeneration != 0u) {
                    uint32_t genAfter = __atomic_load_n(&slot->generation, __ATOMIC_ACQUIRE);
                    if (genAfter != _completionGeneration)
                        break;
                }
                int32_t le = __atomic_load_n(&slot->last_error, __ATOMIC_RELAXED);
                if (le == KMTL_ERR_DEV_REMOVED) {
                    [_device kidoMarkDeviceRemoved];
                    if (outGpuStart)
                        *outGpuStart = 0.0;
                    if (outGpuEnd)
                        *outGpuEnd = 0.0;
                    if (outError)
                        *outError = KMTL_ERR_DEV_REMOVED;
                    return NO;
                }
                uint64_t errSeq = __atomic_load_n(&slot->error_seq, __ATOMIC_ACQUIRE);
                BOOL isErr = (errSeq == seq);
                int32_t errCode = KMTL_OK;
                if (isErr)
                    errCode = (le != KMTL_OK) ? le : KMTL_ERR_GPU;
                if (outGpuStart)
                    *outGpuStart = (double)__atomic_load_n(&slot->gpu_start_ns, __ATOMIC_RELAXED) * 1e-9;
                if (outGpuEnd)
                    *outGpuEnd = (double)__atomic_load_n(&slot->gpu_end_ns, __ATOMIC_RELAXED) * 1e-9;
                if (outError)
                    *outError = errCode;
                return !isErr;
            }

            int32_t le = __atomic_load_n(&slot->last_error, __ATOMIC_RELAXED);
            if (le == KMTL_ERR_DEV_REMOVED) {
                [_device kidoMarkDeviceRemoved];
                if (outGpuStart)
                    *outGpuStart = 0.0;
                if (outGpuEnd)
                    *outGpuEnd = 0.0;
                if (outError)
                    *outError = KMTL_ERR_DEV_REMOVED;
                return NO;
            }

            if (![_device kidoCanSpinForCompletion])
                break;

            if (spinTicks == 0ULL) {
                startTicks = mach_absolute_time();
                spinTicks = KvmUsToMachTicks(KVM_COMPLETION_SPIN_US);
            } else if ((mach_absolute_time() - startTicks) >= spinTicks) {
                break;
            }
            KvmCpuRelax();
        }
    }

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_WAIT_QUEUE;
    req.handle = _handle;
    req.arg0 = seq;

    kern_return_t kr = [_device kidoRPC:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
    if (kr != KERN_SUCCESS)
        return NO;

    if (outGpuStart)
        *outGpuStart = (double)resp.arg0 * 1e-9;
    if (outGpuEnd)
        *outGpuEnd = (double)resp.arg1 * 1e-9;
    if (outError)
        *outError = resp.status;
    return resp.status == KMTL_OK;
}

@end

/* --- KidoVirtioMTLCommandBuffer --- */

@implementation KidoVirtioMTLCommandBuffer

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (instancetype)initWithQueue:(KidoVirtioMTLCommandQueue *)queue
{
    self = [super init];
    if (!self)
        return nil;

    _queue = KVM_RETAIN(queue);
    pthread_mutex_init(&_stateLock, NULL);
    pthread_cond_init(&_stateCond, NULL);
    _streamCap = 2048u;
    _stream = (uint8_t *)malloc(_streamCap);
    if (!_stream) {
        KVM_RELEASE(self);
        return nil;
    }
    _status = MTLCommandBufferStatusNotEnqueued;
    _retainedReferences = YES;
    _commitError = KMTL_OK;
    return self;
}

- (void)dealloc
{
    pthread_cond_destroy(&_stateCond);
    pthread_mutex_destroy(&_stateLock);
    free(_stream);
    _stream = NULL;
    free(_waitValues);
    _waitValues = NULL;
    free(_signalValues);
    _signalValues = NULL;
    KVM_RELEASE(_scheduledHandlers);
    KVM_RELEASE(_completedHandlers);
    KVM_RELEASE(_committedHandlers);
    KVM_RELEASE(_retainedObjects);
    KVM_RELEASE(_gpuWrittenIOSurfaceTextures);
    KVM_RELEASE(_writtenIOSurfaceTextures);
    KVM_RELEASE(_syncIOSurfaceTextures);
    KVM_RELEASE(_touchedNoCopyBuffers);
    KVM_RELEASE(_waitEvents);
    KVM_RELEASE(_signalEvents);
    KVM_RELEASE(_userDictionary);
    KVM_RELEASE(_error);
    KVM_RELEASE(_label);
    KVM_RELEASE(_queue);
    KVM_SUPER_DEALLOC();
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLCommandBuffer") == 0 || strcmp(pn, "MTLCommandBufferSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (BOOL)kidoEnsureStreamCapacity:(size_t)needed
{
    if (needed > KMTL_MAX_CMD_PAYLOAD) {
        _encodeFailed = YES;
        return NO;
    }
    if (needed <= _streamCap)
        return YES;
    size_t newCap = _streamCap ? _streamCap : 512u;
    while (newCap < needed) {
        if (newCap > KMTL_MAX_CMD_PAYLOAD / 2u) {
            newCap = KMTL_MAX_CMD_PAYLOAD;
            break;
        }
        newCap *= 2u;
    }
    if (newCap > KMTL_MAX_CMD_PAYLOAD)
        newCap = KMTL_MAX_CMD_PAYLOAD;
    uint8_t *grown = (uint8_t *)realloc(_stream, newCap);
    if (!grown) {
        _encodeFailed = YES;
        return NO;
    }
    _stream = grown;
    _streamCap = newCap;
    return YES;
}

- (BOOL)kidoAppendBytes:(const void *)bytes length:(size_t)len
{
    if (!bytes || len == 0)
        return YES;
    if (len > KMTL_MAX_CMD_PAYLOAD || _streamLen > KMTL_MAX_CMD_PAYLOAD - len) {
        _encodeFailed = YES;
        return NO;
    }
    if (![self kidoEnsureStreamCapacity:(_streamLen + len)])
        return NO;

    memcpy(_stream + _streamLen, bytes, len);
    _streamLen += len;
    return YES;
}

- (BOOL)kidoInsertBytes:(const void *)bytes length:(size_t)len atOffset:(size_t)insertOffset
{
    if (!bytes || len == 0u)
        return YES;
    if (insertOffset > _streamLen ||
        len > KMTL_MAX_CMD_PAYLOAD || _streamLen > KMTL_MAX_CMD_PAYLOAD - len) {
        _encodeFailed = YES;
        return NO;
    }
    if (![self kidoEnsureStreamCapacity:(_streamLen + len)])
        return NO;

    size_t tail = _streamLen - insertOffset;
    if (tail > 0u)
        memmove(_stream + insertOffset + len, _stream + insertOffset, tail);
    memcpy(_stream + insertOffset, bytes, len);
    _streamLen += len;
    if (_curEncoderStartOffset >= insertOffset)
        _curEncoderStartOffset += len;
    return YES;
}

- (BOOL)kidoEmitLinearTextureSync:(KidoVirtioMTLTexture *)tex
                      texToBuffer:(BOOL)texToBuf
              insertBeforeEncoder:(BOOL)beforeEncoder
                  wrapBlitEncoder:(BOOL)wrapBlit
{
    if (!tex || ![tex isKindOfClass:[KidoVirtioMTLTexture class]])
        return NO;
    KidoVirtioMTLTexture *root = [tex kidoLinearAliasRoot];
    if (!root)
        return NO;

    [self kidoRetainObject:root];
    [self kidoRetainObject:root->_aliasBuf];
    KvmTrackBufferIfNoCopy(self, root->_aliasBuf);

    uint64_t dirtyGenBefore = [root kidoLinearAliasCurrentDirtyGen];

    uint8_t *raw = NULL;
    size_t rawLen = 0u;
    if (![root kidoBuildLinearAliasSyncToBuffer:texToBuf
                                wrapBlitEncoder:wrapBlit
                                       outBytes:&raw
                                         outLen:&rawLen]) {
        _encodeFailed = YES;
        return NO;
    }

    BOOL ok = beforeEncoder
        ? [self kidoInsertBytes:raw length:rawLen atOffset:_curEncoderStartOffset]
        : [self kidoAppendBytes:raw length:rawLen];
    free(raw);
    if (ok) {
        [root kidoMarkLinearAliasSyncedToGen:dirtyGenBefore];
        if (texToBuf && root->_heap && root->_aliasBuf == root->_heap->_backingBuffer &&
            root->_aliasBufSpan > 0u) {
            uint64_t start = (uint64_t)root->_aliasBufOffset;
            uint64_t end = ((uint64_t)root->_aliasBufSpan > UINT64_MAX - start)
                ? UINT64_MAX
                : (start + (uint64_t)root->_aliasBufSpan);
            [root->_heap kidoMarkLinearTexturesDirtyInRangeStart:start
                                                             end:end
                                                        skipSlab:root->_heapLiveSlab
                                                        skipSlot:root->_heapLiveSlot];
        }
    }
    return ok;
}

- (BOOL)kidoEmitEndAndFlushDirtyLinearTexs:(NSMutableArray *)dirtyTexs
{
    struct kmtl_cmd_hdr hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.op = KMTL_CMD_END_ENCODER;
    hdr.size = (uint32_t)sizeof(hdr);
    BOOL ok = [self kidoAppendBytes:&hdr length:sizeof(hdr)];
    if (!ok || !dirtyTexs || [dirtyTexs count] == 0u)
        return ok;

    hdr.op = KMTL_CMD_BEGIN_BLIT;
    if (![self kidoAppendBytes:&hdr length:sizeof(hdr)])
        return NO;

    NSMutableArray *flushed = [[NSMutableArray alloc] init];
    for (id item in dirtyTexs) {
        if ([self kidoEmitLinearTextureSync:(KidoVirtioMTLTexture *)item
                                texToBuffer:YES
                        insertBeforeEncoder:NO
                            wrapBlitEncoder:NO]) {
            [flushed addObject:item];
        } else {
            ok = NO;
            break;
        }
    }
    for (id item in flushed)
        [dirtyTexs removeObject:item];
    KVM_RELEASE(flushed);

    hdr.op = KMTL_CMD_END_ENCODER;
    if (![self kidoAppendBytes:&hdr length:sizeof(hdr)])
        ok = NO;
    return ok;
}

- (void)kidoRetainObject:(id)obj
{
    if (!obj)
        return;
    for (uint32_t i = 0u; i < 8u; i++) {
        if (_recentRetained[i] == obj)
            return;
    }
    if (!_retainedObjects)
        _retainedObjects = [[NSMutableArray alloc] initWithCapacity:16u];
    [_retainedObjects addObject:obj];
    _recentRetained[_recentRetainedNext & 7u] = obj;
    _recentRetainedNext++;
    if (!_hasHeapResources) {
        if ([obj isKindOfClass:[KidoVirtioMTLBuffer class]]) {
            if (((KidoVirtioMTLBuffer *)obj)->_heap != nil)
                _hasHeapResources = YES;
        } else if ([obj isKindOfClass:[KidoVirtioMTLTexture class]]) {
            KidoVirtioMTLTexture *tex = (KidoVirtioMTLTexture *)obj;
            KidoVirtioMTLTexture *root = tex->_parent ? (KidoVirtioMTLTexture *)[tex->_parent rootResource] : tex;
            if (tex->_heap != nil ||
                (root && (root->_heap != nil || (root->_aliasBuf && root->_aliasBuf->_heap != nil)))) {
                _hasHeapResources = YES;
            }
        } else if ([obj isKindOfClass:[KidoVirtioMTLHeap class]]) {
            _hasHeapResources = YES;
        }
    }
}

- (void)kidoRecordIOSurfaceGPUWritten:(KidoVirtioMTLTexture *)tex
{
    if (!tex)
        return;
    KidoVirtioMTLTexture *root = tex->_parent ? (KidoVirtioMTLTexture *)[tex->_parent rootResource] : tex;
    if (!root || !root->_iosurface)
        return;
    if (![_gpuWrittenIOSurfaceTextures containsObject:root]) {
        if (!_gpuWrittenIOSurfaceTextures)
            _gpuWrittenIOSurfaceTextures = [[NSMutableArray alloc] init];
        [_gpuWrittenIOSurfaceTextures addObject:root];
    }
}

- (void)kidoSyncIOSurfaceTextureForRead:(id)texObj
{
    if (!texObj || ![texObj isKindOfClass:[KidoVirtioMTLTexture class]])
        return;
    KidoVirtioMTLTexture *tex = (KidoVirtioMTLTexture *)texObj;
    KidoVirtioMTLTexture *root = tex->_parent ? (KidoVirtioMTLTexture *)[tex->_parent rootResource] : tex;
    if (!root || !root->_iosurface)
        return;
    if ([_gpuWrittenIOSurfaceTextures containsObject:root])
        return;
    [root kidoSyncFromIOSurfaceIfNeeded];
}

- (void)kidoMarkIOSurfaceTextureWritten:(KidoVirtioMTLTexture *)tex
{
    if (!tex)
        return;
    KidoVirtioMTLTexture *root = tex->_parent ? (KidoVirtioMTLTexture *)[tex->_parent rootResource] : tex;
    if (!root || !root->_iosurface)
        return;
    /* Defer GPU-written seed marking until commit is accepted by the worker. */
    [self kidoRecordIOSurfaceGPUWritten:root];
    if (root->_hasIOSurfaceToken && !root->_iosurfaceNeedsCPUReadback)
        return;
    if (![_writtenIOSurfaceTextures containsObject:root]) {
        if (!_writtenIOSurfaceTextures)
            _writtenIOSurfaceTextures = [[NSMutableArray alloc] init];
        [_writtenIOSurfaceTextures addObject:root];
    }
}

- (void)kidoMarkIOSurfaceTextureNeedsCPUReadback:(KidoVirtioMTLTexture *)tex
{
    if (!tex)
        return;
    KidoVirtioMTLTexture *root = tex->_parent ? (KidoVirtioMTLTexture *)[tex->_parent rootResource] : tex;
    if (!root || !root->_iosurface)
        return;
    if (![_syncIOSurfaceTextures containsObject:root]) {
        if (!_syncIOSurfaceTextures)
            _syncIOSurfaceTextures = [[NSMutableArray alloc] init];
        [_syncIOSurfaceTextures addObject:root];
    }
}

- (void)kidoTrackNoCopyBuffer:(KidoVirtioMTLBuffer *)buf
{
    if (!buf || buf->_isGuestDmabuf || (!buf->_isNoCopy && !buf->_isOverflowShared))
        return;
    if (![_touchedNoCopyBuffers containsObject:buf]) {
        if (!_touchedNoCopyBuffers)
            _touchedNoCopyBuffers = [[NSMutableArray alloc] init];
        [_touchedNoCopyBuffers addObject:buf];
    }
}

- (BOOL)kidoTryConsumeUseResourceSlot
{
    if (_usedResEmitCount >= KMTL_MAX_USE_RESOURCES_PER_CB)
        return NO;
    _usedResEmitCount++;
    return YES;
}

- (void)kidoEndActiveEncoder
{
    _activeEncoder = NO;
}

- (id)device { return [_queue device]; }
- (id)commandQueue { return _queue; }
- (BOOL)retainedReferences { return _retainedReferences; }
- (MTLCommandBufferStatus)status
{
    pthread_mutex_lock(&_stateLock);
    MTLCommandBufferStatus st = _status;
    pthread_mutex_unlock(&_stateLock);
    return st;
}
- (NSError *)error
{
    pthread_mutex_lock(&_stateLock);
    NSError *err = _error;
    pthread_mutex_unlock(&_stateLock);
    return err;
}
- (NSUInteger)errorOptions { return _errorOptions; }
- (void)setErrorOptions:(NSUInteger)options { _errorOptions = options; }
- (NSUInteger)protectionOptions { return _protectionOptions; }
- (void)setProtectionOptions:(NSUInteger)options { _protectionOptions = options; }
- (void)setResponsibleProcess:(int)pid { (void)pid; }
- (double)kernelStartTime { return _kernelStartTime; }
- (double)kernelEndTime { return _kernelEndTime; }
- (double)GPUStartTime { return _gpuStartTime; }
- (double)GPUEndTime { return _gpuEndTime; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }
- (id)logs { return nil; }
- (void)pushDebugGroup:(NSString *)string { (void)string; }
- (void)popDebugGroup {}
- (void)useResidencySet:(id)residencySet { (void)residencySet; }
- (void)useResidencySets:(const id *)residencySets count:(NSUInteger)count { (void)residencySets; (void)count; }

- (id)userDictionary
{
    if (!_userDictionary)
        _userDictionary = [[NSMutableDictionary alloc] init];
    return _userDictionary;
}

- (void)enqueue
{
    pthread_mutex_lock(&_stateLock);
    if (_status == MTLCommandBufferStatusNotEnqueued)
        _status = MTLCommandBufferStatusEnqueued;
    pthread_mutex_unlock(&_stateLock);
}

- (void)addScheduledHandler:(void (^)(id))block
{
    if (!block)
        return;
    BOOL alreadyScheduled = NO;
    pthread_mutex_lock(&_stateLock);
    if (_status >= MTLCommandBufferStatusScheduled) {
        alreadyScheduled = YES;
    } else {
        id copy = [block copy];
        if (!_scheduledHandlers)
            _scheduledHandlers = [[NSMutableArray alloc] init];
        [_scheduledHandlers addObject:copy];
        KVM_RELEASE(copy);
    }
    pthread_mutex_unlock(&_stateLock);
    if (alreadyScheduled)
        block(self);
}

- (void)addCompletedHandler:(void (^)(id))block
{
    if (!block)
        return;
    BOOL alreadyDone = NO;
    BOOL needEnqueue = NO;
    pthread_mutex_lock(&_stateLock);
    if (_finalized) {
        alreadyDone = YES;
    } else {
        id copy = [block copy];
        if (!_completedHandlers)
            _completedHandlers = [[NSMutableArray alloc] init];
        [_completedHandlers addObject:copy];
        KVM_RELEASE(copy);
        if (_status == MTLCommandBufferStatusScheduled &&
            !_commitInFlight && !_asyncEnqueued && _commitSeq > 0ULL) {
            _asyncEnqueued = YES;
            needEnqueue = YES;
        }
    }
    pthread_mutex_unlock(&_stateLock);

    if (alreadyDone) {
        block(self);
    } else if (needEnqueue) {
        KidoVirtioMTLDevice *dev = (KidoVirtioMTLDevice *)[_queue device];
        [dev kidoEnqueueAsyncCompletion:self];
    }
}

- (void)addCommittedHandler:(void (^)(id))block
{
    if (!block)
        return;
    BOOL alreadyCommitted = NO;
    pthread_mutex_lock(&_stateLock);
    if (_status >= MTLCommandBufferStatusCommitted && !_commitInFlight) {
        alreadyCommitted = YES;
    } else {
        id copy = [block copy];
        if (!_committedHandlers)
            _committedHandlers = [[NSMutableArray alloc] init];
        [_committedHandlers addObject:copy];
        KVM_RELEASE(copy);
    }
    pthread_mutex_unlock(&_stateLock);
    if (alreadyCommitted)
        block(self);
}

- (void)__waitUntilScheduledAsync:(void (^)(id))block
{
    [self addScheduledHandler:block];
}

- (void)__waitUntilCompletedAsync:(void (^)(id))block
{
    [self addCompletedHandler:block];
}

- (void)encodeWaitForEvent:(id)event value:(uint64_t)value
{
    if (!event || ![event isKindOfClass:[KidoVirtioMTLEvent class]])
        return;
    if (_waitCount == _waitCap) {
        size_t ncap = _waitCap ? (_waitCap * 2u) : 4u;
        uint64_t *grown = (uint64_t *)realloc(_waitValues, ncap * sizeof(uint64_t));
        if (!grown)
            return;
        _waitValues = grown;
        _waitCap = ncap;
    }
    if (!_waitEvents)
        _waitEvents = [[NSMutableArray alloc] init];
    [_waitEvents addObject:event];
    _waitValues[_waitCount++] = value;
}

- (void)encodeSignalEvent:(id)event value:(uint64_t)value
{
    if (!event || ![event isKindOfClass:[KidoVirtioMTLEvent class]])
        return;
    if (_signalCount == _signalCap) {
        size_t ncap = _signalCap ? (_signalCap * 2u) : 4u;
        uint64_t *grown = (uint64_t *)realloc(_signalValues, ncap * sizeof(uint64_t));
        if (!grown)
            return;
        _signalValues = grown;
        _signalCap = ncap;
    }
    if (!_signalEvents)
        _signalEvents = [[NSMutableArray alloc] init];
    [_signalEvents addObject:event];
    _signalValues[_signalCount++] = value;
}

- (void)kidoRunHandlerSnapshot:(NSArray *)snapshot
{
    for (id item in snapshot) {
        void (^blk)(id) = (void (^)(id))item;
        blk(self);
    }
}

- (void)presentDrawable:(id)drawable
{
    [self presentDrawable:drawable flags:0u targetTimeNs:0u minDurationNs:0u];
}

- (void)presentDrawable:(id)drawable atTime:(double)presentationTime
{
    uint64_t ns = presentationTime > 0.0 ? (uint64_t)(presentationTime * 1e9) : 0ULL;
    [self presentDrawable:drawable flags:KMTL_PRESENT_FLAG_AT_TIME targetTimeNs:ns minDurationNs:0u];
}

- (void)presentDrawable:(id)drawable afterMinimumDuration:(double)duration
{
    uint64_t ns = duration > 0.0 ? (uint64_t)(duration * 1e9) : 0ULL;
    [self presentDrawable:drawable flags:KMTL_PRESENT_FLAG_AFTER_MIN_DUR targetTimeNs:0u minDurationNs:ns];
}

- (void)presentDrawable:(id)drawable
                  flags:(uint32_t)flags
           targetTimeNs:(uint64_t)targetNs
          minDurationNs:(uint64_t)minDurNs
{
    if (![drawable isKindOfClass:[KidoVirtioMTLDrawable class]])
        return;
    KidoVirtioMTLDrawable *d = (KidoVirtioMTLDrawable *)drawable;
    [self kidoRetainObject:d];

    struct kmtl_cmd_present_drawable cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.hdr.op = KMTL_CMD_PRESENT_DRAWABLE;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.surface_handle = d->_surfaceHandle;
    cmd.drawable_id = d->_drawableID;
    cmd.flags = flags;
    cmd.target_time_ns = targetNs;
    cmd.min_duration_ns = minDurNs;
    d->_presented = YES;
    [self kidoAppendBytes:&cmd length:sizeof(cmd)];
}

- (BOOL)kidoSyncReadbackResourcesWithNoCopy:(NSArray *)noCopyBufs
                           writtenIOSurfaces:(NSArray *)writtenIO
                              syncIOSurfaces:(NSArray *)syncIO
{
    BOOL ok = YES;
    for (id item in noCopyBufs) {
        if (![(KidoVirtioMTLBuffer *)item kidoSyncSHMToNoCopy])
            ok = NO;
    }
    for (id item in writtenIO) {
        [(KidoVirtioMTLTexture *)item kidoSyncToIOSurface];
    }
    for (id item in syncIO) {
        if (![writtenIO containsObject:item] ||
            !((KidoVirtioMTLTexture *)item)->_iosurfaceNeedsCPUReadback) {
            [(KidoVirtioMTLTexture *)item kidoSyncToIOSurfaceForce:YES];
        }
    }
    return ok;
}

- (BOOL)kidoIsFinalized
{
    pthread_mutex_lock(&_stateLock);
    BOOL done = _finalized;
    pthread_mutex_unlock(&_stateLock);
    return done;
}

- (void)kidoFinalizeWithError:(int32_t)errCode
                     gpuStart:(double)gpuStart
                       gpuEnd:(double)gpuEnd
{
#if __has_feature(objc_arc)
    __attribute__((objc_precise_lifetime)) KidoVirtioMTLCommandBuffer *keepAlive = self;
    (void)keepAlive;
#else
    KidoVirtioMTLCommandBuffer *keepAlive = KVM_RETAIN(self);
#endif

    pthread_mutex_lock(&_stateLock);
    if (_finalized) {
        pthread_mutex_unlock(&_stateLock);
        KVM_RELEASE(keepAlive);
        return;
    }
    if (_finalizing) {
        if (!pthread_equal(_finalizingThread, pthread_self())) {
            while (!_finalized)
                pthread_cond_wait(&_stateCond, &_stateLock);
        }
        pthread_mutex_unlock(&_stateLock);
        KVM_RELEASE(keepAlive);
        return;
    }

    _finalizing = YES;
    _finalizingThread = pthread_self();

    NSMutableArray *retainedSnap = _retainedObjects;
    _retainedObjects = nil;
    memset(_recentRetained, 0, sizeof(_recentRetained));
    _recentRetainedNext = 0u;
    NSMutableArray *noCopySnap = _touchedNoCopyBuffers;
    _touchedNoCopyBuffers = nil;
    NSMutableArray *gpuWrittenSnap = _gpuWrittenIOSurfaceTextures;
    _gpuWrittenIOSurfaceTextures = nil;
    NSMutableArray *writtenSnap = _writtenIOSurfaceTextures;
    NSMutableArray *syncSnap = _syncIOSurfaceTextures;
    _writtenIOSurfaceTextures = nil;
    _syncIOSurfaceTextures = nil;
    NSMutableArray *waitEventsSnap = _waitEvents;
    _waitEvents = nil;
    _waitCount = 0;

    uint8_t *streamSnap = _stream;
    _stream = NULL;
    _streamLen = 0;
    _streamCap = 0;

    NSMutableArray *sigEventsSnap = _signalEvents;
    _signalEvents = nil;
    size_t sigCount = _signalCount;
    uint64_t *sigValsSnap = NULL;
    if (sigCount > 0 && _signalValues) {
        sigValsSnap = (uint64_t *)malloc(sigCount * sizeof(uint64_t));
        if (sigValsSnap)
            memcpy(sigValsSnap, _signalValues, sigCount * sizeof(uint64_t));
        else
            sigCount = 0;
    }
    _signalCount = 0;

    NSMutableArray *schedSnap = _scheduledHandlers;
    _scheduledHandlers = nil;
    NSMutableArray *compSnap = _completedHandlers;
    _completedHandlers = nil;
    pthread_mutex_unlock(&_stateLock);

    /* Perform all host->guest readbacks BEFORE publishing Completed or firing handlers. */
    if (errCode == KMTL_OK && (noCopySnap || writtenSnap || syncSnap)) {
        BOOL readbackOK = [self kidoSyncReadbackResourcesWithNoCopy:noCopySnap
                                                  writtenIOSurfaces:writtenSnap
                                                     syncIOSurfaces:syncSnap];
        if (!readbackOK)
            errCode = KMTL_ERR_IO;
    }

    NSError *finalErr = nil;
    if (errCode != KMTL_OK) {
        @autoreleasepool {
            KidoVirtioMTLDevice *dev = (KidoVirtioMTLDevice *)[_queue device];
            finalErr = KVM_RETAIN([dev kidoErrorWithCode:errCode
                                                 message:"VirtioMetal command buffer execution error"]);
        }
    }

    NSMutableArray *lateSchedSnap = nil;
    pthread_mutex_lock(&_stateLock);
    if (errCode != KMTL_OK) {
        KVM_RELEASE(_error);
        _error = finalErr;
        finalErr = nil;
        _status = MTLCommandBufferStatusError;
    } else {
        _gpuStartTime = gpuStart;
        _gpuEndTime = gpuEnd;
        _status = MTLCommandBufferStatusCompleted;
    }
    if (_scheduledHandlers && [_scheduledHandlers count] > 0) {
        lateSchedSnap = _scheduledHandlers;
        _scheduledHandlers = nil;
    }
    pthread_mutex_unlock(&_stateLock);

    for (size_t i = 0; i < sigCount; i++) {
        KidoVirtioMTLEvent *ev = (KidoVirtioMTLEvent *)[sigEventsSnap objectAtIndex:i];
        [ev kidoRaiseSignaledValue:sigValsSnap[i]];
    }
    free(sigValsSnap);

    for (id item in schedSnap) {
        void (^blk)(id) = (void (^)(id))item;
        blk(self);
    }
    for (id item in lateSchedSnap) {
        void (^blk)(id) = (void (^)(id))item;
        blk(self);
    }
    KVM_RELEASE(lateSchedSnap);
    for (id item in compSnap) {
        void (^blk)(id) = (void (^)(id))item;
        blk(self);
    }

    /* Drain any late completed handlers and publish _finalized before releasing retained/noCopy
     * snapshots so waitUntilCompleted waiters never stall or deadlock on deallocators/RPCs. */
    for (;;) {
        pthread_mutex_lock(&_stateLock);
        if (!_completedHandlers || [_completedHandlers count] == 0) {
            _finalizing = NO;
            _finalized = YES;
            pthread_cond_broadcast(&_stateCond);
            pthread_mutex_unlock(&_stateLock);
            break;
        }
        NSMutableArray *lateComp = _completedHandlers;
        _completedHandlers = nil;
        pthread_mutex_unlock(&_stateLock);
        for (id item in lateComp) {
            void (^blk)(id) = (void (^)(id))item;
            blk(self);
        }
        KVM_RELEASE(lateComp);
    }

    free(streamSnap);
    KVM_RELEASE(retainedSnap);
    KVM_RELEASE(noCopySnap);
    KVM_RELEASE(gpuWrittenSnap);
    KVM_RELEASE(writtenSnap);
    KVM_RELEASE(syncSnap);
    KVM_RELEASE(waitEventsSnap);
    KVM_RELEASE(sigEventsSnap);
    KVM_RELEASE(schedSnap);
    KVM_RELEASE(compSnap);
    KVM_RELEASE(keepAlive);
}

- (void)commit
{
    pthread_mutex_lock(&_stateLock);
    if (_status >= MTLCommandBufferStatusCommitted) {
        pthread_mutex_unlock(&_stateLock);
        return;
    }
    _status = MTLCommandBufferStatusCommitted;
    _commitInFlight = YES;
    _commitThread = pthread_self();
    BOOL hasAsyncCallbacks = ([_completedHandlers count] > 0 || _signalCount > 0);
    BOOL encodeFailed = _encodeFailed;
    pthread_mutex_unlock(&_stateLock);

    if (encodeFailed) {
        int32_t errCode = KMTL_ERR_NOSPC;
        pthread_mutex_lock(&_stateLock);
        _commitFailed = YES;
        _commitError = errCode;
        _commitInFlight = NO;
        NSMutableArray *committedSnap = _committedHandlers;
        _committedHandlers = nil;
        pthread_cond_broadcast(&_stateCond);
        pthread_mutex_unlock(&_stateLock);

        if (committedSnap) {
            [self kidoRunHandlerSnapshot:committedSnap];
            KVM_RELEASE(committedSnap);
        }
        [self kidoFinalizeWithError:errCode gpuStart:0.0 gpuEnd:0.0];
        return;
    }

    /* Satisfy any pending cross-queue / cross-process event waits before GPU submit. */
    for (size_t i = 0; i < _waitCount; i++) {
        KidoVirtioMTLEvent *ev = (KidoVirtioMTLEvent *)[_waitEvents objectAtIndex:i];
        (void)[ev waitUntilSignaledValue:_waitValues[i] timeoutMS:5000ULL];
    }

    /* Flush noCopy / IOSurface / BAR4-overflow shared buffers before GPU execution. */
    BOOL uploadFailed = NO;
    if (_touchedNoCopyBuffers) {
        for (id item in _touchedNoCopyBuffers) {
            if (![(KidoVirtioMTLBuffer *)item kidoSyncNoCopyToSHM]) {
                uploadFailed = YES;
                break;
            }
        }
    }
    if (uploadFailed) {
        int32_t errCode = KMTL_ERR_IO;
        pthread_mutex_lock(&_stateLock);
        _commitFailed = YES;
        _commitError = errCode;
        _commitInFlight = NO;
        NSMutableArray *committedSnap = _committedHandlers;
        _committedHandlers = nil;
        pthread_cond_broadcast(&_stateCond);
        pthread_mutex_unlock(&_stateLock);

        if (committedSnap) {
            [self kidoRunHandlerSnapshot:committedSnap];
            KVM_RELEASE(committedSnap);
        }
        [self kidoFinalizeWithError:errCode gpuStart:0.0 gpuEnd:0.0];
        return;
    }

    _kernelStartTime = KvmMonotonicSeconds();

    KidoVirtioMTLDevice *dev = (KidoVirtioMTLDevice *)[_queue device];
    BOOL hasWritableNoCopy = NO;
    if (_touchedNoCopyBuffers) {
        for (id item in _touchedNoCopyBuffers) {
            KidoVirtioMTLBuffer *b = (KidoVirtioMTLBuffer *)item;
            if ([b kidoOverflowNeedsSyncReadback]) {
                hasWritableNoCopy = YES;
                break;
            }
        }
    }
    BOOL needsCPUReadback = (([_writtenIOSurfaceTextures count] > 0) ||
                             ([_syncIOSurfaceTextures count] > 0) ||
                             hasWritableNoCopy);
    BOOL canAsyncComplete =
        ([dev kidoCompletionSlotForQueueIndex:[_queue kidoCompletionSlotIndex]] != NULL &&
         !needsCPUReadback);
    BOOL needSyncComplete = needsCPUReadback || (hasAsyncCallbacks && !canAsyncComplete);

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_COMMIT_COMMAND_BUFFER;
    req.handle = [_queue kidoHandle];
    req.arg0 = needSyncComplete ? KMTL_COMMIT_WAIT_COMPLETED : 0ULL;
    req.arg1 = 0ULL; /* Worker is sole authority for queue commit sequences. */

    kern_return_t kr = [dev kidoRPC:&req
                              inBuf:(_streamLen > 0 ? _stream : NULL)
                              inLen:(uint32_t)_streamLen
                               resp:&resp
                             outBuf:NULL
                             outCap:0];
    _kernelEndTime = KvmMonotonicSeconds();

    if (kr != KERN_SUCCESS || resp.status != KMTL_OK) {
        int32_t errCode = (resp.status != 0) ? resp.status : (int32_t)kr;
        pthread_mutex_lock(&_stateLock);
        _commitFailed = YES;
        _commitError = errCode;
        _commitInFlight = NO;
        NSMutableArray *committedSnap = _committedHandlers;
        _committedHandlers = nil;
        pthread_cond_broadcast(&_stateCond);
        pthread_mutex_unlock(&_stateLock);

        if (committedSnap) {
            [self kidoRunHandlerSnapshot:committedSnap];
            KVM_RELEASE(committedSnap);
        }
        [self kidoFinalizeWithError:errCode gpuStart:0.0 gpuEnd:0.0];
        return;
    }

    /* Commit accepted: mark GPU-written overflow buffers and IOSurfaces now (before any handlers fire). */
    if (_touchedNoCopyBuffers) {
        for (id item in _touchedNoCopyBuffers) {
            KidoVirtioMTLBuffer *b = (KidoVirtioMTLBuffer *)item;
            if (b->_isOverflowShared)
                [b kidoNoteOverflowGPUCommit];
        }
    }
    if (_gpuWrittenIOSurfaceTextures) {
        for (id item in _gpuWrittenIOSurfaceTextures) {
            KidoVirtioMTLTexture *tex = (KidoVirtioMTLTexture *)item;
            [tex kidoMarkIOSurfaceGPUWritten];
            if (tex->_iosurfaceNeedsCPUReadback && ![_writtenIOSurfaceTextures containsObject:tex]) {
                if (!_writtenIOSurfaceTextures)
                    _writtenIOSurfaceTextures = [[NSMutableArray alloc] init];
                [_writtenIOSurfaceTextures addObject:tex];
            }
        }
        [_gpuWrittenIOSurfaceTextures removeAllObjects];
    }

    if (req.arg0 & KMTL_COMMIT_WAIT_COMPLETED) {
        double gs = (double)resp.arg0 * 1e-9;
        double ge = (double)resp.arg1 * 1e-9;
        pthread_mutex_lock(&_stateLock);
        _gpuStartTime = gs;
        _gpuEndTime = ge;
        _commitSyncDone = YES;
        if (!_finalized && !_finalizing)
            _status = MTLCommandBufferStatusScheduled;
        _commitInFlight = NO;
        NSMutableArray *committedSnap = _committedHandlers;
        _committedHandlers = nil;
        NSMutableArray *schedSnap = _scheduledHandlers;
        _scheduledHandlers = nil;
        pthread_cond_broadcast(&_stateCond);
        pthread_mutex_unlock(&_stateLock);

        if (committedSnap) {
            [self kidoRunHandlerSnapshot:committedSnap];
            KVM_RELEASE(committedSnap);
        }
        if (schedSnap) {
            [self kidoRunHandlerSnapshot:schedSnap];
            KVM_RELEASE(schedSnap);
        }
        [self kidoFinalizeWithError:KMTL_OK gpuStart:gs gpuEnd:ge];
        return;
    }

    /* Async commit: publish worker-issued sequence BEFORE firing committed/scheduled handlers. */
    uint64_t workerSeq = resp.arg0;
    [_queue kidoRecordSubmittedSeq:workerSeq];

    pthread_mutex_lock(&_stateLock);
    _commitSeq = workerSeq;
    if (!_finalized && !_finalizing)
        _status = MTLCommandBufferStatusScheduled;
    _commitInFlight = NO;
    NSMutableArray *committedSnap = _committedHandlers;
    _committedHandlers = nil;
    NSMutableArray *schedSnap = _scheduledHandlers;
    _scheduledHandlers = nil;
    pthread_cond_broadcast(&_stateCond);
    pthread_mutex_unlock(&_stateLock);

    if (committedSnap) {
        [self kidoRunHandlerSnapshot:committedSnap];
        KVM_RELEASE(committedSnap);
    }
    if (schedSnap) {
        [self kidoRunHandlerSnapshot:schedSnap];
        KVM_RELEASE(schedSnap);
    }

    if (workerSeq == 0ULL) {
        /* Degenerate immediate completion when worker issued seq 0. */
        [self kidoFinalizeWithError:KMTL_OK gpuStart:0.0 gpuEnd:0.0];
        return;
    }

    BOOL enqueueAsync = NO;
    pthread_mutex_lock(&_stateLock);
    if (([_completedHandlers count] > 0 || _signalCount > 0 ||
         [_writtenIOSurfaceTextures count] > 0 || _hasHeapResources) &&
        !_asyncEnqueued && !_finalized && !_finalizing) {
        _asyncEnqueued = YES;
        enqueueAsync = YES;
    }
    pthread_mutex_unlock(&_stateLock);

    if (enqueueAsync)
        [dev kidoEnqueueAsyncCompletion:self];
}

- (void)commitAndHold
{
    [self commit];
}

- (BOOL)commitAndWaitUntilSubmitted
{
    [self commit];
    [self waitUntilScheduled];
    return YES;
}

- (void)waitUntilScheduled
{
    pthread_mutex_lock(&_stateLock);
    BOOL needCommit = (_status < MTLCommandBufferStatusCommitted);
    pthread_mutex_unlock(&_stateLock);
    if (needCommit)
        [self commit];

    pthread_mutex_lock(&_stateLock);
    while (_commitInFlight && !pthread_equal(_commitThread, pthread_self()))
        pthread_cond_wait(&_stateCond, &_stateLock);
    if (_status < MTLCommandBufferStatusScheduled && _status != MTLCommandBufferStatusError)
        _status = MTLCommandBufferStatusScheduled;
    pthread_mutex_unlock(&_stateLock);
}

- (void)waitUntilCompleted
{
    pthread_mutex_lock(&_stateLock);
    BOOL needCommit = (_status < MTLCommandBufferStatusCommitted);
    pthread_mutex_unlock(&_stateLock);
    if (needCommit)
        [self commit];

    pthread_mutex_lock(&_stateLock);
    while (_commitInFlight && !pthread_equal(_commitThread, pthread_self()))
        pthread_cond_wait(&_stateCond, &_stateLock);
    if (_finalized) {
        pthread_mutex_unlock(&_stateLock);
        return;
    }
    if (_finalizing) {
        if (!pthread_equal(_finalizingThread, pthread_self())) {
            while (!_finalized)
                pthread_cond_wait(&_stateCond, &_stateLock);
        }
        pthread_mutex_unlock(&_stateLock);
        return;
    }
    BOOL commitFailed = _commitFailed;
    int32_t commitErr = _commitError;
    BOOL commitSyncDone = _commitSyncDone;
    double syncGs = _gpuStartTime;
    double syncGe = _gpuEndTime;
    uint64_t seq = _commitSeq;
    pthread_mutex_unlock(&_stateLock);

    if (commitFailed) {
        [self kidoFinalizeWithError:commitErr gpuStart:0.0 gpuEnd:0.0];
        return;
    }
    if (commitSyncDone) {
        [self kidoFinalizeWithError:KMTL_OK gpuStart:syncGs gpuEnd:syncGe];
        return;
    }

    double gs = 0.0;
    double ge = 0.0;
    int32_t waitErr = KMTL_OK;
    BOOL ok = [_queue kidoWaitSequence:seq
                           outGpuStart:&gs
                             outGpuEnd:&ge
                              outError:&waitErr];
    int32_t finalErr = (!ok || waitErr != KMTL_OK)
        ? (waitErr != KMTL_OK ? waitErr : KMTL_ERR_GPU)
        : KMTL_OK;
    [self kidoFinalizeWithError:finalErr gpuStart:gs gpuEnd:ge];
}

- (id)computeCommandEncoder
{
    return [self computeCommandEncoderWithDispatchType:MTLDispatchTypeSerial];
}

- (id)computeCommandEncoderWithDispatchType:(NSUInteger)dispatchType
{
    if (_activeEncoder || _status >= MTLCommandBufferStatusCommitted)
        return nil;
    uint16_t wireDispatchType = KvmNormalizeDispatchType(dispatchType);
    _curEncoderStartOffset = _streamLen;
    struct kmtl_cmd_hdr hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.op = KMTL_CMD_BEGIN_COMPUTE;
    hdr.flags = wireDispatchType;
    hdr.size = (uint32_t)sizeof(hdr);
    if (![self kidoAppendBytes:&hdr length:sizeof(hdr)])
        return nil;
    _activeEncoder = YES;
    KidoVirtioMTLComputeCommandEncoder *enc = [[KidoVirtioMTLComputeCommandEncoder alloc] initWithCommandBuffer:self];
    if (enc)
        enc->_dispatchType = (NSUInteger)wireDispatchType;
    return KVM_AUTORELEASE(enc);
}

- (id)computeCommandEncoderWithDescriptor:(id)descriptor
{
    NSUInteger dt = KvmGetUInt(descriptor, @selector(dispatchType), MTLDispatchTypeSerial);
    return [self computeCommandEncoderWithDispatchType:dt];
}

- (id)blitCommandEncoder
{
    if (_activeEncoder || _status >= MTLCommandBufferStatusCommitted)
        return nil;
    _curEncoderStartOffset = _streamLen;
    struct kmtl_cmd_hdr hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.op = KMTL_CMD_BEGIN_BLIT;
    hdr.size = (uint32_t)sizeof(hdr);
    if (![self kidoAppendBytes:&hdr length:sizeof(hdr)])
        return nil;
    _activeEncoder = YES;
    return KVM_AUTORELEASE([[KidoVirtioMTLBlitCommandEncoder alloc] initWithCommandBuffer:self]);
}

- (id)blitCommandEncoderWithDescriptor:(id)descriptor
{
    (void)descriptor;
    return [self blitCommandEncoder];
}

@end

int
KvmUsedResMergeOrAppend(KvmUsedResourceRec **arr, size_t *cnt, size_t *cap,
                        uint64_t h, uint32_t kind, uint32_t usage, uint32_t stages,
                        struct kmtl_cmd_use_resource *outCmd)
{
    for (size_t i = 0u; i < *cnt; i++) {
        if ((*arr)[i].handle == h && (*arr)[i].kind == kind) {
            uint32_t mu = (*arr)[i].usage | usage;
            uint32_t ms = (*arr)[i].stages | stages;
            if (mu == (*arr)[i].usage && ms == (*arr)[i].stages)
                return 0;
            (*arr)[i].usage = mu;
            (*arr)[i].stages = ms;
            memset(outCmd, 0, sizeof(*outCmd));
            outCmd->hdr.op = KMTL_CMD_USE_RESOURCE;
            outCmd->hdr.size = (uint32_t)sizeof(*outCmd);
            outCmd->handle = h;
            outCmd->kind = kind;
            outCmd->usage = mu;
            outCmd->stages = ms;
            return 1;
        }
    }
    if (*cnt >= KMTL_MAX_USE_RESOURCES_PER_ENC)
        return 0;
    if (*cnt == *cap) {
        size_t ncap = *cap ? (*cap * 2u) : 16u;
        if (ncap > KMTL_MAX_USE_RESOURCES_PER_ENC)
            ncap = KMTL_MAX_USE_RESOURCES_PER_ENC;
        KvmUsedResourceRec *nr = (KvmUsedResourceRec *)realloc(*arr, ncap * sizeof(*nr));
        if (!nr)
            return -1;
        *arr = nr;
        *cap = ncap;
    }
    (*arr)[(*cnt)++] = (KvmUsedResourceRec){
        .handle = h, .kind = kind, .usage = usage, .stages = stages,
    };
    memset(outCmd, 0, sizeof(*outCmd));
    outCmd->hdr.op = KMTL_CMD_USE_RESOURCE;
    outCmd->hdr.size = (uint32_t)sizeof(*outCmd);
    outCmd->handle = h;
    outCmd->kind = kind;
    outCmd->usage = usage;
    outCmd->stages = stages;
    return 1;
}
