// A program with a framework that it loads while it runs, through NSBundle and
// dlopen. LATE makes the framework, DEEP a library that it needs, and BROKEN one
// that needs something which is not there.
// The argument is the folder of the app. Returns 42, or the line of the check
// that failed.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *format, ...);
void *dlopen(const char *path, int mode);
_Bool dlopen_preflight(const char *path);
void *dlsym(void *library, const char *name);
int dlclose(void *library);
char *dlerror(void);
typedef struct {
    const char *file;
    const void *base;
    const char *symbol;
    const void *address;
} Dl_info;
int dladdr(const void *address, Dl_info *info);
void _dyld_register_func_for_add_image(void (*function)(const void *header, long slide));
int pthread_create(void **thread, const void *attributes, void *(*start)(void *), void *argument);
int pthread_join(void *thread, void **result);
int usleep(unsigned microseconds);
int strcmp(const char *left, const char *right);
#define RTLD_NOW 2
#define RTLD_LOCAL 4
#define RTLD_NOLOAD 0x10
#define RTLD_FIRST 0x100
#define RTLD_DEFAULT ((void *)-2)

@protocol Late
- (int)answer;
- (int *)perThread;
- (NSBundle *)bundle;
- (void)fail;
@end
@interface NSString (Late)
- (NSString *)lateName;
@end
EXPORT extern char order[16]; // who started, in the program
EXPORT extern int order_size;

#if defined(DEEP)

EXPORT _Thread_local int deep_local = 5;
EXPORT int deep_answer(void) { return 40; }
__attribute__((constructor)) static void start(void) { order[order_size++] = 'd'; }

#elif defined(BROKEN)

extern EXPORT int deep_answer(void);
EXPORT int broken_symbol(void) { return deep_answer(); }

#elif defined(LATE)

extern EXPORT int deep_answer(void);
extern EXPORT _Thread_local int deep_local;
static _Thread_local int zero, seven = 7;
EXPORT int late_symbol = 9;

@interface Late : NSObject <Late>
@end
@implementation Late
+ (void)load {
    order[order_size++] = 'l';
}
- (int)answer {
    return deep_answer() + deep_local - 3;
}
- (int *)perThread {
    seven += zero++;
    return &seven;
}
- (NSBundle *)bundle {
    return [NSBundle bundleForClass:[self class]];
}
- (void)fail {
    [NSException raise:NSGenericException format:@"from the framework"];
}
@end
@implementation NSString (Late)
- (NSString *)lateName {
    return [self stringByAppendingString:@" late"];
}
@end
__attribute__((constructor)) static void start(int count, char **arguments) {
    order[order_size++] = count > 1 && arguments[1] ? 'c' : '?';
}

#else

char order[16];
int order_size;

#define CHECK(...)                                                                                                     \
    if (!(__VA_ARGS__)) return __LINE__
#define SAME(left, right) CHECK([(left) isEqual:(right)])

static int check_security(void) {
    void *security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW);
    CHECK(security);
    const void **kind = dlsym(security, "kSecClassGenericPassword");
    const void **source = dlsym(security, "kSecRandomDefault");
    int (*random_bytes)(const void *, size_t, void *) = dlsym(security, "SecRandomCopyBytes");
    int (*lookup)(const void *, const void **) = dlsym(security, "SecItemCopyMatching");
    CHECK(kind && source && random_bytes && lookup);
    SAME((__bridge NSString *)*kind, @"genp");
    unsigned char bytes[514] = {1};
    bytes[513] = 2;
    CHECK(!random_bytes(*source, 512, bytes + 1) && bytes[0] == 1 && bytes[513] == 2);
    CHECK(memcmp(bytes + 1, bytes + 257, 256));
    CHECK(random_bytes(*source, 1, NULL) == -50 && random_bytes(*source, 1, (void *)1) != 0);
    const void *result = *kind;
    CHECK(lookup((__bridge const void *)@{}, &result) == -50 && !result); // no class
    CHECK(!dlclose(security));
    return 0;
}

static id<Late> object;
static volatile int phase;
static int images;
static void image_added(const void *header, long slide) { images++; }

// Runs since before the library was loaded.
static void *old_thread(void *argument) {
    while (phase == 0) usleep(100);
    int *own = [object perThread];
    long result = *own == 7 && [object answer] == 42;
    [object perThread];
    return (void *)(result && *own == 8);
}
static void *new_thread(void *argument) { return (void *)(long)(*[object perThread] == 7); }

static int check_bundles(NSString *folder) {
    NSBundle *main = [NSBundle mainBundle];
    SAME(main.bundlePath, folder);
    SAME(main.bundleIdentifier, @"org.example.app");
    CHECK(main.loaded && main == [NSBundle bundleWithPath:folder] && ![NSBundle bundleWithPath:@"/nowhere"]);
    CHECK([main.executablePath.lastPathComponent isEqualToString:@"Program"]);
    SAME([main objectForInfoDictionaryKey:@"Number"], @3);
    NSString *text = [main pathForResource:@"Text" ofType:@"txt"];
    CHECK([[[NSFileManager defaultManager] contentsAtPath:text] length] == 5);
    CHECK([[main pathForResource:@"Own" ofType:@"txt"] hasSuffix:@"/de.lproj/Own.txt"]);
    CHECK([[main URLForResource:@"Inner" withExtension:@"txt" subdirectory:@"Folder"].path hasSuffix:@"/Folder/Inner.txt"]);
    CHECK(![main pathForResource:@"Text" ofType:@"png"] && [main pathsForResourcesOfType:@"txt" inDirectory:nil].count == 2);
    SAME(main.preferredLocalizations, @[@"de"]);
    SAME([main localizedStringForKey:@"yes" value:nil table:nil], @"ja");
    SAME([main localizedStringForKey:@"no" value:@"other" table:nil], @"other");
    SAME([main localizedStringForKey:@"no" value:@"" table:nil], @"no");
    CHECK([NSBundle bundleForClass:[NSObject class]] == main);

    // Idunn has Apple's frameworks in itself, without their folders.
    CHECK(dlopen_preflight("/System/Library/Frameworks/Metal.framework/Metal") && dlopen_preflight("/usr/lib/libz.dylib"));
    CHECK(!dlopen("/System/Library/Frameworks/Metal.framework/Metal", RTLD_NOW | RTLD_NOLOAD) && dlerror());
    CHECK(!dlopen_preflight("/nowhere/libNone.dylib") && strstr(dlerror(), "/nowhere/libNone.dylib"));
    NSBundle *metal = [NSBundle bundleWithPath:@"/System/Library/Frameworks/Metal.framework/"];
    CHECK(metal && metal == [NSBundle bundleWithPath:@"/System/Library/Frameworks/Metal.framework"] && !metal.loaded);
    CHECK([metal load] && metal.loaded && [metal classNamed:@"MTLTextureDescriptor"] && !metal.bundleIdentifier);
    CHECK([NSBundle bundleForClass:NSClassFromString(@"MTLTextureDescriptor")] == metal);
    CHECK(![NSBundle bundleWithPath:@"/System/Library/Frameworks/None.framework"] && ![NSBundle bundleWithPath:@"/System/Library/Frameworks"]);
    return 0;
}

static int check_late(void) {
    void *thread, *result;
    CHECK(!pthread_create(&thread, NULL, old_thread, NULL));
    NSBundle *bundle = [NSBundle bundleWithPath:[[NSBundle mainBundle].privateFrameworksPath stringByAppendingString:@"/Late.framework"]];
    CHECK(bundle && !bundle.loaded && !NSClassFromString(@"Late") && order_size == 0);
    CHECK(![NSBundle bundleWithIdentifier:@"org.example.late"].loaded);
    _dyld_register_func_for_add_image(image_added);
    int before = images;
    __block NSUInteger classes = 0;
    [[NSNotificationCenter defaultCenter] addObserverForName:NSBundleDidLoadNotification
                                                      object:bundle
                                                       queue:nil
                                                  usingBlock:^(NSNotification *note) { classes = [note.userInfo[NSLoadedClasses] count]; }];

    NSError *error = nil;
    if (![bundle loadAndReturnError:&error]) printf("%s\n", error.localizedDescription.UTF8String);
    Class class = bundle.principalClass;
    CHECK(class && class == NSClassFromString(@"Late") && class == [bundle classNamed:@"Late"] && classes == 1);
    // What the framework needs starts first, and +load comes before constructors.
    CHECK(!strcmp(order, "dlc") && images == before + 2);
    CHECK(bundle.loaded && [bundle load] && order_size == 3 && [NSBundle bundleWithIdentifier:@"org.example.late"] == bundle);
    object = [class new];
    CHECK([object answer] == 42 && object.bundle == bundle && *[object perThread] == 7);
    SAME([@"very" lateName], @"very late");
    BOOL caught = NO;
    @try {
        [object fail];
    } @catch (NSException *exception) {
        caught = [exception.reason isEqualToString:@"from the framework"];
    }
    CHECK(caught);
    phase = 1;
    CHECK(!pthread_join(thread, &result) && result);
    CHECK(!pthread_create(&thread, NULL, new_thread, NULL) && !pthread_join(thread, &result) && result);

    // The same library by its path.
    const char *path = bundle.executablePath.fileSystemRepresentation;
    void *library = dlopen(path, RTLD_NOW);
    CHECK(library && library == dlopen(path, RTLD_NOW | RTLD_NOLOAD) && !dlerror());
    int *symbol = dlsym(library, "late_symbol");
    CHECK(symbol && *symbol == 9 && dlsym(RTLD_DEFAULT, "late_symbol") == symbol && dlsym(dlopen(NULL, RTLD_NOW), "order") == order);
    CHECK(dlsym(library, "deep_answer") && !dlsym(dlopen(path, RTLD_NOW | RTLD_FIRST), "deep_answer"));
    CHECK(!dlsym(library, "nothing") && dlerror() && !dlerror());
    Dl_info info;
    CHECK(dladdr(symbol, &info) && [[NSString stringWithUTF8String:info.file] hasSuffix:@"/Late"] && info.base);
    CHECK(!dladdr(&info, &info));
    CHECK(!dlclose(library) && dlclose(&info) == -1 && [object answer] == 42);
    return 0;
}

static int check_errors(NSString *folder) {
    CHECK(!dlopen("/nowhere/libNone.dylib", RTLD_NOW));
    const char *text = dlerror();
    CHECK(text && [[NSString stringWithUTF8String:text] containsString:@"/nowhere/libNone.dylib"]);
    CHECK(dlopen("/usr/lib/libz.dylib", RTLD_NOW) && dlopen("/usr/lib/libSystem.B.dylib", RTLD_NOW));
    // Half of it is there. Nothing stays, and it can be tried again.
    NSString *broken = [folder stringByAppendingPathComponent:@"Broken.framework"];
    NSError *error = nil;
    for (int i = 0; i < 2; i++) {
        CHECK(![[NSBundle bundleWithPath:broken] loadAndReturnError:&error] && error.code == NSExecutableLoadError);
        CHECK([error.localizedDescription containsString:@"deep_answer"] && !dlsym(RTLD_DEFAULT, "broken_symbol"));
    }
    return 0;
}

int main(int count, char **arguments) {
    @autoreleasepool {
        NSString *folder = [NSString stringWithUTF8String:arguments[1]];
        int line = check_bundles(folder);
        if (!line) line = check_late();
        if (!line) line = check_errors([NSBundle mainBundle].privateFrameworksPath);
        if (!line) line = check_security();
        if (line) printf("line %d failed: order %s, %s\n", line, order, dlerror());
        return line ? 1 : 42;
    }
}
#endif
