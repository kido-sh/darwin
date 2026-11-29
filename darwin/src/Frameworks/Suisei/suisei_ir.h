/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Suisei: Compact, versioned, diff-native Semantic UI IR for KidoDarwin
 * (shared across DE compositor, OS-level MCP server Mio, and AXUIElement).
 */
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SUISEI_WIRE_MAGIC 0x52495553u /* "SUIR" */
#define SUISEI_WIRE_VER 1u
#define SUISEI_TAG_MAX 64u
#define SUISEI_BASE36_MOD 1679616ULL /* 36^4 */
#define SUISEI_MAX_HISTORY 64u

typedef enum suisei_status {
    SUISEI_OK = 0,
    SUISEI_ERR_NOENT = -2,
    SUISEI_ERR_NOMEM = -12,
    SUISEI_ERR_INVAL = -22,
    SUISEI_ERR_STALE_TARGET = -104,
} suisei_status_t;

typedef enum suisei_role {
    SUISEI_ROLE_UNKNOWN = 0,
    SUISEI_ROLE_WINDOW = 1,
    SUISEI_ROLE_GROUP = 2,
    SUISEI_ROLE_TOOLBAR = 3,
    SUISEI_ROLE_MENUBAR = 4,
    SUISEI_ROLE_MENU = 5,
    SUISEI_ROLE_MENU_ITEM = 6,
    SUISEI_ROLE_BUTTON = 7,
    SUISEI_ROLE_CHECKBOX = 8,
    SUISEI_ROLE_RADIO = 9,
    SUISEI_ROLE_TEXT_FIELD = 10,
    SUISEI_ROLE_TEXT_AREA = 11,
    SUISEI_ROLE_LABEL = 12,
    SUISEI_ROLE_LIST = 13,
    SUISEI_ROLE_LIST_ITEM = 14,
    SUISEI_ROLE_TAB_GROUP = 15,
    SUISEI_ROLE_TAB = 16,
    SUISEI_ROLE_SCROLL = 17,
    SUISEI_ROLE_SLIDER = 18,
    SUISEI_ROLE_PROGRESS = 19,
    SUISEI_ROLE_IMAGE = 20,
    SUISEI_ROLE_CANVAS = 21,
    SUISEI_ROLE_ALERT = 22,
    SUISEI_ROLE_SHEET = 23,
    SUISEI_ROLE_POPOVER = 24,
    SUISEI_ROLE_DIALOG = 25,
    SUISEI_ROLE_STATUS = 26,
} suisei_role_t;

/* Semantic node state bitmask. */
#define SUISEI_ST_READY    (1u << 0)
#define SUISEI_ST_BUSY     (1u << 1)
#define SUISEI_ST_LOADING  (1u << 2)
#define SUISEI_ST_ERROR    (1u << 3)
#define SUISEI_ST_FOCUSED  (1u << 4)
#define SUISEI_ST_DISABLED (1u << 5)
#define SUISEI_ST_CHECKED  (1u << 6)
#define SUISEI_ST_SELECTED (1u << 7)
#define SUISEI_ST_EXPANDED (1u << 8)
#define SUISEI_ST_HIDDEN   (1u << 9)
#define SUISEI_ST_MODAL    (1u << 10)

/* Semantic node action capability bitmask. */
#define SUISEI_ACT_PRESS     (1u << 0)
#define SUISEI_ACT_FOCUS     (1u << 1)
#define SUISEI_ACT_SET_VALUE (1u << 2)
#define SUISEI_ACT_SCROLL    (1u << 3)
#define SUISEI_ACT_EXPAND    (1u << 4)
#define SUISEI_ACT_CLOSE     (1u << 5)
#define SUISEI_ACT_MENU      (1u << 6)
#define SUISEI_ACT_SELECT    (1u << 7)

typedef enum suisei_diff_op {
    SUISEI_OP_UPSERT = 1,
    SUISEI_OP_REMOVE = 2,
} suisei_diff_op_t;

typedef struct suisei_rect {
    int32_t x;
    int32_t y;
    int32_t w;
    int32_t h;
} suisei_rect_t;

/* Binary wire header for serialized Suisei IR diff (32 bytes, 8-byte aligned). */
typedef struct suisei_diff_hdr {
    uint32_t magic;
    uint16_t version;
    uint16_t flags;
    uint32_t op_count;
    uint32_t window_id;
    uint64_t since_rev;
    uint64_t rev;
} suisei_diff_hdr_t;

/* Binary wire record prefix per diff op (56 bytes + UTF-8 strings). */
typedef struct suisei_op_rec {
    uint8_t op;
    uint8_t role;
    uint16_t flags;
    uint32_t states;
    uint32_t actions;
    uint32_t reserved;
    uint64_t sem_id;
    uint64_t parent_id;
    suisei_rect_t bounds;
    uint16_t ident_len;
    uint16_t label_len;
    uint16_t value_len;
    uint16_t key_len;
} suisei_op_rec_t;

/* Deterministic 64-bit structural semantic ID hash from (role, ident_or_label, parent_path, key). */
uint64_t suisei_hash_id(uint32_t role,
                        const char *ident_or_label,
                        const char *parent_path,
                        const char *key);

/* Format #identifier or 4-char Base36 #xxxx tag (1-2 LLM tokens). */
void suisei_format_tag(uint64_t sem_id,
                       const char *explicit_ident,
                       uint32_t probe_step,
                       char out_tag[SUISEI_TAG_MAX]);

const char *suisei_role_name(uint32_t role);

#ifdef __cplusplus
}
#endif

#ifdef __OBJC__

#import <Foundation/Foundation.h>

@interface SuiseiNode : NSObject <NSCopying>
@property (nonatomic) uint64_t semID;
@property (nonatomic) uint64_t parentID;
@property (nonatomic) suisei_role_t role;
@property (nonatomic) uint32_t states;
@property (nonatomic) uint32_t actions;
@property (nonatomic) suisei_rect_t bounds;
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, copy) NSString *value;
@property (nonatomic, copy) NSString *key;
- (BOOL)isEqualToNode:(SuiseiNode *)other;
@end

@interface SuiseiDiffOp : NSObject
@property (nonatomic) suisei_diff_op_t op;
@property (nonatomic) uint64_t semID;
@property (nonatomic, retain) SuiseiNode *node;
@end

@interface SuiseiDiff : NSObject
@property (nonatomic) uint32_t windowID;
@property (nonatomic) uint64_t sinceRev;
@property (nonatomic) uint64_t rev;
@property (nonatomic, copy) NSArray *ops;
@end

@interface SuiseiDocument : NSObject
@property (nonatomic, copy, readonly) NSString *appID;
@property (nonatomic, readonly) uint32_t windowID;
@property (nonatomic, readonly) uint64_t rev;

- (instancetype)initWithAppID:(NSString *)appID windowID:(uint32_t)windowID;

/* Stage mutations, then call commitRevision to mint an incremental diff. */
- (uint64_t)upsertNodeWithParent:(uint64_t)parentID
                            role:(suisei_role_t)role
                      identifier:(NSString *)identifier
                           label:(NSString *)label
                           value:(NSString *)value
                             key:(NSString *)key
                          states:(uint32_t)states
                         actions:(uint32_t)actions
                          bounds:(suisei_rect_t)bounds;
- (BOOL)removeNode:(uint64_t)semID;
- (SuiseiDiff *)commitRevision;

- (SuiseiNode *)nodeForID:(uint64_t)semID;
- (NSArray *)allNodes;
- (NSString *)shortTagForID:(uint64_t)semID;
- (uint64_t)semIDForTag:(NSString *)tag;
- (suisei_status_t)validateActionTarget:(uint64_t)semID
                                 action:(uint32_t)action
                            expectedRev:(uint64_t)expectedRev;

- (SuiseiDiff *)diffSinceRev:(uint64_t)sinceRev;
- (BOOL)applyDiff:(SuiseiDiff *)diff;

/* Binary wire serialization for Yozora SEMANTIC frames. */
+ (NSData *)encodeDiff:(SuiseiDiff *)diff;
+ (SuiseiDiff *)decodeDiff:(NSData *)data;

/* Compact token-efficient YAML serializers for Mio OS-level MCP. */
- (NSString *)toMCPYAML;
- (NSString *)diffToMCPYAML:(SuiseiDiff *)diff;
@end

#endif
