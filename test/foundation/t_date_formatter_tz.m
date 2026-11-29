/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host and guest unit test for NSDateFormatter -timeZone / -setTimeZone:
 * and NSTimeZone IANA zoneinfo resolution across multiple time zones.
 */
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>

int
main(void)
{
    @autoreleasepool {
        /* Fixed instant: 2026-01-15 12:34:56 UTC (Unix 1768480496). */
        NSDate *fixed = [NSDate dateWithTimeIntervalSince1970:1768480496.0];
        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        [df setLocale:[[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"] autorelease]];
        [df setDateFormat:@"yyyy-MM-dd HH:mm:ss"];

        /* Verify default timeZone is non-nil before explicit setter */
        assert([df timeZone] != nil);

        NSTimeZone *utc = [NSTimeZone timeZoneWithName:@"UTC"];
        NSTimeZone *tokyo = [NSTimeZone timeZoneWithName:@"Asia/Tokyo"];
        NSTimeZone *london = [NSTimeZone timeZoneWithName:@"Europe/London"];
        NSTimeZone *ny = [NSTimeZone timeZoneWithName:@"America/New_York"];
        assert(utc != nil && tokyo != nil && london != nil && ny != nil);

        [df setTimeZone:utc];
        assert([[df timeZone] isEqualToTimeZone:utc]);
        assert([[df stringFromDate:fixed] isEqualToString:@"2026-01-15 12:34:56"]);

        [df setTimeZone:tokyo];
        assert([[df timeZone] isEqualToTimeZone:tokyo]);
        assert([[df stringFromDate:fixed] isEqualToString:@"2026-01-15 21:34:56"]);

        [df setTimeZone:london];
        assert([[df stringFromDate:fixed] isEqualToString:@"2026-01-15 12:34:56"]);

        [df setTimeZone:ny];
        assert([[df stringFromDate:fixed] isEqualToString:@"2026-01-15 07:34:56"]);

        /* Resetting to nil restores default timeZone and invalidates cache even when nil -> nil */
        NSTimeZone *origDefault = [[NSTimeZone defaultTimeZone] retain];
        [df setTimeZone:nil];
        assert([df timeZone] != nil);
        assert([[df timeZone] isEqualToTimeZone:origDefault]);
        [NSTimeZone setDefaultTimeZone:tokyo];
        [df setTimeZone:nil];
        assert([[df stringFromDate:fixed] isEqualToString:@"2026-01-15 21:34:56"]);
        [NSTimeZone setDefaultTimeZone:utc];
        [df setTimeZone:nil];
        assert([[df stringFromDate:fixed] isEqualToString:@"2026-01-15 12:34:56"]);
        [NSTimeZone setDefaultTimeZone:origDefault];
        [origDefault release];

        NSArray *known = [NSTimeZone knownTimeZoneNames];
        assert([known count] > 100);
        assert([known containsObject:@"Asia/Tokyo"]);
        assert([known containsObject:@"America/New_York"]);
        assert([known containsObject:@"Europe/London"]);

        [df release];
    }
    printf("t_date_formatter_tz: PASS\n");
    return 0;
}
