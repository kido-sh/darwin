/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#include <IOKit/IOUserClient.h>
#include <IOKit/IOLocks.h>
#include <IOKit/IOMemoryDescriptor.h>
#include "VirtioMetalDevice.h"

struct VirtioMetalBufferEntry {
    uint64_t handle;
    uint64_t shmOffset;
    uint64_t alignedLen;
    IOMemoryDescriptor *memDesc;
    IOMemoryMap *memMap;
    bool isGuestPinned;
};

class VirtioMetalUserClient : public IOUserClient {
    OSDeclareDefaultStructors(VirtioMetalUserClient)

public:
    bool initWithTask(task_t owningTask, void *securityToken, UInt32 type) override;
    bool start(IOService *provider) override;
    void stop(IOService *provider) override;
    void free() override;

    IOReturn clientClose() override;
    IOReturn clientDied() override;
    IOReturn externalMethod(uint32_t selector, IOExternalMethodArguments *args,
                            IOExternalMethodDispatch *dispatch, OSObject *target,
                            void *reference) override;
    IOReturn clientMemoryForType(UInt32 type, IOOptionBits *options,
                                 IOMemoryDescriptor **memory) override;

private:
    IOReturn handleRPC(IOExternalMethodArguments *args);
    IOReturn handleMapBuffer(IOExternalMethodArguments *args);
    IOReturn handleUnmapBuffer(IOExternalMethodArguments *args);
    IOReturn handleOpenSlot(IOExternalMethodArguments *args);
    IOReturn handleWaitTopology(IOExternalMethodArguments *args);
    IOReturn handleMapCompletion(IOExternalMethodArguments *args);
    IOReturn handleCreateGuestBuffer(IOExternalMethodArguments *args);
    bool recordBufferLocked(uint64_t handle, uint64_t shmOffset, uint64_t alignedLen,
                            IOMemoryDescriptor *pinnedDesc = NULL, bool isGuestPinned = false);
    bool removeBufferLocked(uint64_t handle, IOMemoryDescriptor **outDesc, IOMemoryMap **outMap,
                            bool *outGuestPinned = NULL, uint64_t *outAlignedLen = NULL,
                            bool refundQuota = true);
    void quarantineDescriptorLocked(IOMemoryDescriptor *desc, uint64_t bytes,
                                    IODirection dir, bool addQuota);
    VirtioMetalBufferEntry *findBufferLocked(uint64_t handle);
    void closeClient();

    task_t fTask;
    VirtioMetalDevice *fDevice;
    IOLock *fBufLifecycleLock;
    IOLock *fLock;
    uint32_t fOpenType;
    uint32_t fClientId;
    uint32_t fSlotId;
    uint32_t fSlotGeneration;
    uint32_t fActiveRpcCount;
    bool fClientOpened;
    bool fClosed;

    VirtioMetalBufferEntry *fBuffers;
    uint32_t fBufferCount;
    uint32_t fBufferCap;
    uint64_t fPinnedBytes;

    VirtioMetalQuarantinedEntry *fQuarantine;
    uint32_t fQuarantineCount;
    uint32_t fQuarantineCap;

    IOMemoryDescriptor *fCompDesc;
    IOMemoryMap *fCompMap;
    uint64_t fCompShmOffset;
    uint64_t fCompLen;
    uint32_t fCompSlotCount;
};
