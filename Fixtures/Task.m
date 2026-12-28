// NSTask and NSPipe with programs for macOS (this one) and of the computer (/bin/sh). Takes
// its own path and an empty folder. Returns 42, or 1 after printing the line of the check
// that failed. With "child" it prints how it was started.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *pattern, ...);
int fcntl(int fd, int command, ...);
int open(const char *path, int flags, ...);
int close(int fd);

#define CHECK(...)                                                                                 \
    do {                                                                                           \
        if (!(__VA_ARGS__)) {                                                                      \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                       \
            return NO;                                                                             \
        }                                                                                          \
    } while (0)
#define CHECK_THROWS(...)                                                                          \
    do {                                                                                           \
        NSString *name = nil;                                                                      \
        @try {                                                                                     \
            (void)(__VA_ARGS__);                                                                   \
        } @catch (NSException * exception) {                                                       \
            name = exception.name;                                                                 \
        }                                                                                          \
        CHECK([name isEqual:NSInvalidArgumentException] && #__VA_ARGS__);                          \
    } while (0)

static NSTask *shell(NSString *script) {
    NSTask *task = [NSTask new];
    task.launchPath = @"/bin/sh";
    task.arguments = @[@"-c", script];
    return task;
}
static NSString *text_of(NSPipe *pipe) {
    return [[NSString alloc] initWithData:[pipe.fileHandleForReading readDataToEndOfFile] encoding:NSUTF8StringEncoding];
}

static BOOL check_pipes(NSString *own, NSString *folder) {
    NSTask *task = [NSTask new];
    NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe];
    task.launchPath = own;
    task.arguments = @[@"child", @"two words", @"$HOME", @""];
    task.environment = @{@"ONLY" : @"this"};
    task.currentDirectoryPath = folder;
    task.standardInput = input;
    task.standardOutput = output;
    CHECK(!task.running && [task.launchPath isEqual:own]);
    CHECK_THROWS(task.terminationStatus);
    CHECK_THROWS([task terminate]);
    int leaked = open("/dev/null", 0);
    [task launch];
    CHECK(task.running && task.processIdentifier > 0);
    CHECK(input.fileHandleForReading.fileDescriptor < 0 && output.fileHandleForWriting.fileDescriptor < 0);
    CHECK_THROWS(task.terminationStatus);
    CHECK_THROWS(task.arguments = @[]);
    CHECK_THROWS(task.standardError = output);
    CHECK_THROWS([task launch]);
    NSError *error = nil;
    CHECK(![task launchAndReturnError:&error] && error.code == NSExecutableLoadError);
    [input.fileHandleForWriting writeData:[@"typed" dataUsingEncoding:NSUTF8StringEncoding]];
    [input.fileHandleForWriting closeFile];
    NSString *text = text_of(output), *wanted = [NSString stringWithFormat:@"[two words][$HOME][] this %@ 0 typed", folder.lastPathComponent];
    [task waitUntilExit];
    close(leaked);
    if (![text isEqual:wanted]) printf("%s\n", text.UTF8String);
    CHECK([text isEqual:wanted]);
    CHECK(!task.running && task.terminationStatus == 7 && task.terminationReason == NSTaskTerminationReasonExit);
    [task terminate]; // no effect any more
    CHECK(![task suspend]);

    // Two streams in one pipe, and nothing to read.
    task = shell(@"cat; echo out; echo error >&2");
    output = [NSPipe pipe];
    task.standardInput = [NSFileHandle fileHandleWithNullDevice];
    task.standardOutput = task.standardError = output;
    [task launch];
    CHECK([text_of(output) isEqual:@"out\nerror\n"]);

    // The parent's standard descriptors in another order.
    task = shell(@"echo swapped >&2");
    NSString *path = [folder stringByAppendingPathComponent:@"file"];
    CHECK([[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:nil]);
    int before = fcntl(1, 0, 10), file = open(path.fileSystemRepresentation, 1);
    int dup2(int from, int to);
    dup2(file, 1);
    task.standardOutput = [NSFileHandle fileHandleWithStandardError];
    task.standardError = [NSFileHandle fileHandleWithStandardOutput];
    [task launch];
    dup2(before, 1);
    [task waitUntilExit];
    CHECK([[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL] isEqual:@"swapped\n"]);
    return YES;
}

static BOOL check_errors(NSString *folder) {
    NSError *error = nil;
    NSTask *task = [NSTask new];
    CHECK(![task launchAndReturnError:&error] && [error.domain isEqual:NSCocoaErrorDomain]);
    CHECK_THROWS([task launch]);
    task.launchPath = @"/no/such/program";
    CHECK(![task launchAndReturnError:&error] && error.code == NSFileReadNoSuchFileError && !task.running);
    CHECK_THROWS([task launch]);
    task.launchPath = folder;
    CHECK(![task launchAndReturnError:&error] && error.code == NSFileReadNoPermissionError);
    CHECK_THROWS([NSTask launchedTaskWithLaunchPath:@"/bin/sh" arguments:nil]);
    CHECK_THROWS(task.standardInput = @"text");
    task = shell(@"exit 0"); // it can start after an error
    task.currentDirectoryPath = @"/no/such/folder";
    CHECK(![task launchAndReturnError:&error]);
    task.currentDirectoryPath = folder;
    CHECK([task launchAndReturnError:&error]);
    [task waitUntilExit];
    CHECK(task.terminationStatus == 0);
    return YES;
}

static BOOL check_end(void) {
    __block int notes = 0, calls = 0;
    __block BOOL was_main = NO;
    NSCondition *called = [NSCondition new];
    void (^handler)(NSTask *) = ^(NSTask *ended) {
        [called lock];
        calls += ended.terminationStatus;
        [called signal];
        [called unlock];
    };
    [[NSNotificationCenter defaultCenter] addObserverForName:NSTaskDidTerminateNotification
                                                      object:nil
                                                       queue:nil
                                                  usingBlock:^(NSNotification *note) {
                                                      notes += [note.object terminationStatus];
                                                      was_main = [NSThread isMainThread];
                                                  }];
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:20];
    [NSTask launchedTaskWithLaunchPath:@"/bin/sh" arguments:@[@"-c", @"exit 3"]];
    while (!notes && limit.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:limit];
    CHECK(notes == 3 && was_main);

    // With a handler there is no notification.
    NSTask *task = [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@"/bin/sh"]
                                               arguments:@[@"-c", @"exit 5"]
                                                   error:NULL
                                      terminationHandler:handler];
    [task waitUntilExit];
    [called lock];
    while (!calls && [called waitUntilDate:limit]) {
    }
    CHECK(calls == 5);
    [called unlock];
    task.terminationHandler = handler; // late
    [called lock];
    while (calls == 5 && [called waitUntilDate:limit]) {
    }
    CHECK(calls == 10);
    [called unlock];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    CHECK(notes == 3);

    // A signal reaches the programs of the program too: the pipe ends with the last of them.
    task = shell(@"sleep 60 & echo started; wait");
    NSPipe *output = [NSPipe pipe];
    task.standardOutput = output;
    [task launch];
    CHECK(output.fileHandleForReading.availableData.length == 8);
    CHECK([task suspend] && [task suspend] && [task resume] && [task resume]);
    [task terminate];
    CHECK([output.fileHandleForReading readDataToEndOfFile].length == 0 && limit.timeIntervalSinceNow > 0);
    [task waitUntilExit];
    CHECK(task.terminationStatus == 15 && task.terminationReason == NSTaskTerminationReasonUncaughtSignal);

    // From a thread whose loop has nothing else.
    __block int status = 0;
    NSCondition *done = [NSCondition new];
    [NSThread detachNewThreadWithBlock:^{
        NSTask *other = shell(@"exit 9");
        [other launch];
        [other waitUntilExit];
        [done lock];
        status = other.terminationStatus;
        [done signal];
        [done unlock];
    }];
    [done lock];
    while (!status && [done waitUntilDate:limit]) {
    }
    CHECK(status == 9);
    [done unlock];
    return YES;
}

static int be_child(int count, char **arguments) {
    for (int i = 2; i < count; i++) printf("[%s]", arguments[i]);
    NSDictionary *environment = [NSProcessInfo processInfo].environment;
    int others = 0;
    for (int fd = 3; fd < 64; fd++) others += fcntl(fd, 1) >= 0;
    NSString *typed = [[NSString alloc] initWithData:[[NSFileHandle fileHandleWithStandardInput] readDataToEndOfFile]
                                            encoding:NSUTF8StringEncoding];
    NSString *folder = [NSFileManager defaultManager].currentDirectoryPath.lastPathComponent;
    printf(" %s %s %d %s", [environment[@"ONLY"] UTF8String], folder.UTF8String, others, typed.UTF8String);
    return 7;
}

int main(int count, char **arguments) {
    @autoreleasepool {
        if (count > 1 && !__builtin_strcmp(arguments[1], "child")) return be_child(count, arguments);
        NSString *own = @(arguments[1]), *folder = @(arguments[2]);
        return check_pipes(own, folder) && check_errors(folder) && check_end() ? 42 : 1;
    }
}
