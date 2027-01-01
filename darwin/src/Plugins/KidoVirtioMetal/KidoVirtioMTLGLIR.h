/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#pragma once

#import "KidoVirtioMTLDevice.h"

enum {
    KVM_MTL_ARG_TYPE_BUFFER  = 0u,
    KVM_MTL_ARG_TYPE_TG_MEM  = 1u,
    KVM_MTL_ARG_TYPE_TEXTURE = 2u,
    KVM_MTL_ARG_TYPE_SAMPLER = 3u,

    KVM_MTL_ACCESS_READ_ONLY  = 0u,
    KVM_MTL_ACCESS_READ_WRITE = 1u,
    KVM_MTL_ACCESS_WRITE_ONLY = 2u,

    KVM_MTL_DATA_TYPE_NONE   = 0u,
    KVM_MTL_DATA_TYPE_STRUCT = 1u,
    KVM_MTL_DATA_TYPE_FLOAT  = 3u,
    KVM_MTL_DATA_TYPE_HALF   = 16u,
    KVM_MTL_DATA_TYPE_INT    = 29u,
    KVM_MTL_DATA_TYPE_UINT   = 33u,
    KVM_MTL_DATA_TYPE_UCHAR  = 49u,

    KVM_GLIR_TAG_BITCODE_PREFIXED = 0u,
    KVM_GLIR_TAG_FF_VERTEX        = 1u,
    KVM_GLIR_TAG_FF_FRAGMENT      = 2u,
    KVM_GLIR_TAG_COMPACT_IR       = 3u,
    KVM_GLIR_TAG_ARB_PROGRAM      = 4u,
    KVM_GLIR_TAG_BITCODE_WRAPPER  = 0x0B17C0DEu,

    KVM_GLIR_MAX_BYTES = 16u * 1024u * 1024u,
};

/* Clean-room MTLArgument / MTLBinding descriptor for synthesized pipeline reflection. */
@interface KidoVirtioMTLArgument : NSObject {
@public
    NSString *_name;
    NSUInteger _type;
    NSUInteger _access;
    NSUInteger _index;
    BOOL _active;
    NSUInteger _arrayLength;
    NSUInteger _bufferAlignment;
    NSUInteger _bufferDataSize;
    NSUInteger _bufferDataType;
    NSUInteger _textureType;
    NSUInteger _textureDataType;
    BOOL _isDepthTexture;
}
- (instancetype)initWithName:(NSString *)name
                        type:(NSUInteger)type
                      access:(NSUInteger)access
                       index:(NSUInteger)index;
- (NSString *)name;
- (NSUInteger)type;
- (NSUInteger)access;
- (NSUInteger)index;
- (BOOL)isActive;
- (BOOL)active;
- (BOOL)isUsed;
- (NSUInteger)arrayLength;
- (NSUInteger)bufferAlignment;
- (NSUInteger)bufferDataSize;
- (NSUInteger)bufferDataType;
- (id)bufferStructType;
- (NSUInteger)textureType;
- (NSUInteger)textureDataType;
- (BOOL)isDepthTexture;
@end

/* Clean-room MTLRenderPipelineReflection returned to OpenGL and Metal callers. */
@interface KidoVirtioMTLRenderPipelineReflection : NSObject {
@public
    NSArray *_vertexArguments;
    NSArray *_fragmentArguments;
}
- (instancetype)initWithVertexArguments:(NSArray *)vertexArguments
                      fragmentArguments:(NSArray *)fragmentArguments;
- (NSArray *)vertexArguments;
- (NSArray *)fragmentArguments;
- (NSArray *)vertexBindings;
- (NSArray *)fragmentBindings;
- (NSArray *)tileArguments;
- (NSArray *)tileBindings;
@end

/* Clean-room MTLFunction backed by GLIR lowered to Apple LLVM AIR 2.3 and wrapped in MTLB. */
@interface KidoVirtioMTLGLIRFunction : NSObject {
@public
    KidoVirtioMTLDevice *_device;
    NSUInteger _functionType;
    NSString *_name;
    NSString *_label;
    NSData *_mtlbData;
    NSData *_rawAIRBitcode;
    NSArray *_reflectedArguments;
}
- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
                  functionType:(NSUInteger)functionType
                          name:(NSString *)name
                      mtlbData:(NSData *)mtlbData
                 rawAIRBitcode:(NSData *)rawAIRBitcode
            reflectedArguments:(NSArray *)reflectedArguments;
- (id)device;
- (NSUInteger)functionType;
- (NSString *)name;
- (NSString *)label;
- (void)setLabel:(NSString *)label;
- (NSData *)bitcodeData;
- (NSData *)kidoRawAIRBitcodeData;
- (NSArray *)kidoReflectedArguments;
- (NSArray *)vertexAttributes;
- (NSArray *)stageInputAttributes;
- (NSDictionary *)functionConstantsDictionary;
- (NSUInteger)patchType;
- (NSInteger)patchControlPointCount;
- (NSUInteger)options;
@end

/* Parse AIR LLVM IR text metadata into KidoVirtioMTLArgument objects (returns +1 NSArray). */
NSArray *KidoVirtioMTLParseAIRTextReflection(const char *irText, NSUInteger fnType);

/* Build a +1 retained KidoVirtioMTLRenderPipelineReflection for a render pipeline. */
KidoVirtioMTLRenderPipelineReflection *KidoVirtioMTLBuildRenderPipelineReflection(
    id vertexFunction, id fragmentFunction, id renderPipelineDescriptor);

/* Check whether dynamic GLIR compiler libraries are available in this process. */
BOOL KidoVirtioMTLGLIRIsAvailable(void);

#ifdef KIDO_VIRTIO_MTL_HOST_TEST
void KidoVirtioMTLGLIRSetDisabledForTesting(BOOL disabled);
uint32_t KidoVirtioMTLGLIRGetLoaderInitAttemptCountForTesting(void);
#endif

@interface KidoVirtioMTLDevice (KidoVirtioMTLGLIR)
- (id)newFunctionWithGLCoreIR:(const void *)ir
            inputsDescription:(id)inputsDescription
                 functionType:(NSUInteger)functionType;
@end
