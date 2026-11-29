/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef KIDO_FND_OVERLAY_SHIM_H
#define KIDO_FND_OVERLAY_SHIM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef bool BOOL;
typedef signed long NSInteger;
typedef unsigned long NSUInteger;
typedef double NSTimeInterval;
typedef NSUInteger NSStringEncoding;

#define NS_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#define NS_ASSUME_NONNULL_END   _Pragma("clang assume_nonnull end")

NS_ASSUME_NONNULL_BEGIN

@protocol NSObject
- (BOOL)isEqual:(nullable id)object;
@property (readonly) NSUInteger hash;
@end

__attribute__((objc_root_class))
@interface NSObject <NSObject>
+ (instancetype)alloc;
- (instancetype)init;
@end

@interface NSNull : NSObject
+ (NSNull *)null;
@end

@interface NSData : NSObject
+ (instancetype)data;
+ (instancetype)dataWithBytes:(nullable const void *)bytes length:(NSUInteger)length;
- (instancetype)initWithBytes:(nullable const void *)bytes length:(NSUInteger)length;
@property (readonly, nullable) const void *bytes __attribute__((objc_returns_inner_pointer));
@property (readonly) NSUInteger length;
@end

@interface NSString : NSObject
+ (instancetype)stringWithUTF8String:(const char *)nullTerminatedCString;
- (nullable instancetype)initWithUTF8String:(const char *)nullTerminatedCString;
- (nullable instancetype)initWithBytes:(const void *)bytes
                                length:(NSUInteger)len
                              encoding:(NSStringEncoding)encoding;
- (nullable NSData *)dataUsingEncoding:(NSStringEncoding)encoding;
@property (readonly, nullable) const char *UTF8String __attribute__((objc_returns_inner_pointer));
@property (readonly) NSUInteger length;
@end

@interface NSArray : NSObject
+ (instancetype)array;
@property (readonly) NSUInteger count;
- (id)objectAtIndex:(NSUInteger)index;
@end

@interface NSMutableArray : NSArray
- (instancetype)initWithCapacity:(NSUInteger)numItems;
- (void)addObject:(id)anObject;
@end

@interface NSDictionary : NSObject
+ (instancetype)dictionary;
@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray *allKeys;
- (nullable id)objectForKey:(id)aKey;
@end

@interface NSMutableDictionary : NSDictionary
- (instancetype)initWithCapacity:(NSUInteger)numItems;
- (void)setObject:(id)anObject forKey:(id)aKey;
@end

@interface NSSet : NSObject
+ (instancetype)set;
@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray *allObjects;
@end

@interface NSMutableSet : NSSet
- (instancetype)initWithCapacity:(NSUInteger)numItems;
- (void)addObject:(id)object;
@end

@interface NSNumber : NSObject
+ (NSNumber *)numberWithBool:(BOOL)value;
+ (NSNumber *)numberWithLongLong:(long long)value;
+ (NSNumber *)numberWithUnsignedLongLong:(unsigned long long)value;
+ (NSNumber *)numberWithFloat:(float)value;
+ (NSNumber *)numberWithDouble:(double)value;
@property (readonly) BOOL boolValue;
@property (readonly) long long longLongValue;
@property (readonly) unsigned long long unsignedLongLongValue;
@property (readonly) float floatValue;
@property (readonly) double doubleValue;
@end

@interface NSDate : NSObject
+ (instancetype)date;
+ (NSTimeInterval)timeIntervalSinceReferenceDate;
+ (instancetype)dateWithTimeIntervalSinceReferenceDate:(NSTimeInterval)ti;
- (instancetype)initWithTimeIntervalSinceReferenceDate:(NSTimeInterval)ti;
@property (readonly) NSTimeInterval timeIntervalSinceReferenceDate;
@end

@interface NSTimeZone : NSObject
+ (NSTimeZone *)systemTimeZone;
+ (NSTimeZone *)localTimeZone;
+ (NSTimeZone *)defaultTimeZone;
+ (nullable NSTimeZone *)timeZoneWithName:(NSString *)tzName;
+ (nullable NSTimeZone *)timeZoneForSecondsFromGMT:(NSInteger)seconds;
+ (NSArray *)knownTimeZoneNames;
@property (readonly, copy) NSString *name;
- (NSInteger)secondsFromGMTForDate:(NSDate *)aDate;
- (nullable NSString *)abbreviationForDate:(NSDate *)aDate;
- (BOOL)isDaylightSavingTimeForDate:(NSDate *)aDate;
@end

@interface NSLocale : NSObject
+ (NSLocale *)currentLocale;
- (instancetype)initWithLocaleIdentifier:(NSString *)string;
@property (readonly, copy) NSString *localeIdentifier;
@end

@interface NSNotification : NSObject
+ (instancetype)notificationWithName:(NSString *)aName
                              object:(nullable id)anObject
                            userInfo:(nullable NSDictionary *)aUserInfo;
@property (readonly, copy) NSString *name;
@property (readonly, retain, nullable) id object;
@property (readonly, copy, nullable) NSDictionary *userInfo;
@end

NS_ASSUME_NONNULL_END

#endif /* KIDO_FND_OVERLAY_SHIM_H */
