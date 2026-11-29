/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host ASan+UBSan unit test for automatic isa-swizzling KVO (NSKeyValueObserving.m).
 * Compiles our real NSKeyValueObserving.m logic in a clean host harness so we test
 * our own implementation (not host Apple Foundation's KVO).
 */
#import <Foundation/Foundation.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <pthread.h>
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

@interface NSObject (PDKeyValueObserving)
+ (BOOL)pdAutomaticallyNotifiesObserversForKey:(NSString *)key;
+ (NSSet *)pdKeyPathsForValuesAffectingValueForKey:(NSString *)key;
+ (void)pdSetKeys:(NSArray *)keys triggerChangeNotificationsForDependentKey:(NSString *)dependentKey;
- (void)pdAddObserver:(NSObject *)observer
           forKeyPath:(NSString *)keyPath
              options:(NSKeyValueObservingOptions)options
              context:(void *)context;
- (void)pdRemoveObserver:(NSObject *)observer forKeyPath:(NSString *)keyPath;
- (void)pdRemoveObserver:(NSObject *)observer
              forKeyPath:(NSString *)keyPath
                 context:(void *)context;
- (void)pdObserveValueForKeyPath:(NSString *)keyPath
                        ofObject:(id)object
                          change:(NSDictionary *)change
                         context:(void *)context;
- (void)pdWillChangeValueForKey:(NSString *)key;
- (void)pdDidChangeValueForKey:(NSString *)key;
@end

/* Remap exported names so our real NSKeyValueObserving.m runs side-by-side with
 * host Foundation without colliding with host Foundation's KVO globals/methods. */
#define NSKeyValueChangeKindKey                PDKVOChangeKindKey
#define NSKeyValueChangeNewKey                 PDKVOChangeNewKey
#define NSKeyValueChangeOldKey                 PDKVOChangeOldKey
#define NSKeyValueChangeIndexesKey             PDKVOChangeIndexesKey
#define NSKeyValueChangeNotificationIsPriorKey PDKVOChangeIsPriorKey
#define NSKVOObservation                       PDKVOObservation
#define NSKVOPathBridge                        PDKVOPathBridge
#define NSKeyValueObserving                    PDKeyValueObserving
#define NSKeyValueObserverRegistration         PDKeyValueObserverRegistration
#define addObserver                            pdAddObserver
#define removeObserver                         pdRemoveObserver
#define observeValueForKeyPath                 pdObserveValueForKeyPath
#define willChangeValueForKey                  pdWillChangeValueForKey
#define didChangeValueForKey                   pdDidChangeValueForKey
#define automaticallyNotifiesObserversForKey   pdAutomaticallyNotifiesObserversForKey
#define keyPathsForValuesAffectingValueForKey  pdKeyPathsForValuesAffectingValueForKey
#define setKeys                                pdSetKeys

/* Include the real implementation directly under the test namespace. */
#import "../../darwin/src/Frameworks/Foundation/KVC.subproj/NSKeyValueObserving.m"

#undef setKeys
#undef keyPathsForValuesAffectingValueForKey
#undef automaticallyNotifiesObserversForKey
#undef didChangeValueForKey
#undef willChangeValueForKey
#undef observeValueForKeyPath
#undef removeObserver
#undef addObserver
#undef NSKeyValueObserverRegistration
#undef NSKeyValueObserving
#undef NSKVOPathBridge
#undef NSKVOObservation
#undef NSKeyValueChangeNotificationIsPriorKey
#undef NSKeyValueChangeIndexesKey
#undef NSKeyValueChangeOldKey
#undef NSKeyValueChangeNewKey
#undef NSKeyValueChangeKindKey

@interface KVOChild : NSObject {
    NSString *_label;
}
@property (atomic, copy) NSString *label;
@end

@implementation KVOChild
@synthesize label = _label;
- (void)dealloc {
    [_label release];
    [super dealloc];
}
@end

@interface KVOModel : NSObject {
@public
    NSString *_text;
    BOOL _flag;
    char _ch;
    int _count;
    long _longVal;
    NSInteger _signedIdx;
    NSUInteger _unsignedIdx;
    float _ratio;
    double _fontHeight;
    CGPoint _origin;
    CGSize _extent;
    CGRect _box;
    NSRange _span;
    void *_rawPtr;
    NSAffineTransformStruct _affine;
    NSString *_manualProp;
    NSString *_firstName;
    NSString *_lastName;
    KVOChild *_child;
}
@property (atomic, copy) NSString *text;
@property (nonatomic) BOOL flag;
@property (nonatomic) char ch;
@property (atomic) int count;
@property (nonatomic) long longVal;
@property (nonatomic) NSInteger signedIdx;
@property (nonatomic) NSUInteger unsignedIdx;
@property (nonatomic) float ratio;
@property (nonatomic) double fontHeight;
@property (nonatomic) CGPoint origin;
@property (nonatomic) CGSize extent;
@property (nonatomic) CGRect box;
@property (nonatomic) NSRange span;
@property (nonatomic) void *rawPtr;
@property (nonatomic) NSAffineTransformStruct affine;
@property (nonatomic, copy) NSString *manualProp;
@property (nonatomic, copy) NSString *firstName;
@property (nonatomic, copy) NSString *lastName;
@property (nonatomic, readonly) NSString *fullName;
@property (atomic, retain) KVOChild *child;
@end

@implementation KVOModel
@synthesize text = _text, flag = _flag, ch = _ch, count = _count, longVal = _longVal;
@synthesize signedIdx = _signedIdx, unsignedIdx = _unsignedIdx, ratio = _ratio;
@synthesize fontHeight = _fontHeight, origin = _origin, extent = _extent, box = _box;
@synthesize span = _span, rawPtr = _rawPtr, affine = _affine, manualProp = _manualProp;
@synthesize firstName = _firstName, lastName = _lastName, child = _child;

+ (BOOL)pdAutomaticallyNotifiesObserversForKey:(NSString *)key {
    if ([key isEqualToString:@"manualProp"])
        return NO;
    return [super pdAutomaticallyNotifiesObserversForKey:key];
}

+ (NSSet *)keyPathsForValuesAffectingFullName {
    return [NSSet setWithObjects:@"firstName", @"lastName", nil];
}

- (NSString *)fullName {
    return [NSString stringWithFormat:@"%@ %@", _firstName ?: @"", _lastName ?: @""];
}

- (void)dealloc {
    [_text release];
    [_manualProp release];
    [_firstName release];
    [_lastName release];
    [_child release];
    [super dealloc];
}
@end

@interface KVORecorder : NSObject {
@public
    NSMutableArray *_events;
}
@end

@implementation KVORecorder
- (instancetype)init {
    self = [super init];
    if (self) {
        _events = [[NSMutableArray alloc] init];
    }
    return self;
}
- (void)dealloc {
    [_events release];
    [super dealloc];
}
- (void)pdObserveValueForKeyPath:(NSString *)keyPath
                        ofObject:(id)object
                          change:(NSDictionary *)change
                         context:(void *)context {
    NSMutableDictionary *rec = [NSMutableDictionary dictionary];
    [rec setObject:keyPath forKey:@"keyPath"];
    [rec setObject:[NSValue valueWithPointer:context] forKey:@"context"];
    if (change) {
        [rec setObject:change forKey:@"change"];
    }
    (void)object;
    @synchronized(self) {
        [_events addObject:rec];
    }
}
@end

static int gCtxA = 1;
static int gCtxB = 2;

static void
test_all_setter_types_and_class_hiding(void)
{
    KVOModel *m = [[KVOModel alloc] init];
    KVORecorder *obs = [[KVORecorder alloc] init];
    Class origCls = [KVOModel class];
    assert(object_getClass(m) == origCls);

    NSKeyValueObservingOptions opts = NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld;
    NSArray *keys = [NSArray arrayWithObjects:
        @"text", @"flag", @"ch", @"count", @"longVal", @"signedIdx", @"unsignedIdx",
        @"ratio", @"fontHeight", @"origin", @"extent", @"box", @"span", nil];
    for (NSUInteger i = 0; i < [keys count]; i++) {
        [m pdAddObserver:obs forKeyPath:[keys objectAtIndex:i] options:opts context:&gCtxA];
    }
    /* Raw C pointers are not KVC-boxable on macOS, so observe without Old/New. */
    [m pdAddObserver:obs forKeyPath:@"rawPtr" options:0 context:&gCtxA];

    /* Dynamic subclass isa-swizzled, but -class hides NSKVONotifying_ prefix! */
    Class runtimeCls = object_getClass(m);
    assert(runtimeCls != origCls);
    assert(strncmp(class_getName(runtimeCls), "NSKVONotifying_", 15) == 0);
    assert([m class] == origCls);
    assert([m isKindOfClass:origCls]);
    assert([m isMemberOfClass:origCls]);
    assert(_pdKVOClassHasSwizzledSetter(runtimeCls, @selector(setFontHeight:)));
    assert(_pdKVOClassHasSwizzledSetter(runtimeCls, @selector(setBox:)));

    /* Trigger every typed trampoline directly via property setter */
    m.text = @"12:34";
    m.flag = YES;
    m.ch = '7';
    m.count = -42;
    m.longVal = 123456789L;
    m.signedIdx = -9000;
    m.unsignedIdx = 9001;
    m.ratio = 2.5f;
    m.fontHeight = 64.25;
    m.origin = CGPointMake(12.0, 34.0);
    m.extent = CGSizeMake(100.0, 200.0);
    m.box = CGRectMake(1.0, 2.0, 30.0, 40.0);
    m.span = NSMakeRange(5, 10);
    int sentinel = 99;
    m.rawPtr = &sentinel;

    assert([obs->_events count] == 14);
    NSDictionary *evText = [obs->_events objectAtIndex:0];
    assert([[evText objectForKey:@"keyPath"] isEqualToString:@"text"]);
    assert([[[evText objectForKey:@"change"] objectForKey:PDKVOChangeNewKey] isEqualToString:@"12:34"]);
    assert([[evText objectForKey:@"change"] objectForKey:PDKVOChangeOldKey] == [NSNull null]);

    NSDictionary *evFlag = [obs->_events objectAtIndex:1];
    assert([[[evFlag objectForKey:@"change"] objectForKey:PDKVOChangeNewKey] boolValue] == YES);

    NSDictionary *evFont = [obs->_events objectAtIndex:8];
    assert(fabs([[[evFont objectForKey:@"change"] objectForKey:PDKVOChangeNewKey] doubleValue] - 64.25) < 1e-9);

    NSDictionary *evBox = [obs->_events objectAtIndex:11];
    CGRect gotRect = [[[evBox objectForKey:@"change"] objectForKey:PDKVOChangeNewKey] rectValue];
    assert(fabs(gotRect.origin.x - 1.0) < 1e-9 && fabs(gotRect.size.height - 40.0) < 1e-9);
    assert(m.rawPtr == &sentinel);

    /* Remove all observers -> isa restored back to original class */
    for (NSUInteger i = 0; i < [keys count]; i++) {
        [m pdRemoveObserver:obs forKeyPath:[keys objectAtIndex:i] context:&gCtxA];
    }
    [m pdRemoveObserver:obs forKeyPath:@"rawPtr" context:&gCtxA];
    assert(object_getClass(m) == origCls);
    assert([m class] == origCls);

    /* Post-removal mutations must not notify */
    m.fontHeight = 99.0;
    assert([obs->_events count] == 14);

    [obs release];
    [m release];
}

static void
test_options_contexts_manual_dependent_and_nested(void)
{
    KVOModel *m = [[KVOModel alloc] init];
    KVORecorder *obs = [[KVORecorder alloc] init];
    m.text = @"init";

    /* Initial + Prior + Old + New with distinct contexts */
    [m pdAddObserver:obs
          forKeyPath:@"text"
             options:(NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionPrior |
                      NSKeyValueObservingOptionOld | NSKeyValueObservingOptionNew)
             context:&gCtxA];
    [m pdAddObserver:obs
          forKeyPath:@"text"
             options:NSKeyValueObservingOptionNew
             context:&gCtxB];
    assert([obs->_events count] == 1); /* Initial for ctxA */

    m.text = @"next";
    /* 1 prior (ctxA) + 1 didChange (ctxA) + 1 didChange (ctxB) = 3 more -> total 4 */
    assert([obs->_events count] == 4);
    NSDictionary *priorChange = [[obs->_events objectAtIndex:1] objectForKey:@"change"];
    assert([[priorChange objectForKey:PDKVOChangeIsPriorKey] boolValue] == YES);

    /* Remove ONLY ctxA, verify ctxB still fires */
    [m pdRemoveObserver:obs forKeyPath:@"text" context:&gCtxA];
    m.text = @"after";
    assert([obs->_events count] == 5);
    assert([[[obs->_events objectAtIndex:4] objectForKey:@"context"] pointerValue] == &gCtxB);
    [m pdRemoveObserver:obs forKeyPath:@"text" context:&gCtxB];

    /* Manual property (automaticallyNotifiesObserversForKey == NO) */
    [m pdAddObserver:obs forKeyPath:@"manualProp" options:NSKeyValueObservingOptionNew context:NULL];
    m.manualProp = @"silent";
    assert([obs->_events count] == 5);
    [m pdWillChangeValueForKey:@"manualProp"];
    m.manualProp = @"explicit";
    [m pdDidChangeValueForKey:@"manualProp"];
    assert([obs->_events count] == 6);
    [m pdRemoveObserver:obs forKeyPath:@"manualProp" context:NULL];

    /* Dependent key fullName triggered by firstName / lastName setters */
    [m pdAddObserver:obs forKeyPath:@"fullName" options:NSKeyValueObservingOptionNew context:NULL];
    m.firstName = @"Ada";
    m.lastName = @"Lovelace";
    assert([obs->_events count] == 8);
    assert([[[[obs->_events objectAtIndex:7] objectForKey:@"change"] objectForKey:PDKVOChangeNewKey]
            isEqualToString:@"Ada Lovelace"]);
    [m pdRemoveObserver:obs forKeyPath:@"fullName" context:NULL];

    /* Nested keyPath "child.label" with child mutation and child replacement */
    KVOChild *c1 = [[KVOChild alloc] init];
    c1.label = @"one";
    m.child = c1;
    [c1 release];

    [m pdAddObserver:obs
          forKeyPath:@"child.label"
             options:(NSKeyValueObservingOptionOld | NSKeyValueObservingOptionNew)
             context:NULL];
    m.child.label = @"two";
    assert([obs->_events count] == 9);
    assert([[[[obs->_events objectAtIndex:8] objectForKey:@"change"] objectForKey:PDKVOChangeNewKey]
            isEqualToString:@"two"]);

    KVOChild *c2 = [[KVOChild alloc] init];
    c2.label = @"three";
    m.child = c2;
    [c2 release];
    assert([obs->_events count] == 10);
    assert([[[[obs->_events objectAtIndex:9] objectForKey:@"change"] objectForKey:PDKVOChangeNewKey]
            isEqualToString:@"three"]);

    m.child.label = @"four";
    assert([obs->_events count] == 11);
    assert([[[[obs->_events objectAtIndex:10] objectForKey:@"change"] objectForKey:PDKVOChangeNewKey]
            isEqualToString:@"four"]);

    /* Verify dealloc while still observed cleans up side table safely without leak/crash */
    [m release];
    [obs release];
}

typedef struct {
    int tid;
} thread_arg_t;

static void *
kvo_stress_worker(void *arg)
{
    thread_arg_t *ta = (thread_arg_t *)arg;
    @autoreleasepool {
        for (int i = 0; i < 100; i++) {
            KVOModel *m = [[KVOModel alloc] init];
            KVORecorder *obs = [[KVORecorder alloc] init];
            [m pdAddObserver:obs forKeyPath:@"count" options:NSKeyValueObservingOptionNew context:NULL];
            [m pdAddObserver:obs forKeyPath:@"fontHeight" options:NSKeyValueObservingOptionNew context:NULL];
            m.count = ta->tid * 1000 + i;
            m.fontHeight = (double)i * 1.5;
            assert([obs->_events count] == 2);
            [m pdRemoveObserver:obs forKeyPath:@"count" context:NULL];
            [m pdRemoveObserver:obs forKeyPath:@"fontHeight" context:NULL];
            [obs release];
            [m release];
        }
    }
    return NULL;
}

static void
test_multithreaded_kvo(void)
{
    pthread_t th[4];
    thread_arg_t args[4];
    for (int i = 0; i < 4; i++) {
        args[i].tid = i;
        assert(pthread_create(&th[i], NULL, kvo_stress_worker, &args[i]) == 0);
    }
    for (int i = 0; i < 4; i++) {
        assert(pthread_join(th[i], NULL) == 0);
    }
}

static BOOL gVictimFired = NO;
static BOOL gVictimDeallocd = NO;

@interface KVOVictimObserver : NSObject
@end

@implementation KVOVictimObserver
- (void)pdObserveValueForKeyPath:(NSString *)keyPath
                        ofObject:(id)object
                          change:(NSDictionary *)change
                         context:(void *)context {
    (void)keyPath; (void)object; (void)change; (void)context;
    gVictimFired = YES;
}
- (void)dealloc {
    gVictimDeallocd = YES;
    [super dealloc];
}
@end

@interface KVOReentrantRemover : NSObject {
@public
    KVOVictimObserver *_victim;
    int _fired;
}
@end

@implementation KVOReentrantRemover
- (void)pdObserveValueForKeyPath:(NSString *)keyPath
                        ofObject:(id)object
                          change:(NSDictionary *)change
                         context:(void *)context {
    (void)change; (void)context;
    _fired++;
    if (_victim != nil) {
        [object pdRemoveObserver:_victim forKeyPath:keyPath context:NULL];
        [_victim release];
        _victim = nil;
    }
}
@end

static int gDeallocCount = 0;

@interface KVODeallocTrack : KVOModel
@end

@implementation KVODeallocTrack
- (void)dealloc {
    gDeallocCount++;
    [super dealloc];
}
@end

static void
test_reentrant_removal_nested_old_and_affine(void)
{
    /* 1. Re-entrant Observer A removes and frees Observer B during didChangeValueForKey: */
    gVictimFired = NO;
    gVictimDeallocd = NO;
    KVOModel *m = [[KVOModel alloc] init];
    KVOReentrantRemover *obsA = [[KVOReentrantRemover alloc] init];
    KVOVictimObserver *obsB = [[KVOVictimObserver alloc] init];
    obsA->_victim = obsB; /* owns the sole +1 ref to obsB */

    [m pdAddObserver:obsA forKeyPath:@"text" options:NSKeyValueObservingOptionNew context:NULL];
    [m pdAddObserver:obsB forKeyPath:@"text" options:NSKeyValueObservingOptionNew context:NULL];
    m.text = @"boom";
    assert(obsA->_fired == 1);
    assert(gVictimDeallocd == YES);
    assert(gVictimFired == NO);
    [m pdRemoveObserver:obsA forKeyPath:@"text" context:NULL];
    [obsA release];

    /* 2. Nested willChange/didChange LIFO OptionOld stack without double-release */
    KVORecorder *rec = [[KVORecorder alloc] init];
    m.text = @"v0";
    [m pdAddObserver:rec
          forKeyPath:@"text"
             options:(NSKeyValueObservingOptionOld | NSKeyValueObservingOptionNew)
             context:NULL];
    [m pdWillChangeValueForKey:@"text"]; /* pushes "v0" */
    [m pdWillChangeValueForKey:@"text"]; /* pushes "v0" */
    [m->_text release];
    m->_text = [@"v1" copy];
    [m pdDidChangeValueForKey:@"text"];  /* pops inner "v0", sees new "v1" */
    [m->_text release];
    m->_text = [@"v2" copy];
    [m pdDidChangeValueForKey:@"text"];  /* pops outer "v0", sees new "v2" */
    assert([rec->_events count] == 2);
    assert([[[[rec->_events objectAtIndex:0] objectForKey:@"change"] objectForKey:PDKVOChangeOldKey]
            isEqualToString:@"v0"]);
    assert([[[[rec->_events objectAtIndex:0] objectForKey:@"change"] objectForKey:PDKVOChangeNewKey]
            isEqualToString:@"v1"]);
    assert([[[[rec->_events objectAtIndex:1] objectForKey:@"change"] objectForKey:PDKVOChangeOldKey]
            isEqualToString:@"v0"]);
    assert([[[[rec->_events objectAtIndex:1] objectForKey:@"change"] objectForKey:PDKVOChangeNewKey]
            isEqualToString:@"v2"]);
    [m pdRemoveObserver:rec forKeyPath:@"text" context:NULL];

    /* 3. NSAffineTransformStruct ({?=dddddd}) setter swizzling */
    [m pdAddObserver:rec forKeyPath:@"affine" options:0 context:NULL];
    NSAffineTransformStruct at = { 1.0, 2.0, 3.0, 4.0, 5.0, 6.0 };
    m.affine = at;
    assert([rec->_events count] == 3);
    assert(fabs(m.affine.m11 - 1.0) < 1e-9 && fabs(m.affine.tY - 6.0) < 1e-9);
    [m pdRemoveObserver:rec forKeyPath:@"affine" context:NULL];
    [m release];

    /* 4. Dynamic subclass layered on top of NSKVONotifying_<Class> (setter + dealloc) */
    gDeallocCount = 0;
    KVODeallocTrack *subObj = [[KVODeallocTrack alloc] init];
    [subObj pdAddObserver:rec forKeyPath:@"count" options:NSKeyValueObservingOptionNew context:NULL];
    Class kvoCls = object_getClass(subObj);
    Class extraSub = objc_allocateClassPair(kvoCls, "TestExtraSubOverKVO", 0);
    assert(extraSub != Nil);
    objc_registerClassPair(extraSub);
    object_setClass(subObj, extraSub);
    subObj.count = 777;
    assert(subObj.count == 777);
    assert([rec->_events count] == 4);
    assert([subObj class] == [KVODeallocTrack class]);
    [subObj release];
    assert(gDeallocCount == 1);

    [rec release];
}

typedef struct {
    KVOModel *shared;
    int role;
} shared_hammer_t;

static void *
kvo_shared_hammer(void *arg)
{
    shared_hammer_t *sh = (shared_hammer_t *)arg;
    KVOModel *m = sh->shared;
    @autoreleasepool {
        if (sh->role < 2) {
            for (int i = 0; i < 200; i++) {
                KVORecorder *obs = [[KVORecorder alloc] init];
                [m pdAddObserver:obs
                      forKeyPath:@"count"
                         options:(NSKeyValueObservingOptionOld | NSKeyValueObservingOptionNew |
                                  NSKeyValueObservingOptionPrior)
                         context:NULL];
                [m pdAddObserver:obs
                      forKeyPath:@"child.label"
                         options:(NSKeyValueObservingOptionOld | NSKeyValueObservingOptionNew)
                         context:NULL];
                [m pdRemoveObserver:obs forKeyPath:@"child.label" context:NULL];
                [m pdRemoveObserver:obs forKeyPath:@"count" context:NULL];
                [obs release];
            }
        } else {
            for (int i = 0; i < 200; i++) {
                m.count = sh->role * 1000 + i;
                KVOChild *c = [[KVOChild alloc] init];
                c.label = [NSString stringWithFormat:@"lbl-%d-%d", sh->role, i];
                m.child = c;
                c.label = [NSString stringWithFormat:@"mut-%d-%d", sh->role, i];
                [c release];
            }
        }
    }
    return NULL;
}

static void
test_concurrent_shared_object_hammer(void)
{
    KVOModel *shared = [[KVOModel alloc] init];
    KVOChild *initChild = [[KVOChild alloc] init];
    initChild.label = @"seed";
    shared.child = initChild;
    [initChild release];

    pthread_t th[4];
    shared_hammer_t args[4];
    for (int i = 0; i < 4; i++) {
        args[i].shared = shared;
        args[i].role = i;
        assert(pthread_create(&th[i], NULL, kvo_shared_hammer, &args[i]) == 0);
    }
    for (int i = 0; i < 4; i++) {
        assert(pthread_join(th[i], NULL) == 0);
    }
    assert(object_getClass(shared) == [KVOModel class]);
    [shared release];
}

int
main(void)
{
    @autoreleasepool {
        test_all_setter_types_and_class_hiding();
        test_options_contexts_manual_dependent_and_nested();
        test_reentrant_removal_nested_old_and_affine();
        test_multithreaded_kvo();
        test_concurrent_shared_object_hammer();
    }
    printf("t_kvo_swizzle: PASS\n");
    return 0;
}
