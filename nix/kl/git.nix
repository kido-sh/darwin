# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Optional standalone kl CLI package for Git (GPL-2.0-only): pure-C core
# (/usr/bin/git + /usr/libexec/git-core/*) linked strictly against KidoDarwin
# base libSystem, libcurl, libz, libiconv, libexpat, and LibreSSL libcrypto
# (no Perl/Tcl/Gettext). Never bundled in the base image; ships LICENSE +
# SOURCE-OFFER.txt and correspondingSource for https://kl.kido.sh/sources/.
{ stdenv
, lib
, runCommand
, bash
, darwinCrossToolchain
, nativeLd
, libSystem
, libz
, zlibDev
, libiconv
, expat
, libressl
, curl
, curlDev
, git
, appleSdk
, targetTriple ? "arm64-apple-darwin20.4"
, arch ? "arm64"
}:

let
  t = "${darwinCrossToolchain}/bin/${targetTriple}";
  sdk = "${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk";
  upstreamPatches = git.patches or [ ];
  sourceDirName = "git-${git.version}";
  sourceUrl = "https://kl.kido.sh/sources/${sourceDirName}/";
  linkFlags = lib.concatStringsSep " " [
    "-isysroot" sdk
    "-fuse-ld=${nativeLd}/bin/ld"
    "-nostdlib"
    "-L${libSystem}/usr/lib"
    "-L${libz}/usr/lib"
    "-L${libiconv}/usr/lib"
    "-L${expat}/usr/lib"
    "-L${libressl.dev}/lib"
    "-L${libressl}/usr/lib"
    "-L${curl}/usr/lib"
    "-Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib"
    "-Wl,-dylib_file,/usr/lib/libz.1.dylib:${libz}/usr/lib/libz.1.dylib"
    "-Wl,-dylib_file,/usr/lib/libiconv.2.dylib:${libiconv}/usr/lib/libiconv.2.dylib"
    "-Wl,-dylib_file,/usr/lib/libcharset.1.dylib:${libiconv}/usr/lib/libcharset.1.dylib"
    "-Wl,-dylib_file,/usr/lib/libexpat.1.dylib:${expat}/usr/lib/libexpat.1.dylib"
    "-Wl,-dylib_file,/usr/lib/libcrypto.46.dylib:${libressl}/usr/lib/libcrypto.46.dylib"
    "-Wl,-dylib_file,/usr/lib/libcurl.4.dylib:${curl}/usr/lib/libcurl.4.dylib"
    "-Wl,-dylinker_install_name,/usr/lib/dyld"
    "-Wl,-platform_version,macos,26.5,26.5"
    "-Wl,-fixup_chains"
    "-Wl,-dead_strip_dylibs"
    "-lSystem"
  ];
  correspondingSource = runCommand "kido-kl-source-${sourceDirName}" { } ''
    mkdir -p "$out/patches"
    if [ -d "${git.src}" ]; then
      tar -czf "$out/${sourceDirName}.tar.gz" -C "${git.src}" .
    else
      cp "${git.src}" "$out/$(basename "${git.src}")"
    fi
    ${lib.concatMapStringsSep "\n" (p: ''
      cp "${p}" "$out/patches/$(basename "${p}")"
    '') upstreamPatches}
    cp ${./git.nix} "$out/git.nix"
    (
      cd "$out"
      find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum > SHA256SUMS
    )
    chmod -R a+rX "$out"
  '';
  klMeta = {
    name = "git";
    version = git.version;
    arch = arch;
    license = "GPL-2.0-only";
    summary = "Distributed version control system (pure-C core CLI)";
    depends = [ ];
    copyleft = true;
    sourceDir = sourceDirName;
    paths = [
      "usr/bin/git"
      "usr/bin/git-receive-pack"
      "usr/bin/git-shell"
      "usr/bin/git-upload-archive"
      "usr/bin/git-upload-pack"
      "usr/bin/scalar"
      "usr/libexec/git-core"
      "usr/share/git-core"
      "usr/share/doc/kl/git/LICENSE"
      "usr/share/doc/kl/git/SOURCE-OFFER.txt"
    ];
  };
  makeFlagsCommon = [
    "prefix=/usr"
    "uname_S=Darwin"
    "uname_R=26.5.0"
    "uname_M=arm64"
    "SHELL_PATH=/bin/sh"
    "NO_PERL=YesPlease"
    "NO_TCLTK=YesPlease"
    "NO_GETTEXT=YesPlease"
    "NO_PYTHON=YesPlease"
    "NO_DARWIN_PORTS=YesPlease"
    "NO_FINK=YesPlease"
    "NO_APPLE_COMMON_CRYPTO=YesPlease"
    "NO_OSX_KEYCHAIN=YesPlease"
    "FSMONITOR_DAEMON_BACKEND="
    "FSMONITOR_OS_SETTINGS="
    "NO_LIBPCRE2=YesPlease"
    "NO_INSTALL_HARDLINKS=YesPlease"
    "CC_LD_DYNPATH="
    "CURL_CONFIG=no"
    "CURL_LIBCURL=-lcurl"
    "ZLIB_PATH=${zlibDev}"
    "ICONVDIR=${libiconv.dev}"
    "EXPATDIR=${expat.dev}"
    "OPENSSLDIR=${libressl.dev}"
    "NEEDS_LIBICONV=YesPlease"
    "OLD_ICONV="
    "HAVE_DEV_TTY=YesPlease"
    "HAVE_CLOCK_GETTIME=YesPlease"
    "HAVE_CLOCK_MONOTONIC=YesPlease"
    "HAVE_BSD_SYSCTL=YesPlease"
    "HAVE_GETDELIM=YesPlease"
    "FREAD_READS_DIRECTORIES=UnfortunatelyYes"
    "SNPRINTF_RETURNS_BOGUS="
    "INTERNAL_QSORT="
    "CSPRNG_METHOD=arc4random"
  ];
in
stdenv.mkDerivation {
  pname = "kido-kl-git-${arch}";
  inherit (git) version src;
  patches = upstreamPatches;

  configurePhase = ''
    runHook preConfigure
    export DARWIN_SDK_ROOT="${sdk}"
    export PATH="${darwinCrossToolchain}/bin:$PATH"

    mkdir -p "$TMPDIR/ccwrap"
    cat > "$TMPDIR/ccwrap/cc" <<'EOF'
#!${bash}/bin/bash
exec "${t}-clang" -arch ${arch} -fuse-ld="${nativeLd}/bin/ld" -Qunused-arguments "$@"
EOF
    chmod +x "$TMPDIR/ccwrap/cc"
    runHook postConfigure
  '';

  buildPhase = ''
    runHook preBuild
    export DARWIN_SDK_ROOT="${sdk}"
    export PATH="${darwinCrossToolchain}/bin:$PATH"
    CFLAGS_GIT="-isysroot ${sdk} -O2 -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 -fno-stack-protector -I${libSystem}/usr/include -I${zlibDev}/include -I${libiconv.dev}/include -I${expat.dev}/include -I${libressl.dev}/include -I${curl}/usr/include -I${curlDev}/include"

    make -j"$NIX_BUILD_CORES" \
      CC="$TMPDIR/ccwrap/cc" \
      AR="${t}-ar" \
      RANLIB="${t}-ranlib" \
      STRIP="${t}-strip" \
      CFLAGS="$CFLAGS_GIT" \
      LDFLAGS="${linkFlags}" \
      EXTLIBS="-lz -liconv -lcrypto -lSystem" \
      ${lib.concatStringsSep " " makeFlagsCommon} \
      all
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    export DARWIN_SDK_ROOT="${sdk}"
    export PATH="${darwinCrossToolchain}/bin:$PATH"
    CFLAGS_GIT="-isysroot ${sdk} -O2 -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 -fno-stack-protector -I${libSystem}/usr/include -I${zlibDev}/include -I${libiconv.dev}/include -I${expat.dev}/include -I${libressl.dev}/include -I${curl}/usr/include -I${curlDev}/include"

    make \
      DESTDIR="$out" \
      CC="$TMPDIR/ccwrap/cc" \
      AR="${t}-ar" \
      RANLIB="${t}-ranlib" \
      STRIP="${t}-strip" \
      CFLAGS="$CFLAGS_GIT" \
      LDFLAGS="${linkFlags}" \
      EXTLIBS="-lz -liconv -lcrypto -lSystem" \
      ${lib.concatStringsSep " " makeFlagsCommon} \
      install

    # Remove git-daemon / git-http-backend / server-only tools not needed on client CLI
    # and strip Mach-O binaries cleanly.
    while IFS= read -r -d "" f; do
      magic=$(od -An -tx1 -N4 "$f" 2>/dev/null | tr -d ' \n')
      if [ "$magic" = "cffaedfe" ]; then
        "${t}-strip" -x "$f"
      fi
    done < <(find "$out" -type f -print0)

    # Convert any absolute symlinks emitted by `make install` into relative symlinks
    # inside kl-managed directories (required by Gate 1 and kl manifest.rs).
    while IFS= read -r -d "" link; do
      tgt=$(readlink "$link")
      case "$tgt" in
        /*)
          rel_link="''${link#"$out"/}"
          rel_tgt="''${tgt#/}"
          depth=$(printf '%s' "$rel_link" | awk -F'/' '{ print NF - 1 }')
          prefix=""
          i=0
          while [ "$i" -lt "$depth" ]; do
            prefix="../$prefix"
            i=$((i + 1))
          done
          ln -sfn "''${prefix}''${rel_tgt}" "$link"
          ;;
      esac
    done < <(find "$out" -type l -print0)

    install -Dm644 COPYING "$out/usr/share/doc/kl/git/LICENSE"
    cat > "$out/usr/share/doc/kl/git/SOURCE-OFFER.txt" <<EOF
Package: git
Version: ${git.version}
License: GPL-2.0-only

The complete Corresponding Source for this binary (exact upstream source
archive, any applied patches, SHA256SUMS, and the Nix build recipe) is hosted
alongside the kl binary repository at no charge:

  ${sourceUrl}

Build recipe in repository: nix/kl/git.nix
EOF
    chmod 644 "$out/usr/share/doc/kl/git/SOURCE-OFFER.txt"

    "${bash}/bin/bash" ${./check-gates.sh} \
      --root "$out" \
      --pkg-name git \
      --arch "${arch}" \
      --license "${klMeta.license}" \
      --allow-copyleft \
      --base-dylibs ${./base-dylibs.txt} \
      --otool "${t}-otool" \
      --objdump "${t}-objdump"
    runHook postInstall
  '';

  dontFixup = true;

  passthru = {
    kl = klMeta;
    inherit correspondingSource;
  };

  meta = with lib; {
    description = "Optional standalone kl CLI package for Git (${arch})";
    license = licenses.gpl2Only;
    platforms = platforms.unix;
  };
}
