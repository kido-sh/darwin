/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "iosurface_pageoff.hpp"
#include "virtio_pci.hpp"

namespace kido_vma2::pageoff {

namespace {

inline constexpr const char *kTokenKeys[kMaxPlanes] = {
    "KidoVirtioMetalToken",
    "KidoVirtioMetalTokenP1",
    "KidoVirtioMetalTokenP2",
    "KidoVirtioMetalTokenP3",
};

inline constexpr const char *kSeedKeys[kMaxPlanes] = {
    "KidoIOSurfaceSyncedSeed",
    "KidoIOSurfaceSyncedSeedP1",
    "KidoIOSurfaceSyncedSeedP2",
    "KidoIOSurfaceSyncedSeedP3",
};

struct Manager {
    bool           enabled       = false;
    IOService     *accel_service = nullptr;
    IOSurfaceRoot *surface_root  = nullptr;
    IOLock        *lock          = nullptr;
    uint32_t       pageoff_cid   = 0u;
    Table          table{};
};

Manager g_mgr{};

inline void cache_enable_orphaning(IOSurfaceDeviceCache *cache) noexcept {
    const uint8_t one = 1u;
    mem_copy(reinterpret_cast<uint8_t *>(cache) + kpi::kDevCacheOffCanBeOrphaned,
             &one, sizeof(one));
}

IOSurfaceRoot *get_surface_root() noexcept {
    if (IOSurfaceRoot *cached = __atomic_load_n(&g_mgr.surface_root, __ATOMIC_ACQUIRE))
        return cached;
    OSDictionary *m = kpi_IOService_serviceMatching("IOSurfaceRoot", nullptr);
    if (!m)
        return nullptr;
    IOService *svc = kpi_IOService_copyMatchingService(m);
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(m));
    if (!svc)
        return nullptr;
    auto *root = reinterpret_cast<IOSurfaceRoot *>(svc);
    IOSurfaceRoot *expected = nullptr;
    if (!__atomic_compare_exchange_n(&g_mgr.surface_root, &expected, root, false,
                                     __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(svc));
        return expected;
    }
    return root;
}

void destroy_host_handles(const HandleDestroyList &list) noexcept {
    for (uint32_t i = 0u; i < list.count; ++i) {
        if (list.handles[i] == 0ULL)
            continue;
        struct kmtl_req_hdr req{};
        struct kmtl_resp_hdr resp{};
        kmtl_init_req(&req, KMTL_OP_DESTROY_TEXTURE, g_mgr.pageoff_cid, list.handles[i]);
        (void)transport::submit_rpc_timeout(&req, nullptr, 0u, &resp, nullptr, 0u, kRpcTimeoutMs);
    }
}

uint64_t import_host_token(const uint8_t token[KMTL_IOSURFACE_TOKEN_LEN]) noexcept {
    struct kmtl_iosurface_import_req ireq{};
    mem_copy(ireq.token, token, KMTL_IOSURFACE_TOKEN_LEN);

    struct kmtl_req_hdr req{};
    struct kmtl_resp_hdr resp{};
    struct kmtl_iosurface_info info{};
    kmtl_init_req(&req, KMTL_OP_IMPORT_IOSURFACE, g_mgr.pageoff_cid);
    const IOReturn rc = transport::submit_rpc_timeout(
        &req, &ireq, sizeof(ireq), &resp, &info, sizeof(info), kRpcTimeoutMs);
    if (rc != kIOReturnSuccess || resp.status != KMTL_OK || resp.handle == 0ULL)
        return 0ULL;
    return resp.handle;
}

bool read_surface_seed_prop(const IOSurface *surf, const char *key, uint32_t *out_seed) noexcept {
    uint32_t dummy_seed = 0u;
    OSObject *val = kpi_IOSurface_copyValue(surf, key, &dummy_seed);
    if (!val)
        return false;
    bool ok = false;
    auto *data = reinterpret_cast<const OSData *>(
        kpi_OSMetaClassBase_metaCast(reinterpret_cast<const OSMetaClassBase *>(val), "OSData"));
    if (data && kpi_OSData_getLength(data) == sizeof(uint32_t)) {
        if (const auto *raw = static_cast<const uint8_t *>(kpi_OSData_getBytesNoCopy(data))) {
            *out_seed = static_cast<uint32_t>(raw[0]) |
                        (static_cast<uint32_t>(raw[1]) << 8) |
                        (static_cast<uint32_t>(raw[2]) << 16) |
                        (static_cast<uint32_t>(raw[3]) << 24);
            ok = true;
        }
    }
    kpi_OSObject_release(val);
    return ok;
}

bool surface_has_token_prop(const IOSurface *surf, const char *key) noexcept {
    uint32_t dummy_seed = 0u;
    OSObject *val = kpi_IOSurface_copyValue(surf, key, &dummy_seed);
    if (!val)
        return false;
    auto *data = reinterpret_cast<const OSData *>(
        kpi_OSMetaClassBase_metaCast(reinterpret_cast<const OSMetaClassBase *>(val), "OSData"));
    const bool ok = (data && kpi_OSData_getLength(data) == KMTL_IOSURFACE_TOKEN_LEN);
    kpi_OSObject_release(val);
    return ok;
}

void write_surface_seed_prop(IOSurface *surf, const char *key, uint32_t seed) noexcept {
    uint8_t raw[4];
    raw[0] = static_cast<uint8_t>(seed & 0xffu);
    raw[1] = static_cast<uint8_t>((seed >> 8) & 0xffu);
    raw[2] = static_cast<uint8_t>((seed >> 16) & 0xffu);
    raw[3] = static_cast<uint8_t>((seed >> 24) & 0xffu);
    OSData *data = kpi_OSData_withBytes(raw, sizeof(raw));
    if (!data)
        return;
    uint32_t out_seed = 0u;
    (void)kpi_IOSurface_setValue(surf, key,
                                 reinterpret_cast<const OSMetaClassBase *>(data),
                                 &out_seed);
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(data));
}

void update_synced_seed_across_planes(IOSurface *surf, uint32_t written_plane,
                                      uint32_t pre_seed, uint32_t new_seed) noexcept {
    if (!surf || written_plane >= kMaxPlanes)
        return;
    write_surface_seed_prop(surf, kSeedKeys[written_plane], new_seed);
    for (uint32_t q = 0u; q < kMaxPlanes; ++q) {
        if (q == written_plane)
            continue;
        if (!surface_has_token_prop(surf, kTokenKeys[q]))
            continue;
        uint32_t existing = 0u;
        if (read_surface_seed_prop(surf, kSeedKeys[q], &existing) && existing != pre_seed)
            continue;
        write_surface_seed_prop(surf, kSeedKeys[q], new_seed);
    }
}

bool query_plane_geometry(const IOSurface *surf, uint32_t plane,
                          const PlaneState &fallback,
                          uint32_t *out_w, uint32_t *out_h,
                          uint32_t *out_bpr, uint32_t *out_bpe,
                          uint64_t *out_off) noexcept {
    const uint32_t pcnt = kpi_IOSurface_getPlaneCount(surf);
    uint32_t w = 0u, h = 0u, bpr = 0u, bpe = 0u;
    uint64_t off = 0ULL;
    if (pcnt > 0u) {
        if (plane >= pcnt)
            return false;
        w   = kpi_IOSurface_getPlaneWidth(surf, plane);
        h   = kpi_IOSurface_getPlaneHeight(surf, plane);
        bpr = kpi_IOSurface_getPlaneBytesPerRow(surf, plane);
        bpe = kpi_IOSurface_getPlaneBytesPerElement(surf, plane);
        off = kpi_IOSurface_getPlaneOffset(surf, plane);
    } else {
        if (plane != 0u)
            return false;
        w   = kpi_IOSurface_getWidth(surf);
        h   = kpi_IOSurface_getHeight(surf);
        bpr = kpi_IOSurface_getBytesPerRow(surf);
        bpe = kpi_IOSurface_getBytesPerElement(surf);
        off = kpi_IOSurface_getBaseOffset(surf);
    }
    if (w == 0u)   w   = fallback.width;
    if (h == 0u)   h   = fallback.height;
    if (bpr == 0u) bpr = fallback.bytes_per_row;
    if (fallback.width > 0u && fallback.width < w)
        w = fallback.width;
    if (fallback.height > 0u && fallback.height < h)
        h = fallback.height;
    if (fallback.bytes_per_element > 0u && fallback.bytes_per_element <= 16u)
        bpe = fallback.bytes_per_element;
    if (w == 0u || h == 0u || bpr == 0u || bpe == 0u || bpe > 16u)
        return false;
    *out_w   = w;
    *out_h   = h;
    *out_bpr = bpr;
    *out_bpe = bpe;
    *out_off = off;
    return true;
}

/*
 * Read back all dirty planes in `snap` from the host worker into a bounce buffer,
 * copying into `surf`'s backing IOMemoryDescriptor ONLY after each strip RPC succeeds.
 * Called strictly outside `g_mgr.lock` and with `surf->mutex` unlocked.
 */
bool readback_snapshot_to_surface(const Snapshot &snap, IOSurface *surf,
                                  uint64_t *out_bytes) noexcept {
    if (out_bytes)
        *out_bytes = 0ULL;
    if (!surf || snap.dirty_plane_mask == 0u)
        return true;

    IOMemoryDescriptor *md = kpi_IOSurface_getMemoryDescriptor(surf);
    if (!md)
        return false;
    const uint64_t md_len = kpi_IOMemoryDescriptor_getLength(md);
    if (md_len == 0ULL)
        return false;

    auto mem_guard = make_prepared_memory_guard<IOMemoryDescriptor, IOMemoryMap>(
        md, md_len,
        [](IOMemoryDescriptor *d) noexcept -> int32_t {
            return static_cast<int32_t>(kpi_IOGeneralMemoryDescriptor_prepare(d, kIODirectionNone));
        },
        [](IOMemoryDescriptor *d) noexcept -> int32_t {
            return static_cast<int32_t>(kpi_IOGeneralMemoryDescriptor_complete(d, kIODirectionNone));
        },
        [](IOMemoryDescriptor *d) noexcept -> IOMemoryMap * {
            return kpi_IOMemoryDescriptor_map(d, 0u);
        },
        [](IOMemoryMap *m) noexcept -> uint64_t {
            return kpi_IOMemoryMap_getVirtualAddress(m);
        },
        [](IOMemoryMap *m) noexcept -> uint64_t {
            return kpi_IOMemoryMap_getLength(m);
        },
        [](IOMemoryMap *m) noexcept {
            kpi_OSObject_release(reinterpret_cast<const OSObject *>(m));
        });
    if (!mem_guard.prepared) {
        klog("[kido:pageoff] prepare fail sid=%u rc=0x%x\n",
             snap.surface_id, static_cast<unsigned>(mem_guard.prepare_rc));
        return false;
    }
    uint8_t *mapped_base = mem_guard.mapped_base;

    bool all_ok = true;
    uint64_t total_bytes = 0ULL;

    for (uint32_t p = 0u; p < kMaxPlanes; ++p) {
        if ((snap.dirty_plane_mask & (1u << p)) == 0u)
            continue;
        const PlaneState &ps = snap.planes[p];
        if (ps.host_tex_handle == 0ULL) {
            all_ok = false;
            break;
        }

        uint32_t w = 0u, h = 0u, surf_bpr = 0u, bpe = 0u;
        uint64_t plane_off = 0ULL;
        if (!query_plane_geometry(surf, p, ps, &w, &h, &surf_bpr, &bpe, &plane_off)) {
            klog("[kido:pageoff] geom fail sid=%u p=%u pf=%u ps=%ux%u bpr=%u bpe=%u\n",
                 snap.surface_id, p, ps.pixel_format, ps.width, ps.height,
                 ps.bytes_per_row, ps.bytes_per_element);
            all_ok = false;
            break;
        }

        StripPlan plan{};
        if (!compute_strip_plan(w, h, surf_bpr, bpe, plane_off, md_len, kChunkMaxBytes, &plan)) {
            klog("[kido:pageoff] plan fail sid=%u p=%u pf=%u %ux%u bpr=%u bpe=%u off=%llu md=%llu\n",
                 snap.surface_id, p, ps.pixel_format, w, h, surf_bpr, bpe,
                 static_cast<unsigned long long>(plane_off),
                 static_cast<unsigned long long>(md_len));
            all_ok = false;
            break;
        }

        auto *bounce = static_cast<uint8_t *>(kpi_IOMallocData(static_cast<size_t>(plan.max_chunk_bytes)));
        if (!bounce) {
            all_ok = false;
            break;
        }

        bool plane_ok = true;
        for (uint32_t y = 0u; y < h; y += plan.max_rows) {
            const uint32_t rows = (h - y < plan.max_rows) ? (h - y) : plan.max_rows;
            const uint64_t chunk_bytes = static_cast<uint64_t>(rows) * plan.tight_row;

            struct kmtl_tex_region_req rreq{};
            mem_zero(&rreq, sizeof(rreq));
            rreq.x               = 0u;
            rreq.y               = y;
            rreq.z               = 0u;
            rreq.width           = w;
            rreq.height          = rows;
            rreq.depth           = 1u;
            rreq.mipmap_level    = 0u;
            rreq.slice           = 0u;
            rreq.bytes_per_row   = plan.tight_row;
            rreq.bytes_per_image = 0ULL;
            rreq.data_len        = chunk_bytes;

            struct kmtl_req_hdr req{};
            struct kmtl_resp_hdr resp{};
            kmtl_init_req(&req, KMTL_OP_TEXTURE_GET_BYTES, g_mgr.pageoff_cid, ps.host_tex_handle);
            const IOReturn rc = transport::submit_rpc_timeout(
                &req, &rreq, sizeof(rreq), &resp,
                bounce, static_cast<uint32_t>(chunk_bytes), kRpcTimeoutMs);
            if (rc != kIOReturnSuccess || resp.status != KMTL_OK || resp.extra_len < chunk_bytes) {
                klog("[kido:pageoff] rpc fail sid=%u p=%u pf=%u %ux%u y=%u rows=%u rc=0x%x st=%d ex=%u/%llu\n",
                     snap.surface_id, p, ps.pixel_format, w, h, y, rows,
                     static_cast<unsigned>(rc), resp.status, resp.extra_len,
                     static_cast<unsigned long long>(chunk_bytes));
                plane_ok = false;
                break;
            }

            const uint64_t dst_strip_off = plane_off + static_cast<uint64_t>(y) * surf_bpr;
            if (surf_bpr == plan.tight_row) {
                if (mapped_base) {
                    mem_copy(mapped_base + dst_strip_off, bounce, static_cast<size_t>(chunk_bytes));
                } else if (kpi_IOMemoryDescriptor_writeBytes(md, dst_strip_off, bounce, chunk_bytes) != chunk_bytes) {
                    plane_ok = false;
                    break;
                }
            } else {
                for (uint32_t r = 0u; r < rows; ++r) {
                    const uint64_t row_dst = dst_strip_off + static_cast<uint64_t>(r) * surf_bpr;
                    const uint8_t *row_src = bounce + static_cast<size_t>(static_cast<uint64_t>(r) * plan.tight_row);
                    if (mapped_base) {
                        mem_copy(mapped_base + row_dst, row_src, static_cast<size_t>(plan.tight_row));
                    } else if (kpi_IOMemoryDescriptor_writeBytes(md, row_dst, row_src, plan.tight_row) != plan.tight_row) {
                        plane_ok = false;
                        break;
                    }
                }
                if (!plane_ok)
                    break;
            }
            total_bytes += chunk_bytes;
        }

        kpi_IOFreeData(bounce, static_cast<size_t>(plan.max_chunk_bytes));
        if (!plane_ok) {
            all_ok = false;
            break;
        }
    }

    mem_guard.teardown();
    if (out_bytes)
        *out_bytes = total_bytes;
    return all_ok;
}

void handle_pageoff_callback(IOSurfaceDeviceCache *cache) noexcept {
    if (!cache || !g_mgr.enabled || !g_mgr.lock)
        return;

    const uint64_t key = reinterpret_cast<uintptr_t>(cache);
    Snapshot snap{};

    kpi_IOLockLock(g_mgr.lock);
    for (;;) {
        if (!g_mgr.table.begin_pageoff(key, &snap) || !snap.found) {
            kpi_IOLockUnlock(g_mgr.lock);
            return;
        }
        if (snap.busy) {
            (void)kpi_IOLockSleep(g_mgr.lock, &g_mgr.table.entries[snap.slot_idx].paging_off, kThreadUnint);
            continue;
        }
        if (!snap.has_dirty) {
            kpi_IOLockUnlock(g_mgr.lock);
            return;
        }
        break;
    }
    kpi_IOLockUnlock(g_mgr.lock);

    /* `IOSurface::lockSurface` keeps `surf` alive and drops `surf->mutex` before `pageOff()`. */
    IOSurface *surf = reinterpret_cast<IOSurface *>(static_cast<uintptr_t>(snap.surface_ptr));
    uint64_t bytes_copied = 0ULL;
    const bool ok = readback_snapshot_to_surface(snap, surf, &bytes_copied);

    HandleDestroyList to_destroy{};
    kpi_IOLockLock(g_mgr.lock);
    g_mgr.table.finish_pageoff(snap.slot_idx, snap.gen, snap.dirty_plane_mask,
                               ok, bytes_copied, false, &to_destroy);
    kpi_IOLockWakeup(g_mgr.lock, &g_mgr.table.entries[snap.slot_idx].paging_off, false);
    kpi_IOLockUnlock(g_mgr.lock);

    destroy_host_handles(to_destroy);
}

void handle_free_callback(IOSurfaceDeviceCache *cache) noexcept {
    if (!cache || !g_mgr.enabled || !g_mgr.lock)
        return;

    const uint64_t key = reinterpret_cast<uintptr_t>(cache);
    HandleDestroyList to_destroy{};

    kpi_IOLockLock(g_mgr.lock);
    for (;;) {
        bool need_wait = false;
        uint32_t wait_slot = 0u;
        (void)g_mgr.table.remove_on_free(key, &need_wait, &wait_slot, &to_destroy);
        if (!need_wait)
            break;
        (void)kpi_IOLockSleep(g_mgr.lock, &g_mgr.table.entries[wait_slot].paging_off, kThreadUnint);
    }
    kpi_IOLockUnlock(g_mgr.lock);

    destroy_host_handles(to_destroy);
}

void device_cache_control(void *, IOSurfaceDeviceCache *cache,
                          uint32_t op, uint64_t, uint64_t) noexcept {
    switch (op) {
    case kDevCacheOpPageOff:
        handle_pageoff_callback(cache);
        break;
    case kDevCacheOpAccelRelease:
        if (cache)
            kpi_IOSurfaceDeviceCache_release(cache);
        break;
    case kDevCacheOpFree:
        handle_free_callback(cache);
        break;
    case kDevCacheOpWait:
    case kDevCacheOpPurge:
    default:
        break;
    }
}

bool evict_lru_if_needed(uint64_t skip_cache_key, uint32_t plane,
                         uint64_t tok_lo, uint64_t tok_hi) noexcept {
    for (uint32_t attempt = 0u; attempt < 4u; ++attempt) {
        Snapshot snap{};
        IOSurface *victim_surf = nullptr;

        kpi_IOLockLock(g_mgr.lock);
        if (!g_mgr.table.needs_lru_eviction(skip_cache_key, plane, tok_lo, tok_hi)) {
            kpi_IOLockUnlock(g_mgr.lock);
            return true;
        }

        int32_t cursor = -1;
        for (uint32_t scan = 0u; scan < kMaxEntries; ++scan) {
            uint32_t vslot = 0u;
            uint64_t vsurf_ptr = 0ULL;
            int32_t next_cur = -1;
            if (!g_mgr.table.find_lru_dirty_victim(skip_cache_key, cursor, &vslot, &vsurf_ptr, &next_cur))
                break;
            cursor = next_cur;
            if (vsurf_ptr == 0ULL)
                continue;
            auto *cand = reinterpret_cast<IOSurface *>(static_cast<uintptr_t>(vsurf_ptr));
            if (!kpi_IOSurface_tryRetain(cand))
                continue;
            if (g_mgr.table.begin_pageoff_slot(vslot, &snap) && snap.has_dirty) {
                victim_surf = cand;
                break;
            }
            /* Candidate became clean or busy; release outside lock on next check. */
            kpi_IOLockUnlock(g_mgr.lock);
            kpi_OSObject_release(reinterpret_cast<const OSObject *>(cand));
            kpi_IOLockLock(g_mgr.lock);
            cursor = -1;
        }
        kpi_IOLockUnlock(g_mgr.lock);

        if (!victim_surf)
            return false;

        uint64_t bytes_copied = 0ULL;
        const bool ok = readback_snapshot_to_surface(snap, victim_surf, &bytes_copied);

        HandleDestroyList to_destroy{};
        kpi_IOLockLock(g_mgr.lock);
        g_mgr.table.finish_pageoff(snap.slot_idx, snap.gen, snap.dirty_plane_mask,
                                   ok, bytes_copied, true, &to_destroy);
        kpi_IOLockWakeup(g_mgr.lock, &g_mgr.table.entries[snap.slot_idx].paging_off, false);
        kpi_IOLockUnlock(g_mgr.lock);

        destroy_host_handles(to_destroy);
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(victim_surf));
    }

    kpi_IOLockLock(g_mgr.lock);
    const bool ready = !g_mgr.table.needs_lru_eviction(skip_cache_key, plane, tok_lo, tok_hi);
    kpi_IOLockUnlock(g_mgr.lock);
    return ready;
}

} // namespace

bool init(IOService *accel_service) noexcept {
    if (g_mgr.enabled)
        return true;
    if (!accel_service || !transport::is_online())
        return false;
    if ((transport::device_config().flags & KMTL_FEAT_IOSURFACE) == 0u) {
        klog("[kido:pageoff] KMTL_FEAT_IOSURFACE absent; lazy pageOff disabled\n");
        return false;
    }

    uint32_t disabled = 0u;
    if (kpi_PE_parse_boot_argn("kido_no_pageoff", &disabled, sizeof(disabled)) && disabled != 0u) {
        klog("[kido:pageoff] disabled via kido_no_pageoff boot-arg\n");
        return false;
    }

    IOLock *lock = kpi_IOLockAlloc();
    if (!lock)
        return false;

    auto *storage = static_cast<Entry *>(kpi_IOMallocData(sizeof(Entry) * kMaxEntries));
    if (!storage) {
        kpi_IOLockFree(lock);
        return false;
    }

    const uint32_t cid = transport::alloc_client_id();
    struct kmtl_req_hdr req{};
    struct kmtl_resp_hdr resp{};
    kmtl_init_req(&req, KMTL_OP_CLIENT_OPEN, cid);
    const IOReturn rc = transport::submit_rpc_timeout(&req, nullptr, 0u, &resp, nullptr, 0u, kRpcTimeoutMs);
    if (rc != kIOReturnSuccess || resp.status != KMTL_OK) {
        kpi_IOFreeData(storage, sizeof(Entry) * kMaxEntries);
        kpi_IOLockFree(lock);
        klog("[kido:pageoff] failed to open kernel pageOff client (rc=0x%x st=%d)\n",
             static_cast<unsigned>(rc), resp.status);
        return false;
    }

    g_mgr.lock          = lock;
    g_mgr.accel_service = accel_service;
    g_mgr.pageoff_cid   = cid;
    g_mgr.table.init(storage, kMaxEntries, kMaxPinnedHandles);
    __atomic_store_n(&g_mgr.enabled, true, __ATOMIC_RELEASE);

    klog("[kido:pageoff] native IOSurfaceDeviceCache pageOff enabled (cid=%u cap=%u)\n",
         cid, kMaxEntries);
    return true;
}

bool is_enabled() noexcept {
    return __atomic_load_n(&g_mgr.enabled, __ATOMIC_ACQUIRE);
}

IOReturn mark_surface_dirty(task_t client_task,
                            const struct kmtl_iosurface_dirty_req &req,
                            uint32_t *out_new_seed,
                            uint64_t *out_gen) noexcept {
    if (out_new_seed) *out_new_seed = 0u;
    if (out_gen)      *out_gen      = 0ULL;
    if (!is_enabled() || !g_mgr.lock || !g_mgr.accel_service)
        return kIOReturnUnsupported;
    if (req.surface_id == 0u || req.plane >= kMaxPlanes)
        return kIOReturnBadArgument;

    uint64_t tok_lo = 0ULL, tok_hi = 0ULL;
    mem_copy(&tok_lo, req.token, sizeof(tok_lo));
    mem_copy(&tok_hi, req.token + sizeof(tok_lo), sizeof(tok_hi));
    if (tok_lo == 0ULL && tok_hi == 0ULL)
        return kIOReturnBadArgument;

    IOSurfaceRoot *root = get_surface_root();
    if (!root)
        return kIOReturnNotReady;

    IOSurface *surf = kpi_IOSurfaceRoot_lookupSurface(root, req.surface_id, client_task);
    if (!surf)
        return kIOReturnNotFound;

    IOSurfaceDeviceCache *cache =
        kpi_IOSurface_deviceCacheForAccelerator(surf, g_mgr.accel_service, kGpuId, 0u);
    if (!cache) {
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(surf));
        return kIOReturnNoMemory;
    }

    const uint64_t cache_key = reinterpret_cast<uintptr_t>(cache);
    const uint64_t surf_ptr  = reinterpret_cast<uintptr_t>(surf);

    /* Configure orphaning and controlFunc under g_mgr.lock (non-blocking). */
    kpi_IOLockLock(g_mgr.lock);
    cache_enable_orphaning(cache);
    cache->setControlFunc(&g_mgr, &device_cache_control);
    const bool already_pinned = g_mgr.table.has_cached_handle(cache_key, req.plane, tok_lo, tok_hi);
    kpi_IOLockUnlock(g_mgr.lock);

    uint64_t new_handle = 0ULL;
    if (!already_pinned) {
        if (!evict_lru_if_needed(cache_key, req.plane, tok_lo, tok_hi)) {
            kpi_IOSurfaceDeviceCache_release(cache);
            kpi_OSObject_release(reinterpret_cast<const OSObject *>(surf));
            return kIOReturnNoResources;
        }
        new_handle = import_host_token(req.token);
        if (new_handle == 0ULL) {
            kpi_IOSurfaceDeviceCache_release(cache);
            kpi_OSObject_release(reinterpret_cast<const OSObject *>(surf));
            return kIOReturnIOError;
        }
    }

    uint64_t gen = 0ULL;
    HandleDestroyList to_destroy{};
    bool marked = false;
    uint32_t import_retries = 0u;

    kpi_IOLockLock(g_mgr.lock);
    for (;;) {
        bool need_wait = false;
        uint32_t wait_slot = 0u;
        marked = g_mgr.table.mark_dirty(
            cache_key, surf_ptr, req.surface_id, req.plane,
            tok_lo, tok_hi, new_handle,
            req.width, req.height, req.bytes_per_row, req.bytes_per_element, req.pixel_format,
            &gen, &to_destroy, &need_wait, &wait_slot);
        if (marked) {
            new_handle = 0ULL; /* Ownership transferred (or queued in to_destroy). */
            break;
        }
        if (need_wait) {
            (void)kpi_IOLockSleep(g_mgr.lock, &g_mgr.table.entries[wait_slot].paging_off, kThreadUnint);
            continue;
        }
        /* Re-check if a cached handle was raced away while we unlocked. */
        if (new_handle == 0ULL && import_retries < 2u) {
            ++import_retries;
            kpi_IOLockUnlock(g_mgr.lock);
            if (!evict_lru_if_needed(cache_key, req.plane, tok_lo, tok_hi)) {
                kpi_IOSurfaceDeviceCache_release(cache);
                kpi_OSObject_release(reinterpret_cast<const OSObject *>(surf));
                return kIOReturnNoResources;
            }
            new_handle = import_host_token(req.token);
            if (new_handle == 0ULL) {
                kpi_IOSurfaceDeviceCache_release(cache);
                kpi_OSObject_release(reinterpret_cast<const OSObject *>(surf));
                return kIOReturnIOError;
            }
            kpi_IOLockLock(g_mgr.lock);
            continue;
        }
        break;
    }
    kpi_IOLockUnlock(g_mgr.lock);

    if (!marked && new_handle != 0ULL)
        to_destroy.push(new_handle);
    destroy_host_handles(to_destroy);

    if (!marked) {
        kpi_IOSurfaceDeviceCache_release(cache);
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(surf));
        return kIOReturnNoResources;
    }

    const uint32_t pre_seed = kpi_IOSurface_getUnlockSeed(surf);
    const uint32_t new_seed = kpi_IOSurfaceDeviceCache_setCurrent(cache);
    update_synced_seed_across_planes(surf, req.plane, pre_seed, new_seed);

    /* Release our temporary ref so cache orphans onto IOSurface (no retain cycle!). */
    kpi_IOSurfaceDeviceCache_release(cache);
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(surf));

    if (out_new_seed) *out_new_seed = new_seed;
    if (out_gen)      *out_gen      = gen;
    return kIOReturnSuccess;
}

void get_stats(struct kmtl_pageoff_stats *out) noexcept {
    if (!out)
        return;
    mem_zero(out, sizeof(*out));
    if (!is_enabled() || !g_mgr.lock)
        return;
    kpi_IOLockLock(g_mgr.lock);
    *out = g_mgr.table.snapshot_stats(true);
    kpi_IOLockUnlock(g_mgr.lock);
}

} // namespace kido_vma2::pageoff
