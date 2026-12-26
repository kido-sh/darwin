#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Verify byte-for-byte parity between the KidoNPU userspace library and
# VirtioNPU.kext copies of knpu_proto.h and knpu_uc_abi.h, plus any extra
# knpu_proto.h reference paths passed as arguments.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
proto_ref="$root/darwin/src/Libraries/KidoNPU/knpu_proto.h"
proto_kext="$root/darwin/src/Kernel/Extensions/VirtioNPU/knpu_proto.h"
abi_ref="$root/darwin/src/Libraries/KidoNPU/knpu_uc_abi.h"
abi_kext="$root/darwin/src/Kernel/Extensions/VirtioNPU/knpu_uc_abi.h"

check_pair() {
  local ref="$1"
  local target="$2"
  if [ ! -f "$ref" ]; then
    echo "check-knpu-proto: missing reference $ref" >&2
    exit 1
  fi
  if [ ! -f "$target" ]; then
    echo "check-knpu-proto: missing $target" >&2
    exit 1
  fi
  if ! cmp -s "$ref" "$target"; then
    echo "check-knpu-proto: drift detected between $ref and $target" >&2
    diff -u "$ref" "$target" >&2 || true
    exit 1
  fi
}

check_pair "$proto_ref" "$proto_kext"
check_pair "$abi_ref" "$abi_kext"
for extra in "$@"; do
  check_pair "$proto_ref" "$extra"
done

echo "check-knpu-proto: OK (knpu_proto.h + knpu_uc_abi.h match across $((2 + $#)) check(s))"
