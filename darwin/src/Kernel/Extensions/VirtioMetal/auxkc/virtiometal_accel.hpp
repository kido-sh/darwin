/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#include <stdint.h>
#include "../kmtl_proto.h"

#ifndef KIDO_VMA2_HOST_TEST
#include "kido_auxkc_kpi.hpp"
#endif

namespace kido_vma2::accel {

inline constexpr uint32_t kCompletionMemoryType   = 0xffffffffu;
inline constexpr int32_t  kClientMemoryUnsupported = static_cast<int32_t>(0xe00002c7U);
inline constexpr uint64_t kMaxGuestPinnedBytesPerClient = 4ULL << 30; /* 4 GiB per client */

/* Guest-pinned DMA descriptor safety predicates (shared by auxkc + host unit tests). */
inline constexpr bool guest_pin_destroy_confirmed(int32_t rpc_ret, int32_t proto_status) noexcept {
    return rpc_ret == 0 && proto_status == KMTL_OK;
}

inline constexpr bool guest_pin_create_needs_quarantine(int32_t rpc_ret, bool submitted) noexcept {
    return rpc_ret != 0 && submitted;
}

inline constexpr bool guest_pin_create_needs_rollback(uint64_t resp_handle) noexcept {
    return resp_handle != 0ULL;
}

inline constexpr bool guest_pin_quota_allows(uint64_t cur_pinned, uint64_t req_bytes) noexcept {
    return req_bytes <= kMaxGuestPinnedBytesPerClient &&
           cur_pinned <= kMaxGuestPinnedBytesPerClient - req_bytes;
}

struct GuestPagesSpan {
    uint64_t aligned_addr;
    uint64_t aligned_len;
    uint32_t page_offset;
};

/* Compute outward page-aligned span [aligned_addr, aligned_addr + aligned_len) for user VA. */
inline bool compute_guest_pages_span(uint64_t user_addr, uint64_t length,
                                     uint64_t page_size, GuestPagesSpan *out) noexcept {
    if (!out || user_addr == 0ULL || length == 0ULL ||
        page_size < 4096ULL || (page_size & (page_size - 1ULL)) != 0ULL)
        return false;
    if (user_addr > UINT64_MAX - length)
        return false;
    const uint64_t page_mask = page_size - 1ULL;
    const uint64_t aligned_addr = user_addr & ~page_mask;
    const uint64_t raw_end = user_addr + length;
    if (raw_end > UINT64_MAX - page_mask)
        return false;
    const uint64_t aligned_end = (raw_end + page_mask) & ~page_mask;
    if (aligned_end <= aligned_addr)
        return false;
    out->aligned_addr = aligned_addr;
    out->aligned_len  = aligned_end - aligned_addr;
    out->page_offset  = static_cast<uint32_t>(user_addr - aligned_addr);
    return true;
}

/* Append or coalesce a page-aligned physical segment into extents[]. */
inline bool append_or_coalesce_gpa_extent(struct kmtl_gpa_extent *extents,
                                          uint32_t *count, uint32_t max_count,
                                          uint64_t gpa, uint64_t len,
                                          uint64_t page_size) noexcept {
    if (!extents || !count || max_count == 0u ||
        gpa == 0ULL || len == 0ULL ||
        page_size < 4096ULL || (page_size & (page_size - 1ULL)) != 0ULL)
        return false;
    const uint64_t page_mask = page_size - 1ULL;
    if ((gpa & page_mask) != 0ULL || (len & page_mask) != 0ULL)
        return false;
    if (gpa > UINT64_MAX - len)
        return false;
    const uint32_t n = *count;
    if (n > 0u) {
        struct kmtl_gpa_extent &prev = extents[n - 1u];
        if (prev.gpa <= UINT64_MAX - prev.len &&
            prev.gpa + prev.len == gpa &&
            prev.len <= UINT64_MAX - len) {
            prev.len += len;
            return true;
        }
    }
    if (n >= max_count)
        return false;
    extents[n].gpa = gpa;
    extents[n].len = len;
    *count = n + 1u;
    return true;
}

/* Canonicalize sandbox message-filter selector aliases onto base user-client selectors. */
inline constexpr uint32_t normalize_uc_selector(uint32_t selector) noexcept {
    switch (selector) {
    case KMTL_UC_SELECTOR_MAP_BUFFER_FILTERED:    return KMTL_UC_SELECTOR_MAP_BUFFER;
    case KMTL_UC_SELECTOR_OPEN_SLOT_FILTERED:     return KMTL_UC_SELECTOR_OPEN_SLOT;
    case KMTL_UC_SELECTOR_WAIT_TOPOLOGY_FILTERED: return KMTL_UC_SELECTOR_WAIT_TOPOLOGY;
    default:                                      return selector;
    }
}

/* Untracked IOConnectMapMemory mappings can outlive DESTROY_BUFFER; reject all types. */
template <typename MemDescPtr>
inline int32_t reject_client_memory_for_type(uint32_t, MemDescPtr *memory) noexcept {
    if (memory)
        *memory = nullptr;
    return kClientMemoryUnsupported;
}

#ifndef KIDO_VMA2_HOST_TEST
static_assert(kClientMemoryUnsupported == kIOReturnUnsupported);
bool register_accelerator() noexcept;
IOService *service() noexcept;
#endif

} // namespace kido_vma2::accel
