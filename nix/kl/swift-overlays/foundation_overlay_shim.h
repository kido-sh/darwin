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
typedef uint16_t unichar;
typedef uint32_t UTF32Char;

typedef struct _NSRange {
    NSUInteger location;
    NSUInteger length;
} NSRange;

@class NSError;
typedef struct __attribute__((objc_bridge(NSError))) __CFError *CFErrorRef;

#define NS_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#define NS_ASSUME_NONNULL_END   _Pragma("clang assume_nonnull end")
#define KIDO_NS_ENUM(_type, _name) \
    enum _name : _type _name; \
    enum __attribute__((enum_extensibility(closed))) _name : _type
#define KIDO_NS_OPTIONS(_type, _name) \
    enum _name : _type _name; \
    enum __attribute__((flag_enum, enum_extensibility(open))) _name : _type

typedef KIDO_NS_ENUM(NSInteger, NSComparisonResult) {
    NSOrderedAscending = -1L,
    NSOrderedSame = 0,
    NSOrderedDescending = 1
};

typedef KIDO_NS_OPTIONS(NSUInteger, NSDataReadingOptions) {
    NSDataReadingMappedIfSafe = 1UL << 0,
    NSDataReadingUncached = 1UL << 1,
    NSDataReadingMappedAlways = 1UL << 3,
};

typedef KIDO_NS_OPTIONS(NSUInteger, NSDataWritingOptions) {
    NSDataWritingAtomic = 1UL << 0,
    NSDataWritingWithoutOverwriting = 1UL << 1,
};

typedef KIDO_NS_OPTIONS(NSUInteger, NSDataBase64EncodingOptions) {
    NSDataBase64Encoding64CharacterLineLength = 1UL << 0,
    NSDataBase64Encoding76CharacterLineLength = 1UL << 1,
    NSDataBase64EncodingEndLineWithCarriageReturn = 1UL << 4,
    NSDataBase64EncodingEndLineWithLineFeed = 1UL << 5,
};

typedef KIDO_NS_OPTIONS(NSUInteger, NSDataBase64DecodingOptions) {
    NSDataBase64DecodingIgnoreUnknownCharacters = 1UL << 0,
};

typedef KIDO_NS_OPTIONS(NSUInteger, NSDataSearchOptions) {
    NSDataSearchBackwards = 1UL << 0,
    NSDataSearchAnchored = 1UL << 1,
};

typedef KIDO_NS_OPTIONS(NSUInteger, NSStringCompareOptions) {
    NSCaseInsensitiveSearch = 1,
    NSLiteralSearch = 2,
    NSBackwardsSearch = 4,
    NSAnchoredSearch = 8,
    NSNumericSearch = 64,
    NSDiacriticInsensitiveSearch = 128,
    NSWidthInsensitiveSearch = 256,
    NSForcedOrderingSearch = 512,
    NSRegularExpressionSearch = 1024,
};

typedef KIDO_NS_ENUM(NSUInteger, NSURLRequestCachePolicy) {
    NSURLRequestUseProtocolCachePolicy = 0,
    NSURLRequestReloadIgnoringLocalCacheData = 1,
    NSURLRequestReturnCacheDataElseLoad = 2,
    NSURLRequestReturnCacheDataDontLoad = 3,
};

typedef KIDO_NS_OPTIONS(NSUInteger, NSKeyValueObservingOptions) {
    NSKeyValueObservingOptionNew = 0x01,
    NSKeyValueObservingOptionOld = 0x02,
    NSKeyValueObservingOptionInitial = 0x04,
    NSKeyValueObservingOptionPrior = 0x08,
};

typedef KIDO_NS_OPTIONS(NSUInteger, NSDirectoryEnumerationOptions) {
    NSDirectoryEnumerationSkipsSubdirectoryDescendants = 1UL << 0,
    NSDirectoryEnumerationSkipsPackageDescendants = 1UL << 1,
    NSDirectoryEnumerationSkipsHiddenFiles = 1UL << 2,
};

NS_ASSUME_NONNULL_BEGIN

@class NSString;
@class NSDictionary;
@class NSArray;
@class NSData;
typedef NSString *NSURLResourceKey __attribute__((swift_wrapper(struct)));
typedef NSString *NSNotificationName __attribute__((swift_wrapper(struct)));
typedef NSString *NSRunLoopMode __attribute__((swift_wrapper(struct)));

extern void kido_nslog_fmt_cstr(NSString *format, const char *utf8);
extern void *kido_fnd_mutex_create(void);
extern void kido_fnd_mutex_destroy(void *mutex);
extern void kido_fnd_mutex_lock(void *mutex);
extern void kido_fnd_mutex_unlock(void *mutex);

@protocol NSObject
- (BOOL)isEqual:(nullable id)object;
@property (readonly) NSUInteger hash;
@end

__attribute__((objc_root_class))
@interface NSObject <NSObject>
+ (instancetype)alloc;
- (instancetype)init;
- (nullable id)valueForKeyPath:(NSString *)keyPath;
- (void)addObserver:(NSObject *)observer
         forKeyPath:(NSString *)keyPath
            options:(NSKeyValueObservingOptions)options
            context:(nullable void *)context;
- (void)removeObserver:(NSObject *)observer
            forKeyPath:(NSString *)keyPath
               context:(nullable void *)context;
- (void)observeValueForKeyPath:(nullable NSString *)keyPath
                      ofObject:(nullable id)object
                        change:(nullable NSDictionary *)change
                       context:(nullable void *)context;
@end

@interface NSNull : NSObject
+ (NSNull *)null;
@end

@interface NSError : NSObject
+ (instancetype)errorWithDomain:(NSString *)domain
                           code:(NSInteger)code
                       userInfo:(nullable NSDictionary *)dict;
- (instancetype)initWithDomain:(NSString *)domain
                          code:(NSInteger)code
                      userInfo:(nullable NSDictionary *)dict;
@property (readonly, copy) NSString *domain;
@property (readonly) NSInteger code;
@property (readonly, copy) NSDictionary *userInfo;
@property (readonly, copy) NSString *localizedDescription;
@end

@interface NSURL : NSObject
+ (nullable instancetype)URLWithString:(NSString *)string;
+ (instancetype)fileURLWithPath:(NSString *)path;
+ (instancetype)fileURLWithPath:(NSString *)path isDirectory:(BOOL)isDirectory;
- (nullable instancetype)initWithString:(NSString *)string;
- (nullable instancetype)initWithString:(NSString *)string relativeToURL:(nullable NSURL *)baseURL;
- (instancetype)initFileURLWithPath:(NSString *)path;
- (instancetype)initFileURLWithPath:(NSString *)path isDirectory:(BOOL)isDirectory;
@property (readonly, copy, nullable) NSString *absoluteString;
@property (readonly, copy, nullable) NSString *path;
@property (readonly, copy, nullable) NSString *scheme;
@property (readonly, copy, nullable) NSString *host;
@property (readonly, copy, nullable) NSString *lastPathComponent;
@property (readonly, copy, nullable) NSString *pathExtension;
@property (readonly, getter=isFileURL) BOOL fileURL;
@property (readonly, copy, nullable) NSURL *standardizedURL;
- (nullable NSURL *)URLByAppendingPathComponent:(NSString *)component;
- (nullable NSURL *)URLByAppendingPathComponent:(NSString *)component isDirectory:(BOOL)isDirectory;
- (nullable NSURL *)URLByAppendingPathExtension:(NSString *)extension;
- (nullable NSURL *)URLByDeletingLastPathComponent;
@end

@interface NSData : NSObject
+ (instancetype)data;
+ (instancetype)dataWithBytes:(nullable const void *)bytes length:(NSUInteger)length;
+ (nullable instancetype)dataWithContentsOfURL:(NSURL *)url
                                       options:(NSDataReadingOptions)readOptionsMask
                                         error:(NSError * _Nullable * _Nullable)errorPtr
    __attribute__((swift_error(none), swift_name("dataWithContents(of:options:error:)")));
- (instancetype)initWithBytes:(nullable const void *)bytes length:(NSUInteger)length;
- (nullable instancetype)initWithBase64EncodedString:(NSString *)base64String
                                             options:(NSDataBase64DecodingOptions)options;
- (NSString *)base64EncodedStringWithOptions:(NSDataBase64EncodingOptions)options;
- (BOOL)writeToURL:(NSURL *)url
           options:(NSDataWritingOptions)writeOptionsMask
             error:(NSError * _Nullable * _Nullable)errorPtr
    __attribute__((swift_error(none), swift_name("write(to:options:error:)")));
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
- (nullable NSData *)dataUsingEncoding:(NSStringEncoding)encoding allowLossyConversion:(BOOL)lossy;
- (NSComparisonResult)compare:(NSString *)string options:(NSStringCompareOptions)mask;
- (NSComparisonResult)localizedStandardCompare:(NSString *)string;
- (NSComparisonResult)localizedCaseInsensitiveCompare:(NSString *)string;
@property (readonly, nullable) const char *UTF8String __attribute__((objc_returns_inner_pointer));
@property (readonly) NSUInteger length;
@end

@interface NSArray : NSObject
+ (instancetype)array;
- (instancetype)initWithArray:(NSArray *)array;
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
+ (NSLocale *)autoupdatingCurrentLocale;
- (instancetype)initWithLocaleIdentifier:(NSString *)string;
@property (readonly, copy) NSString *localeIdentifier;
@end

@interface NSCalendar : NSObject
+ (NSCalendar *)currentCalendar;
- (nullable instancetype)initWithCalendarIdentifier:(NSString *)ident;
@end

@interface NSIndexSet : NSObject
+ (instancetype)indexSet;
+ (instancetype)indexSetWithIndex:(NSUInteger)value;
- (instancetype)initWithIndex:(NSUInteger)value;
@property (readonly) NSUInteger count;
- (BOOL)containsIndex:(NSUInteger)value;
@end

@interface NSUUID : NSObject
+ (instancetype)UUID;
- (instancetype)init;
- (nullable instancetype)initWithUUIDString:(NSString *)string;
- (void)getUUIDBytes:(unsigned char *)uuid;
- (instancetype)initWithUUIDBytes:(const unsigned char *)bytes;
@property (readonly, copy) NSString *UUIDString;
@end

@interface NSCharacterSet : NSObject
+ (NSCharacterSet *)whitespaceCharacterSet __attribute__((swift_name("whitespaces()")));
+ (NSCharacterSet *)whitespaceAndNewlineCharacterSet __attribute__((swift_name("whitespacesAndNewlines()")));
+ (NSCharacterSet *)alphanumericCharacterSet __attribute__((swift_name("alphanumerics()")));
+ (NSCharacterSet *)controlCharacterSet __attribute__((swift_name("controlCharacters()")));
+ (NSCharacterSet *)characterSetWithCharactersInString:(NSString *)aString;
- (BOOL)longCharacterIsMember:(UTF32Char)theLongChar;
@end

@interface NSURLQueryItem : NSObject
+ (instancetype)queryItemWithName:(NSString *)name value:(nullable NSString *)value;
- (instancetype)initWithName:(NSString *)name value:(nullable NSString *)value;
@property (readonly, copy) NSString *name;
@property (readonly, copy, nullable) NSString *value;
@end

@interface NSURLComponents : NSObject
+ (nullable instancetype)componentsWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve;
+ (nullable instancetype)componentsWithString:(NSString *)URLString;
- (nullable instancetype)initWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve;
- (nullable instancetype)initWithString:(NSString *)URLString;
- (instancetype)copy __attribute__((ns_returns_retained));
@property (readonly, copy, nullable) NSURL *URL;
@property (copy, nullable) NSString *scheme;
@property (copy, nullable) NSString *user;
@property (copy, nullable) NSString *password;
@property (copy, nullable) NSString *host;
@property (copy, nullable) NSNumber *port;
@property (copy, nullable) NSString *path;
@property (copy, nullable) NSString *query;
@property (copy, nullable) NSString *fragment;
@property (copy, nullable) NSArray *queryItems;
@end

@interface NSURLRequest : NSObject
+ (instancetype)requestWithURL:(NSURL *)URL
                   cachePolicy:(NSURLRequestCachePolicy)cachePolicy
               timeoutInterval:(NSTimeInterval)timeoutInterval;
- (instancetype)initWithURL:(NSURL *)URL
                cachePolicy:(NSURLRequestCachePolicy)cachePolicy
            timeoutInterval:(NSTimeInterval)timeoutInterval;
- (NSURLRequest *)copy __attribute__((ns_returns_retained));
- (id)mutableCopy __attribute__((ns_returns_retained));
@property (readonly, copy, nullable) NSURL *URL;
@property (readonly) NSURLRequestCachePolicy cachePolicy;
@property (readonly) NSTimeInterval timeoutInterval;
@end

@interface NSMutableURLRequest : NSURLRequest
- (void)setValue:(nullable NSString *)value forHTTPHeaderField:(NSString *)field;
- (nullable NSString *)valueForHTTPHeaderField:(NSString *)field;
- (void)setHTTPMethod:(NSString *)method;
- (void)setHTTPBody:(nullable NSData *)body;
@end

@interface NSNotification : NSObject
+ (instancetype)notificationWithName:(NSString *)aName
                              object:(nullable id)anObject
                            userInfo:(nullable NSDictionary *)aUserInfo;
@property (readonly, copy) NSString *name;
@property (readonly, retain, nullable) id object;
@property (readonly, copy, nullable) NSDictionary *userInfo;
@end

@interface NSOperationQueue : NSObject
@end

@interface NSNotificationCenter : NSObject
+ (NSNotificationCenter *)defaultCenter;
- (id)addObserverForName:(nullable NSNotificationName)name
                  object:(nullable id)obj
                   queue:(nullable NSOperationQueue *)queue
              usingBlock:(void (^)(NSNotification *note))block;
- (void)removeObserver:(id)observer;
@end

@interface NSTimer : NSObject
- (instancetype)initWithFireDate:(NSDate *)date
                        interval:(NSTimeInterval)ti
                         repeats:(BOOL)rep
                           block:(void (^)(NSTimer *timer))block;
@property NSTimeInterval tolerance;
- (void)invalidate;
@property (readonly, getter=isValid) BOOL valid;
@end

@interface NSEnumerator : NSObject
- (nullable id)nextObject;
- (NSArray *)allObjects;
@end

@interface NSDirectoryEnumerator : NSEnumerator
@end

@interface NSFileManager : NSObject
+ (NSFileManager *)defaultManager;
- (nullable NSDirectoryEnumerator *)enumeratorAtPath:(NSString *)path;
- (nullable NSDictionary *)attributesOfItemAtPath:(NSString *)path
                                            error:(NSError * _Nullable * _Nullable)error
    __attribute__((swift_error(none), swift_name("attributesOfItem(atPath:error:)")));
@end

@interface NSFileHandle : NSObject
- (NSData *)readDataOfLength:(NSUInteger)length;
- (void)writeData:(NSData *)data;
@end

@interface NSBundle : NSObject
+ (NSBundle *)mainBundle;
- (NSString *)localizedStringForKey:(NSString *)key
                              value:(nullable NSString *)value
                              table:(nullable NSString *)tableName;
@end

extern NSRunLoopMode const NSDefaultRunLoopMode;
extern NSRunLoopMode const NSRunLoopCommonModes;

@interface NSRunLoop : NSObject
+ (NSRunLoop *)mainRunLoop;
+ (NSRunLoop *)currentRunLoop;
- (void)addTimer:(NSTimer *)timer forMode:(NSRunLoopMode)mode;
@end

@interface NSURLResponse : NSObject
@property (readonly, copy, nullable) NSURL *URL;
@end

@protocol NSURLSessionTaskDelegate <NSObject>
@end

@interface NSURLSessionTask : NSObject
- (void)resume;
- (void)cancel;
@end

@interface NSURLSessionDataTask : NSURLSessionTask
@end

@interface NSURLSession : NSObject
+ (NSURLSession *)sharedSession;
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request
                            completionHandler:(void (^)(NSData * _Nullable data,
                                                        NSURLResponse * _Nullable response,
                                                        NSError * _Nullable error))completionHandler;
@end

@interface NSCoder : NSObject
- (nullable id)decodeObjectForKey:(NSString *)key;
- (nullable id)decodeObjectOfClass:(Class)aClass forKey:(NSString *)key;
@end

@protocol NSCoding
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
@end

NS_ASSUME_NONNULL_END

#endif /* KIDO_FND_OVERLAY_SHIM_H */
