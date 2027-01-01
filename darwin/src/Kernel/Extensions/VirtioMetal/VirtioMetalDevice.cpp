/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "VirtioMetalDevice.h"
#include "VirtioMetalDisplay.h"
#include <IOKit/IOLib.h>
#include <kern/clock.h>
#include <libkern/OSByteOrder.h>
#include <pexpert/pexpert.h>
#include <sys/systm.h>

#define super IOAccelerator
OSDefineMetaClassAndStructors(IOAccelerator, IOService)
OSDefineMetaClassAndStructors(VirtioMetalDevice, IOAccelerator)

enum {
    PCI_VID_APPLE     = 0x106bu,
    kPciVidMin        = 0x00ffu,
    kPciVidMax        = 0xffffu,
    kCmdQueueIndex    = 0,
    kCmdQueueMaxSize  = 128,
    kMinQueueSize     = 4,
    kMaxSlots         = 64,
    kSlotBytes        = 4096,
    kReqOff           = 0,
    kRespOff          = 64,
    kInlineInOff      = 128,
    kInlineInBytes    = VirtioMetalDevice::kMaxInlineInBytes,
    kInlineOutOff     = kInlineInOff + kInlineInBytes,
    kInlineOutBytes   = VirtioMetalDevice::kMaxInlineOutBytes,
    kTableOff         = kInlineOutOff + kInlineOutBytes,
    kTableBytes       = kSlotBytes - kTableOff,
    kInlineTableDescs = kTableBytes / sizeof(VRingDesc),
    kRpcTimeoutMs     = 60000,
    kTopoPollSliceMs  = 250u,
    kWaitSliceMs      = 50,
    kSpinUs           = 60,
    kSlowSpinUs       = 10,
    kNsPerUs          = 1000u,
    kAvailNoInterrupt = 1,
    kIsrQueueBit      = 1u,
    kIsrConfigBit     = 2u,
    kMaxIndirectDescs = 0xFFFFu,
    kMaxSegBytes      = 0x40000000u,
    kMaxWiredBytes    = 512u * 1024u * 1024u,
};

struct VirtioMetalSlot {
    struct kmtl_req_hdr *req;
    struct kmtl_resp_hdr *resp;
    uint8_t *inlineIn;
    uint8_t *inlineOut;
    VRingDesc *table;
    uint64_t reqPhys;
    uint64_t respPhys;
    uint64_t inlineInPhys;
    uint64_t inlineOutPhys;
    uint64_t tablePhys;
    VirtioMetalSlot *next;
    uint32_t usedLen;
    bool replied;
};

static inline uint32_t
mmioRead32(volatile uint8_t *base, unsigned off)
{
    return virtioMMIORead32(base, off);
}

static inline uint64_t
mmioRead64(volatile uint8_t *base, unsigned off)
{
    uint64_t lo = mmioRead32(base, off);
    uint64_t hi = mmioRead32(base, off + 4);
    return lo | (hi << 32);
}

void
VirtioMetalDevice::refreshDeviceConfigLocked()
{
    volatile uint8_t *cfg = fTransport.deviceConfig();
    uint32_t cfgLen = fTransport.deviceConfigLength();
    if (!cfg || cfgLen < KMTL_DEV_CFG_V1_LEN)
        return;

    fConfig.magic                            = mmioRead32(cfg, offsetof(struct kmtl_device_config, magic));
    fConfig.version                          = mmioRead32(cfg, offsetof(struct kmtl_device_config, version));
    fConfig.host_page_size                   = mmioRead32(cfg, offsetof(struct kmtl_device_config, host_page_size));
    fConfig.flags                            = mmioRead32(cfg, offsetof(struct kmtl_device_config, flags));
    fConfig.max_buffer_length                = mmioRead64(cfg, offsetof(struct kmtl_device_config, max_buffer_length));
    fConfig.recommended_max_working_set_size = mmioRead64(cfg, offsetof(struct kmtl_device_config, recommended_max_working_set_size));
    fConfig.shm_aperture_bytes               = mmioRead64(cfg, offsetof(struct kmtl_device_config, shm_aperture_bytes));
    fConfig.max_threads_per_threadgroup[0]   = mmioRead32(cfg, offsetof(struct kmtl_device_config, max_threads_per_threadgroup) + 0);
    fConfig.max_threads_per_threadgroup[1]   = mmioRead32(cfg, offsetof(struct kmtl_device_config, max_threads_per_threadgroup) + 4);
    fConfig.max_threads_per_threadgroup[2]   = mmioRead32(cfg, offsetof(struct kmtl_device_config, max_threads_per_threadgroup) + 8);
    fConfig.max_threadgroup_memory_length    = mmioRead32(cfg, offsetof(struct kmtl_device_config, max_threadgroup_memory_length));
    fConfig.registry_id                      = mmioRead64(cfg, offsetof(struct kmtl_device_config, registry_id));

    if (cfgLen >= KMTL_DEV_CFG_LEN) {
        fConfig.topology_epoch = mmioRead64(cfg, offsetof(struct kmtl_device_config, topology_epoch));
        fConfig.active_devices = mmioRead32(cfg, offsetof(struct kmtl_device_config, active_devices));
        fConfig.max_slots      = mmioRead32(cfg, offsetof(struct kmtl_device_config, max_slots));
    } else {
        fConfig.topology_epoch = 0;
        fConfig.active_devices = 1;
        fConfig.max_slots      = 1;
    }
    __atomic_store_n(&fActiveDevices, fConfig.active_devices, __ATOMIC_RELEASE);
}

bool
VirtioMetalDevice::readDeviceConfig()
{
    volatile uint8_t *cfg = fTransport.deviceConfig();
    if (!cfg || fTransport.deviceConfigLength() < KMTL_DEV_CFG_V1_LEN) {
        IOLog("VirtioMetal: missing or truncated device config (%u bytes)\n",
              fTransport.deviceConfigLength());
        return false;
    }

    bzero(&fConfig, sizeof(fConfig));
    refreshDeviceConfigLocked();

    if (fConfig.magic != KMTL_MAGIC || fConfig.version != KMTL_PROTO_VERSION) {
        IOLog("VirtioMetal: bad device config magic=0x%x version=%u (expected 0x%x v%u)\n",
              fConfig.magic, fConfig.version, KMTL_MAGIC, KMTL_PROTO_VERSION);
        return false;
    }
    __atomic_store_n(&fTopologyEpoch, fConfig.topology_epoch, __ATOMIC_RELEASE);
    return true;
}

void
VirtioMetalDevice::handleConfigChangeLocked()
{
    if (fDead)
        return;
    refreshDeviceConfigLocked();
    uint64_t nextEpoch = fConfig.topology_epoch;
    uint64_t curEpoch = __atomic_load_n(&fTopologyEpoch, __ATOMIC_RELAXED);
    if (nextEpoch <= curEpoch)
        nextEpoch = curEpoch + 1;
    __atomic_store_n(&fTopologyEpoch, nextEpoch, __ATOMIC_RELEASE);
    IOLockWakeup(fLock, &fTopologyEpoch, /*oneThread=*/false);
}

uint64_t
VirtioMetalDevice::topologyEpoch() const
{
    return __atomic_load_n(&fTopologyEpoch, __ATOMIC_ACQUIRE);
}

uint32_t
VirtioMetalDevice::activeDevices() const
{
    return __atomic_load_n(&fActiveDevices, __ATOMIC_ACQUIRE);
}

IOReturn
VirtioMetalDevice::waitForTopologyChange(uint64_t lastSeenEpoch, uint32_t timeoutMs,
                                         uint64_t *outEpoch, uint32_t *outActive)
{
    if (!fLock)
        return kIOReturnNotReady;
    if (timeoutMs > kMaxTopoTimeoutMs)
        timeoutMs = kMaxTopoTimeoutMs;

    AbsoluteTime deadline = 0;
    if (timeoutMs > 0)
        clock_interval_to_deadline(timeoutMs, kMillisecondScale, &deadline);

    IOLockLock(fLock);
    refreshDeviceConfigLocked();
    if (fConfig.topology_epoch > __atomic_load_n(&fTopologyEpoch, __ATOMIC_RELAXED))
        __atomic_store_n(&fTopologyEpoch, fConfig.topology_epoch, __ATOMIC_RELEASE);

    IOReturn ret = kIOReturnSuccess;
    while (!fDead && __atomic_load_n(&fTopologyEpoch, __ATOMIC_ACQUIRE) <= lastSeenEpoch) {
        if (timeoutMs == 0) {
            ret = kIOReturnTimeout;
            break;
        }
        AbsoluteTime now;
        clock_get_uptime(&now);
        if (now >= deadline) {
            ret = kIOReturnTimeout;
            break;
        }
        AbsoluteTime slice;
        clock_interval_to_deadline(kTopoPollSliceMs, kMillisecondScale, &slice);
        if (slice > deadline)
            slice = deadline;

        int waitRes = IOLockSleepDeadline(fLock, &fTopologyEpoch, slice, THREAD_ABORTSAFE);
        if (waitRes == THREAD_INTERRUPTED) {
            ret = kIOReturnAborted;
            break;
        }
        if (waitRes == THREAD_TIMED_OUT) {
            refreshDeviceConfigLocked();
            if (fConfig.topology_epoch > __atomic_load_n(&fTopologyEpoch, __ATOMIC_RELAXED))
                __atomic_store_n(&fTopologyEpoch, fConfig.topology_epoch, __ATOMIC_RELEASE);
        }
    }

    if (fDead && ret == kIOReturnSuccess)
        ret = kIOReturnNotReady;
    if (outEpoch)
        *outEpoch = __atomic_load_n(&fTopologyEpoch, __ATOMIC_ACQUIRE);
    if (outActive)
        *outActive = __atomic_load_n(&fActiveDevices, __ATOMIC_ACQUIRE);
    IOLockUnlock(fLock);
    return ret;
}

bool
VirtioMetalDevice::start(IOService *provider)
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
        return false;
    }

    if (!fTransport.attach(fPCIDevice)) {
        IOLog("VirtioMetal: failed to attach VirtIO PCI transport\n");
        fPCIDevice->close(this);
        return false;
    }

    if (!readDeviceConfig()) {
        fTransport.detach();
        fPCIDevice->close(this);
        return false;
    }

    if (!fTransport.sharedMemoryRegion(KMTL_SHM_REGION_ID, &fShmPhys, &fShmLength) ||
        fShmPhys == 0 || fShmLength == 0) {
        if (!isMultiDevice()) {
            IOLog("VirtioMetal: missing shared memory region %u\n", KMTL_SHM_REGION_ID);
            fTransport.detach();
            fPCIDevice->close(this);
            return false;
        }
        fShmPhys = 0;
        fShmLength = 0;
    }

    uint32_t features = fTransport.deviceFeatures(0) & VIRTIO_RING_F_INDIRECT_DESC;
    fIndirect = (features != 0);

    if (!fTransport.negotiateFeatures(features) || !setupQueue() || !setupSlots()) {
        IOLog("VirtioMetal: failed to negotiate features or initialize VQ0\n");
        fTransport.detach();
        fPCIDevice->close(this);
        return false;
    }

    if (!setupInterrupt())
        IOLog("VirtioMetal: no interrupt source, using timed drain\n");

    fTransport.setDriverOk();
    if (fInterruptSource)
        fInterruptSource->enable();

    publishAcceleratorProperties();
    registerService();
    publishDisplayFramebuffer();
    return true;
}

void
VirtioMetalDevice::publishAcceleratorProperties()
{
    char modelBuf[sizeof(((struct kmtl_device_info *)0)->name)];
    bool dormant = isMultiDevice() && activeDevices() == 0;
    strlcpy(modelBuf, dormant ? "VirtioMetal (dormant)" : "VirtioMetal GPU", sizeof(modelBuf));
    uint32_t vendorId = 0;
    uint64_t workingSet = dormant ? 0 : (fConfig.recommended_max_working_set_size ?
        fConfig.recommended_max_working_set_size : fShmLength);

    if (!dormant) {
        IOBufferMemoryDescriptor *infoMem = IOBufferMemoryDescriptor::inTaskWithOptions(
            kernel_task, kIODirectionIn, sizeof(struct kmtl_device_info), PAGE_SIZE);
        if (infoMem) {
            if (infoMem->prepare(kIODirectionIn) == kIOReturnSuccess) {
                struct kmtl_req_hdr req;
                struct kmtl_resp_hdr resp;
                bzero(&req, sizeof(req));
                bzero(&resp, sizeof(resp));
                req.magic   = KMTL_MAGIC;
                req.version = KMTL_PROTO_VERSION;
                req.opcode  = KMTL_OP_GET_DEVICE_INFO;

                bool dmaActive = false;
                IOReturn kr = submitRPC(&req, NULL, 0, &resp, infoMem,
                                        (uint32_t)sizeof(struct kmtl_device_info), &dmaActive);
                if (kr == kIOReturnSuccess && resp.status == KMTL_OK &&
                    resp.extra_len >= sizeof(struct kmtl_device_info)) {
                    struct kmtl_device_info devInfo;
                    memcpy(&devInfo, infoMem->getBytesNoCopy(), sizeof(devInfo));
                    devInfo.name[sizeof(devInfo.name) - 1] = '\0';
                    if (devInfo.name[0] != '\0')
                        strlcpy(modelBuf, devInfo.name, sizeof(modelBuf));
                    if (devInfo.recommended_max_working_set_size > 0)
                        workingSet = devInfo.recommended_max_working_set_size;
                    if (strncmp(modelBuf, "Apple ", 6) == 0) {
                        vendorId = PCI_VID_APPLE;
                    } else {
                        uint64_t hi = devInfo.registry_id >> 32;
                        if (hi > kPciVidMin && hi <= kPciVidMax)
                            vendorId = (uint32_t)hi;
                    }
                } else if (kr == kIOReturnSuccess && resp.status == KMTL_ERR_NOENT) {
                    strlcpy(modelBuf, "VirtioMetal (dormant)", sizeof(modelBuf));
                    workingSet = 0;
                }
                if (!dmaActive) {
                    infoMem->complete(kIODirectionIn);
                    infoMem->release();
                }
            } else {
                infoMem->release();
            }
        }
    }

    setName("VirtioMetal");
    setProperty("IOUserClientClass", "VirtioMetalUserClient");
    setProperty("IOMatchCategory", "IOAccelerator");
    setProperty("CFBundleIdentifier", "sh.kido.driver.virtiometal");
    setProperty("model", modelBuf);
    setProperty("IOName", modelBuf);

    char pluginNameBuf[64];
    strlcpy(pluginNameBuf, "KidoVirtioMetal", sizeof(pluginNameBuf));
    (void)PE_parse_boot_argn("kido_metal_plugin", pluginNameBuf, sizeof(pluginNameBuf));
    setProperty("MetalPluginName", pluginNameBuf);
    setProperty("MetalPluginClassName", "KidoVirtioMTLDevice");
    setProperty("IOAccelRevision", (uint64_t)2, 32);
    setProperty("IOAcceleratorTypes", (uint64_t)1, 32);

    uint32_t gpuCores = 8u;
    setProperty("GPUCoreCount", (uint64_t)gpuCores, 32);
    setProperty("gpu-core-count", (uint64_t)gpuCores, 32);

    /* AppleMetalOpenGLRenderer emits proprietary GLIR shaders rather than Metal AIR;
     * default legacy OpenGL to GLRendererFloat unless explicitly opted in. */
    uint32_t glMetal = 0u;
    if (PE_parse_boot_argn("kido_opengl_metal", &glMetal, sizeof(glMetal)) && glMetal != 0u)
        setProperty("IOGLBundleName", "AppleMetalOpenGLRenderer");

    setProperty("VirtioMetalMultiDevice", isMultiDevice());
    setProperty("VirtioMetalActiveDevices", (uint64_t)activeDevices(), 32);
    setProperty("VirtioMetalTopologyEpoch", topologyEpoch(), 64);
    if (vendorId != 0)
        setProperty("vendor-id", &vendorId, sizeof(vendorId));

    OSDictionary *perf = OSDictionary::withCapacity(2);
    if (perf) {
        OSNumber *allocMem = OSNumber::withNumber(workingSet, 64);
        OSNumber *inUseMem = OSNumber::withNumber((uint64_t)0, 64);
        if (allocMem) {
            perf->setObject("Alloc system memory", allocMem);
            allocMem->release();
        }
        if (inUseMem) {
            perf->setObject("In use system memory", inUseMem);
            inUseMem->release();
        }
        setProperty("PerformanceStatistics", perf);
        perf->release();
    }

    IOLog("VirtioMetal: ready (%s, shm phys=0x%llx len=%llu MiB, %u slots, %u descs%s%s)\n",
          modelBuf, fShmPhys, fShmLength >> 20, fSlotCount, fCmdQueue.queueSize,
          fIndirect ? ", indirect" : "", fUseInterrupts ? ", irq" : ", poll");
}

void
VirtioMetalDevice::publishDisplayFramebuffer()
{
    if ((fConfig.flags & KMTL_FEAT_DISPLAY) == 0)
        return;

    uint32_t noMfb = 0u;
    if (PE_parse_boot_argn("kido_no_mfb", &noMfb, sizeof(noMfb)) && noMfb != 0u)
        return;

    KidoVirtIOMobileFramebuffer *fb = new KidoVirtIOMobileFramebuffer;
    if (!fb)
        return;
    if (!fb->initWithDevice(this)) {
        fb->release();
        return;
    }
    if (!fb->attach(this)) {
        fb->release();
        return;
    }
    if (!fb->start(this)) {
        fb->detach(this);
        fb->release();
        return;
    }
    fDisplayFB = fb;
}

void
VirtioMetalDevice::stop(IOService *provider)
{
    if (fDisplayFB) {
        fDisplayFB->stop(this);
        fDisplayFB->detach(this);
        OSSafeReleaseNULL(fDisplayFB);
    }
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
    fTransport.detach();
    if (fPCIDevice)
        fPCIDevice->close(this);
    super::stop(provider);
}

void
VirtioMetalDevice::free()
{
    OSSafeReleaseNULL(fDisplayFB);
    OSSafeReleaseNULL(fInterruptSource);
    OSSafeReleaseNULL(fWorkLoop);
    if (fSlots) {
        IOFree(fSlots, sizeof(VirtioMetalSlot) * fSlotCount);
        fSlots = NULL;
    }
    if (fSlotMem) {
        fSlotMem->complete();
        OSSafeReleaseNULL(fSlotMem);
    }
    if (fInFlight) {
        IOFree(fInFlight, sizeof(VirtioMetalSlot *) * fCmdQueue.queueSize);
        fInFlight = NULL;
    }
    fTransport.freeQueue(&fCmdQueue);
    if (fQuarantine) {
        if (fQuiesced) {
            for (uint32_t i = 0; i < fQuarantineCount; i++) {
                if (fQuarantine[i].desc) {
                    (void)fQuarantine[i].desc->complete(fQuarantine[i].dir);
                    fQuarantine[i].desc->release();
                }
            }
        }
        IOFree(fQuarantine, sizeof(VirtioMetalQuarantinedEntry) * fQuarantineCap);
        fQuarantine = NULL;
        fQuarantineCount = 0;
        fQuarantineCap = 0;
        fQuarantinedBytes = 0;
    }
    if (fLock) {
        IOLockFree(fLock);
        fLock = NULL;
    }
    OSSafeReleaseNULL(fPCIDevice);
    super::free();
}

void
VirtioMetalDevice::adoptQuarantinedDescriptor(IOMemoryDescriptor *desc, uint64_t bytes, IODirection dir)
{
    if (!desc)
        return;
    if (!fLock)
        return;
    IOLockLock(fLock);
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
    fQuarantinedBytes += bytes;
    IOLockUnlock(fLock);
}

bool
VirtioMetalDevice::setupQueue()
{
    if (!fTransport.initQueue(&fCmdQueue, kCmdQueueIndex, kCmdQueueMaxSize))
        return false;
    if (fCmdQueue.queueSize < kMinQueueSize)
        return false;
    fTransport.enableFreeList(&fCmdQueue);
    fInFlight = (VirtioMetalSlot **)IOMallocZero(sizeof(VirtioMetalSlot *) * fCmdQueue.queueSize);
    return fInFlight != NULL;
}

bool
VirtioMetalDevice::setupSlots()
{
    unsigned count = fCmdQueue.queueSize < kMaxSlots ? fCmdQueue.queueSize : kMaxSlots;
    fSlotMem = IOBufferMemoryDescriptor::inTaskWithOptions(
        kernel_task, kIODirectionInOut, (vm_size_t)count * kSlotBytes, PAGE_SIZE);
    if (!fSlotMem)
        return false;
    if (fSlotMem->prepare() != kIOReturnSuccess) {
        OSSafeReleaseNULL(fSlotMem);
        return false;
    }

    fSlots = (VirtioMetalSlot *)IOMallocZero(sizeof(VirtioMetalSlot) * count);
    if (!fSlots)
        return false;
    fSlotCount = count;

    uint8_t *base = (uint8_t *)fSlotMem->getBytesNoCopy();
    bzero(base, (size_t)count * kSlotBytes);

    for (unsigned i = 0; i < count; i++) {
        VirtioMetalSlot *slot = &fSlots[i];
        IOByteCount segLen = 0;
        uint64_t phys = fSlotMem->getPhysicalSegment((IOByteCount)i * kSlotBytes, &segLen, kIOMemoryMapperNone);
        if (!phys || segLen < kSlotBytes)
            return false;
        uint8_t *va = base + (size_t)i * kSlotBytes;
        slot->req           = (struct kmtl_req_hdr *)(va + kReqOff);
        slot->resp          = (struct kmtl_resp_hdr *)(va + kRespOff);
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
VirtioMetalDevice::setupInterrupt()
{
    int type = 0;
    if (fPCIDevice->getInterruptType(0, &type) != kIOReturnSuccess)
        return false;

    fWorkLoop = IOWorkLoop::workLoop();
    if (!fWorkLoop)
        return false;
    fInterruptSource = IOInterruptEventSource::interruptEventSource(
        this,
        OSMemberFunctionCast(IOInterruptEventAction, this, &VirtioMetalDevice::interruptOccurred),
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
VirtioMetalDevice::interruptOccurred(IOInterruptEventSource *source, int)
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
        handleConfigChangeLocked();
    IOLockUnlock(fLock);
}

void
VirtioMetalDevice::drainLocked()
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
        VirtioMetalSlot *slot = head < vq->queueSize ? fInFlight[head] : NULL;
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
VirtioMetalDevice::updateIrqMaskLocked()
{
    if (!fCmdQueue.avail || fDead)
        return;
    volatile VRingAvailHdr *availHdr = (volatile VRingAvailHdr *)fCmdQueue.avail;
    uint16_t want = (fSpinners > 0 && fSleepers == 0) ? kAvailNoInterrupt : 0u;
    if (__atomic_load_n(&availHdr->flags, __ATOMIC_RELAXED) != want) {
        __atomic_store_n(&availHdr->flags, want, __ATOMIC_RELEASE);
        if (want == 0u) {
            /* Full memory barrier before checking used->idx so no reply can be missed. */
            __atomic_thread_fence(__ATOMIC_SEQ_CST);
            drainLocked();
        }
    }
}

void
VirtioMetalDevice::failLocked(bool broken)
{
    if (fDead)
        return;
    if (broken)
        IOLog("VirtioMetal: device error or timeout, failing device\n");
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
    IOLockWakeup(fLock, &fTopologyEpoch, false);
}

bool
VirtioMetalDevice::tryReserveWiredBytes(uint64_t bytes)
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
VirtioMetalDevice::releaseWiredBytes(uint64_t bytes)
{
    if (bytes == 0)
        return;
    __atomic_sub_fetch(&fWiredBytes, bytes, __ATOMIC_RELEASE);
}

bool
VirtioMetalDevice::claimOwnerUid(uid_t uid)
{
    if (!fLock)
        return false;
    IOLockLock(fLock);
    bool ok = false;
    if (!fUidBound) {
        fBoundUid = uid;
        fUidBound = true;
        ok = true;
    } else if (fBoundUid == uid) {
        ok = true;
    }
    IOLockUnlock(fLock);
    return ok;
}

VirtioMetalSlot *
VirtioMetalDevice::takeSlotLocked()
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
    VirtioMetalSlot *slot = fFreeSlots;
    fFreeSlots = slot->next;
    slot->next = NULL;
    slot->usedLen = 0;
    __atomic_store_n(&slot->replied, false, __ATOMIC_RELAXED);
    return slot;
}

void
VirtioMetalDevice::putSlotLocked(VirtioMetalSlot *slot)
{
    slot->next = fFreeSlots;
    fFreeSlots = slot;
    if (fSlotWaiters)
        IOLockWakeup(fLock, &fFreeSlots, true);
}

uint32_t
VirtioMetalDevice::allocClientId()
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
VirtioMetalDevice::submitRPC(const struct kmtl_req_hdr *req,
                             IOMemoryDescriptor *inDesc, uint32_t inLen,
                             struct kmtl_resp_hdr *resp,
                             IOMemoryDescriptor *outDesc, uint32_t outCap,
                             bool *outDmaActive)
{
    return submitRPCInline(req, 0, inLen, inDesc, resp, 0, outCap, outDesc, outDmaActive);
}

IOReturn
VirtioMetalDevice::submitRPCInline(const struct kmtl_req_hdr *req,
                                   uint64_t inUserPtr, uint32_t inLen,
                                   IOMemoryDescriptor *inDesc,
                                   struct kmtl_resp_hdr *resp,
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

    /* Acquire exclusive ownership of a DMA slot, then build descriptors and copyin outside fLock. */
    IOLockLock(fLock);
    VirtioMetalSlot *slot = takeSlotLocked();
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
        tbl[idx].len   = sizeof(struct kmtl_req_hdr);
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
            tbl[idx].len   = sizeof(struct kmtl_resp_hdr);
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
        directChain[idx++] = { slot->reqPhys, sizeof(struct kmtl_req_hdr), false, false };
        if (inLen > 0) {
            if (useInlineIn)
                directChain[idx++] = { slot->inlineInPhys, inLen, false, false };
            else
                built = fillDirectSegments(directChain, &idx, kCmdQueueMaxSize, inDesc, inLen, false);
        }
        if (built && idx < kCmdQueueMaxSize)
            directChain[idx++] = { slot->respPhys, sizeof(struct kmtl_resp_hdr), true, false };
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

    /*
     * Short bounded lockless poll before falling back to IRQ-driven IOLockSleepDeadline.
     * Re-enters the spin budget if a concurrent caller's completion arrived first so fast
     * RPCs under multi-threaded load still avoid GIC SPI interrupt + scheduler wakeup.
     */
    uint32_t spinUs = (req->opcode == KMTL_OP_WAIT_QUEUE ||
                       req->opcode == KMTL_OP_CREATE_LIBRARY_SOURCE ||
                       req->opcode == KMTL_OP_CREATE_LIBRARY_DATA)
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

    /*
     * Long-running GPU waits/compiles are bounded by the host GPU watchdog and client teardown,
     * so they must not brick the whole VirtIO device on a short client-side timeout.
     */
    bool allowDeviceTimeout = (req->opcode != KMTL_OP_WAIT_QUEUE &&
                               req->opcode != KMTL_OP_COMMIT_COMMAND_BUFFER &&
                               req->opcode != KMTL_OP_CREATE_LIBRARY_SOURCE &&
                               req->opcode != KMTL_OP_CREATE_LIBRARY_DATA &&
                               req->opcode != KMTL_OP_CREATE_COMPUTE_PIPELINE &&
                               req->opcode != KMTL_OP_CREATE_RENDER_PIPELINE &&
                               req->opcode != KMTL_OP_CREATE_FUNCTION &&
                               req->opcode != KMTL_OP_DESTROY_QUEUE &&
                               req->opcode != KMTL_OP_CLIENT_CLOSE &&
                               req->opcode != KMTL_OP_ACQUIRE_DRAWABLE &&
                               req->opcode != KMTL_OP_PRESENT_DRAWABLE);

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
                    IOLog("VirtioMetal: opcode %u client %u timed out after %u ms\n",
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
                    IOLog("VirtioMetal: completion arrived without interrupt, draining on timeout\n");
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
        if (slot->usedLen < sizeof(struct kmtl_resp_hdr)) {
            IOLog("VirtioMetal: short reply (%u bytes) for opcode %u\n", slot->usedLen, req->opcode);
            ret = kIOReturnIOError;
            putSlotLocked(slot);
        } else {
            *resp = *slot->resp;
            ret = kIOReturnSuccess;
            if (useInlineOut && resp->extra_len > 0) {
                uint32_t availExtra = slot->usedLen - (uint32_t)sizeof(struct kmtl_resp_hdr);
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
