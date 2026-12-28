// What Bragi's two halves hand to each other. The guest's compiler and the
// host's lay these out alike, because every field has eight bytes. Constants
// are Metal's own. An `object` is one of the host's, or zero.
#pragma once

typedef unsigned long word;
typedef word object;

enum { BRAGI_COLORS = 8, BRAGI_VERTEX_SLOTS = 31, BRAGI_NAME_SIZE = 200 };

enum bragi_stage { BRAGI_VERTEX, BRAGI_FRAGMENT, BRAGI_KERNEL };
enum bragi_binding { BRAGI_BUFFER, BRAGI_BUFFER_OFFSET, BRAGI_TEXTURE, BRAGI_SAMPLER, BRAGI_PIPELINE };
// For bragi_set, and from BRAGI_VIEWPORTS on for bragi_set_numbers.
enum bragi_setting {
    BRAGI_CULL_MODE,
    BRAGI_WINDING,
    BRAGI_FILL_MODE,
    BRAGI_DEPTH_CLIP_MODE,
    BRAGI_DEPTH_STENCIL,
    BRAGI_STENCIL_REFERENCE,
    BRAGI_VISIBILITY,
    BRAGI_COLOR_STORE,
    BRAGI_DEPTH_STORE,
    BRAGI_STENCIL_STORE,
    BRAGI_VIEWPORTS,
    BRAGI_SCISSORS,
    BRAGI_BLEND_COLOR,
    BRAGI_DEPTH_BIAS,
    BRAGI_DEPTH_BOUNDS,
};

struct bragi_device_facts {
    word identity, is_integrated, is_software, has_depth24_stencil8;
    word buffer_length, memory, group_memory, group_threads[3];
};

struct bragi_texture {
    word type, format, width, height, depth, levels, samples, slices, options, usage, optimized;
    word swizzle[4];
};
struct bragi_view {
    word format, type, first_level, levels, first_slice, slices;
    word swizzle[4];
};
struct bragi_region {
    word origin[3], size[3], level, slice, row_bytes, image_bytes, format; // the texture's
};

struct bragi_heap {
    word size, options, type;
};
enum bragi_heap_size { BRAGI_HEAP_SIZE, BRAGI_HEAP_USED, BRAGI_HEAP_ALLOCATED, BRAGI_HEAP_AVAILABLE };
struct bragi_size_and_align {
    word size, align;
};

// A function constant is found by its name, or by its index if it has none.
struct bragi_constant {
    word index, type, count, values[4];
    char name[BRAGI_NAME_SIZE];
};

struct bragi_blend {
    word format, write_mask, is_enabled;
    word source_color, target_color, color_operation, source_alpha, target_alpha, alpha_operation;
};
struct bragi_attribute {
    word format, offset, buffer;
};
struct bragi_layout {
    word stride, step, rate;
};
struct bragi_render_pipeline {
    object vertex, fragment;
    struct bragi_blend colors[BRAGI_COLORS];
    word depth_format, stencil_format, samples, topology;
    word alpha_to_coverage, alpha_to_one, rasterizes, has_vertices;
    struct bragi_attribute attributes[BRAGI_VERTEX_SLOTS];
    struct bragi_layout layouts[BRAGI_VERTEX_SLOTS];
};
struct bragi_compute_pipeline {
    object function;
    word is_multiple_of_width, threads;
};
struct bragi_compute_facts {
    word threads, width, group_memory;
};

struct bragi_sampler {
    word min_filter, mag_filter, mip_filter, s, t, r, border, compare, anisotropy, is_normalized;
    double min_level, max_level;
};
struct bragi_stencil {
    word compare, fail, depth_fail, pass, read_mask, write_mask;
};
struct bragi_depth_stencil {
    word compare, writes, has_front, has_back;
    struct bragi_stencil front, back;
};

struct bragi_attachment {
    object texture;
    word level, slice, plane;
    object resolve;
    word resolve_level, resolve_slice, resolve_plane;
    word load, store, store_options, filter;
    double clear[4];
};
struct bragi_render_pass {
    struct bragi_attachment colors[BRAGI_COLORS], depth, stencil;
    object visibility;
    word slices, samples, width, height;
};

struct bragi_draw {
    word primitive, start, count, instances, first_instance;
    // For draws with an index buffer.
    word index_type;
    object index_buffer;
    word index_offset;
    long base_vertex;
    // Where the numbers are, if the GPU reads them itself.
    object arguments;
    word arguments_offset;
};
struct bragi_dispatch {
    // `grid` counts threads instead of groups of threads.
    word in_threads, grid[3], group[3];
    object arguments;
    word arguments_offset;
};

// One side of a copy: a place in a buffer, or in a texture.
struct bragi_place {
    object buffer;
    word offset, row_bytes, image_bytes;
    object texture;
    word slice, level, origin[3], format;
};
struct bragi_copy {
    struct bragi_place from, to;
    // For two buffers only the first number, in bytes. All zeros copy whole
    // slices and levels of a texture, or all of it.
    word size[3];
    word slices, levels, options;
};
