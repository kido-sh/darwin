/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "suisei_ir.h"

#include <stdio.h>
#include <string.h>

#if __has_feature(objc_arc)
#define SS_RETAIN(x) (x)
#define SS_RELEASE(x) ((void)(x))
#define SS_AUTORELEASE(x) (x)
#define SS_SUPER_DEALLOC() do {} while (0)
#else
#define SS_RETAIN(x) [(x) retain]
#define SS_RELEASE(x) [(x) release]
#define SS_AUTORELEASE(x) [(x) autorelease]
#define SS_SUPER_DEALLOC() [super dealloc]
#endif

static const uint64_t kFnvOffset64 = 14695981039346656037ULL;
static const uint64_t kFnvPrime64  = 1099511628211ULL;

static uint64_t fnv_mix_bytes(uint64_t h, const void *data, size_t len)
{
    const uint8_t *p = (const uint8_t *)data;
    for (size_t i = 0; i < len; i++) {
        h ^= (uint64_t)p[i];
        h *= kFnvPrime64;
    }
    return h;
}

static uint64_t fnv_mix_str(uint64_t h, const char *s)
{
    uint8_t sep = 0x1Fu;
    if (s && s[0])
        h = fnv_mix_bytes(h, s, strlen(s));
    return fnv_mix_bytes(h, &sep, 1);
}

uint64_t
suisei_hash_id(uint32_t role,
               const char *ident_or_label,
               const char *parent_path,
               const char *key)
{
    uint64_t h = kFnvOffset64;
    h = fnv_mix_bytes(h, &role, sizeof(role));
    h = fnv_mix_str(h, ident_or_label);
    h = fnv_mix_str(h, parent_path);
    h = fnv_mix_str(h, key);
    /* Final avalanche mix (SplitMix64) for uniform 4-char Base36 distribution. */
    h ^= h >> 30;
    h *= 0xBF58476D1CE4E5B9ULL;
    h ^= h >> 27;
    h *= 0x94D049BB133111EBULL;
    h ^= h >> 31;
    return h ? h : 1ULL;
}

static bool is_safe_ident_char(char c)
{
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
           (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '.';
}

void
suisei_format_tag(uint64_t sem_id,
                  const char *explicit_ident,
                  uint32_t probe_step,
                  char out_tag[SUISEI_TAG_MAX])
{
    static const char kB36[37] = "0123456789abcdefghijklmnopqrstuvwxyz";
    if (!out_tag)
        return;

    if (explicit_ident && explicit_ident[0] && probe_step == 0) {
        size_t pos = 0;
        out_tag[pos++] = '#';
        for (size_t i = 0; explicit_ident[i] && pos + 1 < SUISEI_TAG_MAX; i++) {
            char c = explicit_ident[i];
            out_tag[pos++] = is_safe_ident_char(c) ? c : '_';
        }
        out_tag[pos] = '\0';
        return;
    }

    uint64_t bucket = (sem_id + (uint64_t)probe_step * 7919ULL) % SUISEI_BASE36_MOD;
    out_tag[0] = '#';
    out_tag[4] = kB36[bucket % 36ULL]; bucket /= 36ULL;
    out_tag[3] = kB36[bucket % 36ULL]; bucket /= 36ULL;
    out_tag[2] = kB36[bucket % 36ULL]; bucket /= 36ULL;
    out_tag[1] = kB36[bucket % 36ULL];
    out_tag[5] = '\0';
}

const char *
suisei_role_name(uint32_t role)
{
    switch ((suisei_role_t)role) {
    case SUISEI_ROLE_WINDOW:     return "window";
    case SUISEI_ROLE_GROUP:      return "group";
    case SUISEI_ROLE_TOOLBAR:    return "toolbar";
    case SUISEI_ROLE_MENUBAR:    return "menubar";
    case SUISEI_ROLE_MENU:       return "menu";
    case SUISEI_ROLE_MENU_ITEM:  return "menuitem";
    case SUISEI_ROLE_BUTTON:     return "button";
    case SUISEI_ROLE_CHECKBOX:   return "checkbox";
    case SUISEI_ROLE_RADIO:      return "radio";
    case SUISEI_ROLE_TEXT_FIELD: return "textfield";
    case SUISEI_ROLE_TEXT_AREA:  return "textarea";
    case SUISEI_ROLE_LABEL:      return "label";
    case SUISEI_ROLE_LIST:       return "list";
    case SUISEI_ROLE_LIST_ITEM:  return "listitem";
    case SUISEI_ROLE_TAB_GROUP:  return "tabgroup";
    case SUISEI_ROLE_TAB:        return "tab";
    case SUISEI_ROLE_SCROLL:     return "scroll";
    case SUISEI_ROLE_SLIDER:     return "slider";
    case SUISEI_ROLE_PROGRESS:   return "progress";
    case SUISEI_ROLE_IMAGE:      return "image";
    case SUISEI_ROLE_CANVAS:     return "canvas";
    case SUISEI_ROLE_ALERT:      return "alert";
    case SUISEI_ROLE_SHEET:      return "sheet";
    case SUISEI_ROLE_POPOVER:    return "popover";
    case SUISEI_ROLE_DIALOG:     return "dialog";
    case SUISEI_ROLE_STATUS:     return "status";
    default:                     return "unknown";
    }
}

static BOOL str_eq_or_nil(NSString *a, NSString *b)
{
    if (a == b) return YES;
    if (!a || !b) return (a.length == 0 && b.length == 0);
    return [a isEqualToString:b];
}

@implementation SuiseiNode

- (void)dealloc
{
    SS_RELEASE(_identifier);
    SS_RELEASE(_label);
    SS_RELEASE(_value);
    SS_RELEASE(_key);
    SS_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    SuiseiNode *c = [[SuiseiNode allocWithZone:zone] init];
    c.semID = _semID;
    c.parentID = _parentID;
    c.role = _role;
    c.states = _states;
    c.actions = _actions;
    c.bounds = _bounds;
    c.identifier = _identifier;
    c.label = _label;
    c.value = _value;
    c.key = _key;
    return c;
}

- (BOOL)isEqualToNode:(SuiseiNode *)o
{
    if (!o) return NO;
    return _semID == o->_semID &&
           _parentID == o->_parentID &&
           _role == o->_role &&
           _states == o->_states &&
           _actions == o->_actions &&
           _bounds.x == o->_bounds.x &&
           _bounds.y == o->_bounds.y &&
           _bounds.w == o->_bounds.w &&
           _bounds.h == o->_bounds.h &&
           str_eq_or_nil(_identifier, o->_identifier) &&
           str_eq_or_nil(_label, o->_label) &&
           str_eq_or_nil(_value, o->_value) &&
           str_eq_or_nil(_key, o->_key);
}

@end

@implementation SuiseiDiffOp
- (void)dealloc
{
    SS_RELEASE(_node);
    SS_SUPER_DEALLOC();
}
@end

@implementation SuiseiDiff
- (void)dealloc
{
    SS_RELEASE(_ops);
    SS_SUPER_DEALLOC();
}
@end

@interface SuiseiDocument () {
    NSString *_appID;
    uint32_t _windowID;
    uint64_t _rev;
    NSMutableDictionary *_liveNodes;       /* @(semID) -> SuiseiNode */
    NSMutableArray *_liveOrder;            /* [@(semID), ...] */
    NSMutableDictionary *_committedNodes;  /* snapshot at _rev */
    NSMutableDictionary *_historyByRev;    /* @(rev) -> NSDictionary snapshot */
    NSMutableArray *_historyOrder;
    NSMutableDictionary *_tagCache;        /* @(semID) -> NSString "#..." */
}
@end

@implementation SuiseiDocument

@synthesize appID = _appID;
@synthesize windowID = _windowID;
@synthesize rev = _rev;

- (instancetype)initWithAppID:(NSString *)appID windowID:(uint32_t)windowID
{
    self = [super init];
    if (self) {
        _appID = [appID.length > 0 ? appID : @"sh.kido.app" copy];
        _windowID = windowID;
        _rev = 0;
        _liveNodes = [[NSMutableDictionary alloc] init];
        _liveOrder = [[NSMutableArray alloc] init];
        _committedNodes = [[NSMutableDictionary alloc] init];
        _historyByRev = [[NSMutableDictionary alloc] init];
        _historyOrder = [[NSMutableArray alloc] init];
        _tagCache = [[NSMutableDictionary alloc] init];
    }
    return self;
}

- (void)dealloc
{
    SS_RELEASE(_appID);
    SS_RELEASE(_liveNodes);
    SS_RELEASE(_liveOrder);
    SS_RELEASE(_committedNodes);
    SS_RELEASE(_historyByRev);
    SS_RELEASE(_historyOrder);
    SS_RELEASE(_tagCache);
    SS_SUPER_DEALLOC();
}

- (NSString *)parentPathForID:(uint64_t)parentID
{
    if (parentID == 0)
        return @"/";
    NSMutableArray *parts = [NSMutableArray array];
    uint64_t cur = parentID;
    uint32_t depth = 0;
    while (cur != 0 && depth < 32u) {
        SuiseiNode *n = _liveNodes[@(cur)];
        if (!n)
            break;
        NSString *seg = n.identifier.length > 0 ? n.identifier :
                        (n.label.length > 0 ? n.label : @(suisei_role_name(n.role)));
        [parts insertObject:[NSString stringWithFormat:@"%s:%@", suisei_role_name(n.role), seg] atIndex:0];
        cur = n.parentID;
        depth++;
    }
    return [NSString stringWithFormat:@"/%@", [parts componentsJoinedByString:@"/"]];
}

- (void)rebuildTagCache
{
    [_tagCache removeAllObjects];
    NSMutableSet *used = [NSMutableSet set];
    for (NSNumber *k in _liveOrder) {
        SuiseiNode *n = _liveNodes[k];
        if (!n)
            continue;
        char buf[SUISEI_TAG_MAX];
        const char *ident = n.identifier.length > 0 ? n.identifier.UTF8String : NULL;
        for (uint32_t step = 0; step < 64u; step++) {
            suisei_format_tag(n.semID, ident, step, buf);
            NSString *tag = [NSString stringWithUTF8String:buf];
            if (![used containsObject:tag]) {
                [used addObject:tag];
                _tagCache[k] = tag;
                break;
            }
        }
    }
}

- (uint64_t)upsertNodeWithParent:(uint64_t)parentID
                            role:(suisei_role_t)role
                      identifier:(NSString *)identifier
                           label:(NSString *)label
                           value:(NSString *)value
                             key:(NSString *)key
                          states:(uint32_t)states
                         actions:(uint32_t)actions
                          bounds:(suisei_rect_t)bounds
{
    NSString *idOrLabel = identifier.length > 0 ? identifier : (label ?: @"");
    NSString *ppath = [self parentPathForID:parentID];
    uint64_t sid = suisei_hash_id((uint32_t)role,
                                  idOrLabel.UTF8String,
                                  ppath.UTF8String,
                                  key.length > 0 ? key.UTF8String : NULL);

    SuiseiNode *node = SS_AUTORELEASE([[SuiseiNode alloc] init]);
    node.semID = sid;
    node.parentID = parentID;
    node.role = role;
    node.states = states;
    node.actions = actions;
    node.bounds = bounds;
    node.identifier = identifier;
    node.label = label;
    node.value = value;
    node.key = key;

    NSNumber *k = @(sid);
    if (!_liveNodes[k])
        [_liveOrder addObject:k];
    _liveNodes[k] = node;
    [self rebuildTagCache];
    return sid;
}

- (BOOL)removeNode:(uint64_t)semID
{
    NSNumber *k = @(semID);
    if (!_liveNodes[k])
        return NO;
    [_liveNodes removeObjectForKey:k];
    [_liveOrder removeObject:k];
    [self rebuildTagCache];
    return YES;
}

- (SuiseiDiff *)computeDiffFrom:(NSDictionary *)baseNodes to:(NSDictionary *)targetNodes sinceRev:(uint64_t)sinceRev rev:(uint64_t)rev
{
    NSMutableArray *ops = [NSMutableArray array];

    /* Upserts in deterministic order. */
    for (NSNumber *k in _liveOrder) {
        SuiseiNode *cur = targetNodes[k];
        if (!cur)
            continue;
        SuiseiNode *prev = baseNodes[k];
        if (!prev || ![cur isEqualToNode:prev]) {
            SuiseiDiffOp *op = SS_AUTORELEASE([[SuiseiDiffOp alloc] init]);
            op.op = SUISEI_OP_UPSERT;
            op.semID = cur.semID;
            op.node = SS_AUTORELEASE([cur copy]);
            [ops addObject:op];
        }
    }

    /* Removals. */
    NSArray *baseKeys = [[baseNodes allKeys] sortedArrayUsingSelector:@selector(compare:)];
    for (NSNumber *k in baseKeys) {
        if (!targetNodes[k]) {
            SuiseiDiffOp *op = SS_AUTORELEASE([[SuiseiDiffOp alloc] init]);
            op.op = SUISEI_OP_REMOVE;
            op.semID = k.unsignedLongLongValue;
            [ops addObject:op];
        }
    }

    SuiseiDiff *diff = SS_AUTORELEASE([[SuiseiDiff alloc] init]);
    diff.windowID = _windowID;
    diff.sinceRev = sinceRev;
    diff.rev = rev;
    diff.ops = ops;
    return diff;
}

- (NSDictionary *)snapshotCopyOf:(NSDictionary *)src
{
    NSMutableDictionary *snap = [NSMutableDictionary dictionaryWithCapacity:src.count];
    for (NSNumber *k in src) {
        SuiseiNode *n = src[k];
        snap[k] = SS_AUTORELEASE([n copy]);
    }
    return snap;
}

- (SuiseiDiff *)commitRevision
{
    uint64_t prevRev = _rev;
    _rev++;
    SuiseiDiff *diff = [self computeDiffFrom:_committedNodes to:_liveNodes sinceRev:prevRev rev:_rev];

    [_committedNodes removeAllObjects];
    NSDictionary *snap = [self snapshotCopyOf:_liveNodes];
    [_committedNodes addEntriesFromDictionary:snap];

    NSNumber *rk = @(_rev);
    _historyByRev[rk] = snap;
    [_historyOrder addObject:rk];
    while (_historyOrder.count > SUISEI_MAX_HISTORY) {
        NSNumber *oldest = _historyOrder[0];
        [_historyOrder removeObjectAtIndex:0];
        [_historyByRev removeObjectForKey:oldest];
    }
    return diff;
}

- (SuiseiDiff *)diffSinceRev:(uint64_t)sinceRev
{
    if (sinceRev == _rev) {
        SuiseiDiff *empty = SS_AUTORELEASE([[SuiseiDiff alloc] init]);
        empty.windowID = _windowID;
        empty.sinceRev = sinceRev;
        empty.rev = _rev;
        empty.ops = [NSArray array];
        return empty;
    }
    NSDictionary *base = (sinceRev > 0) ? _historyByRev[@(sinceRev)] : nil;
    uint64_t effSince = base ? sinceRev : 0ULL;
    return [self computeDiffFrom:(base ?: [NSDictionary dictionary]) to:_committedNodes sinceRev:effSince rev:_rev];
}

- (BOOL)applyDiff:(SuiseiDiff *)diff
{
    if (!diff)
        return NO;
    if (diff.sinceRev == 0) {
        [_liveNodes removeAllObjects];
        [_liveOrder removeAllObjects];
    } else if (diff.sinceRev != _rev) {
        return NO;
    }

    for (SuiseiDiffOp *op in diff.ops) {
        NSNumber *k = @(op.semID);
        if (op.op == SUISEI_OP_UPSERT && op.node) {
            if (!_liveNodes[k])
                [_liveOrder addObject:k];
            _liveNodes[k] = SS_AUTORELEASE([op.node copy]);
        } else if (op.op == SUISEI_OP_REMOVE) {
            [_liveNodes removeObjectForKey:k];
            [_liveOrder removeObject:k];
        }
    }

    _rev = diff.rev;
    [_committedNodes removeAllObjects];
    NSDictionary *snap = [self snapshotCopyOf:_liveNodes];
    [_committedNodes addEntriesFromDictionary:snap];
    NSNumber *rk = @(_rev);
    _historyByRev[rk] = snap;
    [_historyOrder addObject:rk];
    while (_historyOrder.count > SUISEI_MAX_HISTORY) {
        NSNumber *oldest = _historyOrder[0];
        [_historyOrder removeObjectAtIndex:0];
        [_historyByRev removeObjectForKey:oldest];
    }
    [self rebuildTagCache];
    return YES;
}

- (SuiseiNode *)nodeForID:(uint64_t)semID { return _liveNodes[@(semID)]; }

- (NSArray *)allNodes
{
    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:_liveOrder.count];
    for (NSNumber *k in _liveOrder) {
        SuiseiNode *n = _liveNodes[k];
        if (n) [arr addObject:n];
    }
    return arr;
}

- (NSString *)shortTagForID:(uint64_t)semID
{
    NSString *tag = _tagCache[@(semID)];
    if (tag)
        return tag;
    char buf[SUISEI_TAG_MAX];
    suisei_format_tag(semID, NULL, 0u, buf);
    return [NSString stringWithUTF8String:buf];
}

- (uint64_t)semIDForTag:(NSString *)tag
{
    if (tag.length == 0)
        return 0ULL;
    for (NSNumber *k in _liveOrder) {
        NSString *t = _tagCache[k];
        if (t && [t isEqualToString:tag])
            return k.unsignedLongLongValue;
    }
    return 0ULL;
}

- (suisei_status_t)validateActionTarget:(uint64_t)semID
                                 action:(uint32_t)action
                            expectedRev:(uint64_t)expectedRev
{
    SuiseiNode *n = _liveNodes[@(semID)];
    if (!n)
        return SUISEI_ERR_STALE_TARGET;
    if (expectedRev != 0 && expectedRev != _rev && (n.states & SUISEI_ST_DISABLED))
        return SUISEI_ERR_STALE_TARGET;
    if ((n.states & SUISEI_ST_DISABLED) != 0)
        return SUISEI_ERR_INVAL;
    if (action != 0 && (n.actions & action) == 0)
        return SUISEI_ERR_INVAL;
    return SUISEI_OK;
}

+ (NSData *)encodeDiff:(SuiseiDiff *)diff
{
    if (!diff)
        return nil;
    suisei_diff_hdr_t hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.magic = SUISEI_WIRE_MAGIC;
    hdr.version = SUISEI_WIRE_VER;
    hdr.op_count = (uint32_t)diff.ops.count;
    hdr.window_id = diff.windowID;
    hdr.since_rev = diff.sinceRev;
    hdr.rev = diff.rev;

    NSMutableData *out = [NSMutableData dataWithBytes:&hdr length:sizeof(hdr)];
    for (SuiseiDiffOp *op in diff.ops) {
        suisei_op_rec_t rec;
        memset(&rec, 0, sizeof(rec));
        rec.op = (uint8_t)op.op;
        rec.sem_id = op.semID;
        NSData *idData = nil, *lbData = nil, *vlData = nil, *kyData = nil;
        if (op.op == SUISEI_OP_UPSERT && op.node) {
            SuiseiNode *n = op.node;
            rec.role = (uint8_t)n.role;
            rec.states = n.states;
            rec.actions = n.actions;
            rec.sem_id = n.semID;
            rec.parent_id = n.parentID;
            rec.bounds = n.bounds;
            idData = n.identifier ? [n.identifier dataUsingEncoding:NSUTF8StringEncoding] : nil;
            lbData = n.label ? [n.label dataUsingEncoding:NSUTF8StringEncoding] : nil;
            vlData = n.value ? [n.value dataUsingEncoding:NSUTF8StringEncoding] : nil;
            kyData = n.key ? [n.key dataUsingEncoding:NSUTF8StringEncoding] : nil;
            rec.ident_len = (uint16_t)(idData.length > UINT16_MAX ? UINT16_MAX : idData.length);
            rec.label_len = (uint16_t)(lbData.length > UINT16_MAX ? UINT16_MAX : lbData.length);
            rec.value_len = (uint16_t)(vlData.length > UINT16_MAX ? UINT16_MAX : vlData.length);
            rec.key_len = (uint16_t)(kyData.length > UINT16_MAX ? UINT16_MAX : kyData.length);
        }
        [out appendBytes:&rec length:sizeof(rec)];
        if (rec.ident_len > 0) [out appendBytes:idData.bytes length:rec.ident_len];
        if (rec.label_len > 0) [out appendBytes:lbData.bytes length:rec.label_len];
        if (rec.value_len > 0) [out appendBytes:vlData.bytes length:rec.value_len];
        if (rec.key_len > 0)   [out appendBytes:kyData.bytes length:rec.key_len];
    }
    return out;
}

+ (SuiseiDiff *)decodeDiff:(NSData *)data
{
    if (!data || data.length < sizeof(suisei_diff_hdr_t))
        return nil;
    const uint8_t *base = (const uint8_t *)data.bytes;
    size_t len = data.length;
    size_t pos = 0;

    suisei_diff_hdr_t hdr;
    memcpy(&hdr, base, sizeof(hdr));
    pos += sizeof(hdr);
    if (hdr.magic != SUISEI_WIRE_MAGIC || hdr.version != SUISEI_WIRE_VER || hdr.op_count > 65536u)
        return nil;

    NSMutableArray *ops = [NSMutableArray arrayWithCapacity:hdr.op_count];
    for (uint32_t i = 0; i < hdr.op_count; i++) {
        if (len - pos < sizeof(suisei_op_rec_t))
            return nil;
        suisei_op_rec_t rec;
        memcpy(&rec, base + pos, sizeof(rec));
        pos += sizeof(rec);

        size_t strTotal = (size_t)rec.ident_len + rec.label_len + rec.value_len + rec.key_len;
        if (len - pos < strTotal)
            return nil;

        SuiseiDiffOp *op = SS_AUTORELEASE([[SuiseiDiffOp alloc] init]);
        op.op = (suisei_diff_op_t)rec.op;
        op.semID = rec.sem_id;
        if (rec.op == SUISEI_OP_UPSERT) {
            SuiseiNode *n = SS_AUTORELEASE([[SuiseiNode alloc] init]);
            n.semID = rec.sem_id;
            n.parentID = rec.parent_id;
            n.role = (suisei_role_t)rec.role;
            n.states = rec.states;
            n.actions = rec.actions;
            n.bounds = rec.bounds;
            if (rec.ident_len > 0) {
                n.identifier = SS_AUTORELEASE([[NSString alloc] initWithBytes:base + pos
                                                                       length:rec.ident_len
                                                                     encoding:NSUTF8StringEncoding]);
                pos += rec.ident_len;
            }
            if (rec.label_len > 0) {
                n.label = SS_AUTORELEASE([[NSString alloc] initWithBytes:base + pos
                                                                  length:rec.label_len
                                                                encoding:NSUTF8StringEncoding]);
                pos += rec.label_len;
            }
            if (rec.value_len > 0) {
                n.value = SS_AUTORELEASE([[NSString alloc] initWithBytes:base + pos
                                                                  length:rec.value_len
                                                                encoding:NSUTF8StringEncoding]);
                pos += rec.value_len;
            }
            if (rec.key_len > 0) {
                n.key = SS_AUTORELEASE([[NSString alloc] initWithBytes:base + pos
                                                                length:rec.key_len
                                                              encoding:NSUTF8StringEncoding]);
                pos += rec.key_len;
            }
            op.node = n;
        } else {
            pos += strTotal;
        }
        [ops addObject:op];
    }

    SuiseiDiff *diff = SS_AUTORELEASE([[SuiseiDiff alloc] init]);
    diff.windowID = hdr.window_id;
    diff.sinceRev = hdr.since_rev;
    diff.rev = hdr.rev;
    diff.ops = ops;
    return diff;
}

static NSString *format_states(uint32_t st)
{
    NSMutableArray *parts = [NSMutableArray array];
    if (st & SUISEI_ST_READY)    [parts addObject:@"ready"];
    if (st & SUISEI_ST_BUSY)     [parts addObject:@"busy"];
    if (st & SUISEI_ST_LOADING)  [parts addObject:@"loading"];
    if (st & SUISEI_ST_ERROR)    [parts addObject:@"error"];
    if (st & SUISEI_ST_FOCUSED)  [parts addObject:@"focused"];
    if (st & SUISEI_ST_DISABLED) [parts addObject:@"disabled"];
    if (st & SUISEI_ST_CHECKED)  [parts addObject:@"checked"];
    if (st & SUISEI_ST_SELECTED) [parts addObject:@"selected"];
    if (st & SUISEI_ST_EXPANDED) [parts addObject:@"expanded"];
    if (st & SUISEI_ST_HIDDEN)   [parts addObject:@"hidden"];
    if (st & SUISEI_ST_MODAL)    [parts addObject:@"modal"];
    return [parts componentsJoinedByString:@","];
}

static NSString *format_actions(uint32_t act)
{
    NSMutableArray *parts = [NSMutableArray array];
    if (act & SUISEI_ACT_PRESS)     [parts addObject:@"press"];
    if (act & SUISEI_ACT_FOCUS)     [parts addObject:@"focus"];
    if (act & SUISEI_ACT_SET_VALUE) [parts addObject:@"set_value"];
    if (act & SUISEI_ACT_SCROLL)    [parts addObject:@"scroll"];
    if (act & SUISEI_ACT_EXPAND)    [parts addObject:@"expand"];
    if (act & SUISEI_ACT_CLOSE)     [parts addObject:@"close"];
    if (act & SUISEI_ACT_MENU)      [parts addObject:@"menu"];
    if (act & SUISEI_ACT_SELECT)    [parts addObject:@"select"];
    return [parts componentsJoinedByString:@","];
}

static NSString *escape_yaml_str(NSString *s)
{
    if (!s) return @"";
    NSString *r = [s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    r = [r stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
    r = [r stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
    return r;
}

- (void)appendNodeYAML:(SuiseiNode *)n depth:(NSUInteger)depth to:(NSMutableString *)out
{
    for (NSUInteger i = 0; i < depth; i++)
        [out appendString:@"  "];
    NSString *tag = [self shortTagForID:n.semID];
    [out appendFormat:@"- %s %@", suisei_role_name(n.role), tag];
    if (n.label.length > 0)
        [out appendFormat:@" \"%@\"", escape_yaml_str(n.label)];
    NSString *st = format_states(n.states);
    if (st.length > 0)
        [out appendFormat:@" [%@]", st];
    if (n.value.length > 0)
        [out appendFormat:@" val=\"%@\"", escape_yaml_str(n.value)];
    NSString *ac = format_actions(n.actions);
    if (ac.length > 0)
        [out appendFormat:@" {%@}", ac];
    [out appendFormat:@" (%d,%d,%d,%d)\n", n.bounds.x, n.bounds.y, n.bounds.w, n.bounds.h];

    for (NSNumber *k in _liveOrder) {
        SuiseiNode *child = _liveNodes[k];
        if (child && child.parentID == n.semID && depth < 16u)
            [self appendNodeYAML:child depth:depth + 1u to:out];
    }
}

- (NSString *)toMCPYAML
{
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"rev: %llu\napp: %@\nwin: %u\ntree:\n",
                      (unsigned long long)_rev, _appID, _windowID];
    for (NSNumber *k in _liveOrder) {
        SuiseiNode *n = _liveNodes[k];
        if (n && (n.parentID == 0 || !_liveNodes[@(n.parentID)]))
            [self appendNodeYAML:n depth:1u to:out];
    }
    return out;
}

- (NSString *)diffToMCPYAML:(SuiseiDiff *)diff
{
    if (!diff)
        return @"";
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"since_rev: %llu\nrev: %llu\napp: %@\nwin: %u\nops:\n",
                      (unsigned long long)diff.sinceRev,
                      (unsigned long long)diff.rev,
                      _appID,
                      diff.windowID];
    for (SuiseiDiffOp *op in diff.ops) {
        NSString *tag = [self shortTagForID:op.semID];
        if (op.op == SUISEI_OP_REMOVE) {
            [out appendFormat:@"  - remove %@\n", tag];
        } else if (op.op == SUISEI_OP_UPSERT && op.node) {
            SuiseiNode *n = op.node;
            [out appendFormat:@"  - upsert %@ %s", tag, suisei_role_name(n.role)];
            if (n.label.length > 0)
                [out appendFormat:@" \"%@\"", escape_yaml_str(n.label)];
            NSString *st = format_states(n.states);
            if (st.length > 0)
                [out appendFormat:@" [%@]", st];
            if (n.value.length > 0)
                [out appendFormat:@" val=\"%@\"", escape_yaml_str(n.value)];
            [out appendString:@"\n"];
        }
    }
    return out;
}

@end
