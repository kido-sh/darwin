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
, metal
, quartzcore
, iosurface
, suisei
, yozora
, src
, appleSdk
}:

let
  cc = "${darwinCrossToolchain}/bin/${targetTriple}-clang";
in
stdenv.mkDerivation {
  pname = "kido-minato";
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
      -Isrc/Minato \
      -Isrc/Mio \
      -Isrc/Frameworks/Metal \
      -Isrc/Frameworks/IOSurface \
      -Isrc/Frameworks/Suisei \
      -Isrc/Frameworks/Yozora \
      -isystem ${../../kl/darwin-sdk} \
      -isystem ${foundation}/usr/include \
      -isystem cf-headers \
      -I${libobjc}/usr/include \
      -I${libSystem}/usr/include \
      -isystem ${corefoundation}/include"

    LDFLAGS="-isysroot $DARWIN_SDK_ROOT \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${libobjc}/usr/lib -L${corefoundation}/usr/lib \
      -L${foundation}/usr/lib -L${metal}/usr/lib -L${quartzcore}/usr/lib \
      -L${iosurface}/usr/lib -L${suisei}/usr/lib -L${yozora}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-dylinker_install_name,/usr/lib/dyld \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-fixup_chains"

    ${cc} $CFLAGS -c src/Minato/MinatoState.m -o MinatoState.o
    ${cc} $CFLAGS -c src/Minato/MinatoRenderer.m -o MinatoRenderer.o
    ${cc} $CFLAGS -c src/Minato/minato_main.m -o minato_main.o
    ${cc} $LDFLAGS MinatoState.o MinatoRenderer.o minato_main.o \
      -lYozora -lSuisei -lQuartzCore -lMetal -lobjc -lFoundation -lCoreFoundation -lSystem \
      -o minato

    ${cc} $CFLAGS -c src/Minato/clients/MinatoShaderClient.m -o MinatoShaderClient.o
    ${cc} $LDFLAGS MinatoShaderClient.o \
      -lYozora -lSuisei -lIOSurface -lQuartzCore -lMetal -lobjc -lFoundation -lCoreFoundation -lSystem \
      -o minato-client-shader

    ${cc} $CFLAGS -c src/Minato/clients/MinatoHudClient.m -o MinatoHudClient.o
    ${cc} $LDFLAGS MinatoHudClient.o \
      -lYozora -lSuisei -lIOSurface -lQuartzCore -lMetal -lobjc -lFoundation -lCoreFoundation -lSystem \
      -o minato-client-hud

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 minato "$out/usr/bin/minato"
    install -Dm755 minato-client-shader "$out/usr/bin/minato-client-shader"
    install -Dm755 minato-client-hud "$out/usr/bin/minato-client-hud"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Minato v0 native Metal multi-window desktop compositor and demo clients";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
