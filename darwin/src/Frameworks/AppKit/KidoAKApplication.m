/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room NSApplication main event loop over SkyLight/Yozora + NSRunLoop.
 */
#import "KidoAppKitInternal.h"

#include <math.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>

enum {
    kAkPollSliceMs = 2,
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
    NSApplicationActivationPolicy _activationPolicy;
    BOOL _running;
    BOOL _active;
    BOOL _didFinishLaunching;
    BOOL _callbacksBound;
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
    KAK_SUPER_DEALLOC();
}

- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)policy
{
    _activationPolicy = policy;
    return YES;
}

- (NSApplicationActivationPolicy)activationPolicy { return _activationPolicy; }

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
    YozoraClient *cli = KidoSkyLightGetYozoraClient(CGSMainConnectionID());
    if (!cli || !cli.connected) return;

    NSMutableArray *titles = [NSMutableArray array];
    NSMutableData *itemBuf = [NSMutableData data];
    uint32_t nextID = 1u;

    for (NSMenuItem *top in _mainMenu.itemArray) {
        yz_menu_item_t rec;
        memset(&rec, 0, sizeof(rec));
        rec.item_id = nextID++;
        rec.parent_id = 0u;
        rec.flags = (top.isEnabled ? YZ_MENU_ENABLED : 0u) |
                    (top.isSeparatorItem ? YZ_MENU_SEPARATOR : 0u) |
                    (top.submenu ? YZ_MENU_SUBMENU : 0u);
        if (top.keyEquivalent.length > 0u)
            strncpy(rec.key_equiv, top.keyEquivalent.UTF8String, sizeof(rec.key_equiv) - 1u);
        [itemBuf appendBytes:&rec length:sizeof(rec)];
        [titles addObject:(top.title ?: @"")];

        uint32_t parentID = rec.item_id;
        if (top.submenu) {
            for (NSMenuItem *sub in top.submenu.itemArray) {
                yz_menu_item_t srec;
                memset(&srec, 0, sizeof(srec));
                srec.item_id = nextID++;
                srec.parent_id = parentID;
                srec.flags = (sub.isEnabled ? YZ_MENU_ENABLED : 0u) |
                             (sub.state == NSControlStateValueOn ? YZ_MENU_CHECKED : 0u) |
                             (sub.isSeparatorItem ? YZ_MENU_SEPARATOR : 0u);
                if (sub.keyEquivalent.length > 0u)
                    strncpy(srec.key_equiv, sub.keyEquivalent.UTF8String, sizeof(srec.key_equiv) - 1u);
                [itemBuf appendBytes:&srec length:sizeof(srec)];
                [titles addObject:(sub.title ?: @"")];
            }
        }
    }

    if (titles.count > 0u) {
        [cli setMenuItems:(const yz_menu_item_t *)itemBuf.bytes
                   titles:titles
                    count:(uint32_t)titles.count
                forWindow:yzWinID];
    }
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

- (NSWindow *)kidoWindowForYozoraID:(uint32_t)yzWinID
{
    NSArray *snap = [self windows];
    for (NSWindow *w in snap) {
        if ([w kidoYozoraWindowID] == yzWinID)
            return w;
    }
    return _keyWindow ?: (snap.count > 0u ? snap[0] : nil);
}

- (void)kidoEnsureYozoraCallbacks
{
    if (_callbacksBound) return;
    CGSConnectionID cid = CGSMainConnectionID();
    YozoraClient *cli = KidoSkyLightGetYozoraClient(cid);
    if (!cli) return;
    _callbacksBound = YES;

    __unsafe_unretained NSApplication *weakSelf = self;
    cli.onInputEvent = ^(yz_input_ev_t ev) {
        NSWindow *w = [weakSelf kidoWindowForYozoraID:ev.window_id];
        NSEvent *nsEv = [NSEvent kidoEventFromYozora:ev window:w];
        if (nsEv)
            [weakSelf postEvent:nsEv atStart:NO];
    };
    cli.onWindowConfig = ^(uint32_t winID, yz_win_config_t cfg) {
        NSWindow *w = [weakSelf kidoWindowForYozoraID:winID];
        if (w) [w kidoHandleYozoraWindowConfig:cfg];
    };
    cli.onSemanticAction = ^(yz_sem_action_t act, NSString *val) {
        NSWindow *w = [weakSelf kidoWindowForYozoraID:act.window_id];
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
        [self kidoPumpOnceTimeoutMs:waitMs];
        [rl runMode:useMode beforeDate:[NSDate date]];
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
        NSApplication *app = [NSApplication sharedApplication];
        [app run];
    }
    return 0;
}
