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
#include "knpu_proto.h"
#include "knpu_uc_abi.h"

struct IOVirtIONPUSlot;

class IOVirtIONPU : public IOService {
    OSDeclareDefaultStructors(IOVirtIONPU)

public:
    bool start(IOService *provider) override;
    void stop(IOService *provider) override;
    void free() override;

    uint32_t allocClientId();
    uint64_t shmPhys() const { return fShmPhys; }
    uint64_t shmLength() const { return fShmLength; }
    uint32_t hostPageSize() const { return fHostPageSize; }
    uint32_t maxQueueDepth() const { return fMaxInflight; }
    uint32_t deviceInfoFlags() const;
    const struct knpu_dev_cfg &deviceConfig() const { return fConfig; }

    bool readCompletionSlot(struct knpu_comp_slot *outSlot) const;
    bool tryReserveWiredBytes(uint64_t bytes);
    void releaseWiredBytes(uint64_t bytes);
    bool claimOwnerUid(uid_t uid, bool bindIfUnbound);

    enum {
        kMaxInlineInBytes  = 2048u,
        kMaxInlineOutBytes = 512u,
    };

    IOReturn submitRPC(const struct knpu_req_hdr *req,
                       IOMemoryDescriptor *inDesc, uint32_t inLen,
                       struct knpu_resp_hdr *resp,
                       IOMemoryDescriptor *outDesc, uint32_t outCap,
                       bool *outDmaActive = NULL);

    IOReturn submitRPCInline(const struct knpu_req_hdr *req,
                             uint64_t inUserPtr, uint32_t inLen,
                             IOMemoryDescriptor *inDesc,
                             struct knpu_resp_hdr *resp,
                             uint64_t outUserPtr, uint32_t outCap,
                             IOMemoryDescriptor *outDesc,
                             bool *outDmaActive = NULL);

private:
    bool readDeviceConfig();
    void refreshDeviceConfigLocked();
    bool setupQueue();
    bool setupSlots();
    bool setupCompletionPage();
    bool setupInterrupt();
    void publishDeviceProperties();
    void interruptOccurred(IOInterruptEventSource *source, int count);
    void drainLocked();
    void updateIrqMaskLocked();
    void failLocked(bool broken);
    IOVirtIONPUSlot *takeSlotLocked();
    void putSlotLocked(IOVirtIONPUSlot *slot);

    IOPCIDevice *fPCIDevice;
    IOVirtIOTransport fTransport;
    VirtQueue fCmdQueue;
    IOVirtIONPUSlot **fInFlight;
    IOBufferMemoryDescriptor *fSlotMem;
    IOVirtIONPUSlot *fSlots;
    IOVirtIONPUSlot *fFreeSlots;
    unsigned fSlotCount;
    unsigned fSlotWaiters;
    unsigned fSpinners;
    unsigned fSleepers;

    IOLock *fLock;
    IOWorkLoop *fWorkLoop;
    IOInterruptEventSource *fInterruptSource;

    IOMemoryDescriptor *fCompPageDesc;
    IOMemoryMap *fCompPageMap;
    volatile const struct knpu_comp_slot *fCompSlot;

    struct knpu_dev_cfg fConfig;
    uint64_t fShmPhys;
    uint64_t fShmLength;
    uint32_t fHostPageSize;
    uint32_t fMaxInflight;
    uint64_t fWiredBytes;
    uint32_t fNextClientId;
    uid_t fBoundUid;
    bool fUidBound;

    bool fIndirect;
    bool fUseInterrupts;
    bool fDead;
    bool fQuiesced;
    bool fLostInterrupt;
};
