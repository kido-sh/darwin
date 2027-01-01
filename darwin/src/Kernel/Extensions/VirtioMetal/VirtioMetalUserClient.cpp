/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "VirtioMetalUserClient.h"
#include <IOKit/IOLib.h>
#include <kern/task.h>
#include <sys/kauth.h>

#define super IOUserClient
OSDefineMetaClassAndStructors(VirtioMetalUserClient, IOUserClient)

enum {
    kInitialBufferCap      = 64,
    kMaxDevInfoBytes       = 4096u,
    kMaxFunctionReqBytes   = 1u << 20,
    kMaxDescriptorReqBytes = 65536u,
    kMaxErrorOutBytes      = 65536u,
};

static bool
validateOpcodePayloadBounds(uint32_t opcode, uint32_t inLen, uint32_t outCap)
{
    switch (opcode) {
    case KMTL_OP_GET_DEVICE_INFO:
        return inLen == 0 && outCap <= kMaxDevInfoBytes;
    case KMTL_OP_LIST_DEVICES:
        return inLen == 0 && outCap <= KMTL_MAX_OUT_PAYLOAD;
    case KMTL_OP_CREATE_BUFFER:
        return inLen == 0 &&
               (outCap == 0 || outCap == sizeof(struct kmtl_gpu_address_resp));
    case KMTL_OP_DESTROY_BUFFER:
    case KMTL_OP_DESTROY_LIBRARY:
    case KMTL_OP_DESTROY_FUNCTION:
    case KMTL_OP_DESTROY_PIPELINE:
    case KMTL_OP_CREATE_QUEUE:
    case KMTL_OP_DESTROY_QUEUE:
    case KMTL_OP_DESTROY_TEXTURE:
    case KMTL_OP_DESTROY_SAMPLER:
    case KMTL_OP_DESTROY_DEPTH_STENCIL:
    case KMTL_OP_DESTROY_RENDER_PIPELINE:
    case KMTL_OP_DESTROY_SURFACE:
        return inLen == 0 && outCap == 0;
    case KMTL_OP_CREATE_LIBRARY_SOURCE:
    case KMTL_OP_CREATE_LIBRARY_DATA:
        return inLen <= KMTL_MAX_IN_PAYLOAD && outCap <= KMTL_MAX_OUT_PAYLOAD;
    case KMTL_OP_CREATE_FUNCTION:
        return inLen <= kMaxFunctionReqBytes && outCap <= kMaxErrorOutBytes;
    case KMTL_OP_CREATE_COMPUTE_PIPELINE:
        return inLen == 0 && outCap <= kMaxErrorOutBytes;
    case KMTL_OP_COMMIT_COMMAND_BUFFER:
        return inLen <= KMTL_MAX_CMD_PAYLOAD && outCap <= kMaxErrorOutBytes;
    case KMTL_OP_WAIT_QUEUE:
    case KMTL_OP_ACQUIRE_DRAWABLE:
        return inLen == 0 && outCap <= kMaxErrorOutBytes;
    case KMTL_OP_CREATE_TEXTURE:
    case KMTL_OP_CREATE_SAMPLER:
    case KMTL_OP_CREATE_DEPTH_STENCIL:
    case KMTL_OP_CREATE_RENDER_PIPELINE:
    case KMTL_OP_GET_ACCEL_BUILD_SIZES:
        return inLen > 0 && inLen <= kMaxDescriptorReqBytes && outCap <= kMaxErrorOutBytes;
    case KMTL_OP_CREATE_ACCEL_STRUCT:
        return inLen == 0 && outCap <= kMaxErrorOutBytes;
    case KMTL_OP_DESTROY_ACCEL_STRUCT:
        return inLen == 0 && outCap == 0;
    case KMTL_OP_CREATE_SURFACE:
    case KMTL_OP_CONFIGURE_SURFACE:
        return inLen == sizeof(struct kmtl_surface_desc) && outCap <= kMaxErrorOutBytes;
    case KMTL_OP_PRESENT_DRAWABLE:
        return inLen == sizeof(struct kmtl_present_req) && outCap <= kMaxErrorOutBytes;
    case KMTL_OP_EXPORT_IOSURFACE:
    case KMTL_OP_POLL_INPUT:
        return inLen == 0 && outCap <= kMaxErrorOutBytes;
    case KMTL_OP_IMPORT_IOSURFACE:
        return inLen == sizeof(struct kmtl_iosurface_import_req) && outCap <= kMaxErrorOutBytes;
    case KMTL_OP_TEXTURE_REPLACE_REGION:
        return inLen >= sizeof(struct kmtl_tex_region_req) &&
               inLen <= KMTL_MAX_IN_PAYLOAD &&
               outCap <= kMaxErrorOutBytes;
    case KMTL_OP_TEXTURE_GET_BYTES:
        return inLen == sizeof(struct kmtl_tex_region_req) &&
               outCap <= KMTL_MAX_OUT_PAYLOAD;
    case KMTL_OP_WRITE_BUFFER:
        return inLen <= KMTL_MAX_IN_PAYLOAD && outCap <= kMaxErrorOutBytes;
    case KMTL_OP_READ_BUFFER:
        return inLen == 0 && outCap <= KMTL_MAX_OUT_PAYLOAD;
    case KMTL_OP_DIFF_BUFFER:
        return inLen >= sizeof(struct kmtl_buf_diff_req) &&
               inLen <= KMTL_MAX_IN_PAYLOAD &&
               outCap <= KMTL_MAX_OUT_PAYLOAD;
    default:
        return false;
    }
}

bool
VirtioMetalUserClient::initWithTask(task_t owningTask, void *securityToken, UInt32 type)
{
    if (!super::initWithTask(owningTask, securityToken, type))
        return false;

    if (type != KMTL_UC_TYPE_DEFAULT &&
        type != KMTL_UC_TYPE_SLOT_DEFERRED &&
        type != KMTL_UC_TYPE_CONTROL)
        return false;

    fTask = owningTask;
    fOpenType = (uint32_t)type;
    fBufLifecycleLock = IOLockAlloc();
    fLock = IOLockAlloc();
    if (!fBufLifecycleLock || !fLock) {
        if (fLock) {
            IOLockFree(fLock);
            fLock = NULL;
        }
        if (fBufLifecycleLock) {
            IOLockFree(fBufLifecycleLock);
            fBufLifecycleLock = NULL;
        }
        return false;
    }
    return true;
}

bool
VirtioMetalUserClient::start(IOService *provider)
{
    if (!super::start(provider))
        return false;

    VirtioMetalDevice *dev = OSDynamicCast(VirtioMetalDevice, provider);
    if (!dev)
        return false;
    if (!dev->claimOwnerUid(kauth_getuid())) {
        IOLog("VirtioMetalUserClient: rejecting cross-UID GPU open (uid=%u)\n", (unsigned)kauth_getuid());
        return false;
    }
    dev->retain();

    if (fOpenType == KMTL_UC_TYPE_CONTROL || fOpenType == KMTL_UC_TYPE_SLOT_DEFERRED) {
        IOLockLock(fLock);
        fDevice = dev;
        fClientId = 0;
        fClientOpened = false;
        IOLockUnlock(fLock);
        return true;
    }

    uint32_t clientId = dev->allocClientId();

    struct kmtl_req_hdr req = {};
    struct kmtl_resp_hdr resp = {};
    req.magic     = KMTL_MAGIC;
    req.version   = KMTL_PROTO_VERSION;
    req.opcode    = KMTL_OP_CLIENT_OPEN;
    req.client_id = clientId;
    req.arg0      = 0;
    req.arg1      = 0;

    IOReturn ret = dev->submitRPC(&req, NULL, 0, &resp, NULL, 0);
    if (ret != kIOReturnSuccess || resp.status != KMTL_OK) {
        if (resp.status != KMTL_ERR_DEV_REMOVED && resp.status != KMTL_ERR_NOENT) {
            IOLog("VirtioMetalUserClient: CLIENT_OPEN failed (io=0x%x status=%d)\n", ret, resp.status);
        }
        dev->release();
        return false;
    }

    IOLockLock(fLock);
    fDevice = dev;
    fClientId = clientId;
    fSlotId = (uint32_t)resp.arg0;
    fSlotGeneration = (uint32_t)resp.arg1;
    fClientOpened = true;
    IOLockUnlock(fLock);
    return true;
}

void
VirtioMetalUserClient::closeClient()
{
    if (!fLock || !fBufLifecycleLock)
        return;

    VirtioMetalBufferEntry *oldBufs = NULL;
    uint32_t oldCount = 0;
    uint32_t oldCap = 0;
    VirtioMetalQuarantinedEntry *oldQuar = NULL;
    uint32_t oldQuarCount = 0;
    uint32_t oldQuarCap = 0;
    IOMemoryMap *oldCompMap = NULL;
    IOMemoryDescriptor *oldCompDesc = NULL;
    bool needCloseRpc = false;
    uint32_t clientId = 0;
    VirtioMetalDevice *dev = NULL;

    /* Hold fBufLifecycleLock across teardown so concurrent MAP/UNMAP/CREATE/DESTROY cannot race CLIENT_CLOSE. */
    IOLockLock(fBufLifecycleLock);
    IOLockLock(fLock);
    if (!fClosed) {
        fClosed = true;
        while (fActiveRpcCount > 0) {
            IOLockSleep(fLock, &fActiveRpcCount, THREAD_UNINT);
        }
        oldBufs = fBuffers;
        oldCount = fBufferCount;
        oldCap = fBufferCap;
        fBuffers = NULL;
        fBufferCount = 0;
        fBufferCap = 0;
        oldQuar = fQuarantine;
        oldQuarCount = fQuarantineCount;
        oldQuarCap = fQuarantineCap;
        fQuarantine = NULL;
        fQuarantineCount = 0;
        fQuarantineCap = 0;
        fPinnedBytes = 0;
        oldCompMap = fCompMap;
        oldCompDesc = fCompDesc;
        fCompMap = NULL;
        fCompDesc = NULL;
        fCompShmOffset = 0;
        fCompLen = 0;
        fCompSlotCount = 0;
        needCloseRpc = fClientOpened;
        fClientOpened = false;
        clientId = fClientId;
        dev = fDevice;
        if (dev)
            dev->retain();
    }
    IOLockUnlock(fLock);

    if (oldCompMap) {
        oldCompMap->unmap();
        oldCompMap->release();
    }
    if (oldCompDesc)
        oldCompDesc->release();

    if (oldBufs) {
        for (uint32_t i = 0; i < oldCount; i++) {
            if (oldBufs[i].isGuestPinned)
                continue;
            if (oldBufs[i].memMap) {
                oldBufs[i].memMap->unmap();
                oldBufs[i].memMap->release();
            }
            if (oldBufs[i].memDesc)
                oldBufs[i].memDesc->release();
        }
    }

    bool hostClosed = !needCloseRpc;
    if (needCloseRpc && dev) {
        struct kmtl_req_hdr req = {};
        struct kmtl_resp_hdr resp = {};
        req.magic     = KMTL_MAGIC;
        req.version   = KMTL_PROTO_VERSION;
        req.opcode    = KMTL_OP_CLIENT_CLOSE;
        req.client_id = clientId;
        IOReturn closeRet = dev->submitRPC(&req, NULL, 0, &resp, NULL, 0);
        hostClosed = (closeRet == kIOReturnSuccess && resp.status == KMTL_OK);
    }

    if (oldBufs) {
        for (uint32_t i = 0; i < oldCount; i++) {
            if (oldBufs[i].isGuestPinned && oldBufs[i].memDesc) {
                if (hostClosed) {
                    (void)oldBufs[i].memDesc->complete(kIODirectionInOut);
                    oldBufs[i].memDesc->release();
                } else if (dev) {
                    dev->adoptQuarantinedDescriptor(oldBufs[i].memDesc, oldBufs[i].alignedLen,
                                                    kIODirectionInOut);
                }
            }
        }
        IOFree(oldBufs, sizeof(VirtioMetalBufferEntry) * oldCap);
    }
    if (oldQuar) {
        for (uint32_t i = 0; i < oldQuarCount; i++) {
            if (!oldQuar[i].desc)
                continue;
            if (hostClosed && oldQuar[i].dir == kIODirectionInOut) {
                (void)oldQuar[i].desc->complete(oldQuar[i].dir);
                oldQuar[i].desc->release();
            } else if (dev) {
                dev->adoptQuarantinedDescriptor(oldQuar[i].desc, oldQuar[i].bytes, oldQuar[i].dir);
            }
        }
        IOFree(oldQuar, sizeof(VirtioMetalQuarantinedEntry) * oldQuarCap);
    }
    IOLockUnlock(fBufLifecycleLock);

    if (dev)
        dev->release();
}

IOReturn
VirtioMetalUserClient::clientClose()
{
    closeClient();
    if (!isInactive())
        terminate();
    return kIOReturnSuccess;
}

IOReturn
VirtioMetalUserClient::clientDied()
{
    return super::clientDied();
}

void
VirtioMetalUserClient::stop(IOService *provider)
{
    closeClient();
    VirtioMetalDevice *dev = NULL;
    if (fLock) {
        IOLockLock(fLock);
        dev = fDevice;
        fDevice = NULL;
        IOLockUnlock(fLock);
    } else {
        dev = fDevice;
        fDevice = NULL;
    }
    OSSafeReleaseNULL(dev);
    super::stop(provider);
}

void
VirtioMetalUserClient::free()
{
    closeClient();
    VirtioMetalDevice *dev = fDevice;
    fDevice = NULL;
    OSSafeReleaseNULL(dev);
    if (fLock) {
        IOLockFree(fLock);
        fLock = NULL;
    }
    if (fBufLifecycleLock) {
        IOLockFree(fBufLifecycleLock);
        fBufLifecycleLock = NULL;
    }
    super::free();
}

VirtioMetalBufferEntry *
VirtioMetalUserClient::findBufferLocked(uint64_t handle)
{
    for (uint32_t i = 0; i < fBufferCount; i++) {
        if (fBuffers[i].handle == handle)
            return &fBuffers[i];
    }
    return NULL;
}

bool
VirtioMetalUserClient::recordBufferLocked(uint64_t handle, uint64_t shmOffset, uint64_t alignedLen,
                                          IOMemoryDescriptor *pinnedDesc, bool isGuestPinned)
{
    if (fClosed || handle == 0 || fBufferCount >= KMTL_MAX_BUFFERS_PER_CLIENT)
        return false;
    if (findBufferLocked(handle) != NULL)
        return false;

    if (fBufferCount == fBufferCap) {
        uint32_t newCap = fBufferCap ? (fBufferCap * 2) : kInitialBufferCap;
        if (newCap > KMTL_MAX_BUFFERS_PER_CLIENT)
            newCap = KMTL_MAX_BUFFERS_PER_CLIENT;
        VirtioMetalBufferEntry *nb = (VirtioMetalBufferEntry *)IOMallocZero(sizeof(VirtioMetalBufferEntry) * newCap);
        if (!nb)
            return false;
        if (fBuffers) {
            memcpy(nb, fBuffers, sizeof(VirtioMetalBufferEntry) * fBufferCount);
            IOFree(fBuffers, sizeof(VirtioMetalBufferEntry) * fBufferCap);
        }
        fBuffers = nb;
        fBufferCap = newCap;
    }

    VirtioMetalBufferEntry *e = &fBuffers[fBufferCount++];
    e->handle        = handle;
    e->shmOffset     = shmOffset;
    e->alignedLen    = alignedLen;
    e->memDesc       = pinnedDesc;
    e->memMap        = NULL;
    e->isGuestPinned = isGuestPinned;
    if (isGuestPinned)
        fPinnedBytes += alignedLen;
    return true;
}

bool
VirtioMetalUserClient::removeBufferLocked(uint64_t handle,
                                          IOMemoryDescriptor **outDesc,
                                          IOMemoryMap **outMap,
                                          bool *outGuestPinned,
                                          uint64_t *outAlignedLen,
                                          bool refundQuota)
{
    if (outDesc)
        *outDesc = NULL;
    if (outMap)
        *outMap = NULL;
    if (outGuestPinned)
        *outGuestPinned = false;
    if (outAlignedLen)
        *outAlignedLen = 0;
    for (uint32_t i = 0; i < fBufferCount; i++) {
        if (fBuffers[i].handle == handle) {
            if (outDesc)
                *outDesc = fBuffers[i].memDesc;
            if (outMap)
                *outMap = fBuffers[i].memMap;
            if (outGuestPinned)
                *outGuestPinned = fBuffers[i].isGuestPinned;
            if (outAlignedLen)
                *outAlignedLen = fBuffers[i].alignedLen;
            if (fBuffers[i].isGuestPinned && refundQuota) {
                if (fPinnedBytes >= fBuffers[i].alignedLen)
                    fPinnedBytes -= fBuffers[i].alignedLen;
                else
                    fPinnedBytes = 0;
            }
            fBuffers[i] = fBuffers[fBufferCount - 1];
            bzero(&fBuffers[fBufferCount - 1], sizeof(VirtioMetalBufferEntry));
            fBufferCount--;
            return true;
        }
    }
    return false;
}

void
VirtioMetalUserClient::quarantineDescriptorLocked(IOMemoryDescriptor *desc,
                                                  uint64_t bytes,
                                                  IODirection dir,
                                                  bool addQuota)
{
    if (!desc)
        return;
    if (addQuota)
        fPinnedBytes += bytes;
    if (fQuarantineCount == fQuarantineCap) {
        uint32_t newCap = fQuarantineCap ? (fQuarantineCap * 2u) : 16u;
        if (newCap <= 65536u) {
            VirtioMetalQuarantinedEntry *nb = (VirtioMetalQuarantinedEntry *)IOMallocZero(
                sizeof(VirtioMetalQuarantinedEntry) * newCap);
            if (nb) {
                if (fQuarantine && fQuarantineCount > 0) {
                    memcpy(nb, fQuarantine, sizeof(VirtioMetalQuarantinedEntry) * fQuarantineCount);
                    IOFree(fQuarantine, sizeof(VirtioMetalQuarantinedEntry) * fQuarantineCap);
                }
                fQuarantine = nb;
                fQuarantineCap = newCap;
            }
        }
    }
    if (fQuarantineCount < fQuarantineCap) {
        fQuarantine[fQuarantineCount].desc  = desc;
        fQuarantine[fQuarantineCount].bytes = bytes;
        fQuarantine[fQuarantineCount].dir   = dir;
        fQuarantineCount++;
    }
}

IOReturn
VirtioMetalUserClient::externalMethod(uint32_t selector, IOExternalMethodArguments *args,
                                      IOExternalMethodDispatch *dispatch, OSObject *target,
                                      void *reference)
{
    (void)dispatch;
    (void)target;
    (void)reference;

    switch (selector) {
    case KMTL_UC_SELECTOR_RPC:
        return handleRPC(args);
    case KMTL_UC_SELECTOR_MAP_BUFFER:
    case KMTL_UC_SELECTOR_MAP_BUFFER_FILTERED:
        return handleMapBuffer(args);
    case KMTL_UC_SELECTOR_UNMAP_BUFFER:
        return handleUnmapBuffer(args);
    case KMTL_UC_SELECTOR_OPEN_SLOT:
    case KMTL_UC_SELECTOR_OPEN_SLOT_FILTERED:
        return handleOpenSlot(args);
    case KMTL_UC_SELECTOR_WAIT_TOPOLOGY:
    case KMTL_UC_SELECTOR_WAIT_TOPOLOGY_FILTERED:
        return handleWaitTopology(args);
    case KMTL_UC_SELECTOR_MAP_COMPLETION:
        return handleMapCompletion(args);
    case KMTL_UC_SELECTOR_CREATE_GUEST_BUFFER:
        return handleCreateGuestBuffer(args);
    default:
        return kIOReturnUnsupported;
    }
}

IOReturn
VirtioMetalUserClient::handleOpenSlot(IOExternalMethodArguments *args)
{
    if (!fLock || !fBufLifecycleLock || current_task() != fTask)
        return kIOReturnNotPermitted;
    if (fOpenType != KMTL_UC_TYPE_SLOT_DEFERRED)
        return kIOReturnUnsupported;
    if (!args || !args->scalarInput || args->scalarInputCount < 1)
        return kIOReturnBadArgument;

    uint64_t slotId64 = args->scalarInput[0];
    uint64_t expectedGen64 = (args->scalarInputCount >= 2) ? args->scalarInput[1] : 0ULL;
    uint64_t clientCaps = (args->scalarInputCount >= 3) ? args->scalarInput[2] : 0ULL;
    if (slotId64 > UINT32_MAX || expectedGen64 > UINT32_MAX)
        return kIOReturnBadArgument;

    IOLockLock(fBufLifecycleLock);
    IOLockLock(fLock);
    if (fClosed || !fDevice || fClientOpened) {
        IOLockUnlock(fLock);
        IOLockUnlock(fBufLifecycleLock);
        return fClientOpened ? kIOReturnExclusiveAccess : kIOReturnNotOpen;
    }
    VirtioMetalDevice *dev = fDevice;
    dev->retain();
    IOLockUnlock(fLock);

    uint32_t clientId = dev->allocClientId();
    struct kmtl_req_hdr req = {};
    struct kmtl_resp_hdr resp = {};
    req.magic     = KMTL_MAGIC;
    req.version   = KMTL_PROTO_VERSION;
    req.opcode    = KMTL_OP_CLIENT_OPEN;
    req.client_id = clientId;
    req.handle    = clientCaps;
    req.arg0      = slotId64;
    req.arg1      = expectedGen64;

    IOReturn ret = dev->submitRPC(&req, NULL, 0, &resp, NULL, 0);
    if (ret != kIOReturnSuccess) {
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        return ret;
    }
    if (resp.status != KMTL_OK) {
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        return (resp.status == KMTL_ERR_DEV_REMOVED || resp.status == KMTL_ERR_NOENT)
            ? kIOReturnNotAttached
            : kIOReturnIOError;
    }

    IOLockLock(fLock);
    if (fClosed) {
        IOLockUnlock(fLock);
        struct kmtl_req_hdr creq = {};
        struct kmtl_resp_hdr cresp = {};
        creq.magic     = KMTL_MAGIC;
        creq.version   = KMTL_PROTO_VERSION;
        creq.opcode    = KMTL_OP_CLIENT_CLOSE;
        creq.client_id = clientId;
        dev->submitRPC(&creq, NULL, 0, &cresp, NULL, 0);
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        return kIOReturnNotOpen;
    }
    fClientId = clientId;
    fSlotId = (uint32_t)resp.arg0;
    fSlotGeneration = (uint32_t)resp.arg1;
    fClientOpened = true;
    IOLockUnlock(fLock);
    IOLockUnlock(fBufLifecycleLock);
    dev->release();

    if (args->scalarOutput && args->scalarOutputCount >= 2) {
        args->scalarOutput[0] = resp.arg0;
        args->scalarOutput[1] = resp.arg1;
        args->scalarOutputCount = 2;
    }
    return kIOReturnSuccess;
}

IOReturn
VirtioMetalUserClient::handleWaitTopology(IOExternalMethodArguments *args)
{
    if (!fLock || current_task() != fTask)
        return kIOReturnNotPermitted;
    if (!args || !args->scalarInput || args->scalarInputCount < 2 ||
        !args->scalarOutput || args->scalarOutputCount < 2)
        return kIOReturnBadArgument;

    uint64_t lastEpoch = args->scalarInput[0];
    uint32_t timeoutMs = (args->scalarInput[1] > VirtioMetalDevice::kMaxTopoTimeoutMs)
        ? (uint32_t)VirtioMetalDevice::kMaxTopoTimeoutMs
        : (uint32_t)args->scalarInput[1];

    IOLockLock(fLock);
    VirtioMetalDevice *dev = (!fClosed && fDevice) ? fDevice : NULL;
    if (dev)
        dev->retain();
    IOLockUnlock(fLock);
    if (!dev)
        return kIOReturnNotOpen;

    uint64_t newEpoch = lastEpoch;
    uint32_t activeCount = 0;
    IOReturn ret = dev->waitForTopologyChange(lastEpoch, timeoutMs, &newEpoch, &activeCount);
    dev->release();

    args->scalarOutput[0] = newEpoch;
    args->scalarOutput[1] = (uint64_t)activeCount;
    args->scalarOutputCount = 2;
    return ret;
}

IOReturn
VirtioMetalUserClient::handleMapCompletion(IOExternalMethodArguments *args)
{
    if (!fLock || !fBufLifecycleLock || current_task() != fTask)
        return kIOReturnNotPermitted;
    if (fOpenType == KMTL_UC_TYPE_CONTROL)
        return kIOReturnNotPermitted;
    if (!args || !args->scalarOutput || args->scalarOutputCount < 2)
        return kIOReturnBadArgument;

    IOLockLock(fBufLifecycleLock);
    IOLockLock(fLock);
    if (fClosed || !fDevice || !fClientOpened) {
        IOLockUnlock(fLock);
        IOLockUnlock(fBufLifecycleLock);
        return kIOReturnNotOpen;
    }
    if (fCompMap) {
        args->scalarOutput[0] = (uint64_t)fCompMap->getAddress();
        args->scalarOutput[1] = (uint64_t)fCompMap->getSize();
        if (args->scalarOutputCount >= 3) {
            args->scalarOutput[2] = (uint64_t)fCompSlotCount;
            args->scalarOutputCount = 3;
        } else {
            args->scalarOutputCount = 2;
        }
        IOLockUnlock(fLock);
        IOLockUnlock(fBufLifecycleLock);
        return kIOReturnSuccess;
    }
    VirtioMetalDevice *dev = fDevice;
    uint32_t clientId = fClientId;
    dev->retain();
    IOLockUnlock(fLock);

    uint64_t shmPhys = dev->shmPhys();
    uint64_t shmLen = dev->shmLength();
    if (shmPhys == 0 || shmLen == 0) {
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        return kIOReturnUnsupported;
    }

    struct kmtl_req_hdr req = {};
    struct kmtl_resp_hdr resp = {};
    req.magic     = KMTL_MAGIC;
    req.version   = KMTL_PROTO_VERSION;
    req.opcode    = KMTL_OP_GET_COMPLETION_PAGE;
    req.client_id = clientId;

    IOReturn ret = dev->submitRPC(&req, NULL, 0, &resp, NULL, 0);
    if (ret != kIOReturnSuccess) {
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        return ret;
    }
    if (resp.status == KMTL_ERR_UNSUPP) {
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        return kIOReturnUnsupported;
    }
    if (resp.status != KMTL_OK) {
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        return (resp.status == KMTL_ERR_DEV_REMOVED) ? kIOReturnNotAttached : kIOReturnIOError;
    }

    uint64_t shmOffset = resp.arg0;
    uint64_t alignedLen = resp.arg1;
    uint32_t maxByLen = (uint32_t)(alignedLen / sizeof(struct kmtl_queue_completion));
    uint32_t slotCount = (resp.handle > 0 && resp.handle <= maxByLen)
        ? (uint32_t)resp.handle
        : maxByLen;
    if (slotCount > KMTL_MAX_COMPLETION_SLOTS)
        slotCount = KMTL_MAX_COMPLETION_SLOTS;

    bool valid = (alignedLen >= sizeof(struct kmtl_queue_completion) &&
                  slotCount > 0 &&
                  ((shmPhys + shmOffset) & PAGE_MASK) == 0 &&
                  (alignedLen & PAGE_MASK) == 0 &&
                  shmOffset <= shmLen &&
                  alignedLen <= shmLen - shmOffset);
    if (!valid) {
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        return kIOReturnBadArgument;
    }

    IOMemoryDescriptor *desc = IOMemoryDescriptor::withPhysicalAddress(
        (IOPhysicalAddress)(shmPhys + shmOffset),
        (IOByteCount)alignedLen,
        kIODirectionIn);
    if (!desc) {
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        return kIOReturnNoMemory;
    }

    /* Map read-only cacheable so guest userspace can never corrupt completion state. */
    IOMemoryMap *map = desc->createMappingInTask(
        fTask, 0, kIOMapAnywhere | kIOMapReadOnly | kIOMapCopybackCache);
    if (!map) {
        desc->release();
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        return kIOReturnVMError;
    }

    IOLockLock(fLock);
    if (fClosed) {
        IOLockUnlock(fLock);
        map->unmap();
        map->release();
        desc->release();
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        return kIOReturnNotOpen;
    }
    fCompDesc = desc;
    fCompMap = map;
    fCompShmOffset = shmOffset;
    fCompLen = alignedLen;
    fCompSlotCount = slotCount;
    args->scalarOutput[0] = (uint64_t)map->getAddress();
    args->scalarOutput[1] = (uint64_t)map->getSize();
    if (args->scalarOutputCount >= 3) {
        args->scalarOutput[2] = (uint64_t)slotCount;
        args->scalarOutputCount = 3;
    } else {
        args->scalarOutputCount = 2;
    }
    IOLockUnlock(fLock);
    IOLockUnlock(fBufLifecycleLock);
    dev->release();
    return kIOReturnSuccess;
}

IOReturn
VirtioMetalUserClient::handleMapBuffer(IOExternalMethodArguments *args)
{
    if (!fLock || !fBufLifecycleLock || current_task() != fTask)
        return kIOReturnNotPermitted;
    if (!args || !args->scalarInput || args->scalarInputCount < 1 ||
        !args->scalarOutput || args->scalarOutputCount < 2)
        return kIOReturnBadArgument;

    uint64_t handle = args->scalarInput[0];
    if (handle == 0)
        return kIOReturnBadArgument;

    IOLockLock(fBufLifecycleLock);
    IOLockLock(fLock);
    if (fClosed || !fDevice || !fClientOpened) {
        IOLockUnlock(fLock);
        IOLockUnlock(fBufLifecycleLock);
        return kIOReturnNotOpen;
    }
    VirtioMetalDevice *dev = fDevice;
    dev->retain();

    VirtioMetalBufferEntry *entry = findBufferLocked(handle);
    if (!entry) {
        IOLockUnlock(fLock);
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        return kIOReturnNotFound;
    }
    if (entry->shmOffset == KMTL_SHM_OFFSET_NONE || dev->shmPhys() == 0) {
        IOLockUnlock(fLock);
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        return kIOReturnUnsupported;
    }

    if (entry->memMap) {
        args->scalarOutput[0] = (uint64_t)entry->memMap->getAddress();
        args->scalarOutput[1] = (uint64_t)entry->memMap->getSize();
        args->scalarOutputCount = 2;
        IOLockUnlock(fLock);
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        return kIOReturnSuccess;
    }

    if (!entry->memDesc) {
        entry->memDesc = IOMemoryDescriptor::withPhysicalAddress(
            (IOPhysicalAddress)(dev->shmPhys() + entry->shmOffset),
            (IOByteCount)entry->alignedLen,
            kIODirectionInOut);
        if (!entry->memDesc) {
            IOLockUnlock(fLock);
            IOLockUnlock(fBufLifecycleLock);
            dev->release();
            return kIOReturnNoMemory;
        }
    }

    IOMemoryDescriptor *desc = entry->memDesc;
    desc->retain();
    IOLockUnlock(fLock);

    IOMemoryMap *map = desc->createMappingInTask(fTask, 0, kIOMapAnywhere | kIOMapCopybackCache);
    desc->release();
    if (!map) {
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        return kIOReturnVMError;
    }

    IOLockLock(fLock);
    VirtioMetalBufferEntry *recheck = fClosed ? NULL : findBufferLocked(handle);
    if (!recheck || recheck->memMap) {
        uint64_t addr = 0;
        uint64_t size = 0;
        bool ok = false;
        if (recheck && recheck->memMap) {
            addr = (uint64_t)recheck->memMap->getAddress();
            size = (uint64_t)recheck->memMap->getSize();
            ok = true;
        }
        IOLockUnlock(fLock);
        map->unmap();
        map->release();
        IOLockUnlock(fBufLifecycleLock);
        dev->release();
        if (ok) {
            args->scalarOutput[0] = addr;
            args->scalarOutput[1] = size;
            args->scalarOutputCount = 2;
            return kIOReturnSuccess;
        }
        return kIOReturnNotFound;
    }

    recheck->memMap = map;
    args->scalarOutput[0] = (uint64_t)map->getAddress();
    args->scalarOutput[1] = (uint64_t)map->getSize();
    args->scalarOutputCount = 2;
    IOLockUnlock(fLock);
    IOLockUnlock(fBufLifecycleLock);
    dev->release();
    return kIOReturnSuccess;
}

IOReturn
VirtioMetalUserClient::handleUnmapBuffer(IOExternalMethodArguments *args)
{
    if (!fLock || !fBufLifecycleLock || current_task() != fTask)
        return kIOReturnNotPermitted;
    if (!args || !args->scalarInput || args->scalarInputCount < 1)
        return kIOReturnBadArgument;

    uint64_t handle = args->scalarInput[0];
    if (handle == 0)
        return kIOReturnBadArgument;

    IOMemoryMap *oldMap = NULL;
    IOLockLock(fBufLifecycleLock);
    IOLockLock(fLock);
    if (!fClosed) {
        VirtioMetalBufferEntry *entry = findBufferLocked(handle);
        if (entry && entry->memMap) {
            oldMap = entry->memMap;
            entry->memMap = NULL;
        }
    }
    IOLockUnlock(fLock);
    if (oldMap) {
        oldMap->unmap();
        oldMap->release();
    }
    IOLockUnlock(fBufLifecycleLock);
    return kIOReturnSuccess;
}

IOReturn
VirtioMetalUserClient::handleRPC(IOExternalMethodArguments *args)
{
    if (!fLock || !fBufLifecycleLock)
        return kIOReturnNotReady;
    if (current_task() != fTask)
        return kIOReturnNotPermitted;
    if (!args || !args->structureInput || args->structureInputSize != sizeof(struct kmtl_uc_call))
        return kIOReturnBadArgument;
    if (!args->structureOutput || args->structureOutputSize < sizeof(struct kmtl_resp_hdr))
        return kIOReturnBadArgument;

    struct kmtl_uc_call call;
    memcpy(&call, args->structureInput, sizeof(call));

    if (!validateOpcodePayloadBounds(call.req.opcode, call.in_len, call.out_cap))
        return kIOReturnBadArgument;
    if ((call.in_len > 0 && call.in_ptr == 0) || (call.out_cap > 0 && call.out_ptr == 0))
        return kIOReturnBadArgument;

    bool isControlOpcode = (call.req.opcode == KMTL_OP_LIST_DEVICES ||
                            call.req.opcode == KMTL_OP_GET_DEVICE_INFO);
    if (fOpenType == KMTL_UC_TYPE_CONTROL && !isControlOpcode)
        return kIOReturnNotPermitted;

    bool isBufLifecycle = (call.req.opcode == KMTL_OP_CREATE_BUFFER ||
                           call.req.opcode == KMTL_OP_DESTROY_BUFFER);
    if (isBufLifecycle)
        IOLockLock(fBufLifecycleLock);

    VirtioMetalDevice *dev = NULL;
    uint32_t clientId = 0;
    bool opened = false;
    IOLockLock(fLock);
    if (!fClosed && fDevice) {
        dev = fDevice;
        dev->retain();
        clientId = fClientId;
        opened = fClientOpened;
        fActiveRpcCount++;
    }
    IOLockUnlock(fLock);

    if (!dev || (!isControlOpcode && !opened)) {
        if (dev) {
            IOLockLock(fLock);
            if (fActiveRpcCount > 0)
                fActiveRpcCount--;
            if (fActiveRpcCount == 0 && fClosed)
                IOLockWakeup(fLock, &fActiveRpcCount, /*oneThread=*/false);
            IOLockUnlock(fLock);
            dev->release();
        }
        if (isBufLifecycle)
            IOLockUnlock(fBufLifecycleLock);
        return kIOReturnNotOpen;
    }

    call.req.magic     = KMTL_MAGIC;
    call.req.version   = KMTL_PROTO_VERSION;
    call.req.client_id = clientId;

    bool inlineIn = (call.in_len > 0 && call.in_len <= VirtioMetalDevice::kMaxInlineInBytes);
    bool inlineOut = (call.out_cap > 0 && call.out_cap <= VirtioMetalDevice::kMaxInlineOutBytes);
    uint64_t wiredQuota = (inlineIn ? 0ULL : (uint64_t)call.in_len) +
                          (inlineOut ? 0ULL : (uint64_t)call.out_cap);
    bool reservedWired = false;
    IOMemoryDescriptor *inDesc = NULL;
    IOMemoryDescriptor *outDesc = NULL;
    bool inPrepared = false;
    bool outPrepared = false;
    bool dmaActive = false;
    IOReturn ret = kIOReturnSuccess;
    struct kmtl_resp_hdr resp = {};

    /* For DESTROY_BUFFER, verify handle ownership; keep guest-GPA pinned and quota charged
       until host RPC confirms KMTL_OK teardown. */
    IOMemoryDescriptor *deferredUnpinDesc = NULL;
    uint64_t deferredUnpinBytes = 0;
    if (call.req.opcode == KMTL_OP_DESTROY_BUFFER) {
        if (call.req.handle == 0) {
            ret = kIOReturnBadArgument;
            goto cleanup;
        }
        IOMemoryDescriptor *removedDesc = NULL;
        IOMemoryMap *removedMap = NULL;
        bool removedGuestPinned = false;
        uint64_t removedAlignedLen = 0;
        IOLockLock(fLock);
        bool found = removeBufferLocked(call.req.handle, &removedDesc, &removedMap,
                                        &removedGuestPinned, &removedAlignedLen,
                                        /*refundQuota=*/false);
        IOLockUnlock(fLock);
        if (!found) {
            ret = kIOReturnNotFound;
            goto cleanup;
        }
        if (removedGuestPinned) {
            deferredUnpinDesc = removedDesc;
            deferredUnpinBytes = removedAlignedLen;
        } else {
            if (removedMap) {
                removedMap->unmap();
                removedMap->release();
            }
            if (removedDesc)
                removedDesc->release();
        }
    }

    if (wiredQuota > 0) {
        if (!dev->tryReserveWiredBytes(wiredQuota)) {
            ret = kIOReturnNoMemory;
            goto cleanup;
        }
        reservedWired = true;
    }

    if (call.in_len > 0 && !inlineIn) {
        inDesc = IOMemoryDescriptor::withAddressRange(call.in_ptr, call.in_len, kIODirectionOut, current_task());
        if (!inDesc) {
            ret = kIOReturnVMError;
            goto cleanup;
        }
        if (inDesc->prepare(kIODirectionOut) != kIOReturnSuccess) {
            ret = kIOReturnVMError;
            goto cleanup;
        }
        inPrepared = true;
    }

    if (call.out_cap > 0 && !inlineOut) {
        outDesc = IOMemoryDescriptor::withAddressRange(call.out_ptr, call.out_cap, kIODirectionIn, current_task());
        if (!outDesc) {
            ret = kIOReturnVMError;
            goto cleanup;
        }
        if (outDesc->prepare(kIODirectionIn) != kIOReturnSuccess) {
            ret = kIOReturnVMError;
            goto cleanup;
        }
        outPrepared = true;
    }

    ret = dev->submitRPCInline(&call.req,
                               inlineIn ? call.in_ptr : 0ULL, call.in_len, inDesc,
                               &resp,
                               inlineOut ? call.out_ptr : 0ULL, call.out_cap, outDesc,
                               &dmaActive);
    if (deferredUnpinDesc) {
        if (ret == kIOReturnSuccess && resp.status == KMTL_OK) {
            (void)deferredUnpinDesc->complete(kIODirectionInOut);
            deferredUnpinDesc->release();
            IOLockLock(fLock);
            if (fPinnedBytes >= deferredUnpinBytes)
                fPinnedBytes -= deferredUnpinBytes;
            else
                fPinnedBytes = 0;
            IOLockUnlock(fLock);
        } else {
            IOLockLock(fLock);
            quarantineDescriptorLocked(deferredUnpinDesc, deferredUnpinBytes,
                                       kIODirectionInOut, /*addQuota=*/false);
            IOLockUnlock(fLock);
        }
        deferredUnpinDesc = NULL;
        deferredUnpinBytes = 0;
    }
    if (ret != kIOReturnSuccess)
        goto cleanup;

    if (call.req.opcode == KMTL_OP_CREATE_BUFFER && resp.status == KMTL_OK) {
        uint64_t shmPhys = dev->shmPhys();
        uint64_t shmLen = dev->shmLength();
        uint64_t shmOffset = resp.arg0;
        uint64_t alignedLen = resp.arg1;
        bool isPrivateZeroBar = (shmOffset == KMTL_SHM_OFFSET_NONE);
        bool valid = false;
        if (isPrivateZeroBar) {
            valid = (resp.handle != 0 && alignedLen > 0);
        } else {
            valid = (resp.handle != 0 &&
                     shmPhys != 0 &&
                     alignedLen > 0 &&
                     ((shmPhys + shmOffset) & PAGE_MASK) == 0 &&
                     (alignedLen & PAGE_MASK) == 0 &&
                     shmOffset <= shmLen &&
                     alignedLen <= shmLen - shmOffset);
        }
        bool recorded = false;
        if (valid) {
            IOLockLock(fLock);
            recorded = recordBufferLocked(resp.handle, shmOffset, alignedLen);
            IOLockUnlock(fLock);
        }
        if (!recorded) {
            IOLog("VirtioMetalUserClient: rejecting buffer handle=%llu off=0x%llx len=0x%llx (shmLen=0x%llx)\n",
                  resp.handle, shmOffset, alignedLen, shmLen);
            struct kmtl_req_hdr rollback = {};
            struct kmtl_resp_hdr rbResp = {};
            rollback.magic     = KMTL_MAGIC;
            rollback.version   = KMTL_PROTO_VERSION;
            rollback.opcode    = KMTL_OP_DESTROY_BUFFER;
            rollback.client_id = clientId;
            rollback.handle    = resp.handle;
            dev->submitRPC(&rollback, NULL, 0, &rbResp, NULL, 0);
            ret = valid ? kIOReturnNoMemory : kIOReturnBadArgument;
            goto cleanup;
        }
    }

    memcpy(args->structureOutput, &resp, sizeof(resp));
    args->structureOutputSize = sizeof(resp);
    ret = kIOReturnSuccess;

cleanup:
    if (!dmaActive) {
        if (outPrepared)
            outDesc->complete(kIODirectionIn);
        if (outDesc)
            outDesc->release();
        if (inPrepared)
            inDesc->complete(kIODirectionOut);
        if (inDesc)
            inDesc->release();
        if (reservedWired)
            dev->releaseWiredBytes(wiredQuota);
    }
    if (isBufLifecycle)
        IOLockUnlock(fBufLifecycleLock);
    IOLockLock(fLock);
    if (fActiveRpcCount > 0)
        fActiveRpcCount--;
    if (fActiveRpcCount == 0 && fClosed)
        IOLockWakeup(fLock, &fActiveRpcCount, /*oneThread=*/false);
    IOLockUnlock(fLock);
    dev->release();
    return ret;
}

IOReturn
VirtioMetalUserClient::handleCreateGuestBuffer(IOExternalMethodArguments *args)
{
    if (!fLock || !fBufLifecycleLock)
        return kIOReturnNotReady;
    if (current_task() != fTask || fOpenType == KMTL_UC_TYPE_CONTROL)
        return kIOReturnNotPermitted;
    if (!args || !args->structureInput ||
        args->structureInputSize != sizeof(struct kmtl_uc_create_guest_buf_req) ||
        !args->structureOutput || args->structureOutputSize < sizeof(struct kmtl_resp_hdr))
        return kIOReturnBadArgument;

    struct kmtl_uc_create_guest_buf_req ureq = {};
    memcpy(&ureq, args->structureInput, sizeof(ureq));
    if (ureq.flags != 0 || ureq.reserved != 0 || ureq.user_addr == 0 || ureq.length == 0)
        return kIOReturnBadArgument;

    uint32_t sm = (uint32_t)((ureq.options & KMTL_RESOURCE_STORAGE_MODE_MASK) >>
                             KMTL_RESOURCE_STORAGE_MODE_SHIFT);
    if (sm == KMTL_STORAGE_MODE_PRIVATE || sm == KMTL_STORAGE_MODE_MEMORYLESS)
        return kIOReturnBadArgument;

    uint64_t pageSize = (uint64_t)PAGE_SIZE;
    uint64_t pageMask = pageSize - 1ULL;
    if (ureq.user_addr > UINT64_MAX - ureq.length)
        return kIOReturnBadArgument;
    uint64_t alignedAddr = ureq.user_addr & ~pageMask;
    uint64_t rawEnd = ureq.user_addr + ureq.length;
    if (rawEnd > UINT64_MAX - pageMask)
        return kIOReturnBadArgument;
    uint64_t alignedEnd = (rawEnd + pageMask) & ~pageMask;
    uint64_t alignedLen = alignedEnd - alignedAddr;
    uint32_t pageOffset = (uint32_t)(ureq.user_addr - alignedAddr);

    const uint64_t kMaxClientPinned = 4ULL << 30;
    IOLockLock(fBufLifecycleLock);
    VirtioMetalDevice *dev = NULL;
    uint32_t clientId = 0;
    bool clientOpen = false;
    bool opened = false;
    bool quotaOk = false;
    IOLockLock(fLock);
    if (!fClosed && fDevice && fClientOpened) {
        clientOpen = true;
        quotaOk = (alignedLen <= kMaxClientPinned &&
                   fPinnedBytes <= kMaxClientPinned - alignedLen);
        if (quotaOk) {
            dev = fDevice;
            dev->retain();
            clientId = fClientId;
            opened = true;
            fActiveRpcCount++;
        }
    }
    IOLockUnlock(fLock);

    if (!opened) {
        IOLockUnlock(fBufLifecycleLock);
        return (clientOpen && !quotaOk) ? kIOReturnNoMemory : kIOReturnNotOpen;
    }

    IOReturn ret = kIOReturnSuccess;
    struct kmtl_resp_hdr resp = {};
    struct kmtl_gpu_address_resp vaResp = {};
    bool wantVA = (args->structureOutputSize >= sizeof(resp) + sizeof(vaResp));
    IOMemoryDescriptor *desc = IOMemoryDescriptor::withAddressRange(
        (mach_vm_address_t)alignedAddr, (mach_vm_size_t)alignedLen, kIODirectionInOut, fTask);
    bool prepared = false;
    uint8_t *payload = NULL;
    size_t payloadCap = 0;
    bool recorded = false;
    bool quarantineDesc = false;

    if (!desc) {
        ret = kIOReturnVMError;
    } else if (desc->prepare(kIODirectionInOut) != kIOReturnSuccess) {
        ret = kIOReturnVMError;
    } else {
        prepared = true;
        uint32_t maxPages = (uint32_t)(alignedLen / pageSize);
        if (maxPages > KMTL_MAX_GUEST_DMABUF_EXTENTS)
            maxPages = KMTL_MAX_GUEST_DMABUF_EXTENTS;
        uint32_t extCap = (maxPages < 64u) ? maxPages : 64u;
        payloadCap = sizeof(struct kmtl_create_buffer_guest_pages_req) +
                     (size_t)extCap * sizeof(struct kmtl_gpa_extent);
        payload = (uint8_t *)IOMalloc(payloadCap);
        if (!payload) {
            ret = kIOReturnNoMemory;
        } else {
            uint32_t extCount = 0;
            uint64_t off = 0;
            while (off < alignedLen) {
                IOByteCount segLen = 0;
                addr64_t segPa = desc->getPhysicalSegment((IOByteCount)off, &segLen, kIOMemoryMapperNone);
                if (segPa == 0 || segLen == 0) {
                    ret = kIOReturnVMError;
                    break;
                }
                if ((uint64_t)segLen > alignedLen - off)
                    segLen = (IOByteCount)(alignedLen - off);
                if ((segPa & pageMask) != 0 || ((uint64_t)segLen & pageMask) != 0) {
                    ret = kIOReturnBadArgument;
                    break;
                }
                struct kmtl_gpa_extent *exts = (struct kmtl_gpa_extent *)(
                    payload + sizeof(struct kmtl_create_buffer_guest_pages_req));
                if (extCount > 0 &&
                    exts[extCount - 1].gpa + exts[extCount - 1].len == (uint64_t)segPa) {
                    exts[extCount - 1].len += (uint64_t)segLen;
                } else {
                    if (extCount == extCap) {
                        if (extCap >= KMTL_MAX_GUEST_DMABUF_EXTENTS) {
                            ret = kIOReturnNoResources;
                            break;
                        }
                        uint32_t nextCap = extCap * 2u;
                        if (nextCap > KMTL_MAX_GUEST_DMABUF_EXTENTS)
                            nextCap = KMTL_MAX_GUEST_DMABUF_EXTENTS;
                        size_t nextBytes = sizeof(struct kmtl_create_buffer_guest_pages_req) +
                                           (size_t)nextCap * sizeof(struct kmtl_gpa_extent);
                        uint8_t *grown = (uint8_t *)IOMalloc(nextBytes);
                        if (!grown) {
                            ret = kIOReturnNoMemory;
                            break;
                        }
                        memcpy(grown, payload,
                               sizeof(struct kmtl_create_buffer_guest_pages_req) +
                               (size_t)extCount * sizeof(struct kmtl_gpa_extent));
                        IOFree(payload, payloadCap);
                        payload = grown;
                        payloadCap = nextBytes;
                        extCap = nextCap;
                        exts = (struct kmtl_gpa_extent *)(
                            payload + sizeof(struct kmtl_create_buffer_guest_pages_req));
                    }
                    exts[extCount].gpa = (uint64_t)segPa;
                    exts[extCount].len = (uint64_t)segLen;
                    extCount++;
                }
                off += (uint64_t)segLen;
            }

            if (ret == kIOReturnSuccess) {
                struct kmtl_create_buffer_guest_pages_req greq = {};
                greq.length       = ureq.length;
                greq.options      = ureq.options;
                greq.page_size    = (uint32_t)pageSize;
                greq.extent_count = extCount;
                greq.page_offset  = pageOffset;
                greq.reserved     = 0;
                memcpy(payload, &greq, sizeof(greq));

                uint32_t reqBytes = (uint32_t)(
                    sizeof(greq) + (size_t)extCount * sizeof(struct kmtl_gpa_extent));
                IOBufferMemoryDescriptor *payloadDesc =
                    IOBufferMemoryDescriptor::withOptions(kIODirectionOut, reqBytes, PAGE_SIZE);
                IOBufferMemoryDescriptor *vaDesc = wantVA
                    ? IOBufferMemoryDescriptor::withOptions(
                          kIODirectionIn, sizeof(vaResp), PAGE_SIZE)
                    : NULL;
                bool payloadPrepared = false;
                bool vaPrepared = false;
                if (!payloadDesc || (wantVA && !vaDesc)) {
                    if (payloadDesc) payloadDesc->release();
                    if (vaDesc) vaDesc->release();
                    ret = kIOReturnNoMemory;
                } else {
                    payloadPrepared = (payloadDesc->prepare(kIODirectionOut) == kIOReturnSuccess);
                    vaPrepared = (!vaDesc || vaDesc->prepare(kIODirectionIn) == kIOReturnSuccess);
                    if (!payloadPrepared || !vaPrepared) {
                        if (payloadPrepared)
                            (void)payloadDesc->complete(kIODirectionOut);
                        payloadDesc->release();
                        if (vaDesc) {
                            if (vaPrepared)
                                (void)vaDesc->complete(kIODirectionIn);
                            vaDesc->release();
                        }
                        ret = kIOReturnVMError;
                    }
                }
                if (ret == kIOReturnSuccess) {
                    memcpy(payloadDesc->getBytesNoCopy(), payload, reqBytes);
                    if (vaDesc)
                        memset(vaDesc->getBytesNoCopy(), 0, sizeof(vaResp));
                    struct kmtl_req_hdr req = {};
                    req.magic     = KMTL_MAGIC;
                    req.version   = KMTL_PROTO_VERSION;
                    req.opcode    = KMTL_OP_CREATE_BUFFER_GUEST_PAGES;
                    req.client_id = clientId;
                    bool dmaActive = false;
                    ret = dev->submitRPC(&req, payloadDesc, reqBytes, &resp,
                                         vaDesc, vaDesc ? (uint32_t)sizeof(vaResp) : 0u,
                                         &dmaActive);
                    if (dmaActive) {
                        IOLockLock(fLock);
                        quarantineDescriptorLocked(payloadDesc, 0, kIODirectionOut, /*addQuota=*/false);
                        if (vaDesc)
                            quarantineDescriptorLocked(vaDesc, 0, kIODirectionIn, /*addQuota=*/false);
                        IOLockUnlock(fLock);
                    } else {
                        if (vaDesc && ret == kIOReturnSuccess &&
                            resp.status == KMTL_OK && resp.extra_len >= sizeof(vaResp)) {
                            memcpy(&vaResp, vaDesc->getBytesNoCopy(), sizeof(vaResp));
                        }
                        (void)payloadDesc->complete(kIODirectionOut);
                        payloadDesc->release();
                        if (vaDesc) {
                            (void)vaDesc->complete(kIODirectionIn);
                            vaDesc->release();
                        }
                    }
                    if (ret != kIOReturnSuccess) {
                        /* Only quarantine if request may have reached the host device. */
                        if (dmaActive || ret == kIOReturnIOError || ret == kIOReturnTimeout)
                            quarantineDesc = true;
                    } else if (resp.status == KMTL_OK) {
                        if (resp.handle != 0 && resp.arg0 == KMTL_SHM_OFFSET_NONE) {
                            IOLockLock(fLock);
                            recorded = recordBufferLocked(resp.handle, KMTL_SHM_OFFSET_NONE,
                                                          alignedLen, desc, true);
                            IOLockUnlock(fLock);
                        }
                        if (!recorded) {
                            if (resp.handle != 0) {
                                struct kmtl_req_hdr rb = {};
                                struct kmtl_resp_hdr rbResp = {};
                                rb.magic     = KMTL_MAGIC;
                                rb.version   = KMTL_PROTO_VERSION;
                                rb.opcode    = KMTL_OP_DESTROY_BUFFER;
                                rb.client_id = clientId;
                                rb.handle    = resp.handle;
                                IOReturn rbRet = dev->submitRPC(&rb, NULL, 0, &rbResp, NULL, 0);
                                if (rbRet != kIOReturnSuccess || rbResp.status != KMTL_OK)
                                    quarantineDesc = true;
                            }
                            ret = (resp.handle != 0) ? kIOReturnNoMemory : kIOReturnBadArgument;
                        }
                    }
                }
            }
        }
    }

    if (payload)
        IOFree(payload, payloadCap);
    if (!recorded && desc) {
        if (quarantineDesc) {
            IOLockLock(fLock);
            quarantineDescriptorLocked(desc, alignedLen, kIODirectionInOut, /*addQuota=*/true);
            IOLockUnlock(fLock);
        } else {
            if (prepared)
                (void)desc->complete(kIODirectionInOut);
            desc->release();
        }
    }

    if (ret == kIOReturnSuccess) {
        memcpy(args->structureOutput, &resp, sizeof(resp));
        if (wantVA) {
            memcpy((uint8_t *)args->structureOutput + sizeof(resp), &vaResp, sizeof(vaResp));
            args->structureOutputSize = sizeof(resp) + sizeof(vaResp);
        } else {
            args->structureOutputSize = sizeof(resp);
        }
    }

    IOLockUnlock(fBufLifecycleLock);
    IOLockLock(fLock);
    if (fActiveRpcCount > 0)
        fActiveRpcCount--;
    if (fActiveRpcCount == 0 && fClosed)
        IOLockWakeup(fLock, &fActiveRpcCount, /*oneThread=*/false);
    IOLockUnlock(fLock);
    dev->release();
    return ret;
}

IOReturn
VirtioMetalUserClient::clientMemoryForType(UInt32 type, IOOptionBits *options,
                                           IOMemoryDescriptor **memory)
{
    (void)type;
    (void)options;
    (void)memory;
    /* Mapping is restricted to KMTL_UC_SELECTOR_MAP_BUFFER so foreign tasks cannot circumvent tracking. */
    return kIOReturnUnsupported;
}
