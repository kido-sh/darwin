/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "gl_surface.hpp"

namespace kido_vma2::gl_surface {

namespace {

IOLock        *g_lock         = nullptr;
IOSurfaceRoot *g_surface_root = nullptr;
Registry       g_reg{};

IOSurfaceRoot *get_surface_root() noexcept {
    if (IOSurfaceRoot *cached = __atomic_load_n(&g_surface_root, __ATOMIC_ACQUIRE))
        return cached;
    OSDictionary *matching = kpi_IOService_serviceMatching("IOSurfaceRoot", nullptr);
    if (!matching)
        return nullptr;
    IOService *svc = kpi_IOService_copyMatchingService(matching);
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(matching));
    if (!svc)
        return nullptr;
    auto *root = reinterpret_cast<IOSurfaceRoot *>(svc);
    IOSurfaceRoot *expected = nullptr;
    if (!__atomic_compare_exchange_n(&g_surface_root, &expected, root, false,
                                     __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(svc));
        return expected;
    }
    return root;
}

} // namespace

void init() noexcept {
    if (!g_lock)
        g_lock = kpi_IOLockAlloc();
}

bool create_or_update(task_t task, uint32_t sid, uint32_t mode) noexcept {
    if (!g_lock)
        return false;
    kpi_IOLockLock(g_lock);
    const bool ok = g_reg.create_or_update(task, sid, mode);
    kpi_IOLockUnlock(g_lock);
    return ok;
}

bool set_shape(task_t task, uint32_t sid, uint32_t width, uint32_t height) noexcept {
    if (!g_lock)
        return false;
    kpi_IOLockLock(g_lock);
    const bool ok = g_reg.set_shape(task, sid, width, height);
    kpi_IOLockUnlock(g_lock);
    return ok;
}

bool query(task_t task, uint32_t sid, uint32_t *out_w, uint32_t *out_h,
           uint32_t *out_mode) noexcept {
    if (!g_lock)
        return false;
    kpi_IOLockLock(g_lock);
    const bool ok = g_reg.query(task, sid, out_w, out_h, out_mode);
    kpi_IOLockUnlock(g_lock);
    return ok;
}

bool bind_iosurface(task_t task, uint32_t sid, uint32_t index, uint32_t iosurface_id) noexcept {
    if (!g_lock)
        return false;
    kpi_IOLockLock(g_lock);
    const bool ok = g_reg.bind_iosurface(task, sid, index, iosurface_id);
    kpi_IOLockUnlock(g_lock);
    return ok;
}

bool clear_iosurfaces(task_t task, uint32_t sid) noexcept {
    if (!g_lock)
        return false;
    kpi_IOLockLock(g_lock);
    const bool ok = g_reg.clear_iosurfaces(task, sid);
    kpi_IOLockUnlock(g_lock);
    return ok;
}

void destroy(task_t task, uint32_t sid) noexcept {
    if (!g_lock)
        return;
    kpi_IOLockLock(g_lock);
    g_reg.destroy(task, sid);
    kpi_IOLockUnlock(g_lock);
}

IOReturn copy_iosurface_port(task_t task, uint32_t sid, uint32_t index,
                             uint32_t *out_port) noexcept {
    if (!g_lock || !task || sid == 0u || !out_port)
        return kIOReturnBadArgument;
    *out_port = 0u;

    kpi_IOLockLock(g_lock);
    const uint32_t iosurf_id = g_reg.resolve_iosurface(task, sid, index);
    kpi_IOLockUnlock(g_lock);
    if (iosurf_id == 0u)
        return kIOReturnNotFound;

    IOSurfaceRoot *root = get_surface_root();
    if (!root)
        return kIOReturnNotReady;

    IOSurface *surf = kpi_IOSurfaceRoot_lookupSurface(root, iosurf_id, task);
    if (!surf)
        return kIOReturnNotFound;

    uint32_t port_name = 0u;
    const IOReturn rc = kpi_IOSurfaceRoot_copyPortNameForSurfaceInTask(root, task, surf, &port_name);
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(surf));
    if (rc == kIOReturnSuccess)
        *out_port = port_name;
    return rc;
}

} // namespace kido_vma2::gl_surface
