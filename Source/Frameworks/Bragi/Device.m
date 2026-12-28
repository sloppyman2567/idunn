// Devices, and what they create.
#include "Host.h"

id dispatch_data_create_map(id data, const void **bytes, size_t *size) __attribute__((ns_returns_retained));

unsigned dyld_get_active_platform(void);
enum { PLATFORM_IOS = 2, MOST_DEVICES = 16 };

BOOL bragi_is_ios(void) { return dyld_get_active_platform() == PLATFORM_IOS; }

static NSArray *find_devices(void) {
    static NSArray *all;
    @synchronized([BragiDevice class]) {
        if (!all) {
            object numbers[MOST_DEVICES];
            NSUInteger count = HOST(bragi_devices, (word)numbers, MOST_DEVICES);
            NSMutableArray *found = [NSMutableArray array];
            for (NSUInteger i = 0; i < count && i < MOST_DEVICES; i++) {
                [found addObject:[[BragiDevice alloc] initWithHost:numbers[i] device:nil]];
            }
            all = found;
        }
        return all;
    }
}

id<MTLDevice> MTLCreateSystemDefaultDevice(void) { return find_devices().firstObject; }
NSArray *MTLCopyAllDevices(void) { return [find_devices() copy]; }
// Devices never come or go here, so nothing is ever observed.
NSArray *MTLCopyAllDevicesWithObserver(id __strong *observer, void (^handler)(id<MTLDevice> device, NSString *change)) {
    if (observer) *observer = [NSObject new];
    return MTLCopyAllDevices();
}
void MTLRemoveDeviceObserver(id observer) {}

@implementation BragiDevice
- (instancetype)initWithHost:(object)number device:(BragiDevice *)owner {
    if ((self = [super initWithHost:number device:owner])) {
        HOST(bragi_device_facts, number, IN(facts));
        self.label = HOST_TEXT(bragi_device_name, number);
    }
    return self;
}
- (NSString *)name {
    return self.label;
}
- (uint64_t)registryID {
    return facts.identity;
}
- (MTLSize)maxThreadsPerThreadgroup {
    return (MTLSize){facts.group_threads[0], facts.group_threads[1], facts.group_threads[2]};
}
- (NSUInteger)maxThreadgroupMemoryLength {
    return facts.group_memory;
}
- (NSUInteger)maxBufferLength {
    return facts.buffer_length;
}
- (uint64_t)recommendedMaxWorkingSetSize {
    return facts.memory;
}
- (NSUInteger)currentAllocatedSize {
    return HOST(bragi_device_memory, host);
}
- (BOOL)hasUnifiedMemory {
    return facts.is_integrated || bragi_is_ios();
}
- (BOOL)isLowPower {
    return facts.is_integrated != 0;
}
- (BOOL)isHeadless {
    return NO;
}
- (BOOL)isRemovable {
    return NO;
}
- (BOOL)isDepth24Stencil8PixelFormatSupported {
    return facts.has_depth24_stencil8 != 0;
}
// Tier 1: single numbers of 32 bits.
- (NSUInteger)readWriteTextureSupport {
    return 1;
}
// Tier 1, which is zero.
- (NSUInteger)argumentBuffersSupport {
    return 0;
}
// For macOS, a Mac without an Apple GPU, whose shaders need more than Vulkan has.
// Programs for iOS know only Apple's GPUs and may crash without one. Theirs is
// that of an A9: after it come tile shaders (Apple's Metal Feature Set Tables).
- (BOOL)supportsFamily:(NSInteger)family {
    if (bragi_is_ios()) {
        return (family >= MTLGPUFamilyApple1 && family <= MTLGPUFamilyApple3) ||
               (family >= MTLGPUFamilyCommon1 && family <= MTLGPUFamilyCommon2);
    }
    return family == MTLGPUFamilyMac1 || family == MTLGPUFamilyMac2 ||
           (family >= MTLGPUFamilyCommon1 && family <= MTLGPUFamilyCommon3);
}
- (BOOL)supportsFeatureSet:(NSUInteger)set {
    // The families are mixed, and only this one of family 4 is among those of 1 to 3.
    if (bragi_is_ios()) return set <= MTLFeatureSet_iOS_GPUFamily3_v4 && set != MTLFeatureSet_iOS_GPUFamily4_v1;
    return set >= MTLFeatureSet_macOS_GPUFamily1_v1 && set <= MTLFeatureSet_macOS_GPUFamily2_v1 &&
           set != MTLFeatureSet_macOS_ReadWriteTextureTier2;
}
- (BOOL)supportsTextureSampleCount:(NSUInteger)count {
    return HOST(bragi_device_samples, host, count) != 0;
}
- (NSUInteger)minimumLinearTextureAlignmentForPixelFormat:(NSUInteger)format {
    return HOST(bragi_device_alignment, host, format);
}
- (NSUInteger)minimumTextureBufferAlignmentForPixelFormat:(NSUInteger)format {
    return HOST(bragi_device_alignment, host, format);
}

- (id<MTLCommandQueue>)newCommandQueue {
    return [[BragiQueue alloc] initWithHost:HOST(bragi_queue, host) device:self];
}
// A queue has room for any number of command buffers.
- (id<MTLCommandQueue>)newCommandQueueWithMaxCommandBufferCount:(NSUInteger)count {
    return [self newCommandQueue];
}
- (id<MTLCommandQueue>)newCommandQueueWithDescriptor:(id)descriptor {
    return [self newCommandQueue];
}

- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options {
    return bragi_make_buffer(self, length, options);
}
- (id<MTLBuffer>)newBufferWithBytes:(const void *)bytes length:(NSUInteger)length options:(NSUInteger)options {
    BragiBuffer *buffer = bragi_make_buffer(self, length, options);
    if (buffer && buffer->memory) {
        __builtin_memcpy(buffer->memory, bytes, length);
    } else if (buffer) {
        // Private memory is only for the GPU, so that has to copy.
        id<MTLCommandBuffer> commands = [[self newCommandQueue] commandBuffer];
        id<MTLBlitCommandEncoder> encoder = [commands blitCommandEncoder];
        id<MTLBuffer> from = [self newBufferWithBytes:bytes length:length options:MTLResourceStorageModeShared];
        [encoder copyFromBuffer:from sourceOffset:0 toBuffer:buffer destinationOffset:0 size:length];
        [encoder endEncoding];
        [commands commit];
        [commands waitUntilCompleted];
    }
    return buffer;
}
- (id<MTLBuffer>)newBufferWithBytesNoCopy:(void *)bytes
                                   length:(NSUInteger)length
                                  options:(NSUInteger)options
                              deallocator:(void (^)(void *bytes, NSUInteger length))deallocator {
    return bragi_wrap_memory(self, bytes, length, options, deallocator);
}
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor {
    object texture = HOST(bragi_texture, host, IN(descriptor->values));
    return [[BragiTexture alloc] initWithHost:texture device:self values:&descriptor->values];
}

- (id<IdunnSharedTexture>)idunnNewSharedTextureWithDescriptor:(MTLTextureDescriptor *)descriptor inMainMemory:(BOOL)is_in_main_memory {
    object texture = HOST(bragi_shared_texture, host, IN(descriptor->values), is_in_main_memory);
    return [[BragiTexture alloc] initWithHost:texture device:self values:&descriptor->values];
}

- (id<MTLHeap>)newHeapWithDescriptor:(MTLHeapDescriptor *)descriptor {
    return bragi_make_heap(self, descriptor);
}
- (MTLSizeAndAlign)heapBufferSizeAndAlignWithLength:(NSUInteger)length options:(NSUInteger)options {
    struct bragi_size_and_align needs = {0};
    HOST(bragi_heap_needs_buffer, host, length, options, (word)&needs);
    return (MTLSizeAndAlign){needs.size, needs.align};
}
- (MTLSizeAndAlign)heapTextureSizeAndAlignWithDescriptor:(MTLTextureDescriptor *)descriptor {
    struct bragi_size_and_align needs = {0};
    HOST(bragi_heap_needs_texture, host, IN(descriptor->values), (word)&needs);
    return (MTLSizeAndAlign){needs.size, needs.align};
}

- (id<MTLSamplerState>)newSamplerStateWithDescriptor:(MTLSamplerDescriptor *)descriptor {
    BragiSampler *sampler = [[BragiSampler alloc] initWithHost:HOST(bragi_sampler, host, IN(descriptor->values)) device:self];
    sampler.label = descriptor.label;
    return sampler;
}
- (id<MTLDepthStencilState>)newDepthStencilStateWithDescriptor:(MTLDepthStencilDescriptor *)descriptor {
    MTLStencilDescriptor *front = descriptor.frontFaceStencil, *back = descriptor.backFaceStencil;
    struct bragi_depth_stencil values = {
        .compare = descriptor.depthCompareFunction,
        .writes = descriptor.depthWriteEnabled,
        .has_front = front != nil,
        .has_back = back != nil,
    };
    if (front) values.front = front->values;
    if (back) values.back = back->values;
    BragiDepthStencil *state = [[BragiDepthStencil alloc] initWithHost:HOST(bragi_depth_stencil, host, IN(values)) device:self];
    state.label = descriptor.label;
    return state;
}

// ---- Libraries ----

int _NSGetExecutablePath(char *path, uint32_t *size);
char *realpath(const char *path, char *resolved);
void free(void *memory);

// An application has its shaders in Contents/Resources, and other programs have
// them next to themselves.
- (id<MTLLibrary>)newDefaultLibrary {
    char path[1024];
    uint32_t size = sizeof path;
    if (_NSGetExecutablePath(path, &size)) return nil;
    char *real = realpath(path, NULL);
    NSString *folder = [[NSString stringWithUTF8String:real ? real : path] stringByDeletingLastPathComponent];
    free(real);
    for (NSString *name in @[@"../Resources/default.metallib", @"default.metallib"]) {
        NSString *file = [folder stringByAppendingPathComponent:name];
        if ([[NSFileManager defaultManager] fileExistsAtPath:file]) return [self newLibraryWithFile:file error:NULL];
    }
    return nil;
}
- (id<MTLLibrary>)newLibraryWithFile:(NSString *)path error:(NSError **)error {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data) return [self newLibraryWithData:data error:error];
    if (error) {
        NSString *reason = [NSString stringWithFormat:@"library not found: %@", path];
        *error = [NSError errorWithDomain:MTLLibraryErrorDomain
                                     code:MTLLibraryErrorFileNotFound
                                 userInfo:@{NSLocalizedDescriptionKey: reason}];
    }
    return nil;
}
- (id<MTLLibrary>)newLibraryWithURL:(NSURL *)url error:(NSError **)error {
    return [self newLibraryWithFile:url.path error:error];
}
- (id<MTLLibrary>)newLibraryWithData:(id)data error:(NSError **)error {
    // Programs pass dispatch data. NSData, which this file uses itself, works too.
    const void *bytes;
    size_t size;
    id map = nil;
    if ([data isKindOfClass:NSClassFromString(@"OS_dispatch_data")]) {
        map = dispatch_data_create_map(data, &bytes, &size);
    } else {
        bytes = [data bytes];
        size = [data length];
    }
    object library = HOST(bragi_library, host, (word)bytes, size);
    (void)map;
    if (!library) bragi_set_error(error, MTLLibraryErrorInternal);
    return [[BragiLibrary alloc] initWithHost:library device:self];
}
- (id<MTLLibrary>)newLibraryWithSource:(NSString *)source options:(MTLCompileOptions *)options error:(NSError **)error {
    // The program's macros, before the first line of its own.
    NSMutableString *text = [NSMutableString string];
    for (NSString *name in options.preprocessorMacros) [text appendFormat:@"#define %@ %@\n", name, options.preprocessorMacros[name]];
    if (text.length) [text appendString:@"#line 1\n"];
    NSData *data = [[text stringByAppendingString:source] dataUsingEncoding:NSUTF8StringEncoding];
    object library = HOST(bragi_library_source, host, (word)data.bytes, data.length);
    if (!library) bragi_set_error(error, MTLLibraryErrorCompileFailure);
    return [[BragiLibrary alloc] initWithHost:library device:self];
}
- (void)newLibraryWithSource:(NSString *)source
                     options:(MTLCompileOptions *)options
           completionHandler:(void (^)(id<MTLLibrary> library, NSError *error))handler {
    bragi_run_later(^{
        NSError *error = nil;
        id<MTLLibrary> library = [self newLibraryWithSource:source options:options error:&error];
        handler(library, error);
    });
}

// ---- Pipelines ----

- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor error:(NSError **)error {
    struct bragi_render_pipeline values;
    bragi_fill_pipeline(descriptor, &values);
    object state = HOST(bragi_render_pipeline, host, IN(values));
    if (!state) bragi_set_error(error, MTLLibraryErrorInternal);
    BragiRenderPipeline *pipeline = [[BragiRenderPipeline alloc] initWithHost:state device:self];
    pipeline.label = descriptor.label;
    return pipeline;
}
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor
                                                           options:(NSUInteger)options
                                                        reflection:(id *)reflection
                                                             error:(NSError **)error {
    if (reflection) *reflection = nil;
    return [self newRenderPipelineStateWithDescriptor:descriptor error:error];
}
- (void)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor
                           completionHandler:(void (^)(id<MTLRenderPipelineState> state, NSError *error))handler {
    descriptor = [descriptor copy];
    bragi_run_later(^{
        NSError *error = nil;
        id<MTLRenderPipelineState> state = [self newRenderPipelineStateWithDescriptor:descriptor error:&error];
        handler(state, error);
    });
}
- (id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)descriptor
                                                             options:(NSUInteger)options
                                                          reflection:(id *)reflection
                                                               error:(NSError **)error {
    if (reflection) *reflection = nil;
    struct bragi_compute_pipeline values = {
        .function = host_of(descriptor.computeFunction),
        .is_multiple_of_width = descriptor.threadGroupSizeIsMultipleOfThreadExecutionWidth,
        .threads = descriptor.maxTotalThreadsPerThreadgroup,
    };
    object state = HOST(bragi_compute_pipeline, host, IN(values));
    if (!state) bragi_set_error(error, MTLLibraryErrorInternal);
    BragiComputePipeline *pipeline = [[BragiComputePipeline alloc] initWithHost:state device:self];
    pipeline.label = descriptor.label;
    return pipeline;
}
- (id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)function
                                                           options:(NSUInteger)options
                                                        reflection:(id *)reflection
                                                             error:(NSError **)error {
    MTLComputePipelineDescriptor *descriptor = [MTLComputePipelineDescriptor new];
    descriptor.computeFunction = function;
    return [self newComputePipelineStateWithDescriptor:descriptor options:options reflection:reflection error:error];
}
- (id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)function error:(NSError **)error {
    return [self newComputePipelineStateWithFunction:function options:0 reflection:NULL error:error];
}
- (void)newComputePipelineStateWithFunction:(id<MTLFunction>)function
                          completionHandler:(void (^)(id<MTLComputePipelineState> state, NSError *error))handler {
    bragi_run_later(^{
        NSError *error = nil;
        id<MTLComputePipelineState> state = [self newComputePipelineStateWithFunction:function error:&error];
        handler(state, error);
    });
}
@end
