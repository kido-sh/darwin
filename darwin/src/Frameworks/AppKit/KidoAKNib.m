/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Hardened clean-room binary NIBArchive decoder (strict bounds checks, varint
 * validation, depth/count caps, cycle-safe object graph instantiation).
 */
#import "KidoAKNib.h"

#include <ctype.h>
#include <float.h>
#include <math.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {
    kNibHeaderSize     = 50u,
    kNibMaxArchiveLen  = 64u * 1024u * 1024u,
    kNibMaxObjects     = 65536u,
    kNibMaxKeys        = 65536u,
    kNibMaxValues      = 262144u,
    kNibMaxClasses     = 16384u,
    kNibMaxExtras      = 64u,
    kNibMaxBytesLen    = 16u * 1024u * 1024u,
    kNibMaxDepth       = 64u,
    kNibMaxVarintLen   = 5u,
    kNibMaxValueBudget = 2097152u,
};

enum {
    kNibValInt8   = 0u,
    kNibValInt16  = 1u,
    kNibValInt32  = 2u,
    kNibValInt64  = 3u,
    kNibValFalse  = 4u,
    kNibValTrue   = 5u,
    kNibValFloat  = 6u,
    kNibValDouble = 7u,
    kNibValBytes  = 8u,
    kNibValNil    = 9u,
    kNibValObjRef = 10u,
};

typedef struct nib_obj_rec {
    uint32_t classIdx;
    uint32_t valStart;
    uint32_t valCount;
} nib_obj_rec_t;

typedef struct nib_val_rec {
    uint32_t keyIdx;
    uint8_t type;
    union {
        int64_t i64;
        double f64;
        uint32_t objRef;
        struct {
            uint32_t off;
            uint32_t len;
        } bytes;
    } u;
} nib_val_rec_t;

typedef struct nib_str_rec {
    uint32_t off;
    uint32_t len;
} nib_str_rec_t;

typedef struct nib_parsed {
    const uint8_t *buf;
    size_t len;
    kido_nib_stats_t stats;
    nib_obj_rec_t *objs;
    nib_str_rec_t *keys;
    nib_val_rec_t *vals;
    nib_str_rec_t *classes;
} nib_parsed_t;

static void nib_parsed_free(nib_parsed_t *p)
{
    if (!p) return;
    free(p->objs);
    free(p->keys);
    free(p->vals);
    free(p->classes);
    memset(p, 0, sizeof(*p));
}

static BOOL nib_read_u32_le(const uint8_t *buf, size_t len, size_t *off, uint32_t *outVal)
{
    if (!off || *off > len || 4u > len - *off)
        return NO;
    const uint8_t *p = buf + *off;
    *outVal = (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
    *off += 4u;
    return YES;
}

static BOOL nib_read_u16_le(const uint8_t *buf, size_t len, size_t *off, uint16_t *outVal)
{
    if (!off || *off > len || 2u > len - *off)
        return NO;
    const uint8_t *p = buf + *off;
    *outVal = (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8));
    *off += 2u;
    return YES;
}

static BOOL nib_read_u64_le(const uint8_t *buf, size_t len, size_t *off, uint64_t *outVal)
{
    if (!off || *off > len || 8u > len - *off)
        return NO;
    const uint8_t *p = buf + *off;
    uint64_t v = 0ULL;
    for (uint32_t i = 0u; i < 8u; i++)
        v |= ((uint64_t)p[i] << (i * 8u));
    *outVal = v;
    *off += 8u;
    return YES;
}

/* NIBArchive varint: 7-bit little-endian where bit 7 (0x80) terminates the varint. */
static BOOL nib_read_varint32(const uint8_t *buf, size_t len, size_t *off, uint32_t *outVal)
{
    if (!off) return NO;
    uint64_t acc = 0ULL;
    uint32_t shift = 0u;
    for (uint32_t i = 0u; i < kNibMaxVarintLen; i++) {
        if (*off >= len)
            return NO;
        uint8_t b = buf[(*off)++];
        uint64_t chunk = (uint64_t)(b & 0x7Fu);
        if (shift >= 32u || (shift == 28u && chunk > 0x0Fu))
            return NO;
        acc |= (chunk << shift);
        if ((b & 0x80u) != 0u) {
            *outVal = (uint32_t)acc;
            return YES;
        }
        shift += 7u;
    }
    return NO;
}

static NSError *nib_make_error(NSInteger code, NSString *msg)
{
    return [NSError errorWithDomain:@"KidoNIBArchive"
                               code:code
                           userInfo:@{ NSLocalizedDescriptionKey: (msg ?: @"invalid NIBArchive") }];
}

static BOOL nib_parse_buffer(const uint8_t *buf, size_t len, nib_parsed_t *out, NSError **errorOut)
{
    memset(out, 0, sizeof(*out));
    if (!buf || len < kNibHeaderSize) {
        if (errorOut) *errorOut = nib_make_error(1, @"truncated NIBArchive header");
        return NO;
    }
    if (len > kNibMaxArchiveLen) {
        if (errorOut) *errorOut = nib_make_error(18, @"NIBArchive exceeds 64 MiB safety cap");
        return NO;
    }
    if (memcmp(buf, "NIBArchive", 10u) != 0) {
        if (errorOut) *errorOut = nib_make_error(2, @"invalid NIBArchive magic");
        return NO;
    }

    size_t off = 10u;
    uint32_t hdr[10];
    for (int i = 0; i < 10; i++) {
        if (!nib_read_u32_le(buf, len, &off, &hdr[i])) {
            if (errorOut) *errorOut = nib_make_error(3, @"header read failure");
            return NO;
        }
    }

    uint32_t fmtVer = hdr[0], coderVer = hdr[1];
    uint32_t nObjs = hdr[2], offObjs = hdr[3];
    uint32_t nKeys = hdr[4], offKeys = hdr[5];
    uint32_t nVals = hdr[6], offVals = hdr[7];
    uint32_t nCls  = hdr[8], offCls  = hdr[9];

    if (nObjs > kNibMaxObjects || nKeys > kNibMaxKeys ||
        nVals > kNibMaxValues  || nCls > kNibMaxClasses) {
        if (errorOut) *errorOut = nib_make_error(4, @"NIBArchive section count exceeds safety cap");
        return NO;
    }
    if (offObjs > len || offKeys > len || offVals > len || offCls > len) {
        if (errorOut) *errorOut = nib_make_error(5, @"NIBArchive section offset out of bounds");
        return NO;
    }

    out->buf = buf;
    out->len = len;
    out->stats.formatVersion = fmtVer;
    out->stats.coderVersion = coderVer;
    out->stats.objectCount = nObjs;
    out->stats.keyCount = nKeys;
    out->stats.valueCount = nVals;
    out->stats.classCount = nCls;

    if (nCls > 0u) {
        out->classes = (nib_str_rec_t *)calloc(nCls, sizeof(nib_str_rec_t));
        if (!out->classes) goto oom;
    }
    if (nKeys > 0u) {
        out->keys = (nib_str_rec_t *)calloc(nKeys, sizeof(nib_str_rec_t));
        if (!out->keys) goto oom;
    }
    if (nObjs > 0u) {
        out->objs = (nib_obj_rec_t *)calloc(nObjs, sizeof(nib_obj_rec_t));
        if (!out->objs) goto oom;
    }
    if (nVals > 0u) {
        out->vals = (nib_val_rec_t *)calloc(nVals, sizeof(nib_val_rec_t));
        if (!out->vals) goto oom;
    }

    /* 1. Parse classes table. */
    off = offCls;
    for (uint32_t i = 0u; i < nCls; i++) {
        uint32_t nameLen = 0u, nExtras = 0u;
        if (!nib_read_varint32(buf, len, &off, &nameLen) ||
            !nib_read_varint32(buf, len, &off, &nExtras)) {
            if (errorOut) *errorOut = nib_make_error(6, @"truncated class entry");
            goto fail;
        }
        if (nExtras > kNibMaxExtras || nameLen > kNibMaxBytesLen) {
            if (errorOut) *errorOut = nib_make_error(7, @"class entry length/extras exceeds cap");
            goto fail;
        }
        size_t extraBytes = (size_t)nExtras * 4u;
        if (extraBytes > len - off) {
            if (errorOut) *errorOut = nib_make_error(8, @"class extras out of bounds");
            goto fail;
        }
        off += extraBytes;
        if (nameLen > len - off) {
            if (errorOut) *errorOut = nib_make_error(9, @"class name out of bounds");
            goto fail;
        }
        uint32_t cleanLen = nameLen;
        while (cleanLen > 0u && buf[off + cleanLen - 1u] == '\0')
            cleanLen--;
        out->classes[i].off = (uint32_t)off;
        out->classes[i].len = cleanLen;
        off += nameLen;
    }

    /* 2. Parse keys table. */
    off = offKeys;
    for (uint32_t i = 0u; i < nKeys; i++) {
        uint32_t klen = 0u;
        if (!nib_read_varint32(buf, len, &off, &klen) || klen > kNibMaxBytesLen || klen > len - off) {
            if (errorOut) *errorOut = nib_make_error(10, @"truncated or oversized key entry");
            goto fail;
        }
        out->keys[i].off = (uint32_t)off;
        out->keys[i].len = klen;
        off += klen;
    }

    /* 3. Parse objects table. */
    off = offObjs;
    for (uint32_t i = 0u; i < nObjs; i++) {
        uint32_t cidx = 0u, vstart = 0u, vcnt = 0u;
        if (!nib_read_varint32(buf, len, &off, &cidx) ||
            !nib_read_varint32(buf, len, &off, &vstart) ||
            !nib_read_varint32(buf, len, &off, &vcnt)) {
            if (errorOut) *errorOut = nib_make_error(11, @"truncated object entry");
            goto fail;
        }
        if (cidx >= nCls || vstart > nVals || vcnt > nVals - vstart) {
            if (errorOut) *errorOut = nib_make_error(12, @"object class or value slice out of bounds");
            goto fail;
        }
        out->objs[i].classIdx = cidx;
        out->objs[i].valStart = vstart;
        out->objs[i].valCount = vcnt;
    }

    /* 4. Parse values table. */
    off = offVals;
    for (uint32_t i = 0u; i < nVals; i++) {
        uint32_t kidx = 0u;
        if (!nib_read_varint32(buf, len, &off, &kidx) || kidx >= nKeys || off >= len) {
            if (errorOut) *errorOut = nib_make_error(13, @"truncated value header or invalid key index");
            goto fail;
        }
        uint8_t vtype = buf[off++];
        nib_val_rec_t *vr = &out->vals[i];
        vr->keyIdx = kidx;
        vr->type = vtype;

        switch (vtype) {
        case kNibValInt8: {
            if (1u > len - off) goto val_trunc;
            vr->u.i64 = (int64_t)(int8_t)buf[off++];
            break;
        }
        case kNibValInt16: {
            uint16_t raw = 0u;
            if (!nib_read_u16_le(buf, len, &off, &raw)) goto val_trunc;
            vr->u.i64 = (int64_t)(int16_t)raw;
            break;
        }
        case kNibValInt32: {
            uint32_t raw = 0u;
            if (!nib_read_u32_le(buf, len, &off, &raw)) goto val_trunc;
            vr->u.i64 = (int64_t)(int32_t)raw;
            break;
        }
        case kNibValInt64: {
            uint64_t raw = 0ULL;
            if (!nib_read_u64_le(buf, len, &off, &raw)) goto val_trunc;
            vr->u.i64 = (int64_t)raw;
            break;
        }
        case kNibValFalse:
            vr->u.i64 = 0;
            break;
        case kNibValTrue:
            vr->u.i64 = 1;
            break;
        case kNibValFloat: {
            uint32_t raw = 0u;
            if (!nib_read_u32_le(buf, len, &off, &raw)) goto val_trunc;
            float f = 0.0f;
            memcpy(&f, &raw, sizeof(f));
            vr->u.f64 = (double)f;
            break;
        }
        case kNibValDouble: {
            uint64_t raw = 0ULL;
            if (!nib_read_u64_le(buf, len, &off, &raw)) goto val_trunc;
            double d = 0.0;
            memcpy(&d, &raw, sizeof(d));
            vr->u.f64 = d;
            break;
        }
        case kNibValBytes: {
            uint32_t blen = 0u;
            if (!nib_read_varint32(buf, len, &off, &blen) || blen > kNibMaxBytesLen || blen > len - off)
                goto val_trunc;
            vr->u.bytes.off = (uint32_t)off;
            vr->u.bytes.len = blen;
            off += blen;
            break;
        }
        case kNibValNil:
            vr->u.i64 = 0;
            break;
        case kNibValObjRef: {
            uint32_t ref = 0u;
            if (!nib_read_u32_le(buf, len, &off, &ref)) goto val_trunc;
            if (ref >= nObjs) {
                if (errorOut) *errorOut = nib_make_error(14, @"object reference index out of bounds");
                goto fail;
            }
            vr->u.objRef = ref;
            break;
        }
        default:
            if (errorOut) *errorOut = nib_make_error(15, @"unknown NIBArchive value type");
            goto fail;
        }
    }
    return YES;

val_trunc:
    if (errorOut) *errorOut = nib_make_error(16, @"truncated value payload");
    goto fail;
oom:
    if (errorOut) *errorOut = nib_make_error(17, @"out of memory parsing NIBArchive");
fail:
    nib_parsed_free(out);
    return NO;
}

/* --- Geometry String Parsers ("{{x, y}, {w, h}}", "{w, h}") --- */

BOOL KidoAKParseNibRectString(NSString *str, NSRect *outRect)
{
    if (!str || !outRect) return NO;
    double x = 0.0, y = 0.0, w = 0.0, h = 0.0;
    const char *s = str.UTF8String;
    if (!s) return NO;
    if (sscanf(s, " { { %lf , %lf } , { %lf , %lf } }", &x, &y, &w, &h) == 4 &&
        isfinite(x) && isfinite(y) && isfinite(w) && isfinite(h)) {
        *outRect = NSMakeRect((CGFloat)x, (CGFloat)y, (CGFloat)w, (CGFloat)h);
        return YES;
    }
    return NO;
}

BOOL KidoAKParseNibSizeString(NSString *str, NSSize *outSize)
{
    if (!str || !outSize) return NO;
    double w = 0.0, h = 0.0;
    const char *s = str.UTF8String;
    if (!s) return NO;
    if (sscanf(s, " { %lf , %lf }", &w, &h) == 2 && isfinite(w) && isfinite(h)) {
        *outSize = NSMakeSize((CGFloat)w, (CGFloat)h);
        return YES;
    }
    return NO;
}

BOOL KidoAKParseNibPointString(NSString *str, NSPoint *outPoint)
{
    NSSize sz;
    if (!outPoint || !KidoAKParseNibSizeString(str, &sz)) return NO;
    *outPoint = NSMakePoint(sz.width, sz.height);
    return YES;
}

/* --- Internal Weak External Box & Connector Helper Objects --- */

@implementation KidoAKWeakExternalBox
+ (instancetype)boxWithTarget:(id)target
{
    KidoAKWeakExternalBox *box = KAK_AUTORELEASE([[KidoAKWeakExternalBox alloc] init]);
    box.target = target;
    return box;
}
@end

@interface KidoAKNibConnector : NSObject
@property (nonatomic, assign) NSInteger kind; /* 1=outlet, 2=control, 3=runtimeAttrs */
@property (nonatomic, retain) id source;
@property (nonatomic, retain) id destination;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, retain) NSArray *keyPaths;
@property (nonatomic, retain) NSArray *values;
- (void)establish;
@end

static BOOL kak_method_arg_is_type(id target, SEL sel, unsigned int argIdx, char expected1, char expected2)
{
    if (!target || !sel) return NO;
    Method m = class_getInstanceMethod(object_getClass(target), sel);
    if (!m || method_getNumberOfArguments(m) <= argIdx)
        return NO;
    char buf[32];
    memset(buf, 0, sizeof(buf));
    method_getArgumentType(m, argIdx, buf, sizeof(buf));
    return buf[0] == expected1 || (expected2 != '\0' && buf[0] == expected2);
}

static BOOL kak_try_set_outlet(id target, NSString *label, id value)
{
    if (!target || ![label isKindOfClass:[NSString class]] || label.length == 0u)
        return NO;
    /* 1. Try standard ObjC setter set<CapLabel>: ONLY if signature expects 3 args and arg 2 is '@' or '#'. */
    NSString *first = [[label substringToIndex:1u] uppercaseString];
    NSString *rest = [label substringFromIndex:1u];
    NSString *selName = [NSString stringWithFormat:@"set%@%@:", first, rest];
    SEL setter = NSSelectorFromString(selName);
    if (setter && [target respondsToSelector:setter]) {
        Method m = class_getInstanceMethod(object_getClass(target), setter);
        if (m && method_getNumberOfArguments(m) == 3u) {
            char argType[32];
            memset(argType, 0, sizeof(argType));
            method_getArgumentType(m, 2u, argType, sizeof(argType));
            if (argType[0] == '@' || argType[0] == '#') {
                ((void (*)(id, SEL, id))objc_msgSend)(target, setter, value);
                return YES;
            }
            /* Non-object setter: never cast objc_msgSend; fall through to KVC below. */
            return NO;
        }
    }
    /* 2. Safe KVC fallback (never raw-write object_setIvar on MRC/weak ivars). */
    Class cls = object_getClass(target);
    NSString *under = [NSString stringWithFormat:@"_%@", label];
    Ivar iv = class_getInstanceVariable(cls, under.UTF8String);
    if (!iv) iv = class_getInstanceVariable(cls, label.UTF8String);
    if (iv) {
        const char *enc = ivar_getTypeEncoding(iv);
        if (!enc || (enc[0] != '@' && enc[0] != '#'))
            return NO;
    }
    @try {
        [target setValue:value forKey:label];
        return YES;
    } @catch (NSException *ex) {
        (void)ex;
    }
    return NO;
}

@implementation KidoAKNibConnector
- (void)dealloc
{
    KAK_RELEASE(_source);
    KAK_RELEASE(_destination);
    KAK_RELEASE(_label);
    KAK_RELEASE(_keyPaths);
    KAK_RELEASE(_values);
    KAK_SUPER_DEALLOC();
}

- (void)establish
{
    if (_kind == 1) {
        /* NSNibOutletConnector */
        (void)kak_try_set_outlet(_source, _label, _destination);
    } else if (_kind == 2) {
        /* NSNibControlConnector (target/action) */
        if (_source && [_label isKindOfClass:[NSString class]] && _label.length > 0u) {
            SEL act = NSSelectorFromString(_label);
            if (act && kak_method_arg_is_type(_source, @selector(setAction:), 2u, ':', '\0'))
                ((void (*)(id, SEL, SEL))objc_msgSend)(_source, @selector(setAction:), act);
            if (_destination && kak_method_arg_is_type(_source, @selector(setTarget:), 2u, '@', '#'))
                ((void (*)(id, SEL, id))objc_msgSend)(_source, @selector(setTarget:), _destination);
        }
    } else if (_kind == 3) {
        /* NSIBUserDefinedRuntimeAttributesConnector: always route through KVC so scalars/structs unbox safely. */
        if (!_source || ![_keyPaths isKindOfClass:[NSArray class]] || ![_values isKindOfClass:[NSArray class]])
            return;
        NSUInteger n = _keyPaths.count < _values.count ? _keyPaths.count : _values.count;
        for (NSUInteger i = 0u; i < n; i++) {
            NSString *kp = [_keyPaths[i] isKindOfClass:[NSString class]] ? _keyPaths[i] : nil;
            id val = _values[i];
            if (kp.length == 0u) continue;
            @try {
                [_source setValue:val forKeyPath:kp];
            } @catch (NSException *ex) {
                (void)ex;
            }
        }
    }
}
@end

@interface KidoAKNibObjectData : NSObject
@property (nonatomic, retain) id rootObject;
@property (nonatomic, retain) NSArray *connections;
@property (nonatomic, retain) NSSet *visibleWindows;
@property (nonatomic, retain) NSArray *topLevelObjects;
@end

@implementation KidoAKNibObjectData
- (void)dealloc
{
    KAK_RELEASE(_rootObject);
    KAK_RELEASE(_connections);
    KAK_RELEASE(_visibleWindows);
    KAK_RELEASE(_topLevelObjects);
    KAK_SUPER_DEALLOC();
}
@end

static Class kak_resolve_nib_class(NSString *name)
{
    if (![name isKindOfClass:[NSString class]] || name.length == 0u) return nil;
    /* Explicitly block internal NIB decoder helper classes from archive instantiation. */
    if ([name isEqualToString:@"KidoAKWeakExternalBox"] ||
        [name isEqualToString:@"KidoAKNibConnector"] ||
        [name isEqualToString:@"KidoAKNibObjectData"] ||
        [name isEqualToString:@"KidoAKNibUnarchiver"] ||
        [name isEqualToString:@"KidoAKNibDecoder"])
        return nil;
    if ([name isEqualToString:@"NSLayoutConstraint"]) return [NSLayoutConstraint class];
    if ([name isEqualToString:@"NSView"]) return [NSView class];
    if ([name isEqualToString:@"NSControl"]) return [NSControl class];
    if ([name isEqualToString:@"NSButton"]) return [NSButton class];
    if ([name isEqualToString:@"NSTextField"]) return [NSTextField class];
    if ([name isEqualToString:@"NSPopUpButton"]) return [NSPopUpButton class];
    if ([name isEqualToString:@"NSColorWell"]) return [NSColorWell class];
    if ([name isEqualToString:@"NSScrollView"]) return [NSScrollView class];
    if ([name isEqualToString:@"NSClipView"]) return [NSClipView class];
    if ([name isEqualToString:@"NSTableView"]) return [NSTableView class];
    if ([name isEqualToString:@"NSTableColumn"]) return [NSTableColumn class];
    if ([name isEqualToString:@"NSTableCellView"]) return [NSTableCellView class];
    if ([name isEqualToString:@"NSStackView"]) return [NSStackView class];
    if ([name isEqualToString:@"NSWindow"]) return [NSWindow class];
    if ([name isEqualToString:@"NSWindowController"]) return [NSWindowController class];
    if ([name isEqualToString:@"NSViewController"]) return [NSViewController class];
    if ([name isEqualToString:@"NSNib"]) return [NSNib class];
    if ([name isEqualToString:@"NSMenu"]) return [NSMenu class];
    if ([name isEqualToString:@"NSMenuItem"]) return [NSMenuItem class];
    if ([name isEqualToString:@"NSColor"]) return [NSColor class];
    if ([name isEqualToString:@"NSFont"]) return [NSFont class];
    if ([name isEqualToString:@"NSShadow"]) return [NSShadow class];
    if ([name isEqualToString:@"NSBezierPath"]) return [NSBezierPath class];
    if ([name isEqualToString:@"NSCell"]) return [NSCell class];
    if ([name isEqualToString:@"NSActionCell"]) return [NSActionCell class];
    if ([name isEqualToString:@"NSButtonCell"]) return [NSButtonCell class];
    if ([name isEqualToString:@"NSPopUpButtonCell"]) return [NSPopUpButtonCell class];
    if ([name isEqualToString:@"NSTextFieldCell"]) return [NSTextFieldCell class];
    if ([name isEqualToString:@"NSTableHeaderCell"]) return [NSTableHeaderCell class];
    Class c = NSClassFromString(name);
    if (c && ![c isSubclassOfClass:[NSObject class]])
        return nil;
    return c;
}

/* --- Concrete NSCoder Subclass for NIBArchive Instantiation --- */

@interface KidoAKNibUnarchiver : NSCoder {
    NSData *_backingData;
    nib_parsed_t _parsed;
    id _owner;
    NSDictionary *_externalObjects;
    NSMutableArray *_classNames;
    NSMutableArray *_keyNames;
    NSMutableDictionary *_instances; /* @(objIdx) -> id (or NSNull for nil) */
    uint8_t *_state;                 /* 0=unvisited, 1=decoding, 2=done */
    void **_inProgress;              /* non-retaining pointer while initWithCoder: runs */
    uint8_t *_vended;                /* 1 if _inProgress[idx] was returned during a cycle */
    uint32_t _rootObjIdx;
    BOOL _hasRootObjIdx;
    BOOL _aborted;
    uint32_t _decodedValueOps;
    uint32_t _stack[kNibMaxDepth];
    uint32_t _depth;
    NSMutableArray *_awakeList;
    NSMutableArray *_topLevel;
}
- (instancetype)initWithData:(NSData *)data
                       owner:(id)owner
             externalObjects:(NSDictionary *)externalObjects
                       error:(NSError **)errorOut;
- (BOOL)instantiateWithTopLevelObjects:(NSArray **)outTopLevel error:(NSError **)errorOut;
@end

@implementation KidoAKNibUnarchiver

- (instancetype)initWithData:(NSData *)data
                       owner:(id)owner
             externalObjects:(NSDictionary *)externalObjects
                       error:(NSError **)errorOut
{
    self = [super init];
    if (self) {
        if (!data || !nib_parse_buffer((const uint8_t *)data.bytes, data.length, &_parsed, errorOut)) {
            KAK_RELEASE(self);
            return nil;
        }
        _backingData = KAK_RETAIN(data);
        _owner = owner;
        _externalObjects = KAK_RETAIN(externalObjects);
        _instances = [[NSMutableDictionary alloc] initWithCapacity:_parsed.stats.objectCount];
        _awakeList = [[NSMutableArray alloc] init];
        _topLevel = [[NSMutableArray alloc] init];

        if (_parsed.stats.objectCount > 0u) {
            _state = (uint8_t *)calloc(_parsed.stats.objectCount, 1u);
            _inProgress = (void **)calloc(_parsed.stats.objectCount, sizeof(void *));
            _vended = (uint8_t *)calloc(_parsed.stats.objectCount, 1u);
            if (!_state || !_inProgress || !_vended) {
                if (errorOut) *errorOut = nib_make_error(17, @"out of memory allocating decoder state");
                KAK_RELEASE(self);
                return nil;
            }
        }

        _classNames = [[NSMutableArray alloc] initWithCapacity:_parsed.stats.classCount];
        for (uint32_t i = 0u; i < _parsed.stats.classCount; i++) {
            nib_str_rec_t sr = _parsed.classes[i];
            NSString *s = [[NSString alloc] initWithBytes:(_parsed.buf + sr.off)
                                                   length:sr.len
                                                 encoding:NSUTF8StringEncoding];
            [_classNames addObject:(s ?: @"NSObject")];
            KAK_RELEASE(s);
        }

        _keyNames = [[NSMutableArray alloc] initWithCapacity:_parsed.stats.keyCount];
        for (uint32_t i = 0u; i < _parsed.stats.keyCount; i++) {
            nib_str_rec_t sr = _parsed.keys[i];
            NSString *s = [[NSString alloc] initWithBytes:(_parsed.buf + sr.off)
                                                   length:sr.len
                                                 encoding:NSUTF8StringEncoding];
            [_keyNames addObject:(s ?: @"")];
            KAK_RELEASE(s);
        }
    }
    return self;
}

- (void)dealloc
{
    free(_vended);
    free(_inProgress);
    free(_state);
    nib_parsed_free(&_parsed);
    KAK_RELEASE(_backingData);
    KAK_RELEASE(_externalObjects);
    KAK_RELEASE(_classNames);
    KAK_RELEASE(_keyNames);
    KAK_RELEASE(_instances);
    KAK_RELEASE(_awakeList);
    KAK_RELEASE(_topLevel);
    KAK_SUPER_DEALLOC();
}

- (BOOL)allowsKeyedCoding { return YES; }

- (const nib_val_rec_t *)findValueForKey:(NSString *)key inObject:(uint32_t)objIdx
{
    if (_aborted || !key || objIdx >= _parsed.stats.objectCount)
        return NULL;
    nib_obj_rec_t obj = _parsed.objs[objIdx];
    const char *ckey = key.UTF8String;
    if (!ckey) return NULL;
    size_t klen = strlen(ckey);
    for (uint32_t i = 0u; i < obj.valCount; i++) {
        if (++_decodedValueOps > kNibMaxValueBudget) {
            _aborted = YES;
            return NULL;
        }
        const nib_val_rec_t *v = &_parsed.vals[obj.valStart + i];
        nib_str_rec_t kr = _parsed.keys[v->keyIdx];
        if (kr.len == klen && memcmp(_parsed.buf + kr.off, ckey, klen) == 0)
            return v;
    }
    return NULL;
}

- (uint32_t)currentObjIdx
{
    return (_depth > 0u) ? _stack[_depth - 1u] : 0u;
}

- (id)decodeValueRecord:(const nib_val_rec_t *)v
{
    if (_aborted || !v) return nil;
    if (++_decodedValueOps > kNibMaxValueBudget) {
        _aborted = YES;
        return nil;
    }
    switch (v->type) {
    case kNibValInt8:
    case kNibValInt16:
    case kNibValInt32:
    case kNibValInt64:
        return [NSNumber numberWithLongLong:v->u.i64];
    case kNibValFalse:
        return [NSNumber numberWithBool:NO];
    case kNibValTrue:
        return [NSNumber numberWithBool:YES];
    case kNibValFloat: {
        double d = v->u.f64;
        float f = (isfinite(d) && fabs(d) <= (double)FLT_MAX) ? (float)d : 0.0f;
        return [NSNumber numberWithFloat:f];
    }
    case kNibValDouble:
        return [NSNumber numberWithDouble:(isfinite(v->u.f64) ? v->u.f64 : 0.0)];
    case kNibValBytes:
        return [NSData dataWithBytes:(_parsed.buf + v->u.bytes.off) length:v->u.bytes.len];
    case kNibValNil:
        return nil;
    case kNibValObjRef:
        return [self decodeObjectAtIndex:v->u.objRef];
    default:
        return nil;
    }
}

/* --- NSCoder Keyed Decoding Overrides --- */

- (BOOL)containsValueForKey:(NSString *)key
{
    return [self findValueForKey:key inObject:[self currentObjIdx]] != NULL;
}

- (id)decodeObjectForKey:(NSString *)key
{
    const nib_val_rec_t *v = [self findValueForKey:key inObject:[self currentObjIdx]];
    return [self decodeValueRecord:v];
}

- (id)decodeObjectOfClass:(Class)aClass forKey:(NSString *)key
{
    (void)aClass;
    return [self decodeObjectForKey:key];
}

- (id)decodeObjectOfClasses:(NSSet *)classes forKey:(NSString *)key
{
    (void)classes;
    return [self decodeObjectForKey:key];
}

- (BOOL)decodeBoolForKey:(NSString *)key
{
    const nib_val_rec_t *v = [self findValueForKey:key inObject:[self currentObjIdx]];
    if (!v) return NO;
    if (v->type == kNibValTrue) return YES;
    if (v->type == kNibValFalse || v->type == kNibValNil) return NO;
    if (v->type <= kNibValInt64) return v->u.i64 != 0;
    if (v->type == kNibValFloat || v->type == kNibValDouble)
        return isfinite(v->u.f64) && v->u.f64 != 0.0;
    return NO;
}

- (int64_t)decodeInt64ForKey:(NSString *)key
{
    const nib_val_rec_t *v = [self findValueForKey:key inObject:[self currentObjIdx]];
    if (!v) return 0;
    if (v->type <= kNibValInt64) return v->u.i64;
    if (v->type == kNibValTrue) return 1;
    if (v->type == kNibValFloat || v->type == kNibValDouble) {
        double d = v->u.f64;
        if (!isfinite(d) || d < -9223372036854775808.0 || d >= 9223372036854775808.0)
            return 0;
        return (int64_t)d;
    }
    return 0;
}

- (int)decodeIntForKey:(NSString *)key { return (int)[self decodeInt64ForKey:key]; }
- (int32_t)decodeInt32ForKey:(NSString *)key { return (int32_t)[self decodeInt64ForKey:key]; }
- (NSInteger)decodeIntegerForKey:(NSString *)key { return (NSInteger)[self decodeInt64ForKey:key]; }

- (double)decodeDoubleForKey:(NSString *)key
{
    const nib_val_rec_t *v = [self findValueForKey:key inObject:[self currentObjIdx]];
    if (!v) return 0.0;
    if (v->type == kNibValFloat || v->type == kNibValDouble)
        return isfinite(v->u.f64) ? v->u.f64 : 0.0;
    if (v->type <= kNibValInt64) return (double)v->u.i64;
    if (v->type == kNibValTrue) return 1.0;
    return 0.0;
}

- (float)decodeFloatForKey:(NSString *)key
{
    double d = [self decodeDoubleForKey:key];
    if (!isfinite(d) || fabs(d) > (double)FLT_MAX)
        return 0.0f;
    return (float)d;
}

- (const uint8_t *)decodeBytesForKey:(NSString *)key returnedLength:(NSUInteger *)lengthp
{
    const nib_val_rec_t *v = [self findValueForKey:key inObject:[self currentObjIdx]];
    if (!v || v->type != kNibValBytes) {
        if (lengthp) *lengthp = 0u;
        return NULL;
    }
    if (lengthp) *lengthp = v->u.bytes.len;
    return _parsed.buf + v->u.bytes.off;
}

- (NSRect)decodeRectForKey:(NSString *)key
{
    const nib_val_rec_t *v = [self findValueForKey:key inObject:[self currentObjIdx]];
    if (!v) return NSZeroRect;
    if (v->type == kNibValBytes && v->u.bytes.len == 32u) {
        double d[4];
        memcpy(d, _parsed.buf + v->u.bytes.off, 32u);
        if (!isfinite(d[0]) || !isfinite(d[1]) || !isfinite(d[2]) || !isfinite(d[3]))
            return NSZeroRect;
        return NSMakeRect((CGFloat)d[0], (CGFloat)d[1], (CGFloat)d[2], (CGFloat)d[3]);
    }
    id obj = [self decodeValueRecord:v];
    if ([obj isKindOfClass:[NSString class]]) {
        NSRect r = NSZeroRect;
        if (KidoAKParseNibRectString((NSString *)obj, &r))
            return r;
    }
    return NSZeroRect;
}

- (NSSize)decodeSizeForKey:(NSString *)key
{
    const nib_val_rec_t *v = [self findValueForKey:key inObject:[self currentObjIdx]];
    if (!v) return NSZeroSize;
    if (v->type == kNibValBytes && v->u.bytes.len == 16u) {
        double d[2];
        memcpy(d, _parsed.buf + v->u.bytes.off, 16u);
        if (!isfinite(d[0]) || !isfinite(d[1]))
            return NSZeroSize;
        return NSMakeSize((CGFloat)d[0], (CGFloat)d[1]);
    }
    id obj = [self decodeValueRecord:v];
    if ([obj isKindOfClass:[NSString class]]) {
        NSSize sz = NSZeroSize;
        if (KidoAKParseNibSizeString((NSString *)obj, &sz))
            return sz;
    }
    return NSZeroSize;
}

- (NSPoint)decodePointForKey:(NSString *)key
{
    NSSize s = [self decodeSizeForKey:key];
    return NSMakePoint(s.width, s.height);
}

/* --- Object Graph Decoding --- */

- (NSArray *)decodeInlinedItemsForObj:(uint32_t)objIdx
{
    nib_obj_rec_t obj = _parsed.objs[objIdx];
    NSMutableArray *items = [NSMutableArray array];
    for (uint32_t i = 0u; i < obj.valCount; i++) {
        if (_aborted) break;
        const nib_val_rec_t *v = &_parsed.vals[obj.valStart + i];
        NSString *k = _keyNames[v->keyIdx];
        if ([k isEqualToString:@"UINibEncoderEmptyKey"]) {
            id item = [self decodeValueRecord:v];
            [items addObject:(item ?: [NSNull null])];
        }
    }
    return items;
}

- (id)decodeObjectAtIndex:(uint32_t)objIdx
{
    if (_aborted || objIdx >= _parsed.stats.objectCount)
        return nil;
    NSNumber *key = @(objIdx);
    id cached = _instances[key];
    if (cached)
        return (cached == [NSNull null]) ? nil : cached;
    if (_state[objIdx] == 1u) {
        if (_inProgress && _inProgress[objIdx]) {
            if (_vended) _vended[objIdx] = 1u;
            return (__bridge id)_inProgress[objIdx];
        }
        return nil;
    }
    if (_state[objIdx] != 0u || _depth >= kNibMaxDepth)
        return nil;

    _state[objIdx] = 1u;
    _stack[_depth++] = objIdx;

    NSString *clsName = _classNames[_parsed.objs[objIdx].classIdx];
    id result = nil;

    if ([clsName isEqualToString:@"NSString"] ||
        [clsName isEqualToString:@"NSMutableString"] ||
        [clsName isEqualToString:@"NSLocalizableString"]) {
        NSUInteger blen = 0u;
        const uint8_t *bytes = [self decodeBytesForKey:@"NS.bytes" returnedLength:&blen];
        if (bytes) {
            NSString *s = [[NSString alloc] initWithBytes:bytes length:blen encoding:NSUTF8StringEncoding];
            result = [clsName isEqualToString:@"NSMutableString"]
                         ? [NSMutableString stringWithString:(s ?: @"")]
                         : KAK_AUTORELEASE(s ?: [[NSString alloc] init]);
            if ([clsName isEqualToString:@"NSMutableString"]) KAK_RELEASE(s);
        } else {
            id dev = [self decodeObjectForKey:@"NSDev"];
            result = [dev isKindOfClass:[NSString class]] ? dev : @"";
        }
    } else if ([clsName isEqualToString:@"NSData"] || [clsName isEqualToString:@"NSMutableData"]) {
        NSUInteger blen = 0u;
        const uint8_t *bytes = [self decodeBytesForKey:@"NS.bytes" returnedLength:&blen];
        if ([clsName isEqualToString:@"NSMutableData"])
            result = bytes ? [NSMutableData dataWithBytes:bytes length:blen] : [NSMutableData data];
        else
            result = bytes ? [NSData dataWithBytes:bytes length:blen] : [NSData data];
    } else if ([clsName isEqualToString:@"NSNumber"]) {
        if ([self containsValueForKey:@"NS.intval"])
            result = @([self decodeInt64ForKey:@"NS.intval"]);
        else if ([self containsValueForKey:@"NS.boolval"])
            result = @([self decodeBoolForKey:@"NS.boolval"]);
        else if ([self containsValueForKey:@"NS.dblval"])
            result = @([self decodeDoubleForKey:@"NS.dblval"]);
        else if ([self containsValueForKey:@"NS.fltval"])
            result = @([self decodeFloatForKey:@"NS.fltval"]);
        else
            result = @(0);
    } else if ([clsName isEqualToString:@"NSValue"]) {
        if ([self containsValueForKey:@"NS.sizeval"]) {
            NSSize sz = [self decodeSizeForKey:@"NS.sizeval"];
            result = [NSValue valueWithBytes:&sz objCType:@encode(NSSize)];
        } else if ([self containsValueForKey:@"NS.rectval"]) {
            NSRect rc = [self decodeRectForKey:@"NS.rectval"];
            result = [NSValue valueWithBytes:&rc objCType:@encode(NSRect)];
        } else if ([self containsValueForKey:@"NS.pointval"]) {
            NSPoint pt = [self decodePointForKey:@"NS.pointval"];
            result = [NSValue valueWithBytes:&pt objCType:@encode(NSPoint)];
        } else {
            result = [NSValue valueWithPointer:NULL];
        }
    } else if ([clsName isEqualToString:@"NSArray"] || [clsName isEqualToString:@"NSMutableArray"]) {
        NSMutableArray *arr = [NSMutableArray array];
        _instances[key] = arr;
        NSArray *raw = [self decodeInlinedItemsForObj:objIdx];
        for (id it in raw) {
            if (it != [NSNull null]) [arr addObject:it];
        }
        result = arr;
    } else if ([clsName isEqualToString:@"NSSet"] || [clsName isEqualToString:@"NSMutableSet"]) {
        NSMutableSet *set = [NSMutableSet set];
        _instances[key] = set;
        NSArray *raw = [self decodeInlinedItemsForObj:objIdx];
        for (id it in raw) {
            if (it != [NSNull null]) [set addObject:it];
        }
        result = set;
    } else if ([clsName isEqualToString:@"NSDictionary"] || [clsName isEqualToString:@"NSMutableDictionary"]) {
        NSMutableDictionary *dict = [NSMutableDictionary dictionary];
        _instances[key] = dict;
        NSArray *raw = [self decodeInlinedItemsForObj:objIdx];
        for (NSUInteger i = 0u; i + 1u < raw.count; i += 2u) {
            id dk = raw[i];
            id dv = raw[i + 1u];
            if (dk != [NSNull null] && dv != [NSNull null] &&
                ([dk conformsToProtocol:@protocol(NSCopying)] ||
                 [dk respondsToSelector:@selector(copyWithZone:)]))
                dict[dk] = dv;
        }
        result = dict;
    } else if ([clsName isEqualToString:@"NSCustomObject"]) {
        if (_hasRootObjIdx && objIdx == _rootObjIdx) {
            result = _owner;
        } else {
            id rawName = [self decodeObjectForKey:@"NSClassName"];
            NSString *targetClsName = [rawName isKindOfClass:[NSString class]] ? (NSString *)rawName : nil;
            if ([targetClsName isEqualToString:@"NSApplication"]) {
                result = [NSApplication sharedApplication];
            } else if ([targetClsName isEqualToString:@"NSObject"] || targetClsName.length == 0u) {
                result = _owner ?: KAK_AUTORELEASE([[NSObject alloc] init]);
            } else {
                Class c = kak_resolve_nib_class(targetClsName);
                result = c ? KAK_AUTORELEASE([[c alloc] init]) : KAK_AUTORELEASE([[NSObject alloc] init]);
            }
        }
    } else if ([clsName isEqualToString:@"NSNibExternalObjectPlaceholder"]) {
        id rawIdent = [self decodeObjectForKey:@"NSExternalObjectPlaceholderIdentifier"];
        NSString *ident = [rawIdent isKindOfClass:[NSString class]] ? (NSString *)rawIdent : nil;
        if (ident.length > 0u && _externalObjects) {
            id ext = _externalObjects[ident];
            if ([ext isKindOfClass:[KidoAKWeakExternalBox class]])
                ext = ((KidoAKWeakExternalBox *)ext).target;
            result = ext;
        }
    } else if ([clsName isEqualToString:@"NSNibOutletConnector"] ||
               [clsName isEqualToString:@"NSIBOutletConnector"]) {
        KidoAKNibConnector *c = KAK_AUTORELEASE([[KidoAKNibConnector alloc] init]);
        c.kind = 1;
        c.source = [self decodeObjectForKey:@"NSSource"];
        c.destination = [self decodeObjectForKey:@"NSDestination"];
        id lbl = [self decodeObjectForKey:@"NSLabel"];
        c.label = [lbl isKindOfClass:[NSString class]] ? (NSString *)lbl : nil;
        result = c;
    } else if ([clsName isEqualToString:@"NSNibControlConnector"] ||
               [clsName isEqualToString:@"NSIBControlConnector"]) {
        KidoAKNibConnector *c = KAK_AUTORELEASE([[KidoAKNibConnector alloc] init]);
        c.kind = 2;
        c.source = [self decodeObjectForKey:@"NSSource"];
        c.destination = [self decodeObjectForKey:@"NSDestination"];
        id lbl = [self decodeObjectForKey:@"NSLabel"];
        c.label = [lbl isKindOfClass:[NSString class]] ? (NSString *)lbl : nil;
        result = c;
    } else if ([clsName isEqualToString:@"NSIBUserDefinedRuntimeAttributesConnector"]) {
        KidoAKNibConnector *c = KAK_AUTORELEASE([[KidoAKNibConnector alloc] init]);
        c.kind = 3;
        c.source = [self decodeObjectForKey:@"NSObject"];
        id kps = [self decodeObjectForKey:@"NSKeyPaths"];
        id vals = [self decodeObjectForKey:@"NSValues"];
        c.keyPaths = [kps isKindOfClass:[NSArray class]] ? (NSArray *)kps : nil;
        c.values = [vals isKindOfClass:[NSArray class]] ? (NSArray *)vals : nil;
        result = c;
    } else if ([clsName isEqualToString:@"NSIBObjectData"]) {
        KidoAKNibObjectData *od = KAK_AUTORELEASE([[KidoAKNibObjectData alloc] init]);
        _instances[key] = od;
        const nib_val_rec_t *rootRef = [self findValueForKey:@"NSRoot" inObject:objIdx];
        if (rootRef && rootRef->type == kNibValObjRef) {
            _rootObjIdx = rootRef->u.objRef;
            _hasRootObjIdx = YES;
        }
        od.rootObject = [self decodeObjectForKey:@"NSRoot"];
        id vw = [self decodeObjectForKey:@"NSVisibleWindows"];
        if ([vw isKindOfClass:[NSSet class]]) od.visibleWindows = (NSSet *)vw;
        id conns = [self decodeObjectForKey:@"NSConnections"];
        if ([conns isKindOfClass:[NSArray class]]) od.connections = (NSArray *)conns;
        id objsKeys = [self decodeObjectForKey:@"NSObjectsKeys"];
        if ([objsKeys isKindOfClass:[NSArray class]])
            od.topLevelObjects = (NSArray *)objsKeys;
        result = od;
    } else if ([clsName isEqualToString:@"NSWindowTemplate"]) {
        NSRect winRect = [self decodeRectForKey:@"NSWindowRect"];
        if (winRect.size.width <= 0.0 || winRect.size.height <= 0.0)
            winRect = NSMakeRect(100.0, 100.0, 480.0, 320.0);
        NSWindowStyleMask sm = (NSWindowStyleMask)[self decodeIntegerForKey:@"NSWindowStyleMask"];
        NSBackingStoreType backing = (NSBackingStoreType)[self decodeIntegerForKey:@"NSWindowBacking"];
        id rawWinCls = [self decodeObjectForKey:@"NSWindowClass"];
        NSString *winClsName = [rawWinCls isKindOfClass:[NSString class]] ? (NSString *)rawWinCls : nil;
        Class winCls = winClsName.length > 0u ? kak_resolve_nib_class(winClsName) : nil;
        if (!winCls || ![winCls isSubclassOfClass:[NSWindow class]])
            winCls = [NSWindow class];

        NSWindow *win = [[winCls alloc] initWithContentRect:winRect
                                                  styleMask:sm
                                                    backing:(backing ?: NSBackingStoreBuffered)
                                                      defer:YES];
        if (win) {
            _instances[key] = win;
            id title = [self decodeObjectForKey:@"NSWindowTitle"];
            if ([title isKindOfClass:[NSString class]])
                win.title = (NSString *)title;
            if ([self containsValueForKey:@"NSTitlebarAppearsTransparent"])
                win.titlebarAppearsTransparent = [self decodeBoolForKey:@"NSTitlebarAppearsTransparent"];
            id cv = [self decodeObjectForKey:@"NSWindowView"];
            if ([cv isKindOfClass:[NSView class]])
                win.contentView = (NSView *)cv;
            result = KAK_AUTORELEASE(win);
            if (result)
                [_awakeList addObject:result];
        } else {
            result = nil;
        }
    } else if ([clsName isEqualToString:@"NSClassSwapper"]) {
        id rawTarget = [self decodeObjectForKey:@"NSClassName"];
        id rawOrig = [self decodeObjectForKey:@"NSOriginalClassName"];
        NSString *targetName = [rawTarget isKindOfClass:[NSString class]] ? (NSString *)rawTarget : nil;
        NSString *origName = [rawOrig isKindOfClass:[NSString class]] ? (NSString *)rawOrig : nil;
        BOOL useInit = [self decodeBoolForKey:@"NSInitializeWithInit"];
        Class cls = targetName.length > 0u ? kak_resolve_nib_class(targetName) : nil;
        if (!cls && origName.length > 0u)
            cls = kak_resolve_nib_class(origName);
        if (!cls)
            cls = [NSObject class];

        id allocObj = [cls alloc];
        if (_inProgress) _inProgress[objIdx] = (__bridge void *)allocObj;
        id inited = nil;
        if (!useInit && [allocObj respondsToSelector:@selector(initWithCoder:)])
            inited = [allocObj initWithCoder:self];
        else
            inited = [allocObj init];
        if (_inProgress) _inProgress[objIdx] = NULL;
        if (_vended && _vended[objIdx] && inited != allocObj) {
            KAK_RELEASE(inited);
            _aborted = YES;
            result = nil;
        } else if (inited) {
            result = KAK_AUTORELEASE(inited);
            [_awakeList addObject:result];
        } else {
            result = nil;
        }
    } else if ([clsName isEqualToString:@"IBClassReference"] ||
               [clsName isEqualToString:@"NSCustomResource"] ||
               [clsName isEqualToString:@"NSColorSpace"] ||
               [clsName isEqualToString:@"NSFontDescriptor"] ||
               [clsName isEqualToString:@"NSScroller"] ||
               [clsName isEqualToString:@"_NSCornerView"] ||
               [clsName isEqualToString:@"NSPanGestureRecognizer"] ||
               [clsName isEqualToString:@"NSNibTouchBar"]) {
        /* Optional/stub-safe Interface Builder metadata and auxiliary objects. */
        result = nil;
    } else {
        Class cls = kak_resolve_nib_class(clsName);
        if (cls) {
            id allocObj = [cls alloc];
            if (_inProgress) _inProgress[objIdx] = (__bridge void *)allocObj;
            id inited = nil;
            if ([allocObj respondsToSelector:@selector(initWithCoder:)])
                inited = [allocObj initWithCoder:self];
            else
                inited = [allocObj init];
            if (_inProgress) _inProgress[objIdx] = NULL;
            if (_vended && _vended[objIdx] && inited != allocObj) {
                KAK_RELEASE(inited);
                _aborted = YES;
                result = nil;
            } else if (inited) {
                result = KAK_AUTORELEASE(inited);
                if ([result respondsToSelector:@selector(awakeFromNib)])
                    [_awakeList addObject:result];
            } else {
                result = nil;
            }
        } else {
            result = nil;
        }
    }

    _depth--;
    _state[objIdx] = 2u;
    _instances[key] = result ?: [NSNull null];
    return result;
}

- (BOOL)instantiateWithTopLevelObjects:(NSArray **)outTopLevel error:(NSError **)errorOut
{
    if (_parsed.stats.objectCount == 0u) {
        if (errorOut) *errorOut = nib_make_error(19, @"empty NIBArchive");
        return NO;
    }

    /* Root object 0 holds IB.objectdata pointing to NSIBObjectData. */
    _stack[_depth++] = 0u;
    KidoAKNibObjectData *od = [self decodeObjectForKey:@"IB.objectdata"];
    _depth--;
    if (!_aborted && ![od isKindOfClass:[KidoAKNibObjectData class]]) {
        /* Fallback: scan for an NSIBObjectData object directly. */
        for (uint32_t i = 0u; i < _parsed.stats.objectCount && !_aborted; i++) {
            if ([_classNames[_parsed.objs[i].classIdx] isEqualToString:@"NSIBObjectData"]) {
                od = [self decodeObjectAtIndex:i];
                break;
            }
        }
    }
    if (_aborted) {
        if (errorOut) *errorOut = nib_make_error(20, @"NIBArchive decode aborted (budget or unsafe cycle replacement)");
        return NO;
    }
    if (![od isKindOfClass:[KidoAKNibObjectData class]]) {
        if (errorOut) *errorOut = nib_make_error(21, @"NIBArchive missing NSIBObjectData");
        return NO;
    }

    /* Establish all outlet, target/action, and runtime attribute connections. */
    if ([od.connections isKindOfClass:[NSArray class]]) {
        for (id conn in od.connections) {
            if ([conn isKindOfClass:[KidoAKNibConnector class]])
                [(KidoAKNibConnector *)conn establish];
        }
    }

    /* Call awakeFromNib once all outlets are connected. */
    for (id obj in _awakeList) {
        if ([obj respondsToSelector:@selector(awakeFromNib)]) {
            ((void (*)(id, SEL))objc_msgSend)(obj, @selector(awakeFromNib));
        }
    }

    /* Order visible windows forward if marked in NSVisibleWindows. */
    if ([od.visibleWindows isKindOfClass:[NSSet class]]) {
        for (id w in od.visibleWindows) {
            if ([w isKindOfClass:[NSWindow class]])
                [(NSWindow *)w makeKeyAndOrderFront:nil];
        }
    }

    if (outTopLevel) {
        NSMutableArray *tops = [NSMutableArray array];
        if ([od.topLevelObjects isKindOfClass:[NSArray class]]) {
            for (id o in od.topLevelObjects) {
                if (o && o != _owner && ![tops containsObject:o])
                    [tops addObject:o];
            }
        }
        *outTopLevel = tops;
    }
    return YES;
}

@end

/* --- Public KidoAKNibDecoder Facade --- */

@implementation KidoAKNibDecoder

+ (BOOL)validateArchiveData:(NSData *)data
                   outStats:(kido_nib_stats_t *)outStats
                      error:(NSError **)errorOut
{
    if (!data) {
        if (errorOut) *errorOut = nib_make_error(1, @"nil NIBArchive data");
        return NO;
    }
    nib_parsed_t p;
    if (!nib_parse_buffer((const uint8_t *)data.bytes, data.length, &p, errorOut))
        return NO;
    if (outStats)
        *outStats = p.stats;
    nib_parsed_free(&p);
    return YES;
}

+ (BOOL)instantiateArchiveData:(NSData *)data
                         owner:(id)owner
               externalObjects:(NSDictionary *)externalObjects
               topLevelObjects:(NSArray **)outTopLevelObjects
                         error:(NSError **)errorOut
{
    KidoAKNibUnarchiver *u = [[KidoAKNibUnarchiver alloc] initWithData:data
                                                                 owner:owner
                                                       externalObjects:externalObjects
                                                                 error:errorOut];
    if (!u)
        return NO;
    BOOL ok = [u instantiateWithTopLevelObjects:outTopLevelObjects error:errorOut];
    KAK_RELEASE(u);
    return ok;
}

+ (NSData *)loadNibDataAtPath:(NSString *)nibPath
{
    if (nibPath.length == 0u)
        return nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if ([fm fileExistsAtPath:nibPath isDirectory:&isDir]) {
        if (!isDir)
            return [NSData dataWithContentsOfFile:nibPath];
        NSArray *candidates = @[
            @"keyedobjects.nib",
            @"keyedobjects-110000.nib",
            @"keyedobjects-101300.nib",
            @"runtime.nib"
        ];
        for (NSString *c in candidates) {
            NSString *full = [nibPath stringByAppendingPathComponent:c];
            if ([fm fileExistsAtPath:full]) {
                NSData *d = [NSData dataWithContentsOfFile:full];
                if (d.length >= kNibHeaderSize && memcmp(d.bytes, "NIBArchive", 10u) == 0)
                    return d;
            }
        }
    }
    return nil;
}

@end
