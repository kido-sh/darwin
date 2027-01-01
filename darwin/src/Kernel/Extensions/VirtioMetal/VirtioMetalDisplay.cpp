/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "VirtioMetalDisplay.h"
#include "VirtioMetalDevice.h"
#include <IOKit/IOLib.h>
#include <IOKit/IOBufferMemoryDescriptor.h>
#include <kern/clock.h>
#include <string.h>

#define mfb_super IOService
OSDefineMetaClassAndStructors(KidoVirtIOMobileFramebuffer, IOService)

#define uc_super IOUserClient
OSDefineMetaClassAndStructors(IOMobileFramebufferVirtioUserClient, IOUserClient)

namespace {

enum {
    kMfbSelSwapBegin             = 4u,
    kMfbSelSwapSubmit            = 5u,
    kMfbSelSwapWait              = 6u,
    kMfbSelGetID                 = 7u,
    kMfbSelGetDisplaySize        = 8u,
    kMfbSelRequestPowerChange    = 12u,
    kMfbSelEnableStats           = 13u,
    kMfbSelSetFlags              = 14u,
    kMfbSelSetDebugFlags         = 15u,
    kMfbSelSetGammaTable         = 17u,
    kMfbSelIsMainDisplay         = 18u,
    kMfbSelSwapSignal            = 20u,
    kMfbSelSetDisplayDevice      = 22u,
    kMfbSelSetDigitalOutMode     = 23u,
    kMfbSelGetHDCPDownstream     = 24u,
    kMfbSelGetDigitalOutState    = 25u,
    kMfbSelGetGammaTable         = 27u,
    kMfbSelEnableDithering       = 30u,
    kMfbSelSetUnderrunColor      = 31u,
    kMfbSelEnablePowerSavings    = 33u,
    kMfbSelGetExtMirrorCap       = 42u,
    kMfbSelSetRenderingAngle     = 43u,
    kMfbSelSetOverscanSafe       = 44u,
    kMfbSelSurfaceReplaceable    = 49u,
    kMfbSelSetBrightnessCorr     = 50u,
    kMfbSelSetColorRemapMode     = 51u,
    kMfbSelSwapCancel            = 52u,
    kMfbSelSetCanvasSize         = 53u,
    kMfbSelSetMatrix             = 55u,
    kMfbSelGetColorRemapMode     = 57u,
    kMfbSelSPLCSetBrightness     = 66u,
    kMfbSelSPLCGetBrightness     = 67u,
    kMfbSelSetParameter          = 68u,
    kMfbSelSwapSetColorMatrix    = 69u,
    kMfbSelSetNotify             = 72u,
    kMfbSelSetTagMask            = 73u,
    kMfbSelSupportedFrameInfo    = 74u,
    kMfbSelGetCurAbsTime         = 77u,
    kMfbSelSetBlock              = 78u,
    kMfbSelGetBlock              = 79u,
    kMfbSelGetLinkQuality        = 80u,
    kMfbSelSwapCancelAll         = 81u,
    kMfbSelGetProtectionOptions  = 82u,
    kMfbSelDisplayedFbSurface    = 83u,
    kMfbSelSetContrast           = 84u,
    kMfbSelAnnounceNextSwapPTS   = 87u,
    kMfbSelMapDisplayType        = 88u,
    kMfbSelSetClamshellState     = 89u,
    kMfbSelSwapGetCurrent        = 91u,
    kMfbSelSwapCancelAllGetCur   = 92u,

    kMfbBlockDigitalOutMode      = 0x41u,
    kMfbBrightnessUnity          = 0x10000u,
    kMfbHdcpOutBytes             = 0x10u,
    kMfbMirrorCapOutBytes        = 0x14u,
    kMfbDefaultPixelFormat       = 80u, /* MTLPixelFormatBGRA8Unorm */
    kMfbDefaultDrawables         = 3u,
};

struct KidoMfbSwapHeader {
    uint64_t targetTimestamp;
    uint32_t swapId;
    uint32_t surfaceId;
};

static inline uint64_t
readCntpct(void)
{
    uint64_t ticks = 0;
#if defined(__aarch64__)
    __asm__ volatile("mrs %0, cntpct_el0" : "=r"(ticks));
#else
    clock_get_uptime(&ticks);
#endif
    return ticks;
}

} // namespace

bool
KidoVirtIOMobileFramebuffer::initWithDevice(VirtioMetalDevice *device)
{
    if (!device || !mfb_super::init())
        return false;

    fLock = IOLockAlloc();
    if (!fLock)
        return false;

    fDevice = device;
    fDevice->retain();
    fDisplayId = 1u;
    fWidth = kDefaultWidth;
    fHeight = kDefaultHeight;
    fCanvasWidth = kDefaultWidth;
    fCanvasHeight = kDefaultHeight;
    fRefreshMhz = kDefaultRefreshMhz;
    fTimingId = kDefaultTimingId;
    fColorId = kDefaultColorId;
    fColorRemapMode = 0u;
    fDigitalOutState = 1u;
    fPowered = true;
    fDisplayClientId = 0u;
    fSurfaceHandle = 0u;
    fSessionOpen = false;
    fGammaTable = NULL;
    fGammaValid = false;
    return true;
}

bool
KidoVirtIOMobileFramebuffer::start(IOService *provider)
{
    if (!mfb_super::start(provider))
        return false;

    publishDisplayProperties();
    registerService();
    return true;
}

void
KidoVirtIOMobileFramebuffer::publishDisplayProperties()
{
    setName("KidoVirtIOMobileFramebuffer");
    setProperty("IOClass", "KidoVirtIOMobileFramebuffer");
    setProperty("IOMatchCategory", "IOMobileFramebuffer");
    setProperty("IOUserClientClass", "IOMobileFramebufferVirtioUserClient");
    setProperty("AAPL,display-alias", (uint64_t)0, 32);
    setProperty("external", kOSBooleanTrue);
    setProperty("IOFBWaitCursorFrames", (uint64_t)1, 32);
    setProperty("display-width", (uint64_t)fWidth, 32);
    setProperty("display-height", (uint64_t)fHeight, 32);
    setProperty("canvas-width", (uint64_t)fCanvasWidth, 32);
    setProperty("canvas-height", (uint64_t)fCanvasHeight, 32);
    setProperty("refresh-rate-mhz", (uint64_t)fRefreshMhz, 32);

    OSDictionary *timingEntry = OSDictionary::withCapacity(4);
    if (timingEntry) {
        OSNumber *idNum = OSNumber::withNumber((uint64_t)fTimingId, 32);
        OSNumber *wNum = OSNumber::withNumber((uint64_t)fWidth, 32);
        OSNumber *hNum = OSNumber::withNumber((uint64_t)fHeight, 32);
        OSNumber *hzNum = OSNumber::withNumber((uint64_t)((fRefreshMhz / 1000u) << 16), 32);
        if (idNum) { timingEntry->setObject("ID", idNum); idNum->release(); }
        if (wNum)  { timingEntry->setObject("HorizontalActive", wNum); wNum->release(); }
        if (hNum)  { timingEntry->setObject("VerticalActive", hNum); hNum->release(); }
        if (hzNum) { timingEntry->setObject("VerticalScanRate", hzNum); hzNum->release(); }

        OSArray *timings = OSArray::withCapacity(1);
        if (timings) {
            timings->setObject(timingEntry);
            setProperty("TimingElements", timings);
            timings->release();
        }
        timingEntry->release();
    }

    OSDictionary *colorEntry = OSDictionary::withCapacity(3);
    if (colorEntry) {
        OSNumber *cidNum = OSNumber::withNumber((uint64_t)fColorId, 32);
        OSNumber *depthNum = OSNumber::withNumber((uint64_t)8, 32);
        OSNumber *encNum = OSNumber::withNumber((uint64_t)1, 32);
        if (cidNum)   { colorEntry->setObject("ID", cidNum); cidNum->release(); }
        if (depthNum) { colorEntry->setObject("Depth", depthNum); depthNum->release(); }
        if (encNum)   { colorEntry->setObject("PixelEncoding", encNum); encNum->release(); }

        OSArray *colors = OSArray::withCapacity(1);
        if (colors) {
            colors->setObject(colorEntry);
            setProperty("ColorElements", colors);
            colors->release();
        }
        colorEntry->release();
    }
}

IOReturn
KidoVirtIOMobileFramebuffer::ensureDisplaySessionLocked()
{
    if (!fDevice)
        return kIOReturnNotReady;
    if ((fDevice->deviceConfig().flags & KMTL_FEAT_DISPLAY) == 0)
        return kIOReturnUnsupported;
    if (fSessionOpen && fSurfaceHandle != 0)
        return kIOReturnSuccess;

    uint32_t clientId = fDisplayClientId;
    if (!fSessionOpen) {
        clientId = fDevice->allocClientId();
        struct kmtl_req_hdr openReq;
        struct kmtl_resp_hdr openResp;
        bzero(&openReq, sizeof(openReq));
        bzero(&openResp, sizeof(openResp));
        openReq.magic     = KMTL_MAGIC;
        openReq.version   = KMTL_PROTO_VERSION;
        openReq.opcode    = KMTL_OP_CLIENT_OPEN;
        openReq.client_id = clientId;
        IOReturn kr = fDevice->submitRPC(&openReq, NULL, 0, &openResp, NULL, 0);
        if (kr != kIOReturnSuccess || openResp.status != KMTL_OK)
            return kIOReturnIOError;
        fDisplayClientId = clientId;
        fSessionOpen = true;
    }

    IOBufferMemoryDescriptor *inDesc = IOBufferMemoryDescriptor::inTaskWithOptions(
        kernel_task, kIODirectionOut, sizeof(struct kmtl_surface_desc), PAGE_SIZE);
    IOBufferMemoryDescriptor *outDesc = IOBufferMemoryDescriptor::inTaskWithOptions(
        kernel_task, kIODirectionIn, sizeof(struct kmtl_surface_info), PAGE_SIZE);
    if (!inDesc || !outDesc) {
        OSSafeReleaseNULL(inDesc);
        OSSafeReleaseNULL(outDesc);
        return kIOReturnNoMemory;
    }

    IOReturn ret = kIOReturnIOError;
    if (inDesc->prepare(kIODirectionOut) == kIOReturnSuccess) {
        if (outDesc->prepare(kIODirectionIn) == kIOReturnSuccess) {
            struct kmtl_surface_desc *sdesc =
                (struct kmtl_surface_desc *)inDesc->getBytesNoCopy();
            bzero(sdesc, sizeof(*sdesc));
            sdesc->width = fWidth;
            sdesc->height = fHeight;
            sdesc->pixel_format = kMfbDefaultPixelFormat;
            sdesc->drawable_count = kMfbDefaultDrawables;
            sdesc->flags = KMTL_SURFACE_FLAG_DISPLAY_SYNC;

            struct kmtl_req_hdr req;
            struct kmtl_resp_hdr resp;
            bzero(&req, sizeof(req));
            bzero(&resp, sizeof(resp));
            req.magic     = KMTL_MAGIC;
            req.version   = KMTL_PROTO_VERSION;
            req.opcode    = KMTL_OP_CREATE_SURFACE;
            req.client_id = fDisplayClientId;

            bool dmaActive = false;
            IOReturn kr = fDevice->submitRPC(&req, inDesc,
                                             (uint32_t)sizeof(struct kmtl_surface_desc),
                                             &resp, outDesc,
                                             (uint32_t)sizeof(struct kmtl_surface_info),
                                             &dmaActive);
            if (kr == kIOReturnSuccess && resp.status == KMTL_OK && resp.handle != 0) {
                fSurfaceHandle = resp.handle;
                if (resp.extra_len >= sizeof(struct kmtl_surface_info)) {
                    struct kmtl_surface_info info;
                    memcpy(&info, outDesc->getBytesNoCopy(), sizeof(info));
                    if (info.width > 0 && info.height > 0) {
                        fWidth = info.width;
                        fHeight = info.height;
                    }
                }
                ret = kIOReturnSuccess;
            }
            if (!dmaActive)
                outDesc->complete(kIODirectionIn);
            else
                outDesc = NULL;
            if (dmaActive)
                inDesc = NULL;
        }
        if (inDesc)
            inDesc->complete(kIODirectionOut);
    }
    OSSafeReleaseNULL(outDesc);
    OSSafeReleaseNULL(inDesc);
    return ret;
}

void
KidoVirtIOMobileFramebuffer::teardownDisplaySessionLocked()
{
    if (!fDevice || !fSessionOpen)
        return;

    if (fSurfaceHandle != 0) {
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        bzero(&req, sizeof(req));
        bzero(&resp, sizeof(resp));
        req.magic     = KMTL_MAGIC;
        req.version   = KMTL_PROTO_VERSION;
        req.opcode    = KMTL_OP_DESTROY_SURFACE;
        req.client_id = fDisplayClientId;
        req.handle    = fSurfaceHandle;
        fDevice->submitRPC(&req, NULL, 0, &resp, NULL, 0);
        fSurfaceHandle = 0;
    }

    struct kmtl_req_hdr closeReq;
    struct kmtl_resp_hdr closeResp;
    bzero(&closeReq, sizeof(closeReq));
    bzero(&closeResp, sizeof(closeResp));
    closeReq.magic     = KMTL_MAGIC;
    closeReq.version   = KMTL_PROTO_VERSION;
    closeReq.opcode    = KMTL_OP_CLIENT_CLOSE;
    closeReq.client_id = fDisplayClientId;
    fDevice->submitRPC(&closeReq, NULL, 0, &closeResp, NULL, 0);
    fDisplayClientId = 0;
    fSessionOpen = false;
}

void
KidoVirtIOMobileFramebuffer::releaseDisplaySession()
{
    if (!fLock)
        return;
    IOLockLock(fLock);
    teardownDisplaySessionLocked();
    IOLockUnlock(fLock);
}

void
KidoVirtIOMobileFramebuffer::getDisplaySize(uint32_t *outWidth, uint32_t *outHeight)
{
    if (!fLock)
        return;
    IOLockLock(fLock);
    if (outWidth)
        *outWidth = fWidth;
    if (outHeight)
        *outHeight = fHeight;
    IOLockUnlock(fLock);
}

void
KidoVirtIOMobileFramebuffer::getCanvasSize(uint32_t *outWidth, uint32_t *outHeight)
{
    if (!fLock)
        return;
    IOLockLock(fLock);
    if (outWidth)
        *outWidth = fCanvasWidth;
    if (outHeight)
        *outHeight = fCanvasHeight;
    IOLockUnlock(fLock);
}

IOReturn
KidoVirtIOMobileFramebuffer::setCanvasSize(uint32_t width, uint32_t height)
{
    if (width < kMinCanvasWidth || width > kMaxCanvasWidth ||
        height < kMinCanvasHeight || height > kMaxCanvasHeight)
        return kIOReturnBadArgument;
    if (!fLock)
        return kIOReturnNotReady;

    IOLockLock(fLock);
    fCanvasWidth = width;
    fCanvasHeight = height;
    IOLockUnlock(fLock);

    setProperty("canvas-width", (uint64_t)width, 32);
    setProperty("canvas-height", (uint64_t)height, 32);
    return kIOReturnSuccess;
}

IOReturn
KidoVirtIOMobileFramebuffer::setDigitalOutMode(uint32_t colorId, uint32_t timingId)
{
    if (!fLock)
        return kIOReturnNotReady;
    IOLockLock(fLock);
    fColorId = colorId;
    fTimingId = timingId;
    IOLockUnlock(fLock);
    return kIOReturnSuccess;
}

void
KidoVirtIOMobileFramebuffer::getDigitalOutMode(uint32_t *outColorId, uint32_t *outTimingId)
{
    if (!fLock)
        return;
    IOLockLock(fLock);
    if (outColorId)
        *outColorId = fColorId;
    if (outTimingId)
        *outTimingId = fTimingId;
    IOLockUnlock(fLock);
}

uint64_t
KidoVirtIOMobileFramebuffer::digitalOutState() const
{
    return __atomic_load_n(&fDigitalOutState, __ATOMIC_ACQUIRE);
}

IOReturn
KidoVirtIOMobileFramebuffer::setPowerState(bool powered)
{
    if (!fLock)
        return kIOReturnNotReady;
    IOLockLock(fLock);
    fPowered = powered;
    IOLockUnlock(fLock);
    return kIOReturnSuccess;
}

uint32_t
KidoVirtIOMobileFramebuffer::colorRemapMode()
{
    if (!fLock)
        return 0u;
    IOLockLock(fLock);
    uint32_t mode = fColorRemapMode;
    IOLockUnlock(fLock);
    return mode;
}

void
KidoVirtIOMobileFramebuffer::setColorRemapMode(uint32_t mode)
{
    if (!fLock)
        return;
    IOLockLock(fLock);
    fColorRemapMode = mode;
    IOLockUnlock(fLock);
}

IOReturn
KidoVirtIOMobileFramebuffer::setGammaTable(const void *data, uint32_t len)
{
    if (!data || len < kGammaTableBytes || !fLock)
        return kIOReturnBadArgument;

    IOLockLock(fLock);
    if (!fGammaTable)
        fGammaTable = (uint8_t *)IOMalloc(kGammaTableBytes);
    if (!fGammaTable) {
        IOLockUnlock(fLock);
        return kIOReturnNoMemory;
    }
    memcpy(fGammaTable, data, kGammaTableBytes);
    fGammaValid = true;
    IOLockUnlock(fLock);
    return kIOReturnSuccess;
}

IOReturn
KidoVirtIOMobileFramebuffer::getGammaTable(void *outData, uint32_t len)
{
    if (!outData || len < kGammaTableBytes || !fLock)
        return kIOReturnBadArgument;

    IOLockLock(fLock);
    if (fGammaTable && fGammaValid)
        memcpy(outData, fGammaTable, kGammaTableBytes);
    else
        bzero(outData, kGammaTableBytes);
    IOLockUnlock(fLock);
    return kIOReturnSuccess;
}

IOReturn
KidoVirtIOMobileFramebuffer::submitSwap(uint32_t surfaceId, const uint8_t *iosurfToken,
                                        bool hasToken, uint64_t targetTimeNs)
{
    (void)surfaceId;
    if (!fLock || !fDevice)
        return kIOReturnNotReady;

    IOLockLock(fLock);
    if (!fPowered) {
        IOLockUnlock(fLock);
        return kIOReturnSuccess;
    }

    IOReturn ret = ensureDisplaySessionLocked();
    if (ret != kIOReturnSuccess) {
        IOLockUnlock(fLock);
        return ret;
    }

    /* Optional IOSurface zero-copy token import verification when caller supplies a token. */
    uint64_t importedTex = 0;
    if (hasToken && iosurfToken && (fDevice->deviceConfig().flags & KMTL_FEAT_IOSURFACE) != 0) {
        IOBufferMemoryDescriptor *impIn = IOBufferMemoryDescriptor::inTaskWithOptions(
            kernel_task, kIODirectionOut, sizeof(struct kmtl_iosurface_import_req), PAGE_SIZE);
        IOBufferMemoryDescriptor *impOut = IOBufferMemoryDescriptor::inTaskWithOptions(
            kernel_task, kIODirectionIn, sizeof(struct kmtl_iosurface_info), PAGE_SIZE);
        if (impIn && impOut &&
            impIn->prepare(kIODirectionOut) == kIOReturnSuccess) {
            if (impOut->prepare(kIODirectionIn) == kIOReturnSuccess) {
                struct kmtl_iosurface_import_req *ireq =
                    (struct kmtl_iosurface_import_req *)impIn->getBytesNoCopy();
                bzero(ireq, sizeof(*ireq));
                memcpy(ireq->token, iosurfToken, KMTL_IOSURFACE_TOKEN_LEN);

                struct kmtl_req_hdr req;
                struct kmtl_resp_hdr resp;
                bzero(&req, sizeof(req));
                bzero(&resp, sizeof(resp));
                req.magic     = KMTL_MAGIC;
                req.version   = KMTL_PROTO_VERSION;
                req.opcode    = KMTL_OP_IMPORT_IOSURFACE;
                req.client_id = fDisplayClientId;

                bool dmaActive = false;
                if (fDevice->submitRPC(&req, impIn,
                                       (uint32_t)sizeof(struct kmtl_iosurface_import_req),
                                       &resp, impOut,
                                       (uint32_t)sizeof(struct kmtl_iosurface_info),
                                       &dmaActive) == kIOReturnSuccess &&
                    resp.status == KMTL_OK) {
                    importedTex = resp.handle;
                }
                if (!dmaActive)
                    impOut->complete(kIODirectionIn);
                else
                    impOut = NULL;
                if (dmaActive)
                    impIn = NULL;
            }
            if (impIn)
                impIn->complete(kIODirectionOut);
        }
        OSSafeReleaseNULL(impOut);
        OSSafeReleaseNULL(impIn);
    }

    /* Acquire a swapchain drawable and present it on the host display surface. */
    uint64_t drawableId = 0;
    IOBufferMemoryDescriptor *acqOut = IOBufferMemoryDescriptor::inTaskWithOptions(
        kernel_task, kIODirectionIn, sizeof(struct kmtl_drawable_info), PAGE_SIZE);
    if (acqOut && acqOut->prepare(kIODirectionIn) == kIOReturnSuccess) {
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        bzero(&req, sizeof(req));
        bzero(&resp, sizeof(resp));
        req.magic     = KMTL_MAGIC;
        req.version   = KMTL_PROTO_VERSION;
        req.opcode    = KMTL_OP_ACQUIRE_DRAWABLE;
        req.client_id = fDisplayClientId;
        req.handle    = fSurfaceHandle;

        bool dmaActive = false;
        if (fDevice->submitRPC(&req, NULL, 0, &resp, acqOut,
                               (uint32_t)sizeof(struct kmtl_drawable_info),
                               &dmaActive) == kIOReturnSuccess &&
            resp.status == KMTL_OK &&
            resp.extra_len >= sizeof(struct kmtl_drawable_info)) {
            struct kmtl_drawable_info dinfo;
            memcpy(&dinfo, acqOut->getBytesNoCopy(), sizeof(dinfo));
            drawableId = dinfo.drawable_id;
        }
        if (!dmaActive)
            acqOut->complete(kIODirectionIn);
        else
            acqOut = NULL;
    }
    OSSafeReleaseNULL(acqOut);

    if (drawableId != 0) {
        IOBufferMemoryDescriptor *presIn = IOBufferMemoryDescriptor::inTaskWithOptions(
            kernel_task, kIODirectionOut, sizeof(struct kmtl_present_req), PAGE_SIZE);
        if (presIn && presIn->prepare(kIODirectionOut) == kIOReturnSuccess) {
            struct kmtl_present_req *preq =
                (struct kmtl_present_req *)presIn->getBytesNoCopy();
            bzero(preq, sizeof(*preq));
            preq->drawable_id = drawableId;
            preq->flags = targetTimeNs ? KMTL_PRESENT_FLAG_AT_TIME : 0u;
            preq->target_time_ns = targetTimeNs;

            struct kmtl_req_hdr req;
            struct kmtl_resp_hdr resp;
            bzero(&req, sizeof(req));
            bzero(&resp, sizeof(resp));
            req.magic     = KMTL_MAGIC;
            req.version   = KMTL_PROTO_VERSION;
            req.opcode    = KMTL_OP_PRESENT_DRAWABLE;
            req.client_id = fDisplayClientId;
            req.handle    = fSurfaceHandle;

            bool dmaActive = false;
            fDevice->submitRPC(&req, presIn, (uint32_t)sizeof(struct kmtl_present_req),
                               &resp, NULL, 0, &dmaActive);
            if (!dmaActive)
                presIn->complete(kIODirectionOut);
            else
                presIn = NULL;
        }
        OSSafeReleaseNULL(presIn);
    }

    if (importedTex != 0) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        bzero(&dreq, sizeof(dreq));
        bzero(&dresp, sizeof(dresp));
        dreq.magic     = KMTL_MAGIC;
        dreq.version   = KMTL_PROTO_VERSION;
        dreq.opcode    = KMTL_OP_DESTROY_TEXTURE;
        dreq.client_id = fDisplayClientId;
        dreq.handle    = importedTex;
        fDevice->submitRPC(&dreq, NULL, 0, &dresp, NULL, 0);
    }

    IOLockUnlock(fLock);
    return kIOReturnSuccess;
}

void
KidoVirtIOMobileFramebuffer::stop(IOService *provider)
{
    releaseDisplaySession();
    mfb_super::stop(provider);
}

void
KidoVirtIOMobileFramebuffer::free()
{
    releaseDisplaySession();
    if (fGammaTable) {
        IOFree(fGammaTable, kGammaTableBytes);
        fGammaTable = NULL;
    }
    if (fLock) {
        IOLockFree(fLock);
        fLock = NULL;
    }
    OSSafeReleaseNULL(fDevice);
    mfb_super::free();
}

/* --- IOMobileFramebufferVirtioUserClient --- */

bool
IOMobileFramebufferVirtioUserClient::initWithTask(task_t owningTask, void *securityToken,
                                                  UInt32 type)
{
    if (!uc_super::initWithTask(owningTask, securityToken, type))
        return false;

    fTask = owningTask;
    fLock = IOLockAlloc();
    if (!fLock)
        return false;

    fFramebuffer = NULL;
    fClosed = false;
    fSwapOpen = false;
    fNextSwapId = 1u;
    fLastCompletedSwapId = 0u;
    bzero(fLastSurfaceIds, sizeof(fLastSurfaceIds));
    return true;
}

bool
IOMobileFramebufferVirtioUserClient::start(IOService *provider)
{
    if (!uc_super::start(provider))
        return false;

    KidoVirtIOMobileFramebuffer *fb = OSDynamicCast(KidoVirtIOMobileFramebuffer, provider);
    if (!fb)
        return false;
    fb->retain();
    fFramebuffer = fb;
    return true;
}

void
IOMobileFramebufferVirtioUserClient::closeClient()
{
    if (!fLock)
        return;
    KidoVirtIOMobileFramebuffer *fb = NULL;
    IOLockLock(fLock);
    if (!fClosed) {
        fClosed = true;
        fSwapOpen = false;
        fb = fFramebuffer;
        if (fb)
            fb->retain();
    }
    IOLockUnlock(fLock);

    if (fb) {
        fb->releaseDisplaySession();
        fb->release();
    }
}

IOReturn
IOMobileFramebufferVirtioUserClient::clientClose()
{
    closeClient();
    if (!isInactive())
        terminate();
    return kIOReturnSuccess;
}

void
IOMobileFramebufferVirtioUserClient::stop(IOService *provider)
{
    closeClient();
    OSSafeReleaseNULL(fFramebuffer);
    uc_super::stop(provider);
}

void
IOMobileFramebufferVirtioUserClient::free()
{
    closeClient();
    OSSafeReleaseNULL(fFramebuffer);
    if (fLock) {
        IOLockFree(fLock);
        fLock = NULL;
    }
    uc_super::free();
}

IOReturn
IOMobileFramebufferVirtioUserClient::handleSwapSubmit(const void *structIn, uint32_t structInSize)
{
    if (!fFramebuffer)
        return kIOReturnNotReady;

    uint32_t surfaceId = 0;
    uint64_t targetTimestamp = 0;
    if (structIn && structInSize >= sizeof(KidoMfbSwapHeader)) {
        KidoMfbSwapHeader hdr;
        memcpy(&hdr, structIn, sizeof(hdr));
        targetTimestamp = hdr.targetTimestamp;
        surfaceId = hdr.surfaceId;
    }

    fLastSurfaceIds[0] = surfaceId;
    fSwapOpen = false;
    fLastCompletedSwapId = (fNextSwapId > 1u) ? (fNextSwapId - 1u) : 1u;

    return fFramebuffer->submitSwap(surfaceId, NULL, false, targetTimestamp);
}

IOReturn
IOMobileFramebufferVirtioUserClient::externalMethod(uint32_t selector,
                                                    IOExternalMethodArguments *args,
                                                    IOExternalMethodDispatch *dispatch,
                                                    OSObject *target,
                                                    void *reference)
{
    (void)dispatch;
    (void)target;
    (void)reference;

    if (!args)
        return kIOReturnBadArgument;
    if (!fLock || !fFramebuffer)
        return kIOReturnNotReady;

    IOLockLock(fLock);
    if (fClosed) {
        IOLockUnlock(fLock);
        return kIOReturnNotOpen;
    }

    IOReturn ret = kIOReturnUnsupported;
    switch (selector) {
    case kMfbSelSwapBegin:
        if (fSwapOpen) {
            ret = kIOReturnBusy;
        } else if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            fSwapOpen = true;
            uint32_t id = fNextSwapId++;
            if (fNextSwapId == 0u)
                fNextSwapId = 1u;
            args->scalarOutput[0] = id;
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kMfbSelSwapSubmit:
        ret = handleSwapSubmit(args->structureInput, args->structureInputSize);
        break;

    case kMfbSelSwapWait:
        if (!args->scalarInput || args->scalarInputCount < 2u)
            ret = kIOReturnBadArgument;
        else
            ret = kIOReturnSuccess;
        break;

    case kMfbSelGetID:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            args->scalarOutput[0] = fFramebuffer->displayId();
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kMfbSelGetDisplaySize:
        if (!args->scalarOutput || args->scalarOutputCount < 2u) {
            ret = kIOReturnBadArgument;
        } else {
            uint32_t w = 0, h = 0;
            fFramebuffer->getDisplaySize(&w, &h);
            args->scalarOutput[0] = w;
            args->scalarOutput[1] = h;
            args->scalarOutputCount = 2u;
            ret = kIOReturnSuccess;
        }
        break;

    case kMfbSelRequestPowerChange:
        if (!args->scalarInput || args->scalarInputCount < 1u)
            ret = kIOReturnBadArgument;
        else
            ret = fFramebuffer->setPowerState(args->scalarInput[0] != 0ULL);
        break;

    case kMfbSelSetGammaTable:
        ret = fFramebuffer->setGammaTable(args->structureInput, args->structureInputSize);
        break;

    case kMfbSelGetGammaTable:
        ret = fFramebuffer->getGammaTable(args->structureOutput, args->structureOutputSize);
        if (ret == kIOReturnSuccess)
            args->structureOutputSize = KidoVirtIOMobileFramebuffer::kGammaTableBytes;
        break;

    case kMfbSelIsMainDisplay:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            args->scalarOutput[0] = 1ULL;
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kMfbSelSetDigitalOutMode:
        if (!args->scalarInput || args->scalarInputCount < 2u) {
            ret = kIOReturnBadArgument;
        } else {
            ret = fFramebuffer->setDigitalOutMode((uint32_t)args->scalarInput[0],
                                                  (uint32_t)args->scalarInput[1]);
        }
        break;

    case kMfbSelGetHDCPDownstream:
        if (!args->structureOutput || args->structureOutputSize < kMfbHdcpOutBytes) {
            ret = kIOReturnBadArgument;
        } else {
            bzero(args->structureOutput, kMfbHdcpOutBytes);
            args->structureOutputSize = kMfbHdcpOutBytes;
            ret = kIOReturnSuccess;
        }
        break;

    case kMfbSelGetDigitalOutState:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            args->scalarOutput[0] = fFramebuffer->digitalOutState();
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kMfbSelGetExtMirrorCap:
        if (!args->structureOutput || args->structureOutputSize < kMfbMirrorCapOutBytes) {
            ret = kIOReturnBadArgument;
        } else {
            bzero(args->structureOutput, kMfbMirrorCapOutBytes);
            args->structureOutputSize = kMfbMirrorCapOutBytes;
            ret = kIOReturnSuccess;
        }
        break;

    case kMfbSelSurfaceReplaceable:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            args->scalarOutput[0] = 0ULL;
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kMfbSelSetColorRemapMode:
        if (!args->scalarInput || args->scalarInputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            fFramebuffer->setColorRemapMode((uint32_t)args->scalarInput[0]);
            ret = kIOReturnSuccess;
        }
        break;

    case kMfbSelSetCanvasSize:
        if (args->scalarInput && args->scalarInputCount >= 2u) {
            ret = fFramebuffer->setCanvasSize((uint32_t)args->scalarInput[0],
                                              (uint32_t)args->scalarInput[1]);
        } else {
            ret = kIOReturnBadArgument;
        }
        break;

    case kMfbSelSPLCGetBrightness:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            args->scalarOutput[0] = kMfbBrightnessUnity;
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kMfbSelSupportedFrameInfo:
        if (args->structureOutput && args->structureOutputSize > 0u)
            bzero(args->structureOutput, args->structureOutputSize);
        if (args->scalarOutput && args->scalarOutputCount >= 2u) {
            args->scalarOutput[0] = 0ULL;
            args->scalarOutput[1] = 0ULL;
            args->scalarOutputCount = 2u;
        }
        ret = kIOReturnSuccess;
        break;

    case kMfbSelGetCurAbsTime:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            args->scalarOutput[0] = readCntpct();
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kMfbSelSetBlock:
        ret = kIOReturnSuccess;
        break;

    case kMfbSelGetBlock: {
        uint64_t btype = (args->scalarInput && args->scalarInputCount > 0u)
            ? args->scalarInput[0] : 0ULL;
        if (btype == kMfbBlockDigitalOutMode) {
            if (!args->structureOutput || args->structureOutputSize < 8u) {
                ret = kIOReturnBadArgument;
            } else {
                bzero(args->structureOutput, args->structureOutputSize);
                uint32_t cid = 0, tid = 0;
                fFramebuffer->getDigitalOutMode(&cid, &tid);
                uint32_t *out32 = (uint32_t *)args->structureOutput;
                out32[0] = cid;
                out32[1] = tid;
                ret = kIOReturnSuccess;
            }
        } else {
            ret = kIOReturnUnsupported;
        }
        break;
    }

    case kMfbSelDisplayedFbSurface:
        if (!args->scalarInput || args->scalarInputCount < 1u ||
            !args->scalarOutput || args->scalarOutputCount < 1u ||
            args->scalarInput[0] >= KidoVirtIOMobileFramebuffer::kMaxSwapLayers) {
            ret = kIOReturnBadArgument;
        } else {
            args->scalarOutput[0] = fLastSurfaceIds[args->scalarInput[0]];
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kMfbSelSwapCancel:
    case kMfbSelSwapCancelAll:
        fSwapOpen = false;
        ret = kIOReturnSuccess;
        break;

    case kMfbSelSwapGetCurrent:
    case kMfbSelSwapCancelAllGetCur:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            if (selector == kMfbSelSwapCancelAllGetCur)
                fSwapOpen = false;
            args->scalarOutput[0] = fLastCompletedSwapId;
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kMfbSelSetFlags:
    case kMfbSelSetDebugFlags:
    case kMfbSelGetColorRemapMode:
    case kMfbSelGetLinkQuality:
    case kMfbSelGetProtectionOptions:
        if (args->scalarOutput && args->scalarOutputCount >= 1u) {
            args->scalarOutput[0] = (selector == kMfbSelGetColorRemapMode)
                ? (uint64_t)fFramebuffer->colorRemapMode() : 0ULL;
            args->scalarOutputCount = 1u;
        }
        ret = kIOReturnSuccess;
        break;

    case kMfbSelEnableStats:
    case kMfbSelSwapSignal:
    case kMfbSelSetDisplayDevice:
    case kMfbSelEnableDithering:
    case kMfbSelSetUnderrunColor:
    case kMfbSelEnablePowerSavings:
    case kMfbSelSetRenderingAngle:
    case kMfbSelSetOverscanSafe:
    case kMfbSelSetBrightnessCorr:
    case kMfbSelSetMatrix:
    case kMfbSelSPLCSetBrightness:
    case kMfbSelSetParameter:
    case kMfbSelSwapSetColorMatrix:
    case kMfbSelSetNotify:
    case kMfbSelSetTagMask:
    case kMfbSelSetContrast:
    case kMfbSelAnnounceNextSwapPTS:
    case kMfbSelMapDisplayType:
    case kMfbSelSetClamshellState:
        ret = kIOReturnSuccess;
        break;

    default:
        ret = kIOReturnUnsupported;
        break;
    }

    IOLockUnlock(fLock);
    return ret;
}
