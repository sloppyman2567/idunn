// Program for Tests/Trust.rs, which makes the certificates. Results and numbers of errors are from SecTrust.h,
// SecBase.h and SecPolicyChecks.list in Apple's Security. It returns 42, or the line of the check that failed.
#import "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *format, ...);
id dispatch_queue_create(const char *name, id attributes);
id dispatch_semaphore_create(long value);
long dispatch_semaphore_wait(id semaphore, unsigned long long time), dispatch_semaphore_signal(id semaphore);
void CFRelease(const void *object);
NSUInteger CFGetTypeID(const void *object), SecCertificateGetTypeID(void), SecPolicyGetTypeID(void), SecTrustGetTypeID(void);
const void *SecCertificateCreateWithData(const void *allocator, NSData *data);
id SecCertificateCopyData(const void *certificate) __attribute__((ns_returns_retained));
id SecCertificateCopySubjectSummary(const void *certificate) __attribute__((ns_returns_retained));
const void *SecPolicyCreateBasicX509(void), *SecPolicyCreateSSL(unsigned char server, NSString *name);
const void *SecPolicyCreateRevocation(unsigned long flags);
int SecTrustCreateWithCertificates(const void *certificates, const void *policies, const void **trust);
int SecTrustEvaluate(const void *trust, unsigned *result), SecTrustGetTrustResult(const void *trust, unsigned *result);
BOOL SecTrustEvaluateWithError(const void *trust, const void **error);
int SecTrustEvaluateAsyncWithError(const void *trust, id queue, void (^callback)(const void *, BOOL, NSError *));
NSInteger SecTrustGetCertificateCount(const void *trust);
const void *SecTrustGetCertificateAtIndex(const void *trust, NSInteger index);
id SecTrustCopyCertificateChain(const void *trust) __attribute__((ns_returns_retained));
int SecTrustSetPolicies(const void *trust, const void *policies), SecTrustSetVerifyDate(const void *trust, NSDate *date);
int SecTrustSetAnchorCertificates(const void *trust, NSArray *anchors);
int SecTrustSetAnchorCertificatesOnly(const void *trust, unsigned char only);

#define CHECK(...)                                                                                 \
    if (!(__VA_ARGS__)) return __LINE__
#define LIST(array) ((__bridge const void *)(array))

static NSString *folder;
static id certificate(NSString *name) {
    NSString *file = [NSString stringWithFormat:@"%@/%@.der", folder, name];
    return (__bridge_transfer id)SecCertificateCreateWithData(0, [NSData dataWithContentsOfFile:file]);
}
static NSArray *certificates(NSString *names) {
    NSMutableArray *list = [NSMutableArray array];
    for (NSString *name in [names componentsSeparatedByString:@" "]) [list addObject:certificate(name)];
    return list;
}

enum { BASIC, SERVER, CLIENT, REVOCATION, INSISTS };
enum { TRUSTED = 4, REFUSED = 5, FATAL = 6 };
static id policy(int kind, NSString *host) {
    if (kind == BASIC) return (__bridge_transfer id)SecPolicyCreateBasicX509();
    if (kind >= REVOCATION) return (__bridge_transfer id)SecPolicyCreateRevocation(kind == INSISTS ? 3 | 8 : 3);
    return (__bridge_transfer id)SecPolicyCreateSSL(kind == SERVER, host);
}

// The first certificate is the one to check. The anchor is `root`, and years are from now.
static const struct {
    const char *names, *host;
    int kind, years;
    unsigned result;
    int status, count;
} cases[] = {
    {"good middle root", "www.example.test", SERVER, 0, TRUSTED, 0, 3},
    {"good middle", "WWW.example.test.", SERVER, 0, TRUSTED, 0, 3},
    {"good root middle", 0, SERVER, 0, TRUSTED, 0, 3},
    {"good middle", 0, BASIC, 0, TRUSTED, 0, 3},
    {"good middle", 0, REVOCATION, 0, TRUSTED, 0, 3},
    {"root", 0, BASIC, 0, TRUSTED, 0, 1},
    // Names
    {"good middle", "example.test", SERVER, 0, REFUSED, -67602, 3},
    {"good middle", "www.example.test.evil.test", SERVER, 0, REFUSED, -67602, 3},
    {"good middle", ".example.test", SERVER, 0, REFUSED, -67602, 3},
    {"good middle", "", SERVER, 0, REFUSED, -67602, 3},
    {"good middle", "a.wild.test", SERVER, 0, TRUSTED, 0, 3},
    {"good middle", "wild.test", SERVER, 0, REFUSED, -67602, 3},
    {"good middle", "a.b.wild.test", SERVER, 0, REFUSED, -67602, 3},
    {"good middle", "foobar.part.test", SERVER, 0, REFUSED, -67602, 3},
    {"good middle", "192.0.2.7", SERVER, 0, TRUSTED, 0, 3},
    {"good middle", "192.0.2.8", SERVER, 0, REFUSED, -67602, 3},
    {"good middle", "2001:DB8:0::7", SERVER, 0, TRUSTED, 0, 3},
    {"common middle", "common.test", SERVER, 0, REFUSED, -67602, 3}, // only its common name fits
    // Time
    {"good middle", "www.example.test", SERVER, 5, REFUSED, -67818, 3},
    {"good middle", "www.example.test", SERVER, -5, REFUSED, -67818, 3},
    {"good middle", "other.test", SERVER, 5, REFUSED, -67602, 3}, // the name counts more
    {"long middle", "www.example.test", SERVER, 0, REFUSED, -67901, 3},
    {"long middle", 0, BASIC, 0, TRUSTED, 0, 3},
    // Who signed it
    {"good", "www.example.test", SERVER, 0, REFUSED, -25318, 1},
    {"own", "www.example.test", SERVER, 0, REFUSED, -67843, 1},
    {"forged middle", "www.example.test", SERVER, 0, REFUSED, -67843, 3},
    {"bynobody good middle", "www.example.test", SERVER, 0, REFUSED, -67605, 4},
    // What it is for, and how strong it is
    {"client middle", 0, CLIENT, 0, TRUSTED, 0, 3},
    {"client middle", "www.example.test", SERVER, 0, REFUSED, -67609, 3},
    {"short middle", "www.example.test", SERVER, 0, REFUSED, -67735, 3},
    {"short middle", 0, BASIC, 0, TRUSTED, 0, 3},
    {"tiny middle", 0, BASIC, 0, FATAL, -67735, 3},
    {"sha1 middle", "www.example.test", SERVER, 0, REFUSED, -67815, 3},
    {"good middle", 0, INSISTS, 0, REFUSED, -67635, 3},
};

static int run(void) {
    NSArray *root = certificates(@"root");
    for (unsigned i = 0; i < sizeof cases / sizeof *cases; i++) {
        NSArray *list = certificates([NSString stringWithUTF8String:cases[i].names]);
        NSString *host = cases[i].host ? [NSString stringWithUTF8String:cases[i].host] : nil;
        const void *trust, *error;
        unsigned result = 99;
        CHECK(!SecTrustCreateWithCertificates(LIST(list), LIST(policy(cases[i].kind, host)), &trust));
        CHECK(!SecTrustSetAnchorCertificates(trust, root));
        if (cases[i].years)
            CHECK(!SecTrustSetVerifyDate(trust, [NSDate dateWithTimeIntervalSinceNow:cases[i].years * 365.0 * 86400]));
        BOOL trusted = SecTrustEvaluateWithError(trust, &error);
        NSError *problem = (__bridge_transfer NSError *)error;
        int count = (int)SecTrustGetCertificateCount(trust);
        CHECK(!SecTrustGetTrustResult(trust, &result));
        if (result != cases[i].result || trusted != (result == TRUSTED) || problem.code != cases[i].status ||
            (problem != nil) == trusted || count != cases[i].count) {
            printf("%s, %s: result %u, status %d, %d certificates\n", cases[i].names, cases[i].host, result,
                   (int)problem.code, count);
            return __LINE__;
        }
        CHECK(trusted || ([problem.domain isEqual:NSOSStatusErrorDomain] && problem.localizedDescription.length));
        CFRelease(trust);
    }

    // Objects and wrong arguments
    NSArray *list = certificates(@"good middle");
    const void *good = LIST(list[0]), *trust = 0, *error;
    unsigned result;
    CHECK([SecCertificateCopySubjectSummary(good) isEqual:@"Good Ünit"]);
    CHECK([SecCertificateCopyData(good) isEqual:[NSData dataWithContentsOfFile:[folder stringByAppendingString:@"/good.der"]]]);
    // The program can reuse the memory that a certificate was made from.
    NSMutableData *room = [SecCertificateCopyData(good) mutableCopy];
    NSData *lent = [[NSData alloc] initWithBytesNoCopy:room.mutableBytes length:room.length freeWhenDone:NO];
    id made = (__bridge_transfer id)SecCertificateCreateWithData(0, lent);
    memset(room.mutableBytes, 0, room.length);
    CHECK([made isEqual:list[0]]);
    CHECK([certificate(@"good") isEqual:list[0]] && ![list[0] isEqual:list[1]]);
    CHECK(CFGetTypeID(good) == SecCertificateGetTypeID() && SecCertificateGetTypeID() != SecPolicyGetTypeID());
    CHECK(!SecCertificateCreateWithData(0, nil) && !SecCertificateCreateWithData(0, [NSData data]));
    CHECK(!SecCertificateCreateWithData(0, [@"no certificate" dataUsingEncoding:NSUTF8StringEncoding]));
    CHECK(!SecPolicyCreateRevocation(0));
    CHECK(SecTrustCreateWithCertificates(LIST(@[]), 0, &trust) == -50);
    CHECK(SecTrustCreateWithCertificates(LIST(@[ @"text" ]), 0, &trust) == -50);
    CHECK(SecTrustCreateWithCertificates(good, LIST(@[]), &trust) == -50);
    CHECK(!SecTrustEvaluateWithError(0, &error) && ((__bridge_transfer NSError *)error).code == -50);
    CHECK(SecTrustEvaluate(0, &result) == -50 && result == 0);

    // All policies count.
    NSArray *both = @[ policy(BASIC, nil), policy(SERVER, @"other.test") ];
    CHECK(!SecTrustCreateWithCertificates(LIST(list), LIST(both), &trust) && CFGetTypeID(trust) == SecTrustGetTypeID());
    CHECK(!SecTrustSetAnchorCertificates(trust, root) && !SecTrustEvaluateWithError(trust, 0));
    // Each change makes it check again.
    CHECK(!SecTrustSetPolicies(trust, LIST(policy(SERVER, @"www.example.test"))));
    CHECK(!SecTrustEvaluate(trust, &result) && result == TRUSTED);
    CHECK(SecTrustGetCertificateAtIndex(trust, 0) == good && SecTrustGetCertificateAtIndex(trust, 1) == LIST(list[1]));
    CHECK(SecTrustGetCertificateAtIndex(trust, 2) == LIST(root[0]) && !SecTrustGetCertificateAtIndex(trust, 3));
    CHECK([SecTrustCopyCertificateChain(trust) isEqual:[list arrayByAddingObjectsFromArray:root]]);
    CHECK(!SecTrustSetAnchorCertificates(trust, @[]) && !SecTrustEvaluateWithError(trust, 0));
    // A certificate in the middle, or the one itself, can be the anchor.
    CHECK(!SecTrustSetAnchorCertificates(trust, @[ list[1] ]) && SecTrustEvaluateWithError(trust, 0));
    CHECK(SecTrustGetCertificateCount(trust) == 2);
    CHECK(!SecTrustSetAnchorCertificates(trust, @[ list[0] ]) && SecTrustEvaluateWithError(trust, 0));
    // The test makes `system` a root of this computer.
    NSArray *other = certificates(@"bysystem");
    CHECK(!SecTrustSetAnchorCertificates(trust, nil) && !SecTrustEvaluateWithError(trust, 0));
    CHECK(!SecTrustCreateWithCertificates(LIST(other), LIST(policy(SERVER, @"www.example.test")), &trust));
    CHECK(SecTrustEvaluateWithError(trust, 0) && SecTrustGetCertificateCount(trust) == 2);
    CHECK(!SecTrustSetAnchorCertificates(trust, root) && !SecTrustEvaluateWithError(trust, 0));
    CHECK(!SecTrustSetAnchorCertificatesOnly(trust, 0) && SecTrustEvaluateWithError(trust, 0));

    id done = dispatch_semaphore_create(0);
    __block BOOL answer = NO;
    CHECK(!SecTrustEvaluateAsyncWithError(trust, dispatch_queue_create("trust", nil), ^(const void *same, BOOL trusted, NSError *none) {
        answer = same == trust && trusted && !none;
        dispatch_semaphore_signal(done);
    }));
    dispatch_semaphore_wait(done, ~0ull);
    CHECK(answer);
    return 42;
}

int main(int count, char **arguments) {
    @autoreleasepool {
        if (count != 2) return 1;
        folder = [NSString stringWithUTF8String:arguments[1]];
        int line = run();
        if (line != 42) printf("line %d\n", line);
        return line == 42 ? 42 : 1;
    }
}
