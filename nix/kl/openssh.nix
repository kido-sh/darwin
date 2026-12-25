# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# kl package recipe for OpenSSH client tools (ISC AND BSD-2-Clause AND BSD-3-Clause):
# /usr/bin/{ssh,scp,sftp,ssh-keygen,ssh-add,ssh-agent,ssh-keyscan}, linked strictly
# against KidoDarwin base libSystem, LibreSSL libcrypto, and libz.
{ stdenv
, lib
, bash
, pkg-config
, darwinCrossToolchain
, nativeLd
, libSystem
, libz
, zlibDev
, libressl
, openssh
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
    "-L${libz}/usr/lib"
    "-L${libressl.dev}/lib"
    "-L${libressl}/usr/lib"
    "-Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib"
    "-Wl,-dylib_file,/usr/lib/libz.1.dylib:${libz}/usr/lib/libz.1.dylib"
    "-Wl,-dylib_file,/usr/lib/libcrypto.46.dylib:${libressl}/usr/lib/libcrypto.46.dylib"
    "-Wl,-dylinker_install_name,/usr/lib/dyld"
    "-Wl,-platform_version,macos,26.5,26.5"
    "-Wl,-fixup_chains"
    "-Wl,-dead_strip_dylibs"
    "-lSystem"
  ];
  bins = [
    "ssh"
    "scp"
    "sftp"
    "ssh-keygen"
    "ssh-add"
    "ssh-agent"
    "ssh-keyscan"
  ];
  klMeta = {
    name = "openssh";
    version = openssh.version;
    arch = arch;
    license = "ISC AND BSD-2-Clause AND BSD-3-Clause";
    summary = "OpenSSH client utilities (ssh, scp, sftp, ssh-keygen, ssh-agent)";
    depends = [ ];
    paths = (map (b: "usr/bin/${b}") bins) ++ [
      "usr/share/doc/kl/openssh/LICENSE"
    ];
  };
in
stdenv.mkDerivation {
  pname = "kido-kl-openssh-${arch}";
  inherit (openssh) version src;

  nativeBuildInputs = [ pkg-config ];

  postPatch = ''
    # Darwin SDK unistd.h declares rresvport_af(int *, int); align openbsd-compat
    # so the fallback compiles cleanly when libSystem does not export rresvport_af.
    sed -i 's/rresvport_af(int \*alport, sa_family_t af)/rresvport_af(int *alport, int af)/' \
      openbsd-compat/openbsd-compat.h openbsd-compat/rresvport.c
  '';

  configurePhase = ''
    runHook preConfigure
    export DARWIN_SDK_ROOT="${sdk}"
    export PATH="${darwinCrossToolchain}/bin:$PATH"

    mkdir -p "$TMPDIR/ccwrap" "$TMPDIR/pkgconfig"
    cat > "$TMPDIR/ccwrap/cc" <<'EOF'
#!${bash}/bin/bash
exec "${t}-clang" -arch ${arch} -fuse-ld="${nativeLd}/bin/ld" -Qunused-arguments "$@"
EOF
    chmod +x "$TMPDIR/ccwrap/cc"

    cat > "$TMPDIR/pkgconfig/libcrypto.pc" <<EOF
prefix=${libressl.dev}
libdir=${libressl.dev}/lib
includedir=${libressl.dev}/include

Name: LibreSSL-libcrypto
Version: ${libressl.version}
Description: LibreSSL cryptography library
Libs: -L${libressl.dev}/lib -lcrypto
Cflags: -I${libressl.dev}/include
EOF
    cat > "$TMPDIR/pkgconfig/zlib.pc" <<EOF
prefix=${zlibDev}
libdir=${libz}/usr/lib
includedir=${zlibDev}/include

Name: zlib
Version: ${libz.version}
Description: zlib compression library
Libs: -L${libz}/usr/lib -lz
Cflags: -I${zlibDev}/include
EOF
    export PKG_CONFIG_LIBDIR="$TMPDIR/pkgconfig"
    export PKG_CONFIG_PATH="$TMPDIR/pkgconfig"

    export CC="$TMPDIR/ccwrap/cc"
    export LD="$TMPDIR/ccwrap/cc"
    export AR="${t}-ar"
    export RANLIB="${t}-ranlib"
    export NM="${t}-nm"
    export STRIP="${t}-strip"
    export CFLAGS="-isysroot ${sdk} -O2 -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 -fno-stack-protector -I${libSystem}/usr/include -I${zlibDev}/include -I${libressl.dev}/include"
    export CPPFLAGS="$CFLAGS"
    export LDFLAGS="${linkFlags}"

    # Cross-compile answers for Darwin 26.5 + LibreSSL 3.3.6 runtime probes.
    export ac_cv_have_broken_snprintf=no
    export ac_cv_have_control_in_msghdr=yes
    export ac_cv_have_accrights_in_msghdr=no
    export ac_cv_func_getpgrp_void=yes
    export ac_cv_func_setpgrp_void=yes
    export ac_cv_func_setresuid=no
    export ac_cv_func_setresgid=no
    export ac_cv_openssh_cv_openssl_ver_check=no

    ./configure \
      --host=${targetTriple} \
      --build=${stdenv.buildPlatform.config} \
      --prefix=/usr \
      --sysconfdir=/etc/ssh \
      --with-default-path=/usr/bin:/bin:/usr/sbin:/sbin \
      --with-ssl-dir=${libressl.dev} \
      --with-zlib=${zlibDev} \
      --without-openssl-header-check \
      --without-pam \
      --without-kerberos5 \
      --without-selinux \
      --without-ldns \
      --without-libedit \
      --without-security-key-builtin \
      --disable-strip \
      --disable-utmp \
      --disable-utmpx \
      --disable-wtmp \
      --disable-wtmpx \
      --disable-lastlog
    runHook postConfigure
  '';

  buildPhase = ''
    runHook preBuild
    make -j"$NIX_BUILD_CORES" ${lib.concatStringsSep " " bins}
    for b in ${lib.concatStringsSep " " bins}; do
      "${t}-strip" -x "$b"
    done
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    for b in ${lib.concatStringsSep " " bins}; do
      install -Dm755 "$b" "$out/usr/bin/$b"
    done
    install -Dm644 LICENCE "$out/usr/share/doc/kl/openssh/LICENSE"

    "${bash}/bin/bash" ${./check-gates.sh} \
      --root "$out" \
      --pkg-name openssh \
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
    description = "kl CLI package for OpenSSH client utilities (${arch})";
    license = [ licenses.isc licenses.bsd2 licenses.bsd3 ];
    platforms = platforms.unix;
  };
}
