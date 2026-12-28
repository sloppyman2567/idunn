// Blocks: closures of C and Objective-C. A block starts on the stack, and
// _Block_copy moves it to the heap. The layout is the one in clang's
// Block-ABI-Apple document.
#include "LibSystem.h"

enum {
    // In the flags of a block or of a __block variable.
    DEAD = 0x0001, // it is being freed
    COUNT_MASK = 0xfffe,
    COUNT_ONE = 2,
    ON_HEAP = 1 << 24,
    HAS_HELPERS = 1 << 25,
    IS_GLOBAL = 1 << 28,

    // What a helper function copies.
    FIELD_OBJECT = 3,
    FIELD_BLOCK = 7,
    FIELD_VARIABLE = 8, // a __block variable
    FIELD_WEAK = 16,
    FROM_VARIABLE = 128, // called for what a __block variable holds
};

struct block {
    void *isa;
    int flags, reserved;
    void (*invoke)(void);
    struct descriptor {
        unsigned long reserved, size;
        void (*copy)(void *to, const void *from); // these two with HAS_HELPERS
        void (*dispose)(const void *block);
    } *descriptor;
};

struct variable {
    void *isa;
    struct variable *forwarding; // the copy on the heap, if there is one
    int flags;
    unsigned size;
    void (*keep)(void *to, void *from); // these two with HAS_HELPERS
    void (*destroy)(void *variable);
};

// libobjc makes classes in these.
EXPORT void *_NSConcreteStackBlock[32];
EXPORT void *_NSConcreteMallocBlock[32];
EXPORT void *_NSConcreteGlobalBlock[32];
EXPORT void *_NSConcreteAutoBlock[32];
EXPORT void *_NSConcreteFinalizingBlock[32];
EXPORT void *_NSConcreteWeakBlockVariable[32];

// How to keep the objects that a block uses. Without libobjc there are none.
struct object_functions {
    size_t size;
    void (*retain)(const void *object);
    void (*release)(const void *object);
    void (*destruct)(const void *block); // before a block is freed
};
static void ignore(const void *object) { (void)object; }
static struct object_functions objects = {sizeof objects, ignore, ignore, ignore};
EXPORT void _Block_use_RR2(const struct object_functions *functions) { objects = *functions; }

// Count one more user. A count that is full stays full, so that the block is
// never freed too early.
static void add_user(int *flags) {
    int old = __atomic_load_n(flags, __ATOMIC_RELAXED);
    do {
        if ((old & COUNT_MASK) == COUNT_MASK) return;
    } while (!__atomic_compare_exchange_n(flags, &old, old + COUNT_ONE, 1, __ATOMIC_RELAXED,
                                          __ATOMIC_RELAXED));
}

// Returns 1 for the last user.
static int remove_user(int *flags) {
    int old = __atomic_load_n(flags, __ATOMIC_RELAXED), new;
    do {
        int count = old & COUNT_MASK;
        if (count == COUNT_MASK || count == 0) return 0;
        new = count == COUNT_ONE ? old - COUNT_ONE + DEAD : old - COUNT_ONE;
    } while (!__atomic_compare_exchange_n(flags, &old, new, 1, __ATOMIC_ACQ_REL,
                                          __ATOMIC_RELAXED));
    return (new & DEAD) != 0;
}

EXPORT void *_Block_copy(const void *argument) {
    struct block *block = (struct block *)argument;
    if (!block || block->flags & IS_GLOBAL) return block;
    if (block->flags & ON_HEAP) {
        add_user(&block->flags);
        return block;
    }
    struct block *copy = malloc(block->descriptor->size);
    if (!copy) return NULL;
    memcpy(copy, block, block->descriptor->size);
    copy->flags = (block->flags & ~(COUNT_MASK | DEAD)) | ON_HEAP | COUNT_ONE;
    if (copy->flags & HAS_HELPERS) block->descriptor->copy(copy, block);
    copy->isa = _NSConcreteMallocBlock;
    return copy;
}

EXPORT void _Block_release(const void *argument) {
    struct block *block = (struct block *)argument;
    if (!block || block->flags & IS_GLOBAL || !(block->flags & ON_HEAP)) return;
    if (!remove_user(&block->flags)) return;
    if (block->flags & HAS_HELPERS) block->descriptor->dispose(block);
    objects.destruct(block);
    free(block);
}

// Like _Block_copy for a block on the heap, unless it is being freed.
EXPORT _Bool _Block_tryRetain(const void *argument) {
    int *flags = &((struct block *)argument)->flags;
    int old = __atomic_load_n(flags, __ATOMIC_RELAXED);
    do {
        if (old & DEAD) return 0;
        if ((old & COUNT_MASK) == COUNT_MASK) return 1;
    } while (!__atomic_compare_exchange_n(flags, &old, old + COUNT_ONE, 1, __ATOMIC_RELAXED,
                                          __ATOMIC_RELAXED));
    return 1;
}
EXPORT _Bool _Block_isDeallocating(const void *block) {
    return __atomic_load_n(&((struct block *)block)->flags, __ATOMIC_RELAXED) & DEAD;
}

// The copy of a variable on the heap has two users: the block that is copied,
// and the function that declared the variable.
static struct variable *copy_variable(struct variable *variable) {
    struct variable *current = variable->forwarding;
    if (current->flags & ON_HEAP) {
        add_user(&current->flags);
        return current;
    }
    struct variable *copy = malloc(variable->size);
    if (!copy) abort();
    memcpy(copy, variable, variable->size);
    copy->isa = NULL;
    copy->flags = (variable->flags & ~(COUNT_MASK | DEAD)) | ON_HEAP | 2 * COUNT_ONE;
    copy->forwarding = copy;
    variable->forwarding = copy;
    if (copy->flags & HAS_HELPERS) variable->keep(copy, variable);
    return copy;
}

static void release_variable(struct variable *variable) {
    variable = variable->forwarding;
    if (!(variable->flags & ON_HEAP) || !remove_user(&variable->flags)) return;
    if (variable->flags & HAS_HELPERS) variable->destroy(variable);
    free(variable);
}

// A __block variable does not keep an object, unless ARC's own helpers do.
EXPORT void _Block_object_assign(void *to, const void *object, int kind) {
    const void **slot = to;
    if (kind & FROM_VARIABLE) {
        *slot = object;
    } else if ((kind & FIELD_BLOCK) == FIELD_BLOCK) {
        *slot = _Block_copy(object);
    } else if (kind & FIELD_VARIABLE) {
        *slot = copy_variable((struct variable *)object);
    } else if ((kind & FIELD_OBJECT) == FIELD_OBJECT) {
        objects.retain(object);
        *slot = object;
    }
}

EXPORT void _Block_object_dispose(const void *object, int kind) {
    if (kind & FROM_VARIABLE) return;
    if ((kind & FIELD_BLOCK) == FIELD_BLOCK) {
        _Block_release(object);
    } else if (kind & FIELD_VARIABLE) {
        release_variable((struct variable *)object);
    } else if ((kind & FIELD_OBJECT) == FIELD_OBJECT) {
        objects.release(object);
    }
}

EXPORT size_t Block_size(const void *block) {
    return ((const struct block *)block)->descriptor->size;
}
