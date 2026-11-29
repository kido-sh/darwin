/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Shared-memory pixel surface transport for Yozora/Minato when the host GPU
 * backend does not advertise KMTL_FEAT_IOSURFACE (for example headless Linux
 * KVM or WebGPU browser targets). When KMTL_FEAT_IOSURFACE is present, clients
 * and compositors continue using zero-copy 128-bit GPU IOSurface tokens.
 */
#pragma once

#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "yozora_proto.h"

enum {
    YZ_SHM_SURF_MAGIC = 0x4D48534Bu, /* 'KSHM' */
    YZ_SHM_SURF_VER   = 1u,
    YZ_SHM_MAX_DIM    = 16384u,
    YZ_SHM_MAX_BYTES  = 64u * 1024u * 1024u,
    YZ_SHM_PATH_CAP   = 64u,
};

typedef struct yz_shm_surf_hdr {
    uint32_t magic;
    uint32_t version;
    uint32_t width;
    uint32_t height;
    uint32_t pixel_format;
    uint32_t bytes_per_row;
    _Atomic uint64_t seq;
    uint8_t reserved[32];
} yz_shm_surf_hdr_t;

_Static_assert(sizeof(yz_shm_surf_hdr_t) == 64, "yz_shm_surf_hdr_t size");

typedef struct yz_shm_surf_writer {
    int fd;
    void *map;
    size_t map_size;
    uint32_t width;
    uint32_t height;
    uint32_t bytes_per_row;
    uint64_t seq;
    uint8_t token[YZ_TOKEN_LEN];
    char path[YZ_SHM_PATH_CAP];
} yz_shm_surf_writer_t;

typedef struct yz_shm_surf_reader {
    int fd;
    const void *map;
    size_t map_size;
    uint32_t width;
    uint32_t height;
    uint32_t bytes_per_row;
} yz_shm_surf_reader_t;

static inline bool yz_token_is_shm(const uint8_t tok[YZ_TOKEN_LEN])
{
    if (!tok)
        return false;
    return tok[0] == 'K' && tok[1] == 'S' && tok[2] == 'H' && tok[3] == 'M';
}

static inline void yz_shm_format_path(const uint8_t tok[YZ_TOKEN_LEN],
                                      char outPath[YZ_SHM_PATH_CAP])
{
    static const char kHex[] = "0123456789abcdef";
    static const char kPrefix[] = "/tmp/.kido-yzshm-";
    const size_t plen = sizeof(kPrefix) - 1u;
    memcpy(outPath, kPrefix, plen);
    for (uint32_t i = 0u; i < YZ_TOKEN_LEN; i++) {
        outPath[plen + i * 2u + 0u] = kHex[(tok[i] >> 4) & 0xFu];
        outPath[plen + i * 2u + 1u] = kHex[tok[i] & 0xFu];
    }
    outPath[plen + YZ_TOKEN_LEN * 2u] = '\0';
}

static inline void yz_shm_fill_token(uint8_t tok[YZ_TOKEN_LEN])
{
    static _Atomic uint64_t gShmNonce = 0ULL;
    tok[0] = 'K';
    tok[1] = 'S';
    tok[2] = 'H';
    tok[3] = 'M';

    bool gotRand = false;
    int rfd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
    if (rfd >= 0) {
        ssize_t nr = read(rfd, tok + 4, YZ_TOKEN_LEN - 4u);
        close(rfd);
        gotRand = (nr == (ssize_t)(YZ_TOKEN_LEN - 4u));
    }
    if (!gotRand) {
        struct timespec ts;
        memset(&ts, 0, sizeof(ts));
        clock_gettime(CLOCK_MONOTONIC, &ts);
        uint64_t a = ((uint64_t)(uint32_t)getpid() << 32) ^
                     (uint64_t)ts.tv_nsec ^
                     ((uint64_t)ts.tv_sec * 1000000007ULL);
        uint64_t b = atomic_fetch_add_explicit(&gShmNonce, 1ULL, memory_order_relaxed) + 1ULL;
        a ^= a >> 30; a *= 0xbf58476d1ce4e5b9ULL; a ^= a >> 27; a *= 0x94d049bb133111ebULL; a ^= a >> 31;
        b ^= b >> 30; b *= 0xbf58476d1ce4e5b9ULL; b ^= b >> 27; b *= 0x94d049bb133111ebULL; b ^= b >> 31;
        memcpy(tok + 4, &a, 8);
        memcpy(tok + 12, &b, 4);
    }
}

static inline void yz_shm_writer_destroy(yz_shm_surf_writer_t *w)
{
    if (!w)
        return;
    if (w->map && w->map != MAP_FAILED && w->map_size > 0u)
        munmap(w->map, w->map_size);
    if (w->fd > 0 || (w->fd == 0 && w->path[0] != '\0'))
        close(w->fd);
    if (w->path[0] != '\0')
        unlink(w->path);
    memset(w, 0, sizeof(*w));
    w->fd = -1;
}

static inline bool yz_shm_writer_create(yz_shm_surf_writer_t *w,
                                        uint32_t width,
                                        uint32_t height,
                                        uint32_t bytesPerRow,
                                        uint32_t pixelFormat)
{
    if (!w)
        return false;
    if (w->map || w->path[0] != '\0')
        yz_shm_writer_destroy(w);
    memset(w, 0, sizeof(*w));
    w->fd = -1;

    if (width == 0u || height == 0u || width > YZ_SHM_MAX_DIM || height > YZ_SHM_MAX_DIM)
        return false;
    uint64_t minRow = (uint64_t)width * 4ULL;
    if ((uint64_t)bytesPerRow < minRow)
        bytesPerRow = (uint32_t)minRow;
    uint64_t pixBytes = (uint64_t)bytesPerRow * (uint64_t)height;
    uint64_t total = sizeof(yz_shm_surf_hdr_t) + pixBytes;
    if (total > YZ_SHM_MAX_BYTES)
        return false;

    int fd = -1;
    for (int attempt = 0; attempt < 4; attempt++) {
        yz_shm_fill_token(w->token);
        yz_shm_format_path(w->token, w->path);
        fd = open(w->path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd >= 0)
            break;
        if (errno != EEXIST)
            break;
    }
    if (fd < 0) {
        w->path[0] = '\0';
        return false;
    }

    if (ftruncate(fd, (off_t)total) != 0) {
        close(fd);
        unlink(w->path);
        memset(w, 0, sizeof(*w));
        w->fd = -1;
        return false;
    }

    void *m = mmap(NULL, (size_t)total, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (m == MAP_FAILED) {
        close(fd);
        unlink(w->path);
        memset(w, 0, sizeof(*w));
        w->fd = -1;
        return false;
    }

    yz_shm_surf_hdr_t *hdr = (yz_shm_surf_hdr_t *)m;
    memset(hdr, 0, sizeof(*hdr));
    hdr->magic = YZ_SHM_SURF_MAGIC;
    hdr->version = YZ_SHM_SURF_VER;
    hdr->width = width;
    hdr->height = height;
    hdr->pixel_format = pixelFormat;
    hdr->bytes_per_row = bytesPerRow;
    atomic_init(&hdr->seq, 0ULL);

    w->fd = fd;
    w->map = m;
    w->map_size = (size_t)total;
    w->width = width;
    w->height = height;
    w->bytes_per_row = bytesPerRow;
    w->seq = 0ULL;
    return true;
}

static inline void yz_shm_writer_publish(yz_shm_surf_writer_t *w,
                                         const void *srcPixels,
                                         uint32_t srcBpr)
{
    if (!w || !w->map || !srcPixels)
        return;
    yz_shm_surf_hdr_t *hdr = (yz_shm_surf_hdr_t *)w->map;
    uint8_t *dst = (uint8_t *)w->map + sizeof(yz_shm_surf_hdr_t);
    const uint8_t *src = (const uint8_t *)srcPixels;
    if (srcBpr == w->bytes_per_row) {
        memcpy(dst, src, (size_t)w->bytes_per_row * (size_t)w->height);
    } else {
        uint32_t copyRow = w->width * 4u;
        if (copyRow > srcBpr) copyRow = srcBpr;
        if (copyRow > w->bytes_per_row) copyRow = w->bytes_per_row;
        for (uint32_t y = 0u; y < w->height; y++) {
            memcpy(dst + (size_t)y * (size_t)w->bytes_per_row,
                   src + (size_t)y * (size_t)srcBpr,
                   copyRow);
        }
    }
    uint64_t nextSeq = ++w->seq;
    atomic_store_explicit(&hdr->seq, nextSeq, memory_order_release);
}

static inline void yz_shm_reader_close(yz_shm_surf_reader_t *r)
{
    if (!r)
        return;
    if (r->map && r->map != MAP_FAILED && r->map_size > 0u)
        munmap((void *)r->map, r->map_size);
    if (r->fd >= 0)
        close(r->fd);
    memset(r, 0, sizeof(*r));
    r->fd = -1;
}

static inline bool yz_shm_reader_open(yz_shm_surf_reader_t *r,
                                      const uint8_t tok[YZ_TOKEN_LEN])
{
    if (!r || !yz_token_is_shm(tok))
        return false;
    memset(r, 0, sizeof(*r));
    r->fd = -1;

    char path[YZ_SHM_PATH_CAP];
    yz_shm_format_path(tok, path);
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0)
        return false;

    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) ||
        st.st_size < (off_t)sizeof(yz_shm_surf_hdr_t) ||
        (uint64_t)st.st_size > (uint64_t)YZ_SHM_MAX_BYTES) {
        close(fd);
        return false;
    }

    void *m = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_SHARED, fd, 0);
    if (m == MAP_FAILED) {
        close(fd);
        return false;
    }

    const yz_shm_surf_hdr_t *hdr = (const yz_shm_surf_hdr_t *)m;
    if (hdr->magic != YZ_SHM_SURF_MAGIC || hdr->version != YZ_SHM_SURF_VER ||
        hdr->width == 0u || hdr->height == 0u ||
        hdr->width > YZ_SHM_MAX_DIM || hdr->height > YZ_SHM_MAX_DIM ||
        (uint64_t)hdr->bytes_per_row < (uint64_t)hdr->width * 4ULL) {
        munmap(m, (size_t)st.st_size);
        close(fd);
        return false;
    }
    uint64_t need = (uint64_t)sizeof(yz_shm_surf_hdr_t) +
                    (uint64_t)hdr->bytes_per_row * (uint64_t)hdr->height;
    if (need > (uint64_t)st.st_size) {
        munmap(m, (size_t)st.st_size);
        close(fd);
        return false;
    }

    r->fd = fd;
    r->map = m;
    r->map_size = (size_t)st.st_size;
    r->width = hdr->width;
    r->height = hdr->height;
    r->bytes_per_row = hdr->bytes_per_row;
    return true;
}

static inline const uint8_t *yz_shm_reader_pixels(const yz_shm_surf_reader_t *r,
                                                  uint64_t *outSeq)
{
    if (!r || !r->map)
        return NULL;
    const yz_shm_surf_hdr_t *hdr = (const yz_shm_surf_hdr_t *)r->map;
    uint64_t s = atomic_load_explicit(&hdr->seq, memory_order_acquire);
    if (outSeq)
        *outSeq = s;
    return (const uint8_t *)r->map + sizeof(yz_shm_surf_hdr_t);
}
