/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#include <IOKit/IOService.h>
#include <IOKit/IOLocks.h>
#include <IOKit/IOWorkLoop.h>
#include <IOKit/IOInterruptEventSource.h>
#include <IOKit/IOBufferMemoryDescriptor.h>
#include <IOKit/IOMemoryDescriptor.h>
#include <IOKit/pci/IOPCIDevice.h>
#include <sys/types.h>
#include "IOVirtIOTransport.h"
#include "kmtl_proto.h"

struct VirtioMetalSlot;
struct VirtioMetalQuarantinedEntry {
    IOMemoryDescriptor *desc;
    uint64_t bytes;
    IODirection dir;
};
class KidoVirtIOMobileFramebuffer;

class IOAccelerator : public IOService {
    OSDeclareDefaultStructors(IOAccelerator)
};

class VirtioMetalDevice : public IOAccelerator {
    OSDeclareDefaultStructors(VirtioMetalDevice)

public:
    bool start(IOService *provider) override;
    void stop(IOService *provider) override;
    void free() override;

    uint32_t allocClientId();
    uint64_t shmPhys() const { return fShmPhys; }
    uint64_t shmLength() const { return fShmLength; }
    const struct kmtl_device_config &deviceConfig() const { return fConfig; }
    bool isMultiDevice() const { return (fConfig.flags & KMTL_FEAT_MULTI_DEVICE) != 0; }
    uint64_t topologyEpoch() const;
    uint32_t activeDevices() const;
    IOReturn waitForTopologyChange(uint64_t lastSeenEpoch, uint32_t timeoutMs,
                                   uint64_t *outEpoch, uint32_t *outActive);

    bool tryReserveWiredBytes(uint64_t bytes);
    void releaseWiredBytes(uint64_t bytes);
    void adoptQuarantinedDescriptor(IOMemoryDescriptor *desc, uint64_t bytes, IODirection dir);
    bool claimOwnerUid(uid_t uid);

    enum {
        kMaxInlineInBytes  = 2048u,
        kMaxInlineOutBytes = 512u,
        kMaxTopoTimeoutMs  = 60000u,
    };

    IOReturn submitRPC(const struct kmtl_req_hdr *req,
                       IOMemoryDescriptor *inDesc, uint32_t inLen,
                       struct kmtl_resp_hdr *resp,
                       IOMemoryDescriptor *outDesc, uint32_t outCap,
                       bool *outDmaActive = NULL);

    IOReturn submitRPCInline(const struct kmtl_req_hdr *req,
                             uint64_t inUserPtr, uint32_t inLen,
                             IOMemoryDescriptor *inDesc,
                             struct kmtl_resp_hdr *resp,
                             uint64_t outUserPtr, uint32_t outCap,
                             IOMemoryDescriptor *outDesc,
                             bool *outDmaActive = NULL);

private:
    bool readDeviceConfig();
    void refreshDeviceConfigLocked();
    void handleConfigChangeLocked();
    bool setupQueue();
    bool setupSlots();
    bool setupInterrupt();
    void publishAcceleratorProperties();
    void publishDisplayFramebuffer();
    void interruptOccurred(IOInterruptEventSource *source, int count);
    void drainLocked();
    void updateIrqMaskLocked();
    void failLocked(bool broken);
    VirtioMetalSlot *takeSlotLocked();
    void putSlotLocked(VirtioMetalSlot *slot);

    IOPCIDevice *fPCIDevice;
    IOVirtIOTransport fTransport;
    VirtQueue fCmdQueue;
    VirtioMetalSlot **fInFlight;
    IOBufferMemoryDescriptor *fSlotMem;
    VirtioMetalSlot *fSlots;
    VirtioMetalSlot *fFreeSlots;
    unsigned fSlotCount;
    unsigned fSlotWaiters;
    unsigned fSpinners;
    unsigned fSleepers;

    IOLock *fLock;
    IOWorkLoop *fWorkLoop;
    IOInterruptEventSource *fInterruptSource;
    KidoVirtIOMobileFramebuffer *fDisplayFB;

    struct kmtl_device_config fConfig;
    uint64_t fTopologyEpoch;
    uint32_t fActiveDevices;
    uint64_t fShmPhys;
    uint64_t fShmLength;
    uint64_t fWiredBytes;
    VirtioMetalQuarantinedEntry *fQuarantine;
    uint32_t fQuarantineCount;
    uint32_t fQuarantineCap;
    uint64_t fQuarantinedBytes;
    uint32_t fNextClientId;
    uid_t fBoundUid;
    bool fUidBound;

    bool fIndirect;
    bool fUseInterrupts;
    bool fDead;
    bool fQuiesced;
    bool fLostInterrupt;
};
