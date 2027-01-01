/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#pragma once

#import "KidoVirtioMTLDevice.h"

struct KvmCompWatcher;

void KvmCompWatcherShutdown(struct KvmCompWatcher *w);

@interface KidoVirtioMTLDevice (KidoVirtioMTLCompletion)
- (void)kidoEnqueueAsyncCompletion:(id)cmdBuf;
- (void)kidoDrainAsyncCompletionsForQueue:(id)queue;
@end
