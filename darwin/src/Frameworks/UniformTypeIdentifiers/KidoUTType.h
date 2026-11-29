/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room UniformTypeIdentifiers.framework (UTType ObjC ABI).
 */
#pragma once

#import <Foundation/Foundation.h>

#define KUT_EXPORT __attribute__((visibility("default")))
#ifdef KIDO_UTTYPE_IMPL
#define KUT_CONST
#else
#define KUT_CONST const
#endif

KUT_EXPORT
@interface UTType : NSObject <NSCopying> {
    NSString *_identifier;
    NSString *_preferredFilenameExtension;
    NSString *_preferredMIMEType;
    NSArray *_supertypes;
    BOOL _dynamic;
}
+ (instancetype)typeWithIdentifier:(NSString *)identifier;
+ (instancetype)typeWithFilenameExtension:(NSString *)filenameExtension;
+ (instancetype)typeWithFilenameExtension:(NSString *)filenameExtension conformingToType:(UTType *)supertype;
+ (instancetype)exportedTypeWithIdentifier:(NSString *)identifier;
+ (instancetype)exportedTypeWithIdentifier:(NSString *)identifier conformingToType:(UTType *)parentType;

@property (readonly, copy) NSString *identifier;
@property (readonly, copy) NSString *preferredFilenameExtension;
@property (readonly, copy) NSString *preferredMIMEType;
@property (readonly, getter=isDynamic) BOOL dynamic;
@property (readonly, getter=isDeclared) BOOL declared;

- (BOOL)conformsToType:(UTType *)type;
@end

KUT_EXPORT extern UTType *KUT_CONST UTTypeItem;
KUT_EXPORT extern UTType *KUT_CONST UTTypeContent;
KUT_EXPORT extern UTType *KUT_CONST UTTypeCompositeContent;
KUT_EXPORT extern UTType *KUT_CONST UTTypeData;
KUT_EXPORT extern UTType *KUT_CONST UTTypeDirectory;
KUT_EXPORT extern UTType *KUT_CONST UTTypeFolder;
KUT_EXPORT extern UTType *KUT_CONST UTTypeSymbolicLink;
KUT_EXPORT extern UTType *KUT_CONST UTTypeURL;
KUT_EXPORT extern UTType *KUT_CONST UTTypeFileURL;
KUT_EXPORT extern UTType *KUT_CONST UTTypeText;
KUT_EXPORT extern UTType *KUT_CONST UTTypePlainText;
KUT_EXPORT extern UTType *KUT_CONST UTTypeUTF8PlainText;
KUT_EXPORT extern UTType *KUT_CONST UTTypeUTF16PlainText;
KUT_EXPORT extern UTType *KUT_CONST UTTypeSourceCode;
KUT_EXPORT extern UTType *KUT_CONST UTTypeJSON;
KUT_EXPORT extern UTType *KUT_CONST UTTypeXML;
KUT_EXPORT extern UTType *KUT_CONST UTTypeHTML;
KUT_EXPORT extern UTType *KUT_CONST UTTypeImage;
KUT_EXPORT extern UTType *KUT_CONST UTTypePNG;
KUT_EXPORT extern UTType *KUT_CONST UTTypeJPEG;
KUT_EXPORT extern UTType *KUT_CONST UTTypeGIF;
KUT_EXPORT extern UTType *KUT_CONST UTTypeTIFF;
KUT_EXPORT extern UTType *KUT_CONST UTTypeHEIC;
KUT_EXPORT extern UTType *KUT_CONST UTTypeHEIF;
KUT_EXPORT extern UTType *KUT_CONST UTTypeWebP;
KUT_EXPORT extern UTType *KUT_CONST UTTypeSVG;
KUT_EXPORT extern UTType *KUT_CONST UTTypePDF;
KUT_EXPORT extern UTType *KUT_CONST UTTypeArchive;
KUT_EXPORT extern UTType *KUT_CONST UTTypeZIP;
KUT_EXPORT extern UTType *KUT_CONST UTTypeGZIP;
KUT_EXPORT extern UTType *KUT_CONST UTTypeExecutable;
KUT_EXPORT extern UTType *KUT_CONST UTTypeUnixExecutable;
KUT_EXPORT extern UTType *KUT_CONST UTTypeApplication;
KUT_EXPORT extern UTType *KUT_CONST UTTypeApplicationBundle;
KUT_EXPORT extern UTType *KUT_CONST UTTypeShellScript;
KUT_EXPORT extern UTType *KUT_CONST UTTypeLog;
