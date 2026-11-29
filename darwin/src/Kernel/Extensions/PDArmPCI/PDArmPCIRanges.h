/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef _PDARMPCI_RANGES_H
#define _PDARMPCI_RANGES_H

#ifndef __cplusplus
#include <stdbool.h>
#endif
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#define PD_PCI_MAX_WINDOWS 16u
#define PD_PCI_SPACE_MEM32 2u
#define PD_PCI_SPACE_MEM64 3u
#define PD_PCI_PREF_BIT 0x40000000U
#define PD_PCI_MEM32_LIMIT 0x100000000ULL
#define PD_PCI_U64_MAX (~(uint64_t)0ULL)

typedef enum {
    PD_PCI_WIN_MEM32 = 1,
    PD_PCI_WIN_PREF32 = 2,
    PD_PCI_WIN_MEM64 = 3,
    PD_PCI_WIN_PREF64 = 4
} pd_pci_win_kind_t;

typedef struct {
    pd_pci_win_kind_t kind;
    uint64_t cpu_addr;
    uint64_t size;
} pd_pci_window_t;

static inline uint32_t pd_pci_bswap32(uint32_t v)
{
    return ((v & 0x000000ffU) << 24) |
           ((v & 0x0000ff00U) << 8) |
           ((v & 0x00ff0000U) >> 8) |
           ((v & 0xff000000U) >> 24);
}

static inline uint32_t pd_pci_rd_be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) |
           ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) |
           (uint32_t)p[3];
}

static inline uint64_t pd_pci_rd_be64(const uint8_t *p)
{
    return ((uint64_t)pd_pci_rd_be32(p) << 32) | pd_pci_rd_be32(p + 4);
}

static inline uint32_t pd_pci_rd_le32(const uint8_t *p)
{
    uint32_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline uint64_t pd_pci_rd_le64(const uint8_t *p)
{
    uint64_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline uint32_t pd_pci_decode_cell_u32(uint32_t raw)
{
    return raw > 0xffffU ? pd_pci_bswap32(raw) : raw;
}

static inline bool pd_pci_ranges_is_be(const uint8_t *buf, size_t len, size_t stride)
{
    if (!buf || len < stride || stride < 16)
        return false;
    uint32_t hi_le = pd_pci_rd_le32(buf);
    if ((hi_le & 0x00ffffffU) == 0 && (hi_le & 0xff000000U) != 0)
        return false;
    uint32_t hi_be = pd_pci_rd_be32(buf);
    if ((hi_be & 0x00ffffffU) == 0 && (hi_be & 0xff000000U) != 0)
        return true;
    return false;
}

static inline size_t pd_pci_parse_ranges(const uint8_t *buf,
                                         size_t len,
                                         uint32_t parent_addr_cells,
                                         uint32_t size_cells,
                                         pd_pci_window_t *out,
                                         size_t out_cap)
{
    if (!buf || !out || out_cap == 0)
        return 0;
    if (parent_addr_cells < 1 || parent_addr_cells > 2)
        return 0;
    if (size_cells < 1 || size_cells > 2)
        return 0;

    size_t stride = (size_t)(3u + parent_addr_cells + size_cells) * 4u;
    if (len < stride)
        return 0;

    bool be = pd_pci_ranges_is_be(buf, len, stride);
    size_t count = 0;

    for (size_t at = 0; at + stride <= len && count < out_cap; at += stride) {
        const uint8_t *e = buf + at;
        uint32_t hi;
        uint64_t pci, cpu, size;

        if (be) {
            hi = pd_pci_rd_be32(e);
            pci = pd_pci_rd_be64(e + 4);
            cpu = parent_addr_cells == 1 ? (uint64_t)pd_pci_rd_be32(e + 12)
                                         : pd_pci_rd_be64(e + 12);
            const uint8_t *szp = e + 12 + (size_t)parent_addr_cells * 4u;
            size = size_cells == 1 ? (uint64_t)pd_pci_rd_be32(szp)
                                   : pd_pci_rd_be64(szp);
        } else {
            hi = pd_pci_rd_le32(e);
            pci = pd_pci_rd_le64(e + 4);
            cpu = parent_addr_cells == 1 ? (uint64_t)pd_pci_rd_le32(e + 12)
                                         : pd_pci_rd_le64(e + 12);
            const uint8_t *szp = e + 12 + (size_t)parent_addr_cells * 4u;
            size = size_cells == 1 ? (uint64_t)pd_pci_rd_le32(szp)
                                   : pd_pci_rd_le64(szp);
        }

        uint32_t space = (hi >> 24) & 3u;
        bool pref = (hi & PD_PCI_PREF_BIT) != 0;

        if (pci != cpu || size == 0 || size > PD_PCI_U64_MAX - cpu)
            continue;

        if (space == PD_PCI_SPACE_MEM32) {
            if (cpu > PD_PCI_MEM32_LIMIT || size > PD_PCI_MEM32_LIMIT - cpu)
                continue;
            out[count].kind = pref ? PD_PCI_WIN_PREF32 : PD_PCI_WIN_MEM32;
            out[count].cpu_addr = cpu;
            out[count].size = size;
            count++;
        } else if (space == PD_PCI_SPACE_MEM64) {
            out[count].kind = pref ? PD_PCI_WIN_PREF64 : PD_PCI_WIN_MEM64;
            out[count].cpu_addr = cpu;
            out[count].size = size;
            count++;
        }
    }

    return count;
}

#endif
