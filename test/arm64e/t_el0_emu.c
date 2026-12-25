/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */

#include <inttypes.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../../darwin/src/Kernel/xnu/osfmk/arm64/arm64_el0_emu.h"

static uint64_t g_checks = 0;
static uint64_t g_fails = 0;

static void
fail_msg(const char *file, int line, const char *msg)
{
	fprintf(stderr, "FAIL %s:%d: %s\n", file, line, msg);
	g_fails++;
	if (g_fails >= 32) {
		fprintf(stderr, "aborting after 32 failures\n");
		exit(1);
	}
}

#define EXPECT(cond) do { \
	g_checks++; \
	if (!(cond)) { \
		fail_msg(__FILE__, __LINE__, #cond); \
	} \
} while (0)

/* Deterministic xorshift64* PRNG */
static uint64_t g_rng = 0x9E3779B97F4A7C15ULL;

static uint64_t
rng_u64(void)
{
	uint64_t x = g_rng;
	x ^= x >> 12;
	x ^= x << 25;
	x ^= x >> 27;
	g_rng = x;
	return x * 0x2545F4914F6CDD1DULL;
}

static uint32_t
rng_u32(void)
{
	return (uint32_t)(rng_u64() >> 32);
}

/* Standalone emulator state bundle */
typedef struct test_vm {
	uint64_t x[29];
	uint64_t fp;
	uint64_t lr;
	uint64_t sp;
	uint32_t cpsr;
	uint64_t q[32][2];
	uint32_t fpcr;
	uint32_t fpsr;
	uint8_t  dit;
	arm64_el0_emu_state_t st;
} test_vm_t;

static void
vm_init(test_vm_t *vm)
{
	memset(vm, 0, sizeof(*vm));
	vm->st.x = vm->x;
	vm->st.fp = &vm->fp;
	vm->st.lr = &vm->lr;
	vm->st.sp = &vm->sp;
	vm->st.cpsr = &vm->cpsr;
	vm->st.qregs = vm->q;
	vm->st.fpcr = &vm->fpcr;
	vm->st.fpsr = &vm->fpsr;
	vm->st.dit = &vm->dit;
	vm->st.written_gpr = -1;
}

/* ============================================================================
 * 1. FEAT_FRINTTS Differential Testing vs Real Hardware
 * ============================================================================ */

static void
hw_exec_frintts(uint32_t op_idx, uint32_t form, const uint64_t in_q[2],
    uint32_t fpcr, uint64_t out_q[2], uint32_t *fpsr_out)
{
	/* op_idx: 0=32z, 1=32x, 2=64z, 3=64x
	 * form:   0=scalar S, 1=scalar D, 2=v.2s, 3=v.4s, 4=v.2d
	 */
	uint32_t sel = form * 4U + op_idx;
	uint64_t old_fpcr = 0, fpsr = 0;
	uint64_t sentinel[2] = { 0xAAAAAAAAAAAAAAAAULL, 0xBBBBBBBBBBBBBBBBULL };

	__asm__ volatile(
		"mrs %[old], fpcr\n"
		"msr fpcr, %[fpcr]\n"
		"msr fpsr, xzr\n"
		"ldr q0, [%[sent]]\n"
		"ldr q1, [%[in]]\n"
		"adr x9, 1f\n"
		"add x9, x9, %x[sel], lsl #3\n"
		"br x9\n"
		"1:\n"
		"frint32z s0, s1\nb 2f\n"
		"frint32x s0, s1\nb 2f\n"
		"frint64z s0, s1\nb 2f\n"
		"frint64x s0, s1\nb 2f\n"
		"frint32z d0, d1\nb 2f\n"
		"frint32x d0, d1\nb 2f\n"
		"frint64z d0, d1\nb 2f\n"
		"frint64x d0, d1\nb 2f\n"
		"frint32z v0.2s, v1.2s\nb 2f\n"
		"frint32x v0.2s, v1.2s\nb 2f\n"
		"frint64z v0.2s, v1.2s\nb 2f\n"
		"frint64x v0.2s, v1.2s\nb 2f\n"
		"frint32z v0.4s, v1.4s\nb 2f\n"
		"frint32x v0.4s, v1.4s\nb 2f\n"
		"frint64z v0.4s, v1.4s\nb 2f\n"
		"frint64x v0.4s, v1.4s\nb 2f\n"
		"frint32z v0.2d, v1.2d\nb 2f\n"
		"frint32x v0.2d, v1.2d\nb 2f\n"
		"frint64z v0.2d, v1.2d\nb 2f\n"
		"frint64x v0.2d, v1.2d\nb 2f\n"
		"2:\n"
		"str q0, [%[out]]\n"
		"mrs %[fpsr], fpsr\n"
		"msr fpcr, %[old]\n"
		: [fpsr] "=&r"(fpsr), [old] "=&r"(old_fpcr)
		: [in] "r"(in_q), [out] "r"(out_q), [sent] "r"(sentinel),
		  [fpcr] "r"((uint64_t)fpcr), [sel] "r"((uint64_t)sel)
		: "x9", "v0", "v1", "memory"
	);
	*fpsr_out = (uint32_t)fpsr;
}

static uint32_t
enc_frintts(uint32_t op_idx, uint32_t form, uint32_t rn, uint32_t rd)
{
	uint32_t is64 = (op_idx >> 1) & 1U;
	uint32_t exact = op_idx & 1U;
	if (form <= 1U) {
		return 0x1E284000U | (form << 22) | (is64 << 16) | (exact << 15) |
		    (rn << 5) | rd;
	}
	uint32_t q = (form >= 3U) ? 1U : 0U;
	uint32_t sz = (form == 4U) ? 1U : 0U;
	return 0x0E21E800U | (q << 30) | (exact << 29) | (sz << 22) |
	    (is64 << 12) | (rn << 5) | rd;
}

static void
check_frintts_case(uint32_t op_idx, uint32_t form, const uint64_t in_q[2], uint32_t fpcr)
{
	uint64_t hw_q[2] = { 0, 0 };
	uint32_t hw_fpsr = 0;
	hw_exec_frintts(op_idx, form, in_q, fpcr, hw_q, &hw_fpsr);

	test_vm_t vm;
	vm_init(&vm);
	vm.fpcr = fpcr;
	vm.fpsr = 0;
	vm.q[0][0] = 0xAAAAAAAAAAAAAAAAULL;
	vm.q[0][1] = 0xBBBBBBBBBBBBBBBBULL;
	vm.q[1][0] = in_q[0];
	vm.q[1][1] = in_q[1];

	uint32_t insn = enc_frintts(op_idx, form, 1U, 0U);
	arm64_el0_emu_result_t rc = arm64_el0_emu_exec(&vm.st, NULL, insn);
	EXPECT(rc == ARM64_EL0_EMU_HANDLED);
	if (vm.q[0][0] != hw_q[0] || vm.q[0][1] != hw_q[1] || vm.fpsr != hw_fpsr) {
		fprintf(stderr,
		    "FRINTTS mismatch op=%u form=%u fpcr=0x%x in=%016llx_%016llx\n"
		    "  emu: %016llx_%016llx fpsr=0x%x\n"
		    "  hw : %016llx_%016llx fpsr=0x%x\n",
		    op_idx, form, fpcr,
		    (unsigned long long)in_q[1], (unsigned long long)in_q[0],
		    (unsigned long long)vm.q[0][1], (unsigned long long)vm.q[0][0], vm.fpsr,
		    (unsigned long long)hw_q[1], (unsigned long long)hw_q[0], hw_fpsr);
		g_fails++;
	}
	g_checks++;
}

static void
test_frintts(void)
{
	static const uint32_t f32_cases[] = {
		0x00000000U, 0x80000000U, /* +0, -0 */
		0x00000001U, 0x80000001U, /* +/-min subnormal */
		0x007FFFFFU, 0x807FFFFFU, /* +/-max subnormal */
		0x00800000U, 0x80800000U, /* +/-min normal */
		0x3E800000U, 0xBE800000U, /* +/-0.25 */
		0x3EFFFFFFU, 0xBEFFFFFFU, /* +/-0.49999997 */
		0x3F000000U, 0xBF000000U, /* +/-0.5 */
		0x3F000001U, 0xBF000001U, /* +/-0.50000006 */
		0x3F800000U, 0xBF800000U, /* +/-1.0 */
		0x3FC00000U, 0xBFC00000U, /* +/-1.5 */
		0x40000000U, 0xC0000000U, /* +/-2.0 */
		0x40200000U, 0xC0200000U, /* +/-2.5 */
		0x40600000U, 0xC0600000U, /* +/-3.5 */
		0x4AFFFFFFU, 0xCAFFFFFFU, /* +/-(2^23 - 0.5) */
		0x4B000000U, 0xCB000000U, /* +/-2^23 */
		0x4B800000U, 0xCB800000U, /* +/-2^24 */
		0x4EFFFFFFU, 0xCEFFFFFFU, /* +/-(2^31 - 128) */
		0x4F000000U, 0xCF000000U, /* +/-2^31 */
		0x4F000001U, 0xCF000001U, /* +/-(2^31 + 256) */
		0x5EFFFFFFU, 0xDEFFFFFFU, /* +/-(2^63 - 2^39) */
		0x5F000000U, 0xDF000000U, /* +/-2^63 */
		0x5F000001U, 0xDF000001U, /* +/-(2^63 + 2^40) */
		0x7F7FFFFFU, 0xFF7FFFFFU, /* +/-FLT_MAX */
		0x7F800000U, 0xFF800000U, /* +/-Inf */
		0x7FC00001U, 0xFFC00123U, /* +/-QNaN */
		0x7F800001U, 0xFF800123U, /* +/-SNaN */
	};
	static const uint64_t f64_cases[] = {
		0x0000000000000000ULL, 0x8000000000000000ULL,
		0x0000000000000001ULL, 0x8000000000000001ULL,
		0x000FFFFFFFFFFFFFULL, 0x800FFFFFFFFFFFFFULL,
		0x0010000000000000ULL, 0x8010000000000000ULL,
		0x3FD0000000000000ULL, 0xBFD0000000000000ULL, /* +/-0.25 */
		0x3FE0000000000000ULL, 0xBFE0000000000000ULL, /* +/-0.5 */
		0x3FE0000000000001ULL, 0xBFE0000000000001ULL, /* +/-0.5+eps */
		0x3FF8000000000000ULL, 0xBFF8000000000000ULL, /* +/-1.5 */
		0x4004000000000000ULL, 0xC004000000000000ULL, /* +/-2.5 */
		0x41DFFFFFFFC00000ULL, /* 2147483647.0 */
		0x41DFFFFFFFD00000ULL, /* 2147483647.25 */
		0x41DFFFFFFFE00000ULL, /* 2147483647.5 */
		0x41DFFFFFFFF00000ULL, /* 2147483647.75 */
		0x41E0000000000000ULL, /* +2^31 */
		0xC1E0000000000000ULL, /* -2^31 */
		0xC1E0000000080000ULL, /* -2^31 - 0.25 */
		0xC1E0000000100000ULL, /* -2^31 - 0.5 */
		0xC1E0000000180000ULL, /* -2^31 - 0.75 */
		0xC1E0000000200000ULL, /* -2^31 - 1.0 */
		0x432FFFFFFFFFFFFFULL, 0xC32FFFFFFFFFFFFFULL, /* +/-(2^52 - 0.5) */
		0x4330000000000000ULL, 0xC330000000000000ULL, /* +/-2^52 */
		0x43DFFFFFFFFFFFFFULL, 0xC3DFFFFFFFFFFFFFULL, /* +/-(2^63 - 1024) */
		0x43E0000000000000ULL, 0xC3E0000000000000ULL, /* +/-2^63 */
		0x43E0000000000001ULL, 0xC3E0000000000001ULL, /* +/-(2^63 + 2048) */
		0x7FEFFFFFFFFFFFFFULL, 0xFFEFFFFFFFFFFFFFULL, /* +/-DBL_MAX */
		0x7FF0000000000000ULL, 0xFFF0000000000000ULL, /* +/-Inf */
		0x7FF8000000000001ULL, 0xFFF8000000000123ULL, /* +/-QNaN */
		0x7FF0000000000001ULL, 0xFFF0000000000123ULL, /* +/-SNaN */
	};

	const size_t n32 = sizeof(f32_cases) / sizeof(f32_cases[0]);
	const size_t n64 = sizeof(f64_cases) / sizeof(f64_cases[0]);

	for (uint32_t fz = 0; fz <= 1U; fz++) {
		for (uint32_t rm = 0; rm < 4U; rm++) {
			uint32_t fpcr = (fz << 24) | (rm << 22);
			for (uint32_t op = 0; op < 4U; op++) {
				for (size_t i = 0; i < n32; i++) {
					uint64_t q[2] = {
						(uint64_t)f32_cases[i] | ((uint64_t)f32_cases[(i + 7) % n32] << 32),
						(uint64_t)f32_cases[(i + 13) % n32] | ((uint64_t)f32_cases[(i + 19) % n32] << 32),
					};
					check_frintts_case(op, 0U, q, fpcr); /* scalar S */
					check_frintts_case(op, 2U, q, fpcr); /* v.2s */
					check_frintts_case(op, 3U, q, fpcr); /* v.4s */
				}
				for (size_t i = 0; i < n64; i++) {
					uint64_t q[2] = { f64_cases[i], f64_cases[(i + 5) % n64] };
					check_frintts_case(op, 1U, q, fpcr); /* scalar D */
					check_frintts_case(op, 4U, q, fpcr); /* v.2d */
				}
			}
		}
	}

	/* Randomized stress across all 5 forms x 4 ops x 8 FPCR modes */
	for (uint32_t iter = 0; iter < 4000U; iter++) {
		uint32_t op = iter & 3U;
		uint32_t form = (iter / 4U) % 5U;
		uint32_t rm = (iter / 20U) & 3U;
		uint32_t fz = (iter / 80U) & 1U;
		uint32_t fpcr = (fz << 24) | (rm << 22);
		uint64_t q[2] = { rng_u64(), rng_u64() };
		/* Bias half of random inputs toward integer-boundary exponents */
		if ((iter & 1U) != 0U) {
			if (form == 1U || form == 4U) {
				uint64_t exp = (uint64_t)(1020 + (int)(rng_u32() % 70U));
				q[0] = (q[0] & 0x800FFFFFFFFFFFFFULL) | (exp << 52);
			} else {
				uint32_t exp = 124U + (rng_u32() % 70U);
				uint32_t lo = ((uint32_t)q[0] & 0x807FFFFFU) | (exp << 23);
				q[0] = (q[0] & 0xFFFFFFFF00000000ULL) | lo;
			}
		}
		check_frintts_case(op, form, q, fpcr);
	}

	/* Unallocated FRINTTS encodings must return UNHANDLED */
	test_vm_t vm;
	vm_init(&vm);
	EXPECT(arm64_el0_emu_exec(&vm.st, NULL, 0x1EA84020U) == ARM64_EL0_EMU_UNHANDLED); /* scalar ftype=2 */
	EXPECT(arm64_el0_emu_exec(&vm.st, NULL, 0x1EE84020U) == ARM64_EL0_EMU_UNHANDLED); /* scalar ftype=3 */
	EXPECT(arm64_el0_emu_exec(&vm.st, NULL, 0x0E61E820U) == ARM64_EL0_EMU_UNHANDLED); /* vec sz=1, Q=0 */
}

/* ============================================================================
 * 2. FEAT_FHM Differential Testing vs Real Hardware
 * ============================================================================ */

static void
hw_exec_fhm_vec(uint32_t sel, const uint64_t vd_in[2], const uint64_t vn_in[2],
    const uint64_t vm_in[2], uint32_t fpcr, uint64_t vd_out[2], uint32_t *fpsr_out)
{
	/* sel: bit0=is_hi(2), bit1=is_sub, bit2=Q(4s) */
	uint64_t old_fpcr = 0, fpsr = 0;
	__asm__ volatile(
		"mrs %[old], fpcr\n"
		"msr fpcr, %[fpcr]\n"
		"msr fpsr, xzr\n"
		"ldr q0, [%[vd]]\n"
		"ldr q1, [%[vn]]\n"
		"ldr q2, [%[vm]]\n"
		"adr x9, 1f\n"
		"add x9, x9, %x[sel], lsl #3\n"
		"br x9\n"
		"1:\n"
		"fmlal  v0.2s, v1.2h, v2.2h\nb 2f\n"
		"fmlal2 v0.2s, v1.2h, v2.2h\nb 2f\n"
		"fmlsl  v0.2s, v1.2h, v2.2h\nb 2f\n"
		"fmlsl2 v0.2s, v1.2h, v2.2h\nb 2f\n"
		"fmlal  v0.4s, v1.4h, v2.4h\nb 2f\n"
		"fmlal2 v0.4s, v1.4h, v2.4h\nb 2f\n"
		"fmlsl  v0.4s, v1.4h, v2.4h\nb 2f\n"
		"fmlsl2 v0.4s, v1.4h, v2.4h\nb 2f\n"
		"2:\n"
		"str q0, [%[out]]\n"
		"mrs %[fpsr], fpsr\n"
		"msr fpcr, %[old]\n"
		: [fpsr] "=&r"(fpsr), [old] "=&r"(old_fpcr)
		: [vd] "r"(vd_in), [vn] "r"(vn_in), [vm] "r"(vm_in), [out] "r"(vd_out),
		  [fpcr] "r"((uint64_t)fpcr), [sel] "r"((uint64_t)sel)
		: "x9", "v0", "v1", "v2", "memory"
	);
	*fpsr_out = (uint32_t)fpsr;
}

static uint32_t
enc_fhm_vec(uint32_t sel, uint32_t rd, uint32_t rn, uint32_t rm)
{
	uint32_t is_hi = sel & 1U;
	uint32_t is_sub = (sel >> 1) & 1U;
	uint32_t q = (sel >> 2) & 1U;
	uint32_t base = is_hi ? 0x2E20CC00U : 0x0E20EC00U;
	return base | (q << 30) | (is_sub << 23) | (rm << 16) | (rn << 5) | rd;
}

static void
hw_exec_fhm_elem(uint32_t sel, uint32_t idx, const uint64_t vd_in[2], const uint64_t vn_in[2],
    const uint64_t vm_in[2], uint32_t fpcr, uint64_t vd_out[2], uint32_t *fpsr_out)
{
	/* sel: bit0=is_hi, bit1=is_sub, bit2=Q; idx: 0..7 -> 64 cases */
	uint32_t flat = sel * 8U + idx;
	uint64_t old_fpcr = 0, fpsr = 0;
	__asm__ volatile(
		"mrs %[old], fpcr\n"
		"msr fpcr, %[fpcr]\n"
		"msr fpsr, xzr\n"
		"ldr q0, [%[vd]]\n"
		"ldr q1, [%[vn]]\n"
		"ldr q15, [%[vm]]\n"
		"adr x9, 1f\n"
		"add x9, x9, %x[flat], lsl #3\n"
		"br x9\n"
		"1:\n"
		"fmlal  v0.2s, v1.2h, v15.h[0]\nb 2f\n"
		"fmlal  v0.2s, v1.2h, v15.h[1]\nb 2f\n"
		"fmlal  v0.2s, v1.2h, v15.h[2]\nb 2f\n"
		"fmlal  v0.2s, v1.2h, v15.h[3]\nb 2f\n"
		"fmlal  v0.2s, v1.2h, v15.h[4]\nb 2f\n"
		"fmlal  v0.2s, v1.2h, v15.h[5]\nb 2f\n"
		"fmlal  v0.2s, v1.2h, v15.h[6]\nb 2f\n"
		"fmlal  v0.2s, v1.2h, v15.h[7]\nb 2f\n"
		"fmlal2 v0.2s, v1.2h, v15.h[0]\nb 2f\n"
		"fmlal2 v0.2s, v1.2h, v15.h[1]\nb 2f\n"
		"fmlal2 v0.2s, v1.2h, v15.h[2]\nb 2f\n"
		"fmlal2 v0.2s, v1.2h, v15.h[3]\nb 2f\n"
		"fmlal2 v0.2s, v1.2h, v15.h[4]\nb 2f\n"
		"fmlal2 v0.2s, v1.2h, v15.h[5]\nb 2f\n"
		"fmlal2 v0.2s, v1.2h, v15.h[6]\nb 2f\n"
		"fmlal2 v0.2s, v1.2h, v15.h[7]\nb 2f\n"
		"fmlsl  v0.2s, v1.2h, v15.h[0]\nb 2f\n"
		"fmlsl  v0.2s, v1.2h, v15.h[1]\nb 2f\n"
		"fmlsl  v0.2s, v1.2h, v15.h[2]\nb 2f\n"
		"fmlsl  v0.2s, v1.2h, v15.h[3]\nb 2f\n"
		"fmlsl  v0.2s, v1.2h, v15.h[4]\nb 2f\n"
		"fmlsl  v0.2s, v1.2h, v15.h[5]\nb 2f\n"
		"fmlsl  v0.2s, v1.2h, v15.h[6]\nb 2f\n"
		"fmlsl  v0.2s, v1.2h, v15.h[7]\nb 2f\n"
		"fmlsl2 v0.2s, v1.2h, v15.h[0]\nb 2f\n"
		"fmlsl2 v0.2s, v1.2h, v15.h[1]\nb 2f\n"
		"fmlsl2 v0.2s, v1.2h, v15.h[2]\nb 2f\n"
		"fmlsl2 v0.2s, v1.2h, v15.h[3]\nb 2f\n"
		"fmlsl2 v0.2s, v1.2h, v15.h[4]\nb 2f\n"
		"fmlsl2 v0.2s, v1.2h, v15.h[5]\nb 2f\n"
		"fmlsl2 v0.2s, v1.2h, v15.h[6]\nb 2f\n"
		"fmlsl2 v0.2s, v1.2h, v15.h[7]\nb 2f\n"
		"fmlal  v0.4s, v1.4h, v15.h[0]\nb 2f\n"
		"fmlal  v0.4s, v1.4h, v15.h[1]\nb 2f\n"
		"fmlal  v0.4s, v1.4h, v15.h[2]\nb 2f\n"
		"fmlal  v0.4s, v1.4h, v15.h[3]\nb 2f\n"
		"fmlal  v0.4s, v1.4h, v15.h[4]\nb 2f\n"
		"fmlal  v0.4s, v1.4h, v15.h[5]\nb 2f\n"
		"fmlal  v0.4s, v1.4h, v15.h[6]\nb 2f\n"
		"fmlal  v0.4s, v1.4h, v15.h[7]\nb 2f\n"
		"fmlal2 v0.4s, v1.4h, v15.h[0]\nb 2f\n"
		"fmlal2 v0.4s, v1.4h, v15.h[1]\nb 2f\n"
		"fmlal2 v0.4s, v1.4h, v15.h[2]\nb 2f\n"
		"fmlal2 v0.4s, v1.4h, v15.h[3]\nb 2f\n"
		"fmlal2 v0.4s, v1.4h, v15.h[4]\nb 2f\n"
		"fmlal2 v0.4s, v1.4h, v15.h[5]\nb 2f\n"
		"fmlal2 v0.4s, v1.4h, v15.h[6]\nb 2f\n"
		"fmlal2 v0.4s, v1.4h, v15.h[7]\nb 2f\n"
		"fmlsl  v0.4s, v1.4h, v15.h[0]\nb 2f\n"
		"fmlsl  v0.4s, v1.4h, v15.h[1]\nb 2f\n"
		"fmlsl  v0.4s, v1.4h, v15.h[2]\nb 2f\n"
		"fmlsl  v0.4s, v1.4h, v15.h[3]\nb 2f\n"
		"fmlsl  v0.4s, v1.4h, v15.h[4]\nb 2f\n"
		"fmlsl  v0.4s, v1.4h, v15.h[5]\nb 2f\n"
		"fmlsl  v0.4s, v1.4h, v15.h[6]\nb 2f\n"
		"fmlsl  v0.4s, v1.4h, v15.h[7]\nb 2f\n"
		"fmlsl2 v0.4s, v1.4h, v15.h[0]\nb 2f\n"
		"fmlsl2 v0.4s, v1.4h, v15.h[1]\nb 2f\n"
		"fmlsl2 v0.4s, v1.4h, v15.h[2]\nb 2f\n"
		"fmlsl2 v0.4s, v1.4h, v15.h[3]\nb 2f\n"
		"fmlsl2 v0.4s, v1.4h, v15.h[4]\nb 2f\n"
		"fmlsl2 v0.4s, v1.4h, v15.h[5]\nb 2f\n"
		"fmlsl2 v0.4s, v1.4h, v15.h[6]\nb 2f\n"
		"fmlsl2 v0.4s, v1.4h, v15.h[7]\nb 2f\n"
		"2:\n"
		"str q0, [%[out]]\n"
		"mrs %[fpsr], fpsr\n"
		"msr fpcr, %[old]\n"
		: [fpsr] "=&r"(fpsr), [old] "=&r"(old_fpcr)
		: [vd] "r"(vd_in), [vn] "r"(vn_in), [vm] "r"(vm_in), [out] "r"(vd_out),
		  [fpcr] "r"((uint64_t)fpcr), [flat] "r"((uint64_t)flat)
		: "x9", "v0", "v1", "v15", "memory"
	);
	*fpsr_out = (uint32_t)fpsr;
}

static uint32_t
enc_fhm_elem(uint32_t sel, uint32_t idx, uint32_t rd, uint32_t rn, uint32_t rm)
{
	uint32_t is_hi = sel & 1U;
	uint32_t is_sub = (sel >> 1) & 1U;
	uint32_t q = (sel >> 2) & 1U;
	uint32_t h = (idx >> 2) & 1U;
	uint32_t l = (idx >> 1) & 1U;
	uint32_t m = idx & 1U;
	uint32_t base = is_hi ? 0x2F808000U : 0x0F800000U;
	return base | (q << 30) | (l << 21) | (m << 20) | ((rm & 0xFU) << 16) |
	    (is_sub << 14) | (h << 11) | (rn << 5) | rd;
}

static void
check_fhm_vec_case(uint32_t sel, const uint64_t vd[2], const uint64_t vn[2],
    const uint64_t vm_in[2], uint32_t fpcr)
{
	uint64_t hw_q[2] = { 0, 0 };
	uint32_t hw_fpsr = 0;
	hw_exec_fhm_vec(sel, vd, vn, vm_in, fpcr, hw_q, &hw_fpsr);

	test_vm_t vm;
	vm_init(&vm);
	vm.fpcr = fpcr;
	vm.fpsr = 0;
	memcpy(vm.q[0], vd, 16);
	memcpy(vm.q[1], vn, 16);
	memcpy(vm.q[2], vm_in, 16);

	uint32_t insn = enc_fhm_vec(sel, 0U, 1U, 2U);
	arm64_el0_emu_result_t rc = arm64_el0_emu_exec(&vm.st, NULL, insn);
	EXPECT(rc == ARM64_EL0_EMU_HANDLED);
	if (vm.q[0][0] != hw_q[0] || vm.q[0][1] != hw_q[1] || vm.fpsr != hw_fpsr) {
		fprintf(stderr,
		    "FHM vec mismatch sel=%u fpcr=0x%x\n"
		    "  vd =%016llx_%016llx vn=%016llx_%016llx vm=%016llx_%016llx\n"
		    "  emu: %016llx_%016llx fpsr=0x%x\n"
		    "  hw : %016llx_%016llx fpsr=0x%x\n",
		    sel, fpcr,
		    (unsigned long long)vd[1], (unsigned long long)vd[0],
		    (unsigned long long)vn[1], (unsigned long long)vn[0],
		    (unsigned long long)vm_in[1], (unsigned long long)vm_in[0],
		    (unsigned long long)vm.q[0][1], (unsigned long long)vm.q[0][0], vm.fpsr,
		    (unsigned long long)hw_q[1], (unsigned long long)hw_q[0], hw_fpsr);
		g_fails++;
	}
	g_checks++;
}

static void
check_fhm_elem_case(uint32_t sel, uint32_t idx, const uint64_t vd[2], const uint64_t vn[2],
    const uint64_t vm_in[2], uint32_t fpcr)
{
	uint64_t hw_q[2] = { 0, 0 };
	uint32_t hw_fpsr = 0;
	hw_exec_fhm_elem(sel, idx, vd, vn, vm_in, fpcr, hw_q, &hw_fpsr);

	test_vm_t vm;
	vm_init(&vm);
	vm.fpcr = fpcr;
	vm.fpsr = 0;
	memcpy(vm.q[0], vd, 16);
	memcpy(vm.q[1], vn, 16);
	memcpy(vm.q[15], vm_in, 16);

	uint32_t insn = enc_fhm_elem(sel, idx, 0U, 1U, 15U);
	arm64_el0_emu_result_t rc = arm64_el0_emu_exec(&vm.st, NULL, insn);
	EXPECT(rc == ARM64_EL0_EMU_HANDLED);
	if (vm.q[0][0] != hw_q[0] || vm.q[0][1] != hw_q[1] || vm.fpsr != hw_fpsr) {
		fprintf(stderr,
		    "FHM elem mismatch sel=%u idx=%u fpcr=0x%x\n"
		    "  vd =%016llx_%016llx vn=%016llx_%016llx vm=%016llx_%016llx\n"
		    "  emu: %016llx_%016llx fpsr=0x%x\n"
		    "  hw : %016llx_%016llx fpsr=0x%x\n",
		    sel, idx, fpcr,
		    (unsigned long long)vd[1], (unsigned long long)vd[0],
		    (unsigned long long)vn[1], (unsigned long long)vn[0],
		    (unsigned long long)vm_in[1], (unsigned long long)vm_in[0],
		    (unsigned long long)vm.q[0][1], (unsigned long long)vm.q[0][0], vm.fpsr,
		    (unsigned long long)hw_q[1], (unsigned long long)hw_q[0], hw_fpsr);
		g_fails++;
	}
	g_checks++;
}

static void
test_fhm(void)
{
	static const uint16_t f16_specials[] = {
		0x0000, 0x8000, /* +0, -0 */
		0x0001, 0x8001, /* +/-min sub */
		0x03FF, 0x83FF, /* +/-max sub */
		0x0400, 0x8400, /* +/-min norm */
		0x3800, 0xB800, /* +/-0.5 */
		0x3C00, 0xBC00, /* +/-1.0 */
		0x3E00, 0xBE00, /* +/-1.5 */
		0x7BFF, 0xFBFF, /* +/-max finite (65504.0) */
		0x7C00, 0xFC00, /* +/-Inf */
		0x7E02, 0xFE05, /* +/-QNaN */
		0x7C01, 0xFC07, /* +/-SNaN */
	};
	static const uint32_t f32_specials[] = {
		0x00000000U, 0x80000000U,
		0x00000001U, 0x80000001U,
		0x007FFFFFU, 0x807FFFFFU,
		0x00800000U, 0x80800000U,
		0x27800000U, 0xA7800000U, /* +/-2^-48 (min sub16*sub16) */
		0x3F000000U, 0xBF000000U, /* +/-0.5 */
		0x3F800000U, 0xBF800000U, /* +/-1.0 */
		0x3F7FFFFFU, 0xBF7FFFFFU, /* +/-(1.0 - 2^-24) */
		0x4F7FE002U, 0xCF7FE002U, /* +/-(65504^2) */
		0x7F7FFFFFU, 0xFF7FFFFFU, /* +/-FLT_MAX */
		0x7F800000U, 0xFF800000U, /* +/-Inf */
		0x7FC00011U, 0xFFC00022U, /* +/-QNaN */
		0x7F800033U, 0xFF800044U, /* +/-SNaN */
	};
	const size_t n16 = sizeof(f16_specials) / sizeof(f16_specials[0]);
	const size_t n32 = sizeof(f32_specials) / sizeof(f32_specials[0]);

	/* Exhaustive 1-lane corner-case sweep across ALL 32 FPCR modes (4 RMode x 2 DN x 2 FZ x 2 FZ16) */
	for (uint32_t mode = 0; mode < 32U; mode++) {
		uint32_t rm = mode & 3U;
		uint32_t dn = (mode >> 2) & 1U;
		uint32_t fz = (mode >> 3) & 1U;
		uint32_t fz16 = (mode >> 4) & 1U;
		uint32_t fpcr = (rm << 22) | (dn << 25) | (fz << 24) | (fz16 << 19);

		for (size_t ia = 0; ia < n16; ia++) {
			for (size_t ib = 0; ib < n16; ib++) {
				/* Pair each (a,b) with 4 distinct accumulators packed into v0.4s */
				size_t ic0 = (ia * 5 + ib * 3 + mode) % n32;
				uint32_t acc[4] = {
					f32_specials[ic0],
					f32_specials[(ic0 + 7) % n32],
					f32_specials[(ic0 + 13) % n32],
					f32_specials[(ic0 + 19) % n32],
				};
				uint16_t vn16[8] = {
					f16_specials[ia], f16_specials[ia], f16_specials[ia], f16_specials[ia],
					f16_specials[ia], f16_specials[ia], f16_specials[ia], f16_specials[ia],
				};
				uint16_t vm16[8] = {
					f16_specials[ib], f16_specials[ib], f16_specials[ib], f16_specials[ib],
					f16_specials[ib], f16_specials[ib], f16_specials[ib], f16_specials[ib],
				};
				uint64_t vd_q[2], vn_q[2], vm_q[2];
				memcpy(vd_q, acc, 16);
				memcpy(vn_q, vn16, 16);
				memcpy(vm_q, vm16, 16);
				/* Test both FMLAL.4s (sel=4) and FMLSL.4s (sel=6) */
				check_fhm_vec_case(4U, vd_q, vn_q, vm_q, fpcr);
				check_fhm_vec_case(6U, vd_q, vn_q, vm_q, fpcr);
			}
		}
	}

	/* Also exhaustively test single-lane exact cancellation, rounding ties, and overflow across all 32 FPCR modes */
	for (uint32_t mode = 0; mode < 32U; mode++) {
		uint32_t fpcr = ((mode & 3U) << 22) | (((mode >> 2) & 1U) << 25) |
		    (((mode >> 3) & 1U) << 24) | (((mode >> 4) & 1U) << 19);
		for (size_t ic = 0; ic < n32; ic++) {
			uint32_t acc[4] = { f32_specials[ic], 0, 0, 0 };
			uint16_t vn16[8] = { f16_specials[ic % n16], 0, 0, 0, 0, 0, 0, 0 };
			uint16_t vm16[8] = { f16_specials[(ic * 7 + 1) % n16], 0, 0, 0, 0, 0, 0, 0 };
			uint64_t vd_q[2], vn_q[2], vm_q[2];
			memcpy(vd_q, acc, 16);
			memcpy(vn_q, vn16, 16);
			memcpy(vm_q, vm16, 16);
			check_fhm_vec_case(0U, vd_q, vn_q, vm_q, fpcr);
			check_fhm_vec_case(2U, vd_q, vn_q, vm_q, fpcr);
		}
	}

	/* Randomized vectors across all 8 vec forms and all 64 elem forms x 32 FPCR modes */
	for (uint32_t iter = 0; iter < 8000U; iter++) {
		uint32_t mode = iter & 31U;
		uint32_t fpcr = ((mode & 3U) << 22) | (((mode >> 2) & 1U) << 25) |
		    (((mode >> 3) & 1U) << 24) | (((mode >> 4) & 1U) << 19);
		uint64_t vd[2] = { rng_u64(), rng_u64() };
		uint64_t vn[2] = { rng_u64(), rng_u64() };
		uint64_t vm_in[2] = { rng_u64(), rng_u64() };
		/* Bias half toward nearby exponents for rich rounding/cancellation coverage */
		if ((iter & 1U) != 0U) {
			uint32_t a[4];
			memcpy(a, vd, 16);
			for (int k = 0; k < 4; k++) {
				uint32_t exp = 90U + (rng_u32() % 65U);
				a[k] = (a[k] & 0x807FFFFFU) | (exp << 23);
			}
			memcpy(vd, a, 16);
		}
		check_fhm_vec_case(iter & 7U, vd, vn, vm_in, fpcr);
		check_fhm_elem_case(iter & 7U, (iter >> 3) & 7U, vd, vn, vm_in, fpcr);
	}
}

/* ============================================================================
 * 3. FEAT_SHA512 Differential Testing vs Real Hardware
 * ============================================================================ */

static void
hw_exec_sha512(uint32_t op, const uint64_t vd[2], const uint64_t vn[2],
    const uint64_t vm[2], uint64_t out[2])
{
	__asm__ volatile(
		"ldr q0, [%[vd]]\n"
		"ldr q1, [%[vn]]\n"
		"ldr q2, [%[vm]]\n"
		"adr x9, 1f\n"
		"add x9, x9, %x[op], lsl #3\n"
		"br x9\n"
		"1:\n"
		"sha512h   q0, q1, v2.2d\nb 2f\n"
		"sha512h2  q0, q1, v2.2d\nb 2f\n"
		"sha512su0 v0.2d, v1.2d\nb 2f\n"
		"sha512su1 v0.2d, v1.2d, v2.2d\nb 2f\n"
		"2:\n"
		"str q0, [%[out]]\n"
		:: [vd] "r"(vd), [vn] "r"(vn), [vm] "r"(vm), [out] "r"(out), [op] "r"((uint64_t)op)
		: "x9", "v0", "v1", "v2", "memory"
	);
}

static void
test_sha512(void)
{
	static const uint32_t encs[4] = {
		0xCE628020U, /* sha512h q0, q1, v2.2d */
		0xCE628420U, /* sha512h2 q0, q1, v2.2d */
		0xCEC08020U, /* sha512su0 v0.2d, v1.2d */
		0xCE628820U, /* sha512su1 v0.2d, v1.2d, v2.2d */
	};
	for (uint32_t iter = 0; iter < 2000U; iter++) {
		uint64_t vd[2] = { rng_u64(), rng_u64() };
		uint64_t vn[2] = { rng_u64(), rng_u64() };
		uint64_t vm_in[2] = { rng_u64(), rng_u64() };
		for (uint32_t op = 0; op < 4U; op++) {
			uint64_t hw[2] = { 0, 0 };
			hw_exec_sha512(op, vd, vn, vm_in, hw);

			test_vm_t vm;
			vm_init(&vm);
			memcpy(vm.q[0], vd, 16);
			memcpy(vm.q[1], vn, 16);
			memcpy(vm.q[2], vm_in, 16);
			EXPECT(arm64_el0_emu_exec(&vm.st, NULL, encs[op]) == ARM64_EL0_EMU_HANDLED);
			if (vm.q[0][0] != hw[0] || vm.q[0][1] != hw[1]) {
				fprintf(stderr, "SHA512 mismatch op=%u emu=%016llx_%016llx hw=%016llx_%016llx\n",
				    op,
				    (unsigned long long)vm.q[0][1], (unsigned long long)vm.q[0][0],
				    (unsigned long long)hw[1], (unsigned long long)hw[0]);
				g_fails++;
				if (g_fails >= 8) exit(1);
			}
			g_checks++;
		}
	}

	/* Aliased register check (rd == rn == rm == v0) */
	uint64_t a[2] = { 0x0123456789ABCDEFULL, 0xFEDCBA9876543210ULL };
	uint64_t hw_h[2] = { 0, 0 };
	hw_exec_sha512(0U, a, a, a, hw_h);
	test_vm_t vm;
	vm_init(&vm);
	memcpy(vm.q[0], a, 16);
	EXPECT(arm64_el0_emu_exec(&vm.st, NULL, 0xCE608000U) == ARM64_EL0_EMU_HANDLED);
	EXPECT(vm.q[0][0] == hw_h[0] && vm.q[0][1] == hw_h[1]);
}

/* ============================================================================
 * 4. FEAT_DotProd Differential Testing vs Real Hardware
 * ============================================================================ */

static void
hw_exec_dotprod(uint32_t sel, const uint64_t vd[2], const uint64_t vn[2],
    const uint64_t vm[2], uint64_t out[2])
{
	__asm__ volatile(
		"ldr q0, [%[vd]]\n"
		"ldr q1, [%[vn]]\n"
		"ldr q31, [%[vm]]\n"
		"adr x9, 1f\n"
		"add x9, x9, %x[sel], lsl #3\n"
		"br x9\n"
		"1:\n"
		"sdot v0.2s, v1.8b, v31.8b\nb 2f\n"
		"sdot v0.4s, v1.16b, v31.16b\nb 2f\n"
		"udot v0.2s, v1.8b, v31.8b\nb 2f\n"
		"udot v0.4s, v1.16b, v31.16b\nb 2f\n"
		"sdot v0.2s, v1.8b, v31.4b[0]\nb 2f\n"
		"sdot v0.2s, v1.8b, v31.4b[1]\nb 2f\n"
		"sdot v0.2s, v1.8b, v31.4b[2]\nb 2f\n"
		"sdot v0.2s, v1.8b, v31.4b[3]\nb 2f\n"
		"sdot v0.4s, v1.16b, v31.4b[0]\nb 2f\n"
		"sdot v0.4s, v1.16b, v31.4b[1]\nb 2f\n"
		"sdot v0.4s, v1.16b, v31.4b[2]\nb 2f\n"
		"sdot v0.4s, v1.16b, v31.4b[3]\nb 2f\n"
		"udot v0.2s, v1.8b, v31.4b[0]\nb 2f\n"
		"udot v0.2s, v1.8b, v31.4b[1]\nb 2f\n"
		"udot v0.2s, v1.8b, v31.4b[2]\nb 2f\n"
		"udot v0.2s, v1.8b, v31.4b[3]\nb 2f\n"
		"udot v0.4s, v1.16b, v31.4b[0]\nb 2f\n"
		"udot v0.4s, v1.16b, v31.4b[1]\nb 2f\n"
		"udot v0.4s, v1.16b, v31.4b[2]\nb 2f\n"
		"udot v0.4s, v1.16b, v31.4b[3]\nb 2f\n"
		"2:\n"
		"str q0, [%[out]]\n"
		:: [vd] "r"(vd), [vn] "r"(vn), [vm] "r"(vm), [out] "r"(out), [sel] "r"((uint64_t)sel)
		: "x9", "v0", "v1", "v31", "memory"
	);
}

static uint32_t
enc_dotprod(uint32_t sel)
{
	if (sel < 4U) {
		uint32_t q = sel & 1U;
		uint32_t u = (sel >> 1) & 1U;
		return 0x0E809400U | (q << 30) | (u << 29) | (31U << 16) | (1U << 5) | 0U;
	}
	uint32_t e = sel - 4U;
	uint32_t idx = e & 3U;
	uint32_t q = (e >> 2) & 1U;
	uint32_t u = (e >> 3) & 1U;
	uint32_t h = (idx >> 1) & 1U;
	uint32_t l = idx & 1U;
	return 0x0F80E000U | (q << 30) | (u << 29) | (l << 21) | (31U << 16) |
	    (h << 11) | (1U << 5) | 0U;
}

static void
test_dotprod(void)
{
	for (uint32_t iter = 0; iter < 500U; iter++) {
		uint64_t vd[2] = { rng_u64(), rng_u64() };
		uint64_t vn[2] = { rng_u64(), rng_u64() };
		uint64_t vm_in[2] = { rng_u64(), rng_u64() };
		for (uint32_t sel = 0; sel < 20U; sel++) {
			uint64_t hw[2] = { 0, 0 };
			hw_exec_dotprod(sel, vd, vn, vm_in, hw);

			test_vm_t vm;
			vm_init(&vm);
			memcpy(vm.q[0], vd, 16);
			memcpy(vm.q[1], vn, 16);
			memcpy(vm.q[31], vm_in, 16);
			EXPECT(arm64_el0_emu_exec(&vm.st, NULL, enc_dotprod(sel)) == ARM64_EL0_EMU_HANDLED);
			EXPECT(vm.q[0][0] == hw[0] && vm.q[0][1] == hw[1]);
		}
	}
}

/* ============================================================================
 * 5. FEAT_SHA3 Differential Testing vs Real Hardware
 * ============================================================================ */

static void
hw_exec_sha3_op(uint32_t op, const uint64_t vn[2], const uint64_t vm[2],
    const uint64_t va[2], uint64_t out[2])
{
	__asm__ volatile(
		"ldr q1, [%[vn]]\n"
		"ldr q2, [%[vm]]\n"
		"ldr q3, [%[va]]\n"
		"adr x9, 1f\n"
		"add x9, x9, %x[op], lsl #3\n"
		"br x9\n"
		"1:\n"
		"eor3 v0.16b, v1.16b, v2.16b, v3.16b\nb 2f\n"
		"bcax v0.16b, v1.16b, v2.16b, v3.16b\nb 2f\n"
		"rax1 v0.2d, v1.2d, v2.2d\nb 2f\n"
		"xar  v0.2d, v1.2d, v2.2d, #0\nb 2f\n"
		"xar  v0.2d, v1.2d, v2.2d, #1\nb 2f\n"
		"xar  v0.2d, v1.2d, v2.2d, #17\nb 2f\n"
		"xar  v0.2d, v1.2d, v2.2d, #63\nb 2f\n"
		"2:\n"
		"str q0, [%[out]]\n"
		:: [vn] "r"(vn), [vm] "r"(vm), [va] "r"(va), [out] "r"(out), [op] "r"((uint64_t)op)
		: "x9", "v0", "v1", "v2", "v3", "memory"
	);
}

static void
test_sha3(void)
{
	static const uint32_t encs[7] = {
		0xCE020C20U, /* eor3 v0, v1, v2, v3 */
		0xCE220C20U, /* bcax v0, v1, v2, v3 */
		0xCE628C20U, /* rax1 v0, v1, v2 */
		0xCE820020U, /* xar v0, v1, v2, #0 */
		0xCE820420U, /* xar v0, v1, v2, #1 */
		0xCE824420U, /* xar v0, v1, v2, #17 */
		0xCE82FC20U, /* xar v0, v1, v2, #63 */
	};
	for (uint32_t iter = 0; iter < 500U; iter++) {
		uint64_t vn[2] = { rng_u64(), rng_u64() };
		uint64_t vm_in[2] = { rng_u64(), rng_u64() };
		uint64_t va[2] = { rng_u64(), rng_u64() };
		for (uint32_t op = 0; op < 7U; op++) {
			uint64_t hw[2] = { 0, 0 };
			hw_exec_sha3_op(op, vn, vm_in, va, hw);

			test_vm_t vm;
			vm_init(&vm);
			memcpy(vm.q[1], vn, 16);
			memcpy(vm.q[2], vm_in, 16);
			memcpy(vm.q[3], va, 16);
			EXPECT(arm64_el0_emu_exec(&vm.st, NULL, encs[op]) == ARM64_EL0_EMU_HANDLED);
			if (vm.q[0][0] != hw[0] || vm.q[0][1] != hw[1]) {
				fprintf(stderr, "SHA512 mismatch op=%u emu=%016llx_%016llx hw=%016llx_%016llx\n",
				    op,
				    (unsigned long long)vm.q[0][1], (unsigned long long)vm.q[0][0],
				    (unsigned long long)hw[1], (unsigned long long)hw[0]);
				g_fails++;
				if (g_fails >= 8) exit(1);
			}
			g_checks++;
		}
	}
	/* All 64 XAR shift amounts against formula */
	for (uint32_t sh = 0; sh < 64U; sh++) {
		uint64_t vn[2] = { rng_u64(), rng_u64() };
		uint64_t vm_in[2] = { rng_u64(), rng_u64() };
		test_vm_t vm;
		vm_init(&vm);
		memcpy(vm.q[1], vn, 16);
		memcpy(vm.q[2], vm_in, 16);
		uint32_t insn = 0xCE820020U | (sh << 10);
		EXPECT(arm64_el0_emu_exec(&vm.st, NULL, insn) == ARM64_EL0_EMU_HANDLED);
		for (int lane = 0; lane < 2; lane++) {
			uint64_t x = vn[lane] ^ vm_in[lane];
			uint64_t exp = sh ? ((x >> sh) | (x << (64U - sh))) : x;
			EXPECT(vm.q[0][lane] == exp);
		}
	}
}

/* ============================================================================
 * 6. FEAT_FlagM / FEAT_FlagM2 Differential Testing vs Real Hardware
 * ============================================================================ */

static uint32_t
hw_flagm_nzcv(uint32_t which, uint32_t nzcv_in, uint64_t rn_val)
{
	uint64_t in = (uint64_t)nzcv_in << 28;
	uint64_t out = 0;
	register uint64_t r9 __asm__("x9") = rn_val;
	__asm__ volatile(
		"msr nzcv, %[in]\n"
		"adr x10, 1f\n"
		"add x10, x10, %x[w], lsl #3\n"
		"br x10\n"
		"1:\n"
		"cfinv\nb 2f\n"
		"axflag\nb 2f\n"
		"xaflag\nb 2f\n"
		"rmif x9, #0, #0xf\nb 2f\n"
		"rmif x9, #7, #0xa\nb 2f\n"
		"rmif x9, #63, #0x5\nb 2f\n"
		"setf8 w9\nb 2f\n"
		"setf16 w9\nb 2f\n"
		"2:\n"
		"mrs %[out], nzcv\n"
		: [out] "=r"(out)
		: [in] "r"(in), "r"(r9), [w] "r"((uint64_t)which)
		: "x10", "cc"
	);
	return (uint32_t)((out >> 28) & 0xFU);
}

static void
test_flagm(void)
{
	static const uint32_t encs[8] = {
		0xD500401FU, /* cfinv */
		0xD500405FU, /* axflag */
		0xD500403FU, /* xaflag */
		0xBA000400U | (0U << 15) | (9U << 5) | 0xFU,  /* rmif x9, #0, #0xf */
		0xBA000400U | (7U << 15) | (9U << 5) | 0xAU,  /* rmif x9, #7, #0xa */
		0xBA000400U | (63U << 15) | (9U << 5) | 0x5U, /* rmif x9, #63, #0x5 */
		0x3A00080DU | (9U << 5),                      /* setf8 w9 */
		0x3A00480DU | (9U << 5),                      /* setf16 w9 */
	};
	static const uint64_t vals[] = {
		0ULL, 1ULL, 0x7FULL, 0x80ULL, 0xFFULL, 0x100ULL, 0x17FULL, 0x180ULL,
		0x7FFFULL, 0x8000ULL, 0xFFFFULL, 0x10000ULL, 0x17FFFULL, 0x18000ULL,
		0xDEADBEEFCAFEBABEULL, 0x8000000000000003ULL, ~0ULL,
	};

	for (uint32_t f = 0; f < 16U; f++) {
		for (size_t i = 0; i < sizeof(vals) / sizeof(vals[0]); i++) {
			for (uint32_t w = 0; w < 8U; w++) {
				uint32_t hw = hw_flagm_nzcv(w, f, vals[i]);
				test_vm_t vm;
				vm_init(&vm);
				vm.cpsr = f << 28;
				vm.x[9] = vals[i];
				EXPECT(arm64_el0_emu_exec(&vm.st, NULL, encs[w]) == ARM64_EL0_EMU_HANDLED);
				EXPECT(((vm.cpsr >> 28) & 0xFU) == hw);
			}
		}
		/* XZR / WZR forms */
		test_vm_t vm;
		vm_init(&vm);
		vm.cpsr = f << 28;
		EXPECT(arm64_el0_emu_exec(&vm.st, NULL, 0xBA000400U | (7U << 15) | (31U << 5) | 0xAU) == ARM64_EL0_EMU_HANDLED);
		EXPECT(((vm.cpsr >> 28) & 0xFU) == (f & ~0xAU));

		vm.cpsr = f << 28;
		EXPECT(arm64_el0_emu_exec(&vm.st, NULL, 0x3A00080DU | (31U << 5)) == ARM64_EL0_EMU_HANDLED);
		EXPECT(((vm.cpsr >> 28) & 0xFU) == (0x4U | (f & 2U)));

		vm.cpsr = f << 28;
		EXPECT(arm64_el0_emu_exec(&vm.st, NULL, 0x3A00480DU | (31U << 5)) == ARM64_EL0_EMU_HANDLED);
		EXPECT(((vm.cpsr >> 28) & 0xFU) == (0x4U | (f & 2U)));
	}
}

/* ============================================================================
 * 7. FEAT_LRCPC2 Differential Testing vs Real Hardware + Fault & Alignment Safety
 * ============================================================================ */

typedef struct mock_mem {
	uint8_t  buf[1024];
	uint64_t base_va;
	bool     force_fault;
	uint64_t read_count;
	uint64_t write_count;
} mock_mem_t;

static int
mock_mem_read(void *opaque, uint64_t orig_addr, uint32_t bytes,
    uint64_t *val_out, uint64_t *fault_addr_out)
{
	mock_mem_t *m = (mock_mem_t *)opaque;
	m->read_count++;
	if (m->force_fault || orig_addr < m->base_va ||
	    orig_addr - m->base_va + bytes > sizeof(m->buf)) {
		*fault_addr_out = orig_addr;
		return -1;
	}
	uint64_t v = 0;
	memcpy(&v, m->buf + (orig_addr - m->base_va), bytes);
	*val_out = v;
	return 0;
}

static int
mock_mem_write(void *opaque, uint64_t orig_addr, uint32_t bytes,
    uint64_t val, uint64_t *fault_addr_out)
{
	mock_mem_t *m = (mock_mem_t *)opaque;
	m->write_count++;
	if (m->force_fault || orig_addr < m->base_va ||
	    orig_addr - m->base_va + bytes > sizeof(m->buf)) {
		*fault_addr_out = orig_addr;
		return -1;
	}
	memcpy(m->buf + (orig_addr - m->base_va), &val, bytes);
	return 0;
}

static uint32_t
enc_lrcpc2(uint32_t sz, uint32_t opc, int32_t imm9, uint32_t rn, uint32_t rt)
{
	return (sz << 30) | 0x19000000U | (opc << 22) |
	    (((uint32_t)imm9 & 0x1FFU) << 12) | (rn << 5) | rt;
}

static void
test_lrcpc2(void)
{
	mock_mem_t mem;
	memset(&mem, 0, sizeof(mem));
	mem.base_va = 0x100000000ULL;
	for (size_t i = 0; i < sizeof(mem.buf); i++) {
		mem.buf[i] = (uint8_t)(0x80U + (i * 37U));
	}

	uint8_t hw_buf[1024] __attribute__((aligned(64)));
	memcpy(hw_buf, mem.buf, sizeof(hw_buf));

	arm64_el0_emu_io_t io;
	memset(&io, 0, sizeof(io));
	io.mem_read = mock_mem_read;
	io.mem_write = mock_mem_write;
	io.opaque = &mem;

	/* Compare all 7 LDAPUR* load variants against real hardware */
	static const int32_t offsets[] = { -256, -19, -13, -1, 0, 1, 3, 17, 255 };
	for (size_t oi = 0; oi < sizeof(offsets) / sizeof(offsets[0]); oi++) {
		int32_t off = offsets[oi];
		uint64_t mid_va = mem.base_va + 512ULL;
		uint8_t *hw_mid = hw_buf + 512;

		for (uint32_t sz = 0; sz < 4U; sz++) {
			for (uint32_t opc = 1U; opc < 4U; opc++) {
				if ((sz == 3U && opc >= 2U) || (sz == 2U && opc == 3U)) {
					test_vm_t vm;
					vm_init(&vm);
					vm.x[9] = mid_va;
					EXPECT(arm64_el0_emu_exec(&vm.st, &io, enc_lrcpc2(sz, opc, off, 9U, 10U))
					    == ARM64_EL0_EMU_UNHANDLED);
					continue;
				}
				/* Compute exact architectural expectation from hw_mid + off */
				uint32_t bytes = 1U << sz;
				uint64_t raw = 0;
				memcpy(&raw, hw_mid + off, bytes);
				uint64_t exp = raw;
				if (opc == 2U) {
					uint32_t sh = 64U - 8U * bytes;
					exp = (uint64_t)((int64_t)(raw << sh) >> sh);
				} else if (opc == 3U) {
					uint32_t sh = 64U - 8U * bytes;
					exp = (uint64_t)(uint32_t)((int64_t)(raw << sh) >> sh);
				}

				/* Cross-check representative hardware execution for imm9=17 and -19 */
				if (off == 17 && sz == 0 && opc == 2) {
					uint64_t hw_val = 0;
					__asm__ volatile("ldapursb %0, [%1, #17]" : "=r"(hw_val) : "r"(hw_mid) : "memory");
					EXPECT(hw_val == exp);
				}
				if (off == -19 && sz == 1 && opc == 3) {
					uint64_t hw_val = 0;
					__asm__ volatile("ldapursh %w0, [%1, #-19]" : "=r"(hw_val) : "r"(hw_mid) : "memory");
					EXPECT(hw_val == exp);
				}
				if (off == 17 && sz == 2 && opc == 2) {
					uint64_t hw_val = 0;
					__asm__ volatile("ldapursw %0, [%1, #17]" : "=r"(hw_val) : "r"(hw_mid) : "memory");
					EXPECT(hw_val == exp);
				}
				if (off == -13 && sz == 3 && opc == 1) {
					uint64_t hw_val = 0;
					__asm__ volatile("ldapur %0, [%1, #-13]" : "=r"(hw_val) : "r"(hw_mid) : "memory");
					EXPECT(hw_val == exp);
				}

				test_vm_t vm;
				vm_init(&vm);
				vm.x[9] = mid_va;
				vm.x[10] = 0xAAAAAAAAAAAAAAAAULL;
				EXPECT(arm64_el0_emu_exec(&vm.st, &io, enc_lrcpc2(sz, opc, off, 9U, 10U))
				    == ARM64_EL0_EMU_HANDLED);
				EXPECT(vm.x[10] == exp);
				EXPECT(vm.st.written_gpr == 10);
			}
		}
	}

	/* STLUR{B,H,,} store variants + SP base (rn=31) + XZR (rt=31) */
	for (uint32_t sz = 0; sz < 4U; sz++) {
		test_vm_t vm;
		vm_init(&vm);
		vm.sp = mem.base_va + 512ULL; /* 16-byte aligned */
		uint64_t pat = 0x1122334455667788ULL ^ ((uint64_t)sz << 56);
		vm.x[10] = pat;
		EXPECT(arm64_el0_emu_exec(&vm.st, &io, enc_lrcpc2(sz, 0U, -16, 31U, 10U))
		    == ARM64_EL0_EMU_HANDLED);

		vm.x[11] = 0xAAAAAAAAAAAAAAAAULL;
		EXPECT(arm64_el0_emu_exec(&vm.st, &io, enc_lrcpc2(sz, 1U, -16, 31U, 11U))
		    == ARM64_EL0_EMU_HANDLED);
		uint64_t mask = (sz == 3U) ? ~0ULL : ((1ULL << (8U << sz)) - 1ULL);
		EXPECT(vm.x[11] == (pat & mask));

		/* Store XZR writes zero */
		EXPECT(arm64_el0_emu_exec(&vm.st, &io, enc_lrcpc2(sz, 0U, -16, 31U, 31U))
		    == ARM64_EL0_EMU_HANDLED);
		EXPECT(arm64_el0_emu_exec(&vm.st, &io, enc_lrcpc2(sz, 1U, -16, 31U, 11U))
		    == ARM64_EL0_EMU_HANDLED);
		EXPECT(vm.x[11] == 0ULL);
	}

	/* Misaligned SP (rn=31) must return SP_ALIGN without reading memory */
	{
		test_vm_t vm;
		vm_init(&vm);
		vm.sp = mem.base_va + 520ULL; /* 8-byte aligned, NOT 16-byte aligned */
		uint64_t before = mem.read_count;
		EXPECT(arm64_el0_emu_exec(&vm.st, &io, enc_lrcpc2(3U, 1U, 0, 31U, 10U))
		    == ARM64_EL0_EMU_SP_ALIGN);
		EXPECT(mem.read_count == before);
	}

	/* Load to XZR (rt=31) MUST still access memory and fault on bad address */
	{
		test_vm_t vm;
		vm_init(&vm);
		vm.x[9] = 0xDEAD0000ULL;
		uint64_t before = mem.read_count;
		EXPECT(arm64_el0_emu_exec(&vm.st, &io, enc_lrcpc2(3U, 1U, 24, 9U, 31U))
		    == ARM64_EL0_EMU_FAULT);
		EXPECT(mem.read_count == before + 1U);
		EXPECT(vm.st.fault_addr == 0xDEAD0018ULL);
	}

	/* Faulting load must NOT clobber Rt */
	{
		test_vm_t vm;
		vm_init(&vm);
		vm.x[9] = 0xDEAD0000ULL;
		vm.x[10] = 0x13579BDF2468ACE0ULL;
		EXPECT(arm64_el0_emu_exec(&vm.st, &io, enc_lrcpc2(3U, 1U, -16, 9U, 10U))
		    == ARM64_EL0_EMU_FAULT);
		EXPECT(vm.x[10] == 0x13579BDF2468ACE0ULL);
		EXPECT(vm.st.fault_addr == 0xDEACFFF0ULL);
	}
}

/* ============================================================================
 * 8. FEAT_SB, FEAT_DIT, FEAT_ECV & Negative Unhandled Tests
 * ============================================================================ */

static uint64_t g_sb_calls = 0;

static void
mock_sb(void *opaque)
{
	(void)opaque;
	g_sb_calls++;
}

static uint64_t
mock_cntvct(void *opaque)
{
	(void)opaque;
	uint64_t v = 0;
	__asm__ volatile("isb\nmrs %0, cntvct_el0" : "=r"(v));
	return v;
}

static uint64_t
mock_cntpct(void *opaque)
{
	(void)opaque;
	return 0x0123456789ABCDEFULL;
}

static void
test_sb_dit_ecv_and_negative(void)
{
	arm64_el0_emu_io_t io;
	memset(&io, 0, sizeof(io));
	io.speculation_barrier = mock_sb;
	io.read_cntvct = mock_cntvct;
	io.read_cntpct = mock_cntpct;

	test_vm_t vm;
	vm_init(&vm);

	/* SB */
	g_sb_calls = 0;
	vm.cpsr = 0xA0000000U;
	EXPECT(arm64_el0_emu_exec(&vm.st, &io, 0xD50330FFU) == ARM64_EL0_EMU_HANDLED);
	EXPECT(g_sb_calls == 1U);
	EXPECT(vm.cpsr == 0xA0000000U);

	/* Real hardware DIT round-trip parity */
	uint64_t hw_dit0 = 0, hw_dit1 = 0;
	__asm__ volatile(
		"msr dit, #1\n"
		"mrs %[d1], dit\n"
		"msr dit, #0\n"
		"mrs %[d0], dit\n"
		: [d1] "=r"(hw_dit1), [d0] "=r"(hw_dit0)
	);
	EXPECT(hw_dit1 == (1ULL << 24));
	EXPECT(hw_dit0 == 0ULL);

	/* Emulated MSR DIT #1 -> MRS x5 DIT -> MSR DIT x6 -> MRS x5 DIT (both exec and msr_trap) */
	EXPECT(arm64_el0_emu_exec(&vm.st, &io, 0xD503415FU) == ARM64_EL0_EMU_HANDLED); /* msr dit, #1 */
	EXPECT(arm64_el0_emu_exec(&vm.st, &io, 0xD53B42A5U) == ARM64_EL0_EMU_HANDLED); /* mrs x5, dit */
	EXPECT(vm.x[5] == hw_dit1);

	EXPECT(arm64_el0_emu_msr_trap(&vm.st, &io, 0xD503405FU) == ARM64_EL0_EMU_HANDLED); /* msr dit, #0 */
	EXPECT(arm64_el0_emu_msr_trap(&vm.st, &io, 0xD53B42A5U) == ARM64_EL0_EMU_HANDLED); /* mrs x5, dit */
	EXPECT(vm.x[5] == hw_dit0);

	vm.x[6] = 1ULL << 24;
	EXPECT(arm64_el0_emu_msr_trap(&vm.st, &io, 0xD51B42A6U) == ARM64_EL0_EMU_HANDLED); /* msr dit, x6 */
	EXPECT(arm64_el0_emu_msr_trap(&vm.st, &io, 0xD53B42A5U) == ARM64_EL0_EMU_HANDLED); /* mrs x5, dit */
	EXPECT(vm.x[5] == (1ULL << 24));

	/* MSR DIT, XZR clears DIT; MRS XZR, DIT succeeds without writing GPR */
	EXPECT(arm64_el0_emu_exec(&vm.st, &io, 0xD51B42BFU) == ARM64_EL0_EMU_HANDLED);
	EXPECT(vm.dit == 0U);
	EXPECT(arm64_el0_emu_exec(&vm.st, &io, 0xD53B42BFU) == ARM64_EL0_EMU_HANDLED);
	EXPECT(vm.st.written_gpr == -1);

	/* CNTVCTSS_EL0 monotonic parity with real hardware CNTVCTSS_EL0 */
	uint64_t t_before = 0, t_after = 0;
	__asm__ volatile("mrs %0, cntvctss_el0" : "=r"(t_before));
	EXPECT(arm64_el0_emu_exec(&vm.st, &io, 0xD53BE0C5U) == ARM64_EL0_EMU_HANDLED); /* mrs x5, cntvctss_el0 */
	__asm__ volatile("mrs %0, cntvctss_el0" : "=r"(t_after));
	EXPECT(vm.x[5] >= t_before && vm.x[5] <= t_after);

	/* Also via arm64_el0_emu_msr_trap */
	EXPECT(arm64_el0_emu_msr_trap(&vm.st, &io, 0xD53BE0A7U) == ARM64_EL0_EMU_HANDLED); /* mrs x7, cntpctss_el0 */
	EXPECT(vm.x[7] == 0x0123456789ABCDEFULL);

	/* Negative tests: unknown/unallocated encodings & NULL qregs safety */
	static const uint32_t unknown_insns[] = {
		0x00000000U, /* UDF #0 */
		0xD503201FU, /* NOP */
		0xD4200000U, /* BRK #0 */
		0x8B010000U, /* ADD x0, x0, x1 */
		0xCE400000U, /* unallocated in 0xCE space */
		0xCE608C00U ^ 0x400U, /* SHA512SU1 vs unalloc check -> 0xCE608800 is SHA512SU1, test 0xCE609000 */
		0xCE609000U, /* unallocated in 0xCE60 space */
		0xD5380000U, /* MRS x0, MIDR_EL1 (EL1-only sysreg, must NOT be emulated!) */
		0x2E22EC20U, /* U=1 with bit13=1 (NOT FMLAL/FMLAL2!) */
		0x0E22CC20U, /* U=0 with bit13=0 (NOT FMLAL/FMLAL2!) */
		0x2F820020U, /* U=1 with bit15=0 (NOT FHM elem!) */
	};
	for (size_t i = 0; i < sizeof(unknown_insns) / sizeof(unknown_insns[0]); i++) {
		if (unknown_insns[i] == 0xCE608800U) {
			continue;
		}
		EXPECT(arm64_el0_emu_exec(&vm.st, &io, unknown_insns[i]) == ARM64_EL0_EMU_UNHANDLED);
	}

	/* NULL qregs must fail closed without dereferencing */
	vm.st.qregs = NULL;
	EXPECT(arm64_el0_emu_exec(&vm.st, &io, 0x1E284020U) == ARM64_EL0_EMU_UNHANDLED);
	EXPECT(arm64_el0_emu_exec(&vm.st, &io, 0x0E22EC20U) == ARM64_EL0_EMU_UNHANDLED);
	EXPECT(arm64_el0_emu_exec(&vm.st, &io, 0xCE628020U) == ARM64_EL0_EMU_UNHANDLED);
	EXPECT(arm64_el0_emu_exec(&vm.st, &io, 0x0E829420U) == ARM64_EL0_EMU_UNHANDLED);
}

int
main(void)
{
	test_frintts();
	test_fhm();
	test_sha512();
	test_dotprod();
	test_sha3();
	test_flagm();
	test_lrcpc2();
	test_sb_dit_ecv_and_negative();

	if (g_fails != 0) {
		fprintf(stderr, "arm64_el0_emu differential test: %" PRIu64 " FAILED out of %" PRIu64 " checks\n",
		    g_fails, g_checks);
		return 1;
	}
	printf("arm64_el0_emu differential test PASS: %" PRIu64 " checks, 0 failures\n", g_checks);
	return 0;
}
