// Idunn's libobjc: the Objective-C runtime, as ARM64 code in the guest. It is
// our own implementation of the public interface in objc/runtime.h and of the
// tables that clang writes (clang/lib/CodeGen/CGObjCMac.cpp), without Apple
// code.
#pragma once

#include "../LibSystem/LibSystem.h"

typedef struct objc_object *id;
typedef struct objc_class *Class;
typedef struct objc_selector *SEL; // points to the name; equal names are one address
typedef void (*IMP)(void);
typedef _Bool BOOL;
typedef struct objc_method *Method;
typedef struct objc_ivar *Ivar;
typedef struct objc_property *objc_property_t;
#ifdef __OBJC__
@class Protocol;
#else
typedef struct objc_protocol Protocol;
#endif

// ---- What the compiler writes ----

struct objc_object {
    uintptr_t isa; // see Object.c
};

struct objc_class {
    uintptr_t isa;
    Class superclass;
    struct cache *cache;
    uintptr_t flags; // CLASS_*; the compiler leaves it zero
    uintptr_t data;  // a class_data, later a class_info; Swift uses the low bits
};

struct method_list {
    uint32_t entry_size; // with LIST_RELATIVE
    uint32_t count;
};
#define LIST_RELATIVE 0x80000000u

struct relative_method { // offsets from each field
    int32_t name, types, code;
};

struct objc_method {
    SEL name;
    const char *types;
    IMP code;
};

struct objc_ivar {
    int32_t *offset;
    const char *name, *types;
    uint32_t alignment; // a power of two; -1 for that of a pointer
    uint32_t size;
};
struct ivar_list {
    uint32_t entry_size, count;
    struct objc_ivar ivars[];
};

struct objc_property {
    const char *name, *attributes;
};
struct property_list {
    uint32_t entry_size, count;
    struct objc_property properties[];
};

struct protocol_list {
    uint64_t count;
    Protocol *protocols[];
};

struct objc_protocol {
    uintptr_t isa;
    const char *name;
    const struct protocol_list *protocols;
    // Required instance and class methods, then optional ones.
    const struct method_list *methods[4];
    const struct property_list *properties;
    uint32_t size, flags;
    const char **extended_types;
    const char *demangled_name;
    const struct property_list *class_properties;
};

struct class_data {
    uint32_t flags, instance_start, instance_size, reserved;
    const uint8_t *ivar_layout;
    const char *name;
    const struct method_list *methods;
    const struct protocol_list *protocols;
    const struct ivar_list *ivars;
    const uint8_t *weak_ivar_layout;
    const struct property_list *properties;
};
// With DATA_HAS_SWIFT_INITIALIZER.
struct swift_class_data {
    struct class_data data;
    Class (*initialize)(Class class, void *unused);
};
enum {
    DATA_META = 1 << 0,
    DATA_ROOT = 1 << 1,
    DATA_HAS_CONSTRUCTOR = 1 << 2, // and a destructor
    DATA_HAS_SWIFT_INITIALIZER = 1 << 6,
    DATA_IS_ARC = 1 << 7,
    DATA_HAS_DESTRUCTOR = 1 << 8,
    DATA_HAS_WEAK = 1 << 9, // weak variables, without ARC
    DATA_READY = 1u << 31, // it is a class_info; the compiler never sets this
};

struct category {
    const char *name;
    Class class;
    const struct method_list *instance_methods, *class_methods;
    const struct protocol_list *protocols;
    const struct property_list *properties, *class_properties;
    uint32_t size; // class_properties is only there if this is large enough
};

// ---- What the runtime makes of it ----

// The method lists of a class, newest first. A Method points into one and
// stays valid, so they never move.
struct methods {
    struct methods *next;
    uint32_t count;
    BOOL is_original; // from the class itself, not from a category
    struct objc_method list[];
};
struct properties {
    struct properties *next;
    const struct property_list *list;
};
struct protocols {
    struct protocols *next;
    const struct protocol_list *list;
};

struct class_info {
    uint32_t flags; // DATA_*, at the same place as in class_data
    uint32_t instance_start, instance_size;
    int version;
    const char *name;       // as the compiler wrote it, or NULL if Swift makes it later
    const char *shown_name; // what programs get, or NULL if nobody asked yet
    const struct class_data *data; // NULL for a class made at run time
    struct methods *methods;
    struct properties *properties;
    struct protocols *protocols;
    const struct ivar_list *ivars;
    IMP constructor, destructor; // of the instance variables of this class alone
    Class instance_class;        // of a metaclass
    void *initializer;           // the thread that runs +initialize
    uint8_t *layouts[2];         // class_setIvarLayout: strong, weak
};

// In a class's `flags`. The defaults say that neither the class nor the ones
// above it replace NSObject's methods, so that the runtime need not call them.
enum {
    CLASS_READY = 1 << 0,
    CLASS_INITIALIZED = 1 << 1,
    CLASS_LOADED = 1 << 2, // +load has run
    CLASS_IN_CONSTRUCTION = 1 << 3,
    CLASS_HAS_CONSTRUCTOR = 1 << 4, // here or above
    CLASS_HAS_DESTRUCTOR = 1 << 5,
    CLASS_DEFAULT_COUNTING = 1 << 6, // retain, release, autorelease ...
    CLASS_DEFAULT_ALLOC = 1 << 7,    // of a metaclass
    CLASS_DEFAULT_CORE = 1 << 8,     // new, self, class, isKindOfClass: ...
};

// Always a power of two entries, and at least one is free.
struct cache {
    uint64_t mask, used;
    struct cache_entry {
        SEL name;
        IMP code;
    } entries[];
};

// An isa holds the class and, for objects that the runtime made, more.
#define ISA_CLASS 0x00007ffffffffff8ull

static inline Class class_of(id object) { return (Class)(*(const uintptr_t *)object & ISA_CLASS); }
static inline uintptr_t flags_of(Class class) {
    return __atomic_load_n(&class->flags, __ATOMIC_ACQUIRE);
}
static inline struct class_info *info_of(Class class) { // of a ready class
    return (struct class_info *)(class->data & ISA_CLASS);
}
static inline BOOL is_meta(Class class) {
    return (*(const uint32_t *)(class->data & ISA_CLASS) & DATA_META) != 0;
}

enum { SWIFT_LEGACY = 1, SWIFT_STABLE = 2 };
static inline uintptr_t swift_marker(Class class) { return class->data & (SWIFT_LEGACY | SWIFT_STABLE); }
// Such a class has more around it: swift_class_t in objc4's objc-runtime-new.h.
struct swift_class {
    struct objc_class class;
    uint32_t flags, instance_address, instance_size;
    uint16_t instance_align_mask, reserved;
    uint32_t size, address; // of everything, and of `class` in it
    void *description;
};
static inline char *start_of_class(Class class) {
    return (char *)class - (swift_marker(class) ? ((struct swift_class *)class)->address : 0);
}
static inline BOOL is_unfinished_swift(Class class) {
    return class->data & (SWIFT_LEGACY | SWIFT_STABLE) && !(flags_of(class) & CLASS_READY);
}

// ---- libSystem ----

struct header;
void *getsectiondata(const struct header *header, const char *segment, const char *section,
                     unsigned long *size);
uint32_t _dyld_image_count(void);
const struct header *_dyld_get_image_header(uint32_t index);
const char *_dyld_get_image_name(uint32_t index);
void idunn_on_images(void (*is_new)(uint32_t first, uint32_t end),
                     void (*starts)(const struct header *header));

void os_unfair_lock_lock(struct lock *lock);
void os_unfair_lock_unlock(struct lock *lock);

typedef struct {
    long signature;
    char data[56];
} pthread_mutex_t;
typedef struct {
    long signature;
    char data[40];
} pthread_cond_t;
typedef struct {
    long signature;
    char data[8];
} pthread_mutexattr_t;
#define MUTEX_INITIALIZER                                                                          \
    { 0x32AAABA7, {0} }
#define COND_INITIALIZER                                                                           \
    { 0x3CB0B1BB, {0} }
#define PTHREAD_MUTEX_RECURSIVE 2
int pthread_mutex_init(pthread_mutex_t *mutex, const pthread_mutexattr_t *attributes);
int pthread_mutex_lock(pthread_mutex_t *mutex);
int pthread_mutex_trylock(pthread_mutex_t *mutex);
int pthread_mutex_unlock(pthread_mutex_t *mutex);
int pthread_mutexattr_init(pthread_mutexattr_t *attributes);
int pthread_mutexattr_settype(pthread_mutexattr_t *attributes, int type);
int pthread_cond_wait(pthread_cond_t *condition, pthread_mutex_t *mutex);
int pthread_cond_broadcast(pthread_cond_t *condition);
void *pthread_self(void);
int pthread_key_create(unsigned long *key, void (*destroy)(void *));
int pthread_setspecific(unsigned long key, const void *value);
char *strdup(const char *text);

// ---- Table.c ----

// From a pointer to a pointer. A zeroed one is empty.
struct map {
    size_t count, capacity;
    struct map_entry {
        const void *key; // NULL if free
        void *value;
    } *entries;
};
void **map_find(const struct map *map, const void *key); // NULL if it is not there
void **map_add(struct map *map, const void *key);        // finds, or adds NULL
void *map_remove(struct map *map, const void *key);
void map_free(struct map *map);

// The same with text as keys, which has to stay where it is.
struct names {
    struct map map;
};
void **names_find(const struct names *names, const char *name);
void **names_add(struct names *names, const char *name);
void names_remove(struct names *names, const char *name);

void *allocate(size_t size); // zeroed; ends the program if there is no memory
NORETURN void fatal(const char *pattern, ...) __attribute__((format(printf, 1, 2)));

// ---- Selector.c ----

EXPORT SEL sel_registerName(const char *name);
EXPORT const char *sel_getName(SEL selector);
void register_selectors(void);

// The selectors that the runtime sends or looks for.
#define SELECTORS(X)                                                                               \
    X(load, "load")                                                                                \
    X(initialize, "initialize")                                                                    \
    X(construct, ".cxx_construct")                                                                 \
    X(destruct, ".cxx_destruct")                                                                   \
    X(resolve_instance_method, "resolveInstanceMethod:")                                           \
    X(resolve_class_method, "resolveClassMethod:")                                                 \
    X(retain, "retain")                                                                            \
    X(release, "release")                                                                          \
    X(autorelease, "autorelease")                                                                  \
    X(retain_count, "retainCount")                                                                 \
    X(retain_weak_reference, "retainWeakReference")                                                \
    X(allows_weak_reference, "allowsWeakReference")                                                \
    X(alloc, "alloc")                                                                              \
    X(alloc_with_zone, "allocWithZone:")                                                           \
    X(new, "new")                                                                                  \
    X(self, "self")                                                                                \
    X(class, "class")                                                                              \
    X(is_kind_of_class, "isKindOfClass:")                                                          \
    X(responds_to_selector, "respondsToSelector:")                                                 \
    X(init, "init")                                                                                \
    X(dealloc, "dealloc")                                                                          \
    X(copy_with_zone, "copyWithZone:")
extern struct selectors {
#define X(field, name) SEL field;
    SELECTORS(X)
#undef X
} selectors;

// ---- Swift.c ----

typedef const char *name_hook(Class class);
typedef BOOL class_hook(const char *name, Class *class);
typedef BOOL image_hook(Class class, const char **name);
void fix_swift_marker(Class class);
void run_swift_initializers(Class class);
const char *name_of(Class class); // of a ready class
const char *find_image_name(Class class); // Interface.c
EXPORT Class objc_lookUpClass(const char *name);
EXPORT Class objc_getClass(const char *name);

// ---- Message.c ----

void objc_msgSend(void);
void _objc_msgForward(void);
// objc_msgSend for a method with these types: SENDER(result, arguments...)(object, selector, ...)
#define SENDER(result, ...) ((result(*)(id, SEL, ##__VA_ARGS__))objc_msgSend)

// ---- Class.c ----

extern struct lock runtime_lock; // guards classes, their lists and the tables
extern Class *ready_classes;
extern size_t ready_class_count;
extern struct objc_class nsobject __asm__("_OBJC_CLASS_$_NSObject");
extern struct objc_class nsobject_meta __asm__("_OBJC_METACLASS_$_NSObject");
extern struct objc_class protocol_class __asm__("_OBJC_CLASS_$_Protocol");
static inline void lock_runtime(void) { os_unfair_lock_lock(&runtime_lock); }
static inline void unlock_runtime(void) { os_unfair_lock_unlock(&runtime_lock); }

// These need the lock.
Class make_ready(Class class);
void add_ready_class(Class class);
void set_default_flags(Class class);
void lose_cache(Class class);
Method find_method(Class class, SEL name); // here or above
Method find_own_method(Class class, SEL name);
void add_methods(Class class, struct methods *methods);
void add_category(const struct category *category);
void move_categories(const void *stub, Class class);
void methods_changed(Class class, SEL name); // no class: any
BOOL is_subclass(Class class, Class ancestor);

// These must not hold it.
Class ready(Class class);
Class ready_class_of(id object);
void start_class_of(id object); // and initialized
void initialize(Class class);
void initialize_done(Class class);
void send_initialize(Class class, IMP code); // NSObject.m; calls initialize_done, even after a @throw
IMP find_code(id receiver, SEL name, Class class) __asm__("_idunn_objc_find_code");
Method lookup_method(Class class, SEL name); // asks the class to resolve it too

// ---- Images.c ----

extern struct names class_names, protocol_names;
Protocol *known_protocol(Protocol *protocol); // the one of that name
BOOL is_complete(Class class);

// ---- Object.c, Weak.c, Pool.c ----

id create_instance(Class class, size_t extra, void *memory);
id root_retain(id object);
BOOL root_try_retain(id object);
void root_release(id object);
size_t root_retain_count(id object);
BOOL root_is_deallocating(id object);
id root_autorelease(id object);
EXPORT id object_dispose(id object);
EXPORT void *objc_destructInstance(id object);
EXPORT id objc_retain(id object);
EXPORT void objc_release(id object);
EXPORT id objc_autorelease(id object);
EXPORT id objc_alloc_init(Class class);
EXPORT void objc_storeStrong(id *slot, id object);
EXPORT id objc_storeWeak(id *slot, id object);
EXPORT id objc_loadWeak(id *slot);
EXPORT void objc_removeAssociatedObjects(id object);
void start_pools(void);
EXPORT id objc_retainBlock(id block);
EXPORT id objc_autoreleaseReturnValue(id object);
EXPORT void *objc_autoreleasePoolPush(void);
EXPORT void objc_autoreleasePoolPop(void *token);

// One of these guards the counts, weak references and associated values of
// each object. The thread that has it may take it again.
struct side {
    struct lock lock;
    int depth;
    void *owner;
    struct map counts;     // of what does not fit into the isa
    struct map weak;       // from an object to a map whose keys are the references
    struct map associated; // from an object to a map of its values
};
struct side *lock_side(id object);
void unlock_side(struct side *side);
void clear_side(id object); // of an object that is being freed
void set_isa_flag(id object, uintptr_t flag);
#define ISA_PACKED 1ull     // the runtime made the object
#define ISA_ASSOCIATED 2ull // it has associated values
#define ISA_WEAK 4ull       // it had weak references

// ---- Interface.c ----

EXPORT Class object_getClass(id object);
EXPORT const char *class_getName(Class class);
EXPORT const char *object_getClassName(id object);
EXPORT Protocol *objc_getProtocol(const char *name);
struct attribute { // of a property
    const char *name, *value;
};
char *join_attributes(const struct attribute *attributes, unsigned count);

// ---- Others ----

void start_blocks(void);
void start_dispatch(void); // Dispatch.m // Block.c
// Create.c. Makes an empty class in memory that is there, zeroed.
void make_class(Class class, Class meta, Class super, const char *name);
