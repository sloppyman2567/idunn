// Classes: making the compiler's tables usable, method lookup, caches and
// +initialize.
#include "Runtime.h"

struct lock runtime_lock;
Class *ready_classes;
size_t ready_class_count;
static struct map waiting_categories; // of classes that are not ready yet

// Every class starts with this one. Nothing is ever written into it.
EXPORT struct {
    uint64_t mask, used;
    struct cache_entry entry;
} empty_cache __asm__("__objc_empty_cache");

void lose_cache(Class class) {
    __atomic_store_n(&class->cache, (struct cache *)&empty_cache, __ATOMIC_RELEASE);
}

// ---- Tables of the compiler ----

static struct methods *read_methods(const struct method_list *list, BOOL is_original) {
    if (!list || !list->count) return NULL;
    struct methods *methods = allocate(sizeof *methods + list->count * sizeof *methods->list);
    methods->count = list->count;
    methods->is_original = is_original;
    const char *entry = (const char *)(list + 1);
    uint32_t entry_size = list->entry_size & 0xfffc;
    for (uint32_t i = 0; i < list->count; i++, entry += entry_size) {
        struct objc_method method;
        if (list->entry_size & LIST_RELATIVE) {
            const struct relative_method *from = (const struct relative_method *)entry;
            method.name = *(const SEL *)((const char *)&from->name + from->name);
            method.types = (const char *)&from->types + from->types;
            method.code = (IMP)((const char *)&from->code + from->code);
        } else {
            method = *(const struct objc_method *)entry;
        }
        method.name = sel_registerName((const char *)method.name);
        methods->list[i] = method;
    }
    return methods;
}

static Method find_in(struct methods *methods, SEL name) {
    for (; methods; methods = methods->next) {
        for (uint32_t i = 0; i < methods->count; i++) {
            if (methods->list[i].name == name) return &methods->list[i];
        }
    }
    return NULL;
}

Method find_own_method(Class class, SEL name) { return find_in(info_of(class)->methods, name); }

Method find_method(Class class, SEL name) {
    for (; class; class = class->superclass) {
        Method method = find_own_method(class, name);
        if (method) return method;
    }
    return NULL;
}

BOOL is_subclass(Class class, Class ancestor) {
    while (class && class != ancestor) class = class->superclass;
    return class != NULL;
}

// ---- Flags for methods that programs rarely replace ----

static uintptr_t default_flag_of(SEL name) {
    const struct selectors *s = &selectors;
    if (name == s->retain || name == s->release || name == s->autorelease ||
        name == s->retain_count || name == s->retain_weak_reference ||
        name == s->allows_weak_reference) {
        return CLASS_DEFAULT_COUNTING;
    }
    if (name == s->alloc || name == s->alloc_with_zone) return CLASS_DEFAULT_ALLOC;
    if (name == s->new || name == s->self || name == s->class || name == s->is_kind_of_class ||
        name == s->responds_to_selector) {
        return CLASS_DEFAULT_CORE;
    }
    return 0;
}

static uintptr_t replaced_defaults(const struct methods *methods, BOOL skip_original) {
    uintptr_t replaced = 0;
    for (; methods; methods = methods->next) {
        if (skip_original && methods->is_original) continue;
        for (uint32_t i = 0; i < methods->count; i++) {
            replaced |= default_flag_of(methods->list[i].name);
        }
    }
    return replaced;
}

void set_default_flags(Class class) {
    uintptr_t defaults = CLASS_DEFAULT_COUNTING | CLASS_DEFAULT_ALLOC | CLASS_DEFAULT_CORE;
    BOOL is_root = class == &nsobject || class == &nsobject_meta;
    uintptr_t flags = is_root ? defaults : class->superclass ? class->superclass->flags : 0;
    if (class == &nsobject_meta) flags &= ~(uintptr_t)CLASS_DEFAULT_COUNTING; // a class has no count
    flags &= defaults & ~replaced_defaults(info_of(class)->methods, is_root);
    __atomic_fetch_and(&class->flags, ~defaults, __ATOMIC_RELAXED);
    __atomic_fetch_or(&class->flags, flags, __ATOMIC_RELEASE);
}

// ---- Changes ----

// Forget what caches know about a method. Old caches are never freed, because
// another thread may just read one.
void methods_changed(Class root, SEL name) {
    uintptr_t default_flag = default_flag_of(name);
    for (size_t i = 0; i < ready_class_count; i++) {
        Class class = ready_classes[i];
        if (root && !is_subclass(class, root)) continue;
        if (default_flag) __atomic_fetch_and(&class->flags, ~default_flag, __ATOMIC_RELEASE);
        const struct cache *cache = class->cache;
        for (uint64_t at = 0; at <= cache->mask; at++) {
            if (cache->entries[at].name == name && name) {
                lose_cache(class);
                break;
            }
        }
    }
}

void add_methods(Class class, struct methods *methods) {
    if (!methods) return;
    struct class_info *info = info_of(class);
    methods->next = info->methods;
    info->methods = methods;
    if (!(class->flags & CLASS_READY)) return;
    for (uint32_t i = 0; i < methods->count; i++) methods_changed(class, methods->list[i].name);
}

static void add_properties(struct class_info *info, const struct property_list *list) {
    if (!list || !list->count) return;
    struct properties *properties = allocate(sizeof *properties);
    *properties = (struct properties){info->properties, list};
    info->properties = properties;
}

static void add_protocols(struct class_info *info, const struct protocol_list *list) {
    if (!list || !list->count) return;
    struct protocols *protocols = allocate(sizeof *protocols);
    *protocols = (struct protocols){info->protocols, list};
    info->protocols = protocols;
}

// The class is not that of the category if that names a stub.
static void apply_category(Class class, const struct category *category) {
    Class meta = class_of((id)class);
    struct class_info *info = info_of(class);
    add_methods(class, read_methods(category->instance_methods, 0));
    add_methods(meta, read_methods(category->class_methods, 0));
    add_properties(info, category->properties);
    if (category->size > offsetof(struct category, class_properties)) {
        add_properties(info_of(meta), category->class_properties);
    }
    add_protocols(info, category->protocols);
    add_protocols(info_of(meta), category->protocols);
}

struct waiting_category {
    struct waiting_category *next;
    const struct category *category;
};

void add_category(const struct category *category) {
    if (!category->class) return; // of a weak library that is missing
    BOOL is_stub = category->class->isa == 1; // see Swift.c
    if (!is_stub && category->class->flags & CLASS_READY) {
        apply_category(category->class, category);
        return;
    }
    struct waiting_category *entry = allocate(sizeof *entry);
    entry->category = category;
    struct waiting_category **end =
        (struct waiting_category **)map_add(&waiting_categories, category->class);
    while (*end) end = &(*end)->next;
    *end = entry;
}

// Categories of a stub are for the class that Swift made for it.
void move_categories(const void *stub, Class class) {
    struct waiting_category *waiting = map_remove(&waiting_categories, stub);
    if (!waiting) return;
    struct waiting_category **end = (struct waiting_category **)map_add(&waiting_categories, class);
    while (*end) end = &(*end)->next;
    *end = waiting;
}

// ---- The first use of a class ----

// Move the instance variables if the superclass has grown since the program
// was compiled.
static void place_ivars(struct class_info *info, const struct class_info *super) {
    if (!super || super->instance_size <= info->instance_start) return;
    uint32_t alignment = 1;
    const struct ivar_list *list = info->ivars;
    for (uint32_t i = 0; list && i < list->count; i++) {
        uint32_t power = list->ivars[i].alignment;
        uint32_t own = power == ~0u ? 8 : 1u << power;
        if (own > alignment) alignment = own;
    }
    uint32_t shift = super->instance_size - info->instance_start;
    shift = (shift + alignment - 1) & ~(alignment - 1);
    for (uint32_t i = 0; list && i < list->count; i++) {
        if (list->ivars[i].offset) *list->ivars[i].offset += (int32_t)shift;
    }
    info->instance_start += shift;
    info->instance_size += shift;
}

void add_ready_class(Class class) {
    static size_t capacity;
    if (ready_class_count == capacity) {
        capacity = capacity ? 2 * capacity : 256;
        ready_classes = realloc(ready_classes, capacity * sizeof *ready_classes);
        if (!ready_classes) fatal("out of memory");
    }
    ready_classes[ready_class_count++] = class;
}

static void prepare(Class class) {
    const struct class_data *data = (const struct class_data *)(class->data & ISA_CLASS);
    struct class_info *info = allocate(sizeof *info);
    info->flags = data->flags | DATA_READY;
    info->instance_start = data->instance_start;
    info->instance_size = data->instance_size;
    info->name = data->name;
    info->data = data;
    info->ivars = data->ivars;
    info->methods = read_methods(data->methods, 1);
    add_properties(info, data->properties);
    add_protocols(info, data->protocols);
    class->data = (class->data & 7) | (uintptr_t)info;
    class->flags = 0;
    lose_cache(class);

    Class super = class->superclass;
    place_ivars(info, super ? info_of(super) : NULL);
    uintptr_t flags = super ? super->flags & (CLASS_HAS_CONSTRUCTOR | CLASS_HAS_DESTRUCTOR) : 0;
    if (!(info->flags & DATA_META)) {
        Method constructor = find_own_method(class, selectors.construct);
        Method destructor = find_own_method(class, selectors.destruct);
        if (info->flags & DATA_HAS_CONSTRUCTOR && constructor) {
            info->constructor = constructor->code;
            flags |= CLASS_HAS_CONSTRUCTOR;
        }
        if (info->flags & (DATA_HAS_CONSTRUCTOR | DATA_HAS_DESTRUCTOR) && destructor) {
            info->destructor = destructor->code;
            flags |= CLASS_HAS_DESTRUCTOR;
        }
    }
    class->flags = flags;
}

// Prepare a class with its metaclass, after the classes above it.
Class make_ready(Class class) {
    if (!class || class->flags & CLASS_READY) return class;
    if (is_meta(class)) fatal("a message to a class that was not loaded");
    make_ready(class->superclass);
    Class meta = class_of((id)class);
    prepare(meta->superclass == class ? class : meta); // the root metaclass is below the root
    prepare(meta->superclass == class ? meta : class);
    info_of(meta)->instance_class = class;

    struct waiting_category *waiting = map_remove(&waiting_categories, class);
    while (waiting) {
        struct waiting_category *next = waiting->next;
        apply_category(class, waiting->category);
        free(waiting);
        waiting = next;
    }
    set_default_flags(class);
    set_default_flags(meta);
    add_ready_class(class);
    add_ready_class(meta);
    __atomic_fetch_or(&meta->flags, CLASS_READY, __ATOMIC_RELEASE);
    __atomic_fetch_or(&class->flags, CLASS_READY, __ATOMIC_RELEASE);
    return class;
}

Class ready(Class class) {
    if (!class || flags_of(class) & CLASS_READY) return class;
    run_swift_initializers(class);
    lock_runtime();
    make_ready(class);
    unlock_runtime();
    return class;
}

// The class of an object, ready. A metaclass gets ready with its class, which
// is the object then.
Class ready_class_of(id object) {
    Class class = class_of(object);
    if (!(flags_of(class) & CLASS_READY)) ready(is_meta(class) ? (Class)object : class);
    return class;
}

// ---- +initialize ----

static pthread_mutex_t initialize_lock = MUTEX_INITIALIZER;
static pthread_cond_t initialize_change = COND_INITIALIZER;

// Send +initialize to a class that is ready, after the ones above it. Another
// thread that needs the class waits until it is done.
void initialize(Class class) {
    if (flags_of(class) & CLASS_INITIALIZED) return;
    if (class->superclass) initialize(class->superclass);
    struct class_info *info = info_of(class);
    pthread_mutex_lock(&initialize_lock);
    void *self = pthread_self();
    while (info->initializer && info->initializer != self) {
        pthread_cond_wait(&initialize_change, &initialize_lock);
    }
    BOOL is_mine = !info->initializer && !(flags_of(class) & CLASS_INITIALIZED);
    if (is_mine) info->initializer = self;
    pthread_mutex_unlock(&initialize_lock);
    if (!is_mine) return;

    Class meta = class_of((id)class);
    lock_runtime();
    Method method = find_method(meta, selectors.initialize);
    unlock_runtime();
    if (method) {
        send_initialize(class, method->code);
    } else {
        initialize_done(class);
    }
}

void initialize_done(Class class) {
    Class meta = class_of((id)class);
    pthread_mutex_lock(&initialize_lock);
    info_of(class)->initializer = NULL;
    __atomic_fetch_or(&meta->flags, CLASS_INITIALIZED, __ATOMIC_RELEASE);
    __atomic_fetch_or(&class->flags, CLASS_INITIALIZED, __ATOMIC_RELEASE);
    pthread_cond_broadcast(&initialize_change);
    pthread_mutex_unlock(&initialize_lock);
}

void start_class_of(id object) {
    Class class = ready_class_of(object);
    initialize(is_meta(class) ? info_of(class)->instance_class : class);
}

// ---- Lookup ----

static struct cache_entry *free_entry(struct cache *cache, SEL name) {
    uint64_t at = (uint64_t)name ^ (uint64_t)name >> 7; // as in Message.c
    while (cache->entries[at & cache->mask].name) at++;
    return &cache->entries[at & cache->mask];
}

// objc_msgSend reads the cache without the lock, so the code is written before
// the name, and a full cache is replaced by a larger one.
static void fill_cache(Class class, SEL name, IMP code) {
    struct cache *cache = class->cache;
    for (uint64_t at = 0; at <= cache->mask; at++) {
        if (cache->entries[at].name == name) return; // another thread was faster
    }
    if (4 * (cache->used + 1) > 3 * (cache->mask + 1)) {
        uint64_t capacity = cache->mask ? 2 * (cache->mask + 1) : 4;
        struct cache *larger =
            allocate(sizeof *larger + capacity * sizeof *larger->entries);
        larger->mask = capacity - 1;
        larger->used = cache->used;
        for (uint64_t at = 0; at <= cache->mask; at++) {
            struct cache_entry entry = cache->entries[at];
            if (entry.name) *free_entry(larger, entry.name) = entry;
        }
        cache = larger;
    }
    struct cache_entry *entry = free_entry(cache, name);
    entry->code = code;
    __atomic_store_n(&entry->name, name, __ATOMIC_RELEASE);
    cache->used++;
    __atomic_store_n(&class->cache, cache, __ATOMIC_RELEASE);
}

// Give the class a chance to add the method now.
static BOOL ask_class(Class class, SEL name) {
    BOOL meta = is_meta(class);
    Class receiver = meta ? info_of(class)->instance_class : class;
    SEL question = meta ? selectors.resolve_class_method : selectors.resolve_instance_method;
    if (name == selectors.resolve_class_method || name == selectors.resolve_instance_method) {
        return 0;
    }
    lock_runtime();
    Method method = find_method(class_of((id)receiver), question);
    // NSObject's own answer is always no.
    BOOL is_default = !method || method == find_own_method(&nsobject_meta, question);
    unlock_runtime();
    return !is_default && SENDER(BOOL, SEL)((id)receiver, question, name);
}

static Method find_or_ask(Class class, SEL name) {
    lock_runtime();
    Method method = find_method(class, name);
    unlock_runtime();
    if (method || !ask_class(class, name)) return method;
    lock_runtime();
    method = find_method(class, name);
    unlock_runtime();
    return method;
}

Method lookup_method(Class class, SEL name) {
    if (!class || !name) return NULL;
    return find_or_ask(ready(class), name);
}

// The code for a message that the cache does not have.
IMP find_code(id receiver, SEL name, Class class) {
    if (!(flags_of(class) & CLASS_INITIALIZED)) {
        ready_class_of(receiver); // `class` is that one or above it
        initialize(is_meta(class) ? info_of(class)->instance_class : class);
    }
    if (!find_or_ask(class, name)) return _objc_msgForward;
    lock_runtime();
    // Look again: the method may have been replaced meanwhile.
    Method method = find_method(class, name);
    IMP code = method ? method->code : _objc_msgForward;
    // While +initialize runs, other threads have to come here and wait.
    if (method && flags_of(class) & CLASS_INITIALIZED) fill_cache(class, name, code);
    unlock_runtime();
    return code;
}
