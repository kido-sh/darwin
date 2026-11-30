// NSLayoutConstraint.m - Auto Layout constraints, kept as data
// Copyright (c) 2026 The PureDarwin Project, SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause

// a new constant asks the holding view to lay out again through _pdLayoutConstraints, which AppKit adds
#import <Foundation/NSLayoutConstraint.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSCoder.h>
#import <Foundation/NSString.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSValue.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>

@interface NSObject (NSLayoutConstraintOwner)
- (void)_pdLayoutConstraints;
- (void)setNeedsLayout;
- (void)kidoLayoutConstraintDidActivate:(NSLayoutConstraint *)constraint;
- (void)kidoLayoutConstraintDidDeactivate:(NSLayoutConstraint *)constraint;
@end

#define KFND_LA_EXPORT __attribute__((visibility("default")))

KFND_LA_EXPORT
@interface NSLayoutAnchor : NSObject {
    id _item;
    NSLayoutAttribute _attribute;
}
- (instancetype)initWithKidoItem:(id)item attribute:(NSLayoutAttribute)attribute;
@property (readonly, assign) id kidoItem;
@property (readonly) NSLayoutAttribute kidoAttribute;
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor;
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c;
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)anchor;
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c;
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)anchor;
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c;
@end

KFND_LA_EXPORT
@interface NSLayoutXAxisAnchor : NSLayoutAnchor
@end

KFND_LA_EXPORT
@interface NSLayoutYAxisAnchor : NSLayoutAnchor
@end

KFND_LA_EXPORT
@interface NSLayoutDimension : NSLayoutAnchor
- (NSLayoutConstraint *)constraintEqualToConstant:(CGFloat)c;
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToConstant:(CGFloat)c;
- (NSLayoutConstraint *)constraintLessThanOrEqualToConstant:(CGFloat)c;
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m;
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m constant:(CGFloat)c;
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m;
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m constant:(CGFloat)c;
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m;
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m constant:(CGFloat)c;
@end

static pthread_mutex_t gFndConstraintLock = PTHREAD_MUTEX_INITIALIZER;
static void **gFndLiveConstraints = NULL;
static size_t gFndLiveCount = 0u;
static size_t gFndLiveCap = 0u;

static void fnd_register_constraint(NSLayoutConstraint *c) {
    if (!c) return;
    pthread_mutex_lock(&gFndConstraintLock);
    if (gFndLiveCount == gFndLiveCap) {
        size_t ncap = gFndLiveCap ? (gFndLiveCap * 2u) : 32u;
        void **arr = (void **)realloc(gFndLiveConstraints, ncap * sizeof(void *));
        if (arr) {
            gFndLiveConstraints = arr;
            gFndLiveCap = ncap;
        }
    }
    if (gFndLiveCount < gFndLiveCap) {
        gFndLiveConstraints[gFndLiveCount++] = (void *)c;
    }
    pthread_mutex_unlock(&gFndConstraintLock);
}

static void fnd_unregister_constraint(NSLayoutConstraint *c) {
    if (!c) return;
    pthread_mutex_lock(&gFndConstraintLock);
    for (size_t i = 0u; i < gFndLiveCount; i++) {
        if (gFndLiveConstraints[i] == (void *)c) {
            gFndLiveConstraints[i] = gFndLiveConstraints[gFndLiveCount - 1u];
            gFndLiveCount--;
            break;
        }
    }
    pthread_mutex_unlock(&gFndConstraintLock);
}

@implementation NSLayoutConstraint

@synthesize firstItem = _firstItem, secondItem = _secondItem, firstAttribute = _firstAttribute;
@synthesize secondAttribute = _secondAttribute, relation = _relation, multiplier = _multiplier;
@synthesize priority = _priority, shouldBeArchived = _shouldBeArchived;

+ (void)kidoDetachLayoutItem:(id)item {
    if (!item) return;
    pthread_mutex_lock(&gFndConstraintLock);
    for (size_t i = 0u; i < gFndLiveCount; i++) {
        NSLayoutConstraint *c = (NSLayoutConstraint *)gFndLiveConstraints[i];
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
        if (matched) {
            c->_active = NO;
        }
    }
    pthread_mutex_unlock(&gFndConstraintLock);
}

- (BOOL)isActive {
    return _active;
}

- (void)setActive:(BOOL)active {
    if (_active == active)
        return;
    _active = active;
    if (active) {
        if ([_firstItem respondsToSelector:@selector(kidoLayoutConstraintDidActivate:)]) {
            [_firstItem kidoLayoutConstraintDidActivate:self];
        } else if ([_secondItem respondsToSelector:@selector(kidoLayoutConstraintDidActivate:)]) {
            [_secondItem kidoLayoutConstraintDidActivate:self];
        }
    } else {
        id target = _owner ?: _firstItem ?: _secondItem;
        if ([target respondsToSelector:@selector(kidoLayoutConstraintDidDeactivate:)]) {
            [target kidoLayoutConstraintDidDeactivate:self];
        } else if ([_firstItem respondsToSelector:@selector(kidoLayoutConstraintDidDeactivate:)]) {
            [_firstItem kidoLayoutConstraintDidDeactivate:self];
        }
    }
}

- (CGFloat)constant {
    return _constant;
}

+ (instancetype)constraintWithItem:(id)view1 attribute:(NSLayoutAttribute)attr1 relatedBy:(NSLayoutRelation)relation
                            toItem:(id)view2 attribute:(NSLayoutAttribute)attr2 multiplier:(CGFloat)multiplier
                          constant:(CGFloat)c {
    NSLayoutConstraint *result = [[[self alloc] init] autorelease];

    result->_firstItem = view1;
    result->_firstAttribute = attr1;
    result->_relation = relation;
    result->_secondItem = view2;
    result->_secondAttribute = attr2;
    result->_multiplier = multiplier;
    result->_constant = c;
    return result;
}

+ (void)activateConstraints:(NSArray *)constraints {
    for (id constraint in constraints) {
        if ([constraint respondsToSelector:@selector(setActive:)])
            [(NSLayoutConstraint *)constraint setActive:YES];
    }
}

+ (void)deactivateConstraints:(NSArray *)constraints {
    for (id constraint in constraints) {
        if ([constraint respondsToSelector:@selector(setActive:)])
            [(NSLayoutConstraint *)constraint setActive:NO];
    }
}

- (instancetype)init {
    if ((self = [super init]) != nil) {
        _multiplier = 1;
        _priority = 1000;
        _shouldBeArchived = YES;
        fnd_register_constraint(self);
    }
    return self;
}

// the keys ibtool archives, newer files carry the V2 forms
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [self init]) == nil)
        return nil;
    _firstItem = [coder decodeObjectForKey:@"NSFirstItem"];
    _secondItem = [coder decodeObjectForKey:@"NSSecondItem"];
    _firstAttribute = [coder containsValueForKey:@"NSFirstAttributeV2"] ? [coder decodeIntegerForKey:@"NSFirstAttributeV2"]
                                                                        : [coder decodeIntegerForKey:@"NSFirstAttribute"];
    _secondAttribute = [coder containsValueForKey:@"NSSecondAttributeV2"] ? [coder decodeIntegerForKey:@"NSSecondAttributeV2"]
                                                                          : [coder decodeIntegerForKey:@"NSSecondAttribute"];
    _relation = [coder decodeIntegerForKey:@"NSRelation"];
    if ([coder containsValueForKey:@"NSMultiplier"])
        _multiplier = [coder decodeDoubleForKey:@"NSMultiplier"];
    if (_multiplier == 0.0)
        _multiplier = 1.0;
    _constant = [coder containsValueForKey:@"NSConstantV2"] ? [coder decodeDoubleForKey:@"NSConstantV2"]
                                                            : [coder decodeDoubleForKey:@"NSConstant"];
    if ([coder containsValueForKey:@"NSPriority"]) {
        float pri = [coder decodeFloatForKey:@"NSPriority"];
        _priority = (pri > 0.0f) ? pri : (float)[coder decodeIntegerForKey:@"NSPriority"];
    }
    _identifier = [[coder decodeObjectForKey:@"NSLayoutIdentifier"] copy];
    _active = YES;
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    if (coder == nil)
        return;
    [coder encodeInteger:_firstAttribute forKey:@"NSFirstAttribute"];
    [coder encodeInteger:_secondAttribute forKey:@"NSSecondAttribute"];
    [coder encodeInteger:_relation forKey:@"NSRelation"];
    [coder encodeDouble:(double)_multiplier forKey:@"NSMultiplier"];
    [coder encodeDouble:(double)_constant forKey:@"NSConstant"];
    [coder encodeFloat:(float)_priority forKey:@"NSPriority"];
}

- (void)dealloc {
    fnd_unregister_constraint(self);
    [_identifier release];
    [super dealloc];
}

- (NSString *)identifier {
    return _identifier;
}

// a new constant lays out the owner's subviews at once, there is no deferred layout pass
- (void)setConstant:(CGFloat)constant {
    if (constant == _constant)
        return;
    _constant = constant;
    if ([_owner respondsToSelector:@selector(_pdLayoutConstraints)])
        [_owner _pdLayoutConstraints];
    else if ([_owner respondsToSelector:@selector(setNeedsLayout)])
        [_owner setNeedsLayout];
}

- (void)_setOwner:(id)owner {
    _owner = owner;
}

- (void)setIdentifier:(NSString *)identifier {
    NSString *old = _identifier;

    _identifier = [identifier copy];
    [old release];
}

// changes take effect at once, there is nothing to animate
- (id)animator {
    return self;
}

@end

@implementation NSLayoutAnchor

@synthesize kidoItem = _item;
@synthesize kidoAttribute = _attribute;

- (instancetype)initWithKidoItem:(id)item attribute:(NSLayoutAttribute)attribute {
    if ((self = [super init]) != nil) {
        _item = item;
        _attribute = attribute;
    }
    return self;
}

- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor {
    return [self constraintEqualToAnchor:anchor constant:0.0];
}

- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c {
    return [NSLayoutConstraint constraintWithItem:_item
                                        attribute:_attribute
                                        relatedBy:NSLayoutRelationEqual
                                           toItem:anchor ? anchor->_item : nil
                                        attribute:anchor ? anchor->_attribute : NSLayoutAttributeNotAnAttribute
                                       multiplier:1.0
                                         constant:c];
}

- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)anchor {
    return [self constraintGreaterThanOrEqualToAnchor:anchor constant:0.0];
}

- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c {
    return [NSLayoutConstraint constraintWithItem:_item
                                        attribute:_attribute
                                        relatedBy:NSLayoutRelationGreaterThanOrEqual
                                           toItem:anchor ? anchor->_item : nil
                                        attribute:anchor ? anchor->_attribute : NSLayoutAttributeNotAnAttribute
                                       multiplier:1.0
                                         constant:c];
}

- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)anchor {
    return [self constraintLessThanOrEqualToAnchor:anchor constant:0.0];
}

- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)c {
    return [NSLayoutConstraint constraintWithItem:_item
                                        attribute:_attribute
                                        relatedBy:NSLayoutRelationLessThanOrEqual
                                           toItem:anchor ? anchor->_item : nil
                                        attribute:anchor ? anchor->_attribute : NSLayoutAttributeNotAnAttribute
                                       multiplier:1.0
                                         constant:c];
}

@end

@implementation NSLayoutXAxisAnchor
@end

@implementation NSLayoutYAxisAnchor
@end

@implementation NSLayoutDimension

- (NSLayoutConstraint *)constraintEqualToConstant:(CGFloat)c {
    return [NSLayoutConstraint constraintWithItem:_item
                                        attribute:_attribute
                                        relatedBy:NSLayoutRelationEqual
                                           toItem:nil
                                        attribute:NSLayoutAttributeNotAnAttribute
                                       multiplier:1.0
                                         constant:c];
}

- (NSLayoutConstraint *)constraintGreaterThanOrEqualToConstant:(CGFloat)c {
    return [NSLayoutConstraint constraintWithItem:_item
                                        attribute:_attribute
                                        relatedBy:NSLayoutRelationGreaterThanOrEqual
                                           toItem:nil
                                        attribute:NSLayoutAttributeNotAnAttribute
                                       multiplier:1.0
                                         constant:c];
}

- (NSLayoutConstraint *)constraintLessThanOrEqualToConstant:(CGFloat)c {
    return [NSLayoutConstraint constraintWithItem:_item
                                        attribute:_attribute
                                        relatedBy:NSLayoutRelationLessThanOrEqual
                                           toItem:nil
                                        attribute:NSLayoutAttributeNotAnAttribute
                                       multiplier:1.0
                                         constant:c];
}

- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m {
    return [self constraintEqualToAnchor:anchor multiplier:m constant:0.0];
}

- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m constant:(CGFloat)c {
    return [NSLayoutConstraint constraintWithItem:_item
                                        attribute:_attribute
                                        relatedBy:NSLayoutRelationEqual
                                           toItem:anchor ? anchor->_item : nil
                                        attribute:anchor ? anchor->_attribute : NSLayoutAttributeNotAnAttribute
                                       multiplier:m
                                         constant:c];
}

- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m {
    return [self constraintGreaterThanOrEqualToAnchor:anchor multiplier:m constant:0.0];
}

- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m constant:(CGFloat)c {
    return [NSLayoutConstraint constraintWithItem:_item
                                        attribute:_attribute
                                        relatedBy:NSLayoutRelationGreaterThanOrEqual
                                           toItem:anchor ? anchor->_item : nil
                                        attribute:anchor ? anchor->_attribute : NSLayoutAttributeNotAnAttribute
                                       multiplier:m
                                         constant:c];
}

- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m {
    return [self constraintLessThanOrEqualToAnchor:anchor multiplier:m constant:0.0];
}

- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutDimension *)anchor multiplier:(CGFloat)m constant:(CGFloat)c {
    return [NSLayoutConstraint constraintWithItem:_item
                                        attribute:_attribute
                                        relatedBy:NSLayoutRelationLessThanOrEqual
                                           toItem:anchor ? anchor->_item : nil
                                        attribute:anchor ? anchor->_attribute : NSLayoutAttributeNotAnAttribute
                                       multiplier:m
                                         constant:c];
}

@end
