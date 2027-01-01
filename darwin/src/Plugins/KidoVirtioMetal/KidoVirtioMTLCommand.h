/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#pragma once

#import "KidoVirtioMTLInternal.h"

/* Shared command-encoding helpers used by Compute, Blit, and Render encoders. */
uint64_t KvmResourceHandle(id obj);
uint64_t KvmBufferBaseOffset(id obj);
static inline uint64_t
KvmAddBufferOffset(uint64_t base, NSUInteger rel)
{
    uint64_t r = (uint64_t)rel;
    if (r > UINT64_MAX - base)
        return UINT64_MAX;
    return base + r;
}
void KvmTrackBufferIfNoCopy(KidoVirtioMTLCommandBuffer *cb, id bufObj);
void KvmMarkHeapBufferRangeDirty(id bufObj, NSUInteger relOffset, NSUInteger len);
void KvmSyncIOSurfaceTextureForRead(KidoVirtioMTLCommandBuffer *cb, id texObj);
void KvmEncodeSetBytes(KidoVirtioMTLCommandBuffer *cb, uint16_t op,
                       const void *bytes, NSUInteger length, NSUInteger index);

typedef struct KvmUsedResourceRec {
    uint64_t handle;
    uint32_t kind;
    uint32_t usage;
    uint32_t stages;
} KvmUsedResourceRec;

/* Returns 1 if a wire KMTL_CMD_USE_RESOURCE should be emitted (fills outCmd),
 * 0 if already covered (coalesced) or encoder distinct-view cap reached,
 * or -1 on allocation failure. */
int KvmUsedResMergeOrAppend(KvmUsedResourceRec **arr, size_t *cnt, size_t *cap,
                            uint64_t h, uint32_t kind, uint32_t usage, uint32_t stages,
                            struct kmtl_cmd_use_resource *outCmd);

@interface KidoVirtioMTLCommandQueue : NSObject {
@public
    KidoVirtioMTLDevice *_device;
    uint64_t _handle;
    uint32_t _completionSlotIndex;
    uint32_t _completionGeneration;
    NSUInteger _maxCommandBufferCount;
    NSUInteger _gpuPriority;
    NSUInteger _backgroundGPUPriority;
    BOOL _skipRender;
    uint64_t _lastSubmittedSeq;
    pthread_mutex_t _lock;
    NSString *_label;
}
- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
                        handle:(uint64_t)handle
           completionSlotIndex:(uint32_t)slotIndex
                  maxCmdBufCnt:(NSUInteger)maxCmdBufCnt;
- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
                        handle:(uint64_t)handle
           completionSlotIndex:(uint32_t)slotIndex
          completionGeneration:(uint32_t)generation
                  maxCmdBufCnt:(NSUInteger)maxCmdBufCnt;
- (uint64_t)kidoHandle;
- (uint32_t)kidoCompletionSlotIndex;
- (uint32_t)kidoCompletionGeneration;
- (void)kidoRecordSubmittedSeq:(uint64_t)seq;
- (id)device;
- (NSUInteger)maxCommandBufferCount;
- (id)commandBuffer;
- (id)commandBufferWithDescriptor:(id)descriptor;
- (id)commandBufferWithUnretainedReferences;
- (BOOL)setGPUPriority:(NSUInteger)priority;
- (BOOL)setGPUPriority:(NSUInteger)priority offset:(unsigned short)offset;
- (NSUInteger)getGPUPriority;
- (BOOL)setBackgroundGPUPriority:(NSUInteger)priority;
- (BOOL)setBackgroundGPUPriority:(NSUInteger)priority offset:(unsigned short)offset;
- (NSUInteger)getBackgroundGPUPriority;
- (void)setSubmissionQueue:(id)queue;
- (void)setCompletionQueue:(id)queue;
- (void)setSkipRender:(BOOL)skip;
- (BOOL)skipRender;
- (void)finish;
- (void)insertDebugCaptureBoundary;
- (void)addResidencySet:(id)residencySet;
- (void)addResidencySets:(const id *)residencySets count:(NSUInteger)count;
- (void)removeResidencySet:(id)residencySet;
- (void)removeResidencySets:(const id *)residencySets count:(NSUInteger)count;
- (BOOL)kidoWaitSequence:(uint64_t)seq
              outGpuStart:(double *)outGpuStart
                outGpuEnd:(double *)outGpuEnd
                 outError:(int32_t *)outError;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
@end

@interface KidoVirtioMTLCommandBuffer : NSObject {
@public
    KidoVirtioMTLCommandQueue *_queue;
    uint8_t *_stream;
    size_t _streamLen;
    size_t _streamCap;
    size_t _curEncoderStartOffset;
    MTLCommandBufferStatus _status;
    uint64_t _commitSeq;
    double _kernelStartTime;
    double _kernelEndTime;
    double _gpuStartTime;
    double _gpuEndTime;
    NSError *_error;
    NSMutableArray *_scheduledHandlers;
    NSMutableArray *_completedHandlers;
    NSMutableArray *_committedHandlers;
    NSMutableArray *_retainedObjects;
    KVM_UNSAFE id _recentRetained[8];
    uint32_t _recentRetainedNext;
    NSMutableArray *_gpuWrittenIOSurfaceTextures;
    NSMutableArray *_writtenIOSurfaceTextures;
    NSMutableArray *_syncIOSurfaceTextures;
    NSMutableArray *_touchedNoCopyBuffers;
    NSMutableArray *_waitEvents;
    uint64_t *_waitValues;
    size_t _waitCount;
    size_t _waitCap;
    NSMutableArray *_signalEvents;
    uint64_t *_signalValues;
    size_t _signalCount;
    size_t _signalCap;
    NSMutableDictionary *_userDictionary;
    NSUInteger _errorOptions;
    NSUInteger _protectionOptions;
    BOOL _retainedReferences;
    BOOL _activeEncoder;
    pthread_mutex_t _stateLock;
    pthread_cond_t _stateCond;
    pthread_t _commitThread;
    pthread_t _finalizingThread;
    int32_t _commitError;
    BOOL _commitInFlight;
    BOOL _commitFailed;
    BOOL _commitSyncDone;
    BOOL _finalizing;
    BOOL _finalized;
    BOOL _asyncEnqueued;
    BOOL _hasHeapResources;
    BOOL _encodeFailed;
    uint32_t _usedResEmitCount;
    NSString *_label;
}
- (instancetype)initWithQueue:(KidoVirtioMTLCommandQueue *)queue;
- (BOOL)kidoAppendBytes:(const void *)bytes length:(size_t)len;
- (BOOL)kidoInsertBytes:(const void *)bytes length:(size_t)len atOffset:(size_t)insertOffset;
- (BOOL)kidoEmitLinearTextureSync:(KidoVirtioMTLTexture *)tex
                      texToBuffer:(BOOL)texToBuf
              insertBeforeEncoder:(BOOL)beforeEncoder
                  wrapBlitEncoder:(BOOL)wrapBlit;
- (BOOL)kidoEmitEndAndFlushDirtyLinearTexs:(NSMutableArray *)dirtyTexs;
- (void)kidoRetainObject:(id)obj;
- (void)kidoRecordIOSurfaceGPUWritten:(KidoVirtioMTLTexture *)tex;
- (void)kidoSyncIOSurfaceTextureForRead:(id)texObj;
- (void)kidoMarkIOSurfaceTextureWritten:(KidoVirtioMTLTexture *)tex;
- (void)kidoMarkIOSurfaceTextureNeedsCPUReadback:(KidoVirtioMTLTexture *)tex;
- (void)kidoTrackNoCopyBuffer:(KidoVirtioMTLBuffer *)buf;
- (BOOL)kidoTryConsumeUseResourceSlot;
- (void)kidoEndActiveEncoder;
- (BOOL)kidoIsFinalized;
- (void)kidoFinalizeWithError:(int32_t)errCode
                     gpuStart:(double)gpuStart
                       gpuEnd:(double)gpuEnd;
- (id)device;
- (id)commandQueue;
- (BOOL)retainedReferences;
- (MTLCommandBufferStatus)status;
- (NSError *)error;
- (NSUInteger)errorOptions;
- (void)setErrorOptions:(NSUInteger)options;
- (NSUInteger)protectionOptions;
- (void)setProtectionOptions:(NSUInteger)options;
- (void)setResponsibleProcess:(int)pid;
- (id)userDictionary;
- (id)logs;
- (double)kernelStartTime;
- (double)kernelEndTime;
- (double)GPUStartTime;
- (double)GPUEndTime;
- (void)enqueue;
- (void)commit;
- (void)commitAndHold;
- (BOOL)commitAndWaitUntilSubmitted;
- (void)waitUntilScheduled;
- (void)waitUntilCompleted;
- (void)__waitUntilScheduledAsync:(void (^)(id))block;
- (void)__waitUntilCompletedAsync:(void (^)(id))block;
- (void)addScheduledHandler:(void (^)(id))block;
- (void)addCompletedHandler:(void (^)(id))block;
- (void)addCommittedHandler:(void (^)(id))block;
- (void)encodeSignalEvent:(id)event value:(uint64_t)value;
- (void)encodeWaitForEvent:(id)event value:(uint64_t)value;
- (void)presentDrawable:(id)drawable;
- (void)presentDrawable:(id)drawable atTime:(double)presentationTime;
- (void)presentDrawable:(id)drawable afterMinimumDuration:(double)duration;
- (void)pushDebugGroup:(NSString *)string;
- (void)popDebugGroup;
- (void)useResidencySet:(id)residencySet;
- (void)useResidencySets:(const id *)residencySets count:(NSUInteger)count;
- (id)computeCommandEncoder;
- (id)computeCommandEncoderWithDispatchType:(NSUInteger)dispatchType;
- (id)computeCommandEncoderWithDescriptor:(id)descriptor;
- (id)blitCommandEncoder;
- (id)blitCommandEncoderWithDescriptor:(id)descriptor;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
@end
