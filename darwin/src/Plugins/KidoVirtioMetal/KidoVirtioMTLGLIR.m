/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMTLGLIR.h"
#import "KidoVirtioMTLLibrary.h"
#include <ctype.h>
#include <dirent.h>
#include <dlfcn.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

@interface NSObject (KidoVirtioMTLGLIRSPI)
- (NSData *)bitcodeData;
- (NSArray *)kidoReflectedArguments;
- (id)vertexDescriptor;
- (id)layouts;
- (id)objectAtIndexedSubscript:(NSUInteger)idx;
- (NSUInteger)stride;
@end

/* --- Dynamic libGLVMPlugin + GPUCompiler libLLVM loader --- */

typedef void (*KvmOglInitFn)(void);
typedef void *(*KvmOglGenerateIRFn)(void *llvmCtx, const void *payload, size_t payloadLen);
typedef void *(*KvmLLVMContextCreateFn)(void);
typedef void (*KvmLLVMContextDisposeFn)(void *ctx);
typedef void (*KvmLLVMDisposeModuleFn)(void *mod);
typedef void *(*KvmLLVMWriteBitcodeToMemBufFn)(void *mod);
typedef const char *(*KvmLLVMGetBufStartFn)(void *memBuf);
typedef size_t (*KvmLLVMGetBufSizeFn)(void *memBuf);
typedef void (*KvmLLVMDisposeMemBufFn)(void *memBuf);
typedef char *(*KvmLLVMPrintModuleToStrFn)(void *mod);
typedef void (*KvmLLVMDisposeMessageFn)(char *msg);
typedef void *(*KvmLLVMCreateMemBufCopyFn)(const char *data, size_t len, const char *name);
typedef int (*KvmLLVMParseBitcodeInCtx2Fn)(void *ctx, void *memBuf, void **outMod);

typedef struct KvmGLIRLoader {
    BOOL ready;
    void *glvmHandle;
    void *llvmHandle;
    KvmOglInitFn oglInit;
    KvmOglGenerateIRFn oglGenerateIR;
    KvmLLVMContextCreateFn ctxCreate;
    KvmLLVMContextDisposeFn ctxDispose;
    KvmLLVMDisposeModuleFn disposeModule;
    KvmLLVMWriteBitcodeToMemBufFn writeBitcode;
    KvmLLVMGetBufStartFn bufStart;
    KvmLLVMGetBufSizeFn bufSize;
    KvmLLVMDisposeMemBufFn disposeMemBuf;
    KvmLLVMPrintModuleToStrFn printModule;
    KvmLLVMDisposeMessageFn disposeMessage;
    KvmLLVMCreateMemBufCopyFn createMemBufCopy;
    KvmLLVMParseBitcodeInCtx2Fn parseBitcode2;
} KvmGLIRLoader;

static KvmGLIRLoader gGLIRLoader;
static dispatch_once_t gGLIRInitOnce;

#ifdef KIDO_VIRTIO_MTL_HOST_TEST
static BOOL gGLIRDisabledForTest = NO;
static uint32_t gGLIRLoaderInitAttemptCount = 0u;

void
KidoVirtioMTLGLIRSetDisabledForTesting(BOOL disabled)
{
    gGLIRDisabledForTest = disabled;
}

uint32_t
KidoVirtioMTLGLIRGetLoaderInitAttemptCountForTesting(void)
{
    return gGLIRLoaderInitAttemptCount;
}
#endif

static BOOL
KvmParseUintSuffix(const char *s, size_t len, unsigned long *outVal)
{
    if (!s || len == 0u || len > 18u)
        return NO;
    unsigned long v = 0ul;
    for (size_t i = 0u; i < len; i++) {
        if (!isdigit((unsigned char)s[i]))
            return NO;
        v = v * 10ul + (unsigned long)(s[i] - '0');
    }
    if (outVal)
        *outVal = v;
    return YES;
}

static void *
KvmOpenGLVMPlugin(char *verOut, size_t verOutCap)
{
    static const char kOpenGLLibDir[] =
        "/System/Library/Frameworks/OpenGL.framework/Versions/A/Libraries";
    static const char kPrefix[] = "libGLVMPlugin";
    static const char kSuffix[] = ".dylib";
    const size_t prefixLen = sizeof(kPrefix) - 1u;
    const size_t suffixLen = sizeof(kSuffix) - 1u;

    if (verOut && verOutCap > 0u)
        verOut[0] = '\0';

    /* 1. Scan OpenGL Libraries directory for the highest versioned libGLVMPlugin<ver>.dylib. */
    char bestName[256];
    char bestVer[64];
    unsigned long bestVerNum = 0ul;
    BOOL foundVersioned = NO;
    bestName[0] = '\0';
    bestVer[0] = '\0';

    DIR *dir = opendir(kOpenGLLibDir);
    if (dir) {
        struct dirent *ent = NULL;
        while ((ent = readdir(dir)) != NULL) {
            const char *nm = ent->d_name;
            size_t nmLen = strlen(nm);
            if (nmLen <= prefixLen + suffixLen)
                continue;
            if (strncmp(nm, kPrefix, prefixLen) != 0)
                continue;
            if (strcmp(nm + nmLen - suffixLen, kSuffix) != 0)
                continue;
            const char *verStart = nm + prefixLen;
            size_t verLen = nmLen - prefixLen - suffixLen;
            unsigned long verNum = 0ul;
            if (!KvmParseUintSuffix(verStart, verLen, &verNum))
                continue;
            if (!foundVersioned || verNum > bestVerNum) {
                foundVersioned = YES;
                bestVerNum = verNum;
                snprintf(bestName, sizeof(bestName), "%s/%s", kOpenGLLibDir, nm);
                if (verLen < sizeof(bestVer)) {
                    memcpy(bestVer, verStart, verLen);
                    bestVer[verLen] = '\0';
                }
            }
        }
        closedir(dir);
    }

    if (foundVersioned && bestName[0] != '\0') {
        void *h = dlopen(bestName, RTLD_LAZY | RTLD_LOCAL);
        if (h) {
            if (verOut && verOutCap > 0u)
                snprintf(verOut, verOutCap, "%s", bestVer);
            return h;
        }
    }

    /* 2. Probe GPUCompiler.framework/Versions/Current symlink target for versioned dylib. */
    char linkBuf[128];
    ssize_t linkLen = readlink(
        "/System/Library/PrivateFrameworks/GPUCompiler.framework/Versions/Current",
        linkBuf, sizeof(linkBuf) - 1u);
    if (linkLen > 0) {
        linkBuf[linkLen] = '\0';
        const char *base = strrchr(linkBuf, '/');
        base = base ? (base + 1) : linkBuf;
        unsigned long verNum = 0ul;
        if (KvmParseUintSuffix(base, strlen(base), &verNum)) {
            char cand[512];
            snprintf(cand, sizeof(cand), "%s/%s%s%s", kOpenGLLibDir, kPrefix, base, kSuffix);
            void *h = dlopen(cand, RTLD_LAZY | RTLD_LOCAL);
            if (h) {
                if (verOut && verOutCap > 0u)
                    snprintf(verOut, verOutCap, "%s", base);
                return h;
            }
        }
    }

    /* 3. Fallback to unversioned libGLVMPlugin.dylib. */
    char fallbackPath[512];
    snprintf(fallbackPath, sizeof(fallbackPath), "%s/%s%s", kOpenGLLibDir, kPrefix, kSuffix);
    return dlopen(fallbackPath, RTLD_LAZY | RTLD_LOCAL);
}

static void *
KvmOpenGPUCompilerLLVM(const char *verHint)
{
    static const char kGPUCompVersionsDir[] =
        "/System/Library/PrivateFrameworks/GPUCompiler.framework/Versions";
    char path[512];

    /* 1. Exact version match with libGLVMPlugin<ver>.dylib so C++ LLVMContext ABI matches. */
    if (verHint && verHint[0] != '\0') {
        snprintf(path, sizeof(path), "%s/%s/Libraries/libLLVM.dylib", kGPUCompVersionsDir, verHint);
        return dlopen(path, RTLD_LAZY | RTLD_LOCAL);
    }

    /* 2. GPUCompiler.framework/Versions/Current symlink (only when no version hint is set). */
    snprintf(path, sizeof(path), "%s/Current/Libraries/libLLVM.dylib", kGPUCompVersionsDir);
    void *h = dlopen(path, RTLD_LAZY | RTLD_LOCAL);
    if (h)
        return h;

    /* 3. Scan numeric version directories (highest version first). */
    DIR *dir = opendir(kGPUCompVersionsDir);
    if (dir) {
        char bestVer[64];
        unsigned long bestNum = 0ul;
        BOOL found = NO;
        bestVer[0] = '\0';
        struct dirent *ent = NULL;
        while ((ent = readdir(dir)) != NULL) {
            unsigned long v = 0ul;
            if (!KvmParseUintSuffix(ent->d_name, strlen(ent->d_name), &v))
                continue;
            if (!found || v > bestNum) {
                found = YES;
                bestNum = v;
                snprintf(bestVer, sizeof(bestVer), "%s", ent->d_name);
            }
        }
        closedir(dir);
        if (found) {
            snprintf(path, sizeof(path), "%s/%s/Libraries/libLLVM.dylib", kGPUCompVersionsDir, bestVer);
            h = dlopen(path, RTLD_LAZY | RTLD_LOCAL);
            if (h)
                return h;
        }
    }

    return NULL;
}

static void
KvmInitGLIRLoaderOnce(void)
{
#ifdef KIDO_VIRTIO_MTL_HOST_TEST
    gGLIRLoaderInitAttemptCount++;
#endif
    char verHint[64];
    verHint[0] = '\0';

    void *glvm = KvmOpenGLVMPlugin(verHint, sizeof(verHint));
    if (!glvm)
        return;

    void *llvm = KvmOpenGPUCompilerLLVM(verHint);
    void *symHandle = llvm ? llvm : glvm;

    KvmOglGenerateIRFn genIR = (KvmOglGenerateIRFn)dlsym(glvm, "oglCodeGenServiceGenerateIR");
    KvmOglInitFn oglInit = (KvmOglInitFn)dlsym(glvm, "oglCodeGenServiceInitialize");
    KvmLLVMContextCreateFn ctxCreate = (KvmLLVMContextCreateFn)dlsym(symHandle, "LLVMContextCreate");
    KvmLLVMContextDisposeFn ctxDispose = (KvmLLVMContextDisposeFn)dlsym(symHandle, "LLVMContextDispose");
    KvmLLVMDisposeModuleFn disposeMod = (KvmLLVMDisposeModuleFn)dlsym(symHandle, "LLVMDisposeModule");
    KvmLLVMWriteBitcodeToMemBufFn writeBC =
        (KvmLLVMWriteBitcodeToMemBufFn)dlsym(symHandle, "LLVMWriteBitcodeToMemoryBuffer");
    KvmLLVMGetBufStartFn bufStart = (KvmLLVMGetBufStartFn)dlsym(symHandle, "LLVMGetBufferStart");
    KvmLLVMGetBufSizeFn bufSize = (KvmLLVMGetBufSizeFn)dlsym(symHandle, "LLVMGetBufferSize");
    KvmLLVMDisposeMemBufFn disposeBuf =
        (KvmLLVMDisposeMemBufFn)dlsym(symHandle, "LLVMDisposeMemoryBuffer");
    KvmLLVMPrintModuleToStrFn printMod =
        (KvmLLVMPrintModuleToStrFn)dlsym(symHandle, "LLVMPrintModuleToString");
    KvmLLVMDisposeMessageFn disposeMsg =
        (KvmLLVMDisposeMessageFn)dlsym(symHandle, "LLVMDisposeMessage");

    if (!genIR || !ctxCreate || !ctxDispose || !disposeMod || !writeBC ||
        !bufStart || !bufSize || !disposeBuf) {
        return;
    }

    if (oglInit)
        oglInit();

    gGLIRLoader.glvmHandle = glvm;
    gGLIRLoader.llvmHandle = llvm;
    gGLIRLoader.oglInit = oglInit;
    gGLIRLoader.oglGenerateIR = genIR;
    gGLIRLoader.ctxCreate = ctxCreate;
    gGLIRLoader.ctxDispose = ctxDispose;
    gGLIRLoader.disposeModule = disposeMod;
    gGLIRLoader.writeBitcode = writeBC;
    gGLIRLoader.bufStart = bufStart;
    gGLIRLoader.bufSize = bufSize;
    gGLIRLoader.disposeMemBuf = disposeBuf;
    gGLIRLoader.printModule = printMod;
    gGLIRLoader.disposeMessage = disposeMsg;
    gGLIRLoader.createMemBufCopy =
        (KvmLLVMCreateMemBufCopyFn)dlsym(symHandle, "LLVMCreateMemoryBufferWithMemoryRangeCopy");
    gGLIRLoader.parseBitcode2 =
        (KvmLLVMParseBitcodeInCtx2Fn)dlsym(symHandle, "LLVMParseBitcodeInContext2");
    gGLIRLoader.ready = YES;
}

static const KvmGLIRLoader *
KvmGetGLIRLoader(void)
{
#ifdef KIDO_VIRTIO_MTL_HOST_TEST
    if (gGLIRDisabledForTest)
        return NULL;
#endif
    dispatch_once(&gGLIRInitOnce, ^{
        KvmInitGLIRLoaderOnce();
    });
    return gGLIRLoader.ready ? &gGLIRLoader : NULL;
}

BOOL
KidoVirtioMTLGLIRIsAvailable(void)
{
    return KvmGetGLIRLoader() != NULL;
}

/* --- KidoVirtioMTLArgument --- */

@implementation KidoVirtioMTLArgument

- (instancetype)initWithName:(NSString *)name
                        type:(NSUInteger)type
                      access:(NSUInteger)access
                       index:(NSUInteger)index
{
    self = [super init];
    if (!self)
        return nil;
    _name = name ? [name copy] : [@"" copy];
    _type = type;
    _access = access;
    _index = index;
    _active = YES;
    _arrayLength = 1u;
    _bufferAlignment = (type == KVM_MTL_ARG_TYPE_BUFFER) ? 16u : 0u;
    _bufferDataSize = 0u;
    _bufferDataType = (type == KVM_MTL_ARG_TYPE_BUFFER) ? KVM_MTL_DATA_TYPE_UCHAR : KVM_MTL_DATA_TYPE_NONE;
    _textureType = (type == KVM_MTL_ARG_TYPE_TEXTURE) ? (NSUInteger)MTLTextureType2D : 0u;
    _textureDataType = (type == KVM_MTL_ARG_TYPE_TEXTURE) ? KVM_MTL_DATA_TYPE_FLOAT : KVM_MTL_DATA_TYPE_NONE;
    _isDepthTexture = NO;
    return self;
}

- (void)dealloc
{
    KVM_RELEASE(_name);
    KVM_SUPER_DEALLOC();
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLArgument") == 0 ||
               strcmp(pn, "MTLBinding") == 0 ||
               strcmp(pn, "MTLBufferBinding") == 0 ||
               strcmp(pn, "MTLTextureBinding") == 0)) {
        return YES;
    }
    return [super conformsToProtocol:aProtocol];
}

- (NSString *)name { return _name; }
- (NSUInteger)type { return _type; }
- (NSUInteger)access { return _access; }
- (NSUInteger)index { return _index; }
- (BOOL)isActive { return _active; }
- (BOOL)active { return _active; }
- (BOOL)isUsed { return _active; }
- (NSUInteger)arrayLength { return _arrayLength; }
- (NSUInteger)bufferAlignment { return _bufferAlignment; }
- (NSUInteger)bufferDataSize { return _bufferDataSize; }
- (NSUInteger)bufferDataType { return _bufferDataType; }
- (id)bufferStructType { return nil; }
- (NSUInteger)textureType { return _textureType; }
- (NSUInteger)textureDataType { return _textureDataType; }
- (BOOL)isDepthTexture { return _isDepthTexture; }

@end

/* --- KidoVirtioMTLRenderPipelineReflection --- */

@implementation KidoVirtioMTLRenderPipelineReflection

- (instancetype)initWithVertexArguments:(NSArray *)vertexArguments
                      fragmentArguments:(NSArray *)fragmentArguments
{
    self = [super init];
    if (!self)
        return nil;
    _vertexArguments = vertexArguments ? [vertexArguments copy] : [[NSArray alloc] init];
    _fragmentArguments = fragmentArguments ? [fragmentArguments copy] : [[NSArray alloc] init];
    return self;
}

- (void)dealloc
{
    KVM_RELEASE(_vertexArguments);
    KVM_RELEASE(_fragmentArguments);
    KVM_SUPER_DEALLOC();
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && strcmp(pn, "MTLRenderPipelineReflection") == 0)
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (NSArray *)vertexArguments { return _vertexArguments; }
- (NSArray *)fragmentArguments { return _fragmentArguments; }
- (NSArray *)vertexBindings { return _vertexArguments; }
- (NSArray *)fragmentBindings { return _fragmentArguments; }
- (NSArray *)tileArguments { return [NSArray array]; }
- (NSArray *)tileBindings { return [NSArray array]; }

@end

/* --- KidoVirtioMTLGLIRFunction --- */

@implementation KidoVirtioMTLGLIRFunction

- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
                  functionType:(NSUInteger)functionType
                          name:(NSString *)name
                      mtlbData:(NSData *)mtlbData
                 rawAIRBitcode:(NSData *)rawAIRBitcode
            reflectedArguments:(NSArray *)reflectedArguments
{
    self = [super init];
    if (!self)
        return nil;
    _device = KVM_RETAIN(device);
    _functionType = functionType;
    _name = name ? [name copy] : [@"#main" copy];
    _mtlbData = KVM_RETAIN(mtlbData);
    _rawAIRBitcode = KVM_RETAIN(rawAIRBitcode);
    _reflectedArguments = reflectedArguments ? [reflectedArguments copy] : [[NSArray alloc] init];
    return self;
}

- (void)dealloc
{
    KVM_RELEASE(_reflectedArguments);
    KVM_RELEASE(_rawAIRBitcode);
    KVM_RELEASE(_mtlbData);
    KVM_RELEASE(_label);
    KVM_RELEASE(_name);
    KVM_RELEASE(_device);
    KVM_SUPER_DEALLOC();
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLFunction") == 0 || strcmp(pn, "MTLFunctionSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (id)device { return _device; }
- (NSUInteger)functionType { return _functionType; }
- (NSString *)name { return _name; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }
- (NSData *)bitcodeData { return _mtlbData; }
- (NSData *)kidoRawAIRBitcodeData { return _rawAIRBitcode; }
- (NSArray *)kidoReflectedArguments { return _reflectedArguments; }
- (NSArray *)vertexAttributes { return [NSArray array]; }
- (NSArray *)stageInputAttributes { return [NSArray array]; }
- (NSDictionary *)functionConstantsDictionary { return [NSDictionary dictionary]; }
- (NSUInteger)patchType { return 0u; }
- (NSInteger)patchControlPointCount { return -1; }
- (NSUInteger)options { return 0u; }

@end

/* --- AIR LLVM IR metadata parser for reflection synthesis --- */

static const char *
KvmFindInSpan(const char *hay, size_t hayLen, const char *needle)
{
    size_t nLen = strlen(needle);
    if (nLen == 0u || nLen > hayLen)
        return NULL;
    size_t limit = hayLen - nLen;
    for (size_t i = 0u; i <= limit; i++) {
        if (hay[i] == needle[0] && memcmp(hay + i, needle, nLen) == 0)
            return hay + i;
    }
    return NULL;
}

static BOOL
KvmExtractMdU32AfterKey(const char *line, size_t lineLen, const char *keyToken, uint32_t *outVal)
{
    const char *pos = KvmFindInSpan(line, lineLen, keyToken);
    if (!pos)
        return NO;
    const char *end = line + lineLen;
    const char *p = pos + strlen(keyToken);
    while (p < end && (*p == ' ' || *p == ',' || *p == '\t'))
        p++;
    if ((size_t)(end - p) >= 4u && memcmp(p, "i32 ", 4u) == 0) {
        p += 4;
    } else if ((size_t)(end - p) >= 4u && memcmp(p, "i64 ", 4u) == 0) {
        p += 4;
    } else {
        return NO;
    }
    while (p < end && *p == ' ')
        p++;
    if (p >= end || !isdigit((unsigned char)*p))
        return NO;
    unsigned long long val = 0ull;
    while (p < end && isdigit((unsigned char)*p)) {
        val = val * 10ull + (unsigned long long)(*p - '0');
        if (val > (unsigned long long)UINT32_MAX)
            return NO;
        p++;
    }
    if (outVal)
        *outVal = (uint32_t)val;
    return YES;
}

static BOOL
KvmExtractMdStrAfterKey(const char *line, size_t lineLen, const char *keyToken,
                        char *outBuf, size_t outCap)
{
    if (!outBuf || outCap == 0u)
        return NO;
    outBuf[0] = '\0';
    const char *pos = KvmFindInSpan(line, lineLen, keyToken);
    if (!pos)
        return NO;
    const char *end = line + lineLen;
    const char *p = pos + strlen(keyToken);
    while (p < end && (*p == ' ' || *p == ',' || *p == '\t'))
        p++;
    if ((size_t)(end - p) < 2u || p[0] != '!' || p[1] != '"')
        return NO;
    p += 2;
    size_t outLen = 0u;
    while (p < end && *p != '"') {
        if (outLen + 1u < outCap)
            outBuf[outLen++] = *p;
        p++;
    }
    if (p >= end || *p != '"')
        return NO;
    outBuf[outLen] = '\0';
    return outLen > 0u;
}

static void
KvmParseTextureTypeInfo(const char *typeName,
                        NSUInteger *outTexType,
                        NSUInteger *outDataType,
                        BOOL *outIsDepth)
{
    NSUInteger texType = (NSUInteger)MTLTextureType2D;
    NSUInteger dataType = KVM_MTL_DATA_TYPE_FLOAT;
    BOOL isDepth = NO;

    if (!typeName || typeName[0] == '\0') {
        if (outTexType) *outTexType = texType;
        if (outDataType) *outDataType = dataType;
        if (outIsDepth) *outIsDepth = isDepth;
        return;
    }

    const char *lt = strchr(typeName, '<');
    size_t baseLen = lt ? (size_t)(lt - typeName) : strlen(typeName);
    while (baseLen > 0u && typeName[baseLen - 1u] == ' ')
        baseLen--;

    if (baseLen >= 5u && memcmp(typeName, "depth", 5u) == 0)
        isDepth = YES;

    if ((baseLen == 15u && memcmp(typeName, "texture1d_array", 15u) == 0) ||
        (baseLen == 13u && memcmp(typeName, "depth1d_array", 13u) == 0)) {
        texType = (NSUInteger)MTLTextureType1DArray;
    } else if ((baseLen == 9u && memcmp(typeName, "texture1d", 9u) == 0) ||
               (baseLen == 7u && memcmp(typeName, "depth1d", 7u) == 0)) {
        texType = (NSUInteger)MTLTextureType1D;
    } else if ((baseLen == 18u && memcmp(typeName, "texture2d_ms_array", 18u) == 0) ||
               (baseLen == 16u && memcmp(typeName, "depth2d_ms_array", 16u) == 0)) {
        texType = (NSUInteger)MTLTextureType2DMultisampleArray;
    } else if ((baseLen == 12u && memcmp(typeName, "texture2d_ms", 12u) == 0) ||
               (baseLen == 10u && memcmp(typeName, "depth2d_ms", 10u) == 0)) {
        texType = (NSUInteger)MTLTextureType2DMultisample;
    } else if ((baseLen == 15u && memcmp(typeName, "texture2d_array", 15u) == 0) ||
               (baseLen == 13u && memcmp(typeName, "depth2d_array", 13u) == 0)) {
        texType = (NSUInteger)MTLTextureType2DArray;
    } else if ((baseLen == 17u && memcmp(typeName, "texturecube_array", 17u) == 0) ||
               (baseLen == 15u && memcmp(typeName, "depthcube_array", 15u) == 0)) {
        texType = (NSUInteger)MTLTextureTypeCubeArray;
    } else if ((baseLen == 11u && memcmp(typeName, "texturecube", 11u) == 0) ||
               (baseLen == 9u && memcmp(typeName, "depthcube", 9u) == 0)) {
        texType = (NSUInteger)MTLTextureTypeCube;
    } else if (baseLen == 9u && memcmp(typeName, "texture3d", 9u) == 0) {
        texType = (NSUInteger)MTLTextureType3D;
    } else if (baseLen == 14u && memcmp(typeName, "texture_buffer", 14u) == 0) {
        texType = (NSUInteger)MTLTextureTypeTextureBuffer;
    } else {
        texType = (NSUInteger)MTLTextureType2D;
    }

    if (isDepth) {
        dataType = KVM_MTL_DATA_TYPE_FLOAT;
    } else if (lt) {
        const char *elem = lt + 1;
        while (*elem == ' ')
            elem++;
        const char *sep = elem;
        while (*sep && *sep != ',' && *sep != '>' && *sep != ' ')
            sep++;
        size_t elen = (size_t)(sep - elem);
        if (elen == 4u && memcmp(elem, "half", 4u) == 0) {
            dataType = KVM_MTL_DATA_TYPE_HALF;
        } else if ((elen == 3u && memcmp(elem, "int", 3u) == 0) ||
                   (elen == 5u && memcmp(elem, "short", 5u) == 0) ||
                   (elen == 4u && memcmp(elem, "char", 4u) == 0)) {
            dataType = KVM_MTL_DATA_TYPE_INT;
        } else if ((elen == 4u && memcmp(elem, "uint", 4u) == 0) ||
                   (elen == 6u && memcmp(elem, "ushort", 6u) == 0) ||
                   (elen == 5u && memcmp(elem, "uchar", 5u) == 0)) {
            dataType = KVM_MTL_DATA_TYPE_UINT;
        } else {
            dataType = KVM_MTL_DATA_TYPE_FLOAT;
        }
    }

    if (outTexType) *outTexType = texType;
    if (outDataType) *outDataType = dataType;
    if (outIsDepth) *outIsDepth = isDepth;
}

NSArray *
KidoVirtioMTLParseAIRTextReflection(const char *irText, NSUInteger fnType)
{
    NSMutableArray *result = [[NSMutableArray alloc] init];
    if (!irText || !result)
        return result;

    const char *stagePrefix = (fnType == KVM_FN_TYPE_FRAGMENT) ? "fs_" : "vs_";
    const char *p = irText;

    while (*p != '\0') {
        const char *nl = strchr(p, '\n');
        size_t lineLen = nl ? (size_t)(nl - p) : strlen(p);

        /* Metadata node definition lines look like: !12 = !{i32 4, !"air.buffer", ...} */
        if (lineLen > 12u && p[0] == '!' && isdigit((unsigned char)p[1]) &&
            KvmFindInSpan(p, lineLen, " = !{") != NULL) {
            NSUInteger argType = NSUIntegerMax;
            if (KvmFindInSpan(p, lineLen, "!\"air.buffer\"") != NULL) {
                argType = KVM_MTL_ARG_TYPE_BUFFER;
            } else if (KvmFindInSpan(p, lineLen, "!\"air.texture\"") != NULL) {
                argType = KVM_MTL_ARG_TYPE_TEXTURE;
            } else if (KvmFindInSpan(p, lineLen, "!\"air.sampler\"") != NULL) {
                argType = KVM_MTL_ARG_TYPE_SAMPLER;
            }

            if (argType != NSUIntegerMax) {
                uint32_t loc = 0u;
                (void)KvmExtractMdU32AfterKey(p, lineLen, "!\"air.location_index\"", &loc);

                NSUInteger access = KVM_MTL_ACCESS_READ_ONLY;
                if (KvmFindInSpan(p, lineLen, "!\"air.read_write\"") != NULL) {
                    access = KVM_MTL_ACCESS_READ_WRITE;
                } else if (KvmFindInSpan(p, lineLen, "!\"air.write\"") != NULL) {
                    access = KVM_MTL_ACCESS_WRITE_ONLY;
                }

                char explicitName[128];
                BOOL hasExplicitName = KvmExtractMdStrAfterKey(
                    p, lineLen, "!\"air.arg_name\"", explicitName, sizeof(explicitName));

                char synthName[128];
                if (hasExplicitName) {
                    snprintf(synthName, sizeof(synthName), "%s", explicitName);
                } else if (argType == KVM_MTL_ARG_TYPE_BUFFER) {
                    if (loc == 0u) {
                        snprintf(synthName, sizeof(synthName), "%suniform_buffer", stagePrefix);
                    } else if (fnType == KVM_FN_TYPE_VERTEX && loc >= 18u) {
                        snprintf(synthName, sizeof(synthName), "vs_ubo_%u", loc - 18u);
                    } else if (fnType == KVM_FN_TYPE_FRAGMENT && loc >= 2u) {
                        snprintf(synthName, sizeof(synthName), "fs_ubo_%u", loc - 2u);
                    } else {
                        snprintf(synthName, sizeof(synthName), "%sbuffer_%u", stagePrefix, loc);
                    }
                } else if (argType == KVM_MTL_ARG_TYPE_TEXTURE) {
                    snprintf(synthName, sizeof(synthName), "%stex_%u", stagePrefix, loc);
                } else {
                    snprintf(synthName, sizeof(synthName), "%ssmp_%u", stagePrefix, loc);
                }

                NSString *nsName = [NSString stringWithUTF8String:synthName];
                KidoVirtioMTLArgument *arg = [[KidoVirtioMTLArgument alloc]
                    initWithName:nsName
                            type:argType
                          access:access
                           index:(NSUInteger)loc];
                if (arg) {
                    if (KvmFindInSpan(p, lineLen, "!\"air.arg_unused\"") != NULL)
                        arg->_active = NO;
                    if (argType == KVM_MTL_ARG_TYPE_BUFFER) {
                        uint32_t bufSz = 0u;
                        if (KvmExtractMdU32AfterKey(p, lineLen, "!\"air.buffer_size\"", &bufSz))
                            arg->_bufferDataSize = (NSUInteger)bufSz;
                    } else if (argType == KVM_MTL_ARG_TYPE_TEXTURE) {
                        char typeName[128];
                        if (KvmExtractMdStrAfterKey(p, lineLen, "!\"air.arg_type_name\"",
                                                    typeName, sizeof(typeName))) {
                            KvmParseTextureTypeInfo(typeName,
                                                    &arg->_textureType,
                                                    &arg->_textureDataType,
                                                    &arg->_isDepthTexture);
                        }
                    }
                    [result addObject:arg];
                    KVM_RELEASE(arg);
                }
            }
        }

        if (!nl)
            break;
        p = nl + 1;
    }

    return result;
}

static NSArray *
KvmReflectFunctionArguments(id fn, NSUInteger fnType)
{
    if (!fn)
        return [[NSArray alloc] init];
    if ([fn respondsToSelector:@selector(kidoReflectedArguments)]) {
        NSArray *cached = [fn kidoReflectedArguments];
        return cached ? [cached copy] : [[NSArray alloc] init];
    }

    /* Optional path for non-GLIR MTLFunction carrying raw LLVM AIR bitcode. */
    NSData *bc = [fn respondsToSelector:@selector(bitcodeData)] ? [fn bitcodeData] : nil;
    const uint8_t *bytes = bc ? (const uint8_t *)[bc bytes] : NULL;
    size_t len = bc ? (size_t)[bc length] : 0u;
    if (!bytes || len < 4u)
        return [[NSArray alloc] init];

    /* Only parse raw LLVM bitcode ('BC\xC0\xDE' or 0x0B17C0DE wrapper) before loading LLVM. */
    BOOL isRawBC = (bytes[0] == 'B' && bytes[1] == 'C' && bytes[2] == 0xC0u && bytes[3] == 0xDEu);
    BOOL isWrapBC = (bytes[0] == 0xDEu && bytes[1] == 0xC0u && bytes[2] == 0x17u && bytes[3] == 0x0Bu);
    if (!isRawBC && !isWrapBC)
        return [[NSArray alloc] init];

    const KvmGLIRLoader *ldr = KvmGetGLIRLoader();
    if (!ldr || !ldr->createMemBufCopy || !ldr->parseBitcode2 ||
        !ldr->printModule || !ldr->disposeMessage) {
        return [[NSArray alloc] init];
    }

    void *ctx = ldr->ctxCreate();
    if (!ctx)
        return [[NSArray alloc] init];

    void *mbuf = ldr->createMemBufCopy((const char *)bytes, len, "air");
    if (!mbuf) {
        ldr->ctxDispose(ctx);
        return [[NSArray alloc] init];
    }

    void *mod = NULL;
    int rc = ldr->parseBitcode2(ctx, mbuf, &mod);
    ldr->disposeMemBuf(mbuf);
    if (rc != 0 || !mod) {
        if (mod)
            ldr->disposeModule(mod);
        ldr->ctxDispose(ctx);
        return [[NSArray alloc] init];
    }

    NSArray *parsed = nil;
    char *irText = ldr->printModule(mod);
    if (irText) {
        parsed = KidoVirtioMTLParseAIRTextReflection(irText, fnType);
        ldr->disposeMessage(irText);
    }
    ldr->disposeModule(mod);
    ldr->ctxDispose(ctx);
    return parsed ? parsed : [[NSArray alloc] init];
}

KidoVirtioMTLRenderPipelineReflection *
KidoVirtioMTLBuildRenderPipelineReflection(id vertexFunction,
                                           id fragmentFunction,
                                           id renderPipelineDescriptor)
{
    NSArray *vsBase = KvmReflectFunctionArguments(vertexFunction, KVM_FN_TYPE_VERTEX);
    NSMutableArray *vArgs = [[NSMutableArray alloc] init];

    /* Synthesize vertexBuffer.<N> entries for active vertexDescriptor layouts. */
    id vd = KvmGetObj(renderPipelineDescriptor, @selector(vertexDescriptor));
    id vLayouts = vd ? KvmGetObj(vd, @selector(layouts)) : nil;
    if (vLayouts) {
        uint32_t vbSeq = 0u;
        for (uint32_t i = 0u; i < KMTL_MAX_VERTEX_LAYOUTS; i++) {
            id layout = [vLayouts objectAtIndexedSubscript:i];
            NSUInteger stride = KvmGetUInt(layout, @selector(stride), 0u);
            if (stride == 0u)
                continue;
            NSString *vbName = [NSString stringWithFormat:@"vertexBuffer.%u", vbSeq++];
            KidoVirtioMTLArgument *vbArg = [[KidoVirtioMTLArgument alloc]
                initWithName:vbName
                        type:KVM_MTL_ARG_TYPE_BUFFER
                      access:KVM_MTL_ACCESS_READ_ONLY
                       index:(NSUInteger)i];
            if (vbArg) {
                vbArg->_bufferDataType = KVM_MTL_DATA_TYPE_STRUCT;
                vbArg->_bufferDataSize = (stride == NSUIntegerMax) ? 0u : stride;
                [vArgs addObject:vbArg];
                KVM_RELEASE(vbArg);
            }
        }
    }

    if (vsBase) {
        [vArgs addObjectsFromArray:vsBase];
        KVM_RELEASE(vsBase);
    }

    NSArray *fArgs = KvmReflectFunctionArguments(fragmentFunction, KVM_FN_TYPE_FRAGMENT);
    KidoVirtioMTLRenderPipelineReflection *refl =
        [[KidoVirtioMTLRenderPipelineReflection alloc] initWithVertexArguments:vArgs
                                                             fragmentArguments:fArgs];
    KVM_RELEASE(vArgs);
    KVM_RELEASE(fArgs);
    return refl;
}

/* --- GLIR validation and lowering --- */

static BOOL
KvmValidateGLIRPayload(const uint8_t *payload, uint32_t byteLen)
{
    if (!payload || byteLen < 4u || byteLen > KVM_GLIR_MAX_BYTES)
        return NO;

    uint32_t tag = 0u;
    memcpy(&tag, payload, sizeof(tag));

    switch (tag) {
    case KVM_GLIR_TAG_BITCODE_PREFIXED:
        return byteLen >= 8u;
    case KVM_GLIR_TAG_FF_VERTEX:
    case KVM_GLIR_TAG_FF_FRAGMENT:
    case KVM_GLIR_TAG_ARB_PROGRAM:
        return byteLen > 4u;
    case KVM_GLIR_TAG_COMPACT_IR:
        /* 4-byte tag + 24-byte compact IR header */
        return byteLen >= 28u;
    case KVM_GLIR_TAG_BITCODE_WRAPPER:
        return byteLen >= 20u;
    default:
        return NO;
    }
}

@implementation KidoVirtioMTLDevice (KidoVirtioMTLGLIR)

- (id)newFunctionWithGLCoreIR:(const void *)ir
            inputsDescription:(id)inputsDescription
                 functionType:(NSUInteger)functionType
{
    (void)inputsDescription;

    if (!ir)
        return nil;
    if (functionType != KVM_FN_TYPE_VERTEX &&
        functionType != KVM_FN_TYPE_FRAGMENT &&
        functionType != KVM_FN_TYPE_KERNEL) {
        return nil;
    }

    uint32_t byteLen = 0u;
    memcpy(&byteLen, ir, sizeof(byteLen));
    const uint8_t *payload = (const uint8_t *)ir + 4u;
    if (!KvmValidateGLIRPayload(payload, byteLen))
        return nil;

    const KvmGLIRLoader *ldr = KvmGetGLIRLoader();
    if (!ldr)
        return nil;

    void *ctx = ldr->ctxCreate();
    if (!ctx)
        return nil;

    void *mod = ldr->oglGenerateIR(ctx, payload, (size_t)byteLen);
    if (!mod) {
        ldr->ctxDispose(ctx);
        return nil;
    }

    NSArray *reflectedArgs = nil;
    if (ldr->printModule && ldr->disposeMessage) {
        char *irText = ldr->printModule(mod);
        if (irText) {
            reflectedArgs = KidoVirtioMTLParseAIRTextReflection(irText, functionType);
            ldr->disposeMessage(irText);
        }
    }

    void *mbuf = ldr->writeBitcode(mod);
    if (!mbuf) {
        KVM_RELEASE(reflectedArgs);
        ldr->disposeModule(mod);
        ldr->ctxDispose(ctx);
        return nil;
    }

    const char *bcStart = ldr->bufStart(mbuf);
    size_t bcLen = ldr->bufSize(mbuf);
    NSData *rawAIR = nil;
    NSData *mtlbData = nil;

    if (bcStart && bcLen >= 4u && bcLen <= (size_t)KMTL_MAX_IN_PAYLOAD) {
        rawAIR = [[NSData alloc] initWithBytes:bcStart length:bcLen];
        size_t mtlbLen = 0u;
        uint8_t *mtlbBuf = KidoVirtioMTLWrapRawAIRToMTLB(
            (const uint8_t *)bcStart, bcLen, "#main", (uint32_t)functionType, &mtlbLen);
        if (mtlbBuf && mtlbLen > 0u) {
            mtlbData = [[NSData alloc] initWithBytes:mtlbBuf length:mtlbLen];
        }
        free(mtlbBuf);
    }

    ldr->disposeMemBuf(mbuf);
    ldr->disposeModule(mod);
    ldr->ctxDispose(ctx);

    if (!rawAIR || !mtlbData) {
        KVM_RELEASE(rawAIR);
        KVM_RELEASE(mtlbData);
        KVM_RELEASE(reflectedArgs);
        return nil;
    }

    KidoVirtioMTLGLIRFunction *fn =
        [[KidoVirtioMTLGLIRFunction alloc] initWithDevice:self
                                             functionType:functionType
                                                     name:@"#main"
                                                 mtlbData:mtlbData
                                            rawAIRBitcode:rawAIR
                                       reflectedArguments:reflectedArgs];
    KVM_RELEASE(rawAIR);
    KVM_RELEASE(mtlbData);
    KVM_RELEASE(reflectedArgs);
    return fn;
}

@end
