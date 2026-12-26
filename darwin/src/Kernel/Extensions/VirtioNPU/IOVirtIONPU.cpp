/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "IOVirtIONPU.h"
#include <IOKit/IOLib.h>
#include <kern/clock.h>
#include <libkern/OSByteOrder.h>
#include <sys/systm.h>

#define super IOService
OSDefineMetaClassAndStructors(IOVirtIONPU, IOService)

enum {
    kCmdQueueIndex    = 0,
    kCmdQueueMaxSize  = 128,
    kMinQueueSize     = 4,
    kMaxSlots         = KNPU_MAX_INFLIGHT,
    kSlotBytes        = 4096,
    kReqOff           = 0,
    kRespOff          = 64,
    kInlineInOff      = 128,
    kInlineInBytes    = IOVirtIONPU::kMaxInlineInBytes,
    kInlineOutOff     = kInlineInOff + kInlineInBytes,
    kInlineOutBytes   = IOVirtIONPU::kMaxInlineOutBytes,
    kTableOff         = kInlineOutOff + kInlineOutBytes,
    kTableBytes       = kSlotBytes - kTableOff,
    kInlineTableDescs = kTableBytes / sizeof(VRingDesc),
    kRpcTimeoutMs     = 60000,
    kWaitSliceMs      = 50,
    kSpinUs           = 60,
    kSlowSpinUs       = 10,
    kNsPerUs          = 1000u,
    kAvailNoInterrupt = 1,
    kIsrQueueBit      = 1u,
    kIsrConfigBit     = 2u,
    kMaxIndirectDescs = 0xFFFFu,
    kMaxSegBytes      = 0x40000000u,
    kMaxWiredBytes    = 256u * 1024u * 1024u,
};

struct IOVirtIONPUSlot {
    struct knpu_req_hdr *req;
    struct knpu_resp_hdr *resp;
    uint8_t *inlineIn;
    uint8_t *inlineOut;
    VRingDesc *table;
    uint64_t reqPhys;
    uint64_t respPhys;
    uint64_t inlineInPhys;
    uint64_t inlineOutPhys;
    uint64_t tablePhys;
    IOVirtIONPUSlot *next;
    uint32_t usedLen;
    bool replied;
};

/*
 * Explicit single-register non-writeback MMIO readers via IOVirtIOTransport.
 * Avoids compiler-emitted post-index / paired loads (ISV=0 / NISV) on ARM64.
 */
static inline uint32_t
mmioRead32(volatile uint8_t *base, unsigned off)
{
    return virtioMMIORead32(base, off);
}

static inline uint64_t
mmioRead64(volatile uint8_t *base, unsigned off)
{
    uint64_t lo = mmioRead32(base, off);
    uint64_t hi = mmioRead32(base, off + 4u);
    return lo | (hi << 32);
}

void
IOVirtIONPU::refreshDeviceConfigLocked()
{
    volatile uint8_t *cfg = fTransport.deviceConfig();
    uint32_t cfgLen = fTransport.deviceConfigLength();
    if (!cfg || cfgLen < KNPU_DEV_CFG_V1_LEN)
        return;

    fConfig.magic              = mmioRead32(cfg, offsetof(struct knpu_dev_cfg, magic));
    fConfig.version            = mmioRead32(cfg, offsetof(struct knpu_dev_cfg, version));
    fConfig.host_page_size     = mmioRead32(cfg, offsetof(struct knpu_dev_cfg, host_page_size));
    fConfig.backend_family     = mmioRead32(cfg, offsetof(struct knpu_dev_cfg, backend_family));
    fConfig.features           = mmioRead64(cfg, offsetof(struct knpu_dev_cfg, features));
    fConfig.model_fmt_mask     = mmioRead64(cfg, offsetof(struct knpu_dev_cfg, model_fmt_mask));
    fConfig.shm_aperture_bytes = mmioRead64(cfg, offsetof(struct knpu_dev_cfg, shm_aperture_bytes));
    fConfig.max_model_bytes    = mmioRead64(cfg, offsetof(struct knpu_dev_cfg, max_model_bytes));
    fConfig.onboard_mem_bytes  = mmioRead64(cfg, offsetof(struct knpu_dev_cfg, onboard_mem_bytes));
    fConfig.peak_gops_int8     = mmioRead32(cfg, offsetof(struct knpu_dev_cfg, peak_gops_int8));
    fConfig.max_inflight       = mmioRead32(cfg, offsetof(struct knpu_dev_cfg, max_inflight));

    if (cfgLen >= KNPU_DEV_CFG_LEN) {
        fConfig.topology_epoch = mmioRead64(cfg, offsetof(struct knpu_dev_cfg, topology_epoch));
        fConfig.active_devices = mmioRead32(cfg, offsetof(struct knpu_dev_cfg, active_devices));
        fConfig.max_slots      = mmioRead32(cfg, offsetof(struct knpu_dev_cfg, max_slots));
    } else {
        fConfig.topology_epoch = 0;
        fConfig.active_devices = 1;
        fConfig.max_slots      = 1;
    }
}

bool
IOVirtIONPU::readDeviceConfig()
{
    volatile uint8_t *cfg = fTransport.deviceConfig();
    if (!cfg || fTransport.deviceConfigLength() < KNPU_DEV_CFG_V1_LEN) {
        IOLog("IOVirtIONPU: missing or truncated device config (%u bytes)\n",
              fTransport.deviceConfigLength());
        return false;
    }

    bzero(&fConfig, sizeof(fConfig));
    refreshDeviceConfigLocked();

    if (fConfig.magic != KNPU_MAGIC || fConfig.version != KNPU_PROTO_VERSION) {
        IOLog("IOVirtIONPU: bad device config magic=0x%x version=%u (expected 0x%x v%u)\n",
              fConfig.magic, fConfig.version, KNPU_MAGIC, KNPU_PROTO_VERSION);
        return false;
    }

    uint32_t pageSz = knpu_uc_is_valid_page_size(fConfig.host_page_size)
                          ? fConfig.host_page_size
                          : (uint32_t)PAGE_SIZE;
    if (pageSz < (uint32_t)PAGE_SIZE)
        pageSz = (uint32_t)PAGE_SIZE;
    fHostPageSize = pageSz;

    uint32_t inflight = fConfig.max_inflight;
    if (inflight == 0u || inflight > KNPU_MAX_INFLIGHT)
        inflight = KNPU_MAX_INFLIGHT;
    fMaxInflight = inflight;
    return true;
}

bool
IOVirtIONPU::start(IOService *provider)
{
    if (!super::start(provider))
        return false;

    fPCIDevice = OSDynamicCast(IOPCIDevice, provider);
    if (!fPCIDevice)
        return false;
    fPCIDevice->retain();

    fLock = IOLockAlloc();
    if (!fLock || !fPCIDevice->open(this)) {
        if (fLock) {
            IOLockFree(fLock);
            fLock = NULL;
        }
        OSSafeReleaseNULL(fPCIDevice);
        return false;
    }

    if (!fTransport.attach(fPCIDevice)) {
        IOLog("IOVirtIONPU: failed to attach VirtIO PCI transport\n");
        fPCIDevice->close(this);
        return false;
    }

    if (!readDeviceConfig()) {
        fTransport.detach();
        fPCIDevice->close(this);
        return false;
    }

    if (!fTransport.sharedMemoryRegion(KNPU_SHM_REGION_ID, &fShmPhys, &fShmLength)) {
        IOLog("IOVirtIONPU: missing BAR4 shared memory region %u\n", KNPU_SHM_REGION_ID);
        fTransport.detach();
        fPCIDevice->close(this);
        return false;
    }

    if (fConfig.shm_aperture_bytes >= (uint64_t)fHostPageSize * 2u &&
        fConfig.shm_aperture_bytes < fShmLength &&
        (fConfig.shm_aperture_bytes & ((uint64_t)fHostPageSize - 1u)) == 0u) {
        fShmLength = fConfig.shm_aperture_bytes;
    }

    if (!knpu_uc_validate_bar4_aperture(fShmPhys, fShmLength, fHostPageSize)) {
        IOLog("IOVirtIONPU: invalid BAR4 aperture phys=0x%llx len=0x%llx pg=%u\n",
              fShmPhys, fShmLength, fHostPageSize);
        fTransport.detach();
        fPCIDevice->close(this);
        return false;
    }

    uint32_t features = fTransport.deviceFeatures(0) & VIRTIO_RING_F_INDIRECT_DESC;
    fIndirect = (features != 0);

    if (!fTransport.negotiateFeatures(features) || !setupQueue() || !setupSlots()) {
        IOLog("IOVirtIONPU: failed to negotiate features or initialize VQ0\n");
        fTransport.detach();
        fPCIDevice->close(this);
        return false;
    }

    if (!setupCompletionPage()) {
        IOLog("IOVirtIONPU: completion page 0 mapping unavailable\n");
    }

    if (!setupInterrupt())
        IOLog("IOVirtIONPU: no interrupt source, using timed drain\n");

    fTransport.setDriverOk();
    if (fInterruptSource)
        fInterruptSource->enable();

    publishDeviceProperties();
    registerService();
    return true;
}

bool
IOVirtIONPU::setupCompletionPage()
{
    if (!knpu_uc_validate_comp_page(fShmPhys, fShmLength, fHostPageSize))
        return false;

    fCompPageDesc = IOMemoryDescriptor::withPhysicalAddress(
        (IOPhysicalAddress)fShmPhys,
        (IOByteCount)fHostPageSize,
        kIODirectionIn);
    if (!fCompPageDesc)
        return false;

    /* Map BAR4 page 0 read-only + Write-Combine (ARM64 Normal-NC). */
    fCompPageMap = fCompPageDesc->createMappingInTask(
        kernel_task, 0, kIOMapAnywhere | kIOMapReadOnly | kIOMapWriteCombineCache);
    if (!fCompPageMap) {
        OSSafeReleaseNULL(fCompPageDesc);
        return false;
    }

    fCompSlot = (volatile const struct knpu_comp_slot *)fCompPageMap->getVirtualAddress();
    return fCompSlot != NULL;
}

bool
IOVirtIONPU::readCompletionSlot(struct knpu_comp_slot *outSlot) const
{
    if (!outSlot)
        return false;
    bzero(outSlot, sizeof(*outSlot));
    if (!fCompSlot)
        return false;

    /* Acquire completed_seq first so all preceding timing/error fields are visible. */
    uint64_t compSeq = __atomic_load_n(&fCompSlot->completed_seq, __ATOMIC_ACQUIRE);
    uint64_t subSeq  = __atomic_load_n(&fCompSlot->submitted_seq, __ATOMIC_ACQUIRE);
    int32_t lastErr  = __atomic_load_n(&fCompSlot->last_error, __ATOMIC_RELAXED);
    uint32_t gen     = __atomic_load_n(&fCompSlot->generation, __ATOMIC_RELAXED);
    uint64_t startNs = __atomic_load_n(&fCompSlot->device_start_ns, __ATOMIC_RELAXED);
    uint64_t endNs   = __atomic_load_n(&fCompSlot->device_end_ns, __ATOMIC_RELAXED);
    uint64_t errSeq  = __atomic_load_n(&fCompSlot->error_seq, __ATOMIC_RELAXED);

    outSlot->completed_seq   = compSeq;
    outSlot->submitted_seq   = subSeq;
    outSlot->last_error      = lastErr;
    outSlot->generation      = gen;
    outSlot->device_start_ns = startNs;
    outSlot->device_end_ns   = endNs;
    outSlot->error_seq       = errSeq;
    return true;
}

uint32_t
IOVirtIONPU::deviceInfoFlags() const
{
    uint32_t fl = 0u;
    if (fUseInterrupts)
        fl |= KNPU_UC_DEV_FLAG_IRQ;
    if (fIndirect)
        fl |= KNPU_UC_DEV_FLAG_INDIRECT;
    if (fCompSlot != NULL)
        fl |= KNPU_UC_DEV_FLAG_COMP_PAGE;
    return fl;
}

void
IOVirtIONPU::publishDeviceProperties()
{
    char modelBuf[KNPU_NAME_LEN];
    strlcpy(modelBuf, "VirtioNPU Accelerator", sizeof(modelBuf));

    IOBufferMemoryDescriptor *capsMem = IOBufferMemoryDescriptor::inTaskWithOptions(
        kernel_task, kIODirectionIn, sizeof(struct knpu_caps), PAGE_SIZE);
    if (capsMem) {
        if (capsMem->prepare(kIODirectionIn) == kIOReturnSuccess) {
            struct knpu_req_hdr req;
            struct knpu_resp_hdr resp;
            bzero(&req, sizeof(req));
            bzero(&resp, sizeof(resp));
            req.magic   = KNPU_MAGIC;
            req.version = KNPU_PROTO_VERSION;
            req.opcode  = KNPU_OP_QUERY_CAPS;

            bool dmaActive = false;
            IOReturn kr = submitRPC(&req, NULL, 0, &resp, capsMem,
                                    (uint32_t)sizeof(struct knpu_caps), &dmaActive);
            if (kr == kIOReturnSuccess && resp.status == KNPU_OK &&
                resp.extra_len >= sizeof(struct knpu_caps)) {
                struct knpu_caps caps;
                memcpy(&caps, capsMem->getBytesNoCopy(), sizeof(caps));
                caps.name[sizeof(caps.name) - 1u] = '\0';
                if (caps.name[0] != '\0')
                    strlcpy(modelBuf, caps.name, sizeof(modelBuf));
            }
            if (!dmaActive) {
                capsMem->complete(kIODirectionIn);
                capsMem->release();
            }
        } else {
            capsMem->release();
        }
    }

    setName(KNPU_IOKIT_SERVICE_NAME);
    setProperty("IOUserClientClass", KNPU_IOKIT_UC_CLASS);
    setProperty("CFBundleIdentifier", KNPU_KEXT_BUNDLE_ID);
    setProperty("model", modelBuf);
    setProperty("IOName", modelBuf);
    setProperty("VirtioNPUVendorID", (uint64_t)KNPU_PCI_VENDOR_ID, 32);
    setProperty("VirtioNPUDeviceID", (uint64_t)KNPU_PCI_DEVICE_ID, 32);
    setProperty("VirtioNPUBackendFamily", (uint64_t)fConfig.backend_family, 32);
    setProperty("VirtioNPUFeatures", fConfig.features, 64);
    setProperty("VirtioNPUModelFmtMask", fConfig.model_fmt_mask, 64);
    setProperty("VirtioNPUShmBytes", fShmLength, 64);
    setProperty("VirtioNPUHostPageSize", (uint64_t)fHostPageSize, 32);
    setProperty("VirtioNPUPeakGopsInt8", (uint64_t)fConfig.peak_gops_int8, 32);
    setProperty("VirtioNPUMaxInflight", (uint64_t)fMaxInflight, 32);

    IOLog("IOVirtIONPU: ready (%s, fam=%u, shm phys=0x%llx len=%llu MiB, pg=%u, %u slots, %u descs%s%s)\n",
          modelBuf, fConfig.backend_family, fShmPhys, fShmLength >> 20, fHostPageSize,
          fSlotCount, fCmdQueue.queueSize,
          fIndirect ? ", indirect" : "", fUseInterrupts ? ", irq" : ", poll");
}

void
IOVirtIONPU::stop(IOService *provider)
{
    if (fLock) {
        IOLockLock(fLock);
        failLocked(false);
        IOLockUnlock(fLock);
    }
    if (fInterruptSource) {
        fInterruptSource->disable();
        if (fWorkLoop)
            fWorkLoop->removeEventSource(fInterruptSource);
        OSSafeReleaseNULL(fInterruptSource);
    }
    fCompSlot = NULL;
    if (fCompPageMap) {
        fCompPageMap->unmap();
        OSSafeReleaseNULL(fCompPageMap);
    }
    OSSafeReleaseNULL(fCompPageDesc);
    fTransport.detach();
    if (fPCIDevice)
        fPCIDevice->close(this);
    super::stop(provider);
}

void
IOVirtIONPU::free()
{
    OSSafeReleaseNULL(fInterruptSource);
    OSSafeReleaseNULL(fWorkLoop);
    fCompSlot = NULL;
    if (fCompPageMap) {
        fCompPageMap->unmap();
        OSSafeReleaseNULL(fCompPageMap);
    }
    OSSafeReleaseNULL(fCompPageDesc);
    if (fSlots) {
        IOFree(fSlots, sizeof(IOVirtIONPUSlot) * fSlotCount);
        fSlots = NULL;
    }
    if (fSlotMem) {
        fSlotMem->complete();
        OSSafeReleaseNULL(fSlotMem);
    }
    if (fInFlight) {
        IOFree(fInFlight, sizeof(IOVirtIONPUSlot *) * fCmdQueue.queueSize);
        fInFlight = NULL;
    }
    fTransport.freeQueue(&fCmdQueue);
    if (fLock) {
        IOLockFree(fLock);
        fLock = NULL;
    }
    OSSafeReleaseNULL(fPCIDevice);
    super::free();
}

bool
IOVirtIONPU::setupQueue()
{
    if (!fTransport.initQueue(&fCmdQueue, kCmdQueueIndex, kCmdQueueMaxSize))
        return false;
    if (fCmdQueue.queueSize < kMinQueueSize)
        return false;
    fTransport.enableFreeList(&fCmdQueue);
    fInFlight = (IOVirtIONPUSlot **)IOMallocZero(sizeof(IOVirtIONPUSlot *) * fCmdQueue.queueSize);
    return fInFlight != NULL;
}

bool
IOVirtIONPU::setupSlots()
{
    unsigned count = fCmdQueue.queueSize < kMaxSlots ? fCmdQueue.queueSize : kMaxSlots;
    if (count > fMaxInflight)
        count = fMaxInflight;
    if (count == 0)
        return false;

    fSlotMem = IOBufferMemoryDescriptor::inTaskWithOptions(
        kernel_task, kIODirectionInOut, (vm_size_t)count * kSlotBytes, PAGE_SIZE);
    if (!fSlotMem)
        return false;
    if (fSlotMem->prepare() != kIOReturnSuccess) {
        OSSafeReleaseNULL(fSlotMem);
        return false;
    }

    fSlots = (IOVirtIONPUSlot *)IOMallocZero(sizeof(IOVirtIONPUSlot) * count);
    if (!fSlots)
        return false;
    fSlotCount = count;

    uint8_t *base = (uint8_t *)fSlotMem->getBytesNoCopy();
    bzero(base, (size_t)count * kSlotBytes);

    for (unsigned i = 0; i < count; i++) {
        IOVirtIONPUSlot *slot = &fSlots[i];
        IOByteCount segLen = 0;
        uint64_t phys = fSlotMem->getPhysicalSegment((IOByteCount)i * kSlotBytes, &segLen, kIOMemoryMapperNone);
        if (!phys || segLen < kSlotBytes)
            return false;
        uint8_t *va = base + (size_t)i * kSlotBytes;
        slot->req           = (struct knpu_req_hdr *)(va + kReqOff);
        slot->resp          = (struct knpu_resp_hdr *)(va + kRespOff);
        slot->inlineIn      = va + kInlineInOff;
        slot->inlineOut     = va + kInlineOutOff;
        slot->table         = (VRingDesc *)(va + kTableOff);
        slot->reqPhys       = phys + kReqOff;
        slot->respPhys      = phys + kRespOff;
        slot->inlineInPhys  = phys + kInlineInOff;
        slot->inlineOutPhys = phys + kInlineOutOff;
        slot->tablePhys     = phys + kTableOff;
        slot->next          = fFreeSlots;
        fFreeSlots          = slot;
    }
    return true;
}

bool
IOVirtIONPU::setupInterrupt()
{
    int type = 0;
    if (fPCIDevice->getInterruptType(0, &type) != kIOReturnSuccess)
        return false;

    fWorkLoop = IOWorkLoop::workLoop();
    if (!fWorkLoop)
        return false;
    fInterruptSource = IOInterruptEventSource::interruptEventSource(
        this,
        OSMemberFunctionCast(IOInterruptEventAction, this, &IOVirtIONPU::interruptOccurred),
        fPCIDevice, 0);
    if (!fInterruptSource || fWorkLoop->addEventSource(fInterruptSource) != kIOReturnSuccess) {
        OSSafeReleaseNULL(fInterruptSource);
        OSSafeReleaseNULL(fWorkLoop);
        return false;
    }
    fUseInterrupts = true;
    return true;
}

void
IOVirtIONPU::interruptOccurred(IOInterruptEventSource *source, int)
{
    if (__atomic_load_n(&fDead, __ATOMIC_RELAXED)) {
        source->disable();
        return;
    }
    uint8_t isr = fTransport.readIsr();
    if (!isr)
        return;
    IOLockLock(fLock);
    if (isr & kIsrQueueBit)
        drainLocked();
    if (isr & kIsrConfigBit)
        refreshDeviceConfigLocked();
    IOLockUnlock(fLock);
}

void
IOVirtIONPU::drainLocked()
{
    if (fDead)
        return;

    VirtQueue *vq = &fCmdQueue;
    uint32_t usedLen = 0;
    uint16_t head = 0;
    bool freed = false;

    uint16_t pending = (uint16_t)(__atomic_load_n(&((volatile VRingUsedHdr *)vq->used)->idx, __ATOMIC_ACQUIRE) -
                                  vq->lastUsedIdx);
    if (pending > vq->queueSize - vq->numFree) {
        failLocked(true);
        return;
    }
    while (pending-- && fTransport.pollForCompletion(vq, 0, &usedLen, &head)) {
        IOVirtIONPUSlot *slot = head < vq->queueSize ? fInFlight[head] : NULL;
        if (!slot) {
            failLocked(true);
            return;
        }
        fInFlight[head] = NULL;
        fTransport.freeDescChain(vq, head);
        freed = true;
        slot->usedLen = usedLen;
        __atomic_store_n(&slot->replied, true, __ATOMIC_RELEASE);
        IOLockWakeup(fLock, slot, true);
    }
    if (freed)
        IOLockWakeup(fLock, vq, false);
}

void
IOVirtIONPU::updateIrqMaskLocked()
{
    if (!fCmdQueue.avail || fDead)
        return;
    volatile VRingAvailHdr *availHdr = (volatile VRingAvailHdr *)fCmdQueue.avail;
    uint16_t want = (fSpinners > 0 && fSleepers == 0) ? kAvailNoInterrupt : 0u;
    if (__atomic_load_n(&availHdr->flags, __ATOMIC_RELAXED) != want) {
        __atomic_store_n(&availHdr->flags, want, __ATOMIC_RELEASE);
        if (want == 0u) {
            __atomic_thread_fence(__ATOMIC_SEQ_CST);
            drainLocked();
        }
    }
}

void
IOVirtIONPU::failLocked(bool broken)
{
    if (fDead)
        return;
    if (broken)
        IOLog("IOVirtIONPU: device error or timeout, failing device\n");
    __atomic_store_n(&fDead, true, __ATOMIC_RELEASE);
    if (fCmdQueue.avail) {
        volatile VRingAvailHdr *availHdr = (volatile VRingAvailHdr *)fCmdQueue.avail;
        __atomic_store_n(&availHdr->flags, (uint16_t)0u, __ATOMIC_RELEASE);
    }
    if (fInterruptSource)
        fInterruptSource->disable();
    fQuiesced = fTransport.quiesce();
    for (unsigned i = 0; i < fSlotCount; i++)
        IOLockWakeup(fLock, &fSlots[i], false);
    IOLockWakeup(fLock, &fFreeSlots, false);
    IOLockWakeup(fLock, &fCmdQueue, false);
}

bool
IOVirtIONPU::tryReserveWiredBytes(uint64_t bytes)
{
    if (bytes == 0)
        return true;
    if (bytes > kMaxWiredBytes)
        return false;
    uint64_t cur = __atomic_load_n(&fWiredBytes, __ATOMIC_RELAXED);
    for (;;) {
        if (bytes > kMaxWiredBytes - cur)
            return false;
        if (__atomic_compare_exchange_n(&fWiredBytes, &cur, cur + bytes, false,
                                        __ATOMIC_ACQ_REL, __ATOMIC_RELAXED))
            return true;
    }
}

void
IOVirtIONPU::releaseWiredBytes(uint64_t bytes)
{
    if (bytes == 0)
        return;
    __atomic_sub_fetch(&fWiredBytes, bytes, __ATOMIC_RELEASE);
}

bool
IOVirtIONPU::claimOwnerUid(uid_t uid, bool bindIfUnbound)
{
    if (!fLock)
        return false;
    IOLockLock(fLock);
    bool ok = false;
    if (!fUidBound) {
        if (bindIfUnbound) {
            fBoundUid = uid;
            fUidBound = true;
        }
        ok = true;
    } else if (fBoundUid == uid || uid == 0) {
        ok = true;
    }
    IOLockUnlock(fLock);
    return ok;
}

IOVirtIONPUSlot *
IOVirtIONPU::takeSlotLocked()
{
    while (!fFreeSlots && !fDead) {
        fSlotWaiters++;
        fSleepers++;
        updateIrqMaskLocked();
        if (fFreeSlots || fDead) {
            fSleepers--;
            fSlotWaiters--;
            updateIrqMaskLocked();
            break;
        }
        AbsoluteTime slice;
        clock_interval_to_deadline(kWaitSliceMs, kMillisecondScale, &slice);
        if (IOLockSleepDeadline(fLock, &fFreeSlots, slice, THREAD_UNINT) == THREAD_TIMED_OUT)
            drainLocked();
        fSleepers--;
        fSlotWaiters--;
        updateIrqMaskLocked();
    }
    if (fDead || !fFreeSlots)
        return NULL;
    IOVirtIONPUSlot *slot = fFreeSlots;
    fFreeSlots = slot->next;
    slot->next = NULL;
    slot->usedLen = 0;
    __atomic_store_n(&slot->replied, false, __ATOMIC_RELAXED);
    return slot;
}

void
IOVirtIONPU::putSlotLocked(IOVirtIONPUSlot *slot)
{
    slot->next = fFreeSlots;
    fFreeSlots = slot;
    if (fSlotWaiters)
        IOLockWakeup(fLock, &fFreeSlots, true);
}

uint32_t
IOVirtIONPU::allocClientId()
{
    for (;;) {
        uint32_t id = __atomic_add_fetch(&fNextClientId, 1, __ATOMIC_RELAXED);
        if (id != 0)
            return id;
    }
}

static bool
countSegments(IOMemoryDescriptor *md, uint32_t length, unsigned *outCount)
{
    unsigned count = 0;
    for (IOByteCount off = 0; off < length;) {
        IOByteCount segLen = 0;
        addr64_t phys = md->getPhysicalSegment(off, &segLen, kIOMemoryMapperNone);
        if (!phys || segLen == 0)
            return false;
        if (segLen > length - off)
            segLen = length - off;
        if (segLen > kMaxSegBytes)
            segLen = kMaxSegBytes;
        count++;
        off += segLen;
    }
    *outCount = count;
    return true;
}

static bool
fillDirectSegments(VirtIOChainEntry *chain, unsigned *idx, unsigned maxCount,
                   IOMemoryDescriptor *md, uint32_t length, bool write)
{
    for (IOByteCount off = 0; off < length;) {
        IOByteCount segLen = 0;
        addr64_t phys = md->getPhysicalSegment(off, &segLen, kIOMemoryMapperNone);
        if (!phys || segLen == 0 || *idx >= maxCount)
            return false;
        if (segLen > length - off)
            segLen = length - off;
        if (segLen > kMaxSegBytes)
            segLen = kMaxSegBytes;
        chain[(*idx)++] = { phys, (uint32_t)segLen, write, false };
        off += segLen;
    }
    return true;
}

static bool
fillIndirectSegments(VRingDesc *table, unsigned *idx, unsigned totalCount,
                     IOMemoryDescriptor *md, uint32_t length, bool write)
{
    for (IOByteCount off = 0; off < length;) {
        IOByteCount segLen = 0;
        addr64_t phys = md->getPhysicalSegment(off, &segLen, kIOMemoryMapperNone);
        if (!phys || segLen == 0 || *idx >= totalCount)
            return false;
        if (segLen > length - off)
            segLen = length - off;
        if (segLen > kMaxSegBytes)
            segLen = kMaxSegBytes;
        unsigned i = (*idx)++;
        table[i].addr  = phys;
        table[i].len   = (uint32_t)segLen;
        table[i].flags = (uint16_t)((write ? VRING_DESC_F_WRITE : 0) |
                                    (i + 1 < totalCount ? VRING_DESC_F_NEXT : 0));
        table[i].next  = (uint16_t)(i + 1);
        off += segLen;
    }
    return true;
}

IOReturn
IOVirtIONPU::submitRPC(const struct knpu_req_hdr *req,
                       IOMemoryDescriptor *inDesc, uint32_t inLen,
                       struct knpu_resp_hdr *resp,
                       IOMemoryDescriptor *outDesc, uint32_t outCap,
                       bool *outDmaActive)
{
    return submitRPCInline(req, 0, inLen, inDesc, resp, 0, outCap, outDesc, outDmaActive);
}

IOReturn
IOVirtIONPU::submitRPCInline(const struct knpu_req_hdr *req,
                             uint64_t inUserPtr, uint32_t inLen,
                             IOMemoryDescriptor *inDesc,
                             struct knpu_resp_hdr *resp,
                             uint64_t outUserPtr, uint32_t outCap,
                             IOMemoryDescriptor *outDesc,
                             bool *outDmaActive)
{
    if (outDmaActive)
        *outDmaActive = false;
    if (!req || !resp)
        return kIOReturnBadArgument;

    bool useInlineIn = (inLen > 0 && !inDesc);
    bool useInlineOut = (outCap > 0 && !outDesc);
    if (useInlineIn && (inUserPtr == 0 || inLen > kInlineInBytes))
        return kIOReturnBadArgument;
    if (useInlineOut && (outUserPtr == 0 || outCap > kInlineOutBytes))
        return kIOReturnBadArgument;
    if (__atomic_load_n(&fDead, __ATOMIC_ACQUIRE))
        return kIOReturnNotReady;

    unsigned inSegs = 0, outSegs = 0;
    if (inLen > 0) {
        if (useInlineIn)
            inSegs = 1;
        else if (!countSegments(inDesc, inLen, &inSegs))
            return kIOReturnVMError;
    }
    if (outCap > 0) {
        if (useInlineOut)
            outSegs = 1;
        else if (!countSegments(outDesc, outCap, &outSegs))
            return kIOReturnVMError;
    }

    unsigned totalDescs = 2 + inSegs + outSegs;
    bool useIndirect = fIndirect && totalDescs > 1;
    if (!useIndirect && totalDescs > fCmdQueue.queueSize)
        return kIOReturnMessageTooLarge;
    if (useIndirect && totalDescs > kMaxIndirectDescs)
        return kIOReturnMessageTooLarge;

    IOBufferMemoryDescriptor *dynTableMem = NULL;
    VRingDesc *dynTable = NULL;
    uint64_t dynTablePhys = 0;
    if (useIndirect && totalDescs > kInlineTableDescs) {
        size_t tableBytes = (size_t)totalDescs * sizeof(VRingDesc);
        dynTableMem = IOBufferMemoryDescriptor::inTaskWithOptions(
            kernel_task, kIODirectionOut | kIOMemoryPhysicallyContiguous, tableBytes, PAGE_SIZE);
        if (!dynTableMem)
            return kIOReturnNoMemory;
        if (dynTableMem->prepare(kIODirectionOut) != kIOReturnSuccess) {
            dynTableMem->release();
            return kIOReturnNoMemory;
        }
        IOByteCount segLen = 0;
        dynTablePhys = dynTableMem->getPhysicalSegment(0, &segLen, kIOMemoryMapperNone);
        if (!dynTablePhys || segLen < tableBytes) {
            dynTableMem->complete(kIODirectionOut);
            dynTableMem->release();
            return kIOReturnNoMemory;
        }
        dynTable = (VRingDesc *)dynTableMem->getBytesNoCopy();
    }

    VirtIOChainEntry directChain[kCmdQueueMaxSize];

    IOLockLock(fLock);
    IOVirtIONPUSlot *slot = takeSlotLocked();
    IOLockUnlock(fLock);
    if (!slot) {
        if (dynTableMem) {
            dynTableMem->complete(kIODirectionOut);
            dynTableMem->release();
        }
        return kIOReturnNotReady;
    }

    if (useInlineIn) {
        if (copyin((user_addr_t)inUserPtr, slot->inlineIn, (size_t)inLen) != 0) {
            IOLockLock(fLock);
            putSlotLocked(slot);
            IOLockUnlock(fLock);
            if (dynTableMem) {
                dynTableMem->complete(kIODirectionOut);
                dynTableMem->release();
            }
            return kIOReturnVMError;
        }
    }

    *slot->req = *req;
    bzero(slot->resp, sizeof(*slot->resp));

    bool built = true;
    VirtIOChainEntry indirectEntry = {};
    if (useIndirect) {
        VRingDesc *tbl = dynTable ? dynTable : slot->table;
        uint64_t tblPhys = dynTable ? dynTablePhys : slot->tablePhys;
        unsigned idx = 0;

        tbl[idx].addr  = slot->reqPhys;
        tbl[idx].len   = sizeof(struct knpu_req_hdr);
        tbl[idx].flags = VRING_DESC_F_NEXT;
        tbl[idx].next  = (uint16_t)(idx + 1);
        idx++;

        if (inLen > 0) {
            if (useInlineIn) {
                tbl[idx].addr  = slot->inlineInPhys;
                tbl[idx].len   = inLen;
                tbl[idx].flags = VRING_DESC_F_NEXT;
                tbl[idx].next  = (uint16_t)(idx + 1);
                idx++;
            } else {
                built = fillIndirectSegments(tbl, &idx, totalDescs, inDesc, inLen, false);
            }
        }

        if (built && idx < totalDescs) {
            tbl[idx].addr  = slot->respPhys;
            tbl[idx].len   = sizeof(struct knpu_resp_hdr);
            tbl[idx].flags = (uint16_t)(VRING_DESC_F_WRITE | (idx + 1 < totalDescs ? VRING_DESC_F_NEXT : 0));
            tbl[idx].next  = (uint16_t)(idx + 1);
            idx++;
        } else {
            built = false;
        }

        if (built && outCap > 0) {
            if (useInlineOut) {
                tbl[idx].addr  = slot->inlineOutPhys;
                tbl[idx].len   = outCap;
                tbl[idx].flags = VRING_DESC_F_WRITE;
                tbl[idx].next  = (uint16_t)(idx + 1);
                idx++;
            } else {
                built = fillIndirectSegments(tbl, &idx, totalDescs, outDesc, outCap, true);
            }
        }

        if (built && idx != totalDescs)
            built = false;

        indirectEntry = { tblPhys, (uint32_t)(totalDescs * sizeof(VRingDesc)), false, true };
    } else {
        unsigned idx = 0;
        directChain[idx++] = { slot->reqPhys, sizeof(struct knpu_req_hdr), false, false };
        if (inLen > 0) {
            if (useInlineIn)
                directChain[idx++] = { slot->inlineInPhys, inLen, false, false };
            else
                built = fillDirectSegments(directChain, &idx, kCmdQueueMaxSize, inDesc, inLen, false);
        }
        if (built && idx < kCmdQueueMaxSize)
            directChain[idx++] = { slot->respPhys, sizeof(struct knpu_resp_hdr), true, false };
        else
            built = false;
        if (built && outCap > 0) {
            if (useInlineOut)
                directChain[idx++] = { slot->inlineOutPhys, outCap, true, false };
            else
                built = fillDirectSegments(directChain, &idx, kCmdQueueMaxSize, outDesc, outCap, true);
        }
        if (built && idx != totalDescs)
            built = false;
    }

    if (!built) {
        IOLockLock(fLock);
        putSlotLocked(slot);
        IOLockUnlock(fLock);
        if (dynTableMem) {
            dynTableMem->complete(kIODirectionOut);
            dynTableMem->release();
        }
        return kIOReturnVMError;
    }

    IOLockLock(fLock);
    int head = -1;
    while (!fDead) {
        head = useIndirect
            ? fTransport.addDescChainFree(&fCmdQueue, &indirectEntry, 1)
            : fTransport.addDescChainFree(&fCmdQueue, directChain, totalDescs);
        if (head >= 0) {
            fInFlight[head] = slot;
            fSpinners++;
            updateIrqMaskLocked();
            fTransport.notify(&fCmdQueue);
            break;
        }
        fSleepers++;
        updateIrqMaskLocked();
        if (!fDead && fCmdQueue.numFree < (useIndirect ? 1u : totalDescs)) {
            AbsoluteTime slice;
            clock_interval_to_deadline(kWaitSliceMs, kMillisecondScale, &slice);
            if (IOLockSleepDeadline(fLock, &fCmdQueue, slice, THREAD_UNINT) == THREAD_TIMED_OUT)
                drainLocked();
        }
        fSleepers--;
        updateIrqMaskLocked();
    }

    if (head < 0) {
        putSlotLocked(slot);
        IOLockUnlock(fLock);
        if (dynTableMem) {
            dynTableMem->complete(kIODirectionOut);
            dynTableMem->release();
        }
        return kIOReturnNotReady;
    }

    uint32_t spinUs = (req->opcode == KNPU_OP_WAIT_FENCE ||
                       req->opcode == KNPU_OP_LOAD_MODEL)
                          ? kSlowSpinUs
                          : kSpinUs;
    uint64_t spinDelta = 0;
    nanoseconds_to_absolutetime((uint64_t)spinUs * (uint64_t)kNsPerUs, &spinDelta);
    AbsoluteTime spinStart = 0;
    clock_get_uptime(&spinStart);
    AbsoluteTime spinLimit = spinStart + spinDelta;
    volatile VRingUsedHdr *usedHdr = (volatile VRingUsedHdr *)fCmdQueue.used;

    while (!__atomic_load_n(&slot->replied, __ATOMIC_ACQUIRE) && !fDead) {
        AbsoluteTime now = 0;
        clock_get_uptime(&now);
        if (now >= spinLimit)
            break;
        IOLockUnlock(fLock);
        while (!__atomic_load_n(&slot->replied, __ATOMIC_ACQUIRE) &&
               !__atomic_load_n(&fDead, __ATOMIC_RELAXED)) {
            if (__atomic_load_n(&usedHdr->idx, __ATOMIC_ACQUIRE) !=
                __atomic_load_n(&fCmdQueue.lastUsedIdx, __ATOMIC_RELAXED))
                break;
            clock_get_uptime(&now);
            if (now >= spinLimit)
                break;
            asm volatile("yield" ::: "memory");
        }
        IOLockLock(fLock);
        drainLocked();
    }
    fSpinners--;
    updateIrqMaskLocked();

    bool allowDeviceTimeout = (req->opcode != KNPU_OP_WAIT_FENCE &&
                               req->opcode != KNPU_OP_LOAD_MODEL &&
                               req->opcode != KNPU_OP_CLIENT_CLOSE);

    AbsoluteTime deadline = 0;
    if (allowDeviceTimeout)
        clock_interval_to_deadline(kRpcTimeoutMs, kMillisecondScale, &deadline);

    IOReturn ret = kIOReturnIOError;
    if (!__atomic_load_n(&slot->replied, __ATOMIC_ACQUIRE) && !fDead) {
        fSleepers++;
        updateIrqMaskLocked();
        while (!__atomic_load_n(&slot->replied, __ATOMIC_ACQUIRE) && !fDead) {
            if (allowDeviceTimeout) {
                AbsoluteTime now;
                clock_get_uptime(&now);
                if (now >= deadline) {
                    IOLog("IOVirtIONPU: opcode %u client %u timed out after %u ms\n",
                          req->opcode, req->client_id, kRpcTimeoutMs);
                    failLocked(true);
                    ret = kIOReturnTimeout;
                    break;
                }
            }
            AbsoluteTime slice;
            clock_interval_to_deadline(kWaitSliceMs, kMillisecondScale, &slice);
            if (allowDeviceTimeout && slice > deadline)
                slice = deadline;
            uint16_t seen = fCmdQueue.lastUsedIdx;
            if (IOLockSleepDeadline(fLock, slot, slice, THREAD_UNINT) == THREAD_TIMED_OUT) {
                drainLocked();
                if (fUseInterrupts && seen != fCmdQueue.lastUsedIdx && !fLostInterrupt) {
                    fLostInterrupt = true;
                    IOLog("IOVirtIONPU: completion arrived without interrupt, draining on timeout\n");
                }
            }
        }
        fSleepers--;
        updateIrqMaskLocked();
    }

    bool dmaActive = false;
    bool needInlineCopyOut = false;
    uint32_t copyOutLen = 0;
    if (__atomic_load_n(&slot->replied, __ATOMIC_ACQUIRE)) {
        if (slot->usedLen < sizeof(struct knpu_resp_hdr)) {
            IOLog("IOVirtIONPU: short reply (%u bytes) for opcode %u\n",
                  slot->usedLen, req->opcode);
            ret = kIOReturnIOError;
            putSlotLocked(slot);
        } else {
            *resp = *slot->resp;
            ret = kIOReturnSuccess;
            if (useInlineOut && resp->extra_len > 0) {
                uint32_t availExtra = slot->usedLen - (uint32_t)sizeof(struct knpu_resp_hdr);
                copyOutLen = resp->extra_len;
                if (copyOutLen > outCap)
                    copyOutLen = outCap;
                if (copyOutLen > availExtra)
                    copyOutLen = availExtra;
                if (copyOutLen > 0)
                    needInlineCopyOut = true;
            }
            if (!needInlineCopyOut)
                putSlotLocked(slot);
        }
    } else if (fQuiesced) {
        putSlotLocked(slot);
    } else {
        /* Host did not ack reset; keep DMA buffers pinned to prevent DMA UAF. */
        dmaActive = true;
    }

    IOLockUnlock(fLock);

    if (needInlineCopyOut) {
        if (copyout(slot->inlineOut, (user_addr_t)outUserPtr, (size_t)copyOutLen) != 0)
            ret = kIOReturnVMError;
        IOLockLock(fLock);
        putSlotLocked(slot);
        IOLockUnlock(fLock);
    }

    if (outDmaActive)
        *outDmaActive = dmaActive;

    if (dynTableMem && !dmaActive) {
        dynTableMem->complete(kIODirectionOut);
        dynTableMem->release();
    }
    return ret;
}
