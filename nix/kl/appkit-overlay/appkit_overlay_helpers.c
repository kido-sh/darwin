/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "appkit_helpers.h"

extern int NSApplicationMain(int argc, const char * _Nullable argv[_Nonnull]);

__attribute__((visibility("hidden")))
int32_t kido_ak_application_main(int32_t argc, char * _Nullable * _Nonnull argv) {
    return (int32_t)NSApplicationMain((int)argc, (const char * _Nullable *)argv);
}

__attribute__((visibility("default")))
void _swift_FORCE_LOAD_$_swiftAppKit(void) {}
