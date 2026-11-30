/*
 * Copyright (C) 2026, PureDarwin Project.
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

#import <Foundation/NSDateFormatter.h>
#import <Foundation/NSCalendar.h>
#import <Foundation/NSDate.h>
#import <Foundation/NSString.h>
#import <Foundation/NSLocale.h>
#import <Foundation/NSTimeZone.h>
#import <CoreFoundation/CFDateFormatter.h>
#import <CoreFoundation/CFTimeZone.h>
#include <time.h>
#include <string.h>

// formatting goes through CFDateFormatter and ICU, as Apple's does
// strftime is only the fallback when ICU cannot make a formatter

@interface NSCalendar (KidoDateFormatterCalendarID)
- (NSString *)calendarIdentifier;
@end

@implementation NSDateFormatter {
    NSCalendar *_calendar;
    BOOL _lenient;
    BOOL _doesRelativeDateFormatting;
    NSInteger _formattingContext;
}

- (void)dealloc {
    [self _invalidate];
    [_dateFormat release];
    [_locale release];
    [_timeZone release];
    [_calendar release];
    [super dealloc];
}

- (void)_invalidate {
    if (_cfFormatter != NULL) {
        CFRelease((CFDateFormatterRef)_cfFormatter);
        _cfFormatter = NULL;
    }
}

// built on first use and dropped whenever the format, styles, locale or timeZone change
- (CFDateFormatterRef)_formatter {
    CFLocaleRef locale;

    if (_cfFormatter != NULL) {
        return (CFDateFormatterRef)_cfFormatter;
    }
    locale = _locale != nil ? (CFLocaleRef)CFRetain((CFLocaleRef)_locale) : CFLocaleCopyCurrent();
    _cfFormatter = (void *)CFDateFormatterCreate(kCFAllocatorDefault, locale,
                                                 (CFDateFormatterStyle)_dateStyle,
                                                 (CFDateFormatterStyle)_timeStyle);
    if (locale != NULL) {
        CFRelease(locale);
    }
    if (_cfFormatter != NULL) {
        CFTimeZoneRef cfTz = (_timeZone != nil) ? (CFTimeZoneRef)[_timeZone _cfTimeZone] : CFTimeZoneCopyDefault();
        if (cfTz != NULL) {
            CFDateFormatterSetProperty((CFDateFormatterRef)_cfFormatter, kCFDateFormatterTimeZone, cfTz);
            if (_timeZone == nil) {
                CFRelease(cfTz);
            }
        }
        if (_calendar != nil) {
            NSString *calID = [_calendar calendarIdentifier];
            if (calID != nil) {
                CFDateFormatterSetProperty((CFDateFormatterRef)_cfFormatter, kCFDateFormatterCalendarName, (CFStringRef)calID);
            }
        }
        if (_dateFormat != nil) {
            CFDateFormatterSetFormat((CFDateFormatterRef)_cfFormatter, (CFStringRef)_dateFormat);
        }
    }
    return (CFDateFormatterRef)_cfFormatter;
}

// a style-built formatter reports the pattern ICU picked for the locale
- (NSString *)dateFormat {
    CFDateFormatterRef formatter;

    if (_dateFormat != nil) {
        return _dateFormat;
    }
    formatter = [self _formatter];
    return formatter != NULL ? (NSString *)CFDateFormatterGetFormat(formatter) : nil;
}

- (void)setDateFormat:(NSString *)format {
    format = [format copy];
    [_dateFormat release];
    _dateFormat = format;
    [self _invalidate];
}

// the pattern ICU picks for the locale out of a skeleton such as "EEEMMMd jmm"
+ (NSString *)dateFormatFromTemplate:(NSString *)tmplate options:(NSUInteger)opts locale:(NSLocale *)locale {
    CFLocaleRef cfLocale = locale != nil ? (CFLocaleRef)CFRetain((CFLocaleRef)locale) : CFLocaleCopyCurrent();
    CFStringRef format = CFDateFormatterCreateDateFormatFromTemplate(kCFAllocatorDefault, (CFStringRef)tmplate, opts, cfLocale);

    if (cfLocale != NULL)
        CFRelease(cfLocale);
    return [(NSString *)format autorelease];
}

- (void)setLocalizedDateFormatFromTemplate:(NSString *)tmplate {
    NSString *format = [NSDateFormatter dateFormatFromTemplate:tmplate options:0 locale:_locale];

    if (format != nil)
        [self setDateFormat:format];
}

- (NSDateFormatterStyle)dateStyle { return _dateStyle; }
- (void)setDateStyle:(NSDateFormatterStyle)style {
    _dateStyle = style;
    [_dateFormat release];
    _dateFormat = nil;
    [self _invalidate];
}
- (NSDateFormatterStyle)timeStyle { return _timeStyle; }
- (void)setTimeStyle:(NSDateFormatterStyle)style {
    _timeStyle = style;
    [_dateFormat release];
    _dateFormat = nil;
    [self _invalidate];
}
- (NSLocale *)locale { return _locale; }

- (void)setLocale:(NSLocale *)locale {
    locale = [locale retain];
    [_locale release];
    _locale = locale;
    [self _invalidate];
}

- (NSTimeZone *)timeZone {
    return _timeZone != nil ? _timeZone : [NSTimeZone defaultTimeZone];
}

- (void)setTimeZone:(NSTimeZone *)timeZone {
    timeZone = [timeZone copy];
    [_timeZone release];
    _timeZone = timeZone;
    [self _invalidate];
}

- (NSCalendar *)calendar {
    return _calendar != nil ? _calendar : [NSCalendar currentCalendar];
}

- (void)setCalendar:(NSCalendar *)calendar {
    calendar = [calendar copy];
    [_calendar release];
    _calendar = calendar;
    [self _invalidate];
}

- (BOOL)isLenient {
    return _lenient;
}

- (void)setLenient:(BOOL)lenient {
    _lenient = lenient;
    [self _invalidate];
}

- (BOOL)doesRelativeDateFormatting {
    return _doesRelativeDateFormatting;
}

- (void)setDoesRelativeDateFormatting:(BOOL)flag {
    _doesRelativeDateFormatting = flag;
    [self _invalidate];
}

- (NSInteger)formattingContext {
    return _formattingContext;
}

- (void)setFormattingContext:(NSInteger)context {
    _formattingContext = context;
    [self _invalidate];
}

// the fallback's strftime patterns for the common ICU ones
- (const char *)_strftimeFormat {
    if (_dateFormat != nil) {
        const char *pattern = [_dateFormat UTF8String];

        if (strcmp(pattern, "yyyy-MM-dd") == 0)          { return "%Y-%m-%d"; }
        if (strcmp(pattern, "yyyy-MM-dd HH:mm:ss") == 0) { return "%Y-%m-%d %H:%M:%S"; }
        if (strcmp(pattern, "HH:mm:ss") == 0)            { return "%H:%M:%S"; }
    }
    if (_dateStyle != NSDateFormatterNoStyle && _timeStyle != NSDateFormatterNoStyle) {
        return "%Y-%m-%d %H:%M:%S";
    }
    if (_timeStyle != NSDateFormatterNoStyle) {
        return "%H:%M:%S";
    }
    return "%Y-%m-%d";
}

- (NSString *)stringFromDate:(NSDate *)date {
    CFDateFormatterRef formatter;
    CFStringRef text;

    if (date == nil) {
        return nil;
    }
    formatter = [self _formatter];
    if (formatter != NULL) {
        text = CFDateFormatterCreateStringWithAbsoluteTime(kCFAllocatorDefault, formatter,
                                                           [date timeIntervalSinceReferenceDate]);
        return [(NSString *)text autorelease];
    }

    time_t seconds = (time_t)[date timeIntervalSince1970];
    struct tm broken;
    char buffer[128];
    NSTimeZone *tz = [self timeZone];

    if (tz != nil) {
        seconds += (time_t)[tz secondsFromGMTForDate:date];
        if (gmtime_r(&seconds, &broken) == NULL) {
            return nil;
        }
    } else if (localtime_r(&seconds, &broken) == NULL) {
        return nil;
    }
    if (strftime(buffer, sizeof(buffer), [self _strftimeFormat], &broken) == 0) {
        return nil;
    }
    return [NSString stringWithUTF8String:buffer];
}

- (NSDate *)dateFromString:(NSString *)string {
    CFDateFormatterRef formatter;
    CFAbsoluteTime when;

    if (string == nil) {
        return nil;
    }
    formatter = [self _formatter];
    if (formatter != NULL) {
        if (!CFDateFormatterGetAbsoluteTimeFromString(formatter, (CFStringRef)string, NULL, &when)) {
            return nil;
        }
        return [NSDate dateWithTimeIntervalSinceReferenceDate:when];
    }

    struct tm broken;
    memset(&broken, 0, sizeof(broken));
    broken.tm_isdst = -1;

    if (strptime([string UTF8String], [self _strftimeFormat], &broken) == NULL) {
        return nil;
    }
    return [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)mktime(&broken)];
}

- (NSString *)stringForObjectValue:(id)object {
    if (![object isKindOfClass:[NSDate class]]) {
        return nil;
    }
    return [self stringFromDate:object];
}

@end
