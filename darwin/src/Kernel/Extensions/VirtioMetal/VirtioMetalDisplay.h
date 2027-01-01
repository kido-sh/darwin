/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#include <IOKit/IOService.h>
#include <IOKit/IOUserClient.h>
#include <IOKit/IOLocks.h>
#include "kmtl_proto.h"

class VirtioMetalDevice;

class KidoVirtIOMobileFramebuffer : public IOService {
    OSDeclareDefaultStructors(KidoVirtIOMobileFramebuffer)

public:
    bool initWithDevice(VirtioMetalDevice *device);
    bool start(IOService *provider) override;
    void stop(IOService *provider) override;
    void free() override;

    VirtioMetalDevice *metalDevice() const { return fDevice; }

    void getDisplaySize(uint32_t *outWidth, uint32_t *outHeight);
    void getCanvasSize(uint32_t *outWidth, uint32_t *outHeight);
    IOReturn setCanvasSize(uint32_t width, uint32_t height);
    IOReturn setDigitalOutMode(uint32_t colorId, uint32_t timingId);
    void getDigitalOutMode(uint32_t *outColorId, uint32_t *outTimingId);
    uint64_t digitalOutState() const;
    uint32_t displayId() const { return fDisplayId; }
    IOReturn setPowerState(bool powered);
    uint32_t colorRemapMode();
    void setColorRemapMode(uint32_t mode);
    IOReturn setGammaTable(const void *data, uint32_t len);
    IOReturn getGammaTable(void *outData, uint32_t len);
    IOReturn submitSwap(uint32_t surfaceId, const uint8_t *iosurfToken,
                        bool hasToken, uint64_t targetTimeNs);
    void releaseDisplaySession();

    enum {
        kDefaultWidth       = 1920u,
        kDefaultHeight      = 1080u,
        kDefaultRefreshMhz  = 60000u,
        kDefaultTimingId    = 1000u,
        kDefaultColorId     = 100u,
        kGammaTableBytes    = 0xc0cu,
        kMinCanvasWidth     = 640u,
        kMinCanvasHeight    = 480u,
        kMaxCanvasWidth     = 7680u,
        kMaxCanvasHeight    = 4320u,
        kMaxSwapLayers      = 4u,
    };

private:
    void publishDisplayProperties();
    IOReturn ensureDisplaySessionLocked();
    void teardownDisplaySessionLocked();

    VirtioMetalDevice *fDevice;
    IOLock *fLock;

    uint32_t fDisplayId;
    uint32_t fWidth;
    uint32_t fHeight;
    uint32_t fCanvasWidth;
    uint32_t fCanvasHeight;
    uint32_t fRefreshMhz;
    uint32_t fTimingId;
    uint32_t fColorId;
    uint32_t fColorRemapMode;
    uint64_t fDigitalOutState;
    bool fPowered;

    uint32_t fDisplayClientId;
    uint64_t fSurfaceHandle;
    bool fSessionOpen;

    uint8_t *fGammaTable;
    bool fGammaValid;
};

class IOMobileFramebufferVirtioUserClient : public IOUserClient {
    OSDeclareDefaultStructors(IOMobileFramebufferVirtioUserClient)

public:
    bool initWithTask(task_t owningTask, void *securityToken, UInt32 type) override;
    bool start(IOService *provider) override;
    void stop(IOService *provider) override;
    void free() override;

    IOReturn clientClose() override;
    IOReturn externalMethod(uint32_t selector, IOExternalMethodArguments *args,
                            IOExternalMethodDispatch *dispatch, OSObject *target,
                            void *reference) override;

private:
    void closeClient();
    IOReturn handleSwapSubmit(const void *structIn, uint32_t structInSize);

    task_t fTask;
    KidoVirtIOMobileFramebuffer *fFramebuffer;
    IOLock *fLock;
    bool fClosed;
    bool fSwapOpen;
    uint32_t fNextSwapId;
    uint32_t fLastCompletedSwapId;
    uint32_t fLastSurfaceIds[KidoVirtIOMobileFramebuffer::kMaxSwapLayers];
};
