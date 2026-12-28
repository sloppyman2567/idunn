// NSTask and NSPipe: other programs, and descriptors to talk with them.
#include "File.h"

int pipe(int fds[2]);
int fcntl(int fd, int command, ...);
int kill(int process, int signal);
int waitpid(int process, int *status, int options);
char *strdup(const char *text);
char ***_NSGetEnviron(void);
void CFRunLoopWakeUp(NSRunLoop *loop);

// xnu's fcntl.h, signal.h and spawn.h.
enum { DUPLICATE_CLOSING = 67, GET_FLAGS = 1 };
enum { INTERRUPT = 2, TERMINATE = 15, STOP = 17, CONTINUE = 19 };
enum { SETPGROUP = 0x2, CLOEXEC_DEFAULT = 0x4000 };
struct actions;
struct attributes;
int posix_spawn(int *process, const char *path, struct actions *const *actions, struct attributes *const *attributes,
                char *const arguments[], char *const environment[]);
int posix_spawn_file_actions_init(struct actions **actions);
int posix_spawn_file_actions_destroy(struct actions **actions);
int posix_spawn_file_actions_adddup2(struct actions **actions, int fd, int new_fd);
int posix_spawn_file_actions_addinherit_np(struct actions **actions, int fd);
int posix_spawn_file_actions_addchdir_np(struct actions **actions, const char *path);
int posix_spawnattr_init(struct attributes **attributes);
int posix_spawnattr_destroy(struct attributes **attributes);
int posix_spawnattr_setflags(struct attributes **attributes, short flags);

NSString *const NSTaskDidTerminateNotification = @"NSTaskDidTerminateNotification";

@implementation NSPipe
+ (NSPipe *)pipe {
    return [self new];
}
- (instancetype)init {
    int ends[2];
    if (!(self = [super init]) || pipe(ends)) return nil;
    _fileHandleForReading = [[NSFileHandle alloc] initWithFileDescriptor:ends[0] closeOnDealloc:YES];
    _fileHandleForWriting = [[NSFileHandle alloc] initWithFileDescriptor:ends[1] closeOnDealloc:YES];
    return self;
}
@end

// A list for C that ends with NULL.
static char **c_strings(NSArray *texts) {
    char **list = calloc(texts.count + 1, sizeof *list), **next = list;
    for (NSString *text in texts) *next++ = strdup(text.fileSystemRepresentation);
    return list;
}
static void free_strings(char **list) {
    for (char **next = list; *next; next++) free(*next);
    free(list);
}

@implementation NSTask {
    // All under @synchronized(self) from the launch on.
    BOOL was_launched, is_running;
    int status, suspended;
    NSTaskTerminationReason reason;
    NSRunLoop *launch_loop;
    NSMutableArray *waiting; // the loops in waitUntilExit
    id standard[3];
}
@synthesize terminationHandler = _terminationHandler;

+ (NSTask *)launchedTaskWithLaunchPath:(NSString *)path arguments:(NSArray *)arguments {
    if (!arguments) [NSException raise:NSInvalidArgumentException format:@"the arguments are nil"];
    NSTask *task = [self new];
    task.launchPath = path;
    task.arguments = arguments;
    [task launch];
    return task;
}
+ (NSTask *)launchedTaskWithExecutableURL:(NSURL *)url
                                arguments:(NSArray *)arguments
                                    error:(NSError **)error
                       terminationHandler:(void (^)(NSTask *task))handler {
    NSTask *task = [self new];
    task.executableURL = url;
    task.arguments = arguments;
    task.terminationHandler = handler;
    return [task launchAndReturnError:error] ? task : nil;
}

- (void)checkNew:(SEL)method {
    @synchronized(self) {
        if (!was_launched) return;
    }
    [NSException raise:NSInvalidArgumentException format:@"*** -[NSTask %s]: task already launched", sel_getName(method)];
}
- (void)checkLaunched:(SEL)method {
    if (was_launched) return;
    [NSException raise:NSInvalidArgumentException format:@"*** -[NSTask %s]: task not launched", sel_getName(method)];
}
#define SETTER(name, type, variable)                                                               \
    -(void)name : (type)value {                                                                    \
        [self checkNew:_cmd];                                                                      \
        variable = [value copy];                                                                   \
    }
SETTER(setExecutableURL, NSURL *, _executableURL)
SETTER(setArguments, NSArray *, _arguments)
SETTER(setEnvironment, NSDictionary *, _environment)
SETTER(setCurrentDirectoryURL, NSURL *, _currentDirectoryURL)
- (NSString *)launchPath {
    return _executableURL.path;
}
- (void)setLaunchPath:(NSString *)path {
    self.executableURL = path ? [NSURL fileURLWithPath:path] : nil;
}
- (NSString *)currentDirectoryPath {
    return _currentDirectoryURL ? _currentDirectoryURL.path : idunn_current_folder();
}
- (void)setCurrentDirectoryPath:(NSString *)path {
    self.currentDirectoryURL = path ? [NSURL fileURLWithPath:path isDirectory:YES] : nil;
}
- (void)setStandard:(int)number to:(id)file method:(SEL)method {
    [self checkNew:method];
    if (file && ![file isKindOfClass:[NSPipe class]] && ![file isKindOfClass:[NSFileHandle class]]) {
        [NSException raise:NSInvalidArgumentException format:@"*** -[NSTask %s]: %@ is no pipe or file handle", sel_getName(method), file];
    }
    standard[number] = file;
}
- (id)standardInput {
    return standard[0];
}
- (id)standardOutput {
    return standard[1];
}
- (id)standardError {
    return standard[2];
}
- (void)setStandardInput:(id)file {
    [self setStandard:0 to:file method:_cmd];
}
- (void)setStandardOutput:(id)file {
    [self setStandard:1 to:file method:_cmd];
}
- (void)setStandardError:(id)file {
    [self setStandard:2 to:file method:_cmd];
}

// ---- Launching ----

// The task's own end of a pipe, or the file.
static NSFileHandle *handle_of(id file, int number) {
    if (![file isKindOfClass:[NSPipe class]]) return file;
    return number == 0 ? [file fileHandleForReading] : [file fileHandleForWriting];
}
// Returns 0 or an error.
- (int)spawn:(char **)arguments environment:(char **)environment {
    struct actions *actions;
    struct attributes *attributes;
    int error = posix_spawn_file_actions_init(&actions);
    if (error) return error;
    if ((error = posix_spawnattr_init(&attributes))) {
        posix_spawn_file_actions_destroy(&actions);
        return error;
    }
    int copies[3] = {-1, -1, -1};
    for (int i = 0; i < 3 && !error; i++) {
        NSFileHandle *handle = handle_of(standard[i], i);
        int fd = handle ? handle.fileDescriptor : i;
        if (!handle) {
            if (fcntl(i, GET_FLAGS) >= 0) error = posix_spawn_file_actions_addinherit_np(&actions, i);
            continue;
        }
        // An earlier action may have replaced a standard descriptor.
        if (fd >= 0 && fd < 3 && fd != i) {
            fd = copies[i] = fcntl(fd, DUPLICATE_CLOSING, 3);
            if (fd < 0) error = errno;
        }
        if (!error) error = posix_spawn_file_actions_adddup2(&actions, fd, i);
    }
    if (!error && _currentDirectoryURL) {
        error = posix_spawn_file_actions_addchdir_np(&actions, _currentDirectoryURL.fileSystemRepresentation);
    }
    // As swift-corelibs-foundation does: a group of its own, and no other descriptors.
    if (!error) error = posix_spawnattr_setflags(&attributes, SETPGROUP | CLOEXEC_DEFAULT);
    if (!error) error = posix_spawn(&_processIdentifier, arguments[0], &actions, &attributes, arguments, environment);
    for (int i = 0; i < 3; i++) {
        if (copies[i] >= 0) close(copies[i]);
    }
    posix_spawnattr_destroy(&attributes);
    posix_spawn_file_actions_destroy(&actions);
    return error;
}
- (BOOL)launchAndReturnError:(NSError **)error {
    @synchronized(self) {
        if (was_launched || !_executableURL.isFileURL) {
            NSInteger code = was_launched ? NSExecutableLoadError : NSFileNoSuchFileError;
            if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:nil];
            return NO;
        }
        char **arguments = c_strings([@[_executableURL.path] arrayByAddingObjectsFromArray:_arguments ?: @[]]);
        char **environment = NULL;
        if (_environment) {
            NSMutableArray *entries = [NSMutableArray array];
            for (NSString *name in _environment) [entries addObject:[NSString stringWithFormat:@"%@=%@", name, _environment[name]]];
            environment = c_strings(entries);
        }
        int problem = [self spawn:arguments environment:environment ?: *_NSGetEnviron()];
        free_strings(arguments);
        if (environment) free_strings(environment);
        if (problem) {
            errno = problem;
            return idunn_file_error(error, _executableURL.path, NO);
        }
        was_launched = is_running = YES;
        launch_loop = [NSRunLoop currentRunLoop];
        for (int i = 0; i < 3; i++) {
            if ([standard[i] isKindOfClass:[NSPipe class]]) [handle_of(standard[i], i) closeFile];
        }
    }
    [NSThread detachNewThreadWithBlock:^{ [self waitForProcess]; }];
    return YES;
}
- (void)launch {
    [self checkNew:_cmd];
    NSError *error;
    if ([self launchAndReturnError:&error]) return;
    [NSException raise:NSInvalidArgumentException format:@"*** -[NSTask launch]: cannot launch %@: %@", self.launchPath, error];
}

// ---- The end ----

- (void)waitForProcess {
    int result = 0, found;
    do found = waitpid(_processIdentifier, &result, 0);
    while (found < 0 && errno == 4);
    void (^handler)(NSTask *);
    NSArray *loops;
    @synchronized(self) {
        int signal = result & 0x7f;
        // The program may have waited for it itself. Then nobody knows how it ended.
        status = found < 0 ? -1 : signal ? signal : result >> 8 & 0xff;
        reason = found >= 0 && signal ? NSTaskTerminationReasonUncaughtSignal : NSTaskTerminationReasonExit;
        is_running = NO;
        handler = _terminationHandler;
        if (!handler) {
            [launch_loop performBlock:^{
                [[NSNotificationCenter defaultCenter] postNotificationName:NSTaskDidTerminateNotification object:self];
            }];
        }
        launch_loop = nil;
        loops = waiting;
        waiting = nil;
    }
    for (NSRunLoop *loop in loops) CFRunLoopWakeUp(loop);
    if (handler) handler(self);
}
- (void)waitUntilExit {
    NSRunLoop *loop = [NSRunLoop currentRunLoop];
    @synchronized(self) {
        if (!is_running) return;
        if (!waiting) waiting = [NSMutableArray array];
        [waiting addObject:loop];
    }
    while (self.isRunning) idunn_run_loop_step(loop, NSDefaultRunLoopMode, [NSDate distantFuture], -1);
}
- (void (^)(NSTask *))terminationHandler {
    @synchronized(self) {
        return _terminationHandler;
    }
}
// A handler that comes after the end is called soon.
- (void)setTerminationHandler:(void (^)(NSTask *))handler {
    @synchronized(self) {
        _terminationHandler = [handler copy];
        if (!handler || !was_launched || is_running) return;
    }
    [NSThread detachNewThreadWithBlock:^{ handler(self); }];
}
- (BOOL)isRunning {
    @synchronized(self) {
        return is_running;
    }
}
- (void)checkEnded:(SEL)method {
    [self checkLaunched:method];
    if (is_running) [NSException raise:NSInvalidArgumentException format:@"*** -[NSTask %s]: task still running", sel_getName(method)];
}
- (int)terminationStatus {
    @synchronized(self) {
        [self checkEnded:_cmd];
        return status;
    }
}
- (NSTaskTerminationReason)terminationReason {
    @synchronized(self) {
        [self checkEnded:_cmd];
        return reason;
    }
}

// ---- Signals ----

- (void)signalGroup:(int)signal method:(SEL)method {
    @synchronized(self) {
        [self checkLaunched:method];
        if (is_running) kill(-_processIdentifier, signal);
    }
}
- (void)interrupt {
    [self signalGroup:INTERRUPT method:_cmd];
}
- (void)terminate {
    [self signalGroup:TERMINATE method:_cmd];
}
- (BOOL)suspend {
    @synchronized(self) {
        [self checkLaunched:_cmd];
        if (!is_running || kill(_processIdentifier, STOP)) return NO;
        suspended++;
        return YES;
    }
}
- (BOOL)resume {
    @synchronized(self) {
        [self checkLaunched:_cmd];
        if (!is_running || (suspended == 1 && kill(_processIdentifier, CONTINUE))) return NO;
        if (suspended) suspended--;
        return YES;
    }
}
@end
