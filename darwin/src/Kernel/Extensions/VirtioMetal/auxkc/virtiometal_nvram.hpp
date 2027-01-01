/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#include <stddef.h>
#include <stdint.h>

namespace kido_vma2::nvram {

inline constexpr uint32_t kDefaultBankSize = 0x4000u;
inline constexpr uint32_t kMinBankSize     = 0x1000u;
inline constexpr uint32_t kMaxBankSize     = 0x100000u;

/* Persistent MMIO NVRAM window contract matching kido-vmm vma2/nvram.rs. */
inline constexpr uint32_t kMmioMagic       = 0x4b4e5652u; /* "KNVR" */
inline constexpr uint32_t kMmioVersion     = 1u;
inline constexpr uint32_t kMmioRegMagic    = 0x00u;
inline constexpr uint32_t kMmioRegVersion  = 0x04u;
inline constexpr uint32_t kMmioRegBankSize = 0x08u;
inline constexpr uint32_t kMmioRegStatus   = 0x0cu;
inline constexpr uint32_t kMmioRegCmd      = 0x10u;
inline constexpr uint32_t kMmioCmdFlush    = 1u;
inline constexpr uint32_t kMmioDataOffset  = 0x10000u;
inline constexpr uint64_t kMmioMinSpan     = 0x20000ULL;

constexpr bool in_bank(uint64_t offset, uint64_t length, uint64_t size) noexcept {
    return length != 0ULL && offset < size && length <= size - offset;
}

/*
 * Copy incoming NVRAM bytes into `bank` and mirror only modified bytes to the
 * host MMIO data window (coalescing 32-bit aligned words to minimize MMIO exits).
 * Returns the number of modified bytes written to `mmio_data`.
 */
inline size_t mirror_diff_to_mmio(uint8_t *bank, volatile uint8_t *mmio_data,
                                  uint64_t offset, const uint8_t *src,
                                  uint64_t length) noexcept {
    size_t changed = 0u;
    uint64_t i = 0u;
    while (i < length) {
        const uint64_t pos = offset + i;
        if (mmio_data && ((pos & 3ULL) == 0ULL) && (length - i) >= 4ULL) {
            const uint32_t old_w =
                static_cast<uint32_t>(bank[pos]) |
                (static_cast<uint32_t>(bank[pos + 1u]) << 8) |
                (static_cast<uint32_t>(bank[pos + 2u]) << 16) |
                (static_cast<uint32_t>(bank[pos + 3u]) << 24);
            const uint32_t new_w =
                static_cast<uint32_t>(src[i]) |
                (static_cast<uint32_t>(src[i + 1u]) << 8) |
                (static_cast<uint32_t>(src[i + 2u]) << 16) |
                (static_cast<uint32_t>(src[i + 3u]) << 24);
            if (old_w != new_w) {
                bank[pos]      = src[i];
                bank[pos + 1u] = src[i + 1u];
                bank[pos + 2u] = src[i + 2u];
                bank[pos + 3u] = src[i + 3u];
                auto *dst32 = reinterpret_cast<volatile uint32_t *>(mmio_data + pos);
                *dst32 = new_w;
                changed += 4u;
            }
            i += 4u;
            continue;
        }
        if (bank[pos] != src[i]) {
            bank[pos] = src[i];
            if (mmio_data)
                mmio_data[pos] = src[i];
            ++changed;
        }
        ++i;
    }
    return changed;
}

inline uint8_t chrp_header_checksum(const uint8_t hdr[16]) noexcept {
    uint32_t sum = hdr[0];
    for (uint32_t i = 2u; i < 16u; ++i)
        sum += hdr[i];
    while (sum > 0xffu)
        sum = (sum & 0xffu) + (sum >> 8);
    return static_cast<uint8_t>(sum);
}

inline void write_chrp_header(uint8_t *dst, uint8_t sig, uint32_t length_bytes,
                              const char *name) noexcept {
    for (uint32_t i = 0u; i < 16u; ++i)
        dst[i] = 0u;
    const uint16_t blocks = static_cast<uint16_t>(length_bytes / 16u);
    dst[0] = sig;
    dst[2] = static_cast<uint8_t>(blocks & 0xffu);
    dst[3] = static_cast<uint8_t>(blocks >> 8);
    for (uint32_t i = 0u; i < 12u && name[i] != '\0'; ++i)
        dst[4u + i] = static_cast<uint8_t>(name[i]);
    dst[1] = chrp_header_checksum(dst);
}

inline uint32_t adler32_bytes(const uint8_t *buf, uint32_t len) noexcept {
    uint32_t lo = 1u;
    uint32_t hi = 0u;
    for (uint32_t i = 0u; i < len; ++i) {
        lo = (lo + buf[i]) % 65521u;
        hi = (hi + lo) % 65521u;
    }
    return (hi << 16) | lo;
}

/*
 * Format a valid empty Apple CHRP-v2 NVRAM bank matching XNU IONVRAMCHRPHandler:
 *   0x0000..0x0020 : CHRP header (0x5a, "2nvram") + adler32(buf[20:]) + generation
 *   0x0020..common_end : "2common" partition
 *   common_end..size   : "2system" partition
 */
inline bool build_chrp_v2_bank(uint8_t *buf, uint32_t size, uint32_t generation = 1u) noexcept {
    if (!buf || size < kMinBankSize || size > kMaxBankSize || (size & 0x1fu) != 0u)
        return false;
    const uint32_t common_end = size / 2u;
    if (common_end <= 0x20u || (common_end & 0xfu) != 0u)
        return false;

    for (uint32_t i = 0u; i < size; ++i)
        buf[i] = 0u;

    write_chrp_header(buf, 0x5au, 0x20u, "2nvram");
    buf[20] = static_cast<uint8_t>(generation & 0xffu);
    buf[21] = static_cast<uint8_t>((generation >> 8) & 0xffu);
    buf[22] = static_cast<uint8_t>((generation >> 16) & 0xffu);
    buf[23] = static_cast<uint8_t>((generation >> 24) & 0xffu);

    write_chrp_header(buf + 0x20u, 0x70u, common_end - 0x20u, "2common");
    write_chrp_header(buf + common_end, 0x70u, size - common_end, "2system");

    const uint32_t crc = adler32_bytes(buf + 20u, size - 20u);
    buf[16] = static_cast<uint8_t>(crc & 0xffu);
    buf[17] = static_cast<uint8_t>((crc >> 8) & 0xffu);
    buf[18] = static_cast<uint8_t>((crc >> 16) & 0xffu);
    buf[19] = static_cast<uint8_t>((crc >> 24) & 0xffu);
    return true;
}

#if !defined(KIDO_VMA2_HOST_TEST)
/* Register an in-memory IONVRAMController if none exists in IORegistry yet. */
bool register_controller_if_missing() noexcept;
#endif

} // namespace kido_vma2::nvram
