/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "../../darwin/src/Libraries/dyld/pd_lazy_bind_validate.h"

static void
test_linkedit_ranges(void)
{
    assert(pd_linkedit_range_valid(0, 0, 0x10000, 0x4000));
    assert(pd_linkedit_range_valid(0x10000, 0x100, 0x10000, 0x4000));
    assert(pd_linkedit_range_valid(0x13F00, 0x100, 0x10000, 0x4000));

    /* Underrun and overrun */
    assert(!pd_linkedit_range_valid(0x0FFFC, 0x10, 0x10000, 0x4000));
    assert(!pd_linkedit_range_valid(0x13F01, 0x100, 0x10000, 0x4000));
    assert(!pd_linkedit_range_valid(0x10000, 0x4001, 0x10000, 0x4000));

    /* Integer overflow / high-bit size */
    assert(!pd_linkedit_range_valid(0xFFFFFF00U, 0x200U, 0x10000, 0x4000));
    assert(!pd_linkedit_range_valid(0x10000, 0x80000000U, 0x10000, 0x90000000ULL));
    assert(!pd_linkedit_range_valid(0x10000, 0xFFFFFFFFU, 0x10000, 0x4000));
}

static void
test_segment_targets(void)
{
    assert(pd_lazy_target_valid(true, 0x1000, 0));
    assert(pd_lazy_target_valid(true, 0x1000, 0x1000 - sizeof(uintptr_t)));

    /* Non-writable __TEXT or __DATA_CONST rejected */
    assert(!pd_lazy_target_valid(false, 0x1000, 0));
    /* Partial pointer overwrite at end of segment rejected */
    assert(!pd_lazy_target_valid(true, 0x1000, 0x1000 - sizeof(uintptr_t) + 1));
    assert(!pd_lazy_target_valid(true, 0x1000, 0x1000));
    /* Segment smaller than a pointer rejected */
    assert(!pd_lazy_target_valid(true, sizeof(uintptr_t) - 1, 0));

    uintptr_t base = 0x100000000ULL;
    uintptr_t end = base + 0x4000;
    assert(pd_lazy_addr_valid(true, base, end, base));
    assert(pd_lazy_addr_valid(true, base, end, end - sizeof(uintptr_t)));
    assert(!pd_lazy_addr_valid(false, base, end, base));
    assert(!pd_lazy_addr_valid(true, base, end, base - 8));
    assert(!pd_lazy_addr_valid(true, base, end, end - sizeof(uintptr_t) + 4));
    assert(!pd_lazy_addr_valid(true, end, base, base));
}

static void
test_lazy_bind_decoder(void)
{
    /* Valid two-entry lazy bind stream (strong + weak_import) */
    const uint8_t stream[] = {
        /* Entry 0: seg 3, off 0x10, ordinal 2, symbol "_foo", DO_BIND, DONE */
        (uint8_t)(kLazyOpSegOff | 3), 0x10,
        (uint8_t)(kLazyOpDylibImm | 2),
        (uint8_t)(kLazyOpSymbol | 0x00), '_', 'f', 'o', 'o', '\0',
        kLazyOpDoBind,
        kLazyOpDone,
        /* Entry 1: seg 3, off 0x18, ordinal 17 (ULEB), weak symbol "_bar", DO_BIND */
        (uint8_t)(kLazyOpSegOff | 3), 0x18,
        kLazyOpDylibUleb, 17,
        (uint8_t)(kLazyOpSymbol | 0x01), '_', 'b', 'a', 'r', '\0',
        kLazyOpDoBind,
    };

    pd_lazy_bind_entry_t e;
    uint32_t off = 0;
    assert(pd_decode_lazy_bind_entry(&off, stream, stream + sizeof(stream), &e));
    assert(e.segIndex == 3);
    assert(e.segOffset == 0x10);
    assert(e.ordinal == 2);
    assert(e.symFlags == 0x00);
    assert(strcmp(e.symName, "_foo") == 0);
    assert(e.doneAfterBind == true);

    /* Advance past DONE to Entry 1 (terminates at exact end of buffer without OOB read) */
    assert(stream[off] == kLazyOpDone);
    off++;
    assert(pd_decode_lazy_bind_entry(&off, stream, stream + sizeof(stream), &e));
    assert(e.segIndex == 3);
    assert(e.segOffset == 0x18);
    assert(e.ordinal == 17);
    assert(e.symFlags == 0x01);
    assert(strcmp(e.symName, "_bar") == 0);
    assert(e.doneAfterBind == true);
    assert(off == sizeof(stream));

    /* Offset at or past end rejected */
    assert(!pd_decode_lazy_bind_entry(&off, stream, stream + sizeof(stream), &e));

    /* Unterminated symbol name rejected without OOB read */
    const uint8_t unterminated[] = {
        (uint8_t)(kLazyOpSegOff | 3), 0x00,
        (uint8_t)(kLazyOpDylibImm | 1),
        (uint8_t)(kLazyOpSymbol | 0x00), '_', 'b', 'a', 'd',
    };
    off = 0;
    assert(!pd_decode_lazy_bind_entry(&off, unterminated, unterminated + sizeof(unterminated), &e));

    /* DONE before DO_BIND rejected (no uninitialized output) */
    const uint8_t doneOnly[] = { kLazyOpDone };
    off = 0;
    assert(!pd_decode_lazy_bind_entry(&off, doneOnly, doneOnly + sizeof(doneOnly), &e));

    /* Missing segment before DO_BIND rejected */
    const uint8_t noSeg[] = {
        (uint8_t)(kLazyOpDylibImm | 1),
        (uint8_t)(kLazyOpSymbol | 0x00), '_', 'x', '\0',
        kLazyOpDoBind,
    };
    off = 0;
    assert(!pd_decode_lazy_bind_entry(&off, noSeg, noSeg + sizeof(noSeg), &e));

    /* Invalid bind type rejected */
    const uint8_t badType[] = {
        (uint8_t)(kLazyOpSegOff | 3), 0x00,
        (uint8_t)(kLazyOpDylibImm | 1),
        (uint8_t)(kLazyOpTypeImm | 3),
        (uint8_t)(kLazyOpSymbol | 0x00), '_', 'x', '\0',
        kLazyOpDoBind,
    };
    off = 0;
    assert(!pd_decode_lazy_bind_entry(&off, badType, badType + sizeof(badType), &e));

    /* Truncated ULEB128 rejected */
    const uint8_t truncUleb[] = {
        (uint8_t)(kLazyOpSegOff | 3), 0x80,
    };
    off = 0;
    assert(!pd_decode_lazy_bind_entry(&off, truncUleb, truncUleb + sizeof(truncUleb), &e));

    /* Oversized ULEB128 (> 64-bit shift overflow) rejected */
    const uint8_t hugeUleb[] = {
        (uint8_t)(kLazyOpSegOff | 3),
        0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x02,
    };
    off = 0;
    assert(!pd_decode_lazy_bind_entry(&off, hugeUleb, hugeUleb + sizeof(hugeUleb), &e));

    /* Special negative dylib ordinal (-1 = SELF, -2 = MAIN, -3 = FLAT) */
    const uint8_t specOrd[] = {
        (uint8_t)(kLazyOpSegOff | 2), 0x08,
        (uint8_t)(kLazyOpDylibSpec | 0x0E), /* -2 */
        (uint8_t)(kLazyOpSymbol | 0x00), '_', 'm', '\0',
        kLazyOpDoBind,
        kLazyOpDone,
    };
    off = 0;
    assert(pd_decode_lazy_bind_entry(&off, specOrd, specOrd + sizeof(specOrd), &e));
    assert(e.ordinal == -2);
    assert(e.segIndex == 2 && e.segOffset == 0x08);
    assert(strcmp(e.symName, "_m") == 0);
}

int
main(void)
{
    test_linkedit_ranges();
    test_segment_targets();
    test_lazy_bind_decoder();
    printf("t_lazy_bind_bounds: PASS\n");
    return 0;
}
