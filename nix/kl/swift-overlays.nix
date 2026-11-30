# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Clean-room kl package recipe for Swift 5/6 Darwin framework overlays under
# /usr/lib/swift/ and the Foundation.framework Swift re-export umbrella:
#   - libswiftCoreFoundation.dylib
#   - libswiftCoreGraphics.dylib
#   - libswiftDispatch.dylib
#   - libswiftFoundation.dylib
#   - libswiftObjectiveC.dylib
#   - libswiftQuartzCore.dylib
#   - libswiftUniformTypeIdentifiers.dylib
#   - libswiftos.dylib
#   - System/Library/Frameworks/Foundation.framework/Versions/A/Foundation
#
# Compiled with the host nixpkgs Swift 5.10.1 frontend against KidoDarwin's
# Swift standard library (kl.swiftRuntime) and Darwin base frameworks.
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
, quartzcore
, swiftRuntime
, combine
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
    summary = "Clean-room Swift 5/6 ABI-compatible Darwin framework overlays (CoreFoundation, CoreGraphics, Dispatch, Foundation, ObjectiveC, os, QuartzCore, UniformTypeIdentifiers)";
    depends = [ "swift-runtime" "combine" ];
    paths = [
      "usr/lib/swift/libswiftCoreFoundation.dylib"
      "usr/lib/swift/libswiftCoreGraphics.dylib"
      "usr/lib/swift/libswiftDispatch.dylib"
      "usr/lib/swift/libswiftFoundation.dylib"
      "usr/lib/swift/libswiftObjectiveC.dylib"
      "usr/lib/swift/libswiftQuartzCore.dylib"
      "usr/lib/swift/libswiftUniformTypeIdentifiers.dylib"
      "usr/lib/swift/libswiftos.dylib"
      "System/Library/Frameworks/Foundation.framework/Versions/A/Foundation"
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

    mkdir -p "$TMPDIR/build" "$TMPDIR/cg-mod" "$TMPDIR/fn-mod" "$TMPDIR/objc-mod" \
             "$TMPDIR/os-mod" "$TMPDIR/dispatch-mod" "$TMPDIR/qc-mod" \
             "$TMPDIR/tbd" "$TMPDIR/mods"

    cp cg_overlay_shim.h "$TMPDIR/cg-mod/cg_overlay_shim.h"
    cp cg_module.modulemap "$TMPDIR/cg-mod/module.modulemap"
    cp foundation_overlay_shim.h "$TMPDIR/fn-mod/foundation_overlay_shim.h"
    cp foundation_module.modulemap "$TMPDIR/fn-mod/module.modulemap"
    cp objc_overlay_shim.h "$TMPDIR/objc-mod/objc_overlay_shim.h"
    cp objc_module.modulemap "$TMPDIR/objc-mod/module.modulemap"
    cp os_overlay_shim.h "$TMPDIR/os-mod/os_overlay_shim.h"
    cp os_module.modulemap "$TMPDIR/os-mod/module.modulemap"
    cp dispatch_overlay_shim.h "$TMPDIR/dispatch-mod/dispatch_overlay_shim.h"
    cp dispatch_module.modulemap "$TMPDIR/dispatch-mod/module.modulemap"
    cp qc_overlay_shim.h "$TMPDIR/qc-mod/qc_overlay_shim.h"
    cp qc_module.modulemap "$TMPDIR/qc-mod/module.modulemap"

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

    # TAPI v4 QuartzCore stub (verified below against the real QuartzCore binary)
    # supporting both arm64 and arm64e targets cleanly.
    cat > "$TMPDIR/tbd/QuartzCore.tbd" <<'EOF'
--- !tapi-tbd
tbd-version: 4
targets: [ arm64-macos, arm64e-macos ]
install-name: '/System/Library/Frameworks/QuartzCore.framework/Versions/A/QuartzCore'
current-version: 1195.14.4
compatibility-version: 1.2.0
exports:
  - targets: [ arm64-macos, arm64e-macos ]
    symbols: [
      '_CACurrentMediaTime',
      '_CAFrameRateRangeDefault',
      '_CAFrameRateRangeIsEqualToRange',
      '_CAFrameRateRangeMake',
      '_CATransform3DConcat',
      '_CATransform3DEqualToTransform',
      '_CATransform3DIdentity',
      '_CATransform3DIsIdentity',
      '_CATransform3DMakeRotation',
      '_CATransform3DMakeScale',
      '_CATransform3DMakeTranslation'
    ]
    objc-classes: [
      'CALayer'
    ]
...
EOF

    # Verify every symbol in QuartzCore.tbd is exported by KidoDarwin QuartzCore.framework.
    "${t}-nm" -gUj "${quartzcore}/System/Library/Frameworks/QuartzCore.framework/Versions/A/QuartzCore" \
      > "$TMPDIR/real_qc.syms"
    for sym in \
      _CACurrentMediaTime \
      _CAFrameRateRangeDefault \
      _CAFrameRateRangeIsEqualToRange \
      _CAFrameRateRangeMake \
      _CATransform3DConcat \
      _CATransform3DEqualToTransform \
      _CATransform3DIdentity \
      _CATransform3DIsIdentity \
      _CATransform3DMakeRotation \
      _CATransform3DMakeScale \
      _CATransform3DMakeTranslation \
      '_OBJC_CLASS_$_CALayer'; do
      grep -Fxq "$sym" "$TMPDIR/real_qc.syms" || {
        echo "ERROR: QuartzCore.framework missing symbol $sym required by QuartzCore.tbd" >&2
        exit 1
      }
    done

    SWIFT_COMMON=(
      -frontend
      -target "${arch}-apple-macosx14.0"
      ${swiftCpuFlags}
      -enable-library-evolution
      -parse-as-library
      -O
      -warnings-as-errors
      -sdk "${sdkBase}"
      -I "${swiftRuntime.dev}/lib/swift/macosx"
      -file-prefix-map "$PWD=."
      -file-prefix-map "$TMPDIR=."
    )

    CC_COMPILE=(
      "${clang21}/bin/clang"
      -target "${arch}-apple-macosx14.0"
      ${clangCpuFlags}
      -Os -fPIC -fblocks -Wall -Wextra -Werror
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

    # 1. libswiftCoreGraphics.dylib (built before libswiftCoreFoundation so CF can re-export CGFloat)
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

    # 2. libswiftCoreFoundation.dylib (re-exports libswiftCoreGraphics for Apple macOS 13+ CGFloat ABI;
    #    omit -dead_strip_dylibs so LC_REEXPORT_DYLIB is preserved even without direct references)
    "${hostSwift}/bin/swift-frontend" "''${SWIFT_COMMON[@]}" \
      -module-name CoreFoundation \
      -emit-module -emit-module-path "$TMPDIR/mods/CoreFoundation.swiftmodule" \
      -c CoreFoundationOverlay.swift \
      -o "$TMPDIR/build/CoreFoundationOverlay.o"
    "''${CC_COMPILE[@]}" -c force_load_cf.c -o "$TMPDIR/build/force_load_cf.o"
    "${clang21}/bin/clang" \
      -target "${arch}-apple-macosx14.0" \
      ${clangCpuFlags} \
      -dynamiclib \
      --ld-path="${linkerBin}" \
      -nostdlib \
      -isysroot "${sdkBase}" \
      -L"${swiftRuntime}/usr/lib/swift" \
      -L"${libSystem}/usr/lib" \
      -L"${libSystem}/usr/lib/system" \
      -L"${libobjc}/usr/lib" \
      -L"${corefoundation}/usr/lib" \
      -L"${foundation}/usr/lib" \
      ${lib.optionalString useLd64 ''-Wl,-dylib_file,/usr/lib/system/libdyld.dylib:"${libSystem}/usr/lib/system/libdyld.dylib"''} \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-fixup_chains \
      -Wl,-install_name,/usr/lib/swift/libswiftCoreFoundation.dylib \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,120.100.0 \
      "$TMPDIR/build/CoreFoundationOverlay.o" \
      "$TMPDIR/build/force_load_cf.o" \
      -Wl,-reexport_library,"$TMPDIR/build/libswiftCoreGraphics.dylib" \
      -lswiftCore -lCoreFoundation -lSystem \
      -Qunused-arguments \
      -o "$TMPDIR/build/libswiftCoreFoundation.dylib"
    "${t}-otool" -l "$TMPDIR/build/libswiftCoreFoundation.dylib" | grep -qF '/usr/lib/swift/libswiftCoreGraphics.dylib' || {
      echo "ERROR: libswiftCoreFoundation missing LC_REEXPORT_DYLIB for /usr/lib/swift/libswiftCoreGraphics.dylib" >&2; exit 1;
    }

    # 3. libswiftObjectiveC.dylib
    "${hostSwift}/bin/swift-frontend" "''${SWIFT_COMMON[@]}" \
      -module-name ObjectiveC \
      -I "$TMPDIR/objc-mod" \
      -emit-module -emit-module-path "$TMPDIR/mods/ObjectiveC.swiftmodule" \
      -c ObjectiveCOverlay.swift \
      -o "$TMPDIR/build/ObjectiveCOverlay.o"
    "''${CC_COMPILE[@]}" -c force_load_objc.c -o "$TMPDIR/build/force_load_objc.o"
    "''${LINK_COMMON[@]}" \
      -Wl,-install_name,/usr/lib/swift/libswiftObjectiveC.dylib \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,8.0.0 \
      "$TMPDIR/build/ObjectiveCOverlay.o" \
      "$TMPDIR/build/force_load_objc.o" \
      -lswiftCore -lobjc -lSystem \
      -o "$TMPDIR/build/libswiftObjectiveC.dylib"

    # 4. libswiftos.dylib
    "${hostSwift}/bin/swift-frontend" "''${SWIFT_COMMON[@]}" \
      -module-name os \
      -I "$TMPDIR/os-mod" \
      -emit-module -emit-module-path "$TMPDIR/mods/os.swiftmodule" \
      -c OSOverlay.swift \
      -o "$TMPDIR/build/OSOverlay.o"
    "''${CC_COMPILE[@]}" -x objective-c -fno-objc-arc -c os_overlay_helpers.c -o "$TMPDIR/build/os_overlay_helpers.o"
    "''${LINK_COMMON[@]}" \
      -Wl,-install_name,/usr/lib/swift/libswiftos.dylib \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,1040.0.0 \
      "$TMPDIR/build/OSOverlay.o" \
      "$TMPDIR/build/os_overlay_helpers.o" \
      -lswiftCore -lobjc -lSystem \
      -o "$TMPDIR/build/libswiftos.dylib"

    # 5. libswiftDispatch.dylib
    "${hostSwift}/bin/swift-frontend" "''${SWIFT_COMMON[@]}" \
      -module-name Dispatch \
      -I "${combine.dev}/lib/swift/macosx" \
      -I "$TMPDIR/dispatch-mod" \
      -emit-module -emit-module-path "$TMPDIR/mods/Dispatch.swiftmodule" \
      -c DispatchOverlay.swift \
      -o "$TMPDIR/build/DispatchOverlay.o"
    "''${CC_COMPILE[@]}" -c dispatch_overlay_helpers.c -o "$TMPDIR/build/dispatch_overlay_helpers.o"
    "''${LINK_COMMON[@]}" \
      -Wl,-install_name,/usr/lib/swift/libswiftDispatch.dylib \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,34.0.0 \
      "$TMPDIR/build/DispatchOverlay.o" \
      "$TMPDIR/build/dispatch_overlay_helpers.o" \
      "${combine}/System/Library/Frameworks/Combine.framework/Versions/A/Combine" \
      -lswiftCore -lobjc -lSystem \
      -o "$TMPDIR/build/libswiftDispatch.dylib"

    # 6. libswiftQuartzCore.dylib
    "${hostSwift}/bin/swift-frontend" "''${SWIFT_COMMON[@]}" \
      -module-name QuartzCore \
      -I "$TMPDIR/qc-mod" \
      -emit-module -emit-module-path "$TMPDIR/mods/QuartzCore.swiftmodule" \
      -c QuartzCoreOverlay.swift \
      -o "$TMPDIR/build/QuartzCoreOverlay.o"
    "''${CC_COMPILE[@]}" -c force_load_qc.c -o "$TMPDIR/build/force_load_qc.o"
    "''${LINK_COMMON[@]}" \
      -Wl,-install_name,/usr/lib/swift/libswiftQuartzCore.dylib \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,3.0.0 \
      "$TMPDIR/build/QuartzCoreOverlay.o" \
      "$TMPDIR/build/force_load_qc.o" \
      "$TMPDIR/tbd/QuartzCore.tbd" \
      -lswiftCore -lobjc -lSystem \
      -o "$TMPDIR/build/libswiftQuartzCore.dylib"

    # 7. libswiftFoundation.dylib (links /usr/lib/libFoundation.dylib to avoid cycles)
    "${hostSwift}/bin/swift-frontend" "''${SWIFT_COMMON[@]}" \
      -module-name Foundation \
      -I "${combine.dev}/lib/swift/macosx" \
      -I "$TMPDIR/fn-mod" \
      -emit-module -emit-module-path "$TMPDIR/mods/Foundation.swiftmodule" \
      -c -whole-module-optimization \
      FoundationData.swift FoundationJSON.swift FoundationOverlay.swift \
      -o "$TMPDIR/build/FoundationOverlay.o"
    "''${CC_COMPILE[@]}" -c force_load_foundation.c -o "$TMPDIR/build/force_load_foundation.o"
    "''${LINK_COMMON[@]}" \
      -Wl,-install_name,/usr/lib/swift/libswiftFoundation.dylib \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,1.0.0 \
      "$TMPDIR/build/FoundationOverlay.o" \
      "$TMPDIR/build/force_load_foundation.o" \
      "${combine}/System/Library/Frameworks/Combine.framework/Versions/A/Combine" \
      -lswiftCore -lswift_Concurrency -lFoundation -lCoreFoundation -lobjc -lSystem \
      -o "$TMPDIR/build/libswiftFoundation.dylib"

    # 8. libswiftUniformTypeIdentifiers.dylib (depends on Foundation.swiftmodule)
    "${hostSwift}/bin/swift-frontend" "''${SWIFT_COMMON[@]}" \
      -module-name UniformTypeIdentifiers \
      -I "$TMPDIR/mods" \
      -I "${combine.dev}/lib/swift/macosx" \
      -I "$TMPDIR/fn-mod" \
      -emit-module -emit-module-path "$TMPDIR/mods/UniformTypeIdentifiers.swiftmodule" \
      -c UniformTypeIdentifiersOverlay.swift \
      -o "$TMPDIR/build/UniformTypeIdentifiersOverlay.o"
    "''${CC_COMPILE[@]}" -c force_load_uttype.c -o "$TMPDIR/build/force_load_uttype.o"
    "''${LINK_COMMON[@]}" \
      -Wl,-install_name,/usr/lib/swift/libswiftUniformTypeIdentifiers.dylib \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,709.0.0 \
      -L"$TMPDIR/build" \
      "$TMPDIR/build/UniformTypeIdentifiersOverlay.o" \
      "$TMPDIR/build/force_load_uttype.o" \
      -lswiftFoundation -lswiftCore -lobjc -lSystem \
      -o "$TMPDIR/build/libswiftUniformTypeIdentifiers.dylib"

    # 9. Foundation.framework umbrella re-exporting /usr/lib/libFoundation.dylib and
    #    /usr/lib/swift/libswiftFoundation.dylib (acyclic: libswiftFoundation links
    #    /usr/lib/libFoundation.dylib, never Foundation.framework).
    "''${CC_COMPILE[@]}" -c foundation_reexport_anchor.c -o "$TMPDIR/build/foundation_reexport_anchor.o"
    "${clang21}/bin/clang" \
      -target "${arch}-apple-macosx14.0" \
      ${clangCpuFlags} \
      -dynamiclib \
      --ld-path="${linkerBin}" \
      -nostdlib \
      -isysroot "${sdkBase}" \
      -L"${libSystem}/usr/lib" \
      -L"${libSystem}/usr/lib/system" \
      ${lib.optionalString useLd64 ''-Wl,-dylib_file,/usr/lib/system/libdyld.dylib:"${libSystem}/usr/lib/system/libdyld.dylib"''} \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-fixup_chains \
      -Wl,-install_name,/System/Library/Frameworks/Foundation.framework/Versions/A/Foundation \
      -Wl,-compatibility_version,300.0.0 \
      -Wl,-current_version,5026.5.4 \
      "$TMPDIR/build/foundation_reexport_anchor.o" \
      -Wl,-reexport_library,"${foundation}/usr/lib/libFoundation.dylib" \
      -Wl,-reexport_library,"$TMPDIR/build/libswiftFoundation.dylib" \
      -lSystem \
      -Qunused-arguments \
      -o "$TMPDIR/build/Foundation"

    # Verify Foundation re-export structure is strictly acyclic.
    "${t}-otool" -l "$TMPDIR/build/Foundation" > "$TMPDIR/fnd_umbrella.otool"
    grep -qF '/usr/lib/libFoundation.dylib' "$TMPDIR/fnd_umbrella.otool" || {
      echo "ERROR: Foundation umbrella missing LC_REEXPORT_DYLIB for /usr/lib/libFoundation.dylib" >&2; exit 1;
    }
    grep -qF '/usr/lib/swift/libswiftFoundation.dylib' "$TMPDIR/fnd_umbrella.otool" || {
      echo "ERROR: Foundation umbrella missing LC_REEXPORT_DYLIB for /usr/lib/swift/libswiftFoundation.dylib" >&2; exit 1;
    }
    if "${t}-otool" -L "$TMPDIR/build/libswiftFoundation.dylib" | grep -qF 'Foundation.framework'; then
      echo "ERROR: circular dependency detected: libswiftFoundation.dylib references Foundation.framework" >&2
      exit 1
    fi

    # Verify required Swift 5/6 ABI exports across all eight overlays.
    "${t}-nm" -gUj "$TMPDIR/build/libswiftCoreFoundation.dylib" > "$TMPDIR/cf.syms"
    for sym in \
      '_$s14CoreFoundation9_CFObjectMp' \
      '_$s14CoreFoundation9_CFObjectPAAE2eeoiySbx_xtFZ' \
      '_$s14CoreFoundation9_CFObjectPAAE4hash4intoys6HasherVz_tF' \
      '_$s14CoreFoundation9_CFObjectPAAE9hashValueSivg' \
      '_$s14CoreFoundation9_CFObjectPSHTb' \
      '__swift_FORCE_LOAD_$_swiftCoreFoundation'; do
      grep -Fxq "$sym" "$TMPDIR/cf.syms" || {
        echo "missing expected libswiftCoreFoundation symbol $sym" >&2; exit 1;
      }
    done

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

    "${t}-nm" -gUj "$TMPDIR/build/libswiftObjectiveC.dylib" > "$TMPDIR/objc.syms"
    for sym in \
      '_$s10ObjectiveC8SelectorVMn' \
      '_$s10ObjectiveC8SelectorV2eeoiySbAC_ACtFZ' \
      '_$s10ObjectiveC8ObjCBoolVMn' \
      '_$sSo8NSObjectC10ObjectiveCE2eeoiySbAB_ABtFZ' \
      '_$sSo8NSObjectC10ObjectiveCE4hash4intoys6HasherVz_tF' \
      '_$sSo8NSObjectC10ObjectiveCE13_rawHashValue4seedS2i_tF' \
      '_$sSo8NSObjectCSH10ObjectiveCMc' \
      '__swift_FORCE_LOAD_$_swiftObjectiveC'; do
      grep -Fxq "$sym" "$TMPDIR/objc.syms" || {
        echo "missing expected libswiftObjectiveC symbol $sym" >&2; exit 1;
      }
    done

    "${t}-nm" -gUj "$TMPDIR/build/libswiftos.dylib" > "$TMPDIR/os.syms"
    for sym in \
      '_$s2os6LoggerVMa' \
      '_$s2os6LoggerVMn' \
      '_$s2os6LoggerV9subsystem8categoryACSS_SStcfC' \
      '_$s2os6LoggerV9logObjectSo03OS_a1_C0Cvg' \
      '_$s2os0A4_log_3dso0B0__ySo0a1_B7_type_ta_SVSo03OS_a1_B0Cs12StaticStringVs7CVarArg_pdtF' \
      '_$s2os21OSAllocatedUnfairLockVMn' \
      '__swift_FORCE_LOAD_$_swiftos'; do
      grep -Fxq "$sym" "$TMPDIR/os.syms" || {
        echo "missing expected libswiftos symbol $sym" >&2; exit 1;
      }
    done

    "${t}-nm" -gUj "$TMPDIR/build/libswiftDispatch.dylib" > "$TMPDIR/dispatch.syms"
    for sym in \
      '_$s8Dispatch0A4TimeV3nowACyFZ' \
      '_$s8Dispatch0A4TimeVMn' \
      '_$s8Dispatch0A3QoSVMa' \
      '_$s8Dispatch0A8WorkItemC5flags5blockAcA0abC5FlagsV_yyXBtcfc' \
      '_$s8Dispatch0A8WorkItemC6cancelyyFTj' \
      '_$s8Dispatch0A4DataVMn' \
      '_$sSo17OS_dispatch_queueC8DispatchE4mainABvgZ' \
      '_$sSo17OS_dispatch_queueC8DispatchE4sync7executexxyKXE_tKlF' \
      '_$sSo17OS_dispatch_queueC8DispatchE5async5group3qos5flags7executeySo0a1_b1_F0CSg_AC0D3QoSVAC0D13WorkItemFlagsVyyXBtF' \
      '_$sSo18OS_dispatch_sourceC8DispatchE15makeTimerSource5flags5queueSo0a1_b1_C6_timer_pAbCE0F5FlagsV_So0a1_b1_I0CSgtFZ' \
      '_$sSo21OS_dispatch_semaphoreC8DispatchE6signalSiyF' \
      '_$sSo17OS_dispatch_queueC7Combine9Scheduler8DispatchMc' \
      '__swift_FORCE_LOAD_$_swiftDispatch'; do
      grep -Fxq "$sym" "$TMPDIR/dispatch.syms" || {
        echo "missing expected libswiftDispatch symbol $sym" >&2; exit 1;
      }
    done

    "${t}-nm" -gUj "$TMPDIR/build/libswiftQuartzCore.dylib" > "$TMPDIR/qc.syms"
    for sym in \
      '_$sSo16CAFrameRateRangeV10QuartzCoreE7minimum7maximum9preferredABSf_S2fSgtcfC' \
      '__swift_FORCE_LOAD_$_swiftQuartzCore'; do
      grep -Fxq "$sym" "$TMPDIR/qc.syms" || {
        echo "missing expected libswiftQuartzCore symbol $sym" >&2; exit 1;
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
      '_$s10Foundation3URLVMa' \
      '_$s10Foundation3URLVMn' \
      '_$s10Foundation4UUIDVMa' \
      '_$s10Foundation11JSONEncoderCMa' \
      '_$s10Foundation11JSONDecoderCMa' \
      '_$s10Foundation27_KeyValueCodingAndObservingPAAE7observe_7options13changeHandlerAA05NSKeyC11ObservationCs0B4PathCyxqd__G_So0kcF7OptionsVyx_AA0kC14ObservedChangeVyqd__GtctlF' \
      '_$sSo12NSURLSessionC10FoundationE4data3for8delegateAC4DataV_So13NSURLResponseCtAC10URLRequestV_So0A12TaskDelegate_pSgtYaKF' \
      '_$sSo9NSRunLoopC10FoundationE16SchedulerOptionsVMa' \
      '_$sSo9NSRunLoopC10FoundationE17SchedulerTimeTypeV6StrideV12millisecondsyAGSiFZ' \
      '_$sSo9NSRunLoopC7Combine9Scheduler10FoundationMc' \
      '_$sSo20NSNotificationCenterC10FoundationE9PublisherV7CombineAdCMc' \
      '_$sSo20NSNotificationCenterC10FoundationE9publisher3for6objectAbCE9PublisherVSo0A4Namea_yXlSgtF' \
      '_$sSo7NSTimerC10FoundationE14TimerPublisherC7Combine011ConnectableD0ACMc' \
      '_$sSo7NSTimerC10FoundationE7publish5every9tolerance2on2in7optionsAbCE14TimerPublisherCSd_SdSgSo9NSRunLoopCSo0kL4ModeaAnCE16SchedulerOptionsVSgtFZ' \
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

    "${t}-nm" -gUj "$TMPDIR/build/libswiftUniformTypeIdentifiers.dylib" > "$TMPDIR/ut.syms"
    for sym in \
      '_$s22UniformTypeIdentifiers6UTTypeVMa' \
      '_$s22UniformTypeIdentifiers6UTTypeVMn' \
      '_$s22UniformTypeIdentifiers6UTTypeV10identifierSSvg' \
      '_$s22UniformTypeIdentifiers6UTTypeV8conforms2toSbAC_tF' \
      '_$s22UniformTypeIdentifiers6UTTypeV3pngACvgZ' \
      '_$s22UniformTypeIdentifiers6UTTypeV7fileURLACvgZ' \
      '_$s10Foundation17URLResourceValuesV22UniformTypeIdentifiersE07contentE0AD6UTTypeVSgvg' \
      '__swift_FORCE_LOAD_$_swiftUniformTypeIdentifiers'; do
      grep -Fxq "$sym" "$TMPDIR/ut.syms" || {
        echo "missing expected libswiftUniformTypeIdentifiers symbol $sym" >&2; exit 1;
      }
    done

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/usr/lib/swift" \
             "$out/System/Library/Frameworks/Foundation.framework/Versions/A" \
             "$out/usr/share/doc/kl/swift-overlays"
    mkdir -p "$dev/lib/swift/macosx"

    for d in \
      libswiftCoreFoundation.dylib \
      libswiftCoreGraphics.dylib \
      libswiftDispatch.dylib \
      libswiftFoundation.dylib \
      libswiftObjectiveC.dylib \
      libswiftQuartzCore.dylib \
      libswiftUniformTypeIdentifiers.dylib \
      libswiftos.dylib; do
      install -Dm755 "$TMPDIR/build/$d" "$out/usr/lib/swift/$d"
      if LC_ALL=C grep -qF '/nix/store/' "$out/usr/lib/swift/$d"; then
        echo "ERROR: /nix/store/ path leaked into $d" >&2
        exit 1
      fi
      ln -s "$out/usr/lib/swift/$d" "$dev/lib/swift/macosx/$d"
    done

    install -Dm755 "$TMPDIR/build/Foundation" \
      "$out/System/Library/Frameworks/Foundation.framework/Versions/A/Foundation"
    if LC_ALL=C grep -qF '/nix/store/' "$out/System/Library/Frameworks/Foundation.framework/Versions/A/Foundation"; then
      echo "ERROR: /nix/store/ path leaked into Foundation umbrella" >&2
      exit 1
    fi

    for mod in \
      CoreFoundation \
      CoreGraphics \
      Dispatch \
      Foundation \
      ObjectiveC \
      QuartzCore \
      UniformTypeIdentifiers \
      os; do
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
      --allowed-dep /usr/lib/swift/libswift_Concurrency.dylib \
      --allowed-dep /System/Library/Frameworks/Combine.framework/Versions/A/Combine \
      --allowed-dep /System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics

    runHook postInstall
  '';

  passthru = {
    kl = klMeta;
  };

  meta = with lib; {
    description = "Clean-room Swift 5/6 Darwin framework overlays (${arch})";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
