/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoCTInternal.h"

#include <ctype.h>
#include <dirent.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum {
    kKctTypeFont       = 0x4B435401u,
    kKctTypeFontDesc   = 0x4B435402u,
    kKctTypeFontColl   = 0x4B435405u,
    kKctMaxSearchDirs  = 16u,
    kKctMaxFaces       = 64u,
    kKctMaxVarAxes     = 64u,
    kKctMaxUnwrapHops  = 4,
    kKctMaxFontBytes   = 128u * 1024u * 1024u,
    kKctDefWeight      = 400,
    kKctBoldWeight     = 700,
    kKctSemiboldWeight = 600,
    kKctMediumWeight   = 500,
    kKctLightWeight    = 300,
    kKctMaxUnicode     = 0x10FFFFu,
};

/* --- Public CoreText Attribute & Trait Constants (Apple Runtime Values) --- */

const CFStringRef kCTFontAttributeName = CFSTR("NSFont");
const CFStringRef kCTForegroundColorAttributeName = CFSTR("CTForegroundColor");
const CFStringRef kCTForegroundColorFromContextAttributeName = CFSTR("CTForegroundColorFromContext");
const CFStringRef kCTKernAttributeName = CFSTR("NSKern");
const CFStringRef kCTUnderlineStyleAttributeName = CFSTR("NSUnderline");

const CFStringRef kCTFontNameAttribute = CFSTR("NSFontNameAttribute");
const CFStringRef kCTFontDisplayNameAttribute = CFSTR("NSFontVisibleNameAttribute");
const CFStringRef kCTFontFamilyNameAttribute = CFSTR("NSFontFamilyAttribute");
const CFStringRef kCTFontStyleNameAttribute = CFSTR("NSFontFaceAttribute");
const CFStringRef kCTFontTraitsAttribute = CFSTR("NSCTFontTraitsAttribute");
const CFStringRef kCTFontVariationAttribute = CFSTR("NSCTFontVariationAttribute");
const CFStringRef kCTFontVariationAxesAttribute = CFSTR("NSCTFontVariationAxesAttribute");
const CFStringRef kCTFontSizeAttribute = CFSTR("NSFontSizeAttribute");
const CFStringRef kCTFontCharacterSetAttribute = CFSTR("NSCTFontCharacterSetAttribute");
const CFStringRef kCTFontFeatureSettingsAttribute = CFSTR("NSCTFontFeatureSettingsAttribute");

const CFStringRef kCTFontSymbolicTrait = CFSTR("NSCTFontSymbolicTrait");
const CFStringRef kCTFontWeightTrait = CFSTR("NSCTFontWeightTrait");
const CFStringRef kCTFontWidthTrait = CFSTR("NSCTFontProportionTrait");
const CFStringRef kCTFontSlantTrait = CFSTR("NSCTFontSlantTrait");

const CFStringRef kCTFontVariationAxisIdentifierKey = CFSTR("NSCTVariationAxisIdentifier");
const CFStringRef kCTFontVariationAxisMinimumValueKey = CFSTR("NSCTVariationAxisMinimumValue");
const CFStringRef kCTFontVariationAxisMaximumValueKey = CFSTR("NSCTVariationAxisMaximumValue");
const CFStringRef kCTFontVariationAxisDefaultValueKey = CFSTR("NSCTVariationAxisDefaultValue");
const CFStringRef kCTFontVariationAxisNameKey = CFSTR("NSCTVariationAxisName");

const CFStringRef kCTFontOpenTypeFeatureTag = CFSTR("CTFeatureOpenTypeTag");
const CFStringRef kCTFontOpenTypeFeatureValue = CFSTR("CTFeatureOpenTypeValue");

static inline CFTypeRef kct_cf_retain_objc(id obj)
{
    if (!obj) return NULL;
#if __has_feature(objc_arc)
    return (__bridge_retained CFTypeRef)obj;
#else
    return (CFTypeRef)[obj retain];
#endif
}

static inline uint16_t kct_be16(const uint8_t *p)
{
    return (uint16_t)(((uint16_t)p[0] << 8) | (uint16_t)p[1]);
}

static inline int16_t kct_be16s(const uint8_t *p)
{
    return (int16_t)kct_be16(p);
}

static inline uint32_t kct_be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static inline CGFloat kct_clamp_size(CGFloat sz, CGFloat fallback)
{
    if (!isfinite(sz) || sz <= 0.0) return fallback;
    if (sz > 65536.0) return 65536.0;
    return sz;
}

static inline float kct_clamp_weight(float w, float fallback)
{
    if (!isfinite(w) || w <= 0.0f) return fallback;
    if (w < 1.0f) return 1.0f;
    if (w > 1000.0f) return 1000.0f;
    return w;
}

static inline NSString *kct_str_attr(NSDictionary *d, CFStringRef key)
{
    if (!d || !key) return nil;
    id v = d[KCT_BRIDGE(NSString *, key)];
    return [v isKindOfClass:[NSString class]] ? (NSString *)v : nil;
}

/* --- Cached Loaded HarfBuzz Faces (Zero FreeType!) --- */

typedef struct kct_cached_face {
    char *path;
    hb_face_t *face;
    hb_font_t *probeFont;
    hb_set_t *unicodes;
    uint32_t faceKey;
    kct_font_slot_t slot;
} kct_cached_face_t;

static pthread_mutex_t gKctFontLock = PTHREAD_MUTEX_INITIALIZER;
static char *gKctSearchDirs[kKctMaxSearchDirs];
static size_t gKctSearchDirCount = 0u;
static kct_cached_face_t gKctFaces[kKctMaxFaces];
static size_t gKctFaceCount = 0u;
static uint32_t gKctNextFaceKey = 1u;
static BOOL gKctSlotPathCached[KCT_SLOT_COUNT];
static BOOL gKctSlotPathFound[KCT_SLOT_COUNT];
static char gKctSlotPaths[KCT_SLOT_COUNT][512];
static BOOL gKctDirsScanned = NO;
static NSMutableDictionary *gKctSlotFontCache = nil;

@interface NSObject (KidoCTBridgedObjects)
- (CTFontRef)kidoCTFontRef;
- (CTFontDescriptorRef)kidoCTFontDescriptorRef;
@end

KidoCTFont *KidoCTUnwrapFont(CTFontRef font)
{
    CTFontRef cur = font;
    for (int hop = 0; hop < kKctMaxUnwrapHops && cur != NULL; hop++) {
        id obj = KCT_BRIDGE(id, cur);
        if ([obj isKindOfClass:[KidoCTFont class]])
            return (KidoCTFont *)obj;
        if (![obj respondsToSelector:@selector(kidoCTFontRef)])
            return nil;
        CTFontRef next = [obj kidoCTFontRef];
        if (!next || next == cur)
            return nil;
        cur = next;
    }
    return nil;
}

KidoCTFontDescriptor *KidoCTUnwrapDescriptor(CTFontDescriptorRef desc)
{
    CTFontDescriptorRef cur = desc;
    for (int hop = 0; hop < kKctMaxUnwrapHops && cur != NULL; hop++) {
        id obj = KCT_BRIDGE(id, cur);
        if ([obj isKindOfClass:[KidoCTFontDescriptor class]])
            return (KidoCTFontDescriptor *)obj;
        if (![obj respondsToSelector:@selector(kidoCTFontDescriptorRef)])
            return nil;
        CTFontDescriptorRef next = [obj kidoCTFontDescriptorRef];
        if (!next || next == cur)
            return nil;
        cur = next;
    }
    return nil;
}

void KidoCTRegisterFontSearchDir(const char *dirPath)
{
    if (!dirPath || !dirPath[0]) return;
    pthread_mutex_lock(&gKctFontLock);
    for (size_t i = 0; i < gKctSearchDirCount; i++) {
        if (gKctSearchDirs[i] && strcmp(gKctSearchDirs[i], dirPath) == 0) {
            pthread_mutex_unlock(&gKctFontLock);
            return;
        }
    }
    if (gKctSearchDirCount < kKctMaxSearchDirs) {
        char *dupDir = strdup(dirPath);
        if (dupDir) {
            gKctSearchDirs[gKctSearchDirCount++] = dupDir;
            memset(gKctSlotPathCached, 0, sizeof(gKctSlotPathCached));
            gKctDirsScanned = NO;
            [gKctSlotFontCache removeAllObjects];
        }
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
    if (!path || !path[0]) return NULL;
    for (size_t i = 0; i < gKctFaceCount; i++) {
        if (gKctFaces[i].path && strcmp(gKctFaces[i].path, path) == 0) {
            if (outKey) *outKey = gKctFaces[i].faceKey;
            return hb_face_reference(gKctFaces[i].face);
        }
    }
    hb_blob_t *blob = hb_blob_create_from_file_or_fail(path);
    if (!blob) return NULL;
    hb_face_t *face = hb_face_create(blob, 0u);
    hb_blob_destroy(blob);
    if (!face || face == hb_face_get_empty() ||
        hb_face_get_glyph_count(face) == 0u || hb_face_get_upem(face) == 0u) {
        if (face) hb_face_destroy(face);
        return NULL;
    }
    uint32_t key = gKctNextFaceKey++;
    if (gKctFaceCount < kKctMaxFaces) {
        char *dupPath = strdup(path);
        if (dupPath) {
            hb_set_t *uset = hb_set_create();
            if (uset)
                hb_face_collect_unicodes(face, uset);
            hb_font_t *pfont = hb_font_create(face);
            if (pfont) {
                hb_ot_font_set_funcs(pfont);
                hb_font_make_immutable(pfont);
            }
            gKctFaces[gKctFaceCount].path = dupPath;
            gKctFaces[gKctFaceCount].face = hb_face_reference(face);
            gKctFaces[gKctFaceCount].probeFont = pfont;
            gKctFaces[gKctFaceCount].unicodes = uset;
            gKctFaces[gKctFaceCount].faceKey = key;
            gKctFaces[gKctFaceCount].slot = slot;
            gKctFaceCount++;
        }
    }
    if (outKey) *outKey = key;
    return face;
}

static BOOL kct_has_font_ext(const char *name)
{
    if (!name) return NO;
    const char *dot = strrchr(name, '.');
    if (!dot) return NO;
    return strcasecmp(dot, ".ttf") == 0 ||
           strcasecmp(dot, ".otf") == 0 ||
           strcasecmp(dot, ".ttc") == 0;
}

static kct_font_slot_t kct_guess_slot_from_path(const char *path)
{
    if (!path) return KCT_SLOT_SANS;
    if (strcasestr(path, "mono") || strcasestr(path, "code") || strcasestr(path, "menlo"))
        return KCT_SLOT_MONO;
    if (strcasestr(path, "jp") || strcasestr(path, "japan"))
        return KCT_SLOT_CJK_JP;
    if (strcasestr(path, "sc") || strcasestr(path, "cjk"))
        return KCT_SLOT_CJK_SC;
    return KCT_SLOT_SANS;
}

static void kct_scan_dir_locked(const char *dirPath)
{
    if (!dirPath || !dirPath[0]) return;
    DIR *dp = opendir(dirPath);
    if (!dp) return;
    struct dirent *ent = NULL;
    char full[512];
    while ((ent = readdir(dp)) != NULL && gKctFaceCount < kKctMaxFaces) {
        if (ent->d_name[0] == '.') continue;
        if (!kct_has_font_ext(ent->d_name)) continue;
        int n = snprintf(full, sizeof(full), "%s/%s", dirPath, ent->d_name);
        if (n <= 0 || (size_t)n >= sizeof(full)) continue;
        if (access(full, R_OK) != 0) continue;
        uint32_t key = 0u;
        hb_face_t *f = kct_load_face_for_path_locked(full, kct_guess_slot_from_path(full), &key);
        if (f) hb_face_destroy(f);
    }
    closedir(dp);
}

static void kct_ensure_scanned_locked(void)
{
    if (gKctDirsScanned) return;
    gKctDirsScanned = YES;
    char pathBuf[512];
    for (int s = 0; s < KCT_SLOT_COUNT; s++) {
        if (kct_locate_slot_path_locked((kct_font_slot_t)s, pathBuf, sizeof(pathBuf))) {
            uint32_t key = 0u;
            hb_face_t *f = kct_load_face_for_path_locked(pathBuf, (kct_font_slot_t)s, &key);
            if (f) hb_face_destroy(f);
        }
    }
    for (size_t i = 0; i < gKctSearchDirCount; i++)
        kct_scan_dir_locked(gKctSearchDirs[i]);
    const char *envDir = getenv("KIDO_FONT_DIR");
    if (envDir && envDir[0])
        kct_scan_dir_locked(envDir);
    for (size_t i = 0; kDefaultFontDirs[i] != NULL; i++)
        kct_scan_dir_locked(kDefaultFontDirs[i]);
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

static void kct_compute_traits(hb_face_t *face,
                               hb_font_t *font,
                               kct_font_slot_t slot,
                               float reqWeight,
                               CTFontSymbolicTraits *outSym,
                               CGFloat *outWeightTrait,
                               CGFloat *outWidthTrait,
                               CGFloat *outSlantTrait)
{
    CTFontSymbolicTraits sym = 0u;
    float weight = reqWeight > 0.0f ? reqWeight : (float)kKctDefWeight;
    float width = 100.0f;
    float slant = 0.0f;

    if (font) {
        float wVal = hb_style_get_value(font, HB_STYLE_TAG_WEIGHT);
        if (isfinite(wVal) && wVal >= 1.0f && wVal <= 1000.0f)
            weight = wVal;
        float wdVal = hb_style_get_value(font, HB_STYLE_TAG_WIDTH);
        if (isfinite(wdVal) && wdVal > 0.0f)
            width = wdVal;
        float itVal = hb_style_get_value(font, HB_STYLE_TAG_ITALIC);
        float slVal = hb_style_get_value(font, HB_STYLE_TAG_SLANT_ANGLE);
        if ((isfinite(itVal) && itVal > 0.0f) || (isfinite(slVal) && fabs(slVal) > 0.01f)) {
            sym |= kCTFontTraitItalic;
            slant = isfinite(slVal) && fabs(slVal) > 0.01f ? (slVal / 90.0f) : 0.12f;
        }
    }

    if (face) {
        hb_blob_t *post = hb_face_reference_table(face, HB_TAG('p', 'o', 's', 't'));
        if (post) {
            unsigned int plen = 0u;
            const uint8_t *pb = (const uint8_t *)hb_blob_get_data(post, &plen);
            if (pb && plen >= 16u) {
                uint32_t italicAngle = kct_be32(pb + 4u);
                uint32_t isFixed = kct_be32(pb + 12u);
                if (italicAngle != 0u)
                    sym |= kCTFontTraitItalic;
                if (isFixed != 0u)
                    sym |= kCTFontTraitMonoSpace;
            }
            hb_blob_destroy(post);
        }
        hb_blob_t *os2 = hb_face_reference_table(face, HB_TAG('O', 'S', '/', '2'));
        if (os2) {
            unsigned int olen = 0u;
            const uint8_t *ob = (const uint8_t *)hb_blob_get_data(os2, &olen);
            if (ob && olen >= 64u) {
                uint16_t usWeight = kct_be16(ob + 4u);
                uint16_t fsSel = kct_be16(ob + 62u);
                if (reqWeight <= 0.0f && usWeight >= 100u && usWeight <= 1000u &&
                    fabs(weight - (float)kKctDefWeight) < 1.0f) {
                    weight = (float)usWeight;
                }
                if ((fsSel & (1u << 0)) != 0u)
                    sym |= kCTFontTraitItalic;
                if ((fsSel & (1u << 5)) != 0u)
                    sym |= kCTFontTraitBold;
            }
            hb_blob_destroy(os2);
        }
        if (hb_ot_color_has_layers(face) || hb_ot_color_has_paint(face) ||
            hb_ot_color_has_svg(face) || hb_ot_color_has_png(face)) {
            sym |= kCTFontTraitColorGlyphs;
        }
    }

    if (slot == KCT_SLOT_MONO)
        sym |= kCTFontTraitMonoSpace;
    if (weight >= 600.0f)
        sym |= kCTFontTraitBold;
    if (width < 90.0f)
        sym |= kCTFontTraitCondensed;
    else if (width > 110.0f)
        sym |= kCTFontTraitExpanded;

    CGFloat normW = 0.0;
    if (weight <= 400.0f)
        normW = ((CGFloat)weight - 400.0) / 375.0;
    else
        normW = ((CGFloat)weight - 400.0) / 750.0;
    if (normW < -1.0) normW = -1.0;
    if (normW > 1.0) normW = 1.0;

    if (outSym) *outSym = sym;
    if (outWeightTrait) *outWeightTrait = normW;
    if (outWidthTrait) *outWidthTrait = ((CGFloat)width - 100.0) / 100.0;
    if (outSlantTrait) *outSlantTrait = (CGFloat)slant;
}

static NSDictionary *kct_traits_dict(CTFontSymbolicTraits sym, CGFloat wt, CGFloat wd, CGFloat sl)
{
    return @{
        KCT_BRIDGE(NSString *, kCTFontSymbolicTrait): @((uint32_t)sym),
        KCT_BRIDGE(NSString *, kCTFontWeightTrait): @(wt),
        KCT_BRIDGE(NSString *, kCTFontWidthTrait): @(wd),
        KCT_BRIDGE(NSString *, kCTFontSlantTrait): @(sl),
    };
}

static NSArray *kct_build_variation_axes(hb_face_t *face)
{
    if (!face || !hb_ot_var_has_data(face))
        return nil;
    unsigned int total = hb_ot_var_get_axis_count(face);
    if (total == 0u)
        return nil;
    if (total > kKctMaxVarAxes)
        total = kKctMaxVarAxes;
    hb_ot_var_axis_info_t infos[kKctMaxVarAxes];
    unsigned int count = total;
    hb_ot_var_get_axis_infos(face, 0u, &count, infos);
    if (count == 0u)
        return nil;

    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:count];
    for (unsigned int i = 0u; i < count; i++) {
        char tagBuf[5];
        hb_tag_to_string(infos[i].tag, tagBuf);
        tagBuf[4] = '\0';
        NSString *fallback = [NSString stringWithUTF8String:tagBuf] ?: @"axis";
        NSString *axisName = kct_read_ot_name(face, infos[i].name_id, fallback);
        NSDictionary *dict = @{
            KCT_BRIDGE(NSString *, kCTFontVariationAxisIdentifierKey): @((uint32_t)infos[i].tag),
            KCT_BRIDGE(NSString *, kCTFontVariationAxisMinimumValueKey): @((double)infos[i].min_value),
            KCT_BRIDGE(NSString *, kCTFontVariationAxisMaximumValueKey): @((double)infos[i].max_value),
            KCT_BRIDGE(NSString *, kCTFontVariationAxisDefaultValueKey): @((double)infos[i].default_value),
            KCT_BRIDGE(NSString *, kCTFontVariationAxisNameKey): axisName,
        };
        [arr addObject:dict];
    }
    return arr;
}

static CFCharacterSetRef kct_create_charset_for_face(hb_face_t *face)
{
    if (!face) return NULL;
    hb_set_t *set = hb_set_create();
    if (!set) return NULL;
    hb_face_collect_unicodes(face, set);
    CFMutableCharacterSetRef mset = CFCharacterSetCreateMutable(kCFAllocatorDefault);
    if (!mset) {
        hb_set_destroy(set);
        return NULL;
    }
    hb_codepoint_t first = HB_SET_VALUE_INVALID;
    hb_codepoint_t last = HB_SET_VALUE_INVALID;
    while (hb_set_next_range(set, &first, &last)) {
        if (first > kKctMaxUnicode) break;
        if (last > kKctMaxUnicode) last = kKctMaxUnicode;
        if (last >= first) {
            CFRange r = CFRangeMake((CFIndex)first, (CFIndex)(last - first + 1u));
            CFCharacterSetAddCharactersInRange(mset, r);
        }
    }
    hb_set_destroy(set);
    CFCharacterSetRef imm = CFCharacterSetCreateCopy(kCFAllocatorDefault, mset);
    CFRelease(mset);
    return imm;
}

static KidoCTFontDescriptor *kct_descriptor_for_face(hb_face_t *face,
                                                     kct_font_slot_t slot,
                                                     NSString *filePath,
                                                     NSData *fontData)
{
    if (!face) return nil;
    NSString *defName = (slot == KCT_SLOT_MONO) ? @"JetBrainsMono"
                      : (slot == KCT_SLOT_CJK_SC) ? @"NotoSansSC-Regular"
                      : (slot == KCT_SLOT_CJK_JP) ? @"NotoSansJP-Regular"
                      : @"Inter";
    NSString *psName = kct_read_ot_name(face, HB_OT_NAME_ID_POSTSCRIPT_NAME, defName);
    NSString *famName = kct_read_ot_name(face, HB_OT_NAME_ID_FONT_FAMILY, defName);
    NSString *styleName = kct_read_ot_name(face, HB_OT_NAME_ID_FONT_SUBFAMILY, @"Regular");
    NSString *fullName = kct_read_ot_name(face, HB_OT_NAME_ID_FULL_NAME, psName);

    hb_font_t *tmpFont = hb_font_create(face);
    if (tmpFont) hb_ot_font_set_funcs(tmpFont);
    CTFontSymbolicTraits sym = 0u;
    CGFloat wt = 0.0, wd = 0.0, sl = 0.0;
    kct_compute_traits(face, tmpFont, slot, 0.0f, &sym, &wt, &wd, &sl);
    if (tmpFont) hb_font_destroy(tmpFont);

    NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
    if (psName) attrs[KCT_BRIDGE(NSString *, kCTFontNameAttribute)] = psName;
    if (famName) attrs[KCT_BRIDGE(NSString *, kCTFontFamilyNameAttribute)] = famName;
    if (styleName) attrs[KCT_BRIDGE(NSString *, kCTFontStyleNameAttribute)] = styleName;
    if (fullName) attrs[KCT_BRIDGE(NSString *, kCTFontDisplayNameAttribute)] = fullName;
    attrs[KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)] = kct_traits_dict(sym, wt, wd, sl);

    KidoCTFontDescriptor *desc = [[KidoCTFontDescriptor alloc] init];
    desc.attributes = attrs;
    desc.filePath = filePath;
    desc.fontData = fontData;
    return KCT_AUTORELEASE(desc);
}

/* --- KidoCTFontDescriptor --- */

@implementation KidoCTFontDescriptor

- (CFTypeID)_cfTypeID { return kKctTypeFontDesc; }
- (CTFontDescriptorRef)kidoCTFontDescriptorRef { return KCT_BRIDGE(CTFontDescriptorRef, self); }

- (void)dealloc
{
    KCT_RELEASE(_attributes);
    KCT_RELEASE(_fontData);
    KCT_RELEASE(_filePath);
    KCT_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    KidoCTFontDescriptor *cp = [[KidoCTFontDescriptor allocWithZone:zone] init];
    cp.attributes = _attributes;
    cp.fontData = _fontData;
    cp.filePath = _filePath;
    cp.faceIndex = _faceIndex;
    return cp;
}

- (NSDictionary *)fontAttributes
{
    return _attributes ? KCT_AUTORELEASE([_attributes copy]) : [NSDictionary dictionary];
}

- (NSString *)postscriptName
{
    NSString *n = kct_str_attr(_attributes, kCTFontNameAttribute);
    if (!n) n = kct_str_attr(_attributes, kCTFontFamilyNameAttribute);
    return n ?: @"Inter";
}

- (CGFloat)pointSize
{
    id v = _attributes ? _attributes[KCT_BRIDGE(NSString *, kCTFontSizeAttribute)] : nil;
    if ([v isKindOfClass:[NSNumber class]]) {
        CGFloat sz = (CGFloat)[(NSNumber *)v doubleValue];
        if (isfinite(sz) && sz > 0.0)
            return sz > 65536.0 ? 65536.0 : sz;
    }
    return 0.0;
}

- (CGAffineTransform)matrix { return CGAffineTransformIdentity; }

- (uint32_t)symbolicTraits
{
    id tr = _attributes ? _attributes[KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)] : nil;
    if ([tr isKindOfClass:[NSDictionary class]]) {
        id sym = ((NSDictionary *)tr)[KCT_BRIDGE(NSString *, kCTFontSymbolicTrait)];
        if ([sym isKindOfClass:[NSNumber class]])
            return [(NSNumber *)sym unsignedIntValue];
    }
    return 0u;
}

- (id)objectForKey:(NSString *)anAttribute
{
    return (anAttribute && _attributes) ? _attributes[anAttribute] : nil;
}

- (id)fontDescriptorByAddingAttributes:(NSDictionary *)attributes
{
    CTFontDescriptorRef cp = CTFontDescriptorCreateCopyWithAttributes(
        KCT_BRIDGE(CTFontDescriptorRef, self),
        KCT_BRIDGE(CFDictionaryRef, attributes));
    if (!cp) return KCT_AUTORELEASE([self copy]);
    KidoCTFontDescriptor *obj = KCT_BRIDGE_TRANSFER(KidoCTFontDescriptor *, cp);
    return KCT_AUTORELEASE(obj);
}

- (id)fontDescriptorWithSymbolicTraits:(uint32_t)symbolicTraits
{
    NSDictionary *oldTraits = (_attributes && [_attributes[KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)] isKindOfClass:[NSDictionary class]])
        ? _attributes[KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)] : nil;
    NSMutableDictionary *traits = oldTraits ? [oldTraits mutableCopy] : [[NSMutableDictionary alloc] init];
    traits[KCT_BRIDGE(NSString *, kCTFontSymbolicTrait)] = @(symbolicTraits);
    NSMutableDictionary *add = [NSMutableDictionary dictionaryWithObject:traits
                                                                  forKey:KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)];
    if ((symbolicTraits & kCTFontTraitMonoSpace) != 0u)
        add[KCT_BRIDGE(NSString *, kCTFontFamilyNameAttribute)] = @"JetBrains Mono";
    KCT_RELEASE(traits);
    return [self fontDescriptorByAddingAttributes:add];
}

- (id)fontDescriptorWithSize:(CGFloat)newPointSize
{
    CGFloat sz = kct_clamp_size(newPointSize, 0.0);
    if (sz <= 0.0) return KCT_AUTORELEASE([self copy]);
    return [self fontDescriptorByAddingAttributes:@{ KCT_BRIDGE(NSString *, kCTFontSizeAttribute): @(sz) }];
}

- (id)fontDescriptorWithFace:(NSString *)newFace
{
    if (![newFace isKindOfClass:[NSString class]]) return KCT_AUTORELEASE([self copy]);
    return [self fontDescriptorByAddingAttributes:@{ KCT_BRIDGE(NSString *, kCTFontStyleNameAttribute): newFace }];
}

- (id)fontDescriptorWithFamily:(NSString *)newFamily
{
    if (![newFamily isKindOfClass:[NSString class]]) return KCT_AUTORELEASE([self copy]);
    return [self fontDescriptorByAddingAttributes:@{ KCT_BRIDGE(NSString *, kCTFontFamilyNameAttribute): newFamily }];
}

@end

CFTypeID CTFontDescriptorGetTypeID(void) { return kKctTypeFontDesc; }

CTFontDescriptorRef CTFontDescriptorCreateWithNameAndSize(CFStringRef name, CGFloat size)
{
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    id nsName = name ? KCT_BRIDGE(id, name) : nil;
    if ([nsName isKindOfClass:[NSString class]])
        d[KCT_BRIDGE(NSString *, kCTFontNameAttribute)] = nsName;
    if (isfinite(size) && size > 0.0)
        d[KCT_BRIDGE(NSString *, kCTFontSizeAttribute)] = @(kct_clamp_size(size, 13.0));
    KidoCTFontDescriptor *desc = [[KidoCTFontDescriptor alloc] init];
    desc.attributes = d;
    return (CTFontDescriptorRef)KCT_BRIDGE_RETAIN(desc);
}

CTFontDescriptorRef CTFontDescriptorCreateWithAttributes(CFDictionaryRef attributes)
{
    KidoCTFontDescriptor *desc = [[KidoCTFontDescriptor alloc] init];
    id attrObj = attributes ? KCT_BRIDGE(id, attributes) : nil;
    desc.attributes = [attrObj isKindOfClass:[NSDictionary class]] ? (NSDictionary *)attrObj : [NSDictionary dictionary];
    return (CTFontDescriptorRef)KCT_BRIDGE_RETAIN(desc);
}

CTFontDescriptorRef CTFontDescriptorCreateCopyWithAttributes(CTFontDescriptorRef original,
                                                             CFDictionaryRef attributes)
{
    KidoCTFontDescriptor *src = KidoCTUnwrapDescriptor(original);
    NSMutableDictionary *merged = src && src.attributes
        ? [src.attributes mutableCopy]
        : [[NSMutableDictionary alloc] init];
    id addObj = attributes ? KCT_BRIDGE(id, attributes) : nil;
    NSDictionary *add = [addObj isKindOfClass:[NSDictionary class]] ? (NSDictionary *)addObj : nil;
    BOOL familyChanged = NO;
    if (add) {
        NSString *oldFam = kct_str_attr(merged, kCTFontFamilyNameAttribute);
        NSString *newFam = kct_str_attr(add, kCTFontFamilyNameAttribute);
        NSString *oldName = kct_str_attr(merged, kCTFontNameAttribute);
        NSString *newName = kct_str_attr(add, kCTFontNameAttribute);
        BOOL newFamSet = (newFam.length > 0u && (!oldFam || [newFam caseInsensitiveCompare:oldFam] != NSOrderedSame));
        BOOL newNameSet = (newName.length > 0u && (!oldName || [newName caseInsensitiveCompare:oldName] != NSOrderedSame));
        BOOL monoAdded = NO;
        id addTrObj = add[KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)];
        if ([addTrObj isKindOfClass:[NSDictionary class]]) {
            id addSym = ((NSDictionary *)addTrObj)[KCT_BRIDGE(NSString *, kCTFontSymbolicTrait)];
            if ([addSym isKindOfClass:[NSNumber class]] &&
                ([(NSNumber *)addSym unsignedIntValue] & kCTFontTraitMonoSpace) != 0u) {
                id oldTrObj = merged[KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)];
                uint32_t oldSymV = 0u;
                if ([oldTrObj isKindOfClass:[NSDictionary class]]) {
                    id oldSym = ((NSDictionary *)oldTrObj)[KCT_BRIDGE(NSString *, kCTFontSymbolicTrait)];
                    if ([oldSym isKindOfClass:[NSNumber class]])
                        oldSymV = [(NSNumber *)oldSym unsignedIntValue];
                }
                if ((oldSymV & kCTFontTraitMonoSpace) == 0u)
                    monoAdded = YES;
            }
        }
        familyChanged = newFamSet || newNameSet || monoAdded;
        [merged addEntriesFromDictionary:add];
        if ((newFamSet || monoAdded) && !newName) {
            [merged removeObjectForKey:KCT_BRIDGE(NSString *, kCTFontNameAttribute)];
            [merged removeObjectForKey:KCT_BRIDGE(NSString *, kCTFontDisplayNameAttribute)];
            if (monoAdded && !newFam)
                [merged removeObjectForKey:KCT_BRIDGE(NSString *, kCTFontFamilyNameAttribute)];
        }
    }
    KidoCTFontDescriptor *desc = [[KidoCTFontDescriptor alloc] init];
    desc.attributes = merged;
    if (src && !familyChanged) {
        desc.fontData = src.fontData;
        desc.filePath = src.filePath;
        desc.faceIndex = src.faceIndex;
    }
    KCT_RELEASE(merged);
    return (CTFontDescriptorRef)KCT_BRIDGE_RETAIN(desc);
}

CTFontDescriptorRef CTFontDescriptorCreateCopyWithVariation(CTFontDescriptorRef original,
                                                            CFNumberRef variationIdentifier,
                                                            CGFloat variationValue)
{
    KidoCTFontDescriptor *src = KidoCTUnwrapDescriptor(original);
    if (!src) return NULL;
    NSMutableDictionary *merged = src.attributes
        ? [src.attributes mutableCopy]
        : [[NSMutableDictionary alloc] init];
    NSString *varKey = KCT_BRIDGE(NSString *, kCTFontVariationAttribute);
    NSDictionary *existingVars = merged[varKey];
    NSMutableDictionary *vars = [existingVars isKindOfClass:[NSDictionary class]]
        ? [existingVars mutableCopy]
        : [[NSMutableDictionary alloc] init];
    if (variationIdentifier && isfinite(variationValue)) {
        id axisObj = KCT_BRIDGE(id, variationIdentifier);
        if ([axisObj isKindOfClass:[NSNumber class]])
            vars[(NSNumber *)axisObj] = @(variationValue);
    }
    merged[varKey] = vars;
    KidoCTFontDescriptor *desc = [[KidoCTFontDescriptor alloc] init];
    desc.attributes = merged;
    desc.fontData = src.fontData;
    desc.filePath = src.filePath;
    desc.faceIndex = src.faceIndex;
    KCT_RELEASE(vars);
    KCT_RELEASE(merged);
    return (CTFontDescriptorRef)KCT_BRIDGE_RETAIN(desc);
}

CFTypeRef CTFontDescriptorCopyAttribute(CTFontDescriptorRef descriptor, CFStringRef attribute)
{
    KidoCTFontDescriptor *desc = KidoCTUnwrapDescriptor(descriptor);
    if (!desc || !attribute) return NULL;
    NSString *key = KCT_BRIDGE(NSString *, attribute);
    id val = desc.attributes[key];
    if (val)
        return kct_cf_retain_objc(val);

    /* Synthesize face-derived attributes (variation axes, charset, traits) on demand. */
    if ([key isEqualToString:KCT_BRIDGE(NSString *, kCTFontVariationAxesAttribute)] ||
        [key isEqualToString:KCT_BRIDGE(NSString *, kCTFontCharacterSetAttribute)] ||
        [key isEqualToString:KCT_BRIDGE(NSString *, kCTFontFamilyNameAttribute)] ||
        [key isEqualToString:KCT_BRIDGE(NSString *, kCTFontStyleNameAttribute)] ||
        [key isEqualToString:KCT_BRIDGE(NSString *, kCTFontNameAttribute)] ||
        [key isEqualToString:KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)]) {
        CTFontRef tmp = CTFontCreateWithFontDescriptor(descriptor, 0.0, NULL);
        if (tmp) {
            CFTypeRef res = CTFontCopyAttribute(tmp, attribute);
            CFRelease(tmp);
            return res;
        }
    }
    return NULL;
}

/* --- CTFontManager --- */

CTFontDescriptorRef CTFontManagerCreateFontDescriptorFromData(CFDataRef data)
{
    if (!data) return NULL;
    CFIndex len = CFDataGetLength(data);
    const UInt8 *bytes = CFDataGetBytePtr(data);
    if (!bytes || len <= 0 || (size_t)len > kKctMaxFontBytes)
        return NULL;

    hb_blob_t *blob = hb_blob_create((const char *)bytes, (unsigned int)len,
                                     HB_MEMORY_MODE_READONLY, NULL, NULL);
    if (!blob) return NULL;
    unsigned int nfaces = hb_face_count(blob);
    if (nfaces == 0u) {
        hb_blob_destroy(blob);
        return NULL;
    }
    hb_face_t *face = hb_face_create(blob, 0u);
    hb_blob_destroy(blob);
    if (!face || face == hb_face_get_empty() ||
        hb_face_get_glyph_count(face) == 0u || hb_face_get_upem(face) == 0u) {
        if (face) hb_face_destroy(face);
        return NULL;
    }

    NSData *nsData = [NSData dataWithBytes:bytes length:(NSUInteger)len];
    KidoCTFontDescriptor *desc = kct_descriptor_for_face(face, KCT_SLOT_SANS, nil, nsData);
    hb_face_destroy(face);
    if (!desc) return NULL;
    return (CTFontDescriptorRef)kct_cf_retain_objc(desc);
}

/* --- CTFontCollection --- */

@implementation KidoCTFontCollection
- (CFTypeID)_cfTypeID { return kKctTypeFontColl; }
- (void)dealloc
{
    KCT_RELEASE(_queryDescriptors);
    KCT_RELEASE(_options);
    KCT_SUPER_DEALLOC();
}
@end

CFTypeID CTFontCollectionGetTypeID(void) { return kKctTypeFontColl; }

CTFontCollectionRef CTFontCollectionCreateWithFontDescriptors(CFArrayRef queryDescriptors,
                                                              CFDictionaryRef options)
{
    KidoCTFontCollection *coll = [[KidoCTFontCollection alloc] init];
    if (queryDescriptors)
        coll.queryDescriptors = KCT_BRIDGE(NSArray *, queryDescriptors);
    if (options)
        coll.options = KCT_BRIDGE(NSDictionary *, options);
    return (CTFontCollectionRef)KCT_BRIDGE_RETAIN(coll);
}

static void kct_classify_name(NSString *name, kct_font_slot_t *outSlot, float *outWeight);

static BOOL kct_name_matches_desc(NSString *query, NSDictionary *candAttrs)
{
    if (![query isKindOfClass:[NSString class]] || query.length == 0u) return YES;
    NSString *fam = kct_str_attr(candAttrs, kCTFontFamilyNameAttribute);
    NSString *ps = kct_str_attr(candAttrs, kCTFontNameAttribute);
    NSString *disp = kct_str_attr(candAttrs, kCTFontDisplayNameAttribute);
    if ((fam && [fam caseInsensitiveCompare:query] == NSOrderedSame) ||
        (ps && [ps caseInsensitiveCompare:query] == NSOrderedSame) ||
        (disp && [disp caseInsensitiveCompare:query] == NSOrderedSame)) {
        return YES;
    }
    if ((fam && [fam rangeOfString:query options:NSCaseInsensitiveSearch].location != NSNotFound) ||
        (ps && [ps rangeOfString:query options:NSCaseInsensitiveSearch].location != NSNotFound)) {
        return YES;
    }
    /* Map common macOS system alias names onto installed SIL OFL slots. */
    NSString *low = [query lowercaseString];
    if ([low isEqualToString:@"menlo"] || [low isEqualToString:@"monaco"] ||
        [low isEqualToString:@"sf mono"] || [low isEqualToString:@"courier"] ||
        [low isEqualToString:@"courier new"] || [low isEqualToString:@"monospace"]) {
        id trObj = candAttrs[KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)];
        if ([trObj isKindOfClass:[NSDictionary class]]) {
            id symN = ((NSDictionary *)trObj)[KCT_BRIDGE(NSString *, kCTFontSymbolicTrait)];
            return [symN isKindOfClass:[NSNumber class]] &&
                   (([(NSNumber *)symN unsignedIntValue] & kCTFontTraitMonoSpace) != 0u);
        }
        return NO;
    }
    if ([low isEqualToString:@"helvetica"] || [low isEqualToString:@"helvetica neue"] ||
        [low isEqualToString:@"sf pro"] || [low isEqualToString:@".applesystemuifont"] ||
        [low isEqualToString:@"system"]) {
        return fam && [fam rangeOfString:@"Inter" options:NSCaseInsensitiveSearch].location != NSNotFound;
    }
    return NO;
}

static BOOL kct_descriptor_matches_query(KidoCTFontDescriptor *cand, KidoCTFontDescriptor *query)
{
    if (!query || !query.attributes || query.attributes.count == 0u)
        return YES;
    NSDictionary *qa = query.attributes;
    NSDictionary *ca = cand.attributes;
    NSString *qName = kct_str_attr(qa, kCTFontNameAttribute);
    NSString *qFam = kct_str_attr(qa, kCTFontFamilyNameAttribute);
    if (qName && !kct_name_matches_desc(qName, ca))
        return NO;
    if (qFam && !kct_name_matches_desc(qFam, ca))
        return NO;

    id qTraitsObj = qa[KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)];
    if ([qTraitsObj isKindOfClass:[NSDictionary class]]) {
        id qSym = ((NSDictionary *)qTraitsObj)[KCT_BRIDGE(NSString *, kCTFontSymbolicTrait)];
        if ([qSym isKindOfClass:[NSNumber class]]) {
            uint32_t want = [(NSNumber *)qSym unsignedIntValue];
            id cTraitsObj = ca[KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)];
            uint32_t have = 0u;
            if ([cTraitsObj isKindOfClass:[NSDictionary class]]) {
                id cSym = ((NSDictionary *)cTraitsObj)[KCT_BRIDGE(NSString *, kCTFontSymbolicTrait)];
                if ([cSym isKindOfClass:[NSNumber class]])
                    have = [(NSNumber *)cSym unsignedIntValue];
            }
            if ((want & kCTFontTraitMonoSpace) && !(have & kCTFontTraitMonoSpace))
                return NO;
        }
    }
    return YES;
}

CFArrayRef CTFontCollectionCreateMatchingFontDescriptors(CTFontCollectionRef collection)
{
    KidoCTFontCollection *coll = KCT_BRIDGE(KidoCTFontCollection *, collection);
    if (!coll) return NULL;

    /* Snapshot available loaded faces under lock. */
    hb_face_t *faces[kKctMaxFaces];
    kct_font_slot_t slots[kKctMaxFaces];
    char *paths[kKctMaxFaces];
    size_t count = 0u;

    pthread_mutex_lock(&gKctFontLock);
    kct_ensure_scanned_locked();
    count = gKctFaceCount;
    for (size_t i = 0; i < count; i++) {
        faces[i] = hb_face_reference(gKctFaces[i].face);
        slots[i] = gKctFaces[i].slot;
        paths[i] = gKctFaces[i].path ? strdup(gKctFaces[i].path) : NULL;
    }
    pthread_mutex_unlock(&gKctFontLock);

    NSMutableArray *allDescs = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; i++) {
        NSString *nsPath = paths[i] ? [NSString stringWithUTF8String:paths[i]] : nil;
        KidoCTFontDescriptor *d = kct_descriptor_for_face(faces[i], slots[i], nsPath, nil);
        if (d) [allDescs addObject:d];
        hb_face_destroy(faces[i]);
        free(paths[i]);
    }

    NSArray *queries = coll.queryDescriptors;
    if (!queries || queries.count == 0u) {
        NSArray *outArr = [allDescs copy];
        CFArrayRef ret = (CFArrayRef)kct_cf_retain_objc(outArr);
        KCT_RELEASE(outArr);
        return ret;
    }

    NSMutableArray *matched = [NSMutableArray array];
    for (id qObj in queries) {
        KidoCTFontDescriptor *q = KidoCTUnwrapDescriptor(KCT_BRIDGE(CTFontDescriptorRef, qObj));
        if (!q) continue;
        if (q.fontData.length > 0u) {
            [matched addObject:q];
            continue;
        }
        for (KidoCTFontDescriptor *cand in allDescs) {
            if (kct_descriptor_matches_query(cand, q) && ![matched containsObject:cand])
                [matched addObject:cand];
        }
    }
    if (matched.count == 0u)
        return NULL;
    NSArray *outArr = [matched copy];
    CFArrayRef ret = (CFArrayRef)kct_cf_retain_objc(outArr);
    KCT_RELEASE(outArr);
    return ret;
}

/* --- KidoCTFont --- */

@implementation KidoCTFont

- (CFTypeID)_cfTypeID { return kKctTypeFont; }

- (instancetype)initWithFace:(hb_face_t *)face
                     faceKey:(uint32_t)faceKey
                        slot:(kct_font_slot_t)slot
                    filePath:(NSString *)filePath
                    fontData:(NSData *)fontData
                        size:(CGFloat)size
                      weight:(float)weight
                  variations:(NSDictionary *)variations
             featureSettings:(NSArray *)featureSettings
             extraAttributes:(NSDictionary *)extraAttributes
                      matrix:(const CGAffineTransform *)matrix
{
    self = [super init];
    if (self) {
        _size = kct_clamp_size(size, 13.0);
        _matrix = matrix ? *matrix : CGAffineTransformIdentity;
        _slot = slot;
        _faceKey = faceKey;
        float clampedW = kct_clamp_weight(weight, (float)kKctDefWeight);
        _weightBucket = (uint32_t)llround(clampedW);
        _filePath = [filePath copy];
        _fontData = [fontData copy];
        _variations = [variations copy];
        _featureSettings = [featureSettings copy];
        _extraAttributes = [extraAttributes copy];

        if (face) {
            _hbFace = hb_face_reference(face);
            _hbFont = hb_font_create(_hbFace);
            hb_ot_font_set_funcs(_hbFont);
            _upem = hb_face_get_upem(_hbFace);
            if (_upem == 0u) _upem = 1000u;
            hb_font_set_scale(_hbFont, (int)_upem, (int)_upem);

            hb_variation_t vars[kKctMaxVarAxes];
            unsigned int nvars = 0u;
            BOOL hasExplicitWeight = NO;
            BOOL hasExplicitOpsz = NO;
            if (_variations.count > 0u) {
                for (id k in _variations) {
                    if (nvars >= kKctMaxVarAxes) break;
                    if (![k isKindOfClass:[NSNumber class]]) continue;
                    id v = _variations[k];
                    if (![v isKindOfClass:[NSNumber class]]) continue;
                    hb_tag_t tag = (hb_tag_t)[(NSNumber *)k unsignedIntValue];
                    float val = [(NSNumber *)v floatValue];
                    if (!isfinite(val)) continue;
                    if (tag == HB_TAG('w', 'g', 'h', 't')) {
                        val = kct_clamp_weight(val, (float)kKctDefWeight);
                        hasExplicitWeight = YES;
                        _weightBucket = (uint32_t)llround(val);
                    } else if (tag == HB_TAG('o', 'p', 's', 'z')) {
                        hasExplicitOpsz = YES;
                    }
                    vars[nvars].tag = tag;
                    vars[nvars].value = val;
                    nvars++;
                }
            }
            if (hb_ot_var_has_data(_hbFace)) {
                hb_ot_var_axis_info_t wghtInfo;
                if (!hasExplicitWeight && nvars < kKctMaxVarAxes &&
                    hb_ot_var_find_axis_info(_hbFace, HB_TAG('w', 'g', 'h', 't'), &wghtInfo)) {
                    float wVal = clampedW;
                    if (wVal < wghtInfo.min_value) wVal = wghtInfo.min_value;
                    if (wVal > wghtInfo.max_value) wVal = wghtInfo.max_value;
                    vars[nvars].tag = HB_TAG('w', 'g', 'h', 't');
                    vars[nvars].value = wVal;
                    nvars++;
                }
                hb_ot_var_axis_info_t opszInfo;
                if (!hasExplicitOpsz && nvars < kKctMaxVarAxes &&
                    hb_ot_var_find_axis_info(_hbFace, HB_TAG('o', 'p', 's', 'z'), &opszInfo)) {
                    float oVal = (float)_size;
                    if (oVal < opszInfo.min_value) oVal = opszInfo.min_value;
                    if (oVal > opszInfo.max_value) oVal = opszInfo.max_value;
                    vars[nvars].tag = HB_TAG('o', 'p', 's', 'z');
                    vars[nvars].value = oVal;
                    nvars++;
                }
            } else if (!hasExplicitWeight && isfinite(weight) && weight > 0.0f &&
                       fabs(clampedW - (float)kKctDefWeight) > 1.0f && nvars < kKctMaxVarAxes) {
                vars[nvars].tag = HB_TAG('w', 'g', 'h', 't');
                vars[nvars].value = clampedW;
                nvars++;
            }
            if (nvars > 0u)
                hb_font_set_variations(_hbFont, vars, nvars);
            hb_font_make_immutable(_hbFont);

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

            hb_position_t mpos = 0;
            if (hb_ot_metrics_get_position(_hbFont, HB_OT_METRICS_TAG_CAP_HEIGHT, &mpos) && mpos > 0)
                _capHeight = (CGFloat)mpos * ptScale;
            else
                _capHeight = _ascent * 0.72;

            mpos = 0;
            if (hb_ot_metrics_get_position(_hbFont, HB_OT_METRICS_TAG_X_HEIGHT, &mpos) && mpos > 0)
                _xHeight = (CGFloat)mpos * ptScale;
            else
                _xHeight = _ascent * 0.52;

            _bbox = CGRectMake(0.0, -_descent, _size, _ascent + _descent);
            hb_blob_t *head = hb_face_reference_table(_hbFace, HB_TAG('h', 'e', 'a', 'd'));
            if (head) {
                unsigned int hlen = 0u;
                const uint8_t *hb = (const uint8_t *)hb_blob_get_data(head, &hlen);
                if (hb && hlen >= 44u) {
                    int16_t xMin = kct_be16s(hb + 36u);
                    int16_t yMin = kct_be16s(hb + 38u);
                    int16_t xMax = kct_be16s(hb + 40u);
                    int16_t yMax = kct_be16s(hb + 42u);
                    if (xMax > xMin && yMax > yMin) {
                        _bbox = CGRectMake((CGFloat)xMin * ptScale,
                                           (CGFloat)yMin * ptScale,
                                           (CGFloat)(xMax - xMin) * ptScale,
                                           (CGFloat)(yMax - yMin) * ptScale);
                    }
                }
                hb_blob_destroy(head);
            }

            kct_compute_traits(_hbFace, _hbFont, slot, weight,
                               &_symbolicTraits, &_weightTrait, &_widthTrait, &_slantTrait);

            NSString *defName = (slot == KCT_SLOT_MONO) ? @"JetBrainsMono"
                              : (slot == KCT_SLOT_CJK_SC) ? @"NotoSansSC-Regular"
                              : (slot == KCT_SLOT_CJK_JP) ? @"NotoSansJP-Regular"
                              : @"Inter";
            _psName = KCT_RETAIN(kct_read_ot_name(_hbFace, HB_OT_NAME_ID_POSTSCRIPT_NAME, defName));
            _familyName = KCT_RETAIN(kct_read_ot_name(_hbFace, HB_OT_NAME_ID_FONT_FAMILY, defName));
            _styleName = KCT_RETAIN(kct_read_ot_name(_hbFace, HB_OT_NAME_ID_FONT_SUBFAMILY, @"Regular"));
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
            _styleName = @"Regular";
            _fullName = @"KidoFallback";
            if (slot == KCT_SLOT_MONO)
                _symbolicTraits |= kCTFontTraitMonoSpace;
            if (weight >= 600.0f)
                _symbolicTraits |= kCTFontTraitBold;
        }
    }
    return self;
}

- (void)dealloc
{
    if (_cachedCharset) CFRelease(_cachedCharset);
    if (_cgFont) CGFontRelease(_cgFont);
    if (_hbFont) hb_font_destroy(_hbFont);
    if (_hbFace) hb_face_destroy(_hbFace);
    KCT_RELEASE(_psName);
    KCT_RELEASE(_familyName);
    KCT_RELEASE(_styleName);
    KCT_RELEASE(_fullName);
    KCT_RELEASE(_filePath);
    KCT_RELEASE(_fontData);
    KCT_RELEASE(_variations);
    KCT_RELEASE(_featureSettings);
    KCT_RELEASE(_extraAttributes);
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
- (CTFontRef)kidoCTFontRef { return KCT_BRIDGE(CTFontRef, self); }

- (id)copyWithZone:(NSZone *)zone
{
    (void)zone;
    return KCT_RETAIN(self);
}

/* Convenience selectors so NSFont/UIFont/CTFont toll-free calls work cleanly. */
- (NSString *)fontName { return _psName; }
- (NSString *)familyName { return _familyName; }
- (CGFloat)pointSize { return _size; }
- (CGFloat)ascender { return _ascent; }
- (CGFloat)descender { return -_descent; }
- (CGFloat)leading { return _leading; }
- (CGFloat)lineHeight { return _ascent + _descent + _leading; }
- (CGFloat)capHeight { return _capHeight; }
- (CGFloat)xHeight { return _xHeight; }

- (id)fontDescriptor
{
    CTFontDescriptorRef d = CTFontCopyFontDescriptor(KCT_BRIDGE(CTFontRef, self));
    if (!d) return nil;
    KidoCTFontDescriptor *obj = KCT_BRIDGE_TRANSFER(KidoCTFontDescriptor *, d);
    return KCT_AUTORELEASE(obj);
}

- (id)fontWithSize:(CGFloat)fontSize
{
    CGFloat sz = kct_clamp_size(fontSize, _size);
    CTFontRef cp = CTFontCreateCopyWithAttributes(KCT_BRIDGE(CTFontRef, self), sz, NULL, NULL);
    if (!cp) return self;
    KidoCTFont *obj = KCT_BRIDGE_TRANSFER(KidoCTFont *, cp);
    return KCT_AUTORELEASE(obj);
}

@end

static void kct_classify_name(NSString *name, kct_font_slot_t *outSlot, float *outWeight)
{
    kct_font_slot_t slot = KCT_SLOT_SANS;
    float weight = (float)kKctDefWeight;
    if ([name isKindOfClass:[NSString class]] && name.length > 0u) {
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
    CGFloat normSize = kct_clamp_size(size, 13.0);
    float normWeight = kct_clamp_weight(weight, (float)kKctDefWeight);
    uint32_t wBucket = (uint32_t)llround(normWeight);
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
                                               fontData:nil
                                                   size:normSize
                                                 weight:(float)wBucket
                                             variations:nil
                                        featureSettings:nil
                                        extraAttributes:nil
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

    /* Check any additional discovered/registered faces in gKctFaces. */
    hb_face_t *matchedFace = NULL;
    uint32_t matchedKey = 0u;
    kct_font_slot_t matchedSlot = KCT_SLOT_SANS;
    char matchedPath[512];
    matchedPath[0] = '\0';

    pthread_mutex_lock(&gKctFontLock);
    for (size_t i = 0; i < gKctFaceCount; i++) {
        BOOL ok = NO;
        if (gKctFaces[i].unicodes) {
            ok = hb_set_has(gKctFaces[i].unicodes, cp) ? YES : NO;
        } else if (gKctFaces[i].probeFont) {
            hb_codepoint_t gid = 0u;
            ok = hb_font_get_nominal_glyph(gKctFaces[i].probeFont, cp, &gid) && gid != 0u;
        }
        if (ok) {
            matchedFace = hb_face_reference(gKctFaces[i].face);
            matchedKey = gKctFaces[i].faceKey;
            matchedSlot = gKctFaces[i].slot;
            if (gKctFaces[i].path && strlen(gKctFaces[i].path) < sizeof(matchedPath)) {
                strncpy(matchedPath, gKctFaces[i].path, sizeof(matchedPath) - 1u);
                matchedPath[sizeof(matchedPath) - 1u] = '\0';
            }
            break;
        }
    }
    pthread_mutex_unlock(&gKctFontLock);

    if (matchedFace) {
        NSString *nsPath = matchedPath[0] ? [NSString stringWithUTF8String:matchedPath] : nil;
        KidoCTFont *f = [[KidoCTFont alloc] initWithFace:matchedFace
                                                 faceKey:matchedKey
                                                    slot:matchedSlot
                                                filePath:nsPath
                                                fontData:nil
                                                    size:sz
                                                  weight:w
                                              variations:nil
                                         featureSettings:nil
                                         extraAttributes:nil
                                                  matrix:NULL];
        hb_face_destroy(matchedFace);
        return f;
    }

    return baseFont ? KCT_RETAIN(baseFont) : KidoCTFontCreateForSlot(KCT_SLOT_SANS, sz, w);
}

KidoCTFont *KidoCTFontForCGFont(CGFontRef cgFont, CGFloat size)
{
    CGFloat normSize = kct_clamp_size(size, 13.0);
    if (!cgFont)
        return KidoCTFontCreateForSlot(KCT_SLOT_SANS, normSize, (float)kKctDefWeight);
    CFDataRef raw = KidoCGFontCopyRawData(cgFont);
    if (raw) {
        const char *bytes = (const char *)CFDataGetBytePtr(raw);
        CFIndex rawLen = CFDataGetLength(raw);
        if (bytes && rawLen > 0 && (size_t)rawLen <= kKctMaxFontBytes) {
            NSData *nsData = [NSData dataWithBytes:bytes length:(NSUInteger)rawLen];
            hb_blob_t *blob = hb_blob_create(bytes, (unsigned int)rawLen,
                                             HB_MEMORY_MODE_DUPLICATE, NULL, NULL);
            CFRelease(raw);
            raw = NULL;
            if (blob) {
                hb_face_t *face = hb_face_create(blob, 0u);
                hb_blob_destroy(blob);
                if (face && face != hb_face_get_empty() &&
                    hb_face_get_glyph_count(face) > 0u && hb_face_get_upem(face) > 0u) {
                    pthread_mutex_lock(&gKctFontLock);
                    uint32_t key = gKctNextFaceKey++;
                    pthread_mutex_unlock(&gKctFontLock);
                    KidoCTFont *f = [[KidoCTFont alloc] initWithFace:face
                                                             faceKey:key
                                                                slot:KCT_SLOT_SANS
                                                            filePath:nil
                                                            fontData:nsData
                                                                size:normSize
                                                              weight:(float)kKctDefWeight
                                                          variations:nil
                                                     featureSettings:nil
                                                     extraAttributes:nil
                                                              matrix:NULL];
                    hb_face_destroy(face);
                    return f;
                }
                if (face) hb_face_destroy(face);
            }
        }
        if (raw) CFRelease(raw);
    }
    CFStringRef ps = CGFontCopyPostScriptName(cgFont);
    NSString *ns = ps ? KCT_BRIDGE(NSString *, ps) : @"Inter";
    kct_font_slot_t slot = KCT_SLOT_SANS;
    float weight = (float)kKctDefWeight;
    kct_classify_name(ns, &slot, &weight);
    if (ps) CFRelease(ps);
    return KidoCTFontCreateForSlot(slot, normSize, weight);
}

/* --- Public CoreText CTFont C ABI --- */

CFTypeID CTFontGetTypeID(void) { return kKctTypeFont; }

static hb_face_t *kct_find_named_face_locked(NSString *name,
                                             char *outPath,
                                             size_t outPathCap,
                                             kct_font_slot_t *outSlot,
                                             uint32_t *outKey)
{
    if (![name isKindOfClass:[NSString class]] || name.length == 0u) return NULL;
    const char *u = name.UTF8String;
    if (u && u[0] == '/' && strlen(u) < outPathCap && access(u, R_OK) == 0) {
        strncpy(outPath, u, outPathCap - 1u);
        outPath[outPathCap - 1u] = '\0';
        kct_font_slot_t s = kct_guess_slot_from_path(outPath);
        if (outSlot) *outSlot = s;
        return kct_load_face_for_path_locked(outPath, s, outKey);
    }
    kct_ensure_scanned_locked();
    for (size_t i = 0; i < gKctFaceCount; i++) {
        NSString *ps = kct_read_ot_name(gKctFaces[i].face, HB_OT_NAME_ID_POSTSCRIPT_NAME, nil);
        NSString *fam = kct_read_ot_name(gKctFaces[i].face, HB_OT_NAME_ID_FONT_FAMILY, nil);
        NSString *full = kct_read_ot_name(gKctFaces[i].face, HB_OT_NAME_ID_FULL_NAME, nil);
        if ((ps && [ps caseInsensitiveCompare:name] == NSOrderedSame) ||
            (fam && [fam caseInsensitiveCompare:name] == NSOrderedSame) ||
            (full && [full caseInsensitiveCompare:name] == NSOrderedSame)) {
            if (gKctFaces[i].path) {
                strncpy(outPath, gKctFaces[i].path, outPathCap - 1u);
                outPath[outPathCap - 1u] = '\0';
            }
            if (outSlot) *outSlot = gKctFaces[i].slot;
            if (outKey) *outKey = gKctFaces[i].faceKey;
            return hb_face_reference(gKctFaces[i].face);
        }
    }
    return NULL;
}

CTFontRef CTFontCreateWithNameAndOptions(CFStringRef name,
                                         CGFloat size,
                                         const CGAffineTransform *matrix,
                                         CTFontOptions options)
{
    (void)options;
    id nameObj = name ? KCT_BRIDGE(id, name) : nil;
    NSString *ns = [nameObj isKindOfClass:[NSString class]] ? (NSString *)nameObj : @"Inter";
    kct_font_slot_t slot = KCT_SLOT_SANS;
    float weight = (float)kKctDefWeight;
    kct_classify_name(ns, &slot, &weight);

    char path[512];
    path[0] = '\0';
    uint32_t faceKey = 0u;
    pthread_mutex_lock(&gKctFontLock);
    hb_face_t *face = kct_find_named_face_locked(ns, path, sizeof(path), &slot, &faceKey);
    if (!face)
        face = kct_face_for_slot_locked(slot, path, sizeof(path), &faceKey);
    pthread_mutex_unlock(&gKctFontLock);

    NSString *nsPath = path[0] ? [NSString stringWithUTF8String:path] : nil;
    KidoCTFont *f = [[KidoCTFont alloc] initWithFace:face
                                             faceKey:faceKey
                                                slot:slot
                                            filePath:nsPath
                                            fontData:nil
                                                size:kct_clamp_size(size, 13.0)
                                              weight:weight
                                          variations:nil
                                     featureSettings:nil
                                     extraAttributes:nil
                                              matrix:matrix];
    if (face) hb_face_destroy(face);
    return (CTFontRef)KCT_BRIDGE_RETAIN(f);
}

CTFontRef CTFontCreateWithName(CFStringRef name, CGFloat size, const CGAffineTransform *matrix)
{
    return CTFontCreateWithNameAndOptions(name, size, matrix, kCTFontOptionsDefault);
}

static float kct_weight_from_descriptor(NSDictionary *attrs, float fallback)
{
    float weight = kct_clamp_weight(fallback, (float)kKctDefWeight);
    if (!attrs) return weight;
    NSString *style = kct_str_attr(attrs, kCTFontStyleNameAttribute);
    if (style) {
        kct_font_slot_t dummy = KCT_SLOT_SANS;
        float sw = 0.0f;
        kct_classify_name(style, &dummy, &sw);
        if (fabs(sw - (float)kKctDefWeight) > 1.0f)
            weight = sw;
    }
    id traitsObj = attrs[KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)];
    if ([traitsObj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *traits = (NSDictionary *)traitsObj;
        id wtN = traits[KCT_BRIDGE(NSString *, kCTFontWeightTrait)];
        if ([wtN isKindOfClass:[NSNumber class]]) {
            double wt = [(NSNumber *)wtN doubleValue];
            if (isfinite(wt)) {
                double w = (wt <= 0.0) ? (400.0 + wt * 375.0) : (400.0 + wt * 750.0);
                if (w < 100.0) w = 100.0;
                if (w > 900.0) w = 900.0;
                weight = (float)w;
            }
        } else {
            id symN = traits[KCT_BRIDGE(NSString *, kCTFontSymbolicTrait)];
            if ([symN isKindOfClass:[NSNumber class]] &&
                (([(NSNumber *)symN unsignedIntValue] & kCTFontTraitBold) != 0u)) {
                weight = (float)kKctBoldWeight;
            }
        }
    }
    return weight;
}

CTFontRef CTFontCreateWithFontDescriptor(CTFontDescriptorRef descriptor,
                                         CGFloat size,
                                         const CGAffineTransform *matrix)
{
    KidoCTFontDescriptor *d = KidoCTUnwrapDescriptor(descriptor);
    NSDictionary *attrs = d ? d.attributes : nil;
    NSString *name = attrs ? (kct_str_attr(attrs, kCTFontNameAttribute)
                              ?: kct_str_attr(attrs, kCTFontFamilyNameAttribute))
                           : nil;
    CGFloat sz = (isfinite(size) && size > 0.0) ? size : 0.0;
    if (sz <= 0.0 && attrs) {
        id n = attrs[KCT_BRIDGE(NSString *, kCTFontSizeAttribute)];
        if ([n isKindOfClass:[NSNumber class]]) {
            CGFloat dsz = (CGFloat)[(NSNumber *)n doubleValue];
            if (isfinite(dsz) && dsz > 0.0)
                sz = dsz;
        }
    }
    sz = kct_clamp_size(sz, 13.0);

    kct_font_slot_t slot = KCT_SLOT_SANS;
    float weight = (float)kKctDefWeight;
    kct_classify_name(name, &slot, &weight);
    weight = kct_weight_from_descriptor(attrs, weight);

    id traitsObj = attrs ? attrs[KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)] : nil;
    if ([traitsObj isKindOfClass:[NSDictionary class]]) {
        id symN = ((NSDictionary *)traitsObj)[KCT_BRIDGE(NSString *, kCTFontSymbolicTrait)];
        if ([symN isKindOfClass:[NSNumber class]] &&
            (([(NSNumber *)symN unsignedIntValue] & kCTFontTraitMonoSpace) != 0u)) {
            slot = KCT_SLOT_MONO;
        }
    }

    NSDictionary *vars = attrs ? attrs[KCT_BRIDGE(NSString *, kCTFontVariationAttribute)] : nil;
    if (![vars isKindOfClass:[NSDictionary class]]) vars = nil;
    NSArray *feats = attrs ? attrs[KCT_BRIDGE(NSString *, kCTFontFeatureSettingsAttribute)] : nil;
    if (![feats isKindOfClass:[NSArray class]]) feats = nil;

    hb_face_t *face = NULL;
    uint32_t faceKey = 0u;
    NSString *filePath = nil;
    NSData *fontData = nil;

    if (d && d.fontData.length > 0u && d.fontData.length <= kKctMaxFontBytes && d.fontData.bytes) {
        fontData = d.fontData;
        hb_blob_t *blob = hb_blob_create((const char *)fontData.bytes,
                                         (unsigned int)fontData.length,
                                         HB_MEMORY_MODE_DUPLICATE, NULL, NULL);
        if (blob) {
            face = hb_face_create(blob, d.faceIndex);
            hb_blob_destroy(blob);
            if (face && face != hb_face_get_empty() &&
                hb_face_get_glyph_count(face) > 0u && hb_face_get_upem(face) > 0u) {
                pthread_mutex_lock(&gKctFontLock);
                faceKey = gKctNextFaceKey++;
                pthread_mutex_unlock(&gKctFontLock);
            } else {
                if (face) hb_face_destroy(face);
                face = NULL;
                fontData = nil;
            }
        }
    }

    if (!face) {
        char path[512];
        path[0] = '\0';
        pthread_mutex_lock(&gKctFontLock);
        if (d && d.filePath.length > 0u) {
            const char *u = d.filePath.UTF8String;
            if (u && u[0] && strlen(u) < sizeof(path) && access(u, R_OK) == 0) {
                strncpy(path, u, sizeof(path) - 1u);
                path[sizeof(path) - 1u] = '\0';
                face = kct_load_face_for_path_locked(path, slot, &faceKey);
            }
        }
        if (!face && name.length > 0u)
            face = kct_find_named_face_locked(name, path, sizeof(path), &slot, &faceKey);
        if (!face)
            face = kct_face_for_slot_locked(slot, path, sizeof(path), &faceKey);
        pthread_mutex_unlock(&gKctFontLock);
        if (path[0])
            filePath = [NSString stringWithUTF8String:path];
    }

    KidoCTFont *f = [[KidoCTFont alloc] initWithFace:face
                                             faceKey:faceKey
                                                slot:slot
                                            filePath:filePath
                                            fontData:fontData
                                                size:sz
                                              weight:weight
                                          variations:vars
                                     featureSettings:feats
                                     extraAttributes:attrs
                                              matrix:matrix];
    if (face) hb_face_destroy(face);
    return (CTFontRef)KCT_BRIDGE_RETAIN(f);
}

CTFontRef CTFontCreateWithGraphicsFont(CGFontRef graphicsFont,
                                       CGFloat size,
                                       const CGAffineTransform *matrix,
                                       CTFontDescriptorRef attributes)
{
    CGFloat sz = kct_clamp_size(size, 13.0);
    KidoCTFont *f = KidoCTFontForCGFont(graphicsFont, sz);
    if (!f) return NULL;
    CTFontRef base = (CTFontRef)KCT_BRIDGE_RETAIN(f);
    if (matrix != NULL || attributes != NULL) {
        CTFontRef mod = CTFontCreateCopyWithAttributes(base, sz, matrix, attributes);
        CFRelease(base);
        return mod;
    }
    return base;
}

CTFontRef CTFontCreateUIFontForLanguage(CTFontUIFontType uiType, CGFloat size, CFStringRef language)
{
    (void)language;
    CGFloat sz = kct_clamp_size(size, 13.0);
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

    KidoCTFontDescriptor *addDesc = KidoCTUnwrapDescriptor(attributes);
    NSDictionary *addAttrs = addDesc ? addDesc.attributes : nil;
    CGFloat nsz = (isfinite(size) && size > 0.0) ? size : src->_size;
    if ((!isfinite(size) || size <= 0.0) && addAttrs) {
        id n = addAttrs[KCT_BRIDGE(NSString *, kCTFontSizeAttribute)];
        if ([n isKindOfClass:[NSNumber class]]) {
            CGFloat dsz = (CGFloat)[(NSNumber *)n doubleValue];
            if (isfinite(dsz) && dsz > 0.0)
                nsz = dsz;
        }
    }
    nsz = kct_clamp_size(nsz, src->_size);

    /* Check whether attributes requested switching to a different family/font. */
    NSString *reqName = addAttrs ? (kct_str_attr(addAttrs, kCTFontNameAttribute)
                                    ?: kct_str_attr(addAttrs, kCTFontFamilyNameAttribute))
                                 : nil;
    BOOL monoSwitch = NO;
    if (addAttrs) {
        id addTrObj = addAttrs[KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)];
        if ([addTrObj isKindOfClass:[NSDictionary class]]) {
            id symN = ((NSDictionary *)addTrObj)[KCT_BRIDGE(NSString *, kCTFontSymbolicTrait)];
            if ([symN isKindOfClass:[NSNumber class]] &&
                ([(NSNumber *)symN unsignedIntValue] & kCTFontTraitMonoSpace) != 0u &&
                (src->_symbolicTraits & kCTFontTraitMonoSpace) == 0u) {
                monoSwitch = YES;
            }
        }
    }
    BOOL switchFace = NO;
    if (addDesc && addDesc.fontData.length > 0u) {
        switchFace = YES;
    } else if (monoSwitch) {
        switchFace = YES;
    } else if (reqName.length > 0u &&
               (!src->_familyName || [reqName caseInsensitiveCompare:src->_familyName] != NSOrderedSame) &&
               (!src->_psName || [reqName caseInsensitiveCompare:src->_psName] != NSOrderedSame)) {
        switchFace = YES;
    }

    NSMutableDictionary *mergedVars = src->_variations
        ? [src->_variations mutableCopy]
        : [[NSMutableDictionary alloc] init];
    NSDictionary *addVars = addAttrs ? addAttrs[KCT_BRIDGE(NSString *, kCTFontVariationAttribute)] : nil;
    if ([addVars isKindOfClass:[NSDictionary class]])
        [mergedVars addEntriesFromDictionary:addVars];

    NSArray *feats = src->_featureSettings;
    NSArray *addFeats = addAttrs ? addAttrs[KCT_BRIDGE(NSString *, kCTFontFeatureSettingsAttribute)] : nil;
    if ([addFeats isKindOfClass:[NSArray class]])
        feats = addFeats;

    float newWeight = kct_weight_from_descriptor(addAttrs, (float)src->_weightBucket);

    if (switchFace) {
        CTFontDescriptorRef curDesc = CTFontCopyFontDescriptor(font);
        NSMutableDictionary *effAdd = addAttrs ? [addAttrs mutableCopy] : [[NSMutableDictionary alloc] init];
        if (mergedVars.count > 0u)
            effAdd[KCT_BRIDGE(NSString *, kCTFontVariationAttribute)] = mergedVars;
        CTFontDescriptorRef combined = CTFontDescriptorCreateCopyWithAttributes(curDesc,
                                                                                KCT_BRIDGE(CFDictionaryRef, effAdd));
        KCT_RELEASE(effAdd);
        if (curDesc) CFRelease(curDesc);
        KidoCTFontDescriptor *combObj = KidoCTUnwrapDescriptor(combined);
        if (combObj && addDesc && addDesc.fontData.length > 0u)
            combObj.fontData = addDesc.fontData;
        CTFontRef res = CTFontCreateWithFontDescriptor(combined, nsz, matrix ? matrix : &src->_matrix);
        if (combined) CFRelease(combined);
        KCT_RELEASE(mergedVars);
        return res;
    }

    NSMutableDictionary *mergedExtra = src->_extraAttributes
        ? [src->_extraAttributes mutableCopy]
        : [[NSMutableDictionary alloc] init];
    if (addAttrs)
        [mergedExtra addEntriesFromDictionary:addAttrs];

    KidoCTFont *cp = [[KidoCTFont alloc] initWithFace:src->_hbFace
                                              faceKey:src->_faceKey
                                                 slot:src->_slot
                                             filePath:src->_filePath
                                             fontData:src->_fontData
                                                 size:nsz
                                               weight:newWeight
                                           variations:(mergedVars.count > 0u ? mergedVars : nil)
                                      featureSettings:feats
                                      extraAttributes:(mergedExtra.count > 0u ? mergedExtra : nil)
                                               matrix:(matrix ? matrix : &src->_matrix)];
    KCT_RELEASE(mergedVars);
    KCT_RELEASE(mergedExtra);
    return (CTFontRef)KCT_BRIDGE_RETAIN(cp);
}

CTFontRef CTFontCreateForString(CTFontRef currentFont, CFStringRef string, CFRange range)
{
    KidoCTFont *base = KidoCTUnwrapFont(currentFont);
    if (!string)
        return base ? (CTFontRef)kct_cf_retain_objc(base) : CTFontCreateWithName(CFSTR("Inter"), 13.0, NULL);

    NSString *ns = KCT_BRIDGE(NSString *, string);
    NSUInteger len = ns.length;
    if (range.location < 0 || range.length <= 0 || (NSUInteger)range.location >= len)
        return base ? (CTFontRef)kct_cf_retain_objc(base) : CTFontCreateWithName(CFSTR("Inter"), 13.0, NULL);
    NSUInteger loc = (NSUInteger)range.location;
    NSUInteger rlen = ((NSUInteger)range.length <= len - loc) ? (NSUInteger)range.length : (len - loc);
    if (rlen == 0u)
        return base ? (CTFontRef)kct_cf_retain_objc(base) : CTFontCreateWithName(CFSTR("Inter"), 13.0, NULL);

    NSString *sub = [ns substringWithRange:NSMakeRange(loc, rlen)];
    BOOL hasKana = NO;
    uint32_t firstUncovered = 0u;
    NSUInteger i = 0u;
    while (i < sub.length) {
        unichar c1 = [sub characterAtIndex:i++];
        uint32_t cp = c1;
        if (c1 >= 0xD800u && c1 <= 0xDBFFu && i < sub.length) {
            unichar c2 = [sub characterAtIndex:i];
            if (c2 >= 0xDC00u && c2 <= 0xDFFFu) {
                cp = 0x10000u + (((uint32_t)(c1 - 0xD800u) << 10) | (uint32_t)(c2 - 0xDC00u));
                i++;
            }
        }
        if (cp >= 0xD800u && cp <= 0xDFFFu)
            continue;
        if (kct_is_kana(cp)) hasKana = YES;
        if (firstUncovered == 0u && (!base || ![base hasGlyphForCodepoint:cp]))
            firstUncovered = cp;
    }

    if (firstUncovered == 0u && base)
        return (CTFontRef)kct_cf_retain_objc(base);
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
CTFontSymbolicTraits CTFontGetSymbolicTraits(CTFontRef font) { KidoCTFont *f = KidoCTUnwrapFont(font); return f ? f->_symbolicTraits : 0u; }

CTFontDescriptorRef CTFontCopyFontDescriptor(CTFontRef font)
{
    KidoCTFont *f = KidoCTUnwrapFont(font);
    if (!f) return NULL;
    NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
    if (f->_psName) attrs[KCT_BRIDGE(NSString *, kCTFontNameAttribute)] = f->_psName;
    if (f->_familyName) attrs[KCT_BRIDGE(NSString *, kCTFontFamilyNameAttribute)] = f->_familyName;
    if (f->_styleName) attrs[KCT_BRIDGE(NSString *, kCTFontStyleNameAttribute)] = f->_styleName;
    if (f->_fullName) attrs[KCT_BRIDGE(NSString *, kCTFontDisplayNameAttribute)] = f->_fullName;
    attrs[KCT_BRIDGE(NSString *, kCTFontSizeAttribute)] = @(f->_size);
    attrs[KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)] = kct_traits_dict(f->_symbolicTraits,
                                                                            f->_weightTrait,
                                                                            f->_widthTrait,
                                                                            f->_slantTrait);
    if (f->_variations.count > 0u)
        attrs[KCT_BRIDGE(NSString *, kCTFontVariationAttribute)] = f->_variations;
    if (f->_featureSettings.count > 0u)
        attrs[KCT_BRIDGE(NSString *, kCTFontFeatureSettingsAttribute)] = f->_featureSettings;

    KidoCTFontDescriptor *desc = [[KidoCTFontDescriptor alloc] init];
    desc.attributes = attrs;
    desc.filePath = f->_filePath;
    desc.fontData = f->_fontData;
    return (CTFontDescriptorRef)KCT_BRIDGE_RETAIN(desc);
}

CFTypeRef CTFontCopyAttribute(CTFontRef font, CFStringRef attribute)
{
    KidoCTFont *f = KidoCTUnwrapFont(font);
    if (!f || !attribute) return NULL;
    NSString *key = KCT_BRIDGE(NSString *, attribute);

    if ([key isEqualToString:KCT_BRIDGE(NSString *, kCTFontFamilyNameAttribute)])
        return (CFTypeRef)CTFontCopyFamilyName(font);
    if ([key isEqualToString:KCT_BRIDGE(NSString *, kCTFontNameAttribute)])
        return (CFTypeRef)CTFontCopyPostScriptName(font);
    if ([key isEqualToString:KCT_BRIDGE(NSString *, kCTFontDisplayNameAttribute)])
        return (CFTypeRef)CTFontCopyDisplayName(font);
    if ([key isEqualToString:KCT_BRIDGE(NSString *, kCTFontStyleNameAttribute)]) {
        return f->_styleName
            ? (CFTypeRef)CFStringCreateCopy(kCFAllocatorDefault, KCT_BRIDGE(CFStringRef, f->_styleName))
            : NULL;
    }
    if ([key isEqualToString:KCT_BRIDGE(NSString *, kCTFontSizeAttribute)])
        return kct_cf_retain_objc(@(f->_size));
    if ([key isEqualToString:KCT_BRIDGE(NSString *, kCTFontTraitsAttribute)]) {
        NSDictionary *tr = kct_traits_dict(f->_symbolicTraits, f->_weightTrait, f->_widthTrait, f->_slantTrait);
        return kct_cf_retain_objc(tr);
    }
    if ([key isEqualToString:KCT_BRIDGE(NSString *, kCTFontVariationAxesAttribute)]) {
        NSArray *axes = kct_build_variation_axes(f->_hbFace);
        return axes ? kct_cf_retain_objc(axes) : NULL;
    }
    if ([key isEqualToString:KCT_BRIDGE(NSString *, kCTFontVariationAttribute)]) {
        if (f->_variations.count > 0u)
            return kct_cf_retain_objc(f->_variations);
        return NULL;
    }
    if ([key isEqualToString:KCT_BRIDGE(NSString *, kCTFontFeatureSettingsAttribute)]) {
        if (f->_featureSettings.count > 0u)
            return kct_cf_retain_objc(f->_featureSettings);
        return NULL;
    }
    if ([key isEqualToString:KCT_BRIDGE(NSString *, kCTFontCharacterSetAttribute)]) {
        pthread_mutex_lock(&gKctFontLock);
        if (!f->_cachedCharset && f->_hbFace)
            f->_cachedCharset = kct_create_charset_for_face(f->_hbFace);
        CFCharacterSetRef cs = f->_cachedCharset ? (CFCharacterSetRef)CFRetain(f->_cachedCharset) : NULL;
        pthread_mutex_unlock(&gKctFontLock);
        return (CFTypeRef)cs;
    }
    if (f->_extraAttributes) {
        id v = f->_extraAttributes[key];
        if (v) return kct_cf_retain_objc(v);
    }
    return NULL;
}

CFDataRef CTFontCopyTable(CTFontRef font, CTFontTableTag table, CTFontTableOptions options)
{
    (void)options;
    KidoCTFont *f = KidoCTUnwrapFont(font);
    if (!f || !f->_hbFace) return NULL;
    hb_blob_t *blob = hb_face_reference_table(f->_hbFace, (hb_tag_t)table);
    if (!blob) return NULL;
    unsigned int len = 0u;
    const char *bytes = hb_blob_get_data(blob, &len);
    CFDataRef out = NULL;
    if (bytes && len > 0u)
        out = CFDataCreate(kCFAllocatorDefault, (const UInt8 *)bytes, (CFIndex)len);
    hb_blob_destroy(blob);
    return out;
}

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
    if (f->_fontData.length > 0u) {
        CGDataProviderRef prov = CGDataProviderCreateWithCFData(KCT_BRIDGE(CFDataRef, f->_fontData));
        if (prov) {
            built = CGFontCreateWithDataProvider(prov);
            CGDataProviderRelease(prov);
        }
    } else if (f->_filePath.length > 0u) {
        CGDataProviderRef prov = CGDataProviderCreateWithFilename(f->_filePath.UTF8String);
        if (prov) {
            built = CGFontCreateWithDataProvider(prov);
            CGDataProviderRelease(prov);
        }
    }
    if (!built)
        built = CGFontCreateWithFontName(KCT_BRIDGE(CFStringRef, f->_psName));
    if (built && f->_hbFace) {
        double inv = (f->_size > 0.0 && isfinite(f->_size)) ? ((double)f->_upem / (double)f->_size) : 1.0;
        double a = isfinite(f->_ascent * inv) ? f->_ascent * inv : (double)f->_upem * 0.8;
        double d = isfinite(f->_descent * inv) ? f->_descent * inv : (double)f->_upem * 0.2;
        double l = isfinite(f->_leading * inv) ? f->_leading * inv : 0.0;
        KidoCGFontSetMetrics(built, (int)f->_upem,
                             (int)llround(fmin(fmax(a, -1e6), 1e6)),
                             -(int)llround(fmin(fmax(d, -1e6), 1e6)),
                             (int)llround(fmin(fmax(l, -1e6), 1e6)),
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
        UniChar c1 = characters[i];
        uint32_t cp = (uint32_t)c1;
        bool isSurrogatePair = false;
        if (c1 >= 0xD800u && c1 <= 0xDBFFu && (i + 1) < count) {
            UniChar c2 = characters[i + 1];
            if (c2 >= 0xDC00u && c2 <= 0xDFFFu) {
                cp = 0x10000u + (((uint32_t)(c1 - 0xD800u) << 10) | (uint32_t)(c2 - 0xDC00u));
                isSurrogatePair = true;
            }
        }
        if (!isSurrogatePair && c1 >= 0xD800u && c1 <= 0xDFFFu) {
            glyphs[i] = 0u;
            allFound = false;
            continue;
        }
        hb_codepoint_t gid = 0u;
        if (hb_font_get_nominal_glyph(f->_hbFont, (hb_codepoint_t)cp, &gid) && gid != 0u) {
            glyphs[i] = (CGGlyph)gid;
        } else {
            glyphs[i] = 0u;
            allFound = false;
        }
        if (isSurrogatePair) {
            glyphs[i + 1] = 0u;
            i++;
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
    KidoCTFont *f = KidoCTUnwrapFont(font);
    if (!f || !f->_hbFont || !glyphs || count <= 0) return 0.0;
    double scale = (double)[f scaleToPoints];
    BOOL hasMat = !CGAffineTransformIsIdentity(f->_matrix);
    double total = 0.0;
    for (CFIndex i = 0; i < count; i++) {
        CGSize advSz = CGSizeZero;
        if (orientation == kCTFontOrientationVertical) {
            hb_position_t vAdv = hb_font_get_glyph_v_advance(f->_hbFont, (hb_codepoint_t)glyphs[i]);
            double h = (double)(-vAdv) * scale;
            if (h <= 0.0) h = (double)f->_size;
            advSz = CGSizeMake(0.0, h);
            if (hasMat) advSz = CGSizeApplyAffineTransform(advSz, f->_matrix);
            total += (double)advSz.height;
        } else {
            hb_position_t adv = hb_font_get_glyph_h_advance(f->_hbFont, (hb_codepoint_t)glyphs[i]);
            advSz = CGSizeMake((double)adv * scale, 0.0);
            if (hasMat) advSz = CGSizeApplyAffineTransform(advSz, f->_matrix);
            total += (double)advSz.width;
        }
        if (advances) advances[i] = advSz;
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
    BOOL hasMat = !CGAffineTransformIsIdentity(f->_matrix);
    CGRect total = CGRectNull;
    for (CFIndex i = 0; i < count; i++) {
        hb_glyph_extents_t ext;
        CGRect r = CGRectZero;
        if (hb_font_get_glyph_extents(f->_hbFont, (hb_codepoint_t)glyphs[i], &ext)) {
            double x = (double)ext.x_bearing * scale;
            double w = (double)ext.width * scale;
            double h = (double)(-ext.height) * scale;
            double y = (double)(ext.y_bearing + ext.height) * scale;
            r = CGRectStandardize(CGRectMake(x, y, w, h));
            if (hasMat)
                r = CGRectApplyAffineTransform(r, f->_matrix);
        }
        if (boundingRects) boundingRects[i] = r;
        total = CGRectUnion(total, r);
    }
    return total;
}
