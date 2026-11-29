/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Hardened clean-room binary NIBArchive ("NIBArchive") decoder and NSCoder
 * subclass for AppKit NSNib / NSStoryboard / NSApplicationMain.
 */
#pragma once

#import "KidoAppKitInternal.h"

typedef struct kido_nib_stats {
    uint32_t formatVersion;
    uint32_t coderVersion;
    uint32_t objectCount;
    uint32_t keyCount;
    uint32_t valueCount;
    uint32_t classCount;
} kido_nib_stats_t;

/* Internal-only non-retaining wrapper for self entries in NSViewController external object tables. */
@interface KidoAKWeakExternalBox : NSObject
@property (nonatomic, assign) id target;
+ (instancetype)boxWithTarget:(id)target;
@end

@interface KidoAKNibDecoder : NSObject

/* Validate a raw NIBArchive buffer without instantiating any ObjC objects. */
+ (BOOL)validateArchiveData:(NSData *)data
                   outStats:(kido_nib_stats_t *)outStats
                      error:(NSError **)errorOut;

/* Instantiate a NIBArchive binary blob with File's Owner and external placeholders. */
+ (BOOL)instantiateArchiveData:(NSData *)data
                         owner:(id)owner
               externalObjects:(NSDictionary *)externalObjects
               topLevelObjects:(NSArray **)outTopLevelObjects
                         error:(NSError **)errorOut;

/* Resolve a .nib file or .nib directory (keyedobjects.nib / keyedobjects-110000.nib) to raw NSData. */
+ (NSData *)loadNibDataAtPath:(NSString *)nibPath;

@end
