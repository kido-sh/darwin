/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoMetalInternal.h"
#import "mtl4/KidoMTL4Internal.h"
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <malloc/malloc.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

extern kern_return_t mach_vm_remap(vm_map_t target_task,
                                   mach_vm_address_t *target_address,
                                   mach_vm_size_t size,
                                   mach_vm_offset_t mask,
                                   int flags,
                                   vm_map_t src_task,
                                   mach_vm_address_t src_address,
                                   boolean_t copy,
                                   vm_prot_t *cur_protection,
                                   vm_prot_t *max_protection,
                                   vm_inherit_t inheritance);

#define KMTL_PRIV_GPU_BASE  0x800000000000ULL
#define KMTL_SHM_GPU_BASE   0x100000000ULL
#define KMTL_PRIV_GPU_SHIFT 16u
#define KMTL_TS_FREQ_HZ     24000000ULL

enum {
    kErrorBufCap     = 65536,
    kSrcLibOutBufCap = 262144,
    kLibOutBufCap    = KMTL_MAX_OUT_PAYLOAD,
    kInitSlotCap     = 32u,
    kListDevRetries  = 3,
    kInitRegCap      = 8,
    kInitEventCap    = 8,
    kInitObsCap      = 4,
    kWatchRetryNs    = 200000000L,
    kWatchTimeoutMs  = 500u,
    kMaxFnNameLen    = 65536u,
    kMaxFnConsts     = 256u,
    kDefTgMaxXY      = 1024,
    kDefTgMaxZ       = 64,
    kMaxCompTasks    = 4,
    kMinTexAlign     = 16,
    kInPlaceMinBytes = 256u * 1024u,
    kMaxMacros       = 1024u,
    kDefMaxThreads   = 1024,
    kDefExecWidth    = 32,
    kDefDrawables    = 3u,
};

static inline NSUInteger
KidoHostPageSize(const struct kmtl_device_info *info)
{
    if (info && info->host_page_size)
        return (NSUInteger)info->host_page_size;
    int ps = getpagesize();
    return ps > 0 ? (NSUInteger)ps : (NSUInteger)vm_page_size;
}

static NSArray *
KidoDecodeFunctionNames(const char *buf, uint32_t len)
{
    if (!buf || len == 0)
        return [NSArray array];
    NSMutableArray *arr = [NSMutableArray array];
    uint32_t i = 0;
    while (i < len) {
        uint32_t start = i;
        while (i < len && buf[i] != '\0')
            i++;
        if (i > start) {
            NSString *s = [[NSString alloc] initWithBytes:buf + start
                                                   length:(NSUInteger)(i - start)
                                                 encoding:NSUTF8StringEncoding];
            if (s) {
                [arr addObject:s];
                [s release];
            }
        }
        i++;
    }
    return arr;
}

/* --- Transport Abstraction & Multi-GPU Device Registry --- */

static const KidoMetalTransportOps *sTestTransportOps = NULL;

static io_service_t
KidoCopyVirtioMetalService(void)
{
    io_service_t service = IOServiceGetMatchingService(
        kIOMainPortDefault, IOServiceMatching("VirtioMetalDevice"));
    if (!service) {
        service = IOServiceGetMatchingService(
            kIOMainPortDefault, IOServiceNameMatching("VirtioMetal"));
    }
    return service;
}

static io_connect_t
KidoOpenControlConnection(void)
{
    if (sTestTransportOps && sTestTransportOps->openControl)
        return sTestTransportOps->openControl(sTestTransportOps->ctx);
    io_service_t service = KidoCopyVirtioMetalService();
    if (!service)
        return MACH_PORT_NULL;
    io_connect_t conn = MACH_PORT_NULL;
    kern_return_t kr = IOServiceOpen(service, mach_task_self(), KMTL_UC_TYPE_CONTROL, &conn);
    IOObjectRelease(service);
    if (kr != KERN_SUCCESS)
        return MACH_PORT_NULL;
    return conn;
}

static io_connect_t
KidoOpenSlotConnection(uint32_t slotId, uint32_t expectedGen,
                       uint32_t *outSlotId, uint32_t *outGen)
{
    if (sTestTransportOps && sTestTransportOps->openSlot) {
        return sTestTransportOps->openSlot(sTestTransportOps->ctx, slotId, expectedGen,
                                           outSlotId, outGen);
    }
    io_service_t service = KidoCopyVirtioMetalService();
    if (!service)
        return MACH_PORT_NULL;
    io_connect_t conn = MACH_PORT_NULL;
    kern_return_t kr = IOServiceOpen(service, mach_task_self(), KMTL_UC_TYPE_SLOT_DEFERRED, &conn);
    IOObjectRelease(service);
    if (kr != KERN_SUCCESS || conn == MACH_PORT_NULL)
        return MACH_PORT_NULL;

    uint64_t inScalars[2] = { (uint64_t)slotId, (uint64_t)expectedGen };
    uint64_t outScalars[2] = { 0, 0 };
    uint32_t outCount = 2;
    kr = IOConnectCallScalarMethod(conn, KMTL_UC_SELECTOR_OPEN_SLOT,
                                   inScalars, 2, outScalars, &outCount);
    if (kr != KERN_SUCCESS) {
        IOServiceClose(conn);
        return MACH_PORT_NULL;
    }
    if (outSlotId)
        *outSlotId = (outCount >= 1) ? (uint32_t)outScalars[0] : slotId;
    if (outGen)
        *outGen = (outCount >= 2) ? (uint32_t)outScalars[1] : expectedGen;
    return conn;
}

static void
KidoCloseConnection(io_connect_t conn)
{
    if (conn == MACH_PORT_NULL)
        return;
    if (sTestTransportOps && sTestTransportOps->closeConnect) {
        sTestTransportOps->closeConnect(sTestTransportOps->ctx, conn);
        return;
    }
    IOServiceClose(conn);
}

static kern_return_t
KidoTransportRPC(io_connect_t conn, const struct kmtl_uc_call *call, struct kmtl_resp_hdr *resp)
{
    if (sTestTransportOps && sTestTransportOps->rpc)
        return sTestTransportOps->rpc(sTestTransportOps->ctx, conn, call, resp);
    size_t respSize = sizeof(*resp);
    kern_return_t kr = IOConnectCallStructMethod(conn, KMTL_UC_SELECTOR_RPC,
                                                 call, sizeof(*call),
                                                 resp, &respSize);
    if (kr != KERN_SUCCESS || respSize < sizeof(*resp))
        return (kr != KERN_SUCCESS) ? kr : kIOReturnIOError;
    return KERN_SUCCESS;
}

static kern_return_t
KidoTransportWaitTopology(io_connect_t conn, uint64_t lastEpoch, uint32_t timeoutMs,
                          uint64_t *outEpoch, uint32_t *outActive)
{
    if (sTestTransportOps && sTestTransportOps->waitTopology) {
        return sTestTransportOps->waitTopology(sTestTransportOps->ctx, conn,
                                               lastEpoch, timeoutMs, outEpoch, outActive);
    }
    uint64_t inScalars[2] = { lastEpoch, (uint64_t)timeoutMs };
    uint64_t outScalars[2] = { lastEpoch, 0 };
    uint32_t outCount = 2;
    kern_return_t kr = IOConnectCallScalarMethod(conn, KMTL_UC_SELECTOR_WAIT_TOPOLOGY,
                                                 inScalars, 2, outScalars, &outCount);
    if (outEpoch && outCount >= 1)
        *outEpoch = outScalars[0];
    if (outActive && outCount >= 2)
        *outActive = (uint32_t)outScalars[1];
    return kr;
}

typedef struct {
    uint32_t slotId;
    uint32_t generation;
    uint32_t state;
    KidoMTLDevice *device;
} KidoRegistrySlotEntry;

@interface KidoDeviceObserver : NSObject {
@public
    MTLDeviceNotificationHandler _handler;
    BOOL _active;
}
@end

@implementation KidoDeviceObserver
- (void)dealloc
{
    if (_handler) {
        Block_release(_handler);
        _handler = NULL;
    }
    [super dealloc];
}
@end

typedef struct {
    KidoMTLDevice *device;
    NSString *notifyName;
} KidoPendingDeviceEvent;

typedef struct {
    pthread_mutex_t lock;
    io_connect_t controlConn;
    uint64_t lastEpoch;
    KidoRegistrySlotEntry *entries;
    size_t entryCount;
    size_t entryCap;
    KidoDeviceObserver **observers;
    size_t observerCount;
    size_t observerCap;
    BOOL watcherRunning;
    BOOL watcherStop;
    pthread_t watcherThread;
} KidoDeviceRegistry;

static KidoDeviceRegistry sRegistry = {
    .lock = PTHREAD_MUTEX_INITIALIZER,
    .controlConn = MACH_PORT_NULL,
    .lastEpoch = 0,
    .entries = NULL,
    .entryCount = 0,
    .entryCap = 0,
    .observers = NULL,
    .observerCount = 0,
    .observerCap = 0,
    .watcherRunning = NO,
    .watcherStop = NO,
};

static BOOL
KidoFetchDeviceSlots(io_connect_t controlConn,
                     struct kmtl_device_slot_info **outSlots,
                     uint32_t *outCount,
                     uint64_t *outEpoch,
                     BOOL *outUnsupported)
{
    *outSlots = NULL;
    *outCount = 0;
    if (outUnsupported)
        *outUnsupported = NO;

    uint32_t capEntries = kInitSlotCap;
    for (int attempt = 0; attempt < kListDevRetries; attempt++) {
        size_t bufBytes = sizeof(struct kmtl_list_devices_hdr) +
                          (size_t)capEntries * sizeof(struct kmtl_device_slot_info);
        if (bufBytes > KMTL_MAX_OUT_PAYLOAD)
            bufBytes = KMTL_MAX_OUT_PAYLOAD;
        uint8_t *buf = (uint8_t *)malloc(bufBytes);
        if (!buf)
            return NO;

        struct kmtl_uc_call call;
        struct kmtl_resp_hdr resp;
        memset(&call, 0, sizeof(call));
        memset(&resp, 0, sizeof(resp));
        call.req.magic   = KMTL_MAGIC;
        call.req.version = KMTL_PROTO_VERSION;
        call.req.opcode  = KMTL_OP_LIST_DEVICES;
        call.req.arg0    = 0;
        call.out_ptr     = (uint64_t)(uintptr_t)buf;
        call.out_cap     = (uint32_t)bufBytes;

        kern_return_t kr = KidoTransportRPC(controlConn, &call, &resp);
        if (kr != KERN_SUCCESS) {
            free(buf);
            if (kr == kIOReturnUnsupported && outUnsupported)
                *outUnsupported = YES;
            return NO;
        }
        if (resp.status == KMTL_ERR_UNSUPP) {
            free(buf);
            if (outUnsupported)
                *outUnsupported = YES;
            return NO;
        }
        if (resp.status != KMTL_OK || resp.extra_len < sizeof(struct kmtl_list_devices_hdr)) {
            free(buf);
            return NO;
        }

        struct kmtl_list_devices_hdr hdr;
        memcpy(&hdr, buf, sizeof(hdr));
        if (hdr.total_count > hdr.count &&
            hdr.total_count > capEntries &&
            bufBytes < KMTL_MAX_OUT_PAYLOAD) {
            capEntries = hdr.total_count;
            free(buf);
            continue;
        }

        uint32_t avail = (uint32_t)((resp.extra_len - sizeof(hdr)) / sizeof(struct kmtl_device_slot_info));
        uint32_t n = hdr.count < avail ? hdr.count : avail;
        struct kmtl_device_slot_info *slots = NULL;
        if (n > 0) {
            slots = (struct kmtl_device_slot_info *)malloc((size_t)n * sizeof(struct kmtl_device_slot_info));
            if (!slots) {
                free(buf);
                return NO;
            }
            memcpy(slots, buf + sizeof(hdr), (size_t)n * sizeof(struct kmtl_device_slot_info));
        }
        free(buf);
        *outSlots = slots;
        *outCount = n;
        if (outEpoch)
            *outEpoch = hdr.topology_epoch;
        return YES;
    }
    return NO;
}

static KidoMTLDevice *
KidoOpenLegacySingleDevice(void)
{
    if (sTestTransportOps != NULL)
        return nil;
    io_service_t service = KidoCopyVirtioMetalService();
    if (!service)
        return nil;
    uint64_t regID = 0;
    IORegistryEntryGetRegistryEntryID(service, &regID);

    io_connect_t conn = MACH_PORT_NULL;
    kern_return_t kr = IOServiceOpen(service, mach_task_self(), KMTL_UC_TYPE_DEFAULT, &conn);
    IOObjectRelease(service);
    if (kr != KERN_SUCCESS || conn == MACH_PORT_NULL)
        return nil;

    struct kmtl_uc_call call;
    struct kmtl_device_info info;
    struct kmtl_resp_hdr resp;
    memset(&call, 0, sizeof(call));
    memset(&info, 0, sizeof(info));
    memset(&resp, 0, sizeof(resp));
    call.req.magic   = KMTL_MAGIC;
    call.req.version = KMTL_PROTO_VERSION;
    call.req.opcode  = KMTL_OP_GET_DEVICE_INFO;
    call.out_ptr     = (uint64_t)(uintptr_t)&info;
    call.out_cap     = (uint32_t)sizeof(info);

    kr = KidoTransportRPC(conn, &call, &resp);
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.extra_len < sizeof(info)) {
        KidoCloseConnection(conn);
        return nil;
    }
    if (regID != 0 && info.registry_id == 0)
        info.registry_id = regID;
    KidoMTLDevice *dev = [[KidoMTLDevice alloc] initWithConnect:conn info:&info];
    if (!dev)
        KidoCloseConnection(conn);
    return dev;
}

static BOOL
KidoAppendRegistryEntryLocked(KidoRegistrySlotEntry entry)
{
    if (sRegistry.entryCount == sRegistry.entryCap) {
        size_t nc = sRegistry.entryCap ? (sRegistry.entryCap * 2) : kInitRegCap;
        KidoRegistrySlotEntry *na = (KidoRegistrySlotEntry *)realloc(
            sRegistry.entries, nc * sizeof(KidoRegistrySlotEntry));
        if (!na)
            return NO;
        sRegistry.entries = na;
        sRegistry.entryCap = nc;
    }
    sRegistry.entries[sRegistry.entryCount++] = entry;
    return YES;
}

static void
KidoAppendPendingEvent(KidoPendingDeviceEvent **events, size_t *count, size_t *cap,
                       KidoMTLDevice *dev, NSString *name)
{
    if (!dev || !name)
        return;
    if (*count == *cap) {
        size_t nc = *cap ? (*cap * 2) : kInitEventCap;
        KidoPendingDeviceEvent *na = (KidoPendingDeviceEvent *)realloc(
            *events, nc * sizeof(KidoPendingDeviceEvent));
        if (!na)
            return;
        *events = na;
        *cap = nc;
    }
    (*events)[*count].device = [dev retain];
    (*events)[*count].notifyName = name;
    (*count)++;
}

static void
KidoDispatchPendingEvents(KidoPendingDeviceEvent *events, size_t eventCount,
                          KidoDeviceObserver **obsCopy, size_t obsCount)
{
    for (size_t e = 0; e < eventCount; e++) {
        for (size_t o = 0; o < obsCount; o++) {
            KidoDeviceObserver *obs = obsCopy[o];
            if (obs && __atomic_load_n(&obs->_active, __ATOMIC_ACQUIRE) && obs->_handler) {
                obs->_handler(events[e].device, events[e].notifyName);
            }
        }
        [events[e].device release];
    }
    for (size_t o = 0; o < obsCount; o++)
        [obsCopy[o] release];
    free(obsCopy);
    free(events);
}

/*
 * Synchronizes the local KidoMTLDevice registry against the host topology via KMTL_OP_LIST_DEVICES,
 * computes (slot_id, generation) additions, removal requests, and removals, and returns a +1 retained
 * NSArray of currently live devices. Dispatches observer callbacks outside sRegistry.lock.
 */
static NSArray *
KidoRegistrySync(BOOL fireNotifications)
{
    KidoPendingDeviceEvent *events = NULL;
    size_t eventCount = 0;
    size_t eventCap = 0;
    KidoDeviceObserver **obsCopy = NULL;
    size_t obsCount = 0;
    NSMutableArray *snapshot = [[NSMutableArray alloc] init];

    pthread_mutex_lock(&sRegistry.lock);

    if (sRegistry.controlConn == MACH_PORT_NULL)
        sRegistry.controlConn = KidoOpenControlConnection();

    struct kmtl_device_slot_info *remoteSlots = NULL;
    uint32_t remoteCount = 0;
    uint64_t remoteEpoch = sRegistry.lastEpoch;
    BOOL listUnsupported = NO;
    BOOL fetched = NO;

    if (sRegistry.controlConn != MACH_PORT_NULL) {
        fetched = KidoFetchDeviceSlots(sRegistry.controlConn, &remoteSlots,
                                       &remoteCount, &remoteEpoch, &listUnsupported);
        if (!fetched && !listUnsupported) {
            /* Retry once with a fresh control connection if the previous handle became stale. */
            KidoCloseConnection(sRegistry.controlConn);
            sRegistry.controlConn = KidoOpenControlConnection();
            if (sRegistry.controlConn != MACH_PORT_NULL) {
                fetched = KidoFetchDeviceSlots(sRegistry.controlConn, &remoteSlots,
                                               &remoteCount, &remoteEpoch, &listUnsupported);
            }
        }
    }

    if (!fetched) {
        if (listUnsupported || sRegistry.controlConn == MACH_PORT_NULL) {
            /* Legacy single-GPU v1 fallback when KMTL_OP_LIST_DEVICES is unavailable. */
            if (sRegistry.entryCount == 0) {
                KidoMTLDevice *legacy = KidoOpenLegacySingleDevice();
                if (legacy) {
                    KidoRegistrySlotEntry e = { 0, 1, KMTL_SLOT_STATE_ONLINE, legacy };
                    if (KidoAppendRegistryEntryLocked(e)) {
                        if (fireNotifications) {
                            KidoAppendPendingEvent(&events, &eventCount, &eventCap,
                                                   legacy, MTLDeviceWasAddedNotification);
                        }
                    } else {
                        [legacy release];
                    }
                }
            }
            for (size_t i = 0; i < sRegistry.entryCount; i++)
                [snapshot addObject:sRegistry.entries[i].device];
        }
        if (fireNotifications && eventCount > 0 && sRegistry.observerCount > 0) {
            obsCopy = (KidoDeviceObserver **)malloc(sRegistry.observerCount * sizeof(KidoDeviceObserver *));
            if (obsCopy) {
                for (size_t i = 0; i < sRegistry.observerCount; i++) {
                    if (sRegistry.observers[i]->_active)
                        obsCopy[obsCount++] = [sRegistry.observers[i] retain];
                }
            }
        }
        pthread_mutex_unlock(&sRegistry.lock);
        if (eventCount > 0)
            KidoDispatchPendingEvents(events, eventCount, obsCopy, obsCount);
        else {
            free(events);
            free(obsCopy);
        }
        return snapshot;
    }

    sRegistry.lastEpoch = remoteEpoch;

    /* 1. Detect removals and removal-requests against existing registry entries. */
    size_t writeIdx = 0;
    for (size_t i = 0; i < sRegistry.entryCount; i++) {
        KidoRegistrySlotEntry cur = sRegistry.entries[i];
        int matchIdx = -1;
        for (uint32_t r = 0; r < remoteCount; r++) {
            if (remoteSlots[r].slot_id == cur.slotId &&
                remoteSlots[r].generation == cur.generation &&
                (remoteSlots[r].state == KMTL_SLOT_STATE_ONLINE ||
                 remoteSlots[r].state == KMTL_SLOT_STATE_REMOVAL_REQUESTED)) {
                matchIdx = (int)r;
                break;
            }
        }
        if (matchIdx < 0) {
            [cur.device kidoMarkRemoved];
            if (fireNotifications) {
                KidoAppendPendingEvent(&events, &eventCount, &eventCap,
                                       cur.device, MTLDeviceWasRemovedNotification);
            }
            [cur.device release];
        } else {
            uint32_t newState = remoteSlots[matchIdx].state;
            if (cur.state == KMTL_SLOT_STATE_ONLINE &&
                newState == KMTL_SLOT_STATE_REMOVAL_REQUESTED) {
                [cur.device kidoMarkRemovalRequested];
                if (fireNotifications) {
                    KidoAppendPendingEvent(&events, &eventCount, &eventCap,
                                           cur.device, MTLDeviceRemovalRequestedNotification);
                }
            }
            cur.state = newState;
            sRegistry.entries[writeIdx++] = cur;
        }
    }
    sRegistry.entryCount = writeIdx;

    /* 2. Open and register newly attached (slot_id, generation) devices. */
    for (uint32_t r = 0; r < remoteCount; r++) {
        const struct kmtl_device_slot_info *si = &remoteSlots[r];
        if (si->state != KMTL_SLOT_STATE_ONLINE &&
            si->state != KMTL_SLOT_STATE_REMOVAL_REQUESTED)
            continue;
        BOOL exists = NO;
        for (size_t i = 0; i < sRegistry.entryCount; i++) {
            if (sRegistry.entries[i].slotId == si->slot_id &&
                sRegistry.entries[i].generation == si->generation) {
                exists = YES;
                break;
            }
        }
        if (exists)
            continue;

        uint32_t openedSlot = si->slot_id;
        uint32_t openedGen = si->generation;
        io_connect_t slotConn = KidoOpenSlotConnection(si->slot_id, si->generation,
                                                       &openedSlot, &openedGen);
        if (slotConn == MACH_PORT_NULL)
            continue;
        KidoMTLDevice *dev = [[KidoMTLDevice alloc] initWithConnect:slotConn slotInfo:si];
        if (!dev) {
            KidoCloseConnection(slotConn);
            continue;
        }
        if (si->state == KMTL_SLOT_STATE_REMOVAL_REQUESTED)
            [dev kidoMarkRemovalRequested];
        KidoRegistrySlotEntry ne = { si->slot_id, si->generation, si->state, dev };
        if (!KidoAppendRegistryEntryLocked(ne)) {
            [dev release];
            continue;
        }
        if (fireNotifications) {
            KidoAppendPendingEvent(&events, &eventCount, &eventCap,
                                   dev, MTLDeviceWasAddedNotification);
        }
    }

    free(remoteSlots);

    /* 3. Build returned snapshot ordered by slot_id ascending. */
    for (size_t i = 0; i < sRegistry.entryCount; i++) {
        [snapshot addObject:sRegistry.entries[i].device];
    }

    if (fireNotifications && eventCount > 0 && sRegistry.observerCount > 0) {
        obsCopy = (KidoDeviceObserver **)malloc(sRegistry.observerCount * sizeof(KidoDeviceObserver *));
        if (obsCopy) {
            for (size_t i = 0; i < sRegistry.observerCount; i++) {
                if (sRegistry.observers[i]->_active)
                    obsCopy[obsCount++] = [sRegistry.observers[i] retain];
            }
        }
    }

    pthread_mutex_unlock(&sRegistry.lock);

    if (eventCount > 0) {
        KidoDispatchPendingEvents(events, eventCount, obsCopy, obsCount);
    } else {
        free(events);
        free(obsCopy);
    }
    return snapshot;
}

static void *
KidoTopologyWatcherMain(void *arg)
{
    (void)arg;
    for (;;) {
        @autoreleasepool {
            pthread_mutex_lock(&sRegistry.lock);
            if (sRegistry.watcherStop || sRegistry.observerCount == 0) {
                sRegistry.watcherRunning = NO;
                pthread_mutex_unlock(&sRegistry.lock);
                return NULL;
            }
            if (sRegistry.controlConn == MACH_PORT_NULL)
                sRegistry.controlConn = KidoOpenControlConnection();
            io_connect_t conn = sRegistry.controlConn;
            uint64_t lastEpoch = sRegistry.lastEpoch;
            pthread_mutex_unlock(&sRegistry.lock);

            if (conn == MACH_PORT_NULL) {
                struct timespec ts = { 0, kWatchRetryNs };
                nanosleep(&ts, NULL);
                continue;
            }

            uint64_t newEpoch = lastEpoch;
            uint32_t activeCount = 0;
            kern_return_t kr = KidoTransportWaitTopology(conn, lastEpoch, kWatchTimeoutMs,
                                                         &newEpoch, &activeCount);
            if (kr == KERN_SUCCESS || newEpoch > lastEpoch) {
                NSArray *snap = KidoRegistrySync(YES);
                [snap release];
            } else if (kr == kIOReturnAborted) {
                continue;
            } else if (kr != kIOReturnTimeout) {
                struct timespec ts = { 0, kWatchRetryNs };
                nanosleep(&ts, NULL);
            }
        }
    }
}

void
KidoMetalSetTransportOpsForTesting(const KidoMetalTransportOps *ops)
{
    sTestTransportOps = ops;
}

void
KidoMetalResetRegistryForTesting(void)
{
    pthread_t joinThr;
    BOOL needJoin = NO;
    pthread_mutex_lock(&sRegistry.lock);
    sRegistry.watcherStop = YES;
    if (sRegistry.watcherRunning) {
        joinThr = sRegistry.watcherThread;
        needJoin = YES;
    }
    pthread_mutex_unlock(&sRegistry.lock);

    if (needJoin)
        pthread_join(joinThr, NULL);

    pthread_mutex_lock(&sRegistry.lock);
    for (size_t i = 0; i < sRegistry.entryCount; i++)
        [sRegistry.entries[i].device release];
    free(sRegistry.entries);
    sRegistry.entries = NULL;
    sRegistry.entryCount = 0;
    sRegistry.entryCap = 0;

    for (size_t i = 0; i < sRegistry.observerCount; i++) {
        __atomic_store_n(&sRegistry.observers[i]->_active, NO, __ATOMIC_RELEASE);
        [sRegistry.observers[i] release];
    }
    free(sRegistry.observers);
    sRegistry.observers = NULL;
    sRegistry.observerCount = 0;
    sRegistry.observerCap = 0;

    if (sRegistry.controlConn != MACH_PORT_NULL) {
        KidoCloseConnection(sRegistry.controlConn);
        sRegistry.controlConn = MACH_PORT_NULL;
    }
    sRegistry.lastEpoch = 0;
    sRegistry.watcherRunning = NO;
    sRegistry.watcherStop = NO;
    pthread_mutex_unlock(&sRegistry.lock);
}

id
MTLCreateSystemDefaultDevice(void)
{
    NSArray *all = KidoRegistrySync(NO);
    id first = ([all count] > 0) ? [[all objectAtIndex:0] retain] : nil;
    [all release];
    return first;
}

NSArray *
MTLCopyAllDevices(void)
{
    return KidoRegistrySync(NO);
}

NSArray *
MTLCopyAllDevicesWithObserver(id *observer, MTLDeviceNotificationHandler handler)
{
    NSArray *initial = KidoRegistrySync(NO);
    KidoDeviceObserver *obs = [[KidoDeviceObserver alloc] init];
    obs->_handler = handler ? Block_copy(handler) : NULL;
    obs->_active = YES;

    pthread_mutex_lock(&sRegistry.lock);
    if (sRegistry.observerCount == sRegistry.observerCap) {
        size_t nc = sRegistry.observerCap ? (sRegistry.observerCap * 2) : kInitObsCap;
        KidoDeviceObserver **na = (KidoDeviceObserver **)realloc(
            sRegistry.observers, nc * sizeof(KidoDeviceObserver *));
        if (na) {
            sRegistry.observers = na;
            sRegistry.observerCap = nc;
        }
    }
    if (sRegistry.observerCount < sRegistry.observerCap) {
        sRegistry.observers[sRegistry.observerCount++] = [obs retain];
        if (!sRegistry.watcherRunning) {
            sRegistry.watcherStop = NO;
            if (pthread_create(&sRegistry.watcherThread, NULL, KidoTopologyWatcherMain, NULL) == 0) {
                sRegistry.watcherRunning = YES;
            }
        }
    }
    pthread_mutex_unlock(&sRegistry.lock);

    if (observer)
        *observer = [obs autorelease];
    else
        [obs release];
    return initial;
}

void
MTLRemoveDeviceObserver(id observer)
{
    if (!observer || ![observer isKindOfClass:[KidoDeviceObserver class]])
        return;
    KidoDeviceObserver *obs = (KidoDeviceObserver *)observer;
    __atomic_store_n(&obs->_active, NO, __ATOMIC_RELEASE);

    pthread_t joinThr;
    BOOL needJoin = NO;
    KidoDeviceObserver *toRelease = nil;

    pthread_mutex_lock(&sRegistry.lock);
    for (size_t i = 0; i < sRegistry.observerCount; i++) {
        if (sRegistry.observers[i] == obs) {
            toRelease = sRegistry.observers[i];
            sRegistry.observerCount--;
            if (i < sRegistry.observerCount) {
                memmove(&sRegistry.observers[i], &sRegistry.observers[i + 1],
                        (sRegistry.observerCount - i) * sizeof(KidoDeviceObserver *));
            }
            break;
        }
    }
    if (sRegistry.observerCount == 0 && sRegistry.watcherRunning) {
        sRegistry.watcherStop = YES;
        joinThr = sRegistry.watcherThread;
        needJoin = YES;
    }
    pthread_mutex_unlock(&sRegistry.lock);

    if (needJoin)
        pthread_join(joinThr, NULL);
    [toRelease release];
}

/* --- KidoMTLHeap --- */

@implementation KidoMTLHeap

- (instancetype)initWithDevice:(KidoMTLDevice *)device descriptor:(MTLHeapDescriptor *)descriptor
{
    self = [super init];
    if (self) {
        _device = [device retain];
        NSUInteger pageAlign = KidoHostPageSize([_device deviceInfo]);
        NSUInteger reqSize = descriptor.size;
        if (reqSize > NSUIntegerMax - (pageAlign - 1))
            _size = reqSize;
        else
            _size = (reqSize + pageAlign - 1) & ~(pageAlign - 1);
        _usedSize = 0;
        _storageMode = descriptor.storageMode;
        _cpuCacheMode = descriptor.cpuCacheMode;
        _hazardTrackingMode = descriptor.hazardTrackingMode;
        _resourceOptions = descriptor.resourceOptions;
        if ([_device hasUnifiedMemory] && _storageMode == MTLStorageModeManaged) {
            _storageMode = MTLStorageModeShared;
            _resourceOptions = (_resourceOptions & ~MTLResourceStorageModeMask) | MTLResourceStorageModeShared;
        }
        _type = descriptor.type;
        _purgeableState = MTLPurgeableStateNonVolatile;
        pthread_mutex_init(&_lock, NULL);
    }
    return self;
}

- (void)dealloc
{
    pthread_mutex_destroy(&_lock);
    [_label release];
    [_device release];
    [super dealloc];
}

- (void)kidoReleaseBytes:(NSUInteger)bytes
{
    if (bytes == 0)
        return;
    pthread_mutex_lock(&_lock);
    _usedSize = (_usedSize >= bytes) ? (_usedSize - bytes) : 0;
    pthread_mutex_unlock(&_lock);
}

- (id)device { return _device; }

- (NSString *)label
{
    pthread_mutex_lock(&_lock);
    NSString *copy = [_label copy];
    pthread_mutex_unlock(&_lock);
    return [copy autorelease];
}

- (void)setLabel:(NSString *)label
{
    NSString *copy = [label copy];
    pthread_mutex_lock(&_lock);
    NSString *old = _label;
    _label = copy;
    pthread_mutex_unlock(&_lock);
    [old release];
}

- (NSUInteger)size { return _size; }
- (NSUInteger)currentAllocatedSize { return _size; }
- (NSUInteger)allocatedSize { return _size; }

- (NSUInteger)usedSize
{
    pthread_mutex_lock(&_lock);
    NSUInteger used = _usedSize;
    pthread_mutex_unlock(&_lock);
    return used;
}

- (MTLStorageMode)storageMode { return _storageMode; }
- (MTLCPUCacheMode)cpuCacheMode { return _cpuCacheMode; }
- (MTLHazardTrackingMode)hazardTrackingMode { return _hazardTrackingMode; }
- (MTLResourceOptions)resourceOptions { return _resourceOptions; }
- (MTLHeapType)type { return _type; }

- (MTLPurgeableState)setPurgeableState:(MTLPurgeableState)state
{
    pthread_mutex_lock(&_lock);
    MTLPurgeableState prev = _purgeableState;
    if (state != MTLPurgeableStateKeepCurrent)
        _purgeableState = state;
    pthread_mutex_unlock(&_lock);
    return prev;
}

- (NSUInteger)maxAvailableSizeWithAlignment:(NSUInteger)alignment
{
    pthread_mutex_lock(&_lock);
    NSUInteger rem = (_size > _usedSize) ? (_size - _usedSize) : 0;
    pthread_mutex_unlock(&_lock);
    NSUInteger pageAlign = KidoHostPageSize([_device deviceInfo]);
    NSUInteger effAlign = alignment > pageAlign ? alignment : pageAlign;
    if (effAlign > 1)
        rem = (rem / effAlign) * effAlign;
    return rem;
}

- (id)kidoNewBufferWithLength:(NSUInteger)length options:(MTLResourceOptions)options offset:(NSUInteger)offset checkOffset:(BOOL)checkOffset
{
    if (length == 0)
        return nil;
    if (checkOffset && (offset > _size || length > _size - offset))
        return nil;

    NSUInteger pageAlign = KidoHostPageSize([_device deviceInfo]);
    if (length > NSUIntegerMax - (pageAlign - 1))
        return nil;
    NSUInteger charge = (length + pageAlign - 1) & ~(pageAlign - 1);

    pthread_mutex_lock(&_lock);
    if (charge > _size || _usedSize > _size - charge) {
        pthread_mutex_unlock(&_lock);
        return nil;
    }
    _usedSize += charge;
    pthread_mutex_unlock(&_lock);

    MTLResourceOptions effectiveOptions = options;
    if ((effectiveOptions & MTLResourceHazardTrackingModeMask) == 0 &&
        _hazardTrackingMode != MTLHazardTrackingModeDefault) {
        effectiveOptions |= (((NSUInteger)_hazardTrackingMode << MTLResourceHazardTrackingModeShift) &
                             MTLResourceHazardTrackingModeMask);
    }

    KidoMTLBuffer *buf = [_device newBufferWithLength:length options:effectiveOptions];
    if (!buf) {
        [self kidoReleaseBytes:charge];
        return nil;
    }
    [buf kidoAttachHeap:self offset:offset charge:charge];
    return buf;
}

- (id)newBufferWithLength:(NSUInteger)length options:(MTLResourceOptions)options
{
    return [self kidoNewBufferWithLength:length options:options offset:0 checkOffset:NO];
}

- (id)newBufferWithLength:(NSUInteger)length options:(MTLResourceOptions)options offset:(NSUInteger)offset
{
    return [self kidoNewBufferWithLength:length options:options offset:offset checkOffset:YES];
}

- (id)newTextureWithDescriptor:(id)descriptor { (void)descriptor; return nil; }
- (id)newTextureWithDescriptor:(id)descriptor offset:(NSUInteger)offset { (void)descriptor; (void)offset; return nil; }
- (id)newAccelerationStructureWithSize:(NSUInteger)size { (void)size; return nil; }
- (id)newAccelerationStructureWithDescriptor:(id)descriptor { (void)descriptor; return nil; }
- (id)newAccelerationStructureWithSize:(NSUInteger)size offset:(NSUInteger)offset { (void)size; (void)offset; return nil; }
- (id)newAccelerationStructureWithDescriptor:(id)descriptor offset:(NSUInteger)offset { (void)descriptor; (void)offset; return nil; }

@end

/* --- KidoMTLBuffer --- */

@implementation KidoMTLBuffer

- (instancetype)initWithDevice:(KidoMTLDevice *)device
                        handle:(uint64_t)handle
                     shmOffset:(uint64_t)shmOffset
                    alignedLen:(uint64_t)alignedLen
                        length:(NSUInteger)length
                    mappedAddr:(mach_vm_address_t)mappedAddr
                    mappedSize:(mach_vm_size_t)mappedSize
                       options:(MTLResourceOptions)options
{
    self = [super init];
    if (self) {
        _device = [device retain];
        _handle = handle;
        _shmOffset = shmOffset;
        _alignedLen = alignedLen;
        _length = length;
        _mappedAddr = mappedAddr;
        _mappedSize = mappedSize;
        _options = options;
        _gpuAddress = [_device kidoRegisterBuffer:self
                                        shmOffset:shmOffset
                                           length:length
                                       alignedLen:alignedLen];
        [_device adjustAllocatedSize:(int64_t)alignedLen];
    }
    return self;
}

- (void)kidoAttachHeap:(KidoMTLHeap *)heap offset:(NSUInteger)offset charge:(NSUInteger)charge
{
    if (_heap != heap) {
        [_heap release];
        _heap = [heap retain];
    }
    _heapOffset = offset;
    _heapCharge = charge;
}

- (void)setNoCopyPointer:(void *)ptr length:(NSUInteger)len inPlace:(BOOL)inPlace writable:(BOOL)writable deallocator:(void (^)(void *, NSUInteger))deallocator
{
    _noCopyPtr = ptr;
    _noCopyLen = len;
    _noCopyInPlace = inPlace;
    _noCopyWritable = writable;
    if (_deallocator) {
        Block_release(_deallocator);
        _deallocator = NULL;
    }
    if (deallocator)
        _deallocator = Block_copy(deallocator);
}

- (BOOL)hasNoCopyPointer
{
    return !_noCopyInPlace && _noCopyWritable && _noCopyPtr != NULL && _noCopyLen > 0;
}

- (void)syncFromNoCopy
{
    if (_noCopyInPlace || !_noCopyWritable || !_noCopyPtr || !_mappedAddr || _noCopyLen == 0)
        return;
    NSUInteger n = _noCopyLen < _length ? _noCopyLen : _length;
    if (n > 0)
        memcpy((void *)(uintptr_t)_mappedAddr, _noCopyPtr, n);
}

- (void)syncToNoCopyOffset:(NSUInteger)offset length:(NSUInteger)len
{
    if (_noCopyInPlace || !_noCopyWritable || !_noCopyPtr || !_mappedAddr || len == 0 || offset >= _noCopyLen)
        return;
    NSUInteger n = len;
    if (n > _noCopyLen - offset)
        n = _noCopyLen - offset;
    if (offset + n > _length)
        n = (offset < _length) ? (_length - offset) : 0;
    if (n > 0)
        memcpy((uint8_t *)_noCopyPtr + offset, (const uint8_t *)(uintptr_t)_mappedAddr + offset, n);
}

- (void)dealloc
{
    if (_device && _gpuAddress != 0) {
        [_device kidoUnregisterBuffer:self];
        _gpuAddress = 0;
    }
    if (_device && _handle != 0) {
        if (_noCopyInPlace && _noCopyPtr != NULL && _noCopyLen > 0) {
            /*
             * Atomically replace the in-place SHM mapping at _noCopyPtr with fresh anonymous RAM
             * before tearing down the host SHM backing, preserving full contents if caller owns pointer.
             */
            mach_vm_address_t restoreTmp = 0;
            if (mach_vm_allocate(mach_task_self(), &restoreTmp, (mach_vm_size_t)_noCopyLen, VM_FLAGS_ANYWHERE) == KERN_SUCCESS) {
                if (_deallocator == NULL)
                    memcpy((void *)(uintptr_t)restoreTmp, _noCopyPtr, _noCopyLen);
                mach_vm_address_t targetAddr = (mach_vm_address_t)(uintptr_t)_noCopyPtr;
                vm_prot_t curProt = VM_PROT_NONE;
                vm_prot_t maxProt = VM_PROT_NONE;
                kern_return_t rkr = mach_vm_remap(mach_task_self(), &targetAddr, (mach_vm_size_t)_noCopyLen, 0,
                                                  VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE,
                                                  mach_task_self(), restoreTmp, FALSE,
                                                  &curProt, &maxProt, VM_INHERIT_DEFAULT);
                if (rkr != KERN_SUCCESS)
                    mach_vm_deallocate(mach_task_self(), (mach_vm_address_t)(uintptr_t)_noCopyPtr, (mach_vm_size_t)_noCopyLen);
                mach_vm_deallocate(mach_task_self(), restoreTmp, (mach_vm_size_t)_noCopyLen);
            } else {
                mach_vm_deallocate(mach_task_self(), (mach_vm_address_t)(uintptr_t)_noCopyPtr, (mach_vm_size_t)_noCopyLen);
            }
            _noCopyInPlace = NO;
        }
        if (_mappedAddr != 0 && _shmOffset != KMTL_SHM_OFFSET_NONE) {
            [_device unmapBufferHandle:_handle];
            _mappedAddr = 0;
        }
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_DESTROY_BUFFER;
        req.handle = _handle;
        [_device rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        [_device adjustAllocatedSize:-(int64_t)_alignedLen];
        _handle = 0;
    }
    if (_deallocator) {
        _deallocator(_noCopyPtr, _noCopyLen);
        Block_release(_deallocator);
        _deallocator = NULL;
    }
    if (_heap) {
        [_heap kidoReleaseBytes:_heapCharge];
        [_heap release];
        _heap = nil;
        _heapCharge = 0;
    }
    [_label release];
    [_device release];
    [super dealloc];
}

- (uint64_t)kidoHandle { return _handle; }
- (void *)contents
{
    if (_shmOffset == KMTL_SHM_OFFSET_NONE)
        return NULL;
    return _noCopyPtr ? _noCopyPtr : (void *)(uintptr_t)_mappedAddr;
}
- (NSUInteger)length { return _length; }
- (NSUInteger)allocatedSize { return (NSUInteger)_alignedLen; }
- (MTLGPUAddress)gpuAddress
{
    if (_gpuAddress != 0)
        return _gpuAddress;
    if (_shmOffset == KMTL_SHM_OFFSET_NONE)
        return (MTLGPUAddress)(KMTL_PRIV_GPU_BASE + (_handle << KMTL_PRIV_GPU_SHIFT));
    return (MTLGPUAddress)(KMTL_SHM_GPU_BASE + _shmOffset);
}
- (id)device { return _device; }
- (id)heap { return _heap; }
- (NSUInteger)heapOffset { return _heapOffset; }
- (id)remoteStorageBuffer { return nil; }
- (NSInteger)sparseBufferTier { return 0; }
- (MTLResourceOptions)resourceOptions { return _options; }

- (MTLStorageMode)storageMode
{
    return (MTLStorageMode)((_options & MTLResourceStorageModeMask) >> MTLResourceStorageModeShift);
}

- (MTLCPUCacheMode)cpuCacheMode
{
    return (MTLCPUCacheMode)((_options & MTLResourceCPUCacheModeMask) >> MTLResourceCPUCacheModeShift);
}

- (MTLHazardTrackingMode)hazardTrackingMode
{
    MTLHazardTrackingMode m = (MTLHazardTrackingMode)((_options & MTLResourceHazardTrackingModeMask) >> MTLResourceHazardTrackingModeShift);
    return (m == MTLHazardTrackingModeDefault) ? MTLHazardTrackingModeTracked : m;
}

- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label
{
    if (_label != label) {
        [_label release];
        _label = [label copy];
    }
}

- (void)didModifyRange:(NSRange)range { (void)range; }
- (MTLPurgeableState)setPurgeableState:(MTLPurgeableState)state { (void)state; return MTLPurgeableStateNonVolatile; }
- (void)makeAliasable {}
- (BOOL)isAliasable { return NO; }
- (void)addDebugMarker:(NSString *)marker range:(NSRange)range { (void)marker; (void)range; }
- (void)removeAllDebugMarkers {}

@end

/* --- KidoMTLFunction --- */

@implementation KidoMTLFunction

- (instancetype)initWithDevice:(KidoMTLDevice *)device handle:(uint64_t)handle name:(NSString *)name functionType:(MTLFunctionType)functionType
{
    self = [super init];
    if (self) {
        _device = [device retain];
        _handle = handle;
        _name = [name copy];
        _functionType = functionType ? functionType : MTLFunctionTypeKernel;
        _options = MTLFunctionOptionNone;
    }
    return self;
}

- (instancetype)initWithDevice:(KidoMTLDevice *)device handle:(uint64_t)handle name:(NSString *)name
{
    return [self initWithDevice:device handle:handle name:name functionType:MTLFunctionTypeKernel];
}

- (void)dealloc
{
    if (_device && _handle != 0) {
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_DESTROY_FUNCTION;
        req.handle = _handle;
        [_device rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        _handle = 0;
    }
    [_name release];
    [_label release];
    [_device release];
    [super dealloc];
}

- (uint64_t)kidoHandle { return _handle; }
- (id)device { return _device; }
- (NSString *)name { return _name; }
- (MTLFunctionType)functionType { return _functionType; }
- (MTLFunctionOptions)options { return _options; }
- (NSUInteger)patchType { return 0; }
- (NSInteger)patchControlPointCount { return -1; }
- (NSArray *)vertexAttributes { return nil; }
- (NSArray *)stageInputAttributes { return nil; }
- (NSDictionary *)functionConstantsDictionary { return [NSDictionary dictionary]; }

- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label
{
    if (_label != label) {
        [_label release];
        _label = [label copy];
    }
}

@end

/* --- KidoMTLLibrary --- */

@implementation KidoMTLLibrary

- (instancetype)initWithDevice:(KidoMTLDevice *)device handle:(uint64_t)handle functionNames:(NSArray *)functionNames
{
    self = [super init];
    if (self) {
        _device = [device retain];
        _handle = handle;
        _type = MTLLibraryTypeExecutable;
        _functionNames = functionNames ? [functionNames copy] : [[NSArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
    if (_device && _handle != 0) {
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_DESTROY_LIBRARY;
        req.handle = _handle;
        [_device rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        _handle = 0;
    }
    [_functionNames release];
    [_label release];
    [_installName release];
    [_device release];
    [super dealloc];
}

- (uint64_t)kidoHandle { return _handle; }
- (id)device { return _device; }
- (MTLLibraryType)type { return _type; }
- (NSString *)installName { return _installName; }
- (NSArray *)functionNames { return _functionNames ?: [NSArray array]; }

- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label
{
    if (_label != label) {
        [_label release];
        _label = [label copy];
    }
}

- (id)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)constantValues error:(NSError **)error
{
    if (!name || [name length] == 0) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorFunctionNotFound, NULL, 0, @"empty function name");
        return nil;
    }

    const char *nameUtf8 = [name UTF8String];
    if (!nameUtf8) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"invalid function name");
        return nil;
    }
    size_t nameLen = strlen(nameUtf8);
    if (nameLen == 0 || nameLen > kMaxFnNameLen) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"invalid function name length");
        return nil;
    }
    uint32_t numConsts = constantValues ? [constantValues kidoConstantCount] : 0;
    const KidoFuncConstEntry *consts = constantValues ? [constantValues kidoConstantEntries] : NULL;
    if (numConsts > kMaxFnConsts) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"too many function constants");
        return nil;
    }

    /* Wire layout: kmtl_function_req (16B) + name bytes + pad to 8B + (kmtl_func_const (16B) + val padded to 8B)* */
    size_t pos = KidoAlign8(sizeof(struct kmtl_function_req) + nameLen);
    size_t totalLen = pos;
    for (uint32_t i = 0; i < numConsts; i++) {
        size_t paddedVal = KidoAlign8((size_t)consts[i].valueLen);
        size_t entryBytes = sizeof(struct kmtl_func_const) + paddedVal;
        if (entryBytes > KMTL_MAX_IN_PAYLOAD || totalLen > KMTL_MAX_IN_PAYLOAD - entryBytes) {
            if (error)
                *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"function request exceeds limit");
            return nil;
        }
        totalLen += entryBytes;
    }

    uint8_t *payload = (uint8_t *)calloc(1, totalLen);
    if (!payload) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"out of memory");
        return nil;
    }

    struct kmtl_function_req fr;
    memset(&fr, 0, sizeof(fr));
    fr.name_len = (uint32_t)nameLen;
    fr.num_constants = numConsts;
    memcpy(payload, &fr, sizeof(fr));
    memcpy(payload + sizeof(fr), nameUtf8, nameLen);

    size_t cur = pos;
    for (uint32_t i = 0; i < numConsts; i++) {
        struct kmtl_func_const fc;
        memset(&fc, 0, sizeof(fc));
        fc.index     = consts[i].index;
        fc.data_type = consts[i].dataType;
        fc.value_len = consts[i].valueLen;
        memcpy(payload + cur, &fc, sizeof(fc));
        cur += sizeof(fc);
        memcpy(payload + cur, consts[i].value, consts[i].valueLen);
        cur += KidoAlign8((size_t)consts[i].valueLen);
    }

    char *errBuf = (char *)malloc(kErrorBufCap);
    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_FUNCTION;
    req.handle = _handle;

    kern_return_t kr = [_device rpc:&req
                              inBuf:payload
                              inLen:(uint32_t)totalLen
                               resp:&resp
                             outBuf:errBuf
                             outCap:errBuf ? kErrorBufCap : 0];
    free(payload);

    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0) {
        if (error) {
            NSInteger code = (resp.status == KMTL_ERR_NOENT) ? MTLLibraryErrorFunctionNotFound
                                                             : MTLLibraryErrorCompileFailure;
            *error = KidoMakeError(MTLLibraryErrorDomain, code, errBuf, resp.extra_len,
                                   @"failed to create Metal function");
        }
        free(errBuf);
        return nil;
    }

    if (error)
        *error = nil;
    free(errBuf);
    MTLFunctionType fnType = resp.arg0 ? (MTLFunctionType)resp.arg0 : MTLFunctionTypeKernel;
    id fn = [[KidoMTLFunction alloc] initWithDevice:_device handle:resp.handle name:name functionType:fnType];
    if (!fn) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_FUNCTION;
        dreq.handle = resp.handle;
        [_device rpc:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
    }
    return fn;
}

- (id)newFunctionWithName:(NSString *)functionName
{
    return [self newFunctionWithName:functionName constantValues:nil error:NULL];
}

- (void)newFunctionWithName:(NSString *)name
             constantValues:(MTLFunctionConstantValues *)constantValues
          completionHandler:(void (^)(id function, NSError *error))completionHandler
{
    if (!completionHandler)
        return;
    void (^copied)(id, NSError *) = Block_copy(completionHandler);
    [self retain];
    NSString *nameCopy = [name copy];
    MTLFunctionConstantValues *valsCopy = [constantValues copy];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            NSError *err = nil;
            id fn = [self newFunctionWithName:nameCopy constantValues:valsCopy error:&err];
            copied(fn, err);
            [fn release];
            [nameCopy release];
            [valsCopy release];
            [self release];
            Block_release(copied);
        }
    });
}

- (id)newFunctionWithDescriptor:(MTLFunctionDescriptor *)descriptor error:(NSError **)error
{
    if (!descriptor) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"nil descriptor");
        return nil;
    }
    return [self newFunctionWithName:descriptor.name constantValues:descriptor.constantValues error:error];
}

- (void)newFunctionWithDescriptor:(MTLFunctionDescriptor *)descriptor
                completionHandler:(void (^)(id function, NSError *error))completionHandler
{
    [self newFunctionWithName:descriptor.name constantValues:descriptor.constantValues completionHandler:completionHandler];
}

@end

/* --- KidoMTLComputePipelineState --- */

@implementation KidoMTLComputePipelineState

- (instancetype)initWithDevice:(KidoMTLDevice *)device
                        handle:(uint64_t)handle
                    maxThreads:(NSUInteger)maxThreads
                     execWidth:(NSUInteger)execWidth
                   staticTgMem:(NSUInteger)staticTgMem
                         label:(NSString *)label
{
    self = [super init];
    if (self) {
        _device = [device retain];
        _handle = handle;
        _maxTotalThreadsPerThreadgroup = maxThreads;
        _threadExecutionWidth = execWidth;
        _staticThreadgroupMemoryLength = staticTgMem;
        _label = [label copy];
    }
    return self;
}

- (void)dealloc
{
    if (_device && _handle != 0) {
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_DESTROY_PIPELINE;
        req.handle = _handle;
        [_device rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        _handle = 0;
    }
    [_label release];
    [_device release];
    [super dealloc];
}

- (uint64_t)kidoHandle { return _handle; }
- (id)device { return _device; }
- (NSString *)label { return _label; }
- (NSUInteger)maxTotalThreadsPerThreadgroup { return _maxTotalThreadsPerThreadgroup; }
- (NSUInteger)threadExecutionWidth { return _threadExecutionWidth; }
- (NSUInteger)staticThreadgroupMemoryLength { return _staticThreadgroupMemoryLength; }
- (NSUInteger)allocatedSize { return 0; }
- (BOOL)supportIndirectCommandBuffers { return NO; }
- (MTLResourceID)gpuResourceID { MTLResourceID r = { _handle }; return r; }
- (NSUInteger)imageblockMemoryLengthForDimensions:(MTLSize)dims { (void)dims; return 0; }
- (MTLComputePipelineReflection *)reflection { return nil; }
- (MTLSize)requiredThreadsPerThreadgroup { MTLSize s = { 0, 0, 0 }; return s; }

@end

/* --- Architecture Name Mapping --- */

static inline int
KidoASCIIToLower(unsigned char c)
{
    return (c >= 'A' && c <= 'Z') ? (int)(c - 'A' + 'a') : (int)c;
}

static inline BOOL
KidoASCIIIsAlnum(unsigned char c)
{
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
}

static BOOL
KidoASCIIContainsCI(const char *haystack, const char *needle)
{
    if (!haystack || !needle || !needle[0])
        return NO;
    size_t nLen = strlen(needle);
    for (const char *p = haystack; *p; p++) {
        size_t i = 0;
        while (i < nLen && p[i] != '\0' &&
               KidoASCIIToLower((unsigned char)p[i]) == KidoASCIIToLower((unsigned char)needle[i])) {
            i++;
        }
        if (i == nLen)
            return YES;
    }
    return NO;
}

static BOOL
KidoASCIIContainsWordCI(const char *haystack, const char *word)
{
    if (!haystack || !word || !word[0])
        return NO;
    size_t wLen = strlen(word);
    for (const char *p = haystack; *p; p++) {
        if (p > haystack && KidoASCIIIsAlnum((unsigned char)p[-1]))
            continue;
        size_t i = 0;
        while (i < wLen && p[i] != '\0' &&
               KidoASCIIToLower((unsigned char)p[i]) == KidoASCIIToLower((unsigned char)word[i])) {
            i++;
        }
        if (i == wLen && !KidoASCIIIsAlnum((unsigned char)p[wLen]))
            return YES;
    }
    return NO;
}

static BOOL
KidoIsTranslatedBackendName(const char *name)
{
    static const char *const kTranslatedMarkers[] = {
        "vulkan", "webgpu", "air2", "lavapipe", "llvmpipe",
        "swiftshader", "moltenvk", "honeykrisp", "kosmickrisp",
        "virtio", "virtual",
    };
    if (!name || !name[0])
        return NO;
    for (size_t i = 0; i < sizeof(kTranslatedMarkers) / sizeof(kTranslatedMarkers[0]); i++) {
        if (KidoASCIIContainsCI(name, kTranslatedMarkers[i]))
            return YES;
    }
    return NO;
}

static BOOL
KidoParseAppleMSeries(const char *name, unsigned int *outSeries, char *outTier)
{
    if (!name || !outSeries || !outTier)
        return NO;
    for (const char *p = name; *p; p++) {
        if (p > name && KidoASCIIIsAlnum((unsigned char)p[-1]))
            continue;
        if (KidoASCIIToLower((unsigned char)p[0]) != 'a' ||
            KidoASCIIToLower((unsigned char)p[1]) != 'p' ||
            KidoASCIIToLower((unsigned char)p[2]) != 'p' ||
            KidoASCIIToLower((unsigned char)p[3]) != 'l' ||
            KidoASCIIToLower((unsigned char)p[4]) != 'e') {
            continue;
        }
        const char *q = p + 5;
        if (*q != ' ' && *q != '\t')
            continue;
        while (*q == ' ' || *q == '\t')
            q++;
        if (KidoASCIIToLower((unsigned char)*q) != 'm')
            continue;
        q++;
        if (*q < '1' || *q > '9')
            continue;
        unsigned int series = (unsigned int)(*q - '0');
        q++;
        if (*q >= '0' && *q <= '9') {
            series = series * 10u + (unsigned int)(*q - '0');
            q++;
        }
        if (KidoASCIIIsAlnum((unsigned char)*q))
            continue;
        char tier = 'g';
        if (KidoASCIIContainsWordCI(q, "ultra"))
            tier = 'd';
        else if (KidoASCIIContainsWordCI(q, "max") || KidoASCIIContainsWordCI(q, "pro"))
            tier = 's';
        *outSeries = series;
        *outTier = tier;
        return YES;
    }
    return NO;
}

static BOOL
KidoIsAppleASeriesName(const char *name)
{
    if (!name)
        return NO;
    for (const char *p = name; *p; p++) {
        if (p > name && KidoASCIIIsAlnum((unsigned char)p[-1]))
            continue;
        if (KidoASCIIToLower((unsigned char)p[0]) != 'a' ||
            KidoASCIIToLower((unsigned char)p[1]) != 'p' ||
            KidoASCIIToLower((unsigned char)p[2]) != 'p' ||
            KidoASCIIToLower((unsigned char)p[3]) != 'l' ||
            KidoASCIIToLower((unsigned char)p[4]) != 'e') {
            continue;
        }
        const char *q = p + 5;
        if (*q != ' ' && *q != '\t')
            continue;
        while (*q == ' ' || *q == '\t')
            q++;
        if (KidoASCIIToLower((unsigned char)*q) == 'a' && q[1] >= '1' && q[1] <= '9')
            return YES;
    }
    return NO;
}

BOOL
KidoMTLDeviceIsTranslatedBackend(const struct kmtl_device_info *info)
{
    if (!info)
        return YES;
    char nameBuf[sizeof(info->name)];
    memcpy(nameBuf, info->name, sizeof(nameBuf));
    nameBuf[sizeof(nameBuf) - 1] = '\0';
    return KidoIsTranslatedBackendName(nameBuf);
}

NSString *
KidoMTLArchitectureNameForDeviceInfo(const struct kmtl_device_info *info)
{
    static const uint64_t kAppleFamilyMask =
        KMTL_FAM_APPLE1 | KMTL_FAM_APPLE2 | KMTL_FAM_APPLE3 |
        KMTL_FAM_APPLE4 | KMTL_FAM_APPLE5 | KMTL_FAM_APPLE6 |
        KMTL_FAM_APPLE7 | KMTL_FAM_APPLE8 | KMTL_FAM_APPLE9 |
        KMTL_FAM_APPLE10;

    if (!info || (info->gpu_family_mask & kAppleFamilyMask) == 0)
        return @"kido_vulkan_gpu";

    char nameBuf[sizeof(info->name)];
    memcpy(nameBuf, info->name, sizeof(nameBuf));
    nameBuf[sizeof(nameBuf) - 1] = '\0';

    if (KidoIsTranslatedBackendName(nameBuf))
        return @"kido_vulkan_gpu";

    unsigned int famGen = 13u;
    unsigned int maxGen = 13u;
    if (info->gpu_family_mask & KMTL_FAM_APPLE10) {
        famGen = 17u;
        maxGen = 18u;
    } else if (info->gpu_family_mask & KMTL_FAM_APPLE9) {
        famGen = 16u;
        maxGen = 16u;
    } else if (info->gpu_family_mask & KMTL_FAM_APPLE8) {
        famGen = 14u;
        maxGen = 14u;
    }

    /* Non-native backends without native metallib pass-through stay strictly on
     * mobile 'p' architecture names capped at g17p so tensor-op / NAX paths
     * are never enabled on translated shader pipelines. */
    if ((info->flags & KMTL_FEAT_NATIVE_METALLIB) == 0)
        return [NSString stringWithFormat:@"applegpu_g%up", famGen];

    unsigned int mSeries = 0u;
    char tier = 'g';
    if (KidoParseAppleMSeries(nameBuf, &mSeries, &tier)) {
        unsigned int gen = 12u + mSeries;
        if (gen < 13u)
            gen = 13u;
        if (gen > maxGen)
            gen = maxGen;
        return [NSString stringWithFormat:@"applegpu_g%u%c", gen, tier];
    }

    if (!KidoIsAppleASeriesName(nameBuf) && (info->gpu_family_mask & KMTL_FAM_MAC2) != 0)
        return [NSString stringWithFormat:@"applegpu_g%ug", famGen];

    return [NSString stringWithFormat:@"applegpu_g%up", famGen];
}

/* --- KidoMTLDevice --- */

@implementation KidoMTLDevice

- (instancetype)initWithConnect:(io_connect_t)connect slotInfo:(const struct kmtl_device_slot_info *)slotInfo
{
    self = [super init];
    if (self) {
        _connect = connect;
        _info = slotInfo->info;
        _slotId = slotInfo->slot_id;
        _slotGeneration = slotInfo->generation;
        _slotFlags = slotInfo->flags;
        _bar4Offset = slotInfo->bar4_offset;
        _bar4Size = slotInfo->bar4_size;
        _privateVramBytes = slotInfo->private_vram_bytes;
        _leaseMinNs = slotInfo->lease_min_ns;
        _info.name[sizeof(_info.name) - 1] = '\0';
        _name = [[NSString alloc] initWithUTF8String:_info.name[0] ? _info.name : "VirtioMetal GPU"];
        NSString *archName = KidoMTLArchitectureNameForDeviceInfo(&_info);
        _architecture = [[MTLArchitecture alloc] initWithName:archName];
        pthread_mutex_init(&_bufAddrLock, NULL);
        _nextGpuVA = KMTL_PRIV_GPU_BASE;
        [self kidoInitCompletionPage];
    }
    return self;
}

- (void)kidoInitCompletionPage
{
    if ((_info.flags & KMTL_FEAT_COMPLETION_PAGE) == 0 || _connect == MACH_PORT_NULL)
        return;
    mach_vm_address_t addr = 0;
    mach_vm_size_t size = 0;
    uint32_t slots = 0;
    if (sTestTransportOps) {
        if (!sTestTransportOps->mapCompletion)
            return;
        if (!sTestTransportOps->mapCompletion(sTestTransportOps->ctx, _connect, &addr, &size, &slots))
            return;
    } else {
        uint64_t outScalars[3] = { 0, 0, 0 };
        uint32_t outCount = 3;
        kern_return_t kr = IOConnectCallScalarMethod(_connect, KMTL_UC_SELECTOR_MAP_COMPLETION,
                                                     NULL, 0, outScalars, &outCount);
        if (kr != KERN_SUCCESS || outCount < 2 || outScalars[0] == 0 ||
            outScalars[1] < sizeof(struct kmtl_queue_completion))
            return;
        addr = (mach_vm_address_t)outScalars[0];
        size = (mach_vm_size_t)outScalars[1];
        uint32_t maxBySize = (uint32_t)(size / sizeof(struct kmtl_queue_completion));
        slots = (outCount >= 3 && outScalars[2] > 0 && outScalars[2] <= maxBySize)
            ? (uint32_t)outScalars[2]
            : maxBySize;
    }
    if (addr != 0 && size >= sizeof(struct kmtl_queue_completion) && slots > 0) {
        _completionSlots = (const struct kmtl_queue_completion *)(uintptr_t)addr;
        _completionMapSize = size;
        _completionSlotCount = slots;
    }
}

- (const struct kmtl_queue_completion *)kidoCompletionSlotAtIndex:(uint32_t)slotIndex
{
    if (!_completionSlots || slotIndex == 0 || slotIndex > _completionSlotCount)
        return NULL;
    return &_completionSlots[slotIndex - 1];
}

- (instancetype)initWithConnect:(io_connect_t)connect info:(const struct kmtl_device_info *)info
{
    struct kmtl_device_slot_info si;
    memset(&si, 0, sizeof(si));
    si.slot_id = 0;
    si.generation = 1;
    si.state = KMTL_SLOT_STATE_ONLINE;
    si.bar4_size = info->shm_aperture_bytes;
    si.private_vram_bytes = info->recommended_max_working_set_size;
    si.info = *info;
    return [self initWithConnect:connect slotInfo:&si];
}

- (void)dealloc
{
    pthread_mutex_lock(&_bufAddrLock);
    free(_bufRanges);
    _bufRanges = NULL;
    _bufRangeCount = 0;
    _bufRangeCap = 0;
    pthread_mutex_unlock(&_bufAddrLock);
    pthread_mutex_destroy(&_bufAddrLock);
    if (_connect != MACH_PORT_NULL) {
        KidoCloseConnection(_connect);
        _connect = MACH_PORT_NULL;
    }
    [_name release];
    [_architecture release];
    [super dealloc];
}

- (io_connect_t)ioConnect { return _connect; }
- (const struct kmtl_device_info *)deviceInfo { return &_info; }
- (uint32_t)kidoSlotId { return _slotId; }
- (uint32_t)kidoSlotGeneration { return _slotGeneration; }
- (void)kidoMarkRemovalRequested { __atomic_store_n(&_removalRequested, 1, __ATOMIC_RELEASE); }
- (void)kidoMarkRemoved { __atomic_store_n(&_removed, 1, __ATOMIC_RELEASE); }
- (BOOL)kidoIsRemoved { return __atomic_load_n(&_removed, __ATOMIC_ACQUIRE) != 0; }

- (void)adjustAllocatedSize:(int64_t)delta
{
    if (delta >= 0) {
        __atomic_add_fetch(&_currentAllocatedSize, (uint64_t)delta, __ATOMIC_RELAXED);
    } else {
        uint64_t sub = (uint64_t)(-delta);
        uint64_t cur = __atomic_load_n(&_currentAllocatedSize, __ATOMIC_RELAXED);
        while (cur > 0) {
            uint64_t next = cur > sub ? (cur - sub) : 0;
            if (__atomic_compare_exchange_n(&_currentAllocatedSize, &cur, next, 0,
                                            __ATOMIC_RELAXED, __ATOMIC_RELAXED))
                break;
        }
    }
}

- (kern_return_t)rpc:(struct kmtl_req_hdr *)req
               inBuf:(const void *)inBuf
               inLen:(uint32_t)inLen
                resp:(struct kmtl_resp_hdr *)resp
              outBuf:(void *)outBuf
              outCap:(uint32_t)outCap
{
    struct kmtl_uc_call call;
    memset(&call, 0, sizeof(call));
    call.req = *req;
    call.req.magic   = KMTL_MAGIC;
    call.req.version = KMTL_PROTO_VERSION;
    call.in_ptr      = (uint64_t)(uintptr_t)inBuf;
    call.in_len      = inLen;
    call.out_ptr     = (uint64_t)(uintptr_t)outBuf;
    call.out_cap     = outCap;

    memset(resp, 0, sizeof(*resp));
    kern_return_t kr = KidoTransportRPC(_connect, &call, resp);
    if (kr != KERN_SUCCESS)
        return kr;
    if (resp->status == KMTL_ERR_DEV_REMOVED)
        [self kidoMarkRemoved];
    uint32_t maxOut = outBuf ? outCap : 0;
    if (resp->extra_len > maxOut)
        resp->extra_len = maxOut;
    return KERN_SUCCESS;
}

- (BOOL)mapBufferHandle:(uint64_t)handle outAddr:(mach_vm_address_t *)outAddr outSize:(mach_vm_size_t *)outSize
{
    if (!outAddr || !outSize || handle == 0)
        return NO;
    if (sTestTransportOps && sTestTransportOps->mapBuffer) {
        return sTestTransportOps->mapBuffer(sTestTransportOps->ctx, _connect, handle, outAddr, outSize);
    }
    uint64_t inScalar = handle;
    uint64_t outScalars[2] = { 0, 0 };
    uint32_t outCount = 2;
    kern_return_t kr = IOConnectCallScalarMethod(_connect, KMTL_UC_SELECTOR_MAP_BUFFER,
                                                 &inScalar, 1,
                                                 outScalars, &outCount);
    if (kr != KERN_SUCCESS || outCount < 2 || outScalars[0] == 0 || outScalars[1] == 0)
        return NO;
    *outAddr = (mach_vm_address_t)outScalars[0];
    *outSize = (mach_vm_size_t)outScalars[1];
    return YES;
}

- (void)unmapBufferHandle:(uint64_t)handle
{
    if (handle == 0)
        return;
    if (sTestTransportOps && sTestTransportOps->unmapBuffer) {
        sTestTransportOps->unmapBuffer(sTestTransportOps->ctx, _connect, handle);
        return;
    }
    uint64_t inScalar = handle;
    IOConnectCallScalarMethod(_connect, KMTL_UC_SELECTOR_UNMAP_BUFFER,
                              &inScalar, 1, NULL, NULL);
}

/* --- Device Info & Capabilities --- */

- (NSString *)name { return _name; }
- (uint64_t)registryID { return _info.registry_id; }
- (MTLArchitecture *)architecture { return _architecture; }
- (BOOL)hasUnifiedMemory { return (_info.flags & KMTL_FEAT_UNIFIED_MEMORY) != 0; }
- (BOOL)supportsBFloat16 { return (_info.flags & KMTL_FEAT_BFLOAT16) != 0; }
- (BOOL)kidoSupportsGraphics { return (_info.flags & KMTL_FEAT_GRAPHICS) != 0; }
- (BOOL)kidoSupportsMetal4
{
    if ((_info.flags & KMTL_FEAT_GRAPHICS) == 0)
        return NO;
    return (_info.gpu_family_mask & (KMTL_FAM_METAL3 | KMTL_FAM_METAL4)) != 0;
}
- (BOOL)kidoSupportsDisplay { return (_info.flags & KMTL_FEAT_DISPLAY) != 0; }
- (BOOL)kidoSupportsIOSurface { return (_info.flags & KMTL_FEAT_IOSURFACE) != 0; }
- (BOOL)kidoSupportsInput { return (_info.flags & KMTL_FEAT_INPUT) != 0; }

/* --- Thread-Safe GPU Virtual Address Range Registry (for Metal 4 MTLGPUAddress) --- */

static size_t
KidoLowerBoundRange(const KidoMTLBufferRangeEntry *entries, size_t count, uint64_t addr)
{
    size_t lo = 0;
    size_t hi = count;
    while (lo < hi) {
        size_t mid = lo + ((hi - lo) >> 1);
        if (entries[mid].baseAddr < addr)
            lo = mid + 1;
        else
            hi = mid;
    }
    return lo;
}

static BOOL
KidoRangeOverlapsLocked(const KidoMTLBufferRangeEntry *entries, size_t count,
                        uint64_t base, uint64_t end, size_t *outInsertIdx)
{
    size_t idx = KidoLowerBoundRange(entries, count, base);
    if (outInsertIdx)
        *outInsertIdx = idx;
    if (idx < count && entries[idx].baseAddr < end)
        return YES;
    if (idx > 0 && entries[idx - 1].endAddr > base)
        return YES;
    return NO;
}

- (MTLGPUAddress)kidoRegisterBuffer:(KidoMTLBuffer *)buf
                          shmOffset:(uint64_t)shmOffset
                             length:(NSUInteger)length
                         alignedLen:(uint64_t)alignedLen
{
    static const uint64_t kGpuVAAlign = 4096ULL;
    if (!buf)
        return 0;

    uint64_t span = alignedLen >= (uint64_t)length ? alignedLen : (uint64_t)length;
    if (span == 0)
        span = kGpuVAAlign;
    if (span > UINT64_MAX - (kGpuVAAlign - 1ULL))
        return 0;
    span = (span + (kGpuVAAlign - 1ULL)) & ~(kGpuVAAlign - 1ULL);

    pthread_mutex_lock(&_bufAddrLock);
    uint64_t base = 0;
    size_t insertIdx = 0;
    BOOL chosen = NO;

    if (shmOffset != KMTL_SHM_OFFSET_NONE &&
        shmOffset <= UINT64_MAX - KMTL_SHM_GPU_BASE) {
        uint64_t cand = KMTL_SHM_GPU_BASE + shmOffset;
        if (cand <= UINT64_MAX - span &&
            !KidoRangeOverlapsLocked(_bufRanges, _bufRangeCount, cand, cand + span, &insertIdx)) {
            base = cand;
            chosen = YES;
        }
    }

    if (!chosen) {
        uint64_t cand = _nextGpuVA;
        if (cand == 0)
            cand = KMTL_PRIV_GPU_BASE;
        if (cand > UINT64_MAX - span) {
            pthread_mutex_unlock(&_bufAddrLock);
            return 0;
        }
        while (KidoRangeOverlapsLocked(_bufRanges, _bufRangeCount, cand, cand + span, &insertIdx)) {
            if (insertIdx < _bufRangeCount && _bufRanges[insertIdx].endAddr > cand)
                cand = _bufRanges[insertIdx].endAddr;
            else if (insertIdx > 0 && _bufRanges[insertIdx - 1].endAddr > cand)
                cand = _bufRanges[insertIdx - 1].endAddr;
            else
                cand += span;
            if (cand > UINT64_MAX - (kGpuVAAlign - 1ULL)) {
                pthread_mutex_unlock(&_bufAddrLock);
                return 0;
            }
            cand = (cand + (kGpuVAAlign - 1ULL)) & ~(kGpuVAAlign - 1ULL);
            if (cand > UINT64_MAX - span) {
                pthread_mutex_unlock(&_bufAddrLock);
                return 0;
            }
        }
        base = cand;
        _nextGpuVA = cand + span;
    }

    if (_bufRangeCount == _bufRangeCap) {
        size_t nc = _bufRangeCap ? (_bufRangeCap * 2u) : 64u;
        if (nc < _bufRangeCap || nc > (SIZE_MAX / sizeof(KidoMTLBufferRangeEntry))) {
            pthread_mutex_unlock(&_bufAddrLock);
            return 0;
        }
        KidoMTLBufferRangeEntry *nr = (KidoMTLBufferRangeEntry *)realloc(
            _bufRanges, nc * sizeof(KidoMTLBufferRangeEntry));
        if (!nr) {
            pthread_mutex_unlock(&_bufAddrLock);
            return 0;
        }
        _bufRanges = nr;
        _bufRangeCap = nc;
    }

    if (insertIdx < _bufRangeCount) {
        memmove(&_bufRanges[insertIdx + 1], &_bufRanges[insertIdx],
                (_bufRangeCount - insertIdx) * sizeof(KidoMTLBufferRangeEntry));
    }
    _bufRanges[insertIdx].baseAddr = base;
    _bufRanges[insertIdx].endAddr = base + (uint64_t)length;
    if (_bufRanges[insertIdx].endAddr <= base)
        _bufRanges[insertIdx].endAddr = base + span;
    _bufRanges[insertIdx].handle = [buf kidoHandle];
    _bufRanges[insertIdx].buffer = buf;
    _bufRanges[insertIdx].isAccelStruct = 0u;
    _bufRangeCount++;
    __atomic_add_fetch(&_bufAddrGen, 1ULL, __ATOMIC_RELEASE);
    pthread_mutex_unlock(&_bufAddrLock);
    return (MTLGPUAddress)base;
}

- (MTLGPUAddress)kidoRegisterAccelStructHandle:(uint64_t)handle
                                          size:(uint64_t)size
                                 preferredAddr:(MTLGPUAddress)preferredAddr
{
    static const uint64_t kGpuVAAlign = 4096ULL;
    if (handle == 0)
        return 0;

    uint64_t span = (size > 0) ? size : kGpuVAAlign;
    if (span > UINT64_MAX - (kGpuVAAlign - 1ULL))
        return 0;
    span = (span + (kGpuVAAlign - 1ULL)) & ~(kGpuVAAlign - 1ULL);

    pthread_mutex_lock(&_bufAddrLock);
    uint64_t base = 0;
    size_t insertIdx = 0;
    BOOL chosen = NO;

    if (preferredAddr != 0 && (uint64_t)preferredAddr <= UINT64_MAX - span &&
        !KidoRangeOverlapsLocked(_bufRanges, _bufRangeCount,
                                 (uint64_t)preferredAddr, (uint64_t)preferredAddr + span, &insertIdx)) {
        base = (uint64_t)preferredAddr;
        chosen = YES;
    }

    if (!chosen) {
        uint64_t cand = _nextGpuVA ? _nextGpuVA : KMTL_PRIV_GPU_BASE;
        if (cand > UINT64_MAX - span) {
            pthread_mutex_unlock(&_bufAddrLock);
            return 0;
        }
        while (KidoRangeOverlapsLocked(_bufRanges, _bufRangeCount, cand, cand + span, &insertIdx)) {
            if (insertIdx < _bufRangeCount && _bufRanges[insertIdx].endAddr > cand)
                cand = _bufRanges[insertIdx].endAddr;
            else if (insertIdx > 0 && _bufRanges[insertIdx - 1].endAddr > cand)
                cand = _bufRanges[insertIdx - 1].endAddr;
            else
                cand += span;
            cand = (cand + (kGpuVAAlign - 1ULL)) & ~(kGpuVAAlign - 1ULL);
            if (cand > UINT64_MAX - span) {
                pthread_mutex_unlock(&_bufAddrLock);
                return 0;
            }
        }
        base = cand;
        _nextGpuVA = cand + span;
    }

    if (_bufRangeCount == _bufRangeCap) {
        size_t nc = _bufRangeCap ? (_bufRangeCap * 2u) : 64u;
        if (nc < _bufRangeCap || nc > (SIZE_MAX / sizeof(KidoMTLBufferRangeEntry))) {
            pthread_mutex_unlock(&_bufAddrLock);
            return 0;
        }
        KidoMTLBufferRangeEntry *nr = (KidoMTLBufferRangeEntry *)realloc(
            _bufRanges, nc * sizeof(KidoMTLBufferRangeEntry));
        if (!nr) {
            pthread_mutex_unlock(&_bufAddrLock);
            return 0;
        }
        _bufRanges = nr;
        _bufRangeCap = nc;
    }

    if (insertIdx < _bufRangeCount) {
        memmove(&_bufRanges[insertIdx + 1], &_bufRanges[insertIdx],
                (_bufRangeCount - insertIdx) * sizeof(KidoMTLBufferRangeEntry));
    }
    _bufRanges[insertIdx].baseAddr = base;
    _bufRanges[insertIdx].endAddr = base + span;
    _bufRanges[insertIdx].handle = handle;
    _bufRanges[insertIdx].buffer = nil;
    _bufRanges[insertIdx].isAccelStruct = 1u;
    _bufRangeCount++;
    __atomic_add_fetch(&_bufAddrGen, 1ULL, __ATOMIC_RELEASE);
    pthread_mutex_unlock(&_bufAddrLock);
    return (MTLGPUAddress)base;
}

- (void)kidoUnregisterAccelStructHandle:(uint64_t)handle addr:(MTLGPUAddress)addr
{
    if (handle == 0)
        return;
    pthread_mutex_lock(&_bufAddrLock);
    size_t idx = KidoLowerBoundRange(_bufRanges, _bufRangeCount, (uint64_t)addr);
    BOOL found = (idx < _bufRangeCount && _bufRanges[idx].isAccelStruct && _bufRanges[idx].handle == handle);
    if (!found) {
        for (size_t i = 0; i < _bufRangeCount; i++) {
            if (_bufRanges[i].isAccelStruct && _bufRanges[i].handle == handle) {
                idx = i;
                found = YES;
                break;
            }
        }
    }
    if (found) {
        _bufRangeCount--;
        if (idx < _bufRangeCount) {
            memmove(&_bufRanges[idx], &_bufRanges[idx + 1],
                    (_bufRangeCount - idx) * sizeof(KidoMTLBufferRangeEntry));
        }
        __atomic_add_fetch(&_bufAddrGen, 1ULL, __ATOMIC_RELEASE);
    }
    pthread_mutex_unlock(&_bufAddrLock);
}

- (BOOL)kidoIsAccelStructHandle:(uint64_t)handle
{
    if (handle == 0)
        return NO;
    BOOL found = NO;
    pthread_mutex_lock(&_bufAddrLock);
    for (size_t i = 0; i < _bufRangeCount; i++) {
        if (_bufRanges[i].isAccelStruct && _bufRanges[i].handle == handle) {
            found = YES;
            break;
        }
    }
    pthread_mutex_unlock(&_bufAddrLock);
    return found;
}

- (void)kidoUnregisterBuffer:(KidoMTLBuffer *)buf
{
    if (!buf)
        return;
    MTLGPUAddress addr = [buf gpuAddress];
    pthread_mutex_lock(&_bufAddrLock);
    size_t idx = KidoLowerBoundRange(_bufRanges, _bufRangeCount, (uint64_t)addr);
    BOOL found = (idx < _bufRangeCount && _bufRanges[idx].buffer == buf);
    if (!found) {
        for (size_t i = 0; i < _bufRangeCount; i++) {
            if (_bufRanges[i].buffer == buf) {
                idx = i;
                found = YES;
                break;
            }
        }
    }
    if (found) {
        _bufRangeCount--;
        if (idx < _bufRangeCount) {
            memmove(&_bufRanges[idx], &_bufRanges[idx + 1],
                    (_bufRangeCount - idx) * sizeof(KidoMTLBufferRangeEntry));
        }
        __atomic_add_fetch(&_bufAddrGen, 1ULL, __ATOMIC_RELEASE);
    }
    pthread_mutex_unlock(&_bufAddrLock);
}

- (uint64_t)kidoBufAddrGen
{
    return __atomic_load_n(&_bufAddrGen, __ATOMIC_ACQUIRE);
}

- (BOOL)kidoResolveGPUAddress:(MTLGPUAddress)addr
                    outHandle:(uint64_t *)outHandle
                    outOffset:(uint64_t *)outOffset
                  outBaseAddr:(uint64_t *)outBaseAddr
                   outEndAddr:(uint64_t *)outEndAddr
                  outAddrGen:(uint64_t *)outAddrGen
                 outNoCopyBuf:(KidoMTLBuffer * __autoreleasing *)outNoCopyBuf
             outIsAccelStruct:(BOOL *)outIsAccelStruct
{
    if (addr == 0)
        return NO;
    pthread_mutex_lock(&_bufAddrLock);
    if (_bufRangeCount == 0) {
        pthread_mutex_unlock(&_bufAddrLock);
        return NO;
    }
    size_t idx = KidoLowerBoundRange(_bufRanges, _bufRangeCount, (uint64_t)addr);
    size_t cand = SIZE_MAX;
    if (idx < _bufRangeCount && _bufRanges[idx].baseAddr == (uint64_t)addr) {
        cand = idx;
    } else if (idx > 0) {
        cand = idx - 1;
    }
    if (cand == SIZE_MAX ||
        (uint64_t)addr < _bufRanges[cand].baseAddr ||
        (uint64_t)addr >= _bufRanges[cand].endAddr) {
        pthread_mutex_unlock(&_bufAddrLock);
        return NO;
    }
    uint64_t base = _bufRanges[cand].baseAddr;
    uint64_t end = _bufRanges[cand].endAddr;
    uint64_t h = _bufRanges[cand].handle;
    uint64_t off = (uint64_t)addr - base;
    uint64_t gen = __atomic_load_n(&_bufAddrGen, __ATOMIC_RELAXED);
    BOOL isAS = _bufRanges[cand].isAccelStruct != 0;
    KidoMTLBuffer *ncBuf = nil;
    if (outNoCopyBuf && !isAS && _bufRanges[cand].buffer && [_bufRanges[cand].buffer hasNoCopyPointer])
        ncBuf = [_bufRanges[cand].buffer retain];
    pthread_mutex_unlock(&_bufAddrLock);

    if (outHandle)
        *outHandle = h;
    if (outOffset)
        *outOffset = off;
    if (outBaseAddr)
        *outBaseAddr = base;
    if (outEndAddr)
        *outEndAddr = end;
    if (outAddrGen)
        *outAddrGen = gen;
    if (outNoCopyBuf)
        *outNoCopyBuf = [ncBuf autorelease];
    if (outIsAccelStruct)
        *outIsAccelStruct = isAS;
    return YES;
}

- (BOOL)kidoResolveGPUAddress:(MTLGPUAddress)addr
                    outHandle:(uint64_t *)outHandle
                    outOffset:(uint64_t *)outOffset
                  outBaseAddr:(uint64_t *)outBaseAddr
                   outEndAddr:(uint64_t *)outEndAddr
                  outAddrGen:(uint64_t *)outAddrGen
                 outNoCopyBuf:(KidoMTLBuffer * __autoreleasing *)outNoCopyBuf
{
    return [self kidoResolveGPUAddress:addr
                             outHandle:outHandle
                             outOffset:outOffset
                           outBaseAddr:outBaseAddr
                            outEndAddr:outEndAddr
                            outAddrGen:outAddrGen
                          outNoCopyBuf:outNoCopyBuf
                      outIsAccelStruct:NULL];
}

- (BOOL)kidoResolveGPUAddress:(MTLGPUAddress)addr
                    outHandle:(uint64_t *)outHandle
                    outOffset:(uint64_t *)outOffset
                 outNoCopyBuf:(KidoMTLBuffer * __autoreleasing *)outNoCopyBuf
{
    return [self kidoResolveGPUAddress:addr
                             outHandle:outHandle
                             outOffset:outOffset
                           outBaseAddr:NULL
                            outEndAddr:NULL
                           outAddrGen:NULL
                          outNoCopyBuf:outNoCopyBuf];
}
- (BOOL)isLowPower { return NO; }
- (BOOL)isHeadless { return (_info.flags & KMTL_FEAT_DISPLAY) == 0; }
- (BOOL)isRemovable { return (_slotFlags & KMTL_SLOT_FLAG_REMOVABLE) != 0; }
- (MTLDeviceLocation)location
{
    if (_slotFlags & KMTL_SLOT_FLAG_REMOTE)
        return MTLDeviceLocationExternal;
    if (_slotFlags & KMTL_SLOT_FLAG_REMOVABLE)
        return MTLDeviceLocationSlot;
    return MTLDeviceLocationBuiltIn;
}
- (NSUInteger)locationNumber { return (NSUInteger)_slotId; }
- (uint64_t)maxTransferRate { return 0; }
- (NSUInteger)maxBufferLength { return (NSUInteger)_info.max_buffer_length; }
- (uint64_t)recommendedMaxWorkingSetSize
{
    return _privateVramBytes ? _privateVramBytes : _info.recommended_max_working_set_size;
}
- (NSUInteger)currentAllocatedSize { return (NSUInteger)__atomic_load_n(&_currentAllocatedSize, __ATOMIC_RELAXED); }
- (NSUInteger)maxThreadgroupMemoryLength { return (NSUInteger)_info.max_threadgroup_memory_length; }

- (MTLSize)maxThreadsPerThreadgroup
{
    MTLSize s;
    s.width  = _info.max_threads_per_threadgroup[0] ?: kDefTgMaxXY;
    s.height = _info.max_threads_per_threadgroup[1] ?: kDefTgMaxXY;
    s.depth  = _info.max_threads_per_threadgroup[2] ?: kDefTgMaxZ;
    return s;
}

- (BOOL)supportsFamily:(MTLGPUFamily)gpuFamily
{
    uint64_t m = _info.gpu_family_mask;
    switch (gpuFamily) {
    case MTLGPUFamilyApple1:  return (m & KMTL_FAM_APPLE1) != 0;
    case MTLGPUFamilyApple2:  return (m & KMTL_FAM_APPLE2) != 0;
    case MTLGPUFamilyApple3:  return (m & KMTL_FAM_APPLE3) != 0;
    case MTLGPUFamilyApple4:  return (m & KMTL_FAM_APPLE4) != 0;
    case MTLGPUFamilyApple5:  return (m & KMTL_FAM_APPLE5) != 0;
    case MTLGPUFamilyApple6:  return (m & KMTL_FAM_APPLE6) != 0;
    case MTLGPUFamilyApple7:  return (m & KMTL_FAM_APPLE7) != 0;
    case MTLGPUFamilyApple8:  return (m & KMTL_FAM_APPLE8) != 0;
    case MTLGPUFamilyApple9:  return (m & KMTL_FAM_APPLE9) != 0;
    case MTLGPUFamilyApple10: return (m & KMTL_FAM_APPLE10) != 0;
    case MTLGPUFamilyCommon1: return (m & KMTL_FAM_COMMON1) != 0;
    case MTLGPUFamilyCommon2: return (m & KMTL_FAM_COMMON2) != 0;
    case MTLGPUFamilyCommon3: return (m & KMTL_FAM_COMMON3) != 0;
    case MTLGPUFamilyMac1:
    case MTLGPUFamilyMac2:
    case MTLGPUFamilyMacCatalyst1:
    case MTLGPUFamilyMacCatalyst2:
        return (m & KMTL_FAM_MAC2) != 0;
    case MTLGPUFamilyMetal3:  return (m & KMTL_FAM_METAL3) != 0;
    case MTLGPUFamilyMetal4:  return [self kidoSupportsMetal4];
    default: return NO;
    }
}

- (BOOL)supportsFeatureSet:(MTLFeatureSet)featureSet
{
    if (featureSet >= MTLFeatureSet_macOS_GPUFamily1_v1 && featureSet <= MTLFeatureSet_macOS_GPUFamily2_v1)
        return (_info.gpu_family_mask & KMTL_FAM_MAC2) != 0;
    if (featureSet <= MTLFeatureSet_iOS_GPUFamily5_v1)
        return (_info.gpu_family_mask & KMTL_FAM_APPLE5) != 0;
    return NO;
}

- (BOOL)supports32BitFloatFiltering { return (_info.gpu_family_mask & KMTL_FAM_MAC2) != 0; }
- (BOOL)supports32BitMSAA { return (_info.gpu_family_mask & KMTL_FAM_APPLE7) != 0; }
- (BOOL)supportsBCTextureCompression
{
    if (![self kidoSupportsGraphics])
        return NO;
    return (_info.gpu_family_mask & KMTL_FAM_MAC2) != 0;
}
- (BOOL)supportsQueryTextureLOD { return (_info.gpu_family_mask & KMTL_FAM_APPLE6) != 0; }
- (BOOL)supportsFunctionPointers { return (_info.gpu_family_mask & KMTL_FAM_APPLE6) != 0; }
- (BOOL)supportsFunctionPointersFromRender { return (_info.gpu_family_mask & KMTL_FAM_APPLE7) != 0; }
- (BOOL)supportsDynamicLibraries { return (_info.gpu_family_mask & KMTL_FAM_APPLE6) != 0; }
- (BOOL)supportsRenderDynamicLibraries { return (_info.gpu_family_mask & KMTL_FAM_APPLE7) != 0; }
- (BOOL)supportsRaytracing
{
    if ((_info.flags & KMTL_FEAT_RAYTRACING) != 0)
        return YES;
    if ((_info.flags & KMTL_FEAT_NATIVE_METALLIB) == 0 || KidoMTLDeviceIsTranslatedBackend(&_info))
        return NO;
    return (_info.gpu_family_mask & KMTL_FAM_APPLE7) != 0;
}
- (BOOL)supportsRaytracingFromRender { return [self supportsRaytracing]; }
- (BOOL)supportsShaderBarycentricCoordinates { return (_info.gpu_family_mask & KMTL_FAM_APPLE6) != 0; }
- (BOOL)areBarycentricCoordsSupported { return [self supportsShaderBarycentricCoordinates]; }
- (BOOL)isDepth24Stencil8PixelFormatSupported { return NO; }
- (BOOL)areRasterOrderGroupsSupported { return (_info.gpu_family_mask & KMTL_FAM_APPLE4) != 0; }
- (BOOL)supportsPullModelInterpolation { return (_info.gpu_family_mask & KMTL_FAM_APPLE6) != 0; }
- (BOOL)supportsPlacementSparse { return NO; }
- (BOOL)supportsPrimitiveMotionBlur { return NO; }
- (BOOL)supportsDynamicAttributeStride { return NO; }
- (BOOL)supportsNonUniformThreadgroupSize
{
    return (_info.gpu_family_mask & (KMTL_FAM_APPLE4 | KMTL_FAM_MAC2 | KMTL_FAM_COMMON3)) != 0;
}
- (MTLArgumentBuffersTier)argumentBuffersSupport
{
    return (_info.gpu_family_mask & KMTL_FAM_APPLE6) ? MTLArgumentBuffersTier2 : MTLArgumentBuffersTier1;
}
- (MTLReadWriteTextureTier)readWriteTextureSupport
{
    return (_info.gpu_family_mask & KMTL_FAM_APPLE4) ? MTLReadWriteTextureTier2 : MTLReadWriteTextureTier1;
}
- (BOOL)shouldMaximizeConcurrentCompilation { return _shouldMaximizeConcurrentCompilation; }
- (void)setShouldMaximizeConcurrentCompilation:(BOOL)v { _shouldMaximizeConcurrentCompilation = v; }
- (NSUInteger)maximumConcurrentCompilationTaskCount { return kMaxCompTasks; }
- (BOOL)supportsTextureSampleCount:(NSUInteger)sampleCount
{
    return sampleCount == 1 || sampleCount == 2 || sampleCount == 4;
}
- (NSUInteger)minimumLinearTextureAlignmentForPixelFormat:(NSUInteger)fmt { (void)fmt; return kMinTexAlign; }
- (NSUInteger)minimumTextureBufferAlignmentForPixelFormat:(NSUInteger)fmt { (void)fmt; return kMinTexAlign; }
- (MTLSizeAndAlign)heapBufferSizeAndAlignWithLength:(NSUInteger)length options:(MTLResourceOptions)options
{
    (void)options;
    NSUInteger align = KidoHostPageSize(&_info);
    NSUInteger sz = (length > NSUIntegerMax - (align - 1)) ? NSUIntegerMax : ((length + align - 1) & ~(align - 1));
    MTLSizeAndAlign r = { sz, align };
    return r;
}
- (MTLSizeAndAlign)heapTextureSizeAndAlignWithDescriptor:(MTLTextureDescriptor *)desc
{
    MTLSizeAndAlign r = { 0, 0 };
    if (!desc)
        return r;
    (void)KidoTextureSizeAndAlignForDescriptor(desc, 256u, &r);
    return r;
}
- (uint64_t)queryTimestampFrequency { return KMTL_TS_FREQ_HZ; }
- (void)sampleTimestamps:(MTLTimestamp *)cpuTimestamp gpuTimestamp:(MTLTimestamp *)gpuTimestamp
{
    struct timespec ts;
    memset(&ts, 0, sizeof(ts));
    clock_gettime(CLOCK_UPTIME_RAW, &ts);
    uint64_t ns = (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
    uint64_t gpuTicks = (uint64_t)ts.tv_sec * KMTL_TS_FREQ_HZ +
                        (((uint64_t)ts.tv_nsec * (KMTL_TS_FREQ_HZ / 1000000ULL)) / 1000ULL);
    if (cpuTimestamp)
        *cpuTimestamp = ns;
    if (gpuTimestamp)
        *gpuTimestamp = gpuTicks;
}
- (NSUInteger)maxArgumentBufferSamplerCount { return KMTL_MAX_SAMPLER_SLOTS; }
- (BOOL)areProgrammableSamplePositionsSupported { return NO; }
- (BOOL)supportsCounterSampling:(NSUInteger)point { (void)point; return NO; }
- (NSArray *)counterSets { return nil; }
- (uint64_t)peerGroupID { return 0; }
- (uint32_t)peerIndex { return 0; }
- (uint32_t)peerCount { return 0; }

/* --- Buffers (Zero-Copy Shared Memory) --- */

- (id)newBufferWithLength:(NSUInteger)length options:(MTLResourceOptions)options
{
    if (length == 0)
        return nil;

    MTLResourceOptions effectiveOptions = options;
    MTLStorageMode storageMode = (MTLStorageMode)((options & MTLResourceStorageModeMask) >> MTLResourceStorageModeShift);
    if ([self hasUnifiedMemory] && storageMode == MTLStorageModeManaged) {
        effectiveOptions = (options & ~MTLResourceStorageModeMask) | MTLResourceStorageModeShared;
    }

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_BUFFER;
    req.arg0   = (uint64_t)length;
    req.arg1   = (uint64_t)effectiveOptions;

    kern_return_t kr = [self rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0)
        return nil;

    BOOL isPrivateZeroBar = (resp.arg0 == KMTL_SHM_OFFSET_NONE);
    mach_vm_address_t addr = 0;
    mach_vm_size_t size = 0;
    if (!isPrivateZeroBar) {
        if (![self mapBufferHandle:resp.handle outAddr:&addr outSize:&size] || size < length) {
            if (addr != 0)
                [self unmapBufferHandle:resp.handle];
            struct kmtl_req_hdr dreq;
            struct kmtl_resp_hdr dresp;
            memset(&dreq, 0, sizeof(dreq));
            memset(&dresp, 0, sizeof(dresp));
            dreq.opcode = KMTL_OP_DESTROY_BUFFER;
            dreq.handle = resp.handle;
            [self rpc:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
            return nil;
        }
    }

    uint64_t allocLen = resp.arg1 ? resp.arg1 : (uint64_t)length;
    KidoMTLBuffer *buf = [[KidoMTLBuffer alloc] initWithDevice:self
                                                        handle:resp.handle
                                                     shmOffset:resp.arg0
                                                    alignedLen:allocLen
                                                        length:length
                                                    mappedAddr:addr
                                                    mappedSize:size
                                                       options:effectiveOptions];
    if (!buf) {
        if (!isPrivateZeroBar)
            [self unmapBufferHandle:resp.handle];
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_BUFFER;
        dreq.handle = resp.handle;
        [self rpc:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
    }
    return buf;
}

- (id)newBufferWithBytes:(const void *)pointer length:(NSUInteger)length options:(MTLResourceOptions)options
{
    if (!pointer || length == 0)
        return nil;
    MTLStorageMode mode = (MTLStorageMode)((options & MTLResourceStorageModeMask) >> MTLResourceStorageModeShift);
    if (mode == MTLStorageModePrivate)
        return nil;
    KidoMTLBuffer *buf = [self newBufferWithLength:length options:options];
    if (!buf)
        return nil;
    void *dst = [buf contents];
    if (!dst) {
        [buf release];
        return nil;
    }
    memcpy(dst, pointer, length);
    return buf;
}

static void
KidoInspectNoCopyRegion(void *pointer, NSUInteger length, BOOL *outWritable, BOOL *outCanInPlace)
{
    *outWritable = NO;
    *outCanInPlace = NO;

    mach_vm_address_t start = (mach_vm_address_t)(uintptr_t)pointer;
    mach_vm_address_t end = start + (mach_vm_size_t)length;
    if (end <= start)
        return;

    /*
     * Walk all VM entries covering [start, end) because XNU splits anonymous vm_allocate
     * ranges > 128 MiB into multiple contiguous 128 MiB vm_map_entry chunks.
     */
    BOOL allWritable = YES;
    BOOL allPrivateRW = YES;
    mach_vm_address_t cur = start;
    while (cur < end) {
        mach_vm_address_t rAddr = cur;
        mach_vm_size_t rSize = 0;
        vm_region_basic_info_data_64_t info;
        mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
        mach_port_t objName = MACH_PORT_NULL;
        kern_return_t kr = mach_vm_region(mach_task_self(), &rAddr, &rSize,
                                          VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info,
                                          &count, &objName);
        if (objName != MACH_PORT_NULL)
            mach_port_deallocate(mach_task_self(), objName);
        if (kr != KERN_SUCCESS || rAddr > cur || rSize == 0) {
            allWritable = NO;
            allPrivateRW = NO;
            break;
        }
        if ((info.protection & VM_PROT_WRITE) == 0) {
            allWritable = NO;
            allPrivateRW = NO;
        }
        if ((info.protection & VM_PROT_READ) == 0 || info.shared) {
            allPrivateRW = NO;
        }
        mach_vm_address_t next = rAddr + rSize;
        if (next <= cur) {
            allWritable = NO;
            allPrivateRW = NO;
            break;
        }
        cur = next;
    }

    *outWritable = allWritable;
    if (allPrivateRW && (malloc_zone_from_ptr(pointer) == NULL || length >= kInPlaceMinBytes))
        *outCanInPlace = YES;
}

- (id)newBufferWithBytesNoCopy:(void *)pointer
                        length:(NSUInteger)length
                       options:(MTLResourceOptions)options
                   deallocator:(void (^)(void *pointer, NSUInteger length))deallocator
{
    if (!pointer || length == 0)
        return nil;

    NSUInteger hostPage = KidoHostPageSize(&_info);
    NSUInteger guestPage = (NSUInteger)vm_page_size;
    NSUInteger reqAlign = hostPage > guestPage ? hostPage : guestPage;
    BOOL writable = NO;
    BOOL regionAllowsInPlace = NO;
    KidoInspectNoCopyRegion(pointer, length, &writable, &regionAllowsInPlace);
    BOOL canInPlace = regionAllowsInPlace &&
                      ((((uintptr_t)pointer) & (reqAlign - 1)) == 0) &&
                      ((length & (reqAlign - 1)) == 0);

    KidoMTLBuffer *buf = [self newBufferWithLength:length options:options];
    if (!buf)
        return nil;

    void *shmPtr = [buf contents];
    if (!shmPtr) {
        [buf release];
        return nil;
    }
    memcpy(shmPtr, pointer, length);

    BOOL inPlace = NO;
    if (canInPlace && [buf allocatedSize] == length) {
        /* Atomically overwrite private anonymous RW pages with zero VA-hole window. */
        mach_vm_address_t targetAddr = (mach_vm_address_t)(uintptr_t)pointer;
        vm_prot_t curProt = VM_PROT_NONE;
        vm_prot_t maxProt = VM_PROT_NONE;
        kern_return_t rkr = mach_vm_remap(mach_task_self(), &targetAddr, (mach_vm_size_t)length, 0,
                                          VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE,
                                          mach_task_self(), (mach_vm_address_t)(uintptr_t)shmPtr, FALSE,
                                          &curProt, &maxProt, VM_INHERIT_NONE);
        if (rkr == KERN_SUCCESS && targetAddr == (mach_vm_address_t)(uintptr_t)pointer)
            inPlace = YES;
    }

    [buf setNoCopyPointer:pointer length:length inPlace:inPlace writable:writable deallocator:deallocator];
    return buf;
}

/* --- Libraries (MSL Source & Precompiled .metallib AIR) --- */

- (id)newLibraryWithSource:(NSString *)source options:(MTLCompileOptions *)options error:(NSError **)error
{
    if (!source) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorCompileFailure, NULL, 0, @"nil shader source");
        return nil;
    }

    const char *srcUtf8 = [source UTF8String];
    if (!srcUtf8) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorCompileFailure, NULL, 0, @"invalid UTF-8 source");
        return nil;
    }
    size_t srcLen = strlen(srcUtf8);
    if (srcLen > KMTL_MAX_IN_PAYLOAD - sizeof(struct kmtl_compile_opts)) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"shader source exceeds limit");
        return nil;
    }

    NSDictionary *macros = options ? options.preprocessorMacros : nil;
    NSArray *keys = macros ? [macros allKeys] : nil;
    NSUInteger keyCount = keys ? [keys count] : 0;
    if (keyCount > kMaxMacros) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"too many preprocessor macros");
        return nil;
    }
    uint32_t numMacros = (uint32_t)keyCount;

    /* Compute total serialized size. */
    size_t totalLen = sizeof(struct kmtl_compile_opts) + srcLen;
    const char **kStrs = NULL;
    const char **vStrs = NULL;
    size_t *kLens = NULL;
    size_t *vLens = NULL;
    NSMutableArray *tempStrings = nil;

    if (numMacros > 0) {
        kStrs = (const char **)calloc(numMacros, sizeof(const char *));
        vStrs = (const char **)calloc(numMacros, sizeof(const char *));
        kLens = (size_t *)calloc(numMacros, sizeof(size_t));
        vLens = (size_t *)calloc(numMacros, sizeof(size_t));
        tempStrings = [[NSMutableArray alloc] initWithCapacity:numMacros];
        if (!kStrs || !vStrs || !kLens || !vLens || !tempStrings) {
            free(kStrs); free(vStrs); free(kLens); free(vLens); [tempStrings release];
            if (error)
                *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"out of memory");
            return nil;
        }
        for (uint32_t i = 0; i < numMacros; i++) {
            id kObj = [keys objectAtIndex:i];
            id vObj = [macros objectForKey:kObj];
            NSString *ks = [kObj isKindOfClass:[NSString class]] ? (NSString *)kObj : [kObj description];
            NSString *vs;
            if ([vObj isKindOfClass:[NSString class]])
                vs = (NSString *)vObj;
            else if ([vObj isKindOfClass:[NSNumber class]])
                vs = [(NSNumber *)vObj stringValue];
            else
                vs = vObj ? [vObj description] : @"";
            if (ks) [tempStrings addObject:ks];
            if (vs) [tempStrings addObject:vs];
            const char *ku = ks ? [ks UTF8String] : NULL;
            const char *vu = vs ? [vs UTF8String] : NULL;
            kStrs[i] = ku ? ku : "";
            vStrs[i] = vu ? vu : "";
            kLens[i] = strlen(kStrs[i]);
            vLens[i] = strlen(vStrs[i]);
            if (kLens[i] > KMTL_MAX_IN_PAYLOAD || vLens[i] > KMTL_MAX_IN_PAYLOAD ||
                sizeof(struct kmtl_macro_hdr) + kLens[i] + vLens[i] > KMTL_MAX_IN_PAYLOAD - totalLen) {
                free(kStrs); free(vStrs); free(kLens); free(vLens); [tempStrings release];
                if (error)
                    *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"shader source exceeds limit");
                return nil;
            }
            totalLen += sizeof(struct kmtl_macro_hdr) + kLens[i] + vLens[i];
        }
    }

    if (totalLen > KMTL_MAX_IN_PAYLOAD) {
        free(kStrs); free(vStrs); free(kLens); free(vLens); [tempStrings release];
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"shader source exceeds limit");
        return nil;
    }

    uint8_t *payload = (uint8_t *)malloc(totalLen);
    if (!payload) {
        free(kStrs); free(vStrs); free(kLens); free(vLens); [tempStrings release];
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"out of memory");
        return nil;
    }

    struct kmtl_compile_opts co;
    memset(&co, 0, sizeof(co));
    co.fast_math        = options ? (options.fastMathEnabled ? 1u : 0u) : 1u;
    co.language_version = options ? (uint32_t)options.languageVersion : 0u;
    co.source_len       = (uint32_t)srcLen;
    co.num_macros       = numMacros;

    size_t pos = 0;
    memcpy(payload + pos, &co, sizeof(co));
    pos += sizeof(co);
    if (srcLen > 0) {
        memcpy(payload + pos, srcUtf8, srcLen);
        pos += srcLen;
    }
    for (uint32_t i = 0; i < numMacros; i++) {
        struct kmtl_macro_hdr mh;
        mh.key_len = (uint32_t)kLens[i];
        mh.val_len = (uint32_t)vLens[i];
        memcpy(payload + pos, &mh, sizeof(mh));
        pos += sizeof(mh);
        if (kLens[i] > 0) {
            memcpy(payload + pos, kStrs[i], kLens[i]);
            pos += kLens[i];
        }
        if (vLens[i] > 0) {
            memcpy(payload + pos, vStrs[i], vLens[i]);
            pos += vLens[i];
        }
    }
    free(kStrs); free(vStrs); free(kLens); free(vLens); [tempStrings release];

    char *outBuf = (char *)malloc(kSrcLibOutBufCap);
    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_LIBRARY_SOURCE;

    kern_return_t kr = [self rpc:&req
                           inBuf:payload
                           inLen:(uint32_t)totalLen
                            resp:&resp
                          outBuf:outBuf
                          outCap:outBuf ? kSrcLibOutBufCap : 0];
    free(payload);

    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorCompileFailure,
                                   outBuf, resp.extra_len, @"failed to compile Metal shader source");
        free(outBuf);
        return nil;
    }

    if (error)
        *error = nil;
    NSArray *fnNames = KidoDecodeFunctionNames(outBuf, resp.extra_len);
    free(outBuf);
    id lib = [[KidoMTLLibrary alloc] initWithDevice:self handle:resp.handle functionNames:fnNames];
    if (!lib) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_LIBRARY;
        dreq.handle = resp.handle;
        [self rpc:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
    }
    return lib;
}

- (void)newLibraryWithSource:(NSString *)source
                     options:(MTLCompileOptions *)options
           completionHandler:(MTLNewLibraryCompletionHandler)completionHandler
{
    if (!completionHandler)
        return;
    MTLNewLibraryCompletionHandler copied = Block_copy(completionHandler);
    NSString *srcCopy = [source copy];
    MTLCompileOptions *optsCopy = [options copy];
    [self retain];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            NSError *err = nil;
            id lib = [self newLibraryWithSource:srcCopy options:optsCopy error:&err];
            copied(lib, err);
            [lib release];
            [srcCopy release];
            [optsCopy release];
            [self release];
            Block_release(copied);
        }
    });
}

- (id)kidoNewLibraryWithRawBytes:(const void *)bytes length:(size_t)length error:(NSError **)error
{
    if (!bytes || length == 0 || length > KMTL_MAX_IN_PAYLOAD) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"invalid metallib data");
        return nil;
    }

    char *outBuf = (char *)malloc(kLibOutBufCap);
    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_LIBRARY_DATA;

    kern_return_t kr = [self rpc:&req
                           inBuf:bytes
                           inLen:(uint32_t)length
                            resp:&resp
                          outBuf:outBuf
                          outCap:outBuf ? kLibOutBufCap : 0];

    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal,
                                   outBuf, resp.extra_len, @"failed to load metallib data");
        free(outBuf);
        return nil;
    }

    if (error)
        *error = nil;
    NSArray *fnNames = KidoDecodeFunctionNames(outBuf, resp.extra_len);
    free(outBuf);
    id lib = [[KidoMTLLibrary alloc] initWithDevice:self handle:resp.handle functionNames:fnNames];
    if (!lib) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_LIBRARY;
        dreq.handle = resp.handle;
        [self rpc:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
    }
    return lib;
}

- (id)newLibraryWithData:(dispatch_data_t)data error:(NSError **)error
{
    if (!data) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"nil dispatch_data_t");
        return nil;
    }
    const void *buf = NULL;
    size_t size = 0;
    dispatch_data_t mapped = dispatch_data_create_map(data, &buf, &size);
    if (!mapped) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"failed to map dispatch_data_t");
        return nil;
    }
    id lib = [self kidoNewLibraryWithRawBytes:buf length:size error:error];
    dispatch_release(mapped);
    return lib;
}

- (id)newLibraryWithFile:(NSString *)filepath error:(NSError **)error
{
    if (!filepath) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorFileNotFound, NULL, 0, @"nil library path");
        return nil;
    }
    NSData *data = [NSData dataWithContentsOfFile:filepath];
    if (!data || [data length] == 0) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorFileNotFound, NULL, 0, @"metallib file not found");
        return nil;
    }
    return [self kidoNewLibraryWithRawBytes:[data bytes] length:[data length] error:error];
}

- (id)newLibraryWithURL:(NSURL *)url error:(NSError **)error
{
    if (!url) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorFileNotFound, NULL, 0, @"nil library URL");
        return nil;
    }
    return [self newLibraryWithFile:[url path] error:error];
}

- (id)newDefaultLibraryWithBundle:(NSBundle *)bundle error:(NSError **)error
{
    NSString *path = nil;
    if (bundle)
        path = [bundle pathForResource:@"default" ofType:@"metallib"];
    if (!path && bundle) {
        NSString *cand = [[bundle bundlePath] stringByAppendingPathComponent:@"default.metallib"];
        if ([[NSFileManager defaultManager] fileExistsAtPath:cand])
            path = cand;
    }
    if (!path) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorFileNotFound, NULL, 0, @"default.metallib not found");
        return nil;
    }
    return [self newLibraryWithFile:path error:error];
}

- (id)newDefaultLibrary
{
    return [self newDefaultLibraryWithBundle:[NSBundle mainBundle] error:NULL];
}

/* --- Compute Pipelines --- */

- (id)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)descriptor
                                    options:(MTLPipelineOption)options
                                 reflection:(MTLComputePipelineReflection **)reflection
                                      error:(NSError **)error
{
    (void)options;
    if (!descriptor || !descriptor.computeFunction) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"missing computeFunction");
        return nil;
    }
    if (![descriptor.computeFunction isKindOfClass:[KidoMTLFunction class]]) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"invalid MTLFunction");
        return nil;
    }
    KidoMTLFunction *fn = (KidoMTLFunction *)descriptor.computeFunction;

    char *errBuf = (char *)malloc(kErrorBufCap);
    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_COMPUTE_PIPELINE;
    req.handle = [fn kidoHandle];
    req.arg0   = (uint64_t)descriptor.maxTotalThreadsPerThreadgroup;
    req.arg1   = descriptor.threadGroupSizeIsMultipleOfThreadExecutionWidth ? 1ULL : 0ULL;

    kern_return_t kr = [self rpc:&req
                           inBuf:NULL
                           inLen:0
                            resp:&resp
                          outBuf:errBuf
                          outCap:errBuf ? kErrorBufCap : 0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorCompileFailure,
                                   errBuf, resp.extra_len, @"failed to create compute pipeline state");
        free(errBuf);
        return nil;
    }
    free(errBuf);
    if (error)
        *error = nil;

    if (reflection)
        *reflection = [[[MTLComputePipelineReflection alloc] init] autorelease];

    NSUInteger maxThreads = (NSUInteger)KidoLo32(resp.arg0);
    NSUInteger execWidth  = (NSUInteger)KidoHi32(resp.arg0);
    NSUInteger staticTg   = (NSUInteger)resp.arg1;

    id pso = [[KidoMTLComputePipelineState alloc] initWithDevice:self
                                                          handle:resp.handle
                                                      maxThreads:maxThreads ?: kDefMaxThreads
                                                       execWidth:execWidth ?: kDefExecWidth
                                                     staticTgMem:staticTg
                                                           label:descriptor.label];
    if (!pso) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_PIPELINE;
        dreq.handle = resp.handle;
        [self rpc:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
    }
    return pso;
}

- (id)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)descriptor error:(NSError **)error
{
    return [self newComputePipelineStateWithDescriptor:descriptor
                                               options:MTLPipelineOptionNone
                                            reflection:NULL
                                                 error:error];
}

- (id)newComputePipelineStateWithFunction:(id)computeFunction
                                  options:(MTLPipelineOption)options
                               reflection:(MTLComputePipelineReflection **)reflection
                                    error:(NSError **)error
{
    MTLComputePipelineDescriptor *desc = [[MTLComputePipelineDescriptor alloc] init];
    desc.computeFunction = computeFunction;
    id pso = [self newComputePipelineStateWithDescriptor:desc options:options reflection:reflection error:error];
    [desc release];
    return pso;
}

- (id)newComputePipelineStateWithFunction:(id)computeFunction error:(NSError **)error
{
    return [self newComputePipelineStateWithFunction:computeFunction
                                             options:MTLPipelineOptionNone
                                          reflection:NULL
                                               error:error];
}

- (void)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)descriptor
                                      options:(MTLPipelineOption)options
                            completionHandler:(MTLNewComputePipelineStateWithReflectionCompletionHandler)completionHandler
{
    if (!completionHandler)
        return;
    MTLNewComputePipelineStateWithReflectionCompletionHandler copied = Block_copy(completionHandler);
    MTLComputePipelineDescriptor *descCopy = [descriptor copy];
    [self retain];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            MTLComputePipelineReflection *refl = nil;
            NSError *err = nil;
            id pso = [self newComputePipelineStateWithDescriptor:descCopy options:options reflection:&refl error:&err];
            copied(pso, refl, err);
            [pso release];
            [descCopy release];
            [self release];
            Block_release(copied);
        }
    });
}

- (void)newComputePipelineStateWithFunction:(id)computeFunction
                          completionHandler:(MTLNewComputePipelineStateCompletionHandler)completionHandler
{
    if (!completionHandler)
        return;
    MTLNewComputePipelineStateCompletionHandler copied = Block_copy(completionHandler);
    [computeFunction retain];
    [self retain];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            NSError *err = nil;
            id pso = [self newComputePipelineStateWithFunction:computeFunction error:&err];
            copied(pso, err);
            [pso release];
            [computeFunction release];
            [self release];
            Block_release(copied);
        }
    });
}

- (void)newComputePipelineStateWithFunction:(id)computeFunction
                                    options:(MTLPipelineOption)options
                          completionHandler:(MTLNewComputePipelineStateWithReflectionCompletionHandler)completionHandler
{
    MTLComputePipelineDescriptor *desc = [[MTLComputePipelineDescriptor alloc] init];
    desc.computeFunction = computeFunction;
    [self newComputePipelineStateWithDescriptor:desc options:options completionHandler:completionHandler];
    [desc release];
}

/* --- Command Queues & Sync Objects --- */

- (id)newCommandQueueWithMaxCommandBufferCount:(NSUInteger)maxCommandBufferCount
{
    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_QUEUE;
    req.arg0   = (uint64_t)maxCommandBufferCount;

    kern_return_t kr = [self rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0)
        return nil;

    uint32_t compSlot = (uint32_t)resp.arg0;
    uint32_t compGen  = (uint32_t)resp.arg1;
    id q = [[KidoMTLCommandQueue alloc] initWithDevice:self
                                                handle:resp.handle
                                        completionSlot:compSlot
                                            generation:compGen];
    if (!q) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_QUEUE;
        dreq.handle = resp.handle;
        [self rpc:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
    }
    return q;
}

- (id)newCommandQueue
{
    return [self newCommandQueueWithMaxCommandBufferCount:KMTL_DEF_MAX_CBS];
}

- (id)newCommandQueueWithDescriptor:(MTLCommandQueueDescriptor *)descriptor
{
    NSUInteger maxCount = descriptor ? descriptor.maxCommandBufferCount : KMTL_DEF_MAX_CBS;
    return [self newCommandQueueWithMaxCommandBufferCount:maxCount];
}

- (id)newEvent { return [[KidoMTLEvent alloc] initWithDevice:self]; }
- (id)newSharedEvent { return [[KidoMTLSharedEvent alloc] initWithDevice:self]; }
- (id)newSharedEventWithHandle:(MTLSharedEventHandle *)sharedEventHandle
{
    (void)sharedEventHandle;
    return [[KidoMTLSharedEvent alloc] initWithDevice:self];
}
- (id)newFence { return [[KidoMTLFence alloc] initWithDevice:self]; }
- (id)newHeapWithDescriptor:(MTLHeapDescriptor *)descriptor
{
    if (!descriptor || descriptor.size == 0)
        return nil;
    return [[KidoMTLHeap alloc] initWithDevice:self descriptor:descriptor];
}
- (id)newResidencySetWithDescriptor:(MTLResidencySetDescriptor *)desc error:(NSError **)error
{
    if (error)
        *error = nil;
    return [[KidoMTLResidencySet alloc] initWithDevice:self descriptor:desc];
}

/* --- Metal 4 Core Factory Methods --- */

- (id<MTL4CommandAllocator>)newCommandAllocatorWithDescriptor:(MTL4CommandAllocatorDescriptor *)descriptor
                                                        error:(NSError **)error
{
    if ([self kidoIsRemoved] || ![self kidoSupportsMetal4]) {
        if (error)
            *error = KidoMakeError(MTLDeviceErrorDomain, KMTL_ERR_UNSUPP, NULL, 0,
                                   @"Metal 4 is not supported on this device");
        return nil;
    }
    if (error)
        *error = nil;
    return [[KidoMTL4CommandAllocator alloc] initWithDevice:self descriptor:descriptor];
}

- (id<MTL4CommandAllocator>)newCommandAllocator
{
    return [self newCommandAllocatorWithDescriptor:nil error:NULL];
}

- (id<MTL4CommandQueue>)newMTL4CommandQueueWithDescriptor:(MTL4CommandQueueDescriptor *)descriptor
                                                    error:(NSError **)error
{
    if ([self kidoIsRemoved] || ![self kidoSupportsMetal4]) {
        if (error)
            *error = KidoMakeError(MTL4CommandQueueErrorDomain, MTL4CommandQueueErrorNotPermitted,
                                   NULL, 0, @"Metal 4 command queues are not supported on this device");
        return nil;
    }

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_QUEUE;
    req.arg0   = (uint64_t)KMTL_DEF_MAX_CBS;

    kern_return_t kr = [self rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0) {
        if (error)
            *error = KidoMakeError(MTL4CommandQueueErrorDomain, MTL4CommandQueueErrorInternal,
                                   NULL, 0, @"failed to create Metal 4 command queue");
        return nil;
    }

    uint32_t compSlot = (uint32_t)resp.arg0;
    uint32_t compGen  = (uint32_t)resp.arg1;
    id<MTL4CommandQueue> q = [[KidoMTL4CommandQueue alloc] initWithDevice:self
                                                                   handle:resp.handle
                                                           completionSlot:compSlot
                                                               generation:compGen
                                                               descriptor:descriptor];
    if (!q) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_QUEUE;
        dreq.handle = resp.handle;
        [self rpc:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
        if (error)
            *error = KidoMakeError(MTL4CommandQueueErrorDomain, MTL4CommandQueueErrorOutOfMemory,
                                   NULL, 0, @"failed to allocate Metal 4 command queue");
        return nil;
    }
    if (error)
        *error = nil;
    return q;
}

- (id<MTL4CommandQueue>)newMTL4CommandQueue
{
    return [self newMTL4CommandQueueWithDescriptor:nil error:NULL];
}

- (id<MTL4CommandBuffer>)newCommandBuffer
{
    if ([self kidoIsRemoved] || ![self kidoSupportsMetal4])
        return nil;
    return [[KidoMTL4CommandBuffer alloc] initWithDevice:self];
}

- (id<MTL4ArgumentTable>)newArgumentTableWithDescriptor:(MTL4ArgumentTableDescriptor *)descriptor
                                                  error:(NSError **)error
{
    if ([self kidoIsRemoved] || ![self kidoSupportsMetal4]) {
        if (error)
            *error = KidoMakeError(MTLDeviceErrorDomain, KMTL_ERR_UNSUPP, NULL, 0,
                                   @"Metal 4 argument tables are not supported on this device");
        return nil;
    }
    return [[KidoMTL4ArgumentTable alloc] initWithDevice:self descriptor:descriptor error:error];
}

- (id<MTL4Compiler>)newCompilerWithDescriptor:(MTL4CompilerDescriptor *)descriptor
                                        error:(NSError **)error
{
    if ([self kidoIsRemoved] || ![self kidoSupportsMetal4]) {
        if (error)
            *error = KidoMakeError(MTLDeviceErrorDomain, KMTL_ERR_UNSUPP, NULL, 0,
                                   @"Metal 4 compiler is not supported on this device");
        return nil;
    }
    return [[KidoMTL4Compiler alloc] initWithDevice:self descriptor:descriptor error:error];
}

/* --- Display Surface SPI (for QuartzCore.framework CAMetalLayer) --- */

- (uint64_t)kidoCreateSurfaceWithWidth:(uint32_t)width
                                height:(uint32_t)height
                           pixelFormat:(MTLPixelFormat)pixelFormat
                         drawableCount:(uint32_t)drawableCount
                       framebufferOnly:(BOOL)framebufferOnly
                    displaySyncEnabled:(BOOL)displaySync
                               outInfo:(struct kmtl_surface_info *)outInfo
{
    if (![self kidoSupportsDisplay])
        return 0;

    struct kmtl_surface_desc desc;
    memset(&desc, 0, sizeof(desc));
    desc.width = width;
    desc.height = height;
    desc.pixel_format = (uint32_t)pixelFormat;
    desc.drawable_count = drawableCount;
    if (framebufferOnly)
        desc.flags |= KMTL_SURFACE_FLAG_FRAMEBUFFER_ONLY;
    if (displaySync)
        desc.flags |= KMTL_SURFACE_FLAG_DISPLAY_SYNC;

    struct kmtl_surface_info info;
    memset(&info, 0, sizeof(info));

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_SURFACE;

    kern_return_t kr = [self rpc:&req
                           inBuf:&desc
                           inLen:(uint32_t)sizeof(desc)
                            resp:&resp
                          outBuf:&info
                          outCap:(uint32_t)sizeof(info)];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0)
        return 0;

    if (outInfo) {
        if (resp.extra_len >= sizeof(info)) {
            *outInfo = info;
        } else {
            memset(outInfo, 0, sizeof(*outInfo));
            outInfo->width = KidoLo32(resp.arg0);
            outInfo->height = KidoHi32(resp.arg0);
            outInfo->scale_milli = KidoLo32(resp.arg1);
            outInfo->state_flags = KidoHi32(resp.arg1);
            outInfo->pixel_format = desc.pixel_format;
            outInfo->drawable_count = drawableCount ? drawableCount : kDefDrawables;
        }
    }
    return resp.handle;
}

- (void)kidoDestroySurface:(uint64_t)surfaceId
{
    if (surfaceId == 0 || ![self kidoSupportsDisplay])
        return;

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_DESTROY_SURFACE;
    req.handle = surfaceId;
    [self rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
}

- (BOOL)kidoConfigureSurface:(uint64_t)surfaceId
                       width:(uint32_t)width
                      height:(uint32_t)height
                 pixelFormat:(MTLPixelFormat)pixelFormat
               drawableCount:(uint32_t)drawableCount
             framebufferOnly:(BOOL)framebufferOnly
          displaySyncEnabled:(BOOL)displaySync
                   queryOnly:(BOOL)queryOnly
                     outInfo:(struct kmtl_surface_info *)outInfo
{
    if (surfaceId == 0 || ![self kidoSupportsDisplay])
        return NO;

    struct kmtl_surface_desc desc;
    memset(&desc, 0, sizeof(desc));
    desc.width = width;
    desc.height = height;
    desc.pixel_format = (uint32_t)pixelFormat;
    desc.drawable_count = drawableCount;
    if (framebufferOnly)
        desc.flags |= KMTL_SURFACE_FLAG_FRAMEBUFFER_ONLY;
    if (displaySync)
        desc.flags |= KMTL_SURFACE_FLAG_DISPLAY_SYNC;
    if (queryOnly)
        desc.flags |= KMTL_SURFACE_FLAG_QUERY_ONLY;

    struct kmtl_surface_info info;
    memset(&info, 0, sizeof(info));

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CONFIGURE_SURFACE;
    req.handle = surfaceId;

    kern_return_t kr = [self rpc:&req
                           inBuf:&desc
                           inLen:(uint32_t)sizeof(desc)
                            resp:&resp
                          outBuf:&info
                          outCap:(uint32_t)sizeof(info)];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK)
        return NO;

    if (outInfo) {
        if (resp.extra_len >= sizeof(info)) {
            *outInfo = info;
        } else {
            memset(outInfo, 0, sizeof(*outInfo));
            outInfo->width = KidoLo32(resp.arg0);
            outInfo->height = KidoHi32(resp.arg0);
            outInfo->scale_milli = KidoLo32(resp.arg1);
            outInfo->state_flags = KidoHi32(resp.arg1);
            outInfo->pixel_format = desc.pixel_format;
            outInfo->drawable_count = drawableCount ? drawableCount : kDefDrawables;
        }
    }
    return YES;
}

- (id)kidoAcquireDrawableForSurface:(uint64_t)surfaceId
                    framebufferOnly:(BOOL)framebufferOnly
                       allowTimeout:(BOOL)allowTimeout
                            outInfo:(struct kmtl_drawable_info *)outInfo
{
    if (surfaceId == 0 || ![self kidoSupportsDisplay])
        return nil;

    struct kmtl_drawable_info dinfo;
    memset(&dinfo, 0, sizeof(dinfo));

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_ACQUIRE_DRAWABLE;
    req.handle = surfaceId;
    req.arg0 = allowTimeout ? KMTL_SURFACE_FLAG_ALLOW_TIMEOUT : 0;

    kern_return_t kr = [self rpc:&req
                           inBuf:NULL
                           inLen:0
                            resp:&resp
                          outBuf:&dinfo
                          outCap:(uint32_t)sizeof(dinfo)];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0 || resp.arg0 == 0)
        return nil;

    if (resp.extra_len < sizeof(dinfo)) {
        dinfo.drawable_id = resp.handle;
        dinfo.texture_handle = resp.arg0;
        dinfo.width = KidoLo32(resp.arg1);
        dinfo.height = KidoHi32(resp.arg1);
        dinfo.pixel_format = (uint32_t)MTLPixelFormatBGRA8Unorm;
        dinfo.state_flags = 0;
    }
    if (outInfo)
        *outInfo = dinfo;

    KidoMTLTexture *tex = [[KidoMTLTexture alloc] initSwapchainTextureWithDevice:self
                                                                          handle:dinfo.texture_handle
                                                                           width:dinfo.width
                                                                          height:dinfo.height
                                                                     pixelFormat:(MTLPixelFormat)dinfo.pixel_format
                                                                 framebufferOnly:framebufferOnly];
    return [tex autorelease];
}

- (BOOL)kidoPresentDrawableForSurface:(uint64_t)surfaceId
                           drawableId:(uint64_t)drawableId
                                flags:(uint32_t)flags
                         targetTimeNs:(uint64_t)targetTimeNs
                        minDurationNs:(uint64_t)minDurationNs
                   outPresentedTimeNs:(uint64_t *)outPresentedTimeNs
                        outStateFlags:(uint32_t *)outStateFlags
{
    if (surfaceId == 0 || drawableId == 0 || ![self kidoSupportsDisplay])
        return NO;

    struct kmtl_present_req pr;
    memset(&pr, 0, sizeof(pr));
    pr.drawable_id = drawableId;
    pr.flags = flags;
    pr.target_time_ns = targetTimeNs;
    pr.min_duration_ns = minDurationNs;

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_PRESENT_DRAWABLE;
    req.handle = surfaceId;

    kern_return_t kr = [self rpc:&req
                           inBuf:&pr
                           inLen:(uint32_t)sizeof(pr)
                            resp:&resp
                          outBuf:NULL
                          outCap:0];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK)
        return NO;

    if (outPresentedTimeNs)
        *outPresentedTimeNs = resp.arg0;
    if (outStateFlags)
        *outStateFlags = KidoLo32(resp.arg1);
    return YES;
}

/* --- Cross-Process IOSurface & Raw Input SPI --- */

- (BOOL)kidoExportTexture:(id)texture outInfo:(struct kmtl_iosurface_info *)outInfo
{
    if (![self kidoSupportsIOSurface] || ![texture isKindOfClass:[KidoMTLTexture class]])
        return NO;
    KidoMTLTexture *tex = (KidoMTLTexture *)texture;
    uint64_t handle = [tex kidoHandle];
    if (handle == 0)
        return NO;

    struct kmtl_iosurface_info info;
    memset(&info, 0, sizeof(info));

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_EXPORT_IOSURFACE;
    req.handle = handle;

    kern_return_t kr = [self rpc:&req
                           inBuf:NULL
                           inLen:0
                            resp:&resp
                          outBuf:&info
                          outCap:(uint32_t)sizeof(info)];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.extra_len < sizeof(info))
        return NO;

    if (outInfo)
        *outInfo = info;
    return YES;
}

- (id)kidoImportIOSurfaceToken:(const uint8_t *)token
                         usage:(MTLTextureUsage)usage
                       outInfo:(struct kmtl_iosurface_info *)outInfo
{
    if (![self kidoSupportsIOSurface] || !token)
        return nil;

    struct kmtl_iosurface_import_req ir;
    memset(&ir, 0, sizeof(ir));
    memcpy(ir.token, token, KMTL_IOSURFACE_TOKEN_LEN);
    ir.usage_override = (uint32_t)usage;

    struct kmtl_iosurface_info info;
    memset(&info, 0, sizeof(info));

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_IMPORT_IOSURFACE;

    kern_return_t kr = [self rpc:&req
                           inBuf:&ir
                           inLen:(uint32_t)sizeof(ir)
                            resp:&resp
                          outBuf:&info
                          outCap:(uint32_t)sizeof(info)];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0)
        return nil;

    if (outInfo && resp.extra_len >= sizeof(info))
        *outInfo = info;

    MTLTextureDescriptor *desc = [[MTLTextureDescriptor alloc] init];
    desc.textureType = info.texture_type ? (MTLTextureType)info.texture_type : MTLTextureType2D;
    desc.pixelFormat = info.pixel_format ? (MTLPixelFormat)info.pixel_format : MTLPixelFormatBGRA8Unorm;
    desc.width = info.width > 0 ? info.width : 1;
    desc.height = info.height > 0 ? info.height : 1;
    desc.depth = 1;
    desc.mipmapLevelCount = KidoLo32(resp.arg1) ? KidoLo32(resp.arg1) : 1;
    desc.sampleCount = KidoHi32(resp.arg1) ? KidoHi32(resp.arg1) : 1;
    desc.arrayLength = 1;
    desc.storageMode = (MTLStorageMode)info.storage_mode;
    desc.usage = info.usage ? (MTLTextureUsage)info.usage : (usage ? usage : MTLTextureUsageShaderRead);

    id tex = [[KidoMTLTexture alloc] initWithDevice:self
                                             handle:resp.handle
                                      allocatedSize:resp.arg0
                                         descriptor:desc
                                             parent:nil
                                      relativeLevel:0
                                      relativeSlice:0];
    [desc release];
    if (!tex) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_TEXTURE;
        dreq.handle = resp.handle;
        [self rpc:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
    }
    return tex;
}

- (BOOL)kidoPollInputEvents:(kmtl_input_event_t *)outEvents
                   maxCount:(uint32_t)maxCount
                    outResp:(kmtl_input_poll_resp_t *)outResp
{
    if (![self kidoSupportsInput])
        return NO;

    uint32_t capped = maxCount > KMTL_MAX_INPUT_BATCH ? KMTL_MAX_INPUT_BATCH : maxCount;
    if (!outEvents)
        capped = 0;

    uint8_t buf[sizeof(kmtl_input_poll_resp_t) + KMTL_MAX_INPUT_BATCH * sizeof(kmtl_input_event_t)];
    uint32_t outCap = (uint32_t)(sizeof(kmtl_input_poll_resp_t) + (size_t)capped * sizeof(kmtl_input_event_t));

    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_POLL_INPUT;
    req.arg0 = capped;

    kern_return_t kr = [self rpc:&req
                           inBuf:NULL
                           inLen:0
                            resp:&resp
                          outBuf:buf
                          outCap:outCap];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.extra_len < sizeof(kmtl_input_poll_resp_t))
        return NO;

    kmtl_input_poll_resp_t pr;
    memcpy(&pr, buf, sizeof(pr));
    uint32_t availEv = (uint32_t)((resp.extra_len - sizeof(pr)) / sizeof(kmtl_input_event_t));
    if (pr.count > capped)
        pr.count = capped;
    if (pr.count > availEv)
        pr.count = availEv;

    if (outEvents && pr.count > 0)
        memcpy(outEvents, buf + sizeof(pr), (size_t)pr.count * sizeof(kmtl_input_event_t));
    if (outResp)
        *outResp = pr;
    return YES;
}

@end
