// Idunn's Metal without a window: computing, drawing into a texture, sampling,
// copies, handlers and errors. The arguments are compiled shader libraries from
// the tests in External/indium: basic-compute/add, triangle/AAPLShaders and
// texturing/shaders. Returns 42, 77 if there is no software Vulkan driver, or 1
// after printing the line of the check that failed.
#include "../Source/Frameworks/Bragi/Metal.h"

id dispatch_data_create(const void *bytes, size_t size, id queue, void (^destructor)(void)) __attribute__((ns_returns_retained));
int printf(const char *pattern, ...);
void *mmap(void *address, size_t size, int protection, int flags, int fd, long offset);
int munmap(void *address, size_t size);
int usleep(unsigned microseconds);

#define CHECK(...)                                                                                                     \
    do {                                                                                                               \
        if (!(__VA_ARGS__)) {                                                                                          \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                                           \
            return NO;                                                                                                 \
        }                                                                                                              \
    } while (0)

enum { SIZE = 64, ROW = 4 * SIZE };

static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static BOOL is_ios;
unsigned dyld_get_active_platform(void);

static BOOL is_color(const unsigned char *pixel, int red, int green, int blue, int alpha) {
    const int wanted[] = {red, green, blue, alpha};
    for (int i = 0; i < 4; i++) {
        int difference = pixel[i] - wanted[i];
        if (difference < -2 || difference > 2) {
            printf("got %d %d %d %d, not %d %d %d %d\n", pixel[0], pixel[1], pixel[2], pixel[3], red, green, blue, alpha);
            return NO;
        }
    }
    return YES;
}

static BOOL check_device(void) {
    CHECK(device.name.length && device.registryID && MTLCreateSystemDefaultDevice() == device);
    CHECK([MTLCopyAllDevices() containsObject:device]);
    CHECK(device.maxBufferLength >= 1 << 27 && device.recommendedMaxWorkingSetSize && device.maxThreadgroupMemoryLength >= 16384);
    MTLSize threads = device.maxThreadsPerThreadgroup;
    CHECK(threads.width >= 128 && threads.height >= 128 && threads.depth >= 64);
    // Apple's Metal Feature Set Tables: tile shaders, which are not here, begin with family 4.
    CHECK([device supportsFamily:MTLGPUFamilyMac2] == !is_ios && [device supportsFamily:MTLGPUFamilyApple3] == is_ios);
    CHECK(![device supportsFamily:1004] && [device supportsFamily:MTLGPUFamilyCommon1]);
    CHECK([device supportsFeatureSet:4] == is_ios && ![device supportsFeatureSet:11]);
    CHECK([device supportsFeatureSet:MTLFeatureSet_macOS_GPUFamily1_v1] == !is_ios);
    CHECK([MTLTextureDescriptor new].storageMode == (is_ios ? MTLStorageModeShared : MTLStorageModeManaged));
    CHECK([device supportsTextureSampleCount:1] && [device supportsTextureSampleCount:4] && ![device supportsTextureSampleCount:3]);
    return YES;
}

static BOOL check_errors(NSString *shaders) {
    NSError *error = nil;
    CHECK(![device newLibraryWithFile:@"/nowhere.metallib" error:&error] && error.code == MTLLibraryErrorFileNotFound);
    CHECK([error.domain isEqualToString:MTLLibraryErrorDomain] && error.localizedDescription.length);
    error = nil;
    CHECK(![device newLibraryWithData:[@"no shaders" dataUsingEncoding:NSUTF8StringEncoding] error:&error] && error);
    error = nil;
    CHECK(![device newLibraryWithSource:@"kernel float a() {}" options:nil error:&error] && error.code == MTLLibraryErrorCompileFailure);
    error = nil;
    id<MTLLibrary> library = [device newLibraryWithFile:shaders error:&error];
    CHECK(library && !error && library.functionNames.count == 1);
    NSData *file = [[NSFileManager defaultManager] contentsAtPath:shaders];
    library = [device newLibraryWithData:dispatch_data_create(file.bytes, file.length, nil, nil) error:&error];
    CHECK(library && !error && library.functionNames.count == 1);
    CHECK(![library newFunctionWithName:@"missing"]);
    CHECK(![device newBufferWithLength:0 options:0]);
    // A pipeline needs a vertex function.
    CHECK(![device newRenderPipelineStateWithDescriptor:[MTLRenderPipelineDescriptor new] error:&error] && error.localizedDescription.length);
    return YES;
}

static BOOL check_compute(NSString *shaders) {
    enum { COUNT = 100000 };
    id<MTLFunction> function = [[device newLibraryWithFile:shaders error:NULL] newFunctionWithName:@"add_arrays"];
    CHECK(function.functionType == 3 && [function.name isEqualToString:@"add_arrays"]);
    NSError *error = nil;
    id<MTLComputePipelineState> state = [device newComputePipelineStateWithFunction:function error:&error];
    CHECK(state && !error && state.maxTotalThreadsPerThreadgroup && state.threadExecutionWidth);

    id<MTLBuffer> left = [device newBufferWithLength:COUNT * 4 options:MTLResourceStorageModeShared];
    id<MTLBuffer> result = [device newBufferWithLength:COUNT * 4 options:MTLResourceStorageModeManaged];
    float *numbers = left.contents, *sums = result.contents;
    CHECK(left.length == COUNT * 4 && !numbers[0] && !numbers[COUNT - 1]);
    for (int i = 0; i < COUNT; i++) numbers[i] = i;
    float half[4] = {0.5, 0.5, 0.5, 0.5};
    id<MTLBuffer> right = [device newBufferWithBytes:numbers length:COUNT * 4 options:MTLResourceStorageModePrivate];
    CHECK(right && !right.contents && right.storageMode == MTLStorageModePrivate);

    __block int order = 0, scheduled = 0, completed = 0;
    id<MTLCommandBuffer> commands = [queue commandBuffer];
    CHECK(commands.status == MTLCommandBufferStatusNotEnqueued && commands.commandQueue == queue);
    [commands addScheduledHandler:^(id<MTLCommandBuffer> buffer) { scheduled = ++order; }];
    [commands addCompletedHandler:^(id<MTLCommandBuffer> buffer) {
        usleep(20000);
        if (buffer.status == MTLCommandBufferStatusCompleted && sums[COUNT - 1] == 2 * (COUNT - 1)) completed = ++order;
    }];
    id<MTLComputeCommandEncoder> encoder = [commands computeCommandEncoder];
    [encoder setComputePipelineState:state];
    [encoder setBuffers:(id<MTLBuffer>[]){left, right} offsets:(NSUInteger[]){0, 0} withRange:NSMakeRange(0, 2)];
    [encoder setBuffer:result offset:0 atIndex:2];
    // The last group is not full.
    [encoder dispatchThreads:(MTLSize){COUNT, 1, 1} threadsPerThreadgroup:(MTLSize){64, 1, 1}];
    [encoder endEncoding];
    [commands commit];
    [commands waitUntilCompleted];
    CHECK(commands.status == MTLCommandBufferStatusCompleted && !commands.error);
    CHECK(scheduled == 1 && completed == 2);
    for (int i = 0; i < COUNT; i++) CHECK(sums[i] == 2.0f * i);

    // Small numbers without a buffer, and an offset.
    commands = [queue commandBuffer];
    encoder = [commands computeCommandEncoder];
    [encoder setComputePipelineState:state];
    [encoder setBuffer:left offset:400 atIndex:0];
    [encoder setBytes:half length:sizeof half atIndex:1];
    [encoder setBuffer:result offset:0 atIndex:2];
    [encoder dispatchThreadgroups:(MTLSize){1, 1, 1} threadsPerThreadgroup:(MTLSize){4, 1, 1}];
    [encoder endEncoding];
    [commands commit];
    [commands waitUntilCompleted];
    CHECK(sums[0] == 100.5 && sums[3] == 103.5 && sums[4] == 8);
    return YES;
}

static BOOL check_memory(void) {
    // The program's own memory, which it gets back.
    enum { PAGES = 1 << 16 };
    unsigned char *memory = mmap(NULL, PAGES, 3, 0x1002, -1, 0);
    memory[5] = 7;
    __block void *returned = NULL;
    @autoreleasepool {
        id<MTLBuffer> buffer = [device newBufferWithBytesNoCopy:memory
                                                         length:PAGES
                                                        options:MTLResourceStorageModeShared
                                                    deallocator:^(void *bytes, NSUInteger length) {
                                                        if (length == PAGES) returned = bytes;
                                                    }];
        CHECK(buffer.contents == memory);
        id<MTLCommandBuffer> commands = [queue commandBuffer];
        id<MTLBlitCommandEncoder> encoder = [commands blitCommandEncoder];
        [encoder copyFromBuffer:buffer sourceOffset:4 toBuffer:buffer destinationOffset:32 size:4];
        [encoder fillBuffer:buffer range:NSMakeRange(64, 16) value:0xab];
        [encoder endEncoding];
        [commands commit];
        [commands waitUntilCompleted];
        CHECK(memory[33] == 7 && memory[63] == 0 && memory[64] == 0xab && memory[79] == 0xab && memory[80] == 0);
    }
    // It comes back when a later call finds that the GPU is done with it.
    for (int i = 0; i < 1000 && !returned; i++) {
        usleep(1000);
        (void)[queue commandBuffer];
    }
    CHECK(returned == memory && !munmap(memory, PAGES));
    return YES;
}

// Fills `first` with 7, copies it to `second` and that to memory that we see.
static BOOL copies(id<MTLBuffer> first, id<MTLBuffer> second) {
    id<MTLBuffer> result = [device newBufferWithLength:first.length options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> commands = [queue commandBuffer];
    id<MTLBlitCommandEncoder> encoder = [commands blitCommandEncoder];
    [encoder fillBuffer:first range:NSMakeRange(0, first.length) value:7];
    [encoder copyFromBuffer:first sourceOffset:0 toBuffer:second destinationOffset:0 size:first.length];
    [encoder copyFromBuffer:second sourceOffset:0 toBuffer:result destinationOffset:0 size:first.length];
    [encoder endEncoding];
    [commands commit];
    [commands waitUntilCompleted];
    const unsigned char *bytes = result.contents;
    return bytes[0] == 7 && bytes[first.length - 1] == 7;
}

static BOOL check_heap(NSUInteger storage) {
    enum { LENGTH = 5000, WHOLE = 1 << 20 };
    NSUInteger options = storage << 4;
    MTLSizeAndAlign needs = [device heapBufferSizeAndAlignWithLength:LENGTH options:options];
    CHECK(needs.size >= LENGTH && needs.align && !(needs.align & (needs.align - 1)));
    MTLHeapDescriptor *descriptor = [MTLHeapDescriptor new];
    CHECK(descriptor.storageMode == MTLStorageModePrivate && !descriptor.size && descriptor.type == MTLHeapTypeAutomatic);
    CHECK(![device newHeapWithDescriptor:descriptor]);
    descriptor.size = WHOLE;
    descriptor.storageMode = storage;
    id<MTLHeap> heap = [device newHeapWithDescriptor:descriptor];
    CHECK(heap.size >= WHOLE && heap.storageMode == storage && heap.hazardTrackingMode == 1 && heap.usedSize == 0);
    @autoreleasepool {
        id<MTLBuffer> first = [heap newBufferWithLength:LENGTH options:options], second = [heap newBufferWithLength:LENGTH options:options];
        CHECK(first.heap == heap && second.length == LENGTH && heap.usedSize == 2 * needs.size && copies(first, second));
        CHECK((first.contents != NULL) == (storage == MTLStorageModeShared));
        // Too much, the wrong storage, and a place that only the other kind of heap lets us choose.
        CHECK(![heap newBufferWithLength:2 * WHOLE options:options] && ![heap newBufferWithLength:LENGTH options:MTLResourceStorageModeManaged]);
        CHECK(![heap newBufferWithLength:LENGTH options:options offset:0] && heap.usedSize == 2 * needs.size);
        CHECK(!first.aliasable);
        [first makeAliasable];
        [first makeAliasable];
        CHECK(first.aliasable && heap.usedSize == needs.size);
        MTLTextureDescriptor *picture = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:SIZE height:SIZE mipmapped:NO];
        picture.storageMode = storage;
        id<MTLTexture> texture = [heap newTextureWithDescriptor:picture];
        CHECK(texture.heap == heap && heap.usedSize == needs.size + [device heapTextureSizeAndAlignWithDescriptor:picture].size);
    }
    CHECK(heap.usedSize == 0 && [heap maxAvailableSizeWithAlignment:needs.align] == heap.size);

    descriptor.type = MTLHeapTypePlacement;
    heap = [device newHeapWithDescriptor:descriptor];
    CHECK(heap.type == MTLHeapTypePlacement && [heap maxAvailableSizeWithAlignment:needs.align] == 0);
    id<MTLBuffer> first = [heap newBufferWithLength:LENGTH options:options offset:0];
    id<MTLBuffer> second = [heap newBufferWithLength:LENGTH options:options offset:needs.size];
    id<MTLBuffer> over = [heap newBufferWithLength:LENGTH options:options offset:0];
    CHECK(first && second.heapOffset == needs.size && copies(first, second) && copies(first, over));
    CHECK(![heap newBufferWithLength:LENGTH options:options offset:1] && ![heap newBufferWithLength:LENGTH options:options offset:heap.size]);
    CHECK(![heap newBufferWithLength:LENGTH options:options offset:-1ul] && ![heap newBufferWithLength:LENGTH options:options]);
    if (storage == MTLStorageModeShared) {
        ((unsigned char *)over.contents)[9] = 42;
        CHECK(((unsigned char *)first.contents)[9] == 42); // the same memory
        // A buffer keeps the heap's memory.
        heap = nil;
        first = second = nil;
        CHECK(((unsigned char *)over.contents)[9] == 42);
    }
    return YES;
}
static BOOL check_heaps(void) {
    CHECK(check_heap(MTLStorageModePrivate));
    // Apple: a Mac has shared heaps only with one of Apple's GPUs.
    MTLHeapDescriptor *descriptor = [MTLHeapDescriptor new];
    descriptor.size = 1 << 16;
    descriptor.storageMode = MTLStorageModeShared;
    CHECK(([device newHeapWithDescriptor:descriptor] != nil) == is_ios);
    return !is_ios || check_heap(MTLStorageModeShared);
}

static id<MTLTexture> make_target(NSUInteger format, NSUInteger storage) __attribute__((ns_returns_retained)) {
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:SIZE height:SIZE mipmapped:NO];
    descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    descriptor.storageMode = storage;
    return [device newTextureWithDescriptor:descriptor];
}

static BOOL check_triangle(NSString *shaders) {
    id<MTLLibrary> library = [device newLibraryWithFile:shaders error:NULL];
    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    descriptor.vertexFunction = [library newFunctionWithName:@"vertexShader"];
    descriptor.fragmentFunction = [library newFunctionWithName:@"fragmentShader"];
    descriptor.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    NSError *error = nil;
    id<MTLRenderPipelineState> state = [device newRenderPipelineStateWithDescriptor:descriptor error:&error];
    CHECK(state && !error);
    // Half of what is there and half of the new color. The alpha value is only
    // the new one, because its factors stay one and zero.
    MTLRenderPipelineColorAttachmentDescriptor *color = descriptor.colorAttachments[0];
    color.blendingEnabled = YES;
    color.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
    color.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    __block id<MTLRenderPipelineState> blending = nil;
    [device newRenderPipelineStateWithDescriptor:descriptor
                               completionHandler:^(id<MTLRenderPipelineState> made, NSError *problem) { blending = made; }];
    for (int i = 0; i < 5000 && !blending; i++) usleep(1000);
    CHECK(blending);

    // A right angle at the top left, where y goes up.
    static const struct {
        float position[2];
        float color[4] __attribute__((aligned(16)));
    } corners[] = {{{-32, 32}, {1, 0, 0, 1}}, {{32, 32}, {0, 1, 0, 1}}, {{-32, -32}, {0, 0, 1, 1}}},
      flat[] = {{{-32, 32}, {1, 1, 1, 0.5}}, {{32, 32}, {1, 1, 1, 0.5}}, {{-32, -32}, {1, 1, 1, 0.5}}};
    const uint32_t size[] = {SIZE, SIZE};
    id<MTLTexture> target = make_target(MTLPixelFormatRGBA8Unorm, MTLStorageModeManaged);
    CHECK(target.width == SIZE && target.pixelFormat == MTLPixelFormatRGBA8Unorm && target.storageMode == MTLStorageModeManaged);
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = target;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].clearColor = (MTLClearColor){0, 0.5, 1, 1};

    id<MTLCommandBuffer> commands = [queue commandBuffer];
    id<MTLRenderCommandEncoder> encoder = [commands renderCommandEncoderWithDescriptor:pass];
    [encoder setViewport:(MTLViewport){0, 0, SIZE, SIZE, 0, 1}];
    [encoder setRenderPipelineState:state];
    [encoder setVertexBytes:corners length:sizeof corners atIndex:0];
    [encoder setVertexBytes:size length:sizeof size atIndex:1];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    // Only the first rows get the second triangle.
    [encoder setScissorRect:(MTLScissorRect){0, 0, SIZE, 8}];
    [encoder setRenderPipelineState:blending];
    [encoder setVertexBytes:flat length:sizeof flat atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [encoder endEncoding];
    id<MTLBlitCommandEncoder> blit = [commands blitCommandEncoder];
    [blit synchronizeResource:target];
    [blit endEncoding];
    [commands commit];
    [commands waitUntilCompleted];

    static unsigned char pixels[SIZE][SIZE][4];
    [target getBytes:pixels bytesPerRow:ROW fromRegion:(MTLRegion){{0, 0, 0}, {SIZE, SIZE, 1}} mipmapLevel:0];
    // The center of pixel (x, y) is this far from the first corner.
#define PART(n) (((n) + 0.5) / SIZE)
#define RED(x, y) (int)(255 * (1 - PART(x) - PART(y)) + 0.5)
    CHECK(is_color(pixels[20][10], RED(10, 20), (int)(255 * PART(10) + 0.5), (int)(255 * PART(20) + 0.5), 255));
    CHECK(is_color(pixels[60][1], RED(1, 60), (int)(255 * PART(1) + 0.5), (int)(255 * PART(60) + 0.5), 255));
    CHECK(is_color(pixels[63][63], 0, 128, 255, 255) && is_color(pixels[40][40], 0, 128, 255, 255));
    CHECK(is_color(pixels[4][9], (RED(9, 4) + 255) / 2, (int)(255 * PART(9) + 255) / 2, (int)(255 * PART(4) + 255) / 2, 128));
    CHECK(is_color(pixels[8][9], RED(9, 8), (int)(255 * PART(9) + 0.5), (int)(255 * PART(8) + 0.5), 255));

    // Nothing, and a part of it, into memory with longer rows.
    [target getBytes:pixels bytesPerRow:ROW fromRegion:(MTLRegion){{0, 0, 0}, {0, 0, 1}} mipmapLevel:0];
    unsigned char part[2 * 32];
    [target getBytes:part bytesPerRow:32 fromRegion:(MTLRegion){{10, 20, 0}, {3, 2, 1}} mipmapLevel:0];
    for (int row = 0; row < 2; row++) CHECK(!__builtin_memcmp(part + 32 * row, pixels[20 + row][10], 12));
    return YES;
}

static BOOL check_texture(NSString *shaders) {
    id<MTLLibrary> library = [device newLibraryWithFile:shaders error:NULL];
    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    descriptor.vertexFunction = [library newFunctionWithName:@"vertex_project"];
    descriptor.fragmentFunction = [library newFunctionWithName:@"fragment_texture"];
    descriptor.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    descriptor.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
    id<MTLRenderPipelineState> state = [device newRenderPipelineStateWithDescriptor:descriptor error:NULL];
    CHECK(state);

    // Four colors, and a second level that the GPU makes from them.
    MTLTextureDescriptor *small = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:2 height:2 mipmapped:YES];
    CHECK(small.mipmapLevelCount == 2 && small.usage == MTLTextureUsageShaderRead);
    id<MTLTexture> texture = [device newTextureWithDescriptor:small];
    static const unsigned char colors[2][2][4] = {{{200, 0, 0, 255}, {0, 200, 0, 255}}, {{0, 0, 200, 255}, {100, 100, 100, 255}}};
    [texture replaceRegion:(MTLRegion){{0, 0, 0}, {2, 2, 1}} mipmapLevel:0 withBytes:colors bytesPerRow:8];

    // Two squares behind each other. The nearer one is drawn first and covers
    // the left half.
    struct vertex {
        float position[4], normal[4], place[2];
    } corners[8];
    const float light[] = {0.13, 0.72, 0.68};
    for (int i = 0; i < 8; i++) {
        float x = i & 1, y = i >> 1 & 1, is_far = i >> 2;
        corners[i] = (struct vertex){
            {is_far ? 2 * x - 1 : x - 1, 1 - 2 * y, is_far ? 0.75 : 0.25, 1}, {light[0], light[1], light[2], 0}, {is_far ? 0.75 : 0.25, is_far ? 0.75 : 0.25}};
    }
    static const uint16_t order[] = {0, 1, 2, 2, 1, 3};
    // The light comes from the front and the eye is far to the side, so a
    // color only gets the ambient part on top of its own.
    struct {
        float projection[4][4], view[4][4], normal[3][4];
    } uniforms = {{{1}, {0, 1}, {0, 0, 1}, {0, 0, 0, 1}}, {{0}, {0}, {0}, {-1}}, {{1}, {0, 1}, {0, 0, 1}}};
    id<MTLBuffer> vertices = [device newBufferWithBytes:corners length:sizeof corners options:0];
    id<MTLBuffer> indices = [device newBufferWithBytes:order length:sizeof order options:0];
    MTLDepthStencilDescriptor *depth = [MTLDepthStencilDescriptor new];
    depth.depthCompareFunction = MTLCompareFunctionLess;
    depth.depthWriteEnabled = YES;
    id<MTLTexture> target = make_target(MTLPixelFormatBGRA8Unorm, MTLStorageModePrivate);
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = target;
    pass.depthAttachment.texture = make_target(MTLPixelFormatDepth32Float, MTLStorageModePrivate);

    id<MTLCommandBuffer> commands = [queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [commands blitCommandEncoder];
    [blit generateMipmapsForTexture:texture];
    [blit synchronizeResource:texture];
    [blit endEncoding];
    id<MTLRenderCommandEncoder> encoder = [commands renderCommandEncoderWithDescriptor:pass];
    [encoder setRenderPipelineState:state];
    [encoder setDepthStencilState:[device newDepthStencilStateWithDescriptor:depth]];
    [encoder setVertexBuffer:vertices offset:0 atIndex:0];
    [encoder setVertexBytes:&uniforms length:sizeof uniforms atIndex:1];
    [encoder setFragmentBytes:&uniforms length:sizeof uniforms atIndex:0];
    [encoder setFragmentTexture:texture atIndex:0];
    [encoder setFragmentSamplerState:[device newSamplerStateWithDescriptor:[MTLSamplerDescriptor new]] atIndex:0];
    for (int base = 0; base < 8; base += 4) {
        [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle
                            indexCount:6
                             indexType:MTLIndexTypeUInt16
                           indexBuffer:indices
                     indexBufferOffset:0
                         instanceCount:1
                            baseVertex:base
                          baseInstance:0];
    }
    [encoder endEncoding];
    // Private textures are read through a buffer.
    id<MTLBuffer> copy = [device newBufferWithLength:SIZE * ROW options:0];
    blit = [commands blitCommandEncoder];
    [blit copyFromTexture:target
                     sourceSlice:0
                     sourceLevel:0
                    sourceOrigin:(MTLOrigin){0, 0, 0}
                      sourceSize:(MTLSize){SIZE, SIZE, 1}
                        toBuffer:copy
               destinationOffset:0
          destinationBytesPerRow:ROW
        destinationBytesPerImage:SIZE * ROW];
    [blit endEncoding];
    [commands commit];
    [commands waitUntilCompleted];

    const unsigned char(*pixels)[SIZE][4] = copy.contents;
    // Blue comes first in this format. 1.049 is the light.
    CHECK(is_color(pixels[30][5], 0, 0, 210, 255) && is_color(pixels[30][31], 0, 0, 210, 255));
    CHECK(is_color(pixels[30][32], 105, 105, 105, 255) && is_color(pixels[63][63], 105, 105, 105, 255));
    unsigned char average[4];
    [texture getBytes:average bytesPerRow:4 fromRegion:(MTLRegion){{0, 0, 0}, {1, 1, 1}} mipmapLevel:1];
    CHECK(is_color(average, 75, 75, 75, 255));
    id<MTLTexture> view = [texture newTextureViewWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                     textureType:MTLTextureType2D
                                                          levels:NSMakeRange(1, 1)
                                                          slices:NSMakeRange(0, 1)];
    CHECK(view.parentTexture == texture && view.width == 1 && view.parentRelativeLevel == 1);
    return YES;
}

// ---- Source ----

static BOOL fails(NSString *source, NSString *message) {
    NSError *error = nil;
    id<MTLLibrary> library = [device newLibraryWithSource:source options:nil error:&error];
    if (!library && error.code == MTLLibraryErrorCompileFailure && [error.localizedDescription isEqualToString:message]) return YES;
    printf("instead of %s: %s\n", message.UTF8String, error.localizedDescription.UTF8String);
    return NO;
}
static BOOL check_source_errors(void) {
    CHECK(fails(@"fragment float4 a() {\n  return b;\n}", @"program_source:2:10: error: use of undeclared identifier 'b'"));
    CHECK(fails(@"fragment float4 a() { return float3(1); }", @"program_source:1:30: error: cannot convert 'float3' to 'float4'"));
    CHECK(fails(@"fragment float4 a() { return 1.0; ", @"program_source:1:35: error: expected '}'"));
    CHECK(fails(@"fragment float4 a() { }", @"program_source:1:17: error: control reaches the end of a function with a result"));
    CHECK(fails(@"float a(float x) { return a(x); } fragment float4 b() { return a(1.0); }", @"program_source:1:27: error: recursion is not allowed: 'a'"));
    CHECK(fails(@"struct A { float4 a; float4 b [[color(1)]]; }; fragment A c() { return {}; }", @"program_source:1:19: error: 'a' needs an attribute"));
    CHECK(fails(@"[[patch(quad, 4)]] vertex float4 a() { return 0.0; }", @"program_source:1:3: error: the attribute 'patch' is not supported here by Idunn"));
    CHECK(fails(@"kernel float a() { return 1.0; }", @"program_source:1:14: error: a compute function must return 'void'"));
    CHECK(fails(@"kernel void a(constant float *b [[buffer(0)]]) { b[0] = 1.0; }", @"program_source:1:55: error: cannot assign to a constant"));
    CHECK(fails(@"kernel void a(const device float *b [[buffer(0)]]) { device float *c = b; }",
                @"program_source:1:72: error: 'float *' leads to memory that cannot be written"));
    CHECK(fails(@"fragment float4 a(device float *b [[buffer(0)]]) { b[0] = 1.0; return 0.0; }",
                @"program_source:1:57: error: only compute functions can write to buffers in Idunn"));
    CHECK(fails(@"kernel void a() { threadgroup float b; }", @"program_source:1:37: error: threadgroup memory is not supported by Idunn"));
    CHECK(fails(@"kernel void a(float2 b [[thread_position_in_grid]]) {}", @"program_source:1:22: error: 'b' cannot be 'float2'"));
    // Far too deep, which must not use up the host's stack.
    NSMutableString *deep = [NSMutableString stringWithString:@"fragment float4 a() { return "];
    for (int i = 0; i < 100000; i++) [deep appendString:@"("];
    NSError *error = nil;
    CHECK(![device newLibraryWithSource:deep options:nil error:&error] && [error.localizedDescription containsString:@"nested too deeply"]);
    // Neither may a few lines use up its memory or time.
    CHECK(fails(@"struct A { float4 a[65536]; }; struct B { A b[65536]; };\nfragment float4 c(constant B &b) { B d = b; return d.b[0].a[0]; }",
                @"program_source:2:17: error: the function is too large for Idunn"));
    NSMutableString *macros = [NSMutableString stringWithString:@"#define A0 1.0 +\n"];
    for (int i = 1; i < 40; i++) [macros appendFormat:@"#define A%d A%d A%d\n", i, i - 1, i - 1];
    [macros appendString:@"fragment float4 a() { return A39 1.0; }"];
    CHECK(![device newLibraryWithSource:macros options:nil error:&error] && [error.localizedDescription containsString:@"too long after its macros"]);
    // A zero counts as a space.
    CHECK([device newLibraryWithSource:@"struct A { float a; };\0\n\0" options:nil error:&error]);
    // No functions at all is not a mistake.
    CHECK([device newLibraryWithSource:@"struct A { float a; };" options:nil error:&error].functionNames.count == 0);
    return YES;
}

struct numbers {
    float one, skipped[3];
    float wide[4], after, packed[3];
    unsigned short halves[2];
    unsigned char bytes[4];
    short minus;
    BOOL yes;
    __attribute__((aligned(16))) float square[4];
    float rows[4][4];
    int counts[2];
    unsigned big;
};
_Static_assert(__builtin_offsetof(struct numbers, square) == 64 && __builtin_offsetof(struct numbers, big) == 152, "as in Source.metal");

struct written {
    __attribute__((aligned(16))) float wide[4];
    float after;
    unsigned short halves[2];
    unsigned char bytes[4];
    __attribute__((aligned(8))) int pair[2];
    float packed[3];
    short minus;
    BOOL yes;
    __attribute__((aligned(8))) float square[4];
    __attribute__((aligned(8))) float first;
    __attribute__((aligned(8))) int second[2];
};
_Static_assert(__builtin_offsetof(struct written, square) == 56 && sizeof(struct written) == 96, "as in Source.metal");
struct place {
    unsigned grid[2], inside[2], index, unused, group[2], threads[2], all_threads[2];
    unsigned short groups[4];
    unsigned asked[2];
};

static id<MTLComputePipelineState> compute_state(id<MTLLibrary> library, NSString *name) {
    NSError *error = nil;
    id<MTLFunction> function = [library newFunctionWithName:name];
    id<MTLComputePipelineState> state = function.functionType == 3 ? [device newComputePipelineStateWithFunction:function error:&error] : nil;
    if (!state) printf("%s: %s\n", name.UTF8String, error.localizedDescription.UTF8String);
    return state;
}

static BOOL check_source_compute(id<MTLLibrary> library, const struct numbers *numbers) {
    enum { COUNT = 100, EMPTY = 0xaaaaaaaa };
    id<MTLComputePipelineState> write_numbers = compute_state(library, @"write_numbers"), write_places = compute_state(library, @"write_places"),
                                write_pictures = compute_state(library, @"write_pictures");
    CHECK(write_numbers && write_places && write_pictures && write_numbers.maxTotalThreadsPerThreadgroup == 16);

    id<MTLBuffer> all = [device newBufferWithLength:(COUNT + 1) * sizeof(struct written) options:MTLResourceStorageModeShared];
    id<MTLBuffer> counts = [device newBufferWithLength:(COUNT + 2) * 4 options:MTLResourceStorageModeShared];
    id<MTLBuffer> places = [device newBufferWithLength:4 * 16 * sizeof(struct place) options:MTLResourceStorageModeShared];
    struct written *written = all.contents;
    unsigned *sums = counts.contents;
    memset(written, 0xaa, all.length);
    memset(places.contents, 0xaa, places.length);
    for (int i = 0; i <= COUNT; i++) {
        written[i].pair[0] = i;
        written[i].pair[1] = -i;
        written[i].minus = i;
    }

    static const unsigned char colors[2][4][4] = {{{255, 0, 0, 255}, {0, 255, 0, 128}, {0, 0, 255, 0}, {55, 0, 127, 55}}, {{1, 2, 3, 4}, {128, 64, 32, 16}, {255, 255, 255, 255}, {0, 0, 0, 0}}};
    static const unsigned offset[2] = {2, 1}, before[2][4] = {{1, 2, 3, 4}, {5, 6, 7, 8}};
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:6 height:3 mipmapped:NO];
    descriptor.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    descriptor.storageMode = MTLStorageModeShared;
    id<MTLTexture> plain = [device newTextureWithDescriptor:descriptor];
    descriptor.width = 4;
    descriptor.height = 2;
    descriptor.pixelFormat = MTLPixelFormatRGBA8Unorm_sRGB;
    id<MTLTexture> encoded = [device newTextureWithDescriptor:descriptor];
    descriptor.pixelFormat = MTLPixelFormatR32Uint;
    id<MTLTexture> numbered = [device newTextureWithDescriptor:descriptor];
    [numbered replaceRegion:(MTLRegion){{0, 0, 0}, {4, 2, 1}} mipmapLevel:0 withBytes:before bytesPerRow:16];
    descriptor.pixelFormat = MTLPixelFormatRGBA8Unorm;
    descriptor.textureType = MTLTextureType2DArray;
    descriptor.arrayLength = 2;
    id<MTLTexture> layers = [device newTextureWithDescriptor:descriptor];
    descriptor.textureType = MTLTextureType3D;
    descriptor.arrayLength = 1;
    descriptor.depth = 2;
    id<MTLTexture> volume = [device newTextureWithDescriptor:descriptor];

    id<MTLCommandBuffer> commands = [queue commandBuffer];
    id<MTLComputeCommandEncoder> encoder = [commands computeCommandEncoder];
    [encoder setComputePipelineState:write_numbers];
    [encoder setBuffer:all offset:0 atIndex:0];
    [encoder setBytes:numbers length:sizeof *numbers atIndex:1];
    [encoder setBuffer:counts offset:0 atIndex:2];
    // Neither here nor below are the last groups full.
    [encoder dispatchThreads:(MTLSize){COUNT, 1, 1} threadsPerThreadgroup:(MTLSize){16, 1, 1}];
    [encoder setComputePipelineState:write_places];
    [encoder setBuffer:places offset:0 atIndex:0];
    [encoder dispatchThreads:(MTLSize){10, 3, 1} threadsPerThreadgroup:(MTLSize){4, 2, 1}];
    [encoder setComputePipelineState:write_pictures];
    [encoder setBytes:offset length:sizeof offset atIndex:0];
    [encoder setBytes:colors length:sizeof colors atIndex:1];
    [encoder setTexture:plain atIndex:0];
    [encoder setTexture:encoded atIndex:1];
    [encoder setTexture:volume atIndex:2];
    [encoder setTexture:layers atIndex:3];
    [encoder setTexture:numbered atIndex:4];
    [encoder dispatchThreadgroups:(MTLSize){2, 1, 1} threadsPerThreadgroup:(MTLSize){2, 2, 1}];
    [encoder endEncoding];
    [commands commit];
    [commands waitUntilCompleted];

    for (int i = 0; i < COUNT; i++) {
        const struct written *own = &written[i];
        const unsigned *raw = (const unsigned *)own;
        CHECK(own->wide[0] == i + 1 && own->wide[2] == 3 * (i + 1) && raw[3] == EMPTY && raw[4] == EMPTY);
        CHECK(own->halves[0] == 0xaaaa && own->halves[1] == 0xc000);
        CHECK(own->bytes[0] == 0xaa && own->bytes[1] == numbers->bytes[i % 4] && own->bytes[2] == 0xaa && own->bytes[3] == 0xaa);
        CHECK(own->pair[0] == -i && own->pair[1] == i && own->packed[0] == 5 && own->packed[2] == 7);
        CHECK(own->minus == i - 5 && own->yes == 1 && ((const unsigned char *)own)[55] == 0xaa);
        CHECK(!memcmp(own->square, numbers->square, 16) && own->first == 4 && own->second[0] == -7 && own->second[1] == i);
        CHECK(sums[i + 1] == i);
    }
    CHECK(written[COUNT].pair[0] == COUNT && written[COUNT].minus == COUNT && !sums[0] && !sums[COUNT + 1]);

    const struct place *place = places.contents;
    for (unsigned y = 0; y < 4; y++) {
        for (unsigned x = 0; x < 16; x++, place++) {
            if (x >= 10 || y >= 3) {
                CHECK(place->grid[0] == EMPTY && place->asked[1] == EMPTY);
                continue;
            }
            CHECK(place->grid[0] == x && place->grid[1] == y && place->inside[0] == x % 4 && place->inside[1] == y % 2);
            CHECK(place->group[0] == x / 4 && place->group[1] == y / 2 && place->asked[0] == 4 && place->asked[1] == 2);
            CHECK(place->threads[0] == (x < 8 ? 4 : 2) && place->threads[1] == (y < 2 ? 2 : 1));
            CHECK(place->all_threads[0] == 10 && place->all_threads[1] == 3 && place->groups[0] == 3 && place->groups[1] == 2 && place->groups[2] == 1);
            // The specification does not say how a group that is cut counts.
            if (x < 8 && y < 2) CHECK(place->index == y % 2 * 4 + x % 4);
        }
    }

    unsigned char pixels[3][6][4], small[2][4][4];
    unsigned after[2][4];
    [plain getBytes:pixels bytesPerRow:24 fromRegion:(MTLRegion){{0, 0, 0}, {6, 3, 1}} mipmapLevel:0];
    for (int y = 0; y < 2; y++) CHECK(!memcmp(pixels[y + 1][2], colors[y], 16));
    [layers getBytes:small bytesPerRow:16 bytesPerImage:32 fromRegion:(MTLRegion){{0, 0, 0}, {4, 2, 1}} mipmapLevel:0 slice:1];
    CHECK(!memcmp(small, colors, sizeof colors));
    memset(small, 0, sizeof small);
    [volume getBytes:small bytesPerRow:16 bytesPerImage:32 fromRegion:(MTLRegion){{0, 0, 1}, {4, 2, 1}} mipmapLevel:0 slice:0];
    CHECK(!memcmp(small, colors, sizeof colors));
    // Section 8.7.7: 55 becomes 128 and 127 becomes 187. 1, 2 and 3 are in the straight part. Alpha stays.
    [encoded getBytes:small bytesPerRow:16 fromRegion:(MTLRegion){{0, 0, 0}, {4, 2, 1}} mipmapLevel:0];
    CHECK(is_color(small[0][0], 255, 0, 0, 255) && is_color(small[0][3], 128, 0, 187, 55) && is_color(small[1][0], 13, 22, 28, 4));
    [numbered getBytes:after bytesPerRow:16 fromRegion:(MTLRegion){{0, 0, 0}, {4, 2, 1}} mipmapLevel:0];
    for (int i = 0; i < 8; i++) CHECK(after[i / 4][i % 4] == before[i / 4][i % 4] + 42);
    return YES;
}

static BOOL check_source(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    NSString *source = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    MTLCompileOptions *options = [MTLCompileOptions new];
    options.preprocessorMacros = @{@"FROM_OPTIONS": @"3"};
    NSError *error = nil;
    id<MTLLibrary> library = [device newLibraryWithSource:source options:options error:&error];
    if (!library) printf("%s\n", error.localizedDescription.UTF8String);
    CHECK(library && library.functionNames.count == 8 && ![library newFunctionWithName:@"check"]);

    // Function constants by index and by name. If one that is needed is missing, there is no function.
    MTLFunctionConstantValues *values = [MTLFunctionConstantValues new];
    BOOL is_on = YES;
    unsigned slots = 0x32176510 & ~0xf0 | 1 << 4;
    float extra = 2.5;
    CHECK(![library newFunctionWithName:@"checks" constantValues:values error:&error] && [error.localizedDescription containsString:@"'is_on' has no value"]);
    [values setConstantValue:&is_on type:MTLDataTypeBool atIndex:0];
    [values setConstantValue:&slots type:MTLDataTypeUInt atIndex:1];
    [values setConstantValue:&extra type:MTLDataTypeFloat withName:@"extra"];
    id<MTLFunction> corners = [library newFunctionWithName:@"corners"];
    id<MTLFunction> checks = [library newFunctionWithName:@"checks" constantValues:values error:&error];
    if (!checks) printf("%s\n", error.localizedDescription.UTF8String);
    id<MTLFunction> paint = [library newFunctionWithName:@"paint" constantValues:values error:&error];
    CHECK(corners.functionType == 1 && checks.functionType == 2 && paint);

    // Without them it says what it is, but it cannot draw.
    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    descriptor.vertexFunction = corners;
    descriptor.fragmentFunction = [library newFunctionWithName:@"checks"];
    descriptor.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    CHECK(descriptor.fragmentFunction.functionType == 2 && ![device newRenderPipelineStateWithDescriptor:descriptor error:&error]);
    CHECK([error.localizedDescription isEqualToString:@"the function 'checks' has no values for its constants"]);

    descriptor = [MTLRenderPipelineDescriptor new];
    MTLVertexDescriptor *vertices = [MTLVertexDescriptor new];
    vertices.attributes[0].format = MTLVertexFormatFloat2;
    vertices.attributes[0].bufferIndex = 5;
    vertices.attributes[3].format = MTLVertexFormatUChar4Normalized;
    vertices.attributes[3].offset = 8;
    vertices.attributes[3].bufferIndex = 5;
    vertices.layouts[5].stride = 12;
    descriptor.vertexDescriptor = vertices;
    descriptor.vertexFunction = corners;
    descriptor.fragmentFunction = checks;
    descriptor.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    id<MTLRenderPipelineState> check_state = [device newRenderPipelineStateWithDescriptor:descriptor error:&error];
    if (!check_state) printf("%s\n", error.localizedDescription.UTF8String);
    descriptor.fragmentFunction = paint;
    descriptor.colorAttachments[1].pixelFormat = MTLPixelFormatRGBA8Unorm;
    id<MTLRenderPipelineState> paint_state = [device newRenderPipelineStateWithDescriptor:descriptor error:&error];
    if (!paint_state) printf("%s\n", error.localizedDescription.UTF8String);
    CHECK(check_state && paint_state);

    static const struct numbers numbers = {
        .one = 1, .wide = {1, 2, 3}, .after = 4, .packed = {5, 6, 7}, .halves = {0x3800, 0xc000}, .bytes = {200, 100, 7, 255}, .minus = -5, .yes = YES,
        .square = {1, 2, 3, 4}, .rows = {{0, 1, 2, 3}, {1, 2, 3, 4}, {2, 3, 4, 5}, {3, 4, 5, 6}}, .counts = {-7, 3}, .big = 0x80000001,
    };
    CHECK(check_source_compute(library, &numbers));
    static const unsigned colors[] = {0xff0000ff, 0xff00ff00, 0xffff0000, 0xffffffff};
    static const unsigned whole[] = {5, 6, 7, 77};
    MTLTextureDescriptor *small = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:2 height:2 mipmapped:NO];
    id<MTLTexture> picture = [device newTextureWithDescriptor:small];
    [picture replaceRegion:(MTLRegion){{0, 0, 0}, {2, 2, 1}} mipmapLevel:0 withBytes:colors bytesPerRow:8];
    small.pixelFormat = MTLPixelFormatR32Uint;
    id<MTLTexture> counts = [device newTextureWithDescriptor:small];
    [counts replaceRegion:(MTLRegion){{0, 0, 0}, {2, 2, 1}} mipmapLevel:0 withBytes:whole bytesPerRow:8];
    MTLSamplerDescriptor *smooth = [MTLSamplerDescriptor new];
    smooth.minFilter = smooth.magFilter = MTLSamplerMinMagFilterLinear;

    // One triangle over everything, with the same color in each corner.
    static const struct {
        float x, y;
        unsigned color;
    } corner_data[] = {{-1, -1, 0xff000080}, {3, -1, 0xff000080}, {-1, 3, 0xff000080}};
    id<MTLTexture> targets[3];
    id<MTLCommandBuffer> commands = [queue commandBuffer];
    for (int i = 0; i < 2; i++) {
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor new];
        for (int color = 0; color <= i; color++) {
            targets[i + color] = make_target(MTLPixelFormatRGBA8Unorm, MTLStorageModeManaged);
            pass.colorAttachments[color].texture = targets[i + color];
            pass.colorAttachments[color].loadAction = MTLLoadActionClear;
            pass.colorAttachments[color].storeAction = MTLStoreActionStore;
            pass.colorAttachments[color].clearColor = (MTLClearColor){0, 0, 1, 1};
        }
        id<MTLRenderCommandEncoder> encoder = [commands renderCommandEncoderWithDescriptor:pass];
        [encoder setRenderPipelineState:i ? paint_state : check_state];
        [encoder setVertexBytes:corner_data length:sizeof corner_data atIndex:5];
        [encoder setFragmentBytes:&numbers length:sizeof numbers atIndex:2];
        [encoder setFragmentTexture:counts atIndex:0];
        [encoder setFragmentTexture:picture atIndex:1];
        [encoder setFragmentSamplerState:[device newSamplerStateWithDescriptor:smooth] atIndex:0];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [encoder endEncoding];
        for (int color = 0; color <= i; color++) {
            if (is_ios) continue;
            id<MTLBlitCommandEncoder> blit = [commands blitCommandEncoder];
            [blit synchronizeResource:targets[i + color]];
            [blit endEncoding];
        }
    }
    [commands commit];
    [commands waitUntilCompleted];

    enum { CHECKS = 37 };
    static unsigned char pixels[SIZE][SIZE][4];
    MTLRegion all = {{0, 0, 0}, {SIZE, SIZE, 1}};
    [targets[0] getBytes:pixels bytesPerRow:ROW fromRegion:all mipmapLevel:0];
    BOOL passed = YES;
    for (int i = 0; i < CHECKS; i++) {
        if (is_color(pixels[30][i], 0, 255, 0, 255)) continue;
        printf("check %d of Source.metal does not hold\n", i);
        passed = NO;
    }
    CHECK(passed && is_color(pixels[30][CHECKS], 255, 0, CHECKS, 255));
    // `slots` sends the only color to the second texture.
    [targets[1] getBytes:pixels bytesPerRow:ROW fromRegion:all mipmapLevel:0];
    CHECK(is_color(pixels[30][30], 0, 0, 255, 255));
    [targets[2] getBytes:pixels bytesPerRow:ROW fromRegion:all mipmapLevel:0];
    // Up is more in a vertex function's result, and down is more in a texture.
    CHECK(is_color(pixels[10][7], 0, 0, 255, 255));
    CHECK(is_color(pixels[10][20], 128, (int)(255 * 20.5 / SIZE + 0.5), (int)(255 * (1 - 10.5 / SIZE) + 0.5), 40));
    return YES;
}

// ---- Compressed textures ----

// The first pixels of a texture, as a shader reads them.
static BOOL show(id<MTLLibrary> library, id<MTLTexture> texture, NSUInteger format, unsigned char (*pixels)[SIZE][4]) {
    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    descriptor.vertexFunction = [library newFunctionWithName:@"everywhere"];
    descriptor.fragmentFunction = [library newFunctionWithName:@"show"];
    descriptor.colorAttachments[0].pixelFormat = format;
    id<MTLRenderPipelineState> state = [device newRenderPipelineStateWithDescriptor:descriptor error:NULL];
    id<MTLTexture> target = make_target(format, MTLStorageModeManaged);
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor new];
    pass.colorAttachments[0].texture = target;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLCommandBuffer> commands = [queue commandBuffer];
    id<MTLRenderCommandEncoder> encoder = [commands renderCommandEncoderWithDescriptor:pass];
    [encoder setRenderPipelineState:state];
    [encoder setFragmentTexture:texture atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [encoder endEncoding];
    if (!is_ios) {
        id<MTLBlitCommandEncoder> blit = [commands blitCommandEncoder];
        [blit synchronizeResource:target];
        [blit endEncoding];
    }
    [commands commit];
    [commands waitUntilCompleted];
    [target getBytes:pixels bytesPerRow:ROW fromRegion:(MTLRegion){{0, 0, 0}, {SIZE, SIZE, 1}} mipmapLevel:0];
    return state != nil;
}

static BOOL check_astc(NSString *path) {
    NSString *source = [[NSString alloc] initWithData:[NSData dataWithContentsOfFile:path] encoding:NSUTF8StringEncoding];
    id<MTLLibrary> library = [device newLibraryWithSource:source options:nil error:NULL];
    // 12 x 10 pixels, made by Arm's astcenc, which also gave the colors below. The blocks
    // have two planes, one part and two parts.
    static const unsigned char blocks[4][16] = {
        {0xfe, 0x05, 0x01, 0xdc, 0xe9, 0x06, 0x3c, 0xd8, 0x65, 0xbd, 0x71, 0x2d, 0x94, 0x13, 0xc6, 0x00},
        {0x12, 0x69, 0x0d, 0x35, 0xac, 0x36, 0x02, 0x7a, 0x3c, 0xdf, 0x9a, 0x0c, 0xa0, 0x57, 0xf0, 0x8f},
        {0x02, 0x29, 0x1b, 0x18, 0x06, 0x52, 0xb3, 0xd3, 0x02, 0xe5, 0x26, 0x5f, 0x0c, 0xff, 0xf0, 0x57},
        {0x92, 0x80, 0xf5, 0xf5, 0x51, 0x50, 0x3c, 0x3c, 0xb4, 0x4a, 0x01, 0x00, 0x00, 0x30, 0xcf, 0x3b},
    };
    static const struct {
        int x, y;
        unsigned char color[4];
    } expected[] = {
        {0, 0, {0, 201, 0, 255}},   {5, 0, {100, 201, 0, 255}},  {6, 0, {127, 170, 29, 255}}, {11, 0, {250, 40, 29, 255}},
        {5, 5, {100, 125, 125, 255}}, {6, 5, {249, 39, 28, 255}}, {0, 6, {29, 95, 174, 233}},  {3, 8, {255, 44, 211, 200}},
        {5, 9, {255, 44, 211, 200}}, {6, 9, {250, 40, 30, 165}}, {11, 9, {250, 40, 30, 90}},
    };
#define HAS_COLORS()                                                                                                   \
    for (size_t i = 0; i < sizeof expected / sizeof *expected; i++) {                                                  \
        const unsigned char *color = expected[i].color;                                                                \
        CHECK(is_color(pixels[expected[i].y][expected[i].x], color[0], color[1], color[2], color[3]));                 \
    }
    static unsigned char pixels[SIZE][SIZE][4];
    MTLTextureDescriptor *small = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatASTC_6x6_LDR width:12 height:10 mipmapped:NO];
    id<MTLTexture> texture = [device newTextureWithDescriptor:small];
    CHECK(library && texture.pixelFormat == MTLPixelFormatASTC_6x6_LDR && texture.width == 12);
    [texture replaceRegion:(MTLRegion){{0, 0, 0}, {12, 10, 1}} mipmapLevel:0 withBytes:blocks bytesPerRow:32];
    CHECK(show(library, texture, MTLPixelFormatRGBA8Unorm, pixels));
    HAS_COLORS();

    // The parts of it one by one, from rows with a gap, and nothing for a place inside a block.
    texture = [device newTextureWithDescriptor:small];
    unsigned char apart[2][48] = {0};
    for (int i = 0; i < 2; i++) __builtin_memcpy(apart[i], blocks[2 * i], 16);
    [texture replaceRegion:(MTLRegion){{0, 0, 0}, {6, 10, 1}} mipmapLevel:0 withBytes:apart bytesPerRow:48];
    [texture replaceRegion:(MTLRegion){{6, 0, 0}, {6, 6, 1}} mipmapLevel:0 withBytes:blocks[1] bytesPerRow:0];
    [texture replaceRegion:(MTLRegion){{6, 6, 0}, {6, 4, 1}} mipmapLevel:0 withBytes:blocks[3] bytesPerRow:16];
    [texture replaceRegion:(MTLRegion){{1, 0, 0}, {6, 6, 1}} mipmapLevel:0 withBytes:blocks[3] bytesPerRow:16];
    CHECK(show(library, texture, MTLPixelFormatRGBA8Unorm, pixels));
    HAS_COLORS();

    // One color for the whole block (a "void extent"). An sRGB texture gives the same number
    // to an sRGB target, but a smaller one, 0.2140 instead of 0.5020, to a shader.
    static const unsigned char gray[16] = {0xfc, 0xfd, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0xff, 0xff};
    small.pixelFormat = MTLPixelFormatASTC_6x6_sRGB;
    small.width = small.height = 6;
    texture = [device newTextureWithDescriptor:small];
    [texture replaceRegion:(MTLRegion){{0, 0, 0}, {6, 6, 1}} mipmapLevel:0 withBytes:gray bytesPerRow:16];
    CHECK(show(library, texture, MTLPixelFormatRGBA8Unorm_sRGB, pixels) && is_color(pixels[5][5], 128, 128, 128, 255));
    CHECK(show(library, texture, MTLPixelFormatRGBA8Unorm, pixels) && is_color(pixels[5][5], 55, 55, 55, 255));
    id<MTLTexture> view = [texture newTextureViewWithPixelFormat:MTLPixelFormatASTC_6x6_LDR];
    CHECK(view && show(library, view, MTLPixelFormatRGBA8Unorm, pixels) && is_color(pixels[5][5], 128, 128, 128, 255));
    // Plain pixels cannot become blocks again, so this must not write any.
    unsigned char nothing[16] = {1, 2, 3};
    [texture getBytes:nothing bytesPerRow:16 fromRegion:(MTLRegion){{0, 0, 0}, {6, 6, 1}} mipmapLevel:0];
    CHECK(nothing[0] == 1 && nothing[2] == 3);
    return YES;
}

int main(int count, const char **arguments) {
    @autoreleasepool {
        if (count != 5) return 2;
        device = MTLCreateSystemDefaultDevice();
        // The computer's own card is not for tests.
        if (!device || ![device.name hasPrefix:@"llvmpipe"]) return 77;
        is_ios = dyld_get_active_platform() == 2;
        queue = [device newCommandQueue];
        NSString *add = [NSString stringWithUTF8String:arguments[1]];
        NSString *triangle = [NSString stringWithUTF8String:arguments[2]];
        NSString *texturing = [NSString stringWithUTF8String:arguments[3]];
        BOOL passed = check_device() && check_errors(add) && check_compute(add) && check_memory() && check_heaps() && check_triangle(triangle) &&
                      check_texture(texturing) && check_source_errors() && check_source([NSString stringWithUTF8String:arguments[4]]) &&
                      check_astc([NSString stringWithUTF8String:arguments[4]]);
        return passed ? 42 : 1;
    }
}
