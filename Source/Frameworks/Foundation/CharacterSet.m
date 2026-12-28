// NSCharacterSet: a bit for each character of Unicode's 17 planes. A plane without
// members has no memory. An inverted set keeps its bits and turns every answer around.
#include "Text.h"

enum { PLANES = 17, PLANE_SIZE = 0x10000 / 8 };
@interface NSCharacterSet () {
    @public
    unsigned char *planes[PLANES];
    BOOL inverted;
}
@end

static unsigned char byte_of(const NSCharacterSet *set, int plane, int at) {
    return (unsigned char)((set->planes[plane] ? set->planes[plane][at] : 0) ^ (set->inverted ? 0xff : 0));
}
static BOOL has(const NSCharacterSet *set, unsigned c) {
    return c < PLANES << 16 && byte_of(set, (int)(c >> 16), (c & 0xffff) >> 3) >> (c & 7) & 1;
}
static void change(NSCharacterSet *set, NSRange range, BOOL is_member) {
    NSUInteger end = PLANES << 16;
    if (range.location < end && range.length < end - range.location) end = range.location + range.length;
    for (NSUInteger c = range.location; c < end; c++) {
        unsigned char **plane = &set->planes[c >> 16], bit = (unsigned char)(1 << (c & 7));
        if (!*plane) *plane = idunn_allocate(PLANE_SIZE);
        if (is_member != set->inverted) (*plane)[(c & 0xffff) >> 3] |= bit;
        else (*plane)[(c & 0xffff) >> 3] &= (unsigned char)~bit;
    }
}
static void change_string(NSCharacterSet *set, NSString *string, BOOL is_member) {
    OPEN(string, text);
    for (NSUInteger i = 0; i < text.length; i++) {
        unsigned c = idunn_unit(&text, i);
        unsigned next = i + 1 < text.length ? idunn_unit(&text, i + 1) : 0;
        if (c >> 10 == 0xd800 >> 10 && next >> 10 == 0xdc00 >> 10) {
            c = 0x10000 + ((c & 0x3ff) << 10) + (next & 0x3ff);
            i++;
        }
        change(set, NSMakeRange(c, 1), is_member);
    }
}
static void combine(NSCharacterSet *set, const NSCharacterSet *other, BOOL is_union) {
    for (int plane = 0; plane < PLANES; plane++) {
        unsigned char *result = idunn_allocate(PLANE_SIZE);
        for (int i = 0; i < PLANE_SIZE; i++) {
            unsigned char left = byte_of(set, plane, i), right = byte_of(other, plane, i);
            result[i] = is_union ? left | right : left & right;
        }
        free(set->planes[plane]);
        set->planes[plane] = result;
    }
    set->inverted = NO;
}
static id copy_as(Class class, const NSCharacterSet *set) {
    NSCharacterSet *copy = [class new];
    copy->inverted = set->inverted;
    for (int plane = 0; plane < PLANES; plane++) {
        if (!set->planes[plane]) continue;
        copy->planes[plane] = idunn_allocate(PLANE_SIZE);
        memcpy(copy->planes[plane], set->planes[plane], PLANE_SIZE);
    }
    return copy;
}

// ---- The named sets. Of the letters and signs they know the larger blocks. ----

static BOOL is_space(unichar c) {
    return c == ' ' || c == '\t' || c == 0xa0 || c == 0x1680 || (c >= 0x2000 && c <= 0x200b) ||
           c == 0x202f || c == 0x205f || c == 0x3000;
}
static BOOL is_newline(unichar c) {
    return (c >= '\n' && c <= '\r') || c == 0x85 || c == 0x2028 || c == 0x2029;
}
static BOOL is_space_or_newline(unichar c) { return is_space(c) || is_newline(c); }
static BOOL is_control(unichar c) {
    return c < ' ' || (c >= 0x7f && c <= 0x9f) || c == 0xad || (c >= 0x200b && c <= 0x200f) ||
           (c >= 0x202a && c <= 0x202e) || (c >= 0x2060 && c <= 0x206f) || c == 0xfeff;
}
static BOOL is_digit(unichar c) { return c >= '0' && c <= '9'; }
static BOOL is_mark(unichar c) {
    return (c >= 0x300 && c <= 0x36f) || (c >= 0x483 && c <= 0x489) || (c >= 0x591 && c <= 0x5bd) ||
           (c >= 0x64b && c <= 0x65f) || (c >= 0x1ab0 && c <= 0x1aff) || (c >= 0x1dc0 && c <= 0x1dff) ||
           (c >= 0x20d0 && c <= 0x20f0) || (c >= 0xfe00 && c <= 0xfe0f) || (c >= 0xfe20 && c <= 0xfe2f);
}
static BOOL is_letter(unichar c) {
    if (c < 0x80) return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
    if (c < 0xc0) return c == 0xaa || c == 0xb5 || c == 0xba;
    return (c <= 0x24f && c != 0xd7 && c != 0xf7) || (c >= 0x386 && c <= 0x52f && c != 0x387) ||
           (c >= 0x5d0 && c <= 0x5ea) || (c >= 0x620 && c <= 0x64a) || (c >= 0x1e00 && c <= 0x1fff) ||
           (c >= 0x3041 && c <= 0x30ff) || (c >= 0x3400 && c <= 0x9fff) || (c >= 0xac00 && c <= 0xd7a3);
}
static BOOL is_letter_or_digit(unichar c) { return is_letter(c) || is_digit(c); }
static BOOL is_upper(unichar c) { return is_letter(c) && idunn_lower(c) != c; }
static BOOL is_lower(unichar c) { return is_letter(c) && (idunn_upper(c) != c || c == 0xdf); }
static BOOL is_title(unichar c) { return c == 0x1c5 || c == 0x1c8 || c == 0x1cb || c == 0x1f2; }
static BOOL is_one_of(unichar c, const char *characters) { return c && c < 0x80 && strchr(characters, c); }
static BOOL is_punctuation(unichar c) {
    return is_one_of(c, "!\"#%&'()*,-./:;?@[\\]_{}") || c == 0xa1 || c == 0xa7 || c == 0xab || c == 0xb6 ||
           c == 0xb7 || c == 0xbb || c == 0xbf || (c >= 0x2010 && c <= 0x2027) ||
           (c >= 0x2030 && c <= 0x205e && c != 0x2044 && c != 0x2052) || (c >= 0x3001 && c <= 0x3003) ||
           (c >= 0x3008 && c <= 0x3011);
}
static BOOL is_symbol(unichar c) {
    return is_one_of(c, "$+<=>^`|~") || (c >= 0xa2 && c <= 0xa9 && c != 0xa7) || c == 0xac || c == 0xae ||
           c == 0xaf || c == 0xb0 || c == 0xb1 || c == 0xb4 || c == 0xb8 || c == 0xd7 || c == 0xf7 ||
           c == 0x2044 || c == 0x2052 || (c >= 0x20a0 && c <= 0x20c0) || (c >= 0x2190 && c <= 0x23ff) ||
           (c >= 0x2500 && c <= 0x2767) || (c >= 0x2794 && c <= 0x27bf);
}
static BOOL is_illegal(unichar c) {
    return (c >= 0xd800 && c <= 0xdfff) || (c >= 0xfdd0 && c <= 0xfdef) || c >= 0xfffe;
}
// Accented letters, which are a letter and a mark as well.
static BOOL is_decomposable(unichar c) {
    return (c >= 0xc0 && c <= 0x17f && is_letter(c) && c != 0xc6 && c != 0xd0 && c != 0xd8 && c != 0xde && c != 0xdf &&
            c != 0xe6 && c != 0xf0 && c != 0xf8 && c != 0xfe) ||
           (c >= 0x1e00 && c <= 0x1fff) || (c >= 0xac00 && c <= 0xd7a3);
}
// RFC 3986.
static BOOL is_plain_in_url(unichar c) { return c < 0x80 && (is_letter_or_digit(c) || is_one_of(c, "-._~!$&'()*+,;=")); }
static BOOL is_plain_in_host(unichar c) { return is_plain_in_url(c) || is_one_of(c, "[]:"); }
static BOOL is_plain_in_path(unichar c) { return (is_plain_in_url(c) && c != ';') || is_one_of(c, ":@/"); }
static BOOL is_plain_in_query(unichar c) { return is_plain_in_url(c) || is_one_of(c, ":@/?"); }

@implementation NSCharacterSet
// Made for the first caller, and kept.
static NSCharacterSet *named(__strong NSCharacterSet **place, BOOL (*rule)(unichar c)) {
    @synchronized([NSCharacterSet class]) {
        if (*place) return *place;
        NSCharacterSet *set = [NSCharacterSet new];
        for (unsigned c = 0; c < 0x10000; c++) {
            if (rule((unichar)c)) change(set, NSMakeRange(c, 1), YES);
        }
        return *place = set;
    }
}
#define NAMED(name, rule)                                                                          \
    +(NSCharacterSet *)name {                                                                      \
        static NSCharacterSet *set;                                                                \
        return named(&set, rule);                                                                  \
    }
NAMED(controlCharacterSet, is_control)
NAMED(whitespaceCharacterSet, is_space)
NAMED(whitespaceAndNewlineCharacterSet, is_space_or_newline)
NAMED(newlineCharacterSet, is_newline)
NAMED(decimalDigitCharacterSet, is_digit)
NAMED(letterCharacterSet, is_letter)
NAMED(lowercaseLetterCharacterSet, is_lower)
NAMED(uppercaseLetterCharacterSet, is_upper)
NAMED(capitalizedLetterCharacterSet, is_title)
NAMED(nonBaseCharacterSet, is_mark)
NAMED(alphanumericCharacterSet, is_letter_or_digit)
NAMED(decomposableCharacterSet, is_decomposable)
NAMED(illegalCharacterSet, is_illegal)
NAMED(punctuationCharacterSet, is_punctuation)
NAMED(symbolCharacterSet, is_symbol)
NAMED(URLUserAllowedCharacterSet, is_plain_in_url)
NAMED(URLPasswordAllowedCharacterSet, is_plain_in_url)
NAMED(URLHostAllowedCharacterSet, is_plain_in_host)
NAMED(URLPathAllowedCharacterSet, is_plain_in_path)
NAMED(URLQueryAllowedCharacterSet, is_plain_in_query)
NAMED(URLFragmentAllowedCharacterSet, is_plain_in_query)

// These also make mutable sets.
+ (instancetype)characterSetWithCharactersInString:(NSString *)string {
    NSCharacterSet *set = [self new];
    change_string(set, string, YES);
    return set;
}
+ (instancetype)characterSetWithRange:(NSRange)range {
    NSCharacterSet *set = [self new];
    change(set, range, YES);
    return set;
}
// The first plane, and then each other one that has members, after its number.
+ (instancetype)characterSetWithBitmapRepresentation:(NSData *)data {
    NSCharacterSet *set = [self new];
    const unsigned char *bytes = data.bytes;
    NSUInteger size = data.length, at = 0;
    for (int plane = 0; at < size && plane < PLANES; at += PLANE_SIZE) {
        if (at) plane = bytes[at++];
        if (plane >= PLANES || set->planes[plane]) break;
        set->planes[plane] = idunn_allocate(PLANE_SIZE);
        memcpy(set->planes[plane], bytes + at, size - at < PLANE_SIZE ? size - at : PLANE_SIZE);
    }
    return set;
}
- (NSData *)bitmapRepresentation {
    NSMutableData *data = [NSMutableData new];
    unsigned char plane_bytes[PLANE_SIZE];
    for (int plane = 0; plane < PLANES; plane++) {
        if (plane && ![self hasMemberInPlane:(uint8_t)plane]) continue;
        for (int i = 0; i < PLANE_SIZE; i++) plane_bytes[i] = byte_of(self, plane, i);
        unsigned char number = (unsigned char)plane;
        if (plane) [data appendBytes:&number length:1];
        [data appendBytes:plane_bytes length:PLANE_SIZE];
    }
    return data;
}
- (void)dealloc {
    for (int plane = 0; plane < PLANES; plane++) free(planes[plane]);
}
- (NSCharacterSet *)invertedSet {
    NSCharacterSet *set = copy_as([NSCharacterSet class], self);
    set->inverted = !inverted;
    return set;
}
- (BOOL)characterIsMember:(unichar)unit {
    return has(self, unit);
}
- (BOOL)longCharacterIsMember:(unsigned)character {
    return has(self, character);
}
- (BOOL)hasMemberInPlane:(uint8_t)plane {
    for (int i = 0; plane < PLANES && i < PLANE_SIZE; i++) {
        if (byte_of(self, plane, i)) return YES;
    }
    return NO;
}
- (BOOL)isSupersetOfSet:(NSCharacterSet *)other {
    for (int plane = 0; plane < PLANES; plane++) {
        for (int i = 0; i < PLANE_SIZE; i++) {
            if (byte_of(other, plane, i) & ~byte_of(self, plane, i)) return NO;
        }
    }
    return YES;
}
- (BOOL)isEqual:(id)object {
    if (object == self) return YES;
    if (![object isKindOfClass:[NSCharacterSet class]]) return NO;
    return [self isSupersetOfSet:object] && [object isSupersetOfSet:self];
}
- (NSUInteger)hash {
    NSUInteger hash = 0;
    for (int i = 0; i < 64; i++) hash = hash * 31 + byte_of(self, 0, i);
    return hash;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
- (id)mutableCopyWithZone:(void *)zone {
    return copy_as([NSMutableCharacterSet class], self);
}
@end

@implementation NSMutableCharacterSet
- (id)copyWithZone:(void *)zone {
    return copy_as([NSCharacterSet class], self);
}
- (void)addCharactersInRange:(NSRange)range {
    change(self, range, YES);
}
- (void)removeCharactersInRange:(NSRange)range {
    change(self, range, NO);
}
- (void)addCharactersInString:(NSString *)string {
    change_string(self, string, YES);
}
- (void)removeCharactersInString:(NSString *)string {
    change_string(self, string, NO);
}
- (void)formUnionWithCharacterSet:(NSCharacterSet *)other {
    combine(self, other, YES);
}
- (void)formIntersectionWithCharacterSet:(NSCharacterSet *)other {
    combine(self, other, NO);
}
- (void)invert {
    inverted = !inverted;
}
@end
// The named sets as mutable ones, which `+[NSMutableCharacterSet letterCharacterSet]` and
// so on must be, because the caller may change them.
@implementation NSMutableCharacterSet (Named)
#define MUTABLE(name)                                                                              \
    +(NSMutableCharacterSet *)name { return copy_as([NSMutableCharacterSet class], [super name]); }
MUTABLE(controlCharacterSet)
MUTABLE(whitespaceCharacterSet)
MUTABLE(whitespaceAndNewlineCharacterSet)
MUTABLE(newlineCharacterSet)
MUTABLE(decimalDigitCharacterSet)
MUTABLE(letterCharacterSet)
MUTABLE(lowercaseLetterCharacterSet)
MUTABLE(uppercaseLetterCharacterSet)
MUTABLE(capitalizedLetterCharacterSet)
MUTABLE(nonBaseCharacterSet)
MUTABLE(alphanumericCharacterSet)
MUTABLE(decomposableCharacterSet)
MUTABLE(illegalCharacterSet)
MUTABLE(punctuationCharacterSet)
MUTABLE(symbolCharacterSet)
@end

// ---- CoreFoundation's functions ----

typedef struct {
    NSInteger location, length;
} CFRange;
static NSRange range_of(CFRange range) { return NSMakeRange((NSUInteger)range.location, (NSUInteger)range.length); }
#define NEW(object) ((__bridge_retained const void *)(object))

EXPORT const void *CFCharacterSetGetPredefined(NSInteger name) {
    NSCharacterSet *sets[] = {
        [NSCharacterSet controlCharacterSet],         [NSCharacterSet whitespaceCharacterSet],
        [NSCharacterSet whitespaceAndNewlineCharacterSet], [NSCharacterSet decimalDigitCharacterSet],
        [NSCharacterSet letterCharacterSet],          [NSCharacterSet lowercaseLetterCharacterSet],
        [NSCharacterSet uppercaseLetterCharacterSet], [NSCharacterSet nonBaseCharacterSet],
        [NSCharacterSet decomposableCharacterSet],    [NSCharacterSet alphanumericCharacterSet],
        [NSCharacterSet punctuationCharacterSet],     [NSCharacterSet illegalCharacterSet],
        [NSCharacterSet capitalizedLetterCharacterSet], [NSCharacterSet symbolCharacterSet],
        [NSCharacterSet newlineCharacterSet],
    };
    if (name < 1 || name > (NSInteger)(sizeof sets / sizeof *sets)) return NULL;
    return (__bridge const void *)sets[name - 1]; // it lives forever
}
EXPORT const void *CFCharacterSetCreateWithCharactersInRange(const void *allocator, CFRange range) {
    return NEW([NSCharacterSet characterSetWithRange:range_of(range)]);
}
EXPORT const void *CFCharacterSetCreateWithCharactersInString(const void *allocator, NSString *string) {
    return NEW([NSCharacterSet characterSetWithCharactersInString:string]);
}
EXPORT const void *CFCharacterSetCreateWithBitmapRepresentation(const void *allocator, NSData *data) {
    return NEW([NSCharacterSet characterSetWithBitmapRepresentation:data]);
}
EXPORT const void *CFCharacterSetCreateInvertedSet(const void *allocator, NSCharacterSet *set) {
    return NEW(set.invertedSet);
}
EXPORT const void *CFCharacterSetCreateMutable(const void *allocator) { return NEW([NSMutableCharacterSet new]); }
EXPORT const void *CFCharacterSetCreateCopy(const void *allocator, NSCharacterSet *set) { return NEW([set copy]); }
EXPORT const void *CFCharacterSetCreateMutableCopy(const void *allocator, NSCharacterSet *set) {
    return NEW([set mutableCopy]);
}
EXPORT const void *CFCharacterSetCreateBitmapRepresentation(const void *allocator, NSCharacterSet *set) {
    return NEW(set.bitmapRepresentation);
}
EXPORT BOOL CFCharacterSetIsSupersetOfSet(NSCharacterSet *set, NSCharacterSet *other) { return [set isSupersetOfSet:other]; }
EXPORT BOOL CFCharacterSetHasMemberInPlane(NSCharacterSet *set, NSInteger plane) {
    return plane >= 0 && plane < PLANES && [set hasMemberInPlane:(uint8_t)plane];
}
EXPORT BOOL CFCharacterSetIsCharacterMember(NSCharacterSet *set, unichar unit) { return [set characterIsMember:unit]; }
EXPORT BOOL CFCharacterSetIsLongCharacterMember(NSCharacterSet *set, unsigned c) { return [set longCharacterIsMember:c]; }
EXPORT void CFCharacterSetAddCharactersInRange(NSMutableCharacterSet *set, CFRange range) {
    [set addCharactersInRange:range_of(range)];
}
EXPORT void CFCharacterSetRemoveCharactersInRange(NSMutableCharacterSet *set, CFRange range) {
    [set removeCharactersInRange:range_of(range)];
}
EXPORT void CFCharacterSetAddCharactersInString(NSMutableCharacterSet *set, NSString *string) {
    [set addCharactersInString:string];
}
EXPORT void CFCharacterSetRemoveCharactersInString(NSMutableCharacterSet *set, NSString *string) {
    [set removeCharactersInString:string];
}
EXPORT void CFCharacterSetUnion(NSMutableCharacterSet *set, NSCharacterSet *other) { [set formUnionWithCharacterSet:other]; }
EXPORT void CFCharacterSetIntersect(NSMutableCharacterSet *set, NSCharacterSet *other) {
    [set formIntersectionWithCharacterSet:other];
}
EXPORT void CFCharacterSetInvert(NSMutableCharacterSet *set) { [set invert]; }
