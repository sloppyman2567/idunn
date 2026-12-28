// The three kinds of encoders. They only hand on what they get.
#include "Host.h"

#define SET(setting, ...) HOST(bragi_set, host, setting, __VA_ARGS__)
#define SET_NUMBERS(setting, ...)                                                                                      \
    do {                                                                                                               \
        const double numbers[] = {__VA_ARGS__};                                                                        \
        HOST(bragi_set_numbers, host, setting, (word)numbers, sizeof numbers / sizeof *numbers);                       \
    } while (0)

// What every encoder has.
#define COMMON                                                                                                         \
    -(void)endEncoding {                                                                                               \
        HOST(bragi_end, host);                                                                                         \
    }                                                                                                                  \
    -(void)insertDebugSignpost : (NSString *)text {                                                                    \
    }                                                                                                                  \
    -(void)pushDebugGroup : (NSString *)text {                                                                         \
    }                                                                                                                  \
    -(void)popDebugGroup {                                                                                             \
    }

// The arguments of a shader. Vertex and fragment shaders have the name of their
// stage in these methods, and compute shaders have nothing there.
#define ARGUMENTS(Stage, stage)                                                                                        \
    -(void)set##Stage##Bytes : (const void *)bytes length : (NSUInteger)length atIndex : (NSUInteger)index {           \
        HOST(bragi_bind_bytes, host, stage, (word)bytes, length, index);                                               \
    }                                                                                                                  \
    -(void)set##Stage##Buffer : (id<MTLBuffer>)buffer offset : (NSUInteger)offset atIndex : (NSUInteger)index {        \
        HOST(bragi_bind, host, stage, BRAGI_BUFFER, host_of(buffer), offset, index);                                   \
    }                                                                                                                  \
    -(void)set##Stage##BufferOffset : (NSUInteger)offset atIndex : (NSUInteger)index {                                 \
        HOST(bragi_bind, host, stage, BRAGI_BUFFER_OFFSET, 0, offset, index);                                          \
    }                                                                                                                  \
    -(void)set##Stage##Buffers : (const __unsafe_unretained id<MTLBuffer>[])buffers offsets                            \
        : (const NSUInteger[])offsets withRange : (NSRange)range {                                                     \
        for (NSUInteger i = 0; i < range.length; i++) {                                                                \
            HOST(bragi_bind, host, stage, BRAGI_BUFFER, host_of(buffers[i]), offsets[i], range.location + i);          \
        }                                                                                                              \
    }                                                                                                                  \
    -(void)set##Stage##Texture : (id<MTLTexture>)texture atIndex : (NSUInteger)index {                                 \
        HOST(bragi_bind, host, stage, BRAGI_TEXTURE, host_of(texture), 0, index);                                      \
    }                                                                                                                  \
    -(void)set##Stage##Textures : (const __unsafe_unretained id<MTLTexture>[])textures withRange : (NSRange)range {    \
        for (NSUInteger i = 0; i < range.length; i++) {                                                                \
            HOST(bragi_bind, host, stage, BRAGI_TEXTURE, host_of(textures[i]), 0, range.location + i);                 \
        }                                                                                                              \
    }                                                                                                                  \
    -(void)set##Stage##SamplerState : (id<MTLSamplerState>)sampler atIndex : (NSUInteger)index {                       \
        HOST(bragi_bind, host, stage, BRAGI_SAMPLER, host_of(sampler), 0, index);                                      \
    }                                                                                                                  \
    -(void)set##Stage##SamplerState : (id<MTLSamplerState>)sampler lodMinClamp : (float)min lodMaxClamp                \
        : (float)max atIndex : (NSUInteger)index {                                                                     \
        const float levels[] = {min, max};                                                                             \
        HOST(bragi_bind_sampler, host, stage, host_of(sampler), index, IN(levels));                                    \
    }                                                                                                                  \
    -(void)set##Stage##SamplerStates : (const __unsafe_unretained id<MTLSamplerState>[])samplers withRange             \
        : (NSRange)range {                                                                                             \
        for (NSUInteger i = 0; i < range.length; i++) {                                                                \
            HOST(bragi_bind, host, stage, BRAGI_SAMPLER, host_of(samplers[i]), 0, range.location + i);                 \
        }                                                                                                              \
    }

@implementation BragiRenderEncoder
COMMON
ARGUMENTS(Vertex, BRAGI_VERTEX)
ARGUMENTS(Fragment, BRAGI_FRAGMENT)
- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)state {
    HOST(bragi_bind, host, 0, BRAGI_PIPELINE, host_of(state));
}
- (void)setViewport:(MTLViewport)viewport {
    [self setViewports:&viewport count:1];
}
- (void)setViewports:(const MTLViewport[])viewports count:(NSUInteger)count {
    HOST(bragi_set_numbers, host, BRAGI_VIEWPORTS, (word)viewports, count * (sizeof *viewports / sizeof(double)));
}
- (void)setScissorRect:(MTLScissorRect)rect {
    [self setScissorRects:&rect count:1];
}
- (void)setScissorRects:(const MTLScissorRect[])rects count:(NSUInteger)count {
    // Metal has room for 16.
    double numbers[16][4];
    if (count > 16) [NSException raise:NSInvalidArgumentException format:@"%lu scissor rectangles", count];
    for (NSUInteger i = 0; i < count; i++) {
        numbers[i][0] = rects[i].x;
        numbers[i][1] = rects[i].y;
        numbers[i][2] = rects[i].width;
        numbers[i][3] = rects[i].height;
    }
    HOST(bragi_set_numbers, host, BRAGI_SCISSORS, (word)numbers, 4 * count);
}
- (void)setFrontFacingWinding:(NSUInteger)winding {
    SET(BRAGI_WINDING, winding);
}
- (void)setCullMode:(NSUInteger)mode {
    SET(BRAGI_CULL_MODE, mode);
}
- (void)setDepthClipMode:(NSUInteger)mode {
    SET(BRAGI_DEPTH_CLIP_MODE, mode);
}
- (void)setDepthBias:(float)bias slopeScale:(float)scale clamp:(float)clamp {
    SET_NUMBERS(BRAGI_DEPTH_BIAS, bias, scale, clamp);
}
- (void)setDepthTestMinBound:(float)min maxBound:(float)max {
    SET_NUMBERS(BRAGI_DEPTH_BOUNDS, min, max);
}
- (void)setTriangleFillMode:(NSUInteger)mode {
    SET(BRAGI_FILL_MODE, mode);
}
- (void)setBlendColorRed:(float)red green:(float)green blue:(float)blue alpha:(float)alpha {
    SET_NUMBERS(BRAGI_BLEND_COLOR, red, green, blue, alpha);
}
- (void)setDepthStencilState:(id<MTLDepthStencilState>)state {
    SET(BRAGI_DEPTH_STENCIL, host_of(state));
}
- (void)setStencilReferenceValue:(uint32_t)value {
    SET(BRAGI_STENCIL_REFERENCE, value, value);
}
- (void)setStencilFrontReferenceValue:(uint32_t)front backReferenceValue:(uint32_t)back {
    SET(BRAGI_STENCIL_REFERENCE, front, back);
}
- (void)setVisibilityResultMode:(NSUInteger)mode offset:(NSUInteger)offset {
    SET(BRAGI_VISIBILITY, mode, offset);
}
- (void)setColorStoreAction:(NSUInteger)action atIndex:(NSUInteger)index {
    SET(BRAGI_COLOR_STORE, action, index);
}
- (void)setDepthStoreAction:(NSUInteger)action {
    SET(BRAGI_DEPTH_STORE, action);
}
- (void)setStencilStoreAction:(NSUInteger)action {
    SET(BRAGI_STENCIL_STORE, action);
}

- (void)draw:(struct bragi_draw)draw {
    HOST(bragi_draw, host, IN(draw));
}
- (void)drawPrimitives:(NSUInteger)type vertexStart:(NSUInteger)start vertexCount:(NSUInteger)count {
    [self drawPrimitives:type vertexStart:start vertexCount:count instanceCount:1 baseInstance:0];
}
- (void)drawPrimitives:(NSUInteger)type vertexStart:(NSUInteger)start vertexCount:(NSUInteger)count instanceCount:(NSUInteger)instances {
    [self drawPrimitives:type vertexStart:start vertexCount:count instanceCount:instances baseInstance:0];
}
- (void)drawPrimitives:(NSUInteger)type
           vertexStart:(NSUInteger)start
           vertexCount:(NSUInteger)count
         instanceCount:(NSUInteger)instances
          baseInstance:(NSUInteger)first {
    [self draw:(struct bragi_draw){.primitive = type, .start = start, .count = count, .instances = instances, .first_instance = first}];
}
- (void)drawPrimitives:(NSUInteger)type indirectBuffer:(id<MTLBuffer>)buffer indirectBufferOffset:(NSUInteger)offset {
    [self draw:(struct bragi_draw){.primitive = type, .arguments = host_of(buffer), .arguments_offset = offset}];
}
- (void)drawIndexedPrimitives:(NSUInteger)type
                   indexCount:(NSUInteger)count
                    indexType:(NSUInteger)index_type
                  indexBuffer:(id<MTLBuffer>)indices
            indexBufferOffset:(NSUInteger)offset {
    [self drawIndexedPrimitives:type
                     indexCount:count
                      indexType:index_type
                    indexBuffer:indices
              indexBufferOffset:offset
                  instanceCount:1
                     baseVertex:0
                   baseInstance:0];
}
- (void)drawIndexedPrimitives:(NSUInteger)type
                   indexCount:(NSUInteger)count
                    indexType:(NSUInteger)index_type
                  indexBuffer:(id<MTLBuffer>)indices
            indexBufferOffset:(NSUInteger)offset
                instanceCount:(NSUInteger)instances {
    [self drawIndexedPrimitives:type
                     indexCount:count
                      indexType:index_type
                    indexBuffer:indices
              indexBufferOffset:offset
                  instanceCount:instances
                     baseVertex:0
                   baseInstance:0];
}
- (void)drawIndexedPrimitives:(NSUInteger)type
                   indexCount:(NSUInteger)count
                    indexType:(NSUInteger)index_type
                  indexBuffer:(id<MTLBuffer>)indices
            indexBufferOffset:(NSUInteger)offset
                instanceCount:(NSUInteger)instances
                   baseVertex:(NSInteger)base
                 baseInstance:(NSUInteger)first {
    [self draw:(struct bragi_draw){
                   .primitive = type,
                   .count = count,
                   .instances = instances,
                   .first_instance = first,
                   .index_type = index_type,
                   .index_buffer = host_of(indices),
                   .index_offset = offset,
                   .base_vertex = base,
               }];
}
- (void)drawIndexedPrimitives:(NSUInteger)type
                    indexType:(NSUInteger)index_type
                  indexBuffer:(id<MTLBuffer>)indices
            indexBufferOffset:(NSUInteger)offset
               indirectBuffer:(id<MTLBuffer>)buffer
         indirectBufferOffset:(NSUInteger)buffer_offset {
    [self draw:(struct bragi_draw){
                   .primitive = type,
                   .index_type = index_type,
                   .index_buffer = host_of(indices),
                   .index_offset = offset,
                   .arguments = host_of(buffer),
                   .arguments_offset = buffer_offset,
               }];
}

- (void)useResource:(id<MTLResource>)resource usage:(NSUInteger)usage {
    HOST(bragi_use, host, host_of(resource), usage);
}
- (void)useResource:(id<MTLResource>)resource usage:(NSUInteger)usage stages:(NSUInteger)stages {
    HOST(bragi_use, host, host_of(resource), usage, stages);
}
- (void)useResources:(const __unsafe_unretained id<MTLResource>[])resources count:(NSUInteger)count usage:(NSUInteger)usage {
    for (NSUInteger i = 0; i < count; i++) [self useResource:resources[i] usage:usage];
}
- (void)useResources:(const __unsafe_unretained id<MTLResource>[])resources
               count:(NSUInteger)count
               usage:(NSUInteger)usage
              stages:(NSUInteger)stages {
    for (NSUInteger i = 0; i < count; i++) [self useResource:resources[i] usage:usage stages:stages];
}
// Heaps are only for resources that shaders find in argument buffers.
- (void)useHeap:(id<MTLHeap>)heap {
}
- (void)useHeap:(id<MTLHeap>)heap stages:(NSUInteger)stages {
}
- (void)useHeaps:(const __unsafe_unretained id<MTLHeap>[])heaps count:(NSUInteger)count {
}
- (void)useHeaps:(const __unsafe_unretained id<MTLHeap>[])heaps count:(NSUInteger)count stages:(NSUInteger)stages {
}
- (void)memoryBarrierWithScope:(NSUInteger)scope afterStages:(NSUInteger)after beforeStages:(NSUInteger)before {
    HOST(bragi_barrier, host, scope, after, before);
}
@end

@implementation BragiComputeEncoder
COMMON
ARGUMENTS(, BRAGI_KERNEL)
- (NSUInteger)dispatchType {
    return type;
}
- (void)setComputePipelineState:(id<MTLComputePipelineState>)state {
    HOST(bragi_bind, host, 0, BRAGI_PIPELINE, host_of(state));
}
- (void)setThreadgroupMemoryLength:(NSUInteger)length atIndex:(NSUInteger)index {
    HOST(bragi_group_memory, host, length, index);
}
- (void)dispatchThreadgroups:(MTLSize)grid threadsPerThreadgroup:(MTLSize)group {
    struct bragi_dispatch dispatch = {.grid = {grid.width, grid.height, grid.depth}, .group = {group.width, group.height, group.depth}};
    HOST(bragi_dispatch, host, IN(dispatch));
}
- (void)dispatchThreads:(MTLSize)grid threadsPerThreadgroup:(MTLSize)group {
    struct bragi_dispatch dispatch = {
        .in_threads = 1, .grid = {grid.width, grid.height, grid.depth}, .group = {group.width, group.height, group.depth}};
    HOST(bragi_dispatch, host, IN(dispatch));
}
- (void)dispatchThreadgroupsWithIndirectBuffer:(id<MTLBuffer>)buffer
                          indirectBufferOffset:(NSUInteger)offset
                         threadsPerThreadgroup:(MTLSize)group {
    struct bragi_dispatch dispatch = {
        .group = {group.width, group.height, group.depth}, .arguments = host_of(buffer), .arguments_offset = offset};
    HOST(bragi_dispatch, host, IN(dispatch));
}
- (void)useResource:(id<MTLResource>)resource usage:(NSUInteger)usage {
    HOST(bragi_use, host, host_of(resource), usage);
}
- (void)useResources:(const __unsafe_unretained id<MTLResource>[])resources count:(NSUInteger)count usage:(NSUInteger)usage {
    for (NSUInteger i = 0; i < count; i++) [self useResource:resources[i] usage:usage];
}
- (void)useHeap:(id<MTLHeap>)heap {
}
- (void)useHeaps:(const __unsafe_unretained id<MTLHeap>[])heaps count:(NSUInteger)count {
}
- (void)memoryBarrierWithScope:(NSUInteger)scope {
    HOST(bragi_barrier, host, scope);
}
// One for all buffers and textures covers any list of them.
- (void)memoryBarrierWithResources:(const __unsafe_unretained id<MTLResource>[])resources count:(NSUInteger)count {
    if (count) HOST(bragi_barrier, host, 1 | 2);
}
@end

static struct bragi_place in_buffer(id<MTLBuffer> buffer, NSUInteger offset, NSUInteger row_bytes, NSUInteger image_bytes) {
    return (struct bragi_place){.buffer = host_of(buffer), .offset = offset, .row_bytes = row_bytes, .image_bytes = image_bytes};
}
static struct bragi_place in_texture(id<MTLTexture> texture, NSUInteger slice, NSUInteger level, MTLOrigin origin) {
    return (struct bragi_place){
        .texture = host_of(texture), .slice = slice, .level = level, .origin = {origin.x, origin.y, origin.z}, .format = texture.pixelFormat};
}

@implementation BragiBlitEncoder
COMMON
- (void)copy:(struct bragi_copy)copy {
    HOST(bragi_copy, host, IN(copy));
}
- (void)copyFromBuffer:(id<MTLBuffer>)from
          sourceOffset:(NSUInteger)from_offset
              toBuffer:(id<MTLBuffer>)to
     destinationOffset:(NSUInteger)to_offset
                  size:(NSUInteger)size {
    [self copy:(struct bragi_copy){in_buffer(from, from_offset, 0, 0), in_buffer(to, to_offset, 0, 0), .size = {size}}];
}
- (void)copyFromBuffer:(id<MTLBuffer>)from
          sourceOffset:(NSUInteger)offset
     sourceBytesPerRow:(NSUInteger)row_bytes
   sourceBytesPerImage:(NSUInteger)image_bytes
            sourceSize:(MTLSize)size
             toTexture:(id<MTLTexture>)to
      destinationSlice:(NSUInteger)slice
      destinationLevel:(NSUInteger)level
     destinationOrigin:(MTLOrigin)origin {
    [self copyFromBuffer:from
               sourceOffset:offset
          sourceBytesPerRow:row_bytes
        sourceBytesPerImage:image_bytes
                 sourceSize:size
                  toTexture:to
           destinationSlice:slice
           destinationLevel:level
          destinationOrigin:origin
                    options:0];
}
- (void)copyFromBuffer:(id<MTLBuffer>)from
          sourceOffset:(NSUInteger)offset
     sourceBytesPerRow:(NSUInteger)row_bytes
   sourceBytesPerImage:(NSUInteger)image_bytes
            sourceSize:(MTLSize)size
             toTexture:(id<MTLTexture>)to
      destinationSlice:(NSUInteger)slice
      destinationLevel:(NSUInteger)level
     destinationOrigin:(MTLOrigin)origin
               options:(NSUInteger)options {
    [self copy:(struct bragi_copy){in_buffer(from, offset, row_bytes, image_bytes), in_texture(to, slice, level, origin),
                                   .size = {size.width, size.height, size.depth}, .options = options}];
}
- (void)copyFromTexture:(id<MTLTexture>)from
                 sourceSlice:(NSUInteger)slice
                 sourceLevel:(NSUInteger)level
                sourceOrigin:(MTLOrigin)origin
                  sourceSize:(MTLSize)size
                    toBuffer:(id<MTLBuffer>)to
           destinationOffset:(NSUInteger)offset
      destinationBytesPerRow:(NSUInteger)row_bytes
    destinationBytesPerImage:(NSUInteger)image_bytes {
    [self copyFromTexture:from
                     sourceSlice:slice
                     sourceLevel:level
                    sourceOrigin:origin
                      sourceSize:size
                        toBuffer:to
               destinationOffset:offset
          destinationBytesPerRow:row_bytes
        destinationBytesPerImage:image_bytes
                         options:0];
}
- (void)copyFromTexture:(id<MTLTexture>)from
                 sourceSlice:(NSUInteger)slice
                 sourceLevel:(NSUInteger)level
                sourceOrigin:(MTLOrigin)origin
                  sourceSize:(MTLSize)size
                    toBuffer:(id<MTLBuffer>)to
           destinationOffset:(NSUInteger)offset
      destinationBytesPerRow:(NSUInteger)row_bytes
    destinationBytesPerImage:(NSUInteger)image_bytes
                     options:(NSUInteger)options {
    [self copy:(struct bragi_copy){in_texture(from, slice, level, origin), in_buffer(to, offset, row_bytes, image_bytes),
                                   .size = {size.width, size.height, size.depth}, .options = options}];
}
- (void)copyFromTexture:(id<MTLTexture>)from
            sourceSlice:(NSUInteger)from_slice
            sourceLevel:(NSUInteger)from_level
           sourceOrigin:(MTLOrigin)from_origin
             sourceSize:(MTLSize)size
              toTexture:(id<MTLTexture>)to
       destinationSlice:(NSUInteger)to_slice
       destinationLevel:(NSUInteger)to_level
      destinationOrigin:(MTLOrigin)to_origin {
    if (!size.width) return;
    [self copy:(struct bragi_copy){in_texture(from, from_slice, from_level, from_origin), in_texture(to, to_slice, to_level, to_origin),
                                   .size = {size.width, size.height, size.depth}}];
}
- (void)copyFromTexture:(id<MTLTexture>)from
            sourceSlice:(NSUInteger)from_slice
            sourceLevel:(NSUInteger)from_level
              toTexture:(id<MTLTexture>)to
       destinationSlice:(NSUInteger)to_slice
       destinationLevel:(NSUInteger)to_level
             sliceCount:(NSUInteger)slices
             levelCount:(NSUInteger)levels {
    if (!slices) return;
    MTLOrigin start = {0, 0, 0};
    [self copy:(struct bragi_copy){in_texture(from, from_slice, from_level, start), in_texture(to, to_slice, to_level, start),
                                   .slices = slices, .levels = levels}];
}
- (void)copyFromTexture:(id<MTLTexture>)from toTexture:(id<MTLTexture>)to {
    MTLOrigin start = {0, 0, 0};
    [self copy:(struct bragi_copy){in_texture(from, 0, 0, start), in_texture(to, 0, 0, start), .slices = 0}];
}
- (void)fillBuffer:(id<MTLBuffer>)buffer range:(NSRange)range value:(uint8_t)value {
    HOST(bragi_fill, host, host_of(buffer), range.location, range.length, value);
}
- (void)generateMipmapsForTexture:(id<MTLTexture>)texture {
    HOST(bragi_mipmaps, host, host_of(texture));
}
- (void)synchronizeResource:(id<MTLResource>)resource {
    HOST(bragi_synchronize, host, host_of(resource));
}
- (void)synchronizeTexture:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level {
    HOST(bragi_synchronize, host, host_of(texture));
}
// Hints without an effect on what a program sees.
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)texture {
}
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level {
}
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)texture {
}
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level {
}
@end
