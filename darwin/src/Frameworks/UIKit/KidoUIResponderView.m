/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Catalyst UIKit responder chain, input events, gesture
 * recognizers, pointer/focus, UIView (+layerClass / CALayer host),
 * basic views/controls, and UIViewController lifecycle.
 */
#import "KidoUIKitInternal.h"

#include <objc/message.h>

/* --- Events, Touches, Keys, Presses --- */

@implementation UITouch {
    __unsafe_unretained UIWindow *_window;
    __unsafe_unretained UIView *_view;
    CGPoint _locationInWindow;
    CGPoint _prevLocationInWindow;
    UITouchPhase _phase;
    NSUInteger _tapCount;
    NSTimeInterval _timestamp;
}

@synthesize window = _window;
@synthesize view = _view;
@synthesize phase = _phase;
@synthesize tapCount = _tapCount;
@synthesize timestamp = _timestamp;

- (instancetype)initWithKidoWindow:(UIWindow *)window
                              view:(UIView *)view
                          location:(CGPoint)loc
                      prevLocation:(CGPoint)prevLoc
                             phase:(UITouchPhase)phase
                          tapCount:(NSUInteger)tapCount
                         timestamp:(NSTimeInterval)ts
{
    self = [super init];
    if (self) {
        _window = window;
        _view = view;
        _locationInWindow = loc;
        _prevLocationInWindow = prevLoc;
        _phase = phase;
        _tapCount = tapCount;
        _timestamp = ts;
    }
    return self;
}

- (CGPoint)locationInView:(UIView *)view
{
    if (!view || !_window)
        return _locationInWindow;
    return [_window convertPoint:_locationInWindow toView:view];
}

- (CGPoint)previousLocationInView:(UIView *)view
{
    if (!view || !_window)
        return _prevLocationInWindow;
    return [_window convertPoint:_prevLocationInWindow toView:view];
}

- (NSInteger)type { return 3; /* UITouchTypeIndirectPointer */ }
- (CGFloat)majorRadius { return 1.0; }
- (CGFloat)majorRadiusTolerance { return 0.0; }
- (CGFloat)force { return 0.0; }
- (CGFloat)maximumPossibleForce { return 0.0; }
- (CGFloat)altitudeAngle { return (CGFloat)M_PI_2; }
- (CGFloat)azimuthAngleInView:(UIView *)view { (void)view; return 0.0; }
- (CGVector)azimuthUnitVectorInView:(UIView *)view { (void)view; CGVector v = { 1.0, 0.0 }; return v; }
- (CGPoint)preciseLocationInView:(UIView *)view { return [self locationInView:view]; }
- (CGPoint)precisePreviousLocationInView:(UIView *)view { return [self previousLocationInView:view]; }
- (NSArray *)gestureRecognizers { return @[]; }

@end

@implementation UIKey {
    NSString *_characters;
    NSString *_charactersIgnoringModifiers;
    UIKeyModifierFlags _modifierFlags;
    NSInteger _keyCode;
}

@synthesize characters = _characters;
@synthesize charactersIgnoringModifiers = _charactersIgnoringModifiers;
@synthesize modifierFlags = _modifierFlags;
@synthesize keyCode = _keyCode;

- (instancetype)initWithKidoCharacters:(NSString *)chars
                       ignoringModChars:(NSString *)ignChars
                          modifierFlags:(UIKeyModifierFlags)mods
                                keyCode:(NSInteger)keyCode
{
    self = [super init];
    if (self) {
        _characters = KUI_COPY(chars ?: @"");
        _charactersIgnoringModifiers = KUI_COPY(ignChars ?: (chars ?: @""));
        _modifierFlags = mods;
        _keyCode = keyCode;
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_characters);
    KUI_RELEASE(_charactersIgnoringModifiers);
    KUI_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    return [[[self class] allocWithZone:zone] initWithKidoCharacters:_characters
                                                    ignoringModChars:_charactersIgnoringModifiers
                                                       modifierFlags:_modifierFlags
                                                             keyCode:_keyCode];
}

@end

@implementation UIPress {
    __unsafe_unretained UIWindow *_window;
    __unsafe_unretained UIResponder *_responder;
    UIKey *_key;
    UIPressPhase _phase;
    NSInteger _type;
    NSTimeInterval _timestamp;
    CGFloat _force;
    BOOL _kidoReachedWindow;
}

@synthesize window = _window;
@synthesize responder = _responder;
@synthesize key = _key;
@synthesize phase = _phase;
@synthesize type = _type;
@synthesize timestamp = _timestamp;
@synthesize force = _force;

- (BOOL)kidoReachedWindow { return _kidoReachedWindow; }
- (void)setKidoReachedWindow:(BOOL)reached { _kidoReachedWindow = reached; }

- (instancetype)initWithKidoWindow:(UIWindow *)window
                         responder:(UIResponder *)resp
                               key:(UIKey *)key
                             phase:(UIPressPhase)phase
                         timestamp:(NSTimeInterval)ts
{
    self = [super init];
    if (self) {
        _window = window;
        _responder = resp;
        _key = KUI_RETAIN(key);
        _phase = phase;
        _timestamp = ts;
        _force = (phase == UIPressPhaseBegan || phase == UIPressPhaseChanged) ? 1.0 : 0.0;
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_key);
    KUI_SUPER_DEALLOC();
}

@end

@implementation UIEvent {
    UIEventType _type;
    NSTimeInterval _timestamp;
    UIKeyModifierFlags _modifierFlags;
    UIEventButtonMask _buttonMask;
    NSSet *_allTouches;
}

@synthesize type = _type;
@synthesize timestamp = _timestamp;
@synthesize modifierFlags = _modifierFlags;
@synthesize buttonMask = _buttonMask;
@synthesize allTouches = _allTouches;

- (instancetype)initWithKidoType:(UIEventType)type
                       timestamp:(NSTimeInterval)ts
                   modifierFlags:(UIKeyModifierFlags)mods
                      buttonMask:(UIEventButtonMask)btnMask
                         touches:(NSSet *)touches
{
    self = [super init];
    if (self) {
        _type = type;
        _timestamp = ts;
        _modifierFlags = mods;
        _buttonMask = btnMask;
        _allTouches = KUI_COPY(touches);
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_allTouches);
    KUI_SUPER_DEALLOC();
}

- (NSSet *)touchesForWindow:(UIWindow *)window
{
    if (!_allTouches || !window) return nil;
    NSMutableSet *out = [NSMutableSet set];
    for (UITouch *t in _allTouches) {
        if (t.window == window) [out addObject:t];
    }
    return out;
}

- (NSSet *)touchesForView:(UIView *)view
{
    if (!_allTouches || !view) return nil;
    NSMutableSet *out = [NSMutableSet set];
    for (UITouch *t in _allTouches) {
        if (t.view == view) [out addObject:t];
    }
    return out;
}

@end

/* --- Gesture Recognizers --- */

@interface KidoUIGestureTargetPair : NSObject
@property (nonatomic, assign) id target;
@property (nonatomic) SEL action;
@end

@implementation KidoUIGestureTargetPair
@synthesize target = _target;
@synthesize action = _action;
@end

@implementation UIGestureRecognizer {
    NSMutableArray *_targets;
    UIGestureRecognizerState _state;
    __unsafe_unretained id _delegate;
    BOOL _enabled;
    __unsafe_unretained UIView *_view;
    BOOL _cancelsTouchesInView;
    BOOL _delaysTouchesBegan;
    BOOL _delaysTouchesEnded;
    UIKeyModifierFlags _modifierFlags;
    UIEventButtonMask _buttonMask;
    NSArray *_allowedTouchTypes;
    CGPoint _locationInView;
}

@synthesize state = _state;
@synthesize delegate = _delegate;
@synthesize enabled = _enabled;
@synthesize view = _view;
@synthesize cancelsTouchesInView = _cancelsTouchesInView;
@synthesize delaysTouchesBegan = _delaysTouchesBegan;
@synthesize delaysTouchesEnded = _delaysTouchesEnded;
@synthesize modifierFlags = _modifierFlags;
@synthesize buttonMask = _buttonMask;
@synthesize allowedTouchTypes = _allowedTouchTypes;

- (instancetype)init
{
    return [self initWithTarget:nil action:NULL];
}

- (instancetype)initWithTarget:(id)target action:(SEL)action
{
    self = [super init];
    if (self) {
        _targets = [[NSMutableArray alloc] init];
        _enabled = YES;
        _cancelsTouchesInView = YES;
        _state = UIGestureRecognizerStatePossible;
        if (target && action)
            [self addTarget:target action:action];
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_targets);
    KUI_RELEASE(_allowedTouchTypes);
    KUI_SUPER_DEALLOC();
}

- (void)kidoSetView:(UIView *)view { _view = view; }
- (void)kidoSetLocation:(CGPoint)pt { _locationInView = pt; }

- (void)addTarget:(id)target action:(SEL)action
{
    if (!target || !action) return;
    KidoUIGestureTargetPair *p = KUI_AUTORELEASE([[KidoUIGestureTargetPair alloc] init]);
    p.target = target;
    p.action = action;
    [_targets addObject:p];
}

- (void)removeTarget:(id)target action:(SEL)action
{
    for (NSInteger i = (NSInteger)_targets.count - 1; i >= 0; i--) {
        KidoUIGestureTargetPair *p = _targets[(NSUInteger)i];
        BOOL matchT = (target == nil || p.target == target);
        BOOL matchA = (action == NULL || p.action == action);
        if (matchT && matchA)
            [_targets removeObjectAtIndex:(NSUInteger)i];
    }
}

- (void)kidoInvokeTargets
{
    if (!_enabled) return;
    NSArray *snap = KUI_COPY(_targets);
    for (KidoUIGestureTargetPair *p in snap) {
        if (p.target && p.action && [p.target respondsToSelector:p.action]) {
            ((void (*)(id, SEL, id))objc_msgSend)(p.target, p.action, self);
        }
    }
    KUI_RELEASE(snap);
}

- (CGPoint)locationInView:(UIView *)view
{
    if (!view || !_view || view == _view)
        return _locationInView;
    return [_view convertPoint:_locationInView toView:view];
}

- (void)reset { _state = UIGestureRecognizerStatePossible; }

- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event
{
    UITouch *t = [touches anyObject];
    if (t) _locationInView = [t locationInView:_view];
    if (event) {
        _modifierFlags = event.modifierFlags;
        _buttonMask = event.buttonMask;
    }
}

- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event
{
    UITouch *t = [touches anyObject];
    if (t) _locationInView = [t locationInView:_view];
    (void)event;
}

- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event
{
    UITouch *t = [touches anyObject];
    if (t) _locationInView = [t locationInView:_view];
    (void)event;
}

- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event
{
    (void)touches;
    (void)event;
    _state = UIGestureRecognizerStateCancelled;
}

@end

@implementation UITapGestureRecognizer {
    NSUInteger _numberOfTapsRequired;
    NSUInteger _numberOfTouchesRequired;
    UIEventButtonMask _buttonMaskRequired;
}

@synthesize numberOfTapsRequired = _numberOfTapsRequired;
@synthesize numberOfTouchesRequired = _numberOfTouchesRequired;
@synthesize buttonMaskRequired = _buttonMaskRequired;

- (instancetype)initWithTarget:(id)target action:(SEL)action
{
    self = [super initWithTarget:target action:action];
    if (self) {
        _numberOfTapsRequired = 1u;
        _numberOfTouchesRequired = 1u;
        _buttonMaskRequired = UIEventButtonMaskPrimary;
    }
    return self;
}

- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event
{
    [super touchesEnded:touches withEvent:event];
    UITouch *t = [touches anyObject];
    if (!t || t.tapCount >= _numberOfTapsRequired) {
        self.state = UIGestureRecognizerStateEnded;
        [self kidoInvokeTargets];
    }
}

@end

@implementation UILongPressGestureRecognizer {
    NSUInteger _numberOfTapsRequired;
    NSUInteger _numberOfTouchesRequired;
    NSTimeInterval _minimumPressDuration;
    CGFloat _allowableMovement;
}

@synthesize numberOfTapsRequired = _numberOfTapsRequired;
@synthesize numberOfTouchesRequired = _numberOfTouchesRequired;
@synthesize minimumPressDuration = _minimumPressDuration;
@synthesize allowableMovement = _allowableMovement;

- (instancetype)initWithTarget:(id)target action:(SEL)action
{
    self = [super initWithTarget:target action:action];
    if (self) {
        _numberOfTouchesRequired = 1u;
        _minimumPressDuration = 0.5;
        _allowableMovement = 10.0;
    }
    return self;
}

@end

@implementation UIPanGestureRecognizer {
    NSUInteger _minimumNumberOfTouches;
    NSUInteger _maximumNumberOfTouches;
    NSUInteger _allowedScrollTypesMask;
    CGPoint _startPoint;
    CGPoint _translation;
    CGPoint _velocity;
}

@synthesize minimumNumberOfTouches = _minimumNumberOfTouches;
@synthesize maximumNumberOfTouches = _maximumNumberOfTouches;
@synthesize allowedScrollTypesMask = _allowedScrollTypesMask;

- (instancetype)initWithTarget:(id)target action:(SEL)action
{
    self = [super initWithTarget:target action:action];
    if (self) {
        _minimumNumberOfTouches = 1u;
        _maximumNumberOfTouches = NSUIntegerMax;
    }
    return self;
}

- (CGPoint)translationInView:(UIView *)view
{
    (void)view;
    return _translation;
}

- (void)setTranslation:(CGPoint)translation inView:(UIView *)view
{
    (void)view;
    if (!isfinite((double)translation.x) || !isfinite((double)translation.y))
        return;
    CGPoint cur = [self locationInView:self.view];
    _startPoint = CGPointMake(cur.x - translation.x, cur.y - translation.y);
    _translation = translation;
}

- (CGPoint)velocityInView:(UIView *)view
{
    (void)view;
    return _velocity;
}

- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event
{
    [super touchesBegan:touches withEvent:event];
    _startPoint = [self locationInView:self.view];
    _translation = KUI_POINT_ZERO;
}

- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event
{
    [super touchesMoved:touches withEvent:event];
    CGPoint cur = [self locationInView:self.view];
    _translation = CGPointMake(cur.x - _startPoint.x, cur.y - _startPoint.y);
    self.state = (self.state == UIGestureRecognizerStatePossible)
                     ? UIGestureRecognizerStateBegan
                     : UIGestureRecognizerStateChanged;
    [self kidoInvokeTargets];
}

- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event
{
    [super touchesEnded:touches withEvent:event];
    if (self.state == UIGestureRecognizerStateBegan || self.state == UIGestureRecognizerStateChanged) {
        self.state = UIGestureRecognizerStateEnded;
        [self kidoInvokeTargets];
    }
}

@end

@implementation UIPinchGestureRecognizer {
    CGFloat _scale;
    CGFloat _velocity;
}

@synthesize scale = _scale;
@synthesize velocity = _velocity;

- (instancetype)initWithTarget:(id)target action:(SEL)action
{
    self = [super initWithTarget:target action:action];
    if (self) {
        _scale = 1.0;
        _velocity = 0.0;
    }
    return self;
}

@end

@implementation UIHoverGestureRecognizer
@end

/* --- Focus & Pointer --- */

static pthread_mutex_t gKuiFocusLock = PTHREAD_MUTEX_INITIALIZER;
static UIFocusSystem *gKuiFocusSys = nil;

@implementation UIFocusSystem {
    __unsafe_unretained id _focusedItem;
}

- (id)focusedItem
{
    pthread_mutex_lock(&gKuiFocusLock);
    id item = _focusedItem;
    pthread_mutex_unlock(&gKuiFocusLock);
    return item;
}

+ (UIFocusSystem *)focusSystemForEnvironment:(id<UIFocusEnvironment>)environment
{
    (void)environment;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIFocusSystem *sys = [[UIFocusSystem alloc] init];
        pthread_mutex_lock(&gKuiFocusLock);
        gKuiFocusSys = sys;
        pthread_mutex_unlock(&gKuiFocusLock);
    });
    return gKuiFocusSys;
}

+ (void)kidoClearFocusedItemIfMatches:(id)item
{
    if (!item) return;
    pthread_mutex_lock(&gKuiFocusLock);
    if (gKuiFocusSys && gKuiFocusSys->_focusedItem == item)
        gKuiFocusSys->_focusedItem = nil;
    pthread_mutex_unlock(&gKuiFocusLock);
}

- (void)requestFocusUpdateToEnvironment:(id<UIFocusEnvironment>)environment
{
    pthread_mutex_lock(&gKuiFocusLock);
    _focusedItem = environment;
    pthread_mutex_unlock(&gKuiFocusLock);
}

- (void)updateFocusIfNeeded {}

@end

@implementation UIPointerRegion {
    CGRect _rect;
    id _identifier;
}

@synthesize rect = _rect;
@synthesize identifier = _identifier;

+ (instancetype)regionWithRect:(CGRect)rect identifier:(id)identifier
{
    UIPointerRegion *r = KUI_AUTORELEASE([[self alloc] init]);
    if (r) {
        r->_rect = rect;
        r->_identifier = KUI_RETAIN(identifier);
    }
    return r;
}

- (void)dealloc
{
    KUI_RELEASE(_identifier);
    KUI_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    UIPointerRegion *c = [[[self class] allocWithZone:zone] init];
    if (c) {
        c->_rect = _rect;
        c->_identifier = KUI_RETAIN(_identifier);
    }
    return c;
}

@end

@implementation UIPointerShape {
    UIBezierPath *_path;
    CGRect _rect;
    CGFloat _cornerRadius;
    CGFloat _beamLength;
    UIAxis _beamAxis;
}

@synthesize kidoBeamLength = _beamLength;
@synthesize kidoBeamAxis = _beamAxis;
@synthesize kidoRect = _rect;
@synthesize kidoCornerRadius = _cornerRadius;

- (void)dealloc
{
    KUI_RELEASE(_path);
    KUI_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    UIPointerShape *c = [[[self class] allocWithZone:zone] init];
    if (c) {
        c->_path = KUI_COPY(_path);
        c->_rect = _rect;
        c->_cornerRadius = _cornerRadius;
        c->_beamLength = _beamLength;
        c->_beamAxis = _beamAxis;
    }
    return c;
}

+ (instancetype)shapeWithPath:(UIBezierPath *)path
{
    UIPointerShape *s = KUI_AUTORELEASE([[self alloc] init]);
    if (s) s->_path = KUI_COPY(path);
    return s;
}

+ (instancetype)shapeWithRoundedRect:(CGRect)rect
{
    return [self shapeWithRoundedRect:rect cornerRadius:8.0];
}

+ (instancetype)shapeWithRoundedRect:(CGRect)rect cornerRadius:(CGFloat)cornerRadius
{
    UIPointerShape *s = KUI_AUTORELEASE([[self alloc] init]);
    if (s) {
        s->_rect = rect;
        s->_cornerRadius = cornerRadius;
    }
    return s;
}

+ (instancetype)beamWithPreferredLength:(CGFloat)length axis:(UIAxis)axis
{
    UIPointerShape *s = KUI_AUTORELEASE([[self alloc] init]);
    if (s) {
        s->_beamLength = length;
        s->_beamAxis = axis;
    }
    return s;
}

@end

@implementation UIPointerStyle {
    UIPointerShape *_shape;
    UIAxis _constrainedAxes;
    BOOL _hidden;
}

@synthesize kidoShape = _shape;
@synthesize kidoConstrainedAxes = _constrainedAxes;
@synthesize kidoHidden = _hidden;

- (void)dealloc
{
    KUI_RELEASE(_shape);
    KUI_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    UIPointerStyle *c = [[[self class] allocWithZone:zone] init];
    if (c) {
        c->_shape = KUI_COPY(_shape);
        c->_constrainedAxes = _constrainedAxes;
        c->_hidden = _hidden;
    }
    return c;
}

+ (instancetype)hiddenPointerStyle
{
    UIPointerStyle *s = KUI_AUTORELEASE([[self alloc] init]);
    if (s) s->_hidden = YES;
    return s;
}

+ (instancetype)systemPointerStyle
{
    return KUI_AUTORELEASE([[self alloc] init]);
}

+ (instancetype)styleWithShape:(UIPointerShape *)shape constrainedAxes:(UIAxis)axes
{
    return KUI_AUTORELEASE([[self alloc] initWithKidoShape:shape constrainedAxes:axes]);
}

- (instancetype)initWithKidoShape:(UIPointerShape *)shape constrainedAxes:(UIAxis)axes
{
    self = [super init];
    if (self) {
        _shape = KUI_COPY(shape);
        _constrainedAxes = axes;
    }
    return self;
}

@end

@implementation UIPointerInteraction {
    __unsafe_unretained id _delegate;
    __unsafe_unretained UIView *_view;
    BOOL _enabled;
}

@synthesize delegate = _delegate;
@synthesize view = _view;
@synthesize enabled = _enabled;

- (instancetype)initWithDelegate:(id)delegate
{
    self = [super init];
    if (self) {
        _delegate = delegate;
        _enabled = YES;
    }
    return self;
}

- (void)willMoveToView:(UIView *)view { (void)view; }
- (void)didMoveToView:(UIView *)view { _view = view; }
- (void)invalidate {}

@end

/* --- Input Assistant, Layout Guides, AutoLayout Anchors, Popover Presentation --- */

enum {
    kKuiAttrNone     = 0,
    kKuiAttrLeft     = 1,
    kKuiAttrRight    = 2,
    kKuiAttrTop      = 3,
    kKuiAttrBottom   = 4,
    kKuiAttrLeading  = 5,
    kKuiAttrTrailing = 6,
    kKuiAttrWidth    = 7,
    kKuiAttrHeight   = 8,
    kKuiAttrCenterX  = 9,
    kKuiAttrCenterY  = 10,
};

#ifndef __PUREDARWIN__
static pthread_mutex_t gHostConstraintLock = PTHREAD_MUTEX_INITIALIZER;
static void **gHostLiveConstraints = NULL;
static size_t gHostLiveCount = 0u;
static size_t gHostLiveCap = 0u;

@interface KidoHostLayoutConstraint : NSObject {
    __unsafe_unretained id _firstItem;
    __unsafe_unretained id _secondItem;
    NSInteger _firstAttribute;
    NSInteger _secondAttribute;
    NSInteger _relation;
    CGFloat _multiplier;
    CGFloat _constant;
    float _priority;
    BOOL _active;
    __unsafe_unretained id _owner;
}
@property (nonatomic, readonly, assign) id firstItem;
@property (nonatomic, readonly, assign) id secondItem;
@property (nonatomic, readonly) NSInteger firstAttribute;
@property (nonatomic, readonly) NSInteger secondAttribute;
@property (nonatomic, readonly) NSInteger relation;
@property (nonatomic, readonly) CGFloat multiplier;
@property (nonatomic) CGFloat constant;
@property (nonatomic) float priority;
@property (nonatomic, getter=isActive) BOOL active;
- (void)_setOwner:(id)owner;
+ (void)kidoDetachLayoutItem:(id)item;
@end

static void kui_host_register_constraint(KidoHostLayoutConstraint *c)
{
    if (!c) return;
    pthread_mutex_lock(&gHostConstraintLock);
    if (gHostLiveCount == gHostLiveCap) {
        size_t ncap = gHostLiveCap ? (gHostLiveCap * 2u) : 32u;
        void **narr = (void **)realloc(gHostLiveConstraints, ncap * sizeof(void *));
        if (narr) {
            gHostLiveConstraints = narr;
            gHostLiveCap = ncap;
        }
    }
    if (gHostLiveCount < gHostLiveCap)
        gHostLiveConstraints[gHostLiveCount++] = (__bridge void *)c;
    pthread_mutex_unlock(&gHostConstraintLock);
}

static void kui_host_unregister_constraint(KidoHostLayoutConstraint *c)
{
    if (!c) return;
    void *ptr = (__bridge void *)c;
    pthread_mutex_lock(&gHostConstraintLock);
    for (size_t i = 0u; i < gHostLiveCount; i++) {
        if (gHostLiveConstraints[i] == ptr) {
            gHostLiveConstraints[i] = gHostLiveConstraints[--gHostLiveCount];
            break;
        }
    }
    pthread_mutex_unlock(&gHostConstraintLock);
}

@implementation KidoHostLayoutConstraint
@synthesize firstItem = _firstItem, secondItem = _secondItem;
@synthesize firstAttribute = _firstAttribute, secondAttribute = _secondAttribute;
@synthesize relation = _relation, multiplier = _multiplier, priority = _priority;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _multiplier = 1.0;
        _priority = 1000.0f;
        kui_host_register_constraint(self);
    }
    return self;
}

- (void)dealloc
{
    kui_host_unregister_constraint(self);
    KUI_SUPER_DEALLOC();
}

+ (void)kidoDetachLayoutItem:(id)item
{
    if (!item) return;
    pthread_mutex_lock(&gHostConstraintLock);
    for (size_t i = 0u; i < gHostLiveCount; i++) {
        KidoHostLayoutConstraint *c = (__bridge KidoHostLayoutConstraint *)gHostLiveConstraints[i];
        BOOL matched = NO;
        if (c->_firstItem == item) {
            c->_firstItem = nil;
            matched = YES;
        }
        if (c->_secondItem == item) {
            c->_secondItem = nil;
            matched = YES;
        }
        if (c->_owner == item) {
            c->_owner = nil;
        }
        if (matched)
            c->_active = NO;
    }
    pthread_mutex_unlock(&gHostConstraintLock);
}

+ (instancetype)constraintWithItem:(id)item1 attribute:(NSInteger)a1 relatedBy:(NSInteger)rel
                            toItem:(id)item2 attribute:(NSInteger)a2 multiplier:(CGFloat)m constant:(CGFloat)c
{
    KidoHostLayoutConstraint *lc = KUI_AUTORELEASE([[self alloc] init]);
    if (lc) {
        lc->_firstItem = item1;
        lc->_firstAttribute = a1;
        lc->_relation = rel;
        lc->_secondItem = item2;
        lc->_secondAttribute = a2;
        lc->_multiplier = m;
        lc->_constant = c;
        lc->_priority = 1000.0f;
    }
    return lc;
}

- (CGFloat)constant { return _constant; }
- (void)setConstant:(CGFloat)constant
{
    if (_constant == constant) return;
    _constant = constant;
    if (_owner && [_owner respondsToSelector:@selector(_pdLayoutConstraints)])
        ((void (*)(id, SEL))objc_msgSend)(_owner, @selector(_pdLayoutConstraints));
    else if (_owner && [_owner respondsToSelector:@selector(setNeedsLayout)])
        ((void (*)(id, SEL))objc_msgSend)(_owner, @selector(setNeedsLayout));
}
- (BOOL)isActive { return _active; }
- (void)setActive:(BOOL)active
{
    if (_active == active) return;
    _active = active;
    if (active) {
        if (_firstItem && [_firstItem respondsToSelector:@selector(kidoLayoutConstraintDidActivate:)])
            [_firstItem kidoLayoutConstraintDidActivate:self];
        else if (_secondItem && [_secondItem respondsToSelector:@selector(kidoLayoutConstraintDidActivate:)])
            [_secondItem kidoLayoutConstraintDidActivate:self];
    } else {
        id tgt = _owner ?: _firstItem ?: _secondItem;
        if (tgt && [tgt respondsToSelector:@selector(kidoLayoutConstraintDidDeactivate:)])
            [tgt kidoLayoutConstraintDidDeactivate:self];
    }
}
- (void)_setOwner:(id)owner { _owner = owner; }
@end

@interface KidoHostLayoutAnchor : NSObject {
@protected
    __unsafe_unretained id _item;
    NSInteger _attr;
}
- (instancetype)initWithKidoItem:(id)item attribute:(NSInteger)attr;
@property (nonatomic, readonly, assign) id kidoItem;
@property (nonatomic, readonly) NSInteger kidoAttribute;
- (id)constraintEqualToAnchor:(KidoHostLayoutAnchor *)anchor;
- (id)constraintEqualToAnchor:(KidoHostLayoutAnchor *)anchor constant:(CGFloat)c;
- (id)constraintGreaterThanOrEqualToAnchor:(KidoHostLayoutAnchor *)anchor;
- (id)constraintGreaterThanOrEqualToAnchor:(KidoHostLayoutAnchor *)anchor constant:(CGFloat)c;
- (id)constraintLessThanOrEqualToAnchor:(KidoHostLayoutAnchor *)anchor;
- (id)constraintLessThanOrEqualToAnchor:(KidoHostLayoutAnchor *)anchor constant:(CGFloat)c;
@end

@implementation KidoHostLayoutAnchor
@synthesize kidoItem = _item, kidoAttribute = _attr;
- (instancetype)initWithKidoItem:(id)item attribute:(NSInteger)attr
{
    self = [super init];
    if (self) { _item = item; _attr = attr; }
    return self;
}
- (id)constraintEqualToAnchor:(KidoHostLayoutAnchor *)a { return [self constraintEqualToAnchor:a constant:0.0]; }
- (id)constraintEqualToAnchor:(KidoHostLayoutAnchor *)a constant:(CGFloat)c
{
    return [KidoHostLayoutConstraint constraintWithItem:_item attribute:_attr relatedBy:0
                                                 toItem:a ? a->_item : nil attribute:a ? a->_attr : 0
                                             multiplier:1.0 constant:c];
}
- (id)constraintGreaterThanOrEqualToAnchor:(KidoHostLayoutAnchor *)a { return [self constraintGreaterThanOrEqualToAnchor:a constant:0.0]; }
- (id)constraintGreaterThanOrEqualToAnchor:(KidoHostLayoutAnchor *)a constant:(CGFloat)c
{
    return [KidoHostLayoutConstraint constraintWithItem:_item attribute:_attr relatedBy:1
                                                 toItem:a ? a->_item : nil attribute:a ? a->_attr : 0
                                             multiplier:1.0 constant:c];
}
- (id)constraintLessThanOrEqualToAnchor:(KidoHostLayoutAnchor *)a { return [self constraintLessThanOrEqualToAnchor:a constant:0.0]; }
- (id)constraintLessThanOrEqualToAnchor:(KidoHostLayoutAnchor *)a constant:(CGFloat)c
{
    return [KidoHostLayoutConstraint constraintWithItem:_item attribute:_attr relatedBy:-1
                                                 toItem:a ? a->_item : nil attribute:a ? a->_attr : 0
                                             multiplier:1.0 constant:c];
}
@end

@interface KidoHostLayoutDimension : KidoHostLayoutAnchor
- (id)constraintEqualToConstant:(CGFloat)c;
- (id)constraintGreaterThanOrEqualToConstant:(CGFloat)c;
- (id)constraintLessThanOrEqualToConstant:(CGFloat)c;
- (id)constraintEqualToAnchor:(KidoHostLayoutDimension *)anchor multiplier:(CGFloat)m;
- (id)constraintEqualToAnchor:(KidoHostLayoutDimension *)anchor multiplier:(CGFloat)m constant:(CGFloat)c;
@end

@implementation KidoHostLayoutDimension
- (id)constraintEqualToConstant:(CGFloat)c
{
    return [KidoHostLayoutConstraint constraintWithItem:_item attribute:_attr relatedBy:0
                                                 toItem:nil attribute:0 multiplier:1.0 constant:c];
}
- (id)constraintGreaterThanOrEqualToConstant:(CGFloat)c
{
    return [KidoHostLayoutConstraint constraintWithItem:_item attribute:_attr relatedBy:1
                                                 toItem:nil attribute:0 multiplier:1.0 constant:c];
}
- (id)constraintLessThanOrEqualToConstant:(CGFloat)c
{
    return [KidoHostLayoutConstraint constraintWithItem:_item attribute:_attr relatedBy:-1
                                                 toItem:nil attribute:0 multiplier:1.0 constant:c];
}
- (id)constraintEqualToAnchor:(KidoHostLayoutDimension *)a multiplier:(CGFloat)m
{
    return [self constraintEqualToAnchor:a multiplier:m constant:0.0];
}
- (id)constraintEqualToAnchor:(KidoHostLayoutDimension *)a multiplier:(CGFloat)m constant:(CGFloat)c
{
    return [KidoHostLayoutConstraint constraintWithItem:_item attribute:_attr relatedBy:0
                                                 toItem:a ? a->_item : nil attribute:a ? a->_attr : 0
                                             multiplier:m constant:c];
}
@end
#endif

#ifdef __PUREDARWIN__
#import <Foundation/NSLayoutConstraint.h>
@interface NSLayoutConstraint (KidoLayoutDetach)
+ (void)kidoDetachLayoutItem:(id)item;
@end
@interface NSLayoutAnchor : NSObject
- (instancetype)initWithKidoItem:(id)item attribute:(NSLayoutAttribute)attribute;
@end
@interface NSLayoutXAxisAnchor : NSLayoutAnchor
@end
@interface NSLayoutYAxisAnchor : NSLayoutAnchor
@end
@interface NSLayoutDimension : NSLayoutAnchor
@end
#endif

static id kui_make_anchor(id item, NSInteger attr, BOOL isDim, BOOL isY)
{
#ifdef __PUREDARWIN__
    Class cls = isDim ? [NSLayoutDimension class]
                      : (isY ? [NSLayoutYAxisAnchor class] : [NSLayoutXAxisAnchor class]);
    return KUI_AUTORELEASE([[cls alloc] initWithKidoItem:item attribute:(NSLayoutAttribute)attr]);
#else
    (void)isY;
    Class cls = isDim ? [KidoHostLayoutDimension class] : [KidoHostLayoutAnchor class];
    return KUI_AUTORELEASE([[cls alloc] initWithKidoItem:item attribute:attr]);
#endif
}

@implementation UITextInputAssistantItem {
    NSArray *_leadingBarButtonGroups;
    NSArray *_trailingBarButtonGroups;
}
@synthesize leadingBarButtonGroups = _leadingBarButtonGroups;
@synthesize trailingBarButtonGroups = _trailingBarButtonGroups;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _leadingBarButtonGroups = [[NSArray alloc] init];
        _trailingBarButtonGroups = [[NSArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_leadingBarButtonGroups);
    KUI_RELEASE(_trailingBarButtonGroups);
    KUI_SUPER_DEALLOC();
}
@end

@implementation UILayoutGuide {
    __unsafe_unretained UIView *_owningView;
    NSString *_identifier;
    NSInteger _kidoKind; /* 0=generic, 1=safeArea, 2=keyboard */
}
@synthesize owningView = _owningView;
@synthesize identifier = _identifier;

- (instancetype)initWithKidoOwningView:(UIView *)view kind:(NSInteger)kind
{
    self = [super init];
    if (self) {
        _owningView = view;
        _kidoKind = kind;
        _identifier = [[NSString alloc] init];
    }
    return self;
}

- (void)dealloc
{
#ifdef __PUREDARWIN__
    [NSLayoutConstraint kidoDetachLayoutItem:self];
#else
    [KidoHostLayoutConstraint kidoDetachLayoutItem:self];
#endif
    KUI_RELEASE(_identifier);
    KUI_SUPER_DEALLOC();
}

- (CGRect)layoutFrame
{
    UIView *v = _owningView;
    if (!v) return KUI_RECT_ZERO;
    CGRect b = v.bounds;
    if (_kidoKind == 1) {
        UIEdgeInsets ins = v.safeAreaInsets;
        CGFloat w = (CGFloat)kui_clamp_d((double)b.size.width - (double)ins.left - (double)ins.right, 0.0, 1e9, 0.0);
        CGFloat h = (CGFloat)kui_clamp_d((double)b.size.height - (double)ins.top - (double)ins.bottom, 0.0, 1e9, 0.0);
        return CGRectMake(b.origin.x + ins.left, b.origin.y + ins.top, w, h);
    }
    if (_kidoKind == 2) {
        /* Desktop / hardware-keyboard layout guide rests at the bottom edge with 0 height. */
        return CGRectMake(b.origin.x, b.origin.y + b.size.height, b.size.width, 0.0);
    }
    return b;
}

- (void)kidoLayoutConstraintDidActivate:(id)constraint
{
    if (_owningView)
        [_owningView kidoLayoutConstraintDidActivate:constraint];
}

- (void)kidoLayoutConstraintDidDeactivate:(id)constraint
{
    if (_owningView)
        [_owningView kidoLayoutConstraintDidDeactivate:constraint];
}

- (id)leadingAnchor  { return kui_make_anchor(self, kKuiAttrLeading, NO, NO); }
- (id)trailingAnchor { return kui_make_anchor(self, kKuiAttrTrailing, NO, NO); }
- (id)leftAnchor     { return kui_make_anchor(self, kKuiAttrLeft, NO, NO); }
- (id)rightAnchor    { return kui_make_anchor(self, kKuiAttrRight, NO, NO); }
- (id)topAnchor      { return kui_make_anchor(self, kKuiAttrTop, NO, YES); }
- (id)bottomAnchor   { return kui_make_anchor(self, kKuiAttrBottom, NO, YES); }
- (id)widthAnchor    { return kui_make_anchor(self, kKuiAttrWidth, YES, NO); }
- (id)heightAnchor   { return kui_make_anchor(self, kKuiAttrHeight, YES, YES); }
- (id)centerXAnchor  { return kui_make_anchor(self, kKuiAttrCenterX, NO, NO); }
- (id)centerYAnchor  { return kui_make_anchor(self, kKuiAttrCenterY, NO, YES); }

@end

@implementation UIKeyboardLayoutGuide {
    BOOL _followsUndockedKeyboard;
}
@synthesize followsUndockedKeyboard = _followsUndockedKeyboard;
@end

@implementation UIPopoverPresentationController {
    __unsafe_unretained UIView *_sourceView;
    CGRect _sourceRect;
    NSUInteger _permittedArrowDirections;
}
@synthesize sourceView = _sourceView;
@synthesize sourceRect = _sourceRect;
@synthesize permittedArrowDirections = _permittedArrowDirections;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _permittedArrowDirections = 0xFu;
    }
    return self;
}
@end

/* --- UIResponder --- */

@implementation UIResponder {
    BOOL _isFirstResponder;
    UITextInputAssistantItem *_inputAssistantItem;
}

- (void)dealloc
{
    if (_isFirstResponder) {
        _isFirstResponder = NO;
        [[UIApplication sharedApplication] kidoClearResponderIfMatches:self];
    }
    [UIFocusSystem kidoClearFocusedItemIfMatches:self];
    KUI_RELEASE(_inputAssistantItem);
    KUI_SUPER_DEALLOC();
}

- (UIView *)inputAccessoryView { return nil; }
- (UITextInputAssistantItem *)inputAssistantItem
{
    if (!_inputAssistantItem)
        _inputAssistantItem = [[UITextInputAssistantItem alloc] init];
    return _inputAssistantItem;
}
- (void)reloadInputViews {}

- (UIResponder *)nextResponder { return nil; }
- (BOOL)canBecomeFirstResponder { return NO; }
- (BOOL)canResignFirstResponder { return YES; }
- (BOOL)isFirstResponder { return _isFirstResponder; }
- (NSArray *)keyCommands { return nil; }
- (NSUndoManager *)undoManager { return [self.nextResponder undoManager]; }

- (UIWindow *)kuiOwningWindow
{
    if ([self isKindOfClass:[UIWindow class]])
        return (UIWindow *)self;
    if ([self isKindOfClass:[UIView class]])
        return ((UIView *)self).window;
    UIResponder *r = self.nextResponder;
    uint32_t depth = 0u;
    while (r && depth < kUiMaxTreeDepth) {
        if ([r isKindOfClass:[UIWindow class]])
            return (UIWindow *)r;
        if ([r isKindOfClass:[UIView class]] && ((UIView *)r).window)
            return ((UIView *)r).window;
        r = r.nextResponder;
        depth++;
    }
    return [UIApplication sharedApplication].keyWindow;
}

- (BOOL)becomeFirstResponder
{
    if (_isFirstResponder)
        return YES;
    if (![self canBecomeFirstResponder])
        return NO;
    UIWindow *win = [self kuiOwningWindow];
    UIResponder *prev = win ? win.kidoFirstResponder : nil;
    if (prev && prev != self) {
        if (![prev resignFirstResponder])
            return NO;
    }
    _isFirstResponder = YES;
    if (win)
        [win kidoSetFirstResponder:self];
    return YES;
}

- (BOOL)resignFirstResponder
{
    if (!_isFirstResponder)
        return YES;
    if (![self canResignFirstResponder])
        return NO;
    _isFirstResponder = NO;
    UIWindow *win = [self kuiOwningWindow];
    if (win && win.kidoFirstResponder == self)
        [win kidoSetFirstResponder:nil];
    return YES;
}

- (BOOL)canPerformAction:(SEL)action withSender:(id)sender
{
    (void)sender;
    return action != NULL && [self respondsToSelector:action];
}

- (id)targetForAction:(SEL)action withSender:(id)sender
{
    if (!action) return nil;
    UIResponder *cur = self;
    uint32_t depth = 0u;
    while (cur && depth < kUiMaxTreeDepth) {
        if ([cur canPerformAction:action withSender:sender])
            return cur;
        cur = cur.nextResponder;
        depth++;
    }
    return nil;
}

- (void)buildMenuWithBuilder:(id<UIMenuBuilder>)builder
{
    UIResponder *cur = self.nextResponder;
    uint32_t depth = 0u;
    while (cur && depth < kUiMaxTreeDepth) {
        IMP mine = [UIResponder instanceMethodForSelector:@selector(buildMenuWithBuilder:)];
        IMP his = [cur methodForSelector:@selector(buildMenuWithBuilder:)];
        if (his && his != mine) {
            [cur buildMenuWithBuilder:builder];
            return;
        }
        cur = cur.nextResponder;
        depth++;
    }
}

- (void)validateCommand:(UICommand *)command
{
    (void)command;
}

- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event { [self.nextResponder touchesBegan:touches withEvent:event]; }
- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event { [self.nextResponder touchesMoved:touches withEvent:event]; }
- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event { [self.nextResponder touchesEnded:touches withEvent:event]; }
- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event { [self.nextResponder touchesCancelled:touches withEvent:event]; }
- (void)pressesBegan:(NSSet *)presses withEvent:(UIEvent *)event { [self.nextResponder pressesBegan:presses withEvent:event]; }
- (void)pressesChanged:(NSSet *)presses withEvent:(UIEvent *)event { [self.nextResponder pressesChanged:presses withEvent:event]; }
- (void)pressesEnded:(NSSet *)presses withEvent:(UIEvent *)event { [self.nextResponder pressesEnded:presses withEvent:event]; }
- (void)pressesCancelled:(NSSet *)presses withEvent:(UIEvent *)event { [self.nextResponder pressesCancelled:presses withEvent:event]; }

@end

/* --- UIView (Full CALayer / +layerClass Host) --- */

@implementation UIView {
    CALayer *_layer;
    CGAffineTransform _transform;
    UIColor *_backgroundColor;
    UIColor *_tintColor;
    UIViewAutoresizing _autoresizingMask;
    BOOL _translatesAutoresizingMaskIntoConstraints;
    UIViewContentMode _contentMode;
    BOOL _userInteractionEnabled;
    NSInteger _tag;
    UIEdgeInsets _layoutMargins;
    BOOL _insetsLayoutMarginsFromSafeArea;
    BOOL _preservesSuperviewLayoutMargins;
    UIEdgeInsets _safeAreaInsets;
    UILayoutGuide *_safeAreaLayoutGuide;
    UIKeyboardLayoutGuide *_keyboardLayoutGuide;
    UIUserInterfaceStyle _overrideUserInterfaceStyle;
    id _focusEffect;
    float _huggingPriorityH;
    float _huggingPriorityV;
    float _compressionPriorityH;
    float _compressionPriorityV;
    NSMutableArray *_constraints;
    UITraitCollection *_traitCollection;
    __unsafe_unretained UIView *_superview;
    NSMutableArray *_subviews;
    __unsafe_unretained UIWindow *_window;
    __unsafe_unretained UIViewController *_viewController;
    NSMutableArray *_gestureRecognizers;
    NSMutableArray *_interactions;
    NSString *_accessibilityLabel;
    NSString *_accessibilityIdentifier;
    NSString *_accessibilityValue;
    UIAccessibilityTraits _accessibilityTraits;
    BOOL _isAccessibilityElement;
    BOOL _needsLayout;
    BOOL _solvedInLayoutPass;
}

@synthesize layer = _layer;
@synthesize transform = _transform;
@synthesize autoresizingMask = _autoresizingMask;
@synthesize translatesAutoresizingMaskIntoConstraints = _translatesAutoresizingMaskIntoConstraints;
@synthesize contentMode = _contentMode;
@synthesize userInteractionEnabled = _userInteractionEnabled;
@synthesize tag = _tag;
@synthesize layoutMargins = _layoutMargins;
@synthesize insetsLayoutMarginsFromSafeArea = _insetsLayoutMarginsFromSafeArea;
@synthesize preservesSuperviewLayoutMargins = _preservesSuperviewLayoutMargins;
@synthesize safeAreaInsets = _safeAreaInsets;
@synthesize overrideUserInterfaceStyle = _overrideUserInterfaceStyle;
@synthesize focusEffect = _focusEffect;
@synthesize superview = _superview;
@synthesize window = _window;
@synthesize accessibilityLabel = _accessibilityLabel;
@synthesize accessibilityIdentifier = _accessibilityIdentifier;
@synthesize accessibilityValue = _accessibilityValue;
@synthesize accessibilityTraits = _accessibilityTraits;
@synthesize isAccessibilityElement = _isAccessibilityElement;

+ (Class)layerClass
{
    return [CALayer class];
}

- (instancetype)init
{
    return [self initWithFrame:KUI_RECT_ZERO];
}

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super init];
    if (self) {
        Class layerCls = [[self class] layerClass];
        if (!layerCls || ![layerCls isSubclassOfClass:[CALayer class]])
            layerCls = [CALayer class];
        _layer = KUI_RETAIN([layerCls layer]);
        _layer.frame = frame;
        _layer.contentsScale = [UIScreen mainScreen].scale;
        _layer.delegate = self;

        _transform = KUI_XFORM_IDENT;
        _translatesAutoresizingMaskIntoConstraints = YES;
        _userInteractionEnabled = YES;
        _layoutMargins = UIEdgeInsetsMake(8.0, 8.0, 8.0, 8.0);
        _insetsLayoutMarginsFromSafeArea = YES;
        _safeAreaInsets = UIEdgeInsetsZero;
        _huggingPriorityH = 250.0f;
        _huggingPriorityV = 250.0f;
        _compressionPriorityH = 750.0f;
        _compressionPriorityV = 750.0f;
        _constraints = [[NSMutableArray alloc] init];
        _traitCollection = KUI_COPY([UITraitCollection currentTraitCollection]);
        _subviews = [[NSMutableArray alloc] init];
        _gestureRecognizers = [[NSMutableArray alloc] init];
        _interactions = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
    for (id c in _constraints) {
        if ([c respondsToSelector:@selector(_setOwner:)])
            ((void (*)(id, SEL, id))objc_msgSend)(c, @selector(_setOwner:), nil);
    }
#ifdef __PUREDARWIN__
    [NSLayoutConstraint kidoDetachLayoutItem:self];
    if (_safeAreaLayoutGuide)
        [NSLayoutConstraint kidoDetachLayoutItem:_safeAreaLayoutGuide];
    if (_keyboardLayoutGuide)
        [NSLayoutConstraint kidoDetachLayoutItem:_keyboardLayoutGuide];
#else
    [KidoHostLayoutConstraint kidoDetachLayoutItem:self];
    if (_safeAreaLayoutGuide)
        [KidoHostLayoutConstraint kidoDetachLayoutItem:_safeAreaLayoutGuide];
    if (_keyboardLayoutGuide)
        [KidoHostLayoutConstraint kidoDetachLayoutItem:_keyboardLayoutGuide];
#endif
    if (_safeAreaLayoutGuide)
        _safeAreaLayoutGuide.owningView = nil;
    if (_keyboardLayoutGuide)
        _keyboardLayoutGuide.owningView = nil;
    if (_window)
        [_window kidoViewWillDetach:self];
    NSArray *subSnap = KUI_COPY(_subviews);
    for (UIView *sv in subSnap) {
        sv->_superview = nil;
        [sv kidoSetWindow:nil];
    }
    KUI_RELEASE(subSnap);
    NSArray *grSnap = KUI_COPY(_gestureRecognizers);
    for (UIGestureRecognizer *gr in grSnap)
        [gr kidoSetView:nil];
    KUI_RELEASE(grSnap);
    NSArray *interSnap = KUI_COPY(_interactions);
    for (id<UIInteraction> inter in interSnap) {
        [inter willMoveToView:nil];
        [inter didMoveToView:nil];
    }
    KUI_RELEASE(interSnap);
    _layer.delegate = nil;
    [_layer removeFromSuperlayer];
    KUI_RELEASE(_layer);
    KUI_RELEASE(_backgroundColor);
    KUI_RELEASE(_tintColor);
    KUI_RELEASE(_safeAreaLayoutGuide);
    KUI_RELEASE(_keyboardLayoutGuide);
    KUI_RELEASE(_focusEffect);
    KUI_RELEASE(_constraints);
    KUI_RELEASE(_traitCollection);
    KUI_RELEASE(_subviews);
    KUI_RELEASE(_gestureRecognizers);
    KUI_RELEASE(_interactions);
    KUI_RELEASE(_accessibilityLabel);
    KUI_RELEASE(_accessibilityIdentifier);
    KUI_RELEASE(_accessibilityValue);
    KUI_SUPER_DEALLOC();
}

- (UILayoutGuide *)safeAreaLayoutGuide
{
    if (!_safeAreaLayoutGuide)
        _safeAreaLayoutGuide = [[UILayoutGuide alloc] initWithKidoOwningView:self kind:1];
    return _safeAreaLayoutGuide;
}

- (UIKeyboardLayoutGuide *)keyboardLayoutGuide
{
    if (!_keyboardLayoutGuide)
        _keyboardLayoutGuide = [[UIKeyboardLayoutGuide alloc] initWithKidoOwningView:self kind:2];
    return _keyboardLayoutGuide;
}

- (NSInteger)effectiveUserInterfaceLayoutDirection { return 0; }
- (id)coordinateSpace { return self; }

- (id)leadingAnchor  { return kui_make_anchor(self, kKuiAttrLeading, NO, NO); }
- (id)trailingAnchor { return kui_make_anchor(self, kKuiAttrTrailing, NO, NO); }
- (id)leftAnchor     { return kui_make_anchor(self, kKuiAttrLeft, NO, NO); }
- (id)rightAnchor    { return kui_make_anchor(self, kKuiAttrRight, NO, NO); }
- (id)topAnchor      { return kui_make_anchor(self, kKuiAttrTop, NO, YES); }
- (id)bottomAnchor   { return kui_make_anchor(self, kKuiAttrBottom, NO, YES); }
- (id)widthAnchor    { return kui_make_anchor(self, kKuiAttrWidth, YES, NO); }
- (id)heightAnchor   { return kui_make_anchor(self, kKuiAttrHeight, YES, YES); }
- (id)centerXAnchor  { return kui_make_anchor(self, kKuiAttrCenterX, NO, NO); }
- (id)centerYAnchor  { return kui_make_anchor(self, kKuiAttrCenterY, NO, YES); }

- (NSArray *)constraints
{
    NSArray *snap = KUI_COPY(_constraints);
    return KUI_AUTORELEASE(snap);
}

- (void)addConstraint:(id)constraint
{
    if (!constraint) return;
    if ([_constraints indexOfObjectIdenticalTo:constraint] == NSNotFound) {
        [_constraints addObject:constraint];
        if ([constraint respondsToSelector:@selector(_setOwner:)])
            ((void (*)(id, SEL, id))objc_msgSend)(constraint, @selector(_setOwner:), self);
        [self setNeedsLayout];
    }
}

- (void)removeConstraint:(id)constraint
{
    if (!constraint) return;
    if ([_constraints indexOfObjectIdenticalTo:constraint] != NSNotFound) {
        if ([constraint respondsToSelector:@selector(_setOwner:)])
            ((void (*)(id, SEL, id))objc_msgSend)(constraint, @selector(_setOwner:), nil);
        [_constraints removeObjectIdenticalTo:constraint];
        [self setNeedsLayout];
    }
}

- (void)setContentHuggingPriority:(float)priority forAxis:(NSInteger)axis
{
    if (axis == 0) _huggingPriorityH = priority;
    else _huggingPriorityV = priority;
}

- (float)contentHuggingPriorityForAxis:(NSInteger)axis
{
    return (axis == 0) ? _huggingPriorityH : _huggingPriorityV;
}

- (void)setContentCompressionResistancePriority:(float)priority forAxis:(NSInteger)axis
{
    if (axis == 0) _compressionPriorityH = priority;
    else _compressionPriorityV = priority;
}

- (float)contentCompressionResistancePriorityForAxis:(NSInteger)axis
{
    return (axis == 0) ? _compressionPriorityH : _compressionPriorityV;
}

static UIView *kui_view_for_layout_item(id item)
{
    if ([item isKindOfClass:[UIView class]])
        return (UIView *)item;
    if ([item isKindOfClass:[UILayoutGuide class]])
        return ((UILayoutGuide *)item).owningView;
    return nil;
}

- (UIView *)kuiCommonAncestorWithView:(UIView *)other
{
    if (!other || other == self) return self;
    UIView *a = self;
    uint32_t da = 0u;
    while (a && da < kUiMaxTreeDepth) {
        UIView *b = other;
        uint32_t db = 0u;
        while (b && db < kUiMaxTreeDepth) {
            if (a == b) return a;
            b = b->_superview;
            db++;
        }
        a = a->_superview;
        da++;
    }
    return _superview ?: self;
}

- (void)kidoLayoutConstraintDidActivate:(id)constraint
{
    if (!constraint) return;
    id item1 = [constraint respondsToSelector:@selector(firstItem)]
                   ? ((id (*)(id, SEL))objc_msgSend)(constraint, @selector(firstItem))
                   : nil;
    id item2 = [constraint respondsToSelector:@selector(secondItem)]
                   ? ((id (*)(id, SEL))objc_msgSend)(constraint, @selector(secondItem))
                   : nil;
    UIView *v1 = kui_view_for_layout_item(item1);
    UIView *v2 = kui_view_for_layout_item(item2);
    UIView *host = nil;
    if (v1 && v2)
        host = [v1 kuiCommonAncestorWithView:v2];
    else
        host = v1 ?: v2 ?: self;
    [host addConstraint:constraint];
}

- (void)kidoLayoutConstraintDidDeactivate:(id)constraint
{
    if (!constraint) return;
    KUI_HOLD_LOCAL(holdConstraint, constraint);
    UIView *cur = self;
    uint32_t d = 0u;
    while (cur && d < kUiMaxTreeDepth) {
        [cur removeConstraint:constraint];
        cur = cur->_superview;
        d++;
    }
    id item1 = [constraint respondsToSelector:@selector(firstItem)]
                   ? ((id (*)(id, SEL))objc_msgSend)(constraint, @selector(firstItem))
                   : nil;
    id item2 = [constraint respondsToSelector:@selector(secondItem)]
                   ? ((id (*)(id, SEL))objc_msgSend)(constraint, @selector(secondItem))
                   : nil;
    UIView *v1 = kui_view_for_layout_item(item1);
    UIView *v2 = kui_view_for_layout_item(item2);
    UIView *anc = (v1 && v2) ? [v1 kuiCommonAncestorWithView:v2] : (v1 ?: v2);
    if (anc)
        [anc removeConstraint:constraint];
    KUI_DROP_LOCAL(holdConstraint);
}

- (void)_pdLayoutConstraints
{
    [self setNeedsLayout];
    [self kidoSolveLayoutConstraints];
}

typedef struct kui_solved_box {
    BOOL hasL, hasR, hasT, hasB, hasCX, hasCY, hasW, hasH;
    CGFloat l, r, t, b, cx, cy, w, h;
} kui_solved_box_t;

static CGRect kui_rect_for_ref_item(UIView *container, id refItem)
{
    if (!refItem) return KUI_RECT_ZERO;
    if (refItem == container)
        return container.bounds;
    if ([refItem isKindOfClass:[UILayoutGuide class]]) {
        UILayoutGuide *g = (UILayoutGuide *)refItem;
        CGRect lf = g.layoutFrame;
        UIView *owner = g.owningView;
        if (!owner || owner == container)
            return lf;
        return [owner convertRect:lf toView:container];
    }
    if ([refItem isKindOfClass:[UIView class]]) {
        UIView *rv = (UIView *)refItem;
        if (rv->_superview == container)
            return rv.frame;
        return [rv convertRect:rv.bounds toView:container];
    }
    return KUI_RECT_ZERO;
}

static CGFloat kui_attr_value_from_rect(CGRect r, NSInteger attr)
{
    switch (attr) {
    case kKuiAttrLeft:
    case kKuiAttrLeading:  return r.origin.x;
    case kKuiAttrRight:
    case kKuiAttrTrailing: return r.origin.x + r.size.width;
    case kKuiAttrTop:      return r.origin.y;
    case kKuiAttrBottom:   return r.origin.y + r.size.height;
    case kKuiAttrWidth:    return r.size.width;
    case kKuiAttrHeight:   return r.size.height;
    case kKuiAttrCenterX:  return r.origin.x + r.size.width * 0.5;
    case kKuiAttrCenterY:  return r.origin.y + r.size.height * 0.5;
    default:               return 0.0;
    }
}

static void kui_apply_constraint_to_box(kui_solved_box_t *box, NSInteger attr, CGFloat val)
{
    if (!isfinite((double)val)) return;
    switch (attr) {
    case kKuiAttrLeft:
    case kKuiAttrLeading:  box->hasL = YES;  box->l = val; break;
    case kKuiAttrRight:
    case kKuiAttrTrailing: box->hasR = YES;  box->r = val; break;
    case kKuiAttrTop:      box->hasT = YES;  box->t = val; break;
    case kKuiAttrBottom:   box->hasB = YES;  box->b = val; break;
    case kKuiAttrWidth:    box->hasW = YES;  box->w = val; break;
    case kKuiAttrHeight:   box->hasH = YES;  box->h = val; break;
    case kKuiAttrCenterX:  box->hasCX = YES; box->cx = val; break;
    case kKuiAttrCenterY:  box->hasCY = YES; box->cy = val; break;
    default: break;
    }
}

- (void)kidoSolveLayoutConstraints
{
    if (_subviews.count == 0u && _constraints.count == 0u)
        return;

    NSArray *subSnap = KUI_COPY(_subviews);
    NSArray *ownSnap = KUI_COPY(_constraints);

    /* Multi-pass solver so sibling-to-sibling constraints converge cleanly. */
    for (int pass = 0; pass < 3; pass++) {
        BOOL anyChanged = NO;
        for (UIView *sv in subSnap) {
            kui_solved_box_t box;
            memset(&box, 0, sizeof(box));
            BOOL touched = NO;

            /* Inspect container constraints and self-dimension constraints on sv. */
            NSArray *svOwn = KUI_COPY(sv->_constraints);
            for (int listIdx = 0; listIdx < 2; listIdx++) {
                NSArray *clist = (listIdx == 0) ? ownSnap : svOwn;
                for (id c in clist) {
                    BOOL active = [c respondsToSelector:@selector(isActive)]
                                      ? ((BOOL (*)(id, SEL))objc_msgSend)(c, @selector(isActive))
                                      : YES;
                    if (!active) continue;
                    id item1 = ((id (*)(id, SEL))objc_msgSend)(c, @selector(firstItem));
                    id item2 = ((id (*)(id, SEL))objc_msgSend)(c, @selector(secondItem));
                    NSInteger a1 = ((NSInteger (*)(id, SEL))objc_msgSend)(c, @selector(firstAttribute));
                    NSInteger a2 = ((NSInteger (*)(id, SEL))objc_msgSend)(c, @selector(secondAttribute));
                    NSInteger rel = ((NSInteger (*)(id, SEL))objc_msgSend)(c, @selector(relation));
                    CGFloat mult = ((CGFloat (*)(id, SEL))objc_msgSend)(c, @selector(multiplier));
                    CGFloat k = ((CGFloat (*)(id, SEL))objc_msgSend)(c, @selector(constant));
                    if (rel != 0) continue; /* Exact equality constraints drive frame geometry. */
                    if (!isfinite((double)mult) || !isfinite((double)k)) continue;

                    if (item1 == sv) {
                        CGFloat refVal = item2 ? kui_attr_value_from_rect(kui_rect_for_ref_item(self, item2), a2) : 0.0;
                        kui_apply_constraint_to_box(&box, a1, refVal * mult + k);
                        touched = YES;
                    } else if (item2 == sv && (item1 == self || ([item1 isKindOfClass:[UILayoutGuide class]] && ((UILayoutGuide *)item1).owningView == self))) {
                        if (fabs((double)mult) > 1e-6) {
                            CGFloat refVal = kui_attr_value_from_rect(kui_rect_for_ref_item(self, item1), a1);
                            kui_apply_constraint_to_box(&box, a2, (refVal - k) / mult);
                            touched = YES;
                        }
                    }
                }
            }
            KUI_RELEASE(svOwn);

            if (!touched) continue;

            CGRect cur = sv.frame;
            CGRect next = cur;
            if (box.hasL && box.hasR) {
                next.origin.x = box.l;
                next.size.width = (CGFloat)fmax(0.0, (double)(box.r - box.l));
            } else if (box.hasL && box.hasW) {
                next.origin.x = box.l;
                next.size.width = (CGFloat)fmax(0.0, (double)box.w);
            } else if (box.hasR && box.hasW) {
                next.size.width = (CGFloat)fmax(0.0, (double)box.w);
                next.origin.x = box.r - next.size.width;
            } else if (box.hasCX && box.hasW) {
                next.size.width = (CGFloat)fmax(0.0, (double)box.w);
                next.origin.x = box.cx - next.size.width * 0.5;
            } else if (box.hasCX) {
                next.origin.x = box.cx - next.size.width * 0.5;
            } else if (box.hasL) {
                next.origin.x = box.l;
            } else if (box.hasR) {
                next.origin.x = box.r - next.size.width;
            } else if (box.hasW) {
                next.size.width = (CGFloat)fmax(0.0, (double)box.w);
            }

            if (box.hasT && box.hasB) {
                next.origin.y = box.t;
                next.size.height = (CGFloat)fmax(0.0, (double)(box.b - box.t));
            } else if (box.hasT && box.hasH) {
                next.origin.y = box.t;
                next.size.height = (CGFloat)fmax(0.0, (double)box.h);
            } else if (box.hasB && box.hasH) {
                next.size.height = (CGFloat)fmax(0.0, (double)box.h);
                next.origin.y = box.b - next.size.height;
            } else if (box.hasCY && box.hasH) {
                next.size.height = (CGFloat)fmax(0.0, (double)box.h);
                next.origin.y = box.cy - next.size.height * 0.5;
            } else if (box.hasCY) {
                next.origin.y = box.cy - next.size.height * 0.5;
            } else if (box.hasT) {
                next.origin.y = box.t;
            } else if (box.hasB) {
                next.origin.y = box.b - next.size.height;
            } else if (box.hasH) {
                next.size.height = (CGFloat)fmax(0.0, (double)box.h);
            }

            if (fabs((double)(next.origin.x - cur.origin.x)) > 1e-4 ||
                fabs((double)(next.origin.y - cur.origin.y)) > 1e-4 ||
                fabs((double)(next.size.width - cur.size.width)) > 1e-4 ||
                fabs((double)(next.size.height - cur.size.height)) > 1e-4) {
                sv.frame = next;
                anyChanged = YES;
            }
        }
        if (!anyChanged) break;
    }

    KUI_RELEASE(ownSnap);
    KUI_RELEASE(subSnap);
}

- (UIResponder *)nextResponder
{
    if (_viewController)
        return _viewController;
    return _superview;
}

- (void)kidoSetNextResponderController:(UIViewController *)vc
{
    _viewController = vc;
}

- (UIViewController *)kidoNextResponderController
{
    return _viewController;
}

- (void)kidoMarkWindowDirty
{
    UIWindow *w = [self isKindOfClass:[UIWindow class]] ? (UIWindow *)self : _window;
    if (w)
        [w kidoMarkNeedsComposite];
}

- (void)kuiSetWindow:(UIWindow *)window depth:(uint32_t)depth
{
    if (depth >= kUiMaxTreeDepth || _window == window)
        return;
    UIWindow *oldWin = _window;
    [self willMoveToWindow:window];
    if (oldWin && oldWin != window)
        [oldWin kidoViewWillDetach:self];
    _window = window;
    [self didMoveToWindow];
    if (window)
        [window kidoMarkNeedsComposite];
    NSArray *subSnap = KUI_COPY(_subviews);
    for (UIView *sv in subSnap)
        [sv kuiSetWindow:window depth:depth + 1u];
    KUI_RELEASE(subSnap);
}

- (void)kidoSetWindow:(UIWindow *)window
{
    [self kuiSetWindow:window depth:0u];
}

- (void)kuiSetSafeAreaInsets:(UIEdgeInsets)insets depth:(uint32_t)depth
{
    if (depth >= kUiMaxTreeDepth)
        return;
    if (_safeAreaInsets.top == insets.top && _safeAreaInsets.left == insets.left &&
        _safeAreaInsets.bottom == insets.bottom && _safeAreaInsets.right == insets.right)
        return;
    _safeAreaInsets = insets;
    [self safeAreaInsetsDidChange];
    SEL vcSaSel = sel_registerName("viewSafeAreaInsetsDidChange");
    if (_viewController && [_viewController respondsToSelector:vcSaSel]) {
        ((void (*)(id, SEL))objc_msgSend)(_viewController, vcSaSel);
    }
    NSArray *subSnap = KUI_COPY(_subviews);
    for (UIView *sv in subSnap)
        [sv kuiSetSafeAreaInsets:insets depth:depth + 1u];
    KUI_RELEASE(subSnap);
}

- (void)kidoSetSafeAreaInsets:(UIEdgeInsets)insets
{
    [self kuiSetSafeAreaInsets:insets depth:0u];
}

- (UITraitCollection *)traitCollection
{
    return _traitCollection ?: [UITraitCollection currentTraitCollection];
}

- (void)kuiSetTraitCollection:(UITraitCollection *)tc depth:(uint32_t)depth
{
    if (!tc || depth >= kUiMaxTreeDepth) return;
    UITraitCollection *next = KUI_COPY(tc);
    UITraitCollection *prev = _traitCollection;
    _traitCollection = next;
    [self traitCollectionDidChange:prev];
    KUI_RELEASE(prev);
    NSArray *subSnap = KUI_COPY(_subviews);
    for (UIView *sv in subSnap)
        [sv kuiSetTraitCollection:tc depth:depth + 1u];
    KUI_RELEASE(subSnap);
}

- (void)kidoSetTraitCollection:(UITraitCollection *)tc
{
    [self kuiSetTraitCollection:tc depth:0u];
}

- (CGRect)frame { return _layer.frame; }

- (void)setFrame:(CGRect)frame
{
    if (!isfinite((double)frame.origin.x) || !isfinite((double)frame.origin.y) ||
        !isfinite((double)frame.size.width) || !isfinite((double)frame.size.height))
        return;
    CGRect old = _layer.frame;
    _layer.frame = frame;
    if (old.size.width != frame.size.width || old.size.height != frame.size.height) {
        [self kuiResizeSubviewsFromOldSize:old.size newSize:frame.size];
        [self setNeedsLayout];
    }
    [self kidoMarkWindowDirty];
}

- (void)kuiResizeSubviewsFromOldSize:(CGSize)oldSz newSize:(CGSize)newSz
{
    CGFloat dw = newSz.width - oldSz.width;
    CGFloat dh = newSz.height - oldSz.height;
    if (!isfinite((double)dw) || !isfinite((double)dh))
        return;
    if (fabs(dw) < 1e-6 && fabs(dh) < 1e-6)
        return;
    NSArray *subSnap = KUI_COPY(_subviews);
    for (UIView *sv in subSnap) {
        UIViewAutoresizing m = sv.autoresizingMask;
        if (m == UIViewAutoresizingNone) continue;
        CGRect f = sv.frame;
        if (m & UIViewAutoresizingFlexibleWidth)
            f.size.width = (CGFloat)kui_clamp_d((double)f.size.width + (double)dw, 0.0, 1e9, 0.0);
        else if (m & UIViewAutoresizingFlexibleLeftMargin)
            f.origin.x += dw;
        if (m & UIViewAutoresizingFlexibleHeight)
            f.size.height = (CGFloat)kui_clamp_d((double)f.size.height + (double)dh, 0.0, 1e9, 0.0);
        else if (m & UIViewAutoresizingFlexibleTopMargin)
            f.origin.y += dh;
        sv.frame = f;
    }
    KUI_RELEASE(subSnap);
}

- (CGRect)bounds { return _layer.bounds; }
- (void)setBounds:(CGRect)bounds
{
    if (!isfinite((double)bounds.origin.x) || !isfinite((double)bounds.origin.y) ||
        !isfinite((double)bounds.size.width) || !isfinite((double)bounds.size.height))
        return;
    CGRect old = _layer.bounds;
    _layer.bounds = bounds;
    if (old.size.width != bounds.size.width || old.size.height != bounds.size.height)
        [self setNeedsLayout];
    [self kidoMarkWindowDirty];
}

- (CGPoint)center { return _layer.position; }
- (void)setCenter:(CGPoint)center
{
    if (!isfinite((double)center.x) || !isfinite((double)center.y))
        return;
    _layer.position = center;
    [self kidoMarkWindowDirty];
}

- (CGFloat)alpha { return (CGFloat)_layer.opacity; }
- (void)setAlpha:(CGFloat)alpha
{
    CGFloat a = (CGFloat)kui_clamp_d((double)alpha, 0.0, 1.0, 1.0);
    _layer.opacity = (float)a;
    [self kidoMarkWindowDirty];
}

- (BOOL)isHidden { return _layer.isHidden; }
- (void)setHidden:(BOOL)hidden
{
    _layer.hidden = hidden;
    [self kidoMarkWindowDirty];
}

- (BOOL)isOpaque { return _layer.isOpaque; }
- (void)setOpaque:(BOOL)opaque { _layer.opaque = opaque; }

- (BOOL)clipsToBounds { return _layer.masksToBounds; }
- (void)setClipsToBounds:(BOOL)clipsToBounds { _layer.masksToBounds = clipsToBounds; }

- (CGFloat)contentScaleFactor { return _layer.contentsScale; }
- (void)setContentScaleFactor:(CGFloat)scale
{
    if (isfinite((double)scale) && scale > 0.0)
        _layer.contentsScale = scale;
}

- (UIColor *)backgroundColor { return _backgroundColor; }
- (void)setBackgroundColor:(UIColor *)backgroundColor
{
    if (_backgroundColor == backgroundColor) return;
    UIColor *old = _backgroundColor;
    _backgroundColor = KUI_RETAIN(backgroundColor);
    _layer.backgroundColor = _backgroundColor ? _backgroundColor.CGColor : NULL;
    KUI_RELEASE(old);
    [self setNeedsDisplay];
}

- (UIColor *)tintColor
{
    if (_tintColor) return _tintColor;
    if (_superview) return _superview.tintColor;
    return [UIColor tintColor];
}

- (void)setTintColor:(UIColor *)tintColor
{
    if (_tintColor == tintColor) return;
    UIColor *old = _tintColor;
    _tintColor = KUI_RETAIN(tintColor);
    KUI_RELEASE(old);
}

- (NSArray *)subviews
{
    NSArray *snap = KUI_COPY(_subviews);
    return KUI_AUTORELEASE(snap);
}

- (void)addSubview:(UIView *)view
{
    if (!view || view == self || [self isDescendantOfView:view])
        return;
    [self insertSubview:view atIndex:(NSInteger)_subviews.count];
}

- (void)insertSubview:(UIView *)view atIndex:(NSInteger)index
{
    if (!view || view == self || [self isDescendantOfView:view])
        return;
    KUI_HOLD_LOCAL(holdView, view);
    if (view->_superview)
        [view removeFromSuperview];
    NSUInteger clamped = (index < 0) ? 0u : (NSUInteger)index;
    if (clamped > _subviews.count) clamped = _subviews.count;
    [view willMoveToSuperview:self];
    [_subviews insertObject:view atIndex:clamped];
    view->_superview = self;
    [_layer insertSublayer:view.layer atIndex:(unsigned)clamped];
    UIWindow *targetWin = [self isKindOfClass:[UIWindow class]] ? (UIWindow *)self : _window;
    [view kidoSetWindow:targetWin];
    if (_safeAreaInsets.top != 0.0 || _safeAreaInsets.left != 0.0 ||
        _safeAreaInsets.bottom != 0.0 || _safeAreaInsets.right != 0.0) {
        [view kidoSetSafeAreaInsets:_safeAreaInsets];
    }
    [view didMoveToSuperview];
    [self setNeedsLayout];
    KUI_DROP_LOCAL(holdView);
}

- (void)insertSubview:(UIView *)view belowSubview:(UIView *)siblingSubview
{
    NSUInteger idx = siblingSubview ? [_subviews indexOfObjectIdenticalTo:siblingSubview] : NSNotFound;
    [self insertSubview:view atIndex:(idx == NSNotFound) ? 0 : (NSInteger)idx];
}

- (void)insertSubview:(UIView *)view aboveSubview:(UIView *)siblingSubview
{
    NSUInteger idx = siblingSubview ? [_subviews indexOfObjectIdenticalTo:siblingSubview] : NSNotFound;
    [self insertSubview:view atIndex:(idx == NSNotFound) ? (NSInteger)_subviews.count : (NSInteger)(idx + 1u)];
}

- (void)bringSubviewToFront:(UIView *)view
{
    if (!view || view->_superview != self) return;
    KUI_HOLD_LOCAL(holdView, view);
    [_subviews removeObjectIdenticalTo:view];
    [_subviews addObject:view];
    [view.layer removeFromSuperlayer];
    [_layer addSublayer:view.layer];
    KUI_DROP_LOCAL(holdView);
}

- (void)sendSubviewToBack:(UIView *)view
{
    if (!view || view->_superview != self) return;
    KUI_HOLD_LOCAL(holdView, view);
    [_subviews removeObjectIdenticalTo:view];
    [_subviews insertObject:view atIndex:0u];
    [view.layer removeFromSuperlayer];
    [_layer insertSublayer:view.layer atIndex:0u];
    KUI_DROP_LOCAL(holdView);
}

- (void)removeFromSuperview
{
    UIView *parent = _superview;
    if (!parent) return;
    KUI_HOLD_LOCAL(holdSelf, self);
    [self willMoveToSuperview:nil];
    UIView *anc = parent;
    uint32_t d = 0u;
    while (anc && d < kUiMaxTreeDepth) {
        for (NSInteger i = (NSInteger)anc->_constraints.count - 1; i >= 0; i--) {
            id c = anc->_constraints[(NSUInteger)i];
            id i1 = [c respondsToSelector:@selector(firstItem)]
                        ? ((id (*)(id, SEL))objc_msgSend)(c, @selector(firstItem))
                        : nil;
            id i2 = [c respondsToSelector:@selector(secondItem)]
                        ? ((id (*)(id, SEL))objc_msgSend)(c, @selector(secondItem))
                        : nil;
            UIView *v1 = kui_view_for_layout_item(i1);
            UIView *v2 = kui_view_for_layout_item(i2);
            if ((v1 && [v1 isDescendantOfView:self]) || (v2 && [v2 isDescendantOfView:self])) {
                if ([c respondsToSelector:@selector(_setOwner:)])
                    ((void (*)(id, SEL, id))objc_msgSend)(c, @selector(_setOwner:), nil);
                [anc->_constraints removeObjectAtIndex:(NSUInteger)i];
            }
        }
        anc = anc->_superview;
        d++;
    }
    [parent->_subviews removeObjectIdenticalTo:self];
    _superview = nil;
    [_layer removeFromSuperlayer];
    [self kidoSetWindow:nil];
    [self didMoveToSuperview];
    [parent setNeedsLayout];
    KUI_DROP_LOCAL(holdSelf);
}

- (BOOL)isDescendantOfView:(UIView *)view
{
    UIView *cur = self;
    uint32_t depth = 0u;
    while (cur && depth < kUiMaxTreeDepth) {
        if (cur == view) return YES;
        cur = cur->_superview;
        depth++;
    }
    return NO;
}

- (UIView *)kuiViewWithTag:(NSInteger)tag depth:(uint32_t)depth
{
    if (depth >= kUiMaxTreeDepth) return nil;
    if (_tag == tag) return self;
    NSArray *subSnap = KUI_COPY(_subviews);
    UIView *found = nil;
    for (UIView *sv in subSnap) {
        found = [sv kuiViewWithTag:tag depth:depth + 1u];
        if (found) break;
    }
    KUI_RELEASE(subSnap);
    return found;
}

- (UIView *)viewWithTag:(NSInteger)tag
{
    return [self kuiViewWithTag:tag depth:0u];
}

- (void)willMoveToSuperview:(UIView *)newSuperview { (void)newSuperview; }
- (void)didMoveToSuperview {}
- (void)willMoveToWindow:(UIWindow *)newWindow { (void)newWindow; }
- (void)didMoveToWindow {}

- (void)setNeedsLayout
{
    _needsLayout = YES;
    [_layer setNeedsLayout];
    [self kidoMarkWindowDirty];
}

- (void)kuiLayoutIfNeededDepth:(uint32_t)depth
{
    if (depth >= kUiMaxTreeDepth) return;
    if (_needsLayout) {
        _needsLayout = NO;
        if (_viewController)
            [_viewController viewWillLayoutSubviews];
        [self kidoSolveLayoutConstraints];
        _solvedInLayoutPass = YES;
        [self layoutSubviews];
        _solvedInLayoutPass = NO;
        if (_viewController)
            [_viewController viewDidLayoutSubviews];
    }
    NSArray *snap = KUI_COPY(_subviews);
    for (UIView *sv in snap)
        [sv kuiLayoutIfNeededDepth:depth + 1u];
    KUI_RELEASE(snap);
}

- (void)layoutIfNeeded
{
    [self kuiLayoutIfNeededDepth:0u];
}

- (void)layoutSubviews
{
    if (!_solvedInLayoutPass)
        [self kidoSolveLayoutConstraints];
}

- (void)setNeedsDisplay
{
    [_layer setNeedsDisplay];
    [self kidoMarkWindowDirty];
}

- (void)setNeedsDisplayInRect:(CGRect)rect
{
    (void)rect;
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect { (void)rect; }

- (CGSize)sizeThatFits:(CGSize)size { return size; }

- (void)sizeToFit
{
    CGRect f = self.frame;
    f.size = [self sizeThatFits:f.size];
    self.frame = f;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection { (void)previousTraitCollection; }
- (void)safeAreaInsetsDidChange {}

- (CGPoint)kuiOriginInWindow
{
    CGPoint pt = KUI_POINT_ZERO;
    UIView *cur = self;
    uint32_t depth = 0u;
    while (cur && ![cur isKindOfClass:[UIWindow class]] && depth < kUiMaxTreeDepth) {
        CGRect f = cur.frame;
        CGRect b = cur.bounds;
        pt.x += f.origin.x - b.origin.x;
        pt.y += f.origin.y - b.origin.y;
        cur = cur->_superview;
        depth++;
    }
    return pt;
}

- (CGPoint)convertPoint:(CGPoint)point toView:(UIView *)view
{
    CGPoint myOrig = [self kuiOriginInWindow];
    CGPoint inWin = CGPointMake(myOrig.x + point.x, myOrig.y + point.y);
    if (!view || [view isKindOfClass:[UIWindow class]])
        return inWin;
    CGPoint dstOrig = [view kuiOriginInWindow];
    return CGPointMake(inWin.x - dstOrig.x, inWin.y - dstOrig.y);
}

- (CGPoint)convertPoint:(CGPoint)point fromView:(UIView *)view
{
    if (!view) {
        CGPoint o = [self kuiOriginInWindow];
        return CGPointMake(point.x - o.x, point.y - o.y);
    }
    return [view convertPoint:point toView:self];
}

- (CGRect)convertRect:(CGRect)rect toView:(UIView *)view
{
    CGPoint o = [self convertPoint:rect.origin toView:view];
    return CGRectMake(o.x, o.y, rect.size.width, rect.size.height);
}

- (CGRect)convertRect:(CGRect)rect fromView:(UIView *)view
{
    CGPoint o = [self convertPoint:rect.origin fromView:view];
    return CGRectMake(o.x, o.y, rect.size.width, rect.size.height);
}

- (CGPoint)convertPoint:(CGPoint)point toCoordinateSpace:(id)coordinateSpace
{
    if ([coordinateSpace isKindOfClass:[UIView class]])
        return [self convertPoint:point toView:(UIView *)coordinateSpace];
    return [self convertPoint:point toView:nil];
}

- (CGPoint)convertPoint:(CGPoint)point fromCoordinateSpace:(id)coordinateSpace
{
    if ([coordinateSpace isKindOfClass:[UIView class]])
        return [self convertPoint:point fromView:(UIView *)coordinateSpace];
    return [self convertPoint:point fromView:nil];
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

- (BOOL)drawViewHierarchyInRect:(CGRect)rect afterScreenUpdates:(BOOL)afterUpdates
{
    (void)afterUpdates;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return NO;
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (cg->ctxSaveGState) cg->ctxSaveGState(ctx);
    if (cg->ctxTranslateCTM && (rect.origin.x != 0.0 || rect.origin.y != 0.0))
        cg->ctxTranslateCTM(ctx, rect.origin.x, rect.origin.y);
    [self kidoRenderIntoCGContext:ctx];
    if (cg->ctxRestoreGState) cg->ctxRestoreGState(ctx);
    return YES;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event
{
    (void)event;
    CGRect b = self.bounds;
    return (point.x >= b.origin.x && point.x <= b.origin.x + b.size.width &&
            point.y >= b.origin.y && point.y <= b.origin.y + b.size.height);
}

- (UIView *)kuiHitTest:(CGPoint)point withEvent:(UIEvent *)event depth:(uint32_t)depth
{
    if (depth >= kUiMaxTreeDepth)
        return nil;
    if (self.isHidden || !self.isUserInteractionEnabled || self.alpha < 0.01)
        return nil;
    if (![self pointInside:point withEvent:event])
        return nil;
    NSArray *subSnap = KUI_COPY(_subviews);
    UIView *result = self;
    for (NSInteger i = (NSInteger)subSnap.count - 1; i >= 0; i--) {
        UIView *sv = subSnap[(NSUInteger)i];
        CGPoint subPt = [self convertPoint:point toView:sv];
        UIView *hit = [sv kuiHitTest:subPt withEvent:event depth:depth + 1u];
        if (hit) {
            result = hit;
            break;
        }
    }
    KUI_RELEASE(subSnap);
    return result;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event
{
    return [self kuiHitTest:point withEvent:event depth:0u];
}

- (NSArray *)gestureRecognizers
{
    NSArray *snap = KUI_COPY(_gestureRecognizers);
    return KUI_AUTORELEASE(snap);
}

- (void)setGestureRecognizers:(NSArray *)gestureRecognizers
{
    NSArray *oldSnap = KUI_COPY(_gestureRecognizers);
    for (UIGestureRecognizer *gr in oldSnap)
        [gr kidoSetView:nil];
    KUI_RELEASE(oldSnap);
    [_gestureRecognizers removeAllObjects];
    NSArray *inSnap = KUI_COPY(gestureRecognizers);
    for (UIGestureRecognizer *gr in inSnap)
        [self addGestureRecognizer:gr];
    KUI_RELEASE(inSnap);
}

- (void)addGestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
{
    if (!gestureRecognizer) return;
    if ([_gestureRecognizers indexOfObjectIdenticalTo:gestureRecognizer] != NSNotFound)
        return;
    UIView *prevView = gestureRecognizer.view;
    if (prevView && prevView != self)
        [prevView removeGestureRecognizer:gestureRecognizer];
    [_gestureRecognizers addObject:gestureRecognizer];
    [gestureRecognizer kidoSetView:self];
}

- (void)removeGestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
{
    if (!gestureRecognizer) return;
    [gestureRecognizer kidoSetView:nil];
    [_gestureRecognizers removeObjectIdenticalTo:gestureRecognizer];
}

- (NSArray *)interactions
{
    NSArray *snap = KUI_COPY(_interactions);
    return KUI_AUTORELEASE(snap);
}

- (void)setInteractions:(NSArray *)interactions
{
    NSArray *old = KUI_COPY(_interactions);
    for (id<UIInteraction> inter in old)
        [self removeInteraction:inter];
    KUI_RELEASE(old);
    for (id<UIInteraction> inter in interactions)
        [self addInteraction:inter];
}

- (void)addInteraction:(id<UIInteraction>)interaction
{
    if (!interaction) return;
    if ([_interactions indexOfObjectIdenticalTo:interaction] != NSNotFound)
        return;
    [interaction willMoveToView:self];
    [_interactions addObject:interaction];
    [interaction didMoveToView:self];
}

- (void)removeInteraction:(id<UIInteraction>)interaction
{
    if (!interaction) return;
    if ([_interactions indexOfObjectIdenticalTo:interaction] == NSNotFound)
        return;
    KUI_HOLD_LOCAL(holdInter, interaction);
    [interaction willMoveToView:nil];
    [_interactions removeObjectIdenticalTo:interaction];
    [interaction didMoveToView:nil];
    KUI_DROP_LOCAL(holdInter);
}

- (NSArray *)preferredFocusEnvironments { return [NSArray array]; }
- (id<UIFocusEnvironment>)parentFocusEnvironment { return _superview; }
- (void)setNeedsFocusUpdate {}
- (void)updateFocusIfNeeded {}

+ (void)animateWithDuration:(NSTimeInterval)duration animations:(void (^)(void))animations
{
    (void)duration;
    if (animations) animations();
}

+ (void)animateWithDuration:(NSTimeInterval)duration
                 animations:(void (^)(void))animations
                 completion:(void (^)(BOOL))completion
{
    (void)duration;
    if (animations) animations();
    if (completion) completion(YES);
}

+ (void)animateWithDuration:(NSTimeInterval)duration
                      delay:(NSTimeInterval)delay
                    options:(NSUInteger)options
                 animations:(void (^)(void))animations
                 completion:(void (^)(BOOL))completion
{
    (void)duration; (void)delay; (void)options;
    if (animations) animations();
    if (completion) completion(YES);
}

+ (void)animateWithDuration:(NSTimeInterval)duration
                      delay:(NSTimeInterval)delay
     usingSpringWithDamping:(CGFloat)dampingRatio
      initialSpringVelocity:(CGFloat)velocity
                    options:(NSUInteger)options
                 animations:(void (^)(void))animations
                 completion:(void (^)(BOOL))completion
{
    (void)duration; (void)delay; (void)dampingRatio; (void)velocity; (void)options;
    if (animations) animations();
    if (completion) completion(YES);
}

+ (void)performWithoutAnimation:(void (^)(void))actionsWithoutAnimation
{
    if (actionsWithoutAnimation) actionsWithoutAnimation();
}

static CAIOSurfaceLayer *kui_find_standalone_iosurface_in_layer(CALayer *layer, UIView *ownerView, uint32_t depth)
{
    if (!layer || depth >= kUiMaxTreeDepth || layer.isHidden) return nil;
    NSArray *subs = layer.sublayers;
    for (NSInteger i = (NSInteger)subs.count - 1; i >= 0; i--) {
        CALayer *sub = subs[(NSUInteger)i];
        /* Skip sublayers owned by child UIViews; those are visited once via _subviews. */
        id del = sub.delegate;
        if (del && del != ownerView && [del isKindOfClass:[UIView class]])
            continue;
        CAIOSurfaceLayer *hit = kui_find_standalone_iosurface_in_layer(sub, ownerView, depth + 1u);
        if (hit) return hit;
    }
    if ([layer isKindOfClass:[CAIOSurfaceLayer class]])
        return (CAIOSurfaceLayer *)layer;
    return nil;
}

- (CAIOSurfaceLayer *)kidoFindIOSurfaceLayerDepth:(uint32_t)depth
{
    if (depth >= kUiMaxTreeDepth || self.isHidden) return nil;
    NSArray *subSnap = KUI_COPY(_subviews);
    CAIOSurfaceLayer *found = nil;
    for (NSInteger i = (NSInteger)subSnap.count - 1; i >= 0; i--) {
        found = [subSnap[(NSUInteger)i] kidoFindIOSurfaceLayerDepth:depth + 1u];
        if (found) break;
    }
    KUI_RELEASE(subSnap);
    if (found) return found;
    return kui_find_standalone_iosurface_in_layer(_layer, self, depth);
}

- (CAIOSurfaceLayer *)kidoFindIOSurfaceLayer
{
    return [self kidoFindIOSurfaceLayerDepth:0u];
}

static void kui_view_add_rrect(const kido_ui_cg_vtable_t *cg, CGMutablePathRef p, CGRect r, CGFloat rad)
{
    CGFloat x0 = r.origin.x, y0 = r.origin.y;
    CGFloat x1 = x0 + r.size.width, y1 = y0 + r.size.height;
    CGFloat rr = fmin(rad, fmin(r.size.width, r.size.height) * 0.5);
    if (rr <= 0.25) {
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

static BOOL kui_layer_rgba(const kido_ui_cg_vtable_t *cg, CGColorRef c,
                           CGFloat *r, CGFloat *g, CGFloat *b, CGFloat *a)
{
    if (!c || !cg->colorGetComponents || !cg->colorGetNumComponents) return NO;
    size_t n = cg->colorGetNumComponents(c);
    const CGFloat *comps = cg->colorGetComponents(c);
    if (!comps || n == 0u) return NO;
    if (n >= 4u) {
        *r = comps[0]; *g = comps[1]; *b = comps[2]; *a = comps[3];
        return YES;
    }
    if (n == 2u) {
        *r = *g = *b = comps[0]; *a = comps[1];
        return YES;
    }
    return NO;
}

static BOOL kui_view_active_iosurface_cutout(UIView *view, CGRect *outRect)
{
    if (!view) return NO;
    CAIOSurfaceLayer *sl = kui_find_standalone_iosurface_in_layer(view.layer, view, 0u);
    if (!sl) return NO;
    KidoCAIOSurfaceState st;
    memset(&st, 0, sizeof(st));
    [sl kidoCopyIOSurfaceState:&st];
    BOOL active = (st.surface != NULL && st.width > 0u && st.height > 0u);
    KidoCAIOSurfaceStateRelease(&st);
    if (active && outRect) {
        if (sl == view.layer)
            *outRect = view.bounds;
        else
            *outRect = [sl convertRect:sl.bounds toLayer:view.layer];
    }
    return active;
}

- (void)kidoRenderIntoCGContext:(CGContextRef)ctx depth:(uint32_t)depth
{
    if (!ctx || depth >= kUiMaxTreeDepth || self.isHidden || self.alpha < 0.01) return;
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (cg->ctxSaveGState) cg->ctxSaveGState(ctx);
    CGRect b = self.bounds;

    CGFloat rad = _layer ? _layer.cornerRadius : 0.0;
    if (!isfinite((double)rad) || rad < 0.0) rad = 0.0;
    CGFloat maxRad = fmin(b.size.width, b.size.height) * 0.5;
    if (rad > maxRad) rad = maxRad;
    BOOL clipBounds = self.clipsToBounds || (_layer && _layer.masksToBounds);

    CGRect cutout = KUI_RECT_ZERO;
    if (kui_view_active_iosurface_cutout(self, &cutout)) {
        /* Punch transparent alpha cutout so zero-copy child subsurface shines through cleanly. */
        if (cg->ctxClearRect && cutout.size.width > 0.0 && cutout.size.height > 0.0)
            cg->ctxClearRect(ctx, cutout);
    } else {
        CGFloat br = 0, bg = 0, bb = 0, ba = 0;
        BOOL hasFill = NO;
        if (_backgroundColor) {
            [_backgroundColor getRed:&br green:&bg blue:&bb alpha:&ba];
            hasFill = (ba > 0.001);
        } else if (_layer && _layer.backgroundColor) {
            hasFill = kui_layer_rgba(cg, _layer.backgroundColor, &br, &bg, &bb, &ba) && (ba > 0.001);
        }
        if (hasFill && cg->ctxSetRGBFill) {
            cg->ctxSetRGBFill(ctx, br, bg, bb, ba * self.alpha);
            if (rad > 0.25 && cg->pathCreateMutable && cg->pathRelease && cg->ctxAddPath && cg->ctxFillPath) {
                CGMutablePathRef fp = cg->pathCreateMutable();
                kui_view_add_rrect(cg, fp, b, rad);
                if (cg->ctxBeginPath) cg->ctxBeginPath(ctx);
                cg->ctxAddPath(ctx, fp);
                cg->ctxFillPath(ctx);
                cg->pathRelease(fp);
            } else if (cg->ctxFillRect) {
                cg->ctxFillRect(ctx, b);
            }
        }
    }

    if (clipBounds && b.size.width > 0.0 && b.size.height > 0.0) {
        if (rad > 0.25 && cg->pathCreateMutable && cg->pathRelease && cg->ctxAddPath && cg->ctxClip) {
            CGMutablePathRef cp = cg->pathCreateMutable();
            kui_view_add_rrect(cg, cp, b, rad);
            if (cg->ctxBeginPath) cg->ctxBeginPath(ctx);
            cg->ctxAddPath(ctx, cp);
            cg->ctxClip(ctx);
            cg->pathRelease(cp);
        } else if (cg->ctxClipToRect) {
            cg->ctxClipToRect(ctx, b);
        }
    }

    UIGraphicsPushContext(ctx);
    @try {
        [self drawRect:b];
    } @finally {
        UIGraphicsPopContext();
    }

    NSArray *subSnap = KUI_COPY(_subviews);
    for (UIView *sv in subSnap) {
        if (cg->ctxSaveGState) cg->ctxSaveGState(ctx);
        CGRect f = sv.frame;
        if (cg->ctxTranslateCTM) cg->ctxTranslateCTM(ctx, f.origin.x, f.origin.y);
        [sv kidoRenderIntoCGContext:ctx depth:depth + 1u];
        if (cg->ctxRestoreGState) cg->ctxRestoreGState(ctx);
    }
    KUI_RELEASE(subSnap);

    /* Crisp layer border stroke (used by Liquid Glass capsules, stroked shapes, pills). */
    if (_layer && _layer.borderWidth > 0.05 && _layer.borderColor &&
        cg->ctxSetRGBStroke && cg->ctxSetLineWidth && cg->ctxStrokePath &&
        cg->pathCreateMutable && cg->pathRelease && cg->ctxAddPath) {
        CGFloat sr = 1.0, sg = 1.0, sb = 1.0, sa = 0.0;
        if (kui_layer_rgba(cg, _layer.borderColor, &sr, &sg, &sb, &sa) && sa > 0.001) {
            CGFloat bw = _layer.borderWidth;
            CGRect inset = CGRectMake(b.origin.x + bw * 0.5, b.origin.y + bw * 0.5,
                                      b.size.width - bw, b.size.height - bw);
            if (inset.size.width > 0.0 && inset.size.height > 0.0) {
                cg->ctxSetRGBStroke(ctx, sr, sg, sb, sa * self.alpha);
                cg->ctxSetLineWidth(ctx, bw);
                CGMutablePathRef sp = cg->pathCreateMutable();
                kui_view_add_rrect(cg, sp, inset, fmax(0.0, rad - bw * 0.5));
                if (cg->ctxBeginPath) cg->ctxBeginPath(ctx);
                cg->ctxAddPath(ctx, sp);
                cg->ctxStrokePath(ctx);
                cg->pathRelease(sp);
            }
        }
    }

    if (cg->ctxRestoreGState) cg->ctxRestoreGState(ctx);
}

- (void)kidoRenderIntoCGContext:(CGContextRef)ctx
{
    [self kidoRenderIntoCGContext:ctx depth:0u];
}

@end

/* --- Basic Views & Controls --- */

@implementation UILabel {
    NSString *_text;
    id _font;
    UIColor *_textColor;
    NSInteger _numberOfLines;
    NSInteger _textAlignment;
    NSAttributedString *_attributedText;
}

@synthesize text = _text;
@synthesize font = _font;
@synthesize textColor = _textColor;
@synthesize numberOfLines = _numberOfLines;
@synthesize textAlignment = _textAlignment;
@synthesize attributedText = _attributedText;

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        _numberOfLines = 1;
        _textColor = KUI_RETAIN([UIColor labelColor]);
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_text);
    KUI_RELEASE(_font);
    KUI_RELEASE(_textColor);
    KUI_RELEASE(_attributedText);
    KUI_SUPER_DEALLOC();
}

- (void)setText:(NSString *)text
{
    if (_text == text || [_text isEqualToString:text]) return;
    NSString *cp = KUI_COPY(text);
    KUI_RELEASE(_text);
    _text = cp;
    [self kidoMarkWindowDirty];
}

- (void)setTextColor:(UIColor *)textColor
{
    if (_textColor == textColor) return;
    UIColor *r = KUI_RETAIN(textColor);
    KUI_RELEASE(_textColor);
    _textColor = r;
    [self kidoMarkWindowDirty];
}

- (void)setFont:(id)font
{
    if (_font == font) return;
    id r = KUI_RETAIN(font);
    KUI_RELEASE(_font);
    _font = r;
    [self kidoMarkWindowDirty];
}

- (void)setAttributedText:(NSAttributedString *)attributedText
{
    if (_attributedText == attributedText) return;
    NSAttributedString *cp = KUI_COPY(attributedText);
    KUI_RELEASE(_attributedText);
    _attributedText = cp;
    [self kidoMarkWindowDirty];
}

- (void)drawRect:(CGRect)rect
{
    NSString *txt = _attributedText.length > 0u ? _attributedText.string : _text;
    if (txt.length == 0u || rect.size.width <= 0.5 || rect.size.height <= 0.5)
        return;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    const kido_ui_cg_vtable_t *cg = kui_cg();
    const kido_ui_ct_vtable_t *ct = kui_ct();
    if (!ctx || !ct->lineCreateWithAttrStr || !ct->lineDraw || !ct->fontCreateWithName)
        return;

    CFTypeRef ctFont = NULL;
    BOOL releaseFont = NO;
    if (_font && [_font respondsToSelector:@selector(kidoCTFontRef)]) {
        ctFont = ((CFTypeRef (*)(id, SEL))objc_msgSend)(_font, @selector(kidoCTFontRef));
    }
    if (!ctFont) {
        CGFloat pt = 13.0;
        if (_font && [_font respondsToSelector:@selector(pointSize)]) {
            CGFloat fp = ((CGFloat (*)(id, SEL))objc_msgSend)(_font, @selector(pointSize));
            if (isfinite((double)fp) && fp > 1.0) pt = fp;
        }
        ctFont = ct->fontCreateWithName(CFSTR("Inter"), pt, NULL);
        releaseFont = (ctFont != NULL);
    }
    if (!ctFont) return;

    CGFloat r = 0.95, g = 0.96, b = 0.98, a = 1.0;
    UIColor *tc = _textColor ?: [UIColor labelColor];
    [tc getRed:&r green:&g blue:&b alpha:&a];
    a *= self.alpha;

    NSMutableDictionary *attrs = [NSMutableDictionary dictionaryWithCapacity:2];
    if (ct->fontAttrName)
        attrs[KUI_BRIDGE_CAST(NSString *, ct->fontAttrName)] = KUI_BRIDGE_CAST(id, ctFont);
    CGColorRef fgCG = NULL;
    if (cg->createDeviceRGB && cg->createColor && cg->releaseColorSpace) {
        CGColorSpaceRef cs = cg->createDeviceRGB();
        if (cs) {
            CGFloat comps[4] = { r, g, b, a };
            fgCG = cg->createColor(cs, comps);
            cg->releaseColorSpace(cs);
        }
    }
    if (fgCG && ct->fgColorAttrName)
        attrs[KUI_BRIDGE_CAST(NSString *, ct->fgColorAttrName)] = KUI_BRIDGE_CAST(id, fgCG);

    NSArray *lines = (_numberOfLines == 1)
        ? @[ [txt stringByReplacingOccurrencesOfString:@"\n" withString:@" "] ]
        : [txt componentsSeparatedByString:@"\n"];
    NSUInteger maxLines = (_numberOfLines > 0) ? (NSUInteger)_numberOfLines : lines.count;
    if (maxLines > lines.count) maxLines = lines.count;

    CGFloat lineStep = 16.0;
    CGFloat firstAsc = 11.0;
    CGFloat firstDesc = 3.0;
    NSMutableArray *ctLines = [NSMutableArray arrayWithCapacity:maxLines];
    for (NSUInteger i = 0; i < maxLines; i++) {
        NSString *seg = lines[i];
        NSAttributedString *as = KUI_AUTORELEASE([[NSAttributedString alloc] initWithString:seg attributes:attrs]);
        CFTypeRef line = ct->lineCreateWithAttrStr(KUI_BRIDGE_CAST(CFAttributedStringRef, as));
        if (line) {
            CGFloat asc = 0, desc = 0, lead = 0;
            if (ct->lineGetTypographicBounds)
                ct->lineGetTypographicBounds(line, &asc, &desc, &lead);
            if (i == 0u && asc > 0.5) {
                firstAsc = asc;
                firstDesc = desc;
                lineStep = fmax(asc + desc + lead, 1.0);
            }
            [ctLines addObject:KUI_BRIDGE_CAST(id, line)];
            CFRelease(line);
        }
    }

    CGFloat totalH = lineStep * (CGFloat)ctLines.count;
    CGFloat startY = rect.origin.y + fmax(0.0, (rect.size.height - totalH) * 0.5);

    if (cg->ctxSaveGState) cg->ctxSaveGState(ctx);
    if (cg->ctxClipToRect) cg->ctxClipToRect(ctx, rect);
    if (cg->ctxSetRGBFill) cg->ctxSetRGBFill(ctx, r, g, b, a);

    for (NSUInteger i = 0; i < ctLines.count; i++) {
        CFTypeRef line = KUI_BRIDGE_CAST(CFTypeRef, ctLines[i]);
        CGFloat asc = firstAsc, desc = firstDesc, lead = 0.0;
        double lw = ct->lineGetTypographicBounds ? ct->lineGetTypographicBounds(line, &asc, &desc, &lead) : 0.0;
        CGFloat drawX = rect.origin.x;
        if (_textAlignment == 1 /* Center */)
            drawX = rect.origin.x + (rect.size.width - (CGFloat)lw) * 0.5;
        else if (_textAlignment == 2 /* Right */)
            drawX = rect.origin.x + rect.size.width - (CGFloat)lw;
        CGFloat baselineY = startY + (CGFloat)i * lineStep + asc;
        if (cg->ctxSaveGState) cg->ctxSaveGState(ctx);
        if (cg->ctxTranslateCTM) cg->ctxTranslateCTM(ctx, drawX, baselineY);
        if (cg->ctxScaleCTM) cg->ctxScaleCTM(ctx, 1.0, -1.0);
        if (cg->ctxSetTextMatrix) cg->ctxSetTextMatrix(ctx, KUI_XFORM_IDENT);
        if (cg->ctxSetTextPosition) cg->ctxSetTextPosition(ctx, 0.0, 0.0);
        ct->lineDraw(line, ctx);
        if (cg->ctxRestoreGState) cg->ctxRestoreGState(ctx);
    }

    if (cg->ctxRestoreGState) cg->ctxRestoreGState(ctx);
    if (fgCG && cg->releaseColor) cg->releaseColor(fgCG);
    if (releaseFont) CFRelease(ctFont);
}

@end

@implementation UIImageView {
    UIImage *_image;
    BOOL _highlighted;
}

@synthesize image = _image;
@synthesize highlighted = _highlighted;

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (instancetype)initWithImage:(UIImage *)image
{
    CGRect r = image ? CGRectMake(0.0, 0.0, image.size.width, image.size.height) : KUI_RECT_ZERO;
    self = [super initWithFrame:r];
    if (self) {
        _image = KUI_RETAIN(image);
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_image);
    KUI_SUPER_DEALLOC();
}

- (void)setImage:(UIImage *)image
{
    if (_image == image) return;
    UIImage *r = KUI_RETAIN(image);
    KUI_RELEASE(_image);
    _image = r;
    [self kidoMarkWindowDirty];
}

- (void)drawRect:(CGRect)rect
{
    if (!_image ||
        !isfinite((double)rect.origin.x) || !isfinite((double)rect.origin.y) ||
        !isfinite((double)rect.size.width) || !isfinite((double)rect.size.height) ||
        !(rect.size.width > 0.5) || !(rect.size.height > 0.5))
        return;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    UIColor *tint = self.tintColor ?: [UIColor labelColor];
    [_image kidoDrawInRect:rect withTintColor:tint inContext:ctx];
}

@end

@interface KidoUIButtonAction : NSObject
@property (nonatomic, assign) id target;
@property (nonatomic) SEL action;
@property (nonatomic) UIControlEvents events;
@end

@implementation KidoUIButtonAction
@synthesize target = _target;
@synthesize action = _action;
@synthesize events = _events;
@end

@implementation UIButton {
    UIButtonType _buttonType;
    UILabel *_titleLabel;
    NSMutableDictionary *_titles;
    NSMutableDictionary *_titleColors;
    NSMutableDictionary *_images;
    NSMutableArray *_actions;
    BOOL _enabled;
    BOOL _selected;
    BOOL _highlighted;
    BOOL _showsMenuAsPrimaryAction;
    UIMenu *_menu;
}

@synthesize titleLabel = _titleLabel;
@synthesize enabled = _enabled;
@synthesize selected = _selected;
@synthesize highlighted = _highlighted;
@synthesize showsMenuAsPrimaryAction = _showsMenuAsPrimaryAction;
@synthesize menu = _menu;

+ (instancetype)buttonWithType:(UIButtonType)buttonType
{
    UIButton *b = KUI_AUTORELEASE([[self alloc] initWithFrame:KUI_RECT_ZERO]);
    if (b) b->_buttonType = buttonType;
    return b;
}

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        _enabled = YES;
        _titles = [[NSMutableDictionary alloc] init];
        _titleColors = [[NSMutableDictionary alloc] init];
        _images = [[NSMutableDictionary alloc] init];
        _actions = [[NSMutableArray alloc] init];
        _titleLabel = [[UILabel alloc] initWithFrame:self.bounds];
        [self addSubview:_titleLabel];
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_titleLabel);
    KUI_RELEASE(_titles);
    KUI_RELEASE(_titleColors);
    KUI_RELEASE(_images);
    KUI_RELEASE(_actions);
    KUI_RELEASE(_menu);
    KUI_SUPER_DEALLOC();
}

- (void)setFrame:(CGRect)frame
{
    [super setFrame:frame];
    _titleLabel.frame = self.bounds;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    _titleLabel.frame = self.bounds;
}

- (void)drawRect:(CGRect)rect
{
    UIImage *img = _images[@(UIControlStateNormal)];
    if (!img ||
        !isfinite((double)rect.origin.x) || !isfinite((double)rect.origin.y) ||
        !isfinite((double)rect.size.width) || !isfinite((double)rect.size.height) ||
        !(rect.size.width > 0.5) || !(rect.size.height > 0.5))
        return;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    CGFloat side = fmin(fmin(rect.size.width, rect.size.height) * 0.65, 20.0);
    if (side < 10.0) side = fmin(rect.size.width, rect.size.height);
    CGRect ir = CGRectMake(rect.origin.x + (rect.size.width - side) * 0.5,
                           rect.origin.y + (rect.size.height - side) * 0.5,
                           side, side);
    UIColor *tint = _titleColors[@(UIControlStateNormal)] ?: self.tintColor ?: [UIColor labelColor];
    [img kidoDrawInRect:ir withTintColor:tint inContext:ctx];
}

- (void)setTitle:(NSString *)title forState:(UIControlState)state
{
    NSNumber *k = @(state);
    if (title) _titles[k] = KUI_AUTORELEASE(KUI_COPY(title));
    else [_titles removeObjectForKey:k];
    if (state == UIControlStateNormal) {
        _titleLabel.text = title;
        _titleLabel.textAlignment = 1; /* Center button title */
        _titleLabel.frame = self.bounds;
    }
    [self kidoMarkWindowDirty];
}

- (NSString *)titleForState:(UIControlState)state
{
    return _titles[@(state)] ?: _titles[@(UIControlStateNormal)];
}

- (void)setTitleColor:(UIColor *)color forState:(UIControlState)state
{
    NSNumber *k = @(state);
    if (color) _titleColors[k] = color;
    else [_titleColors removeObjectForKey:k];
    if (state == UIControlStateNormal && color)
        _titleLabel.textColor = color;
}

- (void)setImage:(UIImage *)image forState:(UIControlState)state
{
    NSNumber *k = @(state);
    if (image) _images[k] = image;
    else [_images removeObjectForKey:k];
}

- (void)addTarget:(id)target action:(SEL)action forControlEvents:(UIControlEvents)controlEvents
{
    if (!action) return;
    KidoUIButtonAction *a = KUI_AUTORELEASE([[KidoUIButtonAction alloc] init]);
    a.target = target;
    a.action = action;
    a.events = controlEvents;
    [_actions addObject:a];
}

static NSUInteger kui_sel_arg_count(SEL sel)
{
    const char *name = sel ? sel_getName(sel) : NULL;
    if (!name) return 0u;
    NSUInteger n = 0u;
    for (const char *p = name; *p != '\0'; p++) {
        if (*p == ':') n++;
    }
    return n;
}

- (void)kidoSendActionsForControlEvents:(UIControlEvents)controlEvents withEvent:(UIEvent *)event
{
    if (!_enabled) return;
    KUI_HOLD_LOCAL(holdSelf, self);
    NSArray *snap = KUI_COPY(_actions);
    for (KidoUIButtonAction *a in snap) {
        if ((a.events & controlEvents) != 0u && a.action) {
            id tgt = a.target ?: [self targetForAction:a.action withSender:self];
            if (tgt && [tgt respondsToSelector:a.action]) {
                NSUInteger argc = kui_sel_arg_count(a.action);
                if (argc >= 2u) {
                    ((void (*)(id, SEL, id, id))objc_msgSend)(tgt, a.action, self, event);
                } else if (argc == 1u) {
                    ((void (*)(id, SEL, id))objc_msgSend)(tgt, a.action, self);
                } else {
                    ((void (*)(id, SEL))objc_msgSend)(tgt, a.action);
                }
            }
        }
    }
    KUI_RELEASE(snap);
    KUI_DROP_LOCAL(holdSelf);
}

- (void)sendActionsForControlEvents:(UIControlEvents)controlEvents
{
    [self kidoSendActionsForControlEvents:controlEvents withEvent:nil];
}

- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event
{
    (void)touches;
    [self kidoSendActionsForControlEvents:(UIControlEventTouchUpInside | UIControlEventPrimaryActionTriggered)
                                 withEvent:event];
}

@end

@implementation UIScrollView {
    CGPoint _contentOffset;
    CGSize _contentSize;
    UIEdgeInsets _contentInset;
    __unsafe_unretained id _delegate;
    BOOL _scrollEnabled;
    BOOL _showsHorizontalScrollIndicator;
    BOOL _showsVerticalScrollIndicator;
    BOOL _bounces;
}

@synthesize contentOffset = _contentOffset;
@synthesize contentSize = _contentSize;
@synthesize contentInset = _contentInset;
@synthesize delegate = _delegate;
@synthesize scrollEnabled = _scrollEnabled;
@synthesize showsHorizontalScrollIndicator = _showsHorizontalScrollIndicator;
@synthesize showsVerticalScrollIndicator = _showsVerticalScrollIndicator;
@synthesize bounces = _bounces;

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        _scrollEnabled = YES;
        _showsHorizontalScrollIndicator = YES;
        _showsVerticalScrollIndicator = YES;
        _bounces = YES;
        self.clipsToBounds = YES;
    }
    return self;
}

- (void)setContentOffset:(CGPoint)contentOffset animated:(BOOL)animated
{
    (void)animated;
    _contentOffset = contentOffset;
}

@end

@implementation UICollectionView {
    id _collectionViewLayout;
    __unsafe_unretained id _dataSource;
    __unsafe_unretained id _dropDelegate;
    BOOL _allowsMultipleSelection;
}

@synthesize collectionViewLayout = _collectionViewLayout;
@synthesize dataSource = _dataSource;
@synthesize dropDelegate = _dropDelegate;
@synthesize allowsMultipleSelection = _allowsMultipleSelection;

- (instancetype)initWithFrame:(CGRect)frame collectionViewLayout:(id)layout
{
    self = [super initWithFrame:frame];
    if (self) {
        _collectionViewLayout = KUI_RETAIN(layout);
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_collectionViewLayout);
    KUI_SUPER_DEALLOC();
}

- (void)reloadData
{
    [self setNeedsLayout];
}

@end

@implementation UIActivityIndicatorView {
    UIActivityIndicatorViewStyle _style;
    BOOL _hidesWhenStopped;
    UIColor *_color;
    BOOL _animating;
}

@synthesize style = _style;
@synthesize hidesWhenStopped = _hidesWhenStopped;
@synthesize color = _color;
@synthesize animating = _animating;

- (instancetype)initWithActivityIndicatorStyle:(UIActivityIndicatorViewStyle)style
{
    CGFloat dim = (style == UIActivityIndicatorViewStyleLarge) ? 37.0 : 20.0;
    self = [super initWithFrame:CGRectMake(0.0, 0.0, dim, dim)];
    if (self) {
        _style = style;
        _hidesWhenStopped = YES;
        self.hidden = YES;
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_color);
    KUI_SUPER_DEALLOC();
}

- (void)startAnimating
{
    _animating = YES;
    self.hidden = NO;
}

- (void)stopAnimating
{
    _animating = NO;
    if (_hidesWhenStopped)
        self.hidden = YES;
}

@end

@implementation UIVisualEffectView {
    UIVisualEffect *_effect;
    UIView *_contentView;
}

@synthesize effect = _effect;
@synthesize contentView = _contentView;

- (instancetype)initWithEffect:(UIVisualEffect *)effect
{
    self = [super initWithFrame:KUI_RECT_ZERO];
    if (self) {
        _effect = KUI_COPY(effect);
        _contentView = [[UIView alloc] initWithFrame:self.bounds];
        _contentView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_contentView];
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_effect);
    KUI_RELEASE(_contentView);
    KUI_SUPER_DEALLOC();
}

@end

/* --- UIViewController --- */

@implementation UIViewController {
    UIView *_view;
    NSString *_title;
    CGSize _preferredContentSize;
    __unsafe_unretained UIViewController *_parentViewController;
    NSMutableArray *_childViewControllers;
    UIViewController *_presentedViewController;
    __unsafe_unretained UIViewController *_presentingViewController;
    BOOL _beingPresented;
    BOOL _beingDismissed;
    NSInteger _modalPresentationStyle;
    NSInteger _modalTransitionStyle;
    UIPopoverPresentationController *_popoverPresentationController;
}

@synthesize title = _title;
@synthesize preferredContentSize = _preferredContentSize;
@synthesize parentViewController = _parentViewController;
@synthesize presentedViewController = _presentedViewController;
@synthesize presentingViewController = _presentingViewController;
@synthesize beingPresented = _beingPresented;
@synthesize beingDismissed = _beingDismissed;
@synthesize modalPresentationStyle = _modalPresentationStyle;
@synthesize modalTransitionStyle = _modalTransitionStyle;

- (instancetype)init
{
    return [self initWithNibName:nil bundle:nil];
}

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil
{
    (void)nibNameOrNil;
    (void)nibBundleOrNil;
    self = [super init];
    if (self) {
        _childViewControllers = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
    NSArray *childSnap = KUI_COPY(_childViewControllers);
    for (UIViewController *child in childSnap) {
        if (child->_parentViewController == self)
            child->_parentViewController = nil;
    }
    KUI_RELEASE(childSnap);
    if (_presentedViewController && _presentedViewController->_presentingViewController == self)
        _presentedViewController->_presentingViewController = nil;
    if (_view && [_view kidoNextResponderController] == self)
        [_view kidoSetNextResponderController:nil];
    KUI_RELEASE(_view);
    KUI_RELEASE(_title);
    KUI_RELEASE(_childViewControllers);
    KUI_RELEASE(_presentedViewController);
    KUI_RELEASE(_popoverPresentationController);
    KUI_SUPER_DEALLOC();
}

- (UIPopoverPresentationController *)popoverPresentationController
{
    if (!_popoverPresentationController)
        _popoverPresentationController = [[UIPopoverPresentationController alloc] init];
    return _popoverPresentationController;
}

- (id)transitionCoordinator { return nil; }

- (UIResponder *)nextResponder
{
    if (_view && _view.superview)
        return _view.superview;
    if (_parentViewController)
        return _parentViewController;
    return [UIApplication sharedApplication];
}

- (BOOL)isViewLoaded { return _view != nil; }
- (UIView *)viewIfLoaded { return _view; }

- (void)loadView
{
    UIView *v = KUI_AUTORELEASE([[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds]);
    self.view = v;
}

- (void)loadViewIfNeeded
{
    if (!_view)
        (void)[self view];
}

- (UIView *)view
{
    if (!_view) {
        [self loadView];
        if (!_view)
            self.view = KUI_AUTORELEASE([[UIView alloc] initWithFrame:KUI_RECT_ZERO]);
        [self viewDidLoad];
    }
    return _view;
}

- (void)setView:(UIView *)view
{
    if (_view == view) return;
    if (_view && [_view kidoNextResponderController] == self)
        [_view kidoSetNextResponderController:nil];
    UIView *old = _view;
    _view = KUI_RETAIN(view);
    [_view kidoSetNextResponderController:self];
    KUI_RELEASE(old);
}

- (UITraitCollection *)traitCollection
{
    return _view ? _view.traitCollection : [UITraitCollection currentTraitCollection];
}

- (void)viewDidLoad {}
- (void)viewWillAppear:(BOOL)animated { (void)animated; }
- (void)viewDidAppear:(BOOL)animated { (void)animated; }
- (void)viewWillDisappear:(BOOL)animated { (void)animated; }
- (void)viewDidDisappear:(BOOL)animated { (void)animated; }
- (void)viewWillLayoutSubviews {}
- (void)viewDidLayoutSubviews {}

- (NSArray *)childViewControllers
{
    NSArray *snap = KUI_COPY(_childViewControllers);
    return KUI_AUTORELEASE(snap);
}

- (BOOL)kuiHasAncestorController:(UIViewController *)candidate
{
    UIViewController *cur = self;
    uint32_t depth = 0u;
    while (cur && depth < kUiMaxTreeDepth) {
        if (cur == candidate) return YES;
        cur = cur->_parentViewController;
        depth++;
    }
    return NO;
}

- (BOOL)kuiHasPresentingAncestor:(UIViewController *)candidate
{
    UIViewController *cur = self;
    uint32_t depth = 0u;
    while (cur && depth < kUiMaxTreeDepth) {
        if (cur == candidate) return YES;
        cur = cur->_presentingViewController;
        depth++;
    }
    return NO;
}

- (void)addChildViewController:(UIViewController *)childController
{
    if (!childController || childController == self) return;
    if ([_childViewControllers indexOfObjectIdenticalTo:childController] != NSNotFound)
        return;
    if ([self kuiHasAncestorController:childController])
        return;
    KUI_HOLD_LOCAL(holdChild, childController);
    if (childController->_parentViewController)
        [childController removeFromParentViewController];
    [childController willMoveToParentViewController:self];
    [_childViewControllers addObject:childController];
    childController->_parentViewController = self;
    KUI_DROP_LOCAL(holdChild);
}

- (void)removeFromParentViewController
{
    UIViewController *parent = _parentViewController;
    if (!parent) return;
    KUI_HOLD_LOCAL(holdSelf, self);
    [parent->_childViewControllers removeObjectIdenticalTo:self];
    _parentViewController = nil;
    [self didMoveToParentViewController:nil];
    KUI_DROP_LOCAL(holdSelf);
}

- (void)willMoveToParentViewController:(UIViewController *)parent { (void)parent; }
- (void)didMoveToParentViewController:(UIViewController *)parent { (void)parent; }

- (void)presentViewController:(UIViewController *)viewControllerToPresent
                     animated:(BOOL)flag
                   completion:(void (^)(void))completion
{
    if (!viewControllerToPresent || viewControllerToPresent == self) return;
    if (viewControllerToPresent->_presentingViewController != nil) return;
    if ([self kuiHasPresentingAncestor:viewControllerToPresent]) return;
    if (_presentedViewController)
        [self dismissViewControllerAnimated:NO completion:nil];
    UIViewController *old = _presentedViewController;
    _presentedViewController = KUI_RETAIN(viewControllerToPresent);
    KUI_RELEASE(old);
    viewControllerToPresent->_presentingViewController = self;
    UIView *pv = viewControllerToPresent.view;
    [viewControllerToPresent viewWillAppear:flag];
    if (_view && pv && pv.superview == nil) {
        pv.frame = _view.bounds;
        [_view addSubview:pv];
    }
    [viewControllerToPresent viewDidAppear:flag];
    if (completion) completion();
}

- (void)dismissViewControllerAnimated:(BOOL)flag completion:(void (^)(void))completion
{
    UIViewController *presented = _presentedViewController;
    if (!presented && _presentingViewController) {
        [_presentingViewController dismissViewControllerAnimated:flag completion:completion];
        return;
    }
    if (!presented) {
        if (completion) completion();
        return;
    }
    KUI_HOLD_LOCAL(holdPres, presented);
    [presented viewWillDisappear:flag];
    if (presented.isViewLoaded)
        [presented.view removeFromSuperview];
    presented->_presentingViewController = nil;
    _presentedViewController = nil;
    KUI_RELEASE(presented);
    [presented viewDidDisappear:flag];
    KUI_DROP_LOCAL(holdPres);
    if (completion) completion();
}

- (NSArray *)preferredFocusEnvironments { return _view ? [NSArray arrayWithObject:_view] : [NSArray array]; }
- (id<UIFocusEnvironment>)parentFocusEnvironment { return _parentViewController; }
- (void)setNeedsFocusUpdate {}
- (void)updateFocusIfNeeded {}

@end
