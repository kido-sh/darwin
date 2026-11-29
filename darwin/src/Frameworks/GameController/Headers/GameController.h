/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room GameController.framework public umbrella header (Apple ABI
 * compatible) providing GCKeyboard, GCKeyboardInput, GCControllerButtonInput,
 * GCKeyCode, and thread-safe HID key event delivery.
 */
#pragma once
#ifndef KIDO_GAMECONTROLLER_H
#define KIDO_GAMECONTROLLER_H

#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KGC_EXPORT __attribute__((visibility("default")))

/* --- Notifications --- */

KGC_EXPORT extern NSString *const GCKeyboardDidConnectNotification;
KGC_EXPORT extern NSString *const GCKeyboardDidDisconnectNotification;

/* --- Key Codes (USB HID Usage Table Page 0x07) --- */

typedef CFIndex GCKeyCode;

KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyA;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyB;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyC;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyD;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyE;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyF;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyG;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyH;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyI;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyJ;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyK;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyL;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyM;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyN;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyO;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyP;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyQ;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyR;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyS;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyT;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyU;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyV;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyW;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyX;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyY;
KGC_EXPORT extern const GCKeyCode GCKeyCodeKeyZ;
KGC_EXPORT extern const GCKeyCode GCKeyCodeOne;
KGC_EXPORT extern const GCKeyCode GCKeyCodeTwo;
KGC_EXPORT extern const GCKeyCode GCKeyCodeThree;
KGC_EXPORT extern const GCKeyCode GCKeyCodeFour;
KGC_EXPORT extern const GCKeyCode GCKeyCodeFive;
KGC_EXPORT extern const GCKeyCode GCKeyCodeSix;
KGC_EXPORT extern const GCKeyCode GCKeyCodeSeven;
KGC_EXPORT extern const GCKeyCode GCKeyCodeEight;
KGC_EXPORT extern const GCKeyCode GCKeyCodeNine;
KGC_EXPORT extern const GCKeyCode GCKeyCodeZero;
KGC_EXPORT extern const GCKeyCode GCKeyCodeReturnOrEnter;
KGC_EXPORT extern const GCKeyCode GCKeyCodeEscape;
KGC_EXPORT extern const GCKeyCode GCKeyCodeDeleteOrBackspace;
KGC_EXPORT extern const GCKeyCode GCKeyCodeTab;
KGC_EXPORT extern const GCKeyCode GCKeyCodeSpacebar;
KGC_EXPORT extern const GCKeyCode GCKeyCodeRightArrow;
KGC_EXPORT extern const GCKeyCode GCKeyCodeLeftArrow;
KGC_EXPORT extern const GCKeyCode GCKeyCodeDownArrow;
KGC_EXPORT extern const GCKeyCode GCKeyCodeUpArrow;
KGC_EXPORT extern const GCKeyCode GCKeyCodeLeftControl;
KGC_EXPORT extern const GCKeyCode GCKeyCodeLeftShift;
KGC_EXPORT extern const GCKeyCode GCKeyCodeLeftAlt;
KGC_EXPORT extern const GCKeyCode GCKeyCodeLeftGUI;
KGC_EXPORT extern const GCKeyCode GCKeyCodeRightControl;
KGC_EXPORT extern const GCKeyCode GCKeyCodeRightShift;
KGC_EXPORT extern const GCKeyCode GCKeyCodeRightAlt;
KGC_EXPORT extern const GCKeyCode GCKeyCodeRightGUI;

/* --- GCDevice Protocol --- */

@class GCPhysicalInputProfile, GCControllerElement, GCControllerButtonInput, GCKeyboardInput, GCKeyboard;

typedef GCControllerButtonInput GCDeviceButtonInput;

@protocol GCDevice <NSObject>
@property (nonatomic, retain) dispatch_queue_t handlerQueue;
@property (nonatomic, readonly, copy) NSString *vendorName;
@property (nonatomic, readonly, copy) NSString *productCategory;
@property (nonatomic, readonly, retain) GCPhysicalInputProfile *physicalInputProfile;
@end

/* --- GCControllerElement & GCControllerButtonInput --- */

KGC_EXPORT
@interface GCControllerElement : NSObject
@property (nonatomic, readonly, assign) GCControllerElement *collection;
@property (nonatomic, readonly, getter=isAnalog) BOOL analog;
@property (nonatomic, copy) NSString *localizedName;
@property (nonatomic, copy) NSString *sfSymbolsName;
@property (nonatomic, readonly, copy) NSSet *aliases;
@end

typedef void (^GCControllerButtonValueChangedHandler)(GCControllerButtonInput *button, float value, BOOL pressed);
typedef void (^GCControllerButtonTouchedChangedHandler)(GCControllerButtonInput *button, float value, BOOL pressed, BOOL touched);

KGC_EXPORT
@interface GCControllerButtonInput : GCControllerElement
@property (nonatomic, copy) GCControllerButtonValueChangedHandler valueChangedHandler;
@property (nonatomic, copy) GCControllerButtonValueChangedHandler pressedChangedHandler;
@property (nonatomic, copy) GCControllerButtonTouchedChangedHandler touchedChangedHandler;
@property (nonatomic, readonly) float value;
@property (nonatomic, readonly, getter=isPressed) BOOL pressed;
@property (nonatomic, readonly, getter=isTouched) BOOL touched;
@end

/* --- GCPhysicalInputProfile & GCKeyboardInput --- */

KGC_EXPORT
@interface GCPhysicalInputProfile : NSObject
@property (nonatomic, readonly, assign) id<GCDevice> device;
@property (nonatomic, readonly) NSTimeInterval lastEventTimestamp;
@property (nonatomic, readonly, copy) NSDictionary *elements;
@property (nonatomic, readonly, copy) NSDictionary *buttons;
- (GCControllerElement *)objectForKeyedSubscript:(NSString *)key;
@end

typedef void (^GCKeyboardValueChangedHandler)(GCKeyboardInput *keyboard,
                                              GCControllerButtonInput *key,
                                              GCKeyCode keyCode,
                                              BOOL pressed);

KGC_EXPORT
@interface GCKeyboardInput : GCPhysicalInputProfile
@property (nonatomic, copy) GCKeyboardValueChangedHandler keyChangedHandler;
@property (nonatomic, readonly, getter=isAnyKeyPressed) BOOL anyKeyPressed;
- (GCControllerButtonInput *)buttonForKeyCode:(GCKeyCode)code;
@end

/* --- GCKeyboard --- */

KGC_EXPORT
@interface GCKeyboard : NSObject <GCDevice>
@property (nonatomic, readonly, retain) GCKeyboardInput *keyboardInput;
+ (GCKeyboard *)coalescedKeyboard;
@end

/* --- Kido Internal Thread-Safe HID Feed SPI (For Yozora / Input Layer) --- */

KGC_EXPORT void KidoGCKeyboardFeedKeyState(GCKeyCode keyCode, BOOL pressed);
KGC_EXPORT void KidoGCKeyboardResetForTesting(void);

#ifdef __cplusplus
}
#endif
#endif /* KIDO_GAMECONTROLLER_H */
