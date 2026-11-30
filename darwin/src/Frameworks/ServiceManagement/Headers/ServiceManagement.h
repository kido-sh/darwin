/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room ServiceManagement.framework public Objective-C interface
 * (SMAppService API).
 */
#pragma once
#ifndef KIDO_SERVICE_MANAGEMENT_H
#define KIDO_SERVICE_MANAGEMENT_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#define SM_EXPORT __attribute__((visibility("default")))

SM_EXPORT extern NSErrorDomain const SMAppServiceErrorDomain;

typedef NS_ENUM(NSInteger, SMAppServiceStatus) {
    SMAppServiceStatusNotRegistered = 0,
    SMAppServiceStatusEnabled = 1,
    SMAppServiceStatusRequiresApproval = 2,
    SMAppServiceStatusNotFound = 3,
};

SM_EXPORT
@interface SMAppService : NSObject

+ (SMAppService *)mainAppService;
+ (SMAppService *)loginItemServiceWithIdentifier:(NSString *)identifier;
+ (SMAppService *)agentServiceWithPlistName:(NSString *)plistName;
+ (SMAppService *)daemonServiceWithPlistName:(NSString *)plistName;
+ (void)openSystemSettingsLoginItems;

@property (nonatomic, readonly) SMAppServiceStatus status;

- (BOOL)registerAndReturnError:(NSError * _Nullable * _Nullable)outError;
- (BOOL)unregisterAndReturnError:(NSError * _Nullable * _Nullable)outError;
- (void)unregisterWithCompletionHandler:(void (^)(NSError * _Nullable error))handler;

@end

NS_ASSUME_NONNULL_END

#endif /* KIDO_SERVICE_MANAGEMENT_H */
