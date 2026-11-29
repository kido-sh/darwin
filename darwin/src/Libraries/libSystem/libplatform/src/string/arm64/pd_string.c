// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 The kido authors.
//
// ARM64 memmove/memcpy, memset, bzero and memset_pattern{4,8,16} for libplatform.
// Uses 64-byte unrolled 128-bit AdvSIMD loops (ldp/stp q pairs) with overlapping
// head/tail handling for arbitrary sizes and alignments, plus DC ZVA for large
// zero-fills when advertised by DCZID_EL0.

#include <platform/string.h>

#include <stdint.h>

#if _PLATFORM_OPTIMIZED_MEMMOVE

typedef unsigned char v16 __attribute__((vector_size(16), aligned(1)));
typedef uint64_t u64u __attribute__((aligned(1)));
typedef uint32_t u32u __attribute__((aligned(1)));

#define PD_ZVA_THRESHOLD 256
#define PD_NO_BUILTIN __attribute__((no_builtin("memcpy", "memmove", "memset")))

static int pd_zva_size = -1;

static inline size_t
zva_line_size(void)
{
	int sz = __atomic_load_n(&pd_zva_size, __ATOMIC_RELAXED);

	if (sz < 0) {
		uint64_t dczid;

		__asm__("mrs %0, DCZID_EL0" : "=r"(dczid));
		if (dczid & 0x10U) {
			sz = 0;
		} else {
			unsigned int shift = (unsigned int)(dczid & 0xFU);

			sz = (shift >= 2 && shift <= 9) ? (int)(4U << shift) : 0;
		}
		__atomic_store_n(&pd_zva_size, sz, __ATOMIC_RELAXED);
	}
	return (size_t)sz;
}

static inline PD_NO_BUILTIN void
move_small(unsigned char *d, const unsigned char *s, size_t n)
{
	if (n >= 8) {
		uint64_t a = *(const u64u *)s;
		uint64_t b = *(const u64u *)(s + n - 8);

		*(u64u *)d = a;
		*(u64u *)(d + n - 8) = b;
	} else if (n >= 4) {
		uint32_t a = *(const u32u *)s;
		uint32_t b = *(const u32u *)(s + n - 4);

		*(u32u *)d = a;
		*(u32u *)(d + n - 4) = b;
	} else if (n) {
		unsigned char a = s[0], b = s[n >> 1], c = s[n - 1];

		d[0] = a;
		d[n >> 1] = b;
		d[n - 1] = c;
	}
}

PD_NO_BUILTIN void *
_platform_memmove(void *dst, const void *src, size_t n)
{
	unsigned char *d = dst;
	const unsigned char *s = src;

	if (n == 0 || d == s) {
		return dst;
	}
	if (n < 16) {
		move_small(d, s, n);
		return dst;
	}
	if (n <= 32) {
		v16 a = *(const v16 *)s;
		v16 b = *(const v16 *)(s + n - 16);

		*(v16 *)d = a;
		*(v16 *)(d + n - 16) = b;
		return dst;
	}
	if (n <= 64) {
		v16 a = *(const v16 *)(s + 0);
		v16 b = *(const v16 *)(s + 16);
		v16 c = *(const v16 *)(s + n - 32);
		v16 e = *(const v16 *)(s + n - 16);

		*(v16 *)(d + 0) = a;
		*(v16 *)(d + 16) = b;
		*(v16 *)(d + n - 32) = c;
		*(v16 *)(d + n - 16) = e;
		return dst;
	}
	if ((uintptr_t)d - (uintptr_t)s >= n) {
		v16 t0 = *(const v16 *)(s + n - 64);
		v16 t1 = *(const v16 *)(s + n - 48);
		v16 t2 = *(const v16 *)(s + n - 32);
		v16 t3 = *(const v16 *)(s + n - 16);
		unsigned char *end = d + n - 64;

		if ((uintptr_t)d > (uintptr_t)s || (uintptr_t)s - (uintptr_t)d >= 16) {
			v16 h = *(const v16 *)s;
			size_t adj = 16 - ((uintptr_t)d & 15);

			*(v16 *)d = h;
			d += adj;
			s += adj;
		}
		while (d < end) {
			v16 a = *(const v16 *)(s + 0);
			v16 b = *(const v16 *)(s + 16);
			v16 c = *(const v16 *)(s + 32);
			v16 e = *(const v16 *)(s + 48);

			*(v16 *)(d + 0) = a;
			*(v16 *)(d + 16) = b;
			*(v16 *)(d + 32) = c;
			*(v16 *)(d + 48) = e;
			d += 64;
			s += 64;
		}
		*(v16 *)(end + 0) = t0;
		*(v16 *)(end + 16) = t1;
		*(v16 *)(end + 32) = t2;
		*(v16 *)(end + 48) = t3;
		return dst;
	}

	v16 h0 = *(const v16 *)(s + 0);
	v16 h1 = *(const v16 *)(s + 16);
	v16 h2 = *(const v16 *)(s + 32);
	v16 h3 = *(const v16 *)(s + 48);
	const unsigned char *sp = s + n;
	unsigned char *dp = d + n;

	if ((uintptr_t)d - (uintptr_t)s >= 16) {
		size_t adj = (uintptr_t)dp & 15;

		if (adj) {
			v16 tail = *(const v16 *)(sp - 16);

			*(v16 *)(dp - 16) = tail;
			dp -= adj;
			sp -= adj;
		}
	}
	while ((size_t)(dp - d) > 64) {
		sp -= 64;
		dp -= 64;
		v16 a = *(const v16 *)(sp + 0);
		v16 b = *(const v16 *)(sp + 16);
		v16 c = *(const v16 *)(sp + 32);
		v16 e = *(const v16 *)(sp + 48);

		*(v16 *)(dp + 0) = a;
		*(v16 *)(dp + 16) = b;
		*(v16 *)(dp + 32) = c;
		*(v16 *)(dp + 48) = e;
	}
	*(v16 *)(d + 0) = h0;
	*(v16 *)(d + 16) = h1;
	*(v16 *)(d + 32) = h2;
	*(v16 *)(d + 48) = h3;
	return dst;
}

PD_NO_BUILTIN void *
_platform_memset(void *b, int c, size_t len)
{
	unsigned char *d = b;
	unsigned char byte = (unsigned char)c;

	if (len == 0) {
		return b;
	}
	if (len < 16) {
		uint64_t v64 = (uint64_t)byte * 0x0101010101010101ULL;

		if (len >= 8) {
			*(u64u *)d = v64;
			*(u64u *)(d + len - 8) = v64;
		} else if (len >= 4) {
			*(u32u *)d = (uint32_t)v64;
			*(u32u *)(d + len - 4) = (uint32_t)v64;
		} else {
			d[0] = byte;
			d[len >> 1] = byte;
			d[len - 1] = byte;
		}
		return b;
	}

	v16 v = (v16){ 0 } + byte;

	if (len <= 32) {
		*(v16 *)d = v;
		*(v16 *)(d + len - 16) = v;
		return b;
	}
	if (len <= 64) {
		*(v16 *)(d + 0) = v;
		*(v16 *)(d + 16) = v;
		*(v16 *)(d + len - 32) = v;
		*(v16 *)(d + len - 16) = v;
		return b;
	}
	if (byte == 0 && len >= PD_ZVA_THRESHOLD && zva_line_size() == 64) {
		*(v16 *)(d + 0) = v;
		*(v16 *)(d + 16) = v;
		*(v16 *)(d + 32) = v;
		*(v16 *)(d + 48) = v;
		unsigned char *p = (unsigned char *)(((uintptr_t)d + 64) & ~(uintptr_t)63);
		unsigned char *zva_end = (unsigned char *)(((uintptr_t)(d + len)) & ~(uintptr_t)63);

		while (p < zva_end) {
			__asm__ volatile("dc zva, %0" : : "r"(p) : "memory");
			p += 64;
		}
		unsigned char *tail = d + len - 64;

		*(v16 *)(tail + 0) = v;
		*(v16 *)(tail + 16) = v;
		*(v16 *)(tail + 32) = v;
		*(v16 *)(tail + 48) = v;
		return b;
	}

	*(v16 *)d = v;
	unsigned char *p = (unsigned char *)(((uintptr_t)d + 16) & ~(uintptr_t)15);
	unsigned char *end = d + len - 64;

	while (p < end) {
		*(v16 *)(p + 0) = v;
		*(v16 *)(p + 16) = v;
		*(v16 *)(p + 32) = v;
		*(v16 *)(p + 48) = v;
		p += 64;
	}
	*(v16 *)(end + 0) = v;
	*(v16 *)(end + 16) = v;
	*(v16 *)(end + 32) = v;
	*(v16 *)(end + 48) = v;
	return b;
}

static inline PD_NO_BUILTIN void
fill16(unsigned char *d, v16 v, size_t len)
{
	while (len >= 64) {
		*(v16 *)(d + 0) = v;
		*(v16 *)(d + 16) = v;
		*(v16 *)(d + 32) = v;
		*(v16 *)(d + 48) = v;
		d += 64;
		len -= 64;
	}
	while (len >= 16) {
		*(v16 *)d = v;
		d += 16;
		len -= 16;
	}
	if (len) {
		unsigned char tail[16];

		*(v16 *)tail = v;
		for (size_t i = 0; i < len; i++) {
			d[i] = tail[i];
		}
	}
}

void
_platform_bzero(void *s, size_t n)
{
	_platform_memset(s, 0, n);
}

void
_platform_memset_pattern4(void *b, const void *pattern4, size_t len)
{
	uint32_t w = *(const u32u *)pattern4;
	uint64_t q = ((uint64_t)w << 32) | (uint64_t)w;
	uint64_t buf[2] = { q, q };

	fill16(b, *(const v16 *)buf, len);
}

void
_platform_memset_pattern8(void *b, const void *pattern8, size_t len)
{
	uint64_t q = *(const u64u *)pattern8;
	uint64_t buf[2] = { q, q };

	fill16(b, *(const v16 *)buf, len);
}

void
_platform_memset_pattern16(void *b, const void *pattern16, size_t len)
{
	fill16(b, *(const v16 *)pattern16, len);
}

#if VARIANT_STATIC
void *
memmove(void *dst, const void *src, size_t n)
{
	return _platform_memmove(dst, src, n);
}

void *
memcpy(void *dst, const void *src, size_t n)
{
	return _platform_memmove(dst, src, n);
}

void *
memset(void *b, int c, size_t len)
{
	return _platform_memset(b, c, len);
}

void
bzero(void *s, size_t n)
{
	_platform_bzero(s, n);
}

void
__bzero(void *s, size_t n)
{
	_platform_bzero(s, n);
}

void
memset_pattern4(void *b, const void *pattern4, size_t len)
{
	_platform_memset_pattern4(b, pattern4, len);
}

void
memset_pattern8(void *b, const void *pattern8, size_t len)
{
	_platform_memset_pattern8(b, pattern8, len);
}

void
memset_pattern16(void *b, const void *pattern16, size_t len)
{
	_platform_memset_pattern16(b, pattern16, len);
}
#endif

#endif
