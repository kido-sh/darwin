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
}

@synthesize window = _window;
@synthesize responder = _responder;
@synthesize key = _key;
@synthesize phase = _phase;
@synthesize type = _type;
@synthesize timestamp = _timestamp;
@synthesize force = _force;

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

/* --- UIResponder --- */

@implementation UIResponder {
    BOOL _isFirstResponder;
}

- (void)dealloc
{
    if (_isFirstResponder) {
        _isFirstResponder = NO;
        [[UIApplication sharedApplication] kidoClearResponderIfMatches:self];
    }
    [UIFocusSystem kidoClearFocusedItemIfMatches:self];
    KUI_SUPER_DEALLOC();
}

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
    UIEdgeInsets _safeAreaInsets;
    UITraitCollection *_traitCollection;
    __unsafe_unretained UIView *_superview;
    NSMutableArray *_subviews;
    __unsafe_unretained UIWindow *_window;
    __unsafe_unretained UIViewController *_viewController;
    NSMutableArray *_gestureRecognizers;
    NSMutableArray *_interactions;
    NSString *_accessibilityLabel;
    NSString *_accessibilityIdentifier;
    UIAccessibilityTraits _accessibilityTraits;
    BOOL _isAccessibilityElement;
    BOOL _needsLayout;
}

@synthesize layer = _layer;
@synthesize transform = _transform;
@synthesize autoresizingMask = _autoresizingMask;
@synthesize translatesAutoresizingMaskIntoConstraints = _translatesAutoresizingMaskIntoConstraints;
@synthesize contentMode = _contentMode;
@synthesize userInteractionEnabled = _userInteractionEnabled;
@synthesize tag = _tag;
@synthesize layoutMargins = _layoutMargins;
@synthesize safeAreaInsets = _safeAreaInsets;
@synthesize superview = _superview;
@synthesize window = _window;
@synthesize accessibilityLabel = _accessibilityLabel;
@synthesize accessibilityIdentifier = _accessibilityIdentifier;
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
        _safeAreaInsets = UIEdgeInsetsZero;
        _traitCollection = KUI_COPY([UITraitCollection currentTraitCollection]);
        _subviews = [[NSMutableArray alloc] init];
        _gestureRecognizers = [[NSMutableArray alloc] init];
        _interactions = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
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
    KUI_RELEASE(_traitCollection);
    KUI_RELEASE(_subviews);
    KUI_RELEASE(_gestureRecognizers);
    KUI_RELEASE(_interactions);
    KUI_RELEASE(_accessibilityLabel);
    KUI_RELEASE(_accessibilityIdentifier);
    KUI_SUPER_DEALLOC();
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
        [self layoutSubviews];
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

- (void)layoutSubviews {}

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

+ (void)performWithoutAnimation:(void (^)(void))actionsWithoutAnimation
{
    if (actionsWithoutAnimation) actionsWithoutAnimation();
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
    if ([_layer isKindOfClass:[CAIOSurfaceLayer class]])
        return (CAIOSurfaceLayer *)_layer;
    return nil;
}

- (CAIOSurfaceLayer *)kidoFindIOSurfaceLayer
{
    return [self kidoFindIOSurfaceLayerDepth:0u];
}

- (void)kidoRenderIntoCGContext:(CGContextRef)ctx depth:(uint32_t)depth
{
    if (!ctx || depth >= kUiMaxTreeDepth || self.isHidden || self.alpha < 0.01) return;
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (cg->ctxSaveGState) cg->ctxSaveGState(ctx);
    CGRect b = self.bounds;
    if (_backgroundColor && cg->ctxSetRGBFill && cg->ctxFillRect) {
        CGFloat r = 0, g = 0, bl = 0, a = 1;
        [_backgroundColor getRed:&r green:&g blue:&bl alpha:&a];
        if (a > 0.001) {
            cg->ctxSetRGBFill(ctx, r, g, bl, a * self.alpha);
            cg->ctxFillRect(ctx, b);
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

@end

@implementation UIImageView {
    UIImage *_image;
    BOOL _highlighted;
}

@synthesize image = _image;
@synthesize highlighted = _highlighted;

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
}

@synthesize titleLabel = _titleLabel;
@synthesize enabled = _enabled;
@synthesize selected = _selected;
@synthesize highlighted = _highlighted;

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
    KUI_SUPER_DEALLOC();
}

- (void)setTitle:(NSString *)title forState:(UIControlState)state
{
    NSNumber *k = @(state);
    if (title) _titles[k] = KUI_AUTORELEASE(KUI_COPY(title));
    else [_titles removeObjectForKey:k];
    if (state == UIControlStateNormal)
        _titleLabel.text = title;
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
}

@synthesize collectionViewLayout = _collectionViewLayout;
@synthesize dataSource = _dataSource;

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
    NSInteger _modalPresentationStyle;
}

@synthesize title = _title;
@synthesize preferredContentSize = _preferredContentSize;
@synthesize parentViewController = _parentViewController;
@synthesize presentedViewController = _presentedViewController;
@synthesize presentingViewController = _presentingViewController;
@synthesize modalPresentationStyle = _modalPresentationStyle;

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
    KUI_SUPER_DEALLOC();
}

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
