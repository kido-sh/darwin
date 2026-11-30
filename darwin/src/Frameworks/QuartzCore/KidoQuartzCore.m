/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoQuartzCoreInternal.h"
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <mach/mach_time.h>
#include <math.h>
#include <objc/message.h>
#include <stdlib.h>
#include <string.h>

/* --- Exported constants --- */

CAShapeLayerFillRule const kCAFillRuleNonZero = @"non-zero";
CAShapeLayerFillRule const kCAFillRuleEvenOdd = @"even-odd";
CAShapeLayerLineJoin const kCALineJoinMiter   = @"miter";
CAShapeLayerLineJoin const kCALineJoinRound   = @"round";
CAShapeLayerLineJoin const kCALineJoinBevel   = @"bevel";
CAShapeLayerLineCap  const kCALineCapButt     = @"butt";
CAShapeLayerLineCap  const kCALineCapRound    = @"round";
CAShapeLayerLineCap  const kCALineCapSquare   = @"square";

CALayerContentsGravity const kCAGravityCenter           = @"center";
CALayerContentsGravity const kCAGravityTop              = @"top";
CALayerContentsGravity const kCAGravityBottom           = @"bottom";
CALayerContentsGravity const kCAGravityLeft             = @"left";
CALayerContentsGravity const kCAGravityRight            = @"right";
CALayerContentsGravity const kCAGravityTopLeft          = @"topLeft";
CALayerContentsGravity const kCAGravityTopRight         = @"topRight";
CALayerContentsGravity const kCAGravityBottomLeft       = @"bottomLeft";
CALayerContentsGravity const kCAGravityBottomRight      = @"bottomRight";
CALayerContentsGravity const kCAGravityResize           = @"resize";
CALayerContentsGravity const kCAGravityResizeAspect     = @"resizeAspect";
CALayerContentsGravity const kCAGravityResizeAspectFill = @"resizeAspectFill";

CAMediaTimingFunctionName const kCAMediaTimingFunctionLinear        = @"linear";
CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseIn        = @"easeIn";
CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseOut       = @"easeOut";
CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseInEaseOut = @"easeInEaseOut";
CAMediaTimingFunctionName const kCAMediaTimingFunctionDefault       = @"default";

CAMediaTimingFillMode const kCAFillModeForwards  = @"forwards";
CAMediaTimingFillMode const kCAFillModeBackwards = @"backwards";
CAMediaTimingFillMode const kCAFillModeBoth      = @"both";
CAMediaTimingFillMode const kCAFillModeRemoved   = @"removed";

NSString *const kCATransactionAnimationDuration       = @"animationDuration";
NSString *const kCATransactionDisableActions          = @"disableActions";
NSString *const kCATransactionAnimationTimingFunction = @"animationTimingFunction";
NSString *const kCATransactionCompletionBlock         = @"completionBlock";

const CATransform3D CATransform3DIdentity = {
    1.0, 0.0, 0.0, 0.0,
    0.0, 1.0, 0.0, 0.0,
    0.0, 0.0, 1.0, 0.0,
    0.0, 0.0, 0.0, 1.0
};

const CAFrameRateRange CAFrameRateRangeDefault = { 0.0f, 0.0f, 0.0f };

enum {
    kInitHandlerCap  = 4,
    kMinDrawables    = 2,
    kMaxDrawables    = 3,
    kDefDrawables    = 3,
    kMinScaleMilli   = 500,
    kIOSurfAbiMagic  = 0x4B494F53u, /* "KIOS" */
    kIOSurfAbiVer    = 1u,
    kDefDisplayHz    = 60,
    kMaxDisplayHz    = 1000,
    kMinDisplayHz    = 1,
};

static const double kSecPerNs       = 1e-9;
static const double kNsPerSec       = 1e9;
static const double kScaleMilliDiv  = 1000.0;
static const CGFloat kDefLineWidth  = 1.0;
static const CGFloat kDefMiterLimit = 10.0;
static const CGFloat kDefAnchor     = 0.5;
static const CFTimeInterval kDefTxDuration = 0.25;

/* Mirror of kido_iosurface_abi_t at offset 0 of clean-room IOSurface objects. */
typedef struct {
    uintptr_t _cf_isa;
    uint64_t _cf_info;
    uint32_t magic;
    uint32_t version;
    uint32_t width;
    uint32_t height;
    uint32_t pixel_format;
    uint32_t bytes_per_row;
    uint32_t bytes_per_elem;
    uint32_t has_token;
    uint8_t token[16];
} kca_iosurf_abi_t;

/* --- CATransform3D & CAFrameRateRange C helpers --- */

BOOL
CATransform3DIsIdentity(CATransform3D t)
{
    return CATransform3DEqualToTransform(t, CATransform3DIdentity);
}

BOOL
CATransform3DEqualToTransform(CATransform3D a, CATransform3D b)
{
    return (a.m11 == b.m11 && a.m12 == b.m12 && a.m13 == b.m13 && a.m14 == b.m14 &&
            a.m21 == b.m21 && a.m22 == b.m22 && a.m23 == b.m23 && a.m24 == b.m24 &&
            a.m31 == b.m31 && a.m32 == b.m32 && a.m33 == b.m33 && a.m34 == b.m34 &&
            a.m41 == b.m41 && a.m42 == b.m42 && a.m43 == b.m43 && a.m44 == b.m44)
               ? YES
               : NO;
}

CATransform3D
CATransform3DMakeTranslation(CGFloat tx, CGFloat ty, CGFloat tz)
{
    CATransform3D t = CATransform3DIdentity;
    t.m41 = tx;
    t.m42 = ty;
    t.m43 = tz;
    return t;
}

CATransform3D
CATransform3DMakeScale(CGFloat sx, CGFloat sy, CGFloat sz)
{
    CATransform3D t = CATransform3DIdentity;
    t.m11 = sx;
    t.m22 = sy;
    t.m33 = sz;
    return t;
}

CATransform3D
CATransform3DMakeRotation(CGFloat angle, CGFloat x, CGFloat y, CGFloat z)
{
    CGFloat len = sqrt(x * x + y * y + z * z);
    if (len == 0.0 || !isfinite(len))
        return CATransform3DIdentity;
    x /= len;
    y /= len;
    z /= len;
    CGFloat c = cos(angle);
    CGFloat s = sin(angle);
    CGFloat ic = 1.0 - c;
    CATransform3D t = CATransform3DIdentity;
    t.m11 = x * x * ic + c;
    t.m12 = x * y * ic + z * s;
    t.m13 = x * z * ic - y * s;
    t.m21 = y * x * ic - z * s;
    t.m22 = y * y * ic + c;
    t.m23 = y * z * ic + x * s;
    t.m31 = z * x * ic + y * s;
    t.m32 = z * y * ic - x * s;
    t.m33 = z * z * ic + c;
    return t;
}

CATransform3D
CATransform3DConcat(CATransform3D a, CATransform3D b)
{
    const CGFloat *am = &a.m11;
    const CGFloat *bm = &b.m11;
    CATransform3D out;
    CGFloat *om = &out.m11;
    for (int r = 0; r < 4; r++) {
        for (int c = 0; c < 4; c++) {
            om[r * 4 + c] =
                am[r * 4 + 0] * bm[0 * 4 + c] +
                am[r * 4 + 1] * bm[1 * 4 + c] +
                am[r * 4 + 2] * bm[2 * 4 + c] +
                am[r * 4 + 3] * bm[3 * 4 + c];
        }
    }
    return out;
}

CAFrameRateRange
CAFrameRateRangeMake(float minimum, float maximum, float preferred)
{
    CAFrameRateRange r = { minimum, maximum, preferred };
    return r;
}

BOOL
CAFrameRateRangeIsEqualToRange(CAFrameRateRange range, CAFrameRateRange other)
{
    return (range.minimum == other.minimum &&
            range.maximum == other.maximum &&
            range.preferred == other.preferred)
               ? YES
               : NO;
}

/* --- Optional runtime hooks into CoreGraphics and IOSurface --- */

typedef CGPathRef (*kca_path_copy_fn)(CGPathRef);
typedef void (*kca_path_release_fn)(CGPathRef);
typedef CGColorRef (*kca_color_retain_fn)(CGColorRef);
typedef void (*kca_color_release_fn)(CGColorRef);
typedef CGColorRef (*kca_color_rgb_fn)(CGFloat, CGFloat, CGFloat, CGFloat);

typedef void *(*kca_iosurf_retain_fn)(void *);
typedef void (*kca_iosurf_release_fn)(void *);
typedef size_t (*kca_iosurf_dim_fn)(void *);
typedef uint32_t (*kca_iosurf_u32_fn)(void *);
typedef bool (*kca_iosurf_tok_fn)(void *, uint8_t[16]);

typedef struct {
    kca_path_copy_fn pathCopy;
    kca_path_copy_fn pathRetain;
    kca_path_release_fn pathRelease;
    kca_color_retain_fn colorRetain;
    kca_color_release_fn colorRelease;
    kca_color_rgb_fn colorCreateRGB;
    kca_iosurf_retain_fn iosurfRetain;
    kca_iosurf_release_fn iosurfRelease;
    kca_iosurf_dim_fn iosurfGetWidth;
    kca_iosurf_dim_fn iosurfGetHeight;
    kca_iosurf_u32_fn iosurfGetPixelFormat;
    kca_iosurf_dim_fn iosurfGetBytesPerRow;
    kca_iosurf_tok_fn iosurfGetToken;
} kca_hooks_t;

static const kca_hooks_t *
kcaResolveHooks(void)
{
    static kca_hooks_t sHooks;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        sHooks.pathCopy = (kca_path_copy_fn)dlsym(RTLD_DEFAULT, "CGPathCreateCopy");
        sHooks.pathRetain = (kca_path_copy_fn)dlsym(RTLD_DEFAULT, "CGPathRetain");
        sHooks.pathRelease = (kca_path_release_fn)dlsym(RTLD_DEFAULT, "CGPathRelease");
        sHooks.colorRetain = (kca_color_retain_fn)dlsym(RTLD_DEFAULT, "CGColorRetain");
        sHooks.colorRelease = (kca_color_release_fn)dlsym(RTLD_DEFAULT, "CGColorRelease");
        sHooks.colorCreateRGB = (kca_color_rgb_fn)dlsym(RTLD_DEFAULT, "CGColorCreateGenericRGB");
        sHooks.iosurfRetain = (kca_iosurf_retain_fn)dlsym(RTLD_DEFAULT, "KidoIOSurfaceRetain");
        sHooks.iosurfRelease = (kca_iosurf_release_fn)dlsym(RTLD_DEFAULT, "KidoIOSurfaceRelease");
        sHooks.iosurfGetWidth = (kca_iosurf_dim_fn)dlsym(RTLD_DEFAULT, "IOSurfaceGetWidth");
        sHooks.iosurfGetHeight = (kca_iosurf_dim_fn)dlsym(RTLD_DEFAULT, "IOSurfaceGetHeight");
        sHooks.iosurfGetPixelFormat = (kca_iosurf_u32_fn)dlsym(RTLD_DEFAULT, "IOSurfaceGetPixelFormat");
        sHooks.iosurfGetBytesPerRow = (kca_iosurf_dim_fn)dlsym(RTLD_DEFAULT, "IOSurfaceGetBytesPerRow");
        sHooks.iosurfGetToken = (kca_iosurf_tok_fn)dlsym(RTLD_DEFAULT, "KidoIOSurfaceGetToken");
    });
    return &sHooks;
}

static BOOL
kcaIsKidoIOSurface(const void *ptr)
{
    if (!ptr)
        return NO;
    uintptr_t addr = (uintptr_t)ptr;
    /* Reject low/unaligned pointers and ObjC tagged pointers (bit 0 or bit 63 set) BEFORE dereferencing. */
    if (addr < 4096u || (addr & 0x7u) != 0 || (addr & (1ULL << 63)) != 0)
        return NO;
    typedef bool (*kca_is_tagged_fn)(const void *);
    static kca_is_tagged_fn sIsTagged = NULL;
    static dispatch_once_t sTagOnce;
    dispatch_once(&sTagOnce, ^{
        sIsTagged = (kca_is_tagged_fn)dlsym(RTLD_DEFAULT, "_objc_isTaggedPointer");
    });
    if (sIsTagged && sIsTagged(ptr))
        return NO;
    /* Clean-room KidoIOSurface is a real CFRuntime object (16-byte CFRuntimeBase followed by "KIOS").
     * Never read past offset 16 of an arbitrary ObjC object (which may be only 16 bytes wide). */
    const kca_iosurf_abi_t *abi = (const kca_iosurf_abi_t *)ptr;
#ifdef __PUREDARWIN__
    if (abi->_cf_isa == 0u)
        return NO;
#endif
    if (abi->_cf_isa != 0u) {
        typedef CFTypeID (*kca_iosurf_typeid_fn)(void);
        static kca_iosurf_typeid_fn sGetTypeID = NULL;
        static dispatch_once_t sTypeOnce;
        dispatch_once(&sTypeOnce, ^{
            sGetTypeID = (kca_iosurf_typeid_fn)dlsym(RTLD_DEFAULT, "KidoIOSurfaceGetTypeID");
            if (!sGetTypeID)
                sGetTypeID = (kca_iosurf_typeid_fn)dlsym(RTLD_DEFAULT, "IOSurfaceGetTypeID");
        });
        if (!sGetTypeID || CFGetTypeID((CFTypeRef)ptr) != sGetTypeID())
            return NO;
    }
    return (abi->magic == kIOSurfAbiMagic && abi->version == kIOSurfAbiVer) ? YES : NO;
}

static void *kcaRetainIOSurface(void *surface);
static void kcaReleaseIOSurface(void *surface);

/* Real ObjC wrapper for non-ObjC KidoIOSurfaceRef returned from -contents so ARC
 * objc_retain/objc_release and concurrent MRC swaps never crash or UAF. */
@interface KidoCAIOSurfaceBox : NSObject {
    void *_surface;
}
- (instancetype)initWithSurface:(void *)surface;
- (void *)surface;
@end

@implementation KidoCAIOSurfaceBox

- (instancetype)initWithSurface:(void *)surface
{
    self = [super init];
    if (self) {
        _surface = kcaRetainIOSurface(surface);
    }
    return self;
}

- (void)dealloc
{
    kcaReleaseIOSurface(_surface);
    _surface = NULL;
    [super dealloc];
}

- (void *)surface
{
    return _surface;
}

- (BOOL)isEqual:(id)object
{
    if (object == self)
        return YES;
    if ([object isKindOfClass:[KidoCAIOSurfaceBox class]])
        return _surface == ((KidoCAIOSurfaceBox *)object)->_surface;
    return NO;
}

- (NSUInteger)hash
{
    return (NSUInteger)(uintptr_t)_surface;
}

@end

static void *
kcaRetainIOSurface(void *surface)
{
    if (!surface)
        return NULL;
    if (kcaIsKidoIOSurface(surface)) {
        const kca_hooks_t *h = kcaResolveHooks();
        if (h->iosurfRetain)
            return h->iosurfRetain(surface);
        return surface;
    }
    return (void *)CFRetain((CFTypeRef)surface);
}

static void
kcaReleaseIOSurface(void *surface)
{
    if (!surface)
        return;
    if (kcaIsKidoIOSurface(surface)) {
        const kca_hooks_t *h = kcaResolveHooks();
        if (h->iosurfRelease)
            h->iosurfRelease(surface);
        return;
    }
    CFRelease((CFTypeRef)surface);
}

static void
kcaFillIOSurfaceState(void *surface, uint64_t gen, KidoCAIOSurfaceState *outState)
{
    memset(outState, 0, sizeof(*outState));
    outState->surfaceGen = gen;
    if (!surface)
        return;

    outState->surface = kcaRetainIOSurface(surface);
    if (kcaIsKidoIOSurface(surface)) {
        const kca_iosurf_abi_t *abi = (const kca_iosurf_abi_t *)surface;
        outState->width = abi->width;
        outState->height = abi->height;
        outState->pixelFormat = abi->pixel_format;
        outState->bytesPerRow = abi->bytes_per_row;
        const kca_hooks_t *h = kcaResolveHooks();
        if (h->iosurfGetToken) {
            if (h->iosurfGetToken(surface, outState->token))
                outState->hasToken = 1u;
        } else if (abi->has_token) {
            outState->hasToken = 1u;
            memcpy(outState->token, abi->token, sizeof(outState->token));
        }
        return;
    }

    const kca_hooks_t *h = kcaResolveHooks();
    if (h->iosurfGetWidth)
        outState->width = (uint32_t)h->iosurfGetWidth(surface);
    if (h->iosurfGetHeight)
        outState->height = (uint32_t)h->iosurfGetHeight(surface);
    if (h->iosurfGetPixelFormat)
        outState->pixelFormat = h->iosurfGetPixelFormat(surface);
    if (h->iosurfGetBytesPerRow)
        outState->bytesPerRow = (uint32_t)h->iosurfGetBytesPerRow(surface);
}

void
KidoCAIOSurfaceStateRelease(KidoCAIOSurfaceState *state)
{
    if (!state)
        return;
    kcaReleaseIOSurface(state->surface);
    state->surface = NULL;
}

static CGPathRef
kcaCopyPath(CGPathRef path)
{
    if (!path)
        return NULL;
    const kca_hooks_t *h = kcaResolveHooks();
    if (h->pathCopy)
        return h->pathCopy(path);
    return (CGPathRef)CFRetain((CFTypeRef)path);
}

static CGPathRef
kcaRetainPath(CGPathRef path)
{
    if (!path)
        return NULL;
    const kca_hooks_t *h = kcaResolveHooks();
    if (h->pathRetain)
        return h->pathRetain(path);
    if (h->pathCopy)
        return h->pathCopy(path);
    return (CGPathRef)CFRetain((CFTypeRef)path);
}

static void
kcaReleasePath(CGPathRef path)
{
    if (!path)
        return;
    const kca_hooks_t *h = kcaResolveHooks();
    if (h->pathRelease)
        h->pathRelease(path);
    else
        CFRelease((CFTypeRef)path);
}

static CGColorRef
kcaRetainColor(CGColorRef color)
{
    if (!color)
        return NULL;
    const kca_hooks_t *h = kcaResolveHooks();
    if (h->colorRetain)
        return h->colorRetain(color);
    return (CGColorRef)CFRetain((CFTypeRef)color);
}

static void
kcaReleaseColor(CGColorRef color)
{
    if (!color)
        return;
    const kca_hooks_t *h = kcaResolveHooks();
    if (h->colorRelease)
        h->colorRelease(color);
    else
        CFRelease((CFTypeRef)color);
}

static CGColorRef
kcaCreateDefaultBlackColor(void)
{
    const kca_hooks_t *h = kcaResolveHooks();
    if (h->colorCreateRGB)
        return h->colorCreateRGB(0.0, 0.0, 0.0, 1.0);
    return NULL;
}

/* --- CACurrentMediaTime --- */

CFTimeInterval
CACurrentMediaTime(void)
{
    static mach_timebase_info_data_t sTimebase;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        mach_timebase_info(&sTimebase);
        if (sTimebase.numer == 0 || sTimebase.denom == 0) {
            sTimebase.numer = 1;
            sTimebase.denom = 1;
        }
    });
    uint64_t ticks = mach_absolute_time();
    double ns = (double)ticks * ((double)sTimebase.numer / (double)sTimebase.denom);
    return ns * kSecPerNs;
}

/* --- CAMediaTimingFunction --- */

@implementation CAMediaTimingFunction

+ (instancetype)functionWithName:(CAMediaTimingFunctionName)name
{
    float c1x = 0.25f, c1y = 0.1f, c2x = 0.25f, c2y = 1.0f;
    if (name) {
        if ([name isEqualToString:kCAMediaTimingFunctionLinear]) {
            c1x = 0.0f; c1y = 0.0f; c2x = 1.0f; c2y = 1.0f;
        } else if ([name isEqualToString:kCAMediaTimingFunctionEaseIn]) {
            c1x = 0.42f; c1y = 0.0f; c2x = 1.0f; c2y = 1.0f;
        } else if ([name isEqualToString:kCAMediaTimingFunctionEaseOut]) {
            c1x = 0.0f; c1y = 0.0f; c2x = 0.58f; c2y = 1.0f;
        } else if ([name isEqualToString:kCAMediaTimingFunctionEaseInEaseOut]) {
            c1x = 0.42f; c1y = 0.0f; c2x = 0.58f; c2y = 1.0f;
        }
    }
    return [[[self alloc] initWithControlPoints:c1x :c1y :c2x :c2y] autorelease];
}

+ (instancetype)functionWithControlPoints:(float)c1x :(float)c1y :(float)c2x :(float)c2y
{
    return [[[self alloc] initWithControlPoints:c1x :c1y :c2x :c2y] autorelease];
}

- (instancetype)initWithControlPoints:(float)c1x :(float)c1y :(float)c2x :(float)c2y
{
    self = [super init];
    if (self) {
        _c1x = c1x;
        _c1y = c1y;
        _c2x = c2x;
        _c2y = c2y;
    }
    return self;
}

- (void)getControlPointAtIndex:(size_t)idx values:(float[2])ptr
{
    if (!ptr)
        return;
    switch (idx) {
        case 0: ptr[0] = 0.0f; ptr[1] = 0.0f; break;
        case 1: ptr[0] = _c1x; ptr[1] = _c1y; break;
        case 2: ptr[0] = _c2x; ptr[1] = _c2y; break;
        case 3: ptr[0] = 1.0f; ptr[1] = 1.0f; break;
        default: ptr[0] = 0.0f; ptr[1] = 0.0f; break;
    }
}

@end

/* --- CAAnimation / CAPropertyAnimation / CABasicAnimation --- */

@implementation CAAnimation

+ (instancetype)animation
{
    return [[[self alloc] init] autorelease];
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _beginTime = 0.0;
        _duration = 0.0;
        _speed = 1.0f;
        _timeOffset = 0.0;
        _repeatCount = 0.0f;
        _repeatDuration = 0.0;
        _autoreverses = NO;
        _fillMode = [kCAFillModeRemoved copy];
        _timingFunction = nil;
        _delegate = nil;
        _removedOnCompletion = YES;
    }
    return self;
}

- (void)dealloc
{
    [_fillMode release];
    [_timingFunction release];
    [_delegate release];
    [super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
    CAAnimation *copy = [[[self class] allocWithZone:zone] init];
    if (copy) {
        copy->_beginTime = _beginTime;
        copy->_duration = _duration;
        copy->_speed = _speed;
        copy->_timeOffset = _timeOffset;
        copy->_repeatCount = _repeatCount;
        copy->_repeatDuration = _repeatDuration;
        copy->_autoreverses = _autoreverses;
        [copy->_fillMode release];
        copy->_fillMode = [_fillMode copy];
        copy->_timingFunction = [_timingFunction retain];
        copy->_delegate = [_delegate retain];
        copy->_removedOnCompletion = _removedOnCompletion;
    }
    return copy;
}

- (CFTimeInterval)beginTime { return _beginTime; }
- (void)setBeginTime:(CFTimeInterval)beginTime { _beginTime = beginTime; }
- (CFTimeInterval)duration { return _duration; }
- (void)setDuration:(CFTimeInterval)duration { _duration = duration; }
- (float)speed { return _speed; }
- (void)setSpeed:(float)speed { _speed = speed; }
- (CFTimeInterval)timeOffset { return _timeOffset; }
- (void)setTimeOffset:(CFTimeInterval)timeOffset { _timeOffset = timeOffset; }
- (float)repeatCount { return _repeatCount; }
- (void)setRepeatCount:(float)repeatCount { _repeatCount = repeatCount; }
- (CFTimeInterval)repeatDuration { return _repeatDuration; }
- (void)setRepeatDuration:(CFTimeInterval)repeatDuration { _repeatDuration = repeatDuration; }
- (BOOL)autoreverses { return _autoreverses; }
- (void)setAutoreverses:(BOOL)autoreverses { _autoreverses = autoreverses; }
- (CAMediaTimingFillMode)fillMode { return _fillMode; }
- (void)setFillMode:(CAMediaTimingFillMode)fillMode
{
    if (_fillMode != fillMode) {
        CAMediaTimingFillMode copied = [(fillMode ? fillMode : kCAFillModeRemoved) copy];
        [_fillMode release];
        _fillMode = copied;
    }
}
- (CAMediaTimingFunction *)timingFunction { return _timingFunction; }
- (void)setTimingFunction:(CAMediaTimingFunction *)timingFunction
{
    if (_timingFunction != timingFunction) {
        CAMediaTimingFunction *retained = [timingFunction retain];
        [_timingFunction release];
        _timingFunction = retained;
    }
}
- (id)delegate { return _delegate; }
- (void)setDelegate:(id)delegate
{
    if (_delegate != delegate) {
        id retained = [delegate retain];
        [_delegate release];
        _delegate = retained;
    }
}
- (BOOL)isRemovedOnCompletion { return _removedOnCompletion; }
- (void)setRemovedOnCompletion:(BOOL)removedOnCompletion { _removedOnCompletion = removedOnCompletion; }

@end

@implementation CAPropertyAnimation

+ (instancetype)animationWithKeyPath:(NSString *)path
{
    CAPropertyAnimation *anim = [[[self alloc] init] autorelease];
    anim.keyPath = path;
    return anim;
}

- (void)dealloc
{
    [_keyPath release];
    [super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
    CAPropertyAnimation *copy = [super copyWithZone:zone];
    if (copy) {
        copy->_keyPath = [_keyPath copy];
        copy->_additive = _additive;
        copy->_cumulative = _cumulative;
    }
    return copy;
}

- (NSString *)keyPath { return _keyPath; }
- (void)setKeyPath:(NSString *)keyPath
{
    if (_keyPath != keyPath) {
        NSString *copied = [keyPath copy];
        [_keyPath release];
        _keyPath = copied;
    }
}
- (BOOL)isAdditive { return _additive; }
- (void)setAdditive:(BOOL)additive { _additive = additive; }
- (BOOL)isCumulative { return _cumulative; }
- (void)setCumulative:(BOOL)cumulative { _cumulative = cumulative; }

@end

@implementation CABasicAnimation

- (void)dealloc
{
    [_fromValue release];
    [_toValue release];
    [_byValue release];
    [super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
    CABasicAnimation *copy = [super copyWithZone:zone];
    if (copy) {
        copy->_fromValue = [_fromValue retain];
        copy->_toValue = [_toValue retain];
        copy->_byValue = [_byValue retain];
    }
    return copy;
}

- (id)fromValue { return _fromValue; }
- (void)setFromValue:(id)fromValue
{
    if (_fromValue != fromValue) {
        id retained = [fromValue retain];
        [_fromValue release];
        _fromValue = retained;
    }
}

- (id)toValue { return _toValue; }
- (void)setToValue:(id)toValue
{
    if (_toValue != toValue) {
        id retained = [toValue retain];
        [_toValue release];
        _toValue = retained;
    }
}

- (id)byValue { return _byValue; }
- (void)setByValue:(id)byValue
{
    if (_byValue != byValue) {
        id retained = [byValue retain];
        [_byValue release];
        _byValue = retained;
    }
}

@end

/* --- CATransaction (thread-local stack, leak-free pthread destructor) --- */

typedef struct kca_tx_frame {
    CFTimeInterval duration;
    BOOL disableActions;
    CAMediaTimingFunction *timingFunction;
    void (^completionBlock)(void);
    NSMutableDictionary *values;
    struct kca_tx_frame *prev;
} kca_tx_frame_t;

typedef struct {
    kca_tx_frame_t *top;
    kca_tx_frame_t *implicitRoot;
} kca_tx_stack_t;

static pthread_key_t gTxKey;
static dispatch_once_t gTxOnce;

static void
kcaTxFrameFree(kca_tx_frame_t *f)
{
    if (!f)
        return;
    [f->timingFunction release];
    if (f->completionBlock)
        Block_release(f->completionBlock);
    [f->values release];
    free(f);
}

static void
kcaTxStackDestroy(void *ptr)
{
    @autoreleasepool {
        kca_tx_stack_t *st = (kca_tx_stack_t *)ptr;
        if (!st)
            return;
        kca_tx_frame_t *cur = st->top;
        while (cur) {
            kca_tx_frame_t *prev = cur->prev;
            kcaTxFrameFree(cur);
            cur = prev;
        }
        kcaTxFrameFree(st->implicitRoot);
        free(st);
    }
}

static kca_tx_stack_t *
kcaTxGetStack(BOOL create)
{
    dispatch_once(&gTxOnce, ^{
        pthread_key_create(&gTxKey, kcaTxStackDestroy);
    });
    kca_tx_stack_t *st = (kca_tx_stack_t *)pthread_getspecific(gTxKey);
    if (!st && create) {
        st = (kca_tx_stack_t *)calloc(1, sizeof(*st));
        if (st)
            pthread_setspecific(gTxKey, st);
    }
    return st;
}

static kca_tx_frame_t *
kcaTxAllocFrame(const kca_tx_frame_t *parent)
{
    kca_tx_frame_t *f = (kca_tx_frame_t *)calloc(1, sizeof(*f));
    if (!f)
        return NULL;
    if (parent) {
        f->duration = parent->duration;
        f->disableActions = parent->disableActions;
        f->timingFunction = [parent->timingFunction retain];
    } else {
        f->duration = kDefTxDuration;
        f->disableActions = NO;
        f->timingFunction = nil;
    }
    return f;
}

static kca_tx_frame_t *
kcaTxCurrentFrame(BOOL createIfMissing)
{
    kca_tx_stack_t *st = kcaTxGetStack(createIfMissing);
    if (!st)
        return NULL;
    if (st->top)
        return st->top;
    if (!st->implicitRoot && createIfMissing)
        st->implicitRoot = kcaTxAllocFrame(NULL);
    return st->implicitRoot;
}

@implementation CATransaction

+ (void)begin
{
    kca_tx_stack_t *st = kcaTxGetStack(YES);
    if (!st)
        return;
    kca_tx_frame_t *parent = st->top ? st->top : st->implicitRoot;
    kca_tx_frame_t *f = kcaTxAllocFrame(parent);
    if (!f)
        return;
    f->prev = st->top;
    st->top = f;
}

+ (void)commit
{
    kca_tx_stack_t *st = kcaTxGetStack(NO);
    if (!st)
        return;
    kca_tx_frame_t *f = st->top;
    if (f) {
        st->top = f->prev;
    } else if (st->implicitRoot) {
        f = st->implicitRoot;
        st->implicitRoot = NULL;
    } else {
        return;
    }
    void (^completion)(void) = f->completionBlock;
    f->completionBlock = NULL;
    kcaTxFrameFree(f);
    if (completion) {
        completion();
        Block_release(completion);
    }
}

+ (void)flush
{
    /* Flush completes any pending implicit root transaction completion block. */
    kca_tx_stack_t *st = kcaTxGetStack(NO);
    if (!st || st->top || !st->implicitRoot)
        return;
    kca_tx_frame_t *f = st->implicitRoot;
    st->implicitRoot = NULL;
    void (^completion)(void) = f->completionBlock;
    f->completionBlock = NULL;
    kcaTxFrameFree(f);
    if (completion) {
        completion();
        Block_release(completion);
    }
}

+ (CFTimeInterval)animationDuration
{
    kca_tx_frame_t *f = kcaTxCurrentFrame(NO);
    return f ? f->duration : kDefTxDuration;
}

+ (void)setAnimationDuration:(CFTimeInterval)dur
{
    kca_tx_frame_t *f = kcaTxCurrentFrame(YES);
    if (f)
        f->duration = (dur >= 0.0 && isfinite(dur)) ? dur : kDefTxDuration;
}

+ (CAMediaTimingFunction *)animationTimingFunction
{
    kca_tx_frame_t *f = kcaTxCurrentFrame(NO);
    return f ? [[f->timingFunction retain] autorelease] : nil;
}

+ (void)setAnimationTimingFunction:(CAMediaTimingFunction *)function
{
    kca_tx_frame_t *f = kcaTxCurrentFrame(YES);
    if (!f)
        return;
    if (f->timingFunction != function) {
        CAMediaTimingFunction *retained = [function retain];
        [f->timingFunction release];
        f->timingFunction = retained;
    }
}

+ (BOOL)disableActions
{
    kca_tx_frame_t *f = kcaTxCurrentFrame(NO);
    return f ? f->disableActions : NO;
}

+ (void)setDisableActions:(BOOL)flag
{
    kca_tx_frame_t *f = kcaTxCurrentFrame(YES);
    if (f)
        f->disableActions = flag;
}

+ (void (^)(void))completionBlock
{
    kca_tx_frame_t *f = kcaTxCurrentFrame(NO);
    if (!f || !f->completionBlock)
        return nil;
    return [[(id)f->completionBlock copy] autorelease];
}

+ (void)setCompletionBlock:(void (^)(void))block
{
    kca_tx_frame_t *f = kcaTxCurrentFrame(YES);
    if (!f)
        return;
    void (^copied)(void) = block ? Block_copy(block) : NULL;
    if (f->completionBlock)
        Block_release(f->completionBlock);
    f->completionBlock = copied;
}

+ (id)valueForKey:(NSString *)key
{
    if (!key)
        return nil;
    if ([key isEqualToString:kCATransactionAnimationDuration])
        return [NSNumber numberWithDouble:[self animationDuration]];
    if ([key isEqualToString:kCATransactionDisableActions])
        return [NSNumber numberWithBool:[self disableActions]];
    if ([key isEqualToString:kCATransactionAnimationTimingFunction])
        return [self animationTimingFunction];
    if ([key isEqualToString:kCATransactionCompletionBlock])
        return (id)[self completionBlock];
    kca_tx_frame_t *f = kcaTxCurrentFrame(NO);
    if (!f || !f->values)
        return nil;
    return [[[f->values objectForKey:key] retain] autorelease];
}

+ (void)setValue:(id)anObject forKey:(NSString *)key
{
    if (!key)
        return;
    if ([key isEqualToString:kCATransactionAnimationDuration]) {
        [self setAnimationDuration:[anObject respondsToSelector:@selector(doubleValue)]
                                       ? [anObject doubleValue]
                                       : kDefTxDuration];
        return;
    }
    if ([key isEqualToString:kCATransactionDisableActions]) {
        [self setDisableActions:[anObject respondsToSelector:@selector(boolValue)]
                                    ? [anObject boolValue]
                                    : NO];
        return;
    }
    if ([key isEqualToString:kCATransactionAnimationTimingFunction]) {
        [self setAnimationTimingFunction:(CAMediaTimingFunction *)anObject];
        return;
    }
    if ([key isEqualToString:kCATransactionCompletionBlock]) {
        [self setCompletionBlock:(void (^)(void))anObject];
        return;
    }
    kca_tx_frame_t *f = kcaTxCurrentFrame(YES);
    if (!f)
        return;
    if (!f->values)
        f->values = [[NSMutableDictionary alloc] init];
    if (anObject)
        [f->values setObject:anObject forKey:key];
    else
        [f->values removeObjectForKey:key];
}

@end

/* --- CALayer --- */

@implementation CALayer

+ (instancetype)layer
{
    return [[[self alloc] init] autorelease];
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        pthread_mutex_init(&_contentsLock, NULL);
        _frame.origin.x = 0.0;
        _frame.origin.y = 0.0;
        _frame.size.width = 0.0;
        _frame.size.height = 0.0;
        _bounds = _frame;
        _position.x = 0.0;
        _position.y = 0.0;
        _anchorPoint.x = kDefAnchor;
        _anchorPoint.y = kDefAnchor;
        _contentsScale = 1.0;
        _zPosition = 0.0;
        _transform = CATransform3DIdentity;
        _opacity = 1.0f;
        _cornerRadius = 0.0;
        _borderWidth = 0.0;
        _borderColor = NULL;
        _shadowOpacity = 0.0f;
        _shadowRadius = 3.0;
        _shadowOffset.width = 0.0;
        _shadowOffset.height = -3.0;
        _shadowColor = NULL;
        _opaque = NO;
        _hidden = NO;
        _masksToBounds = NO;
        _geometryFlipped = NO;
        _needsDisplay = NO;
        _needsLayout = NO;
        _backgroundColor = NULL;
        _contentsRaw = NULL;
        _contentsIsIOSurface = NO;
        _contentsGen = 0;
        _contentsGravity = [kCAGravityResize copy];
        _actions = nil;
        _animations = nil;
    }
    return self;
}

- (void)dealloc
{
    NSUInteger n = [_sublayers count];
    for (NSUInteger i = 0; i < n; i++) {
        CALayer *sub = (CALayer *)[_sublayers objectAtIndex:i];
        if (sub->_superlayer == self)
            sub->_superlayer = nil;
    }
    [_sublayers release];
    [_name release];
    [_contentsGravity release];
    [_actions release];
    [_animations release];
    if (_contentsRaw) {
        if (_contentsIsIOSurface)
            kcaReleaseIOSurface(_contentsRaw);
        else
            [(id)_contentsRaw release];
        _contentsRaw = NULL;
    }
    kcaReleaseColor(_backgroundColor);
    _backgroundColor = NULL;
    kcaReleaseColor(_borderColor);
    _borderColor = NULL;
    kcaReleaseColor(_shadowColor);
    _shadowColor = NULL;
    pthread_mutex_destroy(&_contentsLock);
    [super dealloc];
}

- (CGRect)frame { return _frame; }
- (void)setFrame:(CGRect)frame
{
    CGSize oldSize = _bounds.size;
    _frame = frame;
    _bounds.size = frame.size;
    _position.x = frame.origin.x + frame.size.width * _anchorPoint.x;
    _position.y = frame.origin.y + frame.size.height * _anchorPoint.y;
    if (_needsDisplayOnBoundsChange &&
        (oldSize.width != _bounds.size.width || oldSize.height != _bounds.size.height))
        [self setNeedsDisplay];
}

- (CGRect)bounds { return _bounds; }
- (void)setBounds:(CGRect)bounds
{
    CGSize oldSize = _bounds.size;
    _bounds = bounds;
    _frame.size = bounds.size;
    _frame.origin.x = _position.x - _bounds.size.width * _anchorPoint.x;
    _frame.origin.y = _position.y - _bounds.size.height * _anchorPoint.y;
    if (_needsDisplayOnBoundsChange &&
        (oldSize.width != _bounds.size.width || oldSize.height != _bounds.size.height))
        [self setNeedsDisplay];
}

- (CGPoint)position { return _position; }
- (void)setPosition:(CGPoint)position
{
    _position = position;
    _frame.origin.x = position.x - _frame.size.width * _anchorPoint.x;
    _frame.origin.y = position.y - _frame.size.height * _anchorPoint.y;
}

- (CGPoint)anchorPoint { return _anchorPoint; }
- (void)setAnchorPoint:(CGPoint)anchorPoint
{
    _anchorPoint = anchorPoint;
    _frame.origin.x = _position.x - _bounds.size.width * _anchorPoint.x;
    _frame.origin.y = _position.y - _bounds.size.height * _anchorPoint.y;
}

- (CGFloat)contentsScale { return _contentsScale; }
- (void)setContentsScale:(CGFloat)contentsScale
{
    if (contentsScale > 0.0 && isfinite(contentsScale))
        _contentsScale = contentsScale;
}

- (CGFloat)zPosition { return _zPosition; }
- (void)setZPosition:(CGFloat)zPosition { _zPosition = zPosition; }

- (CATransform3D)transform { return _transform; }
- (void)setTransform:(CATransform3D)transform { _transform = transform; }

- (float)opacity { return _opacity; }
- (void)setOpacity:(float)opacity { _opacity = opacity; }

- (CGFloat)cornerRadius { return _cornerRadius; }
- (void)setCornerRadius:(CGFloat)cornerRadius { _cornerRadius = cornerRadius; }

- (CGFloat)borderWidth { return _borderWidth; }
- (void)setBorderWidth:(CGFloat)borderWidth { _borderWidth = borderWidth; }

- (CGColorRef)borderColor { return _borderColor; }
- (void)setBorderColor:(CGColorRef)borderColor
{
    if (_borderColor != borderColor) {
        CGColorRef retained = kcaRetainColor(borderColor);
        kcaReleaseColor(_borderColor);
        _borderColor = retained;
    }
}

- (float)shadowOpacity { return _shadowOpacity; }
- (void)setShadowOpacity:(float)shadowOpacity { _shadowOpacity = shadowOpacity; }

- (CGFloat)shadowRadius { return _shadowRadius; }
- (void)setShadowRadius:(CGFloat)shadowRadius { _shadowRadius = shadowRadius; }

- (CGSize)shadowOffset { return _shadowOffset; }
- (void)setShadowOffset:(CGSize)shadowOffset { _shadowOffset = shadowOffset; }

- (CGColorRef)shadowColor { return _shadowColor; }
- (void)setShadowColor:(CGColorRef)shadowColor
{
    if (_shadowColor != shadowColor) {
        CGColorRef retained = kcaRetainColor(shadowColor);
        kcaReleaseColor(_shadowColor);
        _shadowColor = retained;
    }
}

- (BOOL)isOpaque { return _opaque; }
- (void)setOpaque:(BOOL)opaque { _opaque = opaque; }

- (BOOL)isHidden { return _hidden; }
- (void)setHidden:(BOOL)hidden { _hidden = hidden; }

- (BOOL)masksToBounds { return _masksToBounds; }
- (void)setMasksToBounds:(BOOL)masksToBounds { _masksToBounds = masksToBounds; }

- (BOOL)isGeometryFlipped { return _geometryFlipped; }
- (void)setGeometryFlipped:(BOOL)geometryFlipped { _geometryFlipped = geometryFlipped; }

- (CGColorRef)backgroundColor { return _backgroundColor; }
- (void)setBackgroundColor:(CGColorRef)backgroundColor
{
    if (_backgroundColor != backgroundColor) {
        CGColorRef retained = kcaRetainColor(backgroundColor);
        kcaReleaseColor(_backgroundColor);
        _backgroundColor = retained;
    }
}

- (id)contents
{
    pthread_mutex_lock(&_contentsLock);
    void *raw = _contentsRaw;
    BOOL isSurf = _contentsIsIOSurface;
    id ret = nil;
    if (raw) {
        if (isSurf)
            ret = [[[KidoCAIOSurfaceBox alloc] initWithSurface:raw] autorelease];
        else
            ret = [[(id)raw retain] autorelease];
    }
    pthread_mutex_unlock(&_contentsLock);
    return ret;
}

- (void)setContents:(id)contents
{
    void *incoming = (void *)contents;
    BOOL incomingIsSurf = kcaIsKidoIOSurface(incoming);
    if (!incomingIsSurf && contents && [contents isKindOfClass:[KidoCAIOSurfaceBox class]]) {
        incoming = [(KidoCAIOSurfaceBox *)contents surface];
        incomingIsSurf = (incoming != NULL);
    }
    void *retained = NULL;
    if (incoming) {
        if (incomingIsSurf)
            retained = kcaRetainIOSurface(incoming);
        else
            retained = (void *)[contents retain];
    }
    pthread_mutex_lock(&_contentsLock);
    void *old = _contentsRaw;
    BOOL oldIsSurf = _contentsIsIOSurface;
    _contentsRaw = retained;
    _contentsIsIOSurface = incomingIsSurf;
    _contentsGen++;
    _needsDisplay = YES;
    pthread_mutex_unlock(&_contentsLock);
    if (old) {
        if (oldIsSurf)
            kcaReleaseIOSurface(old);
        else
            [(id)old release];
    }
}

- (BOOL)kidoCopyContentsIOSurfaceState:(KidoCAIOSurfaceState *)outState
{
    if (!outState)
        return NO;
    memset(outState, 0, sizeof(*outState));
    pthread_mutex_lock(&_contentsLock);
    void *raw = _contentsRaw;
    uint64_t gen = _contentsGen;
    BOOL isSurf = _contentsIsIOSurface;
    if (raw && isSurf) {
        kcaFillIOSurfaceState(raw, gen, outState);
        pthread_mutex_unlock(&_contentsLock);
        return YES;
    }
    pthread_mutex_unlock(&_contentsLock);
    return NO;
}

- (CALayerContentsGravity)contentsGravity { return _contentsGravity; }
- (void)setContentsGravity:(CALayerContentsGravity)contentsGravity
{
    if (_contentsGravity != contentsGravity) {
        CALayerContentsGravity copied = [(contentsGravity ? contentsGravity : kCAGravityResize) copy];
        [_contentsGravity release];
        _contentsGravity = copied;
    }
}

- (NSDictionary *)actions { return _actions; }
- (void)setActions:(NSDictionary *)actions
{
    if (_actions != actions) {
        NSDictionary *copied = [actions copy];
        [_actions release];
        _actions = copied;
    }
}

- (NSString *)name { return _name; }
- (void)setName:(NSString *)name
{
    if (_name != name) {
        NSString *copied = [name copy];
        [_name release];
        _name = copied;
    }
}

- (CALayer *)superlayer { return _superlayer; }

- (NSArray *)sublayers
{
    if (!_sublayers || [_sublayers count] == 0)
        return nil;
    return [[_sublayers copy] autorelease];
}

- (void)setSublayers:(NSArray *)sublayers
{
    if (_sublayers == sublayers)
        return;
    NSArray *incoming = [sublayers copy];
    NSMutableArray *old = _sublayers;
    _sublayers = nil;
    NSUInteger oldN = [old count];
    for (NSUInteger i = 0; i < oldN; i++) {
        CALayer *sub = (CALayer *)[old objectAtIndex:i];
        if (sub->_superlayer == self)
            sub->_superlayer = nil;
    }
    if (incoming && [incoming count] > 0) {
        _sublayers = [[NSMutableArray alloc] initWithCapacity:[incoming count]];
        NSUInteger newN = [incoming count];
        for (NSUInteger i = 0; i < newN; i++) {
            CALayer *sub = (CALayer *)[incoming objectAtIndex:i];
            [self addSublayer:sub];
        }
    }
    [old release];
    [incoming release];
}

- (id)delegate { return _delegate; }
- (void)setDelegate:(id)delegate { _delegate = delegate; }

static CGPoint kca_origin_in_root(CALayer *layer)
{
    CGPoint origin = { 0.0, 0.0 };
    CALayer *cur = layer;
    for (int depth = 0; cur && depth < 128; depth++) {
        CALayer *sup = cur->_superlayer;
        if (!sup)
            break;
        origin.x += cur->_frame.origin.x - sup->_bounds.origin.x;
        origin.y += cur->_frame.origin.y - sup->_bounds.origin.y;
        cur = sup;
    }
    return origin;
}

- (CGPoint)convertPoint:(CGPoint)p toLayer:(CALayer *)l
{
    if (l == self)
        return p;
    CGPoint selfRoot = kca_origin_in_root(self);
    CGPoint rootPt = { selfRoot.x + p.x - _bounds.origin.x, selfRoot.y + p.y - _bounds.origin.y };
    if (!l)
        return rootPt;
    CGPoint dstRoot = kca_origin_in_root(l);
    return (CGPoint){ rootPt.x - dstRoot.x + l->_bounds.origin.x,
                      rootPt.y - dstRoot.y + l->_bounds.origin.y };
}

- (CGPoint)convertPoint:(CGPoint)p fromLayer:(CALayer *)l
{
    if (l == self)
        return p;
    if (!l) {
        CGPoint selfRoot = kca_origin_in_root(self);
        return (CGPoint){ p.x - selfRoot.x + _bounds.origin.x,
                          p.y - selfRoot.y + _bounds.origin.y };
    }
    return [l convertPoint:p toLayer:self];
}

- (CGRect)convertRect:(CGRect)r toLayer:(CALayer *)l
{
    CGPoint o = [self convertPoint:r.origin toLayer:l];
    return (CGRect){ o, r.size };
}

- (CGRect)convertRect:(CGRect)r fromLayer:(CALayer *)l
{
    CGPoint o = [self convertPoint:r.origin fromLayer:l];
    return (CGRect){ o, r.size };
}

- (void)addSublayer:(CALayer *)layer
{
    if (!layer || layer == self)
        return;
    [layer retain];
    if (layer->_superlayer && layer->_superlayer != self)
        [layer removeFromSuperlayer];
    if (!_sublayers)
        _sublayers = [[NSMutableArray alloc] init];
    if (![_sublayers containsObject:layer])
        [_sublayers addObject:layer];
    layer->_superlayer = self;
    [layer release];
}

- (void)insertSublayer:(CALayer *)layer atIndex:(unsigned)idx
{
    if (!layer || layer == self)
        return;
    [layer retain];
    if (layer->_superlayer)
        [layer removeFromSuperlayer];
    if (!_sublayers)
        _sublayers = [[NSMutableArray alloc] init];
    NSUInteger count = [_sublayers count];
    NSUInteger pos = (idx > count) ? count : (NSUInteger)idx;
    [_sublayers insertObject:layer atIndex:pos];
    layer->_superlayer = self;
    [layer release];
}

- (void)insertSublayer:(CALayer *)layer below:(CALayer *)sibling
{
    if (!layer || layer == self)
        return;
    if (!sibling || !_sublayers) {
        [self insertSublayer:layer atIndex:0];
        return;
    }
    NSUInteger idx = [_sublayers indexOfObjectIdenticalTo:sibling];
    if (idx == NSNotFound)
        [self addSublayer:layer];
    else
        [self insertSublayer:layer atIndex:(unsigned)idx];
}

- (void)insertSublayer:(CALayer *)layer above:(CALayer *)sibling
{
    if (!layer || layer == self)
        return;
    if (!sibling || !_sublayers) {
        [self addSublayer:layer];
        return;
    }
    NSUInteger idx = [_sublayers indexOfObjectIdenticalTo:sibling];
    if (idx == NSNotFound)
        [self addSublayer:layer];
    else
        [self insertSublayer:layer atIndex:(unsigned)(idx + 1)];
}

- (void)removeFromSuperlayer
{
    CALayer *parent = _superlayer;
    if (!parent)
        return;
    [self retain];
    _superlayer = nil;
    [parent->_sublayers removeObject:self];
    [self release];
}

- (BOOL)needsDisplayOnBoundsChange { return _needsDisplayOnBoundsChange; }
- (void)setNeedsDisplayOnBoundsChange:(BOOL)flag { _needsDisplayOnBoundsChange = flag; }
- (id)actionForKey:(NSString *)event { (void)event; return nil; }

- (void)setNeedsDisplay { _needsDisplay = YES; }
- (BOOL)needsDisplay { return _needsDisplay; }
- (void)display { _needsDisplay = NO; }
- (void)displayIfNeeded
{
    if (_needsDisplay) {
        _needsDisplay = NO;
        [self display];
    }
}

- (void)setNeedsLayout { _needsLayout = YES; }
- (BOOL)needsLayout { return _needsLayout; }
- (void)layoutSublayers { _needsLayout = NO; }
- (void)layoutIfNeeded
{
    if (_needsLayout)
        [self layoutSublayers];
}

- (void)addAnimation:(CAAnimation *)anim forKey:(NSString *)key
{
    if (!anim)
        return;
    CAAnimation *copied = [anim copy];
    NSString *k = key ? [key copy] : [[NSString alloc] initWithFormat:@"kca_anon_%p", (void *)copied];
    pthread_mutex_lock(&_contentsLock);
    if (!_animations)
        _animations = [[NSMutableDictionary alloc] init];
    [_animations setObject:copied forKey:k];
    pthread_mutex_unlock(&_contentsLock);
    [copied release];
    [k release];
}

- (void)removeAnimationForKey:(NSString *)key
{
    if (!key)
        return;
    pthread_mutex_lock(&_contentsLock);
    [_animations removeObjectForKey:key];
    pthread_mutex_unlock(&_contentsLock);
}

- (void)removeAllAnimations
{
    pthread_mutex_lock(&_contentsLock);
    [_animations removeAllObjects];
    pthread_mutex_unlock(&_contentsLock);
}

- (CAAnimation *)animationForKey:(NSString *)key
{
    if (!key)
        return nil;
    pthread_mutex_lock(&_contentsLock);
    CAAnimation *a = [[[_animations objectForKey:key] retain] autorelease];
    pthread_mutex_unlock(&_contentsLock);
    return a;
}

- (NSArray *)animationKeys
{
    pthread_mutex_lock(&_contentsLock);
    NSArray *keys = (_animations && [_animations count] > 0)
                        ? [[[_animations allKeys] copy] autorelease]
                        : nil;
    pthread_mutex_unlock(&_contentsLock);
    return keys;
}

@end

/* --- CAIOSurfaceLayer / IOSurfaceLayer (Zero-Copy 128-bit VirtioMetal Surface Layer) --- */

@implementation CAIOSurfaceLayer

- (instancetype)init
{
    self = [super init];
    if (self) {
        pthread_mutex_init(&_surfaceLock, NULL);
        _surface = NULL;
        _surfaceGen = 0;
        _drawableSize.width = 0.0;
        _drawableSize.height = 0.0;
        _wantsExtendedDynamicRangeContent = NO;
        _opaque = YES;
    }
    return self;
}

- (void)dealloc
{
    kcaReleaseIOSurface(_surface);
    _surface = NULL;
    pthread_mutex_destroy(&_surfaceLock);
    [super dealloc];
}

- (void *)surface
{
    pthread_mutex_lock(&_surfaceLock);
    void *s = _surface;
    pthread_mutex_unlock(&_surfaceLock);
    return s;
}

- (void)setSurface:(void *)surface
{
    void *retained = kcaRetainIOSurface(surface);
    pthread_mutex_lock(&_surfaceLock);
    void *old = _surface;
    _surface = retained;
    _surfaceGen++;
    if (retained) {
        KidoCAIOSurfaceState st;
        kcaFillIOSurfaceState(retained, _surfaceGen, &st);
        if (st.width > 0 && st.height > 0) {
            _drawableSize.width = (CGFloat)st.width;
            _drawableSize.height = (CGFloat)st.height;
        }
        KidoCAIOSurfaceStateRelease(&st);
    }
    pthread_mutex_unlock(&_surfaceLock);
    kcaReleaseIOSurface(old);
}

- (id)contents
{
    pthread_mutex_lock(&_surfaceLock);
    id ret = nil;
    if (_surface) {
        if (kcaIsKidoIOSurface(_surface))
            ret = [[[KidoCAIOSurfaceBox alloc] initWithSurface:_surface] autorelease];
        else
            ret = [[(id)_surface retain] autorelease];
    }
    pthread_mutex_unlock(&_surfaceLock);
    if (ret)
        return ret;
    return [super contents];
}

- (void)setContents:(id)contents
{
    if (!contents) {
        [self setSurface:NULL];
        [super setContents:nil];
        return;
    }
    /* Assigning a KidoIOSurfaceRef directly to layer.contents routes zero-copy through _surface. */
    if (kcaIsKidoIOSurface((const void *)contents)) {
        [super setContents:nil];
        [self setSurface:(void *)contents];
        return;
    }
    /* Unwrap ARC-safe KidoCAIOSurfaceBox returned from another layer's -contents. */
    if ([contents isKindOfClass:[KidoCAIOSurfaceBox class]]) {
        [super setContents:nil];
        [self setSurface:[(KidoCAIOSurfaceBox *)contents surface]];
        return;
    }
    /* Also accept native CF IOSurfaceRef when IOSurfaceGetTypeID matches. */
    typedef CFTypeID (*kca_iosurf_typeid_fn)(void);
    static kca_iosurf_typeid_fn sGetTypeID = NULL;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        sGetTypeID = (kca_iosurf_typeid_fn)dlsym(RTLD_DEFAULT, "IOSurfaceGetTypeID");
    });
    if (sGetTypeID && CFGetTypeID((CFTypeRef)contents) == sGetTypeID()) {
        [super setContents:nil];
        [self setSurface:(void *)contents];
        return;
    }
    [self setSurface:NULL];
    [super setContents:contents];
}

- (CGSize)drawableSize
{
    pthread_mutex_lock(&_surfaceLock);
    CGSize sz = _drawableSize;
    pthread_mutex_unlock(&_surfaceLock);
    return sz;
}

- (void)setDrawableSize:(CGSize)drawableSize
{
    pthread_mutex_lock(&_surfaceLock);
    _drawableSize = drawableSize;
    pthread_mutex_unlock(&_surfaceLock);
}

- (BOOL)wantsExtendedDynamicRangeContent
{
    pthread_mutex_lock(&_surfaceLock);
    BOOL v = _wantsExtendedDynamicRangeContent;
    pthread_mutex_unlock(&_surfaceLock);
    return v;
}

- (void)setWantsExtendedDynamicRangeContent:(BOOL)wants
{
    pthread_mutex_lock(&_surfaceLock);
    _wantsExtendedDynamicRangeContent = wants;
    pthread_mutex_unlock(&_surfaceLock);
}

- (void)kidoCopyIOSurfaceState:(KidoCAIOSurfaceState *)outState
{
    if (!outState)
        return;
    pthread_mutex_lock(&_surfaceLock);
    kcaFillIOSurfaceState(_surface, _surfaceGen, outState);
    pthread_mutex_unlock(&_surfaceLock);
}

+ (void)kidoReleaseIOSurfaceState:(KidoCAIOSurfaceState *)state
{
    KidoCAIOSurfaceStateRelease(state);
}

- (uint64_t)kidoSurfaceGeneration
{
    pthread_mutex_lock(&_surfaceLock);
    uint64_t g = _surfaceGen;
    pthread_mutex_unlock(&_surfaceLock);
    return g;
}

@end

/* --- CADisplayLink (Nanosecond-paced dispatch timer -> CFRunLoopSource) --- */

static const void *
kcaDLRetain(const void *info)
{
    return (const void *)[(CADisplayLink *)info retain];
}

static void
kcaDLRelease(const void *info)
{
    [(CADisplayLink *)info release];
}

static CFStringRef
kcaCopyCFRunLoopMode(NSRunLoopMode mode)
{
    if (!mode || [mode isEqualToString:NSDefaultRunLoopMode])
        return (CFStringRef)CFRetain(kCFRunLoopDefaultMode);
    if ([mode isEqualToString:NSRunLoopCommonModes])
        return (CFStringRef)CFRetain(kCFRunLoopCommonModes);
    const char *utf8 = [mode UTF8String];
    if (!utf8)
        return (CFStringRef)CFRetain(kCFRunLoopDefaultMode);
    CFStringRef s = CFStringCreateWithCString(kCFAllocatorDefault, utf8, kCFStringEncodingUTF8);
    return s ? s : (CFStringRef)CFRetain(kCFRunLoopDefaultMode);
}

@interface CADisplayLink (KidoPrivate)
- (void)kidoHandleRunLoopTick;
- (void)kidoTimerFired;
@end

static void
kcaDLPerform(void *info)
{
    CADisplayLink *link = (CADisplayLink *)info;
    [link kidoHandleRunLoopTick];
}

@implementation CADisplayLink

+ (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)sel
{
    if (!target || !sel)
        return nil;
    CADisplayLink *link = [[self alloc] init];
    if (!link)
        return nil;
    link->_target = [target retain];
    link->_selector = sel;
    return [link autorelease];
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        pthread_mutex_init(&_lock, NULL);
        _target = nil;
        _selector = NULL;
        _regs = NULL;
        _regCount = 0;
        _regCap = 0;
        _rlSource = NULL;
        _timerSource = NULL;
        _timestamp = 0.0;
        _duration = 1.0 / (double)kDefDisplayHz;
        _targetTimestamp = 0.0;
        _preferredFramesPerSecond = 0;
        _preferredFrameRateRange = CAFrameRateRangeDefault;
        _paused = NO;
        _invalidated = NO;
        _scheduled = NO;
    }
    return self;
}

- (void)dealloc
{
    [self invalidate];
    [_target release];
    _target = nil;
    pthread_mutex_destroy(&_lock);
    [super dealloc];
}

- (uint64_t)kidoIntervalNsLocked
{
    double hz = (double)kDefDisplayHz;
    if (_preferredFrameRateRange.preferred > 0.0f && isfinite(_preferredFrameRateRange.preferred)) {
        hz = (double)_preferredFrameRateRange.preferred;
    } else if (_preferredFrameRateRange.maximum > 0.0f && isfinite(_preferredFrameRateRange.maximum)) {
        hz = (double)_preferredFrameRateRange.maximum;
    } else if (_preferredFramesPerSecond > 0) {
        hz = (double)_preferredFramesPerSecond;
    }
    if (hz < (double)kMinDisplayHz)
        hz = (double)kMinDisplayHz;
    if (hz > (double)kMaxDisplayHz)
        hz = (double)kMaxDisplayHz;
    _duration = 1.0 / hz;
    return (uint64_t)llround(kNsPerSec / hz);
}

- (void)kidoConfigureTimerLocked
{
    uint64_t intervalNs = [self kidoIntervalNsLocked];
    dispatch_source_t timer = (dispatch_source_t)_timerSource;
    if (!timer || _invalidated)
        return;
    if (_paused) {
        dispatch_source_set_timer(timer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
    } else {
        /* 0-leeway DISPATCH_TIMER_STRICT pacing avoids 8ms coalescing jitter. */
        dispatch_time_t start = dispatch_time(DISPATCH_TIME_NOW, (int64_t)intervalNs);
        dispatch_source_set_timer(timer, start, intervalNs, 0);
    }
}

- (void)kidoTimerFired
{
    pthread_mutex_lock(&_lock);
    if (_invalidated || _paused || !_rlSource || _regCount == 0) {
        pthread_mutex_unlock(&_lock);
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    _timestamp = now;
    _targetTimestamp = now + _duration;
    CFRunLoopSourceRef src = (CFRunLoopSourceRef)CFRetain(_rlSource);
    CFRunLoopRef stackLoops[8];
    CFRunLoopRef *loops = stackLoops;
    size_t loopCap = 8;
    if (_regCount > loopCap) {
        loops = (CFRunLoopRef *)malloc(_regCount * sizeof(CFRunLoopRef));
        loopCap = loops ? _regCount : 0;
    }
    size_t loopCount = 0;
    for (size_t i = 0; i < _regCount && loopCount < loopCap; i++) {
        CFRunLoopRef cand = _regs[i].rl;
        BOOL seen = NO;
        for (size_t j = 0; j < loopCount; j++) {
            if (loops[j] == cand) {
                seen = YES;
                break;
            }
        }
        if (!seen)
            loops[loopCount++] = (CFRunLoopRef)CFRetain(cand);
    }
    pthread_mutex_unlock(&_lock);

    CFRunLoopSourceSignal(src);
    for (size_t i = 0; i < loopCount; i++) {
        CFRunLoopWakeUp(loops[i]);
        CFRelease(loops[i]);
    }
    if (loops != stackLoops)
        free(loops);
    CFRelease(src);
}

- (void)kidoHandleRunLoopTick
{
    /* Hold strong self + target across callback so re-entrant invalidate cannot UAF. */
    [self retain];
    pthread_mutex_lock(&_lock);
    if (_invalidated || _paused || !_target || !_selector) {
        pthread_mutex_unlock(&_lock);
        [self release];
        return;
    }
    id target = [_target retain];
    SEL sel = _selector;
    pthread_mutex_unlock(&_lock);

    ((void (*)(id, SEL, id))objc_msgSend)(target, sel, self);
    [target release];
    [self release];
}

- (void)addToRunLoop:(NSRunLoop *)runloop forMode:(NSRunLoopMode)mode
{
    if (!runloop)
        return;
    CFRunLoopRef cfRL = (CFRunLoopRef)[runloop getCFRunLoop];
    if (!cfRL)
        return;
    CFStringRef cfMode = kcaCopyCFRunLoopMode(mode);

    pthread_mutex_lock(&_lock);
    if (_invalidated) {
        pthread_mutex_unlock(&_lock);
        CFRelease(cfMode);
        return;
    }

    /* Record (runloop, mode) pair if not already registered. */
    BOOL already = NO;
    for (size_t i = 0; i < _regCount; i++) {
        if (_regs[i].rl == cfRL && CFEqual(_regs[i].mode, cfMode)) {
            already = YES;
            break;
        }
    }
    if (!already) {
        if (_regCount == _regCap) {
            size_t newCap = (_regCap == 0) ? 4u : (_regCap * 2u);
            kca_dl_reg_t *nr = (kca_dl_reg_t *)realloc(_regs, newCap * sizeof(kca_dl_reg_t));
            if (!nr) {
                pthread_mutex_unlock(&_lock);
                CFRelease(cfMode);
                return;
            }
            _regs = nr;
            _regCap = newCap;
        }
        _regs[_regCount].rl = (CFRunLoopRef)CFRetain(cfRL);
        _regs[_regCount].mode = (CFStringRef)CFRetain(cfMode);
        _regCount++;
    }

    if (!_rlSource) {
        CFRunLoopSourceContext ctx;
        memset(&ctx, 0, sizeof(ctx));
        ctx.version = 0;
        ctx.info = (void *)self;
        ctx.retain = kcaDLRetain;
        ctx.release = kcaDLRelease;
        ctx.perform = kcaDLPerform;
        _rlSource = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &ctx);
    }
    CFRunLoopSourceRef src = _rlSource ? (CFRunLoopSourceRef)CFRetain(_rlSource) : NULL;

    if (!_timerSource && _rlSource) {
        dispatch_queue_t q = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0);
        dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0,
                                                         DISPATCH_TIMER_STRICT, q);
        if (timer) {
            _timerSource = (void *)timer;
            /* Explicit +1 via void * so Blocks runtime does not double-retain; released in cancel handler. */
            void *rawSelf = (void *)[self retain];
            dispatch_source_set_event_handler(timer, ^{
                [(CADisplayLink *)rawSelf kidoTimerFired];
            });
            dispatch_source_set_cancel_handler(timer, ^{
                [(CADisplayLink *)rawSelf release];
            });
            [self kidoConfigureTimerLocked];
            _scheduled = YES;
            dispatch_resume(timer);
        }
    }
    pthread_mutex_unlock(&_lock);

    if (src) {
        CFRunLoopAddSource(cfRL, src, cfMode);
        CFRelease(src);
    }
    CFRelease(cfMode);
}

- (void)removeFromRunLoop:(NSRunLoop *)runloop forMode:(NSRunLoopMode)mode
{
    if (!runloop)
        return;
    CFRunLoopRef cfRL = (CFRunLoopRef)[runloop getCFRunLoop];
    if (!cfRL)
        return;
    CFStringRef cfMode = kcaCopyCFRunLoopMode(mode);

    /* Keep self alive while tearing down the runloop/timer references. */
    [self retain];
    pthread_mutex_lock(&_lock);
    CFRunLoopSourceRef srcForRemove = _rlSource ? (CFRunLoopSourceRef)CFRetain(_rlSource) : NULL;

    CFRunLoopRef removedRL = NULL;
    CFStringRef removedMode = NULL;
    for (size_t i = 0; i < _regCount; i++) {
        if (_regs[i].rl == cfRL && CFEqual(_regs[i].mode, cfMode)) {
            removedRL = _regs[i].rl;
            removedMode = _regs[i].mode;
            _regs[i] = _regs[_regCount - 1u];
            _regCount--;
            break;
        }
    }

    dispatch_source_t timerToCancel = NULL;
    CFRunLoopSourceRef srcToInvalidate = NULL;
    id targetToRelease = nil;
    if (removedRL != NULL && _regCount == 0) {
        _scheduled = NO;
        timerToCancel = (dispatch_source_t)_timerSource;
        _timerSource = NULL;
        srcToInvalidate = _rlSource;
        _rlSource = NULL;
        targetToRelease = _target;
        _target = nil;
    }
    pthread_mutex_unlock(&_lock);

    if (srcForRemove) {
        CFRunLoopRemoveSource(cfRL, srcForRemove, cfMode);
        CFRelease(srcForRemove);
    }
    if (timerToCancel) {
        dispatch_source_cancel(timerToCancel);
        dispatch_release(timerToCancel);
    }
    if (srcToInvalidate) {
        CFRunLoopSourceInvalidate(srcToInvalidate);
        CFRelease(srcToInvalidate);
    }
    if (removedRL)
        CFRelease(removedRL);
    if (removedMode)
        CFRelease(removedMode);
    [targetToRelease release];
    CFRelease(cfMode);
    [self release];
}

- (void)invalidate
{
    [self retain];
    pthread_mutex_lock(&_lock);
    if (_invalidated && !_timerSource && !_rlSource && _regCount == 0 && !_regs && !_target) {
        pthread_mutex_unlock(&_lock);
        [self release];
        return;
    }
    _invalidated = YES;
    _scheduled = NO;
    dispatch_source_t timer = (dispatch_source_t)_timerSource;
    _timerSource = NULL;
    CFRunLoopSourceRef src = _rlSource;
    _rlSource = NULL;
    kca_dl_reg_t *regs = _regs;
    size_t regCount = _regCount;
    _regs = NULL;
    _regCount = 0;
    _regCap = 0;
    id oldTarget = _target;
    _target = nil;
    pthread_mutex_unlock(&_lock);

    if (timer) {
        dispatch_source_cancel(timer);
        dispatch_release(timer);
    }
    if (src) {
        CFRunLoopSourceInvalidate(src);
        CFRelease(src);
    }
    for (size_t i = 0; i < regCount; i++) {
        if (regs[i].rl) {
            CFRunLoopWakeUp(regs[i].rl);
            CFRelease(regs[i].rl);
        }
        if (regs[i].mode)
            CFRelease(regs[i].mode);
    }
    free(regs);
    [oldTarget release];
    [self release];
}

- (CFTimeInterval)timestamp
{
    pthread_mutex_lock(&_lock);
    CFTimeInterval v = _timestamp;
    pthread_mutex_unlock(&_lock);
    return v;
}

- (CFTimeInterval)duration
{
    pthread_mutex_lock(&_lock);
    CFTimeInterval v = _duration;
    pthread_mutex_unlock(&_lock);
    return v;
}

- (CFTimeInterval)targetTimestamp
{
    pthread_mutex_lock(&_lock);
    CFTimeInterval v = _targetTimestamp;
    pthread_mutex_unlock(&_lock);
    return v;
}

- (BOOL)isPaused
{
    pthread_mutex_lock(&_lock);
    BOOL p = _paused;
    pthread_mutex_unlock(&_lock);
    return p;
}

- (void)setPaused:(BOOL)paused
{
    pthread_mutex_lock(&_lock);
    if (_paused != paused) {
        _paused = paused;
        [self kidoConfigureTimerLocked];
    }
    pthread_mutex_unlock(&_lock);
}

- (NSInteger)preferredFramesPerSecond
{
    pthread_mutex_lock(&_lock);
    NSInteger v = _preferredFramesPerSecond;
    pthread_mutex_unlock(&_lock);
    return v;
}

- (void)setPreferredFramesPerSecond:(NSInteger)fps
{
    pthread_mutex_lock(&_lock);
    _preferredFramesPerSecond = fps;
    [self kidoConfigureTimerLocked];
    pthread_mutex_unlock(&_lock);
}

- (CAFrameRateRange)preferredFrameRateRange
{
    pthread_mutex_lock(&_lock);
    CAFrameRateRange r = _preferredFrameRateRange;
    pthread_mutex_unlock(&_lock);
    return r;
}

- (void)setPreferredFrameRateRange:(CAFrameRateRange)range
{
    pthread_mutex_lock(&_lock);
    _preferredFrameRateRange = range;
    [self kidoConfigureTimerLocked];
    pthread_mutex_unlock(&_lock);
}

@end

/* --- CAShapeLayer --- */

static uint32_t
kcaEncodeFillRule(CAShapeLayerFillRule rule)
{
    if (rule && [rule isEqualToString:kCAFillRuleEvenOdd])
        return kKidoFillEvenOdd;
    return kKidoFillNonZero;
}

static uint32_t
kcaEncodeLineCap(CAShapeLayerLineCap cap)
{
    if (cap && [cap isEqualToString:kCALineCapRound])
        return kKidoCapRound;
    if (cap && [cap isEqualToString:kCALineCapSquare])
        return kKidoCapSquare;
    return kKidoCapButt;
}

static uint32_t
kcaEncodeLineJoin(CAShapeLayerLineJoin join)
{
    if (join && [join isEqualToString:kCALineJoinRound])
        return kKidoJoinRound;
    if (join && [join isEqualToString:kCALineJoinBevel])
        return kKidoJoinBevel;
    return kKidoJoinMiter;
}

@implementation CAShapeLayer

- (instancetype)init
{
    self = [super init];
    if (self) {
        pthread_mutex_init(&_shapeLock, NULL);
        _path = NULL;
        _fillColor = kcaCreateDefaultBlackColor();
        _strokeColor = NULL;
        _lineWidth = kDefLineWidth;
        _miterLimit = kDefMiterLimit;
        _lineCap = [kCALineCapButt copy];
        _lineJoin = [kCALineJoinMiter copy];
        _fillRule = [kCAFillRuleNonZero copy];
        _strokeStart = 0.0;
        _strokeEnd = 1.0;
        _lineDashPattern = nil;
        _lineDashPhase = 0.0;
        _geometryGen = 1;
        _needsRasterize = YES;
    }
    return self;
}

- (void)dealloc
{
    kcaReleasePath(_path);
    _path = NULL;
    kcaReleaseColor(_fillColor);
    _fillColor = NULL;
    kcaReleaseColor(_strokeColor);
    _strokeColor = NULL;
    [_lineCap release];
    [_lineJoin release];
    [_fillRule release];
    [_lineDashPattern release];
    pthread_mutex_destroy(&_shapeLock);
    [super dealloc];
}

- (void)setNeedsDisplay
{
    [super setNeedsDisplay];
    pthread_mutex_lock(&_shapeLock);
    _needsRasterize = YES;
    pthread_mutex_unlock(&_shapeLock);
}

- (CGPathRef)path
{
    pthread_mutex_lock(&_shapeLock);
    CGPathRef p = _path;
    pthread_mutex_unlock(&_shapeLock);
    return p;
}

- (void)setPath:(CGPathRef)path
{
    CGPathRef copied = kcaCopyPath(path);
    pthread_mutex_lock(&_shapeLock);
    CGPathRef old = _path;
    _path = copied;
    _geometryGen++;
    _needsRasterize = YES;
    pthread_mutex_unlock(&_shapeLock);
    kcaReleasePath(old);
}

- (CGColorRef)fillColor
{
    pthread_mutex_lock(&_shapeLock);
    CGColorRef c = _fillColor;
    pthread_mutex_unlock(&_shapeLock);
    return c;
}

- (void)setFillColor:(CGColorRef)fillColor
{
    CGColorRef retained = kcaRetainColor(fillColor);
    pthread_mutex_lock(&_shapeLock);
    CGColorRef old = _fillColor;
    _fillColor = retained;
    _geometryGen++;
    _needsRasterize = YES;
    pthread_mutex_unlock(&_shapeLock);
    kcaReleaseColor(old);
}

- (CGColorRef)strokeColor
{
    pthread_mutex_lock(&_shapeLock);
    CGColorRef c = _strokeColor;
    pthread_mutex_unlock(&_shapeLock);
    return c;
}

- (void)setStrokeColor:(CGColorRef)strokeColor
{
    CGColorRef retained = kcaRetainColor(strokeColor);
    pthread_mutex_lock(&_shapeLock);
    CGColorRef old = _strokeColor;
    _strokeColor = retained;
    _geometryGen++;
    _needsRasterize = YES;
    pthread_mutex_unlock(&_shapeLock);
    kcaReleaseColor(old);
}

- (CGFloat)lineWidth
{
    pthread_mutex_lock(&_shapeLock);
    CGFloat w = _lineWidth;
    pthread_mutex_unlock(&_shapeLock);
    return w;
}

- (void)setLineWidth:(CGFloat)lineWidth
{
    pthread_mutex_lock(&_shapeLock);
    if (_lineWidth != lineWidth) {
        _lineWidth = lineWidth;
        _geometryGen++;
        _needsRasterize = YES;
    }
    pthread_mutex_unlock(&_shapeLock);
}

- (CAShapeLayerLineCap)lineCap
{
    pthread_mutex_lock(&_shapeLock);
    CAShapeLayerLineCap v = [[_lineCap retain] autorelease];
    pthread_mutex_unlock(&_shapeLock);
    return v;
}

- (void)setLineCap:(CAShapeLayerLineCap)lineCap
{
    CAShapeLayerLineCap copied = [(lineCap ? lineCap : kCALineCapButt) copy];
    pthread_mutex_lock(&_shapeLock);
    CAShapeLayerLineCap old = _lineCap;
    _lineCap = copied;
    _geometryGen++;
    _needsRasterize = YES;
    pthread_mutex_unlock(&_shapeLock);
    [old release];
}

- (CAShapeLayerLineJoin)lineJoin
{
    pthread_mutex_lock(&_shapeLock);
    CAShapeLayerLineJoin v = [[_lineJoin retain] autorelease];
    pthread_mutex_unlock(&_shapeLock);
    return v;
}

- (void)setLineJoin:(CAShapeLayerLineJoin)lineJoin
{
    CAShapeLayerLineJoin copied = [(lineJoin ? lineJoin : kCALineJoinMiter) copy];
    pthread_mutex_lock(&_shapeLock);
    CAShapeLayerLineJoin old = _lineJoin;
    _lineJoin = copied;
    _geometryGen++;
    _needsRasterize = YES;
    pthread_mutex_unlock(&_shapeLock);
    [old release];
}

- (CGFloat)miterLimit
{
    pthread_mutex_lock(&_shapeLock);
    CGFloat m = _miterLimit;
    pthread_mutex_unlock(&_shapeLock);
    return m;
}

- (void)setMiterLimit:(CGFloat)miterLimit
{
    pthread_mutex_lock(&_shapeLock);
    if (_miterLimit != miterLimit) {
        _miterLimit = miterLimit;
        _geometryGen++;
        _needsRasterize = YES;
    }
    pthread_mutex_unlock(&_shapeLock);
}

- (CAShapeLayerFillRule)fillRule
{
    pthread_mutex_lock(&_shapeLock);
    CAShapeLayerFillRule v = [[_fillRule retain] autorelease];
    pthread_mutex_unlock(&_shapeLock);
    return v;
}

- (void)setFillRule:(CAShapeLayerFillRule)fillRule
{
    CAShapeLayerFillRule copied = [(fillRule ? fillRule : kCAFillRuleNonZero) copy];
    pthread_mutex_lock(&_shapeLock);
    CAShapeLayerFillRule old = _fillRule;
    _fillRule = copied;
    _geometryGen++;
    _needsRasterize = YES;
    pthread_mutex_unlock(&_shapeLock);
    [old release];
}

- (CGFloat)strokeStart
{
    pthread_mutex_lock(&_shapeLock);
    CGFloat v = _strokeStart;
    pthread_mutex_unlock(&_shapeLock);
    return v;
}

- (void)setStrokeStart:(CGFloat)strokeStart
{
    pthread_mutex_lock(&_shapeLock);
    if (_strokeStart != strokeStart) {
        _strokeStart = strokeStart;
        _geometryGen++;
        _needsRasterize = YES;
    }
    pthread_mutex_unlock(&_shapeLock);
}

- (CGFloat)strokeEnd
{
    pthread_mutex_lock(&_shapeLock);
    CGFloat v = _strokeEnd;
    pthread_mutex_unlock(&_shapeLock);
    return v;
}

- (void)setStrokeEnd:(CGFloat)strokeEnd
{
    pthread_mutex_lock(&_shapeLock);
    if (_strokeEnd != strokeEnd) {
        _strokeEnd = strokeEnd;
        _geometryGen++;
        _needsRasterize = YES;
    }
    pthread_mutex_unlock(&_shapeLock);
}

- (NSArray *)lineDashPattern
{
    pthread_mutex_lock(&_shapeLock);
    NSArray *v = _lineDashPattern ? [[_lineDashPattern copy] autorelease] : nil;
    pthread_mutex_unlock(&_shapeLock);
    return v;
}

- (void)setLineDashPattern:(NSArray *)lineDashPattern
{
    NSArray *copied = [lineDashPattern copy];
    pthread_mutex_lock(&_shapeLock);
    NSArray *old = _lineDashPattern;
    _lineDashPattern = copied;
    _geometryGen++;
    _needsRasterize = YES;
    pthread_mutex_unlock(&_shapeLock);
    [old release];
}

- (CGFloat)lineDashPhase
{
    pthread_mutex_lock(&_shapeLock);
    CGFloat v = _lineDashPhase;
    pthread_mutex_unlock(&_shapeLock);
    return v;
}

- (void)setLineDashPhase:(CGFloat)lineDashPhase
{
    pthread_mutex_lock(&_shapeLock);
    if (_lineDashPhase != lineDashPhase) {
        _lineDashPhase = lineDashPhase;
        _geometryGen++;
        _needsRasterize = YES;
    }
    pthread_mutex_unlock(&_shapeLock);
}

- (void)kidoCopyShapeState:(KidoCAShapeState *)outState
{
    if (!outState)
        return;
    pthread_mutex_lock(&_shapeLock);
    outState->path = kcaRetainPath(_path);
    outState->fillColor = kcaRetainColor(_fillColor);
    outState->strokeColor = kcaRetainColor(_strokeColor);
    outState->lineWidth = _lineWidth;
    outState->miterLimit = _miterLimit;
    outState->strokeStart = _strokeStart;
    outState->strokeEnd = _strokeEnd;
    outState->lineDashPhase = _lineDashPhase;
    outState->fillRule = kcaEncodeFillRule(_fillRule);
    outState->lineCap = kcaEncodeLineCap(_lineCap);
    outState->lineJoin = kcaEncodeLineJoin(_lineJoin);
    outState->geometryGen = _geometryGen;
    pthread_mutex_unlock(&_shapeLock);
}

+ (void)kidoReleaseShapeState:(KidoCAShapeState *)state
{
    KidoCAShapeStateRelease(state);
}

- (uint64_t)kidoGeometryGeneration
{
    pthread_mutex_lock(&_shapeLock);
    uint64_t gen = _geometryGen;
    pthread_mutex_unlock(&_shapeLock);
    return gen;
}

- (BOOL)kidoNeedsRasterize
{
    pthread_mutex_lock(&_shapeLock);
    BOOL dirty = _needsRasterize;
    pthread_mutex_unlock(&_shapeLock);
    return dirty;
}

- (void)kidoClearNeedsRasterize
{
    pthread_mutex_lock(&_shapeLock);
    _needsRasterize = NO;
    pthread_mutex_unlock(&_shapeLock);
}

@end

void
KidoCAShapeStateRelease(KidoCAShapeState *state)
{
    if (!state)
        return;
    kcaReleasePath(state->path);
    kcaReleaseColor(state->fillColor);
    kcaReleaseColor(state->strokeColor);
    state->path = NULL;
    state->fillColor = NULL;
    state->strokeColor = NULL;
}

/* --- KidoCAMetalDrawable --- */

@implementation KidoCAMetalDrawable

- (instancetype)initWithDevice:(id)device
                         layer:(CAMetalLayer *)layer
                       texture:(id)texture
                 surfaceHandle:(uint64_t)surfaceHandle
                    drawableID:(uint64_t)drawableId
{
    self = [super init];
    if (self) {
        _device = [device retain];
        _layer = [layer retain];
        _texture = [texture retain];
        _surfaceHandle = surfaceHandle;
        _drawableId = drawableId;
        _presentedTime = 0.0;
        _presented = 0;
        _handlersFired = 0;
        pthread_mutex_init(&_lock, NULL);
    }
    return self;
}

- (void)dealloc
{
    /* If the caller acquired this drawable and dropped it without presenting, return the slot. */
    if (__atomic_load_n(&_presented, __ATOMIC_ACQUIRE) == 0 &&
        _device && _surfaceHandle != 0 && _drawableId != 0 &&
        [_device respondsToSelector:@selector(kidoPresentDrawableForSurface:drawableId:flags:targetTimeNs:minDurationNs:outPresentedTimeNs:outStateFlags:)]) {
        [_device kidoPresentDrawableForSurface:_surfaceHandle
                                    drawableId:_drawableId
                                         flags:KMTL_PRESENT_FLAG_DISCARD
                                  targetTimeNs:0
                                 minDurationNs:0
                            outPresentedTimeNs:NULL
                                 outStateFlags:NULL];
    }

    for (size_t i = 0; i < _handlerCount; i++)
        Block_release(_handlers[i]);
    free(_handlers);
    pthread_mutex_destroy(&_lock);
    [_texture release];
    [_layer release];
    [_device release];
    [super dealloc];
}

- (id)texture { return _texture; }
- (CAMetalLayer *)layer { return _layer; }
- (NSUInteger)drawableID { return (NSUInteger)_drawableId; }
- (CFTimeInterval)presentedTime
{
    pthread_mutex_lock(&_lock);
    CFTimeInterval t = _presentedTime;
    pthread_mutex_unlock(&_lock);
    return t;
}

- (uint64_t)kidoSurfaceHandle { return _surfaceHandle; }
- (uint64_t)kidoDrawableID { return _drawableId; }

- (BOOL)kidoMarkScheduledForPresent
{
    int32_t expected = 0;
    return __atomic_compare_exchange_n(&_presented, &expected, 1, 0,
                                       __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE) != 0;
}

- (BOOL)kidoHasPresentedHandlers
{
    pthread_mutex_lock(&_lock);
    BOOL has = (_handlerCount > 0);
    pthread_mutex_unlock(&_lock);
    return has;
}

- (void)addPresentedHandler:(MTLDrawablePresentedHandler)block
{
    if (!block)
        return;
    MTLDrawablePresentedHandler copied = Block_copy(block);
    BOOL invokeNow = NO;

    pthread_mutex_lock(&_lock);
    if (__atomic_load_n(&_handlersFired, __ATOMIC_ACQUIRE) != 0) {
        invokeNow = YES;
    } else {
        if (_handlerCount == _handlerCap) {
            size_t nc = _handlerCap ? (_handlerCap * 2) : kInitHandlerCap;
            MTLDrawablePresentedHandler *na = (MTLDrawablePresentedHandler *)realloc(
                _handlers, nc * sizeof(MTLDrawablePresentedHandler));
            if (na) {
                _handlers = na;
                _handlerCap = nc;
            }
        }
        if (_handlerCount < _handlerCap) {
            _handlers[_handlerCount++] = copied;
            copied = NULL;
        }
    }
    pthread_mutex_unlock(&_lock);

    if (invokeNow && copied) {
        copied(self);
        Block_release(copied);
    } else if (copied) {
        Block_release(copied);
    }
}

- (void)kidoInvokePresentedHandlersWithTime:(double)presentedTime
{
    int32_t expected = 0;
    if (!__atomic_compare_exchange_n(&_handlersFired, &expected, 1, 0,
                                     __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE))
        return;

    MTLDrawablePresentedHandler *list = NULL;
    size_t count = 0;
    pthread_mutex_lock(&_lock);
    _presentedTime = presentedTime > 0.0 ? presentedTime : CACurrentMediaTime();
    list = _handlers;
    count = _handlerCount;
    _handlers = NULL;
    _handlerCount = 0;
    _handlerCap = 0;
    pthread_mutex_unlock(&_lock);

    for (size_t i = 0; i < count; i++) {
        list[i](self);
        Block_release(list[i]);
    }
    free(list);
}

- (void)kidoPresentStandaloneWithFlags:(uint32_t)flags
                          targetTimeNs:(uint64_t)targetTimeNs
                         minDurationNs:(uint64_t)minDurationNs
{
    if (![self kidoMarkScheduledForPresent])
        return;
    if (!_device || _surfaceHandle == 0 || _drawableId == 0)
        return;
    uint64_t presentedNs = 0;
    uint32_t stateFlags = 0;
    [_device kidoPresentDrawableForSurface:_surfaceHandle
                                drawableId:_drawableId
                                     flags:flags
                              targetTimeNs:targetTimeNs
                             minDurationNs:minDurationNs
                        outPresentedTimeNs:&presentedNs
                             outStateFlags:&stateFlags];
    double pt = presentedNs > 0 ? ((double)presentedNs * kSecPerNs) : CACurrentMediaTime();
    [self kidoInvokePresentedHandlersWithTime:pt];
}

- (void)present
{
    [self kidoPresentStandaloneWithFlags:0 targetTimeNs:0 minDurationNs:0];
}

- (void)presentAtTime:(CFTimeInterval)presentationTime
{
    uint64_t ns = (presentationTime > 0.0 && isfinite(presentationTime))
                      ? (uint64_t)(presentationTime * kNsPerSec)
                      : 0;
    [self kidoPresentStandaloneWithFlags:KMTL_PRESENT_FLAG_AT_TIME
                            targetTimeNs:ns
                           minDurationNs:0];
}

- (void)presentAfterMinimumDuration:(CFTimeInterval)duration
{
    uint64_t ns = (duration > 0.0 && isfinite(duration))
                      ? (uint64_t)(duration * kNsPerSec)
                      : 0;
    [self kidoPresentStandaloneWithFlags:KMTL_PRESENT_FLAG_AFTER_MIN_DUR
                            targetTimeNs:0
                           minDurationNs:ns];
}

@end

/* --- CAMetalLayer --- */

@implementation CAMetalLayer

- (instancetype)init
{
    self = [super init];
    if (self) {
        pthread_mutex_init(&_layerLock, NULL);
        _pixelFormat = KidoMTLPixelFormatBGRA8Unorm;
        _framebufferOnly = YES;
        _drawableSize.width = 0.0;
        _drawableSize.height = 0.0;
        _userSetDrawableSize = NO;
        _maximumDrawableCount = kDefDrawables;
        _presentsWithTransaction = NO;
        _displaySyncEnabled = YES;
        _allowsNextDrawableTimeout = YES;
        _wantsExtendedDynamicRangeContent = NO;
        _opaque = YES;
        _dirty = NO;
        memset(&_lastInfo, 0, sizeof(_lastInfo));
        _lastStateFlags = 0;
    }
    return self;
}

- (void)dealloc
{
    if (_surfaceDevice && _surfaceHandle != 0) {
        [_surfaceDevice kidoDestroySurface:_surfaceHandle];
        _surfaceHandle = 0;
    }
    [_surfaceDevice release];
    [_device release];
    pthread_mutex_destroy(&_layerLock);
    [super dealloc];
}

- (id)preferredDevice
{
    return [MTLCreateSystemDefaultDevice() autorelease];
}

- (id)device
{
    pthread_mutex_lock(&_layerLock);
    id d = [[_device retain] autorelease];
    pthread_mutex_unlock(&_layerLock);
    return d;
}

- (void)setDevice:(id)device
{
    pthread_mutex_lock(&_layerLock);
    if (_device != device) {
        [_device release];
        _device = [device retain];
        _dirty = YES;
    }
    pthread_mutex_unlock(&_layerLock);
}

- (NSUInteger)pixelFormat
{
    pthread_mutex_lock(&_layerLock);
    NSUInteger pf = _pixelFormat;
    pthread_mutex_unlock(&_layerLock);
    return pf;
}

- (void)setPixelFormat:(NSUInteger)pixelFormat
{
    pthread_mutex_lock(&_layerLock);
    if (_pixelFormat != pixelFormat) {
        _pixelFormat = pixelFormat;
        _dirty = YES;
    }
    pthread_mutex_unlock(&_layerLock);
}

- (BOOL)framebufferOnly
{
    pthread_mutex_lock(&_layerLock);
    BOOL fb = _framebufferOnly;
    pthread_mutex_unlock(&_layerLock);
    return fb;
}

- (void)setFramebufferOnly:(BOOL)framebufferOnly
{
    pthread_mutex_lock(&_layerLock);
    if (_framebufferOnly != framebufferOnly) {
        _framebufferOnly = framebufferOnly;
        _dirty = YES;
    }
    pthread_mutex_unlock(&_layerLock);
}

- (CGSize)drawableSize
{
    pthread_mutex_lock(&_layerLock);
    CGSize sz = _drawableSize;
    pthread_mutex_unlock(&_layerLock);
    return sz;
}

- (void)setDrawableSize:(CGSize)drawableSize
{
    pthread_mutex_lock(&_layerLock);
    if (drawableSize.width > 0.0 && drawableSize.height > 0.0 &&
        isfinite(drawableSize.width) && isfinite(drawableSize.height)) {
        if (!_userSetDrawableSize ||
            _drawableSize.width != drawableSize.width ||
            _drawableSize.height != drawableSize.height) {
            _drawableSize = drawableSize;
            _userSetDrawableSize = YES;
            _dirty = YES;
        }
    } else {
        /* Setting {0, 0} returns to automatic tracking of host window backing pixel size. */
        _drawableSize.width = 0.0;
        _drawableSize.height = 0.0;
        _userSetDrawableSize = NO;
        _dirty = YES;
    }
    pthread_mutex_unlock(&_layerLock);
}

- (NSUInteger)maximumDrawableCount
{
    pthread_mutex_lock(&_layerLock);
    NSUInteger c = _maximumDrawableCount;
    pthread_mutex_unlock(&_layerLock);
    return c;
}

- (void)setMaximumDrawableCount:(NSUInteger)maximumDrawableCount
{
    if (maximumDrawableCount < kMinDrawables)
        maximumDrawableCount = kMinDrawables;
    if (maximumDrawableCount > kMaxDrawables)
        maximumDrawableCount = kMaxDrawables;
    pthread_mutex_lock(&_layerLock);
    if (_maximumDrawableCount != maximumDrawableCount) {
        _maximumDrawableCount = maximumDrawableCount;
        _dirty = YES;
    }
    pthread_mutex_unlock(&_layerLock);
}

- (BOOL)presentsWithTransaction
{
    pthread_mutex_lock(&_layerLock);
    BOOL v = _presentsWithTransaction;
    pthread_mutex_unlock(&_layerLock);
    return v;
}

- (void)setPresentsWithTransaction:(BOOL)presentsWithTransaction
{
    pthread_mutex_lock(&_layerLock);
    _presentsWithTransaction = presentsWithTransaction;
    pthread_mutex_unlock(&_layerLock);
}

- (BOOL)displaySyncEnabled
{
    pthread_mutex_lock(&_layerLock);
    BOOL v = _displaySyncEnabled;
    pthread_mutex_unlock(&_layerLock);
    return v;
}

- (void)setDisplaySyncEnabled:(BOOL)displaySyncEnabled
{
    pthread_mutex_lock(&_layerLock);
    if (_displaySyncEnabled != displaySyncEnabled) {
        _displaySyncEnabled = displaySyncEnabled;
        _dirty = YES;
    }
    pthread_mutex_unlock(&_layerLock);
}

- (BOOL)allowsNextDrawableTimeout
{
    pthread_mutex_lock(&_layerLock);
    BOOL v = _allowsNextDrawableTimeout;
    pthread_mutex_unlock(&_layerLock);
    return v;
}

- (void)setAllowsNextDrawableTimeout:(BOOL)allowsNextDrawableTimeout
{
    pthread_mutex_lock(&_layerLock);
    _allowsNextDrawableTimeout = allowsNextDrawableTimeout;
    pthread_mutex_unlock(&_layerLock);
}

- (BOOL)wantsExtendedDynamicRangeContent
{
    pthread_mutex_lock(&_layerLock);
    BOOL v = _wantsExtendedDynamicRangeContent;
    pthread_mutex_unlock(&_layerLock);
    return v;
}

- (void)setWantsExtendedDynamicRangeContent:(BOOL)wants
{
    pthread_mutex_lock(&_layerLock);
    _wantsExtendedDynamicRangeContent = wants;
    pthread_mutex_unlock(&_layerLock);
}

- (void)kidoApplySurfaceInfoLocked:(const struct kmtl_surface_info *)info
{
    if (!info)
        return;
    _lastInfo = *info;
    _lastStateFlags = info->state_flags;
    if (info->scale_milli >= kMinScaleMilli)
        _contentsScale = (CGFloat)info->scale_milli / kScaleMilliDiv;
    if (!_userSetDrawableSize && info->width > 0 && info->height > 0) {
        _drawableSize.width = (CGFloat)info->width;
        _drawableSize.height = (CGFloat)info->height;
    }
    if (info->window_width > 0 && info->window_height > 0) {
        _bounds.origin.x = 0.0;
        _bounds.origin.y = 0.0;
        _bounds.size.width = (CGFloat)info->window_width;
        _bounds.size.height = (CGFloat)info->window_height;
        _frame.size = _bounds.size;
    }
}

- (BOOL)kidoEnsureSurfaceLockedWithDeviceOut:(id *)devOut
                            surfaceHandleOut:(uint64_t *)handleOut
                          framebufferOnlyOut:(BOOL *)fbOnlyOut
                             allowTimeoutOut:(BOOL *)allowTimeoutOut
{
    id dev = _device;
    if (!dev) {
        dev = MTLCreateSystemDefaultDevice();
        if (!dev)
            return NO;
        _device = dev; /* transfers +1 ownership */
    }

    if (![dev respondsToSelector:@selector(kidoSupportsDisplay)] || ![dev kidoSupportsDisplay])
        return NO;

    uint32_t reqW = _userSetDrawableSize ? (uint32_t)llround(_drawableSize.width) : 0;
    uint32_t reqH = _userSetDrawableSize ? (uint32_t)llround(_drawableSize.height) : 0;
    if (_surfaceHandle == 0 || _surfaceDevice != dev) {
        if (_surfaceDevice && _surfaceHandle != 0) {
            [_surfaceDevice kidoDestroySurface:_surfaceHandle];
            _surfaceHandle = 0;
        }
        [_surfaceDevice release];
        _surfaceDevice = nil;

        struct kmtl_surface_info info;
        memset(&info, 0, sizeof(info));
        uint64_t h = [dev kidoCreateSurfaceWithWidth:reqW
                                              height:reqH
                                         pixelFormat:_pixelFormat
                                       drawableCount:(uint32_t)_maximumDrawableCount
                                     framebufferOnly:_framebufferOnly
                                  displaySyncEnabled:_displaySyncEnabled
                                             outInfo:&info];
        if (h == 0)
            return NO;
        _surfaceHandle = h;
        _surfaceDevice = [dev retain];
        _dirty = NO;
        [self kidoApplySurfaceInfoLocked:&info];
    } else if (_dirty) {
        struct kmtl_surface_info info;
        memset(&info, 0, sizeof(info));
        BOOL ok = [dev kidoConfigureSurface:_surfaceHandle
                                      width:reqW
                                     height:reqH
                                pixelFormat:_pixelFormat
                              drawableCount:(uint32_t)_maximumDrawableCount
                            framebufferOnly:_framebufferOnly
                         displaySyncEnabled:_displaySyncEnabled
                                  queryOnly:NO
                                    outInfo:&info];
        if (!ok)
            return NO;
        _dirty = NO;
        [self kidoApplySurfaceInfoLocked:&info];
    }

    if (devOut) *devOut = [dev retain];
    if (handleOut) *handleOut = _surfaceHandle;
    if (fbOnlyOut) *fbOnlyOut = _framebufferOnly;
    if (allowTimeoutOut) *allowTimeoutOut = _allowsNextDrawableTimeout;
    return YES;
}

- (id<CAMetalDrawable>)nextDrawable
{
    id dev = nil;
    uint64_t surfaceHandle = 0;
    BOOL fbOnly = YES;
    BOOL allowTimeout = YES;

    pthread_mutex_lock(&_layerLock);
    BOOL ready = [self kidoEnsureSurfaceLockedWithDeviceOut:&dev
                                           surfaceHandleOut:&surfaceHandle
                                         framebufferOnlyOut:&fbOnly
                                            allowTimeoutOut:&allowTimeout];
    pthread_mutex_unlock(&_layerLock);

    if (!ready || !dev || surfaceHandle == 0) {
        [dev release];
        return nil;
    }

    struct kmtl_drawable_info dinfo;
    memset(&dinfo, 0, sizeof(dinfo));
    id tex = [dev kidoAcquireDrawableForSurface:surfaceHandle
                                framebufferOnly:fbOnly
                                   allowTimeout:allowTimeout
                                        outInfo:&dinfo];
    if (!tex || dinfo.drawable_id == 0) {
        [dev release];
        return nil;
    }

    pthread_mutex_lock(&_layerLock);
    _lastStateFlags = dinfo.state_flags;
    if ((dinfo.state_flags & KMTL_SURFACE_STATE_RESIZED) != 0 && !_userSetDrawableSize)
        _dirty = YES;
    pthread_mutex_unlock(&_layerLock);

    KidoCAMetalDrawable *drawable = [[KidoCAMetalDrawable alloc] initWithDevice:dev
                                                                          layer:self
                                                                        texture:tex
                                                                  surfaceHandle:surfaceHandle
                                                                     drawableID:dinfo.drawable_id];
    [dev release];
    return [drawable autorelease];
}

- (BOOL)kidoRefreshDisplayState
{
    pthread_mutex_lock(&_layerLock);
    id dev = _surfaceDevice ? [_surfaceDevice retain] : nil;
    uint64_t sh = _surfaceHandle;
    if (!dev || sh == 0) {
        BOOL ok = [self kidoEnsureSurfaceLockedWithDeviceOut:&dev
                                            surfaceHandleOut:&sh
                                          framebufferOnlyOut:NULL
                                             allowTimeoutOut:NULL];
        pthread_mutex_unlock(&_layerLock);
        [dev release];
        return ok;
    }
    NSUInteger pf = _pixelFormat;
    NSUInteger dc = _maximumDrawableCount;
    BOOL fb = _framebufferOnly;
    BOOL ds = _displaySyncEnabled;
    pthread_mutex_unlock(&_layerLock);

    struct kmtl_surface_info info;
    memset(&info, 0, sizeof(info));
    BOOL ok = [dev kidoConfigureSurface:sh
                                  width:0
                                 height:0
                            pixelFormat:pf
                          drawableCount:(uint32_t)dc
                        framebufferOnly:fb
                     displaySyncEnabled:ds
                              queryOnly:YES
                                outInfo:&info];
    [dev release];
    if (ok) {
        pthread_mutex_lock(&_layerLock);
        [self kidoApplySurfaceInfoLocked:&info];
        pthread_mutex_unlock(&_layerLock);
    }
    return ok;
}

- (BOOL)kidoWindowClosed
{
    pthread_mutex_lock(&_layerLock);
    BOOL closed = (_lastStateFlags & KMTL_SURFACE_STATE_CLOSED) != 0;
    pthread_mutex_unlock(&_layerLock);
    return closed;
}

- (CGSize)kidoWindowSize
{
    pthread_mutex_lock(&_layerLock);
    CGSize sz = { (CGFloat)_lastInfo.window_width, (CGFloat)_lastInfo.window_height };
    pthread_mutex_unlock(&_layerLock);
    return sz;
}

- (CGSize)kidoBackingSize
{
    pthread_mutex_lock(&_layerLock);
    CGSize sz = { (CGFloat)_lastInfo.width, (CGFloat)_lastInfo.height };
    pthread_mutex_unlock(&_layerLock);
    return sz;
}

@end
