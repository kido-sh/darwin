# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Clean-room Apache-2.0 /usr/bin/metal-info CLI reporting Metal device info
# and linking only libSystem, libobjc, CoreFoundation, Foundation, and Metal.
{ stdenv
, lib
, darwinCrossToolchain
, targetTriple ? "arm64-apple-darwin20.4"
, arch ? "arm64"
, nativeLd
, libSystem
, libobjc
, corefoundation
, foundation
, metal
, src
, appleSdk
}:

let
  t = "${darwinCrossToolchain}/bin/${targetTriple}";
  sdk = "${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk";
in
stdenv.mkDerivation {
  pname = "kido-metal-info";
  version = "1.0.0";

  inherit src;

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    export DARWIN_SDK_ROOT="${sdk}"

    mkdir -p cf-headers
    ln -s ${corefoundation}/include cf-headers/CoreFoundation

    ${t}-clang -arch ${arch} -isysroot "${sdk}" \
      -x objective-c -fno-objc-arc -fblocks -Os -DNDEBUG -D__PUREDARWIN__=1 \
      -Wall -Wextra -Werror \
      -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 \
      -ffile-prefix-map="$PWD=." \
      -isystem ${../../kl/darwin-sdk} \
      -isystem ${foundation}/usr/include \
      -isystem cf-headers \
      -I${libobjc}/usr/include \
      -I${libSystem}/usr/include \
      -isystem ${corefoundation}/include \
      -c src/Userspace/metal_info/metal_info.m -o metal_info.o

    ${t}-clang -arch ${arch} -isysroot "${sdk}" --ld-path=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${libobjc}/usr/lib -L${corefoundation}/usr/lib \
      -L${foundation}/usr/lib -L${metal}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-dylinker_install_name,/usr/lib/dyld \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-fixup_chains -Wl,-dead_strip -Wl,-dead_strip_dylibs \
      metal_info.o -lMetal -lFoundation -lCoreFoundation -lobjc -lSystem -o metal-info

    ${t}-strip -x metal-info
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 metal-info "$out/usr/bin/metal-info"

    # Verify linkage closure: must stay strictly within libSystem, libobjc,
    # CoreFoundation, Foundation, and Metal.
    deps=$(${t}-otool -L "$out/usr/bin/metal-info" | tail -n +2 | awk '{ print $1 }' | LC_ALL=C sort)
    for dep in $deps; do
      case "$dep" in
        /usr/lib/libSystem.B.dylib|\
        /usr/lib/libobjc.A.dylib|\
        /usr/lib/libCoreFoundation.dylib|\
        /usr/lib/libFoundation.dylib|\
        /System/Library/Frameworks/Metal.framework/Versions/A/Metal)
          ;;
        *)
          echo "ERROR: unexpected dynamic library dependency in metal-info: $dep" >&2
          ${t}-otool -L "$out/usr/bin/metal-info" >&2
          exit 1
          ;;
      esac
    done
    if ! printf '%s\n' "$deps" | grep -Fxq "/System/Library/Frameworks/Metal.framework/Versions/A/Metal"; then
      echo "ERROR: metal-info did not link Metal.framework:" >&2
      ${t}-otool -L "$out/usr/bin/metal-info" >&2
      exit 1
    fi
    if ! printf '%s\n' "$deps" | grep -Fxq "/usr/lib/libSystem.B.dylib"; then
      echo "ERROR: metal-info did not link libSystem.B.dylib:" >&2
      ${t}-otool -L "$out/usr/bin/metal-info" >&2
      exit 1
    fi
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Clean-room Apache-2.0 /usr/bin/metal-info GPU device inspection CLI";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
