/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room NSView, NSControl, NSButton, and NSTextField implementations.
 * Uses CoreGraphics for crisp vector controls and CoreText (HarfBuzz 15+ Slug
 * Metal MSL / hb-raster) for EN/ZH/JA text labels and editable fields.
 */
#import "KidoAppKitInternal.h"

#include <math.h>
#include <objc/message.h>
#include <string.h>

/* --- Shared CoreText Label Helper --- */

void KidoAKDrawCTText(CGContextRef ctx,
                      NSString *text,
                      NSFont *font,
                      NSColor *color,
                      NSRect rect,
                      NSTextAlignment align)
{
    if (!ctx || !text || text.length == 0u) return;
    NSFont *useFont = font ?: [NSFont systemFontOfSize:13.0];
    NSColor *useCol = color ?: [NSColor labelColor];

    NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
    attrs[NSFontAttributeName] = useFont;
    attrs[NSForegroundColorAttributeName] = useCol;
    NSAttributedString *as = [[NSAttributedString alloc] initWithString:text attributes:attrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)as);
    KAK_RELEASE(as);
    if (!line) return;

    CGFloat asc = 0.0, desc = 0.0, lead = 0.0;
    double w = CTLineGetTypographicBounds(line, &asc, &desc, &lead);
    CGFloat x = rect.origin.x;
    if (align == NSTextAlignmentCenter)
        x = rect.origin.x + (rect.size.width - (CGFloat)w) * 0.5;
    else if (align == NSTextAlignmentRight)
        x = rect.origin.x + rect.size.width - (CGFloat)w;
    CGFloat textH = asc + desc;
    CGFloat baseY = rect.origin.y + (rect.size.height - textH) * 0.5 + desc;

    CGContextSaveGState(ctx);
    CGContextSetRGBFillColor(ctx, useCol.redComponent, useCol.greenComponent,
                             useCol.blueComponent, useCol.alphaComponent);
    CGContextSetTextPosition(ctx, x, baseY);
    CTLineDraw(line, ctx);
    CGContextRestoreGState(ctx);
    CFRelease(line);
}

/* --- NSTrackingArea --- */

@implementation NSTrackingArea {
    NSRect _rect;
    NSTrackingAreaOptions _options;
    __unsafe_unretained id _owner;
    NSDictionary *_userInfo;
}

@synthesize rect = _rect;
@synthesize options = _options;
@synthesize owner = _owner;
@synthesize userInfo = _userInfo;

- (instancetype)initWithRect:(NSRect)rect
                     options:(NSTrackingAreaOptions)options
                       owner:(id)owner
                    userInfo:(NSDictionary *)userInfo
{
    self = [super init];
    if (self) {
        _rect = rect;
        _options = options;
        _owner = owner;
        _userInfo = userInfo ? [userInfo copy] : nil;
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    NSRect r = (coder && [coder containsValueForKey:@"NSRect"]) ? [coder decodeRectForKey:@"NSRect"] : NSZeroRect;
    NSTrackingAreaOptions opts = coder ? (NSTrackingAreaOptions)[coder decodeIntegerForKey:@"NSOptions"] : 0u;
    id own = coder ? [coder decodeObjectForKey:@"NSOwner"] : nil;
    id ui = coder ? [coder decodeObjectForKey:@"NSUserInfo"] : nil;
    return [self initWithRect:r
                      options:opts
                        owner:own
                     userInfo:([ui isKindOfClass:[NSDictionary class]] ? (NSDictionary *)ui : nil)];
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    if (!coder) return;
    [coder encodeRect:_rect forKey:@"NSRect"];
    [coder encodeInteger:(NSInteger)_options forKey:@"NSOptions"];
    if (_userInfo) [coder encodeObject:_userInfo forKey:@"NSUserInfo"];
}

- (id)copyWithZone:(NSZone *)zone
{
    return [[NSTrackingArea allocWithZone:zone] initWithRect:_rect options:_options owner:_owner userInfo:_userInfo];
}

- (void)dealloc
{
    KAK_RELEASE(_userInfo);
    KAK_SUPER_DEALLOC();
}

@end

/* --- NSView --- */

@implementation NSView {
    NSRect _frame;
    NSRect _bounds;
    BOOL _hidden;
    CGFloat _alphaValue;
    NSInteger _tag;
    NSString *_identifier;
    __unsafe_unretained NSView *_superview;
    NSMutableArray *_subviews;
    __unsafe_unretained NSWindow *_window;
    BOOL _wantsLayer;
    CALayer *_layer;
    NSShadow *_shadow;
    BOOL _needsDisplay;
    NSAutoresizingMaskOptions _autoresizingMask;
    BOOL _translatesAutoresizingMaskIntoConstraints;
    NSMutableArray *_constraints;
    NSMutableArray *_trackingAreas;
    NSFocusRingType _focusRingType;
    NSString *_accessibilityLabel;
    NSAccessibilityRole _accessibilityRole;
    id _accessibilityValue;
}

@synthesize hidden = _hidden;
@synthesize alphaValue = _alphaValue;
@synthesize tag = _tag;
@synthesize identifier = _identifier;
@synthesize superview = _superview;
@synthesize window = _window;
@synthesize wantsLayer = _wantsLayer;
@synthesize shadow = _shadow;
@synthesize needsDisplay = _needsDisplay;
@synthesize autoresizingMask = _autoresizingMask;
@synthesize translatesAutoresizingMaskIntoConstraints = _translatesAutoresizingMaskIntoConstraints;
@synthesize focusRingType = _focusRingType;
@synthesize accessibilityLabel = _accessibilityLabel;
@synthesize accessibilityRole = _accessibilityRole;
@synthesize accessibilityValue = _accessibilityValue;

- (instancetype)init { return [self initWithFrame:NSZeroRect]; }

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super init];
    if (self) {
        _frame = frameRect;
        _bounds = NSMakeRect(0.0, 0.0, frameRect.size.width, frameRect.size.height);
        _alphaValue = 1.0;
        _subviews = [[NSMutableArray alloc] init];
        _constraints = [[NSMutableArray alloc] init];
        _trackingAreas = [[NSMutableArray alloc] init];
        _translatesAutoresizingMaskIntoConstraints = YES;
        _needsDisplay = YES;
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    NSRect f = NSZeroRect;
    if (coder) {
        if ([coder containsValueForKey:@"NSFrame"]) {
            f = [coder decodeRectForKey:@"NSFrame"];
        } else if ([coder containsValueForKey:@"NSFrameSize"]) {
            NSSize sz = [coder decodeSizeForKey:@"NSFrameSize"];
            f = NSMakeRect(0.0, 0.0, sz.width, sz.height);
        }
    }
    self = [self initWithFrame:f];
    if (self && coder) {
        NSInteger vflags = [coder decodeIntegerForKey:@"NSvFlags"];
        _autoresizingMask = (NSAutoresizingMaskOptions)(vflags & 0x3Fu);
        if ([coder containsValueForKey:@"NSDoNotTranslateAutoresizingMask"])
            _translatesAutoresizingMaskIntoConstraints = ![coder decodeBoolForKey:@"NSDoNotTranslateAutoresizingMask"];
        if ([coder containsValueForKey:@"NSHidden"])
            _hidden = [coder decodeBoolForKey:@"NSHidden"];
        if ([coder containsValueForKey:@"NSTag"])
            _tag = [coder decodeIntegerForKey:@"NSTag"];
        id ident = [coder decodeObjectForKey:@"NSUserInterfaceItemIdentifier"];
        if ([ident isKindOfClass:[NSString class]])
            _identifier = [ident copy];
        NSArray *subs = [coder decodeObjectForKey:@"NSSubviews"];
        if ([subs isKindOfClass:[NSArray class]]) {
            for (id s in subs) {
                if ([s isKindOfClass:[NSView class]])
                    [self addSubview:(NSView *)s];
            }
        }
        NSArray *cons = [coder decodeObjectForKey:@"NSViewConstraints"];
        if ([cons isKindOfClass:[NSArray class]]) {
            for (id c in cons) {
                if ([c isKindOfClass:[NSLayoutConstraint class]])
                    [self addConstraint:(NSLayoutConstraint *)c];
            }
        }
    }
    return self;
}

- (void)dealloc
{
    SEL setOwnerSel = sel_registerName("_setOwner:");
    for (id c in _constraints) {
        if ([c respondsToSelector:setOwnerSel])
            ((void (*)(id, SEL, id))objc_msgSend)(c, setOwnerSel, nil);
    }
    KidoAKDetachConstraintsForView(self);
    if (_window)
        [_window kidoWillRemoveView:self];
    if (_layer && [_layer isKindOfClass:[CAMetalLayer class]])
        [KidoAKMetalHost unbindLayer:(CAMetalLayer *)_layer];
    for (NSView *sub in _subviews) {
        [sub kidoSetSuperview:nil];
        [sub kidoSetWindow:nil];
    }
    KAK_RELEASE(_subviews);
    KAK_RELEASE(_constraints);
    KAK_RELEASE(_trackingAreas);
    KAK_RELEASE(_layer);
    KAK_RELEASE(_shadow);
    KAK_RELEASE(_identifier);
    KAK_RELEASE(_accessibilityLabel);
    KAK_RELEASE(_accessibilityRole);
    KAK_RELEASE(_accessibilityValue);
    KAK_SUPER_DEALLOC();
}

- (BOOL)isFlipped { return NO; }
- (NSRect)frame { return _frame; }
- (NSRect)bounds { return _bounds; }

- (NSArray *)trackingAreas
{
    return [NSArray arrayWithArray:_trackingAreas];
}

- (void)addTrackingArea:(NSTrackingArea *)trackingArea
{
    if (!trackingArea) return;
    if (![_trackingAreas containsObject:trackingArea])
        [_trackingAreas addObject:trackingArea];
}

- (void)removeTrackingArea:(NSTrackingArea *)trackingArea
{
    if (!trackingArea) return;
    [_trackingAreas removeObject:trackingArea];
}

- (void)updateTrackingAreas
{
}

- (NSSize)intrinsicContentSize
{
    return NSMakeSize(-1.0, -1.0);
}

- (void)invalidateIntrinsicContentSize
{
    [self setNeedsDisplay:YES];
}

- (NSAppearance *)effectiveAppearance
{
    if (_window) return [_window effectiveAppearance];
    return [NSAppearance currentAppearance];
}

- (void)viewDidChangeEffectiveAppearance
{
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    (void)event;
    return NO;
}

- (BOOL)mouseDownCanMoveWindow
{
    return YES;
}

- (void)setBoundsSize:(NSSize)newSize
{
    _bounds.size = newSize;
    [self setNeedsDisplay:YES];
}

- (void)setFrameOrigin:(NSPoint)newOrigin
{
    [self setFrame:NSMakeRect(newOrigin.x, newOrigin.y, _frame.size.width, _frame.size.height)];
}

- (void)setFrameSize:(NSSize)newSize
{
    [self setFrame:NSMakeRect(_frame.origin.x, _frame.origin.y, newSize.width, newSize.height)];
}

- (void)applyAutoresizingForOldSize:(NSSize)oldSz newSize:(NSSize)newSz
{
    CGFloat dw = newSz.width - oldSz.width;
    CGFloat dh = newSz.height - oldSz.height;
    if (fabs(dw) < 0.01 && fabs(dh) < 0.01) return;
    for (NSView *sub in _subviews) {
        if (!sub.translatesAutoresizingMaskIntoConstraints) continue;
        NSAutoresizingMaskOptions m = sub.autoresizingMask;
        if (m == NSViewNotSizable) continue;
        NSRect sf = sub.frame;
        if (m & NSViewWidthSizable) sf.size.width = fmax(0.0, sf.size.width + dw);
        else if (m & NSViewMinXMargin) sf.origin.x += dw;
        if (m & NSViewHeightSizable) sf.size.height = fmax(0.0, sf.size.height + dh);
        else if (m & NSViewMinYMargin) sf.origin.y += dh;
        sub.frame = sf;
    }
}

- (void)setFrame:(NSRect)frame
{
    NSSize oldSz = _frame.size;
    _frame = frame;
    _bounds.size = frame.size;
    if (_layer) {
        _layer.frame = NSRectToCGRect(_bounds);
        if ([_layer isKindOfClass:[CAMetalLayer class]]) {
            CGFloat sc = _window ? _window.backingScaleFactor : 1.0;
            [KidoAKMetalHost updateHostedLayerGeometry:(CAMetalLayer *)_layer view:self scale:sc];
        }
    }
    [self applyAutoresizingForOldSize:oldSz newSize:frame.size];
    if (_constraints.count > 0u)
        [self layout];
    [self setNeedsDisplay:YES];
}

- (NSArray *)constraints { return [NSArray arrayWithArray:_constraints]; }

- (void)addConstraint:(NSLayoutConstraint *)constraint
{
    if (constraint && ![_constraints containsObject:constraint]) {
        [_constraints addObject:constraint];
        SEL setOwnerSel = sel_registerName("_setOwner:");
        if ([constraint respondsToSelector:setOwnerSel])
            ((void (*)(id, SEL, id))objc_msgSend)(constraint, setOwnerSel, self);
        [self layout];
    }
}

- (void)addConstraints:(NSArray *)constraints
{
    BOOL added = NO;
    SEL setOwnerSel = sel_registerName("_setOwner:");
    for (id c in constraints) {
        if ([c isKindOfClass:[NSLayoutConstraint class]] && ![_constraints containsObject:c]) {
            [_constraints addObject:c];
            if ([c respondsToSelector:setOwnerSel])
                ((void (*)(id, SEL, id))objc_msgSend)(c, setOwnerSel, self);
            added = YES;
        }
    }
    if (added) [self layout];
}

- (void)removeConstraint:(NSLayoutConstraint *)constraint
{
    if (constraint) {
        SEL setOwnerSel = sel_registerName("_setOwner:");
        if ([constraint respondsToSelector:setOwnerSel])
            ((void (*)(id, SEL, id))objc_msgSend)(constraint, setOwnerSel, nil);
        [_constraints removeObject:constraint];
    }
}

/* Single-pass solver for common superview-relative pinning/size/center constraints. */
- (void)layout
{
    if (_constraints.count == 0u) return;
    CGFloat W = _bounds.size.width;
    CGFloat H = _bounds.size.height;
    if (W <= 0.0 && H <= 0.0) return;

    for (NSView *sub in _subviews) {
        BOOL hasL = NO, hasR = NO, hasT = NO, hasB = NO, hasW = NO, hasH = NO, hasCX = NO, hasCY = NO;
        CGFloat vL = 0, vR = 0, vT = 0, vB = 0, vW = 0, vH = 0, vCX = 0, vCY = 0;
        for (NSLayoutConstraint *c in _constraints) {
            if (!c.isActive) continue;
            if (c.firstItem == sub && c.secondItem == nil) {
                if (c.firstAttribute == NSLayoutAttributeWidth) { hasW = YES; vW = c.constant; }
                else if (c.firstAttribute == NSLayoutAttributeHeight) { hasH = YES; vH = c.constant; }
            } else if ((c.firstItem == sub && c.secondItem == self) ||
                       (c.firstItem == self && c.secondItem == sub)) {
                BOOL subFirst = (c.firstItem == sub);
                NSLayoutAttribute sa = subFirst ? c.firstAttribute : c.secondAttribute;
                NSLayoutAttribute pa = subFirst ? c.secondAttribute : c.firstAttribute;
                CGFloat sign = subFirst ? 1.0 : -1.0;
                CGFloat k = sign * c.constant;
                if ((sa == NSLayoutAttributeLeft || sa == NSLayoutAttributeLeading) &&
                    (pa == NSLayoutAttributeLeft || pa == NSLayoutAttributeLeading)) {
                    hasL = YES; vL = k;
                } else if ((sa == NSLayoutAttributeRight || sa == NSLayoutAttributeTrailing) &&
                           (pa == NSLayoutAttributeRight || pa == NSLayoutAttributeTrailing)) {
                    hasR = YES; vR = W + k;
                } else if (sa == NSLayoutAttributeTop && pa == NSLayoutAttributeTop) {
                    hasT = YES; vT = [self isFlipped] ? k : (H - k);
                } else if (sa == NSLayoutAttributeBottom && pa == NSLayoutAttributeBottom) {
                    hasB = YES; vB = [self isFlipped] ? (H + k) : -k;
                } else if (sa == NSLayoutAttributeWidth && pa == NSLayoutAttributeWidth) {
                    hasW = YES; vW = W * c.multiplier + k;
                } else if (sa == NSLayoutAttributeHeight && pa == NSLayoutAttributeHeight) {
                    hasH = YES; vH = H * c.multiplier + k;
                } else if (sa == NSLayoutAttributeCenterX && pa == NSLayoutAttributeCenterX) {
                    hasCX = YES; vCX = W * 0.5 + k;
                } else if (sa == NSLayoutAttributeCenterY && pa == NSLayoutAttributeCenterY) {
                    hasCY = YES; vCY = H * 0.5 + k;
                }
            }
        }
        if (hasL || hasR || hasT || hasB || hasW || hasH || hasCX || hasCY) {
            NSRect sf = sub.frame;
            if (hasW) sf.size.width = fmax(0.0, vW);
            if (hasH) sf.size.height = fmax(0.0, vH);
            if (hasL && hasR) { sf.origin.x = vL; sf.size.width = fmax(0.0, vR - vL); }
            else if (hasL) sf.origin.x = vL;
            else if (hasR) sf.origin.x = vR - sf.size.width;
            else if (hasCX) sf.origin.x = vCX - sf.size.width * 0.5;
            if ([self isFlipped]) {
                if (hasT && hasB) { sf.origin.y = vT; sf.size.height = fmax(0.0, vB - vT); }
                else if (hasT) sf.origin.y = vT;
                else if (hasB) sf.origin.y = vB - sf.size.height;
                else if (hasCY) sf.origin.y = vCY - sf.size.height * 0.5;
            } else {
                if (hasT && hasB) { sf.origin.y = vB; sf.size.height = fmax(0.0, vT - vB); }
                else if (hasB) sf.origin.y = vB;
                else if (hasT) sf.origin.y = vT - sf.size.height;
                else if (hasCY) sf.origin.y = vCY - sf.size.height * 0.5;
            }
            if (!NSEqualRects(sf, sub.frame))
                sub.frame = sf;
        }
    }
}

- (void)layoutSubtreeIfNeeded
{
    [self layout];
    for (NSView *sub in _subviews)
        [sub layoutSubtreeIfNeeded];
}

- (void)setBounds:(NSRect)bounds
{
    _bounds = bounds;
    _frame.size = bounds.size;
    [self setNeedsDisplay:YES];
}

- (NSArray *)subviews { return [NSArray arrayWithArray:_subviews]; }

- (void)kidoSetSuperview:(NSView *)sv
{
    _superview = sv;
    [self setNextResponder:sv];
}

- (void)kidoSetWindow:(NSWindow *)win
{
    NSWindow *oldWin = _window;
    if (oldWin && oldWin != win)
        [oldWin kidoWillRemoveView:self];
    _window = win;
    if (_layer && [_layer isKindOfClass:[CAMetalLayer class]]) {
        if (win)
            [KidoAKMetalHost bindLayer:(CAMetalLayer *)_layer toView:self window:win];
        else
            [KidoAKMetalHost unbindLayer:(CAMetalLayer *)_layer];
    }
    for (NSView *sub in _subviews)
        [sub kidoSetWindow:win];
    [self viewDidMoveToWindow];
}

- (void)viewDidMoveToWindow {}

- (void)addSubview:(NSView *)view
{
    if (!view || view == self) return;
    NSView *held = KAK_RETAIN(view);
    if (held.superview && held.superview != self)
        [held removeFromSuperview];
    if (![_subviews containsObject:held])
        [_subviews addObject:held];
    [held kidoSetSuperview:self];
    [held kidoSetWindow:_window];
    KAK_RELEASE(held);
    [self setNeedsDisplay:YES];
    if (_window)
        [_window kidoPublishSemanticTree];
}

- (void)removeFromSuperview
{
    NSView *parent = _superview;
    if (!parent) return;
    NSWindow *oldWin = _window;
    NSView *held = KAK_RETAIN(self);
    /* Detach layout constraints referencing self from parent and global registry. */
    KidoAKDetachConstraintsForView(held);
    if (parent->_constraints.count > 0u) {
        NSMutableArray *stale = [NSMutableArray array];
        for (NSLayoutConstraint *c in parent->_constraints) {
            if (!c.firstItem && !c.secondItem)
                [stale addObject:c];
        }
        if (stale.count > 0u)
            [parent->_constraints removeObjectsInArray:stale];
    }
    [self kidoSetSuperview:nil];
    [self kidoSetWindow:nil];
    [parent->_subviews removeObject:held];
    KAK_RELEASE(held);
    [parent setNeedsDisplay:YES];
    if (oldWin)
        [oldWin kidoPublishSemanticTree];
}

- (CALayer *)makeBackingLayer { return [CALayer layer]; }
- (CALayer *)layer { return _layer; }

- (void)setWantsLayer:(BOOL)wantsLayer
{
    _wantsLayer = wantsLayer;
    if (_wantsLayer && !_layer) {
        CALayer *l = [self makeBackingLayer];
        if (l) [self setLayer:l];
    }
}

- (void)setLayer:(CALayer *)layer
{
    if (_layer == layer) return;
    CALayer *old = _layer;
    if (old && [old isKindOfClass:[CAMetalLayer class]])
        [KidoAKMetalHost unbindLayer:(CAMetalLayer *)old];
    _layer = KAK_RETAIN(layer);
    KAK_RELEASE(old);
    if (_layer) {
        _layer.frame = NSRectToCGRect(_bounds);
        if ([_layer isKindOfClass:[CAMetalLayer class]])
            [KidoAKMetalHost bindLayer:(CAMetalLayer *)_layer toView:self window:_window];
    }
    [self setNeedsDisplay:YES];
    if (_window)
        [_window kidoPublishSemanticTree];
}

- (void)kidoMarkWindowNeedsComposite
{
    if (_window)
        [_window kidoMarkNeedsComposite];
}

- (void)setNeedsDisplay:(BOOL)flag
{
    _needsDisplay = flag;
    if (flag)
        [self kidoMarkWindowNeedsComposite];
}

- (void)setNeedsDisplayInRect:(NSRect)invalidRect
{
    (void)invalidRect;
    [self setNeedsDisplay:YES];
}

- (void)displayIfNeeded
{
    if (_window)
        [_window kidoCompositeIfNeeded];
}

- (void)drawRect:(NSRect)dirtyRect { (void)dirtyRect; }

static NSPoint kak_point_to_superview(NSView *v, NSPoint pt)
{
    NSRect fr = v.frame;
    NSRect bd = v.bounds;
    NSView *sup = v.superview;
    BOOL pFlipped = sup ? [sup isFlipped] : NO;
    BOOL vFlipped = [v isFlipped];
    CGFloat dx = pt.x - bd.origin.x;
    CGFloat dy = pt.y - bd.origin.y;
    if (pFlipped != vFlipped)
        dy = bd.size.height - dy;
    if (sup)
        return NSMakePoint(fr.origin.x + dx, fr.origin.y + dy);
    return NSMakePoint(dx, dy);
}

static NSPoint kak_point_from_superview(NSView *v, NSPoint pt)
{
    NSRect fr = v.frame;
    NSRect bd = v.bounds;
    NSView *sup = v.superview;
    BOOL pFlipped = sup ? [sup isFlipped] : NO;
    BOOL vFlipped = [v isFlipped];
    CGFloat dx = sup ? (pt.x - fr.origin.x) : pt.x;
    CGFloat dy = sup ? (pt.y - fr.origin.y) : pt.y;
    if (pFlipped != vFlipped)
        dy = bd.size.height - dy;
    return NSMakePoint(bd.origin.x + dx, bd.origin.y + dy);
}

- (NSPoint)convertPoint:(NSPoint)point fromView:(NSView *)view
{
    if (view == self) return point;
    /* Convert point from source view -> window coords -> self local coords. */
    NSPoint winPt = point;
    if (view) {
        NSView *v = view;
        while (v) {
            winPt = kak_point_to_superview(v, winPt);
            v = v.superview;
        }
    }
    NSMutableArray *chain = [NSMutableArray array];
    NSView *cur = self;
    while (cur) {
        [chain addObject:cur];
        cur = cur.superview;
    }
    NSPoint local = winPt;
    for (NSInteger i = (NSInteger)chain.count - 1; i >= 0; i--) {
        NSView *v = chain[(NSUInteger)i];
        local = kak_point_from_superview(v, local);
    }
    return local;
}

- (NSPoint)convertPoint:(NSPoint)point toView:(NSView *)view
{
    if (view == self) return point;
    NSPoint winPt = point;
    NSView *v = self;
    while (v) {
        winPt = kak_point_to_superview(v, winPt);
        v = v.superview;
    }
    return view ? [view convertPoint:winPt fromView:nil] : winPt;
}

- (NSRect)convertRect:(NSRect)rect toView:(NSView *)view
{
    NSPoint p1 = [self convertPoint:rect.origin toView:view];
    NSPoint p2 = [self convertPoint:NSMakePoint(rect.origin.x + rect.size.width,
                                                rect.origin.y + rect.size.height)
                             toView:view];
    return NSMakeRect(fmin(p1.x, p2.x), fmin(p1.y, p2.y),
                      fabs(p2.x - p1.x), fabs(p2.y - p1.y));
}

- (NSView *)hitTest:(NSPoint)point
{
    if (_hidden || _alphaValue <= 0.01) return nil;
    if (!NSPointInRect(point, _frame)) return nil;
    BOOL parentFlipped = _superview ? [_superview isFlipped] : NO;
    BOOL selfFlipped = [self isFlipped];
    CGFloat dx = point.x - _frame.origin.x;
    CGFloat dy = point.y - _frame.origin.y;
    if (parentFlipped != selfFlipped)
        dy = _bounds.size.height - dy;
    NSPoint local = NSMakePoint(_bounds.origin.x + dx, _bounds.origin.y + dy);
    for (NSInteger i = (NSInteger)_subviews.count - 1; i >= 0; i--) {
        NSView *sub = _subviews[(NSUInteger)i];
        NSView *hit = [sub hitTest:local];
        if (hit) return hit;
    }
    return self;
}

/* ABI-compatible snapshot layout matching QuartzCore KidoCAShapeState (zero compile-time coupling). */
typedef struct {
    CGPathRef path;
    CGColorRef fillColor;
    CGColorRef strokeColor;
    CGFloat lineWidth;
    CGFloat miterLimit;
    CGFloat strokeStart;
    CGFloat strokeEnd;
    CGFloat lineDashPhase;
    uint32_t fillRule;
    uint32_t lineCap;
    uint32_t lineJoin;
    uint64_t geometryGen;
} kido_ak_shape_state_t;

static void kak_draw_shape_geometry(CGContextRef ctx,
                                    CGPathRef path,
                                    CGColorRef fillCol,
                                    CGColorRef strokeCol,
                                    CGFloat lw,
                                    BOOL eoFill,
                                    uint32_t lineCap,
                                    uint32_t lineJoin)
{
    if (!ctx || !path || CGPathIsEmpty(path))
        return;
    if (fillCol && CGColorGetAlpha(fillCol) > 0.001) {
        CGContextSetFillColorWithColor(ctx, fillCol);
        CGContextBeginPath(ctx);
        CGContextAddPath(ctx, path);
        if (eoFill) CGContextEOFillPath(ctx);
        else CGContextFillPath(ctx);
    }
    if (strokeCol && CGColorGetAlpha(strokeCol) > 0.001 && isfinite((double)lw) && lw > 0.0) {
        CGContextSetStrokeColorWithColor(ctx, strokeCol);
        CGContextSetLineWidth(ctx, lw);
        if (lineCap <= 2u)
            CGContextSetLineCap(ctx, (CGLineCap)lineCap);
        if (lineJoin <= 2u)
            CGContextSetLineJoin(ctx, (CGLineJoin)lineJoin);
        CGContextBeginPath(ctx);
        CGContextAddPath(ctx, path);
        CGContextStrokePath(ctx);
    }
}

/* Dynamic CALayer / CAShapeLayer sublayer renderer (zero compile-time QuartzCore coupling). */
static void kak_draw_layer_tree(CALayer *layer, CGContextRef ctx, int depth)
{
    if (!layer || !ctx || depth > 16) return;
    if ([layer respondsToSelector:@selector(isHidden)] && layer.isHidden) return;
    float op = [layer respondsToSelector:@selector(opacity)]
                   ? ((float (*)(id, SEL))objc_msgSend)(layer, @selector(opacity))
                   : 1.0f;
    if (!isfinite(op) || op <= 0.001f) return;

    CGContextSaveGState(ctx);
    CGRect lf = layer.frame;
    if (depth > 0 && (lf.origin.x != 0.0 || lf.origin.y != 0.0))
        CGContextTranslateCTM(ctx, lf.origin.x, lf.origin.y);
    if (op < 0.999f)
        CGContextSetAlpha(ctx, KidoCGContextGetAlpha(ctx) * (CGFloat)op);

    if ([layer respondsToSelector:@selector(backgroundColor)]) {
        CGColorRef bg = ((CGColorRef (*)(id, SEL))objc_msgSend)(layer, @selector(backgroundColor));
        if (bg && CGColorGetAlpha(bg) > 0.001 && lf.size.width > 0.0 && lf.size.height > 0.0) {
            CGContextSetFillColorWithColor(ctx, bg);
            CGContextFillRect(ctx, CGRectMake(0.0, 0.0, lf.size.width, lf.size.height));
        }
    }

    SEL copySel = NSSelectorFromString(@"kidoCopyShapeState:");
    SEL relSel = NSSelectorFromString(@"kidoReleaseShapeState:");
    Class layerCls = [layer class];
    if (copySel && relSel &&
        [layer respondsToSelector:copySel] &&
        [layerCls respondsToSelector:relSel]) {
        kido_ak_shape_state_t st;
        memset(&st, 0, sizeof(st));
        ((void (*)(id, SEL, kido_ak_shape_state_t *))objc_msgSend)(layer, copySel, &st);
        kak_draw_shape_geometry(ctx, st.path, st.fillColor, st.strokeColor,
                                st.lineWidth, (st.fillRule == 1u), st.lineCap, st.lineJoin);
        ((void (*)(id, SEL, kido_ak_shape_state_t *))objc_msgSend)(layerCls, relSel, &st);
    } else {
        Class shapeCls = NSClassFromString(@"CAShapeLayer");
        if (shapeCls && [layer isKindOfClass:shapeCls] && [layer respondsToSelector:@selector(path)]) {
            CGPathRef path = ((CGPathRef (*)(id, SEL))objc_msgSend)(layer, @selector(path));
            if (path && !CGPathIsEmpty(path)) {
                CGColorRef fillCol = [layer respondsToSelector:@selector(fillColor)]
                                         ? ((CGColorRef (*)(id, SEL))objc_msgSend)(layer, @selector(fillColor))
                                         : NULL;
                CGColorRef strokeCol = [layer respondsToSelector:@selector(strokeColor)]
                                           ? ((CGColorRef (*)(id, SEL))objc_msgSend)(layer, @selector(strokeColor))
                                           : NULL;
                CGFloat lw = [layer respondsToSelector:@selector(lineWidth)]
                                 ? ((CGFloat (*)(id, SEL))objc_msgSend)(layer, @selector(lineWidth))
                                 : 1.0;
                BOOL eoFill = NO;
                if ([layer respondsToSelector:@selector(fillRule)]) {
                    id fr = ((id (*)(id, SEL))objc_msgSend)(layer, @selector(fillRule));
                    if ([fr isKindOfClass:[NSString class]] && [(NSString *)fr isEqualToString:@"even-odd"])
                        eoFill = YES;
                }
                uint32_t cap = 0u, join = 0u;
                if ([layer respondsToSelector:@selector(lineCap)]) {
                    id lc = ((id (*)(id, SEL))objc_msgSend)(layer, @selector(lineCap));
                    if ([lc isKindOfClass:[NSString class]]) {
                        if ([(NSString *)lc isEqualToString:@"round"]) cap = 1u;
                        else if ([(NSString *)lc isEqualToString:@"square"]) cap = 2u;
                    }
                }
                if ([layer respondsToSelector:@selector(lineJoin)]) {
                    id lj = ((id (*)(id, SEL))objc_msgSend)(layer, @selector(lineJoin));
                    if ([lj isKindOfClass:[NSString class]]) {
                        if ([(NSString *)lj isEqualToString:@"round"]) join = 1u;
                        else if ([(NSString *)lj isEqualToString:@"bevel"]) join = 2u;
                    }
                }
                kak_draw_shape_geometry(ctx, path, fillCol, strokeCol, lw, eoFill, cap, join);
            }
        }
    }

    NSArray *subs = [layer respondsToSelector:@selector(sublayers)] ? layer.sublayers : nil;
    for (CALayer *sl in subs)
        kak_draw_layer_tree(sl, ctx, depth + 1);

    CGContextRestoreGState(ctx);
}

- (void)kidoDrawRecursiveInContext:(CGContextRef)ctx
{
    if (!ctx || _hidden || _alphaValue <= 0.001) return;
    CGContextSaveGState(ctx);
    if (_superview)
        CGContextTranslateCTM(ctx, _frame.origin.x, _frame.origin.y);
    CGContextClipToRect(ctx, NSRectToCGRect(NSMakeRect(0.0, 0.0, _bounds.size.width, _bounds.size.height)));
    if (_alphaValue < 0.999)
        CGContextSetAlpha(ctx, KidoCGContextGetAlpha(ctx) * _alphaValue);
    BOOL parentFlipped = _superview ? [_superview isFlipped] : NO;
    BOOL selfFlipped = [self isFlipped];
    if (parentFlipped != selfFlipped) {
        CGContextTranslateCTM(ctx, 0.0, _bounds.size.height);
        CGContextScaleCTM(ctx, 1.0, -1.0);
    }
    if (_bounds.origin.x != 0.0 || _bounds.origin.y != 0.0)
        CGContextTranslateCTM(ctx, -_bounds.origin.x, -_bounds.origin.y);

    NSGraphicsContext *prevGC = [NSGraphicsContext currentContext];
    prevGC = prevGC ? KAK_RETAIN(prevGC) : nil;
    NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:[self isFlipped]];
    [NSGraphicsContext setCurrentContext:gc];
    [self drawRect:_bounds];
    if (_layer && ![_layer isKindOfClass:[CAMetalLayer class]])
        kak_draw_layer_tree(_layer, ctx, 0);
    _needsDisplay = NO;

    for (NSView *sub in _subviews)
        [sub kidoDrawRecursiveInContext:ctx];

    [NSGraphicsContext setCurrentContext:prevGC];
    if (prevGC) KAK_RELEASE(prevGC);
    CGContextRestoreGState(ctx);
}

- (void)kidoCollectHostedMetalViews:(NSMutableArray *)outViews
{
    if (_hidden) return;
    if (_layer && [_layer isKindOfClass:[CAMetalLayer class]] && [KidoAKMetalHost isLayerHosted:(CAMetalLayer *)_layer])
        [outViews addObject:self];
    for (NSView *sub in _subviews)
        [sub kidoCollectHostedMetalViews:outViews];
}

@end

/* --- NSControl --- */

@implementation NSControl {
    __unsafe_unretained id _target;
    SEL _action;
    BOOL _enabled;
    BOOL _highlighted;
    NSString *_stringValue;
    NSFont *_font;
    NSTextAlignment _alignment;
    NSUInteger _lineBreakMode;
    NSCell *_cell;
}

@synthesize target = _target;
@synthesize action = _action;
@synthesize enabled = _enabled;
@synthesize highlighted = _highlighted;
@synthesize font = _font;
@synthesize alignment = _alignment;
@synthesize lineBreakMode = _lineBreakMode;
@synthesize cell = _cell;

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        _enabled = YES;
        _stringValue = @"";
        _font = KAK_RETAIN([NSFont systemFontOfSize:13.0]);
        _alignment = NSTextAlignmentLeft;
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self) {
        _enabled = YES;
        if (!_stringValue)
            _stringValue = @"";
        if (!_font)
            _font = KAK_RETAIN([NSFont systemFontOfSize:13.0]);
        _alignment = NSTextAlignmentLeft;
        if (coder) {
            if ([coder containsValueForKey:@"NSEnabled"])
                _enabled = [coder decodeBoolForKey:@"NSEnabled"];
            if ([coder containsValueForKey:@"NSControlTextAlignment"])
                _alignment = (NSTextAlignment)[coder decodeIntegerForKey:@"NSControlTextAlignment"];
            id c = [coder decodeObjectForKey:@"NSCell"];
            if ([c isKindOfClass:[NSCell class]]) {
                if (_cell && _cell != c) {
                    if (_cell.controlView == self) _cell.controlView = nil;
                    KAK_RELEASE(_cell);
                }
                _cell = KAK_RETAIN((NSCell *)c);
                _cell.controlView = self;
                if (_cell.stringValue.length > 0u) {
                    NSString *sv = [_cell.stringValue copy];
                    KAK_RELEASE(_stringValue);
                    _stringValue = sv;
                }
                if (_cell.font) {
                    NSFont *nf = KAK_RETAIN(_cell.font);
                    KAK_RELEASE(_font);
                    _font = nf;
                }
                if (_cell.alignment != NSTextAlignmentLeft)
                    _alignment = _cell.alignment;
            }
        }
    }
    return self;
}

- (void)dealloc
{
    if (_cell && _cell.controlView == self)
        _cell.controlView = nil;
    KAK_RELEASE(_stringValue);
    KAK_RELEASE(_font);
    KAK_RELEASE(_cell);
    KAK_SUPER_DEALLOC();
}

- (NSString *)stringValue { return _stringValue ?: @""; }

- (void)setStringValue:(NSString *)stringValue
{
    NSString *nv = stringValue ? [stringValue copy] : @"";
    if (![_stringValue isEqualToString:nv]) {
        KAK_RELEASE(_stringValue);
        _stringValue = nv;
        [self setNeedsDisplay:YES];
        if (self.window)
            [self.window kidoPublishSemanticTree];
    } else {
        KAK_RELEASE(nv);
    }
}

- (int)intValue { return (int)[self.stringValue intValue]; }
- (void)setIntValue:(int)v { [self setStringValue:[NSString stringWithFormat:@"%d", v]]; }
- (NSInteger)integerValue { return [self.stringValue integerValue]; }
- (void)setIntegerValue:(NSInteger)v { [self setStringValue:[NSString stringWithFormat:@"%ld", (long)v]]; }
- (double)doubleValue { return [self.stringValue doubleValue]; }
- (void)setDoubleValue:(double)v { [self setStringValue:[NSString stringWithFormat:@"%g", v]]; }
- (float)floatValue { return [self.stringValue floatValue]; }
- (void)setFloatValue:(float)v { [self setStringValue:[NSString stringWithFormat:@"%g", (double)v]]; }

- (BOOL)sendAction:(SEL)action to:(id)target
{
    if (!_enabled || !action) return NO;
    id rec = target ?: (id)self.window.delegate ?: (id)NSApp.delegate ?: (id)NSApp;
    if (rec && [rec respondsToSelector:action]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [rec performSelector:action withObject:self];
#pragma clang diagnostic pop
        return YES;
    }
    return NO;
}

- (void)performClick:(id)sender
{
    (void)sender;
    if (!_enabled) return;
    [self sendAction:_action to:_target];
}

@end

/* --- NSButton --- */

@implementation NSButton {
    NSString *_title;
    NSImage *_image;
    BOOL _bordered;
    NSBezelStyle _bezelStyle;
    NSButtonType _buttonType;
    NSControlStateValue _state;
    NSColor *_bezelColor;
}

@synthesize bordered = _bordered;
@synthesize bezelStyle = _bezelStyle;
@synthesize buttonType = _buttonType;
@synthesize state = _state;
@synthesize bezelColor = _bezelColor;

+ (instancetype)buttonWithTitle:(NSString *)title target:(id)target action:(SEL)action
{
    NSButton *b = [[self alloc] initWithFrame:NSMakeRect(0.0, 0.0, 140.0, 32.0)];
    b.title = title ?: @"Button";
    b.target = target;
    b.action = action;
    return KAK_AUTORELEASE(b);
}

+ (instancetype)checkboxWithTitle:(NSString *)title target:(id)target action:(SEL)action
{
    NSButton *b = [[self alloc] initWithFrame:NSMakeRect(0.0, 0.0, 180.0, 22.0)];
    b.title = title ?: @"Checkbox";
    b.buttonType = NSButtonTypeSwitch;
    b.alignment = NSTextAlignmentLeft;
    b.target = target;
    b.action = action;
    return KAK_AUTORELEASE(b);
}

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        _title = @"Button";
        _bordered = YES;
        _bezelStyle = NSBezelStylePush;
        _buttonType = NSButtonTypeMomentaryPushIn;
        _state = NSControlStateValueOff;
        self.alignment = NSTextAlignmentCenter;
        self.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self) {
        _title = @"";
        _bordered = YES;
        _bezelStyle = NSBezelStylePush;
        _buttonType = NSButtonTypeMomentaryPushIn;
        _state = NSControlStateValueOff;
        if ([self.cell isKindOfClass:[NSButtonCell class]]) {
            NSButtonCell *bc = (NSButtonCell *)self.cell;
            if (bc.title) {
                KAK_RELEASE(_title);
                _title = [bc.title copy];
            }
            _buttonType = bc.buttonType;
            _bezelStyle = bc.bezelStyle;
            _state = bc.state;
        }
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_title);
    KAK_RELEASE(_image);
    KAK_RELEASE(_bezelColor);
    KAK_SUPER_DEALLOC();
}

- (NSImage *)image { return _image; }

- (void)setImage:(NSImage *)image
{
    if (_image != image) {
        NSImage *next = KAK_RETAIN(image);
        NSImage *old = _image;
        _image = next;
        KAK_RELEASE(old);
        [self setNeedsDisplay:YES];
    }
}

- (NSString *)title { return _title ?: @""; }

- (void)setTitle:(NSString *)title
{
    NSString *nv = title ? [title copy] : @"";
    if (![_title isEqualToString:nv]) {
        KAK_RELEASE(_title);
        _title = nv;
        [self setNeedsDisplay:YES];
        if (self.window)
            [self.window kidoPublishSemanticTree];
    } else {
        KAK_RELEASE(nv);
    }
}

- (void)setState:(NSControlStateValue)state
{
    if (_state != state) {
        _state = state;
        [self setNeedsDisplay:YES];
        if (self.window)
            [self.window kidoPublishSemanticTree];
    }
}

- (BOOL)acceptsFirstResponder { return self.isEnabled; }

- (void)performClick:(id)sender
{
    (void)sender;
    if (!self.isEnabled) return;
    if (_buttonType == NSButtonTypeToggle || _buttonType == NSButtonTypePushOnPushOff ||
        _buttonType == NSButtonTypeSwitch) {
        _state = (_state == NSControlStateValueOn) ? NSControlStateValueOff : NSControlStateValueOn;
    }
    self.highlighted = YES;
    [self setNeedsDisplay:YES];
    [self sendAction:self.action to:self.target];
    self.highlighted = NO;
    [self setNeedsDisplay:YES];
    if (self.window)
        [self.window kidoPublishSemanticTree];
}

- (void)mouseDown:(NSEvent *)event
{
    (void)event;
    if (!self.isEnabled) return;
    self.highlighted = YES;
    [self setNeedsDisplay:YES];
}

- (void)mouseUp:(NSEvent *)event
{
    if (!self.isEnabled) return;
    BOOL wasHi = self.isHighlighted;
    self.highlighted = NO;
    [self setNeedsDisplay:YES];
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    if (wasHi && NSPointInRect(local, self.bounds))
        [self performClick:self];
}

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    if (!ctx) return;

    if (_buttonType == NSButtonTypeSwitch || _buttonType == NSButtonTypeRadio) {
        CGFloat boxSz = fmin(16.0, fmax(10.0, self.bounds.size.height - 4.0));
        CGFloat bx = 2.0;
        CGFloat by = floor((self.bounds.size.height - boxSz) * 0.5);
        CGRect box = CGRectMake(bx, by, boxSz, boxSz);
        CGFloat brad = (_buttonType == NSButtonTypeRadio) ? (boxSz * 0.5) : 4.0;
        CGPathRef bp = CGPathCreateWithRoundedRect(box, brad, brad, NULL);
        if (_state == NSControlStateValueOn) {
            NSColor *acc = _bezelColor ?: [NSColor controlAccentColor];
            CGContextSetRGBFillColor(ctx, acc.redComponent, acc.greenComponent, acc.blueComponent, 1.0);
        } else {
            CGContextSetRGBFillColor(ctx, 0.14, 0.17, 0.23, 1.0);
        }
        CGContextAddPath(ctx, bp);
        CGContextFillPath(ctx);
        CGContextSetRGBStrokeColor(ctx, 0.42, 0.52, 0.70, 0.85);
        CGContextSetLineWidth(ctx, 1.1);
        CGContextAddPath(ctx, bp);
        CGContextStrokePath(ctx);
        CGPathRelease(bp);

        if (_state == NSControlStateValueOn) {
            if (_buttonType == NSButtonTypeRadio) {
                CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 1.0);
                CGContextFillEllipseInRect(ctx, CGRectInset(box, boxSz * 0.28, boxSz * 0.28));
            } else {
                CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 1.0);
                CGContextSetLineWidth(ctx, 2.0);
                CGContextBeginPath(ctx);
                CGContextMoveToPoint(ctx, bx + boxSz * 0.22, by + boxSz * 0.48);
                CGContextAddLineToPoint(ctx, bx + boxSz * 0.44, by + boxSz * 0.26);
                CGContextAddLineToPoint(ctx, bx + boxSz * 0.80, by + boxSz * 0.74);
                CGContextStrokePath(ctx);
            }
        }
        NSColor *txtCol = self.isEnabled ? [NSColor labelColor] : [NSColor secondaryLabelColor];
        NSRect lblRect = NSMakeRect(bx + boxSz + 6.0, 0.0,
                                    fmax(4.0, self.bounds.size.width - (bx + boxSz + 8.0)),
                                    self.bounds.size.height);
        KidoAKDrawCTText(ctx, _title, self.font, txtCol, lblRect, NSTextAlignmentLeft);
        return;
    }

    if (_bordered) {
        CGRect r = CGRectInset(NSRectToCGRect(self.bounds), 1.0, 1.0);
        CGFloat rad = fmin(8.0, fmin(r.size.width, r.size.height) * 0.35);

        NSColor *fillCol = _bezelColor;
        if (!fillCol) {
            if (self.isHighlighted)
                fillCol = [NSColor colorWithRed:0.26 green:0.64 blue:1.00 alpha:1.0];
            else if (_state == NSControlStateValueOn)
                fillCol = [NSColor controlAccentColor];
            else
                fillCol = [NSColor colorWithRed:0.18 green:0.23 blue:0.32 alpha:1.0];
        } else if (self.isHighlighted) {
            fillCol = [NSColor colorWithRed:fmin(1.0, fillCol.redComponent + 0.12)
                                      green:fmin(1.0, fillCol.greenComponent + 0.12)
                                       blue:fmin(1.0, fillCol.blueComponent + 0.12)
                                      alpha:fillCol.alphaComponent];
        }

        CGPathRef p = CGPathCreateWithRoundedRect(r, rad, rad, NULL);
        CGContextSetRGBFillColor(ctx, fillCol.redComponent, fillCol.greenComponent,
                                 fillCol.blueComponent, fillCol.alphaComponent);
        CGContextAddPath(ctx, p);
        CGContextFillPath(ctx);

        CGContextSetRGBStrokeColor(ctx, 0.42, 0.56, 0.78, self.isHighlighted ? 0.95 : 0.55);
        CGContextSetLineWidth(ctx, 1.25);
        CGContextAddPath(ctx, p);
        CGContextStrokePath(ctx);
        CGPathRelease(p);
    }

    if (_image) {
        NSSize isz = _image.size;
        CGFloat maxW = fmax(4.0, self.bounds.size.width - 8.0);
        CGFloat maxH = fmax(4.0, self.bounds.size.height - 6.0);
        CGFloat iw = (isfinite((double)isz.width) && isz.width > 0.0) ? fmin(isz.width, maxW) : fmin(16.0, maxW);
        CGFloat ih = (isfinite((double)isz.height) && isz.height > 0.0) ? fmin(isz.height, maxH) : fmin(16.0, maxH);
        CGFloat ix = (_title.length > 0u) ? 6.0 : floor((self.bounds.size.width - iw) * 0.5);
        CGFloat iy = floor((self.bounds.size.height - ih) * 0.5);
        [_image drawInRect:NSMakeRect(ix, iy, iw, ih)];
    }

    NSColor *txtCol = self.isEnabled ? [NSColor whiteColor] : [NSColor secondaryLabelColor];
    KidoAKDrawCTText(ctx, _title, self.font, txtCol, NSInsetRect(self.bounds, 8.0, 2.0), NSTextAlignmentCenter);
}

@end

/* --- NSTextField --- */

@implementation NSTextField {
    NSString *_placeholderString;
    BOOL _editable;
    BOOL _selectable;
    BOOL _bordered;
    BOOL _bezeled;
    BOOL _drawsBackground;
    NSColor *_textColor;
    NSColor *_backgroundColor;
    __unsafe_unretained id<NSTextFieldDelegate> _delegate;
}

@synthesize placeholderString = _placeholderString;
@synthesize editable = _editable;
@synthesize selectable = _selectable;
@synthesize bordered = _bordered;
@synthesize bezeled = _bezeled;
@synthesize drawsBackground = _drawsBackground;
@synthesize textColor = _textColor;
@synthesize backgroundColor = _backgroundColor;
@synthesize delegate = _delegate;

+ (instancetype)labelWithString:(NSString *)stringValue
{
    NSTextField *tf = [[self alloc] initWithFrame:NSMakeRect(0.0, 0.0, 240.0, 22.0)];
    tf.stringValue = stringValue ?: @"";
    tf.editable = NO;
    tf.selectable = NO;
    tf.bordered = NO;
    tf.bezeled = NO;
    tf.drawsBackground = NO;
    return KAK_AUTORELEASE(tf);
}

+ (instancetype)textFieldWithString:(NSString *)stringValue
{
    NSTextField *tf = [[self alloc] initWithFrame:NSMakeRect(0.0, 0.0, 240.0, 30.0)];
    tf.stringValue = stringValue ?: @"";
    tf.editable = YES;
    tf.selectable = YES;
    tf.bordered = YES;
    tf.bezeled = YES;
    tf.drawsBackground = YES;
    return KAK_AUTORELEASE(tf);
}

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        _editable = YES;
        _selectable = YES;
        _bordered = YES;
        _bezeled = YES;
        _drawsBackground = YES;
        _textColor = KAK_RETAIN([NSColor textColor]);
        _backgroundColor = KAK_RETAIN([NSColor textBackgroundColor]);
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self) {
        if (!_textColor)
            _textColor = KAK_RETAIN([NSColor textColor]);
        if (!_backgroundColor)
            _backgroundColor = KAK_RETAIN([NSColor textBackgroundColor]);
        if ([self.cell isKindOfClass:[NSTextFieldCell class]]) {
            NSTextFieldCell *tc = (NSTextFieldCell *)self.cell;
            _editable = tc.isEditable;
            _selectable = tc.isSelectable;
            _bordered = tc.isBordered;
            _bezeled = tc.isBezeled;
            _drawsBackground = tc.drawsBackground;
            if (tc.textColor) {
                NSColor *nt = KAK_RETAIN(tc.textColor);
                KAK_RELEASE(_textColor);
                _textColor = nt;
            }
            if (tc.backgroundColor) {
                NSColor *nb = KAK_RETAIN(tc.backgroundColor);
                KAK_RELEASE(_backgroundColor);
                _backgroundColor = nb;
            }
            if (tc.placeholderString) {
                NSString *np = [tc.placeholderString copy];
                KAK_RELEASE(_placeholderString);
                _placeholderString = np;
            }
        }
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_placeholderString);
    KAK_RELEASE(_textColor);
    KAK_RELEASE(_backgroundColor);
    KAK_SUPER_DEALLOC();
}

- (BOOL)acceptsFirstResponder { return _editable && self.isEnabled; }

- (void)mouseDown:(NSEvent *)event
{
    (void)event;
    if (_editable && self.window) {
        [self.window makeFirstResponder:self];
        [self setNeedsDisplay:YES];
    }
}

- (void)keyDown:(NSEvent *)event
{
    if (!_editable || !self.isEnabled || !event) return;
    NSString *chars = event.characters;
    if (!chars || chars.length == 0u) return;

    unichar ch = [chars characterAtIndex:0];
    if (ch == '\r' || ch == '\n') {
        [self sendAction:self.action to:self.target];
        if (_delegate && [_delegate respondsToSelector:@selector(controlTextDidEndEditing:)]) {
            NSNotification *n = [NSNotification notificationWithName:NSControlTextDidChangeNotification object:self];
            [_delegate controlTextDidEndEditing:n];
        }
        return;
    }

    NSMutableString *mut = [NSMutableString stringWithString:self.stringValue];
    if (ch == 0x7Fu || ch == 0x08u || event.keyCode == 0x33u) {
        if (mut.length > 0u)
            [mut deleteCharactersInRange:NSMakeRange(mut.length - 1u, 1u)];
    } else if (ch >= 0x20u) {
        [mut appendString:chars];
    } else {
        return;
    }

    [self setStringValue:mut];
    NSNotification *n = [NSNotification notificationWithName:NSControlTextDidChangeNotification object:self];
    if (_delegate && [_delegate respondsToSelector:@selector(controlTextDidChange:)])
        [_delegate controlTextDidChange:n];
    [[NSNotificationCenter defaultCenter] postNotification:n];
}

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    if (!ctx) return;

    BOOL focused = (self.window && self.window.firstResponder == self);
    CGRect r = CGRectInset(NSRectToCGRect(self.bounds), 1.0, 1.0);
    CGFloat rad = fmin(6.0, fmin(r.size.width, r.size.height) * 0.25);

    if (_drawsBackground && _backgroundColor) {
        CGPathRef p = CGPathCreateWithRoundedRect(r, rad, rad, NULL);
        CGContextSetRGBFillColor(ctx, _backgroundColor.redComponent, _backgroundColor.greenComponent,
                                 _backgroundColor.blueComponent, _backgroundColor.alphaComponent);
        CGContextAddPath(ctx, p);
        CGContextFillPath(ctx);
        CGPathRelease(p);
    }

    if (_bordered || _bezeled) {
        CGPathRef p = CGPathCreateWithRoundedRect(r, rad, rad, NULL);
        if (focused) {
            NSColor *acc = [NSColor controlAccentColor];
            CGContextSetRGBStrokeColor(ctx, acc.redComponent, acc.greenComponent, acc.blueComponent, 0.95);
            CGContextSetLineWidth(ctx, 2.0);
        } else {
            CGContextSetRGBStrokeColor(ctx, 0.30, 0.36, 0.48, 0.85);
            CGContextSetLineWidth(ctx, 1.0);
        }
        CGContextAddPath(ctx, p);
        CGContextStrokePath(ctx);
        CGPathRelease(p);
    }

    NSString *shown = self.stringValue;
    NSColor *col = _textColor ?: [NSColor textColor];
    if (shown.length == 0u && _placeholderString.length > 0u) {
        shown = _placeholderString;
        col = [NSColor secondaryLabelColor];
    }

    NSRect textBox = (_bordered || _bezeled) ? NSInsetRect(self.bounds, 8.0, 2.0) : self.bounds;
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx, NSRectToCGRect(textBox));
    KidoAKDrawCTText(ctx, shown, self.font, col, textBox, self.alignment);

    if (focused && _editable) {
        CGFloat caretX = textBox.origin.x + 1.0;
        if (self.stringValue.length > 0u) {
            NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
            attrs[NSFontAttributeName] = self.font ?: [NSFont systemFontOfSize:13.0];
            NSAttributedString *as = [[NSAttributedString alloc] initWithString:self.stringValue attributes:attrs];
            CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)as);
            KAK_RELEASE(as);
            if (line) {
                caretX += (CGFloat)CTLineGetTypographicBounds(line, NULL, NULL, NULL) + 2.0;
                CFRelease(line);
            }
        }
        NSColor *acc = [NSColor controlAccentColor];
        CGContextSetRGBFillColor(ctx, acc.redComponent, acc.greenComponent, acc.blueComponent, 1.0);
        CGContextFillRect(ctx, CGRectMake(caretX, textBox.origin.y + 4.0, 1.5, fmax(4.0, textBox.size.height - 8.0)));
    }
    CGContextRestoreGState(ctx);
}

@end
