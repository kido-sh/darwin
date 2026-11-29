/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoQuartzCoreInternal.h"
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

enum {
    kInitHandlerCap = 4,
    kMinDrawables   = 2,
    kMaxDrawables   = 3,
    kDefDrawables   = 3,
    kMinScaleMilli  = 500,
};

static const double kSecPerNs      = 1e-9;
static const double kNsPerSec      = 1e9;
static const double kScaleMilliDiv = 1000.0;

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
        _frame.origin.x = 0.0;
        _frame.origin.y = 0.0;
        _frame.size.width = 0.0;
        _frame.size.height = 0.0;
        _bounds = _frame;
        _contentsScale = 1.0;
        _opaque = NO;
        _hidden = NO;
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
    [super dealloc];
}

- (CGRect)frame { return _frame; }
- (void)setFrame:(CGRect)frame
{
    _frame = frame;
    _bounds.size = frame.size;
}

- (CGRect)bounds { return _bounds; }
- (void)setBounds:(CGRect)bounds
{
    _bounds = bounds;
    _frame.size = bounds.size;
}

- (CGFloat)contentsScale { return _contentsScale; }
- (void)setContentsScale:(CGFloat)contentsScale
{
    if (contentsScale > 0.0 && isfinite(contentsScale))
        _contentsScale = contentsScale;
}

- (BOOL)isOpaque { return _opaque; }
- (void)setOpaque:(BOOL)opaque { _opaque = opaque; }

- (BOOL)isHidden { return _hidden; }
- (void)setHidden:(BOOL)hidden { _hidden = hidden; }

- (NSString *)name { return _name; }
- (void)setName:(NSString *)name
{
    if (_name != name) {
        [_name release];
        _name = [name copy];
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
    NSUInteger oldN = [_sublayers count];
    for (NSUInteger i = 0; i < oldN; i++) {
        CALayer *sub = (CALayer *)[_sublayers objectAtIndex:i];
        if (sub->_superlayer == self)
            sub->_superlayer = nil;
    }
    [_sublayers release];
    _sublayers = nil;
    if (sublayers && [sublayers count] > 0) {
        _sublayers = [[NSMutableArray alloc] initWithCapacity:[sublayers count]];
        NSUInteger newN = [sublayers count];
        for (NSUInteger i = 0; i < newN; i++) {
            CALayer *sub = (CALayer *)[sublayers objectAtIndex:i];
            [self addSublayer:sub];
        }
    }
}

- (id)delegate { return _delegate; }
- (void)setDelegate:(id)delegate { _delegate = delegate; }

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

- (void)setNeedsDisplay {}
- (void)displayIfNeeded {}

@end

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
    BOOL tempDev = NO;
    if (!dev) {
        dev = MTLCreateSystemDefaultDevice();
        if (!dev)
            return NO;
        _device = dev; /* transfers +1 ownership */
        tempDev = NO;
    }
    (void)tempDev;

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
        /* Lazily bind surface so callers can query window size before first nextDrawable. */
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
