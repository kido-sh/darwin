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
  pname = "kido-suisei";
  version = "0.1";

  inherit src;

  buildPhase = ''
    runHook preBuild

    export DARWIN_SDK_ROOT="${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

    mkdir -p cf-headers
    ln -s ${corefoundation}/include cf-headers/CoreFoundation

    ${cc} -x objective-c -fno-objc-arc -fblocks -fPIC -O2 -DNDEBUG -D__PUREDARWIN__=1 \
      -Wall -Wextra -Werror \
      -isysroot "$DARWIN_SDK_ROOT" \
      -Isrc/Frameworks/Suisei \
      -isystem ${foundation}/usr/include \
      -isystem cf-headers \
      -I${libobjc}/usr/include \
      -I${libSystem}/usr/include \
      -isystem ${corefoundation}/include \
      -c src/Frameworks/Suisei/SuiseiIR.m -o SuiseiIR.o

    ${cc} -isysroot "$DARWIN_SDK_ROOT" -dynamiclib \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${libobjc}/usr/lib -L${corefoundation}/usr/lib \
      -L${foundation}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,1.0.0 \
      -Wl,-install_name,/System/Library/Frameworks/Suisei.framework/Versions/A/Suisei \
      -Wl,-fixup_chains \
      -lobjc -lFoundation -lCoreFoundation -lSystem \
      -o Suisei SuiseiIR.o

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    fwdir=$out/System/Library/Frameworks/Suisei.framework
    mkdir -p "$fwdir/Versions/A/Resources" "$fwdir/Versions/A/Headers"
    cp Suisei "$fwdir/Versions/A/Suisei"
    cp src/Frameworks/Suisei/Info.plist "$fwdir/Versions/A/Resources/Info.plist"
    cp src/Frameworks/Suisei/suisei_ir.h "$fwdir/Versions/A/Headers/suisei_ir.h"
    ln -sf A "$fwdir/Versions/Current"
    ln -sf Versions/Current/Suisei "$fwdir/Suisei"
    ln -sf Versions/Current/Resources "$fwdir/Resources"
    ln -sf Versions/Current/Headers "$fwdir/Headers"

    mkdir -p "$out/usr/lib"
    ln -sf ../../System/Library/Frameworks/Suisei.framework/Versions/A/Suisei "$out/usr/lib/libSuisei.dylib"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Clean-room Suisei.framework unified Semantic UI IR and MCP YAML codec";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
