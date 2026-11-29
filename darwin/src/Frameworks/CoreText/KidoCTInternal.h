/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#import <Foundation/Foundation.h>
#import "../CoreGraphics/Headers/CoreGraphics.h"
#include "Headers/CoreText.h"
#include <hb.h>
#include <hb-ot.h>
#include <hb-gpu.h>
#include <hb-raster.h>

#if __has_feature(objc_arc)
#define KCT_RETAIN(x) (x)
#define KCT_RELEASE(x) ((void)(x))
#define KCT_AUTORELEASE(x) (x)
#define KCT_SUPER_DEALLOC() do {} while (0)
#define KCT_BRIDGE_RETAIN(x) ((__bridge_retained void *)(x))
#define KCT_BRIDGE(T, x) ((__bridge T)(x))
#define KCT_BRIDGE_TRANSFER(T, x) ((__bridge_transfer T)(x))
#else
#define KCT_RETAIN(x) [(x) retain]
#define KCT_RELEASE(x) [(x) release]
#define KCT_AUTORELEASE(x) [(x) autorelease]
#define KCT_SUPER_DEALLOC() [super dealloc]
#define KCT_BRIDGE_RETAIN(x) ((void *)(x))
#define KCT_BRIDGE(T, x) ((T)(x))
#define KCT_BRIDGE_TRANSFER(T, x) ((T)(x))
#endif

typedef enum kct_font_slot {
    KCT_SLOT_SANS   = 0,
    KCT_SLOT_MONO   = 1,
    KCT_SLOT_CJK_SC = 2,
    KCT_SLOT_CJK_JP = 3,
    KCT_SLOT_COUNT  = 4,
} kct_font_slot_t;

@interface KidoCTFontDescriptor : NSObject <NSCopying>
@property (nonatomic, copy) NSDictionary *attributes;
@property (nonatomic, copy) NSData *fontData;
@property (nonatomic, copy) NSString *filePath;
@property (nonatomic) uint32_t faceIndex;
- (CTFontDescriptorRef)kidoCTFontDescriptorRef;
- (NSDictionary *)fontAttributes;
- (NSString *)postscriptName;
- (CGFloat)pointSize;
- (CGAffineTransform)matrix;
- (uint32_t)symbolicTraits;
- (id)objectForKey:(NSString *)anAttribute;
- (id)fontDescriptorByAddingAttributes:(NSDictionary *)attributes;
- (id)fontDescriptorWithSymbolicTraits:(uint32_t)symbolicTraits;
- (id)fontDescriptorWithSize:(CGFloat)newPointSize;
- (id)fontDescriptorWithFace:(NSString *)newFace;
- (id)fontDescriptorWithFamily:(NSString *)newFamily;
@end

@interface KidoCTFontCollection : NSObject
@property (nonatomic, copy) NSArray *queryDescriptors;
@property (nonatomic, copy) NSDictionary *options;
@end

@interface KidoCTTypesetter : NSObject
@property (nonatomic, copy) NSAttributedString *attrString;
@property (nonatomic) int forcedEmbeddingLevel;
@end

@interface KidoCTFont : NSObject <NSCopying> {
@public
    hb_face_t *_hbFace;
    hb_font_t *_hbFont;
    uint32_t _faceKey;
    uint32_t _weightBucket;
    CGFloat _size;
    CGAffineTransform _matrix;
    unsigned _upem;
    CGFloat _ascent;
    CGFloat _descent;
    CGFloat _leading;
    CGFloat _capHeight;
    CGFloat _xHeight;
    CGRect _bbox;
    NSString *_psName;
    NSString *_familyName;
    NSString *_styleName;
    NSString *_fullName;
    NSString *_filePath;
    NSData *_fontData;
    NSDictionary *_variations;
    NSArray *_featureSettings;
    NSDictionary *_extraAttributes;
    CTFontSymbolicTraits _symbolicTraits;
    CGFloat _weightTrait;
    CGFloat _widthTrait;
    CGFloat _slantTrait;
    CFCharacterSetRef _cachedCharset;
    kct_font_slot_t _slot;
    CGFontRef _cgFont;
}
- (BOOL)hasGlyphForCodepoint:(uint32_t)cp;
- (uint64_t)slugCacheKeyForGlyph:(CGGlyph)gid;
- (hb_font_t *)hbFont;
- (CGFloat)scaleToPoints;
- (CTFontRef)kidoCTFontRef;
- (NSString *)fontName;
- (NSString *)familyName;
- (CGFloat)pointSize;
- (CGFloat)ascender;
- (CGFloat)descender;
- (CGFloat)leading;
- (CGFloat)lineHeight;
- (CGFloat)capHeight;
- (CGFloat)xHeight;
- (id)fontDescriptor;
- (id)fontWithSize:(CGFloat)fontSize;
@end

@interface KidoCTRun : NSObject {
@public
    KidoCTFont *_font;
    NSDictionary *_attributes;
    CFRange _stringRange;
    CFIndex _glyphCount;
    CGGlyph *_glyphs;
    CGPoint *_positions;
    CGSize *_advances;
    CFIndex *_stringIndices;
    CTRunStatus _status;
    CGFloat _width;
    CGFloat _ascent;
    CGFloat _descent;
    CGFloat _leading;
    BOOL _hasColor;
    float _colorRGBA[4];
}
@end

@interface KidoCTLine : NSObject {
@public
    NSArray *_runs;
    CFRange _stringRange;
    CFIndex _glyphCount;
    CGFloat _width;
    CGFloat _ascent;
    CGFloat _descent;
    CGFloat _leading;
}
@end

/* Internal font discovery & fallback helpers shared across CoreText. */
KidoCTFont *KidoCTUnwrapFont(CTFontRef font);
KidoCTFontDescriptor *KidoCTUnwrapDescriptor(CTFontDescriptorRef desc);
KidoCTFont *KidoCTFontCreateForSlot(kct_font_slot_t slot, CGFloat size, float weight);
KidoCTFont *KidoCTFontResolveFallback(KidoCTFont *baseFont, uint32_t cp, BOOL preferJP);
KidoCTFont *KidoCTFontForCGFont(CGFontRef cgFont, CGFloat size);
void KidoCTRasterizeGlyphsCPU(CGContextRef ctx,
                              KidoCTFont *font,
                              const CGGlyph *glyphs,
                              const CGPoint *positions,
                              size_t count,
                              const float rgba[4]);
CTLineRef KidoCTLineCreateWithRangeAndLevel(CFAttributedStringRef attrString,
                                            CFRange range,
                                            int forcedEmbeddingLevel);
