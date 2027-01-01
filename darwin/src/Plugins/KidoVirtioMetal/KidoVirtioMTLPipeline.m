/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMTLPipeline.h"
#import "KidoVirtioMTLGLIR.h"
#import "KidoVirtioMTLLibrary.h"
#import "KidoVirtioMTLResources.h"
#import "KidoVirtioMTLTransport.h"
#include <stdlib.h>
#include <string.h>

@interface NSObject (KidoVirtioMTLPipelineSPI)
- (NSString *)label;
- (id)binaryArchives;
- (id)computeFunction;
- (id)vertexFunction;
- (id)fragmentFunction;
- (id)linkedFunctions;
- (id)vertexLinkedFunctions;
- (id)fragmentLinkedFunctions;
- (id)vertexDescriptor;
- (id)attributes;
- (id)layouts;
- (id)colorAttachments;
- (id)objectAtIndexedSubscript:(NSUInteger)idx;
- (NSUInteger)pixelFormat;
- (NSUInteger)sampleCount;
- (NSUInteger)rasterSampleCount;
- (NSUInteger)depthAttachmentPixelFormat;
- (NSUInteger)stencilAttachmentPixelFormat;
- (NSUInteger)inputPrimitiveTopology;
- (BOOL)isAlphaToCoverageEnabled;
- (BOOL)isAlphaToOneEnabled;
- (BOOL)isRasterizationEnabled;
- (uint32_t)writeMask;
- (BOOL)isBlendingEnabled;
- (NSUInteger)rgbBlendOperation;
- (NSUInteger)alphaBlendOperation;
- (NSUInteger)sourceRGBBlendFactor;
- (NSUInteger)destinationRGBBlendFactor;
- (NSUInteger)sourceAlphaBlendFactor;
- (NSUInteger)destinationAlphaBlendFactor;
- (NSUInteger)format;
- (NSUInteger)offset;
- (NSUInteger)bufferIndex;
- (NSUInteger)stride;
- (NSUInteger)stepFunction;
- (NSUInteger)stepRate;
@end

/* --- KidoVirtioMTLComputePipelineState --- */

@implementation KidoVirtioMTLComputePipelineState

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
                        handle:(uint64_t)handle
                    maxThreads:(NSUInteger)maxThreads
                     execWidth:(NSUInteger)execWidth
                   staticTgMem:(NSUInteger)staticTgMem
{
    self = [super init];
    if (!self)
        return nil;
    _device = KVM_RETAIN(device);
    _handle = handle;
    _maxTotalThreadsPerThreadgroup = maxThreads > 0 ? maxThreads : KVM_DEF_TG_MAX_XY;
    _threadExecutionWidth = execWidth > 0 ? execWidth : KVM_DEF_EXEC_WIDTH;
    _staticThreadgroupMemoryLength = staticTgMem;
    return self;
}

- (void)dealloc
{
    if (_device && _handle != 0) {
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_DESTROY_PIPELINE;
        req.handle = _handle;
        [_device kidoRPC:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        _handle = 0;
    }
    KVM_RELEASE(_label);
    KVM_RELEASE(_device);
    KVM_SUPER_DEALLOC();
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLComputePipelineState") == 0 || strcmp(pn, "MTLComputePipelineStateSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (uint64_t)kidoHandle { return _handle; }
- (id)device { return _device; }
- (NSUInteger)maxTotalThreadsPerThreadgroup { return _maxTotalThreadsPerThreadgroup; }
- (NSUInteger)threadExecutionWidth { return _threadExecutionWidth; }
- (NSUInteger)staticThreadgroupMemoryLength { return _staticThreadgroupMemoryLength; }
- (NSUInteger)imageblockMemoryLengthForDimensions:(MTLSize)dims { (void)dims; return 0u; }
- (BOOL)supportIndirectCommandBuffers { return NO; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }

@end

/* --- KidoVirtioMTLRenderPipelineState --- */

@implementation KidoVirtioMTLRenderPipelineState

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device handle:(uint64_t)handle
{
    self = [super init];
    if (!self)
        return nil;
    _device = KVM_RETAIN(device);
    _handle = handle;
    return self;
}

- (void)dealloc
{
    if (_device && _handle != 0) {
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_DESTROY_RENDER_PIPELINE;
        req.handle = _handle;
        [_device kidoRPC:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        _handle = 0;
    }
    KVM_RELEASE(_label);
    KVM_RELEASE(_device);
    KVM_SUPER_DEALLOC();
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLRenderPipelineState") == 0 || strcmp(pn, "MTLRenderPipelineStateSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (uint64_t)kidoHandle { return _handle; }
- (id)device { return _device; }
- (NSUInteger)maxTotalThreadsPerThreadgroup { return KVM_DEF_TG_MAX_XY; }
- (BOOL)threadgroupSizeMatchesTileSize { return NO; }
- (BOOL)supportIndirectCommandBuffers { return NO; }
- (NSUInteger)imageblockSampleLength { return 0u; }
- (NSUInteger)imageblockMemoryLengthForDimensions:(MTLSize)dims { (void)dims; return 0u; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }

@end

static BOOL
KvmCheckBinaryArchiveMiss(KidoVirtioMTLDevice *dev, id descriptor, NSUInteger options, NSError **error)
{
    if ((options & KVM_OPT_FAIL_ON_ARCHIVE_MISS) == 0u || !descriptor)
        return NO;
    const char *prog = getprogname();
    if (prog && strcmp(prog, "WindowServer") == 0)
        return NO;
    NSArray *archives = (NSArray *)KvmGetObj(descriptor, @selector(binaryArchives));
    NSUInteger count = archives ? [archives count] : 0u;
    if (count == 0u)
        return NO;
    for (NSUInteger i = 0u; i < count; i++) {
        id item = [archives objectAtIndex:i];
        if ([item isKindOfClass:[KidoVirtioMTLBinaryArchive class]] &&
            ((KidoVirtioMTLBinaryArchive *)item)->_filled) {
            return NO;
        }
    }
    if (error)
        *error = [dev kidoErrorWithCode:3 message:"Unable to find the pipeline functions in binary archives."];
    return YES;
}

/* --- KidoVirtioMTLDevice (KidoVirtioMTLPipeline) --- */

@implementation KidoVirtioMTLDevice (KidoVirtioMTLPipeline)

- (id)newComputePipelineStateWithFunction:(id)computeFunction error:(NSError **)error
{
    return [self newComputePipelineStateWithFunction:computeFunction options:0 reflection:NULL error:error];
}

- (id)kidoNewComputePipelineStateWithFunction:(id)computeFunction
                              linkedFunctions:(id)linkedFunctions
                                      options:(NSUInteger)options
                                   reflection:(id *)reflection
                                        error:(NSError **)error
{
    (void)options;
    if (reflection)
        *reflection = nil;

    uint64_t fnHandle = [self kidoMaterializeFunctionHandle:computeFunction
                                               expectedType:KVM_FN_TYPE_KERNEL
                                            linkedFunctions:linkedFunctions
                                                      error:error];
    if (fnHandle == 0)
        return nil;

    char errOut[KVM_ERR_BUF_CAP];
    memset(errOut, 0, sizeof(errOut));
    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_COMPUTE_PIPELINE;
    req.handle = fnHandle;

    kern_return_t kr = [self kidoRPC:&req
                               inBuf:NULL
                               inLen:0
                                resp:&resp
                              outBuf:errOut
                              outCap:(uint32_t)(sizeof(errOut) - 1u)];
    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0) {
        if (error) {
            errOut[sizeof(errOut) - 1u] = '\0';
            *error = [self kidoErrorWithCode:2 message:(errOut[0] ? errOut : "CREATE_COMPUTE_PIPELINE failed")];
        }
        return nil;
    }

    NSUInteger maxThreads = (NSUInteger)(resp.arg0 & 0xFFFFFFFFULL);
    NSUInteger execWidth = (NSUInteger)(resp.arg0 >> 32);
    NSUInteger staticTg = (NSUInteger)resp.arg1;
    return [[KidoVirtioMTLComputePipelineState alloc] initWithDevice:self
                                                              handle:resp.handle
                                                          maxThreads:maxThreads
                                                           execWidth:execWidth
                                                         staticTgMem:staticTg];
}

- (id)newComputePipelineStateWithFunction:(id)computeFunction
                                  options:(NSUInteger)options
                               reflection:(id *)reflection
                                    error:(NSError **)error
{
    return [self kidoNewComputePipelineStateWithFunction:computeFunction
                                         linkedFunctions:nil
                                                 options:options
                                              reflection:reflection
                                                   error:error];
}

- (void)newComputePipelineStateWithFunction:(id)computeFunction
                          completionHandler:(void (^)(id, NSError *))completionHandler
{
    NSError *err = nil;
    id pso = [self newComputePipelineStateWithFunction:computeFunction error:&err];
    if (completionHandler)
        completionHandler(pso, err);
    KVM_RELEASE(pso);
}

- (void)newComputePipelineStateWithFunction:(id)computeFunction
                                    options:(NSUInteger)options
                          completionHandler:(void (^)(id, id, NSError *))completionHandler
{
    NSError *err = nil;
    id refl = nil;
    id pso = [self newComputePipelineStateWithFunction:computeFunction options:options reflection:&refl error:&err];
    if (completionHandler)
        completionHandler(pso, refl, err);
    KVM_RELEASE(pso);
}

- (id)newComputePipelineStateWithDescriptor:(id)descriptor error:(NSError **)error
{
    return [self newComputePipelineStateWithDescriptor:descriptor options:0 reflection:NULL error:error];
}

- (id)newComputePipelineStateWithDescriptor:(id)descriptor
                                    options:(NSUInteger)options
                                 reflection:(id *)reflection
                                      error:(NSError **)error
{
    if (KvmCheckBinaryArchiveMiss(self, descriptor, options, error)) {
        if (reflection)
            *reflection = nil;
        return nil;
    }
    id fn = KvmGetObj(descriptor, @selector(computeFunction));
    id linked = KvmGetObj(descriptor, @selector(linkedFunctions));
    KidoVirtioMTLComputePipelineState *pso =
        [self kidoNewComputePipelineStateWithFunction:fn
                                      linkedFunctions:linked
                                              options:options
                                           reflection:reflection
                                                error:error];
    if (pso) {
        NSString *lbl = KvmGetObj(descriptor, @selector(label));
        if (lbl)
            [pso setLabel:lbl];
    }
    return pso;
}

- (void)newComputePipelineStateWithDescriptor:(id)descriptor
                            completionHandler:(void (^)(id, NSError *))completionHandler
{
    NSError *err = nil;
    id pso = [self newComputePipelineStateWithDescriptor:descriptor error:&err];
    if (completionHandler)
        completionHandler(pso, err);
    KVM_RELEASE(pso);
}

- (void)newComputePipelineStateWithDescriptor:(id)descriptor
                                      options:(NSUInteger)options
                            completionHandler:(void (^)(id, id, NSError *))completionHandler
{
    NSError *err = nil;
    id refl = nil;
    id pso = [self newComputePipelineStateWithDescriptor:descriptor options:options reflection:&refl error:&err];
    if (completionHandler)
        completionHandler(pso, refl, err);
    KVM_RELEASE(pso);
}

- (id)newRenderPipelineStateWithDescriptor:(id)descriptor error:(NSError **)error
{
    return [self newRenderPipelineStateWithDescriptor:descriptor options:0 reflection:NULL error:error];
}

- (id)newRenderPipelineStateWithDescriptor:(id)descriptor
                                   options:(NSUInteger)options
                                reflection:(id *)reflection
                                     error:(NSError **)error
{
    if (reflection)
        *reflection = nil;
    if (![self kidoSupportsGraphics] || !descriptor) {
        if (error) *error = [self kidoErrorWithCode:1 message:"graphics unsupported or nil render pipeline descriptor"];
        return nil;
    }
    if (KvmCheckBinaryArchiveMiss(self, descriptor, options, error))
        return nil;

    id vf = KvmGetObj(descriptor, @selector(vertexFunction));
    id ff = KvmGetObj(descriptor, @selector(fragmentFunction));
    id vLinked = KvmGetObj(descriptor, @selector(vertexLinkedFunctions));
    id fLinked = KvmGetObj(descriptor, @selector(fragmentLinkedFunctions));
    uint64_t vh = [self kidoMaterializeFunctionHandle:vf
                                         expectedType:KVM_FN_TYPE_VERTEX
                                      linkedFunctions:vLinked
                                                error:error];
    if (vh == 0)
        return nil;
    uint64_t fh = 0;
    if (ff) {
        fh = [self kidoMaterializeFunctionHandle:ff
                                    expectedType:KVM_FN_TYPE_FRAGMENT
                                 linkedFunctions:fLinked
                                           error:error];
        if (fh == 0)
            return nil;
    }

    struct kmtl_render_pipeline_desc rp;
    memset(&rp, 0, sizeof(rp));
    rp.vertex_fn_handle = vh;
    rp.fragment_fn_handle = fh;
    NSUInteger sc = KvmGetUInt(descriptor, @selector(rasterSampleCount), 0);
    if (sc == 0)
        sc = KvmGetUInt(descriptor, @selector(sampleCount), 1);
    rp.raster_sample_count = (uint32_t)(sc > 0 ? sc : 1u);
    rp.depth_pixel_format = (uint32_t)KvmGetUInt(descriptor, @selector(depthAttachmentPixelFormat), 0);
    rp.stencil_pixel_format = (uint32_t)KvmGetUInt(descriptor, @selector(stencilAttachmentPixelFormat), 0);
    rp.input_primitive_topology = (uint32_t)KvmGetUInt(descriptor, @selector(inputPrimitiveTopology), 0);
    if (KvmGetBool(descriptor, @selector(isAlphaToCoverageEnabled), NO))
        rp.flags |= KMTL_RPSO_FLAG_ALPHA_TO_COVERAGE;
    if (KvmGetBool(descriptor, @selector(isAlphaToOneEnabled), NO))
        rp.flags |= KMTL_RPSO_FLAG_ALPHA_TO_ONE;
    if (KvmGetBool(descriptor, @selector(isRasterizationEnabled), YES))
        rp.flags |= KMTL_RPSO_FLAG_RASTER_ENABLED;

    id cas = KvmGetObj(descriptor, @selector(colorAttachments));
    for (uint32_t i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS && cas; i++) {
        id ca = [cas objectAtIndexedSubscript:i];
        if (!ca)
            continue;
        uint32_t pf = (uint32_t)KvmGetUInt(ca, @selector(pixelFormat), 0);
        if (pf == 0u)
            continue;
        struct kmtl_render_color_attach_desc *c = &rp.color_attachments[i];
        c->pixel_format = pf;
        c->write_mask = (uint32_t)KvmGetUInt(ca, @selector(writeMask), 0xFu);
        c->blending_enabled = KvmGetBool(ca, @selector(isBlendingEnabled), NO) ? 1u : 0u;
        c->rgb_blend_op = (uint8_t)KvmGetUInt(ca, @selector(rgbBlendOperation), 0);
        c->alpha_blend_op = (uint8_t)KvmGetUInt(ca, @selector(alphaBlendOperation), 0);
        c->src_rgb_blend = (uint8_t)KvmGetUInt(ca, @selector(sourceRGBBlendFactor), 1);
        c->dst_rgb_blend = (uint8_t)KvmGetUInt(ca, @selector(destinationRGBBlendFactor), 0);
        c->src_alpha_blend = (uint8_t)KvmGetUInt(ca, @selector(sourceAlphaBlendFactor), 1);
        c->dst_alpha_blend = (uint8_t)KvmGetUInt(ca, @selector(destinationAlphaBlendFactor), 0);
    }

    struct kmtl_vertex_attr_desc attrs[KMTL_MAX_VERTEX_ATTRS];
    struct kmtl_vertex_layout_desc layouts[KMTL_MAX_VERTEX_LAYOUTS];
    uint32_t nAttrs = 0, nLayouts = 0;

    id vd = KvmGetObj(descriptor, @selector(vertexDescriptor));
    if (vd) {
        id vAttrs = KvmGetObj(vd, @selector(attributes));
        for (uint32_t i = 0; i < KMTL_MAX_VERTEX_ATTRS && vAttrs; i++) {
            id a = [vAttrs objectAtIndexedSubscript:i];
            NSUInteger fmt = KvmGetUInt(a, @selector(format), 0);
            if (fmt == 0)
                continue;
            attrs[nAttrs].attr_index = i;
            attrs[nAttrs].format = (uint32_t)fmt;
            attrs[nAttrs].offset = (uint32_t)KvmGetUInt(a, @selector(offset), 0);
            attrs[nAttrs].buffer_index = (uint32_t)KvmGetUInt(a, @selector(bufferIndex), 0);
            nAttrs++;
        }
        id vLayouts = KvmGetObj(vd, @selector(layouts));
        for (uint32_t i = 0; i < KMTL_MAX_VERTEX_LAYOUTS && vLayouts; i++) {
            id l = [vLayouts objectAtIndexedSubscript:i];
            NSUInteger stride = KvmGetUInt(l, @selector(stride), 0);
            if (stride == 0)
                continue;
            layouts[nLayouts].layout_index = i;
            layouts[nLayouts].stride = (stride == NSUIntegerMax) ? KMTL_VERTEX_STRIDE_DYNAMIC : (uint32_t)stride;
            layouts[nLayouts].step_function = (uint32_t)KvmGetUInt(l, @selector(stepFunction), 1);
            layouts[nLayouts].step_rate = (uint32_t)KvmGetUInt(l, @selector(stepRate), 1);
            nLayouts++;
        }
    }

    rp.num_vertex_attrs = nAttrs;
    rp.num_vertex_layouts = nLayouts;

    size_t payloadLen = sizeof(rp) +
                        (size_t)nAttrs * sizeof(struct kmtl_vertex_attr_desc) +
                        (size_t)nLayouts * sizeof(struct kmtl_vertex_layout_desc);
    uint8_t *payload = (uint8_t *)malloc(payloadLen);
    if (!payload) {
        if (error) *error = [self kidoErrorWithCode:3 message:"out of memory"];
        return nil;
    }

    size_t off = 0;
    memcpy(payload + off, &rp, sizeof(rp));
    off += sizeof(rp);
    if (nAttrs > 0) {
        memcpy(payload + off, attrs, (size_t)nAttrs * sizeof(struct kmtl_vertex_attr_desc));
        off += (size_t)nAttrs * sizeof(struct kmtl_vertex_attr_desc);
    }
    if (nLayouts > 0) {
        memcpy(payload + off, layouts, (size_t)nLayouts * sizeof(struct kmtl_vertex_layout_desc));
    }

    char errOut[KVM_ERR_BUF_CAP];
    memset(errOut, 0, sizeof(errOut));
    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_RENDER_PIPELINE;

    kern_return_t kr = [self kidoRPC:&req
                               inBuf:payload
                               inLen:(uint32_t)payloadLen
                                resp:&resp
                              outBuf:errOut
                              outCap:(uint32_t)(sizeof(errOut) - 1u)];
    free(payload);

    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0) {
        if (error) {
            errOut[sizeof(errOut) - 1u] = '\0';
            *error = [self kidoErrorWithCode:2 message:(errOut[0] ? errOut : "CREATE_RENDER_PIPELINE failed")];
        }
        return nil;
    }

    KidoVirtioMTLRenderPipelineState *pso =
        [[KidoVirtioMTLRenderPipelineState alloc] initWithDevice:self handle:resp.handle];
    NSString *lbl = KvmGetObj(descriptor, @selector(label));
    if (pso && lbl)
        [pso setLabel:lbl];
    if (pso && reflection &&
        ((options & 0x3u) != 0u ||
         [vf respondsToSelector:@selector(kidoReflectedArguments)] ||
         [ff respondsToSelector:@selector(kidoReflectedArguments)])) {
        KidoVirtioMTLRenderPipelineReflection *reflObj =
            KidoVirtioMTLBuildRenderPipelineReflection(vf, ff, descriptor);
        *reflection = KVM_AUTORELEASE(reflObj);
    }
    return pso;
}

- (void)newRenderPipelineStateWithDescriptor:(id)descriptor
                           completionHandler:(void (^)(id, NSError *))completionHandler
{
    NSError *err = nil;
    id pso = [self newRenderPipelineStateWithDescriptor:descriptor error:&err];
    if (completionHandler)
        completionHandler(pso, err);
    KVM_RELEASE(pso);
}

- (void)newRenderPipelineStateWithDescriptor:(id)descriptor
                                     options:(NSUInteger)options
                           completionHandler:(void (^)(id, id, NSError *))completionHandler
{
    NSError *err = nil;
    id refl = nil;
    id pso = [self newRenderPipelineStateWithDescriptor:descriptor options:options reflection:&refl error:&err];
    if (completionHandler)
        completionHandler(pso, refl, err);
    KVM_RELEASE(pso);
}

@end
