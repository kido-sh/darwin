/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "IOSurface.h"

#if defined(__has_include)
#if __has_include(<CoreFoundation/CFRuntime.h>)
#define KIDO_IOSURFACE_HAS_CFRUNTIME 1
#include <CoreFoundation/CFRuntime.h>
#endif
#endif
#ifndef KIDO_IOSURFACE_HAS_CFRUNTIME
#define KIDO_IOSURFACE_HAS_CFRUNTIME 0
#endif

#include <pthread.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

#if KIDO_IOSURFACE_HAS_CFRUNTIME
_Static_assert(sizeof(CFRuntimeBase) == 16, "CFRuntimeBase must be 16 bytes on 64-bit Darwin");
_Static_assert(offsetof(kido_iosurface_abi_t, magic) == sizeof(CFRuntimeBase),
               "kido_iosurface_abi_t.magic must immediately follow CFRuntimeBase");
#else
_Static_assert(offsetof(kido_iosurface_abi_t, magic) == 16,
               "kido_iosurface_abi_t.magic must immediately follow 16-byte CFRuntimeBase");
#endif

enum {
    kIOSurfRowAlign   = 16u,
    kIOSurfMaxDim     = 16384u,
    kIOSurfDefBpe     = 4u,
    kIOSurfDefPixFmt  = 0x42475241u, /* 'BGRA' */
};

struct __KidoIOSurface {
    kido_iosurface_abi_t abi;
    atomic_uint ref_count;
    atomic_int use_count;
    atomic_uint seed;
    atomic_uint purgeable_state;
    uint32_t surface_id;
    size_t alloc_size;
    void *base_addr;
    CFMutableDictionaryRef values;
    pthread_mutex_t lock;
    pthread_mutex_t meta_lock;
};

const CFStringRef kKidoIOSurfaceWidth        = CFSTR("IOSurfaceWidth");
const CFStringRef kKidoIOSurfaceHeight       = CFSTR("IOSurfaceHeight");
const CFStringRef kKidoIOSurfaceBytesPerRow  = CFSTR("IOSurfaceBytesPerRow");
const CFStringRef kKidoIOSurfaceBytesPerElem = CFSTR("IOSurfaceBytesPerElement");
const CFStringRef kKidoIOSurfacePixelFormat  = CFSTR("IOSurfacePixelFormat");
const CFStringRef kKidoIOSurfaceAllocSize    = CFSTR("IOSurfaceAllocSize");
const CFStringRef kKidoIOSurfaceColorSpace   = CFSTR("IOSurfaceColorSpace");

#ifndef KIDO_IOSURFACE_NO_APPLE_ALIAS
const CFStringRef kIOSurfaceWidth            = CFSTR("IOSurfaceWidth");
const CFStringRef kIOSurfaceHeight           = CFSTR("IOSurfaceHeight");
const CFStringRef kIOSurfaceBytesPerRow      = CFSTR("IOSurfaceBytesPerRow");
const CFStringRef kIOSurfaceBytesPerElement  = CFSTR("IOSurfaceBytesPerElement");
const CFStringRef kIOSurfacePixelFormat      = CFSTR("IOSurfacePixelFormat");
const CFStringRef kIOSurfaceAllocSize        = CFSTR("IOSurfaceAllocSize");
const CFStringRef kIOSurfaceColorSpace       = CFSTR("IOSurfaceColorSpace");
#endif

static atomic_uint gNextSurfaceId = 1u;

static void kido_iosurface_destroy_fields(struct __KidoIOSurface *surface)
{
    if (!surface || surface->abi.magic != KIDO_IOSURF_MAGIC)
        return;
    pthread_mutex_destroy(&surface->meta_lock);
    pthread_mutex_destroy(&surface->lock);
    if (surface->values)
        CFRelease(surface->values);
    free(surface->base_addr);
    surface->base_addr = NULL;
    surface->values = NULL;
    surface->abi.magic = 0u;
}

#if KIDO_IOSURFACE_HAS_CFRUNTIME
static CFTypeID gKidoIOSurfaceTypeID = _kCFRuntimeNotATypeID;
static pthread_once_t gKidoIOSurfaceTypeOnce = PTHREAD_ONCE_INIT;

static void kido_iosurface_cf_finalize(CFTypeRef cf)
{
    kido_iosurface_destroy_fields((struct __KidoIOSurface *)cf);
}

static const CFRuntimeClass gKidoIOSurfaceCFClass = {
    0,
    "IOSurface",
    NULL,
    NULL,
    kido_iosurface_cf_finalize,
    NULL,
    NULL,
    NULL,
    NULL
};

static void kido_iosurface_register_type(void)
{
    gKidoIOSurfaceTypeID = _CFRuntimeRegisterClass(&gKidoIOSurfaceCFClass);
}

CFTypeID
KidoIOSurfaceGetTypeID(void)
{
    pthread_once(&gKidoIOSurfaceTypeOnce, kido_iosurface_register_type);
    return gKidoIOSurfaceTypeID;
}
#else
CFTypeID
KidoIOSurfaceGetTypeID(void)
{
    return (CFTypeID)0;
}
#endif

static bool token_is_zero(const uint8_t tok[KIDO_IOSURF_TOK_LEN])
{
    uint8_t acc = 0;
    for (uint32_t i = 0; i < KIDO_IOSURF_TOK_LEN; i++)
        acc |= tok[i];
    return acc == 0;
}

static bool read_dict_u32(CFDictionaryRef dict, CFStringRef key, uint32_t *outVal)
{
    if (!dict || !key || !outVal)
        return false;
    const void *v = CFDictionaryGetValue(dict, key);
    if (!v || CFGetTypeID(v) != CFNumberGetTypeID())
        return false;
    int64_t tmp = 0;
    if (!CFNumberGetValue((CFNumberRef)v, kCFNumberSInt64Type, &tmp) || tmp < 0 || tmp > UINT32_MAX)
        return false;
    *outVal = (uint32_t)tmp;
    return true;
}

static uint32_t align_bpr(uint32_t width, uint32_t bpe, uint32_t requested)
{
    uint64_t raw = (uint64_t)width * (uint64_t)(bpe ? bpe : kIOSurfDefBpe);
    uint64_t minAligned = (raw + (kIOSurfRowAlign - 1ULL)) & ~(uint64_t)(kIOSurfRowAlign - 1ULL);
    if (minAligned > UINT32_MAX)
        minAligned = UINT32_MAX;
    return (requested >= minAligned) ? requested : (uint32_t)minAligned;
}

static KidoIOSurfaceRef alloc_surface_common(uint32_t width,
                                             uint32_t height,
                                             uint32_t pixFmt,
                                             uint32_t bpe,
                                             uint32_t bpr,
                                             size_t allocBytes,
                                             bool allocBacking)
{
    if (width == 0 || height == 0 || width > kIOSurfMaxDim || height > kIOSurfMaxDim)
        return NULL;
    if (bpe == 0 || bpe > 64u)
        bpe = kIOSurfDefBpe;
    if (pixFmt == 0)
        pixFmt = kIOSurfDefPixFmt;
    bpr = align_bpr(width, bpe, bpr);

    uint64_t minAlloc = (uint64_t)bpr * (uint64_t)height;
    size_t finalAlloc = (allocBytes >= minAlloc) ? allocBytes : (size_t)minAlloc;
    if (finalAlloc == 0 || finalAlloc > (512ULL << 20))
        return NULL;

#if KIDO_IOSURFACE_HAS_CFRUNTIME
    struct __KidoIOSurface *s = (struct __KidoIOSurface *)_CFRuntimeCreateInstance(
        kCFAllocatorDefault,
        KidoIOSurfaceGetTypeID(),
        (CFIndex)(sizeof(*s) - sizeof(CFRuntimeBase)),
        NULL);
    if (!s)
        return NULL;
    memset((uint8_t *)s + sizeof(CFRuntimeBase), 0, sizeof(*s) - sizeof(CFRuntimeBase));
#else
    struct __KidoIOSurface *s = (struct __KidoIOSurface *)calloc(1, sizeof(*s));
    if (!s)
        return NULL;
#endif

    if (allocBacking) {
        s->base_addr = calloc(1, finalAlloc);
        if (!s->base_addr) {
#if KIDO_IOSURFACE_HAS_CFRUNTIME
            CFRelease((CFTypeRef)s);
#else
            free(s);
#endif
            return NULL;
        }
    }

    s->abi.magic = KIDO_IOSURF_MAGIC;
    s->abi.version = KIDO_IOSURF_VER;
    s->abi.width = width;
    s->abi.height = height;
    s->abi.pixel_format = pixFmt;
    s->abi.bytes_per_row = bpr;
    s->abi.bytes_per_elem = bpe;
    s->abi.has_token = 0u;
    atomic_init(&s->ref_count, 1u);
    atomic_init(&s->use_count, 0);
    atomic_init(&s->seed, 1u);
    atomic_init(&s->purgeable_state, 0u);
    s->surface_id = atomic_fetch_add(&gNextSurfaceId, 1u);
    if (s->surface_id == 0)
        s->surface_id = atomic_fetch_add(&gNextSurfaceId, 1u);
    s->alloc_size = finalAlloc;
    s->values = NULL;
    pthread_mutex_init(&s->lock, NULL);
    pthread_mutex_init(&s->meta_lock, NULL);
    return s;
}

KidoIOSurfaceRef
KidoIOSurfaceCreate(CFDictionaryRef properties)
{
    if (!properties)
        return NULL;
    uint32_t w = 0, h = 0, bpe = kIOSurfDefBpe, bpr = 0, pf = kIOSurfDefPixFmt, asz = 0;
    if (!read_dict_u32(properties, kKidoIOSurfaceWidth, &w) ||
        !read_dict_u32(properties, kKidoIOSurfaceHeight, &h))
        return NULL;
    (void)read_dict_u32(properties, kKidoIOSurfaceBytesPerElem, &bpe);
    (void)read_dict_u32(properties, kKidoIOSurfaceBytesPerRow, &bpr);
    (void)read_dict_u32(properties, kKidoIOSurfacePixelFormat, &pf);
    (void)read_dict_u32(properties, kKidoIOSurfaceAllocSize, &asz);
    return alloc_surface_common(w, h, pf, bpe, bpr, (size_t)asz, true);
}

KidoIOSurfaceRef
KidoIOSurfaceCreateWithToken(const uint8_t token[KIDO_IOSURF_TOK_LEN],
                             uint32_t width,
                             uint32_t height,
                             uint32_t pixelFormat,
                             uint32_t bytesPerRow)
{
    if (!token || token_is_zero(token))
        return NULL;
    KidoIOSurfaceRef s = alloc_surface_common(width, height, pixelFormat, kIOSurfDefBpe,
                                              bytesPerRow, 0, false);
    if (!s)
        return NULL;
    memcpy(s->abi.token, token, KIDO_IOSURF_TOK_LEN);
    s->abi.has_token = 1u;
    return s;
}

KidoIOSurfaceRef
KidoIOSurfaceRetain(KidoIOSurfaceRef surface)
{
    if (!surface || surface->abi.magic != KIDO_IOSURF_MAGIC)
        return NULL;
#if KIDO_IOSURFACE_HAS_CFRUNTIME
    return (KidoIOSurfaceRef)CFRetain((CFTypeRef)surface);
#else
    atomic_fetch_add_explicit(&surface->ref_count, 1u, memory_order_relaxed);
    return surface;
#endif
}

void
KidoIOSurfaceRelease(KidoIOSurfaceRef surface)
{
    if (!surface || surface->abi.magic != KIDO_IOSURF_MAGIC)
        return;
#if KIDO_IOSURFACE_HAS_CFRUNTIME
    CFRelease((CFTypeRef)surface);
#else
    if (atomic_fetch_sub_explicit(&surface->ref_count, 1u, memory_order_acq_rel) == 1u) {
        kido_iosurface_destroy_fields(surface);
        free(surface);
    }
#endif
}

size_t KidoIOSurfaceGetWidth(KidoIOSurfaceRef s) { return (s && s->abi.magic == KIDO_IOSURF_MAGIC) ? s->abi.width : 0; }
size_t KidoIOSurfaceGetHeight(KidoIOSurfaceRef s) { return (s && s->abi.magic == KIDO_IOSURF_MAGIC) ? s->abi.height : 0; }
uint32_t KidoIOSurfaceGetPixelFormat(KidoIOSurfaceRef s) { return (s && s->abi.magic == KIDO_IOSURF_MAGIC) ? s->abi.pixel_format : 0; }
size_t KidoIOSurfaceGetBytesPerRow(KidoIOSurfaceRef s) { return (s && s->abi.magic == KIDO_IOSURF_MAGIC) ? s->abi.bytes_per_row : 0; }
size_t KidoIOSurfaceGetBytesPerElem(KidoIOSurfaceRef s) { return (s && s->abi.magic == KIDO_IOSURF_MAGIC) ? s->abi.bytes_per_elem : 0; }
size_t KidoIOSurfaceGetAllocSize(KidoIOSurfaceRef s) { return (s && s->abi.magic == KIDO_IOSURF_MAGIC) ? s->alloc_size : 0; }
void *KidoIOSurfaceGetBaseAddress(KidoIOSurfaceRef s) { return (s && s->abi.magic == KIDO_IOSURF_MAGIC) ? s->base_addr : NULL; }
uint32_t KidoIOSurfaceGetID(KidoIOSurfaceRef s) { return (s && s->abi.magic == KIDO_IOSURF_MAGIC) ? s->surface_id : 0; }

int32_t
KidoIOSurfaceLock(KidoIOSurfaceRef s, uint32_t options, uint32_t *seed)
{
    (void)options;
    if (!s || s->abi.magic != KIDO_IOSURF_MAGIC)
        return -1;
    pthread_mutex_lock(&s->lock);
    if (seed)
        *seed = atomic_load_explicit(&s->seed, memory_order_acquire);
    return 0;
}

int32_t
KidoIOSurfaceUnlock(KidoIOSurfaceRef s, uint32_t options, uint32_t *seed)
{
    if (!s || s->abi.magic != KIDO_IOSURF_MAGIC)
        return -1;
    uint32_t cur = atomic_load_explicit(&s->seed, memory_order_relaxed);
    if ((options & 1u) == 0)
        cur = atomic_fetch_add_explicit(&s->seed, 1u, memory_order_release) + 1u;
    if (seed)
        *seed = cur;
    pthread_mutex_unlock(&s->lock);
    return 0;
}

int32_t
KidoIOSurfaceSetPurgeable(KidoIOSurfaceRef s, uint32_t newState, uint32_t *oldState)
{
    if (!s || s->abi.magic != KIDO_IOSURF_MAGIC)
        return -1;
    uint32_t prev;
    if (newState == 3u) /* kIOSurfacePurgeableKeepCurrent = 3 */
        prev = atomic_load_explicit(&s->purgeable_state, memory_order_acquire);
    else
        prev = atomic_exchange_explicit(&s->purgeable_state, newState, memory_order_acq_rel);
    if (oldState)
        *oldState = prev;
    return 0;
}

void
KidoIOSurfaceSetValue(KidoIOSurfaceRef s, CFStringRef key, CFTypeRef value)
{
    if (!s || !key || s->abi.magic != KIDO_IOSURF_MAGIC)
        return;
    pthread_mutex_lock(&s->meta_lock);
    if (!s->values && value) {
        s->values = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                              &kCFTypeDictionaryKeyCallBacks,
                                              &kCFTypeDictionaryValueCallBacks);
    }
    if (s->values) {
        if (value)
            CFDictionarySetValue(s->values, key, value);
        else
            CFDictionaryRemoveValue(s->values, key);
    }
    pthread_mutex_unlock(&s->meta_lock);
}

CFTypeRef
KidoIOSurfaceCopyValue(KidoIOSurfaceRef s, CFStringRef key)
{
    if (!s || !key || s->abi.magic != KIDO_IOSURF_MAGIC)
        return NULL;
    CFTypeRef out = NULL;
    pthread_mutex_lock(&s->meta_lock);
    if (s->values) {
        out = CFDictionaryGetValue(s->values, key);
        if (out)
            CFRetain(out);
    }
    pthread_mutex_unlock(&s->meta_lock);
    return out;
}

void
KidoIOSurfaceIncUseCount(KidoIOSurfaceRef s)
{
    if (s && s->abi.magic == KIDO_IOSURF_MAGIC)
        atomic_fetch_add_explicit(&s->use_count, 1, memory_order_relaxed);
}

void
KidoIOSurfaceDecUseCount(KidoIOSurfaceRef s)
{
    if (!s || s->abi.magic != KIDO_IOSURF_MAGIC)
        return;
    int cur = atomic_load_explicit(&s->use_count, memory_order_relaxed);
    while (cur > 0 && !atomic_compare_exchange_weak(&s->use_count, &cur, cur - 1)) {
    }
}

bool
KidoIOSurfaceIsInUse(KidoIOSurfaceRef s)
{
    if (!s || s->abi.magic != KIDO_IOSURF_MAGIC)
        return false;
    return atomic_load_explicit(&s->use_count, memory_order_acquire) > 0;
}

bool
KidoIOSurfaceHasToken(KidoIOSurfaceRef s)
{
    if (!s || s->abi.magic != KIDO_IOSURF_MAGIC)
        return false;
    pthread_mutex_lock(&s->meta_lock);
    bool has = (__atomic_load_n(&s->abi.has_token, __ATOMIC_ACQUIRE) != 0u) && !token_is_zero(s->abi.token);
    pthread_mutex_unlock(&s->meta_lock);
    return has;
}

bool
KidoIOSurfaceGetToken(KidoIOSurfaceRef s, uint8_t outToken[KIDO_IOSURF_TOK_LEN])
{
    if (!s || !outToken || s->abi.magic != KIDO_IOSURF_MAGIC)
        return false;
    pthread_mutex_lock(&s->meta_lock);
    bool ok = (__atomic_load_n(&s->abi.has_token, __ATOMIC_ACQUIRE) != 0u) && !token_is_zero(s->abi.token);
    if (ok)
        memcpy(outToken, s->abi.token, KIDO_IOSURF_TOK_LEN);
    pthread_mutex_unlock(&s->meta_lock);
    return ok;
}

bool
KidoIOSurfaceSetToken(KidoIOSurfaceRef s, const uint8_t token[KIDO_IOSURF_TOK_LEN])
{
    if (!s || !token || s->abi.magic != KIDO_IOSURF_MAGIC || token_is_zero(token))
        return false;
    pthread_mutex_lock(&s->meta_lock);
    memcpy(s->abi.token, token, KIDO_IOSURF_TOK_LEN);
    __atomic_store_n(&s->abi.has_token, 1u, __ATOMIC_RELEASE);
    pthread_mutex_unlock(&s->meta_lock);
    return true;
}

void *
KidoIOSurfaceCreateXPCObject(KidoIOSurfaceRef s)
{
    if (!s || s->abi.magic != KIDO_IOSURF_MAGIC)
        return NULL;
    kido_iosurface_xpc_t *x = (kido_iosurface_xpc_t *)calloc(1, sizeof(*x));
    if (!x)
        return NULL;
    pthread_mutex_lock(&s->meta_lock);
    bool hasTok = (__atomic_load_n(&s->abi.has_token, __ATOMIC_ACQUIRE) != 0u) && !token_is_zero(s->abi.token);
    x->magic = KIDO_IOSURF_XPC_MAGIC;
    x->version = KIDO_IOSURF_VER;
    x->width = s->abi.width;
    x->height = s->abi.height;
    x->pixel_format = s->abi.pixel_format;
    x->bytes_per_row = s->abi.bytes_per_row;
    x->bytes_per_elem = s->abi.bytes_per_elem;
    x->flags = hasTok ? 1u : 0u;
    if (hasTok)
        memcpy(x->token, s->abi.token, KIDO_IOSURF_TOK_LEN);
    pthread_mutex_unlock(&s->meta_lock);
    if (!hasTok) {
        free(x);
        return NULL;
    }
    return x;
}

KidoIOSurfaceRef
KidoIOSurfaceLookupFromXPC(void *xobj)
{
    if (!xobj)
        return NULL;
    const kido_iosurface_xpc_t *x = (const kido_iosurface_xpc_t *)xobj;
    if (x->magic != KIDO_IOSURF_XPC_MAGIC || x->version != KIDO_IOSURF_VER)
        return NULL;
    if ((x->flags & 1u) == 0 || token_is_zero(x->token))
        return NULL;
    KidoIOSurfaceRef s = KidoIOSurfaceCreateWithToken(x->token, x->width, x->height,
                                                      x->pixel_format, x->bytes_per_row);
    if (s && x->bytes_per_elem > 0)
        s->abi.bytes_per_elem = x->bytes_per_elem;
    return s;
}

void
KidoIOSurfaceReleaseXPCObject(void *xobj)
{
    if (!xobj)
        return;
    kido_iosurface_xpc_t *x = (kido_iosurface_xpc_t *)xobj;
    if (x->magic == KIDO_IOSURF_XPC_MAGIC) {
        memset(x, 0, sizeof(*x));
        free(x);
    }
}

#ifndef KIDO_IOSURFACE_NO_APPLE_ALIAS
CFTypeID IOSurfaceGetTypeID(void) { return KidoIOSurfaceGetTypeID(); }
IOSurfaceRef IOSurfaceCreate(CFDictionaryRef p) { return KidoIOSurfaceCreate(p); }
size_t IOSurfaceGetWidth(IOSurfaceRef s) { return KidoIOSurfaceGetWidth(s); }
size_t IOSurfaceGetHeight(IOSurfaceRef s) { return KidoIOSurfaceGetHeight(s); }
OSType IOSurfaceGetPixelFormat(IOSurfaceRef s) { return (OSType)KidoIOSurfaceGetPixelFormat(s); }
size_t IOSurfaceGetBytesPerRow(IOSurfaceRef s) { return KidoIOSurfaceGetBytesPerRow(s); }
size_t IOSurfaceGetBytesPerElement(IOSurfaceRef s) { return KidoIOSurfaceGetBytesPerElem(s); }
size_t IOSurfaceGetAllocSize(IOSurfaceRef s) { return KidoIOSurfaceGetAllocSize(s); }
void *IOSurfaceGetBaseAddress(IOSurfaceRef s) { return KidoIOSurfaceGetBaseAddress(s); }
IOSurfaceID IOSurfaceGetID(IOSurfaceRef s) { return KidoIOSurfaceGetID(s); }
int32_t IOSurfaceLock(IOSurfaceRef s, IOSurfaceLockOptions o, uint32_t *seed) { return KidoIOSurfaceLock(s, o, seed); }
int32_t IOSurfaceUnlock(IOSurfaceRef s, IOSurfaceLockOptions o, uint32_t *seed) { return KidoIOSurfaceUnlock(s, o, seed); }
int32_t IOSurfaceSetPurgeable(IOSurfaceRef s, uint32_t newState, uint32_t *oldState) { return KidoIOSurfaceSetPurgeable(s, newState, oldState); }
void IOSurfaceSetValue(IOSurfaceRef s, CFStringRef key, CFTypeRef value) { KidoIOSurfaceSetValue(s, key, value); }
CFTypeRef IOSurfaceCopyValue(IOSurfaceRef s, CFStringRef key) { return KidoIOSurfaceCopyValue(s, key); }
void IOSurfaceIncrementUseCount(IOSurfaceRef s) { KidoIOSurfaceIncUseCount(s); }
void IOSurfaceDecrementUseCount(IOSurfaceRef s) { KidoIOSurfaceDecUseCount(s); }
Boolean IOSurfaceIsInUse(IOSurfaceRef s) { return KidoIOSurfaceIsInUse(s) ? true : false; }
void *IOSurfaceCreateXPCObject(IOSurfaceRef s) { return KidoIOSurfaceCreateXPCObject(s); }
IOSurfaceRef IOSurfaceLookupFromXPCObject(void *x) { return KidoIOSurfaceLookupFromXPC(x); }
#endif
