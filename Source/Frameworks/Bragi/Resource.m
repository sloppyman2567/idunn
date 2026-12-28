// Buffers and textures.
//
// The CPU's side of a buffer is the program's own memory, and the GPU works on
// the same pages. It can still need them after the program has released the
// buffer, so the host tells when they are free.
#include "Host.h"

void *malloc(size_t size);
void free(void *memory);
void *mmap(void *address, size_t size, int protection, int flags, int fd, long offset);
int munmap(void *address, size_t size);

enum { PAGE = 1 << 14, READ_WRITE = 3, MAP_PRIVATE_ANONYMOUS = 0x1002, FREED_AT_ONCE = 32 };

@implementation BragiResource
- (NSUInteger)resourceOptions {
    return options;
}
- (NSUInteger)cpuCacheMode {
    return options & 15;
}
- (NSUInteger)storageMode {
    return options >> 4 & 15;
}
- (NSUInteger)hazardTrackingMode {
    return options >> 8 & 3;
}
- (NSUInteger)allocatedSize {
    return size;
}
- (id<MTLHeap>)heap {
    return heap;
}
- (NSUInteger)heapOffset {
    return heap_offset;
}
// Nothing is ever taken away: the state was and stays "non-volatile", which is 2.
- (NSUInteger)setPurgeableState:(NSUInteger)state {
    return 2;
}
// Only a heap that chooses the places itself has a use for this.
- (void)makeAliasable {
    if (!heap || heap->values.type != MTLHeapTypeAutomatic) return;
    @synchronized(heap) {
        if (is_aliasable) return;
        is_aliasable = YES;
        heap->used -= heap_size;
    }
    if (heap->host) HOST(bragi_make_aliasable, host);
}
- (BOOL)isAliasable {
    return is_aliasable;
}
- (void)dealloc {
    if (!heap_size) return;
    @synchronized(heap) {
        if (!is_aliasable) heap->used -= heap_size;
    }
}
@end

// ---- Buffers ----

// Memory that the host has, until its address comes back from bragi_freed.
struct memory {
    void *start;
    NSUInteger length, mapped;
    void *deallocator;
};

static void free_one(struct memory *memory) {
    void (^deallocator)(void *, NSUInteger) = (__bridge_transfer void (^)(void *, NSUInteger))memory->deallocator;
    if (deallocator) deallocator(memory->start, memory->length);
    if (memory->mapped) munmap(memory->start, memory->mapped);
    free(memory);
}

void bragi_free_memory(void) {
    word tags[FREED_AT_ONCE];
    NSUInteger count;
    do {
        count = HOST(bragi_freed, (word)tags, FREED_AT_ONCE);
        for (NSUInteger i = 0; i < count; i++) free_one((struct memory *)tags[i]);
    } while (count == FREED_AT_ONCE);
}

static BragiBuffer *buffer_at(BragiDevice *device, struct memory *memory, NSUInteger options) __attribute__((ns_returns_retained)) {
    object number = HOST(bragi_buffer_at, device->host, (word)memory->start, memory->length, options, (word)memory);
    BragiBuffer *buffer = [[BragiBuffer alloc] initWithHost:number device:device];
    if (!buffer) {
        // The program keeps its own memory if there is no buffer.
        (void)(__bridge_transfer id)memory->deallocator;
        memory->deallocator = NULL;
        free_one(memory);
        return nil;
    }
    buffer->memory = memory->start;
    buffer->length = memory->length;
    buffer->size = memory->mapped ? memory->mapped : memory->length;
    buffer->options = options;
    return buffer;
}

BragiBuffer *bragi_make_buffer(BragiDevice *device, NSUInteger length, NSUInteger options) {
    bragi_free_memory();
    if (!length || length > device->facts.buffer_length) return nil;
    if ((options >> 4 & 15) == MTLStorageModePrivate) {
        BragiBuffer *buffer = [[BragiBuffer alloc] initWithHost:HOST(bragi_buffer, device->host, length, options) device:device];
        if (!buffer) return nil;
        buffer->length = buffer->size = length;
        buffer->options = options;
        return buffer;
    }
    NSUInteger mapped = (length + PAGE - 1) & -(NSUInteger)PAGE;
    void *start = mmap(NULL, mapped, READ_WRITE, MAP_PRIVATE_ANONYMOUS, -1, 0);
    if (start == (void *)-1) return nil;
    struct memory *memory = malloc(sizeof *memory);
    *memory = (struct memory){start, length, mapped, NULL};
    return buffer_at(device, memory, options);
}

BragiBuffer *bragi_wrap_memory(BragiDevice *device, void *start, NSUInteger length, NSUInteger options,
                               void (^deallocator)(void *memory, NSUInteger length)) {
    bragi_free_memory();
    if (!start || !length) return nil;
    struct memory *memory = malloc(sizeof *memory);
    *memory = (struct memory){start, length, 0, (__bridge_retained void *)[deallocator copy]};
    return buffer_at(device, memory, options);
}

@implementation BragiBuffer
- (void)dealloc {
    HOST(bragi_release, host);
    host = 0;
    if (memory) bragi_free_memory();
}
- (NSUInteger)length {
    return length;
}
- (void *)contents {
    return memory;
}
- (uint64_t)gpuAddress {
    return HOST(bragi_buffer_address, host);
}
- (void)didModifyRange:(NSRange)range {
    HOST(bragi_buffer_changed, host, range.location, range.length);
}
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor offset:(NSUInteger)offset bytesPerRow:(NSUInteger)row_bytes {
    object number = HOST(bragi_texture_in, host, IN(descriptor->values), offset, row_bytes);
    BragiTexture *texture = [[BragiTexture alloc] initWithHost:number device:device values:&descriptor->values];
    if (!texture) return nil;
    texture->buffer = self;
    texture->offset = offset;
    texture->row_bytes = row_bytes;
    return texture;
}
- (void)addDebugMarker:(NSString *)marker range:(NSRange)range {
}
- (void)removeAllDebugMarkers {
}
@end

// ---- Textures ----

// The size of a block of pixels in bytes and pixels. Formats that are not
// compressed have blocks of one pixel.
struct block {
    unsigned char bytes, width, height;
};
static struct block block_of(NSUInteger format) {
    static const struct {
        unsigned short last;
        struct block block;
    } groups[] = {
        {14, {1, 1, 1}},  {43, {2, 1, 1}},  {94, {4, 1, 1}},   {115, {8, 1, 1}},  {125, {16, 1, 1}}, {131, {8, 4, 4}},
        {135, {16, 4, 4}}, {141, {8, 4, 4}}, {153, {16, 4, 4}}, {161, {8, 8, 4}},  {163, {8, 4, 4}},  {165, {8, 8, 4}},
        {167, {8, 4, 4}}, {172, {8, 4, 4}}, {179, {16, 4, 4}}, {183, {8, 4, 4}},
    };
    // The three groups of ASTC formats have the same sizes in the same order.
    static const unsigned char astc[][2] = {{4, 4}, {5, 4},  {5, 5},  {6, 5},  {6, 6},   {0, 0},   {8, 5},  {8, 6},
                                            {8, 8}, {10, 5}, {10, 6}, {10, 8}, {10, 10}, {12, 10}, {12, 12}};
    for (size_t i = 0; i < sizeof groups / sizeof *groups; i++) {
        if (format <= groups[i].last) return groups[i].block;
    }
    if (format >= 186 && format <= 236) {
        NSUInteger index = (format - 186) % 18;
        if (index < sizeof astc / sizeof *astc && astc[index][0]) return (struct block){16, astc[index][0], astc[index][1]};
    }
    switch (format) {
    case 240:
    case 241: return (struct block){4, 2, 1};
    case 250: return (struct block){2, 1, 1};
    case 253: return (struct block){1, 1, 1};
    case 260:
    case 552:
    case 553: return (struct block){8, 1, 1};
    default: return (struct block){4, 1, 1};
    }
}

// How many bytes a region has in the program's memory, from the first to the
// last one that counts.
static NSUInteger region_size(NSUInteger format, MTLSize size, NSUInteger row_bytes, NSUInteger image_bytes) {
    struct block block = block_of(format);
    NSUInteger columns = (size.width + block.width - 1) / block.width, rows = (size.height + block.height - 1) / block.height;
    if (!columns || !rows || !size.depth) return 0;
    return (size.depth - 1) * image_bytes + (rows - 1) * row_bytes + columns * block.bytes;
}

@implementation BragiTexture
- (instancetype)initWithHost:(object)number device:(BragiDevice *)owner values:(const struct bragi_texture *)from {
    if (!(self = [super initWithHost:number device:owner])) return nil;
    values = *from;
    options = from->options;
    MTLSize whole = {from->width, from->height, from->depth};
    struct block block = block_of(from->format);
    NSUInteger row = (from->width + block.width - 1) / block.width * block.bytes;
    size = region_size(from->format, whole, row, row * from->height) * from->slices * from->samples;
    // All smaller levels together have a third of the first one's size.
    if (from->levels > 1) size += size / 3;
    return self;
}
- (word)idunnHost {
    return host;
}
- (BOOL)idunnIsShown {
    return HOST(bragi_is_shown, host) != 0;
}
#define VALUE(type, name, value)                                                                                       \
    -(type)name {                                                                                                      \
        return value;                                                                                                  \
    }
VALUE(NSUInteger, textureType, values.type)
VALUE(NSUInteger, pixelFormat, values.format)
VALUE(NSUInteger, width, values.width)
VALUE(NSUInteger, height, values.height)
VALUE(NSUInteger, depth, values.depth)
VALUE(NSUInteger, mipmapLevelCount, values.levels)
VALUE(NSUInteger, sampleCount, values.samples)
VALUE(NSUInteger, arrayLength, values.slices)
VALUE(NSUInteger, usage, values.usage)
VALUE(BOOL, allowGPUOptimizedContents, values.optimized != 0)
VALUE(BOOL, isFramebufferOnly, NO)
VALUE(BOOL, isShareable, NO)
VALUE(id<MTLTexture>, parentTexture, parent)
VALUE(NSUInteger, parentRelativeLevel, first_level)
VALUE(NSUInteger, parentRelativeSlice, first_slice)
VALUE(id<MTLBuffer>, buffer, buffer)
VALUE(NSUInteger, bufferOffset, offset)
VALUE(NSUInteger, bufferBytesPerRow, row_bytes)
VALUE(void *, iosurface, NULL)
VALUE(NSUInteger, iosurfacePlane, 0)
- (MTLTextureSwizzleChannels)swizzle {
    const word *from = values.swizzle;
    return (MTLTextureSwizzleChannels){(unsigned char)from[0], (unsigned char)from[1], (unsigned char)from[2], (unsigned char)from[3]};
}

- (void)replaceRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level withBytes:(const void *)bytes bytesPerRow:(NSUInteger)row {
    [self replaceRegion:region mipmapLevel:level slice:0 withBytes:bytes bytesPerRow:row bytesPerImage:0];
}
- (void)replaceRegion:(MTLRegion)region
          mipmapLevel:(NSUInteger)level
                slice:(NSUInteger)slice
            withBytes:(const void *)bytes
          bytesPerRow:(NSUInteger)row
        bytesPerImage:(NSUInteger)image {
    struct bragi_region place = {
        {region.origin.x, region.origin.y, region.origin.z}, {region.size.width, region.size.height, region.size.depth}, level, slice, row, image, values.format};
    NSUInteger count = region_size(values.format, region.size, row, image);
    if (count) HOST(bragi_texture_write, host, IN(place), (word)bytes, count);
}
- (void)getBytes:(void *)bytes bytesPerRow:(NSUInteger)row fromRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level {
    [self getBytes:bytes bytesPerRow:row bytesPerImage:0 fromRegion:region mipmapLevel:level slice:0];
}
- (void)getBytes:(void *)bytes
     bytesPerRow:(NSUInteger)row
   bytesPerImage:(NSUInteger)image
      fromRegion:(MTLRegion)region
     mipmapLevel:(NSUInteger)level
           slice:(NSUInteger)slice {
    struct bragi_region place = {
        {region.origin.x, region.origin.y, region.origin.z}, {region.size.width, region.size.height, region.size.depth}, level, slice, row, image, values.format};
    NSUInteger count = region_size(values.format, region.size, row, image);
    if (count) HOST(bragi_texture_read, host, IN(place), (word)bytes, count);
}

- (id<MTLTexture>)newTextureViewWithPixelFormat:(NSUInteger)format {
    // A cube has six slices for each of its own.
    NSUInteger faces = values.type == MTLTextureTypeCube || values.type == MTLTextureTypeCube + 1 ? 6 : 1;
    return [self newTextureViewWithPixelFormat:format
                                   textureType:values.type
                                        levels:NSMakeRange(0, values.levels)
                                        slices:NSMakeRange(0, values.slices * faces)];
}
- (id<MTLTexture>)newTextureViewWithPixelFormat:(NSUInteger)format textureType:(NSUInteger)type levels:(NSRange)levels slices:(NSRange)slices {
    return [self newTextureViewWithPixelFormat:format textureType:type levels:levels slices:slices swizzle:self.swizzle];
}
- (id<MTLTexture>)newTextureViewWithPixelFormat:(NSUInteger)format
                                    textureType:(NSUInteger)type
                                         levels:(NSRange)levels
                                         slices:(NSRange)slices
                                        swizzle:(MTLTextureSwizzleChannels)swizzle {
    struct bragi_view view = {format,          type,          levels.location, levels.length, slices.location,
                              slices.length,   {swizzle.red, swizzle.green, swizzle.blue, swizzle.alpha}};
    struct bragi_texture new = values;
    new.format = format;
    new.type = type;
    new.levels = levels.length;
    BOOL is_cube = type == MTLTextureTypeCube || type == MTLTextureTypeCube + 1;
    new.slices = is_cube ? slices.length / 6 : slices.length;
#define SMALLER(size) (size >> levels.location ? size >> levels.location : 1)
    new.width = SMALLER(values.width);
    new.height = SMALLER(values.height);
    new.depth = SMALLER(values.depth);
    __builtin_memcpy(new.swizzle, view.swizzle, sizeof new.swizzle);
    BragiTexture *texture = [[BragiTexture alloc] initWithHost:HOST(bragi_texture_view, host, IN(view)) device:device values:&new];
    if (!texture) return nil;
    texture->parent = self;
    texture->first_level = levels.location;
    texture->first_slice = slices.location;
    return texture;
}
@end
