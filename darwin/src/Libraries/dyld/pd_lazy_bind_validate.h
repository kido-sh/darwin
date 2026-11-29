/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef PD_LAZY_BIND_VALIDATE_H
#define PD_LAZY_BIND_VALIDATE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum {
    kLazyBindPtrSize  = sizeof(uintptr_t),
    kLazyBindMaxShift = 63,
    kLazyBindOpMask   = 0xF0,
    kLazyBindImmMask  = 0x0F,
    kLazyOpDone       = 0x00,
    kLazyOpDylibImm   = 0x10,
    kLazyOpDylibUleb  = 0x20,
    kLazyOpDylibSpec  = 0x30,
    kLazyOpSymbol     = 0x40,
    kLazyOpTypeImm    = 0x50,
    kLazyOpAddend     = 0x60,
    kLazyOpSegOff     = 0x70,
    kLazyOpAddAddr    = 0x80,
    kLazyOpDoBind     = 0x90,
    kLazyTypePtr      = 1,
};

typedef struct {
    uint8_t segIndex;
    uintptr_t segOffset;
    int ordinal;
    uint8_t symFlags;
    const char *symName;
    bool doneAfterBind;
} pd_lazy_bind_entry_t;

/* Clamp __LINKEDIT file size to page-aligned mapped vmSize (0 if unmapped). */
static inline uint64_t
pd_linkedit_mapped_size(uint64_t fileSize, uint64_t vmSize, uint64_t pageSize)
{
    if (vmSize == 0)
        return 0;
    uint64_t mapped = vmSize;
    if (pageSize > 1U) {
        uint64_t mask = pageSize - 1U;
        if (mapped > UINT64_MAX - mask)
            mapped = UINT64_MAX;
        else
            mapped = (mapped + mask) & ~mask;
    }
    return (fileSize < mapped) ? fileSize : mapped;
}

/* Validate a positive library ordinal without 32-bit truncation. */
static inline bool
pd_ordinal_valid(int64_t ordinal, uint32_t libCount)
{
    return ordinal > 0 && ordinal <= INT32_MAX &&
           (uint64_t)ordinal <= (uint64_t)libCount;
}

/* Validate a LINKEDIT subrange [subOff, subOff + subSize) against [leOff, leEnd). */
static inline bool
pd_linkedit_range_valid(uint32_t subOff, uint32_t subSize,
                        uint64_t leOff, uint64_t leSize)
{
    if (subSize == 0)
        return true;
    if ((subSize & 0x80000000U) != 0)
        return false;
    if ((uint64_t)subOff < leOff)
        return false;
    if ((uint64_t)subSize > leSize)
        return false;
    uint64_t relOff = (uint64_t)subOff - leOff;
    return relOff <= leSize - (uint64_t)subSize;
}

/* Validate a pointer-sized write at offset inside a writable segment. */
static inline bool
pd_lazy_target_valid(bool segWritable, uintptr_t segSize, uintptr_t segOffset)
{
    if (!segWritable)
        return false;
    if (segSize < kLazyBindPtrSize)
        return false;
    return segOffset <= segSize - kLazyBindPtrSize;
}

/* Validate a pointer-sized write at runtime address inside [segStart, segEnd). */
static inline bool
pd_lazy_addr_valid(bool segWritable, uintptr_t segStart, uintptr_t segEnd,
                   uintptr_t addr)
{
    if (!segWritable)
        return false;
    if (segEnd < segStart || (segEnd - segStart) < kLazyBindPtrSize)
        return false;
    return addr >= segStart && addr <= segEnd - kLazyBindPtrSize;
}

static inline bool
pd_read_uleb128_checked(const uint8_t **pp, const uint8_t *end, uint64_t *out)
{
    const uint8_t *p = *pp;
    uint64_t result = 0;
    unsigned shift = 0;

    for (;;) {
        if (p >= end)
            return false;
        uint8_t byte = *p++;
        uint64_t slice = (uint64_t)(byte & 0x7FU);
        if (shift > kLazyBindMaxShift || (shift == kLazyBindMaxShift && slice > 1U))
            return false;
        result |= (slice << shift);
        if ((byte & 0x80U) == 0) {
            *pp = p;
            *out = result;
            return true;
        }
        shift += 7U;
    }
}

static inline bool
pd_read_sleb128_checked(const uint8_t **pp, const uint8_t *end, int64_t *out)
{
    const uint8_t *p = *pp;
    uint64_t result = 0;
    unsigned bit = 0;
    uint8_t byte = 0;

    do {
        if (p >= end || bit >= 64U)
            return false;
        byte = *p++;
        uint8_t low = byte & 0x7FU;
        if (bit == 63U && low != 0U && low != 0x7FU)
            return false;
        result |= ((uint64_t)low) << bit;
        bit += 7U;
    } while ((byte & 0x80U) != 0U);

    if (((byte & 0x40U) != 0U) && (bit < 64U))
        result |= (~0ULL) << bit;
    *pp = p;
    *out = (int64_t)result;
    return true;
}

/*
 * Bounds-checked decoder for a single LC_DYLD_INFO_ONLY lazy bind entry.
 * Rejects truncated ULEBs, unterminated symbol names, missing state before
 * DO_BIND, DONE before DO_BIND, and end-of-buffer overreads.
 */
static inline bool
pd_decode_lazy_bind_entry(uint32_t *ioOffset,
                          const uint8_t *start,
                          const uint8_t *end,
                          pd_lazy_bind_entry_t *out)
{
    if (ioOffset == NULL || start == NULL || end == NULL || out == NULL)
        return false;
    if (end < start)
        return false;
    size_t total = (size_t)(end - start);
    if ((size_t)(*ioOffset) >= total)
        return false;

    const uint8_t *p = start + *ioOffset;
    bool hasSeg = false;
    bool hasSym = false;
    bool hasOrd = false;
    uint8_t segIndex = 0;
    uintptr_t segOffset = 0;
    int ordinal = 0;
    uint8_t symFlags = 0;
    const char *symName = NULL;
    uint8_t bindType = kLazyTypePtr;

    while (p < end) {
        uint8_t byte = *p++;
        uint8_t imm = byte & kLazyBindImmMask;
        uint8_t op = byte & kLazyBindOpMask;

        switch (op) {
            case kLazyOpDone:
                return false;
            case kLazyOpDylibImm:
                ordinal = (int)imm;
                hasOrd = true;
                break;
            case kLazyOpDylibUleb: {
                uint64_t val = 0;
                if (!pd_read_uleb128_checked(&p, end, &val) || val > INT32_MAX)
                    return false;
                ordinal = (int)val;
                hasOrd = true;
                break;
            }
            case kLazyOpDylibSpec:
                if (imm == 0) {
                    ordinal = 0;
                } else {
                    int8_t sext = (int8_t)(kLazyBindOpMask | imm);
                    ordinal = (int)sext;
                }
                hasOrd = true;
                break;
            case kLazyOpSymbol:
                symName = (const char *)p;
                symFlags = imm;
                while (p < end && *p != '\0')
                    ++p;
                if (p >= end)
                    return false;
                ++p;
                hasSym = true;
                break;
            case kLazyOpTypeImm:
                bindType = imm;
                break;
            case kLazyOpSegOff: {
                uint64_t val = 0;
                if (!pd_read_uleb128_checked(&p, end, &val))
                    return false;
                segIndex = imm;
                segOffset = (uintptr_t)val;
                hasSeg = true;
                break;
            }
            case kLazyOpDoBind:
                if (!hasSeg || !hasSym || !hasOrd || bindType != kLazyTypePtr)
                    return false;
                out->segIndex = segIndex;
                out->segOffset = segOffset;
                out->ordinal = ordinal;
                out->symFlags = symFlags;
                out->symName = symName;
                out->doneAfterBind = (p >= end) || ((*p & kLazyBindOpMask) == kLazyOpDone);
                *ioOffset = (uint32_t)(p - start);
                return true;
            default:
                return false;
        }
    }
    return false;
}

#endif /* PD_LAZY_BIND_VALIDATE_H */
