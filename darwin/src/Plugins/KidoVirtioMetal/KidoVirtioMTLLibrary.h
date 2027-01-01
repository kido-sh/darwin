/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#pragma once

#import "KidoVirtioMTLDevice.h"

/* Cached materialized AIR function entry. */
typedef struct KidoVirtioMTLFuncCacheEntry {
    uint64_t keyHash;
    uint64_t bitcodeLen;
    char *fnName;
    uint64_t libHandle;
    uint64_t fnHandle;
} KidoVirtioMTLFuncCacheEntry;

/* Raw AIR bitcode entry for multi-function MTLB packaging (entry + linked visible functions). */
typedef struct KidoVirtioMTLAIRFuncBlob {
    const uint8_t *bitcode;
    size_t bitcodeLen;
    const char *fnName;
    uint32_t mtlFnType;
} KidoVirtioMTLAIRFuncBlob;

/* Wrap raw LLVM AIR bitcode into a minimal 1-function Apple MTLB archive. */
uint8_t *KidoVirtioMTLWrapRawAIRToMTLB(const uint8_t *bitcode, size_t bitcodeLen,
                                       const char *fnName, uint32_t mtlFnType,
                                       size_t *outLen);

/* Wrap one or more raw LLVM AIR bitcode functions into an Apple MTLB v1.2 archive. */
uint8_t *KidoVirtioMTLWrapAIRFunctionsToMTLB(const KidoVirtioMTLAIRFuncBlob *funcs,
                                             size_t count,
                                             size_t *outLen);

/* Stitching reflection serialization helper (CoreImage compatibility). */
void *KidoVirtioMTLBuildStitchingReflection(const uint8_t *bitcode, size_t bitcodeLen,
                                            const char *fnName, size_t *outLen);

@interface KidoVirtioMTLCompiler : NSObject {
@public
    KVM_UNSAFE KidoVirtioMTLDevice *_device;
}
- (id)device;
- (uint64_t)compilerFlags;
- (void)reflectionWithFunction:(id)fn
                       options:(NSUInteger)opts
                          sync:(BOOL)sync
             completionHandler:(void (^)(NSUInteger status, id data, id error))handler;
@end

@interface KidoVirtioMTLDevice (KidoVirtioMTLLibrary)
- (id)newDefaultLibrary;
- (id)newDefaultLibraryWithBundle:(NSBundle *)bundle error:(NSError **)error;
- (id)newLibraryWithSource:(NSString *)source options:(id)options error:(NSError **)error;
- (void)newLibraryWithSource:(NSString *)source
                     options:(id)options
           completionHandler:(void (^)(id, NSError *))completionHandler;
- (id)newLibraryWithData:(dispatch_data_t)data error:(NSError **)error;
- (id)newLibraryWithFile:(NSString *)filepath error:(NSError **)error;
- (id)newLibraryWithURL:(NSURL *)url error:(NSError **)error;
- (id)newLibraryWithDescriptor:(id)descriptor error:(NSError **)error;
- (id)newLibraryWithDescriptorSPI:(id)descriptor error:(NSError **)error;
- (void)newLibraryWithDescriptor:(id)descriptor completionHandler:(void (^)(id, NSError *))completionHandler;
- (id)newLibraryWithStitchedDescriptor:(id)descriptor error:(NSError **)error;
- (id)newLibraryWithStitchedDescriptorSPI:(id)descriptor error:(NSError **)error;
- (void)newLibraryWithStitchedDescriptor:(id)descriptor completionHandler:(void (^)(id, NSError *))completionHandler;
- (id)newLibraryWithCIFilters:(id)filters imageFilterFunctionInfo:(const void *)info error:(NSError **)error;
- (id)newLibraryWithImageFilterFunctionsSPI:(id)filters imageFilterFunctionInfo:(const void *)info error:(NSError **)error;
- (uint64_t)kidoMaterializeFunctionHandle:(id)fn error:(NSError **)err;
- (uint64_t)kidoMaterializeFunctionHandle:(id)fn expectedType:(uint32_t)expectedType error:(NSError **)err;
- (uint64_t)kidoMaterializeFunctionHandle:(id)fn
                             expectedType:(uint32_t)expectedType
                          linkedFunctions:(id)linkedFunctions
                                    error:(NSError **)err;
- (void)kidoDestroyFunctionCache;
@end
