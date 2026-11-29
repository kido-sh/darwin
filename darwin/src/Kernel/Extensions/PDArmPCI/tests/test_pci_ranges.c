/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "fdt_board.h"
#include "PDArmPCIRanges.h"

#define FDT_MAGIC 0xd00dfeedU
#define FDT_BEGIN_NODE 1U
#define FDT_END_NODE 2U
#define FDT_PROP 3U
#define FDT_END 9U

typedef struct {
    uint8_t sbuf[4096];
    uint32_t slen;
    char strbuf[1024];
    uint32_t strlen_;
} fdt_builder_t;

static void fb_be32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

static void fb_push32(fdt_builder_t *b, uint32_t v)
{
    assert(b->slen + 4 <= sizeof(b->sbuf));
    fb_be32(b->sbuf + b->slen, v);
    b->slen += 4;
}

static uint32_t fb_intern(fdt_builder_t *b, const char *s)
{
    size_t n = strlen(s) + 1;
    uint32_t off = b->strlen_;
    assert(off + n <= sizeof(b->strbuf));
    memcpy(b->strbuf + off, s, n);
    b->strlen_ += (uint32_t)n;
    return off;
}

static void fb_begin(fdt_builder_t *b, const char *name)
{
    fb_push32(b, FDT_BEGIN_NODE);
    size_t n = strlen(name) + 1;
    size_t padded = (n + 3u) & ~3u;
    assert(b->slen + padded <= sizeof(b->sbuf));
    memset(b->sbuf + b->slen, 0, padded);
    memcpy(b->sbuf + b->slen, name, n);
    b->slen += (uint32_t)padded;
}

static void fb_end(fdt_builder_t *b)
{
    fb_push32(b, FDT_END_NODE);
}

static void fb_prop(fdt_builder_t *b, const char *name, const void *val, uint32_t len)
{
    uint32_t noff = fb_intern(b, name);
    fb_push32(b, FDT_PROP);
    fb_push32(b, len);
    fb_push32(b, noff);
    uint32_t padded = (len + 3u) & ~3u;
    assert(b->slen + padded <= sizeof(b->sbuf));
    memset(b->sbuf + b->slen, 0, padded);
    if (len > 0)
        memcpy(b->sbuf + b->slen, val, len);
    b->slen += padded;
}

static void fb_prop_u32(fdt_builder_t *b, const char *name, uint32_t v)
{
    uint8_t tmp[4];
    fb_be32(tmp, v);
    fb_prop(b, name, tmp, 4);
}

static void fb_prop_str(fdt_builder_t *b, const char *name, const char *s)
{
    fb_prop(b, name, s, (uint32_t)strlen(s) + 1);
}

static void fb_prop_u32s(fdt_builder_t *b, const char *name, const uint32_t *vals, size_t count)
{
    uint8_t tmp[256];
    assert(count * 4 <= sizeof(tmp));
    for (size_t i = 0; i < count; i++)
        fb_be32(tmp + i * 4, vals[i]);
    fb_prop(b, name, tmp, (uint32_t)(count * 4));
}

static uint32_t fb_finish(fdt_builder_t *b, uint8_t *out, size_t out_cap)
{
    fb_push32(b, FDT_END);
    uint32_t hdr_size = 40;
    uint32_t rsv_size = 16;
    uint32_t off_struct = hdr_size + rsv_size;
    uint32_t off_strings = off_struct + b->slen;
    uint32_t total = off_strings + b->strlen_;
    assert(total <= out_cap);
    memset(out, 0, total);
    fb_be32(out + 0, FDT_MAGIC);
    fb_be32(out + 4, total);
    fb_be32(out + 8, off_struct);
    fb_be32(out + 12, off_strings);
    fb_be32(out + 16, hdr_size);
    fb_be32(out + 20, 17);
    fb_be32(out + 24, 16);
    fb_be32(out + 32, b->strlen_);
    fb_be32(out + 36, b->slen);
    memcpy(out + off_struct, b->sbuf, b->slen);
    memcpy(out + off_strings, b->strbuf, b->strlen_);
    return total;
}

static size_t pack_le_ranges(const FdtBoard *board, uint8_t *out, size_t out_cap)
{
    assert(board->pci_range_count * 28u <= out_cap);
    for (uint32_t i = 0; i < board->pci_range_count; i++) {
        uint8_t *dst = out + i * 28u;
        memcpy(dst + 0, &board->pci_ranges[i].hi, 4);
        memcpy(dst + 4, &board->pci_ranges[i].pci_addr, 8);
        memcpy(dst + 12, &board->pci_ranges[i].cpu_addr, 8);
        memcpy(dst + 20, &board->pci_ranges[i].size, 8);
    }
    return (size_t)board->pci_range_count * 28u;
}

static void build_kvm_fdt(uint8_t *dtb,
                          size_t dtb_cap,
                          uint64_t ecam_base,
                          uint64_t ecam_size,
                          uint32_t max_bus,
                          uint64_t mmio64_base,
                          uint64_t mmio64_size)
{
    fdt_builder_t b;
    memset(&b, 0, sizeof(b));

    fb_begin(&b, "");
    fb_prop_u32(&b, "#address-cells", 2);
    fb_prop_u32(&b, "#size-cells", 2);
    fb_prop_str(&b, "compatible", "linux,dummy-virt");

    fb_begin(&b, "pcie@10000000");
    fb_prop_str(&b, "compatible", "pci-host-ecam-generic");
    fb_prop_str(&b, "device_type", "pci");
    fb_prop_u32(&b, "#address-cells", 3);
    fb_prop_u32(&b, "#size-cells", 2);
    uint32_t bus_range[2] = { 0, max_bus };
    fb_prop_u32s(&b, "bus-range", bus_range, 2);
    uint32_t reg[4] = {
        (uint32_t)(ecam_base >> 32), (uint32_t)ecam_base,
        (uint32_t)(ecam_size >> 32), (uint32_t)ecam_size
    };
    fb_prop_u32s(&b, "reg", reg, 4);

    uint32_t ranges[14];
    size_t ncells = 0;
    ranges[ncells++] = 0x02000000U;
    ranges[ncells++] = 0;
    ranges[ncells++] = 0x10000000U;
    ranges[ncells++] = 0;
    ranges[ncells++] = 0x10000000U;
    ranges[ncells++] = 0;
    ranges[ncells++] = 0x2eff0000U;
    if (mmio64_size > 0) {
        ranges[ncells++] = 0x43000000U;
        ranges[ncells++] = (uint32_t)(mmio64_base >> 32);
        ranges[ncells++] = (uint32_t)mmio64_base;
        ranges[ncells++] = (uint32_t)(mmio64_base >> 32);
        ranges[ncells++] = (uint32_t)mmio64_base;
        ranges[ncells++] = (uint32_t)(mmio64_size >> 32);
        ranges[ncells++] = (uint32_t)mmio64_size;
    }
    fb_prop_u32s(&b, "ranges", ranges, ncells);
    fb_end(&b);
    fb_end(&b);
    fb_finish(&b, dtb, dtb_cap);
}

static void test_ipa_case(const char *label,
                          uint64_t ecam_base,
                          uint64_t ecam_size,
                          uint32_t max_bus,
                          uint64_t mmio64_base,
                          uint64_t mmio64_size)
{
    uint8_t dtb[8192];
    build_kvm_fdt(dtb, sizeof(dtb), ecam_base, ecam_size, max_bus, mmio64_base, mmio64_size);

    assert(fdt_board_parse(dtb));
    assert(g_board.from_fdt);
    assert(g_board.is_qemu_virt);
    assert(g_board.has_pci_ecam);
    assert(g_board.pci_ecam_base == ecam_base);
    assert(g_board.pci_ecam_size == ecam_size);
    assert(g_board.has_pci_bus_range);
    assert(g_board.pci_bus_start == 0);
    assert(g_board.pci_bus_end == max_bus);

    uint8_t packed[FDT_MAX_PCI_RANGES * 28u];
    size_t packed_len = pack_le_ranges(&g_board, packed, sizeof(packed));

    pd_pci_window_t wins[PD_PCI_MAX_WINDOWS];
    size_t n = pd_pci_parse_ranges(packed, packed_len, 2, 2, wins, PD_PCI_MAX_WINDOWS);
    if (mmio64_size == 0) {
        assert(g_board.pci_range_count == 1);
        assert(n == 1);
        assert(wins[0].kind == PD_PCI_WIN_MEM32);
        assert(wins[0].cpu_addr == 0x10000000ULL);
        assert(wins[0].size == 0x2eff0000ULL);
    } else {
        assert(g_board.pci_range_count == 2);
        assert(n == 2);
        assert(wins[0].kind == PD_PCI_WIN_MEM32);
        assert(wins[0].cpu_addr == 0x10000000ULL);
        assert(wins[0].size == 0x2eff0000ULL);
        assert(wins[1].kind == PD_PCI_WIN_PREF64);
        assert(wins[1].cpu_addr == mmio64_base);
        assert(wins[1].size == mmio64_size);
    }
    printf("PASS %s: ecam=0x%llx+0x%llx mmio64=0x%llx+0x%llx\n",
           label,
           (unsigned long long)ecam_base,
           (unsigned long long)ecam_size,
           (unsigned long long)mmio64_base,
           (unsigned long long)mmio64_size);
}

static void test_raw_be_and_edge_cases(void)
{
    /* Raw big-endian FDT ranges (e.g. unswapped loader) with 42-bit 1 TiB + 2 TiB window. */
    uint32_t raw_cells[21] = {
        /* I/O space: ignored */
        0x01000000U, 0, 0, 0, 0x3eff0000U, 0, 0x10000U,
        /* 32-bit MMIO */
        0x02000000U, 0, 0x10000000U, 0, 0x10000000U, 0, 0x2eff0000U,
        /* 64-bit pref at 1 TiB + 2 TiB */
        0x43000000U, 0x100U, 0, 0x100U, 0, 0x200U, 0
    };
    uint8_t be_buf[sizeof(raw_cells)];
    for (size_t i = 0; i < 21; i++)
        fb_be32(be_buf + i * 4, raw_cells[i]);

    pd_pci_window_t wins[PD_PCI_MAX_WINDOWS];
    size_t n = pd_pci_parse_ranges(be_buf, sizeof(be_buf), 2, 2, wins, PD_PCI_MAX_WINDOWS);
    assert(n == 2);
    assert(wins[0].kind == PD_PCI_WIN_MEM32);
    assert(wins[0].cpu_addr == 0x10000000ULL);
    assert(wins[0].size == 0x2eff0000ULL);
    assert(wins[1].kind == PD_PCI_WIN_PREF64);
    assert(wins[1].cpu_addr == (1ULL << 40));
    assert(wins[1].size == (2ULL << 40));

    /* Swapped cell helper */
    assert(pd_pci_decode_cell_u32(2u) == 2u);
    assert(pd_pci_decode_cell_u32(0x02000000u) == 2u);
    assert(pd_pci_decode_cell_u32(0x01000000u) == 1u);

    /* Overflow, zero-size, and non-1:1 windows must be rejected cleanly. */
    uint8_t bad[3 * 28];
    uint32_t hi = 0x43000000U;
    uint64_t a0 = 0xffffffffffff0000ULL, s0 = 0x20000ULL;
    memcpy(bad + 0, &hi, 4);
    memcpy(bad + 4, &a0, 8);
    memcpy(bad + 12, &a0, 8);
    memcpy(bad + 20, &s0, 8);

    uint64_t a1 = 0x8000000000ULL, s1 = 0;
    memcpy(bad + 28, &hi, 4);
    memcpy(bad + 32, &a1, 8);
    memcpy(bad + 40, &a1, 8);
    memcpy(bad + 48, &s1, 8);

    uint64_t p2 = 0x8000000000ULL, c2 = 0x9000000000ULL, s2 = 0x80000000ULL;
    memcpy(bad + 56, &hi, 4);
    memcpy(bad + 60, &p2, 8);
    memcpy(bad + 68, &c2, 8);
    memcpy(bad + 76, &s2, 8);

    assert(pd_pci_parse_ranges(bad, sizeof(bad), 2, 2, wins, PD_PCI_MAX_WINDOWS) == 0);
    assert(pd_pci_parse_ranges(NULL, 0, 2, 2, wins, PD_PCI_MAX_WINDOWS) == 0);
    assert(pd_pci_parse_ranges(be_buf, sizeof(be_buf), 3, 2, wins, PD_PCI_MAX_WINDOWS) == 0);

    /* 1-cell parent_addr_cells and 1-cell size_cells (32-bit host bridge) */
    uint8_t small[20];
    uint32_t hi32 = 0x02000000U;
    uint64_t pci32 = 0x50000000ULL;
    uint32_t cpu32 = 0x50000000U;
    uint32_t sz32 = 0x10000000U;
    memcpy(small + 0, &hi32, 4);
    memcpy(small + 4, &pci32, 8);
    memcpy(small + 12, &cpu32, 4);
    memcpy(small + 16, &sz32, 4);
    n = pd_pci_parse_ranges(small, sizeof(small), 1, 1, wins, PD_PCI_MAX_WINDOWS);
    assert(n == 1);
    assert(wins[0].kind == PD_PCI_WIN_MEM32);
    assert(wins[0].cpu_addr == 0x50000000ULL);
    assert(wins[0].size == 0x10000000ULL);

    printf("PASS raw_be_and_edge_cases\n");
}

static void test_disabled_pci_and_non_pref_mem64(void)
{
    fdt_builder_t b;
    uint8_t dtb[4096];
    memset(&b, 0, sizeof(b));

    fb_begin(&b, "");
    fb_prop_u32(&b, "#address-cells", 2);
    fb_prop_u32(&b, "#size-cells", 2);
    fb_prop_str(&b, "compatible", "linux,dummy-virt");

    /* Disabled PCI node must be ignored */
    fb_begin(&b, "pcie@bad");
    fb_prop_str(&b, "compatible", "pci-host-ecam-generic");
    fb_prop_str(&b, "status", "disabled");
    fb_prop_u32(&b, "#address-cells", 3);
    fb_prop_u32(&b, "#size-cells", 2);
    fb_end(&b);

    /* Active PCI node with non-prefetchable 64-bit MMIO window */
    fb_begin(&b, "pcie@4010000000");
    fb_prop_str(&b, "compatible", "pci-host-ecam-generic");
    fb_prop_str(&b, "status", "okay");
    fb_prop_u32(&b, "#address-cells", 3);
    fb_prop_u32(&b, "#size-cells", 2);
    uint32_t reg[4] = { 0x40U, 0x10000000U, 0, 0x10000000U };
    fb_prop_u32s(&b, "reg", reg, 4);
    uint32_t ranges[7] = {
        0x03000000U, 0x80U, 0, 0x80U, 0, 0, 0x80000000U
    };
    fb_prop_u32s(&b, "ranges", ranges, 7);
    fb_end(&b);
    fb_end(&b);
    fb_finish(&b, dtb, sizeof(dtb));

    assert(fdt_board_parse(dtb));
    assert(g_board.has_pci_ecam);
    assert(g_board.pci_ecam_base == 0x4010000000ULL);
    assert(g_board.pci_range_count == 1);

    uint8_t packed[28];
    size_t plen = pack_le_ranges(&g_board, packed, sizeof(packed));
    pd_pci_window_t wins[PD_PCI_MAX_WINDOWS];
    size_t n = pd_pci_parse_ranges(packed, plen, 2, 2, wins, PD_PCI_MAX_WINDOWS);
    assert(n == 1);
    assert(wins[0].kind == PD_PCI_WIN_MEM64);
    assert(wins[0].cpu_addr == 0x8000000000ULL);
    assert(wins[0].size == 0x80000000ULL);

    printf("PASS disabled_pci_and_non_pref_mem64\n");
}

int main(void)
{
    /* 36-bit IPA (low ECAM, 32-bit MMIO only) */
    test_ipa_case("36-bit-ipa", 0x3f000000ULL, 0x01000000ULL, 15, 0, 0);
    /* 40-bit IPA: 0x80_0000_0000 + 2 GiB and 256 GiB */
    test_ipa_case("40-bit-ipa-2gib", 0x4010000000ULL, 0x10000000ULL, 255,
                  0x8000000000ULL, 2ULL << 30);
    test_ipa_case("40-bit-ipa-256gib", 0x4010000000ULL, 0x10000000ULL, 255,
                  0x8000000000ULL, 256ULL << 30);
    /* 42-bit IPA: both 1 TiB + 2 TiB, 1 TiB + 2 GiB, and compat 512 GiB + 512 GiB */
    test_ipa_case("42-bit-ipa-1tib-2gib", 0x4010000000ULL, 0x10000000ULL, 255,
                  1ULL << 40, 2ULL << 30);
    test_ipa_case("42-bit-ipa-1tib-2tib", 0x4010000000ULL, 0x10000000ULL, 255,
                  1ULL << 40, 2ULL << 40);
    test_ipa_case("42-bit-ipa-compat-512gib", 0x4010000000ULL, 0x10000000ULL, 255,
                  0x8000000000ULL, 512ULL << 30);
    /* 44-bit IPA: 2 TiB + 4 TiB */
    test_ipa_case("44-bit-ipa-2tib-4tib", 0x4010000000ULL, 0x10000000ULL, 255,
                  2ULL << 40, 4ULL << 40);
    /* 48-bit IPA: 4 TiB + 8 TiB */
    test_ipa_case("48-bit-ipa-4tib-8tib", 0x4010000000ULL, 0x10000000ULL, 255,
                  4ULL << 40, 8ULL << 40);

    test_raw_be_and_edge_cases();
    test_disabled_pci_and_non_pref_mem64();
    printf("ALL PDArmPCI + loader FDT PCI range tests PASSED\n");
    return 0;
}
