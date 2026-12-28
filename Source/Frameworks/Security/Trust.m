// Certificates, policies and trust. The host's OpenSSL checks them against the roots that this computer
// trusts (Source/HostCertificates.rs). Errors and what happens without a check are from SecTrust.c,
// SecCertificate.c and SecPolicy.c in Apple's Security, and numbers from SecBase.h, SecTrust.h and
// SecPolicy.h.
#include "../Foundation/Foundation.h"

double floor(double value);
void dispatch_async(id queue, void (^block)(void));

enum { errSecSuccess = 0, errSecParam = -50, errSecInternal = -26276 };
enum { RESULT_INVALID = 0, RESULT_PROCEED = 1, RESULT_UNSPECIFIED = 4, RESULT_OTHER_ERROR = 7 };
enum { REVOCATION_REQUIRES_RESPONSE = 1 << 3 };

// What the host knows of a policy.
enum { BASIC, SSL_SERVER, SSL_CLIENT, NEEDS_REVOCATION };
enum { ANCHORS_ONLY = 1 };
#define NO_NAME 0xffffffffu

@interface IdunnCertificate : NSObject {
@public
    NSData *bytes;
    NSString *summary;
}
@end
@implementation IdunnCertificate
- (BOOL)isEqual:(id)other {
    return [other isKindOfClass:[IdunnCertificate class]] && [bytes isEqual:((IdunnCertificate *)other)->bytes];
}
- (NSUInteger)hash {
    return bytes.hash;
}
@end

@interface IdunnPolicy : NSObject {
@public
    uint32_t kind;
    NSString *name;
}
@end
@implementation IdunnPolicy
@end

@interface IdunnTrust : NSObject {
@public
    NSArray *certificates, *policies, *anchors, *chain;
    BOOL anchorsOnly, fetchAllowed;
    NSDate *date;
    uint32_t result;
    int status;
    uint32_t place; // of the certificate with the problem
}
@end
@implementation IdunnTrust
@end

// Ask the host. The answer is nil if it has none.
static NSData *ask(uint64_t operation, NSData *question) {
    for (size_t room = 1 << 14;;) {
        NSMutableData *answer = [NSMutableData dataWithLength:room];
        register uint64_t x0 __asm__("x0") = (uint64_t)question.bytes;
        register uint64_t x1 __asm__("x1") = question.length;
        register uint64_t x2 __asm__("x2") = (uint64_t)answer.mutableBytes;
        register uint64_t x3 __asm__("x3") = room;
        register uint64_t x16 __asm__("x16") = operation;
        __asm__ volatile("svc #0x58" : "+r"(x0), "+r"(x1) : "r"(x2), "r"(x3), "r"(x16) : "memory", "cc");
        size_t length = x0;
        if (!x1) return nil;
        if (length <= room) return [answer subdataWithRange:NSMakeRange(0, length)];
        room = length;
    }
}

// The objects if all are of the class, from one of them or a list with at least one.
static NSArray *list_of(Class class, id objects) {
    if ([objects isKindOfClass:class]) return @[ objects ];
    if (![objects isKindOfClass:[NSArray class]] || ![objects count]) return nil;
    for (id object in objects)
        if (![object isKindOfClass:class]) return nil;
    return [objects copy];
}

// ---- Certificates ----

EXPORT NSUInteger SecCertificateGetTypeID(void) { return (NSUInteger)(__bridge void *)[IdunnCertificate class]; }

static IdunnCertificate *certificate_from(NSData *data) {
    NSData *summary = data.length ? ask(0, data) : nil;
    if (!summary) return nil;
    IdunnCertificate *certificate = [IdunnCertificate new];
    certificate->bytes = [data copy];
    certificate->summary = summary.length ? [[NSString alloc] initWithData:summary encoding:NSUTF8StringEncoding] : nil;
    return certificate;
}
EXPORT const void *SecCertificateCreateWithData(const void *allocator, NSData *data) {
    (void)allocator;
    return (__bridge_retained const void *)certificate_from(data);
}
EXPORT const void *SecCertificateCopyData(IdunnCertificate *certificate) {
    return certificate ? (__bridge_retained const void *)certificate->bytes : NULL;
}
EXPORT const void *SecCertificateCopySubjectSummary(IdunnCertificate *certificate) {
    return certificate ? (__bridge_retained const void *)certificate->summary : NULL;
}

// ---- Policies ----

EXPORT NSUInteger SecPolicyGetTypeID(void) { return (NSUInteger)(__bridge void *)[IdunnPolicy class]; }

static IdunnPolicy *policy(uint32_t kind, NSString *name) {
    IdunnPolicy *policy = [IdunnPolicy new];
    policy->kind = kind;
    policy->name = [name copy];
    return policy;
}
EXPORT const void *SecPolicyCreateBasicX509(void) { return (__bridge_retained const void *)policy(BASIC, nil); }
EXPORT const void *SecPolicyCreateSSL(unsigned char server, NSString *name) {
    return (__bridge_retained const void *)policy(server ? SSL_SERVER : SSL_CLIENT, name);
}
// Whether a certificate was revoked is not known here. That only matters to a program that insists on an answer.
EXPORT const void *SecPolicyCreateRevocation(unsigned long flags) {
    if (!flags) return NULL;
    BOOL insists = (flags & REVOCATION_REQUIRES_RESPONSE) != 0;
    return (__bridge_retained const void *)policy(insists ? NEEDS_REVOCATION : BASIC, nil);
}

// ---- Trust ----

EXPORT NSUInteger SecTrustGetTypeID(void) { return (NSUInteger)(__bridge void *)[IdunnTrust class]; }

EXPORT int SecTrustCreateWithCertificates(id certificates, id policies, const void **result) {
    NSArray *chain = list_of([IdunnCertificate class], certificates);
    NSArray *rules = policies ? list_of([IdunnPolicy class], policies) : @[ policy(BASIC, nil) ];
    if (!chain || !rules || !result) return errSecParam;
    IdunnTrust *trust = [IdunnTrust new];
    trust->certificates = chain;
    trust->policies = rules;
    trust->fetchAllowed = YES;
    *result = (__bridge_retained const void *)trust;
    return errSecSuccess;
}

static void add_number(NSMutableData *data, uint32_t number) { [data appendBytes:&number length:sizeof number]; }
static void add_part(NSMutableData *data, NSData *part) {
    add_number(data, (uint32_t)part.length);
    [data appendData:part];
}

// What `question` in HostCertificates.rs reads.
static NSData *question_of(IdunnTrust *trust) {
    NSMutableData *data = [NSMutableData data];
    int64_t time = (int64_t)floor((trust->date ? trust->date : [NSDate date]).timeIntervalSince1970);
    [data appendBytes:&time length:sizeof time];
    add_number(data, trust->anchorsOnly ? ANCHORS_ONLY : 0);
    add_number(data, (uint32_t)trust->policies.count);
    add_number(data, (uint32_t)trust->certificates.count);
    add_number(data, (uint32_t)trust->anchors.count);
    for (IdunnPolicy *policy in trust->policies) {
        add_number(data, policy->kind);
        NSData *name = [policy->name dataUsingEncoding:NSUTF8StringEncoding];
        if (name) add_part(data, name);
        // A name that cannot be written fits no certificate, like an empty one.
        else add_number(data, policy->name ? 0 : NO_NAME);
    }
    for (IdunnCertificate *certificate in trust->certificates) add_part(data, certificate->bytes);
    for (IdunnCertificate *certificate in trust->anchors) add_part(data, certificate->bytes);
    return data;
}

// Check the certificates if nothing did since the last change. The caller has the lock.
static void evaluate(IdunnTrust *trust) {
    if (trust->result != RESULT_INVALID) return;
    trust->result = RESULT_OTHER_ERROR;
    trust->status = errSecInternal;
    trust->place = 0;
    trust->chain = @[ trust->certificates[0] ];
    NSData *answer = ask(1, question_of(trust));
    struct { uint32_t result; int status; uint32_t place, count; } head;
    if (answer.length < sizeof head) return;
    memcpy(&head, answer.bytes, sizeof head);
    NSMutableArray *chain = [NSMutableArray array];
    for (NSUInteger at = sizeof head; chain.count < head.count;) {
        uint32_t length;
        memcpy(&length, (const char *)answer.bytes + at, sizeof length);
        NSData *bytes = [answer subdataWithRange:NSMakeRange(at + sizeof length, length)];
        at += sizeof length + length;
        // A program can compare them with those that it gave.
        IdunnCertificate *found = nil;
        for (IdunnCertificate *known in [trust->certificates arrayByAddingObjectsFromArray:trust->anchors])
            if ([known->bytes isEqual:bytes]) found = known;
        if (!found) found = certificate_from(bytes);
        if (!found) return;
        [chain addObject:found];
    }
    trust->chain = chain;
    trust->status = head.status;
    trust->place = head.place;
    trust->result = head.result;
}

static BOOL is_trusted(uint32_t result) { return result == RESULT_PROCEED || result == RESULT_UNSPECIFIED; }

static NSString *reason(int status) {
    switch (status) {
    case -25318: return @"its issuer was not found";
    case -67602: return @"it is for another computer";
    case -67609: return @"it is not for this use";
    case -67635: return @"nobody said whether it was revoked";
    case -67735: return @"its key is too short";
    case -67815: return @"its signature is too weak";
    case -67818: return @"it is not valid at this time";
    case -67843: return @"its root is not trusted";
    case -67901: return @"it is valid for too long";
    }
    return @"it breaks the rules for certificates";
}

static NSError *error_of(IdunnTrust *trust) {
    if (is_trusted(trust->result)) return nil;
    IdunnCertificate *certificate = trust->place < trust->chain.count ? trust->chain[trust->place] : trust->chain[0];
    NSString *name = certificate->summary ? certificate->summary : @"";
    NSString *text = [NSString stringWithFormat:@"The certificate “%@” is not trusted: %@.", name, reason(trust->status)];
    NSDictionary *info = @{NSLocalizedDescriptionKey : text};
    NSError *cause = [NSError errorWithDomain:NSOSStatusErrorDomain code:trust->status userInfo:info];
    info = @{NSLocalizedDescriptionKey : text, NSUnderlyingErrorKey : cause};
    return [NSError errorWithDomain:NSOSStatusErrorDomain code:trust->status userInfo:info];
}

EXPORT BOOL SecTrustEvaluateWithError(IdunnTrust *trust, const void **error) {
    if (error) *error = NULL;
    NSError *problem;
    if (!trust) problem = [NSError errorWithDomain:NSOSStatusErrorDomain code:errSecParam userInfo:nil];
    else @synchronized(trust) {
        evaluate(trust);
        problem = error_of(trust);
    }
    if (problem && error) *error = (__bridge_retained const void *)problem;
    return !problem;
}
EXPORT int SecTrustGetTrustResult(IdunnTrust *trust, uint32_t *result) {
    if (!trust || !result) return errSecParam;
    @synchronized(trust) {
        evaluate(trust);
        *result = trust->result;
    }
    return errSecSuccess;
}
EXPORT int SecTrustEvaluate(IdunnTrust *trust, uint32_t *result) {
    uint32_t unused;
    if (result) *result = RESULT_INVALID;
    return SecTrustGetTrustResult(trust, result ? result : &unused);
}
EXPORT int SecTrustEvaluateAsyncWithError(IdunnTrust *trust, id queue,
                                          void (^callback)(IdunnTrust *trust, BOOL trusted, NSError *error)) {
    if (!trust || !queue || !callback) return errSecParam;
    dispatch_async(queue, ^{
        const void *error;
        BOOL trusted = SecTrustEvaluateWithError(trust, &error);
        callback(trust, trusted, (__bridge_transfer NSError *)error);
    });
    return errSecSuccess;
}

EXPORT NSInteger SecTrustGetCertificateCount(IdunnTrust *trust) {
    if (!trust) return 0;
    @synchronized(trust) {
        evaluate(trust);
        return (NSInteger)trust->chain.count;
    }
}
// The trust keeps the certificate.
EXPORT const void *SecTrustGetCertificateAtIndex(IdunnTrust *trust, NSInteger index) {
    if (!trust) return NULL;
    @synchronized(trust) {
        if (index == 0) return (__bridge const void *)trust->certificates[0];
        evaluate(trust);
        if (index < 0 || index >= (NSInteger)trust->chain.count) return NULL;
        return (__bridge const void *)trust->chain[(NSUInteger)index];
    }
}
EXPORT const void *SecTrustCopyCertificateChain(IdunnTrust *trust) {
    if (!trust) return NULL;
    @synchronized(trust) {
        evaluate(trust);
        return (__bridge_retained const void *)trust->chain;
    }
}

EXPORT int SecTrustSetPolicies(IdunnTrust *trust, id policies) {
    NSArray *rules = list_of([IdunnPolicy class], policies);
    if (!trust || !rules) return errSecParam;
    @synchronized(trust) {
        trust->policies = rules;
        trust->result = RESULT_INVALID;
    }
    return errSecSuccess;
}
// Without a list, the roots of this computer count again. With one, only the list does.
EXPORT int SecTrustSetAnchorCertificates(IdunnTrust *trust, NSArray *anchors) {
    if (!trust || (anchors && ![anchors isKindOfClass:[NSArray class]])) return errSecParam;
    NSArray *list = anchors.count ? list_of([IdunnCertificate class], anchors) : @[];
    if (!list) return errSecParam;
    @synchronized(trust) {
        trust->anchors = list;
        trust->anchorsOnly = anchors != nil;
        trust->result = RESULT_INVALID;
    }
    return errSecSuccess;
}
EXPORT int SecTrustSetAnchorCertificatesOnly(IdunnTrust *trust, unsigned char only) {
    if (!trust) return errSecParam;
    @synchronized(trust) {
        trust->anchorsOnly = only != 0;
        trust->result = RESULT_INVALID;
    }
    return errSecSuccess;
}
EXPORT int SecTrustSetVerifyDate(IdunnTrust *trust, NSDate *date) {
    if (!trust || !date) return errSecParam;
    @synchronized(trust) {
        trust->date = date;
        trust->result = RESULT_INVALID;
    }
    return errSecSuccess;
}
// Missing issuers are never fetched, so this only remembers what the program wants.
EXPORT int SecTrustSetNetworkFetchAllowed(IdunnTrust *trust, unsigned char allowed) {
    if (!trust) return errSecParam;
    trust->fetchAllowed = allowed != 0;
    return errSecSuccess;
}
EXPORT int SecTrustGetNetworkFetchAllowed(IdunnTrust *trust, unsigned char *allowed) {
    if (!trust || !allowed) return errSecParam;
    *allowed = trust->fetchAllowed;
    return errSecSuccess;
}
