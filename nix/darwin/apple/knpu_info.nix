# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Clean-room Apache-2.0 /usr/bin/knpu-info CLI and libknpu static client library
# inspecting IOVirtIONPU accelerator devices and linking only libSystem,
# CoreFoundation, and IOKit.
{ stdenv
, lib
, darwinCrossToolchain
, targetTriple ? "arm64-apple-darwin20.4"
, arch ? "arm64"
, nativeLd
, libSystem
, corefoundation
, iokit
, src
, appleSdk
}:

let
  t = "${darwinCrossToolchain}/bin/${targetTriple}";
  sdk = "${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk";
in
stdenv.mkDerivation {
  pname = "kido-knpu-info";
  version = "1.0.0";

  inherit src;

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    export DARWIN_SDK_ROOT="${sdk}"

    mkdir -p cf-headers iokit-headers
    ln -s ${corefoundation}/include cf-headers/CoreFoundation
    ln -s ${iokit}/System/Library/Frameworks/IOKit.framework/Versions/A/Headers iokit-headers/IOKit

    CFLAGS="-arch ${arch} -isysroot ${sdk} -std=c11 -Os -DNDEBUG -D__PUREDARWIN__=1 \
      -Wall -Wextra -Werror \
      -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 \
      -ffile-prefix-map=$PWD=. \
      -Isrc/Libraries/KidoNPU \
      -Icf-headers \
      -Iiokit-headers \
      -I${libSystem}/usr/include \
      -isystem ${corefoundation}/include"

    ${t}-clang $CFLAGS -c src/Libraries/KidoNPU/knpu_client.c -o knpu_client.o
    ${t}-clang $CFLAGS -c src/Userspace/knpu_info/knpu_info.c -o knpu_info.o

    ${t}-clang -arch ${arch} -isysroot "${sdk}" --ld-path=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${corefoundation}/usr/lib -L${iokit}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-dylinker_install_name,/usr/lib/dyld \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-fixup_chains -Wl,-dead_strip -Wl,-dead_strip_dylibs \
      knpu_client.o knpu_info.o -lIOKitCF -lCoreFoundation -lSystem -o knpu-info

    ${t}-strip -x knpu-info
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 knpu-info "$out/usr/bin/knpu-info"

    deps=$(${t}-otool -L "$out/usr/bin/knpu-info" | tail -n +2 | awk '{ print $1 }' | LC_ALL=C sort)
    for dep in $deps; do
      case "$dep" in
        /usr/lib/libSystem.B.dylib|\
        /usr/lib/libCoreFoundation.dylib|\
        /usr/lib/libIOKitCF.dylib)
          ;;
        *)
          echo "ERROR: unexpected dynamic library dependency in knpu-info: $dep" >&2
          ${t}-otool -L "$out/usr/bin/knpu-info" >&2
          exit 1
          ;;
      esac
    done
    if ! printf '%s\n' "$deps" | grep -Fxq "/usr/lib/libIOKitCF.dylib"; then
      echo "ERROR: knpu-info did not link libIOKitCF.dylib:" >&2
      ${t}-otool -L "$out/usr/bin/knpu-info" >&2
      exit 1
    fi
    if ! printf '%s\n' "$deps" | grep -Fxq "/usr/lib/libSystem.B.dylib"; then
      echo "ERROR: knpu-info did not link libSystem.B.dylib:" >&2
      ${t}-otool -L "$out/usr/bin/knpu-info" >&2
      exit 1
    fi
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Clean-room Apache-2.0 /usr/bin/knpu-info VirtioNPU inspection CLI";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
