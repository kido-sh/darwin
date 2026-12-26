/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Darwin IOKit ABI between IOVirtIONPUUserClient (VirtioNPU.kext)
 * and userspace clients (libknpu / knpu-info).
 *
 * All wire structures are 8-byte aligned with zero implicit padding.
 * Inline validation helpers are shared directly by the kernel driver and
 * userspace unit tests.
 */
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "knpu_proto.h"

#ifdef __cplusplus
extern "C" {
#endif

/* ---- IOKit Registry & UserClient Identifiers ---- */

#define KNPU_IOKIT_SERVICE_NAME "IOVirtIONPU"
#define KNPU_IOKIT_UC_CLASS     "IOVirtIONPUUserClient"
#define KNPU_KEXT_BUNDLE_ID     "sh.kido.driver.virtionpu"

/* ---- IOServiceOpen Connection Types ---- */

enum knpu_uc_open_type {
  KNPU_UC_TYPE_DEFAULT = 0, /* Full NPU session with SHM + inference */
  KNPU_UC_TYPE_CONTROL = 1, /* Read-only capability & telemetry inspection */
};

/* ---- IOUserClient externalMethod Selectors ---- */

enum knpu_uc_selector {
  KNPU_UC_SEL_GET_DEVICE_INFO = 0,
  KNPU_UC_SEL_SUBMIT_SYNC     = 1,
  KNPU_UC_SEL_SUBMIT_ASYNC    = 2,
  KNPU_UC_SEL_POLL_COMPLETION = 3,
  KNPU_UC_SEL_COUNT           = 4,
};

/* ---- IOUserClient clientMemoryForType Regions ---- */

enum knpu_uc_mem_type {
  /*
   * Lockless SHM completion page (BAR4 offset 0, size = host_page_size).
   * Strictly mapped read-only + write-combine (Normal-NC on ARM64).
   */
  KNPU_UC_MEM_COMP_PAGE = 0,
  /*
   * Writable BAR4 data aperture (BAR4 offset host_page_size .. shm_length).
   * Mapped read-write + write-combine (Normal-NC on ARM64); page 0 is excluded
   * at the MMU level so userspace cannot corrupt the completion slot.
   */
  KNPU_UC_MEM_SHM_DATA  = 1,
};

/* ---- Device Info Flags ---- */

#define KNPU_UC_DEV_FLAG_IRQ       (1u << 0)
#define KNPU_UC_DEV_FLAG_INDIRECT  (1u << 1)
#define KNPU_UC_DEV_FLAG_COMP_PAGE (1u << 2)

/* ---- Validation Bounds ---- */

#define KNPU_MIN_PAGE_SIZE      4096u
#define KNPU_MAX_PAGE_SIZE      65536u
#define KNPU_UC_MAX_WAIT_MS     60000u
#define KNPU_UC_MAX_CAPS_OUT    4096u
#define KNPU_UC_MAX_IO_OUT      (KNPU_MAX_MODEL_IO * 2u * (uint32_t)sizeof(struct knpu_tensor_spec))
#define KNPU_UC_VALID_TBUF_FL   (KNPU_TBUF_DIR_H2D | KNPU_TBUF_DIR_D2H | KNPU_TBUF_DMA_PIN)
#define KNPU_UC_VALID_LOAD_FL   (KNPU_LOAD_FROM_SHM | KNPU_LOAD_INLINE)
#define KNPU_UC_VALID_INFER_FL  (KNPU_INFER_ASYNC)

/* ---- UserClient ABI Structs (8-byte aligned, zero implicit padding) ---- */

/* Input structure for KNPU_UC_SEL_SUBMIT_SYNC and KNPU_UC_SEL_SUBMIT_ASYNC (64 bytes). */
struct knpu_uc_call {
  struct knpu_req_hdr req;
  uint64_t in_ptr;
  uint32_t in_len;
  uint32_t out_cap;
  uint64_t out_ptr;
};

/* Output structure for KNPU_UC_SEL_GET_DEVICE_INFO (112 bytes). */
struct knpu_uc_dev_info {
  struct knpu_dev_cfg cfg;
  uint64_t shm_length;
  uint32_t host_page_size;
  uint32_t client_id;
  uint32_t max_queue_depth;
  uint32_t flags;
  uint64_t reserved;
};

/* Output structure for KNPU_UC_SEL_POLL_COMPLETION (72 bytes). */
struct knpu_uc_poll_out {
  struct knpu_comp_slot slot;
  int32_t wait_status;
  uint32_t flags;
};

/* ---- Shared Security & Bounds Validation Helpers ---- */

static inline bool
knpu_uc_is_valid_page_size(uint32_t pg_size)
{
  if (pg_size < KNPU_MIN_PAGE_SIZE || pg_size > KNPU_MAX_PAGE_SIZE) {
    return false;
  }
  return (pg_size & (pg_size - 1u)) == 0u;
}

static inline bool
knpu_uc_validate_bar4_aperture(uint64_t phys, uint64_t len, uint32_t pg_size)
{
  if (!knpu_uc_is_valid_page_size(pg_size)) {
    return false;
  }
  uint64_t pg = (uint64_t)pg_size;
  uint64_t mask = pg - 1u;
  if (phys == 0u || len < pg * 2u) {
    return false;
  }
  if ((phys & mask) != 0u || (len & mask) != 0u) {
    return false;
  }
  if (len > UINT64_MAX - phys) {
    return false;
  }
  return true;
}

static inline bool
knpu_uc_validate_comp_page(uint64_t phys, uint64_t shm_len, uint32_t pg_size)
{
  if (!knpu_uc_validate_bar4_aperture(phys, shm_len, pg_size)) {
    return false;
  }
  if ((uint64_t)sizeof(struct knpu_comp_slot) > (uint64_t)pg_size) {
    return false;
  }
  return true;
}

static inline bool
knpu_uc_validate_shm_range(uint64_t offset, uint64_t size,
                           uint64_t shm_len, uint32_t pg_size,
                           bool require_page_aligned)
{
  if (!knpu_uc_is_valid_page_size(pg_size)) {
    return false;
  }
  uint64_t pg = (uint64_t)pg_size;
  if (size == 0u || shm_len < pg * 2u) {
    return false;
  }
  /* Strictly forbid overlap with lockless completion page 0. */
  if (offset < pg || offset > shm_len) {
    return false;
  }
  /* Overflow-free end bound check. */
  if (size > shm_len - offset) {
    return false;
  }
  if (require_page_aligned) {
    uint64_t mask = pg - 1u;
    if ((offset & mask) != 0u || (size & mask) != 0u) {
      return false;
    }
  }
  return true;
}

static inline bool
knpu_uc_validate_opcode_bounds(uint32_t opcode, uint32_t in_len,
                               uint32_t out_cap, bool async_selector)
{
  if (async_selector) {
    if (opcode != KNPU_OP_INFER) {
      return false;
    }
    uint32_t max_infer_in = (uint32_t)sizeof(struct knpu_infer_req) +
                            (KNPU_MAX_MODEL_IO * 2u * (uint32_t)sizeof(uint64_t));
    return in_len >= (uint32_t)sizeof(struct knpu_infer_req) &&
           in_len <= max_infer_in &&
           out_cap <= (uint32_t)sizeof(struct knpu_infer_resp);
  }

  switch (opcode) {
  case KNPU_OP_QUERY_CAPS:
    return in_len == 0u && out_cap <= KNPU_UC_MAX_CAPS_OUT;
  case KNPU_OP_GET_COMP_PAGE:
    return in_len == 0u && out_cap == 0u;
  case KNPU_OP_ALLOC_TENSOR:
    return in_len == (uint32_t)sizeof(struct knpu_tensor_desc) &&
           out_cap <= (uint32_t)sizeof(struct knpu_tensor_desc);
  case KNPU_OP_FREE_TENSOR:
  case KNPU_OP_UNLOAD_MODEL:
    return in_len == 0u && out_cap == 0u;
  case KNPU_OP_LOAD_MODEL:
    return in_len >= (uint32_t)sizeof(struct knpu_load_model_req) &&
           in_len <= KNPU_MAX_IN_PAYLOAD &&
           out_cap <= (uint32_t)sizeof(struct knpu_model_info);
  case KNPU_OP_GET_MODEL_IO:
    return in_len == 0u && out_cap <= KNPU_UC_MAX_IO_OUT;
  case KNPU_OP_INFER: {
    uint32_t max_infer_in = (uint32_t)sizeof(struct knpu_infer_req) +
                            (KNPU_MAX_MODEL_IO * 2u * (uint32_t)sizeof(uint64_t));
    return in_len >= (uint32_t)sizeof(struct knpu_infer_req) &&
           in_len <= max_infer_in &&
           out_cap <= (uint32_t)sizeof(struct knpu_infer_resp);
  }
  case KNPU_OP_WAIT_FENCE:
    return in_len == 0u && out_cap <= (uint32_t)sizeof(struct knpu_infer_resp);
  case KNPU_OP_TELEMETRY:
    return in_len == 0u && out_cap <= (uint32_t)sizeof(struct knpu_telemetry);
  default:
    /* KNPU_OP_CLIENT_OPEN / KNPU_OP_CLIENT_CLOSE are kernel-managed only. */
    return false;
  }
}

static inline bool
knpu_uc_validate_tensor_alloc_req(const struct knpu_tensor_desc *desc,
                                  uint64_t shm_len, uint32_t pg_size)
{
  if (!desc || !knpu_uc_is_valid_page_size(pg_size)) {
    return false;
  }
  uint64_t pg = (uint64_t)pg_size;
  if (shm_len < pg * 2u) {
    return false;
  }
  if (desc->byte_size == 0u || desc->byte_size > shm_len - pg) {
    return false;
  }
  if (desc->rank > KNPU_MAX_TENSOR_DIMS) {
    return false;
  }
  /* Reject KNPU_TBUF_DMABUF and any unknown flags over VirtIO VQ0. */
  if ((desc->flags & ~KNPU_UC_VALID_TBUF_FL) != 0u) {
    return false;
  }
  return true;
}

static inline bool
knpu_uc_validate_load_model_req(const struct knpu_load_model_req *lreq,
                                uint32_t in_len, uint64_t shm_len,
                                uint32_t pg_size)
{
  if (!lreq || !knpu_uc_is_valid_page_size(pg_size)) {
    return false;
  }
  if ((lreq->flags & ~KNPU_UC_VALID_LOAD_FL) != 0u) {
    return false;
  }
  if (lreq->byte_size == 0u || lreq->byte_size > KNPU_MAX_IN_PAYLOAD) {
    return false;
  }
  bool from_shm = (lreq->flags & KNPU_LOAD_FROM_SHM) != 0u;
  bool is_inline = (lreq->flags & KNPU_LOAD_INLINE) != 0u;
  if (from_shm && is_inline) {
    return false;
  }
  if (from_shm) {
    if (in_len != (uint32_t)sizeof(struct knpu_load_model_req)) {
      return false;
    }
    return knpu_uc_validate_shm_range(lreq->shm_offset, lreq->byte_size,
                                      shm_len, pg_size, false);
  }
  /* Inline model artifact must match in_len exactly without overflow. */
  if (lreq->byte_size > (uint64_t)KNPU_MAX_IN_PAYLOAD - (uint64_t)sizeof(*lreq)) {
    return false;
  }
  return (uint64_t)in_len == (uint64_t)sizeof(*lreq) + lreq->byte_size;
}

static inline bool
knpu_uc_validate_infer_req(const struct knpu_infer_req *ireq,
                           uint32_t in_len, bool require_async)
{
  if (!ireq) {
    return false;
  }
  if ((ireq->flags & ~KNPU_UC_VALID_INFER_FL) != 0u) {
    return false;
  }
  bool is_async = (ireq->flags & KNPU_INFER_ASYNC) != 0u;
  if (is_async != require_async) {
    return false;
  }
  if (ireq->num_inputs > KNPU_MAX_MODEL_IO ||
      ireq->num_outputs > KNPU_MAX_MODEL_IO) {
    return false;
  }
  uint64_t total_io = (uint64_t)ireq->num_inputs + (uint64_t)ireq->num_outputs;
  uint64_t expected = (uint64_t)sizeof(*ireq) + total_io * (uint64_t)sizeof(uint64_t);
  return (uint64_t)in_len == expected;
}

#ifdef __cplusplus
}
#endif
