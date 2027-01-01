/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMTLResources.h"
#import "KidoVirtioMTLDevice.h"
#import "KidoVirtioMTLTexture.h"
#import "KidoVirtioMTLTransport.h"
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

@interface NSObject (KidoVirtioMTLResourceSPI)
- (id)dispatchQueue;
- (id)initWithSharedEvent:(id)ev;
@end

/* --- KidoVirtioMTLBuffer --- */

BOOL
KvmMemoryRangeIsWritable(const void *ptr, size_t length)
{
    if (!ptr || length == 0u)
        return NO;
    mach_vm_address_t cur = (mach_vm_address_t)(uintptr_t)ptr;
    mach_vm_address_t end = cur + (mach_vm_address_t)length;
    if (end < cur)
        return NO;
    while (cur < end) {
        mach_vm_address_t regionAddr = cur;
        mach_vm_size_t regionSize = 0;
        vm_region_basic_info_data_64_t info;
        mach_msg_type_number_t infoCount = VM_REGION_BASIC_INFO_COUNT_64;
        mach_port_t objName = MACH_PORT_NULL;
        kern_return_t kr = mach_vm_region(mach_task_self(),
                                          &regionAddr,
                                          &regionSize,
                                          VM_REGION_BASIC_INFO_64,
                                          (vm_region_info_t)&info,
                                          &infoCount,
                                          &objName);
        if (objName != MACH_PORT_NULL)
            mach_port_deallocate(mach_task_self(), objName);
        if (kr != KERN_SUCCESS || regionSize == 0 || regionAddr > cur)
            return NO;
        if ((info.protection & VM_PROT_WRITE) == 0)
            return NO;
        if (regionAddr > UINT64_MAX - regionSize)
            break;
        cur = regionAddr + regionSize;
    }
    return YES;
}

static uint64_t sNextAllocationID = 1ULL;

uint64_t
KvmNextAllocationID(void)
{
    return __atomic_fetch_add(&sNextAllocationID, 1ULL, __ATOMIC_RELAXED);
}

typedef struct KvmBackingExtent {
    uint32_t kind;   /* 1 = buffer handle, 2 = standalone texture handle */
    uint64_t handle;
    uint64_t start;
    uint64_t length;
} KvmBackingExtent;

static BOOL
KvmGetResourceBackingExtent(id obj, KvmBackingExtent *out)
{
    if (!obj || !out)
        return NO;

    if ([obj isKindOfClass:[KidoVirtioMTLBuffer class]]) {
        KidoVirtioMTLBuffer *buf = (KidoVirtioMTLBuffer *)obj;
        uint64_t h = [buf kidoHandle];
        if (h == 0ULL)
            return NO;
        out->kind = 1u;
        out->handle = h;
        out->start = [buf kidoBaseOffset];
        out->length = (uint64_t)buf->_length;
        return YES;
    }

    if ([obj isKindOfClass:[KidoVirtioMTLTexture class]]) {
        KidoVirtioMTLTexture *tex = (KidoVirtioMTLTexture *)obj;
        KidoVirtioMTLTexture *root = tex->_parent ? (KidoVirtioMTLTexture *)[tex->_parent rootResource] : tex;
        if (!root)
            return NO;
        if (root->_aliasBuf) {
            uint64_t h = [root->_aliasBuf kidoHandle];
            if (h == 0ULL)
                return NO;
            out->kind = 1u;
            out->handle = h;
            out->start = [root->_aliasBuf kidoBaseOffset] + (uint64_t)root->_aliasBufOffset;
            out->length = root->_aliasBufSpan > 0u ? (uint64_t)root->_aliasBufSpan : (uint64_t)root->_allocatedSize;
            return YES;
        }
        if (root->_heap && root->_heap->_backingBuffer) {
            uint64_t h = [root->_heap->_backingBuffer kidoHandle];
            if (h == 0ULL)
                return NO;
            out->kind = 1u;
            out->handle = h;
            out->start = (uint64_t)root->_heapOffset;
            out->length = root->_heapAllocSize > 0u ? (uint64_t)root->_heapAllocSize : (uint64_t)root->_allocatedSize;
            return YES;
        }
        if (root->_handle == 0ULL)
            return NO;
        out->kind = 2u;
        out->handle = root->_handle;
        out->start = 0ULL;
        out->length = root->_allocatedSize > 0ULL ? root->_allocatedSize : 1ULL;
        return YES;
    }

    return NO;
}

BOOL
KvmResourcesAlias(id a, id b)
{
    if (!a || !b)
        return NO;
    if (a == b)
        return YES;

    KvmBackingExtent ea, eb;
    if (!KvmGetResourceBackingExtent(a, &ea) || !KvmGetResourceBackingExtent(b, &eb))
        return NO;
    if (ea.kind != eb.kind || ea.handle == 0ULL || ea.handle != eb.handle)
        return NO;
    if (ea.length == 0ULL || eb.length == 0ULL)
        return NO;

    uint64_t eaEnd = (ea.start <= UINT64_MAX - ea.length) ? (ea.start + ea.length) : UINT64_MAX;
    uint64_t ebEnd = (eb.start <= UINT64_MAX - eb.length) ? (eb.start + eb.length) : UINT64_MAX;
    return ea.start < ebEnd && eb.start < eaEnd;
}

BOOL
KvmResourceAliasesAll(id selfObj, const id *resources, NSUInteger count)
{
    if (!selfObj || !resources || count == 0u)
        return NO;
    for (NSUInteger i = 0u; i < count; i++) {
        if (!KvmResourcesAlias(selfObj, resources[i]))
            return NO;
    }
    return YES;
}

BOOL
KvmResourceAliasesAny(id selfObj, const id *resources, NSUInteger count)
{
    if (!selfObj || !resources || count == 0u)
        return NO;
    for (NSUInteger i = 0u; i < count; i++) {
        if (KvmResourcesAlias(selfObj, resources[i]))
            return YES;
    }
    return NO;
}

BOOL
KvmComputeLinearTextureLayout(id descriptor,
                              NSUInteger bytesPerRow,
                              NSUInteger bytesPerImage,
                              NSUInteger *outEffBpr,
                              NSUInteger *outEffBpi,
                              NSUInteger *outSpan,
                              NSUInteger *outOffAlign)
{
    if (!descriptor)
        return NO;

    NSUInteger pf = KvmGetUInt(descriptor, @selector(pixelFormat), 0u);
    const KidoVirtioMTLPixelFormatInfo *fi = KidoVirtioMTLGetPixelFormatInfo(pf);
    if (!fi || fi->isCompressed || (fi->isDepth && fi->isStencil))
        return NO;

    NSUInteger sampleCount = KvmGetUInt(descriptor, @selector(sampleCount), 1u);
    if (sampleCount == 0u)
        sampleCount = 1u;
    if (sampleCount > 1u)
        return NO;

    NSUInteger mips = KvmGetUInt(descriptor, @selector(mipmapLevelCount), 1u);
    if (mips > 1u)
        return NO;

    NSUInteger w = KvmGetUInt(descriptor, @selector(width), 0u);
    NSUInteger h = KvmGetUInt(descriptor, @selector(height), 1u);
    NSUInteger d = KvmGetUInt(descriptor, @selector(depth), 1u);
    NSUInteger arr = KvmGetUInt(descriptor, @selector(arrayLength), 1u);
    NSUInteger tt = KvmGetUInt(descriptor, @selector(textureType), MTLTextureType2D);
    if (tt == MTLTextureType2DMultisample || tt == MTLTextureType2DMultisampleArray)
        return NO;
    if (w == 0u || h == 0u || d == 0u)
        return NO;
    if (arr == 0u)
        arr = 1u;
    if (tt == MTLTextureTypeCube || tt == MTLTextureTypeCubeArray) {
        if (arr > (NSUInteger)SIZE_MAX / 6u)
            return NO;
        arr *= 6u;
    }

    uint64_t bw = fi->blockWidth;
    uint64_t bh = fi->blockHeight;
    uint64_t bpb = fi->bytesPerBlock;
    if (bw == 0ULL || bh == 0ULL || bpb == 0ULL)
        return NO;
    uint64_t offAlign = (fi->isDepth || fi->isStencil) ? 4ULL : bpb;

    uint64_t wBlocks = ((uint64_t)w + bw - 1ULL) / bw;
    uint64_t hBlocks = ((uint64_t)h + bh - 1ULL) / bh;
    if (wBlocks == 0ULL || hBlocks == 0ULL || wBlocks > UINT64_MAX / bpb)
        return NO;

    uint64_t minRow = wBlocks * bpb;
    uint64_t effBpr = bytesPerRow > 0u ? (uint64_t)bytesPerRow : minRow;
    if (effBpr < minRow || (effBpr % bpb) != 0ULL)
        return NO;
    if (hBlocks > 1ULL && effBpr > UINT64_MAX / hBlocks)
        return NO;

    uint64_t minImg = effBpr * hBlocks;
    uint64_t effBpi = bytesPerImage > 0u ? (uint64_t)bytesPerImage : minImg;
    if ((d > 1u || arr > 1u) && (effBpi < minImg || (effBpi % bpb) != 0ULL || (effBpi % offAlign) != 0ULL))
        return NO;

    uint64_t imgTight = ((hBlocks > 1ULL) ? ((hBlocks - 1ULL) * effBpr) : 0ULL) + minRow;
    uint64_t totalImages = (uint64_t)d * (uint64_t)arr;
    if (d > 0u && totalImages / (uint64_t)d != (uint64_t)arr)
        return NO;

    uint64_t span = imgTight;
    if (totalImages > 1ULL) {
        if (totalImages - 1ULL > UINT64_MAX / effBpi)
            return NO;
        uint64_t prior = (totalImages - 1ULL) * effBpi;
        if (prior > UINT64_MAX - imgTight)
            return NO;
        span = prior + imgTight;
    }
    if (span == 0ULL || span > (uint64_t)NSUIntegerMax ||
        effBpr > (uint64_t)NSUIntegerMax || effBpi > (uint64_t)NSUIntegerMax)
        return NO;

    if (outEffBpr) *outEffBpr = (NSUInteger)effBpr;
    if (outEffBpi) *outEffBpi = (NSUInteger)effBpi;
    if (outSpan) *outSpan = (NSUInteger)span;
    if (outOffAlign) *outOffAlign = (NSUInteger)offAlign;
    return YES;
}

@implementation KidoVirtioMTLBuffer

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
                        handle:(uint64_t)handle
                     shmOffset:(uint64_t)shmOffset
                        length:(NSUInteger)length
                       options:(NSUInteger)options
                      contents:(void *)contents
                    mappedSize:(size_t)mappedSize
{
    self = [super init];
    if (!self)
        return nil;

    _device = KVM_RETAIN(device);
    _backingBuffer = nil;
    _handle = handle;
    _allocationID = KvmNextAllocationID();
    _shmOffset = shmOffset;
    _gpuAddress = (shmOffset == KMTL_SHM_OFFSET_NONE)
        ? (0x800000000000ULL + ((handle & 0x7FFFFFFFULL) << 32))
        : (0x100000000ULL + shmOffset);
    _parentGPUAddress = 0ULL;
    _parentGPUSize = 0ULL;
    _contents = contents;
    _mappedSize = mappedSize;
    _length = length;
    _resourceOptions = options;
    _purgeableState = 2u; /* MTLPurgeableStateNonVolatile */
    _label = nil;
    _isNoCopy = NO;
    _noCopyReadOnly = NO;
    _noCopyPtr = NULL;
    _deallocator = nil;
    _isGuestDmabuf = NO;
    _guestDmabufAllocSize = 0u;
    [self kidoInitOverflowState];
    pthread_mutex_init(&_overflowLock, NULL);
    _iosurface = NULL;
    _iosurfaceRetained = NO;
    _iosurfaceReadOnly = NO;
    _heap = nil;
    _heapOffset = 0u;
    _heapAllocSize = 0u;
    _heapRangeActive = NO;
    _aliasable = NO;
    return self;
}

- (instancetype)initWithHeap:(KidoVirtioMTLHeap *)heap
               backingBuffer:(KidoVirtioMTLBuffer *)backingBuffer
                      offset:(NSUInteger)offset
                      length:(NSUInteger)length
                   allocSize:(NSUInteger)allocSize
                     options:(NSUInteger)options
{
    self = [super init];
    if (!self)
        return nil;
    if (!heap || !backingBuffer || length == 0u ||
        offset > backingBuffer->_length || length > backingBuffer->_length - offset) {
        KVM_RELEASE(self);
        return nil;
    }

    _device = KVM_RETAIN(heap->_device);
    _backingBuffer = KVM_RETAIN(backingBuffer);
    _handle = backingBuffer->_handle;
    _allocationID = KvmNextAllocationID();
    _shmOffset = (backingBuffer->_shmOffset == KMTL_SHM_OFFSET_NONE)
        ? KMTL_SHM_OFFSET_NONE
        : (backingBuffer->_shmOffset + (uint64_t)offset);
    _gpuAddress = backingBuffer->_gpuAddress + (uint64_t)offset;
    _parentGPUAddress = backingBuffer->_gpuAddress;
    _parentGPUSize = (uint64_t)backingBuffer->_length;
    _contents = backingBuffer->_contents
        ? ((uint8_t *)backingBuffer->_contents + offset)
        : NULL;
    _mappedSize = 0u;
    _length = length;
    _resourceOptions = options;
    _purgeableState = 2u; /* MTLPurgeableStateNonVolatile */
    _label = nil;
    _isNoCopy = NO;
    _noCopyReadOnly = NO;
    _noCopyPtr = NULL;
    _deallocator = nil;
    [self kidoInitOverflowState];
    _isOverflowShared = backingBuffer->_isOverflowShared;
    _isGuestDmabuf = backingBuffer->_isGuestDmabuf;
    _guestDmabufAllocSize = 0u;
    pthread_mutex_init(&_overflowLock, NULL);
    _iosurface = NULL;
    _iosurfaceRetained = NO;
    _iosurfaceReadOnly = NO;
    _heap = KVM_RETAIN(heap);
    _heapOffset = offset;
    _heapAllocSize = allocSize;
    _heapRangeActive = YES;
    _aliasable = NO;
    return self;
}

- (void)dealloc
{
    if (_heap && _heapRangeActive) {
        _heapRangeActive = NO;
        [_heap kidoReleaseRangeOffset:_heapOffset size:_heapAllocSize];
    }

    /* Destroy the host buffer handle before releasing or unmapping any guest backing memory. */
    if (!_backingBuffer && _device && _handle != 0) {
        if (!_isOverflowShared && !_isGuestDmabuf && _guestDmabufAllocSize == 0u &&
            _contents != NULL && _shmOffset != KMTL_SHM_OFFSET_NONE) {
            [_device kidoUnmapBuffer:_handle];
        }
        struct kmtl_req_hdr req;
        struct kmtl_resp_hdr resp;
        memset(&req, 0, sizeof(req));
        memset(&resp, 0, sizeof(resp));
        req.opcode = KMTL_OP_DESTROY_BUFFER;
        req.handle = _handle;
        [_device kidoRPC:&req inBuf:NULL inLen:0 resp:&resp outBuf:NULL outCap:0];
        if (_device->_allocatedBytes >= _length)
            __atomic_sub_fetch(&_device->_allocatedBytes, (uint64_t)_length, __ATOMIC_RELAXED);
        _handle = 0;
        if (_contents != NULL && _guestDmabufAllocSize > 0u) {
            KvmFreeOverflowBacking(_contents, _guestDmabufAllocSize);
            _contents = NULL;
            _guestDmabufAllocSize = 0u;
        } else if (_isOverflowShared && _contents != NULL && _overflowAllocSize > 0u) {
            KvmFreeOverflowBacking(_contents, _overflowAllocSize);
            _contents = NULL;
            _overflowAllocSize = 0u;
        }
    }

    if (_isNoCopy && _deallocator) {
        _deallocator(_noCopyPtr, _length);
    }
    KVM_RELEASE(_deallocator);
    _deallocator = nil;

    if (_iosurface) {
        KvmIOSurfaceUnlock(_iosurface, _iosurfaceReadOnly);
        if (_iosurfaceRetained && !KvmIOSurfaceIsKidoABI(_iosurface) && !KidoVirtioMTLGetTransportOps()) {
            CFRelease((CFTypeRef)_iosurface);
        }
        _iosurface = NULL;
        _iosurfaceRetained = NO;
    }

    [self kidoDestroyOverflowState];
    pthread_mutex_destroy(&_overflowLock);
    KVM_RELEASE(_backingBuffer);
    _backingBuffer = nil;
    KVM_RELEASE(_heap);
    _heap = nil;
    KVM_RELEASE(_label);
    _label = nil;
    KVM_RELEASE(_device);
    _device = nil;
    KVM_SUPER_DEALLOC();
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLBuffer") == 0 ||
               strcmp(pn, "MTLBufferSPI") == 0 ||
               strcmp(pn, "MTLResource") == 0 ||
               strcmp(pn, "MTLResourceSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (void *)kidoRawCPUContents
{
    if (_isNoCopy && _noCopyPtr)
        return _noCopyPtr;
    return _contents;
}

- (void *)contents
{
    void *ptr = [self kidoRawCPUContents];
    if (_isOverflowShared && ptr && _length > 0u)
        (void)[self kidoOverflowPrepareContentsAccessAtOffset:0ULL length:(size_t)_length];
    if (ptr && !_noCopyReadOnly && !_iosurfaceReadOnly && _heap && _length > 0u) {
        uint64_t start = (uint64_t)_heapOffset;
        uint64_t end = ((uint64_t)_length > UINT64_MAX - start)
            ? UINT64_MAX
            : (start + (uint64_t)_length);
        [_heap kidoMarkLinearTexturesDirtyInRangeStart:start
                                                   end:end
                                              skipSlab:NULL
                                              skipSlot:0u];
    }
    return ptr;
}

- (NSUInteger)length { return _length; }
- (NSUInteger)allocatedSize { return _heapAllocSize > 0u ? _heapAllocSize : _length; }
- (uint64_t)gpuAddress { return _gpuAddress; }
- (uint64_t)kidoHandle { return _backingBuffer ? _backingBuffer->_handle : _handle; }
- (uint64_t)kidoBaseOffset { return _backingBuffer ? (uint64_t)_heapOffset : 0ULL; }

/* MTLBufferSPI */
- (void *)iosurface { return _iosurface; }
- (void *)_aneIOSurface { return NULL; }
- (NSUInteger)resourceIndex { return (NSUInteger)[self kidoHandle]; }
- (uint64_t)parentGPUAddress { return _parentGPUAddress; }
- (void)setParentGPUAddress:(uint64_t)addr { _parentGPUAddress = addr; }
- (uint64_t)parentGPUSize { return _parentGPUSize; }
- (void)setParentGPUSize:(uint64_t)size { _parentGPUSize = size; }

/* MTLResourceSPI */
- (uint64_t)allocationID { return _allocationID; }
- (BOOL)isComplete { return YES; }
- (BOOL)isWriteComplete { return YES; }
- (BOOL)isPurgeable { return _purgeableState == 3u || _purgeableState == 4u; }
- (void)waitUntilComplete {}
- (BOOL)doesAliasResource:(id)resource { return KvmResourcesAlias(self, resource); }
- (BOOL)doesAliasAllResources:(const id *)resources count:(NSUInteger)count
{
    return KvmResourceAliasesAll(self, resources, count);
}
- (BOOL)doesAliasAnyResources:(const id *)resources count:(NSUInteger)count
{
    return KvmResourceAliasesAny(self, resources, count);
}

- (void)didModifyRange:(NSRange)range
{
    if (range.location >= _length || range.length == 0)
        return;
    size_t avail = _length - range.location;
    size_t len = (range.length < avail) ? range.length : avail;
    if (_heap && len > 0u) {
        uint64_t start = (uint64_t)_heapOffset + (uint64_t)range.location;
        uint64_t end = ((uint64_t)len > UINT64_MAX - start)
            ? UINT64_MAX
            : (start + (uint64_t)len);
        [_heap kidoMarkLinearTexturesDirtyInRangeStart:start
                                                   end:end
                                              skipSlab:NULL
                                              skipSlot:0u];
    }
    if (_isGuestDmabuf)
        return;
    if (_isOverflowShared) {
        [self kidoOverflowDidModifyLocation:range.location length:len];
        return;
    }
    if (!_isNoCopy || !_noCopyPtr || !_contents)
        return;
    memcpy((uint8_t *)_contents + range.location, (const uint8_t *)_noCopyPtr + range.location, len);
}

- (NSUInteger)storageMode { return (_resourceOptions & 0xF0u) >> 4; }
- (NSUInteger)cpuCacheMode { return _resourceOptions & 0x0Fu; }
- (NSUInteger)hazardTrackingMode { return (_resourceOptions & 0x300u) >> 8; }
- (NSUInteger)resourceOptions { return _resourceOptions; }
- (NSUInteger)unfilteredResourceOptions { return _resourceOptions; }
- (NSUInteger)protectionOptions { return 0u; }
- (id)heap { return _heap; }
- (NSUInteger)heapOffset
{
    return (_heap && _heap->_type == 1u) ? _heapOffset : 0u;
}
- (BOOL)isAliasable
{
    if (_heap)
        return [_heap kidoIsResourceAliasableFlag:&_aliasable];
    return _aliasable;
}

- (void)makeAliasable
{
    if (_heap) {
        [_heap kidoMakeResourceAliasableActiveFlag:&_heapRangeActive
                                     aliasableFlag:&_aliasable
                                            offset:_heapOffset
                                              size:_heapAllocSize];
    }
}

- (NSUInteger)setPurgeableState:(NSUInteger)state
{
    NSUInteger prev = _purgeableState;
    if (state >= 2u && state <= 4u)
        _purgeableState = state;
    return prev;
}

- (int)responsibleProcess { return 0; }
- (void)setResponsibleProcess:(int)pid { (void)pid; }
- (int)setOwnerWithIdentity:(unsigned int)task_id_token { (void)task_id_token; return KERN_SUCCESS; }
- (id)device { return _device; }
- (NSString *)label { return _label; }

- (void)setLabel:(NSString *)label
{
    NSString *copy = [label copy];
    KVM_RELEASE(_label);
    _label = copy;
}

- (id)newTextureWithDescriptor:(id)descriptor offset:(NSUInteger)offset bytesPerRow:(NSUInteger)bytesPerRow
{
    return [self newLinearTextureWithDescriptor:descriptor offset:offset bytesPerRow:bytesPerRow bytesPerImage:0];
}

- (id)newLinearTextureWithDescriptor:(id)descriptor
                              offset:(NSUInteger)offset
                         bytesPerRow:(NSUInteger)bytesPerRow
                       bytesPerImage:(NSUInteger)bytesPerImage
{
    if (!_device || !descriptor || offset >= _length)
        return nil;

    NSUInteger effBpr = 0u;
    NSUInteger effBpi = 0u;
    NSUInteger span = 0u;
    NSUInteger offAlign = 1u;
    if (!KvmComputeLinearTextureLayout(descriptor, bytesPerRow, bytesPerImage,
                                       &effBpr, &effBpi, &span, &offAlign)) {
        return nil;
    }

    uint64_t absOff = [self kidoBaseOffset] + (uint64_t)offset;
    if (span > _length - offset)
        return nil;
    if (offAlign > 1u && (absOff % (uint64_t)offAlign) != 0ULL)
        return nil;

    KidoVirtioMTLTexture *tex = [_device newTextureWithDescriptor:descriptor];
    if (!tex)
        return nil;

    tex->_parentBuffer = KVM_RETAIN(self);
    tex->_parentBufferOffset = offset;
    tex->_parentBufferBytesPerRow = effBpr;
    tex->_parentBufferBytesPerImage = effBpi;
    tex->_aliasBuf = KVM_RETAIN(self);
    tex->_aliasBufOffset = offset;
    tex->_aliasBufBytesPerRow = effBpr;
    tex->_aliasBufBytesPerImage = effBpi;
    tex->_aliasBufSpan = span;
    tex->_linearAliasLocalDirtyGen = 1ULL;
    tex->_linearAliasSyncedGen = 0ULL;

    if (_heap) {
        tex->_heap = KVM_RETAIN(_heap);
        tex->_heapOffset = _heapOffset + offset;
        tex->_heapAllocSize = span;
        tex->_heapRangeActive = NO; /* Parent buffer owns the heap interval. */
    }
    return tex;
}

@end

/* --- KidoVirtioMTLSamplerState --- */

@implementation KidoVirtioMTLSamplerState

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
        req.opcode = KMTL_OP_DESTROY_SAMPLER;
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
    if (pn && (strcmp(pn, "MTLSamplerState") == 0 || strcmp(pn, "MTLSamplerStateSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (uint64_t)kidoHandle { return _handle; }
- (MTLResourceID)gpuResourceID { MTLResourceID rid = { _handle }; return rid; }
- (id)device { return _device; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }

@end

/* --- KidoVirtioMTLDepthStencilState --- */

@implementation KidoVirtioMTLDepthStencilState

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
        req.opcode = KMTL_OP_DESTROY_DEPTH_STENCIL;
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
    if (pn && (strcmp(pn, "MTLDepthStencilState") == 0 || strcmp(pn, "MTLDepthStencilStateSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (uint64_t)kidoHandle { return _handle; }
- (id)device { return _device; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }
- (BOOL)readsDepth { return _readsDepth; }
- (BOOL)writesDepth { return _writesDepth; }
- (BOOL)readsStencil { return _readsStencil; }
- (BOOL)writesStencil { return _writesStencil; }

@end

/* --- KidoVirtioMTLFence --- */

@implementation KidoVirtioMTLFence

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
{
    self = [super init];
    if (!self)
        return nil;
    _device = KVM_RETAIN(device);
    return self;
}

- (void)dealloc
{
    KVM_RELEASE(_label);
    KVM_RELEASE(_device);
    KVM_SUPER_DEALLOC();
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLFence") == 0 || strcmp(pn, "MTLFenceSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (id)device { return _device; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }

@end

/* --- KidoVirtioMTLEvent (MTLEvent / MTLSharedEvent / cross-process Mach page) --- */

enum {
    KVM_EVENT_PAGE_BYTES = 16384u,
};

static uint64_t sEventTraceCounter = 1ULL;

@implementation KidoVirtioMTLEvent

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
{
    self = [super init];
    if (!self)
        return nil;
    _device = KVM_RETAIN(device);
    _localValue = 0;
    _sharedValuePtr = NULL;
    _sharedPage = NULL;
    _memEntryPort = MACH_PORT_NULL;
    _isShared = NO;
    _traceID = __atomic_add_fetch(&sEventTraceCounter, 1ULL, __ATOMIC_RELAXED);
    pthread_mutex_init(&_lock, NULL);
    pthread_cond_init(&_cond, NULL);
    return self;
}

- (void)dealloc
{
    if (_sharedPage) {
        mach_vm_deallocate(mach_task_self(), (mach_vm_address_t)(uintptr_t)_sharedPage, KVM_EVENT_PAGE_BYTES);
        _sharedPage = NULL;
        _sharedValuePtr = NULL;
    }
    if (_memEntryPort != MACH_PORT_NULL) {
        mach_port_deallocate(mach_task_self(), _memEntryPort);
        _memEntryPort = MACH_PORT_NULL;
    }
    pthread_cond_destroy(&_cond);
    pthread_mutex_destroy(&_lock);
    KVM_RELEASE(_label);
    KVM_RELEASE(_device);
    KVM_SUPER_DEALLOC();
}

- (BOOL)kidoMakeSharedWithPort:(mach_port_t)port
{
    mach_vm_address_t addr = 0;
    if (port != MACH_PORT_NULL) {
        kern_return_t kr = mach_vm_map(mach_task_self(), &addr, KVM_EVENT_PAGE_BYTES, 0,
                                       VM_FLAGS_ANYWHERE, port, 0, FALSE,
                                       VM_PROT_READ | VM_PROT_WRITE,
                                       VM_PROT_READ | VM_PROT_WRITE,
                                       VM_INHERIT_NONE);
        if (kr != KERN_SUCCESS || addr == 0)
            return NO;
        mach_port_mod_refs(mach_task_self(), port, MACH_PORT_RIGHT_SEND, 1);
        _memEntryPort = port;
    } else {
        kern_return_t kr = mach_vm_allocate(mach_task_self(), &addr, KVM_EVENT_PAGE_BYTES, VM_FLAGS_ANYWHERE);
        if (kr != KERN_SUCCESS || addr == 0)
            return NO;
        memory_object_size_t sz = KVM_EVENT_PAGE_BYTES;
        mach_port_t me = MACH_PORT_NULL;
        kr = mach_make_memory_entry_64(mach_task_self(), &sz, (memory_object_offset_t)addr,
                                       VM_PROT_READ | VM_PROT_WRITE, &me, MACH_PORT_NULL);
        if (kr != KERN_SUCCESS || me == MACH_PORT_NULL) {
            mach_vm_deallocate(mach_task_self(), addr, KVM_EVENT_PAGE_BYTES);
            return NO;
        }
        _memEntryPort = me;
    }
    _sharedPage = (void *)(uintptr_t)addr;
    _sharedValuePtr = (volatile uint64_t *)_sharedPage;
    _isShared = YES;
    return YES;
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLEvent") == 0 ||
               strcmp(pn, "MTLSharedEvent") == 0 ||
               strcmp(pn, "MTLSharedEventSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (id)device { return _device; }
- (mach_port_t)eventPort { return _memEntryPort; }
- (uint64_t)labelTraceID { return _traceID; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }

- (uint64_t)signaledValue
{
    volatile uint64_t *p = _sharedValuePtr ? _sharedValuePtr : &_localValue;
    return __atomic_load_n(p, __ATOMIC_ACQUIRE);
}

- (void)setSignaledValue:(uint64_t)value
{
    volatile uint64_t *p = _sharedValuePtr ? _sharedValuePtr : &_localValue;
    pthread_mutex_lock(&_lock);
    __atomic_store_n(p, value, __ATOMIC_RELEASE);
    pthread_cond_broadcast(&_cond);
    pthread_mutex_unlock(&_lock);
}

- (void)kidoRaiseSignaledValue:(uint64_t)value
{
    volatile uint64_t *p = _sharedValuePtr ? _sharedValuePtr : &_localValue;
    pthread_mutex_lock(&_lock);
    uint64_t cur = __atomic_load_n(p, __ATOMIC_ACQUIRE);
    while (value > cur &&
           !__atomic_compare_exchange_n(p, &cur, value, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
    }
    pthread_cond_broadcast(&_cond);
    pthread_mutex_unlock(&_lock);
}

- (id)newSharedEventHandle
{
    if (!_isShared || _memEntryPort == MACH_PORT_NULL)
        return nil;
    Class cls = objc_getClass("MTLSharedEventHandle");
    if (!cls)
        return nil;
    id obj = [cls alloc];
    if ([obj respondsToSelector:@selector(initWithSharedEvent:)])
        return [obj initWithSharedEvent:self];
    KVM_RELEASE(obj);
    return nil;
}

- (BOOL)waitUntilSignaledValue:(uint64_t)value timeoutMS:(uint64_t)ms
{
    if ([self signaledValue] >= value)
        return YES;
    if (ms == 0)
        return NO;

    /* For cross-process shared events, spin briefly (<= 100 us monotonic) before falling
     * back to 500 us sleep so sub-100us handoffs avoid the sleep penalty with ~0% idle CPU. */
    if (_isShared && _sharedValuePtr != NULL &&
        (!_device || ![_device kidoIsDeviceRemoved])) {
        uint64_t startTicks = mach_absolute_time();
        uint64_t spinTicks = KvmUsToMachTicks(KVM_COMPLETION_SPIN_US);
        for (;;) {
            if ([self signaledValue] >= value)
                return YES;
            if (_device && [_device kidoIsDeviceRemoved])
                break;
            if ((mach_absolute_time() - startTicks) >= spinTicks)
                break;
            KvmCpuRelax();
        }
    }

    struct timeval tv;
    gettimeofday(&tv, NULL);
    uint64_t startMs = (uint64_t)tv.tv_sec * 1000ULL + (uint64_t)(tv.tv_usec / 1000);
    uint64_t deadlineMs = (ms > UINT64_MAX - startMs) ? UINT64_MAX : (startMs + ms);

    for (;;) {
        if ([self signaledValue] >= value)
            return YES;
        gettimeofday(&tv, NULL);
        uint64_t nowMs = (uint64_t)tv.tv_sec * 1000ULL + (uint64_t)(tv.tv_usec / 1000);
        if (nowMs >= deadlineMs)
            return [self signaledValue] >= value;

        if (_isShared) {
            usleep(500u);
        } else {
            uint64_t remMs = deadlineMs - nowMs;
            if (remMs > 50u)
                remMs = 50u;
            struct timespec ts;
            uint64_t wakeUs = (uint64_t)tv.tv_usec + remMs * 1000ULL;
            ts.tv_sec = tv.tv_sec + (time_t)(wakeUs / 1000000ULL);
            ts.tv_nsec = (long)((wakeUs % 1000000ULL) * 1000ULL);
            pthread_mutex_lock(&_lock);
            if ([self signaledValue] < value)
                pthread_cond_timedwait(&_cond, &_lock, &ts);
            pthread_mutex_unlock(&_lock);
        }
    }
}

- (void)notifyListener:(id)listener atValue:(uint64_t)value block:(void (^)(id, uint64_t))block
{
    if (!block)
        return;
    dispatch_queue_t q = NULL;
    if (listener && [listener respondsToSelector:@selector(dispatchQueue)]) {
        id qObj = [listener dispatchQueue];
        q = (dispatch_queue_t)qObj;
    }
    if (!q)
        q = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);

    void (^copiedBlock)(id, uint64_t) = [block copy];
    uint64_t cur = [self signaledValue];
    if (cur >= value) {
        KidoVirtioMTLEvent *ev = KVM_RETAIN(self);
        dispatch_async(q, ^{
            copiedBlock(ev, cur);
            KVM_RELEASE(copiedBlock);
            KVM_RELEASE(ev);
        });
        return;
    }

    KidoVirtioMTLEvent *ev = KVM_RETAIN(self);
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        (void)[ev waitUntilSignaledValue:value timeoutMS:30000ULL];
        uint64_t finalVal = [ev signaledValue];
        dispatch_async(q, ^{
            copiedBlock(ev, finalVal);
            KVM_RELEASE(copiedBlock);
            KVM_RELEASE(ev);
        });
    });
}

@end

/* --- KidoVirtioMTLBinaryArchive --- */

@implementation KidoVirtioMTLBinaryArchive

- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device options:(NSUInteger)options
{
    self = [super init];
    if (!self)
        return nil;
    _device = KVM_RETAIN(device);
    _options = options;
    _filled = NO;
    _label = nil;
    return self;
}

- (void)dealloc
{
    KVM_RELEASE(_label);
    _label = nil;
    KVM_RELEASE(_device);
    _device = nil;
    KVM_SUPER_DEALLOC();
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLBinaryArchive") == 0 || strcmp(pn, "MTLBinaryArchiveSPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (id)device { return _device; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }
- (NSUInteger)options { return _options; }
- (NSArray *)keys { return [NSArray array]; }

- (BOOL)addComputePipelineFunctionsWithDescriptor:(id)descriptor error:(NSError **)error
{
    (void)descriptor;
    _filled = YES;
    if (error) *error = nil;
    return YES;
}

- (BOOL)addComputePipelineFunctionsWithDescriptor:(id)descriptor options:(NSUInteger)options error:(NSError **)error
{
    (void)options;
    return [self addComputePipelineFunctionsWithDescriptor:descriptor error:error];
}

- (BOOL)addRenderPipelineFunctionsWithDescriptor:(id)descriptor error:(NSError **)error
{
    (void)descriptor;
    _filled = YES;
    if (error) *error = nil;
    return YES;
}

- (BOOL)addRenderPipelineFunctionsWithDescriptor:(id)descriptor options:(NSUInteger)options error:(NSError **)error
{
    (void)options;
    return [self addRenderPipelineFunctionsWithDescriptor:descriptor error:error];
}

- (BOOL)addTileRenderPipelineFunctionsWithDescriptor:(id)descriptor error:(NSError **)error
{
    (void)descriptor;
    _filled = YES;
    if (error) *error = nil;
    return YES;
}

- (BOOL)addTileRenderPipelineFunctionsWithDescriptor:(id)descriptor options:(NSUInteger)options error:(NSError **)error
{
    (void)options;
    return [self addTileRenderPipelineFunctionsWithDescriptor:descriptor error:error];
}

- (BOOL)addMeshRenderPipelineFunctionsWithDescriptor:(id)descriptor error:(NSError **)error
{
    (void)descriptor;
    _filled = YES;
    if (error) *error = nil;
    return YES;
}

- (BOOL)addFunctionWithDescriptor:(id)descriptor library:(id)library error:(NSError **)error
{
    (void)descriptor;
    (void)library;
    _filled = YES;
    if (error) *error = nil;
    return YES;
}

- (BOOL)addLibraryWithDescriptor:(id)descriptor error:(NSError **)error
{
    (void)descriptor;
    _filled = YES;
    if (error) *error = nil;
    return YES;
}

- (BOOL)serializeToURL:(NSURL *)url error:(NSError **)error
{
    (void)url;
    if (error) *error = nil;
    return YES;
}

- (BOOL)serializeToURL:(NSURL *)url options:(NSUInteger)options error:(NSError **)error
{
    (void)options;
    return [self serializeToURL:url error:error];
}

- (id)newSpecializedFunctionWithHash:(const void *)hash libraryPath:(NSString *)libraryPath
{
    (void)hash;
    (void)libraryPath;
    return nil;
}

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector
{
    Class realCls = objc_getClass("_MTLBinaryArchive");
    NSMethodSignature *sig = realCls
        ? [realCls instanceMethodSignatureForSelector:aSelector]
        : nil;
    if (!sig)
        sig = [super methodSignatureForSelector:aSelector];
    if (!sig) {
        const char *name = aSelector ? sel_getName(aSelector) : "";
        char types[64];
        size_t idx = 0;
        types[idx++] = 'q';
        types[idx++] = '@';
        types[idx++] = ':';
        for (const char *p = name; p && *p && idx + 1u < sizeof(types); p++) {
            if (*p == ':')
                types[idx++] = 'Q';
        }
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

/* --- KidoVirtioMTLPipelineLibrary --- */

@implementation KidoVirtioMTLPipelineLibrary

- (instancetype)initWithDevice:(KidoVirtioMTLDevice *)device
{
    self = [super init];
    if (!self)
        return nil;
    _device = KVM_RETAIN(device);
    _label = nil;
    _disableRunTimeCompilation = NO;
    return self;
}

- (void)dealloc
{
    KVM_RELEASE(_label);
    _label = nil;
    KVM_RELEASE(_device);
    _device = nil;
    KVM_SUPER_DEALLOC();
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol
{
    const char *pn = aProtocol ? protocol_getName(aProtocol) : NULL;
    if (pn && (strcmp(pn, "MTLPipelineLibrary") == 0 || strcmp(pn, "MTLPipelineLibrarySPI") == 0))
        return YES;
    return [super conformsToProtocol:aProtocol];
}

- (id)device { return _device; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)label { NSString *c = [label copy]; KVM_RELEASE(_label); _label = c; }
- (NSArray *)pipelineNames { return [NSArray array]; }
- (BOOL)disableRunTimeCompilation { return _disableRunTimeCompilation; }
- (void)setDisableRunTimeCompilation:(BOOL)disable { _disableRunTimeCompilation = disable; }

- (id)newRenderPipelineStateWithName:(NSString *)name options:(NSUInteger)options reflection:(id *)reflection error:(NSError **)error
{
    (void)name;
    (void)options;
    if (reflection) *reflection = nil;
    if (error) *error = [_device kidoErrorWithCode:3 message:"Pipeline not present in KidoVirtioMTL pipeline library"];
    return nil;
}

- (id)newComputePipelineStateWithName:(NSString *)name options:(NSUInteger)options reflection:(id *)reflection error:(NSError **)error
{
    (void)name;
    (void)options;
    if (reflection) *reflection = nil;
    if (error) *error = [_device kidoErrorWithCode:3 message:"Pipeline not present in KidoVirtioMTL pipeline library"];
    return nil;
}

- (id)newRenderPipelineDescriptorWithName:(NSString *)name error:(NSError **)error
{
    (void)name;
    if (error) *error = [_device kidoErrorWithCode:3 message:"Pipeline descriptor not present in KidoVirtioMTL pipeline library"];
    return nil;
}

- (id)newComputePipelineDescriptorWithName:(NSString *)name error:(NSError **)error
{
    (void)name;
    if (error) *error = [_device kidoErrorWithCode:3 message:"Pipeline descriptor not present in KidoVirtioMTL pipeline library"];
    return nil;
}

- (uint64_t)globalTraceObjectID { return (uint64_t)(uintptr_t)self; }

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector
{
    Class realCls = objc_getClass("_MTLPipelineLibrary");
    NSMethodSignature *sig = realCls
        ? [realCls instanceMethodSignatureForSelector:aSelector]
        : nil;
    if (!sig)
        sig = [super methodSignatureForSelector:aSelector];
    if (!sig) {
        const char *name = aSelector ? sel_getName(aSelector) : "";
        char types[64];
        size_t idx = 0;
        types[idx++] = 'q';
        types[idx++] = '@';
        types[idx++] = ':';
        for (const char *p = name; p && *p && idx + 1u < sizeof(types); p++) {
            if (*p == ':')
                types[idx++] = 'Q';
        }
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
