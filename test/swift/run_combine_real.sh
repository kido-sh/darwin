#!/usr/bin/env bash
# Copyright (c) 2026 The kido authors
# SPDX-License-Identifier: Apache-2.0
#
# Compile and execute our actual clean-room Combine.framework sources
# (CombineCore.swift + CombinePublishers.swift + combine_helpers.c) directly on
# macOS host with -O -warnings-as-errors.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CB="$ROOT/nix/kl/combine"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/kido_combine_real.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/cb-mod"

clang -c -O2 -Wall -Wextra -Werror "$CB/combine_helpers.c" -o "$TMP/combine_helpers.o"

swiftc -O -enable-library-evolution -warnings-as-errors -parse-as-library \
  -whole-module-optimization \
  -emit-module -emit-object \
  -module-name KidoCombine \
  -Xcc -I"$CB" \
  "$CB/CombineCore.swift" \
  "$CB/CombinePublishers.swift" \
  -emit-module-path "$TMP/cb-mod/KidoCombine.swiftmodule" \
  -o "$TMP/Combine.o"

sed 's/^import Combine$/import KidoCombine/' "$ROOT/test/swift/t_combine_real.swift" > "$TMP/t_combine_driver.swift"

swiftc -O -warnings-as-errors -parse-as-library \
  -module-name KidoCombineRealTest \
  -I "$TMP/cb-mod" \
  "$TMP/t_combine_driver.swift" \
  "$TMP/Combine.o" \
  "$TMP/combine_helpers.o" \
  -o "$TMP/t_combine_real"

"$TMP/t_combine_real"
