// What Swift's library does with the Objective-C runtime, by hand: classes with
// Swift's names, classes that are finished at run time, and stubs for them. Returns
// 42, or 1 after printing the line of the check that failed. With an argument it
// ends with a message that nobody understands.
typedef unsigned long uintptr_t;
typedef unsigned uint32_t;
typedef struct objc_class *Class;
typedef struct objc_object *id;
typedef struct objc_selector *SEL;
#define NULL ((void *)0)

int printf(const char *pattern, ...);
void exit(int code);
int strcmp(const char *left, const char *right);
int pthread_key_init_np(int key, void (*destroy)(void *));
int pthread_setspecific(unsigned long key, const void *value);
void *pthread_getspecific(unsigned long key);

const char *class_getName(Class class);
const char *class_getImageName(Class class);
Class objc_getClass(const char *name);
Class objc_lookUpClass(const char *name);
Class object_getClass(id object);
Class class_getSuperclass(Class class);
unsigned long class_getInstanceSize(Class class);
Class objc_readClassPair(Class class, const void *info);
Class _objc_realizeClassFromSwift(Class class, void *previously);
Class objc_loadClassref(Class *reference);
typedef signed char BOOL;
void objc_setHook_getClass(BOOL (*new)(const char *, Class *), BOOL (**old)(const char *, Class *));
void objc_setHook_lazyClassNamer(const char *(*new)(Class), const char *(**old)(Class));
void objc_setHook_getImageName(BOOL (*new)(Class, const char **), BOOL (**old)(Class, const char **));

#define CHECK(...)                                                                                                     \
    do {                                                                                                               \
        if (!(__VA_ARGS__)) {                                                                                          \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                                           \
            exit(1);                                                                                                   \
        }                                                                                                              \
    } while (0)

__attribute__((objc_root_class)) @interface NSObject {
    Class isa; // the compiler puts a subclass's variables after it
}
+ (id)new;
+ (Class)class;
@end
__attribute__((objc_runtime_name("_TtC4Game6Player"))) @interface Player : NSObject {
    @public
    long score;
}
- (long)points;
- (void)neverAdded;
@end
@implementation Player
- (long)points {
    return score + 1;
}
#pragma clang diagnostic ignored "-Wincomplete-implementation"
@end

// The compiler's tables, which Swift copies and changes for a generic class.
struct class_data {
    uint32_t flags, start, size, reserved;
    const void *layout;
    const char *name;
    const void *methods, *protocols, *variables, *weak_layout, *properties;
    Class (*initialize)(Class class, void *unused);
};
struct class {
    struct class *isa, *superclass;
    void *cache, *flags;
    uintptr_t data;
};
extern struct class player __asm__("_OBJC_CLASS_$__TtC4Game6Player");
extern struct class player_meta __asm__("_OBJC_METACLASS_$__TtC4Game6Player");
extern struct class root_meta __asm__("_OBJC_METACLASS_$_NSObject");
extern char empty_cache __asm__("__objc_empty_cache");
enum { META = 1, HAS_INITIALIZER = 1 << 6, SWIFT = 2 };
#define MAKE(name, text, more, initializer)                                                                            \
    static struct class_data name##_meta_data = {META | (more), 40, 40, 0, NULL, text, NULL, NULL, NULL, NULL, NULL, initializer};  \
    static struct class_data name##_data = {more, 16, 24, 0, NULL, text, NULL, NULL, NULL, NULL, NULL, initializer};   \
    static struct class name##_meta = {&root_meta, &player_meta, &empty_cache, NULL, 0};                               \
    static struct class name = {&name##_meta, &player, &empty_cache, NULL, 0};
static void finish(struct class *class, struct class *meta, struct class_data *data, struct class_data *meta_data) {
    class->data = (uintptr_t)data | SWIFT;
    meta->data = (uintptr_t)meta_data | SWIFT;
}

// Both classes target older systems. Only the first uses the stable ABI.
static struct class_data compatible_data = {0, 16, 24, 0, NULL, "Compatible"};
static struct class_data legacy_data = {0, 16, 24, 0, NULL, "Legacy"};
static struct swift_class {
    struct class base;
    uint32_t swift_flags;
} compatible = {{&player_meta, &player, &empty_cache, NULL, (uintptr_t)&compatible_data + 1}, 4},
  legacy = {{&player_meta, &player, &empty_cache, NULL, (uintptr_t)&legacy_data + 1}, 1};
__attribute__((used, section("__DATA,__objc_classlist,regular,no_dead_strip")))
static struct class *classes[] = {&compatible.base, &legacy.base};

MAKE(generic, NULL, 0, NULL)
static int names;
static const char *(*old_namer)(Class class);
static const char *make_name(Class class) {
    if (class != (Class)&generic) return old_namer(class);
    names++;
    return "_TtGC4Game3BoxSi_";
}
static BOOL (*old_finder)(const char *name, Class *class);
static BOOL find(const char *name, Class *class) {
    if (strcmp(name, "Game.Hidden") != 0) return old_finder(name, class);
    *class = (Class)&generic;
    return 1;
}
static BOOL (*old_images)(Class class, const char **name);
static BOOL image(Class class, const char **name) {
    if (class != (Class)&generic) return old_images(class, name);
    *name = "/generic";
    return 1;
}

// A class that needs its function before the first use.
static Class prepare(Class class, void *unused);
MAKE(late, "_TtC4Game4Late", HAS_INITIALIZER, prepare)
static int prepared;
static Class prepare(Class class, void *unused) {
    prepared++;
    // Its size was not known before.
    late_data.size = 64;
    return _objc_realizeClassFromSwift(class, class);
}

// A stub, and a category for the class that comes for it.
MAKE(stubbed, "_TtC4Game7Stubbed", 0, NULL)
static Class make_stubbed(void *stub, void *unused) {
    static int is_made;
    if (is_made++) return (Class)&stubbed;
    finish(&stubbed, &stubbed_meta, &stubbed_data, &stubbed_meta_data);
    return _objc_realizeClassFromSwift((Class)&stubbed, stub);
}
static struct stub {
    uintptr_t isa;
    Class (*make)(void *stub, void *unused);
} stub = {1, make_stubbed};
static long extra_points(id self, SEL name) { return 1000; }
static struct {
    uint32_t size, count;
    struct {
        const char *name, *types;
        long (*code)(id self, SEL name);
    } list[1];
} methods = {24, 1, {{"points", "q16@0:8", extra_points}}};
static struct {
    const char *name;
    struct stub *class;
    const void *instance_methods, *class_methods, *protocols, *properties, *class_properties;
    uint32_t size;
} category = {"Extra", &stub, &methods, NULL, NULL, NULL, NULL, 64};
__attribute__((used, section("__DATA,__objc_catlist2,regular,no_dead_strip"))) static void *categories[] = {&category};
static uintptr_t reference;

int main(int count, char **arguments) {
    if (count > 1) [[Player new] neverAdded];

    CHECK(compatible.base.data == (uintptr_t)&compatible_data + SWIFT);
    CHECK(legacy.base.data == (uintptr_t)&legacy_data + 1);
    // A class supplied by Swift goes through objc_readClassPair instead.
    struct swift_class dynamic = {{&player_meta, &player, &empty_cache, NULL, (uintptr_t)&generic_data + 1}, 4};
    CHECK(objc_readClassPair((Class)&dynamic, NULL) == (Class)&dynamic);
    CHECK(dynamic.base.data == (uintptr_t)&generic_data + SWIFT);

    Class own = [Player class];
    CHECK(strcmp(class_getName(own), "Game.Player") == 0 && class_getName(own) == class_getName(own));
    CHECK(objc_getClass("Game.Player") == own && objc_getClass("_TtC4Game6Player") == own);
    CHECK(!objc_getClass("Game.Nobody") && !objc_getClass("Player") && !objc_getClass(".") && !objc_getClass("Game."));

    objc_setHook_lazyClassNamer(make_name, &old_namer);
    objc_setHook_getClass(find, &old_finder);
    objc_setHook_getImageName(image, &old_images);
    finish(&generic, &generic_meta, &generic_data, &generic_meta_data);
    // Looking at it must not finish it.
    CHECK(object_getClass((id)&generic) == (Class)&generic_meta && generic.data == ((uintptr_t)&generic_data | SWIFT));
    generic_data.size = 32;
    CHECK(objc_readClassPair((Class)&generic, NULL) == (Class)&generic);
    _objc_realizeClassFromSwift((Class)&generic, NULL);
    CHECK(class_getInstanceSize((Class)&generic) == 32 && class_getSuperclass((Class)&generic) == own);
    CHECK(!names && strcmp(class_getName((Class)&generic), "_TtGC4Game3BoxSi_") == 0);
    CHECK(strcmp(class_getName((Class)&generic_meta), "_TtGC4Game3BoxSi_") == 0);
    CHECK(objc_getClass("Game.Hidden") == (Class)&generic && !objc_lookUpClass("Game.Hidden"));
    CHECK(strcmp(class_getImageName((Class)&generic), "/generic") == 0 && class_getImageName(own));
    Player *player = [(Class)&generic new];
    player->score = 4;
    CHECK([player points] == 5);

    finish(&late, &late_meta, &late_data, &late_meta_data);
    CHECK(objc_readClassPair((Class)&late, NULL) == (Class)&late && !prepared);
    CHECK([(Player *)[objc_getClass("Game.Late") new] points] == 1 && prepared == 1);
    CHECK(class_getInstanceSize((Class)&late) == 64);

    reference = (uintptr_t)&stub | 1;
    CHECK(objc_loadClassref((Class *)&reference) == (Class)&stubbed && reference == (uintptr_t)&stubbed);
    CHECK(objc_loadClassref((Class *)&reference) == (Class)&stubbed);
    CHECK([(Player *)[(Class)&stubbed new] points] == 1000);

    CHECK(pthread_key_init_np(103, NULL) == 0 && pthread_setspecific(103, &stub) == 0 && pthread_getspecific(103) == &stub);
    return 42;
}
