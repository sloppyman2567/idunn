// The way out of the guest: Source/HostMetal.rs answers this trap.
#include "Host.h"

void *malloc(size_t size);
void free(void *memory);
int pthread_create(void **thread, const void *attributes, void *(*start)(void *), void *argument);
int pthread_detach(void *thread);

enum { TEXT_SIZE = 4096 };

NSString *const MTLLibraryErrorDomain = @"MTLLibraryErrorDomain";
NSString *const MTLCommandBufferErrorDomain = @"MTLCommandBufferErrorDomain";

word bragi_call(word number, const word *arguments, char *text, size_t size) {
    register word x0 __asm__("x0") = arguments[0];
    register word x1 __asm__("x1") = arguments[1];
    register word x2 __asm__("x2") = arguments[2];
    register word x3 __asm__("x3") = arguments[3];
    register word x4 __asm__("x4") = arguments[4];
    register word x5 __asm__("x5") = arguments[5];
    register char *x6 __asm__("x6") = text;
    register size_t x7 __asm__("x7") = size;
    register word x16 __asm__("x16") = number;
    __asm__ volatile("svc #0x50"
                     : "+r"(x0), "+r"(x1)
                     : "r"(x2), "r"(x3), "r"(x4), "r"(x5), "r"(x6), "r"(x7), "r"(x16)
                     : "memory", "cc");
    return x0;
}

NSString *bragi_text(word number, const word *arguments) {
    char *text = malloc(TEXT_SIZE);
    NSString *result = bragi_call(number, arguments, text, TEXT_SIZE) ? [NSString stringWithUTF8String:text] : nil;
    free(text);
    return result;
}

void bragi_set_error(NSError **error, NSInteger code) {
    if (!error) return;
    NSString *reason = HOST_TEXT(bragi_error, 0);
    if (!reason.length) reason = @"unknown error";
    *error = [NSError errorWithDomain:MTLLibraryErrorDomain code:code userInfo:@{@"NSLocalizedDescription": reason}];
}

static void *run_body(void *argument) {
    @autoreleasepool {
        void (^body)(void) = (__bridge_transfer void (^)(void))argument;
        body();
    }
    return NULL;
}

void bragi_run_later(void (^body)(void)) {
    void *thread, *argument = (__bridge_retained void *)[body copy];
    if (pthread_create(&thread, NULL, run_body, argument)) {
        run_body(argument);
    } else {
        pthread_detach(thread);
    }
}

@implementation BragiObject
- (instancetype)initWithHost:(object)number device:(BragiDevice *)owner {
    if (!number) return nil;
    if ((self = [super init])) {
        host = number;
        device = owner;
    }
    return self;
}
- (id<MTLDevice>)device {
    return device;
}
- (void)dealloc {
    if (host) HOST(bragi_release, host);
}
@end
