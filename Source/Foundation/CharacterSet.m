// NSCharacterSet, for the characters that fit into one UTF-16 unit.
#include "Text.h"

@interface NSCharacterSet () {
    BOOL (*rule)(unichar unit); // or:
    unsigned char *bits;
    BOOL inverted;
}
@end

static BOOL is_space(unichar c) {
    return c == ' ' || c == '\t' || c == 0xa0 || c == 0x1680 || (c >= 0x2000 && c <= 0x200b) ||
           c == 0x202f || c == 0x205f || c == 0x3000;
}
static BOOL is_newline(unichar c) {
    return (c >= '\n' && c <= '\r') || c == 0x85 || c == 0x2028 || c == 0x2029;
}
static BOOL is_space_or_newline(unichar c) { return is_space(c) || is_newline(c); }
static BOOL is_digit(unichar c) { return c >= '0' && c <= '9'; }
// The letters that Text.h's functions know, and the larger blocks of others.
static BOOL is_letter(unichar c) {
    if (c < 0x80) return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
    if (c < 0xc0) return c == 0xaa || c == 0xb5 || c == 0xba;
    return (c <= 0x24f && c != 0xd7 && c != 0xf7) || (c >= 0x386 && c <= 0x52f && c != 0x387) ||
           (c >= 0x5d0 && c <= 0x5ea) || (c >= 0x620 && c <= 0x64a) || (c >= 0x1e00 && c <= 0x1fff) ||
           (c >= 0x3041 && c <= 0x30ff) || (c >= 0x3400 && c <= 0x9fff) || (c >= 0xac00 && c <= 0xd7a3);
}
static BOOL is_letter_or_digit(unichar c) { return is_letter(c) || is_digit(c); }

@implementation NSCharacterSet
static NSCharacterSet *with_rule(BOOL (*rule)(unichar)) {
    NSCharacterSet *set = [NSCharacterSet new];
    set->rule = rule;
    return set;
}
+ (NSCharacterSet *)whitespaceCharacterSet {
    return with_rule(is_space);
}
+ (NSCharacterSet *)newlineCharacterSet {
    return with_rule(is_newline);
}
+ (NSCharacterSet *)whitespaceAndNewlineCharacterSet {
    return with_rule(is_space_or_newline);
}
+ (NSCharacterSet *)decimalDigitCharacterSet {
    return with_rule(is_digit);
}
+ (NSCharacterSet *)letterCharacterSet {
    return with_rule(is_letter);
}
+ (NSCharacterSet *)alphanumericCharacterSet {
    return with_rule(is_letter_or_digit);
}
+ (NSCharacterSet *)characterSetWithCharactersInString:(NSString *)string {
    NSCharacterSet *set = [NSCharacterSet new];
    set->bits = idunn_allocate(8192);
    OPEN(string, text);
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar unit = idunn_unit(&text, i);
        set->bits[unit >> 3] |= (unsigned char)(1 << (unit & 7));
    }
    return set;
}
+ (NSCharacterSet *)characterSetWithRange:(NSRange)range {
    NSCharacterSet *set = [NSCharacterSet new];
    set->bits = idunn_allocate(8192);
    for (NSUInteger i = range.location; i < 0x10000 && i - range.location < range.length; i++) {
        set->bits[i >> 3] |= (unsigned char)(1 << (i & 7));
    }
    return set;
}
- (void)dealloc {
    free(bits);
}
- (NSCharacterSet *)invertedSet {
    NSCharacterSet *set = [NSCharacterSet new];
    set->rule = rule;
    set->inverted = !inverted;
    if (bits) {
        set->bits = idunn_allocate(8192);
        memcpy(set->bits, bits, 8192);
    }
    return set;
}
- (BOOL)characterIsMember:(unichar)unit {
    BOOL is_member = rule ? rule(unit) : bits && bits[unit >> 3] >> (unit & 7) & 1;
    return is_member != inverted;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end
