// The program and its libraries, as they lie in memory. This is the part of
// dyld's interface that only looks at images; nothing is loaded later.
#include "Thread.h"

struct image {
    const struct header *header;
    const char *name;
};

EXPORT struct startup idunn_startup;

// Mach-O (mach-o/loader.h).
struct header {
    uint32_t magic;
    int cpu, cpu_kind;
    uint32_t type;
    uint32_t command_count, command_size;
    uint32_t flags, reserved;
};
struct command {
    uint32_t kind, size;
};
struct section {
    char name[16], segment[16];
    uint64_t address, size;
    uint32_t offset, alignment, relocations, relocation_count, flags, reserved[3];
};
struct segment {
    struct command command;
    char name[16];
    uint64_t address, size, file_offset, file_size;
    int maximum_protection, protection;
    uint32_t section_count, flags;
    struct section sections[];
};
enum { LC_SEGMENT_64 = 0x19 };

typedef void image_function(const struct header *header, intptr_t slide);
typedef void start_function(const struct header *header);

// Names fill their 16 bytes, with no zero if they are that long.
static const struct segment *find_segment(const struct header *header, const char *name) {
    const char *at = (const char *)(header + 1);
    for (uint32_t i = 0; i < header->command_count; i++) {
        const struct segment *segment = (const struct segment *)at;
        if (segment->command.kind == LC_SEGMENT_64 && strncmp(segment->name, name, 16) == 0) {
            return segment;
        }
        at += segment->command.size;
    }
    return NULL;
}

static intptr_t slide_of(const struct header *header) {
    const struct segment *text = find_segment(header, "__TEXT");
    return text ? (intptr_t)((uint64_t)header - text->address) : 0;
}

EXPORT void *getsegmentdata(const struct header *header, const char *name, unsigned long *size) {
    const struct segment *segment = find_segment(header, name);
    *size = segment ? segment->size : 0;
    return segment ? (void *)(segment->address + (uint64_t)slide_of(header)) : NULL;
}

EXPORT void *getsectiondata(const struct header *header, const char *segment_name,
                            const char *section_name, unsigned long *size) {
    const struct segment *segment = find_segment(header, segment_name);
    for (uint32_t i = 0; segment && i < segment->section_count; i++) {
        const struct section *section = &segment->sections[i];
        if (strncmp(section->name, section_name, 16) == 0) {
            *size = section->size;
            return (void *)(section->address + (uint64_t)slide_of(header));
        }
    }
    *size = 0;
    return NULL;
}

EXPORT uint32_t _dyld_image_count(void) { return (uint32_t)idunn_startup.image_count; }

EXPORT const struct header *_dyld_get_image_header(uint32_t index) {
    return index < idunn_startup.image_count ? idunn_startup.images[index].header : NULL;
}

EXPORT intptr_t _dyld_get_image_vmaddr_slide(uint32_t index) {
    return index < idunn_startup.image_count ? slide_of(idunn_startup.images[index].header) : 0;
}

EXPORT const char *_dyld_get_image_name(uint32_t index) {
    return index < idunn_startup.image_count ? idunn_startup.images[index].name : NULL;
}

// The function is called for the images that are there, which are all.
EXPORT void _dyld_register_func_for_add_image(image_function *function) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        function(_dyld_get_image_header(i), _dyld_get_image_vmaddr_slide(i));
    }
}
EXPORT void _dyld_register_func_for_remove_image(image_function *function) { (void)function; }

// The loader puts a call of this before the start functions of every image but
// libSystem. libobjc sends +load then.
static start_function *on_image_start;
EXPORT void idunn_on_image_start(start_function *function) { on_image_start = function; }
EXPORT void idunn_image_starts(void) {
    static size_t position;
    const struct image *image = &idunn_startup.images[idunn_startup.start_order[position++]];
    if (on_image_start) on_image_start(image->header);
}

// No library can be loaded later, which programs have to expect of any name.
static const char *load_error;
EXPORT void *dlopen(const char *path, int mode) {
    (void)path;
    (void)mode;
    load_error = "Idunn cannot load libraries after the start";
    return NULL;
}
EXPORT void *dlsym(void *library, const char *name) {
    (void)library;
    (void)name;
    load_error = "Idunn cannot look up symbols after the start";
    return NULL;
}
EXPORT int dlclose(void *library) {
    (void)library;
    return 0;
}
EXPORT char *dlerror(void) {
    const char *error = load_error;
    load_error = NULL;
    return (char *)error;
}
