/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#define __APPLE_API_UNSTABLE 1
#include "VirtioRNG.h"
#include <IOKit/IOLib.h>
#include <sys/random.h>

#define super IOService
OSDefineMetaClassAndStructors(VirtioRNG, IOService)

enum {
    kRngQueueIndex     = 0,
    kRngQueueMaxSize   = 16,
    kMinQueueSize      = 2,
    kRngChunkBytes     = 64,
    kBootPollTimeoutMs = 500,
    kIsrQueueBit       = 1u,
};

static void
zeroizeBytes(void *buf, size_t len)
{
    volatile uint8_t *p = (volatile uint8_t *)buf;
    for (size_t i = 0; i < len; i++)
        p[i] = 0;
    __asm__ volatile("" : : "r"(p) : "memory");
}

bool
VirtioRNG::start(IOService *provider)
{
    if (!super::start(provider))
        return false;

    fPCIDevice = OSDynamicCast(IOPCIDevice, provider);
    if (!fPCIDevice)
        return false;
    fPCIDevice->retain();

    fLock = IOLockAlloc();
    if (!fLock || !fPCIDevice->open(this))
        return false;
    fPCIOpen = true;

    if (!fTransport.attach(fPCIDevice)) {
        IOLog("VirtioRNG: failed to attach VirtIO PCI transport\n");
        fPCIDevice->close(this);
        fPCIOpen = false;
        return false;
    }
    fTransportAttached = true;

    if (!fTransport.negotiateFeatures(0) || !setupQueue() || !setupBuffer()) {
        IOLog("VirtioRNG: failed to initialize VQ0 or DMA entropy buffer\n");
        fTransport.detach();
        fTransportAttached = false;
        fPCIDevice->close(this);
        fPCIOpen = false;
        return false;
    }

    if (!setupInterrupt())
        IOLog("VirtioRNG: no interrupt source, using boot poll fallback\n");

    fTransport.setDriverOk();

    IOLockLock(fLock);
    bool armed = armRequestLocked();
    IOLockUnlock(fLock);
    if (!armed) {
        IOLog("VirtioRNG: failed to queue initial entropy descriptor\n");
        if (fInterruptSource) {
            fInterruptSource->disable();
            if (fWorkLoop)
                fWorkLoop->removeEventSource(fInterruptSource);
            OSSafeReleaseNULL(fInterruptSource);
        }
        fTransport.detach();
        fTransportAttached = false;
        fPCIDevice->close(this);
        fPCIOpen = false;
        return false;
    }

    if (fInterruptSource) {
        fPCIDevice->configWrite16(kIOPCIConfigCommand,
            fPCIDevice->configRead16(kIOPCIConfigCommand) & ~kIOPCICommandInterruptDisable);
        fInterruptSource->enable();
    }

    IOLog("VirtioRNG: attached (vendor=0x%04x device=0x%04x vq0=%u chunk=%u irq=%d)\n",
          (unsigned)fPCIDevice->configRead16(kIOPCIConfigVendorID),
          (unsigned)fPCIDevice->configRead16(kIOPCIConfigDeviceID),
          (unsigned)fQueue.queueSize,
          (unsigned)kRngChunkBytes,
          fUseInterrupts ? 1 : 0);

    // Kick VQ0 once at boot to seed XNU immediately with host CSPRNG entropy.
    // On completion, the handler feeds write_random(), zeroizes the DMA buffer,
    // and re-queues a fresh 64-byte writable descriptor WITHOUT kicking again
    // so the VM stays armed for instant host entropy injection on fork restore.
    fTransport.notify(&fQueue);

    if (!fUseInterrupts) {
        uint32_t usedLen = 0;
        uint16_t head = 0;
        if (fTransport.pollForCompletion(&fQueue, kBootPollTimeoutMs, &usedLen, &head)) {
            IOLockLock(fLock);
            fTransport.freeDescChain(&fQueue, head);
            if (fArmed && head == fArmedHead)
                fArmed = false;
            consumeEntropyLocked(usedLen);
            armRequestLocked();
            IOLockUnlock(fLock);
        } else {
            IOLog("VirtioRNG: boot entropy poll timed out\n");
        }
    }

    setName("VirtioRNG");
    registerService();
    return true;
}

void
VirtioRNG::stop(IOService *provider)
{
    if (fLock) {
        IOLockLock(fLock);
        __atomic_store_n(&fDead, true, __ATOMIC_RELEASE);
        IOLockUnlock(fLock);
    } else {
        __atomic_store_n(&fDead, true, __ATOMIC_RELEASE);
    }

    if (fInterruptSource) {
        fInterruptSource->disable();
        if (fWorkLoop)
            fWorkLoop->removeEventSource(fInterruptSource);
        OSSafeReleaseNULL(fInterruptSource);
    }

    if (fTransportAttached) {
        fTransport.detach();
        fTransportAttached = false;
    }

    if (fEntropyBuf)
        zeroizeBytes(fEntropyBuf, kRngChunkBytes);

    if (fPCIOpen && fPCIDevice) {
        fPCIDevice->close(this);
        fPCIOpen = false;
    }

    super::stop(provider);
}

void
VirtioRNG::free()
{
    if (fInterruptSource) {
        fInterruptSource->disable();
        if (fWorkLoop)
            fWorkLoop->removeEventSource(fInterruptSource);
        OSSafeReleaseNULL(fInterruptSource);
    }
    OSSafeReleaseNULL(fWorkLoop);

    if (fEntropyMem) {
        if (fEntropyBuf)
            zeroizeBytes(fEntropyBuf, kRngChunkBytes);
        fEntropyMem->complete(kIODirectionInOut);
        OSSafeReleaseNULL(fEntropyMem);
        fEntropyBuf = NULL;
        fEntropyPhys = 0;
    }

    fTransport.freeQueue(&fQueue);

    if (fLock) {
        IOLockFree(fLock);
        fLock = NULL;
    }

    OSSafeReleaseNULL(fPCIDevice);
    super::free();
}

bool
VirtioRNG::setupQueue()
{
    if (!fTransport.initQueue(&fQueue, kRngQueueIndex, kRngQueueMaxSize))
        return false;
    if (fQueue.queueSize < kMinQueueSize)
        return false;
    fTransport.enableFreeList(&fQueue);
    return true;
}

bool
VirtioRNG::setupBuffer()
{
    fEntropyMem = IOBufferMemoryDescriptor::inTaskWithOptions(
        kernel_task, kIODirectionInOut, PAGE_SIZE, PAGE_SIZE);
    if (!fEntropyMem)
        return false;
    if (fEntropyMem->prepare(kIODirectionInOut) != kIOReturnSuccess) {
        OSSafeReleaseNULL(fEntropyMem);
        return false;
    }

    IOByteCount segLen = 0;
    uint64_t phys = fEntropyMem->getPhysicalSegment(0, &segLen, kIOMemoryMapperNone);
    if (!phys || segLen < kRngChunkBytes) {
        fEntropyMem->complete(kIODirectionInOut);
        OSSafeReleaseNULL(fEntropyMem);
        return false;
    }

    fEntropyBuf = (uint8_t *)fEntropyMem->getBytesNoCopy();
    fEntropyPhys = phys;
    zeroizeBytes(fEntropyBuf, PAGE_SIZE);
    return true;
}

bool
VirtioRNG::setupInterrupt()
{
    int type = 0;
    if (fPCIDevice->getInterruptType(0, &type) != kIOReturnSuccess)
        return false;

    fWorkLoop = IOWorkLoop::workLoop();
    if (!fWorkLoop)
        return false;

    fInterruptSource = IOInterruptEventSource::interruptEventSource(
        this,
        OSMemberFunctionCast(IOInterruptEventAction, this, &VirtioRNG::interruptOccurred),
        fPCIDevice, 0);
    if (!fInterruptSource || fWorkLoop->addEventSource(fInterruptSource) != kIOReturnSuccess) {
        OSSafeReleaseNULL(fInterruptSource);
        OSSafeReleaseNULL(fWorkLoop);
        return false;
    }

    fUseInterrupts = true;
    return true;
}

bool
VirtioRNG::armRequestLocked()
{
    if (fDead || fArmed || !fEntropyPhys)
        return false;

    VirtIOChainEntry entry;
    entry.addr     = fEntropyPhys;
    entry.len      = kRngChunkBytes;
    entry.write    = true;
    entry.indirect = false;

    int head = fTransport.addDescChainFree(&fQueue, &entry, 1);
    if (head < 0)
        return false;

    fArmedHead = (uint16_t)head;
    fArmed = true;
    return true;
}

void
VirtioRNG::consumeEntropyLocked(uint32_t usedLen)
{
    if (!fEntropyBuf)
        return;

    uint32_t bytes = usedLen > kRngChunkBytes ? kRngChunkBytes : usedLen;
    if (bytes > 0) {
        uint8_t sample[kRngChunkBytes];
        OSSynchronizeIO();
        memcpy(sample, fEntropyBuf, bytes);
        zeroizeBytes(fEntropyBuf, kRngChunkBytes);

        write_random(sample, (u_int)bytes);
        zeroizeBytes(sample, sizeof(sample));

        fReseedCount++;
        fTotalBytes += bytes;
        IOLog("VirtioRNG: fed %u bytes of host CSPRNG entropy into XNU kernel pool (reseed #%llu, total %llu bytes)\n",
              (unsigned)bytes,
              (unsigned long long)fReseedCount,
              (unsigned long long)fTotalBytes);
    } else {
        zeroizeBytes(fEntropyBuf, kRngChunkBytes);
    }
}

void
VirtioRNG::drainAndRearmLocked()
{
    if (fDead)
        return;

    uint32_t usedLen = 0;
    uint16_t head = 0;
    uint16_t pending = (uint16_t)(((volatile VRingUsedHdr *)fQueue.used)->idx - fQueue.lastUsedIdx);
    if (pending > fQueue.queueSize)
        pending = fQueue.queueSize;

    while (pending-- && fTransport.pollForCompletion(&fQueue, 0, &usedLen, &head)) {
        if (head < fQueue.queueSize)
            fTransport.freeDescChain(&fQueue, head);
        if (fArmed && head == fArmedHead)
            fArmed = false;
        consumeEntropyLocked(usedLen);
    }

    // Re-arm VQ0 with a fresh 64-byte writable descriptor WITHOUT calling
    // notify(), so the host never busy-loops while the VM is always ready
    // to receive immediate entropy injection on fork restore.
    if (!fArmed && !armRequestLocked())
        IOLog("VirtioRNG: failed to re-arm VQ0 descriptor\n");
}

void
VirtioRNG::interruptOccurred(IOInterruptEventSource *source, int)
{
    if (__atomic_load_n(&fDead, __ATOMIC_ACQUIRE)) {
        source->disable();
        return;
    }

    uint8_t isr = fTransport.readIsr();
    if (!(isr & kIsrQueueBit))
        return;

    IOLockLock(fLock);
    drainAndRearmLocked();
    IOLockUnlock(fLock);
}
