/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Catalyst UIKit text input, menu system (bridging into Yozora
 * menu protocol and Suisei IR), commands, edit/context menus, drag/drop,
 * and document/activity pickers.
 */
#import "KidoUIKitInternal.h"

#include <objc/message.h>

static id kui_copy_or_retain(id obj)
{
    if (!obj) return nil;
    if ([obj respondsToSelector:@selector(copyWithZone:)])
        return KUI_COPY(obj);
    return KUI_RETAIN(obj);
}

/* --- Text Input: UITextPosition, UITextRange, UITextSelectionRect, Tokenizer, UITextField --- */

@implementation UITextPosition {
    NSInteger _kidoOffset;
}

@synthesize kidoOffset = _kidoOffset;

+ (instancetype)kidoPositionWithOffset:(NSInteger)offset
{
    UITextPosition *p = KUI_AUTORELEASE([[self alloc] init]);
    if (p) p->_kidoOffset = offset;
    return p;
}

@end

@implementation UITextRange {
    UITextPosition *_start;
    UITextPosition *_end;
}

@synthesize start = _start;
@synthesize end = _end;

+ (instancetype)kidoRangeWithStart:(UITextPosition *)start end:(UITextPosition *)end
{
    UITextRange *r = KUI_AUTORELEASE([[self alloc] init]);
    if (r) {
        r->_start = KUI_RETAIN(start ?: [UITextPosition kidoPositionWithOffset:0]);
        r->_end = KUI_RETAIN(end ?: r->_start);
    }
    return r;
}

- (void)dealloc
{
    KUI_RELEASE(_start);
    KUI_RELEASE(_end);
    KUI_SUPER_DEALLOC();
}

- (BOOL)isEmpty
{
    if (!_start || !_end) return YES;
    return _start.kidoOffset == _end.kidoOffset;
}

@end

@implementation UITextSelectionRect {
    CGRect _rect;
    NSInteger _writingDirection;
    BOOL _containsStart;
    BOOL _containsEnd;
    BOOL _isVertical;
}

@synthesize rect = _rect;
@synthesize writingDirection = _writingDirection;
@synthesize containsStart = _containsStart;
@synthesize containsEnd = _containsEnd;
@synthesize isVertical = _isVertical;

@end

@implementation UITextInputStringTokenizer {
    __unsafe_unretained id<UITextInput> _textInput;
}

- (instancetype)initWithTextInput:(id<UITextInput>)textInput
{
    self = [super init];
    if (self) {
        _textInput = textInput;
    }
    return self;
}

- (UITextRange *)rangeEnclosingPosition:(UITextPosition *)position
                        withGranularity:(UITextGranularity)granularity
                            inDirection:(NSInteger)direction
{
    (void)granularity;
    (void)direction;
    if (!position) return nil;
    return [UITextRange kidoRangeWithStart:position end:position];
}

- (BOOL)isPosition:(UITextPosition *)position
        atBoundary:(UITextGranularity)granularity
       inDirection:(NSInteger)direction
{
    (void)position;
    (void)granularity;
    (void)direction;
    return NO;
}

- (UITextPosition *)positionFromPosition:(UITextPosition *)position
                              toBoundary:(UITextGranularity)granularity
                             inDirection:(NSInteger)direction
{
    (void)granularity;
    if (!position) return nil;
    NSInteger delta = (direction == UITextStorageDirectionBackward || direction == UITextLayoutDirectionLeft) ? -1 : 1;
    if (_textInput && [_textInput respondsToSelector:@selector(positionFromPosition:offset:)])
        return [_textInput positionFromPosition:position offset:delta] ?: position;
    return position;
}

- (BOOL)isPosition:(UITextPosition *)position
    withinTextUnit:(UITextGranularity)granularity
       inDirection:(NSInteger)direction
{
    (void)position;
    (void)granularity;
    (void)direction;
    return YES;
}

@end

@implementation UITextLoupeSession
+ (instancetype)beginLoupeSessionAtPoint:(CGPoint)point
                 fromSelectionWidgetView:(UIView *)selectionWidget
                                  inView:(UIView *)interactionView
{
    (void)point; (void)selectionWidget; (void)interactionView;
    return KUI_AUTORELEASE([[self alloc] init]);
}

- (void)moveToPoint:(CGPoint)point withCaretRect:(CGRect)caretRect trackingCaret:(BOOL)tracksCaret
{
    (void)point; (void)caretRect; (void)tracksCaret;
}

- (void)moveToPoint:(CGPoint)point withCaretRect:(CGRect)caretRect tracksCaret:(BOOL)tracksCaret
{
    [self moveToPoint:point withCaretRect:caretRect trackingCaret:tracksCaret];
}

- (void)invalidate {}
@end

@implementation UITextField {
    NSMutableString *_buffer;
    NSAttributedString *_attributedText;
    NSString *_placeholder;
    id _font;
    UIColor *_textColor;
    __unsafe_unretained id _delegate;
    __unsafe_unretained id _inputDelegate;
    UITextContentType _textContentType;
    BOOL _secureTextEntry;
    NSInteger _textAlignment;
    NSInteger _borderStyle;
    NSInteger _clearButtonMode;
    NSInteger _autocapitalizationType;
    NSInteger _autocorrectionType;
    NSInteger _spellCheckingType;
    NSInteger _smartQuotesType;
    NSInteger _smartDashesType;
    NSInteger _smartInsertDeleteType;
    NSInteger _inlinePredictionType;
    NSInteger _returnKeyType;
    BOOL _enablesReturnKeyAutomatically;
    UITextRange *_selectedTextRange;
    UITextRange *_markedTextRange;
}

@synthesize placeholder = _placeholder;
@synthesize font = _font;
@synthesize textColor = _textColor;
@synthesize delegate = _delegate;
@synthesize inputDelegate = _inputDelegate;
@synthesize textContentType = _textContentType;
@synthesize secureTextEntry = _secureTextEntry;
@synthesize textAlignment = _textAlignment;
@synthesize borderStyle = _borderStyle;
@synthesize clearButtonMode = _clearButtonMode;
@synthesize autocapitalizationType = _autocapitalizationType;
@synthesize autocorrectionType = _autocorrectionType;
@synthesize spellCheckingType = _spellCheckingType;
@synthesize smartQuotesType = _smartQuotesType;
@synthesize smartDashesType = _smartDashesType;
@synthesize smartInsertDeleteType = _smartInsertDeleteType;
@synthesize inlinePredictionType = _inlinePredictionType;
@synthesize returnKeyType = _returnKeyType;
@synthesize enablesReturnKeyAutomatically = _enablesReturnKeyAutomatically;
@synthesize markedTextRange = _markedTextRange;

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        _buffer = [[NSMutableString alloc] init];
        _textColor = KUI_RETAIN([UIColor labelColor]);
        UITextPosition *zero = [UITextPosition kidoPositionWithOffset:0];
        _selectedTextRange = KUI_RETAIN([UITextRange kidoRangeWithStart:zero end:zero]);
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_buffer);
    KUI_RELEASE(_attributedText);
    KUI_RELEASE(_placeholder);
    KUI_RELEASE(_font);
    KUI_RELEASE(_textColor);
    KUI_RELEASE(_selectedTextRange);
    KUI_RELEASE(_markedTextRange);
    KUI_SUPER_DEALLOC();
}

- (NSAttributedString *)attributedText
{
    if (_attributedText) return _attributedText;
    return KUI_AUTORELEASE([[NSAttributedString alloc] initWithString:_buffer]);
}

- (void)setAttributedText:(NSAttributedString *)attributedText
{
    NSAttributedString *cp = KUI_COPY(attributedText);
    NSAttributedString *old = _attributedText;
    _attributedText = cp;
    KUI_RELEASE(old);
    [self kuiSetPlainText:(attributedText ? attributedText.string : @"") clearAttributed:NO];
}

- (UITextPosition *)closestPositionToPoint:(CGPoint)point
{
    (void)point;
    return [UITextPosition kidoPositionWithOffset:(NSInteger)_buffer.length];
}

- (BOOL)canBecomeFirstResponder { return YES; }

- (NSString *)text
{
    NSString *copy = KUI_COPY(_buffer);
    return KUI_AUTORELEASE(copy);
}

- (void)kuiSetPlainText:(NSString *)text clearAttributed:(BOOL)clearAttr
{
    if (clearAttr && _attributedText) {
        NSAttributedString *oldAttr = _attributedText;
        _attributedText = nil;
        KUI_RELEASE(oldAttr);
    }
    [_buffer setString:(text ?: @"")];
    UITextPosition *end = [UITextPosition kidoPositionWithOffset:(NSInteger)_buffer.length];
    UITextRange *nextSel = KUI_RETAIN([UITextRange kidoRangeWithStart:end end:end]);
    UITextRange *oldSel = _selectedTextRange;
    _selectedTextRange = nextSel;
    KUI_RELEASE(oldSel);
    UITextRange *oldMarked = _markedTextRange;
    _markedTextRange = nil;
    KUI_RELEASE(oldMarked);
    [self setNeedsDisplay];
}

- (void)setText:(NSString *)text
{
    [self kuiSetPlainText:text clearAttributed:YES];
}

- (BOOL)hasText { return _buffer.length > 0u; }

- (void)insertText:(NSString *)text
{
    if (text.length == 0u) return;
    if (_attributedText) {
        NSAttributedString *oldAttr = _attributedText;
        _attributedText = nil;
        KUI_RELEASE(oldAttr);
    }
    [_buffer appendString:text];
    UITextPosition *end = [UITextPosition kidoPositionWithOffset:(NSInteger)_buffer.length];
    UITextRange *nextSel = KUI_RETAIN([UITextRange kidoRangeWithStart:end end:end]);
    UITextRange *oldSel = _selectedTextRange;
    _selectedTextRange = nextSel;
    KUI_RELEASE(oldSel);
    [self setNeedsDisplay];
}

- (void)deleteBackward
{
    if (_buffer.length == 0u) return;
    if (_attributedText) {
        NSAttributedString *oldAttr = _attributedText;
        _attributedText = nil;
        KUI_RELEASE(oldAttr);
    }
    [_buffer deleteCharactersInRange:NSMakeRange(_buffer.length - 1u, 1u)];
    UITextPosition *end = [UITextPosition kidoPositionWithOffset:(NSInteger)_buffer.length];
    UITextRange *nextSel = KUI_RETAIN([UITextRange kidoRangeWithStart:end end:end]);
    UITextRange *oldSel = _selectedTextRange;
    _selectedTextRange = nextSel;
    KUI_RELEASE(oldSel);
    [self setNeedsDisplay];
}

- (UITextRange *)selectedTextRange { return _selectedTextRange; }
- (void)setSelectedTextRange:(UITextRange *)selectedTextRange
{
    if (_selectedTextRange == selectedTextRange) return;
    UITextRange *nextSel = KUI_RETAIN(selectedTextRange);
    UITextRange *old = _selectedTextRange;
    _selectedTextRange = nextSel;
    KUI_RELEASE(old);
}

- (UITextPosition *)beginningOfDocument { return [UITextPosition kidoPositionWithOffset:0]; }
- (UITextPosition *)endOfDocument { return [UITextPosition kidoPositionWithOffset:(NSInteger)_buffer.length]; }

- (NSString *)textInRange:(UITextRange *)range
{
    if (!range) return @"";
    NSInteger len = (NSInteger)_buffer.length;
    NSInteger s = range.start.kidoOffset;
    NSInteger e = range.end.kidoOffset;
    if (s < 0) s = 0;
    if (s > len) s = len;
    if (e > len) e = len;
    if (e <= s) return @"";
    return [_buffer substringWithRange:NSMakeRange((NSUInteger)s, (NSUInteger)(e - s))];
}

- (void)replaceRange:(UITextRange *)range withText:(NSString *)text
{
    if (!range) return;
    if (_attributedText) {
        NSAttributedString *oldAttr = _attributedText;
        _attributedText = nil;
        KUI_RELEASE(oldAttr);
    }
    NSInteger len = (NSInteger)_buffer.length;
    NSInteger s = range.start.kidoOffset;
    NSInteger e = range.end.kidoOffset;
    if (s < 0) s = 0;
    if (s > len) s = len;
    if (e > len) e = len;
    if (e < s) e = s;
    [_buffer replaceCharactersInRange:NSMakeRange((NSUInteger)s, (NSUInteger)(e - s))
                           withString:(text ?: @"")];
    [self setNeedsDisplay];
}

- (void)setMarkedText:(NSString *)markedText selectedRange:(NSRange)selectedRange
{
    if (_attributedText) {
        NSAttributedString *oldAttr = _attributedText;
        _attributedText = nil;
        KUI_RELEASE(oldAttr);
    }
    NSInteger len = (NSInteger)_buffer.length;
    NSInteger s = len;
    NSInteger e = len;
    UITextRange *targetRange = _markedTextRange ?: _selectedTextRange;
    if (targetRange) {
        s = targetRange.start.kidoOffset;
        e = targetRange.end.kidoOffset;
        if (s < 0) s = 0;
        if (s > len) s = len;
        if (e > len) e = len;
        if (e < s) e = s;
    }
    NSString *insert = markedText ?: @"";
    [_buffer replaceCharactersInRange:NSMakeRange((NSUInteger)s, (NSUInteger)(e - s))
                           withString:insert];
    if (insert.length == 0u) {
        [self unmarkText];
        UITextPosition *caret = [UITextPosition kidoPositionWithOffset:s];
        UITextRange *nextSel = KUI_RETAIN([UITextRange kidoRangeWithStart:caret end:caret]);
        UITextRange *oldSel = _selectedTextRange;
        _selectedTextRange = nextSel;
        KUI_RELEASE(oldSel);
    } else {
        NSInteger endOff = s + (NSInteger)insert.length;
        UITextRange *nextMarked = KUI_RETAIN([UITextRange kidoRangeWithStart:[UITextPosition kidoPositionWithOffset:s]
                                                                         end:[UITextPosition kidoPositionWithOffset:endOff]]);
        UITextRange *oldMarked = _markedTextRange;
        _markedTextRange = nextMarked;
        KUI_RELEASE(oldMarked);

        NSUInteger relLoc = selectedRange.location;
        if (relLoc > insert.length) relLoc = insert.length;
        NSUInteger relLen = selectedRange.length;
        if (relLen > insert.length - relLoc) relLen = insert.length - relLoc;
        NSInteger selStart = s + (NSInteger)relLoc;
        NSInteger selEnd = selStart + (NSInteger)relLen;
        UITextRange *nextSel = KUI_RETAIN([UITextRange kidoRangeWithStart:[UITextPosition kidoPositionWithOffset:selStart]
                                                                      end:[UITextPosition kidoPositionWithOffset:selEnd]]);
        UITextRange *oldSel = _selectedTextRange;
        _selectedTextRange = nextSel;
        KUI_RELEASE(oldSel);
    }
    [self setNeedsDisplay];
}

- (void)unmarkText
{
    UITextRange *old = _markedTextRange;
    _markedTextRange = nil;
    KUI_RELEASE(old);
}

- (UITextRange *)textRangeFromPosition:(UITextPosition *)fromPosition toPosition:(UITextPosition *)toPosition
{
    return [UITextRange kidoRangeWithStart:fromPosition end:toPosition];
}

- (UITextPosition *)positionFromPosition:(UITextPosition *)position offset:(NSInteger)offset
{
    if (!position) return nil;
    NSInteger next = 0;
    if (__builtin_add_overflow(position.kidoOffset, offset, &next))
        return nil;
    if (next < 0 || next > (NSInteger)_buffer.length) return nil;
    return [UITextPosition kidoPositionWithOffset:next];
}

- (NSComparisonResult)comparePosition:(UITextPosition *)position toPosition:(UITextPosition *)other
{
    NSInteger a = position ? position.kidoOffset : 0;
    NSInteger b = other ? other.kidoOffset : 0;
    if (a < b) return NSOrderedAscending;
    if (a > b) return NSOrderedDescending;
    return NSOrderedSame;
}

- (NSInteger)offsetFromPosition:(UITextPosition *)from toPosition:(UITextPosition *)toPosition
{
    NSInteger a = from ? from.kidoOffset : 0;
    NSInteger b = toPosition ? toPosition.kidoOffset : 0;
    NSInteger diff = 0;
    if (__builtin_sub_overflow(b, a, &diff))
        return (b > a) ? NSIntegerMax : NSIntegerMin;
    return diff;
}

@end

/* --- Menus, Actions, Commands, KeyCommands --- */

@implementation UIMenuElement {
    NSString *_title;
    NSString *_subtitle;
    UIImage *_image;
}

@synthesize title = _title;
@synthesize subtitle = _subtitle;
@synthesize image = _image;

- (instancetype)initWithKidoBaseTitle:(NSString *)title image:(UIImage *)image
{
    self = [super init];
    if (self) {
        _title = KUI_COPY(title ?: @"");
        _image = KUI_RETAIN(image);
    }
    return self;
}

- (void)kuiSetTitle:(NSString *)title
{
    if (_title == title) return;
    NSString *old = _title;
    _title = KUI_COPY(title ?: @"");
    KUI_RELEASE(old);
}

- (void)kuiSetImage:(UIImage *)image
{
    if (_image == image) return;
    UIImage *old = _image;
    _image = KUI_RETAIN(image);
    KUI_RELEASE(old);
}

- (void)dealloc
{
    KUI_RELEASE(_title);
    KUI_RELEASE(_subtitle);
    KUI_RELEASE(_image);
    KUI_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    UIMenuElement *c = [[[self class] allocWithZone:zone] initWithKidoBaseTitle:_title image:_image];
    if (c) c.subtitle = _subtitle;
    return c;
}

@end

@implementation UICommandAlternate {
    NSString *_title;
    SEL _action;
    UIKeyModifierFlags _modifierFlags;
}

@synthesize title = _title;
@synthesize action = _action;
@synthesize modifierFlags = _modifierFlags;

+ (instancetype)alternateWithTitle:(NSString *)title action:(SEL)action modifierFlags:(UIKeyModifierFlags)modifierFlags
{
    UICommandAlternate *alt = KUI_AUTORELEASE([[self alloc] init]);
    if (alt) {
        alt->_title = KUI_COPY(title ?: @"");
        alt->_action = action;
        alt->_modifierFlags = modifierFlags;
    }
    return alt;
}

- (void)dealloc
{
    KUI_RELEASE(_title);
    KUI_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    UICommandAlternate *c = [[[self class] allocWithZone:zone] init];
    if (c) {
        c->_title = KUI_COPY(_title);
        c->_action = _action;
        c->_modifierFlags = _modifierFlags;
    }
    return c;
}

@end

@implementation UIAction {
    NSString *_discoverabilityTitle;
    UIActionIdentifier _identifier;
    UIMenuElementAttributes _attributes;
    UIMenuElementState _state;
    __unsafe_unretained id _sender;
    void (^_handler)(UIAction *);
}

@dynamic title;
@dynamic image;
@synthesize discoverabilityTitle = _discoverabilityTitle;
@synthesize identifier = _identifier;
@synthesize attributes = _attributes;
@synthesize state = _state;
@synthesize sender = _sender;

- (NSString *)title { return [super title]; }
- (void)setTitle:(NSString *)title { [self kuiSetTitle:title]; }
- (UIImage *)image { return [super image]; }
- (void)setImage:(UIImage *)image { [self kuiSetImage:image]; }

+ (instancetype)actionWithTitle:(NSString *)title
                          image:(UIImage *)image
                     identifier:(UIActionIdentifier)identifier
                        handler:(void (^)(UIAction *))handler
{
    return KUI_AUTORELEASE([[self alloc] initWithKidoTitle:title
                                                     image:image
                                                identifier:identifier
                                      discoverabilityTitle:nil
                                                attributes:0
                                                     state:UIMenuElementStateOff
                                                   handler:handler]);
}

- (instancetype)initWithKidoTitle:(NSString *)title
                            image:(UIImage *)image
                       identifier:(UIActionIdentifier)identifier
             discoverabilityTitle:(NSString *)discoverabilityTitle
                       attributes:(UIMenuElementAttributes)attributes
                            state:(UIMenuElementState)state
                          handler:(void (^)(UIAction *))handler
{
    self = [super initWithKidoBaseTitle:title image:image];
    if (self) {
        _identifier = KUI_COPY(identifier ?: [[NSUUID UUID] UUIDString]);
        _discoverabilityTitle = KUI_COPY(discoverabilityTitle);
        _attributes = attributes;
        _state = state;
        _handler = KUI_COPY(handler);
    }
    return self;
}

+ (instancetype)actionWithHandler:(void (^)(UIAction *))handler
{
    return [self actionWithTitle:@"" image:nil identifier:nil handler:handler];
}

- (void)dealloc
{
    KUI_RELEASE(_discoverabilityTitle);
    KUI_RELEASE(_identifier);
    KUI_RELEASE(_handler);
    KUI_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    UIAction *c = [[[self class] allocWithZone:zone] initWithKidoBaseTitle:self.title image:self.image];
    if (c) {
        c.subtitle = self.subtitle;
        c->_discoverabilityTitle = KUI_COPY(_discoverabilityTitle);
        c->_identifier = KUI_COPY(_identifier);
        c->_attributes = _attributes;
        c->_state = _state;
        c->_handler = KUI_COPY(_handler);
    }
    return c;
}

- (void)performWithSender:(id)sender target:(id)target
{
    (void)target;
    if (_attributes & UIMenuElementAttributesDisabled) return;
    KUI_HOLD_LOCAL(holdSelf, self);
    void (^h)(UIAction *) = KUI_COPY(_handler);
    _sender = sender;
    if (h)
        h(self);
    _sender = nil;
    KUI_RELEASE(h);
    KUI_DROP_LOCAL(holdSelf);
}

@end

@implementation UICommand {
    NSString *_discoverabilityTitle;
    SEL _action;
    id _propertyList;
    UIMenuElementAttributes _attributes;
    UIMenuElementState _state;
    NSArray *_alternates;
}

@dynamic title;
@dynamic image;
@synthesize discoverabilityTitle = _discoverabilityTitle;
@synthesize action = _action;
@synthesize propertyList = _propertyList;
@synthesize attributes = _attributes;
@synthesize state = _state;
@synthesize alternates = _alternates;

- (NSString *)title { return [super title]; }
- (void)setTitle:(NSString *)title { [self kuiSetTitle:title]; }
- (UIImage *)image { return [super image]; }
- (void)setImage:(UIImage *)image { [self kuiSetImage:image]; }

+ (instancetype)commandWithTitle:(NSString *)title
                           image:(UIImage *)image
                          action:(SEL)action
                    propertyList:(id)propertyList
{
    return [self commandWithTitle:title image:image action:action propertyList:propertyList alternates:[NSArray array]];
}

+ (instancetype)commandWithTitle:(NSString *)title
                           image:(UIImage *)image
                          action:(SEL)action
                    propertyList:(id)propertyList
                      alternates:(NSArray *)alternates
{
    return KUI_AUTORELEASE([[self alloc] initWithKidoTitle:title
                                                     image:image
                                                    action:action
                                              propertyList:propertyList
                                                alternates:alternates
                                      discoverabilityTitle:nil
                                                attributes:0
                                                     state:UIMenuElementStateOff]);
}

- (instancetype)initWithKidoTitle:(NSString *)title
                            image:(UIImage *)image
                           action:(SEL)action
                     propertyList:(id)propertyList
                       alternates:(NSArray *)alternates
             discoverabilityTitle:(NSString *)discoverabilityTitle
                       attributes:(UIMenuElementAttributes)attributes
                            state:(UIMenuElementState)state
{
    self = [super initWithKidoBaseTitle:title image:image];
    if (self) {
        _action = action;
        _propertyList = KUI_RETAIN(propertyList);
        _alternates = KUI_COPY(alternates ?: [NSArray array]);
        _discoverabilityTitle = KUI_COPY(discoverabilityTitle);
        _attributes = attributes;
        _state = state;
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_discoverabilityTitle);
    KUI_RELEASE(_propertyList);
    KUI_RELEASE(_alternates);
    KUI_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    UICommand *c = [[[self class] allocWithZone:zone] initWithKidoBaseTitle:self.title image:self.image];
    if (c) {
        c.subtitle = self.subtitle;
        c->_discoverabilityTitle = KUI_COPY(_discoverabilityTitle);
        c->_action = _action;
        c->_propertyList = KUI_RETAIN(_propertyList);
        c->_attributes = _attributes;
        c->_state = _state;
        c->_alternates = KUI_COPY(_alternates);
    }
    return c;
}

@end

@implementation UIKeyCommand {
    NSString *_input;
    UIKeyModifierFlags _modifierFlags;
    BOOL _wantsPriorityOverSystemBehavior;
    BOOL _allowsAutomaticLocalization;
    BOOL _allowsAutomaticMirroring;
}

@synthesize input = _input;
@synthesize modifierFlags = _modifierFlags;
@synthesize wantsPriorityOverSystemBehavior = _wantsPriorityOverSystemBehavior;
@synthesize allowsAutomaticLocalization = _allowsAutomaticLocalization;
@synthesize allowsAutomaticMirroring = _allowsAutomaticMirroring;

+ (instancetype)commandWithTitle:(NSString *)title
                           image:(UIImage *)image
                          action:(SEL)action
                           input:(NSString *)input
                   modifierFlags:(UIKeyModifierFlags)modifierFlags
                    propertyList:(id)propertyList
{
    return [self commandWithTitle:title
                            image:image
                           action:action
                            input:input
                    modifierFlags:modifierFlags
                     propertyList:propertyList
                       alternates:[NSArray array]];
}

+ (instancetype)commandWithTitle:(NSString *)title
                           image:(UIImage *)image
                          action:(SEL)action
                           input:(NSString *)input
                   modifierFlags:(UIKeyModifierFlags)modifierFlags
                    propertyList:(id)propertyList
                      alternates:(NSArray *)alternates
{
    return KUI_AUTORELEASE([[self alloc] initWithKidoTitle:title
                                                     image:image
                                                    action:action
                                                     input:input
                                             modifierFlags:modifierFlags
                                              propertyList:propertyList
                                                alternates:alternates
                                      discoverabilityTitle:nil
                                                attributes:0
                                                     state:UIMenuElementStateOff]);
}

- (instancetype)initWithKidoTitle:(NSString *)title
                            image:(UIImage *)image
                           action:(SEL)action
                            input:(NSString *)input
                    modifierFlags:(UIKeyModifierFlags)modifierFlags
                     propertyList:(id)propertyList
                       alternates:(NSArray *)alternates
             discoverabilityTitle:(NSString *)discoverabilityTitle
                       attributes:(UIMenuElementAttributes)attributes
                            state:(UIMenuElementState)state
{
    self = [super initWithKidoTitle:title
                              image:image
                             action:action
                       propertyList:propertyList
                         alternates:alternates
               discoverabilityTitle:discoverabilityTitle
                         attributes:attributes
                              state:state];
    if (self) {
        _input = KUI_COPY(input ?: @"");
        _modifierFlags = modifierFlags;
        _allowsAutomaticLocalization = YES;
        _allowsAutomaticMirroring = YES;
    }
    return self;
}

+ (instancetype)keyCommandWithInput:(NSString *)input
                      modifierFlags:(UIKeyModifierFlags)modifierFlags
                             action:(SEL)action
{
    return [self commandWithTitle:@""
                            image:nil
                           action:action
                            input:input
                    modifierFlags:modifierFlags
                     propertyList:nil];
}

- (void)dealloc
{
    KUI_RELEASE(_input);
    KUI_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    UIKeyCommand *c = [super copyWithZone:zone];
    if (c) {
        c->_input = KUI_COPY(_input);
        c->_modifierFlags = _modifierFlags;
        c->_wantsPriorityOverSystemBehavior = _wantsPriorityOverSystemBehavior;
        c->_allowsAutomaticLocalization = _allowsAutomaticLocalization;
        c->_allowsAutomaticMirroring = _allowsAutomaticMirroring;
    }
    return c;
}

@end

@implementation UIDeferredMenuElement {
    void (^_provider)(void (^)(NSArray *));
    BOOL _uncached;
    NSArray *_cached;
}

+ (instancetype)elementWithProvider:(void (^)(void (^)(NSArray *)))elementProvider
{
    UIDeferredMenuElement *e = KUI_AUTORELEASE([[self alloc] initWithKidoBaseTitle:@"" image:nil]);
    if (e) {
        e->_provider = KUI_COPY(elementProvider);
        e->_uncached = NO;
    }
    return e;
}

+ (instancetype)elementWithUncachedProvider:(void (^)(void (^)(NSArray *)))elementProvider
{
    UIDeferredMenuElement *e = [self elementWithProvider:elementProvider];
    if (e) e->_uncached = YES;
    return e;
}

- (void)dealloc
{
    KUI_RELEASE(_provider);
    KUI_RELEASE(_cached);
    KUI_SUPER_DEALLOC();
}

- (NSArray *)kidoResolveElements
{
    if (!_uncached && _cached)
        return _cached;
    if (!_provider)
        return [NSArray array];
    __block BOOL done = NO;
    __block NSArray *resolved = nil;
    _provider(^(NSArray *elems) {
        if (done)
            return;
        done = YES;
        resolved = KUI_COPY(elems ?: [NSArray array]);
    });
    done = YES;
    if (!resolved)
        resolved = [[NSArray alloc] init];
    if (!_uncached) {
        NSArray *next = KUI_RETAIN(resolved);
        NSArray *old = _cached;
        _cached = next;
        KUI_RELEASE(old);
    }
    return KUI_AUTORELEASE(resolved);
}

@end

@implementation UIMenu {
    UIMenuIdentifier _identifier;
    UIMenuOptions _options;
    UIMenuElementSize _preferredElementSize;
    NSArray *_children;
}

@synthesize identifier = _identifier;
@synthesize options = _options;
@synthesize preferredElementSize = _preferredElementSize;
@synthesize children = _children;

+ (instancetype)menuWithChildren:(NSArray *)children
{
    return [self menuWithTitle:@"" image:nil identifier:nil options:0 children:children];
}

+ (instancetype)menuWithTitle:(NSString *)title children:(NSArray *)children
{
    return [self menuWithTitle:title image:nil identifier:nil options:0 children:children];
}

+ (instancetype)menuWithTitle:(NSString *)title
                        image:(UIImage *)image
                   identifier:(UIMenuIdentifier)identifier
                      options:(UIMenuOptions)options
                     children:(NSArray *)children
{
    return KUI_AUTORELEASE([[self alloc] initWithKidoTitle:title
                                                  subtitle:nil
                                                     image:image
                                                identifier:identifier
                                                   options:options
                                      preferredElementSize:UIMenuElementSizeAutomatic
                                                  children:children]);
}

- (instancetype)initWithKidoTitle:(NSString *)title
                         subtitle:(NSString *)subtitle
                            image:(UIImage *)image
                       identifier:(UIMenuIdentifier)identifier
                          options:(UIMenuOptions)options
             preferredElementSize:(UIMenuElementSize)preferredElementSize
                         children:(NSArray *)children
{
    self = [super initWithKidoBaseTitle:title image:image];
    if (self) {
        if (subtitle) self.subtitle = subtitle;
        _identifier = KUI_COPY(identifier ?: @"");
        _options = options;
        _preferredElementSize = preferredElementSize;
        _children = KUI_COPY(children ?: [NSArray array]);
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_identifier);
    KUI_RELEASE(_children);
    KUI_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    UIMenu *c = [[[self class] allocWithZone:zone] initWithKidoBaseTitle:self.title image:self.image];
    if (c) {
        c.subtitle = self.subtitle;
        c->_identifier = KUI_COPY(_identifier);
        c->_options = _options;
        c->_preferredElementSize = _preferredElementSize;
        c->_children = KUI_COPY(_children);
    }
    return c;
}

- (UIMenu *)menuByReplacingChildren:(NSArray *)newChildren
{
    UIMenu *m = [UIMenu menuWithTitle:self.title
                                image:self.image
                           identifier:_identifier
                              options:_options
                             children:newChildren];
    m.subtitle = self.subtitle;
    m.preferredElementSize = _preferredElementSize;
    return m;
}

- (void)kidoFlattenIntoYozoraItems:(NSMutableData *)itemsBuf
                            titles:(NSMutableArray *)titles
                          idToElem:(NSMutableDictionary *)idMap
                          parentID:(uint32_t)parentID
                            nextID:(uint32_t *)nextID
{
    [self kidoFlattenIntoYozoraItems:itemsBuf titles:titles idToElem:idMap parentID:parentID nextID:nextID depth:0u];
}

- (void)kidoFlattenIntoYozoraItems:(NSMutableData *)itemsBuf
                            titles:(NSMutableArray *)titles
                          idToElem:(NSMutableDictionary *)idMap
                          parentID:(uint32_t)parentID
                            nextID:(uint32_t *)nextID
                             depth:(uint32_t)depth
{
    if (!itemsBuf || !titles || !idMap || !nextID || depth >= kUiMaxTreeDepth) return;
    for (UIMenuElement *elem in _children) {
        if ([elem isKindOfClass:[UIDeferredMenuElement class]]) {
            NSArray *resolved = [(UIDeferredMenuElement *)elem kidoResolveElements];
            UIMenu *tmp = [UIMenu menuWithTitle:@"" children:resolved];
            [tmp kidoFlattenIntoYozoraItems:itemsBuf titles:titles idToElem:idMap parentID:parentID nextID:nextID depth:depth + 1u];
            continue;
        }
        if ([elem isKindOfClass:[UIMenu class]]) {
            UIMenu *sub = (UIMenu *)elem;
            if ((sub.options & UIMenuOptionsDisplayInline) != 0u) {
                [sub kidoFlattenIntoYozoraItems:itemsBuf titles:titles idToElem:idMap parentID:parentID nextID:nextID depth:depth + 1u];
                continue;
            }
            uint32_t myID = (*nextID)++;
            yz_menu_item_t rec;
            memset(&rec, 0, sizeof(rec));
            rec.item_id = myID;
            rec.parent_id = parentID;
            rec.flags = YZ_MENU_ENABLED | YZ_MENU_SUBMENU;
            NSString *title = sub.title ?: @"";
            NSData *utf8 = [title dataUsingEncoding:NSUTF8StringEncoding];
            rec.title_len = (uint16_t)(utf8.length > 0xFFFFu ? 0xFFFFu : utf8.length);
            [itemsBuf appendBytes:&rec length:sizeof(rec)];
            [titles addObject:title];
            idMap[@(myID)] = sub;
            [sub kidoFlattenIntoYozoraItems:itemsBuf titles:titles idToElem:idMap parentID:myID nextID:nextID depth:depth + 1u];
            continue;
        }
        uint32_t myID = (*nextID)++;
        yz_menu_item_t rec;
        memset(&rec, 0, sizeof(rec));
        rec.item_id = myID;
        rec.parent_id = parentID;
        rec.flags = YZ_MENU_ENABLED;
        if ([elem isKindOfClass:[UIAction class]]) {
            UIAction *act = (UIAction *)elem;
            if (act.attributes & UIMenuElementAttributesDisabled) rec.flags &= ~YZ_MENU_ENABLED;
            if (act.state == UIMenuElementStateOn) rec.flags |= YZ_MENU_CHECKED;
        } else if ([elem isKindOfClass:[UICommand class]]) {
            UICommand *cmd = (UICommand *)elem;
            if (cmd.attributes & UIMenuElementAttributesDisabled) rec.flags &= ~YZ_MENU_ENABLED;
            if (cmd.state == UIMenuElementStateOn) rec.flags |= YZ_MENU_CHECKED;
            if ([elem isKindOfClass:[UIKeyCommand class]]) {
                UIKeyCommand *kc = (UIKeyCommand *)elem;
                rec.key_mods = (uint32_t)kc.modifierFlags;
                const char *inCStr = kc.input.UTF8String;
                if (inCStr) {
                    size_t n = strlen(inCStr);
                    if (n >= sizeof(rec.key_equiv)) n = sizeof(rec.key_equiv) - 1u;
                    memcpy(rec.key_equiv, inCStr, n);
                }
            }
        }
        NSString *title = elem.title ?: @"";
        NSData *utf8 = [title dataUsingEncoding:NSUTF8StringEncoding];
        rec.title_len = (uint16_t)(utf8.length > 0xFFFFu ? 0xFFFFu : utf8.length);
        [itemsBuf appendBytes:&rec length:sizeof(rec)];
        [titles addObject:title];
        idMap[@(myID)] = elem;
    }
}

@end

/* --- UIMenuBuilder Concrete Implementation & UIMenuSystem --- */

@interface KidoUIMenuBuilder : NSObject <UIMenuBuilder>
- (instancetype)initWithSystem:(UIMenuSystem *)system rootMenu:(UIMenu *)root;
@property (nonatomic, readonly, retain) UIMenu *rootMenu;
@end

@implementation KidoUIMenuBuilder {
    __unsafe_unretained UIMenuSystem *_system;
    UIMenu *_rootMenu;
}

@synthesize system = _system;
@synthesize rootMenu = _rootMenu;

- (instancetype)initWithSystem:(UIMenuSystem *)system rootMenu:(UIMenu *)root
{
    self = [super init];
    if (self) {
        _system = system;
        _rootMenu = KUI_RETAIN(root);
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_rootMenu);
    KUI_SUPER_DEALLOC();
}

- (UIMenu *)kuiFindMenu:(UIMenuIdentifier)ident inMenu:(UIMenu *)menu depth:(uint32_t)depth
{
    if (!menu || ident.length == 0u || depth >= kUiMaxTreeDepth) return nil;
    if ([menu.identifier isEqualToString:ident]) return menu;
    for (UIMenuElement *e in menu.children) {
        if ([e isKindOfClass:[UIMenu class]]) {
            UIMenu *found = [self kuiFindMenu:ident inMenu:(UIMenu *)e depth:depth + 1u];
            if (found) return found;
        }
    }
    return nil;
}

- (UIAction *)kuiFindAction:(UIActionIdentifier)ident inMenu:(UIMenu *)menu depth:(uint32_t)depth
{
    if (!menu || ident.length == 0u || depth >= kUiMaxTreeDepth) return nil;
    for (UIMenuElement *e in menu.children) {
        if ([e isKindOfClass:[UIAction class]] && [[(UIAction *)e identifier] isEqualToString:ident])
            return (UIAction *)e;
        if ([e isKindOfClass:[UIMenu class]]) {
            UIAction *found = [self kuiFindAction:ident inMenu:(UIMenu *)e depth:depth + 1u];
            if (found) return found;
        }
    }
    return nil;
}

- (UIMenu *)kuiTransformMenu:(UIMenu *)menu block:(NSArray *(^)(UIMenu *m))fn depth:(uint32_t)depth
{
    if (!menu || depth >= kUiMaxTreeDepth) return menu;
    NSMutableArray *next = [NSMutableArray arrayWithCapacity:menu.children.count];
    for (UIMenuElement *e in menu.children) {
        if ([e isKindOfClass:[UIMenu class]]) {
            UIMenu *sub = [self kuiTransformMenu:(UIMenu *)e block:fn depth:depth + 1u];
            NSArray *repl = fn(sub);
            if (repl) {
                [next addObjectsFromArray:repl];
                continue;
            }
            [next addObject:sub];
        } else {
            [next addObject:e];
        }
    }
    return [menu menuByReplacingChildren:next];
}

- (void)kuiReplaceRootMenu:(UIMenu *)updated
{
    if (_rootMenu == updated) return;
    UIMenu *next = KUI_RETAIN(updated);
    UIMenu *old = _rootMenu;
    _rootMenu = next;
    KUI_RELEASE(old);
}

- (UIMenu *)menuForIdentifier:(UIMenuIdentifier)identifier
{
    return [self kuiFindMenu:identifier inMenu:_rootMenu depth:0u];
}

- (UIAction *)actionForIdentifier:(UIActionIdentifier)identifier
{
    return [self kuiFindAction:identifier inMenu:_rootMenu depth:0u];
}

- (void)replaceMenuForIdentifier:(UIMenuIdentifier)replacedIdentifier withMenu:(UIMenu *)replacementMenu
{
    if (!replacedIdentifier || !replacementMenu) return;
    UIMenu *updated = [self kuiTransformMenu:_rootMenu block:^NSArray *(UIMenu *m) {
        if ([m.identifier isEqualToString:replacedIdentifier])
            return [NSArray arrayWithObject:replacementMenu];
        return nil;
    } depth:0u];
    [self kuiReplaceRootMenu:updated];
}

- (void)replaceChildrenOfMenuForIdentifier:(UIMenuIdentifier)parentIdentifier
                         fromChildrenBlock:(NSArray *(^)(NSArray *))childrenBlock
{
    if (!parentIdentifier || !childrenBlock) return;
    UIMenu *updated = [self kuiTransformMenu:_rootMenu block:^NSArray *(UIMenu *m) {
        if ([m.identifier isEqualToString:parentIdentifier]) {
            NSArray *nc = childrenBlock(m.children);
            return [NSArray arrayWithObject:[m menuByReplacingChildren:(nc ?: [NSArray array])]];
        }
        return nil;
    } depth:0u];
    [self kuiReplaceRootMenu:updated];
}

- (void)insertSiblingMenu:(UIMenu *)siblingMenu beforeMenuForIdentifier:(UIMenuIdentifier)siblingIdentifier
{
    if (!siblingMenu || !siblingIdentifier) return;
    UIMenu *updated = [self kuiTransformMenu:_rootMenu block:^NSArray *(UIMenu *m) {
        if ([m.identifier isEqualToString:siblingIdentifier])
            return [NSArray arrayWithObjects:siblingMenu, m, nil];
        return nil;
    } depth:0u];
    [self kuiReplaceRootMenu:updated];
}

- (void)insertSiblingMenu:(UIMenu *)siblingMenu afterMenuForIdentifier:(UIMenuIdentifier)siblingIdentifier
{
    if (!siblingMenu || !siblingIdentifier) return;
    UIMenu *updated = [self kuiTransformMenu:_rootMenu block:^NSArray *(UIMenu *m) {
        if ([m.identifier isEqualToString:siblingIdentifier])
            return [NSArray arrayWithObjects:m, siblingMenu, nil];
        return nil;
    } depth:0u];
    [self kuiReplaceRootMenu:updated];
}

- (void)insertChildMenu:(UIMenu *)childMenu atStartOfMenuForIdentifier:(UIMenuIdentifier)parentIdentifier
{
    if (!childMenu || !parentIdentifier) return;
    [self replaceChildrenOfMenuForIdentifier:parentIdentifier fromChildrenBlock:^NSArray *(NSArray *old) {
        NSMutableArray *a = [NSMutableArray arrayWithObject:childMenu];
        [a addObjectsFromArray:old];
        return a;
    }];
}

- (void)insertChildMenu:(UIMenu *)childMenu atEndOfMenuForIdentifier:(UIMenuIdentifier)parentIdentifier
{
    if (!childMenu || !parentIdentifier) return;
    [self replaceChildrenOfMenuForIdentifier:parentIdentifier fromChildrenBlock:^NSArray *(NSArray *old) {
        NSMutableArray *a = [NSMutableArray arrayWithArray:old];
        [a addObject:childMenu];
        return a;
    }];
}

- (void)removeMenuForIdentifier:(UIMenuIdentifier)removedIdentifier
{
    if (!removedIdentifier) return;
    UIMenu *updated = [self kuiTransformMenu:_rootMenu block:^NSArray *(UIMenu *m) {
        if ([m.identifier isEqualToString:removedIdentifier])
            return [NSArray array];
        return nil;
    } depth:0u];
    [self kuiReplaceRootMenu:updated];
}

@end

@implementation UIMenuSystem {
    UIMenu *_rootMenu;
    NSMutableDictionary *_idToElem;
    BOOL _needsRebuild;
}

@synthesize kidoRootMenu = _rootMenu;

+ (UIMenuSystem *)mainSystem
{
    static UIMenuSystem *sMain = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sMain = [[UIMenuSystem alloc] init];
    });
    return sMain;
}

+ (UIMenuSystem *)contextSystem
{
    static UIMenuSystem *sCtx = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sCtx = [[UIMenuSystem alloc] init];
    });
    return sCtx;
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _idToElem = [[NSMutableDictionary alloc] init];
        _rootMenu = KUI_RETAIN([self kuiDefaultRootMenu]);
        _needsRebuild = YES;
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_rootMenu);
    KUI_RELEASE(_idToElem);
    KUI_SUPER_DEALLOC();
}

- (UIMenu *)kuiDefaultRootMenu
{
    NSString *appName = [[NSProcessInfo processInfo] processName] ?: @"Application";
    UIMenu *appM = [UIMenu menuWithTitle:appName image:nil identifier:UIMenuApplication options:0 children:@[
        [UIMenu menuWithTitle:@"" image:nil identifier:UIMenuAbout options:UIMenuOptionsDisplayInline children:@[]],
        [UIMenu menuWithTitle:@"" image:nil identifier:UIMenuPreferences options:UIMenuOptionsDisplayInline children:@[]],
    ]];
    UIMenu *fileM = [UIMenu menuWithTitle:@"File" image:nil identifier:UIMenuFile options:0 children:@[
        [UIMenu menuWithTitle:@"" image:nil identifier:UIMenuNewScene options:UIMenuOptionsDisplayInline children:@[]],
        [UIMenu menuWithTitle:@"" image:nil identifier:UIMenuOpen options:UIMenuOptionsDisplayInline children:@[]],
        [UIMenu menuWithTitle:@"Open Recent" image:nil identifier:UIMenuOpenRecent options:0 children:@[]],
        [UIMenu menuWithTitle:@"" image:nil identifier:UIMenuClose options:UIMenuOptionsDisplayInline children:@[]],
    ]];
    UIMenu *editM = [UIMenu menuWithTitle:@"Edit" image:nil identifier:UIMenuEdit options:0 children:@[
        [UIMenu menuWithTitle:@"" image:nil identifier:UIMenuFind options:UIMenuOptionsDisplayInline children:@[]],
        [UIMenu menuWithTitle:@"" image:nil identifier:UIMenuAutoFill options:UIMenuOptionsDisplayInline children:@[]],
    ]];
    UIMenu *fmtM = [UIMenu menuWithTitle:@"Format" image:nil identifier:UIMenuFormat options:0 children:@[]];
    UIMenu *viewM = [UIMenu menuWithTitle:@"View" image:nil identifier:UIMenuView options:0 children:@[
        [UIMenu menuWithTitle:@"" image:nil identifier:UIMenuSidebar options:UIMenuOptionsDisplayInline children:@[]],
    ]];
    UIMenu *winM = [UIMenu menuWithTitle:@"Window" image:nil identifier:UIMenuWindow options:0 children:@[]];
    return [UIMenu menuWithTitle:@"" image:nil identifier:@"com.apple.menu.root" options:0
                        children:@[ appM, fileM, editM, fmtM, viewM, winM ]];
}

- (void)setNeedsRebuild
{
    _needsRebuild = YES;
}

- (void)setNeedsRevalidate {}

- (void)kidoRebuildForResponder:(UIResponder *)responder
{
    KidoUIMenuBuilder *builder = KUI_AUTORELEASE([[KidoUIMenuBuilder alloc] initWithSystem:self
                                                                                  rootMenu:[self kuiDefaultRootMenu]]);
    UIResponder *target = responder ?: [UIApplication sharedApplication];
    [target buildMenuWithBuilder:builder];
    id<UIApplicationDelegate> del = [UIApplication sharedApplication].delegate;
    if (del && [(id)del respondsToSelector:@selector(buildMenuWithBuilder:)] && (id)del != target)
        [(id)del buildMenuWithBuilder:builder];

    UIMenu *nextRoot = KUI_RETAIN(builder.rootMenu);
    UIMenu *oldRoot = _rootMenu;
    _rootMenu = nextRoot;
    KUI_RELEASE(oldRoot);
    _needsRebuild = NO;
}

- (void)kidoSyncToYozoraClient:(id)client windowID:(uint32_t)winID
{
    if (!client || winID == 0u || !_rootMenu) return;
    if (_needsRebuild)
        [self kidoRebuildForResponder:[UIApplication sharedApplication].keyWindow.kidoFirstResponder];

    NSMutableData *itemsBuf = [NSMutableData data];
    NSMutableArray *titles = [NSMutableArray array];
    [_idToElem removeAllObjects];
    uint32_t nextID = 1u;
    [_rootMenu kidoFlattenIntoYozoraItems:itemsBuf titles:titles idToElem:_idToElem parentID:0u nextID:&nextID];
    uint32_t count = (uint32_t)titles.count;
    if (count == 0u) return;

    SEL sel = @selector(setMenuItems:titles:count:forWindow:);
    if ([client respondsToSelector:sel]) {
        ((BOOL (*)(id, SEL, const yz_menu_item_t *, NSArray *, uint32_t, uint32_t))objc_msgSend)(
            client, sel, (const yz_menu_item_t *)itemsBuf.bytes, titles, count, winID);
    }
}

- (BOOL)kidoInvokeItemID:(uint32_t)itemID sender:(id)sender
{
    UIMenuElement *elem = _idToElem[@(itemID)];
    if (!elem) return NO;
    if ([elem isKindOfClass:[UIAction class]]) {
        [(UIAction *)elem performWithSender:sender target:nil];
        return YES;
    }
    if ([elem isKindOfClass:[UICommand class]]) {
        UICommand *cmd = (UICommand *)elem;
        if (cmd.action)
            return [[UIApplication sharedApplication] sendAction:cmd.action to:nil from:cmd forEvent:nil];
    }
    return NO;
}

@end

@implementation UIMenuController {
    BOOL _menuVisible;
    NSArray *_menuItems;
    CGRect _menuFrame;
}

@synthesize menuVisible = _menuVisible;
@synthesize menuItems = _menuItems;
@synthesize menuFrame = _menuFrame;

+ (UIMenuController *)sharedMenuController
{
    static UIMenuController *sCtrl = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sCtrl = [[UIMenuController alloc] init];
    });
    return sCtrl;
}

- (void)dealloc
{
    KUI_RELEASE(_menuItems);
    KUI_SUPER_DEALLOC();
}

- (void)showMenuFromView:(UIView *)targetView rect:(CGRect)targetRect
{
    (void)targetView;
    _menuFrame = targetRect;
    _menuVisible = YES;
}

- (void)hideMenu { _menuVisible = NO; }
- (void)hideMenuFromView:(UIView *)targetView { (void)targetView; _menuVisible = NO; }
- (void)update {}

@end

@implementation UIContextMenuConfiguration {
    id _identifier;
    UIViewController *(^_previewProvider)(void);
    UIMenu *(^_actionProvider)(NSArray *);
}

@synthesize identifier = _identifier;
@synthesize kidoActionProvider = _actionProvider;

+ (instancetype)configurationWithIdentifier:(id)identifier
                            previewProvider:(UIViewController *(^)(void))previewProvider
                             actionProvider:(UIMenu *(^)(NSArray *))actionProvider
{
    UIContextMenuConfiguration *cfg = KUI_AUTORELEASE([[self alloc] init]);
    if (cfg) {
        cfg->_identifier = kui_copy_or_retain(identifier);
        cfg->_previewProvider = KUI_COPY(previewProvider);
        cfg->_actionProvider = KUI_COPY(actionProvider);
    }
    return cfg;
}

- (void)dealloc
{
    KUI_RELEASE(_identifier);
    KUI_RELEASE(_previewProvider);
    KUI_RELEASE(_actionProvider);
    KUI_SUPER_DEALLOC();
}

@end

@implementation UIContextMenuInteraction {
    __unsafe_unretained id _delegate;
    __unsafe_unretained UIView *_view;
}

@synthesize delegate = _delegate;
@synthesize view = _view;

- (instancetype)initWithDelegate:(id)delegate
{
    self = [super init];
    if (self) _delegate = delegate;
    return self;
}

- (void)willMoveToView:(UIView *)view { (void)view; }
- (void)didMoveToView:(UIView *)view { _view = view; }
- (CGPoint)locationInView:(UIView *)view { (void)view; return KUI_POINT_ZERO; }
- (void)dismissMenu {}

@end

@implementation UIEditMenuConfiguration {
    id _identifier;
    CGPoint _sourcePoint;
    NSInteger _preferredArrowDirection;
}

@synthesize identifier = _identifier;
@synthesize sourcePoint = _sourcePoint;
@synthesize preferredArrowDirection = _preferredArrowDirection;

+ (instancetype)configurationWithIdentifier:(id)identifier sourcePoint:(CGPoint)sourcePoint
{
    return KUI_AUTORELEASE([[self alloc] initWithKidoIdentifier:identifier sourcePoint:sourcePoint]);
}

- (instancetype)initWithKidoIdentifier:(id)identifier sourcePoint:(CGPoint)sourcePoint
{
    self = [super init];
    if (self) {
        _identifier = kui_copy_or_retain(identifier ?: [[NSUUID UUID] UUIDString]);
        _sourcePoint = sourcePoint;
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_identifier);
    KUI_SUPER_DEALLOC();
}

@end

@implementation UIEditMenuInteraction {
    __unsafe_unretained id _delegate;
    __unsafe_unretained UIView *_view;
    UIEditMenuConfiguration *_activeConfig;
}

@synthesize delegate = _delegate;
@synthesize view = _view;

- (instancetype)initWithDelegate:(id)delegate
{
    self = [super init];
    if (self) _delegate = delegate;
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_activeConfig);
    KUI_SUPER_DEALLOC();
}

- (void)willMoveToView:(UIView *)view { (void)view; }
- (void)didMoveToView:(UIView *)view { _view = view; }

- (void)presentEditMenuWithConfiguration:(UIEditMenuConfiguration *)configuration
{
    if (_activeConfig == configuration) return;
    UIEditMenuConfiguration *old = _activeConfig;
    _activeConfig = KUI_RETAIN(configuration);
    KUI_RELEASE(old);
}

- (void)dismissMenu
{
    UIEditMenuConfiguration *old = _activeConfig;
    _activeConfig = nil;
    KUI_RELEASE(old);
}

- (void)reloadVisibleMenu {}

- (CGPoint)locationInView:(UIView *)view
{
    (void)view;
    return _activeConfig ? _activeConfig.sourcePoint : KUI_POINT_ZERO;
}

@end

@implementation UIBarButtonItemGroup {
    NSArray *_barButtonItems;
    id _representativeItem;
    BOOL _hidden;
}

@synthesize barButtonItems = _barButtonItems;
@synthesize representativeItem = _representativeItem;
@synthesize hidden = _hidden;

- (instancetype)initWithBarButtonItems:(NSArray *)barButtonItems representativeItem:(id)representativeItem
{
    self = [super init];
    if (self) {
        _barButtonItems = KUI_COPY(barButtonItems ?: [NSArray array]);
        _representativeItem = KUI_RETAIN(representativeItem);
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_barButtonItems);
    KUI_RELEASE(_representativeItem);
    KUI_SUPER_DEALLOC();
}

@end

/* --- Drag / Drop & System Pickers --- */

@implementation UIDragItem {
    id _itemProvider;
    id _localObject;
}

@synthesize itemProvider = _itemProvider;
@synthesize localObject = _localObject;

- (instancetype)initWithItemProvider:(id)itemProvider
{
    self = [super init];
    if (self) _itemProvider = KUI_RETAIN(itemProvider);
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_itemProvider);
    KUI_RELEASE(_localObject);
    KUI_SUPER_DEALLOC();
}

@end

@implementation UIDropProposal {
    UIDropOperation _operation;
    BOOL _precise;
    BOOL _prefersFullSizePreview;
}

@synthesize operation = _operation;
@synthesize precise = _precise;
@synthesize prefersFullSizePreview = _prefersFullSizePreview;

- (instancetype)initWithDropOperation:(UIDropOperation)operation
{
    self = [super init];
    if (self) _operation = operation;
    return self;
}

- (id)copyWithZone:(NSZone *)zone
{
    UIDropProposal *c = [[[self class] allocWithZone:zone] initWithDropOperation:_operation];
    if (c) {
        c->_precise = _precise;
        c->_prefersFullSizePreview = _prefersFullSizePreview;
    }
    return c;
}

@end

@implementation UIDropInteraction {
    __unsafe_unretained id _delegate;
    __unsafe_unretained UIView *_view;
    BOOL _allowsSimultaneousDropSessions;
}

@synthesize delegate = _delegate;
@synthesize view = _view;
@synthesize allowsSimultaneousDropSessions = _allowsSimultaneousDropSessions;

- (instancetype)initWithDelegate:(id)delegate
{
    self = [super init];
    if (self) _delegate = delegate;
    return self;
}

- (void)willMoveToView:(UIView *)view { (void)view; }
- (void)didMoveToView:(UIView *)view { _view = view; }

@end

@implementation UIDocumentPickerViewController {
    __unsafe_unretained id _delegate;
    BOOL _allowsMultipleSelection;
    NSURL *_directoryURL;
    NSArray *_contentTypes;
    NSArray *_exportURLs;
}

@synthesize delegate = _delegate;
@synthesize allowsMultipleSelection = _allowsMultipleSelection;
@synthesize directoryURL = _directoryURL;

- (instancetype)initForOpeningContentTypes:(NSArray *)contentTypes
{
    return [self initForOpeningContentTypes:contentTypes asCopy:NO];
}

- (instancetype)initForOpeningContentTypes:(NSArray *)contentTypes asCopy:(BOOL)asCopy
{
    (void)asCopy;
    self = [super initWithNibName:nil bundle:nil];
    if (self) _contentTypes = KUI_COPY(contentTypes);
    return self;
}

- (instancetype)initForExportingURLs:(NSArray *)urls
{
    return [self initForExportingURLs:urls asCopy:NO];
}

- (instancetype)initForExportingURLs:(NSArray *)urls asCopy:(BOOL)asCopy
{
    (void)asCopy;
    self = [super initWithNibName:nil bundle:nil];
    if (self) _exportURLs = KUI_COPY(urls);
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_directoryURL);
    KUI_RELEASE(_contentTypes);
    KUI_RELEASE(_exportURLs);
    KUI_SUPER_DEALLOC();
}

@end

@implementation UIActivityViewController {
    NSArray *_activityItems;
    NSArray *_applicationActivities;
    NSArray *_excludedActivityTypes;
}

@synthesize excludedActivityTypes = _excludedActivityTypes;

- (instancetype)initWithActivityItems:(NSArray *)activityItems applicationActivities:(NSArray *)applicationActivities
{
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _activityItems = KUI_COPY(activityItems);
        _applicationActivities = KUI_COPY(applicationActivities);
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_activityItems);
    KUI_RELEASE(_applicationActivities);
    KUI_RELEASE(_excludedActivityTypes);
    KUI_SUPER_DEALLOC();
}

@end
