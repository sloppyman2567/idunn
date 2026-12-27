// What the runtime keeps outside of objects, and weak references. A weak
// reference is registered with its object, which sets it to nil at its end.
#include "Runtime.h"

enum { SIDE_COUNT = 64 };
static struct side sides[SIDE_COUNT];

static struct side *side_of(id object) {
    uintptr_t address = (uintptr_t)object;
    return &sides[(address >> 4 ^ address >> 10) % SIDE_COUNT];
}

static void enter_side(struct side *side) {
    void *self = pthread_self();
    if (__atomic_load_n(&side->owner, __ATOMIC_RELAXED) != self) {
        os_unfair_lock_lock(&side->lock);
        __atomic_store_n(&side->owner, self, __ATOMIC_RELAXED);
    }
    side->depth++;
}

struct side *lock_side(id object) {
    struct side *side = side_of(object);
    enter_side(side);
    return side;
}

void unlock_side(struct side *side) {
    if (--side->depth) return;
    __atomic_store_n(&side->owner, NULL, __ATOMIC_RELAXED);
    os_unfair_lock_unlock(&side->lock);
}

// Two at once, always in the same order.
static void enter_both(struct side *left, struct side *right) {
    enter_side(left < right ? left : right);
    enter_side(left < right ? right : left);
}
static void unlock_both(struct side *left, struct side *right) {
    unlock_side(left);
    unlock_side(right);
}

static void forget(struct side *side, id object, id *slot) {
    void **found = map_find(&side->weak, object);
    if (!found) return;
    struct map *slots = *found;
    map_remove(slots, slot);
    if (slots->count) return;
    map_free(slots);
    free(slots);
    map_remove(&side->weak, object);
}

static void remember(struct side *side, id object, id *slot) {
    void **slots = map_add(&side->weak, object);
    if (!*slots) *slots = allocate(sizeof(struct map));
    map_add(*slots, slot);
    set_isa_flag(object, ISA_WEAK);
}

static BOOL allows_weak(id object) {
    if (flags_of(class_of(object)) & CLASS_DEFAULT_COUNTING) return !root_is_deallocating(object);
    return SENDER(BOOL)(object, selectors.allows_weak_reference);
}

// A new reference does not have an old value that counts. An object at its end
// becomes nil, or ends the program if `must_work`.
static id store_weak(id *slot, id object, BOOL is_new, BOOL must_work) {
    if (object) { // or allows_weak would do it while the side is locked
        start_class_of(object);
    }
    for (;;) {
        id old = is_new ? NULL : __atomic_load_n(slot, __ATOMIC_RELAXED);
        struct side *old_side = side_of(old), *side = side_of(object);
        enter_both(old_side, side);
        if (!is_new && *slot != old) { // another thread changed it
            unlock_both(old_side, side);
            continue;
        }
        if (object && !allows_weak(object)) {
            if (must_work) {
                fatal("cannot make a weak reference to %p of class %s, which is being freed",
                      (void *)object, class_getName(class_of(object)));
            }
            object = NULL;
        }
        if (old) forget(old_side, old, slot);
        if (object) remember(side, object, slot);
        __atomic_store_n(slot, object, __ATOMIC_RELEASE);
        // `object` may be nil by now, but its side is still the locked one.
        unlock_both(old_side, side);
        return object;
    }
}

EXPORT id objc_storeWeak(id *slot, id object) { return store_weak(slot, object, 0, 1); }
EXPORT id objc_storeWeakOrNil(id *slot, id object) { return store_weak(slot, object, 0, 0); }
EXPORT id objc_initWeak(id *slot, id object) {
    *slot = NULL;
    return object ? store_weak(slot, object, 1, 1) : NULL;
}
EXPORT id objc_initWeakOrNil(id *slot, id object) {
    *slot = NULL;
    return object ? store_weak(slot, object, 1, 0) : NULL;
}
EXPORT void objc_destroyWeak(id *slot) { store_weak(slot, NULL, 0, 0); }

EXPORT id objc_loadWeakRetained(id *slot) {
    for (;;) {
        id object = __atomic_load_n(slot, __ATOMIC_RELAXED);
        if (!object) return NULL;
        // While the side is locked, the object cannot go away.
        struct side *side = lock_side(object);
        if (__atomic_load_n(slot, __ATOMIC_RELAXED) == object) {
            BOOL is_default = (flags_of(class_of(object)) & CLASS_DEFAULT_COUNTING) != 0;
            BOOL is_alive = is_default ? root_try_retain(object)
                                       : SENDER(BOOL)(object, selectors.retain_weak_reference);
            unlock_side(side);
            return is_alive ? object : NULL;
        }
        unlock_side(side);
    }
}

EXPORT id objc_loadWeak(id *slot) { return objc_autorelease(objc_loadWeakRetained(slot)); }

EXPORT void objc_copyWeak(id *to, id *from) {
    id object = objc_loadWeakRetained(from);
    objc_initWeak(to, object);
    objc_release(object);
}
EXPORT void objc_moveWeak(id *to, id *from) {
    objc_copyWeak(to, from);
    objc_destroyWeak(from);
}

void clear_side(id object) {
    objc_removeAssociatedObjects(object); // no lock is held while others are released
    struct side *side = lock_side(object);
    struct map *slots = map_remove(&side->weak, object);
    for (size_t i = 0; slots && i < slots->capacity; i++) {
        id *slot = (id *)slots->entries[i].key;
        if (slot && *slot == object) __atomic_store_n(slot, NULL, __ATOMIC_RELEASE);
    }
    if (slots) map_free(slots);
    free(slots);
    map_remove(&side->counts, object);
    unlock_side(side);
}
