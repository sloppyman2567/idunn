// The format strings of NSPredicate and NSExpression. The language is described in
// Apple's Predicate Programming Guide: "Predicate Format String Syntax" and "BNF
// Definition of Cocoa Predicates". They do not say which operators go first, so that is
// as in C: NOT, AND, OR.
#include "Predicate.h"

enum kind {
    END,
    SYMBOL,   // an operator or a bracket
    WORD,     // an identifier, or a reserved word
    ESCAPED,  // #word, which is never a reserved word
    CONSTANT, // a number, a string, or the value for %@
    PATH,     // the key path for %K
    VARIABLE, // $word
};
@interface IdunnToken : NSObject {
    @package
    enum kind kind;
    NSString *text;
    id value;
}
@end
@implementation IdunnToken
@end

@interface IdunnPredicateParser : NSObject {
    @package
    NSString *format;
    NSArray *array;
    va_list *list;
    NSUInteger used; // of the array
    NSMutableArray *tokens;
    NSUInteger next;
}
@end

@implementation IdunnPredicateParser
static void fail(IdunnPredicateParser *parser) __attribute__((noreturn));
static void fail(IdunnPredicateParser *parser) {
    [NSException raise:NSInvalidArgumentException format:@"Unable to parse the format string \"%@\"", parser->format];
    abort();
}

// ---- Tokens ----

- (void)add:(enum kind)kind text:(NSString *)text value:(id)value {
    IdunnToken *token = [IdunnToken new];
    token->kind = kind;
    token->text = text;
    token->value = value;
    [tokens addObject:token];
}

static BOOL is_digit(unichar c) { return c >= '0' && c <= '9'; }
static BOOL is_word(unichar c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || is_digit(c) || c >= 0x80; }

// An object from the array. The list has other types, which each conversion takes itself.
- (id)nextObject {
    if (used >= array.count) fail(self);
    return array[used++];
}
// Returns where the text goes on after the conversion.
- (NSUInteger)argumentAt:(NSUInteger)at {
    NSUInteger length = format.length;
    int longs = 0;
    unichar type = 0;
    for (; at < length; at++) {
        type = [format characterAtIndex:at];
        if (type == 'l' || type == 'q' || type == 'z' || type == 'j' || type == 't') longs += type == 'l' ? 1 : 2;
        else if (type != 'h' && type != '.' && !is_digit(type)) break;
    }
    if (at >= length) fail(self);
    if (type == 'K') {
        NSString *path = array ? [self nextObject] : va_arg(*list, id);
        if (![path isKindOfClass:[NSString class]]) fail(self);
        [self add:PATH text:path value:nil];
        return at + 1;
    }
    id value = nil;
    if (array) {
        value = [self nextObject];
    } else {
        switch (type) {
        case '@': value = va_arg(*list, id); break;
        case 'd':
        case 'i': value = longs ? @(va_arg(*list, long)) : @(va_arg(*list, int)); break;
        case 'u':
        case 'x':
        case 'X':
        case 'o': value = longs ? @(va_arg(*list, unsigned long)) : @(va_arg(*list, unsigned)); break;
        case 'e':
        case 'E':
        case 'f':
        case 'F':
        case 'g':
        case 'G':
        case 'a':
        case 'A': value = @(va_arg(*list, double)); break;
        case 'c':
        case 'C': value = @(va_arg(*list, int)); break;
        case 's': value = [NSString stringWithUTF8String:va_arg(*list, const char *)]; break;
        case 'S': {
            const unichar *units = va_arg(*list, const unichar *);
            NSUInteger count = 0;
            while (units[count]) count++;
            value = [NSString stringWithCharacters:units length:count];
            break;
        }
        default: fail(self);
        }
    }
    [self add:CONSTANT text:nil value:value];
    return at + 1;
}

- (NSUInteger)stringAt:(NSUInteger)at {
    unichar quote = [format characterAtIndex:at++];
    NSUInteger length = format.length;
    NSMutableString *text = [NSMutableString string];
    while (at < length) {
        unichar c = [format characterAtIndex:at++];
        if (c == quote) {
            [self add:CONSTANT text:nil value:[text copy]];
            return at;
        }
        if (c != '\\' || at >= length) {
            [text appendFormat:@"%C", c];
            continue;
        }
        // \ooo, \xhh and \uhhhh, or the character itself.
        c = [format characterAtIndex:at++];
        int base = 0, digits = 0;
        if (c == 'x' || c == 'X' || c == 'u' || c == 'U') {
            base = 16;
            digits = c == 'x' || c == 'X' ? 2 : 4;
        } else if (c >= '0' && c <= '7') {
            base = 8;
            digits = 3;
            at--;
        }
        unsigned number = 0;
        for (int i = 0; i < digits; i++) {
            if (at >= length) fail(self);
            unichar digit = [format characterAtIndex:at++];
            unsigned part = is_digit(digit) ? digit - '0' : (digit | 32) >= 'a' && (digit | 32) <= 'f' ? (unsigned)(digit | 32) - 'a' + 10 : 99;
            if (part >= (unsigned)base) fail(self);
            number = number * (unsigned)base + part;
        }
        unichar plain = c == 'n' ? '\n' : c == 't' ? '\t' : c == 'r' ? '\r' : c;
        [text appendFormat:@"%C", digits ? (unichar)number : plain];
    }
    fail(self);
}

- (NSUInteger)numberAt:(NSUInteger)at {
    NSUInteger length = format.length, start = at;
    unichar second = at + 1 < length ? [format characterAtIndex:at + 1] | 32 : 0;
    int base = [format characterAtIndex:at] != '0' ? 0 : second == 'x' ? 16 : second == 'o' ? 8 : second == 'b' ? 2 : 0;
    if (base) {
        unsigned long long number = 0;
        for (at += 2; at < length && is_word([format characterAtIndex:at]); at++) {
            unichar digit = [format characterAtIndex:at];
            unsigned part = is_digit(digit) ? digit - '0' : (digit | 32) >= 'a' && (digit | 32) <= 'f' ? (unsigned)(digit | 32) - 'a' + 10 : 99;
            if (part >= (unsigned)base) fail(self);
            number = number * (unsigned)base + part;
        }
        if (at == start + 2) fail(self);
        [self add:CONSTANT text:nil value:@(number)];
        return at;
    }
    BOOL is_real = NO;
    for (; at < length; at++) {
        unichar c = [format characterAtIndex:at];
        BOOL is_sign = (c == '+' || c == '-') && ([format characterAtIndex:at - (at > start)] | 32) == 'e';
        if (c == '.' || (c | 32) == 'e') is_real = YES;
        else if (!is_digit(c) && !is_sign) break;
    }
    NSString *text = [format substringWithRange:NSMakeRange(start, at - start)];
    [self add:CONSTANT text:nil value:is_real ? @(text.doubleValue) : @(text.longLongValue)];
    return at;
}

- (void)readTokens {
    static const char *const symbols[] = {"==", ">=", "=>", "<=", "=<", "!=", "<>", "&&", "||", "**", ":="};
    NSUInteger length = format.length, at = 0;
    while (at < length) {
        unichar c = [format characterAtIndex:at], after = at + 1 < length ? [format characterAtIndex:at + 1] : 0;
        if (c == ' ' || (c >= '\t' && c <= '\r')) {
            at++;
        } else if (c == '%') {
            at = [self argumentAt:at + 1];
        } else if (c == '"' || c == '\'') {
            at = [self stringAt:at];
        } else if (is_digit(c) || (c == '.' && is_digit(after))) {
            at = [self numberAt:at];
        } else if (is_word(c) || ((c == '#' || c == '$' || c == '@') && is_word(after))) {
            NSUInteger start = is_word(c) || c == '@' ? at : at + 1;
            for (at++; at < length && is_word([format characterAtIndex:at]);) at++;
            [self add:c == '#' ? ESCAPED : c == '$' ? VARIABLE : WORD text:[format substringWithRange:NSMakeRange(start, at - start)] value:nil];
        } else {
            NSUInteger size = 1;
            for (size_t i = 0; i < sizeof symbols / sizeof *symbols; i++) {
                if (c == (unsigned char)symbols[i][0] && after == (unsigned char)symbols[i][1]) size = 2;
            }
            [self add:SYMBOL text:[format substringWithRange:NSMakeRange(at, size)] value:nil];
            at += size;
        }
    }
    [self add:END text:@"" value:nil];
}

// ---- Predicates ----

- (IdunnToken *)token {
    return tokens[next < tokens.count ? next : tokens.count - 1];
}
// Whether this one is a symbol or, in any case of its letters, a reserved word.
static BOOL is_token(IdunnToken *token, NSString *text) {
    if (token->kind != SYMBOL && token->kind != WORD) return NO;
    return token->kind == SYMBOL ? [token->text isEqual:text] : [token->text caseInsensitiveCompare:text] == NSOrderedSame;
}
- (BOOL)accept:(NSString *)text {
    if (!is_token(self.token, text)) return NO;
    next++;
    return YES;
}
- (void)expect:(NSString *)text {
    if (![self accept:text]) fail(self);
}

- (NSPredicate *)either {
    NSMutableArray *parts = [NSMutableArray arrayWithObject:[self both]];
    while ([self accept:@"OR"] || [self accept:@"||"]) [parts addObject:[self both]];
    return parts.count == 1 ? parts[0] : [NSCompoundPredicate orPredicateWithSubpredicates:parts];
}
- (NSPredicate *)both {
    NSMutableArray *parts = [NSMutableArray arrayWithObject:[self negated]];
    while ([self accept:@"AND"] || [self accept:@"&&"]) [parts addObject:[self negated]];
    return parts.count == 1 ? parts[0] : [NSCompoundPredicate andPredicateWithSubpredicates:parts];
}
- (NSPredicate *)negated {
    if ([self accept:@"NOT"] || [self accept:@"!"]) return [NSCompoundPredicate notPredicateWithSubpredicate:[self negated]];
    if ([self accept:@"TRUEPREDICATE"]) return [NSPredicate predicateWithValue:YES];
    if ([self accept:@"FALSEPREDICATE"]) return [NSPredicate predicateWithValue:NO];
    if (!is_token(self.token, @"(") || [self bracketIsExpression]) return [self comparison];
    next++;
    NSPredicate *inside = [self either];
    [self expect:@")"];
    return inside;
}
// A bracket can be around a predicate or a part of a comparison. What follows its end
// tells them apart.
- (BOOL)bracketIsExpression {
    NSInteger depth = 0;
    for (NSUInteger i = next; i < tokens.count; i++) {
        if (is_token(tokens[i], @"(")) depth++;
        if (!is_token(tokens[i], @")") || --depth) continue;
        IdunnToken *after = tokens[i + 1];
        if (after->kind == END) return NO;
        for (NSString *text in @[@")", @",", @"AND", @"OR", @"&&", @"||"]) {
            if (is_token(after, text)) return NO;
        }
        return YES;
    }
    fail(self);
}

static const struct {
    const char *text;
    NSPredicateOperatorType type;
} operators[] = {
    {"==", NSEqualToPredicateOperatorType},
    {"=", NSEqualToPredicateOperatorType},
    {"!=", NSNotEqualToPredicateOperatorType},
    {"<>", NSNotEqualToPredicateOperatorType},
    {"<=", NSLessThanOrEqualToPredicateOperatorType},
    {"=<", NSLessThanOrEqualToPredicateOperatorType},
    {">=", NSGreaterThanOrEqualToPredicateOperatorType},
    {"=>", NSGreaterThanOrEqualToPredicateOperatorType},
    {"<", NSLessThanPredicateOperatorType},
    {">", NSGreaterThanPredicateOperatorType},
    {"MATCHES", NSMatchesPredicateOperatorType},
    {"LIKE", NSLikePredicateOperatorType},
    {"BEGINSWITH", NSBeginsWithPredicateOperatorType},
    {"ENDSWITH", NSEndsWithPredicateOperatorType},
    {"IN", NSInPredicateOperatorType},
    {"CONTAINS", NSContainsPredicateOperatorType},
    {"BETWEEN", NSBetweenPredicateOperatorType},
};
- (NSPredicate *)comparison {
    NSComparisonPredicateModifier modifier = NSDirectPredicateModifier;
    BOOL is_none = [self accept:@"NONE"];
    if (is_none || [self accept:@"ANY"] || [self accept:@"SOME"]) modifier = NSAnyPredicateModifier;
    else if ([self accept:@"ALL"]) modifier = NSAllPredicateModifier;
    NSExpression *left = [self sum];
    NSPredicateOperatorType type = 0;
    BOOL is_found = NO;
    for (size_t i = 0; !is_found && i < sizeof operators / sizeof *operators; i++) {
        if ((is_found = [self accept:@(operators[i].text)])) type = operators[i].type;
    }
    if (!is_found) fail(self);
    NSUInteger options = 0;
    if ([self accept:@"["]) {
        IdunnToken *letters = self.token;
        if (letters->kind != WORD) fail(self);
        for (NSUInteger i = 0; i < letters->text.length; i++) {
            unichar letter = [letters->text characterAtIndex:i] | 32;
            if (letter == 'c') options |= NSCaseInsensitivePredicateOption;
            else if (letter == 'd') options |= NSDiacriticInsensitivePredicateOption;
            else if (letter == 'n') options |= NSNormalizedPredicateOption;
            else fail(self);
        }
        next++;
        [self expect:@"]"];
    }
    NSPredicate *result = [NSComparisonPredicate predicateWithLeftExpression:left rightExpression:[self sum] modifier:modifier type:type options:options];
    return is_none ? [NSCompoundPredicate notPredicateWithSubpredicate:result] : result;
}

// ---- Expressions ----

static NSExpression *constant(id value) { return [NSExpression expressionForConstantValue:value]; }
static NSExpression *function(NSString *name, NSArray *arguments) { return [NSExpression expressionForFunction:name arguments:arguments]; }

- (NSExpression *)sum {
    NSExpression *result = [self product];
    for (;;) {
        if ([self accept:@"+"]) result = function(@"add:to:", @[result, [self product]]);
        else if ([self accept:@"-"]) result = function(@"from:subtract:", @[result, [self product]]);
        else return result;
    }
}
- (NSExpression *)product {
    NSExpression *result = [self power];
    for (;;) {
        if ([self accept:@"*"]) result = function(@"multiply:by:", @[result, [self power]]);
        else if ([self accept:@"/"]) result = function(@"divide:by:", @[result, [self power]]);
        else return result;
    }
}
- (NSExpression *)power {
    NSExpression *base = [self sign];
    return [self accept:@"**"] ? function(@"raise:toPower:", @[base, [self power]]) : base;
}
- (NSExpression *)sign {
    if (![self accept:@"-"]) return [self parts];
    NSExpression *operand = [self sign];
    NSExpression *negative = function(@"from:subtract:", @[constant(@0), operand]);
    BOOL is_number = operand.expressionType == NSConstantValueExpressionType && [operand.constantValue isKindOfClass:[NSNumber class]];
    return is_number ? constant([negative expressionValueWithObject:nil context:nil]) : negative;
}

// What follows a value: .key and [index].
- (NSExpression *)parts {
    NSExpression *result = [self value];
    for (;;) {
        if ([self accept:@"["]) {
            NSExpression *index = nil;
            for (NSString *word in @[@"FIRST", @"LAST", @"SIZE"]) {
                if (!index && [self accept:word]) index = constant(word);
            }
            if (!index) index = [self sum];
            [self expect:@"]"];
            result = function(@"objectFrom:withIndex:", @[result, index]);
        } else if ([self accept:@"."]) {
            IdunnToken *token = self.token;
            if (token->kind != WORD && token->kind != ESCAPED && token->kind != PATH) fail(self);
            next++;
            NSExpressionType type = result.expressionType;
            if (type == NSKeyPathExpressionType) {
                result = [NSExpression expressionForKeyPath:[NSString stringWithFormat:@"%@.%@", result.keyPath, token->text]];
            } else if (type == NSEvaluatedObjectExpressionType) {
                result = [NSExpression expressionForKeyPath:token->text];
            } else {
                result = function(@"valueForKeyPath:", @[result, constant(token->text)]);
            }
        } else {
            return result;
        }
    }
}

- (NSArray *)listUntil:(NSString *)end {
    NSMutableArray *items = [NSMutableArray array];
    if ([self accept:end]) return items;
    do [items addObject:[self sum]];
    while ([self accept:@","]);
    [self expect:end];
    return items;
}

- (NSExpression *)value {
    IdunnToken *token = self.token;
    next++;
    switch (token->kind) {
    case CONSTANT: return constant(token->value);
    case PATH: return [NSExpression expressionForKeyPath:token->text];
    case VARIABLE: return [NSExpression expressionForVariable:token->text];
    case ESCAPED: return [NSExpression expressionForKeyPath:token->text];
    case SYMBOL:
        if ([token->text isEqual:@"{"]) return [NSExpression expressionForAggregate:[self listUntil:@"}"]];
        if ([token->text isEqual:@"("]) {
            NSExpression *inside = [self sum];
            [self expect:@")"];
            return inside;
        }
        fail(self);
    case END: fail(self);
    case WORD: break;
    }
    if (is_token(token, @"SELF")) return [NSExpression expressionForEvaluatedObject];
    if (is_token(token, @"NULL") || is_token(token, @"NIL")) return constant(nil);
    if (is_token(token, @"TRUE") || is_token(token, @"YES")) return constant(@YES);
    if (is_token(token, @"FALSE") || is_token(token, @"NO")) return constant(@NO);
    if (is_token(token, @"SUBQUERY") && [self accept:@"("]) {
        NSExpression *collection = [self sum];
        [self expect:@","];
        IdunnToken *variable = self.token;
        if (variable->kind != VARIABLE) fail(self);
        next++;
        [self expect:@","];
        NSPredicate *condition = [self either];
        [self expect:@")"];
        return [NSExpression expressionForSubquery:collection usingIteratorVariable:variable->text predicate:condition];
    }
    if ([self accept:@"("]) {
        NSArray *arguments = [self listUntil:@")"];
        NSString *plain = token->text.lowercaseString, *name = plain;
        if (arguments.count) name = [name stringByAppendingString:@":"];
        if (!idunn_is_function(name)) fail(self);
        return function(name, arguments);
    }
    // CAST, FETCH and the operators for types of files are missing.
    static NSSet *reserved;
    static long once;
    idunn_once(&once, ^{
        reserved = [NSSet setWithArray:[@"AND OR IN NOT ALL ANY SOME NONE LIKE CASEINSENSITIVE CI MATCHES CONTAINS BEGINSWITH ENDSWITH BETWEEN "
                                        @"FIRST LAST SIZE ANYKEY SUBQUERY FETCH CAST TRUEPREDICATE FALSEPREDICATE" componentsSeparatedByString:@" "]];
    });
    if ([reserved containsObject:token->text.uppercaseString]) fail(self);
    return [NSExpression expressionForKeyPath:token->text];
}
@end

id idunn_parse_format(NSString *format, NSArray *array, va_list *list, BOOL is_expression) {
    if (!format) [NSException raise:NSInvalidArgumentException format:@"the format of a predicate is nil"];
    IdunnPredicateParser *parser = [IdunnPredicateParser new];
    parser->format = format;
    parser->array = array;
    parser->list = list;
    parser->tokens = [NSMutableArray array];
    [parser readTokens];
    id result = is_expression ? (id)[parser sum] : (id)[parser either];
    if (parser.token->kind != END) fail(parser);
    return result;
}
