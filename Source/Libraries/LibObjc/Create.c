// Classes and protocols that a program makes while it runs.
#include "Runtime.h"

void make_class(Class class, Class meta, Class super, const char *name) {
    struct class_info *info = allocate(sizeof *info), *meta_info = allocate(sizeof *meta_info);
    uint32_t root = super ? 0 : DATA_ROOT;
    info->flags = DATA_READY | root;
    meta_info->flags = DATA_READY | DATA_META | root;
    info->name = meta_info->name = name;
    info->instance_start = info->instance_size =
        super ? info_of(super)->instance_size : (uint32_t)sizeof(struct objc_object);
    meta_info->instance_start = meta_info->instance_size = sizeof(struct objc_class);
    meta_info->instance_class = class;
    class->data = (uintptr_t)info;
    meta->data = (uintptr_t)meta_info;

    // Every metaclass is an object of the root metaclass.
    Class root_meta = super ? class_of((id)class_of((id)super)) : meta;
    class->isa = (uintptr_t)meta;
    meta->isa = (uintptr_t)root_meta;
    class->superclass = super;
    meta->superclass = super ? class_of((id)super) : class;
    lose_cache(class);
    lose_cache(meta);

    uintptr_t inherited = CLASS_HAS_CONSTRUCTOR | CLASS_HAS_DESTRUCTOR;
    class->flags = CLASS_READY | (super ? super->flags & inherited : 0);
    meta->flags = CLASS_READY;
    set_default_flags(class);
    set_default_flags(meta);
}

// The methods of a Swift class are in the class, so that a subclass made here needs a copy of
// them, as alloc_class_for_subclass in objc4 does it.
static Class allocate_class(Class super, size_t extra) {
    if (!super || !swift_marker(super)) return allocate(sizeof(struct objc_class) + extra);
    const struct swift_class *from = (const struct swift_class *)super;
    char *start = allocate(from->size + extra);
    memcpy(start, start_of_class(super), from->size);
    struct swift_class *class = (struct swift_class *)(start + from->address);
    memset(&class->class, 0, sizeof class->class);
    class->description = NULL; // Swift takes it for its superclass
    return &class->class;
}

// The extra bytes follow the class. The class can be found once it is
// registered.
EXPORT Class objc_allocateClassPair(Class super, const char *name, size_t extra) {
    if (!name || (super && is_meta(super))) return NULL;
    ready(super);
    lock_runtime();
    Class class = NULL;
    BOOL is_usable = !super || !(super->flags & CLASS_IN_CONSTRUCTION);
    if (is_usable && !names_find(&class_names, name)) {
        class = allocate_class(super, extra);
        Class meta = allocate_class(super, extra);
        char *kept = strdup(name);
        if (!kept) fatal("out of memory");
        make_class(class, meta, super, kept);
        if (super) {
            class->data |= swift_marker(super);
            meta->data |= swift_marker(super);
        }
        class->flags |= CLASS_IN_CONSTRUCTION;
    }
    unlock_runtime();
    return class;
}

EXPORT void objc_registerClassPair(Class class) {
    if (!class) return;
    lock_runtime();
    if (class->flags & CLASS_IN_CONSTRUCTION) {
        class->flags &= ~(uintptr_t)CLASS_IN_CONSTRUCTION;
        *names_add(&class_names, info_of(class)->name) = class;
        add_ready_class(class);
        add_ready_class(class_of((id)class));
    }
    unlock_runtime();
}

static void free_class(Class class) {
    struct class_info *info = info_of(class);
    struct ivar_list *ivars = (struct ivar_list *)info->ivars;
    for (uint32_t i = 0; ivars && i < ivars->count; i++) {
        free(ivars->ivars[i].offset);
        free((void *)ivars->ivars[i].name);
        free((void *)ivars->ivars[i].types);
    }
    free(ivars);
    for (struct methods *next, *at = info->methods; at; at = next) {
        next = at->next;
        free(at);
    }
    for (struct properties *next, *at = info->properties; at; at = next) {
        next = at->next;
        free(at);
    }
    for (struct protocols *next, *at = info->protocols; at; at = next) {
        next = at->next;
        free(at);
    }
    free(info->layouts[0]);
    free(info->layouts[1]);
    free(info);
    free(start_of_class(class));
}

// For a class that has no objects and no subclasses any more.
EXPORT void objc_disposeClassPair(Class class) {
    if (!class || info_of(class)->data) return;
    Class meta = class_of((id)class);
    lock_runtime();
    void **known = names_find(&class_names, info_of(class)->name);
    if (known && *known == class) names_remove(&class_names, info_of(class)->name);
    size_t kept = 0;
    for (size_t i = 0; i < ready_class_count; i++) {
        Class at = ready_classes[i];
        if (at != class && at != meta) ready_classes[kept++] = at;
    }
    ready_class_count = kept;
    unlock_runtime();
    free((void *)info_of(class)->name);
    free_class(meta);
    free_class(class);
}

EXPORT BOOL class_addIvar(Class class, const char *name, size_t size, uint8_t alignment,
                          const char *types) {
    if (!class || is_meta(class) || !(class->flags & CLASS_IN_CONSTRUCTION)) return 0;
    if (alignment > 31 || size > UINT32_MAX) return 0;
    struct class_info *info = info_of(class);
    uint32_t mask = (1u << alignment) - 1, start = (info->instance_size + mask) & ~mask;
    if (start < info->instance_size || start + size > INT32_MAX) return 0;
    if (name && *name) {
        for (Class at = class; at; at = at->superclass) {
            const struct ivar_list *list = info_of(at)->ivars;
            for (uint32_t i = 0; list && i < list->count; i++) {
                if (list->ivars[i].name && strcmp(list->ivars[i].name, name) == 0) return 0;
            }
        }
    }
    struct ivar_list *list = (struct ivar_list *)info->ivars;
    uint32_t count = list ? list->count : 0;
    list = realloc(list, sizeof *list + (count + 1) * sizeof *list->ivars);
    int32_t *offset = malloc(sizeof *offset);
    if (!list || !offset) fatal("out of memory");
    *offset = (int32_t)start;
    list->entry_size = sizeof *list->ivars;
    list->count = count + 1;
    list->ivars[count] = (struct objc_ivar){
        offset, name ? strdup(name) : NULL, strdup(types ? types : ""), alignment, (uint32_t)size,
    };
    info->ivars = list;
    info->instance_size = start + (uint32_t)size;
    return 1;
}

static void set_layout(Class class, int which, const uint8_t *layout) {
    if (!class || !(class->flags & CLASS_IN_CONSTRUCTION)) return;
    struct class_info *info = info_of(class);
    free(info->layouts[which]);
    info->layouts[which] = layout ? (uint8_t *)strdup((const char *)layout) : NULL;
}
EXPORT void class_setIvarLayout(Class class, const uint8_t *layout) {
    set_layout(class, 0, layout);
}
EXPORT void class_setWeakIvarLayout(Class class, const uint8_t *layout) {
    set_layout(class, 1, layout);
}

// Programs should not do this, but some do. Variables do not move.
EXPORT Class class_setSuperclass(Class class, Class super) {
    if (!class || !super) return NULL;
    ready(class);
    ready(super);
    if (flags_of(class) & CLASS_INITIALIZED) initialize(super); // or it never would be
    lock_runtime();
    Class old = class->superclass, meta = class_of((id)class);
    class->superclass = super;
    meta->superclass = class_of((id)super);
    uintptr_t inherited = CLASS_HAS_CONSTRUCTOR | CLASS_HAS_DESTRUCTOR;
    __atomic_fetch_or(&class->flags, super->flags & inherited, __ATOMIC_RELEASE);
    // The classes below inherit other methods now. Those above come first in
    // the list, so their flags are right when a class looks at them.
    for (size_t i = 0; i < ready_class_count; i++) {
        Class at = ready_classes[i];
        if (!is_subclass(at, class) && !is_subclass(at, meta)) continue;
        lose_cache(at);
        set_default_flags(at);
    }
    unlock_runtime();
    return old;
}

// ---- Protocols ----

EXPORT Protocol *objc_allocateProtocol(const char *name) {
    if (!name || objc_getProtocol(name)) return NULL;
    Protocol *protocol = allocate(sizeof *protocol);
    protocol->name = strdup(name);
    protocol->size = sizeof *protocol;
    return protocol; // without a class until it is registered
}

EXPORT void objc_registerProtocol(Protocol *protocol) {
    if (!protocol || protocol->isa) return;
    lock_runtime();
    void **known = names_add(&protocol_names, protocol->name);
    if (!*known) *known = protocol;
    protocol->isa = (uintptr_t)&protocol_class;
    unlock_runtime();
}

// A list with room for one more entry, which has a header of eight bytes.
static void *grow(const void *list, size_t count, size_t entry_size) {
    void *larger = realloc((void *)list, 8 + (count + 1) * entry_size);
    if (!larger) fatal("out of memory");
    return larger;
}

EXPORT void protocol_addMethodDescription(Protocol *protocol, SEL name, const char *types,
                                          BOOL required, BOOL instance) {
    if (!protocol || protocol->isa || !name) return;
    const struct method_list **place =
        &protocol->methods[(required ? 0 : 2) + (instance ? 0 : 1)];
    uint32_t count = *place ? (*place)->count : 0;
    struct method_list *list = grow(*place, count, sizeof(struct objc_method));
    *list = (struct method_list){sizeof(struct objc_method), count + 1};
    ((struct objc_method *)(list + 1))[count] =
        (struct objc_method){name, types ? strdup(types) : NULL, NULL};
    *place = list;
}

EXPORT void protocol_addProtocol(Protocol *protocol, Protocol *above) {
    if (!protocol || protocol->isa || !above) return;
    uint64_t count = protocol->protocols ? protocol->protocols->count : 0;
    struct protocol_list *list = grow(protocol->protocols, count, sizeof(Protocol *));
    list->count = count + 1;
    list->protocols[count] = above;
    protocol->protocols = list;
}

// Optional properties are not recorded anywhere, as in the compiler's tables.
EXPORT void protocol_addProperty(Protocol *protocol, const char *name,
                                 const struct attribute *attributes, unsigned attribute_count,
                                 BOOL required, BOOL instance) {
    if (!protocol || protocol->isa || !name || !required) return;
    const struct property_list **place =
        instance ? &protocol->properties : &protocol->class_properties;
    uint32_t count = *place ? (*place)->count : 0;
    struct property_list *list = grow(*place, count, sizeof(struct objc_property));
    list->entry_size = sizeof(struct objc_property);
    list->count = count + 1;
    list->properties[count] =
        (struct objc_property){strdup(name), join_attributes(attributes, attribute_count)};
    *place = list;
}
