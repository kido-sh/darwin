/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMTLLibrary.h"
#import "KidoVirtioMTLTransport.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

@interface NSObject (KidoVirtioMTLLibrarySPI)
- (NSData *)bitcodeData;
- (NSString *)name;
- (NSUInteger)functionType;
- (NSArray *)functions;
- (NSArray *)privateFunctions;
- (NSArray *)binaryFunctions;
- (NSDictionary *)groups;
@end

/* --- AIR bitcode validation and stitching reflection --- */

static BOOL
KvmIsValidAIRBitcode(const uint8_t *bytes, size_t len)
{
    if (!bytes || len < 4u)
        return NO;
    /* Standard LLVM raw bitcode ('B','C',0xC0,0xDE) */
    if (bytes[0] == 'B' && bytes[1] == 'C' && bytes[2] == 0xC0u && bytes[3] == 0xDEu)
        return YES;
    /* Darwin LLVM bitcode wrapper (0x0B17C0DE little-endian) */
    if (bytes[0] == 0xDEu && bytes[1] == 0xC0u && bytes[2] == 0x17u && bytes[3] == 0x0Bu)
        return YES;
    /* Apple metallib container ('M','T','L','B') */
    if (bytes[0] == 'M' && bytes[1] == 'T' && bytes[2] == 'L' && bytes[3] == 'B')
        return YES;
    return NO;
}

static BOOL
KvmIsMTLBOrFatContainer(const uint8_t *bytes, size_t len)
{
    if (!bytes || len < 4u)
        return NO;
    if (bytes[0] == 'M' && bytes[1] == 'T' && bytes[2] == 'L' && bytes[3] == 'B')
        return YES;
    uint32_t m = ((uint32_t)bytes[0] << 24) | ((uint32_t)bytes[1] << 16) |
                 ((uint32_t)bytes[2] << 8) | (uint32_t)bytes[3];
    return (m == 0xCAFEBABEu || m == 0xBEBAFECAu || m == 0xCBFEBABEu ||
            m == 0xCAFEBABFu || m == 0xBFBAFECAu);
}

static inline void
KvmPutLE16(uint8_t *dst, uint16_t v)
{
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8) & 0xFFu);
}

static inline void
KvmPutLE32(uint8_t *dst, uint32_t v)
{
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8) & 0xFFu);
    dst[2] = (uint8_t)((v >> 16) & 0xFFu);
    dst[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static inline void
KvmPutLE64(uint8_t *dst, uint64_t v)
{
    KvmPutLE32(dst, (uint32_t)(v & 0xFFFFFFFFULL));
    KvmPutLE32(dst + 4, (uint32_t)(v >> 32));
}

static uint8_t
KvmMTLTypeToMTLBType(uint32_t mtlFnType)
{
    switch (mtlFnType) {
    case KVM_FN_TYPE_VERTEX:
        return 0u;
    case KVM_FN_TYPE_FRAGMENT:
        return 1u;
    case KVM_FN_TYPE_KERNEL:
        return 2u;
    case KVM_FN_TYPE_VISIBLE:
        return 4u;
    case KVM_FN_TYPE_INTERSECTION:
        return 5u;
    default:
        return 2u;
    }
}

/*
 * Wrap one or more raw LLVM AIR bitcode blobs into an Apple MTLB v1.2 container
 * for host VirtioMetal library upload (used for single shaders and entry + linked
 * visible functions).
 */
uint8_t *
KidoVirtioMTLWrapAIRFunctionsToMTLB(const KidoVirtioMTLAIRFuncBlob *funcs,
                                    size_t count,
                                    size_t *outLen)
{
    if (outLen)
        *outLen = 0;
    if (!funcs || count == 0u || count > 64u)
        return NULL;

    const size_t kHdrSize = 88u;
    size_t fnEntriesBytes = 0u;
    size_t totalBitcodeLen = 0u;

    for (size_t i = 0u; i < count; i++) {
        if (!funcs[i].bitcode || funcs[i].bitcodeLen < 4u ||
            !funcs[i].fnName || funcs[i].fnName[0] == '\0') {
            return NULL;
        }
        size_t nameLen = strlen(funcs[i].fnName);
        if (nameLen > 512u)
            return NULL;
        /*
         * Function list entry layout:
         *   u32 entry_sz
         *   "NAME" u16(nameLen + 1) char[nameLen + 1]
         *   "TYPE" u16(1) u8(mtlbType)
         *   "OFFT" u16(24) u8[24] (bc_rel_off at offset 16)
         *   "MDSZ" u16(8) u64(bitcodeLen)
         *   "ENDT"
         */
        size_t entrySz = 4u + (4u + 2u + nameLen + 1u) + (4u + 2u + 1u) +
                         (4u + 2u + 24u) + (4u + 2u + 8u) + 4u;
        if (entrySz > SIZE_MAX - fnEntriesBytes)
            return NULL;
        fnEntriesBytes += entrySz;
        if (funcs[i].bitcodeLen > (size_t)KMTL_MAX_IN_PAYLOAD - totalBitcodeLen)
            return NULL;
        totalBitcodeLen += funcs[i].bitcodeLen;
    }

    size_t fnListTotal = 4u + fnEntriesBytes;
    size_t bcOff = KvmAlign8(kHdrSize + fnListTotal);
    if (bcOff >= (size_t)KMTL_MAX_IN_PAYLOAD ||
        totalBitcodeLen > (size_t)KMTL_MAX_IN_PAYLOAD - bcOff) {
        return NULL;
    }
    size_t totalSize = bcOff + totalBitcodeLen;

    uint8_t *buf = (uint8_t *)calloc(1u, totalSize);
    if (!buf)
        return NULL;

    /* 88-byte MTLB header */
    buf[0] = 'M';
    buf[1] = 'T';
    buf[2] = 'L';
    buf[3] = 'B';
    KvmPutLE16(buf + 4, 0x8001u);  /* macOS target platform */
    KvmPutLE16(buf + 6, 1u);       /* format major */
    KvmPutLE16(buf + 8, 2u);       /* format minor */
    buf[10] = 0u;                  /* file type: executable metallib */
    buf[11] = 1u;                  /* os: macOS */
    KvmPutLE16(buf + 12, 15u);     /* os major */
    KvmPutLE16(buf + 14, 0u);      /* os minor */
    KvmPutLE64(buf + 16, (uint64_t)totalSize);
    KvmPutLE64(buf + 24, (uint64_t)kHdrSize);       /* fn_off */
    KvmPutLE64(buf + 32, (uint64_t)fnEntriesBytes); /* fn_sz (bytes after u32 fn_count) */
    KvmPutLE64(buf + 40, (uint64_t)bcOff);          /* pub_off */
    KvmPutLE64(buf + 48, 0ULL);                     /* pub_sz */
    KvmPutLE64(buf + 56, (uint64_t)bcOff);          /* priv_off */
    KvmPutLE64(buf + 64, 0ULL);                     /* priv_sz */
    KvmPutLE64(buf + 72, (uint64_t)bcOff);          /* bc_off */
    KvmPutLE64(buf + 80, (uint64_t)totalBitcodeLen); /* bc_sz */

    size_t p = kHdrSize;
    KvmPutLE32(buf + p, (uint32_t)count);
    p += 4u;

    size_t curBcOff = 0u;
    for (size_t i = 0u; i < count; i++) {
        size_t nameLen = strlen(funcs[i].fnName);
        uint8_t mtlbType = KvmMTLTypeToMTLBType(funcs[i].mtlFnType);
        size_t entrySz = 4u + (4u + 2u + nameLen + 1u) + (4u + 2u + 1u) +
                         (4u + 2u + 24u) + (4u + 2u + 8u) + 4u;

        KvmPutLE32(buf + p, (uint32_t)entrySz); p += 4u;

        memcpy(buf + p, "NAME", 4u); p += 4u;
        KvmPutLE16(buf + p, (uint16_t)(nameLen + 1u)); p += 2u;
        memcpy(buf + p, funcs[i].fnName, nameLen); p += nameLen;
        buf[p++] = '\0';

        memcpy(buf + p, "TYPE", 4u); p += 4u;
        KvmPutLE16(buf + p, 1u); p += 2u;
        buf[p++] = mtlbType;

        memcpy(buf + p, "OFFT", 4u); p += 4u;
        KvmPutLE16(buf + p, 24u); p += 2u;
        /* pub_off=0, priv_off=0, bc_rel_off=curBcOff */
        KvmPutLE64(buf + p + 16u, (uint64_t)curBcOff);
        p += 24u;

        memcpy(buf + p, "MDSZ", 4u); p += 4u;
        KvmPutLE16(buf + p, 8u); p += 2u;
        KvmPutLE64(buf + p, (uint64_t)funcs[i].bitcodeLen); p += 8u;

        memcpy(buf + p, "ENDT", 4u); p += 4u;

        memcpy(buf + bcOff + curBcOff, funcs[i].bitcode, funcs[i].bitcodeLen);
        curBcOff += funcs[i].bitcodeLen;
    }

    if (outLen)
        *outLen = totalSize;
    return buf;
}

/*
 * Wrap raw LLVM AIR bitcode into a minimal 1-function Apple MTLB v1.2 container
 * for host VirtioMetal library upload.
 */
uint8_t *
KidoVirtioMTLWrapRawAIRToMTLB(const uint8_t *bitcode, size_t bitcodeLen,
                              const char *fnName, uint32_t mtlFnType,
                              size_t *outLen)
{
    KidoVirtioMTLAIRFuncBlob blob;
    blob.bitcode = bitcode;
    blob.bitcodeLen = bitcodeLen;
    blob.fnName = fnName;
    blob.mtlFnType = mtlFnType;
    return KidoVirtioMTLWrapAIRFunctionsToMTLB(&blob, 1u, outLen);
}

/*
 * Serializes a minimal Apple Metal stitching-reflection header payload suitable for
 * -reflectionWithFunction:options:0x20000000 sync:completionHandler:.
 * Header format (all little-endian):
 *   u32 magic   = 0x4C544D53 ('SMTL')
 *   u32 version = 1
 *   u32 flags   = 0 (stitchable reflection)
 *   u32 argCount = 0
 *   u32 returnType = 0 (MTLDataTypeNone)
 *   u32 nameLen = strlen(fnName)
 *   char name[nameLen + 1] (NUL-terminated, padded to 8 bytes)
 */
void *
KidoVirtioMTLBuildStitchingReflection(const uint8_t *bitcode, size_t bitcodeLen,
                                      const char *fnName, size_t *outLen)
{
    if (outLen)
        *outLen = 0;
    if (!KvmIsValidAIRBitcode(bitcode, bitcodeLen))
        return NULL;

    const char *safeName = (fnName && fnName[0] != '\0') ? fnName : "anonymous";
    size_t nameLen = strlen(safeName);
    if (nameLen > 1024u)
        nameLen = 1024u;

    size_t hdrBytes = 24u;
    size_t totalBytes = KvmAlign8(hdrBytes + nameLen + 1u);
    uint8_t *buf = (uint8_t *)calloc(1u, totalBytes);
    if (!buf)
        return NULL;

    uint32_t hdr[6];
    hdr[0] = 0x4C544D53u; /* 'SMTL' */
    hdr[1] = 1u;
    hdr[2] = 0u;
    hdr[3] = 0u;
    hdr[4] = 0u;
    hdr[5] = (uint32_t)nameLen;
    memcpy(buf, hdr, sizeof(hdr));
    memcpy(buf + hdrBytes, safeName, nameLen);
    buf[hdrBytes + nameLen] = '\0';

    if (outLen)
        *outLen = totalBytes;
    return buf;
}

static uint64_t
KvmFNV1a64Update(uint64_t h, const void *data, size_t len)
{
    const uint8_t *p = (const uint8_t *)data;
    for (size_t i = 0; i < len; i++) {
        h ^= (uint64_t)p[i];
        h *= 1099511628211ULL;
    }
    return h;
}

static uint64_t
KvmFNV1a64(const void *data, size_t len, const char *name)
{
    uint64_t h = KvmFNV1a64Update(14695981039346656037ULL, data, len);
    h ^= 0xFFu;
    h *= 1099511628211ULL;
    if (name)
        h = KvmFNV1a64Update(h, name, strlen(name));
    return h;
}

static void
KvmCollectLinkedFuncArray(NSArray *arr,
                          KidoVirtioMTLAIRFuncBlob *blobs,
                          size_t *ioCount,
                          size_t maxCount)
{
    if (!arr || ![arr isKindOfClass:[NSArray class]])
        return;
    NSUInteger n = [arr count];
    for (NSUInteger i = 0u; i < n && *ioCount < maxCount; i++) {
        id item = [arr objectAtIndex:i];
        if (!item)
            continue;
        NSString *nm = [item respondsToSelector:@selector(name)] ? [item name] : nil;
        const char *cName = nm ? [nm UTF8String] : NULL;
        if (!cName || cName[0] == '\0')
            continue;
        NSData *bc = [item respondsToSelector:@selector(bitcodeData)] ? [item bitcodeData] : nil;
        const uint8_t *bcBytes = bc ? (const uint8_t *)[bc bytes] : NULL;
        size_t bcLen = bc ? (size_t)[bc length] : 0u;
        if (!bcBytes || bcLen < 4u || KvmIsMTLBOrFatContainer(bcBytes, bcLen) ||
            !KvmIsValidAIRBitcode(bcBytes, bcLen)) {
            continue;
        }
        BOOL dup = NO;
        for (size_t j = 0u; j < *ioCount; j++) {
            if (strcmp(blobs[j].fnName, cName) == 0) {
                dup = YES;
                break;
            }
        }
        if (dup)
            continue;
        NSUInteger ft = KvmGetUInt(item, @selector(functionType), KVM_FN_TYPE_VISIBLE);
        if (ft == 0u)
            ft = KVM_FN_TYPE_VISIBLE;
        blobs[*ioCount].bitcode = bcBytes;
        blobs[*ioCount].bitcodeLen = bcLen;
        blobs[*ioCount].fnName = cName;
        blobs[*ioCount].mtlFnType = (uint32_t)ft;
        (*ioCount)++;
    }
}

static void
KvmCollectLinkedFunctions(id linkedFunctions,
                          KidoVirtioMTLAIRFuncBlob *blobs,
                          size_t *ioCount,
                          size_t maxCount)
{
    if (!linkedFunctions || *ioCount >= maxCount)
        return;
    KvmCollectLinkedFuncArray((NSArray *)KvmGetObj(linkedFunctions, @selector(privateFunctions)),
                              blobs, ioCount, maxCount);
    KvmCollectLinkedFuncArray((NSArray *)KvmGetObj(linkedFunctions, @selector(functions)),
                              blobs, ioCount, maxCount);
    KvmCollectLinkedFuncArray((NSArray *)KvmGetObj(linkedFunctions, @selector(binaryFunctions)),
                              blobs, ioCount, maxCount);
    NSDictionary *groups = (NSDictionary *)KvmGetObj(linkedFunctions, @selector(groups));
    if (groups && [groups isKindOfClass:[NSDictionary class]]) {
        NSArray *vals = [groups allValues];
        NSUInteger vc = [vals count];
        for (NSUInteger i = 0u; i < vc && *ioCount < maxCount; i++) {
            KvmCollectLinkedFuncArray((NSArray *)[vals objectAtIndex:i], blobs, ioCount, maxCount);
        }
    }
}

static IMP
KvmBaseDeviceIMP(SEL sel)
{
    Class base = class_getSuperclass([KidoVirtioMTLDevice class]);
    if (!base)
        return NULL;
    Method m = class_getInstanceMethod(base, sel);
    return m ? method_getImplementation(m) : NULL;
}

/* --- KidoVirtioMTLCompiler --- */

@implementation KidoVirtioMTLCompiler

- (id)device
{
    return _device;
}

- (uint64_t)compilerFlags
{
    return 0;
}

- (void)reflectionWithFunction:(id)fn
                       options:(NSUInteger)opts
                          sync:(BOOL)sync
             completionHandler:(void (^)(NSUInteger status, id data, id error))handler
{
    (void)sync;
    char errBuf[256];
    errBuf[0] = '\0';

    NSString *nm = (fn && [fn respondsToSelector:@selector(name)]) ? [fn name] : nil;
    const char *fnName = nm ? [nm UTF8String] : NULL;

    void *blob = NULL;
    size_t blobLen = 0;

    if ((opts & KVM_OPT_STITCHING_REFLECTION) == 0u) {
        snprintf(errBuf, sizeof(errBuf),
                 "reflection for %s (options 0x%lx): only stitchable reflection is handled locally",
                 fnName ? fnName : "?", (unsigned long)opts);
    } else {
        NSData *bc = (fn && [fn respondsToSelector:@selector(bitcodeData)])
            ? [fn bitcodeData] : nil;
        const uint8_t *bytes = bc ? (const uint8_t *)[bc bytes] : NULL;
        size_t len = bc ? (size_t)[bc length] : 0u;
        if (!bytes || len == 0u) {
            snprintf(errBuf, sizeof(errBuf),
                     "stitching reflection for %s: function carries no AIR bitcode",
                     fnName ? fnName : "?");
        } else {
            blob = KidoVirtioMTLBuildStitchingReflection(bytes, len, fnName, &blobLen);
            if (!blob) {
                snprintf(errBuf, sizeof(errBuf),
                         "stitching reflection for %s: unrecognized AIR bitcode header",
                         fnName ? fnName : "?");
            }
        }
    }

    dispatch_data_t ddata = blob
        ? dispatch_data_create(blob, blobLen, NULL, DISPATCH_DATA_DESTRUCTOR_DEFAULT)
        : NULL;
    free(blob);

    if (handler) {
        if (ddata) {
            handler(0u, KVM_DISPATCH_TO_ID(ddata), nil);
        } else {
            NSString *msg = [NSString stringWithUTF8String:(errBuf[0] ? errBuf : "reflection failed")];
            handler(1u, nil, msg);
        }
    }

#if !__has_feature(objc_arc)
    if (ddata)
        dispatch_release(ddata);
#endif
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector
{
    Class realCompiler = objc_getClass("MTLCompiler");
    NSMethodSignature *sig = realCompiler
        ? [realCompiler instanceMethodSignatureForSelector:aSelector]
        : nil;
    if (!sig)
        sig = [super methodSignatureForSelector:aSelector];
    if (!sig) {
        /* Fallback signature with void return matching selector arity. */
        const char *name = aSelector ? sel_getName(aSelector) : "";
        size_t colons = 0;
        for (const char *p = name; p && *p; p++) {
            if (*p == ':')
                colons++;
        }
        char types[64];
        size_t idx = 0;
        types[idx++] = 'v';
        types[idx++] = '@';
        types[idx++] = ':';
        for (size_t i = 0; i < colons && idx + 1u < sizeof(types); i++)
            types[idx++] = '@';
        types[idx] = '\0';
        sig = [NSMethodSignature signatureWithObjCTypes:types];
    }
    return sig;
}

- (void)forwardInvocation:(NSInvocation *)anInvocation
{
    if (!anInvocation)
        return;
    NSMethodSignature *sig = [anInvocation methodSignature];
    NSUInteger retLen = sig ? [sig methodReturnLength] : 0u;
    if (retLen > 0u && retLen <= 256u) {
        uint8_t zero[256];
        memset(zero, 0, retLen);
        [anInvocation setReturnValue:zero];
    }
}

@end

/* --- KidoVirtioMTLDevice (KidoVirtioMTLLibrary) --- */

@implementation KidoVirtioMTLDevice (KidoVirtioMTLLibrary)

- (id)newDefaultLibrary
{
    IMP imp = KvmBaseDeviceIMP(@selector(newDefaultLibrary));
    if (imp)
        return ((id (*)(id, SEL))imp)(self, @selector(newDefaultLibrary));
    return nil;
}

- (id)newDefaultLibraryWithBundle:(NSBundle *)bundle error:(NSError **)error
{
    IMP imp = KvmBaseDeviceIMP(@selector(newDefaultLibraryWithBundle:error:));
    if (imp)
        return ((id (*)(id, SEL, id, NSError **))imp)(self, @selector(newDefaultLibraryWithBundle:error:), bundle, error);
    return nil;
}

- (id)newLibraryWithSource:(NSString *)source options:(id)options error:(NSError **)error
{
    IMP imp = KvmBaseDeviceIMP(@selector(newLibraryWithSource:options:error:));
    if (imp)
        return ((id (*)(id, SEL, id, id, NSError **))imp)(self, @selector(newLibraryWithSource:options:error:), source, options, error);
    if (error)
        *error = [self kidoErrorWithCode:2 message:"_MTLDevice newLibraryWithSource:options:error: unavailable"];
    return nil;
}

- (void)newLibraryWithSource:(NSString *)source
                     options:(id)options
           completionHandler:(void (^)(id, NSError *))completionHandler
{
    IMP imp = KvmBaseDeviceIMP(@selector(newLibraryWithSource:options:completionHandler:));
    if (imp) {
        ((void (*)(id, SEL, id, id, id))imp)(self, @selector(newLibraryWithSource:options:completionHandler:),
                                             source, options, completionHandler);
        return;
    }
    NSError *err = nil;
    id lib = [self newLibraryWithSource:source options:options error:&err];
    if (completionHandler)
        completionHandler(lib, err);
    KVM_RELEASE(lib);
}

- (id)newLibraryWithData:(dispatch_data_t)data error:(NSError **)error
{
    IMP imp = KvmBaseDeviceIMP(@selector(newLibraryWithData:error:));
    if (imp)
        return ((id (*)(id, SEL, id, NSError **))imp)(self, @selector(newLibraryWithData:error:),
                                                      KVM_DISPATCH_TO_ID(data), error);
    if (error)
        *error = [self kidoErrorWithCode:2 message:"_MTLDevice newLibraryWithData:error: unavailable"];
    return nil;
}

- (id)newLibraryWithFile:(NSString *)filepath error:(NSError **)error
{
    IMP imp = KvmBaseDeviceIMP(@selector(newLibraryWithFile:error:));
    if (imp)
        return ((id (*)(id, SEL, id, NSError **))imp)(self, @selector(newLibraryWithFile:error:), filepath, error);
    return nil;
}

- (id)newLibraryWithURL:(NSURL *)url error:(NSError **)error
{
    IMP imp = KvmBaseDeviceIMP(@selector(newLibraryWithURL:error:));
    if (imp)
        return ((id (*)(id, SEL, id, NSError **))imp)(self, @selector(newLibraryWithURL:error:), url, error);
    return nil;
}

- (id)newLibraryWithDescriptor:(id)descriptor error:(NSError **)error
{
    IMP imp = KvmBaseDeviceIMP(@selector(newLibraryWithDescriptor:error:));
    if (imp)
        return ((id (*)(id, SEL, id, NSError **))imp)(self, @selector(newLibraryWithDescriptor:error:), descriptor, error);
    return nil;
}

- (id)newLibraryWithDescriptorSPI:(id)descriptor error:(NSError **)error
{
    IMP imp = KvmBaseDeviceIMP(@selector(newLibraryWithDescriptorSPI:error:));
    if (imp)
        return ((id (*)(id, SEL, id, NSError **))imp)(self, @selector(newLibraryWithDescriptorSPI:error:), descriptor, error);
    return [self newLibraryWithDescriptor:descriptor error:error];
}

- (void)newLibraryWithDescriptor:(id)descriptor completionHandler:(void (^)(id, NSError *))completionHandler
{
    IMP imp = KvmBaseDeviceIMP(@selector(newLibraryWithDescriptor:completionHandler:));
    if (imp) {
        ((void (*)(id, SEL, id, id))imp)(self, @selector(newLibraryWithDescriptor:completionHandler:), descriptor, completionHandler);
        return;
    }
    NSError *err = nil;
    id lib = [self newLibraryWithDescriptor:descriptor error:&err];
    if (completionHandler)
        completionHandler(lib, err);
    KVM_RELEASE(lib);
}

- (id)newLibraryWithStitchedDescriptor:(id)descriptor error:(NSError **)error
{
    IMP imp = KvmBaseDeviceIMP(@selector(newLibraryWithStitchedDescriptor:error:));
    if (imp)
        return ((id (*)(id, SEL, id, NSError **))imp)(self, @selector(newLibraryWithStitchedDescriptor:error:), descriptor, error);
    return nil;
}

- (id)newLibraryWithStitchedDescriptorSPI:(id)descriptor error:(NSError **)error
{
    IMP imp = KvmBaseDeviceIMP(@selector(newLibraryWithStitchedDescriptorSPI:error:));
    if (imp)
        return ((id (*)(id, SEL, id, NSError **))imp)(self, @selector(newLibraryWithStitchedDescriptorSPI:error:), descriptor, error);
    return [self newLibraryWithStitchedDescriptor:descriptor error:error];
}

- (void)newLibraryWithStitchedDescriptor:(id)descriptor completionHandler:(void (^)(id, NSError *))completionHandler
{
    IMP imp = KvmBaseDeviceIMP(@selector(newLibraryWithStitchedDescriptor:completionHandler:));
    if (imp) {
        ((void (*)(id, SEL, id, id))imp)(self, @selector(newLibraryWithStitchedDescriptor:completionHandler:), descriptor, completionHandler);
        return;
    }
    NSError *err = nil;
    id lib = [self newLibraryWithStitchedDescriptor:descriptor error:&err];
    if (completionHandler)
        completionHandler(lib, err);
    KVM_RELEASE(lib);
}

- (id)newLibraryWithCIFilters:(id)filters imageFilterFunctionInfo:(const void *)info error:(NSError **)error
{
    IMP imp = KvmBaseDeviceIMP(@selector(newLibraryWithCIFilters:imageFilterFunctionInfo:error:));
    if (imp)
        return ((id (*)(id, SEL, id, const void *, NSError **))imp)(
            self, @selector(newLibraryWithCIFilters:imageFilterFunctionInfo:error:), filters, info, error);
    return nil;
}

- (id)newLibraryWithImageFilterFunctionsSPI:(id)filters imageFilterFunctionInfo:(const void *)info error:(NSError **)error
{
    IMP imp = KvmBaseDeviceIMP(@selector(newLibraryWithImageFilterFunctionsSPI:imageFilterFunctionInfo:error:));
    if (imp)
        return ((id (*)(id, SEL, id, const void *, NSError **))imp)(
            self, @selector(newLibraryWithImageFilterFunctionsSPI:imageFilterFunctionInfo:error:), filters, info, error);
    return nil;
}

- (uint64_t)kidoMaterializeFunctionHandle:(id)fn error:(NSError **)err
{
    return [self kidoMaterializeFunctionHandle:fn
                                  expectedType:KVM_FN_TYPE_KERNEL
                               linkedFunctions:nil
                                         error:err];
}

- (uint64_t)kidoMaterializeFunctionHandle:(id)fn expectedType:(uint32_t)expectedType error:(NSError **)err
{
    return [self kidoMaterializeFunctionHandle:fn
                                  expectedType:expectedType
                               linkedFunctions:nil
                                         error:err];
}

- (uint64_t)kidoMaterializeFunctionHandle:(id)fn
                             expectedType:(uint32_t)expectedType
                          linkedFunctions:(id)linkedFunctions
                                    error:(NSError **)err
{
    if (!fn) {
        if (err) *err = [self kidoErrorWithCode:1 message:"nil MTLFunction"];
        return 0;
    }

    NSString *nm = [fn respondsToSelector:@selector(name)] ? [fn name] : nil;
    const char *fnName = nm ? [nm UTF8String] : NULL;
    if (!fnName || fnName[0] == '\0') {
        if (err) *err = [self kidoErrorWithCode:1 message:"MTLFunction has empty name"];
        return 0;
    }

    NSData *bc = [fn respondsToSelector:@selector(bitcodeData)] ? [fn bitcodeData] : nil;
    const uint8_t *bcBytes = bc ? (const uint8_t *)[bc bytes] : NULL;
    size_t bcLen = bc ? (size_t)[bc length] : 0u;
    if (!bcBytes || bcLen == 0u || bcLen > KMTL_MAX_IN_PAYLOAD) {
        if (err) *err = [self kidoErrorWithCode:2 message:"MTLFunction has no AIR bitcodeData"];
        return 0;
    }

    NSUInteger fnType = KvmGetUInt(fn, @selector(functionType), expectedType);
    if (fnType == 0u)
        fnType = expectedType;

    KidoVirtioMTLAIRFuncBlob blobs[64];
    size_t blobCount = 1u;
    blobs[0].bitcode = bcBytes;
    blobs[0].bitcodeLen = bcLen;
    blobs[0].fnName = fnName;
    blobs[0].mtlFnType = (uint32_t)fnType;
    if (linkedFunctions && !KvmIsMTLBOrFatContainer(bcBytes, bcLen)) {
        KvmCollectLinkedFunctions(linkedFunctions, blobs, &blobCount, 64u);
    }

    uint64_t keyHash = KvmFNV1a64(bcBytes, bcLen, fnName);
    size_t totalKeyLen = bcLen;
    for (size_t i = 1u; i < blobCount; i++) {
        keyHash ^= 0xFEu;
        keyHash *= 1099511628211ULL;
        keyHash = KvmFNV1a64Update(keyHash, blobs[i].fnName, strlen(blobs[i].fnName));
        keyHash ^= 0xFDu;
        keyHash *= 1099511628211ULL;
        keyHash = KvmFNV1a64Update(keyHash, blobs[i].bitcode, blobs[i].bitcodeLen);
        totalKeyLen += blobs[i].bitcodeLen;
    }

    pthread_mutex_lock(&_lock);
    for (size_t i = 0; i < _funcCacheCount; i++) {
        if (_funcCache[i].keyHash == keyHash &&
            _funcCache[i].bitcodeLen == totalKeyLen &&
            strcmp(_funcCache[i].fnName, fnName) == 0) {
            uint64_t cached = _funcCache[i].fnHandle;
            pthread_mutex_unlock(&_lock);
            return cached;
        }
    }
    pthread_mutex_unlock(&_lock);

    /*
     * Stock macOS MTLFunction -bitcodeData returns raw LLVM AIR bitcode ('BC\xC0\xDE' or
     * 0x0B17C0DE wrapper), whereas kido-vk-worker KMTL_OP_CREATE_LIBRARY_DATA expects an
     * Apple MTLB metallib container. Package the entry function plus any linked visible
     * functions into a single MTLB container so air2 resolves *.MTL_VISIBLE_FN_REF directly.
     */
    const uint8_t *uploadBytes = bcBytes;
    size_t uploadLen = bcLen;
    uint8_t *wrappedMTLB = NULL;
    if (!KvmIsMTLBOrFatContainer(bcBytes, bcLen)) {
        wrappedMTLB = KidoVirtioMTLWrapAIRFunctionsToMTLB(blobs, blobCount, &uploadLen);
        if (!wrappedMTLB || uploadLen == 0u) {
            if (err) *err = [self kidoErrorWithCode:2 message:"failed wrapping raw AIR bitcode into MTLB"];
            return 0;
        }
        uploadBytes = wrappedMTLB;
    }

    char errOut[KVM_ERR_BUF_CAP];
    memset(errOut, 0, sizeof(errOut));

    struct kmtl_req_hdr libReq;
    struct kmtl_resp_hdr libResp;
    memset(&libReq, 0, sizeof(libReq));
    memset(&libResp, 0, sizeof(libResp));
    libReq.opcode = KMTL_OP_CREATE_LIBRARY_DATA;

    kern_return_t kr = [self kidoRPC:&libReq
                               inBuf:uploadBytes
                               inLen:(uint32_t)uploadLen
                                resp:&libResp
                              outBuf:errOut
                              outCap:(uint32_t)(sizeof(errOut) - 1u)];
    free(wrappedMTLB);
    if (kr != KERN_SUCCESS || libResp.status != KMTL_OK || libResp.handle == 0) {
        if (err) {
            errOut[sizeof(errOut) - 1u] = '\0';
            *err = [self kidoErrorWithCode:2 message:(errOut[0] ? errOut : "CREATE_LIBRARY_DATA failed")];
        }
        return 0;
    }

    uint64_t libHandle = libResp.handle;
    size_t nameLen = strlen(fnName);
    size_t fnPayloadLen = sizeof(struct kmtl_function_req) + KvmAlign8(nameLen);
    uint8_t *fnPayload = (uint8_t *)calloc(1u, fnPayloadLen);
    if (!fnPayload) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_LIBRARY;
        dreq.handle = libHandle;
        [self kidoRPC:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
        if (err) *err = [self kidoErrorWithCode:3 message:"out of memory"];
        return 0;
    }

    struct kmtl_function_req freqHdr;
    memset(&freqHdr, 0, sizeof(freqHdr));
    freqHdr.name_len = (uint32_t)nameLen;
    freqHdr.num_constants = 0u;
    memcpy(fnPayload, &freqHdr, sizeof(freqHdr));
    memcpy(fnPayload + sizeof(freqHdr), fnName, nameLen);

    memset(errOut, 0, sizeof(errOut));
    struct kmtl_req_hdr fnReq;
    struct kmtl_resp_hdr fnResp;
    memset(&fnReq, 0, sizeof(fnReq));
    memset(&fnResp, 0, sizeof(fnResp));
    fnReq.opcode = KMTL_OP_CREATE_FUNCTION;
    fnReq.handle = libHandle;

    kr = [self kidoRPC:&fnReq
                 inBuf:fnPayload
                 inLen:(uint32_t)fnPayloadLen
                  resp:&fnResp
                outBuf:errOut
                outCap:(uint32_t)(sizeof(errOut) - 1u)];
    free(fnPayload);

    if (kr != KERN_SUCCESS || fnResp.status != KMTL_OK || fnResp.handle == 0) {
        struct kmtl_req_hdr dreq;
        struct kmtl_resp_hdr dresp;
        memset(&dreq, 0, sizeof(dreq));
        memset(&dresp, 0, sizeof(dresp));
        dreq.opcode = KMTL_OP_DESTROY_LIBRARY;
        dreq.handle = libHandle;
        [self kidoRPC:&dreq inBuf:NULL inLen:0 resp:&dresp outBuf:NULL outCap:0];
        if (err) {
            errOut[sizeof(errOut) - 1u] = '\0';
            *err = [self kidoErrorWithCode:2 message:(errOut[0] ? errOut : "CREATE_FUNCTION failed")];
        }
        return 0;
    }

    uint64_t fnHandle = fnResp.handle;

    pthread_mutex_lock(&_lock);
    if (_funcCacheCount == _funcCacheCap) {
        size_t newCap = _funcCacheCap ? (_funcCacheCap * 2u) : 16u;
        KidoVirtioMTLFuncCacheEntry *grown =
            (KidoVirtioMTLFuncCacheEntry *)realloc(_funcCache, newCap * sizeof(*grown));
        if (grown) {
            _funcCache = grown;
            _funcCacheCap = newCap;
        }
    }
    if (_funcCacheCount < _funcCacheCap) {
        char *dupName = strdup(fnName);
        if (dupName) {
            _funcCache[_funcCacheCount].keyHash = keyHash;
            _funcCache[_funcCacheCount].bitcodeLen = totalKeyLen;
            _funcCache[_funcCacheCount].fnName = dupName;
            _funcCache[_funcCacheCount].libHandle = libHandle;
            _funcCache[_funcCacheCount].fnHandle = fnHandle;
            _funcCacheCount++;
        }
    }
    pthread_mutex_unlock(&_lock);

    return fnHandle;
}

- (void)kidoDestroyFunctionCache
{
    pthread_mutex_lock(&_lock);
    for (size_t i = 0; i < _funcCacheCount; i++) {
        if (_funcCache[i].fnHandle != 0) {
            struct kmtl_req_hdr req;
            struct kmtl_resp_hdr resp;
            memset(&req, 0, sizeof(req));
            memset(&resp, 0, sizeof(resp));
            req.opcode = KMTL_OP_DESTROY_FUNCTION;
            req.handle = _funcCache[i].fnHandle;
            [self kidoRPC:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        }
        if (_funcCache[i].libHandle != 0) {
            struct kmtl_req_hdr req;
            struct kmtl_resp_hdr resp;
            memset(&req, 0, sizeof(req));
            memset(&resp, 0, sizeof(resp));
            req.opcode = KMTL_OP_DESTROY_LIBRARY;
            req.handle = _funcCache[i].libHandle;
            [self kidoRPC:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        }
        free(_funcCache[i].fnName);
    }
    free(_funcCache);
    _funcCache = NULL;
    _funcCacheCount = 0;
    _funcCacheCap = 0;
    pthread_mutex_unlock(&_lock);
}

@end
