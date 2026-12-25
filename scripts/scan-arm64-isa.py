#!/usr/bin/env python3
# Copyright (c) 2026 The kido authors
# SPDX-License-Identifier: Apache-2.0
"""Scan ARM64 Mach-O binaries for ARMv8.1+..v8.6+ instruction encodings.

Reads raw 32-bit A64 instruction words from executable __TEXT sections of
Mach-O (thin or FAT) binaries and classifies post-ARMv8.0 extensions using
exact architectural bitmasks, reporting whether each family is covered by
the XNU EL0 instruction emulator (osfmk/arm64/arm64_el0_emu.c + sleh.c).

usage: scan-arm64-isa.py [--fail-unemulated] [--fail-any] PATH [PATH ...]
"""
import argparse
import os
import struct
import sys
from collections import Counter

MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE
FAT_CIGAM = 0xBEBAFECA
FAT_MAGIC_64 = 0xCAFEBABF
FAT_CIGAM_64 = 0xBFBAFECA
CPU_TYPE_ARM64 = 0x0100000C
LC_SEGMENT_64 = 0x19
S_ATTR_PURE_INSTRUCTIONS = 0x80000000
S_ATTR_SOME_INSTRUCTIONS = 0x00000400

# (family, emulated_in_xnu, match_fn)
def _match_frintts(w):
    if (w & 0xFF3E7C00) == 0x1E284000 and ((w >> 22) & 3) <= 1:
        return True
    if (w & 0x9FBFEC00) == 0x0E21E800:
        is_f64 = (w >> 22) & 1
        q = (w >> 30) & 1
        return not (is_f64 and not q)
    return False


def _match_fhm(w):
    return (
        (w & 0xBF60FC00) == 0x0E20EC00
        or (w & 0xBF60FC00) == 0x2E20CC00
        or (w & 0xBFC0B400) == 0x0F800000
        or (w & 0xBFC0B400) == 0x2F808000
    )


def _match_lrcpc2(w):
    if (w & 0x3F200C00) != 0x19000000:
        return False
    sz = (w >> 30) & 3
    opc = (w >> 22) & 3
    return not ((sz == 3 and opc >= 2) or (sz == 2 and opc == 3))


def _match_sha512(w):
    return (
        (w & 0xFFE0FC00) == 0xCE608000
        or (w & 0xFFE0FC00) == 0xCE608400
        or (w & 0xFFFFFC00) == 0xCEC08000
        or (w & 0xFFE0FC00) == 0xCE608800
    )


def _match_sha3(w):
    return (
        (w & 0xFFE08000) == 0xCE000000
        or (w & 0xFFE08000) == 0xCE200000
        or (w & 0xFFE0FC00) == 0xCE608C00
        or (w & 0xFFE00000) == 0xCE800000
    )


def _match_dotprod(w):
    return (w & 0x9FE0FC00) == 0x0E809400 or (w & 0x9FC0F400) == 0x0F80E000


def _match_flagm(w):
    return (
        w == 0xD500401F
        or (w & 0xFFE07C10) == 0xBA000400
        or (w & 0xFFFFBC1F) == 0x3A00080D
    )


def _match_flagm2(w):
    return w == 0xD500405F or w == 0xD500403F


def _match_sb(w):
    return w == 0xD50330FF


def _match_dit(w):
    return (
        (w & 0xFFFFF0FF) == 0xD503405F
        or (w & 0xFFFFFFE0) == 0xD51B42A0
        or (w & 0xFFFFFFE0) == 0xD53B42A0
    )


def _match_ecv(w):
    return (w & 0xFFFFFFE0) == 0xD53BE0C0 or (w & 0xFFFFFFE0) == 0xD53BE0A0


def _match_lse(w):
    if (w & 0x3FA07C00) == 0x08A07C00:  # CAS
        return True
    if (w & 0xBFA07C00) == 0x08207C00:  # CASP
        return True
    if (w & 0x3F200C00) == 0x38200000:
        o3 = (w >> 15) & 1
        opc = (w >> 12) & 7
        rs = (w >> 16) & 0x1F
        if not o3:
            return True
        return opc == 0 or (opc == 4 and rs == 31)
    return False


def _match_pac(w):
    if (w & 0x7FE00000) == 0x5AC00000 and ((w >> 16) & 0x1F) == 1:
        op = (w >> 10) & 0x3F
        if op <= 0x11:
            return True
    if (w & 0xFFE0FC00) == 0x9AC03000:  # PACGA
        return True
    if w in (0xD65F0BFF, 0xD65F0FFF):  # RETAA/RETAB
        return True
    if (w & 0xFFFFF800) in (0xD71F0800, 0xD73F0800):  # BRAA/B, BLRAA/B
        return True
    if (w & 0xFFFFF81F) in (0xD61F081F, 0xD63F081F):  # BRAAZ/BZ, BLRAAZ/BZ
        return True
    if (w & 0xFF200400) == 0xF8200400:  # LDRAA/LDRAB
        return True
    return False


def _match_jscvt(w):
    return (w & 0xFFFFFC00) == 0x1E7E0000


def _match_bf16(w):
    return (
        (w & 0xBFE0FC00) == 0x2E40FC00  # BFDOT vec
        or (w & 0xBFC0F400) == 0x2F40F000  # BFDOT elem
        or (w & 0xFFE0FC00) == 0x6E40EC00  # BFMMLA
        or (w & 0xBFE0FC00) == 0x2E40EC00  # BFMLALB/T
    )


def _match_i8mm(w):
    return (
        (w & 0xFFE0FC00) == 0x4E80A400  # SMMLA
        or (w & 0xFFE0FC00) == 0x6E80A400  # UMMLA
        or (w & 0xFFE0FC00) == 0x4E80AC00  # USMMLA
        or (w & 0xBFE0FC00) == 0x0E809C00  # USDOT vec
    )


RULES = [
    ("FEAT_FRINTTS", True, _match_frintts),
    ("FEAT_FHM", True, _match_fhm),
    ("FEAT_LRCPC2", True, _match_lrcpc2),
    ("FEAT_SHA512", True, _match_sha512),
    ("FEAT_SHA3", True, _match_sha3),
    ("FEAT_DotProd", True, _match_dotprod),
    ("FEAT_FlagM", True, _match_flagm),
    ("FEAT_FlagM2", True, _match_flagm2),
    ("FEAT_SB", True, _match_sb),
    ("FEAT_DIT", True, _match_dit),
    ("FEAT_ECV", True, _match_ecv),
    ("FEAT_LSE", True, _match_lse),
    ("FEAT_PAuth", True, _match_pac),
    ("FEAT_JSCVT", False, _match_jscvt),
    ("FEAT_BF16", False, _match_bf16),
    ("FEAT_I8MM", False, _match_i8mm),
]


def iter_arm64_slices(data):
    if len(data) < 32:
        return
    magic_be = struct.unpack_from(">I", data, 0)[0]
    magic_le = struct.unpack_from("<I", data, 0)[0]
    if magic_le == MH_MAGIC_64:
        cputype = struct.unpack_from("<I", data, 4)[0]
        if cputype == CPU_TYPE_ARM64:
            yield 0, len(data)
        return
    if magic_be == FAT_MAGIC or magic_le == FAT_CIGAM:
        nfat = struct.unpack_from(">I", data, 4)[0]
        for i in range(nfat):
            off = 8 + i * 20
            if off + 20 > len(data):
                break
            cputype, _sub, foff, fsize, _align = struct.unpack_from(">IIIII", data, off)
            if cputype == CPU_TYPE_ARM64 and foff + fsize <= len(data):
                yield foff, fsize
    elif magic_be == FAT_MAGIC_64 or magic_le == FAT_CIGAM_64:
        nfat = struct.unpack_from(">I", data, 4)[0]
        for i in range(nfat):
            off = 8 + i * 32
            if off + 32 > len(data):
                break
            cputype, _sub, foff, fsize, _align, _res = struct.unpack_from(">IIQQII", data, off)
            if cputype == CPU_TYPE_ARM64 and foff + fsize <= len(data):
                yield foff, fsize


def scan_macho_slice(data, base, size, counts):
    if size < 32:
        return 0
    magic, cputype, _sub, _ftype, ncmds, sizeofcmds, _flags, _res = struct.unpack_from("<IIIIIIII", data, base)
    if magic != MH_MAGIC_64 or cputype != CPU_TYPE_ARM64:
        return 0
    pos = base + 32
    end_cmds = min(base + 32 + sizeofcmds, base + size)
    total_words = 0
    for _ in range(ncmds):
        if pos + 8 > end_cmds:
            break
        cmd, cmdsize = struct.unpack_from("<II", data, pos)
        if cmdsize < 8 or pos + cmdsize > end_cmds:
            break
        if cmd == LC_SEGMENT_64 and cmdsize >= 72:
            nsects = struct.unpack_from("<I", data, pos + 64)[0]
            spos = pos + 72
            for _s in range(nsects):
                if spos + 80 > pos + cmdsize:
                    break
                _sectname, segname, _addr, ssize, soff, _align, _reloff, _nreloc, sflags = (
                    struct.unpack_from("<16s16sQQIIIII", data, spos)
                )
                spos += 80
                if (sflags & (S_ATTR_PURE_INSTRUCTIONS | S_ATTR_SOME_INSTRUCTIONS)) == 0:
                    continue
                if soff == 0 or ssize < 4:
                    continue
                start = base + soff
                stop = min(start + (ssize & ~3), base + size)
                if stop <= start:
                    continue
                words = struct.unpack_from(f"<{(stop - start) // 4}I", data, start)
                total_words += len(words)
                for w in words:
                    for name, _emu, fn in RULES:
                        if fn(w):
                            counts[name] += 1
                            break
        pos += cmdsize
    return total_words


def scan_path(path, counts):
    total = 0
    with open(path, "rb") as fh:
        data = fh.read()
    for base, size in iter_arm64_slices(data):
        total += scan_macho_slice(data, base, size, counts)
    return total


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--fail-unemulated", action="store_true",
                    help="exit non-zero if any unemulated ARMv8.1+ instruction is found")
    ap.add_argument("--fail-any", action="store_true",
                    help="exit non-zero if any post-ARMv8.0 instruction is found")
    ap.add_argument("paths", nargs="+")
    args = ap.parse_args()

    counts = Counter()
    total_words = 0
    files_scanned = 0
    for p in args.paths:
        if os.path.isdir(p):
            for root, _dirs, fnames in os.walk(p):
                for fn in fnames:
                    fp = os.path.join(root, fn)
                    if os.path.islink(fp) or not os.path.isfile(fp):
                        continue
                    w = scan_path(fp, counts)
                    if w > 0:
                        files_scanned += 1
                        total_words += w
        elif os.path.isfile(p):
            w = scan_path(p, counts)
            if w > 0:
                files_scanned += 1
                total_words += w

    emu_map = {name: emu for name, emu, _ in RULES}
    unemulated_total = 0
    any_total = sum(counts.values())
    print(f"Scanned {total_words} A64 instructions across {files_scanned} Mach-O file(s):")
    for name, _emu, _fn in RULES:
        c = counts.get(name, 0)
        if c:
            status = "emulated" if emu_map[name] else "UNEMULATED"
            if not emu_map[name]:
                unemulated_total += c
            print(f"  {name:14s}: {c:8d}  [{status}]")
    if any_total == 0:
        print("  (none - pure ARMv8.0-A)")

    if args.fail_any and any_total > 0:
        return 1
    if args.fail_unemulated and unemulated_total > 0:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
