/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room /usr/bin/knpu-info utility reporting VirtioNPU device identity,
 * capabilities, supported model formats, BAR4 SHM aperture, and telemetry.
 */
#include "knpu_client.h"

#include <stdbool.h>
#include <stdio.h>
#include <string.h>

static void
print_usage(FILE *out)
{
  fprintf(out,
          "Usage: knpu-info [--json] [--help|-h]\n"
          "\n"
          "Display information about available VirtioNPU accelerator devices.\n"
          "\n"
          "Options:\n"
          "  --json      Output device information as JSON\n"
          "  -h, --help  Show this help message and exit\n");
}

int
main(int argc, char **argv)
{
  bool json_mode = false;

  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--json") == 0) {
      json_mode = true;
    } else if (strcmp(argv[i], "-h") == 0 || strcmp(argv[i], "--help") == 0) {
      print_usage(stdout);
      return 0;
    } else {
      fprintf(stderr, "knpu-info: unrecognized option '%s'\n", argv[i]);
      print_usage(stderr);
      return 2;
    }
  }

  knpu_client_t client;
  int32_t rc = knpu_client_open_iokit(&client, KNPU_UC_TYPE_CONTROL);
  if (rc != KNPU_OK) {
    if (json_mode) {
      knpu_write_info_json(stdout, NULL, NULL, NULL);
    } else {
      fprintf(stderr, "knpu-info: no VirtioNPU device available (%s)\n",
              knpu_status_name(rc));
    }
    return 1;
  }

  const struct knpu_uc_dev_info *dev_info = knpu_client_dev_info(&client);
  struct knpu_caps caps;
  bool have_caps = (knpu_query_caps(&client, &caps) == KNPU_OK);

  struct knpu_telemetry telem;
  bool have_telem = (knpu_get_telemetry(&client, &telem) == KNPU_OK);

  if (json_mode) {
    knpu_write_info_json(stdout, dev_info, have_caps ? &caps : NULL,
                         have_telem ? &telem : NULL);
  } else {
    knpu_write_info_human(stdout, dev_info, have_caps ? &caps : NULL,
                          have_telem ? &telem : NULL);
  }

  knpu_client_close(&client);
  return 0;
}
