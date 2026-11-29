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
, skylight
, coregraphics
, coretext
, src
, appleSdk
}:

let
  cc = "${darwinCrossToolchain}/bin/${targetTriple}-clang";
in
stdenv.mkDerivation {
  pname = "kido-appkit";
  version = "0.1";

  inherit src;

  buildPhase = ''
    runHook preBuild

    export DARWIN_SDK_ROOT="${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

    mkdir -p cf-headers ak-headers
    ln -s ${corefoundation}/include cf-headers/CoreFoundation
    ln -s "$(pwd)/src/Frameworks/AppKit/Headers" ak-headers/AppKit

    CFLAGS="-x objective-c -fno-objc-arc -fblocks -fPIC -O2 -DNDEBUG -D__PUREDARWIN__=1 \
      -Wall -Wextra -Werror \
      -isysroot $DARWIN_SDK_ROOT \
      -Isrc/Frameworks/AppKit \
      -Isrc/Frameworks/AppKit/Headers \
      -Iak-headers \
      -I${coregraphics}/usr/include \
      -I${coretext}/usr/include \
      -Isrc/Frameworks/SkyLight \
      -Isrc/Frameworks/Yozora \
      -Isrc/Frameworks/Suisei \
      -Isrc/Frameworks/IOSurface \
      -Isrc/Frameworks/Metal \
      -isystem ${../../kl/darwin-sdk} \
      -isystem ${foundation}/usr/include \
      -isystem cf-headers \
      -I${libobjc}/usr/include \
      -I${libSystem}/usr/include \
      -isystem ${corefoundation}/include"

    for f in KidoAKBase KidoAKCatalystCompat KidoAKDrawing KidoAKNib KidoAKControllers KidoAKMetalHost KidoAKView KidoAKControls KidoAKStatusBar KidoAKWindow KidoAKApplication; do
      ${cc} $CFLAGS -c "src/Frameworks/AppKit/$f.m" -o "$f.o"
    done

    ${cc} -isysroot "$DARWIN_SDK_ROOT" -dynamiclib \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${libobjc}/usr/lib -L${corefoundation}/usr/lib \
      -L${foundation}/usr/lib -L${metal}/usr/lib -L${quartzcore}/usr/lib \
      -L${iosurface}/usr/lib -L${suisei}/usr/lib -L${yozora}/usr/lib \
      -L${skylight}/usr/lib -L${coregraphics}/usr/lib -L${coretext}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-dylib_file,/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight:${skylight}/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-compatibility_version,45.0.0 \
      -Wl,-current_version,2775.0.0 \
      -Wl,-install_name,/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit \
      -Wl,-fixup_chains \
      -lCoreText -lCoreGraphics -lSkyLight -lYozora -lSuisei -lIOSurface \
      -lQuartzCore -lMetal -lobjc -lFoundation -lCoreFoundation -lSystem \
      -o AppKit KidoAKBase.o KidoAKCatalystCompat.o KidoAKDrawing.o KidoAKNib.o KidoAKControllers.o KidoAKMetalHost.o KidoAKView.o KidoAKControls.o KidoAKStatusBar.o KidoAKWindow.o KidoAKApplication.o

    # Build unmodified standard macOS AppKit + CoreText + CoreGraphics + Metal demo app.
    ${cc} -x objective-c -fno-objc-arc -fblocks -O2 -DNDEBUG -Wall -Wextra -Werror \
      -isysroot "$DARWIN_SDK_ROOT" \
      -Isrc/Frameworks/AppKit/Headers \
      -Iak-headers \
      -I${coregraphics}/usr/include \
      -I${coretext}/usr/include \
      -isystem ${../../kl/darwin-sdk} \
      -isystem ${foundation}/usr/include \
      -isystem cf-headers \
      -I${libobjc}/usr/include \
      -I${libSystem}/usr/include \
      -isystem ${corefoundation}/include \
      -c src/Frameworks/AppKit/demos/KidoAppKitDemo.m -o KidoAppKitDemo.o

    ${cc} -isysroot "$DARWIN_SDK_ROOT" \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L. -L${libSystem}/usr/lib -L${libobjc}/usr/lib -L${corefoundation}/usr/lib \
      -L${foundation}/usr/lib -L${metal}/usr/lib -L${quartzcore}/usr/lib \
      -L${coregraphics}/usr/lib -L${coretext}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-dylib_file,/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight:${skylight}/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight \
      -Wl,-dylinker_install_name,/usr/lib/dyld \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-fixup_chains \
      KidoAppKitDemo.o ./AppKit \
      -lCoreText -lCoreGraphics -lQuartzCore -lMetal -lobjc -lFoundation -lCoreFoundation -lSystem \
      -o kido-appkit-demo

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    fwdir=$out/System/Library/Frameworks/AppKit.framework
    mkdir -p "$fwdir/Versions/C/Resources" "$fwdir/Versions/C/Headers"
    cp AppKit "$fwdir/Versions/C/AppKit"
    cp src/Frameworks/AppKit/Info.plist "$fwdir/Versions/C/Resources/Info.plist"
    cp src/Frameworks/AppKit/Headers/*.h "$fwdir/Versions/C/Headers/"
    ln -sf C "$fwdir/Versions/Current"
    ln -sf Versions/Current/AppKit "$fwdir/AppKit"
    ln -sf Versions/Current/Resources "$fwdir/Resources"
    ln -sf Versions/Current/Headers "$fwdir/Headers"

    mkdir -p "$out/usr/lib" "$out/usr/include" "$out/usr/bin"
    ln -sf ../../System/Library/Frameworks/AppKit.framework/Versions/C/AppKit \
      "$out/usr/lib/libAppKit.dylib"
    ln -sf ../../System/Library/Frameworks/AppKit.framework/Versions/C/Headers \
      "$out/usr/include/AppKit"
    install -Dm755 kido-appkit-demo "$out/usr/bin/kido-appkit-demo"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Clean-room AppKit.framework over SkyLight/Yozora, CoreText Slug Metal, and auto-Suisei IR";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
