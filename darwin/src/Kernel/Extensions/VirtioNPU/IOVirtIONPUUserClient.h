/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#include <IOKit/IOUserClient.h>
#include <IOKit/IOLocks.h>
#include <IOKit/IOMemoryDescriptor.h>
#include "IOVirtIONPU.h"

class IOVirtIONPUUserClient : public IOUserClient {
    OSDeclareDefaultStructors(IOVirtIONPUUserClient)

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
    IOReturn handleGetDeviceInfo(IOExternalMethodArguments *args);
    IOReturn handleSubmit(IOExternalMethodArguments *args, bool asyncMode);
    IOReturn handlePollCompletion(IOExternalMethodArguments *args);
    IOReturn validateUserPayload(const struct knpu_uc_call *call, bool asyncMode,
                                 uint64_t shmLen, uint32_t pageSize,
                                 uint64_t *outAllocBytes);
    void closeClient();

    task_t fTask;
    IOVirtIONPU *fDevice;
    IOLock *fLifecycleLock;
    IOLock *fLock;
    uint32_t fOpenType;
    uint32_t fClientId;
    uint32_t fActiveRpcCount;
    uint64_t fLastSubmittedSeq;
    bool fClientOpened;
    bool fClosed;
};
