// NSError and NSException.
#include "Foundation.h"

NSString *const NSCocoaErrorDomain = @"NSCocoaErrorDomain";
NSString *const NSPOSIXErrorDomain = @"NSPOSIXErrorDomain";
NSString *const NSOSStatusErrorDomain = @"NSOSStatusErrorDomain";
NSString *const NSLocalizedDescriptionKey = @"NSLocalizedDescription";
NSString *const NSFilePathErrorKey = @"NSFilePath";
NSString *const NSUnderlyingErrorKey = @"NSUnderlyingError";
NSString *const NSURLErrorKey = @"NSURL";
NSString *const NSLocalizedFailureReasonErrorKey = @"NSLocalizedFailureReason";
NSString *const NSLocalizedRecoverySuggestionErrorKey = @"NSLocalizedRecoverySuggestion";
NSString *const NSLocalizedRecoveryOptionsErrorKey = @"NSLocalizedRecoveryOptions";
NSString *const NSRecoveryAttempterErrorKey = @"NSRecoveryAttempter";
NSString *const NSHelpAnchorErrorKey = @"NSHelpAnchor";
NSString *const NSStringEncodingErrorKey = @"NSStringEncodingErrorKey";
NSString *const NSDebugDescriptionErrorKey = @"NSDebugDescription";
// For the network, which Idunn does not have yet.
EXPORT NSString *const NSMachErrorDomain = @"NSMachErrorDomain";
EXPORT NSString *const NSURLErrorDomain = @"NSURLErrorDomain";
EXPORT NSString *const NSURLErrorFailingURLErrorKey = @"NSErrorFailingURLKey";
EXPORT NSString *const NSURLErrorFailingURLStringErrorKey = @"NSErrorFailingURLStringKey";
EXPORT NSString *const NSURLErrorFailingURLPeerTrustErrorKey = @"NSURLErrorFailingURLPeerTrustErrorKey";
EXPORT NSString *const NSURLErrorBackgroundTaskCancelledReasonKey = @"NSURLErrorBackgroundTaskCancelledReasonKey";
EXPORT NSString *const NSURLErrorNetworkUnavailableReasonKey = @"NSURLErrorNetworkUnavailableReasonKey";
NSString *const NSRangeException = @"NSRangeException";
NSString *const NSInvalidArgumentException = @"NSInvalidArgumentException";
NSString *const NSGenericException = @"NSGenericException";
NSString *const NSObjectNotAvailableException = @"NSObjectNotAvailableException";
NSString *const NSDestinationInvalidException = @"NSDestinationInvalidException";
NSString *const NSInternalInconsistencyException = @"NSInternalInconsistencyException";
NSString *const NSFileHandleOperationException = @"NSFileHandleOperationException";

@implementation NSError
+ (instancetype)errorWithDomain:(NSString *)domain code:(NSInteger)code userInfo:(NSDictionary *)info {
    return [[self alloc] initWithDomain:domain code:code userInfo:info];
}
- (instancetype)initWithDomain:(NSString *)domain code:(NSInteger)code userInfo:(NSDictionary *)info {
    if (!(self = [super init])) return nil;
    _domain = [domain copy];
    _code = code;
    _userInfo = info ? [info copy] : @{};
    return self;
}
- (id)copyWithZone:(void *)zone {
    return self;
}

// The sentences of macOS for files that cannot be read or written.
static NSString *file_sentence(NSInteger code, NSString *name) {
    switch (code) {
    case NSFileReadNoSuchFileError:
        return [NSString stringWithFormat:@"The file “%@” couldn’t be opened because there is no such file.", name];
    case NSFileReadNoPermissionError:
        return [NSString stringWithFormat:@"The file “%@” couldn’t be opened because you don’t have permission to view it.", name];
    case NSFileReadUnknownError:
        return [NSString stringWithFormat:@"The file “%@” couldn’t be opened.", name];
    case NSFileNoSuchFileError: return [NSString stringWithFormat:@"The file “%@” doesn’t exist.", name];
    case NSFileWriteNoPermissionError:
        return [NSString stringWithFormat:@"You don’t have permission to save the file “%@”.", name];
    case NSFileWriteFileExistsError:
        return [NSString stringWithFormat:@"The file “%@” couldn’t be saved because a file with the same name already exists.", name];
    case NSFileWriteOutOfSpaceError:
        return [NSString stringWithFormat:@"The file “%@” couldn’t be saved because there isn’t enough space.", name];
    case NSFileWriteUnknownError: return [NSString stringWithFormat:@"The file “%@” couldn’t be saved.", name];
    }
    return nil;
}

typedef id (^provider_t)(NSError *error, NSString *key);
static NSMutableDictionary *providers;
+ (void)setUserInfoValueProviderForDomain:(NSString *)domain provider:(provider_t)provider {
    @synchronized([NSError class]) {
        if (!providers) providers = [NSMutableDictionary new];
        if (provider) providers[domain] = [provider copy];
        else [providers removeObjectForKey:domain];
    }
}
+ (provider_t)userInfoValueProviderForDomain:(NSString *)domain {
    @synchronized([NSError class]) {
        return providers[domain];
    }
}
- (id)valueForInfo:(NSString *)key {
    id value = self.userInfo[key];
    if (value) return value;
    provider_t provider = [NSError userInfoValueProviderForDomain:self.domain];
    return provider ? provider(self, key) : nil;
}
- (NSString *)localizedFailureReason {
    return [self valueForInfo:NSLocalizedFailureReasonErrorKey];
}
- (NSString *)localizedRecoverySuggestion {
    return [self valueForInfo:NSLocalizedRecoverySuggestionErrorKey];
}
- (NSArray *)localizedRecoveryOptions {
    return [self valueForInfo:NSLocalizedRecoveryOptionsErrorKey];
}
- (id)recoveryAttempter {
    return [self valueForInfo:NSRecoveryAttempterErrorKey];
}
- (NSString *)helpAnchor {
    return [self valueForInfo:NSHelpAnchorErrorKey];
}
- (BOOL)isEqual:(id)object {
    if (object == self) return YES;
    if (![object isKindOfClass:[NSError class]]) return NO;
    NSError *other = object;
    return self.code == other.code && [self.domain isEqual:other.domain] && [self.userInfo isEqual:other.userInfo];
}
- (NSUInteger)hash {
    return self.domain.hash ^ (NSUInteger)self.code;
}
- (NSString *)localizedDescription {
    NSString *text = [self valueForInfo:NSLocalizedDescriptionKey];
    if (text) return text;
    NSString *path = _userInfo[NSFilePathErrorKey];
    if (path && [_domain isEqualToString:NSCocoaErrorDomain]) text = file_sentence(_code, path.lastPathComponent);
    if (text) return text;
    text = [NSString stringWithFormat:@"The operation couldn’t be completed. (%@ error %ld.)", _domain, _code];
    if (![_domain isEqualToString:NSPOSIXErrorDomain]) return text;
    return [NSString stringWithFormat:@"The operation couldn’t be completed. %s", strerror((int)_code)];
}
- (NSString *)description {
    return [NSString stringWithFormat:@"Error Domain=%@ Code=%ld \"%@\" UserInfo=%@", _domain, _code,
                                      self.localizedDescription, _userInfo];
}
@end

BOOL idunn_file_error(NSError **place, NSString *path, BOOL writing) {
    int reason = errno;
    if (!place) return NO;
    enum { NONE = 1, NO_ENTRY = 2, NO_ACCESS = 13, EXISTS = 17, FULL = 28, READ_ONLY = 30 };
    NSInteger code = writing ? NSFileWriteUnknownError : NSFileReadUnknownError;
    switch (reason) {
    case NO_ENTRY: code = writing ? NSFileNoSuchFileError : NSFileReadNoSuchFileError; break;
    case NONE:
    case NO_ACCESS:
    case READ_ONLY: code = writing ? NSFileWriteNoPermissionError : NSFileReadNoPermissionError; break;
    case EXISTS: code = NSFileWriteFileExistsError; break;
    case FULL: code = NSFileWriteOutOfSpaceError; break;
    }
    NSError *cause = [NSError errorWithDomain:NSPOSIXErrorDomain code:reason userInfo:nil];
    NSDictionary *info = @{NSFilePathErrorKey : path ? path : @"", NSUnderlyingErrorKey : cause};
    *place = [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:info];
    return NO;
}

@implementation NSException
+ (NSException *)exceptionWithName:(NSString *)name reason:(NSString *)reason userInfo:(NSDictionary *)info {
    return [[self alloc] initWithName:name reason:reason userInfo:info];
}
- (instancetype)initWithName:(NSString *)name reason:(NSString *)reason userInfo:(NSDictionary *)info {
    if (!(self = [super init])) return nil;
    _name = [name copy];
    _reason = [reason copy];
    _userInfo = [info copy];
    return self;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
- (void)raise {
    @throw self;
}
+ (void)raise:(NSString *)name format:(NSString *)format, ... {
    va_list arguments;
    va_start(arguments, format);
    NSString *reason = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    @throw [self exceptionWithName:name reason:reason userInfo:nil];
}
- (NSString *)description {
    return _reason ? _reason : _name;
}
@end

void idunn_out_of_range(id object, SEL method, NSUInteger index, NSUInteger count) {
    NSString *reason = [NSString stringWithFormat:@"-[%s %s]: index %lu is beyond the end at %lu",
                                                  class_getName(object_getClass(object)),
                                                  sel_getName(method), index, count];
    @throw [NSException exceptionWithName:NSRangeException reason:reason userInfo:nil];
}
