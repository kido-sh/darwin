# Copyright (c) 2026 The kido authors
# SPDX-License-Identifier: Apache-2.0
{ stdenv
, lib
, darwinCrossToolchain
, targetTriple ? "arm64-apple-darwin20.4"
, nativeLd
, libSystem
, libz
, zlibDev
, liblzma
, xzDev
, src
, appleSdk
}:

let
  cc = "${darwinCrossToolchain}/bin/${targetTriple}-clang";
in
stdenv.mkDerivation {
  pname = "kido-libcompression";
  version = "0.1";

  inherit src;

  buildPhase = ''
    runHook preBuild

    export DARWIN_SDK_ROOT="${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

    ${cc} -fPIC -Os -DNDEBUG -Wall -Wextra -Werror \
      -isysroot "$DARWIN_SDK_ROOT" \
      -Isrc/Libraries/libcompression \
      -isystem ${zlibDev}/include \
      -isystem ${xzDev}/include \
      -isystem ${libSystem}/usr/include \
      -c src/Libraries/libcompression/KidoCompression.c -o KidoCompression.o

    ${cc} -isysroot "$DARWIN_SDK_ROOT" -dynamiclib \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${libz}/usr/lib -L${liblzma}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,1.0.0 \
      -Wl,-install_name,/usr/lib/libcompression.dylib \
      -Wl,-fixup_chains \
      -lz -llzma -lSystem \
      -o libcompression.dylib KidoCompression.o

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 libcompression.dylib "$out/usr/lib/libcompression.dylib"
    install -Dm644 src/Libraries/libcompression/compression.h "$out/usr/include/compression.h"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Clean-room Darwin libcompression.dylib backed by zlib and liblzma";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
