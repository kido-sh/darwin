/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#include <stddef.h>
#include <stdint.h>

#include "../kmtl_proto.h"

#ifndef KIDO_VMA2_HOST_TEST
#include "kido_auxkc_kpi.hpp"
#endif

namespace kido_vma2::pageoff {

inline constexpr uint32_t kMaxEntries        = 512u;
inline constexpr uint32_t kMaxPinnedHandles  = 512u;
inline constexpr uint32_t kMaxPlanes         = 4u;
inline constexpr uint32_t kChunkMaxBytes     = 2u * 1024u * 1024u;
inline constexpr uint32_t kRpcTimeoutMs      = 30000u;
inline constexpr uint32_t kGpuId             = 1u;

/* IOSurfaceDeviceCache controlFunc operation codes (Apple IOSurface.kext ABI). */
inline constexpr uint32_t kDevCacheOpPageOff      = 0u;
inline constexpr uint32_t kDevCacheOpWait         = 2u;
inline constexpr uint32_t kDevCacheOpAccelRelease = 3u;
inline constexpr uint32_t kDevCacheOpFree         = 4u;
inline constexpr uint32_t kDevCacheOpPurge        = 5u;

struct PlaneState {
    bool     dirty             = false;
    uint64_t tok_lo            = 0ULL;
    uint64_t tok_hi            = 0ULL;
    uint64_t host_tex_handle   = 0ULL;
    uint32_t width             = 0u;
    uint32_t height            = 0u;
    uint32_t bytes_per_row     = 0u;
    uint32_t bytes_per_element = 0u;
    uint32_t pixel_format      = 0u;
};

struct Entry {
    bool       in_use           = false;
    bool       paging_off       = false;
    bool       dying            = false;
    uint32_t   surface_id       = 0u;
    uint64_t   cache_key        = 0ULL;
    uint64_t   surface_ptr      = 0ULL; /* non-owning pointer; lifetime guarded by IOSurfaceDeviceCache */
    uint64_t   gen              = 0ULL;
    uint32_t   dirty_plane_mask = 0u;
    int32_t    lru_prev         = -1;
    int32_t    lru_next         = -1;
    PlaneState planes[kMaxPlanes]{};
};

struct HandleDestroyList {
    uint64_t handles[kMaxPlanes]{};
    uint32_t count = 0u;

    void push(uint64_t h) noexcept {
        if (h != 0ULL && count < kMaxPlanes)
            handles[count++] = h;
    }
};

struct Snapshot {
    bool       found            = false;
    bool       busy             = false;
    bool       has_dirty        = false;
    uint32_t   slot_idx         = 0u;
    uint32_t   surface_id       = 0u;
    uint64_t   cache_key        = 0ULL;
    uint64_t   surface_ptr      = 0ULL;
    uint64_t   gen              = 0ULL;
    uint32_t   dirty_plane_mask = 0u;
    PlaneState planes[kMaxPlanes]{};
};

struct StripPlan {
    uint32_t max_rows        = 0u;
    uint64_t tight_row       = 0ULL;
    uint64_t max_chunk_bytes = 0ULL;
};

inline bool compute_strip_plan(uint32_t width, uint32_t height, uint32_t surf_bpr,
                               uint32_t bpe, uint64_t plane_off, uint64_t md_len,
                               uint32_t max_chunk_cap, StripPlan *out) noexcept {
    if (!out || width == 0u || height == 0u || surf_bpr == 0u || bpe == 0u || bpe > 16u)
        return false;
    const uint64_t tight_row = static_cast<uint64_t>(width) * static_cast<uint64_t>(bpe);
    if (tight_row == 0ULL || tight_row > surf_bpr)
        return false;
    const uint64_t prior = (height > 1u)
        ? (static_cast<uint64_t>(height - 1u) * static_cast<uint64_t>(surf_bpr))
        : 0ULL;
    if (prior > UINT64_MAX - tight_row)
        return false;
    const uint64_t needed = prior + tight_row;
    if (plane_off > md_len || needed > md_len - plane_off)
        return false;

    const uint64_t eff_cap = (max_chunk_cap > 0u && max_chunk_cap < KMTL_MAX_OUT_PAYLOAD)
        ? static_cast<uint64_t>(max_chunk_cap)
        : static_cast<uint64_t>(KMTL_MAX_OUT_PAYLOAD);
    if (tight_row > eff_cap)
        return false;
    uint64_t max_rows = eff_cap / tight_row;
    if (max_rows == 0ULL)
        return false;
    if (max_rows > height)
        max_rows = height;
    out->max_rows        = static_cast<uint32_t>(max_rows);
    out->tight_row       = tight_row;
    out->max_chunk_bytes = tight_row * max_rows;
    return true;
}

/*
 * Scoped wire+map guard for an IOSurface backing IOMemoryDescriptor.
 * Ensures prepare() runs before map()/readBytes()/writeBytes() so XNU never panics
 * on an unwired IOGeneralMemoryDescriptor, and guarantees map release happens
 * strictly before complete() on every exit path.
 */
template <typename MdT, typename MapT, typename PrepareFn, typename CompleteFn,
          typename MapFn, typename MapVaFn, typename MapLenFn, typename ReleaseMapFn>
struct PreparedMemoryGuard {
    MdT         *md          = nullptr;
    MapT        *map         = nullptr;
    uint8_t     *mapped_base = nullptr;
    bool         prepared    = false;
    int32_t      prepare_rc  = 0;
    CompleteFn   complete_fn;
    ReleaseMapFn release_map_fn;

    PreparedMemoryGuard(MdT *in_md, uint64_t required_len,
                        PrepareFn prepare_fn, CompleteFn in_complete_fn,
                        MapFn map_fn, MapVaFn map_va_fn, MapLenFn map_len_fn,
                        ReleaseMapFn in_release_map_fn) noexcept
        : md(in_md), complete_fn(in_complete_fn), release_map_fn(in_release_map_fn) {
        if (!md || required_len == 0ULL) {
            prepare_rc = -1;
            return;
        }
        prepare_rc = prepare_fn(md);
        if (prepare_rc != 0)
            return;
        prepared = true;

        map = map_fn(md);
        if (map) {
            const uint64_t va  = map_va_fn(map);
            const uint64_t len = map_len_fn(map);
            if (va != 0ULL && len >= required_len)
                mapped_base = reinterpret_cast<uint8_t *>(static_cast<uintptr_t>(va));
        }
    }

    PreparedMemoryGuard(const PreparedMemoryGuard &) = delete;
    PreparedMemoryGuard &operator=(const PreparedMemoryGuard &) = delete;

    void teardown() noexcept {
        if (map) {
            release_map_fn(map);
            map = nullptr;
            mapped_base = nullptr;
        }
        if (prepared) {
            (void)complete_fn(md);
            prepared = false;
        }
    }

    ~PreparedMemoryGuard() noexcept { teardown(); }
};

template <typename MdT, typename MapT, typename PrepareFn, typename CompleteFn,
          typename MapFn, typename MapVaFn, typename MapLenFn, typename ReleaseMapFn>
inline PreparedMemoryGuard<MdT, MapT, PrepareFn, CompleteFn, MapFn, MapVaFn, MapLenFn, ReleaseMapFn>
make_prepared_memory_guard(MdT *md, uint64_t required_len,
                           PrepareFn prepare_fn, CompleteFn complete_fn,
                           MapFn map_fn, MapVaFn map_va_fn, MapLenFn map_len_fn,
                           ReleaseMapFn release_map_fn) noexcept {
    return PreparedMemoryGuard<MdT, MapT, PrepareFn, CompleteFn, MapFn, MapVaFn, MapLenFn, ReleaseMapFn>(
        md, required_len, prepare_fn, complete_fn, map_fn, map_va_fn, map_len_fn, release_map_fn);
}

/*
 * Bounded LRU registry for dirty IOSurfaceDeviceCache entries.
 * Pure state machine with zero external calls so it runs identically inside the
 * freestanding kernel driver (under a short IOLock) and host ASan+UBSan tests.
 */
struct Table {
    Entry   *entries            = nullptr;
    uint32_t max_entries        = 0u;
    uint32_t max_pinned_handles = 0u;
    uint32_t active_entries     = 0u;
    uint32_t active_dirty       = 0u;
    uint32_t pinned_handles     = 0u;
    int32_t  lru_head           = -1;
    int32_t  lru_tail           = -1;

    uint64_t registrations      = 0ULL;
    uint64_t pageoff_hits       = 0ULL;
    uint64_t pageoff_bytes      = 0ULL;
    uint64_t pageoff_errors     = 0ULL;
    uint64_t orphan_drops       = 0ULL;
    uint64_t lru_evictions      = 0ULL;

    void init(Entry *storage, uint32_t cap, uint32_t max_handles) noexcept {
        entries            = storage;
        max_entries        = storage ? cap : 0u;
        max_pinned_handles = max_handles;
        active_entries     = 0u;
        active_dirty       = 0u;
        pinned_handles     = 0u;
        lru_head           = -1;
        lru_tail           = -1;
        registrations      = 0ULL;
        pageoff_hits       = 0ULL;
        pageoff_bytes      = 0ULL;
        pageoff_errors     = 0ULL;
        orphan_drops       = 0ULL;
        lru_evictions      = 0ULL;
        for (uint32_t i = 0u; i < max_entries; ++i)
            entries[i] = {};
    }

    int32_t find_by_cache(uint64_t cache_key) const noexcept {
        if (!entries || cache_key == 0ULL)
            return -1;
        for (uint32_t i = 0u; i < max_entries; ++i) {
            if (entries[i].in_use && entries[i].cache_key == cache_key)
                return static_cast<int32_t>(i);
        }
        return -1;
    }

    void lru_unlink(int32_t idx) noexcept {
        Entry &e = entries[idx];
        if (e.lru_prev >= 0)
            entries[e.lru_prev].lru_next = e.lru_next;
        else if (lru_head == idx)
            lru_head = e.lru_next;

        if (e.lru_next >= 0)
            entries[e.lru_next].lru_prev = e.lru_prev;
        else if (lru_tail == idx)
            lru_tail = e.lru_prev;

        e.lru_prev = -1;
        e.lru_next = -1;
    }

    void lru_push_front(int32_t idx) noexcept {
        Entry &e = entries[idx];
        e.lru_prev = -1;
        e.lru_next = lru_head;
        if (lru_head >= 0)
            entries[lru_head].lru_prev = idx;
        else
            lru_tail = idx;
        lru_head = idx;
    }

    void lru_touch(int32_t idx) noexcept {
        if (lru_head == idx)
            return;
        lru_unlink(idx);
        lru_push_front(idx);
    }

    bool has_cached_handle(uint64_t cache_key, uint32_t plane,
                           uint64_t tok_lo, uint64_t tok_hi) const noexcept {
        if (plane >= kMaxPlanes)
            return false;
        const int32_t idx = find_by_cache(cache_key);
        if (idx < 0)
            return false;
        const PlaneState &ps = entries[idx].planes[plane];
        return ps.host_tex_handle != 0ULL && ps.tok_lo == tok_lo && ps.tok_hi == tok_hi;
    }

    /* Reclaim the oldest clean (non-dirty, non-paging-off, non-dying) entry in O(n) worst / O(1) typical. */
    bool reclaim_one_clean_entry() noexcept {
        for (int32_t cur = lru_tail; cur >= 0; ) {
            const int32_t prev = entries[cur].lru_prev;
            if (entries[cur].in_use &&
                !entries[cur].paging_off &&
                !entries[cur].dying &&
                entries[cur].dirty_plane_mask == 0u) {
                bool has_handle = false;
                for (uint32_t p = 0u; p < kMaxPlanes; ++p) {
                    if (entries[cur].planes[p].host_tex_handle != 0ULL) {
                        has_handle = true;
                        break;
                    }
                }
                if (!has_handle) {
                    lru_unlink(cur);
                    entries[cur] = {};
                    if (active_entries > 0u)
                        --active_entries;
                    return true;
                }
            }
            cur = prev;
        }
        return false;
    }

    bool needs_lru_eviction(uint64_t cache_key, uint32_t plane,
                            uint64_t tok_lo, uint64_t tok_hi) noexcept {
        if (!entries || max_entries == 0u || plane >= kMaxPlanes)
            return false;
        const int32_t idx = find_by_cache(cache_key);
        const bool need_slot = (idx < 0);
        const bool need_handle =
            (idx < 0) ||
            (entries[idx].planes[plane].host_tex_handle == 0ULL) ||
            (entries[idx].planes[plane].tok_lo != tok_lo) ||
            (entries[idx].planes[plane].tok_hi != tok_hi);

        if (need_slot && active_entries >= max_entries) {
            if (!reclaim_one_clean_entry())
                return true;
        }
        if (need_handle && pinned_handles >= max_pinned_handles)
            return true;
        return false;
    }

    /* Pick oldest dirty entry (excluding `skip_cache_key` and entries after `after_slot`) for eviction. */
    bool find_lru_dirty_victim(uint64_t skip_cache_key, int32_t start_from,
                               uint32_t *out_slot, uint64_t *out_surface_ptr,
                               int32_t *out_next_cursor) const noexcept {
        int32_t cur = (start_from >= 0) ? start_from : lru_tail;
        while (cur >= 0) {
            const Entry &e = entries[cur];
            const int32_t prev = e.lru_prev;
            if (e.in_use && !e.paging_off && !e.dying &&
                e.dirty_plane_mask != 0u && e.cache_key != skip_cache_key) {
                if (out_slot)        *out_slot        = static_cast<uint32_t>(cur);
                if (out_surface_ptr) *out_surface_ptr = e.surface_ptr;
                if (out_next_cursor) *out_next_cursor = prev;
                return true;
            }
            cur = prev;
        }
        if (out_next_cursor)
            *out_next_cursor = -1;
        return false;
    }

    bool begin_pageoff_slot(uint32_t slot_idx, Snapshot *out) noexcept {
        if (!out)
            return false;
        *out = {};
        if (!entries || slot_idx >= max_entries || !entries[slot_idx].in_use)
            return false;
        Entry &e = entries[slot_idx];
        out->found    = true;
        out->slot_idx = slot_idx;
        if (e.paging_off) {
            out->busy = true;
            return true;
        }
        if (e.dirty_plane_mask == 0u) {
            out->has_dirty = false;
            return true;
        }
        e.paging_off          = true;
        out->has_dirty        = true;
        out->surface_id       = e.surface_id;
        out->cache_key        = e.cache_key;
        out->surface_ptr      = e.surface_ptr;
        out->gen              = e.gen;
        out->dirty_plane_mask = e.dirty_plane_mask;
        for (uint32_t p = 0u; p < kMaxPlanes; ++p)
            out->planes[p] = e.planes[p];
        return true;
    }

    bool begin_pageoff(uint64_t cache_key, Snapshot *out) noexcept {
        if (!out)
            return false;
        *out = {};
        const int32_t idx = find_by_cache(cache_key);
        if (idx < 0)
            return false;
        return begin_pageoff_slot(static_cast<uint32_t>(idx), out);
    }

    /*
     * Record a GPU write to (cache_key, plane).
     * Never destroys an in-flight handle while paging_off is active: sets
     * *out_wait_paging_off=true if a token replacement collides with an active pageOff.
     */
    bool mark_dirty(uint64_t cache_key, uint64_t surface_ptr, uint32_t surface_id,
                    uint32_t plane, uint64_t tok_lo, uint64_t tok_hi,
                    uint64_t new_host_handle, uint32_t width, uint32_t height,
                    uint32_t bpr, uint32_t bpe, uint32_t pixel_format,
                    uint64_t *out_gen, HandleDestroyList *out_destroy,
                    bool *out_wait_paging_off, uint32_t *out_wait_slot) noexcept {
        if (out_gen)             *out_gen             = 0ULL;
        if (out_wait_paging_off) *out_wait_paging_off = false;
        if (out_wait_slot)       *out_wait_slot       = 0u;
        if (!entries || cache_key == 0ULL || plane >= kMaxPlanes)
            return false;

        int32_t idx = find_by_cache(cache_key);
        if (idx < 0) {
            if (active_entries >= max_entries && !reclaim_one_clean_entry())
                return false;
            for (uint32_t i = 0u; i < max_entries; ++i) {
                if (!entries[i].in_use) {
                    idx = static_cast<int32_t>(i);
                    break;
                }
            }
            if (idx < 0)
                return false;
            entries[idx]             = {};
            entries[idx].in_use      = true;
            entries[idx].cache_key   = cache_key;
            entries[idx].surface_ptr = surface_ptr;
            entries[idx].surface_id  = surface_id;
            lru_push_front(idx);
            ++active_entries;
        }

        Entry &e = entries[idx];
        PlaneState &ps = e.planes[plane];
        const bool same_tok =
            (ps.host_tex_handle != 0ULL && ps.tok_lo == tok_lo && ps.tok_hi == tok_hi);

        if (e.paging_off && ps.host_tex_handle != 0ULL && !same_tok) {
            if (out_wait_paging_off) *out_wait_paging_off = true;
            if (out_wait_slot)       *out_wait_slot       = static_cast<uint32_t>(idx);
            return false;
        }

        if (same_tok) {
            /* Keep existing pinned handle; caller destroys redundant speculative import. */
            if (new_host_handle != 0ULL && out_destroy)
                out_destroy->push(new_host_handle);
        } else {
            if (new_host_handle == 0ULL)
                return false;
            if (ps.host_tex_handle != 0ULL) {
                if (out_destroy)
                    out_destroy->push(ps.host_tex_handle);
                ps.host_tex_handle = 0ULL;
                if (pinned_handles > 0u)
                    --pinned_handles;
            }
            ps.tok_lo          = tok_lo;
            ps.tok_hi          = tok_hi;
            ps.host_tex_handle = new_host_handle;
            ++pinned_handles;
        }

        const bool was_dirty_entry = (e.dirty_plane_mask != 0u);
        ps.dirty             = true;
        ps.width             = width;
        ps.height            = height;
        ps.bytes_per_row     = bpr;
        ps.bytes_per_element = bpe;
        ps.pixel_format      = pixel_format;
        e.surface_ptr        = surface_ptr;
        e.surface_id         = surface_id;
        e.dirty_plane_mask  |= (1u << plane);
        ++e.gen;
        if (!was_dirty_entry)
            ++active_dirty;
        ++registrations;
        lru_touch(idx);

        if (out_gen)
            *out_gen = e.gen;
        return true;
    }

    void finish_pageoff(uint32_t slot_idx, uint64_t snap_gen, uint32_t completed_plane_mask,
                        bool all_succeeded, uint64_t bytes_copied, bool is_lru_eviction,
                        HandleDestroyList *out_destroy) noexcept {
        if (!entries || slot_idx >= max_entries || !entries[slot_idx].in_use)
            return;
        Entry &e = entries[slot_idx];
        e.paging_off = false;

        if (!all_succeeded) {
            ++pageoff_errors;
            return;
        }

        if (is_lru_eviction)
            ++lru_evictions;
        else
            ++pageoff_hits;
        pageoff_bytes += bytes_copied;

        /* Only clear dirty bits and release pinned handles if no newer GPU write arrived. */
        if (e.gen != snap_gen)
            return;

        const bool was_dirty = (e.dirty_plane_mask != 0u);
        for (uint32_t p = 0u; p < kMaxPlanes; ++p) {
            if ((completed_plane_mask & (1u << p)) == 0u)
                continue;
            PlaneState &ps = e.planes[p];
            ps.dirty = false;
            if (ps.host_tex_handle != 0ULL) {
                if (out_destroy)
                    out_destroy->push(ps.host_tex_handle);
                ps.host_tex_handle = 0ULL;
                ps.tok_lo          = 0ULL;
                ps.tok_hi          = 0ULL;
                if (pinned_handles > 0u)
                    --pinned_handles;
            }
        }
        e.dirty_plane_mask &= ~completed_plane_mask;
        if (was_dirty && e.dirty_plane_mask == 0u && active_dirty > 0u)
            --active_dirty;
    }

    bool remove_on_free(uint64_t cache_key, bool *out_wait_paging_off,
                        uint32_t *out_wait_slot, HandleDestroyList *out_destroy) noexcept {
        if (out_wait_paging_off) *out_wait_paging_off = false;
        if (out_wait_slot)       *out_wait_slot       = 0u;
        const int32_t idx = find_by_cache(cache_key);
        if (idx < 0)
            return false;
        Entry &e = entries[idx];
        if (e.paging_off) {
            e.dying = true;
            if (out_wait_paging_off) *out_wait_paging_off = true;
            if (out_wait_slot)       *out_wait_slot       = static_cast<uint32_t>(idx);
            return true;
        }
        if (e.dirty_plane_mask != 0u) {
            ++orphan_drops;
            if (active_dirty > 0u)
                --active_dirty;
        }
        for (uint32_t p = 0u; p < kMaxPlanes; ++p) {
            if (e.planes[p].host_tex_handle != 0ULL) {
                if (out_destroy)
                    out_destroy->push(e.planes[p].host_tex_handle);
                e.planes[p].host_tex_handle = 0ULL;
                if (pinned_handles > 0u)
                    --pinned_handles;
            }
        }
        lru_unlink(idx);
        entries[idx] = {};
        if (active_entries > 0u)
            --active_entries;
        return true;
    }

    struct kmtl_pageoff_stats snapshot_stats(bool enabled) const noexcept {
        struct kmtl_pageoff_stats st{};
        st.enabled        = enabled ? 1u : 0u;
        st.active_dirty   = active_dirty;
        st.active_entries = active_entries;
        st.max_entries    = max_entries;
        st.registrations  = registrations;
        st.pageoff_hits   = pageoff_hits;
        st.pageoff_bytes  = pageoff_bytes;
        st.pageoff_errors = pageoff_errors;
        st.orphan_drops   = orphan_drops;
        st.lru_evictions  = lru_evictions;
        return st;
    }
};

#ifndef KIDO_VMA2_HOST_TEST

bool init(IOService *accel_service) noexcept;
bool is_enabled() noexcept;

IOReturn mark_surface_dirty(task_t client_task,
                            const struct kmtl_iosurface_dirty_req &req,
                            uint32_t *out_new_seed,
                            uint64_t *out_gen) noexcept;

void get_stats(struct kmtl_pageoff_stats *out) noexcept;

#endif // KIDO_VMA2_HOST_TEST

} // namespace kido_vma2::pageoff
