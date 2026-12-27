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

EXPORT void *malloc(size_t size) {
    int zeroed;
    return allocate(size, &zeroed);
}

EXPORT void *calloc(size_t count, size_t size) {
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

EXPORT void free(void *pointer) {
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
        free(block->link);
        return;
    default:
        bad_pointer(pointer);
    }
}

EXPORT size_t malloc_size(const void *pointer) {
    return pointer ? header_of((void *)pointer)->size & ~(size_t)STATE_MASK : 0;
}

EXPORT size_t malloc_good_size(size_t size) {
    size_t list;
    return size > SMALL_LIMIT ? size : choose_list(size, &list);
}

EXPORT void *realloc(void *pointer, size_t size) {
    if (!pointer) return malloc(size);
    size_t old = malloc_size(pointer);
    if ((header_of(pointer)->size & STATE_MASK) == FREED) bad_pointer(pointer);
    // Keep the block unless more than half of it would be unused.
    if (size <= old && (old <= FINE_LIMIT || size > old / 2)) return pointer;
    void *moved = malloc(size);
    if (!moved) return NULL;
    memcpy(moved, pointer, size < old ? size : old);
    free(pointer);
    return moved;
}

EXPORT void *reallocf(void *pointer, size_t size) {
    void *moved = realloc(pointer, size);
    if (!moved) free(pointer);
    return moved;
}

static void *allocate_aligned(size_t alignment, size_t size) {
    if (alignment <= 16) return malloc(size);
    if (size > PTRDIFF_MAX - alignment) {
        errno = ENOMEM;
        return NULL;
    }
    unsigned char *outer = malloc(size + alignment);
    if (!outer) return NULL;
    size_t skip = -(uintptr_t)outer & (alignment - 1);
    if (!skip) return outer;
    unsigned char *inner = outer + skip; // at least 16 bytes in
    *header_of(inner) = (struct header){(malloc_size(outer) - skip) | ALIGNED, outer};
    return inner;
}

EXPORT int posix_memalign(void **result, size_t alignment, size_t size) {
    if (alignment < sizeof(void *) || (alignment & (alignment - 1))) return EINVAL;
    int saved = errno;
    void *pointer = allocate_aligned(alignment, size);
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
    return allocate_aligned(alignment, size);
}

EXPORT void *valloc(size_t size) { return allocate_aligned(16384, size); }
