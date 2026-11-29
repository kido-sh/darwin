/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
extern void NSLog(void *format, ...);

__attribute__((visibility("default")))
void _swift_FORCE_LOAD_$_swiftFoundation(void) {}

__attribute__((visibility("hidden")))
void kido_nslog_fmt_cstr(void *fmtNSString, const char *utf8)
{
    if (fmtNSString && utf8)
        NSLog(fmtNSString, utf8);
}
