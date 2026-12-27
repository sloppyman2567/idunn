// Values that a program attaches to an object of any class.
#include "Runtime.h"

enum { ASSIGN = 0, RETAIN = 1, COPY = 3, IS_ATOMIC = 0x300, KIND = 0xff };
struct association {
    id value;
    uintptr_t policy;
};

// The address of any variable can be a key, and so can nil.
static const void *key_of(const void *key) {
    static const char nil;
    return key ? key : &nil;
}

static void release_value(struct association *association) {
    if (association && (association->policy & KIND) != ASSIGN) objc_release(association->value);
    free(association);
}

EXPORT void objc_setAssociatedObject(id object, const void *key, id value, uintptr_t policy) {
    if (!object) return;
    if ((policy & KIND) == COPY) {
        value = value ? SENDER(id, void *)(value, selectors.copy_with_zone, NULL) : NULL;
    } else if ((policy & KIND) == RETAIN) {
        value = objc_retain(value);
    }
    struct association *new = NULL;
    if (value) {
        new = allocate(sizeof *new);
        *new = (struct association){value, policy};
    }
    struct association *old = NULL;
    struct side *side = lock_side(object);
    void **found = map_find(&side->associated, object);
    if (new) {
        void **values = found ? found : map_add(&side->associated, object);
        if (!*values) *values = allocate(sizeof(struct map));
        void **place = map_add(*values, key_of(key));
        old = *place;
        *place = new;
        set_isa_flag(object, ISA_ASSOCIATED);
    } else if (found) {
        old = map_remove(*found, key_of(key));
    }
    unlock_side(side);
    release_value(old); // without the lock: it may free an object
}

EXPORT id objc_getAssociatedObject(id object, const void *key) {
    if (!object) return NULL;
    struct side *side = lock_side(object);
    void **values = map_find(&side->associated, object);
    void **found = values ? map_find(*values, key_of(key)) : NULL;
    struct association *association = found ? *found : NULL;
    id value = association ? association->value : NULL;
    BOOL is_atomic = association && (association->policy & IS_ATOMIC) != 0;
    if (is_atomic) objc_retain(value);
    unlock_side(side);
    return is_atomic ? objc_autorelease(value) : value;
}

EXPORT void objc_removeAssociatedObjects(id object) {
    if (!object) return;
    struct side *side = lock_side(object);
    struct map *values = map_remove(&side->associated, object);
    unlock_side(side);
    for (size_t i = 0; values && i < values->capacity; i++) {
        release_value(values->entries[i].value);
    }
    if (values) map_free(values);
    free(values);
}
