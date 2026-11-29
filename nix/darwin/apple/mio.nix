# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
{ stdenv
, lib
, darwinCrossToolchain
, targetTriple ? "arm64-apple-darwin20.4"
, nativeLd
, libSystem
, libobjc
, corefoundation
, foundation
, suisei
, yozora
, src
, appleSdk
}:

let
  cc = "${darwinCrossToolchain}/bin/${targetTriple}-clang";
in
stdenv.mkDerivation {
  pname = "kido-mio";
  version = "0.1";

  inherit src;

  buildPhase = ''
    runHook preBuild

    export DARWIN_SDK_ROOT="${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

    mkdir -p cf-headers
    ln -s ${corefoundation}/include cf-headers/CoreFoundation

    CFLAGS="-x objective-c -fno-objc-arc -fblocks -O2 -DNDEBUG -D__PUREDARWIN__=1 \
      -Wall -Wextra -Werror \
      -isysroot $DARWIN_SDK_ROOT \
      -Isrc/Mio \
      -Isrc/Frameworks/Suisei \
      -Isrc/Frameworks/Yozora \
      -isystem ${foundation}/usr/include \
      -isystem cf-headers \
      -I${libobjc}/usr/include \
      -I${libSystem}/usr/include \
      -isystem ${corefoundation}/include"

    ${cc} $CFLAGS -c src/Mio/MioServer.m -o MioServer.o
    ${cc} $CFLAGS -c src/Mio/mio_main.m -o mio_main.o

    ${cc} -isysroot "$DARWIN_SDK_ROOT" \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${libobjc}/usr/lib -L${corefoundation}/usr/lib \
      -L${foundation}/usr/lib -L${suisei}/usr/lib -L${yozora}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-dylinker_install_name,/usr/lib/dyld \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-fixup_chains \
      MioServer.o mio_main.o \
      -lYozora -lSuisei -lobjc -lFoundation -lCoreFoundation -lSystem \
      -o mio-mcp

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 mio-mcp "$out/usr/bin/mio-mcp"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Mio OS-level MCP JSON-RPC 2.0 server over Yozora UDS";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
