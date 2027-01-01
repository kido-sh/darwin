/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#include <stddef.h>
#include <stdint.h>

#if !defined(KIDO_VMA2_HOST_TEST)
#include "kido_auxkc_kpi.hpp"
#endif

namespace kido_vma2::mfb {

inline constexpr uint32_t kTimingIdBase         = 1000u;
inline constexpr uint32_t kColorIdSdr           = 100u;
inline constexpr uint32_t kRefreshMhz60         = 60000u;
inline constexpr uint32_t kRefreshMhz120        = 120000u;
inline constexpr uint32_t kImportCacheSize      = 8u;
inline constexpr uint32_t kNotifyTypes          = 12u;
inline constexpr uint32_t kNotifyHotPlug        = 0u;
inline constexpr uint32_t kNotifyVSync          = 5u;
inline constexpr uint32_t kMaxNotifyClients     = 16u;
inline constexpr uint32_t kDefaultDpi           = 96u;
inline constexpr uint32_t kRetinaMinDpi         = 192u;
inline constexpr uint32_t kDisplayScale1x       = 120u;
inline constexpr uint32_t kDisplayScale2x       = 240u;

inline constexpr uint32_t kKidoDisplayInfoMagic     = 0x5053444bu; /* "KDSP" LE */
inline constexpr uint16_t kKidoDisplayInfoVersionV1 = 1u;
inline constexpr uint16_t kKidoDisplayInfoVersionV2 = 2u;
inline constexpr uint32_t kKidoDisplayInfoV1Len     = 88u;
inline constexpr uint32_t kKidoDisplayInfoV2Len     = 108u;

enum KidoDisplayTransport : uint32_t {
    kDisplayTransportAuto        = 0u,
    kDisplayTransportHDMI        = 1u,
    kDisplayTransportDisplayPort = 2u,
    kDisplayTransportInternal    = 3u,
};

struct KidoDisplayInfoWire {
    /* v1 prefix (88 bytes) */
    uint32_t magic;
    uint16_t version;
    uint16_t legacy_mfg_id;
    uint16_t product_id;
    uint16_t width_cm;
    uint16_t height_cm;
    uint16_t year;
    uint16_t week;
    uint16_t reserved;
    char     mfg_id[4];
    char     product_name[64];
    /* v2 extension (20 bytes, valid when version >= 2) */
    uint32_t preferred_w;
    uint32_t preferred_h;
    uint32_t preferred_refresh_mhz;
    uint32_t scale_120;
    uint32_t transport;
};
static_assert(sizeof(KidoDisplayInfoWire) == kKidoDisplayInfoV2Len);

inline bool decode_display_info_wire(const void *bytes, size_t len,
                                     KidoDisplayInfoWire *out) noexcept {
    if (!bytes || !out || len < kKidoDisplayInfoV1Len)
        return false;
    KidoDisplayInfoWire tmp{};
    const auto *src = static_cast<const uint8_t *>(bytes);
    auto *dst       = reinterpret_cast<uint8_t *>(&tmp);
    for (size_t i = 0u; i < kKidoDisplayInfoV1Len; ++i)
        dst[i] = src[i];
    tmp.mfg_id[3] = '\0';
    tmp.product_name[sizeof(tmp.product_name) - 1u] = '\0';
    if (tmp.magic != kKidoDisplayInfoMagic || tmp.product_name[0] == '\0')
        return false;
    if (tmp.version == kKidoDisplayInfoVersionV1) {
        tmp.preferred_w           = 0u;
        tmp.preferred_h           = 0u;
        tmp.preferred_refresh_mhz = 0u;
        tmp.scale_120             = 0u;
        tmp.transport             = kDisplayTransportAuto;
        *out = tmp;
        return true;
    }
    if (tmp.version >= kKidoDisplayInfoVersionV2) {
        if (len < kKidoDisplayInfoV2Len)
            return false;
        for (size_t i = kKidoDisplayInfoV1Len; i < kKidoDisplayInfoV2Len; ++i)
            dst[i] = src[i];
        *out = tmp;
        return true;
    }
    return false;
}

inline constexpr int32_t kNotifyRetSuccess      = 0;
inline constexpr int32_t kNotifyRetNoResources  = static_cast<int32_t>(0xe00002beu);
inline constexpr int32_t kNotifyRetBadArgument  = static_cast<int32_t>(0xe00002c2u);
inline constexpr int32_t kNotifyRetNotReady     = static_cast<int32_t>(0xe00002d8u);

inline constexpr uint32_t kMaxSwapLayers        = 4u;
inline constexpr uint32_t kGammaTableBytes      = 0xc0cu;
inline constexpr uint32_t kDefaultPixelFormat   = 80u; /* MTLPixelFormatBGRA8Unorm */
inline constexpr uint32_t kDefaultDrawables     = 3u;
inline constexpr uint32_t kVsyncPeriodMs        = 16u;
inline constexpr uint64_t kVsyncFrameNs         = 16666667ULL;
inline constexpr uint32_t kUploadChunkRows      = 256u;
inline constexpr uint32_t kIOUserNotifyCanDrop  = 1u;

/* Map macOS IOSurface FourCC pixel format (with bytesPerRow fallback) to MTLPixelFormat. */
inline uint32_t iosurface_fourcc_to_mtl_format(uint32_t fourcc, uint32_t width, uint32_t bpr) noexcept {
    switch (fourcc) {
    case 0x42475241u: /* 'BGRA' */
        return 80u;   /* MTLPixelFormatBGRA8Unorm */
    case 0x52474241u: /* 'RGBA' */
    case 0x41424752u: /* 'ABGR' */
        return 70u;   /* MTLPixelFormatRGBA8Unorm */
    case 0x4C313052u: /* 'L10R' */
        return 94u;   /* MTLPixelFormatBGR10A2Unorm */
    case 0x5231304Bu: /* 'R10K' */
    case 0x72323130u: /* 'r210' */
        return 90u;   /* MTLPixelFormatRGB10A2Unorm */
    case 0x52476841u: /* 'RGhA' */
        return 115u;  /* MTLPixelFormatRGBA16Float */
    case 0x77333072u: /* 'w30r' */
        return 552u;  /* MTLPixelFormatBGRA10_XR */
    case 0x26313072u: /* '&10r' */
        return 554u;  /* MTLPixelFormatBGR10_XR */
    default:
        break;
    }
    if (width > 0u && bpr >= width * 8u)
        return 115u;  /* MTLPixelFormatRGBA16Float */
    return kDefaultPixelFormat;
}

/*
 * Per-build IOMFBSwapRec wire layout auto-extracted from the target kernelcache.
 * Decoded identically in kernel swap_submit and host ASan/UBSan unit tests.
 */
struct MfbSwapAbi {
    uint32_t struct_size;
    uint32_t off_ticket;
    uint32_t off_surface_ids;
    uint32_t off_updates;
    uint32_t off_disabled;
};

struct DecodedSwapSubmit {
    uint32_t ticket;
    uint32_t updates;
    uint32_t disabled;
    uint32_t surface_ids[kMaxSwapLayers];
};

inline bool decode_swap_submit_struct(const void *in_buf, uint32_t in_size,
                                      const MfbSwapAbi &abi,
                                      DecodedSwapSubmit &out) noexcept {
    if (!in_buf || in_size != abi.struct_size)
        return false;
    if ((abi.off_ticket & 3u) != 0u || (abi.off_surface_ids & 3u) != 0u ||
        (abi.off_updates & 3u) != 0u || (abi.off_disabled & 3u) != 0u)
        return false;
    if (abi.off_ticket + 4u > in_size ||
        abi.off_surface_ids + kMaxSwapLayers * 4u > in_size ||
        abi.off_updates + 4u > in_size ||
        abi.off_disabled + 4u > in_size)
        return false;

    const auto *w = static_cast<const uint32_t *>(in_buf);
    out.ticket   = w[abi.off_ticket / 4u];
    out.updates  = w[abi.off_updates / 4u];
    out.disabled = w[abi.off_disabled / 4u];
    for (uint32_t i = 0u; i < kMaxSwapLayers; ++i)
        out.surface_ids[i] = w[(abi.off_surface_ids / 4u) + i];
    return true;
}

inline constexpr MfbSwapAbi kKnownSwapAbis[] = {
    {0x6e0u, 0x98u, 0x9cu, 0x14cu, 0x150u}, /* macOS 27.2.1 (26B131) */
    {0x830u, 0xd8u, 0xdcu, 0x18cu, 0x190u}, /* macOS 27.3.1 (26C91) */
};

inline bool decode_swap_submit_known(const void *in_buf, uint32_t in_size,
                                     DecodedSwapSubmit &out) noexcept {
    for (const auto &abi : kKnownSwapAbis) {
        if (decode_swap_submit_struct(in_buf, in_size, abi, out))
            return true;
    }
    return false;
}

inline constexpr uint32_t mfb_instance_size_for_class(uint32_t class_size) noexcept {
    return (class_size + 0x200u + 0x3ffu) & ~0x3ffu;
}

/* IOMobileFramebuffer externalMethod selectors */
enum {
    kSelSwapBegin            = 4u,
    kSelSwapSubmit           = 5u,
    kSelSwapWait             = 6u,
    kSelGetID                = 7u,
    kSelGetDisplaySize       = 8u,
    kSelRequestPowerChange   = 12u,
    kSelEnableStats          = 13u,
    kSelSetFlags             = 14u,
    kSelSetDebugFlags        = 15u,
    kSelSetGammaTable        = 17u,
    kSelIsMainDisplay        = 18u,
    kSelSwapSignal           = 20u,
    kSelSetDisplayDevice     = 22u,
    kSelSetDigitalOutMode    = 23u,
    kSelGetHDCPDownstream    = 24u,
    kSelGetDigitalOutState   = 25u,
    kSelGetGammaTable        = 27u,
    kSelGetDotPitch          = 28u,
    kSelGetDisplayArea       = 29u,
    kSelEnableDithering      = 30u,
    kSelSetUnderrunColor     = 31u,
    kSelEnablePowerSavings   = 33u,
    kSelGetExtMirrorCap      = 42u,
    kSelSetRenderingAngle    = 43u,
    kSelSetOverscanSafe      = 44u,
    kSelSurfaceReplaceable   = 49u,
    kSelSetBrightnessCorr    = 50u,
    kSelSetColorRemapMode    = 51u,
    kSelSwapCancel           = 52u,
    kSelSetCanvasSize        = 53u,
    kSelSetMatrix            = 55u,
    kSelGetColorRemapMode    = 57u,
    kSelSPLCSetBrightness    = 66u,
    kSelSPLCGetBrightness    = 67u,
    kSelSetParameter         = 68u,
    kSelSwapSetColorMatrix   = 69u,
    kSelSetNotify            = 72u,
    kSelSetTagMask           = 73u,
    kSelSupportedFrameInfo   = 74u,
    kSelGetCurAbsTime        = 77u,
    kSelSetBlock             = 78u,
    kSelGetBlock             = 79u,
    kSelGetLinkQuality       = 80u,
    kSelSwapCancelAll        = 81u,
    kSelGetProtectionOptions = 82u,
    kSelDisplayedFbSurface   = 83u,
    kSelSetContrast          = 84u,
    kSelAnnounceNextSwapPTS  = 87u,
    kSelMapDisplayType       = 88u,
    kSelSetClamshellState    = 89u,
    kSelGetDotPitchFloat     = 90u,
    kSelSwapGetCurrent       = 91u,
    kSelSwapCancelAllGetCur  = 92u,
    kBlockDigitalOutMode     = 0x41u,
    kBrightnessUnity         = 0x10000u,
};

struct DisplayMode {
    uint32_t timing_id;
    uint32_t width;
    uint32_t height;
    uint32_t refresh_mhz;
    uint32_t h_total;
    uint32_t h_fp;
    uint32_t h_sw;
    uint32_t h_bp;
    uint32_t v_total;
    uint32_t v_fp;
    uint32_t v_sw;
    uint32_t v_bp;
    uint32_t pclk_hz;
    uint8_t  h_sync_pol;
    uint8_t  v_sync_pol;
    bool     preferred;
};

inline constexpr uint32_t kModeCount = 9u;
inline constexpr DisplayMode kModes[kModeCount] = {
    {kTimingIdBase + 0u, 1920u, 1080u, kRefreshMhz60,  2200u,  88u,  44u, 148u, 1125u,   4u,  5u, 36u,  148500000u, 1u, 1u, true},
    {kTimingIdBase + 1u, 1920u, 1080u, kRefreshMhz120, 2200u,  88u,  44u, 148u, 1125u,   4u,  5u, 36u,  297000000u, 1u, 1u, false},
    {kTimingIdBase + 2u, 2560u, 1440u, kRefreshMhz120, 2720u,  48u,  32u,  80u, 1525u,   3u,  5u, 77u,  497750000u, 1u, 0u, false},
    {kTimingIdBase + 3u, 3840u, 2160u, kRefreshMhz60,  4400u, 176u,  88u, 296u, 2250u,   8u, 10u, 72u,  594000000u, 1u, 1u, false},
    {kTimingIdBase + 4u, 1600u,  900u, kRefreshMhz60,  1800u,  24u,  80u,  96u, 1000u,   1u,  3u, 96u,  108000000u, 1u, 1u, false},
    {kTimingIdBase + 5u, 1280u,  720u, kRefreshMhz60,  1650u, 110u,  40u, 220u,  750u,   5u,  5u, 20u,   74250000u, 1u, 1u, false},
    {kTimingIdBase + 6u, 1024u,  768u, kRefreshMhz60,  1344u,  24u, 136u, 160u,  806u,   3u,  6u, 29u,   65000000u, 0u, 0u, false},
    {kTimingIdBase + 7u, 3840u, 2160u, kRefreshMhz120, 3920u,   8u,  32u,  40u, 2287u, 113u,  8u,  6u, 1075804800u, 1u, 0u, false},
    {kTimingIdBase + 8u, 2560u, 1440u, kRefreshMhz60,  2720u,  48u,  32u,  80u, 1481u,   3u,  5u, 33u,  241500000u, 1u, 0u, false},
};

inline const DisplayMode &select_display_mode(uint32_t pref_w, uint32_t pref_h,
                                              uint32_t pref_refresh_mhz) noexcept {
    if (pref_w == 0u || pref_h == 0u) {
        return (pref_refresh_mhz >= 90000u) ? kModes[1] : kModes[0];
    }
    const uint32_t target_mhz = (pref_refresh_mhz >= 1000u) ? pref_refresh_mhz : kRefreshMhz60;
    uint32_t best_idx = 0u;
    int64_t best_score = INT64_MIN;
    for (uint32_t i = 0u; i < kModeCount; ++i) {
        const auto &m = kModes[i];
        int64_t score = 0;
        if (m.width == pref_w && m.height == pref_h) {
            score += 1000000000LL;
        } else {
            const int64_t dw = (m.width >= pref_w) ? static_cast<int64_t>(m.width - pref_w)
                                                   : static_cast<int64_t>(pref_w - m.width);
            const int64_t dh = (m.height >= pref_h) ? static_cast<int64_t>(m.height - pref_h)
                                                    : static_cast<int64_t>(pref_h - m.height);
            score -= (dw + dh) * 1000LL;
        }
        const int64_t dr = (m.refresh_mhz >= target_mhz)
                               ? static_cast<int64_t>(m.refresh_mhz - target_mhz)
                               : static_cast<int64_t>(target_mhz - m.refresh_mhz);
        if (dr <= 1500LL) {
            score += 10000000LL;
        } else {
            score -= dr;
            if (m.refresh_mhz <= target_mhz)
                score += 1000LL;
        }
        if (score > best_score) {
            best_score = score;
            best_idx   = i;
        }
    }
    return kModes[best_idx];
}

inline uint32_t compute_max_refresh_mhz(uint32_t pref_refresh_mhz) noexcept {
    /* Legacy v1 / unspecified host: expose full mode table up to 120 Hz. */
    if (pref_refresh_mhz == 0u)
        return kRefreshMhz120;
    /* Tolerate fractional refresh rates (e.g. 59.94 Hz -> 60 Hz, 119.88 Hz -> 120 Hz). */
    return (pref_refresh_mhz >= 100000u) ? kRefreshMhz120 : kRefreshMhz60;
}

inline bool mode_advertised_for_max_refresh(const DisplayMode &m,
                                            uint32_t preferred_timing_id,
                                            uint32_t max_refresh_mhz) noexcept {
    if (m.timing_id == preferred_timing_id || max_refresh_mhz == 0u)
        return true;
    return m.refresh_mhz <= max_refresh_mhz;
}

inline uint32_t compute_display_dpi(uint32_t native_w, uint32_t width_cm,
                                    uint32_t scale_120) noexcept {
    uint32_t dpi = kDefaultDpi;
    if (native_w > 0u && width_cm > 0u) {
        const uint64_t num = static_cast<uint64_t>(native_w) * 254ULL +
                             static_cast<uint64_t>(width_cm) * 50ULL;
        const uint64_t den = static_cast<uint64_t>(width_cm) * 100ULL;
        const uint64_t calc = num / den;
        if (calc < 72ULL)
            dpi = 72u;
        else if (calc > 600ULL)
            dpi = 600u;
        else
            dpi = static_cast<uint32_t>(calc);
    }
    if (scale_120 >= kDisplayScale2x && dpi < kRetinaMinDpi) {
        dpi = kRetinaMinDpi;
    } else if (scale_120 == kDisplayScale1x && dpi > 144u) {
        dpi = kDefaultDpi;
    }
    return dpi;
}

inline const char *display_transport_name(uint32_t transport, uint32_t pclk_hz) noexcept {
    switch (transport) {
    case kDisplayTransportDisplayPort:
    case kDisplayTransportInternal:
        return "DisplayPort";
    case kDisplayTransportHDMI:
        return (pclk_hz > 600000000u) ? "DisplayPort" : "HDMI";
    case kDisplayTransportAuto:
    default:
        return (pclk_hz > 594000000u) ? "DisplayPort" : "HDMI";
    }
}

inline uint64_t refresh_mhz_to_frame_ns(uint32_t refresh_mhz) noexcept {
    if (refresh_mhz < 1000u)
        return kVsyncFrameNs;
    return 1000000000000ULL / static_cast<uint64_t>(refresh_mhz);
}

/*
 * Fixed 8-entry LRU cache mapping 128-bit IOSurface tokens to imported host
 * texture handles so steady-state zero-copy presentation avoids per-frame
 * IMPORT_IOSURFACE and DESTROY_TEXTURE RPCs.
 */
struct IosurfaceImportEntry {
    uint64_t token_lo;
    uint64_t token_hi;
    uint64_t tex_handle;
    uint32_t width;
    uint32_t height;
    uint32_t pixel_format;
    uint64_t last_use_tick;
    bool     valid;
};

struct IosurfaceImportCache {
    IosurfaceImportEntry entries[kImportCacheSize]{};
    uint64_t             clock = 0ULL;

    bool lookup(uint64_t token_lo, uint64_t token_hi,
                uint64_t &out_handle, uint32_t &out_w, uint32_t &out_h,
                uint32_t &out_pf) noexcept {
        if (token_lo == 0ULL && token_hi == 0ULL)
            return false;
        for (auto &e : entries) {
            if (e.valid && e.token_lo == token_lo && e.token_hi == token_hi) {
                e.last_use_tick = ++clock;
                out_handle = e.tex_handle;
                out_w      = e.width;
                out_h      = e.height;
                out_pf     = e.pixel_format;
                return true;
            }
        }
        return false;
    }

    uint64_t insert(uint64_t token_lo, uint64_t token_hi,
                    uint64_t tex_handle, uint32_t width, uint32_t height,
                    uint32_t pixel_format) noexcept {
        if ((token_lo == 0ULL && token_hi == 0ULL) || tex_handle == 0ULL)
            return 0ULL;
        uint32_t victim = kImportCacheSize;
        uint64_t oldest = UINT64_MAX;
        for (uint32_t i = 0u; i < kImportCacheSize; ++i) {
            auto &e = entries[i];
            if (e.valid && e.token_lo == token_lo && e.token_hi == token_hi) {
                const uint64_t prev = (e.tex_handle != tex_handle) ? e.tex_handle : 0ULL;
                e.tex_handle    = tex_handle;
                e.width         = width;
                e.height        = height;
                e.pixel_format  = pixel_format;
                e.last_use_tick = ++clock;
                return prev;
            }
            if (!e.valid && victim == kImportCacheSize) {
                victim = i;
            } else if (e.valid && victim == kImportCacheSize) {
                if (e.last_use_tick < oldest) {
                    oldest = e.last_use_tick;
                }
            }
        }
        if (victim == kImportCacheSize) {
            oldest = UINT64_MAX;
            for (uint32_t i = 0u; i < kImportCacheSize; ++i) {
                if (entries[i].last_use_tick <= oldest) {
                    oldest = entries[i].last_use_tick;
                    victim = i;
                }
            }
        }
        const uint64_t evicted = entries[victim].valid ? entries[victim].tex_handle : 0ULL;
        entries[victim] = IosurfaceImportEntry{
            token_lo, token_hi, tex_handle, width, height, pixel_format, ++clock, true
        };
        return evicted;
    }

    uint64_t evict_token(uint64_t token_lo, uint64_t token_hi) noexcept {
        for (auto &e : entries) {
            if (e.valid && e.token_lo == token_lo && e.token_hi == token_hi) {
                const uint64_t h = e.tex_handle;
                e = IosurfaceImportEntry{};
                return h;
            }
        }
        return 0ULL;
    }

    template <typename DropFn>
    void clear(DropFn drop) noexcept {
        for (auto &e : entries) {
            if (e.valid && e.tex_handle != 0ULL) {
                const uint64_t h = e.tex_handle;
                e = IosurfaceImportEntry{};
                drop(h);
            } else {
                e = IosurfaceImportEntry{};
            }
        }
        clock = 0ULL;
    }
};

/* Pure-integer IEEE-754 binary32 encoder (-mgeneral-regs-only safe, zero FP regs). */
inline uint32_t u32_to_f32_bits(uint32_t v) noexcept {
    if (v == 0u)
        return 0u;
    uint32_t msb = 31u;
    while (msb > 0u && ((v >> msb) & 1u) == 0u)
        --msb;
    const uint32_t exp  = msb + 127u;
    const uint32_t mant = (msb > 23u) ? (v >> (msb - 23u)) : (v << (23u - msb));
    return (exp << 23) | (mant & 0x7fffffu);
}

/* Populate 80-byte IOAVVideoTimingData words (20 x uint32_t). */
inline void fill_ioav_timing_words(const DisplayMode &m, uint32_t out_words[20]) noexcept {
    for (uint32_t i = 0u; i < 20u; ++i)
        out_words[i] = 0u;
    const uint32_t refresh_16_16 =
        static_cast<uint32_t>((static_cast<uint64_t>(m.refresh_mhz) << 16) / 1000ULL);
    out_words[0]  = 0u; /* interlaced = false */
    out_words[1]  = m.h_total;
    out_words[2]  = m.width;
    out_words[3]  = m.h_sw;
    out_words[4]  = m.h_bp;
    out_words[5]  = m.h_fp;
    out_words[6]  = static_cast<uint32_t>((static_cast<uint64_t>(m.v_total) * refresh_16_16) / 1000ULL);
    out_words[7]  = m.h_sync_pol;
    out_words[8]  = 0u; /* h_pixel_rep */
    out_words[9]  = m.v_total;
    out_words[10] = m.height;
    out_words[11] = m.v_sw;
    out_words[12] = m.v_bp;
    out_words[13] = m.v_fp;
    out_words[14] = refresh_16_16;
    out_words[15] = m.v_sync_pol;
    out_words[16] = 0u; /* v_pixel_rep */
    out_words[17] = m.pclk_hz;
}

/*
 * Framebuffer swap receipt state machine matching macOS 27.2.1 IOMobileFramebuffer
 * SwapBegin / SwapSubmit / SwapWait / SwapCancel / SwapGetCurrent semantics.
 */
struct SwapReceipts {
    uint32_t issued   = 0u;
    uint32_t accepted = 0u;
    uint16_t history  = 0u;
    bool     open     = false;

    uint32_t begin() noexcept {
        if (open)
            return 0u;
        if (++issued == 0u) {
            issued   = 1u;
            accepted = 0u;
            history  = 0u;
        } else {
            history = static_cast<uint16_t>(history << 1);
        }
        open = true;
        return issued;
    }

    bool claim(uint64_t ticket) noexcept {
        if (!open || ticket != issued)
            return false;
        open = false;
        return true;
    }

    void cancel_all() noexcept { open = false; }

    void complete(uint32_t ticket) noexcept {
        if (ticket == 0u || ticket > issued)
            return;
        if (ticket > accepted)
            accepted = ticket;
        const uint32_t age = issued - ticket;
        if (age < 16u)
            history = static_cast<uint16_t>(history | (1u << age));
    }

    bool ready(uint64_t ticket, uint64_t mode) const noexcept {
        if (ticket == 0u || ticket > issued || mode > UINT32_MAX)
            return false;
        if (mode != 0x80000000ULL && mode != 0x80000001ULL)
            return ticket == accepted;
        const uint32_t age = issued - static_cast<uint32_t>(ticket);
        return age < 16u && ((history & (1u << age)) != 0u);
    }
};

/*
 * Per-client, per-type IOMobileFramebuffer notification table (types 0..11).
 * Tracks HotPlug (type 0) and VSync/VBL (type 5) independently without leaking
 * Mach send rights when ports are replaced or clients disconnect.
 */
template <typename Port>
struct MfbNotifyClient {
    const void *uc;
    Port       *ports[kNotifyTypes];
    uint64_t    hotplug_ref[8];
    uint64_t    vsync_ref[8];
    bool        hotplug_armed;
    bool        vsync_armed;
};

template <typename Port>
struct MfbNotifyTable {
    MfbNotifyClient<Port> entries[kMaxNotifyClients]{};

    MfbNotifyClient<Port> *find(const void *uc) noexcept {
        if (!uc)
            return nullptr;
        for (auto &e : entries) {
            if (e.uc == uc)
                return &e;
        }
        return nullptr;
    }

    MfbNotifyClient<Port> *find_or_add(const void *uc) noexcept {
        if (auto *e = find(uc))
            return e;
        for (auto &e : entries) {
            if (!e.uc) {
                e = MfbNotifyClient<Port>{};
                e.uc = uc;
                return &e;
            }
        }
        return nullptr;
    }

    template <typename Release>
    int32_t register_port(const void *uc, uint32_t type, Port *port, Release release) noexcept {
        if (type >= kNotifyTypes || !uc)
            return kNotifyRetBadArgument;
        /* Guard against IP_DEAD (MACH_PORT_DEAD = ~0ULL) forwarded unchecked by XNU. */
        if (reinterpret_cast<uintptr_t>(port) == ~static_cast<uintptr_t>(0u))
            port = nullptr;
        auto *e = find_or_add(uc);
        if (!e)
            return kNotifyRetNoResources;
        if (e->ports[type] != port) {
            if (e->ports[type])
                release(e->ports[type]);
            if (type == kNotifyHotPlug)
                e->hotplug_armed = false;
            else if (type == kNotifyVSync)
                e->vsync_armed = false;
        }
        e->ports[type] = port;
        return kNotifyRetSuccess;
    }

    template <typename MakeRef>
    int32_t set_notify(const void *uc, uint64_t callback, uint64_t refcon, uint32_t type,
                       MakeRef make_ref) noexcept {
        if (type >= kNotifyTypes)
            return kNotifyRetBadArgument;
        if (type != kNotifyHotPlug && type != kNotifyVSync)
            return kNotifyRetSuccess;
        auto *e = find(uc);
        if (callback == 0ULL) {
            if (e) {
                if (type == kNotifyHotPlug)
                    e->hotplug_armed = false;
                else
                    e->vsync_armed = false;
            }
            return kNotifyRetSuccess;
        }
        if (!e || !e->ports[type])
            return kNotifyRetNotReady;
        if (type == kNotifyHotPlug) {
            for (uint32_t i = 0u; i < 8u; ++i)
                e->hotplug_ref[i] = 0ULL;
            make_ref(e->ports[kNotifyHotPlug], callback, refcon, e->hotplug_ref);
            e->hotplug_armed = true;
        } else {
            for (uint32_t i = 0u; i < 8u; ++i)
                e->vsync_ref[i] = 0ULL;
            make_ref(e->ports[kNotifyVSync], callback, refcon, e->vsync_ref);
            e->vsync_armed = true;
        }
        return kNotifyRetSuccess;
    }

    template <typename Release>
    void remove(const void *uc, Release release) noexcept {
        auto *e = find(uc);
        if (!e)
            return;
        for (uint32_t t = 0u; t < kNotifyTypes; ++t) {
            if (e->ports[t])
                release(e->ports[t]);
        }
        *e = MfbNotifyClient<Port>{};
    }

    template <typename Send>
    uint32_t for_each_hotplug(Send send) noexcept {
        uint32_t n = 0u;
        for (auto &e : entries) {
            if (e.uc && e.hotplug_armed && e.ports[kNotifyHotPlug]) {
                send(e);
                ++n;
            }
        }
        return n;
    }

    template <typename Send>
    uint32_t for_each_vsync(Send send) noexcept {
        uint32_t n = 0u;
        for (auto &e : entries) {
            if (e.uc && e.vsync_armed && e.ports[kNotifyVSync]) {
                send(e);
                ++n;
            }
        }
        return n;
    }
};

#if !defined(KIDO_VMA2_HOST_TEST)

struct MfbState {
    IOLock                   *lock;
    IOLock                   *notify_lock;
    IOLock                   *vsync_sleep_lock;
    IOService                *mfb_instance;
    IOSurfaceRoot            *surface_root;
    uint32_t                  display_id;
    uint32_t                  native_w;
    uint32_t                  native_h;
    uint32_t                  width;
    uint32_t                  height;
    uint32_t                  canvas_w;
    uint32_t                  canvas_h;
    uint32_t                  timing_id;
    uint32_t                  color_id;
    uint32_t                  refresh_mhz;
    uint32_t                  max_refresh_mhz;
    uint32_t                  pclk_hz;
    uint32_t                  width_cm;
    uint32_t                  height_cm;
    uint32_t                  dpi;
    uint32_t                  scale_120;
    uint32_t                  transport;
    uint32_t                  color_remap;
    uint64_t                  digital_out_state;
    bool                      powered;

    uint32_t                  display_cid;
    uint64_t                  surface_handle;
    uint64_t                  display_queue;
    uint32_t                  surface_width;
    uint32_t                  surface_height;
    uint32_t                  surface_pixel_format;
    bool                      session_open;
    bool                      direct_present_unsupported;
    IosurfaceImportCache      import_cache;

    uint8_t                  *gamma_table;
    bool                      gamma_valid;

    bool                      vsync_running;
    uint64_t                  vsync_seq;
    MfbNotifyTable<ipc_port>  notify;
};

struct MfbUcState {
    task_t       task;
    IOLock      *lock;
    bool         closed;
    bool         powered;
    SwapReceipts swaps;
    uint32_t     last_sids[kMaxSwapLayers];
    uint32_t     told; /* last digital_out_state reported to this client + 1 (0 = none) */
};

MfbUcState *mfb_uc_state(void *self) noexcept;

extern MfbState g_mfb;

inline uint64_t read_abs_time() noexcept {
    uint64_t ticks = 0ULL;
    kpi_clock_get_uptime(&ticks);
    return ticks;
}

/* mfb_timing.cpp */
bool read_chosen_display_info(KidoDisplayInfoWire *out) noexcept;
void publish_mfb_properties(IOService *mfb) noexcept;

/* mfb_swap.cpp */
IOReturn reconfigure_surface_locked() noexcept;
void flush_import_cache() noexcept;
IOReturn handle_swap_submit(MfbUcState *st, const void *in_buf, uint32_t in_size,
                            uint32_t &out_ticket) noexcept;

#endif /* !KIDO_VMA2_HOST_TEST */

} // namespace kido_vma2::mfb
