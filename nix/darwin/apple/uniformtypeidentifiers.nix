# Copyright (c) 2026 The kido authors
# SPDX-License-Identifier: Apache-2.0
{ stdenv
, lib
, darwinCrossToolchain
, targetTriple ? "arm64-apple-darwin20.4"
, nativeLd
, libSystem
, libobjc
, corefoundation
, foundation
, src
, appleSdk
}:

let
  cc = "${darwinCrossToolchain}/bin/${targetTriple}-clang";
in
stdenv.mkDerivation {
  pname = "kido-uniformtypeidentifiers";
  version = "0.1";

  inherit src;

  buildPhase = ''
    runHook preBuild

    export DARWIN_SDK_ROOT="${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

    mkdir -p cf-headers
    ln -s ${corefoundation}/include cf-headers/CoreFoundation

    CFLAGS="-x objective-c -fno-objc-arc -fblocks -fPIC -Os -DNDEBUG -D__PUREDARWIN__=1 \
      -Wall -Wextra -Werror -Wno-unused-parameter \
      -isysroot $DARWIN_SDK_ROOT \
      -Isrc/Frameworks/UniformTypeIdentifiers \
      -isystem ${foundation}/usr/include \
      -isystem cf-headers \
      -isystem ${libobjc}/usr/include \
      -isystem ${libSystem}/usr/include \
      -isystem ${corefoundation}/include"

    ${cc} $CFLAGS -c src/Frameworks/UniformTypeIdentifiers/KidoUTType.m -o KidoUTType.o

    ${cc} -isysroot "$DARWIN_SDK_ROOT" -dynamiclib \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${libobjc}/usr/lib -L${corefoundation}/usr/lib \
      -L${foundation}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,877.5.1 \
      -Wl,-install_name,/System/Library/Frameworks/UniformTypeIdentifiers.framework/Versions/A/UniformTypeIdentifiers \
      -Wl,-fixup_chains \
      -lobjc -lFoundation -lCoreFoundation -lSystem \
      -o UniformTypeIdentifiers KidoUTType.o

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    fwdir=$out/System/Library/Frameworks/UniformTypeIdentifiers.framework
    mkdir -p "$fwdir/Versions/A/Resources"
    cp UniformTypeIdentifiers "$fwdir/Versions/A/UniformTypeIdentifiers"
    cp src/Frameworks/UniformTypeIdentifiers/Info.plist "$fwdir/Versions/A/Resources/Info.plist"
    ln -sf A "$fwdir/Versions/Current"
    ln -sf Versions/Current/UniformTypeIdentifiers "$fwdir/UniformTypeIdentifiers"
    ln -sf Versions/Current/Resources "$fwdir/Resources"

    mkdir -p "$out/usr/lib"
    ln -sf ../../System/Library/Frameworks/UniformTypeIdentifiers.framework/Versions/A/UniformTypeIdentifiers \
      "$out/usr/lib/libUniformTypeIdentifiers.dylib"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Clean-room UniformTypeIdentifiers.framework (UTType ObjC ABI)";
    platforms = platforms.unix;
  };
}
