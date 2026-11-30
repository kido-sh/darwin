/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room NSWindow backed by SkyLight -> Yozora + 128-bit IOSurface Metal
 * texture + CoreGraphics + CoreText (HarfBuzz 15+ Slug Metal MSL) + hosted
 * CAMetalLayer subviews + Automatic Hub-and-Spoke Suisei Semantic IR.
 */
#import "KidoAppKitInternal.h"
#include "../Yozora/yozora_shm_surface.h"

#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {
    kAkTitlebarH = 28,
    kAkBackBufCnt = 2u,
};

static pthread_mutex_t gAkQuadPsoLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableDictionary *gAkQuadPsoCache = nil;
static NSMutableDictionary *gAkQuadSampCache = nil;

typedef struct kak_quad_uniforms {
    float dstRect[4];   /* x, y, w, h in top-left physical pixels */
    float vpSize[2];    /* physW, physH */
    float cornerRad;
    float pad;
} kak_quad_uniforms_t;

static NSString *const kAkQuadCompMSL =
    @"#include <metal_stdlib>\n"
     "using namespace metal;\n"
     "struct AkQuadU {\n"
     "  float4 dstRect;\n"
     "  float2 vpSize;\n"
     "  float cornerRad;\n"
     "  float pad;\n"
     "};\n"
     "struct AkQuadOut {\n"
     "  float4 pos [[position]];\n"
     "  float2 uv;\n"
     "  float2 localPx;\n"
     "};\n"
     "vertex AkQuadOut ak_quad_vs(uint vid [[vertex_id]], constant AkQuadU &u [[buffer(0)]]) {\n"
     "  float2 c[6] = {\n"
     "    float2(0.0, 0.0), float2(1.0, 0.0), float2(1.0, 1.0),\n"
     "    float2(0.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)\n"
     "  };\n"
     "  float2 uv = c[vid];\n"
     "  float2 px = u.dstRect.xy + uv * u.dstRect.zw;\n"
     "  float2 ndc = float2((px.x / max(u.vpSize.x, 1.0)) * 2.0 - 1.0,\n"
     "                      1.0 - (px.y / max(u.vpSize.y, 1.0)) * 2.0);\n"
     "  AkQuadOut o;\n"
     "  o.pos = float4(ndc, 0.0, 1.0);\n"
     "  o.uv = uv;\n"
     "  o.localPx = uv * u.dstRect.zw;\n"
     "  return o;\n"
     "}\n"
     "fragment float4 ak_quad_fs(AkQuadOut in [[stage_in]],\n"
     "                           constant AkQuadU &u [[buffer(0)]],\n"
     "                           texture2d<float> tex [[texture(0)]],\n"
     "                           sampler samp [[sampler(0)]]) {\n"
     "  float4 col = tex.sample(samp, in.uv);\n"
     "  if (u.cornerRad > 0.5) {\n"
     "    float2 hs = u.dstRect.zw * 0.5;\n"
     "    float2 p = abs(in.localPx - hs) - hs + float2(u.cornerRad);\n"
     "    float d = min(max(p.x, p.y), 0.0) + length(max(p, 0.0)) - u.cornerRad;\n"
     "    float a = smoothstep(0.75, -0.75, d);\n"
     "    col *= a;\n"
     "  }\n"
     "  return col;\n"
     "}\n";

static uint32_t kak_style_to_yozora(NSWindowStyleMask mask)
{
    if (mask == NSWindowStyleMaskBorderless)
        return YZ_STYLE_BORDERLESS;
    uint32_t out = 0u;
    if (mask & NSWindowStyleMaskTitled) out |= YZ_STYLE_TITLED;
    if (mask & NSWindowStyleMaskClosable) out |= YZ_STYLE_CLOSABLE;
    if (mask & NSWindowStyleMaskMiniaturizable) out |= YZ_STYLE_MINIATURIZE;
    if (mask & NSWindowStyleMaskResizable) out |= YZ_STYLE_RESIZABLE;
    if (mask & NSWindowStyleMaskFullSizeContentView) out |= YZ_STYLE_FULL_CONTENT;
    return out ? out : YZ_STYLE_TITLED;
}

@implementation NSWindow {
    NSString *_title;
    NSView *_contentView;
    NSViewController *_contentViewController;
    NSRect _frame;
    NSWindowStyleMask _styleMask;
    NSWindowLevel _level;
    NSBackingStoreType _backingType;
    __unsafe_unretained id<NSWindowDelegate> _delegate;
    NSColor *_backgroundColor;
    __unsafe_unretained NSResponder *_firstResponder;
    NSAppearance *_appearance;
    NSSize _contentAspectRatio;
    NSSize _contentMinSize;
    NSSize _contentMaxSize;
    NSSize _minSize;
    BOOL _releasedWhenClosed;
    __unsafe_unretained NSWindow *_parentWindow;
    NSMutableArray *_childWindows;
    BOOL _opaque;
    BOOL _hasShadow;
    BOOL _movableByWindowBackground;
    BOOL _titlebarAppearsTransparent;
    BOOL _ignoresMouseEvents;
    NSWindowCollectionBehavior _collectionBehavior;
    uint32_t _yozoraRole;
    BOOL _keyWindow;
    BOOL _mainWindow;
    BOOL _visible;
    BOOL _needsComposite;
    BOOL _needsRedrawUI;
    __unsafe_unretained NSView *_mouseDownView;

    CGSConnectionID _cid;
    CGSWindowID _cgsWinID;
    CGSSurfaceID _cgsSurfID;

    /* GPU Compositing & Text State (Double-Buffered Backing + Cross-Queue Sync) */
    id<MTLDevice> _mtlDevice;
    id<MTLCommandQueue> _mtlQueue;
    id<MTLRenderPipelineState> _quadPSO;
    id<MTLSamplerState> _sampler;
    id<MTLTexture> _backingTex[kAkBackBufCnt];
    id<MTLTexture> _cgUploadTex;
    KidoIOSurfaceRef _ioSurf[kAkBackBufCnt];
    id<MTLBuffer> _shmReadBuf[kAkBackBufCnt];
    yz_shm_surf_writer_t _shmWriter[kAkBackBufCnt];
    BOOL _useShmFallback;
    uint8_t _backingTokens[kAkBackBufCnt][YZ_TOKEN_LEN];
    BOOL _backingHasToken[kAkBackBufCnt];
    uint32_t _backingPxFmt[kAkBackBufCnt];
    uint32_t _backingBPR[kAkBackBufCnt];
    uint64_t _slotUIEpoch[kAkBackBufCnt];
    id<MTLCommandBuffer> _slotInFlightCB[kAkBackBufCnt];
    uint32_t _backingSlot;
    uint64_t _uiEpoch;
    id _presentEvent;
    uint64_t _presentSeq;
    uint32_t _physW;
    uint32_t _physH;
    uint32_t _scale120;
    CGContextRef _cgCtx;
    KidoCTMetalSlugRenderer *_slugRenderer;

    /* Automatic Hub-and-Spoke Suisei Semantic IR */
    SuiseiDocument *_suiseiDoc;
    uint64_t _lastPushedRev;
    NSMutableSet *_liveSemIDs;
    NSMutableDictionary *_semToView;
}

@synthesize delegate = _delegate;
@synthesize firstResponder = _firstResponder;
@synthesize keyWindow = _keyWindow;
@synthesize mainWindow = _mainWindow;
@synthesize visible = _visible;
@synthesize appearance = _appearance;
@synthesize contentAspectRatio = _contentAspectRatio;
@synthesize contentMinSize = _contentMinSize;
@synthesize contentMaxSize = _contentMaxSize;
@synthesize minSize = _minSize;
@synthesize releasedWhenClosed = _releasedWhenClosed;
@synthesize parentWindow = _parentWindow;
@synthesize titlebarAppearsTransparent = _titlebarAppearsTransparent;
@synthesize ignoresMouseEvents = _ignoresMouseEvents;
@synthesize collectionBehavior = _collectionBehavior;

- (instancetype)initWithContentRect:(NSRect)contentRect
                          styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backingStoreType
                              defer:(BOOL)flag
{
    return [self initKidoWithContentRect:contentRect
                               styleMask:style
                                 backing:backingStoreType
                                   defer:flag
                        constrainPartial:NO];
}

- (instancetype)initKidoWithContentRect:(NSRect)contentRect
                              styleMask:(NSWindowStyleMask)style
                                backing:(NSBackingStoreType)backingStoreType
                                  defer:(BOOL)flag
                       constrainPartial:(BOOL)constrainPartial
{
    (void)flag;
    self = [super init];
    if (self) {
        [NSApplication sharedApplication];
        [NSApp kidoEnsureYozoraCallbacks];

        _styleMask = style;
        _level = NSNormalWindowLevel;
        _backingType = backingStoreType;
        _opaque = YES;
        _hasShadow = YES;
        _yozoraRole = YZ_WIN_NORMAL;
        _title = @"Window";
        _backgroundColor = KAK_RETAIN([NSColor windowBackgroundColor]);
        _appearance = KAK_RETAIN([NSAppearance currentAppearance]);
        _needsComposite = YES;
        _needsRedrawUI = YES;
        _liveSemIDs = [[NSMutableSet alloc] init];
        _semToView = [[NSMutableDictionary alloc] init];
        _childWindows = [[NSMutableArray alloc] init];
        _releasedWhenClosed = YES;

        if (!isfinite((double)contentRect.size.width) || contentRect.size.width < 1.0)
            contentRect.size.width = 480.0;
        if (!isfinite((double)contentRect.size.height) || contentRect.size.height < 1.0)
            contentRect.size.height = 320.0;

        _frame = [self frameRectForContentRect:contentRect];
        _contentView = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, contentRect.size.width, contentRect.size.height)];
        [_contentView kidoSetWindow:self];
        [_contentView setNextResponder:self];
        _firstResponder = self;

        _cid = CGSMainConnectionID();
        _scale120 = KidoSkyLightGetScale120(_cid);
        if (_scale120 == 0u) _scale120 = YZ_SCALE_1X;

        CGRect disp = CGDisplayBounds(CGMainDisplayID());
        BOOL isTitled = ((style & NSWindowStyleMaskTitled) != 0) && (_yozoraRole != YZ_WIN_STATUS_ITEM);
        CGFloat barH = isTitled ? 26.0 : 0.0;
        if (_yozoraRole != YZ_WIN_STATUS_ITEM &&
            isfinite((double)disp.size.width) && isfinite((double)disp.size.height) &&
            disp.size.width > 0.0 && disp.size.height > barH) {
            CGFloat minX = disp.origin.x;
            CGFloat maxX = disp.origin.x + disp.size.width;
            CGFloat minY = disp.origin.y;
            CGFloat maxY = disp.origin.y + disp.size.height;
            CGFloat visH = disp.size.height - barH;
            CGFloat visMaxY = minY + visH;
            BOOL nonFinite = !isfinite((double)_frame.origin.x) || !isfinite((double)_frame.origin.y);
            BOOL completelyOff = nonFinite ||
                                 (_frame.origin.x + _frame.size.width <= minX) ||
                                 (_frame.origin.x >= maxX) ||
                                 (_frame.origin.y + _frame.size.height <= minY) ||
                                 (_frame.origin.y >= maxY);
            BOOL partiallyOff = completelyOff ||
                                (_frame.origin.x < minX) ||
                                (_frame.origin.x + _frame.size.width > maxX) ||
                                (_frame.origin.y < minY) ||
                                (_frame.origin.y + _frame.size.height > visMaxY);
            if (completelyOff || (constrainPartial && partiallyOff)) {
                _frame.origin.x = minX + floor(fmax(0.0, (disp.size.width - _frame.size.width) * 0.5));
                _frame.origin.y = minY + floor(fmax(0.0, (visH - _frame.size.height) * 0.5));
            }
        } else {
            if (!isfinite((double)_frame.origin.x)) _frame.origin.x = 0.0;
            if (!isfinite((double)_frame.origin.y)) _frame.origin.y = 0.0;
        }
        CGFloat slY = (disp.origin.y + disp.size.height) - (_frame.origin.y + _frame.size.height);
        if (isTitled && slY < 26.0) slY = 26.0;
        CGRect shapeRect = CGRectMake(0.0, 0.0, _frame.size.width, _frame.size.height);
        CGSRegionObj reg = NULL;
        CGSNewRegionWithRect(&shapeRect, &reg);
        CGSNewWindow(_cid, (int)backingStoreType, (float)_frame.origin.x, (float)slY, reg, &_cgsWinID);
        CGSReleaseRegion(reg);
        KidoSkyLightSetWindowStyle(_cid, _cgsWinID, kak_style_to_yozora(style), _yozoraRole);
        CGSAddSurface(_cid, _cgsWinID, &_cgsSurfID);
        CGSSetWindowTitle(_cid, _cgsWinID, (__bridge CFStringRef)_title);

        [self initMetalState];
        [self rebuildBackingForContentSize:contentRect.size];
        [NSApp kidoRegisterWindow:self];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    NSRect r = [coder decodeRectForKey:@"NSWindowRect"];
    if (!isfinite((double)r.size.width) || !isfinite((double)r.size.height) ||
        r.size.width <= 0.0 || r.size.height <= 0.0) {
        r = NSMakeRect(100.0, 100.0, 480.0, 320.0);
    }
    NSWindowStyleMask sm = [coder containsValueForKey:@"NSWindowStyleMask"]
                               ? (NSWindowStyleMask)[coder decodeIntegerForKey:@"NSWindowStyleMask"]
                               : (NSWindowStyleMaskTitled | NSWindowStyleMaskClosable);
    NSBackingStoreType bt = [coder containsValueForKey:@"NSWindowBacking"]
                                ? (NSBackingStoreType)[coder decodeIntegerForKey:@"NSWindowBacking"]
                                : NSBackingStoreBuffered;
    self = [self initKidoWithContentRect:r styleMask:sm backing:bt defer:YES constrainPartial:YES];
    if (self && coder) {
        id title = [coder decodeObjectForKey:@"NSWindowTitle"];
        if ([title isKindOfClass:[NSString class]])
            self.title = (NSString *)title;
        if ([coder containsValueForKey:@"NSTitlebarAppearsTransparent"])
            self.titlebarAppearsTransparent = [coder decodeBoolForKey:@"NSTitlebarAppearsTransparent"];
    }
    return self;
}

- (void)dealloc
{
    [NSApp kidoUnregisterWindow:self];
    if (_cgsWinID != 0u) {
        if (_cgsSurfID != 0u) CGSRemoveSurface(_cid, _cgsWinID, _cgsSurfID);
        CGSReleaseWindow(_cid, _cgsWinID);
        _cgsWinID = 0u;
    }
    if (_cgCtx) CGContextRelease(_cgCtx);
    for (uint32_t i = 0u; i < kAkBackBufCnt; i++) {
        yz_shm_writer_destroy(&_shmWriter[i]);
        KAK_RELEASE(_shmReadBuf[i]);
        if (_ioSurf[i]) KidoIOSurfaceRelease(_ioSurf[i]);
        KAK_RELEASE(_slotInFlightCB[i]);
        KAK_RELEASE(_backingTex[i]);
    }
    KAK_RELEASE(_presentEvent);
    [_contentView kidoSetWindow:nil];
    KAK_RELEASE(_contentView);
    KAK_RELEASE(_contentViewController);
    KAK_RELEASE(_title);
    KAK_RELEASE(_backgroundColor);
    KAK_RELEASE(_appearance);
    KAK_RELEASE(_slugRenderer);
    KAK_RELEASE(_cgUploadTex);
    KAK_RELEASE(_sampler);
    KAK_RELEASE(_quadPSO);
    KAK_RELEASE(_mtlQueue);
    KAK_RELEASE(_mtlDevice);
    KAK_RELEASE(_suiseiDoc);
    for (NSWindow *cw in _childWindows) {
        if (cw->_parentWindow == self)
            cw->_parentWindow = nil;
    }
    KAK_RELEASE(_childWindows);
    KAK_RELEASE(_liveSemIDs);
    KAK_RELEASE(_semToView);
    KAK_SUPER_DEALLOC();
}

- (void)syncWindowFlagsToSkyLight
{
    if (_cgsWinID == 0u) return;
    uint32_t wf = 0u;
    if (_movableByWindowBackground) wf |= YZ_WIN_FLAG_MOVABLE_BG;
    if (!_opaque || (_backgroundColor && _backgroundColor.alphaComponent < 0.99)) wf |= YZ_WIN_FLAG_TRANSPARENT;
    if (!_hasShadow) wf |= YZ_WIN_FLAG_NO_SHADOW;
    KidoSkyLightSetWindowFlags(_cid, _cgsWinID, wf);
}

- (void)kidoConfigureYozoraRole:(uint32_t)role
{
    _yozoraRole = role;
    if (_cgsWinID != 0u)
        KidoSkyLightSetWindowStyle(_cid, _cgsWinID, kak_style_to_yozora(_styleMask), _yozoraRole);
}

- (NSWindowStyleMask)styleMask { return _styleMask; }
- (void)setStyleMask:(NSWindowStyleMask)styleMask
{
    if (_styleMask == styleMask) return;
    _styleMask = styleMask;
    if (_cgsWinID != 0u)
        KidoSkyLightSetWindowStyle(_cid, _cgsWinID, kak_style_to_yozora(_styleMask), _yozoraRole);
    _needsComposite = YES;
    _needsRedrawUI = YES;
}

- (NSWindowLevel)level { return _level; }
- (void)setLevel:(NSWindowLevel)level
{
    if (_level == level) return;
    _level = level;
    if (_cgsWinID != 0u)
        CGSSetWindowLevel(_cid, _cgsWinID, (int32_t)_level);
}

- (BOOL)isOpaque { return _opaque; }
- (void)setOpaque:(BOOL)opaque
{
    if (_opaque == opaque) return;
    _opaque = opaque;
    [self syncWindowFlagsToSkyLight];
    _needsComposite = YES;
    _needsRedrawUI = YES;
}

- (BOOL)hasShadow { return _hasShadow; }
- (void)setHasShadow:(BOOL)hasShadow
{
    if (_hasShadow == hasShadow) return;
    _hasShadow = hasShadow;
    [self syncWindowFlagsToSkyLight];
}

- (BOOL)isMovableByWindowBackground { return _movableByWindowBackground; }
- (void)setMovableByWindowBackground:(BOOL)flag
{
    if (_movableByWindowBackground == flag) return;
    _movableByWindowBackground = flag;
    [self syncWindowFlagsToSkyLight];
}

- (NSColor *)backgroundColor { return _backgroundColor; }
- (void)setBackgroundColor:(NSColor *)backgroundColor
{
    if (_backgroundColor == backgroundColor) return;
    KAK_RELEASE(_backgroundColor);
    _backgroundColor = KAK_RETAIN(backgroundColor ?: [NSColor windowBackgroundColor]);
    [self syncWindowFlagsToSkyLight];
    _needsComposite = YES;
    _needsRedrawUI = YES;
}

- (NSViewController *)contentViewController { return _contentViewController; }
- (void)setContentViewController:(NSViewController *)vc
{
    if (_contentViewController == vc) return;
    KAK_RELEASE(_contentViewController);
    _contentViewController = KAK_RETAIN(vc);
    /* Keep view loading strictly lazy until shown (or if already loaded/visible). */
    if (_contentViewController && (_visible || _contentViewController.isViewLoaded))
        [self kidoAttachContentViewControllerViewIfNeeded];
}

- (void)kidoAttachContentViewControllerViewIfNeeded
{
    if (!_contentViewController) return;
    NSView *v = _contentViewController.view;
    if (v && v != _contentView) {
        NSSize sz = v.frame.size;
        [self setContentView:v];
        if (sz.width > 1.0 && sz.height > 1.0 &&
            (fabs(sz.width - [self contentRectForFrameRect:_frame].size.width) > 1.0 ||
             fabs(sz.height - [self contentRectForFrameRect:_frame].size.height) > 1.0)) {
            [self setContentSize:sz];
        }
        [v layoutSubtreeIfNeeded];
    }
}

- (void)initMetalState
{
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    if (!dev) return;
    _mtlDevice = dev; /* takes +1 */
    _mtlQueue = [_mtlDevice newCommandQueue];
    if ([(id)_mtlDevice respondsToSelector:@selector(newSharedEvent)])
        _presentEvent = [_mtlDevice newSharedEvent];
    else if ([(id)_mtlDevice respondsToSelector:@selector(newEvent)])
        _presentEvent = [_mtlDevice newEvent];

    NSString *devKey = [NSString stringWithFormat:@"%p", (__bridge void *)_mtlDevice];
    pthread_mutex_lock(&gAkQuadPsoLock);
    id<MTLRenderPipelineState> cachedPSO = gAkQuadPsoCache ? gAkQuadPsoCache[devKey] : nil;
    id<MTLSamplerState> cachedSamp = gAkQuadSampCache ? gAkQuadSampCache[devKey] : nil;
    if (cachedPSO) _quadPSO = KAK_RETAIN(cachedPSO);
    if (cachedSamp) _sampler = KAK_RETAIN(cachedSamp);
    pthread_mutex_unlock(&gAkQuadPsoLock);

    if (!_quadPSO) {
        NSError *err = nil;
        id<MTLLibrary> lib = [_mtlDevice newLibraryWithSource:kAkQuadCompMSL options:nil error:&err];
        if (lib) {
            id<MTLFunction> vs = [lib newFunctionWithName:@"ak_quad_vs"];
            id<MTLFunction> fs = [lib newFunctionWithName:@"ak_quad_fs"];
            MTLRenderPipelineDescriptor *desc = [[MTLRenderPipelineDescriptor alloc] init];
            desc.vertexFunction = vs;
            desc.fragmentFunction = fs;
            desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
            desc.colorAttachments[0].blendingEnabled = YES;
            desc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
            desc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
            desc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
            desc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
            _quadPSO = [_mtlDevice newRenderPipelineStateWithDescriptor:desc error:&err];
            KAK_RELEASE(desc);
            KAK_RELEASE(vs);
            KAK_RELEASE(fs);
            KAK_RELEASE(lib);
        }
        if (_quadPSO) {
            pthread_mutex_lock(&gAkQuadPsoLock);
            if (!gAkQuadPsoCache) gAkQuadPsoCache = [[NSMutableDictionary alloc] init];
            gAkQuadPsoCache[devKey] = _quadPSO;
            pthread_mutex_unlock(&gAkQuadPsoLock);
        }
    }

    if (!_sampler) {
        MTLSamplerDescriptor *sd = [[MTLSamplerDescriptor alloc] init];
        sd.minFilter = MTLSamplerMinMagFilterLinear;
        sd.magFilter = MTLSamplerMinMagFilterLinear;
        _sampler = [_mtlDevice newSamplerStateWithDescriptor:sd];
        KAK_RELEASE(sd);
        if (_sampler) {
            pthread_mutex_lock(&gAkQuadPsoLock);
            if (!gAkQuadSampCache) gAkQuadSampCache = [[NSMutableDictionary alloc] init];
            gAkQuadSampCache[devKey] = _sampler;
            pthread_mutex_unlock(&gAkQuadPsoLock);
        }
    }

    _slugRenderer = [[KidoCTMetalSlugRenderer alloc] initWithDevice:_mtlDevice
                                                        pixelFormat:MTLPixelFormatBGRA8Unorm];
}

- (void)rebuildBackingForContentSize:(NSSize)sz
{
    double rw = isfinite((double)sz.width) ? fmin(fmax(1.0, round((double)sz.width)), (double)YZ_SHM_MAX_DIM) : 1.0;
    double rh = isfinite((double)sz.height) ? fmin(fmax(1.0, round((double)sz.height)), (double)YZ_SHM_MAX_DIM) : 1.0;
    uint32_t logW = (uint32_t)rw;
    uint32_t logH = (uint32_t)rh;
    _scale120 = KidoSkyLightGetScale120(_cid);
    if (_scale120 == 0u) _scale120 = YZ_SCALE_1X;
    uint64_t pw64 = ((uint64_t)logW * (uint64_t)_scale120 + (uint64_t)(YZ_SCALE_BASE / 2u)) / (uint64_t)YZ_SCALE_BASE;
    uint64_t ph64 = ((uint64_t)logH * (uint64_t)_scale120 + (uint64_t)(YZ_SCALE_BASE / 2u)) / (uint64_t)YZ_SCALE_BASE;
    if (pw64 < 1ULL) pw64 = 1ULL;
    if (ph64 < 1ULL) ph64 = 1ULL;
    if (pw64 > (uint64_t)YZ_SHM_MAX_DIM) pw64 = (uint64_t)YZ_SHM_MAX_DIM;
    if (ph64 > (uint64_t)YZ_SHM_MAX_DIM) ph64 = (uint64_t)YZ_SHM_MAX_DIM;
    uint32_t pw = (uint32_t)pw64;
    uint32_t ph = (uint32_t)ph64;
    if (pw == _physW && ph == _physH && _cgCtx != NULL)
        return;

    _physW = pw;
    _physH = ph;

    if (_cgCtx) {
        CGContextRelease(_cgCtx);
        _cgCtx = NULL;
    }
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    uint32_t binfo = kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst;
    _cgCtx = CGBitmapContextCreate(NULL, _physW, _physH, 8u, (size_t)_physW * 4u, cs, binfo);
    CGColorSpaceRelease(cs);

    _useShmFallback = NO;
    uint64_t shmBpr64 = (((uint64_t)_physW * 4ULL) + 255ULL) & ~255ULL;
    uint64_t shmTotal64 = shmBpr64 * (uint64_t)_physH;
    BOOL shmFits = (shmBpr64 <= (uint64_t)UINT32_MAX &&
                    shmTotal64 <= (uint64_t)(YZ_SHM_MAX_BYTES - sizeof(yz_shm_surf_hdr_t)));
    uint32_t shmBpr = shmFits ? (uint32_t)shmBpr64 : 0u;

    if (_mtlDevice) {
        KAK_RELEASE(_cgUploadTex);
        MTLTextureDescriptor *ud = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                      width:_physW
                                                                                     height:_physH
                                                                                  mipmapped:NO];
        ud.storageMode = MTLStorageModeShared;
        ud.usage = MTLTextureUsageShaderRead;
        _cgUploadTex = [_mtlDevice newTextureWithDescriptor:ud];

        BOOL canIOSurf = [(id)_mtlDevice respondsToSelector:@selector(kidoSupportsIOSurface)] &&
                         [(id)_mtlDevice kidoSupportsIOSurface];

        MTLTextureDescriptor *bd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                      width:_physW
                                                                                     height:_physH
                                                                                  mipmapped:NO];
        bd.storageMode = MTLStorageModePrivate;
        bd.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;

        for (uint32_t i = 0u; i < kAkBackBufCnt; i++) {
            if (_slotInFlightCB[i]) {
                [_slotInFlightCB[i] waitUntilCompleted];
                KAK_RELEASE(_slotInFlightCB[i]);
                _slotInFlightCB[i] = nil;
            }
            yz_shm_writer_destroy(&_shmWriter[i]);
            KAK_RELEASE(_shmReadBuf[i]);
            _shmReadBuf[i] = nil;
            KAK_RELEASE(_backingTex[i]);
            _backingTex[i] = [_mtlDevice newTextureWithDescriptor:bd];
            if (_ioSurf[i]) {
                KidoIOSurfaceRelease(_ioSurf[i]);
                _ioSurf[i] = NULL;
            }
            _backingHasToken[i] = NO;
            _slotUIEpoch[i] = 0ULL;

            if (_backingTex[i] && canIOSurf) {
                struct kmtl_iosurface_info sinfo;
                memset(&sinfo, 0, sizeof(sinfo));
                if ([(id)_mtlDevice kidoExportTexture:_backingTex[i] outInfo:&sinfo]) {
                    _ioSurf[i] = KidoIOSurfaceCreateWithToken(sinfo.token, sinfo.width, sinfo.height,
                                                              sinfo.pixel_format, sinfo.bytes_per_row);
                    uint8_t tok[YZ_TOKEN_LEN];
                    if (_ioSurf[i] && KidoIOSurfaceGetToken(_ioSurf[i], tok))
                        memcpy(_backingTokens[i], tok, YZ_TOKEN_LEN);
                    else
                        memcpy(_backingTokens[i], sinfo.token, YZ_TOKEN_LEN);
                    _backingPxFmt[i] = sinfo.pixel_format;
                    _backingBPR[i] = sinfo.bytes_per_row;
                    _backingHasToken[i] = YES;
                }
            }
            if (!_backingHasToken[i] && _backingTex[i] && !canIOSurf && shmFits) {
                if (yz_shm_writer_create(&_shmWriter[i], _physW, _physH, shmBpr, 0x42475241u)) {
                    _shmReadBuf[i] = [_mtlDevice newBufferWithLength:(NSUInteger)shmTotal64
                                                             options:MTLResourceStorageModeShared];
                    if (_shmReadBuf[i]) {
                        memcpy(_backingTokens[i], _shmWriter[i].token, YZ_TOKEN_LEN);
                        _backingPxFmt[i] = 0x42475241u;
                        _backingBPR[i] = shmBpr;
                        _backingHasToken[i] = YES;
                        _useShmFallback = YES;
                    } else {
                        yz_shm_writer_destroy(&_shmWriter[i]);
                    }
                }
            }
        }
        _backingSlot = 0u;
        if (_backingHasToken[0]) {
            CGSBindSurface(_cid, _cgsWinID, _cgsSurfID, _physW, _physH,
                           _backingPxFmt[0], _backingBPR[0], _scale120, _backingTokens[0]);
        }
    } else {
        uint64_t cpuBpr64 = (uint64_t)_physW * 4ULL;
        uint64_t cpuTotal64 = cpuBpr64 * (uint64_t)_physH;
        BOOL cpuFits = (cpuBpr64 <= (uint64_t)UINT32_MAX &&
                        cpuTotal64 <= (uint64_t)(YZ_SHM_MAX_BYTES - sizeof(yz_shm_surf_hdr_t)));
        for (uint32_t i = 0u; i < kAkBackBufCnt; i++) {
            yz_shm_writer_destroy(&_shmWriter[i]);
            _backingHasToken[i] = NO;
            _slotUIEpoch[i] = 0ULL;
            if (cpuFits &&
                yz_shm_writer_create(&_shmWriter[i], _physW, _physH, (uint32_t)cpuBpr64, 0x42475241u)) {
                memcpy(_backingTokens[i], _shmWriter[i].token, YZ_TOKEN_LEN);
                _backingPxFmt[i] = 0x42475241u;
                _backingBPR[i] = (uint32_t)cpuBpr64;
                _backingHasToken[i] = YES;
                _useShmFallback = YES;
            }
        }
        if (_backingHasToken[0]) {
            CGSBindSurface(_cid, _cgsWinID, _cgsSurfID, _physW, _physH,
                           _backingPxFmt[0], _backingBPR[0], _scale120, _backingTokens[0]);
        }
        _backingSlot = 0u;
    }
    _uiEpoch++;
    _needsComposite = YES;
    _needsRedrawUI = YES;
}

- (CGFloat)titlebarHeight
{
    if (_styleMask == NSWindowStyleMaskBorderless) return 0.0;
    if ((_styleMask & NSWindowStyleMaskTitled) == 0) return 0.0;
    return (CGFloat)kAkTitlebarH;
}

- (NSRect)contentRectForFrameRect:(NSRect)frameRect
{
    CGFloat th = [self titlebarHeight];
    CGFloat ch = frameRect.size.height > th ? (frameRect.size.height - th) : 0.0;
    return NSMakeRect(frameRect.origin.x, frameRect.origin.y, frameRect.size.width, ch);
}

- (NSRect)frameRectForContentRect:(NSRect)contentRect
{
    CGFloat th = [self titlebarHeight];
    return NSMakeRect(contentRect.origin.x, contentRect.origin.y,
                      contentRect.size.width, contentRect.size.height + th);
}

- (NSString *)title { return _title ?: @""; }
- (void)setTitle:(NSString *)title
{
    NSString *nt = title ? [title copy] : @"";
    KAK_RELEASE(_title);
    _title = nt;
    if (_cgsWinID != 0u)
        CGSSetWindowTitle(_cid, _cgsWinID, (__bridge CFStringRef)_title);
}

- (NSView *)contentView { return _contentView; }
- (void)setContentView:(NSView *)contentView
{
    if (_contentView == contentView) return;
    [_contentView kidoSetWindow:nil];
    KAK_RELEASE(_contentView);
    _contentView = KAK_RETAIN(contentView);
    if (_contentView) {
        NSRect cr = [self contentRectForFrameRect:_frame];
        _contentView.frame = NSMakeRect(0.0, 0.0, cr.size.width, cr.size.height);
        [_contentView kidoSetWindow:self];
        [_contentView setNextResponder:self];
    }
    _needsComposite = YES;
    _needsRedrawUI = YES;
    [self kidoPublishSemanticTree];
}

- (NSRect)frame { return _frame; }
- (NSScreen *)screen { return [NSScreen mainScreen]; }
- (CGFloat)backingScaleFactor { return (CGFloat)_scale120 / (CGFloat)YZ_SCALE_BASE; }
- (NSInteger)windowNumber { return (NSInteger)_cgsWinID; }
- (CGSWindowID)kidoCGSWindowID { return _cgsWinID; }
- (uint32_t)kidoYozoraWindowID { return KidoSkyLightGetYozoraWindowID(_cid, _cgsWinID); }
- (SuiseiDocument *)kidoSuiseiDocument { return _suiseiDoc; }
- (BOOL)canBecomeKeyWindow { return ((_styleMask & (NSWindowStyleMaskTitled | NSWindowStyleMaskResizable)) != 0); }
- (BOOL)canBecomeMainWindow { return ((_styleMask & (NSWindowStyleMaskTitled | NSWindowStyleMaskResizable)) != 0); }
- (NSAppearance *)effectiveAppearance { return _appearance ?: [NSApp effectiveAppearance]; }

- (NSRect)convertRectToScreen:(NSRect)rect
{
    return NSMakeRect(_frame.origin.x + rect.origin.x,
                      _frame.origin.y + rect.origin.y,
                      rect.size.width,
                      rect.size.height);
}

- (void)setFrame:(NSRect)frameRect display:(BOOL)flag
{
    NSRect oldFrame = _frame;
    _frame = frameRect;
    NSRect cr = [self contentRectForFrameRect:_frame];
    if (_contentView)
        _contentView.frame = NSMakeRect(0.0, 0.0, cr.size.width, cr.size.height);

    CGRect disp = CGDisplayBounds(CGMainDisplayID());
    CGFloat slY = disp.size.height - (_frame.origin.y + _frame.size.height);
    if (_yozoraRole != YZ_WIN_STATUS_ITEM && slY < 26.0) slY = 26.0;
    if (_yozoraRole == YZ_WIN_STATUS_ITEM) slY = 0.0;
    CGRect sh = CGRectMake(0.0, 0.0, _frame.size.width, _frame.size.height);
    CGSRegionObj reg = NULL;
    CGSNewRegionWithRect(&sh, &reg);
    CGSSetWindowShape(_cid, _cgsWinID, (float)_frame.origin.x, (float)slY, reg);
    CGSReleaseRegion(reg);

    [self rebuildBackingForContentSize:cr.size];
    if (flag)
        [self display];

    BOOL moved = fabs((double)(oldFrame.origin.x - _frame.origin.x)) > 1e-3 ||
                 fabs((double)(oldFrame.origin.y - _frame.origin.y)) > 1e-3;
    BOOL resized = fabs((double)(oldFrame.size.width - _frame.size.width)) > 1e-3 ||
                   fabs((double)(oldFrame.size.height - _frame.size.height)) > 1e-3;
    if (moved) {
        NSNotification *mn = [NSNotification notificationWithName:NSWindowDidMoveNotification object:self];
        if (_delegate && [_delegate respondsToSelector:@selector(windowDidMove:)])
            [_delegate windowDidMove:mn];
        [[NSNotificationCenter defaultCenter] postNotification:mn];
    }
    if (resized || !moved) {
        NSNotification *n = [NSNotification notificationWithName:NSWindowDidResizeNotification object:self];
        if (_delegate && [_delegate respondsToSelector:@selector(windowDidResize:)])
            [_delegate windowDidResize:n];
        [[NSNotificationCenter defaultCenter] postNotification:n];
    }
    [self kidoPublishSemanticTree];
}

- (void)setFrameOrigin:(NSPoint)point
{
    [self setFrame:NSMakeRect(point.x, point.y, _frame.size.width, _frame.size.height) display:_visible];
}

- (void)setFrameSize:(NSSize)size
{
    [self setFrame:NSMakeRect(_frame.origin.x, _frame.origin.y, size.width, size.height) display:_visible];
}

- (void)setContentSize:(NSSize)size
{
    NSRect nr = [self frameRectForContentRect:NSMakeRect(_frame.origin.x, _frame.origin.y, size.width, size.height)];
    [self setFrame:nr display:YES];
}

- (void)center
{
    NSRect sf = [NSScreen mainScreen].visibleFrame;
    CGFloat x = floor(sf.origin.x + (sf.size.width - _frame.size.width) * 0.5);
    CGFloat y = floor(sf.origin.y + (sf.size.height - _frame.size.height) * 0.5);
    [self setFrame:NSMakeRect(x, y, _frame.size.width, _frame.size.height) display:_visible];
}

- (void)orderFront:(id)sender
{
    (void)sender;
    _visible = YES;
    [self kidoAttachContentViewControllerViewIfNeeded];
    [self syncWindowFlagsToSkyLight];
    if (_level != NSNormalWindowLevel)
        CGSSetWindowLevel(_cid, _cgsWinID, (int32_t)_level);
    CGSOrderWindow(_cid, _cgsWinID, kCGSOrderAbove, 0u);
    uint32_t yzWinID = [self kidoYozoraWindowID];
    if (yzWinID != 0u && _yozoraRole != YZ_WIN_STATUS_ITEM)
        [NSApp kidoSyncMainMenuToWindow:yzWinID];
    [self display];
    if (_yozoraRole != YZ_WIN_STATUS_ITEM)
        [self kidoPublishSemanticTree];
}

- (void)orderFrontRegardless
{
    [self orderFront:nil];
}

- (void)makeKeyWindow
{
    if (_yozoraRole != YZ_WIN_STATUS_ITEM)
        [NSApp kidoSetKeyWindow:self];
}

- (void)makeKeyAndOrderFront:(id)sender
{
    [self orderFront:sender];
    if (_yozoraRole != YZ_WIN_STATUS_ITEM)
        [NSApp kidoSetKeyWindow:self];
}

- (void)addChildWindow:(NSWindow *)childWin ordered:(NSWindowOrderingMode)place
{
    if (!childWin || childWin == self) return;
    if (childWin->_parentWindow && childWin->_parentWindow != self)
        [childWin->_parentWindow removeChildWindow:childWin];
    if (![_childWindows containsObject:childWin])
        [_childWindows addObject:childWin];
    childWin->_parentWindow = self;
    if (_visible && place != NSWindowOut)
        [childWin orderFront:nil];
}

- (void)removeChildWindow:(NSWindow *)childWin
{
    if (!childWin) return;
    if (childWin->_parentWindow == self)
        childWin->_parentWindow = nil;
    [_childWindows removeObject:childWin];
}

- (void)orderOut:(id)sender
{
    (void)sender;
    _visible = NO;
    CGSOrderWindow(_cid, _cgsWinID, kCGSOrderOut, 0u);
}

- (void)close
{
    NSWindow *keepAlive = KAK_AUTORELEASE(KAK_RETAIN(self));
    (void)keepAlive;
    if (_delegate && [_delegate respondsToSelector:@selector(windowShouldClose:)]) {
        if (![_delegate windowShouldClose:self])
            return;
    }
    NSNotification *n = [NSNotification notificationWithName:NSWindowWillCloseNotification object:self];
    if (_delegate && [_delegate respondsToSelector:@selector(windowWillClose:)])
        [_delegate windowWillClose:n];
    [[NSNotificationCenter defaultCenter] postNotification:n];
    [self orderOut:nil];
    if (_parentWindow)
        [_parentWindow removeChildWindow:self];
    [NSApp kidoUnregisterWindow:self];
}

- (void)kidoWillRemoveView:(NSView *)view
{
    if (!view) return;
    if (_firstResponder == view)
        _firstResponder = self;
    if (_mouseDownView == view)
        _mouseDownView = nil;
}

- (void)kidoSetKeyWindowFlag:(BOOL)isKey
{
    BOOL changed = (_keyWindow != isKey);
    _keyWindow = isKey;
    _mainWindow = isKey;
    if (changed && isKey) {
        NSNotification *n = [NSNotification notificationWithName:NSWindowDidBecomeKeyNotification object:self];
        if (_delegate && [_delegate respondsToSelector:@selector(windowDidBecomeKey:)])
            [_delegate windowDidBecomeKey:n];
        [[NSNotificationCenter defaultCenter] postNotification:n];
    }
}

- (BOOL)makeFirstResponder:(NSResponder *)responder
{
    NSResponder *target = responder ?: self;
    if (_firstResponder == target) return YES;
    if (target != self && ![target acceptsFirstResponder]) return NO;
    if (_firstResponder && ![_firstResponder resignFirstResponder]) return NO;
    _firstResponder = target;
    [_firstResponder becomeFirstResponder];
    _needsComposite = YES;
    _needsRedrawUI = YES;
    return YES;
}

- (void)kidoMarkNeedsComposite { _needsComposite = YES; _needsRedrawUI = YES; }
- (void)kidoNotifyHostedMetalPresented { _needsComposite = YES; }
- (void)display { _needsComposite = YES; _needsRedrawUI = YES; [self kidoCompositeIfNeeded]; }
- (void)displayIfNeeded { [self kidoCompositeIfNeeded]; }
- (void)update { [self kidoCompositeIfNeeded]; }

- (void)kidoCompositeIfNeeded
{
    if (!_needsComposite || !_cgCtx || !_contentView)
        return;
    _needsComposite = NO;

    CGFloat scale = [self backingScaleFactor];
    if (scale <= 0.0) scale = 1.0;
    NSColor *bg = _backgroundColor ?: [NSColor windowBackgroundColor];

    /* Pass 1: Only re-rasterize CoreGraphics UI + re-shape Slug text when UI is dirty. */
    if (_needsRedrawUI) {
        _needsRedrawUI = NO;
        CGContextSaveGState(_cgCtx);
        CGContextSetBlendMode(_cgCtx, kCGBlendModeCopy);
        CGContextSetRGBFillColor(_cgCtx, bg.redComponent, bg.greenComponent, bg.blueComponent, bg.alphaComponent);
        CGContextFillRect(_cgCtx, CGRectMake(0.0, 0.0, (CGFloat)_physW, (CGFloat)_physH));
        CGContextSetBlendMode(_cgCtx, kCGBlendModeNormal);
        CGContextScaleCTM(_cgCtx, scale, scale);

        KidoCTMetalSlugSink *sink = nil;
        if (_slugRenderer && _backingTex[0] && _mtlQueue && _quadPSO) {
            [_slugRenderer beginFrameWithViewportWidth:_physW height:_physH];
            sink = KAK_AUTORELEASE([[KidoCTMetalSlugSink alloc] initWithRenderer:_slugRenderer
                                                                     scaleFactor:(float)scale
                                                                  targetHeightPx:_physH]);
            KidoCGContextSetMetalTextSink(_cgCtx, sink);
        } else {
            KidoCGContextSetMetalTextSink(_cgCtx, nil);
        }

        [_contentView kidoDrawRecursiveInContext:_cgCtx];
        KidoCGContextSetMetalTextSink(_cgCtx, nil);
        CGContextRestoreGState(_cgCtx);

        if (_cgUploadTex)
            KidoCGContextUploadDirtyToMTLTexture(_cgCtx, _cgUploadTex);
        _uiEpoch++;
    }

    /* Pass 2: Pure GPU composite pass into double-buffered backing IOSurface. */
    BOOL dualSlot = (_backingTex[1] != nil) &&
                    (!_useShmFallback || (_shmReadBuf[1] != nil && _shmWriter[1].active));
    uint32_t slot = dualSlot ? (_backingSlot % kAkBackBufCnt) : 0u;
    id<MTLTexture> dstTex = _backingTex[slot];
    if (_mtlDevice && _mtlQueue && dstTex && _cgUploadTex && _quadPSO) {
        NSMutableArray *metalViews = [NSMutableArray array];
        [_contentView kidoCollectHostedMetalViews:metalViews];

        BOOL needFullUI = (_slotUIEpoch[slot] != _uiEpoch);
        if (!needFullUI && metalViews.count == 0u)
            return;

        /* Ensure this double-buffer slot's previous GPU pass (2 frames ago) is complete. */
        if (_slotInFlightCB[slot]) {
            [_slotInFlightCB[slot] waitUntilCompleted];
            KAK_RELEASE(_slotInFlightCB[slot]);
            _slotInFlightCB[slot] = nil;
        }

        NSMutableArray *readyViews = [NSMutableArray arrayWithCapacity:metalViews.count];
        NSMutableArray *subTextures = [NSMutableArray arrayWithCapacity:metalViews.count];
        NSMutableArray *subWaitEvents = [NSMutableArray arrayWithCapacity:metalViews.count];
        uint64_t subWaitVals[16];
        NSUInteger subCount = 0u;

        for (NSView *mv in metalViews) {
            if (subCount >= 16u) break;
            id waitEv = nil;
            uint64_t waitVal = 0ULL;
            id<MTLTexture> subTex = [KidoAKMetalHost latestTextureForLayer:(CAMetalLayer *)mv.layer
                                                              outWaitEvent:&waitEv
                                                              outWaitValue:&waitVal];
            if (!subTex) continue;
            [readyViews addObject:mv];
            [subTextures addObject:subTex];
            [subWaitEvents addObject:(waitEv ?: [NSNull null])];
            subWaitVals[subCount++] = waitVal;
        }

        if (!needFullUI && subCount == 0u)
            return;

        id<MTLCommandBuffer> cb = [_mtlQueue commandBuffer];
        if (!cb) return;

        /* Cross-queue GPU barrier: wait for every subview's MTLCommandQueue before sampling. */
        if ([cb respondsToSelector:@selector(encodeWaitForEvent:value:)]) {
            for (NSUInteger i = 0u; i < subCount; i++) {
                id ev = subWaitEvents[i];
                if (ev != [NSNull null] && subWaitVals[i] > 0ULL)
                    [cb encodeWaitForEvent:ev value:subWaitVals[i]];
            }
        }

        MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
        rpd.colorAttachments[0].texture = dstTex;
        rpd.colorAttachments[0].loadAction = needFullUI ? MTLLoadActionClear : MTLLoadActionLoad;
        rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        double clrA = _opaque ? 1.0 : (double)bg.alphaComponent;
        rpd.colorAttachments[0].clearColor = MTLClearColorMake(bg.redComponent * clrA,
                                                               bg.greenComponent * clrA,
                                                               bg.blueComponent * clrA,
                                                               clrA);

        id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
        [enc setViewport:(MTLViewport){ 0.0, 0.0, (double)_physW, (double)_physH, 0.0, 1.0 }];
        [enc setRenderPipelineState:_quadPSO];

        kak_quad_uniforms_t fullU = {
            { 0.0f, 0.0f, (float)_physW, (float)_physH },
            { (float)_physW, (float)_physH },
            0.0f, 0.0f
        };

        CGRect dmgRect = CGRectNull;
        if (needFullUI) {
            /* 2a. Fullscreen CoreGraphics UI texture. */
            [enc setVertexBytes:&fullU length:sizeof(fullU) atIndex:0];
            [enc setFragmentBytes:&fullU length:sizeof(fullU) atIndex:0];
            [enc setFragmentTexture:_cgUploadTex atIndex:0];
            [enc setFragmentSamplerState:_sampler atIndex:0];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
        }

        /* 2b. Composite embedded CAMetalLayer subviews at their exact window frames. */
        CGFloat contentH = _contentView.bounds.size.height;
        for (NSUInteger i = 0u; i < subCount; i++) {
            NSView *mv = readyViews[i];
            id<MTLTexture> subTex = subTextures[i];

            NSRect winRect = [mv convertRect:mv.bounds toView:nil];
            float dx = (float)(winRect.origin.x * scale);
            float dy = (float)((contentH - (winRect.origin.y + winRect.size.height)) * scale);
            float dw = (float)(winRect.size.width * scale);
            float dh = (float)(winRect.size.height * scale);

            if (!needFullUI) {
                /* Scissored incremental update: restore clean card pixels under 1px rounded corners, then draw subview. */
                int32_t sx0 = (int32_t)floorf(dx);
                int32_t sy0 = (int32_t)floorf(dy);
                int32_t sx1 = (int32_t)ceilf(dx + dw);
                int32_t sy1 = (int32_t)ceilf(dy + dh);
                if (sx0 < 0) sx0 = 0;
                if (sy0 < 0) sy0 = 0;
                if (sx1 > (int32_t)_physW) sx1 = (int32_t)_physW;
                if (sy1 > (int32_t)_physH) sy1 = (int32_t)_physH;
                if (sx1 <= sx0 || sy1 <= sy0) continue;
                [enc setScissorRect:(MTLScissorRect){ (NSUInteger)sx0, (NSUInteger)sy0,
                                                      (NSUInteger)(sx1 - sx0), (NSUInteger)(sy1 - sy0) }];
                [enc setVertexBytes:&fullU length:sizeof(fullU) atIndex:0];
                [enc setFragmentBytes:&fullU length:sizeof(fullU) atIndex:0];
                [enc setFragmentTexture:_cgUploadTex atIndex:0];
                [enc setFragmentSamplerState:_sampler atIndex:0];
                [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
                dmgRect = CGRectUnion(dmgRect, CGRectMake((CGFloat)sx0, (CGFloat)sy0,
                                                          (CGFloat)(sx1 - sx0), (CGFloat)(sy1 - sy0)));
            }

            kak_quad_uniforms_t subU = {
                { dx, dy, dw, dh },
                { (float)_physW, (float)_physH },
                (float)(8.0 * scale), 0.0f
            };
            [enc setVertexBytes:&subU length:sizeof(subU) atIndex:0];
            [enc setFragmentBytes:&subU length:sizeof(subU) atIndex:0];
            [enc setFragmentTexture:subTex atIndex:0];
            [enc setFragmentSamplerState:_sampler atIndex:0];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
        }

        if (!needFullUI) {
            [enc setScissorRect:(MTLScissorRect){ 0u, 0u, (NSUInteger)_physW, (NSUInteger)_physH }];
        } else {
            /* 2c. Render all CoreText EN/ZH/JA glyphs via HarfBuzz 15+ hb-gpu Slug Metal MSL! */
            if (_slugRenderer)
                [_slugRenderer encodeIntoRenderEncoder:enc];
            _slotUIEpoch[slot] = _uiEpoch;
        }

        [enc endEncoding];

        uint64_t sigVal = 0ULL;
        if (_useShmFallback && _shmReadBuf[slot] && _shmWriter[slot].active) {
            id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
            [blit copyFromTexture:dstTex
                      sourceSlice:0
                      sourceLevel:0
                     sourceOrigin:MTLOriginMake(0, 0, 0)
                       sourceSize:MTLSizeMake(_physW, _physH, 1)
                         toBuffer:_shmReadBuf[slot]
                destinationOffset:0
           destinationBytesPerRow:_backingBPR[slot]
         destinationBytesPerImage:(NSUInteger)_backingBPR[slot] * (NSUInteger)_physH];
            [blit endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
            yz_shm_writer_publish(&_shmWriter[slot], [_shmReadBuf[slot] contents], _backingBPR[slot]);
        } else {
            if (_presentEvent && [cb respondsToSelector:@selector(encodeSignalEvent:value:)]) {
                sigVal = ++_presentSeq;
                [cb encodeSignalEvent:_presentEvent value:sigVal];
            }
            [cb commit];
            _slotInFlightCB[slot] = KAK_RETAIN(cb);
        }

        if (_backingHasToken[slot]) {
            KidoSkyLightBindSurfaceWithSync(_cid, _cgsWinID, _cgsSurfID, _physW, _physH,
                                            _backingPxFmt[slot], _backingBPR[slot], _scale120,
                                            _backingTokens[slot], 0ULL, sigVal);
        }
        const CGRect *dmgPtr = (!needFullUI && !CGRectIsNull(dmgRect)) ? &dmgRect : NULL;
        CGSFlushSurface(_cid, _cgsWinID, _cgsSurfID, dmgPtr);
        _backingSlot = dualSlot ? (1u - slot) : 0u;
    } else if (_useShmFallback && _cgCtx && _shmWriter[0].active) {
        BOOL cpuDual = _shmWriter[1].active;
        uint32_t cslot = cpuDual ? (_backingSlot % kAkBackBufCnt) : 0u;
        const void *px = CGBitmapContextGetData(_cgCtx);
        uint32_t bpr = (uint32_t)CGBitmapContextGetBytesPerRow(_cgCtx);
        if (px && bpr > 0u && _shmWriter[cslot].active) {
            yz_shm_writer_publish(&_shmWriter[cslot], px, bpr);
            if (_backingHasToken[cslot]) {
                KidoSkyLightBindSurfaceWithSync(_cid, _cgsWinID, _cgsSurfID, _physW, _physH,
                                                _backingPxFmt[cslot], _backingBPR[cslot], _scale120,
                                                _backingTokens[cslot], 0ULL, 0ULL);
            }
            CGSFlushSurface(_cid, _cgsWinID, _cgsSurfID, NULL);
            _backingSlot = cpuDual ? (1u - cslot) : 0u;
        }
    }
}

/* --- Input Event Routing --- */

- (void)sendEvent:(NSEvent *)event
{
    if (!event) return;
    switch (event.type) {
    case NSEventTypeLeftMouseDown: {
        NSView *hit = [_contentView hitTest:event.locationInWindow];
        _mouseDownView = hit;
        if (hit) {
            if ([hit acceptsFirstResponder])
                [self makeFirstResponder:hit];
            [hit mouseDown:event];
        }
        break;
    }
    case NSEventTypeLeftMouseDragged: {
        NSView *target = _mouseDownView ?: [_contentView hitTest:event.locationInWindow];
        if (target) [target mouseDragged:event];
        break;
    }
    case NSEventTypeLeftMouseUp: {
        NSView *target = _mouseDownView ?: [_contentView hitTest:event.locationInWindow];
        _mouseDownView = nil;
        if (target) [target mouseUp:event];
        break;
    }
    case NSEventTypeRightMouseDown: {
        NSView *hit = [_contentView hitTest:event.locationInWindow];
        if (hit) [hit rightMouseDown:event];
        break;
    }
    case NSEventTypeRightMouseUp: {
        NSView *hit = [_contentView hitTest:event.locationInWindow];
        if (hit) [hit rightMouseUp:event];
        break;
    }
    case NSEventTypeMouseMoved: {
        NSView *hit = [_contentView hitTest:event.locationInWindow];
        if (hit) [hit mouseMoved:event];
        break;
    }
    case NSEventTypeScrollWheel: {
        NSView *hit = [_contentView hitTest:event.locationInWindow];
        if (hit) [hit scrollWheel:event];
        break;
    }
    case NSEventTypeKeyDown:
        if (_firstResponder && _firstResponder != self)
            [_firstResponder keyDown:event];
        else
            [self keyDown:event];
        break;
    case NSEventTypeKeyUp:
        if (_firstResponder && _firstResponder != self)
            [_firstResponder keyUp:event];
        else
            [self keyUp:event];
        break;
    case NSEventTypeFlagsChanged:
        if (_firstResponder && _firstResponder != self)
            [_firstResponder flagsChanged:event];
        else
            [self flagsChanged:event];
        break;
    default:
        break;
    }
}

- (void)kidoHandleYozoraWindowConfig:(yz_win_config_t)cfg
{
    NSRect oldFrame = _frame;
    CGRect disp = CGDisplayBounds(CGMainDisplayID());
    CGFloat akY = disp.size.height - ((CGFloat)cfg.logical_bounds.y + (CGFloat)cfg.logical_bounds.h);
    _frame = NSMakeRect((CGFloat)cfg.logical_bounds.x, akY,
                        (CGFloat)cfg.logical_bounds.w, (CGFloat)cfg.logical_bounds.h);
    NSRect cr = [self contentRectForFrameRect:_frame];
    if (_contentView)
        _contentView.frame = NSMakeRect(0.0, 0.0, cr.size.width, cr.size.height);
    [self rebuildBackingForContentSize:cr.size];
    if (fabs((double)(oldFrame.origin.x - _frame.origin.x)) > 1e-3 ||
        fabs((double)(oldFrame.origin.y - _frame.origin.y)) > 1e-3) {
        NSNotification *mn = [NSNotification notificationWithName:NSWindowDidMoveNotification object:self];
        if (_delegate && [_delegate respondsToSelector:@selector(windowDidMove:)])
            [_delegate windowDidMove:mn];
        [[NSNotificationCenter defaultCenter] postNotification:mn];
    }
    if (fabs((double)(oldFrame.size.width - _frame.size.width)) > 1e-3 ||
        fabs((double)(oldFrame.size.height - _frame.size.height)) > 1e-3) {
        NSNotification *rn = [NSNotification notificationWithName:NSWindowDidResizeNotification object:self];
        if (_delegate && [_delegate respondsToSelector:@selector(windowDidResize:)])
            [_delegate windowDidResize:rn];
        [[NSNotificationCenter defaultCenter] postNotification:rn];
    }
}

/* --- Automatic Hub-and-Spoke Suisei Semantic IR Projection (Zero App Code!) --- */

- (void)kidoWalkViewForSuisei:(NSView *)view
                      parentID:(uint64_t)parentID
                      indexPtr:(uint32_t *)idxPtr
                      contentH:(CGFloat)contentH
                       nextIDs:(NSMutableSet *)nextIDs
{
    if (!view || view.isHidden) return;

    uint64_t curParent = parentID;
    suisei_role_t role = SUISEI_ROLE_UNKNOWN;
    NSString *label = nil;
    NSString *value = nil;
    uint32_t states = SUISEI_ST_READY;
    uint32_t actions = 0u;

    if ([view isKindOfClass:[NSPopUpButton class]]) {
        NSPopUpButton *pb = (NSPopUpButton *)view;
        role = SUISEI_ROLE_MENU;
        label = pb.identifier.length > 0u ? pb.identifier : @"PopUpButton";
        value = pb.titleOfSelectedItem ?: @"";
        if (!pb.isEnabled) states |= SUISEI_ST_DISABLED;
        actions = SUISEI_ACT_PRESS | SUISEI_ACT_SELECT | SUISEI_ACT_SET_VALUE | SUISEI_ACT_FOCUS;
    } else if ([view isKindOfClass:[NSButton class]]) {
        NSButton *b = (NSButton *)view;
        if (b.buttonType == NSButtonTypeSwitch)
            role = SUISEI_ROLE_CHECKBOX;
        else if (b.buttonType == NSButtonTypeRadio)
            role = SUISEI_ROLE_RADIO;
        else
            role = SUISEI_ROLE_BUTTON;
        label = b.title.length > 0u ? b.title : @"Button";
        value = (b.state == NSControlStateValueOn) ? @"on" : @"off";
        if (!b.isEnabled) states |= SUISEI_ST_DISABLED;
        if (b.state == NSControlStateValueOn) states |= SUISEI_ST_CHECKED;
        if (_firstResponder == b) states |= SUISEI_ST_FOCUSED;
        actions = SUISEI_ACT_PRESS | SUISEI_ACT_FOCUS;
    } else if ([view isKindOfClass:[NSColorWell class]]) {
        NSColorWell *cw = (NSColorWell *)view;
        NSColor *c = cw.color;
        role = SUISEI_ROLE_BUTTON;
        label = cw.identifier.length > 0u ? cw.identifier : @"ColorWell";
        value = [NSString stringWithFormat:@"#%02x%02x%02x%02x",
                 (unsigned)llround(fmin(1.0, fmax(0.0, c.redComponent)) * 255.0),
                 (unsigned)llround(fmin(1.0, fmax(0.0, c.greenComponent)) * 255.0),
                 (unsigned)llround(fmin(1.0, fmax(0.0, c.blueComponent)) * 255.0),
                 (unsigned)llround(fmin(1.0, fmax(0.0, c.alphaComponent)) * 255.0)];
        if (!cw.isEnabled) states |= SUISEI_ST_DISABLED;
        actions = SUISEI_ACT_PRESS | SUISEI_ACT_SET_VALUE | SUISEI_ACT_FOCUS;
    } else if ([view isKindOfClass:[NSTableView class]]) {
        NSTableView *tv = (NSTableView *)view;
        role = SUISEI_ROLE_LIST;
        label = tv.identifier.length > 0u ? tv.identifier : @"TableView";
        value = [NSString stringWithFormat:@"rows=%ld sel=%ld", (long)tv.numberOfRows, (long)tv.selectedRow];
        actions = SUISEI_ACT_SELECT | SUISEI_ACT_FOCUS;
    } else if ([view isKindOfClass:[NSScrollView class]]) {
        role = SUISEI_ROLE_SCROLL;
        label = view.identifier.length > 0u ? view.identifier : @"ScrollView";
        value = @"";
        actions = SUISEI_ACT_SCROLL;
    } else if ([view isKindOfClass:[NSTextField class]]) {
        NSTextField *tf = (NSTextField *)view;
        if (tf.isEditable) {
            role = SUISEI_ROLE_TEXT_FIELD;
            label = tf.placeholderString.length > 0u ? tf.placeholderString
                  : (tf.identifier.length > 0u ? tf.identifier : @"TextField");
            actions = SUISEI_ACT_SET_VALUE | SUISEI_ACT_FOCUS;
        } else {
            role = SUISEI_ROLE_LABEL;
            label = tf.identifier.length > 0u ? tf.identifier : @"Label";
            actions = 0u;
        }
        value = tf.stringValue;
        if (!tf.isEnabled) states |= SUISEI_ST_DISABLED;
        if (_firstResponder == tf) states |= SUISEI_ST_FOCUSED;
    } else if (view.layer && [view.layer isKindOfClass:[CAMetalLayer class]]) {
        role = SUISEI_ROLE_CANVAS;
        label = view.identifier.length > 0u ? view.identifier : @"MetalCanvas";
        value = @"CAMetalLayer";
        actions = SUISEI_ACT_FOCUS;
    }

    if (role != SUISEI_ROLE_UNKNOWN) {
        NSRect wr = [view convertRect:view.bounds toView:nil];
        suisei_rect_t sb = {
            (int32_t)llround(wr.origin.x),
            (int32_t)llround(contentH - (wr.origin.y + wr.size.height)),
            (int32_t)llround(wr.size.width),
            (int32_t)llround(wr.size.height)
        };
        uint32_t ordinal = (*idxPtr)++;
        NSString *key = [NSString stringWithFormat:@"ak_%u_%u", (unsigned)role, ordinal];
        uint64_t sid = [_suiseiDoc upsertNodeWithParent:parentID
                                                   role:role
                                             identifier:view.identifier
                                                  label:label
                                                  value:value
                                                    key:key
                                                 states:states
                                                actions:actions
                                                 bounds:sb];
        [nextIDs addObject:@(sid)];
        _semToView[@(sid)] = view;
        curParent = sid;
    }

    for (NSView *sub in view.subviews) {
        [self kidoWalkViewForSuisei:sub
                           parentID:curParent
                           indexPtr:idxPtr
                           contentH:contentH
                            nextIDs:nextIDs];
    }
}

- (void)kidoPublishSemanticTree
{
    uint32_t yzWinID = [self kidoYozoraWindowID];
    uint32_t docWinID = yzWinID != 0u ? yzWinID : _cgsWinID;
    if (!_suiseiDoc || _suiseiDoc.windowID != docWinID) {
        KAK_RELEASE(_suiseiDoc);
        NSString *appID = [[NSProcessInfo processInfo] processName] ?: @"sh.kido.appkit";
        _suiseiDoc = [[SuiseiDocument alloc] initWithAppID:appID windowID:docWinID];
        _lastPushedRev = 0ULL;
        [_liveSemIDs removeAllObjects];
    }

    NSMutableSet *nextIDs = [NSMutableSet set];
    [_semToView removeAllObjects];
    uint32_t ordinal = 0u;
    CGFloat contentH = _contentView ? _contentView.bounds.size.height : 0.0;
    [self kidoWalkViewForSuisei:_contentView
                       parentID:0ULL
                       indexPtr:&ordinal
                       contentH:contentH
                        nextIDs:nextIDs];

    for (NSNumber *oldID in [_liveSemIDs allObjects]) {
        if (![nextIDs containsObject:oldID])
            [_suiseiDoc removeNode:oldID.unsignedLongLongValue];
    }
    [_liveSemIDs removeAllObjects];
    for (NSNumber *nid in [nextIDs allObjects])
        [_liveSemIDs addObject:nid];

    SuiseiDiff *committed = [_suiseiDoc commitRevision];
    (void)committed;
    YozoraClient *cli = KidoSkyLightGetYozoraClient(_cid);
    if (cli && cli.connected && yzWinID != 0u) {
        SuiseiDiff *delta = [_suiseiDoc diffSinceRev:_lastPushedRev];
        if (delta && (delta.ops.count > 0u || _lastPushedRev == 0ULL)) {
            if ([cli pushSemanticDiff:delta])
                _lastPushedRev = delta.rev;
        }
    }
}

- (void)kidoHandleSemanticAction:(yz_sem_action_t)act value:(NSString *)val
{
    if (!_suiseiDoc)
        [self kidoPublishSemanticTree];

    uint64_t checkRev = (act.expected_rev != 0ULL && act.expected_rev == _lastPushedRev)
                            ? _suiseiDoc.rev
                            : act.expected_rev;
    suisei_status_t st = [_suiseiDoc validateActionTarget:act.sem_id
                                                   action:act.action
                                              expectedRev:checkRev];
    NSView *targetView = (st == SUISEI_OK) ? _semToView[@(act.sem_id)] : nil;
    if (!targetView && st == SUISEI_OK)
        st = SUISEI_ERR_STALE_TARGET;

    if (st == SUISEI_OK && targetView) {
        if ([targetView isKindOfClass:[NSPopUpButton class]]) {
            NSPopUpButton *pb = (NSPopUpButton *)targetView;
            if ((act.action & (SUISEI_ACT_SET_VALUE | SUISEI_ACT_SELECT)) && val.length > 0u) {
                [pb selectItemWithTitle:val];
                [pb sendAction:pb.action to:pb.target];
            } else if (act.action & SUISEI_ACT_PRESS) {
                [pb performClick:nil];
            }
        } else if ([targetView isKindOfClass:[NSColorWell class]]) {
            NSColorWell *cw = (NSColorWell *)targetView;
            if ((act.action & SUISEI_ACT_SET_VALUE) && val.length >= 7u && [val hasPrefix:@"#"]) {
                unsigned int r = 0, g = 0, b = 0, a = 255;
                int n = sscanf(val.UTF8String + 1, "%02x%02x%02x%02x", &r, &g, &b, &a);
                if (n >= 3) {
                    cw.color = [NSColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:(n == 4 ? a / 255.0 : 1.0)];
                    [cw sendAction:cw.action to:cw.target];
                }
            } else if (act.action & SUISEI_ACT_PRESS) {
                [cw performClick:nil];
            }
        } else if ([targetView isKindOfClass:[NSTableView class]] && (act.action & SUISEI_ACT_SELECT)) {
            NSTableView *tv = (NSTableView *)targetView;
            NSInteger row = val.length > 0u ? [val integerValue] : 0;
            if (row >= 0 && row < tv.numberOfRows) {
                [tv selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
                [tv sendAction:tv.action to:tv.target];
            }
        } else if ((act.action & SUISEI_ACT_PRESS) && [targetView isKindOfClass:[NSButton class]]) {
            [(NSButton *)targetView performClick:nil];
        } else if ((act.action & SUISEI_ACT_SET_VALUE) && [targetView isKindOfClass:[NSTextField class]]) {
            NSTextField *tf = (NSTextField *)targetView;
            [tf setStringValue:(val ?: @"")];
            [tf sendAction:tf.action to:tf.target];
            NSNotification *n = [NSNotification notificationWithName:NSControlTextDidChangeNotification object:tf];
            if (tf.delegate && [tf.delegate respondsToSelector:@selector(controlTextDidChange:)])
                [tf.delegate controlTextDidChange:n];
            [[NSNotificationCenter defaultCenter] postNotification:n];
        } else if (act.action & SUISEI_ACT_FOCUS) {
            [self makeKeyAndOrderFront:nil];
            [self makeFirstResponder:targetView];
        } else {
            st = SUISEI_ERR_INVAL;
        }
    }

    [self kidoPublishSemanticTree];
    [self kidoCompositeIfNeeded];

    YozoraClient *cli = KidoSkyLightGetYozoraClient(_cid);
    if (cli && cli.connected) {
        yz_sem_result_t res;
        memset(&res, 0, sizeof(res));
        res.status = (int32_t)st;
        res.window_id = [self kidoYozoraWindowID];
        res.sem_id = act.sem_id;
        res.current_rev = _lastPushedRev ? _lastPushedRev : (_suiseiDoc ? _suiseiDoc.rev : 0ULL);
        [cli replySemanticResult:res];
    }
}

@end

/* --- NSPanel --- */

@implementation NSPanel {
    BOOL _floatingPanel;
    BOOL _becomesKeyOnlyIfNeeded;
    BOOL _worksWhenModal;
    BOOL _hidesOnDeactivate;
}

@synthesize becomesKeyOnlyIfNeeded = _becomesKeyOnlyIfNeeded;
@synthesize worksWhenModal = _worksWhenModal;
@synthesize hidesOnDeactivate = _hidesOnDeactivate;

- (instancetype)initWithContentRect:(NSRect)contentRect
                          styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backingStoreType
                              defer:(BOOL)flag
{
    self = [super initWithContentRect:contentRect
                            styleMask:style
                              backing:backingStoreType
                                defer:flag];
    if (self) {
        _floatingPanel = ((style & (NSWindowStyleMaskUtilityWindow |
                                    NSWindowStyleMaskNonactivatingPanel |
                                    NSWindowStyleMaskHUDWindow)) != 0);
        if (_floatingPanel)
            self.level = NSFloatingWindowLevel;
        _hidesOnDeactivate = YES;
    }
    return self;
}

- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }

- (BOOL)isFloatingPanel { return _floatingPanel; }

- (void)setFloatingPanel:(BOOL)floatingPanel
{
    _floatingPanel = floatingPanel;
    self.level = floatingPanel ? NSFloatingWindowLevel : NSNormalWindowLevel;
}

@end
