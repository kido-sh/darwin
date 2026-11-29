/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef KIDO_SWIFTUI_SHIM_H
#define KIDO_SWIFTUI_SHIM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

@import Foundation;
@import CoreGraphics;

#define KSUI_ENUM(_type, _name) \
    enum _name : _type _name; \
    enum __attribute__((enum_extensibility(closed))) _name : _type

#if defined(KIDO_SWIFTUI_HOST_TEST)
@import AppKit;
#else

typedef KSUI_ENUM(int32_t, CGLineCap) {
    kCGLineCapButt = 0,
    kCGLineCapRound = 1,
    kCGLineCapSquare = 2,
};

typedef KSUI_ENUM(int32_t, CGLineJoin) {
    kCGLineJoinMiter = 0,
    kCGLineJoinRound = 1,
    kCGLineJoinBevel = 2,
};

NS_ASSUME_NONNULL_BEGIN

@interface NSCoder : NSObject
@end

@protocol NSCoding
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
@end

@interface NSUserDefaults : NSObject
+ (NSUserDefaults *)standardUserDefaults;
- (nullable id)objectForKey:(NSString *)defaultName;
- (void)setObject:(nullable id)value forKey:(NSString *)defaultName;
- (void)removeObjectForKey:(NSString *)defaultName;
- (nullable NSString *)stringForKey:(NSString *)defaultName;
- (BOOL)boolForKey:(NSString *)defaultName;
- (NSInteger)integerForKey:(NSString *)defaultName;
- (double)doubleForKey:(NSString *)defaultName;
- (void)setBool:(BOOL)value forKey:(NSString *)defaultName;
- (void)setInteger:(NSInteger)value forKey:(NSString *)defaultName;
- (void)setDouble:(double)value forKey:(NSString *)defaultName;
@end

@interface NSItemProvider : NSObject
- (instancetype)init;
- (BOOL)hasItemConformingToTypeIdentifier:(NSString *)typeIdentifier;
@end

@interface NSResponder : NSObject <NSCoding>
- (instancetype)init;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
@end

@interface NSColor : NSObject
+ (NSColor *)colorWithSRGBRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)clearColor;
+ (NSColor *)blackColor;
+ (NSColor *)whiteColor;
@property (nonatomic, readonly) CGFloat redComponent;
@property (nonatomic, readonly) CGFloat greenComponent;
@property (nonatomic, readonly) CGFloat blueComponent;
@property (nonatomic, readonly) CGFloat alphaComponent;
@end

@interface NSImage : NSObject
@end

@interface NSView : NSResponder
- (instancetype)initWithFrame:(CGRect)frameRect;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
@property CGRect frame;
@property CGRect bounds;
@property (nonatomic, readonly, getter=isFlipped) BOOL flipped;
@property (nonatomic, getter=isHidden) BOOL hidden;
@property (nonatomic) CGFloat alphaValue;
@property (nonatomic, readonly, copy) NSArray *subviews;
- (void)addSubview:(NSView *)view;
- (void)removeFromSuperview;
- (void)layout;
- (void)setFrameSize:(CGSize)newSize;
- (void)setNeedsDisplay:(BOOL)flag;
@end

@interface NSViewController : NSResponder
- (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
@property (strong) NSView *view;
@property (nonatomic, copy, nullable) NSString *title;
- (void)loadView;
- (void)viewDidLoad;
- (void)viewWillAppear;
- (void)viewDidAppear;
- (void)viewWillDisappear;
- (void)viewDidDisappear;
@end

NS_ASSUME_NONNULL_END

#endif /* !KIDO_SWIFTUI_HOST_TEST */

/* Mac Catalyst UIKit types (shared across macOS/Catalyst single binary and host tests) */
typedef KSUI_ENUM(NSInteger, UIKeyboardType) {
    UIKeyboardTypeDefault = 0,
    UIKeyboardTypeASCIICapable = 1,
    UIKeyboardTypeNumbersAndPunctuation = 2,
    UIKeyboardTypeURL = 3,
    UIKeyboardTypeNumberPad = 4,
    UIKeyboardTypePhonePad = 5,
    UIKeyboardTypeNamePhonePad = 6,
    UIKeyboardTypeEmailAddress = 7,
    UIKeyboardTypeDecimalPad = 8,
    UIKeyboardTypeTwitter = 9,
    UIKeyboardTypeWebSearch = 10,
    UIKeyboardTypeASCIICapableNumberPad = 11,
};

NS_ASSUME_NONNULL_BEGIN

@interface UIColor : NSObject
+ (UIColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
- (instancetype)initWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
- (BOOL)getRed:(nullable CGFloat *)red green:(nullable CGFloat *)green blue:(nullable CGFloat *)blue alpha:(nullable CGFloat *)alpha;
@end

@interface UIImage : NSObject
+ (nullable UIImage *)systemImageNamed:(NSString *)name;
+ (nullable UIImage *)imageNamed:(NSString *)name;
@end

@interface UIResponder : NSObject
- (instancetype)init;
@end

@interface UIView : UIResponder
- (instancetype)initWithFrame:(CGRect)frame;
@property (nonatomic) CGRect frame;
@property (nonatomic) CGRect bounds;
@property (nonatomic) CGFloat alpha;
@property (nonatomic, getter=isHidden) BOOL hidden;
@property (nonatomic) BOOL clipsToBounds;
@property (nonatomic, getter=isUserInteractionEnabled) BOOL userInteractionEnabled;
@property (nonatomic, retain, nullable) UIColor *backgroundColor;
@property (nonatomic, readonly, copy) NSArray *subviews;
- (void)addSubview:(UIView *)view;
- (void)removeFromSuperview;
- (void)setNeedsLayout;
- (void)layoutIfNeeded;
- (void)layoutSubviews;
- (CGSize)sizeThatFits:(CGSize)size;
@end

@interface UIViewController : UIResponder
- (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
@property (nonatomic, retain) UIView *view;
@property (nonatomic, readonly, retain, nullable) UIView *viewIfLoaded;
@property (nonatomic, readonly, getter=isViewLoaded) BOOL viewLoaded;
@property (nonatomic, copy, nullable) NSString *title;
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

NS_ASSUME_NONNULL_END

#endif /* KIDO_SWIFTUI_SHIM_H */
