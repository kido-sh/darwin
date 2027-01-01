/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#include <stdint.h>

#ifndef KIDO_VMA2_HOST_TEST
#include "kido_auxkc_kpi.hpp"
#else
#include <stddef.h>
using task_t = void *;
using IOReturn = int32_t;
inline constexpr IOReturn kIOReturnSuccess     = 0;
inline constexpr IOReturn kIOReturnNoMemory    = static_cast<IOReturn>(0xe00002bdU);
inline constexpr IOReturn kIOReturnBadArgument = static_cast<IOReturn>(0xe00002c2U);
inline constexpr IOReturn kIOReturnNotOpen     = static_cast<IOReturn>(0xe00002cdU);
inline constexpr IOReturn kIOReturnNotFound    = static_cast<IOReturn>(0xe00002f0U);
#endif

#include "../kmtl_proto.h"

namespace kido_vma2::gl_surface {

inline constexpr uint32_t kMaxEntries = 64u;
inline constexpr uint32_t kMaxBuffers = KMTL_GL_SURF_MAX_BUFFERS;

/* IOAccelSurface external method selectors (Apple IOGraphics / IOKit ABI). */
inline constexpr uint32_t kSelCreateSurface               = 7u;
inline constexpr uint32_t kSelSetSurfaceScale             = 8u;
inline constexpr uint32_t kSelSetFramebufferShape         = 9u;
inline constexpr uint32_t kSelSurfaceControl              = 16u;
inline constexpr uint32_t kSelSetFramebufferShapeBacking  = 17u;
inline constexpr uint32_t kControlGetIOSurfaceMachPort    = 0x14u;

struct Entry {
    bool     in_use;
    task_t   task;
    uint32_t sid;
    uint32_t mode;
    uint32_t width;
    uint32_t height;
    uint32_t iosurface_ids[kMaxBuffers];
};

/*
 * Bounded per-accelerator registry correlating SkyLight IOAccelSurface handles
 * (created by SLSOpenGLShimmedSurface) with userspace KidoVirtioMTLGLDrawable
 * backing IOSurfaces. Header-only state machine for host unit testing.
 */
struct Registry {
    Entry entries[kMaxEntries]{};

    Entry *find(task_t task, uint32_t sid) noexcept {
        if (!task || sid == 0u)
            return nullptr;
        for (uint32_t i = 0u; i < kMaxEntries; ++i) {
            if (entries[i].in_use && entries[i].task == task && entries[i].sid == sid)
                return &entries[i];
        }
        return nullptr;
    }

    const Entry *find(task_t task, uint32_t sid) const noexcept {
        if (!task || sid == 0u)
            return nullptr;
        for (uint32_t i = 0u; i < kMaxEntries; ++i) {
            if (entries[i].in_use && entries[i].task == task && entries[i].sid == sid)
                return &entries[i];
        }
        return nullptr;
    }

    bool create_or_update(task_t task, uint32_t sid, uint32_t mode) noexcept {
        if (!task || sid == 0u)
            return false;
        if (Entry *e = find(task, sid)) {
            e->mode = mode;
            return true;
        }
        for (uint32_t i = 0u; i < kMaxEntries; ++i) {
            if (!entries[i].in_use) {
                entries[i]        = Entry{};
                entries[i].in_use = true;
                entries[i].task   = task;
                entries[i].sid    = sid;
                entries[i].mode   = mode;
                return true;
            }
        }
        return false;
    }

    bool set_shape(task_t task, uint32_t sid, uint32_t width, uint32_t height) noexcept {
        Entry *e = find(task, sid);
        if (!e)
            return false;
        const uint32_t nw = (width > 0u) ? width : 1u;
        const uint32_t nh = (height > 0u) ? height : 1u;
        if (e->width != nw || e->height != nh) {
            e->width  = nw;
            e->height = nh;
            for (uint32_t b = 0u; b < kMaxBuffers; ++b)
                e->iosurface_ids[b] = 0u;
        }
        return true;
    }

    bool query(task_t task, uint32_t sid, uint32_t *out_w, uint32_t *out_h,
               uint32_t *out_mode) const noexcept {
        const Entry *e = find(task, sid);
        if (!e)
            return false;
        if (out_w) *out_w = e->width;
        if (out_h) *out_h = e->height;
        if (out_mode) *out_mode = e->mode;
        return true;
    }

    bool bind_iosurface(task_t task, uint32_t sid, uint32_t index, uint32_t iosurface_id) noexcept {
        if (index >= kMaxBuffers)
            return false;
        Entry *e = find(task, sid);
        if (!e)
            return false;
        e->iosurface_ids[index] = iosurface_id;
        return true;
    }

    bool clear_iosurfaces(task_t task, uint32_t sid) noexcept {
        Entry *e = find(task, sid);
        if (!e)
            return false;
        for (uint32_t b = 0u; b < kMaxBuffers; ++b)
            e->iosurface_ids[b] = 0u;
        return true;
    }

    uint32_t resolve_iosurface(task_t task, uint32_t sid, uint32_t index) const noexcept {
        const Entry *e = find(task, sid);
        if (!e)
            return 0u;
        const uint32_t slot = index % kMaxBuffers;
        if (e->iosurface_ids[slot] != 0u)
            return e->iosurface_ids[slot];
        return e->iosurface_ids[0];
    }

    void destroy(task_t task, uint32_t sid) noexcept {
        if (Entry *e = find(task, sid))
            *e = Entry{};
    }
};

/* Parse width/height from IOAccelDeviceRegion header (num_rects + int16 bounds {x,y,w,h}). */
inline bool parse_device_region_size(const void *buf, size_t len,
                                     uint32_t *out_w, uint32_t *out_h) noexcept {
    if (!buf || len < 12u || !out_w || !out_h)
        return false;
    const auto *b = static_cast<const uint8_t *>(buf);
    const int16_t raw_w = static_cast<int16_t>(
        static_cast<uint16_t>(b[8]) | (static_cast<uint16_t>(b[9]) << 8));
    const int16_t raw_h = static_cast<int16_t>(
        static_cast<uint16_t>(b[10]) | (static_cast<uint16_t>(b[11]) << 8));
    *out_w = (raw_w > 0) ? static_cast<uint32_t>(raw_w) : 1u;
    *out_h = (raw_h > 0) ? static_cast<uint32_t>(raw_h) : 1u;
    return true;
}

/*
 * Replace or attach a client's active GL surface while holding the client lock.
 * Rejects closed clients and destroys any prior differing surface ID so one client
 * cannot exhaust registry slots across repeated CreateSurface calls.
 */
template <typename CreateFn, typename DestroyFn>
inline IOReturn attach_client_surface_locked(bool client_closed, task_t task,
                                             uint32_t *client_sid, uint32_t new_sid,
                                             uint32_t mode,
                                             CreateFn &&create_fn,
                                             DestroyFn &&destroy_fn) noexcept {
    if (!client_sid || !task || new_sid == 0u)
        return kIOReturnBadArgument;
    if (client_closed)
        return kIOReturnNotOpen;
    const uint32_t old_sid = *client_sid;
    if (!create_fn(task, new_sid, mode))
        return kIOReturnNoMemory;
    if (old_sid != 0u && old_sid != new_sid)
        destroy_fn(task, old_sid);
    *client_sid = new_sid;
    return kIOReturnSuccess;
}

/*
 * Validate scalar output storage before copying an IOSurface Mach send right so
 * callers that omit scalarOutput never leak a port right into their task.
 */
template <typename CopyPortFn>
inline IOReturn control_get_iosurface_mach_port(task_t task, uint32_t sid, uint32_t index,
                                                uint64_t *scalar_output,
                                                uint32_t *scalar_output_count,
                                                CopyPortFn &&copy_port_fn) noexcept {
    if (!scalar_output || !scalar_output_count || *scalar_output_count < 1u)
        return kIOReturnBadArgument;
    if (sid == 0u)
        return kIOReturnNotOpen;
    uint32_t port_name = 0u;
    const IOReturn rc = copy_port_fn(task, sid, index, &port_name);
    if (rc != kIOReturnSuccess)
        return rc;
    scalar_output[0]     = port_name;
    *scalar_output_count = 1u;
    return kIOReturnSuccess;
}

#ifndef KIDO_VMA2_HOST_TEST
void init() noexcept;
bool create_or_update(task_t task, uint32_t sid, uint32_t mode) noexcept;
bool set_shape(task_t task, uint32_t sid, uint32_t width, uint32_t height) noexcept;
bool query(task_t task, uint32_t sid, uint32_t *out_w, uint32_t *out_h,
           uint32_t *out_mode) noexcept;
bool bind_iosurface(task_t task, uint32_t sid, uint32_t index, uint32_t iosurface_id) noexcept;
bool clear_iosurfaces(task_t task, uint32_t sid) noexcept;
void destroy(task_t task, uint32_t sid) noexcept;
IOReturn copy_iosurface_port(task_t task, uint32_t sid, uint32_t index,
                             uint32_t *out_port) noexcept;
#endif

} // namespace kido_vma2::gl_surface
