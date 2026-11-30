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
  pname = "kido-servicemanagement";
  version = "0.1";

  inherit src;
  dontFixup = true;

  buildPhase = ''
    runHook preBuild

    export DARWIN_SDK_ROOT="${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

    mkdir -p cf-headers
    ln -s ${corefoundation}/include cf-headers/CoreFoundation

    CFLAGS="-x objective-c -fno-objc-arc -fblocks -fPIC -Os -DNDEBUG -D__PUREDARWIN__=1 \
      -Wall -Wextra -Werror -Wno-unused-parameter \
      -isysroot $DARWIN_SDK_ROOT \
      -Isrc/Frameworks/ServiceManagement \
      -Isrc/Frameworks/ServiceManagement/Headers \
      -isystem ${foundation}/usr/include \
      -isystem cf-headers \
      -isystem ${libobjc}/usr/include \
      -isystem ${libSystem}/usr/include \
      -isystem ${corefoundation}/include"

    ${cc} $CFLAGS -c src/Frameworks/ServiceManagement/KidoServiceManagement.m -o KidoServiceManagement.o

    ${cc} -isysroot "$DARWIN_SDK_ROOT" -dynamiclib \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${libobjc}/usr/lib -L${corefoundation}/usr/lib \
      -L${foundation}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,26.5.0 \
      -Wl,-install_name,/System/Library/Frameworks/ServiceManagement.framework/Versions/A/ServiceManagement \
      -Wl,-fixup_chains \
      -lobjc -lFoundation -lCoreFoundation -lSystem \
      -o ServiceManagement KidoServiceManagement.o

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    fwdir=$out/System/Library/Frameworks/ServiceManagement.framework
    mkdir -p "$fwdir/Versions/A/Resources" "$fwdir/Versions/A/Headers" \
      "$out/System/iOSSupport/System/Library/Frameworks" \
      "$out/usr/lib" "$out/usr/include"
    cp ServiceManagement "$fwdir/Versions/A/ServiceManagement"
    cp src/Frameworks/ServiceManagement/Info.plist "$fwdir/Versions/A/Resources/Info.plist"
    cp src/Frameworks/ServiceManagement/Headers/*.h "$fwdir/Versions/A/Headers/"
    ln -sf A "$fwdir/Versions/Current"
    ln -sf Versions/Current/ServiceManagement "$fwdir/ServiceManagement"
    ln -sf Versions/Current/Resources "$fwdir/Resources"
    ln -sf Versions/Current/Headers "$fwdir/Headers"

    ln -sf ../../../../../System/Library/Frameworks/ServiceManagement.framework \
      "$out/System/iOSSupport/System/Library/Frameworks/ServiceManagement.framework"

    ln -sf ../../System/Library/Frameworks/ServiceManagement.framework/Versions/A/ServiceManagement \
      "$out/usr/lib/libServiceManagement.dylib"
    ln -sf ../../System/Library/Frameworks/ServiceManagement.framework/Versions/A/Headers \
      "$out/usr/include/ServiceManagement"
    runHook postInstall
  '';

  meta = with lib; {
    description = "Clean-room ServiceManagement.framework (SMAppService API)";
    platforms = platforms.unix;
    license = licenses.asl20;
  };
}
