/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room C11 userspace client library for Darwin IOVirtIONPU / VirtioNPU.
 * Supports both the native Darwin IOKit IOVirtIONPUUserClient transport and
 * custom/mock transports for portable host unit testing.
 */
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

#include "knpu_proto.h"
#include "knpu_uc_abi.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct knpu_transport_ops {
  int32_t (*get_device_info)(void *ctx, struct knpu_uc_dev_info *out_info);
  int32_t (*submit_sync)(void *ctx, const struct knpu_req_hdr *req,
                         const void *in_buf, uint32_t in_len,
                         struct knpu_resp_hdr *resp,
                         void *out_buf, uint32_t out_cap);
  int32_t (*submit_async)(void *ctx, const struct knpu_req_hdr *req,
                          const void *in_buf, uint32_t in_len,
                          struct knpu_resp_hdr *resp,
                          void *out_buf, uint32_t out_cap);
  int32_t (*poll_completion)(void *ctx, uint64_t target_seq,
                             uint32_t timeout_ms,
                             struct knpu_uc_poll_out *out_poll);
  int32_t (*map_region)(void *ctx, uint32_t mem_type,
                        void **out_addr, uint64_t *out_len);
  void (*unmap_region)(void *ctx, uint32_t mem_type,
                       void *addr, uint64_t len);
  void (*close)(void *ctx);
} knpu_transport_ops_t;

typedef struct knpu_client {
  knpu_transport_ops_t ops;
  void *ctx;
  uint32_t open_type;
  struct knpu_uc_dev_info dev_info;
  const volatile struct knpu_comp_slot *comp_page;
  uint64_t comp_page_len;
  uint8_t *shm_data;
  uint64_t shm_data_len;
  bool is_open;
} knpu_client_t;

/* Open a client backed by an explicit transport (used by IOKit and unit tests). */
int32_t knpu_client_open_custom(knpu_client_t *client, uint32_t open_type,
                                const knpu_transport_ops_t *ops, void *ctx);

/* Open a client against the Darwin IOVirtIONPU IOKit service. */
int32_t knpu_client_open_iokit(knpu_client_t *client, uint32_t open_type);

/* Safe idempotent teardown: unmaps SHM regions and closes the transport. */
void knpu_client_close(knpu_client_t *client);

/* Device metadata and telemetry queries. */
const struct knpu_uc_dev_info *knpu_client_dev_info(const knpu_client_t *client);
int32_t knpu_query_caps(knpu_client_t *client, struct knpu_caps *out_caps);
int32_t knpu_get_telemetry(knpu_client_t *client, struct knpu_telemetry *out_telem);

/* BAR4 tensor allocation and safe bounds-checked SHM pointer access. */
int32_t knpu_alloc_tensor(knpu_client_t *client,
                          const struct knpu_tensor_desc *req_desc,
                          uint64_t *out_handle,
                          struct knpu_tensor_desc *out_desc);
int32_t knpu_free_tensor(knpu_client_t *client, uint64_t handle);
void *knpu_shm_ptr(knpu_client_t *client, uint64_t shm_offset, uint64_t byte_size);

/* Model load, IO inspection, and unload. */
int32_t knpu_load_model_shm(knpu_client_t *client, uint32_t model_fmt,
                            uint64_t shm_offset, uint64_t byte_size,
                            uint64_t *out_handle,
                            struct knpu_model_info *out_info);
int32_t knpu_load_model_inline(knpu_client_t *client, uint32_t model_fmt,
                               const void *data, uint32_t byte_size,
                               uint64_t *out_handle,
                               struct knpu_model_info *out_info);
int32_t knpu_unload_model(knpu_client_t *client, uint64_t handle);
int32_t knpu_get_model_io(knpu_client_t *client, uint64_t model_handle,
                          struct knpu_tensor_spec *out_specs,
                          uint32_t max_specs, uint32_t *out_count);

/* Synchronous and pipelined asynchronous inference + completion polling. */
int32_t knpu_infer_sync(knpu_client_t *client, uint64_t model_handle,
                        const uint64_t *in_handles, uint32_t num_inputs,
                        const uint64_t *out_handles, uint32_t num_outputs,
                        uint32_t batch_size, uint64_t user_tag,
                        struct knpu_infer_resp *out_resp);
int32_t knpu_infer_async(knpu_client_t *client, uint64_t model_handle,
                         const uint64_t *in_handles, uint32_t num_inputs,
                         const uint64_t *out_handles, uint32_t num_outputs,
                         uint32_t batch_size, uint64_t user_tag,
                         struct knpu_infer_resp *out_resp);
int32_t knpu_poll_completion(knpu_client_t *client, uint64_t target_seq,
                             uint32_t timeout_ms,
                             struct knpu_uc_poll_out *out_poll);
int32_t knpu_wait_fence(knpu_client_t *client, uint64_t target_seq,
                        uint32_t timeout_ms,
                        struct knpu_infer_resp *out_resp);

/* Human-readable names and CLI output formatters. */
const char *knpu_family_name(uint32_t family);
const char *knpu_model_fmt_name(uint32_t fmt);
const char *knpu_status_name(int32_t status);

void knpu_write_info_json(FILE *out,
                          const struct knpu_uc_dev_info *dev_info,
                          const struct knpu_caps *caps,
                          const struct knpu_telemetry *telem);
void knpu_write_info_human(FILE *out,
                           const struct knpu_uc_dev_info *dev_info,
                           const struct knpu_caps *caps,
                           const struct knpu_telemetry *telem);

#ifdef __cplusplus
}
#endif
