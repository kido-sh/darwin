/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Foundation extras: NSItemProvider, NSListFormatter, and
 * NSRelativeDateTimeFormatter.
 */
#import <Foundation/Foundation.h>
#include <math.h>
#include <pthread.h>

#define KFND_EXPORT __attribute__((visibility("default")))

/* --- NSItemProvider --- */

typedef NSInteger NSItemProviderRepresentationVisibility;
typedef void (^NSItemProviderCompletionHandler)(id item, NSError *error);
typedef NSProgress *(^NSItemProviderDataLoadHandler)(void (^completionHandler)(NSData *data, NSError *error));

@interface KidoItemRep : NSObject {
@public
    NSString *_typeId;
    id _item;
    NSItemProviderDataLoadHandler _dataHandler;
}
@end

@implementation KidoItemRep
- (void)dealloc
{
    [_typeId release];
    [_item release];
    [_dataHandler release];
    [super dealloc];
}
@end

KFND_EXPORT
@interface NSItemProvider : NSObject <NSCopying> {
    pthread_mutex_t _lock;
    NSMutableArray *_reps;
    NSString *_suggestedName;
}
- (instancetype)initWithItem:(id)item typeIdentifier:(NSString *)typeIdentifier;
- (instancetype)initWithObject:(id)object;
- (instancetype)initWithContentsOfURL:(NSURL *)fileURL;
@property (nonatomic, readonly, copy) NSArray *registeredTypeIdentifiers;
@property (nonatomic, copy) NSString *suggestedName;
- (BOOL)hasItemConformingToTypeIdentifier:(NSString *)typeIdentifier;
- (BOOL)canLoadObjectOfClass:(Class)aClass;
- (void)registerDataRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                         visibility:(NSItemProviderRepresentationVisibility)visibility
                                        loadHandler:(NSItemProviderDataLoadHandler)loadHandler;
- (void)registerObject:(id)object
            visibility:(NSItemProviderRepresentationVisibility)visibility;
- (NSProgress *)loadDataRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                      completionHandler:(void (^)(NSData *data, NSError *error))completionHandler;
- (NSProgress *)loadFileRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                      completionHandler:(void (^)(NSURL *url, NSError *error))completionHandler;
- (NSProgress *)loadInPlaceFileRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                             completionHandler:(void (^)(NSURL *url, BOOL isInPlace, NSError *error))completionHandler;
- (void)loadItemForTypeIdentifier:(NSString *)typeIdentifier
                          options:(NSDictionary *)options
                completionHandler:(NSItemProviderCompletionHandler)completionHandler;
- (NSProgress *)loadObjectOfClass:(Class)aClass
                completionHandler:(void (^)(id object, NSError *error))completionHandler;
@end

@implementation NSItemProvider

- (NSString *)suggestedName
{
    pthread_mutex_lock(&_lock);
    NSString *copy = [_suggestedName copy];
    pthread_mutex_unlock(&_lock);
    return [copy autorelease];
}

- (void)setSuggestedName:(NSString *)suggestedName
{
    NSString *copy = [suggestedName copy];
    pthread_mutex_lock(&_lock);
    NSString *old = _suggestedName;
    _suggestedName = copy;
    pthread_mutex_unlock(&_lock);
    [old release];
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        pthread_mutex_init(&_lock, NULL);
        _reps = [[NSMutableArray alloc] init];
    }
    return self;
}

- (instancetype)initWithItem:(id)item typeIdentifier:(NSString *)typeIdentifier
{
    self = [self init];
    if (self && typeIdentifier.length > 0u) {
        KidoItemRep *rep = [[KidoItemRep alloc] init];
        rep->_typeId = [typeIdentifier copy];
        rep->_item = [item retain];
        [_reps addObject:rep];
        [rep release];
    }
    return self;
}

- (instancetype)initWithObject:(id)object
{
    NSString *uti = @"public.item";
    if ([object isKindOfClass:[NSString class]])
        uti = @"public.utf8-plain-text";
    else if ([object isKindOfClass:[NSURL class]])
        uti = @"public.url";
    else if ([object isKindOfClass:[NSData class]])
        uti = @"public.data";
    return [self initWithItem:object typeIdentifier:uti];
}

- (instancetype)initWithContentsOfURL:(NSURL *)fileURL
{
    self = [self initWithItem:fileURL typeIdentifier:@"public.file-url"];
    if (self && fileURL)
        _suggestedName = [[fileURL lastPathComponent] copy];
    return self;
}

- (void)dealloc
{
    [_reps release];
    [_suggestedName release];
    pthread_mutex_destroy(&_lock);
    [super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
    NSItemProvider *c = [[[self class] allocWithZone:zone] init];
    if (c) {
        pthread_mutex_lock(&_lock);
        for (KidoItemRep *rep in _reps) {
            KidoItemRep *rc = [[KidoItemRep alloc] init];
            rc->_typeId = [rep->_typeId copy];
            rc->_item = [rep->_item retain];
            rc->_dataHandler = [rep->_dataHandler copy];
            [c->_reps addObject:rc];
            [rc release];
        }
        c->_suggestedName = [_suggestedName copy];
        pthread_mutex_unlock(&_lock);
    }
    return c;
}

- (NSArray *)registeredTypeIdentifiers
{
    pthread_mutex_lock(&_lock);
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:_reps.count];
    for (KidoItemRep *rep in _reps) {
        if (rep->_typeId) [out addObject:rep->_typeId];
    }
    pthread_mutex_unlock(&_lock);
    return out;
}

- (BOOL)hasItemConformingToTypeIdentifier:(NSString *)typeIdentifier
{
    if (typeIdentifier.length == 0u) return NO;
    pthread_mutex_lock(&_lock);
    BOOL found = NO;
    for (KidoItemRep *rep in _reps) {
        if ([rep->_typeId isEqualToString:typeIdentifier] ||
            [typeIdentifier isEqualToString:@"public.item"] ||
            ([typeIdentifier isEqualToString:@"public.data"] && rep->_dataHandler != nil)) {
            found = YES;
            break;
        }
    }
    pthread_mutex_unlock(&_lock);
    return found;
}

- (BOOL)canLoadObjectOfClass:(Class)aClass
{
    if (!aClass) return NO;
    pthread_mutex_lock(&_lock);
    BOOL found = NO;
    for (KidoItemRep *rep in _reps) {
        if (rep->_item && [rep->_item isKindOfClass:aClass]) {
            found = YES;
            break;
        }
    }
    pthread_mutex_unlock(&_lock);
    return found;
}

- (void)registerDataRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                         visibility:(NSItemProviderRepresentationVisibility)visibility
                                        loadHandler:(NSItemProviderDataLoadHandler)loadHandler
{
    (void)visibility;
    if (typeIdentifier.length == 0u) return;
    KidoItemRep *rep = [[KidoItemRep alloc] init];
    rep->_typeId = [typeIdentifier copy];
    rep->_dataHandler = [loadHandler copy];
    pthread_mutex_lock(&_lock);
    [_reps addObject:rep];
    pthread_mutex_unlock(&_lock);
    [rep release];
}

- (void)registerObject:(id)object
            visibility:(NSItemProviderRepresentationVisibility)visibility
{
    (void)visibility;
    if (!object) return;
    NSString *uti = @"public.item";
    if ([object isKindOfClass:[NSString class]])
        uti = @"public.utf8-plain-text";
    else if ([object isKindOfClass:[NSURL class]])
        uti = @"public.url";
    else if ([object isKindOfClass:[NSData class]])
        uti = @"public.data";
    KidoItemRep *rep = [[KidoItemRep alloc] init];
    rep->_typeId = [uti copy];
    rep->_item = [object retain];
    pthread_mutex_lock(&_lock);
    [_reps addObject:rep];
    pthread_mutex_unlock(&_lock);
    [rep release];
}

- (NSProgress *)loadFileRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                      completionHandler:(void (^)(NSURL *url, NSError *error))completionHandler
{
    id item = nil;
    pthread_mutex_lock(&_lock);
    for (KidoItemRep *rep in _reps) {
        if ([rep->_typeId isEqualToString:typeIdentifier] || [rep->_item isKindOfClass:[NSURL class]]) {
            item = [rep->_item retain];
            break;
        }
    }
    pthread_mutex_unlock(&_lock);
    if (completionHandler) {
        if ([item isKindOfClass:[NSURL class]]) {
            completionHandler((NSURL *)item, nil);
        } else {
            completionHandler(nil, [NSError errorWithDomain:@"NSItemProviderErrorDomain" code:-1000 userInfo:nil]);
        }
    }
    [item release];
    return [NSProgress progressWithTotalUnitCount:1];
}

- (NSProgress *)loadInPlaceFileRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                             completionHandler:(void (^)(NSURL *url, BOOL isInPlace, NSError *error))completionHandler
{
    return [self loadFileRepresentationForTypeIdentifier:typeIdentifier completionHandler:^(NSURL *url, NSError *error) {
        if (completionHandler) {
            completionHandler(url, url != nil, error);
        }
    }];
}

- (NSProgress *)loadDataRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                      completionHandler:(void (^)(NSData *, NSError *))completionHandler
{
    NSItemProviderDataLoadHandler handler = nil;
    id item = nil;
    pthread_mutex_lock(&_lock);
    for (KidoItemRep *rep in _reps) {
        if ([rep->_typeId isEqualToString:typeIdentifier]) {
            handler = [rep->_dataHandler copy];
            item = [rep->_item retain];
            break;
        }
    }
    pthread_mutex_unlock(&_lock);

    NSProgress *prog = nil;
    if (handler) {
        prog = handler(completionHandler);
    } else if (completionHandler) {
        if ([item isKindOfClass:[NSData class]]) {
            completionHandler((NSData *)item, nil);
        } else if ([item isKindOfClass:[NSString class]]) {
            completionHandler([(NSString *)item dataUsingEncoding:NSUTF8StringEncoding], nil);
        } else {
            NSError *err = [NSError errorWithDomain:@"NSItemProviderErrorDomain" code:-1000 userInfo:nil];
            completionHandler(nil, err);
        }
    }
    [handler release];
    [item release];
    return prog ?: [NSProgress progressWithTotalUnitCount:1];
}

- (void)loadItemForTypeIdentifier:(NSString *)typeIdentifier
                          options:(NSDictionary *)options
                completionHandler:(NSItemProviderCompletionHandler)completionHandler
{
    (void)options;
    if (!completionHandler) return;
    id item = nil;
    pthread_mutex_lock(&_lock);
    for (KidoItemRep *rep in _reps) {
        if ([rep->_typeId isEqualToString:typeIdentifier]) {
            item = [rep->_item retain];
            break;
        }
    }
    pthread_mutex_unlock(&_lock);
    if (item) {
        completionHandler(item, nil);
        [item release];
        return;
    }
    [self loadDataRepresentationForTypeIdentifier:typeIdentifier completionHandler:^(NSData *d, NSError *e) {
        completionHandler(d, e);
    }];
}

- (NSProgress *)loadObjectOfClass:(Class)aClass
                completionHandler:(void (^)(id, NSError *))completionHandler
{
    id found = nil;
    pthread_mutex_lock(&_lock);
    for (KidoItemRep *rep in _reps) {
        if (rep->_item && [rep->_item isKindOfClass:aClass]) {
            found = [rep->_item retain];
            break;
        }
    }
    pthread_mutex_unlock(&_lock);
    if (completionHandler) {
        if (found)
            completionHandler(found, nil);
        else
            completionHandler(nil, [NSError errorWithDomain:@"NSItemProviderErrorDomain" code:-1000 userInfo:nil]);
    }
    [found release];
    return [NSProgress progressWithTotalUnitCount:1];
}

@end

/* --- NSListFormatter --- */

KFND_EXPORT
@interface NSListFormatter : NSFormatter {
    NSLocale *_locale;
    NSFormatter *_itemFormatter;
}
@property (nonatomic, copy) NSLocale *locale;
@property (nonatomic, retain) NSFormatter *itemFormatter;
- (NSString *)stringFromItems:(NSArray *)items;
+ (NSString *)localizedStringByJoiningStrings:(NSArray *)strings;
@end

@implementation NSListFormatter

@synthesize locale = _locale;
@synthesize itemFormatter = _itemFormatter;

- (instancetype)init
{
    self = [super init];
    if (self)
        _locale = [[NSLocale currentLocale] copy];
    return self;
}

- (void)dealloc
{
    [_locale release];
    [_itemFormatter release];
    [super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
    NSListFormatter *c = [[[self class] allocWithZone:zone] init];
    if (c) {
        NSLocale *loc = [_locale copy];
        NSLocale *oldLoc = c->_locale;
        c->_locale = loc;
        [oldLoc release];
        c->_itemFormatter = [_itemFormatter retain];
    }
    return c;
}

+ (NSString *)localizedStringByJoiningStrings:(NSArray *)strings
{
    NSUInteger n = strings.count;
    if (n == 0u) return @"";
    if (n == 1u) return [strings[0] description] ?: @"";
    if (n == 2u) {
        NSString *s0 = [strings[0] description] ?: @"";
        NSString *s1 = [strings[1] description] ?: @"";
        return [NSString stringWithFormat:@"%@ and %@", s0, s1];
    }
    NSMutableString *out = [NSMutableString string];
    for (NSUInteger i = 0u; i < n; i++) {
        NSString *part = [strings[i] description] ?: @"";
        if (i == n - 1u)
            [out appendFormat:@", and %@", part];
        else if (i > 0u)
            [out appendFormat:@", %@", part];
        else
            [out appendString:part];
    }
    return out;
}

- (NSString *)stringFromItems:(NSArray *)items
{
    if (!items || items.count == 0u) return @"";
    NSMutableArray *parts = [NSMutableArray arrayWithCapacity:items.count];
    for (id obj in items) {
        NSString *s = _itemFormatter ? [_itemFormatter stringForObjectValue:obj] : [obj description];
        if (s) [parts addObject:s];
    }
    return [NSListFormatter localizedStringByJoiningStrings:parts];
}

- (NSString *)stringForObjectValue:(id)obj
{
    if ([obj isKindOfClass:[NSArray class]])
        return [self stringFromItems:(NSArray *)obj];
    return nil;
}

@end

/* --- NSRelativeDateTimeFormatter --- */

KFND_EXPORT
@interface NSRelativeDateTimeFormatter : NSFormatter {
    NSLocale *_locale;
    NSCalendar *_calendar;
    NSInteger _unitsStyle;
    NSInteger _dateTimeStyle;
    NSInteger _formattingContext;
}
@property (nonatomic, copy) NSLocale *locale;
@property (nonatomic, copy) NSCalendar *calendar;
@property (nonatomic) NSInteger unitsStyle;
@property (nonatomic) NSInteger dateTimeStyle;
@property (nonatomic) NSInteger formattingContext;
- (NSString *)localizedStringForDate:(NSDate *)date relativeToDate:(NSDate *)referenceDate;
- (NSString *)localizedStringFromTimeInterval:(NSTimeInterval)timeInterval;
@end

@implementation NSRelativeDateTimeFormatter

@synthesize locale = _locale;
@synthesize calendar = _calendar;
@synthesize unitsStyle = _unitsStyle;
@synthesize dateTimeStyle = _dateTimeStyle;
@synthesize formattingContext = _formattingContext;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _locale = [[NSLocale currentLocale] copy];
        _calendar = [[NSCalendar currentCalendar] copy];
    }
    return self;
}

- (void)dealloc
{
    [_locale release];
    [_calendar release];
    [super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
    NSRelativeDateTimeFormatter *c = [[[self class] allocWithZone:zone] init];
    if (c) {
        NSLocale *loc = [_locale copy];
        NSLocale *oldLoc = c->_locale;
        c->_locale = loc;
        [oldLoc release];
        NSCalendar *cal = [_calendar copy];
        NSCalendar *oldCal = c->_calendar;
        c->_calendar = cal;
        [oldCal release];
        c->_unitsStyle = _unitsStyle;
        c->_dateTimeStyle = _dateTimeStyle;
        c->_formattingContext = _formattingContext;
    }
    return c;
}

- (NSString *)localizedStringFromTimeInterval:(NSTimeInterval)timeInterval
{
    if (!isfinite(timeInterval) || fabs(timeInterval) < 1.0)
        return @"now";
    BOOL future = (timeInterval > 0.0);
    double secs = fabs(timeInterval);
    if (secs > 1e12)
        secs = 1e12;
    long long val = 0;
    const char *unit = "second";
    if (secs < 60.0) {
        val = (long long)llround(secs);
        unit = (val == 1) ? "second" : "seconds";
    } else if (secs < 3600.0) {
        val = (long long)llround(secs / 60.0);
        unit = (val == 1) ? "minute" : "minutes";
    } else if (secs < 86400.0) {
        val = (long long)llround(secs / 3600.0);
        unit = (val == 1) ? "hour" : "hours";
    } else {
        val = (long long)llround(secs / 86400.0);
        unit = (val == 1) ? "day" : "days";
    }
    if (future)
        return [NSString stringWithFormat:@"in %lld %s", val, unit];
    return [NSString stringWithFormat:@"%lld %s ago", val, unit];
}

- (NSString *)localizedStringForDate:(NSDate *)date relativeToDate:(NSDate *)referenceDate
{
    if (!date) return @"";
    NSDate *ref = referenceDate ?: [NSDate date];
    return [self localizedStringFromTimeInterval:[date timeIntervalSinceDate:ref]];
}

- (NSString *)stringForObjectValue:(id)obj
{
    if ([obj isKindOfClass:[NSDate class]])
        return [self localizedStringForDate:(NSDate *)obj relativeToDate:[NSDate date]];
    return nil;
}

@end
