/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room AppKit controls and layout primitives:
 *   - NSLayoutConstraint
 *   - NSCell / NSActionCell / NSButtonCell / NSPopUpButtonCell / NSTextFieldCell / NSTableHeaderCell
 *   - NSClipView & NSScrollView
 *   - NSTableColumn, NSTableCellView & NSTableView
 *   - NSPopUpButton
 *   - NSColorWell
 *   - NSStackView
 */
#import "KidoAppKitInternal.h"

#include <math.h>
#include <objc/message.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* --- NSLayoutConstraint (Single Canonical Class on PureDarwin; Host Fallback on macOS) --- */

static NSView *kak_common_ancestor(NSView *a, NSView *b)
{
    if (!a) return b;
    if (!b) return a;
    if (a == b) return a;
    for (NSView *va = a; va; va = va.superview) {
        for (NSView *vb = b; vb; vb = vb.superview) {
            if (va == vb) return va;
        }
    }
    return a.superview ?: a;
}

#ifdef __PUREDARWIN__

@interface NSLayoutConstraint (KidoFndBridge)
+ (void)kidoDetachLayoutItem:(id)item;
- (void)_setOwner:(id)owner;
@end

void KidoAKDetachConstraintsForView(NSView *view)
{
    if (!view) return;
    if ([NSLayoutConstraint respondsToSelector:@selector(kidoDetachLayoutItem:)])
        [NSLayoutConstraint kidoDetachLayoutItem:view];
}

@implementation NSView (KidoAKConstraintActivation)

- (void)kidoLayoutConstraintDidActivate:(NSLayoutConstraint *)constraint
{
    if (!constraint) return;
    NSView *v1 = [constraint.firstItem isKindOfClass:[NSView class]] ? (NSView *)constraint.firstItem : nil;
    NSView *v2 = [constraint.secondItem isKindOfClass:[NSView class]] ? (NSView *)constraint.secondItem : nil;
    NSView *host = kak_common_ancestor(v1, v2) ?: self;
    [host addConstraint:constraint];
}

- (void)kidoLayoutConstraintDidDeactivate:(NSLayoutConstraint *)constraint
{
    if (!constraint) return;
    NSLayoutConstraint *held = KAK_RETAIN(constraint);
    NSView *v1 = [held.firstItem isKindOfClass:[NSView class]] ? (NSView *)held.firstItem : nil;
    NSView *v2 = [held.secondItem isKindOfClass:[NSView class]] ? (NSView *)held.secondItem : nil;
    NSView *host = kak_common_ancestor(v1, v2) ?: self;
    [host removeConstraint:held];
    if (host != self)
        [self removeConstraint:held];
    KAK_RELEASE(held);
}

@end

#else /* !__PUREDARWIN__ (macOS host test build) */

static pthread_mutex_t gConstraintLock = PTHREAD_MUTEX_INITIALIZER;
static void **gLiveConstraints = NULL;
static size_t gLiveConstraintCount = 0u;
static size_t gLiveConstraintCap = 0u;

static void kak_register_live_constraint(NSLayoutConstraint *c)
{
    if (!c) return;
    pthread_mutex_lock(&gConstraintLock);
    if (gLiveConstraintCount == gLiveConstraintCap) {
        size_t ncap = gLiveConstraintCap ? (gLiveConstraintCap * 2u) : 32u;
        void **narr = (void **)realloc(gLiveConstraints, ncap * sizeof(void *));
        if (narr) {
            gLiveConstraints = narr;
            gLiveConstraintCap = ncap;
        }
    }
    if (gLiveConstraintCount < gLiveConstraintCap)
        gLiveConstraints[gLiveConstraintCount++] = (__bridge void *)c;
    pthread_mutex_unlock(&gConstraintLock);
}

static void kak_unregister_live_constraint(NSLayoutConstraint *c)
{
    if (!c) return;
    void *ptr = (__bridge void *)c;
    pthread_mutex_lock(&gConstraintLock);
    for (size_t i = 0u; i < gLiveConstraintCount; i++) {
        if (gLiveConstraints[i] == ptr) {
            gLiveConstraints[i] = gLiveConstraints[--gLiveConstraintCount];
            break;
        }
    }
    pthread_mutex_unlock(&gConstraintLock);
}

@interface NSLayoutConstraint (KidoDetachPrivate)
- (void)kidoDetachView:(NSView *)view;
@end

void KidoAKDetachConstraintsForView(NSView *view)
{
    if (!view) return;
    pthread_mutex_lock(&gConstraintLock);
    for (size_t i = 0u; i < gLiveConstraintCount; i++) {
        NSLayoutConstraint *c = (__bridge NSLayoutConstraint *)gLiveConstraints[i];
        [c kidoDetachView:view];
    }
    pthread_mutex_unlock(&gConstraintLock);
}

@implementation NSLayoutConstraint

- (void)kidoDetachView:(NSView *)view
{
    BOOL matched = NO;
    if (_firstItem == view) {
        _firstItem = nil;
        matched = YES;
    }
    if (_secondItem == view) {
        _secondItem = nil;
        matched = YES;
    }
    if (matched)
        _active = NO;
}

+ (instancetype)constraintWithItem:(id)view1
                         attribute:(NSLayoutAttribute)attr1
                         relatedBy:(NSLayoutRelation)relation
                            toItem:(id)view2
                         attribute:(NSLayoutAttribute)attr2
                        multiplier:(CGFloat)multiplier
                          constant:(CGFloat)c
{
    NSLayoutConstraint *lc = [[self alloc] init];
    lc.firstItem = view1;
    lc.firstAttribute = attr1;
    lc.relation = relation;
    lc.secondItem = view2;
    lc.secondAttribute = attr2;
    lc.multiplier = (multiplier != 0.0) ? multiplier : 1.0;
    lc.constant = c;
    lc.priority = 1000.0f;
    lc->_active = NO;
    return KAK_AUTORELEASE(lc);
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _multiplier = 1.0;
        _priority = 1000.0f;
        _active = YES;
        kak_register_live_constraint(self);
    }
    return self;
}

- (void)dealloc
{
    kak_unregister_live_constraint(self);
    KAK_SUPER_DEALLOC();
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [self init];
    if (self && coder) {
        _firstItem = [coder decodeObjectForKey:@"NSFirstItem"];
        _secondItem = [coder decodeObjectForKey:@"NSSecondItem"];
        if ([coder containsValueForKey:@"NSFirstAttributeV2"])
            _firstAttribute = (NSLayoutAttribute)[coder decodeIntegerForKey:@"NSFirstAttributeV2"];
        else
            _firstAttribute = (NSLayoutAttribute)[coder decodeIntegerForKey:@"NSFirstAttribute"];
        if ([coder containsValueForKey:@"NSSecondAttributeV2"])
            _secondAttribute = (NSLayoutAttribute)[coder decodeIntegerForKey:@"NSSecondAttributeV2"];
        else
            _secondAttribute = (NSLayoutAttribute)[coder decodeIntegerForKey:@"NSSecondAttribute"];
        if ([coder containsValueForKey:@"NSRelation"])
            _relation = (NSLayoutRelation)[coder decodeIntegerForKey:@"NSRelation"];
        if ([coder containsValueForKey:@"NSMultiplier"])
            _multiplier = (CGFloat)[coder decodeDoubleForKey:@"NSMultiplier"];
        if (_multiplier == 0.0) _multiplier = 1.0;
        if ([coder containsValueForKey:@"NSConstantV2"])
            _constant = (CGFloat)[coder decodeDoubleForKey:@"NSConstantV2"];
        else if ([coder containsValueForKey:@"NSConstant"])
            _constant = (CGFloat)[coder decodeDoubleForKey:@"NSConstant"];
        if ([coder containsValueForKey:@"NSPriority"])
            _priority = [coder decodeFloatForKey:@"NSPriority"];
        _active = YES;
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    if (!coder) return;
    [coder encodeInteger:_firstAttribute forKey:@"NSFirstAttribute"];
    [coder encodeInteger:_secondAttribute forKey:@"NSSecondAttribute"];
    [coder encodeInteger:_relation forKey:@"NSRelation"];
    [coder encodeDouble:(double)_multiplier forKey:@"NSMultiplier"];
    [coder encodeDouble:(double)_constant forKey:@"NSConstant"];
    [coder encodeFloat:_priority forKey:@"NSPriority"];
}

- (void)setActive:(BOOL)active
{
    if (_active == active) return;
    _active = active;
    NSView *v1 = [_firstItem isKindOfClass:[NSView class]] ? (NSView *)_firstItem : nil;
    NSView *v2 = [_secondItem isKindOfClass:[NSView class]] ? (NSView *)_secondItem : nil;
    NSView *host = kak_common_ancestor(v1, v2);
    if (host) {
        if (active)
            [host addConstraint:self];
        else
            [host removeConstraint:self];
        return;
    }
    SEL actSel = active ? sel_registerName("kidoLayoutConstraintDidActivate:")
                        : sel_registerName("kidoLayoutConstraintDidDeactivate:");
    if (_firstItem && [_firstItem respondsToSelector:actSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(_firstItem, actSel, self);
    } else if (_secondItem && [_secondItem respondsToSelector:actSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(_secondItem, actSel, self);
    }
}

+ (void)activateConstraints:(NSArray *)constraints
{
    for (id c in constraints) {
        if ([c respondsToSelector:@selector(setActive:)])
            [(NSLayoutConstraint *)c setActive:YES];
    }
}

+ (void)deactivateConstraints:(NSArray *)constraints
{
    for (id c in constraints) {
        if ([c respondsToSelector:@selector(setActive:)])
            [(NSLayoutConstraint *)c setActive:NO];
    }
}

@end

#endif /* __PUREDARWIN__ */

/* --- NSCell Hierarchy (NIB Decoding Compatibility) --- */

@implementation NSCell

- (instancetype)init
{
    self = [super init];
    if (self) {
        _title = @"";
        _stringValue = @"";
        _enabled = YES;
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [self init];
    if (self && coder) {
        id contents = [coder decodeObjectForKey:@"NSContents"];
        if ([contents isKindOfClass:[NSString class]]) {
            _title = [contents copy];
            _stringValue = [contents copy];
        }
        id font = [coder decodeObjectForKey:@"NSSupport"];
        if ([font isKindOfClass:[NSFont class]])
            _font = KAK_RETAIN((NSFont *)font);
        id cv = [coder decodeObjectForKey:@"NSControlView"];
        if ([cv isKindOfClass:[NSView class]])
            _controlView = (NSView *)cv;
        int64_t f1 = [coder decodeInt64ForKey:@"NSCellFlags"];
        int64_t f2 = [coder decodeInt64ForKey:@"NSCellFlags2"];
        _state = (f1 & (1LL << 30)) ? NSControlStateValueOn : NSControlStateValueOff;
        _editable = (f1 & (1LL << 28)) != 0;
        _selectable = (f1 & ((1LL << 28) | (1LL << 27))) != 0;
        _bordered = (f1 & (1LL << 31)) != 0;
        _bezeled = (f1 & (1LL << 29)) != 0;
        _enabled = (f1 == 0) ? YES : ((f1 & (1LL << 26)) != 0);
        int alignBits = (int)((f2 >> 26) & 0x7LL);
        if (alignBits >= 0 && alignBits <= 4)
            _alignment = (NSTextAlignment)alignBits;
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    if (_stringValue) [coder encodeObject:_stringValue forKey:@"NSContents"];
    if (_font) [coder encodeObject:_font forKey:@"NSSupport"];
}

- (void)dealloc
{
    KAK_RELEASE(_title);
    KAK_RELEASE(_stringValue);
    KAK_RELEASE(_font);
    KAK_SUPER_DEALLOC();
}

@end

@implementation NSActionCell
@end

@implementation NSButtonCell

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self && coder) {
        if ([coder containsValueForKey:@"NSAuxButtonType"]) {
            NSInteger aux = [coder decodeIntegerForKey:@"NSAuxButtonType"];
            if (aux == 3)
                _buttonType = NSButtonTypeSwitch;
            else if (aux == 4)
                _buttonType = NSButtonTypeRadio;
            else if (aux == 2)
                _buttonType = NSButtonTypeToggle;
            else if (aux == 1)
                _buttonType = NSButtonTypePushOnPushOff;
            else
                _buttonType = NSButtonTypeMomentaryPushIn;
        } else {
            _buttonType = NSButtonTypeMomentaryPushIn;
        }
        _bezelStyle = NSBezelStylePush;
    }
    return self;
}

@end

@implementation NSPopUpButtonCell

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self && coder) {
        id m = [coder decodeObjectForKey:@"NSMenu"];
        if ([m isKindOfClass:[NSMenu class]])
            _menu = KAK_RETAIN((NSMenu *)m);
        id mi = [coder decodeObjectForKey:@"NSMenuItem"];
        if ([mi isKindOfClass:[NSMenuItem class]])
            _selectedItem = (NSMenuItem *)mi;
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_menu);
    KAK_SUPER_DEALLOC();
}

@end

@implementation NSTextFieldCell

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self && coder) {
        id tc = [coder decodeObjectForKey:@"NSTextColor"];
        if ([tc isKindOfClass:[NSColor class]])
            _textColor = KAK_RETAIN((NSColor *)tc);
        id bg = [coder decodeObjectForKey:@"NSBackgroundColor"];
        if ([bg isKindOfClass:[NSColor class]])
            _backgroundColor = KAK_RETAIN((NSColor *)bg);
        id ph = [coder decodeObjectForKey:@"NSPlaceholderString"];
        if ([ph isKindOfClass:[NSString class]])
            _placeholderString = [ph copy];
        int64_t f1 = [coder decodeInt64ForKey:@"NSCellFlags"];
        _drawsBackground = (f1 & (1LL << 21)) != 0;
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_textColor);
    KAK_RELEASE(_backgroundColor);
    KAK_RELEASE(_placeholderString);
    KAK_SUPER_DEALLOC();
}

@end

@implementation NSTableHeaderCell
@end

/* --- NSPopUpButton --- */

@implementation NSPopUpButton {
    NSMenu *_menu;
    BOOL _pullsDown;
    NSInteger _selectedIndex;
}

@synthesize pullsDown = _pullsDown;

- (instancetype)initWithFrame:(NSRect)frameRect
{
    return [self initWithFrame:frameRect pullsDown:NO];
}

- (instancetype)initWithFrame:(NSRect)frameRect pullsDown:(BOOL)flag
{
    self = [super initWithFrame:frameRect];
    if (self) {
        _pullsDown = flag;
        _menu = [[NSMenu alloc] initWithTitle:@""];
        _selectedIndex = -1;
        self.alignment = NSTextAlignmentLeft;
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self) {
        _selectedIndex = -1;
        if ([self.cell isKindOfClass:[NSPopUpButtonCell class]]) {
            NSPopUpButtonCell *pc = (NSPopUpButtonCell *)self.cell;
            if (pc.menu && pc.menu != _menu) {
                NSMenu *nm = KAK_RETAIN(pc.menu);
                KAK_RELEASE(_menu);
                _menu = nm;
            }
            if (!_menu)
                _menu = [[NSMenu alloc] initWithTitle:@""];
            if (pc.selectedItem) {
                NSInteger idx = [_menu indexOfItem:pc.selectedItem];
                if (idx >= 0) _selectedIndex = idx;
            }
            if (_selectedIndex < 0 && _menu.numberOfItems > 0)
                _selectedIndex = 0;
        } else if (!_menu) {
            _menu = [[NSMenu alloc] initWithTitle:@""];
        }
        [self syncDisplayedTitle];
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_menu);
    KAK_SUPER_DEALLOC();
}

- (void)syncDisplayedTitle
{
    NSMenuItem *sel = [self selectedItem];
    [super setTitle:(sel ? sel.title : @"")];
}

- (void)setTitle:(NSString *)title
{
    if (!title) {
        [super setTitle:@""];
        return;
    }
    if (!_menu)
        _menu = [[NSMenu alloc] initWithTitle:@""];
    if (_pullsDown) {
        if (_menu.numberOfItems > 0)
            [_menu itemAtIndex:0].title = title;
        else
            [_menu addItemWithTitle:title action:NULL keyEquivalent:@""];
        [super setTitle:title];
        [self setNeedsDisplay:YES];
        if (self.window) [self.window kidoPublishSemanticTree];
        return;
    }
    NSInteger idx = [_menu indexOfItemWithTitle:title];
    if (idx >= 0) {
        [self selectItemAtIndex:idx];
    } else {
        [self addItemWithTitle:title];
        [self selectItemAtIndex:_menu.numberOfItems - 1];
    }
}

- (NSMenu *)menu { return _menu; }

- (void)setMenu:(NSMenu *)menu
{
    if (_menu == menu) return;
    KAK_RELEASE(_menu);
    _menu = KAK_RETAIN(menu ?: KAK_AUTORELEASE([[NSMenu alloc] initWithTitle:@""]));
    _selectedIndex = _menu.numberOfItems > 0 ? 0 : -1;
    [self syncDisplayedTitle];
    [self setNeedsDisplay:YES];
}

- (NSArray *)itemArray { return _menu.itemArray; }
- (NSInteger)numberOfItems { return _menu.numberOfItems; }

- (NSArray *)itemTitles
{
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:(NSUInteger)_menu.numberOfItems];
    for (NSMenuItem *it in _menu.itemArray)
        [out addObject:(it.title ?: @"")];
    return out;
}

- (NSInteger)indexOfSelectedItem { return _selectedIndex; }

- (NSMenuItem *)selectedItem
{
    if (_selectedIndex < 0 || _selectedIndex >= _menu.numberOfItems)
        return nil;
    return [_menu itemAtIndex:_selectedIndex];
}

- (NSString *)titleOfSelectedItem { return [self selectedItem].title; }

- (void)addItemWithTitle:(NSString *)title
{
    [_menu addItemWithTitle:(title ?: @"") action:NULL keyEquivalent:@""];
    if (_selectedIndex < 0)
        _selectedIndex = 0;
    [self syncDisplayedTitle];
    [self setNeedsDisplay:YES];
    if (self.window) [self.window kidoPublishSemanticTree];
}

- (void)addItemsWithTitles:(NSArray *)itemTitles
{
    for (id t in itemTitles) {
        if ([t isKindOfClass:[NSString class]])
            [_menu addItemWithTitle:(NSString *)t action:NULL keyEquivalent:@""];
    }
    if (_selectedIndex < 0 && _menu.numberOfItems > 0)
        _selectedIndex = 0;
    [self syncDisplayedTitle];
    [self setNeedsDisplay:YES];
    if (self.window) [self.window kidoPublishSemanticTree];
}

- (void)removeAllItems
{
    [_menu removeAllItems];
    _selectedIndex = -1;
    [self syncDisplayedTitle];
    [self setNeedsDisplay:YES];
    if (self.window) [self.window kidoPublishSemanticTree];
}

- (void)removeItemWithTitle:(NSString *)title
{
    NSInteger idx = [_menu indexOfItemWithTitle:title];
    if (idx >= 0) [self removeItemAtIndex:idx];
}

- (void)removeItemAtIndex:(NSInteger)index
{
    if (index < 0 || index >= _menu.numberOfItems) return;
    [_menu removeItemAtIndex:index];
    if (_menu.numberOfItems == 0) _selectedIndex = -1;
    else if (_selectedIndex >= _menu.numberOfItems) _selectedIndex = _menu.numberOfItems - 1;
    [self syncDisplayedTitle];
    [self setNeedsDisplay:YES];
}

- (void)selectItemAtIndex:(NSInteger)index
{
    if (index < 0 || index >= _menu.numberOfItems) {
        _selectedIndex = -1;
    } else {
        _selectedIndex = index;
    }
    [self syncDisplayedTitle];
    [self setNeedsDisplay:YES];
    if (self.window) [self.window kidoPublishSemanticTree];
}

- (void)selectItemWithTitle:(NSString *)title
{
    NSInteger idx = [_menu indexOfItemWithTitle:title];
    if (idx >= 0)
        [self selectItemAtIndex:idx];
}

- (void)selectItem:(NSMenuItem *)item
{
    NSInteger idx = [_menu indexOfItem:item];
    if (idx >= 0)
        [self selectItemAtIndex:idx];
}

- (NSMenuItem *)itemAtIndex:(NSInteger)index { return [_menu itemAtIndex:index]; }
- (NSString *)itemTitleAtIndex:(NSInteger)index { return [_menu itemAtIndex:index].title; }

- (void)performClick:(id)sender
{
    (void)sender;
    if (!self.isEnabled || _menu.numberOfItems == 0)
        return;
    NSInteger next = (_selectedIndex + 1) % _menu.numberOfItems;
    [self selectItemAtIndex:next];
    [self sendAction:self.action to:self.target];
}

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    if (!ctx) return;

    CGRect r = CGRectInset(NSRectToCGRect(self.bounds), 1.0, 1.0);
    CGFloat rad = fmin(6.0, fmin(r.size.width, r.size.height) * 0.30);

    CGPathRef p = CGPathCreateWithRoundedRect(r, rad, rad, NULL);
    CGContextSetRGBFillColor(ctx, 0.16, 0.20, 0.28, 1.0);
    CGContextAddPath(ctx, p);
    CGContextFillPath(ctx);
    CGContextSetRGBStrokeColor(ctx, 0.38, 0.48, 0.66, 0.85);
    CGContextSetLineWidth(ctx, 1.0);
    CGContextAddPath(ctx, p);
    CGContextStrokePath(ctx);
    CGPathRelease(p);

    /* Right-side chevron badge. */
    CGFloat badgeW = fmin(20.0, r.size.width * 0.25);
    CGRect badge = CGRectMake(CGRectGetMaxX(r) - badgeW, r.origin.y, badgeW, r.size.height);
    CGPathRef bp = CGPathCreateWithRoundedRect(badge, rad, rad, NULL);
    NSColor *acc = [NSColor controlAccentColor];
    CGContextSetRGBFillColor(ctx, acc.redComponent, acc.greenComponent, acc.blueComponent, 0.90);
    CGContextAddPath(ctx, bp);
    CGContextFillPath(ctx);
    CGPathRelease(bp);

    /* Up/down arrows inside badge. */
    CGFloat cx = CGRectGetMidX(badge);
    CGFloat cy = CGRectGetMidY(badge);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.95);
    CGContextSetLineWidth(ctx, 1.4);
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, cx - 3.0, cy + 2.0);
    CGContextAddLineToPoint(ctx, cx, cy + 5.0);
    CGContextAddLineToPoint(ctx, cx + 3.0, cy + 2.0);
    CGContextMoveToPoint(ctx, cx - 3.0, cy - 2.0);
    CGContextAddLineToPoint(ctx, cx, cy - 5.0);
    CGContextAddLineToPoint(ctx, cx + 3.0, cy - 2.0);
    CGContextStrokePath(ctx);

    NSRect textBox = NSMakeRect(8.0, 2.0, fmax(4.0, self.bounds.size.width - badgeW - 12.0),
                                fmax(4.0, self.bounds.size.height - 4.0));
    NSString *shownTitle = _pullsDown ? (self.title ?: self.titleOfSelectedItem) : self.titleOfSelectedItem;
    KidoAKDrawCTText(ctx, shownTitle ?: @"", self.font,
                     self.isEnabled ? [NSColor labelColor] : [NSColor secondaryLabelColor],
                     textBox, NSTextAlignmentLeft);
}

@end

/* --- NSColorWell --- */

@implementation NSColorWell {
    NSColor *_color;
    BOOL _active;
    BOOL _bordered;
    NSUInteger _paletteIdx;
}

@synthesize active = _active;
@synthesize bordered = _bordered;

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        _color = KAK_RETAIN([NSColor controlAccentColor]);
        _bordered = YES;
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self && coder) {
        _bordered = [coder containsValueForKey:@"NSIsBordered"] ? [coder decodeBoolForKey:@"NSIsBordered"] : YES;
        id col = [coder decodeObjectForKey:@"NSColor"];
        if ([col isKindOfClass:[NSColor class]]) {
            KAK_RELEASE(_color);
            _color = [(NSColor *)col copy];
        } else if (!_color) {
            _color = KAK_RETAIN([NSColor controlAccentColor]);
        }
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_color);
    KAK_SUPER_DEALLOC();
}

- (NSColor *)color { return _color ?: [NSColor whiteColor]; }

- (void)setColor:(NSColor *)color
{
    NSColor *nc = color ? [color copy] : KAK_RETAIN([NSColor blackColor]);
    if (![_color isEqual:nc]) {
        KAK_RELEASE(_color);
        _color = nc;
        [self setNeedsDisplay:YES];
        if (self.window) [self.window kidoPublishSemanticTree];
    } else {
        KAK_RELEASE(nc);
    }
}

- (void)activate:(BOOL)exclusive { (void)exclusive; _active = YES; [self setNeedsDisplay:YES]; }
- (void)deactivate { _active = NO; [self setNeedsDisplay:YES]; }

- (void)mouseDown:(NSEvent *)event
{
    (void)event;
    if (!self.isEnabled) return;
    [self performClick:self];
}

- (void)performClick:(id)sender
{
    (void)sender;
    if (!self.isEnabled) return;
    static const double kPalette[][3] = {
        { 0.22, 0.58, 0.98 },
        { 0.18, 0.86, 0.52 },
        { 0.98, 0.36, 0.32 },
        { 0.98, 0.78, 0.20 },
        { 0.76, 0.42, 0.98 },
        { 0.95, 0.97, 1.00 },
    };
    _paletteIdx = (_paletteIdx + 1u) % (sizeof(kPalette) / sizeof(kPalette[0]));
    _active = YES;
    self.color = [NSColor colorWithRed:kPalette[_paletteIdx][0]
                                 green:kPalette[_paletteIdx][1]
                                  blue:kPalette[_paletteIdx][2]
                                 alpha:1.0];
    [self sendAction:self.action to:self.target];
}

- (void)drawWellInside:(NSRect)insideRect
{
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    if (!ctx) return;
    NSColor *c = self.color;
    CGContextSetRGBFillColor(ctx, c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent);
    CGContextFillRect(ctx, NSRectToCGRect(insideRect));
}

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    if (!ctx) return;

    CGRect outer = CGRectInset(NSRectToCGRect(self.bounds), 1.0, 1.0);
    if (_bordered) {
        CGPathRef p = CGPathCreateWithRoundedRect(outer, 4.0, 4.0, NULL);
        CGContextSetRGBFillColor(ctx, 0.14, 0.17, 0.23, 1.0);
        CGContextAddPath(ctx, p);
        CGContextFillPath(ctx);
        if (_active)
            CGContextSetRGBStrokeColor(ctx, 0.28, 0.66, 1.0, 1.0);
        else
            CGContextSetRGBStrokeColor(ctx, 0.38, 0.46, 0.60, 0.85);
        CGContextSetLineWidth(ctx, _active ? 1.8 : 1.0);
        CGContextAddPath(ctx, p);
        CGContextStrokePath(ctx);
        CGPathRelease(p);
    }
    NSRect inner = _bordered ? NSInsetRect(self.bounds, 4.0, 4.0) : self.bounds;
    if (inner.size.width > 0.0 && inner.size.height > 0.0)
        [self drawWellInside:inner];
}

@end

/* --- NSClipView & NSScrollView --- */

@implementation NSClipView {
    NSView *_documentView;
    BOOL _drawsBackground;
    NSColor *_backgroundColor;
}

@synthesize drawsBackground = _drawsBackground;
@synthesize backgroundColor = _backgroundColor;

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        _drawsBackground = YES;
        _backgroundColor = KAK_RETAIN([NSColor controlBackgroundColor]);
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self && coder) {
        _drawsBackground = YES;
        id bg = [coder decodeObjectForKey:@"NSBGColor"];
        if ([bg isKindOfClass:[NSColor class]]) {
            NSColor *nb = [(NSColor *)bg copy];
            KAK_RELEASE(_backgroundColor);
            _backgroundColor = nb;
        } else if (!_backgroundColor) {
            _backgroundColor = KAK_RETAIN([NSColor controlBackgroundColor]);
        }
        id dv = [coder decodeObjectForKey:@"NSDocView"];
        if ([dv isKindOfClass:[NSView class]])
            [self setDocumentView:(NSView *)dv];
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_documentView);
    KAK_RELEASE(_backgroundColor);
    KAK_SUPER_DEALLOC();
}

- (BOOL)isFlipped { return _documentView ? [_documentView isFlipped] : NO; }
- (NSView *)documentView { return _documentView; }

- (void)setDocumentView:(NSView *)documentView
{
    if (_documentView == documentView) return;
    if (_documentView && _documentView.superview == self)
        [_documentView removeFromSuperview];
    KAK_RELEASE(_documentView);
    _documentView = KAK_RETAIN(documentView);
    if (_documentView) {
        if (_documentView.superview != self)
            [self addSubview:_documentView];
    }
    [self setNeedsDisplay:YES];
}

- (NSRect)documentVisibleRect { return self.bounds; }

- (void)scrollToPoint:(NSPoint)newOrigin
{
    NSRect b = self.bounds;
    CGFloat maxX = 0.0, maxY = 0.0;
    if (_documentView) {
        maxX = fmax(0.0, _documentView.frame.size.width - b.size.width);
        maxY = fmax(0.0, _documentView.frame.size.height - b.size.height);
    }
    if (newOrigin.x < 0.0) newOrigin.x = 0.0;
    if (newOrigin.y < 0.0) newOrigin.y = 0.0;
    if (newOrigin.x > maxX) newOrigin.x = maxX;
    if (newOrigin.y > maxY) newOrigin.y = maxY;
    b.origin = newOrigin;
    [self setBounds:b];
}

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    if (!_drawsBackground || !_backgroundColor) return;
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    if (!ctx) return;
    CGContextSetRGBFillColor(ctx, _backgroundColor.redComponent, _backgroundColor.greenComponent,
                             _backgroundColor.blueComponent, _backgroundColor.alphaComponent);
    CGContextFillRect(ctx, NSRectToCGRect(self.bounds));
}

@end

@implementation NSScrollView {
    NSClipView *_contentView;
    BOOL _hasVerticalScroller;
    BOOL _hasHorizontalScroller;
    BOOL _autohidesScrollers;
    BOOL _drawsBackground;
    NSColor *_backgroundColor;
    NSBorderType _borderType;
}

@synthesize hasVerticalScroller = _hasVerticalScroller;
@synthesize hasHorizontalScroller = _hasHorizontalScroller;
@synthesize autohidesScrollers = _autohidesScrollers;
@synthesize drawsBackground = _drawsBackground;
@synthesize backgroundColor = _backgroundColor;
@synthesize borderType = _borderType;

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        _hasVerticalScroller = YES;
        _autohidesScrollers = YES;
        _drawsBackground = YES;
        _borderType = NSBezelBorder;
        _backgroundColor = KAK_RETAIN([NSColor controlBackgroundColor]);
        _contentView = [[NSClipView alloc] initWithFrame:NSMakeRect(0.0, 0.0, frameRect.size.width, frameRect.size.height)];
        [self addSubview:_contentView];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self && coder) {
        _hasVerticalScroller = YES;
        _autohidesScrollers = YES;
        _drawsBackground = YES;
        _borderType = NSBezelBorder;
        if (!_backgroundColor)
            _backgroundColor = KAK_RETAIN([NSColor controlBackgroundColor]);
        id cv = [coder decodeObjectForKey:@"NSContentView"];
        if (![cv isKindOfClass:[NSClipView class]]) {
            for (NSView *sub in self.subviews) {
                if ([sub isKindOfClass:[NSClipView class]] && sub != _contentView) {
                    cv = sub;
                    break;
                }
            }
        }
        if ([cv isKindOfClass:[NSClipView class]]) {
            if (_contentView && _contentView != cv) {
                if (_contentView.superview == self)
                    [_contentView removeFromSuperview];
                KAK_RELEASE(_contentView);
                _contentView = nil;
            }
            if (_contentView != cv) {
                _contentView = KAK_RETAIN((NSClipView *)cv);
                if (_contentView.superview != self)
                    [self addSubview:_contentView];
            }
        } else if (!_contentView) {
            _contentView = [[NSClipView alloc] initWithFrame:self.bounds];
            [self addSubview:_contentView];
        }
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_contentView);
    KAK_RELEASE(_backgroundColor);
    KAK_SUPER_DEALLOC();
}

- (NSClipView *)contentView { return _contentView; }

- (void)setContentView:(NSClipView *)contentView
{
    if (_contentView == contentView) return;
    if (_contentView && _contentView.superview == self)
        [_contentView removeFromSuperview];
    KAK_RELEASE(_contentView);
    _contentView = KAK_RETAIN(contentView);
    if (_contentView) {
        _contentView.frame = self.bounds;
        [self addSubview:_contentView];
    }
}

- (NSView *)documentView { return _contentView.documentView; }
- (void)setDocumentView:(NSView *)documentView
{
    if (!_contentView) {
        _contentView = [[NSClipView alloc] initWithFrame:self.bounds];
        [self addSubview:_contentView];
    }
    _contentView.documentView = documentView;
}

- (NSRect)documentVisibleRect { return _contentView ? _contentView.documentVisibleRect : self.bounds; }

- (void)setFrame:(NSRect)frame
{
    [super setFrame:frame];
    if (_contentView)
        _contentView.frame = NSMakeRect(0.0, 0.0, frame.size.width, frame.size.height);
}

- (void)scrollWheel:(NSEvent *)event
{
    if (!_contentView || !event) return;
    NSPoint cur = _contentView.bounds.origin;
    cur.y -= event.scrollingDeltaY * 12.0;
    [_contentView scrollToPoint:cur];
}

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    if (!ctx) return;
    if (_drawsBackground && _backgroundColor) {
        CGContextSetRGBFillColor(ctx, _backgroundColor.redComponent, _backgroundColor.greenComponent,
                                 _backgroundColor.blueComponent, _backgroundColor.alphaComponent);
        CGContextFillRect(ctx, NSRectToCGRect(self.bounds));
    }
    if (_borderType != NSNoBorder) {
        CGContextSetRGBStrokeColor(ctx, 0.28, 0.34, 0.44, 0.90);
        CGContextSetLineWidth(ctx, 1.0);
        CGContextStrokeRect(ctx, CGRectInset(NSRectToCGRect(self.bounds), 0.5, 0.5));
    }
}

@end

/* --- NSTableColumn, NSTableCellView & NSTableView --- */

@implementation NSTableColumn

- (instancetype)initWithIdentifier:(NSUserInterfaceItemIdentifier)identifier
{
    self = [super init];
    if (self) {
        _identifier = [identifier copy] ?: @"";
        _title = @"";
        _width = 160.0;
        _minWidth = 40.0;
        _maxWidth = 1000.0;
        _editable = YES;
        _headerCell = [[NSTableHeaderCell alloc] init];
    }
    return self;
}

- (instancetype)init { return [self initWithIdentifier:@""]; }

- (instancetype)initWithCoder:(NSCoder *)coder
{
    NSString *ident = [coder decodeObjectForKey:@"NSIdentifier"];
    self = [self initWithIdentifier:([ident isKindOfClass:[NSString class]] ? ident : @"")];
    if (self && coder) {
        if ([coder containsValueForKey:@"NSWidth"]) _width = (CGFloat)[coder decodeDoubleForKey:@"NSWidth"];
        if ([coder containsValueForKey:@"NSMinWidth"]) _minWidth = (CGFloat)[coder decodeDoubleForKey:@"NSMinWidth"];
        if ([coder containsValueForKey:@"NSMaxWidth"]) _maxWidth = (CGFloat)[coder decodeDoubleForKey:@"NSMaxWidth"];
        if ([coder containsValueForKey:@"NSIsEditable"]) _editable = [coder decodeBoolForKey:@"NSIsEditable"];
        if ([coder containsValueForKey:@"NSResizingMask"]) _resizingMask = (NSUInteger)[coder decodeIntegerForKey:@"NSResizingMask"];
        id hc = [coder decodeObjectForKey:@"NSHeaderCell"];
        if ([hc isKindOfClass:[NSTableHeaderCell class]]) {
            KAK_RELEASE(_headerCell);
            _headerCell = KAK_RETAIN((NSTableHeaderCell *)hc);
            if (_headerCell.title.length > 0u)
                self.title = _headerCell.title;
        }
        id dc = [coder decodeObjectForKey:@"NSDataCell"];
        if ([dc isKindOfClass:[NSCell class]])
            _dataCell = KAK_RETAIN((NSCell *)dc);
        id tv = [coder decodeObjectForKey:@"NSTableView"];
        if ([tv isKindOfClass:[NSTableView class]])
            _tableView = (NSTableView *)tv;
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    if (_identifier) [coder encodeObject:_identifier forKey:@"NSIdentifier"];
    [coder encodeDouble:(double)_width forKey:@"NSWidth"];
}

- (void)dealloc
{
    KAK_RELEASE(_identifier);
    KAK_RELEASE(_title);
    KAK_RELEASE(_headerCell);
    KAK_RELEASE(_dataCell);
    KAK_SUPER_DEALLOC();
}

@end

@implementation NSTableCellView

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self) {
        if (!_textField) {
            for (NSView *sub in self.subviews) {
                if ([sub isKindOfClass:[NSTextField class]]) {
                    _textField = (NSTextField *)sub;
                    break;
                }
            }
        }
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_objectValue);
    KAK_SUPER_DEALLOC();
}

@end

@implementation NSTableView {
    __unsafe_unretained id<NSTableViewDataSource> _dataSource;
    __unsafe_unretained id<NSTableViewDelegate> _delegate;
    NSMutableArray *_columns;
    NSMutableDictionary *_registeredNibs; /* NSUserInterfaceItemIdentifier -> NSNib */
    NSMutableArray *_rowViews;            /* NSArray<NSView *> materialized cell views */
    CGFloat _rowHeight;
    NSSize _intercellSpacing;
    NSInteger _numberOfRows;
    NSInteger _selectedRow;
    NSInteger _clickedRow;
    NSInteger _clickedColumn;
    SEL _doubleAction;
    NSColor *_backgroundColor;
    BOOL _usesAlternatingRowBackgroundColors;
    BOOL _reloading;
}

@synthesize dataSource = _dataSource;
@synthesize delegate = _delegate;
@synthesize rowHeight = _rowHeight;
@synthesize intercellSpacing = _intercellSpacing;
@synthesize numberOfRows = _numberOfRows;
@synthesize selectedRow = _selectedRow;
@synthesize clickedRow = _clickedRow;
@synthesize clickedColumn = _clickedColumn;
@synthesize doubleAction = _doubleAction;
@synthesize backgroundColor = _backgroundColor;
@synthesize usesAlternatingRowBackgroundColors = _usesAlternatingRowBackgroundColors;

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        _columns = [[NSMutableArray alloc] init];
        _registeredNibs = [[NSMutableDictionary alloc] init];
        _rowViews = [[NSMutableArray alloc] init];
        _rowHeight = 22.0;
        _intercellSpacing = NSMakeSize(3.0, 2.0);
        _selectedRow = -1;
        _clickedRow = -1;
        _clickedColumn = -1;
        _backgroundColor = KAK_RETAIN([NSColor controlBackgroundColor]);
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self) {
        if (!_columns) _columns = [[NSMutableArray alloc] init];
        if (!_registeredNibs) _registeredNibs = [[NSMutableDictionary alloc] init];
        if (!_rowViews) _rowViews = [[NSMutableArray alloc] init];
        _rowHeight = 22.0;
        _intercellSpacing = NSMakeSize(3.0, 2.0);
        _selectedRow = -1;
        _clickedRow = -1;
        _clickedColumn = -1;
        if (!_backgroundColor)
            _backgroundColor = KAK_RETAIN([NSColor controlBackgroundColor]);

        if (coder) {
            if ([coder containsValueForKey:@"NSRowHeight"]) {
                CGFloat rh = (CGFloat)[coder decodeDoubleForKey:@"NSRowHeight"];
                if (isfinite((double)rh) && rh > 4.0 && rh < 4096.0) _rowHeight = rh;
            }
            if ([coder containsValueForKey:@"NSIntercellSpacingWidth"]) {
                CGFloat sw = (CGFloat)[coder decodeDoubleForKey:@"NSIntercellSpacingWidth"];
                if (isfinite((double)sw) && sw >= 0.0 && sw < 512.0) _intercellSpacing.width = sw;
            }
            if ([coder containsValueForKey:@"NSIntercellSpacingHeight"]) {
                CGFloat sh = (CGFloat)[coder decodeDoubleForKey:@"NSIntercellSpacingHeight"];
                if (isfinite((double)sh) && sh >= 0.0 && sh < 512.0) _intercellSpacing.height = sh;
            }
            id bg = [coder decodeObjectForKey:@"NSBackgroundColor"];
            if ([bg isKindOfClass:[NSColor class]]) {
                NSColor *nb = [(NSColor *)bg copy];
                KAK_RELEASE(_backgroundColor);
                _backgroundColor = nb;
            }
            NSArray *cols = [coder decodeObjectForKey:@"NSTableColumns"];
            if ([cols isKindOfClass:[NSArray class]]) {
                for (id c in cols) {
                    if ([c isKindOfClass:[NSTableColumn class]])
                        [self addTableColumn:(NSTableColumn *)c];
                }
            }
            NSDictionary *nibs = [coder decodeObjectForKey:@"NSTableViewArchivedReusableViewsKey"];
            if ([nibs isKindOfClass:[NSDictionary class]]) {
                for (id k in nibs) {
                    id v = nibs[k];
                    if ([k isKindOfClass:[NSString class]] && [v isKindOfClass:[NSNib class]])
                        _registeredNibs[k] = v;
                }
            }
            id ds = [coder decodeObjectForKey:@"NSDataSource"];
            if (ds) _dataSource = ds;
            id del = [coder decodeObjectForKey:@"NSDelegate"];
            if (del) _delegate = del;
        }
    }
    return self;
}

- (void)dealloc
{
    for (NSTableColumn *col in _columns) {
        if (col.tableView == self)
            col.tableView = nil;
    }
    KAK_RELEASE(_columns);
    KAK_RELEASE(_registeredNibs);
    KAK_RELEASE(_rowViews);
    KAK_RELEASE(_backgroundColor);
    KAK_SUPER_DEALLOC();
}

- (BOOL)isFlipped { return YES; }
- (NSArray *)tableColumns { return [NSArray arrayWithArray:_columns]; }

- (void)addTableColumn:(NSTableColumn *)tableColumn
{
    if (!tableColumn) return;
    tableColumn.tableView = self;
    [_columns addObject:tableColumn];
}

- (void)removeTableColumn:(NSTableColumn *)tableColumn
{
    if (!tableColumn) return;
    tableColumn.tableView = nil;
    [_columns removeObject:tableColumn];
}

- (void)registerNib:(NSNib *)nib forIdentifier:(NSUserInterfaceItemIdentifier)identifier
{
    if (!identifier) return;
    if (nib)
        _registeredNibs[identifier] = nib;
    else
        [_registeredNibs removeObjectForKey:identifier];
}

- (NSView *)makeViewWithIdentifier:(NSUserInterfaceItemIdentifier)identifier owner:(id)owner
{
    if (identifier.length > 0u) {
        NSNib *nib = _registeredNibs[identifier];
        if (nib) {
            NSArray *tops = nil;
            if ([nib instantiateWithOwner:owner topLevelObjects:&tops]) {
                for (id obj in tops) {
                    if ([obj isKindOfClass:[NSTableCellView class]]) {
                        NSTableCellView *cell = (NSTableCellView *)obj;
                        cell.identifier = identifier;
                        return cell;
                    }
                }
                for (id obj in tops) {
                    if ([obj isKindOfClass:[NSView class]]) {
                        NSView *v = (NSView *)obj;
                        v.identifier = identifier;
                        return v;
                    }
                }
            }
        }
    }
    /* Default clean-room NSTableCellView with embedded label NSTextField. */
    CGFloat w = self.bounds.size.width > 16.0 ? self.bounds.size.width : 180.0;
    NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0.0, 0.0, w, _rowHeight)];
    cell.identifier = identifier;
    NSTextField *tf = [NSTextField labelWithString:@""];
    tf.frame = NSMakeRect(6.0, 0.0, fmax(10.0, w - 12.0), _rowHeight);
    [cell addSubview:tf];
    cell.textField = tf;
    return KAK_AUTORELEASE(cell);
}

- (NSRect)rectOfRow:(NSInteger)row
{
    CGFloat step = _rowHeight + _intercellSpacing.height;
    return NSMakeRect(0.0, (CGFloat)row * step, self.bounds.size.width, _rowHeight);
}

- (void)reloadData
{
    if (_reloading)
        return;
    _reloading = YES;

    NSArray *oldRows = [NSArray arrayWithArray:_rowViews];
    [_rowViews removeAllObjects];
    for (NSView *rv in oldRows)
        [rv removeFromSuperview];

    NSInteger rows = 0;
    if (_dataSource && [_dataSource respondsToSelector:@selector(numberOfRowsInTableView:)])
        rows = [_dataSource numberOfRowsInTableView:self];
    if (rows < 0) rows = 0;
    if (rows > 65536) rows = 65536;
    _numberOfRows = rows;
    if (_selectedRow >= _numberOfRows)
        _selectedRow = -1;

    CGFloat step = _rowHeight + _intercellSpacing.height;
    if (!isfinite((double)step) || step <= 0.0) step = 24.0;
    CGFloat totalH = fmax(self.frame.size.height, (CGFloat)_numberOfRows * step);
    if (fabs(totalH - self.frame.size.height) > 0.5)
        [self setFrameSize:NSMakeSize(self.frame.size.width, totalH)];

    NSArray *cols = (_columns.count > 0u)
                        ? [NSArray arrayWithArray:_columns]
                        : @[ KAK_AUTORELEASE([[NSTableColumn alloc] initWithIdentifier:@"col0"]) ];
    for (NSInteger r = 0; r < _numberOfRows; r++) {
        CGFloat x = 0.0;
        for (NSUInteger c = 0u; c < cols.count; c++) {
            NSTableColumn *col = cols[c];
            CGFloat cw = (cols.count == 1u && self.bounds.size.width > 0.0) ? self.bounds.size.width : col.width;
            NSView *cell = nil;
            if (_delegate && [_delegate respondsToSelector:@selector(tableView:viewForTableColumn:row:)]) {
                cell = [_delegate tableView:self viewForTableColumn:col row:r];
            } else if (_dataSource && [_dataSource respondsToSelector:@selector(tableView:objectValueForTableColumn:row:)]) {
                id val = [_dataSource tableView:self objectValueForTableColumn:col row:r];
                NSView *made = [self makeViewWithIdentifier:col.identifier owner:self];
                if ([made isKindOfClass:[NSTableCellView class]]) {
                    NSTableCellView *tcv = (NSTableCellView *)made;
                    tcv.objectValue = val;
                    if (tcv.textField) {
                        if ([val isKindOfClass:[NSString class]])
                            tcv.textField.stringValue = (NSString *)val;
                        else if (val)
                            tcv.textField.stringValue = [val description];
                    }
                }
                cell = made;
            }
            if (cell && [cell isKindOfClass:[NSView class]]) {
                cell.frame = NSMakeRect(x, (CGFloat)r * step, cw, _rowHeight);
                if ([cell isKindOfClass:[NSTableCellView class]]) {
                    NSTableCellView *tcv = (NSTableCellView *)cell;
                    if (tcv.textField)
                        tcv.textField.frame = NSMakeRect(6.0, 0.0, fmax(4.0, cw - 12.0), _rowHeight);
                }
                [self addSubview:cell];
                [_rowViews addObject:cell];
            }
            x += cw + _intercellSpacing.width;
        }
    }

    _reloading = NO;
    [self setNeedsDisplay:YES];
    if (self.window)
        [self.window kidoPublishSemanticTree];
}

- (NSIndexSet *)selectedRowIndexes
{
    if (_selectedRow < 0 || _selectedRow >= _numberOfRows)
        return [NSIndexSet indexSet];
    return [NSIndexSet indexSetWithIndex:(NSUInteger)_selectedRow];
}

- (void)notifySelectionChanged
{
    NSNotification *n = [NSNotification notificationWithName:NSTableViewSelectionDidChangeNotification object:self];
    if (_delegate && [_delegate respondsToSelector:@selector(tableViewSelectionDidChange:)])
        [_delegate tableViewSelectionDidChange:n];
    [[NSNotificationCenter defaultCenter] postNotification:n];
}

- (void)selectRowIndexes:(NSIndexSet *)indexes byExtendingSelection:(BOOL)extend
{
    (void)extend;
    NSInteger next = -1;
    if (indexes && indexes.count > 0u) {
        NSUInteger idx = indexes.firstIndex;
        if (idx < (NSUInteger)_numberOfRows && idx <= (NSUInteger)INT32_MAX)
            next = (NSInteger)idx;
    }
    if (next < 0 || next >= _numberOfRows) next = -1;
    if (next != _selectedRow) {
        _selectedRow = next;
        [self setNeedsDisplay:YES];
        [self notifySelectionChanged];
        if (self.window) [self.window kidoPublishSemanticTree];
    }
}

- (void)deselectRow:(NSInteger)row
{
    if (_selectedRow == row) {
        _selectedRow = -1;
        [self setNeedsDisplay:YES];
        [self notifySelectionChanged];
        if (self.window) [self.window kidoPublishSemanticTree];
    }
}

- (void)deselectAll:(id)sender
{
    (void)sender;
    if (_selectedRow >= 0) {
        _selectedRow = -1;
        [self setNeedsDisplay:YES];
        [self notifySelectionChanged];
        if (self.window) [self.window kidoPublishSemanticTree];
    }
}

- (void)mouseDown:(NSEvent *)event
{
    if (!self.isEnabled || !event) return;
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    /* convertPoint:fromView: already returns top-down Y for isFlipped == YES. */
    CGFloat y = local.y;
    CGFloat step = _rowHeight + _intercellSpacing.height;
    NSInteger row = -1;
    if (isfinite((double)y) && isfinite((double)step) && step > 0.0) {
        double q = floor((double)y / (double)step);
        if (isfinite(q) && q >= 0.0 && q < (double)_numberOfRows)
            row = (NSInteger)q;
    }
    if (row >= 0 && row < _numberOfRows) {
        _clickedRow = row;
        _clickedColumn = 0;
        BOOL allow = YES;
        if (_delegate && [_delegate respondsToSelector:@selector(tableView:shouldSelectRow:)])
            allow = [_delegate tableView:self shouldSelectRow:row];
        if (allow)
            [self selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
        [self sendAction:self.action to:self.target];
    } else {
        _clickedRow = -1;
        [self deselectAll:nil];
    }
}

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    if (!ctx) return;

    if (_backgroundColor) {
        CGContextSetRGBFillColor(ctx, _backgroundColor.redComponent, _backgroundColor.greenComponent,
                                 _backgroundColor.blueComponent, _backgroundColor.alphaComponent);
        CGContextFillRect(ctx, NSRectToCGRect(self.bounds));
    }

    CGFloat step = _rowHeight + _intercellSpacing.height;
    for (NSInteger r = 0; r < _numberOfRows; r++) {
        CGRect rr = CGRectMake(0.0, (CGFloat)r * step, self.bounds.size.width, _rowHeight);
        if (r == _selectedRow) {
            NSColor *sel = [NSColor selectedContentBackgroundColor];
            CGContextSetRGBFillColor(ctx, sel.redComponent, sel.greenComponent, sel.blueComponent, 0.90);
            CGContextFillRect(ctx, rr);
        } else if (_usesAlternatingRowBackgroundColors && (r & 1)) {
            CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 0.04);
            CGContextFillRect(ctx, rr);
        }
    }
}

@end

/* --- NSStackView --- */

@implementation NSStackView {
    NSUserInterfaceLayoutOrientation _orientation;
    CGFloat _spacing;
    NSMutableArray *_arranged;
}

@synthesize orientation = _orientation;
@synthesize spacing = _spacing;

+ (instancetype)stackViewWithViews:(NSArray *)views
{
    NSStackView *sv = [[self alloc] initWithFrame:NSZeroRect];
    for (NSView *v in views)
        [sv addArrangedSubview:v];
    [sv layout];
    return KAK_AUTORELEASE(sv);
}

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        _orientation = NSUserInterfaceLayoutOrientationHorizontal;
        _spacing = 8.0;
        _arranged = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_arranged);
    KAK_SUPER_DEALLOC();
}

- (NSArray *)arrangedSubviews { return [NSArray arrayWithArray:_arranged]; }
- (NSArray *)views { return [self arrangedSubviews]; }

- (void)addArrangedSubview:(NSView *)view
{
    if (!view) return;
    if (![_arranged containsObject:view])
        [_arranged addObject:view];
    if (view.superview != self)
        [self addSubview:view];
    [self layout];
}

- (void)removeArrangedSubview:(NSView *)view
{
    if (!view) return;
    [_arranged removeObject:view];
    [self layout];
}

- (void)layout
{
    [super layout];
    CGFloat cursor = 0.0;
    for (NSView *v in _arranged) {
        if (v.isHidden) continue;
        NSRect f = v.frame;
        if (_orientation == NSUserInterfaceLayoutOrientationHorizontal) {
            f.origin.x = cursor;
            f.origin.y = floor((self.bounds.size.height - f.size.height) * 0.5);
            cursor += f.size.width + _spacing;
        } else {
            f.origin.x = 0.0;
            f.origin.y = cursor;
            cursor += f.size.height + _spacing;
        }
        v.frame = f;
    }
}

@end
