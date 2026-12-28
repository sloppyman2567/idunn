// The Objective-C tables of the program and its libraries, and +load.
#include "Runtime.h"

struct names class_names, protocol_names;

// Compilers and linkers put these sections into one of several segments.
static void *find_section(const struct header *header, const char *name, size_t *count) {
    static const char *const segments[] = {"__DATA", "__DATA_CONST", "__DATA_DIRTY"};
    unsigned long size = 0;
    void *section = NULL;
    for (size_t i = 0; i < 3 && !size; i++) {
        section = getsectiondata(header, segments[i], name, &size);
    }
    *count = size / sizeof(void *);
    return section;
}

Protocol *known_protocol(Protocol *protocol) {
    void **found = names_find(&protocol_names, protocol->name);
    return found ? *found : protocol;
}

// Whether no class above it is missing, which happens with weak libraries.
// With --allow-missing the address of a missing class may not be read, so this
// is only for classes that the program uses.
BOOL is_complete(Class class) {
    while (class->superclass) class = class->superclass;
    // Swift fills in the superclass of some classes.
    return (*(const uint32_t *)(class->data & ISA_CLASS) & (DATA_ROOT | DATA_HAS_SWIFT_INITIALIZER)) != 0;
}

static void read_names(const struct header *header) {
    size_t count;
    SEL *selector = find_section(header, "__objc_selrefs", &count);
    for (size_t i = 0; i < count; i++) {
        SEL known = sel_registerName((const char *)selector[i]);
        if (selector[i] != known) selector[i] = known;
    }
    Class *class = find_section(header, "__objc_classlist", &count);
    for (size_t i = 0; i < count; i++) {
        fix_swift_marker(class[i]);
        const struct class_data *data = (const struct class_data *)(class[i]->data & ISA_CLASS);
        void **known = names_add(&class_names, data->name);
        if (*known) {
            fprintf(__stderrp, "objc[%u]: class %s is in two images; one is ignored\n", getpid(),
                    data->name);
        } else {
            *known = class[i];
        }
    }
    Protocol **protocol = find_section(header, "__objc_protolist", &count);
    for (size_t i = 0; i < count; i++) {
        void **known = names_add(&protocol_names, protocol[i]->name);
        if (*known) continue;
        *known = protocol[i];
        protocol[i]->isa = (uintptr_t)&protocol_class;
    }
}

static void read_references(const struct header *header) {
    size_t count;
    Protocol **protocol = find_section(header, "__objc_protorefs", &count);
    for (size_t i = 0; i < count; i++) {
        Protocol *known = known_protocol(protocol[i]);
        if (protocol[i] != known) protocol[i] = known;
    }
    static const char *const lists[] = {"__objc_catlist", "__objc_catlist2"};
    for (size_t list = 0; list < 2; list++) {
        struct category **category = find_section(header, lists[list], &count);
        for (size_t i = 0; i < count; i++) add_category(category[i]);
    }
}

// ---- +load ----

static void load_class(Class class) {
    if (!class || class->flags & CLASS_LOADED) return;
    load_class(class->superclass);
    __atomic_fetch_or(&class->flags, CLASS_LOADED, __ATOMIC_RELAXED);
    // Its own +load, not one that a category brings.
    IMP load = NULL;
    lock_runtime();
    for (struct methods *methods = info_of(class_of((id)class))->methods; methods;
         methods = methods->next) {
        for (uint32_t i = 0; methods->is_original && i < methods->count; i++) {
            if (methods->list[i].name == selectors.load) load = methods->list[i].code;
        }
    }
    unlock_runtime();
    if (load) ((void (*)(id, SEL))load)((id)class, selectors.load);
}

static void load_category(const struct category *category) {
    if (!category->class || !category->class_methods) return;
    const struct method_list *list = category->class_methods;
    const char *entry = (const char *)(list + 1);
    for (uint32_t i = 0; i < list->count; i++, entry += list->entry_size & 0xfffc) {
        const struct relative_method *relative = (const struct relative_method *)entry;
        BOOL is_relative = (list->entry_size & LIST_RELATIVE) != 0;
        SEL name = is_relative ? *(const SEL *)((const char *)&relative->name + relative->name)
                               : ((const struct objc_method *)entry)->name;
        if (strcmp((const char *)name, "load") != 0) continue;
        IMP load = is_relative ? (IMP)((const char *)&relative->code + relative->code)
                               : ((const struct objc_method *)entry)->code;
        ((void (*)(id, SEL))load)((id)category->class, selectors.load);
        return;
    }
}

// libSystem calls this before the start functions of an image.
static void image_starts(const struct header *header) {
    size_t class_count, category_count;
    Class *class = find_section(header, "__objc_nlclslist", &class_count);
    struct category **category = find_section(header, "__objc_nlcatlist", &category_count);
    if (!class_count && !category_count) return;
    void *pool = objc_autoreleasePoolPush();
    for (size_t i = 0; i < class_count; i++) {
        if (is_complete(class[i])) load_class(ready(class[i]));
    }
    for (size_t i = 0; i < category_count; i++) load_category(category[i]);
    objc_autoreleasePoolPop(pool);
}

// What needs others comes first in the list but counts last, so that the
// program's categories win.
static void read_images(uint32_t first, uint32_t end) {
    lock_runtime();
    for (uint32_t i = first; i < end; i++) read_names(_dyld_get_image_header(i));
    for (uint32_t i = end; i-- > first;) read_references(_dyld_get_image_header(i));
    unlock_runtime();
}

__attribute__((constructor)) static void start(void) {
    register_selectors();
    start_pools();
    read_images(0, _dyld_image_count());
    start_blocks();
    start_dispatch();
    // dlopen brings more.
    idunn_on_images(read_images, image_starts);
}
