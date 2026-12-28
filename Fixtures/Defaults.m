// NSUserDefaults and CFPreferences, in the home folder that the test makes. Expected
// values are those of Apple's pages. The first argument says what to do. Returns 42, or 1
// after printing the line of the check that failed.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *pattern, ...);
void _exit(int status) __attribute__((noreturn));
extern NSString *const kCFPreferencesAnyApplication, *const kCFPreferencesCurrentApplication, *const kCFPreferencesAnyHost,
    *const kCFPreferencesCurrentHost, *const kCFPreferencesAnyUser, *const kCFPreferencesCurrentUser;
id CFPreferencesCopyAppValue(NSString *key, NSString *application) __attribute__((ns_returns_retained));
id CFPreferencesCopyKeyList(NSString *application, NSString *user, NSString *host) __attribute__((ns_returns_retained));
id CFPreferencesCopyMultiple(NSArray *keys, NSString *application, NSString *user, NSString *host) __attribute__((ns_returns_retained));
void CFPreferencesSetAppValue(NSString *key, id value, NSString *application);
void CFPreferencesSetValue(NSString *key, id value, NSString *application, NSString *user, NSString *host);
void CFPreferencesSetMultiple(NSDictionary *values, NSArray *removed, NSString *application, NSString *user, NSString *host);
BOOL CFPreferencesAppSynchronize(NSString *application);
BOOL CFPreferencesSynchronize(NSString *application, NSString *user, NSString *host);
BOOL CFPreferencesGetAppBooleanValue(NSString *key, NSString *application, BOOL *is_valid);
NSInteger CFPreferencesGetAppIntegerValue(NSString *key, NSString *application, BOOL *is_valid);

#define CHECK(...)                                                                                 \
    if (!(__VA_ARGS__)) return __LINE__
#define APP kCFPreferencesCurrentApplication

static int first(NSUserDefaults *own) {
    CHECK(own == [NSUserDefaults standardUserDefaults] && ![own objectForKey:@"name"] && ![own integerForKey:@"name"] && ![own boolForKey:@"name"]);
    CHECK([own arrayForKey:@"AppleLanguages"].count && [own stringForKey:@"AppleLocale"].length);
    __block int changes = 0;
    [[NSNotificationCenter defaultCenter] addObserverForName:NSUserDefaultsDidChangeNotification object:own queue:nil usingBlock:^(NSNotification *note) {
        changes++;
    }];
    NSMutableString *name = [NSMutableString stringWithString:@"né"];
    NSMutableArray *list = [NSMutableArray arrayWithObject:name];
    [own setObject:list forKey:@"list"];
    [name appendString:@"!"];
    [list addObject:@1];
    // What is kept does not change with the object.
    CHECK([[own stringArrayForKey:@"list"] isEqual:@[ @"né" ]] && changes == 1);
    [own setInteger:1ll << 40 forKey:@"big"];
    [own setDouble:2.67 forKey:@"real"];
    [own setFloat:0.5f forKey:@"half"];
    [own setBool:YES forKey:@"yes"];
    [own setObject:@"123.4" forKey:@"text"];
    [own setObject:@{@"a" : @{@"b" : [@"x" dataUsingEncoding:NSUTF8StringEncoding]}} forKey:@"nested"];
    [own setObject:[NSDate dateWithTimeIntervalSince1970:86400] forKey:@"date"];
    [own setURL:[NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"a file"]] forKey:@"url"];
    [own setURL:[NSURL URLWithString:@"https://a.example/b?c"] forKey:@"web"];
    [own setObject:@"gone" forKey:@"gone"];
    [own removeObjectForKey:@"gone"];
    CHECK(changes == 12 && ![own objectForKey:@"gone"]);
    CHECK([own integerForKey:@"real"] == 2 && [own integerForKey:@"yes"] == 1 && [[own stringForKey:@"big"] isEqual:@"1099511627776"]);
    CHECK([own doubleForKey:@"text"] == 123.4 && [own integerForKey:@"text"] == 123 && ![own arrayForKey:@"text"] && ![own dataForKey:@"list"] && ![own stringForKey:@"list"]);
    for (id value in @[ [NSNull null], @[ [NSNull null] ], @{@1 : @"a"}, own ]) {
        BOOL throws = NO;
        @try {
            [own setObject:value forKey:@"wrong"];
        } @catch (NSException *exception) {
            throws = [exception.name isEqual:NSInvalidArgumentException];
        }
        CHECK(throws && ![own objectForKey:@"wrong"]);
    }

    // The order: arguments, the program, its suites, all programs, and what is registered.
    NSUserDefaults *suite = [[NSUserDefaults alloc] initWithSuiteName:@"group.test"];
    [own registerDefaults:@{@"level" : @"registered", @"other" : @"registered"}];
    CHECK([[suite stringForKey:@"level"] isEqual:@"registered"]);
    CFPreferencesSetAppValue(@"level", @"all", kCFPreferencesAnyApplication);
    CHECK([[own stringForKey:@"level"] isEqual:@"all"]);
    [suite setObject:@"suite" forKey:@"level"];
    CHECK([[own stringForKey:@"level"] isEqual:@"all"]);
    [own addSuiteNamed:@"group.test"];
    CHECK([[own stringForKey:@"level"] isEqual:@"suite"]);
    [own setObject:@"own" forKey:@"level"];
    CHECK([[own stringForKey:@"level"] isEqual:@"own"] && [[suite stringForKey:@"level"] isEqual:@"suite"]);
    CFPreferencesSetValue(@"level", @"host", APP, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost);
    CHECK([[own stringForKey:@"level"] isEqual:@"host"]);
    NSDictionary *all = own.dictionaryRepresentation;
    CHECK([all[@"level"] isEqual:@"host"] && [all[@"other"] isEqual:@"registered"] && all[@"AppleLocale"]);
    CFPreferencesSetValue(@"level", nil, APP, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost);
    [own removeSuiteNamed:@"group.test"];
    CHECK([own synchronize] && [suite synchronize] && CFPreferencesAppSynchronize(kCFPreferencesAnyApplication));

    CHECK([[own persistentDomainForName:@"group.test"] isEqual:@{@"level" : @"suite"}] && ![own persistentDomainForName:NSRegistrationDomain]);
    CHECK([[own volatileDomainForName:NSRegistrationDomain][@"other"] isEqual:@"registered"] && ![own volatileDomainForName:@"group.test"]);
    [own setPersistentDomain:@{@"new" : @1} forName:@"group.test"];
    CHECK(![[suite objectForKey:@"level"] isEqual:@"suite"] && [suite integerForKey:@"new"] == 1);

    CFPreferencesSetMultiple(@{@"p" : @"YES", @"q" : @7, @"r" : @1.5}, @[ @"s" ], @"com.example.c", kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    BOOL valid;
    CHECK(CFPreferencesGetAppBooleanValue(@"p", @"com.example.c", &valid) && valid && CFPreferencesGetAppIntegerValue(@"q", @"com.example.c", &valid) == 7 && valid);
    CHECK(!CFPreferencesGetAppIntegerValue(@"r", @"com.example.c", &valid) && !valid && !CFPreferencesGetAppIntegerValue(@"none", @"com.example.c", &valid) && !valid);
    CHECK([CFPreferencesCopyKeyList(@"com.example.c", kCFPreferencesCurrentUser, kCFPreferencesAnyHost) count] == 3);
    CHECK([CFPreferencesCopyMultiple(@[ @"q", @"t" ], @"com.example.c", kCFPreferencesCurrentUser, kCFPreferencesAnyHost) isEqual:@{@"q" : @7}]);
    CHECK(!CFPreferencesCopyKeyList(@"com.example.none", kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
    return 42;
}

// What another run finds. The program was started with "-level 5 -list".
static int second(NSUserDefaults *own) {
    CHECK([own integerForKey:@"level"] == 5 && [[own volatileDomainForName:NSArgumentDomain] isEqual:@{@"level" : @"5"}]);
    CHECK([[own arrayForKey:@"list"] isEqual:@[ @"né" ]] && [own integerForKey:@"big"] == 1ll << 40 && [own doubleForKey:@"real"] == 2.67);
    CHECK([own floatForKey:@"half"] == 0.5f && [own boolForKey:@"yes"] && object_getClass([own objectForKey:@"yes"]) == object_getClass(@YES) && [own doubleForKey:@"text"] == 123.4);
    CHECK([[own dictionaryForKey:@"nested"][@"a"][@"b"] length] == 1 && [[own objectForKey:@"date"] timeIntervalSince1970] == 86400);
    CHECK([[own URLForKey:@"web"] isEqual:[NSURL URLWithString:@"https://a.example/b?c"]]);
    CHECK([[own URLForKey:@"url"].path isEqual:[NSHomeDirectory() stringByAppendingPathComponent:@"a file"]] && [[own objectForKey:@"url"] isEqual:@"~/a file"]);
    CHECK(![own objectForKey:@"other"] && ![own objectForKey:@"gone"] && [CFPreferencesCopyAppValue(@"q", @"com.example.c") isEqual:@7]);
    CHECK([[[NSUserDefaults alloc] initWithSuiteName:@"group.test"] integerForKey:@"new"] == 1);
    return 42;
}

static int report(int line) {
    if (line == 42) return 42;
    printf("line %d\n", line);
    return 1;
}

int main(int count, char **arguments) {
    @autoreleasepool {
        NSUserDefaults *own = [NSUserDefaults standardUserDefaults];
        if (!strcmp(arguments[1], "first")) return report(first(own));
        if (!strcmp(arguments[1], "second")) return report(second(own));
        if (!strcmp(arguments[1], "exit")) { // without a word about saving
            [own setObject:@"at the end" forKey:@"exit"];
            return 42;
        }
        if (!strcmp(arguments[1], "wait")) { // written although the program ends badly
            [own setObject:@"a little later" forKey:@"wait"];
            [NSThread sleepForTimeInterval:1];
            _exit(42);
        }
        // Another program changes the file after this one has read it. Both changes stay.
        CHECK([[own stringForKey:@"exit"] isEqual:@"at the end"] && [[own stringForKey:@"wait"] isEqual:@"a little later"]);
        NSString *path = [NSString stringWithUTF8String:arguments[2]];
        NSMutableDictionary *theirs = [[NSDictionary dictionaryWithContentsOfFile:path] mutableCopy];
        CHECK([theirs[@"exit"] isEqual:@"at the end"]);
        theirs[@"theirs"] = @"new";
        [[NSPropertyListSerialization dataWithPropertyList:theirs format:100 options:0 error:NULL] writeToFile:path atomically:YES];
        [own setObject:@"ours" forKey:@"ours"];
        CHECK([own synchronize] && [[own stringForKey:@"theirs"] isEqual:@"new"] && [[own stringForKey:@"ours"] isEqual:@"ours"]);
        theirs = [[NSDictionary dictionaryWithContentsOfFile:path] mutableCopy];
        CHECK([theirs[@"ours"] isEqual:@"ours"] && [theirs[@"theirs"] isEqual:@"new"]);
        return 42;
    }
}
