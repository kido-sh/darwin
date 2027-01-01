/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 *
 * Clean-room Mach-O arm64 -> arm64e chained-fixup slice converter.
 * Transforms a zero-based MH_BUNDLE arm64 Mach-O using DYLD_CHAINED_PTR_64
 * into an arm64e slice (CPU_SUBTYPE_ARM64E | CPU_SUBTYPE_PTRAUTH_ABI) using
 * DYLD_CHAINED_PTR_ARM64E_USERLAND24 so stock macOS arm64e processes can load
 * the bundle without requiring an Apple-private arm64e toolchain.
 */
#include <mach-o/fixup-chains.h>
#include <mach-o/loader.h>

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <iostream>
#include <span>
#include <stdexcept>
#include <string>
#include <vector>

namespace kido::packaging {

using ByteSpan = std::span<std::byte>;

static void
check(bool cond, const char *msg)
{
    if (!cond)
        throw std::runtime_error(msg);
}

static ByteSpan
sliceRange(ByteSpan buf, size_t off, size_t len)
{
    check(off <= buf.size() && len <= buf.size() - off, "Mach-O range out of bounds");
    return buf.subspan(off, len);
}

template <typename T>
static T
loadVal(ByteSpan buf, size_t off = 0)
{
    T val{};
    std::memcpy(&val, sliceRange(buf, off, sizeof(T)).data(), sizeof(T));
    return val;
}

template <typename T>
static void
storeVal(ByteSpan buf, size_t off, const T &val)
{
    std::memcpy(sliceRange(buf, off, sizeof(T)).data(), &val, sizeof(T));
}

static void
convertChainPage(ByteSpan page, size_t startOffset, uint32_t importCount)
{
    static_assert(sizeof(dyld_chained_ptr_64_bind) == 8);
    static_assert(sizeof(dyld_chained_ptr_64_rebase) == 8);
    static_assert(sizeof(dyld_chained_ptr_arm64e_bind24) == 8);
    static_assert(sizeof(dyld_chained_ptr_arm64e_rebase) == 8);

    size_t off = startOffset;
    size_t guard = 0;
    const size_t maxSteps = (page.size() / 8u) + 1u;

    while (true) {
        check(guard++ < maxSteps, "cycle detected in chained fixup page");
        const auto bindIn = loadVal<dyld_chained_ptr_64_bind>(page, off);
        check((off % 8u) == 0 && (bindIn.next % 2u) == 0,
              "arm64e userland24 requires 8-byte aligned chain stride");

        /* DYLD_CHAINED_PTR_64 uses 4-byte next stride; USERLAND24 uses 8-byte stride. */
        const uint32_t nextStride8 = static_cast<uint32_t>(bindIn.next / 2u);
        check(nextStride8 < (1u << 11), "arm64e chained fixup next stride overflow");

        if (bindIn.bind) {
            check(bindIn.reserved == 0 && bindIn.ordinal < importCount,
                  "invalid chained bind ordinal or reserved bits");
            dyld_chained_ptr_arm64e_bind24 bindOut{};
            bindOut.ordinal = bindIn.ordinal;
            bindOut.zero = 0;
            bindOut.addend = bindIn.addend;
            bindOut.next = nextStride8;
            bindOut.bind = 1;
            bindOut.auth = 0;
            storeVal(page, off, bindOut);
        } else {
            const auto rebIn = loadVal<dyld_chained_ptr_64_rebase>(page, off);
            check(rebIn.reserved == 0, "invalid chained rebase reserved bits");
            check(rebIn.target < (1ULL << 43), "rebase target exceeds arm64e 43-bit range");
            dyld_chained_ptr_arm64e_rebase rebOut{};
            rebOut.target = rebIn.target;
            rebOut.high8 = rebIn.high8;
            rebOut.next = nextStride8;
            rebOut.bind = 0;
            rebOut.auth = 0;
            storeVal(page, off, rebOut);
        }

        if (bindIn.next == 0)
            break;
        off += static_cast<size_t>(bindIn.next) * 4u;
    }
}

static void
convertSegmentFixups(ByteSpan file, const segment_command_64 &seg,
                     ByteSpan segRecord, uint32_t importCount)
{
    constexpr size_t kPageStartsOff = offsetof(dyld_chained_starts_in_segment, page_start);
    dyld_chained_starts_in_segment starts{};
    std::memcpy(&starts, sliceRange(segRecord, 0, kPageStartsOff).data(), kPageStartsOff);

    check(starts.segment_offset == seg.vmaddr, "chained starts segment offset mismatch");
    check(starts.pointer_format == DYLD_CHAINED_PTR_64 ||
              starts.pointer_format == DYLD_CHAINED_PTR_64_OFFSET,
          "expected DYLD_CHAINED_PTR_64 input format");
    check(starts.page_size == 4096u || starts.page_size == 16384u, "unsupported chained page size");

    const auto pageStarts =
        sliceRange(segRecord, kPageStartsOff, static_cast<size_t>(starts.page_count) * sizeof(uint16_t));
    auto segData = sliceRange(file, seg.fileoff, seg.filesize);

    for (size_t pageIdx = 0; pageIdx < starts.page_count; ++pageIdx) {
        const uint16_t first = loadVal<uint16_t>(pageStarts, pageIdx * sizeof(uint16_t));
        if (first == DYLD_CHAINED_PTR_START_NONE)
            continue;
        check((first & DYLD_CHAINED_PTR_START_MULTI) == 0,
              "multi-chain page starts not supported in bundle slice");

        const size_t pageBase = pageIdx * starts.page_size;
        check(pageBase < segData.size(), "chained fixup page outside segment");
        auto pageBytes = segData.subspan(pageBase);
        convertChainPage(pageBytes.first(std::min<size_t>(starts.page_size, pageBytes.size())),
                         first, importCount);
    }

    const uint16_t newFmt = DYLD_CHAINED_PTR_ARM64E_USERLAND24;
    storeVal(segRecord, offsetof(dyld_chained_starts_in_segment, pointer_format), newFmt);
}

static void
convertArm64ToArm64e(ByteSpan file)
{
    const auto hdr = loadVal<mach_header_64>(file);
    check(hdr.magic == MH_MAGIC_64 && hdr.filetype == MH_BUNDLE &&
              hdr.cputype == CPU_TYPE_ARM64 &&
              (hdr.cpusubtype & ~CPU_SUBTYPE_MASK) == CPU_SUBTYPE_ARM64_ALL,
          "input must be a thin arm64 MH_BUNDLE Mach-O");

    auto cmds = sliceRange(file, sizeof(hdr), hdr.sizeofcmds);
    std::vector<segment_command_64> segments;
    ByteSpan fixups;

    for (uint32_t i = 0; i < hdr.ncmds; ++i) {
        const auto lc = loadVal<load_command>(cmds);
        check(lc.cmdsize >= sizeof(lc) && (lc.cmdsize % 8u) == 0, "malformed load command");
        const auto payload = sliceRange(cmds, 0, lc.cmdsize);
        if (lc.cmd == LC_SEGMENT_64) {
            segments.push_back(loadVal<segment_command_64>(payload));
        } else if (lc.cmd == LC_DYLD_CHAINED_FIXUPS) {
            check(fixups.empty(), "duplicate LC_DYLD_CHAINED_FIXUPS");
            const auto link = loadVal<linkedit_data_command>(payload);
            fixups = sliceRange(file, link.dataoff, link.datasize);
        }
        cmds = cmds.subspan(lc.cmdsize);
    }

    check(cmds.empty() && !segments.empty() && segments.front().vmaddr == 0,
          "expected zero-based segment layout");
    check(!fixups.empty(), "missing LC_DYLD_CHAINED_FIXUPS (link with -fixup_chains)");

    const auto info = loadVal<dyld_chained_fixups_header>(fixups);
    check(info.fixups_version == 0 && info.starts_offset >= sizeof(info) &&
              info.starts_offset < info.imports_offset,
          "unexpected dyld_chained_fixups_header");

    const auto starts = sliceRange(fixups, info.starts_offset, info.imports_offset - info.starts_offset);
    check(loadVal<uint32_t>(starts) == segments.size(), "segment count mismatch in chained starts");

    constexpr size_t kSegOffTable = offsetof(dyld_chained_starts_in_image, seg_info_offset);
    const auto segTable = sliceRange(starts, kSegOffTable, segments.size() * sizeof(uint32_t));

    for (size_t i = 0; i < segments.size(); ++i) {
        const uint32_t relOff = loadVal<uint32_t>(segTable, i * sizeof(uint32_t));
        if (relOff == 0)
            continue;
        check(relOff >= kSegOffTable + segTable.size(), "overlapping segment starts record");
        const uint32_t recSize = loadVal<uint32_t>(starts, relOff);
        auto segRecord = sliceRange(starts, relOff, recSize);
        convertSegmentFixups(file, segments[i], segRecord, info.imports_count);
    }

    const cpu_subtype_t arm64eSub = static_cast<cpu_subtype_t>(CPU_SUBTYPE_ARM64E | CPU_SUBTYPE_PTRAUTH_ABI);
    storeVal(file, offsetof(mach_header_64, cpusubtype), arm64eSub);
}

static void
verifyArm64eSlice(ByteSpan file)
{
    const auto hdr = loadVal<mach_header_64>(file);
    check(hdr.magic == MH_MAGIC_64 && hdr.filetype == MH_BUNDLE && hdr.cputype == CPU_TYPE_ARM64,
          "not a 64-bit arm64 MH_BUNDLE");
    const cpu_subtype_t expectedSub = static_cast<cpu_subtype_t>(CPU_SUBTYPE_ARM64E | CPU_SUBTYPE_PTRAUTH_ABI);
    check(hdr.cpusubtype == expectedSub, "cpusubtype is not ARM64E | PTRAUTH_ABI");

    auto cmds = sliceRange(file, sizeof(hdr), hdr.sizeofcmds);
    std::vector<segment_command_64> segments;
    ByteSpan fixups;
    for (uint32_t i = 0; i < hdr.ncmds; ++i) {
        const auto lc = loadVal<load_command>(cmds);
        const auto payload = sliceRange(cmds, 0, lc.cmdsize);
        if (lc.cmd == LC_SEGMENT_64)
            segments.push_back(loadVal<segment_command_64>(payload));
        else if (lc.cmd == LC_DYLD_CHAINED_FIXUPS) {
            const auto link = loadVal<linkedit_data_command>(payload);
            fixups = sliceRange(file, link.dataoff, link.datasize);
        }
        cmds = cmds.subspan(lc.cmdsize);
    }
    check(!fixups.empty(), "missing LC_DYLD_CHAINED_FIXUPS");
    const auto info = loadVal<dyld_chained_fixups_header>(fixups);
    const auto starts = sliceRange(fixups, info.starts_offset, info.imports_offset - info.starts_offset);
    constexpr size_t kSegOffTable = offsetof(dyld_chained_starts_in_image, seg_info_offset);
    const auto segTable = sliceRange(starts, kSegOffTable, segments.size() * sizeof(uint32_t));
    for (size_t i = 0; i < segments.size(); ++i) {
        const uint32_t relOff = loadVal<uint32_t>(segTable, i * sizeof(uint32_t));
        if (relOff == 0)
            continue;
        const uint32_t recSize = loadVal<uint32_t>(starts, relOff);
        auto segRecord = sliceRange(starts, relOff, recSize);
        const uint16_t fmt = loadVal<uint16_t>(segRecord, offsetof(dyld_chained_starts_in_segment, pointer_format));
        check(fmt == DYLD_CHAINED_PTR_ARM64E_USERLAND24,
              "segment pointer_format is not DYLD_CHAINED_PTR_ARM64E_USERLAND24");
    }
}

static std::vector<std::byte>
readFile(const std::string &path)
{
    std::ifstream in(path, std::ios::binary | std::ios::ate);
    if (!in)
        throw std::runtime_error("failed to open input file: " + path);
    const auto sz = in.tellg();
    check(sz > 0, "input file is empty");
    std::vector<std::byte> buf(static_cast<size_t>(sz));
    in.seekg(0);
    if (!in.read(reinterpret_cast<char *>(buf.data()), sz))
        throw std::runtime_error("failed to read input file: " + path);
    return buf;
}

static void
writeFile(const std::string &path, ByteSpan data)
{
    std::ofstream out(path, std::ios::binary | std::ios::trunc);
    if (!out || !out.write(reinterpret_cast<const char *>(data.data()),
                           static_cast<std::streamsize>(data.size()))) {
        throw std::runtime_error("failed to write output file: " + path);
    }
}

} // namespace kido::packaging

int
main(int argc, char **argv)
{
    try {
        if (argc == 3 && std::string(argv[1]) == "--verify") {
            auto buf = kido::packaging::readFile(argv[2]);
            kido::packaging::verifyArm64eSlice(buf);
            return 0;
        }
        if (argc != 3) {
            std::cerr << "usage: kido_arm64e_slice <in-arm64> <out-arm64e>\n"
                      << "       kido_arm64e_slice --verify <in-arm64e>\n";
            return 2;
        }
        auto buf = kido::packaging::readFile(argv[1]);
        kido::packaging::convertArm64ToArm64e(buf);
        kido::packaging::verifyArm64eSlice(buf);
        kido::packaging::writeFile(argv[2], buf);
        return 0;
    } catch (const std::exception &e) {
        std::cerr << "kido_arm64e_slice: " << e.what() << "\n";
        return 1;
    }
}
