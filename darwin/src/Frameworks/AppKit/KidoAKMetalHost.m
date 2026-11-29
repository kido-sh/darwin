/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Hosted CAMetalLayer subview swapchain for AppKit NSWindows inside Minato.
 * Intercepts nextDrawable / presentDrawable ONLY for CAMetalLayers bound to an
 * AppKit NSView, leaving standalone display CAMetalLayers untouched.
 */
#import "KidoAppKitInternal.h"

#include <Block.h>
#include <math.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdlib.h>

enum {
    kAkHostRingSlots = 3u,
    kAkHostMinDim    = 1u,
};

@class KidoAKHostedSwapchain;

@interface KidoAKHostedDrawable : NSObject <CAMetalDrawable> {
@public
    id<MTLTexture> _texture;
    CAMetalLayer *_layer;
    KidoAKHostedSwapchain *_swapchain;
    NSUInteger _drawableID;
    CFTimeInterval _presentedTime;
    NSMutableArray *_handlers;
}
- (void)kidoMarkPresentedOnCommandBuffer:(id<MTLCommandBuffer>)cmdBuf;
@end

@interface KidoAKHostedSwapchain : NSObject {
@public
    __unsafe_unretained CAMetalLayer *_layer;
    __unsafe_unretained NSView *_view;
    __unsafe_unretained NSWindow *_window;
    id<MTLDevice> _device;
    id<MTLTexture> _ring[kAkHostRingSlots];
    id<MTLTexture> _latestPresented;
    uint32_t _width;
    uint32_t _height;
    MTLPixelFormat _pixelFormat;
    uint32_t _cursor;
    NSUInteger _nextID;
}
- (id<CAMetalDrawable>)acquireDrawable;
- (void)notePresentedTexture:(id<MTLTexture>)tex;
@end

static pthread_mutex_t gHostLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableDictionary *gHostedMap = nil;
static NSMutableSet *gHookedCmdBufClasses = nil;
static BOOL gLayerHookInstalled = NO;

typedef id (*NextDrawableIMP)(id, SEL);
typedef void (*PresentDrawableIMP)(id, SEL, id);
typedef void (*PresentAtTimeIMP)(id, SEL, id, CFTimeInterval);
typedef void (*PresentAfterDurIMP)(id, SEL, id, CFTimeInterval);

static NextDrawableIMP gOrigNextDrawable = NULL;

static void kak_hook_cmdbuf_class_locked(Class cls);

@implementation KidoAKHostedDrawable

- (instancetype)initWithTexture:(id<MTLTexture>)tex
                          layer:(CAMetalLayer *)layer
                      swapchain:(KidoAKHostedSwapchain *)swapchain
                     drawableID:(NSUInteger)did
{
    self = [super init];
    if (self) {
        _texture = KAK_RETAIN(tex);
        _layer = layer;
        _swapchain = KAK_RETAIN(swapchain);
        _drawableID = did;
        _handlers = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_handlers);
    KAK_RELEASE(_swapchain);
    KAK_RELEASE(_texture);
    KAK_SUPER_DEALLOC();
}

- (id<MTLTexture>)texture { return _texture; }
- (CAMetalLayer *)layer { return _layer; }
- (CFTimeInterval)presentedTime { return _presentedTime; }
- (NSUInteger)drawableID { return _drawableID; }

- (void)addPresentedHandler:(MTLDrawablePresentedHandler)block
{
    if (block) {
        id copied = [block copy];
        [_handlers addObject:copied];
        KAK_RELEASE(copied);
    }
}

- (void)kidoFireHandlers
{
    _presentedTime = CACurrentMediaTime();
    NSArray *list = [NSArray arrayWithArray:_handlers];
    [_handlers removeAllObjects];
    for (MTLDrawablePresentedHandler h in list)
        h(self);
}

- (void)present
{
    [_swapchain notePresentedTexture:_texture];
    [self kidoFireHandlers];
}

- (void)presentAtTime:(CFTimeInterval)t { (void)t; [self present]; }
- (void)presentAfterMinimumDuration:(CFTimeInterval)d { (void)d; [self present]; }

- (void)kidoMarkPresentedOnCommandBuffer:(id<MTLCommandBuffer>)cmdBuf
{
    [_swapchain notePresentedTexture:_texture];
    if (cmdBuf && _handlers.count > 0u && [cmdBuf respondsToSelector:@selector(addCompletedHandler:)]) {
        KidoAKHostedDrawable *dRef = KAK_RETAIN(self);
        [cmdBuf addCompletedHandler:^(id<MTLCommandBuffer> cb) {
            (void)cb;
            [dRef kidoFireHandlers];
            KAK_RELEASE(dRef);
        }];
    } else {
        [self kidoFireHandlers];
    }
}

@end

@implementation KidoAKHostedSwapchain

- (void)dealloc
{
    for (uint32_t i = 0u; i < kAkHostRingSlots; i++)
        KAK_RELEASE(_ring[i]);
    KAK_RELEASE(_latestPresented);
    KAK_RELEASE(_device);
    KAK_SUPER_DEALLOC();
}

- (void)ensureRingForDevice:(id<MTLDevice>)dev width:(uint32_t)w height:(uint32_t)h format:(MTLPixelFormat)pf
{
    if (!dev || w == 0u || h == 0u) return;
    if (_device == dev && _width == w && _height == h && _pixelFormat == pf && _ring[0] != nil)
        return;

    for (uint32_t i = 0u; i < kAkHostRingSlots; i++) {
        KAK_RELEASE(_ring[i]);
        _ring[i] = nil;
    }
    KAK_RELEASE(_latestPresented);
    _latestPresented = nil;

    if (_device != dev) {
        KAK_RELEASE(_device);
        _device = KAK_RETAIN(dev);
    }
    _width = w;
    _height = h;
    _pixelFormat = pf ? pf : MTLPixelFormatBGRA8Unorm;

    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:_pixelFormat
                                                                                  width:(NSUInteger)_width
                                                                                 height:(NSUInteger)_height
                                                                              mipmapped:NO];
    td.storageMode = MTLStorageModePrivate;
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    for (uint32_t i = 0u; i < kAkHostRingSlots; i++)
        _ring[i] = [_device newTextureWithDescriptor:td];
    _cursor = 0u;

    /* Ensure the device's concrete command buffer class has presentDrawable hooked. */
    id<MTLCommandQueue> q = [_device newCommandQueue];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    if (cb) {
        pthread_mutex_lock(&gHostLock);
        kak_hook_cmdbuf_class_locked([cb class]);
        pthread_mutex_unlock(&gHostLock);
    }
    KAK_RELEASE(q);
}

- (id<CAMetalDrawable>)acquireDrawable
{
    CAMetalLayer *ml = _layer;
    if (!ml) return nil;
    id<MTLDevice> dev = ml.device;
    if (!dev) {
        dev = MTLCreateSystemDefaultDevice();
        if (dev) {
            ml.device = dev;
            KAK_RELEASE(dev);
            dev = ml.device;
        }
    }
    if (!dev) return nil;

    CGSize ds = ml.drawableSize;
    uint32_t w = (ds.width >= 1.0) ? (uint32_t)llround(ds.width) : 0u;
    uint32_t h = (ds.height >= 1.0) ? (uint32_t)llround(ds.height) : 0u;
    if ((w == 0u || h == 0u) && _view) {
        CGFloat sc = _window ? _window.backingScaleFactor : 1.0;
        if (sc <= 0.0) sc = 1.0;
        w = (uint32_t)llround(fmax(1.0, _view.bounds.size.width * sc));
        h = (uint32_t)llround(fmax(1.0, _view.bounds.size.height * sc));
        ml.drawableSize = CGSizeMake((CGFloat)w, (CGFloat)h);
    }
    if (w < kAkHostMinDim) w = kAkHostMinDim;
    if (h < kAkHostMinDim) h = kAkHostMinDim;

    [self ensureRingForDevice:dev width:w height:h format:ml.pixelFormat];
    id<MTLTexture> tex = _ring[_cursor % kAkHostRingSlots];
    _cursor++;
    if (!tex) return nil;

    KidoAKHostedDrawable *d = [[KidoAKHostedDrawable alloc] initWithTexture:tex
                                                                      layer:ml
                                                                  swapchain:self
                                                                 drawableID:++_nextID];
    return KAK_AUTORELEASE(d);
}

- (void)notePresentedTexture:(id<MTLTexture>)tex
{
    if (!tex) return;
    pthread_mutex_lock(&gHostLock);
    if (_latestPresented != tex) {
        KAK_RELEASE(_latestPresented);
        _latestPresented = KAK_RETAIN(tex);
    }
    NSWindow *win = _window;
    pthread_mutex_unlock(&gHostLock);
    if (win)
        [win kidoNotifyHostedMetalPresented];
}

@end

/* --- Swizzled CAMetalLayer & MTLCommandBuffer Trampolines --- */

static id kak_swizzled_nextDrawable(id self, SEL _cmd)
{
    pthread_mutex_lock(&gHostLock);
    NSValue *key = [NSValue valueWithPointer:(__bridge const void *)self];
    KidoAKHostedSwapchain *sc = gHostedMap ? KAK_RETAIN(gHostedMap[key]) : nil;
    pthread_mutex_unlock(&gHostLock);

    if (sc) {
        id<CAMetalDrawable> d = [sc acquireDrawable];
        KAK_RELEASE(sc);
        return d;
    }
    return gOrigNextDrawable ? gOrigNextDrawable(self, _cmd) : nil;
}

static const void *kOrigPresentKey = &kOrigPresentKey;
static const void *kOrigPresentAtKey = &kOrigPresentAtKey;
static const void *kOrigPresentDurKey = &kOrigPresentDurKey;

static void kak_swizzled_presentDrawable(id self, SEL _cmd, id drawable)
{
    if (drawable && [drawable isKindOfClass:[KidoAKHostedDrawable class]]) {
        [(KidoAKHostedDrawable *)drawable kidoMarkPresentedOnCommandBuffer:self];
        return;
    }
    NSValue *origVal = objc_getAssociatedObject([self class], kOrigPresentKey);
    PresentDrawableIMP orig = origVal ? (PresentDrawableIMP)[origVal pointerValue] : NULL;
    if (orig) orig(self, _cmd, drawable);
}

static void kak_swizzled_presentAtTime(id self, SEL _cmd, id drawable, CFTimeInterval t)
{
    if (drawable && [drawable isKindOfClass:[KidoAKHostedDrawable class]]) {
        [(KidoAKHostedDrawable *)drawable kidoMarkPresentedOnCommandBuffer:self];
        return;
    }
    NSValue *origVal = objc_getAssociatedObject([self class], kOrigPresentAtKey);
    PresentAtTimeIMP orig = origVal ? (PresentAtTimeIMP)[origVal pointerValue] : NULL;
    if (orig) orig(self, _cmd, drawable, t);
}

static void kak_swizzled_presentAfterDur(id self, SEL _cmd, id drawable, CFTimeInterval d)
{
    if (drawable && [drawable isKindOfClass:[KidoAKHostedDrawable class]]) {
        [(KidoAKHostedDrawable *)drawable kidoMarkPresentedOnCommandBuffer:self];
        return;
    }
    NSValue *origVal = objc_getAssociatedObject([self class], kOrigPresentDurKey);
    PresentAfterDurIMP orig = origVal ? (PresentAfterDurIMP)[origVal pointerValue] : NULL;
    if (orig) orig(self, _cmd, drawable, d);
}

static void kak_hook_cmdbuf_class_locked(Class cls)
{
    if (!cls) return;
    if (!gHookedCmdBufClasses)
        gHookedCmdBufClasses = [[NSMutableSet alloc] init];
    NSString *cname = NSStringFromClass(cls);
    if ([gHookedCmdBufClasses containsObject:cname])
        return;
    [gHookedCmdBufClasses addObject:cname];

    Method m1 = class_getInstanceMethod(cls, @selector(presentDrawable:));
    if (m1) {
        IMP orig = method_setImplementation(m1, (IMP)kak_swizzled_presentDrawable);
        objc_setAssociatedObject(cls, kOrigPresentKey,
                                 [NSValue valueWithPointer:(const void *)orig],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    Method m2 = class_getInstanceMethod(cls, @selector(presentDrawable:atTime:));
    if (m2) {
        IMP orig = method_setImplementation(m2, (IMP)kak_swizzled_presentAtTime);
        objc_setAssociatedObject(cls, kOrigPresentAtKey,
                                 [NSValue valueWithPointer:(const void *)orig],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    Method m3 = class_getInstanceMethod(cls, @selector(presentDrawable:afterMinimumDuration:));
    if (m3) {
        IMP orig = method_setImplementation(m3, (IMP)kak_swizzled_presentAfterDur);
        objc_setAssociatedObject(cls, kOrigPresentDurKey,
                                 [NSValue valueWithPointer:(const void *)orig],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

@implementation KidoAKMetalHost

+ (void)installHooksOnce
{
    pthread_mutex_lock(&gHostLock);
    if (!gHostedMap)
        gHostedMap = [[NSMutableDictionary alloc] init];
    if (!gLayerHookInstalled) {
        Class mlClass = NSClassFromString(@"CAMetalLayer");
        if (mlClass) {
            Method m = class_getInstanceMethod(mlClass, @selector(nextDrawable));
            if (m)
                gOrigNextDrawable = (NextDrawableIMP)method_setImplementation(m, (IMP)kak_swizzled_nextDrawable);
        }
        Class kcb = NSClassFromString(@"KidoMTLCommandBuffer");
        if (kcb)
            kak_hook_cmdbuf_class_locked(kcb);
        gLayerHookInstalled = YES;
    }
    pthread_mutex_unlock(&gHostLock);
}

+ (void)bindLayer:(CAMetalLayer *)layer toView:(NSView *)view window:(NSWindow *)window
{
    if (!layer) return;
    [self installHooksOnce];
    pthread_mutex_lock(&gHostLock);
    NSValue *key = [NSValue valueWithPointer:(__bridge const void *)layer];
    KidoAKHostedSwapchain *sc = gHostedMap[key];
    if (!sc) {
        sc = KAK_AUTORELEASE([[KidoAKHostedSwapchain alloc] init]);
        sc->_layer = layer;
        gHostedMap[key] = sc;
    }
    sc->_view = view;
    sc->_window = window;
    pthread_mutex_unlock(&gHostLock);

    if (view) {
        CGFloat scale = window ? window.backingScaleFactor : 1.0;
        [self updateHostedLayerGeometry:layer view:view scale:scale];
    }
}

+ (void)unbindLayer:(CAMetalLayer *)layer
{
    if (!layer) return;
    pthread_mutex_lock(&gHostLock);
    NSValue *key = [NSValue valueWithPointer:(__bridge const void *)layer];
    [gHostedMap removeObjectForKey:key];
    pthread_mutex_unlock(&gHostLock);
}

+ (BOOL)isLayerHosted:(CAMetalLayer *)layer
{
    if (!layer) return NO;
    pthread_mutex_lock(&gHostLock);
    NSValue *key = [NSValue valueWithPointer:(__bridge const void *)layer];
    BOOL yes = (gHostedMap && gHostedMap[key] != nil);
    pthread_mutex_unlock(&gHostLock);
    return yes;
}

+ (id<MTLTexture>)latestTextureForLayer:(CAMetalLayer *)layer
{
    if (!layer) return nil;
    pthread_mutex_lock(&gHostLock);
    NSValue *key = [NSValue valueWithPointer:(__bridge const void *)layer];
    KidoAKHostedSwapchain *sc = gHostedMap ? gHostedMap[key] : nil;
    id<MTLTexture> tex = sc ? KAK_AUTORELEASE(KAK_RETAIN(sc->_latestPresented)) : nil;
    pthread_mutex_unlock(&gHostLock);
    return tex;
}

+ (void)updateHostedLayerGeometry:(CAMetalLayer *)layer view:(NSView *)view scale:(CGFloat)scale
{
    if (!layer || !view) return;
    if (scale <= 0.0) scale = 1.0;
    layer.contentsScale = scale;
    layer.frame = NSRectToCGRect(view.bounds);
    CGSize target = CGSizeMake(fmax(1.0, floor(view.bounds.size.width * scale + 0.5)),
                               fmax(1.0, floor(view.bounds.size.height * scale + 0.5)));
    if (layer.drawableSize.width < 1.0 || layer.drawableSize.height < 1.0)
        layer.drawableSize = target;
}

@end
