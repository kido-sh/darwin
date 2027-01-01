/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "virtiometal_accel.hpp"
#include "gl_surface.hpp"
#include "iosurface_pageoff.hpp"
#include "virtio_pci.hpp"
#include "virtiometal_mfb.hpp"

namespace kido_vma2::accel {

namespace {

inline constexpr uint32_t kInitialBufCap   = 64u;
inline constexpr uint32_t kMaxBufCap       = 32768u;

struct BufferEntry {
    uint64_t            handle;
    uint64_t            shm_offset;
    uint64_t            aligned_len;
    IOMemoryDescriptor *mem_desc;
    IOMemoryMap        *mem_map;
    bool                is_guest_pinned;
};

struct QuarantinedDesc {
    IOMemoryDescriptor *desc;
    uint64_t            bytes;
};

struct UcState {
    task_t              task;
    IOLock             *lock;
    IOLock             *buf_lock;
    uint32_t            open_type;
    uint32_t            client_id;
    uint32_t            slot_id;
    uint32_t            slot_gen;
    uint32_t            active_rpcs;
    uint32_t            gl_surface_id;
    bool                client_opened;
    bool                closed;

    BufferEntry        *buffers;
    uint32_t            buf_count;
    uint32_t            buf_cap;
    uint64_t            pinned_bytes;

    QuarantinedDesc    *quarantine;
    uint32_t            quar_count;
    uint32_t            quar_cap;

    IOMemoryDescriptor *comp_desc;
    IOMemoryMap        *comp_map;
    uint64_t            comp_shm_offset;
    uint64_t            comp_len;
    uint32_t            comp_slots;
};

UcState *uc_state(void *self) noexcept;

IOService       *g_svc_instance = nullptr;
IOLock          *g_quar_lock    = nullptr;
QuarantinedDesc *g_quar_list    = nullptr;
uint32_t         g_quar_count   = 0u;
uint32_t         g_quar_cap     = 0u;
uint64_t         g_quar_bytes   = 0ULL;

void adopt_device_quarantine(IOMemoryDescriptor *desc, uint64_t bytes) noexcept {
    if (!desc)
        return;
    if (!g_quar_lock)
        return;
    kpi_IOLockLock(g_quar_lock);
    if (g_quar_count >= g_quar_cap) {
        const uint32_t new_cap = (g_quar_cap == 0u) ? 16u : (g_quar_cap * 2u);
        if (new_cap <= 65536u) {
            auto *grown = static_cast<QuarantinedDesc *>(
                kpi_IOMallocData(sizeof(QuarantinedDesc) * new_cap));
            if (grown) {
                mem_zero(grown, sizeof(QuarantinedDesc) * new_cap);
                if (g_quar_list && g_quar_count > 0u)
                    mem_copy(grown, g_quar_list, sizeof(QuarantinedDesc) * g_quar_count);
                if (g_quar_list)
                    kpi_IOFreeData(g_quar_list, sizeof(QuarantinedDesc) * g_quar_cap);
                g_quar_list = grown;
                g_quar_cap  = new_cap;
            }
        }
    }
    if (g_quar_count < g_quar_cap) {
        g_quar_list[g_quar_count].desc  = desc;
        g_quar_list[g_quar_count].bytes = bytes;
        ++g_quar_count;
    }
    g_quar_bytes += bytes;
    kpi_IOLockUnlock(g_quar_lock);
}

void quarantine_desc_locked(UcState *st, IOMemoryDescriptor *desc, uint64_t bytes,
                            bool add_quota) noexcept {
    if (!st || !desc)
        return;
    if (add_quota)
        st->pinned_bytes += bytes;
    if (st->quar_count >= st->quar_cap) {
        const uint32_t new_cap = (st->quar_cap == 0u) ? 16u : (st->quar_cap * 2u);
        if (new_cap <= 65536u) {
            auto *grown = static_cast<QuarantinedDesc *>(
                kpi_IOMallocData(sizeof(QuarantinedDesc) * new_cap));
            if (grown) {
                mem_zero(grown, sizeof(QuarantinedDesc) * new_cap);
                if (st->quarantine && st->quar_count > 0u)
                    mem_copy(grown, st->quarantine, sizeof(QuarantinedDesc) * st->quar_count);
                if (st->quarantine)
                    kpi_IOFreeData(st->quarantine, sizeof(QuarantinedDesc) * st->quar_cap);
                st->quarantine = grown;
                st->quar_cap   = new_cap;
            }
        }
    }
    if (st->quar_count < st->quar_cap) {
        st->quarantine[st->quar_count].desc  = desc;
        st->quarantine[st->quar_count].bytes = bytes;
        ++st->quar_count;
    }
}

BufferEntry *find_buf_locked(UcState *st, uint64_t handle) noexcept {
    for (uint32_t i = 0; i < st->buf_count; ++i) {
        if (st->buffers[i].handle == handle)
            return &st->buffers[i];
    }
    return nullptr;
}

bool record_buf_locked(UcState *st, uint64_t handle, uint64_t shm_off, uint64_t aligned_len,
                       IOMemoryDescriptor *pinned_desc = nullptr, bool is_guest_pinned = false) noexcept {
    if (find_buf_locked(st, handle))
        return false;
    if (st->buf_count >= st->buf_cap) {
        const uint32_t new_cap = (st->buf_cap == 0u) ? kInitialBufCap : (st->buf_cap * 2u);
        if (new_cap > kMaxBufCap)
            return false;
        auto *grown = static_cast<BufferEntry *>(kpi_IOMallocData(sizeof(BufferEntry) * new_cap));
        if (!grown)
            return false;
        mem_zero(grown, sizeof(BufferEntry) * new_cap);
        if (st->buffers && st->buf_count > 0u)
            mem_copy(grown, st->buffers, sizeof(BufferEntry) * st->buf_count);
        if (st->buffers)
            kpi_IOFreeData(st->buffers, sizeof(BufferEntry) * st->buf_cap);
        st->buffers = grown;
        st->buf_cap = new_cap;
    }
    BufferEntry &e    = st->buffers[st->buf_count++];
    e.handle          = handle;
    e.shm_offset      = shm_off;
    e.aligned_len     = aligned_len;
    e.mem_desc        = pinned_desc;
    e.mem_map         = nullptr;
    e.is_guest_pinned = is_guest_pinned;
    if (is_guest_pinned)
        st->pinned_bytes += aligned_len;
    return true;
}

bool remove_buf_locked(UcState *st, uint64_t handle,
                       IOMemoryDescriptor **out_desc, IOMemoryMap **out_map,
                       bool *out_guest_pinned = nullptr, uint64_t *out_aligned_len = nullptr,
                       bool refund_quota = true) noexcept {
    for (uint32_t i = 0; i < st->buf_count; ++i) {
        if (st->buffers[i].handle == handle) {
            if (out_desc)         *out_desc         = st->buffers[i].mem_desc;
            if (out_map)          *out_map          = st->buffers[i].mem_map;
            if (out_guest_pinned) *out_guest_pinned = st->buffers[i].is_guest_pinned;
            if (out_aligned_len)  *out_aligned_len  = st->buffers[i].aligned_len;
            if (st->buffers[i].is_guest_pinned && refund_quota) {
                if (st->pinned_bytes >= st->buffers[i].aligned_len)
                    st->pinned_bytes -= st->buffers[i].aligned_len;
                else
                    st->pinned_bytes = 0ULL;
            }
            st->buffers[i] = st->buffers[st->buf_count - 1u];
            mem_zero(&st->buffers[st->buf_count - 1u], sizeof(BufferEntry));
            --st->buf_count;
            return true;
        }
    }
    return false;
}

void close_client(UcState *st) noexcept {
    if (!st || !st->lock || !st->buf_lock)
        return;

    BufferEntry *old_bufs = nullptr;
    uint32_t old_count = 0u;
    uint32_t old_cap = 0u;
    QuarantinedDesc *old_quar = nullptr;
    uint32_t old_quar_count = 0u;
    uint32_t old_quar_cap = 0u;
    IOMemoryMap *old_comp_map = nullptr;
    IOMemoryDescriptor *old_comp_desc = nullptr;
    bool need_close_rpc = false;
    uint32_t cid = 0u;
    uint32_t gl_sid = 0u;
    task_t gl_task = nullptr;

    kpi_IOLockLock(st->buf_lock);
    kpi_IOLockLock(st->lock);
    if (!st->closed) {
        st->closed = true;
        kpi_IOLockWakeup(st->lock, &st->closed, false);
        while (st->active_rpcs > 0u)
            kpi_IOLockSleep(st->lock, &st->active_rpcs, kThreadUnint);
        old_bufs          = st->buffers;
        old_count         = st->buf_count;
        old_cap           = st->buf_cap;
        st->buffers       = nullptr;
        st->buf_count     = 0u;
        st->buf_cap       = 0u;
        old_quar          = st->quarantine;
        old_quar_count    = st->quar_count;
        old_quar_cap      = st->quar_cap;
        st->quarantine    = nullptr;
        st->quar_count    = 0u;
        st->quar_cap      = 0u;
        st->pinned_bytes  = 0ULL;
        old_comp_map      = st->comp_map;
        old_comp_desc     = st->comp_desc;
        st->comp_map      = nullptr;
        st->comp_desc     = nullptr;
        st->comp_len      = 0ULL;
        st->comp_slots    = 0u;
        need_close_rpc    = st->client_opened;
        st->client_opened = false;
        cid               = st->client_id;
        if (st->open_type == KMTL_UC_TYPE_GL_SURFACE && st->gl_surface_id != 0u) {
            gl_sid            = st->gl_surface_id;
            gl_task           = st->task;
            st->gl_surface_id = 0u;
        }
    }
    kpi_IOLockUnlock(st->lock);

    if (gl_sid != 0u && gl_task)
        gl_surface::destroy(gl_task, gl_sid);

    if (old_comp_map) {
        kpi_IOMemoryMap_unmap(old_comp_map);
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(old_comp_map));
    }
    if (old_comp_desc)
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(old_comp_desc));

    /* Unmap BAR4 buffers before CLIENT_CLOSE; keep guest-GPA pinned descriptors wired
     * until host CLIENT_CLOSE finishes draining all in-flight GPU fences and drops dmabuf FDs. */
    if (old_bufs) {
        for (uint32_t i = 0; i < old_count; ++i) {
            if (old_bufs[i].is_guest_pinned)
                continue;
            if (old_bufs[i].mem_map) {
                kpi_IOMemoryMap_unmap(old_bufs[i].mem_map);
                kpi_OSObject_release(reinterpret_cast<const OSObject *>(old_bufs[i].mem_map));
            }
            if (old_bufs[i].mem_desc)
                kpi_OSObject_release(reinterpret_cast<const OSObject *>(old_bufs[i].mem_desc));
        }
    }

    bool host_closed = !need_close_rpc;
    if (need_close_rpc && transport::is_online()) {
        struct kmtl_req_hdr req{};
        struct kmtl_resp_hdr resp{};
        kmtl_init_req(&req, KMTL_OP_CLIENT_CLOSE, cid);
        const IOReturn close_rc = transport::submit_rpc(&req, nullptr, 0u, &resp, nullptr, 0u);
        host_closed = guest_pin_destroy_confirmed(close_rc, resp.status);
    }

    if (old_bufs) {
        for (uint32_t i = 0; i < old_count; ++i) {
            if (old_bufs[i].is_guest_pinned && old_bufs[i].mem_desc) {
                if (host_closed) {
                    (void)kpi_IOGeneralMemoryDescriptor_complete(old_bufs[i].mem_desc, kIODirectionInOut);
                    kpi_OSObject_release(reinterpret_cast<const OSObject *>(old_bufs[i].mem_desc));
                } else {
                    adopt_device_quarantine(old_bufs[i].mem_desc, old_bufs[i].aligned_len);
                }
            }
        }
        kpi_IOFreeData(old_bufs, sizeof(BufferEntry) * old_cap);
    }
    if (old_quar) {
        for (uint32_t i = 0; i < old_quar_count; ++i) {
            if (!old_quar[i].desc)
                continue;
            if (host_closed) {
                (void)kpi_IOGeneralMemoryDescriptor_complete(old_quar[i].desc, kIODirectionInOut);
                kpi_OSObject_release(reinterpret_cast<const OSObject *>(old_quar[i].desc));
            } else {
                adopt_device_quarantine(old_quar[i].desc, old_quar[i].bytes);
            }
        }
        kpi_IOFreeData(old_quar, sizeof(QuarantinedDesc) * old_quar_cap);
    }
    kpi_IOLockUnlock(st->buf_lock);
}

bool init_uc_state(UcState *st, task_t task, uint32_t type) noexcept {
    if (type != KMTL_UC_TYPE_DEFAULT &&
        type != KMTL_UC_TYPE_SLOT_DEFERRED &&
        type != KMTL_UC_TYPE_GL_SURFACE &&
        type != KMTL_UC_TYPE_CONTROL)
        return false;

    mem_zero(st, sizeof(*st));
    st->task      = task;
    st->open_type = type;
    st->lock      = kpi_IOLockAlloc();
    st->buf_lock  = kpi_IOLockAlloc();
    if (!st->lock || !st->buf_lock) {
        if (st->lock)     { kpi_IOLockFree(st->lock);     st->lock = nullptr; }
        if (st->buf_lock) { kpi_IOLockFree(st->buf_lock); st->buf_lock = nullptr; }
        return false;
    }

    if (type == KMTL_UC_TYPE_DEFAULT) {
        const uint32_t cid = transport::alloc_client_id();
        struct kmtl_req_hdr req{};
        struct kmtl_resp_hdr resp{};
        kmtl_init_req(&req, KMTL_OP_CLIENT_OPEN, cid);
        const IOReturn rc = transport::submit_rpc(&req, nullptr, 0u, &resp, nullptr, 0u);
        if (rc != kIOReturnSuccess || resp.status != KMTL_OK) {
            kpi_IOLockFree(st->lock);
            kpi_IOLockFree(st->buf_lock);
            st->lock = nullptr;
            st->buf_lock = nullptr;
            return false;
        }
        st->client_id     = cid;
        st->slot_id       = static_cast<uint32_t>(resp.arg0);
        st->slot_gen      = static_cast<uint32_t>(resp.arg1);
        st->client_opened = true;
    }
    return true;
}

IOReturn uc_clientClose(void *self) noexcept {
    close_client(uc_state(self));
    auto *svc = static_cast<IOService *>(self);
    if (!kpi_IOService_isInactive(svc))
        kpi_IOService_terminate(svc, 0u);
    return kIOReturnSuccess;
}

IOReturn ensure_completion_desc(UcState *st) noexcept {
    if (st->comp_desc)
        return kIOReturnSuccess;
    const uint64_t shm_pa  = transport::shm_phys();
    const uint64_t shm_len = transport::shm_length();
    if (shm_pa == 0ULL || shm_len == 0ULL)
        return kIOReturnUnsupported;

    struct kmtl_req_hdr req{};
    struct kmtl_resp_hdr resp{};
    kmtl_init_req(&req, KMTL_OP_GET_COMPLETION_PAGE, st->client_id);
    const IOReturn rc = transport::submit_rpc(&req, nullptr, 0u, &resp, nullptr, 0u);
    if (rc != kIOReturnSuccess)
        return rc;
    if (resp.status == KMTL_ERR_UNSUPP)
        return kIOReturnUnsupported;
    if (resp.status != KMTL_OK)
        return (resp.status == KMTL_ERR_DEV_REMOVED) ? kIOReturnNotAttached : kIOReturnIOError;

    const uint64_t shm_off     = resp.arg0;
    const uint64_t aligned_len = resp.arg1;
    const uint32_t max_slots   = static_cast<uint32_t>(aligned_len / sizeof(struct kmtl_queue_completion));
    uint32_t slots = (resp.handle > 0ULL && resp.handle <= max_slots)
        ? static_cast<uint32_t>(resp.handle) : max_slots;
    if (slots > KMTL_MAX_COMPLETION_SLOTS)
        slots = KMTL_MAX_COMPLETION_SLOTS;

    if (aligned_len < sizeof(struct kmtl_queue_completion) || slots == 0u ||
        ((shm_pa + shm_off) & kHostPageMask) != 0ULL ||
        (aligned_len & kHostPageMask) != 0ULL ||
        shm_off > shm_len || aligned_len > shm_len - shm_off)
        return kIOReturnBadArgument;

    IOMemoryDescriptor *desc = kpi_IOMemoryDescriptor_withPhysicalAddress(
        shm_pa + shm_off, aligned_len, kIODirectionIn);
    if (!desc)
        return kIOReturnNoMemory;

    st->comp_desc       = desc;
    st->comp_shm_offset = shm_off;
    st->comp_len        = aligned_len;
    st->comp_slots      = slots;
    return kIOReturnSuccess;
}

IOReturn handle_rpc(UcState *st, IOExternalMethodArguments *args) noexcept {
    if (kpi_current_task() != st->task)
        return kIOReturnNotPermitted;
    if (!args->structureInput || args->structureInputSize != sizeof(struct kmtl_uc_call) ||
        !args->structureOutput || args->structureOutputSize < sizeof(struct kmtl_resp_hdr))
        return kIOReturnBadArgument;

    struct kmtl_uc_call call{};
    mem_copy(&call, args->structureInput, sizeof(call));

    if (!kmtl_validate_opcode_bounds(call.req.opcode, call.in_len, call.out_cap))
        return kIOReturnBadArgument;
    if ((call.in_len > 0u && call.in_ptr == 0ULL) || (call.out_cap > 0u && call.out_ptr == 0ULL))
        return kIOReturnBadArgument;

    const bool is_ctrl = (call.req.opcode == KMTL_OP_LIST_DEVICES ||
                          call.req.opcode == KMTL_OP_GET_DEVICE_INFO);
    if (st->open_type == KMTL_UC_TYPE_CONTROL && !is_ctrl)
        return kIOReturnNotPermitted;

    const bool is_buf_op = (call.req.opcode == KMTL_OP_CREATE_BUFFER ||
                            call.req.opcode == KMTL_OP_DESTROY_BUFFER);
    if (is_buf_op)
        kpi_IOLockLock(st->buf_lock);

    kpi_IOLockLock(st->lock);
    const bool ok = !st->closed && (is_ctrl || st->client_opened);
    const uint32_t cid = st->client_id;
    if (ok)
        ++st->active_rpcs;
    kpi_IOLockUnlock(st->lock);

    if (!ok) {
        if (is_buf_op)
            kpi_IOLockUnlock(st->buf_lock);
        return kIOReturnNotOpen;
    }

    IOReturn ret = kIOReturnSuccess;
    struct kmtl_resp_hdr resp{};
    IOMemoryDescriptor *deferred_unpin_desc = nullptr;
    uint64_t deferred_unpin_bytes = 0ULL;

    if (call.req.opcode == KMTL_OP_DESTROY_BUFFER) {
        if (call.req.handle == 0ULL) {
            ret = kIOReturnBadArgument;
        } else {
            IOMemoryDescriptor *old_desc = nullptr;
            IOMemoryMap *old_map = nullptr;
            bool old_guest_pinned = false;
            uint64_t old_aligned_len = 0ULL;
            kpi_IOLockLock(st->lock);
            const bool found = remove_buf_locked(st, call.req.handle, &old_desc, &old_map,
                                                 &old_guest_pinned, &old_aligned_len,
                                                 /*refund_quota=*/false);
            kpi_IOLockUnlock(st->lock);
            if (!found) {
                ret = kIOReturnNotFound;
            } else if (old_guest_pinned) {
                /* Keep guest pages wired and quota charged across DESTROY_BUFFER until host confirms KMTL_OK. */
                deferred_unpin_desc  = old_desc;
                deferred_unpin_bytes = old_aligned_len;
            } else {
                if (old_map) {
                    kpi_IOMemoryMap_unmap(old_map);
                    kpi_OSObject_release(reinterpret_cast<const OSObject *>(old_map));
                }
                if (old_desc)
                    kpi_OSObject_release(reinterpret_cast<const OSObject *>(old_desc));
            }
        }
    }

    if (ret == kIOReturnSuccess) {
        call.req.magic     = KMTL_MAGIC;
        call.req.version   = KMTL_PROTO_VERSION;
        call.req.client_id = cid;
        ret = transport::submit_rpc_user(&call.req, call.in_ptr, call.in_len,
                                         &resp, call.out_ptr, call.out_cap);
    }

    if (deferred_unpin_desc) {
        if (guest_pin_destroy_confirmed(ret, resp.status)) {
            (void)kpi_IOGeneralMemoryDescriptor_complete(deferred_unpin_desc, kIODirectionInOut);
            kpi_OSObject_release(reinterpret_cast<const OSObject *>(deferred_unpin_desc));
            kpi_IOLockLock(st->lock);
            if (st->pinned_bytes >= deferred_unpin_bytes)
                st->pinned_bytes -= deferred_unpin_bytes;
            else
                st->pinned_bytes = 0ULL;
            kpi_IOLockUnlock(st->lock);
        } else {
            /* Retain descriptor in owned quarantine while keeping its bytes charged against quota. */
            kpi_IOLockLock(st->lock);
            quarantine_desc_locked(st, deferred_unpin_desc, deferred_unpin_bytes, /*add_quota=*/false);
            kpi_IOLockUnlock(st->lock);
        }
    }

    if (ret == kIOReturnSuccess && call.req.opcode == KMTL_OP_CREATE_BUFFER && resp.status == KMTL_OK) {
        const uint64_t shm_pa  = transport::shm_phys();
        const uint64_t shm_len = transport::shm_length();
        const uint64_t shm_off = resp.arg0;
        const uint64_t alen    = resp.arg1;
        const bool is_private  = (shm_off == KMTL_SHM_OFFSET_NONE);
        bool valid = false;
        if (is_private) {
            valid = (resp.handle != 0ULL && alen > 0ULL);
        } else {
            valid = (resp.handle != 0ULL && shm_pa != 0ULL && alen > 0ULL &&
                     ((shm_pa + shm_off) & kHostPageMask) == 0ULL &&
                     (alen & kHostPageMask) == 0ULL &&
                     shm_off <= shm_len && alen <= shm_len - shm_off);
        }
        bool recorded = false;
        if (valid) {
            kpi_IOLockLock(st->lock);
            recorded = record_buf_locked(st, resp.handle, shm_off, alen);
            kpi_IOLockUnlock(st->lock);
        }
        if (!recorded) {
            struct kmtl_req_hdr rb{};
            struct kmtl_resp_hdr rb_resp{};
            kmtl_init_req(&rb, KMTL_OP_DESTROY_BUFFER, cid, resp.handle);
            (void)transport::submit_rpc(&rb, nullptr, 0u, &rb_resp, nullptr, 0u);
            ret = valid ? kIOReturnNoMemory : kIOReturnBadArgument;
        }
    }

    if (ret == kIOReturnSuccess) {
        mem_copy(args->structureOutput, &resp, sizeof(resp));
        args->structureOutputSize = sizeof(resp);
    }

    if (is_buf_op)
        kpi_IOLockUnlock(st->buf_lock);

    kpi_IOLockLock(st->lock);
    if (st->active_rpcs > 0u)
        --st->active_rpcs;
    if (st->active_rpcs == 0u && st->closed)
        kpi_IOLockWakeup(st->lock, &st->active_rpcs, false);
    kpi_IOLockUnlock(st->lock);
    return ret;
}

IOReturn handle_map_buffer(UcState *st, IOExternalMethodArguments *args) noexcept {
    if (kpi_current_task() != st->task)
        return kIOReturnNotPermitted;
    if (!args->scalarInput || args->scalarInputCount < 1u ||
        !args->scalarOutput || args->scalarOutputCount < 2u)
        return kIOReturnBadArgument;

    const uint64_t handle = args->scalarInput[0];
    if (handle == 0ULL)
        return kIOReturnBadArgument;

    kpi_IOLockLock(st->buf_lock);
    kpi_IOLockLock(st->lock);
    if (st->closed || !st->client_opened) {
        kpi_IOLockUnlock(st->lock);
        kpi_IOLockUnlock(st->buf_lock);
        return kIOReturnNotOpen;
    }
    BufferEntry *entry = find_buf_locked(st, handle);
    if (!entry) {
        kpi_IOLockUnlock(st->lock);
        kpi_IOLockUnlock(st->buf_lock);
        return kIOReturnNotFound;
    }
    if (entry->shm_offset == KMTL_SHM_OFFSET_NONE || transport::shm_phys() == 0ULL) {
        kpi_IOLockUnlock(st->lock);
        kpi_IOLockUnlock(st->buf_lock);
        return kIOReturnUnsupported;
    }
    if (entry->mem_map) {
        args->scalarOutput[0]   = kpi_IOMemoryMap_getVirtualAddress(entry->mem_map);
        args->scalarOutput[1]   = kpi_IOMemoryMap_getLength(entry->mem_map);
        args->scalarOutputCount = 2u;
        kpi_IOLockUnlock(st->lock);
        kpi_IOLockUnlock(st->buf_lock);
        return kIOReturnSuccess;
    }
    if (!entry->mem_desc) {
        entry->mem_desc = kpi_IOMemoryDescriptor_withPhysicalAddress(
            transport::shm_phys() + entry->shm_offset, entry->aligned_len, kIODirectionInOut);
        if (!entry->mem_desc) {
            kpi_IOLockUnlock(st->lock);
            kpi_IOLockUnlock(st->buf_lock);
            return kIOReturnNoMemory;
        }
    }
    IOMemoryDescriptor *desc = entry->mem_desc;
    kpi_OSObject_retain(reinterpret_cast<const OSObject *>(desc));
    kpi_IOLockUnlock(st->lock);

    IOMemoryMap *map = kpi_IOMemoryDescriptor_createMappingInTask(
        desc, st->task, 0ULL, kIOMapAnywhere | kIOMapCopybackCache, 0ULL, 0ULL);
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(desc));
    if (!map) {
        kpi_IOLockUnlock(st->buf_lock);
        return kIOReturnVMError;
    }

    kpi_IOLockLock(st->lock);
    BufferEntry *recheck = st->closed ? nullptr : find_buf_locked(st, handle);
    if (!recheck || recheck->mem_map) {
        const bool have_existing = (recheck && recheck->mem_map);
        if (have_existing) {
            args->scalarOutput[0]   = kpi_IOMemoryMap_getVirtualAddress(recheck->mem_map);
            args->scalarOutput[1]   = kpi_IOMemoryMap_getLength(recheck->mem_map);
            args->scalarOutputCount = 2u;
        }
        kpi_IOLockUnlock(st->lock);
        kpi_IOMemoryMap_unmap(map);
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(map));
        kpi_IOLockUnlock(st->buf_lock);
        return have_existing ? kIOReturnSuccess : kIOReturnNotFound;
    }
    recheck->mem_map        = map;
    args->scalarOutput[0]   = kpi_IOMemoryMap_getVirtualAddress(map);
    args->scalarOutput[1]   = kpi_IOMemoryMap_getLength(map);
    args->scalarOutputCount = 2u;
    kpi_IOLockUnlock(st->lock);
    kpi_IOLockUnlock(st->buf_lock);
    return kIOReturnSuccess;
}

IOReturn handle_unmap_buffer(UcState *st, IOExternalMethodArguments *args) noexcept {
    if (kpi_current_task() != st->task)
        return kIOReturnNotPermitted;
    if (!args->scalarInput || args->scalarInputCount < 1u || args->scalarInput[0] == 0ULL)
        return kIOReturnBadArgument;

    IOMemoryMap *old_map = nullptr;
    kpi_IOLockLock(st->buf_lock);
    kpi_IOLockLock(st->lock);
    if (!st->closed) {
        if (BufferEntry *e = find_buf_locked(st, args->scalarInput[0])) {
            old_map    = e->mem_map;
            e->mem_map = nullptr;
        }
    }
    kpi_IOLockUnlock(st->lock);
    if (old_map) {
        kpi_IOMemoryMap_unmap(old_map);
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(old_map));
    }
    kpi_IOLockUnlock(st->buf_lock);
    return kIOReturnSuccess;
}

IOReturn handle_open_slot(UcState *st, IOExternalMethodArguments *args) noexcept {
    if (kpi_current_task() != st->task)
        return kIOReturnNotPermitted;
    if (st->open_type != KMTL_UC_TYPE_SLOT_DEFERRED)
        return kIOReturnUnsupported;
    if (!args->scalarInput || args->scalarInputCount < 1u)
        return kIOReturnBadArgument;

    const uint64_t slot_id     = args->scalarInput[0];
    const uint64_t exp_gen     = (args->scalarInputCount >= 2u) ? args->scalarInput[1] : 0ULL;
    const uint64_t client_caps = (args->scalarInputCount >= 3u) ? args->scalarInput[2] : 0ULL;

    kpi_IOLockLock(st->buf_lock);
    kpi_IOLockLock(st->lock);
    if (st->closed || st->client_opened) {
        const bool already = st->client_opened;
        kpi_IOLockUnlock(st->lock);
        kpi_IOLockUnlock(st->buf_lock);
        return already ? kIOReturnExclusiveAccess : kIOReturnNotOpen;
    }
    kpi_IOLockUnlock(st->lock);

    const uint32_t cid = transport::alloc_client_id();
    struct kmtl_req_hdr req{};
    struct kmtl_resp_hdr resp{};
    kmtl_init_req(&req, KMTL_OP_CLIENT_OPEN, cid, client_caps, slot_id, exp_gen);
    const IOReturn rc = transport::submit_rpc(&req, nullptr, 0u, &resp, nullptr, 0u);
    if (rc != kIOReturnSuccess || resp.status != KMTL_OK) {
        kpi_IOLockUnlock(st->buf_lock);
        return (rc != kIOReturnSuccess) ? rc : kIOReturnIOError;
    }

    kpi_IOLockLock(st->lock);
    st->client_id     = cid;
    st->slot_id       = static_cast<uint32_t>(resp.arg0);
    st->slot_gen      = static_cast<uint32_t>(resp.arg1);
    st->client_opened = true;
    kpi_IOLockUnlock(st->lock);
    kpi_IOLockUnlock(st->buf_lock);

    if (args->scalarOutput && args->scalarOutputCount >= 2u) {
        args->scalarOutput[0]   = resp.arg0;
        args->scalarOutput[1]   = resp.arg1;
        args->scalarOutputCount = 2u;
    }
    return kIOReturnSuccess;
}

IOReturn handle_wait_topology(UcState *st, IOExternalMethodArguments *args) noexcept {
    if (kpi_current_task() != st->task)
        return kIOReturnNotPermitted;
    if (!args->scalarInput || args->scalarInputCount < 2u ||
        !args->scalarOutput || args->scalarOutputCount < 2u)
        return kIOReturnBadArgument;

    const uint64_t seen_epoch = args->scalarInput[0];
    uint64_t timeout_ms       = args->scalarInput[1];
    if (timeout_ms > 5000ULL)
        timeout_ms = 5000ULL;

    uint64_t cur_epoch = transport::topology_epoch();
    if (cur_epoch <= seen_epoch && timeout_ms > 0ULL) {
        const uint64_t deadline = deadline_after_ms(static_cast<uint32_t>(timeout_ms));
        kpi_IOLockLock(st->lock);
        if (!st->closed) {
            (void)kpi_IOLockSleepDeadline(st->lock, &st->closed, deadline, kThreadAbortSafe);
        }
        const bool closed = st->closed;
        kpi_IOLockUnlock(st->lock);
        if (closed)
            return kIOReturnNotOpen;
        cur_epoch = transport::topology_epoch();
    }

    args->scalarOutput[0]   = cur_epoch;
    args->scalarOutput[1]   = transport::active_devices();
    args->scalarOutputCount = 2u;
    return (cur_epoch > seen_epoch) ? kIOReturnSuccess : kIOReturnTimeout;
}

IOReturn handle_map_completion(UcState *st, IOExternalMethodArguments *args) noexcept {
    if (kpi_current_task() != st->task)
        return kIOReturnNotPermitted;
    if (st->open_type == KMTL_UC_TYPE_CONTROL)
        return kIOReturnNotPermitted;
    if (!args->scalarOutput || args->scalarOutputCount < 2u)
        return kIOReturnBadArgument;

    kpi_IOLockLock(st->buf_lock);
    kpi_IOLockLock(st->lock);
    if (st->closed || !st->client_opened) {
        kpi_IOLockUnlock(st->lock);
        kpi_IOLockUnlock(st->buf_lock);
        return kIOReturnNotOpen;
    }
    if (st->comp_map) {
        args->scalarOutput[0] = kpi_IOMemoryMap_getVirtualAddress(st->comp_map);
        args->scalarOutput[1] = kpi_IOMemoryMap_getLength(st->comp_map);
        if (args->scalarOutputCount >= 3u) {
            args->scalarOutput[2]   = st->comp_slots;
            args->scalarOutputCount = 3u;
        } else {
            args->scalarOutputCount = 2u;
        }
        kpi_IOLockUnlock(st->lock);
        kpi_IOLockUnlock(st->buf_lock);
        return kIOReturnSuccess;
    }
    kpi_IOLockUnlock(st->lock);

    const IOReturn rc = ensure_completion_desc(st);
    if (rc != kIOReturnSuccess) {
        kpi_IOLockUnlock(st->buf_lock);
        return rc;
    }

    IOMemoryMap *map = kpi_IOMemoryDescriptor_createMappingInTask(
        st->comp_desc, st->task, 0ULL, kIOMapAnywhere | kIOMapReadOnly | kIOMapCopybackCache,
        0ULL, 0ULL);
    if (!map) {
        kpi_IOLockUnlock(st->buf_lock);
        return kIOReturnVMError;
    }

    kpi_IOLockLock(st->lock);
    if (st->closed) {
        kpi_IOLockUnlock(st->lock);
        kpi_IOMemoryMap_unmap(map);
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(map));
        kpi_IOLockUnlock(st->buf_lock);
        return kIOReturnNotOpen;
    }
    st->comp_map          = map;
    args->scalarOutput[0] = kpi_IOMemoryMap_getVirtualAddress(map);
    args->scalarOutput[1] = kpi_IOMemoryMap_getLength(map);
    if (args->scalarOutputCount >= 3u) {
        args->scalarOutput[2]   = st->comp_slots;
        args->scalarOutputCount = 3u;
    } else {
        args->scalarOutputCount = 2u;
    }
    kpi_IOLockUnlock(st->lock);
    kpi_IOLockUnlock(st->buf_lock);
    return kIOReturnSuccess;
}

IOReturn handle_mark_iosurface_dirty(UcState *st, IOExternalMethodArguments *args) noexcept {
    if (kpi_current_task() != st->task)
        return kIOReturnNotPermitted;
    if (st->open_type == KMTL_UC_TYPE_CONTROL)
        return kIOReturnNotPermitted;
    if (!pageoff::is_enabled())
        return kIOReturnUnsupported;
    if (!args->structureInput || args->structureInputSize != sizeof(struct kmtl_iosurface_dirty_req))
        return kIOReturnBadArgument;

    kpi_IOLockLock(st->lock);
    const bool ok = !st->closed && st->client_opened;
    if (ok)
        ++st->active_rpcs;
    kpi_IOLockUnlock(st->lock);
    if (!ok)
        return kIOReturnNotOpen;

    struct kmtl_iosurface_dirty_req dreq{};
    mem_copy(&dreq, args->structureInput, sizeof(dreq));

    uint32_t new_seed = 0u;
    uint64_t dirty_gen = 0ULL;
    const IOReturn ret = pageoff::mark_surface_dirty(st->task, dreq, &new_seed, &dirty_gen);
    if (ret == kIOReturnSuccess && args->scalarOutput) {
        if (args->scalarOutputCount >= 2u) {
            args->scalarOutput[0]   = new_seed;
            args->scalarOutput[1]   = dirty_gen;
            args->scalarOutputCount = 2u;
        } else if (args->scalarOutputCount >= 1u) {
            args->scalarOutput[0]   = new_seed;
            args->scalarOutputCount = 1u;
        }
    }

    kpi_IOLockLock(st->lock);
    if (st->active_rpcs > 0u)
        --st->active_rpcs;
    if (st->active_rpcs == 0u && st->closed)
        kpi_IOLockWakeup(st->lock, &st->active_rpcs, false);
    kpi_IOLockUnlock(st->lock);
    return ret;
}

IOReturn handle_get_pageoff_stats(UcState *st, IOExternalMethodArguments *args) noexcept {
    if (kpi_current_task() != st->task)
        return kIOReturnNotPermitted;
    struct kmtl_pageoff_stats stats{};
    pageoff::get_stats(&stats);

    if (args->structureOutput && args->structureOutputSize >= sizeof(stats)) {
        mem_copy(args->structureOutput, &stats, sizeof(stats));
        args->structureOutputSize = sizeof(stats);
    }
    if (args->scalarOutput && args->scalarOutputCount >= 1u) {
        args->scalarOutput[0]   = stats.enabled;
        args->scalarOutputCount = 1u;
    }
    return kIOReturnSuccess;
}

IOReturn handle_gl_surface_external_method(UcState *st, uint32_t selector,
                                           IOExternalMethodArguments *args) noexcept {
    if (kpi_current_task() != st->task)
        return kIOReturnNotPermitted;

    switch (selector) {
    case gl_surface::kSelCreateSurface: {
        if (!args->scalarInput || args->scalarInputCount < 2u)
            return kIOReturnBadArgument;
        const uint32_t sid  = static_cast<uint32_t>(args->scalarInput[0]);
        const uint32_t mode = static_cast<uint32_t>(args->scalarInput[1]);
        if (sid == 0u)
            return kIOReturnBadArgument;
        /* Hold st->lock across closed check, registry update, and old-sid cleanup
         * (lock order st->lock -> gl_surface::g_lock, matching close_client). */
        kpi_IOLockLock(st->lock);
        const IOReturn rc = gl_surface::attach_client_surface_locked(
            st->closed, st->task, &st->gl_surface_id, sid, mode,
            gl_surface::create_or_update, gl_surface::destroy);
        kpi_IOLockUnlock(st->lock);
        return rc;
    }
    case gl_surface::kSelSetSurfaceScale:
        return kIOReturnSuccess;
    case gl_surface::kSelSetFramebufferShape:
    case gl_surface::kSelSetFramebufferShapeBacking: {
        kpi_IOLockLock(st->lock);
        const uint32_t sid = st->gl_surface_id;
        kpi_IOLockUnlock(st->lock);
        if (sid == 0u)
            return kIOReturnNotOpen;
        uint32_t w = 1u;
        uint32_t h = 1u;
        if (!gl_surface::parse_device_region_size(args->structureInput,
                                                  args->structureInputSize, &w, &h))
            return kIOReturnBadArgument;
        return gl_surface::set_shape(st->task, sid, w, h) ? kIOReturnSuccess : kIOReturnNotFound;
    }
    case gl_surface::kSelSurfaceControl: {
        if (!args->scalarInput || args->scalarInputCount < 2u)
            return kIOReturnBadArgument;
        const uint32_t cmd = static_cast<uint32_t>(args->scalarInput[0]);
        const uint32_t arg = static_cast<uint32_t>(args->scalarInput[1]);
        if (cmd == gl_surface::kControlGetIOSurfaceMachPort) {
            if (!args->scalarOutput || args->scalarOutputCount < 1u)
                return kIOReturnBadArgument;
            kpi_IOLockLock(st->lock);
            const uint32_t sid = st->closed ? 0u : st->gl_surface_id;
            kpi_IOLockUnlock(st->lock);
            return gl_surface::control_get_iosurface_mach_port(
                st->task, sid, arg, args->scalarOutput, &args->scalarOutputCount,
                gl_surface::copy_iosurface_port);
        }
        if (args->scalarOutput && args->scalarOutputCount >= 1u) {
            args->scalarOutput[0]   = 0ULL;
            args->scalarOutputCount = 1u;
        }
        return kIOReturnSuccess;
    }
    default:
        /* Accept read/write lock, unlock, wait, and flush surface selectors cleanly. */
        if (selector >= 10u && selector <= 15u)
            return kIOReturnSuccess;
        return kIOReturnUnsupported;
    }
}

IOReturn handle_gl_surface_op(UcState *st, IOExternalMethodArguments *args) noexcept {
    if (kpi_current_task() != st->task)
        return kIOReturnNotPermitted;
    if (!args->scalarInput || args->scalarInputCount < 2u)
        return kIOReturnBadArgument;

    const uint32_t op  = static_cast<uint32_t>(args->scalarInput[0]);
    const uint32_t sid = static_cast<uint32_t>(args->scalarInput[1]);
    if (sid == 0u)
        return kIOReturnBadArgument;

    if (op == KMTL_GL_SURF_OP_QUERY) {
        uint32_t w = 0u;
        uint32_t h = 0u;
        uint32_t mode = 0u;
        const bool found = gl_surface::query(st->task, sid, &w, &h, &mode);
        if (args->scalarOutput && args->scalarOutputCount >= 4u) {
            args->scalarOutput[0]   = w;
            args->scalarOutput[1]   = h;
            args->scalarOutput[2]   = mode;
            args->scalarOutput[3]   = found ? 1ULL : 0ULL;
            args->scalarOutputCount = 4u;
        }
        return kIOReturnSuccess;
    }
    if (op == KMTL_GL_SURF_OP_BIND_IOSURFACE) {
        if (args->scalarInputCount < 4u)
            return kIOReturnBadArgument;
        const uint32_t idx        = static_cast<uint32_t>(args->scalarInput[2]);
        const uint32_t iosurf_id  = static_cast<uint32_t>(args->scalarInput[3]);
        const bool ok = gl_surface::bind_iosurface(st->task, sid, idx, iosurf_id);
        if (args->scalarOutput && args->scalarOutputCount >= 1u) {
            args->scalarOutput[0]   = ok ? 1ULL : 0ULL;
            args->scalarOutputCount = 1u;
        }
        return ok ? kIOReturnSuccess : kIOReturnNotFound;
    }
    if (op == KMTL_GL_SURF_OP_CLEAR) {
        (void)gl_surface::clear_iosurfaces(st->task, sid);
        return kIOReturnSuccess;
    }
    return kIOReturnBadArgument;
}

IOReturn handle_create_guest_buffer(UcState *st, IOExternalMethodArguments *args) noexcept {
    if (kpi_current_task() != st->task)
        return kIOReturnNotPermitted;
    if (st->open_type == KMTL_UC_TYPE_CONTROL)
        return kIOReturnNotPermitted;
    if (!args->structureInput || args->structureInputSize != sizeof(struct kmtl_uc_create_guest_buf_req) ||
        !args->structureOutput || args->structureOutputSize < sizeof(struct kmtl_resp_hdr))
        return kIOReturnBadArgument;

    struct kmtl_uc_create_guest_buf_req ureq{};
    mem_copy(&ureq, args->structureInput, sizeof(ureq));
    if (ureq.flags != 0u || ureq.reserved != 0u)
        return kIOReturnBadArgument;

    const uint32_t sm = static_cast<uint32_t>((ureq.options & KMTL_RESOURCE_STORAGE_MODE_MASK) >>
                                              KMTL_RESOURCE_STORAGE_MODE_SHIFT);
    if (sm == KMTL_STORAGE_MODE_PRIVATE || sm == KMTL_STORAGE_MODE_MEMORYLESS)
        return kIOReturnBadArgument;

    GuestPagesSpan span{};
    if (!compute_guest_pages_span(ureq.user_addr, ureq.length, kHostPageSize, &span))
        return kIOReturnBadArgument;

    kpi_IOLockLock(st->buf_lock);
    kpi_IOLockLock(st->lock);
    const bool ok = !st->closed && st->client_opened;
    const uint32_t cid = st->client_id;
    const bool quota_ok = (span.aligned_len <= kMaxGuestPinnedBytesPerClient &&
                           st->pinned_bytes <= kMaxGuestPinnedBytesPerClient - span.aligned_len);
    if (ok && quota_ok)
        ++st->active_rpcs;
    kpi_IOLockUnlock(st->lock);

    if (!ok) {
        kpi_IOLockUnlock(st->buf_lock);
        return kIOReturnNotOpen;
    }
    if (!quota_ok) {
        kpi_IOLockUnlock(st->buf_lock);
        return kIOReturnNoMemory;
    }

    IOReturn ret = kIOReturnSuccess;
    struct kmtl_resp_hdr resp{};
    struct kmtl_gpu_address_resp va_resp{};
    const bool want_va = (args->structureOutputSize >= sizeof(resp) + sizeof(va_resp));
    IOMemoryDescriptor *desc = kpi_IOMemoryDescriptor_withAddressRange(
        span.aligned_addr, span.aligned_len, kIODirectionInOut, st->task);
    bool prepared = false;
    uint8_t *payload = nullptr;
    size_t payload_cap = 0u;
    bool recorded = false;
    bool quarantine_desc = false;

    if (!desc) {
        ret = kIOReturnVMError;
    } else if (kpi_IOGeneralMemoryDescriptor_prepare(desc, kIODirectionInOut) != kIOReturnSuccess) {
        ret = kIOReturnVMError;
    } else {
        prepared = true;
        uint32_t max_pages = static_cast<uint32_t>(span.aligned_len / kHostPageSize);
        if (max_pages > KMTL_MAX_GUEST_DMABUF_EXTENTS)
            max_pages = KMTL_MAX_GUEST_DMABUF_EXTENTS;
        uint32_t ext_cap = (max_pages < 64u) ? max_pages : 64u;
        payload_cap = sizeof(struct kmtl_create_buffer_guest_pages_req) +
                      static_cast<size_t>(ext_cap) * sizeof(struct kmtl_gpa_extent);
        payload = static_cast<uint8_t *>(kpi_IOMallocData(payload_cap));
        if (!payload) {
            ret = kIOReturnNoMemory;
        } else {
            uint32_t ext_count = 0u;
            uint64_t off = 0ULL;
            while (off < span.aligned_len) {
                uint64_t seg_len = 0ULL;
                const uint64_t seg_pa = kpi_IOGeneralMemoryDescriptor_getPhysicalSegment(
                    desc, off, &seg_len, kIOMemoryMapperNone);
                if (seg_pa == 0ULL || seg_len == 0ULL) {
                    ret = kIOReturnVMError;
                    break;
                }
                if (seg_len > span.aligned_len - off)
                    seg_len = span.aligned_len - off;
                auto *exts = reinterpret_cast<struct kmtl_gpa_extent *>(
                    payload + sizeof(struct kmtl_create_buffer_guest_pages_req));
                if (ext_count == ext_cap &&
                    !(ext_count > 0u &&
                      exts[ext_count - 1u].gpa + exts[ext_count - 1u].len == seg_pa)) {
                    if (ext_cap >= KMTL_MAX_GUEST_DMABUF_EXTENTS) {
                        ret = kIOReturnNoResources;
                        break;
                    }
                    uint32_t next_cap = ext_cap * 2u;
                    if (next_cap > KMTL_MAX_GUEST_DMABUF_EXTENTS)
                        next_cap = KMTL_MAX_GUEST_DMABUF_EXTENTS;
                    size_t next_bytes = sizeof(struct kmtl_create_buffer_guest_pages_req) +
                                        static_cast<size_t>(next_cap) * sizeof(struct kmtl_gpa_extent);
                    auto *grown = static_cast<uint8_t *>(kpi_IOMallocData(next_bytes));
                    if (!grown) {
                        ret = kIOReturnNoMemory;
                        break;
                    }
                    mem_copy(grown, payload,
                             sizeof(struct kmtl_create_buffer_guest_pages_req) +
                             static_cast<size_t>(ext_count) * sizeof(struct kmtl_gpa_extent));
                    kpi_IOFreeData(payload, payload_cap);
                    payload = grown;
                    payload_cap = next_bytes;
                    ext_cap = next_cap;
                    exts = reinterpret_cast<struct kmtl_gpa_extent *>(
                        payload + sizeof(struct kmtl_create_buffer_guest_pages_req));
                }
                if (!append_or_coalesce_gpa_extent(exts, &ext_count, ext_cap,
                                                   seg_pa, seg_len, kHostPageSize)) {
                    ret = kIOReturnBadArgument;
                    break;
                }
                off += seg_len;
            }

            if (ret == kIOReturnSuccess) {
                struct kmtl_create_buffer_guest_pages_req greq{};
                greq.length       = ureq.length;
                greq.options      = ureq.options;
                greq.page_size    = static_cast<uint32_t>(kHostPageSize);
                greq.extent_count = ext_count;
                greq.page_offset  = span.page_offset;
                greq.reserved     = 0u;
                mem_copy(payload, &greq, sizeof(greq));

                const uint32_t req_bytes = static_cast<uint32_t>(
                    sizeof(greq) + static_cast<size_t>(ext_count) * sizeof(struct kmtl_gpa_extent));
                struct kmtl_req_hdr req{};
                kmtl_init_req(&req, KMTL_OP_CREATE_BUFFER_GUEST_PAGES, cid);
                bool submitted = false;
                ret = transport::submit_rpc(&req, payload, req_bytes, &resp,
                                            want_va ? &va_resp : nullptr,
                                            want_va ? static_cast<uint32_t>(sizeof(va_resp)) : 0u,
                                            &submitted);
                if (guest_pin_create_needs_quarantine(ret, submitted)) {
                    quarantine_desc = true;
                } else if (ret == kIOReturnSuccess && resp.status == KMTL_OK) {
                    if (resp.handle != 0ULL && resp.arg0 == KMTL_SHM_OFFSET_NONE) {
                        kpi_IOLockLock(st->lock);
                        recorded = record_buf_locked(st, resp.handle, KMTL_SHM_OFFSET_NONE,
                                                     span.aligned_len, desc, true);
                        kpi_IOLockUnlock(st->lock);
                    }
                    if (!recorded) {
                        if (guest_pin_create_needs_rollback(resp.handle)) {
                            struct kmtl_req_hdr rb{};
                            struct kmtl_resp_hdr rb_resp{};
                            kmtl_init_req(&rb, KMTL_OP_DESTROY_BUFFER, cid, resp.handle);
                            const IOReturn rb_rc = transport::submit_rpc(
                                &rb, nullptr, 0u, &rb_resp, nullptr, 0u);
                            if (!guest_pin_destroy_confirmed(rb_rc, rb_resp.status))
                                quarantine_desc = true;
                        }
                        ret = (resp.handle != 0ULL) ? kIOReturnNoMemory : kIOReturnBadArgument;
                    }
                }
            }
        }
    }

    if (payload)
        kpi_IOFreeData(payload, payload_cap);
    if (!recorded && desc) {
        if (quarantine_desc) {
            kpi_IOLockLock(st->lock);
            quarantine_desc_locked(st, desc, span.aligned_len, /*add_quota=*/true);
            kpi_IOLockUnlock(st->lock);
        } else {
            if (prepared)
                (void)kpi_IOGeneralMemoryDescriptor_complete(desc, kIODirectionInOut);
            kpi_OSObject_release(reinterpret_cast<const OSObject *>(desc));
        }
    }

    if (ret == kIOReturnSuccess) {
        mem_copy(args->structureOutput, &resp, sizeof(resp));
        if (want_va) {
            mem_copy(static_cast<uint8_t *>(args->structureOutput) + sizeof(resp),
                     &va_resp, sizeof(va_resp));
            args->structureOutputSize = sizeof(resp) + sizeof(va_resp);
        } else {
            args->structureOutputSize = sizeof(resp);
        }
    }

    kpi_IOLockUnlock(st->buf_lock);

    kpi_IOLockLock(st->lock);
    if (st->active_rpcs > 0u)
        --st->active_rpcs;
    if (st->active_rpcs == 0u && st->closed)
        kpi_IOLockWakeup(st->lock, &st->active_rpcs, false);
    kpi_IOLockUnlock(st->lock);
    return ret;
}

IOReturn uc_externalMethod(void *self, uint32_t selector, IOExternalMethodArguments *args,
                           IOExternalMethodDispatch *, OSObject *, void *) noexcept {
    if (!args)
        return kIOReturnBadArgument;
    auto *st = uc_state(self);
    if (!st->lock || !st->buf_lock)
        return kIOReturnNotReady;

    if (st->open_type == KMTL_UC_TYPE_GL_SURFACE)
        return handle_gl_surface_external_method(st, selector, args);

    switch (normalize_uc_selector(selector)) {
    case KMTL_UC_SELECTOR_RPC:                 return handle_rpc(st, args);
    case KMTL_UC_SELECTOR_MAP_BUFFER:          return handle_map_buffer(st, args);
    case KMTL_UC_SELECTOR_UNMAP_BUFFER:        return handle_unmap_buffer(st, args);
    case KMTL_UC_SELECTOR_OPEN_SLOT:           return handle_open_slot(st, args);
    case KMTL_UC_SELECTOR_WAIT_TOPOLOGY:       return handle_wait_topology(st, args);
    case KMTL_UC_SELECTOR_MAP_COMPLETION:      return handle_map_completion(st, args);
    case KMTL_UC_SELECTOR_MARK_IOSURFACE_DIRTY: return handle_mark_iosurface_dirty(st, args);
    case KMTL_UC_SELECTOR_GET_PAGEOFF_STATS:   return handle_get_pageoff_stats(st, args);
    case KMTL_UC_SELECTOR_GL_SURFACE_OP:       return handle_gl_surface_op(st, args);
    case KMTL_UC_SELECTOR_CREATE_GUEST_BUFFER: return handle_create_guest_buffer(st, args);
    default:                                   return kIOReturnUnsupported;
    }
}

IOReturn uc_clientMemoryForType(void *, uint32_t type, IOOptionBits *,
                                IOMemoryDescriptor **memory) noexcept {
    return reject_client_memory_for_type(type, memory);
}

void strip_vulkan_suffix(char *s) noexcept {
    static constexpr char kSuffix[] = " (Vulkan)";
    static constexpr size_t kSuffixLen = sizeof(kSuffix) - 1u;
    const size_t len = str_len(s);
    if (len <= kSuffixLen)
        return;
    bool match = true;
    for (size_t i = 0u; i < kSuffixLen; ++i) {
        if (s[len - kSuffixLen + i] != kSuffix[i]) {
            match = false;
            break;
        }
    }
    if (match)
        s[len - kSuffixLen] = '\0';
}

uint32_t read_chosen_gpu_cores() noexcept {
    IORegistryEntry *chosen = kpi_IOBSDRegistryEntryForDeviceTree("/chosen");
    if (!chosen)
        return 0u;
    OSObject *prop = kpi_IORegistryEntry_copyProperty(chosen, "kido-gpu-cores");
    kpi_OSObject_release(reinterpret_cast<const OSObject *>(chosen));
    if (!prop)
        return 0u;

    uint32_t cores = 0u;
    auto *data = reinterpret_cast<OSData *>(
        kpi_OSMetaClassBase_metaCast(reinterpret_cast<const OSMetaClassBase *>(prop), "OSData"));
    if (data && kpi_OSData_getLength(data) >= sizeof(uint32_t)) {
        const void *bytes = kpi_OSData_getBytesNoCopy(data);
        if (bytes)
            mem_copy(&cores, bytes, sizeof(cores));
    }
    kpi_OSObject_release(prop);
    return cores;
}

void publish_accelerator_properties(IOService *svc) noexcept {
    char model_buf[128];
    str_copy(model_buf, "Kido VirtioMetal GPU", sizeof(model_buf));
    const auto &cfg = transport::device_config();
    uint64_t working_set = cfg.recommended_max_working_set_size
        ? cfg.recommended_max_working_set_size : transport::shm_length();

    struct kmtl_req_hdr req{};
    struct kmtl_resp_hdr resp{};
    struct kmtl_device_info info{};
    kmtl_init_req(&req, KMTL_OP_GET_DEVICE_INFO, 0u);
    if (transport::submit_rpc(&req, nullptr, 0u, &resp, &info, sizeof(info)) == kIOReturnSuccess &&
        resp.status == KMTL_OK && resp.extra_len >= sizeof(info)) {
        info.name[sizeof(info.name) - 1u] = '\0';
        if (info.name[0] != '\0') {
            str_copy(model_buf, info.name, sizeof(model_buf));
            strip_vulkan_suffix(model_buf);
        }
        if (info.recommended_max_working_set_size != 0ULL)
            working_set = info.recommended_max_working_set_size;
    }

    char plugin_name[64];
    str_copy(plugin_name, "KidoVirtioMetal", sizeof(plugin_name));
    char boot_plugin[64];
    mem_zero(boot_plugin, sizeof(boot_plugin));
    if (kpi_PE_parse_boot_argn("kido_metal_plugin", boot_plugin, sizeof(boot_plugin) - 1u) &&
        boot_plugin[0] != '\0') {
        str_copy(plugin_name, boot_plugin, sizeof(plugin_name));
    }

    auto *entry = reinterpret_cast<IORegistryEntry *>(svc);
    kpi_IORegistryEntry_setName(entry, "VirtioMetalDevice", nullptr);
    kpi_IORegistryEntry_setPropStr(entry, "IOClass", "VirtioMetalDevice");
    kpi_IORegistryEntry_setPropStr(entry, "IOMatchCategory", "IOAccelerator");
    kpi_IORegistryEntry_setPropStr(entry, "IOUserClientClass", "VirtioMetalUserClient");
    kpi_IORegistryEntry_setPropStr(entry, "MetalPluginName", plugin_name);
    kpi_IORegistryEntry_setPropStr(entry, "MetalPluginClassName", "KidoVirtioMTLDevice");
    kpi_IORegistryEntry_setPropU64(entry, "IOAccelRevision", 2ULL, 32u);
    kpi_IORegistryEntry_setPropU64(entry, "IOAcceleratorTypes", 1ULL, 32u);
    kpi_IORegistryEntry_setPropBool(entry, "KidoVirtioMsixEnabled", transport::msix_enabled());

    const uint32_t gpu_cores = read_chosen_gpu_cores();
    if (gpu_cores > 0u) {
        kpi_IORegistryEntry_setPropU64(entry, "GPUCoreCount", gpu_cores, 32u);
        kpi_IORegistryEntry_setPropU64(entry, "gpu-core-count", gpu_cores, 32u);
    }

    uint32_t force_pci_gpu = 0u;
    if (!kpi_PE_parse_boot_argn("kido_gpu_pci", &force_pci_gpu, sizeof(force_pci_gpu)) ||
        force_pci_gpu == 0u) {
        /* Enables SPDisplaysReporter Displays: section while preserving MTLDevice.name. */
        kpi_IORegistryEntry_setPropStr(entry, "device_type", "sgx");
    }

    kpi_IORegistryEntry_setPropStr(entry, "model", model_buf);
    kpi_IORegistryEntry_setPropU64(entry, "VRAM,totalMB",
                                   working_set ? (working_set >> 20) : 256ULL, 32u);

    /* AppleMetalOpenGLRenderer emits proprietary GLIR shaders rather than Metal AIR;
     * default legacy OpenGL to GLRendererFloat unless explicitly opted in. */
    uint32_t gl_metal = 0u;
    if (kpi_PE_parse_boot_argn("kido_opengl_metal", &gl_metal, sizeof(gl_metal)) &&
        gl_metal != 0u) {
        kpi_IORegistryEntry_setPropStr(entry, "IOGLBundleName", "AppleMetalOpenGLRenderer");
    }

    if (OSDictionary *perf = kpi_OSDictionary_withCapacity(6u)) {
        auto put_u64 = [perf](const char *key, uint64_t val) noexcept {
            if (OSNumber *n = kpi_OSNumber_withNumber(val, 64u)) {
                kpi_OSDictionary_setObject(perf, key, reinterpret_cast<const OSMetaClassBase *>(n));
                kpi_OSObject_release(reinterpret_cast<const OSObject *>(n));
            }
        };
        put_u64("Device Utilization %", 0ULL);
        put_u64("Renderer Utilization %", 0ULL);
        put_u64("Tiler Utilization %", 0ULL);
        put_u64("In use system memory", 0ULL);
        put_u64("Alloc system memory", 0ULL);
        put_u64("In use system memory (driver)", 0ULL);
        kpi_IORegistryEntry_setPropObj(entry, "PerformanceStatistics",
                                       reinterpret_cast<OSObject *>(perf));
        kpi_OSObject_release(reinterpret_cast<const OSObject *>(perf));
    }
}

} // namespace

bool register_accelerator() noexcept { return g_svc_instance != nullptr; }
IOService *service() noexcept { return g_svc_instance; }

} // namespace kido_vma2::accel

class VirtioMetalUserClient : public IOUserClient {
    OSDeclareDefaultStructors(VirtioMetalUserClient)
public:
    kido_vma2::accel::UcState state_{};

    bool initWithTask(task_t owningTask, void *securityToken, UInt32 type,
                      OSDictionary *properties) override;
    IOReturn clientClose(void) override;
    void free(void) override;
    IOReturn externalMethod(uint32_t selector, IOExternalMethodArguments *arguments,
                            IOExternalMethodDispatch *dispatch = nullptr,
                            OSObject *target = nullptr, void *reference = nullptr) override;
    IOReturn clientMemoryForType(UInt32 type, IOOptionBits *options,
                                 IOMemoryDescriptor **memory) override;
};

class VirtioMetalDevice : public IOAccelerator {
    OSDeclareDefaultStructors(VirtioMetalDevice)
public:
    bool start(IOService *provider) override;
    IOReturn newUserClient(task_t owningTask, void *securityID, UInt32 type,
                           OSDictionary *properties, IOUserClient **handler) override;
    IOReturn newUserClient(task_t owningTask, void *securityID, UInt32 type,
                           IOUserClient **handler) override;
};

OSDefineMetaClassAndStructors(VirtioMetalUserClient, IOUserClient)
OSDefineMetaClassAndStructors(VirtioMetalDevice, IOAccelerator)

namespace kido_vma2::accel {
namespace {
UcState *uc_state(void *self) noexcept {
    return &static_cast<VirtioMetalUserClient *>(self)->state_;
}
} // namespace
} // namespace kido_vma2::accel

bool VirtioMetalUserClient::initWithTask(task_t owningTask, void *securityToken,
                                         UInt32 type, OSDictionary *properties) {
    if (!IOUserClient::initWithTask(owningTask, securityToken, type, properties))
        return false;
    return kido_vma2::accel::init_uc_state(&state_, owningTask, type);
}

IOReturn VirtioMetalUserClient::clientClose(void) {
    return kido_vma2::accel::uc_clientClose(this);
}

void VirtioMetalUserClient::free(void) {
    kido_vma2::accel::close_client(&state_);
    if (state_.lock) {
        kido_vma2::kpi_IOLockFree(state_.lock);
        state_.lock = nullptr;
    }
    if (state_.buf_lock) {
        kido_vma2::kpi_IOLockFree(state_.buf_lock);
        state_.buf_lock = nullptr;
    }
    IOUserClient::free();
}

IOReturn VirtioMetalUserClient::externalMethod(uint32_t selector,
                                               IOExternalMethodArguments *arguments,
                                               IOExternalMethodDispatch *dispatch,
                                               OSObject *target, void *reference) {
    return kido_vma2::accel::uc_externalMethod(this, selector, arguments, dispatch, target, reference);
}

IOReturn VirtioMetalUserClient::clientMemoryForType(UInt32 type, IOOptionBits *options,
                                                    IOMemoryDescriptor **memory) {
    return kido_vma2::accel::uc_clientMemoryForType(this, type, options, memory);
}

bool VirtioMetalDevice::start(IOService *provider) {
    if (!IOAccelerator::start(provider))
        return false;

    uint32_t disabled = 0u;
    if (kido_vma2::kpi_PE_parse_boot_argn("kido_no_virtiometal", &disabled, sizeof(disabled)) &&
        disabled != 0u) {
        IOLog("[kido:virtiometal] disabled via boot-arg\n");
        return false;
    }

    auto *pci = OSDynamicCast(IOPCIDevice, provider);
    if (!pci || !kido_vma2::transport::attach_pci_device(pci))
        return false;

    kido_vma2::accel::publish_accelerator_properties(this);
    if (!kido_vma2::accel::g_quar_lock)
        kido_vma2::accel::g_quar_lock = kido_vma2::kpi_IOLockAlloc();
    kido_vma2::gl_surface::init();
    const bool pageoff_ready = kido_vma2::pageoff::init(this);
    setProperty("KidoIOSurfacePageOffEnabled", pageoff_ready);

    kido_vma2::accel::g_svc_instance = this;
    registerService();
    IOLog("[kido:virtiometal] IOAccelerator started (MetalPluginName=KidoVirtioMetal)\n");

    if ((kido_vma2::transport::device_config().flags & KMTL_FEAT_DISPLAY) != 0u) {
        (void)kido_vma2::mfb::register_framebuffer(this);
    } else {
        IOLog("[kido:virtiometal] KMTL_FEAT_DISPLAY not advertised; skipping IOMobileFramebuffer\n");
    }
    return true;
}

IOReturn VirtioMetalDevice::newUserClient(task_t owningTask, void *securityID,
                                          UInt32 type, OSDictionary *properties,
                                          IOUserClient **handler) {
    if (!handler)
        return kIOReturnBadArgument;
    auto *uc = OSTypeAlloc(VirtioMetalUserClient);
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

IOReturn VirtioMetalDevice::newUserClient(task_t owningTask, void *securityID,
                                          UInt32 type, IOUserClient **handler) {
    return newUserClient(owningTask, securityID, type, nullptr, handler);
}
