/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room AppKit Catalyst typography and toolbar compatibility layer:
 *   - NSParagraphStyle / NSMutableParagraphStyle + NSParagraphStyleAttributeName
 *   - NSToolbar / NSToolbarItem
 *   - UIFont / UIFontDescriptor + UIFontWeight* constants bridged onto CoreText
 */
#import "KidoAppKitInternal.h"

#include <math.h>
#include <pthread.h>

/* --- Global Catalyst / Typography Constants --- */

NSAttributedStringKey const NSParagraphStyleAttributeName = @"NSParagraphStyle";

const UIFontWeight UIFontWeightUltraLight = -0.80;
const UIFontWeight UIFontWeightThin       = -0.60;
const UIFontWeight UIFontWeightLight      = -0.40;
const UIFontWeight UIFontWeightRegular    =  0.00;
const UIFontWeight UIFontWeightMedium     =  0.23;
const UIFontWeight UIFontWeightSemibold   =  0.30;
const UIFontWeight UIFontWeightBold       =  0.40;
const UIFontWeight UIFontWeightHeavy      =  0.56;
const UIFontWeight UIFontWeightBlack      =  0.62;

UIFontDescriptorAttributeName const UIFontDescriptorFamilyAttribute          = @"NSFontFamilyAttribute";
UIFontDescriptorAttributeName const UIFontDescriptorNameAttribute            = @"NSFontNameAttribute";
UIFontDescriptorAttributeName const UIFontDescriptorFaceAttribute            = @"NSFontFaceAttribute";
UIFontDescriptorAttributeName const UIFontDescriptorSizeAttribute            = @"NSFontSizeAttribute";
UIFontDescriptorAttributeName const UIFontDescriptorTraitsAttribute          = @"NSCTFontTraitsAttribute";
UIFontDescriptorAttributeName const UIFontDescriptorFeatureSettingsAttribute = @"NSCTFontFeatureSettingsAttribute";

UIFontDescriptorTraitKey const UIFontSymbolicTrait = @"NSCTFontSymbolicTrait";
UIFontDescriptorTraitKey const UIFontWeightTrait   = @"NSCTFontWeightTrait";
UIFontDescriptorTraitKey const UIFontWidthTrait    = @"NSCTFontProportionTrait";
UIFontDescriptorTraitKey const UIFontSlantTrait    = @"NSCTFontSlantTrait";

UIFontDescriptorSystemDesign const UIFontDescriptorSystemDesignDefault    = @"NSCTFontUIFontDesignDefault";
UIFontDescriptorSystemDesign const UIFontDescriptorSystemDesignRounded    = @"NSCTFontUIFontDesignRounded";
UIFontDescriptorSystemDesign const UIFontDescriptorSystemDesignSerif      = @"NSCTFontUIFontDesignSerif";
UIFontDescriptorSystemDesign const UIFontDescriptorSystemDesignMonospaced = @"NSCTFontUIFontDesignMonospaced";

/* --- NSParagraphStyle & NSMutableParagraphStyle --- */

@interface NSParagraphStyle () {
@protected
    NSTextAlignment _alignment;
    NSLineBreakMode _lineBreakMode;
    CGFloat _lineSpacing;
    CGFloat _paragraphSpacing;
    CGFloat _paragraphSpacingBefore;
    CGFloat _firstLineHeadIndent;
    CGFloat _headIndent;
    CGFloat _tailIndent;
    CGFloat _minimumLineHeight;
    CGFloat _maximumLineHeight;
    CGFloat _lineHeightMultiple;
    CGFloat _defaultTabInterval;
    float _hyphenationFactor;
    NSWritingDirection _baseWritingDirection;
    NSArray *_tabStops;
}
@end

@implementation NSParagraphStyle

@synthesize alignment = _alignment;
@synthesize lineBreakMode = _lineBreakMode;
@synthesize lineSpacing = _lineSpacing;
@synthesize paragraphSpacing = _paragraphSpacing;
@synthesize paragraphSpacingBefore = _paragraphSpacingBefore;
@synthesize firstLineHeadIndent = _firstLineHeadIndent;
@synthesize headIndent = _headIndent;
@synthesize tailIndent = _tailIndent;
@synthesize minimumLineHeight = _minimumLineHeight;
@synthesize maximumLineHeight = _maximumLineHeight;
@synthesize lineHeightMultiple = _lineHeightMultiple;
@synthesize defaultTabInterval = _defaultTabInterval;
@synthesize hyphenationFactor = _hyphenationFactor;
@synthesize baseWritingDirection = _baseWritingDirection;
@synthesize tabStops = _tabStops;

+ (NSParagraphStyle *)defaultParagraphStyle
{
    static NSParagraphStyle *sDefault = nil;
    static pthread_mutex_t sLock = PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&sLock);
    if (!sDefault)
        sDefault = [[NSParagraphStyle alloc] init];
    pthread_mutex_unlock(&sLock);
    return sDefault;
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _alignment = NSTextAlignmentNatural;
        _lineBreakMode = NSLineBreakByWordWrapping;
        _baseWritingDirection = NSWritingDirectionNatural;
        _tabStops = [[NSArray alloc] init];
    }
    return self;
}

- (instancetype)initWithParagraphStyle:(NSParagraphStyle *)other
{
    self = [super init];
    if (self) {
        if (other) {
            _alignment = other->_alignment;
            _lineBreakMode = other->_lineBreakMode;
            _lineSpacing = other->_lineSpacing;
            _paragraphSpacing = other->_paragraphSpacing;
            _paragraphSpacingBefore = other->_paragraphSpacingBefore;
            _firstLineHeadIndent = other->_firstLineHeadIndent;
            _headIndent = other->_headIndent;
            _tailIndent = other->_tailIndent;
            _minimumLineHeight = other->_minimumLineHeight;
            _maximumLineHeight = other->_maximumLineHeight;
            _lineHeightMultiple = other->_lineHeightMultiple;
            _defaultTabInterval = other->_defaultTabInterval;
            _hyphenationFactor = other->_hyphenationFactor;
            _baseWritingDirection = other->_baseWritingDirection;
            _tabStops = other->_tabStops ? [other->_tabStops copy] : [[NSArray alloc] init];
        } else {
            _alignment = NSTextAlignmentNatural;
            _lineBreakMode = NSLineBreakByWordWrapping;
            _baseWritingDirection = NSWritingDirectionNatural;
            _tabStops = [[NSArray alloc] init];
        }
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [self init];
    if (self && coder) {
        if ([coder containsValueForKey:@"NSAlignment"])
            _alignment = (NSTextAlignment)[coder decodeIntegerForKey:@"NSAlignment"];
        if ([coder containsValueForKey:@"NSLineBreakMode"])
            _lineBreakMode = (NSLineBreakMode)[coder decodeIntegerForKey:@"NSLineBreakMode"];
        if ([coder containsValueForKey:@"NSLineSpacing"]) {
            CGFloat v = (CGFloat)[coder decodeDoubleForKey:@"NSLineSpacing"];
            if (isfinite(v)) _lineSpacing = v;
        }
        if ([coder containsValueForKey:@"NSMinLineHeight"]) {
            CGFloat v = (CGFloat)[coder decodeDoubleForKey:@"NSMinLineHeight"];
            if (isfinite(v) && v >= 0.0) _minimumLineHeight = v;
        }
        if ([coder containsValueForKey:@"NSMaxLineHeight"]) {
            CGFloat v = (CGFloat)[coder decodeDoubleForKey:@"NSMaxLineHeight"];
            if (isfinite(v) && v >= 0.0) _maximumLineHeight = v;
        }
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    if (!coder) return;
    [coder encodeInteger:(NSInteger)_alignment forKey:@"NSAlignment"];
    [coder encodeInteger:(NSInteger)_lineBreakMode forKey:@"NSLineBreakMode"];
    [coder encodeDouble:(double)_lineSpacing forKey:@"NSLineSpacing"];
    [coder encodeDouble:(double)_minimumLineHeight forKey:@"NSMinLineHeight"];
    [coder encodeDouble:(double)_maximumLineHeight forKey:@"NSMaxLineHeight"];
}

- (void)dealloc
{
    KAK_RELEASE(_tabStops);
    KAK_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    if ([self class] == [NSParagraphStyle class])
        return KAK_RETAIN(self);
    return [[NSParagraphStyle allocWithZone:zone] initWithParagraphStyle:self];
}

- (id)mutableCopyWithZone:(NSZone *)zone
{
    return [[NSMutableParagraphStyle allocWithZone:zone] initWithParagraphStyle:self];
}

- (BOOL)isEqual:(id)other
{
    if (self == other) return YES;
    if (![other isKindOfClass:[NSParagraphStyle class]]) return NO;
    NSParagraphStyle *o = (NSParagraphStyle *)other;
    return _alignment == o->_alignment &&
           _lineBreakMode == o->_lineBreakMode &&
           fabs(_lineSpacing - o->_lineSpacing) < 1e-6 &&
           fabs(_paragraphSpacing - o->_paragraphSpacing) < 1e-6 &&
           fabs(_paragraphSpacingBefore - o->_paragraphSpacingBefore) < 1e-6 &&
           fabs(_firstLineHeadIndent - o->_firstLineHeadIndent) < 1e-6 &&
           fabs(_headIndent - o->_headIndent) < 1e-6 &&
           fabs(_tailIndent - o->_tailIndent) < 1e-6 &&
           fabs(_minimumLineHeight - o->_minimumLineHeight) < 1e-6 &&
           fabs(_maximumLineHeight - o->_maximumLineHeight) < 1e-6 &&
           fabs(_lineHeightMultiple - o->_lineHeightMultiple) < 1e-6 &&
           fabs(_defaultTabInterval - o->_defaultTabInterval) < 1e-6 &&
           fabsf(_hyphenationFactor - o->_hyphenationFactor) < 1e-6f &&
           _baseWritingDirection == o->_baseWritingDirection &&
           (_tabStops == o->_tabStops || [_tabStops isEqualToArray:o->_tabStops]);
}

- (NSUInteger)hash
{
    double ls = isfinite(_lineSpacing) ? fmin(fmax((double)_lineSpacing, -1e6), 1e6) : 0.0;
    return (NSUInteger)_alignment ^ ((NSUInteger)_lineBreakMode << 4) ^
           ((NSUInteger)(long long)llround(ls * 100.0) << 8);
}

@end

@implementation NSMutableParagraphStyle

@dynamic alignment;
@dynamic lineBreakMode;
@dynamic lineSpacing;
@dynamic paragraphSpacing;
@dynamic paragraphSpacingBefore;
@dynamic firstLineHeadIndent;
@dynamic headIndent;
@dynamic tailIndent;
@dynamic minimumLineHeight;
@dynamic maximumLineHeight;
@dynamic lineHeightMultiple;
@dynamic defaultTabInterval;
@dynamic hyphenationFactor;
@dynamic baseWritingDirection;
@dynamic tabStops;

- (void)setAlignment:(NSTextAlignment)alignment { _alignment = alignment; }
- (void)setLineBreakMode:(NSLineBreakMode)mode { _lineBreakMode = mode; }
- (void)setLineSpacing:(CGFloat)spacing { _lineSpacing = spacing; }
- (void)setParagraphSpacing:(CGFloat)spacing { _paragraphSpacing = spacing; }
- (void)setParagraphSpacingBefore:(CGFloat)spacing { _paragraphSpacingBefore = spacing; }
- (void)setFirstLineHeadIndent:(CGFloat)indent { _firstLineHeadIndent = indent; }
- (void)setHeadIndent:(CGFloat)indent { _headIndent = indent; }
- (void)setTailIndent:(CGFloat)indent { _tailIndent = indent; }
- (void)setMinimumLineHeight:(CGFloat)h { _minimumLineHeight = h; }
- (void)setMaximumLineHeight:(CGFloat)h { _maximumLineHeight = h; }
- (void)setLineHeightMultiple:(CGFloat)m { _lineHeightMultiple = m; }
- (void)setDefaultTabInterval:(CGFloat)v { _defaultTabInterval = v; }
- (void)setHyphenationFactor:(float)f { _hyphenationFactor = f; }
- (void)setBaseWritingDirection:(NSWritingDirection)dir { _baseWritingDirection = dir; }

- (void)setTabStops:(NSArray *)tabStops
{
    if (_tabStops == tabStops) return;
    NSArray *cp = tabStops ? [tabStops copy] : [[NSArray alloc] init];
    KAK_RELEASE(_tabStops);
    _tabStops = cp;
}

- (void)setParagraphStyle:(NSParagraphStyle *)obj
{
    if (!obj || obj == self) return;
    _alignment = obj.alignment;
    _lineBreakMode = obj.lineBreakMode;
    _lineSpacing = obj.lineSpacing;
    _paragraphSpacing = obj.paragraphSpacing;
    _paragraphSpacingBefore = obj.paragraphSpacingBefore;
    _firstLineHeadIndent = obj.firstLineHeadIndent;
    _headIndent = obj.headIndent;
    _tailIndent = obj.tailIndent;
    _minimumLineHeight = obj.minimumLineHeight;
    _maximumLineHeight = obj.maximumLineHeight;
    _lineHeightMultiple = obj.lineHeightMultiple;
    _defaultTabInterval = obj.defaultTabInterval;
    _hyphenationFactor = obj.hyphenationFactor;
    _baseWritingDirection = obj.baseWritingDirection;
    [self setTabStops:obj.tabStops];
}

@end

/* --- NSToolbar & NSToolbarItem --- */

@interface NSToolbarItem () {
@public
    __unsafe_unretained NSToolbar *_toolbar;
}
- (void)kidoSetToolbar:(NSToolbar *)toolbar;
@end

@implementation NSToolbarItem

@synthesize toolbar = _toolbar;

- (instancetype)init
{
    return [self initWithItemIdentifier:@""];
}

- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier
{
    self = [super init];
    if (self) {
        _itemIdentifier = itemIdentifier ? [itemIdentifier copy] : [@"" copy];
        _label = [@"" copy];
        _paletteLabel = [@"" copy];
        _title = [@"" copy];
        _enabled = YES;
        _autovalidates = YES;
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_itemIdentifier);
    KAK_RELEASE(_label);
    KAK_RELEASE(_paletteLabel);
    KAK_RELEASE(_title);
    KAK_RELEASE(_toolTip);
    KAK_RELEASE(_image);
    KAK_RELEASE(_view);
    KAK_RELEASE(_menuFormRepresentation);
    KAK_SUPER_DEALLOC();
}

- (void)kidoSetToolbar:(NSToolbar *)toolbar
{
    _toolbar = toolbar;
}

- (id)copyWithZone:(NSZone *)zone
{
    NSToolbarItem *cp = [[NSToolbarItem allocWithZone:zone] initWithItemIdentifier:_itemIdentifier];
    cp.label = _label;
    cp.paletteLabel = _paletteLabel;
    cp.title = _title;
    cp.toolTip = _toolTip;
    cp.image = _image;
    cp.view = _view;
    cp.minSize = _minSize;
    cp.maxSize = _maxSize;
    cp.visibilityPriority = _visibilityPriority;
    cp.tag = _tag;
    cp.target = _target;
    cp.action = _action;
    cp.enabled = _enabled;
    cp.autovalidates = _autovalidates;
    cp.navigational = _navigational;
    cp.bordered = _bordered;
    cp.menuFormRepresentation = _menuFormRepresentation;
    return cp;
}

- (void)validate
{
    if (!_autovalidates) return;
    if (_target && _action && ![_target respondsToSelector:_action])
        _enabled = NO;
}

@end

@implementation NSToolbar {
    NSMutableArray *_items;
    BOOL _populating;
}

- (instancetype)init
{
    return [self initWithIdentifier:@"KidoToolbar"];
}

- (instancetype)initWithIdentifier:(NSToolbarIdentifier)identifier
{
    self = [super init];
    if (self) {
        _identifier = identifier ? [identifier copy] : [@"KidoToolbar" copy];
        _displayMode = NSToolbarDisplayModeDefault;
        _sizeMode = NSToolbarSizeModeDefault;
        _showsBaselineSeparator = YES;
        _visible = YES;
        _items = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
    for (NSToolbarItem *it in _items)
        [it kidoSetToolbar:nil];
    KAK_RELEASE(_identifier);
    KAK_RELEASE(_centeredItemIdentifier);
    KAK_RELEASE(_selectedItemIdentifier);
    KAK_RELEASE(_items);
    KAK_SUPER_DEALLOC();
}

- (void)setDelegate:(id<NSToolbarDelegate>)delegate
{
    _delegate = delegate;
    if (_delegate && _items.count == 0u)
        [self kidoPopulateFromDelegateIfNeeded];
}

- (void)kidoPopulateFromDelegateIfNeeded
{
    if (_populating || !_delegate || _items.count > 0u)
        return;
    _populating = YES;
    if ([_delegate respondsToSelector:@selector(toolbarDefaultItemIdentifiers:)]) {
        NSArray *ids = [_delegate toolbarDefaultItemIdentifiers:self];
        if ([ids isKindOfClass:[NSArray class]]) {
            for (id rawID in ids) {
                if ([rawID isKindOfClass:[NSString class]])
                    [self insertItemWithItemIdentifier:(NSToolbarItemIdentifier)rawID atIndex:(NSInteger)_items.count];
            }
        }
    }
    _populating = NO;
}

- (NSArray *)items
{
    if (_items.count == 0u && _delegate)
        [self kidoPopulateFromDelegateIfNeeded];
    return KAK_AUTORELEASE([_items copy]);
}

- (NSArray *)visibleItems
{
    return _visible ? [self items] : [NSArray array];
}

- (void)insertItemWithItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier atIndex:(NSInteger)index
{
    if (!itemIdentifier) return;
    NSToolbarItem *item = nil;
    if (_delegate && [_delegate respondsToSelector:@selector(toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar:)]) {
        item = [_delegate toolbar:self itemForItemIdentifier:itemIdentifier willBeInsertedIntoToolbar:YES];
    }
    if (!item) {
        item = KAK_AUTORELEASE([[NSToolbarItem alloc] initWithItemIdentifier:itemIdentifier]);
    }
    [item kidoSetToolbar:self];
    NSUInteger pos = (index < 0) ? 0u : (NSUInteger)index;
    if (pos > _items.count) pos = _items.count;
    [_items insertObject:item atIndex:pos];
}

- (void)removeItemAtIndex:(NSInteger)index
{
    if (index < 0 || (NSUInteger)index >= _items.count) return;
    NSToolbarItem *it = _items[(NSUInteger)index];
    [it kidoSetToolbar:nil];
    [_items removeObjectAtIndex:(NSUInteger)index];
}

- (void)validateVisibleItems
{
    NSArray *snap = [self items];
    for (NSToolbarItem *it in snap)
        [it validate];
}

- (NSDictionary *)configurationDictionary
{
    NSMutableArray *ids = [NSMutableArray arrayWithCapacity:_items.count];
    for (NSToolbarItem *it in _items) {
        if (it.itemIdentifier) [ids addObject:it.itemIdentifier];
    }
    return @{
        @"TB Display Mode": @((NSUInteger)_displayMode),
        @"TB Size Mode": @((NSUInteger)_sizeMode),
        @"TB Is Shown": @(_visible ? 1 : 0),
        @"TB Item Identifiers": ids,
    };
}

- (void)setConfigurationFromDictionary:(NSDictionary *)configDict
{
    if (![configDict isKindOfClass:[NSDictionary class]]) return;
    NSNumber *dm = configDict[@"TB Display Mode"];
    if ([dm isKindOfClass:[NSNumber class]])
        _displayMode = (NSToolbarDisplayMode)[dm unsignedIntegerValue];
    NSNumber *sm = configDict[@"TB Size Mode"];
    if ([sm isKindOfClass:[NSNumber class]])
        _sizeMode = (NSToolbarSizeMode)[sm unsignedIntegerValue];
    NSNumber *vis = configDict[@"TB Is Shown"];
    if ([vis isKindOfClass:[NSNumber class]])
        _visible = [vis boolValue];
}

@end

/* --- UIFontDescriptor (Toll-Free Bridge to CTFontDescriptorRef) --- */

static CTFontDescriptorRef kak_unwrap_ct_desc(CTFontDescriptorRef desc)
{
    CTFontDescriptorRef cur = desc;
    for (int hop = 0; hop < 4 && cur != NULL; hop++) {
        id obj = (__bridge id)cur;
        if (![obj respondsToSelector:@selector(kidoCTFontDescriptorRef)])
            break;
        CTFontDescriptorRef inner = [obj kidoCTFontDescriptorRef];
        if (!inner || inner == cur)
            break;
        cur = inner;
    }
    return cur;
}

static CTFontRef kak_unwrap_ct_font(CTFontRef font)
{
    CTFontRef cur = font;
    for (int hop = 0; hop < 4 && cur != NULL; hop++) {
        id obj = (__bridge id)cur;
        if (![obj respondsToSelector:@selector(kidoCTFontRef)])
            break;
        CTFontRef inner = [obj kidoCTFontRef];
        if (!inner || inner == cur)
            break;
        cur = inner;
    }
    return cur;
}

static inline CGFloat kak_clamp_font_size(CGFloat sz, CGFloat fallback)
{
    if (!isfinite(sz) || sz <= 0.0) return fallback;
    if (sz > 65536.0) return 65536.0;
    return sz;
}

@implementation UIFontDescriptor {
    CTFontDescriptorRef _ctDesc;
    NSDictionary *_attrs;
    CGAffineTransform _matrix;
}

+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithCTFontDescriptor:(CTFontDescriptorRef)ctDesc
{
    self = [super init];
    if (self) {
        _matrix = CGAffineTransformIdentity;
        CTFontDescriptorRef unwrapped = kak_unwrap_ct_desc(ctDesc);
        if (unwrapped) {
            _ctDesc = (CTFontDescriptorRef)CFRetain(unwrapped);
            id innerObj = (__bridge id)_ctDesc;
            if ([innerObj respondsToSelector:@selector(fontAttributes)]) {
                NSDictionary *fa = [innerObj fontAttributes];
                _attrs = [fa isKindOfClass:[NSDictionary class]] ? [fa copy] : [[NSDictionary alloc] init];
            } else {
                NSMutableDictionary *d = [NSMutableDictionary dictionary];
                CFStringRef keys[7] = {
                    kCTFontFamilyNameAttribute,
                    kCTFontNameAttribute,
                    kCTFontStyleNameAttribute,
                    kCTFontSizeAttribute,
                    kCTFontTraitsAttribute,
                    kCTFontVariationAttribute,
                    kCTFontFeatureSettingsAttribute,
                };
                for (int i = 0; i < 7; i++) {
                    CFTypeRef v = CTFontDescriptorCopyAttribute(_ctDesc, keys[i]);
                    if (v) {
                        d[(__bridge NSString *)keys[i]] = (__bridge id)v;
                        CFRelease(v);
                    }
                }
                _attrs = [d copy];
            }
        } else {
            _attrs = [[NSDictionary alloc] init];
            _ctDesc = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)_attrs);
        }
    }
    return self;
}

- (instancetype)initWithFontAttributes:(NSDictionary *)attributes
{
    self = [super init];
    if (self) {
        _matrix = CGAffineTransformIdentity;
        _attrs = [attributes isKindOfClass:[NSDictionary class]] ? [attributes copy] : [[NSDictionary alloc] init];
        _ctDesc = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)_attrs);
    }
    return self;
}

- (instancetype)init
{
    return [self initWithFontAttributes:nil];
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    NSDictionary *attrs = coder ? [coder decodeObjectForKey:@"UIFontDescriptorAttributes"] : nil;
    return [self initWithFontAttributes:[attrs isKindOfClass:[NSDictionary class]] ? attrs : nil];
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    if (coder && _attrs)
        [coder encodeObject:_attrs forKey:@"UIFontDescriptorAttributes"];
}

- (void)dealloc
{
    if (_ctDesc) CFRelease(_ctDesc);
    KAK_RELEASE(_attrs);
    KAK_SUPER_DEALLOC();
}

- (CFTypeID)_cfTypeID { return CTFontDescriptorGetTypeID(); }
- (CTFontDescriptorRef)kidoCTFontDescriptorRef { return _ctDesc; }

- (id)copyWithZone:(NSZone *)zone
{
    CTFontDescriptorRef cpCt = _ctDesc ? CTFontDescriptorCreateCopyWithAttributes(_ctDesc, NULL) : NULL;
    UIFontDescriptor *cp = [[UIFontDescriptor allocWithZone:zone] initWithCTFontDescriptor:cpCt];
    if (cpCt) CFRelease(cpCt);
    cp->_matrix = _matrix;
    return cp;
}

+ (UIFontDescriptor *)fontDescriptorWithFontAttributes:(NSDictionary *)attributes
{
    return KAK_AUTORELEASE([[UIFontDescriptor alloc] initWithFontAttributes:attributes]);
}

+ (UIFontDescriptor *)fontDescriptorWithName:(NSString *)fontName size:(CGFloat)size
{
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    if (fontName) d[UIFontDescriptorNameAttribute] = fontName;
    if (size > 0.0) d[UIFontDescriptorSizeAttribute] = @(size);
    return [self fontDescriptorWithFontAttributes:d];
}

+ (UIFontDescriptor *)fontDescriptorWithName:(NSString *)fontName matrix:(CGAffineTransform)matrix
{
    UIFontDescriptor *desc = [self fontDescriptorWithName:fontName size:0.0];
    desc->_matrix = matrix;
    return desc;
}

+ (UIFontDescriptor *)preferredFontDescriptorWithTextStyle:(UIFontTextStyle)style
{
    CGFloat sz = 14.0;
    if ([style isKindOfClass:[NSString class]]) {
        if ([style rangeOfString:@"LargeTitle"].location != NSNotFound) sz = 26.0;
        else if ([style rangeOfString:@"Title1"].location != NSNotFound) sz = 22.0;
        else if ([style rangeOfString:@"Title2"].location != NSNotFound) sz = 17.0;
        else if ([style rangeOfString:@"Title3"].location != NSNotFound) sz = 15.0;
        else if ([style rangeOfString:@"Headline"].location != NSNotFound) sz = 14.0;
        else if ([style rangeOfString:@"Subheadline"].location != NSNotFound) sz = 12.0;
        else if ([style rangeOfString:@"Footnote"].location != NSNotFound) sz = 11.0;
        else if ([style rangeOfString:@"Caption"].location != NSNotFound) sz = 10.0;
    }
    return [self fontDescriptorWithName:@"Inter" size:sz];
}

+ (UIFontDescriptor *)preferredFontDescriptorWithTextStyle:(UIFontTextStyle)style
                             compatibleWithTraitCollection:(id)traitCollection
{
    (void)traitCollection;
    return [self preferredFontDescriptorWithTextStyle:style];
}

- (NSDictionary *)fontAttributes
{
    return KAK_AUTORELEASE([_attrs copy]);
}

- (NSString *)postscriptName
{
    id n = _attrs[UIFontDescriptorNameAttribute];
    if (![n isKindOfClass:[NSString class]])
        n = _attrs[UIFontDescriptorFamilyAttribute];
    return [n isKindOfClass:[NSString class]] ? (NSString *)n : @"Inter";
}

- (CGFloat)pointSize
{
    id n = _attrs[UIFontDescriptorSizeAttribute];
    if ([n isKindOfClass:[NSNumber class]]) {
        CGFloat sz = (CGFloat)[(NSNumber *)n doubleValue];
        if (isfinite(sz) && sz > 0.0)
            return sz > 65536.0 ? 65536.0 : sz;
    }
    return 0.0;
}

- (CGAffineTransform)matrix { return _matrix; }

- (UIFontDescriptorSymbolicTraits)symbolicTraits
{
    NSDictionary *tr = _attrs[UIFontDescriptorTraitsAttribute];
    if ([tr isKindOfClass:[NSDictionary class]]) {
        NSNumber *sym = tr[UIFontSymbolicTrait];
        if ([sym isKindOfClass:[NSNumber class]])
            return (UIFontDescriptorSymbolicTraits)[sym unsignedIntValue];
    }
    return 0u;
}

- (id)objectForKey:(UIFontDescriptorAttributeName)anAttribute
{
    return anAttribute ? _attrs[anAttribute] : nil;
}

- (UIFontDescriptor *)fontDescriptorByAddingAttributes:(NSDictionary *)attributes
{
    CTFontDescriptorRef cpCt = CTFontDescriptorCreateCopyWithAttributes(_ctDesc,
                                                                        (__bridge CFDictionaryRef)attributes);
    UIFontDescriptor *out = [[UIFontDescriptor alloc] initWithCTFontDescriptor:cpCt];
    if (cpCt) CFRelease(cpCt);
    out->_matrix = _matrix;
    return KAK_AUTORELEASE(out);
}

- (UIFontDescriptor *)fontDescriptorWithSymbolicTraits:(UIFontDescriptorSymbolicTraits)symbolicTraits
{
    NSDictionary *oldTraits = _attrs[UIFontDescriptorTraitsAttribute];
    NSMutableDictionary *traits = [oldTraits isKindOfClass:[NSDictionary class]]
        ? [oldTraits mutableCopy]
        : [[NSMutableDictionary alloc] init];
    traits[UIFontSymbolicTrait] = @((uint32_t)symbolicTraits);
    NSMutableDictionary *add = [NSMutableDictionary dictionaryWithObject:traits
                                                                  forKey:UIFontDescriptorTraitsAttribute];
    if (symbolicTraits & UIFontDescriptorTraitMonoSpace)
        add[UIFontDescriptorFamilyAttribute] = @"JetBrains Mono";
    KAK_RELEASE(traits);
    return [self fontDescriptorByAddingAttributes:add];
}

- (UIFontDescriptor *)fontDescriptorWithSize:(CGFloat)newPointSize
{
    CGFloat sz = kak_clamp_font_size(newPointSize, 0.0);
    if (sz <= 0.0) return [self fontDescriptorByAddingAttributes:nil];
    return [self fontDescriptorByAddingAttributes:@{ UIFontDescriptorSizeAttribute: @(sz) }];
}

- (UIFontDescriptor *)fontDescriptorWithMatrix:(CGAffineTransform)matrix
{
    UIFontDescriptor *out = [self fontDescriptorByAddingAttributes:nil];
    out->_matrix = matrix;
    return out;
}

- (UIFontDescriptor *)fontDescriptorWithFace:(NSString *)newFace
{
    if (![newFace isKindOfClass:[NSString class]]) return self;
    return [self fontDescriptorByAddingAttributes:@{ UIFontDescriptorFaceAttribute: newFace }];
}

- (UIFontDescriptor *)fontDescriptorWithFamily:(NSString *)newFamily
{
    if (![newFamily isKindOfClass:[NSString class]]) return self;
    return [self fontDescriptorByAddingAttributes:@{ UIFontDescriptorFamilyAttribute: newFamily }];
}

- (UIFontDescriptor *)fontDescriptorWithDesign:(UIFontDescriptorSystemDesign)design
{
    if ([design isKindOfClass:[NSString class]] &&
        [design isEqualToString:UIFontDescriptorSystemDesignMonospaced]) {
        return [self fontDescriptorWithSymbolicTraits:([self symbolicTraits] | UIFontDescriptorTraitMonoSpace)];
    }
    return self;
}

- (NSArray *)matchingFontDescriptorsWithMandatoryKeys:(NSSet *)mandatoryKeys
{
    (void)mandatoryKeys;
    if (!_ctDesc) return [NSArray array];
    CTFontDescriptorRef arr[1] = { _ctDesc };
    CFArrayRef queries = CFArrayCreate(kCFAllocatorDefault, (const void **)arr, 1, &kCFTypeArrayCallBacks);
    CTFontCollectionRef coll = queries ? CTFontCollectionCreateWithFontDescriptors(queries, NULL) : NULL;
    CFArrayRef matches = coll ? CTFontCollectionCreateMatchingFontDescriptors(coll) : NULL;
    if (coll) CFRelease(coll);
    if (queries) CFRelease(queries);
    if (!matches) return [NSArray array];
    CFIndex n = CFArrayGetCount(matches);
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:(NSUInteger)n];
    for (CFIndex i = 0; i < n; i++) {
        CTFontDescriptorRef d = (CTFontDescriptorRef)CFArrayGetValueAtIndex(matches, i);
        UIFontDescriptor *ud = [[UIFontDescriptor alloc] initWithCTFontDescriptor:d];
        if (ud) {
            [out addObject:ud];
            KAK_RELEASE(ud);
        }
    }
    CFRelease(matches);
    return out;
}

@end

/* --- UIFont (Clean-Room Bridge to NSFont / CTFontRef) --- */

@implementation UIFont {
    CTFontRef _ctFont;
    NSString *_fontName;
    NSString *_familyName;
}

+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithCTFont:(CTFontRef)ctFont
{
    self = [super init];
    if (self) {
        CTFontRef unwrapped = kak_unwrap_ct_font(ctFont);
        if (unwrapped) {
            _ctFont = (CTFontRef)CFRetain(unwrapped);
            CFStringRef ps = CTFontCopyPostScriptName(_ctFont);
            CFStringRef fam = CTFontCopyFamilyName(_ctFont);
            _fontName = ps ? [(__bridge NSString *)ps copy] : [@"Inter" copy];
            _familyName = fam ? [(__bridge NSString *)fam copy] : [@"Inter" copy];
            if (ps) CFRelease(ps);
            if (fam) CFRelease(fam);
        } else {
            _ctFont = CTFontCreateWithName(CFSTR("Inter"), 14.0, NULL);
            _fontName = [@"Inter" copy];
            _familyName = [@"Inter" copy];
        }
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    id nameObj = coder ? [coder decodeObjectForKey:@"UIFontName"] : nil;
    NSString *name = [nameObj isKindOfClass:[NSString class]] ? (NSString *)nameObj : nil;
    CGFloat sz = coder ? (CGFloat)[coder decodeDoubleForKey:@"UIFontPointSize"] : 14.0;
    if (!isfinite(sz) || sz <= 0.0 || sz > 4096.0)
        sz = 14.0;
    CTFontRef ct = CTFontCreateWithName(name ? (__bridge CFStringRef)name : CFSTR("Inter"),
                                        sz, NULL);
    self = [self initWithCTFont:ct];
    if (ct) CFRelease(ct);
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    if (!coder) return;
    [coder encodeObject:_fontName forKey:@"UIFontName"];
    [coder encodeDouble:(double)[self pointSize] forKey:@"UIFontPointSize"];
}

- (void)dealloc
{
    if (_ctFont) CFRelease(_ctFont);
    KAK_RELEASE(_fontName);
    KAK_RELEASE(_familyName);
    KAK_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    return [[UIFont allocWithZone:zone] initWithCTFont:_ctFont];
}

- (CFTypeID)_cfTypeID { return CTFontGetTypeID(); }
- (CTFontRef)kidoCTFontRef { return _ctFont; }

- (NSString *)fontName { return _fontName; }
- (NSString *)familyName { return _familyName; }
- (CGFloat)pointSize { return CTFontGetSize(_ctFont); }
- (CGFloat)ascender { return CTFontGetAscent(_ctFont); }
- (CGFloat)descender { return -CTFontGetDescent(_ctFont); }
- (CGFloat)leading { return CTFontGetLeading(_ctFont); }
- (CGFloat)capHeight { return CTFontGetCapHeight(_ctFont); }
- (CGFloat)xHeight { return CTFontGetXHeight(_ctFont); }

- (CGFloat)lineHeight
{
    return [self ascender] - [self descender] + [self leading];
}

- (UIFontDescriptor *)fontDescriptor
{
    CTFontDescriptorRef d = CTFontCopyFontDescriptor(_ctFont);
    UIFontDescriptor *ud = [[UIFontDescriptor alloc] initWithCTFontDescriptor:d];
    if (d) CFRelease(d);
    return KAK_AUTORELEASE(ud);
}

- (UIFont *)fontWithSize:(CGFloat)fontSize
{
    CGFloat sz = kak_clamp_font_size(fontSize, [self pointSize]);
    CTFontRef cp = CTFontCreateCopyWithAttributes(_ctFont, sz, NULL, NULL);
    UIFont *f = [[UIFont alloc] initWithCTFont:cp];
    if (cp) CFRelease(cp);
    return KAK_AUTORELEASE(f);
}

+ (UIFont *)systemFontOfSize:(CGFloat)fontSize
{
    return [self systemFontOfSize:fontSize weight:UIFontWeightRegular];
}

+ (UIFont *)systemFontOfSize:(CGFloat)fontSize weight:(UIFontWeight)weight
{
    CGFloat sz = kak_clamp_font_size(fontSize, 14.0);
    CGFloat w = isfinite(weight) ? weight : UIFontWeightRegular;
    CFStringRef name = CFSTR("Inter");
    if (w >= UIFontWeightBold) name = CFSTR("Inter-Bold");
    else if (w >= UIFontWeightSemibold) name = CFSTR("Inter-Semibold");
    else if (w >= UIFontWeightMedium) name = CFSTR("Inter-Medium");
    else if (w <= UIFontWeightLight) name = CFSTR("Inter-Light");
    CTFontRef ct = CTFontCreateWithName(name, sz, NULL);
    UIFont *f = [[UIFont alloc] initWithCTFont:ct];
    if (ct) CFRelease(ct);
    return KAK_AUTORELEASE(f);
}

+ (UIFont *)boldSystemFontOfSize:(CGFloat)fontSize
{
    return [self systemFontOfSize:fontSize weight:UIFontWeightBold];
}

+ (UIFont *)italicSystemFontOfSize:(CGFloat)fontSize
{
    CGFloat sz = kak_clamp_font_size(fontSize, 14.0);
    CGAffineTransform oblique = CGAffineTransformMake(1.0, 0.0, 0.21, 1.0, 0.0, 0.0);
    CTFontRef ct = CTFontCreateWithName(CFSTR("Inter"), sz, &oblique);
    UIFont *f = [[UIFont alloc] initWithCTFont:ct];
    if (ct) CFRelease(ct);
    return KAK_AUTORELEASE(f);
}

+ (UIFont *)monospacedSystemFontOfSize:(CGFloat)fontSize weight:(UIFontWeight)weight
{
    CGFloat sz = kak_clamp_font_size(fontSize, 14.0);
    CGFloat w = isfinite(weight) ? weight : UIFontWeightRegular;
    CFStringRef name = (w >= UIFontWeightBold) ? CFSTR("JetBrainsMono-Bold")
                     : (w >= UIFontWeightSemibold) ? CFSTR("JetBrainsMono-Semibold")
                     : (w >= UIFontWeightMedium) ? CFSTR("JetBrainsMono-Medium")
                     : CFSTR("JetBrainsMono");
    CTFontRef ct = CTFontCreateWithName(name, sz, NULL);
    UIFont *f = [[UIFont alloc] initWithCTFont:ct];
    if (ct) CFRelease(ct);
    return KAK_AUTORELEASE(f);
}

+ (UIFont *)monospacedDigitSystemFontOfSize:(CGFloat)fontSize weight:(UIFontWeight)weight
{
    return [self systemFontOfSize:fontSize weight:weight];
}

+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style
{
    UIFontDescriptor *d = [UIFontDescriptor preferredFontDescriptorWithTextStyle:style];
    return [self fontWithDescriptor:d size:0.0];
}

+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style
        compatibleWithTraitCollection:(id)traitCollection
{
    (void)traitCollection;
    return [self preferredFontForTextStyle:style];
}

+ (UIFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize
{
    CGFloat sz = kak_clamp_font_size(fontSize, 14.0);
    CFStringRef cfName = [fontName isKindOfClass:[NSString class]]
        ? (__bridge CFStringRef)fontName : CFSTR("Inter");
    CTFontRef ct = CTFontCreateWithName(cfName, sz, NULL);
    UIFont *f = [[UIFont alloc] initWithCTFont:ct];
    if (ct) CFRelease(ct);
    return KAK_AUTORELEASE(f);
}

+ (UIFont *)fontWithDescriptor:(UIFontDescriptor *)descriptor size:(CGFloat)pointSize
{
    CTFontDescriptorRef ctDesc = descriptor ? [descriptor kidoCTFontDescriptorRef] : NULL;
    CGAffineTransform m = (descriptor && [descriptor respondsToSelector:@selector(matrix)])
        ? [descriptor matrix] : CGAffineTransformIdentity;
    const CGAffineTransform *mp = CGAffineTransformIsIdentity(m) ? NULL : &m;
    CTFontRef ct = CTFontCreateWithFontDescriptor(ctDesc, pointSize, mp);
    UIFont *f = [[UIFont alloc] initWithCTFont:ct];
    if (ct) CFRelease(ct);
    return KAK_AUTORELEASE(f);
}

+ (NSArray *)familyNames
{
    CTFontCollectionRef coll = CTFontCollectionCreateWithFontDescriptors(NULL, NULL);
    CFArrayRef descs = coll ? CTFontCollectionCreateMatchingFontDescriptors(coll) : NULL;
    if (coll) CFRelease(coll);
    NSMutableArray *names = [NSMutableArray array];
    if (descs) {
        CFIndex n = CFArrayGetCount(descs);
        for (CFIndex i = 0; i < n; i++) {
            CTFontDescriptorRef d = (CTFontDescriptorRef)CFArrayGetValueAtIndex(descs, i);
            CFStringRef fam = (CFStringRef)CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute);
            if (fam) {
                NSString *s = (__bridge NSString *)fam;
                if (![names containsObject:s])
                    [names addObject:s];
                CFRelease(fam);
            }
        }
        CFRelease(descs);
    }
    return names;
}

+ (NSArray *)fontNamesForFamilyName:(NSString *)familyName
{
    if (![familyName isKindOfClass:[NSString class]]) return [NSArray array];
    NSDictionary *q = @{ (__bridge NSString *)kCTFontFamilyNameAttribute: familyName };
    CTFontDescriptorRef qd = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)q);
    if (!qd) return [NSArray array];
    CTFontDescriptorRef arr[1] = { qd };
    CFArrayRef qArr = CFArrayCreate(kCFAllocatorDefault, (const void **)arr, 1, &kCFTypeArrayCallBacks);
    CTFontCollectionRef coll = qArr ? CTFontCollectionCreateWithFontDescriptors(qArr, NULL) : NULL;
    CFArrayRef descs = coll ? CTFontCollectionCreateMatchingFontDescriptors(coll) : NULL;
    if (coll) CFRelease(coll);
    if (qArr) CFRelease(qArr);
    CFRelease(qd);
    NSMutableArray *names = [NSMutableArray array];
    if (descs) {
        CFIndex n = CFArrayGetCount(descs);
        for (CFIndex i = 0; i < n; i++) {
            CTFontDescriptorRef d = (CTFontDescriptorRef)CFArrayGetValueAtIndex(descs, i);
            CFStringRef ps = (CFStringRef)CTFontDescriptorCopyAttribute(d, kCTFontNameAttribute);
            if (ps) {
                [names addObject:(__bridge NSString *)ps];
                CFRelease(ps);
            }
        }
        CFRelease(descs);
    }
    return names;
}

+ (CGFloat)labelFontSize { return 17.0; }
+ (CGFloat)buttonFontSize { return 18.0; }
+ (CGFloat)smallSystemFontSize { return 12.0; }
+ (CGFloat)systemFontSize { return 14.0; }

static double kak_font_weight_trait(CTFontRef ctFont)
{
    if (!ctFont) return 0.0;
    CFDictionaryRef tr = (CFDictionaryRef)CTFontCopyAttribute(ctFont, kCTFontTraitsAttribute);
    double wt = 0.0;
    if (tr) {
        NSDictionary *d = (__bridge NSDictionary *)tr;
        id wn = d[(__bridge NSString *)kCTFontWeightTrait];
        if ([wn isKindOfClass:[NSNumber class]]) {
            double v = [(NSNumber *)wn doubleValue];
            if (isfinite(v)) wt = v;
        }
        CFRelease(tr);
    }
    return wt;
}

- (BOOL)isEqual:(id)other
{
    if (self == other) return YES;
    if (![other isKindOfClass:[UIFont class]]) return NO;
    UIFont *o = (UIFont *)other;
    if (![_fontName isEqualToString:o->_fontName]) return NO;
    if (fabs([self pointSize] - [o pointSize]) >= 1e-4) return NO;
    if (CTFontGetSymbolicTraits(_ctFont) != CTFontGetSymbolicTraits(o->_ctFont)) return NO;
    if (!CGAffineTransformEqualToTransform(CTFontGetMatrix(_ctFont), CTFontGetMatrix(o->_ctFont))) return NO;
    if (fabs(kak_font_weight_trait(_ctFont) - kak_font_weight_trait(o->_ctFont)) >= 1e-3) return NO;
    return YES;
}

- (NSUInteger)hash
{
    CGFloat sz = kak_clamp_font_size([self pointSize], 14.0);
    CTFontSymbolicTraits sym = CTFontGetSymbolicTraits(_ctFont);
    CGAffineTransform m = CTFontGetMatrix(_ctFont);
    double mc = isfinite(m.c) ? fmin(fmax((double)m.c, -100.0), 100.0) : 0.0;
    return [_fontName hash] ^
           ((NSUInteger)llround((double)sz * 100.0) << 4) ^
           ((NSUInteger)sym << 16) ^
           (NSUInteger)(long long)llround(mc * 100.0);
}

@end
