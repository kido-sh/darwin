/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "mfb_internal.hpp"
#include "iosurface_pageoff.hpp"
#include "virtio_pci.hpp"

namespace kido_vma2::mfb {

namespace {

IOSurfaceRoot *get_surface_root() noexcept {
    if (IOSurfaceRoot *cached = __atomic_load_n(&g_mfb.surface_root, __ATOMIC_ACQUIRE))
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
    if (!__atomic_compare_exchange_n(&g_mfb.surface_root, &expected, root, false,
                                     __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(svc));
        return expected;
    }
    return root;
}

bool extract_iosurface_token(const IOSurface *surf, uint8_t out_token[KMTL_IOSURFACE_TOKEN_LEN]) noexcept {
    if (!surf || !out_token)
        return false;
    uint32_t seed = 0u;
    OSObject *val = kpi_IOSurface_copyValue(surf, "KidoVirtioMetalToken", &seed);
    if (!val)
        return false;
    bool ok = false;
    if (kpi_OSMetaClassBase_metaCast(reinterpret_cast<const OSMetaClassBase *>(val), "OSData")) {
        const auto *data = reinterpret_cast<const OSData *>(val);
        if (kpi_OSData_getLength(data) == KMTL_IOSURFACE_TOKEN_LEN) {
            if (const void *bytes = kpi_OSData_getBytesNoCopy(data)) {
                mem_copy(out_token, bytes, KMTL_IOSURFACE_TOKEN_LEN);
                ok = true;
            }
        }
    }
    kpi_OSObject_release(val);
    return ok;
}

IOReturn ensure_display_session_locked(uint32_t req_w, uint32_t req_h, uint32_t req_pf) noexcept {
    if (!transport::is_online())
        return kIOReturnNotReady;
    const uint32_t flags = transport::device_config().flags;
    if ((flags & KMTL_FEAT_DISPLAY) == 0u)
        return kIOReturnUnsupported;

    const uint32_t target_w  = req_w  ? req_w  : g_mfb.width;
    const uint32_t target_h  = req_h  ? req_h  : g_mfb.height;
    const uint32_t target_pf = req_pf ? req_pf : kDefaultPixelFormat;

    if (g_mfb.session_open && g_mfb.surface_handle != 0ULL) {
        if (g_mfb.surface_width == target_w &&
            g_mfb.surface_height == target_h &&
            g_mfb.surface_pixel_format == target_pf) {
            return kIOReturnSuccess;
        }
        struct kmtl_surface_desc sdesc{};
        sdesc.width          = target_w;
        sdesc.height         = target_h;
        sdesc.pixel_format   = target_pf;
        sdesc.drawable_count = kDefaultDrawables;
        sdesc.flags          = KMTL_SURFACE_FLAG_DISPLAY_SYNC;

        struct kmtl_req_hdr req{};
        struct kmtl_resp_hdr resp{};
        struct kmtl_surface_info sinfo{};
        kmtl_init_req(&req, KMTL_OP_CONFIGURE_SURFACE, g_mfb.display_cid, g_mfb.surface_handle);
        const IOReturn rc = transport::submit_rpc(&req, &sdesc, sizeof(sdesc), &resp, &sinfo, sizeof(sinfo));
        if (rc == kIOReturnSuccess && resp.status == KMTL_OK) {
            g_mfb.surface_width        = target_w;
            g_mfb.surface_height       = target_h;
            g_mfb.surface_pixel_format = target_pf;
            return kIOReturnSuccess;
        }
        /* Keep existing surface if dynamic reconfigure is rejected. */
        return kIOReturnSuccess;
    }

    if (!g_mfb.session_open) {
        const uint32_t cid = transport::alloc_client_id();
        struct kmtl_req_hdr open_req{};
        struct kmtl_resp_hdr open_resp{};
        kmtl_init_req(&open_req, KMTL_OP_CLIENT_OPEN, cid);
        if (transport::submit_rpc(&open_req, nullptr, 0u, &open_resp, nullptr, 0u) != kIOReturnSuccess ||
            open_resp.status != KMTL_OK)
            return kIOReturnIOError;
        g_mfb.display_cid  = cid;
        g_mfb.session_open = true;
    }

    struct kmtl_surface_desc sdesc{};
    sdesc.width          = target_w;
    sdesc.height         = target_h;
    sdesc.pixel_format   = target_pf;
    sdesc.drawable_count = kDefaultDrawables;
    sdesc.flags          = KMTL_SURFACE_FLAG_DISPLAY_SYNC;

    struct kmtl_req_hdr req{};
    struct kmtl_resp_hdr resp{};
    struct kmtl_surface_info sinfo{};
    kmtl_init_req(&req, KMTL_OP_CREATE_SURFACE, g_mfb.display_cid);
    const IOReturn rc = transport::submit_rpc(&req, &sdesc, sizeof(sdesc), &resp, &sinfo, sizeof(sinfo));
    if (rc != kIOReturnSuccess || resp.status != KMTL_OK || resp.handle == 0ULL)
        return kIOReturnIOError;

    g_mfb.surface_handle       = resp.handle;
    g_mfb.surface_width        = target_w;
    g_mfb.surface_height       = target_h;
    g_mfb.surface_pixel_format = target_pf;

    /* Create a display blit queue once so imported Metal IOSurfaces present zero-copy on GPU. */
    if (g_mfb.display_queue == 0ULL && (flags & KMTL_FEAT_GRAPHICS) != 0u) {
        struct kmtl_req_hdr qreq{};
        struct kmtl_resp_hdr qresp{};
        kmtl_init_req(&qreq, KMTL_OP_CREATE_QUEUE, g_mfb.display_cid);
        if (transport::submit_rpc(&qreq, nullptr, 0u, &qresp, nullptr, 0u) == kIOReturnSuccess &&
            qresp.status == KMTL_OK && qresp.handle != 0ULL) {
            g_mfb.display_queue = qresp.handle;
        }
    }
    return kIOReturnSuccess;
}

/*
 * Zero-copy GPU-to-GPU blit from an imported Metal IOSurface texture to the
 * swapchain drawable texture + atomic present in a single 144-byte inline RPC.
 */
bool blit_and_present_gpu(uint32_t cid, uint64_t queue_handle, uint64_t surf_handle,
                          uint64_t src_tex, uint64_t dst_tex, uint64_t drawable_id,
                          uint32_t copy_w, uint32_t copy_h, uint64_t target_time_ns) noexcept {
    if (queue_handle == 0ULL || src_tex == 0ULL || dst_tex == 0ULL ||
        drawable_id == 0ULL || copy_w == 0u || copy_h == 0u)
        return false;

    struct BlitPresentStream {
        struct kmtl_cmd_hdr              begin_blit;
        struct kmtl_cmd_blit_tex_tex     copy;
        struct kmtl_cmd_hdr              end_enc;
        struct kmtl_cmd_present_drawable present;
    };
    static_assert(sizeof(BlitPresentStream) == 144u);

    BlitPresentStream stream{};
    mem_zero(&stream, sizeof(stream));

    stream.begin_blit.op   = KMTL_CMD_BEGIN_BLIT;
    stream.begin_blit.size = sizeof(struct kmtl_cmd_hdr);

    stream.copy.hdr.op     = KMTL_CMD_BLIT_COPY_TEXTURE_TO_TEXTURE;
    stream.copy.hdr.size   = sizeof(struct kmtl_cmd_blit_tex_tex);
    stream.copy.src_handle = src_tex;
    stream.copy.dst_handle = dst_tex;
    stream.copy.w          = copy_w;
    stream.copy.h          = copy_h;
    stream.copy.d          = 1u;

    stream.end_enc.op      = KMTL_CMD_END_ENCODER;
    stream.end_enc.size    = sizeof(struct kmtl_cmd_hdr);

    stream.present.hdr.op         = KMTL_CMD_PRESENT_DRAWABLE;
    stream.present.hdr.size       = sizeof(struct kmtl_cmd_present_drawable);
    stream.present.surface_handle = surf_handle;
    stream.present.drawable_id    = drawable_id;
    stream.present.flags          = (target_time_ns != 0ULL) ? KMTL_PRESENT_FLAG_AT_TIME : 0u;
    stream.present.target_time_ns = target_time_ns;

    struct kmtl_req_hdr req{};
    struct kmtl_resp_hdr resp{};
    kmtl_init_req(&req, KMTL_OP_COMMIT_COMMAND_BUFFER, cid, queue_handle,
                  KMTL_COMMIT_WAIT_COMPLETED, 0ULL);
    const IOReturn rc = transport::submit_rpc(&req, &stream, sizeof(stream), &resp, nullptr, 0u);
    return rc == kIOReturnSuccess && resp.status == KMTL_OK;
}

/*
 * CPU fallback upload for non-Metal IOSurfaces. Streams in horizontal bands of
 * <= kUploadChunkRows rows so every RPC fits comfortably within the VQ0
 * indirect descriptor table limit (504 descriptors) even at 4K resolutions.
 */
void upload_iosurface_to_drawable(IOSurface *surf, uint32_t cid, uint64_t drawable_tex,
                                  uint32_t dst_w, uint32_t dst_h) noexcept {
    if (!surf || drawable_tex == 0ULL)
        return;
    const uint32_t sw  = kpi_IOSurface_getWidth(surf);
    const uint32_t sh  = kpi_IOSurface_getHeight(surf);
    const uint32_t bpr = kpi_IOSurface_getBytesPerRow(surf);
    IOMemoryDescriptor *md = kpi_IOSurface_getMemoryDescriptor(surf);
    if (!md || sw == 0u || sh == 0u || bpr == 0u)
        return;

    const uint32_t copy_w   = (sw < dst_w) ? sw : dst_w;
    const uint32_t copy_h   = (sh < dst_h) ? sh : dst_h;
    const uint64_t base_off = kpi_IOSurface_getBaseOffset(surf);
    const uint64_t md_len   = kpi_IOMemoryDescriptor_getLength(md);
    if (copy_w == 0u || copy_h == 0u || base_off > md_len ||
        static_cast<uint64_t>(bpr) * copy_h > md_len - base_off)
        return;

    /* Clamp chunk rows so each RPC stays under 2 MiB (~128 scatter-gather pages). */
    uint32_t max_rows = (2u * 1024u * 1024u) / bpr;
    if (max_rows == 0u)
        max_rows = 1u;
    if (max_rows > kUploadChunkRows)
        max_rows = kUploadChunkRows;
    if (max_rows > copy_h)
        max_rows = copy_h;

    const uint64_t max_chunk_bytes = static_cast<uint64_t>(bpr) * max_rows;
    if (max_chunk_bytes > KMTL_MAX_IN_PAYLOAD - sizeof(struct kmtl_tex_region_req))
        return;

    const uint32_t alloc_len = static_cast<uint32_t>(sizeof(struct kmtl_tex_region_req) + max_chunk_bytes);
    auto *buf = static_cast<uint8_t *>(kpi_IOMallocData(alloc_len));
    if (!buf)
        return;

    auto mem_guard = pageoff::make_prepared_memory_guard<IOMemoryDescriptor, IOMemoryMap>(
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
        kpi_IOFreeData(buf, alloc_len);
        return;
    }
    const uint8_t *mapped_base = mem_guard.mapped_base;

    for (uint32_t y = 0u; y < copy_h; y += max_rows) {
        const uint32_t rows = (copy_h - y < max_rows) ? (copy_h - y) : max_rows;
        const uint64_t chunk_bytes = static_cast<uint64_t>(bpr) * rows;
        const uint64_t src_off     = base_off + static_cast<uint64_t>(bpr) * y;
        const uint32_t total_len   = static_cast<uint32_t>(sizeof(struct kmtl_tex_region_req) + chunk_bytes);

        auto *rreq = reinterpret_cast<struct kmtl_tex_region_req *>(buf);
        mem_zero(rreq, sizeof(*rreq));
        rreq->y               = y;
        rreq->width           = copy_w;
        rreq->height          = rows;
        rreq->depth           = 1u;
        rreq->bytes_per_row   = bpr;
        rreq->bytes_per_image = chunk_bytes;
        rreq->data_len        = chunk_bytes;

        bool copied = false;
        if (mapped_base) {
            mem_copy(buf + sizeof(*rreq), mapped_base + src_off, static_cast<size_t>(chunk_bytes));
            copied = true;
        } else if (kpi_IOMemoryDescriptor_readBytes(md, src_off, buf + sizeof(*rreq), chunk_bytes) == chunk_bytes) {
            copied = true;
        }

        if (copied) {
            struct kmtl_req_hdr req{};
            struct kmtl_resp_hdr resp{};
            kmtl_init_req(&req, KMTL_OP_TEXTURE_REPLACE_REGION, cid, drawable_tex);
            (void)transport::submit_rpc(&req, buf, total_len, &resp, nullptr, 0u);
        }
    }

    mem_guard.teardown();
    kpi_IOFreeData(buf, alloc_len);
}

void destroy_host_texture(uint32_t cid, uint64_t tex_handle) noexcept {
    if (tex_handle == 0ULL)
        return;
    struct kmtl_req_hdr dreq{};
    struct kmtl_resp_hdr dresp{};
    kmtl_init_req(&dreq, KMTL_OP_DESTROY_TEXTURE, cid, tex_handle);
    (void)transport::submit_rpc(&dreq, nullptr, 0u, &dresp, nullptr, 0u);
}

bool import_iosurface_token_cached(uint32_t cid, const uint8_t token[KMTL_IOSURFACE_TOKEN_LEN],
                                   uint64_t &out_tex, uint32_t &out_w, uint32_t &out_h,
                                   uint32_t &out_pf) noexcept {
    uint64_t tok_lo = 0ULL;
    uint64_t tok_hi = 0ULL;
    mem_copy(&tok_lo, token, sizeof(tok_lo));
    mem_copy(&tok_hi, token + sizeof(tok_lo), sizeof(tok_hi));

    kpi_IOLockLock(g_mfb.lock);
    const bool hit = g_mfb.import_cache.lookup(tok_lo, tok_hi, out_tex, out_w, out_h, out_pf);
    kpi_IOLockUnlock(g_mfb.lock);
    if (hit)
        return true;

    struct kmtl_iosurface_import_req ireq{};
    mem_copy(ireq.token, token, KMTL_IOSURFACE_TOKEN_LEN);
    struct kmtl_req_hdr req{};
    struct kmtl_resp_hdr resp{};
    struct kmtl_iosurface_info iinfo{};
    kmtl_init_req(&req, KMTL_OP_IMPORT_IOSURFACE, cid);
    if (transport::submit_rpc(&req, &ireq, sizeof(ireq), &resp, &iinfo, sizeof(iinfo)) != kIOReturnSuccess ||
        resp.status != KMTL_OK || resp.handle == 0ULL) {
        return false;
    }

    out_tex = resp.handle;
    out_w   = iinfo.width;
    out_h   = iinfo.height;
    out_pf  = iinfo.pixel_format;

    kpi_IOLockLock(g_mfb.lock);
    const uint64_t evicted = g_mfb.import_cache.insert(tok_lo, tok_hi, out_tex, out_w, out_h, out_pf);
    kpi_IOLockUnlock(g_mfb.lock);
    if (evicted != 0ULL)
        destroy_host_texture(cid, evicted);
    return true;
}

/*
 * Single-RPC zero-copy direct present: sends KMTL_OP_PRESENT_DRAWABLE with
 * drawable_id=0 and req.arg0=cached_tex_handle so the host worker presents
 * the shared IOSurface backing directly with zero extra acquire/blit/destroy.
 */
int32_t present_direct_texture_rpc(uint32_t cid, uint64_t surf_handle,
                                   uint64_t tex_handle, uint64_t target_time_ns) noexcept {
    struct kmtl_present_req preq{};
    preq.drawable_id    = 0ULL;
    preq.flags          = (target_time_ns != 0ULL) ? KMTL_PRESENT_FLAG_AT_TIME : 0u;
    preq.target_time_ns = target_time_ns;

    struct kmtl_req_hdr req{};
    struct kmtl_resp_hdr resp{};
    kmtl_init_req(&req, KMTL_OP_PRESENT_DRAWABLE, cid, surf_handle, tex_handle, 0ULL);
    if (transport::submit_rpc(&req, &preq, sizeof(preq), &resp, nullptr, 0u) != kIOReturnSuccess)
        return KMTL_ERR_IO;
    return resp.status;
}

IOReturn submit_swap_frame(task_t client_task, uint32_t surface_id,
                           uint64_t target_time_ns) noexcept {
    IOSurface *surf = nullptr;
    uint8_t iosurf_token[KMTL_IOSURFACE_TOKEN_LEN]{};
    bool has_token = false;
    uint32_t req_w  = 0u;
    uint32_t req_h  = 0u;
    uint32_t req_pf = 0u;

    if (surface_id != 0u) {
        if (IOSurfaceRoot *root = get_surface_root()) {
            surf = kpi_IOSurfaceRoot_lookupSurface(root, surface_id, client_task);
            if (surf) {
                const uint32_t sw     = kpi_IOSurface_getWidth(surf);
                const uint32_t sh     = kpi_IOSurface_getHeight(surf);
                const uint32_t bpr    = kpi_IOSurface_getBytesPerRow(surf);
                const uint32_t fourcc = kpi_IOSurface_getPixelFormat(surf);
                req_w  = sw;
                req_h  = sh;
                req_pf = iosurface_fourcc_to_mtl_format(fourcc, sw, bpr);
                if ((transport::device_config().flags & KMTL_FEAT_IOSURFACE) != 0u) {
                    has_token = extract_iosurface_token(surf, iosurf_token);
                }
            }
        }
    }

    kpi_IOLockLock(g_mfb.lock);
    if (!g_mfb.powered) {
        kpi_IOLockUnlock(g_mfb.lock);
        if (surf)
            kpi_OSObject_release(reinterpret_cast<const OSObject *>(surf));
        return kIOReturnSuccess;
    }

    IOReturn rc = ensure_display_session_locked(req_w, req_h, req_pf);
    if (rc != kIOReturnSuccess) {
        kpi_IOLockUnlock(g_mfb.lock);
        if (surf)
            kpi_OSObject_release(reinterpret_cast<const OSObject *>(surf));
        return (rc == kIOReturnUnsupported) ? kIOReturnSuccess : rc;
    }

    const uint32_t cid         = g_mfb.display_cid;
    const uint64_t surf_handle = g_mfb.surface_handle;
    const uint64_t queue_h     = g_mfb.display_queue;
    const uint32_t w           = g_mfb.surface_width ? g_mfb.surface_width : g_mfb.width;
    const uint32_t h           = g_mfb.surface_height ? g_mfb.surface_height : g_mfb.height;
    const bool try_direct      = !g_mfb.direct_present_unsupported;
    kpi_IOLockUnlock(g_mfb.lock);

    /* Cached zero-copy 128-bit IOSurface token path (1 RPC steady state). */
    uint64_t imported_tex = 0ULL;
    uint32_t imp_w = 0u, imp_h = 0u, imp_pf = 0u;
    bool presented = false;

    if (has_token && import_iosurface_token_cached(cid, iosurf_token, imported_tex, imp_w, imp_h, imp_pf)) {
        if (try_direct) {
            int32_t pst = present_direct_texture_rpc(cid, surf_handle, imported_tex, target_time_ns);
            if (pst == KMTL_OK) {
                presented = true;
            } else if (pst == KMTL_ERR_INVALID_HANDLE || pst == KMTL_ERR_NOENT) {
                /* Cached handle went stale; evict and re-import once. */
                uint64_t tok_lo = 0ULL, tok_hi = 0ULL;
                mem_copy(&tok_lo, iosurf_token, sizeof(tok_lo));
                mem_copy(&tok_hi, iosurf_token + sizeof(tok_lo), sizeof(tok_hi));
                kpi_IOLockLock(g_mfb.lock);
                (void)g_mfb.import_cache.evict_token(tok_lo, tok_hi);
                kpi_IOLockUnlock(g_mfb.lock);
                imported_tex = 0ULL;
                if (import_iosurface_token_cached(cid, iosurf_token, imported_tex, imp_w, imp_h, imp_pf)) {
                    if (present_direct_texture_rpc(cid, surf_handle, imported_tex, target_time_ns) == KMTL_OK)
                        presented = true;
                }
            } else if (pst == KMTL_ERR_INVAL || pst == KMTL_ERR_UNSUPP) {
                kpi_IOLockLock(g_mfb.lock);
                g_mfb.direct_present_unsupported = true;
                kpi_IOLockUnlock(g_mfb.lock);
            }
        }
    }

    if (!presented) {
        /* Fallback: acquire swapchain drawable + GPU blit (or CPU upload). */
        struct kmtl_req_hdr acq_req{};
        struct kmtl_resp_hdr acq_resp{};
        struct kmtl_drawable_info dinfo{};
        kmtl_init_req(&acq_req, KMTL_OP_ACQUIRE_DRAWABLE, cid, surf_handle);
        rc = transport::submit_rpc(&acq_req, nullptr, 0u, &acq_resp, &dinfo, sizeof(dinfo));
        if (rc == kIOReturnSuccess && acq_resp.status == KMTL_OK && dinfo.drawable_id != 0ULL) {
            const uint32_t dst_w = dinfo.width  ? dinfo.width  : w;
            const uint32_t dst_h = dinfo.height ? dinfo.height : h;

            if (imported_tex != 0ULL && queue_h != 0ULL && dinfo.texture_handle != 0ULL) {
                const uint32_t src_w  = imp_w ? imp_w : dst_w;
                const uint32_t src_h  = imp_h ? imp_h : dst_h;
                const uint32_t copy_w = (src_w < dst_w) ? src_w : dst_w;
                const uint32_t copy_h = (src_h < dst_h) ? src_h : dst_h;
                presented = blit_and_present_gpu(cid, queue_h, surf_handle,
                                                 imported_tex, dinfo.texture_handle,
                                                 dinfo.drawable_id, copy_w, copy_h, target_time_ns);
            }

            if (!presented) {
                if (surf && dinfo.texture_handle != 0ULL)
                    upload_iosurface_to_drawable(surf, cid, dinfo.texture_handle, dst_w, dst_h);

                struct kmtl_present_req preq{};
                preq.drawable_id    = dinfo.drawable_id;
                preq.flags          = (target_time_ns != 0ULL) ? KMTL_PRESENT_FLAG_AT_TIME : 0u;
                preq.target_time_ns = target_time_ns;

                struct kmtl_req_hdr pres_req{};
                struct kmtl_resp_hdr pres_resp{};
                kmtl_init_req(&pres_req, KMTL_OP_PRESENT_DRAWABLE, cid, surf_handle);
                (void)transport::submit_rpc(&pres_req, &preq, sizeof(preq), &pres_resp, nullptr, 0u);
            }
        }
    }

    if (surf)
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(surf));

    return kIOReturnSuccess;
}

} // namespace

void flush_import_cache() noexcept {
    if (!g_mfb.lock)
        return;
    uint64_t handles[kImportCacheSize]{};
    uint32_t count = 0u;
    uint32_t cid = 0u;
    kpi_IOLockLock(g_mfb.lock);
    cid = g_mfb.display_cid;
    g_mfb.import_cache.clear([&](uint64_t h) {
        if (count < kImportCacheSize)
            handles[count++] = h;
    });
    kpi_IOLockUnlock(g_mfb.lock);
    for (uint32_t i = 0u; i < count; ++i)
        destroy_host_texture(cid, handles[i]);
}

IOReturn reconfigure_surface_locked() noexcept {
    if (!g_mfb.session_open || g_mfb.surface_handle == 0ULL)
        return kIOReturnSuccess;

    const uint32_t pf = g_mfb.surface_pixel_format ? g_mfb.surface_pixel_format : kDefaultPixelFormat;
    struct kmtl_surface_desc sdesc{};
    sdesc.width          = g_mfb.width;
    sdesc.height         = g_mfb.height;
    sdesc.pixel_format   = pf;
    sdesc.drawable_count = kDefaultDrawables;
    sdesc.flags          = KMTL_SURFACE_FLAG_DISPLAY_SYNC;

    struct kmtl_req_hdr req{};
    struct kmtl_resp_hdr resp{};
    struct kmtl_surface_info sinfo{};
    kmtl_init_req(&req, KMTL_OP_CONFIGURE_SURFACE, g_mfb.display_cid, g_mfb.surface_handle);
    const IOReturn rc = transport::submit_rpc(&req, &sdesc, sizeof(sdesc), &resp, &sinfo, sizeof(sinfo));
    if (rc == kIOReturnSuccess && resp.status == KMTL_OK) {
        g_mfb.surface_width        = g_mfb.width;
        g_mfb.surface_height       = g_mfb.height;
        g_mfb.surface_pixel_format = pf;
        return kIOReturnSuccess;
    }
    return kIOReturnIOError;
}

IOReturn handle_swap_submit(MfbUcState *st, const void *in_buf, uint32_t in_size,
                            uint32_t &out_ticket) noexcept {
    if (!in_buf || in_size < 16u)
        return kIOReturnBadArgument;

    uint32_t surface_id      = 0u;
    uint64_t target_ts       = 0ULL;
    bool     desktop_updated = false;

    DecodedSwapSubmit decoded{};
    const bool decoded_ok = decode_swap_submit_known(in_buf, in_size, decoded);
    if (decoded_ok) {
        out_ticket = decoded.ticket;
        if (!st->swaps.claim(out_ticket))
            return kIOReturnNotReady;

        for (uint32_t i = 0u; i < kMaxSwapLayers; ++i) {
            if ((decoded.updates & (1u << i)) != 0u)
                st->last_sids[i] = ((decoded.disabled & (1u << i)) != 0u) ? 0u : decoded.surface_ids[i];
        }
        surface_id      = st->last_sids[0];
        desktop_updated = ((decoded.updates & ~decoded.disabled & 1u) != 0u) && (surface_id != 0u);
    } else {
        /* Compact swap header: { uint64_t targetTimestamp; uint32_t swapId; uint32_t surfaceId; } */
        struct CompactSwap {
            uint64_t target_ts;
            uint32_t swap_id;
            uint32_t surface_id;
        };
        CompactSwap hdr{};
        mem_copy(&hdr, in_buf, sizeof(hdr));
        out_ticket = hdr.swap_id ? hdr.swap_id : st->swaps.issued;
        if (!st->swaps.claim(out_ticket))
            return kIOReturnNotReady;
        target_ts        = hdr.target_ts;
        surface_id       = hdr.surface_id;
        st->last_sids[0] = surface_id;
        desktop_updated  = (surface_id != 0u);
    }

    if (!desktop_updated || !st->powered)
        return kIOReturnSuccess;

    const task_t task = st->task;
    kpi_IOLockUnlock(st->lock);
    const IOReturn rc = submit_swap_frame(task, surface_id, target_ts);
    kpi_IOLockLock(st->lock);
    return st->closed ? kIOReturnNotOpen : rc;
}

} // namespace kido_vma2::mfb
