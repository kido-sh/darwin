/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#import "KidoMTL4Internal.h"
#include <string.h>

NSString *const MTL4CommandQueueErrorDomain = @"MTL4CommandQueueErrorDomain";

/* --- MTL4CommandAllocatorDescriptor --- */

@implementation MTL4CommandAllocatorDescriptor

@synthesize label = _label;

- (void)dealloc
{
    KMTL4_RELEASE(_label);
    KMTL4_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4CommandAllocatorDescriptor *c = [[MTL4CommandAllocatorDescriptor allocWithZone:zone] init];
    c->_label = [_label copyWithZone:zone];
    return c;
}

@end

/* --- MTL4CommandQueueDescriptor --- */

@implementation MTL4CommandQueueDescriptor

@synthesize label = _label;
@synthesize feedbackQueue = _feedbackQueue;

- (void)dealloc
{
    KMTL4_RELEASE(_label);
    KMTL4_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4CommandQueueDescriptor *c = [[MTL4CommandQueueDescriptor allocWithZone:zone] init];
    c->_label = [_label copyWithZone:zone];
    c->_feedbackQueue = _feedbackQueue;
    return c;
}

@end

/* --- MTL4CommandBufferOptions --- */

@implementation MTL4CommandBufferOptions

@synthesize logState = _logState;

- (void)dealloc
{
    KMTL4_RELEASE(_logState);
    KMTL4_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4CommandBufferOptions *c = [[MTL4CommandBufferOptions allocWithZone:zone] init];
    c->_logState = KMTL4_RETAIN(_logState);
    return c;
}

@end

/* --- MTL4ArgumentTableDescriptor --- */

@implementation MTL4ArgumentTableDescriptor

@synthesize maxBufferBindCount = _maxBufferBindCount;
@synthesize maxTextureBindCount = _maxTextureBindCount;
@synthesize maxSamplerStateBindCount = _maxSamplerStateBindCount;
@synthesize initializeBindings = _initializeBindings;
@synthesize supportAttributeStrides = _supportAttributeStrides;
@synthesize label = _label;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _maxBufferBindCount = 0;
        _maxTextureBindCount = 0;
        _maxSamplerStateBindCount = 0;
        _initializeBindings = NO;
        _supportAttributeStrides = NO;
    }
    return self;
}

- (void)dealloc
{
    KMTL4_RELEASE(_label);
    KMTL4_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4ArgumentTableDescriptor *c = [[MTL4ArgumentTableDescriptor allocWithZone:zone] init];
    c->_maxBufferBindCount = _maxBufferBindCount;
    c->_maxTextureBindCount = _maxTextureBindCount;
    c->_maxSamplerStateBindCount = _maxSamplerStateBindCount;
    c->_initializeBindings = _initializeBindings;
    c->_supportAttributeStrides = _supportAttributeStrides;
    c->_label = [_label copyWithZone:zone];
    return c;
}

@end

/* --- MTL4CompilerDescriptor --- */

@implementation MTL4CompilerDescriptor

@synthesize label = _label;
@synthesize pipelineDataSetSerializer = _pipelineDataSetSerializer;

- (void)dealloc
{
    KMTL4_RELEASE(_label);
    KMTL4_RELEASE(_pipelineDataSetSerializer);
    KMTL4_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4CompilerDescriptor *c = [[MTL4CompilerDescriptor allocWithZone:zone] init];
    c->_label = [_label copyWithZone:zone];
    c->_pipelineDataSetSerializer = KMTL4_RETAIN(_pipelineDataSetSerializer);
    return c;
}

@end

/* --- MTL4CompilerTaskOptions --- */

@implementation MTL4CompilerTaskOptions

@synthesize lookupArchives = _lookupArchives;

- (void)dealloc
{
    KMTL4_RELEASE(_lookupArchives);
    KMTL4_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4CompilerTaskOptions *c = [[MTL4CompilerTaskOptions allocWithZone:zone] init];
    c->_lookupArchives = [_lookupArchives copyWithZone:zone];
    return c;
}

@end

/* --- MTL4LibraryDescriptor --- */

@implementation MTL4LibraryDescriptor

@synthesize source = _source;
@synthesize options = _options;
@synthesize name = _name;

- (void)dealloc
{
    KMTL4_RELEASE(_source);
    KMTL4_RELEASE(_options);
    KMTL4_RELEASE(_name);
    KMTL4_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4LibraryDescriptor *c = [[MTL4LibraryDescriptor allocWithZone:zone] init];
    c->_source = [self.source copyWithZone:zone];
    c->_options = [self.options copyWithZone:zone];
    c->_name = [self.name copyWithZone:zone];
    return c;
}

@end

/* --- MTL4FunctionDescriptor --- */

@implementation MTL4FunctionDescriptor

- (id)copyWithZone:(NSZone *)zone
{
    return [[[self class] allocWithZone:zone] init];
}

@end

/* --- MTL4LibraryFunctionDescriptor --- */

@implementation MTL4LibraryFunctionDescriptor

@synthesize name = _name;
@synthesize library = _library;

- (void)dealloc
{
    KMTL4_RELEASE(_name);
    KMTL4_RELEASE(_library);
    KMTL4_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4LibraryFunctionDescriptor *c = [[MTL4LibraryFunctionDescriptor allocWithZone:zone] init];
    c->_name = [self.name copyWithZone:zone];
    c->_library = KMTL4_RETAIN(_library);
    return c;
}

@end

/* --- MTL4SpecializedFunctionDescriptor --- */

@implementation MTL4SpecializedFunctionDescriptor

@synthesize functionDescriptor = _functionDescriptor;
@synthesize specializedName = _specializedName;
@synthesize constantValues = _constantValues;

- (void)dealloc
{
    KMTL4_RELEASE(_functionDescriptor);
    KMTL4_RELEASE(_specializedName);
    KMTL4_RELEASE(_constantValues);
    KMTL4_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4SpecializedFunctionDescriptor *c = [[MTL4SpecializedFunctionDescriptor allocWithZone:zone] init];
    c->_functionDescriptor = [_functionDescriptor copyWithZone:zone];
    c->_specializedName = [self.specializedName copyWithZone:zone];
    c->_constantValues = [_constantValues copyWithZone:zone];
    return c;
}

@end

/* --- MTL4PipelineOptions --- */

@implementation MTL4PipelineOptions

@synthesize shaderValidation = _shaderValidation;
@synthesize shaderReflection = _shaderReflection;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _shaderValidation = MTLShaderValidationDefault;
        _shaderReflection = MTL4ShaderReflectionNone;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4PipelineOptions *c = [[MTL4PipelineOptions allocWithZone:zone] init];
    c->_shaderValidation = _shaderValidation;
    c->_shaderReflection = _shaderReflection;
    return c;
}

@end

/* --- MTL4PipelineDescriptor --- */

@implementation MTL4PipelineDescriptor

@synthesize label = _label;
@synthesize options = _options;

- (void)dealloc
{
    KMTL4_RELEASE(_label);
    KMTL4_RELEASE(_options);
    KMTL4_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4PipelineDescriptor *c = [[[self class] allocWithZone:zone] init];
    c->_label = [_label copyWithZone:zone];
    c->_options = [_options copyWithZone:zone];
    return c;
}

@end

/* --- MTL4ComputePipelineDescriptor --- */

@implementation MTL4ComputePipelineDescriptor

@synthesize computeFunctionDescriptor = _computeFunctionDescriptor;
@synthesize threadGroupSizeIsMultipleOfThreadExecutionWidth = _threadGroupSizeIsMultipleOfThreadExecutionWidth;
@synthesize maxTotalThreadsPerThreadgroup = _maxTotalThreadsPerThreadgroup;
@synthesize requiredThreadsPerThreadgroup = _requiredThreadsPerThreadgroup;
@synthesize supportBinaryLinking = _supportBinaryLinking;
@synthesize staticLinkingDescriptor = _staticLinkingDescriptor;
@synthesize supportIndirectCommandBuffers = _supportIndirectCommandBuffers;

- (instancetype)init
{
    self = [super init];
    if (self) {
        [self reset];
    }
    return self;
}

- (void)dealloc
{
    KMTL4_RELEASE(_computeFunctionDescriptor);
    KMTL4_RELEASE(_staticLinkingDescriptor);
    KMTL4_SUPER_DEALLOC();
}

- (void)reset
{
    self.label = nil;
    self.options = nil;
    self.computeFunctionDescriptor = nil;
    _threadGroupSizeIsMultipleOfThreadExecutionWidth = NO;
    _maxTotalThreadsPerThreadgroup = 0;
    _requiredThreadsPerThreadgroup = MTLSizeMake(0, 0, 0);
    _supportBinaryLinking = NO;
    self.staticLinkingDescriptor = nil;
    _supportIndirectCommandBuffers = MTL4IndirectCommandBufferSupportStateDisabled;
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4ComputePipelineDescriptor *c = [super copyWithZone:zone];
    c->_computeFunctionDescriptor = [_computeFunctionDescriptor copyWithZone:zone];
    c->_threadGroupSizeIsMultipleOfThreadExecutionWidth = _threadGroupSizeIsMultipleOfThreadExecutionWidth;
    c->_maxTotalThreadsPerThreadgroup = _maxTotalThreadsPerThreadgroup;
    c->_requiredThreadsPerThreadgroup = _requiredThreadsPerThreadgroup;
    c->_supportBinaryLinking = _supportBinaryLinking;
    c->_staticLinkingDescriptor = [_staticLinkingDescriptor copyWithZone:zone];
    c->_supportIndirectCommandBuffers = _supportIndirectCommandBuffers;
    return c;
}

@end

/* --- MTL4RenderPipelineColorAttachmentDescriptor --- */

@implementation MTL4RenderPipelineColorAttachmentDescriptor

@synthesize pixelFormat = _pixelFormat;
@synthesize blendingState = _blendingState;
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
        [self reset];
    }
    return self;
}

- (void)reset
{
    _pixelFormat = MTLPixelFormatInvalid;
    _blendingState = MTL4BlendStateDisabled;
    _sourceRGBBlendFactor = MTLBlendFactorOne;
    _destinationRGBBlendFactor = MTLBlendFactorZero;
    _rgbBlendOperation = MTLBlendOperationAdd;
    _sourceAlphaBlendFactor = MTLBlendFactorOne;
    _destinationAlphaBlendFactor = MTLBlendFactorZero;
    _alphaBlendOperation = MTLBlendOperationAdd;
    _writeMask = MTLColorWriteMaskAll;
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4RenderPipelineColorAttachmentDescriptor *c =
        [[MTL4RenderPipelineColorAttachmentDescriptor allocWithZone:zone] init];
    c->_pixelFormat = _pixelFormat;
    c->_blendingState = _blendingState;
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

/* --- MTL4RenderPipelineColorAttachmentDescriptorArray --- */

@implementation MTL4RenderPipelineColorAttachmentDescriptorArray

- (void)dealloc
{
    for (NSUInteger i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS; i++) {
        KMTL4_RELEASE(_items[i]);
        _items[i] = nil;
    }
    KMTL4_SUPER_DEALLOC();
}

- (MTL4RenderPipelineColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex
{
    if (attachmentIndex >= KMTL_MAX_COLOR_ATTACHMENTS)
        return nil;
    if (!_items[attachmentIndex])
        _items[attachmentIndex] = [[MTL4RenderPipelineColorAttachmentDescriptor alloc] init];
    return _items[attachmentIndex];
}

- (void)setObject:(MTL4RenderPipelineColorAttachmentDescriptor *)attachment
atIndexedSubscript:(NSUInteger)attachmentIndex
{
    if (attachmentIndex >= KMTL_MAX_COLOR_ATTACHMENTS)
        return;
    if (_items[attachmentIndex] != attachment) {
        KMTL4_RELEASE(_items[attachmentIndex]);
        _items[attachmentIndex] = [attachment copy];
    }
}

- (MTL4RenderPipelineColorAttachmentDescriptor *)kidoPeekAtIndex:(NSUInteger)index
{
    if (index >= KMTL_MAX_COLOR_ATTACHMENTS)
        return nil;
    return _items[index];
}

- (void)reset
{
    for (NSUInteger i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS; i++) {
        KMTL4_RELEASE(_items[i]);
        _items[i] = nil;
    }
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4RenderPipelineColorAttachmentDescriptorArray *c =
        [[MTL4RenderPipelineColorAttachmentDescriptorArray allocWithZone:zone] init];
    for (NSUInteger i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS; i++) {
        if (_items[i])
            c->_items[i] = [_items[i] copyWithZone:zone];
    }
    return c;
}

@end

/* --- MTL4RenderPipelineDescriptor --- */

@implementation MTL4RenderPipelineDescriptor

@synthesize vertexFunctionDescriptor = _vertexFunctionDescriptor;
@synthesize fragmentFunctionDescriptor = _fragmentFunctionDescriptor;
@synthesize vertexDescriptor = _vertexDescriptor;
@synthesize rasterSampleCount = _rasterSampleCount;
@synthesize alphaToCoverageState = _alphaToCoverageState;
@synthesize alphaToOneState = _alphaToOneState;
@synthesize rasterizationEnabled = _rasterizationEnabled;
@synthesize maxVertexAmplificationCount = _maxVertexAmplificationCount;
@synthesize inputPrimitiveTopology = _inputPrimitiveTopology;
@synthesize vertexStaticLinkingDescriptor = _vertexStaticLinkingDescriptor;
@synthesize fragmentStaticLinkingDescriptor = _fragmentStaticLinkingDescriptor;
@synthesize supportVertexBinaryLinking = _supportVertexBinaryLinking;
@synthesize supportFragmentBinaryLinking = _supportFragmentBinaryLinking;
@synthesize colorAttachmentMappingState = _colorAttachmentMappingState;
@synthesize supportIndirectCommandBuffers = _supportIndirectCommandBuffers;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _colorAttachments = [[MTL4RenderPipelineColorAttachmentDescriptorArray alloc] init];
        [self reset];
    }
    return self;
}

- (void)dealloc
{
    KMTL4_RELEASE(_vertexFunctionDescriptor);
    KMTL4_RELEASE(_fragmentFunctionDescriptor);
    KMTL4_RELEASE(_vertexDescriptor);
    KMTL4_RELEASE(_colorAttachments);
    KMTL4_RELEASE(_vertexStaticLinkingDescriptor);
    KMTL4_RELEASE(_fragmentStaticLinkingDescriptor);
    KMTL4_SUPER_DEALLOC();
}

- (MTL4RenderPipelineColorAttachmentDescriptorArray *)colorAttachments
{
    return _colorAttachments;
}

- (void)reset
{
    self.label = nil;
    self.options = nil;
    self.vertexFunctionDescriptor = nil;
    self.fragmentFunctionDescriptor = nil;
    self.vertexDescriptor = nil;
    _rasterSampleCount = 1;
    _alphaToCoverageState = MTL4AlphaToCoverageStateDisabled;
    _alphaToOneState = MTL4AlphaToOneStateDisabled;
    _rasterizationEnabled = YES;
    _maxVertexAmplificationCount = 1;
    [_colorAttachments reset];
    _inputPrimitiveTopology = MTLPrimitiveTopologyClassUnspecified;
    self.vertexStaticLinkingDescriptor = nil;
    self.fragmentStaticLinkingDescriptor = nil;
    _supportVertexBinaryLinking = NO;
    _supportFragmentBinaryLinking = NO;
    _colorAttachmentMappingState = MTL4LogicalToPhysicalColorAttachmentMappingStateIdentity;
    _supportIndirectCommandBuffers = MTL4IndirectCommandBufferSupportStateDisabled;
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4RenderPipelineDescriptor *c = [super copyWithZone:zone];
    c->_vertexFunctionDescriptor = [_vertexFunctionDescriptor copyWithZone:zone];
    c->_fragmentFunctionDescriptor = [_fragmentFunctionDescriptor copyWithZone:zone];
    c->_vertexDescriptor = [_vertexDescriptor copyWithZone:zone];
    c->_rasterSampleCount = _rasterSampleCount;
    c->_alphaToCoverageState = _alphaToCoverageState;
    c->_alphaToOneState = _alphaToOneState;
    c->_rasterizationEnabled = _rasterizationEnabled;
    c->_maxVertexAmplificationCount = _maxVertexAmplificationCount;
    KMTL4_RELEASE(c->_colorAttachments);
    c->_colorAttachments = [_colorAttachments copyWithZone:zone];
    c->_inputPrimitiveTopology = _inputPrimitiveTopology;
    c->_vertexStaticLinkingDescriptor = [_vertexStaticLinkingDescriptor copyWithZone:zone];
    c->_fragmentStaticLinkingDescriptor = [_fragmentStaticLinkingDescriptor copyWithZone:zone];
    c->_supportVertexBinaryLinking = _supportVertexBinaryLinking;
    c->_supportFragmentBinaryLinking = _supportFragmentBinaryLinking;
    c->_colorAttachmentMappingState = _colorAttachmentMappingState;
    c->_supportIndirectCommandBuffers = _supportIndirectCommandBuffers;
    return c;
}

@end

/* --- MTL4RenderPassDescriptor --- */

@implementation MTL4RenderPassDescriptor

@synthesize renderTargetArrayLength = _renderTargetArrayLength;
@synthesize imageblockSampleLength = _imageblockSampleLength;
@synthesize threadgroupMemoryLength = _threadgroupMemoryLength;
@synthesize tileWidth = _tileWidth;
@synthesize tileHeight = _tileHeight;
@synthesize defaultRasterSampleCount = _defaultRasterSampleCount;
@synthesize renderTargetWidth = _renderTargetWidth;
@synthesize renderTargetHeight = _renderTargetHeight;
@synthesize rasterizationRateMap = _rasterizationRateMap;
@synthesize visibilityResultBuffer = _visibilityResultBuffer;
@synthesize visibilityResultType = _visibilityResultType;
@synthesize supportColorAttachmentMapping = _supportColorAttachmentMapping;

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
    KMTL4_RELEASE(_colorAttachments);
    KMTL4_RELEASE(_depthAttachment);
    KMTL4_RELEASE(_stencilAttachment);
    KMTL4_RELEASE(_rasterizationRateMap);
    KMTL4_RELEASE(_visibilityResultBuffer);
    KMTL4_SUPER_DEALLOC();
}

- (MTLRenderPassColorAttachmentDescriptorArray *)colorAttachments
{
    return _colorAttachments;
}

- (MTLRenderPassDepthAttachmentDescriptor *)depthAttachment
{
    if (!_depthAttachment)
        _depthAttachment = [[MTLRenderPassDepthAttachmentDescriptor alloc] init];
    return _depthAttachment;
}

- (void)setDepthAttachment:(MTLRenderPassDepthAttachmentDescriptor *)depthAttachment
{
    if (_depthAttachment != depthAttachment) {
        KMTL4_RELEASE(_depthAttachment);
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
        KMTL4_RELEASE(_stencilAttachment);
        _stencilAttachment = [stencilAttachment copy];
    }
}

- (MTLRenderPassDepthAttachmentDescriptor *)kidoPeekDepthAttachment
{
    return _depthAttachment;
}

- (MTLRenderPassStencilAttachmentDescriptor *)kidoPeekStencilAttachment
{
    return _stencilAttachment;
}

- (void)setSamplePositions:(const MTLSamplePosition *)positions count:(NSUInteger)count
{
    if (!positions || count == 0) {
        _samplePositionCount = 0;
        return;
    }
    if (count > KMTL4_MAX_SAMPLE_POSITIONS)
        return;
    memcpy(_samplePositions, positions, count * sizeof(MTLSamplePosition));
    _samplePositionCount = count;
}

- (NSUInteger)getSamplePositions:(MTLSamplePosition *)positions count:(NSUInteger)count
{
    if (positions && count >= _samplePositionCount && _samplePositionCount > 0)
        memcpy(positions, _samplePositions, _samplePositionCount * sizeof(MTLSamplePosition));
    return _samplePositionCount;
}

- (id)copyWithZone:(NSZone *)zone
{
    MTL4RenderPassDescriptor *c = [[MTL4RenderPassDescriptor allocWithZone:zone] init];
    for (NSUInteger i = 0; i < KMTL_MAX_COLOR_ATTACHMENTS; i++) {
        MTLRenderPassColorAttachmentDescriptor *ca = [_colorAttachments kidoPeekAtIndex:i];
        if (ca)
            [c.colorAttachments setObject:ca atIndexedSubscript:i];
    }
    c->_depthAttachment = [_depthAttachment copyWithZone:zone];
    c->_stencilAttachment = [_stencilAttachment copyWithZone:zone];
    c->_renderTargetArrayLength = _renderTargetArrayLength;
    c->_imageblockSampleLength = _imageblockSampleLength;
    c->_threadgroupMemoryLength = _threadgroupMemoryLength;
    c->_tileWidth = _tileWidth;
    c->_tileHeight = _tileHeight;
    c->_defaultRasterSampleCount = _defaultRasterSampleCount;
    c->_renderTargetWidth = _renderTargetWidth;
    c->_renderTargetHeight = _renderTargetHeight;
    c->_rasterizationRateMap = KMTL4_RETAIN(_rasterizationRateMap);
    c->_visibilityResultBuffer = KMTL4_RETAIN(_visibilityResultBuffer);
    c->_visibilityResultType = _visibilityResultType;
    c->_supportColorAttachmentMapping = _supportColorAttachmentMapping;
    c->_samplePositionCount = _samplePositionCount;
    if (_samplePositionCount > 0)
        memcpy(c->_samplePositions, _samplePositions, _samplePositionCount * sizeof(MTLSamplePosition));
    return c;
}

@end

/* --- MTL4CommitOptions --- */

@implementation MTL4CommitOptions

- (void)dealloc
{
    KMTL4_RELEASE(_feedbackHandlers);
    KMTL4_SUPER_DEALLOC();
}

- (void)addFeedbackHandler:(MTL4CommitFeedbackHandler)block
{
    if (!block)
        return;
    if (!_feedbackHandlers)
        _feedbackHandlers = [[NSMutableArray alloc] init];
    MTL4CommitFeedbackHandler copied = KMTL4_BLOCK_COPY(block);
    if (copied) {
        [_feedbackHandlers addObject:copied];
        KMTL4_BLOCK_RELEASE(copied);
    }
}

- (NSArray *)kidoCopyFeedbackHandlers
{
    if (!_feedbackHandlers || [_feedbackHandlers count] == 0)
        return nil;
    return [_feedbackHandlers copy];
}

@end
