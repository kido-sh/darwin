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
#include <stdatomic.h>
#include <stdlib.h>

enum {
    kAkHostRingSlots = 3u,
    kAkHostMinDim    = 1u,
};

@class KidoAKHostedSwapchain;

@interface KidoAKHostedDrawable : NSObject <CAMetalDrawable> {
@public
    pthread_mutex_t _lock;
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
    pthread_mutex_t _lock;
    __unsafe_unretained CAMetalLayer *_layer;
    __unsafe_unretained NSView *_view;
    __unsafe_unretained NSWindow *_window;
    id<MTLDevice> _device;
    id<MTLTexture> _ring[kAkHostRingSlots];
    id<MTLTexture> _latestPresented;
    id _syncEvent;
    uint64_t _syncValue;
    id _latestEvent;
    uint64_t _latestEventValue;
    uint32_t _width;
    uint32_t _height;
    MTLPixelFormat _pixelFormat;
    uint32_t _cursor;
    NSUInteger _nextID;
}
- (id<CAMetalDrawable>)acquireDrawable;
- (BOOL)reserveSyncEvent:(id *)outEvent value:(uint64_t *)outValue;
- (void)notePresentedTexture:(id<MTLTexture>)tex event:(id)ev value:(uint64_t)val;
@end

static pthread_mutex_t gHostLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableDictionary *gHostedMap = nil;
static NSMutableSet *gHookedCmdBufClasses = nil;
static BOOL gLayerHookInstalled = NO;

typedef id (*NextDrawableIMP)(id, SEL);
typedef void (*PresentDrawableIMP)(id, SEL, id);
typedef void (*PresentAtTimeIMP)(id, SEL, id, CFTimeInterval);
typedef void (*PresentAfterDurIMP)(id, SEL, id, CFTimeInterval);

static _Atomic(NextDrawableIMP) gOrigNextDrawable = NULL;

static void kak_hook_cmdbuf_class_locked(Class cls);

@implementation KidoAKHostedDrawable

- (instancetype)initWithTexture:(id<MTLTexture>)tex
                          layer:(CAMetalLayer *)layer
                      swapchain:(KidoAKHostedSwapchain *)swapchain
                     drawableID:(NSUInteger)did
{
    self = [super init];
    if (self) {
        pthread_mutex_init(&_lock, NULL);
        _texture = KAK_RETAIN(tex);
        _layer = KAK_RETAIN(layer);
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
    KAK_RELEASE(_layer);
    KAK_RELEASE(_texture);
    pthread_mutex_destroy(&_lock);
    KAK_SUPER_DEALLOC();
}

- (id<MTLTexture>)texture { return _texture; }
- (CAMetalLayer *)layer { return _layer; }
- (CFTimeInterval)presentedTime { return _presentedTime; }
- (NSUInteger)drawableID { return _drawableID; }

- (void)addPresentedHandler:(MTLDrawablePresentedHandler)block
{
    if (!block) return;
    id copied = [block copy];
    pthread_mutex_lock(&_lock);
    [_handlers addObject:copied];
    pthread_mutex_unlock(&_lock);
    KAK_RELEASE(copied);
}

- (void)kidoFireHandlers
{
    pthread_mutex_lock(&_lock);
    _presentedTime = CACurrentMediaTime();
    NSArray *list = [NSArray arrayWithArray:_handlers];
    [_handlers removeAllObjects];
    pthread_mutex_unlock(&_lock);
    for (MTLDrawablePresentedHandler h in list)
        h(self);
}

- (void)present
{
    [_swapchain notePresentedTexture:_texture event:nil value:0ULL];
    [self kidoFireHandlers];
}

- (void)presentAtTime:(CFTimeInterval)t { (void)t; [self present]; }
- (void)presentAfterMinimumDuration:(CFTimeInterval)d { (void)d; [self present]; }

- (void)kidoMarkPresentedOnCommandBuffer:(id<MTLCommandBuffer>)cmdBuf
{
    id ev = nil;
    uint64_t sigVal = 0ULL;
    if (cmdBuf && [cmdBuf respondsToSelector:@selector(encodeSignalEvent:value:)]) {
        if ([_swapchain reserveSyncEvent:&ev value:&sigVal] && ev && sigVal > 0ULL)
            [cmdBuf encodeSignalEvent:ev value:sigVal];
        else
            sigVal = 0ULL;
    }
    [_swapchain notePresentedTexture:_texture event:(sigVal > 0ULL ? ev : nil) value:sigVal];

    pthread_mutex_lock(&_lock);
    BOOL hasHandlers = (_handlers.count > 0u);
    pthread_mutex_unlock(&_lock);

    if (cmdBuf && hasHandlers && [cmdBuf respondsToSelector:@selector(addCompletedHandler:)]) {
        KidoAKHostedDrawable *dRef = KAK_RETAIN(self);
        [cmdBuf addCompletedHandler:^(id<MTLCommandBuffer> cb) {
            (void)cb;
            [dRef kidoFireHandlers];
            KAK_RELEASE(dRef);
        }];
    } else if (hasHandlers) {
        [self kidoFireHandlers];
    }
}

@end

@implementation KidoAKHostedSwapchain

- (instancetype)init
{
    self = [super init];
    if (self) {
        pthread_mutex_init(&_lock, NULL);
    }
    return self;
}

- (void)dealloc
{
    for (uint32_t i = 0u; i < kAkHostRingSlots; i++)
        KAK_RELEASE(_ring[i]);
    KAK_RELEASE(_latestPresented);
    KAK_RELEASE(_latestEvent);
    KAK_RELEASE(_syncEvent);
    KAK_RELEASE(_device);
    pthread_mutex_destroy(&_lock);
    KAK_SUPER_DEALLOC();
}

- (void)ensureRingForDevice:(id<MTLDevice>)dev width:(uint32_t)w height:(uint32_t)h format:(MTLPixelFormat)pf
{
    if (!dev || w == 0u || h == 0u) return;
    MTLPixelFormat usePf = pf ? pf : MTLPixelFormatBGRA8Unorm;

    pthread_mutex_lock(&_lock);
    BOOL match = (_device == dev && _width == w && _height == h &&
                  _pixelFormat == usePf && _ring[0] != nil);
    pthread_mutex_unlock(&_lock);
    if (match)
        return;

    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:usePf
                                                                                  width:(NSUInteger)w
                                                                                 height:(NSUInteger)h
                                                                              mipmapped:NO];
    td.storageMode = MTLStorageModePrivate;
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    id<MTLTexture> newRing[kAkHostRingSlots];
    for (uint32_t i = 0u; i < kAkHostRingSlots; i++)
        newRing[i] = [dev newTextureWithDescriptor:td];

    id newEvent = nil;
    if ([(id)dev respondsToSelector:@selector(newSharedEvent)])
        newEvent = [dev newSharedEvent];
    else if ([(id)dev respondsToSelector:@selector(newEvent)])
        newEvent = [dev newEvent];

    /* Ensure the device's concrete command buffer class has presentDrawable hooked. */
    id<MTLCommandQueue> q = [dev newCommandQueue];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    if (cb) {
        pthread_mutex_lock(&gHostLock);
        kak_hook_cmdbuf_class_locked([cb class]);
        pthread_mutex_unlock(&gHostLock);
    }
    KAK_RELEASE(q);

    id<MTLTexture> oldRing[kAkHostRingSlots];
    id<MTLTexture> oldLatest = nil;
    id oldLatestEv = nil;
    id oldSyncEv = nil;
    id<MTLDevice> oldDev = nil;

    pthread_mutex_lock(&_lock);
    for (uint32_t i = 0u; i < kAkHostRingSlots; i++) {
        oldRing[i] = _ring[i];
        _ring[i] = newRing[i];
    }
    oldLatest = _latestPresented;
    _latestPresented = nil;
    oldLatestEv = _latestEvent;
    _latestEvent = nil;
    _latestEventValue = 0ULL;
    if (_device != dev) {
        oldDev = _device;
        _device = KAK_RETAIN(dev);
        oldSyncEv = _syncEvent;
        _syncEvent = newEvent;
        newEvent = nil;
        _syncValue = 0ULL;
    } else if (!_syncEvent && newEvent) {
        _syncEvent = newEvent;
        newEvent = nil;
        _syncValue = 0ULL;
    }
    _width = w;
    _height = h;
    _pixelFormat = usePf;
    _cursor = 0u;
    pthread_mutex_unlock(&_lock);

    for (uint32_t i = 0u; i < kAkHostRingSlots; i++)
        KAK_RELEASE(oldRing[i]);
    KAK_RELEASE(oldLatest);
    KAK_RELEASE(oldLatestEv);
    KAK_RELEASE(oldSyncEv);
    KAK_RELEASE(oldDev);
    KAK_RELEASE(newEvent);
}

- (id<CAMetalDrawable>)acquireDrawable
{
    pthread_mutex_lock(&_lock);
    CAMetalLayer *ml = _layer ? KAK_RETAIN(_layer) : nil;
    NSView *view = _view ? KAK_RETAIN(_view) : nil;
    NSWindow *win = _window ? KAK_RETAIN(_window) : nil;
    pthread_mutex_unlock(&_lock);

    if (!ml) {
        KAK_RELEASE(view);
        KAK_RELEASE(win);
        return nil;
    }

    id<MTLDevice> dev = ml.device;
    if (!dev) {
        dev = MTLCreateSystemDefaultDevice();
        if (dev) {
            ml.device = dev;
            KAK_RELEASE(dev);
            dev = ml.device;
        }
    }
    if (!dev) {
        KAK_RELEASE(ml);
        KAK_RELEASE(view);
        KAK_RELEASE(win);
        return nil;
    }

    CGSize ds = ml.drawableSize;
    uint32_t w = (ds.width >= 1.0) ? (uint32_t)llround(ds.width) : 0u;
    uint32_t h = (ds.height >= 1.0) ? (uint32_t)llround(ds.height) : 0u;
    if ((w == 0u || h == 0u) && view) {
        CGFloat sc = win ? win.backingScaleFactor : 1.0;
        if (sc <= 0.0) sc = 1.0;
        w = (uint32_t)llround(fmax(1.0, view.bounds.size.width * sc));
        h = (uint32_t)llround(fmax(1.0, view.bounds.size.height * sc));
        ml.drawableSize = CGSizeMake((CGFloat)w, (CGFloat)h);
    }
    if (w < kAkHostMinDim) w = kAkHostMinDim;
    if (h < kAkHostMinDim) h = kAkHostMinDim;

    [self ensureRingForDevice:dev width:w height:h format:ml.pixelFormat];

    pthread_mutex_lock(&_lock);
    id<MTLTexture> tex = _ring[_cursor % kAkHostRingSlots];
    tex = tex ? KAK_RETAIN(tex) : nil;
    _cursor++;
    NSUInteger did = ++_nextID;
    pthread_mutex_unlock(&_lock);

    KidoAKHostedDrawable *d = nil;
    if (tex) {
        d = [[KidoAKHostedDrawable alloc] initWithTexture:tex
                                                    layer:ml
                                                swapchain:self
                                               drawableID:did];
    }
    KAK_RELEASE(tex);
    KAK_RELEASE(ml);
    KAK_RELEASE(view);
    KAK_RELEASE(win);
    return KAK_AUTORELEASE(d);
}

- (BOOL)reserveSyncEvent:(id *)outEvent value:(uint64_t *)outValue
{
    pthread_mutex_lock(&_lock);
    if (!_syncEvent) {
        pthread_mutex_unlock(&_lock);
        return NO;
    }
    id ev = KAK_AUTORELEASE(KAK_RETAIN(_syncEvent));
    uint64_t val = ++_syncValue;
    pthread_mutex_unlock(&_lock);
    if (outEvent) *outEvent = ev;
    if (outValue) *outValue = val;
    return YES;
}

- (void)notePresentedTexture:(id<MTLTexture>)tex event:(id)ev value:(uint64_t)val
{
    if (!tex) return;
    id<MTLTexture> oldTex = nil;
    id oldEv = nil;

    pthread_mutex_lock(&_lock);
    if (_latestPresented != tex) {
        oldTex = _latestPresented;
        _latestPresented = KAK_RETAIN(tex);
    }
    if (_latestEvent != ev) {
        oldEv = _latestEvent;
        _latestEvent = ev ? KAK_RETAIN(ev) : nil;
    }
    _latestEventValue = ev ? val : 0ULL;
    NSWindow *win = _window ? KAK_AUTORELEASE(KAK_RETAIN(_window)) : nil;
    pthread_mutex_unlock(&_lock);

    KAK_RELEASE(oldTex);
    KAK_RELEASE(oldEv);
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
    NextDrawableIMP orig = atomic_load_explicit(&gOrigNextDrawable, memory_order_acquire);
    return orig ? orig(self, _cmd) : nil;
}

static const void *kOrigPresentKey = &kOrigPresentKey;
static const void *kOrigPresentAtKey = &kOrigPresentAtKey;
static const void *kOrigPresentDurKey = &kOrigPresentDurKey;

static IMP kak_lookup_orig_imp(Class cls, const void *assocKey, IMP swizzled)
{
    for (Class c = cls; c != Nil; c = class_getSuperclass(c)) {
        NSValue *val = objc_getAssociatedObject(c, assocKey);
        if (val) {
            IMP imp = (IMP)[val pointerValue];
            if (imp && imp != swizzled)
                return imp;
        }
    }
    return NULL;
}

static void kak_swizzled_presentDrawable(id self, SEL _cmd, id drawable)
{
    if (drawable && [drawable isKindOfClass:[KidoAKHostedDrawable class]]) {
        [(KidoAKHostedDrawable *)drawable kidoMarkPresentedOnCommandBuffer:self];
        return;
    }
    PresentDrawableIMP orig = (PresentDrawableIMP)kak_lookup_orig_imp(
        [self class], kOrigPresentKey, (IMP)kak_swizzled_presentDrawable);
    if (orig) orig(self, _cmd, drawable);
}

static void kak_swizzled_presentAtTime(id self, SEL _cmd, id drawable, CFTimeInterval t)
{
    if (drawable && [drawable isKindOfClass:[KidoAKHostedDrawable class]]) {
        [(KidoAKHostedDrawable *)drawable kidoMarkPresentedOnCommandBuffer:self];
        return;
    }
    PresentAtTimeIMP orig = (PresentAtTimeIMP)kak_lookup_orig_imp(
        [self class], kOrigPresentAtKey, (IMP)kak_swizzled_presentAtTime);
    if (orig) orig(self, _cmd, drawable, t);
}

static void kak_swizzled_presentAfterDur(id self, SEL _cmd, id drawable, CFTimeInterval d)
{
    if (drawable && [drawable isKindOfClass:[KidoAKHostedDrawable class]]) {
        [(KidoAKHostedDrawable *)drawable kidoMarkPresentedOnCommandBuffer:self];
        return;
    }
    PresentAfterDurIMP orig = (PresentAfterDurIMP)kak_lookup_orig_imp(
        [self class], kOrigPresentDurKey, (IMP)kak_swizzled_presentAfterDur);
    if (orig) orig(self, _cmd, drawable, d);
}

static Class kak_find_defining_class(Class cls, SEL sel, Method targetM)
{
    Class cur = cls;
    while (cur != Nil) {
        Class sup = class_getSuperclass(cur);
        Method supM = sup ? class_getInstanceMethod(sup, sel) : NULL;
        if (supM != targetM)
            return cur;
        cur = sup;
    }
    return cls;
}

static void kak_hook_method_locked(Class cls, SEL sel, IMP swizzled, const void *assocKey)
{
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    IMP orig = method_getImplementation(m);
    if (!orig || orig == swizzled)
        return;

    Class defCls = kak_find_defining_class(cls, sel, m);
    /* Publish orig atomically on the defining class BEFORE mutating the Method IMP. */
    objc_setAssociatedObject(defCls, assocKey,
                             [NSValue valueWithPointer:(const void *)orig],
                             OBJC_ASSOCIATION_RETAIN);
    method_setImplementation(m, swizzled);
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

    kak_hook_method_locked(cls, @selector(presentDrawable:),
                           (IMP)kak_swizzled_presentDrawable, kOrigPresentKey);
    kak_hook_method_locked(cls, @selector(presentDrawable:atTime:),
                           (IMP)kak_swizzled_presentAtTime, kOrigPresentAtKey);
    kak_hook_method_locked(cls, @selector(presentDrawable:afterMinimumDuration:),
                           (IMP)kak_swizzled_presentAfterDur, kOrigPresentDurKey);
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
            if (m) {
                IMP orig = method_getImplementation(m);
                if (orig && orig != (IMP)kak_swizzled_nextDrawable) {
                    atomic_store_explicit(&gOrigNextDrawable, (NextDrawableIMP)orig, memory_order_release);
                    method_setImplementation(m, (IMP)kak_swizzled_nextDrawable);
                }
            }
        }
        Class kcb = NSClassFromString(@"KidoMTLCommandBuffer");
        if (kcb)
            kak_hook_cmdbuf_class_locked(kcb);
        gLayerHookInstalled = YES;
    }
    pthread_mutex_unlock(&gHostLock);
}

+ (void)hookCommandBufferClassForTesting:(Class)cls
{
    if (!cls) return;
    pthread_mutex_lock(&gHostLock);
    kak_hook_cmdbuf_class_locked(cls);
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
        gHostedMap[key] = sc;
    }
    sc = KAK_RETAIN(sc);
    pthread_mutex_unlock(&gHostLock);

    pthread_mutex_lock(&sc->_lock);
    sc->_layer = layer;
    sc->_view = view;
    sc->_window = window;
    pthread_mutex_unlock(&sc->_lock);
    KAK_RELEASE(sc);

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
    KidoAKHostedSwapchain *sc = gHostedMap ? KAK_RETAIN(gHostedMap[key]) : nil;
    [gHostedMap removeObjectForKey:key];
    pthread_mutex_unlock(&gHostLock);

    if (sc) {
        pthread_mutex_lock(&sc->_lock);
        sc->_layer = nil;
        sc->_view = nil;
        sc->_window = nil;
        pthread_mutex_unlock(&sc->_lock);
        KAK_RELEASE(sc);
    }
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
                           outWaitEvent:(id *)outEvent
                           outWaitValue:(uint64_t *)outValue
{
    if (outEvent) *outEvent = nil;
    if (outValue) *outValue = 0ULL;
    if (!layer) return nil;

    pthread_mutex_lock(&gHostLock);
    NSValue *key = [NSValue valueWithPointer:(__bridge const void *)layer];
    KidoAKHostedSwapchain *sc = gHostedMap ? KAK_RETAIN(gHostedMap[key]) : nil;
    pthread_mutex_unlock(&gHostLock);
    if (!sc) return nil;

    pthread_mutex_lock(&sc->_lock);
    id<MTLTexture> tex = sc->_latestPresented ? KAK_AUTORELEASE(KAK_RETAIN(sc->_latestPresented)) : nil;
    id ev = sc->_latestEvent ? KAK_AUTORELEASE(KAK_RETAIN(sc->_latestEvent)) : nil;
    uint64_t val = sc->_latestEventValue;
    pthread_mutex_unlock(&sc->_lock);
    KAK_RELEASE(sc);

    if (outEvent) *outEvent = ev;
    if (outValue) *outValue = val;
    return tex;
}

+ (id<MTLTexture>)latestTextureForLayer:(CAMetalLayer *)layer
{
    return [self latestTextureForLayer:layer outWaitEvent:NULL outWaitValue:NULL];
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
