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
, src
, appleSdk
}:

let
  cc = "${darwinCrossToolchain}/bin/${targetTriple}-clang";
in
stdenv.mkDerivation {
  pname = "kido-yozora";
  version = "0.1";

  inherit src;

  buildPhase = ''
    runHook preBuild

    export DARWIN_SDK_ROOT="${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

    mkdir -p cf-headers
    ln -s ${corefoundation}/include cf-headers/CoreFoundation

    CFLAGS="-x objective-c -fno-objc-arc -fblocks -fPIC -O2 -DNDEBUG -D__PUREDARWIN__=1 \
      -Wall -Wextra -Werror \
      -isysroot $DARWIN_SDK_ROOT \
      -Isrc/Frameworks/Yozora \
      -Isrc/Frameworks/Suisei \
      -isystem ${foundation}/usr/include \
      -isystem cf-headers \
      -I${libobjc}/usr/include \
      -I${libSystem}/usr/include \
      -isystem ${corefoundation}/include"

    ${cc} $CFLAGS -c src/Frameworks/Yozora/YozoraServer.m -o YozoraServer.o
    ${cc} $CFLAGS -c src/Frameworks/Yozora/YozoraClient.m -o YozoraClient.o

    ${cc} -isysroot "$DARWIN_SDK_ROOT" -dynamiclib \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${libobjc}/usr/lib -L${corefoundation}/usr/lib \
      -L${foundation}/usr/lib -L${suisei}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,1.0.0 \
      -Wl,-install_name,/System/Library/Frameworks/Yozora.framework/Versions/A/Yozora \
      -Wl,-fixup_chains \
      -lSuisei -lobjc -lFoundation -lCoreFoundation -lSystem \
      -o Yozora YozoraServer.o YozoraClient.o

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    fwdir=$out/System/Library/Frameworks/Yozora.framework
    mkdir -p "$fwdir/Versions/A/Resources" "$fwdir/Versions/A/Headers"
    cp Yozora "$fwdir/Versions/A/Yozora"
    cp src/Frameworks/Yozora/Info.plist "$fwdir/Versions/A/Resources/Info.plist"
    cp src/Frameworks/Yozora/yozora_proto.h src/Frameworks/Yozora/yozora_shm_surface.h \
      src/Frameworks/Yozora/YozoraServer.h src/Frameworks/Yozora/YozoraClient.h \
      "$fwdir/Versions/A/Headers/"
    ln -sf A "$fwdir/Versions/Current"
    ln -sf Versions/Current/Yozora "$fwdir/Yozora"
    ln -sf Versions/Current/Resources "$fwdir/Resources"
    ln -sf Versions/Current/Headers "$fwdir/Headers"

    mkdir -p "$out/usr/lib"
    ln -sf ../../System/Library/Frameworks/Yozora.framework/Versions/A/Yozora "$out/usr/lib/libYozora.dylib"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Clean-room Yozora.framework open window and compositor protocol";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
