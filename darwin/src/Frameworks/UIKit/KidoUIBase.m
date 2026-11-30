/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Catalyst UIKit base types: global constants, geometry formatters,
 * graphics context stack, UIColor, UIBezierPath, UIImage + PNG encoder,
 * UIGraphicsImageRenderer, UIFontMetrics, UITraitCollection, UIDevice,
 * UIScreen, UIPasteboard, visual effects, and feedback generators.
 */
#import "KidoUIKitInternal.h"

#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

enum {
    kUiMaxCtxDepth  = 64u,
    kUiMaxPngDim    = 16384u,
    kUiMaxImgBytes  = 64u * 1024u * 1024u,
    kUiMaxBtnNum    = 62,
    kUiZlibBlkMax   = 65535u,
};

/* --- Global Structs & Constants --- */

const UIEdgeInsets UIEdgeInsetsZero = { 0.0, 0.0, 0.0, 0.0 };
const NSDirectionalEdgeInsets NSDirectionalEdgeInsetsZero = { 0.0, 0.0, 0.0, 0.0 };
const UIOffset UIOffsetZero = { 0.0, 0.0 };

const UIAccessibilityTraits UIAccessibilityTraitUpdatesFrequently = (1ULL << 11);
const UIBackgroundTaskIdentifier UIBackgroundTaskInvalid = 0u;

NSNotificationName const UIApplicationDidBecomeActiveNotification = @"UIApplicationDidBecomeActiveNotification";
NSNotificationName const UIApplicationDidEnterBackgroundNotification = @"UIApplicationDidEnterBackgroundNotification";
NSNotificationName const UIApplicationWillEnterForegroundNotification = @"UIApplicationWillEnterForegroundNotification";
NSNotificationName const UIApplicationWillResignActiveNotification = @"UIApplicationWillResignActiveNotification";

NSNotificationName const UISceneDidActivateNotification = @"UISceneDidActivateNotification";
NSNotificationName const UISceneDidEnterBackgroundNotification = @"UISceneDidEnterBackgroundNotification";
NSNotificationName const UISceneWillEnterForegroundNotification = @"UISceneWillEnterForegroundNotification";
NSNotificationName const UIScreenDidConnectNotification = @"UIScreenDidConnectNotification";
NSNotificationName const UIScreenDidDisconnectNotification = @"UIScreenDidDisconnectNotification";
NSNotificationName const UIWindowDidBecomeKeyNotification = @"UIWindowDidBecomeKeyNotification";

NSNotificationName const UIKeyboardDidChangeFrameNotification = @"UIKeyboardDidChangeFrameNotification";
NSNotificationName const UIKeyboardWillChangeFrameNotification = @"UIKeyboardWillChangeFrameNotification";
NSString *const UIKeyboardAnimationDurationUserInfoKey = @"UIKeyboardAnimationDurationUserInfoKey";
NSString *const UIKeyboardFrameEndUserInfoKey = @"UIKeyboardFrameEndUserInfoKey";

UIContentSizeCategory const UIContentSizeCategoryExtraSmall = @"UICTContentSizeCategoryXS";
UIContentSizeCategory const UIContentSizeCategorySmall = @"UICTContentSizeCategoryS";
UIContentSizeCategory const UIContentSizeCategoryMedium = @"UICTContentSizeCategoryM";
UIContentSizeCategory const UIContentSizeCategoryLarge = @"UICTContentSizeCategoryL";
UIContentSizeCategory const UIContentSizeCategoryExtraLarge = @"UICTContentSizeCategoryXL";
UIContentSizeCategory const UIContentSizeCategoryExtraExtraLarge = @"UICTContentSizeCategoryXXL";
UIContentSizeCategory const UIContentSizeCategoryExtraExtraExtraLarge = @"UICTContentSizeCategoryXXXL";
UIContentSizeCategory const UIContentSizeCategoryAccessibilityMedium = @"UICTContentSizeCategoryAccessibilityM";
UIContentSizeCategory const UIContentSizeCategoryAccessibilityLarge = @"UICTContentSizeCategoryAccessibilityL";
UIContentSizeCategory const UIContentSizeCategoryAccessibilityExtraLarge = @"UICTContentSizeCategoryAccessibilityXL";
UIContentSizeCategory const UIContentSizeCategoryAccessibilityExtraExtraLarge = @"UICTContentSizeCategoryAccessibilityXXL";
UIContentSizeCategory const UIContentSizeCategoryAccessibilityExtraExtraExtraLarge = @"UICTContentSizeCategoryAccessibilityXXXL";

UIFontTextStyle const UIFontTextStyleBody = @"UICTFontTextStyleBody";
UIFontTextStyle const UIFontTextStyleCaption1 = @"UICTFontTextStyleCaption1";
UIFontTextStyle const UIFontTextStyleCaption2 = @"UICTFontTextStyleCaption2";
UIFontTextStyle const UIFontTextStyleFootnote = @"UICTFontTextStyleFootnote";
UIFontTextStyle const UIFontTextStyleHeadline = @"UICTFontTextStyleHeadline";
UIFontTextStyle const UIFontTextStyleLargeTitle = @"UICTFontTextStyleTitle0";
UIFontTextStyle const UIFontTextStyleSubheadline = @"UICTFontTextStyleSubhead";
UIFontTextStyle const UIFontTextStyleTitle3 = @"UICTFontTextStyleTitle3";

NSString *const UIKeyInputDelete = @"\x7f";
NSString *const UIKeyInputDownArrow = @"UIKeyInputDownArrow";
NSString *const UIKeyInputEscape = @"UIKeyInputEscape";
NSString *const UIKeyInputUpArrow = @"UIKeyInputUpArrow";
NSString *const UIKeyInputLeftArrow = @"UIKeyInputLeftArrow";
NSString *const UIKeyInputRightArrow = @"UIKeyInputRightArrow";

UIMenuIdentifier const UIMenuAbout = @"com.apple.menu.about";
UIMenuIdentifier const UIMenuApplication = @"com.apple.menu.application";
UIMenuIdentifier const UIMenuAutoFill = @"com.apple.menu.auto-fill";
UIMenuIdentifier const UIMenuClose = @"com.apple.menu.close";
UIMenuIdentifier const UIMenuDocument = @"com.apple.menu.document";
UIMenuIdentifier const UIMenuEdit = @"com.apple.menu.edit";
UIMenuIdentifier const UIMenuFile = @"com.apple.menu.file";
UIMenuIdentifier const UIMenuFind = @"com.apple.menu.find";
UIMenuIdentifier const UIMenuFormat = @"com.apple.menu.format";
UIMenuIdentifier const UIMenuNewScene = @"com.apple.menu.new-scene";
UIMenuIdentifier const UIMenuOpen = @"com.apple.menu.open";
UIMenuIdentifier const UIMenuOpenRecent = @"com.apple.menu.open-recent";
UIMenuIdentifier const UIMenuPreferences = @"com.apple.menu.preferences";
UIMenuIdentifier const UIMenuSidebar = @"com.apple.menu.sidebar";
UIMenuIdentifier const UIMenuView = @"com.apple.menu.view";
UIMenuIdentifier const UIMenuWindow = @"com.apple.menu.window";

UITextContentType const UITextContentTypeOneTimeCode = @"one-time-code";

/* --- Dynamic CoreGraphics VTable (Works With or Without CoreGraphics Loaded) --- */

static kido_ui_cg_vtable_t gKuiCG;
static pthread_once_t gKuiCGOnce = PTHREAD_ONCE_INIT;

static void kui_cg_init(void)
{
#ifdef __PUREDARWIN__
    if (!dlsym(RTLD_DEFAULT, "CGColorSpaceCreateDeviceRGB"))
        (void)dlopen("/System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics",
                     RTLD_LAZY | RTLD_GLOBAL);
#endif
#define KUI_SYM(field, name) do { \
    void *p = dlsym(RTLD_DEFAULT, name); \
    memcpy(&gKuiCG.field, &p, sizeof(p)); \
} while (0)
    KUI_SYM(createDeviceRGB, "CGColorSpaceCreateDeviceRGB");
    KUI_SYM(releaseColorSpace, "CGColorSpaceRelease");
    KUI_SYM(createColor, "CGColorCreate");
    KUI_SYM(releaseColor, "CGColorRelease");
    KUI_SYM(retainColor, "CGColorRetain");
    KUI_SYM(colorGetComponents, "CGColorGetComponents");
    KUI_SYM(colorGetNumComponents, "CGColorGetNumberOfComponents");
    KUI_SYM(createBitmapCtx, "CGBitmapContextCreate");
    KUI_SYM(retainContext, "CGContextRetain");
    KUI_SYM(releaseContext, "CGContextRelease");
    KUI_SYM(bitmapCreateImage, "CGBitmapContextCreateImage");
    KUI_SYM(bitmapGetData, "CGBitmapContextGetData");
    KUI_SYM(bitmapGetWidth, "CGBitmapContextGetWidth");
    KUI_SYM(bitmapGetHeight, "CGBitmapContextGetHeight");
    KUI_SYM(bitmapGetBytesPerRow, "CGBitmapContextGetBytesPerRow");
    KUI_SYM(ctxFillRect, "CGContextFillRect");
    KUI_SYM(ctxClearRect, "CGContextClearRect");
    KUI_SYM(ctxStrokeRect, "CGContextStrokeRect");
    KUI_SYM(ctxClipToRect, "CGContextClipToRect");
    KUI_SYM(ctxSetRGBFill, "CGContextSetRGBFillColor");
    KUI_SYM(ctxSetRGBStroke, "CGContextSetRGBStrokeColor");
    KUI_SYM(ctxSetLineWidth, "CGContextSetLineWidth");
    KUI_SYM(ctxSetLineCap, "CGContextSetLineCap");
    KUI_SYM(ctxSetLineJoin, "CGContextSetLineJoin");
    KUI_SYM(ctxSetAlpha, "CGContextSetAlpha");
    KUI_SYM(ctxBeginPath, "CGContextBeginPath");
    KUI_SYM(ctxAddPath, "CGContextAddPath");
    KUI_SYM(ctxFillPath, "CGContextFillPath");
    KUI_SYM(ctxEOFillPath, "CGContextEOFillPath");
    KUI_SYM(ctxStrokePath, "CGContextStrokePath");
    KUI_SYM(ctxClip, "CGContextClip");
    KUI_SYM(ctxEOClip, "CGContextEOClip");
    KUI_SYM(ctxDrawImage, "CGContextDrawImage");
    KUI_SYM(ctxSaveGState, "CGContextSaveGState");
    KUI_SYM(ctxRestoreGState, "CGContextRestoreGState");
    KUI_SYM(ctxScaleCTM, "CGContextScaleCTM");
    KUI_SYM(ctxTranslateCTM, "CGContextTranslateCTM");
    KUI_SYM(ctxSetTextMatrix, "CGContextSetTextMatrix");
    KUI_SYM(ctxSetTextPosition, "CGContextSetTextPosition");
    KUI_SYM(pathCreateMutable, "CGPathCreateMutable");
    KUI_SYM(pathCreateMutableCopy, "CGPathCreateMutableCopy");
    KUI_SYM(pathRelease, "CGPathRelease");
    KUI_SYM(pathMoveTo, "CGPathMoveToPoint");
    KUI_SYM(pathAddLineTo, "CGPathAddLineToPoint");
    KUI_SYM(pathAddCurveTo, "CGPathAddCurveToPoint");
    KUI_SYM(pathAddQuadTo, "CGPathAddQuadCurveToPoint");
    KUI_SYM(pathAddArc, "CGPathAddArc");
    KUI_SYM(pathAddRect, "CGPathAddRect");
    KUI_SYM(pathAddEllipse, "CGPathAddEllipseInRect");
    KUI_SYM(pathAddPath, "CGPathAddPath");
    KUI_SYM(pathCloseSubpath, "CGPathCloseSubpath");
    KUI_SYM(pathGetBoundingBox, "CGPathGetPathBoundingBox");
    KUI_SYM(pathIsEmpty, "CGPathIsEmpty");
    KUI_SYM(imageRetain, "CGImageRetain");
    KUI_SYM(imageRelease, "CGImageRelease");
    KUI_SYM(imageGetWidth, "CGImageGetWidth");
    KUI_SYM(imageGetHeight, "CGImageGetHeight");
#undef KUI_SYM
    gKuiCG.probed = 1;
}

const kido_ui_cg_vtable_t *kui_cg(void)
{
    pthread_once(&gKuiCGOnce, kui_cg_init);
    return &gKuiCG;
}

static kido_ui_ct_vtable_t gKuiCT;
static pthread_once_t gKuiCTOnce = PTHREAD_ONCE_INIT;

static void kui_ct_init(void)
{
#ifdef __PUREDARWIN__
    if (!dlsym(RTLD_DEFAULT, "CTLineCreateWithAttributedString"))
        (void)dlopen("/System/Library/Frameworks/CoreText.framework/Versions/A/CoreText",
                     RTLD_LAZY | RTLD_GLOBAL);
#endif
#define KUI_CT_SYM(field, name) do { \
    void *p = dlsym(RTLD_DEFAULT, name); \
    memcpy(&gKuiCT.field, &p, sizeof(p)); \
} while (0)
    KUI_CT_SYM(lineCreateWithAttrStr, "CTLineCreateWithAttributedString");
    KUI_CT_SYM(lineDraw, "CTLineDraw");
    KUI_CT_SYM(lineGetTypographicBounds, "CTLineGetTypographicBounds");
    KUI_CT_SYM(fontCreateWithName, "CTFontCreateWithName");
#undef KUI_CT_SYM
    void *pFontAttr = dlsym(RTLD_DEFAULT, "kCTFontAttributeName");
    if (pFontAttr) gKuiCT.fontAttrName = *(CFStringRef *)pFontAttr;
    void *pFgAttr = dlsym(RTLD_DEFAULT, "kCTForegroundColorAttributeName");
    if (pFgAttr) gKuiCT.fgColorAttrName = *(CFStringRef *)pFgAttr;
    gKuiCT.probed = 1;
}

const kido_ui_ct_vtable_t *kui_ct(void)
{
    pthread_once(&gKuiCTOnce, kui_ct_init);
    return &gKuiCT;
}

/* --- Geometry Formatters & Helpers --- */

NSString *NSStringFromCGPoint(CGPoint point)
{
    return [NSString stringWithFormat:@"{%g, %g}", (double)point.x, (double)point.y];
}

NSString *NSStringFromCGRect(CGRect rect)
{
    return [NSString stringWithFormat:@"{{%g, %g}, {%g, %g}}",
            (double)rect.origin.x, (double)rect.origin.y,
            (double)rect.size.width, (double)rect.size.height];
}

NSString *NSStringFromCGSize(CGSize size)
{
    return [NSString stringWithFormat:@"{%g, %g}", (double)size.width, (double)size.height];
}

@implementation NSValue (KidoUIGeometry)

+ (NSValue *)valueWithCGPoint:(CGPoint)point
{
    return [NSValue valueWithBytes:&point objCType:@encode(CGPoint)];
}

+ (NSValue *)valueWithCGSize:(CGSize)size
{
    return [NSValue valueWithBytes:&size objCType:@encode(CGSize)];
}

+ (NSValue *)valueWithCGRect:(CGRect)rect
{
    return [NSValue valueWithBytes:&rect objCType:@encode(CGRect)];
}

- (CGPoint)CGPointValue
{
    CGPoint pt = KUI_POINT_ZERO;
    NSUInteger sz = 0u;
    const char *t = self.objCType;
    if (t && t[0] != '\0')
        NSGetSizeAndAlignment(t, &sz, NULL);
    if (sz == sizeof(CGPoint))
        [self getValue:&pt];
    return pt;
}

- (CGSize)CGSizeValue
{
    CGSize out = KUI_SIZE_ZERO;
    NSUInteger sz = 0u;
    const char *t = self.objCType;
    if (t && t[0] != '\0')
        NSGetSizeAndAlignment(t, &sz, NULL);
    if (sz == sizeof(CGSize))
        [self getValue:&out];
    return out;
}

- (CGRect)CGRectValue
{
    CGRect r = KUI_RECT_ZERO;
    NSUInteger sz = 0u;
    const char *t = self.objCType;
    if (t && t[0] != '\0')
        NSGetSizeAndAlignment(t, &sz, NULL);
    if (sz == sizeof(CGRect))
        [self getValue:&r];
    return r;
}

@end

UIEventButtonMask UIEventButtonMaskForButtonNumber(NSInteger buttonNumber)
{
    if (buttonNumber < 1 || buttonNumber > kUiMaxBtnNum)
        return (UIEventButtonMask)0;
    return (UIEventButtonMask)(1L << (buttonNumber - 1));
}

/* --- Thread-Local UIKit Graphics Context Stack --- */

typedef struct kui_ctx_stack {
    CGContextRef items[kUiMaxCtxDepth];
    uint8_t retained[kUiMaxCtxDepth];
    uint32_t count;
} kui_ctx_stack_t;

static pthread_key_t gKuiCtxKey;

static void kui_ctx_stack_dtor(void *ptr)
{
    kui_ctx_stack_t *st = (kui_ctx_stack_t *)ptr;
    if (!st)
        return;
    const kido_ui_cg_vtable_t *cg = kui_cg();
    for (uint32_t i = 0u; i < st->count; i++) {
        if (st->items[i] && st->retained[i] && cg->releaseContext)
            cg->releaseContext(st->items[i]);
    }
    free(st);
}

static kui_ctx_stack_t *kui_ctx_stack_get(BOOL create)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pthread_key_create(&gKuiCtxKey, kui_ctx_stack_dtor);
    });
    kui_ctx_stack_t *st = (kui_ctx_stack_t *)pthread_getspecific(gKuiCtxKey);
    if (!st && create) {
        st = (kui_ctx_stack_t *)calloc(1, sizeof(*st));
        if (st)
            pthread_setspecific(gKuiCtxKey, st);
    }
    return st;
}

CGContextRef UIGraphicsGetCurrentContext(void)
{
    kui_ctx_stack_t *st = kui_ctx_stack_get(NO);
    if (!st || st->count == 0u)
        return NULL;
    return st->items[st->count - 1u];
}

void UIGraphicsPushContext(CGContextRef context)
{
    if (!context)
        return;
    kui_ctx_stack_t *st = kui_ctx_stack_get(YES);
    if (!st || st->count >= kUiMaxCtxDepth)
        return;
    const kido_ui_cg_vtable_t *cg = kui_cg();
    uint8_t didRetain = 0u;
    if (cg->retainContext && cg->releaseContext) {
        context = cg->retainContext(context);
        didRetain = 1u;
    }
    st->items[st->count] = context;
    st->retained[st->count] = didRetain;
    st->count++;
}

void UIGraphicsPopContext(void)
{
    kui_ctx_stack_t *st = kui_ctx_stack_get(NO);
    if (!st || st->count == 0u)
        return;
    st->count--;
    CGContextRef ctx = st->items[st->count];
    uint8_t wasRetained = st->retained[st->count];
    st->items[st->count] = NULL;
    st->retained[st->count] = 0u;
    if (ctx && wasRetained) {
        const kido_ui_cg_vtable_t *cg = kui_cg();
        if (cg->releaseContext)
            cg->releaseContext(ctx);
    }
}

void UIRectFill(CGRect rect)
{
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (ctx && cg->ctxFillRect)
        cg->ctxFillRect(ctx, rect);
}

/* --- Minimal Clean-Room Spec-Compliant PNG Encoder (Stored Deflate + CRC32 + Adler32) --- */

static uint32_t kui_crc32(const uint8_t *buf, size_t len)
{
    uint32_t crc = 0xFFFFFFFFu;
    for (size_t i = 0; i < len; i++) {
        crc ^= (uint32_t)buf[i];
        for (int b = 0; b < 8; b++) {
            uint32_t mask = -(crc & 1u);
            crc = (crc >> 1) ^ (0xEDB88320u & mask);
        }
    }
    return ~crc;
}

static void kui_write_be32(uint8_t *dst, uint32_t v)
{
    dst[0] = (uint8_t)((v >> 24) & 0xFFu);
    dst[1] = (uint8_t)((v >> 16) & 0xFFu);
    dst[2] = (uint8_t)((v >> 8) & 0xFFu);
    dst[3] = (uint8_t)(v & 0xFFu);
}

static void kui_png_append_chunk(NSMutableData *out, const char type[4],
                                 const uint8_t *payload, uint32_t len)
{
    uint8_t hdr[8];
    kui_write_be32(hdr, len);
    memcpy(hdr + 4, type, 4);
    [out appendBytes:hdr length:8];
    if (len > 0u && payload)
        [out appendBytes:payload length:len];

    uint32_t crc = 0xFFFFFFFFu;
    for (int i = 0; i < 4; i++) {
        crc ^= (uint32_t)(uint8_t)type[i];
        for (int b = 0; b < 8; b++)
            crc = (crc >> 1) ^ (0xEDB88320u & -(crc & 1u));
    }
    if (len > 0u && payload) {
        for (uint32_t i = 0; i < len; i++) {
            crc ^= (uint32_t)payload[i];
            for (int b = 0; b < 8; b++)
                crc = (crc >> 1) ^ (0xEDB88320u & -(crc & 1u));
        }
    }
    (void)kui_crc32;
    uint8_t crcBuf[4];
    kui_write_be32(crcBuf, ~crc);
    [out appendBytes:crcBuf length:4];
}

static NSData *kui_encode_rgba_png(const uint8_t *rgba, uint32_t w, uint32_t h)
{
    if (!rgba || w == 0u || h == 0u || w > kUiMaxPngDim || h > kUiMaxPngDim)
        return nil;

    uint64_t rowBytes64 = 1ULL + (uint64_t)w * 4ULL;
    uint64_t rawLen64 = rowBytes64 * (uint64_t)h;
    if (rawLen64 > (64ULL * 1024ULL * 1024ULL))
        return nil;

    size_t rowBytes = (size_t)rowBytes64;
    size_t rawLen = (size_t)rawLen64;
    uint8_t *raw = (uint8_t *)malloc(rawLen);
    if (!raw)
        return nil;

    uint32_t s1 = 1u;
    uint32_t s2 = 0u;
    for (uint32_t y = 0u; y < h; y++) {
        uint8_t *dstRow = raw + (size_t)y * rowBytes;
        dstRow[0] = 0u; /* PNG filter type 0 (None) */
        memcpy(dstRow + 1, rgba + (size_t)y * (size_t)w * 4u, (size_t)w * 4u);
        for (size_t i = 0; i < rowBytes; i++) {
            s1 += dstRow[i];
            if (s1 >= 65521u) s1 -= 65521u;
            s2 += s1;
            if (s2 >= 65521u) s2 -= 65521u;
        }
    }

    size_t numBlocks = (rawLen + kUiZlibBlkMax - 1u) / kUiZlibBlkMax;
    if (numBlocks == 0u) numBlocks = 1u;
    size_t zlibCap = 2u + rawLen + numBlocks * 5u + 4u;
    uint8_t *zbuf = (uint8_t *)malloc(zlibCap);
    if (!zbuf) {
        free(raw);
        return nil;
    }

    size_t zpos = 0u;
    zbuf[zpos++] = 0x78u; /* zlib CMF: deflate 32K window */
    zbuf[zpos++] = 0x01u; /* zlib FLG: no dict, check bits */

    size_t off = 0u;
    while (off < rawLen) {
        size_t chunk = rawLen - off;
        if (chunk > kUiZlibBlkMax) chunk = kUiZlibBlkMax;
        uint8_t bfinal = (off + chunk >= rawLen) ? 1u : 0u;
        uint16_t len16 = (uint16_t)chunk;
        uint16_t nlen16 = (uint16_t)(~len16);
        zbuf[zpos++] = bfinal;
        zbuf[zpos++] = (uint8_t)(len16 & 0xFFu);
        zbuf[zpos++] = (uint8_t)((len16 >> 8) & 0xFFu);
        zbuf[zpos++] = (uint8_t)(nlen16 & 0xFFu);
        zbuf[zpos++] = (uint8_t)((nlen16 >> 8) & 0xFFu);
        memcpy(zbuf + zpos, raw + off, chunk);
        zpos += chunk;
        off += chunk;
    }
    uint32_t adler = (s2 << 16) | s1;
    kui_write_be32(zbuf + zpos, adler);
    zpos += 4u;
    free(raw);

    static const uint8_t kPngSig[8] = { 0x89u, 'P', 'N', 'G', 0x0Du, 0x0Au, 0x1Au, 0x0Au };
    NSMutableData *png = [NSMutableData dataWithCapacity:zpos + 64u];
    [png appendBytes:kPngSig length:8];

    uint8_t ihdr[13];
    kui_write_be32(ihdr + 0, w);
    kui_write_be32(ihdr + 4, h);
    ihdr[8] = 8u;  /* bit depth */
    ihdr[9] = 6u;  /* color type: RGBA */
    ihdr[10] = 0u; /* compression */
    ihdr[11] = 0u; /* filter */
    ihdr[12] = 0u; /* interlace */
    kui_png_append_chunk(png, "IHDR", ihdr, 13u);
    kui_png_append_chunk(png, "IDAT", zbuf, (uint32_t)zpos);
    kui_png_append_chunk(png, "IEND", NULL, 0u);
    free(zbuf);
    return png;
}

NSData *UIImagePNGRepresentation(UIImage *image)
{
    if (!image)
        return nil;
    return [image pngData];
}

/* --- UITraitCollection --- */

static pthread_key_t gKuiTraitKey;

static void kui_trait_tls_destroy(void *ptr)
{
    if (!ptr)
        return;
#if __has_feature(objc_arc)
    (void)CFBridgingRelease(ptr);
#else
    [(id)ptr release];
#endif
}

static void kui_trait_key_ensure(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pthread_key_create(&gKuiTraitKey, kui_trait_tls_destroy);
    });
}

@implementation UITraitCollection {
    UIUserInterfaceStyle _userInterfaceStyle;
    UIUserInterfaceIdiom _userInterfaceIdiom;
    CGFloat _displayScale;
    UIUserInterfaceSizeClass _horizontalSizeClass;
    UIUserInterfaceSizeClass _verticalSizeClass;
    UIContentSizeCategory _preferredContentSizeCategory;
}

@synthesize userInterfaceStyle = _userInterfaceStyle;
@synthesize userInterfaceIdiom = _userInterfaceIdiom;
@synthesize displayScale = _displayScale;
@synthesize horizontalSizeClass = _horizontalSizeClass;
@synthesize verticalSizeClass = _verticalSizeClass;
@synthesize preferredContentSizeCategory = _preferredContentSizeCategory;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _userInterfaceStyle = UIUserInterfaceStyleDark;
        _userInterfaceIdiom = UIUserInterfaceIdiomMac;
        _displayScale = 2.0;
        _horizontalSizeClass = UIUserInterfaceSizeClassRegular;
        _verticalSizeClass = UIUserInterfaceSizeClassRegular;
        _preferredContentSizeCategory = KUI_COPY(UIContentSizeCategoryLarge);
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_preferredContentSizeCategory);
    KUI_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    UITraitCollection *c = [[[self class] allocWithZone:zone] init];
    if (c) {
        c->_userInterfaceStyle = _userInterfaceStyle;
        c->_userInterfaceIdiom = _userInterfaceIdiom;
        c->_displayScale = _displayScale;
        c->_horizontalSizeClass = _horizontalSizeClass;
        c->_verticalSizeClass = _verticalSizeClass;
        UIContentSizeCategory nextCat = KUI_COPY(_preferredContentSizeCategory);
        UIContentSizeCategory oldCat = c->_preferredContentSizeCategory;
        c->_preferredContentSizeCategory = nextCat;
        KUI_RELEASE(oldCat);
    }
    return c;
}

+ (UITraitCollection *)kidoDefaultTraitCollection
{
    static UITraitCollection *sDef = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sDef = [[UITraitCollection alloc] init];
    });
    return sDef;
}

+ (UITraitCollection *)currentTraitCollection
{
    kui_trait_key_ensure();
    void *ptr = pthread_getspecific(gKuiTraitKey);
    if (ptr) {
#if __has_feature(objc_arc)
        return (__bridge UITraitCollection *)ptr;
#else
        return (UITraitCollection *)ptr;
#endif
    }
    return [self kidoDefaultTraitCollection];
}

+ (void)setCurrentTraitCollection:(UITraitCollection *)traitCollection
{
    kui_trait_key_ensure();
    void *prev = pthread_getspecific(gKuiTraitKey);
    void *next = NULL;
    if (traitCollection) {
#if __has_feature(objc_arc)
        next = (void *)CFBridgingRetain(traitCollection);
#else
        next = (void *)[traitCollection retain];
#endif
    }
    pthread_setspecific(gKuiTraitKey, next);
    if (prev) {
#if __has_feature(objc_arc)
        (void)CFBridgingRelease(prev);
#else
        [(id)prev release];
#endif
    }
}

+ (UITraitCollection *)traitCollectionWithUserInterfaceStyle:(UIUserInterfaceStyle)style
{
    UITraitCollection *tc = KUI_AUTORELEASE([[UITraitCollection alloc] init]);
    tc->_userInterfaceStyle = style;
    return tc;
}

+ (UITraitCollection *)traitCollectionWithDisplayScale:(CGFloat)scale
{
    UITraitCollection *tc = KUI_AUTORELEASE([[UITraitCollection alloc] init]);
    tc->_displayScale = (isfinite((double)scale) && scale > 0.0) ? scale : 1.0;
    return tc;
}

+ (UITraitCollection *)traitCollectionWithUserInterfaceIdiom:(UIUserInterfaceIdiom)idiom
{
    UITraitCollection *tc = KUI_AUTORELEASE([[UITraitCollection alloc] init]);
    tc->_userInterfaceIdiom = idiom;
    return tc;
}

+ (UITraitCollection *)traitCollectionWithPreferredContentSizeCategory:(UIContentSizeCategory)category
{
    UITraitCollection *tc = KUI_AUTORELEASE([[UITraitCollection alloc] init]);
    UIContentSizeCategory nextCat = KUI_COPY(category ?: UIContentSizeCategoryLarge);
    UIContentSizeCategory oldCat = tc->_preferredContentSizeCategory;
    tc->_preferredContentSizeCategory = nextCat;
    KUI_RELEASE(oldCat);
    return tc;
}

+ (UITraitCollection *)traitCollectionWithTraitsFromCollections:(NSArray *)traitCollections
{
    UITraitCollection *out = KUI_AUTORELEASE([[UITraitCollection alloc] init]);
    for (UITraitCollection *tc in traitCollections) {
        if (![tc isKindOfClass:[UITraitCollection class]]) continue;
        if (tc->_userInterfaceStyle != UIUserInterfaceStyleUnspecified)
            out->_userInterfaceStyle = tc->_userInterfaceStyle;
        if (tc->_userInterfaceIdiom != UIUserInterfaceIdiomUnspecified)
            out->_userInterfaceIdiom = tc->_userInterfaceIdiom;
        if (tc->_displayScale > 0.0)
            out->_displayScale = tc->_displayScale;
        if (tc->_horizontalSizeClass != UIUserInterfaceSizeClassUnspecified)
            out->_horizontalSizeClass = tc->_horizontalSizeClass;
        if (tc->_verticalSizeClass != UIUserInterfaceSizeClassUnspecified)
            out->_verticalSizeClass = tc->_verticalSizeClass;
        if (tc->_preferredContentSizeCategory.length > 0u) {
            UIContentSizeCategory nextCat = KUI_COPY(tc->_preferredContentSizeCategory);
            UIContentSizeCategory oldCat = out->_preferredContentSizeCategory;
            out->_preferredContentSizeCategory = nextCat;
            KUI_RELEASE(oldCat);
        }
    }
    return out;
}

- (BOOL)hasDifferentColorAppearanceComparedToTraitCollection:(UITraitCollection *)traitCollection
{
    if (!traitCollection)
        return YES;
    return _userInterfaceStyle != traitCollection->_userInterfaceStyle;
}

- (void)performAsCurrentTraitCollection:(void (^)(void))actions
{
    if (!actions) return;
    UITraitCollection *prev = KUI_RETAIN([UITraitCollection currentTraitCollection]);
    [UITraitCollection setCurrentTraitCollection:self];
    @try {
        actions();
    } @finally {
        [UITraitCollection setCurrentTraitCollection:prev];
        KUI_RELEASE(prev);
    }
}

@end

/* --- UIColor --- */

@implementation UIColor {
    CGFloat _r;
    CGFloat _g;
    CGFloat _b;
    CGFloat _a;
    CGColorRef _cgColor;
    UIColor *(^_dynamicProvider)(UITraitCollection *);
}

static CGFloat kui_clamp01(CGFloat v)
{
    if (!isfinite((double)v)) return 0.0;
    if (v < 0.0) return 0.0;
    if (v > 1.0) return 1.0;
    return v;
}

- (instancetype)initWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha
{
    self = [super init];
    if (self) {
        _r = kui_clamp01(red);
        _g = kui_clamp01(green);
        _b = kui_clamp01(blue);
        _a = kui_clamp01(alpha);
    }
    return self;
}

- (instancetype)initWithWhite:(CGFloat)white alpha:(CGFloat)alpha
{
    CGFloat w = kui_clamp01(white);
    return [self initWithRed:w green:w blue:w alpha:alpha];
}

- (instancetype)initWithCGColor:(CGColorRef)cgColor
{
    CGFloat r = 0.0, g = 0.0, b = 0.0, a = 1.0;
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (cgColor && cg->colorGetComponents && cg->colorGetNumComponents) {
        size_t n = cg->colorGetNumComponents(cgColor);
        const CGFloat *comps = cg->colorGetComponents(cgColor);
        if (comps) {
            if (n >= 4u) {
                r = comps[0]; g = comps[1]; b = comps[2]; a = comps[3];
            } else if (n == 2u) {
                r = g = b = comps[0]; a = comps[1];
            }
        }
    }
    self = [self initWithRed:r green:g blue:b alpha:a];
    if (self && cgColor && cg->retainColor) {
        _cgColor = cg->retainColor(cgColor);
    }
    return self;
}

- (void)dealloc
{
    if (_cgColor) {
        const kido_ui_cg_vtable_t *cg = kui_cg();
        if (cg->releaseColor)
            cg->releaseColor(_cgColor);
        _cgColor = NULL;
    }
    KUI_RELEASE(_dynamicProvider);
    KUI_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    (void)zone;
    return KUI_RETAIN(self);
}

+ (UIColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha
{
    return KUI_AUTORELEASE([[self alloc] initWithRed:red green:green blue:blue alpha:alpha]);
}

+ (UIColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha
{
    return KUI_AUTORELEASE([[self alloc] initWithWhite:white alpha:alpha]);
}

+ (UIColor *)colorWithHue:(CGFloat)h saturation:(CGFloat)s brightness:(CGFloat)v alpha:(CGFloat)alpha
{
    CGFloat ch = fmod(isfinite((double)h) ? h : 0.0, 1.0);
    if (ch < 0.0) ch += 1.0;
    CGFloat cs = kui_clamp01(s);
    CGFloat cv = kui_clamp01(v);
    CGFloat c = cv * cs;
    CGFloat x = c * (1.0 - fabs(fmod(ch * 6.0, 2.0) - 1.0));
    CGFloat m = cv - c;
    CGFloat r = 0.0, g = 0.0, b = 0.0;
    int sec = (int)(ch * 6.0);
    switch (sec) {
    case 0: r = c; g = x; b = 0; break;
    case 1: r = x; g = c; b = 0; break;
    case 2: r = 0; g = c; b = x; break;
    case 3: r = 0; g = x; b = c; break;
    case 4: r = x; g = 0; b = c; break;
    default: r = c; g = 0; b = x; break;
    }
    return [self colorWithRed:r + m green:g + m blue:b + m alpha:alpha];
}

+ (UIColor *)colorWithCGColor:(CGColorRef)cgColor
{
    return KUI_AUTORELEASE([[self alloc] initWithCGColor:cgColor]);
}

- (instancetype)initWithDynamicProvider:(UIColor *(^)(UITraitCollection *))dynamicProvider
{
    self = [self initWithRed:0.0 green:0.0 blue:0.0 alpha:1.0];
    if (self && dynamicProvider) {
        _dynamicProvider = KUI_COPY(dynamicProvider);
        UIColor *resolved = dynamicProvider([UITraitCollection currentTraitCollection]);
        if (resolved) {
            _r = resolved->_r;
            _g = resolved->_g;
            _b = resolved->_b;
            _a = resolved->_a;
        }
    }
    return self;
}

+ (UIColor *)colorWithDynamicProvider:(UIColor *(^)(UITraitCollection *))dynamicProvider
{
    return KUI_AUTORELEASE([[self alloc] initWithDynamicProvider:dynamicProvider]);
}

/* Clean-room BOMStore/CAR named color lookup (Assets.car FACETKEYS + RENDITIONS COLR). */
static uint32_t kui_read_be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static uint16_t kui_read_be16(const uint8_t *p)
{
    return (uint16_t)(((uint16_t)p[0] << 8) | (uint16_t)p[1]);
}

static uint16_t kui_read_le16(const uint8_t *p)
{
    return (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8));
}

static uint32_t kui_read_le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

typedef struct kui_bom_ctx {
    const uint8_t *data;
    size_t len;
    uint32_t idxOff;
    uint32_t tblCount;
} kui_bom_ctx_t;

static BOOL kui_bom_block(const kui_bom_ctx_t *ctx, uint32_t blkIdx, const uint8_t **outPtr, uint32_t *outLen)
{
    if (!ctx || blkIdx >= ctx->tblCount) return NO;
    uint64_t entryOff = (uint64_t)ctx->idxOff + 4ULL + (uint64_t)blkIdx * 8ULL;
    if (entryOff + 8ULL > (uint64_t)ctx->len) return NO;
    uint32_t off = kui_read_be32(ctx->data + entryOff);
    uint32_t blen = kui_read_be32(ctx->data + entryOff + 4u);
    if ((uint64_t)off + (uint64_t)blen > (uint64_t)ctx->len) return NO;
    *outPtr = ctx->data + off;
    *outLen = blen;
    return YES;
}

typedef BOOL (*kui_bom_kv_cb)(const uint8_t *k, uint32_t klen, const uint8_t *v, uint32_t vlen, void *ud);

enum {
    kUiBomMaxNodes    = 65536u,
    kUiBomMaxEntries  = 262144u,
    kUiCarMinBytes    = 32u,
    kUiCarMaxBytes    = 32u * 1024u * 1024u,
};

static BOOL kui_bom_walk_node(const kui_bom_ctx_t *ctx, uint32_t nodeBlk, uint32_t depth,
                              uint32_t *nodeBudget, uint32_t *entryBudget, kui_bom_kv_cb cb, void *ud)
{
    if (depth > 16u || !nodeBudget || *nodeBudget == 0u || !entryBudget || *entryBudget == 0u) return NO;
    (*nodeBudget)--;
    const uint8_t *nb = NULL;
    uint32_t nlen = 0u;
    if (!kui_bom_block(ctx, nodeBlk, &nb, &nlen) || nlen < 12u) return NO;
    uint16_t isLeaf = kui_read_be16(nb + 0);
    uint16_t count = kui_read_be16(nb + 2);
    if (12ULL + (uint64_t)count * 8ULL > (uint64_t)nlen) return NO;
    for (uint16_t i = 0u; i < count; i++) {
        if (*nodeBudget == 0u || *entryBudget == 0u) return NO;
        uint32_t vIdx = kui_read_be32(nb + 12u + (uint32_t)i * 8u);
        uint32_t kIdx = kui_read_be32(nb + 16u + (uint32_t)i * 8u);
        if (isLeaf) {
            (*entryBudget)--;
            const uint8_t *kp = NULL, *vp = NULL;
            uint32_t kl = 0u, vl = 0u;
            if (kui_bom_block(ctx, kIdx, &kp, &kl) && kui_bom_block(ctx, vIdx, &vp, &vl)) {
                if (cb(kp, kl, vp, vl, ud))
                    return YES;
            }
        } else {
            if (kui_bom_walk_node(ctx, vIdx, depth + 1u, nodeBudget, entryBudget, cb, ud))
                return YES;
        }
    }
    return NO;
}

static BOOL kui_bom_walk_tree(const kui_bom_ctx_t *ctx, uint32_t treeBlk,
                              uint32_t *nodeBudget, uint32_t *entryBudget, kui_bom_kv_cb cb, void *ud)
{
    if (!nodeBudget || *nodeBudget == 0u || !entryBudget || *entryBudget == 0u) return NO;
    const uint8_t *tb = NULL;
    uint32_t tlen = 0u;
    if (!kui_bom_block(ctx, treeBlk, &tb, &tlen) || tlen < 20u) return NO;
    if (memcmp(tb, "tree", 4) != 0) return NO;
    uint32_t rootBlk = kui_read_be32(tb + 8);
    return kui_bom_walk_node(ctx, rootBlk, 0u, nodeBudget, entryBudget, cb, ud);
}

typedef struct kui_car_facet_q {
    const char *name;
    size_t nameLen;
    BOOL found;
    uint16_t nameId;
} kui_car_facet_q_t;

static BOOL kui_car_facet_cb(const uint8_t *k, uint32_t klen, const uint8_t *v, uint32_t vlen, void *ud)
{
    kui_car_facet_q_t *q = (kui_car_facet_q_t *)ud;
    if (klen != q->nameLen || memcmp(k, q->name, klen) != 0)
        return NO;
    if (vlen < 6u) return NO;
    uint16_t n = kui_read_le16(v + 4);
    if (6ULL + (uint64_t)n * 4ULL > (uint64_t)vlen) return NO;
    for (uint16_t i = 0u; i < n; i++) {
        uint16_t attr = kui_read_le16(v + 6u + (uint32_t)i * 4u);
        uint16_t val = kui_read_le16(v + 8u + (uint32_t)i * 4u);
        if (attr == 17u) { /* kCRThemeIdentifierName */
            q->nameId = val;
            q->found = YES;
            return YES;
        }
    }
    return NO;
}

typedef struct kui_car_rend_q {
    uint16_t nameId;
    int idPos;
    int appearPos;
    BOOL preferDark;
    BOOL hasLight;
    BOOL hasDark;
    double lightRGBA[4];
    double darkRGBA[4];
} kui_car_rend_q_t;

static BOOL kui_car_rend_cb(const uint8_t *k, uint32_t klen, const uint8_t *v, uint32_t vlen, void *ud)
{
    kui_car_rend_q_t *q = (kui_car_rend_q_t *)ud;
    if (vlen < 168u || memcmp(v, "ISTC", 4) != 0)
        return NO;
    if (q->idPos < 0 || (uint32_t)(q->idPos + 1) * 2u > klen)
        return NO;
    uint16_t kid = kui_read_le16(k + (uint32_t)q->idPos * 2u);
    if (kid != q->nameId)
        return NO;
    uint16_t appear = 0u;
    if (q->appearPos >= 0 && (uint32_t)(q->appearPos + 1) * 2u <= klen)
        appear = kui_read_le16(k + (uint32_t)q->appearPos * 2u);
    /* Scan rendition payload for COLR ("RLOC") block (min 16B header + 3 * 8B = 40B). */
    for (uint32_t off = 164u; off + 40u <= vlen; off += 4u) {
        if (memcmp(v + off, "RLOC", 4) == 0) {
            uint32_t ncomp = kui_read_le32(v + off + 12u);
            if (ncomp >= 3u && ncomp <= 4u && off + 16u + ncomp * 8u <= vlen) {
                double rgba[4] = { 0.0, 0.0, 0.0, 1.0 };
                for (uint32_t c = 0u; c < ncomp; c++) {
                    double dv = 0.0;
                    memcpy(&dv, v + off + 16u + c * 8u, sizeof(double));
                    rgba[c] = isfinite(dv) ? dv : 0.0;
                }
                if (appear != 0u) {
                    memcpy(q->darkRGBA, rgba, sizeof(rgba));
                    q->hasDark = YES;
                } else {
                    memcpy(q->lightRGBA, rgba, sizeof(rgba));
                    q->hasLight = YES;
                }
            }
            break;
        }
    }
    return NO;
}

static uint8_t *kui_read_regular_car_file(const char *path, size_t *outLen)
{
    if (!path || path[0] == '\0' || !outLen) return NULL;
    int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) ||
        st.st_size < (off_t)kUiCarMinBytes || st.st_size > (off_t)kUiCarMaxBytes) {
        close(fd);
        return NULL;
    }
    size_t want = (size_t)st.st_size;
    uint8_t *buf = (uint8_t *)malloc(want);
    if (!buf) {
        close(fd);
        return NULL;
    }
    size_t got = 0u;
    while (got < want) {
        ssize_t n = read(fd, buf + got, want - got);
        if (n < 0) {
            if (errno == EINTR) continue;
            free(buf);
            close(fd);
            return NULL;
        }
        if (n == 0) break;
        got += (size_t)n;
    }
    close(fd);
    if (got < kUiCarMinBytes) {
        free(buf);
        return NULL;
    }
    *outLen = got;
    return buf;
}

UIColor *KidoUILookupCarColorAtPath(NSString *name, NSString *carPath)
{
    if (name.length == 0u || carPath.length == 0u) return nil;
    size_t len = 0u;
    uint8_t *buf = kui_read_regular_car_file([carPath fileSystemRepresentation], &len);
    if (!buf) return nil;

    const uint8_t *bytes = buf;
    if (memcmp(bytes, "BOMStore", 8) != 0) {
        free(buf);
        return nil;
    }
    uint32_t idxOff = kui_read_be32(bytes + 16);
    uint32_t varsOff = kui_read_be32(bytes + 24);
    if ((uint64_t)idxOff + 4ULL > (uint64_t)len || (uint64_t)varsOff + 4ULL > (uint64_t)len) {
        free(buf);
        return nil;
    }

    kui_bom_ctx_t ctx;
    ctx.data = bytes;
    ctx.len = len;
    ctx.idxOff = idxOff;
    ctx.tblCount = kui_read_be32(bytes + idxOff);

    uint32_t nvars = kui_read_be32(bytes + varsOff);
    size_t p = (size_t)varsOff + 4u;
    uint32_t fkBlk = 0u, rendBlk = 0u, kfBlk = 0u;
    BOOL hasFk = NO, hasRend = NO, hasKf = NO;
    for (uint32_t i = 0u; i < nvars && p + 5u <= len; i++) {
        uint32_t bi = kui_read_be32(bytes + p);
        uint8_t slen = bytes[p + 4u];
        if (p + 5u + (size_t)slen > len) break;
        const char *vn = (const char *)(bytes + p + 5u);
        if (slen == 9u && memcmp(vn, "FACETKEYS", 9) == 0) { fkBlk = bi; hasFk = YES; }
        else if (slen == 10u && memcmp(vn, "RENDITIONS", 10) == 0) { rendBlk = bi; hasRend = YES; }
        else if (slen == 9u && memcmp(vn, "KEYFORMAT", 9) == 0) { kfBlk = bi; hasKf = YES; }
        p += 5u + (size_t)slen;
    }
    if (!hasFk || !hasRend || !hasKf) {
        free(buf);
        return nil;
    }

    const uint8_t *kfb = NULL;
    uint32_t kflen = 0u;
    if (!kui_bom_block(&ctx, kfBlk, &kfb, &kflen) || kflen < 12u) {
        free(buf);
        return nil;
    }
    uint32_t kfCount = kui_read_le32(kfb + 8u);
    if (12ULL + (uint64_t)kfCount * 4ULL > (uint64_t)kflen) {
        free(buf);
        return nil;
    }
    int idPos = -1, appearPos = -1;
    for (uint32_t i = 0u; i < kfCount; i++) {
        uint32_t attr = kui_read_le32(kfb + 12u + i * 4u);
        if (attr == 17u) idPos = (int)i;
        else if (attr == 7u) appearPos = (int)i;
    }
    if (idPos < 0) {
        free(buf);
        return nil;
    }

    const char *utf8 = name.UTF8String;
    if (!utf8) {
        free(buf);
        return nil;
    }
    kui_car_facet_q_t fq;
    memset(&fq, 0, sizeof(fq));
    fq.name = utf8;
    fq.nameLen = strlen(utf8);
    uint32_t budget = kUiBomMaxNodes;
    uint32_t entryBudget = kUiBomMaxEntries;
    kui_bom_walk_tree(&ctx, fkBlk, &budget, &entryBudget, kui_car_facet_cb, &fq);
    if (!fq.found) {
        free(buf);
        return nil;
    }

    kui_car_rend_q_t rq;
    memset(&rq, 0, sizeof(rq));
    rq.nameId = fq.nameId;
    rq.idPos = idPos;
    rq.appearPos = appearPos;
    budget = kUiBomMaxNodes;
    entryBudget = kUiBomMaxEntries;
    kui_bom_walk_tree(&ctx, rendBlk, &budget, &entryBudget, kui_car_rend_cb, &rq);
    free(buf);

    if (!rq.hasLight && !rq.hasDark)
        return nil;
    if (rq.hasLight && rq.hasDark) {
        double lr = rq.lightRGBA[0], lg = rq.lightRGBA[1], lb = rq.lightRGBA[2], la = rq.lightRGBA[3];
        double dr = rq.darkRGBA[0], dg = rq.darkRGBA[1], db = rq.darkRGBA[2], da = rq.darkRGBA[3];
        return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            if (tc && tc.userInterfaceStyle == UIUserInterfaceStyleDark)
                return [UIColor colorWithRed:(CGFloat)dr green:(CGFloat)dg blue:(CGFloat)db alpha:(CGFloat)da];
            return [UIColor colorWithRed:(CGFloat)lr green:(CGFloat)lg blue:(CGFloat)lb alpha:(CGFloat)la];
        }];
    }
    const double *c = rq.hasDark ? rq.darkRGBA : rq.lightRGBA;
    return [UIColor colorWithRed:(CGFloat)c[0] green:(CGFloat)c[1] blue:(CGFloat)c[2] alpha:(CGFloat)c[3]];
}

static UIColor *kui_lookup_car_color(NSString *name, NSBundle *bundle)
{
    if (name.length == 0u) return nil;
    NSBundle *b = bundle ?: [NSBundle mainBundle];
    NSString *carPath = [b pathForResource:@"Assets" ofType:@"car"];
    if (carPath.length == 0u) return nil;
    return KidoUILookupCarColorAtPath(name, carPath);
}

+ (UIColor *)colorNamed:(NSString *)name
{
    return [self colorNamed:name inBundle:nil compatibleWithTraitCollection:nil];
}

+ (UIColor *)colorNamed:(NSString *)name
               inBundle:(NSBundle *)bundle
compatibleWithTraitCollection:(UITraitCollection *)traitCollection
{
    if (name.length == 0u)
        return nil;
    UIColor *carCol = kui_lookup_car_color(name, bundle);
    if (carCol)
        return traitCollection ? [carCol resolvedColorWithTraitCollection:traitCollection] : carCol;
    if ([name isEqualToString:@"AccentColor"] || [name isEqualToString:@"accentColor"])
        return [self tintColor];
    if ([name isEqualToString:@"label"] || [name isEqualToString:@"labelColor"])
        return [self labelColor];
    if ([name isEqualToString:@"systemBackground"] || [name isEqualToString:@"systemBackgroundColor"])
        return [self systemBackgroundColor];
    if ([name isEqualToString:@"systemBlue"]) return [self systemBlueColor];
    if ([name isEqualToString:@"systemRed"]) return [self systemRedColor];
    if ([name isEqualToString:@"systemGreen"]) return [self systemGreenColor];
    if ([name isEqualToString:@"systemOrange"]) return [self systemOrangeColor];
    if ([name isEqualToString:@"systemYellow"]) return [self systemYellowColor];
    if ([name isEqualToString:@"systemGray"]) return [self systemGrayColor];
    return nil;
}

- (UIColor *)resolvedColorWithTraitCollection:(UITraitCollection *)traitCollection
{
    if (_dynamicProvider) {
        UIColor *res = _dynamicProvider(traitCollection ?: [UITraitCollection currentTraitCollection]);
        if (res) return res;
    }
    return self;
}

- (UIColor *)colorWithAlphaComponent:(CGFloat)alpha
{
    UIColor *res = [self resolvedColorWithTraitCollection:[UITraitCollection currentTraitCollection]];
    return [UIColor colorWithRed:res->_r green:res->_g blue:res->_b alpha:alpha];
}

- (BOOL)getRed:(CGFloat *)red green:(CGFloat *)green blue:(CGFloat *)blue alpha:(CGFloat *)alpha
{
    UIColor *res = [self resolvedColorWithTraitCollection:[UITraitCollection currentTraitCollection]];
    if (red) *red = res->_r;
    if (green) *green = res->_g;
    if (blue) *blue = res->_b;
    if (alpha) *alpha = res->_a;
    return YES;
}

- (BOOL)getWhite:(CGFloat *)white alpha:(CGFloat *)alpha
{
    UIColor *res = [self resolvedColorWithTraitCollection:[UITraitCollection currentTraitCollection]];
    if (white) *white = 0.2126 * res->_r + 0.7152 * res->_g + 0.0722 * res->_b;
    if (alpha) *alpha = res->_a;
    return YES;
}

static pthread_mutex_t gKuiColorLock = PTHREAD_MUTEX_INITIALIZER;

- (CGColorRef)CGColor
{
    if (_dynamicProvider) {
        UIColor *res = [self resolvedColorWithTraitCollection:[UITraitCollection currentTraitCollection]];
        if (res != self)
            return res.CGColor;
    }
    pthread_mutex_lock(&gKuiColorLock);
    CGColorRef cached = _cgColor;
    pthread_mutex_unlock(&gKuiColorLock);
    if (cached)
        return cached;

    CGColorRef created = NULL;
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (cg->createDeviceRGB && cg->createColor && cg->releaseColorSpace) {
        CGColorSpaceRef cs = cg->createDeviceRGB();
        if (cs) {
            CGFloat comps[4] = { _r, _g, _b, _a };
            created = cg->createColor(cs, comps);
            cg->releaseColorSpace(cs);
        }
    }
    if (!created)
        return NULL;

    CGColorRef toRelease = NULL;
    pthread_mutex_lock(&gKuiColorLock);
    if (!_cgColor) {
        _cgColor = created;
        cached = created;
    } else {
        cached = _cgColor;
        toRelease = created;
    }
    pthread_mutex_unlock(&gKuiColorLock);
    if (toRelease && cg->releaseColor)
        cg->releaseColor(toRelease);
    return cached;
}

- (void)setFill
{
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (ctx && cg->ctxSetRGBFill) {
        CGFloat r = 0, g = 0, b = 0, a = 1;
        [self getRed:&r green:&g blue:&b alpha:&a];
        cg->ctxSetRGBFill(ctx, r, g, b, a);
    }
}

- (void)setStroke
{
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (ctx && cg->ctxSetRGBStroke) {
        CGFloat r = 0, g = 0, b = 0, a = 1;
        [self getRed:&r green:&g blue:&b alpha:&a];
        cg->ctxSetRGBStroke(ctx, r, g, b, a);
    }
}

- (void)set
{
    [self setFill];
    [self setStroke];
}

+ (UIColor *)blackColor     { return [self colorWithRed:0.0 green:0.0 blue:0.0 alpha:1.0]; }
+ (UIColor *)whiteColor     { return [self colorWithRed:1.0 green:1.0 blue:1.0 alpha:1.0]; }
+ (UIColor *)clearColor     { return [self colorWithRed:0.0 green:0.0 blue:0.0 alpha:0.0]; }
+ (UIColor *)redColor       { return [self colorWithRed:1.0 green:0.0 blue:0.0 alpha:1.0]; }
+ (UIColor *)greenColor     { return [self colorWithRed:0.0 green:1.0 blue:0.0 alpha:1.0]; }
+ (UIColor *)blueColor      { return [self colorWithRed:0.0 green:0.0 blue:1.0 alpha:1.0]; }
+ (UIColor *)grayColor      { return [self colorWithRed:0.5 green:0.5 blue:0.5 alpha:1.0]; }
+ (UIColor *)darkGrayColor  { return [self colorWithRed:0.333 green:0.333 blue:0.333 alpha:1.0]; }
+ (UIColor *)lightGrayColor { return [self colorWithRed:0.667 green:0.667 blue:0.667 alpha:1.0]; }
+ (UIColor *)cyanColor      { return [self colorWithRed:0.0 green:1.0 blue:1.0 alpha:1.0]; }
+ (UIColor *)yellowColor    { return [self colorWithRed:1.0 green:1.0 blue:0.0 alpha:1.0]; }
+ (UIColor *)magentaColor   { return [self colorWithRed:1.0 green:0.0 blue:1.0 alpha:1.0]; }
+ (UIColor *)orangeColor    { return [self colorWithRed:1.0 green:0.5 blue:0.0 alpha:1.0]; }
+ (UIColor *)purpleColor    { return [self colorWithRed:0.5 green:0.0 blue:0.5 alpha:1.0]; }
+ (UIColor *)brownColor     { return [self colorWithRed:0.6 green:0.4 blue:0.2 alpha:1.0]; }

+ (UIColor *)systemBackgroundColor
{
    return [self colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return (tc.userInterfaceStyle == UIUserInterfaceStyleLight)
                   ? [UIColor colorWithRed:1.0 green:1.0 blue:1.0 alpha:1.0]
                   : [UIColor colorWithRed:0.11 green:0.11 blue:0.12 alpha:1.0];
    }];
}

+ (UIColor *)secondarySystemBackgroundColor
{
    return [self colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return (tc.userInterfaceStyle == UIUserInterfaceStyleLight)
                   ? [UIColor colorWithRed:0.95 green:0.95 blue:0.97 alpha:1.0]
                   : [UIColor colorWithRed:0.16 green:0.16 blue:0.18 alpha:1.0];
    }];
}

+ (UIColor *)tertiarySystemBackgroundColor
{
    return [self colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return (tc.userInterfaceStyle == UIUserInterfaceStyleLight)
                   ? [UIColor colorWithRed:0.91 green:0.91 blue:0.94 alpha:1.0]
                   : [UIColor colorWithRed:0.20 green:0.20 blue:0.22 alpha:1.0];
    }];
}

+ (UIColor *)labelColor
{
    return [self colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return (tc.userInterfaceStyle == UIUserInterfaceStyleLight)
                   ? [UIColor colorWithRed:0.0 green:0.0 blue:0.0 alpha:1.0]
                   : [UIColor colorWithRed:1.0 green:1.0 blue:1.0 alpha:1.0];
    }];
}

+ (UIColor *)secondaryLabelColor
{
    return [self colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return (tc.userInterfaceStyle == UIUserInterfaceStyleLight)
                   ? [UIColor colorWithRed:0.235 green:0.235 blue:0.263 alpha:0.6]
                   : [UIColor colorWithRed:0.922 green:0.922 blue:0.961 alpha:0.6];
    }];
}

+ (UIColor *)tertiaryLabelColor
{
    return [self colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return (tc.userInterfaceStyle == UIUserInterfaceStyleLight)
                   ? [UIColor colorWithRed:0.235 green:0.235 blue:0.263 alpha:0.3]
                   : [UIColor colorWithRed:0.922 green:0.922 blue:0.961 alpha:0.3];
    }];
}

+ (UIColor *)placeholderTextColor
{
    return [self colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return (tc.userInterfaceStyle == UIUserInterfaceStyleLight)
                   ? [UIColor colorWithRed:0.235 green:0.235 blue:0.263 alpha:0.3]
                   : [UIColor colorWithRed:0.922 green:0.922 blue:0.961 alpha:0.3];
    }];
}

+ (UIColor *)systemGroupedBackgroundColor
{
    return [self colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return (tc.userInterfaceStyle == UIUserInterfaceStyleLight)
                   ? [UIColor colorWithRed:0.95 green:0.95 blue:0.97 alpha:1.0]
                   : [UIColor colorWithRed:0.08 green:0.08 blue:0.09 alpha:1.0];
    }];
}

+ (UIColor *)secondarySystemGroupedBackgroundColor
{
    return [self colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return (tc.userInterfaceStyle == UIUserInterfaceStyleLight)
                   ? [UIColor colorWithRed:1.0 green:1.0 blue:1.0 alpha:1.0]
                   : [UIColor colorWithRed:0.14 green:0.14 blue:0.16 alpha:1.0];
    }];
}

+ (UIColor *)tertiarySystemGroupedBackgroundColor
{
    return [self colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return (tc.userInterfaceStyle == UIUserInterfaceStyleLight)
                   ? [UIColor colorWithRed:0.95 green:0.95 blue:0.97 alpha:1.0]
                   : [UIColor colorWithRed:0.19 green:0.19 blue:0.21 alpha:1.0];
    }];
}

+ (UIColor *)systemFillColor
{
    return [self colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return (tc.userInterfaceStyle == UIUserInterfaceStyleLight)
                   ? [UIColor colorWithRed:0.47 green:0.47 blue:0.50 alpha:0.20]
                   : [UIColor colorWithRed:0.47 green:0.47 blue:0.50 alpha:0.36];
    }];
}

+ (UIColor *)secondarySystemFillColor
{
    return [self colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return (tc.userInterfaceStyle == UIUserInterfaceStyleLight)
                   ? [UIColor colorWithRed:0.47 green:0.47 blue:0.50 alpha:0.16]
                   : [UIColor colorWithRed:0.47 green:0.47 blue:0.50 alpha:0.32];
    }];
}

+ (UIColor *)tertiarySystemFillColor
{
    return [self colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return (tc.userInterfaceStyle == UIUserInterfaceStyleLight)
                   ? [UIColor colorWithRed:0.46 green:0.46 blue:0.50 alpha:0.12]
                   : [UIColor colorWithRed:0.46 green:0.46 blue:0.50 alpha:0.24];
    }];
}

+ (UIColor *)quaternarySystemFillColor
{
    return [self colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return (tc.userInterfaceStyle == UIUserInterfaceStyleLight)
                   ? [UIColor colorWithRed:0.45 green:0.45 blue:0.50 alpha:0.08]
                   : [UIColor colorWithRed:0.45 green:0.45 blue:0.50 alpha:0.18];
    }];
}

+ (UIColor *)separatorColor   { return [self colorWithRed:0.5 green:0.5 blue:0.55 alpha:0.35]; }
+ (UIColor *)tintColor        { return [self systemBlueColor]; }
+ (UIColor *)systemBlueColor  { return [self colorWithRed:0.04 green:0.52 blue:1.0 alpha:1.0]; }
+ (UIColor *)systemRedColor   { return [self colorWithRed:1.0 green:0.27 blue:0.23 alpha:1.0]; }
+ (UIColor *)systemGreenColor { return [self colorWithRed:0.19 green:0.82 blue:0.35 alpha:1.0]; }
+ (UIColor *)systemOrangeColor { return [self colorWithRed:1.0 green:0.62 blue:0.04 alpha:1.0]; }
+ (UIColor *)systemYellowColor { return [self colorWithRed:1.0 green:0.84 blue:0.04 alpha:1.0]; }
+ (UIColor *)systemGrayColor  { return [self colorWithRed:0.56 green:0.56 blue:0.58 alpha:1.0]; }

@end

/* --- UIBezierPath --- */

@implementation UIBezierPath {
    CGMutablePathRef _path;
    CGFloat _lineWidth;
    CGFloat _miterLimit;
    BOOL _usesEvenOddFillRule;
    BOOL _hasPoints;
    CGPoint _currentPoint;
    CGRect _fallbackBounds;
}

@synthesize lineWidth = _lineWidth;
@synthesize miterLimit = _miterLimit;
@synthesize usesEvenOddFillRule = _usesEvenOddFillRule;
@synthesize currentPoint = _currentPoint;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _lineWidth = 1.0;
        _miterLimit = 10.0;
        const kido_ui_cg_vtable_t *cg = kui_cg();
        if (cg->pathCreateMutable)
            _path = cg->pathCreateMutable();
    }
    return self;
}

- (void)dealloc
{
    if (_path) {
        const kido_ui_cg_vtable_t *cg = kui_cg();
        if (cg->pathRelease)
            cg->pathRelease(_path);
        _path = NULL;
    }
    KUI_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    UIBezierPath *c = [[[self class] allocWithZone:zone] init];
    if (c) {
        c->_lineWidth = _lineWidth;
        c->_miterLimit = _miterLimit;
        c->_usesEvenOddFillRule = _usesEvenOddFillRule;
        c->_hasPoints = _hasPoints;
        c->_currentPoint = _currentPoint;
        c->_fallbackBounds = _fallbackBounds;
        const kido_ui_cg_vtable_t *cg = kui_cg();
        if (_path && cg->pathCreateMutableCopy) {
            if (c->_path && cg->pathRelease) cg->pathRelease(c->_path);
            c->_path = cg->pathCreateMutableCopy(_path);
        }
    }
    return c;
}

- (void)kuiIncludePoint:(CGPoint)pt
{
    if (!isfinite((double)pt.x) || !isfinite((double)pt.y))
        return;
    if (!_hasPoints) {
        _hasPoints = YES;
        _fallbackBounds = CGRectMake(pt.x, pt.y, 0.0, 0.0);
    } else {
        CGFloat minX = fmin(_fallbackBounds.origin.x, pt.x);
        CGFloat minY = fmin(_fallbackBounds.origin.y, pt.y);
        CGFloat maxX = fmax(_fallbackBounds.origin.x + _fallbackBounds.size.width, pt.x);
        CGFloat maxY = fmax(_fallbackBounds.origin.y + _fallbackBounds.size.height, pt.y);
        _fallbackBounds = CGRectMake(minX, minY, maxX - minX, maxY - minY);
    }
    _currentPoint = pt;
}

+ (instancetype)bezierPath
{
    return KUI_AUTORELEASE([[self alloc] init]);
}

+ (instancetype)bezierPathWithRect:(CGRect)rect
{
    UIBezierPath *bp = [self bezierPath];
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (bp->_path && cg->pathAddRect) {
        cg->pathAddRect(bp->_path, NULL, rect);
    }
    [bp kuiIncludePoint:rect.origin];
    [bp kuiIncludePoint:CGPointMake(rect.origin.x + rect.size.width, rect.origin.y + rect.size.height)];
    return bp;
}

+ (instancetype)bezierPathWithOvalInRect:(CGRect)rect
{
    UIBezierPath *bp = [self bezierPath];
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (bp->_path && cg->pathAddEllipse) {
        cg->pathAddEllipse(bp->_path, NULL, rect);
    }
    [bp kuiIncludePoint:rect.origin];
    [bp kuiIncludePoint:CGPointMake(rect.origin.x + rect.size.width, rect.origin.y + rect.size.height)];
    return bp;
}

+ (instancetype)bezierPathWithRoundedRect:(CGRect)rect cornerRadius:(CGFloat)cornerRadius
{
    double rw = kui_clamp_d((double)rect.size.width, 0.0, 1e9, 0.0);
    double rh = kui_clamp_d((double)rect.size.height, 0.0, 1e9, 0.0);
    double halfMin = (rw < rh) ? (rw * 0.5) : (rh * 0.5);
    CGFloat r = (CGFloat)kui_clamp_d((double)cornerRadius, 0.0, halfMin, 0.0);
    if (r <= 0.0)
        return [self bezierPathWithRect:rect];
    UIBezierPath *bp = [self bezierPath];
    CGFloat x0 = rect.origin.x;
    CGFloat y0 = rect.origin.y;
    CGFloat x1 = rect.origin.x + rect.size.width;
    CGFloat y1 = rect.origin.y + rect.size.height;
    [bp moveToPoint:CGPointMake(x0 + r, y0)];
    [bp addLineToPoint:CGPointMake(x1 - r, y0)];
    [bp addArcWithCenter:CGPointMake(x1 - r, y0 + r) radius:r startAngle:-M_PI_2 endAngle:0.0 clockwise:YES];
    [bp addLineToPoint:CGPointMake(x1, y1 - r)];
    [bp addArcWithCenter:CGPointMake(x1 - r, y1 - r) radius:r startAngle:0.0 endAngle:M_PI_2 clockwise:YES];
    [bp addLineToPoint:CGPointMake(x0 + r, y1)];
    [bp addArcWithCenter:CGPointMake(x0 + r, y1 - r) radius:r startAngle:M_PI_2 endAngle:M_PI clockwise:YES];
    [bp addLineToPoint:CGPointMake(x0, y0 + r)];
    [bp addArcWithCenter:CGPointMake(x0 + r, y0 + r) radius:r startAngle:M_PI endAngle:1.5 * M_PI clockwise:YES];
    [bp closePath];
    return bp;
}

+ (instancetype)bezierPathWithCGPath:(CGPathRef)CGPath
{
    UIBezierPath *bp = [self bezierPath];
    [bp setCGPath:CGPath];
    return bp;
}

- (CGPathRef)CGPath { return _path; }

- (void)setCGPath:(CGPathRef)CGPath
{
    const kido_ui_cg_vtable_t *cg = kui_cg();
    CGMutablePathRef copy = (CGPath && cg->pathCreateMutableCopy) ? cg->pathCreateMutableCopy(CGPath) : NULL;
    if (_path && cg->pathRelease)
        cg->pathRelease(_path);
    _path = copy ?: (cg->pathCreateMutable ? cg->pathCreateMutable() : NULL);
    if (_path && cg->pathIsEmpty && cg->pathGetBoundingBox && !cg->pathIsEmpty(_path)) {
        _hasPoints = YES;
        _fallbackBounds = cg->pathGetBoundingBox(_path);
    } else {
        _hasPoints = NO;
        _fallbackBounds = KUI_RECT_ZERO;
    }
}

- (BOOL)isEmpty
{
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (_path && cg->pathIsEmpty)
        return cg->pathIsEmpty(_path) ? YES : NO;
    return !_hasPoints;
}

- (CGRect)bounds
{
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (_path && cg->pathGetBoundingBox && cg->pathIsEmpty && !cg->pathIsEmpty(_path))
        return cg->pathGetBoundingBox(_path);
    return _hasPoints ? _fallbackBounds : KUI_RECT_ZERO;
}

- (void)moveToPoint:(CGPoint)point
{
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (_path && cg->pathMoveTo)
        cg->pathMoveTo(_path, NULL, point.x, point.y);
    [self kuiIncludePoint:point];
}

- (void)addLineToPoint:(CGPoint)point
{
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (_path && cg->pathAddLineTo)
        cg->pathAddLineTo(_path, NULL, point.x, point.y);
    [self kuiIncludePoint:point];
}

- (void)addCurveToPoint:(CGPoint)endPoint controlPoint1:(CGPoint)cp1 controlPoint2:(CGPoint)cp2
{
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (_path && cg->pathAddCurveTo)
        cg->pathAddCurveTo(_path, NULL, cp1.x, cp1.y, cp2.x, cp2.y, endPoint.x, endPoint.y);
    [self kuiIncludePoint:cp1];
    [self kuiIncludePoint:cp2];
    [self kuiIncludePoint:endPoint];
}

- (void)addQuadCurveToPoint:(CGPoint)endPoint controlPoint:(CGPoint)cp
{
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (_path && cg->pathAddQuadTo)
        cg->pathAddQuadTo(_path, NULL, cp.x, cp.y, endPoint.x, endPoint.y);
    [self kuiIncludePoint:cp];
    [self kuiIncludePoint:endPoint];
}

- (void)addArcWithCenter:(CGPoint)center radius:(CGFloat)radius startAngle:(CGFloat)startAngle endAngle:(CGFloat)endAngle clockwise:(BOOL)clockwise
{
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (_path && cg->pathAddArc)
        cg->pathAddArc(_path, NULL, center.x, center.y, radius, startAngle, endAngle, !clockwise);
    [self kuiIncludePoint:CGPointMake(center.x + cos(endAngle) * radius, center.y + sin(endAngle) * radius)];
}

- (void)closePath
{
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (_path && cg->pathCloseSubpath)
        cg->pathCloseSubpath(_path);
}

- (void)removeAllPoints
{
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (_path && cg->pathRelease)
        cg->pathRelease(_path);
    _path = cg->pathCreateMutable ? cg->pathCreateMutable() : NULL;
    _hasPoints = NO;
    _currentPoint = KUI_POINT_ZERO;
    _fallbackBounds = KUI_RECT_ZERO;
}

- (void)appendPath:(UIBezierPath *)bezierPath
{
    if (!bezierPath || bezierPath == self)
        return;
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (_path && bezierPath->_path && cg->pathAddPath)
        cg->pathAddPath(_path, NULL, bezierPath->_path);
    if (bezierPath->_hasPoints) {
        [self kuiIncludePoint:bezierPath->_fallbackBounds.origin];
        [self kuiIncludePoint:CGPointMake(
            bezierPath->_fallbackBounds.origin.x + bezierPath->_fallbackBounds.size.width,
            bezierPath->_fallbackBounds.origin.y + bezierPath->_fallbackBounds.size.height)];
    }
}

- (void)fill
{
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (!ctx || !_path || !cg->ctxAddPath) return;
    cg->ctxAddPath(ctx, _path);
    if (_usesEvenOddFillRule && cg->ctxEOFillPath)
        cg->ctxEOFillPath(ctx);
    else if (cg->ctxFillPath)
        cg->ctxFillPath(ctx);
}

- (void)stroke
{
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (!ctx || !_path || !cg->ctxAddPath || !cg->ctxStrokePath) return;
    if (cg->ctxSetLineWidth)
        cg->ctxSetLineWidth(ctx, _lineWidth);
    cg->ctxAddPath(ctx, _path);
    cg->ctxStrokePath(ctx);
}

- (void)addClip
{
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (!ctx || !_path || !cg->ctxAddPath) return;
    cg->ctxAddPath(ctx, _path);
    if (_usesEvenOddFillRule && cg->ctxEOClip)
        cg->ctxEOClip(ctx);
    else if (cg->ctxClip)
        cg->ctxClip(ctx);
}

@end

/* --- UIImage & UIGraphicsImageRenderer --- */

@implementation UIImage {
    CGImageRef _cgImage;
    uint8_t *_rgba;
    uint32_t _pixW;
    uint32_t _pixH;
    CGSize _size;
    CGFloat _scale;
    NSInteger _imageOrientation;
    NSString *_symbolName;
}

@synthesize size = _size;
@synthesize scale = _scale;
@synthesize CGImage = _cgImage;
@synthesize imageOrientation = _imageOrientation;
@synthesize kidoSymbolName = _symbolName;

- (instancetype)initWithKidoRGBA8Bytes:(const uint8_t *)rgba
                                 width:(uint32_t)w
                                height:(uint32_t)h
                                 scale:(CGFloat)scale
                               cgImage:(CGImageRef)cgImg
{
    self = [super init];
    if (self) {
        _scale = (isfinite((double)scale) && scale > 0.0) ? scale : 1.0;
        _pixW = w;
        _pixH = h;
        _size = CGSizeMake((CGFloat)w / _scale, (CGFloat)h / _scale);
        if (rgba && w > 0u && h > 0u && w <= kUiMaxPngDim && h <= kUiMaxPngDim) {
            size_t n = (size_t)w * (size_t)h * 4u;
            _rgba = (uint8_t *)malloc(n);
            if (_rgba)
                memcpy(_rgba, rgba, n);
        }
        const kido_ui_cg_vtable_t *cg = kui_cg();
        if (cgImg && cg->imageRetain)
            _cgImage = cg->imageRetain(cgImg);
    }
    return self;
}

- (instancetype)initWithCGImage:(CGImageRef)cgImage scale:(CGFloat)scale orientation:(NSInteger)orientation
{
    uint32_t w = 0u, h = 0u;
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (cgImage && cg->imageGetWidth && cg->imageGetHeight) {
        w = (uint32_t)cg->imageGetWidth(cgImage);
        h = (uint32_t)cg->imageGetHeight(cgImage);
    }
    self = [self initWithKidoRGBA8Bytes:NULL width:w height:h scale:scale cgImage:cgImage];
    if (self) {
        _imageOrientation = orientation;
    }
    return self;
}

- (instancetype)initWithCGImage:(CGImageRef)cgImage
{
    return [self initWithCGImage:cgImage scale:1.0 orientation:0];
}

- (instancetype)initWithData:(NSData *)data scale:(CGFloat)scale
{
    if (!data || data.length == 0u) {
        KUI_RELEASE(self);
        return nil;
    }
    /* Recognize PNG dimensions from IHDR if present. */
    uint32_t w = 16u, h = 16u;
    const uint8_t *b = (const uint8_t *)data.bytes;
    if (data.length >= 24u && b[0] == 0x89u && b[1] == 'P' && b[2] == 'N' && b[3] == 'G') {
        uint32_t pw = ((uint32_t)b[16] << 24) | ((uint32_t)b[17] << 16) | ((uint32_t)b[18] << 8) | (uint32_t)b[19];
        uint32_t ph = ((uint32_t)b[20] << 24) | ((uint32_t)b[21] << 16) | ((uint32_t)b[22] << 8) | (uint32_t)b[23];
        if (pw > 0u && ph > 0u && pw <= kUiMaxPngDim && ph <= kUiMaxPngDim) {
            w = pw;
            h = ph;
        }
    }
    return [self initWithKidoRGBA8Bytes:NULL width:w height:h scale:scale cgImage:NULL];
}

- (instancetype)initWithData:(NSData *)data
{
    return [self initWithData:data scale:1.0];
}

- (void)dealloc
{
    if (_cgImage) {
        const kido_ui_cg_vtable_t *cg = kui_cg();
        if (cg->imageRelease)
            cg->imageRelease(_cgImage);
        _cgImage = NULL;
    }
    free(_rgba);
    _rgba = NULL;
    KUI_RELEASE(_symbolName);
    KUI_SUPER_DEALLOC();
}

+ (UIImage *)imageNamed:(NSString *)name
{
    if (name.length == 0u)
        return nil;
    NSString *path = [[NSBundle mainBundle] pathForResource:name ofType:@"png"];
    if (path) {
        NSData *d = [NSData dataWithContentsOfFile:path];
        if (d)
            return [self imageWithData:d];
    }
    return [self systemImageNamed:name];
}

+ (UIImage *)systemImageNamed:(NSString *)name
{
    return [self systemImageNamed:name withConfiguration:nil];
}

static void kui_sf_add_rrect(const kido_ui_cg_vtable_t *cg, CGMutablePathRef p, CGRect r, CGFloat rad)
{
    CGFloat x0 = r.origin.x, y0 = r.origin.y;
    CGFloat x1 = x0 + r.size.width, y1 = y0 + r.size.height;
    CGFloat rr = fmin(rad, fmin(r.size.width, r.size.height) * 0.5);
    if (rr <= 0.1) {
        cg->pathAddRect(p, NULL, r);
        return;
    }
    cg->pathMoveTo(p, NULL, x0 + rr, y0);
    cg->pathAddLineTo(p, NULL, x1 - rr, y0);
    cg->pathAddArc(p, NULL, x1 - rr, y0 + rr, rr, -M_PI_2, 0.0, false);
    cg->pathAddLineTo(p, NULL, x1, y1 - rr);
    cg->pathAddArc(p, NULL, x1 - rr, y1 - rr, rr, 0.0, M_PI_2, false);
    cg->pathAddLineTo(p, NULL, x0 + rr, y1);
    cg->pathAddArc(p, NULL, x0 + rr, y1 - rr, rr, M_PI_2, M_PI, false);
    cg->pathAddLineTo(p, NULL, x0, y0 + rr);
    cg->pathAddArc(p, NULL, x0 + rr, y0 + rr, rr, M_PI, M_PI + M_PI_2, false);
    cg->pathCloseSubpath(p);
}

static void kui_draw_sf_symbol_vector(NSString *name, CGContextRef ctx, CGRect rect,
                                      CGFloat r, CGFloat g, CGFloat b, CGFloat a)
{
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (!ctx || !name || !cg->pathCreateMutable || !cg->pathRelease ||
        !cg->pathMoveTo || !cg->pathAddLineTo || !cg->pathAddRect ||
        !cg->pathAddEllipse || !cg->pathAddArc || !cg->pathCloseSubpath ||
        !cg->pathIsEmpty || !cg->ctxAddPath || !cg->ctxStrokePath ||
        !cg->ctxFillPath || !cg->ctxSetRGBStroke || !cg->ctxSetRGBFill ||
        !cg->ctxSetLineWidth)
        return;

    if (!isfinite((double)rect.origin.x) || !isfinite((double)rect.origin.y) ||
        !isfinite((double)rect.size.width) || !isfinite((double)rect.size.height) ||
        !(rect.size.width > 0.0) || !(rect.size.height > 0.0))
        return;
    CGFloat side = fmin(rect.size.width, rect.size.height);
    if (!isfinite((double)side) || !(side >= 2.0)) return;
    CGFloat ox = rect.origin.x + (rect.size.width - side) * 0.5;
    CGFloat oy = rect.origin.y + (rect.size.height - side) * 0.5;
    CGFloat sc = side / 24.0;
    CGFloat lw = fmax(1.15, 1.45 * sc);

    CGMutablePathRef strokeP = cg->pathCreateMutable();
    CGMutablePathRef fillP = cg->pathCreateMutable();
    if (!strokeP || !fillP) {
        if (strokeP) cg->pathRelease(strokeP);
        if (fillP) cg->pathRelease(fillP);
        return;
    }

    if (cg->ctxSaveGState) cg->ctxSaveGState(ctx);
    if (cg->ctxTranslateCTM) cg->ctxTranslateCTM(ctx, ox, oy);
    if (cg->ctxScaleCTM) cg->ctxScaleCTM(ctx, sc, sc);
    cg->ctxSetRGBStroke(ctx, r, g, b, a);
    cg->ctxSetRGBFill(ctx, r, g, b, a);
    cg->ctxSetLineWidth(ctx, lw / sc);
    if (cg->ctxSetLineCap) cg->ctxSetLineCap(ctx, 1 /* kCGLineCapRound */);
    if (cg->ctxSetLineJoin) cg->ctxSetLineJoin(ctx, 1 /* kCGLineJoinRound */);

    if ([name hasPrefix:@"sidebar.left"] || [name hasPrefix:@"sidebar.leading"]) {
        /* macOS sidebar toggle icon: rounded frame + vertical split + 3 left shelf lines */
        kui_sf_add_rrect(cg, strokeP, CGRectMake(2.0, 4.0, 20.0, 16.0), 3.0);
        cg->pathMoveTo(strokeP, NULL, 9.0, 4.0);
        cg->pathAddLineTo(strokeP, NULL, 9.0, 20.0);
        cg->pathMoveTo(strokeP, NULL, 4.5, 8.0);
        cg->pathAddLineTo(strokeP, NULL, 6.8, 8.0);
        cg->pathMoveTo(strokeP, NULL, 4.5, 11.5);
        cg->pathAddLineTo(strokeP, NULL, 6.8, 11.5);
        cg->pathMoveTo(strokeP, NULL, 4.5, 15.0);
        cg->pathAddLineTo(strokeP, NULL, 6.8, 15.0);
    } else if ([name isEqualToString:@"plus"] || [name hasPrefix:@"plus."]) {
        if ([name rangeOfString:@"circle"].location != NSNotFound)
            cg->pathAddEllipse(strokeP, NULL, CGRectMake(2.5, 2.5, 19.0, 19.0));
        CGFloat pad = ([name rangeOfString:@"circle"].location != NSNotFound) ? 7.5 : 5.0;
        cg->pathMoveTo(strokeP, NULL, 12.0, pad);
        cg->pathAddLineTo(strokeP, NULL, 12.0, 24.0 - pad);
        cg->pathMoveTo(strokeP, NULL, pad, 12.0);
        cg->pathAddLineTo(strokeP, NULL, 24.0 - pad, 12.0);
    } else if ([name isEqualToString:@"minus"] || [name hasPrefix:@"minus."]) {
        if ([name rangeOfString:@"circle"].location != NSNotFound)
            cg->pathAddEllipse(strokeP, NULL, CGRectMake(2.5, 2.5, 19.0, 19.0));
        cg->pathMoveTo(strokeP, NULL, 6.0, 12.0);
        cg->pathAddLineTo(strokeP, NULL, 18.0, 12.0);
    } else if ([name isEqualToString:@"xmark"] || [name hasPrefix:@"xmark."]) {
        BOOL hasCircle = ([name rangeOfString:@"circle"].location != NSNotFound);
        if (hasCircle)
            cg->pathAddEllipse(strokeP, NULL, CGRectMake(2.5, 2.5, 19.0, 19.0));
        CGFloat pad = hasCircle ? 8.2 : 6.2;
        cg->pathMoveTo(strokeP, NULL, pad, pad);
        cg->pathAddLineTo(strokeP, NULL, 24.0 - pad, 24.0 - pad);
        cg->pathMoveTo(strokeP, NULL, 24.0 - pad, pad);
        cg->pathAddLineTo(strokeP, NULL, pad, 24.0 - pad);
    } else if ([name hasPrefix:@"gearshape"] || [name isEqualToString:@"gear"]) {
        /* Crisp 8-tooth macOS settings gear */
        const int teeth = 8;
        const double cx = 12.0, cy = 12.0;
        const double rIn = 6.6, rOut = 9.8;
        const double step = (2.0 * M_PI) / (double)teeth;
        for (int i = 0; i < teeth; i++) {
            double a0 = i * step - step * 0.22;
            double a1 = i * step + step * 0.22;
            double a2 = i * step + step * 0.36;
            double a3 = (i + 1) * step - step * 0.36;
            CGFloat x0 = (CGFloat)(cx + cos(a0) * rOut);
            CGFloat y0 = (CGFloat)(cy + sin(a0) * rOut);
            CGFloat x1 = (CGFloat)(cx + cos(a1) * rOut);
            CGFloat y1 = (CGFloat)(cy + sin(a1) * rOut);
            CGFloat x2 = (CGFloat)(cx + cos(a2) * rIn);
            CGFloat y2 = (CGFloat)(cy + sin(a2) * rIn);
            CGFloat x3 = (CGFloat)(cx + cos(a3) * rIn);
            CGFloat y3 = (CGFloat)(cy + sin(a3) * rIn);
            if (i == 0) cg->pathMoveTo(strokeP, NULL, x0, y0);
            else cg->pathAddLineTo(strokeP, NULL, x0, y0);
            cg->pathAddLineTo(strokeP, NULL, x1, y1);
            cg->pathAddLineTo(strokeP, NULL, x2, y2);
            cg->pathAddLineTo(strokeP, NULL, x3, y3);
        }
        cg->pathCloseSubpath(strokeP);
        cg->pathAddEllipse(strokeP, NULL, CGRectMake(8.8, 8.8, 6.4, 6.4));
    } else if ([name hasPrefix:@"ellipsis"]) {
        if ([name rangeOfString:@"circle"].location != NSNotFound)
            cg->pathAddEllipse(strokeP, NULL, CGRectMake(2.5, 2.5, 19.0, 19.0));
        cg->pathAddEllipse(fillP, NULL, CGRectMake(4.8, 10.6, 2.8, 2.8));
        cg->pathAddEllipse(fillP, NULL, CGRectMake(10.6, 10.6, 2.8, 2.8));
        cg->pathAddEllipse(fillP, NULL, CGRectMake(16.4, 10.6, 2.8, 2.8));
    } else if ([name hasPrefix:@"terminal"] || [name rangeOfString:@"terminal"].location != NSNotFound) {
        kui_sf_add_rrect(cg, strokeP, CGRectMake(2.5, 4.0, 19.0, 16.0), 3.0);
        cg->pathMoveTo(strokeP, NULL, 6.5, 9.0);
        cg->pathAddLineTo(strokeP, NULL, 10.0, 12.0);
        cg->pathAddLineTo(strokeP, NULL, 6.5, 15.0);
        cg->pathMoveTo(strokeP, NULL, 12.0, 15.0);
        cg->pathAddLineTo(strokeP, NULL, 16.5, 15.0);
    } else if ([name hasPrefix:@"chevron.right"]) {
        cg->pathMoveTo(strokeP, NULL, 9.0, 6.0);
        cg->pathAddLineTo(strokeP, NULL, 15.5, 12.0);
        cg->pathAddLineTo(strokeP, NULL, 9.0, 18.0);
    } else if ([name hasPrefix:@"chevron.left"]) {
        cg->pathMoveTo(strokeP, NULL, 15.0, 6.0);
        cg->pathAddLineTo(strokeP, NULL, 8.5, 12.0);
        cg->pathAddLineTo(strokeP, NULL, 15.0, 18.0);
    } else if ([name hasPrefix:@"chevron.down"]) {
        cg->pathMoveTo(strokeP, NULL, 6.0, 9.0);
        cg->pathAddLineTo(strokeP, NULL, 12.0, 15.5);
        cg->pathAddLineTo(strokeP, NULL, 18.0, 9.0);
    } else if ([name hasPrefix:@"chevron.up"]) {
        cg->pathMoveTo(strokeP, NULL, 6.0, 15.0);
        cg->pathAddLineTo(strokeP, NULL, 12.0, 8.5);
        cg->pathAddLineTo(strokeP, NULL, 18.0, 15.0);
    } else if ([name hasPrefix:@"checkmark"]) {
        cg->pathMoveTo(strokeP, NULL, 5.0, 12.5);
        cg->pathAddLineTo(strokeP, NULL, 10.0, 17.5);
        cg->pathAddLineTo(strokeP, NULL, 19.0, 6.5);
    } else if ([name hasPrefix:@"magnifyingglass"]) {
        cg->pathAddEllipse(strokeP, NULL, CGRectMake(4.0, 4.0, 12.0, 12.0));
        cg->pathMoveTo(strokeP, NULL, 14.4, 14.4);
        cg->pathAddLineTo(strokeP, NULL, 19.8, 19.8);
    } else if ([name hasPrefix:@"trash"]) {
        cg->pathMoveTo(strokeP, NULL, 4.5, 7.0);
        cg->pathAddLineTo(strokeP, NULL, 19.5, 7.0);
        cg->pathMoveTo(strokeP, NULL, 9.5, 4.5);
        cg->pathAddLineTo(strokeP, NULL, 14.5, 4.5);
        kui_sf_add_rrect(cg, strokeP, CGRectMake(6.5, 7.0, 11.0, 13.0), 2.0);
    } else if ([name hasPrefix:@"doc"] || [name hasPrefix:@"square.on.square"]) {
        kui_sf_add_rrect(cg, strokeP, CGRectMake(7.5, 7.5, 11.5, 13.0), 2.0);
        cg->pathMoveTo(strokeP, NULL, 5.0, 16.5);
        cg->pathAddLineTo(strokeP, NULL, 5.0, 5.0);
        cg->pathAddLineTo(strokeP, NULL, 15.5, 5.0);
    } else if ([name hasPrefix:@"arrow.clockwise"]) {
        cg->pathAddArc(strokeP, NULL, 12.0, 12.0, 7.5, -M_PI_2, M_PI * 1.15, false);
        cg->pathMoveTo(strokeP, NULL, 12.0, 4.5);
        cg->pathAddLineTo(strokeP, NULL, 15.8, 7.0);
        cg->pathMoveTo(strokeP, NULL, 12.0, 4.5);
        cg->pathAddLineTo(strokeP, NULL, 15.0, 1.5);
    } else if ([name hasPrefix:@"rectangle.split.2x1"]) {
        kui_sf_add_rrect(cg, strokeP, CGRectMake(2.5, 4.5, 19.0, 15.0), 2.5);
        cg->pathMoveTo(strokeP, NULL, 12.0, 4.5);
        cg->pathAddLineTo(strokeP, NULL, 12.0, 19.5);
    } else if ([name hasPrefix:@"rectangle.split.1x2"]) {
        kui_sf_add_rrect(cg, strokeP, CGRectMake(2.5, 4.5, 19.0, 15.0), 2.5);
        cg->pathMoveTo(strokeP, NULL, 2.5, 12.0);
        cg->pathAddLineTo(strokeP, NULL, 21.5, 12.0);
    } else if ([name hasPrefix:@"slider.horizontal"]) {
        cg->pathMoveTo(strokeP, NULL, 3.5, 7.0); cg->pathAddLineTo(strokeP, NULL, 20.5, 7.0);
        cg->pathMoveTo(strokeP, NULL, 3.5, 12.0); cg->pathAddLineTo(strokeP, NULL, 20.5, 12.0);
        cg->pathMoveTo(strokeP, NULL, 3.5, 17.0); cg->pathAddLineTo(strokeP, NULL, 20.5, 17.0);
        cg->pathAddEllipse(fillP, NULL, CGRectMake(7.0, 5.2, 3.6, 3.6));
        cg->pathAddEllipse(fillP, NULL, CGRectMake(14.0, 10.2, 3.6, 3.6));
        cg->pathAddEllipse(fillP, NULL, CGRectMake(9.0, 15.2, 3.6, 3.6));
    } else if ([name hasPrefix:@"folder"]) {
        cg->pathMoveTo(strokeP, NULL, 3.0, 6.5);
        cg->pathAddLineTo(strokeP, NULL, 9.5, 6.5);
        cg->pathAddLineTo(strokeP, NULL, 11.5, 8.5);
        cg->pathAddLineTo(strokeP, NULL, 21.0, 8.5);
        cg->pathAddLineTo(strokeP, NULL, 21.0, 18.5);
        cg->pathAddLineTo(strokeP, NULL, 3.0, 18.5);
        cg->pathCloseSubpath(strokeP);
    } else if ([name hasPrefix:@"info.circle"]) {
        cg->pathAddEllipse(strokeP, NULL, CGRectMake(2.5, 2.5, 19.0, 19.0));
        cg->pathAddEllipse(fillP, NULL, CGRectMake(10.8, 6.8, 2.4, 2.4));
        cg->pathMoveTo(strokeP, NULL, 12.0, 11.2);
        cg->pathAddLineTo(strokeP, NULL, 12.0, 17.2);
    } else {
        kui_sf_add_rrect(cg, strokeP, CGRectMake(4.0, 4.0, 16.0, 16.0), 3.5);
    }

    if (cg->pathIsEmpty && !cg->pathIsEmpty(strokeP)) {
        if (cg->ctxBeginPath) cg->ctxBeginPath(ctx);
        cg->ctxAddPath(ctx, strokeP);
        cg->ctxStrokePath(ctx);
    }
    if (cg->pathIsEmpty && !cg->pathIsEmpty(fillP)) {
        if (cg->ctxBeginPath) cg->ctxBeginPath(ctx);
        cg->ctxAddPath(ctx, fillP);
        cg->ctxFillPath(ctx);
    }
    cg->pathRelease(strokeP);
    cg->pathRelease(fillP);
    if (cg->ctxRestoreGState) cg->ctxRestoreGState(ctx);
}

+ (UIImage *)systemImageNamed:(NSString *)name withConfiguration:(id)configuration
{
    (void)configuration;
    if (name.length == 0u)
        return nil;
    uint32_t sz = 32u;
    uint8_t *px = (uint8_t *)calloc((size_t)sz * (size_t)sz, 4u);
    if (!px)
        return nil;
    CGImageRef cgImg = NULL;
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (cg->createDeviceRGB && cg->createBitmapCtx && cg->releaseContext && cg->releaseColorSpace) {
        CGColorSpaceRef cs = cg->createDeviceRGB();
        uint32_t binfo = 1u; /* kCGImageAlphaPremultipliedLast (RGBA) */
        CGContextRef ctx = cs ? cg->createBitmapCtx(px, sz, sz, 8u, (size_t)sz * 4u, cs, binfo) : NULL;
        if (cs) cg->releaseColorSpace(cs);
        if (ctx) {
            if (cg->ctxTranslateCTM && cg->ctxScaleCTM) {
                cg->ctxTranslateCTM(ctx, 0.0, (CGFloat)sz);
                cg->ctxScaleCTM(ctx, 1.0, -1.0);
            }
            kui_draw_sf_symbol_vector(name, ctx, CGRectMake(0.0, 0.0, (CGFloat)sz, (CGFloat)sz),
                                      1.0, 1.0, 1.0, 1.0);
            if (cg->bitmapCreateImage)
                cgImg = cg->bitmapCreateImage(ctx);
            cg->releaseContext(ctx);
        }
    } else {
        /* Fallback when CoreGraphics is absent (headless host tests). */
        for (uint32_t y = 4u; y < sz - 4u; y++) {
            for (uint32_t x = 4u; x < sz - 4u; x++) {
                if (x == 4u || x == sz - 5u || y == 4u || y == sz - 5u) {
                    size_t idx = ((size_t)y * sz + x) * 4u;
                    px[idx + 0] = 255u; px[idx + 1] = 255u; px[idx + 2] = 255u; px[idx + 3] = 255u;
                }
            }
        }
    }
    UIImage *img = KUI_AUTORELEASE([[self alloc] initWithKidoRGBA8Bytes:px width:sz height:sz scale:2.0 cgImage:cgImg]);
    if (cgImg && cg->imageRelease)
        cg->imageRelease(cgImg);
    free(px);
    if (img)
        img->_symbolName = KUI_COPY(name);
    return img;
}

+ (UIImage *)imageWithData:(NSData *)data { return KUI_AUTORELEASE([[self alloc] initWithData:data]); }
+ (UIImage *)imageWithData:(NSData *)data scale:(CGFloat)scale { return KUI_AUTORELEASE([[self alloc] initWithData:data scale:scale]); }
+ (UIImage *)imageWithCGImage:(CGImageRef)cgImage { return KUI_AUTORELEASE([[self alloc] initWithCGImage:cgImage]); }
+ (UIImage *)imageWithCGImage:(CGImageRef)cgImage scale:(CGFloat)scale orientation:(NSInteger)orientation
{
    return KUI_AUTORELEASE([[self alloc] initWithCGImage:cgImage scale:scale orientation:orientation]);
}

- (BOOL)kidoCopyRGBA8Pixels:(uint8_t **)outPixels width:(uint32_t *)outW height:(uint32_t *)outH
{
    if (!outPixels || !outW || !outH)
        return NO;
    if (_rgba && _pixW > 0u && _pixH > 0u) {
        size_t n = (size_t)_pixW * (size_t)_pixH * 4u;
        uint8_t *copy = (uint8_t *)malloc(n);
        if (!copy) return NO;
        memcpy(copy, _rgba, n);
        *outPixels = copy;
        *outW = _pixW;
        *outH = _pixH;
        return YES;
    }
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (_cgImage && cg->createDeviceRGB && cg->createBitmapCtx && cg->ctxDrawImage &&
        cg->bitmapGetData && cg->releaseContext && cg->releaseColorSpace &&
        _pixW > 0u && _pixH > 0u && _pixW <= kUiMaxPngDim && _pixH <= kUiMaxPngDim) {
        size_t bpr = (size_t)_pixW * 4u;
        uint8_t *buf = (uint8_t *)calloc((size_t)_pixH, bpr);
        if (!buf) return NO;
        CGColorSpaceRef cs = cg->createDeviceRGB();
        uint32_t binfo = 1u /* kCGImageAlphaPremultipliedLast */;
        CGContextRef ctx = cs ? cg->createBitmapCtx(buf, _pixW, _pixH, 8u, bpr, cs, binfo) : NULL;
        if (cs) cg->releaseColorSpace(cs);
        if (!ctx) {
            free(buf);
            return NO;
        }
        cg->ctxDrawImage(ctx, CGRectMake(0.0, 0.0, (CGFloat)_pixW, (CGFloat)_pixH), _cgImage);
        cg->releaseContext(ctx);
        *outPixels = buf;
        *outW = _pixW;
        *outH = _pixH;
        return YES;
    }
    return NO;
}

- (NSData *)pngData
{
    uint8_t *px = NULL;
    uint32_t w = 0u, h = 0u;
    if (![self kidoCopyRGBA8Pixels:&px width:&w height:&h])
        return nil;
    NSData *res = kui_encode_rgba_png(px, w, h);
    free(px);
    return res;
}

- (void)kidoDrawInRect:(CGRect)rect withTintColor:(UIColor *)tint inContext:(CGContextRef)ctx
{
    if (!ctx ||
        !isfinite((double)rect.origin.x) || !isfinite((double)rect.origin.y) ||
        !isfinite((double)rect.size.width) || !isfinite((double)rect.size.height) ||
        !(rect.size.width > 0.0) || !(rect.size.height > 0.0))
        return;
    if (_symbolName.length > 0u) {
        CGFloat r = 0.85, g = 0.86, b = 0.90, a = 1.0;
        if (tint)
            [tint getRed:&r green:&g blue:&b alpha:&a];
        kui_draw_sf_symbol_vector(_symbolName, ctx, rect, r, g, b, a);
        return;
    }
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (_cgImage && cg->ctxDrawImage) {
        if (cg->ctxSaveGState) cg->ctxSaveGState(ctx);
        if (cg->ctxTranslateCTM && cg->ctxScaleCTM) {
            cg->ctxTranslateCTM(ctx, rect.origin.x, rect.origin.y + rect.size.height);
            cg->ctxScaleCTM(ctx, 1.0, -1.0);
            cg->ctxDrawImage(ctx, CGRectMake(0.0, 0.0, rect.size.width, rect.size.height), _cgImage);
        } else {
            cg->ctxDrawImage(ctx, rect, _cgImage);
        }
        if (cg->ctxRestoreGState) cg->ctxRestoreGState(ctx);
    }
}

- (void)drawInRect:(CGRect)rect
{
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [self kidoDrawInRect:rect withTintColor:nil inContext:ctx];
}

- (void)drawAtPoint:(CGPoint)point
{
    [self drawInRect:CGRectMake(point.x, point.y, _size.width, _size.height)];
}

@end

@implementation UIGraphicsImageRendererFormat {
    CGFloat _scale;
    BOOL _opaque;
    BOOL _prefersExtendedRange;
}

@synthesize scale = _scale;
@synthesize opaque = _opaque;
@synthesize prefersExtendedRange = _prefersExtendedRange;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _scale = [UIScreen mainScreen].scale;
        if (_scale <= 0.0) _scale = 2.0;
        _opaque = NO;
        _prefersExtendedRange = NO;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone
{
    UIGraphicsImageRendererFormat *c = [[[self class] allocWithZone:zone] init];
    if (c) {
        c->_scale = _scale;
        c->_opaque = _opaque;
        c->_prefersExtendedRange = _prefersExtendedRange;
    }
    return c;
}

+ (instancetype)defaultFormat { return KUI_AUTORELEASE([[self alloc] init]); }
+ (instancetype)preferredFormat { return [self defaultFormat]; }

@end

@implementation UIGraphicsImageRendererContext {
    UIGraphicsImageRendererFormat *_format;
    CGContextRef _cgContext;
}

@synthesize format = _format;
@synthesize CGContext = _cgContext;

- (instancetype)initWithFormat:(UIGraphicsImageRendererFormat *)format cgContext:(CGContextRef)ctx
{
    self = [super init];
    if (self) {
        _format = KUI_COPY(format ?: [UIGraphicsImageRendererFormat defaultFormat]);
        _cgContext = ctx;
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_format);
    KUI_SUPER_DEALLOC();
}

- (void)fillRect:(CGRect)rect
{
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (_cgContext && cg->ctxFillRect)
        cg->ctxFillRect(_cgContext, rect);
}

- (void)strokeRect:(CGRect)rect
{
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (_cgContext && cg->ctxStrokeRect)
        cg->ctxStrokeRect(_cgContext, rect);
}

- (void)clipToRect:(CGRect)rect
{
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (_cgContext && cg->ctxClipToRect)
        cg->ctxClipToRect(_cgContext, rect);
}

@end

@implementation UIGraphicsImageRenderer {
    CGRect _bounds;
    UIGraphicsImageRendererFormat *_format;
}

@synthesize format = _format;

- (instancetype)initWithSize:(CGSize)size
{
    return [self initWithSize:size format:[UIGraphicsImageRendererFormat defaultFormat]];
}

- (instancetype)initWithSize:(CGSize)size format:(UIGraphicsImageRendererFormat *)format
{
    return [self initWithBounds:CGRectMake(0.0, 0.0, size.width, size.height) format:format];
}

- (instancetype)initWithBounds:(CGRect)bounds format:(UIGraphicsImageRendererFormat *)format
{
    self = [super init];
    if (self) {
        _bounds = bounds;
        _format = KUI_COPY(format ?: [UIGraphicsImageRendererFormat defaultFormat]);
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_format);
    KUI_SUPER_DEALLOC();
}

- (BOOL)allowsImageOutput { return YES; }

- (UIImage *)imageWithActions:(void (^)(UIGraphicsImageRendererContext *))actions
{
    CGFloat scale = (_format && isfinite((double)_format.scale) && _format.scale > 0.0) ? _format.scale : 1.0;
    double bw = (isfinite((double)_bounds.size.width) && _bounds.size.width > 0.0) ? (double)_bounds.size.width : 0.0;
    double bh = (isfinite((double)_bounds.size.height) && _bounds.size.height > 0.0) ? (double)_bounds.size.height : 0.0;
    double rw = (bw > 0.0) ? ceil(bw * (double)scale) : 1.0;
    double rh = (bh > 0.0) ? ceil(bh * (double)scale) : 1.0;
    rw = kui_clamp_d(rw, 1.0, (double)kUiMaxPngDim, 1.0);
    rh = kui_clamp_d(rh, 1.0, (double)kUiMaxPngDim, 1.0);
    uint32_t w = (uint32_t)rw;
    uint32_t h = (uint32_t)rh;
    if ((uint64_t)w * (uint64_t)h * 4ULL > (uint64_t)kUiMaxImgBytes)
        return nil;

    size_t bpr = (size_t)w * 4u;
    uint8_t *rgba = (uint8_t *)calloc((size_t)h, bpr);
    if (!rgba)
        return nil;

    CGContextRef ctx = NULL;
    CGImageRef cgImg = NULL;
    BOOL pushed = NO;
    UIImage *img = nil;
    const kido_ui_cg_vtable_t *cg = kui_cg();

    @try {
        if (cg->createDeviceRGB && cg->createBitmapCtx && cg->releaseColorSpace) {
            CGColorSpaceRef cs = cg->createDeviceRGB();
            if (cs) {
                uint32_t binfo = 1u; /* kCGImageAlphaPremultipliedLast (RGBA8) */
                ctx = cg->createBitmapCtx(rgba, w, h, 8u, bpr, cs, binfo);
                cg->releaseColorSpace(cs);
            }
        }

        if (ctx) {
            if (cg->ctxTranslateCTM && cg->ctxScaleCTM) {
                cg->ctxTranslateCTM(ctx, 0.0, (CGFloat)h);
                cg->ctxScaleCTM(ctx, scale, -scale);
                double ox = isfinite((double)_bounds.origin.x) ? (double)_bounds.origin.x : 0.0;
                double oy = isfinite((double)_bounds.origin.y) ? (double)_bounds.origin.y : 0.0;
                if (ox != 0.0 || oy != 0.0)
                    cg->ctxTranslateCTM(ctx, (CGFloat)(-ox), (CGFloat)(-oy));
            }
            UIGraphicsPushContext(ctx);
            pushed = YES;
        }

        UIGraphicsImageRendererContext *rctx =
            KUI_AUTORELEASE([[UIGraphicsImageRendererContext alloc] initWithFormat:_format cgContext:ctx]);
        if (actions)
            actions(rctx);

        if (ctx && cg->bitmapCreateImage)
            cgImg = cg->bitmapCreateImage(ctx);

        img = KUI_AUTORELEASE([[UIImage alloc] initWithKidoRGBA8Bytes:rgba
                                                                width:w
                                                               height:h
                                                                scale:scale
                                                              cgImage:cgImg]);
    } @finally {
        if (pushed)
            UIGraphicsPopContext();
        if (ctx && cg->releaseContext)
            cg->releaseContext(ctx);
        if (cgImg && cg->imageRelease)
            cg->imageRelease(cgImg);
        free(rgba);
    }
    return img;
}

- (NSData *)PNGDataWithActions:(void (^)(UIGraphicsImageRendererContext *))actions
{
    UIImage *img = [self imageWithActions:actions];
    return [img pngData] ?: [NSData data];
}

@end

/* --- UIFontMetrics --- */

@implementation UIFontMetrics {
    UIFontTextStyle _textStyle;
}

+ (UIFontMetrics *)defaultMetrics
{
    static UIFontMetrics *sDef = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sDef = [[UIFontMetrics alloc] initForTextStyle:UIFontTextStyleBody];
    });
    return sDef;
}

+ (instancetype)metricsForTextStyle:(UIFontTextStyle)textStyle
{
    return KUI_AUTORELEASE([[self alloc] initForTextStyle:textStyle]);
}

- (instancetype)initForTextStyle:(UIFontTextStyle)textStyle
{
    self = [super init];
    if (self) {
        _textStyle = KUI_COPY(textStyle ?: UIFontTextStyleBody);
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_textStyle);
    KUI_SUPER_DEALLOC();
}

- (CGFloat)scaledValueForValue:(CGFloat)value
{
    return [self scaledValueForValue:value compatibleWithTraitCollection:[UITraitCollection currentTraitCollection]];
}

- (CGFloat)scaledValueForValue:(CGFloat)value compatibleWithTraitCollection:(UITraitCollection *)tc
{
    if (!isfinite((double)value))
        return 0.0;
    UIContentSizeCategory cat = tc ? tc.preferredContentSizeCategory : UIContentSizeCategoryLarge;
    CGFloat mul = 1.0;
    if ([cat isEqualToString:UIContentSizeCategoryExtraSmall]) mul = 0.82;
    else if ([cat isEqualToString:UIContentSizeCategorySmall]) mul = 0.88;
    else if ([cat isEqualToString:UIContentSizeCategoryMedium]) mul = 0.94;
    else if ([cat isEqualToString:UIContentSizeCategoryExtraLarge]) mul = 1.12;
    else if ([cat isEqualToString:UIContentSizeCategoryExtraExtraLarge]) mul = 1.24;
    else if ([cat isEqualToString:UIContentSizeCategoryExtraExtraExtraLarge]) mul = 1.36;
    else if ([cat hasPrefix:@"UICTContentSizeCategoryAccessibility"]) mul = 1.5;
    return value * mul;
}

- (id)scaledFontForFont:(id)font
{
    return font;
}

- (id)scaledFontForFont:(id)font maximumPointSize:(CGFloat)maximumPointSize
{
    (void)maximumPointSize;
    return font;
}

@end

/* --- UIDevice & UIScreen --- */

@implementation UIDevice {
    NSUUID *_vendorID;
}

+ (UIDevice *)currentDevice
{
    static UIDevice *sDev = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sDev = [[UIDevice alloc] init];
    });
    return sDev;
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _vendorID = KUI_RETAIN([NSUUID UUID]);
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_vendorID);
    KUI_SUPER_DEALLOC();
}

- (NSString *)name { return @"KidoDarwin"; }
- (NSString *)model { return @"Mac"; }
- (NSString *)systemName { return @"iOS"; }
- (NSString *)systemVersion { return @"17.5"; }
- (UIUserInterfaceIdiom)userInterfaceIdiom { return UIUserInterfaceIdiomMac; }
- (NSUUID *)identifierForVendor { return _vendorID; }

@end

@implementation UIScreen {
    CGRect _bounds;
    CGFloat _scale;
    NSInteger _maxFPS;
    UITraitCollection *_traitCollection;
}

@synthesize bounds = _bounds;
@synthesize scale = _scale;
@synthesize maximumFramesPerSecond = _maxFPS;
@synthesize traitCollection = _traitCollection;

+ (UIScreen *)mainScreen
{
    static UIScreen *sMain = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sMain = [[UIScreen alloc] init];
    });
    return sMain;
}

+ (NSArray *)screens
{
    return [NSArray arrayWithObject:[self mainScreen]];
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _bounds = CGRectMake(0.0, 0.0, 1280.0, 720.0);
        _scale = 2.0;
        _maxFPS = 60;
        _traitCollection = [[UITraitCollection alloc] init];
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_traitCollection);
    KUI_SUPER_DEALLOC();
}

- (void)kidoUpdateWithLogicalWidth:(CGFloat)w height:(CGFloat)h scale:(CGFloat)scale maxFPS:(NSInteger)fps
{
    if (isfinite((double)w) && w >= 64.0 && isfinite((double)h) && h >= 64.0)
        _bounds = CGRectMake(0.0, 0.0, w, h);
    if (isfinite((double)scale) && scale > 0.0 && scale <= 8.0)
        _scale = scale;
    if (fps > 0 && fps <= 1000)
        _maxFPS = fps;
}

- (CGRect)nativeBounds
{
    return CGRectMake(0.0, 0.0, _bounds.size.width * _scale, _bounds.size.height * _scale);
}

- (CGFloat)nativeScale { return _scale; }

- (id)coordinateSpace { return self; }

- (CGPoint)convertPoint:(CGPoint)point toCoordinateSpace:(id)coordinateSpace
{
    if ([coordinateSpace isKindOfClass:[UIView class]])
        return [(UIView *)coordinateSpace convertPoint:point fromView:nil];
    return point;
}

- (CGPoint)convertPoint:(CGPoint)point fromCoordinateSpace:(id)coordinateSpace
{
    if ([coordinateSpace isKindOfClass:[UIView class]])
        return [(UIView *)coordinateSpace convertPoint:point toView:nil];
    return point;
}

- (CGRect)convertRect:(CGRect)rect toCoordinateSpace:(id)coordinateSpace
{
    CGPoint o = [self convertPoint:rect.origin toCoordinateSpace:coordinateSpace];
    return CGRectMake(o.x, o.y, rect.size.width, rect.size.height);
}

- (CGRect)convertRect:(CGRect)rect fromCoordinateSpace:(id)coordinateSpace
{
    CGPoint o = [self convertPoint:rect.origin fromCoordinateSpace:coordinateSpace];
    return CGRectMake(o.x, o.y, rect.size.width, rect.size.height);
}

- (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)sel
{
    return [CADisplayLink displayLinkWithTarget:target selector:sel];
}

@end

/* --- UIPasteboard (Thread-Safe + Yozora Clipboard Bridge) --- */

static pthread_mutex_t gKuiPbLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableDictionary *gKuiNamedPasteboards = nil;

@implementation UIPasteboard {
    pthread_mutex_t _lock;
    NSString *_name;
    NSInteger _changeCount;
    NSMutableDictionary *_itemsByType;
    UIImage *_image;
    NSArray *_itemProviders;
}

@synthesize name = _name;

- (instancetype)initWithName:(NSString *)name
{
    self = [super init];
    if (self) {
        pthread_mutex_init(&_lock, NULL);
        _name = KUI_COPY(name ?: @"com.apple.UIKit.pboard.general");
        _itemsByType = [[NSMutableDictionary alloc] init];
        _itemProviders = [[NSArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_name);
    KUI_RELEASE(_itemsByType);
    KUI_RELEASE(_image);
    KUI_RELEASE(_itemProviders);
    pthread_mutex_destroy(&_lock);
    KUI_SUPER_DEALLOC();
}

+ (UIPasteboard *)generalPasteboard
{
    return [self pasteboardWithName:@"com.apple.UIKit.pboard.general" create:YES];
}

+ (UIPasteboard *)pasteboardWithName:(NSString *)pasteboardName create:(BOOL)create
{
    NSString *key = pasteboardName.length > 0u ? pasteboardName : @"com.apple.UIKit.pboard.general";
    pthread_mutex_lock(&gKuiPbLock);
    if (!gKuiNamedPasteboards)
        gKuiNamedPasteboards = [[NSMutableDictionary alloc] init];
    UIPasteboard *pb = gKuiNamedPasteboards[key];
    if (!pb && create) {
        pb = KUI_AUTORELEASE([[UIPasteboard alloc] initWithName:key]);
        gKuiNamedPasteboards[key] = pb;
    }
    if (pb)
        pb = KUI_RETAIN(pb);
    pthread_mutex_unlock(&gKuiPbLock);
    return KUI_AUTORELEASE(pb);
}

- (NSInteger)changeCount
{
    pthread_mutex_lock(&_lock);
    NSInteger c = _changeCount;
    pthread_mutex_unlock(&_lock);
    return c;
}

- (NSArray *)pasteboardTypes
{
    pthread_mutex_lock(&_lock);
    NSArray *keys = KUI_COPY(_itemsByType.allKeys);
    pthread_mutex_unlock(&_lock);
    return KUI_AUTORELEASE(keys);
}

- (NSString *)string
{
    pthread_mutex_lock(&_lock);
    NSData *d = _itemsByType[@"public.utf8-plain-text"];
    NSString *s = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
    pthread_mutex_unlock(&_lock);
    return KUI_AUTORELEASE(s);
}

- (void)setString:(NSString *)string
{
    NSData *d = string ? [string dataUsingEncoding:NSUTF8StringEncoding] : nil;
    pthread_mutex_lock(&_lock);
    if (d)
        _itemsByType[@"public.utf8-plain-text"] = d;
    else
        [_itemsByType removeObjectForKey:@"public.utf8-plain-text"];
    _changeCount++;
    pthread_mutex_unlock(&_lock);
    if (d && [_name isEqualToString:@"com.apple.UIKit.pboard.general"])
        kui_yozora_offer_clipboard(@"public.utf8-plain-text", d);
}

- (NSArray *)strings
{
    NSString *s = self.string;
    return s ? [NSArray arrayWithObject:s] : nil;
}

- (void)setStrings:(NSArray *)strings
{
    if (strings.count > 0u && [strings[0] isKindOfClass:[NSString class]])
        self.string = strings[0];
    else
        self.string = nil;
}

- (NSURL *)URL
{
    pthread_mutex_lock(&_lock);
    NSData *d = _itemsByType[@"public.url"];
    NSString *s = d ? KUI_AUTORELEASE([[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]) : nil;
    NSURL *u = s ? [NSURL URLWithString:s] : nil;
    if (u) u = KUI_RETAIN(u);
    pthread_mutex_unlock(&_lock);
    return KUI_AUTORELEASE(u);
}

- (void)setURL:(NSURL *)URL
{
    NSData *d = (URL && URL.absoluteString) ? [URL.absoluteString dataUsingEncoding:NSUTF8StringEncoding] : nil;
    pthread_mutex_lock(&_lock);
    if (d)
        _itemsByType[@"public.url"] = d;
    else
        [_itemsByType removeObjectForKey:@"public.url"];
    _changeCount++;
    pthread_mutex_unlock(&_lock);
    if (d && [_name isEqualToString:@"com.apple.UIKit.pboard.general"])
        kui_yozora_offer_clipboard(@"public.url", d);
}

- (NSArray *)URLs
{
    NSURL *u = self.URL;
    return u ? [NSArray arrayWithObject:u] : nil;
}

- (void)setURLs:(NSArray *)URLs
{
    if (URLs.count > 0u && [URLs[0] isKindOfClass:[NSURL class]])
        self.URL = URLs[0];
    else
        self.URL = nil;
}

- (UIImage *)image
{
    pthread_mutex_lock(&_lock);
    UIImage *img = _image ? KUI_RETAIN(_image) : nil;
    pthread_mutex_unlock(&_lock);
    return KUI_AUTORELEASE(img);
}

- (void)setImage:(UIImage *)image
{
    NSData *png = image ? [image pngData] : nil;
    pthread_mutex_lock(&_lock);
    UIImage *old = _image;
    _image = KUI_RETAIN(image);
    if (png)
        _itemsByType[@"public.png"] = png;
    else
        [_itemsByType removeObjectForKey:@"public.png"];
    _changeCount++;
    pthread_mutex_unlock(&_lock);
    KUI_RELEASE(old);
    if (png && [_name isEqualToString:@"com.apple.UIKit.pboard.general"])
        kui_yozora_offer_clipboard(@"public.png", png);
}

- (BOOL)hasStrings { return self.string != nil; }
- (BOOL)hasURLs { return self.URL != nil; }
- (BOOL)hasImages { return self.image != nil; }

- (NSArray *)itemProviders
{
    pthread_mutex_lock(&_lock);
    NSArray *copy = KUI_COPY(_itemProviders ?: [NSArray array]);
    pthread_mutex_unlock(&_lock);
    return KUI_AUTORELEASE(copy);
}

- (void)setItemProviders:(NSArray *)itemProviders
{
    NSArray *copy = KUI_COPY(itemProviders ?: [NSArray array]);
    pthread_mutex_lock(&_lock);
    NSArray *old = _itemProviders;
    _itemProviders = copy;
    _changeCount++;
    pthread_mutex_unlock(&_lock);
    KUI_RELEASE(old);
}

- (BOOL)containsPasteboardTypes:(NSArray *)pasteboardTypes
{
    if (![pasteboardTypes isKindOfClass:[NSArray class]] || pasteboardTypes.count == 0u)
        return NO;
    pthread_mutex_lock(&_lock);
    BOOL hit = NO;
    for (id t in pasteboardTypes) {
        if ([t isKindOfClass:[NSString class]] && _itemsByType[t] != nil) {
            hit = YES;
            break;
        }
    }
    pthread_mutex_unlock(&_lock);
    return hit;
}

- (NSData *)dataForPasteboardType:(NSString *)pasteboardType
{
    if (pasteboardType.length == 0u) return nil;
    pthread_mutex_lock(&_lock);
    NSData *d = _itemsByType[pasteboardType];
    if (d) d = KUI_RETAIN(d);
    pthread_mutex_unlock(&_lock);
    return KUI_AUTORELEASE(d);
}

- (void)setData:(NSData *)data forPasteboardType:(NSString *)pasteboardType
{
    if (pasteboardType.length == 0u) return;
    NSData *copy = data ? KUI_COPY(data) : nil;
    pthread_mutex_lock(&_lock);
    if (copy)
        _itemsByType[pasteboardType] = copy;
    else
        [_itemsByType removeObjectForKey:pasteboardType];
    _changeCount++;
    pthread_mutex_unlock(&_lock);
    if (copy && [_name isEqualToString:@"com.apple.UIKit.pboard.general"])
        kui_yozora_offer_clipboard(pasteboardType, copy);
    KUI_RELEASE(copy);
}

- (id)valueForPasteboardType:(NSString *)pasteboardType
{
    if ([pasteboardType isEqualToString:@"public.utf8-plain-text"])
        return self.string;
    return [self dataForPasteboardType:pasteboardType];
}

- (void)setValue:(id)value forPasteboardType:(NSString *)pasteboardType
{
    if ([value isKindOfClass:[NSString class]]) {
        [self setData:[(NSString *)value dataUsingEncoding:NSUTF8StringEncoding] forPasteboardType:pasteboardType];
    } else if ([value isKindOfClass:[NSData class]]) {
        [self setData:(NSData *)value forPasteboardType:pasteboardType];
    }
}

- (void)setItems:(NSArray *)items options:(NSDictionary *)options
{
    (void)options;
    pthread_mutex_lock(&_lock);
    [_itemsByType removeAllObjects];
    for (id item in items) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *dict = (NSDictionary *)item;
        for (id key in dict) {
            if (![key isKindOfClass:[NSString class]]) continue;
            id val = dict[key];
            if ([val isKindOfClass:[NSData class]]) {
                _itemsByType[key] = val;
            } else if ([val isKindOfClass:[NSString class]]) {
                NSData *d = [(NSString *)val dataUsingEncoding:NSUTF8StringEncoding];
                if (d) _itemsByType[key] = d;
            }
        }
    }
    _changeCount++;
    pthread_mutex_unlock(&_lock);
}

@end

/* --- Feedback & Visual Effects --- */

@implementation UIFeedbackGenerator
- (void)prepare {}
@end

@implementation UIImpactFeedbackGenerator {
    UIImpactFeedbackStyle _style;
}
- (instancetype)initWithStyle:(UIImpactFeedbackStyle)style
{
    self = [super init];
    if (self) _style = style;
    return self;
}
- (void)impactOccurred {}
- (void)impactOccurredWithIntensity:(CGFloat)intensity { (void)intensity; }
@end

@implementation UINotificationFeedbackGenerator
- (void)notificationOccurred:(UINotificationFeedbackType)notificationType { (void)notificationType; }
@end

@implementation UIVisualEffect
- (id)copyWithZone:(NSZone *)zone { (void)zone; return KUI_RETAIN(self); }
@end

@implementation UIBlurEffect {
    UIBlurEffectStyle _style;
}
@synthesize style = _style;
+ (UIBlurEffect *)effectWithStyle:(UIBlurEffectStyle)style
{
    UIBlurEffect *e = KUI_AUTORELEASE([[self alloc] init]);
    if (e) e->_style = style;
    return e;
}
@end
