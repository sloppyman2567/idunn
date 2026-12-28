// Where a program keeps its files.
//
// A Mac program uses the home folder. A program for iOS has a folder of its own,
// which it takes for the home folder: ~/.local/share/idunn/<its identifier>.
#include "Foundation.h"

char *getenv(const char *name);
int setenv(const char *name, const char *value, int replaces);
unsigned dyld_get_active_platform(void);
enum { PLATFORM_IOS = 2 };

// The user's home folder, or the program's own one. Other parts of the program
// look at HOME, so that is set too.
__attribute__((constructor)) static void find_home(void) {
    if (dyld_get_active_platform() != PLATFORM_IOS) return;
    @autoreleasepool {
        NSString *name = [NSBundle mainBundle].bundleIdentifier;
        const char *data = getenv("XDG_DATA_HOME"), *home = getenv("HOME");
        // The name becomes a part of a path.
        if (!name.length || [name hasPrefix:@"."] || [name containsString:@"/"] || !(home || data)) return;
        NSString *folder = data && *data == '/' ? [NSString stringWithUTF8String:data]
                                                : [NSString stringWithFormat:@"%s/.local/share", home ? home : ""];
        folder = [[folder stringByAppendingPathComponent:@"idunn"] stringByAppendingPathComponent:name];
        for (NSString *part in @[@"Documents", @"Library/Caches", @"Library/Application Support", @"Library/Preferences", @"tmp"]) {
            [[NSFileManager defaultManager] createDirectoryAtPath:[folder stringByAppendingPathComponent:part]
                                      withIntermediateDirectories:YES
                                                       attributes:nil
                                                            error:NULL];
        }
        setenv("HOME", folder.fileSystemRepresentation, 1);
        setenv("TMPDIR", [folder stringByAppendingString:@"/tmp/"].fileSystemRepresentation, 1);
    }
}

NSString *NSHomeDirectory(void) {
    const char *home = getenv("HOME");
    return home ? [NSString stringWithUTF8String:home] : @"/";
}
NSString *NSUserName(void) {
    char *getlogin(void);
    const char *name = getlogin();
    return name ? [NSString stringWithUTF8String:name] : @"";
}
NSString *NSTemporaryDirectory(void) {
    const char *folder = getenv("TMPDIR");
    NSString *path = folder && *folder ? [NSString stringWithUTF8String:folder] : @"/tmp";
    return [path hasSuffix:@"/"] ? path : [path stringByAppendingString:@"/"];
}

NSArray *NSSearchPathForDirectoriesInDomains(NSUInteger directory, NSUInteger domains, BOOL expands_tilde) {
    enum { USER = 1, LOCAL = 2, SYSTEM = 8 };
    // By NSSearchPathDirectory.
    static NSString *const names[] = {
        [1] = @"Applications", [5] = @"Library", [9] = @"Documents", [12] = @"Desktop", [13] = @"Library/Caches",
        [14] = @"Library/Application Support", [15] = @"Downloads", [17] = @"Movies", [18] = @"Music", [19] = @"Pictures",
    };
    NSString *name = directory < sizeof names / sizeof *names ? names[directory] : nil;
    NSMutableArray *result = [NSMutableArray array];
    if (!name) return result;
    if (domains & USER) [result addObject:[expands_tilde ? NSHomeDirectory() : @"~" stringByAppendingPathComponent:name]];
    BOOL is_shared = directory == 1 || directory == 5 || directory == 13 || directory == 14;
    if (domains & LOCAL && is_shared) [result addObject:[@"/" stringByAppendingString:name]];
    if (domains & SYSTEM && is_shared) [result addObject:[@"/System/" stringByAppendingString:name]];
    return result;
}
@implementation NSFileManager (Folders)
- (NSURL *)URLForDirectory:(NSUInteger)directory inDomain:(NSUInteger)domain appropriateForURL:(NSURL *)url
                    create:(BOOL)create error:(NSError **)error {
    NSURL *folder = [self URLsForDirectory:directory inDomains:domain].firstObject;
    if (!folder) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileNoSuchFileError userInfo:nil];
        return nil;
    }
    if (create && ![self createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:error]) return nil;
    return folder;
}
- (BOOL)createDirectoryAtURL:(NSURL *)url withIntermediateDirectories:(BOOL)parents
                  attributes:(NSDictionary *)attributes error:(NSError **)error {
    if (url.isFileURL) return [self createDirectoryAtPath:url.path withIntermediateDirectories:parents
                                              attributes:attributes error:error];
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnsupportedSchemeError userInfo:nil];
    return NO;
}
- (NSArray *)URLsForDirectory:(NSUInteger)directory inDomains:(NSUInteger)domains {
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *path in NSSearchPathForDirectoriesInDomains(directory, domains, YES)) {
        [result addObject:[NSURL fileURLWithPath:path isDirectory:YES]];
    }
    return result;
}
@end
