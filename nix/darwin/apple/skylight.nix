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
  pname = "kido-skylight";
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
      -Isrc/Frameworks/SkyLight \
      -Isrc/Frameworks/Yozora \
      -Isrc/Frameworks/Suisei \
      -Isrc/Frameworks/IOSurface \
      -isystem ${foundation}/usr/include \
      -isystem cf-headers \
      -I${libobjc}/usr/include \
      -I${libSystem}/usr/include \
      -isystem ${corefoundation}/include"

    ${cc} $CFLAGS -c src/Frameworks/SkyLight/KidoSkyLight.m -o KidoSkyLight.o

    ${cc} -isysroot "$DARWIN_SDK_ROOT" -dynamiclib \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${libobjc}/usr/lib -L${corefoundation}/usr/lib \
      -L${foundation}/usr/lib -L${iosurface}/usr/lib -L${suisei}/usr/lib -L${yozora}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-compatibility_version,64.0.0 \
      -Wl,-current_version,600.0.0 \
      -Wl,-install_name,/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight \
      -Wl,-fixup_chains \
      -lYozora -lSuisei -lIOSurface -lobjc -lFoundation -lCoreFoundation -lSystem \
      -o SkyLight KidoSkyLight.o

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    fwdir=$out/System/Library/PrivateFrameworks/SkyLight.framework
    mkdir -p "$fwdir/Versions/A/Resources" "$fwdir/Versions/A/Headers"
    cp SkyLight "$fwdir/Versions/A/SkyLight"
    cp src/Frameworks/SkyLight/Info.plist "$fwdir/Versions/A/Resources/Info.plist"
    cp src/Frameworks/SkyLight/Headers/*.h "$fwdir/Versions/A/Headers/"
    ln -sf A "$fwdir/Versions/Current"
    ln -sf Versions/Current/SkyLight "$fwdir/SkyLight"
    ln -sf Versions/Current/Resources "$fwdir/Resources"
    ln -sf Versions/Current/Headers "$fwdir/Headers"

    mkdir -p "$out/usr/lib"
    ln -sf ../../System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight \
      "$out/usr/lib/libSkyLight.dylib"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Clean-room SkyLight.framework compatibility bridge onto Yozora and IOSurface";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
