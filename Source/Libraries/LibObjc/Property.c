// The code behind @property, for the kinds that need more than a load or store.
#include "Runtime.h"

enum { LOCK_COUNT = 64 };
static struct lock locks[LOCK_COUNT];
static struct lock *lock_of(const void *slot) {
    uintptr_t address = (uintptr_t)slot;
    return &locks[(address >> 3 ^ address >> 9) % LOCK_COUNT];
}

// objc_autoreleaseReturnValue sees where this function returns to, because the
// call is its last one.
EXPORT id objc_getProperty(id self, SEL name, ptrdiff_t offset, BOOL atomic) {
    (void)name;
    id *slot = (id *)((char *)self + offset);
    if (!atomic) return *slot;
    struct lock *lock = lock_of(slot);
    os_unfair_lock_lock(lock);
    id value = objc_retain(*slot);
    os_unfair_lock_unlock(lock);
    return objc_autoreleaseReturnValue(value);
}

static void set(id self, ptrdiff_t offset, id value, BOOL atomic, BOOL copy) {
    id *slot = (id *)((char *)self + offset);
    if (copy) {
        value = value ? SENDER(id, void *)(value, selectors.copy_with_zone, NULL) : NULL;
    } else {
        if (*slot == value) return;
        value = objc_retain(value);
    }
    struct lock *lock = lock_of(slot);
    if (atomic) os_unfair_lock_lock(lock);
    id old = *slot;
    *slot = value;
    if (atomic) os_unfair_lock_unlock(lock);
    objc_release(old);
}

EXPORT void objc_setProperty(id self, SEL name, ptrdiff_t offset, id value, BOOL atomic,
                             signed char copy) {
    (void)name;
    set(self, offset, value, atomic, copy != 0);
}
EXPORT void objc_setProperty_atomic(id self, SEL name, id value, ptrdiff_t offset) {
    (void)name;
    set(self, offset, value, 1, 0);
}
EXPORT void objc_setProperty_nonatomic(id self, SEL name, id value, ptrdiff_t offset) {
    (void)name;
    set(self, offset, value, 0, 0);
}
EXPORT void objc_setProperty_atomic_copy(id self, SEL name, id value, ptrdiff_t offset) {
    (void)name;
    set(self, offset, value, 1, 1);
}
EXPORT void objc_setProperty_nonatomic_copy(id self, SEL name, id value, ptrdiff_t offset) {
    (void)name;
    set(self, offset, value, 0, 1);
}

// Structures and C++ objects, where either side may be the property.
static void lock_both(const void *to, const void *from) {
    struct lock *left = lock_of(to), *right = lock_of(from);
    os_unfair_lock_lock(left < right ? left : right);
    if (left != right) os_unfair_lock_lock(left < right ? right : left);
}
static void unlock_both(const void *to, const void *from) {
    struct lock *left = lock_of(to), *right = lock_of(from);
    os_unfair_lock_unlock(left);
    if (left != right) os_unfair_lock_unlock(right);
}

EXPORT void objc_copyStruct(void *to, const void *from, ptrdiff_t size, BOOL atomic,
                            BOOL has_strong) {
    (void)has_strong;
    if (atomic) lock_both(to, from);
    memmove(to, from, (size_t)size);
    if (atomic) unlock_both(to, from);
}
EXPORT void objc_copyCppObjectAtomic(void *to, const void *from,
                                     void (*copy)(void *to, const void *from)) {
    lock_both(to, from);
    copy(to, from);
    unlock_both(to, from);
}
