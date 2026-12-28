// NSLocale, which only knows the parts of its identifier. It has no data about
// any language or country, so it does not know a currency or a name to show.
#include "Foundation.h"

// The texts are from CFLocaleKeys.c in swift-corelibs-foundation. Both libraries
// have their own names for them.
#define KEY(name, text)                                                                            \
    NSString *const NSLocale##name = text;                                                         \
    EXPORT const void *const kCFLocale##name = (__bridge const void *)text;
KEY(Identifier, @"kCFLocaleIdentifierKey")
KEY(LanguageCode, @"kCFLocaleLanguageCodeKey")
KEY(ScriptCode, @"kCFLocaleScriptCodeKey")
KEY(CountryCode, @"kCFLocaleCountryCodeKey")
KEY(VariantCode, @"kCFLocaleVariantCodeKey")
KEY(DecimalSeparator, @"kCFLocaleDecimalSeparatorKey")
KEY(GroupingSeparator, @"kCFLocaleGroupingSeparatorKey")
KEY(CurrencySymbol, @"kCFLocaleCurrencySymbolKey")
KEY(CurrencyCode, @"currency")
#undef KEY

@implementation NSLocale {
    NSDictionary *components;
}
+ (NSLocale *)currentLocale {
    NSString *language = idunn_languages().firstObject;
    return [[self alloc] initWithLocaleIdentifier:language ? language : @"en-US"];
}
+ (NSLocale *)autoupdatingCurrentLocale {
    return [self currentLocale]; // the environment does not change
}
+ (NSLocale *)systemLocale {
    return [[self alloc] initWithLocaleIdentifier:@""];
}
+ (instancetype)localeWithLocaleIdentifier:(NSString *)identifier {
    return [[self alloc] initWithLocaleIdentifier:identifier];
}
+ (NSArray *)preferredLanguages {
    NSArray *languages = idunn_languages();
    return languages.count ? languages : @[@"en"];
}

// language_Script_COUNTRY_VARIANT, with _ or -, and maybe @ and keywords.
+ (NSDictionary *)componentsFromLocaleIdentifier:(NSString *)identifier {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSString *text = [identifier componentsSeparatedByString:@"@"].firstObject;
    text = [text stringByReplacingOccurrencesOfString:@"-" withString:@"_"];
    NSArray *parts = [text componentsSeparatedByString:@"_"];
    if ([parts.firstObject length]) result[NSLocaleLanguageCode] = [parts.firstObject lowercaseString];
    for (NSUInteger i = 1; i < parts.count; i++) {
        NSString *part = parts[i];
        BOOL is_number = part.length && [part characterAtIndex:0] <= '9';
        if (!part.length) continue;
        if (part.length == 4 && !is_number && i == 1) {
            result[NSLocaleScriptCode] = part.capitalizedString;
        } else if ((part.length == 2 || (part.length == 3 && is_number)) && !result[NSLocaleCountryCode]) {
            result[NSLocaleCountryCode] = part.uppercaseString;
        } else {
            NSArray *rest = [parts subarrayWithRange:NSMakeRange(i, parts.count - i)];
            result[NSLocaleVariantCode] = [rest componentsJoinedByString:@"_"].uppercaseString;
            break;
        }
    }
    return result;
}
+ (NSString *)localeIdentifierFromComponents:(NSDictionary *)from {
    NSString *language = from[NSLocaleLanguageCode];
    NSMutableString *result = [NSMutableString stringWithString:language ? language : @""];
    for (NSString *key in @[NSLocaleScriptCode, NSLocaleCountryCode, NSLocaleVariantCode]) {
        if (from[key]) [result appendFormat:@"_%@", from[key]];
    }
    return result;
}

- (instancetype)initWithLocaleIdentifier:(NSString *)identifier {
    if (!(self = [super init])) return nil;
    NSMutableDictionary *parts = [[NSLocale componentsFromLocaleIdentifier:identifier] mutableCopy];
    parts[NSLocaleIdentifier] = [NSLocale localeIdentifierFromComponents:parts];
    // Those of the C locale, which our printf and strtod use for every language.
    parts[NSLocaleDecimalSeparator] = @".";
    parts[NSLocaleGroupingSeparator] = @",";
    components = [parts copy];
    return self;
}
- (id)objectForKey:(NSString *)key {
    return key ? components[key] : nil;
}
- (NSString *)displayNameForKey:(NSString *)key value:(id)value {
    return nil;
}
- (NSString *)localeIdentifier {
    return components[NSLocaleIdentifier];
}
- (NSString *)languageCode {
    NSString *language = components[NSLocaleLanguageCode];
    return language ? language : @""; // never nil
}
- (NSString *)scriptCode {
    return components[NSLocaleScriptCode];
}
- (NSString *)countryCode {
    return components[NSLocaleCountryCode];
}
- (NSString *)regionCode {
    return components[NSLocaleCountryCode];
}
- (NSString *)variantCode {
    return components[NSLocaleVariantCode];
}
- (NSString *)decimalSeparator {
    return components[NSLocaleDecimalSeparator];
}
- (NSString *)groupingSeparator {
    return components[NSLocaleGroupingSeparator];
}
- (NSString *)currencyCode {
    return nil;
}
- (NSString *)currencySymbol {
    return nil;
}
- (BOOL)isEqual:(id)object {
    return [object isKindOfClass:[NSLocale class]] && [self.localeIdentifier isEqualToString:[object localeIdentifier]];
}
- (NSUInteger)hash {
    return self.localeIdentifier.hash;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end

EXPORT const void *CFLocaleCopyCurrent(void) { return (__bridge_retained const void *)[NSLocale currentLocale]; }
EXPORT const void *CFLocaleGetSystem(void) {
    static NSLocale *locale;
    @synchronized([NSLocale class]) {
        if (!locale) locale = [NSLocale systemLocale];
        return (__bridge const void *)locale;
    }
}
EXPORT const void *CFLocaleCopyPreferredLanguages(void) {
    return (__bridge_retained const void *)[NSLocale preferredLanguages];
}
EXPORT const void *CFLocaleGetIdentifier(NSLocale *locale) { return (__bridge const void *)locale.localeIdentifier; }
EXPORT const void *CFLocaleGetValue(NSLocale *locale, NSString *key) {
    return (__bridge const void *)[locale objectForKey:key];
}
