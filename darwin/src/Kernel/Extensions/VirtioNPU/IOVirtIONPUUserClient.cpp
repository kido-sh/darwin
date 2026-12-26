/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "IOVirtIONPUUserClient.h"
#include <IOKit/IOLib.h>
#include <kern/task.h>
#include <sys/kauth.h>
#include <sys/systm.h>

#define super IOUserClient
OSDefineMetaClassAndStructors(IOVirtIONPUUserClient, IOUserClient)

bool
IOVirtIONPUUserClient::initWithTask(task_t owningTask, void *securityToken, UInt32 type)
{
    if (!super::initWithTask(owningTask, securityToken, type))
        return false;

    if (type != KNPU_UC_TYPE_DEFAULT && type != KNPU_UC_TYPE_CONTROL)
        return false;

    fTask = owningTask;
    fOpenType = (uint32_t)type;
    fLifecycleLock = IOLockAlloc();
    fLock = IOLockAlloc();
    if (!fLifecycleLock || !fLock) {
        if (fLock) {
            IOLockFree(fLock);
            fLock = NULL;
        }
        if (fLifecycleLock) {
            IOLockFree(fLifecycleLock);
            fLifecycleLock = NULL;
        }
        return false;
    }
    return true;
}

bool
IOVirtIONPUUserClient::start(IOService *provider)
{
    if (!super::start(provider))
        return false;

    IOVirtIONPU *dev = OSDynamicCast(IOVirtIONPU, provider);
    if (!dev)
        return false;

    bool isDefault = (fOpenType == KNPU_UC_TYPE_DEFAULT);
    if (!dev->claimOwnerUid(kauth_getuid(), isDefault)) {
        IOLog("IOVirtIONPUUserClient: rejecting cross-UID NPU open (uid=%u)\n",
              (unsigned)kauth_getuid());
        return false;
    }
    dev->retain();

    if (!isDefault) {
        IOLockLock(fLock);
        fDevice = dev;
        fClientId = 0;
        fClientOpened = false;
        IOLockUnlock(fLock);
        return true;
    }

    uint32_t clientId = dev->allocClientId();

    struct knpu_req_hdr req = {};
    struct knpu_resp_hdr resp = {};
    req.magic     = KNPU_MAGIC;
    req.version   = KNPU_PROTO_VERSION;
    req.opcode    = KNPU_OP_CLIENT_OPEN;
    req.client_id = clientId;
    req.arg0      = dev->shmLength();
    req.arg1      = 0u; /* Never set KNPU_OPEN_ATTACH_SHM from guest. */

    IOReturn ret = dev->submitRPC(&req, NULL, 0, &resp, NULL, 0);
    if (ret != kIOReturnSuccess || resp.status != KNPU_OK) {
        IOLog("IOVirtIONPUUserClient: CLIENT_OPEN failed (io=0x%x status=%d)\n",
              ret, resp.status);
        dev->release();
        return false;
    }

    IOLockLock(fLock);
    fDevice = dev;
    fClientId = clientId;
    fLastSubmittedSeq = 0;
    fClientOpened = true;
    IOLockUnlock(fLock);
    return true;
}

void
IOVirtIONPUUserClient::closeClient()
{
    if (!fLock || !fLifecycleLock)
        return;

    bool needCloseRpc = false;
    uint32_t clientId = 0;
    IOVirtIONPU *dev = NULL;

    /* Hold fLifecycleLock across teardown so concurrent submits cannot race CLIENT_CLOSE. */
    IOLockLock(fLifecycleLock);
    IOLockLock(fLock);
    if (!fClosed) {
        fClosed = true;
        while (fActiveRpcCount > 0) {
            IOLockSleep(fLock, &fActiveRpcCount, THREAD_UNINT);
        }
        needCloseRpc = fClientOpened;
        fClientOpened = false;
        clientId = fClientId;
        dev = fDevice;
        if (dev)
            dev->retain();
    }
    IOLockUnlock(fLock);

    if (needCloseRpc && dev) {
        struct knpu_req_hdr req = {};
        struct knpu_resp_hdr resp = {};
        req.magic     = KNPU_MAGIC;
        req.version   = KNPU_PROTO_VERSION;
        req.opcode    = KNPU_OP_CLIENT_CLOSE;
        req.client_id = clientId;
        dev->submitRPC(&req, NULL, 0, &resp, NULL, 0);
    }
    IOLockUnlock(fLifecycleLock);

    if (dev)
        dev->release();
}

IOReturn
IOVirtIONPUUserClient::clientClose()
{
    closeClient();
    if (!isInactive())
        terminate();
    return kIOReturnSuccess;
}

IOReturn
IOVirtIONPUUserClient::clientDied()
{
    return super::clientDied();
}

void
IOVirtIONPUUserClient::stop(IOService *provider)
{
    closeClient();
    IOVirtIONPU *dev = NULL;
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
IOVirtIONPUUserClient::free()
{
    closeClient();
    IOVirtIONPU *dev = fDevice;
    fDevice = NULL;
    OSSafeReleaseNULL(dev);
    if (fLock) {
        IOLockFree(fLock);
        fLock = NULL;
    }
    if (fLifecycleLock) {
        IOLockFree(fLifecycleLock);
        fLifecycleLock = NULL;
    }
    super::free();
}

IOReturn
IOVirtIONPUUserClient::externalMethod(uint32_t selector, IOExternalMethodArguments *args,
                                      IOExternalMethodDispatch *dispatch, OSObject *target,
                                      void *reference)
{
    (void)dispatch;
    (void)target;
    (void)reference;

    switch (selector) {
    case KNPU_UC_SEL_GET_DEVICE_INFO:
        return handleGetDeviceInfo(args);
    case KNPU_UC_SEL_SUBMIT_SYNC:
        return handleSubmit(args, false);
    case KNPU_UC_SEL_SUBMIT_ASYNC:
        return handleSubmit(args, true);
    case KNPU_UC_SEL_POLL_COMPLETION:
        return handlePollCompletion(args);
    default:
        return kIOReturnUnsupported;
    }
}

IOReturn
IOVirtIONPUUserClient::handleGetDeviceInfo(IOExternalMethodArguments *args)
{
    if (!fLock || current_task() != fTask)
        return kIOReturnNotPermitted;
    if (!args || !args->structureOutput ||
        args->structureOutputSize < sizeof(struct knpu_uc_dev_info))
        return kIOReturnBadArgument;

    IOLockLock(fLock);
    IOVirtIONPU *dev = (!fClosed && fDevice) ? fDevice : NULL;
    uint32_t clientId = fClientId;
    if (dev)
        dev->retain();
    IOLockUnlock(fLock);
    if (!dev)
        return kIOReturnNotOpen;

    struct knpu_uc_dev_info info = {};
    info.cfg             = dev->deviceConfig();
    info.shm_length      = dev->shmLength();
    info.host_page_size  = dev->hostPageSize();
    info.client_id       = clientId;
    info.max_queue_depth = dev->maxQueueDepth();
    info.flags           = dev->deviceInfoFlags();
    dev->release();

    memcpy(args->structureOutput, &info, sizeof(info));
    args->structureOutputSize = sizeof(info);
    return kIOReturnSuccess;
}

IOReturn
IOVirtIONPUUserClient::validateUserPayload(const struct knpu_uc_call *call,
                                           bool asyncMode,
                                           uint64_t shmLen,
                                           uint32_t pageSize,
                                           uint64_t *outAllocBytes)
{
    if (outAllocBytes)
        *outAllocBytes = 0u;
    switch (call->req.opcode) {
    case KNPU_OP_ALLOC_TENSOR: {
        struct knpu_tensor_desc desc;
        if (copyin((user_addr_t)call->in_ptr, &desc, sizeof(desc)) != 0)
            return kIOReturnVMError;
        if (!knpu_uc_validate_tensor_alloc_req(&desc, shmLen, pageSize))
            return kIOReturnBadArgument;
        if (outAllocBytes)
            *outAllocBytes = desc.byte_size;
        return kIOReturnSuccess;
    }
    case KNPU_OP_LOAD_MODEL: {
        struct knpu_load_model_req lreq;
        if (copyin((user_addr_t)call->in_ptr, &lreq, sizeof(lreq)) != 0)
            return kIOReturnVMError;
        if (!knpu_uc_validate_load_model_req(&lreq, call->in_len, shmLen, pageSize))
            return kIOReturnBadArgument;
        return kIOReturnSuccess;
    }
    case KNPU_OP_INFER: {
        struct knpu_infer_req ireq;
        if (copyin((user_addr_t)call->in_ptr, &ireq, sizeof(ireq)) != 0)
            return kIOReturnVMError;
        if (!knpu_uc_validate_infer_req(&ireq, call->in_len, asyncMode))
            return kIOReturnBadArgument;
        return kIOReturnSuccess;
    }
    default:
        return kIOReturnSuccess;
    }
}

IOReturn
IOVirtIONPUUserClient::handleSubmit(IOExternalMethodArguments *args, bool asyncMode)
{
    if (!fLock || !fLifecycleLock)
        return kIOReturnNotReady;
    if (current_task() != fTask)
        return kIOReturnNotPermitted;
    if (!args || !args->structureInput ||
        args->structureInputSize != sizeof(struct knpu_uc_call))
        return kIOReturnBadArgument;
    if (!args->structureOutput ||
        args->structureOutputSize < sizeof(struct knpu_resp_hdr))
        return kIOReturnBadArgument;

    struct knpu_uc_call call;
    memcpy(&call, args->structureInput, sizeof(call));

    if (!knpu_uc_validate_opcode_bounds(call.req.opcode, call.in_len, call.out_cap, asyncMode))
        return kIOReturnBadArgument;
    if ((call.in_len > 0 && call.in_ptr == 0) || (call.out_cap > 0 && call.out_ptr == 0))
        return kIOReturnBadArgument;

    bool isControlOpcode = (!asyncMode &&
                            (call.req.opcode == KNPU_OP_QUERY_CAPS ||
                             call.req.opcode == KNPU_OP_TELEMETRY));
    if (fOpenType == KNPU_UC_TYPE_CONTROL && !isControlOpcode)
        return kIOReturnNotPermitted;

    IOVirtIONPU *dev = NULL;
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
                IOLockWakeup(fLock, &fActiveRpcCount, false);
            IOLockUnlock(fLock);
            dev->release();
        }
        return kIOReturnNotOpen;
    }

    uint64_t allocBytes = 0u;
    IOReturn ret = validateUserPayload(&call, asyncMode, dev->shmLength(),
                                       dev->hostPageSize(), &allocBytes);
    if (ret != kIOReturnSuccess)
        goto finish_rpc;

    /* Enforce bounded async inflight queue depth before submitting to VQ0. */
    if (asyncMode) {
        struct knpu_comp_slot cslot;
        if (dev->readCompletionSlot(&cslot)) {
            IOLockLock(fLock);
            uint64_t pending = (fLastSubmittedSeq > cslot.completed_seq)
                                   ? (fLastSubmittedSeq - cslot.completed_seq)
                                   : 0u;
            IOLockUnlock(fLock);
            if (pending >= (uint64_t)dev->maxQueueDepth()) {
                ret = kIOReturnNoResources;
                goto finish_rpc;
            }
        }
    }

    call.req.magic     = KNPU_MAGIC;
    call.req.version   = KNPU_PROTO_VERSION;
    call.req.client_id = clientId;

    {
        bool inlineIn = (call.in_len > 0 && call.in_len <= IOVirtIONPU::kMaxInlineInBytes);
        bool inlineOut = (call.out_cap > 0 && call.out_cap <= IOVirtIONPU::kMaxInlineOutBytes);
        uint64_t wiredQuota = (inlineIn ? 0ULL : (uint64_t)call.in_len) +
                              (inlineOut ? 0ULL : (uint64_t)call.out_cap);
        bool reservedWired = false;
        IOMemoryDescriptor *inDesc = NULL;
        IOMemoryDescriptor *outDesc = NULL;
        bool inPrepared = false;
        bool outPrepared = false;
        bool dmaActive = false;
        struct knpu_resp_hdr resp = {};

        if (wiredQuota > 0) {
            if (!dev->tryReserveWiredBytes(wiredQuota)) {
                ret = kIOReturnNoMemory;
                goto cleanup_io;
            }
            reservedWired = true;
        }

        if (call.in_len > 0 && !inlineIn) {
            inDesc = IOMemoryDescriptor::withAddressRange(
                call.in_ptr, call.in_len, kIODirectionOut, current_task());
            if (!inDesc || inDesc->prepare(kIODirectionOut) != kIOReturnSuccess) {
                ret = kIOReturnVMError;
                goto cleanup_io;
            }
            inPrepared = true;
        }

        if (call.out_cap > 0 && !inlineOut) {
            outDesc = IOMemoryDescriptor::withAddressRange(
                call.out_ptr, call.out_cap, kIODirectionIn, current_task());
            if (!outDesc || outDesc->prepare(kIODirectionIn) != kIOReturnSuccess) {
                ret = kIOReturnVMError;
                goto cleanup_io;
            }
            outPrepared = true;
        }

        ret = dev->submitRPCInline(&call.req,
                                   inlineIn ? call.in_ptr : 0ULL, call.in_len, inDesc,
                                   &resp,
                                   inlineOut ? call.out_ptr : 0ULL, call.out_cap, outDesc,
                                   &dmaActive);
        if (ret != kIOReturnSuccess)
            goto cleanup_io;

        /* Validate host-returned BAR4 offset + length on ALLOC_TENSOR to prevent page-0 / OOB aliasing. */
        if (call.req.opcode == KNPU_OP_ALLOC_TENSOR && resp.status == KNPU_OK) {
            uint64_t shmOff = resp.arg0;
            bool ok = (resp.handle != 0u &&
                       knpu_uc_validate_shm_range(shmOff, allocBytes,
                                                  dev->shmLength(),
                                                  dev->hostPageSize(), false) &&
                       (shmOff & ((uint64_t)dev->hostPageSize() - 1u)) == 0u);
            if (!ok) {
                IOLog("IOVirtIONPUUserClient: rejecting invalid tensor alloc handle=%llu off=0x%llx\n",
                      resp.handle, shmOff);
                struct knpu_req_hdr rollback = {};
                struct knpu_resp_hdr rbResp = {};
                rollback.magic     = KNPU_MAGIC;
                rollback.version   = KNPU_PROTO_VERSION;
                rollback.opcode    = KNPU_OP_FREE_TENSOR;
                rollback.client_id = clientId;
                rollback.handle    = resp.handle;
                dev->submitRPC(&rollback, NULL, 0, &rbResp, NULL, 0);
                ret = kIOReturnBadArgument;
                goto cleanup_io;
            }
        }

        if (asyncMode && resp.status == KNPU_OK && call.out_ptr != 0 &&
            call.out_cap >= sizeof(struct knpu_infer_resp) &&
            resp.extra_len >= sizeof(struct knpu_infer_resp)) {
            struct knpu_infer_resp iresp = {};
            if (copyin((user_addr_t)call.out_ptr, &iresp, sizeof(iresp)) == 0 &&
                iresp.fence_seq > 0) {
                IOLockLock(fLock);
                if (iresp.fence_seq > fLastSubmittedSeq)
                    fLastSubmittedSeq = iresp.fence_seq;
                IOLockUnlock(fLock);
            }
        }

        memcpy(args->structureOutput, &resp, sizeof(resp));
        args->structureOutputSize = sizeof(resp);
        ret = kIOReturnSuccess;

    cleanup_io:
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
    }

finish_rpc:
    IOLockLock(fLock);
    if (fActiveRpcCount > 0)
        fActiveRpcCount--;
    if (fActiveRpcCount == 0 && fClosed)
        IOLockWakeup(fLock, &fActiveRpcCount, false);
    IOLockUnlock(fLock);
    dev->release();
    return ret;
}

IOReturn
IOVirtIONPUUserClient::handlePollCompletion(IOExternalMethodArguments *args)
{
    if (!fLock || current_task() != fTask)
        return kIOReturnNotPermitted;
    if (fOpenType != KNPU_UC_TYPE_DEFAULT)
        return kIOReturnNotPermitted;
    if (!args || !args->structureOutput ||
        args->structureOutputSize < sizeof(struct knpu_uc_poll_out))
        return kIOReturnBadArgument;

    uint64_t targetSeq = (args->scalarInput && args->scalarInputCount >= 1)
                             ? args->scalarInput[0]
                             : 0u;
    uint64_t timeoutMs = (args->scalarInput && args->scalarInputCount >= 2)
                             ? args->scalarInput[1]
                             : 0u;
    if (timeoutMs > KNPU_UC_MAX_WAIT_MS)
        timeoutMs = KNPU_UC_MAX_WAIT_MS;

    IOVirtIONPU *dev = NULL;
    uint32_t clientId = 0;
    IOLockLock(fLock);
    if (!fClosed && fDevice && fClientOpened) {
        dev = fDevice;
        dev->retain();
        clientId = fClientId;
        fActiveRpcCount++;
    }
    IOLockUnlock(fLock);
    if (!dev)
        return kIOReturnNotOpen;

    struct knpu_uc_poll_out out = {};
    out.wait_status = KNPU_OK;

    bool haveSlot = dev->readCompletionSlot(&out.slot);
    if (targetSeq > 0 && timeoutMs > 0 && (!haveSlot || out.slot.completed_seq < targetSeq)) {
        struct knpu_req_hdr req = {};
        struct knpu_resp_hdr resp = {};
        req.magic     = KNPU_MAGIC;
        req.version   = KNPU_PROTO_VERSION;
        req.opcode    = KNPU_OP_WAIT_FENCE;
        req.client_id = clientId;
        req.arg0      = targetSeq;
        req.arg1      = timeoutMs;
        IOReturn ioRet = dev->submitRPC(&req, NULL, 0, &resp, NULL, 0);
        if (ioRet == kIOReturnSuccess) {
            out.wait_status = resp.status;
        } else {
            out.wait_status = KNPU_ERR_IO;
        }
        (void)dev->readCompletionSlot(&out.slot);
    }

    memcpy(args->structureOutput, &out, sizeof(out));
    args->structureOutputSize = sizeof(out);

    IOLockLock(fLock);
    if (fActiveRpcCount > 0)
        fActiveRpcCount--;
    if (fActiveRpcCount == 0 && fClosed)
        IOLockWakeup(fLock, &fActiveRpcCount, false);
    IOLockUnlock(fLock);
    dev->release();
    return kIOReturnSuccess;
}

IOReturn
IOVirtIONPUUserClient::clientMemoryForType(UInt32 type, IOOptionBits *options,
                                           IOMemoryDescriptor **memory)
{
    if (!fLock || !options || !memory)
        return kIOReturnBadArgument;
    if (current_task() != fTask)
        return kIOReturnNotPermitted;
    if (fOpenType != KNPU_UC_TYPE_DEFAULT)
        return kIOReturnNotPermitted;

    IOLockLock(fLock);
    IOVirtIONPU *dev = (!fClosed && fDevice && fClientOpened) ? fDevice : NULL;
    if (dev)
        dev->retain();
    IOLockUnlock(fLock);
    if (!dev)
        return kIOReturnNotOpen;

    uint64_t shmPhys = dev->shmPhys();
    uint64_t shmLen = dev->shmLength();
    uint32_t pageSize = dev->hostPageSize();
    dev->release();

    if (!knpu_uc_validate_bar4_aperture(shmPhys, shmLen, pageSize))
        return kIOReturnNotReady;

    uint64_t mapPhys = 0;
    uint64_t mapLen = 0;
    IODirection dir = kIODirectionIn;
    IOOptionBits mapOpts = kIOMapAnywhere | kIOMapWriteCombineCache;

    switch (type) {
    case KNPU_UC_MEM_COMP_PAGE:
        if (!knpu_uc_validate_comp_page(shmPhys, shmLen, pageSize))
            return kIOReturnBadArgument;
        mapPhys = shmPhys;
        mapLen  = (uint64_t)pageSize;
        dir     = kIODirectionIn;
        /* Strictly read-only + Write-Combine (ARM64 Normal-NC) so userspace cannot corrupt page 0. */
        mapOpts = kIOMapAnywhere | kIOMapReadOnly | kIOMapWriteCombineCache;
        break;

    case KNPU_UC_MEM_SHM_DATA:
        /* Exclude page 0 from writable data aperture via MMU bounds. */
        mapPhys = shmPhys + (uint64_t)pageSize;
        mapLen  = shmLen - (uint64_t)pageSize;
        dir     = kIODirectionInOut;
        mapOpts = kIOMapAnywhere | kIOMapWriteCombineCache;
        break;

    default:
        return kIOReturnUnsupported;
    }

    IOMemoryDescriptor *desc = IOMemoryDescriptor::withPhysicalAddress(
        (IOPhysicalAddress)mapPhys, (IOByteCount)mapLen, dir);
    if (!desc)
        return kIOReturnNoMemory;

    *options = mapOpts;
    *memory = desc;
    return kIOReturnSuccess;
}
