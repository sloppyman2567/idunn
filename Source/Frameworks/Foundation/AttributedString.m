// NSAttributedString: text, and dictionaries of attributes for its parts. A program's own
// class only has `string` and `attributesAtIndex:effectiveRange:`, and for changes
// `replaceCharactersInRange:withString:` and `setAttributes:range:`. All other methods lead
// to these.
#include "Foundation.h"

// Text that belongs to an attributed string and changes it.
@interface IdunnAttributedText : NSMutableString {
    @package
    NSMutableAttributedString *owner;
}
@end

static void check_range(NSAttributedString *string, NSRange range) {
    NSUInteger length = string.length;
    if (range.location <= length && range.length <= length - range.location) return;
    [NSException raise:NSRangeException format:@"%@ is outside of the %lu characters", NSStringFromRange(range), length];
}
static BOOL is_equal(id left, id right) { return left == right || [left isEqual:right]; }

@implementation NSAttributedString {
    @package
    NSString *text;             // an NSMutableString if this can change
    NSMutableArray *attributes; // of each run
    NSUInteger *ends;           // where each run ends
    NSUInteger room;            // for so many ends
}
- (instancetype)initWithString:(NSString *)string attributes:(NSDictionary *)dictionary {
    if (!string) [NSException raise:NSInvalidArgumentException format:@"the string is nil"];
    if (!(self = [super init])) return nil;
    text = [self isKindOfClass:[NSMutableAttributedString class]] ? [string mutableCopy] : [string copy];
    attributes = [NSMutableArray array];
    if (text.length) [self replaceRunsIn:NSMakeRange(0, 0) with:dictionary ? [dictionary copy] : @{} length:text.length];
    return self;
}
- (instancetype)initWithString:(NSString *)string {
    return [self initWithString:string attributes:nil];
}
- (instancetype)init {
    return [self initWithString:@"" attributes:nil];
}
- (instancetype)initWithAttributedString:(NSAttributedString *)other {
    if (!(self = [self initWithString:other ? other.string : @"" attributes:nil])) return nil;
    NSRange range;
    for (NSUInteger at = 0, length = other.length; at < length; at = NSMaxRange(range)) {
        NSDictionary *dictionary = [other attributesAtIndex:at effectiveRange:&range];
        if (dictionary.count) [self replaceRunsIn:range with:[dictionary copy] length:range.length];
    }
    return self;
}
- (void)dealloc {
    free(ends);
}

// ---- Runs ----

// The run with this character. There is one after the last if the character is the end.
- (NSUInteger)runAt:(NSUInteger)index {
    NSUInteger low = 0, high = attributes.count;
    while (low < high) {
        NSUInteger middle = (low + high) / 2;
        if (ends[middle] > index) high = middle;
        else low = middle + 1;
    }
    return low;
}
// `length` characters with these attributes take the place of the range. Neighbours with
// equal attributes become one run.
- (void)replaceRunsIn:(NSRange)range with:(NSDictionary *)dictionary length:(NSUInteger)length {
    NSUInteger count = attributes.count, first = [self runAt:range.location], last = [self runAt:NSMaxRange(range)];
    if (first) first--; // the one before can be equal
    NSUInteger after = last < count ? last + 1 : count;
    // What stays of the runs from `first` up to `after`, with the new one between.
    NSMutableArray *parts = [NSMutableArray array];
    NSUInteger *part_ends = idunn_allocate((after - first + 2) * sizeof *part_ends), end = first ? ends[first - 1] : 0;
#define ADD(part, size)                                                                                                \
    do {                                                                                                               \
        if (!(size)) break;                                                                                            \
        end += (size);                                                                                                 \
        if (parts.count && is_equal(parts.lastObject, part)) {                                                         \
            part_ends[parts.count - 1] = end;                                                                          \
        } else {                                                                                                       \
            part_ends[parts.count] = end;                                                                              \
            [parts addObject:part];                                                                                    \
        }                                                                                                              \
    } while (0)
    for (NSUInteger run = first, start = end; run < after && start < range.location; start = ends[run++]) {
        ADD(attributes[run], (ends[run] < range.location ? ends[run] : range.location) - start);
    }
    ADD(dictionary, length);
    for (NSUInteger run = first; run < after; run++) {
        NSUInteger start = run ? ends[run - 1] : 0, from = start > NSMaxRange(range) ? start : NSMaxRange(range);
        if (ends[run] > from) ADD(attributes[run], ends[run] - from);
    }
#undef ADD
    NSUInteger added = parts.count, rest = count - after;
    if (first + added + rest > room) {
        room = 2 * (first + added + rest);
        ends = idunn_grow(ends, room * sizeof *ends);
    }
    memmove(ends + first + added, ends + after, rest * sizeof *ends);
    memcpy(ends + first, part_ends, added * sizeof *ends);
    free(part_ends);
    for (NSUInteger i = first + added; i < first + added + rest; i++) ends[i] += length - range.length;
    [attributes replaceObjectsInRange:NSMakeRange(first, after - first) withObjectsFromArray:parts];
}

// ---- Reading ----

- (NSString *)string {
    return text;
}
- (NSUInteger)length {
    return self.string.length;
}
- (NSDictionary *)attributesAtIndex:(NSUInteger)index effectiveRange:(NSRange *)range {
    NSUInteger run = [self runAt:index];
    if (run == attributes.count) [NSException raise:NSRangeException format:@"%lu is outside of the %lu characters", index, text.length];
    NSUInteger start = run ? ends[run - 1] : 0;
    if (range) *range = NSMakeRange(start, ends[run] - start);
    return attributes[run];
}
- (id)attribute:(NSString *)name atIndex:(NSUInteger)index effectiveRange:(NSRange *)range {
    return name ? [self attributesAtIndex:index effectiveRange:range][name] : nil;
}
// Goes over the parts to both sides as long as `value` of their attributes is equal.
- (id)valueAt:(NSUInteger)index range:(NSRange *)range in:(NSRange)limit of:(id (^)(NSDictionary *))value {
    check_range(self, limit);
    NSRange found, part;
    id result = value([self attributesAtIndex:index effectiveRange:&found]);
    if (!range) return result;
    while (found.location > limit.location && is_equal(value([self attributesAtIndex:found.location - 1 effectiveRange:&part]), result)) {
        found = NSUnionRange(found, part);
    }
    while (NSMaxRange(found) < NSMaxRange(limit) && is_equal(value([self attributesAtIndex:NSMaxRange(found) effectiveRange:&part]), result)) {
        found = NSUnionRange(found, part);
    }
    *range = NSIntersectionRange(found, limit);
    return result;
}
- (NSDictionary *)attributesAtIndex:(NSUInteger)index longestEffectiveRange:(NSRange *)range inRange:(NSRange)limit {
    return [self valueAt:index range:range in:limit of:^id(NSDictionary *all) { return all; }];
}
- (id)attribute:(NSString *)name atIndex:(NSUInteger)index longestEffectiveRange:(NSRange *)range inRange:(NSRange)limit {
    return [self valueAt:index range:range in:limit of:^id(NSDictionary *all) { return name ? all[name] : nil; }];
}
- (NSAttributedString *)attributedSubstringFromRange:(NSRange)range {
    check_range(self, range);
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] initWithString:[self.string substringWithRange:range]];
    NSRange part;
    for (NSUInteger at = range.location; at < NSMaxRange(range); at = NSMaxRange(part)) {
        NSDictionary *dictionary = [self attributesAtIndex:at effectiveRange:&part];
        NSRange inside = NSIntersectionRange(part, range);
        [result setAttributes:dictionary range:NSMakeRange(inside.location - range.location, inside.length)];
    }
    return [result copy];
}
// The block may change the string in the range that it gets.
- (void)goOver:(NSRange)range options:(NSAttributedStringEnumerationOptions)options with:(NSRange (^)(NSUInteger, NSRange, BOOL *))visit {
    check_range(self, range);
    BOOL stop = NO, is_reverse = options & NSAttributedStringEnumerationReverse;
    while (range.length && !stop) {
        NSUInteger length = self.length;
        NSRange done = visit(is_reverse ? NSMaxRange(range) - 1 : range.location, range, &stop);
        done = NSIntersectionRange(done, range);
        NSUInteger left = range.length - done.length;
        range = NSMakeRange(is_reverse ? range.location : NSMaxRange(done) + self.length - length, left);
    }
}
- (void)enumerateAttributesInRange:(NSRange)range
                           options:(NSAttributedStringEnumerationOptions)options
                        usingBlock:(void (^)(NSDictionary *, NSRange, BOOL *))block {
    [self goOver:range options:options with:^NSRange(NSUInteger index, NSRange limit, BOOL *stop) {
        NSRange part;
        BOOL is_short = options & NSAttributedStringEnumerationLongestEffectiveRangeNotRequired;
        NSDictionary *all = is_short ? [self attributesAtIndex:index effectiveRange:&part]
                                     : [self attributesAtIndex:index longestEffectiveRange:&part inRange:limit];
        part = NSIntersectionRange(part, limit);
        block(all, part, stop);
        return part;
    }];
}
- (void)enumerateAttribute:(NSString *)name
                   inRange:(NSRange)range
                   options:(NSAttributedStringEnumerationOptions)options
                usingBlock:(void (^)(id, NSRange, BOOL *))block {
    [self goOver:range options:options with:^NSRange(NSUInteger index, NSRange limit, BOOL *stop) {
        NSRange part;
        BOOL is_short = options & NSAttributedStringEnumerationLongestEffectiveRangeNotRequired;
        id value = is_short ? [self attribute:name atIndex:index effectiveRange:&part]
                            : [self attribute:name atIndex:index longestEffectiveRange:&part inRange:limit];
        part = NSIntersectionRange(part, limit);
        block(value, part, stop);
        return part;
    }];
}

- (BOOL)isEqualToAttributedString:(NSAttributedString *)other {
    if (self == other) return YES;
    if (!other || ![self.string isEqualToString:other.string]) return NO;
    NSRange left, right;
    for (NSUInteger at = 0, length = self.length; at < length; at = NSMaxRange(NSIntersectionRange(left, right))) {
        if (!is_equal([self attributesAtIndex:at effectiveRange:&left], [other attributesAtIndex:at effectiveRange:&right])) return NO;
    }
    return YES;
}
- (BOOL)isEqual:(id)other {
    return [other isKindOfClass:[NSAttributedString class]] && [self isEqualToAttributedString:other];
}
- (NSUInteger)hash {
    return self.string.hash;
}
- (NSString *)description {
    NSMutableString *result = [NSMutableString string];
    [self enumerateAttributesInRange:NSMakeRange(0, self.length) options:0 usingBlock:^(NSDictionary *all, NSRange range, BOOL *stop) {
        [result appendFormat:@"%@{\n", [self.string substringWithRange:range]];
        for (NSString *name in [all.allKeys sortedArrayUsingSelector:@selector(compare:)]) [result appendFormat:@"    %@ = %@;\n", name, all[name]];
        [result appendString:@"}"];
    }];
    return result;
}
- (id)copyWithZone:(void *)zone {
    return [self isKindOfClass:[NSMutableAttributedString class]] ? [[NSAttributedString alloc] initWithAttributedString:self] : self;
}
- (id)mutableCopyWithZone:(void *)zone {
    return [[NSMutableAttributedString alloc] initWithAttributedString:self];
}
@end

@implementation NSMutableAttributedString
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string {
    check_range(self, range);
    NSUInteger length = string.length;
    // New text looks like the first character that it replaces, or else like the one before
    // it, or after it.
    NSUInteger like = range.length || !range.location ? range.location : range.location - 1;
    NSDictionary *dictionary = like < text.length ? [self attributesAtIndex:like effectiveRange:NULL] : @{};
    [(NSMutableString *)text replaceCharactersInRange:range withString:string];
    [self replaceRunsIn:range with:dictionary length:length];
}
- (void)setAttributes:(NSDictionary *)dictionary range:(NSRange)range {
    check_range(self, range);
    if (range.length) [self replaceRunsIn:range with:dictionary ? [dictionary copy] : @{} length:range.length];
}

- (NSMutableString *)mutableString {
    IdunnAttributedText *result = [IdunnAttributedText new];
    result->owner = self;
    return result;
}
- (void)change:(NSRange)range with:(void (^)(NSMutableDictionary *))change {
    check_range(self, range);
    NSRange part;
    for (NSUInteger at = range.location; at < NSMaxRange(range); at = NSMaxRange(part)) {
        NSMutableDictionary *all = [[self attributesAtIndex:at effectiveRange:&part] mutableCopy];
        change(all);
        part = NSIntersectionRange(part, range);
        [self setAttributes:all range:part];
    }
}
- (void)addAttribute:(NSString *)name value:(id)value range:(NSRange)range {
    if (!name || !value) [NSException raise:NSInvalidArgumentException format:@"the %@ is nil", name ? @"value" : @"name"];
    [self change:range with:^(NSMutableDictionary *all) { all[name] = value; }];
}
- (void)addAttributes:(NSDictionary *)dictionary range:(NSRange)range {
    [self change:range with:^(NSMutableDictionary *all) { [all addEntriesFromDictionary:dictionary]; }];
}
- (void)removeAttribute:(NSString *)name range:(NSRange)range {
    [self change:range with:^(NSMutableDictionary *all) { [all removeObjectForKey:name]; }];
}
- (void)replaceCharactersInRange:(NSRange)range withAttributedString:(NSAttributedString *)string {
    string = [string copy]; // it can be this one
    [self beginEditing];
    [self replaceCharactersInRange:range withString:string ? string.string : @""];
    NSRange part;
    for (NSUInteger at = 0, length = string.length; at < length; at = NSMaxRange(part)) {
        NSDictionary *dictionary = [string attributesAtIndex:at effectiveRange:&part];
        [self setAttributes:dictionary range:NSMakeRange(range.location + part.location, part.length)];
    }
    [self endEditing];
}
- (void)insertAttributedString:(NSAttributedString *)string atIndex:(NSUInteger)index {
    [self replaceCharactersInRange:NSMakeRange(index, 0) withAttributedString:string];
}
- (void)appendAttributedString:(NSAttributedString *)string {
    [self replaceCharactersInRange:NSMakeRange(self.length, 0) withAttributedString:string];
}
- (void)deleteCharactersInRange:(NSRange)range {
    [self replaceCharactersInRange:range withString:@""];
}
- (void)setAttributedString:(NSAttributedString *)string {
    [self replaceCharactersInRange:NSMakeRange(0, self.length) withAttributedString:string];
}
// For classes that lay out text.
- (void)beginEditing {
}
- (void)endEditing {
}
@end

@implementation IdunnAttributedText
- (NSUInteger)length {
    return owner.string.length;
}
- (unichar)characterAtIndex:(NSUInteger)index {
    return [owner.string characterAtIndex:index];
}
- (void)getCharacters:(unichar *)characters range:(NSRange)range {
    [owner.string getCharacters:characters range:range];
}
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string {
    [owner replaceCharactersInRange:range withString:string];
}
@end
