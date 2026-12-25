/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoMTL4Internal.h"

enum {
    kMTL4MaxSpecDepth = 8u,
    kMTL4MaxCacheEntries = 256u,
};

/* --- KidoMTL4CompilerTask --- */

@implementation KidoMTL4CompilerTask

- (instancetype)initWithCompiler:(id<MTL4Compiler>)compiler
{
    self = [super init];
    if (self) {
        _compiler = KMTL4_RETAIN(compiler);
        _status = (int32_t)MTL4CompilerTaskStatusScheduled;
        _group = dispatch_group_create();
        dispatch_group_enter(_group);
    }
    return self;
}

- (void)dealloc
{
    KMTL4_DISPATCH_RELEASE(_group);
    _group = NULL;
    KMTL4_RELEASE(_compiler);
    KMTL4_SUPER_DEALLOC();
}

- (id<MTL4Compiler>)compiler { return _compiler; }

- (MTL4CompilerTaskStatus)status
{
    return (MTL4CompilerTaskStatus)__atomic_load_n(&_status, __ATOMIC_ACQUIRE);
}

- (void)kidoMarkCompiling
{
    __atomic_store_n(&_status, (int32_t)MTL4CompilerTaskStatusCompiling, __ATOMIC_RELEASE);
}

- (void)kidoMarkFinished
{
    int32_t prev = __atomic_exchange_n(&_status, (int32_t)MTL4CompilerTaskStatusFinished, __ATOMIC_ACQ_REL);
    if (prev != (int32_t)MTL4CompilerTaskStatusFinished && _group)
        dispatch_group_leave(_group);
}

- (void)waitUntilCompleted
{
    if (_group)
        dispatch_group_wait(_group, DISPATCH_TIME_FOREVER);
}

@end

/* --- KidoMTL4Compiler --- */

@implementation KidoMTL4Compiler

- (instancetype)initWithDevice:(KidoMTLDevice *)device
                    descriptor:(MTL4CompilerDescriptor *)descriptor
                         error:(NSError **)error
{
    if (!device) {
        if (error)
            *error = KidoMakeError(MTLDeviceErrorDomain, KMTL_ERR_INVAL, NULL, 0, @"nil device");
        KMTL4_RELEASE(self);
        return nil;
    }
    self = [super init];
    if (self) {
        _device = KMTL4_RETAIN(device);
        _label = [descriptor.label copy];
        _pipelineDataSetSerializer = KMTL4_RETAIN(descriptor.pipelineDataSetSerializer);
        _computePsoCache = [[NSMutableDictionary alloc] init];
        _renderPsoCache = [[NSMutableDictionary alloc] init];
        pthread_mutex_init(&_cacheLock, NULL);
    }
    if (error)
        *error = nil;
    return self;
}

- (void)dealloc
{
    pthread_mutex_destroy(&_cacheLock);
    KMTL4_RELEASE(_computePsoCache);
    KMTL4_RELEASE(_renderPsoCache);
    KMTL4_RELEASE(_pipelineDataSetSerializer);
    KMTL4_RELEASE(_label);
    KMTL4_RELEASE(_device);
    KMTL4_SUPER_DEALLOC();
}

- (id<MTLDevice>)device { return _device; }
- (NSString *)label { return _label; }
- (id)pipelineDataSetSerializer { return _pipelineDataSetSerializer; }

/* Resolves MTL4LibraryFunctionDescriptor or nested MTL4SpecializedFunctionDescriptor to KidoMTLFunction. */
- (id)kidoResolveFunctionDescriptor:(MTL4FunctionDescriptor *)desc error:(NSError **)error
{
    if (!desc) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorFunctionNotFound,
                                   NULL, 0, @"missing function descriptor");
        return nil;
    }

    MTL4FunctionDescriptor *cur = desc;
    MTLFunctionConstantValues *constVals = nil;
    NSUInteger depth = 0;

    while ([cur isKindOfClass:[MTL4SpecializedFunctionDescriptor class]]) {
        if (++depth > kMTL4MaxSpecDepth) {
            if (error)
                *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal,
                                       NULL, 0, @"specialized function descriptor nesting limit exceeded");
            return nil;
        }
        MTL4SpecializedFunctionDescriptor *spec = (MTL4SpecializedFunctionDescriptor *)cur;
        if (!constVals && spec.constantValues)
            constVals = spec.constantValues;
        cur = spec.functionDescriptor;
    }

    if (![cur isKindOfClass:[MTL4LibraryFunctionDescriptor class]]) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorUnsupported,
                                   NULL, 0, @"unsupported MTL4FunctionDescriptor subclass");
        return nil;
    }

    MTL4LibraryFunctionDescriptor *libDesc = (MTL4LibraryFunctionDescriptor *)cur;
    id<MTLLibrary> library = libDesc.library;
    NSString *fnName = libDesc.name;
    if (!library || !fnName || [fnName length] == 0) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorFunctionNotFound,
                                   NULL, 0, @"missing library or function name");
        return nil;
    }

    id fn = nil;
    if (constVals) {
        fn = [library newFunctionWithName:fnName constantValues:constVals error:error];
    } else {
        fn = [library newFunctionWithName:fnName];
        if (!fn && error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorFunctionNotFound,
                                   NULL, 0, @"function not found in library");
    }
    return fn;
}

- (id<MTLLibrary>)newLibraryWithDescriptor:(MTL4LibraryDescriptor *)descriptor error:(NSError **)error
{
    if (!descriptor || !descriptor.source) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorCompileFailure,
                                   NULL, 0, @"missing shader source in MTL4LibraryDescriptor");
        return nil;
    }
    return [_device newLibraryWithSource:descriptor.source options:descriptor.options error:error];
}

- (NSString *)kidoComputeCacheKeyForFunction:(KidoMTLFunction *)fn
                                  descriptor:(MTL4ComputePipelineDescriptor *)desc
{
    return [NSString stringWithFormat:@"%llu:%lu:%d:%lu,%lu,%lu",
            (unsigned long long)[fn kidoHandle],
            (unsigned long)desc.maxTotalThreadsPerThreadgroup,
            desc.threadGroupSizeIsMultipleOfThreadExecutionWidth ? 1 : 0,
            (unsigned long)desc.requiredThreadsPerThreadgroup.width,
            (unsigned long)desc.requiredThreadsPerThreadgroup.height,
            (unsigned long)desc.requiredThreadsPerThreadgroup.depth];
}

- (id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTL4ComputePipelineDescriptor *)descriptor
                                                 compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                                               error:(NSError **)error
{
    (void)compilerTaskOptions;
    if (!descriptor || ![descriptor isKindOfClass:[MTL4ComputePipelineDescriptor class]]) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal,
                                   NULL, 0, @"invalid MTL4ComputePipelineDescriptor");
        return nil;
    }

    id fnObj = [self kidoResolveFunctionDescriptor:descriptor.computeFunctionDescriptor error:error];
    if (!fnObj)
        return nil;

    NSString *cacheKey = nil;
    if ([fnObj isKindOfClass:[KidoMTLFunction class]]) {
        cacheKey = [self kidoComputeCacheKeyForFunction:(KidoMTLFunction *)fnObj descriptor:descriptor];
        pthread_mutex_lock(&_cacheLock);
        id cached = [_computePsoCache objectForKey:cacheKey];
        if (cached) {
            id ret = KMTL4_RETAIN(cached);
            pthread_mutex_unlock(&_cacheLock);
            KMTL4_RELEASE(fnObj);
            if (error)
                *error = nil;
            return ret;
        }
        pthread_mutex_unlock(&_cacheLock);
    }

    MTLComputePipelineDescriptor *m3Desc = [[MTLComputePipelineDescriptor alloc] init];
    m3Desc.label = descriptor.label;
    m3Desc.computeFunction = fnObj;
    m3Desc.threadGroupSizeIsMultipleOfThreadExecutionWidth = descriptor.threadGroupSizeIsMultipleOfThreadExecutionWidth;
    m3Desc.maxTotalThreadsPerThreadgroup = descriptor.maxTotalThreadsPerThreadgroup;
    m3Desc.requiredThreadsPerThreadgroup = descriptor.requiredThreadsPerThreadgroup;

    id pso = [_device newComputePipelineStateWithDescriptor:m3Desc error:error];
    KMTL4_RELEASE(m3Desc);
    KMTL4_RELEASE(fnObj);

    if (pso && cacheKey) {
        pthread_mutex_lock(&_cacheLock);
        if ([_computePsoCache count] >= kMTL4MaxCacheEntries)
            [_computePsoCache removeAllObjects];
        [_computePsoCache setObject:pso forKey:cacheKey];
        pthread_mutex_unlock(&_cacheLock);
    }
    return pso;
}

- (id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTL4ComputePipelineDescriptor *)descriptor
                                            dynamicLinkingDescriptor:(id)dynamicLinkingDescriptor
                                                 compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                                               error:(NSError **)error
{
    (void)dynamicLinkingDescriptor;
    return [self newComputePipelineStateWithDescriptor:descriptor
                                   compilerTaskOptions:compilerTaskOptions
                                                 error:error];
}

- (NSString *)kidoRenderCacheKeyForVtx:(KidoMTLFunction *)vtx
                                  frag:(KidoMTLFunction *)frag
                            descriptor:(MTL4RenderPipelineDescriptor *)desc
{
    NSMutableString *key = [NSMutableString stringWithFormat:@"%llu:%llu:%lu:%ld:%ld:%d:%lu",
                            (unsigned long long)[vtx kidoHandle],
                            (unsigned long long)(frag ? [frag kidoHandle] : 0ULL),
                            (unsigned long)desc.rasterSampleCount,
                            (long)desc.alphaToCoverageState,
                            (long)desc.alphaToOneState,
                            desc.isRasterizationEnabled ? 1 : 0,
                            (unsigned long)desc.inputPrimitiveTopology];
    for (NSUInteger i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS; i++) {
        MTL4RenderPipelineColorAttachmentDescriptor *ca = [desc.colorAttachments kidoPeekAtIndex:i];
        if (!ca || ca.pixelFormat == MTLPixelFormatInvalid)
            continue;
        [key appendFormat:@"|c%lu:%lu,%ld,%lu,%lu,%lu,%lu,%lu,%lu,%lu",
         (unsigned long)i,
         (unsigned long)ca.pixelFormat,
         (long)ca.blendingState,
         (unsigned long)ca.sourceRGBBlendFactor,
         (unsigned long)ca.destinationRGBBlendFactor,
         (unsigned long)ca.rgbBlendOperation,
         (unsigned long)ca.sourceAlphaBlendFactor,
         (unsigned long)ca.destinationAlphaBlendFactor,
         (unsigned long)ca.alphaBlendOperation,
         (unsigned long)ca.writeMask];
    }
    MTLVertexDescriptor *vd = desc.vertexDescriptor;
    if (vd) {
        for (NSUInteger i = 0; i < KMTL_MAX_VERTEX_ATTRS; i++) {
            MTLVertexAttributeDescriptor *a = [vd.attributes kidoPeekAtIndex:i];
            if (a && a.format != MTLVertexFormatInvalid) {
                [key appendFormat:@"|a%lu:%lu,%lu,%lu",
                 (unsigned long)i, (unsigned long)a.format,
                 (unsigned long)a.offset, (unsigned long)a.bufferIndex];
            }
        }
        for (NSUInteger i = 0; i < KMTL_MAX_VERTEX_LAYOUTS; i++) {
            MTLVertexBufferLayoutDescriptor *l = [vd.layouts kidoPeekAtIndex:i];
            if (l && l.stride > 0) {
                [key appendFormat:@"|l%lu:%lu,%lu,%lu",
                 (unsigned long)i, (unsigned long)l.stride,
                 (unsigned long)l.stepFunction, (unsigned long)l.stepRate];
            }
        }
    }
    return key;
}

- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTL4PipelineDescriptor *)descriptor
                                               compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                                             error:(NSError **)error
{
    (void)compilerTaskOptions;
    if (![_device kidoSupportsGraphics]) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorUnsupported,
                                   NULL, 0, @"Metal 4 graphics is not supported on this device");
        return nil;
    }
    if (!descriptor || ![descriptor isKindOfClass:[MTL4RenderPipelineDescriptor class]]) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal,
                                   NULL, 0, @"expected MTL4RenderPipelineDescriptor");
        return nil;
    }

    MTL4RenderPipelineDescriptor *r4 = (MTL4RenderPipelineDescriptor *)descriptor;
    id vtxFn = [self kidoResolveFunctionDescriptor:r4.vertexFunctionDescriptor error:error];
    if (!vtxFn)
        return nil;

    id fragFn = nil;
    if (r4.fragmentFunctionDescriptor) {
        fragFn = [self kidoResolveFunctionDescriptor:r4.fragmentFunctionDescriptor error:error];
        if (!fragFn) {
            KMTL4_RELEASE(vtxFn);
            return nil;
        }
    }

    NSString *cacheKey = nil;
    if ([vtxFn isKindOfClass:[KidoMTLFunction class]] &&
        (!fragFn || [fragFn isKindOfClass:[KidoMTLFunction class]])) {
        cacheKey = [self kidoRenderCacheKeyForVtx:(KidoMTLFunction *)vtxFn
                                             frag:(KidoMTLFunction *)fragFn
                                       descriptor:r4];
        pthread_mutex_lock(&_cacheLock);
        id cached = [_renderPsoCache objectForKey:cacheKey];
        if (cached) {
            id ret = KMTL4_RETAIN(cached);
            pthread_mutex_unlock(&_cacheLock);
            KMTL4_RELEASE(fragFn);
            KMTL4_RELEASE(vtxFn);
            if (error)
                *error = nil;
            return ret;
        }
        pthread_mutex_unlock(&_cacheLock);
    }

    MTLRenderPipelineDescriptor *m3 = [[MTLRenderPipelineDescriptor alloc] init];
    m3.label = r4.label;
    m3.vertexFunction = vtxFn;
    m3.fragmentFunction = fragFn;
    m3.vertexDescriptor = r4.vertexDescriptor;
    m3.rasterSampleCount = r4.rasterSampleCount > 0 ? r4.rasterSampleCount : 1;
    m3.alphaToCoverageEnabled = (r4.alphaToCoverageState == MTL4AlphaToCoverageStateEnabled);
    m3.alphaToOneEnabled = (r4.alphaToOneState == MTL4AlphaToOneStateEnabled);
    m3.rasterizationEnabled = r4.isRasterizationEnabled;
    m3.inputPrimitiveTopology = r4.inputPrimitiveTopology;

    for (NSUInteger i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS; i++) {
        MTL4RenderPipelineColorAttachmentDescriptor *src = [r4.colorAttachments kidoPeekAtIndex:i];
        if (!src || src.pixelFormat == MTLPixelFormatInvalid)
            continue;
        MTLRenderPipelineColorAttachmentDescriptor *dst = m3.colorAttachments[i];
        dst.pixelFormat = src.pixelFormat;
        dst.blendingEnabled = (src.blendingState == MTL4BlendStateEnabled);
        dst.sourceRGBBlendFactor = src.sourceRGBBlendFactor;
        dst.destinationRGBBlendFactor = src.destinationRGBBlendFactor;
        dst.rgbBlendOperation = src.rgbBlendOperation;
        dst.sourceAlphaBlendFactor = src.sourceAlphaBlendFactor;
        dst.destinationAlphaBlendFactor = src.destinationAlphaBlendFactor;
        dst.alphaBlendOperation = src.alphaBlendOperation;
        dst.writeMask = src.writeMask;
    }

    id pso = [_device newRenderPipelineStateWithDescriptor:m3 error:error];
    KMTL4_RELEASE(m3);
    KMTL4_RELEASE(fragFn);
    KMTL4_RELEASE(vtxFn);

    if (pso && cacheKey) {
        pthread_mutex_lock(&_cacheLock);
        if ([_renderPsoCache count] >= kMTL4MaxCacheEntries)
            [_renderPsoCache removeAllObjects];
        [_renderPsoCache setObject:pso forKey:cacheKey];
        pthread_mutex_unlock(&_cacheLock);
    }
    return pso;
}

- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTL4PipelineDescriptor *)descriptor
                                          dynamicLinkingDescriptor:(id)dynamicLinkingDescriptor
                                               compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                                             error:(NSError **)error
{
    (void)dynamicLinkingDescriptor;
    return [self newRenderPipelineStateWithDescriptor:descriptor
                                  compilerTaskOptions:compilerTaskOptions
                                                error:error];
}

- (id<MTLRenderPipelineState>)newRenderPipelineStateBySpecializationWithDescriptor:(MTL4PipelineDescriptor *)descriptor
                                                                          pipeline:(id<MTLRenderPipelineState>)pipeline
                                                                             error:(NSError **)error
{
    if (!pipeline) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal,
                                   NULL, 0, @"missing base render pipeline");
        return nil;
    }
    return [self newRenderPipelineStateWithDescriptor:descriptor compilerTaskOptions:nil error:error];
}

/* --- Asynchronous Compilation Tasks --- */

- (id<MTL4CompilerTask>)newLibraryWithDescriptor:(MTL4LibraryDescriptor *)descriptor
                               completionHandler:(MTLNewLibraryCompletionHandler)completionHandler
{
    KidoMTL4CompilerTask *task = [[KidoMTL4CompilerTask alloc] initWithCompiler:self];
    MTL4LibraryDescriptor *descCopy = [descriptor copy];
    MTLNewLibraryCompletionHandler cb = completionHandler ? KMTL4_BLOCK_COPY(completionHandler) : nil;
    id selfHold = KMTL4_RETAIN(self);
    KidoMTL4CompilerTask *taskHold = KMTL4_RETAIN(task);

    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            [taskHold kidoMarkCompiling];
            NSError *err = nil;
            id<MTLLibrary> lib = [selfHold newLibraryWithDescriptor:descCopy error:&err];
            [taskHold kidoMarkFinished];
            if (cb)
                cb(lib, err);
            KMTL4_RELEASE(lib);
            KMTL4_RELEASE(descCopy);
            if (cb)
                KMTL4_BLOCK_RELEASE(cb);
            KMTL4_RELEASE(taskHold);
            KMTL4_RELEASE(selfHold);
        }
    });
    return task;
}

- (id<MTL4CompilerTask>)newComputePipelineStateWithDescriptor:(MTL4ComputePipelineDescriptor *)descriptor
                                          compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                            completionHandler:(MTLNewComputePipelineStateCompletionHandler)completionHandler
{
    KidoMTL4CompilerTask *task = [[KidoMTL4CompilerTask alloc] initWithCompiler:self];
    MTL4ComputePipelineDescriptor *descCopy = [descriptor copy];
    MTL4CompilerTaskOptions *optsCopy = [compilerTaskOptions copy];
    MTLNewComputePipelineStateCompletionHandler cb = completionHandler ? KMTL4_BLOCK_COPY(completionHandler) : nil;
    id selfHold = KMTL4_RETAIN(self);
    KidoMTL4CompilerTask *taskHold = KMTL4_RETAIN(task);

    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            [taskHold kidoMarkCompiling];
            NSError *err = nil;
            id<MTLComputePipelineState> pso = [selfHold newComputePipelineStateWithDescriptor:descCopy
                                                                          compilerTaskOptions:optsCopy
                                                                                        error:&err];
            [taskHold kidoMarkFinished];
            if (cb)
                cb(pso, err);
            KMTL4_RELEASE(pso);
            KMTL4_RELEASE(optsCopy);
            KMTL4_RELEASE(descCopy);
            if (cb)
                KMTL4_BLOCK_RELEASE(cb);
            KMTL4_RELEASE(taskHold);
            KMTL4_RELEASE(selfHold);
        }
    });
    return task;
}

- (id<MTL4CompilerTask>)newComputePipelineStateWithDescriptor:(MTL4ComputePipelineDescriptor *)descriptor
                                     dynamicLinkingDescriptor:(id)dynamicLinkingDescriptor
                                          compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                            completionHandler:(MTLNewComputePipelineStateCompletionHandler)completionHandler
{
    (void)dynamicLinkingDescriptor;
    return [self newComputePipelineStateWithDescriptor:descriptor
                                   compilerTaskOptions:compilerTaskOptions
                                     completionHandler:completionHandler];
}

- (id<MTL4CompilerTask>)newRenderPipelineStateWithDescriptor:(MTL4PipelineDescriptor *)descriptor
                                         compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                           completionHandler:(MTLNewRenderPipelineStateCompletionHandler)completionHandler
{
    KidoMTL4CompilerTask *task = [[KidoMTL4CompilerTask alloc] initWithCompiler:self];
    MTL4PipelineDescriptor *descCopy = [descriptor copy];
    MTL4CompilerTaskOptions *optsCopy = [compilerTaskOptions copy];
    MTLNewRenderPipelineStateCompletionHandler cb = completionHandler ? KMTL4_BLOCK_COPY(completionHandler) : nil;
    id selfHold = KMTL4_RETAIN(self);
    KidoMTL4CompilerTask *taskHold = KMTL4_RETAIN(task);

    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            [taskHold kidoMarkCompiling];
            NSError *err = nil;
            id<MTLRenderPipelineState> pso = [selfHold newRenderPipelineStateWithDescriptor:descCopy
                                                                        compilerTaskOptions:optsCopy
                                                                                      error:&err];
            [taskHold kidoMarkFinished];
            if (cb)
                cb(pso, err);
            KMTL4_RELEASE(pso);
            KMTL4_RELEASE(optsCopy);
            KMTL4_RELEASE(descCopy);
            if (cb)
                KMTL4_BLOCK_RELEASE(cb);
            KMTL4_RELEASE(taskHold);
            KMTL4_RELEASE(selfHold);
        }
    });
    return task;
}

- (id<MTL4CompilerTask>)newRenderPipelineStateWithDescriptor:(MTL4PipelineDescriptor *)descriptor
                                    dynamicLinkingDescriptor:(id)dynamicLinkingDescriptor
                                         compilerTaskOptions:(MTL4CompilerTaskOptions *)compilerTaskOptions
                                           completionHandler:(MTLNewRenderPipelineStateCompletionHandler)completionHandler
{
    (void)dynamicLinkingDescriptor;
    return [self newRenderPipelineStateWithDescriptor:descriptor
                                  compilerTaskOptions:compilerTaskOptions
                                    completionHandler:completionHandler];
}

@end
