# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Clean-room Mac Catalyst UIKit.framework:
#   /System/iOSSupport/System/Library/Frameworks/UIKit.framework/Versions/A/UIKit
#
# Wired onto QuartzCore (CALayer, CAIOSurfaceLayer, CADisplayLink) and
# dynamically discovering Yozora, Suisei, IOSurface, and CoreGraphics when
# present in the desktop image while degrading cleanly in headless images.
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
, src
, appleSdk
}:

let
  t = "${darwinCrossToolchain}/bin/${targetTriple}";
  cc = "${t}-clang";
in
stdenv.mkDerivation {
  pname = "kido-uikit";
  version = "0.1";

  inherit src;

  buildPhase = ''
    runHook preBuild

    export DARWIN_SDK_ROOT="${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

    mkdir -p cf-headers ui-headers cg-headers
    ln -s ${corefoundation}/include cf-headers/CoreFoundation
    ln -s "$(pwd)/src/Frameworks/UIKit/Headers" ui-headers/UIKit
    ln -s "$(pwd)/src/Frameworks/CoreGraphics/Headers" cg-headers/CoreGraphics

    CFLAGS="-x objective-c -fno-objc-arc -fblocks -fPIC -O2 -DNDEBUG -D__PUREDARWIN__=1 \
      -Wall -Wextra -Werror \
      -isysroot $DARWIN_SDK_ROOT \
      -Isrc/Frameworks/UIKit \
      -Isrc/Frameworks/UIKit/Headers \
      -Iui-headers \
      -Icg-headers \
      -Isrc/Frameworks/QuartzCore \
      -Isrc/Frameworks/Metal \
      -Isrc/Frameworks/CoreGraphics/Headers \
      -Isrc/Frameworks/Yozora \
      -Isrc/Frameworks/Suisei \
      -Isrc/Frameworks/IOSurface \
      -isystem ${foundation}/usr/include \
      -isystem cf-headers \
      -I${libobjc}/usr/include \
      -I${libSystem}/usr/include \
      -isystem ${corefoundation}/include"

    for f in KidoUIBase KidoUIResponderView KidoUITextMenu KidoUIWindowApp; do
      ${cc} $CFLAGS -c "src/Frameworks/UIKit/$f.m" -o "$f.o"
    done

    ${cc} -isysroot "$DARWIN_SDK_ROOT" -dynamiclib \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib -L${libobjc}/usr/lib -L${corefoundation}/usr/lib \
      -L${foundation}/usr/lib -L${metal}/usr/lib -L${quartzcore}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,7606.1.101 \
      -Wl,-install_name,/System/iOSSupport/System/Library/Frameworks/UIKit.framework/Versions/A/UIKit \
      -Wl,-fixup_chains \
      -lQuartzCore -lMetal -lobjc -lFoundation -lCoreFoundation -lSystem \
      -o UIKit KidoUIBase.o KidoUIResponderView.o KidoUITextMenu.o KidoUIWindowApp.o

    # Verify core Catalyst UIKit ABI exports and zero /nix/store/ leaks.
    "${t}-nm" -gUj UIKit > uikit.syms
    for sym in \
      _UIApplicationMain \
      _NSStringFromCGPoint \
      _NSStringFromCGRect \
      _UIGraphicsGetCurrentContext \
      _UIEdgeInsetsZero \
      _UIFontTextStyleBody \
      _UIKeyInputEscape \
      _UIMenuFile \
      _OBJC_CLASS_\$_UIApplication \
      _OBJC_CLASS_\$_UIWindow \
      _OBJC_CLASS_\$_UIWindowScene \
      _OBJC_CLASS_\$_UIView \
      _OBJC_CLASS_\$_UIViewController \
      _OBJC_CLASS_\$_UIResponder \
      _OBJC_CLASS_\$_UIColor \
      _OBJC_CLASS_\$_UIBezierPath \
      _OBJC_CLASS_\$_UIImage \
      _OBJC_CLASS_\$_UIPasteboard \
      _OBJC_CLASS_\$_UIMenu \
      _OBJC_CLASS_\$_UIAction \
      _OBJC_CLASS_\$_UICommand \
      _OBJC_CLASS_\$_UIKeyCommand \
      _OBJC_CLASS_\$_UIPointerInteraction \
      _OBJC_CLASS_\$_UIPointerStyle \
      _OBJC_CLASS_\$_UIPointerShape \
      _OBJC_CLASS_\$_UIFocusSystem \
      _OBJC_CLASS_\$_UIEditMenuConfiguration \
      _OBJC_CLASS_\$_UITextLoupeSession; do
      grep -Fxq "$sym" uikit.syms || {
        echo "ERROR: UIKit.framework missing expected symbol $sym" >&2
        exit 1
      }
    done
    if LC_ALL=C grep -qF '/nix/store/' UIKit; then
      echo "ERROR: /nix/store/ path leaked into UIKit.framework" >&2
      exit 1
    fi

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    fwdir="$out/System/iOSSupport/System/Library/Frameworks/UIKit.framework"
    mkdir -p "$fwdir/Versions/A/Resources" "$fwdir/Versions/A/Headers"
    install -Dm755 UIKit "$fwdir/Versions/A/UIKit"
    install -Dm644 src/Frameworks/UIKit/Info.plist "$fwdir/Versions/A/Resources/Info.plist"
    install -Dm644 src/Frameworks/UIKit/Headers/UIKit.h "$fwdir/Versions/A/Headers/UIKit.h"
    ln -sf A "$fwdir/Versions/Current"
    ln -sf Versions/Current/UIKit "$fwdir/UIKit"
    ln -sf Versions/Current/Resources "$fwdir/Resources"
    ln -sf Versions/Current/Headers "$fwdir/Headers"

    mkdir -p "$out/usr/lib" "$out/usr/include"
    ln -sf ../../System/iOSSupport/System/Library/Frameworks/UIKit.framework/Versions/A/UIKit \
      "$out/usr/lib/libUIKit.dylib"
    ln -sf ../../System/iOSSupport/System/Library/Frameworks/UIKit.framework/Versions/A/Headers \
      "$out/usr/include/UIKit"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Clean-room Mac Catalyst UIKit.framework over QuartzCore, Yozora, and Suisei";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
