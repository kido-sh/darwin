# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# kl package recipe for KidoDarwin's zero-GPL open-source MacOSX.sdk
# (darwin-sdk), enabling native in-VM C, C++20, Objective-C, Elixir NIF,
# Rust, and Python C-extension compilation without any host mounts.
#
# Installs strictly inside kl-managed paths:
#   - usr/share/darwin-sdk/MacOSX.sdk
#   - usr/share/darwin-sdk/SDKs/MacOSX.sdk -> ../MacOSX.sdk
#   - usr/share/darwin-sdk/SDKs/MacOSX26.5.sdk -> ../MacOSX.sdk
#   - usr/bin/xcrun
#   - usr/bin/xcode-select
#   - usr/share/doc/kl/darwin-sdk/LICENSE
{ stdenvNoCC
, lib
, bash
, python3
, darwinCrossToolchain
, nativeLd
, appleSdk
, libSystem
, libobjc
, libcxxDylib
, libcxxabiDylib
, foundation
, metal
, quartzcore
, gamecontroller ? null
, security
, systemConfiguration
, coreServices
, baseSystem
, libz
, zlibDev
, libbz2
, bzip2Dev
, liblzma
, xzDev
, libiconv
, expat
, sqlite
, libedit
, ncurses
, libressl
, curl
, nghttp2
, libutil
, xcselect
, klAccelerate
, klLibffi
, klLibxml2
, targetTriple ? "arm64-apple-darwin20.4"
, arch ? "arm64"
}:

let
  t = "${darwinCrossToolchain}/bin/${targetTriple}";
  sdkBase = "${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk";
  sdkVersion = "26.5";
  sdkBuild = "25F74";

  licenseFiles = [
    { name = "Apache-2.0"; file = builtins.path { path = ../../LICENSES/Apache-2.0.txt; name = "Apache-2.0.txt"; }; }
    { name = "LLVM-exception"; file = builtins.path { path = ../../LICENSES/LLVM-exception.txt; name = "LLVM-exception.txt"; }; }
    { name = "Swift-exception"; file = builtins.path { path = ../../LICENSES/Swift-exception.txt; name = "Swift-exception.txt"; }; }
    { name = "APSL-2.0"; file = builtins.path { path = ../../LICENSES/APSL-2.0.txt; name = "APSL-2.0.txt"; }; }
    { name = "BSD-2-Clause"; file = builtins.path { path = ../../LICENSES/BSD-2-Clause.txt; name = "BSD-2-Clause.txt"; }; }
    { name = "BSD-3-Clause"; file = builtins.path { path = ../../LICENSES/BSD-3-Clause.txt; name = "BSD-3-Clause.txt"; }; }
    { name = "MIT"; file = builtins.path { path = ../../LICENSES/MIT.txt; name = "MIT.txt"; }; }
    { name = "MPL-2.0"; file = builtins.path { path = ../../LICENSES/MPL-2.0.txt; name = "MPL-2.0.txt"; }; }
    { name = "Zlib"; file = builtins.path { path = ../../LICENSES/Zlib.txt; name = "Zlib.txt"; }; }
  ];

  klMeta = {
    name = "darwin-sdk";
    version = sdkVersion;
    arch = arch;
    license = "Apache-2.0 AND Apache-2.0 WITH LLVM-exception AND Apache-2.0 WITH Swift-exception AND APSL-2.0 AND BSD-2-Clause AND BSD-3-Clause AND MIT AND MPL-2.0 AND Zlib";
    summary = "Open-source KidoDarwin MacOSX ${sdkVersion} SDK headers, TBDs, and xcrun/xcode-select shims";
    depends = [ ];
    paths = [
      "usr/share/darwin-sdk"
      "usr/bin/xcrun"
      "usr/bin/xcode-select"
      "usr/share/doc/kl/darwin-sdk/LICENSE"
    ];
  };
in
stdenvNoCC.mkDerivation {
  pname = "kido-kl-darwin-sdk-${arch}";
  version = sdkVersion;

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  dontFixup = true;

  nativeBuildInputs = [ python3 ];

  installPhase = ''
    runHook preInstall

    SDK_ROOT="$out/usr/share/darwin-sdk/MacOSX.sdk"
    mkdir -p "$SDK_ROOT/usr/include" "$SDK_ROOT/usr/lib/system" "$SDK_ROOT/System/Library/Frameworks"
    mkdir -p "$out/usr/share/darwin-sdk/SDKs" "$out/usr/bin" "$out/usr/share/doc/kl/darwin-sdk"

    # 1. Copy base open-source Darwin SDK tree from appleSdk (real files, no store symlinks).
    cp -RL "${sdkBase}/usr/include/." "$SDK_ROOT/usr/include/"
    cp -RL "${sdkBase}/usr/lib/." "$SDK_ROOT/usr/lib/"
    cp -RL "${sdkBase}/System/Library/Frameworks/." "$SDK_ROOT/System/Library/Frameworks/"
    chmod -R u+w "$SDK_ROOT"

    # Drop unaudited corecrypto headers from redistributable kl SDK.
    rm -rf "$SDK_ROOT/usr/include/corecrypto"

    # Patch complex.h so __arm64__ / __aarch64__ is recognized cleanly.
    sed -i 's/#elif defined(__arm__) || defined(__riscv)/#elif defined(__arm__) || defined(__arm64__) || defined(__aarch64__) || defined(__riscv)/' \
      "$SDK_ROOT/usr/include/complex.h"

    # 2. Merge additional base-system and kl-compatible headers into usr/include.
    #    - Full C++20/23 libc++ headers (already in appleSdk, refresh from libcxxDylib)
    cp -RL "${libcxxDylib}/usr/include/c++/v1/." "$SDK_ROOT/usr/include/c++/v1/"
    #    - libobjc headers
    mkdir -p "$SDK_ROOT/usr/include/objc"
    cp -RL "${libobjc}/usr/include/objc/." "$SDK_ROOT/usr/include/objc/"
    #    - Base C library headers (zlib, bzip2, xz, iconv, expat, sqlite3, libedit, ncurses, libressl, curl, xcselect)
    cp -RL "${zlibDev}/include/." "$SDK_ROOT/usr/include/"
    cp -RL "${bzip2Dev}/include/." "$SDK_ROOT/usr/include/"
    cp -RL "${xzDev}/include/." "$SDK_ROOT/usr/include/"
    cp -RL "${libiconv.dev}/include/." "$SDK_ROOT/usr/include/"
    cp -RL "${expat.dev}/include/." "$SDK_ROOT/usr/include/"
    cp -RL "${sqlite.dev}/include/." "$SDK_ROOT/usr/include/"
    cp -RL "${libressl.dev}/include/." "$SDK_ROOT/usr/include/"
    [ -d "${curl}/usr/include" ] && cp -RL "${curl}/usr/include/." "$SDK_ROOT/usr/include/" || true
    [ -d "${libedit}/usr/include" ] && cp -RL "${libedit}/usr/include/." "$SDK_ROOT/usr/include/" || true
    [ -d "${ncurses}/usr/include" ] && cp -RL "${ncurses}/usr/include/." "$SDK_ROOT/usr/include/" || true
    [ -d "${xcselect}/usr/include" ] && cp -RL "${xcselect}/usr/include/." "$SDK_ROOT/usr/include/" || true
    [ -d "${klLibffi.dev}/include" ] && cp -RL "${klLibffi.dev}/include/." "$SDK_ROOT/usr/include/" || true
    [ -d "${klLibxml2.dev}/include/libxml2" ] && mkdir -p "$SDK_ROOT/usr/include/libxml2" && cp -RL "${klLibxml2.dev}/include/libxml2/." "$SDK_ROOT/usr/include/libxml2/" || true

    # 3. Populate framework headers in System/Library/Frameworks/*.framework/Headers.
    #    - Foundation.framework
    mkdir -p "$SDK_ROOT/System/Library/Frameworks/Foundation.framework/Headers"
    cp -RL "${foundation}/usr/include/Foundation/." "$SDK_ROOT/System/Library/Frameworks/Foundation.framework/Headers/"

    #    - SystemConfiguration.framework (appleSdk ships the TBD without headers)
    mkdir -p "$SDK_ROOT/System/Library/Frameworks/SystemConfiguration.framework/Headers"
    cp -RL "${systemConfiguration}/System/Library/Frameworks/SystemConfiguration.framework/Versions/A/Headers/." \
      "$SDK_ROOT/System/Library/Frameworks/SystemConfiguration.framework/Headers/"

    #    - Metal.framework (clean-room Apache-2.0 headers)
    mkdir -p "$SDK_ROOT/System/Library/Frameworks/Metal.framework/Headers"
    for h in Metal.h MTLDrawable.h; do
      cp "${./darwin-sdk}/Metal/$h" "$SDK_ROOT/System/Library/Frameworks/Metal.framework/Headers/$h"
    done

    #    - Accelerate.framework (clean-room Apache-2.0 headers + vecLib subframework layout)
    acc_fw="$SDK_ROOT/System/Library/Frameworks/Accelerate.framework"
    mkdir -p "$acc_fw/Headers" "$acc_fw/Frameworks/vecLib.framework/Headers/BNNS"
    for h in Accelerate.h cblas.h clapack.h vDSP.h vForce.h bnns.h; do
      cp "${./darwin-sdk}/Accelerate/$h" "$acc_fw/Headers/$h"
    done
    cp "${./darwin-sdk}/Accelerate/vecLib.h" "$acc_fw/Frameworks/vecLib.framework/Headers/vecLib.h"
    for h in cblas.h clapack.h vDSP.h vForce.h; do
      cp "${./darwin-sdk}/Accelerate/$h" "$acc_fw/Frameworks/vecLib.framework/Headers/$h"
    done
    cp "${./darwin-sdk}/Accelerate/bnns.h" "$acc_fw/Frameworks/vecLib.framework/Headers/BNNS/bnns.h"

    #    - QuartzCore.framework (clean-room Apache-2.0 headers)
    mkdir -p "$SDK_ROOT/System/Library/Frameworks/QuartzCore.framework/Headers"
    for h in QuartzCore.h CABase.h CATransform3D.h CAAnimation.h CATransaction.h CALayer.h CAIOSurfaceLayer.h CADisplayLink.h CAShapeLayer.h CAMetalLayer.h; do
      cp "${./darwin-sdk}/QuartzCore/$h" "$SDK_ROOT/System/Library/Frameworks/QuartzCore.framework/Headers/$h"
    done

    #    - GameController.framework (clean-room Apache-2.0 headers)
    ${lib.optionalString (gamecontroller != null) ''
      mkdir -p "$SDK_ROOT/System/Library/Frameworks/GameController.framework/Headers"
      cp -RL "${gamecontroller}/System/Library/Frameworks/GameController.framework/Versions/A/Headers/." \
        "$SDK_ROOT/System/Library/Frameworks/GameController.framework/Headers/"
    ''}

    #    - Minimal clean-room umbrella frameworks (Carbon, Cocoa)
    for fw in Carbon Cocoa; do
      mkdir -p "$SDK_ROOT/System/Library/Frameworks/$fw.framework/Headers"
      cp "${./darwin-sdk}/$fw/$fw.h" "$SDK_ROOT/System/Library/Frameworks/$fw.framework/Headers/$fw.h"
    done

    # 4. Upgrade all copied appleSdk .tbd files to support both arm64-macos and arm64e-macos,
    #    and generate accurate TAPI v4 .tbd stubs for every KidoDarwin framework and base dylib.
    "${python3}/bin/python3" - "$SDK_ROOT" "${t}-nm" \
      "${klAccelerate.dev}/share/accelerate/Accelerate.exports" \
      "${metal}/System/Library/Frameworks/Metal.framework/Versions/A/Metal" \
      "${quartzcore}/System/Library/Frameworks/QuartzCore.framework/Versions/A/QuartzCore" \
      "${foundation}/usr/lib/libFoundation.dylib" \
      "${libobjc}/usr/lib/libobjc.A.dylib" \
      "${libz}/usr/lib/libz.1.dylib" \
      "${libbz2}/usr/lib/libbz2.1.0.dylib" \
      "${liblzma}/usr/lib/liblzma.5.dylib" \
      "${libiconv}/usr/lib/libiconv.2.dylib" \
      "${libiconv}/usr/lib/libcharset.1.dylib" \
      "${expat}/usr/lib/libexpat.1.dylib" \
      "${sqlite}/usr/lib/libsqlite3.dylib" \
      "${libedit}/usr/lib/libedit.3.dylib" \
      "${ncurses}/usr/lib/libncurses.5.4.dylib" \
      "${libressl}/usr/lib/libcrypto.46.dylib" \
      "${libressl}/usr/lib/libssl.48.dylib" \
      "${libressl}/usr/lib/libtls.20.dylib" \
      "${curl}/usr/lib/libcurl.4.dylib" \
      "${nghttp2}/usr/lib/libapple_nghttp2.dylib" \
      "${libutil}/usr/lib/libutil.dylib" \
      "${xcselect}/usr/lib/libxcselect.dylib" \
      "${klLibffi}/usr/lib/libffi.dylib" \
      "${klLibxml2}/usr/lib/libxml2.2.dylib" \
      "${baseSystem}/usr/lib/libicuuc.76.1.dylib" \
      "${baseSystem}/usr/lib/libicui18n.76.1.dylib" \
      "${baseSystem}/usr/lib/libicudata.76.1.dylib" \
      "${baseSystem}/usr/lib/libCoreFoundation.dylib" \
      "${lib.optionalString (gamecontroller != null) "${gamecontroller}/System/Library/Frameworks/GameController.framework/Versions/A/GameController"}" <<'PY'
import os, subprocess, sys

sdk = sys.argv[1]
nm_bin = sys.argv[2]
acc_exports = sys.argv[3]
(
    metal_bin, quartzcore_bin, found_bin, objc_bin,
    libz_bin, libbz2_bin, liblzma_bin, libiconv_bin, libcharset_bin,
    expat_bin, sqlite_bin, libedit_bin, ncurses_bin,
    crypto_bin, ssl_bin, tls_bin, curl_bin, nghttp2_bin,
    libutil_bin, xcselect_bin, libffi_bin, libxml2_bin,
    icuuc_bin, icui18n_bin, icudata_bin, cf_bin,
    gamectrl_bin,
) = sys.argv[4:]

# Upgrade existing appleSdk TBDs from single-arch [ arm64-macos ] to dual-arch.
for root_dir, _, fnames in os.walk(sdk):
    for fn in fnames:
        if not fn.endswith(".tbd"):
            continue
        p = os.path.join(root_dir, fn)
        txt = open(p, "r", encoding="utf-8").read()
        txt = txt.replace("[ arm64-macos ]", "[ arm64-macos, arm64e-macos ]")
        txt = txt.replace("[arm64-macos]", "[ arm64-macos, arm64e-macos ]")
        open(p, "w", encoding="utf-8").write(txt)

def read_nm_syms(bin_path):
    out = subprocess.check_output([nm_bin, "-gUj", bin_path], text=True)
    return [l.strip() for l in out.splitlines() if l.strip()]

def q(s):
    sq = chr(39)
    return sq + s.replace(sq, sq + sq) + sq

def write_chunked(lines, key, items):
    if not items:
        return
    lines.append(f"    {key}: [")
    for i in range(0, len(items), 8):
        chunk = ", ".join(q(s) for s in items[i:i+8])
        lines.append("      " + chunk + ("," if i + 8 < len(items) else ""))
    lines.append("    ]")

def emit_tbd(path, install_name, cur_ver, compat_ver, raw_syms, reexports=None):
    syms, classes, ehtypes, ivars = [], [], [], []
    seen_cls = set()
    for s in sorted(set(raw_syms)):
        if s.startswith("$ld$"):
            continue
        if s.startswith("_OBJC_CLASS_$_"):
            c = s[len("_OBJC_CLASS_$_"):]
            if c not in seen_cls:
                seen_cls.add(c)
                classes.append(c)
        elif s.startswith("_OBJC_METACLASS_$_"):
            c = s[len("_OBJC_METACLASS_$_"):]
            if c not in seen_cls:
                seen_cls.add(c)
                classes.append(c)
        elif s.startswith("_OBJC_EHTYPE_$_"):
            ehtypes.append(s[len("_OBJC_EHTYPE_$_"):])
        elif s.startswith("_OBJC_IVAR_$_"):
            ivars.append(s[len("_OBJC_IVAR_$_"):])
        else:
            syms.append(s)

    lines = [
        "--- !tapi-tbd",
        "tbd-version: 4",
        "targets: [ arm64-macos, arm64e-macos ]",
        "install-name: " + q(install_name),
        f"current-version: {cur_ver}",
        f"compatibility-version: {compat_ver}",
    ]
    if reexports:
        lines.append("reexported-libraries:")
        lines.append("  - targets: [ arm64-macos, arm64e-macos ]")
        lines.append("    libraries: [ " + ", ".join(q(r) for r in reexports) + " ]")
    if syms or classes or ehtypes or ivars:
        lines.append("exports:")
        lines.append("  - targets: [ arm64-macos, arm64e-macos ]")
        write_chunked(lines, "symbols", syms)
        write_chunked(lines, "objc-classes", sorted(classes))
        write_chunked(lines, "objc-eh-types", sorted(ehtypes))
        write_chunked(lines, "objc-ivars", sorted(ivars))
    lines.append("...")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines) + "\n")

def emit_reexport_tbd(path, install_name, target_lib, cur_ver="1", compat_ver="1"):
    emit_tbd(path, install_name, cur_ver, compat_ver, [], reexports=[target_lib])

# Accelerate.framework + vecLib subframework TBDs
acc_syms = [l.strip() for l in open(acc_exports, "r", encoding="utf-8") if l.strip()]
acc_id = "/System/Library/Frameworks/Accelerate.framework/Versions/A/Accelerate"
emit_tbd(f"{sdk}/System/Library/Frameworks/Accelerate.framework/Accelerate.tbd", acc_id, "4", "1", acc_syms)
emit_tbd(f"{sdk}/System/Library/Frameworks/Accelerate.framework/Frameworks/vecLib.framework/vecLib.tbd", acc_id, "4", "1", acc_syms)

# Metal.framework TBD
emit_tbd(
    f"{sdk}/System/Library/Frameworks/Metal.framework/Metal.tbd",
    "/System/Library/Frameworks/Metal.framework/Versions/A/Metal",
    "400", "1",
    read_nm_syms(metal_bin),
)

# Foundation.framework TBD + usr/lib/libFoundation.tbd
found_syms = read_nm_syms(found_bin)
emit_tbd(
    f"{sdk}/System/Library/Frameworks/Foundation.framework/Foundation.tbd",
    "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation",
    "1", "1",
    found_syms,
    reexports=["/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation"],
)
emit_tbd(f"{sdk}/usr/lib/libFoundation.tbd", "/usr/lib/libFoundation.dylib", "1", "1", found_syms)

# QuartzCore.framework TBD + minimal umbrella framework TBDs (Carbon, Cocoa)
emit_tbd(
    f"{sdk}/System/Library/Frameworks/QuartzCore.framework/QuartzCore.tbd",
    "/System/Library/Frameworks/QuartzCore.framework/Versions/A/QuartzCore",
    "1195.14.4", "1.2",
    read_nm_syms(quartzcore_bin),
)
if gamectrl_bin and os.path.isfile(gamectrl_bin):
    emit_tbd(
        f"{sdk}/System/Library/Frameworks/GameController.framework/GameController.tbd",
        "/System/Library/Frameworks/GameController.framework/Versions/A/GameController",
        "12.0.0", "1.0.0",
        read_nm_syms(gamectrl_bin),
    )
emit_reexport_tbd(
    f"{sdk}/System/Library/Frameworks/Carbon.framework/Carbon.tbd",
    "/System/Library/Frameworks/Carbon.framework/Versions/A/Carbon",
    "/System/Library/Frameworks/CoreServices.framework/Versions/A/CoreServices",
)
emit_reexport_tbd(
    f"{sdk}/System/Library/Frameworks/Cocoa.framework/Cocoa.tbd",
    "/System/Library/Frameworks/Cocoa.framework/Versions/A/Cocoa",
    "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation",
)

# Base usr/lib/*.tbd stubs matching KidoDarwin's real runtime dylibs
lib_specs = [
    ("libobjc.A.tbd", "libobjc.tbd", objc_bin, "/usr/lib/libobjc.A.dylib", "228", "1"),
    ("libz.1.tbd", "libz.tbd", libz_bin, "/usr/lib/libz.1.dylib", "1.2.12", "1"),
    ("libbz2.1.0.tbd", "libbz2.tbd", libbz2_bin, "/usr/lib/libbz2.1.0.dylib", "1.0.8", "1"),
    ("liblzma.5.tbd", "liblzma.tbd", liblzma_bin, "/usr/lib/liblzma.5.dylib", "5.8.3", "5"),
    ("libiconv.2.tbd", "libiconv.tbd", libiconv_bin, "/usr/lib/libiconv.2.dylib", "7", "7"),
    ("libcharset.1.tbd", "libcharset.tbd", libcharset_bin, "/usr/lib/libcharset.1.dylib", "2", "2"),
    ("libexpat.1.tbd", "libexpat.tbd", expat_bin, "/usr/lib/libexpat.1.dylib", "8", "7"),
    ("libsqlite3.tbd", None, sqlite_bin, "/usr/lib/libsqlite3.dylib", "9.6", "9"),
    ("libedit.3.tbd", "libedit.tbd", libedit_bin, "/usr/lib/libedit.3.dylib", "3", "2"),
    ("libncurses.5.4.tbd", "libncurses.tbd", ncurses_bin, "/usr/lib/libncurses.5.4.dylib", "5.4", "5.4"),
    ("libcrypto.46.tbd", "libcrypto.tbd", crypto_bin, "/usr/lib/libcrypto.46.dylib", "46", "46"),
    ("libssl.48.tbd", "libssl.tbd", ssl_bin, "/usr/lib/libssl.48.dylib", "48", "48"),
    ("libtls.20.tbd", "libtls.tbd", tls_bin, "/usr/lib/libtls.20.dylib", "20", "20"),
    ("libcurl.4.tbd", "libcurl.tbd", curl_bin, "/usr/lib/libcurl.4.dylib", "9", "7"),
    ("libapple_nghttp2.tbd", None, nghttp2_bin, "/usr/lib/libapple_nghttp2.dylib", "1", "1"),
    ("libutil.tbd", None, libutil_bin, "/usr/lib/libutil.dylib", "1", "1"),
    ("libxcselect.tbd", None, xcselect_bin, "/usr/lib/libxcselect.dylib", "1", "1"),
    ("libffi.tbd", None, libffi_bin, "/usr/lib/libffi.dylib", "32", "1"),
    ("libxml2.2.tbd", "libxml2.tbd", libxml2_bin, "/usr/lib/libxml2.2.dylib", "10.9", "10"),
    ("libicuuc.76.1.tbd", "libicuuc.tbd", icuuc_bin, "/usr/lib/libicuuc.76.1.dylib", "76.1", "76"),
    ("libicui18n.76.1.tbd", "libicui18n.tbd", icui18n_bin, "/usr/lib/libicui18n.76.1.dylib", "76.1", "76"),
    ("libicudata.76.1.tbd", "libicudata.tbd", icudata_bin, "/usr/lib/libicudata.76.1.dylib", "76.1", "76"),
    ("libCoreFoundation.tbd", None, cf_bin, "/usr/lib/libCoreFoundation.dylib", "1338", "1"),
]

for primary, alias, dylib_path, install_name, cur_ver, compat_ver in lib_specs:
    if not os.path.isfile(dylib_path):
        continue
    syms = read_nm_syms(dylib_path)
    emit_tbd(f"{sdk}/usr/lib/{primary}", install_name, cur_ver, compat_ver, syms)
    if alias:
        emit_tbd(f"{sdk}/usr/lib/{alias}", install_name, cur_ver, compat_ver, syms)

# libicucore re-exports libicuuc, libicui18n, and libicudata
icu_reexports = [
    "/usr/lib/libicuuc.76.1.dylib",
    "/usr/lib/libicui18n.76.1.dylib",
    "/usr/lib/libicudata.76.1.dylib",
]
icu_all = []
for p in (icuuc_bin, icui18n_bin, icudata_bin):
    if os.path.isfile(p):
        icu_all.extend(read_nm_syms(p))
emit_tbd(f"{sdk}/usr/lib/libicucore.A.tbd", "/usr/lib/libicucore.A.dylib", "76.1", "1", icu_all, reexports=icu_reexports)
emit_tbd(f"{sdk}/usr/lib/libicucore.tbd", "/usr/lib/libicucore.A.dylib", "76.1", "1", icu_all, reexports=icu_reexports)

# libSystem compat TBDs
for compat in ("libinfo", "libresolv.9", "libresolv", "libbsm.0", "libbsm"):
    emit_reexport_tbd(f"{sdk}/usr/lib/{compat}.tbd", f"/usr/lib/{compat}.dylib", "/usr/lib/libSystem.B.dylib")

# libcurses alias -> libncurses
if os.path.isfile(ncurses_bin):
    emit_tbd(f"{sdk}/usr/lib/libcurses.tbd", "/usr/lib/libncurses.5.4.dylib", "5.4", "5.4", read_nm_syms(ncurses_bin))

# Ensure every framework TBD is also reachable at its canonical Versions/A/<Name>.tbd
# (and Versions/C/Foundation.tbd for Foundation) so ld64/lld resolve reexported-libraries.
fw_root = f"{sdk}/System/Library/Frameworks"
for entry in sorted(os.listdir(fw_root)):
    if not entry.endswith(".framework"):
        continue
    name = entry[:-len(".framework")]
    tbd = os.path.join(fw_root, entry, f"{name}.tbd")
    if not os.path.isfile(tbd):
        continue
    va_dir = os.path.join(fw_root, entry, "Versions", "A")
    os.makedirs(va_dir, exist_ok=True)
    va_tbd = os.path.join(va_dir, f"{name}.tbd")
    if not os.path.lexists(va_tbd):
        os.symlink(f"../../{name}.tbd", va_tbd)
    if name == "Foundation":
        vc_dir = os.path.join(fw_root, entry, "Versions", "C")
        os.makedirs(vc_dir, exist_ok=True)
        vc_tbd = os.path.join(vc_dir, "Foundation.tbd")
        if not os.path.lexists(vc_tbd):
            os.symlink("../../Foundation.tbd", vc_tbd)

# Ensure canonical versioned usr/lib symlinks for libSystem.B.tbd and libc++.1.tbd.
for link_name, target_name in (("libSystem.B.tbd", "libSystem.tbd"), ("libc++.1.tbd", "libc++.tbd")):
    lp = os.path.join(sdk, "usr", "lib", link_name)
    if not os.path.lexists(lp):
        os.symlink(target_name, lp)

print("Generated all dual-arch TAPI v4 .tbd stubs cleanly")
PY

    # 5. Write SDKSettings.json and SDKSettings.plist.
    cat > "$SDK_ROOT/SDKSettings.json" <<'EOF'
{
  "CanonicalName": "macosx${sdkVersion}",
  "DisplayName": "macOS ${sdkVersion}",
  "MinimalDisplayName": "${sdkVersion}",
  "Version": "${sdkVersion}",
  "IsBaseSDK": "YES",
  "DefaultVariant": "macos",
  "DefaultDeploymentTarget": "${sdkVersion}",
  "MaximumDeploymentTarget": "${sdkVersion}.99",
  "DefaultProperties": {
    "PLATFORM_NAME": "macosx",
    "MACOSX_DEPLOYMENT_TARGET": "${sdkVersion}",
    "DEFAULT_COMPILER": "com.apple.compilers.llvm.clang.1_0",
    "AD_HOC_CODE_SIGNING_ALLOWED": "YES"
  },
  "SupportedTargets": {
    "macosx": {
      "Archs": ["arm64", "arm64e"],
      "BuildVersionPlatformID": "1",
      "ClangRuntimeLibraryPlatformName": "osx",
      "DefaultDeploymentTarget": "${sdkVersion}",
      "DeploymentTargetSettingName": "MACOSX_DEPLOYMENT_TARGET",
      "LLVMTargetTripleEnvironment": "",
      "LLVMTargetTripleSys": "macos",
      "LLVMTargetTripleVendor": "apple",
      "MaximumDeploymentTarget": "${sdkVersion}.99",
      "MinimumDeploymentTarget": "12.0",
      "PlatformFamilyDisplayName": "macOS",
      "PlatformFamilyName": "macOS",
      "RecommendedDeploymentTarget": "14.0",
      "SystemPrefix": "",
      "ValidDeploymentTargets": [
        "12.0", "13.0", "14.0", "14.5", "15.0", "26.0", "26.5"
      ]
    }
  }
}
EOF

    cat > "$SDK_ROOT/SDKSettings.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CanonicalName</key>
  <string>macosx${sdkVersion}</string>
  <key>DefaultDeploymentTarget</key>
  <string>${sdkVersion}</string>
  <key>DisplayName</key>
  <string>macOS ${sdkVersion}</string>
  <key>IsBaseSDK</key>
  <string>YES</string>
  <key>MinimalDisplayName</key>
  <string>${sdkVersion}</string>
  <key>Version</key>
  <string>${sdkVersion}</string>
  <key>DefaultProperties</key>
  <dict>
    <key>PLATFORM_NAME</key>
    <string>macosx</string>
    <key>MACOSX_DEPLOYMENT_TARGET</key>
    <string>${sdkVersion}</string>
  </dict>
</dict>
</plist>
EOF

    # 6. Create relative SDKs convenience symlinks (inside usr/share/darwin-sdk/).
    ln -s ../MacOSX.sdk "$out/usr/share/darwin-sdk/SDKs/MacOSX.sdk"
    ln -s ../MacOSX.sdk "$out/usr/share/darwin-sdk/SDKs/MacOSX${sdkVersion}.sdk"

    # 7. Install clean POSIX /bin/sh shims for /usr/bin/xcode-select and /usr/bin/xcrun.
    cat > "$out/usr/bin/xcode-select" <<'EOF'
#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
set -eu
DEV_DIR="/usr/share/darwin-sdk"
case "''${1:-}" in
  -p|--print-path)
    printf '%s\n' "$DEV_DIR"
    ;;
  -v|--version)
    printf '%s\n' 'xcode-select version 2409.'
    ;;
  -h|--help|"")
    printf '%s\n' 'Usage: xcode-select [-p|--print-path] [-v|--version]'
    ;;
  *)
    printf 'xcode-select: unsupported option: %s\n' "$1" >&2
    exit 1
    ;;
esac
EOF
    chmod 755 "$out/usr/bin/xcode-select"

    cat > "$out/usr/bin/xcrun" <<'EOF'
#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
set -eu

DEV_DIR="/usr/share/darwin-sdk"
SDK_PATH="$DEV_DIR/MacOSX.sdk"
SDK_VER="26.5"
SDK_BUILD="25F74"
EXTRA_PATH="/opt/homebrew/opt/llvm/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"

find_tool() {
  tool="$1"
  OLD_IFS=$IFS
  IFS=:
  for dir in $PATH $EXTRA_PATH; do
    [ -n "$dir" ] || continue
    if [ -x "$dir/$tool" ] && [ ! -d "$dir/$tool" ]; then
      IFS=$OLD_IFS
      printf '%s\n' "$dir/$tool"
      return 0
    fi
  done
  # Fallback aliases commonly requested via xcrun.
  if [ "$tool" = "cc" ]; then
    IFS=$OLD_IFS
    find_tool clang && return 0
  elif [ "$tool" = "c++" ]; then
    IFS=$OLD_IFS
    find_tool clang++ && return 0
  elif [ "$tool" = "ld" ]; then
    IFS=$OLD_IFS
    find_tool ld64.lld && return 0
  fi
  IFS=$OLD_IFS
  return 1
}

FIND_MODE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --show-sdk-path|-show-sdk-path)
      printf '%s\n' "$SDK_PATH"
      exit 0
      ;;
    --show-sdk-version|-show-sdk-version)
      printf '%s\n' "$SDK_VER"
      exit 0
      ;;
    --show-sdk-build-version|-show-sdk-build-version)
      printf '%s\n' "$SDK_BUILD"
      exit 0
      ;;
    --show-sdk-platform-path|-show-sdk-platform-path)
      printf '%s\n' "$DEV_DIR"
      exit 0
      ;;
    --show-sdk-platform-version|-show-sdk-platform-version)
      printf '%s\n' "$SDK_VER"
      exit 0
      ;;
    -f|--find)
      FIND_MODE=1
      shift
      ;;
    -r|--run|-v|--verbose|-l|--log|-n|--no-cache|-k|--kill-cache)
      shift
      ;;
    --sdk|-sdk|--toolchain|-toolchain)
      shift
      [ $# -gt 0 ] && shift
      ;;
    --sdk=*|--toolchain=*)
      shift
      ;;
    --version)
      printf '%s\n' 'xcrun version 70.'
      exit 0
      ;;
    -h|--help)
      printf '%s\n' 'Usage: xcrun [--show-sdk-path|--show-sdk-version|--show-sdk-build-version|--show-sdk-platform-path|--find TOOL|TOOL [ARGS...]]'
      exit 0
      ;;
    --)
      shift
      break
      ;;
    -*)
      printf 'xcrun: unsupported option: %s\n' "$1" >&2
      exit 1
      ;;
    *)
      break
      ;;
  esac
done

if [ $# -eq 0 ]; then
  printf 'xcrun: missing tool name\n' >&2
  exit 1
fi

TOOL="$1"
shift
RESOLVED=$(find_tool "$TOOL" || true)
if [ -z "$RESOLVED" ]; then
  printf 'xcrun: error: unable to find utility "%s", not a developer tool or in PATH\n' "$TOOL" >&2
  exit 72
fi

if [ "$FIND_MODE" -eq 1 ]; then
  printf '%s\n' "$RESOLVED"
  exit 0
fi

export SDKROOT="''${SDKROOT:-$SDK_PATH}"
exec "$RESOLVED" "$@"
EOF
    chmod 755 "$out/usr/bin/xcrun"

    # 8. Bundle all open-source license texts cleanly.
    {
      ${lib.concatMapStringsSep "\n" (l: ''
        echo "=== ${l.name} ==="
        cat "${l.file}"
        echo ""
      '') licenseFiles}
    } > "$out/usr/share/doc/kl/darwin-sdk/LICENSE"
    chmod 644 "$out/usr/share/doc/kl/darwin-sdk/LICENSE"

    # 9. Scrub build-host Nix store path comments (e.g. makesyscalls.sh header
    #    provenance in sys/syscall.h) and verify ZERO /nix/store/ leaks remain.
    "${python3}/bin/python3" - "$out/usr/share/darwin-sdk" <<'PY'
import os, re, sys
pat = re.compile(r"/nix/store/[a-z0-9]{32}-[^/\s\"']+/")
for root_dir, _, fnames in os.walk(sys.argv[1]):
    for fn in fnames:
        p = os.path.join(root_dir, fn)
        if os.path.islink(p):
            continue
        raw = open(p, "rb").read()
        if b"/nix/store/" not in raw:
            continue
        txt = raw.decode("utf-8", errors="surrogateescape")
        new_txt = pat.sub("", txt)
        open(p, "wb").write(new_txt.encode("utf-8", errors="surrogateescape"))
PY

    if grep -rnF '/nix/store/' "$out/usr/share/darwin-sdk" "$out/usr/bin"; then
      echo "ERROR: /nix/store/ path leaked into darwin-sdk" >&2
      exit 1
    fi

    # 10. End-to-end compile + link smoke tests using ONLY the packaged SDK!
    export DARWIN_SDK_ROOT="$SDK_ROOT"
    mkdir -p "$TMPDIR/sdk-test"
    cat > "$TMPDIR/sdk-test/test_c.c" <<'EOF'
#define ACCELERATE_NEW_LAPACK
#include <complex.h>
#include <math.h>
#include <stdio.h>
#include <Accelerate/Accelerate.h>
int main(void) {
    float a[4] = {1, 2, 3, 4}, b[4] = {1, 0, 0, 1}, c[4] = {0};
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, 2, 2, 2, 1.0f, a, 2, b, 2, 0.0f, c, 2);
    float dot = 0.0f;
    vDSP_dotpr(a, 1, b, 1, &dot, 4);
    int n = 4;
    vvexpf(c, a, &n);
    int m = 2, lda = 2, ipiv[2], info = 0;
    sgetrf_(&m, &m, a, &lda, ipiv, &info);
    return (int)(dot + c[0]) + info;
}
EOF
    "${t}-clang" -arch ${arch} -std=c11 -isysroot "$SDK_ROOT" \
      -fuse-ld="${nativeLd}/bin/ld" \
      -Wl,-platform_version,macos,26.5,26.5 \
      "$TMPDIR/sdk-test/test_c.c" -framework Accelerate -o "$TMPDIR/sdk-test/test_c"

    cat > "$TMPDIR/sdk-test/test_cxx20.cpp" <<'EOF'
#define ACCELERATE_NEW_LAPACK
#include <atomic>
#include <complex>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <variant>
#include <vector>
#include <Accelerate/Accelerate.h>
int main() {
    std::vector<float> a = {1.f, 2.f, 3.f, 4.f};
    std::vector<float> b = {1.f, 0.f, 0.f, 1.f};
    std::vector<float> c(4, 0.f);
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, 2, 2, 2, 1.f, a.data(), 2, b.data(), 2, 0.f, c.data(), 2);
    std::optional<std::string> s = "ok";
    return s.has_value() ? 0 : 1;
}
EOF
    "${t}-clang++" -arch ${arch} -std=c++20 -isysroot "$SDK_ROOT" \
      -fuse-ld="${nativeLd}/bin/ld" \
      -Wl,-platform_version,macos,26.5,26.5 \
      "$TMPDIR/sdk-test/test_cxx20.cpp" -framework Metal -framework Foundation -framework Accelerate \
      -o "$TMPDIR/sdk-test/test_cxx20"

    cat > "$TMPDIR/sdk-test/test_objc.m" <<'EOF'
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
int main(void) {
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        CAMetalLayer *layer = [CAMetalLayer layer];
        layer.device = dev;
        layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        double t = CACurrentMediaTime();
        return (dev && layer && t >= 0.0) ? 0 : 1;
    }
}
EOF
    "${t}-clang" -arch ${arch} -isysroot "$SDK_ROOT" \
      -fuse-ld="${nativeLd}/bin/ld" \
      -Wl,-platform_version,macos,26.5,26.5 \
      "$TMPDIR/sdk-test/test_objc.m" -framework Metal -framework QuartzCore -framework Foundation -lobjc \
      -o "$TMPDIR/sdk-test/test_objc"

    # Verify shims work cleanly under POSIX sh.
    [ "$("${bash}/bin/sh" "$out/usr/bin/xcode-select" -p)" = "/usr/share/darwin-sdk" ]
    [ "$("${bash}/bin/sh" "$out/usr/bin/xcrun" --show-sdk-path)" = "/usr/share/darwin-sdk/MacOSX.sdk" ]
    [ "$("${bash}/bin/sh" "$out/usr/bin/xcrun" --show-sdk-version)" = "26.5" ]
    [ "$("${bash}/bin/sh" "$out/usr/bin/xcrun" --show-sdk-build-version)" = "25F74" ]

    # 11. Run mandatory kl package gates.
    "${bash}/bin/bash" ${./check-gates.sh} \
      --root "$out" \
      --pkg-name darwin-sdk \
      --arch "${arch}" \
      --license "${klMeta.license}" \
      --base-dylibs ${./base-dylibs.txt} \
      --otool "${t}-otool" \
      --objdump "${t}-objdump"

    runHook postInstall
  '';

  passthru = {
    kl = klMeta;
  };

  meta = with lib; {
    description = "kl system package for KidoDarwin open-source MacOSX.sdk (${arch})";
    license = [ licenses.asl20 licenses.apsl20 licenses.mpl20 licenses.bsd2 licenses.bsd3 licenses.mit licenses.zlib ];
    platforms = platforms.unix;
  };
}
