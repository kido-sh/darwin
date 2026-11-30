/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host-only minimal UIKit ObjC runtime classes for executing the clean-room
 * SwiftUI UIHostingController / UIViewRepresentable / UIColor test suite on
 * macOS without Mac Catalyst SDK dependencies.
 */

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/message.h>

@interface UIColor : NSObject {
    CGFloat _r, _g, _b, _a;
}
+ (UIColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
- (instancetype)initWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
- (BOOL)getRed:(CGFloat *)red green:(CGFloat *)green blue:(CGFloat *)blue alpha:(CGFloat *)alpha;
@end

@implementation UIColor
+ (UIColor *)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    return [[[self alloc] initWithRed:r green:g blue:b alpha:a] autorelease];
}
- (instancetype)initWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    self = [super init];
    if (self) { _r = r; _g = g; _b = b; _a = a; }
    return self;
}
- (BOOL)getRed:(CGFloat *)r green:(CGFloat *)g blue:(CGFloat *)b alpha:(CGFloat *)a {
    if (r) *r = _r;
    if (g) *g = _g;
    if (b) *b = _b;
    if (a) *a = _a;
    return YES;
}
@end

@interface UIImage : NSObject {
    NSString *_name;
}
+ (UIImage *)systemImageNamed:(NSString *)name;
+ (UIImage *)imageNamed:(NSString *)name;
@end

@implementation UIImage
+ (UIImage *)systemImageNamed:(NSString *)name {
    UIImage *img = [[[self alloc] init] autorelease];
    img->_name = [name copy];
    return img;
}
+ (UIImage *)imageNamed:(NSString *)name {
    return [self systemImageNamed:name];
}
- (void)dealloc {
    [_name release];
    [super dealloc];
}
@end

@interface UIResponder : NSObject
@end

@implementation UIResponder
@end

@interface UIView : UIResponder {
    CGRect _frame;
    CGRect _bounds;
    CGFloat _alpha;
    BOOL _hidden;
    BOOL _clipsToBounds;
    BOOL _userInteractionEnabled;
    UIColor *_backgroundColor;
    NSMutableArray *_subviews;
    UIView *_superview;
}
- (instancetype)initWithFrame:(CGRect)frame;
@property (nonatomic) CGRect frame;
@property (nonatomic) CGRect bounds;
@property (nonatomic) CGFloat alpha;
@property (nonatomic, getter=isHidden) BOOL hidden;
@property (nonatomic) BOOL clipsToBounds;
@property (nonatomic, getter=isUserInteractionEnabled) BOOL userInteractionEnabled;
@property (nonatomic, retain) UIColor *backgroundColor;
@property (nonatomic, readonly, copy) NSArray *subviews;
- (void)addSubview:(UIView *)view;
- (void)bringSubviewToFront:(UIView *)view;
- (void)removeFromSuperview;
- (void)setNeedsLayout;
- (void)layoutIfNeeded;
- (void)layoutSubviews;
- (CGSize)sizeThatFits:(CGSize)size;
@end

@implementation UIView
@synthesize alpha = _alpha, hidden = _hidden, clipsToBounds = _clipsToBounds;
@synthesize userInteractionEnabled = _userInteractionEnabled, backgroundColor = _backgroundColor;

- (instancetype)init {
    return [self initWithFrame:CGRectZero];
}
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super init];
    if (self) {
        _frame = frame;
        _bounds = CGRectMake(0, 0, frame.size.width, frame.size.height);
        _alpha = 1.0;
        _userInteractionEnabled = YES;
        _subviews = [[NSMutableArray alloc] init];
    }
    return self;
}
- (void)dealloc {
    for (UIView *sub in _subviews) {
        sub->_superview = nil;
    }
    [_subviews release];
    [_backgroundColor release];
    [super dealloc];
}
- (CGRect)frame { return _frame; }
- (void)setFrame:(CGRect)frame {
    _frame = frame;
    _bounds.size = frame.size;
}
- (CGRect)bounds { return _bounds; }
- (void)setBounds:(CGRect)bounds { _bounds = bounds; }
- (NSArray *)subviews { return [[_subviews copy] autorelease]; }
- (void)addSubview:(UIView *)view {
    if (!view) return;
    [view retain];
    [view removeFromSuperview];
    view->_superview = self;
    [_subviews addObject:view];
    [view release];
}
- (void)bringSubviewToFront:(UIView *)view {
    if (!view || view->_superview != self) return;
    [view retain];
    [_subviews removeObjectIdenticalTo:view];
    [_subviews addObject:view];
    [view release];
}
- (void)removeFromSuperview {
    UIView *parent = _superview;
    if (!parent) return;
    _superview = nil;
    [parent->_subviews removeObjectIdenticalTo:self];
}
- (void)setNeedsLayout {}
- (void)layoutIfNeeded { [self layoutSubviews]; }
- (void)layoutSubviews {}
- (CGSize)sizeThatFits:(CGSize)size { return size; }
@end

@interface UILabel : UIView
@property (nonatomic, copy) NSString *text;
@property (nonatomic, retain) UIColor *textColor;
@property (nonatomic) NSInteger numberOfLines;
@end

@implementation UILabel
@synthesize text = _text, textColor = _textColor, numberOfLines = _numberOfLines;
- (void)dealloc {
    [_text release];
    [_textColor release];
    [super dealloc];
}
@end

@interface UIButton : UIView {
    NSString *_title;
    UIColor *_titleColor;
    id _target;
    SEL _action;
}
+ (instancetype)buttonWithType:(NSInteger)type;
- (void)setTitle:(NSString *)title forState:(NSUInteger)state;
- (NSString *)titleForState:(NSUInteger)state;
- (void)setTitleColor:(UIColor *)color forState:(NSUInteger)state;
- (void)addTarget:(id)target action:(SEL)action forControlEvents:(NSUInteger)events;
- (void)sendActionsForControlEvents:(NSUInteger)events;
@end

@implementation UIButton
+ (instancetype)buttonWithType:(NSInteger)type {
    (void)type;
    return [[[self alloc] initWithFrame:CGRectZero] autorelease];
}
- (void)dealloc {
    [_title release];
    [_titleColor release];
    [super dealloc];
}
- (void)setTitle:(NSString *)title forState:(NSUInteger)state {
    (void)state;
    [_title release];
    _title = [title copy];
}
- (NSString *)titleForState:(NSUInteger)state {
    (void)state;
    return _title;
}
- (void)setTitleColor:(UIColor *)color forState:(NSUInteger)state {
    (void)state;
    [_titleColor release];
    _titleColor = [color retain];
}
- (void)addTarget:(id)target action:(SEL)action forControlEvents:(NSUInteger)events {
    (void)events;
    _target = target;
    _action = action;
}
- (void)sendActionsForControlEvents:(NSUInteger)events {
    (void)events;
    if (_target && _action && [_target respondsToSelector:_action]) {
        ((void (*)(id, SEL, id))objc_msgSend)(_target, _action, self);
    }
}
@end

@interface UITextField : UIView {
    id _target;
    SEL _action;
}
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *placeholder;
- (void)addTarget:(id)target action:(SEL)action forControlEvents:(NSUInteger)events;
- (void)sendActionsForControlEvents:(NSUInteger)events;
@end

@implementation UITextField
@synthesize text = _text, placeholder = _placeholder;
- (void)dealloc {
    [_text release];
    [_placeholder release];
    [super dealloc];
}
- (void)addTarget:(id)target action:(SEL)action forControlEvents:(NSUInteger)events {
    (void)events;
    _target = target;
    _action = action;
}
- (void)sendActionsForControlEvents:(NSUInteger)events {
    (void)events;
    if (_target && _action && [_target respondsToSelector:_action]) {
        ((void (*)(id, SEL, id))objc_msgSend)(_target, _action, self);
    }
}
@end

@interface UIImageView : UIView
@property (nonatomic, retain) UIImage *image;
@end

@implementation UIImageView
@synthesize image = _image;
- (void)dealloc {
    [_image release];
    [super dealloc];
}
@end

@interface UIViewController : UIResponder {
    UIView *_view;
    NSString *_title;
    CGSize _preferredContentSize;
}
- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil;
- (instancetype)initWithCoder:(NSCoder *)coder;
@property (nonatomic, retain) UIView *view;
@property (nonatomic, readonly, retain) UIView *viewIfLoaded;
@property (nonatomic, readonly, getter=isViewLoaded) BOOL viewLoaded;
@property (nonatomic, copy) NSString *title;
@property (nonatomic) CGSize preferredContentSize;
- (void)loadView;
- (void)viewDidLoad;
- (void)viewWillAppear:(BOOL)animated;
- (void)viewDidAppear:(BOOL)animated;
- (void)viewWillDisappear:(BOOL)animated;
- (void)viewDidDisappear:(BOOL)animated;
- (void)viewWillLayoutSubviews;
- (void)viewDidLayoutSubviews;
@end

@implementation UIViewController
@synthesize title = _title, preferredContentSize = _preferredContentSize;

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    (void)nibNameOrNil;
    (void)nibBundleOrNil;
    return [super init];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    (void)coder;
    return [super init];
}
- (void)dealloc {
    [_view release];
    [_title release];
    [super dealloc];
}
- (BOOL)isViewLoaded { return _view != nil; }
- (UIView *)viewIfLoaded { return _view; }
- (UIView *)view {
    if (!_view) {
        [self loadView];
        [self viewDidLoad];
    }
    return _view;
}
- (void)setView:(UIView *)view {
    if (_view == view) return;
    [_view release];
    _view = [view retain];
}
- (void)loadView {
    self.view = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 800, 600)] autorelease];
}
- (void)viewDidLoad {}
- (void)viewWillAppear:(BOOL)animated { (void)animated; }
- (void)viewDidAppear:(BOOL)animated { (void)animated; }
- (void)viewWillDisappear:(BOOL)animated { (void)animated; }
- (void)viewDidDisappear:(BOOL)animated { (void)animated; }
- (void)viewWillLayoutSubviews {}
- (void)viewDidLayoutSubviews {}
@end
