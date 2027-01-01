/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 *
 * Host unit test runner for KidoVirtioMetal.bundle (_MTLDevice plugin).
 * Runs under both MRC and ARC with ASan+UBSan via `make test`.
 */
#import "KidoVirtioMetalTestCommon.h"

int
main(void)
{
    KvmRunCoreTests();
    KvmRunCoherenceTests();
    KvmRunTransferTests();
    KvmRunCompletionTests();
    KvmRunGLIRTests();
    KvmRunHeapAliasingTests();

    printf("KidoVirtioMetalPluginTest: ALL PASSED\n");
    return 0;
}
