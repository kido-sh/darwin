# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Clean-room kl package recipe for SwiftUI.framework and Symbols.framework:
#   /System/Library/Frameworks/SwiftUI.framework/Versions/A/SwiftUI
#   /System/iOSSupport/System/Library/Frameworks/SwiftUI.framework (Mac Catalyst)
#   /System/Library/Frameworks/Symbols.framework/Versions/A/Symbols
#   /System/iOSSupport/System/Library/Frameworks/Symbols.framework (Mac Catalyst)
#
# Dual-platform (macOS AppKit + Mac Catalyst UIKit) declarative UI framework
# with reactive state graph, geometry layout solver, and native hosting
# compiled with -O -warnings-as-errors -enable-library-evolution.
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
, coregraphics
, skylight
, quartzcore
, appkit
, uikit
, swiftRuntime
, combine
, swiftOverlays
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
    name = "swiftui";
    inherit version arch;
    license = "Apache-2.0";
    summary = "Clean-room Swift 5/6 ABI-compatible SwiftUI.framework and Symbols.framework (macOS and Mac Catalyst)";
    depends = [ "swift-runtime" "combine" "swift-overlays" ];
    paths = [
      "System/Library/Frameworks/SwiftUI.framework"
      "System/iOSSupport/System/Library/Frameworks/SwiftUI.framework"
      "System/Library/Frameworks/Symbols.framework"
      "System/iOSSupport/System/Library/Frameworks/Symbols.framework"
      "usr/share/doc/kl/swiftui"
    ];
  };
in
stdenv.mkDerivation {
  pname = "kido-kl-swiftui-${arch}";
  inherit version;

  src = ./swiftui;
  outputs = [ "out" "dev" ];

  dontConfigure = true;
  dontFixup = true;

  buildPhase = ''
    runHook preBuild

    mkdir -p "$TMPDIR/build" "$TMPDIR/shim-mod" "$TMPDIR/helpers-mod" \
             "$TMPDIR/fn-mod" "$TMPDIR/cg-mod" "$TMPDIR/objc-mod" "$TMPDIR/os-mod" \
             "$TMPDIR/cf-headers" "$TMPDIR/mods"

    ln -s "${corefoundation}/include" "$TMPDIR/cf-headers/CoreFoundation"

    cp swiftui_shim.h "$TMPDIR/shim-mod/swiftui_shim.h"
    cp shim_module.modulemap "$TMPDIR/shim-mod/module.modulemap"
    cp swiftui_helpers.h "$TMPDIR/helpers-mod/swiftui_helpers.h"
    cp helpers_module.modulemap "$TMPDIR/helpers-mod/module.modulemap"
    cp "${overlayShims}/foundation_overlay_shim.h" "$TMPDIR/fn-mod/foundation_overlay_shim.h"
    cp "${overlayShims}/foundation_module.modulemap" "$TMPDIR/fn-mod/module.modulemap"
    cp "${overlayShims}/cg_overlay_shim.h" "$TMPDIR/cg-mod/cg_overlay_shim.h"
    cp "${overlayShims}/cg_module.modulemap" "$TMPDIR/cg-mod/module.modulemap"
    cp "${overlayShims}/objc_overlay_shim.h" "$TMPDIR/objc-mod/objc_overlay_shim.h"
    cp "${overlayShims}/objc_module.modulemap" "$TMPDIR/objc-mod/module.modulemap"
    cp "${overlayShims}/os_overlay_shim.h" "$TMPDIR/os-mod/os_overlay_shim.h"
    cp "${overlayShims}/os_module.modulemap" "$TMPDIR/os-mod/module.modulemap"

    "${clang21}/bin/clang" \
      -x objective-c -fno-objc-arc -fblocks \
      -target "${arch}-apple-macosx14.0" \
      ${clangCpuFlags} \
      -Os -fPIC -fvisibility=hidden -Wall -Wextra -Werror \
      -D__PUREDARWIN__=1 \
      -isysroot "${sdkBase}" \
      -I"${coregraphics}/usr/include" \
      -isystem "${foundation}/usr/include" \
      -isystem "$TMPDIR/cf-headers" \
      -I"${libobjc}/usr/include" \
      -I"${libSystem}/usr/include" \
      -isystem "${corefoundation}/include" \
      -c swiftui_helpers.m \
      -o "$TMPDIR/build/swiftui_helpers.o"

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
      -file-prefix-map "$PWD=." \
      -file-prefix-map "$TMPDIR=." \
      -module-name Symbols \
      -emit-module -emit-module-path "$TMPDIR/mods/Symbols.swiftmodule" \
      -c -whole-module-optimization \
      Symbols.swift \
      -o "$TMPDIR/build/Symbols.o"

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
      ${lib.optionalString useLd64 ''-Wl,-dylib_file,/usr/lib/system/libdyld.dylib:"${libSystem}/usr/lib/system/libdyld.dylib"''} \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-fixup_chains \
      -Wl,-dead_strip_dylibs \
      -Wl,-install_name,/System/Library/Frameworks/Symbols.framework/Versions/A/Symbols \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,190.4.0 \
      "$TMPDIR/build/Symbols.o" \
      -lswiftCore -lSystem \
      -Qunused-arguments \
      -o "$TMPDIR/build/Symbols"

    "${t}-nm" -gUj "$TMPDIR/build/Symbols" > "$TMPDIR/symbols.syms"
    for sym in \
      '_$s7Symbols19ReplaceSymbolEffectVAA0cD0AAMc' \
      '_$s7Symbols19ReplaceSymbolEffectVACycfC' \
      '_$s7Symbols19ReplaceSymbolEffectVMa' \
      '_$s7Symbols19SymbolEffectOptionsV7defaultACvgZ' \
      '_$s7Symbols19SymbolEffectOptionsVMa'; do
      grep -Fxq "$sym" "$TMPDIR/symbols.syms" || {
        echo "ERROR: Symbols.framework missing expected symbol $sym" >&2
        exit 1
      }
    done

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
      -I "$TMPDIR/mods" \
      -I "$TMPDIR/shim-mod" \
      -I "$TMPDIR/helpers-mod" \
      -I "$TMPDIR/fn-mod" \
      -I "$TMPDIR/cg-mod" \
      -I "$TMPDIR/objc-mod" \
      -I "$TMPDIR/os-mod" \
      -file-prefix-map "$PWD=." \
      -file-prefix-map "$TMPDIR=." \
      -module-name SwiftUI \
      -emit-module -emit-module-path "$TMPDIR/mods/SwiftUI.swiftmodule" \
      -c -whole-module-optimization \
      SwiftUICoreTypes.swift \
      SwiftUIStateAndEnv.swift \
      SwiftUIColorFontShape.swift \
      SwiftUIViewsAndLayout.swift \
      SwiftUIModifiersAndGestures.swift \
      SwiftUIHosting.swift \
      -o "$TMPDIR/build/SwiftUI.o"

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
      -F"${skylight}/System/Library/PrivateFrameworks" \
      ${lib.optionalString useLd64 ''-Wl,-dylib_file,/usr/lib/system/libdyld.dylib:"${libSystem}/usr/lib/system/libdyld.dylib" -Wl,-dylib_file,/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight:"${skylight}/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight"''} \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-fixup_chains \
      -Wl,-dead_strip_dylibs \
      -Wl,-install_name,/System/Library/Frameworks/SwiftUI.framework/Versions/A/SwiftUI \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,6.4.41 \
      "$TMPDIR/build/SwiftUI.o" \
      "$TMPDIR/build/swiftui_helpers.o" \
      "$TMPDIR/build/Symbols" \
      "${combine}/System/Library/Frameworks/Combine.framework/Versions/A/Combine" \
      "${coregraphics}/System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics" \
      "${quartzcore}/System/Library/Frameworks/QuartzCore.framework/Versions/A/QuartzCore" \
      "${appkit}/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit" \
      "${uikit}/System/iOSSupport/System/Library/Frameworks/UIKit.framework/Versions/A/UIKit" \
      -lswiftFoundation -lswiftCoreGraphics -lswiftObjectiveC \
      -lswiftUniformTypeIdentifiers -lswiftos \
      -lswiftCore -lswift_Concurrency -lFoundation -lCoreFoundation -lobjc -lSystem \
      -Qunused-arguments \
      -o "$TMPDIR/build/SwiftUI"

    # Verify core macOS and Mac Catalyst SwiftUI ABI exports and zero leaked helpers.
    "${t}-nm" -gUj "$TMPDIR/build/SwiftUI" > "$TMPDIR/swiftui.syms"
    for sym in \
      '_$s7SwiftUI4ViewMp' \
      '_$s7SwiftUI12ViewModifierMp' \
      '_$s7SwiftUI14EnvironmentKeyMp' \
      '_$s7SwiftUI13PreferenceKeyMp' \
      '_$s7SwiftUI19NSViewRepresentableMp' \
      '_$s7SwiftUI19UIViewRepresentableMp' \
      '_$s7SwiftUI13NSHostingViewC04rootD0ACyxGx_tcfC' \
      '_$s7SwiftUI19UIHostingControllerC8rootViewACyxGx_tcfc' \
      '_$s7SwiftUI19UIHostingControllerC12sizeThatFits2inSo6CGSizeVAG_tFTj' \
      '_$s7SwiftUI5StateV12wrappedValueACyxGx_tcfC' \
      '_$s7SwiftUI7BindingV3get3setACyxGxyc_yxctcfC' \
      '_$s7SwiftUI14ObservedObjectV12wrappedValueACyxGx_tcfC' \
      '_$s7SwiftUI11StateObjectV12wrappedValuexvg' \
      '_$s7SwiftUI10AppStorageV12wrappedValue_5storeACySSGSS_SSSo14NSUserDefaultsCSgtcSSRszlufC' \
      '_$s7SwiftUI10FocusStateVACySbGycSbRszrlufC' \
      '_$s7SwiftUI11EnvironmentV7ContentOMn' \
      '_$s7SwiftUI17EnvironmentValuesVACycfC' \
      '_$s7SwiftUI5ColorV02nsC0ACSo7NSColorC_tcfC' \
      '_$s7SwiftUI5ColorV02uiC0ACSo7UIColorC_tcfC' \
      '_$sSo7NSColorC7SwiftUIEyAbC5ColorVcfC' \
      '_$sSo7UIColorC7SwiftUIEyAbC5ColorVcfC' \
      '_$s7SwiftUI4TextVN' \
      '_$s7SwiftUI5ImageV10systemNameACSS_tcfC' \
      '_$s7SwiftUI6VStackV9alignment7spacing7contentACyxGAA19HorizontalAlignmentV_12CoreGraphics7CGFloatVSgxyXEtcfC' \
      '_$s7SwiftUI6HStackV9alignment7spacing7contentACyxGAA17VerticalAlignmentV_12CoreGraphics7CGFloatVSgxyXEtcfC' \
      '_$s7SwiftUI6LayoutMp' \
      '_$s7SwiftUI7ForEachVA2A4ViewR0_rlE_2id7contentACyxq_q0_Gx_s7KeyPathCy7ElementQzq_Gq0_AKctcfC' \
      '_$s7SwiftUI7SectionVA2A4TextVRszAA4ViewR_AA05EmptyE0VRs0_rlE_7contentACyAEq_AHGAA18LocalizedStringKeyV_q_yXEtcfC' \
      '_$s7SwiftUI12_FrameLayoutVN' \
      '_$s7SwiftUI16_FlexFrameLayoutVN' \
      '_$s7SwiftUI13withAnimationyxAA0D0VSg_xyKXEtKlF' \
      '_$sSM7SwiftUIE4move11fromOffsets8toOffsety10Foundation8IndexSetV_SitF' \
      '_$sSi7SwiftUI18_FormatSpecifiableAAWP' \
      '_$ss5NeverO7SwiftUI4ViewACWP' \
      '_$sxSg7SwiftUI4ViewA2bCRzlMc' \
      '_$s7SwiftUI17ContentTransitionV12symbolEffect_7optionsACx_7Symbols06SymbolF7OptionsVtAF0cdiF0RzAF0iF0RzlFZ'; do
      grep -Fxq "$sym" "$TMPDIR/swiftui.syms" || {
        echo "ERROR: SwiftUI.framework missing expected symbol $sym" >&2
        exit 1
      }
    done
    if grep -q '^_kido_sui_' "$TMPDIR/swiftui.syms"; then
      echo "ERROR: SwiftUI.framework leaked internal C helper symbol" >&2
      exit 1
    fi

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    fw="$out/System/Library/Frameworks/SwiftUI.framework"
    mkdir -p "$fw/Versions/A/Resources" \
             "$out/usr/share/doc/kl/swiftui" \
             "$dev/lib/swift/macosx/SwiftUI.swiftmodule"

    install -Dm755 "$TMPDIR/build/SwiftUI" "$fw/Versions/A/SwiftUI"
    if LC_ALL=C grep -qF '/nix/store/' "$fw/Versions/A/SwiftUI"; then
      echo "ERROR: /nix/store/ path leaked into SwiftUI.framework" >&2
      exit 1
    fi

    cat > "$fw/Versions/A/Resources/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>English</string>
	<key>CFBundleExecutable</key>
	<string>SwiftUI</string>
	<key>CFBundleIdentifier</key>
	<string>com.apple.SwiftUI</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>SwiftUI</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>6.4.41</string>
	<key>CFBundleVersion</key>
	<string>6.4.41</string>
</dict>
</plist>
EOF
    chmod 644 "$fw/Versions/A/Resources/Info.plist"

    ln -s A "$fw/Versions/Current"
    ln -s Versions/Current/SwiftUI "$fw/SwiftUI"
    ln -s Versions/Current/Resources "$fw/Resources"

    cp "$TMPDIR/mods/SwiftUI.swiftmodule" \
       "$dev/lib/swift/macosx/SwiftUI.swiftmodule/${arch}-apple-macos.swiftmodule"
    ln -s "$fw/Versions/A/SwiftUI" "$dev/lib/swift/macosx/SwiftUI"

    sfw="$out/System/Library/Frameworks/Symbols.framework"
    mkdir -p "$sfw/Versions/A/Resources" \
             "$dev/lib/swift/macosx/Symbols.swiftmodule"
    install -Dm755 "$TMPDIR/build/Symbols" "$sfw/Versions/A/Symbols"
    if LC_ALL=C grep -qF '/nix/store/' "$sfw/Versions/A/Symbols"; then
      echo "ERROR: /nix/store/ path leaked into Symbols.framework" >&2
      exit 1
    fi
    cat > "$sfw/Versions/A/Resources/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>English</string>
	<key>CFBundleExecutable</key>
	<string>Symbols</string>
	<key>CFBundleIdentifier</key>
	<string>com.apple.Symbols</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>Symbols</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>190.4.0</string>
	<key>CFBundleVersion</key>
	<string>190.4.0</string>
</dict>
</plist>
EOF
    chmod 644 "$sfw/Versions/A/Resources/Info.plist"
    ln -s A "$sfw/Versions/Current"
    ln -s Versions/Current/Symbols "$sfw/Symbols"
    ln -s Versions/Current/Resources "$sfw/Resources"
    cp "$TMPDIR/mods/Symbols.swiftmodule" \
       "$dev/lib/swift/macosx/Symbols.swiftmodule/${arch}-apple-macos.swiftmodule"
    ln -s "$sfw/Versions/A/Symbols" "$dev/lib/swift/macosx/Symbols"

    install -Dm644 "${licenseText}" "$out/usr/share/doc/kl/swiftui/LICENSE"

    "${bash}/bin/bash" ${./check-gates.sh} \
      --root "$out" \
      --pkg-name swiftui \
      --arch "${arch}" \
      --license "${klMeta.license}" \
      --base-dylibs ${./base-dylibs.txt} \
      --otool "${t}-otool" \
      --objdump "${t}-objdump" \
      --allowed-dep /usr/lib/swift/libswiftCore.dylib \
      --allowed-dep /usr/lib/swift/libswift_Concurrency.dylib \
      --allowed-dep /usr/lib/swift/libswiftFoundation.dylib \
      --allowed-dep /usr/lib/swift/libswiftCoreGraphics.dylib \
      --allowed-dep /usr/lib/swift/libswiftObjectiveC.dylib \
      --allowed-dep /usr/lib/swift/libswiftUniformTypeIdentifiers.dylib \
      --allowed-dep /usr/lib/swift/libswiftos.dylib \
      --allowed-dep /System/Library/Frameworks/Symbols.framework/Versions/A/Symbols \
      --allowed-dep /System/Library/Frameworks/Combine.framework/Versions/A/Combine \
      --allowed-dep /System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics \
      --allowed-dep /System/Library/Frameworks/AppKit.framework/Versions/C/AppKit \
      --allowed-dep /System/iOSSupport/System/Library/Frameworks/UIKit.framework/Versions/A/UIKit

    # Expose Mac Catalyst framework paths pointing to the unified macOS binaries.
    mkdir -p "$out/System/iOSSupport/System/Library/Frameworks"
    ln -s ../../../../Library/Frameworks/SwiftUI.framework \
      "$out/System/iOSSupport/System/Library/Frameworks/SwiftUI.framework"
    test -f "$out/System/iOSSupport/System/Library/Frameworks/SwiftUI.framework/Versions/A/SwiftUI"
    ln -s ../../../../Library/Frameworks/Symbols.framework \
      "$out/System/iOSSupport/System/Library/Frameworks/Symbols.framework"
    test -f "$out/System/iOSSupport/System/Library/Frameworks/Symbols.framework/Versions/A/Symbols"

    runHook postInstall
  '';

  passthru = {
    kl = klMeta;
  };

  meta = with lib; {
    description = "Clean-room Swift 5/6 SwiftUI.framework for macOS and Mac Catalyst (${arch})";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
