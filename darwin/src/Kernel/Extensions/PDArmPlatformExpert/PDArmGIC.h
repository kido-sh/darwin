#ifndef _PUREDARWIN_PDARMGIC_H
#define _PUREDARWIN_PDARMGIC_H

#include <IOKit/IOTypes.h>

/*
 * Single-register non-writeback MMIO accessors for GIC registers.
 * Prevents -O2 from emitting post-index loads/stores (e.g. str w10, [x8], #4),
 * which trigger ARM64 Stage-2 data aborts with ISV=0 (NISV) under Linux KVM.
 */
static inline uint8_t
pd_gic_read8(volatile uint8_t *base, uint32_t off)
{
	volatile uint8_t *addr = base + off;
#if defined(__arm64__)
	uint32_t val;
	__asm__ volatile ("ldrb %w0, [%1]" : "=r"(val) : "r"(addr) : "memory");
	return (uint8_t)val;
#else
	return *addr;
#endif
}

static inline void
pd_gic_write8(volatile uint8_t *base, uint32_t off, uint8_t val)
{
	volatile uint8_t *addr = base + off;
#if defined(__arm64__)
	__asm__ volatile ("strb %w0, [%1]" :: "r"((uint32_t)val), "r"(addr) : "memory");
#else
	*addr = val;
#endif
}

static inline uint32_t
pd_gic_read32(volatile uint8_t *base, uint32_t off)
{
	volatile uint32_t *addr = (volatile uint32_t *)(base + off);
#if defined(__arm64__)
	uint32_t val;
	__asm__ volatile ("ldr %w0, [%1]" : "=r"(val) : "r"(addr) : "memory");
	return val;
#else
	return *addr;
#endif
}

static inline void
pd_gic_write32(volatile uint8_t *base, uint32_t off, uint32_t val)
{
	volatile uint32_t *addr = (volatile uint32_t *)(base + off);
#if defined(__arm64__)
	__asm__ volatile ("str %w0, [%1]" :: "r"(val), "r"(addr) : "memory");
#else
	*addr = val;
#endif
}

static inline uint64_t
pd_gic_read64(volatile uint8_t *base, uint32_t off)
{
	volatile uint64_t *addr = (volatile uint64_t *)(base + off);
#if defined(__arm64__)
	uint64_t val;
	__asm__ volatile ("ldr %0, [%1]" : "=r"(val) : "r"(addr) : "memory");
	return val;
#else
	return *addr;
#endif
}

static inline void
pd_gic_write64(volatile uint8_t *base, uint32_t off, uint64_t val)
{
	volatile uint64_t *addr = (volatile uint64_t *)(base + off);
#if defined(__arm64__)
	__asm__ volatile ("str %0, [%1]" :: "r"(val), "r"(addr) : "memory");
#else
	*addr = val;
#endif
}

bool PDArmGIC_init(void);
bool PDArmGIC_enable(void);
bool PDArmGIC_map_cpu(unsigned int cpu, uint64_t mpidr);
// false on Apple SoCs, whose AIC the kernel drives itself
bool PDArmGIC_present(void);
bool PDArmGIC_init_cpu(unsigned int cpu);
bool PDArmGIC_enable_cpu(unsigned int cpu);
void PDArmGIC_send_ipi(uint64_t target_mpidr);
// the gicv3 distributor this kext drives, NULL on a gic-400 or a gicv2
volatile uint8_t *PDArmGIC_v3_distributor(void);
volatile uint8_t *PDArmGIC_v2_distributor(void);

#endif /* _PUREDARWIN_PDARMGIC_H */
