// The way from the guest's Metal to the host, and what our objects share.
#pragma once

#include "Metal.h"

enum {
#define BRIDGED(name, signature) number_##name,
#include "Bridge.def"
#undef BRIDGED
};

// Call a function of Bridge.def with up to six integers.
#define HOST(name, ...) bragi_call(number_##name, (const word[6]){__VA_ARGS__}, NULL, 0)
// The same for one that returns text. The result is nil if there is none.
#define HOST_TEXT(name, ...) bragi_text(number_##name, (const word[6]){__VA_ARGS__})
// A structure and its size.
#define IN(structure) (word) & (structure), sizeof(structure)

word bragi_call(word number, const word *arguments, char *text, size_t size);
NSString *bragi_text(word number, const word *arguments);

@class BragiDevice;

// An object that stands for one of the host's.
@interface BragiObject : NSObject {
    @package
    object host;
    BragiDevice *device;
}
@property(copy) NSString *label;
@property(readonly) id<MTLDevice> device;
// Nil if the number is zero.
- (instancetype)initWithHost:(object)number device:(BragiDevice *)device;
@end

// The host's number for one of our objects, or zero for nil.
static inline object host_of(id value) { return value ? ((BragiObject *)value)->host : 0; }

@interface BragiDevice : BragiObject <IdunnSharingDevice> {
    @package
    struct bragi_device_facts facts;
}
@end
@interface BragiHeap : BragiObject <MTLHeap> {
    @package
    struct bragi_heap values;
    // For shared memory, which the host does not have: how much of it is in use,
    // and where it is if the program chooses the places.
    NSUInteger used;
    unsigned char *start;
}
@end
@interface BragiResource : BragiObject <MTLResource> {
    @package
    NSUInteger options, size;
    BragiHeap *heap;
    NSUInteger heap_offset, heap_size; // the size only if we count it, not the host
    BOOL is_aliasable;
}
@end
@interface BragiBuffer : BragiResource <MTLBuffer> {
    @package
    void *memory;
    NSUInteger length;
}
@end
@interface BragiTexture : BragiResource <IdunnSharedTexture> {
    @package
    struct bragi_texture values;
    // For a texture that uses the memory of another object.
    BragiTexture *parent;
    BragiBuffer *buffer;
    NSUInteger first_level, first_slice, offset, row_bytes;
}
- (instancetype)initWithHost:(object)number device:(BragiDevice *)device values:(const struct bragi_texture *)values;
@end
@interface BragiFunction : BragiObject <MTLFunction> {
    @package
    NSString *name;
}
@end
@interface BragiLibrary : BragiObject <MTLLibrary>
@end
@interface BragiRenderPipeline : BragiObject <MTLRenderPipelineState>
@end
@interface BragiComputePipeline : BragiObject <MTLComputePipelineState> {
    @package
    struct bragi_compute_facts facts;
}
@end
@interface BragiSampler : BragiObject <MTLSamplerState>
@end
@interface BragiDepthStencil : BragiObject <MTLDepthStencilState>
@end
@interface BragiQueue : BragiObject <MTLCommandQueue>
@end
@interface BragiRenderEncoder : BragiObject <MTLRenderCommandEncoder>
@end
@interface BragiComputeEncoder : BragiObject <MTLComputeCommandEncoder> {
    @package
    NSUInteger type;
}
@end
@interface BragiBlitEncoder : BragiObject <MTLBlitCommandEncoder>
@end

BragiBuffer *bragi_make_buffer(BragiDevice *device, NSUInteger length, NSUInteger options) __attribute__((ns_returns_retained));
BragiBuffer *bragi_wrap_memory(BragiDevice *device, void *memory, NSUInteger length, NSUInteger options,
                               void (^deallocator)(void *memory, NSUInteger length)) __attribute__((ns_returns_retained));
BragiHeap *bragi_make_heap(BragiDevice *device, MTLHeapDescriptor *descriptor) __attribute__((ns_returns_retained));
BOOL bragi_is_ios(void); // the program, not the computer
// Give back the memory that the GPU no longer uses.
void bragi_free_memory(void);
// Fill a structure from a descriptor.
void bragi_fill_pipeline(MTLRenderPipelineDescriptor *descriptor, struct bragi_render_pipeline *pipeline);
void bragi_fill_pass(MTLRenderPassDescriptor *descriptor, struct bragi_render_pass *pass);
// Call `body` in a new thread.
void bragi_run_later(void (^body)(void));
// Set `*error` to what went wrong in the last call of this thread.
void bragi_set_error(NSError **error, NSInteger code);
