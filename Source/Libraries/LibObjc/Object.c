// Objects: making them, counting their users and freeing them.
//
// The isa of an object that the runtime made holds, from the low end: three
// flags, the class, two more flags, and how many users there are besides the
// first. Other objects, such as constant strings, have only the class there,
// and `side->counts` has the rest.
#include "Runtime.h"

#define ISA_DEALLOCATING (1ull << 47)
#define ISA_MORE (1ull << 48) // `side->counts` has more users
#define ISA_ONE (1ull << 49)
#define ISA_COUNT_LIMIT (1ull << 15)
#define HALF (ISA_COUNT_LIMIT / 2)

// The count of an object with only a class in its isa.
#define PLAIN_DEALLOCATING 1ull
#define PLAIN_ONE 2ull

static uintptr_t load_isa(id object) { return __atomic_load_n(&object->isa, __ATOMIC_RELAXED); }
static BOOL change_isa(id object, uintptr_t *old, uintptr_t new) {
    return __atomic_compare_exchange_n(&object->isa, old, new, 1, __ATOMIC_ACQ_REL,
                                       __ATOMIC_RELAXED);
}

// Does nothing for an object with only a class in its isa.
void set_isa_flag(id object, uintptr_t flag) {
    uintptr_t isa = load_isa(object);
    while (isa & ISA_PACKED && !(isa & flag) && !change_isa(object, &isa, isa | flag)) {}
}

// ---- Counting ----

static BOOL retain_plain(id object) {
    struct side *side = lock_side(object);
    uintptr_t *count = (uintptr_t *)map_add(&side->counts, object);
    BOOL is_alive = !(*count & PLAIN_DEALLOCATING);
    if (is_alive) *count += PLAIN_ONE;
    unlock_side(side);
    return is_alive;
}

// The isa is full, so half of the count moves out of it.
static void move_count_out(id object) {
    struct side *side = lock_side(object);
    uintptr_t isa = load_isa(object);
    while (isa / ISA_ONE == ISA_COUNT_LIMIT - 1) {
        if (change_isa(object, &isa, (isa - HALF * ISA_ONE) | ISA_MORE)) {
            *(uintptr_t *)map_add(&side->counts, object) += HALF;
            break;
        }
    }
    unlock_side(side);
}

static void move_count_in(id object) {
    struct side *side = lock_side(object);
    uintptr_t isa = load_isa(object);
    uintptr_t *count = (uintptr_t *)map_find(&side->counts, object);
    // Only the holder of the lock changes the flag.
    if (isa & ISA_MORE && isa < ISA_ONE && count) {
        uintptr_t part = *count < HALF ? *count : HALF;
        uintptr_t flag = part == *count ? ISA_MORE : 0;
        while (!change_isa(object, &isa, (isa & ~flag) + part * ISA_ONE)) {}
        if (flag) {
            map_remove(&side->counts, object);
        } else {
            *count -= part;
        }
    }
    unlock_side(side);
}

// Returns 0 if the object is being freed.
BOOL root_try_retain(id object) {
    uintptr_t isa = load_isa(object);
    for (;;) {
        if (!(isa & ISA_PACKED)) return retain_plain(object);
        if (isa & ISA_DEALLOCATING) return 0;
        if (isa / ISA_ONE == ISA_COUNT_LIMIT - 1) {
            move_count_out(object);
            isa = load_isa(object);
        } else if (change_isa(object, &isa, isa + ISA_ONE)) {
            return 1;
        }
    }
}

id root_retain(id object) {
    root_try_retain(object);
    return object;
}

static void send_dealloc(id object) { SENDER(void)(object, selectors.dealloc); }

static void release_plain(id object) {
    struct side *side = lock_side(object);
    uintptr_t *count = (uintptr_t *)map_add(&side->counts, object);
    BOOL is_last = *count == 0;
    if (is_last) {
        *count = PLAIN_DEALLOCATING;
    } else if (!(*count & PLAIN_DEALLOCATING)) {
        *count -= PLAIN_ONE;
    }
    unlock_side(side);
    if (is_last) send_dealloc(object);
}

void root_release(id object) {
    uintptr_t isa = load_isa(object);
    for (;;) {
        if (!(isa & ISA_PACKED)) {
            release_plain(object);
            return;
        }
        if (isa & ISA_DEALLOCATING) return;
        if (isa >= ISA_ONE) {
            if (change_isa(object, &isa, isa - ISA_ONE)) return;
        } else if (isa & ISA_MORE) {
            move_count_in(object);
            isa = load_isa(object);
        } else if (change_isa(object, &isa, isa | ISA_DEALLOCATING)) {
            send_dealloc(object);
            return;
        }
    }
}

size_t root_retain_count(id object) {
    struct side *side = lock_side(object);
    uintptr_t isa = load_isa(object);
    uintptr_t *found = (uintptr_t *)map_find(&side->counts, object);
    uintptr_t count = found ? *found : 0;
    unlock_side(side);
    if (!(isa & ISA_PACKED)) return count / PLAIN_ONE + 1;
    return 1 + isa / ISA_ONE + (isa & ISA_MORE ? count : 0);
}

BOOL root_is_deallocating(id object) {
    uintptr_t isa = load_isa(object);
    if (isa & ISA_PACKED) return (isa & ISA_DEALLOCATING) != 0;
    struct side *side = lock_side(object);
    uintptr_t *count = (uintptr_t *)map_find(&side->counts, object);
    BOOL result = count && *count & PLAIN_DEALLOCATING;
    unlock_side(side);
    return result;
}

// ---- What compiled code calls ----

static BOOL has_default(Class class, uintptr_t flags) { return (flags_of(class) & flags) == flags; }

EXPORT id objc_retain(id object) {
    if (!object) return NULL;
    if (has_default(class_of(object), CLASS_DEFAULT_COUNTING)) return root_retain(object);
    return SENDER(id)(object, selectors.retain);
}

EXPORT void objc_release(id object) {
    if (!object) return;
    if (has_default(class_of(object), CLASS_DEFAULT_COUNTING)) {
        root_release(object);
    } else {
        SENDER(void)(object, selectors.release);
    }
}

EXPORT id objc_autorelease(id object) {
    if (!object) return NULL;
    if (has_default(class_of(object), CLASS_DEFAULT_COUNTING)) return root_autorelease(object);
    return SENDER(id)(object, selectors.autorelease);
}

EXPORT id objc_retainAutorelease(id object) { return objc_autorelease(objc_retain(object)); }

// Newer compilers call these for a value in another register.
#define FOR_REGISTER(number)                                                                       \
    EXPORT __attribute__((naked)) void objc_retain_x##number(void) {                               \
        __asm__("mov x0, x" #number "\n\tb _objc_retain");                                         \
    }                                                                                              \
    EXPORT __attribute__((naked)) void objc_release_x##number(void) {                              \
        __asm__("mov x0, x" #number "\n\tb _objc_release");                                        \
    }
FOR_REGISTER(1)
FOR_REGISTER(2)
FOR_REGISTER(3)
FOR_REGISTER(4)
FOR_REGISTER(5)
FOR_REGISTER(6)
FOR_REGISTER(7)
FOR_REGISTER(8)
FOR_REGISTER(9)
FOR_REGISTER(10)
FOR_REGISTER(11)
FOR_REGISTER(12)
FOR_REGISTER(13)
FOR_REGISTER(14)
FOR_REGISTER(15)
FOR_REGISTER(19)
FOR_REGISTER(20)
FOR_REGISTER(21)
FOR_REGISTER(22)
FOR_REGISTER(23)
FOR_REGISTER(24)
FOR_REGISTER(25)
FOR_REGISTER(26)
FOR_REGISTER(27)
FOR_REGISTER(28)

EXPORT void objc_storeStrong(id *slot, id object) {
    id old = *slot;
    if (old == object) return;
    *slot = objc_retain(object);
    objc_release(old);
}

static BOOL allocates_by_default(Class class) {
    return has_default(class_of((id)class), CLASS_DEFAULT_ALLOC | CLASS_INITIALIZED);
}

EXPORT id objc_alloc(Class class) {
    if (!class) return NULL;
    if (allocates_by_default(class)) return create_instance(class, 0, NULL);
    return SENDER(id)((id)class, selectors.alloc);
}
EXPORT id objc_allocWithZone(Class class) {
    if (!class) return NULL;
    if (allocates_by_default(class)) return create_instance(class, 0, NULL);
    return SENDER(id, void *)((id)class, selectors.alloc_with_zone, NULL);
}
EXPORT id objc_alloc_init(Class class) { return SENDER(id)(objc_alloc(class), selectors.init); }

static BOOL is_default_object(id object) {
    return has_default(class_of(object), CLASS_DEFAULT_CORE | CLASS_INITIALIZED);
}

EXPORT id objc_opt_new(Class class) {
    if (class && is_default_object((id)class)) return objc_alloc_init(class);
    return SENDER(id)((id)class, selectors.new);
}
EXPORT id objc_opt_self(id object) {
    if (!object || is_default_object(object)) return object;
    return SENDER(id)(object, selectors.self);
}
EXPORT Class objc_opt_class(id object) {
    if (!object) return NULL;
    if (is_default_object(object)) {
        Class class = class_of(object);
        return is_meta(class) ? (Class)object : class;
    }
    return SENDER(Class)(object, selectors.class);
}
EXPORT BOOL objc_opt_isKindOfClass(id object, Class class) {
    if (!object) return 0;
    if (is_default_object(object)) return is_subclass(class_of(object), class);
    return SENDER(BOOL, Class)(object, selectors.is_kind_of_class, class);
}
EXPORT BOOL objc_opt_respondsToSelector(id object, SEL selector) {
    return SENDER(BOOL, SEL)(object, selectors.responds_to_selector, selector);
}

// ---- Life ----

static void construct(id object, Class class) {
    if (!class || !(class->flags & CLASS_HAS_CONSTRUCTOR)) return;
    construct(object, class->superclass);
    IMP constructor = info_of(class)->constructor;
    if (constructor) ((id(*)(id, SEL))constructor)(object, selectors.construct);
}

// `memory` is zeroed and large enough; NULL allocates it.
id create_instance(Class class, size_t extra, void *memory) {
    size_t size = (info_of(class)->instance_size + (size_t)7) & ~(size_t)7;
    if (size < 16) size = 16;
    if (__builtin_add_overflow(size, extra, &size)) return NULL;
    id object = memory ? memory : calloc(1, size);
    if (!object) return NULL;
    object->isa = (uintptr_t)class | ISA_PACKED;
    if (class->flags & CLASS_HAS_CONSTRUCTOR) construct(object, class);
    return object;
}

EXPORT void *objc_destructInstance(id object) {
    if (!object) return NULL;
    Class class = class_of(object);
    if (flags_of(class) & CLASS_HAS_DESTRUCTOR) {
        for (Class at = class; at; at = at->superclass) {
            IMP destructor = info_of(at)->destructor;
            if (destructor) ((void (*)(id, SEL))destructor)(object, selectors.destruct);
        }
    }
    uintptr_t isa = load_isa(object);
    if (!(isa & ISA_PACKED) || isa & (ISA_ASSOCIATED | ISA_WEAK | ISA_MORE)) clear_side(object);
    return object;
}

EXPORT id object_dispose(id object) {
    if (object) free(objc_destructInstance(object));
    return NULL;
}

EXPORT Class object_setClass(id object, Class class) {
    if (!object) return NULL;
    if (class && !is_meta(class)) initialize(ready(class));
    uintptr_t isa = load_isa(object);
    while (!change_isa(object, &isa, (isa & ~ISA_CLASS) | (uintptr_t)class)) {}
    return (Class)(isa & ISA_CLASS);
}

// The names with which NSObject and other libraries reach these.
EXPORT id _objc_rootRetain(id object) { return root_retain(object); }
EXPORT void _objc_rootRelease(id object) { root_release(object); }
EXPORT id _objc_rootAutorelease(id object) { return root_autorelease(object); }
EXPORT uintptr_t _objc_rootRetainCount(id object) { return root_retain_count(object); }
EXPORT BOOL _objc_rootTryRetain(id object) { return root_try_retain(object); }
EXPORT BOOL _objc_rootIsDeallocating(id object) { return root_is_deallocating(object); }
EXPORT void _objc_rootDealloc(id object) { object_dispose(object); }
EXPORT id _objc_rootInit(id object) { return object; }
EXPORT id _objc_rootAlloc(Class class) { return create_instance(class, 0, NULL); }
