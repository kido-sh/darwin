# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Cross-builds Apple objc4's standalone block-IMP trampoline image as
# /usr/lib/libobjc-trampolines.dylib. libobjc.A.dylib dlopens this image on
# demand inside imp_implementationWithBlock() and vm_remaps its __TEXT segment
# (Mach-O header on page 0 at +0x0000, arm64 trampoline table on page 1 at
# +0x4000..+0x7fff, trailing const guard on page 2 at +0x8000).
{ stdenv
, lib
, darwinCrossToolchain
, targetTriple ? "arm64-apple-darwin20.4"
, arch ? "arm64"
, nativeLd
, libSystem
, src
, appleSdk
}:

let
  cc = "${darwinCrossToolchain}/bin/${targetTriple}-clang -arch ${arch}"
    + lib.optionalString (arch == "arm64e") " -D__PTRAUTH_INTRINSICS__=1";
in
stdenv.mkDerivation {
  pname = "kido-libobjc-trampolines";
  version = "1";

  inherit src;

  buildPhase = ''
    runHook preBuild

    export DARWIN_SDK_ROOT="${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
    O=src/Libraries/objc4

    # Compile arm64 block trampolines (.align PAGE_MAX_SHIFT places
    # __objc_blockTrampolineImpl at __TEXT + 0x4000).
    ${cc} -isysroot "$DARWIN_SDK_ROOT" \
      -I"$O/runtime" -I"${libSystem}/usr/include" \
      -c "$O/runtime/objc-blocktramps-arm64.s" -o objc-blocktramps-arm64.o

    # Trailing __TEXT,__const guard page so __objc_blockTrampolineLast + 8
    # lies strictly inside __TEXT (matching Apple's libobjc-trampolines.dylib
    # 0xc000 __TEXT layout).
    cat > pad.s <<'EOF'
    .section __TEXT,__const
    .p2align 3
    .space 64, 0
    EOF
    ${cc} -isysroot "$DARWIN_SDK_ROOT" -c pad.s -o pad.o

    ${cc} -isysroot "$DARWIN_SDK_ROOT" -dynamiclib \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-install_name,/usr/lib/libobjc-trampolines.dylib \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,228.0.0 \
      -Wl,-segalign,0x4000 \
      -Wl,-fixup_chains \
      -o libobjc-trampolines.dylib objc-blocktramps-arm64.o pad.o

    "${darwinCrossToolchain}/bin/${targetTriple}-nm" -gU libobjc-trampolines.dylib > syms.txt
    grep -q '0000000000004000 T __objc_blockTrampolineImpl' syms.txt || {
      echo "ERROR: __objc_blockTrampolineImpl not at +0x4000:" >&2
      cat syms.txt >&2
      exit 1
    }
    grep -q 'T __objc_blockTrampolineStart' syms.txt || {
      echo "ERROR: missing __objc_blockTrampolineStart" >&2
      exit 1
    }

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/usr/lib"
    cp libobjc-trampolines.dylib "$out/usr/lib/libobjc-trampolines.dylib"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Apple objc4 block-IMP trampoline image (/usr/lib/libobjc-trampolines.dylib)";
    license = licenses.apsl20;
    platforms = platforms.unix;
  };
}
