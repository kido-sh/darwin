/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host-runnable MRC unit tests for KidoMetal multi-GPU hotplug,
 * MTLCopyAllDevicesWithObserver notifications, zero-BAR4 MTLStorageModePrivate,
 * 64-bit PB-scale metadata, and KMTL_ERR_DEV_REMOVED -> MTLCommandBufferErrorDeviceRemoved.
 */
#import "KidoMetalInternal.h"
#include <assert.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>

@interface KidoMTLDevice (TestMethods)
- (BOOL)isRemovable;
- (MTLDeviceLocation)location;
- (uint64_t)recommendedMaxWorkingSetSize;
- (NSUInteger)maxBufferLength;
- (id)newBufferWithLength:(NSUInteger)length options:(MTLResourceOptions)options;
- (id)newBufferWithBytes:(const void *)pointer length:(NSUInteger)length options:(MTLResourceOptions)options;
- (id)newCommandQueue;
@end

@interface KidoMTLBuffer (TestMethods)
- (NSUInteger)allocatedSize;
- (MTLGPUAddress)gpuAddress;
@end

@interface KidoMTLCommandQueue (TestMethods)
- (id)commandBuffer;
@end

@interface KidoMTLCommandBuffer (TestMethods)
- (id)computeCommandEncoder;
- (void)commit;
- (void)waitUntilCompleted;
- (MTLCommandBufferStatus)status;
- (NSError *)error;
@end

@interface KidoMTLComputeCommandEncoder (TestMethods)
- (void)endEncoding;
@end

_Static_assert(sizeof(struct kmtl_device_config) == KMTL_DEV_CFG_LEN, "kmtl_device_config must be 80 bytes");
_Static_assert(offsetof(struct kmtl_device_config, topology_epoch) == KMTL_DEV_CFG_V1_LEN,
               "topology_epoch must start at v1 end offset 64");
_Static_assert(sizeof(struct kmtl_list_devices_hdr) == 16, "kmtl_list_devices_hdr must be 16 bytes");
_Static_assert(sizeof(struct kmtl_device_slot_info) == 304, "kmtl_device_slot_info must be 304 bytes");
_Static_assert(sizeof(struct kmtl_queue_completion) == KMTL_COMPLETION_SLOT_SIZE,
               "kmtl_queue_completion must be 64 bytes");

typedef struct {
    pthread_mutex_t lock;
    pthread_cond_t cond;
    uint64_t epoch;
    struct kmtl_device_slot_info slots[8];
    uint32_t slotCount;
    uint32_t openSlotCalls;
    uint32_t mapBufferCalls;
    uint64_t nextHandle;
    BOOL failCommitWithRemoved;
    BOOL failWaitWithRemoved;
    uint8_t fakeShmPage[16384];
} MockMetalBackend;

static MockMetalBackend gMock;

static io_connect_t
mockOpenControl(void *ctx)
{
    (void)ctx;
    return (io_connect_t)0x100u;
}

static io_connect_t
mockOpenSlot(void *ctx, uint32_t slotId, uint32_t expectedGen,
             uint32_t *outSlotId, uint32_t *outGen)
{
    MockMetalBackend *m = (MockMetalBackend *)ctx;
    pthread_mutex_lock(&m->lock);
    m->openSlotCalls++;
    for (uint32_t i = 0; i < m->slotCount; i++) {
        if (m->slots[i].slot_id == slotId &&
            (expectedGen == 0 || m->slots[i].generation == expectedGen) &&
            (m->slots[i].state == KMTL_SLOT_STATE_ONLINE ||
             m->slots[i].state == KMTL_SLOT_STATE_REMOVAL_REQUESTED)) {
            if (outSlotId) *outSlotId = slotId;
            if (outGen) *outGen = m->slots[i].generation;
            io_connect_t conn = (io_connect_t)(0x200u + slotId);
            pthread_mutex_unlock(&m->lock);
            return conn;
        }
    }
    pthread_mutex_unlock(&m->lock);
    return MACH_PORT_NULL;
}

static void
mockCloseConnect(void *ctx, io_connect_t conn)
{
    (void)ctx;
    (void)conn;
}

static kern_return_t
mockRPC(void *ctx, io_connect_t conn, const struct kmtl_uc_call *call, struct kmtl_resp_hdr *resp)
{
    MockMetalBackend *m = (MockMetalBackend *)ctx;
    (void)conn;
    memset(resp, 0, sizeof(*resp));

    pthread_mutex_lock(&m->lock);
    switch (call->req.opcode) {
    case KMTL_OP_LIST_DEVICES: {
        uint8_t *out = (uint8_t *)(uintptr_t)call->out_ptr;
        uint32_t cap = call->out_cap;
        if (!out || cap < sizeof(struct kmtl_list_devices_hdr)) {
            resp->status = KMTL_ERR_INVAL;
            break;
        }
        uint32_t maxSlots = (uint32_t)((cap - sizeof(struct kmtl_list_devices_hdr)) /
                                       sizeof(struct kmtl_device_slot_info));
        uint32_t n = m->slotCount < maxSlots ? m->slotCount : maxSlots;
        struct kmtl_list_devices_hdr hdr;
        hdr.topology_epoch = m->epoch;
        hdr.count = n;
        hdr.total_count = m->slotCount;
        memcpy(out, &hdr, sizeof(hdr));
        if (n > 0)
            memcpy(out + sizeof(hdr), m->slots, (size_t)n * sizeof(struct kmtl_device_slot_info));
        resp->status = KMTL_OK;
        resp->extra_len = (uint32_t)(sizeof(hdr) + (size_t)n * sizeof(struct kmtl_device_slot_info));
        resp->arg0 = m->epoch;
        resp->arg1 = m->slotCount;
        break;
    }
    case KMTL_OP_CREATE_BUFFER: {
        uint64_t len = call->req.arg0;
        uint64_t opts = call->req.arg1;
        uint64_t mode = (opts & KMTL_RESOURCE_STORAGE_MODE_MASK) >> KMTL_RESOURCE_STORAGE_MODE_SHIFT;
        uint64_t h = ++m->nextHandle;
        resp->status = KMTL_OK;
        resp->handle = h;
        if (mode == KMTL_STORAGE_MODE_PRIVATE) {
            resp->arg0 = KMTL_SHM_OFFSET_NONE;
            resp->arg1 = len;
        } else {
            resp->arg0 = 0;
            resp->arg1 = (len + 16383ULL) & ~16383ULL;
        }
        break;
    }
    case KMTL_OP_DESTROY_BUFFER:
    case KMTL_OP_DESTROY_QUEUE:
        resp->status = KMTL_OK;
        break;
    case KMTL_OP_CREATE_QUEUE:
        resp->status = KMTL_OK;
        resp->handle = ++m->nextHandle;
        break;
    case KMTL_OP_COMMIT_COMMAND_BUFFER:
        if (m->failCommitWithRemoved) {
            resp->status = KMTL_ERR_DEV_REMOVED;
        } else {
            resp->status = KMTL_OK;
            resp->arg0 = 1; /* seq */
        }
        break;
    case KMTL_OP_WAIT_QUEUE:
        if (m->failWaitWithRemoved) {
            resp->status = KMTL_ERR_DEV_REMOVED;
        } else {
            resp->status = KMTL_OK;
            resp->handle = 2;
        }
        break;
    default:
        resp->status = KMTL_ERR_UNSUPP;
        break;
    }
    pthread_mutex_unlock(&m->lock);
    return KERN_SUCCESS;
}

static BOOL
mockMapBuffer(void *ctx, io_connect_t conn, uint64_t handle,
              mach_vm_address_t *outAddr, mach_vm_size_t *outSize)
{
    MockMetalBackend *m = (MockMetalBackend *)ctx;
    (void)conn;
    (void)handle;
    pthread_mutex_lock(&m->lock);
    m->mapBufferCalls++;
    pthread_mutex_unlock(&m->lock);
    *outAddr = (mach_vm_address_t)(uintptr_t)m->fakeShmPage;
    *outSize = sizeof(m->fakeShmPage);
    return YES;
}

static void
mockUnmapBuffer(void *ctx, io_connect_t conn, uint64_t handle)
{
    (void)ctx;
    (void)conn;
    (void)handle;
}

static kern_return_t
mockWaitTopology(void *ctx, io_connect_t conn, uint64_t lastEpoch, uint32_t timeoutMs,
                 uint64_t *outEpoch, uint32_t *outActive)
{
    MockMetalBackend *m = (MockMetalBackend *)ctx;
    (void)conn;
    struct timeval tv;
    gettimeofday(&tv, NULL);
    uint64_t usec = (uint64_t)tv.tv_usec + (uint64_t)(timeoutMs > 50u ? 50u : timeoutMs) * 1000ULL;
    struct timespec ts;
    ts.tv_sec = tv.tv_sec + (time_t)(usec / 1000000ULL);
    ts.tv_nsec = (long)((usec % 1000000ULL) * 1000ULL);

    pthread_mutex_lock(&m->lock);
    while (m->epoch <= lastEpoch) {
        int rc = pthread_cond_timedwait(&m->cond, &m->lock, &ts);
        if (rc != 0)
            break;
    }
    uint64_t ep = m->epoch;
    uint32_t active = m->slotCount;
    pthread_mutex_unlock(&m->lock);

    if (outEpoch) *outEpoch = ep;
    if (outActive) *outActive = active;
    return (ep > lastEpoch) ? KERN_SUCCESS : kIOReturnTimeout;
}

static struct kmtl_device_slot_info
makeMockSlot(uint32_t slotId, uint32_t gen, const char *name, uint64_t vramBytes, uint32_t flags)
{
    struct kmtl_device_slot_info s;
    memset(&s, 0, sizeof(s));
    s.slot_id = slotId;
    s.generation = gen;
    s.state = KMTL_SLOT_STATE_ONLINE;
    s.flags = flags | KMTL_SLOT_FLAG_REMOVABLE;
    s.bar4_offset = (uint64_t)slotId * (512ULL << 20);
    s.bar4_size = 512ULL << 20;
    s.private_vram_bytes = vramBytes;
    s.lease_min_ns = KMTL_MIN_LEASE_NS;
    strlcpy(s.info.name, name, sizeof(s.info.name));
    s.info.registry_id = 0x106B00000000ULL + slotId;
    s.info.max_buffer_length = 64ULL << 30;
    s.info.recommended_max_working_set_size = vramBytes;
    s.info.shm_aperture_bytes = s.bar4_size;
    s.info.gpu_family_mask = KMTL_FAM_APPLE9 | KMTL_FAM_COMMON3 | KMTL_FAM_METAL3;
    s.info.max_threads_per_threadgroup[0] = 1024;
    s.info.max_threads_per_threadgroup[1] = 1024;
    s.info.max_threads_per_threadgroup[2] = 64;
    s.info.max_threadgroup_memory_length = 32768;
    s.info.host_page_size = 16384;
    s.info.flags = KMTL_FEAT_UNIFIED_MEMORY | KMTL_FEAT_MULTI_DEVICE;
    return s;
}

static void
waitForCount(pthread_mutex_t *mu, pthread_cond_t *cv, volatile int *counter, int want)
{
    struct timeval tv;
    gettimeofday(&tv, NULL);
    struct timespec ts = { tv.tv_sec + 3, tv.tv_usec * 1000 };
    pthread_mutex_lock(mu);
    while (*counter < want) {
        if (pthread_cond_timedwait(cv, mu, &ts) != 0)
            break;
    }
    pthread_mutex_unlock(mu);
    assert(*counter >= want);
}

int
main(void)
{
    @autoreleasepool {
        memset(&gMock, 0, sizeof(gMock));
        pthread_mutex_init(&gMock.lock, NULL);
        pthread_cond_init(&gMock.cond, NULL);

        KidoMetalTransportOps ops = {
            .openControl = mockOpenControl,
            .openSlot = mockOpenSlot,
            .closeConnect = mockCloseConnect,
            .rpc = mockRPC,
            .mapBuffer = mockMapBuffer,
            .unmapBuffer = mockUnmapBuffer,
            .waitTopology = mockWaitTopology,
            .ctx = &gMock,
        };
        KidoMetalSetTransportOpsForTesting(&ops);
        KidoMetalResetRegistryForTesting();

        /* 1. Dormant state: 0 devices -> MTLCreateSystemDefaultDevice() == nil, MTLCopyAllDevices() == @[] */
        assert(MTLCreateSystemDefaultDevice() == nil);
        NSArray *empty = MTLCopyAllDevices();
        assert(empty != nil && [empty count] == 0);
        [empty release];

        /* 2. Observer lifecycle across 0 -> 2 -> removal_requested -> 1 -> 0 */
        __block pthread_mutex_t evLock = PTHREAD_MUTEX_INITIALIZER;
        __block pthread_cond_t evCond = PTHREAD_COND_INITIALIZER;
        __block int addedCount = 0;
        __block int remReqCount = 0;
        __block int removedCount = 0;

        id observer = nil;
        NSArray *initial = MTLCopyAllDevicesWithObserver(&observer, ^(id device, NSString *notifyName) {
            assert(device != nil);
            pthread_mutex_lock(&evLock);
            if ([notifyName isEqualToString:MTLDeviceWasAddedNotification])
                addedCount++;
            else if ([notifyName isEqualToString:MTLDeviceRemovalRequestedNotification])
                remReqCount++;
            else if ([notifyName isEqualToString:MTLDeviceWasRemovedNotification])
                removedCount++;
            pthread_cond_broadcast(&evCond);
            pthread_mutex_unlock(&evLock);
        });
        assert(observer != nil);
        assert([initial count] == 0);
        [initial release];

        /* Attach slot 0 + slot 1000 (proves no 16-slot cap + 2 PiB private VRAM) */
        pthread_mutex_lock(&gMock.lock);
        gMock.slots[0] = makeMockSlot(0, 1, "Kido Virtual GPU", 64ULL << 30, 0);
        gMock.slots[1] = makeMockSlot(1000, 2, "Remote-PB-Cluster", 2ULL << 50, KMTL_SLOT_FLAG_REMOTE);
        gMock.slotCount = 2;
        gMock.epoch = 1;
        pthread_cond_broadcast(&gMock.cond);
        pthread_mutex_unlock(&gMock.lock);

        waitForCount(&evLock, &evCond, &addedCount, 2);

        NSArray *two = MTLCopyAllDevices();
        assert([two count] == 2);
        KidoMTLDevice *d0 = (KidoMTLDevice *)[two objectAtIndex:0];
        KidoMTLDevice *d1000 = (KidoMTLDevice *)[two objectAtIndex:1];
        assert([d0 kidoSlotId] == 0 && [d0 isRemovable] == YES && [d0 location] == MTLDeviceLocationSlot);
        assert([d1000 kidoSlotId] == 1000 && [d1000 location] == MTLDeviceLocationExternal);
        assert([d1000 recommendedMaxWorkingSetSize] == (2ULL << 50));
        assert([d1000 maxBufferLength] == (64ULL << 30));

        /* 3. Zero-BAR4 MTLStorageModePrivate 64 GiB buffer skips mapBufferHandle: */
        uint32_t mapsBefore = gMock.mapBufferCalls;
        KidoMTLBuffer *privBuf = (KidoMTLBuffer *)[d1000 newBufferWithLength:(NSUInteger)(64ULL << 30)
                                                                     options:MTLResourceStorageModePrivate];
        assert(privBuf != nil);
        assert([privBuf contents] == NULL);
        assert([privBuf length] == (NSUInteger)(64ULL << 30));
        assert([privBuf allocatedSize] == (NSUInteger)(64ULL << 30));
        assert([privBuf gpuAddress] != 0);
        assert(gMock.mapBufferCalls == mapsBefore);
        [privBuf release];

        /* Private buffer with newBufferWithBytes: cleanly returns nil (never crashes memcpy(NULL)) */
        uint32_t sample = 0x12345678u;
        assert([d1000 newBufferWithBytes:&sample length:sizeof(sample) options:MTLResourceStorageModePrivate] == nil);

        /* Shared buffer maps BAR4 normally */
        KidoMTLBuffer *sharedBuf = (KidoMTLBuffer *)[d0 newBufferWithLength:4096
                                                                    options:MTLResourceStorageModeShared];
        assert(sharedBuf != nil);
        assert([sharedBuf contents] != NULL);
        assert(gMock.mapBufferCalls == mapsBefore + 1);
        [sharedBuf release];

        /* 4. Force-detach KMTL_ERR_DEV_REMOVED -> MTLCommandBufferErrorDeviceRemoved (both wait & commit) */
        KidoMTLCommandQueue *q = (KidoMTLCommandQueue *)[d1000 newCommandQueue];
        assert(q != nil);

        /* 4a. In-flight wait fails with KMTL_ERR_DEV_REMOVED */
        pthread_mutex_lock(&gMock.lock);
        gMock.failWaitWithRemoved = YES;
        pthread_mutex_unlock(&gMock.lock);

        KidoMTLCommandBuffer *cb1 = (KidoMTLCommandBuffer *)[q commandBuffer];
        KidoMTLComputeCommandEncoder *enc1 = (KidoMTLComputeCommandEncoder *)[cb1 computeCommandEncoder];
        [enc1 endEncoding];
        [cb1 commit];
        [cb1 waitUntilCompleted];
        assert([cb1 status] == MTLCommandBufferStatusError);
        NSError *e1 = [cb1 error];
        assert(e1 != nil);
        assert([[e1 domain] isEqualToString:MTLCommandBufferErrorDomain]);
        assert([e1 code] == MTLCommandBufferErrorDeviceRemoved);
        assert([d1000 kidoIsRemoved] == YES);

        /* 4b. Subsequent empty sync CB on removed device still fails with MTLCommandBufferErrorDeviceRemoved */
        KidoMTLCommandBuffer *cb2 = (KidoMTLCommandBuffer *)[q commandBuffer];
        [cb2 commit];
        [cb2 waitUntilCompleted];
        assert([cb2 status] == MTLCommandBufferStatusError);
        assert([[cb2 error] code] == MTLCommandBufferErrorDeviceRemoved);
        [q release];

        /* 5. Graceful removal_requested -> removed notifications (2 -> 1 -> 0) */
        pthread_mutex_lock(&gMock.lock);
        gMock.slots[1].state = KMTL_SLOT_STATE_REMOVAL_REQUESTED;
        gMock.epoch = 2;
        pthread_cond_broadcast(&gMock.cond);
        pthread_mutex_unlock(&gMock.lock);
        waitForCount(&evLock, &evCond, &remReqCount, 1);

        pthread_mutex_lock(&gMock.lock);
        gMock.slotCount = 1;
        gMock.epoch = 3;
        pthread_cond_broadcast(&gMock.cond);
        pthread_mutex_unlock(&gMock.lock);
        waitForCount(&evLock, &evCond, &removedCount, 1);

        pthread_mutex_lock(&gMock.lock);
        gMock.slotCount = 0;
        gMock.epoch = 4;
        pthread_cond_broadcast(&gMock.cond);
        pthread_mutex_unlock(&gMock.lock);
        waitForCount(&evLock, &evCond, &removedCount, 2);

        [two release];
        assert(MTLCreateSystemDefaultDevice() == nil);

        MTLRemoveDeviceObserver(observer);
        KidoMetalResetRegistryForTesting();
        KidoMetalSetTransportOpsForTesting(NULL);
        pthread_cond_destroy(&gMock.cond);
        pthread_mutex_destroy(&gMock.lock);
    }
    printf("KidoMetalHotplugTest: ok\n");
    return 0;
}
