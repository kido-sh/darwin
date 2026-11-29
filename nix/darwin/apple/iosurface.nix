# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
{ stdenv
, lib
, darwinCrossToolchain
, targetTriple ? "arm64-apple-darwin20.4"
, nativeLd
, libSystem
, corefoundation
, src
, appleSdk
}:

let
  cc = "${darwinCrossToolchain}/bin/${targetTriple}-clang";
in
stdenv.mkDerivation {
  pname = "kido-iosurface";
  version = "0.1";

  inherit src;

  buildPhase = ''
    runHook preBuild

    export DARWIN_SDK_ROOT="${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

    mkdir -p cf-headers
    ln -s ${corefoundation}/include cf-headers/CoreFoundation

    ${cc} -std=c11 -fPIC -O2 -DNDEBUG -D__PUREDARWIN__=1 \
      -Wall -Wextra -Werror \
      -isysroot "$DARWIN_SDK_ROOT" \
      -Isrc/Frameworks/IOSurface \
      -isystem cf-headers \
      -I${libSystem}/usr/include \
      -isystem ${corefoundation}/include \
      -c src/Frameworks/IOSurface/KidoIOSurface.c -o KidoIOSurface.o

    ${cc} -isysroot "$DARWIN_SDK_ROOT" -dynamiclib \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${corefoundation}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,1.0.0 \
      -Wl,-install_name,/System/Library/Frameworks/IOSurface.framework/Versions/A/IOSurface \
      -Wl,-fixup_chains \
      -lCoreFoundation -lSystem \
      -o IOSurface KidoIOSurface.o

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    fwdir=$out/System/Library/Frameworks/IOSurface.framework
    mkdir -p "$fwdir/Versions/A/Resources" "$fwdir/Versions/A/Headers"
    cp IOSurface "$fwdir/Versions/A/IOSurface"
    cp src/Frameworks/IOSurface/Info.plist "$fwdir/Versions/A/Resources/Info.plist"
    cp src/Frameworks/IOSurface/IOSurface.h "$fwdir/Versions/A/Headers/IOSurface.h"
    ln -sf A "$fwdir/Versions/Current"
    ln -sf Versions/Current/IOSurface "$fwdir/IOSurface"
    ln -sf Versions/Current/Resources "$fwdir/Resources"
    ln -sf Versions/Current/Headers "$fwdir/Headers"

    mkdir -p "$out/usr/lib"
    ln -sf ../../System/Library/Frameworks/IOSurface.framework/Versions/A/IOSurface "$out/usr/lib/libIOSurface.dylib"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Clean-room IOSurface.framework with 128-bit VirtioMetal capability tokens";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
