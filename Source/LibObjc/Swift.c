// What Swift's own library needs from the Objective-C runtime. Swift classes are
// Objective-C classes too. Some are complete when the compiler is done, and the
// Swift library makes the others while the program runs.
#include "Runtime.h"

struct image_info;

// ---- Classes that Swift makes ----

// Stable Swift classes targeting older systems can carry the legacy marker.
// Swift's ClassFlags follows objc_class. Its low bit (IsSwiftPreStableABI)
// distinguishes an actual legacy class. Fix the marker before Swift asks
// for the object's type, even if the class has not been realized yet.
void fix_swift_marker(Class class) {
    if (!(class->data & SWIFT_LEGACY)) return;
    uint32_t flags;
    memcpy(&flags, class + 1, sizeof flags);
    if (!(flags & 1)) class->data = (class->data & ~(uintptr_t)SWIFT_LEGACY) | SWIFT_STABLE;
}

EXPORT Class objc_readClassPair(Class class, const struct image_info *info) {
    (void)info;
    fix_swift_marker(class);
    const struct class_data *data = (const struct class_data *)(class->data & ISA_CLASS);
    if (!data->name) return class; // it gets one when somebody asks
    lock_runtime();
    void **known = names_add(&class_names, data->name);
    BOOL is_new = !*known || *known == class;
    if (is_new) *known = class;
    unlock_runtime();
    return is_new ? class : NULL;
}

// A stub stands for a class that does not exist yet, because its size depends on
// another library. A reference to one has the lowest bit set.
struct stub {
    uintptr_t isa; // 1
    Class (*make)(struct stub *stub, void *unused);
};

// The class is laid out now. `previously` is its stub, or the class itself.
EXPORT Class _objc_realizeClassFromSwift(Class class, void *previously) {
    lock_runtime();
    if (previously && previously != class) move_categories(previously, class);
    make_ready(class);
    unlock_runtime();
    return class;
}

EXPORT Class objc_loadClassref(Class *reference) {
    uintptr_t value = (uintptr_t)__atomic_load_n(reference, __ATOMIC_ACQUIRE);
    if (!(value & 1)) return (Class)value;
    struct stub *stub = (struct stub *)(value & ~(uintptr_t)1);
    Class class = stub->make(stub, NULL);
    __atomic_store_n(reference, class, __ATOMIC_RELEASE);
    return class;
}

// Swift finishes such a class when it is used, and calls the function above. This
// must not hold the lock.
void run_swift_initializers(Class class) {
    for (; class && !(flags_of(class) & CLASS_READY); class = class->superclass) {
        const struct swift_class_data *data = (const struct swift_class_data *)(class->data & ISA_CLASS);
        if (data->data.flags & DATA_HAS_SWIFT_INITIALIZER) data->initialize(class, NULL);
    }
}

// ---- Names ----

// "_TtC4Game6Player" is the class Player of the module Game, and "s" stands for the
// module Swift. Only these simple names are known by both forms.
static const char *read_part(const char *at, const char **part, size_t *size) {
    if (*at == 's') {
        *part = "Swift";
        *size = 5;
        return at + 1;
    }
    *size = 0;
    while (*at >= '0' && *at <= '9' && *size < 1000) *size = *size * 10 + (size_t)(*at++ - '0');
    *part = at;
    return *size && strnlen(at, *size) == *size ? at + *size : NULL;
}
static char *readable_name(const char *name) {
    if (strncmp(name, "_TtC", 4) != 0) return NULL;
    const char *module, *own;
    size_t module_size, own_size;
    const char *at = read_part(name + 4, &module, &module_size);
    if (at) at = read_part(at, &own, &own_size);
    if (!at || *at) return NULL;
    char *result = allocate(module_size + own_size + 2);
    memcpy(result, module, module_size);
    result[module_size] = '.';
    memcpy(result + module_size + 1, own, own_size);
    return result;
}
static char *compiler_name(const char *name) {
    const char *dot = strchr(name, '.');
    if (!dot || dot == name || !dot[1] || strchr(dot + 1, '.')) return NULL;
    size_t size = strlen(name) + 48;
    char *result = allocate(size);
    int module_size = (int)(dot - name);
    if (module_size == 5 && strncmp(name, "Swift", 5) == 0) {
        snprintf(result, size, "_TtCs%zu%s", strlen(dot + 1), dot + 1);
    } else {
        snprintf(result, size, "_TtC%d%.*s%zu%s", module_size, module_size, name, strlen(dot + 1), dot + 1);
    }
    return result;
}

static const char *no_name(Class class) {
    (void)class;
    return NULL;
}
static name_hook *namer = no_name;
EXPORT void objc_setHook_lazyClassNamer(name_hook *new, name_hook **old) {
    *old = __atomic_exchange_n(&namer, new, __ATOMIC_ACQ_REL);
}

const char *name_of(Class class) {
    struct class_info *info = info_of(class);
    const char *name = __atomic_load_n(&info->shown_name, __ATOMIC_ACQUIRE);
    if (name) return name;
    name = info->name;
    if (!name) {
        // Swift knows a class, and not its metaclass.
        Class instance = is_meta(class) ? info->instance_class : class;
        name = __atomic_load_n(&namer, __ATOMIC_ACQUIRE)(instance);
        if (!name) return "";
    }
    const char *readable = readable_name(name), *expected = NULL;
    if (!readable) readable = name;
    // Another thread may have been faster. The other text is lost then.
    if (!__atomic_compare_exchange_n(&info->shown_name, &expected, readable, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        return expected;
    }
    return readable;
}

// ---- Looking for classes ----

static BOOL no_class(const char *name, Class *class) {
    (void)name;
    (void)class;
    return 0;
}
static class_hook *finder = no_class;
EXPORT void objc_setHook_getClass(class_hook *new, class_hook **old) {
    *old = __atomic_exchange_n(&finder, new, __ATOMIC_ACQ_REL);
}

EXPORT Class objc_lookUpClass(const char *name) {
    if (!name) return NULL;
    char *other = compiler_name(name);
    lock_runtime();
    void **found = names_find(&class_names, name);
    if (!found && other) found = names_find(&class_names, other);
    Class class = found ? *found : NULL;
    unlock_runtime();
    free(other);
    if (class && !(flags_of(class) & CLASS_READY)) class = is_complete(class) ? ready(class) : NULL;
    return class;
}
EXPORT Class objc_getClass(const char *name) {
    Class class = objc_lookUpClass(name);
    // Swift makes classes of generic types when they are asked for by name.
    if (!class && name && !__atomic_load_n(&finder, __ATOMIC_ACQUIRE)(name, &class)) return NULL;
    return class;
}

static BOOL own_image_name(Class class, const char **name) {
    *name = find_image_name(class);
    return *name != NULL;
}
static image_hook *image_namer = own_image_name;
EXPORT void objc_setHook_getImageName(image_hook *new, image_hook **old) {
    *old = __atomic_exchange_n(&image_namer, new, __ATOMIC_ACQ_REL);
}
EXPORT const char *class_getImageName(Class class) {
    const char *name = NULL;
    return class && __atomic_load_n(&image_namer, __ATOMIC_ACQUIRE)(class, &name) ? name : NULL;
}
