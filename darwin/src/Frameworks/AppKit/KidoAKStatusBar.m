/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room NSStatusBar, NSStatusBarButton, and NSStatusItem bridged onto
 * Minato top menubar via Yozora YZ_WIN_STATUS_ITEM role + NSMenu sync.
 */
#import "KidoAppKitInternal.h"

#include <math.h>
#include <objc/message.h>

const CGFloat NSVariableStatusItemLength = -1.0;
const CGFloat NSSquareStatusItemLength   = -2.0;

enum {
    kAkStatusBarThickness = 26,
};

/* --- NSStatusBarButton --- */

@implementation NSStatusBarButton

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        self.title = @"";
        self.bezelStyle = NSBezelStyleAutomatic;
    }
    return self;
}

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    if (!ctx) return;
    if (self.image) {
        NSSize isz = self.image.size;
        CGFloat iw = (isfinite((double)isz.width) && isz.width > 0.0) ? fmin(isz.width, self.bounds.size.width) : fmin(18.0, self.bounds.size.width);
        CGFloat ih = (isfinite((double)isz.height) && isz.height > 0.0) ? fmin(isz.height, self.bounds.size.height) : fmin(18.0, self.bounds.size.height);
        NSRect ir = NSMakeRect(floor((self.bounds.size.width - iw) * 0.5),
                               floor((self.bounds.size.height - ih) * 0.5), iw, ih);
        [self.image drawInRect:ir];
    }
    if (self.title.length > 0u) {
        KidoAKDrawCTText(ctx, self.title, [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium],
                         [NSColor whiteColor], self.bounds, NSTextAlignmentCenter);
    }
}

@end

/* --- NSStatusItem --- */

@interface NSStatusItem () {
    __unsafe_unretained NSStatusBar *_statusBar;
    CGFloat _length;
    NSStatusBarButton *_button;
    NSView *_customView;
    NSMenu *_menu;
    BOOL _visible;
    BOOL _highlightMode;
    NSString *_autosaveName;
    NSWindow *_hostWindow;
    uint64_t _lastVisualHash;
    uint64_t _lastMenuHash;
}
- (instancetype)initWithStatusBar:(NSStatusBar *)bar length:(CGFloat)length;
- (void)kidoRefreshSurface;
- (BOOL)kidoHandleMenuInvoke:(uint32_t)itemID forYozoraWindow:(uint32_t)yzWinID;
- (void)kidoTeardown;
@end

@implementation NSStatusItem

@synthesize statusBar = _statusBar;
@synthesize button = _button;
@synthesize visible = _visible;
@synthesize highlightMode = _highlightMode;
@synthesize autosaveName = _autosaveName;

- (CGFloat)resolvedWidth
{
    if (_length > 0.0)
        return _length;
    if (_length == NSSquareStatusItemLength)
        return (CGFloat)kAkStatusBarThickness;
    if (_customView && _customView.frame.size.width > 12.0)
        return _customView.frame.size.width;
    if (_button && _button.title.length > 0u)
        return fmax(26.0, (CGFloat)_button.title.length * 8.5 + 14.0);
    return (CGFloat)kAkStatusBarThickness;
}

- (instancetype)initWithStatusBar:(NSStatusBar *)bar length:(CGFloat)length
{
    self = [super init];
    if (self) {
        _statusBar = bar;
        _length = length;
        _visible = YES;
        _highlightMode = YES;

        CGFloat w = [self resolvedWidth];
        CGFloat h = (CGFloat)kAkStatusBarThickness;
        _button = [[NSStatusBarButton alloc] initWithFrame:NSMakeRect(0.0, 0.0, w, h)];

        _hostWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, w, h)
                                                  styleMask:NSWindowStyleMaskBorderless
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
        _hostWindow.opaque = NO;
        _hostWindow.hasShadow = NO;
        _hostWindow.backgroundColor = [NSColor clearColor];
        _hostWindow.level = NSStatusWindowLevel;
        [_hostWindow kidoConfigureYozoraRole:YZ_WIN_STATUS_ITEM];
        _hostWindow.contentView = _button;
        [_hostWindow orderFront:nil];
    }
    return self;
}

- (void)kidoTeardown
{
    if (_hostWindow) {
        [_hostWindow orderOut:nil];
        KAK_RELEASE(_hostWindow);
        _hostWindow = nil;
    }
}

- (void)dealloc
{
    [self kidoTeardown];
    KAK_RELEASE(_button);
    KAK_RELEASE(_customView);
    KAK_RELEASE(_menu);
    KAK_RELEASE(_autosaveName);
    KAK_SUPER_DEALLOC();
}

- (CGFloat)length { return _length; }

- (void)setLength:(CGFloat)length
{
    _length = length;
    CGFloat w = [self resolvedWidth];
    CGFloat h = (CGFloat)kAkStatusBarThickness;
    if (_hostWindow)
        [_hostWindow setContentSize:NSMakeSize(w, h)];
}

- (NSString *)title { return _button.title; }
- (void)setTitle:(NSString *)title
{
    _button.title = title ?: @"";
    if (_length == NSVariableStatusItemLength)
        [self setLength:_length];
    [_hostWindow setFrame:_hostWindow.frame display:YES];
}

- (NSView *)view { return _customView; }

- (void)setView:(NSView *)view
{
    if (_customView == view) return;
    KAK_RELEASE(_customView);
    _customView = KAK_RETAIN(view);
    if (_hostWindow) {
        _hostWindow.contentView = _customView ?: _button;
        if (_length == NSVariableStatusItemLength)
            [self setLength:_length];
        [_hostWindow kidoMarkNeedsComposite];
    }
}

- (void)setVisible:(BOOL)visible
{
    if (_visible == visible) return;
    _visible = visible;
    if (_visible)
        [_hostWindow orderFront:nil];
    else
        [_hostWindow orderOut:nil];
}

- (NSMenu *)menu { return _menu; }

- (void)setMenu:(NSMenu *)menu
{
    if (_menu == menu) return;
    NSMenu *old = _menu;
    _menu = KAK_RETAIN(menu);
    KAK_RELEASE(old);
    [self syncMenuToYozora];
}

- (void)syncMenuToYozora
{
    uint32_t yzWinID = [_hostWindow kidoYozoraWindowID];
    if (yzWinID == 0u)
        return;
    if (_menu) {
        [_menu kidoSyncToYozoraWindow:yzWinID];
    } else {
        YozoraClient *cli = KidoSkyLightGetYozoraClient(CGSMainConnectionID());
        if (cli && cli.connected)
            [cli setMenuItems:NULL titles:@[] count:0u forWindow:yzWinID];
    }
}

- (void)popUpStatusItemMenu:(NSMenu *)menu
{
    if (!menu) return;
    [self setMenu:menu];
    [self syncMenuToYozora];
}

- (uint64_t)computeVisualHash
{
    uint64_t h = 1469598103934665603ULL;
    NSView *v = _customView ?: _button;
    h = (h ^ (uint64_t)(uintptr_t)(__bridge void *)v) * 1099511628211ULL;
    if (_button.title)
        h = (h ^ (uint64_t)[_button.title hash]) * 1099511628211ULL;
    SEL genSel = NSSelectorFromString(@"kidoGeometryGeneration");
    if (v.layer) {
        if (genSel && [v.layer respondsToSelector:genSel]) {
            uint64_t g = ((uint64_t (*)(id, SEL))objc_msgSend)(v.layer, genSel);
            h = (h ^ g) * 1099511628211ULL;
        }
        NSArray *subs = v.layer.sublayers;
        h = (h ^ (uint64_t)subs.count) * 1099511628211ULL;
        for (CALayer *sl in subs) {
            h = (h ^ (uint64_t)(uintptr_t)(__bridge void *)sl) * 1099511628211ULL;
            h = (h ^ (sl.isHidden ? 1ULL : 2ULL)) * 1099511628211ULL;
            if (genSel && [sl respondsToSelector:genSel]) {
                uint64_t g = ((uint64_t (*)(id, SEL))objc_msgSend)(sl, genSel);
                h = (h ^ g) * 1099511628211ULL;
            }
        }
    }
    return h;
}

- (uint64_t)computeMenuHash
{
    if (!_menu) return 0ULL;
    uint64_t h = 1469598103934665603ULL;
    for (NSMenuItem *it in _menu.itemArray) {
        h = (h ^ (uint64_t)[it.title hash]) * 1099511628211ULL;
        h = (h ^ (uint64_t)((it.state + 2) | (it.isEnabled ? 8 : 0) |
                            (it.isSeparatorItem ? 16 : 0) | (it.isHidden ? 32 : 0))) * 1099511628211ULL;
    }
    return h;
}

- (void)kidoRefreshSurface
{
    if (!_visible || !_hostWindow) return;
    uint64_t vh = [self computeVisualHash];
    if (vh != _lastVisualHash) {
        _lastVisualHash = vh;
        [_hostWindow kidoMarkNeedsComposite];
    }
    [_hostWindow kidoCompositeIfNeeded];
    uint64_t mh = [self computeMenuHash];
    if (mh != _lastMenuHash) {
        _lastMenuHash = mh;
        [self syncMenuToYozora];
    }
}

- (BOOL)kidoHandleMenuInvoke:(uint32_t)itemID forYozoraWindow:(uint32_t)yzWinID
{
    if (!_hostWindow || [_hostWindow kidoYozoraWindowID] != yzWinID || !_menu)
        return NO;
    return [_menu kidoInvokeItemID:itemID];
}

@end

/* --- NSStatusBar --- */

@implementation NSStatusBar {
    NSMutableArray *_items;
}

+ (NSStatusBar *)systemStatusBar
{
    static NSStatusBar *sBar = nil;
    if (!sBar)
        sBar = [[NSStatusBar alloc] init];
    return sBar;
}

- (instancetype)init
{
    self = [super init];
    if (self)
        _items = [[NSMutableArray alloc] init];
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_items);
    KAK_SUPER_DEALLOC();
}

- (CGFloat)thickness { return (CGFloat)kAkStatusBarThickness; }

- (NSStatusItem *)statusItemWithLength:(CGFloat)length
{
    NSStatusItem *it = [[NSStatusItem alloc] initWithStatusBar:self length:length];
    [_items addObject:it];
    return KAK_AUTORELEASE(it);
}

- (void)removeStatusItem:(NSStatusItem *)item
{
    if (!item) return;
    [item kidoTeardown];
    [_items removeObject:item];
}

- (void)kidoUpdateStatusItems
{
    for (NSStatusItem *it in [NSArray arrayWithArray:_items])
        [it kidoRefreshSurface];
}

- (BOOL)kidoHandleMenuInvoke:(uint32_t)itemID forYozoraWindow:(uint32_t)yzWinID
{
    for (NSStatusItem *it in [NSArray arrayWithArray:_items]) {
        if ([it kidoHandleMenuInvoke:itemID forYozoraWindow:yzWinID])
            return YES;
    }
    return NO;
}

@end
