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
, skylight
, coregraphics
, harfbuzz
, src
, appleSdk
}:

let
  cc = "${darwinCrossToolchain}/bin/${targetTriple}-clang";
in
stdenv.mkDerivation {
  pname = "kido-coretext";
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
      -Isrc/Frameworks/CoreText \
      -Isrc/Frameworks/CoreText/Headers \
      -I${coregraphics}/usr/include \
      -I${harfbuzz.dev}/usr/include/harfbuzz \
      -isystem ${../../kl/darwin-sdk} \
      -isystem ${foundation}/usr/include \
      -isystem cf-headers \
      -I${libobjc}/usr/include \
      -I${libSystem}/usr/include \
      -isystem ${corefoundation}/include"

    ${cc} $CFLAGS -c src/Frameworks/CoreText/KidoCTFont.m -o KidoCTFont.o
    ${cc} $CFLAGS -c src/Frameworks/CoreText/KidoCTLine.m -o KidoCTLine.o
    ${cc} $CFLAGS -c src/Frameworks/CoreText/KidoCTMetalSlug.m -o KidoCTMetalSlug.o

    ${cc} -isysroot "$DARWIN_SDK_ROOT" -dynamiclib \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${libobjc}/usr/lib -L${corefoundation}/usr/lib \
      -L${foundation}/usr/lib -L${metal}/usr/lib -L${coregraphics}/usr/lib \
      -L${harfbuzz}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-dylib_file,/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight:${skylight}/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,910.0.0 \
      -Wl,-install_name,/System/Library/Frameworks/CoreText.framework/Versions/A/CoreText \
      -Wl,-fixup_chains \
      -lharfbuzz -lCoreGraphics -lMetal -lobjc -lFoundation -lCoreFoundation -lSystem \
      -o CoreText KidoCTFont.o KidoCTLine.o KidoCTMetalSlug.o

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    fwdir=$out/System/Library/Frameworks/CoreText.framework
    mkdir -p "$fwdir/Versions/A/Resources" "$fwdir/Versions/A/Headers"
    cp CoreText "$fwdir/Versions/A/CoreText"
    cp src/Frameworks/CoreText/Info.plist "$fwdir/Versions/A/Resources/Info.plist"
    cp src/Frameworks/CoreText/Headers/*.h "$fwdir/Versions/A/Headers/"
    ln -sf A "$fwdir/Versions/Current"
    ln -sf Versions/Current/CoreText "$fwdir/CoreText"
    ln -sf Versions/Current/Resources "$fwdir/Resources"
    ln -sf Versions/Current/Headers "$fwdir/Headers"

    mkdir -p "$out/usr/lib" "$out/usr/include"
    ln -sf ../../System/Library/Frameworks/CoreText.framework/Versions/A/CoreText \
      "$out/usr/lib/libCoreText.dylib"
    ln -sf ../../System/Library/Frameworks/CoreText.framework/Versions/A/Headers \
      "$out/usr/include/CoreText"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Clean-room CoreText.framework powered by HarfBuzz 15+ hb-shape, hb-gpu Slug Metal MSL, and hb-raster";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
