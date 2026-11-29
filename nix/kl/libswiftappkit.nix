# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Clean-room Swift 5/6 AppKit overlay:
#   /usr/lib/swift/libswiftAppKit.dylib
#
# Built against KidoDarwin's Swift runtime, Darwin Swift overlays, and
# AppKit.framework. Enforces thin ARM64/arm64e Mach-O ABI, ARMv8.0-A ISA
# portability (arm64), closed dependency closure, and zero /nix/store/ leaks.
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
, appkit
, swiftRuntime
, swiftOverlays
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

  overlayShims = ./swift-overlays;
  licenseText = builtins.path {
    path = ../../LICENSES/Apache-2.0.txt;
    name = "Apache-2.0.txt";
  };

  klMeta = {
    name = "libswiftappkit";
    inherit version arch;
    license = "Apache-2.0";
    summary = "Clean-room Swift 5/6 ABI-compatible AppKit overlay";
    depends = [ "swift-runtime" "swift-overlays" ];
    paths = [
      "usr/lib/swift/libswiftAppKit.dylib"
      "usr/share/doc/kl/libswiftappkit"
    ];
  };
in
stdenv.mkDerivation {
  pname = "kido-libswiftappkit-${arch}";
  inherit version;

  src = ./appkit-overlay;
  outputs = [ "out" "dev" ];

  dontConfigure = true;
  dontFixup = true;

  buildPhase = ''
    runHook preBuild

    mkdir -p "$TMPDIR/build" "$TMPDIR/ak-mod" "$TMPDIR/helpers-mod" \
             "$TMPDIR/fn-mod" "$TMPDIR/cg-mod" "$TMPDIR/objc-mod" "$TMPDIR/mods"

    cp appkit_overlay_shim.h "$TMPDIR/ak-mod/appkit_overlay_shim.h"
    cp appkit_module.modulemap "$TMPDIR/ak-mod/module.modulemap"
    cp appkit_helpers.h "$TMPDIR/helpers-mod/appkit_helpers.h"
    cp helpers_module.modulemap "$TMPDIR/helpers-mod/module.modulemap"
    cp "${overlayShims}/foundation_overlay_shim.h" "$TMPDIR/fn-mod/foundation_overlay_shim.h"
    cp "${overlayShims}/foundation_module.modulemap" "$TMPDIR/fn-mod/module.modulemap"
    cp "${overlayShims}/cg_overlay_shim.h" "$TMPDIR/cg-mod/cg_overlay_shim.h"
    cp "${overlayShims}/cg_module.modulemap" "$TMPDIR/cg-mod/module.modulemap"
    cp "${overlayShims}/objc_overlay_shim.h" "$TMPDIR/objc-mod/objc_overlay_shim.h"
    cp "${overlayShims}/objc_module.modulemap" "$TMPDIR/objc-mod/module.modulemap"

    "${hostSwift}/bin/swift-frontend" \
      -frontend \
      -target "${arch}-apple-macosx14.0" \
      ${swiftCpuFlags} \
      -enable-library-evolution \
      -parse-as-library \
      -O \
      -warnings-as-errors \
      -sdk "${sdkBase}" \
      -I "${swiftRuntime.dev}/lib/swift/macosx" \
      -I "${combine.dev}/lib/swift/macosx" \
      -I "${swiftOverlays.dev}/lib/swift/macosx" \
      -I "$TMPDIR/ak-mod" \
      -I "$TMPDIR/helpers-mod" \
      -I "$TMPDIR/fn-mod" \
      -I "$TMPDIR/cg-mod" \
      -I "$TMPDIR/objc-mod" \
      -file-prefix-map "$PWD=." \
      -file-prefix-map "$TMPDIR=." \
      -module-name AppKit \
      -emit-module -emit-module-path "$TMPDIR/mods/AppKit.swiftmodule" \
      -c AppKitOverlay.swift \
      -o "$TMPDIR/build/AppKitOverlay.o"

    "${clang21}/bin/clang" \
      -target "${arch}-apple-macosx14.0" \
      ${clangCpuFlags} \
      -Os -fPIC -fvisibility=hidden -Wall -Wextra -Werror \
      -isysroot "${sdkBase}" \
      -isystem "${libSystem}/usr/include" \
      -c appkit_overlay_helpers.c \
      -o "$TMPDIR/build/appkit_overlay_helpers.o"

    "${clang21}/bin/clang" \
      -target "${arch}-apple-macosx14.0" \
      ${clangCpuFlags} \
      -dynamiclib \
      --ld-path="${linkerBin}" \
      -nostdlib \
      -isysroot "${sdkBase}" \
      -L"${swiftRuntime}/usr/lib/swift" \
      -L"${swiftOverlays}/usr/lib/swift" \
      -L"${libSystem}/usr/lib" \
      -L"${libSystem}/usr/lib/system" \
      -L"${libobjc}/usr/lib" \
      -L"${corefoundation}/usr/lib" \
      -L"${foundation}/usr/lib" \
      ${lib.optionalString useLd64 ''-Wl,-dylib_file,/usr/lib/system/libdyld.dylib:"${libSystem}/usr/lib/system/libdyld.dylib"''} \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-fixup_chains \
      -Wl,-dead_strip_dylibs \
      -Wl,-install_name,/usr/lib/swift/libswiftAppKit.dylib \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,115.0.0 \
      "$TMPDIR/build/AppKitOverlay.o" \
      "$TMPDIR/build/appkit_overlay_helpers.o" \
      "${appkit}/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit" \
      -lswiftFoundation -lswiftCoreGraphics -lswiftObjectiveC -lswiftCore -lFoundation -lobjc -lSystem \
      -Qunused-arguments \
      -o "$TMPDIR/build/libswiftAppKit.dylib"

    "${t}-nm" -gUj "$TMPDIR/build/libswiftAppKit.dylib" > "$TMPDIR/ak_ov.syms"
    for sym in \
      '_$s6AppKit17NSApplicationMainys5Int32VAD_SpySpys4Int8VGSgGtF' \
      '__swift_FORCE_LOAD_$_swiftAppKit'; do
      grep -Fxq "$sym" "$TMPDIR/ak_ov.syms" || {
        echo "ERROR: libswiftAppKit.dylib missing expected symbol $sym" >&2
        exit 1
      }
    done
    if grep -q '^_kido_ak_' "$TMPDIR/ak_ov.syms"; then
      echo "ERROR: libswiftAppKit.dylib leaked internal C helper symbol" >&2
      exit 1
    fi

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/usr/lib/swift" \
             "$out/usr/share/doc/kl/libswiftappkit" \
             "$dev/lib/swift/macosx/AppKit.swiftmodule"

    install -Dm755 "$TMPDIR/build/libswiftAppKit.dylib" \
      "$out/usr/lib/swift/libswiftAppKit.dylib"
    if LC_ALL=C grep -qF '/nix/store/' "$out/usr/lib/swift/libswiftAppKit.dylib"; then
      echo "ERROR: /nix/store/ path leaked into libswiftAppKit.dylib" >&2
      exit 1
    fi

    install -Dm644 "${licenseText}" "$out/usr/share/doc/kl/libswiftappkit/LICENSE"

    "${bash}/bin/bash" ${./check-gates.sh} \
      --root "$out" \
      --pkg-name libswiftappkit \
      --arch "${arch}" \
      --license "${klMeta.license}" \
      --base-dylibs ${./base-dylibs.txt} \
      --otool "${t}-otool" \
      --objdump "${t}-objdump" \
      --allowed-dep /usr/lib/swift/libswiftCore.dylib \
      --allowed-dep /usr/lib/swift/libswiftCoreGraphics.dylib \
      --allowed-dep /usr/lib/swift/libswiftFoundation.dylib \
      --allowed-dep /usr/lib/swift/libswiftObjectiveC.dylib \
      --allowed-dep /System/Library/Frameworks/AppKit.framework/Versions/C/AppKit

    cp "$TMPDIR/mods/AppKit.swiftmodule" \
       "$dev/lib/swift/macosx/AppKit.swiftmodule/${arch}-apple-macos.swiftmodule"
    ln -s "$out/usr/lib/swift/libswiftAppKit.dylib" \
       "$dev/lib/swift/macosx/libswiftAppKit.dylib"

    runHook postInstall
  '';

  passthru = {
    kl = klMeta;
  };

  meta = with lib; {
    description = "Clean-room Swift 5/6 AppKit overlay (${arch})";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
