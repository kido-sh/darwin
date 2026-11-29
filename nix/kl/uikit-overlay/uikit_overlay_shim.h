/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef KIDO_UIKIT_OVERLAY_SHIM_H
#define KIDO_UIKIT_OVERLAY_SHIM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

@import Foundation;
@import CoreGraphics;

#define KUI_OV_ENUM(_type, _name) \
    enum _name : _type _name; \
    enum __attribute__((enum_extensibility(closed))) _name : _type

#define KUI_OV_OPTIONS(_type, _name) \
    enum _name : _type _name; \
    enum __attribute__((flag_enum, enum_extensibility(open))) _name : _type

typedef struct UIEdgeInsets {
    CGFloat top;
    CGFloat left;
    CGFloat bottom;
    CGFloat right;
} UIEdgeInsets;

typedef struct NSDirectionalEdgeInsets {
    CGFloat top;
    CGFloat leading;
    CGFloat bottom;
    CGFloat trailing;
} NSDirectionalEdgeInsets;

typedef struct UIOffset {
    CGFloat horizontal;
    CGFloat vertical;
} UIOffset;

typedef KUI_OV_OPTIONS(NSUInteger, UIAxis) {
    UIAxisNeither = 0,
    UIAxisHorizontal = 1UL << 0,
    UIAxisVertical = 1UL << 1,
    UIAxisBoth = (UIAxisHorizontal | UIAxisVertical),
};

typedef KUI_OV_OPTIONS(NSInteger, UIKeyModifierFlags) {
    UIKeyModifierAlphaShift = 1L << 16,
    UIKeyModifierShift      = 1L << 17,
    UIKeyModifierControl    = 1L << 18,
    UIKeyModifierAlternate  = 1L << 19,
    UIKeyModifierCommand    = 1L << 20,
    UIKeyModifierNumericPad = 1L << 21,
};

typedef KUI_OV_OPTIONS(NSUInteger, UIMenuElementAttributes) {
    UIMenuElementAttributesDisabled           = 1UL << 0,
    UIMenuElementAttributesDestructive        = 1UL << 1,
    UIMenuElementAttributesHidden             = 1UL << 2,
    UIMenuElementAttributesKeepsMenuPresented = 1UL << 3,
};

typedef KUI_OV_ENUM(NSInteger, UIMenuElementState) {
    UIMenuElementStateOff   = 0,
    UIMenuElementStateOn    = 1,
    UIMenuElementStateMixed = 2,
};

typedef KUI_OV_OPTIONS(NSUInteger, UIMenuOptions) {
    UIMenuOptionsDisplayInline   = 1UL << 0,
    UIMenuOptionsDestructive     = 1UL << 1,
    UIMenuOptionsSingleSelection = 1UL << 5,
    UIMenuOptionsDisplayAsPalette = 1UL << 7,
};

typedef KUI_OV_ENUM(NSInteger, UIMenuElementSize) {
    UIMenuElementSizeSmall     = 0,
    UIMenuElementSizeMedium    = 1,
    UIMenuElementSizeLarge     = 2,
    UIMenuElementSizeAutomatic = -1,
};

NS_ASSUME_NONNULL_BEGIN

typedef NSString *UIMenuIdentifier __attribute__((swift_wrapper(struct)));
typedef NSString *UIActionIdentifier __attribute__((swift_wrapper(struct)));

@interface UIImage : NSObject
@end

@interface UIBezierPath : NSObject
@end

@protocol UIFocusEnvironment <NSObject>
@end

@interface UIFocusSystem : NSObject
+ (nullable UIFocusSystem *)focusSystemForEnvironment:(id<UIFocusEnvironment>)environment
    __attribute__((swift_name("__kidoFocusSystem(for:)")));
@end

__attribute__((swift_private))
@interface UIPointerShape : NSObject
+ (instancetype)shapeWithPath:(UIBezierPath *)path;
+ (instancetype)shapeWithRoundedRect:(CGRect)rect cornerRadius:(CGFloat)cornerRadius;
+ (instancetype)beamWithPreferredLength:(CGFloat)length axis:(UIAxis)axis;
@end

@interface UIPointerStyle : NSObject
- (instancetype)initWithKidoShape:(UIPointerShape *)shape constrainedAxes:(UIAxis)axes;
@end

@interface UIMenuElement : NSObject
@end

@interface UICommandAlternate : NSObject
@end

@interface UIAction : UIMenuElement
- (instancetype)initWithKidoTitle:(NSString *)title
                            image:(nullable UIImage *)image
                       identifier:(nullable UIActionIdentifier)identifier
             discoverabilityTitle:(nullable NSString *)discoverabilityTitle
                       attributes:(UIMenuElementAttributes)attributes
                            state:(UIMenuElementState)state
                          handler:(void (^)(UIAction *action))handler;
@end

@interface UICommand : UIMenuElement
- (instancetype)initWithKidoTitle:(NSString *)title
                            image:(nullable UIImage *)image
                           action:(SEL)action
                     propertyList:(nullable id)propertyList
                       alternates:(NSArray *)alternates
             discoverabilityTitle:(nullable NSString *)discoverabilityTitle
                       attributes:(UIMenuElementAttributes)attributes
                            state:(UIMenuElementState)state;
@end

@interface UIKeyCommand : UICommand
- (instancetype)initWithKidoTitle:(NSString *)title
                            image:(nullable UIImage *)image
                           action:(SEL)action
                            input:(NSString *)input
                    modifierFlags:(UIKeyModifierFlags)modifierFlags
                     propertyList:(nullable id)propertyList
                       alternates:(NSArray *)alternates
             discoverabilityTitle:(nullable NSString *)discoverabilityTitle
                       attributes:(UIMenuElementAttributes)attributes
                            state:(UIMenuElementState)state;
@end

@interface UIMenu : UIMenuElement
- (instancetype)initWithKidoTitle:(NSString *)title
                         subtitle:(nullable NSString *)subtitle
                            image:(nullable UIImage *)image
                       identifier:(nullable UIMenuIdentifier)identifier
                          options:(UIMenuOptions)options
             preferredElementSize:(UIMenuElementSize)preferredElementSize
                         children:(NSArray *)children;
@end

@interface UIEditMenuConfiguration : NSObject
- (instancetype)initWithKidoIdentifier:(nullable id)identifier sourcePoint:(CGPoint)sourcePoint;
@property (nonatomic, readonly, copy) id identifier __attribute__((swift_private));
@property (nonatomic, readonly) CGPoint sourcePoint;
@end

NS_ASSUME_NONNULL_END

#endif /* KIDO_UIKIT_OVERLAY_SHIM_H */
