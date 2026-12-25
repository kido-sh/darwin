# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# kl package recipe for jq (MIT AND BSD-2-Clause): /usr/bin/jq with statically
# linked oniguruma regex support, linked strictly against KidoDarwin libSystem.
{ stdenv
, lib
, bash
, autoconf
, automake
, libtool
, bison
, flex
, darwinCrossToolchain
, nativeLd
, libSystem
, jq
, oniguruma
, appleSdk
, targetTriple ? "arm64-apple-darwin20.4"
, arch ? "arm64"
}:

let
  t = "${darwinCrossToolchain}/bin/${targetTriple}";
  sdk = "${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk";
  linkFlags = lib.concatStringsSep " " [
    "-isysroot" sdk
    "-fuse-ld=${nativeLd}/bin/ld"
    "-nostdlib"
    "-L${libSystem}/usr/lib"
    "-Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib"
    "-Wl,-dylinker_install_name,/usr/lib/dyld"
    "-Wl,-platform_version,macos,26.5,26.5"
    "-Wl,-fixup_chains"
    "-Wl,-dead_strip_dylibs"
    "-lSystem"
  ];
  klMeta = {
    name = "jq";
    version = jq.version;
    arch = arch;
    license = "MIT AND BSD-2-Clause";
    summary = "Lightweight command-line JSON processor";
    depends = [ ];
    paths = [
      "usr/bin/jq"
      "usr/share/doc/kl/jq/LICENSE"
    ];
  };
in
stdenv.mkDerivation {
  pname = "kido-kl-jq-${arch}";
  inherit (jq) version src;

  nativeBuildInputs = [ autoconf automake libtool bison flex ];

  configurePhase = ''
    runHook preConfigure
    export DARWIN_SDK_ROOT="${sdk}"
    export PATH="${darwinCrossToolchain}/bin:$PATH"

    mkdir -p "$TMPDIR/ccwrap" "$TMPDIR/onig-src" "$TMPDIR/onig-prefix"
    cat > "$TMPDIR/ccwrap/cc" <<'EOF'
#!${bash}/bin/bash
exec "${t}-clang" -arch ${arch} -fuse-ld="${nativeLd}/bin/ld" -Qunused-arguments "$@"
EOF
    chmod +x "$TMPDIR/ccwrap/cc"

    export CC="$TMPDIR/ccwrap/cc"
    export AR="${t}-ar"
    export RANLIB="${t}-ranlib"
    export NM="${t}-nm"
    export STRIP="${t}-strip"
    export CFLAGS="-isysroot ${sdk} -O2 -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 -fno-stack-protector -I${libSystem}/usr/include"
    export LDFLAGS="${linkFlags}"

    # Build static oniguruma (BSD-2-Clause) for jq regex builtins.
    if [ -d "${oniguruma.src}" ]; then
      cp -r "${oniguruma.src}"/* "$TMPDIR/onig-src/"
      chmod -R u+w "$TMPDIR/onig-src"
    else
      tar -xf "${oniguruma.src}" -C "$TMPDIR/onig-src" --strip-components=1
    fi
    (
      cd "$TMPDIR/onig-src"
      if [ ! -x ./configure ]; then
        autoreconf -fi
      fi
      ./configure \
        --host=${targetTriple} \
        --build=${stdenv.buildPlatform.config} \
        --prefix="$TMPDIR/onig-prefix" \
        --disable-shared \
        --enable-static \
        --disable-posix-api
      make -j"$NIX_BUILD_CORES"
      make install
    )

    if [ ! -x ./configure ]; then
      autoreconf -fi
    fi

    ./configure \
      --host=${targetTriple} \
      --build=${stdenv.buildPlatform.config} \
      --prefix=/usr \
      --disable-shared \
      --enable-static \
      --disable-docs \
      --disable-maintainer-mode \
      --with-oniguruma="$TMPDIR/onig-prefix"
    runHook postConfigure
  '';

  buildPhase = ''
    runHook preBuild
    make -j"$NIX_BUILD_CORES"
    "${t}-strip" -x jq
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 jq "$out/usr/bin/jq"

    mkdir -p "$out/usr/share/doc/kl/jq"
    {
      echo "=== jq ${jq.version} (MIT) ==="
      cat COPYING
      echo ""
      echo "=== oniguruma ${oniguruma.version} (BSD-2-Clause) ==="
      cat "$TMPDIR/onig-src/COPYING"
    } > "$out/usr/share/doc/kl/jq/LICENSE"
    chmod 644 "$out/usr/share/doc/kl/jq/LICENSE"

    "${bash}/bin/bash" ${./check-gates.sh} \
      --root "$out" \
      --pkg-name jq \
      --arch "${arch}" \
      --license "${klMeta.license}" \
      --base-dylibs ${./base-dylibs.txt} \
      --otool "${t}-otool" \
      --objdump "${t}-objdump"
    runHook postInstall
  '';

  dontFixup = true;

  passthru = {
    kl = klMeta;
  };

  meta = with lib; {
    description = "kl CLI package for jq (${arch})";
    license = [ licenses.mit licenses.bsd2 ];
    platforms = platforms.unix;
  };
}
