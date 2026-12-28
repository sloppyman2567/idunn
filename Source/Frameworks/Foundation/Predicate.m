// NSPredicate: conditions for objects, and filtering with them.
#include "Predicate.h"

static void fail(NSString *format, ...) __attribute__((noreturn));
static void fail(NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *reason = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    [NSException raise:NSInvalidArgumentException format:@"%@", reason];
    abort();
}

// Always yes or no, or what a block says.
@interface IdunnPredicate : NSPredicate {
    @package
    BOOL value;
    BOOL (^block)(id object, NSDictionary *variables);
}
@end
@implementation IdunnPredicate
- (BOOL)evaluateWithObject:(id)object substitutionVariables:(NSDictionary *)variables {
    return block ? block(object, variables) : value;
}
- (NSString *)predicateFormat {
    if (block) return @"BLOCKPREDICATE";
    return value ? @"TRUEPREDICATE" : @"FALSEPREDICATE";
}
- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:[IdunnPredicate class]]) return NO;
    IdunnPredicate *other = object;
    return block == other->block && value == other->value;
}
- (NSUInteger)hash {
    return value;
}
@end

@implementation NSPredicate
+ (NSPredicate *)predicateWithFormat:(NSString *)format, ... {
    va_list list;
    va_start(list, format);
    NSPredicate *result = [self predicateWithFormat:format arguments:list];
    va_end(list);
    return result;
}
+ (NSPredicate *)predicateWithFormat:(NSString *)format arguments:(va_list)list {
    return idunn_parse_format(format, nil, &list, NO);
}
+ (NSPredicate *)predicateWithFormat:(NSString *)format argumentArray:(NSArray *)arguments {
    return idunn_parse_format(format, arguments ? arguments : @[], NULL, NO);
}
+ (NSPredicate *)predicateWithValue:(BOOL)value {
    IdunnPredicate *result = [IdunnPredicate new];
    result->value = value;
    return result;
}
+ (NSPredicate *)predicateWithBlock:(BOOL (^)(id object, NSDictionary *variables))block {
    IdunnPredicate *result = [IdunnPredicate new];
    result->block = [block copy];
    return result;
}
- (BOOL)evaluateWithObject:(id)object {
    return [self evaluateWithObject:object substitutionVariables:nil];
}
- (BOOL)evaluateWithObject:(id)object substitutionVariables:(NSDictionary *)variables {
    fail(@"%@ is an abstract predicate", self.class);
}
- (instancetype)predicateWithSubstitutionVariables:(NSDictionary *)variables {
    return self;
}
- (void)allowEvaluation {
}
- (NSString *)predicateFormat {
    return @"";
}
- (NSString *)description {
    return self.predicateFormat;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end

// ---- Compounds ----

@implementation NSCompoundPredicate
- (instancetype)initWithType:(NSCompoundPredicateType)type subpredicates:(NSArray *)subpredicates {
    if (!(self = [super init])) return nil;
    _compoundPredicateType = type;
    _subpredicates = [subpredicates copy];
    return self;
}
+ (NSCompoundPredicate *)andPredicateWithSubpredicates:(NSArray *)subpredicates {
    return [[self alloc] initWithType:NSAndPredicateType subpredicates:subpredicates];
}
+ (NSCompoundPredicate *)orPredicateWithSubpredicates:(NSArray *)subpredicates {
    return [[self alloc] initWithType:NSOrPredicateType subpredicates:subpredicates];
}
+ (NSCompoundPredicate *)notPredicateWithSubpredicate:(NSPredicate *)predicate {
    return [[self alloc] initWithType:NSNotPredicateType subpredicates:@[predicate]];
}
- (BOOL)evaluateWithObject:(id)object substitutionVariables:(NSDictionary *)variables {
    // Without any, AND holds and OR does not.
    BOOL is_or = _compoundPredicateType == NSOrPredicateType;
    for (NSPredicate *each in _subpredicates) {
        BOOL holds = [each evaluateWithObject:object substitutionVariables:variables];
        if (_compoundPredicateType == NSNotPredicateType) return !holds;
        if (holds == is_or) return is_or;
    }
    return !is_or;
}
- (instancetype)predicateWithSubstitutionVariables:(NSDictionary *)variables {
    NSMutableArray *replaced = [NSMutableArray array];
    for (NSPredicate *each in _subpredicates) [replaced addObject:[each predicateWithSubstitutionVariables:variables]];
    return [[NSCompoundPredicate alloc] initWithType:_compoundPredicateType subpredicates:replaced];
}
- (NSString *)predicateFormat {
    if (!_subpredicates.count) return _compoundPredicateType == NSOrPredicateType ? @"FALSEPREDICATE" : @"TRUEPREDICATE";
    NSMutableArray *texts = [NSMutableArray array];
    for (NSPredicate *each in _subpredicates) {
        BOOL is_compound = [each isKindOfClass:[NSCompoundPredicate class]] && [(NSCompoundPredicate *)each subpredicates].count > 1;
        [texts addObject:is_compound ? [NSString stringWithFormat:@"(%@)", each.predicateFormat] : each.predicateFormat];
    }
    if (_compoundPredicateType == NSNotPredicateType) return [@"NOT " stringByAppendingString:texts[0]];
    return [texts componentsJoinedByString:_compoundPredicateType == NSOrPredicateType ? @" OR " : @" AND "];
}
- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:[NSCompoundPredicate class]]) return NO;
    NSCompoundPredicate *other = object;
    return _compoundPredicateType == other.compoundPredicateType && [_subpredicates isEqual:other.subpredicates];
}
- (NSUInteger)hash {
    return _compoundPredicateType * 31 + _subpredicates.count;
}
@end

// ---- Comparisons ----

static id without_null(id value) { return value == [NSNull null] ? nil : value; }

// Texts as the options want them compared.
static NSString *fold(NSString *text, NSUInteger options) {
    NSUInteger folding = 0;
    if (options & NSCaseInsensitivePredicateOption) folding |= NSCaseInsensitiveSearch;
    if (options & NSDiacriticInsensitivePredicateOption) folding |= NSDiacriticInsensitiveSearch;
    return folding ? [text stringByFoldingWithOptions:folding locale:nil] : text;
}
static BOOL is_text(id value) { return [value isKindOfClass:[NSString class]]; }

static BOOL are_equal(id left, id right, NSUInteger options) {
    if (!left || !right) return left == right;
    if (options && is_text(left) && is_text(right)) return [fold(left, options) isEqualToString:fold(right, options)];
    return [left isEqual:right];
}

static NSComparisonResult order(id left, id right, NSUInteger options) {
    if (is_text(left) && is_text(right)) return [fold(left, options) compare:fold(right, options)];
    // Our own classes only compare with their own kind.
    for (Class kind in @[[NSString class], [NSNumber class], [NSDate class]]) {
        if ([left isKindOfClass:kind] != [right isKindOfClass:kind]) fail(@"%@ and %@ have no order", left, right);
    }
    if (![left respondsToSelector:@selector(compare:)]) fail(@"%@ has no order, because it has no compare:", left);
    return [left compare:right];
}

// * is any text and ? one character. A backslash takes away their meaning.
static BOOL is_like(NSString *string, NSString *pattern) {
    NSUInteger length = string.length, size = pattern.length, at = 0, next = 0, star = NSNotFound, resume = 0;
    while (at < length) {
        unichar wanted = next < size ? [pattern characterAtIndex:next] : 0;
        BOOL is_escaped = next + 1 < size && wanted == '\\';
        if (is_escaped) wanted = [pattern characterAtIndex:next + 1];
        if (next < size && !is_escaped && wanted == '*') {
            star = next++;
            resume = at;
        } else if (next < size && ((!is_escaped && wanted == '?') || wanted == [string characterAtIndex:at])) {
            next += is_escaped ? 2 : 1;
            at++;
        } else if (star != NSNotFound) {
            // The last star takes one more.
            next = star + 1;
            at = ++resume;
        } else {
            return NO;
        }
    }
    while (next < size && [pattern characterAtIndex:next] == '*') next++;
    return next == size;
}

static BOOL matches(NSString *string, NSString *pattern, NSUInteger options) {
    static NSCache *known;
    static long once;
    idunn_once(&once, ^{
        known = [NSCache new];
    });
    BOOL ignores_case = (options & NSCaseInsensitivePredicateOption) != 0;
    if (options & NSDiacriticInsensitivePredicateOption) {
        string = fold(string, NSDiacriticInsensitivePredicateOption);
        pattern = fold(pattern, NSDiacriticInsensitivePredicateOption);
    }
    NSString *key = [(ignores_case ? @"i" : @"-") stringByAppendingString:pattern];
    NSRegularExpression *expression = [known objectForKey:key];
    if (!expression) {
        // All of the string has to match.
        NSString *whole = [NSString stringWithFormat:@"\\A(?:%@)\\z", pattern];
        enum { NSRegularExpressionCaseInsensitive = 1 };
        expression = [NSRegularExpression regularExpressionWithPattern:whole options:ignores_case ? NSRegularExpressionCaseInsensitive : 0 error:NULL];
        if (!expression) fail(@"Can't do regex matching with the pattern %@", pattern);
        [known setObject:expression forKey:key];
    }
    return [expression rangeOfFirstMatchInString:string options:0 range:NSMakeRange(0, string.length)].location != NSNotFound;
}

static BOOL contains(id collection, id object, NSUInteger options) {
    if (!collection) return NO;
    if (is_text(collection)) {
        if (!object) return NO;
        if (!is_text(object)) fail(@"Can't look for %@ in a string", object);
        return [fold(collection, options) rangeOfString:fold(object, options)].location != NSNotFound;
    }
    NSArray *all = idunn_elements(collection);
    if (!all) fail(@"Can't look for %@ in %@, which is not a collection", object, collection);
    for (id each in all) {
        if (are_equal(without_null(each), object, options)) return YES;
    }
    return NO;
}

static BOOL compare(NSPredicateOperatorType type, id left, id right, NSUInteger options) {
    left = without_null(left);
    right = without_null(right);
    // The program has already folded its strings.
    if (options & NSNormalizedPredicateOption) options = 0;
    switch (type) {
    case NSEqualToPredicateOperatorType: return are_equal(left, right, options);
    case NSNotEqualToPredicateOperatorType: return !are_equal(left, right, options);
    case NSInPredicateOperatorType: return contains(right, left, options);
    case NSContainsPredicateOperatorType: return contains(left, right, options);
    default: break;
    }
    // Apple: "A comparison predicate does not match any value with null except null".
    if (!left || !right) return NO;
    switch (type) {
    case NSLessThanPredicateOperatorType: return order(left, right, options) < 0;
    case NSLessThanOrEqualToPredicateOperatorType: return order(left, right, options) <= 0;
    case NSGreaterThanPredicateOperatorType: return order(left, right, options) > 0;
    case NSGreaterThanOrEqualToPredicateOperatorType: return order(left, right, options) >= 0;
    case NSBetweenPredicateOperatorType: {
        NSArray *bounds = [right isKindOfClass:[NSArray class]] ? right : nil;
        if (bounds.count != 2) fail(@"BETWEEN needs an array of two values, not %@", right);
        id lower = without_null(bounds[0]), upper = without_null(bounds[1]);
        return lower && upper && order(lower, left, options) <= 0 && order(left, upper, options) <= 0;
    }
    default: break;
    }
    if (!is_text(left) || !is_text(right)) fail(@"Can't compare %@ and %@ as strings", left, right);
    if (type == NSMatchesPredicateOperatorType) return matches(left, right, options);
    left = fold(left, options);
    right = fold(right, options);
    switch (type) {
    case NSLikePredicateOperatorType: return is_like(left, right);
    case NSBeginsWithPredicateOperatorType: return [left hasPrefix:right];
    case NSEndsWithPredicateOperatorType: return [left hasSuffix:right];
    default: fail(@"Unknown operator %lu in a predicate", type);
    }
}

@implementation NSComparisonPredicate
+ (NSComparisonPredicate *)predicateWithLeftExpression:(NSExpression *)left
                                       rightExpression:(NSExpression *)right
                                              modifier:(NSComparisonPredicateModifier)modifier
                                                  type:(NSPredicateOperatorType)type
                                               options:(NSComparisonPredicateOptions)options {
    return [[self alloc] initWithLeftExpression:left rightExpression:right modifier:modifier type:type options:options];
}
- (instancetype)initWithLeftExpression:(NSExpression *)left
                       rightExpression:(NSExpression *)right
                              modifier:(NSComparisonPredicateModifier)modifier
                                  type:(NSPredicateOperatorType)type
                               options:(NSComparisonPredicateOptions)options {
    if (!(self = [super init])) return nil;
    _leftExpression = left;
    _rightExpression = right;
    _comparisonPredicateModifier = modifier;
    _predicateOperatorType = type;
    _options = options;
    return self;
}
+ (NSComparisonPredicate *)predicateWithLeftExpression:(NSExpression *)left rightExpression:(NSExpression *)right customSelector:(SEL)selector {
    return [[self alloc] initWithLeftExpression:left rightExpression:right customSelector:selector];
}
- (instancetype)initWithLeftExpression:(NSExpression *)left rightExpression:(NSExpression *)right customSelector:(SEL)selector {
    self = [self initWithLeftExpression:left rightExpression:right modifier:NSDirectPredicateModifier type:NSCustomSelectorPredicateOperatorType options:0];
    if (self) _customSelector = selector;
    return self;
}
- (BOOL)compare:(id)left with:(id)right {
    if (_predicateOperatorType != NSCustomSelectorPredicateOperatorType) return compare(_predicateOperatorType, left, right, _options);
    return ((BOOL (*)(id, SEL, id))objc_msgSend)(left, _customSelector, right);
}
- (BOOL)evaluateWithObject:(id)object substitutionVariables:(NSDictionary *)variables {
    NSMutableDictionary *context = [variables isKindOfClass:[NSMutableDictionary class]] ? (NSMutableDictionary *)variables : [variables mutableCopy];
    id left = [_leftExpression expressionValueWithObject:object context:context];
    id right = [_rightExpression expressionValueWithObject:object context:context];
    if (_comparisonPredicateModifier == NSDirectPredicateModifier) return [self compare:left with:right];
    BOOL is_any = _comparisonPredicateModifier == NSAnyPredicateModifier;
    NSArray *all = idunn_elements(left);
    if (without_null(left) && !all) fail(@"The left side of ANY or ALL must be a collection, not %@", left);
    for (id each in all) {
        if ([self compare:each with:right] == is_any) return is_any;
    }
    return !is_any;
}
- (instancetype)predicateWithSubstitutionVariables:(NSDictionary *)variables {
    NSComparisonPredicate *result = [[NSComparisonPredicate alloc] initWithLeftExpression:[_leftExpression idunnReplaceVariables:variables]
                                                                          rightExpression:[_rightExpression idunnReplaceVariables:variables]
                                                                                 modifier:_comparisonPredicateModifier
                                                                                     type:_predicateOperatorType
                                                                                  options:_options];
    result->_customSelector = _customSelector;
    return result;
}
- (NSString *)predicateFormat {
    static const char *const names[] = {"<", "<=", ">", ">=", "==", "!=", "MATCHES", "LIKE", "BEGINSWITH", "ENDSWITH", "IN"};
    NSString *name = _predicateOperatorType < sizeof names / sizeof *names           ? @(names[_predicateOperatorType])
                     : _predicateOperatorType == NSContainsPredicateOperatorType     ? @"CONTAINS"
                     : _predicateOperatorType == NSBetweenPredicateOperatorType      ? @"BETWEEN"
                                                                                     : NSStringFromSelector(_customSelector);
    NSMutableString *options = [NSMutableString string];
    if (_options & NSCaseInsensitivePredicateOption) [options appendString:@"c"];
    if (_options & NSDiacriticInsensitivePredicateOption) [options appendString:@"d"];
    if (_options & NSNormalizedPredicateOption) [options appendString:@"n"];
    if (options.length) name = [NSString stringWithFormat:@"%@[%@]", name, options];
    static const char *const modifiers[] = {"", "ALL ", "ANY "};
    return [NSString stringWithFormat:@"%s%@ %@ %@", modifiers[_comparisonPredicateModifier % 3], _leftExpression, name, _rightExpression];
}
- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:[NSComparisonPredicate class]]) return NO;
    NSComparisonPredicate *other = object;
    return _predicateOperatorType == other.predicateOperatorType && _options == other.options &&
           _comparisonPredicateModifier == other.comparisonPredicateModifier && _customSelector == other.customSelector &&
           [_leftExpression isEqual:other.leftExpression] && [_rightExpression isEqual:other.rightExpression];
}
- (NSUInteger)hash {
    return _predicateOperatorType * 31 + _leftExpression.hash + _rightExpression.hash;
}
@end

// ---- Filters ----

@implementation NSArray (Predicates)
- (NSArray *)filteredArrayUsingPredicate:(NSPredicate *)predicate {
    NSMutableArray *kept = [NSMutableArray array];
    for (id object in self) {
        if ([predicate evaluateWithObject:object]) [kept addObject:object];
    }
    return [kept copy];
}
@end
@implementation NSMutableArray (Predicates)
- (void)filterUsingPredicate:(NSPredicate *)predicate {
    NSArray *kept = [self filteredArrayUsingPredicate:predicate];
    [self removeAllObjects];
    [self addObjectsFromArray:kept];
}
@end
@implementation NSSet (Predicates)
- (NSSet *)filteredSetUsingPredicate:(NSPredicate *)predicate {
    return [NSSet setWithArray:[self.allObjects filteredArrayUsingPredicate:predicate]];
}
@end
@implementation NSMutableSet (Predicates)
- (void)filterUsingPredicate:(NSPredicate *)predicate {
    for (id object in self.allObjects) {
        if (![predicate evaluateWithObject:object]) [self removeObject:object];
    }
}
@end
