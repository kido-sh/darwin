#!/usr/bin/env python3
# Copyright (c) 2026 The kido authors
# SPDX-License-Identifier: MIT
"""Build universal arm64 + arm64e KidoVirtioMetal.bundle and TrustCache v2 blob.

Produces:
  - <out>/KidoVirtioMetal.bundle (signed universal arm64 + arm64e MH_BUNDLE)
  - <out>/KidoVirtioMetal.trustcache.raw (TrustCache v2 module)
  - <out>/KidoVirtioMetal.trustcache.ext (XNU external TrustCache wrapper)
  - <out>/CDHASHES.txt (arm64 & arm64e 20-byte SHA-256 CDHashes)

Also supports standalone TrustCache v2 verification and merging for boot tooling.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import struct
import subprocess
import sys
from pathlib import Path

PLUGIN_DIR = Path(__file__).resolve().parents[1]
METAL_INC = PLUGIN_DIR.parents[1] / "Frameworks" / "Metal"
BUNDLE_NAME = "KidoVirtioMetal"
CORETYPES_EXEC_PATH = (
    "/System/Library/CoreServices/CoreTypes.bundle/Contents/Library/"
    "KidoVirtioMetal.bundle/Contents/MacOS/KidoVirtioMetal"
)

MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE
FAT_CIGAM = 0xBEBAFECA
LC_CODE_SIGNATURE = 0x1D
CSMAGIC_EMBEDDED_SIGNATURE = 0xFADE0CC0
CSMAGIC_CODEDIRECTORY = 0xFADE0C02

TC_VERSION_2 = 2
TC_HASH_TYPE_SHA256 = 2
TC_ENTRY_SIZE = 24
TC_HEADER_SIZE = 24

SOURCES = [
    "KidoVirtioMTLTransport.m",
    "KidoVirtioMTLCompletion.m",
    "KidoVirtioMTLGLDrawable.m",
    "KidoVirtioMTLGLIR.m",
    "KidoVirtioMTLLibrary.m",
    "KidoVirtioMTLPipeline.m",
    "KidoVirtioMTLResources.m",
    "KidoVirtioMTLOverflow.m",
    "KidoVirtioMTLHeap.m",
    "KidoVirtioMTLTexture.m",
    "KidoVirtioMTLSurface.m",
    "KidoVirtioMTLCommand.m",
    "KidoVirtioMTLComputeBlit.m",
    "KidoVirtioMTLRender.m",
    "KidoVirtioMTLDevice.m",
]

TBDS = {
    "libobjc.A.tbd": """--- !tapi-tbd
tbd-version: 4
targets: [ arm64-macos, arm64e-macos ]
install-name: '/usr/lib/libobjc.A.dylib'
exports:
  - targets: [ arm64-macos, arm64e-macos ]
    symbols:
      - _objc_msgSend
      - _objc_msgSendSuper2
      - _objc_getClass
      - _class_getSuperclass
      - _class_getInstanceMethod
      - _method_getImplementation
      - _objc_alloc
      - _objc_alloc_init
      - _objc_opt_class
      - _objc_opt_isKindOfClass
      - _objc_opt_respondsToSelector
      - _objc_opt_new
      - _objc_opt_self
      - _objc_retain
      - _objc_release
      - _objc_initWeak
      - _objc_loadWeakRetained
      - _objc_destroyWeak
      - _objc_autorelease
      - _objc_autoreleasePoolPush
      - _objc_autoreleasePoolPop
      - _objc_autoreleaseReturnValue
      - _objc_retainAutoreleasedReturnValue
      - _objc_enumerationMutation
      - _protocol_getName
      - _sel_getName
      - _object_getClassName
      - __objc_empty_cache
    objc-classes:
      - NSObject
...
""",
    "CoreFoundation.tbd": """--- !tapi-tbd
tbd-version: 4
targets: [ arm64-macos, arm64e-macos ]
install-name: '/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation'
exports:
  - targets: [ arm64-macos, arm64e-macos ]
    symbols:
      - _CFRetain
      - _CFRelease
      - _CFGetTypeID
      - _CFDataGetTypeID
      - _CFDataCreate
      - _CFDataGetLength
      - _CFDataGetBytes
      - _kCFAllocatorDefault
      - ___CFConstantStringClassReference
...
""",
    "Foundation.tbd": """--- !tapi-tbd
tbd-version: 4
targets: [ arm64-macos, arm64e-macos ]
install-name: '/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation'
exports:
  - targets: [ arm64-macos, arm64e-macos ]
    symbols:
      - _NSLocalizedDescriptionKey
    objc-classes:
      - NSString
      - NSNumber
      - NSData
      - NSArray
      - NSMutableArray
      - NSDictionary
      - NSMutableDictionary
      - NSError
      - NSMethodSignature
      - NSInvocation
...
""",
    "Metal.tbd": """--- !tapi-tbd
tbd-version: 4
targets: [ arm64-macos, arm64e-macos ]
install-name: '/System/Library/Frameworks/Metal.framework/Versions/A/Metal'
exports:
  - targets: [ arm64-macos, arm64e-macos ]
    objc-classes:
      - _MTLDevice
...
""",
}


def unwrap_trustcache(raw: bytes) -> bytes:
    """Unwrap an IM4P or XNU external TrustCache wrapper to raw TrustCache v1/v2 module."""
    if len(raw) >= 8:
        count, off0 = struct.unpack_from("<II", raw, 0)
        if count >= 1 and off0 == 4 + 4 * count and off0 + TC_HEADER_SIZE <= len(raw):
            mod = raw[off0:]
            ver = struct.unpack_from("<I", mod, 0)[0]
            cnt = struct.unpack_from("<I", mod, 20)[0]
            if ver == TC_VERSION_2 and len(mod) == TC_HEADER_SIZE + cnt * TC_ENTRY_SIZE:
                return mod
            if ver == 1 and len(mod) == TC_HEADER_SIZE + cnt * 22:
                return mod
    if len(raw) >= TC_HEADER_SIZE and struct.unpack_from("<I", raw, 0)[0] in (1, 2):
        return raw
    if raw[:1] == b"\x30":
        def read_tlv(buf: bytes, pos: int):
            tag = buf[pos]
            pos += 1
            length = buf[pos]
            pos += 1
            if length & 0x80:
                nbytes = length & 0x7F
                length = int.from_bytes(buf[pos:pos + nbytes], "big")
                pos += nbytes
            return tag, pos, pos + length

        _, pos, end = read_tlv(raw, 0)
        elems = []
        while pos < end:
            tag, vs, ve = read_tlv(raw, pos)
            elems.append((tag, raw[vs:ve]))
            pos = ve
        if len(elems) >= 4 and elems[0][1] == b"IM4P" and elems[3][0] == 0x04:
            return elems[3][1]
    raise ValueError("Unrecognized TrustCache blob format")


def extract_macho_cdhashes(bin_path: Path) -> list[tuple[str, bytes]]:
    """Return list of (arch_name, 20-byte SHA-256 CDHash) for all Mach-O slices."""
    data = bin_path.read_bytes()
    if len(data) < 32:
        raise ValueError(f"Mach-O too small: {bin_path}")
    magic = struct.unpack_from("<I", data, 0)[0]
    slices = []
    if magic in (FAT_CIGAM, FAT_MAGIC):
        nfat = struct.unpack_from(">I", data, 4)[0]
        for i in range(nfat):
            cputype, cpusub, soff, ssz, _align = struct.unpack_from(">IIIII", data, 8 + i * 20)
            sub_low = cpusub & 0x00FFFFFF
            arch = "arm64e" if (cputype == 0x0100000C and sub_low == 2) else (
                "arm64" if cputype == 0x0100000C else f"cpu_{cputype:#x}"
            )
            slices.append((arch, data[soff:soff + ssz]))
    elif magic == MH_MAGIC_64:
        cputype, cpusub = struct.unpack_from("<II", data, 4)
        arch = "arm64e" if (cputype == 0x0100000C and (cpusub & 0x00FFFFFF) == 2) else "arm64"
        slices.append((arch, data))
    else:
        raise ValueError(f"Not a 64-bit or universal Mach-O: {bin_path} (magic={magic:#x})")

    results = []
    for arch, sb in slices:
        if struct.unpack_from("<I", sb, 0)[0] != MH_MAGIC_64:
            raise ValueError(f"Slice {arch} in {bin_path} is not 64-bit LE Mach-O")
        ncmds = struct.unpack_from("<I", sb, 16)[0]
        off = 32
        cs_off = cs_sz = 0
        for _ in range(ncmds):
            cmd, cmdsz = struct.unpack_from("<II", sb, off)
            if cmd == LC_CODE_SIGNATURE:
                cs_off, cs_sz = struct.unpack_from("<II", sb, off + 8)
                break
            off += cmdsz
        if not cs_off or not cs_sz:
            raise ValueError(f"Missing LC_CODE_SIGNATURE in {bin_path} ({arch})")
        sb_magic, _sb_len, sb_cnt = struct.unpack_from(">III", sb, cs_off)
        if sb_magic != CSMAGIC_EMBEDDED_SIGNATURE:
            raise ValueError(f"Invalid SuperBlob magic in {bin_path} ({arch})")
        found = False
        sha256_cdh = None
        for i in range(sb_cnt):
            _btype, boff = struct.unpack_from(">II", sb, cs_off + 12 + i * 8)
            cd_pos = cs_off + boff
            if cd_pos + 40 > len(sb):
                continue
            cd_magic, cd_len = struct.unpack_from(">II", sb, cd_pos)
            if cd_magic == CSMAGIC_CODEDIRECTORY and cd_pos + cd_len <= len(sb):
                hash_size = sb[cd_pos + 36]
                hash_type = sb[cd_pos + 37]
                if hash_type == TC_HASH_TYPE_SHA256 and hash_size == 32:
                    sha256_cdh = hashlib.sha256(sb[cd_pos:cd_pos + cd_len]).digest()[:20]
                    found = True
                    break
        if not found or sha256_cdh is None:
            raise ValueError(f"Missing SHA-256 CodeDirectory in {bin_path} ({arch})")
        results.append((arch, sha256_cdh))
    return results


def build_trustcache_v2(cdhashes: list[bytes], base_modules: list[bytes] | None = None) -> tuple[bytes, bytes]:
    """Build raw TrustCache v2 module and XNU external wrapper [u32 count=1][u32 off=8]."""
    by_hash: dict[bytes, bytes] = {}
    base_uuid = None

    for mod in (base_modules or []):
        raw_mod = unwrap_trustcache(mod)
        ver = struct.unpack_from("<I", raw_mod, 0)[0]
        if ver not in (1, TC_VERSION_2):
            raise ValueError(f"Unsupported base TrustCache version {ver} (expected 1 or 2)")
        if base_uuid is None and ver == TC_VERSION_2:
            base_uuid = raw_mod[4:20]
        cnt = struct.unpack_from("<I", raw_mod, 20)[0]
        ent_sz = TC_ENTRY_SIZE if ver == TC_VERSION_2 else 22
        if len(raw_mod) != TC_HEADER_SIZE + cnt * ent_sz:
            raise ValueError(f"Malformed TrustCache v{ver} module size {len(raw_mod)} for {cnt} entries")
        for i in range(cnt):
            ent = raw_mod[TC_HEADER_SIZE + i * ent_sz : TC_HEADER_SIZE + (i + 1) * ent_sz]
            cdh = ent[:20]
            if cdh not in by_hash:
                # Zero constraint_category so unsealed bundles load cleanly with AMFI active.
                by_hash[cdh] = ent[:22] + b"\x00\x00"

    for cdh in cdhashes:
        if len(cdh) != 20:
            raise ValueError(f"Invalid CDHash length {len(cdh)} (expected 20)")
        by_hash[cdh] = cdh + bytes([TC_HASH_TYPE_SHA256, 0, 0, 0])

    sorted_keys = sorted(by_hash.keys())
    sorted_entries = b"".join(by_hash[k] for k in sorted_keys)

    if base_uuid is None:
        digest = bytearray(hashlib.sha256(b"kido-trustcache-v2:" + sorted_entries).digest()[:16])
        digest[6] = (digest[6] & 0x0F) | 0x50
        digest[8] = (digest[8] & 0x3F) | 0x80
        base_uuid = bytes(digest)

    raw_tc = struct.pack("<I", TC_VERSION_2) + base_uuid + struct.pack("<I", len(sorted_keys)) + sorted_entries
    ext_tc = struct.pack("<II", 1, 8) + raw_tc
    return raw_tc, ext_tc


def verify_trustcache_v2(blob: bytes, expected_cdhashes: list[bytes] | None = None) -> int:
    """Validate TrustCache v2 structure, sort order, and optional expected CDHashes."""
    raw = unwrap_trustcache(blob)
    if len(raw) < TC_HEADER_SIZE:
        raise ValueError("TrustCache v2 truncated header")
    ver = struct.unpack_from("<I", raw, 0)[0]
    cnt = struct.unpack_from("<I", raw, 20)[0]
    if ver != TC_VERSION_2:
        raise ValueError(f"Expected TrustCache version 2, got {ver}")
    if len(raw) != TC_HEADER_SIZE + cnt * TC_ENTRY_SIZE:
        raise ValueError(f"TrustCache v2 length mismatch: {len(raw)} vs {TC_HEADER_SIZE + cnt * TC_ENTRY_SIZE}")

    prev = None
    present = set()
    for i in range(cnt):
        ent = raw[TC_HEADER_SIZE + i * TC_ENTRY_SIZE : TC_HEADER_SIZE + (i + 1) * TC_ENTRY_SIZE]
        cdh = ent[:20]
        hash_type = ent[20]
        if hash_type not in (1, 2):
            raise ValueError(f"Invalid hash_type {hash_type} at entry {i}")
        if prev is not None and cdh <= prev:
            raise ValueError(f"TrustCache v2 entries not strictly sorted at index {i}")
        prev = cdh
        present.add(cdh)

    for exp in (expected_cdhashes or []):
        if exp not in present:
            raise ValueError(f"Expected CDHash {exp.hex()} missing from TrustCache v2")
    return cnt


def codesign_cdhash(bundle: Path, arch: str) -> bytes:
    proc = subprocess.run(
        ["/usr/bin/codesign", "-d", "--arch", arch, "-vvv", str(bundle)],
        stderr=subprocess.PIPE, stdout=subprocess.PIPE, text=True, check=True,
    )
    hashes = [line[7:] for line in proc.stderr.splitlines() if line.startswith("CDHash=")]
    if len(hashes) != 1 or len(hashes[0]) != 40:
        raise ValueError(f"Unexpected codesign CDHash output for {arch}: {hashes}")
    return bytes.fromhex(hashes[0])


def detect_clang() -> str:
    env = os.environ.get("KIDO_CLANG")
    if env:
        return env
    for cand in ("/opt/homebrew/opt/llvm/bin/clang", "/usr/bin/clang"):
        if Path(cand).is_file():
            return cand
    return "clang"


def detect_lld() -> str | None:
    env = os.environ.get("KIDO_LD64_LLD")
    if env:
        return env
    for cand in ("/opt/homebrew/opt/lld/bin/ld64.lld",):
        if Path(cand).is_file():
            return cand
    return shutil.which("ld64.lld")


def clang_supports_flag(clang: str, flag: str) -> bool:
    proc = subprocess.run(
        [clang, "-x", "c", flag, "-fsyntax-only", "-"],
        input=b"int x;\n", stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    return proc.returncode == 0


def build_bundle(
    out_dir: Path,
    mcpu: str,
    merge_tcs: list[Path],
    extra_bins: list[Path],
    arm64e_mode: str = "native",
) -> None:
    work = out_dir / "work"
    tbd_dir = work / "tbd"
    work.mkdir(parents=True, exist_ok=True)
    tbd_dir.mkdir(parents=True, exist_ok=True)

    for name, content in TBDS.items():
        (tbd_dir / name).write_text(content, encoding="utf-8")

    clang = detect_clang()
    lld = detect_lld()
    sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()

    extra_objc_flags = []
    for fl in ("-fno-objc-msgsend-selector-stubs", "-fno-objc-msgsend-class-selector-stubs"):
        if clang_supports_flag(clang, fl):
            extra_objc_flags.append(fl)

    objs = []
    for src in SOURCES:
        obj = work / f"{Path(src).stem}.arm64.o"
        cmd = [
            clang,
            "-target", "arm64-apple-macos15.0",
            f"-mcpu={mcpu}",
            "-mno-outline-atomics",
            "-isysroot", sdk,
            "-x", "objective-c",
            "-O2",
            "-Wall", "-Wextra", "-Werror",
            "-fno-objc-arc",
            "-fobjc-runtime=macosx-15.0",
            "-fvisibility=hidden",
            *extra_objc_flags,
            "-I", str(PLUGIN_DIR),
            "-I", str(METAL_INC),
            "-c", str(PLUGIN_DIR / src),
            "-o", str(obj),
        ]
        subprocess.run(cmd, check=True)
        objs.append(str(obj))

    thin_arm64 = work / f"{BUNDLE_NAME}.arm64"
    tbd_args = [str(tbd_dir / name) for name in TBDS]
    if lld:
        link_cmd = [
            lld,
            "-arch", "arm64",
            "-platform_version", "macos", "15.0", "15.0",
            "-fixup_chains",
            "-bundle",
            *objs,
            *tbd_args,
            "-syslibroot", sdk,
            "-framework", "IOKit",
            "-lSystem",
            "-o", str(thin_arm64),
        ]
    else:
        link_cmd = [
            "xcrun", "ld",
            "-arch", "arm64",
            "-platform_version", "macos", "15.0", "15.0",
            "-fixup_chains",
            "-bundle",
            *objs,
            *tbd_args,
            "-syslibroot", sdk,
            "-framework", "IOKit",
            "-lSystem",
            "-o", str(thin_arm64),
        ]
    subprocess.run(link_cmd, check=True)

    thin_arm64e = work / f"{BUNDLE_NAME}.arm64e"
    if arm64e_mode == "native":
        # Compile native arm64e with Apple clang/ld so ObjC metadata and chained
        # fixups carry authentic hardware PAC signatures on ARMv8.3+/ARMv9 hosts.
        apple_clang = subprocess.check_output(["xcrun", "--find", "clang"], text=True).strip()
        arm64e_objs = []
        for src in SOURCES:
            obj = work / f"{Path(src).stem}.arm64e.o"
            cmd = [
                apple_clang,
                "-target", "arm64e-apple-macos15.0",
                "-isysroot", sdk,
                "-x", "objective-c",
                "-O2",
                "-Wall", "-Wextra", "-Werror",
                "-fno-objc-arc",
                "-fobjc-runtime=macosx-15.0",
                "-fvisibility=hidden",
                "-I", str(PLUGIN_DIR),
                "-I", str(METAL_INC),
                "-c", str(PLUGIN_DIR / src),
                "-o", str(obj),
            ]
            subprocess.run(cmd, check=True)
            arm64e_objs.append(str(obj))
        subprocess.run([
            "xcrun", "ld",
            "-arch", "arm64e",
            "-platform_version", "macos", "15.0", "15.0",
            "-fixup_chains",
            "-bundle",
            *arm64e_objs,
            *tbd_args,
            "-syslibroot", sdk,
            "-framework", "IOKit",
            "-lSystem",
            "-o", str(thin_arm64e),
        ], check=True)
    elif arm64e_mode == "shim":
        # Convert arm64 chained fixups into unsigned arm64e fixups for non-PAC CPUs.
        slicer = work / "kido_arm64e_slice"
        subprocess.run([
            "xcrun", "clang++", "-std=c++20", "-O2", "-Wall", "-Wextra", "-Werror",
            str(PLUGIN_DIR / "packaging" / "kido_arm64e_slice.cpp"),
            "-o", str(slicer),
        ], check=True)
        subprocess.run([str(slicer), str(thin_arm64), str(thin_arm64e)], check=True)
        subprocess.run([str(slicer), "--verify", str(thin_arm64e)], check=True)
    else:
        raise ValueError(f"Unsupported --arm64e-mode: {arm64e_mode}")

    # Assemble universal bundle.
    bundle = out_dir / f"{BUNDLE_NAME}.bundle"
    if bundle.exists():
        shutil.rmtree(bundle)
    macos_dir = bundle / "Contents" / "MacOS"
    macos_dir.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(PLUGIN_DIR / "Info.plist", bundle / "Contents" / "Info.plist")

    universal_bin = macos_dir / BUNDLE_NAME
    subprocess.run([
        "/usr/bin/lipo", "-create", str(thin_arm64), str(thin_arm64e),
        "-output", str(universal_bin),
    ], check=True)
    universal_bin.chmod(0o755)

    arches = sorted(subprocess.check_output(["/usr/bin/lipo", "-archs", str(universal_bin)], text=True).split())
    if arches != ["arm64", "arm64e"]:
        raise RuntimeError(f"Expected universal [arm64, arm64e], got {arches}")

    # Ad-hoc sign and strictly verify both slices.
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", str(bundle)], check=True)
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", "--all-architectures", str(bundle)], check=True)

    # Extract CDHashes directly from Mach-O CodeDirectory and cross-check against codesign(1).
    extracted = dict(extract_macho_cdhashes(universal_bin))
    for arch in ("arm64", "arm64e"):
        cs_cdh = codesign_cdhash(bundle, arch)
        if extracted.get(arch) != cs_cdh:
            raise RuntimeError(
                f"CDHash mismatch for {arch}: parser={extracted.get(arch).hex() if extracted.get(arch) else None} "
                f"codesign={cs_cdh.hex()}"
            )

    all_cdhashes = [extracted["arm64"], extracted["arm64e"]]
    for eb in extra_bins:
        for _a, cdh in extract_macho_cdhashes(eb):
            all_cdhashes.append(cdh)

    base_mods = [p.read_bytes() for p in merge_tcs]
    raw_tc, ext_tc = build_trustcache_v2(all_cdhashes, base_mods)
    tc_count = verify_trustcache_v2(ext_tc, all_cdhashes)

    raw_tc_path = out_dir / f"{BUNDLE_NAME}.trustcache.raw"
    ext_tc_path = out_dir / f"{BUNDLE_NAME}.trustcache.ext"
    raw_tc_path.write_bytes(raw_tc)
    ext_tc_path.write_bytes(ext_tc)

    cdhash_txt = out_dir / "CDHASHES.txt"
    cdhash_txt.write_text(
        f"arm64  {extracted['arm64'].hex()}\n"
        f"arm64e {extracted['arm64e'].hex()}\n",
        encoding="utf-8",
    )

    print(f"BUNDLE={bundle}")
    print(f"UNIVERSAL_SIZE={universal_bin.stat().st_size}")
    print(f"CDHASH_ARM64={extracted['arm64'].hex()}")
    print(f"CDHASH_ARM64E={extracted['arm64e'].hex()}")
    print(f"TRUSTCACHE_RAW={raw_tc_path} ({len(raw_tc)} bytes)")
    print(f"TRUSTCACHE_EXT={ext_tc_path} ({len(ext_tc)} bytes, {tc_count} entries)")
    print(f"CORETYPES_EXEC_PATH={CORETYPES_EXEC_PATH}")


def main() -> int:
    ap = argparse.ArgumentParser(description="Build KidoVirtioMetal.bundle (universal arm64+arm64e) and TrustCache v2.")
    ap.add_argument("--out", type=Path, default=Path("/tmp/kido-virtiometal-bundle"), help="Output directory")
    ap.add_argument("--mcpu", default="apple-a7", help="Target ARM64 CPU (default: apple-a7 for ARMv8.0-A)")
    ap.add_argument(
        "--arm64e-mode",
        choices=("native", "shim"),
        default="native",
        help="Build arm64e natively with PAC (native) or convert arm64 fixups for non-PAC CPUs (shim)",
    )
    ap.add_argument("--merge-trustcache", type=Path, action="append", default=[], help="Existing TrustCache v2 to merge")
    ap.add_argument("--extra-bin", type=Path, action="append", default=[], help="Additional Mach-O binaries for TrustCache")
    ap.add_argument("--verify-trustcache", type=Path, default=None, help="Verify an existing TrustCache v2 file and exit")
    args = ap.parse_args()

    if args.verify_trustcache is not None:
        cnt = verify_trustcache_v2(args.verify_trustcache.read_bytes())
        print(f"TRUSTCACHE_VERIFY_OK entries={cnt}")
        return 0

    build_bundle(args.out, args.mcpu, args.merge_trustcache, args.extra_bin, args.arm64e_mode)
    return 0


if __name__ == "__main__":
    sys.exit(main())
