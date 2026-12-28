// NSMethodSignature and NSInvocation, and what happens to a message that an object does not
// understand. The arguments go where "Parameter passing rules" of Arm's aapcs64.rst says, with
// the differences in Apple's "Writing ARM64 code for Apple platforms".
#include "Foundation.h"

typedef const struct method *Method;
Method class_getInstanceMethod(Class class, SEL name);
const char *method_getTypeEncoding(Method method);
IMP class_getMethodImplementation(Class class, SEL name);
BOOL object_isClass(id object);
unsigned long strtoul(const char *text, char **end, int base);

// ---- Types ----

struct type {
    char letter;
    size_t size, align;
    char part; // 'f' or 'd' if there is nothing else inside, or else 0
    NSUInteger parts;
};

static const char QUALIFIERS[] = "rnNoORVAj"; // before a type, such as const and oneway
static size_t round_up(size_t value, size_t align) { return (value + align - 1) / align * align; }
static const char *after_quote(const char *at) {
    while (*at && *at != '"') at++;
    return *at ? at + 1 : at;
}

// Returns the rest of the text after one type.
static const char *read_type(const char *at, struct type *type, BOOL is_member);

static const char *read_members(const char *at, struct type *type, char end) {
    while (*at && *at != '=' && *at != end) at++;
    if (*at == '=') at++;
    size_t bits = 0;
    BOOL is_mixed = NO;
    while (*at && *at != end) {
        if (*at == '"') at = after_quote(at + 1); // the name of the member
        struct type member;
        const char *next = read_type(at, &member, YES);
        if (next == at) break;
        if (*at == 'b') {
            bits += strtoul(at + 1, NULL, 10);
        } else {
            type->size = round_up(type->size + (bits + 7) / 8, member.align);
            bits = 0;
        }
        at = next;
        if (member.align > type->align) type->align = member.align;
        is_mixed |= !member.part || (type->part && type->part != member.part);
        type->part = member.part;
        if (end == '}') {
            type->size += member.size;
            type->parts += member.parts;
        } else {
            if (member.size > type->size) type->size = member.size;
            if (member.parts > type->parts) type->parts = member.parts;
        }
    }
    type->size = round_up(type->size + (bits + 7) / 8, type->align);
    if (is_mixed) type->part = 0;
    return *at ? at + 1 : at;
}

static const char *read_type(const char *at, struct type *type, BOOL is_member) {
    while (*at && strchr(QUALIFIERS, *at)) at++;
    *type = (struct type){.letter = *at, .align = 1};
    if (!*at) return at;
    size_t size = 0;
    struct type inner;
    switch (*at++) {
    case 'c': case 'C': case 'B': size = 1; break;
    case 's': case 'S': size = 2; break;
    case 'i': case 'I': case 'l': case 'L': case 'f': size = 4; break;
    case 'q': case 'Q': case 'd': case 'D': case '*': case '#': case ':': size = 8; break;
    case 't': case 'T': size = 16; break;
    case 'b':
        type->align = 4; // the letters do not say which type the bits are from
        while (*at >= '0' && *at <= '9') at++;
        break;
    case '^':
        size = 8;
        at = read_type(at, &inner, is_member);
        break;
    case '@':
        size = 8;
        if (*at == '?') {
            at++;
            if (*at != '<') break;
            for (int depth = 0; *at;) {
                depth += (*at == '<') - (*at == '>');
                at++;
                if (!depth) break;
            }
        } else if (*at == '"') { // a class, but between members it can be the next one's name
            const char *end = after_quote(at + 1);
            if (!is_member || *end == '"' || *end == '}') at = end;
        }
        break;
    case '[': {
        size_t count = strtoul(at, NULL, 10);
        while (*at >= '0' && *at <= '9') at++;
        at = read_type(at, &inner, NO);
        type->size = count * inner.size;
        type->align = inner.align;
        type->part = inner.part;
        type->parts = count * inner.parts;
        if (*at == ']') at++;
        break;
    }
    case '{': at = read_members(at, type, '}'); break;
    case '(': at = read_members(at, type, ')'); break;
    default: break; // void, or unknown
    }
    if (size) type->size = type->align = size;
    if (type->letter == 'f' || type->letter == 'd' || type->letter == 'D') {
        type->part = type->letter == 'f' ? 'f' : 'd'; // long double is a double
        type->parts = 1;
    }
    return at;
}

// ---- NSMethodSignature ----

// The registers of a call, as `call` and `forward` below use them.
struct frame {
    uint64_t integers[9]; // x0 to x8
    uint64_t unused;
    struct {
        _Alignas(16) char bytes[16];
    } vectors[8]; // q0 to q7
};
_Static_assert(sizeof(struct frame) == 208 && offsetof(struct frame, vectors) == 80, "the assembler has these numbers");

struct argument {
    char *text;
    struct type type;
    enum { NOWHERE, INTEGER, VECTOR, STACK } place;
    NSUInteger first;  // register
    size_t offset;     // on the stack
    BOOL is_reference; // to a copy of the value
    size_t value;      // where an invocation keeps it
};
struct cursor {
    NSUInteger integers, vectors;
    size_t stack;
};

static void find_place(struct argument *argument, struct cursor *next) {
    const struct type *type = &argument->type;
    size_t size = type->size, align = type->align;
    if (!size) return;
    if (type->part && type->parts <= 4) {
        if (next->vectors + type->parts <= 8) {
            argument->place = VECTOR;
            argument->first = next->vectors;
            next->vectors += type->parts;
            return;
        }
        next->vectors = 8;
    } else {
        if (type->letter == '{' || type->letter == '(') {
            argument->is_reference = size > 16;
            size = argument->is_reference ? 8 : round_up(size, 8);
            if (argument->is_reference || align < 8) align = 8;
        }
        NSUInteger words = (size + 7) / 8;
        if (next->integers + words <= 8) {
            argument->place = INTEGER;
            argument->first = next->integers;
            next->integers += words;
            return;
        }
        next->integers = 8;
    }
    argument->place = STACK;
    argument->offset = round_up(next->stack, align);
    next->stack = argument->offset + size;
}

@interface NSMethodSignature () {
    @package
    struct argument *arguments, result;
    size_t stack, values, copies; // sizes
}
@end

@implementation NSMethodSignature
+ (NSMethodSignature *)signatureWithObjCTypes:(const char *)types {
    if (!types || !*types) [NSException raise:NSInvalidArgumentException format:@"A method signature needs types"];
    NSMethodSignature *signature = [self new];
    struct cursor next = {0}, start = {0};
    NSUInteger room = 0;
    for (NSInteger index = -1; *types; index++) {
        struct argument argument = {0};
        const char *end = read_type(types, &argument.type, NO);
        if (end == types) [NSException raise:NSInvalidArgumentException format:@"Unsupported type encoding '%s'", types];
        argument.text = idunn_allocate((size_t)(end - types) + 1);
        memcpy(argument.text, types, (size_t)(end - types));
        // After each type comes its place in an older kind of frame.
        while (*end == '+' || *end == '-' || (*end >= '0' && *end <= '9')) end++;
        types = end;
        if (index < 0) {
            find_place(&argument, &start);
            signature->result = argument;
            continue;
        }
        find_place(&argument, &next);
        argument.value = signature->values;
        signature->values += round_up(argument.type.size, 16);
        if (argument.is_reference) signature->copies += round_up(argument.type.size, 16);
        if (signature->_numberOfArguments == room) {
            room = room ? 2 * room : 4;
            signature->arguments = idunn_grow(signature->arguments, room * sizeof argument);
        }
        signature->arguments[signature->_numberOfArguments++] = argument;
    }
    signature->stack = round_up(next.stack, 16);
    return signature;
}
- (void)dealloc {
    for (NSUInteger i = 0; i < _numberOfArguments; i++) free(arguments[i].text);
    free(arguments);
    free(result.text);
}
- (const char *)getArgumentTypeAtIndex:(NSUInteger)index {
    if (index >= _numberOfArguments) {
        [NSException raise:NSInvalidArgumentException format:@"Argument %lu of a signature with %lu", index, _numberOfArguments];
    }
    return arguments[index].text;
}
- (const char *)methodReturnType { return result.text; }
- (NSUInteger)methodReturnLength { return result.type.size; }
- (BOOL)isOneway {
    for (const char *at = result.text; *at && strchr(QUALIFIERS, *at); at++) {
        if (*at == 'V') return YES;
    }
    return NO;
}
- (NSUInteger)frameLength { return sizeof(struct frame) + stack; }
@end

// ---- NSInvocation ----

// The size of the stack is a multiple of 16.
__attribute__((naked)) static void call(struct frame *frame, const void *stack, size_t size, void *function) {
    __asm__("stp x29, x30, [sp, #-32]!\n\t"
            "str x19, [sp, #16]\n\t"
            "mov x29, sp\n\t"
            ".cfi_def_cfa w29, 32\n\t"
            ".cfi_offset w30, -24\n\t"
            ".cfi_offset w29, -32\n\t"
            ".cfi_offset w19, -16\n\t"
            "mov x19, x0\n\t"
            "mov x17, x3\n\t"
            "sub sp, sp, x2\n"
            "1: cbz x2, 2f\n\t"
            "sub x2, x2, #16\n\t"
            "ldr q0, [x1, x2]\n\t"
            "str q0, [sp, x2]\n\t"
            "b 1b\n"
            "2: ldp q0, q1, [x19, #80]\n\t"
            "ldp q2, q3, [x19, #112]\n\t"
            "ldp q4, q5, [x19, #144]\n\t"
            "ldp q6, q7, [x19, #176]\n\t"
            "ldp x0, x1, [x19]\n\t"
            "ldp x2, x3, [x19, #16]\n\t"
            "ldp x4, x5, [x19, #32]\n\t"
            "ldp x6, x7, [x19, #48]\n\t"
            "ldr x8, [x19, #64]\n\t"
            "blr x17\n\t"
            "stp x0, x1, [x19]\n\t"
            "stp q0, q1, [x19, #80]\n\t"
            "stp q2, q3, [x19, #112]\n\t"
            "mov sp, x29\n\t"
            "ldr x19, [sp, #16]\n\t"
            "ldp x29, x30, [sp], #32\n\t"
            "ret");
}

// Copy a value from or to its place in a call.
static void move_value(const struct argument *argument, struct frame *frame, char *stack, char *value, BOOL to_call) {
    const struct type *type = &argument->type;
    size_t size = argument->is_reference ? 8 : type->size;
    if (argument->place == VECTOR) {
        size = type->part == 'f' ? 4 : 8;
        for (NSUInteger i = 0; i < type->parts; i++) {
            char *there = frame->vectors[argument->first + i].bytes, *here = value + i * size;
            memcpy(to_call ? there : here, to_call ? here : there, size);
        }
    } else if (argument->place != NOWHERE) {
        char *there = argument->place == STACK ? stack + argument->offset : (char *)&frame->integers[argument->first];
        memcpy(to_call ? there : value, to_call ? value : there, size);
        if (to_call && argument->place == INTEGER && size < 4 && strchr("cs", type->letter)) {
            int64_t wide = size == 1 ? *(int8_t *)value : *(int16_t *)value;
            memcpy(there, &wide, 8);
        }
    }
}

@interface NSInvocation () {
    @package
    char *values, *result;
}
@end

@implementation NSInvocation {
    NSMutableDictionary *kept;
}
+ (NSInvocation *)invocationWithMethodSignature:(NSMethodSignature *)signature {
    if (!signature) [NSException raise:NSInvalidArgumentException format:@"method signature argument cannot be nil"];
    NSInvocation *invocation = [self new];
    invocation->_methodSignature = signature;
    invocation->values = idunn_allocate(signature->values);
    invocation->result = idunn_allocate(signature->result.type.size);
    return invocation;
}
- (void)dealloc {
    free(values);
    free(result);
}

- (char *)valueAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _methodSignature.numberOfArguments) {
        [NSException raise:NSInvalidArgumentException format:@"Argument %ld of an invocation with %lu", index, _methodSignature.numberOfArguments];
    }
    return values + _methodSignature->arguments[index].value;
}
// Let an object, block or text live as long as the invocation.
- (void)keepArgument:(NSUInteger)index {
    void **value = (void **)[self valueAtIndex:(NSInteger)index];
    const char *text = _methodSignature->arguments[index].text;
    char letter = _methodSignature->arguments[index].type.letter;
    id keep = nil;
    if (letter == '@' && *value) {
        keep = (__bridge id)*value;
        if (strstr(text, "@?")) *value = (__bridge void *)(keep = [keep copy]);
    } else if (letter == '*' && *value) {
        keep = [NSData dataWithBytes:*value length:strlen(*value) + 1];
        *value = (void *)[keep bytes];
    }
    kept[@(index)] = keep;
}
- (void)retainArguments {
    if (_argumentsRetained) return;
    _argumentsRetained = YES;
    kept = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < _methodSignature.numberOfArguments; i++) [self keepArgument:i];
}
- (void)getArgument:(void *)location atIndex:(NSInteger)index {
    memcpy(location, [self valueAtIndex:index], _methodSignature->arguments[index].type.size);
}
- (void)setArgument:(void *)location atIndex:(NSInteger)index {
    memcpy([self valueAtIndex:index], location, _methodSignature->arguments[index].type.size);
    if (_argumentsRetained) [self keepArgument:(NSUInteger)index];
}
- (id)target { return (__bridge id) * (void **)[self valueAtIndex:0]; }
- (void)setTarget:(id)target {
    void *pointer = (__bridge void *)target;
    [self setArgument:&pointer atIndex:0];
}
- (SEL)selector { return *(SEL *)[self valueAtIndex:1]; }
- (void)setSelector:(SEL)selector { [self setArgument:&selector atIndex:1]; }
- (void)getReturnValue:(void *)location { memcpy(location, result, _methodSignature.methodReturnLength); }
- (void)setReturnValue:(void *)location { memcpy(result, location, _methodSignature.methodReturnLength); }

- (void)invoke {
    if (self.target) {
        [self invokeUsingIMP:(IMP)objc_msgSend];
    } else {
        memset(result, 0, _methodSignature.methodReturnLength);
    }
}
- (void)invokeWithTarget:(id)target {
    self.target = target;
    [self invoke];
}
- (void)invokeUsingIMP:(IMP)function {
    NSMethodSignature *signature = _methodSignature;
    struct frame frame = {0};
    // What the method gets by reference is a copy that it may change.
    _Alignas(16) char memory[signature->stack + signature->copies + 1];
    char *copy = memory + signature->stack;
    memset(memory, 0, signature->stack);
    for (NSUInteger i = 0; i < signature.numberOfArguments; i++) {
        const struct argument *argument = &signature->arguments[i];
        char *value = values + argument->value;
        if (argument->is_reference) {
            memcpy(copy, value, argument->type.size);
            move_value(argument, &frame, memory, (char *)&copy, YES);
            copy += round_up(argument->type.size, 16);
        } else {
            move_value(argument, &frame, memory, value, YES);
        }
    }
    frame.integers[8] = (uint64_t)result;
    call(&frame, memory, signature->stack, (void *)function);
    if (!signature->result.is_reference) move_value(&signature->result, &frame, NULL, result, NO);
}
- (NSString *)description {
    return [NSString stringWithFormat:@"%@ target %p selector %s", super.description, (__bridge void *)self.target, sel_getName(self.selector)];
}
@end

// ---- Messages that nobody understands ----

@implementation NSObject (Invocations)
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
    Method method = class_getInstanceMethod(object_getClass(self), selector);
    return method ? [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(method)] : nil;
}
+ (NSMethodSignature *)instanceMethodSignatureForSelector:(SEL)selector {
    Method method = class_getInstanceMethod(self, selector);
    return method ? [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(method)] : nil;
}
- (void)forwardInvocation:(NSInvocation *)invocation {
    [self doesNotRecognizeSelector:invocation.selector];
}
@end

// With --stub-missing, Source/Process.rs names the method and returns 1.
static BOOL is_left_out(id object, SEL selector) {
    Class class = object_getClass(object);
    register const void *x0 __asm__("x0") = (__bridge const void *)class;
    register const char *x1 __asm__("x1") = sel_getName(selector);
    register const char *x2 __asm__("x2") = class_getName(class);
    register long x3 __asm__("x3") = object_isClass(object);
    __asm__ volatile("svc #0x52" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x3) : "memory", "cc");
    return x0 != NULL;
}

// Whether anybody would take an invocation.
static BOOL takes_invocations(id object) {
    SEL selector = @selector(forwardInvocation:);
    IMP code = class_getMethodImplementation(object_getClass(object), selector);
    return code != class_getMethodImplementation([NSObject class], selector);
}
static BOOL has_method(id object, SEL selector) { return class_getInstanceMethod(object_getClass(object), selector) != NULL; }

// Another object can take the message, or the object itself as an invocation. Otherwise this
// throws, or the message goes to nil. Returns YES if the frame has the result, and NO if the
// message in it is to be sent.
__attribute__((used)) static BOOL take_message(struct frame *frame, char *stack) __asm__("_idunn_take_message");
static BOOL take_message(struct frame *frame, char *stack) {
    // The caller has it. A reference of ours would stay when this throws.
    __unsafe_unretained id object = (__bridge id)(void *)frame->integers[0];
    SEL selector = (SEL)frame->integers[1];
    id target = nil;
    if (has_method(object, @selector(forwardingTargetForSelector:))) target = [object forwardingTargetForSelector:selector];
    if (target && target != object) {
        frame->integers[0] = (uint64_t)(__bridge void *)target;
        return NO;
    }
    NSMethodSignature *signature = nil;
    if (has_method(object, @selector(methodSignatureForSelector:)) && takes_invocations(object)) signature = [object methodSignatureForSelector:selector];
    if (signature) {
        void *place = (void *)frame->integers[8];
        NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
        for (NSUInteger i = 0; i < signature.numberOfArguments; i++) {
            const struct argument *argument = &signature->arguments[i];
            char *value = invocation->values + argument->value, *reference;
            if (argument->is_reference) {
                move_value(argument, frame, stack, (char *)&reference, NO);
                memcpy(value, reference, argument->type.size);
            } else {
                move_value(argument, frame, stack, value, NO);
            }
        }
        [object forwardInvocation:invocation];
        if (signature->result.is_reference) {
            memcpy(place, invocation->result, signature->result.type.size);
        } else {
            move_value(&signature->result, frame, NULL, invocation->result, YES);
        }
        return YES;
    }
    if (is_left_out(object, selector)) {
        // Without its own initializer an object is still one.
        if (object_isClass(object) || strncmp(sel_getName(selector), "init", 4)) {
            frame->integers[0] = 0;
        } else {
            SEL itself = @selector(self);
            frame->integers[1] = (uint64_t)itself;
        }
        return NO;
    }
    [object doesNotRecognizeSelector:selector];
    frame->integers[0] = 0;
    return NO;
}

// Keeps every argument register, like objc_msgSend.
__attribute__((naked)) void idunn_forward(void) {
    __asm__("stp x29, x30, [sp, #-16]!\n\t"
            "mov x29, sp\n\t"
            ".cfi_def_cfa w29, 16\n\t"
            ".cfi_offset w30, -8\n\t"
            ".cfi_offset w29, -16\n\t"
            "sub sp, sp, #208\n\t"
            "stp x0, x1, [sp]\n\t"
            "stp x2, x3, [sp, #16]\n\t"
            "stp x4, x5, [sp, #32]\n\t"
            "stp x6, x7, [sp, #48]\n\t"
            "str x8, [sp, #64]\n\t"
            "stp q0, q1, [sp, #80]\n\t"
            "stp q2, q3, [sp, #112]\n\t"
            "stp q4, q5, [sp, #144]\n\t"
            "stp q6, q7, [sp, #176]\n\t"
            "mov x0, sp\n\t"
            "add x1, x29, #16\n\t"
            "bl _idunn_take_message\n\t"
            "mov w17, w0\n\t"
            "ldp x0, x1, [sp]\n\t"
            "ldp x2, x3, [sp, #16]\n\t"
            "ldp x4, x5, [sp, #32]\n\t"
            "ldp x6, x7, [sp, #48]\n\t"
            "ldr x8, [sp, #64]\n\t"
            "ldp q0, q1, [sp, #80]\n\t"
            "ldp q2, q3, [sp, #112]\n\t"
            "ldp q4, q5, [sp, #144]\n\t"
            "ldp q6, q7, [sp, #176]\n\t"
            "mov sp, x29\n\t"
            "ldp x29, x30, [sp], #16\n\t"
            "cbz w17, 1f\n\t"
            "ret\n"
            "1: b _objc_msgSend");
}
