// The program and its libraries, as they lie in memory, and dlopen. The host
// (Source/LateLibraries.rs) finds and maps libraries. What follows after that is
// here, in dyld's order.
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
enum { LC_SEGMENT_64 = 0x19, LC_VERSION_MIN_IPHONEOS = 0x25, LC_BUILD_VERSION = 0x32 };

typedef void image_function(const struct header *header, intptr_t slide);
typedef void start_function(const struct header *header);
// The images from the first index up to the second one, without that.
typedef void images_function(uint32_t first, uint32_t end);

// dlfcn.h.
#define RTLD_FIRST 0x100
#define RTLD_DEFAULT ((void *)-2)
#define RTLD_MAIN_ONLY ((void *)-5)
struct dl_info {
    const char *file;
    const void *header;
    const char *symbol;
    const void *symbol_address;
};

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

// Each table is as long as the count or longer, so the count is read first.
EXPORT uint32_t _dyld_image_count(void) {
    return (uint32_t)__atomic_load_n(&idunn_startup.image_count, __ATOMIC_ACQUIRE);
}
static const struct image *image_at(uint32_t index) {
    if (index >= _dyld_image_count()) return NULL;
    return &__atomic_load_n(&idunn_startup.images, __ATOMIC_ACQUIRE)[index];
}

EXPORT const struct header *_dyld_get_image_header(uint32_t index) {
    const struct image *image = image_at(index);
    return image ? image->header : NULL;
}

EXPORT intptr_t _dyld_get_image_vmaddr_slide(uint32_t index) {
    const struct image *image = image_at(index);
    return image ? slide_of(image->header) : 0;
}

EXPORT const char *_dyld_get_image_name(uint32_t index) {
    const struct image *image = image_at(index);
    return image ? image->name : NULL;
}

// Functions that want to know about every image.
static image_function **added_functions;
static size_t added_function_count;

EXPORT void _dyld_register_func_for_add_image(image_function *function) {
    acquire(&images_lock);
    size_t size = (added_function_count + 1) * sizeof *added_functions;
    image_function **functions = realloc(added_functions, size);
    if (!functions) abort();
    added_functions = functions;
    added_functions[added_function_count++] = function;
    uint32_t count = _dyld_image_count();
    release(&images_lock);
    for (uint32_t i = 0; i < count; i++) {
        function(_dyld_get_image_header(i), _dyld_get_image_vmaddr_slide(i));
    }
}
// Nothing is ever unloaded.
EXPORT void _dyld_register_func_for_remove_image(image_function *function) { (void)function; }

// The loader puts a call of this before the start functions of every image but
// libSystem. libobjc sends +load then.
static start_function *on_image_start;
static images_function *on_new_images;
EXPORT void idunn_on_images(images_function *is_new, start_function *starts) {
    on_new_images = is_new;
    on_image_start = starts;
}
EXPORT void idunn_image_starts(void) {
    static size_t position;
    const struct image *image = &idunn_startup.images[idunn_startup.start_order[position++]];
    if (on_image_start) on_image_start(image->header);
}

// ---- dlopen ----

// Source/LateLibraries.rs fills this if a call loaded something.
struct loaded {
    const struct image *images;
    size_t image_count;
    const struct template *templates;
    size_t template_count;
    size_t first_new, first_template;
    // For each new image its header, the number of start functions, and these.
    const uint64_t *starts;
};
int *_NSGetArgc(void);
char ***_NSGetArgv(void), ***_NSGetEnviron(void);

enum { CALL_OPEN, CALL_SYMBOL, CALL_PREFLIGHT };
enum { ERROR_SIZE = 1024 };
typedef void initializer(int, char **, char **, char **);

struct lock images_lock;
// Held while start functions run, which may call dlopen as well.
static struct lock open_lock;
static struct thread *opener;
static unsigned open_depth;

static void begin_open(void) {
    if (__atomic_load_n(&opener, __ATOMIC_RELAXED) != current_thread()) {
        acquire(&open_lock);
        __atomic_store_n(&opener, current_thread(), __ATOMIC_RELAXED);
    }
    open_depth++;
}
static void end_open(void) {
    if (--open_depth) return;
    __atomic_store_n(&opener, NULL, __ATOMIC_RELAXED);
    release(&open_lock);
}

void lock_images(void) {
    begin_open();
    acquire(&images_lock);
}
void unlock_images(void) {
    release(&images_lock);
    end_open();
}

// Every thread has its own error, and room for it from the first one on.
static char *error_room(void) {
    struct thread *self = current_thread();
    self->has_load_error = 0;
    if (!self->load_error && !(self->load_error = malloc(ERROR_SIZE))) abort();
    return self->load_error;
}

static uint64_t call_host(uint64_t number, const void *first, const void *second, void *caller,
                          void *third, void *fourth, _Bool *is_new) {
    register uint64_t x0 __asm__("x0") = (uint64_t)first;
    register uint64_t x1 __asm__("x1") = (uint64_t)second;
    register void *x2 __asm__("x2") = caller;
    register void *x3 __asm__("x3") = third;
    register void *x4 __asm__("x4") = fourth;
    register uint64_t x5 __asm__("x5") = ERROR_SIZE;
    register uint64_t x16 __asm__("x16") = number;
    __asm__ volatile("svc #0x53"
                     : "+r"(x0), "+r"(x1)
                     : "r"(x2), "r"(x3), "r"(x4), "r"(x5), "r"(x16)
                     : "memory", "cc");
    *is_new = x1 != 0;
    if (!x0) current_thread()->has_load_error = 1;
    return x0;
}

static void start_images(const struct loaded *loaded) {
    // The tables first: others may read them while there are more images.
    acquire(&images_lock);
    __atomic_store_n(&idunn_startup.images, loaded->images, __ATOMIC_RELEASE);
    __atomic_store_n(&idunn_startup.image_count, loaded->image_count, __ATOMIC_RELEASE);
    release(&images_lock);
    add_templates(loaded->templates, loaded->template_count, loaded->first_template);

    if (on_new_images) on_new_images((uint32_t)loaded->first_new, (uint32_t)loaded->image_count);
    for (size_t i = 0;; i++) {
        acquire(&images_lock);
        image_function *function = i < added_function_count ? added_functions[i] : NULL;
        release(&images_lock);
        if (!function) break;
        for (size_t image = loaded->first_new; image < loaded->image_count; image++) {
            const struct header *header = loaded->images[image].header;
            function(header, slide_of(header));
        }
    }
    for (const uint64_t *start = loaded->starts; *start;) {
        if (on_image_start) on_image_start((const struct header *)*start);
        size_t count = start[1];
        start += 2;
        for (size_t i = 0; i < count; i++) {
            char *nothing = NULL;
            ((initializer *)start[i])(*_NSGetArgc(), *_NSGetArgv(), *_NSGetEnviron(), &nothing);
        }
        start += count;
    }
}

EXPORT void *dlopen(const char *path, int mode) {
    void *caller = __builtin_return_address(0);
    char *error = error_room();
    if (!path) return mode & RTLD_FIRST ? RTLD_MAIN_ONLY : RTLD_DEFAULT;
    int saved = errno;
    begin_open();
    struct loaded loaded;
    _Bool is_new;
    uint64_t mode_bits = (unsigned)mode;
    void *handle = (void *)call_host(CALL_OPEN, path, (void *)mode_bits, caller, &loaded, error,
                                     &is_new);
    if (is_new) start_images(&loaded);
    end_open();
    errno = saved;
    return handle;
}

EXPORT _Bool dlopen_preflight(const char *path) {
    void *caller = __builtin_return_address(0);
    char *error = error_room();
    if (!path) return 0;
    _Bool is_new;
    return call_host(CALL_PREFLIGHT, path, NULL, caller, NULL, error, &is_new) != 0;
}

EXPORT void *dlsym(void *library, const char *name) {
    void *caller = __builtin_return_address(0);
    char *error = error_room();
    _Bool is_new;
    // Without a structure the error is one register earlier.
    return (void *)call_host(CALL_SYMBOL, library, name, caller, error, (void *)ERROR_SIZE,
                             &is_new);
}

// The library stays, because nothing tells if its classes are still in use.
EXPORT int dlclose(void *library) {
    char *error = error_room();
    if (library == RTLD_MAIN_ONLY || library == RTLD_DEFAULT) return 0;
    const void *header = (const void *)((uintptr_t)library & ~(uintptr_t)1);
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        if (_dyld_get_image_header(i) == header) return 0;
    }
    snprintf(error, ERROR_SIZE, "dlclose(%p): invalid handle", library);
    current_thread()->has_load_error = 1;
    return -1;
}

EXPORT char *dlerror(void) {
    struct thread *self = current_thread();
    if (!self->has_load_error) return NULL;
    self->has_load_error = 0;
    return self->load_error;
}

// The image that has an address. Idunn does not look for the nearest symbol.
EXPORT int dladdr(const void *address, struct dl_info *info) {
    if (!info) return 0;
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const struct header *header = _dyld_get_image_header(i);
        const char *at = (const char *)(header + 1);
        for (uint32_t k = 0; k < header->command_count; k++) {
            const struct segment *segment = (const struct segment *)at;
            at += segment->command.size;
            if (segment->command.kind != LC_SEGMENT_64 || !segment->maximum_protection) continue;
            uint64_t start = segment->address + (uint64_t)slide_of(header);
            if ((uint64_t)address - start >= segment->size) continue;
            *info = (struct dl_info){_dyld_get_image_name(i), header, NULL, NULL};
            return 1;
        }
    }
    return 0;
}

// ---- Versions ----

enum { MACOS = 1, IOS = 2 };
struct build_version {
    struct command command;
    uint32_t platform, minimum, sdk, tool_count;
};
EXPORT uint32_t dyld_get_active_platform(void) {
    const struct header *header = idunn_startup.images[0].header;
    const char *at = (const char *)(header + 1);
    for (uint32_t i = 0; i < header->command_count; i++) {
        const struct build_version *version = (const struct build_version *)at;
        if (version->command.kind == LC_BUILD_VERSION) return version->platform;
        if (version->command.kind == LC_VERSION_MIN_IPHONEOS) return IOS;
        at += version->command.size;
    }
    return MACOS; // older programs for it have another command
}

static uint32_t own_major(uint32_t platform) {
    return platform == IOS ? 17 : 14; // see SystemInfo.rs and UIKit's Device.m
}
EXPORT int os_system_version_get_current_version(uint32_t parts[3]) {
    parts[0] = own_major(dyld_get_active_platform());
    parts[1] = parts[2] = 0;
    return 0;
}

// For @available: whether the system is at least as new as one of these. A version
// has the first number in the upper half, and a byte for each of the others.
struct system_version {
    uint32_t platform, version;
};
EXPORT _Bool _availability_version_check(uint32_t count, const struct system_version versions[]) {
    uint32_t platform = dyld_get_active_platform();
    uint32_t own = own_major(platform) << 16;
    for (uint32_t i = 0; i < count; i++) {
        if (versions[i].platform == platform) return versions[i].version <= own;
    }
    return 1;
}
