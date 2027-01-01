/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "mfb_internal.hpp"

namespace kido_vma2::mfb {

namespace {

inline void dict_set_str(OSDictionary *d, const char *key, const char *val) noexcept {
    if (!d || !key || !val)
        return;
    if (OSString *s = kpi_OSString_withCString(val)) {
        kpi_OSDictionary_setObject(d, key, reinterpret_cast<const OSMetaClassBase *>(s));
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(s));
    }
}

inline void dict_set_u32(OSDictionary *d, const char *key, uint32_t val) noexcept {
    if (!d || !key)
        return;
    if (OSNumber *n = kpi_OSNumber_withNumber(val, 32u)) {
        kpi_OSDictionary_setObject(d, key, reinterpret_cast<const OSMetaClassBase *>(n));
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(n));
    }
}

inline void dict_set_bool(OSDictionary *d, const char *key, bool val) noexcept {
    if (!d || !key)
        return;
    if (OSBoolean *b = kpi_OSBoolean_withBoolean(val)) {
        kpi_OSDictionary_setObject(d, key, reinterpret_cast<const OSMetaClassBase *>(b));
    }
}

inline void dict_set_subdict(OSDictionary *d, const char *key, OSDictionary *sub) noexcept {
    if (!d || !key || !sub)
        return;
    kpi_OSDictionary_setObject(d, key, reinterpret_cast<const OSMetaClassBase *>(sub));
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(sub));
}

OSDictionary *make_color_point_dict(uint32_t x16, uint32_t y16, uint32_t gamma16) noexcept {
    OSDictionary *pt = kpi_OSDictionary_withCapacity(3u);
    if (!pt)
        return nullptr;
    dict_set_u32(pt, "X", x16);
    dict_set_u32(pt, "Y", y16);
    dict_set_u32(pt, "Gamma", gamma16);
    return pt;
}

void publish_display_attributes(IORegistryEntry *entry) noexcept {
    const uint32_t nat_w = g_mfb.native_w ? g_mfb.native_w : kModes[0].width;
    const uint32_t nat_h = g_mfb.native_h ? g_mfb.native_h : kModes[0].height;

    KidoDisplayInfoWire host_disp{};
    const bool has_host_disp = read_chosen_display_info(&host_disp);
    const char *mfg_id = (has_host_disp && host_disp.mfg_id[0] != '\0') ? host_disp.mfg_id : "KDO";
    const uint32_t legacy_mfg = has_host_disp ? host_disp.legacy_mfg_id : 0x2c8fu;
    const uint32_t prod_id    = has_host_disp ? host_disp.product_id : 0x1090u;
    const char *prod_name     = has_host_disp ? host_disp.product_name : "Kido Virtual Display";
    const uint32_t week       = (has_host_disp && host_disp.week > 0u) ? host_disp.week : 1u;
    const uint32_t year       = (has_host_disp && host_disp.year >= 1990u) ? host_disp.year : 2026u;
    const uint32_t width_cm   = g_mfb.width_cm ? g_mfb.width_cm : 53u;
    const uint32_t height_cm  = g_mfb.height_cm ? g_mfb.height_cm : 30u;

    /* DisplayAttributes dictionary (CoreDisplay / SkyLight / QuartzCore). */
    if (OSDictionary *disp_attr = kpi_OSDictionary_withCapacity(14u)) {
        if (OSDictionary *prod = kpi_OSDictionary_withCapacity(7u)) {
            dict_set_str(prod, "ManufacturerID", mfg_id);
            dict_set_u32(prod, "LegacyManufacturerID", legacy_mfg);
            dict_set_u32(prod, "ProductID", prod_id);
            dict_set_u32(prod, "SerialNumber", 1u);
            dict_set_str(prod, "ProductName", prod_name);
            dict_set_u32(prod, "WeekOfManufacture", week);
            dict_set_u32(prod, "YearOfManufacture", year);
            dict_set_subdict(disp_attr, "ProductAttributes", prod);
        }

        /* Standard sRGB chromaticity primaries and D65 white point (16.16). */
        if (OSDictionary *chroma = kpi_OSDictionary_withCapacity(3u)) {
            dict_set_subdict(chroma, "Red",   make_color_point_dict(41943u, 21627u, 0x10000u));
            dict_set_subdict(chroma, "Green", make_color_point_dict(19661u, 39322u, 0x10000u));
            dict_set_subdict(chroma, "Blue",  make_color_point_dict( 9830u,  3932u, 0x10000u));
            dict_set_subdict(disp_attr, "Chromaticity", chroma);
        }
        dict_set_subdict(disp_attr, "DefaultWhitePoint", make_color_point_dict(20493u, 21561u, 0x10000u));
        dict_set_bool(disp_attr, "DefaultColorSpaceIsSRGB", true);
        dict_set_bool(disp_attr, "SupportsStandby", true);
        dict_set_bool(disp_attr, "SupportsPQEOTF", false);
        dict_set_bool(disp_attr, "SupportsBT2020YCC", false);
        dict_set_bool(disp_attr, "SupportsHDRStaticMetadataType1", false);
        dict_set_u32(disp_attr, "ContinuousFrequencySupport", 0u);
        dict_set_u32(disp_attr, "MaxHorizontalImageSize", width_cm);
        dict_set_u32(disp_attr, "MaxVerticalImageSize", height_cm);
        dict_set_u32(disp_attr, "NativeFormatHorizontalPixels", nat_w);
        dict_set_u32(disp_attr, "NativeFormatVerticalPixels", nat_h);
        dict_set_u32(disp_attr, "PreciseAspectRatio",
                     static_cast<uint32_t>((static_cast<uint64_t>(nat_w) << 16) / nat_h));

        kpi_IORegistryEntry_setPropObj(entry, "DisplayAttributes",
                                       reinterpret_cast<OSObject *>(disp_attr));
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(disp_attr));
    }

    /* Transport dictionary. */
    if (OSDictionary *tr = kpi_OSDictionary_withCapacity(2u)) {
        const char *tr_name = display_transport_name(g_mfb.transport, g_mfb.pclk_hz);
        dict_set_str(tr, "Upstream", tr_name);
        dict_set_str(tr, "Downstream", tr_name);
        kpi_IORegistryEntry_setPropObj(entry, "Transport", reinterpret_cast<OSObject *>(tr));
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(tr));
    }

    /* IOMFBMaxSrcPixels and IOMFBScalingLimits. */
    const uint32_t max_src_w = (nat_w > 4096u) ? nat_w : 4096u;
    const uint32_t max_src_h = (nat_h > 2560u) ? nat_h : 2560u;
    if (OSDictionary *max_src = kpi_OSDictionary_withCapacity(6u)) {
        dict_set_u32(max_src, "MaxSrcBufferWidth", max_src_w);
        dict_set_u32(max_src, "MaxSrcBufferHeight", max_src_h);
        dict_set_u32(max_src, "MaxSrcRectWidth", max_src_w);
        dict_set_u32(max_src, "MaxSrcRectTotal", max_src_w * max_src_h);
        dict_set_u32(max_src, "IOMFBMaxCompressedSizeInBytes", 0u);
        dict_set_u32(max_src, "IOMFBCompressionSupport", 0u);
        kpi_IORegistryEntry_setPropObj(entry, "IOMFBMaxSrcPixels",
                                       reinterpret_cast<OSObject *>(max_src));
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(max_src));
    }
    if (OSDictionary *scale_lim = kpi_OSDictionary_withCapacity(4u)) {
        dict_set_u32(scale_lim, "RGBLayer_MinScaleFraction", 2u);
        dict_set_u32(scale_lim, "RGBLayer_MaxScale", 4u);
        dict_set_u32(scale_lim, "YUVLayer_MinScaleFraction", 2u);
        dict_set_u32(scale_lim, "YUVLayer_MaxScale", 4u);
        kpi_IORegistryEntry_setPropObj(entry, "IOMFBScalingLimits",
                                       reinterpret_cast<OSObject *>(scale_lim));
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(scale_lim));
    }
}

void publish_mode_elements(IORegistryEntry *entry) noexcept {
    OSArray *color_arr = kpi_OSArray_withCapacity(1u);
    if (color_arr) {
        /* standardType=2, depth=8, pixelEncoding=0 (RGB444), dynRange=0 (SDR), eotf=0, colorimetry=10 (sRGB). */
        if (IOAVVideoColorElement *ce = kpi_IOAVVideoColorElement_withCapabilities(
                2u, 8u, 0u, 0u, 0u, 10u, false, nullptr, nullptr, nullptr, nullptr)) {
            auto *raw = reinterpret_cast<uint8_t *>(ce);
            *reinterpret_cast<uint64_t *>(raw + 0x10u) = kColorIdSdr;
            *reinterpret_cast<uint32_t *>(raw + 0x18u) = kColorIdSdr;
            kpi_OSArray_setObject(color_arr, reinterpret_cast<const OSMetaClassBase *>(ce));
            kpi_OSObject_release(reinterpret_cast<const OSObject *>(ce));
        }
        kpi_IORegistryEntry_setPropObj(entry, "ColorElements",
                                       reinterpret_cast<OSObject *>(color_arr));
    }

    OSArray *timing_arr = kpi_OSArray_withCapacity(kModeCount);
    OSArray *pref_arr   = kpi_OSArray_withCapacity(1u);
    if (timing_arr) {
        for (uint32_t i = 0u; i < kModeCount; ++i) {
            const auto &m = kModes[i];
            if (!mode_advertised_for_max_refresh(m, g_mfb.timing_id, g_mfb.max_refresh_mhz))
                continue;
            IOAVVideoTimingData td{};
            fill_ioav_timing_words(m, reinterpret_cast<uint32_t *>(&td));
            if (IOAVVideoTimingElement *te = kpi_IOAVVideoTimingElement_withData(&td, 2u, 4u)) {
                auto *raw = reinterpret_cast<uint8_t *>(te);
                const bool is_pref = (m.timing_id == g_mfb.timing_id);
                *reinterpret_cast<uint64_t *>(raw + 0x10u) = m.timing_id;
                *reinterpret_cast<uint32_t *>(raw + 0x18u) = is_pref ? 2000u : (1000u - i);
                if (is_pref) {
                    kpi_IOAVVideoTimingElement_setIsPreferred(te, true);
                    if (pref_arr)
                        kpi_OSArray_setObject(pref_arr, reinterpret_cast<const OSMetaClassBase *>(te));
                }
                if (color_arr)
                    kpi_IOAVVideoTimingElement_setColorElements(te, color_arr);
                kpi_OSArray_setObject(timing_arr, reinterpret_cast<const OSMetaClassBase *>(te));
                kpi_OSObject_release(reinterpret_cast<const OSObject *>(te));
            }
        }
        kpi_IORegistryEntry_setPropObj(entry, "TimingElements",
                                       reinterpret_cast<OSObject *>(timing_arr));
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(timing_arr));
    }

    if (pref_arr) {
        kpi_IORegistryEntry_setPropObj(entry, "PreferredTimingElements",
                                       reinterpret_cast<OSObject *>(pref_arr));
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(pref_arr));
    }
    if (color_arr)
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(color_arr));
}

} // namespace

bool read_chosen_display_info(KidoDisplayInfoWire *out) noexcept {
    if (!out)
        return false;
    IORegistryEntry *chosen = kpi_IOBSDRegistryEntryForDeviceTree("/chosen");
    if (!chosen)
        return false;

    static const char *const kPropNames[2] = {
        "kido-display-info-v2",
        "kido-display-info",
    };
    bool ok = false;
    for (uint32_t i = 0u; i < 2u && !ok; ++i) {
        OSObject *prop = kpi_IORegistryEntry_copyProperty(chosen, kPropNames[i]);
        if (!prop)
            continue;
        auto *data = reinterpret_cast<OSData *>(
            kpi_OSMetaClassBase_metaCast(reinterpret_cast<const OSMetaClassBase *>(prop), "OSData"));
        if (data) {
            const uint32_t len = kpi_OSData_getLength(data);
            const void *bytes  = kpi_OSData_getBytesNoCopy(data);
            ok = decode_display_info_wire(bytes, len, out);
        }
        kpi_OSObject_release(prop);
    }
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(chosen));
    return ok;
}

void publish_mfb_properties(IOService *mfb) noexcept {
    auto *e = reinterpret_cast<IORegistryEntry *>(mfb);
    kpi_IORegistryEntry_setName(e, "KidoVirtIOMobileFramebuffer", nullptr);
    kpi_IORegistryEntry_setPropStr(e, "IOName", "display0");
    kpi_IORegistryEntry_setPropStr(e, "IOClass", "KidoVirtIOMobileFramebuffer");
    kpi_IORegistryEntry_setPropStr(e, "IOMatchCategory", "IOMobileFramebuffer");
    kpi_IORegistryEntry_setPropStr(e, "IOUserClientClass", "IOMobileFramebufferVirtioUserClient");
    kpi_IORegistryEntry_setPropStr(e, "IOMFBUUID", "4B49444F-564D-4132-4449-53504C415930");
    kpi_IORegistryEntry_setPropStr(e, "DisplayContainerID", "4B49444F-564D-4132-4449-53504C415930");
    kpi_IORegistryEntry_setPropU64(e, "primary", 0ULL, 32u);
    kpi_IORegistryEntry_setPropBool(e, "external", true);
    kpi_IORegistryEntry_setPropBool(e, "dfr", false);
    kpi_IORegistryEntry_setPropBool(e, "AppleTV", false);
    kpi_IORegistryEntry_setPropBool(e, "NormalModeActive", true);
    kpi_IORegistryEntry_setPropBool(e, "IOMFBRGBMultiPlaneSupportKey", false);
    kpi_IORegistryEntry_setPropBool(e, "IOMFBSupportsGPLite", true);
    kpi_IORegistryEntry_setPropBool(e, "IOMFBSupportsICC", false);

    kpi_IORegistryEntry_setPropU64(e, "DisplayWidth", g_mfb.width, 32u);
    kpi_IORegistryEntry_setPropU64(e, "DisplayHeight", g_mfb.height, 32u);
    kpi_IORegistryEntry_setPropU64(e, "canvas-width", g_mfb.canvas_w, 32u);
    kpi_IORegistryEntry_setPropU64(e, "canvas-height", g_mfb.canvas_h, 32u);
    kpi_IORegistryEntry_setPropU64(e, "DPTimingModeId", g_mfb.timing_id, 32u);
    kpi_IORegistryEntry_setPropU64(e, "DPColorModeId", g_mfb.color_id, 32u);
    kpi_IORegistryEntry_setPropU64(e, "DisplayCount", 1ULL, 32u);
    const uint32_t nat_w = g_mfb.native_w ? g_mfb.native_w : kModes[0].width;
    const uint32_t nat_h = g_mfb.native_h ? g_mfb.native_h : kModes[0].height;
    kpi_IORegistryEntry_setPropU64(e, "DisplayNativeWidth", nat_w, 32u);
    kpi_IORegistryEntry_setPropU64(e, "DisplayNativeHeight", nat_h, 32u);
    const uint32_t ref_mhz = g_mfb.refresh_mhz ? g_mfb.refresh_mhz : kRefreshMhz60;
    kpi_IORegistryEntry_setPropU64(e, "DisplayRefreshMHz", ref_mhz, 32u);

    if (OSDictionary *layers = kpi_OSDictionary_withCapacity(2u)) {
        dict_set_u32(layers, "FullFrameRequired", 0u);
        dict_set_u32(layers, "MaxNumLayers", 1u);
        kpi_IORegistryEntry_setPropObj(e, "IOMFBNumLayers", reinterpret_cast<OSObject *>(layers));
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(layers));
    }

    publish_display_attributes(e);
    publish_mode_elements(e);
}

} // namespace kido_vma2::mfb
