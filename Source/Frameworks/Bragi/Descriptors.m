// The descriptors that programs fill in. Each keeps its numbers in the
// structure that goes to the host, so its properties only read and write that.
#include "Host.h"

void *memcpy(void *to, const void *from, size_t size);
void *malloc(size_t size);
void *realloc(void *memory, size_t size);
void free(void *memory);

// A property that is a number in `values`.
#define NUMBER(type, name, Name, place)                                                                                \
    -(type)name {                                                                                                      \
        return (type)values.place;                                                                                     \
    }                                                                                                                  \
    -(void)set##Name : (type)value {                                                                                   \
        values.place = value;                                                                                          \
    }
// A yes or no in `values`, whose getter is called `is`.
#define FLAG(isName, Name, place)                                                                                      \
    -(BOOL)isName {                                                                                                    \
        return values.place != 0;                                                                                      \
    }                                                                                                                  \
    -(void)set##Name : (BOOL)value {                                                                                   \
        values.place = value;                                                                                          \
    }
// The options hold three small numbers.
#define PART(name, Name, shift, mask)                                                                                  \
    -(NSUInteger)name {                                                                                                \
        return values.options >> shift & mask;                                                                         \
    }                                                                                                                  \
    -(void)set##Name : (NSUInteger)value {                                                                             \
        values.options = (values.options & ~((NSUInteger)mask << shift)) | value << shift;                             \
    }
// A copy of an object that has only numbers.
#define COPY_NUMBERS(name)                                                                                             \
    -(id)copyWithZone : (void *)zone {                                                                                 \
        name *copy = [[self class] new];                                                                               \
        copy->values = values;                                                                                         \
        return copy;                                                                                                   \
    }

// ---- Arrays ----

@implementation BragiDescriptors
+ (Class)itemClass {
    return Nil;
}
- (id)objectAtIndexedSubscript:(NSUInteger)index {
    if (index >= BRAGI_VERTEX_SLOTS) [NSException raise:NSRangeException format:@"there is no descriptor %lu", index];
    if (!items[index]) items[index] = [[[self class] itemClass] new];
    return items[index];
}
- (void)setObject:(id)object atIndexedSubscript:(NSUInteger)index {
    if (index >= BRAGI_VERTEX_SLOTS) [NSException raise:NSRangeException format:@"there is no descriptor %lu", index];
    items[index] = [object copy];
}
- (void)takeFrom:(BragiDescriptors *)other {
    for (NSUInteger i = 0; i < BRAGI_VERTEX_SLOTS; i++) items[i] = [other->items[i] copy];
}
@end

#define ARRAY(name)                                                                                                    \
    @implementation name##Array                                                                                        \
    +(Class)itemClass {                                                                                                \
        return [name class];                                                                                           \
    }                                                                                                                  \
    -(name *)objectAtIndexedSubscript : (NSUInteger)index {                                                            \
        return [super objectAtIndexedSubscript:index];                                                                 \
    }                                                                                                                  \
    @end

// ---- Textures and samplers ----

static NSUInteger full_mipmaps(NSUInteger size) {
    NSUInteger levels = 1;
    while (size >>= 1) levels++;
    return levels;
}

@implementation MTLTextureDescriptor
- (instancetype)init {
    if ((self = [super init])) {
        values = (struct bragi_texture){
            .type = MTLTextureType2D,
            .format = MTLPixelFormatRGBA8Unorm,
            .width = 1,
            .height = 1,
            .depth = 1,
            .levels = 1,
            .samples = 1,
            .slices = 1,
            .options = bragi_is_ios() ? MTLResourceStorageModeShared : MTLResourceStorageModeManaged,
            .usage = MTLTextureUsageShaderRead,
            .optimized = 1,
            // Red, green, blue and alpha.
            .swizzle = {2, 3, 4, 5},
        };
    }
    return self;
}
+ (MTLTextureDescriptor *)texture2DDescriptorWithPixelFormat:(NSUInteger)format
                                                       width:(NSUInteger)width
                                                      height:(NSUInteger)height
                                                   mipmapped:(BOOL)mipmapped {
    MTLTextureDescriptor *result = [self new];
    result.pixelFormat = format;
    result.width = width;
    result.height = height;
    if (mipmapped) result.mipmapLevelCount = full_mipmaps(width > height ? width : height);
    return result;
}
+ (MTLTextureDescriptor *)textureCubeDescriptorWithPixelFormat:(NSUInteger)format size:(NSUInteger)size mipmapped:(BOOL)mipmapped {
    MTLTextureDescriptor *result = [self texture2DDescriptorWithPixelFormat:format width:size height:size mipmapped:mipmapped];
    result.textureType = MTLTextureTypeCube;
    return result;
}
+ (MTLTextureDescriptor *)textureBufferDescriptorWithPixelFormat:(NSUInteger)format
                                                           width:(NSUInteger)width
                                                 resourceOptions:(NSUInteger)options
                                                           usage:(NSUInteger)usage {
    MTLTextureDescriptor *result = [self texture2DDescriptorWithPixelFormat:format width:width height:1 mipmapped:NO];
    result.textureType = MTLTextureTypeTextureBuffer;
    result.resourceOptions = options;
    result.usage = usage;
    return result;
}
NUMBER(NSUInteger, textureType, TextureType, type)
NUMBER(NSUInteger, pixelFormat, PixelFormat, format)
NUMBER(NSUInteger, width, Width, width)
NUMBER(NSUInteger, height, Height, height)
NUMBER(NSUInteger, depth, Depth, depth)
NUMBER(NSUInteger, mipmapLevelCount, MipmapLevelCount, levels)
NUMBER(NSUInteger, sampleCount, SampleCount, samples)
NUMBER(NSUInteger, arrayLength, ArrayLength, slices)
NUMBER(NSUInteger, resourceOptions, ResourceOptions, options)
NUMBER(NSUInteger, usage, Usage, usage)
FLAG(allowGPUOptimizedContents, AllowGPUOptimizedContents, optimized)
PART(cpuCacheMode, CpuCacheMode, 0, 15)
PART(storageMode, StorageMode, 4, 15)
PART(hazardTrackingMode, HazardTrackingMode, 8, 3)
- (MTLTextureSwizzleChannels)swizzle {
    const word *from = values.swizzle;
    return (MTLTextureSwizzleChannels){(unsigned char)from[0], (unsigned char)from[1], (unsigned char)from[2], (unsigned char)from[3]};
}
- (void)setSwizzle:(MTLTextureSwizzleChannels)swizzle {
    values.swizzle[0] = swizzle.red;
    values.swizzle[1] = swizzle.green;
    values.swizzle[2] = swizzle.blue;
    values.swizzle[3] = swizzle.alpha;
}
COPY_NUMBERS(MTLTextureDescriptor)
@end

@implementation MTLHeapDescriptor
- (instancetype)init {
    if ((self = [super init])) values.options = MTLResourceStorageModePrivate;
    return self;
}
NUMBER(NSUInteger, size, Size, size)
NUMBER(NSUInteger, type, Type, type)
NUMBER(NSUInteger, resourceOptions, ResourceOptions, options)
PART(cpuCacheMode, CpuCacheMode, 0, 15)
PART(storageMode, StorageMode, 4, 15)
PART(hazardTrackingMode, HazardTrackingMode, 8, 3)
COPY_NUMBERS(MTLHeapDescriptor)
@end

@implementation MTLSamplerDescriptor
- (instancetype)init {
    if ((self = [super init])) {
        values = (struct bragi_sampler){.anisotropy = 1, .is_normalized = 1, .max_level = __FLT_MAX__};
    }
    return self;
}
NUMBER(NSUInteger, minFilter, MinFilter, min_filter)
NUMBER(NSUInteger, magFilter, MagFilter, mag_filter)
NUMBER(NSUInteger, mipFilter, MipFilter, mip_filter)
NUMBER(NSUInteger, sAddressMode, SAddressMode, s)
NUMBER(NSUInteger, tAddressMode, TAddressMode, t)
NUMBER(NSUInteger, rAddressMode, RAddressMode, r)
NUMBER(NSUInteger, borderColor, BorderColor, border)
NUMBER(NSUInteger, compareFunction, CompareFunction, compare)
NUMBER(NSUInteger, maxAnisotropy, MaxAnisotropy, anisotropy)
FLAG(normalizedCoordinates, NormalizedCoordinates, is_normalized)
NUMBER(float, lodMinClamp, LodMinClamp, min_level)
NUMBER(float, lodMaxClamp, LodMaxClamp, max_level)
- (id)copyWithZone:(void *)zone {
    MTLSamplerDescriptor *copy = [MTLSamplerDescriptor new];
    copy->values = values;
    copy.lodAverage = self.lodAverage;
    copy.supportArgumentBuffers = self.supportArgumentBuffers;
    copy.label = self.label;
    return copy;
}
@end

@implementation MTLStencilDescriptor
- (instancetype)init {
    if ((self = [super init])) {
        values = (struct bragi_stencil){.compare = MTLCompareFunctionAlways, .read_mask = ~0u, .write_mask = ~0u};
    }
    return self;
}
NUMBER(NSUInteger, stencilCompareFunction, StencilCompareFunction, compare)
NUMBER(NSUInteger, stencilFailureOperation, StencilFailureOperation, fail)
NUMBER(NSUInteger, depthFailureOperation, DepthFailureOperation, depth_fail)
NUMBER(NSUInteger, depthStencilPassOperation, DepthStencilPassOperation, pass)
NUMBER(uint32_t, readMask, ReadMask, read_mask)
NUMBER(uint32_t, writeMask, WriteMask, write_mask)
COPY_NUMBERS(MTLStencilDescriptor)
@end

@implementation MTLDepthStencilDescriptor
- (instancetype)init {
    if ((self = [super init])) {
        _depthCompareFunction = MTLCompareFunctionAlways;
        // Programs change these in place.
        _frontFaceStencil = [MTLStencilDescriptor new];
        _backFaceStencil = [MTLStencilDescriptor new];
    }
    return self;
}
- (id)copyWithZone:(void *)zone {
    MTLDepthStencilDescriptor *copy = [MTLDepthStencilDescriptor new];
    copy.depthCompareFunction = self.depthCompareFunction;
    copy.depthWriteEnabled = self.depthWriteEnabled;
    copy.frontFaceStencil = self.frontFaceStencil;
    copy.backFaceStencil = self.backFaceStencil;
    copy.label = self.label;
    return copy;
}
@end

// ---- Pipelines ----

@implementation MTLVertexAttributeDescriptor
NUMBER(NSUInteger, format, Format, format)
NUMBER(NSUInteger, offset, Offset, offset)
NUMBER(NSUInteger, bufferIndex, BufferIndex, buffer)
COPY_NUMBERS(MTLVertexAttributeDescriptor)
@end
ARRAY(MTLVertexAttributeDescriptor)

@implementation MTLVertexBufferLayoutDescriptor
- (instancetype)init {
    if ((self = [super init])) values = (struct bragi_layout){.step = MTLVertexStepFunctionPerVertex, .rate = 1};
    return self;
}
NUMBER(NSUInteger, stride, Stride, stride)
NUMBER(NSUInteger, stepFunction, StepFunction, step)
NUMBER(NSUInteger, stepRate, StepRate, rate)
COPY_NUMBERS(MTLVertexBufferLayoutDescriptor)
@end
ARRAY(MTLVertexBufferLayoutDescriptor)

@implementation MTLVertexDescriptor
+ (MTLVertexDescriptor *)vertexDescriptor {
    return [self new];
}
- (instancetype)init {
    if ((self = [super init])) [self reset];
    return self;
}
- (void)reset {
    _attributes = [MTLVertexAttributeDescriptorArray new];
    _layouts = [MTLVertexBufferLayoutDescriptorArray new];
}
- (id)copyWithZone:(void *)zone {
    MTLVertexDescriptor *copy = [MTLVertexDescriptor new];
    [copy.attributes takeFrom:_attributes];
    [copy.layouts takeFrom:_layouts];
    return copy;
}
@end

// Whether a buffer changes is only a hint.
@implementation MTLPipelineBufferDescriptor
- (id)copyWithZone:(void *)zone {
    MTLPipelineBufferDescriptor *copy = [MTLPipelineBufferDescriptor new];
    copy.mutability = self.mutability;
    return copy;
}
@end
ARRAY(MTLPipelineBufferDescriptor)

@implementation MTLRenderPipelineColorAttachmentDescriptor
- (instancetype)init {
    if ((self = [super init])) {
        values = (struct bragi_blend){
            .write_mask = MTLColorWriteMaskAll, .source_color = MTLBlendFactorOne, .source_alpha = MTLBlendFactorOne};
    }
    return self;
}
NUMBER(NSUInteger, pixelFormat, PixelFormat, format)
NUMBER(NSUInteger, writeMask, WriteMask, write_mask)
FLAG(isBlendingEnabled, BlendingEnabled, is_enabled)
NUMBER(NSUInteger, sourceRGBBlendFactor, SourceRGBBlendFactor, source_color)
NUMBER(NSUInteger, destinationRGBBlendFactor, DestinationRGBBlendFactor, target_color)
NUMBER(NSUInteger, rgbBlendOperation, RgbBlendOperation, color_operation)
NUMBER(NSUInteger, sourceAlphaBlendFactor, SourceAlphaBlendFactor, source_alpha)
NUMBER(NSUInteger, destinationAlphaBlendFactor, DestinationAlphaBlendFactor, target_alpha)
NUMBER(NSUInteger, alphaBlendOperation, AlphaBlendOperation, alpha_operation)
COPY_NUMBERS(MTLRenderPipelineColorAttachmentDescriptor)
@end
ARRAY(MTLRenderPipelineColorAttachmentDescriptor)

@implementation MTLRenderPipelineDescriptor
- (instancetype)init {
    if ((self = [super init])) [self reset];
    return self;
}
- (void)reset {
    values = (struct bragi_render_pipeline){.samples = 1, .rasterizes = 1};
    _colorAttachments = [MTLRenderPipelineColorAttachmentDescriptorArray new];
    _vertexBuffers = [MTLPipelineBufferDescriptorArray new];
    _fragmentBuffers = [MTLPipelineBufferDescriptorArray new];
    self.label = nil;
    self.vertexFunction = self.fragmentFunction = nil;
    self.vertexDescriptor = nil;
    self.supportIndirectCommandBuffers = NO;
    self.binaryArchives = nil;
}
NUMBER(NSUInteger, depthAttachmentPixelFormat, DepthAttachmentPixelFormat, depth_format)
NUMBER(NSUInteger, stencilAttachmentPixelFormat, StencilAttachmentPixelFormat, stencil_format)
NUMBER(NSUInteger, sampleCount, SampleCount, samples)
NUMBER(NSUInteger, rasterSampleCount, RasterSampleCount, samples)
NUMBER(NSUInteger, inputPrimitiveTopology, InputPrimitiveTopology, topology)
FLAG(isAlphaToCoverageEnabled, AlphaToCoverageEnabled, alpha_to_coverage)
FLAG(isAlphaToOneEnabled, AlphaToOneEnabled, alpha_to_one)
FLAG(isRasterizationEnabled, RasterizationEnabled, rasterizes)
- (id)copyWithZone:(void *)zone {
    MTLRenderPipelineDescriptor *copy = [MTLRenderPipelineDescriptor new];
    copy->values = values;
    copy.label = self.label;
    copy.vertexFunction = self.vertexFunction;
    copy.fragmentFunction = self.fragmentFunction;
    copy.vertexDescriptor = self.vertexDescriptor;
    copy.supportIndirectCommandBuffers = self.supportIndirectCommandBuffers;
    copy.binaryArchives = self.binaryArchives;
    [copy.colorAttachments takeFrom:_colorAttachments];
    [copy.vertexBuffers takeFrom:_vertexBuffers];
    [copy.fragmentBuffers takeFrom:_fragmentBuffers];
    return copy;
}
@end

void bragi_fill_pipeline(MTLRenderPipelineDescriptor *descriptor, struct bragi_render_pipeline *pipeline) {
    *pipeline = descriptor->values;
    pipeline->vertex = host_of(descriptor.vertexFunction);
    pipeline->fragment = host_of(descriptor.fragmentFunction);
    // An unused color has the format "invalid", which is zero.
    for (NSUInteger i = 0; i < BRAGI_COLORS; i++) {
        MTLRenderPipelineColorAttachmentDescriptor *color = descriptor.colorAttachments->items[i];
        if (color) pipeline->colors[i] = color->values;
    }
    MTLVertexDescriptor *vertices = descriptor.vertexDescriptor;
    pipeline->has_vertices = vertices != nil;
    for (NSUInteger i = 0; vertices && i < BRAGI_VERTEX_SLOTS; i++) {
        MTLVertexAttributeDescriptor *attribute = vertices.attributes->items[i];
        if (!attribute) continue;
        if (attribute->values.buffer >= BRAGI_VERTEX_SLOTS) {
            [NSException raise:NSInvalidArgumentException format:@"vertex attribute %lu is in buffer %lu", i, attribute->values.buffer];
        }
        pipeline->attributes[i] = attribute->values;
    }
    for (NSUInteger i = 0; vertices && i < BRAGI_VERTEX_SLOTS; i++) pipeline->layouts[i] = vertices.layouts[i]->values;
}

@implementation MTLComputePipelineDescriptor
- (instancetype)init {
    if ((self = [super init])) [self reset];
    return self;
}
- (void)reset {
    _buffers = [MTLPipelineBufferDescriptorArray new];
    self.label = nil;
    self.computeFunction = nil;
    self.threadGroupSizeIsMultipleOfThreadExecutionWidth = NO;
    self.maxTotalThreadsPerThreadgroup = 0;
    self.supportIndirectCommandBuffers = NO;
    self.binaryArchives = nil;
}
- (id)copyWithZone:(void *)zone {
    MTLComputePipelineDescriptor *copy = [MTLComputePipelineDescriptor new];
    copy.label = self.label;
    copy.computeFunction = self.computeFunction;
    copy.threadGroupSizeIsMultipleOfThreadExecutionWidth = self.threadGroupSizeIsMultipleOfThreadExecutionWidth;
    copy.maxTotalThreadsPerThreadgroup = self.maxTotalThreadsPerThreadgroup;
    copy.supportIndirectCommandBuffers = self.supportIndirectCommandBuffers;
    copy.binaryArchives = self.binaryArchives;
    [copy.buffers takeFrom:_buffers];
    return copy;
}
@end

// ---- Render passes ----

@implementation MTLRenderPassAttachmentDescriptor
NUMBER(NSUInteger, level, Level, level)
NUMBER(NSUInteger, slice, Slice, slice)
NUMBER(NSUInteger, depthPlane, DepthPlane, plane)
NUMBER(NSUInteger, resolveLevel, ResolveLevel, resolve_level)
NUMBER(NSUInteger, resolveSlice, ResolveSlice, resolve_slice)
NUMBER(NSUInteger, resolveDepthPlane, ResolveDepthPlane, resolve_plane)
NUMBER(NSUInteger, loadAction, LoadAction, load)
NUMBER(NSUInteger, storeAction, StoreAction, store)
NUMBER(NSUInteger, storeActionOptions, StoreActionOptions, store_options)
- (id)copyWithZone:(void *)zone {
    MTLRenderPassAttachmentDescriptor *copy = [[self class] new];
    copy->values = values;
    copy.texture = self.texture;
    copy.resolveTexture = self.resolveTexture;
    return copy;
}
@end
@implementation MTLRenderPassColorAttachmentDescriptor
- (instancetype)init {
    if ((self = [super init])) {
        values.clear[3] = 1;
        values.store = MTLStoreActionStore;
    }
    return self;
}
- (MTLClearColor)clearColor {
    return (MTLClearColor){values.clear[0], values.clear[1], values.clear[2], values.clear[3]};
}
- (void)setClearColor:(MTLClearColor)color {
    values.clear[0] = color.red;
    values.clear[1] = color.green;
    values.clear[2] = color.blue;
    values.clear[3] = color.alpha;
}
@end
ARRAY(MTLRenderPassColorAttachmentDescriptor)
@implementation MTLRenderPassDepthAttachmentDescriptor
- (instancetype)init {
    if ((self = [super init])) {
        values.load = MTLLoadActionClear;
        values.clear[0] = 1;
    }
    return self;
}
NUMBER(double, clearDepth, ClearDepth, clear[0])
NUMBER(NSUInteger, depthResolveFilter, DepthResolveFilter, filter)
@end
@implementation MTLRenderPassStencilAttachmentDescriptor
- (instancetype)init {
    if ((self = [super init])) values.load = MTLLoadActionClear;
    return self;
}
NUMBER(uint32_t, clearStencil, ClearStencil, clear[0])
NUMBER(NSUInteger, stencilResolveFilter, StencilResolveFilter, filter)
@end

@implementation MTLRenderPassDescriptor
+ (MTLRenderPassDescriptor *)renderPassDescriptor {
    return [self new];
}
- (instancetype)init {
    if ((self = [super init])) {
        _colorAttachments = [MTLRenderPassColorAttachmentDescriptorArray new];
        _depthAttachment = [MTLRenderPassDepthAttachmentDescriptor new];
        _stencilAttachment = [MTLRenderPassStencilAttachmentDescriptor new];
    }
    return self;
}
- (id)copyWithZone:(void *)zone {
    MTLRenderPassDescriptor *copy = [MTLRenderPassDescriptor new];
    [copy.colorAttachments takeFrom:_colorAttachments];
    copy.depthAttachment = self.depthAttachment;
    copy.stencilAttachment = self.stencilAttachment;
    copy.visibilityResultBuffer = self.visibilityResultBuffer;
    copy.renderTargetArrayLength = self.renderTargetArrayLength;
    copy.renderTargetWidth = self.renderTargetWidth;
    copy.renderTargetHeight = self.renderTargetHeight;
    copy.defaultRasterSampleCount = self.defaultRasterSampleCount;
    return copy;
}
@end

static void fill_attachment(MTLRenderPassAttachmentDescriptor *descriptor, struct bragi_attachment *attachment) {
    if (!descriptor) return;
    *attachment = descriptor->values;
    attachment->texture = host_of(descriptor.texture);
    attachment->resolve = host_of(descriptor.resolveTexture);
}

void bragi_fill_pass(MTLRenderPassDescriptor *descriptor, struct bragi_render_pass *pass) {
    *pass = (struct bragi_render_pass){
        .visibility = host_of(descriptor.visibilityResultBuffer),
        .slices = descriptor.renderTargetArrayLength,
        .samples = descriptor.defaultRasterSampleCount,
        .width = descriptor.renderTargetWidth,
        .height = descriptor.renderTargetHeight,
    };
    for (NSUInteger i = 0; i < BRAGI_COLORS; i++) fill_attachment(descriptor.colorAttachments->items[i], &pass->colors[i]);
    fill_attachment(descriptor.depthAttachment, &pass->depth);
    fill_attachment(descriptor.stencilAttachment, &pass->stencil);
}

// ---- Shaders ----

// The size of one number of a type, and how many numbers it has: scalars and
// vectors of up to four follow each other in MTLDataType.
static NSUInteger constant_size(NSUInteger type, word *count) {
    static const struct {
        unsigned char scalar, size;
    } types[] = {{3, 4}, {16, 2}, {29, 4}, {33, 4}, {37, 2}, {41, 2}, {45, 1}, {49, 1}, {53, 1}, {81, 8}, {85, 8}};
    for (size_t i = 0; i < sizeof types / sizeof *types; i++) {
        if (type < types[i].scalar || type >= types[i].scalar + 4u) continue;
        *count = type - types[i].scalar + 1;
        return types[i].size;
    }
    [NSException raise:NSInvalidArgumentException format:@"function constants cannot have the type %lu", type];
    return 0;
}

@implementation MTLFunctionConstantValues
- (void)dealloc {
    free(values);
}
- (struct bragi_constant *)add:(const void *)value type:(NSUInteger)type {
    struct bragi_constant new = {.type = type};
    NSUInteger size = constant_size(type, &new.count);
    for (word i = 0; i < new.count; i++) memcpy(&new.values[i], (const char *)value + i * size, size);
    if (count == room) {
        room = room ? 2 * room : 8;
        values = realloc(values, room * sizeof *values);
    }
    values[count] = new;
    return &values[count++];
}
- (void)setConstantValue:(const void *)value type:(NSUInteger)type atIndex:(NSUInteger)index {
    [self add:value type:type]->index = index;
}
- (void)setConstantValues:(const void *)from type:(NSUInteger)type withRange:(NSRange)range {
    word numbers;
    NSUInteger size = constant_size(type, &numbers);
    // A vector of three takes as much room as one of four.
    size *= numbers == 3 ? 4 : numbers;
    for (NSUInteger i = 0; i < range.length; i++) {
        [self setConstantValue:(const char *)from + i * size type:type atIndex:range.location + i];
    }
}
- (void)setConstantValue:(const void *)value type:(NSUInteger)type withName:(NSString *)name {
    const char *text = name.UTF8String;
    size_t size = strlen(text) + 1;
    if (size == 1 || size > BRAGI_NAME_SIZE) [NSException raise:NSInvalidArgumentException format:@"bad name of a function constant"];
    memcpy([self add:value type:type]->name, text, size);
}
- (void)reset {
    count = 0;
}
- (id)copyWithZone:(void *)zone {
    MTLFunctionConstantValues *copy = [MTLFunctionConstantValues new];
    if (count) {
        copy->values = malloc(count * sizeof *values);
        memcpy(copy->values, values, count * sizeof *values);
        copy->count = copy->room = count;
    }
    return copy;
}
@end

@implementation MTLCompileOptions
- (instancetype)init {
    if ((self = [super init])) _fastMathEnabled = YES;
    return self;
}
- (id)copyWithZone:(void *)zone {
    MTLCompileOptions *copy = [MTLCompileOptions new];
    copy.preprocessorMacros = self.preprocessorMacros;
    copy.fastMathEnabled = self.fastMathEnabled;
    copy.languageVersion = self.languageVersion;
    copy.libraryType = self.libraryType;
    copy.installName = self.installName;
    copy.libraries = self.libraries;
    copy.preserveInvariance = self.preserveInvariance;
    return copy;
}
@end
