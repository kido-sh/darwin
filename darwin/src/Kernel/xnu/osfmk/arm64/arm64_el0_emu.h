/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _ARM64_ARM64_EL0_EMU_H_
#define _ARM64_ARM64_EL0_EMU_H_

#include <stdbool.h>
#include <stdint.h>

typedef enum arm64_el0_emu_result {
	ARM64_EL0_EMU_UNHANDLED = 0,
	ARM64_EL0_EMU_HANDLED   = 1,
	ARM64_EL0_EMU_FAULT     = 2,
	ARM64_EL0_EMU_SP_ALIGN  = 3,
} arm64_el0_emu_result_t;

typedef struct arm64_el0_emu_state {
	uint64_t *x;            /* x0..x28 (29 entries) */
	uint64_t *fp;           /* x29 */
	uint64_t *lr;           /* x30 */
	uint64_t *sp;           /* SP_EL0 */
	uint32_t *cpsr;         /* PSTATE (NZCV in bits 31:28) */
	void     *qregs;        /* 32 x 16-byte SIMD/FP registers (little-endian), or NULL */
	uint32_t *fpcr;         /* FPCR, or NULL */
	uint32_t *fpsr;         /* FPSR, or NULL */
	uint8_t  *dit;          /* Optional per-thread emulated PSTATE.DIT bit (0 or 1) */
	int32_t   written_gpr;  /* -1 if none, else 0..30 for GPR written */
	uint64_t  fault_addr;   /* Faulting VA when returning ARM64_EL0_EMU_FAULT */
} arm64_el0_emu_state_t;

typedef struct arm64_el0_emu_io {
	int      (*mem_read)(void *opaque, uint64_t orig_addr, uint32_t bytes,
	    uint64_t *val_out, uint64_t *fault_addr_out);
	int      (*mem_write)(void *opaque, uint64_t orig_addr, uint32_t bytes,
	    uint64_t val, uint64_t *fault_addr_out);
	uint64_t (*read_cntvct)(void *opaque);
	uint64_t (*read_cntpct)(void *opaque);
	void     (*speculation_barrier)(void *opaque);
	void      *opaque;
} arm64_el0_emu_io_t;

/*
 * Decode and emulate a single 32-bit A64 EL0 instruction.
 * Pure-integer implementation safe under -mgeneral-regs-only.
 */
arm64_el0_emu_result_t arm64_el0_emu_exec(
	arm64_el0_emu_state_t *st,
	const arm64_el0_emu_io_t *io,
	uint32_t instr);

/*
 * Decode and emulate a trapped EL0 MSR/MRS instruction (EC=0x18).
 */
arm64_el0_emu_result_t arm64_el0_emu_msr_trap(
	arm64_el0_emu_state_t *st,
	const arm64_el0_emu_io_t *io,
	uint32_t instr);

#ifdef KERNEL
struct arm_saved_state;

arm64_el0_emu_result_t arm64_el0_emulate_instruction(
	struct arm_saved_state *state,
	uint32_t instr,
	uint64_t *fault_addr_out);

bool arm64_el0_emulate_msr(
	struct arm_saved_state *state,
	uint32_t instr);
#endif /* KERNEL */

#endif /* _ARM64_ARM64_EL0_EMU_H_ */
