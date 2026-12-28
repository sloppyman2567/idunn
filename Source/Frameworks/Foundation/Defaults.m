// Saved settings: NSUserDefaults and CFPreferences.
//
// A domain is a set of settings with a name, such as a program's identifier. It is kept
// as a property list in Library/Preferences. The order in which domains are searched is
// that of CFApplicationPreferences.c in swift-corelibs-foundation.
#include "Foundation.h"

int gethostuuid(unsigned char id[16], const void *wait);
int atexit(void (*function)(void));
id dispatch_get_global_queue(long identifier, unsigned long flags);
void dispatch_async(id queue, void (^block)(void));

#define NAME(symbol) EXPORT NSString *const symbol = @ #symbol
NAME(kCFPreferencesAnyApplication);
NAME(kCFPreferencesCurrentApplication);
NAME(kCFPreferencesAnyHost);
NAME(kCFPreferencesCurrentHost);
NAME(kCFPreferencesAnyUser);
NAME(kCFPreferencesCurrentUser);
NAME(NSGlobalDomain);
NAME(NSArgumentDomain);
NAME(NSRegistrationDomain);
NAME(NSUserDefaultsDidChangeNotification);

// Everything below is used with this in hand. A program may leave in the middle of it.
static NSRecursiveLock *guard(void) {
    static NSRecursiveLock *lock;
    static long once;
    idunn_once(&once, ^{
        lock = [NSRecursiveLock new];
    });
    return lock;
}
#define GUARDED(...)                                                                               \
    ({                                                                                             \
        [guard() lock];                                                                            \
        __typeof__(__VA_ARGS__) result = (__VA_ARGS__);                                            \
        [guard() unlock];                                                                          \
        result;                                                                                    \
    })

// A copy that cannot change, or nil if it does not fit into a property list.
static id fixed(id value) {
    if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSData class]]) return [value copy];
    if ([value isKindOfClass:[NSNumber class]] || [value isKindOfClass:[NSDate class]]) return value;
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *result = [NSMutableArray array];
        for (id each in value) {
            id object = fixed(each);
            if (!object) return nil;
            [result addObject:object];
        }
        return [result copy];
    }
    if (![value isKindOfClass:[NSDictionary class]]) return nil;
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (id key in value) {
        id object = [key isKindOfClass:[NSString class]] ? fixed([value objectForKey:key]) : nil;
        if (!object) return nil;
        result[key] = object;
    }
    return [result copy];
}
static id checked(id value, NSString *key) {
    id result = fixed(value);
    if (value && !result) [NSException raise:NSInvalidArgumentException format:@"Attempt to insert non-property list object %@ for key %@", value, key];
    return result;
}

// ---- Domains ----

@interface IdunnDomain : NSObject {
    @package
    NSString *path;
    NSDictionary *values;         // as last seen in the file
    NSMutableDictionary *changes; // not written yet; null for a removed key
}
@end
@implementation IdunnDomain
- (id)objectForKey:(NSString *)key {
    id change = changes[key];
    return change ? change == [NSNull null] ? nil : change : values[key];
}
- (NSDictionary *)contents {
    NSMutableDictionary *result = [values mutableCopy];
    for (NSString *key in changes) {
        if (changes[key] == [NSNull null]) [result removeObjectForKey:key];
        else result[key] = changes[key];
    }
    return result;
}
// Reads the file, and adds the changes to what it has now.
- (BOOL)synchronize {
    NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:path];
    values = saved ? saved : @{};
    if (!changes.count) return YES;
    NSDictionary *contents = self.contents;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:contents format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    NSString *folder = path.stringByDeletingLastPathComponent;
    [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![data writeToFile:path atomically:YES]) return NO;
    values = contents;
    [changes removeAllObjects];
    return YES;
}
@end

static NSMutableDictionary *domains; // by path
static BOOL is_due;                  // whether changes will be written soon

static void write_changes(void) {
    @autoreleasepool {
        [guard() lock];
        is_due = NO;
        for (IdunnDomain *each in domains.allValues) {
            if (each->changes.count) [each synchronize];
        }
        [guard() unlock];
    }
}
// Soon, together with what changes until then, and at the latest when the program ends.
static void write_soon(void) {
    static BOOL is_registered;
    if (!is_registered) atexit(write_changes);
    is_registered = YES;
    if (is_due) return;
    is_due = YES;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        write_changes();
    });
}

static NSString *host_name(void) {
    static NSString *name;
    if (!name) {
        unsigned char bytes[16] = {0};
        long wait[2] = {0};
        gethostuuid(bytes, wait);
        name = [[NSUUID alloc] initWithUUIDBytes:bytes].UUIDString;
    }
    return name;
}
static BOOL is_same(NSString *left, NSString *right) { return left == right || [left isEqual:right]; }
static NSString *full_name(NSString *application) {
    if (is_same(application, NSGlobalDomain)) return kCFPreferencesAnyApplication;
    if (application && !is_same(application, kCFPreferencesCurrentApplication)) return application;
    NSString *identifier = [NSBundle mainBundle].bundleIdentifier;
    return identifier.length ? identifier : [NSProcessInfo processInfo].processName;
}
static IdunnDomain *domain(NSString *application, NSString *user, NSString *host) {
    application = full_name(application);
    NSString *name = is_same(application, kCFPreferencesAnyApplication) ? @".GlobalPreferences" : application;
    NSString *folder = is_same(user, kCFPreferencesAnyUser) ? @"/Library/Preferences" : [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Preferences"];
    if (is_same(host, kCFPreferencesCurrentHost)) {
        folder = [folder stringByAppendingPathComponent:@"ByHost"];
        name = [NSString stringWithFormat:@"%@.%@", name, host_name()];
    }
    NSString *path = [folder stringByAppendingPathComponent:[name stringByAppendingString:@".plist"]];
    IdunnDomain *result = domains[path];
    if (result) return result;
    if (!domains) domains = [NSMutableDictionary dictionary];
    result = [IdunnDomain new];
    result->path = path;
    result->changes = [NSMutableDictionary dictionary];
    [result synchronize];
    domains[path] = result;
    return result;
}
static void change(IdunnDomain *domain, NSString *key, id value) {
    if (!key) return;
    domain->changes[key] = value ? value : [NSNull null];
    write_soon();
}
static void replace(IdunnDomain *domain, NSDictionary *contents) {
    for (NSString *key in domain.contents) change(domain, key, nil);
    for (NSString *key in contents) change(domain, key, contents[key]);
}

// ---- What a program sees ----

static NSMutableDictionary *suites; // arrays of names, by application

static void add_suite(NSString *application, NSString *suite) {
    NSString *name = full_name(application);
    if (!suites) suites = [NSMutableDictionary dictionary];
    if (!suites[name]) suites[name] = [NSMutableArray array];
    [suites[name] removeObject:suite];
    [suites[name] addObject:suite];
}
static void remove_suite(NSString *application, NSString *suite) { [suites[full_name(application)] removeObject:suite]; }

// The domains for an application, the most important one first.
static NSArray *search_list(NSString *application) {
    NSMutableArray *names = [NSMutableArray arrayWithObject:full_name(application)], *list = [NSMutableArray array];
    // Apple's page says "in the order you added them"; CFApplicationPreferences.c takes
    // the last one first.
    [names addObjectsFromArray:suites[names[0]] ? suites[names[0]] : @[]];
    [names addObject:kCFPreferencesAnyApplication];
    for (NSString *user in @[kCFPreferencesCurrentUser, kCFPreferencesAnyUser]) {
        for (NSString *name in names) {
            [list addObject:domain(name, user, kCFPreferencesCurrentHost)];
            [list addObject:domain(name, user, kCFPreferencesAnyHost)];
        }
    }
    return list;
}
// macOS keeps these among the settings for all programs.
static NSDictionary *language_settings(void) {
    return @{@"AppleLanguages": [NSLocale preferredLanguages], @"AppleLocale": [NSLocale currentLocale].localeIdentifier};
}
static id find(NSString *application, NSString *key) {
    for (IdunnDomain *each in search_list(application)) {
        id value = [each objectForKey:key];
        if (value) return value;
    }
    return language_settings()[key];
}
static BOOL synchronize(NSString *application) {
    BOOL is_done = YES;
    for (IdunnDomain *each in search_list(application)) is_done &= [each synchronize];
    return is_done;
}

// ---- CFPreferences ----

#define RETAINED(value) ((__bridge_retained const void *)(value))

EXPORT const void *CFPreferencesCopyAppValue(NSString *key, NSString *application) { return RETAINED(GUARDED(find(application, key))); }
EXPORT void CFPreferencesSetAppValue(NSString *key, id value, NSString *application) {
    value = checked(value, key);
    [guard() lock];
    change(domain(application, kCFPreferencesCurrentUser, kCFPreferencesAnyHost), key, value);
    [guard() unlock];
}
EXPORT BOOL CFPreferencesAppSynchronize(NSString *application) { return GUARDED(synchronize(application)); }
EXPORT void CFPreferencesAddSuitePreferencesToApp(NSString *application, NSString *suite) {
    [guard() lock];
    add_suite(application, suite);
    [guard() unlock];
}
EXPORT void CFPreferencesRemoveSuitePreferencesFromApp(NSString *application, NSString *suite) {
    [guard() lock];
    remove_suite(application, suite);
    [guard() unlock];
}

EXPORT const void *CFPreferencesCopyValue(NSString *key, NSString *application, NSString *user, NSString *host) {
    return RETAINED(GUARDED([domain(application, user, host) objectForKey:key]));
}
EXPORT const void *CFPreferencesCopyMultiple(NSArray *keys, NSString *application, NSString *user, NSString *host) {
    NSDictionary *contents = GUARDED([domain(application, user, host) contents]);
    if (!keys) return RETAINED([contents copy]);
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (NSString *key in keys) {
        if (contents[key]) result[key] = contents[key];
    }
    return RETAINED([result copy]);
}
EXPORT const void *CFPreferencesCopyKeyList(NSString *application, NSString *user, NSString *host) {
    NSArray *keys = GUARDED([domain(application, user, host) contents]).allKeys;
    return keys.count ? RETAINED(keys) : NULL;
}
EXPORT void CFPreferencesSetMultiple(NSDictionary *values, NSArray *removed, NSString *application, NSString *user, NSString *host) {
    NSMutableDictionary *copies = [NSMutableDictionary dictionary];
    for (NSString *key in values) copies[key] = checked(values[key], key);
    [guard() lock];
    IdunnDomain *changed = domain(application, user, host);
    for (NSString *key in copies) change(changed, key, copies[key]);
    for (NSString *key in removed) change(changed, key, nil);
    [guard() unlock];
}
EXPORT void CFPreferencesSetValue(NSString *key, id value, NSString *application, NSString *user, NSString *host) {
    if (value) CFPreferencesSetMultiple(@{key: value}, nil, application, user, host);
    else CFPreferencesSetMultiple(nil, @[key], application, user, host);
}
EXPORT BOOL CFPreferencesSynchronize(NSString *application, NSString *user, NSString *host) {
    return GUARDED([domain(application, user, host) synchronize]);
}

static BOOL is_whole(id value) {
    return [value isKindOfClass:[NSNumber class]] && !strchr("fd", *[value objCType]);
}
// The texts and numbers that count are those of CFApplicationPreferences.c.
EXPORT BOOL CFPreferencesGetAppBooleanValue(NSString *key, NSString *application, BOOL *is_valid) {
    id value = GUARDED(find(application, key));
    BOOL fits = is_whole(value), result = fits && [value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        result = ![value caseInsensitiveCompare:@"true"] || ![value caseInsensitiveCompare:@"yes"];
        fits = result || ![value caseInsensitiveCompare:@"false"] || ![value caseInsensitiveCompare:@"no"];
    }
    if (is_valid) *is_valid = fits;
    return result;
}
EXPORT NSInteger CFPreferencesGetAppIntegerValue(NSString *key, NSString *application, BOOL *is_valid) {
    id value = GUARDED(find(application, key));
    BOOL fits = is_whole(value);
    if ([value isKindOfClass:[NSString class]]) {
        char *end;
        const char *text = [value UTF8String];
        strtod(text, &end);
        fits = *text && !*end && ![value containsString:@"."];
    }
    if (is_valid) *is_valid = fits;
    return fits ? [value integerValue] : 0;
}

// ---- NSUserDefaults ----

@implementation NSUserDefaults {
    NSString *suite; // nil for the program's own settings
    NSMutableDictionary *volatiles;
}
static NSDictionary *registered;

// As swift-corelibs-foundation does: "-key value" sets a value until the program ends.
static NSDictionary *argument_domain(void) {
    static NSDictionary *found;
    if (found) return found;
    NSArray *arguments = [NSProcessInfo processInfo].arguments;
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i + 1 < arguments.count; i++) {
        NSString *key = arguments[i], *text = arguments[i + 1];
        if (![key hasPrefix:@"-"] || [text hasPrefix:@"-"]) continue;
        i++;
        if (key.length == 1) continue;
        text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        id value = nil;
        if (text.length && [@"{[(<\"" containsString:[text substringToIndex:1]]) {
            NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
            value = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
        }
        result[[key substringFromIndex:1]] = value ? value : text;
    }
    return found = [result copy];
}

+ (NSUserDefaults *)standardUserDefaults {
    static NSUserDefaults *standard;
    static long once;
    idunn_once(&once, ^{
        standard = [NSUserDefaults new];
    });
    return standard;
}
+ (void)resetStandardUserDefaults {
}
- (instancetype)init {
    return [self initWithSuiteName:nil];
}
- (instancetype)initWithSuiteName:(NSString *)name {
    if (!(self = [super init])) return nil;
    suite = [name copy];
    volatiles = [NSMutableDictionary dictionary];
    return self;
}
- (void)tellOfChange {
    [[NSNotificationCenter defaultCenter] postNotificationName:NSUserDefaultsDidChangeNotification object:self];
}

- (id)objectForKey:(NSString *)key {
    if (!key) return nil;
    [guard() lock];
    id value = argument_domain()[key];
    if (!value) value = find(suite, key);
    if (!value) value = registered[key];
    [guard() unlock];
    return value;
}
- (void)setObject:(id)value forKey:(NSString *)key {
    [self willChangeValueForKey:key];
    CFPreferencesSetAppValue(key, value, suite);
    [self didChangeValueForKey:key];
    [self tellOfChange];
}
- (void)removeObjectForKey:(NSString *)key {
    [self setObject:nil forKey:key];
}
- (id)valueForKey:(NSString *)key {
    return [self objectForKey:key];
}
- (void)setValue:(id)value forKey:(NSString *)key {
    [self setObject:value forKey:key];
}

// Only an object of the class.
- (id)objectForKey:(NSString *)key ofClass:(Class)class {
    id value = [self objectForKey:key];
    return [value isKindOfClass:class] ? value : nil;
}
- (NSArray *)arrayForKey:(NSString *)key {
    return [self objectForKey:key ofClass:[NSArray class]];
}
- (NSDictionary *)dictionaryForKey:(NSString *)key {
    return [self objectForKey:key ofClass:[NSDictionary class]];
}
- (NSData *)dataForKey:(NSString *)key {
    return [self objectForKey:key ofClass:[NSData class]];
}
- (NSArray *)stringArrayForKey:(NSString *)key {
    NSArray *array = [self arrayForKey:key];
    for (id each in array) {
        if (![each isKindOfClass:[NSString class]]) return nil;
    }
    return array;
}
- (NSString *)stringForKey:(NSString *)key {
    id value = [self objectForKey:key];
    if ([value isKindOfClass:[NSNumber class]]) return [value stringValue];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}
// Numbers and texts have all of these.
#define NUMBER(type, name, method)                                                                 \
    -(type)name##ForKey : (NSString *)key {                                                        \
        id value = [self objectForKey:key];                                                        \
        BOOL fits = [value isKindOfClass:[NSNumber class]] || [value isKindOfClass:[NSString class]]; \
        return fits ? [(NSNumber *)value method] : 0;                                              \
    }
NUMBER(NSInteger, integer, integerValue)
NUMBER(float, float, floatValue)
NUMBER(double, double, doubleValue)
NUMBER(BOOL, bool, boolValue)
#undef NUMBER
- (void)setInteger:(NSInteger)value forKey:(NSString *)key {
    [self setObject:@(value) forKey:key];
}
- (void)setFloat:(float)value forKey:(NSString *)key {
    [self setObject:@(value) forKey:key];
}
- (void)setDouble:(double)value forKey:(NSString *)key {
    [self setObject:@(value) forKey:key];
}
- (void)setBool:(BOOL)value forKey:(NSString *)key {
    [self setObject:value ? @YES : @NO forKey:key];
}
- (NSURL *)URLForKey:(NSString *)key {
    NSData *archive = [self objectForKey:key ofClass:[NSData class]];
    if (archive) return [NSKeyedUnarchiver unarchivedObjectOfClass:[NSURL class] fromData:archive error:NULL];
    NSString *path = [self objectForKey:key ofClass:[NSString class]];
    return path ? [NSURL fileURLWithPath:path.stringByExpandingTildeInPath] : nil;
}
- (void)setURL:(NSURL *)url forKey:(NSString *)key {
    if (url && !url.isFileURL) {
        // Apple archives these.
        [self setObject:[NSKeyedArchiver archivedDataWithRootObject:url] forKey:key];
        return;
    }
    NSString *path = url.path, *home = [NSHomeDirectory() stringByAppendingString:@"/"];
    if ([path hasPrefix:home]) path = [@"~/" stringByAppendingString:[path substringFromIndex:home.length]];
    [self setObject:path forKey:key];
}

- (void)registerDefaults:(NSDictionary *)values {
    values = checked(values, NSRegistrationDomain);
    [guard() lock];
    NSMutableDictionary *all = registered ? [registered mutableCopy] : [NSMutableDictionary dictionary];
    [all addEntriesFromDictionary:values];
    registered = [all copy];
    [guard() unlock];
}
- (NSDictionary *)dictionaryRepresentation {
    [guard() lock];
    NSMutableDictionary *all = registered ? [registered mutableCopy] : [NSMutableDictionary dictionary];
    [all addEntriesFromDictionary:language_settings()];
    NSArray *list = search_list(suite);
    for (NSUInteger i = list.count; i--;) [all addEntriesFromDictionary:[list[i] contents]];
    [all addEntriesFromDictionary:argument_domain()];
    [guard() unlock];
    return [all copy];
}
- (BOOL)synchronize {
    return CFPreferencesAppSynchronize(suite);
}
- (void)addSuiteNamed:(NSString *)name {
    CFPreferencesAddSuitePreferencesToApp(suite, name);
}
- (void)removeSuiteNamed:(NSString *)name {
    CFPreferencesRemoveSuitePreferencesFromApp(suite, name);
}
// Nobody manages this computer's settings.
- (BOOL)objectIsForcedForKey:(NSString *)key {
    return NO;
}
- (BOOL)objectIsForcedForKey:(NSString *)key inDomain:(NSString *)name {
    return NO;
}

- (NSArray *)volatileDomainNames {
    [guard() lock];
    NSArray *names = [@[NSArgumentDomain, NSRegistrationDomain] arrayByAddingObjectsFromArray:volatiles.allKeys];
    [guard() unlock];
    return names;
}
- (NSDictionary *)volatileDomainForName:(NSString *)name {
    [guard() lock];
    NSDictionary *contents = [name isEqual:NSArgumentDomain]       ? argument_domain()
                             : [name isEqual:NSRegistrationDomain] ? registered
                                                                   : volatiles[name];
    [guard() unlock];
    return contents.count ? contents : nil;
}
- (void)setVolatileDomain:(NSDictionary *)contents forName:(NSString *)name {
    contents = checked(contents, name);
    [guard() lock];
    if ([name isEqual:NSRegistrationDomain]) registered = contents;
    else volatiles[name] = contents;
    [guard() unlock];
    [self tellOfChange];
}
- (void)removeVolatileDomainForName:(NSString *)name {
    [guard() lock];
    if ([name isEqual:NSRegistrationDomain]) registered = nil;
    [volatiles removeObjectForKey:name];
    [guard() unlock];
}

static IdunnDomain *persistent(NSString *name) { return domain(name, kCFPreferencesCurrentUser, kCFPreferencesAnyHost); }
- (NSArray *)persistentDomainNames {
    return @[full_name(suite), NSGlobalDomain];
}
- (NSDictionary *)persistentDomainForName:(NSString *)name {
    if ([self volatileDomainForName:name]) return nil;
    NSDictionary *contents = GUARDED([persistent(name) contents]);
    return contents.count ? [contents copy] : nil;
}
- (void)setPersistentDomain:(NSDictionary *)contents forName:(NSString *)name {
    if ([name isEqual:NSArgumentDomain] || [name isEqual:NSRegistrationDomain]) {
        [NSException raise:NSInvalidArgumentException format:@"%@ is not a persistent domain", name];
    }
    contents = checked(contents, name);
    [guard() lock];
    replace(persistent(name), contents);
    [guard() unlock];
    [self tellOfChange];
}
- (void)removePersistentDomainForName:(NSString *)name {
    [self setPersistentDomain:@{} forName:name];
}
@end
