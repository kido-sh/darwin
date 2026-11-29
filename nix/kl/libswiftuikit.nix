# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Clean-room Swift 5/6 Mac Catalyst UIKit overlay:
#   /System/iOSSupport/usr/lib/swift/libswiftUIKit.dylib
#
# Built against KidoDarwin's Swift runtime, Darwin Swift overlays, and
# Catalyst UIKit.framework. Enforces thin ARM64/arm64e Mach-O ABI,
# ARMv8.0-A ISA portability (arm64), closed dependency closure, and zero
# /nix/store/ path leaks.
{ stdenv
, lib
, llvmPackages_21
, swiftPackages
, darwinCrossToolchain
, nativeLd
, libSystem
, libobjc
, corefoundation
, foundation
, swiftRuntime
, swiftOverlays
, combine
, uikit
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
in
stdenv.mkDerivation {
  pname = "kido-libswiftuikit-${arch}";
  inherit version;

  src = ./uikit-overlay;
  outputs = [ "out" "dev" ];

  dontConfigure = true;
  dontFixup = true;

  buildPhase = ''
    runHook preBuild

    mkdir -p "$TMPDIR/build" "$TMPDIR/uikit-mod" "$TMPDIR/fn-mod" "$TMPDIR/cg-mod" \
             "$TMPDIR/objc-mod" "$TMPDIR/mods"

    cp uikit_overlay_shim.h "$TMPDIR/uikit-mod/uikit_overlay_shim.h"
    cp uikit_module.modulemap "$TMPDIR/uikit-mod/module.modulemap"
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
      -I "$TMPDIR/uikit-mod" \
      -I "$TMPDIR/fn-mod" \
      -I "$TMPDIR/cg-mod" \
      -I "$TMPDIR/objc-mod" \
      -file-prefix-map "$PWD=." \
      -file-prefix-map "$TMPDIR=." \
      -module-name UIKit \
      -emit-module -emit-module-path "$TMPDIR/mods/UIKit.swiftmodule" \
      -c UIKitOverlay.swift \
      -o "$TMPDIR/build/UIKitOverlay.o"

    "${clang21}/bin/clang" \
      -target "${arch}-apple-macosx14.0" \
      ${clangCpuFlags} \
      -Os -fPIC -Wall -Wextra -Werror \
      -isysroot "${sdkBase}" \
      -isystem "${libSystem}/usr/include" \
      -c force_load_uikit.c \
      -o "$TMPDIR/build/force_load_uikit.o"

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
      -Wl,-install_name,/System/iOSSupport/usr/lib/swift/libswiftUIKit.dylib \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,7606.1.101 \
      "$TMPDIR/build/UIKitOverlay.o" \
      "$TMPDIR/build/force_load_uikit.o" \
      "${uikit}/System/iOSSupport/System/Library/Frameworks/UIKit.framework/Versions/A/UIKit" \
      -lswiftFoundation -lswiftCoreGraphics -lswiftObjectiveC -lswiftCore -lFoundation -lobjc -lSystem \
      -Qunused-arguments \
      -o "$TMPDIR/build/libswiftUIKit.dylib"

    # Verify all required Swift UIKit overlay ABI exports.
    "${t}-nm" -gUj "$TMPDIR/build/libswiftUIKit.dylib" > "$TMPDIR/uikit_ov.syms"
    for sym in \
      '_$s5UIKit14UIPointerShapeO12verticalBeamyAC12CoreGraphics7CGFloatV_tcACmFWC' \
      '_$s5UIKit14UIPointerShapeOMa' \
      '_$sSo12UIKeyCommandC5UIKitE5title5image6action5input13modifierFlags12propertyList10alternates20discoverabilityTitle10attributes5stateABSS_So7UIImageCSg10ObjectiveC8SelectorVSSSo0a8ModifierI0VypSgSaySo18UICommandAlternateCGSSSgSo23UIMenuElementAttributesVSo0wX5StateVtcfC' \
      '_$sSo13UIFocusSystemC5UIKitE05focusB03forABSgSo0A11Environment_p_tFZ' \
      '_$sSo14UIPointerStyleC5UIKitE5shape15constrainedAxesAbC0A5ShapeO_So6UIAxisVtcfC' \
      '_$sSo23UIEditMenuConfigurationC5UIKitE10identifier11sourcePointABs11AnyHashableVSg_So7CGPointVtcfC' \
      '_$sSo23UIEditMenuConfigurationC5UIKitE10identifiers11AnyHashableVvg' \
      '_$sSo6UIMenuC5UIKitE5title5image10identifier7options8childrenABSS_So7UIImageCSgSo0A10IdentifieraSgSo0A7OptionsVSaySo0A7ElementCGtcfC' \
      '_$sSo6UIMenuC5UIKitE5title8subtitle5image10identifier7options20preferredElementSize8childrenABSS_SSSgSo7UIImageCSgSo0A10IdentifieraSgSo0A7OptionsVSo0aiJ0VSaySo0aI0CGtcfC' \
      '_$sSo8UIActionC5UIKitE5title5image10identifier20discoverabilityTitle10attributes5state7handlerABSS_So7UIImageCSgSo0A10IdentifieraSgSSSgSo23UIMenuElementAttributesVSo0mN5StateVyABctcfC' \
      '_$sSo9UICommandC5UIKitE5title5image6action12propertyList10alternates20discoverabilityTitle10attributes5stateABSS_So7UIImageCSg10ObjectiveC8SelectorVypSgSaySo0A9AlternateCGSSSgSo23UIMenuElementAttributesVSo0qR5StateVtcfC' \
      '__swift_FORCE_LOAD_$_swiftUIKit'; do
      grep -Fxq "$sym" "$TMPDIR/uikit_ov.syms" || {
        echo "ERROR: libswiftUIKit.dylib missing expected symbol $sym" >&2
        exit 1
      }
    done

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/System/iOSSupport/usr/lib/swift" \
             "$dev/lib/swift/macosx/UIKit.swiftmodule"

    install -Dm755 "$TMPDIR/build/libswiftUIKit.dylib" \
      "$out/System/iOSSupport/usr/lib/swift/libswiftUIKit.dylib"
    if LC_ALL=C grep -qF '/nix/store/' "$out/System/iOSSupport/usr/lib/swift/libswiftUIKit.dylib"; then
      echo "ERROR: /nix/store/ path leaked into libswiftUIKit.dylib" >&2
      exit 1
    fi

    # Verify Mach-O install name and closed dependency set.
    "${t}-otool" -L "$out/System/iOSSupport/usr/lib/swift/libswiftUIKit.dylib" | tail -n +2 > "$TMPDIR/deps.txt"
    grep -qF '/System/iOSSupport/usr/lib/swift/libswiftUIKit.dylib' "$TMPDIR/deps.txt" || {
      echo "ERROR: libswiftUIKit.dylib install name mismatch" >&2
      exit 1
    }
    if grep -Eq '/nix/store/|@rpath/|@loader_path/|@executable_path/' "$TMPDIR/deps.txt"; then
      echo "ERROR: libswiftUIKit.dylib carries forbidden dependency path" >&2
      cat "$TMPDIR/deps.txt" >&2
      exit 1
    fi

    ${lib.optionalString (arch == "arm64") ''
    # ARMv8.0-A ISA portability scan (reject LSE/PAC/SVE/SME/FP16 on arm64).
    "${t}-objdump" -d --no-show-raw-insn "$out/System/iOSSupport/usr/lib/swift/libswiftUIKit.dylib" > "$TMPDIR/disasm.txt"
    bad_insns=$(LC_ALL=C awk '
      /^[[:space:]]*[0-9a-f]+:/ {
        mnem = tolower($2);
        if (mnem ~ /^(ldadd|stadd|swp|cas|casp|ldclr|stclr|ldset|stset|ldeor|steor|ldsmax|ldsmin|ldumax|ldumin|stsmax|stsmin|stumax|stumin|ldlar|stllr|pac|aut|xpac|braa|brab|blraa|blrab|retaa|retab|ldraa|ldrab|bti|sb$|whilel|whileh|whileg|ptrue|pfalse|ptest|smstart|smstop)/) {
          print mnem;
        }
      }
    ' "$TMPDIR/disasm.txt" | sort -u)
    if [ -n "$bad_insns" ]; then
      echo "ERROR: libswiftUIKit.dylib contains forbidden ARMv8.1+ instructions: $bad_insns" >&2
      exit 1
    fi
    ''}

    cp "$TMPDIR/mods/UIKit.swiftmodule" \
       "$dev/lib/swift/macosx/UIKit.swiftmodule/${arch}-apple-macos.swiftmodule"
    ln -s "$out/System/iOSSupport/usr/lib/swift/libswiftUIKit.dylib" \
       "$dev/lib/swift/macosx/libswiftUIKit.dylib"

    runHook postInstall
  '';

  meta = with lib; {
    description = "Clean-room Swift 5/6 Mac Catalyst UIKit overlay (${arch})";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
