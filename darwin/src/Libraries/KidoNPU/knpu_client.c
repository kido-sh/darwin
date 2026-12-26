/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room C11 userspace client library for Darwin IOVirtIONPU / VirtioNPU.
 */
#include "knpu_client.h"

#include <inttypes.h>
#include <stdlib.h>
#include <string.h>

#if defined(__APPLE__) && !defined(KNPU_NO_IOKIT)
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOMapTypes.h>
#include <mach/mach.h>
#endif

static void
init_req_hdr(struct knpu_req_hdr *req, const knpu_client_t *client,
             uint32_t opcode, uint64_t handle, uint64_t arg0, uint64_t arg1)
{
  memset(req, 0, sizeof(*req));
  req->magic     = KNPU_MAGIC;
  req->version   = KNPU_PROTO_VERSION;
  req->opcode    = opcode;
  req->client_id = client->dev_info.client_id;
  req->handle    = handle;
  req->arg0      = arg0;
  req->arg1      = arg1;
}

static bool
read_comp_page_atomic(const volatile struct knpu_comp_slot *src,
                      struct knpu_comp_slot *dst)
{
  if (!src || !dst) {
    return false;
  }
  memset(dst, 0, sizeof(*dst));
  uint64_t comp_seq = __atomic_load_n(&src->completed_seq, __ATOMIC_ACQUIRE);
  dst->completed_seq   = comp_seq;
  dst->submitted_seq   = __atomic_load_n(&src->submitted_seq, __ATOMIC_ACQUIRE);
  dst->last_error      = __atomic_load_n(&src->last_error, __ATOMIC_RELAXED);
  dst->generation      = __atomic_load_n(&src->generation, __ATOMIC_RELAXED);
  dst->device_start_ns = __atomic_load_n(&src->device_start_ns, __ATOMIC_RELAXED);
  dst->device_end_ns   = __atomic_load_n(&src->device_end_ns, __ATOMIC_RELAXED);
  dst->error_seq       = __atomic_load_n(&src->error_seq, __ATOMIC_RELAXED);
  return true;
}

int32_t
knpu_client_open_custom(knpu_client_t *client, uint32_t open_type,
                        const knpu_transport_ops_t *ops, void *ctx)
{
  if (!client || !ops || !ops->get_device_info || !ops->submit_sync) {
    return KNPU_ERR_INVAL;
  }
  if (open_type != KNPU_UC_TYPE_DEFAULT && open_type != KNPU_UC_TYPE_CONTROL) {
    return KNPU_ERR_INVAL;
  }

  memset(client, 0, sizeof(*client));
  client->ops       = *ops;
  client->ctx       = ctx;
  client->open_type = open_type;

  int32_t rc = ops->get_device_info(ctx, &client->dev_info);
  if (rc != KNPU_OK) {
    if (ops->close) {
      ops->close(ctx);
    }
    memset(client, 0, sizeof(*client));
    return rc;
  }

  if (client->dev_info.cfg.magic != KNPU_MAGIC ||
      client->dev_info.cfg.version != KNPU_PROTO_VERSION ||
      !knpu_uc_is_valid_page_size(client->dev_info.host_page_size)) {
    if (ops->close) {
      ops->close(ctx);
    }
    memset(client, 0, sizeof(*client));
    return KNPU_ERR_IO;
  }

  uint64_t pg = (uint64_t)client->dev_info.host_page_size;
  if (client->dev_info.shm_length < pg * 2u ||
      (client->dev_info.shm_length & (pg - 1u)) != 0u) {
    if (ops->close) {
      ops->close(ctx);
    }
    memset(client, 0, sizeof(*client));
    return KNPU_ERR_IO;
  }

  client->is_open = true;

  if (open_type == KNPU_UC_TYPE_DEFAULT && ops->map_region) {
    void *comp_addr = NULL;
    uint64_t comp_len = 0u;
    rc = ops->map_region(ctx, KNPU_UC_MEM_COMP_PAGE, &comp_addr, &comp_len);
    if (rc == KNPU_OK && comp_addr != NULL && comp_len >= pg) {
      client->comp_page = (const volatile struct knpu_comp_slot *)comp_addr;
      client->comp_page_len = comp_len;
    } else if (rc == KNPU_OK && comp_addr != NULL && ops->unmap_region) {
      ops->unmap_region(ctx, KNPU_UC_MEM_COMP_PAGE, comp_addr, comp_len);
    }

    void *data_addr = NULL;
    uint64_t data_len = 0u;
    rc = ops->map_region(ctx, KNPU_UC_MEM_SHM_DATA, &data_addr, &data_len);
    if (rc != KNPU_OK || data_addr == NULL ||
        data_len < client->dev_info.shm_length - pg) {
      if (rc == KNPU_OK && data_addr != NULL && ops->unmap_region) {
        ops->unmap_region(ctx, KNPU_UC_MEM_SHM_DATA, data_addr, data_len);
      }
      knpu_client_close(client);
      return (rc != KNPU_OK) ? rc : KNPU_ERR_IO;
    }
    client->shm_data = (uint8_t *)data_addr;
    client->shm_data_len = data_len;
  }

  return KNPU_OK;
}

void
knpu_client_close(knpu_client_t *client)
{
  if (!client || !client->is_open) {
    return;
  }
  if (client->shm_data != NULL && client->ops.unmap_region) {
    client->ops.unmap_region(client->ctx, KNPU_UC_MEM_SHM_DATA,
                             client->shm_data, client->shm_data_len);
  }
  if (client->comp_page != NULL && client->ops.unmap_region) {
    client->ops.unmap_region(client->ctx, KNPU_UC_MEM_COMP_PAGE,
                             (void *)(uintptr_t)client->comp_page,
                             client->comp_page_len);
  }
  if (client->ops.close) {
    client->ops.close(client->ctx);
  }
  memset(client, 0, sizeof(*client));
}

const struct knpu_uc_dev_info *
knpu_client_dev_info(const knpu_client_t *client)
{
  if (!client || !client->is_open) {
    return NULL;
  }
  return &client->dev_info;
}

int32_t
knpu_query_caps(knpu_client_t *client, struct knpu_caps *out_caps)
{
  if (!client || !client->is_open || !out_caps) {
    return KNPU_ERR_INVAL;
  }
  struct knpu_req_hdr req;
  struct knpu_resp_hdr resp;
  memset(&resp, 0, sizeof(resp));
  memset(out_caps, 0, sizeof(*out_caps));
  init_req_hdr(&req, client, KNPU_OP_QUERY_CAPS, 0u, 0u, 0u);

  int32_t rc = client->ops.submit_sync(client->ctx, &req, NULL, 0u,
                                       &resp, out_caps,
                                       (uint32_t)sizeof(*out_caps));
  if (rc != KNPU_OK) {
    return rc;
  }
  if (resp.status != KNPU_OK) {
    return resp.status;
  }
  if (resp.extra_len != (uint32_t)sizeof(*out_caps)) {
    return KNPU_ERR_IO;
  }
  out_caps->name[KNPU_NAME_LEN - 1u] = '\0';
  out_caps->vendor[KNPU_SHORT_NAME_LEN - 1u] = '\0';
  out_caps->arch[KNPU_SHORT_NAME_LEN - 1u] = '\0';
  out_caps->fw_version[KNPU_SHORT_NAME_LEN - 1u] = '\0';
  return KNPU_OK;
}

int32_t
knpu_get_telemetry(knpu_client_t *client, struct knpu_telemetry *out_telem)
{
  if (!client || !client->is_open || !out_telem) {
    return KNPU_ERR_INVAL;
  }
  struct knpu_req_hdr req;
  struct knpu_resp_hdr resp;
  memset(&resp, 0, sizeof(resp));
  memset(out_telem, 0, sizeof(*out_telem));
  init_req_hdr(&req, client, KNPU_OP_TELEMETRY, 0u, 0u, 0u);

  int32_t rc = client->ops.submit_sync(client->ctx, &req, NULL, 0u,
                                       &resp, out_telem,
                                       (uint32_t)sizeof(*out_telem));
  if (rc != KNPU_OK) {
    return rc;
  }
  if (resp.status != KNPU_OK) {
    return resp.status;
  }
  if (resp.extra_len != (uint32_t)sizeof(*out_telem)) {
    return KNPU_ERR_IO;
  }
  return KNPU_OK;
}

int32_t
knpu_alloc_tensor(knpu_client_t *client,
                  const struct knpu_tensor_desc *req_desc,
                  uint64_t *out_handle,
                  struct knpu_tensor_desc *out_desc)
{
  if (!client || !client->is_open || !req_desc || !out_handle || !out_desc) {
    return KNPU_ERR_INVAL;
  }
  if (client->open_type != KNPU_UC_TYPE_DEFAULT) {
    return KNPU_ERR_PERM;
  }
  if (!knpu_uc_validate_tensor_alloc_req(req_desc, client->dev_info.shm_length,
                                         client->dev_info.host_page_size)) {
    return KNPU_ERR_INVAL;
  }

  struct knpu_req_hdr req;
  struct knpu_resp_hdr resp;
  struct knpu_tensor_desc reply_desc;
  memset(&resp, 0, sizeof(resp));
  memset(&reply_desc, 0, sizeof(reply_desc));
  init_req_hdr(&req, client, KNPU_OP_ALLOC_TENSOR, 0u, 0u, 0u);

  int32_t rc = client->ops.submit_sync(client->ctx, &req, req_desc,
                                       (uint32_t)sizeof(*req_desc),
                                       &resp, &reply_desc,
                                       (uint32_t)sizeof(reply_desc));
  if (rc != KNPU_OK) {
    return rc;
  }
  if (resp.status != KNPU_OK) {
    return resp.status;
  }
  if (resp.handle == 0u || resp.extra_len != (uint32_t)sizeof(reply_desc)) {
    return KNPU_ERR_IO;
  }
  if (reply_desc.byte_size < req_desc->byte_size ||
      reply_desc.shm_offset != resp.arg0 ||
      !knpu_uc_validate_shm_range(reply_desc.shm_offset, reply_desc.byte_size,
                                  client->dev_info.shm_length,
                                  client->dev_info.host_page_size, false)) {
    (void)knpu_free_tensor(client, resp.handle);
    return KNPU_ERR_IO;
  }

  *out_handle = resp.handle;
  *out_desc = reply_desc;
  return KNPU_OK;
}

int32_t
knpu_free_tensor(knpu_client_t *client, uint64_t handle)
{
  if (!client || !client->is_open || handle == 0u) {
    return KNPU_ERR_INVAL;
  }
  if (client->open_type != KNPU_UC_TYPE_DEFAULT) {
    return KNPU_ERR_PERM;
  }
  struct knpu_req_hdr req;
  struct knpu_resp_hdr resp;
  memset(&resp, 0, sizeof(resp));
  init_req_hdr(&req, client, KNPU_OP_FREE_TENSOR, handle, 0u, 0u);

  int32_t rc = client->ops.submit_sync(client->ctx, &req, NULL, 0u,
                                       &resp, NULL, 0u);
  if (rc != KNPU_OK) {
    return rc;
  }
  return resp.status;
}

void *
knpu_shm_ptr(knpu_client_t *client, uint64_t shm_offset, uint64_t byte_size)
{
  if (!client || !client->is_open || !client->shm_data) {
    return NULL;
  }
  uint32_t pg = client->dev_info.host_page_size;
  if (!knpu_uc_validate_shm_range(shm_offset, byte_size,
                                  client->dev_info.shm_length, pg, false)) {
    return NULL;
  }
  uint64_t rel = shm_offset - (uint64_t)pg;
  if (rel > client->shm_data_len || byte_size > client->shm_data_len - rel) {
    return NULL;
  }
  return client->shm_data + rel;
}

int32_t
knpu_load_model_shm(knpu_client_t *client, uint32_t model_fmt,
                    uint64_t shm_offset, uint64_t byte_size,
                    uint64_t *out_handle,
                    struct knpu_model_info *out_info)
{
  if (!client || !client->is_open || !out_handle || !out_info) {
    return KNPU_ERR_INVAL;
  }
  if (client->open_type != KNPU_UC_TYPE_DEFAULT) {
    return KNPU_ERR_PERM;
  }

  struct knpu_load_model_req lreq;
  memset(&lreq, 0, sizeof(lreq));
  lreq.model_fmt  = model_fmt;
  lreq.flags      = KNPU_LOAD_FROM_SHM;
  lreq.shm_offset = shm_offset;
  lreq.byte_size  = byte_size;

  if (!knpu_uc_validate_load_model_req(&lreq, (uint32_t)sizeof(lreq),
                                       client->dev_info.shm_length,
                                       client->dev_info.host_page_size)) {
    return KNPU_ERR_INVAL;
  }

  struct knpu_req_hdr req;
  struct knpu_resp_hdr resp;
  struct knpu_model_info info;
  memset(&resp, 0, sizeof(resp));
  memset(&info, 0, sizeof(info));
  init_req_hdr(&req, client, KNPU_OP_LOAD_MODEL, 0u, 0u, 0u);

  int32_t rc = client->ops.submit_sync(client->ctx, &req, &lreq,
                                       (uint32_t)sizeof(lreq),
                                       &resp, &info, (uint32_t)sizeof(info));
  if (rc != KNPU_OK) {
    return rc;
  }
  if (resp.status != KNPU_OK) {
    return resp.status;
  }
  if (resp.handle == 0u || resp.extra_len != (uint32_t)sizeof(info)) {
    return KNPU_ERR_IO;
  }
  info.name[KNPU_NAME_LEN - 1u] = '\0';
  *out_handle = resp.handle;
  *out_info = info;
  return KNPU_OK;
}

int32_t
knpu_load_model_inline(knpu_client_t *client, uint32_t model_fmt,
                       const void *data, uint32_t byte_size,
                       uint64_t *out_handle,
                       struct knpu_model_info *out_info)
{
  if (!client || !client->is_open || !data || byte_size == 0u ||
      !out_handle || !out_info) {
    return KNPU_ERR_INVAL;
  }
  if (client->open_type != KNPU_UC_TYPE_DEFAULT) {
    return KNPU_ERR_PERM;
  }
  if (byte_size > KNPU_MAX_IN_PAYLOAD - (uint32_t)sizeof(struct knpu_load_model_req)) {
    return KNPU_ERR_INVAL;
  }

  uint32_t total_len = (uint32_t)sizeof(struct knpu_load_model_req) + byte_size;
  uint8_t *buf = (uint8_t *)malloc((size_t)total_len);
  if (!buf) {
    return KNPU_ERR_NOMEM;
  }

  struct knpu_load_model_req lreq;
  memset(&lreq, 0, sizeof(lreq));
  lreq.model_fmt  = model_fmt;
  lreq.flags      = KNPU_LOAD_INLINE;
  lreq.shm_offset = KNPU_SHM_OFFSET_NONE;
  lreq.byte_size  = byte_size;

  memcpy(buf, &lreq, sizeof(lreq));
  memcpy(buf + sizeof(lreq), data, byte_size);

  struct knpu_req_hdr req;
  struct knpu_resp_hdr resp;
  struct knpu_model_info info;
  memset(&resp, 0, sizeof(resp));
  memset(&info, 0, sizeof(info));
  init_req_hdr(&req, client, KNPU_OP_LOAD_MODEL, 0u, 0u, 0u);

  int32_t rc = client->ops.submit_sync(client->ctx, &req, buf, total_len,
                                       &resp, &info, (uint32_t)sizeof(info));
  free(buf);
  if (rc != KNPU_OK) {
    return rc;
  }
  if (resp.status != KNPU_OK) {
    return resp.status;
  }
  if (resp.handle == 0u || resp.extra_len != (uint32_t)sizeof(info)) {
    return KNPU_ERR_IO;
  }
  info.name[KNPU_NAME_LEN - 1u] = '\0';
  *out_handle = resp.handle;
  *out_info = info;
  return KNPU_OK;
}

int32_t
knpu_unload_model(knpu_client_t *client, uint64_t handle)
{
  if (!client || !client->is_open || handle == 0u) {
    return KNPU_ERR_INVAL;
  }
  if (client->open_type != KNPU_UC_TYPE_DEFAULT) {
    return KNPU_ERR_PERM;
  }
  struct knpu_req_hdr req;
  struct knpu_resp_hdr resp;
  memset(&resp, 0, sizeof(resp));
  init_req_hdr(&req, client, KNPU_OP_UNLOAD_MODEL, handle, 0u, 0u);

  int32_t rc = client->ops.submit_sync(client->ctx, &req, NULL, 0u,
                                       &resp, NULL, 0u);
  if (rc != KNPU_OK) {
    return rc;
  }
  return resp.status;
}

int32_t
knpu_get_model_io(knpu_client_t *client, uint64_t model_handle,
                  struct knpu_tensor_spec *out_specs,
                  uint32_t max_specs, uint32_t *out_count)
{
  if (!client || !client->is_open || model_handle == 0u ||
      !out_specs || max_specs == 0u || !out_count) {
    return KNPU_ERR_INVAL;
  }
  if (client->open_type != KNPU_UC_TYPE_DEFAULT) {
    return KNPU_ERR_PERM;
  }
  uint32_t cap_specs = max_specs;
  if (cap_specs > KNPU_MAX_MODEL_IO * 2u) {
    cap_specs = KNPU_MAX_MODEL_IO * 2u;
  }
  uint32_t out_cap = cap_specs * (uint32_t)sizeof(struct knpu_tensor_spec);

  struct knpu_req_hdr req;
  struct knpu_resp_hdr resp;
  memset(&resp, 0, sizeof(resp));
  init_req_hdr(&req, client, KNPU_OP_GET_MODEL_IO, model_handle, 0u, 0u);

  int32_t rc = client->ops.submit_sync(client->ctx, &req, NULL, 0u,
                                       &resp, out_specs, out_cap);
  if (rc != KNPU_OK) {
    return rc;
  }
  if (resp.status != KNPU_OK) {
    return resp.status;
  }
  if (resp.arg0 > cap_specs ||
      resp.extra_len != (uint32_t)(resp.arg0 * sizeof(struct knpu_tensor_spec))) {
    return KNPU_ERR_IO;
  }
  uint32_t count = (uint32_t)resp.arg0;
  for (uint32_t i = 0; i < count; i++) {
    out_specs[i].name[KNPU_NAME_LEN - 1u] = '\0';
  }
  *out_count = count;
  return KNPU_OK;
}

static int32_t
submit_infer_common(knpu_client_t *client, uint64_t model_handle,
                    const uint64_t *in_handles, uint32_t num_inputs,
                    const uint64_t *out_handles, uint32_t num_outputs,
                    uint32_t batch_size, uint64_t user_tag,
                    bool async_mode, struct knpu_infer_resp *out_resp)
{
  if (!client || !client->is_open || model_handle == 0u || !out_resp) {
    return KNPU_ERR_INVAL;
  }
  if (client->open_type != KNPU_UC_TYPE_DEFAULT) {
    return KNPU_ERR_PERM;
  }
  if (num_inputs > KNPU_MAX_MODEL_IO || num_outputs > KNPU_MAX_MODEL_IO) {
    return KNPU_ERR_INVAL;
  }
  if ((num_inputs > 0u && !in_handles) || (num_outputs > 0u && !out_handles)) {
    return KNPU_ERR_INVAL;
  }
  if (async_mode && !client->ops.submit_async) {
    return KNPU_ERR_UNSUPP;
  }

  uint8_t payload[sizeof(struct knpu_infer_req) +
                  KNPU_MAX_MODEL_IO * 2u * sizeof(uint64_t)];
  struct knpu_infer_req ireq;
  memset(&ireq, 0, sizeof(ireq));
  ireq.flags       = async_mode ? KNPU_INFER_ASYNC : KNPU_INFER_SYNC;
  ireq.num_inputs  = num_inputs;
  ireq.num_outputs = num_outputs;
  ireq.batch_size  = batch_size;
  ireq.user_tag    = user_tag;

  uint32_t payload_len = (uint32_t)sizeof(ireq) +
                         (num_inputs + num_outputs) * (uint32_t)sizeof(uint64_t);
  memcpy(payload, &ireq, sizeof(ireq));
  if (num_inputs > 0u) {
    memcpy(payload + sizeof(ireq), in_handles,
           (size_t)num_inputs * sizeof(uint64_t));
  }
  if (num_outputs > 0u) {
    memcpy(payload + sizeof(ireq) + (size_t)num_inputs * sizeof(uint64_t),
           out_handles, (size_t)num_outputs * sizeof(uint64_t));
  }

  struct knpu_req_hdr req;
  struct knpu_resp_hdr resp;
  memset(&resp, 0, sizeof(resp));
  memset(out_resp, 0, sizeof(*out_resp));
  init_req_hdr(&req, client, KNPU_OP_INFER, model_handle, 0u, 0u);

  int32_t rc = async_mode
                   ? client->ops.submit_async(client->ctx, &req, payload,
                                              payload_len, &resp, out_resp,
                                              (uint32_t)sizeof(*out_resp))
                   : client->ops.submit_sync(client->ctx, &req, payload,
                                             payload_len, &resp, out_resp,
                                             (uint32_t)sizeof(*out_resp));
  if (rc != KNPU_OK) {
    return rc;
  }
  if (resp.status != KNPU_OK) {
    return resp.status;
  }
  if (resp.extra_len != (uint32_t)sizeof(*out_resp) || out_resp->fence_seq == 0u) {
    return KNPU_ERR_IO;
  }
  return KNPU_OK;
}

int32_t
knpu_infer_sync(knpu_client_t *client, uint64_t model_handle,
                const uint64_t *in_handles, uint32_t num_inputs,
                const uint64_t *out_handles, uint32_t num_outputs,
                uint32_t batch_size, uint64_t user_tag,
                struct knpu_infer_resp *out_resp)
{
  return submit_infer_common(client, model_handle, in_handles, num_inputs,
                             out_handles, num_outputs, batch_size, user_tag,
                             false, out_resp);
}

int32_t
knpu_infer_async(knpu_client_t *client, uint64_t model_handle,
                 const uint64_t *in_handles, uint32_t num_inputs,
                 const uint64_t *out_handles, uint32_t num_outputs,
                 uint32_t batch_size, uint64_t user_tag,
                 struct knpu_infer_resp *out_resp)
{
  return submit_infer_common(client, model_handle, in_handles, num_inputs,
                             out_handles, num_outputs, batch_size, user_tag,
                             true, out_resp);
}

int32_t
knpu_poll_completion(knpu_client_t *client, uint64_t target_seq,
                     uint32_t timeout_ms,
                     struct knpu_uc_poll_out *out_poll)
{
  if (!client || !client->is_open || !out_poll) {
    return KNPU_ERR_INVAL;
  }
  if (client->open_type != KNPU_UC_TYPE_DEFAULT) {
    return KNPU_ERR_PERM;
  }
  memset(out_poll, 0, sizeof(*out_poll));

  /* Fast zero-syscall lockless check on read-only SHM page 0. */
  if (client->comp_page != NULL) {
    read_comp_page_atomic(client->comp_page, &out_poll->slot);
    if (target_seq == 0u || out_poll->slot.completed_seq >= target_seq) {
      out_poll->wait_status = KNPU_OK;
      return KNPU_OK;
    }
    if (timeout_ms == 0u) {
      out_poll->wait_status = KNPU_ERR_BUSY;
      return KNPU_OK;
    }
  }

  if (!client->ops.poll_completion) {
    return KNPU_ERR_UNSUPP;
  }
  if (timeout_ms > KNPU_UC_MAX_WAIT_MS) {
    timeout_ms = KNPU_UC_MAX_WAIT_MS;
  }
  return client->ops.poll_completion(client->ctx, target_seq, timeout_ms, out_poll);
}

int32_t
knpu_wait_fence(knpu_client_t *client, uint64_t target_seq,
                uint32_t timeout_ms, struct knpu_infer_resp *out_resp)
{
  if (!client || !client->is_open || !out_resp) {
    return KNPU_ERR_INVAL;
  }
  if (client->open_type != KNPU_UC_TYPE_DEFAULT) {
    return KNPU_ERR_PERM;
  }
  if (timeout_ms > KNPU_UC_MAX_WAIT_MS) {
    timeout_ms = KNPU_UC_MAX_WAIT_MS;
  }

  struct knpu_req_hdr req;
  struct knpu_resp_hdr resp;
  memset(&resp, 0, sizeof(resp));
  memset(out_resp, 0, sizeof(*out_resp));
  init_req_hdr(&req, client, KNPU_OP_WAIT_FENCE, 0u, target_seq, timeout_ms);

  int32_t rc = client->ops.submit_sync(client->ctx, &req, NULL, 0u,
                                       &resp, out_resp,
                                       (uint32_t)sizeof(*out_resp));
  if (rc != KNPU_OK) {
    return rc;
  }
  if (resp.status != KNPU_OK) {
    return resp.status;
  }
  if (resp.extra_len != (uint32_t)sizeof(*out_resp)) {
    return KNPU_ERR_IO;
  }
  return KNPU_OK;
}

/* ---- Native Darwin IOKit Transport ---- */

#if defined(__APPLE__) && !defined(KNPU_NO_IOKIT)

typedef struct knpu_iokit_ctx {
  io_connect_t connect;
} knpu_iokit_ctx_t;

static int32_t
ioreturn_to_knpu(IOReturn kr)
{
  switch (kr) {
  case kIOReturnSuccess:      return KNPU_OK;
  case kIOReturnBadArgument:  return KNPU_ERR_INVAL;
  case kIOReturnNoMemory:     return KNPU_ERR_NOMEM;
  case kIOReturnNotPermitted: return KNPU_ERR_PERM;
  case kIOReturnUnsupported:  return KNPU_ERR_UNSUPP;
  case kIOReturnTimeout:      return KNPU_ERR_TIMEOUT;
  case kIOReturnNoResources:  return KNPU_ERR_BUSY;
  case kIOReturnNotFound:     return KNPU_ERR_NOENT;
  default:                    return KNPU_ERR_IO;
  }
}

static int32_t
iokit_get_device_info(void *vctx, struct knpu_uc_dev_info *out_info)
{
  knpu_iokit_ctx_t *ctx = (knpu_iokit_ctx_t *)vctx;
  size_t out_sz = sizeof(*out_info);
  IOReturn kr = IOConnectCallStructMethod(
      ctx->connect, KNPU_UC_SEL_GET_DEVICE_INFO, NULL, 0, out_info, &out_sz);
  if (kr != kIOReturnSuccess) {
    return ioreturn_to_knpu(kr);
  }
  return (out_sz == sizeof(*out_info)) ? KNPU_OK : KNPU_ERR_IO;
}

static int32_t
iokit_submit_common(void *vctx, uint32_t selector,
                    const struct knpu_req_hdr *req,
                    const void *in_buf, uint32_t in_len,
                    struct knpu_resp_hdr *resp,
                    void *out_buf, uint32_t out_cap)
{
  knpu_iokit_ctx_t *ctx = (knpu_iokit_ctx_t *)vctx;
  struct knpu_uc_call call;
  memset(&call, 0, sizeof(call));
  call.req     = *req;
  call.in_ptr  = (uint64_t)(uintptr_t)in_buf;
  call.in_len  = in_len;
  call.out_cap = out_cap;
  call.out_ptr = (uint64_t)(uintptr_t)out_buf;

  size_t out_sz = sizeof(*resp);
  IOReturn kr = IOConnectCallStructMethod(
      ctx->connect, selector, &call, sizeof(call), resp, &out_sz);
  if (kr != kIOReturnSuccess) {
    return ioreturn_to_knpu(kr);
  }
  return (out_sz >= sizeof(*resp)) ? KNPU_OK : KNPU_ERR_IO;
}

static int32_t
iokit_submit_sync(void *vctx, const struct knpu_req_hdr *req,
                  const void *in_buf, uint32_t in_len,
                  struct knpu_resp_hdr *resp,
                  void *out_buf, uint32_t out_cap)
{
  return iokit_submit_common(vctx, KNPU_UC_SEL_SUBMIT_SYNC, req,
                             in_buf, in_len, resp, out_buf, out_cap);
}

static int32_t
iokit_submit_async(void *vctx, const struct knpu_req_hdr *req,
                   const void *in_buf, uint32_t in_len,
                   struct knpu_resp_hdr *resp,
                   void *out_buf, uint32_t out_cap)
{
  return iokit_submit_common(vctx, KNPU_UC_SEL_SUBMIT_ASYNC, req,
                             in_buf, in_len, resp, out_buf, out_cap);
}

static int32_t
iokit_poll_completion(void *vctx, uint64_t target_seq, uint32_t timeout_ms,
                      struct knpu_uc_poll_out *out_poll)
{
  knpu_iokit_ctx_t *ctx = (knpu_iokit_ctx_t *)vctx;
  uint64_t scalars[2] = { target_seq, (uint64_t)timeout_ms };
  size_t out_sz = sizeof(*out_poll);
  IOReturn kr = IOConnectCallMethod(
      ctx->connect, KNPU_UC_SEL_POLL_COMPLETION,
      scalars, 2, NULL, 0,
      NULL, NULL, out_poll, &out_sz);
  if (kr != kIOReturnSuccess) {
    return ioreturn_to_knpu(kr);
  }
  return (out_sz == sizeof(*out_poll)) ? KNPU_OK : KNPU_ERR_IO;
}

static int32_t
iokit_map_region(void *vctx, uint32_t mem_type,
                 void **out_addr, uint64_t *out_len)
{
  knpu_iokit_ctx_t *ctx = (knpu_iokit_ctx_t *)vctx;
  mach_vm_address_t addr = 0;
  mach_vm_size_t size = 0;
  /* Explicitly request Write-Combine (ARM64 Normal-NC) matching BAR4 WC contract. */
  IOOptionBits opts = kIOMapAnywhere | kIOMapWriteCombineCache;
  IOReturn kr = IOConnectMapMemory64(
      ctx->connect, mem_type, mach_task_self(), &addr, &size, opts);
  if (kr != kIOReturnSuccess) {
    return ioreturn_to_knpu(kr);
  }
  *out_addr = (void *)(uintptr_t)addr;
  *out_len = (uint64_t)size;
  return KNPU_OK;
}

static void
iokit_unmap_region(void *vctx, uint32_t mem_type, void *addr, uint64_t len)
{
  (void)len;
  knpu_iokit_ctx_t *ctx = (knpu_iokit_ctx_t *)vctx;
  if (addr != NULL) {
    (void)IOConnectUnmapMemory64(ctx->connect, mem_type, mach_task_self(),
                                 (mach_vm_address_t)(uintptr_t)addr);
  }
}

static void
iokit_close(void *vctx)
{
  knpu_iokit_ctx_t *ctx = (knpu_iokit_ctx_t *)vctx;
  if (ctx) {
    if (ctx->connect != IO_OBJECT_NULL) {
      IOServiceClose(ctx->connect);
      ctx->connect = IO_OBJECT_NULL;
    }
    free(ctx);
  }
}

static const knpu_transport_ops_t kIOKitTransportOps = {
  .get_device_info = iokit_get_device_info,
  .submit_sync     = iokit_submit_sync,
  .submit_async    = iokit_submit_async,
  .poll_completion = iokit_poll_completion,
  .map_region      = iokit_map_region,
  .unmap_region    = iokit_unmap_region,
  .close           = iokit_close,
};

int32_t
knpu_client_open_iokit(knpu_client_t *client, uint32_t open_type)
{
  if (!client) {
    return KNPU_ERR_INVAL;
  }
  CFMutableDictionaryRef match = IOServiceMatching(KNPU_IOKIT_SERVICE_NAME);
  if (!match) {
    return KNPU_ERR_NOMEM;
  }
  io_service_t service = IOServiceGetMatchingService(0, match);
  if (service == IO_OBJECT_NULL) {
    return KNPU_ERR_NOENT;
  }

  io_connect_t connect = IO_OBJECT_NULL;
  IOReturn kr = IOServiceOpen(service, mach_task_self(), open_type, &connect);
  IOObjectRelease(service);
  if (kr != kIOReturnSuccess || connect == IO_OBJECT_NULL) {
    return ioreturn_to_knpu(kr);
  }

  knpu_iokit_ctx_t *ctx = (knpu_iokit_ctx_t *)calloc(1, sizeof(*ctx));
  if (!ctx) {
    IOServiceClose(connect);
    return KNPU_ERR_NOMEM;
  }
  ctx->connect = connect;

  return knpu_client_open_custom(client, open_type, &kIOKitTransportOps, ctx);
}

#else

int32_t
knpu_client_open_iokit(knpu_client_t *client, uint32_t open_type)
{
  (void)client;
  (void)open_type;
  return KNPU_ERR_UNSUPP;
}

#endif /* defined(__APPLE__) && !defined(KNPU_NO_IOKIT) */

/* ---- Formatting & CLI Helpers ---- */

const char *
knpu_family_name(uint32_t family)
{
  switch (family) {
  case KNPU_FAM_CPU_SIM:     return "cpu_sim";
  case KNPU_FAM_HAILO8:      return "hailo8";
  case KNPU_FAM_HAILO10:     return "hailo10";
  case KNPU_FAM_SAKURA2:     return "sakura2";
  case KNPU_FAM_TENSTORRENT: return "tenstorrent";
  case KNPU_FAM_APPLE_ANE:   return "apple_ane";
  case KNPU_FAM_CORAL_TPU:   return "coral_tpu";
  case KNPU_FAM_ONNX_RT:     return "onnx_rt";
  default:                   return "unknown";
  }
}

const char *
knpu_model_fmt_name(uint32_t fmt)
{
  switch (fmt) {
  case KNPU_FMT_SIM_GRAPH:  return "sim_graph";
  case KNPU_FMT_HAILO_HEF:  return "hailo_hef";
  case KNPU_FMT_ONNX:       return "onnx";
  case KNPU_FMT_COREML_MIL: return "coreml_mil";
  case KNPU_FMT_STABLEHLO:  return "stablehlo";
  case KNPU_FMT_TTNN:       return "ttnn";
  case KNPU_FMT_MERA:       return "mera";
  case KNPU_FMT_TFLITE:     return "tflite";
  default:                  return "none";
  }
}

const char *
knpu_status_name(int32_t status)
{
  switch (status) {
  case KNPU_OK:          return "ok";
  case KNPU_ERR_PERM:    return "perm";
  case KNPU_ERR_NOENT:   return "noent";
  case KNPU_ERR_IO:      return "io";
  case KNPU_ERR_NOMEM:   return "nomem";
  case KNPU_ERR_BUSY:    return "busy";
  case KNPU_ERR_INVAL:   return "inval";
  case KNPU_ERR_NOSPC:   return "nospc";
  case KNPU_ERR_UNSUPP:  return "unsupp";
  case KNPU_ERR_TIMEOUT: return "timeout";
  case KNPU_ERR_FORMAT:  return "format";
  case KNPU_ERR_COMPILE: return "compile";
  case KNPU_ERR_DEVICE:  return "device";
  case KNPU_ERR_HANDLE:  return "handle";
  case KNPU_ERR_SHAPE:   return "shape";
  default:               return "error";
  }
}

typedef struct {
  uint64_t bit;
  const char *name;
} knpu_flag_desc_t;

static const knpu_flag_desc_t kFeatureTable[] = {
  { KNPU_FEAT_ZERO_COPY_SHM,  "zero_copy_shm" },
  { KNPU_FEAT_DMABUF,         "dmabuf" },
  { KNPU_FEAT_ASYNC_INFER,    "async_infer" },
  { KNPU_FEAT_COMP_PAGE,      "comp_page" },
  { KNPU_FEAT_TELEMETRY,      "telemetry" },
  { KNPU_FEAT_DYNAMIC_SHAPE,  "dynamic_shape" },
  { KNPU_FEAT_ONLINE_COMPILE, "online_compile" },
  { KNPU_FEAT_LLM_KV_CACHE,   "llm_kv_cache" },
  { KNPU_FEAT_MULTI_MODEL,    "multi_model" },
  { KNPU_FEAT_QUANT_INT8,     "quant_int8" },
  { KNPU_FEAT_FP16_BF16,      "fp16_bf16" },
};

static const uint32_t kModelFormatIds[] = {
  KNPU_FMT_SIM_GRAPH,
  KNPU_FMT_HAILO_HEF,
  KNPU_FMT_ONNX,
  KNPU_FMT_COREML_MIL,
  KNPU_FMT_STABLEHLO,
  KNPU_FMT_TTNN,
  KNPU_FMT_MERA,
  KNPU_FMT_TFLITE,
};

static void
print_json_string(FILE *out, const char *s)
{
  fputc('"', out);
  if (s != NULL) {
    for (const unsigned char *p = (const unsigned char *)s; *p != '\0'; p++) {
      unsigned char c = *p;
      switch (c) {
      case '"':  fputs("\\\"", out); break;
      case '\\': fputs("\\\\", out); break;
      case '\b': fputs("\\b", out);  break;
      case '\f': fputs("\\f", out);  break;
      case '\n': fputs("\\n", out);  break;
      case '\r': fputs("\\r", out);  break;
      case '\t': fputs("\\t", out);  break;
      default:
        if (c < 0x20u) {
          fprintf(out, "\\u%04x", (unsigned int)c);
        } else {
          fputc((int)c, out);
        }
        break;
      }
    }
  }
  fputc('"', out);
}

static void
format_bytes(uint64_t bytes, char *buf, size_t cap)
{
  const uint64_t kGiB = 1ULL << 30;
  const uint64_t kMiB = 1ULL << 20;
  const uint64_t kKiB = 1ULL << 10;

  if (bytes == 0u) {
    snprintf(buf, cap, "0 B");
  } else if (bytes >= kGiB && (bytes % kGiB) == 0u) {
    snprintf(buf, cap, "%" PRIu64 " GiB (%" PRIu64 " bytes)", bytes / kGiB, bytes);
  } else if (bytes >= kGiB) {
    snprintf(buf, cap, "%.2f GiB (%" PRIu64 " bytes)", (double)bytes / (double)kGiB, bytes);
  } else if (bytes >= kMiB && (bytes % kMiB) == 0u) {
    snprintf(buf, cap, "%" PRIu64 " MiB (%" PRIu64 " bytes)", bytes / kMiB, bytes);
  } else if (bytes >= kMiB) {
    snprintf(buf, cap, "%.2f MiB (%" PRIu64 " bytes)", (double)bytes / (double)kMiB, bytes);
  } else if (bytes >= kKiB && (bytes % kKiB) == 0u) {
    snprintf(buf, cap, "%" PRIu64 " KiB (%" PRIu64 " bytes)", bytes / kKiB, bytes);
  } else {
    snprintf(buf, cap, "%" PRIu64 " bytes", bytes);
  }
}

void
knpu_write_info_json(FILE *out,
                     const struct knpu_uc_dev_info *dev_info,
                     const struct knpu_caps *caps,
                     const struct knpu_telemetry *telem)
{
  if (!out) {
    return;
  }
  if (!dev_info) {
    fputs("{\"available\":false,\"devices\":[]}\n", out);
    return;
  }

  uint32_t family = caps ? caps->backend_family : dev_info->cfg.backend_family;
  uint64_t features = caps ? caps->features : dev_info->cfg.features;
  uint64_t fmt_mask = caps ? caps->model_fmt_mask : dev_info->cfg.model_fmt_mask;
  uint64_t shm_bytes = dev_info->shm_length;
  uint64_t max_model = caps ? caps->max_model_bytes : dev_info->cfg.max_model_bytes;
  uint64_t onboard = caps ? caps->onboard_mem_bytes : dev_info->cfg.onboard_mem_bytes;
  uint32_t gops = caps ? caps->peak_gops_int8 : dev_info->cfg.peak_gops_int8;
  uint32_t max_inflight = caps ? caps->max_inflight : dev_info->max_queue_depth;

  fputs("{\n", out);
  fputs("  \"available\": true,\n", out);
  fputs("  \"deviceCount\": 1,\n", out);
  fputs("  \"devices\": [\n", out);
  fputs("    {\n", out);

  fputs("      \"name\": ", out);
  print_json_string(out, (caps && caps->name[0]) ? caps->name : "VirtioNPU Accelerator");
  fputs(",\n", out);

  fputs("      \"vendor\": ", out);
  print_json_string(out, (caps && caps->vendor[0]) ? caps->vendor : "unknown");
  fputs(",\n", out);

  fputs("      \"arch\": ", out);
  print_json_string(out, (caps && caps->arch[0]) ? caps->arch : "unknown");
  fputs(",\n", out);

  fputs("      \"firmwareVersion\": ", out);
  print_json_string(out, (caps && caps->fw_version[0]) ? caps->fw_version : "");
  fputs(",\n", out);

  fputs("      \"backendFamily\": ", out);
  print_json_string(out, knpu_family_name(family));
  fputs(",\n", out);

  fprintf(out, "      \"pciVendorID\": %u,\n", (unsigned)KNPU_PCI_VENDOR_ID);
  fprintf(out, "      \"pciDeviceID\": %u,\n", (unsigned)KNPU_PCI_DEVICE_ID);
  fprintf(out, "      \"virtioDeviceID\": %u,\n", (unsigned)KNPU_VIRTIO_DEV_ID);
  fprintf(out, "      \"protocolVersion\": %u,\n", (unsigned)dev_info->cfg.version);
  fprintf(out, "      \"hostPageSize\": %u,\n", (unsigned)dev_info->host_page_size);
  fprintf(out, "      \"shmApertureBytes\": %" PRIu64 ",\n", shm_bytes);
  fprintf(out, "      \"onboardMemBytes\": %" PRIu64 ",\n", onboard);
  fprintf(out, "      \"maxModelBytes\": %" PRIu64 ",\n", max_model);
  fprintf(out, "      \"peakGopsInt8\": %u,\n", (unsigned)gops);
  fprintf(out, "      \"coreClockMHz\": %u,\n", (unsigned)(caps ? caps->core_clock_mhz : 0u));
  fprintf(out, "      \"maxModels\": %u,\n", (unsigned)(caps ? caps->max_models : KNPU_MAX_MODELS));
  fprintf(out, "      \"maxTensors\": %u,\n", (unsigned)(caps ? caps->max_tensors : KNPU_MAX_TENSORS));
  fprintf(out, "      \"maxInflight\": %u,\n", (unsigned)max_inflight);
  fprintf(out, "      \"featureMask\": %" PRIu64 ",\n", features);

  fputs("      \"features\": [", out);
  bool first = true;
  for (size_t i = 0; i < sizeof(kFeatureTable) / sizeof(kFeatureTable[0]); i++) {
    if ((features & kFeatureTable[i].bit) == 0u) {
      continue;
    }
    if (!first) {
      fputs(", ", out);
    }
    print_json_string(out, kFeatureTable[i].name);
    first = false;
  }
  fputs("],\n", out);

  fputs("      \"modelFormats\": [", out);
  first = true;
  for (size_t i = 0; i < sizeof(kModelFormatIds) / sizeof(kModelFormatIds[0]); i++) {
    if ((fmt_mask & KNPU_FMT_BIT(kModelFormatIds[i])) == 0u) {
      continue;
    }
    if (!first) {
      fputs(", ", out);
    }
    print_json_string(out, knpu_model_fmt_name(kModelFormatIds[i]));
    first = false;
  }
  fputs("],\n", out);

  fputs("      \"telemetry\": ", out);
  if (!telem) {
    fputs("null\n", out);
  } else {
    fputs("{\n", out);
    fprintf(out, "        \"validFlags\": %u,\n", (unsigned)telem->valid_flags);
    if (telem->valid_flags & KNPU_TELEM_TEMP0) {
      fprintf(out, "        \"temp0MilliC\": %" PRId32 ",\n", telem->temp0_mc);
    } else {
      fputs("        \"temp0MilliC\": null,\n", out);
    }
    if (telem->valid_flags & KNPU_TELEM_TEMP1) {
      fprintf(out, "        \"temp1MilliC\": %" PRId32 ",\n", telem->temp1_mc);
    } else {
      fputs("        \"temp1MilliC\": null,\n", out);
    }
    if (telem->valid_flags & KNPU_TELEM_POWER) {
      fprintf(out, "        \"powerMilliW\": %u,\n", (unsigned)telem->power_mw);
    } else {
      fputs("        \"powerMilliW\": null,\n", out);
    }
    if (telem->valid_flags & KNPU_TELEM_CLOCK) {
      fprintf(out, "        \"clockMHz\": %u,\n", (unsigned)telem->clock_mhz);
    } else {
      fputs("        \"clockMHz\": null,\n", out);
    }
    if (telem->valid_flags & KNPU_TELEM_UTIL) {
      fprintf(out, "        \"utilPermille\": %u,\n", (unsigned)telem->util_permille);
    } else {
      fputs("        \"utilPermille\": null,\n", out);
    }
    fprintf(out, "        \"activeModels\": %u,\n", (unsigned)telem->active_models);
    fprintf(out, "        \"inferCount\": %" PRIu64 ",\n", telem->infer_count);
    fprintf(out, "        \"inferErrCount\": %" PRIu64 "\n", telem->infer_err_count);
    fputs("      }\n", out);
  }

  fputs("    }\n", out);
  fputs("  ]\n", out);
  fputs("}\n", out);
}

void
knpu_write_info_human(FILE *out,
                      const struct knpu_uc_dev_info *dev_info,
                      const struct knpu_caps *caps,
                      const struct knpu_telemetry *telem)
{
  if (!out || !dev_info) {
    return;
  }
  char sz_buf[96];
  uint32_t family = caps ? caps->backend_family : dev_info->cfg.backend_family;
  uint64_t features = caps ? caps->features : dev_info->cfg.features;
  uint64_t fmt_mask = caps ? caps->model_fmt_mask : dev_info->cfg.model_fmt_mask;

  fputs("VirtioNPU Device 0:\n", out);
  fprintf(out, "  Name:               %s\n",
          (caps && caps->name[0]) ? caps->name : "VirtioNPU Accelerator");
  fprintf(out, "  Vendor:             %s\n",
          (caps && caps->vendor[0]) ? caps->vendor : "(unavailable)");
  fprintf(out, "  Architecture:       %s\n",
          (caps && caps->arch[0]) ? caps->arch : "(unavailable)");
  fprintf(out, "  Firmware Version:   %s\n",
          (caps && caps->fw_version[0]) ? caps->fw_version : "(unavailable)");
  fprintf(out, "  Backend Family:     %s\n", knpu_family_name(family));
  fprintf(out, "  PCI Identity:       0x%04x:0x%04x (VirtIO ID 0x%02x)\n",
          (unsigned)KNPU_PCI_VENDOR_ID, (unsigned)KNPU_PCI_DEVICE_ID,
          (unsigned)KNPU_VIRTIO_DEV_ID);
  fprintf(out, "  Host Page Size:     %u bytes\n", (unsigned)dev_info->host_page_size);

  format_bytes(dev_info->shm_length, sz_buf, sizeof(sz_buf));
  fprintf(out, "  BAR4 SHM Aperture:  %s\n", sz_buf);

  uint64_t onboard = caps ? caps->onboard_mem_bytes : dev_info->cfg.onboard_mem_bytes;
  format_bytes(onboard, sz_buf, sizeof(sz_buf));
  fprintf(out, "  Onboard Memory:     %s\n", sz_buf);

  uint32_t gops = caps ? caps->peak_gops_int8 : dev_info->cfg.peak_gops_int8;
  fprintf(out, "  Peak INT8 GOPS:     %u\n", (unsigned)gops);
  fprintf(out, "  Max Inflight:       %u\n",
          (unsigned)(caps ? caps->max_inflight : dev_info->max_queue_depth));

  fputs("  Features:           ", out);
  bool any = false;
  for (size_t i = 0; i < sizeof(kFeatureTable) / sizeof(kFeatureTable[0]); i++) {
    if ((features & kFeatureTable[i].bit) == 0u) {
      continue;
    }
    if (any) {
      fputs(", ", out);
    }
    fputs(kFeatureTable[i].name, out);
    any = true;
  }
  fputs(any ? "\n" : "(none)\n", out);

  fputs("  Model Formats:      ", out);
  any = false;
  for (size_t i = 0; i < sizeof(kModelFormatIds) / sizeof(kModelFormatIds[0]); i++) {
    if ((fmt_mask & KNPU_FMT_BIT(kModelFormatIds[i])) == 0u) {
      continue;
    }
    if (any) {
      fputs(", ", out);
    }
    fputs(knpu_model_fmt_name(kModelFormatIds[i]), out);
    any = true;
  }
  fputs(any ? "\n" : "(none)\n", out);

  if (telem) {
    if (telem->valid_flags & KNPU_TELEM_TEMP0) {
      fprintf(out, "  Temperature 0:      %.1f C\n", (double)telem->temp0_mc / 1000.0);
    }
    if (telem->valid_flags & KNPU_TELEM_TEMP1) {
      fprintf(out, "  Temperature 1:      %.1f C\n", (double)telem->temp1_mc / 1000.0);
    }
    if (telem->valid_flags & KNPU_TELEM_POWER) {
      fprintf(out, "  Board Power:        %.2f W\n", (double)telem->power_mw / 1000.0);
    }
    if (telem->valid_flags & KNPU_TELEM_CLOCK) {
      fprintf(out, "  Core Clock:         %u MHz\n", (unsigned)telem->clock_mhz);
    }
    fprintf(out, "  Inferences:         %" PRIu64 " (errors: %" PRIu64 ")\n",
            telem->infer_count, telem->infer_err_count);
  }
}
