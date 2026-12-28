// NSExpression: the two sides of a comparison in a predicate.
#include "Predicate.h"

double sqrt(double), log(double), log10(double), exp(double), pow(double, double), floor(double), ceil(double), trunc(double),
    fabs(double), fmod(double, double);
uint32_t arc4random_uniform(uint32_t limit);

static void fail(NSString *format, ...) __attribute__((noreturn));
static void fail(NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *reason = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    [NSException raise:NSInvalidArgumentException format:@"%@", reason];
    abort();
}

// ---- Functions ----

static BOOL is_whole(NSNumber *number) {
    char type = *number.objCType;
    return type != 'd' && type != 'f' && ![number isKindOfClass:[NSDecimalNumber class]];
}
static NSNumber *need_number(id value, NSString *function) {
    if (![value isKindOfClass:[NSNumber class]]) fail(@"%@ needs a number, not %@", function, value);
    return value;
}

// Objects for a function over many values: those of the only argument if it is a
// collection, or else all arguments.
static NSArray *all_values(NSArray *arguments) {
    NSArray *values = arguments;
    if (arguments.count == 1) {
        NSArray *inside = idunn_elements(arguments[0]);
        if (inside) values = inside;
    }
    NSMutableArray *known = [NSMutableArray array];
    for (id value in values) {
        id object = [value isKindOfClass:[NSExpression class]] ? [value expressionValueWithObject:nil context:nil] : value;
        if (object && object != [NSNull null]) [known addObject:object];
    }
    return known;
}
static double total(NSArray *values, NSString *name) {
    double sum = 0;
    for (id value in values) sum += need_number(value, name).doubleValue;
    return sum;
}
static id statistic(NSString *name, NSArray *arguments) {
    NSArray *values = all_values(arguments);
    NSUInteger count = values.count;
    if ([name isEqual:@"count:"]) return @(count);
    if ([name isEqual:@"sum:"]) {
        BOOL are_whole = YES;
        long long sum = 0;
        for (id value in values) {
            if (!is_whole(need_number(value, name))) are_whole = NO;
            if (__builtin_add_overflow(sum, [value longLongValue], &sum)) are_whole = NO;
        }
        return are_whole ? @(sum) : @(total(values, name));
    }
    if (!count) return nil;
    NSArray *sorted = [values sortedArrayUsingSelector:@selector(compare:)];
    if ([name isEqual:@"min:"]) return sorted.firstObject;
    if ([name isEqual:@"max:"]) return sorted.lastObject;
    if ([name isEqual:@"average:"]) return @(total(values, name) / (double)count);
    if ([name isEqual:@"median:"]) {
        if (count % 2) return sorted[count / 2];
        return @((need_number(sorted[count / 2 - 1], name).doubleValue + need_number(sorted[count / 2], name).doubleValue) / 2);
    }
    if ([name isEqual:@"stddev:"]) {
        double average = total(values, name) / (double)count, sum = 0;
        for (id value in values) sum += pow([value doubleValue] - average, 2);
        return @(sqrt(sum / (double)count));
    }
    // mode:, with every value that is there most often
    NSMutableArray *modes = [NSMutableArray array];
    NSUInteger most = 0;
    for (NSUInteger i = 0, same; i < count; i += same) {
        for (same = 1; i + same < count && [sorted[i] isEqual:sorted[i + same]];) same++;
        if (same > most) [modes removeAllObjects];
        if (same >= most) [modes addObject:sorted[i]];
        most = same > most ? same : most;
    }
    return modes;
}

static id arithmetic(NSString *name, id left, id right) {
    if (!left || !right) return nil;
    NSNumber *a = need_number(left, name), *b = need_number(right, name);
    BOOL are_whole = is_whole(a) && is_whole(b);
    long long x = a.longLongValue, y = b.longLongValue, whole;
    double p = a.doubleValue, q = b.doubleValue;
    if ([name isEqual:@"add:to:"]) return are_whole && !__builtin_add_overflow(x, y, &whole) ? @(whole) : @(p + q);
    if ([name isEqual:@"from:subtract:"]) return are_whole && !__builtin_sub_overflow(x, y, &whole) ? @(whole) : @(p - q);
    if ([name isEqual:@"multiply:by:"]) return are_whole && !__builtin_mul_overflow(x, y, &whole) ? @(whole) : @(p * q);
    if ([name isEqual:@"raise:toPower:"]) return @(pow(p, q));
    BOOL can_divide = are_whole && y && !(y == -1 && x == __LONG_LONG_MAX__ * -1 - 1);
    if ([name isEqual:@"divide:by:"]) return can_divide ? @(x / y) : @(p / q);
    if ([name isEqual:@"modulus:by:"]) return can_divide ? @(x % y) : @(fmod(p, q));
    if ([name isEqual:@"bitwiseAnd:with:"]) return @(x & y);
    if ([name isEqual:@"bitwiseOr:with:"]) return @(x | y);
    if ([name isEqual:@"bitwiseXor:with:"]) return @(x ^ y);
    if (y < 0 || y > 63) return @0;
    return [name isEqual:@"leftshift:by:"] ? @((long long)((unsigned long long)x << y)) : @(x >> y);
}

static id of_one(NSString *name, id value) {
    if (!value) return nil;
    if ([name isEqual:@"noindex:"]) return value;
    if ([name isEqual:@"uppercase:"] || [name isEqual:@"lowercase:"]) {
        if (![value isKindOfClass:[NSString class]]) fail(@"%@ needs a string, not %@", name, value);
        return [name isEqual:@"uppercase:"] ? [value uppercaseString] : [value lowercaseString];
    }
    NSNumber *number = need_number(value, name);
    if ([name isEqual:@"onesComplement:"]) return @(~number.integerValue);
    if ([name isEqual:@"random:"]) {
        NSInteger limit = number.integerValue;
        return @(limit > 0 ? (NSInteger)arc4random_uniform(limit > __UINT32_MAX__ ? __UINT32_MAX__ : (uint32_t)limit) : 0);
    }
    if (is_whole(number)) {
        if ([name isEqual:@"abs:"]) return number.longLongValue < 0 ? arithmetic(@"from:subtract:", @0, number) : number;
        if ([name isEqual:@"floor:"] || [name isEqual:@"ceiling:"] || [name isEqual:@"trunc:"]) return number;
    }
    static const struct {
        const char *name;
        double (*function)(double);
    } functions[] = {{"sqrt:", sqrt}, {"log:", log10}, {"ln:", log},     {"exp:", exp},
                     {"abs:", fabs},  {"floor:", floor}, {"ceiling:", ceil}, {"trunc:", trunc}};
    for (size_t i = 0; i < sizeof functions / sizeof *functions; i++) {
        if (!strcmp(name.UTF8String, functions[i].name)) return @(functions[i].function(number.doubleValue));
    }
    return nil;
}

// array[index], or dictionary[key]
static id element(id collection, id index) {
    if (!collection) return nil;
    if ([collection isKindOfClass:[NSDictionary class]]) return [collection objectForKey:index];
    NSArray *all = idunn_elements(collection);
    if (!all) fail(@"%@ has no elements", collection);
    if ([index isEqual:@"SIZE"]) return @(all.count);
    if ([index isEqual:@"FIRST"]) return all.firstObject;
    if ([index isEqual:@"LAST"]) return all.lastObject;
    NSInteger number = need_number(index, @"an index").integerValue;
    if (number < 0 || (NSUInteger)number >= all.count) {
        [NSException raise:NSRangeException format:@"index %ld is not in an array of %lu objects", number, all.count];
    }
    return all[(NSUInteger)number];
}

// Apple's functions, with the number of their arguments; -1 for any. The last two are
// only for the parser.
static const struct {
    const char *name;
    int count;
} functions[] = {
    {"average:", -1},       {"sum:", -1},           {"count:", -1},          {"min:", -1},           {"max:", -1},          {"median:", -1},
    {"mode:", -1},          {"stddev:", -1},        {"add:to:", 2},          {"from:subtract:", 2},  {"multiply:by:", 2},   {"divide:by:", 2},
    {"modulus:by:", 2},     {"raise:toPower:", 2},  {"bitwiseAnd:with:", 2}, {"bitwiseOr:with:", 2}, {"bitwiseXor:with:", 2},
    {"leftshift:by:", 2},   {"rightshift:by:", 2},  {"sqrt:", 1},            {"log:", 1},            {"ln:", 1},            {"exp:", 1},
    {"ceiling:", 1},        {"abs:", 1},            {"trunc:", 1},           {"floor:", 1},          {"random:", 1},        {"uppercase:", 1},
    {"lowercase:", 1},      {"onesComplement:", 1}, {"noindex:", 1},         {"random", 0},          {"now", 0},            {"objectFrom:withIndex:", 2},
    {"valueForKeyPath:", 2},
};
static int argument_count(NSString *name) {
    for (size_t i = 0; i < sizeof functions / sizeof *functions; i++) {
        if (!strcmp(name.UTF8String, functions[i].name)) return functions[i].count;
    }
    return -2;
}
BOOL idunn_is_function(NSString *name) { return argument_count(name) != -2; }

static id call(NSString *name, NSArray *values) {
    int count = argument_count(name);
    if (count == -1) return statistic(name, values);
    if (count >= 0 && (NSUInteger)count != values.count) fail(@"%@ needs %d arguments, not %lu", name, count, values.count);
    if (!count) return [name isEqual:@"now"] ? (id)[NSDate date] : @((NSInteger)arc4random_uniform(__INT_MAX__));
    id first = values[0] == [NSNull null] ? nil : values[0];
    if (count == 1) return of_one(name, first);
    id second = values[1] == [NSNull null] ? nil : values[1];
    if ([name isEqual:@"objectFrom:withIndex:"]) return element(first, second);
    if ([name isEqual:@"valueForKeyPath:"]) return [first valueForKeyPath:second];
    return arithmetic(name, first, second);
}

NSArray *idunn_elements(id collection) {
    if ([collection isKindOfClass:[NSArray class]]) return collection;
    if ([collection isKindOfClass:[NSDictionary class]]) return [collection allValues];
    if ([collection respondsToSelector:@selector(allObjects)]) return [collection allObjects];
    return nil;
}

// ---- Expressions ----

@implementation NSExpression {
    NSExpressionType type;
    id value;           // a constant
    NSString *name;     // of a variable, key path or function
    NSArray *arguments; // the parts, which are expressions; nil stands for none
    NSPredicate *predicate;
    id (^block)(id object, NSArray *arguments, NSMutableDictionary *context);
}
static NSExpression *make(NSExpressionType type, id value, NSString *name, NSArray *arguments, NSPredicate *predicate) {
    NSExpression *result = [[NSExpression alloc] initWithExpressionType:type];
    result->value = value;
    result->name = [name copy];
    result->arguments = [arguments copy];
    result->predicate = predicate;
    return result;
}
- (instancetype)initWithExpressionType:(NSExpressionType)kind {
    if ((self = [super init])) type = kind;
    return self;
}
+ (NSExpression *)expressionForConstantValue:(id)object {
    return make(NSConstantValueExpressionType, object, nil, nil, nil);
}
+ (NSExpression *)expressionForEvaluatedObject {
    return make(NSEvaluatedObjectExpressionType, nil, nil, nil, nil);
}
+ (NSExpression *)expressionForVariable:(NSString *)variable {
    return make(NSVariableExpressionType, nil, variable, nil, nil);
}
+ (NSExpression *)expressionForKeyPath:(NSString *)path {
    return make(NSKeyPathExpressionType, nil, path, nil, nil);
}
+ (NSExpression *)expressionForFunction:(NSString *)function arguments:(NSArray *)parameters {
    if (!idunn_is_function(function)) fail(@"Unknown function '%@' in an expression", function);
    return make(NSFunctionExpressionType, nil, function, parameters ? parameters : @[], nil);
}
+ (NSExpression *)expressionForAggregate:(NSArray *)expressions {
    return make(NSAggregateExpressionType, nil, nil, expressions, nil);
}
+ (NSExpression *)expressionForUnionSet:(NSExpression *)left with:(NSExpression *)right {
    return make(NSUnionSetExpressionType, nil, nil, @[left, right], nil);
}
+ (NSExpression *)expressionForIntersectSet:(NSExpression *)left with:(NSExpression *)right {
    return make(NSIntersectSetExpressionType, nil, nil, @[left, right], nil);
}
+ (NSExpression *)expressionForMinusSet:(NSExpression *)left with:(NSExpression *)right {
    return make(NSMinusSetExpressionType, nil, nil, @[left, right], nil);
}
+ (NSExpression *)expressionForSubquery:(NSExpression *)collection usingIteratorVariable:(NSString *)variable predicate:(NSPredicate *)condition {
    return make(NSSubqueryExpressionType, nil, variable, @[collection], condition);
}
+ (NSExpression *)expressionForConditional:(NSPredicate *)condition trueExpression:(NSExpression *)yes falseExpression:(NSExpression *)no {
    return make(NSConditionalExpressionType, nil, nil, @[yes, no], condition);
}
+ (NSExpression *)expressionForBlock:(id (^)(id object, NSArray *arguments, NSMutableDictionary *context))code arguments:(NSArray *)parameters {
    NSExpression *result = make(NSBlockExpressionType, nil, nil, parameters ? parameters : @[], nil);
    result->block = [code copy];
    return result;
}
+ (NSExpression *)expressionWithFormat:(NSString *)format, ... {
    va_list list;
    va_start(list, format);
    NSExpression *result = [self expressionWithFormat:format arguments:list];
    va_end(list);
    return result;
}
+ (NSExpression *)expressionWithFormat:(NSString *)format arguments:(va_list)list {
    return idunn_parse_format(format, nil, &list, YES);
}
+ (NSExpression *)expressionWithFormat:(NSString *)format argumentArray:(NSArray *)list {
    return idunn_parse_format(format, list ? list : @[], NULL, YES);
}

- (NSExpressionType)expressionType {
    return type;
}
// Apple: a property that makes no sense for the type throws.
#define PROPERTY(kind, property, condition, result)                                                                    \
    -(kind)property {                                                                                                  \
        if (!(condition)) fail(@"This expression has no %s", #property);                                               \
        return result;                                                                                                 \
    }
#define IS_SET (type == NSUnionSetExpressionType || type == NSIntersectSetExpressionType || type == NSMinusSetExpressionType)
PROPERTY(id, constantValue, type == NSConstantValueExpressionType, value)
PROPERTY(NSString *, keyPath, type == NSKeyPathExpressionType, name)
PROPERTY(NSString *, function, type == NSFunctionExpressionType, name)
PROPERTY(NSString *, variable, type == NSVariableExpressionType || type == NSSubqueryExpressionType, name)
PROPERTY(NSArray *, arguments, type == NSFunctionExpressionType || type == NSBlockExpressionType, arguments)
PROPERTY(id, collection, type == NSAggregateExpressionType || type == NSSubqueryExpressionType, type == NSAggregateExpressionType ? (id)arguments : arguments[0])
PROPERTY(NSPredicate *, predicate, type == NSSubqueryExpressionType || type == NSConditionalExpressionType, predicate)
PROPERTY(NSExpression *, leftExpression, IS_SET, arguments[0])
PROPERTY(NSExpression *, rightExpression, IS_SET, arguments[1])
PROPERTY(NSExpression *, trueExpression, type == NSConditionalExpressionType, arguments[0])
PROPERTY(NSExpression *, falseExpression, type == NSConditionalExpressionType, arguments[1])

- (NSArray *)valuesWithObject:(id)object context:(NSMutableDictionary *)context {
    NSMutableArray *values = [NSMutableArray array];
    for (NSExpression *argument in arguments) {
        id each = [argument expressionValueWithObject:object context:context];
        [values addObject:each ? each : [NSNull null]];
    }
    return values;
}
// Variables are in the context.
- (id)expressionValueWithObject:(id)object context:(NSMutableDictionary *)context {
    switch (type) {
    case NSConstantValueExpressionType: return value;
    case NSEvaluatedObjectExpressionType: return object;
    case NSVariableExpressionType: {
        id bound = context[name];
        if (!bound) fail(@"The variable $%@ has no value", name);
        return bound == [NSNull null] ? nil : bound;
    }
    case NSKeyPathExpressionType: return [object valueForKeyPath:name];
    case NSFunctionExpressionType: return call(name, [self valuesWithObject:object context:context]);
    case NSAggregateExpressionType: return [self valuesWithObject:object context:context];
    case NSBlockExpressionType: return block(object, [self valuesWithObject:object context:context], context);
    case NSConditionalExpressionType:
        return [arguments[[predicate evaluateWithObject:object substitutionVariables:context] ? 0 : 1] expressionValueWithObject:object context:context];
    case NSSubqueryExpressionType: {
        id collection = [arguments[0] expressionValueWithObject:object context:context];
        NSMutableDictionary *inside = context ? [context mutableCopy] : [NSMutableDictionary dictionary];
        NSMutableArray *found = [NSMutableArray array];
        for (id each in idunn_elements(collection)) {
            inside[name] = each;
            if ([predicate evaluateWithObject:object substitutionVariables:inside]) [found addObject:each];
        }
        return found;
    }
    case NSUnionSetExpressionType:
    case NSIntersectSetExpressionType:
    case NSMinusSetExpressionType: {
        id left = [arguments[0] expressionValueWithObject:object context:context];
        NSArray *right = idunn_elements([arguments[1] expressionValueWithObject:object context:context]);
        if (![left isKindOfClass:[NSSet class]] || !right) fail(@"A set expression needs a set and a collection");
        NSMutableSet *result = [NSMutableSet setWithSet:left];
        NSSet *other = [NSSet setWithArray:right];
        if (type == NSUnionSetExpressionType) [result unionSet:other];
        if (type == NSIntersectSetExpressionType) [result intersectSet:other];
        if (type == NSMinusSetExpressionType) [result minusSet:other];
        return result;
    }
    default: fail(@"An expression of type %lu has no value", type);
    }
}

- (NSExpression *)idunnReplaceVariables:(NSDictionary *)variables {
    if (type == NSVariableExpressionType) {
        id bound = variables[name];
        if (!bound) fail(@"The variable $%@ has no value", name);
        return [bound isKindOfClass:[NSExpression class]] ? bound : [NSExpression expressionForConstantValue:bound];
    }
    if (!arguments.count) return self;
    NSDictionary *inside = variables;
    if (type == NSSubqueryExpressionType) {
        // Its own variable stays.
        NSMutableDictionary *own = [variables mutableCopy];
        own[name] = [NSExpression expressionForVariable:name];
        inside = own;
    }
    NSMutableArray *replaced = [NSMutableArray array];
    for (NSExpression *argument in arguments) [replaced addObject:[argument idunnReplaceVariables:variables]];
    NSExpression *result = make(type, value, name, replaced, [predicate predicateWithSubstitutionVariables:inside]);
    result->block = block;
    return result;
}

// ---- Text ----

static NSString *join(NSArray *expressions) {
    NSMutableArray *texts = [NSMutableArray array];
    for (NSExpression *each in expressions) [texts addObject:each.description];
    return [texts componentsJoinedByString:@", "];
}
static NSString *describe(id value) {
    if (!value) return @"nil";
    if ([value isKindOfClass:[NSExpression class]]) return [value description];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *escaped = [[value stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"] stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
        return [NSString stringWithFormat:@"\"%@\"", escaped];
    }
    if ([value isKindOfClass:[NSArray class]] || [value isKindOfClass:[NSSet class]]) {
        NSMutableArray *texts = [NSMutableArray array];
        for (id each in value) [texts addObject:describe(each)];
        return [NSString stringWithFormat:@"{%@}", [texts componentsJoinedByString:@", "]];
    }
    return [value description];
}
- (NSString *)description {
    static NSDictionary *symbols;
    static long once;
    idunn_once(&once, ^{
        symbols = @{
            @"add:to:": @"+", @"from:subtract:": @"-", @"multiply:by:": @"*", @"divide:by:": @"/", @"raise:toPower:": @"**",
        };
    });
    switch (type) {
    case NSConstantValueExpressionType: return describe(value);
    case NSEvaluatedObjectExpressionType: return @"SELF";
    case NSVariableExpressionType: return [@"$" stringByAppendingString:name];
    case NSKeyPathExpressionType: return name;
    case NSAggregateExpressionType: return [NSString stringWithFormat:@"{%@}", join(arguments)];
    case NSUnionSetExpressionType: return [NSString stringWithFormat:@"%@ UNION %@", arguments[0], arguments[1]];
    case NSIntersectSetExpressionType: return [NSString stringWithFormat:@"%@ INTERSECT %@", arguments[0], arguments[1]];
    case NSMinusSetExpressionType: return [NSString stringWithFormat:@"%@ MINUS %@", arguments[0], arguments[1]];
    case NSSubqueryExpressionType: return [NSString stringWithFormat:@"SUBQUERY(%@, $%@, %@)", arguments[0], name, predicate];
    case NSConditionalExpressionType: return [NSString stringWithFormat:@"TERNARY(%@, %@, %@)", predicate, arguments[0], arguments[1]];
    case NSBlockExpressionType: return [NSString stringWithFormat:@"BLOCK(%p, %@)", (__bridge void *)block, join(arguments)];
    default: break;
    }
    if (symbols[name]) return [NSString stringWithFormat:@"(%@ %@ %@)", arguments[0], symbols[name], arguments[1]];
    if ([name isEqual:@"valueForKeyPath:"]) return [NSString stringWithFormat:@"%@.%@", arguments[0], [arguments[1] constantValue]];
    if ([name isEqual:@"objectFrom:withIndex:"]) {
        id index = [arguments[1] expressionType] == NSConstantValueExpressionType ? [arguments[1] constantValue] : nil;
        BOOL is_word = [index isEqual:@"FIRST"] || [index isEqual:@"LAST"] || [index isEqual:@"SIZE"];
        return [NSString stringWithFormat:@"%@[%@]", arguments[0], is_word ? index : arguments[1]];
    }
    return [NSString stringWithFormat:@"%@(%@)", [name stringByReplacingOccurrencesOfString:@":" withString:@""], join(arguments)];
}
- (id)copyWithZone:(void *)zone {
    return self;
}
static BOOL same(id left, id right) { return left == right || [left isEqual:right]; }
- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:[NSExpression class]]) return NO;
    NSExpression *other = object;
    return type == other->type && same(value, other->value) && same(name, other->name) && same(arguments, other->arguments) &&
           same(predicate, other->predicate) && block == other->block;
}
- (NSUInteger)hash {
    return type * 31 + name.hash + [value hash] + arguments.count;
}
@end
