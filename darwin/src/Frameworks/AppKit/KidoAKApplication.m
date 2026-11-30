/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room NSApplication main event loop over SkyLight/Yozora + NSRunLoop.
 */
#import "KidoAppKitInternal.h"
#import "KidoAKNib.h"

#include <CoreFoundation/CoreFoundation.h>
#include <math.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>

enum {
    kAkPollSliceMs    = 2,
    kAkMaxDrainIters  = 32,
};

NSApplication *NSApp = nil;
static volatile sig_atomic_t gAkSigStop = 0;

static void kak_on_signal(int sig)
{
    (void)sig;
    gAkSigStop = 1;
}

@implementation NSApplication {
    __unsafe_unretained id<NSApplicationDelegate> _delegate;
    NSMenu *_mainMenu;
    NSMutableArray *_windowRefs; /* Non-retaining NSValue(pointer) list so unclosed windows do not leak */
    NSMutableArray *_eventQueue;
    __unsafe_unretained NSWindow *_keyWindow;
    __unsafe_unretained NSWindow *_mainWindow;
    NSAppearance *_appearance;
    NSImage *_applicationIconImage;
    NSApplicationActivationPolicy _activationPolicy;
    BOOL _running;
    BOOL _active;
    BOOL _didFinishLaunching;
    uint64_t _boundClientGen;
    BOOL _frameDoneWoke;
}

@synthesize delegate = _delegate;
@synthesize keyWindow = _keyWindow;
@synthesize mainWindow = _mainWindow;
@synthesize running = _running;
@synthesize active = _active;
@synthesize appearance = _appearance;

+ (NSApplication *)sharedApplication
{
    if (!NSApp) {
        NSApp = [[NSApplication alloc] init];
        [KidoAKMetalHost installHooksOnce];
    }
    return NSApp;
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _windowRefs = [[NSMutableArray alloc] init];
        _eventQueue = [[NSMutableArray alloc] init];
        _appearance = KAK_RETAIN([NSAppearance currentAppearance]);
        _activationPolicy = NSApplicationActivationPolicyRegular;
        NSString *pname = [[NSProcessInfo processInfo] processName];
        if (pname.length > 0u)
            KidoSkyLightSetAppID(pname.UTF8String);
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_mainMenu);
    KAK_RELEASE(_windowRefs);
    KAK_RELEASE(_eventQueue);
    KAK_RELEASE(_appearance);
    KAK_RELEASE(_applicationIconImage);
    KAK_SUPER_DEALLOC();
}

- (NSAppearance *)effectiveAppearance
{
    return _appearance ?: [NSAppearance currentAppearance];
}

- (NSImage *)applicationIconImage
{
    if (!_applicationIconImage)
        _applicationIconImage = [[NSImage alloc] initWithSize:NSMakeSize(64.0, 64.0)];
    return _applicationIconImage;
}

- (void)setApplicationIconImage:(NSImage *)image
{
    if (_applicationIconImage != image) {
        NSImage *next = KAK_RETAIN(image);
        NSImage *old = _applicationIconImage;
        _applicationIconImage = next;
        KAK_RELEASE(old);
    }
}

- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)policy
{
    _activationPolicy = policy;
    return YES;
}

- (NSApplicationActivationPolicy)activationPolicy { return _activationPolicy; }

- (void)activate
{
    [self activateIgnoringOtherApps:YES];
}

- (void)activateIgnoringOtherApps:(BOOL)flag
{
    (void)flag;
    _active = YES;
}

- (NSArray *)windows
{
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:_windowRefs.count];
    for (NSValue *v in _windowRefs) {
        NSWindow *w = (__bridge NSWindow *)[v pointerValue];
        if (w) [out addObject:w];
    }
    return out;
}

- (NSMenu *)mainMenu { return _mainMenu; }

- (void)setMainMenu:(NSMenu *)mainMenu
{
    if (_mainMenu == mainMenu) return;
    KAK_RELEASE(_mainMenu);
    _mainMenu = KAK_RETAIN(mainMenu);
    for (NSWindow *w in [self windows]) {
        uint32_t yzWinID = [w kidoYozoraWindowID];
        if (yzWinID != 0u)
            [self kidoSyncMainMenuToWindow:yzWinID];
    }
}

- (void)kidoSyncMainMenuToWindow:(uint32_t)yzWinID
{
    if (!_mainMenu || yzWinID == 0u) return;
    [_mainMenu kidoSyncToYozoraWindow:yzWinID];
}

- (void)kidoHandleMenuInvoke:(uint32_t)itemID forYozoraWindow:(uint32_t)yzWinID
{
    if ([[NSStatusBar systemStatusBar] kidoHandleMenuInvoke:itemID forYozoraWindow:yzWinID]) {
        [self updateWindows];
        return;
    }
    if (_mainMenu && [_mainMenu kidoInvokeItemID:itemID])
        [self updateWindows];
}

- (void)kidoRegisterWindow:(NSWindow *)win
{
    if (!win) return;
    NSValue *ref = [NSValue valueWithPointer:(__bridge const void *)win];
    if (![_windowRefs containsObject:ref])
        [_windowRefs addObject:ref];
}

- (void)kidoUnregisterWindow:(NSWindow *)win
{
    if (!win) return;
    if (_keyWindow == win) _keyWindow = nil;
    if (_mainWindow == win) _mainWindow = nil;
    NSValue *ref = [NSValue valueWithPointer:(__bridge const void *)win];
    [_windowRefs removeObject:ref];
    if (_windowRefs.count == 0u && _running) {
        BOOL shouldTerm = NO;
        if (_delegate && [_delegate respondsToSelector:@selector(applicationShouldTerminateAfterLastWindowClosed:)])
            shouldTerm = [_delegate applicationShouldTerminateAfterLastWindowClosed:self];
        if (shouldTerm)
            [self stop:nil];
    }
}

- (void)kidoSetKeyWindow:(NSWindow *)win
{
    if (_keyWindow == win) return;
    [_keyWindow kidoSetKeyWindowFlag:NO];
    _keyWindow = win;
    _mainWindow = win;
    [_keyWindow kidoSetKeyWindowFlag:YES];
}

- (NSWindow *)kidoWindowForYozoraID:(uint32_t)yzWinID allowFallback:(BOOL)allowFallback
{
    NSArray *snap = [self windows];
    if (yzWinID != 0u) {
        for (NSWindow *w in snap) {
            if ([w kidoYozoraWindowID] == yzWinID)
                return w;
        }
        if (!allowFallback)
            return nil;
    }
    if (!allowFallback)
        return nil;
    return _keyWindow ?: (snap.count > 0u ? snap[0] : nil);
}

- (void)kidoEnsureYozoraCallbacks
{
    CGSConnectionID cid = CGSMainConnectionID();
    YozoraClient *cli = KidoSkyLightGetYozoraClient(cid);
    uint64_t gen = KidoSkyLightGetConnectionGeneration(cid);
    if (!cli || gen == 0ULL || _boundClientGen == gen) return;
    _boundClientGen = gen;

    __unsafe_unretained NSApplication *weakSelf = self;
    cli.onInputEvent = ^(yz_input_ev_t ev) {
        NSWindow *w = [weakSelf kidoWindowForYozoraID:ev.window_id allowFallback:(ev.window_id == 0u)];
        NSEvent *nsEv = [NSEvent kidoEventFromYozora:ev window:w];
        if (nsEv)
            [weakSelf postEvent:nsEv atStart:NO];
    };
    cli.onWindowConfig = ^(uint32_t winID, yz_win_config_t cfg) {
        NSWindow *w = [weakSelf kidoWindowForYozoraID:winID allowFallback:NO];
        if (w) [w kidoHandleYozoraWindowConfig:cfg];
    };
    cli.onMenuInvoke = ^(uint32_t winID, uint32_t itemID) {
        [weakSelf kidoHandleMenuInvoke:itemID forYozoraWindow:winID];
    };
    cli.onSemanticAction = ^(yz_sem_action_t act, NSString *val) {
        NSWindow *w = [weakSelf kidoWindowForYozoraID:act.window_id allowFallback:NO];
        if (w) [w kidoHandleSemanticAction:act value:val];
    };
    cli.onFrameDone = ^(uint32_t surfID, yz_surf_frame_done_t done) {
        (void)surfID; (void)done;
        if (weakSelf)
            weakSelf->_frameDoneWoke = YES;
    };
}

- (void)postEvent:(NSEvent *)event atStart:(BOOL)flag
{
    if (!event) return;
    if (flag)
        [_eventQueue insertObject:event atIndex:0u];
    else
        [_eventQueue addObject:event];
}

- (void)kidoPumpOnceTimeoutMs:(int)timeoutMs
{
    [self kidoEnsureYozoraCallbacks];
    YozoraClient *cli = KidoSkyLightGetYozoraClient(CGSMainConnectionID());
    if (cli && cli.connected)
        [cli pollEventsTimeoutMs:timeoutMs];
}

- (void)kidoDrainMainQueueAndRunLoopMode:(NSRunLoopMode)mode maxWaitMs:(int)waitMs
{
    NSRunLoopMode useMode = mode ?: NSDefaultRunLoopMode;
    CFStringRef cfMode = (__bridge CFStringRef)useMode;
    double waitSec = (waitMs > 0) ? ((double)waitMs * 0.001) : 0.0;
    /* First pass: wait up to waitSec if requested (draining dispatch_get_main_queue & NSTimer). */
    SInt32 r = CFRunLoopRunInMode(cfMode, waitSec, true);
    /* Drain any additional ready main-queue / timer sources without blocking. */
    for (int i = 0; i < kAkMaxDrainIters && r == kCFRunLoopRunHandledSource; i++)
        r = CFRunLoopRunInMode(cfMode, 0.0, true);
    [[NSRunLoop currentRunLoop] runMode:useMode beforeDate:[NSDate date]];
}

- (NSEvent *)nextEventMatchingMask:(NSEventMask)mask
                         untilDate:(NSDate *)expiration
                            inMode:(NSRunLoopMode)mode
                           dequeue:(BOOL)deqFlag
{
    NSRunLoopMode useMode = mode ?: NSDefaultRunLoopMode;
    while (YES) {
        for (NSUInteger i = 0u; i < _eventQueue.count; i++) {
            NSEvent *e = _eventQueue[i];
            unsigned long long bit = (e.type < 63u) ? (1ULL << e.type) : 0ULL;
            if (mask == NSEventMaskAny || (mask & bit) != 0ULL) {
                NSEvent *ret = KAK_AUTORELEASE(KAK_RETAIN(e));
                if (deqFlag) [_eventQueue removeObjectAtIndex:i];
                return ret;
            }
        }

        if (gAkSigStop || !_running)
            return nil;

        NSTimeInterval rem = expiration ? [expiration timeIntervalSinceNow] : 0.0;
        NSRunLoop *rl = [NSRunLoop currentRunLoop];
        NSDate *nextTimer = [rl limitDateForMode:useMode];
        NSTimeInterval wake = rem;
        if (nextTimer) {
            NSTimeInterval tRem = [nextTimer timeIntervalSinceNow];
            if (tRem < wake) wake = tRem;
        }
        int waitMs = 0;
        if (wake > 0.0) {
            waitMs = (int)ceil(wake * 1000.0);
            if (waitMs > kAkPollSliceMs) waitMs = kAkPollSliceMs;
            if (waitMs < 1) waitMs = 1;
        }

        _frameDoneWoke = NO;
        [self kidoEnsureYozoraCallbacks];
        YozoraClient *cli = KidoSkyLightGetYozoraClient(CGSMainConnectionID());
        if (cli && cli.connected) {
            [cli pollEventsTimeoutMs:waitMs];
            [self kidoDrainMainQueueAndRunLoopMode:useMode maxWaitMs:0];
        } else {
            [self kidoDrainMainQueueAndRunLoopMode:useMode maxWaitMs:waitMs];
        }
        [self updateWindows];

        if (_frameDoneWoke || !expiration || [expiration timeIntervalSinceNow] <= 0.0) {
            for (NSUInteger i = 0u; i < _eventQueue.count; i++) {
                NSEvent *e = _eventQueue[i];
                unsigned long long bit = (e.type < 63u) ? (1ULL << e.type) : 0ULL;
                if (mask == NSEventMaskAny || (mask & bit) != 0ULL) {
                    NSEvent *ret = KAK_AUTORELEASE(KAK_RETAIN(e));
                    if (deqFlag) [_eventQueue removeObjectAtIndex:i];
                    return ret;
                }
            }
            return nil;
        }
    }
}

- (void)sendEvent:(NSEvent *)event
{
    if (!event) return;
    NSArray *snap = [self windows];
    NSWindow *w = event.window ?: _keyWindow ?: (snap.count > 0u ? snap[0] : nil);
    if (w)
        [w sendEvent:event];
}

- (void)updateWindows
{
    [[NSStatusBar systemStatusBar] kidoUpdateStatusItems];
    NSArray *snap = [self windows];
    for (NSWindow *w in snap)
        [w kidoCompositeIfNeeded];
}

- (void)finishLaunching
{
    if (_didFinishLaunching) return;
    _didFinishLaunching = YES;
    [self kidoEnsureYozoraCallbacks];

    NSNotification *willN = [NSNotification notificationWithName:NSApplicationWillFinishLaunchingNotification object:self];
    if (_delegate && [_delegate respondsToSelector:@selector(applicationWillFinishLaunching:)])
        [_delegate applicationWillFinishLaunching:willN];
    [[NSNotificationCenter defaultCenter] postNotification:willN];

    NSNotification *didN = [NSNotification notificationWithName:NSApplicationDidFinishLaunchingNotification object:self];
    if (_delegate && [_delegate respondsToSelector:@selector(applicationDidFinishLaunching:)])
        [_delegate applicationDidFinishLaunching:didN];
    [[NSNotificationCenter defaultCenter] postNotification:didN];
}

- (void)run
{
    signal(SIGINT, kak_on_signal);
    signal(SIGTERM, kak_on_signal);
    signal(SIGPIPE, SIG_IGN);

    [self finishLaunching];
    _running = YES;
    gAkSigStop = 0;

    while (_running && !gAkSigStop) {
        @autoreleasepool {
            NSEvent *ev = [self nextEventMatchingMask:NSEventMaskAny
                                            untilDate:[NSDate dateWithTimeIntervalSinceNow:0.016]
                                               inMode:NSDefaultRunLoopMode
                                              dequeue:YES];
            if (ev)
                [self sendEvent:ev];
            [self updateWindows];
        }
    }

    NSNotification *termN = [NSNotification notificationWithName:NSApplicationWillTerminateNotification object:self];
    if (_delegate && [_delegate respondsToSelector:@selector(applicationWillTerminate:)])
        [_delegate applicationWillTerminate:termN];
    [[NSNotificationCenter defaultCenter] postNotification:termN];
}

- (void)stop:(id)sender
{
    (void)sender;
    _running = NO;
}

- (void)terminate:(id)sender
{
    (void)sender;
    _running = NO;
}

@end

int NSApplicationMain(int argc, const char *argv[])
{
    (void)argc; (void)argv;
    @autoreleasepool {
        NSBundle *mainBundle = [NSBundle mainBundle];
        NSDictionary *info = [mainBundle infoDictionary];
        NSString *principalName = [info[@"NSPrincipalClass"] isKindOfClass:[NSString class]]
                                      ? info[@"NSPrincipalClass"]
                                      : @"NSApplication";
        Class appCls = NSClassFromString(principalName);
        if (!appCls || ![appCls isSubclassOfClass:[NSApplication class]])
            appCls = [NSApplication class];
        NSApplication *app = [appCls sharedApplication];

        id initialController = nil;
        NSString *sbName = [info[@"NSMainStoryboardFile"] isKindOfClass:[NSString class]]
                               ? info[@"NSMainStoryboardFile"]
                               : nil;
        NSString *nibName = [info[@"NSMainNibFile"] isKindOfClass:[NSString class]]
                                ? info[@"NSMainNibFile"]
                                : nil;
        if (sbName.length > 0u) {
            NSStoryboard *sb = [NSStoryboard storyboardWithName:sbName bundle:mainBundle];
            if (sb) {
                [sb kidoInstantiateMainMenu];
                NSString *plistPath = [sb.kidoStoryboardDirectory stringByAppendingPathComponent:@"Info.plist"];
                NSDictionary *sbInfo = [NSDictionary dictionaryWithContentsOfFile:plistPath];
                if ([sbInfo[@"NSStoryboardDesignatedEntryPointIdentifier"] isKindOfClass:[NSString class]]) {
                    initialController = KAK_RETAIN([sb instantiateInitialController]);
                    if ([initialController isKindOfClass:[NSWindowController class]])
                        [(NSWindowController *)initialController showWindow:nil];
                }
            }
        } else if (nibName.length > 0u) {
            NSNib *nib = [[NSNib alloc] initWithNibNamed:nibName bundle:mainBundle];
            NSArray *tops = nil;
            [nib instantiateWithOwner:app topLevelObjects:&tops];
            KAK_RELEASE(nib);
        }

        [app run];
        KAK_RELEASE(initialController);
    }
    return 0;
}
