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
, src
, appleSdk
}:

let
  cc = "${darwinCrossToolchain}/bin/${targetTriple}-clang";
in
stdenv.mkDerivation {
  pname = "kido-gamecontroller";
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
      -Isrc/Frameworks/GameController \
      -Isrc/Frameworks/GameController/Headers \
      -isystem ${../../kl/darwin-sdk} \
      -isystem ${foundation}/usr/include \
      -isystem cf-headers \
      -I${libobjc}/usr/include \
      -I${libSystem}/usr/include \
      -isystem ${corefoundation}/include"

    ${cc} $CFLAGS -c src/Frameworks/GameController/KidoGameController.m -o KidoGameController.o

    ${cc} -isysroot "$DARWIN_SDK_ROOT" -dynamiclib \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${libobjc}/usr/lib -L${corefoundation}/usr/lib \
      -L${foundation}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,12.0.0 \
      -Wl,-install_name,/System/Library/Frameworks/GameController.framework/Versions/A/GameController \
      -Wl,-fixup_chains \
      -lobjc -lFoundation -lCoreFoundation -lSystem \
      -o GameController KidoGameController.o

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    fwdir=$out/System/Library/Frameworks/GameController.framework
    mkdir -p "$fwdir/Versions/A/Resources" "$fwdir/Versions/A/Headers"
    cp GameController "$fwdir/Versions/A/GameController"
    cp src/Frameworks/GameController/Info.plist "$fwdir/Versions/A/Resources/Info.plist"
    cp src/Frameworks/GameController/Headers/*.h "$fwdir/Versions/A/Headers/"
    ln -sf A "$fwdir/Versions/Current"
    ln -sf Versions/Current/GameController "$fwdir/GameController"
    ln -sf Versions/Current/Resources "$fwdir/Resources"
    ln -sf Versions/Current/Headers "$fwdir/Headers"

    # Mac Catalyst framework path symlink.
    mkdir -p "$out/System/iOSSupport/System/Library/Frameworks"
    ln -sf ../../../../../System/Library/Frameworks/GameController.framework \
      "$out/System/iOSSupport/System/Library/Frameworks/GameController.framework"

    mkdir -p "$out/usr/lib" "$out/usr/include"
    ln -sf ../../System/Library/Frameworks/GameController.framework/Versions/A/GameController \
      "$out/usr/lib/libGameController.dylib"
    ln -sf ../../System/Library/Frameworks/GameController.framework/Versions/A/Headers \
      "$out/usr/include/GameController"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Clean-room GameController.framework (GCKeyboard, GCKeyboardInput, GCKeyCode)";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
