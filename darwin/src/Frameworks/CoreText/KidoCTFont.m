/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoCTInternal.h"

#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum {
    kKctTypeFont       = 0x4B435401u,
    kKctTypeFontDesc   = 0x4B435402u,
    kKctMaxSearchDirs  = 16u,
    kKctDefWeight      = 400,
    kKctBoldWeight     = 700,
    kKctSemiboldWeight = 600,
    kKctMediumWeight   = 500,
    kKctLightWeight    = 300,
};

const CFStringRef kCTFontAttributeName = CFSTR("NSFont");
const CFStringRef kCTForegroundColorAttributeName = CFSTR("CTForegroundColor");
const CFStringRef kCTForegroundColorFromContextAttributeName = CFSTR("CTForegroundColorFromContext");
const CFStringRef kCTKernAttributeName = CFSTR("NSKern");
const CFStringRef kCTUnderlineStyleAttributeName = CFSTR("NSUnderline");

const CFStringRef kCTFontNameAttribute = CFSTR("NSFontNameAttribute");
const CFStringRef kCTFontFamilyNameAttribute = CFSTR("NSFontFamilyAttribute");
const CFStringRef kCTFontSizeAttribute = CFSTR("NSFontSizeAttribute");

/* --- Cached Loaded HarfBuzz Faces (Zero FreeType!) --- */

typedef struct kct_cached_face {
    char *path;
    hb_face_t *face;
    uint32_t faceKey;
    kct_font_slot_t slot;
} kct_cached_face_t;

static pthread_mutex_t gKctFontLock = PTHREAD_MUTEX_INITIALIZER;
static char *gKctSearchDirs[kKctMaxSearchDirs];
static size_t gKctSearchDirCount = 0u;
static kct_cached_face_t gKctFaces[32];
static size_t gKctFaceCount = 0u;
static uint32_t gKctNextFaceKey = 1u;
static BOOL gKctSlotPathCached[KCT_SLOT_COUNT];
static BOOL gKctSlotPathFound[KCT_SLOT_COUNT];
static char gKctSlotPaths[KCT_SLOT_COUNT][512];
static NSMutableDictionary *gKctSlotFontCache = nil;

@interface NSObject (KidoCTBridgedFont)
- (CTFontRef)kidoCTFontRef;
@end

KidoCTFont *KidoCTUnwrapFont(CTFontRef font)
{
    if (!font) return nil;
    id obj = KCT_BRIDGE(id, font);
    if ([obj isKindOfClass:[KidoCTFont class]])
        return (KidoCTFont *)obj;
    if ([obj respondsToSelector:@selector(kidoCTFontRef)]) {
        CTFontRef inner = [obj kidoCTFontRef];
        if (inner && inner != font) {
            id innerObj = KCT_BRIDGE(id, inner);
            if ([innerObj isKindOfClass:[KidoCTFont class]])
                return (KidoCTFont *)innerObj;
        }
    }
    return nil;
}

void KidoCTRegisterFontSearchDir(const char *dirPath)
{
    if (!dirPath || !dirPath[0]) return;
    pthread_mutex_lock(&gKctFontLock);
    for (size_t i = 0; i < gKctSearchDirCount; i++) {
        if (strcmp(gKctSearchDirs[i], dirPath) == 0) {
            pthread_mutex_unlock(&gKctFontLock);
            return;
        }
    }
    if (gKctSearchDirCount < kKctMaxSearchDirs) {
        gKctSearchDirs[gKctSearchDirCount++] = strdup(dirPath);
        memset(gKctSlotPathCached, 0, sizeof(gKctSlotPathCached));
        [gKctSlotFontCache removeAllObjects];
    }
    pthread_mutex_unlock(&gKctFontLock);
}

static const char *const kSlotFiles[KCT_SLOT_COUNT][4] = {
    [KCT_SLOT_SANS]   = { "Inter.ttf", "Inter-Regular.ttf", "InterVariable.ttf", NULL },
    [KCT_SLOT_MONO]   = { "JetBrainsMono.ttf", "JetBrainsMono-Regular.ttf", "GeistMono.ttf", NULL },
    [KCT_SLOT_CJK_SC] = { "NotoSansSC-Regular.otf", "NotoSansCJKsc-Regular.otf", "SourceHanSansSC-Regular.otf", NULL },
    [KCT_SLOT_CJK_JP] = { "NotoSansJP-Regular.otf", "NotoSansCJKjp-Regular.otf", "SourceHanSansJP-Regular.otf", NULL },
};

static const char *const kDefaultFontDirs[] = {
    "/System/Library/Fonts",
    "/Library/Fonts",
    "/minato/Fonts",
    "/usr/share/fonts",
    NULL,
};

static BOOL kct_try_find_file_locked(const char *dir, const char *fname, char *outBuf, size_t outCap)
{
    if (!dir || !dir[0] || !fname || !fname[0]) return NO;
    int n = snprintf(outBuf, outCap, "%s/%s", dir, fname);
    if (n <= 0 || (size_t)n >= outCap) return NO;
    return access(outBuf, R_OK) == 0 ? YES : NO;
}

static BOOL kct_locate_slot_path_locked(kct_font_slot_t slot, char *outBuf, size_t outCap)
{
    if (slot < 0 || slot >= KCT_SLOT_COUNT) slot = KCT_SLOT_SANS;

    if (gKctSlotPathCached[slot]) {
        if (!gKctSlotPathFound[slot])
            return NO;
        strncpy(outBuf, gKctSlotPaths[slot], outCap - 1u);
        outBuf[outCap - 1u] = '\0';
        return YES;
    }

    BOOL found = NO;
    char foundBuf[512];
    foundBuf[0] = '\0';
    for (size_t fi = 0; !found && kSlotFiles[slot][fi] != NULL; fi++) {
        const char *fn = kSlotFiles[slot][fi];
        for (size_t di = 0; !found && di < gKctSearchDirCount; di++) {
            if (kct_try_find_file_locked(gKctSearchDirs[di], fn, foundBuf, sizeof(foundBuf)))
                found = YES;
        }
        const char *envDir = getenv("KIDO_FONT_DIR");
        if (!found && envDir && envDir[0] && kct_try_find_file_locked(envDir, fn, foundBuf, sizeof(foundBuf)))
            found = YES;
        for (size_t di = 0; !found && kDefaultFontDirs[di] != NULL; di++) {
            if (kct_try_find_file_locked(kDefaultFontDirs[di], fn, foundBuf, sizeof(foundBuf)))
                found = YES;
        }
    }

    gKctSlotPathCached[slot] = YES;
    gKctSlotPathFound[slot] = found;
    if (found) {
        strncpy(gKctSlotPaths[slot], foundBuf, sizeof(gKctSlotPaths[slot]) - 1u);
        gKctSlotPaths[slot][sizeof(gKctSlotPaths[slot]) - 1u] = '\0';
        strncpy(outBuf, foundBuf, outCap - 1u);
        outBuf[outCap - 1u] = '\0';
    }
    return found;
}

static hb_face_t *kct_load_face_for_path_locked(const char *path, kct_font_slot_t slot, uint32_t *outKey)
{
    for (size_t i = 0; i < gKctFaceCount; i++) {
        if (strcmp(gKctFaces[i].path, path) == 0) {
            if (outKey) *outKey = gKctFaces[i].faceKey;
            return hb_face_reference(gKctFaces[i].face);
        }
    }
    hb_blob_t *blob = hb_blob_create_from_file_or_fail(path);
    if (!blob) return NULL;
    hb_face_t *face = hb_face_create(blob, 0u);
    hb_blob_destroy(blob);
    if (!face || face == hb_face_get_empty()) {
        if (face) hb_face_destroy(face);
        return NULL;
    }
    uint32_t key = gKctNextFaceKey++;
    if (gKctFaceCount < 32u) {
        gKctFaces[gKctFaceCount].path = strdup(path);
        gKctFaces[gKctFaceCount].face = hb_face_reference(face);
        gKctFaces[gKctFaceCount].faceKey = key;
        gKctFaces[gKctFaceCount].slot = slot;
        gKctFaceCount++;
    }
    if (outKey) *outKey = key;
    return face;
}

static hb_face_t *kct_face_for_slot_locked(kct_font_slot_t slot,
                                           char *outPath,
                                           size_t outPathCap,
                                           uint32_t *outKey)
{
    if (kct_locate_slot_path_locked(slot, outPath, outPathCap)) {
        hb_face_t *f = kct_load_face_for_path_locked(outPath, slot, outKey);
        if (f) return f;
    }
    /* Fallback to Sans if another slot wasn't installed. */
    if (slot != KCT_SLOT_SANS && kct_locate_slot_path_locked(KCT_SLOT_SANS, outPath, outPathCap)) {
        hb_face_t *f = kct_load_face_for_path_locked(outPath, KCT_SLOT_SANS, outKey);
        if (f) return f;
    }
    outPath[0] = '\0';
    if (outKey) *outKey = 0u;
    return NULL;
}

static NSString *kct_read_ot_name(hb_face_t *face, hb_ot_name_id_t nameId, NSString *fallback)
{
    if (!face) return fallback;
    char buf[256];
    unsigned int len = sizeof(buf);
    unsigned int got = hb_ot_name_get_utf8(face, nameId, HB_LANGUAGE_INVALID, &len, buf);
    if (got > 0u && len > 0u) {
        buf[len < sizeof(buf) ? len : (sizeof(buf) - 1u)] = '\0';
        NSString *s = [NSString stringWithUTF8String:buf];
        if (s.length > 0u) return s;
    }
    return fallback;
}

/* --- KidoCTFontDescriptor --- */

@implementation KidoCTFontDescriptor
- (CFTypeID)_cfTypeID { return kKctTypeFontDesc; }
- (void)dealloc
{
    KCT_RELEASE(_attributes);
    KCT_SUPER_DEALLOC();
}
@end

CFTypeID CTFontDescriptorGetTypeID(void) { return kKctTypeFontDesc; }

CTFontDescriptorRef CTFontDescriptorCreateWithNameAndSize(CFStringRef name, CGFloat size)
{
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    if (name) d[KCT_BRIDGE(NSString *, kCTFontNameAttribute)] = KCT_BRIDGE(NSString *, name);
    if (size > 0.0) d[KCT_BRIDGE(NSString *, kCTFontSizeAttribute)] = @(size);
    KidoCTFontDescriptor *desc = [[KidoCTFontDescriptor alloc] init];
    desc.attributes = d;
    return (CTFontDescriptorRef)KCT_BRIDGE_RETAIN(desc);
}

CTFontDescriptorRef CTFontDescriptorCreateWithAttributes(CFDictionaryRef attributes)
{
    KidoCTFontDescriptor *desc = [[KidoCTFontDescriptor alloc] init];
    desc.attributes = attributes ? KCT_BRIDGE(NSDictionary *, attributes) : [NSDictionary dictionary];
    return (CTFontDescriptorRef)KCT_BRIDGE_RETAIN(desc);
}

CFTypeRef CTFontDescriptorCopyAttribute(CTFontDescriptorRef descriptor, CFStringRef attribute)
{
    KidoCTFontDescriptor *desc = KCT_BRIDGE(KidoCTFontDescriptor *, descriptor);
    if (!desc || !attribute) return NULL;
    id val = desc.attributes[KCT_BRIDGE(NSString *, attribute)];
    if (!val) return NULL;
#if __has_feature(objc_arc)
    return (__bridge_retained CFTypeRef)val;
#else
    CFRetain((CFTypeRef)val);
    return (CFTypeRef)val;
#endif
}

/* --- KidoCTFont --- */

@implementation KidoCTFont

- (CFTypeID)_cfTypeID { return kKctTypeFont; }

- (instancetype)initWithFace:(hb_face_t *)face
                     faceKey:(uint32_t)faceKey
                        slot:(kct_font_slot_t)slot
                    filePath:(NSString *)filePath
                        size:(CGFloat)size
                      weight:(float)weight
                      matrix:(const CGAffineTransform *)matrix
{
    self = [super init];
    if (self) {
        _size = size > 0.0 ? size : 13.0;
        _matrix = matrix ? *matrix : CGAffineTransformIdentity;
        _slot = slot;
        _faceKey = faceKey;
        _weightBucket = (uint32_t)llround(weight > 0.0f ? weight : (float)kKctDefWeight);
        _filePath = [filePath copy];

        if (face) {
            _hbFace = hb_face_reference(face);
            _hbFont = hb_font_create(_hbFace);
            hb_ot_font_set_funcs(_hbFont);
            _upem = hb_face_get_upem(_hbFace);
            if (_upem == 0u) _upem = 1000u;
            hb_font_set_scale(_hbFont, (int)_upem, (int)_upem);

            if (weight > 0.0f && fabs(weight - (float)kKctDefWeight) > 1.0f) {
                hb_variation_t var;
                var.tag = HB_TAG('w', 'g', 'h', 't');
                var.value = weight;
                hb_font_set_variations(_hbFont, &var, 1u);
            }

            hb_font_extents_t ext;
            memset(&ext, 0, sizeof(ext));
            double ptScale = (double)_size / (double)_upem;
            if (hb_font_get_h_extents(_hbFont, &ext)) {
                _ascent = (CGFloat)ext.ascender * ptScale;
                _descent = (CGFloat)(-ext.descender) * ptScale;
                _leading = (CGFloat)ext.line_gap * ptScale;
            } else {
                _ascent = _size * 0.8;
                _descent = _size * 0.2;
                _leading = 0.0;
            }
            if (_ascent <= 0.0) _ascent = _size * 0.8;
            if (_descent < 0.0) _descent = -_descent;
            _capHeight = _ascent * 0.72;
            _xHeight = _ascent * 0.52;
            _bbox = CGRectMake(0.0, -_descent, _size, _ascent + _descent);

            NSString *defName = (slot == KCT_SLOT_MONO) ? @"JetBrainsMono"
                              : (slot == KCT_SLOT_CJK_SC) ? @"NotoSansSC-Regular"
                              : (slot == KCT_SLOT_CJK_JP) ? @"NotoSansJP-Regular"
                              : @"Inter";
            _psName = KCT_RETAIN(kct_read_ot_name(_hbFace, HB_OT_NAME_ID_POSTSCRIPT_NAME, defName));
            _familyName = KCT_RETAIN(kct_read_ot_name(_hbFace, HB_OT_NAME_ID_FONT_FAMILY, defName));
            _fullName = KCT_RETAIN(kct_read_ot_name(_hbFace, HB_OT_NAME_ID_FULL_NAME, defName));
        } else {
            _upem = 1000u;
            _ascent = _size * 0.8;
            _descent = _size * 0.2;
            _leading = 0.0;
            _capHeight = _size * 0.7;
            _xHeight = _size * 0.5;
            _bbox = CGRectMake(0.0, -_descent, _size, _ascent + _descent);
            _psName = @"KidoFallback";
            _familyName = @"KidoFallback";
            _fullName = @"KidoFallback";
        }
    }
    return self;
}

- (void)dealloc
{
    if (_cgFont) CGFontRelease(_cgFont);
    if (_hbFont) hb_font_destroy(_hbFont);
    if (_hbFace) hb_face_destroy(_hbFace);
    KCT_RELEASE(_psName);
    KCT_RELEASE(_familyName);
    KCT_RELEASE(_fullName);
    KCT_RELEASE(_filePath);
    KCT_SUPER_DEALLOC();
}

- (BOOL)hasGlyphForCodepoint:(uint32_t)cp
{
    if (!_hbFont) return NO;
    hb_codepoint_t gid = 0u;
    return hb_font_get_nominal_glyph(_hbFont, cp, &gid) && gid != 0u;
}

- (uint64_t)slugCacheKeyForGlyph:(CGGlyph)gid
{
    return (((uint64_t)_faceKey & 0xFFFFFu) << 44) |
           (((uint64_t)_weightBucket & 0xFFFu) << 32) |
           (uint64_t)gid;
}

- (hb_font_t *)hbFont { return _hbFont; }
- (CGFloat)scaleToPoints { return _upem > 0u ? (_size / (CGFloat)_upem) : 0.0; }

/* Convenience selectors so NSFont/CTFont toll-free calls work cleanly. */
- (NSString *)fontName { return _psName; }
- (NSString *)familyName { return _familyName; }
- (CGFloat)pointSize { return _size; }
- (CGFloat)ascender { return _ascent; }
- (CGFloat)descender { return -_descent; }
- (CGFloat)leading { return _leading; }

@end

static void kct_classify_name(NSString *name, kct_font_slot_t *outSlot, float *outWeight)
{
    kct_font_slot_t slot = KCT_SLOT_SANS;
    float weight = (float)kKctDefWeight;
    if (name && name.length > 0u) {
        NSString *low = [name lowercaseString];
        if ([low rangeOfString:@"mono"].location != NSNotFound ||
            [low rangeOfString:@"menlo"].location != NSNotFound ||
            [low rangeOfString:@"monaco"].location != NSNotFound ||
            [low rangeOfString:@"courier"].location != NSNotFound ||
            [low rangeOfString:@"code"].location != NSNotFound) {
            slot = KCT_SLOT_MONO;
        } else if ([low rangeOfString:@"jp"].location != NSNotFound ||
                   [low rangeOfString:@"hiragino"].location != NSNotFound ||
                   [low rangeOfString:@"japan"].location != NSNotFound) {
            slot = KCT_SLOT_CJK_JP;
        } else if ([low rangeOfString:@"sc"].location != NSNotFound ||
                   [low rangeOfString:@"cjk"].location != NSNotFound ||
                   [low rangeOfString:@"pingfang"].location != NSNotFound ||
                   [low rangeOfString:@"han"].location != NSNotFound ||
                   [low rangeOfString:@"noto"].location != NSNotFound) {
            slot = KCT_SLOT_CJK_SC;
        }
        if ([low rangeOfString:@"bold"].location != NSNotFound) {
            weight = ([low rangeOfString:@"semi"].location != NSNotFound)
                         ? (float)kKctSemiboldWeight
                         : (float)kKctBoldWeight;
        } else if ([low rangeOfString:@"medium"].location != NSNotFound) {
            weight = (float)kKctMediumWeight;
        } else if ([low rangeOfString:@"light"].location != NSNotFound) {
            weight = (float)kKctLightWeight;
        }
    }
    if (outSlot) *outSlot = slot;
    if (outWeight) *outWeight = weight;
}

KidoCTFont *KidoCTFontCreateForSlot(kct_font_slot_t slot, CGFloat size, float weight)
{
    CGFloat normSize = size > 0.0 ? size : 13.0;
    uint32_t wBucket = (uint32_t)llround(weight > 0.0f ? weight : (float)kKctDefWeight);
    uint32_t szTenths = (uint32_t)llround(normSize * 10.0);
    uint64_t cacheKey = (((uint64_t)(uint32_t)slot & 0xFu) << 48) |
                        (((uint64_t)wBucket & 0xFFFFu) << 32) |
                        (uint64_t)szTenths;
    NSNumber *keyObj = @(cacheKey);

    char path[512];
    uint32_t faceKey = 0u;
    pthread_mutex_lock(&gKctFontLock);
    KidoCTFont *cached = gKctSlotFontCache ? gKctSlotFontCache[keyObj] : nil;
    if (cached) {
        KidoCTFont *ret = KCT_RETAIN(cached);
        pthread_mutex_unlock(&gKctFontLock);
        return ret;
    }
    hb_face_t *face = kct_face_for_slot_locked(slot, path, sizeof(path), &faceKey);
    pthread_mutex_unlock(&gKctFontLock);

    NSString *nsPath = path[0] ? [NSString stringWithUTF8String:path] : nil;
    KidoCTFont *font = [[KidoCTFont alloc] initWithFace:face
                                                faceKey:faceKey
                                                   slot:slot
                                               filePath:nsPath
                                                   size:normSize
                                                 weight:(float)wBucket
                                                 matrix:NULL];
    if (face) hb_face_destroy(face);

    if (font) {
        pthread_mutex_lock(&gKctFontLock);
        if (!gKctSlotFontCache)
            gKctSlotFontCache = [[NSMutableDictionary alloc] init];
        if (gKctSlotFontCache.count >= 64u)
            [gKctSlotFontCache removeAllObjects];
        gKctSlotFontCache[keyObj] = font;
        pthread_mutex_unlock(&gKctFontLock);
    }
    return font; /* returns +1 owned */
}

static BOOL kct_is_kana(uint32_t cp)
{
    return (cp >= 0x3040u && cp <= 0x30FFu) ||
           (cp >= 0x31F0u && cp <= 0x31FFu) ||
           (cp >= 0xFF65u && cp <= 0xFF9Fu);
}

static BOOL kct_is_cjk(uint32_t cp)
{
    return (cp >= 0x3000u && cp <= 0x303Fu) ||
           (cp >= 0x3400u && cp <= 0x4DBFu) ||
           (cp >= 0x4E00u && cp <= 0x9FFFu) ||
           (cp >= 0xF900u && cp <= 0xFAFFu) ||
           (cp >= 0xFF00u && cp <= 0xFFEFu);
}

KidoCTFont *KidoCTFontResolveFallback(KidoCTFont *baseFont, uint32_t cp, BOOL preferJP)
{
    if (baseFont && [baseFont hasGlyphForCodepoint:cp])
        return KCT_RETAIN(baseFont);

    CGFloat sz = baseFont ? baseFont->_size : 13.0;
    float w = baseFont ? (float)baseFont->_weightBucket : (float)kKctDefWeight;

    kct_font_slot_t order[KCT_SLOT_COUNT];
    if (kct_is_kana(cp)) {
        order[0] = KCT_SLOT_CJK_JP;
        order[1] = KCT_SLOT_CJK_SC;
        order[2] = KCT_SLOT_SANS;
        order[3] = KCT_SLOT_MONO;
    } else if (kct_is_cjk(cp)) {
        order[0] = preferJP ? KCT_SLOT_CJK_JP : KCT_SLOT_CJK_SC;
        order[1] = preferJP ? KCT_SLOT_CJK_SC : KCT_SLOT_CJK_JP;
        order[2] = KCT_SLOT_SANS;
        order[3] = KCT_SLOT_MONO;
    } else {
        order[0] = KCT_SLOT_SANS;
        order[1] = KCT_SLOT_MONO;
        order[2] = KCT_SLOT_CJK_SC;
        order[3] = KCT_SLOT_CJK_JP;
    }

    for (int i = 0; i < KCT_SLOT_COUNT; i++) {
        KidoCTFont *cand = KidoCTFontCreateForSlot(order[i], sz, w);
        if (cand && [cand hasGlyphForCodepoint:cp])
            return cand;
        KCT_RELEASE(cand);
    }
    return baseFont ? KCT_RETAIN(baseFont) : KidoCTFontCreateForSlot(KCT_SLOT_SANS, sz, w);
}

KidoCTFont *KidoCTFontForCGFont(CGFontRef cgFont, CGFloat size)
{
    if (!cgFont)
        return KidoCTFontCreateForSlot(KCT_SLOT_SANS, size, (float)kKctDefWeight);
    CFDataRef raw = KidoCGFontCopyRawData(cgFont);
    if (raw) {
        const char *bytes = (const char *)CFDataGetBytePtr(raw);
        unsigned int len = (unsigned int)CFDataGetLength(raw);
        hb_blob_t *blob = hb_blob_create(bytes, len, HB_MEMORY_MODE_DUPLICATE, NULL, NULL);
        CFRelease(raw);
        if (blob) {
            hb_face_t *face = hb_face_create(blob, 0u);
            hb_blob_destroy(blob);
            if (face && face != hb_face_get_empty()) {
                pthread_mutex_lock(&gKctFontLock);
                uint32_t key = gKctNextFaceKey++;
                pthread_mutex_unlock(&gKctFontLock);
                KidoCTFont *f = [[KidoCTFont alloc] initWithFace:face
                                                         faceKey:key
                                                            slot:KCT_SLOT_SANS
                                                        filePath:nil
                                                            size:size
                                                          weight:(float)kKctDefWeight
                                                          matrix:NULL];
                hb_face_destroy(face);
                return f;
            }
            if (face) hb_face_destroy(face);
        }
    }
    CFStringRef ps = CGFontCopyPostScriptName(cgFont);
    NSString *ns = ps ? KCT_BRIDGE(NSString *, ps) : @"Inter";
    kct_font_slot_t slot = KCT_SLOT_SANS;
    float weight = (float)kKctDefWeight;
    kct_classify_name(ns, &slot, &weight);
    if (ps) CFRelease(ps);
    return KidoCTFontCreateForSlot(slot, size, weight);
}

/* --- Public CoreText CTFont C ABI --- */

CFTypeID CTFontGetTypeID(void) { return kKctTypeFont; }

CTFontRef CTFontCreateWithNameAndOptions(CFStringRef name,
                                         CGFloat size,
                                         const CGAffineTransform *matrix,
                                         CTFontOptions options)
{
    (void)options;
    NSString *ns = name ? KCT_BRIDGE(NSString *, name) : @"Inter";
    kct_font_slot_t slot = KCT_SLOT_SANS;
    float weight = (float)kKctDefWeight;
    kct_classify_name(ns, &slot, &weight);

    char path[512];
    uint32_t faceKey = 0u;
    pthread_mutex_lock(&gKctFontLock);
    hb_face_t *face = NULL;
    if ([ns hasPrefix:@"/"] && access(ns.UTF8String, R_OK) == 0) {
        strncpy(path, ns.UTF8String, sizeof(path) - 1u);
        path[sizeof(path) - 1u] = '\0';
        face = kct_load_face_for_path_locked(path, slot, &faceKey);
    }
    if (!face)
        face = kct_face_for_slot_locked(slot, path, sizeof(path), &faceKey);
    pthread_mutex_unlock(&gKctFontLock);

    NSString *nsPath = path[0] ? [NSString stringWithUTF8String:path] : nil;
    KidoCTFont *f = [[KidoCTFont alloc] initWithFace:face
                                             faceKey:faceKey
                                                slot:slot
                                            filePath:nsPath
                                                size:(size > 0.0 ? size : 13.0)
                                              weight:weight
                                              matrix:matrix];
    if (face) hb_face_destroy(face);
    return (CTFontRef)KCT_BRIDGE_RETAIN(f);
}

CTFontRef CTFontCreateWithName(CFStringRef name, CGFloat size, const CGAffineTransform *matrix)
{
    return CTFontCreateWithNameAndOptions(name, size, matrix, kCTFontOptionsDefault);
}

CTFontRef CTFontCreateWithFontDescriptor(CTFontDescriptorRef descriptor,
                                         CGFloat size,
                                         const CGAffineTransform *matrix)
{
    KidoCTFontDescriptor *d = KCT_BRIDGE(KidoCTFontDescriptor *, descriptor);
    NSString *name = d ? (d.attributes[KCT_BRIDGE(NSString *, kCTFontNameAttribute)]
                          ?: d.attributes[KCT_BRIDGE(NSString *, kCTFontFamilyNameAttribute)])
                       : nil;
    CGFloat sz = size;
    if (sz <= 0.0 && d) {
        NSNumber *n = d.attributes[KCT_BRIDGE(NSString *, kCTFontSizeAttribute)];
        if ([n isKindOfClass:[NSNumber class]])
            sz = (CGFloat)n.doubleValue;
    }
    return CTFontCreateWithName(name ? KCT_BRIDGE(CFStringRef, name) : CFSTR("Inter"), sz, matrix);
}

CTFontRef CTFontCreateWithGraphicsFont(CGFontRef graphicsFont,
                                       CGFloat size,
                                       const CGAffineTransform *matrix,
                                       CTFontDescriptorRef attributes)
{
    (void)attributes;
    KidoCTFont *f = KidoCTFontForCGFont(graphicsFont, size > 0.0 ? size : 13.0);
    if (f && matrix) f->_matrix = *matrix;
    return (CTFontRef)KCT_BRIDGE_RETAIN(f);
}

CTFontRef CTFontCreateUIFontForLanguage(CTFontUIFontType uiType, CGFloat size, CFStringRef language)
{
    (void)language;
    CGFloat sz = size > 0.0 ? size : 13.0;
    if (uiType == kCTFontUIFontUserFixedPitch)
        return (CTFontRef)KCT_BRIDGE_RETAIN(KidoCTFontCreateForSlot(KCT_SLOT_MONO, sz, (float)kKctDefWeight));
    if (uiType == kCTFontUIFontEmphasizedSystem || uiType == kCTFontUIFontSmallEmphasizedSystem)
        return (CTFontRef)KCT_BRIDGE_RETAIN(KidoCTFontCreateForSlot(KCT_SLOT_SANS, sz, (float)kKctBoldWeight));
    return (CTFontRef)KCT_BRIDGE_RETAIN(KidoCTFontCreateForSlot(KCT_SLOT_SANS, sz, (float)kKctDefWeight));
}

CTFontRef CTFontCreateCopyWithAttributes(CTFontRef font,
                                         CGFloat size,
                                         const CGAffineTransform *matrix,
                                         CTFontDescriptorRef attributes)
{
    KidoCTFont *src = KidoCTUnwrapFont(font);
    if (!src)
        return CTFontCreateWithFontDescriptor(attributes, size, matrix);
    CGFloat nsz = size > 0.0 ? size : src->_size;
    KidoCTFont *cp = [[KidoCTFont alloc] initWithFace:src->_hbFace
                                              faceKey:src->_faceKey
                                                 slot:src->_slot
                                             filePath:src->_filePath
                                                 size:nsz
                                               weight:(float)src->_weightBucket
                                               matrix:(matrix ? matrix : &src->_matrix)];
    return (CTFontRef)KCT_BRIDGE_RETAIN(cp);
}

CTFontRef CTFontCreateForString(CTFontRef currentFont, CFStringRef string, CFRange range)
{
    KidoCTFont *base = KidoCTUnwrapFont(currentFont);
    if (!string)
        return base ? (CTFontRef)CFRetain(currentFont) : CTFontCreateWithName(CFSTR("Inter"), 13.0, NULL);

    NSString *ns = KCT_BRIDGE(NSString *, string);
    NSUInteger len = ns.length;
    NSUInteger loc = (range.location >= 0 && (NSUInteger)range.location < len) ? (NSUInteger)range.location : 0u;
    NSUInteger rlen = (range.length > 0 && (NSUInteger)range.length <= len - loc) ? (NSUInteger)range.length : (len - loc);
    if (rlen == 0u)
        return base ? (CTFontRef)CFRetain(currentFont) : CTFontCreateWithName(CFSTR("Inter"), 13.0, NULL);

    NSString *sub = [ns substringWithRange:NSMakeRange(loc, rlen)];
    BOOL hasKana = NO;
    uint32_t firstUncovered = 0u;
    NSUInteger i = 0u;
    while (i < sub.length) {
        unichar c1 = [sub characterAtIndex:i++];
        uint32_t cp = c1;
        if (c1 >= 0xD800u && c1 <= 0xDBFFu && i < sub.length) {
            unichar c2 = [sub characterAtIndex:i++];
            if (c2 >= 0xDC00u && c2 <= 0xDFFFu)
                cp = 0x10000u + (((uint32_t)(c1 - 0xD800u) << 10) | (uint32_t)(c2 - 0xDC00u));
        }
        if (kct_is_kana(cp)) hasKana = YES;
        if (firstUncovered == 0u && (!base || ![base hasGlyphForCodepoint:cp]))
            firstUncovered = cp;
    }

    if (firstUncovered == 0u && base) {
        CFRetain(currentFont);
        return currentFont;
    }
    KidoCTFont *resolved = KidoCTFontResolveFallback(base, firstUncovered ? firstUncovered : (uint32_t)'A', hasKana);
    return (CTFontRef)KCT_BRIDGE_RETAIN(resolved);
}

CGFloat CTFontGetSize(CTFontRef font) { KidoCTFont *f = KidoCTUnwrapFont(font); return f ? f->_size : 0.0; }
CGAffineTransform CTFontGetMatrix(CTFontRef font) { KidoCTFont *f = KidoCTUnwrapFont(font); return f ? f->_matrix : CGAffineTransformIdentity; }
CGFloat CTFontGetAscent(CTFontRef font) { KidoCTFont *f = KidoCTUnwrapFont(font); return f ? f->_ascent : 0.0; }
CGFloat CTFontGetDescent(CTFontRef font) { KidoCTFont *f = KidoCTUnwrapFont(font); return f ? f->_descent : 0.0; }
CGFloat CTFontGetLeading(CTFontRef font) { KidoCTFont *f = KidoCTUnwrapFont(font); return f ? f->_leading : 0.0; }
CGFloat CTFontGetCapHeight(CTFontRef font) { KidoCTFont *f = KidoCTUnwrapFont(font); return f ? f->_capHeight : 0.0; }
CGFloat CTFontGetXHeight(CTFontRef font) { KidoCTFont *f = KidoCTUnwrapFont(font); return f ? f->_xHeight : 0.0; }
unsigned CTFontGetUnitsPerEm(CTFontRef font) { KidoCTFont *f = KidoCTUnwrapFont(font); return f ? f->_upem : 0u; }
CGRect CTFontGetBoundingBox(CTFontRef font) { KidoCTFont *f = KidoCTUnwrapFont(font); return f ? f->_bbox : CGRectZero; }
CFIndex CTFontGetGlyphCount(CTFontRef font) { KidoCTFont *f = KidoCTUnwrapFont(font); return (f && f->_hbFace) ? (CFIndex)hb_face_get_glyph_count(f->_hbFace) : 0; }

CFStringRef CTFontCopyPostScriptName(CTFontRef font)
{
    KidoCTFont *f = KidoCTUnwrapFont(font);
    return (f && f->_psName) ? CFStringCreateCopy(kCFAllocatorDefault, KCT_BRIDGE(CFStringRef, f->_psName)) : NULL;
}

CFStringRef CTFontCopyFamilyName(CTFontRef font)
{
    KidoCTFont *f = KidoCTUnwrapFont(font);
    return (f && f->_familyName) ? CFStringCreateCopy(kCFAllocatorDefault, KCT_BRIDGE(CFStringRef, f->_familyName)) : NULL;
}

CFStringRef CTFontCopyFullName(CTFontRef font)
{
    KidoCTFont *f = KidoCTUnwrapFont(font);
    return (f && f->_fullName) ? CFStringCreateCopy(kCFAllocatorDefault, KCT_BRIDGE(CFStringRef, f->_fullName)) : NULL;
}

CFStringRef CTFontCopyDisplayName(CTFontRef font) { return CTFontCopyFullName(font); }

CGFontRef CTFontCopyGraphicsFont(CTFontRef font, CTFontDescriptorRef *attributes)
{
    if (attributes) *attributes = NULL;
    KidoCTFont *f = KidoCTUnwrapFont(font);
    if (!f) return NULL;

    pthread_mutex_lock(&gKctFontLock);
    CGFontRef existing = f->_cgFont ? CGFontRetain(f->_cgFont) : NULL;
    pthread_mutex_unlock(&gKctFontLock);
    if (existing) return existing;

    CGFontRef built = NULL;
    if (f->_filePath.length > 0u) {
        CGDataProviderRef prov = CGDataProviderCreateWithFilename(f->_filePath.UTF8String);
        if (prov) {
            built = CGFontCreateWithDataProvider(prov);
            CGDataProviderRelease(prov);
        }
    }
    if (!built)
        built = CGFontCreateWithFontName(KCT_BRIDGE(CFStringRef, f->_psName));
    if (built && f->_hbFace) {
        double inv = (f->_size > 0.0) ? ((double)f->_upem / (double)f->_size) : 1.0;
        KidoCGFontSetMetrics(built, (int)f->_upem,
                             (int)llround(f->_ascent * inv),
                             -(int)llround(f->_descent * inv),
                             (int)llround(f->_leading * inv),
                             (size_t)hb_face_get_glyph_count(f->_hbFace),
                             KCT_BRIDGE(CFStringRef, f->_psName),
                             KCT_BRIDGE(CFStringRef, f->_fullName));
    }

    pthread_mutex_lock(&gKctFontLock);
    if (!f->_cgFont && built) {
        f->_cgFont = built;
        built = NULL;
    }
    CGFontRef ret = f->_cgFont ? CGFontRetain(f->_cgFont) : NULL;
    pthread_mutex_unlock(&gKctFontLock);
    if (built) CGFontRelease(built);
    return ret;
}

bool CTFontGetGlyphsForCharacters(CTFontRef font, const UniChar *characters, CGGlyph *glyphs, CFIndex count)
{
    KidoCTFont *f = KidoCTUnwrapFont(font);
    if (!f || !f->_hbFont || !characters || !glyphs || count <= 0) return false;
    bool allFound = true;
    for (CFIndex i = 0; i < count; i++) {
        hb_codepoint_t gid = 0u;
        if (hb_font_get_nominal_glyph(f->_hbFont, (hb_codepoint_t)characters[i], &gid) && gid != 0u) {
            glyphs[i] = (CGGlyph)gid;
        } else {
            glyphs[i] = 0u;
            allFound = false;
        }
    }
    return allFound;
}

double CTFontGetAdvancesForGlyphs(CTFontRef font,
                                  CTFontOrientation orientation,
                                  const CGGlyph *glyphs,
                                  CGSize *advances,
                                  CFIndex count)
{
    (void)orientation;
    KidoCTFont *f = KidoCTUnwrapFont(font);
    if (!f || !f->_hbFont || !glyphs || count <= 0) return 0.0;
    double scale = (double)[f scaleToPoints];
    double total = 0.0;
    for (CFIndex i = 0; i < count; i++) {
        hb_position_t adv = hb_font_get_glyph_h_advance(f->_hbFont, (hb_codepoint_t)glyphs[i]);
        double w = (double)adv * scale;
        if (advances) advances[i] = CGSizeMake(w, 0.0);
        total += w;
    }
    return total;
}

CGRect CTFontGetBoundingRectsForGlyphs(CTFontRef font,
                                       CTFontOrientation orientation,
                                       const CGGlyph *glyphs,
                                       CGRect *boundingRects,
                                       CFIndex count)
{
    (void)orientation;
    KidoCTFont *f = KidoCTUnwrapFont(font);
    if (!f || !f->_hbFont || !glyphs || count <= 0) return CGRectNull;
    double scale = (double)[f scaleToPoints];
    CGRect total = CGRectNull;
    for (CFIndex i = 0; i < count; i++) {
        hb_glyph_extents_t ext;
        CGRect r = CGRectZero;
        if (hb_font_get_glyph_extents(f->_hbFont, (hb_codepoint_t)glyphs[i], &ext)) {
            double x = (double)ext.x_bearing * scale;
            double w = (double)ext.width * scale;
            double h = (double)(-ext.height) * scale;
            double y = (double)(ext.y_bearing + ext.height) * scale;
            r = CGRectMake(x, y, w, h);
        }
        if (boundingRects) boundingRects[i] = r;
        total = CGRectUnion(total, r);
    }
    return total;
}
