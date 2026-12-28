// Attributes of files, and NSFileManager's copying, moving, linking and removing. The
// order of the steps and the errors are those of swift-foundation's FileManager.
#include "File.h"

struct passwd {
    char *name, *password;
    unsigned user, group;
};
struct group {
    char *name, *password;
    unsigned number;
};
double floor(double value);
struct passwd *getpwuid(unsigned user);
struct passwd *getpwnam(const char *name);
struct group *getgrgid(unsigned group);
struct group *getgrnam(const char *name);
long read(int fd, void *bytes, size_t size);
int fstat(int fd, struct status *status);
int mkdir(const char *path, unsigned short mode);
int rmdir(const char *path);
int unlink(const char *path);
int rename(const char *from, const char *to);
int link(const char *from, const char *to);
int symlink(const char *target, const char *path);
long readlink(const char *path, char *target, size_t size);
int chmod(const char *path, unsigned short mode);
int fchmod(int fd, unsigned short mode);
int chown(const char *path, unsigned user, unsigned group);
int fchown(int fd, unsigned user, unsigned group);
int utimes(const char *path, const void *times);
int futimens(int fd, const long times[4]);
long flistxattr(int fd, char *names, size_t size, int options);
long fgetxattr(int fd, const char *name, void *value, size_t size, unsigned position, int options);
int fsetxattr(int fd, const char *name, const void *value, size_t size, unsigned position, int options);
enum { NO_FILE = 2, EXISTS = 17, OTHER_VOLUME = 18, NOT_SUPPORTED = 45 };
enum { READ = 0, WRITE = 1, NO_FOLLOW = 0x100, CREATE = 0x200, EXCLUSIVE = 0x800 }; // fcntl.h

// ---- Attributes ----

#define KEY(name) NSString *const NSFile##name = @"NSFile" #name;
KEY(Type)
KEY(Size)
KEY(ModificationDate)
KEY(DeviceIdentifier)
KEY(OwnerAccountName)
KEY(GroupOwnerAccountName)
KEY(PosixPermissions)
KEY(SystemNumber)
KEY(SystemFileNumber)
KEY(ExtensionHidden)
KEY(HFSCreatorCode)
KEY(HFSTypeCode)
KEY(Immutable)
KEY(AppendOnly)
KEY(CreationDate)
KEY(OwnerAccountID)
KEY(GroupOwnerAccountID)
KEY(Busy)
KEY(SystemSize)
KEY(SystemFreeSize)
KEY(SystemNodes)
KEY(SystemFreeNodes)
KEY(TypeDirectory)
KEY(TypeRegular)
KEY(TypeSymbolicLink)
KEY(TypeSocket)
KEY(TypeCharacterSpecial)
KEY(TypeBlockSpecial)
KEY(TypeUnknown)
KEY(ProtectionKey)
KEY(ProtectionNone)
KEY(ProtectionComplete)
KEY(ProtectionCompleteUnlessOpen)
KEY(ProtectionCompleteUntilFirstUserAuthentication)
KEY(ProtectionCompleteWhenUserInactive)
#undef KEY
NSString *const NSFileReferenceCount = @"NSFileCount";

@implementation NSDictionary (NSFileAttributes)
#define NUMBER(type, method, value, key)                                                                               \
    -(type)method {                                                                                                    \
        return [self[key] value];                                                                                      \
    }
NUMBER(unsigned long long, fileSize, unsignedLongLongValue, NSFileSize)
NUMBER(NSUInteger, filePosixPermissions, unsignedIntegerValue, NSFilePosixPermissions)
NUMBER(NSInteger, fileSystemNumber, integerValue, NSFileSystemNumber)
NUMBER(NSUInteger, fileSystemFileNumber, unsignedIntegerValue, NSFileSystemFileNumber)
NUMBER(BOOL, fileExtensionHidden, boolValue, NSFileExtensionHidden)
NUMBER(BOOL, fileIsImmutable, boolValue, NSFileImmutable)
NUMBER(BOOL, fileIsAppendOnly, boolValue, NSFileAppendOnly)
#undef NUMBER
- (NSString *)fileType {
    return self[NSFileType];
}
- (NSDate *)fileModificationDate {
    return self[NSFileModificationDate];
}
- (NSDate *)fileCreationDate {
    return self[NSFileCreationDate];
}
- (NSString *)fileOwnerAccountName {
    return self[NSFileOwnerAccountName];
}
- (NSString *)fileGroupOwnerAccountName {
    return self[NSFileGroupOwnerAccountName];
}
- (NSNumber *)fileOwnerAccountID {
    return self[NSFileOwnerAccountID];
}
- (NSNumber *)fileGroupOwnerAccountID {
    return self[NSFileGroupOwnerAccountID];
}
@end

NSDictionary *idunn_attributes(const struct status *status) {
    enum { IMMUTABLE = 0x20002, APPEND_ONLY = 0x40004 }; // sys/stat.h, for the owner and the system
    NSString *type = NSFileTypeUnknown;
    unsigned kind = status->mode & KIND_MASK;
    switch (kind) {
    case KIND_FILE: type = NSFileTypeRegular; break;
    case KIND_DIRECTORY: type = NSFileTypeDirectory; break;
    case KIND_LINK: type = NSFileTypeSymbolicLink; break;
    case KIND_SOCKET: type = NSFileTypeSocket; break;
    case KIND_CHARACTERS: type = NSFileTypeCharacterSpecial; break;
    case KIND_BLOCKS: type = NSFileTypeBlockSpecial; break;
    }
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    result[NSFileType] = type;
    result[NSFileSize] = @(status->size);
    result[NSFileModificationDate] = idunn_file_date(status, MODIFIED);
    result[NSFileCreationDate] = idunn_file_date(status, CREATED);
    result[NSFilePosixPermissions] = @(status->mode & 07777);
    result[NSFileReferenceCount] = @(status->links);
    result[NSFileSystemNumber] = @(status->device);
    result[NSFileSystemFileNumber] = @(status->number);
    result[NSFileOwnerAccountID] = @(status->user);
    result[NSFileGroupOwnerAccountID] = @(status->group);
    result[NSFileImmutable] = [NSNumber numberWithBool:(status->flags & IMMUTABLE) != 0];
    result[NSFileAppendOnly] = [NSNumber numberWithBool:(status->flags & APPEND_ONLY) != 0];
    struct passwd *user = getpwuid(status->user);
    struct group *group = getgrgid(status->group);
    if (user) result[NSFileOwnerAccountName] = [NSString stringWithUTF8String:user->name];
    if (group) result[NSFileGroupOwnerAccountName] = [NSString stringWithUTF8String:group->name];
    if (kind == KIND_CHARACTERS || kind == KIND_BLOCKS) result[NSFileDeviceIdentifier] = @(status->special);
    return result;
}

@implementation NSFileManager (Attributes)
- (NSDictionary *)attributesOfItemAtPath:(NSString *)path error:(NSError **)error {
    struct status status;
    if (lstat(path.fileSystemRepresentation, &status) == 0) return idunn_attributes(&status);
    idunn_file_error(error, path, NO);
    return nil;
}
- (NSDictionary *)attributesOfFileSystemForPath:(NSString *)path error:(NSError **)error {
    struct volume volume;
    if (statfs(path.fileSystemRepresentation, &volume)) {
        idunn_file_error(error, path, NO);
        return nil;
    }
    return @{
        NSFileSystemSize : @(volume.blocks * volume.block_size),
        NSFileSystemFreeSize : @(volume.available * volume.block_size),
        NSFileSystemNodes : @(volume.files),
        NSFileSystemFreeNodes : @(volume.free_files),
        NSFileSystemNumber : @(volume.number[0]),
    };
}
// Linux cannot change when a file was created, so that date is left alone. Data protection
// is for iOS devices.
- (BOOL)setAttributes:(NSDictionary *)attributes ofItemAtPath:(NSString *)path error:(NSError **)error {
    const char *name = path.fileSystemRepresentation;
    if ([attributes[NSFileImmutable] boolValue] || [attributes[NSFileAppendOnly] boolValue]) {
        errno = NOT_SUPPORTED;
        return idunn_file_error(error, path, YES);
    }
    // A mode that forbids writing has to come last.
    NSNumber *mode = attributes[NSFilePosixPermissions];
    BOOL is_writable = mode.unsignedIntValue & 0200;
    if (mode && is_writable && chmod(name, mode.unsignedShortValue)) return idunn_file_error(error, path, YES);

    NSNumber *user = attributes[NSFileOwnerAccountID], *group = attributes[NSFileGroupOwnerAccountID];
    if (!user && attributes[NSFileOwnerAccountName]) {
        struct passwd *found = getpwnam([attributes[NSFileOwnerAccountName] UTF8String]);
        if (found) user = @(found->user);
    }
    if (!group && attributes[NSFileGroupOwnerAccountName]) {
        struct group *found = getgrnam([attributes[NSFileGroupOwnerAccountName] UTF8String]);
        if (found) group = @(found->number);
    }
    enum { AS_IT_IS = -1 };
    BOOL has_owner = user || group;
    if (has_owner && chown(name, user ? user.unsignedIntValue : (unsigned)AS_IT_IS, group ? group.unsignedIntValue : (unsigned)AS_IT_IS)) {
        return idunn_file_error(error, path, YES);
    }

    NSDate *date = attributes[NSFileModificationDate];
    double seconds = date.timeIntervalSince1970, whole = floor(seconds);
    if (date && seconds > -1e15 && seconds < 1e15) { // others are no dates, and are left out
        struct {
            long seconds;
            int microseconds;
        } time = {(long)whole, (int)((seconds - whole) * 1e6)}, times[2] = {time, time};
        if (utimes(name, times)) return idunn_file_error(error, path, YES);
    }
    if (mode && !is_writable && chmod(name, mode.unsignedShortValue)) return idunn_file_error(error, path, YES);
    return YES;
}
- (BOOL)createFileAtPath:(NSString *)path contents:(NSData *)data attributes:(NSDictionary *)attributes {
    if (!path.length) return NO;
    if (![data ? data : [NSData data] writeToFile:path options:NSDataWritingAtomic error:NULL]) return NO;
    if (attributes) [self setAttributes:attributes ofItemAtPath:path error:NULL];
    return YES;
}
@end

// ---- Copying, moving, linking and removing ----

// The delegate's methods have these words in their names.
enum operation { COPY, MOVE, LINK, REMOVE };
static NSString *const verbs[] = {@"Copy", @"Move", @"Link", @"Remove"};
static NSString *const forms[] = {@"copying", @"moving", @"linking", @"removing"};

struct job {
    __unsafe_unretained NSFileManager *manager;
    enum operation operation;
    NSError *__autoreleasing *error;
    struct status made; // the first folder that it made
    BOOL has_gaps;      // the delegate left something out
};
static struct job new_job(NSFileManager *manager, enum operation operation, NSError **error) {
    return (struct job){.manager = manager, .operation = operation, .error = error};
}

// Without `error`, asks whether to work on an item, and otherwise whether to go on.
static BOOL ask(struct job *job, NSError *error, NSString *from, NSString *to) {
    id delegate = job->manager.delegate;
    for (int i = 0; delegate && i < 2; i++) {
        NSString *kind = i ? @"Path" : @"URL"; // the one with paths only if the other is not there
        NSString *name = error ? [NSString stringWithFormat:@"fileManager:shouldProceedAfterError:%@ItemAt%@:", forms[job->operation], kind]
                               : [NSString stringWithFormat:@"fileManager:should%@ItemAt%@:", verbs[job->operation], kind];
        SEL selector = NSSelectorFromString(to ? [name stringByAppendingFormat:@"to%@:", kind] : name);
        if (![delegate respondsToSelector:selector]) continue;
        id first = i ? from : (id)[NSURL fileURLWithPath:from], second = !to ? nil : i ? to : (id)[NSURL fileURLWithPath:to];
        // An argument more than a method has does no harm.
        if (error) return ((BOOL(*)(id, SEL, id, id, id, id))objc_msgSend)(delegate, selector, job->manager, error, first, second);
        return ((BOOL(*)(id, SEL, id, id, id))objc_msgSend)(delegate, selector, job->manager, first, second);
    }
    return !error;
}
// After a mistake, with errno. Returns whether to go on.
static BOOL goes_on(struct job *job, NSString *from, NSString *to) {
    NSError *error = nil;
    idunn_file_error(&error, from, YES);
    job->has_gaps = YES;
    if (ask(job, error, from, to)) return YES;
    if (job->error) *job->error = error;
    return NO;
}

// Extended attributes that the new place cannot have are left out.
static void copy_extras(int from, int to) {
    long size = flistxattr(from, NULL, 0, 0);
    if (size <= 0) return;
    NSMutableData *names = [NSMutableData dataWithLength:(NSUInteger)size + 1]; // ends with a zero in any case
    size = flistxattr(from, names.mutableBytes, (size_t)size, 0);
    const char *name = names.bytes, *end = name + (size > 0 ? size : 0);
    for (; name < end; name += strlen(name) + 1) {
        long length = fgetxattr(from, name, NULL, 0, 0, 0);
        if (length < 0) continue;
        NSMutableData *value = [NSMutableData dataWithLength:(NSUInteger)length];
        length = fgetxattr(from, name, value.mutableBytes, (size_t)length, 0, 0);
        if (length >= 0) fsetxattr(to, name, value.bytes, (size_t)length, 0, 0);
    }
}
static BOOL copy_facts(int from, int to) {
    struct status status;
    if (fstat(from, &status)) return NO;
    copy_extras(from, to);
    unsigned short mode = status.mode & 07777;
    // Only the system's administrator can give files away. Nobody may get the rights of
    // another owner by that.
    if (fchown(to, status.user, status.group)) mode &= 01777;
    const long times[4] = {status.times[ACCESSED], status.times[ACCESSED + 1], status.times[MODIFIED], status.times[MODIFIED + 1]};
    return fchmod(to, mode) == 0 && futimens(to, times) == 0;
}
static BOOL copy_file(const char *from, const char *to) {
    int in = open(from, READ | NO_FOLLOW);
    if (in < 0) return NO;
    int out = open(to, WRITE | CREATE | EXCLUSIVE, 0600);
    BOOL is_done = NO;
    if (out >= 0) {
        enum { SIZE = 1 << 17 };
        char *bytes = idunn_allocate(SIZE);
        long size;
        while ((size = read(in, bytes, SIZE)) > 0 && idunn_write(out, bytes, (NSUInteger)size)) {}
        is_done = size == 0 && copy_facts(in, out);
        free(bytes);
    }
    int reason = errno;
    close(in);
    if (out >= 0 && close(out) && is_done) { // some file systems only say here that they are full
        reason = errno;
        is_done = NO;
    }
    if (out >= 0 && !is_done) unlink(to);
    errno = reason;
    return is_done;
}
static BOOL copy_link(const char *from, const char *to) {
    char target[4096];
    long size = readlink(from, target, sizeof target - 1);
    if (size < 0) return NO;
    target[size] = 0;
    return symlink(target, to) == 0;
}
static BOOL copy_folder_facts(const char *from, const char *to) {
    int in = open(from, READ | NO_FOLLOW), out = in < 0 ? -1 : open(to, READ | NO_FOLLOW);
    BOOL is_done = out >= 0 && copy_facts(in, out);
    int reason = errno;
    if (in >= 0) close(in);
    if (out >= 0) close(out);
    errno = reason;
    return is_done;
}
static BOOL is_same(const struct status *left, const struct status *right) { return left->device == right->device && left->number == right->number; }

// Links are copied as links, also when files are linked.
static BOOL copy_item(struct job *job, NSString *from, NSString *to) {
    const char *source = from.fileSystemRepresentation, *place = to.fileSystemRepresentation;
    struct status status;
    if (lstat(source, &status)) return goes_on(job, from, to);
    if (job->made.mode && is_same(&status, &job->made)) return YES; // a copy of a folder into itself ends here
    if (!ask(job, nil, from, to)) return job->has_gaps = YES;
    unsigned kind = status.mode & KIND_MASK;
    if (kind != KIND_DIRECTORY) {
        BOOL is_done;
        if (kind == KIND_LINK) is_done = copy_link(source, place);
        else if (job->operation == LINK) is_done = link(source, place) == 0;
        else if (kind == KIND_FILE) is_done = copy_file(source, place);
        else errno = NOT_SUPPORTED, is_done = NO;
        return is_done || goes_on(job, from, to);
    }
    NSArray *names = idunn_names_in(from);
    if (!names) return goes_on(job, from, to);
    if (mkdir(place, 0777) && !goes_on(job, from, to)) return NO;
    if (!job->made.mode) lstat(place, &job->made);
    for (NSString *name in names) {
        if (!copy_item(job, [from stringByAppendingPathComponent:name], [to stringByAppendingPathComponent:name])) return NO;
    }
    return copy_folder_facts(source, place) || goes_on(job, from, to);
}
// A folder goes with all that is in it. Links are not followed.
static BOOL remove_item(struct job *job, NSString *path) {
    const char *name = path.fileSystemRepresentation;
    struct status status;
    if (lstat(name, &status)) return goes_on(job, path, nil);
    if (!ask(job, nil, path, nil)) return YES;
    if (!is_directory(&status)) return unlink(name) == 0 || goes_on(job, path, nil);
    NSArray *names = idunn_names_in(path);
    if (!names) return goes_on(job, path, nil);
    for (NSString *child in names) {
        if (!remove_item(job, [path stringByAppendingPathComponent:child])) return NO;
    }
    return rmdir(name) == 0 || goes_on(job, path, nil);
}
static BOOL has_same_contents(const char *left, const char *right) {
    enum { SIZE = 1 << 16 };
    int files[2] = {open(left, READ | NO_FOLLOW), open(right, READ | NO_FOLLOW)};
    BOOL is_equal = files[0] >= 0 && files[1] >= 0;
    for (NSUInteger size = SIZE; is_equal && size == SIZE;) {
        NSData *parts[2] = {idunn_read(files[0], SIZE), idunn_read(files[1], SIZE)};
        is_equal = parts[0] && [parts[0] isEqualToData:parts[1]];
        size = parts[0].length;
    }
    for (int i = 0; i < 2; i++) {
        if (files[i] >= 0) close(files[i]);
    }
    return is_equal;
}

@implementation NSFileManager (Operations)
- (BOOL)copyItemAtPath:(NSString *)from toPath:(NSString *)to error:(NSError **)error {
    struct status status;
    if (lstat(from.fileSystemRepresentation, &status)) return idunn_file_error(error, from, NO);
    struct job job = new_job(self, COPY, error);
    return copy_item(&job, from, to);
}
- (BOOL)linkItemAtPath:(NSString *)from toPath:(NSString *)to error:(NSError **)error {
    struct status status;
    if (lstat(from.fileSystemRepresentation, &status)) return idunn_file_error(error, from, NO);
    struct job job = new_job(self, LINK, error);
    return copy_item(&job, from, to);
}
- (BOOL)moveItemAtPath:(NSString *)from toPath:(NSString *)to error:(NSError **)error {
    struct job job = new_job(self, MOVE, error);
    struct status status, other;
    if (lstat(from.fileSystemRepresentation, &status)) return idunn_file_error(error, from, YES);
    if (!ask(&job, nil, from, to)) return YES;
    if (lstat(to.fileSystemRepresentation, &other) == 0 && !is_same(&status, &other)) {
        errno = EXISTS;
        if (!goes_on(&job, from, to)) return NO;
    }
    if (rename(from.fileSystemRepresentation, to.fileSystemRepresentation) == 0) return YES;
    if (errno != OTHER_VOLUME) return goes_on(&job, from, to);
    // What the delegate left out would be lost with the source.
    struct job copy = new_job(self, COPY, error), removal = new_job(self, REMOVE, error);
    return copy_item(&copy, from, to) && (copy.has_gaps || remove_item(&removal, from));
}
- (BOOL)removeItemAtPath:(NSString *)path error:(NSError **)error {
    struct job job = new_job(self, REMOVE, error);
    return remove_item(&job, path);
}
- (BOOL)createSymbolicLinkAtPath:(NSString *)path withDestinationPath:(NSString *)target error:(NSError **)error {
    return symlink(target.fileSystemRepresentation, path.fileSystemRepresentation) == 0 || idunn_file_error(error, path, YES);
}
- (NSString *)destinationOfSymbolicLinkAtPath:(NSString *)path error:(NSError **)error {
    char target[4096];
    long size = readlink(path.fileSystemRepresentation, target, sizeof target);
    if (size >= 0) return [self stringWithFileSystemRepresentation:target length:(NSUInteger)size];
    idunn_file_error(error, path, NO);
    return nil;
}
- (BOOL)contentsEqualAtPath:(NSString *)left andPath:(NSString *)right {
    struct status one, other;
    if (lstat(left.fileSystemRepresentation, &one) || lstat(right.fileSystemRepresentation, &other)) return NO;
    if (is_same(&one, &other)) return YES;
    unsigned kind = one.mode & KIND_MASK;
    if (kind != (other.mode & KIND_MASK)) return NO;
    if (kind == KIND_FILE) return one.size == other.size && has_same_contents(left.fileSystemRepresentation, right.fileSystemRepresentation);
    if (kind == KIND_LINK) {
        NSString *target = [self destinationOfSymbolicLinkAtPath:left error:NULL];
        return target && [target isEqualToString:[self destinationOfSymbolicLinkAtPath:right error:NULL]];
    }
    if (kind != KIND_DIRECTORY) return one.special == other.special;
    NSArray *names = idunn_names_in(left), *others = idunn_names_in(right);
    if (!names || !others || ![[NSSet setWithArray:names] isEqualToSet:[NSSet setWithArray:others]]) return NO;
    for (NSString *name in names) {
        if (![self contentsEqualAtPath:[left stringByAppendingPathComponent:name] andPath:[right stringByAppendingPathComponent:name]]) return NO;
    }
    return YES;
}

// The same with URLs, which have to be of files.
static BOOL refuse(NSURL *url, NSInteger code, NSError **error) {
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:url ? @{NSURLErrorKey : url} : nil];
    return NO;
}
#define WITH_URLS(method, toURL, toPath)                                                                               \
    -(BOOL)method##AtURL : (NSURL *)from toURL : (NSURL *)to error : (NSError **)error {                               \
        if (!from.isFileURL) return refuse(from, NSFileReadUnsupportedSchemeError, error);                             \
        if (!to.isFileURL) return refuse(to, NSFileWriteUnsupportedSchemeError, error);                                \
        return [self method##AtPath:from.path toPath:to.path error:error];                                              \
    }
WITH_URLS(copyItem, toURL, toPath)
WITH_URLS(moveItem, toURL, toPath)
WITH_URLS(linkItem, toURL, toPath)
WITH_URLS(createSymbolicLink, withDestinationURL, withDestinationPath)
#undef WITH_URLS
- (BOOL)removeItemAtURL:(NSURL *)url error:(NSError **)error {
    if (!url.isFileURL) return refuse(url, NSFileWriteUnsupportedSchemeError, error);
    return [self removeItemAtPath:url.path error:error];
}
@end
