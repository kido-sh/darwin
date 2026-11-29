/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Hardened shared-memory pixel surface transport for Yozora/Minato when the
 * host GPU backend does not advertise KMTL_FEAT_IOSURFACE (e.g. headless Linux
 * KVM or WebGPU targets). Files live in per-UID 0700 directories; readers use
 * pread() into compositor-owned heap memory with an odd/even seqlock so a
 * malicious peer cannot trigger SIGBUS via ftruncate(), deadlock on a FIFO,
 * or leak torn frames.
 */
#pragma once

#include <errno.h>
#include <fcntl.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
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
    YZ_SHM_DIR_CAP    = 48u,
    YZ_SHM_PATH_CAP   = 96u,
    YZ_SHM_SYNC_TRIES = 3u,
};

typedef struct yz_shm_surf_hdr {
    uint32_t magic;
    uint32_t version;
    uint32_t width;
    uint32_t height;
    uint32_t pixel_format;
    uint32_t bytes_per_row;
    uint64_t seq;
    uint8_t reserved[32];
} yz_shm_surf_hdr_t;

_Static_assert(sizeof(yz_shm_surf_hdr_t) == 64, "yz_shm_surf_hdr_t size");
_Static_assert(sizeof(_Atomic uint64_t) == sizeof(uint64_t) &&
               _Alignof(_Atomic uint64_t) == _Alignof(uint64_t),
               "atomic uint64_t layout");
_Static_assert(YZ_SHM_PATH_CAP >= sizeof("/tmp/kido-yzshm-") + 20u + 1u + YZ_TOKEN_LEN * 2u,
               "YZ_SHM_PATH_CAP too small");

typedef struct yz_shm_surf_writer {
    bool active;
    int fd;
    void *map;
    size_t map_size;
    uint32_t width;
    uint32_t height;
    uint32_t bytes_per_row;
    uint64_t seq;
    uid_t owner_uid;
    uint8_t token[YZ_TOKEN_LEN];
    char path[YZ_SHM_PATH_CAP];
} yz_shm_surf_writer_t;

typedef struct yz_shm_surf_reader {
    bool active;
    bool has_frame;
    int fd;
    uint8_t *buf;
    size_t buf_size;
    uint32_t width;
    uint32_t height;
    uint32_t bytes_per_row;
    uint64_t last_seq;
    uid_t owner_uid;
} yz_shm_surf_reader_t;

static inline bool yz_token_is_shm(const uint8_t tok[YZ_TOKEN_LEN])
{
    if (!tok)
        return false;
    return tok[0] == 'K' && tok[1] == 'S' && tok[2] == 'H' && tok[3] == 'M';
}

static inline bool yz_shm_ensure_dir(uid_t uid, bool createDir, char outDir[YZ_SHM_DIR_CAP])
{
    int n = snprintf(outDir, YZ_SHM_DIR_CAP, "/tmp/kido-yzshm-%u", (unsigned)uid);
    if (n <= 0 || (size_t)n >= YZ_SHM_DIR_CAP)
        return false;
    if (createDir) {
        if (mkdir(outDir, 0700) != 0 && errno != EEXIST)
            return false;
    }
    struct stat dst;
    if (lstat(outDir, &dst) != 0)
        return false;
    if (!S_ISDIR(dst.st_mode) || dst.st_uid != uid || (dst.st_mode & 0777u) != 0700u)
        return false;
    return true;
}

static inline bool yz_shm_format_path_for_uid(uid_t uid,
                                              const uint8_t tok[YZ_TOKEN_LEN],
                                              char outPath[YZ_SHM_PATH_CAP])
{
    static const char kHex[] = "0123456789abcdef";
    int n = snprintf(outPath, YZ_SHM_PATH_CAP, "/tmp/kido-yzshm-%u/", (unsigned)uid);
    if (n <= 0 || (size_t)n + YZ_TOKEN_LEN * 2u + 1u > YZ_SHM_PATH_CAP)
        return false;
    for (uint32_t i = 0u; i < YZ_TOKEN_LEN; i++) {
        outPath[(size_t)n + i * 2u + 0u] = kHex[(tok[i] >> 4) & 0xFu];
        outPath[(size_t)n + i * 2u + 1u] = kHex[tok[i] & 0xFu];
    }
    outPath[(size_t)n + YZ_TOKEN_LEN * 2u] = '\0';
    return true;
}

static inline void yz_shm_fill_token(uint8_t tok[YZ_TOKEN_LEN])
{
    tok[0] = 'K';
    tok[1] = 'S';
    tok[2] = 'H';
    tok[3] = 'M';
#ifdef __APPLE__
    arc4random_buf(tok + 4, YZ_TOKEN_LEN - 4u);
#else
    static _Atomic uint64_t gShmNonce = 0ULL;
    bool gotRand = false;
    int rfd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
    if (rfd >= 0) {
        ssize_t nr = read(rfd, tok + 4, YZ_TOKEN_LEN - 4u);
        close(rfd);
        if (nr == (ssize_t)(YZ_TOKEN_LEN - 4u))
            gotRand = true;
    }
    if (!gotRand) {
        struct timespec ts;
        memset(&ts, 0, sizeof(ts));
        clock_gettime(CLOCK_MONOTONIC, &ts);
        uint64_t seq = atomic_fetch_add_explicit(&gShmNonce, 1ULL, memory_order_relaxed) + 1ULL;
        uint64_t a = ((uint64_t)(uint32_t)getpid() << 32) ^ (uint64_t)ts.tv_nsec ^ (seq * 0x9E3779B97F4A7C15ULL);
        uint32_t b = (uint32_t)(ts.tv_sec ^ (seq >> 17));
        memcpy(tok + 4, &a, 8);
        memcpy(tok + 12, &b, 4);
    }
#endif
}

static inline bool yz_shm_pread_full(int fd, void *dst, size_t len, off_t off)
{
    uint8_t *p = (uint8_t *)dst;
    size_t done = 0u;
    while (done < len) {
        ssize_t nr = pread(fd, p + done, len - done, off + (off_t)done);
        if (nr < 0) {
            if (errno == EINTR)
                continue;
            return false;
        }
        if (nr == 0)
            return false;
        done += (size_t)nr;
    }
    return true;
}

static inline void yz_shm_writer_destroy(yz_shm_surf_writer_t *w)
{
    if (!w)
        return;
    if (w->active) {
        if (w->map && w->map != MAP_FAILED && w->map_size > 0u)
            munmap(w->map, w->map_size);
        if (w->fd >= 0)
            close(w->fd);
        if (w->path[0] != '\0')
            unlink(w->path);
    }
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
    if (w->active)
        yz_shm_writer_destroy(w);
    memset(w, 0, sizeof(*w));
    w->fd = -1;

    if (width == 0u || height == 0u || width > YZ_SHM_MAX_DIM || height > YZ_SHM_MAX_DIM)
        return false;
    uint64_t minRow = (uint64_t)width * 4ULL;
    if ((uint64_t)bytesPerRow < minRow)
        bytesPerRow = (uint32_t)minRow;
    if ((bytesPerRow & 3u) != 0u)
        return false;
    uint64_t pixBytes = (uint64_t)bytesPerRow * (uint64_t)height;
    uint64_t total = (uint64_t)sizeof(yz_shm_surf_hdr_t) + pixBytes;
    if (total > (uint64_t)YZ_SHM_MAX_BYTES)
        return false;

    uid_t uid = geteuid();
    char dirPath[YZ_SHM_DIR_CAP];
    if (!yz_shm_ensure_dir(uid, true, dirPath))
        return false;

    int fd = -1;
    for (int attempt = 0; attempt < 4; attempt++) {
        yz_shm_fill_token(w->token);
        if (!yz_shm_format_path_for_uid(uid, w->token, w->path))
            return false;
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
    atomic_store_explicit((_Atomic uint64_t *)&hdr->seq, 0ULL, memory_order_release);

    w->active = true;
    w->fd = fd;
    w->map = m;
    w->map_size = (size_t)total;
    w->width = width;
    w->height = height;
    w->bytes_per_row = bytesPerRow;
    w->seq = 0ULL;
    w->owner_uid = uid;
    return true;
}

static inline void yz_shm_writer_publish(yz_shm_surf_writer_t *w,
                                         const void *srcPixels,
                                         uint32_t srcBpr)
{
    if (!w || !w->active || !w->map || !srcPixels)
        return;
    yz_shm_surf_hdr_t *hdr = (yz_shm_surf_hdr_t *)w->map;
    uint8_t *dst = (uint8_t *)w->map + sizeof(yz_shm_surf_hdr_t);
    const uint8_t *src = (const uint8_t *)srcPixels;

    uint64_t oddSeq = w->seq + 1ULL;
    atomic_store_explicit((_Atomic uint64_t *)&hdr->seq, oddSeq, memory_order_release);
    atomic_thread_fence(memory_order_release);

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

    uint64_t evenSeq = oddSeq + 1ULL;
    w->seq = evenSeq;
    atomic_store_explicit((_Atomic uint64_t *)&hdr->seq, evenSeq, memory_order_release);
}

static inline void yz_shm_reader_close(yz_shm_surf_reader_t *r)
{
    if (!r)
        return;
    if (r->active) {
        free(r->buf);
        if (r->fd >= 0)
            close(r->fd);
    }
    memset(r, 0, sizeof(*r));
    r->fd = -1;
}

static inline bool yz_shm_reader_open(yz_shm_surf_reader_t *r,
                                      const uint8_t tok[YZ_TOKEN_LEN],
                                      uid_t expectedUid)
{
    if (!r || !yz_token_is_shm(tok))
        return false;
    if (r->active)
        yz_shm_reader_close(r);
    memset(r, 0, sizeof(*r));
    r->fd = -1;

    char dirPath[YZ_SHM_DIR_CAP];
    if (!yz_shm_ensure_dir(expectedUid, false, dirPath))
        return false;

    char path[YZ_SHM_PATH_CAP];
    if (!yz_shm_format_path_for_uid(expectedUid, tok, path))
        return false;

    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0)
        return false;

    struct stat st;
    if (fstat(fd, &st) != 0 ||
        !S_ISREG(st.st_mode) ||
        st.st_uid != expectedUid ||
        (st.st_mode & 0077u) != 0u ||
        st.st_nlink > 1u ||
        st.st_size < (off_t)sizeof(yz_shm_surf_hdr_t) ||
        (uint64_t)st.st_size > (uint64_t)YZ_SHM_MAX_BYTES) {
        close(fd);
        return false;
    }

    yz_shm_surf_hdr_t hdrSnap;
    memset(&hdrSnap, 0, sizeof(hdrSnap));
    if (!yz_shm_pread_full(fd, &hdrSnap, sizeof(hdrSnap), 0)) {
        close(fd);
        return false;
    }
    if (hdrSnap.magic != YZ_SHM_SURF_MAGIC ||
        hdrSnap.version != YZ_SHM_SURF_VER ||
        hdrSnap.width == 0u || hdrSnap.height == 0u ||
        hdrSnap.width > YZ_SHM_MAX_DIM || hdrSnap.height > YZ_SHM_MAX_DIM ||
        (hdrSnap.bytes_per_row & 3u) != 0u ||
        (uint64_t)hdrSnap.bytes_per_row < (uint64_t)hdrSnap.width * 4ULL) {
        close(fd);
        return false;
    }
    uint64_t pixBytes = (uint64_t)hdrSnap.bytes_per_row * (uint64_t)hdrSnap.height;
    uint64_t need = (uint64_t)sizeof(yz_shm_surf_hdr_t) + pixBytes;
    if (need > (uint64_t)YZ_SHM_MAX_BYTES || need > (uint64_t)st.st_size) {
        close(fd);
        return false;
    }

    uint8_t *buf = (uint8_t *)malloc((size_t)pixBytes);
    if (!buf) {
        close(fd);
        return false;
    }

    r->active = true;
    r->has_frame = false;
    r->fd = fd;
    r->buf = buf;
    r->buf_size = (size_t)pixBytes;
    r->width = hdrSnap.width;
    r->height = hdrSnap.height;
    r->bytes_per_row = hdrSnap.bytes_per_row;
    r->last_seq = 0ULL;
    r->owner_uid = expectedUid;
    return true;
}

static inline bool yz_shm_reader_sync(yz_shm_surf_reader_t *r,
                                      uint64_t *outSeq,
                                      bool *outUpdated)
{
    if (outUpdated)
        *outUpdated = false;
    if (!r || !r->active || r->fd < 0 || !r->buf || r->buf_size == 0u)
        return false;

    for (uint32_t attempt = 0u; attempt < YZ_SHM_SYNC_TRIES; attempt++) {
        yz_shm_surf_hdr_t hdr1;
        if (!yz_shm_pread_full(r->fd, &hdr1, sizeof(hdr1), 0))
            return false;
        if (hdr1.magic != YZ_SHM_SURF_MAGIC ||
            hdr1.version != YZ_SHM_SURF_VER ||
            hdr1.width != r->width ||
            hdr1.height != r->height ||
            hdr1.bytes_per_row != r->bytes_per_row) {
            return false;
        }
        uint64_t s1 = hdr1.seq;
        if ((s1 & 1ULL) != 0ULL) {
            sched_yield();
            continue;
        }
        if (r->has_frame && s1 == r->last_seq) {
            if (outSeq)
                *outSeq = s1;
            return true;
        }

        if (!yz_shm_pread_full(r->fd, r->buf, r->buf_size, (off_t)sizeof(yz_shm_surf_hdr_t)))
            return false;

        yz_shm_surf_hdr_t hdr2;
        if (!yz_shm_pread_full(r->fd, &hdr2, sizeof(hdr2), 0))
            return false;
        uint64_t s2 = hdr2.seq;
        if (s1 == s2 && (s2 & 1ULL) == 0ULL &&
            hdr2.magic == YZ_SHM_SURF_MAGIC &&
            hdr2.version == YZ_SHM_SURF_VER &&
            hdr2.width == r->width &&
            hdr2.height == r->height &&
            hdr2.bytes_per_row == r->bytes_per_row) {
            r->last_seq = s2;
            r->has_frame = true;
            if (outSeq)
                *outSeq = s2;
            if (outUpdated)
                *outUpdated = true;
            return true;
        }
        sched_yield();
    }
    return false;
}
