# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# HarfBuzz 15.2.0 (hb-shape + hb-gpu Slug Metal MSL + hb-raster), zero FreeType,
# zero GLib, zero ICU, zero C++ runtime dependency (-fno-exceptions -fno-rtti
# -fno-threadsafe-statics). Links solely against /usr/lib/libSystem.B.dylib.
{ stdenv
, lib
, fetchurl
, darwinCrossToolchain
, nativeLd
, libSystem
, targetTriple ? "arm64-apple-darwin20.4"
, arch ? "arm64"
, appleSdk
}:

let
  pin = lib.importJSON ./source.json;
  cxx = "${darwinCrossToolchain}/bin/${targetTriple}-clang++";
  cc = "${darwinCrossToolchain}/bin/${targetTriple}-clang";
  units = [
    "harfbuzz"
    "hb-gpu"
    "hb-gpu-draw"
    "hb-gpu-paint"
    "hb-raster-image"
    "hb-raster-draw"
    "hb-raster-paint"
  ];
in
stdenv.mkDerivation {
  pname = "kido-harfbuzz";
  inherit (pin) version;

  src = fetchurl {
    url = "https://github.com/harfbuzz/harfbuzz/releases/download/${pin.version}/harfbuzz-${pin.version}.tar.xz";
    inherit (pin) hash;
  };

  outputs = [ "out" "dev" ];
  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    SDK="${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
    CXXFLAGS="-arch ${arch} -isysroot $SDK -std=c++11 -O2 -fPIC \
      -fno-exceptions -fno-rtti -fno-threadsafe-statics \
      -DHAVE_PTHREAD=1 -DHAVE_STDBOOL_H=1 -DHAVE_UNISTD_H=1 \
      -DHAVE_SYS_MMAN_H=1 -DHAVE_MPROTECT=1 -DHAVE_MMAP=1 -DHAVE_ISATTY=1 \
      -Isrc"

    mkdir -p build
    for u in ${lib.concatStringsSep " " units}; do
      ${cxx} $CXXFLAGS -c "src/$u.cc" -o "build/$u.o"
    done

    ${cc} -arch ${arch} -isysroot "$SDK" -dynamiclib \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib \
      -L${libSystem}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-platform_version,macos,26.5,26.5 \
      -Wl,-compatibility_version,15.0.0 \
      -Wl,-current_version,${pin.version} \
      -Wl,-install_name,/usr/lib/libharfbuzz.0.dylib \
      -Wl,-fixup_chains \
      ${lib.concatMapStringsSep " " (u: "build/${u}.o") units} \
      -lSystem -o build/libharfbuzz.0.dylib
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/usr/lib" "$out/usr/share/doc/harfbuzz" "$dev/usr/include/harfbuzz" "$dev/usr/lib"
    cp build/libharfbuzz.0.dylib "$out/usr/lib/libharfbuzz.0.dylib"
    ln -sf libharfbuzz.0.dylib "$out/usr/lib/libharfbuzz.dylib"
    cp COPYING "$out/usr/share/doc/harfbuzz/COPYING"
    ln -sf "$out/usr/lib/libharfbuzz.0.dylib" "$dev/usr/lib/libharfbuzz.0.dylib"
    ln -sf libharfbuzz.0.dylib "$dev/usr/lib/libharfbuzz.dylib"
    cp src/hb.h src/hb-blob.h src/hb-buffer.h src/hb-common.h src/hb-deprecated.h \
       src/hb-draw.h src/hb-face.h src/hb-font.h src/hb-gpu.h src/hb-map.h \
       src/hb-ot.h src/hb-ot-color.h src/hb-ot-deprecated.h src/hb-ot-fetch.h src/hb-ot-font.h \
       src/hb-ot-layout.h src/hb-ot-math.h src/hb-ot-meta.h src/hb-ot-metrics.h \
       src/hb-ot-name.h src/hb-ot-shape.h src/hb-ot-var.h src/hb-paint.h \
       src/hb-raster.h src/hb-script-list.h src/hb-set.h src/hb-shape.h \
       src/hb-shape-plan.h src/hb-style.h src/hb-unicode.h src/hb-version.h \
       "$dev/usr/include/harfbuzz/"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "HarfBuzz 15.2.0 (hb-shape, hb-gpu Slug Metal MSL, hb-raster) with zero FreeType";
    license = licenses.mit;
    platforms = platforms.unix;
  };
}
