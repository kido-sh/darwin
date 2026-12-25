/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */

#include "arm64_el0_emu.h"

#ifdef KERNEL
#include <arm/thread.h>
#include <arm64/proc_reg.h>
#include <kern/thread.h>
#include <mach/machine/thread_status.h>
#include <machine/atomic.h>
#include <string.h>

extern int copyin_user_unpriv(const user_addr_t user_addr, uint64_t *kernel_addr, vm_size_t nbytes);
extern int copyout_user_unpriv(uint64_t value, user_addr_t user_addr, vm_size_t nbytes);
#else
#include <stddef.h>
#include <string.h>
#endif /* KERNEL */

/* FPCR bit positions */
#define FPCR_FZ16_BIT   (1U << 19)
#define FPCR_RMODE_SH   22U
#define FPCR_RMODE_MASK 3U
#define FPCR_FZ_BIT     (1U << 24)
#define FPCR_DN_BIT     (1U << 25)

#define FPCR_RMODE_RN   0U
#define FPCR_RMODE_RP   1U
#define FPCR_RMODE_RM   2U
#define FPCR_RMODE_RZ   3U

/* FPSR cumulative exception flags */
#define FPSR_IOC_BIT    (1U << 0)
#define FPSR_OFC_BIT    (1U << 2)
#define FPSR_UFC_BIT    (1U << 3)
#define FPSR_IXC_BIT    (1U << 4)
#define FPSR_IDC_BIT    (1U << 7)

/* Default quiet NaNs and -2^(N-1) constants */
#define F32_DEFAULT_QNAN        0x7FC00000U
#define F32_POS_INF             0x7F800000U
#define F32_MAX_FINITE          0x7F7FFFFFU
#define F32_ONE                 0x3F800000U
#define F32_NEG_2_31            0xCF000000U
#define F32_NEG_2_63            0xDF000000U

#define F64_ONE                 0x3FF0000000000000ULL
#define F64_NEG_2_31            0xC1E0000000000000ULL
#define F64_NEG_2_63            0xC3E0000000000000ULL

static inline uint64_t
emu_get_x(const arm64_el0_emu_state_t *st, uint32_t r)
{
	if (r < 29U) {
		return st->x[r];
	}
	if (r == 29U) {
		return *st->fp;
	}
	if (r == 30U) {
		return *st->lr;
	}
	return 0ULL;
}

static inline uint64_t
emu_get_base(const arm64_el0_emu_state_t *st, uint32_t r)
{
	if (r == 31U) {
		return *st->sp;
	}
	return emu_get_x(st, r);
}

static inline void
emu_set_x(arm64_el0_emu_state_t *st, uint32_t r, uint64_t v)
{
	if (r < 29U) {
		st->x[r] = v;
		st->written_gpr = (int32_t)r;
	} else if (r == 29U) {
		*st->fp = v;
		st->written_gpr = 29;
	} else if (r == 30U) {
		*st->lr = v;
		st->written_gpr = 30;
	}
}

static inline void
emu_read_q(const arm64_el0_emu_state_t *st, uint32_t r, void *dst)
{
	const uint8_t *base = (const uint8_t *)st->qregs;
	memcpy(dst, base + ((size_t)(r & 31U) * 16U), 16U);
}

static inline void
emu_write_q(arm64_el0_emu_state_t *st, uint32_t r, const void *src)
{
	uint8_t *base = (uint8_t *)st->qregs;
	memcpy(base + ((size_t)(r & 31U) * 16U), src, 16U);
}

static inline uint64_t
emu_ror64(uint64_t x, uint32_t sh)
{
	sh &= 63U;
	return sh ? ((x >> sh) | (x << (64U - sh))) : x;
}

static inline int64_t
emu_sext(uint64_t v, uint32_t bytes)
{
	uint32_t sh = 64U - (8U * bytes);
	return (int64_t)(v << sh) >> sh;
}

static inline uint32_t
emu_clz32(uint32_t x)
{
	uint32_t n = 0;
	if (x == 0U) {
		return 32U;
	}
	if ((x & 0xFFFF0000U) == 0U) { n += 16U; x <<= 16; }
	if ((x & 0xFF000000U) == 0U) { n += 8U;  x <<= 8;  }
	if ((x & 0xF0000000U) == 0U) { n += 4U;  x <<= 4;  }
	if ((x & 0xC0000000U) == 0U) { n += 2U;  x <<= 2;  }
	if ((x & 0x80000000U) == 0U) { n += 1U; }
	return n;
}

/* ============================================================================
 * FEAT_FRINTTS: FRINT32Z, FRINT32X, FRINT64Z, FRINT64X (scalar & AdvSIMD)
 * ============================================================================ */

static uint32_t
emu_frint_f32(uint32_t bits, uint32_t fpcr, bool is64, bool use_fpcr_rm, uint32_t *fpsr)
{
	const uint32_t sign = bits >> 31;
	const uint32_t sign_bit = sign << 31;
	const uint32_t exp = (bits >> 23) & 0xFFU;
	const uint32_t frac = bits & 0x7FFFFFU;
	const uint32_t oob_val = is64 ? F32_NEG_2_63 : F32_NEG_2_31;
	const int32_t limit_exp = is64 ? 63 : 31;
	const uint32_t rmode = use_fpcr_rm ? ((fpcr >> FPCR_RMODE_SH) & FPCR_RMODE_MASK) : FPCR_RMODE_RZ;
	const bool fz = (fpcr & FPCR_FZ_BIT) != 0U;

	if (exp == 0xFFU) {
		*fpsr |= FPSR_IOC_BIT;
		return oob_val;
	}
	if (exp == 0U) {
		if (frac == 0U) {
			return bits;
		}
		if (fz) {
			*fpsr |= FPSR_IDC_BIT;
			return sign_bit;
		}
		*fpsr |= FPSR_IXC_BIT;
		if ((rmode == FPCR_RMODE_RP && !sign) || (rmode == FPCR_RMODE_RM && sign)) {
			return sign_bit | F32_ONE;
		}
		return sign_bit;
	}

	const int32_t e = (int32_t)exp - 127;
	if (e < 0) {
		bool round_up = false;
		if (rmode == FPCR_RMODE_RN) {
			round_up = (e == -1 && frac != 0U);
		} else if (rmode == FPCR_RMODE_RP) {
			round_up = !sign;
		} else if (rmode == FPCR_RMODE_RM) {
			round_up = (sign != 0U);
		}
		*fpsr |= FPSR_IXC_BIT;
		return round_up ? (sign_bit | F32_ONE) : sign_bit;
	}

	if (e < 23) {
		const uint32_t fbits = (uint32_t)(23 - e);
		const uint32_t low_mask = (1U << fbits) - 1U;
		const uint32_t low = frac & low_mask;
		if (low == 0U) {
			return bits;
		}
		const uint32_t half = 1U << (fbits - 1U);
		const uint32_t mant = (1U << 23) | frac;
		const uint32_t lsb = (mant >> fbits) & 1U;
		bool inc = false;
		if (rmode == FPCR_RMODE_RN) {
			inc = (low > half) || (low == half && lsb != 0U);
		} else if (rmode == FPCR_RMODE_RP) {
			inc = !sign;
		} else if (rmode == FPCR_RMODE_RM) {
			inc = (sign != 0U);
		}
		uint32_t res = (bits & ~low_mask) + (inc ? (1U << fbits) : 0U);
		*fpsr |= FPSR_IXC_BIT;
		return res;
	}

	/* e >= 23: already an exact integer; check signed N-bit bounds [-2^(N-1), 2^(N-1) - 1]. */
	if (e > limit_exp || (e == limit_exp && (!sign || frac != 0U))) {
		*fpsr |= FPSR_IOC_BIT;
		return oob_val;
	}
	return bits;
}

static uint64_t
emu_frint_f64(uint64_t bits, uint32_t fpcr, bool is64, bool use_fpcr_rm, uint32_t *fpsr)
{
	const uint64_t sign = bits >> 63;
	const uint64_t sign_bit = sign << 63;
	const uint32_t exp = (uint32_t)((bits >> 52) & 0x7FFU);
	const uint64_t frac = bits & 0x000FFFFFFFFFFFFFULL;
	const uint64_t oob_val = is64 ? F64_NEG_2_63 : F64_NEG_2_31;
	const int32_t limit_exp = is64 ? 63 : 31;
	const uint32_t rmode = use_fpcr_rm ? ((fpcr >> FPCR_RMODE_SH) & FPCR_RMODE_MASK) : FPCR_RMODE_RZ;
	const bool fz = (fpcr & FPCR_FZ_BIT) != 0U;

	if (exp == 0x7FFU) {
		*fpsr |= FPSR_IOC_BIT;
		return oob_val;
	}
	if (exp == 0U) {
		if (frac == 0ULL) {
			return bits;
		}
		if (fz) {
			*fpsr |= FPSR_IDC_BIT;
			return sign_bit;
		}
		*fpsr |= FPSR_IXC_BIT;
		if ((rmode == FPCR_RMODE_RP && !sign) || (rmode == FPCR_RMODE_RM && sign)) {
			return sign_bit | F64_ONE;
		}
		return sign_bit;
	}

	const int32_t e = (int32_t)exp - 1023;
	if (e < 0) {
		bool round_up = false;
		if (rmode == FPCR_RMODE_RN) {
			round_up = (e == -1 && frac != 0ULL);
		} else if (rmode == FPCR_RMODE_RP) {
			round_up = !sign;
		} else if (rmode == FPCR_RMODE_RM) {
			round_up = (sign != 0ULL);
		}
		*fpsr |= FPSR_IXC_BIT;
		return round_up ? (sign_bit | F64_ONE) : sign_bit;
	}

	if (e < 52) {
		const uint32_t fbits = (uint32_t)(52 - e);
		const uint64_t low_mask = (1ULL << fbits) - 1ULL;
		const uint64_t low = frac & low_mask;
		uint64_t res = bits;
		if (low != 0ULL) {
			const uint64_t half = 1ULL << (fbits - 1U);
			const uint64_t mant = (1ULL << 52) | frac;
			const uint64_t lsb = (mant >> fbits) & 1ULL;
			bool inc = false;
			if (rmode == FPCR_RMODE_RN) {
				inc = (low > half) || (low == half && lsb != 0ULL);
			} else if (rmode == FPCR_RMODE_RP) {
				inc = !sign;
			} else if (rmode == FPCR_RMODE_RM) {
				inc = (sign != 0ULL);
			}
			res = (bits & ~low_mask) + (inc ? (1ULL << fbits) : 0ULL);
		}
		const int32_t re = (int32_t)((res >> 52) & 0x7FFU) - 1023;
		const uint64_t rfrac = res & 0x000FFFFFFFFFFFFFULL;
		if (re > limit_exp || (re == limit_exp && (!sign || rfrac != 0ULL))) {
			*fpsr |= FPSR_IOC_BIT;
			return oob_val;
		}
		if (low != 0ULL) {
			*fpsr |= FPSR_IXC_BIT;
		}
		return res;
	}

	if (e > limit_exp || (e == limit_exp && (!sign || frac != 0ULL))) {
		*fpsr |= FPSR_IOC_BIT;
		return oob_val;
	}
	return bits;
}

static arm64_el0_emu_result_t
emu_frintts(arm64_el0_emu_state_t *st, uint32_t instr)
{
	/* Scalar: 0001_1110_ff10_100s_e100_00nn_nnnd_dddd, ftype in {0, 1} */
	if ((instr & 0xFF3E7C00U) == 0x1E284000U) {
		uint32_t ftype = (instr >> 22) & 3U;
		if (ftype > 1U) {
			return ARM64_EL0_EMU_UNHANDLED;
		}
		if (st->qregs == NULL || st->fpcr == NULL || st->fpsr == NULL) {
			return ARM64_EL0_EMU_UNHANDLED;
		}
		uint32_t rd = instr & 0x1FU;
		uint32_t rn = (instr >> 5) & 0x1FU;
		bool is64 = ((instr >> 16) & 1U) != 0U;
		bool use_fpcr_rm = ((instr >> 15) & 1U) != 0U;
		uint32_t fpcr = *st->fpcr;
		uint32_t fpsr = *st->fpsr;
		uint64_t src[2], dst[2] = { 0ULL, 0ULL };

		emu_read_q(st, rn, src);
		if (ftype == 0U) {
			uint32_t r = emu_frint_f32((uint32_t)src[0], fpcr, is64, use_fpcr_rm, &fpsr);
			dst[0] = (uint64_t)r;
		} else {
			dst[0] = emu_frint_f64(src[0], fpcr, is64, use_fpcr_rm, &fpsr);
		}
		emu_write_q(st, rd, dst);
		*st->fpsr = fpsr;
		return ARM64_EL0_EMU_HANDLED;
	}

	/* AdvSIMD vector: 0QU0_1110_0s10_0001_111m_10nn_nnnd_dddd */
	if ((instr & 0x9FBFEC00U) == 0x0E21E800U) {
		bool q = ((instr >> 30) & 1U) != 0U;
		bool use_fpcr_rm = ((instr >> 29) & 1U) != 0U;
		bool is_f64 = ((instr >> 22) & 1U) != 0U;
		bool is64 = ((instr >> 12) & 1U) != 0U;
		if (is_f64 && !q) {
			return ARM64_EL0_EMU_UNHANDLED;
		}
		if (st->qregs == NULL || st->fpcr == NULL || st->fpsr == NULL) {
			return ARM64_EL0_EMU_UNHANDLED;
		}
		uint32_t rd = instr & 0x1FU;
		uint32_t rn = (instr >> 5) & 0x1FU;
		uint32_t fpcr = *st->fpcr;
		uint32_t fpsr = *st->fpsr;

		if (is_f64) {
			uint64_t src[2], dst[2];
			emu_read_q(st, rn, src);
			dst[0] = emu_frint_f64(src[0], fpcr, is64, use_fpcr_rm, &fpsr);
			dst[1] = emu_frint_f64(src[1], fpcr, is64, use_fpcr_rm, &fpsr);
			emu_write_q(st, rd, dst);
		} else {
			uint32_t src[4], dst[4] = { 0U, 0U, 0U, 0U };
			uint32_t lanes = q ? 4U : 2U;
			emu_read_q(st, rn, src);
			for (uint32_t i = 0; i < lanes; i++) {
				dst[i] = emu_frint_f32(src[i], fpcr, is64, use_fpcr_rm, &fpsr);
			}
			emu_write_q(st, rd, dst);
		}
		*st->fpsr = fpsr;
		return ARM64_EL0_EMU_HANDLED;
	}

	return ARM64_EL0_EMU_UNHANDLED;
}

/* ============================================================================
 * FEAT_FHM: FMLAL, FMLAL2, FMLSL, FMLSL2 (AdvSIMD vector & by-element)
 * Pure-integer bit-exact single-rounding IEEE-754 FP16*FP16 + FP32 FMA.
 * ============================================================================ */

enum emu_fp_class {
	FP_CLS_ZERO   = 0,
	FP_CLS_FINITE = 1,
	FP_CLS_INF    = 2,
	FP_CLS_QNAN   = 3,
	FP_CLS_SNAN   = 4,
};

typedef struct emu_f32_unpacked {
	uint32_t          raw;
	uint32_t          sign;
	int32_t           exp;    /* unbiased exponent for normalized significand */
	uint32_t          mant;   /* normalized significand with bit 23 set (for FP_CLS_FINITE) */
	enum emu_fp_class cls;
} emu_f32_unpacked_t;

static void
emu_unpack_f16_to_f32(uint16_t h, bool fz16, emu_f32_unpacked_t *out)
{
	uint32_t s = ((uint32_t)h >> 15) & 1U;
	uint32_t e = ((uint32_t)h >> 10) & 0x1FU;
	uint32_t f = (uint32_t)h & 0x3FFU;

	out->sign = s;
	out->exp = 0;
	out->mant = 0;

	if (e == 31U) {
		out->raw = (s << 31) | F32_POS_INF | (f << 13);
		if (f == 0U) {
			out->cls = FP_CLS_INF;
		} else if ((f & 0x200U) != 0U) {
			out->cls = FP_CLS_QNAN;
		} else {
			out->cls = FP_CLS_SNAN;
		}
		return;
	}

	if (e == 0U) {
		if (f == 0U || fz16) {
			out->raw = s << 31;
			out->cls = FP_CLS_ZERO;
			return;
		}
		/* Normalize FP16 subnormal into exact FP32 normal. */
		uint32_t lz = emu_clz32(f) - 21U; /* 1..10 so bit 10 becomes 1 */
		uint32_t norm = f << lz;
		int32_t unb = -14 - (int32_t)lz;
		out->exp = unb;
		out->mant = norm << 13; /* bit 23 set */
		out->raw = (s << 31) | ((uint32_t)(unb + 127) << 23) | (out->mant & 0x7FFFFFU);
		out->cls = FP_CLS_FINITE;
		return;
	}

	int32_t unb = (int32_t)e - 15;
	out->exp = unb;
	out->mant = (1U << 23) | (f << 13);
	out->raw = (s << 31) | ((uint32_t)(unb + 127) << 23) | (f << 13);
	out->cls = FP_CLS_FINITE;
}

static uint32_t
emu_fhm_lane(uint32_t acc, uint16_t h1, uint16_t h2, bool is_sub, uint32_t fpcr, uint32_t *fpsr)
{
	const uint32_t rmode = (fpcr >> FPCR_RMODE_SH) & FPCR_RMODE_MASK;
	const bool fz = (fpcr & FPCR_FZ_BIT) != 0U;
	const bool dn = (fpcr & FPCR_DN_BIT) != 0U;
	const bool fz16 = (fpcr & FPCR_FZ16_BIT) != 0U;

	if (is_sub) {
		h1 ^= 0x8000U;
	}

	emu_f32_unpacked_t op1, op2;
	emu_unpack_f16_to_f32(h1, fz16, &op1);
	emu_unpack_f16_to_f32(h2, fz16, &op2);

	/* Classify FP32 accumulator */
	uint32_t as = acc >> 31;
	uint32_t ae = (acc >> 23) & 0xFFU;
	uint32_t af = acc & 0x7FFFFFU;
	enum emu_fp_class acls;
	bool acc_was_subnormal = false;

	if (ae == 0xFFU) {
		if (af == 0U) {
			acls = FP_CLS_INF;
		} else if ((af & 0x00400000U) != 0U) {
			acls = FP_CLS_QNAN;
		} else {
			acls = FP_CLS_SNAN;
		}
	} else if (ae == 0U) {
		if (af == 0U) {
			acls = FP_CLS_ZERO;
		} else {
			acc_was_subnormal = true;
			acls = FP_CLS_FINITE;
		}
	} else {
		acls = FP_CLS_FINITE;
	}

	/* Flush FP32 subnormal accumulator during FPUnpack (before NaN/invalid checks). */
	if (acc_was_subnormal && fz) {
		*fpsr |= FPSR_IDC_BIT;
		acc = as << 31;
		af = 0U;
		acls = FP_CLS_ZERO;
		acc_was_subnormal = false;
	}

	/* ARMv8 FPMulAdd NaN & invalid-product precedence:
	 * 1. SNaN in order: acc, op1, op2
	 * 2. 0 * Inf or Inf * 0 (always default NaN + IOC, even if acc is QNaN)
	 * 3. QNaN in order: acc, op1, op2
	 */
	if (acls == FP_CLS_SNAN) {
		*fpsr |= FPSR_IOC_BIT;
		return dn ? F32_DEFAULT_QNAN : (acc | 0x00400000U);
	}
	if (op1.cls == FP_CLS_SNAN) {
		*fpsr |= FPSR_IOC_BIT;
		return dn ? F32_DEFAULT_QNAN : (op1.raw | 0x00400000U);
	}
	if (op2.cls == FP_CLS_SNAN) {
		*fpsr |= FPSR_IOC_BIT;
		return dn ? F32_DEFAULT_QNAN : (op2.raw | 0x00400000U);
	}
	if ((op1.cls == FP_CLS_ZERO && op2.cls == FP_CLS_INF) ||
	    (op1.cls == FP_CLS_INF && op2.cls == FP_CLS_ZERO)) {
		*fpsr |= FPSR_IOC_BIT;
		return F32_DEFAULT_QNAN;
	}
	if (acls == FP_CLS_QNAN) {
		return dn ? F32_DEFAULT_QNAN : acc;
	}
	if (op1.cls == FP_CLS_QNAN) {
		return dn ? F32_DEFAULT_QNAN : op1.raw;
	}
	if (op2.cls == FP_CLS_QNAN) {
		return dn ? F32_DEFAULT_QNAN : op2.raw;
	}

	const uint32_t ps = op1.sign ^ op2.sign;

	/* Infinities */
	if (op1.cls == FP_CLS_INF || op2.cls == FP_CLS_INF) {
		if (acls == FP_CLS_INF && as != ps) {
			*fpsr |= FPSR_IOC_BIT;
			return F32_DEFAULT_QNAN;
		}
		return (ps << 31) | F32_POS_INF;
	}
	if (acls == FP_CLS_INF) {
		return acc;
	}

	/* Product is zero */
	if (op1.cls == FP_CLS_ZERO || op2.cls == FP_CLS_ZERO) {
		if (acls == FP_CLS_ZERO) {
			if (as == ps) {
				return as << 31;
			}
			return (rmode == FPCR_RMODE_RM) ? 0x80000000U : 0x00000000U;
		}
		return acc;
	}

	/* Exact product of two finite nonzero FP16 numbers.
	 * op1.mant and op2.mant have bit 23 set with only bits [23:13] nonzero (11 bits each).
	 * Exact 22-bit product fits cleanly inside a normal FP32 significand (24 bits)
	 * with exponent in [-48, +31].
	 */
	uint32_t m1 = op1.mant >> 13; /* 11 bits: [1024..2047] */
	uint32_t m2 = op2.mant >> 13; /* 11 bits: [1024..2047] */
	uint64_t pm = (uint64_t)m1 * (uint64_t)m2; /* [2^20 .. 2^22 - 1] */
	int32_t pe = op1.exp + op2.exp;
	if (pm >= (1ULL << 21)) {
		pe += 1;
		pm <<= 2;
	} else {
		pm <<= 3;
	}
	/* Now pm has bit 23 set and low 2 bits zero; exact value = (-1)^ps * (pm / 2^23) * 2^pe. */

	if (acls == FP_CLS_ZERO) {
		return (ps << 31) | ((uint32_t)(pe + 127) << 23) | ((uint32_t)pm & 0x7FFFFFU);
	}

	/* Normalize finite nonzero accumulator */
	uint64_t am;
	int32_t ae_u;
	if (acc_was_subnormal) {
		uint32_t lz = emu_clz32(af) - 8U; /* bit 23 becomes 1 */
		am = (uint64_t)af << lz;
		ae_u = -126 - (int32_t)lz;
	} else {
		am = (1ULL << 23) | (uint64_t)af;
		ae_u = (int32_t)ae - 127;
	}

	/* Order by magnitude: (s_hi, e_hi, m_hi) >= (s_lo, e_lo, m_lo) */
	uint32_t s_hi, s_lo;
	int32_t e_hi, e_lo;
	uint64_t m_hi, m_lo;
	if (pe > ae_u || (pe == ae_u && pm >= am)) {
		s_hi = ps; e_hi = pe; m_hi = pm;
		s_lo = as; e_lo = ae_u; m_lo = am;
	} else {
		s_hi = as; e_hi = ae_u; m_hi = am;
		s_lo = ps; e_lo = pe; m_lo = pm;
	}

	/* Exact cancellation to zero */
	if (s_hi != s_lo && e_hi == e_lo && m_hi == m_lo) {
		return (rmode == FPCR_RMODE_RM) ? 0x80000000U : 0x00000000U;
	}

	/* Align with 3 extra low bits (Guard, Round, Sticky). */
	uint64_t hi = m_hi << 3;
	uint64_t lo = m_lo << 3;
	int32_t diff = e_hi - e_lo;
	if (diff >= 64) {
		lo = (lo != 0ULL) ? 1ULL : 0ULL;
	} else if (diff > 0) {
		uint64_t sticky = ((lo & ((1ULL << diff) - 1ULL)) != 0ULL) ? 1ULL : 0ULL;
		lo = (lo >> diff) | sticky;
	}

	uint64_t res_m;
	int32_t res_e = e_hi;
	const uint32_t res_s = s_hi;

	if (s_hi == s_lo) {
		res_m = hi + lo;
		if (res_m >= (1ULL << 27)) {
			uint64_t sticky = res_m & 1ULL;
			res_m = (res_m >> 1) | sticky;
			res_e += 1;
		}
	} else {
		res_m = hi - lo;
		while (res_m < (1ULL << 26)) {
			res_m <<= 1;
			res_e -= 1;
		}
	}

	/* Handle subnormal range (tininess before rounding) */
	bool tiny = (res_e < -126);
	if (tiny) {
		if (fz) {
			*fpsr |= FPSR_UFC_BIT;
			return res_s << 31;
		}
		int32_t shift = -126 - res_e;
		if (shift >= 64) {
			res_m = (res_m != 0ULL) ? 1ULL : 0ULL;
		} else {
			uint64_t sticky = ((res_m & ((1ULL << shift) - 1ULL)) != 0ULL) ? 1ULL : 0ULL;
			res_m = (res_m >> shift) | sticky;
		}
		res_e = -126;
	}

	/* Single IEEE-754 rounding */
	const uint64_t rem = res_m & 7ULL;
	const bool inexact = (rem != 0ULL);
	const uint64_t lsb = (res_m >> 3) & 1ULL;
	bool inc = false;
	if (rmode == FPCR_RMODE_RN) {
		inc = (rem > 4ULL) || (rem == 4ULL && lsb != 0ULL);
	} else if (rmode == FPCR_RMODE_RP) {
		inc = (!res_s && inexact);
	} else if (rmode == FPCR_RMODE_RM) {
		inc = (res_s != 0U && inexact);
	}

	uint32_t sig = (uint32_t)(res_m >> 3) + (inc ? 1U : 0U);
	if (sig >= (1U << 24)) {
		sig >>= 1;
		res_e += 1;
	}

	if (res_e > 127) {
		*fpsr |= FPSR_OFC_BIT | FPSR_IXC_BIT;
		bool to_inf = (rmode == FPCR_RMODE_RN) ||
		    (rmode == FPCR_RMODE_RP && !res_s) ||
		    (rmode == FPCR_RMODE_RM && res_s != 0U);
		return (res_s << 31) | (to_inf ? F32_POS_INF : F32_MAX_FINITE);
	}

	if (inexact) {
		*fpsr |= FPSR_IXC_BIT;
		if (tiny) {
			*fpsr |= FPSR_UFC_BIT;
		}
	}

	if ((sig & (1U << 23)) == 0U) {
		return (res_s << 31) | sig;
	}
	return (res_s << 31) | ((uint32_t)(res_e + 127) << 23) | (sig & 0x7FFFFFU);
}

static arm64_el0_emu_result_t
emu_fhm(arm64_el0_emu_state_t *st, uint32_t instr)
{
	bool is_vec_lo = (instr & 0xBF60FC00U) == 0x0E20EC00U;
	bool is_vec_hi = (instr & 0xBF60FC00U) == 0x2E20CC00U;
	bool is_elem_lo = (instr & 0xBFC0B400U) == 0x0F800000U;
	bool is_elem_hi = (instr & 0xBFC0B400U) == 0x2F808000U;

	if (!is_vec_lo && !is_vec_hi && !is_elem_lo && !is_elem_hi) {
		return ARM64_EL0_EMU_UNHANDLED;
	}
	if (st->qregs == NULL || st->fpcr == NULL || st->fpsr == NULL) {
		return ARM64_EL0_EMU_UNHANDLED;
	}

	const bool is_elem = is_elem_lo || is_elem_hi;
	const bool is_hi = is_vec_hi || is_elem_hi;
	const bool q = ((instr >> 30) & 1U) != 0U;
	const bool is_sub = is_elem ? (((instr >> 14) & 1U) != 0U) : (((instr >> 23) & 1U) != 0U);
	const uint32_t rd = instr & 0x1FU;
	const uint32_t rn = (instr >> 5) & 0x1FU;
	const uint32_t rm = is_elem ? ((instr >> 16) & 0x0FU) : ((instr >> 16) & 0x1FU);
	const uint32_t elem_idx = is_elem
	    ? ((((instr >> 11) & 1U) << 2) | (((instr >> 21) & 1U) << 1) | ((instr >> 20) & 1U))
	    : 0U;

	uint32_t d[4];
	uint16_t n[8], m[8];
	uint32_t fpcr = *st->fpcr;
	uint32_t fpsr = *st->fpsr;
	uint32_t lanes = q ? 4U : 2U;
	uint32_t base = is_hi ? lanes : 0U;

	emu_read_q(st, rd, d);
	emu_read_q(st, rn, n);
	emu_read_q(st, rm, m);

	for (uint32_t i = 0; i < lanes; i++) {
		uint16_t a = n[base + i];
		uint16_t b = is_elem ? m[elem_idx] : m[base + i];
		d[i] = emu_fhm_lane(d[i], a, b, is_sub, fpcr, &fpsr);
	}
	if (!q) {
		d[2] = 0U;
		d[3] = 0U;
	}

	emu_write_q(st, rd, d);
	*st->fpsr = fpsr;
	return ARM64_EL0_EMU_HANDLED;
}

/* ============================================================================
 * FEAT_SHA512 & FEAT_SHA3 (0xCE...... space)
 * ============================================================================ */

static arm64_el0_emu_result_t
emu_sha512_sha3(arm64_el0_emu_state_t *st, uint32_t instr)
{
	if ((instr & 0xFF000000U) != 0xCE000000U) {
		return ARM64_EL0_EMU_UNHANDLED;
	}
	if (st->qregs == NULL) {
		return ARM64_EL0_EMU_UNHANDLED;
	}

	uint32_t rd = instr & 0x1FU;
	uint32_t rn = (instr >> 5) & 0x1FU;
	uint32_t rm = (instr >> 16) & 0x1FU;
	uint64_t x[2], y[2], w[2], res[2];

	/* FEAT_SHA512 */
	if ((instr & 0xFFE0FC00U) == 0xCE608000U) { /* SHA512H */
		emu_read_q(st, rd, x);
		emu_read_q(st, rn, y);
		emu_read_q(st, rm, w);
		uint64_t sig1_0 = emu_ror64(w[1], 14U) ^ emu_ror64(w[1], 18U) ^ emu_ror64(w[1], 41U);
		uint64_t ch_0 = (w[1] & y[0]) ^ (~w[1] & y[1]);
		res[1] = x[1] + sig1_0 + ch_0;
		uint64_t t = res[1] + w[0];
		uint64_t sig1_1 = emu_ror64(t, 14U) ^ emu_ror64(t, 18U) ^ emu_ror64(t, 41U);
		uint64_t ch_1 = (t & w[1]) ^ (~t & y[0]);
		res[0] = x[0] + sig1_1 + ch_1;
		emu_write_q(st, rd, res);
		return ARM64_EL0_EMU_HANDLED;
	}
	if ((instr & 0xFFE0FC00U) == 0xCE608400U) { /* SHA512H2 */
		emu_read_q(st, rd, x);
		emu_read_q(st, rn, y);
		emu_read_q(st, rm, w);
		uint64_t sig0_0 = emu_ror64(w[0], 28U) ^ emu_ror64(w[0], 34U) ^ emu_ror64(w[0], 39U);
		uint64_t maj_0 = (y[0] & w[1]) ^ (y[0] & w[0]) ^ (w[1] & w[0]);
		res[1] = x[1] + sig0_0 + maj_0;
		uint64_t sig0_1 = emu_ror64(res[1], 28U) ^ emu_ror64(res[1], 34U) ^ emu_ror64(res[1], 39U);
		uint64_t maj_1 = (res[1] & w[0]) ^ (res[1] & w[1]) ^ (w[0] & w[1]);
		res[0] = x[0] + sig0_1 + maj_1;
		emu_write_q(st, rd, res);
		return ARM64_EL0_EMU_HANDLED;
	}
	if ((instr & 0xFFFFFC00U) == 0xCEC08000U) { /* SHA512SU0 */
		emu_read_q(st, rd, x);
		emu_read_q(st, rn, y);
		uint64_t s0_0 = emu_ror64(x[1], 1U) ^ emu_ror64(x[1], 8U) ^ (x[1] >> 7);
		uint64_t s0_1 = emu_ror64(y[0], 1U) ^ emu_ror64(y[0], 8U) ^ (y[0] >> 7);
		res[0] = x[0] + s0_0;
		res[1] = x[1] + s0_1;
		emu_write_q(st, rd, res);
		return ARM64_EL0_EMU_HANDLED;
	}
	if ((instr & 0xFFE0FC00U) == 0xCE608800U) { /* SHA512SU1 */
		emu_read_q(st, rd, x);
		emu_read_q(st, rn, y);
		emu_read_q(st, rm, w);
		uint64_t s1_0 = emu_ror64(y[0], 19U) ^ emu_ror64(y[0], 61U) ^ (y[0] >> 6);
		uint64_t s1_1 = emu_ror64(y[1], 19U) ^ emu_ror64(y[1], 61U) ^ (y[1] >> 6);
		res[0] = x[0] + s1_0 + w[0];
		res[1] = x[1] + s1_1 + w[1];
		emu_write_q(st, rd, res);
		return ARM64_EL0_EMU_HANDLED;
	}

	/* FEAT_SHA3 */
	if ((instr & 0xFFE08000U) == 0xCE000000U) { /* EOR3 */
		uint32_t ra = (instr >> 10) & 0x1FU;
		uint64_t a[2];
		emu_read_q(st, rn, y);
		emu_read_q(st, rm, w);
		emu_read_q(st, ra, a);
		res[0] = y[0] ^ w[0] ^ a[0];
		res[1] = y[1] ^ w[1] ^ a[1];
		emu_write_q(st, rd, res);
		return ARM64_EL0_EMU_HANDLED;
	}
	if ((instr & 0xFFE08000U) == 0xCE200000U) { /* BCAX */
		uint32_t ra = (instr >> 10) & 0x1FU;
		uint64_t a[2];
		emu_read_q(st, rn, y);
		emu_read_q(st, rm, w);
		emu_read_q(st, ra, a);
		res[0] = y[0] ^ (w[0] & ~a[0]);
		res[1] = y[1] ^ (w[1] & ~a[1]);
		emu_write_q(st, rd, res);
		return ARM64_EL0_EMU_HANDLED;
	}
	if ((instr & 0xFFE0FC00U) == 0xCE608C00U) { /* RAX1 */
		emu_read_q(st, rn, y);
		emu_read_q(st, rm, w);
		res[0] = y[0] ^ ((w[0] << 1) | (w[0] >> 63));
		res[1] = y[1] ^ ((w[1] << 1) | (w[1] >> 63));
		emu_write_q(st, rd, res);
		return ARM64_EL0_EMU_HANDLED;
	}
	if ((instr & 0xFFE00000U) == 0xCE800000U) { /* XAR */
		uint32_t sh = (instr >> 10) & 0x3FU;
		emu_read_q(st, rn, y);
		emu_read_q(st, rm, w);
		res[0] = emu_ror64(y[0] ^ w[0], sh);
		res[1] = emu_ror64(y[1] ^ w[1], sh);
		emu_write_q(st, rd, res);
		return ARM64_EL0_EMU_HANDLED;
	}

	return ARM64_EL0_EMU_UNHANDLED;
}

/* ============================================================================
 * FEAT_DotProd: SDOT, UDOT (vector & by-element)
 * ============================================================================ */

static arm64_el0_emu_result_t
emu_dotprod(arm64_el0_emu_state_t *st, uint32_t instr)
{
	bool is_vec = (instr & 0x9FE0FC00U) == 0x0E809400U;
	bool is_elem = (instr & 0x9FC0F400U) == 0x0F80E000U;
	if (!is_vec && !is_elem) {
		return ARM64_EL0_EMU_UNHANDLED;
	}
	if (st->qregs == NULL) {
		return ARM64_EL0_EMU_UNHANDLED;
	}

	bool q = ((instr >> 30) & 1U) != 0U;
	bool u = ((instr >> 29) & 1U) != 0U;
	uint32_t rd = instr & 0x1FU;
	uint32_t rn = (instr >> 5) & 0x1FU;
	uint32_t rm = (instr >> 16) & 0x1FU;
	uint32_t idx = is_elem ? ((((instr >> 11) & 1U) << 1) | ((instr >> 21) & 1U)) : 0U;
	uint8_t n[16], m[16];
	uint32_t d[4];

	emu_read_q(st, rn, n);
	emu_read_q(st, rm, m);
	emu_read_q(st, rd, d);

	uint32_t lanes = q ? 4U : 2U;
	for (uint32_t lane = 0; lane < lanes; lane++) {
		uint32_t mb = is_elem ? (idx * 4U) : (lane * 4U);
		uint32_t acc = 0U;
		for (uint32_t k = 0; k < 4U; k++) {
			if (u) {
				acc += (uint32_t)n[lane * 4U + k] * (uint32_t)m[mb + k];
			} else {
				int32_t prod = (int32_t)(int8_t)n[lane * 4U + k] *
				    (int32_t)(int8_t)m[mb + k];
				acc += (uint32_t)prod;
			}
		}
		d[lane] += acc;
	}
	if (!q) {
		d[2] = 0U;
		d[3] = 0U;
	}
	emu_write_q(st, rd, d);
	return ARM64_EL0_EMU_HANDLED;
}

/* ============================================================================
 * FEAT_LRCPC2: LDAPUR* / STLUR*
 * ============================================================================ */

static arm64_el0_emu_result_t
emu_lrcpc2(arm64_el0_emu_state_t *st, const arm64_el0_emu_io_t *io, uint32_t instr)
{
	if ((instr & 0x3F200C00U) != 0x19000000U) {
		return ARM64_EL0_EMU_UNHANDLED;
	}

	uint32_t size = (instr >> 30) & 3U;
	uint32_t opc = (instr >> 22) & 3U;
	if ((size == 3U && opc >= 2U) || (size == 2U && opc == 3U)) {
		return ARM64_EL0_EMU_UNHANDLED;
	}

	uint32_t rn = (instr >> 5) & 0x1FU;
	if (rn == 31U && ((*st->sp) & 0xFULL) != 0ULL) {
		return ARM64_EL0_EMU_SP_ALIGN;
	}

	uint32_t raw9 = (instr >> 12) & 0x1FFU;
	int64_t imm9 = (raw9 & 0x100U) ? (int64_t)(raw9 | ~0x1FFULL) : (int64_t)raw9;
	uint32_t rt = instr & 0x1FU;
	uint32_t bytes = 1U << size;
	uint64_t orig_addr = emu_get_base(st, rn) + (uint64_t)imm9;

	if (opc == 0U) {
		if (io == NULL || io->mem_write == NULL) {
			return ARM64_EL0_EMU_UNHANDLED;
		}
		uint64_t val = emu_get_x(st, rt);
		uint64_t faddr = orig_addr;
		if (io->mem_write(io->opaque, orig_addr, bytes, val, &faddr) != 0) {
			st->fault_addr = faddr;
			return ARM64_EL0_EMU_FAULT;
		}
		return ARM64_EL0_EMU_HANDLED;
	}

	if (io == NULL || io->mem_read == NULL) {
		return ARM64_EL0_EMU_UNHANDLED;
	}
	uint64_t val = 0ULL;
	uint64_t faddr = orig_addr;
	if (io->mem_read(io->opaque, orig_addr, bytes, &val, &faddr) != 0) {
		st->fault_addr = faddr;
		return ARM64_EL0_EMU_FAULT;
	}

	if (bytes < 8U) {
		val &= (1ULL << (8U * bytes)) - 1ULL;
	}
	if (opc == 2U) {
		val = (uint64_t)emu_sext(val, bytes);
	} else if (opc == 3U) {
		val = (uint64_t)(uint32_t)emu_sext(val, bytes);
	}
	emu_set_x(st, rt, val);
	return ARM64_EL0_EMU_HANDLED;
}

/* ============================================================================
 * FEAT_FlagM / FEAT_FlagM2 / FEAT_SB / FEAT_DIT / FEAT_ECV
 * ============================================================================ */

static arm64_el0_emu_result_t
emu_sysreg(arm64_el0_emu_state_t *st, const arm64_el0_emu_io_t *io, uint32_t instr)
{
	/* MSR DIT, #imm4: 0xD5034x5F */
	if ((instr & 0xFFFFF0FFU) == 0xD503405FU) {
		uint8_t bit = (uint8_t)((instr >> 8) & 1U);
		if (st->dit != NULL) {
			*st->dit = bit;
		}
		return ARM64_EL0_EMU_HANDLED;
	}
	/* MSR DIT, Xt: 0xD51B42A0 | rt */
	if ((instr & 0xFFFFFFE0U) == 0xD51B42A0U) {
		uint32_t rt = instr & 0x1FU;
		uint8_t bit = (uint8_t)((emu_get_x(st, rt) >> 24) & 1ULL);
		if (st->dit != NULL) {
			*st->dit = bit;
		}
		return ARM64_EL0_EMU_HANDLED;
	}
	/* MRS Xt, DIT: 0xD53B42A0 | rt */
	if ((instr & 0xFFFFFFE0U) == 0xD53B42A0U) {
		uint32_t rt = instr & 0x1FU;
		uint64_t val = (st->dit != NULL && (*st->dit & 1U) != 0U) ? (1ULL << 24) : 0ULL;
		emu_set_x(st, rt, val);
		return ARM64_EL0_EMU_HANDLED;
	}
	/* MRS Xt, CNTVCTSS_EL0: 0xD53BE0C0 | rt */
	if ((instr & 0xFFFFFFE0U) == 0xD53BE0C0U) {
		if (io == NULL || io->read_cntvct == NULL) {
			return ARM64_EL0_EMU_UNHANDLED;
		}
		uint32_t rt = instr & 0x1FU;
		uint64_t v = io->read_cntvct(io->opaque);
		emu_set_x(st, rt, v);
		return ARM64_EL0_EMU_HANDLED;
	}
	/* MRS Xt, CNTPCTSS_EL0: 0xD53BE0A0 | rt */
	if ((instr & 0xFFFFFFE0U) == 0xD53BE0A0U) {
		if (io == NULL || io->read_cntpct == NULL) {
			return ARM64_EL0_EMU_UNHANDLED;
		}
		uint32_t rt = instr & 0x1FU;
		uint64_t v = io->read_cntpct(io->opaque);
		emu_set_x(st, rt, v);
		return ARM64_EL0_EMU_HANDLED;
	}
	return ARM64_EL0_EMU_UNHANDLED;
}

static arm64_el0_emu_result_t
emu_flagm_sb(arm64_el0_emu_state_t *st, const arm64_el0_emu_io_t *io, uint32_t instr)
{
	uint32_t cpsr = *st->cpsr;

	if (instr == 0xD50330FFU) { /* SB */
		if (io != NULL && io->speculation_barrier != NULL) {
			io->speculation_barrier(io->opaque);
		}
		return ARM64_EL0_EMU_HANDLED;
	}
	if (instr == 0xD500401FU) { /* CFINV */
		*st->cpsr = cpsr ^ (1U << 29);
		return ARM64_EL0_EMU_HANDLED;
	}
	if ((instr & 0xFFE07C10U) == 0xBA000400U) { /* RMIF */
		uint32_t rn = (instr >> 5) & 0x1FU;
		uint32_t lsh = (instr >> 15) & 0x3FU;
		uint32_t mask = (instr & 0xFU) << 28;
		uint64_t val = emu_get_x(st, rn);
		uint32_t res = (uint32_t)(emu_ror64(val, lsh) & 0xFULL);
		*st->cpsr = (cpsr & ~mask) | ((res << 28) & mask);
		return ARM64_EL0_EMU_HANDLED;
	}
	if ((instr & 0xFFFFBC1FU) == 0x3A00080DU) { /* SETF8 / SETF16 */
		uint32_t rn = (instr >> 5) & 0x1FU;
		uint32_t val = (uint32_t)emu_get_x(st, rn);
		uint32_t msb = ((instr >> 14) & 1U) ? 15U : 7U;
		uint32_t width_mask = (msb == 15U) ? 0xFFFFU : 0xFFU;
		uint32_t n = (val >> msb) & 1U;
		uint32_t z = ((val & width_mask) == 0U) ? 1U : 0U;
		uint32_t v = ((val >> (msb + 1U)) ^ (val >> msb)) & 1U;
		*st->cpsr = (cpsr & ~0xD0000000U) | (n << 31) | (z << 30) | (v << 28);
		return ARM64_EL0_EMU_HANDLED;
	}
	if (instr == 0xD500405FU) { /* AXFLAG */
		uint32_t z = (cpsr >> 30) & 1U;
		uint32_t c = (cpsr >> 29) & 1U;
		uint32_t v = (cpsr >> 28) & 1U;
		uint32_t nz = z | v;
		uint32_t nc = c & (v ^ 1U);
		*st->cpsr = (cpsr & ~0xF0000000U) | (nz << 30) | (nc << 29);
		return ARM64_EL0_EMU_HANDLED;
	}
	if (instr == 0xD500403FU) { /* XAFLAG */
		uint32_t z = (cpsr >> 30) & 1U;
		uint32_t c = (cpsr >> 29) & 1U;
		uint32_t nn = (c ^ 1U) & (z ^ 1U);
		uint32_t nz = z & c;
		uint32_t nc = c | z;
		uint32_t nv = (c ^ 1U) & z;
		*st->cpsr = (cpsr & ~0xF0000000U) | (nn << 31) | (nz << 30) | (nc << 29) | (nv << 28);
		return ARM64_EL0_EMU_HANDLED;
	}
	return ARM64_EL0_EMU_UNHANDLED;
}

arm64_el0_emu_result_t
arm64_el0_emu_msr_trap(
	arm64_el0_emu_state_t *st,
	const arm64_el0_emu_io_t *io,
	uint32_t instr)
{
	if (st == NULL) {
		return ARM64_EL0_EMU_UNHANDLED;
	}
	st->written_gpr = -1;
	return emu_sysreg(st, io, instr);
}

arm64_el0_emu_result_t
arm64_el0_emu_exec(
	arm64_el0_emu_state_t *st,
	const arm64_el0_emu_io_t *io,
	uint32_t instr)
{
	arm64_el0_emu_result_t r;

	if (st == NULL) {
		return ARM64_EL0_EMU_UNHANDLED;
	}
	st->written_gpr = -1;

	if ((r = emu_frintts(st, instr)) != ARM64_EL0_EMU_UNHANDLED) {
		return r;
	}
	if ((r = emu_fhm(st, instr)) != ARM64_EL0_EMU_UNHANDLED) {
		return r;
	}
	if ((r = emu_lrcpc2(st, io, instr)) != ARM64_EL0_EMU_UNHANDLED) {
		return r;
	}
	if ((r = emu_sha512_sha3(st, instr)) != ARM64_EL0_EMU_UNHANDLED) {
		return r;
	}
	if ((r = emu_dotprod(st, instr)) != ARM64_EL0_EMU_UNHANDLED) {
		return r;
	}
	if ((r = emu_flagm_sb(st, io, instr)) != ARM64_EL0_EMU_UNHANDLED) {
		return r;
	}
	if ((r = emu_sysreg(st, io, instr)) != ARM64_EL0_EMU_UNHANDLED) {
		return r;
	}
	return ARM64_EL0_EMU_UNHANDLED;
}

/* ============================================================================
 * XNU Kernel Glue
 * ============================================================================ */

#ifdef KERNEL

static uint64_t
xnu_el0_fault_addr(uint64_t orig_addr, uint64_t recover_far)
{
	if (recover_far != 0ULL && (orig_addr & (1ULL << 55)) == 0ULL) {
		return (orig_addr & ARM_TBI_USER_MASK) | (recover_far & ~ARM_TBI_USER_MASK);
	}
	return orig_addr;
}

static int
xnu_el0_mem_read(void *opaque __unused, uint64_t orig_addr, uint32_t bytes,
    uint64_t *val_out, uint64_t *fault_addr_out)
{
	thread_t thread = current_thread();
	uint64_t uaddr = orig_addr;

	if ((orig_addr & (1ULL << 55)) == 0ULL) {
		uaddr &= ~ARM_TBI_USER_MASK;
	}

	/*
	 * copyin_user_unpriv uses single-copy atomic ldtr/ldtrh/ldtrb on aligned
	 * 1/2/4/8-byte accesses (preventing SMP pointer tearing while enforcing
	 * EL0 unprivileged page permissions) and falls back to bytewise ldtrb
	 * when unaligned.
	 */
	thread->machine.recover_far = 0;
	if (copyin_user_unpriv(uaddr, val_out, bytes) != 0) {
		*fault_addr_out = xnu_el0_fault_addr(orig_addr, thread->machine.recover_far);
		return -1;
	}
	os_atomic_thread_fence(acquire);
	return 0;
}

static int
xnu_el0_mem_write(void *opaque __unused, uint64_t orig_addr, uint32_t bytes,
    uint64_t val, uint64_t *fault_addr_out)
{
	thread_t thread = current_thread();
	uint64_t uaddr = orig_addr;

	if ((orig_addr & (1ULL << 55)) == 0ULL) {
		uaddr &= ~ARM_TBI_USER_MASK;
	}

	thread->machine.recover_far = 0;
	os_atomic_thread_fence(release);
	if (copyout_user_unpriv(val, uaddr, bytes) != 0) {
		*fault_addr_out = xnu_el0_fault_addr(orig_addr, thread->machine.recover_far);
		return -1;
	}
	os_atomic_thread_fence(seq_cst);
	return 0;
}

static uint64_t
xnu_el0_read_cntvct(void *opaque __unused)
{
	__builtin_arm_isb(ISB_SY);
	return __builtin_arm_rsr64("CNTVCT_EL0");
}

static uint64_t
xnu_el0_read_cntpct(void *opaque __unused)
{
	__builtin_arm_isb(ISB_SY);
	return __builtin_arm_rsr64("CNTPCT_EL0");
}

static void
xnu_el0_speculation_barrier(void *opaque __unused)
{
	__asm__ volatile("dsb sy\n\tisb" ::: "memory");
}

static const arm64_el0_emu_io_t xnu_el0_io = {
	.mem_read = xnu_el0_mem_read,
	.mem_write = xnu_el0_mem_write,
	.read_cntvct = xnu_el0_read_cntvct,
	.read_cntpct = xnu_el0_read_cntpct,
	.speculation_barrier = xnu_el0_speculation_barrier,
	.opaque = NULL,
};

typedef struct xnu_el0_scratch {
	uint64_t x[29];
	uint64_t fp;
	uint64_t lr;
	uint64_t sp;
	uint32_t cpsr;
	uint8_t  dit;
} xnu_el0_scratch_t;

static void
xnu_el0_init_state(arm64_el0_emu_state_t *st, arm_saved_state_t *state,
    xnu_el0_scratch_t *sc)
{
	const arm_saved_state64_t *ss = const_saved_state64(state);
	thread_t thread = current_thread();
	arm_neon_saved_state64_t *ns = (thread->machine.uNeon != NULL)
	    ? neon_state64(thread->machine.uNeon)
	    : NULL;

	memcpy(sc->x, ss->x, sizeof(sc->x));
	sc->fp = ss->fp;
	sc->lr = ss->lr;
	sc->sp = ss->sp;
	sc->cpsr = get_saved_state_cpsr(state);
	sc->dit = thread->machine.reserved7 ? 1U : 0U;

	st->x = sc->x;
	st->fp = &sc->fp;
	st->lr = &sc->lr;
	st->sp = &sc->sp;
	st->cpsr = &sc->cpsr;
	st->qregs = (ns != NULL) ? (void *)ns->v.q : NULL;
	st->fpcr = (ns != NULL) ? &ns->fpcr : NULL;
	st->fpsr = (ns != NULL) ? &ns->fpsr : NULL;
	st->dit = &sc->dit;
	st->written_gpr = -1;
	st->fault_addr = 0ULL;
}

static void
xnu_el0_commit_state(arm_saved_state_t *state, const arm64_el0_emu_state_t *st,
    const xnu_el0_scratch_t *sc)
{
	thread_t thread = current_thread();

	if (st->written_gpr >= 0) {
		uint32_t r = (uint32_t)st->written_gpr;
		if (r < 29U) {
			set_user_saved_state_reg(state, r, (register_t)sc->x[r]);
		} else if (r == 29U) {
			set_saved_state_fp(state, (register_t)sc->fp);
		} else if (r == 30U) {
			set_user_saved_state_lr(state, (register_t)sc->lr);
		}
	}
	thread->machine.reserved7 = (sc->dit & 1U) != 0U;
	if (sc->cpsr != get_saved_state_cpsr(state)) {
		set_user_saved_state_cpsr(state, sc->cpsr);
	}
}

arm64_el0_emu_result_t
arm64_el0_emulate_instruction(
	arm_saved_state_t *state,
	uint32_t instr,
	uint64_t *fault_addr_out)
{
	arm64_el0_emu_state_t st;
	xnu_el0_scratch_t sc;
	arm64_el0_emu_result_t rc;

	xnu_el0_init_state(&st, state, &sc);
	rc = arm64_el0_emu_exec(&st, &xnu_el0_io, instr);
	if (rc == ARM64_EL0_EMU_HANDLED) {
		xnu_el0_commit_state(state, &st, &sc);
	} else if (rc == ARM64_EL0_EMU_FAULT && fault_addr_out != NULL) {
		*fault_addr_out = st.fault_addr;
	}
	return rc;
}

bool
arm64_el0_emulate_msr(arm_saved_state_t *state, uint32_t instr)
{
	arm64_el0_emu_state_t st;
	xnu_el0_scratch_t sc;

	xnu_el0_init_state(&st, state, &sc);
	if (arm64_el0_emu_msr_trap(&st, &xnu_el0_io, instr) == ARM64_EL0_EMU_HANDLED) {
		xnu_el0_commit_state(state, &st, &sc);
		return true;
	}
	return false;
}

#endif /* KERNEL */
