/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * PureDarwin-safe deterministic JSON encoder for Minato & Mio.
 * Handles CFBooleanRef (__NSCFBoolean) directly without calling -objCType,
 * avoiding a PureDarwin Foundation NSJSONSerialization writer quirk.
 */
#pragma once

#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static inline void mio_json_write_str(NSString *str, NSMutableData *out)
{
    NSData *utf8 = [str dataUsingEncoding:NSUTF8StringEncoding];
    const uint8_t *p = utf8 ? (const uint8_t *)utf8.bytes : NULL;
    size_t len = utf8 ? utf8.length : 0u;
    [out appendBytes:"\"" length:1];
    for (size_t i = 0; i < len; i++) {
        uint8_t c = p[i];
        switch (c) {
        case '"':  [out appendBytes:"\\\"" length:2]; break;
        case '\\': [out appendBytes:"\\\\" length:2]; break;
        case '\b': [out appendBytes:"\\b" length:2]; break;
        case '\f': [out appendBytes:"\\f" length:2]; break;
        case '\n': [out appendBytes:"\\n" length:2]; break;
        case '\r': [out appendBytes:"\\r" length:2]; break;
        case '\t': [out appendBytes:"\\t" length:2]; break;
        default:
            if (c < 0x20u) {
                char esc[8];
                snprintf(esc, sizeof(esc), "\\u%04x", (unsigned)c);
                [out appendBytes:esc length:6];
            } else {
                [out appendBytes:&c length:1];
            }
            break;
        }
    }
    [out appendBytes:"\"" length:1];
}

static inline BOOL mio_json_write_val(id obj, NSMutableData *out)
{
    if (!obj || [obj isKindOfClass:[NSNull class]]) {
        [out appendBytes:"null" length:4];
        return YES;
    }
    if ((__bridge CFTypeRef)obj == kCFBooleanTrue) {
        [out appendBytes:"true" length:4];
        return YES;
    }
    if ((__bridge CFTypeRef)obj == kCFBooleanFalse) {
        [out appendBytes:"false" length:5];
        return YES;
    }
    if ([obj isKindOfClass:[NSString class]]) {
        mio_json_write_str((NSString *)obj, out);
        return YES;
    }
    if ([obj isKindOfClass:[NSNumber class]]) {
        NSNumber *num = (NSNumber *)obj;
        if ([num respondsToSelector:@selector(objCType)]) {
            const char *t = [num objCType];
            if (t && (*t == 'c' || *t == 'B')) {
                const char *lit = [num boolValue] ? "true" : "false";
                [out appendBytes:lit length:strlen(lit)];
                return YES;
            }
            if (t && (*t == 'f' || *t == 'd')) {
                double d = [num doubleValue];
                if (!isfinite(d)) d = 0.0;
                char buf[64];
                int n = snprintf(buf, sizeof(buf), "%.6g", d);
                if (n > 0) [out appendBytes:buf length:(size_t)n];
                return YES;
            }
            if (t && (*t == 'Q' || *t == 'L' || *t == 'I')) {
                char buf[64];
                int n = snprintf(buf, sizeof(buf), "%llu", [num unsignedLongLongValue]);
                if (n > 0) [out appendBytes:buf length:(size_t)n];
                return YES;
            }
        }
        char buf[64];
        int n = snprintf(buf, sizeof(buf), "%lld", [num longLongValue]);
        if (n > 0) [out appendBytes:buf length:(size_t)n];
        return YES;
    }
    if ([obj isKindOfClass:[NSArray class]]) {
        [out appendBytes:"[" length:1];
        NSArray *arr = (NSArray *)obj;
        for (NSUInteger i = 0; i < arr.count; i++) {
            if (i > 0) [out appendBytes:"," length:1];
            if (!mio_json_write_val(arr[i], out))
                return NO;
        }
        [out appendBytes:"]" length:1];
        return YES;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        [out appendBytes:"{" length:1];
        NSDictionary *dict = (NSDictionary *)obj;
        NSArray *keys = [[dict allKeys] sortedArrayUsingSelector:@selector(compare:)];
        for (NSUInteger i = 0; i < keys.count; i++) {
            id k = keys[i];
            if (![k isKindOfClass:[NSString class]])
                return NO;
            if (i > 0) [out appendBytes:"," length:1];
            mio_json_write_str((NSString *)k, out);
            [out appendBytes:":" length:1];
            if (!mio_json_write_val([dict objectForKey:k], out))
                return NO;
        }
        [out appendBytes:"}" length:1];
        return YES;
    }
    return NO;
}

static inline NSData *mio_json_encode(id obj)
{
    NSMutableData *out = [NSMutableData dataWithCapacity:256];
    if (!mio_json_write_val(obj, out))
        return nil;
    return out;
}
