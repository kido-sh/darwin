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
#include <string.h>

/* --- Shared CoreText Label Helper --- */

static void kak_draw_ct_text(CGContextRef ctx,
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
    BOOL _needsDisplay;
}

@synthesize hidden = _hidden;
@synthesize alphaValue = _alphaValue;
@synthesize tag = _tag;
@synthesize identifier = _identifier;
@synthesize superview = _superview;
@synthesize window = _window;
@synthesize wantsLayer = _wantsLayer;
@synthesize needsDisplay = _needsDisplay;

- (instancetype)init { return [self initWithFrame:NSZeroRect]; }

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super init];
    if (self) {
        _frame = frameRect;
        _bounds = NSMakeRect(0.0, 0.0, frameRect.size.width, frameRect.size.height);
        _alphaValue = 1.0;
        _subviews = [[NSMutableArray alloc] init];
        _needsDisplay = YES;
    }
    return self;
}

- (void)dealloc
{
    if (_window)
        [_window kidoWillRemoveView:self];
    if (_layer && [_layer isKindOfClass:[CAMetalLayer class]])
        [KidoAKMetalHost unbindLayer:(CAMetalLayer *)_layer];
    for (NSView *sub in _subviews) {
        [sub kidoSetSuperview:nil];
        [sub kidoSetWindow:nil];
    }
    KAK_RELEASE(_subviews);
    KAK_RELEASE(_layer);
    KAK_RELEASE(_identifier);
    KAK_SUPER_DEALLOC();
}

- (BOOL)isFlipped { return NO; }
- (NSRect)frame { return _frame; }
- (NSRect)bounds { return _bounds; }

- (void)setFrame:(NSRect)frame
{
    _frame = frame;
    _bounds.size = frame.size;
    if (_layer) {
        _layer.frame = NSRectToCGRect(_bounds);
        if ([_layer isKindOfClass:[CAMetalLayer class]]) {
            CGFloat sc = _window ? _window.backingScaleFactor : 1.0;
            [KidoAKMetalHost updateHostedLayerGeometry:(CAMetalLayer *)_layer view:self scale:sc];
        }
    }
    [self setNeedsDisplay:YES];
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
    if (_layer && [_layer isKindOfClass:[CAMetalLayer class]])
        [KidoAKMetalHost unbindLayer:(CAMetalLayer *)_layer];
    KAK_RELEASE(_layer);
    _layer = KAK_RETAIN(layer);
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

- (NSPoint)convertPoint:(NSPoint)point fromView:(NSView *)view
{
    if (view == self) return point;
    /* Convert point from source view -> window coords -> self local coords. */
    NSPoint winPt = point;
    if (view) {
        NSView *v = view;
        while (v && v.superview) {
            winPt.x += v.frame.origin.x - v.bounds.origin.x;
            winPt.y += v.frame.origin.y - v.bounds.origin.y;
            v = v.superview;
        }
    }
    NSMutableArray *chain = [NSMutableArray array];
    NSView *cur = self;
    while (cur && cur.superview) {
        [chain addObject:cur];
        cur = cur.superview;
    }
    NSPoint local = winPt;
    for (NSInteger i = (NSInteger)chain.count - 1; i >= 0; i--) {
        NSView *v = chain[(NSUInteger)i];
        local.x -= (v.frame.origin.x - v.bounds.origin.x);
        local.y -= (v.frame.origin.y - v.bounds.origin.y);
    }
    return local;
}

- (NSPoint)convertPoint:(NSPoint)point toView:(NSView *)view
{
    if (view == self) return point;
    NSPoint winPt = point;
    NSView *v = self;
    while (v && v.superview) {
        winPt.x += v.frame.origin.x - v.bounds.origin.x;
        winPt.y += v.frame.origin.y - v.bounds.origin.y;
        v = v.superview;
    }
    return view ? [view convertPoint:winPt fromView:nil] : winPt;
}

- (NSRect)convertRect:(NSRect)rect toView:(NSView *)view
{
    NSPoint o = [self convertPoint:rect.origin toView:view];
    return NSMakeRect(o.x, o.y, rect.size.width, rect.size.height);
}

- (NSView *)hitTest:(NSPoint)point
{
    if (_hidden || _alphaValue <= 0.01) return nil;
    if (!NSPointInRect(point, _frame)) return nil;
    NSPoint local = NSMakePoint(point.x - _frame.origin.x + _bounds.origin.x,
                                point.y - _frame.origin.y + _bounds.origin.y);
    for (NSInteger i = (NSInteger)_subviews.count - 1; i >= 0; i--) {
        NSView *sub = _subviews[(NSUInteger)i];
        NSView *hit = [sub hitTest:local];
        if (hit) return hit;
    }
    return self;
}

- (void)kidoDrawRecursiveInContext:(CGContextRef)ctx
{
    if (!ctx || _hidden || _alphaValue <= 0.001) return;
    CGContextSaveGState(ctx);
    if (_superview)
        CGContextTranslateCTM(ctx, _frame.origin.x, _frame.origin.y);
    CGContextClipToRect(ctx, NSRectToCGRect(_bounds));
    if (_alphaValue < 0.999)
        CGContextSetAlpha(ctx, KidoCGContextGetAlpha(ctx) * _alphaValue);
    if ([self isFlipped]) {
        CGContextTranslateCTM(ctx, 0.0, _bounds.size.height);
        CGContextScaleCTM(ctx, 1.0, -1.0);
    }

    NSGraphicsContext *prevGC = [NSGraphicsContext currentContext];
    prevGC = prevGC ? KAK_RETAIN(prevGC) : nil;
    NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:[self isFlipped]];
    [NSGraphicsContext setCurrentContext:gc];
    [self drawRect:_bounds];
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
}

@synthesize target = _target;
@synthesize action = _action;
@synthesize enabled = _enabled;
@synthesize highlighted = _highlighted;
@synthesize font = _font;
@synthesize alignment = _alignment;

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

- (void)dealloc
{
    KAK_RELEASE(_stringValue);
    KAK_RELEASE(_font);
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
    id rec = target ?: self.window.delegate ?: NSApp.delegate ?: NSApp;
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
    NSBezelStyle _bezelStyle;
    NSButtonType _buttonType;
    NSControlStateValue _state;
    NSColor *_bezelColor;
}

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

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        _title = @"Button";
        _bezelStyle = NSBezelStylePush;
        _buttonType = NSButtonTypeMomentaryPushIn;
        _state = NSControlStateValueOff;
        self.alignment = NSTextAlignmentCenter;
        self.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_title);
    KAK_RELEASE(_bezelColor);
    KAK_SUPER_DEALLOC();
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

    NSColor *txtCol = self.isEnabled ? [NSColor whiteColor] : [NSColor secondaryLabelColor];
    kak_draw_ct_text(ctx, _title, self.font, txtCol, NSInsetRect(self.bounds, 8.0, 2.0), NSTextAlignmentCenter);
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
    kak_draw_ct_text(ctx, shown, self.font, col, textBox, self.alignment);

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
