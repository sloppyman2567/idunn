// The heap. Small blocks come from lists of freed blocks, one list for each
// size, and larger ones have a mapping of their own. One lock guards the lists.
#include "LibSystem.h"

// In front of every block. `size` is the usable size, a multiple of 16, with
// the block's state in the low bits.
struct header {
    size_t size;
    void *link; // see the states
};

enum {
    STATE_MASK = 15,
    IN_USE = 10,  // link is unused
    FREED = 5,    // link is the next freed block
    LARGE = 12,   // link is the size of the mapping
    ALIGNED = 9,  // link is the block this one lies in
};

#define FINE_LIMIT 1024     // sizes up to here go in steps of 16
#define SMALL_LIMIT 65536   // sizes up to here share mappings
#define REGION_SIZE 1048576 // what the small blocks are cut from
#define LIST_COUNT (FINE_LIMIT / 16 + 24)

static struct header *lists[LIST_COUNT];
static unsigned char *region, *region_end;
static struct lock heap_lock;

static struct header *header_of(void *pointer) { return (struct header *)pointer - 1; }

// Round up to a block size and choose its list. Above FINE_LIMIT there are
// four sizes for each power of two.
static size_t choose_list(size_t size, size_t *list) {
    if (size <= FINE_LIMIT) {
        size = size ? (size + 15) & ~(size_t)15 : 16;
        *list = size / 16 - 1;
        return size;
    }
    unsigned power = 63 - (unsigned)__builtin_clzll(size - 1); // 10..15
    size_t step = (size_t)1 << (power - 2);
    size = (size + step - 1) & ~(step - 1);
    *list = FINE_LIMIT / 16 + (power - 10) * 4 + (size - ((size_t)1 << power)) / step - 1;
    return size;
}

static void *map(size_t size) {
    void *memory = mmap(NULL, size, PROT_READ_WRITE, MAP_PRIVATE_ANON, -1, 0);
    return memory == MAP_FAILED ? NULL : memory;
}

// `zeroed` tells whether the memory comes straight from the system.
static void *allocate(size_t size, int *zeroed) {
    *zeroed = 1;
    if (size > SMALL_LIMIT) {
        size_t total = size + sizeof(struct header) + 16383;
        if (total < size || total > PTRDIFF_MAX) {
            errno = ENOMEM;
            return NULL;
        }
        total &= ~(size_t)16383;
        struct header *block = map(total);
        if (!block) {
            errno = ENOMEM;
            return NULL;
        }
        *block = (struct header){(total - sizeof *block) | LARGE, (void *)total};
        return block + 1;
    }

    size_t list;
    size = choose_list(size, &list);
    acquire(&heap_lock);
    struct header *block = lists[list];
    if (block) {
        lists[list] = block->link;
        *zeroed = 0;
    } else {
        size_t needed = size + sizeof *block;
        if ((size_t)(region_end - region) < needed) {
            unsigned char *memory = map(REGION_SIZE);
            if (!memory) {
                release(&heap_lock);
                errno = ENOMEM;
                return NULL;
            }
            region = memory;
            region_end = memory + REGION_SIZE;
        }
        block = (struct header *)region;
        region += needed;
    }
    release(&heap_lock);
    *block = (struct header){size | IN_USE, NULL};
    return block + 1;
}

static void *own_malloc(size_t size) {
    int zeroed;
    return allocate(size, &zeroed);
}

static void *own_calloc(size_t count, size_t size) {
    size_t total;
    if (__builtin_mul_overflow(count, size, &total)) {
        errno = ENOMEM;
        return NULL;
    }
    int zeroed;
    void *pointer = allocate(total, &zeroed);
    if (pointer && !zeroed) memset(pointer, 0, total);
    return pointer;
}

static NORETURN void bad_pointer(void *pointer) {
    fprintf(__stderrp, "malloc: pointer %p being freed was not allocated\n", pointer);
    abort();
}

static void own_free(void *pointer) {
    if (!pointer) return;
    struct header *block = header_of(pointer);
    switch (block->size & STATE_MASK) {
    case IN_USE: {
        size_t list;
        size_t size = block->size & ~(size_t)STATE_MASK;
        choose_list(size, &list);
        acquire(&heap_lock);
        *block = (struct header){size | FREED, lists[list]};
        lists[list] = block;
        release(&heap_lock);
        return;
    }
    case LARGE: {
        int saved = errno;
        munmap(block, (size_t)block->link);
        errno = saved;
        return;
    }
    case ALIGNED:
        block->size = (block->size & ~(size_t)STATE_MASK) | FREED;
        own_free(block->link);
        return;
    default:
        bad_pointer(pointer);
    }
}

static size_t own_size(const void *pointer) {
    return pointer ? header_of((void *)pointer)->size & ~(size_t)STATE_MASK : 0;
}

static void *own_realloc(void *pointer, size_t size) {
    if (!pointer) return own_malloc(size);
    size_t old = own_size(pointer);
    if ((header_of(pointer)->size & STATE_MASK) == FREED) bad_pointer(pointer);
    // Keep the block unless more than half of it would be unused.
    if (size <= old && (old <= FINE_LIMIT || size > old / 2)) return pointer;
    void *moved = own_malloc(size);
    if (!moved) return NULL;
    memcpy(moved, pointer, size < old ? size : old);
    own_free(pointer);
    return moved;
}

static void *allocate_aligned(size_t alignment, size_t size) {
    if (alignment <= 16) return own_malloc(size);
    if (size > PTRDIFF_MAX - alignment) {
        errno = ENOMEM;
        return NULL;
    }
    unsigned char *outer = own_malloc(size + alignment);
    if (!outer) return NULL;
    size_t skip = -(uintptr_t)outer & (alignment - 1);
    if (!skip) return outer;
    unsigned char *inner = outer + skip; // at least 16 bytes in
    *header_of(inner) = (struct header){(own_size(outer) - skip) | ALIGNED, outer};
    return inner;
}

// ---- Zones ----

// macOS has several heaps. All of ours are the same one, so destroying one frees nothing. A
// program can bring its own heap and register it. Then this file asks it for its pointers, and
// takes all memory from it if it is the first one, as libmalloc's malloc.c does. Programs such as
// SQLite call the functions in the structure themselves, so it has the layout of
// <malloc/malloc.h>.
struct introspection;
struct zone {
    void *reserved[2];
    size_t (*size)(struct zone *zone, const void *pointer); // 0 if it is not from this zone
    void *(*malloc)(struct zone *zone, size_t size);
    void *(*calloc)(struct zone *zone, size_t count, size_t size);
    void *(*valloc)(struct zone *zone, size_t size);
    void (*free)(struct zone *zone, void *pointer);
    void *(*realloc)(struct zone *zone, void *pointer, size_t size);
    void (*destroy)(struct zone *zone);
    const char *name;
    unsigned (*batch_malloc)(struct zone *zone, size_t size, void **results, unsigned count);
    void (*batch_free)(struct zone *zone, void **pointers, unsigned count);
    const struct introspection *introspection;
    unsigned version; // which of the fields after it exist
    void *(*memalign)(struct zone *zone, size_t alignment, size_t size);
    void (*free_definite_size)(struct zone *zone, void *pointer, size_t size);
    void *others[8];
};
struct introspection {
    int (*enumerate)(unsigned task, void *context, unsigned types, uintptr_t zone, void *read, void *record);
    size_t (*good_size)(struct zone *zone, size_t size);
    int (*check)(struct zone *zone);
    void (*print)(struct zone *zone, int verbose);
    void (*log)(struct zone *zone, void *pointer);
    void (*lock)(struct zone *zone);
    void (*unlock)(struct zone *zone);
    void (*count)(struct zone *zone, size_t statistics[4]);
    int (*is_locked)(struct zone *zone);
    void *discharging[4];
    void (*reset_lock)(struct zone *zone); // from version 9 on
};

static size_t zone_size(struct zone *zone, const void *pointer) {
    (void)zone;
    return own_size(pointer);
}
static void *zone_malloc(struct zone *zone, size_t size) {
    (void)zone;
    return own_malloc(size);
}
static void *zone_calloc(struct zone *zone, size_t count, size_t size) {
    (void)zone;
    return own_calloc(count, size);
}
static void *zone_valloc(struct zone *zone, size_t size) {
    (void)zone;
    return allocate_aligned(16384, size);
}
static void zone_free(struct zone *zone, void *pointer) {
    (void)zone;
    own_free(pointer);
}
static void *zone_realloc(struct zone *zone, void *pointer, size_t size) {
    (void)zone;
    return own_realloc(pointer, size);
}
static void zone_destroy(struct zone *zone) { (void)zone; }
static unsigned zone_batch_malloc(struct zone *zone, size_t size, void **results, unsigned count) {
    unsigned done = 0;
    while (done < count && (results[done] = zone_malloc(zone, size))) done++;
    return done;
}
static void zone_batch_free(struct zone *zone, void **pointers, unsigned count) {
    while (count--) zone_free(zone, *pointers++);
}
static void *zone_memalign(struct zone *zone, size_t alignment, size_t size) {
    (void)zone;
    return allocate_aligned(alignment, size);
}
static void zone_free_size(struct zone *zone, void *pointer, size_t size) {
    (void)size;
    zone_free(zone, pointer);
}

// Nothing here keeps a list of the blocks in use.
static int enumerate_nothing(unsigned task, void *context, unsigned types, uintptr_t zone, void *read,
                             void *record) {
    (void)task, (void)context, (void)types, (void)zone, (void)read, (void)record;
    return 5; // KERN_FAILURE
}
static size_t good_size(struct zone *zone, size_t size) {
    (void)zone;
    size_t list;
    return size > SMALL_LIMIT ? size : choose_list(size, &list);
}
static int check(struct zone *zone) {
    (void)zone;
    return 1;
}
static void print(struct zone *zone, int verbose) {
    (void)verbose;
    fprintf(__stderrp, "Zone %s_%p\n", zone->name, (void *)zone);
}
static void log_nothing(struct zone *zone, void *pointer) { (void)zone, (void)pointer; }
static void lock_heap(struct zone *zone) {
    (void)zone;
    acquire(&heap_lock);
}
static void unlock_heap(struct zone *zone) {
    (void)zone;
    release(&heap_lock);
}
static void count_nothing(struct zone *zone, size_t statistics[4]) {
    (void)zone;
    memset(statistics, 0, 4 * sizeof *statistics);
}
static int is_locked(struct zone *zone) {
    (void)zone;
    if (!os_unfair_lock_trylock(&heap_lock)) return 1;
    release(&heap_lock);
    return 0;
}
static const struct introspection introspection = {
    .enumerate = enumerate_nothing, .good_size = good_size, .check = check, .print = print,
    .log = log_nothing, .lock = lock_heap, .unlock = unlock_heap, .count = count_nothing,
    .is_locked = is_locked, .reset_lock = unlock_heap,
};
static struct zone only_zone = {
    .size = zone_size, .malloc = zone_malloc, .calloc = zone_calloc, .valloc = zone_valloc,
    .free = zone_free, .realloc = zone_realloc, .destroy = zone_destroy, .name = "DefaultMallocZone",
    .batch_malloc = zone_batch_malloc, .batch_free = zone_batch_free, .introspection = &introspection,
    .version = 9, .memalign = zone_memalign, .free_definite_size = zone_free_size,
};

// The first one is where memory comes from.
enum { MOST_ZONES = 64 };
static struct zone *zones[MOST_ZONES] = {&only_zone};
static unsigned zone_count = 1;
static _Bool has_others; // or had some
static struct lock zones_lock;

static struct zone *first_zone(void) {
    return __atomic_load_n(&has_others, __ATOMIC_ACQUIRE) ? zones[0] : &only_zone;
}
// Ours cannot tell which pointers it has, so it comes last.
static struct zone *zone_of(const void *pointer) {
    if (!__atomic_load_n(&has_others, __ATOMIC_ACQUIRE)) return &only_zone;
    for (unsigned i = 0; i < __atomic_load_n(&zone_count, __ATOMIC_ACQUIRE); i++) {
        struct zone *zone = zones[i];
        if (zone != &only_zone && zone->size(zone, pointer)) return zone;
    }
    return &only_zone;
}

EXPORT void malloc_zone_register(struct zone *zone) {
    acquire(&zones_lock);
    unsigned place = 0;
    while (place < zone_count && zones[place] != zone) place++;
    if (place < zone_count) {
        fprintf(__stderrp, "malloc: Attempted to register zone more than once: %p\n", (void *)zone);
    } else if (place == MOST_ZONES) {
        fprintf(__stderrp, "malloc: malloc_zone_register allocation failed\n");
    } else {
        zones[place] = zone;
        __atomic_store_n(&zone_count, place + 1, __ATOMIC_RELEASE);
        __atomic_store_n(&has_others, 1, __ATOMIC_RELEASE);
    }
    release(&zones_lock);
}
// The last one takes its place. So a program makes its zone the first one: it registers that,
// unregisters the first one, and registers it again.
EXPORT void malloc_zone_unregister(struct zone *zone) {
    acquire(&zones_lock);
    for (unsigned i = 0; i < zone_count; i++) {
        if (zones[i] != zone) continue;
        if (zone_count == 1) break;
        zones[i] = zones[zone_count - 1];
        __atomic_store_n(&zone_count, zone_count - 1, __ATOMIC_RELEASE);
        release(&zones_lock);
        return;
    }
    release(&zones_lock);
    fprintf(__stderrp, "malloc: malloc_zone_unregister() failed for %p\n", (void *)zone);
}
// Only for this process, whatever `task` is.
EXPORT int malloc_get_all_zones(unsigned task, void *read, uintptr_t **addresses, unsigned *count) {
    (void)task, (void)read;
    *addresses = (uintptr_t *)zones;
    *count = zone_count;
    return 0;
}

EXPORT struct zone *malloc_default_zone(void) { return first_zone(); }
EXPORT struct zone *malloc_default_purgeable_zone(void) { return &only_zone; }
EXPORT struct zone *malloc_create_zone(size_t size, unsigned flags) {
    (void)size;
    (void)flags;
    return &only_zone;
}
EXPORT void malloc_destroy_zone(struct zone *zone) {
    if (zone == &only_zone) return;
    malloc_zone_unregister(zone);
    zone->destroy(zone);
}
EXPORT struct zone *malloc_zone_from_ptr(const void *pointer) { return pointer ? zone_of(pointer) : NULL; }
EXPORT void malloc_set_zone_name(struct zone *zone, const char *name) {
    (void)zone;
    (void)name;
}
EXPORT const char *malloc_get_zone_name(struct zone *zone) { return zone->name; }

EXPORT void *malloc_zone_malloc(struct zone *zone, size_t size) { return zone->malloc(zone, size); }
EXPORT void *malloc_zone_calloc(struct zone *zone, size_t count, size_t size) {
    return zone->calloc(zone, count, size);
}
EXPORT void *malloc_zone_valloc(struct zone *zone, size_t size) { return zone->valloc(zone, size); }
EXPORT void *malloc_zone_realloc(struct zone *zone, void *pointer, size_t size) {
    return zone->realloc(zone, pointer, size);
}
EXPORT void *malloc_zone_memalign(struct zone *zone, size_t alignment, size_t size) {
    if (alignment < sizeof(void *) || (alignment & (alignment - 1))) return NULL;
    return zone->version >= 5 && zone->memalign ? zone->memalign(zone, alignment, size) : NULL;
}
EXPORT void malloc_zone_free(struct zone *zone, void *pointer) { zone->free(zone, pointer); }
EXPORT unsigned malloc_zone_batch_malloc(struct zone *zone, size_t size, void **results, unsigned count) {
    return zone->batch_malloc ? zone->batch_malloc(zone, size, results, count) : 0;
}
EXPORT void malloc_zone_batch_free(struct zone *zone, void **pointers, unsigned count) {
    if (zone->batch_free) return zone->batch_free(zone, pointers, count);
    while (count--) zone->free(zone, *pointers++);
}

// For loops over all zones, or only over `zone` if there is one.
static struct zone *next_zone(struct zone *zone, unsigned i) {
    if (zone) return i ? NULL : zone;
    return i < zone_count ? zones[i] : NULL;
}
EXPORT int malloc_zone_check(struct zone *zone) {
    int is_good = 1;
    struct zone *one;
    for (unsigned i = 0; (one = next_zone(zone, i)); i++) is_good &= one->introspection->check(one) != 0;
    return is_good;
}
EXPORT void malloc_zone_print(struct zone *zone, int verbose) {
    struct zone *one;
    for (unsigned i = 0; (one = next_zone(zone, i)); i++) one->introspection->print(one, verbose);
}
EXPORT void malloc_zone_log(struct zone *zone, void *pointer) {
    struct zone *one;
    for (unsigned i = 0; (one = next_zone(zone, i)); i++) one->introspection->log(one, pointer);
}
EXPORT void malloc_zone_print_ptr_info(void *pointer) {
    if (pointer) fprintf(__stdoutp, "ptr %p in registered zone %p\n", pointer, (void *)zone_of(pointer));
}
EXPORT void malloc_printf(const char *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    vfprintf(__stderrp, format, arguments);
    va_end(arguments);
}
// mimalloc replaces this one. Apple's published source does not have it.
EXPORT int malloc_jumpstart(uintptr_t cookie) {
    (void)cookie;
    return 0;
}

// For fork
EXPORT void _malloc_fork_prepare(void) {
    for (unsigned i = 0; i < zone_count; i++) zones[i]->introspection->lock(zones[i]);
}
EXPORT void _malloc_fork_parent(void) {
    for (unsigned i = 0; i < zone_count; i++) zones[i]->introspection->unlock(zones[i]);
}
EXPORT void _malloc_fork_child(void) {
    for (unsigned i = 0; i < zone_count; i++) {
        const struct introspection *functions = zones[i]->introspection;
        (zones[i]->version >= 9 ? functions->reset_lock : functions->unlock)(zones[i]);
    }
}

// ---- The functions of C ----

EXPORT void *malloc(size_t size) {
    struct zone *zone = first_zone();
    return zone == &only_zone ? own_malloc(size) : zone->malloc(zone, size);
}
EXPORT void *calloc(size_t count, size_t size) {
    struct zone *zone = first_zone();
    return zone == &only_zone ? own_calloc(count, size) : zone->calloc(zone, count, size);
}
EXPORT void free(void *pointer) {
    if (!pointer) return;
    struct zone *zone = zone_of(pointer);
    if (zone == &only_zone) return own_free(pointer);
    zone->free(zone, pointer);
}
EXPORT void vfree(void *pointer) { free(pointer); }
EXPORT size_t malloc_size(const void *pointer) {
    if (!pointer) return 0;
    struct zone *zone = zone_of(pointer);
    return zone->size(zone, pointer);
}
EXPORT size_t malloc_good_size(size_t size) {
    struct zone *zone = first_zone();
    return zone->introspection->good_size(zone, size);
}
EXPORT void *realloc(void *pointer, size_t size) {
    if (!pointer) return malloc(size);
    struct zone *zone = zone_of(pointer);
    return zone == &only_zone ? own_realloc(pointer, size) : zone->realloc(zone, pointer, size);
}
EXPORT void *reallocf(void *pointer, size_t size) {
    void *moved = realloc(pointer, size);
    if (!moved) free(pointer);
    return moved;
}

static void *first_aligned(size_t alignment, size_t size) {
    struct zone *zone = first_zone();
    if (zone->version >= 5 && zone->memalign) return zone->memalign(zone, alignment, size);
    return allocate_aligned(alignment, size);
}

EXPORT int posix_memalign(void **result, size_t alignment, size_t size) {
    if (alignment < sizeof(void *) || (alignment & (alignment - 1))) return EINVAL;
    int saved = errno;
    void *pointer = first_aligned(alignment, size);
    errno = saved;
    if (!pointer) return ENOMEM;
    *result = pointer;
    return 0;
}

EXPORT void *aligned_alloc(size_t alignment, size_t size) {
    if (alignment < sizeof(void *) || (alignment & (alignment - 1)) || size % alignment) {
        errno = EINVAL;
        return NULL;
    }
    return first_aligned(alignment, size);
}

EXPORT void *valloc(size_t size) { return first_aligned(16384, size); }
