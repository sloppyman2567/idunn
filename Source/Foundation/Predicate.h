// What the parts of NSPredicate share.
#pragma once

#include "Foundation.h"

// The objects of an array, set or dictionary, and nil for anything else.
NSArray *idunn_elements(id collection);
BOOL idunn_is_function(NSString *name);
// PredicateParser.m. The arguments come from the array, or from the list if there is
// none. Returns a predicate or an expression, and throws if the format has a mistake.
id idunn_parse_format(NSString *format, NSArray *array, va_list *list, BOOL is_expression);

@interface NSExpression (Parts)
- (NSExpression *)idunnReplaceVariables:(NSDictionary *)variables;
@end
