/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "Headers/GameController.h"

#include <pthread.h>
#include <stdatomic.h>
#include <string.h>
#include <time.h>

#if __has_feature(objc_arc)
#define KGC_RETAIN(x) (x)
#define KGC_RELEASE(x) ((void)(x))
#define KGC_AUTORELEASE(x) (x)
#define KGC_SUPER_DEALLOC() do {} while (0)
#define KGC_DISPATCH_RETAIN(q) ((void)(q))
#define KGC_DISPATCH_RELEASE(q) ((void)(q))
#else
#define KGC_RETAIN(x) [(x) retain]
#define KGC_RELEASE(x) [(x) release]
#define KGC_AUTORELEASE(x) [(x) autorelease]
#define KGC_SUPER_DEALLOC() [super dealloc]
#define KGC_DISPATCH_RETAIN(q) do { if (q) dispatch_retain(q); } while (0)
#define KGC_DISPATCH_RELEASE(q) do { if (q) dispatch_release(q); } while (0)
#endif

enum {
    kKgcMaxKeyCode = 512,
};

/* --- Notifications --- */

NSString *const GCKeyboardDidConnectNotification = @"GCKeyboardDidConnectNotification";
NSString *const GCKeyboardDidDisconnectNotification = @"GCKeyboardDidDisconnectNotification";

/* --- Key Codes (USB HID Usage Table Page 0x07) --- */

const GCKeyCode GCKeyCodeKeyA              = 4;
const GCKeyCode GCKeyCodeKeyB              = 5;
const GCKeyCode GCKeyCodeKeyC              = 6;
const GCKeyCode GCKeyCodeKeyD              = 7;
const GCKeyCode GCKeyCodeKeyE              = 8;
const GCKeyCode GCKeyCodeKeyF              = 9;
const GCKeyCode GCKeyCodeKeyG              = 10;
const GCKeyCode GCKeyCodeKeyH              = 11;
const GCKeyCode GCKeyCodeKeyI              = 12;
const GCKeyCode GCKeyCodeKeyJ              = 13;
const GCKeyCode GCKeyCodeKeyK              = 14;
const GCKeyCode GCKeyCodeKeyL              = 15;
const GCKeyCode GCKeyCodeKeyM              = 16;
const GCKeyCode GCKeyCodeKeyN              = 17;
const GCKeyCode GCKeyCodeKeyO              = 18;
const GCKeyCode GCKeyCodeKeyP              = 19;
const GCKeyCode GCKeyCodeKeyQ              = 20;
const GCKeyCode GCKeyCodeKeyR              = 21;
const GCKeyCode GCKeyCodeKeyS              = 22;
const GCKeyCode GCKeyCodeKeyT              = 23;
const GCKeyCode GCKeyCodeKeyU              = 24;
const GCKeyCode GCKeyCodeKeyV              = 25;
const GCKeyCode GCKeyCodeKeyW              = 26;
const GCKeyCode GCKeyCodeKeyX              = 27;
const GCKeyCode GCKeyCodeKeyY              = 28;
const GCKeyCode GCKeyCodeKeyZ              = 29;
const GCKeyCode GCKeyCodeOne               = 30;
const GCKeyCode GCKeyCodeTwo               = 31;
const GCKeyCode GCKeyCodeThree             = 32;
const GCKeyCode GCKeyCodeFour              = 33;
const GCKeyCode GCKeyCodeFive              = 34;
const GCKeyCode GCKeyCodeSix               = 35;
const GCKeyCode GCKeyCodeSeven             = 36;
const GCKeyCode GCKeyCodeEight             = 37;
const GCKeyCode GCKeyCodeNine              = 38;
const GCKeyCode GCKeyCodeZero              = 39;
const GCKeyCode GCKeyCodeReturnOrEnter     = 40;
const GCKeyCode GCKeyCodeEscape            = 41;
const GCKeyCode GCKeyCodeDeleteOrBackspace = 42;
const GCKeyCode GCKeyCodeTab               = 43;
const GCKeyCode GCKeyCodeSpacebar          = 44;
const GCKeyCode GCKeyCodeRightArrow        = 79;
const GCKeyCode GCKeyCodeLeftArrow         = 80;
const GCKeyCode GCKeyCodeDownArrow         = 81;
const GCKeyCode GCKeyCodeUpArrow           = 82;
const GCKeyCode GCKeyCodeLeftControl       = 224;
const GCKeyCode GCKeyCodeLeftShift         = 225;
const GCKeyCode GCKeyCodeLeftAlt           = 226;
const GCKeyCode GCKeyCodeLeftGUI           = 227;
const GCKeyCode GCKeyCodeRightControl      = 228;
const GCKeyCode GCKeyCodeRightShift        = 229;
const GCKeyCode GCKeyCodeRightAlt          = 230;
const GCKeyCode GCKeyCodeRightGUI          = 231;

static double kgc_now_sec(void)
{
    struct timespec ts;
    if (clock_gettime(CLOCK_UPTIME_RAW, &ts) == 0)
        return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
    return 0.0;
}

/* --- GCControllerElement --- */

@implementation GCControllerElement {
    __unsafe_unretained GCControllerElement *_collection;
    BOOL _analog;
    NSString *_localizedName;
    NSString *_sfSymbolsName;
    NSSet *_aliases;
}

@synthesize collection = _collection;
@synthesize analog = _analog;
@synthesize localizedName = _localizedName;
@synthesize sfSymbolsName = _sfSymbolsName;
@synthesize aliases = _aliases;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _aliases = [[NSSet alloc] init];
    }
    return self;
}

- (void)dealloc
{
    KGC_RELEASE(_localizedName);
    KGC_RELEASE(_sfSymbolsName);
    KGC_RELEASE(_aliases);
    KGC_SUPER_DEALLOC();
}

@end

/* --- GCControllerButtonInput --- */

@interface GCControllerButtonInput () {
@public
    pthread_mutex_t _lock;
    float _value;
    BOOL _pressed;
    BOOL _touched;
    GCControllerButtonValueChangedHandler _valueChangedHandler;
    GCControllerButtonValueChangedHandler _pressedChangedHandler;
    GCControllerButtonTouchedChangedHandler _touchedChangedHandler;
}
- (BOOL)kidoUpdatePressed:(BOOL)pressed
           outValHandler:(GCControllerButtonValueChangedHandler *)outValH
         outPressHandler:(GCControllerButtonValueChangedHandler *)outPressH
         outTouchHandler:(GCControllerButtonTouchedChangedHandler *)outTouchH;
- (void)kidoResetState;
@end

@implementation GCControllerButtonInput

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
    KGC_RELEASE(_valueChangedHandler);
    KGC_RELEASE(_pressedChangedHandler);
    KGC_RELEASE(_touchedChangedHandler);
    pthread_mutex_destroy(&_lock);
    KGC_SUPER_DEALLOC();
}

- (float)value
{
    pthread_mutex_lock(&_lock);
    float v = _value;
    pthread_mutex_unlock(&_lock);
    return v;
}

- (BOOL)isPressed
{
    pthread_mutex_lock(&_lock);
    BOOL p = _pressed;
    pthread_mutex_unlock(&_lock);
    return p;
}

- (BOOL)isTouched
{
    pthread_mutex_lock(&_lock);
    BOOL t = _touched;
    pthread_mutex_unlock(&_lock);
    return t;
}

- (GCControllerButtonValueChangedHandler)valueChangedHandler
{
    pthread_mutex_lock(&_lock);
    GCControllerButtonValueChangedHandler h = KGC_AUTORELEASE(KGC_RETAIN(_valueChangedHandler));
    pthread_mutex_unlock(&_lock);
    return h;
}

- (void)setValueChangedHandler:(GCControllerButtonValueChangedHandler)handler
{
    GCControllerButtonValueChangedHandler cp = handler ? [handler copy] : nil;
    pthread_mutex_lock(&_lock);
    GCControllerButtonValueChangedHandler old = _valueChangedHandler;
    _valueChangedHandler = cp;
    pthread_mutex_unlock(&_lock);
    KGC_RELEASE(old);
}

- (GCControllerButtonValueChangedHandler)pressedChangedHandler
{
    pthread_mutex_lock(&_lock);
    GCControllerButtonValueChangedHandler h = KGC_AUTORELEASE(KGC_RETAIN(_pressedChangedHandler));
    pthread_mutex_unlock(&_lock);
    return h;
}

- (void)setPressedChangedHandler:(GCControllerButtonValueChangedHandler)handler
{
    GCControllerButtonValueChangedHandler cp = handler ? [handler copy] : nil;
    pthread_mutex_lock(&_lock);
    GCControllerButtonValueChangedHandler old = _pressedChangedHandler;
    _pressedChangedHandler = cp;
    pthread_mutex_unlock(&_lock);
    KGC_RELEASE(old);
}

- (GCControllerButtonTouchedChangedHandler)touchedChangedHandler
{
    pthread_mutex_lock(&_lock);
    GCControllerButtonTouchedChangedHandler h = KGC_AUTORELEASE(KGC_RETAIN(_touchedChangedHandler));
    pthread_mutex_unlock(&_lock);
    return h;
}

- (void)setTouchedChangedHandler:(GCControllerButtonTouchedChangedHandler)handler
{
    GCControllerButtonTouchedChangedHandler cp = handler ? [handler copy] : nil;
    pthread_mutex_lock(&_lock);
    GCControllerButtonTouchedChangedHandler old = _touchedChangedHandler;
    _touchedChangedHandler = cp;
    pthread_mutex_unlock(&_lock);
    KGC_RELEASE(old);
}

- (BOOL)kidoUpdatePressed:(BOOL)pressed
           outValHandler:(GCControllerButtonValueChangedHandler *)outValH
         outPressHandler:(GCControllerButtonValueChangedHandler *)outPressH
         outTouchHandler:(GCControllerButtonTouchedChangedHandler *)outTouchH
{
    pthread_mutex_lock(&_lock);
    BOOL changed = (_pressed != pressed);
    _pressed = pressed;
    _touched = pressed;
    _value = pressed ? 1.0f : 0.0f;
    if (outValH) *outValH = KGC_RETAIN(_valueChangedHandler);
    if (outPressH) *outPressH = changed ? KGC_RETAIN(_pressedChangedHandler) : nil;
    if (outTouchH) *outTouchH = changed ? KGC_RETAIN(_touchedChangedHandler) : nil;
    pthread_mutex_unlock(&_lock);
    return changed;
}

- (void)kidoResetState
{
    pthread_mutex_lock(&_lock);
    _pressed = NO;
    _touched = NO;
    _value = 0.0f;
    GCControllerButtonValueChangedHandler oldV = _valueChangedHandler;
    GCControllerButtonValueChangedHandler oldP = _pressedChangedHandler;
    GCControllerButtonTouchedChangedHandler oldT = _touchedChangedHandler;
    _valueChangedHandler = nil;
    _pressedChangedHandler = nil;
    _touchedChangedHandler = nil;
    pthread_mutex_unlock(&_lock);
    KGC_RELEASE(oldV);
    KGC_RELEASE(oldP);
    KGC_RELEASE(oldT);
}

@end

static inline uint64_t kgc_double_to_bits(double v)
{
    uint64_t bits = 0u;
    memcpy(&bits, &v, sizeof(bits));
    return bits;
}

static inline double kgc_bits_to_double(uint64_t bits)
{
    double v = 0.0;
    memcpy(&v, &bits, sizeof(v));
    return v;
}

/* --- GCPhysicalInputProfile --- */

@interface GCPhysicalInputProfile () {
@protected
    __unsafe_unretained id<GCDevice> _device;
    _Atomic uint64_t _lastEventTsBits;
}
- (void)kidoSetDevice:(id<GCDevice>)device;
- (void)kidoSetLastEventTimestamp:(NSTimeInterval)ts;
@end

@implementation GCPhysicalInputProfile

- (id<GCDevice>)device { return _device; }

- (NSTimeInterval)lastEventTimestamp
{
    return (NSTimeInterval)kgc_bits_to_double(
        atomic_load_explicit(&_lastEventTsBits, memory_order_relaxed));
}

- (void)kidoSetDevice:(id<GCDevice>)device { _device = device; }

- (void)kidoSetLastEventTimestamp:(NSTimeInterval)ts
{
    atomic_store_explicit(&_lastEventTsBits,
                          kgc_double_to_bits((double)ts),
                          memory_order_relaxed);
}

- (NSDictionary *)elements { return [NSDictionary dictionary]; }
- (NSDictionary *)buttons { return [NSDictionary dictionary]; }

- (GCControllerElement *)objectForKeyedSubscript:(NSString *)key
{
    if (!key) return nil;
    return [self elements][key];
}

@end

@interface GCKeyboard (KidoInternalQueue)
- (dispatch_queue_t)kidoCopyHandlerQueue;
@end

/* --- GCKeyboardInput --- */

@interface GCKeyboardInput () {
    pthread_mutex_t _lock;
    NSMutableDictionary *_buttonsByCode;
    NSMutableSet *_pressedCodes;
    GCKeyboardValueChangedHandler _keyChangedHandler;
}
- (void)kidoFeedKeyCode:(GCKeyCode)code pressed:(BOOL)pressed;
- (void)kidoResetForTesting;
@end

@implementation GCKeyboardInput

- (instancetype)init
{
    self = [super init];
    if (self) {
        pthread_mutex_init(&_lock, NULL);
        _buttonsByCode = [[NSMutableDictionary alloc] init];
        _pressedCodes = [[NSMutableSet alloc] init];
    }
    return self;
}

- (void)dealloc
{
    KGC_RELEASE(_buttonsByCode);
    KGC_RELEASE(_pressedCodes);
    KGC_RELEASE(_keyChangedHandler);
    pthread_mutex_destroy(&_lock);
    KGC_SUPER_DEALLOC();
}

- (id<GCDevice>)device
{
    pthread_mutex_lock(&_lock);
    id<GCDevice> dev = KGC_AUTORELEASE(KGC_RETAIN(_device));
    pthread_mutex_unlock(&_lock);
    return dev;
}

- (void)kidoSetDevice:(id<GCDevice>)device
{
    pthread_mutex_lock(&_lock);
    _device = device;
    pthread_mutex_unlock(&_lock);
}

- (GCKeyboardValueChangedHandler)keyChangedHandler
{
    pthread_mutex_lock(&_lock);
    GCKeyboardValueChangedHandler h = KGC_AUTORELEASE(KGC_RETAIN(_keyChangedHandler));
    pthread_mutex_unlock(&_lock);
    return h;
}

- (void)setKeyChangedHandler:(GCKeyboardValueChangedHandler)handler
{
    GCKeyboardValueChangedHandler cp = handler ? [handler copy] : nil;
    pthread_mutex_lock(&_lock);
    GCKeyboardValueChangedHandler old = _keyChangedHandler;
    _keyChangedHandler = cp;
    pthread_mutex_unlock(&_lock);
    KGC_RELEASE(old);
}

- (BOOL)isAnyKeyPressed
{
    pthread_mutex_lock(&_lock);
    BOOL any = (_pressedCodes.count > 0u);
    pthread_mutex_unlock(&_lock);
    return any;
}

- (GCControllerButtonInput *)kidoButtonLockedForKeyCode:(GCKeyCode)code
{
    if (code <= 0 || code >= kKgcMaxKeyCode)
        return nil;
    NSNumber *k = @((long)code);
    GCControllerButtonInput *btn = _buttonsByCode[k];
    if (!btn) {
        btn = [[GCControllerButtonInput alloc] init];
        _buttonsByCode[k] = btn;
        KGC_RELEASE(btn);
        btn = _buttonsByCode[k];
    }
    return btn;
}

- (GCControllerButtonInput *)buttonForKeyCode:(GCKeyCode)code
{
    if (code <= 0 || code >= kKgcMaxKeyCode)
        return nil;
    pthread_mutex_lock(&_lock);
    GCControllerButtonInput *btn = KGC_RETAIN([self kidoButtonLockedForKeyCode:code]);
    pthread_mutex_unlock(&_lock);
    return KGC_AUTORELEASE(btn);
}

- (NSDictionary *)buttons
{
    pthread_mutex_lock(&_lock);
    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:_buttonsByCode.count];
    for (NSNumber *k in _buttonsByCode)
        out[[k stringValue]] = _buttonsByCode[k];
    pthread_mutex_unlock(&_lock);
    return out;
}

- (NSDictionary *)elements
{
    return [self buttons];
}

- (void)kidoFeedKeyCode:(GCKeyCode)code pressed:(BOOL)pressed
{
    if (code <= 0 || code >= kKgcMaxKeyCode)
        return;

    GCControllerButtonValueChangedHandler valH = nil;
    GCControllerButtonValueChangedHandler pressH = nil;
    GCControllerButtonTouchedChangedHandler touchH = nil;

    pthread_mutex_lock(&_lock);
    GCControllerButtonInput *btn = KGC_RETAIN([self kidoButtonLockedForKeyCode:code]);
    if (btn) {
        NSNumber *k = @((long)code);
        if (pressed)
            [_pressedCodes addObject:k];
        else
            [_pressedCodes removeObject:k];
        [self kidoSetLastEventTimestamp:kgc_now_sec()];
        [btn kidoUpdatePressed:pressed
                 outValHandler:&valH
               outPressHandler:&pressH
               outTouchHandler:&touchH];
    }
    GCKeyboardValueChangedHandler kbHandler = KGC_RETAIN(_keyChangedHandler);
    id<GCDevice> dev = KGC_RETAIN(_device);
    pthread_mutex_unlock(&_lock);

    if (!btn) {
        KGC_RELEASE(kbHandler);
        KGC_RELEASE(dev);
        return;
    }

    dispatch_queue_t q = NULL;
    if (dev) {
        if ([(id)dev respondsToSelector:@selector(kidoCopyHandlerQueue)]) {
            q = [(GCKeyboard *)dev kidoCopyHandlerQueue];
        } else {
            q = dev.handlerQueue;
            KGC_DISPATCH_RETAIN(q);
        }
        KGC_RELEASE(dev);
    }

    float val = pressed ? 1.0f : 0.0f;
    BOOL invokeSync = (!q || (q == dispatch_get_main_queue() && pthread_main_np() != 0));
    if (invokeSync) {
        if (kbHandler) kbHandler(self, btn, code, pressed);
        if (valH) valH(btn, val, pressed);
        if (pressH) pressH(btn, val, pressed);
        if (touchH) touchH(btn, val, pressed, pressed);
    } else {
        dispatch_async(q, ^{
            if (kbHandler) kbHandler(self, btn, code, pressed);
            if (valH) valH(btn, val, pressed);
            if (pressH) pressH(btn, val, pressed);
            if (touchH) touchH(btn, val, pressed, pressed);
        });
    }

    KGC_RELEASE(kbHandler);
    KGC_RELEASE(valH);
    KGC_RELEASE(pressH);
    KGC_RELEASE(touchH);
    KGC_RELEASE(btn);
    KGC_DISPATCH_RELEASE(q);
}

- (void)kidoResetForTesting
{
    pthread_mutex_lock(&_lock);
    NSArray *btns = KGC_RETAIN([_buttonsByCode allValues]);
    [_pressedCodes removeAllObjects];
    GCKeyboardValueChangedHandler oldH = _keyChangedHandler;
    _keyChangedHandler = nil;
    pthread_mutex_unlock(&_lock);
    for (GCControllerButtonInput *b in btns)
        [b kidoResetState];
    KGC_RELEASE(btns);
    KGC_RELEASE(oldH);
}

@end

/* --- GCKeyboard --- */

static pthread_mutex_t gKgcSingletonLock = PTHREAD_MUTEX_INITIALIZER;
static GCKeyboard *gKgcCoalescedKeyboard = nil;

@implementation GCKeyboard {
    pthread_mutex_t _lock;
    dispatch_queue_t _handlerQueue;
    GCKeyboardInput *_keyboardInput;
    NSString *_vendorName;
    NSString *_productCategory;
}

@synthesize keyboardInput = _keyboardInput;
@synthesize vendorName = _vendorName;
@synthesize productCategory = _productCategory;

- (instancetype)init
{
    self = [super init];
    if (self) {
        pthread_mutex_init(&_lock, NULL);
        _handlerQueue = dispatch_get_main_queue();
        KGC_DISPATCH_RETAIN(_handlerQueue);
        _keyboardInput = [[GCKeyboardInput alloc] init];
        [_keyboardInput kidoSetDevice:self];
        _vendorName = [@"Kido Virtual Keyboard" copy];
        _productCategory = [@"Keyboard" copy];
    }
    return self;
}

- (void)dealloc
{
    [_keyboardInput kidoSetDevice:nil];
    KGC_RELEASE(_keyboardInput);
    KGC_RELEASE(_vendorName);
    KGC_RELEASE(_productCategory);
    KGC_DISPATCH_RELEASE(_handlerQueue);
    pthread_mutex_destroy(&_lock);
    KGC_SUPER_DEALLOC();
}

- (GCPhysicalInputProfile *)physicalInputProfile
{
    return _keyboardInput;
}

- (dispatch_queue_t)kidoCopyHandlerQueue
{
    pthread_mutex_lock(&_lock);
    dispatch_queue_t q = _handlerQueue;
    KGC_DISPATCH_RETAIN(q);
    pthread_mutex_unlock(&_lock);
    return q;
}

- (dispatch_queue_t)handlerQueue
{
    pthread_mutex_lock(&_lock);
    dispatch_queue_t q = _handlerQueue;
    pthread_mutex_unlock(&_lock);
    return q;
}

- (void)setHandlerQueue:(dispatch_queue_t)handlerQueue
{
    dispatch_queue_t nq = handlerQueue ?: dispatch_get_main_queue();
    KGC_DISPATCH_RETAIN(nq);
    pthread_mutex_lock(&_lock);
    dispatch_queue_t old = _handlerQueue;
    _handlerQueue = nq;
    pthread_mutex_unlock(&_lock);
    KGC_DISPATCH_RELEASE(old);
}

+ (GCKeyboard *)coalescedKeyboard
{
    pthread_mutex_lock(&gKgcSingletonLock);
    if (!gKgcCoalescedKeyboard)
        gKgcCoalescedKeyboard = [[GCKeyboard alloc] init];
    GCKeyboard *kb = gKgcCoalescedKeyboard;
    pthread_mutex_unlock(&gKgcSingletonLock);
    return kb;
}

@end

/* --- Kido Internal Thread-Safe HID Feed SPI --- */

void KidoGCKeyboardFeedKeyState(GCKeyCode keyCode, BOOL pressed)
{
    @autoreleasepool {
        GCKeyboard *kb = [GCKeyboard coalescedKeyboard];
        if (kb && kb.keyboardInput)
            [kb.keyboardInput kidoFeedKeyCode:keyCode pressed:pressed];
    }
}

void KidoGCKeyboardResetForTesting(void)
{
    pthread_mutex_lock(&gKgcSingletonLock);
    GCKeyboard *kb = gKgcCoalescedKeyboard;
    pthread_mutex_unlock(&gKgcSingletonLock);
    if (kb) {
        kb.handlerQueue = dispatch_get_main_queue();
        [kb.keyboardInput kidoResetForTesting];
    }
}
