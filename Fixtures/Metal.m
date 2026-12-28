// Idunn's Metal without a window: computing, drawing into a texture, sampling,
// copies, handlers and errors. The arguments are compiled shader libraries from
// the tests in External/indium: basic-compute/add, triangle/AAPLShaders and
// texturing/shaders. Returns 42, 77 if there is no software Vulkan driver, or 1
// after printing the line of the check that failed.
#include "../Source/Bragi/Metal.h"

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
    CHECK(![device newLibraryWithSource:@"kernel void a() {}" options:nil error:&error] && error.code == MTLLibraryErrorUnsupported);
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

int main(int count, const char **arguments) {
    @autoreleasepool {
        if (count != 4) return 2;
        device = MTLCreateSystemDefaultDevice();
        // The computer's own card is not for tests.
        if (!device || ![device.name hasPrefix:@"llvmpipe"]) return 77;
        is_ios = dyld_get_active_platform() == 2;
        queue = [device newCommandQueue];
        NSString *add = [NSString stringWithUTF8String:arguments[1]];
        NSString *triangle = [NSString stringWithUTF8String:arguments[2]];
        NSString *texturing = [NSString stringWithUTF8String:arguments[3]];
        BOOL passed = check_device() && check_errors(add) && check_compute(add) && check_memory() && check_heaps() && check_triangle(triangle) &&
                      check_texture(texturing);
        return passed ? 42 : 1;
    }
}
