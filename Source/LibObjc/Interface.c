// The functions of objc/runtime.h that look at classes, methods and protocols.
#include "Runtime.h"

// A list that the program frees: `count` pointers and a NULL, or NULL if empty.
struct collection {
    unsigned count;
    void **items;
};
static void collect(struct collection *collection, const void *item) {
    size_t size = (collection->count + 2) * sizeof(void *);
    collection->items = realloc(collection->items, size);
    if (!collection->items) fatal("out of memory");
    collection->items[collection->count++] = (void *)item;
    collection->items[collection->count] = NULL;
}
static void *finish(const struct collection *collection, unsigned *count) {
    if (count) *count = collection->count;
    return collection->items;
}

// ---- Objects ----

EXPORT Class object_getClass(id object) { return object ? ready_class_of(object) : NULL; }
EXPORT const char *object_getClassName(id object) { return class_getName(object_getClass(object)); }
EXPORT BOOL object_isClass(id object) { return object && is_meta(class_of(object)); }

EXPORT void *object_getIndexedIvars(id object) {
    if (!object) return NULL;
    // The extra bytes of a class made by objc_allocateClassPair follow it.
    if (object_isClass(object)) return (Class)object + 1;
    return (char *)object + ((info_of(class_of(object))->instance_size + 7) & ~7u);
}

EXPORT id class_createInstance(Class class, size_t extra) {
    if (!class) return NULL;
    initialize(ready(class));
    return create_instance(class, extra, NULL);
}
EXPORT id objc_constructInstance(Class class, void *memory) {
    if (!class || !memory) return NULL;
    initialize(ready(class));
    return create_instance(class, 0, memory);
}

EXPORT id object_copy(id object, size_t size) {
    if (!object) return NULL;
    Class class = object_getClass(object);
    size_t instance_size = info_of(class)->instance_size;
    size_t extra = size > instance_size ? size - instance_size : 0;
    id copy = class_createInstance(class, extra);
    if (copy) memcpy(copy + 1, object + 1, instance_size + extra - sizeof *object);
    return copy;
}

// ---- Classes ----

EXPORT Class objc_lookUpClass(const char *name) {
    if (!name) return NULL;
    lock_runtime();
    void **found = names_find(&class_names, name);
    Class class = found ? *found : NULL;
    if (class && !(class->flags & CLASS_READY)) class = is_complete(class) ? make_ready(class) : NULL;
    unlock_runtime();
    return class;
}
EXPORT Class objc_getClass(const char *name) { return objc_lookUpClass(name); }
EXPORT Class objc_getRequiredClass(const char *name) {
    Class class = objc_lookUpClass(name);
    if (!class) fatal("class %s does not exist", name ? name : "(null)");
    return class;
}
EXPORT Class objc_getMetaClass(const char *name) {
    Class class = objc_lookUpClass(name);
    return class ? class_of((id)class) : NULL;
}

EXPORT Class *objc_copyClassList(unsigned *count) {
    struct collection classes = {0};
    lock_runtime();
    const struct map *map = &class_names.map;
    for (size_t i = 0; i < map->capacity; i++) {
        Class class = map->entries[i].value;
        if (class && is_complete(class)) collect(&classes, make_ready(class));
    }
    unlock_runtime();
    return finish(&classes, count);
}
EXPORT int objc_getClassList(Class *buffer, int size) {
    unsigned count;
    Class *classes = objc_copyClassList(&count);
    for (unsigned i = 0; buffer && (int)i < size && i < count; i++) buffer[i] = classes[i];
    free(classes);
    return (int)count;
}

EXPORT const char *class_getName(Class class) { return class ? info_of(ready(class))->name : "nil"; }
EXPORT BOOL class_isMetaClass(Class class) { return class && is_meta(class); }
EXPORT Class class_getSuperclass(Class class) { return class ? ready(class)->superclass : NULL; }
EXPORT size_t class_getInstanceSize(Class class) {
    return class ? (info_of(ready(class))->instance_size + 7) & ~7u : 0;
}
EXPORT int class_getVersion(Class class) { return class ? info_of(ready(class))->version : 0; }
EXPORT void class_setVersion(Class class, int version) {
    if (class) info_of(ready(class))->version = version;
}

EXPORT const uint8_t *class_getIvarLayout(Class class) {
    if (!class) return NULL;
    struct class_info *info = info_of(ready(class));
    return info->data ? info->data->ivar_layout : info->layouts[0];
}
EXPORT const uint8_t *class_getWeakIvarLayout(Class class) {
    if (!class) return NULL;
    struct class_info *info = info_of(ready(class));
    return info->data ? info->data->weak_ivar_layout : info->layouts[1];
}

static Class *classes_of(const struct header *header, size_t *count) {
    static const char *const segments[] = {"__DATA", "__DATA_CONST"};
    for (size_t at = 0; at < 2; at++) {
        unsigned long size;
        Class *list = getsectiondata(header, segments[at], "__objc_classlist", &size);
        if ((*count = size / sizeof *list)) return list;
    }
    return NULL;
}
static const struct header *image_of(Class class) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const struct header *header = _dyld_get_image_header(i);
        size_t count;
        Class *list = classes_of(header, &count);
        for (size_t j = 0; j < count; j++) {
            if (list[j] == class) return header;
        }
    }
    return NULL;
}
// The names of the classes in an image, given by its name. The program frees the
// list, which ends with NULL.
EXPORT const char **objc_copyClassNamesForImage(const char *image, unsigned *count) {
    if (count) *count = 0;
    for (uint32_t i = 0; image && i < _dyld_image_count(); i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name || strcmp(name, image)) continue;
        size_t size;
        Class *list = classes_of(_dyld_get_image_header(i), &size);
        const char **names = allocate((size + 1) * sizeof *names);
        for (size_t j = 0; j < size; j++) names[j] = class_getName(list[j]);
        if (count) *count = (unsigned)size;
        return names;
    }
    return NULL;
}
EXPORT const char *class_getImageName(Class class) {
    const struct header *header = class ? image_of(class) : NULL;
    for (uint32_t i = 0; header && i < _dyld_image_count(); i++) {
        if (_dyld_get_image_header(i) == header) return _dyld_get_image_name(i);
    }
    return NULL;
}

// ---- Methods ----

EXPORT Method class_getInstanceMethod(Class class, SEL name) { return lookup_method(class, name); }
EXPORT Method class_getClassMethod(Class class, SEL name) {
    if (!class) return NULL;
    return lookup_method(is_meta(class) ? class : class_of((id)ready(class)), name);
}
EXPORT IMP class_getMethodImplementation(Class class, SEL name) {
    if (!class || !name) return NULL;
    Method method = lookup_method(class, name);
    return method ? method->code : _objc_msgForward;
}
EXPORT IMP class_lookupMethod(Class class, SEL name) {
    return class_getMethodImplementation(class, name);
}
EXPORT BOOL class_respondsToSelector(Class class, SEL name) {
    return lookup_method(class, name) != NULL;
}
EXPORT BOOL class_respondsToMethod(Class class, SEL name) {
    return class_respondsToSelector(class, name);
}

EXPORT Method *class_copyMethodList(Class class, unsigned *count) {
    struct collection methods = {0};
    if (class) {
        lock_runtime();
        struct methods *list = info_of(make_ready(class))->methods;
        for (; list; list = list->next) {
            for (uint32_t i = 0; i < list->count; i++) collect(&methods, &list->list[i]);
        }
        unlock_runtime();
    }
    return finish(&methods, count);
}

EXPORT SEL method_getName(Method method) { return method ? method->name : NULL; }
EXPORT const char *method_getTypeEncoding(Method method) { return method ? method->types : NULL; }
EXPORT IMP method_getImplementation(Method method) { return method ? method->code : NULL; }

struct description {
    SEL name;
    char *types;
};
EXPORT struct description *method_getDescription(Method method) {
    return (struct description *)method; // which starts with the same two fields
}

// Nothing says which class a method belongs to, so all caches may know it.
EXPORT IMP method_setImplementation(Method method, IMP code) {
    if (!method || !code) return NULL;
    lock_runtime();
    IMP old = method->code;
    method->code = code;
    methods_changed(NULL, method->name);
    unlock_runtime();
    return old;
}
EXPORT void method_exchangeImplementations(Method left, Method right) {
    if (!left || !right) return;
    lock_runtime();
    IMP code = left->code;
    left->code = right->code;
    right->code = code;
    methods_changed(NULL, left->name);
    methods_changed(NULL, right->name);
    unlock_runtime();
}

static void add_method(Class class, SEL name, IMP code, const char *types) {
    struct methods *methods = allocate(sizeof *methods + sizeof *methods->list);
    methods->count = 1;
    methods->list[0] = (struct objc_method){name, types ? strdup(types) : "", code};
    add_methods(class, methods);
}

EXPORT BOOL class_addMethod(Class class, SEL name, IMP code, const char *types) {
    if (!class || !name) return 0;
    lock_runtime();
    BOOL is_new = !find_own_method(make_ready(class), name);
    if (is_new) add_method(class, name, code, types);
    unlock_runtime();
    return is_new;
}
EXPORT IMP class_replaceMethod(Class class, SEL name, IMP code, const char *types) {
    if (!class || !name) return NULL;
    lock_runtime();
    Method method = find_own_method(make_ready(class), name);
    IMP old = method ? method->code : NULL;
    if (method) {
        method->code = code;
        methods_changed(class, name);
    } else {
        add_method(class, name, code, types);
    }
    unlock_runtime();
    return old;
}

EXPORT void _objc_flush_caches(Class class) {
    // methods_changed keeps every cache right.
    (void)class;
}

// ---- Instance variables ----

EXPORT const char *ivar_getName(Ivar ivar) { return ivar ? ivar->name : NULL; }
EXPORT const char *ivar_getTypeEncoding(Ivar ivar) { return ivar ? ivar->types : NULL; }
EXPORT ptrdiff_t ivar_getOffset(Ivar ivar) { return ivar && ivar->offset ? *ivar->offset : 0; }

EXPORT Ivar class_getInstanceVariable(Class class, const char *name) {
    if (!class || !name) return NULL;
    for (ready(class); class; class = class->superclass) {
        const struct ivar_list *list = info_of(class)->ivars;
        for (uint32_t i = 0; list && i < list->count; i++) {
            const struct objc_ivar *ivar = &list->ivars[i];
            if (ivar->name && strcmp(ivar->name, name) == 0) return (Ivar)ivar;
        }
    }
    return NULL;
}
EXPORT Ivar class_getClassVariable(Class class, const char *name) {
    return class ? class_getInstanceVariable(class_of((id)ready(class)), name) : NULL;
}

EXPORT Ivar *class_copyIvarList(Class class, unsigned *count) {
    struct collection ivars = {0};
    const struct ivar_list *list = class ? info_of(ready(class))->ivars : NULL;
    for (uint32_t i = 0; list && i < list->count; i++) {
        if (list->ivars[i].offset) collect(&ivars, &list->ivars[i]); // others are bit fields' ends
    }
    return finish(&ivars, count);
}

// Whether a layout names the word at `offset`. Each byte says how many words to
// skip and then how many it names.
static BOOL is_in_layout(const uint8_t *layout, size_t base, size_t offset) {
    if (!layout || offset < base || offset % 8) return 0;
    size_t word = (offset - base) / 8, at = 0;
    for (; *layout; layout++) {
        at += *layout >> 4;
        if (word < at) return 0;
        at += *layout & 15;
        if (word < at) return 1;
    }
    return 0;
}

// How the code that declares a variable keeps the object in it.
static enum { NOT_KEPT, STRONG, WEAK } kind_of(id object, Ivar ivar, BOOL strong_by_default) {
    for (Class class = object_getClass(object); class; class = class->superclass) {
        const struct class_info *info = info_of(class);
        const struct ivar_list *list = info->ivars;
        if (!list || ivar < list->ivars || ivar >= list->ivars + list->count) continue;
        size_t base = (info->instance_start + (size_t)7) & ~(size_t)7;
        size_t offset = (size_t)ivar_getOffset(ivar);
        if (!(info->flags & (DATA_IS_ARC | DATA_HAS_WEAK))) break;
        if (is_in_layout(class_getWeakIvarLayout(class), base, offset)) return WEAK;
        if (!(info->flags & DATA_IS_ARC)) break;
        return is_in_layout(class_getIvarLayout(class), base, offset) ? STRONG : NOT_KEPT;
    }
    return strong_by_default ? STRONG : NOT_KEPT;
}

static void set_ivar(id object, Ivar ivar, id value, BOOL strong_by_default) {
    if (!object || !ivar) return;
    id *slot = (id *)((char *)object + ivar_getOffset(ivar));
    switch (kind_of(object, ivar, strong_by_default)) {
    case WEAK: objc_storeWeak(slot, value); break;
    case STRONG: objc_storeStrong(slot, value); break;
    default: *slot = value;
    }
}

EXPORT id object_getIvar(id object, Ivar ivar) {
    if (!object || !ivar) return NULL;
    id *slot = (id *)((char *)object + ivar_getOffset(ivar));
    return kind_of(object, ivar, 0) == WEAK ? objc_loadWeak(slot) : *slot;
}
EXPORT void object_setIvar(id object, Ivar ivar, id value) { set_ivar(object, ivar, value, 0); }
EXPORT void object_setIvarWithStrongDefault(id object, Ivar ivar, id value) {
    set_ivar(object, ivar, value, 1);
}

static Ivar find_ivar(id object, const char *name) {
    return object ? class_getInstanceVariable(object_getClass(object), name) : NULL;
}
EXPORT Ivar object_getInstanceVariable(id object, const char *name, void **value) {
    Ivar ivar = find_ivar(object, name);
    if (value) *value = object_getIvar(object, ivar);
    return ivar;
}
EXPORT Ivar object_setInstanceVariable(id object, const char *name, void *value) {
    Ivar ivar = find_ivar(object, name);
    set_ivar(object, ivar, value, 0);
    return ivar;
}
EXPORT Ivar object_setInstanceVariableWithStrongDefault(id object, const char *name, void *value) {
    Ivar ivar = find_ivar(object, name);
    set_ivar(object, ivar, value, 1);
    return ivar;
}

// ---- Properties ----

EXPORT const char *property_getName(objc_property_t property) { return property->name; }
EXPORT const char *property_getAttributes(objc_property_t property) {
    return property ? property->attributes : NULL;
}

static objc_property_t find_property(const struct property_list *list, const char *name) {
    for (uint32_t i = 0; list && i < list->count; i++) {
        if (strcmp(list->properties[i].name, name) == 0) {
            return (objc_property_t)&list->properties[i];
        }
    }
    return NULL;
}

EXPORT objc_property_t class_getProperty(Class class, const char *name) {
    if (!class || !name) return NULL;
    lock_runtime();
    objc_property_t property = NULL;
    for (make_ready(class); class && !property; class = class->superclass) {
        struct properties *properties = info_of(class)->properties;
        for (; properties && !property; properties = properties->next) {
            property = find_property(properties->list, name);
        }
    }
    unlock_runtime();
    return property;
}

EXPORT objc_property_t *class_copyPropertyList(Class class, unsigned *count) {
    struct collection result = {0};
    if (class) {
        lock_runtime();
        struct properties *properties = info_of(make_ready(class))->properties;
        for (; properties; properties = properties->next) {
            for (uint32_t i = 0; i < properties->list->count; i++) {
                collect(&result, &properties->list->properties[i]);
            }
        }
        unlock_runtime();
    }
    return finish(&result, count);
}

// Attributes are separated by commas. A name is one letter, or longer in
// quotes. Values in quotes, as in T@"NSString", can have commas.
EXPORT struct attribute *property_copyAttributeList(objc_property_t property, unsigned *count) {
    if (count) *count = 0;
    if (!property || !property->attributes || !*property->attributes) return NULL;
    const char *text = property->attributes;
    size_t size = strlen(text), most = 1;
    for (const char *at = text; *at; at++) most += *at == ',';
    // The texts follow the list, so that one free is enough.
    struct attribute *list = calloc(1, (most + 1) * sizeof *list + 2 * size + 2);
    if (!list) return NULL;
    char *out = (char *)(list + most + 1);
    unsigned found = 0;
    while (*text) {
        size_t name_size = 1;
        const char *name = text;
        if (*text == '"') {
            name = text + 1;
            const char *end = strchr(name, '"');
            if (!end) break;
            name_size = (size_t)(end - name);
            text = end + 1;
        } else {
            text++;
        }
        const char *value = text;
        for (BOOL quoted = 0; *text && (quoted || *text != ','); text++) quoted ^= *text == '"';
        list[found].name = out;
        memcpy(out, name, name_size);
        out += name_size + 1;
        list[found++].value = out;
        memcpy(out, value, (size_t)(text - value));
        out += text - value + 1;
        if (*text) text++;
    }
    if (count) *count = found;
    return list;
}

EXPORT char *property_copyAttributeValue(objc_property_t property, const char *name) {
    unsigned count;
    struct attribute *list = name ? property_copyAttributeList(property, &count) : NULL;
    char *value = NULL;
    for (unsigned i = 0; list && i < count && !value; i++) {
        if (strcmp(list[i].name, name) == 0) value = strdup(list[i].value);
    }
    free(list);
    return value;
}

// "T@\"NSString\",C,N" from a list.
char *join_attributes(const struct attribute *attributes, unsigned count) {
    size_t size = 1;
    for (unsigned i = 0; i < count; i++) {
        size += strlen(attributes[i].name) + strlen(attributes[i].value) + 3;
    }
    char *text = allocate(size), *out = text;
    for (unsigned i = 0; i < count; i++) {
        const char *pattern = attributes[i].name[0] && attributes[i].name[1] ? "%s\"%s\"%s" : "%s%s%s";
        out += snprintf(out, size - (size_t)(out - text), pattern, i ? "," : "", attributes[i].name,
                        attributes[i].value);
    }
    return text;
}

static BOOL set_property(Class class, const char *name, const struct attribute *attributes,
                         unsigned count, BOOL replace) {
    if (!class || !name) return 0;
    lock_runtime();
    struct class_info *info = info_of(make_ready(class));
    objc_property_t old = NULL;
    for (struct properties *at = info->properties; at && !old; at = at->next) {
        old = find_property(at->list, name);
    }
    if (!old || replace) {
        // A replaced property comes first and hides the old one.
        struct property_list *list = allocate(sizeof *list + sizeof *list->properties);
        list->entry_size = sizeof *list->properties;
        list->count = 1;
        list->properties[0].name = strdup(name);
        list->properties[0].attributes = join_attributes(attributes, count);
        struct properties *properties = allocate(sizeof *properties);
        *properties = (struct properties){info->properties, list};
        info->properties = properties;
    }
    unlock_runtime();
    return !old;
}
EXPORT BOOL class_addProperty(Class class, const char *name, const struct attribute *attributes,
                              unsigned count) {
    return set_property(class, name, attributes, count, 0);
}
EXPORT void class_replaceProperty(Class class, const char *name,
                                  const struct attribute *attributes, unsigned count) {
    set_property(class, name, attributes, count, 1);
}

// ---- Protocols ----

EXPORT Protocol *objc_getProtocol(const char *name) {
    if (!name) return NULL;
    lock_runtime();
    void **found = names_find(&protocol_names, name);
    Protocol *protocol = found ? *found : NULL;
    unlock_runtime();
    return protocol;
}
EXPORT Protocol **objc_copyProtocolList(unsigned *count) {
    struct collection protocols = {0};
    lock_runtime();
    const struct map *map = &protocol_names.map;
    for (size_t i = 0; i < map->capacity; i++) {
        if (map->entries[i].value) collect(&protocols, map->entries[i].value);
    }
    unlock_runtime();
    return finish(&protocols, count);
}

EXPORT const char *protocol_getName(Protocol *protocol) { return protocol ? protocol->name : "nil"; }
EXPORT BOOL protocol_isEqual(Protocol *left, Protocol *right) {
    return left == right || (left && right && strcmp(left->name, right->name) == 0);
}

// The tables name protocols of their own image, so names decide.
static BOOL has_protocol(const struct protocol_list *list, const Protocol *wanted) {
    for (uint64_t i = 0; list && i < list->count; i++) {
        const Protocol *protocol = list->protocols[i];
        if (strcmp(protocol->name, wanted->name) == 0) return 1;
        if (has_protocol(protocol->protocols, wanted)) return 1;
    }
    return 0;
}
EXPORT BOOL protocol_conformsToProtocol(Protocol *protocol, Protocol *other) {
    if (!protocol || !other) return 0;
    return protocol_isEqual(protocol, other) || has_protocol(protocol->protocols, other);
}

// Only the class itself, not the ones above it.
EXPORT BOOL class_conformsToProtocol(Class class, Protocol *wanted) {
    if (!class || !wanted) return 0;
    lock_runtime();
    struct protocols *protocols = info_of(make_ready(class))->protocols;
    while (protocols && !has_protocol(protocols->list, wanted)) protocols = protocols->next;
    unlock_runtime();
    return protocols != NULL;
}

EXPORT Protocol **class_copyProtocolList(Class class, unsigned *count) {
    struct collection result = {0};
    if (class) {
        lock_runtime();
        struct protocols *protocols = info_of(make_ready(class))->protocols;
        for (; protocols; protocols = protocols->next) {
            for (uint64_t i = 0; i < protocols->list->count; i++) {
                collect(&result, known_protocol(protocols->list->protocols[i]));
            }
        }
        unlock_runtime();
    }
    return finish(&result, count);
}
EXPORT Protocol **protocol_copyProtocolList(Protocol *protocol, unsigned *count) {
    struct collection result = {0};
    const struct protocol_list *list = protocol ? protocol->protocols : NULL;
    lock_runtime();
    for (uint64_t i = 0; list && i < list->count; i++) {
        collect(&result, known_protocol(list->protocols[i]));
    }
    unlock_runtime();
    return finish(&result, count);
}

EXPORT BOOL class_addProtocol(Class class, Protocol *protocol) {
    if (!class || !protocol) return 0;
    lock_runtime();
    struct class_info *info = info_of(make_ready(class));
    for (struct protocols *at = info->protocols; at; at = at->next) {
        if (has_protocol(at->list, protocol)) {
            unlock_runtime();
            return 0;
        }
    }
    struct protocol_list *list = allocate(sizeof *list + sizeof *list->protocols);
    list->count = 1;
    list->protocols[0] = protocol;
    struct protocols *protocols = allocate(sizeof *protocols);
    *protocols = (struct protocols){info->protocols, list};
    info->protocols = protocols;
    unlock_runtime();
    return 1;
}

static struct description describe(const struct method_list *list, uint32_t index) {
    uint32_t entry_size = list->entry_size & 0xfffc;
    const char *entry = (const char *)(list + 1) + index * entry_size;
    if (!(list->entry_size & LIST_RELATIVE)) {
        const struct objc_method *method = (const struct objc_method *)entry;
        SEL name = sel_registerName((const char *)method->name);
        return (struct description){name, (char *)method->types};
    }
    const struct relative_method *method = (const struct relative_method *)entry;
    SEL name = *(const SEL *)((const char *)&method->name + method->name);
    return (struct description){sel_registerName((const char *)name),
                                (char *)&method->types + method->types};
}
static const struct method_list *methods_of(Protocol *protocol, BOOL required, BOOL instance) {
    return protocol->methods[(required ? 0 : 2) + (instance ? 0 : 1)];
}

EXPORT struct description protocol_getMethodDescription(Protocol *protocol, SEL name, BOOL required,
                                                        BOOL instance) {
    if (!protocol || !name) return (struct description){0};
    const struct method_list *list = methods_of(protocol, required, instance);
    for (uint32_t i = 0; list && i < list->count; i++) {
        struct description description = describe(list, i);
        if (description.name == name) return description;
    }
    const struct protocol_list *above = protocol->protocols;
    for (uint64_t i = 0; above && i < above->count; i++) {
        struct description description =
            protocol_getMethodDescription(above->protocols[i], name, required, instance);
        if (description.name) return description;
    }
    return (struct description){0};
}

EXPORT struct description *protocol_copyMethodDescriptionList(Protocol *protocol, BOOL required,
                                                              BOOL instance, unsigned *count) {
    const struct method_list *list = protocol ? methods_of(protocol, required, instance) : NULL;
    if (count) *count = list ? list->count : 0;
    if (!list || !list->count) return NULL;
    struct description *result = allocate((list->count + 1) * sizeof *result);
    for (uint32_t i = 0; i < list->count; i++) result[i] = describe(list, i);
    return result;
}

static const struct property_list *properties_of(Protocol *protocol, BOOL instance) {
    if (instance) return protocol->properties;
    BOOL has_field = protocol->size > offsetof(struct objc_protocol, class_properties);
    return has_field ? protocol->class_properties : NULL;
}
// The compiler does not list optional properties.
EXPORT objc_property_t protocol_getProperty(Protocol *protocol, const char *name, BOOL required,
                                            BOOL instance) {
    if (!protocol || !name || !required) return NULL;
    objc_property_t property = find_property(properties_of(protocol, instance), name);
    const struct protocol_list *above = protocol->protocols;
    for (uint64_t i = 0; above && i < above->count && !property; i++) {
        property = protocol_getProperty(above->protocols[i], name, required, instance);
    }
    return property;
}
EXPORT objc_property_t *protocol_copyPropertyList2(Protocol *protocol, unsigned *count,
                                                   BOOL required, BOOL instance) {
    struct collection result = {0};
    const struct property_list *list =
        protocol && required ? properties_of(protocol, instance) : NULL;
    for (uint32_t i = 0; list && i < list->count; i++) collect(&result, &list->properties[i]);
    return finish(&result, count);
}
EXPORT objc_property_t *protocol_copyPropertyList(Protocol *protocol, unsigned *count) {
    return protocol_copyPropertyList2(protocol, count, 1, 1);
}

// ---- Loops over collections ----

static void (*mutation_handler)(id collection);
EXPORT void objc_setEnumerationMutationHandler(void (*handler)(id)) { mutation_handler = handler; }
EXPORT void objc_enumerationMutation(id collection) {
    if (!mutation_handler) fatal("a collection changed while a loop went through it");
    mutation_handler(collection);
}
