#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Verify byte-for-byte parity between the Metal.framework and VirtioMetal.kext
# copies of kmtl_proto.h, plus any extra reference paths passed as arguments.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
ref="$root/darwin/src/Frameworks/Metal/kmtl_proto.h"
kext="$root/darwin/src/Kernel/Extensions/VirtioMetal/kmtl_proto.h"

check_one() {
  local target="$1"
  if [ ! -f "$target" ]; then
    echo "check-kmtl-proto: missing $target" >&2
    exit 1
  fi
  if ! cmp -s "$ref" "$target"; then
    echo "check-kmtl-proto: drift detected between $ref and $target" >&2
    diff -u "$ref" "$target" >&2 || true
    exit 1
  fi
}

if [ ! -f "$ref" ]; then
  echo "check-kmtl-proto: missing reference $ref" >&2
  exit 1
fi

check_one "$kext"
for extra in "$@"; do
  check_one "$extra"
done

echo "check-kmtl-proto: OK ($((1 + $#)) target(s) match $ref)"
