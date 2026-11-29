#!/usr/bin/env bash
# Copyright (c) 2026 The kido authors
# SPDX-License-Identifier: Apache-2.0
#
# Compile and execute our actual clean-room Swift overlay sources
# (FoundationData, FoundationJSON, FoundationOverlay, OSOverlay, DispatchOverlay)
# directly on macOS host with -O -warnings-as-errors.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OV="$ROOT/nix/kl/swift-overlays"
CB="$ROOT/nix/kl/combine"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/kido_overlays_real.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/fn-mod" "$TMP/os-mod" "$TMP/dp-mod" "$TMP/cb-mod"

clang -c -O2 -Wall -Wextra -Werror "$CB/combine_helpers.c" -o "$TMP/combine_helpers.o"
swiftc -O -enable-library-evolution -warnings-as-errors -parse-as-library \
  -whole-module-optimization \
  -emit-module -emit-object \
  -module-name Combine -Xcc -I"$CB" \
  "$CB/CombineCore.swift" "$CB/CombinePublishers.swift" \
  -emit-module-path "$TMP/cb-mod/Combine.swiftmodule" -o "$TMP/Combine.o"

python3 - "$OV" "$TMP" <<'PY'
import sys, re
ov, tmp = sys.argv[1], sys.argv[2]

def adapt_fn_shim(src):
    s = src.replace("typedef bool BOOL;", "#import <objc/NSObject.h>")
    s = re.sub(r"@protocol NSObject.*?__attribute__\(\(objc_root_class\)\)\s*@interface NSObject <NSObject>",
               "@interface NSObject (KidoKVOShim)", s, flags=re.S)
    s = s.replace("+ (instancetype)alloc;\n", "").replace("- (instancetype)init;\n", "")
    return s

def adapt_simple_shim(src):
    s = "#import <objc/NSObject.h>\n" + src
    s = re.sub(r"@protocol NSObject\s*@end", "", s, flags=re.S)
    return re.sub(r"__attribute__\(\(objc_root_class\)\)\s*@interface NSObject(?:\s*<NSObject>)?\s*@end",
                  "", s, flags=re.S)

with open(f"{tmp}/fn-mod/foundation_overlay_shim.h", "w") as out, open(f"{ov}/foundation_overlay_shim.h") as inp:
    out.write(adapt_fn_shim(inp.read()))
with open(f"{tmp}/fn-mod/module.modulemap", "w") as out, open(f"{ov}/foundation_module.modulemap") as inp:
    out.write(inp.read())

with open(f"{tmp}/os-mod/os_overlay_shim.h", "w") as out, open(f"{ov}/os_overlay_shim.h") as inp:
    out.write(adapt_simple_shim(inp.read()))
with open(f"{tmp}/os-mod/module.modulemap", "w") as out, open(f"{ov}/os_module.modulemap") as inp:
    out.write(inp.read().replace("module os ", "module KidoOS "))
with open(f"{tmp}/OSOverlay.swift", "w") as out, open(f"{ov}/OSOverlay.swift") as inp:
    out.write(inp.read().replace("@_exported import os", "@_exported import KidoOS"))

with open(f"{tmp}/dp-mod/dispatch_overlay_shim.h", "w") as out, open(f"{ov}/dispatch_overlay_shim.h") as inp:
    out.write(adapt_simple_shim(inp.read()))
with open(f"{tmp}/dp-mod/module.modulemap", "w") as out, open(f"{ov}/dispatch_module.modulemap") as inp:
    out.write(inp.read().replace("module Dispatch ", "module KidoDispatch "))
with open(f"{tmp}/DispatchOverlay.swift", "w") as out, open(f"{ov}/DispatchOverlay.swift") as inp:
    out.write(inp.read().replace("@_exported import Dispatch", "@_exported import KidoDispatch"))
PY

clang -c -O2 -Wall -Wextra -Werror "$OV/force_load_foundation.c" -o "$TMP/force_load_foundation.o"
swiftc -O -warnings-as-errors -module-name Foundation \
  -I "$TMP/cb-mod" -Xcc -I"$TMP/fn-mod" \
  "$OV/FoundationData.swift" \
  "$OV/FoundationJSON.swift" \
  "$OV/FoundationOverlay.swift" \
  "$ROOT/test/swift/t_overlays_real.swift" \
  "$TMP/Combine.o" "$TMP/combine_helpers.o" \
  "$TMP/force_load_foundation.o" \
  -framework Foundation \
  -o "$TMP/t_overlays_real"
"$TMP/t_overlays_real"

clang -x objective-c -fno-objc-arc -c -O2 -Wall -Wextra -Werror "$OV/os_overlay_helpers.c" -o "$TMP/os_helpers.o"
clang -c -O2 -Wall -Wextra -Werror "$OV/dispatch_overlay_helpers.c" -o "$TMP/dp_helpers.o"
swiftc -O -warnings-as-errors -parse-as-library -emit-module -emit-object \
  -module-name KidoOS -Xcc -I"$TMP/os-mod" \
  "$TMP/OSOverlay.swift" \
  -emit-module-path "$TMP/KidoOS.swiftmodule" -o "$TMP/OSOverlay.o"
swiftc -O -enable-testing -warnings-as-errors -parse-as-library -emit-module -emit-object \
  -module-name KidoDispatch -I "$TMP/cb-mod" -Xcc -I"$TMP/dp-mod" \
  "$TMP/DispatchOverlay.swift" \
  -emit-module-path "$TMP/KidoDispatch.swiftmodule" -o "$TMP/DispatchOverlay.o"
{
  printf 'import KidoOS\n@testable import KidoDispatch\n'
  cat "$ROOT/test/swift/t_dispatch_os_real.swift"
} > "$TMP/dispatch_os_driver.swift"
swiftc -O -warnings-as-errors -module-name KidoRealOSDispatchTest \
  -I "$TMP" -I "$TMP/cb-mod" -Xcc -I"$TMP/os-mod" -Xcc -I"$TMP/dp-mod" \
  -parse-as-library \
  "$TMP/dispatch_os_driver.swift" \
  "$TMP/OSOverlay.o" "$TMP/DispatchOverlay.o" "$TMP/Combine.o" "$TMP/combine_helpers.o" "$TMP/os_helpers.o" "$TMP/dp_helpers.o" \
  -framework Foundation \
  -o "$TMP/t_dispatch_os_real"
"$TMP/t_dispatch_os_real"
