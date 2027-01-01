/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "virtiometal_mfb.hpp"
#include "mfb_internal.hpp"

class IOMobileFramebufferVirtioUserClient : public IOUserClient {
    OSDeclareDefaultStructors(IOMobileFramebufferVirtioUserClient)
public:
    kido_vma2::mfb::MfbUcState state_{};

    bool initWithTask(task_t owningTask, void *securityToken, UInt32 type,
                      OSDictionary *properties) override;
    IOReturn clientClose(void) override;
    void free(void) override;
    IOReturn externalMethod(uint32_t selector, IOExternalMethodArguments *arguments,
                            IOExternalMethodDispatch *dispatch = nullptr,
                            OSObject *target = nullptr, void *reference = nullptr) override;
    IOReturn registerNotificationPort(mach_port_t port, UInt32 type,
                                      io_user_reference_t refCon) override;
    IOReturn registerNotificationPort(mach_port_t port, UInt32 type,
                                      UInt32 refCon) override;
};

class KidoVirtIOMobileFramebuffer : public AppleCLCD2 {
    OSDeclareDefaultStructors(KidoVirtIOMobileFramebuffer)
public:
    IOReturn newUserClient(task_t owningTask, void *securityID, UInt32 type,
                           OSDictionary *properties, IOUserClient **handler) override;
    IOReturn newUserClient(task_t owningTask, void *securityID, UInt32 type,
                           IOUserClient **handler) override;
    uint32_t get_framebuffer_id(void) override;
    uint32_t display_width(void) const override;
    uint32_t display_height(void) const override;
    void get_display_size(uint32_t *w, uint32_t *h) const override;
};

OSDefineMetaClassAndStructors(AppleCLCD2, IOMobileFramebuffer)
OSDefineMetaClassAndStructors(IOMobileFramebufferVirtioUserClient, IOUserClient)
OSDefineMetaClassAndStructors(KidoVirtIOMobileFramebuffer, AppleCLCD2)

namespace kido_vma2::mfb {

MfbState g_mfb{};

MfbUcState *mfb_uc_state(void *self) noexcept {
    return &static_cast<IOMobileFramebufferVirtioUserClient *>(self)->state_;
}

namespace {

uint32_t mfb_get_framebuffer_id(void *) noexcept { return g_mfb.display_id ? g_mfb.display_id : 1u; }
uint32_t mfb_display_width(const void *) noexcept { return g_mfb.width; }
uint32_t mfb_display_height(const void *) noexcept { return g_mfb.height; }
void mfb_get_display_size(const void *, uint32_t *w, uint32_t *h) noexcept {
    if (w) *w = g_mfb.width;
    if (h) *h = g_mfb.height;
}

IOReturn tell_hotplug_locked(MfbNotifyClient<ipc_port> &e, uint64_t state) noexcept {
    uint64_t a[2] = {state & 0xffffffffULL, state >> 32};
    const IOReturn rc = kpi_IOUserClient_sendAsyncResult64WithOptions(
        e.hotplug_ref, kIOReturnSuccess, a, 2u, kIOUserNotifyCanDrop);
    if (rc == kIOReturnSuccess && e.uc) {
        auto *st = mfb_uc_state(const_cast<void *>(e.uc));
        __atomic_store_n(&st->told, static_cast<uint32_t>(state) + 1u, __ATOMIC_RELEASE);
    }
    return rc;
}

void resend_hotplug_locked() noexcept {
    const uint64_t state = __atomic_load_n(&g_mfb.digital_out_state, __ATOMIC_ACQUIRE);
    (void)g_mfb.notify.for_each_hotplug([state](MfbNotifyClient<ipc_port> &e) {
        const auto *st = mfb_uc_state(const_cast<void *>(e.uc));
        const uint32_t told = __atomic_load_n(&st->told, __ATOMIC_ACQUIRE);
        if (told == 0u || told == static_cast<uint32_t>(state) + 1u)
            return;
        (void)tell_hotplug_locked(e, state);
    });
}

void vsync_thread_entry(void *) noexcept {
    IOLock *sleep_lock = g_mfb.vsync_sleep_lock;
    uint32_t cur_refresh_mhz = 0u;
    uint64_t delta_ticks = 0ULL;
    uint64_t next_deadline = read_abs_time();

    while (__atomic_load_n(&g_mfb.vsync_running, __ATOMIC_ACQUIRE)) {
        const uint32_t mhz = __atomic_load_n(&g_mfb.refresh_mhz, __ATOMIC_ACQUIRE);
        const uint32_t eff_mhz = (mhz >= 1000u) ? mhz : kRefreshMhz60;
        if (eff_mhz != cur_refresh_mhz || delta_ticks == 0ULL) {
            cur_refresh_mhz = eff_mhz;
            const uint64_t frame_ns = refresh_mhz_to_frame_ns(cur_refresh_mhz);
            kpi_nanoseconds_to_absolutetime(frame_ns, &delta_ticks);
            if (delta_ticks == 0ULL)
                delta_ticks = 400000ULL;
            next_deadline = read_abs_time();
        }
        next_deadline += delta_ticks;
        const uint64_t now_before = read_abs_time();
        if (next_deadline <= now_before)
            next_deadline = now_before + delta_ticks;

        bool woke_for_reconfig = false;
        if (sleep_lock) {
            kpi_IOLockLock(sleep_lock);
            if (__atomic_load_n(&g_mfb.refresh_mhz, __ATOMIC_ACQUIRE) != cur_refresh_mhz) {
                woke_for_reconfig = true;
            } else {
                (void)kpi_IOLockSleepDeadline(sleep_lock, &g_mfb.vsync_running,
                                              next_deadline, kThreadUnint);
                if (__atomic_load_n(&g_mfb.refresh_mhz, __ATOMIC_ACQUIRE) != cur_refresh_mhz)
                    woke_for_reconfig = true;
            }
            kpi_IOLockUnlock(sleep_lock);
        } else {
            const uint32_t fallback_ms = static_cast<uint32_t>(
                refresh_mhz_to_frame_ns(cur_refresh_mhz) / 1000000ULL);
            kpi_IOSleep(fallback_ms ? fallback_ms : 1u);
        }
        if (woke_for_reconfig)
            continue;

        const uint64_t ts  = read_abs_time();
        const uint64_t seq = __atomic_add_fetch(&g_mfb.vsync_seq, 1ULL, __ATOMIC_RELAXED);

        if (!g_mfb.notify_lock)
            continue;
        /* macOS 27.2.1 IOMobileFramebuffer VSync async payload: 6 split 32-bit words. */
        uint64_t args[6] = {
            ts & 0xffffffffULL, ts >> 32,
            delta_ticks & 0xffffffffULL, delta_ticks >> 32,
            seq & 0xffffffffULL, seq >> 32,
        };
        kpi_IOLockLock(g_mfb.notify_lock);
        (void)g_mfb.notify.for_each_vsync([&args](MfbNotifyClient<ipc_port> &e) {
            (void)kpi_IOUserClient_sendAsyncResult64WithOptions(
                e.vsync_ref, kIOReturnSuccess, args, 6u, kIOUserNotifyCanDrop);
        });
        kpi_IOLockUnlock(g_mfb.notify_lock);
    }
    kpi_IOExitThread();
}

void unregister_notify_owner(void *owner) noexcept {
    if (!g_mfb.notify_lock)
        return;
    ipc_port *drop[kNotifyTypes]{};
    uint32_t count = 0u;
    kpi_IOLockLock(g_mfb.notify_lock);
    g_mfb.notify.remove(owner, [&](ipc_port *p) {
        if (count < kNotifyTypes)
            drop[count++] = p;
    });
    kpi_IOLockUnlock(g_mfb.notify_lock);
    for (uint32_t i = 0u; i < count; ++i)
        kpi_ipc_port_release_send(drop[i]);
}

IOReturn mfb_uc_registerNotificationPort(void *self, ipc_port *port, uint32_t type,
                                         uint32_t) noexcept {
    if (!g_mfb.notify_lock)
        return kIOReturnNotReady;
    if (port == reinterpret_cast<ipc_port *>(~0ULL))
        port = nullptr;
    ipc_port *old_port = nullptr;
    kpi_IOLockLock(g_mfb.notify_lock);
    const IOReturn rc = g_mfb.notify.register_port(
        self, type, port, [&](ipc_port *p) { old_port = p; });
    kpi_IOLockUnlock(g_mfb.notify_lock);
    if (old_port)
        kpi_ipc_port_release_send(old_port);
    return rc;
}

IOReturn mfb_uc_clientClose(void *self) noexcept {
    auto *st = mfb_uc_state(self);
    unregister_notify_owner(self);
    bool restore_power = false;
    if (st->lock) {
        kpi_IOLockLock(st->lock);
        st->closed = true;
        st->swaps.cancel_all();
        if (!st->powered) {
            st->powered   = true;
            restore_power = true;
        }
        kpi_IOLockUnlock(st->lock);
    }
    if (restore_power && g_mfb.lock) {
        kpi_IOLockLock(g_mfb.lock);
        g_mfb.powered = true;
        kpi_IOLockUnlock(g_mfb.lock);
    }
    auto *svc = static_cast<IOService *>(self);
    if (!kpi_IOService_isInactive(svc))
        kpi_IOService_terminate(svc, 0u);
    return kIOReturnSuccess;
}

IOReturn mfb_uc_externalMethod(void *self, uint32_t selector, IOExternalMethodArguments *args,
                               IOExternalMethodDispatch *, OSObject *, void *) noexcept {
    if (!args)
        return kIOReturnBadArgument;
    auto *st = mfb_uc_state(self);
    if (!st->lock)
        return kIOReturnNotReady;

    kpi_IOLockLock(st->lock);
    if (st->closed) {
        kpi_IOLockUnlock(st->lock);
        return kIOReturnNotOpen;
    }

    IOReturn ret = kIOReturnUnsupported;
    switch (selector) {
    case kSelSwapBegin:
        if (st->swaps.open) {
            ret = kIOReturnBusy;
        } else if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            args->scalarOutput[0]   = st->swaps.begin();
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelSwapSubmit: {
        uint32_t ticket = 0u;
        ret = handle_swap_submit(st, args->structureInput, args->structureInputSize, ticket);
        if (ret == kIOReturnSuccess)
            st->swaps.complete(ticket);
        break;
    }

    case kSelSwapWait:
        if (!args->scalarInput || args->scalarInputCount < 2u) {
            ret = kIOReturnBadArgument;
        } else {
            ret = st->swaps.ready(args->scalarInput[0], args->scalarInput[1])
                ? kIOReturnSuccess : kIOReturnNotReady;
        }
        break;

    case kSelGetID:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            args->scalarOutput[0]   = mfb_get_framebuffer_id(nullptr);
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelGetDisplaySize:
        if (!args->scalarOutput || args->scalarOutputCount < 2u) {
            ret = kIOReturnBadArgument;
        } else {
            args->scalarOutput[0]   = g_mfb.width;
            args->scalarOutput[1]   = g_mfb.height;
            args->scalarOutputCount = 2u;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelRequestPowerChange:
        if (!args->scalarInput || args->scalarInputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            const bool on = (args->scalarInput[0] != 0ULL);
            st->powered = on;
            kpi_IOLockLock(g_mfb.lock);
            g_mfb.powered = on;
            kpi_IOLockUnlock(g_mfb.lock);
            ret = kIOReturnSuccess;
        }
        break;

    case kSelSetGammaTable:
        if (!args->structureInput || args->structureInputSize < kGammaTableBytes) {
            ret = kIOReturnBadArgument;
        } else {
            kpi_IOLockLock(g_mfb.lock);
            if (!g_mfb.gamma_table)
                g_mfb.gamma_table = static_cast<uint8_t *>(kpi_IOMallocData(kGammaTableBytes));
            if (g_mfb.gamma_table) {
                mem_copy(g_mfb.gamma_table, args->structureInput, kGammaTableBytes);
                g_mfb.gamma_valid = true;
                ret = kIOReturnSuccess;
            } else {
                ret = kIOReturnNoMemory;
            }
            kpi_IOLockUnlock(g_mfb.lock);
        }
        break;

    case kSelGetGammaTable:
        if (!args->structureOutput || args->structureOutputSize < kGammaTableBytes) {
            ret = kIOReturnBadArgument;
        } else {
            kpi_IOLockLock(g_mfb.lock);
            if (g_mfb.gamma_valid && g_mfb.gamma_table)
                mem_copy(args->structureOutput, g_mfb.gamma_table, kGammaTableBytes);
            else
                mem_zero(args->structureOutput, kGammaTableBytes);
            kpi_IOLockUnlock(g_mfb.lock);
            args->structureOutputSize = kGammaTableBytes;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelIsMainDisplay:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            args->scalarOutput[0]   = 1ULL;
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelGetDotPitch:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            const uint32_t dpi = g_mfb.dpi ? g_mfb.dpi : kDefaultDpi;
            args->scalarOutput[0]   = static_cast<uint64_t>(dpi) << 16;
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelGetDotPitchFloat:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            const uint32_t dpi = g_mfb.dpi ? g_mfb.dpi : kDefaultDpi;
            args->scalarOutput[0]   = static_cast<uint64_t>(u32_to_f32_bits(dpi));
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelGetDisplayArea:
        if (!args->structureOutput || args->structureOutputSize < 8u) {
            ret = kIOReturnBadArgument;
        } else {
            auto *out = static_cast<uint32_t *>(args->structureOutput);
            out[0] = g_mfb.width;
            out[1] = g_mfb.height;
            args->structureOutputSize = 8u;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelSetDigitalOutMode:
        if (!args->scalarInput || args->scalarInputCount < 2u) {
            ret = kIOReturnBadArgument;
        } else {
            const uint32_t cid = static_cast<uint32_t>(args->scalarInput[0]);
            const uint32_t tid = static_cast<uint32_t>(args->scalarInput[1]);
            const DisplayMode *chosen = nullptr;
            for (const auto &m : kModes) {
                if (m.timing_id == tid) {
                    chosen = &m;
                    break;
                }
            }
            if (!chosen) {
                ret = kIOReturnNotFound;
            } else {
                kpi_IOLockLock(g_mfb.lock);
                const bool refresh_changed = (g_mfb.refresh_mhz != chosen->refresh_mhz);
                g_mfb.color_id  = cid ? cid : kColorIdSdr;
                g_mfb.timing_id = chosen->timing_id;
                __atomic_store_n(&g_mfb.refresh_mhz, chosen->refresh_mhz, __ATOMIC_RELEASE);
                g_mfb.pclk_hz   = chosen->pclk_hz;
                g_mfb.width     = chosen->width;
                g_mfb.height    = chosen->height;
                g_mfb.canvas_w  = chosen->width;
                g_mfb.canvas_h  = chosen->height;
                if (g_mfb.mfb_instance) {
                    auto *e = reinterpret_cast<IORegistryEntry *>(g_mfb.mfb_instance);
                    kpi_IORegistryEntry_setPropU64(e, "DisplayWidth", g_mfb.width, 32u);
                    kpi_IORegistryEntry_setPropU64(e, "DisplayHeight", g_mfb.height, 32u);
                    kpi_IORegistryEntry_setPropU64(e, "canvas-width", g_mfb.canvas_w, 32u);
                    kpi_IORegistryEntry_setPropU64(e, "canvas-height", g_mfb.canvas_h, 32u);
                    kpi_IORegistryEntry_setPropU64(e, "DPTimingModeId", g_mfb.timing_id, 32u);
                    kpi_IORegistryEntry_setPropU64(e, "DPColorModeId", g_mfb.color_id, 32u);
                    kpi_IORegistryEntry_setPropU64(e, "DisplayRefreshMHz", chosen->refresh_mhz, 32u);
                }
                (void)reconfigure_surface_locked();
                kpi_IOLockUnlock(g_mfb.lock);
                if (refresh_changed && g_mfb.vsync_sleep_lock) {
                    kpi_IOLockLock(g_mfb.vsync_sleep_lock);
                    kpi_IOLockWakeup(g_mfb.vsync_sleep_lock, &g_mfb.vsync_running, false);
                    kpi_IOLockUnlock(g_mfb.vsync_sleep_lock);
                }
                flush_import_cache();
                ret = kIOReturnSuccess;
            }
        }
        break;

    case kSelGetHDCPDownstream:
        if (!args->structureOutput || args->structureOutputSize < 0x10u) {
            ret = kIOReturnBadArgument;
        } else {
            mem_zero(args->structureOutput, 0x10u);
            args->structureOutputSize = 0x10u;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelGetDigitalOutState:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            const uint64_t state = __atomic_load_n(&g_mfb.digital_out_state, __ATOMIC_ACQUIRE);
            __atomic_store_n(&st->told, static_cast<uint32_t>(state) + 1u, __ATOMIC_RELEASE);
            args->scalarOutput[0]   = state;
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelGetExtMirrorCap:
        if (!args->structureOutput || args->structureOutputSize < 0x14u) {
            ret = kIOReturnBadArgument;
        } else {
            mem_zero(args->structureOutput, 0x14u);
            args->structureOutputSize = 0x14u;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelSurfaceReplaceable:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            args->scalarOutput[0]   = 0ULL;
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelSetColorRemapMode:
        if (args->scalarInput && args->scalarInputCount >= 1u) {
            g_mfb.color_remap = static_cast<uint32_t>(args->scalarInput[0]);
            ret = kIOReturnSuccess;
        } else {
            ret = kIOReturnBadArgument;
        }
        break;

    case kSelSetCanvasSize: {
        const uint64_t scaled_w = static_cast<uint64_t>(g_mfb.native_w) * 2ULL;
        const uint64_t scaled_h = static_cast<uint64_t>(g_mfb.native_h) * 2ULL;
        const uint64_t max_cw   = (scaled_w > 4096ULL) ? ((scaled_w < 8192ULL) ? scaled_w : 8192ULL) : 4096ULL;
        const uint64_t max_ch   = (scaled_h > 2560ULL) ? ((scaled_h < 4320ULL) ? scaled_h : 4320ULL) : 2560ULL;
        if (!args->scalarInput || args->scalarInputCount < 2u ||
            args->scalarInput[0] < 640ULL || args->scalarInput[0] > max_cw ||
            args->scalarInput[1] < 480ULL || args->scalarInput[1] > max_ch) {
            ret = kIOReturnBadArgument;
        } else {
            const uint32_t cw = static_cast<uint32_t>(args->scalarInput[0]);
            const uint32_t ch = static_cast<uint32_t>(args->scalarInput[1]);
            kpi_IOLockLock(g_mfb.lock);
            g_mfb.canvas_w = cw;
            g_mfb.canvas_h = ch;
            if (g_mfb.mfb_instance) {
                auto *e = reinterpret_cast<IORegistryEntry *>(g_mfb.mfb_instance);
                kpi_IORegistryEntry_setPropU64(e, "canvas-width", cw, 32u);
                kpi_IORegistryEntry_setPropU64(e, "canvas-height", ch, 32u);
            }
            kpi_IOLockUnlock(g_mfb.lock);
            ret = kIOReturnSuccess;
        }
        break;
    }

    case kSelSPLCGetBrightness:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            args->scalarOutput[0]   = kBrightnessUnity;
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelSetNotify:
        if (!args->scalarInput || args->scalarInputCount < 3u) {
            ret = kIOReturnBadArgument;
        } else if (!g_mfb.notify_lock) {
            ret = kIOReturnNotReady;
        } else {
            const uint64_t cb     = args->scalarInput[0];
            const uint64_t refcon = args->scalarInput[1];
            const uint32_t type   = static_cast<uint32_t>(args->scalarInput[2]);
            kpi_IOLockLock(g_mfb.notify_lock);
            ret = g_mfb.notify.set_notify(
                self, cb, refcon, type,
                [&](ipc_port *port, uint64_t c, uint64_t r, uint64_t out_ref[8]) {
                    kpi_IOUserClient_setAsyncReference64(out_ref, port, c, r, st->task);
                });
            if (type == kNotifyHotPlug)
                resend_hotplug_locked();
            kpi_IOLockUnlock(g_mfb.notify_lock);
        }
        break;

    case kSelSupportedFrameInfo:
        if (args->structureOutput && args->structureOutputSize > 0u)
            mem_zero(args->structureOutput, args->structureOutputSize);
        if (args->scalarOutput && args->scalarOutputCount >= 2u) {
            args->scalarOutput[0]   = 0ULL;
            args->scalarOutput[1]   = 0ULL;
            args->scalarOutputCount = 2u;
        }
        ret = kIOReturnSuccess;
        break;

    case kSelGetCurAbsTime:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            args->scalarOutput[0]   = read_abs_time();
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelSetBlock:
        ret = kIOReturnSuccess;
        break;

    case kSelGetBlock: {
        const uint64_t btype = (args->scalarInput && args->scalarInputCount > 0u)
            ? args->scalarInput[0] : 0ULL;
        if (btype == kBlockDigitalOutMode) {
            if (!args->structureOutput || args->structureOutputSize < 8u) {
                ret = kIOReturnBadArgument;
            } else {
                mem_zero(args->structureOutput, args->structureOutputSize);
                auto *out32 = static_cast<uint32_t *>(args->structureOutput);
                out32[0] = g_mfb.color_id;
                out32[1] = g_mfb.timing_id;
                ret = kIOReturnSuccess;
            }
        } else {
            ret = kIOReturnUnsupported;
        }
        break;
    }

    case kSelDisplayedFbSurface:
        if (!args->scalarInput || args->scalarInputCount < 1u ||
            !args->scalarOutput || args->scalarOutputCount < 1u ||
            args->scalarInput[0] >= kMaxSwapLayers) {
            ret = kIOReturnBadArgument;
        } else {
            args->scalarOutput[0]   = st->last_sids[args->scalarInput[0]];
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelSwapCancel:
        if (!args->scalarInput || args->scalarInputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            ret = st->swaps.claim(args->scalarInput[0]) ? kIOReturnSuccess : kIOReturnNotReady;
        }
        break;

    case kSelSwapCancelAll:
        st->swaps.cancel_all();
        ret = kIOReturnSuccess;
        break;

    case kSelSwapGetCurrent:
    case kSelSwapCancelAllGetCur:
        if (!args->scalarOutput || args->scalarOutputCount < 1u) {
            ret = kIOReturnBadArgument;
        } else {
            if (selector == kSelSwapCancelAllGetCur)
                st->swaps.cancel_all();
            args->scalarOutput[0]   = st->swaps.accepted;
            args->scalarOutputCount = 1u;
            ret = kIOReturnSuccess;
        }
        break;

    case kSelSetFlags:
    case kSelSetDebugFlags:
    case kSelGetColorRemapMode:
    case kSelGetLinkQuality:
    case kSelGetProtectionOptions:
        if (args->scalarOutput && args->scalarOutputCount >= 1u) {
            args->scalarOutput[0]   = (selector == kSelGetColorRemapMode) ? g_mfb.color_remap : 0ULL;
            args->scalarOutputCount = 1u;
        }
        ret = kIOReturnSuccess;
        break;

    case kSelEnableStats:
    case kSelSwapSignal:
    case kSelSetDisplayDevice:
    case kSelEnableDithering:
    case kSelSetUnderrunColor:
    case kSelEnablePowerSavings:
    case kSelSetRenderingAngle:
    case kSelSetOverscanSafe:
    case kSelSetBrightnessCorr:
    case kSelSetMatrix:
    case kSelSPLCSetBrightness:
    case kSelSetParameter:
    case kSelSwapSetColorMatrix:
    case kSelSetTagMask:
    case kSelSetContrast:
    case kSelAnnounceNextSwapPTS:
    case kSelMapDisplayType:
    case kSelSetClamshellState:
        ret = kIOReturnSuccess;
        break;

    default:
        ret = kIOReturnUnsupported;
        break;
    }

    kpi_IOLockUnlock(st->lock);
    return ret;
}

} // namespace

bool register_framebuffer(IOService *provider) noexcept {
    if (g_mfb.mfb_instance || !provider)
        return g_mfb.mfb_instance != nullptr;

    uint32_t no_mfb = 0u;
    if (kpi_PE_parse_boot_argn("kido_no_mfb", &no_mfb, sizeof(no_mfb)) && no_mfb != 0u)
        return false;

    auto cleanup_locks = []() noexcept {
        if (g_mfb.vsync_sleep_lock) {
            kpi_IOLockFree(g_mfb.vsync_sleep_lock);
            g_mfb.vsync_sleep_lock = nullptr;
        }
        if (g_mfb.notify_lock) {
            kpi_IOLockFree(g_mfb.notify_lock);
            g_mfb.notify_lock = nullptr;
        }
        if (g_mfb.lock) {
            kpi_IOLockFree(g_mfb.lock);
            g_mfb.lock = nullptr;
        }
    };

    g_mfb.lock             = kpi_IOLockAlloc();
    g_mfb.notify_lock      = kpi_IOLockAlloc();
    g_mfb.vsync_sleep_lock = kpi_IOLockAlloc(); /* optional; vsync thread falls back if null */
    if (!g_mfb.lock || !g_mfb.notify_lock) {
        cleanup_locks();
        return false;
    }

    KidoDisplayInfoWire host_disp{};
    const bool has_host_disp = read_chosen_display_info(&host_disp);
    uint32_t pref_w           = has_host_disp ? host_disp.preferred_w : 0u;
    uint32_t pref_h           = has_host_disp ? host_disp.preferred_h : 0u;
    uint32_t pref_refresh_mhz = has_host_disp ? host_disp.preferred_refresh_mhz : 0u;
    const uint32_t scale_120  = has_host_disp ? host_disp.scale_120 : 0u;
    const uint32_t transport  = has_host_disp ? host_disp.transport : kDisplayTransportAuto;

    uint32_t req_hz = 0u;
    if (kpi_PE_parse_boot_argn("kido_refresh", &req_hz, sizeof(req_hz)) && req_hz >= 24u && req_hz <= 240u) {
        pref_refresh_mhz = req_hz * 1000u;
    }

    const DisplayMode &init_mode = select_display_mode(pref_w, pref_h, pref_refresh_mhz);
    uint32_t width_cm  = (has_host_disp && host_disp.width_cm > 0u) ? host_disp.width_cm : 53u;
    uint32_t height_cm = (has_host_disp && host_disp.height_cm > 0u) ? host_disp.height_cm : 30u;
    if (scale_120 >= kDisplayScale2x && (!has_host_disp || host_disp.width_cm == 0u)) {
        width_cm  = 60u;
        height_cm = 34u;
    }

    g_mfb.native_w          = init_mode.width;
    g_mfb.native_h          = init_mode.height;
    g_mfb.width             = init_mode.width;
    g_mfb.height            = init_mode.height;
    g_mfb.canvas_w          = init_mode.width;
    g_mfb.canvas_h          = init_mode.height;
    g_mfb.timing_id         = init_mode.timing_id;
    g_mfb.color_id          = kColorIdSdr;
    g_mfb.refresh_mhz       = init_mode.refresh_mhz;
    g_mfb.max_refresh_mhz   = compute_max_refresh_mhz(pref_refresh_mhz);
    g_mfb.pclk_hz           = init_mode.pclk_hz;
    g_mfb.width_cm          = width_cm;
    g_mfb.height_cm         = height_cm;
    g_mfb.scale_120         = scale_120;
    g_mfb.transport         = transport;
    g_mfb.dpi               = compute_display_dpi(init_mode.width, width_cm, scale_120);
    g_mfb.digital_out_state = 1ULL;
    g_mfb.powered           = true;

    auto *mfb = OSTypeAlloc(KidoVirtIOMobileFramebuffer);
    if (!mfb) {
        cleanup_locks();
        return false;
    }
    if (!mfb->init()) {
        mfb->release();
        cleanup_locks();
        return false;
    }
    publish_mfb_properties(mfb);

    if (!mfb->attach(provider)) {
        mfb->release();
        cleanup_locks();
        return false;
    }
    (void)mfb->start(provider);

    g_mfb.display_id = static_cast<uint32_t>(mfb->getRegistryEntryID());
    if (g_mfb.display_id == 0u)
        g_mfb.display_id = 1u;
    mfb->setProperty("DisplayID", g_mfb.display_id, 32u);
    mfb->registerService();
    g_mfb.mfb_instance = mfb;

    __atomic_store_n(&g_mfb.vsync_running, true, __ATOMIC_RELEASE);
    (void)::IOCreateThread(&vsync_thread_entry, nullptr);

    klog("[kido:mfb] KidoVirtIOMobileFramebuffer registered (%ux%u@%u, max_hz=%u, dpi=%u, scale_120=%u, tr=%s, id=%u, modes=%u)\n",
         g_mfb.width, g_mfb.height, g_mfb.refresh_mhz / 1000u, g_mfb.max_refresh_mhz / 1000u,
         g_mfb.dpi, g_mfb.scale_120,
         display_transport_name(g_mfb.transport, g_mfb.pclk_hz), g_mfb.display_id, kModeCount);
    return true;
}

} // namespace kido_vma2::mfb

bool IOMobileFramebufferVirtioUserClient::initWithTask(task_t owningTask, void *securityToken,
                                                       UInt32 type, OSDictionary *properties) {
    if (!IOUserClient::initWithTask(owningTask, securityToken, type, properties))
        return false;
    kido_vma2::mem_zero(&state_, sizeof(state_));
    state_.task    = owningTask;
    state_.lock    = kido_vma2::kpi_IOLockAlloc();
    state_.powered = true;
    return state_.lock != nullptr;
}

IOReturn IOMobileFramebufferVirtioUserClient::clientClose(void) {
    return kido_vma2::mfb::mfb_uc_clientClose(this);
}

void IOMobileFramebufferVirtioUserClient::free(void) {
    kido_vma2::mfb::unregister_notify_owner(this);
    if (state_.lock) {
        kido_vma2::kpi_IOLockFree(state_.lock);
        state_.lock = nullptr;
    }
    IOUserClient::free();
}

IOReturn IOMobileFramebufferVirtioUserClient::externalMethod(uint32_t selector,
                                                             IOExternalMethodArguments *arguments,
                                                             IOExternalMethodDispatch *dispatch,
                                                             OSObject *target, void *reference) {
    return kido_vma2::mfb::mfb_uc_externalMethod(this, selector, arguments, dispatch, target, reference);
}

IOReturn IOMobileFramebufferVirtioUserClient::registerNotificationPort(
    mach_port_t port, UInt32 type, io_user_reference_t refCon) {
    return kido_vma2::mfb::mfb_uc_registerNotificationPort(
        this, reinterpret_cast<kido_vma2::ipc_port *>(port), type, static_cast<uint32_t>(refCon));
}

IOReturn IOMobileFramebufferVirtioUserClient::registerNotificationPort(
    mach_port_t port, UInt32 type, UInt32 refCon) {
    return kido_vma2::mfb::mfb_uc_registerNotificationPort(
        this, reinterpret_cast<kido_vma2::ipc_port *>(port), type, refCon);
}

IOReturn KidoVirtIOMobileFramebuffer::newUserClient(task_t owningTask, void *securityID,
                                                    UInt32 type, OSDictionary *properties,
                                                    IOUserClient **handler) {
    if (!handler)
        return kIOReturnBadArgument;
    auto *uc = OSTypeAlloc(IOMobileFramebufferVirtioUserClient);
    if (!uc)
        return kIOReturnNoMemory;
    if (!uc->initWithTask(owningTask, securityID, type, properties) || !uc->attach(this)) {
        uc->release();
        return kIOReturnError;
    }
    if (!uc->start(this)) {
        uc->terminate();
        uc->release();
        return kIOReturnError;
    }
    *handler = uc;
    return kIOReturnSuccess;
}

IOReturn KidoVirtIOMobileFramebuffer::newUserClient(task_t owningTask, void *securityID,
                                                    UInt32 type, IOUserClient **handler) {
    return newUserClient(owningTask, securityID, type, nullptr, handler);
}

uint32_t KidoVirtIOMobileFramebuffer::get_framebuffer_id(void) {
    return kido_vma2::mfb::mfb_get_framebuffer_id(this);
}

uint32_t KidoVirtIOMobileFramebuffer::display_width(void) const {
    return kido_vma2::mfb::mfb_display_width(this);
}

uint32_t KidoVirtIOMobileFramebuffer::display_height(void) const {
    return kido_vma2::mfb::mfb_display_height(this);
}

void KidoVirtIOMobileFramebuffer::get_display_size(uint32_t *w, uint32_t *h) const {
    kido_vma2::mfb::mfb_get_display_size(this, w, h);
}
