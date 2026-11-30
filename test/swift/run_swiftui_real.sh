#!/usr/bin/env bash
# Copyright (c) 2026 The kido authors
# SPDX-License-Identifier: Apache-2.0
#
# Compile and execute our actual clean-room SwiftUI.framework sources directly
# on macOS host with -O -warnings-as-errors -enable-library-evolution.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SUI="$ROOT/nix/kl/swiftui"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/kido_swiftui_real.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/shim" "$TMP/helpers" "$TMP/mods"

cp "$SUI/swiftui_shim.h" "$TMP/shim/swiftui_shim.h"
cp "$SUI/shim_module.modulemap" "$TMP/shim/module.modulemap"
cp "$SUI/swiftui_helpers.h" "$TMP/helpers/swiftui_helpers.h"
cp "$SUI/helpers_module.modulemap" "$TMP/helpers/module.modulemap"

clang -x objective-c -fno-objc-arc -fblocks -fPIC -fvisibility=hidden \
  -O2 -Wall -Wextra -Werror \
  -DKIDO_SWIFTUI_HOST_TEST=1 \
  -c "$SUI/swiftui_helpers.m" -o "$TMP/swiftui_helpers.o"

clang -x objective-c -fno-objc-arc -fblocks -fPIC \
  -O2 -Wall -Wextra -Werror \
  -c "$ROOT/test/swift/swiftui_host_uikit_mock.m" -o "$TMP/uikit_mock.o"

swiftc -O -enable-library-evolution -warnings-as-errors -parse-as-library \
  -whole-module-optimization \
  -module-name KidoSymbols \
  -emit-module -emit-object \
  -emit-module-path "$TMP/mods/KidoSymbols.swiftmodule" \
  "$SUI/Symbols.swift" \
  -o "$TMP/KidoSymbols.o"

swiftc -O -enable-library-evolution -warnings-as-errors -parse-as-library \
  -whole-module-optimization \
  -module-name KidoSwiftUI \
  -DKIDO_SWIFTUI_HOST_TEST \
  -Xcc -DKIDO_SWIFTUI_HOST_TEST=1 \
  -I "$TMP/mods" -I "$TMP/shim" -I "$TMP/helpers" \
  -emit-module -emit-object \
  -emit-module-path "$TMP/mods/KidoSwiftUI.swiftmodule" \
  "$SUI/SwiftUICoreTypes.swift" \
  "$SUI/SwiftUIStateAndEnv.swift" \
  "$SUI/SwiftUIColorFontShape.swift" \
  "$SUI/SwiftUIViewsAndLayout.swift" \
  "$SUI/SwiftUIModifiersAndGestures.swift" \
  "$SUI/SwiftUIHosting.swift" \
  -o "$TMP/KidoSwiftUI.o"

swiftc -O -warnings-as-errors -parse-as-library \
  -module-name KidoSwiftUIRealTest \
  -DKIDO_SWIFTUI_HOST_TEST \
  -Xcc -DKIDO_SWIFTUI_HOST_TEST=1 \
  -I "$TMP/mods" -I "$TMP/shim" \
  "$ROOT/test/swift/t_swiftui_real.swift" \
  "$TMP/KidoSwiftUI.o" \
  "$TMP/KidoSymbols.o" \
  "$TMP/swiftui_helpers.o" \
  "$TMP/uikit_mock.o" \
  -framework AppKit -framework Foundation -framework CoreGraphics -framework Combine \
  -o "$TMP/t_swiftui_real"

"$TMP/t_swiftui_real"
