#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Build and run the Catalyst UIKit host ASan+UBSan test suite under both
# MRC (-fno-objc-arc) and ARC (-fobjc-arc) with -Wall -Wextra -Werror,
# linking without CoreGraphics to verify zero hard CG dependencies.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/kido-uikit-asan.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

UIKIT="$ROOT/darwin/src/Frameworks/UIKit"
QC="$ROOT/darwin/src/Frameworks/QuartzCore"
METAL="$ROOT/darwin/src/Frameworks/Metal"
YOZ="$ROOT/darwin/src/Frameworks/Yozora"
SUI="$ROOT/darwin/src/Frameworks/Suisei"
IOS="$ROOT/darwin/src/Frameworks/IOSurface"
CG="$ROOT/darwin/src/Frameworks/CoreGraphics/Headers"

COMMON_INC=(
  -I"$UIKIT"
  -I"$UIKIT/Headers"
  -I"$QC"
  -I"$QC/Headers"
  -I"$METAL"
  -I"$YOZ"
  -I"$SUI"
  -I"$IOS"
  -I"$CG"
)

for mode in mrc arc; do
  ARC_FLAG="-fno-objc-arc"
  [ "$mode" = "arc" ] && ARC_FLAG="-fobjc-arc"
  mkdir -p "$TMP/$mode"

  clang -x objective-c -fno-objc-arc -fblocks -O1 -g -fsanitize=address,undefined \
    -Wall -Wextra -Werror \
    -DKIDO_QC_HOST_TEST=1 \
    -I"$QC" -I"$QC/Headers" -I"$METAL" \
    -c "$QC/KidoQuartzCore.m" -o "$TMP/$mode/KidoQuartzCore.o"

  for src in KidoUIBase KidoUIResponderView KidoUITextMenu KidoUIWindowApp; do
    clang -x objective-c "$ARC_FLAG" -fblocks -O1 -g -fsanitize=address,undefined \
      -Wall -Wextra -Werror \
      "${COMMON_INC[@]}" \
      -c "$UIKIT/$src.m" -o "$TMP/$mode/$src.o"
  done

  clang -x objective-c "$ARC_FLAG" -fblocks -O1 -g -fsanitize=address,undefined \
    -Wall -Wextra -Werror \
    -DKIDO_UIKIT_BUILDING_INTERNAL=1 \
    "${COMMON_INC[@]}" \
    -c "$ROOT/test/uikit/t_uikit_catalyst.m" -o "$TMP/$mode/t_uikit_catalyst.o"

  clang -fsanitize=address,undefined -O1 -g \
    "$TMP/$mode/KidoQuartzCore.o" \
    "$TMP/$mode/KidoUIBase.o" \
    "$TMP/$mode/KidoUIResponderView.o" \
    "$TMP/$mode/KidoUITextMenu.o" \
    "$TMP/$mode/KidoUIWindowApp.o" \
    "$TMP/$mode/t_uikit_catalyst.o" \
    -framework Foundation -framework CoreFoundation -lobjc \
    -o "$TMP/$mode/t_uikit_catalyst"

  ASAN_OPTIONS=detect_leaks=0 "$TMP/$mode/t_uikit_catalyst"
done
