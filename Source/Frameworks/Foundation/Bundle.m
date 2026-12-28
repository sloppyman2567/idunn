// NSBundle: folders with a program or library and what belongs to it.
//
// Apps on macOS keep everything in `Contents`, frameworks in `Versions`, and on
// iOS both are flat. Apple's frameworks have folders on a Mac or an iPhone, but
// here Idunn has the libraries in itself.
#include "Foundation.h"

int _NSGetExecutablePath(char *path, uint32_t *size);
char *realpath(const char *path, char *result);
void free(void *memory);
char *getenv(const char *name);
void *dlopen(const char *path, int mode);
_Bool dlopen_preflight(const char *path);
void *dlsym(void *handle, const char *name);
char *dlerror(void);
struct dl_info {
    const char *file;
    const void *base;
    const char *symbol;
    const void *address;
};
int dladdr(const void *address, struct dl_info *info);
enum { LOAD_LAZY = 1, LOAD_GLOBAL = 8, ONLY_IF_LOADED = 0x10 };
const char *class_getImageName(Class class);
const char **objc_copyClassNamesForImage(const char *image, unsigned *count);

NSString *const NSBundleDidLoadNotification = @"NSBundleDidLoadNotification";
NSString *const NSLoadedClasses = @"NSLoadedClasses";

@interface NSBundle () {
    // Where Info.plist is, where the resources are, and where other parts are.
    NSString *info_folder, *resources, *parts, *programs;
    NSString *own_library; // of a framework that Idunn has in itself
    NSMutableDictionary *tables;
    NSArray *languages;
    BOOL is_main;
}
@end

static BOOL is_folder(NSString *path) {
    BOOL is_folder = NO;
    return [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&is_folder] && is_folder;
}
static BOOL exists(NSString *path) { return [[NSFileManager defaultManager] fileExistsAtPath:path]; }
static NSString *below(NSString *folder, NSString *name) { return [folder stringByAppendingPathComponent:name]; }

static NSString *real_path(NSString *path) {
    char *real = realpath(path.fileSystemRepresentation, NULL);
    NSString *result = real ? [NSString stringWithUTF8String:real] : nil;
    free(real);
    return result;
}

static NSString *program_path(void) {
    char path[4096];
    uint32_t size = sizeof path;
    if (_NSGetExecutablePath(path, &size)) return nil;
    NSString *text = [NSString stringWithUTF8String:path];
    NSString *real = real_path(text);
    return real ? real : text;
}

// The folder of the bundle that a program or library is the main file of.
static NSString *bundle_folder(NSString *file) {
    NSString *folder = file.stringByDeletingLastPathComponent;
    if ([folder hasSuffix:@"/Contents/MacOS"]) {
        return folder.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
    }
    NSString *versions = folder.stringByDeletingLastPathComponent;
    if ([versions.lastPathComponent isEqualToString:@"Versions"]) return versions.stringByDeletingLastPathComponent;
    return folder;
}

// The library of a framework of Apple's that Idunn has in itself, or nil.
static NSString *library_in_idunn(NSString *framework) {
    if (![framework hasPrefix:@"/System/Library/"] || ![framework.pathExtension isEqualToString:@"framework"]) return nil;
    NSString *library = below(framework, framework.lastPathComponent.stringByDeletingPathExtension);
    if (dlopen_preflight(library.fileSystemRepresentation)) return library;
    dlerror();
    return nil;
}

// A property list, or nil. A table of strings can be one.
static NSDictionary *read_table(NSString *path) {
    NSData *data = [[NSFileManager defaultManager] contentsAtPath:path];
    id list = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
    return [list isKindOfClass:[NSDictionary class]] ? list : nil;
}

// The user's languages, the best one first: de_AT.UTF-8 is de-AT and de.
NSArray *idunn_languages(void) {
    NSMutableArray *result = [NSMutableArray array];
    for (const char *const *name = (const char *const[]){"LC_ALL", "LC_MESSAGES", "LANG", NULL}; *name; name++) {
        const char *value = getenv(*name);
        if (!value || !*value) continue;
        NSString *text = [NSString stringWithUTF8String:value];
        text = [[text componentsSeparatedByString:@"."].firstObject componentsSeparatedByString:@"@"].firstObject;
        if (!text.length || [text isEqualToString:@"C"] || [text isEqualToString:@"POSIX"]) break;
        [result addObject:[text stringByReplacingOccurrencesOfString:@"_" withString:@"-"]];
        [result addObject:[text componentsSeparatedByString:@"_"].firstObject];
        break;
    }
    return result;
}

@implementation NSBundle
@synthesize infoDictionary = _infoDictionary;

// Every folder has one object. A bundle is never given up.
static NSMutableDictionary *known_bundles(void) {
    static NSMutableDictionary *bundles;
    if (!bundles) bundles = [NSMutableDictionary dictionary];
    return bundles;
}

+ (NSBundle *)mainBundle {
    static NSBundle *main;
    @synchronized([NSBundle class]) {
        if (!main) {
            NSString *path = bundle_folder(program_path());
            main = [[NSBundle alloc] initWithPath:path];
            main->is_main = YES;
        }
        return main;
    }
}
+ (NSBundle *)bundleWithPath:(NSString *)path {
    return [[self alloc] initWithPath:path];
}
+ (NSBundle *)bundleWithURL:(NSURL *)url {
    return [[self alloc] initWithURL:url];
}
- (instancetype)initWithURL:(NSURL *)url {
    return [self initWithPath:url.path];
}
- (instancetype)initWithPath:(NSString *)path {
    if (!path.length) return nil;
    if (!path.absolutePath) path = below([NSFileManager defaultManager].currentDirectoryPath, path);
    while (path.length > 1 && [path hasSuffix:@"/"]) path = [path substringToIndex:path.length - 1];
    @synchronized([NSBundle class]) {
        NSBundle *known = known_bundles()[path];
        if (known) return known;
        NSString *library = is_folder(path) ? nil : library_in_idunn(path);
        if (!library && !is_folder(path)) return nil;
        if (!(self = [super init])) return nil;
        own_library = library;
        _bundlePath = [path copy];
        tables = [NSMutableDictionary dictionary];
        [self findParts];
        known_bundles()[path] = self;
        return self;
    }
}
- (void)findParts {
    NSString *contents = below(_bundlePath, @"Contents"), *current = below(_bundlePath, @"Versions/Current");
    if (is_folder(contents)) {
        info_folder = parts = contents;
        programs = below(contents, @"MacOS");
        resources = below(contents, @"Resources");
        return;
    }
    parts = programs = is_folder(current) ? current : _bundlePath;
    NSString *folder = below(parts, @"Resources");
    // An iOS app can have a folder with this name too.
    BOOL is_flat = parts == _bundlePath && !exists(below(folder, @"Info.plist"));
    resources = info_folder = is_flat ? _bundlePath : folder;
}

// The image of a class made at run time is not known.
+ (NSBundle *)bundleForClass:(Class)class {
    const char *image = class ? class_getImageName(class) : NULL;
    NSString *file = image ? [NSString stringWithUTF8String:image] : nil, *path = file ? real_path(file) : nil;
    if (!path && [file containsString:@".framework/"]) path = file;
    NSBundle *bundle = path ? [self bundleWithPath:bundle_folder(path)] : nil;
    return bundle ? bundle : [self mainBundle];
}
+ (NSArray *)allBundles {
    NSBundle *main = [self mainBundle];
    @synchronized([NSBundle class]) {
        NSMutableArray *result = [NSMutableArray arrayWithObject:main];
        for (NSBundle *bundle in known_bundles().allValues) {
            if (bundle != main && !bundle.isFramework) [result addObject:bundle];
        }
        return result;
    }
}
+ (NSArray *)allFrameworks {
    @synchronized([NSBundle class]) {
        NSMutableArray *result = [NSMutableArray array];
        for (NSBundle *bundle in known_bundles().allValues) {
            if (bundle.isFramework) [result addObject:bundle];
        }
        return result;
    }
}
+ (NSBundle *)bundleWithIdentifier:(NSString *)identifier {
    if (!identifier) return nil;
    for (NSArray *list in @[[self allBundles], [self allFrameworks]]) {
        for (NSBundle *bundle in list) {
            if ([bundle.bundleIdentifier isEqualToString:identifier]) return bundle;
        }
    }
    // Frameworks that the program came with are only known when somebody asks.
    NSString *folder = [self mainBundle].privateFrameworksPath;
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:NULL]) {
        if (![name hasSuffix:@".framework"]) continue;
        NSBundle *bundle = [self bundleWithPath:below(folder, name)];
        if (bundle.loaded && [bundle.bundleIdentifier isEqualToString:identifier]) return bundle;
    }
    return nil;
}
- (BOOL)isFramework {
    return [_bundlePath.pathExtension isEqualToString:@"framework"];
}
- (NSString *)description {
    return [NSString stringWithFormat:@"NSBundle <%@> (%@)", _bundlePath, self.loaded ? @"loaded" : @"not yet loaded"];
}

// ---- What it is ----

- (NSDictionary *)infoDictionary {
    @synchronized(self) {
        if (!_infoDictionary) {
            NSDictionary *info = read_table(below(info_folder, @"Info.plist"));
            _infoDictionary = info ? info : @{};
        }
        return _infoDictionary;
    }
}
- (NSDictionary *)localizedInfoDictionary {
    return [self tableNamed:@"InfoPlist"];
}
- (id)objectForInfoDictionaryKey:(NSString *)key {
    id value = self.localizedInfoDictionary[key];
    return value ? value : self.infoDictionary[key];
}
- (NSString *)bundleIdentifier {
    return self.infoDictionary[@"CFBundleIdentifier"];
}
- (NSString *)developmentLocalization {
    return self.infoDictionary[@"CFBundleDevelopmentRegion"];
}

// ---- Paths ----

- (NSString *)executablePath {
    if (is_main) return program_path();
    if (own_library) return own_library;
    NSString *name = self.infoDictionary[@"CFBundleExecutable"];
    if (!name) name = _bundlePath.lastPathComponent.stringByDeletingPathExtension;
    NSString *path = below(programs, name);
    return exists(path) ? path : nil;
}
- (NSString *)resourcePath {
    return resources;
}
- (NSString *)privateFrameworksPath {
    return below(parts, @"Frameworks");
}
- (NSString *)sharedFrameworksPath {
    return below(parts, @"SharedFrameworks");
}
- (NSString *)builtInPlugInsPath {
    return below(parts, @"PlugIns");
}
- (NSString *)pathForAuxiliaryExecutable:(NSString *)name {
    NSString *path = below(programs, name);
    return exists(path) ? path : nil;
}
#define AS_URL(name)                                                                                                   \
    -(NSURL *)name##URL {                                                                                              \
        NSString *path = self.name##Path;                                                                              \
        return path ? [NSURL fileURLWithPath:path] : nil;                                                              \
    }
AS_URL(bundle)
AS_URL(executable)
AS_URL(resource)
AS_URL(privateFrameworks)
AS_URL(sharedFrameworks)
AS_URL(builtInPlugIns)

// ---- Code ----

- (BOOL)isLoaded {
    if (is_main) return YES;
    NSString *path = self.executablePath;
    BOOL is_loaded = path && dlopen(path.fileSystemRepresentation, LOAD_LAZY | ONLY_IF_LOADED);
    dlerror();
    return is_loaded;
}
- (BOOL)load {
    return [self loadAndReturnError:NULL];
}
- (BOOL)loadAndReturnError:(NSError **)error {
    if (self.loaded) return YES;
    NSString *path = self.executablePath, *reason = @"it has no executable";
    if (path) {
        if (dlopen(path.fileSystemRepresentation, LOAD_LAZY | LOAD_GLOBAL)) {
            NSDictionary *info = @{NSLoadedClasses: [self classNames]};
            [[NSNotificationCenter defaultCenter] postNotificationName:NSBundleDidLoadNotification object:self userInfo:info];
            return YES;
        }
        reason = [NSString stringWithUTF8String:dlerror()];
    }
    if (error) {
        NSString *text = [NSString stringWithFormat:@"The bundle “%@” couldn’t be loaded: %@", _bundlePath.lastPathComponent, reason];
        *error = [NSError errorWithDomain:NSCocoaErrorDomain
                                     code:path ? NSExecutableLoadError : NSFileNoSuchFileError
                                 userInfo:@{NSLocalizedDescriptionKey: text, NSFilePathErrorKey: path ? path : _bundlePath}];
    }
    return NO;
}
// Code stays in memory, as dlclose leaves it there.
- (BOOL)unload {
    return NO;
}
- (NSArray *)classNames {
    unsigned count = 0;
    // Images can have another path than this one, such as without the link in Versions.
    struct dl_info info = {0};
    dladdr(dlopen(self.executablePath.fileSystemRepresentation, LOAD_LAZY | ONLY_IF_LOADED), &info);
    const char **names = objc_copyClassNamesForImage(info.file, &count);
    NSMutableArray *result = [NSMutableArray array];
    for (unsigned i = 0; i < count; i++) [result addObject:[NSString stringWithUTF8String:names[i]]];
    free(names);
    return result;
}
- (Class)classNamed:(NSString *)name {
    return [self load] ? NSClassFromString(name) : Nil;
}
- (Class)principalClass {
    if (![self load]) return Nil;
    NSString *name = self.infoDictionary[@"NSPrincipalClass"];
    Class class = name ? NSClassFromString(name) : Nil;
    if (class || is_main) return class;
    name = [self classNames].firstObject;
    return name ? NSClassFromString(name) : Nil;
}

// ---- Resources ----

- (NSArray *)localizations {
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:resources error:NULL]) {
        if ([name hasSuffix:@".lproj"]) [result addObject:name.stringByDeletingPathExtension];
    }
    return result;
}
- (NSArray *)preferredLocalizations {
    @synchronized(self) {
        if (languages) return languages;
        NSArray *there = self.localizations;
        NSMutableArray *wanted = [NSMutableArray arrayWithArray:idunn_languages()];
        for (NSString *other in @[self.developmentLocalization ? self.developmentLocalization : @"en", @"en", @"English"]) {
            [wanted addObject:other];
        }
        NSMutableArray *result = [NSMutableArray array];
        for (NSString *language in wanted) {
            for (NSString *name in there) {
                BOOL is_same = [name caseInsensitiveCompare:language] == NSOrderedSame;
                if (is_same && !result.count) [result addObject:name];
            }
        }
        if (!result.count && there.count && ![there containsObject:@"Base"]) [result addObject:there.firstObject];
        return languages = [result copy];
    }
}
// What all languages share comes first.
- (NSArray *)foldersFor:(NSString *)subfolder {
    NSString *folder = subfolder.length ? below(resources, subfolder) : resources;
    NSMutableArray *result = [NSMutableArray arrayWithObject:folder];
    for (NSString *language in [self.preferredLocalizations arrayByAddingObject:@"Base"]) {
        NSString *own = below(resources, [language stringByAppendingPathExtension:@"lproj"]);
        [result addObject:subfolder.length ? below(own, subfolder) : own];
    }
    return result;
}
- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)type {
    return [self pathForResource:name ofType:type inDirectory:nil];
}
- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)type inDirectory:(NSString *)subfolder {
    if (type.length && [type hasPrefix:@"."]) type = [type substringFromIndex:1];
    // Without a name it is the first file of the type.
    if (!name.length) return type.length ? [self pathsForResourcesOfType:type inDirectory:subfolder].firstObject : nil;
    NSString *file = type.length ? [name stringByAppendingPathExtension:type] : name;
    for (NSString *folder in [self foldersFor:subfolder]) {
        NSString *path = below(folder, file);
        if (exists(path)) return path;
    }
    return nil;
}
- (NSString *)pathForResource:(NSString *)name
                       ofType:(NSString *)type
                  inDirectory:(NSString *)subfolder
              forLocalization:(NSString *)language {
    NSString *folder = below(resources, [language stringByAppendingPathExtension:@"lproj"]);
    if (subfolder.length) folder = below(folder, subfolder);
    NSString *path = below(folder, type.length ? [name stringByAppendingPathExtension:type] : name);
    return exists(path) ? path : nil;
}
- (NSArray *)pathsForResourcesOfType:(NSString *)type inDirectory:(NSString *)subfolder {
    if ([type hasPrefix:@"."]) type = [type substringFromIndex:1];
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *folder in [self foldersFor:subfolder]) {
        for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:NULL]) {
            if (!type.length || [name.pathExtension isEqualToString:type]) [result addObject:below(folder, name)];
        }
    }
    return result;
}
- (NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)extension {
    return [self URLForResource:name withExtension:extension subdirectory:nil];
}
- (NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)extension subdirectory:(NSString *)subfolder {
    NSString *path = [self pathForResource:name ofType:extension inDirectory:subfolder];
    return path ? [NSURL fileURLWithPath:path] : nil;
}

- (NSDictionary *)tableNamed:(NSString *)name {
    @synchronized(self) {
        NSDictionary *table = tables[name];
        if (!table) {
            NSString *path = [self pathForResource:name ofType:@"strings"];
            table = path ? read_table(path) : nil;
            tables[name] = table = table ? table : @{};
        }
        return table;
    }
}
- (NSString *)localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)name {
    NSString *found = key ? [self tableNamed:name.length ? name : @"Localizable"][key] : nil;
    if (found) return found;
    if (value.length) return value;
    return key ? key : @"";
}
@end

EXPORT void *CFBundleGetDataPointerForName(NSBundle *bundle, NSString *name) {
    if (!name || ![bundle load]) return NULL;
    void *found = dlsym(dlopen(bundle.executablePath.fileSystemRepresentation, LOAD_LAZY | ONLY_IF_LOADED), name.UTF8String);
    dlerror();
    return found;
}
