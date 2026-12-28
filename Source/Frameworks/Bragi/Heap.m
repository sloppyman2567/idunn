// Heaps: memory that a program makes its buffers and textures from.
//
// Private memory is only on the host, and a heap there is one of Indium's. Shared
// memory must be the program's own, as for other buffers, so those heaps are here.
// If such a heap chooses the places itself, each buffer simply gets its own memory.
// Only the program can tell buffers to overlap, so then the heap is one piece.
// Textures of a shared heap never overlap, which Metal leaves undefined anyway.
#include "Host.h"

void *mmap(void *address, size_t size, int protection, int flags, int fd, long offset);
int munmap(void *address, size_t size);

enum { PAGE = 1 << 14, READ_WRITE = 3, MAP_PRIVATE_ANONYMOUS = 0x1002 };
enum { STORAGE_AND_CACHE = 0xff, HAZARD = 3 << 8 };
static const NSUInteger ANYWHERE = -1ul;

@implementation BragiHeap
BragiHeap *bragi_make_heap(BragiDevice *device, MTLHeapDescriptor *descriptor) {
    struct bragi_heap values = descriptor->values;
    if (!values.size || values.type > MTLHeapTypePlacement) return nil;
    values.size = (values.size + PAGE - 1) & -(NSUInteger)PAGE;
    if (!values.size) return nil;
    BragiHeap *heap;
    if (descriptor.storageMode == MTLStorageModePrivate) {
        heap = [[BragiHeap alloc] initWithHost:HOST(bragi_heap, device->host, IN(values)) device:device];
        if (!heap) return nil;
    } else {
        // A Mac's GPU has shared heaps only if it is one of Apple's.
        if (descriptor.storageMode != MTLStorageModeShared || !bragi_is_ios() || values.size > device->facts.memory) return nil;
        heap = [BragiHeap new];
        heap->device = device;
        if (values.type == MTLHeapTypePlacement) {
            void *start = mmap(NULL, values.size, READ_WRITE, MAP_PRIVATE_ANONYMOUS, -1, 0);
            if (start == (void *)-1) return nil;
            heap->start = start;
        }
    }
    // The default means untracked for a heap, which is 1.
    if (!(values.options & HAZARD)) values.options |= 1 << 8;
    heap->values = values;
    return heap;
}
- (void)dealloc {
    if (start) munmap(start, values.size);
}
- (NSUInteger)type {
    return values.type;
}
- (NSUInteger)resourceOptions {
    return values.options;
}
- (NSUInteger)cpuCacheMode {
    return values.options & 15;
}
- (NSUInteger)storageMode {
    return values.options >> 4 & 15;
}
- (NSUInteger)hazardTrackingMode {
    return values.options >> 8 & 3;
}
- (NSUInteger)size {
    return values.size;
}
- (NSUInteger)usedSize {
    if (host) return HOST(bragi_heap_size, host, BRAGI_HEAP_USED);
    @synchronized(self) {
        return used;
    }
}
- (NSUInteger)currentAllocatedSize {
    return host ? HOST(bragi_heap_size, host, BRAGI_HEAP_ALLOCATED) : values.size;
}
- (NSUInteger)maxAvailableSizeWithAlignment:(NSUInteger)alignment {
    if (values.type != MTLHeapTypeAutomatic) return 0;
    return host ? HOST(bragi_heap_size, host, BRAGI_HEAP_AVAILABLE, alignment) : values.size - self.usedSize;
}
// Nothing is ever taken away: the state was and stays "non-volatile", which is 2.
- (NSUInteger)setPurgeableState:(NSUInteger)state {
    return 2;
}

// Whether a resource of ours may go there, and takes its part of the heap.
- (BOOL)take:(MTLSizeAndAlign)needs at:(NSUInteger)offset {
    if (!needs.size || (offset == ANYWHERE) != (values.type == MTLHeapTypeAutomatic)) return NO;
    if (offset != ANYWHERE) return offset % needs.align == 0 && offset <= values.size && needs.size <= values.size - offset;
    @synchronized(self) {
        if (needs.size > values.size - used) return NO;
        used += needs.size;
        return YES;
    }
}
- (id)place:(BragiResource *)resource at:(NSUInteger)offset size:(NSUInteger)size {
    BOOL is_counted = !host && offset == ANYWHERE;
    if (resource) {
        resource->heap = self;
        resource->options = (resource->options & ~(NSUInteger)HAZARD) | (values.options & HAZARD);
        if (offset != ANYWHERE) resource->heap_offset = offset;
        if (is_counted) resource->heap_size = size;
    } else if (is_counted) {
        @synchronized(self) {
            used -= size;
        }
    }
    return resource;
}

- (id<MTLBuffer>)bufferWithLength:(NSUInteger)length options:(NSUInteger)options at:(NSUInteger)offset __attribute__((ns_returns_retained)) {
    if ((options ^ values.options) & STORAGE_AND_CACHE) return nil;
    if (host) {
        BragiBuffer *buffer = [[BragiBuffer alloc] initWithHost:HOST(bragi_heap_buffer, host, length, options, offset) device:device];
        if (!buffer) return nil;
        buffer->length = buffer->size = length;
        buffer->options = options;
        return [self place:buffer at:offset size:0];
    }
    MTLSizeAndAlign needs = [device heapBufferSizeAndAlignWithLength:length options:options];
    if (![self take:needs at:offset]) return nil;
    BragiBuffer *buffer;
    if (offset == ANYWHERE) {
        buffer = bragi_make_buffer(device, length, options);
    } else {
        // The memory stays until the GPU is done with the buffer.
        BragiHeap *heap = self;
        buffer = bragi_wrap_memory(device, start + offset, length, options, ^(void *memory, NSUInteger size) { (void)heap; });
    }
    return [self place:buffer at:offset size:needs.size];
}
- (id<MTLTexture>)textureWithDescriptor:(MTLTextureDescriptor *)descriptor at:(NSUInteger)offset __attribute__((ns_returns_retained)) {
    if ((descriptor.resourceOptions ^ values.options) & STORAGE_AND_CACHE) return nil;
    if (host) {
        object number = HOST(bragi_heap_texture, host, IN(descriptor->values), offset);
        return [self place:[[BragiTexture alloc] initWithHost:number device:device values:&descriptor->values] at:offset size:0];
    }
    MTLSizeAndAlign needs = [device heapTextureSizeAndAlignWithDescriptor:descriptor];
    if (![self take:needs at:offset]) return nil;
    return [self place:(BragiTexture *)[device newTextureWithDescriptor:descriptor] at:offset size:needs.size];
}
- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options {
    return [self bufferWithLength:length options:options at:ANYWHERE];
}
- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options offset:(NSUInteger)offset {
    return offset == ANYWHERE ? nil : [self bufferWithLength:length options:options at:offset];
}
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor {
    return [self textureWithDescriptor:descriptor at:ANYWHERE];
}
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor offset:(NSUInteger)offset {
    return offset == ANYWHERE ? nil : [self textureWithDescriptor:descriptor at:offset];
}
@end
