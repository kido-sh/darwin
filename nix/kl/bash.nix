# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Optional standalone kl CLI package for GNU Bash (GPL-3.0-or-later):
# /bin/bash and /usr/bin/bash -> ../../bin/bash. Never bundled in the base
# image; ships LICENSE + SOURCE-OFFER.txt and a correspondingSource derivation
# for same-origin hosting under https://kl.kido.sh/sources/bash-<version>/.
{ stdenv
, lib
, runCommand
, bash
, darwinCrossToolchain
, nativeLd
, libSystem
, libiconv
, ncursesDylib
, appleSdk
, targetTriple ? "arm64-apple-darwin20.4"
, arch ? "arm64"
}:

let
  t = "${darwinCrossToolchain}/bin/${targetTriple}";
  sdk = "${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk";
  upstreamPatches = bash.patches or [ ];
  sourceDirName = "bash-${bash.version}";
  sourceUrl = "https://kl.kido.sh/sources/${sourceDirName}/";
  linkFlags = lib.concatStringsSep " " [
    "-isysroot" sdk
    "-fuse-ld=${nativeLd}/bin/ld"
    "-nostdlib"
    "-L${libSystem}/usr/lib"
    "-L${libiconv}/usr/lib"
    "-L${ncursesDylib}/usr/lib"
    "-Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib"
    "-Wl,-dylib_file,/usr/lib/libiconv.2.dylib:${libiconv}/usr/lib/libiconv.2.dylib"
    "-Wl,-dylib_file,/usr/lib/libcharset.1.dylib:${libiconv}/usr/lib/libcharset.1.dylib"
    "-Wl,-dylib_file,/usr/lib/libncurses.5.4.dylib:${ncursesDylib}/usr/lib/libncurses.5.4.dylib"
    "-Wl,-dylinker_install_name,/usr/lib/dyld"
    "-Wl,-platform_version,macos,26.5,26.5"
    "-Wl,-fixup_chains"
    "-Wl,-dead_strip_dylibs"
    "-lSystem"
  ];
  correspondingSource = runCommand "kido-kl-source-${sourceDirName}" { } ''
    mkdir -p "$out/patches"
    if [ -d "${bash.src}" ]; then
      tar -czf "$out/${sourceDirName}.tar.gz" -C "${bash.src}" .
    else
      cp "${bash.src}" "$out/$(basename "${bash.src}")"
    fi
    ${lib.concatMapStringsSep "\n" (p: ''
      cp "${p}" "$out/patches/$(basename "${p}")"
    '') upstreamPatches}
    cp ${./bash.nix} "$out/bash.nix"
    (
      cd "$out"
      find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum > SHA256SUMS
    )
    chmod -R a+rX "$out"
  '';
  klMeta = {
    name = "bash";
    version = bash.version;
    arch = arch;
    license = "GPL-3.0-or-later";
    summary = "GNU Bourne-Again SHell (optional standalone CLI)";
    depends = [ ];
    copyleft = true;
    sourceDir = sourceDirName;
    paths = [
      "bin/bash"
      "usr/bin/bash"
      "usr/share/doc/kl/bash/LICENSE"
      "usr/share/doc/kl/bash/SOURCE-OFFER.txt"
    ];
  };
in
stdenv.mkDerivation {
  pname = "kido-kl-bash-${arch}";
  inherit (bash) version src;
  patches = upstreamPatches;
  patchFlags = bash.patchFlags or [ "-p0" ];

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

    export CC="$TMPDIR/ccwrap/cc"
    export CC_FOR_BUILD="${stdenv.cc}/bin/cc -std=gnu17"
    export AR="${t}-ar"
    export RANLIB="${t}-ranlib"
    export NM="${t}-nm"
    export STRIP="${t}-strip"
    export CFLAGS="-isysroot ${sdk} -std=gnu17 -O2 -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 -fno-stack-protector -I${libSystem}/usr/include -I${libiconv.dev}/include -I${ncursesDylib}/usr/include/ncursesw -I${ncursesDylib}/usr/include"
    export CPPFLAGS="$CFLAGS"
    export LDFLAGS="${linkFlags}"
    export LIBS="-lncurses.5.4 -liconv -lSystem"

    # Cross-compilation runtime probe answers for Darwin 26.5.
    export bash_cv_getcwd_malloc=yes
    export bash_cv_job_control_missing=present
    export bash_cv_sys_named_pipes=present
    export bash_cv_func_sigsetjmp=present
    export bash_cv_must_reinstall_sighandlers=no
    export bash_cv_func_strcoll_broken=no
    export bash_cv_func_ctype_nonascii=yes
    export bash_cv_dup2_broken=no
    export bash_cv_pgrp_pipe=no
    export bash_cv_sys_reopen_in_place=yes
    export bash_cv_ulimit_maxfds=yes
    export bash_cv_under_sys_siglist=yes
    export bash_cv_sys_siglist=yes
    export bash_cv_opendir_not_robust=no
    export bash_cv_getenv_redef=yes
    export bash_cv_printf_a_format=yes
    export bash_cv_wexitstatus_offset=8
    export bash_cv_wcwidth_broken=no
    export ac_cv_func_mmap_fixed_mapped=yes
    export ac_cv_func_strcoll_works=yes
    export ac_cv_func_working_mktime=yes
    export ac_cv_func_getresuid=no
    export ac_cv_func_getresgid=no
    export ac_cv_func_setresuid=no
    export ac_cv_func_setresgid=no
    export ac_cv_rl_version=8.2

    ./configure \
      --host=${targetTriple} \
      --build=${stdenv.buildPlatform.config} \
      --prefix=/usr \
      --bindir=/bin \
      --without-bash-malloc \
      --disable-nls \
      --enable-readline \
      --with-curses
    runHook postConfigure
  '';

  buildPhase = ''
    runHook preBuild
    make -j"$NIX_BUILD_CORES" bash
    "${t}-strip" -x bash
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 bash "$out/bin/bash"
    mkdir -p "$out/usr/bin"
    ln -s "../../bin/bash" "$out/usr/bin/bash"

    install -Dm644 COPYING "$out/usr/share/doc/kl/bash/LICENSE"
    cat > "$out/usr/share/doc/kl/bash/SOURCE-OFFER.txt" <<EOF
Package: bash
Version: ${bash.version}
License: GPL-3.0-or-later

The complete Corresponding Source for this binary (exact upstream source
archive, any applied patches, SHA256SUMS, and the Nix build recipe) is hosted
alongside the kl binary repository at no charge:

  ${sourceUrl}

Build recipe in repository: nix/kl/bash.nix
EOF
    chmod 644 "$out/usr/share/doc/kl/bash/SOURCE-OFFER.txt"

    "${bash}/bin/bash" ${./check-gates.sh} \
      --root "$out" \
      --pkg-name bash \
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
    description = "Optional standalone kl CLI package for GNU Bash (${arch})";
    license = licenses.gpl3Plus;
    platforms = platforms.unix;
  };
}
