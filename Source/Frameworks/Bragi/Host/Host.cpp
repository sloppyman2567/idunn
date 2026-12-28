// Bragi's host half: Metal's calls, as the guest's library passes them on, for
// Indium, which does them with Vulkan. Bridge.def lists the functions.
//
// Structures.h has Metal's constants, and Indium's types have the same values,
// so most of this file only moves numbers from one structure to another.
#include <indium/indium.hpp>

#include <atomic>
#include <csignal>
#include <cstdio>
#include <cstring>
#include <memory>
#include <mutex>
#include <optional>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

#include <sys/eventfd.h>
#include <unistd.h>

#include "../Structures.h"
#include "Astc.h"
#include "Compiler/Compiler.h"
#include "Picture.h"

namespace {

template <typename T>
using Shared = std::shared_ptr<T>;

// What the guest has a number for.
struct Object {
    virtual ~Object() = default;
    virtual Shared<Indium::Resource> resource() const { return nullptr; }
};

template <typename T>
struct Holder : Object {
    Shared<T> value;
    explicit Holder(Shared<T> held) : value(std::move(held)) {}
    Shared<Indium::Resource> resource() const override {
        if constexpr (std::is_base_of_v<Indium::Resource, T>) return value;
        return nullptr;
    }
};

template <typename T>
object give(Shared<T> value) {
    return value ? reinterpret_cast<object>(static_cast<Object *>(new Holder<T>(std::move(value)))) : 0;
}

Object *object_of(object number) { return reinterpret_cast<Object *>(number); }

template <typename T>
const Shared<T> &get(object number) {
    static const Shared<T> none;
    return number ? static_cast<Holder<T> *>(object_of(number))->value : none;
}

Shared<Indium::Resource> get_resource(object number) {
    return number ? object_of(number)->resource() : nullptr;
}

// A texture that GTK can show too.
struct SharedTexture : Holder<Indium::Texture> {
    Shared<Picture> picture;
    explicit SharedTexture(Shared<Picture> shared) : Holder(shared->texture()), picture(std::move(shared)) {}
};

// A command buffer, and whether the GPU has finished it.
struct Commands : Object {
    Shared<Indium::CommandBuffer> value;
    struct State {
        std::mutex mutex;
        bool done = false;
        int event = -1;
        ~State() {
            if (event >= 0) close(event);
        }
    };
    Shared<State> state = std::make_shared<State>();
};

Commands *commands_of(object number) { return static_cast<Commands *>(object_of(number)); }

// One of the three kinds of encoders.
struct Encoder : Object {
    Shared<Indium::RenderCommandEncoder> render;
    Shared<Indium::ComputeCommandEncoder> compute;
    Shared<Indium::BlitCommandEncoder> blit;
};

template <typename T>
object give_encoder(Shared<T> Encoder::*kind, Shared<T> value) {
    if (!value) return 0;
    auto encoder = new Encoder;
    encoder->*kind = std::move(value);
    return reinterpret_cast<object>(static_cast<Object *>(encoder));
}

Encoder &encoder_of(object number) { return *static_cast<Encoder *>(object_of(number)); }

thread_local std::string last_error;

// Indium reports problems with exceptions, which must not get into Rust.
template <typename Body>
word guarded(Body body) {
    last_error.clear();
    try {
        return body();
    } catch (const std::exception &error) {
        last_error = error.what();
    } catch (...) {
        last_error = "unknown error";
    }
    return 0;
}

// The same for calls that have no way to report a problem in Metal.
template <typename Body>
word reported(Body body) {
    guarded([&] {
        body();
        return 0;
    });
    if (!last_error.empty()) std::fprintf(stderr, "idunn: Metal: %s\n", last_error.c_str());
    return 0;
}

// Work for the GPU completes in the thread that asks a device for it.
void watch(Shared<Indium::Device> device) {
    sigset_t all, before;
    sigfillset(&all);
    // The program's signals are for its own threads.
    pthread_sigmask(SIG_SETMASK, &all, &before);
    std::thread([device] {
        for (;;) device->pollEvents(UINT64_MAX);
    }).detach();
    pthread_sigmask(SIG_SETMASK, &before, nullptr);
}

const std::vector<Shared<Indium::Device>> &devices() {
    // Never destroyed, since threads use the devices until the process ends.
    static const auto &all = *new std::vector<Shared<Indium::Device>>([] {
        Indium::init();
        auto found = Indium::copyAllDevices();
        for (const auto &device : found) watch(device);
        return found;
    }());
    return all;
}

// The guest's memory that no buffer needs any more.
struct Freed {
    std::mutex mutex;
    std::vector<word> tags;
};
Freed &freed() {
    static auto &all = *new Freed;
    return all;
}

template <typename T>
T as(word value) {
    return static_cast<T>(value);
}

Indium::Size size_of(const word (&size)[3]) { return {size[0], size[1], size[2]}; }
Indium::Origin origin_of(const word (&origin)[3]) { return {origin[0], origin[1], origin[2]}; }

Indium::TextureSwizzleChannels swizzle_of(const word (&swizzle)[4]) {
    using Indium::TextureSwizzle;
    return {as<TextureSwizzle>(swizzle[0]), as<TextureSwizzle>(swizzle[1]), as<TextureSwizzle>(swizzle[2]),
            as<TextureSwizzle>(swizzle[3])};
}

// ASTC textures have plain pixels on this side. The guest's half still says ASTC.
Indium::PixelFormat texture_format(word format) {
    if (const auto astc = Astc::format_of(format)) return astc.is_srgb ? Indium::PixelFormat::RGBA8Unorm_sRGB : Indium::PixelFormat::RGBA8Unorm;
    return as<Indium::PixelFormat>(format);
}

Indium::TextureDescriptor texture_of(const bragi_texture &texture) {
    Indium::TextureDescriptor descriptor;
    descriptor.textureType = as<Indium::TextureType>(texture.type);
    descriptor.pixelFormat = texture_format(texture.format);
    descriptor.width = texture.width;
    descriptor.height = texture.height;
    descriptor.depth = texture.depth;
    descriptor.mipmapLevelCount = texture.levels;
    descriptor.sampleCount = texture.samples;
    descriptor.arrayLength = texture.slices;
    descriptor.resourceOptions = as<Indium::ResourceOptions>(texture.options);
    descriptor.usage = as<Indium::TextureUsage>(texture.usage);
    // Apple needs no option for views that only change between linear and sRGB, but Indium does.
    if (Astc::format_of(texture.format)) descriptor.usage = descriptor.usage | Indium::TextureUsage::PixelFormatView;
    descriptor.allowGPUOptimizedContents = texture.optimized;
    descriptor.swizzle = swizzle_of(texture.swizzle);
    return descriptor;
}

void fill_attachment(Indium::RenderPassAttachmentDescriptor &descriptor, const bragi_attachment &attachment) {
    descriptor.texture = get<Indium::Texture>(attachment.texture);
    descriptor.level = attachment.level;
    descriptor.slice = attachment.slice;
    descriptor.depthPlane = attachment.plane;
    descriptor.resolveTexture = get<Indium::Texture>(attachment.resolve);
    descriptor.resolveLevel = attachment.resolve_level;
    descriptor.resolveSlice = attachment.resolve_slice;
    descriptor.resolveDepthPlane = attachment.resolve_plane;
    descriptor.loadAction = as<Indium::LoadAction>(attachment.load);
    descriptor.storeAction = as<Indium::StoreAction>(attachment.store);
    descriptor.storeActionOptions = as<Indium::StoreActionOptions>(attachment.store_options);
}

Indium::StencilDescriptor stencil_of(const bragi_stencil &stencil) {
    Indium::StencilDescriptor descriptor;
    descriptor.stencilCompareFunction = as<Indium::CompareFunction>(stencil.compare);
    descriptor.stencilFailureOperation = as<Indium::StencilOperation>(stencil.fail);
    descriptor.depthFailureOperation = as<Indium::StencilOperation>(stencil.depth_fail);
    descriptor.depthStencilPassOperation = as<Indium::StencilOperation>(stencil.pass);
    descriptor.readMask = static_cast<uint32_t>(stencil.read_mask);
    descriptor.writeMask = static_cast<uint32_t>(stencil.write_mask);
    return descriptor;
}

// Metal numbers the types of constants by scalar and vector size, for example
// float, float2, float3, float4.
// A function without values for its constants can only be asked what it is.
struct Function {
    Shared<Indium::Function> value;
    std::string name;
    bool needs_constants = false;
};
Shared<Indium::Function> function_of(object number) {
    const auto &function = get<Function>(number);
    if (!function) return nullptr;
    if (function->needs_constants) throw std::runtime_error("the function '" + function->name + "' has no values for its constants");
    return function->value;
}

// Shaders that came compiled, or as text. Text is compiled again for each function
// that the program asks for.
struct Shaders {
    Shared<Indium::Device> device;
    Shared<Indium::Library> compiled;
    std::optional<Compiler::Library> source;

    std::vector<std::string> names() const { return source ? source->names() : compiled->functionNames(); }
    Shared<Function> compile(const std::string &name, const std::vector<Compiler::Constant> *constants) const {
        if (!source->has(name)) throw std::runtime_error("there is no function named '" + name + "'");
        const Compiler::Compiled result = source->compile(name, constants);
        Indium::LibraryReflection reflection;
        reflection.functions[name] = result.reflection;
        std::string error;
        const auto library = device->newLibrary(result.code.data(), result.code.size() * sizeof result.code[0], reflection, &error);
        if (!library) throw std::runtime_error(error);
        return std::make_shared<Function>(Function{library->newFunction(name), name, result.needs_constants && !constants});
    }
};

std::optional<Indium::FunctionConstantType> constant_type(word type) {
    using Type = Indium::FunctionConstantType;
    static const struct {
        word first;
        Type type;
    } types[] = {{3, Type::Float}, {16, Type::Half}, {29, Type::Int},   {33, Type::UInt}, {37, Type::Short}, {41, Type::UShort},
                 {45, Type::Char}, {49, Type::UChar}, {53, Type::Bool}, {81, Type::Long}, {85, Type::ULong}};
    for (const auto &entry : types) {
        if (type >= entry.first && type < entry.first + 4) return entry.type;
    }
    return std::nullopt;
}

} // namespace

extern "C" {

const char *bragi_error() { return last_error.c_str(); }

word bragi_release(object number) {
    return reported([&] { delete object_of(number); });
}

// ---- Devices ----

word bragi_devices(object *numbers, word room) {
    return guarded([&]() -> word {
        const auto &all = devices();
        for (word i = 0; i < room && i < all.size(); i++) numbers[i] = give(all[i]);
        return all.size();
    });
}

const char *bragi_device_name(object device) {
    thread_local std::string name;
    name = get<Indium::Device>(device)->name();
    return name.c_str();
}

word bragi_device_facts(object number, bragi_device_facts *facts, word) {
    return reported([&] {
        const auto &device = get<Indium::Device>(number);
        const auto uuid = device->deviceUUID();
        std::memcpy(&facts->identity, uuid.data(), sizeof facts->identity);
        facts->is_software = device->deviceType() == Indium::DeviceType::CPU;
        facts->is_integrated = facts->is_software || device->deviceType() == Indium::DeviceType::IntegratedGPU;
        facts->has_depth24_stencil8 = device->supportsDepth24Stencil8PixelFormat();
        facts->buffer_length = device->maxBufferLength();
        facts->memory = device->recommendedMaxWorkingSetSize();
        facts->group_memory = device->maxThreadgroupMemoryLength();
        const auto threads = device->maxThreadsPerThreadgroup();
        facts->group_threads[0] = threads.width;
        facts->group_threads[1] = threads.height;
        facts->group_threads[2] = threads.depth;
    });
}

word bragi_device_memory(object device) {
    return guarded([&] { return get<Indium::Device>(device)->currentAllocatedSize(); });
}

word bragi_device_samples(object device, word count) {
    return guarded([&]() -> word { return get<Indium::Device>(device)->supportsTextureSampleCount(static_cast<uint32_t>(count)); });
}

word bragi_device_alignment(object device, word format) {
    return guarded([&]() -> word { return get<Indium::Device>(device)->minimumLinearTextureAlignment(as<Indium::PixelFormat>(format)); });
}

// ---- Memory ----

object bragi_buffer(object device, word length, word options) {
    return guarded([&] { return give(get<Indium::Device>(device)->newBuffer(length, as<Indium::ResourceOptions>(options))); });
}

object bragi_buffer_at(object device, void *memory, word length, word options, word tag) {
    return guarded([&] {
        auto forget = [tag](void *, size_t) {
            std::lock_guard lock(freed().mutex);
            freed().tags.push_back(tag);
        };
        return give(get<Indium::Device>(device)->newBufferNoCopy(memory, length, as<Indium::ResourceOptions>(options), forget));
    });
}

word bragi_freed(word *tags, word room) {
    std::lock_guard lock(freed().mutex);
    auto &all = freed().tags;
    word count = 0;
    for (; count < room && !all.empty(); count++) {
        tags[count] = all.back();
        all.pop_back();
    }
    return count;
}

word bragi_buffer_address(object buffer) {
    return guarded([&] { return get<Indium::Buffer>(buffer)->gpuAddress(); });
}

word bragi_buffer_changed(object buffer, word start, word length) {
    return reported([&] { get<Indium::Buffer>(buffer)->didModifyRange({start, length}); });
}

object bragi_texture(object device, const struct bragi_texture *texture, word) {
    return guarded([&] { return give(get<Indium::Device>(device)->newTexture(texture_of(*texture))); });
}

object bragi_shared_texture(object number, const struct bragi_texture *texture, word, word needs_memory) {
    return guarded([&]() -> object {
        const auto &device = get<Indium::Device>(number);
        if (needs_memory && device->deviceType() != Indium::DeviceType::CPU) return 0;
        auto picture = Picture::create(device, texture_of(*texture));
        return picture ? reinterpret_cast<object>(static_cast<Object *>(new SharedTexture(std::move(picture)))) : 0;
    });
}

word bragi_is_shown(object texture) {
    return guarded([&]() -> word {
        const auto *shared = dynamic_cast<SharedTexture *>(object_of(texture));
        return shared && shared->picture->is_shown();
    });
}

object bragi_texture_in(object buffer, const struct bragi_texture *texture, word, word offset, word row_bytes) {
    return guarded([&] {
        if (Astc::format_of(texture->format)) throw std::runtime_error("a texture in a buffer cannot be compressed");
        return give(get<Indium::Buffer>(buffer)->newTexture(texture_of(*texture), offset, row_bytes));
    });
}

object bragi_texture_view(object texture, const bragi_view *view, word) {
    return guarded([&] {
        return give(get<Indium::Texture>(texture)->newTextureView(
            texture_format(view->format), as<Indium::TextureType>(view->type), {view->first_level, view->levels},
            {view->first_slice, view->slices}, swizzle_of(view->swizzle)));
    });
}

word bragi_texture_write(object texture, const bragi_region *region, word, const void *bytes, word length) {
    return reported([&] {
        if (const auto astc = Astc::format_of(region->format)) {
            // Apple: "only write to block-aligned regions".
            if (region->origin[0] % astc.width || region->origin[1] % astc.height) throw std::runtime_error("the region must begin with a block of the texture");
            const auto pixels = Astc::decode(astc, region->size, bytes, length, region->row_bytes, region->image_bytes);
            const word row = region->size[0] * 4, image = region->size[2] > 1 ? row * region->size[1] : 0;
            get<Indium::Texture>(texture)->replaceRegion({origin_of(region->origin), size_of(region->size)}, region->level, region->slice,
                                                         pixels.data(), row, image);
            return;
        }
        get<Indium::Texture>(texture)->replaceRegion({origin_of(region->origin), size_of(region->size)}, region->level, region->slice,
                                                     bytes, region->row_bytes, region->image_bytes);
    });
}

word bragi_texture_read(object texture, const bragi_region *region, word, void *bytes, word) {
    return reported([&] {
        if (Astc::format_of(region->format)) throw std::runtime_error("Idunn cannot read an ASTC texture back");
        get<Indium::Texture>(texture)->getBytes({origin_of(region->origin), size_of(region->size)}, region->level, region->slice, bytes,
                                                region->row_bytes, region->image_bytes);
    });
}

// ---- Heaps ----

object bragi_heap(object device, const struct bragi_heap *heap, word) {
    return guarded([&] {
        Indium::HeapDescriptor descriptor;
        descriptor.size = heap->size;
        // The options hold three small numbers, as in Metal.
        descriptor.cpuCacheMode = as<Indium::CPUCacheMode>(heap->options & 15);
        descriptor.storageMode = as<Indium::StorageMode>(heap->options >> 4 & 15);
        descriptor.hazardTrackingMode = as<Indium::HazardTrackingMode>(heap->options >> 8 & 3);
        descriptor.type = as<Indium::HeapType>(heap->type);
        return give(get<Indium::Device>(device)->newHeap(descriptor));
    });
}

word bragi_heap_size(object number, word which, word alignment) {
    return guarded([&]() -> word {
        const auto &heap = get<Indium::Heap>(number);
        switch (which) {
        case BRAGI_HEAP_SIZE: return heap->size();
        case BRAGI_HEAP_USED: return heap->usedSize();
        case BRAGI_HEAP_ALLOCATED: return heap->currentAllocatedSize();
        case BRAGI_HEAP_AVAILABLE: return heap->maxAvailableSize(alignment);
        default: return 0;
        }
    });
}

word bragi_heap_needs_buffer(object device, word length, word options, bragi_size_and_align *needs) {
    return reported([&] {
        const auto found = get<Indium::Device>(device)->heapBufferSizeAndAlign(length, as<Indium::ResourceOptions>(options));
        *needs = {found.size, found.align};
    });
}

word bragi_heap_needs_texture(object device, const struct bragi_texture *texture, word, bragi_size_and_align *needs) {
    return reported([&] {
        const auto found = get<Indium::Device>(device)->heapTextureSizeAndAlign(texture_of(*texture));
        *needs = {found.size, found.align};
    });
}

object bragi_heap_buffer(object number, word length, word options, word offset) {
    return guarded([&] {
        const auto &heap = get<Indium::Heap>(number);
        const auto own = as<Indium::ResourceOptions>(options);
        return give(offset == ~word{0} ? heap->newBuffer(length, own) : heap->newBuffer(length, own, offset));
    });
}

object bragi_heap_texture(object number, const struct bragi_texture *texture, word, word offset) {
    return guarded([&] {
        const auto &heap = get<Indium::Heap>(number);
        const auto descriptor = texture_of(*texture);
        return give(offset == ~word{0} ? heap->newTexture(descriptor) : heap->newTexture(descriptor, offset));
    });
}

word bragi_make_aliasable(object resource) {
    return reported([&] { get_resource(resource)->makeAliasable(); });
}

// ---- Shaders and states ----

object bragi_library(object device, const void *data, word length) {
    std::string error;
    auto library = guarded([&]() -> object {
        auto shaders = std::make_shared<Shaders>();
        shaders->device = get<Indium::Device>(device);
        shaders->compiled = shaders->device->newLibrary(data, length, &error);
        return shaders->compiled ? give(std::move(shaders)) : 0;
    });
    if (!library && last_error.empty()) last_error = error;
    return library;
}

object bragi_library_source(object device, const char *text, word length) {
    return guarded([&] {
        auto shaders = std::make_shared<Shaders>();
        shaders->device = get<Indium::Device>(device);
        shaders->source.emplace(std::string(text, length));
        return give(std::move(shaders));
    });
}

const char *bragi_library_name(object library, word index) {
    thread_local std::string name;
    const auto names = get<Shaders>(library)->names();
    if (index >= names.size()) return nullptr;
    name = names[index];
    return name.c_str();
}

object bragi_function_named(object library, const char *name, const bragi_constant *constants, word size) {
    std::string error;
    auto function = guarded([&]() -> object {
        const auto &from = get<Shaders>(library);
        Indium::FunctionConstantValues values;
        std::vector<Compiler::Constant> list;
        for (word i = 0; constants && i < size / sizeof *constants; i++) {
            const auto &constant = constants[i];
            const auto type = constant_type(constant.type);
            if (!type) throw std::runtime_error("unknown type of a function constant: " + std::to_string(constant.type));
            const std::vector<uint64_t> numbers(constant.values, constant.values + constant.count);
            if (from->source) {
                list.push_back({constant.name, constant.index, *type, numbers});
            } else if (constant.name[0]) {
                values.setVectorValue(constant.name, *type, numbers);
            } else {
                values.setVectorValue(constant.index, *type, numbers);
            }
        }
        if (from->source) return give(from->compile(name, constants ? &list : nullptr));
        auto made = constants ? from->compiled->newFunction(name, values, &error) : from->compiled->newFunction(name);
        return made ? give(std::make_shared<Function>(Function{std::move(made), name})) : 0;
    });
    if (!function && last_error.empty()) last_error = error;
    return function;
}

word bragi_function_type(object function) {
    return guarded([&] { return static_cast<word>(get<Function>(function)->value->functionType()); });
}

object bragi_render_pipeline(object device, const struct bragi_render_pipeline *pipeline, word) {
    return guarded([&] {
        Indium::RenderPipelineDescriptor descriptor{};
        descriptor.vertexFunction = function_of(pipeline->vertex);
        descriptor.fragmentFunction = function_of(pipeline->fragment);
        for (const auto &blend : pipeline->colors) {
            Indium::RenderPipelineColorAttachmentDescriptor color{};
            color.pixelFormat = as<Indium::PixelFormat>(blend.format);
            color.writeMask = as<Indium::ColorWriteMask>(blend.write_mask);
            color.blendingEnabled = blend.is_enabled;
            color.sourceRGBBlendFactor = as<Indium::BlendFactor>(blend.source_color);
            color.destinationRGBBlendFactor = as<Indium::BlendFactor>(blend.target_color);
            color.rgbBlendOperation = as<Indium::BlendOperation>(blend.color_operation);
            color.sourceAlphaBlendFactor = as<Indium::BlendFactor>(blend.source_alpha);
            color.destinationAlphaBlendFactor = as<Indium::BlendFactor>(blend.target_alpha);
            color.alphaBlendOperation = as<Indium::BlendOperation>(blend.alpha_operation);
            descriptor.colorAttachments.push_back(color);
        }
        descriptor.depthAttachmentPixelFormat = as<Indium::PixelFormat>(pipeline->depth_format);
        descriptor.stencilAttachmentPixelFormat = as<Indium::PixelFormat>(pipeline->stencil_format);
        descriptor.rasterSampleCount = pipeline->samples;
        descriptor.inputPrimitiveTopology = as<Indium::PrimitiveTopologyClass>(pipeline->topology);
        descriptor.alphaToCoverageEnabled = pipeline->alpha_to_coverage;
        descriptor.alphaToOneEnabled = pipeline->alpha_to_one;
        descriptor.rasterizationEnabled = pipeline->rasterizes;
        if (pipeline->has_vertices) {
            Indium::VertexDescriptor vertices;
            for (size_t i = 0; i < BRAGI_VERTEX_SLOTS; i++) {
                const auto &attribute = pipeline->attributes[i];
                if (!attribute.format) continue;
                vertices.attributes[i] = {as<Indium::VertexFormat>(attribute.format), attribute.offset, attribute.buffer};
                const auto &layout = pipeline->layouts[attribute.buffer];
                vertices.layouts[attribute.buffer] = {layout.stride, as<Indium::VertexStepFunction>(layout.step), layout.rate};
            }
            descriptor.vertexDescriptor = vertices;
        }
        return give(get<Indium::Device>(device)->newRenderPipelineState(descriptor));
    });
}

object bragi_compute_pipeline(object device, const struct bragi_compute_pipeline *pipeline, word) {
    return guarded([&] {
        Indium::ComputePipelineDescriptor descriptor;
        descriptor.computeFunction = function_of(pipeline->function);
        descriptor.threadGroupSizeIsMultipleOfThreadExecutionWidth = pipeline->is_multiple_of_width;
        descriptor.maxTotalThreadsPerThreadgroup = pipeline->threads;
        return give(get<Indium::Device>(device)->newComputePipelineState(descriptor, Indium::PipelineOption::None, nullptr));
    });
}

word bragi_compute_facts(object number, struct bragi_compute_facts *facts, word) {
    return reported([&] {
        const auto &pipeline = get<Indium::ComputePipelineState>(number);
        *facts = {pipeline->maxTotalThreadsPerThreadgroup(), pipeline->threadExecutionWidth(), pipeline->staticThreadgroupMemoryLength()};
    });
}

object bragi_sampler(object device, const struct bragi_sampler *sampler, word) {
    return guarded([&] {
        Indium::SamplerDescriptor descriptor;
        descriptor.minFilter = as<Indium::SamplerMinMagFilter>(sampler->min_filter);
        descriptor.magFilter = as<Indium::SamplerMinMagFilter>(sampler->mag_filter);
        descriptor.mipFilter = as<Indium::SamplerMipFilter>(sampler->mip_filter);
        descriptor.sAddressMode = as<Indium::SamplerAddressMode>(sampler->s);
        descriptor.tAddressMode = as<Indium::SamplerAddressMode>(sampler->t);
        descriptor.rAddressMode = as<Indium::SamplerAddressMode>(sampler->r);
        descriptor.borderColor = as<Indium::SamplerBorderColor>(sampler->border);
        descriptor.compareFunction = as<Indium::CompareFunction>(sampler->compare);
        descriptor.maxAnisotropy = sampler->anisotropy;
        descriptor.normalizedCoordinates = sampler->is_normalized;
        descriptor.lodMinClamp = static_cast<float>(sampler->min_level);
        descriptor.lodMaxClamp = static_cast<float>(sampler->max_level);
        return give(get<Indium::Device>(device)->newSamplerState(descriptor));
    });
}

object bragi_depth_stencil(object device, const struct bragi_depth_stencil *state, word) {
    return guarded([&] {
        Indium::DepthStencilDescriptor descriptor;
        descriptor.depthCompareFunction = as<Indium::CompareFunction>(state->compare);
        descriptor.depthWriteEnabled = state->writes;
        if (state->has_front) descriptor.frontFaceStencil = stencil_of(state->front);
        if (state->has_back) descriptor.backFaceStencil = stencil_of(state->back);
        return give(get<Indium::Device>(device)->newDepthStencilState(descriptor));
    });
}

// ---- Command buffers ----

object bragi_queue(object device) {
    return guarded([&] { return give(get<Indium::Device>(device)->newCommandQueue()); });
}

object bragi_commands(object queue) {
    return guarded([&]() -> object {
        auto value = get<Indium::CommandQueue>(queue)->commandBuffer();
        if (!value) return 0;
        auto commands = new Commands;
        commands->value = std::move(value);
        return reinterpret_cast<object>(static_cast<Object *>(commands));
    });
}

word bragi_enqueue(object commands) {
    return reported([&] { commands_of(commands)->value->enqueue(); });
}

word bragi_commit(object number) {
    return reported([&] {
        auto commands = commands_of(number);
        commands->value->addCompletedHandler([state = commands->state](Shared<Indium::CommandBuffer>) {
            std::lock_guard lock(state->mutex);
            state->done = true;
            if (state->event >= 0) eventfd_write(state->event, 1);
        });
        commands->value->commit();
    });
}

word bragi_is_complete(object number) {
    auto &state = *commands_of(number)->state;
    std::lock_guard lock(state.mutex);
    return state.done;
}

int bragi_wait(object number) {
    auto &state = *commands_of(number)->state;
    std::lock_guard lock(state.mutex);
    if (state.done) return -1;
    if (state.event < 0) state.event = eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);
    return state.event;
}

// ---- Encoders ----

object bragi_render(object commands, const bragi_render_pass *pass, word) {
    return guarded([&] {
        Indium::RenderPassDescriptor descriptor;
        for (const auto &attachment : pass->colors) {
            Indium::RenderPassColorAttachmentDescriptor color;
            fill_attachment(color, attachment);
            color.clearColor = {attachment.clear[0], attachment.clear[1], attachment.clear[2], attachment.clear[3]};
            descriptor.colorAttachments.push_back(color);
        }
        if (pass->depth.texture) {
            Indium::RenderPassDepthAttachmentDescriptor depth;
            fill_attachment(depth, pass->depth);
            depth.clearDepth = pass->depth.clear[0];
            depth.depthResolveFilter = as<Indium::MultisampleDepthResolveFilter>(pass->depth.filter);
            descriptor.depthAttachment = depth;
        }
        if (pass->stencil.texture) {
            Indium::RenderPassStencilAttachmentDescriptor stencil;
            fill_attachment(stencil, pass->stencil);
            stencil.clearStencil = static_cast<uint32_t>(pass->stencil.clear[0]);
            stencil.stencilResolveFilter = as<Indium::MultisampleStencilResolveFilter>(pass->stencil.filter);
            descriptor.stencilAttachment = stencil;
        }
        descriptor.visibilityResultBuffer = get<Indium::Buffer>(pass->visibility);
        descriptor.renderTargetArrayLength = pass->slices;
        descriptor.defaultRasterSampleCount = pass->samples;
        descriptor.renderTargetWidth = pass->width;
        descriptor.renderTargetHeight = pass->height;
        return give_encoder(&Encoder::render, commands_of(commands)->value->renderCommandEncoder(descriptor));
    });
}

object bragi_compute(object commands, word type) {
    return guarded([&] {
        return give_encoder(&Encoder::compute, commands_of(commands)->value->computeCommandEncoder(as<Indium::DispatchType>(type)));
    });
}

object bragi_blit(object commands) {
    return guarded([&] { return give_encoder(&Encoder::blit, commands_of(commands)->value->blitCommandEncoder()); });
}

word bragi_end(object number) {
    return reported([&] {
        auto &encoder = encoder_of(number);
        if (encoder.render) encoder.render->endEncoding();
        if (encoder.compute) encoder.compute->endEncoding();
        if (encoder.blit) encoder.blit->endEncoding();
    });
}

word bragi_bind(object number, word stage, word kind, object bound, word offset, word index) {
    return reported([&] {
        auto &encoder = encoder_of(number);
        auto &render = encoder.render;
        auto &compute = encoder.compute;
        const auto pick = [&](auto vertex, auto fragment, auto kernel) {
            stage == BRAGI_VERTEX ? vertex() : stage == BRAGI_FRAGMENT ? fragment() : kernel();
        };
        switch (kind) {
        case BRAGI_BUFFER: {
            const auto &buffer = get<Indium::Buffer>(bound);
            pick([&] { render->setVertexBuffer(buffer, offset, index); }, [&] { render->setFragmentBuffer(buffer, offset, index); },
                 [&] { compute->setBuffer(buffer, offset, index); });
            break;
        }
        case BRAGI_BUFFER_OFFSET:
            pick([&] { render->setVertexBufferOffset(offset, index); }, [&] { render->setFragmentBufferOffset(offset, index); },
                 [&] { compute->setBufferOffset(offset, index); });
            break;
        case BRAGI_TEXTURE: {
            const auto &texture = get<Indium::Texture>(bound);
            pick([&] { render->setVertexTexture(texture, index); }, [&] { render->setFragmentTexture(texture, index); },
                 [&] { compute->setTexture(texture, index); });
            break;
        }
        case BRAGI_SAMPLER: {
            const auto &sampler = get<Indium::SamplerState>(bound);
            pick([&] { render->setVertexSamplerState(sampler, index); }, [&] { render->setFragmentSamplerState(sampler, index); },
                 [&] { compute->setSamplerState(sampler, index); });
            break;
        }
        case BRAGI_PIPELINE:
            if (render) {
                render->setRenderPipelineState(get<Indium::RenderPipelineState>(bound));
            } else {
                compute->setComputePipelineState(get<Indium::ComputePipelineState>(bound));
            }
            break;
        }
    });
}

word bragi_bind_bytes(object number, word stage, const void *bytes, word length, word index) {
    return reported([&] {
        auto &encoder = encoder_of(number);
        if (stage == BRAGI_VERTEX) encoder.render->setVertexBytes(bytes, length, index);
        if (stage == BRAGI_FRAGMENT) encoder.render->setFragmentBytes(bytes, length, index);
        if (stage == BRAGI_KERNEL) encoder.compute->setBytes(bytes, length, index);
    });
}

word bragi_bind_sampler(object number, word stage, object bound, word index, const float *levels, word) {
    return reported([&] {
        auto &encoder = encoder_of(number);
        const auto &sampler = get<Indium::SamplerState>(bound);
        if (stage == BRAGI_VERTEX) encoder.render->setVertexSamplerState(sampler, levels[0], levels[1], index);
        if (stage == BRAGI_FRAGMENT) encoder.render->setFragmentSamplerState(sampler, levels[0], levels[1], index);
        if (stage == BRAGI_KERNEL) encoder.compute->setSamplerState(sampler, levels[0], levels[1], index);
    });
}

word bragi_use(object number, object used, word usage, word stages) {
    return reported([&] {
        auto &encoder = encoder_of(number);
        if (encoder.compute) {
            encoder.compute->useResource(get_resource(used), as<Indium::ResourceUsage>(usage));
        } else if (stages) {
            encoder.render->useResource(get_resource(used), as<Indium::ResourceUsage>(usage), as<Indium::RenderStages>(stages));
        } else {
            encoder.render->useResource(get_resource(used), as<Indium::ResourceUsage>(usage));
        }
    });
}

word bragi_barrier(object number, word scope, word after, word before) {
    return reported([&] {
        auto &encoder = encoder_of(number);
        if (encoder.compute) {
            encoder.compute->memoryBarrier(as<Indium::BarrierScope>(scope));
        } else {
            encoder.render->memoryBarrier(as<Indium::BarrierScope>(scope), as<Indium::RenderStages>(after), as<Indium::RenderStages>(before));
        }
    });
}

word bragi_set(object number, word setting, word value, word second) {
    return reported([&] {
        auto &encoder = *encoder_of(number).render;
        switch (setting) {
        case BRAGI_CULL_MODE: encoder.setCullMode(as<Indium::CullMode>(value)); break;
        case BRAGI_WINDING: encoder.setFrontFacingWinding(as<Indium::Winding>(value)); break;
        case BRAGI_FILL_MODE: encoder.setTriangleFillMode(as<Indium::TriangleFillMode>(value)); break;
        case BRAGI_DEPTH_CLIP_MODE: encoder.setDepthClipMode(as<Indium::DepthClipMode>(value)); break;
        case BRAGI_DEPTH_STENCIL: encoder.setDepthStencilState(get<Indium::DepthStencilState>(value)); break;
        case BRAGI_STENCIL_REFERENCE:
            encoder.setStencilReferenceValue(static_cast<uint32_t>(value), static_cast<uint32_t>(second));
            break;
        case BRAGI_VISIBILITY: encoder.setVisibilityResultMode(as<Indium::VisibilityResultMode>(value), second); break;
        case BRAGI_COLOR_STORE: encoder.setColorStoreAction(as<Indium::StoreAction>(value), second); break;
        case BRAGI_DEPTH_STORE: encoder.setDepthStoreAction(as<Indium::StoreAction>(value)); break;
        case BRAGI_STENCIL_STORE: encoder.setStencilStoreAction(as<Indium::StoreAction>(value)); break;
        }
    });
}

word bragi_set_numbers(object number, word setting, const double *numbers, word count) {
    return reported([&] {
        auto &encoder = *encoder_of(number).render;
        const auto real = [&](word index) { return static_cast<float>(numbers[index]); };
        switch (setting) {
        case BRAGI_VIEWPORTS: {
            static_assert(sizeof(Indium::Viewport) == 6 * sizeof(double));
            std::vector<Indium::Viewport> viewports(count / 6);
            std::memcpy(viewports.data(), numbers, viewports.size() * sizeof(Indium::Viewport));
            encoder.setViewports(viewports);
            break;
        }
        case BRAGI_SCISSORS: {
            std::vector<Indium::ScissorRect> scissors(count / 4);
            for (size_t i = 0; i < scissors.size(); i++) {
                scissors[i].x = static_cast<size_t>(numbers[4 * i]);
                scissors[i].y = static_cast<size_t>(numbers[4 * i + 1]);
                scissors[i].width = static_cast<size_t>(numbers[4 * i + 2]);
                scissors[i].height = static_cast<size_t>(numbers[4 * i + 3]);
            }
            encoder.setScissorRects(scissors);
            break;
        }
        case BRAGI_BLEND_COLOR: encoder.setBlendColor(real(0), real(1), real(2), real(3)); break;
        case BRAGI_DEPTH_BIAS: encoder.setDepthBias(real(0), real(1), real(2)); break;
        case BRAGI_DEPTH_BOUNDS: encoder.setDepthTestBounds(real(0), real(1)); break;
        }
    });
}

word bragi_draw(object number, const struct bragi_draw *draw, word) {
    return reported([&] {
        auto &encoder = *encoder_of(number).render;
        const auto primitive = as<Indium::PrimitiveType>(draw->primitive);
        const auto index_type = as<Indium::IndexType>(draw->index_type);
        const auto &indices = get<Indium::Buffer>(draw->index_buffer);
        const auto &arguments = get<Indium::Buffer>(draw->arguments);
        if (arguments && indices) {
            encoder.drawIndexedPrimitives(primitive, index_type, indices, draw->index_offset, arguments, draw->arguments_offset);
        } else if (arguments) {
            encoder.drawPrimitives(primitive, arguments, draw->arguments_offset);
        } else if (indices) {
            encoder.drawIndexedPrimitives(primitive, draw->count, index_type, indices, draw->index_offset, draw->instances,
                                          draw->base_vertex, draw->first_instance);
        } else {
            encoder.drawPrimitives(primitive, draw->start, draw->count, draw->instances, draw->first_instance);
        }
    });
}

word bragi_dispatch(object number, const struct bragi_dispatch *dispatch, word) {
    return reported([&] {
        auto &encoder = *encoder_of(number).compute;
        const auto grid = size_of(dispatch->grid), group = size_of(dispatch->group);
        if (dispatch->arguments) {
            encoder.dispatchThreadgroups(get<Indium::Buffer>(dispatch->arguments), dispatch->arguments_offset, group);
        } else if (dispatch->in_threads) {
            encoder.dispatchThreads(grid, group);
        } else {
            encoder.dispatchThreadgroups(grid, group);
        }
    });
}

word bragi_group_memory(object number, word length, word index) {
    return reported([&] { encoder_of(number).compute->setThreadgroupMemoryLength(length, index); });
}

word bragi_copy(object number, const struct bragi_copy *copy, word) {
    return reported([&] {
        auto &encoder = *encoder_of(number).blit;
        const auto &from = copy->from, &to = copy->to;
        const auto size = size_of(copy->size);
        const auto options = as<Indium::BlitOption>(copy->options);
        const auto &from_buffer = get<Indium::Buffer>(from.buffer), &to_buffer = get<Indium::Buffer>(to.buffer);
        const auto &from_texture = get<Indium::Texture>(from.texture), &to_texture = get<Indium::Texture>(to.texture);
        if ((from_buffer && Astc::format_of(to.format)) || (to_buffer && Astc::format_of(from.format))) {
            throw std::runtime_error("Idunn cannot copy between a buffer and an ASTC texture");
        }
        if (from_buffer && to_buffer) {
            encoder.copy(from_buffer, from.offset, to_buffer, to.offset, size.width);
        } else if (from_buffer) {
            encoder.copy(from_buffer, from.offset, from.row_bytes, from.image_bytes, size, to_texture, to.slice, to.level,
                         origin_of(to.origin), options);
        } else if (to_buffer) {
            encoder.copy(from_texture, from.slice, from.level, origin_of(from.origin), size, to_buffer, to.offset, to.row_bytes,
                         to.image_bytes, options);
        } else if (size.width) {
            encoder.copy(from_texture, from.slice, from.level, origin_of(from.origin), size, to_texture, to.slice, to.level,
                         origin_of(to.origin));
        } else if (copy->slices) {
            encoder.copy(from_texture, from.slice, from.level, to_texture, to.slice, to.level, copy->slices, copy->levels);
        } else {
            encoder.copy(from_texture, to_texture);
        }
    });
}

word bragi_fill(object number, object buffer, word start, word length, word value) {
    return reported(
        [&] { encoder_of(number).blit->fillBuffer(get<Indium::Buffer>(buffer), {start, length}, static_cast<uint8_t>(value)); });
}

word bragi_mipmaps(object number, object texture) {
    return reported([&] { encoder_of(number).blit->generateMipmapsForTexture(get<Indium::Texture>(texture)); });
}

word bragi_synchronize(object number, object synchronized) {
    return reported([&] {
        auto &encoder = *encoder_of(number).blit;
        const auto resource = get_resource(synchronized);
        if (auto buffer = std::dynamic_pointer_cast<Indium::Buffer>(resource)) encoder.synchronize(buffer);
        if (auto texture = std::dynamic_pointer_cast<Indium::Texture>(resource)) encoder.synchronize(texture);
    });
}

// For Source/HostMetal.rs: a picture for GTK, which keeps its memory until GTK gives it back.
void *bragi_picture_take(object texture, bragi_picture *facts) {
    const auto *shared = texture ? dynamic_cast<SharedTexture *>(object_of(texture)) : nullptr;
    if (!shared) return nullptr;
    *facts = shared->picture->facts();
    shared->picture->users++;
    return new Shared<Picture>(shared->picture);
}
void bragi_picture_give_back(void *taken) {
    const auto *picture = static_cast<Shared<Picture> *>(taken);
    (*picture)->users--;
    delete picture;
}

// The function with a number in Bridge.def, for Source/HostMetal.rs.
const void *bragi_function(size_t number) {
    static const void *const functions[] = {
#define BRIDGED(name, signature) reinterpret_cast<const void *>(name),
#include "../Bridge.def"
#undef BRIDGED
    };
    return number < sizeof functions / sizeof *functions ? functions[number] : nullptr;
}
}
