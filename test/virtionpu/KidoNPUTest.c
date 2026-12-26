/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host unit test suite for VirtioNPU protocol ABI parity, BAR4 shared memory
 * bounds and page-0 protection, IOVirtIONPUUserClient validation helpers,
 * knpu_client sync/async completion ring, malformed response rejection, and
 * knpu-info CLI JSON/human formatting.
 */
#include "knpu_client.h"

#include <assert.h>
#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ---- Compile-Time Protocol & UserClient ABI Parity Assertions ---- */

_Static_assert(KNPU_VIRTIO_DEV_ID == 0x51u, "KNPU_VIRTIO_DEV_ID mismatch");
_Static_assert(KNPU_PCI_VENDOR_ID == 0x1af4u, "KNPU_PCI_VENDOR_ID mismatch");
_Static_assert(KNPU_PCI_DEVICE_ID == 0x1091u, "KNPU_PCI_DEVICE_ID mismatch");
_Static_assert(KNPU_MAGIC == 0x4B4E5055u, "KNPU_MAGIC mismatch");
_Static_assert(KNPU_PROTO_VERSION == 1u, "KNPU_PROTO_VERSION mismatch");

_Static_assert(sizeof(struct knpu_dev_cfg) == KNPU_DEV_CFG_LEN, "knpu_dev_cfg size");
_Static_assert(KNPU_DEV_CFG_LEN == 80u, "knpu_dev_cfg must be 80 bytes");
_Static_assert(offsetof(struct knpu_dev_cfg, topology_epoch) == KNPU_DEV_CFG_V1_LEN,
               "knpu_dev_cfg v1 boundary");
_Static_assert(sizeof(struct knpu_req_hdr) == 40u, "knpu_req_hdr size");
_Static_assert(sizeof(struct knpu_resp_hdr) == 32u, "knpu_resp_hdr size");
_Static_assert(sizeof(struct knpu_caps) == 256u, "knpu_caps size");
_Static_assert(sizeof(struct knpu_tensor_desc) == 96u, "knpu_tensor_desc size");
_Static_assert(sizeof(struct knpu_tensor_spec) == 160u, "knpu_tensor_spec size");
_Static_assert(sizeof(struct knpu_load_model_req) == 32u, "knpu_load_model_req size");
_Static_assert(sizeof(struct knpu_model_info) == 112u, "knpu_model_info size");
_Static_assert(sizeof(struct knpu_infer_req) == 24u, "knpu_infer_req size");
_Static_assert(sizeof(struct knpu_infer_resp) == 32u, "knpu_infer_resp size");
_Static_assert(sizeof(struct knpu_telemetry) == 80u, "knpu_telemetry size");
_Static_assert(sizeof(struct knpu_comp_slot) == KNPU_COMP_SLOT_SIZE, "knpu_comp_slot size");
_Static_assert(KNPU_COMP_SLOT_SIZE == 64u, "knpu_comp_slot must be 64 bytes");
_Static_assert(sizeof(struct knpu_sim_graph) == 32u, "knpu_sim_graph size");

_Static_assert(sizeof(struct knpu_uc_call) == 64u, "knpu_uc_call size");
_Static_assert(sizeof(struct knpu_uc_dev_info) == 112u, "knpu_uc_dev_info size");
_Static_assert(sizeof(struct knpu_uc_poll_out) == 72u, "knpu_uc_poll_out size");

static int g_tests_passed = 0;

#define CHECK(cond)                                                          \
  do {                                                                       \
    if (!(cond)) {                                                           \
      fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);       \
      abort();                                                               \
    }                                                                        \
  } while (0)

#define RUN_TEST(fn)                                                         \
  do {                                                                       \
    fn();                                                                    \
    g_tests_passed++;                                                        \
    printf("  PASS  %s\n", #fn);                                             \
  } while (0)

/* ---- In-Process Mock VirtioNPU Device Transport (CPU_SIM Backend) ---- */

enum {
  kMockPageSize   = 16384u,
  kMockShmBytes   = 2u * 1024u * 1024u,
  kMockMaxTensors = 32u,
  kMockMaxModels  = 16u,
  kMockMaxAsync   = 8u,
};

typedef struct {
  bool in_use;
  uint64_t handle;
  struct knpu_tensor_desc desc;
} mock_tensor_t;

typedef struct {
  bool in_use;
  uint64_t handle;
  struct knpu_sim_graph graph;
  struct knpu_model_info info;
  struct knpu_tensor_spec specs[2];
} mock_model_t;

typedef struct {
  uint64_t fence_seq;
  uint64_t model_handle;
  uint64_t in_handle;
  uint64_t out_handle;
} mock_async_job_t;

typedef enum {
  MOCK_FAULT_NONE = 0,
  MOCK_FAULT_TRUNC_CAPS,
  MOCK_FAULT_TRUNC_TELEM,
  MOCK_FAULT_TRUNC_ALLOC,
  MOCK_FAULT_ALLOC_PAGE0_OFF,
  MOCK_FAULT_ALLOC_OOB_OFF,
  MOCK_FAULT_ALLOC_ZERO_HANDLE,
  MOCK_FAULT_TRUNC_LOAD,
  MOCK_FAULT_BAD_IO_EXTRA_LEN,
  MOCK_FAULT_ZERO_FENCE_SEQ,
  MOCK_FAULT_TRUNC_INFER,
  MOCK_FAULT_BAD_DEV_MAGIC,
  MOCK_FAULT_BAD_DEV_PAGE_SIZE,
} mock_fault_t;

typedef struct {
  uint8_t *shm;
  uint64_t shm_len;
  uint32_t page_size;
  uint64_t next_shm_off;
  uint64_t next_handle;
  uint64_t submitted_seq;
  uint64_t completed_seq;
  uint64_t infer_count;
  uint32_t max_inflight;
  uint32_t open_type;

  mock_tensor_t tensors[kMockMaxTensors];
  mock_model_t models[kMockMaxModels];
  mock_async_job_t async_q[kMockMaxAsync];
  uint32_t async_head;
  uint32_t async_tail;
  uint32_t async_count;

  uint32_t poll_rpc_calls;
  uint32_t free_tensor_calls;
  uint32_t map_count;
  uint32_t unmap_count;
  uint32_t close_count;

  mock_fault_t fault;
} mock_dev_t;

static void
mock_dev_init(mock_dev_t *m, uint32_t open_type)
{
  memset(m, 0, sizeof(*m));
  m->shm_len = kMockShmBytes;
  m->page_size = kMockPageSize;
  m->shm = (uint8_t *)calloc(1u, (size_t)m->shm_len);
  CHECK(m->shm != NULL);
  m->next_shm_off = m->page_size;
  m->next_handle = 1u;
  m->max_inflight = kMockMaxAsync;
  m->open_type = open_type;
  struct knpu_comp_slot *slot = (struct knpu_comp_slot *)m->shm;
  slot->generation = 1u;
}

static void
mock_dev_destroy(mock_dev_t *m)
{
  free(m->shm);
  m->shm = NULL;
}

static uint64_t
align_up_u64(uint64_t v, uint32_t align)
{
  uint64_t mask = (uint64_t)align - 1u;
  return (v + mask) & ~mask;
}

static mock_tensor_t *
mock_find_tensor(mock_dev_t *m, uint64_t h)
{
  for (uint32_t i = 0; i < kMockMaxTensors; i++) {
    if (m->tensors[i].in_use && m->tensors[i].handle == h) {
      return &m->tensors[i];
    }
  }
  return NULL;
}

static mock_model_t *
mock_find_model(mock_dev_t *m, uint64_t h)
{
  for (uint32_t i = 0; i < kMockMaxModels; i++) {
    if (m->models[i].in_use && m->models[i].handle == h) {
      return &m->models[i];
    }
  }
  return NULL;
}

static int32_t
mock_exec_sim(mock_dev_t *m, const mock_model_t *mdl,
              const mock_tensor_t *tin, const mock_tensor_t *tout)
{
  const uint8_t *in_p = m->shm + tin->desc.shm_offset;
  uint8_t *out_p = m->shm + tout->desc.shm_offset;
  uint32_t n = mdl->graph.elem_count;

  switch (mdl->graph.sim_op) {
  case KNPU_SIM_OP_ADD_BIAS:
    if (tin->desc.byte_size < n || tout->desc.byte_size < n) {
      return KNPU_ERR_SHAPE;
    }
    for (uint32_t i = 0; i < n; i++) {
      out_p[i] = (uint8_t)((in_p[i] + mdl->graph.param0) & 0xffu);
    }
    return KNPU_OK;

  case KNPU_SIM_OP_XOR_MASK:
    if (tin->desc.byte_size < n || tout->desc.byte_size < n) {
      return KNPU_ERR_SHAPE;
    }
    for (uint32_t i = 0; i < n; i++) {
      out_p[i] = (uint8_t)(in_p[i] ^ (uint8_t)mdl->graph.param0);
    }
    return KNPU_OK;

  case KNPU_SIM_OP_AFFINE_F:
    if (tin->desc.byte_size < (uint64_t)n * sizeof(float) ||
        tout->desc.byte_size < (uint64_t)n * sizeof(float)) {
      return KNPU_ERR_SHAPE;
    }
    for (uint32_t i = 0; i < n; i++) {
      float x = 0.0f;
      memcpy(&x, in_p + (size_t)i * sizeof(float), sizeof(float));
      float y = x * mdl->graph.scale + mdl->graph.bias;
      memcpy(out_p + (size_t)i * sizeof(float), &y, sizeof(float));
    }
    return KNPU_OK;

  default:
    return KNPU_ERR_FORMAT;
  }
}

static void
mock_publish_comp(mock_dev_t *m, uint64_t seq, int32_t err, uint64_t dev_ns)
{
  struct knpu_comp_slot *slot = (struct knpu_comp_slot *)m->shm;
  slot->device_start_ns = 1000u;
  slot->device_end_ns = 1000u + dev_ns;
  if (err != KNPU_OK) {
    slot->last_error = err;
    slot->error_seq = seq;
  }
  m->completed_seq = seq;
  __atomic_store_n(&slot->completed_seq, seq, __ATOMIC_RELEASE);
}

static bool
mock_step_one_async(mock_dev_t *m)
{
  if (m->async_count == 0u) {
    return false;
  }
  mock_async_job_t job = m->async_q[m->async_head];
  m->async_head = (m->async_head + 1u) % kMockMaxAsync;
  m->async_count--;

  mock_model_t *mdl = mock_find_model(m, job.model_handle);
  mock_tensor_t *tin = mock_find_tensor(m, job.in_handle);
  mock_tensor_t *tout = mock_find_tensor(m, job.out_handle);
  int32_t rc = KNPU_ERR_HANDLE;
  if (mdl && tin && tout) {
    rc = mock_exec_sim(m, mdl, tin, tout);
  }
  m->infer_count++;
  mock_publish_comp(m, job.fence_seq, rc, 25000u);
  return true;
}

static void
mock_drain_async(mock_dev_t *m)
{
  while (mock_step_one_async(m)) {
  }
}

static int32_t
mock_get_device_info(void *vctx, struct knpu_uc_dev_info *out_info)
{
  mock_dev_t *m = (mock_dev_t *)vctx;
  memset(out_info, 0, sizeof(*out_info));
  out_info->cfg.magic = (m->fault == MOCK_FAULT_BAD_DEV_MAGIC) ? 0xDEADBEEFu : KNPU_MAGIC;
  out_info->cfg.version = KNPU_PROTO_VERSION;
  out_info->cfg.host_page_size = m->page_size;
  out_info->cfg.backend_family = KNPU_FAM_CPU_SIM;
  out_info->cfg.features = KNPU_FEAT_ZERO_COPY_SHM | KNPU_FEAT_ASYNC_INFER |
                           KNPU_FEAT_COMP_PAGE | KNPU_FEAT_TELEMETRY |
                           KNPU_FEAT_MULTI_MODEL | KNPU_FEAT_QUANT_INT8;
  out_info->cfg.model_fmt_mask = KNPU_FMT_BIT(KNPU_FMT_SIM_GRAPH);
  out_info->cfg.shm_aperture_bytes = m->shm_len;
  out_info->cfg.max_model_bytes = 64u * 1024u * 1024u;
  out_info->cfg.onboard_mem_bytes = 0u;
  out_info->cfg.peak_gops_int8 = 100u;
  out_info->cfg.max_inflight = m->max_inflight;
  out_info->cfg.active_devices = 1u;
  out_info->cfg.max_slots = 1u;

  out_info->shm_length = m->shm_len;
  out_info->host_page_size = (m->fault == MOCK_FAULT_BAD_DEV_PAGE_SIZE) ? 12345u : m->page_size;
  out_info->client_id = (m->open_type == KNPU_UC_TYPE_DEFAULT) ? 7u : 0u;
  out_info->max_queue_depth = m->max_inflight;
  out_info->flags = KNPU_UC_DEV_FLAG_IRQ | KNPU_UC_DEV_FLAG_INDIRECT | KNPU_UC_DEV_FLAG_COMP_PAGE;
  return KNPU_OK;
}

static int32_t
mock_submit_impl(void *vctx, bool async_mode,
                 const struct knpu_req_hdr *req,
                 const void *in_buf, uint32_t in_len,
                 struct knpu_resp_hdr *resp,
                 void *out_buf, uint32_t out_cap)
{
  mock_dev_t *m = (mock_dev_t *)vctx;
  memset(resp, 0, sizeof(*resp));

  if (!knpu_uc_validate_opcode_bounds(req->opcode, in_len, out_cap, async_mode)) {
    return KNPU_ERR_INVAL;
  }
  bool is_ctrl = (!async_mode &&
                  (req->opcode == KNPU_OP_QUERY_CAPS || req->opcode == KNPU_OP_TELEMETRY));
  if (m->open_type == KNPU_UC_TYPE_CONTROL && !is_ctrl) {
    return KNPU_ERR_PERM;
  }

  switch (req->opcode) {
  case KNPU_OP_QUERY_CAPS: {
    struct knpu_caps caps;
    memset(&caps, 0, sizeof(caps));
    snprintf(caps.name, sizeof(caps.name), "Kido VirtioNPU CPU Simulator");
    snprintf(caps.vendor, sizeof(caps.vendor), "Kido");
    snprintf(caps.arch, sizeof(caps.arch), "sim-v1");
    snprintf(caps.fw_version, sizeof(caps.fw_version), "1.0.0");
    caps.backend_family = KNPU_FAM_CPU_SIM;
    caps.host_page_size = m->page_size;
    caps.peak_gops_int8 = 100u;
    caps.core_clock_mhz = 400u;
    caps.shm_aperture_bytes = m->shm_len;
    caps.max_model_bytes = 64u * 1024u * 1024u;
    caps.features = KNPU_FEAT_ZERO_COPY_SHM | KNPU_FEAT_ASYNC_INFER |
                    KNPU_FEAT_COMP_PAGE | KNPU_FEAT_TELEMETRY |
                    KNPU_FEAT_MULTI_MODEL | KNPU_FEAT_QUANT_INT8;
    caps.model_fmt_mask = KNPU_FMT_BIT(KNPU_FMT_SIM_GRAPH);
    caps.max_models = kMockMaxModels;
    caps.max_tensors = kMockMaxTensors;
    caps.max_inflight = m->max_inflight;
    resp->status = KNPU_OK;
    if (m->fault == MOCK_FAULT_TRUNC_CAPS) {
      resp->extra_len = 16u;
      if (out_buf && out_cap >= 16u) {
        memcpy(out_buf, &caps, 16u);
      }
    } else if (out_buf && out_cap >= sizeof(caps)) {
      memcpy(out_buf, &caps, sizeof(caps));
      resp->extra_len = (uint32_t)sizeof(caps);
    }
    return KNPU_OK;
  }

  case KNPU_OP_TELEMETRY: {
    struct knpu_telemetry telem;
    memset(&telem, 0, sizeof(telem));
    telem.valid_flags = KNPU_TELEM_TEMP0 | KNPU_TELEM_CLOCK | KNPU_TELEM_UTIL;
    telem.temp0_mc = 48500;
    telem.clock_mhz = 400u;
    telem.util_permille = 250u;
    telem.infer_count = m->infer_count;
    resp->status = KNPU_OK;
    if (m->fault == MOCK_FAULT_TRUNC_TELEM) {
      resp->extra_len = 8u;
    } else if (out_buf && out_cap >= sizeof(telem)) {
      memcpy(out_buf, &telem, sizeof(telem));
      resp->extra_len = (uint32_t)sizeof(telem);
    }
    return KNPU_OK;
  }

  case KNPU_OP_ALLOC_TENSOR: {
    struct knpu_tensor_desc desc;
    memcpy(&desc, in_buf, sizeof(desc));
    if (!knpu_uc_validate_tensor_alloc_req(&desc, m->shm_len, m->page_size)) {
      resp->status = KNPU_ERR_INVAL;
      return KNPU_OK;
    }
    uint64_t aligned = align_up_u64(desc.byte_size, m->page_size);
    if (m->next_shm_off + aligned > m->shm_len) {
      resp->status = KNPU_ERR_NOMEM;
      return KNPU_OK;
    }
    mock_tensor_t *slot = NULL;
    for (uint32_t i = 0; i < kMockMaxTensors; i++) {
      if (!m->tensors[i].in_use) {
        slot = &m->tensors[i];
        break;
      }
    }
    if (!slot) {
      resp->status = KNPU_ERR_NOSPC;
      return KNPU_OK;
    }
    slot->in_use = true;
    slot->handle = m->next_handle++;
    desc.shm_offset = m->next_shm_off;
    m->next_shm_off += aligned;
    slot->desc = desc;

    resp->status = KNPU_OK;
    resp->handle = (m->fault == MOCK_FAULT_ALLOC_ZERO_HANDLE) ? 0u : slot->handle;
    if (m->fault == MOCK_FAULT_ALLOC_PAGE0_OFF) {
      desc.shm_offset = 0u;
    } else if (m->fault == MOCK_FAULT_ALLOC_OOB_OFF) {
      desc.shm_offset = m->shm_len;
    }
    resp->arg0 = desc.shm_offset;
    if (m->fault == MOCK_FAULT_TRUNC_ALLOC) {
      resp->extra_len = 12u;
    } else if (out_buf && out_cap >= sizeof(desc)) {
      memcpy(out_buf, &desc, sizeof(desc));
      resp->extra_len = (uint32_t)sizeof(desc);
    }
    return KNPU_OK;
  }

  case KNPU_OP_FREE_TENSOR: {
    m->free_tensor_calls++;
    mock_tensor_t *t = mock_find_tensor(m, req->handle);
    if (!t) {
      resp->status = KNPU_ERR_HANDLE;
      return KNPU_OK;
    }
    t->in_use = false;
    resp->status = KNPU_OK;
    return KNPU_OK;
  }

  case KNPU_OP_LOAD_MODEL: {
    struct knpu_load_model_req lreq;
    memcpy(&lreq, in_buf, sizeof(lreq));
    if (!knpu_uc_validate_load_model_req(&lreq, in_len, m->shm_len, m->page_size)) {
      resp->status = KNPU_ERR_INVAL;
      return KNPU_OK;
    }
    if (lreq.model_fmt != KNPU_FMT_SIM_GRAPH ||
        lreq.byte_size != sizeof(struct knpu_sim_graph)) {
      resp->status = KNPU_ERR_FORMAT;
      return KNPU_OK;
    }
    const void *mdata = (lreq.flags & KNPU_LOAD_FROM_SHM)
                            ? (const void *)(m->shm + lreq.shm_offset)
                            : (const void *)((const uint8_t *)in_buf + sizeof(lreq));
    struct knpu_sim_graph g;
    memcpy(&g, mdata, sizeof(g));
    if (g.magic != KNPU_SIM_MAGIC || g.elem_count == 0u) {
      resp->status = KNPU_ERR_FORMAT;
      return KNPU_OK;
    }

    mock_model_t *mslot = NULL;
    for (uint32_t i = 0; i < kMockMaxModels; i++) {
      if (!m->models[i].in_use) {
        mslot = &m->models[i];
        break;
      }
    }
    if (!mslot) {
      resp->status = KNPU_ERR_NOSPC;
      return KNPU_OK;
    }
    memset(mslot, 0, sizeof(*mslot));
    mslot->in_use = true;
    mslot->handle = m->next_handle++;
    mslot->graph = g;
    uint64_t elem_bytes = (g.sim_op == KNPU_SIM_OP_AFFINE_F) ? sizeof(float) : 1u;
    uint64_t io_bytes = (uint64_t)g.elem_count * elem_bytes;

    snprintf(mslot->info.name, sizeof(mslot->info.name), "sim_op_%u", g.sim_op);
    mslot->info.model_fmt = KNPU_FMT_SIM_GRAPH;
    mslot->info.num_inputs = 1u;
    mslot->info.num_outputs = 1u;
    mslot->info.num_contexts = 1u;
    mslot->info.model_bytes = sizeof(g);
    mslot->info.total_in_bytes = io_bytes;
    mslot->info.total_out_bytes = io_bytes;

    snprintf(mslot->specs[0].name, sizeof(mslot->specs[0].name), "input0");
    mslot->specs[0].index = 0u;
    mslot->specs[0].direction = KNPU_DIR_INPUT;
    mslot->specs[0].dtype = g.dtype;
    mslot->specs[0].layout = KNPU_LAY_LINEAR;
    mslot->specs[0].byte_size = io_bytes;
    mslot->specs[0].rank = 1u;
    mslot->specs[0].dims[0] = g.elem_count;

    snprintf(mslot->specs[1].name, sizeof(mslot->specs[1].name), "output0");
    mslot->specs[1].index = 0u;
    mslot->specs[1].direction = KNPU_DIR_OUTPUT;
    mslot->specs[1].dtype = g.dtype;
    mslot->specs[1].layout = KNPU_LAY_LINEAR;
    mslot->specs[1].byte_size = io_bytes;
    mslot->specs[1].rank = 1u;
    mslot->specs[1].dims[0] = g.elem_count;

    resp->status = KNPU_OK;
    resp->handle = mslot->handle;
    if (m->fault == MOCK_FAULT_TRUNC_LOAD) {
      resp->extra_len = 8u;
    } else if (out_buf && out_cap >= sizeof(mslot->info)) {
      memcpy(out_buf, &mslot->info, sizeof(mslot->info));
      resp->extra_len = (uint32_t)sizeof(mslot->info);
    }
    return KNPU_OK;
  }

  case KNPU_OP_UNLOAD_MODEL: {
    mock_drain_async(m);
    mock_model_t *mdl = mock_find_model(m, req->handle);
    if (!mdl) {
      resp->status = KNPU_ERR_HANDLE;
      return KNPU_OK;
    }
    mdl->in_use = false;
    resp->status = KNPU_OK;
    return KNPU_OK;
  }

  case KNPU_OP_GET_MODEL_IO: {
    mock_model_t *mdl = mock_find_model(m, req->handle);
    if (!mdl) {
      resp->status = KNPU_ERR_HANDLE;
      return KNPU_OK;
    }
    resp->status = KNPU_OK;
    resp->arg0 = 2u;
    uint32_t bytes = (uint32_t)(2u * sizeof(struct knpu_tensor_spec));
    if (m->fault == MOCK_FAULT_BAD_IO_EXTRA_LEN) {
      resp->extra_len = bytes - 4u;
    } else if (out_buf && out_cap >= bytes) {
      memcpy(out_buf, mdl->specs, bytes);
      resp->extra_len = bytes;
    }
    return KNPU_OK;
  }

  case KNPU_OP_INFER: {
    struct knpu_infer_req ireq;
    memcpy(&ireq, in_buf, sizeof(ireq));
    if (!knpu_uc_validate_infer_req(&ireq, in_len, async_mode)) {
      resp->status = KNPU_ERR_INVAL;
      return KNPU_OK;
    }
    mock_model_t *mdl = mock_find_model(m, req->handle);
    if (!mdl) {
      resp->status = KNPU_ERR_HANDLE;
      return KNPU_OK;
    }
    if (ireq.num_inputs != 1u || ireq.num_outputs != 1u) {
      resp->status = KNPU_ERR_SHAPE;
      return KNPU_OK;
    }
    uint64_t in_h = 0u, out_h = 0u;
    const uint8_t *hptr = (const uint8_t *)in_buf + sizeof(ireq);
    memcpy(&in_h, hptr, sizeof(in_h));
    memcpy(&out_h, hptr + sizeof(uint64_t), sizeof(out_h));
    mock_tensor_t *tin = mock_find_tensor(m, in_h);
    mock_tensor_t *tout = mock_find_tensor(m, out_h);
    if (!tin || !tout) {
      resp->status = KNPU_ERR_HANDLE;
      return KNPU_OK;
    }

    struct knpu_comp_slot *cslot = (struct knpu_comp_slot *)m->shm;
    struct knpu_infer_resp iresp;
    memset(&iresp, 0, sizeof(iresp));

    if (async_mode) {
      if (m->async_count >= m->max_inflight) {
        resp->status = KNPU_ERR_BUSY;
        return KNPU_OK;
      }
      uint64_t seq = ++m->submitted_seq;
      __atomic_store_n(&cslot->submitted_seq, seq, __ATOMIC_RELEASE);
      mock_async_job_t job = {
        .fence_seq = seq,
        .model_handle = req->handle,
        .in_handle = in_h,
        .out_handle = out_h,
      };
      m->async_q[m->async_tail] = job;
      m->async_tail = (m->async_tail + 1u) % kMockMaxAsync;
      m->async_count++;

      iresp.fence_seq = (m->fault == MOCK_FAULT_ZERO_FENCE_SEQ) ? 0u : seq;
      iresp.host_ns = 5000u;
      resp->status = KNPU_OK;
    } else {
      mock_drain_async(m);
      uint64_t seq = ++m->submitted_seq;
      __atomic_store_n(&cslot->submitted_seq, seq, __ATOMIC_RELEASE);
      int32_t rc = mock_exec_sim(m, mdl, tin, tout);
      m->infer_count++;
      mock_publish_comp(m, seq, rc, 42000u);
      resp->status = rc;
      iresp.fence_seq = (m->fault == MOCK_FAULT_ZERO_FENCE_SEQ) ? 0u : seq;
      iresp.device_ns = 42000u;
      iresp.host_ns = 50000u;
    }

    if (resp->status == KNPU_OK) {
      if (m->fault == MOCK_FAULT_TRUNC_INFER) {
        resp->extra_len = 8u;
      } else if (out_buf && out_cap >= sizeof(iresp)) {
        memcpy(out_buf, &iresp, sizeof(iresp));
        resp->extra_len = (uint32_t)sizeof(iresp);
      }
    }
    return KNPU_OK;
  }

  case KNPU_OP_WAIT_FENCE: {
    uint64_t target_seq = req->arg0;
    while (m->completed_seq < target_seq && m->async_count > 0u) {
      (void)mock_step_one_async(m);
    }
    if (m->completed_seq < target_seq) {
      resp->status = KNPU_ERR_TIMEOUT;
      return KNPU_OK;
    }
    struct knpu_infer_resp iresp;
    memset(&iresp, 0, sizeof(iresp));
    iresp.fence_seq = m->completed_seq;
    iresp.device_ns = 25000u;
    resp->status = KNPU_OK;
    if (out_buf && out_cap >= sizeof(iresp)) {
      memcpy(out_buf, &iresp, sizeof(iresp));
      resp->extra_len = (uint32_t)sizeof(iresp);
    }
    return KNPU_OK;
  }

  default:
    resp->status = KNPU_ERR_UNSUPP;
    return KNPU_OK;
  }
}

static int32_t
mock_submit_sync(void *vctx, const struct knpu_req_hdr *req,
                 const void *in_buf, uint32_t in_len,
                 struct knpu_resp_hdr *resp,
                 void *out_buf, uint32_t out_cap)
{
  return mock_submit_impl(vctx, false, req, in_buf, in_len, resp, out_buf, out_cap);
}

static int32_t
mock_submit_async(void *vctx, const struct knpu_req_hdr *req,
                  const void *in_buf, uint32_t in_len,
                  struct knpu_resp_hdr *resp,
                  void *out_buf, uint32_t out_cap)
{
  return mock_submit_impl(vctx, true, req, in_buf, in_len, resp, out_buf, out_cap);
}

static int32_t
mock_poll_completion(void *vctx, uint64_t target_seq, uint32_t timeout_ms,
                     struct knpu_uc_poll_out *out_poll)
{
  mock_dev_t *m = (mock_dev_t *)vctx;
  m->poll_rpc_calls++;
  memset(out_poll, 0, sizeof(*out_poll));
  if (timeout_ms > 0u && m->completed_seq < target_seq) {
    while (m->completed_seq < target_seq && m->async_count > 0u) {
      (void)mock_step_one_async(m);
    }
  }
  const struct knpu_comp_slot *slot = (const struct knpu_comp_slot *)m->shm;
  out_poll->slot = *slot;
  out_poll->wait_status = (out_poll->slot.completed_seq >= target_seq)
                              ? KNPU_OK
                              : KNPU_ERR_TIMEOUT;
  return KNPU_OK;
}

static int32_t
mock_map_region(void *vctx, uint32_t mem_type, void **out_addr, uint64_t *out_len)
{
  mock_dev_t *m = (mock_dev_t *)vctx;
  if (m->open_type != KNPU_UC_TYPE_DEFAULT) {
    return KNPU_ERR_PERM;
  }
  if (mem_type == KNPU_UC_MEM_COMP_PAGE) {
    *out_addr = m->shm;
    *out_len = m->page_size;
    m->map_count++;
    return KNPU_OK;
  }
  if (mem_type == KNPU_UC_MEM_SHM_DATA) {
    *out_addr = m->shm + m->page_size;
    *out_len = m->shm_len - m->page_size;
    m->map_count++;
    return KNPU_OK;
  }
  return KNPU_ERR_UNSUPP;
}

static void
mock_unmap_region(void *vctx, uint32_t mem_type, void *addr, uint64_t len)
{
  (void)mem_type;
  (void)addr;
  (void)len;
  mock_dev_t *m = (mock_dev_t *)vctx;
  m->unmap_count++;
}

static void
mock_close(void *vctx)
{
  mock_dev_t *m = (mock_dev_t *)vctx;
  m->close_count++;
}

static const knpu_transport_ops_t kMockOps = {
  .get_device_info = mock_get_device_info,
  .submit_sync     = mock_submit_sync,
  .submit_async    = mock_submit_async,
  .poll_completion = mock_poll_completion,
  .map_region      = mock_map_region,
  .unmap_region    = mock_unmap_region,
  .close           = mock_close,
};

/* ---- Unit Tests ---- */

static void
test_bar4_aperture_and_shm_overflow_guards(void)
{
  /* Page size validation. */
  CHECK(!knpu_uc_is_valid_page_size(0u));
  CHECK(!knpu_uc_is_valid_page_size(1024u));
  CHECK(!knpu_uc_is_valid_page_size(12288u));
  CHECK(!knpu_uc_is_valid_page_size(131072u));
  CHECK(knpu_uc_is_valid_page_size(4096u));
  CHECK(knpu_uc_is_valid_page_size(16384u));
  CHECK(knpu_uc_is_valid_page_size(65536u));

  /* BAR4 aperture physical address + length overflow & alignment checks. */
  CHECK(!knpu_uc_validate_bar4_aperture(0u, 0x20000u, 16384u));
  CHECK(!knpu_uc_validate_bar4_aperture(0x80000000ULL, 16384u, 16384u)); /* < 2 pages */
  CHECK(!knpu_uc_validate_bar4_aperture(0x80000001ULL, 0x20000u, 16384u)); /* unaligned phys */
  CHECK(!knpu_uc_validate_bar4_aperture(0x80000000ULL, 0x20001u, 16384u)); /* unaligned len */
  CHECK(!knpu_uc_validate_bar4_aperture(UINT64_MAX - 0xFFFFULL, 0x20000u, 16384u)); /* wraparound */
  CHECK(!knpu_uc_validate_bar4_aperture(0xFFFFFFFFFFFF0000ULL, 0x20000u, 16384u)); /* exact wrap */
  CHECK(knpu_uc_validate_bar4_aperture(0x4000000000ULL, 128ULL * 1024ULL * 1024ULL, 16384u));
  CHECK(knpu_uc_validate_comp_page(0x4000000000ULL, 128ULL * 1024ULL * 1024ULL, 16384u));

  /* SHM offset/size/page-0 protection & overflow guards. */
  const uint64_t shm_len = 128ULL * 1024ULL * 1024ULL;
  const uint32_t pg = 16384u;
  CHECK(!knpu_uc_validate_shm_range(0u, 64u, shm_len, pg, false));       /* page 0 start */
  CHECK(!knpu_uc_validate_shm_range(4096u, 64u, shm_len, pg, false));    /* inside 16K page 0 */
  CHECK(!knpu_uc_validate_shm_range(pg - 1u, 64u, shm_len, pg, false));  /* straddles page 0 */
  CHECK(!knpu_uc_validate_shm_range(pg, 0u, shm_len, pg, false));        /* zero size */
  CHECK(!knpu_uc_validate_shm_range(UINT64_MAX - 16u, 64u, shm_len, pg, false)); /* u64 wrap */
  CHECK(!knpu_uc_validate_shm_range(shm_len, 16u, shm_len, pg, false));  /* at end */
  CHECK(!knpu_uc_validate_shm_range(shm_len - 16u, 32u, shm_len, pg, false)); /* past end */
  CHECK(!knpu_uc_validate_shm_range(pg + 64u, 4096u, shm_len, pg, true)); /* unaligned when required */
  CHECK(knpu_uc_validate_shm_range(pg, shm_len - pg, shm_len, pg, true)); /* full data region */
  CHECK(knpu_uc_validate_shm_range(pg + 64u, 128u, shm_len, pg, false));  /* unaligned allowed */
}

static void
test_opcode_and_payload_validation_guards(void)
{
  const uint64_t shm_len = 2u * 1024u * 1024u;
  const uint32_t pg = 16384u;

  /* Kernel-only lifecycle opcodes must never be accepted from userspace. */
  CHECK(!knpu_uc_validate_opcode_bounds(KNPU_OP_CLIENT_OPEN, 0u, 0u, false));
  CHECK(!knpu_uc_validate_opcode_bounds(KNPU_OP_CLIENT_CLOSE, 0u, 0u, false));
  CHECK(!knpu_uc_validate_opcode_bounds(999u, 0u, 0u, false));

  /* Async selector only permits KNPU_OP_INFER. */
  CHECK(!knpu_uc_validate_opcode_bounds(KNPU_OP_QUERY_CAPS, 0u, 256u, true));
  CHECK(!knpu_uc_validate_opcode_bounds(KNPU_OP_LOAD_MODEL, 32u, 112u, true));
  CHECK(knpu_uc_validate_opcode_bounds(KNPU_OP_INFER, 24u + 16u, 32u, true));
  CHECK(!knpu_uc_validate_opcode_bounds(KNPU_OP_INFER, 16u, 32u, true));

  /* Tensor alloc guard: reject KNPU_TBUF_DMABUF over VQ0, zero size, OOB size, bad rank. */
  struct knpu_tensor_desc td;
  memset(&td, 0, sizeof(td));
  td.byte_size = 4096u;
  td.rank = 1u;
  CHECK(knpu_uc_validate_tensor_alloc_req(&td, shm_len, pg));

  td.flags = KNPU_TBUF_DMABUF;
  CHECK(!knpu_uc_validate_tensor_alloc_req(&td, shm_len, pg));

  td.flags = 1u << 30;
  CHECK(!knpu_uc_validate_tensor_alloc_req(&td, shm_len, pg));

  td.flags = KNPU_TBUF_DIR_H2D | KNPU_TBUF_DMA_PIN;
  td.byte_size = 0u;
  CHECK(!knpu_uc_validate_tensor_alloc_req(&td, shm_len, pg));

  td.byte_size = shm_len; /* Exceeds shm_len - page_size */
  CHECK(!knpu_uc_validate_tensor_alloc_req(&td, shm_len, pg));

  td.byte_size = 4096u;
  td.rank = KNPU_MAX_TENSOR_DIMS + 1u;
  CHECK(!knpu_uc_validate_tensor_alloc_req(&td, shm_len, pg));

  /* Load model guard: mutual exclusion, page 0 overlap, overflow, inline size match. */
  struct knpu_load_model_req lr;
  memset(&lr, 0, sizeof(lr));
  lr.model_fmt = KNPU_FMT_SIM_GRAPH;
  lr.flags = KNPU_LOAD_FROM_SHM | KNPU_LOAD_INLINE;
  lr.shm_offset = pg;
  lr.byte_size = 32u;
  CHECK(!knpu_uc_validate_load_model_req(&lr, (uint32_t)sizeof(lr), shm_len, pg));

  lr.flags = KNPU_LOAD_FROM_SHM;
  lr.shm_offset = 0u; /* page 0 overlap */
  CHECK(!knpu_uc_validate_load_model_req(&lr, (uint32_t)sizeof(lr), shm_len, pg));

  lr.shm_offset = UINT64_MAX - 8u; /* overflow */
  CHECK(!knpu_uc_validate_load_model_req(&lr, (uint32_t)sizeof(lr), shm_len, pg));

  lr.shm_offset = pg;
  CHECK(knpu_uc_validate_load_model_req(&lr, (uint32_t)sizeof(lr), shm_len, pg));
  CHECK(!knpu_uc_validate_load_model_req(&lr, (uint32_t)sizeof(lr) + 8u, shm_len, pg));

  lr.flags = KNPU_LOAD_INLINE;
  lr.byte_size = 32u;
  CHECK(knpu_uc_validate_load_model_req(&lr, (uint32_t)sizeof(lr) + 32u, shm_len, pg));
  CHECK(!knpu_uc_validate_load_model_req(&lr, (uint32_t)sizeof(lr) + 31u, shm_len, pg));

  /* Infer request guard: sync vs async flag match and exact handle list length. */
  struct knpu_infer_req ir;
  memset(&ir, 0, sizeof(ir));
  ir.flags = KNPU_INFER_SYNC;
  ir.num_inputs = 1u;
  ir.num_outputs = 1u;
  CHECK(knpu_uc_validate_infer_req(&ir, (uint32_t)sizeof(ir) + 16u, false));
  CHECK(!knpu_uc_validate_infer_req(&ir, (uint32_t)sizeof(ir) + 16u, true));
  CHECK(!knpu_uc_validate_infer_req(&ir, (uint32_t)sizeof(ir) + 8u, false));

  ir.flags = KNPU_INFER_ASYNC;
  CHECK(knpu_uc_validate_infer_req(&ir, (uint32_t)sizeof(ir) + 16u, true));
  CHECK(!knpu_uc_validate_infer_req(&ir, (uint32_t)sizeof(ir) + 16u, false));

  ir.num_inputs = KNPU_MAX_MODEL_IO + 1u;
  CHECK(!knpu_uc_validate_infer_req(&ir, (uint32_t)sizeof(ir) + (ir.num_inputs + 1u) * 8u, true));
}

static void
test_control_session_and_caps_telemetry(void)
{
  mock_dev_t m;
  mock_dev_init(&m, KNPU_UC_TYPE_CONTROL);

  knpu_client_t cli;
  CHECK(knpu_client_open_custom(&cli, KNPU_UC_TYPE_CONTROL, &kMockOps, &m) == KNPU_OK);
  CHECK(m.map_count == 0u); /* Control session does not map BAR4 SHM. */

  const struct knpu_uc_dev_info *di = knpu_client_dev_info(&cli);
  CHECK(di != NULL);
  CHECK(di->cfg.magic == KNPU_MAGIC);
  CHECK(di->host_page_size == kMockPageSize);
  CHECK(di->shm_length == kMockShmBytes);

  struct knpu_caps caps;
  CHECK(knpu_query_caps(&cli, &caps) == KNPU_OK);
  CHECK(strcmp(caps.name, "Kido VirtioNPU CPU Simulator") == 0);
  CHECK(caps.backend_family == KNPU_FAM_CPU_SIM);
  CHECK(caps.peak_gops_int8 == 100u);

  struct knpu_telemetry telem;
  CHECK(knpu_get_telemetry(&cli, &telem) == KNPU_OK);
  CHECK((telem.valid_flags & KNPU_TELEM_TEMP0) != 0u);
  CHECK(telem.temp0_mc == 48500);

  /* Control session must reject mutating/inference calls. */
  struct knpu_tensor_desc td;
  memset(&td, 0, sizeof(td));
  td.byte_size = 256u;
  uint64_t h = 0u;
  struct knpu_tensor_desc out_td;
  CHECK(knpu_alloc_tensor(&cli, &td, &h, &out_td) == KNPU_ERR_PERM);
  CHECK(knpu_shm_ptr(&cli, kMockPageSize, 64u) == NULL);

  knpu_client_close(&cli);
  CHECK(m.close_count == 1u);
  mock_dev_destroy(&m);
}

static void
test_model_load_and_sync_inference_bit_exact(void)
{
  mock_dev_t m;
  mock_dev_init(&m, KNPU_UC_TYPE_DEFAULT);

  knpu_client_t cli;
  CHECK(knpu_client_open_custom(&cli, KNPU_UC_TYPE_DEFAULT, &kMockOps, &m) == KNPU_OK);
  CHECK(m.map_count == 2u); /* COMP_PAGE + SHM_DATA */

  /* Verify knpu_shm_ptr blocks page-0 access and overflow/OOB. */
  CHECK(knpu_shm_ptr(&cli, 0u, 64u) == NULL);
  CHECK(knpu_shm_ptr(&cli, kMockPageSize - 1u, 16u) == NULL);
  CHECK(knpu_shm_ptr(&cli, UINT64_MAX - 8u, 32u) == NULL);
  CHECK(knpu_shm_ptr(&cli, kMockShmBytes, 16u) == NULL);

  /* Allocate model staging tensor, input tensor, and output tensor in BAR4 SHM. */
  struct knpu_tensor_desc req_td;
  memset(&req_td, 0, sizeof(req_td));
  req_td.byte_size = 256u;
  req_td.dtype = KNPU_DTYPE_UINT8;
  req_td.layout = KNPU_LAY_LINEAR;
  req_td.rank = 1u;
  req_td.dims[0] = 256u;

  uint64_t h_model_buf = 0u, h_in = 0u, h_out = 0u;
  struct knpu_tensor_desc d_mbuf, d_in, d_out;
  CHECK(knpu_alloc_tensor(&cli, &req_td, &h_model_buf, &d_mbuf) == KNPU_OK);
  CHECK(knpu_alloc_tensor(&cli, &req_td, &h_in, &d_in) == KNPU_OK);
  CHECK(knpu_alloc_tensor(&cli, &req_td, &h_out, &d_out) == KNPU_OK);
  CHECK(d_mbuf.shm_offset >= kMockPageSize);
  CHECK(d_in.shm_offset >= kMockPageSize);
  CHECK(d_out.shm_offset >= kMockPageSize);

  /* 1. SHM model load + ADD_BIAS sync inference. */
  struct knpu_sim_graph g_add;
  memset(&g_add, 0, sizeof(g_add));
  g_add.magic = KNPU_SIM_MAGIC;
  g_add.sim_op = KNPU_SIM_OP_ADD_BIAS;
  g_add.elem_count = 256u;
  g_add.dtype = KNPU_DTYPE_UINT8;
  g_add.param0 = 17u;

  void *mbuf_ptr = knpu_shm_ptr(&cli, d_mbuf.shm_offset, sizeof(g_add));
  CHECK(mbuf_ptr != NULL);
  memcpy(mbuf_ptr, &g_add, sizeof(g_add));

  uint64_t h_mdl_add = 0u;
  struct knpu_model_info minfo;
  CHECK(knpu_load_model_shm(&cli, KNPU_FMT_SIM_GRAPH, d_mbuf.shm_offset,
                            sizeof(g_add), &h_mdl_add, &minfo) == KNPU_OK);
  CHECK(minfo.num_inputs == 1u && minfo.num_outputs == 1u);

  struct knpu_tensor_spec specs[4];
  uint32_t spec_count = 0u;
  CHECK(knpu_get_model_io(&cli, h_mdl_add, specs, 4u, &spec_count) == KNPU_OK);
  CHECK(spec_count == 2u);
  CHECK(specs[0].direction == KNPU_DIR_INPUT && specs[0].byte_size == 256u);
  CHECK(specs[1].direction == KNPU_DIR_OUTPUT && specs[1].byte_size == 256u);

  uint8_t *in_ptr = (uint8_t *)knpu_shm_ptr(&cli, d_in.shm_offset, 256u);
  uint8_t *out_ptr = (uint8_t *)knpu_shm_ptr(&cli, d_out.shm_offset, 256u);
  CHECK(in_ptr != NULL && out_ptr != NULL);
  for (uint32_t i = 0; i < 256u; i++) {
    in_ptr[i] = (uint8_t)i;
    out_ptr[i] = 0u;
  }

  struct knpu_infer_resp iresp;
  CHECK(knpu_infer_sync(&cli, h_mdl_add, &h_in, 1u, &h_out, 1u, 1u, 0x1234u, &iresp) == KNPU_OK);
  CHECK(iresp.fence_seq == 1u);
  for (uint32_t i = 0; i < 256u; i++) {
    CHECK(out_ptr[i] == (uint8_t)((i + 17u) & 0xffu));
  }

  /* 2. Inline model load + AFFINE_F float32 sync inference. */
  struct knpu_sim_graph g_aff;
  memset(&g_aff, 0, sizeof(g_aff));
  g_aff.magic = KNPU_SIM_MAGIC;
  g_aff.sim_op = KNPU_SIM_OP_AFFINE_F;
  g_aff.elem_count = 64u;
  g_aff.dtype = KNPU_DTYPE_FP32;
  g_aff.scale = 2.5f;
  g_aff.bias = -1.25f;

  uint64_t h_mdl_aff = 0u;
  CHECK(knpu_load_model_inline(&cli, KNPU_FMT_SIM_GRAPH, &g_aff, sizeof(g_aff),
                               &h_mdl_aff, &minfo) == KNPU_OK);

  float *fin = (float *)in_ptr;
  float *fout = (float *)out_ptr;
  for (uint32_t i = 0; i < 64u; i++) {
    fin[i] = (float)i * 0.5f;
    fout[i] = 0.0f;
  }
  CHECK(knpu_infer_sync(&cli, h_mdl_aff, &h_in, 1u, &h_out, 1u, 1u, 0x5678u, &iresp) == KNPU_OK);
  CHECK(iresp.fence_seq == 2u);
  for (uint32_t i = 0; i < 64u; i++) {
    float want = ((float)i * 0.5f) * 2.5f - 1.25f;
    CHECK(fabsf(fout[i] - want) < 1e-6f);
  }

  CHECK(knpu_unload_model(&cli, h_mdl_aff) == KNPU_OK);
  CHECK(knpu_unload_model(&cli, h_mdl_add) == KNPU_OK);
  CHECK(knpu_free_tensor(&cli, h_out) == KNPU_OK);
  CHECK(knpu_free_tensor(&cli, h_in) == KNPU_OK);
  CHECK(knpu_free_tensor(&cli, h_model_buf) == KNPU_OK);

  knpu_client_close(&cli);
  CHECK(m.unmap_count == 2u);
  CHECK(m.close_count == 1u);
  mock_dev_destroy(&m);
}

static void
test_async_completion_ring_and_backpressure(void)
{
  mock_dev_t m;
  mock_dev_init(&m, KNPU_UC_TYPE_DEFAULT);

  knpu_client_t cli;
  CHECK(knpu_client_open_custom(&cli, KNPU_UC_TYPE_DEFAULT, &kMockOps, &m) == KNPU_OK);

  struct knpu_sim_graph g_xor;
  memset(&g_xor, 0, sizeof(g_xor));
  g_xor.magic = KNPU_SIM_MAGIC;
  g_xor.sim_op = KNPU_SIM_OP_XOR_MASK;
  g_xor.elem_count = 64u;
  g_xor.dtype = KNPU_DTYPE_UINT8;
  g_xor.param0 = 0x5Au;

  uint64_t h_mdl = 0u;
  struct knpu_model_info minfo;
  CHECK(knpu_load_model_inline(&cli, KNPU_FMT_SIM_GRAPH, &g_xor, sizeof(g_xor),
                               &h_mdl, &minfo) == KNPU_OK);

  struct knpu_tensor_desc td;
  memset(&td, 0, sizeof(td));
  td.byte_size = 64u;
  td.dtype = KNPU_DTYPE_UINT8;
  td.rank = 1u;
  td.dims[0] = 64u;

  uint64_t h_in[kMockMaxAsync], h_out[kMockMaxAsync];
  struct knpu_tensor_desc d_in[kMockMaxAsync], d_out[kMockMaxAsync];
  for (uint32_t k = 0; k < kMockMaxAsync; k++) {
    CHECK(knpu_alloc_tensor(&cli, &td, &h_in[k], &d_in[k]) == KNPU_OK);
    CHECK(knpu_alloc_tensor(&cli, &td, &h_out[k], &d_out[k]) == KNPU_OK);
    uint8_t *ip = (uint8_t *)knpu_shm_ptr(&cli, d_in[k].shm_offset, 64u);
    CHECK(ip != NULL);
    for (uint32_t i = 0; i < 64u; i++) {
      ip[i] = (uint8_t)(k * 13u + i);
    }
  }

  /* Fill async queue up to bounded depth = kMockMaxAsync. */
  uint64_t seqs[kMockMaxAsync];
  for (uint32_t k = 0; k < kMockMaxAsync; k++) {
    struct knpu_infer_resp ir;
    CHECK(knpu_infer_async(&cli, h_mdl, &h_in[k], 1u, &h_out[k], 1u, 1u, k, &ir) == KNPU_OK);
    seqs[k] = ir.fence_seq;
    CHECK(seqs[k] == (uint64_t)(k + 1u));
  }

  /* Submitting beyond bounded queue depth must return KNPU_ERR_BUSY. */
  struct knpu_infer_resp busy_ir;
  CHECK(knpu_infer_async(&cli, h_mdl, &h_in[0], 1u, &h_out[0], 1u, 1u, 99u, &busy_ir) ==
        KNPU_ERR_BUSY);

  /* Non-blocking lockless poll on page 0 must report BUSY with 0 poll RPCs. */
  struct knpu_uc_poll_out poll;
  CHECK(knpu_poll_completion(&cli, seqs[0], 0u, &poll) == KNPU_OK);
  CHECK(poll.wait_status == KNPU_ERR_BUSY);
  CHECK(poll.slot.completed_seq == 0u);
  CHECK(m.poll_rpc_calls == 0u);

  /* Complete first 3 async jobs and verify zero-syscall lockless completion poll! */
  CHECK(mock_step_one_async(&m));
  CHECK(mock_step_one_async(&m));
  CHECK(mock_step_one_async(&m));

  CHECK(knpu_poll_completion(&cli, seqs[2], 0u, &poll) == KNPU_OK);
  CHECK(poll.wait_status == KNPU_OK);
  CHECK(poll.slot.completed_seq == 3u);
  CHECK(m.poll_rpc_calls == 0u);

  /* Blocking poll for final sequence falls back to poll_completion RPC and drains ring. */
  CHECK(knpu_poll_completion(&cli, seqs[kMockMaxAsync - 1u], 1000u, &poll) == KNPU_OK);
  CHECK(poll.wait_status == KNPU_OK);
  CHECK(poll.slot.completed_seq == kMockMaxAsync);
  CHECK(m.poll_rpc_calls == 1u);

  /* Verify every async output tensor is bit-exact. */
  for (uint32_t k = 0; k < kMockMaxAsync; k++) {
    const uint8_t *op = (const uint8_t *)knpu_shm_ptr(&cli, d_out[k].shm_offset, 64u);
    CHECK(op != NULL);
    for (uint32_t i = 0; i < 64u; i++) {
      CHECK(op[i] == (uint8_t)((uint8_t)(k * 13u + i) ^ 0x5Au));
    }
  }

  /* Verify wait_fence on already-completed fence succeeds immediately. */
  struct knpu_infer_resp wresp;
  CHECK(knpu_wait_fence(&cli, seqs[kMockMaxAsync - 1u], 500u, &wresp) == KNPU_OK);
  CHECK(wresp.fence_seq == kMockMaxAsync);

  knpu_client_close(&cli);
  mock_dev_destroy(&m);
}

static void
test_malformed_response_rejection(void)
{
  /* 1. Reject bad magic or bad page size on open. */
  {
    mock_dev_t m;
    mock_dev_init(&m, KNPU_UC_TYPE_CONTROL);
    m.fault = MOCK_FAULT_BAD_DEV_MAGIC;
    knpu_client_t cli;
    CHECK(knpu_client_open_custom(&cli, KNPU_UC_TYPE_CONTROL, &kMockOps, &m) == KNPU_ERR_IO);
    CHECK(m.close_count == 1u);
    mock_dev_destroy(&m);
  }
  {
    mock_dev_t m;
    mock_dev_init(&m, KNPU_UC_TYPE_CONTROL);
    m.fault = MOCK_FAULT_BAD_DEV_PAGE_SIZE;
    knpu_client_t cli;
    CHECK(knpu_client_open_custom(&cli, KNPU_UC_TYPE_CONTROL, &kMockOps, &m) == KNPU_ERR_IO);
    CHECK(m.close_count == 1u);
    mock_dev_destroy(&m);
  }

  /* 2. Reject truncated replies, malicious page-0 / OOB offsets, zero handles, and zero fences. */
  mock_dev_t m;
  mock_dev_init(&m, KNPU_UC_TYPE_DEFAULT);
  knpu_client_t cli;
  CHECK(knpu_client_open_custom(&cli, KNPU_UC_TYPE_DEFAULT, &kMockOps, &m) == KNPU_OK);

  struct knpu_caps caps;
  m.fault = MOCK_FAULT_TRUNC_CAPS;
  CHECK(knpu_query_caps(&cli, &caps) == KNPU_ERR_IO);

  struct knpu_telemetry telem;
  m.fault = MOCK_FAULT_TRUNC_TELEM;
  CHECK(knpu_get_telemetry(&cli, &telem) == KNPU_ERR_IO);

  struct knpu_tensor_desc td, out_td;
  memset(&td, 0, sizeof(td));
  td.byte_size = 128u;
  uint64_t h = 0u;

  m.fault = MOCK_FAULT_TRUNC_ALLOC;
  CHECK(knpu_alloc_tensor(&cli, &td, &h, &out_td) == KNPU_ERR_IO);

  m.fault = MOCK_FAULT_ALLOC_ZERO_HANDLE;
  CHECK(knpu_alloc_tensor(&cli, &td, &h, &out_td) == KNPU_ERR_IO);

  /* Malicious host returns page-0 offset -> client rejects and issues rollback FREE_TENSOR! */
  uint32_t frees_before = m.free_tensor_calls;
  m.fault = MOCK_FAULT_ALLOC_PAGE0_OFF;
  CHECK(knpu_alloc_tensor(&cli, &td, &h, &out_td) == KNPU_ERR_IO);
  CHECK(m.free_tensor_calls == frees_before + 1u);

  frees_before = m.free_tensor_calls;
  m.fault = MOCK_FAULT_ALLOC_OOB_OFF;
  CHECK(knpu_alloc_tensor(&cli, &td, &h, &out_td) == KNPU_ERR_IO);
  CHECK(m.free_tensor_calls == frees_before + 1u);

  /* Clean tensors for model/infer fault tests. */
  m.fault = MOCK_FAULT_NONE;
  uint64_t h_in = 0u, h_out = 0u;
  CHECK(knpu_alloc_tensor(&cli, &td, &h_in, &out_td) == KNPU_OK);
  CHECK(knpu_alloc_tensor(&cli, &td, &h_out, &out_td) == KNPU_OK);

  struct knpu_sim_graph g;
  memset(&g, 0, sizeof(g));
  g.magic = KNPU_SIM_MAGIC;
  g.sim_op = KNPU_SIM_OP_ADD_BIAS;
  g.elem_count = 16u;
  g.dtype = KNPU_DTYPE_UINT8;

  uint64_t h_mdl = 0u;
  struct knpu_model_info minfo;
  m.fault = MOCK_FAULT_TRUNC_LOAD;
  CHECK(knpu_load_model_inline(&cli, KNPU_FMT_SIM_GRAPH, &g, sizeof(g), &h_mdl, &minfo) ==
        KNPU_ERR_IO);

  m.fault = MOCK_FAULT_NONE;
  CHECK(knpu_load_model_inline(&cli, KNPU_FMT_SIM_GRAPH, &g, sizeof(g), &h_mdl, &minfo) ==
        KNPU_OK);

  struct knpu_tensor_spec specs[4];
  uint32_t sc = 0u;
  m.fault = MOCK_FAULT_BAD_IO_EXTRA_LEN;
  CHECK(knpu_get_model_io(&cli, h_mdl, specs, 4u, &sc) == KNPU_ERR_IO);

  struct knpu_infer_resp ir;
  m.fault = MOCK_FAULT_ZERO_FENCE_SEQ;
  CHECK(knpu_infer_sync(&cli, h_mdl, &h_in, 1u, &h_out, 1u, 1u, 0u, &ir) == KNPU_ERR_IO);

  m.fault = MOCK_FAULT_TRUNC_INFER;
  CHECK(knpu_infer_sync(&cli, h_mdl, &h_in, 1u, &h_out, 1u, 1u, 0u, &ir) == KNPU_ERR_IO);

  /* Idempotent double-close & post-close safety. */
  knpu_client_close(&cli);
  knpu_client_close(&cli);
  CHECK(m.close_count == 1u);
  CHECK(knpu_query_caps(&cli, &caps) == KNPU_ERR_INVAL);
  mock_dev_destroy(&m);
}

static void
test_cli_json_and_human_formatting(void)
{
  /* 1. Unavailable JSON output matches metal-info contract. */
  char buf[8192];
  FILE *f = tmpfile();
  CHECK(f != NULL);
  knpu_write_info_json(f, NULL, NULL, NULL);
  rewind(f);
  size_t n = fread(buf, 1u, sizeof(buf) - 1u, f);
  buf[n] = '\0';
  fclose(f);
  CHECK(strcmp(buf, "{\"available\":false,\"devices\":[]}\n") == 0);

  /* 2. Available JSON output with escaped strings + telemetry. */
  struct knpu_uc_dev_info di;
  memset(&di, 0, sizeof(di));
  di.cfg.magic = KNPU_MAGIC;
  di.cfg.version = KNPU_PROTO_VERSION;
  di.cfg.backend_family = KNPU_FAM_HAILO8;
  di.cfg.features = KNPU_FEAT_ZERO_COPY_SHM | KNPU_FEAT_ASYNC_INFER |
                    KNPU_FEAT_COMP_PAGE | KNPU_FEAT_TELEMETRY |
                    KNPU_FEAT_QUANT_INT8;
  di.cfg.model_fmt_mask = KNPU_FMT_BIT(KNPU_FMT_HAILO_HEF);
  di.cfg.peak_gops_int8 = 13000u;
  di.cfg.max_inflight = 8u;
  di.shm_length = 128ULL * 1024ULL * 1024ULL;
  di.host_page_size = 16384u;
  di.max_queue_depth = 8u;

  struct knpu_caps caps;
  memset(&caps, 0, sizeof(caps));
  snprintf(caps.name, sizeof(caps.name), "Hailo-8L \"Test\"\n\\NPU\x07");
  snprintf(caps.vendor, sizeof(caps.vendor), "Hailo");
  snprintf(caps.arch, sizeof(caps.arch), "HAILO8L");
  snprintf(caps.fw_version, sizeof(caps.fw_version), "4.23.0");
  caps.backend_family = KNPU_FAM_HAILO8;
  caps.host_page_size = 16384u;
  caps.peak_gops_int8 = 13000u;
  caps.core_clock_mhz = 400u;
  caps.shm_aperture_bytes = di.shm_length;
  caps.max_model_bytes = 64ULL * 1024ULL * 1024ULL;
  caps.features = di.cfg.features;
  caps.model_fmt_mask = di.cfg.model_fmt_mask;
  caps.max_models = 256u;
  caps.max_tensors = 4096u;
  caps.max_inflight = 8u;

  struct knpu_telemetry telem;
  memset(&telem, 0, sizeof(telem));
  telem.valid_flags = KNPU_TELEM_TEMP0 | KNPU_TELEM_TEMP1 | KNPU_TELEM_CLOCK;
  telem.temp0_mc = 73400;
  telem.temp1_mc = 74600;
  telem.clock_mhz = 400u;
  telem.active_models = 1u;
  telem.infer_count = 120u;

  f = tmpfile();
  CHECK(f != NULL);
  knpu_write_info_json(f, &di, &caps, &telem);
  rewind(f);
  n = fread(buf, 1u, sizeof(buf) - 1u, f);
  buf[n] = '\0';
  fclose(f);

  CHECK(strstr(buf, "\"available\": true") != NULL);
  CHECK(strstr(buf, "\"name\": \"Hailo-8L \\\"Test\\\"\\n\\\\NPU\\u0007\"") != NULL);
  CHECK(strstr(buf, "\"backendFamily\": \"hailo8\"") != NULL);
  CHECK(strstr(buf, "\"pciVendorID\": 6900") != NULL);
  CHECK(strstr(buf, "\"pciDeviceID\": 4241") != NULL);
  CHECK(strstr(buf, "\"virtioDeviceID\": 81") != NULL);
  CHECK(strstr(buf, "\"hailo_hef\"") != NULL);
  CHECK(strstr(buf, "\"temp0MilliC\": 73400") != NULL);
  CHECK(strstr(buf, "\"powerMilliW\": null") != NULL);

  /* 3. Human-readable output sanity checks. */
  f = tmpfile();
  CHECK(f != NULL);
  knpu_write_info_human(f, &di, &caps, &telem);
  rewind(f);
  n = fread(buf, 1u, sizeof(buf) - 1u, f);
  buf[n] = '\0';
  fclose(f);

  CHECK(strstr(buf, "0x1af4:0x1091 (VirtIO ID 0x51)") != NULL);
  CHECK(strstr(buf, "128 MiB") != NULL);
  CHECK(strstr(buf, "hailo8") != NULL);
  CHECK(strstr(buf, "hailo_hef") != NULL);
  CHECK(strstr(buf, "73.4 C") != NULL);
}

int
main(void)
{
  printf("Running KidoNPUTest suite...\n");
  RUN_TEST(test_bar4_aperture_and_shm_overflow_guards);
  RUN_TEST(test_opcode_and_payload_validation_guards);
  RUN_TEST(test_control_session_and_caps_telemetry);
  RUN_TEST(test_model_load_and_sync_inference_bit_exact);
  RUN_TEST(test_async_completion_ring_and_backpressure);
  RUN_TEST(test_malformed_response_rejection);
  RUN_TEST(test_cli_json_and_human_formatting);
  printf("KidoNPUTest: %d/%d tests PASSED\n", g_tests_passed, g_tests_passed);
  return 0;
}
