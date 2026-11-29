# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Clean-room kl package recipe for Swift 5 Darwin framework overlays under
# /usr/lib/swift/:
#   - libswiftCoreFoundation.dylib
#   - libswiftCoreGraphics.dylib
#   - libswiftFoundation.dylib
#
# Compiled with the host nixpkgs Swift 5.10.1 frontend against KidoDarwin's
# Swift standard library (kl.swiftRuntime) and PureDarwin Foundation/CoreFoundation.
{ stdenv
, lib
, bash
, llvmPackages_21
, swiftPackages
, darwinCrossToolchain
, nativeLd
, libSystem
, libobjc
, corefoundation
, foundation
, swiftRuntime
, appleSdk
, targetTriple ? "arm64-apple-darwin20.4"
, arch ? "arm64"
}:

let
  t = "${darwinCrossToolchain}/bin/${targetTriple}";
  sdkBase = "${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk";
  clang21 = llvmPackages_21.clang-unwrapped;
  lld21 = llvmPackages_21.lld;
  hostSwift = swiftPackages.swift-unwrapped;
  version = swiftRuntime.version;

  clangCpuFlags = lib.optionalString (arch == "arm64") "-mcpu=apple-a10";
  swiftCpuFlags = lib.optionalString (arch == "arm64") "-target-cpu apple-a10";
  useLd64 = arch == "arm64e";
  linkerBin = if useLd64 then "${nativeLd}/bin/ld" else "${lld21}/bin/ld64.lld";

  licenseText = builtins.path {
    path = ../../LICENSES/Apache-2.0.txt;
    name = "Apache-2.0.txt";
  };

  klMeta = {
    name = "swift-overlays";
    inherit version arch;
    license = "Apache-2.0";
    summary = "Clean-room Swift 5 ABI-compatible Darwin framework overlays (CoreFoundation, CoreGraphics, Foundation)";
    depends = [ "swift-runtime" ];
    paths = [
      "usr/lib/swift/libswiftCoreFoundation.dylib"
      "usr/lib/swift/libswiftCoreGraphics.dylib"
      "usr/lib/swift/libswiftFoundation.dylib"
      "usr/share/doc/kl/swift-overlays"
    ];
  };
in
stdenv.mkDerivation {
  pname = "kido-kl-swift-overlays-${arch}";
  inherit version;

  src = ./swift-overlays;
  outputs = [ "out" "dev" ];

  dontConfigure = true;
  dontFixup = true;

  buildPhase = ''
    runHook preBuild

    mkdir -p "$TMPDIR/build" "$TMPDIR/cg-mod" "$TMPDIR/fn-mod" "$TMPDIR/tbd" "$TMPDIR/mods"
    cp cg_overlay_shim.h "$TMPDIR/cg-mod/cg_overlay_shim.h"
    cp cg_module.modulemap "$TMPDIR/cg-mod/module.modulemap"
    cp foundation_overlay_shim.h "$TMPDIR/fn-mod/foundation_overlay_shim.h"
    cp foundation_module.modulemap "$TMPDIR/fn-mod/module.modulemap"

    # Minimal TAPI v4 CoreGraphics stub so libswiftCoreGraphics binds directly to
    # /System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics
    # without coupling build order to the GUI framework derivation.
    cat > "$TMPDIR/tbd/CoreGraphics.tbd" <<'EOF'
--- !tapi-tbd
tbd-version: 4
targets: [ arm64-macos, arm64e-macos ]
install-name: '/System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics'
current-version: 1690.3.3
compatibility-version: 64
exports:
  - targets: [ arm64-macos, arm64e-macos ]
    symbols: [
      '_CGPathMoveToPoint',
      '_CGPathAddLineToPoint',
      '_CGPathAddCurveToPoint',
      '_CGPathAddQuadCurveToPoint',
      '_CGPathAddRect',
      '_CGPathAddEllipseInRect',
      '_CGPathAddPath',
      '_CGPathCloseSubpath'
    ]
...
EOF

    SWIFT_COMMON=(
      -frontend
      -target "${arch}-apple-macosx14.0"
      ${swiftCpuFlags}
      -enable-library-evolution
      -parse-as-library
      -O
      -sdk "${sdkBase}"
      -I "${swiftRuntime.dev}/lib/swift/macosx"
      -file-prefix-map "$PWD=."
      -file-prefix-map "$TMPDIR=."
    )

    CC_COMPILE=(
      "${clang21}/bin/clang"
      -target "${arch}-apple-macosx14.0"
      ${clangCpuFlags}
      -Os -fPIC
      -isysroot "${sdkBase}"
      -isystem "${libSystem}/usr/include"
    )

    LINK_COMMON=(
      "${clang21}/bin/clang"
      -target "${arch}-apple-macosx14.0"
      ${clangCpuFlags}
      -dynamiclib
      --ld-path="${linkerBin}"
      -nostdlib
      -isysroot "${sdkBase}"
      -L"${swiftRuntime}/usr/lib/swift"
      -L"${libSystem}/usr/lib"
      -L"${libSystem}/usr/lib/system"
      -L"${libobjc}/usr/lib"
      -L"${corefoundation}/usr/lib"
      -L"${foundation}/usr/lib"
      ${lib.optionalString useLd64 ''-Wl,-dylib_file,/usr/lib/system/libdyld.dylib:"${libSystem}/usr/lib/system/libdyld.dylib"''}
      -Wl,-platform_version,macos,26.5,26.5
      -Wl,-fixup_chains
      -Wl,-dead_strip_dylibs
      -Qunused-arguments
    )

    # 1. libswiftCoreFoundation.dylib
    "${hostSwift}/bin/swift-frontend" "''${SWIFT_COMMON[@]}" \
      -module-name CoreFoundation \
      -emit-module -emit-module-path "$TMPDIR/mods/CoreFoundation.swiftmodule" \
      -c CoreFoundationOverlay.swift \
      -o "$TMPDIR/build/CoreFoundationOverlay.o"
    "''${CC_COMPILE[@]}" -c force_load_cf.c -o "$TMPDIR/build/force_load_cf.o"
    "''${LINK_COMMON[@]}" \
      -Wl,-install_name,/usr/lib/swift/libswiftCoreFoundation.dylib \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,120.100.0 \
      "$TMPDIR/build/CoreFoundationOverlay.o" \
      "$TMPDIR/build/force_load_cf.o" \
      -lswiftCore -lCoreFoundation -lSystem \
      -o "$TMPDIR/build/libswiftCoreFoundation.dylib"

    # 2. libswiftCoreGraphics.dylib
    "${hostSwift}/bin/swift-frontend" "''${SWIFT_COMMON[@]}" \
      -module-name CoreGraphics \
      -I "$TMPDIR/cg-mod" \
      -emit-module -emit-module-path "$TMPDIR/mods/CoreGraphics.swiftmodule" \
      -c CoreGraphicsOverlay.swift \
      -o "$TMPDIR/build/CoreGraphicsOverlay.o"
    "''${CC_COMPILE[@]}" -c force_load_cg.c -o "$TMPDIR/build/force_load_cg.o"
    "''${LINK_COMMON[@]}" \
      -Wl,-install_name,/usr/lib/swift/libswiftCoreGraphics.dylib \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,15.0.0 \
      "$TMPDIR/build/CoreGraphicsOverlay.o" \
      "$TMPDIR/build/force_load_cg.o" \
      -Wl,-weak_library,"$TMPDIR/tbd/CoreGraphics.tbd" \
      -lswiftCore -lobjc -lSystem \
      -o "$TMPDIR/build/libswiftCoreGraphics.dylib"

    # 3. libswiftFoundation.dylib
    "${hostSwift}/bin/swift-frontend" "''${SWIFT_COMMON[@]}" \
      -module-name Foundation \
      -I "$TMPDIR/fn-mod" \
      -emit-module -emit-module-path "$TMPDIR/mods/Foundation.swiftmodule" \
      -c -whole-module-optimization \
      FoundationData.swift FoundationOverlay.swift \
      -o "$TMPDIR/build/FoundationOverlay.o"
    "''${CC_COMPILE[@]}" -c force_load_foundation.c -o "$TMPDIR/build/force_load_foundation.o"
    "''${LINK_COMMON[@]}" \
      -Wl,-install_name,/usr/lib/swift/libswiftFoundation.dylib \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,1.0.0 \
      "$TMPDIR/build/FoundationOverlay.o" \
      "$TMPDIR/build/force_load_foundation.o" \
      -lswiftCore -lFoundation -lCoreFoundation -lobjc -lSystem \
      -o "$TMPDIR/build/libswiftFoundation.dylib"

    # Verify required Swift 5 ABI exports across all three overlays.
    "${t}-nm" -gUj "$TMPDIR/build/libswiftCoreFoundation.dylib" > "$TMPDIR/cf.syms"
    grep -Fxq '__swift_FORCE_LOAD_$_swiftCoreFoundation' "$TMPDIR/cf.syms" || {
      echo "missing __swift_FORCE_LOAD_\$_swiftCoreFoundation" >&2; exit 1;
    }

    "${t}-nm" -gUj "$TMPDIR/build/libswiftCoreGraphics.dylib" > "$TMPDIR/cg.syms"
    for sym in \
      '_$s12CoreGraphics7CGFloatVMn' \
      '_$s12CoreGraphics7CGFloatVN' \
      '_$sSo16CGMutablePathRefa12CoreGraphicsE4move2to9transformySo7CGPointV_So17CGAffineTransformVtF' \
      '_$sSo16CGMutablePathRefa12CoreGraphicsE7addLine2to9transformySo7CGPointV_So17CGAffineTransformVtF' \
      '_$sSo16CGMutablePathRefa12CoreGraphicsE8addCurve2to8control18control29transformySo7CGPointV_A2JSo17CGAffineTransformVtF' \
      '__swift_FORCE_LOAD_$_swiftCoreGraphics'; do
      grep -Fxq "$sym" "$TMPDIR/cg.syms" || {
        echo "missing expected libswiftCoreGraphics symbol $sym" >&2; exit 1;
      }
    done

    "${t}-nm" -gUj "$TMPDIR/build/libswiftFoundation.dylib" > "$TMPDIR/fn.syms"
    for sym in \
      '_$s10Foundation4DataVMn' \
      '_$s10Foundation4DataVN' \
      '_$s10Foundation4DataV19_bridgeToObjectiveCSo6NSDataCyF' \
      '_$s10Foundation4DataV36_unconditionallyBridgeFromObjectiveCyACSo6NSDataCSgFZ' \
      '_$s10Foundation4DateVMa' \
      '_$s10Foundation4DateVACycfC' \
      '_$s10Foundation4DateV19_bridgeToObjectiveCSo6NSDateCyF' \
      '_$s10Foundation8TimeZoneVMa' \
      '_$s10Foundation8TimeZoneVMn' \
      '_$s10Foundation8TimeZoneV7currentACvgZ' \
      '_$s10Foundation8TimeZoneV10identifierACSgSSh_tcfC' \
      '_$s10Foundation8TimeZoneV19_bridgeToObjectiveCSo06NSTimeC0CyF' \
      '_$s10Foundation8TimeZoneV05knownbC11IdentifiersSaySSGvgZ' \
      '_$s10Foundation12NotificationVMa' \
      '_$s10Foundation12NotificationV36_unconditionallyBridgeFromObjectiveCyACSo14NSNotificationCSgFZ' \
      '_$sSS10FoundationE19_bridgeToObjectiveCSo8NSStringCyF' \
      '_$sSS10FoundationE36_unconditionallyBridgeFromObjectiveCySSSo8NSStringCSgFZ' \
      '_$sSa10FoundationE19_bridgeToObjectiveCSo7NSArrayCyF' \
      '_$sSa10FoundationE36_unconditionallyBridgeFromObjectiveCySayxGSo7NSArrayCSgFZ' \
      '_$sSb10FoundationE19_bridgeToObjectiveCSo8NSNumberCyF' \
      '__swift_FORCE_LOAD_$_swiftFoundation'; do
      grep -Fxq "$sym" "$TMPDIR/fn.syms" || {
        echo "missing expected libswiftFoundation symbol $sym" >&2; exit 1;
      }
    done

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/usr/lib/swift" "$out/usr/share/doc/kl/swift-overlays"
    mkdir -p "$dev/lib/swift/macosx"

    for d in libswiftCoreFoundation.dylib libswiftCoreGraphics.dylib libswiftFoundation.dylib; do
      install -Dm755 "$TMPDIR/build/$d" "$out/usr/lib/swift/$d"
      if LC_ALL=C grep -qF '/nix/store/' "$out/usr/lib/swift/$d"; then
        echo "ERROR: /nix/store/ path leaked into $d" >&2
        exit 1
      fi
      ln -s "$out/usr/lib/swift/$d" "$dev/lib/swift/macosx/$d"
    done

    for mod in CoreFoundation CoreGraphics Foundation; do
      mkdir -p "$dev/lib/swift/macosx/$mod.swiftmodule"
      cp "$TMPDIR/mods/$mod.swiftmodule" "$dev/lib/swift/macosx/$mod.swiftmodule/${arch}-apple-macos.swiftmodule"
    done

    install -Dm644 "${licenseText}" "$out/usr/share/doc/kl/swift-overlays/LICENSE"

    "${bash}/bin/bash" ${./check-gates.sh} \
      --root "$out" \
      --pkg-name swift-overlays \
      --arch "${arch}" \
      --license "${klMeta.license}" \
      --base-dylibs ${./base-dylibs.txt} \
      --otool "${t}-otool" \
      --objdump "${t}-objdump" \
      --allowed-dep /usr/lib/swift/libswiftCore.dylib \
      --allowed-dep /System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics

    runHook postInstall
  '';

  passthru = {
    kl = klMeta;
  };

  meta = with lib; {
    description = "Clean-room Swift 5 Darwin framework overlays (${arch})";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
