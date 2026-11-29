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
, src
, appleSdk
}:

let
  cc = "${darwinCrossToolchain}/bin/${targetTriple}-clang";
in
stdenv.mkDerivation {
  pname = "kido-coregraphics";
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
      -Isrc/Frameworks/CoreGraphics \
      -Isrc/Frameworks/CoreGraphics/Headers \
      -Isrc/Frameworks/Metal \
      -isystem ${../../kl/darwin-sdk} \
      -isystem ${foundation}/usr/include \
      -isystem cf-headers \
      -I${libobjc}/usr/include \
      -I${libSystem}/usr/include \
      -isystem ${corefoundation}/include"

    ${cc} $CFLAGS -c src/Frameworks/CoreGraphics/KidoCGCore.m -o KidoCGCore.o
    ${cc} $CFLAGS -c src/Frameworks/CoreGraphics/KidoCGContext.m -o KidoCGContext.o

    ${cc} -isysroot "$DARWIN_SDK_ROOT" -dynamiclib \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${libobjc}/usr/lib -L${corefoundation}/usr/lib \
      -L${foundation}/usr/lib -L${metal}/usr/lib -L${skylight}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-compatibility_version,64.0.0 \
      -Wl,-current_version,2050.1.6 \
      -Wl,-install_name,/System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics \
      -Wl,-reexport-lSkyLight \
      -Wl,-fixup_chains \
      -lMetal -lobjc -lFoundation -lCoreFoundation -lSystem \
      -o CoreGraphics KidoCGCore.o KidoCGContext.o

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    fwdir=$out/System/Library/Frameworks/CoreGraphics.framework
    mkdir -p "$fwdir/Versions/A/Resources" "$fwdir/Versions/A/Headers"
    cp CoreGraphics "$fwdir/Versions/A/CoreGraphics"
    cp src/Frameworks/CoreGraphics/Info.plist "$fwdir/Versions/A/Resources/Info.plist"
    cp src/Frameworks/CoreGraphics/Headers/*.h "$fwdir/Versions/A/Headers/"
    ln -sf A "$fwdir/Versions/Current"
    ln -sf Versions/Current/CoreGraphics "$fwdir/CoreGraphics"
    ln -sf Versions/Current/Resources "$fwdir/Resources"
    ln -sf Versions/Current/Headers "$fwdir/Headers"

    mkdir -p "$out/usr/lib" "$out/usr/include"
    ln -sf ../../System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics \
      "$out/usr/lib/libCoreGraphics.dylib"
    ln -sf ../../System/Library/Frameworks/CoreGraphics.framework/Versions/A/Headers \
      "$out/usr/include/CoreGraphics"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Clean-room CoreGraphics.framework (Apple ABI) with Metal texture bridge";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
