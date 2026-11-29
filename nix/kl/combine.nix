# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Clean-room kl package recipe for Combine.framework:
#   /System/Library/Frameworks/Combine.framework/Versions/A/Combine
#
# Thread-safe Swift 5/6 reactive publisher/subscriber/operator framework
# compiled with -enable-library-evolution against KidoDarwin's Swift runtime.
{ stdenv
, lib
, bash
, llvmPackages_21
, swiftPackages
, darwinCrossToolchain
, nativeLd
, libSystem
, libobjc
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
    name = "combine";
    inherit version arch;
    license = "Apache-2.0";
    summary = "Clean-room Swift 5/6 ABI-compatible Combine.framework reactive pipelines";
    depends = [ "swift-runtime" ];
    paths = [
      "System/Library/Frameworks/Combine.framework"
      "usr/share/doc/kl/combine"
    ];
  };
in
stdenv.mkDerivation {
  pname = "kido-kl-combine-${arch}";
  inherit version;

  src = ./combine;
  outputs = [ "out" "dev" ];

  dontConfigure = true;
  dontFixup = true;

  buildPhase = ''
    runHook preBuild

    mkdir -p "$TMPDIR/build" "$TMPDIR/helpers-mod" "$TMPDIR/mods"
    cp combine_helpers.h "$TMPDIR/helpers-mod/combine_helpers.h"
    cp module.modulemap "$TMPDIR/helpers-mod/module.modulemap"

    "${clang21}/bin/clang" \
      -target "${arch}-apple-macosx14.0" \
      ${clangCpuFlags} \
      -Os -fPIC -fvisibility=hidden -Wall -Wextra -Werror \
      -isysroot "${sdkBase}" \
      -isystem "${libSystem}/usr/include" \
      -c combine_helpers.c \
      -o "$TMPDIR/build/combine_helpers.o"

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
      -I "$TMPDIR/helpers-mod" \
      -file-prefix-map "$PWD=." \
      -file-prefix-map "$TMPDIR=." \
      -module-name Combine \
      -emit-module -emit-module-path "$TMPDIR/mods/Combine.swiftmodule" \
      -c -whole-module-optimization \
      CombineCore.swift CombinePublishers.swift \
      -o "$TMPDIR/build/Combine.o"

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
      ${lib.optionalString useLd64 ''-Wl,-dylib_file,/usr/lib/system/libdyld.dylib:"${libSystem}/usr/lib/system/libdyld.dylib"''} \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-fixup_chains \
      -Wl,-dead_strip_dylibs \
      -Wl,-install_name,/System/Library/Frameworks/Combine.framework/Versions/A/Combine \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,311.0.0 \
      "$TMPDIR/build/Combine.o" \
      "$TMPDIR/build/combine_helpers.o" \
      -lswiftCore -lswift_Concurrency -lobjc -lSystem \
      -Qunused-arguments \
      -o "$TMPDIR/build/Combine"

    # Verify core Combine ABI symbols are exported.
    "${t}-nm" -gUj "$TMPDIR/build/Combine" > "$TMPDIR/combine.syms"
    for sym in \
      '_$s7Combine9PublisherMp' \
      '_$s7Combine10SubscriberMp' \
      '_$s7Combine12SubscriptionMp' \
      '_$s7Combine11CancellableMp' \
      '_$s7Combine14AnyCancellableCMn' \
      '_$s7Combine14AnyCancellableC5store2inyShyACGz_tF' \
      '_$s7Combine12AnyPublisherVMn' \
      '_$s7Combine18PassthroughSubjectCMn' \
      '_$s7Combine19CurrentValueSubjectCMn' \
      '_$s7Combine16ObservableObjectMp' \
      '_$s7Combine25ObservableObjectPublisherCMn' \
      '_$s7Combine25ObservableObjectPublisherCAA0D0AAWP' \
      '_$s7Combine9PublishedVMn' \
      '_$s7Combine9PublishedV12initialValueACyxGx_tcfC' \
      '_$s7Combine9SchedulerMp' \
      '_$s7Combine10PublishersO8DebounceVMn' \
      '_$s7Combine10PublishersO9ReceiveOnVMn' \
      '_$s7Combine10PublishersO11AutoconnectCMn' \
      '_$s7Combine10PublishersO0A6LatestVMn' \
      '_$s7Combine10PublishersO0A7Latest3VMn' \
      '_$s7Combine10PublishersO5MergeVMn' \
      '_$s7Combine10PublishersO6Merge6VMn' \
      '_$s7Combine4JustVMn' \
      '_$s7Combine14AsyncPublisherVMn'; do
      grep -Fxq "$sym" "$TMPDIR/combine.syms" || {
        echo "ERROR: Combine.framework missing expected symbol $sym" >&2
        exit 1
      }
    done

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    fw="$out/System/Library/Frameworks/Combine.framework"
    mkdir -p "$fw/Versions/A/Resources" \
             "$out/usr/share/doc/kl/combine" \
             "$dev/lib/swift/macosx/Combine.swiftmodule"

    install -Dm755 "$TMPDIR/build/Combine" "$fw/Versions/A/Combine"
    if LC_ALL=C grep -qF '/nix/store/' "$fw/Versions/A/Combine"; then
      echo "ERROR: /nix/store/ path leaked into Combine.framework" >&2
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
	<string>Combine</string>
	<key>CFBundleIdentifier</key>
	<string>com.apple.Combine</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>Combine</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
	<key>CFBundleVersion</key>
	<string>311</string>
</dict>
</plist>
EOF
    chmod 644 "$fw/Versions/A/Resources/Info.plist"

    ln -s A "$fw/Versions/Current"
    ln -s Versions/Current/Combine "$fw/Combine"
    ln -s Versions/Current/Resources "$fw/Resources"

    cp "$TMPDIR/mods/Combine.swiftmodule" \
       "$dev/lib/swift/macosx/Combine.swiftmodule/${arch}-apple-macos.swiftmodule"
    ln -s "$fw/Versions/A/Combine" "$dev/lib/swift/macosx/Combine"

    install -Dm644 "${licenseText}" "$out/usr/share/doc/kl/combine/LICENSE"

    "${bash}/bin/bash" ${./check-gates.sh} \
      --root "$out" \
      --pkg-name combine \
      --arch "${arch}" \
      --license "${klMeta.license}" \
      --base-dylibs ${./base-dylibs.txt} \
      --otool "${t}-otool" \
      --objdump "${t}-objdump" \
      --allowed-dep /usr/lib/swift/libswiftCore.dylib \
      --allowed-dep /usr/lib/swift/libswift_Concurrency.dylib

    runHook postInstall
  '';

  passthru = {
    kl = klMeta;
  };

  meta = with lib; {
    description = "Clean-room Swift 5/6 Combine.framework (${arch})";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
