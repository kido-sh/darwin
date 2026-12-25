/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoMetalInternal.h"
#include <stdlib.h>
#include <string.h>

enum {
    kRenderErrorBufCap   = 8192,
    kMaxLabelLen         = 1024u,
    kStencilSepFaces     = 1,
    kRenderStagesMask    = MTLRenderStageVertex | MTLRenderStageFragment |
                           MTLRenderStageTile | MTLRenderStageObject |
                           MTLRenderStageMesh,
    kRenderBarrierMask   = MTLBarrierScopeBuffers | MTLBarrierScopeTextures |
                           MTLBarrierScopeRenderTargets,
};

/* --- Logical-to-Physical Color Attachment Map --- */

@implementation MTLLogicalToPhysicalColorAttachmentMap

- (instancetype)init
{
    self = [super init];
    if (self) {
        [self reset];
    }
    return self;
}

- (void)reset
{
    for (NSUInteger i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS; i++)
        _physicalIndices[i] = i;
}

- (void)setPhysicalIndex:(NSUInteger)physicalIndex forLogicalIndex:(NSUInteger)logicalIndex
{
    if (logicalIndex >= KMTL_MAX_COLOR_ATTACHMENTS || physicalIndex >= KMTL_MAX_COLOR_ATTACHMENTS)
        return;
    _physicalIndices[logicalIndex] = physicalIndex;
}

- (NSUInteger)getPhysicalIndexForLogicalIndex:(NSUInteger)logicalIndex
{
    if (logicalIndex >= KMTL_MAX_COLOR_ATTACHMENTS)
        return NSNotFound;
    return _physicalIndices[logicalIndex];
}

- (id)copyWithZone:(NSZone *)zone
{
    MTLLogicalToPhysicalColorAttachmentMap *c =
        [[MTLLogicalToPhysicalColorAttachmentMap allocWithZone:zone] init];
    if (c)
        memcpy(c->_physicalIndices, _physicalIndices, sizeof(_physicalIndices));
    return c;
}

@end

/* --- Vertex Descriptor Classes --- */

@implementation MTLVertexAttributeDescriptor

@synthesize format = _format;
@synthesize offset = _offset;
@synthesize bufferIndex = _bufferIndex;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _format = MTLVertexFormatInvalid;
        _offset = 0;
        _bufferIndex = 0;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone
{
    MTLVertexAttributeDescriptor *c = [[MTLVertexAttributeDescriptor allocWithZone:zone] init];
    c->_format = _format;
    c->_offset = _offset;
    c->_bufferIndex = _bufferIndex;
    return c;
}

@end

@implementation MTLVertexAttributeDescriptorArray

- (void)dealloc
{
    for (NSUInteger i = 0; i < KMTL_MAX_VERTEX_ATTRS; i++) {
        [_items[i] release];
        _items[i] = nil;
    }
    [super dealloc];
}

- (MTLVertexAttributeDescriptor *)objectAtIndexedSubscript:(NSUInteger)index
{
    if (index >= KMTL_MAX_VERTEX_ATTRS)
        return nil;
    if (!_items[index])
        _items[index] = [[MTLVertexAttributeDescriptor alloc] init];
    return _items[index];
}

- (void)setObject:(MTLVertexAttributeDescriptor *)attributeDesc atIndexedSubscript:(NSUInteger)index
{
    if (index >= KMTL_MAX_VERTEX_ATTRS)
        return;
    if (_items[index] != attributeDesc) {
        [_items[index] release];
        _items[index] = [attributeDesc copy];
    }
}

- (MTLVertexAttributeDescriptor *)kidoPeekAtIndex:(NSUInteger)index
{
    if (index >= KMTL_MAX_VERTEX_ATTRS)
        return nil;
    return _items[index];
}

@end

@implementation MTLVertexBufferLayoutDescriptor

@synthesize stride = _stride;
@synthesize stepFunction = _stepFunction;
@synthesize stepRate = _stepRate;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _stride = 0;
        _stepFunction = MTLVertexStepFunctionPerVertex;
        _stepRate = 1;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone
{
    MTLVertexBufferLayoutDescriptor *c = [[MTLVertexBufferLayoutDescriptor allocWithZone:zone] init];
    c->_stride = _stride;
    c->_stepFunction = _stepFunction;
    c->_stepRate = _stepRate;
    return c;
}

@end

@implementation MTLVertexBufferLayoutDescriptorArray

- (void)dealloc
{
    for (NSUInteger i = 0; i < KMTL_MAX_VERTEX_LAYOUTS; i++) {
        [_items[i] release];
        _items[i] = nil;
    }
    [super dealloc];
}

- (MTLVertexBufferLayoutDescriptor *)objectAtIndexedSubscript:(NSUInteger)index
{
    if (index >= KMTL_MAX_VERTEX_LAYOUTS)
        return nil;
    if (!_items[index])
        _items[index] = [[MTLVertexBufferLayoutDescriptor alloc] init];
    return _items[index];
}

- (void)setObject:(MTLVertexBufferLayoutDescriptor *)bufferDesc atIndexedSubscript:(NSUInteger)index
{
    if (index >= KMTL_MAX_VERTEX_LAYOUTS)
        return;
    if (_items[index] != bufferDesc) {
        [_items[index] release];
        _items[index] = [bufferDesc copy];
    }
}

- (MTLVertexBufferLayoutDescriptor *)kidoPeekAtIndex:(NSUInteger)index
{
    if (index >= KMTL_MAX_VERTEX_LAYOUTS)
        return nil;
    return _items[index];
}

@end

@implementation MTLVertexDescriptor

+ (MTLVertexDescriptor *)vertexDescriptor
{
    return [[[self alloc] init] autorelease];
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _layouts = [[MTLVertexBufferLayoutDescriptorArray alloc] init];
        _attributes = [[MTLVertexAttributeDescriptorArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
    [_layouts release];
    [_attributes release];
    [super dealloc];
}

- (MTLVertexBufferLayoutDescriptorArray *)layouts { return _layouts; }
- (MTLVertexAttributeDescriptorArray *)attributes { return _attributes; }

- (void)reset
{
    for (NSUInteger i = 0; i < KMTL_MAX_VERTEX_ATTRS; i++)
        [_attributes setObject:nil atIndexedSubscript:i];
    for (NSUInteger i = 0; i < KMTL_MAX_VERTEX_LAYOUTS; i++)
        [_layouts setObject:nil atIndexedSubscript:i];
}

- (id)copyWithZone:(NSZone *)zone
{
    MTLVertexDescriptor *c = [[MTLVertexDescriptor allocWithZone:zone] init];
    for (NSUInteger i = 0; i < KMTL_MAX_VERTEX_ATTRS; i++) {
        MTLVertexAttributeDescriptor *a = [_attributes kidoPeekAtIndex:i];
        if (a)
            [c.attributes setObject:a atIndexedSubscript:i];
    }
    for (NSUInteger i = 0; i < KMTL_MAX_VERTEX_LAYOUTS; i++) {
        MTLVertexBufferLayoutDescriptor *l = [_layouts kidoPeekAtIndex:i];
        if (l)
            [c.layouts setObject:l atIndexedSubscript:i];
    }
    return c;
}

@end

/* --- Render Pipeline Descriptor Classes --- */

@implementation MTLRenderPipelineColorAttachmentDescriptor

@synthesize pixelFormat = _pixelFormat;
@synthesize blendingEnabled = _blendingEnabled;
@synthesize sourceRGBBlendFactor = _sourceRGBBlendFactor;
@synthesize destinationRGBBlendFactor = _destinationRGBBlendFactor;
@synthesize rgbBlendOperation = _rgbBlendOperation;
@synthesize sourceAlphaBlendFactor = _sourceAlphaBlendFactor;
@synthesize destinationAlphaBlendFactor = _destinationAlphaBlendFactor;
@synthesize alphaBlendOperation = _alphaBlendOperation;
@synthesize writeMask = _writeMask;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _pixelFormat = MTLPixelFormatInvalid;
        _blendingEnabled = NO;
        _sourceRGBBlendFactor = MTLBlendFactorOne;
        _destinationRGBBlendFactor = MTLBlendFactorZero;
        _rgbBlendOperation = MTLBlendOperationAdd;
        _sourceAlphaBlendFactor = MTLBlendFactorOne;
        _destinationAlphaBlendFactor = MTLBlendFactorZero;
        _alphaBlendOperation = MTLBlendOperationAdd;
        _writeMask = MTLColorWriteMaskAll;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone
{
    MTLRenderPipelineColorAttachmentDescriptor *c =
        [[MTLRenderPipelineColorAttachmentDescriptor allocWithZone:zone] init];
    c->_pixelFormat = _pixelFormat;
    c->_blendingEnabled = _blendingEnabled;
    c->_sourceRGBBlendFactor = _sourceRGBBlendFactor;
    c->_destinationRGBBlendFactor = _destinationRGBBlendFactor;
    c->_rgbBlendOperation = _rgbBlendOperation;
    c->_sourceAlphaBlendFactor = _sourceAlphaBlendFactor;
    c->_destinationAlphaBlendFactor = _destinationAlphaBlendFactor;
    c->_alphaBlendOperation = _alphaBlendOperation;
    c->_writeMask = _writeMask;
    return c;
}

@end

@implementation MTLRenderPipelineColorAttachmentDescriptorArray

- (void)dealloc
{
    for (NSUInteger i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS; i++) {
        [_items[i] release];
        _items[i] = nil;
    }
    [super dealloc];
}

- (MTLRenderPipelineColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex
{
    if (attachmentIndex >= KMTL_MAX_COLOR_ATTACHMENTS)
        return nil;
    if (!_items[attachmentIndex])
        _items[attachmentIndex] = [[MTLRenderPipelineColorAttachmentDescriptor alloc] init];
    return _items[attachmentIndex];
}

- (void)setObject:(MTLRenderPipelineColorAttachmentDescriptor *)attachment atIndexedSubscript:(NSUInteger)attachmentIndex
{
    if (attachmentIndex >= KMTL_MAX_COLOR_ATTACHMENTS)
        return;
    if (_items[attachmentIndex] != attachment) {
        [_items[attachmentIndex] release];
        _items[attachmentIndex] = [attachment copy];
    }
}

- (MTLRenderPipelineColorAttachmentDescriptor *)kidoPeekAtIndex:(NSUInteger)index
{
    if (index >= KMTL_MAX_COLOR_ATTACHMENTS)
        return nil;
    return _items[index];
}

@end

@implementation MTLRenderPipelineDescriptor

@synthesize label = _label;
@synthesize vertexFunction = _vertexFunction;
@synthesize fragmentFunction = _fragmentFunction;
@synthesize vertexDescriptor = _vertexDescriptor;
@synthesize rasterSampleCount = _rasterSampleCount;
@synthesize alphaToCoverageEnabled = _alphaToCoverageEnabled;
@synthesize alphaToOneEnabled = _alphaToOneEnabled;
@synthesize rasterizationEnabled = _rasterizationEnabled;
@synthesize depthAttachmentPixelFormat = _depthAttachmentPixelFormat;
@synthesize stencilAttachmentPixelFormat = _stencilAttachmentPixelFormat;
@synthesize inputPrimitiveTopology = _inputPrimitiveTopology;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _rasterSampleCount = 1;
        _rasterizationEnabled = YES;
        _colorAttachments = [[MTLRenderPipelineColorAttachmentDescriptorArray alloc] init];
        _depthAttachmentPixelFormat = MTLPixelFormatInvalid;
        _stencilAttachmentPixelFormat = MTLPixelFormatInvalid;
        _inputPrimitiveTopology = MTLPrimitiveTopologyClassUnspecified;
    }
    return self;
}

- (void)dealloc
{
    [_label release];
    [_vertexFunction release];
    [_fragmentFunction release];
    [_vertexDescriptor release];
    [_colorAttachments release];
    [super dealloc];
}

- (MTLRenderPipelineColorAttachmentDescriptorArray *)colorAttachments { return _colorAttachments; }
- (NSUInteger)sampleCount { return _rasterSampleCount; }
- (void)setSampleCount:(NSUInteger)sampleCount { _rasterSampleCount = sampleCount; }

- (void)reset
{
    [_label release];
    _label = nil;
    [_vertexFunction release];
    _vertexFunction = nil;
    [_fragmentFunction release];
    _fragmentFunction = nil;
    [_vertexDescriptor release];
    _vertexDescriptor = nil;
    for (NSUInteger i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS; i++)
        [_colorAttachments setObject:nil atIndexedSubscript:i];
    _rasterSampleCount = 1;
    _alphaToCoverageEnabled = NO;
    _alphaToOneEnabled = NO;
    _rasterizationEnabled = YES;
    _depthAttachmentPixelFormat = MTLPixelFormatInvalid;
    _stencilAttachmentPixelFormat = MTLPixelFormatInvalid;
    _inputPrimitiveTopology = MTLPrimitiveTopologyClassUnspecified;
}

- (id)copyWithZone:(NSZone *)zone
{
    MTLRenderPipelineDescriptor *c = [[MTLRenderPipelineDescriptor allocWithZone:zone] init];
    c.label = _label;
    c.vertexFunction = _vertexFunction;
    c.fragmentFunction = _fragmentFunction;
    c.vertexDescriptor = _vertexDescriptor;
    c->_rasterSampleCount = _rasterSampleCount;
    c->_alphaToCoverageEnabled = _alphaToCoverageEnabled;
    c->_alphaToOneEnabled = _alphaToOneEnabled;
    c->_rasterizationEnabled = _rasterizationEnabled;
    c->_depthAttachmentPixelFormat = _depthAttachmentPixelFormat;
    c->_stencilAttachmentPixelFormat = _stencilAttachmentPixelFormat;
    c->_inputPrimitiveTopology = _inputPrimitiveTopology;
    for (NSUInteger i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS; i++) {
        MTLRenderPipelineColorAttachmentDescriptor *ca = [_colorAttachments kidoPeekAtIndex:i];
        if (ca)
            [c.colorAttachments setObject:ca atIndexedSubscript:i];
    }
    return c;
}

@end

@implementation MTLRenderPipelineReflection

- (instancetype)init
{
    self = [super init];
    if (self) {
        _vertexBindings = [[NSArray alloc] init];
        _fragmentBindings = [[NSArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
    [_vertexBindings release];
    [_fragmentBindings release];
    [super dealloc];
}

- (NSArray *)vertexBindings { return _vertexBindings; }
- (NSArray *)fragmentBindings { return _fragmentBindings; }
- (NSArray *)vertexArguments { return _vertexBindings; }
- (NSArray *)fragmentArguments { return _fragmentBindings; }

@end

/* --- Render Pass Descriptor Classes --- */

@implementation MTLRenderPassAttachmentDescriptor

@synthesize texture = _texture;
@synthesize level = _level;
@synthesize slice = _slice;
@synthesize depthPlane = _depthPlane;
@synthesize resolveTexture = _resolveTexture;
@synthesize resolveLevel = _resolveLevel;
@synthesize resolveSlice = _resolveSlice;
@synthesize resolveDepthPlane = _resolveDepthPlane;
@synthesize loadAction = _loadAction;
@synthesize storeAction = _storeAction;
@synthesize storeActionOptions = _storeActionOptions;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _loadAction = MTLLoadActionDontCare;
        _storeAction = MTLStoreActionDontCare;
        _storeActionOptions = MTLStoreActionOptionNone;
    }
    return self;
}

- (void)dealloc
{
    [_texture release];
    [_resolveTexture release];
    [super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
    MTLRenderPassAttachmentDescriptor *c = [[[self class] allocWithZone:zone] init];
    c.texture = _texture;
    c->_level = _level;
    c->_slice = _slice;
    c->_depthPlane = _depthPlane;
    c.resolveTexture = _resolveTexture;
    c->_resolveLevel = _resolveLevel;
    c->_resolveSlice = _resolveSlice;
    c->_resolveDepthPlane = _resolveDepthPlane;
    c->_loadAction = _loadAction;
    c->_storeAction = _storeAction;
    c->_storeActionOptions = _storeActionOptions;
    return c;
}

@end

@implementation MTLRenderPassColorAttachmentDescriptor

@synthesize clearColor = _clearColor;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _loadAction = MTLLoadActionDontCare;
        _storeAction = MTLStoreActionStore;
        _clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 1.0);
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone
{
    MTLRenderPassColorAttachmentDescriptor *c = [super copyWithZone:zone];
    c->_clearColor = _clearColor;
    return c;
}

@end

@implementation MTLRenderPassColorAttachmentDescriptorArray

- (void)dealloc
{
    for (NSUInteger i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS; i++) {
        [_items[i] release];
        _items[i] = nil;
    }
    [super dealloc];
}

- (MTLRenderPassColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex
{
    if (attachmentIndex >= KMTL_MAX_COLOR_ATTACHMENTS)
        return nil;
    if (!_items[attachmentIndex])
        _items[attachmentIndex] = [[MTLRenderPassColorAttachmentDescriptor alloc] init];
    return _items[attachmentIndex];
}

- (void)setObject:(MTLRenderPassColorAttachmentDescriptor *)attachment atIndexedSubscript:(NSUInteger)attachmentIndex
{
    if (attachmentIndex >= KMTL_MAX_COLOR_ATTACHMENTS)
        return;
    if (_items[attachmentIndex] != attachment) {
        [_items[attachmentIndex] release];
        _items[attachmentIndex] = [attachment copy];
    }
}

- (MTLRenderPassColorAttachmentDescriptor *)kidoPeekAtIndex:(NSUInteger)index
{
    if (index >= KMTL_MAX_COLOR_ATTACHMENTS)
        return nil;
    return _items[index];
}

@end

@implementation MTLRenderPassDepthAttachmentDescriptor

@synthesize clearDepth = _clearDepth;
@synthesize depthResolveFilter = _depthResolveFilter;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _loadAction = MTLLoadActionClear;
        _storeAction = MTLStoreActionDontCare;
        _clearDepth = 1.0;
        _depthResolveFilter = MTLMultisampleDepthResolveFilterSample0;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone
{
    MTLRenderPassDepthAttachmentDescriptor *c = [super copyWithZone:zone];
    c->_clearDepth = _clearDepth;
    c->_depthResolveFilter = _depthResolveFilter;
    return c;
}

@end

@implementation MTLRenderPassStencilAttachmentDescriptor

@synthesize clearStencil = _clearStencil;
@synthesize stencilResolveFilter = _stencilResolveFilter;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _loadAction = MTLLoadActionClear;
        _storeAction = MTLStoreActionDontCare;
        _clearStencil = 0;
        _stencilResolveFilter = MTLMultisampleStencilResolveFilterSample0;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone
{
    MTLRenderPassStencilAttachmentDescriptor *c = [super copyWithZone:zone];
    c->_clearStencil = _clearStencil;
    c->_stencilResolveFilter = _stencilResolveFilter;
    return c;
}

@end

@implementation MTLRenderPassDescriptor

@synthesize renderTargetWidth = _renderTargetWidth;
@synthesize renderTargetHeight = _renderTargetHeight;
@synthesize renderTargetArrayLength = _renderTargetArrayLength;
@synthesize defaultRasterSampleCount = _defaultRasterSampleCount;

+ (MTLRenderPassDescriptor *)renderPassDescriptor
{
    return [[[self alloc] init] autorelease];
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _colorAttachments = [[MTLRenderPassColorAttachmentDescriptorArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
    [_colorAttachments release];
    [_depthAttachment release];
    [_stencilAttachment release];
    [super dealloc];
}

- (MTLRenderPassColorAttachmentDescriptorArray *)colorAttachments { return _colorAttachments; }

- (MTLRenderPassDepthAttachmentDescriptor *)depthAttachment
{
    if (!_depthAttachment)
        _depthAttachment = [[MTLRenderPassDepthAttachmentDescriptor alloc] init];
    return _depthAttachment;
}

- (void)setDepthAttachment:(MTLRenderPassDepthAttachmentDescriptor *)depthAttachment
{
    if (_depthAttachment != depthAttachment) {
        [_depthAttachment release];
        _depthAttachment = [depthAttachment copy];
    }
}

- (MTLRenderPassStencilAttachmentDescriptor *)stencilAttachment
{
    if (!_stencilAttachment)
        _stencilAttachment = [[MTLRenderPassStencilAttachmentDescriptor alloc] init];
    return _stencilAttachment;
}

- (void)setStencilAttachment:(MTLRenderPassStencilAttachmentDescriptor *)stencilAttachment
{
    if (_stencilAttachment != stencilAttachment) {
        [_stencilAttachment release];
        _stencilAttachment = [stencilAttachment copy];
    }
}

- (MTLRenderPassDepthAttachmentDescriptor *)kidoPeekDepthAttachment { return _depthAttachment; }
- (MTLRenderPassStencilAttachmentDescriptor *)kidoPeekStencilAttachment { return _stencilAttachment; }

- (id)copyWithZone:(NSZone *)zone
{
    MTLRenderPassDescriptor *c = [[MTLRenderPassDescriptor allocWithZone:zone] init];
    for (NSUInteger i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS; i++) {
        MTLRenderPassColorAttachmentDescriptor *ca = [_colorAttachments kidoPeekAtIndex:i];
        if (ca)
            [c.colorAttachments setObject:ca atIndexedSubscript:i];
    }
    if (_depthAttachment)
        c.depthAttachment = _depthAttachment;
    if (_stencilAttachment)
        c.stencilAttachment = _stencilAttachment;
    c->_renderTargetWidth = _renderTargetWidth;
    c->_renderTargetHeight = _renderTargetHeight;
    c->_renderTargetArrayLength = _renderTargetArrayLength;
    c->_defaultRasterSampleCount = _defaultRasterSampleCount;
    return c;
}

@end

/* --- KidoMTLRenderPipelineState --- */

@implementation KidoMTLRenderPipelineState

- (instancetype)initWithDevice:(KidoMTLDevice *)device handle:(uint64_t)handle label:(NSString *)label
{
    self = [super init];
    if (self) {
        _device = [device retain];
        _handle = handle;
        _label = [label copy];
    }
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
        [_device rpc:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        _handle = 0;
    }
    [_label release];
    [_device release];
    [super dealloc];
}

- (uint64_t)kidoHandle { return _handle; }
- (id)device { return _device; }
- (NSString *)label { return _label; }
- (NSUInteger)allocatedSize { return 0; }
- (BOOL)supportIndirectCommandBuffers { return NO; }
- (MTLResourceID)gpuResourceID { MTLResourceID r = { _handle }; return r; }

@end

/* --- KidoMTLRenderCommandEncoder (Dirty-State Deduplicating Hot Path) --- */

@implementation KidoMTLRenderCommandEncoder

- (instancetype)initWithCommandBuffer:(KidoMTLCommandBuffer *)cmdBuf
                           descriptor:(MTLRenderPassDescriptor *)descriptor
{
    self = [super init];
    if (self) {
        _cmdBuf = [cmdBuf retain];
        _device = [(KidoMTLDevice *)[cmdBuf device] retain];

        struct kmtl_rp_color_attach colors[KMTL_MAX_COLOR_ATTACHMENTS];
        memset(colors, 0, sizeof(colors));
        uint32_t maxColorIdx = 0;
        if (descriptor) {
            MTLRenderPassColorAttachmentDescriptorArray *arr = descriptor.colorAttachments;
            for (uint32_t i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS; i++) {
                MTLRenderPassColorAttachmentDescriptor *ca = [arr kidoPeekAtIndex:i];
                if (!ca || !ca.texture || ![ca.texture isKindOfClass:[KidoMTLTexture class]])
                    continue;
                KidoMTLTexture *tex = (KidoMTLTexture *)ca.texture;
                [_cmdBuf kidoRetainObject:tex];
                colors[i].tex_handle = [tex kidoHandle];
                colors[i].level = (uint32_t)ca.level;
                colors[i].slice = (uint32_t)ca.slice;
                colors[i].depth_plane = (uint32_t)ca.depthPlane;
                colors[i].load_action = (uint16_t)ca.loadAction;
                colors[i].store_action = (uint16_t)ca.storeAction;
                colors[i].store_action_options = (uint32_t)ca.storeActionOptions;
                MTLClearColor cc = ca.clearColor;
                colors[i].clear_r = cc.red;
                colors[i].clear_g = cc.green;
                colors[i].clear_b = cc.blue;
                colors[i].clear_a = cc.alpha;
                if (ca.resolveTexture && [ca.resolveTexture isKindOfClass:[KidoMTLTexture class]]) {
                    KidoMTLTexture *rt = (KidoMTLTexture *)ca.resolveTexture;
                    [_cmdBuf kidoRetainObject:rt];
                    colors[i].resolve_tex_handle = [rt kidoHandle];
                    colors[i].resolve_level = (uint32_t)ca.resolveLevel;
                    colors[i].resolve_slice = (uint32_t)ca.resolveSlice;
                    colors[i].resolve_depth_plane = (uint32_t)ca.resolveDepthPlane;
                }
                maxColorIdx = i + 1u;
            }
        }

        struct kmtl_cmd_begin_render_pass cmd;
        memset(&cmd, 0, sizeof(cmd));
        size_t extraLen = (size_t)maxColorIdx * sizeof(struct kmtl_rp_color_attach);
        cmd.hdr.op = KMTL_CMD_BEGIN_RENDER_PASS;
        cmd.hdr.flags = 0;
        cmd.hdr.size = (uint32_t)(sizeof(cmd) + extraLen);
        cmd.color_count = maxColorIdx;
        if (descriptor) {
            cmd.rt_width = (uint32_t)descriptor.renderTargetWidth;
            cmd.rt_height = (uint32_t)descriptor.renderTargetHeight;
            cmd.rt_array_length = (uint32_t)descriptor.renderTargetArrayLength;
            cmd.default_sample_count = (uint32_t)descriptor.defaultRasterSampleCount;

            MTLRenderPassDepthAttachmentDescriptor *da = [descriptor kidoPeekDepthAttachment];
            if (da && da.texture && [da.texture isKindOfClass:[KidoMTLTexture class]]) {
                KidoMTLTexture *dtex = (KidoMTLTexture *)da.texture;
                [_cmdBuf kidoRetainObject:dtex];
                cmd.depth.tex_handle = [dtex kidoHandle];
                cmd.depth.level = (uint32_t)da.level;
                cmd.depth.slice = (uint32_t)da.slice;
                cmd.depth.depth_plane = (uint32_t)da.depthPlane;
                cmd.depth.load_action = (uint16_t)da.loadAction;
                cmd.depth.store_action = (uint16_t)da.storeAction;
                cmd.depth.resolve_filter = (uint32_t)da.depthResolveFilter;
                cmd.depth.clear_depth = da.clearDepth;
                if (da.resolveTexture && [da.resolveTexture isKindOfClass:[KidoMTLTexture class]]) {
                    KidoMTLTexture *rt = (KidoMTLTexture *)da.resolveTexture;
                    [_cmdBuf kidoRetainObject:rt];
                    cmd.depth.resolve_tex_handle = [rt kidoHandle];
                    cmd.depth.resolve_level = (uint32_t)da.resolveLevel;
                    cmd.depth.resolve_slice = (uint32_t)da.resolveSlice;
                    cmd.depth.resolve_depth_plane = (uint32_t)da.resolveDepthPlane;
                }
            }

            MTLRenderPassStencilAttachmentDescriptor *sa = [descriptor kidoPeekStencilAttachment];
            if (sa && sa.texture && [sa.texture isKindOfClass:[KidoMTLTexture class]]) {
                KidoMTLTexture *stex = (KidoMTLTexture *)sa.texture;
                [_cmdBuf kidoRetainObject:stex];
                cmd.stencil.tex_handle = [stex kidoHandle];
                cmd.stencil.level = (uint32_t)sa.level;
                cmd.stencil.slice = (uint32_t)sa.slice;
                cmd.stencil.depth_plane = (uint32_t)sa.depthPlane;
                cmd.stencil.load_action = (uint16_t)sa.loadAction;
                cmd.stencil.store_action = (uint16_t)sa.storeAction;
                cmd.stencil.resolve_filter = (uint32_t)sa.stencilResolveFilter;
                cmd.stencil.clear_stencil = sa.clearStencil;
                if (sa.resolveTexture && [sa.resolveTexture isKindOfClass:[KidoMTLTexture class]]) {
                    KidoMTLTexture *rt = (KidoMTLTexture *)sa.resolveTexture;
                    [_cmdBuf kidoRetainObject:rt];
                    cmd.stencil.resolve_tex_handle = [rt kidoHandle];
                    cmd.stencil.resolve_level = (uint32_t)sa.resolveLevel;
                    cmd.stencil.resolve_slice = (uint32_t)sa.resolveSlice;
                    cmd.stencil.resolve_depth_plane = (uint32_t)sa.resolveDepthPlane;
                }
            }
        }

        if (extraLen > 0) {
            [_cmdBuf kidoAppendCommand:&cmd headerLen:sizeof(cmd) extra:colors extraLen:extraLen];
        } else {
            [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
        }
    }
    return self;
}

- (void)dealloc
{
    if (!_ended)
        [self endEncoding];
    [_colorAttachmentMap release];
    [_label release];
    [_cmdBuf release];
    [_device release];
    [super dealloc];
}

- (id)device { return _device; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label
{
    if (_label != label) {
        [_label release];
        _label = [label copy];
    }
}

- (void)setRenderPipelineState:(id)pipelineState
{
    if (_ended || ![pipelineState isKindOfClass:[KidoMTLRenderPipelineState class]])
        return;
    KidoMTLRenderPipelineState *pso = (KidoMTLRenderPipelineState *)pipelineState;
    uint64_t h = [pso kidoHandle];
    if (h == _boundPipelineHandle)
        return;
    _boundPipelineHandle = h;
    [_cmdBuf kidoRetainObject:pso];
    struct kmtl_cmd_set_state cmd;
    cmd.hdr.op = KMTL_CMD_SET_RENDER_PIPELINE;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.state_handle = h;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setViewport:(MTLViewport)viewport
{
    if (_ended)
        return;
    if (_hasViewport && memcmp(&_lastViewport, &viewport, sizeof(viewport)) == 0)
        return;
    _hasViewport = YES;
    _lastViewport = viewport;
    struct kmtl_cmd_set_viewport cmd;
    cmd.hdr.op = KMTL_CMD_SET_VIEWPORT;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.vp.origin_x = viewport.originX;
    cmd.vp.origin_y = viewport.originY;
    cmd.vp.width = viewport.width;
    cmd.vp.height = viewport.height;
    cmd.vp.znear = viewport.znear;
    cmd.vp.zfar = viewport.zfar;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setViewports:(const MTLViewport *)viewports count:(NSUInteger)count
{
    if (_ended || !viewports || count == 0 || count > KMTL_MAX_VIEWPORTS)
        return;
    if (count == 1) {
        [self setViewport:viewports[0]];
        return;
    }
    _hasViewport = NO;
    struct kmtl_viewport_data vps[KMTL_MAX_VIEWPORTS];
    for (NSUInteger i = 0; i < count; i++) {
        vps[i].origin_x = viewports[i].originX;
        vps[i].origin_y = viewports[i].originY;
        vps[i].width = viewports[i].width;
        vps[i].height = viewports[i].height;
        vps[i].znear = viewports[i].znear;
        vps[i].zfar = viewports[i].zfar;
    }
    size_t extraLen = count * sizeof(struct kmtl_viewport_data);
    struct kmtl_cmd_set_viewports cmd;
    cmd.hdr.op = KMTL_CMD_SET_VIEWPORTS;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)(sizeof(cmd) + extraLen);
    cmd.count = (uint32_t)count;
    cmd.reserved = 0;
    [_cmdBuf kidoAppendCommand:&cmd headerLen:sizeof(cmd) extra:vps extraLen:extraLen];
}

- (void)setScissorRect:(MTLScissorRect)rect
{
    if (_ended)
        return;
    if (_hasScissor && memcmp(&_lastScissor, &rect, sizeof(rect)) == 0)
        return;
    _hasScissor = YES;
    _lastScissor = rect;
    struct kmtl_cmd_set_scissor cmd;
    cmd.hdr.op = KMTL_CMD_SET_SCISSOR_RECT;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.rect.x = (uint64_t)rect.x;
    cmd.rect.y = (uint64_t)rect.y;
    cmd.rect.width = (uint64_t)rect.width;
    cmd.rect.height = (uint64_t)rect.height;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setScissorRects:(const MTLScissorRect *)scissorRects count:(NSUInteger)count
{
    if (_ended || !scissorRects || count == 0 || count > KMTL_MAX_SCISSORS)
        return;
    if (count == 1) {
        [self setScissorRect:scissorRects[0]];
        return;
    }
    _hasScissor = NO;
    struct kmtl_scissor_data rects[KMTL_MAX_SCISSORS];
    for (NSUInteger i = 0; i < count; i++) {
        rects[i].x = (uint64_t)scissorRects[i].x;
        rects[i].y = (uint64_t)scissorRects[i].y;
        rects[i].width = (uint64_t)scissorRects[i].width;
        rects[i].height = (uint64_t)scissorRects[i].height;
    }
    size_t extraLen = count * sizeof(struct kmtl_scissor_data);
    struct kmtl_cmd_set_scissors cmd;
    cmd.hdr.op = KMTL_CMD_SET_SCISSOR_RECTS;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)(sizeof(cmd) + extraLen);
    cmd.count = (uint32_t)count;
    cmd.reserved = 0;
    [_cmdBuf kidoAppendCommand:&cmd headerLen:sizeof(cmd) extra:rects extraLen:extraLen];
}

- (void)setCullMode:(MTLCullMode)cullMode
{
    if (_ended)
        return;
    if (_hasCullMode && _cullMode == cullMode)
        return;
    _hasCullMode = YES;
    _cullMode = cullMode;
    struct kmtl_cmd_set_u32 cmd = { { KMTL_CMD_SET_CULL_MODE, 0, (uint32_t)sizeof(cmd) }, (uint32_t)cullMode, 0 };
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setFrontFacingWinding:(MTLWinding)frontFacingWinding
{
    if (_ended)
        return;
    if (_hasWinding && _winding == frontFacingWinding)
        return;
    _hasWinding = YES;
    _winding = frontFacingWinding;
    struct kmtl_cmd_set_u32 cmd = { { KMTL_CMD_SET_FRONT_FACING_WINDING, 0, (uint32_t)sizeof(cmd) }, (uint32_t)frontFacingWinding, 0 };
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setTriangleFillMode:(MTLTriangleFillMode)fillMode
{
    if (_ended)
        return;
    if (_hasFillMode && _fillMode == fillMode)
        return;
    _hasFillMode = YES;
    _fillMode = fillMode;
    struct kmtl_cmd_set_u32 cmd = { { KMTL_CMD_SET_TRIANGLE_FILL_MODE, 0, (uint32_t)sizeof(cmd) }, (uint32_t)fillMode, 0 };
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setDepthStencilState:(id)depthStencilState
{
    if (_ended)
        return;
    uint64_t h = 0;
    if (depthStencilState) {
        if (![depthStencilState isKindOfClass:[KidoMTLDepthStencilState class]])
            return;
        h = [(KidoMTLDepthStencilState *)depthStencilState kidoHandle];
    }
    if (_hasDepthStencil && _boundDepthStencilHandle == h)
        return;
    _hasDepthStencil = YES;
    _boundDepthStencilHandle = h;
    if (depthStencilState)
        [_cmdBuf kidoRetainObject:depthStencilState];
    struct kmtl_cmd_set_state cmd = { { KMTL_CMD_SET_DEPTH_STENCIL_STATE, 0, (uint32_t)sizeof(cmd) }, h };
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setDepthBias:(float)depthBias slopeScale:(float)slopeScale clamp:(float)clamp
{
    if (_ended)
        return;
    if (_hasDepthBias && _depthBias == depthBias && _slopeScale == slopeScale && _depthClamp == clamp)
        return;
    _hasDepthBias = YES;
    _depthBias = depthBias;
    _slopeScale = slopeScale;
    _depthClamp = clamp;
    struct kmtl_cmd_set_depth_bias cmd;
    cmd.hdr.op = KMTL_CMD_SET_DEPTH_BIAS;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.depth_bias = depthBias;
    cmd.slope_scale = slopeScale;
    cmd.clamp = clamp;
    cmd.reserved = 0;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setDepthClipMode:(MTLDepthClipMode)depthClipMode
{
    if (_ended)
        return;
    if (_hasDepthClip && _depthClip == depthClipMode)
        return;
    _hasDepthClip = YES;
    _depthClip = depthClipMode;
    struct kmtl_cmd_set_u32 cmd = { { KMTL_CMD_SET_DEPTH_CLIP_MODE, 0, (uint32_t)sizeof(cmd) }, (uint32_t)depthClipMode, 0 };
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setStencilReferenceValue:(uint32_t)referenceValue
{
    if (_ended)
        return;
    if (_hasStencilRef && _frontStencilRef == referenceValue && _backStencilRef == referenceValue)
        return;
    _hasStencilRef = YES;
    _frontStencilRef = referenceValue;
    _backStencilRef = referenceValue;
    struct kmtl_cmd_set_u32 cmd = { { KMTL_CMD_SET_STENCIL_REF, 0, (uint32_t)sizeof(cmd) }, referenceValue, referenceValue };
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setStencilFrontReferenceValue:(uint32_t)frontReferenceValue backReferenceValue:(uint32_t)backReferenceValue
{
    if (_ended)
        return;
    if (_hasStencilRef && _frontStencilRef == frontReferenceValue && _backStencilRef == backReferenceValue)
        return;
    _hasStencilRef = YES;
    _frontStencilRef = frontReferenceValue;
    _backStencilRef = backReferenceValue;
    struct kmtl_cmd_set_u32 cmd = {
        { KMTL_CMD_SET_STENCIL_REF, kStencilSepFaces, (uint32_t)sizeof(cmd) },
        frontReferenceValue, backReferenceValue
    };
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setBlendColorRed:(float)red green:(float)green blue:(float)blue alpha:(float)alpha
{
    if (_ended)
        return;
    if (_hasBlendColor && _blendR == red && _blendG == green && _blendB == blue && _blendA == alpha)
        return;
    _hasBlendColor = YES;
    _blendR = red;
    _blendG = green;
    _blendB = blue;
    _blendA = alpha;
    struct kmtl_cmd_set_blend_color cmd;
    cmd.hdr.op = KMTL_CMD_SET_BLEND_COLOR;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.r = red;
    cmd.g = green;
    cmd.b = blue;
    cmd.a = alpha;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

/* --- Vertex Stage Bindings --- */

- (void)setVertexBuffer:(id)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_BUFFER_SLOTS)
        return;
    uint64_t handle = 0;
    KidoMTLBuffer *kbuf = nil;
    if (buffer) {
        if (![buffer isKindOfClass:[KidoMTLBuffer class]])
            return;
        kbuf = (KidoMTLBuffer *)buffer;
        handle = [kbuf kidoHandle];
    }
    if (_vtxBufState[index] == KMTL_BIND_BUF && _vtxBufHandle[index] == handle) {
        if (_vtxBufOffset[index] == (uint64_t)offset)
            return;
        if (handle != 0) {
            _vtxBufOffset[index] = (uint64_t)offset;
            struct kmtl_cmd_set_buffer_offset ocmd = {
                { KMTL_CMD_SET_VERTEX_BUFFER_OFFSET, 0, (uint32_t)sizeof(ocmd) },
                (uint32_t)index, 0, (uint64_t)offset
            };
            [_cmdBuf kidoAppendCommand:&ocmd length:sizeof(ocmd)];
            return;
        }
    }
    _vtxBufState[index] = KMTL_BIND_BUF;
    _vtxBufHandle[index] = handle;
    _vtxBufOffset[index] = (uint64_t)offset;
    if (kbuf) {
        [_cmdBuf kidoRetainObject:kbuf];
        if ([kbuf hasNoCopyPointer]) {
            [_cmdBuf kidoRecordSyncIn:kbuf];
            [_cmdBuf kidoRecordWriteBack:kbuf offset:0 length:[kbuf length]];
        }
    }
    struct kmtl_cmd_set_buffer cmd;
    cmd.hdr.op = KMTL_CMD_SET_VERTEX_BUFFER;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.reserved = 0;
    cmd.buf_handle = handle;
    cmd.offset = (uint64_t)offset;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setVertexBuffer:(id)buffer offset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
{
    (void)stride;
    [self setVertexBuffer:buffer offset:offset atIndex:index];
}

- (void)setVertexBuffers:(const id *)buffers offsets:(const NSUInteger *)offsets withRange:(NSRange)range
{
    if (_ended || !buffers || !offsets)
        return;
    for (NSUInteger i = 0; i < range.length; i++)
        [self setVertexBuffer:buffers[i] offset:offsets[i] atIndex:(range.location + i)];
}

- (void)setVertexBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_BUFFER_SLOTS)
        return;
    if (_vtxBufState[index] == KMTL_BIND_BUF && _vtxBufOffset[index] == (uint64_t)offset)
        return;
    _vtxBufOffset[index] = (uint64_t)offset;
    struct kmtl_cmd_set_buffer_offset cmd = {
        { KMTL_CMD_SET_VERTEX_BUFFER_OFFSET, 0, (uint32_t)sizeof(cmd) },
        (uint32_t)index, 0, (uint64_t)offset
    };
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setVertexBufferOffset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
{
    (void)stride;
    [self setVertexBufferOffset:offset atIndex:index];
}

- (void)setVertexBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index
{
    if (_ended || !bytes || index >= KMTL_MAX_BUFFER_SLOTS || length == 0 || length > KMTL_MAX_SET_BYTES)
        return;
    _vtxBufState[index] = KMTL_BIND_BYTES;
    _vtxBufHandle[index] = 0;
    _vtxBufOffset[index] = 0;
    struct kmtl_cmd_set_bytes cmd;
    size_t padded = KidoAlign8(sizeof(cmd) + (size_t)length);
    cmd.hdr.op = KMTL_CMD_SET_VERTEX_BYTES;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)padded;
    cmd.index = (uint32_t)index;
    cmd.length = (uint32_t)length;
    [_cmdBuf kidoAppendCommand:&cmd headerLen:sizeof(cmd) extra:bytes extraLen:(size_t)length];
}

- (void)setVertexBytes:(const void *)bytes length:(NSUInteger)length attributeStride:(NSUInteger)stride atIndex:(NSUInteger)index
{
    (void)stride;
    [self setVertexBytes:bytes length:length atIndex:index];
}

- (void)setVertexTexture:(id)texture atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_TEXTURE_SLOTS)
        return;
    uint64_t h = 0;
    if (texture) {
        if (![texture isKindOfClass:[KidoMTLTexture class]])
            return;
        h = [(KidoMTLTexture *)texture kidoHandle];
    }
    if (_vtxTexValid[index] && _vtxTexHandle[index] == h)
        return;
    _vtxTexValid[index] = 1;
    _vtxTexHandle[index] = h;
    if (texture)
        [_cmdBuf kidoRetainObject:texture];
    struct kmtl_cmd_set_texture cmd = { { KMTL_CMD_SET_VERTEX_TEXTURE, 0, (uint32_t)sizeof(cmd) }, (uint32_t)index, 0, h };
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setVertexTextures:(const id *)textures withRange:(NSRange)range
{
    if (_ended || !textures)
        return;
    for (NSUInteger i = 0; i < range.length; i++)
        [self setVertexTexture:textures[i] atIndex:(range.location + i)];
}

- (void)kidoSetVertexSampler:(id)sampler hasLod:(BOOL)hasLod min:(float)lodMin max:(float)lodMax atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_SAMPLER_SLOTS)
        return;
    uint64_t h = 0;
    if (sampler) {
        if (![sampler isKindOfClass:[KidoMTLSamplerState class]])
            return;
        h = [(KidoMTLSamplerState *)sampler kidoHandle];
    }
    if (_vtxSampValid[index] && _vtxSampHandle[index] == h && _vtxSampHasLod[index] == (hasLod ? 1 : 0) &&
        (!hasLod || (_vtxSampLodMin[index] == lodMin && _vtxSampLodMax[index] == lodMax)))
        return;
    _vtxSampValid[index] = 1;
    _vtxSampHandle[index] = h;
    _vtxSampHasLod[index] = hasLod ? 1 : 0;
    _vtxSampLodMin[index] = lodMin;
    _vtxSampLodMax[index] = lodMax;
    if (sampler)
        [_cmdBuf kidoRetainObject:sampler];
    struct kmtl_cmd_set_sampler cmd;
    cmd.hdr.op = KMTL_CMD_SET_VERTEX_SAMPLER;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.flags = hasLod ? KMTL_CMD_SAMPLER_FLAG_LOD_CLAMP : 0u;
    cmd.sampler_handle = h;
    cmd.lod_min = lodMin;
    cmd.lod_max = lodMax;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setVertexSamplerState:(id)sampler atIndex:(NSUInteger)index
{
    [self kidoSetVertexSampler:sampler hasLod:NO min:0.0f max:0.0f atIndex:index];
}

- (void)setVertexSamplerState:(id)sampler lodMinClamp:(float)lodMinClamp lodMaxClamp:(float)lodMaxClamp atIndex:(NSUInteger)index
{
    [self kidoSetVertexSampler:sampler hasLod:YES min:lodMinClamp max:lodMaxClamp atIndex:index];
}

- (void)setVertexSamplerStates:(const id *)samplers withRange:(NSRange)range
{
    if (_ended || !samplers)
        return;
    for (NSUInteger i = 0; i < range.length; i++)
        [self setVertexSamplerState:samplers[i] atIndex:(range.location + i)];
}

/* --- Fragment Stage Bindings --- */

- (void)setFragmentBuffer:(id)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_BUFFER_SLOTS)
        return;
    uint64_t handle = 0;
    KidoMTLBuffer *kbuf = nil;
    if (buffer) {
        if (![buffer isKindOfClass:[KidoMTLBuffer class]])
            return;
        kbuf = (KidoMTLBuffer *)buffer;
        handle = [kbuf kidoHandle];
    }
    if (_fragBufState[index] == KMTL_BIND_BUF && _fragBufHandle[index] == handle) {
        if (_fragBufOffset[index] == (uint64_t)offset)
            return;
        if (handle != 0) {
            _fragBufOffset[index] = (uint64_t)offset;
            struct kmtl_cmd_set_buffer_offset ocmd = {
                { KMTL_CMD_SET_FRAGMENT_BUFFER_OFFSET, 0, (uint32_t)sizeof(ocmd) },
                (uint32_t)index, 0, (uint64_t)offset
            };
            [_cmdBuf kidoAppendCommand:&ocmd length:sizeof(ocmd)];
            return;
        }
    }
    _fragBufState[index] = KMTL_BIND_BUF;
    _fragBufHandle[index] = handle;
    _fragBufOffset[index] = (uint64_t)offset;
    if (kbuf) {
        [_cmdBuf kidoRetainObject:kbuf];
        if ([kbuf hasNoCopyPointer]) {
            [_cmdBuf kidoRecordSyncIn:kbuf];
            [_cmdBuf kidoRecordWriteBack:kbuf offset:0 length:[kbuf length]];
        }
    }
    struct kmtl_cmd_set_buffer cmd;
    cmd.hdr.op = KMTL_CMD_SET_FRAGMENT_BUFFER;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.reserved = 0;
    cmd.buf_handle = handle;
    cmd.offset = (uint64_t)offset;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setFragmentBuffers:(const id *)buffers offsets:(const NSUInteger *)offsets withRange:(NSRange)range
{
    if (_ended || !buffers || !offsets)
        return;
    for (NSUInteger i = 0; i < range.length; i++)
        [self setFragmentBuffer:buffers[i] offset:offsets[i] atIndex:(range.location + i)];
}

- (void)setFragmentBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_BUFFER_SLOTS)
        return;
    if (_fragBufState[index] == KMTL_BIND_BUF && _fragBufOffset[index] == (uint64_t)offset)
        return;
    _fragBufOffset[index] = (uint64_t)offset;
    struct kmtl_cmd_set_buffer_offset cmd = {
        { KMTL_CMD_SET_FRAGMENT_BUFFER_OFFSET, 0, (uint32_t)sizeof(cmd) },
        (uint32_t)index, 0, (uint64_t)offset
    };
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setFragmentBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index
{
    if (_ended || !bytes || index >= KMTL_MAX_BUFFER_SLOTS || length == 0 || length > KMTL_MAX_SET_BYTES)
        return;
    _fragBufState[index] = KMTL_BIND_BYTES;
    _fragBufHandle[index] = 0;
    _fragBufOffset[index] = 0;
    struct kmtl_cmd_set_bytes cmd;
    size_t padded = KidoAlign8(sizeof(cmd) + (size_t)length);
    cmd.hdr.op = KMTL_CMD_SET_FRAGMENT_BYTES;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)padded;
    cmd.index = (uint32_t)index;
    cmd.length = (uint32_t)length;
    [_cmdBuf kidoAppendCommand:&cmd headerLen:sizeof(cmd) extra:bytes extraLen:(size_t)length];
}

- (void)setFragmentTexture:(id)texture atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_TEXTURE_SLOTS)
        return;
    uint64_t h = 0;
    if (texture) {
        if (![texture isKindOfClass:[KidoMTLTexture class]])
            return;
        h = [(KidoMTLTexture *)texture kidoHandle];
    }
    if (_fragTexValid[index] && _fragTexHandle[index] == h)
        return;
    _fragTexValid[index] = 1;
    _fragTexHandle[index] = h;
    if (texture)
        [_cmdBuf kidoRetainObject:texture];
    struct kmtl_cmd_set_texture cmd = { { KMTL_CMD_SET_FRAGMENT_TEXTURE, 0, (uint32_t)sizeof(cmd) }, (uint32_t)index, 0, h };
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setFragmentTextures:(const id *)textures withRange:(NSRange)range
{
    if (_ended || !textures)
        return;
    for (NSUInteger i = 0; i < range.length; i++)
        [self setFragmentTexture:textures[i] atIndex:(range.location + i)];
}

- (void)kidoSetFragmentSampler:(id)sampler hasLod:(BOOL)hasLod min:(float)lodMin max:(float)lodMax atIndex:(NSUInteger)index
{
    if (_ended || index >= KMTL_MAX_SAMPLER_SLOTS)
        return;
    uint64_t h = 0;
    if (sampler) {
        if (![sampler isKindOfClass:[KidoMTLSamplerState class]])
            return;
        h = [(KidoMTLSamplerState *)sampler kidoHandle];
    }
    if (_fragSampValid[index] && _fragSampHandle[index] == h && _fragSampHasLod[index] == (hasLod ? 1 : 0) &&
        (!hasLod || (_fragSampLodMin[index] == lodMin && _fragSampLodMax[index] == lodMax)))
        return;
    _fragSampValid[index] = 1;
    _fragSampHandle[index] = h;
    _fragSampHasLod[index] = hasLod ? 1 : 0;
    _fragSampLodMin[index] = lodMin;
    _fragSampLodMax[index] = lodMax;
    if (sampler)
        [_cmdBuf kidoRetainObject:sampler];
    struct kmtl_cmd_set_sampler cmd;
    cmd.hdr.op = KMTL_CMD_SET_FRAGMENT_SAMPLER;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.index = (uint32_t)index;
    cmd.flags = hasLod ? KMTL_CMD_SAMPLER_FLAG_LOD_CLAMP : 0u;
    cmd.sampler_handle = h;
    cmd.lod_min = lodMin;
    cmd.lod_max = lodMax;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)setFragmentSamplerState:(id)sampler atIndex:(NSUInteger)index
{
    [self kidoSetFragmentSampler:sampler hasLod:NO min:0.0f max:0.0f atIndex:index];
}

- (void)setFragmentSamplerState:(id)sampler lodMinClamp:(float)lodMinClamp lodMaxClamp:(float)lodMaxClamp atIndex:(NSUInteger)index
{
    [self kidoSetFragmentSampler:sampler hasLod:YES min:lodMinClamp max:lodMaxClamp atIndex:index];
}

- (void)setFragmentSamplerStates:(const id *)samplers withRange:(NSRange)range
{
    if (_ended || !samplers)
        return;
    for (NSUInteger i = 0; i < range.length; i++)
        [self setFragmentSamplerState:samplers[i] atIndex:(range.location + i)];
}

/* --- Draw Calls --- */

- (void)drawPrimitives:(MTLPrimitiveType)primitiveType
           vertexStart:(NSUInteger)vertexStart
           vertexCount:(NSUInteger)vertexCount
         instanceCount:(NSUInteger)instanceCount
          baseInstance:(NSUInteger)baseInstance
{
    if (_ended || instanceCount == 0)
        return;
    struct kmtl_cmd_draw_primitives cmd;
    cmd.hdr.op = KMTL_CMD_DRAW_PRIMITIVES;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.primitive_type = (uint32_t)primitiveType;
    cmd.reserved = 0;
    cmd.vertex_start = (uint64_t)vertexStart;
    cmd.vertex_count = (uint64_t)vertexCount;
    cmd.instance_count = (uint64_t)instanceCount;
    cmd.base_instance = (uint64_t)baseInstance;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)drawPrimitives:(MTLPrimitiveType)primitiveType
           vertexStart:(NSUInteger)vertexStart
           vertexCount:(NSUInteger)vertexCount
         instanceCount:(NSUInteger)instanceCount
{
    [self drawPrimitives:primitiveType vertexStart:vertexStart vertexCount:vertexCount
           instanceCount:instanceCount baseInstance:0];
}

- (void)drawPrimitives:(MTLPrimitiveType)primitiveType
           vertexStart:(NSUInteger)vertexStart
           vertexCount:(NSUInteger)vertexCount
{
    [self drawPrimitives:primitiveType vertexStart:vertexStart vertexCount:vertexCount
           instanceCount:1 baseInstance:0];
}

- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType
                   indexCount:(NSUInteger)indexCount
                    indexType:(MTLIndexType)indexType
                  indexBuffer:(id)indexBuffer
            indexBufferOffset:(NSUInteger)indexBufferOffset
                instanceCount:(NSUInteger)instanceCount
                   baseVertex:(NSInteger)baseVertex
                 baseInstance:(NSUInteger)baseInstance
{
    if (_ended || instanceCount == 0 || ![indexBuffer isKindOfClass:[KidoMTLBuffer class]])
        return;
    KidoMTLBuffer *ibuf = (KidoMTLBuffer *)indexBuffer;
    if (_lastRetainedIndexBuf != ibuf) {
        _lastRetainedIndexBuf = ibuf;
        [_cmdBuf kidoRetainObject:ibuf];
        if ([ibuf hasNoCopyPointer])
            [_cmdBuf kidoRecordSyncIn:ibuf];
    }
    struct kmtl_cmd_draw_indexed cmd;
    cmd.hdr.op = KMTL_CMD_DRAW_INDEXED_PRIMITIVES;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.primitive_type = (uint32_t)primitiveType;
    cmd.index_type = (uint32_t)indexType;
    cmd.index_count = (uint64_t)indexCount;
    cmd.index_buf_handle = [ibuf kidoHandle];
    cmd.index_buf_offset = (uint64_t)indexBufferOffset;
    cmd.instance_count = (uint64_t)instanceCount;
    cmd.base_vertex = (int64_t)baseVertex;
    cmd.base_instance = (uint64_t)baseInstance;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType
                   indexCount:(NSUInteger)indexCount
                    indexType:(MTLIndexType)indexType
                  indexBuffer:(id)indexBuffer
            indexBufferOffset:(NSUInteger)indexBufferOffset
                instanceCount:(NSUInteger)instanceCount
{
    [self drawIndexedPrimitives:primitiveType indexCount:indexCount indexType:indexType
                    indexBuffer:indexBuffer indexBufferOffset:indexBufferOffset
                  instanceCount:instanceCount baseVertex:0 baseInstance:0];
}

- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType
                   indexCount:(NSUInteger)indexCount
                    indexType:(MTLIndexType)indexType
                  indexBuffer:(id)indexBuffer
            indexBufferOffset:(NSUInteger)indexBufferOffset
{
    [self drawIndexedPrimitives:primitiveType indexCount:indexCount indexType:indexType
                    indexBuffer:indexBuffer indexBufferOffset:indexBufferOffset
                  instanceCount:1 baseVertex:0 baseInstance:0];
}

- (void)drawPrimitives:(MTLPrimitiveType)primitiveType
        indirectBuffer:(id)indirectBuffer
  indirectBufferOffset:(NSUInteger)indirectBufferOffset
{
    if (_ended || ![indirectBuffer isKindOfClass:[KidoMTLBuffer class]])
        return;
    KidoMTLBuffer *ibuf = (KidoMTLBuffer *)indirectBuffer;
    [_cmdBuf kidoRetainObject:ibuf];
    if ([ibuf hasNoCopyPointer])
        [_cmdBuf kidoRecordSyncIn:ibuf];
    struct kmtl_cmd_draw_indirect cmd;
    cmd.hdr.op = KMTL_CMD_DRAW_PRIMITIVES_INDIRECT;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.primitive_type = (uint32_t)primitiveType;
    cmd.reserved = 0;
    cmd.buf_handle = [ibuf kidoHandle];
    cmd.buf_offset = (uint64_t)indirectBufferOffset;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType
                    indexType:(MTLIndexType)indexType
                  indexBuffer:(id)indexBuffer
            indexBufferOffset:(NSUInteger)indexBufferOffset
               indirectBuffer:(id)indirectBuffer
         indirectBufferOffset:(NSUInteger)indirectBufferOffset
{
    if (_ended || ![indexBuffer isKindOfClass:[KidoMTLBuffer class]] ||
        ![indirectBuffer isKindOfClass:[KidoMTLBuffer class]])
        return;
    KidoMTLBuffer *idxBuf = (KidoMTLBuffer *)indexBuffer;
    KidoMTLBuffer *indBuf = (KidoMTLBuffer *)indirectBuffer;
    [_cmdBuf kidoRetainObject:idxBuf];
    [_cmdBuf kidoRetainObject:indBuf];
    if ([idxBuf hasNoCopyPointer])
        [_cmdBuf kidoRecordSyncIn:idxBuf];
    if ([indBuf hasNoCopyPointer])
        [_cmdBuf kidoRecordSyncIn:indBuf];
    struct kmtl_cmd_draw_indexed_indirect cmd;
    cmd.hdr.op = KMTL_CMD_DRAW_INDEXED_PRIMITIVES_INDIRECT;
    cmd.hdr.flags = 0;
    cmd.hdr.size = (uint32_t)sizeof(cmd);
    cmd.primitive_type = (uint32_t)primitiveType;
    cmd.index_type = (uint32_t)indexType;
    cmd.index_buf_handle = [idxBuf kidoHandle];
    cmd.index_buf_offset = (uint64_t)indexBufferOffset;
    cmd.indirect_buf_handle = [indBuf kidoHandle];
    cmd.indirect_buf_offset = (uint64_t)indirectBufferOffset;
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)useResource:(id)resource usage:(MTLResourceUsage)usage
{
    (void)usage;
    if (resource)
        [_cmdBuf kidoRetainObject:resource];
}

- (void)useResource:(id)resource usage:(MTLResourceUsage)usage stages:(MTLRenderStages)stages
{
    (void)stages;
    [self useResource:resource usage:usage];
}

- (void)useResources:(const id *)resources count:(NSUInteger)count usage:(MTLResourceUsage)usage
{
    (void)usage;
    if (!resources)
        return;
    for (NSUInteger i = 0; i < count; i++) {
        if (resources[i])
            [_cmdBuf kidoRetainObject:resources[i]];
    }
}

- (void)useResources:(const id *)resources count:(NSUInteger)count usage:(MTLResourceUsage)usage stages:(MTLRenderStages)stages
{
    (void)stages;
    [self useResources:resources count:count usage:usage];
}

- (void)useHeap:(id)heap { (void)heap; }
- (void)useHeap:(id)heap stages:(MTLRenderStages)stages { (void)heap; (void)stages; }
- (void)useHeaps:(const id *)heaps count:(NSUInteger)count { (void)heaps; (void)count; }
- (void)updateFence:(id)fence afterStages:(MTLRenderStages)stages { (void)fence; (void)stages; }
- (void)waitForFence:(id)fence beforeStages:(MTLRenderStages)stages { (void)fence; (void)stages; }

- (void)memoryBarrierWithScope:(MTLBarrierScope)scope
                   afterStages:(MTLRenderStages)after
                  beforeStages:(MTLRenderStages)before
{
    if (_ended)
        return;
    uint32_t validScope = (uint32_t)(scope & (MTLBarrierScope)kRenderBarrierMask);
    if (validScope == 0)
        return;
    uint32_t effAfter = (uint32_t)(after & (MTLRenderStages)kRenderStagesMask);
    uint32_t effBefore = (uint32_t)(before & (MTLRenderStages)kRenderStagesMask);
    if (effAfter == 0)
        effAfter = (uint32_t)MTLRenderStageFragment;
    if (effBefore == 0)
        effBefore = (uint32_t)MTLRenderStageVertex;

    struct kmtl_cmd_barrier cmd;
    cmd.hdr.op    = KMTL_CMD_MEMORY_BARRIER;
    cmd.hdr.flags = 0;
    cmd.hdr.size  = (uint32_t)sizeof(cmd);
    cmd.scope     = validScope;
    cmd.reserved  = (effAfter & 0xFFFFu) | ((effBefore & 0xFFFFu) << 16);
    [_cmdBuf kidoAppendCommand:&cmd length:sizeof(cmd)];
}

- (void)memoryBarrierWithResources:(const id *)resources
                             count:(NSUInteger)count
                       afterStages:(MTLRenderStages)after
                      beforeStages:(MTLRenderStages)before
{
    if (_ended || !resources || count == 0)
        return;
    MTLBarrierScope scope = 0;
    for (NSUInteger i = 0; i < count; i++) {
        id r = resources[i];
        if ([r isKindOfClass:[KidoMTLBuffer class]])
            scope |= MTLBarrierScopeBuffers;
        else if ([r isKindOfClass:[KidoMTLTexture class]])
            scope |= (MTLBarrierScopeTextures | MTLBarrierScopeRenderTargets);
    }
    if (scope == 0)
        scope = (MTLBarrierScope)kRenderBarrierMask;
    [self memoryBarrierWithScope:scope afterStages:after beforeStages:before];
}

- (void)textureBarrier
{
    [self memoryBarrierWithScope:(MTLBarrierScopeTextures | MTLBarrierScopeRenderTargets)
                     afterStages:MTLRenderStageFragment
                    beforeStages:MTLRenderStageVertex];
}

- (void)barrierAfterQueueStages:(MTLStages)afterQueueStages
                   beforeStages:(MTLStages)beforeStages
{
    MTLRenderStages afterR = (MTLRenderStages)(afterQueueStages & (MTLStages)kRenderStagesMask);
    MTLRenderStages beforeR = (MTLRenderStages)(beforeStages & (MTLStages)kRenderStagesMask);
    if (afterR == 0)
        afterR = MTLRenderStageFragment;
    if (beforeR == 0)
        beforeR = MTLRenderStageVertex;
    [self memoryBarrierWithScope:(MTLBarrierScope)kRenderBarrierMask
                     afterStages:afterR
                    beforeStages:beforeR];
}

- (void)setColorAttachmentMap:(MTLLogicalToPhysicalColorAttachmentMap *)mapping
{
    if (_ended)
        return;
    if (_colorAttachmentMap != mapping) {
        [_colorAttachmentMap release];
        _colorAttachmentMap = [mapping copy];
    }
}

- (void)insertSplit {}
- (void)addProtectedContentBarrier {}
- (void)flushCompressionMetadata {}
- (void)insertDebugSignpost:(NSString *)string { (void)string; }
- (void)pushDebugGroup:(NSString *)string { (void)string; }
- (void)popDebugGroup {}

- (void)endEncoding
{
    if (_ended)
        return;
    _ended = YES;
    struct kmtl_cmd_hdr hdr;
    hdr.op = KMTL_CMD_END_ENCODER;
    hdr.flags = 0;
    hdr.size = (uint32_t)sizeof(hdr);
    [_cmdBuf kidoAppendCommand:&hdr length:sizeof(hdr)];
}

@end

/* --- KidoMTLDevice Render Pipeline Creation (Gated by KMTL_FEAT_GRAPHICS) --- */

@implementation KidoMTLDevice (GraphicsRender)

- (id)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor
                                   options:(MTLPipelineOption)options
                                reflection:(MTLRenderPipelineReflection **)reflection
                                     error:(NSError **)error
{
    (void)options;
    if (![self kidoSupportsGraphics]) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorUnsupported, NULL, 0,
                                   @"Metal graphics is not supported on this compute-only device");
        return nil;
    }
    if (!descriptor || !descriptor.vertexFunction ||
        ![descriptor.vertexFunction isKindOfClass:[KidoMTLFunction class]]) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0,
                                   @"missing or invalid vertexFunction");
        return nil;
    }
    KidoMTLFunction *vtxFn = (KidoMTLFunction *)descriptor.vertexFunction;
    KidoMTLFunction *fragFn = nil;
    if (descriptor.fragmentFunction) {
        if (![descriptor.fragmentFunction isKindOfClass:[KidoMTLFunction class]]) {
            if (error)
                *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0,
                                       @"invalid fragmentFunction");
            return nil;
        }
        fragFn = (KidoMTLFunction *)descriptor.fragmentFunction;
    }

    struct kmtl_vertex_attr_desc attrs[KMTL_MAX_VERTEX_ATTRS];
    struct kmtl_vertex_layout_desc layouts[KMTL_MAX_VERTEX_LAYOUTS];
    uint32_t numAttrs = 0;
    uint32_t numLayouts = 0;

    MTLVertexDescriptor *vd = descriptor.vertexDescriptor;
    if (vd) {
        for (uint32_t i = 0; i < KMTL_MAX_VERTEX_ATTRS; i++) {
            MTLVertexAttributeDescriptor *a = [vd.attributes kidoPeekAtIndex:i];
            if (!a || a.format == MTLVertexFormatInvalid)
                continue;
            attrs[numAttrs].attr_index = i;
            attrs[numAttrs].format = (uint32_t)a.format;
            attrs[numAttrs].offset = (uint32_t)a.offset;
            attrs[numAttrs].buffer_index = (uint32_t)a.bufferIndex;
            numAttrs++;
        }
        for (uint32_t i = 0; i < KMTL_MAX_VERTEX_LAYOUTS; i++) {
            MTLVertexBufferLayoutDescriptor *l = [vd.layouts kidoPeekAtIndex:i];
            if (!l || l.stride == 0)
                continue;
            layouts[numLayouts].layout_index = i;
            layouts[numLayouts].stride = (l.stride == MTLBufferLayoutStrideDynamic)
                                             ? KMTL_VERTEX_STRIDE_DYNAMIC
                                             : (uint32_t)l.stride;
            layouts[numLayouts].step_function = (uint32_t)l.stepFunction;
            layouts[numLayouts].step_rate = (uint32_t)l.stepRate;
            numLayouts++;
        }
    }

    const char *labelUtf8 = descriptor.label ? [descriptor.label UTF8String] : NULL;
    size_t labelLen = labelUtf8 ? strlen(labelUtf8) : 0;
    if (labelLen > kMaxLabelLen)
        labelLen = kMaxLabelLen;

    size_t totalLen = sizeof(struct kmtl_render_pipeline_desc) +
                      (size_t)numAttrs * sizeof(struct kmtl_vertex_attr_desc) +
                      (size_t)numLayouts * sizeof(struct kmtl_vertex_layout_desc) +
                      labelLen;
    uint8_t *payload = (uint8_t *)calloc(1, totalLen);
    if (!payload) {
        if (error)
            *error = KidoMakeError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, NULL, 0, @"out of memory");
        return nil;
    }

    struct kmtl_render_pipeline_desc rpd;
    memset(&rpd, 0, sizeof(rpd));
    rpd.vertex_fn_handle = [vtxFn kidoHandle];
    rpd.fragment_fn_handle = fragFn ? [fragFn kidoHandle] : 0ULL;
    rpd.raster_sample_count = (uint32_t)(descriptor.rasterSampleCount > 0 ? descriptor.rasterSampleCount : 1);
    rpd.depth_pixel_format = (uint32_t)descriptor.depthAttachmentPixelFormat;
    rpd.stencil_pixel_format = (uint32_t)descriptor.stencilAttachmentPixelFormat;
    rpd.input_primitive_topology = (uint32_t)descriptor.inputPrimitiveTopology;
    rpd.flags = (descriptor.isAlphaToCoverageEnabled ? KMTL_RPSO_FLAG_ALPHA_TO_COVERAGE : 0u) |
                (descriptor.isAlphaToOneEnabled ? KMTL_RPSO_FLAG_ALPHA_TO_ONE : 0u) |
                (descriptor.isRasterizationEnabled ? KMTL_RPSO_FLAG_RASTER_ENABLED : 0u);
    rpd.num_vertex_attrs = numAttrs;
    rpd.num_vertex_layouts = numLayouts;
    rpd.label_len = (uint32_t)labelLen;

    for (uint32_t i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS; i++) {
        MTLRenderPipelineColorAttachmentDescriptor *ca = [descriptor.colorAttachments kidoPeekAtIndex:i];
        if (!ca || ca.pixelFormat == MTLPixelFormatInvalid)
            continue;
        rpd.color_attachments[i].pixel_format = (uint32_t)ca.pixelFormat;
        rpd.color_attachments[i].write_mask = (uint32_t)ca.writeMask;
        rpd.color_attachments[i].blending_enabled = ca.isBlendingEnabled ? 1u : 0u;
        rpd.color_attachments[i].rgb_blend_op = (uint8_t)ca.rgbBlendOperation;
        rpd.color_attachments[i].alpha_blend_op = (uint8_t)ca.alphaBlendOperation;
        rpd.color_attachments[i].src_rgb_blend = (uint8_t)ca.sourceRGBBlendFactor;
        rpd.color_attachments[i].dst_rgb_blend = (uint8_t)ca.destinationRGBBlendFactor;
        rpd.color_attachments[i].src_alpha_blend = (uint8_t)ca.sourceAlphaBlendFactor;
        rpd.color_attachments[i].dst_alpha_blend = (uint8_t)ca.destinationAlphaBlendFactor;
    }

    size_t pos = 0;
    memcpy(payload + pos, &rpd, sizeof(rpd));
    pos += sizeof(rpd);
    if (numAttrs > 0) {
        memcpy(payload + pos, attrs, (size_t)numAttrs * sizeof(attrs[0]));
        pos += (size_t)numAttrs * sizeof(attrs[0]);
    }
    if (numLayouts > 0) {
        memcpy(payload + pos, layouts, (size_t)numLayouts * sizeof(layouts[0]));
        pos += (size_t)numLayouts * sizeof(layouts[0]);
    }
    if (labelLen > 0)
        memcpy(payload + pos, labelUtf8, labelLen);

    char *errBuf = (char *)malloc(kRenderErrorBufCap);
    struct kmtl_req_hdr req;
    struct kmtl_resp_hdr resp;
    memset(&req, 0, sizeof(req));
    memset(&resp, 0, sizeof(resp));
    req.opcode = KMTL_OP_CREATE_RENDER_PIPELINE;

    kern_return_t kr = [self rpc:&req
                           inBuf:payload
                           inLen:(uint32_t)totalLen
                            resp:&resp
                          outBuf:errBuf
                          outCap:errBuf ? kRenderErrorBufCap : 0];
    free(payload);

    if (kr != KERN_SUCCESS || resp.status != KMTL_OK || resp.handle == 0) {
        if (error) {
            NSInteger code = (resp.status == KMTL_ERR_UNSUPP) ? MTLLibraryErrorUnsupported
                                                              : MTLLibraryErrorCompileFailure;
            *error = KidoMakeError(MTLLibraryErrorDomain, code, errBuf, resp.extra_len,
                                   @"failed to create render pipeline state");
        }
        free(errBuf);
        return nil;
    }
    free(errBuf);
    if (error)
        *error = nil;
    if (reflection)
        *reflection = [[[MTLRenderPipelineReflection alloc] init] autorelease];

    id pso = [[KidoMTLRenderPipelineState alloc] initWithDevice:self handle:resp.handle label:descriptor.label];
    if (!pso) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_RENDER_PIPELINE;
        dreq.handle = resp.handle;
        [self rpc:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
    }
    return pso;
}

- (id)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor error:(NSError **)error
{
    return [self newRenderPipelineStateWithDescriptor:descriptor options:MTLPipelineOptionNone reflection:NULL error:error];
}

- (void)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor
                           completionHandler:(MTLNewRenderPipelineStateCompletionHandler)completionHandler
{
    if (!completionHandler)
        return;
    MTLNewRenderPipelineStateCompletionHandler copied = Block_copy(completionHandler);
    MTLRenderPipelineDescriptor *descCopy = [descriptor copy];
    [self retain];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            NSError *err = nil;
            id pso = [self newRenderPipelineStateWithDescriptor:descCopy error:&err];
            copied(pso, err);
            [pso release];
            [descCopy release];
            [self release];
            Block_release(copied);
        }
    });
}

- (void)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor
                                     options:(MTLPipelineOption)options
                           completionHandler:(MTLNewRenderPipelineStateReflectionCompletionHandler)completionHandler
{
    if (!completionHandler)
        return;
    MTLNewRenderPipelineStateReflectionCompletionHandler copied = Block_copy(completionHandler);
    MTLRenderPipelineDescriptor *descCopy = [descriptor copy];
    [self retain];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            MTLRenderPipelineReflection *refl = nil;
            NSError *err = nil;
            id pso = [self newRenderPipelineStateWithDescriptor:descCopy options:options reflection:&refl error:&err];
            copied(pso, refl, err);
            [pso release];
            [descCopy release];
            [self release];
            Block_release(copied);
        }
    });
}

@end
