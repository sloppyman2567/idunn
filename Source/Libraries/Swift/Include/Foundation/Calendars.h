// Languages, calendars and time zones. Idunn's Foundation has only parts of these classes,
// so all of them stay weak.
#pragma once
#include <Foundation/Values.h>
NS_ASSUME_NONNULL_BEGIN

typedef NSString *NSLocaleKey NS_STRING_ENUM;
typedef NS_ENUM(NSUInteger, NSLocaleLanguageDirection){NSLocaleLanguageDirectionUnknown, NSLocaleLanguageDirectionLeftToRight, NSLocaleLanguageDirectionRightToLeft,
                                                       NSLocaleLanguageDirectionTopToBottom, NSLocaleLanguageDirectionBottomToTop};
#define KEYS FOUNDATION_EXPORT MISSING NSLocaleKey const
KEYS NSLocaleIdentifier, NSLocaleLanguageCode, NSLocaleCountryCode, NSLocaleScriptCode, NSLocaleVariantCode, NSLocaleExemplarCharacterSet, NSLocaleCalendar;
KEYS NSLocaleCollationIdentifier, NSLocaleUsesMetricSystem, NSLocaleMeasurementSystem, NSLocaleDecimalSeparator, NSLocaleGroupingSeparator, NSLocaleCurrencySymbol;
KEYS NSLocaleCurrencyCode, NSLocaleCollatorIdentifier, NSLocaleQuotationBeginDelimiterKey, NSLocaleQuotationEndDelimiterKey;
KEYS NSLocaleAlternateQuotationBeginDelimiterKey, NSLocaleAlternateQuotationEndDelimiterKey;
#undef KEYS
OBJC_EXPORT MISSING BRIDGED_TO("Locale") @interface NSLocale : NSObject <NSCopying, NSSecureCoding>
- (nullable id)objectForKey:(NSLocaleKey)key;
- (nullable NSString *)displayNameForKey:(NSLocaleKey)key value:(id)value;
- (instancetype)initWithLocaleIdentifier:(NSString *)identifier;
@property(class, readonly, copy) NSLocale *autoupdatingCurrentLocale, *currentLocale, *systemLocale;
@property(readonly, copy) NSString *localeIdentifier;
@property(class, readonly, copy) NSArray<NSString *> *availableLocaleIdentifiers, *ISOLanguageCodes, *ISOCountryCodes, *ISOCurrencyCodes;
@property(class, readonly, copy) NSArray<NSString *> *commonISOCurrencyCodes, *preferredLanguages;
+ (NSDictionary<NSString *, NSString *> *)componentsFromLocaleIdentifier:(NSString *)text;
+ (NSString *)localeIdentifierFromComponents:(NSDictionary<NSString *, NSString *> *)components;
+ (NSString *)canonicalLocaleIdentifierFromString:(NSString *)text;
+ (NSString *)canonicalLanguageIdentifierFromString:(NSString *)text;
+ (nullable NSString *)localeIdentifierFromWindowsLocaleCode:(uint32_t)code;
+ (uint32_t)windowsLocaleCodeFromLocaleIdentifier:(NSString *)identifier;
+ (NSLocaleLanguageDirection)characterDirectionForLanguage:(NSString *)language;
+ (NSLocaleLanguageDirection)lineDirectionForLanguage:(NSString *)language;
@end

typedef NS_ENUM(NSInteger, NSTimeZoneNameStyle){NSTimeZoneNameStyleStandard, NSTimeZoneNameStyleShortStandard, NSTimeZoneNameStyleDaylightSaving,
                                                NSTimeZoneNameStyleShortDaylightSaving, NSTimeZoneNameStyleGeneric, NSTimeZoneNameStyleShortGeneric};
OBJC_EXPORT MISSING BRIDGED_TO("TimeZone") @interface NSTimeZone : NSObject <NSCopying, NSSecureCoding>
@property(readonly, copy) NSString *name;
@property(readonly, copy) NSData *data;
- (NSInteger)secondsFromGMTForDate:(NSDate *)date;
- (nullable NSString *)abbreviationForDate:(NSDate *)date;
- (BOOL)isDaylightSavingTimeForDate:(NSDate *)date;
- (NSTimeInterval)daylightSavingTimeOffsetForDate:(NSDate *)date;
- (nullable NSDate *)nextDaylightSavingTimeTransitionAfterDate:(NSDate *)date;
@property(class, readonly, copy) NSTimeZone *systemTimeZone, *localTimeZone;
@property(class, copy) NSTimeZone *defaultTimeZone;
@property(nullable, readonly, copy) NSDate *nextDaylightSavingTimeTransition;
+ (void)resetSystemTimeZone;
@property(class, readonly, copy) NSArray<NSString *> *knownTimeZoneNames;
@property(class, copy) NSDictionary<NSString *, NSString *> *abbreviationDictionary;
@property(class, readonly, copy) NSString *timeZoneDataVersion;
- (nullable NSString *)localizedName:(NSTimeZoneNameStyle)style locale:(nullable NSLocale *)locale;
- (nullable instancetype)initWithName:(NSString *)name;
- (nullable instancetype)initWithName:(NSString *)name data:(nullable NSData *)data;
+ (instancetype)timeZoneForSecondsFromGMT:(NSInteger)seconds;
+ (nullable instancetype)timeZoneWithAbbreviation:(NSString *)abbreviation;
@end

typedef NSString *NSCalendarIdentifier NS_EXTENSIBLE_STRING_ENUM;
#define NAMES FOUNDATION_EXPORT MISSING NSCalendarIdentifier const
NAMES NSCalendarIdentifierGregorian, NSCalendarIdentifierBuddhist, NSCalendarIdentifierChinese, NSCalendarIdentifierCoptic, NSCalendarIdentifierEthiopicAmeteMihret;
NAMES NSCalendarIdentifierEthiopicAmeteAlem, NSCalendarIdentifierHebrew, NSCalendarIdentifierISO8601, NSCalendarIdentifierIndian, NSCalendarIdentifierIslamic;
NAMES NSCalendarIdentifierIslamicCivil, NSCalendarIdentifierJapanese, NSCalendarIdentifierPersian, NSCalendarIdentifierRepublicOfChina;
NAMES NSCalendarIdentifierIslamicTabular, NSCalendarIdentifierIslamicUmmAlQura;
#undef NAMES
typedef NS_OPTIONS(NSUInteger, NSCalendarUnit){
    NSCalendarUnitEra = 1 << 1, NSCalendarUnitYear = 1 << 2, NSCalendarUnitMonth = 1 << 3, NSCalendarUnitDay = 1 << 4, NSCalendarUnitHour = 1 << 5,
    NSCalendarUnitMinute = 1 << 6, NSCalendarUnitSecond = 1 << 7, NSCalendarUnitWeekday = 1 << 9, NSCalendarUnitWeekdayOrdinal = 1 << 10,
    NSCalendarUnitQuarter = 1 << 11, NSCalendarUnitWeekOfMonth = 1 << 12, NSCalendarUnitWeekOfYear = 1 << 13, NSCalendarUnitYearForWeekOfYear = 1 << 14,
    NSCalendarUnitNanosecond = 1 << 15, NSCalendarUnitCalendar = 1 << 20, NSCalendarUnitTimeZone = 1 << 21};
typedef NS_OPTIONS(NSUInteger, NSCalendarOptions){
    NSCalendarWrapComponents = 1, NSCalendarMatchStrictly = 1 << 1, NSCalendarSearchBackwards = 1 << 2, NSCalendarMatchPreviousTimePreservingSmallerUnits = 1 << 8,
    NSCalendarMatchNextTimePreservingSmallerUnits = 1 << 9, NSCalendarMatchNextTime = 1 << 10, NSCalendarMatchFirst = 1 << 12, NSCalendarMatchLast = 1 << 13};
enum : NSInteger { NSDateComponentUndefined = __LONG_MAX__, NSUndefinedDateComponent = NSDateComponentUndefined };
OBJC_EXPORT MISSING BRIDGED_TO("DateComponents") @interface NSDateComponents : NSObject <NSCopying, NSSecureCoding>
@property(nullable, copy) NSCalendar *calendar;
@property(nullable, copy) NSTimeZone *timeZone;
@property NSInteger era, year, month, day, hour, minute, second, nanosecond, weekday, weekdayOrdinal, quarter, weekOfMonth, weekOfYear, yearForWeekOfYear;
@property(getter=isLeapMonth) BOOL leapMonth;
@property(nullable, readonly, copy) NSDate *date;
- (void)setValue:(NSInteger)value forComponent:(NSCalendarUnit)unit;
- (NSInteger)valueForComponent:(NSCalendarUnit)unit;
@property(getter=isValidDate, readonly) BOOL validDate;
- (BOOL)isValidDateInCalendar:(NSCalendar *)calendar;
@end
OBJC_EXPORT MISSING BRIDGED_TO("Calendar") @interface NSCalendar : NSObject <NSCopying, NSSecureCoding>
@property(class, readonly, copy) NSCalendar *currentCalendar, *autoupdatingCurrentCalendar;
- (nullable id)initWithCalendarIdentifier:(NSCalendarIdentifier)identifier NS_SWIFT_NAME(init(identifier:));
@property(readonly, copy) NSCalendarIdentifier calendarIdentifier;
@property(nullable, copy) NSLocale *locale;
@property(copy) NSTimeZone *timeZone;
@property NSUInteger firstWeekday, minimumDaysInFirstWeek;
@property(readonly, copy) NSArray<NSString *> *eraSymbols, *longEraSymbols, *monthSymbols, *shortMonthSymbols, *veryShortMonthSymbols, *standaloneMonthSymbols;
@property(readonly, copy) NSArray<NSString *> *shortStandaloneMonthSymbols, *veryShortStandaloneMonthSymbols, *weekdaySymbols, *shortWeekdaySymbols;
@property(readonly, copy) NSArray<NSString *> *veryShortWeekdaySymbols, *standaloneWeekdaySymbols, *shortStandaloneWeekdaySymbols, *veryShortStandaloneWeekdaySymbols;
@property(readonly, copy) NSArray<NSString *> *quarterSymbols, *shortQuarterSymbols, *standaloneQuarterSymbols, *shortStandaloneQuarterSymbols;
@property(readonly, copy) NSString *AMSymbol, *PMSymbol;
- (NSRange)minimumRangeOfUnit:(NSCalendarUnit)unit;
- (NSRange)maximumRangeOfUnit:(NSCalendarUnit)unit;
- (NSRange)rangeOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:(NSDate *)date;
- (NSUInteger)ordinalityOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:(NSDate *)date;
- (BOOL)rangeOfUnit:(NSCalendarUnit)unit startDate:(NSDate *_Nullable *_Nullable)start interval:(nullable NSTimeInterval *)interval forDate:(NSDate *)date;
- (nullable NSDate *)dateFromComponents:(NSDateComponents *)components;
- (NSDateComponents *)components:(NSCalendarUnit)units fromDate:(NSDate *)date;
- (nullable NSDate *)dateByAddingComponents:(NSDateComponents *)components toDate:(NSDate *)date options:(NSCalendarOptions)options;
- (NSDateComponents *)components:(NSCalendarUnit)units fromDate:(NSDate *)start toDate:(NSDate *)end options:(NSCalendarOptions)options;
- (NSInteger)component:(NSCalendarUnit)unit fromDate:(NSDate *)date;
- (NSDate *)startOfDayForDate:(NSDate *)date;
- (NSDateComponents *)componentsInTimeZone:(NSTimeZone *)zone fromDate:(NSDate *)date;
- (NSComparisonResult)compareDate:(NSDate *)date toDate:(NSDate *)other toUnitGranularity:(NSCalendarUnit)unit;
- (BOOL)isDate:(NSDate *)date equalToDate:(NSDate *)other toUnitGranularity:(NSCalendarUnit)unit;
- (BOOL)isDate:(NSDate *)date inSameDayAsDate:(NSDate *)other;
- (BOOL)isDateInToday:(NSDate *)date NS_SWIFT_NAME(isDateInToday(_:));
- (BOOL)isDateInYesterday:(NSDate *)date NS_SWIFT_NAME(isDateInYesterday(_:));
- (BOOL)isDateInTomorrow:(NSDate *)date NS_SWIFT_NAME(isDateInTomorrow(_:));
- (BOOL)isDateInWeekend:(NSDate *)date NS_SWIFT_NAME(isDateInWeekend(_:));
- (BOOL)rangeOfWeekendStartDate:(NSDate *_Nullable *_Nullable)start interval:(nullable NSTimeInterval *)interval containingDate:(NSDate *)date;
- (BOOL)nextWeekendStartDate:(NSDate *_Nullable *_Nullable)start interval:(nullable NSTimeInterval *)interval options:(NSCalendarOptions)options afterDate:(NSDate *)date;
- (NSDateComponents *)components:(NSCalendarUnit)units fromDateComponents:(NSDateComponents *)start toDateComponents:(NSDateComponents *)end options:(NSCalendarOptions)options;
- (nullable NSDate *)dateByAddingUnit:(NSCalendarUnit)unit value:(NSInteger)value toDate:(NSDate *)date options:(NSCalendarOptions)options;
- (void)enumerateDatesStartingAfterDate:(NSDate *)start matchingComponents:(NSDateComponents *)components options:(NSCalendarOptions)options usingBlock:(void (NS_NOESCAPE ^)(NSDate *_Nullable date, BOOL exact, BOOL *stop))block NS_SWIFT_NAME(enumerateDates(startingAfter:matching:options:using:));
- (nullable NSDate *)nextDateAfterDate:(NSDate *)date matchingComponents:(NSDateComponents *)components options:(NSCalendarOptions)options;
- (nullable NSDate *)dateBySettingUnit:(NSCalendarUnit)unit value:(NSInteger)value ofDate:(NSDate *)date options:(NSCalendarOptions)options;
- (nullable NSDate *)dateBySettingHour:(NSInteger)hour minute:(NSInteger)minute second:(NSInteger)second ofDate:(NSDate *)date options:(NSCalendarOptions)options;
- (BOOL)date:(NSDate *)date matchesComponents:(NSDateComponents *)components;
@end
OBJC_EXPORT MISSING BRIDGED_TO("DateInterval") @interface NSDateInterval : NSObject <NSCopying, NSSecureCoding>
@property(readonly, copy) NSDate *startDate, *endDate;
@property(readonly) NSTimeInterval duration;
- (instancetype)initWithStartDate:(NSDate *)start duration:(NSTimeInterval)duration;
@end
OBJC_EXPORT MISSING @interface NSFormatter : NSObject <NSCopying, NSCoding>
- (nullable NSString *)stringForObjectValue:(nullable id)object;
@end
typedef NS_ENUM(NSUInteger, NSDateFormatterStyle){NSDateFormatterNoStyle NS_SWIFT_NAME(none), NSDateFormatterShortStyle NS_SWIFT_NAME(short), NSDateFormatterMediumStyle NS_SWIFT_NAME(medium), NSDateFormatterLongStyle NS_SWIFT_NAME(long), NSDateFormatterFullStyle NS_SWIFT_NAME(full)};
OBJC_EXPORT MISSING @interface NSDateFormatter : NSFormatter
- (NSString *)stringFromDate:(NSDate *)date;
- (nullable NSDate *)dateFromString:(NSString *)text;
@property NSDateFormatterStyle dateStyle, timeStyle;
@end
typedef NS_OPTIONS(NSUInteger, NSISO8601DateFormatOptions){NSISO8601DateFormatWithInternetDateTime = 0x773};
OBJC_EXPORT MISSING @interface NSISO8601DateFormatter : NSFormatter
@property NSISO8601DateFormatOptions formatOptions;
- (NSString *)stringFromDate:(NSDate *)date;
- (nullable NSDate *)dateFromString:(NSString *)text;
@end
OBJC_EXPORT MISSING BRIDGED_TO("PersonNameComponents") @interface NSPersonNameComponents : NSObject <NSCopying, NSSecureCoding>
@property(nullable, copy) NSString *namePrefix, *givenName, *middleName, *familyName, *nameSuffix, *nickname;
@property(nullable, copy) NSPersonNameComponents *phoneticRepresentation;
@end
OBJC_EXPORT MISSING @interface NSMeasurementFormatter : NSFormatter
- (NSString *)stringFromMeasurement:(NSMeasurement *)measurement;
@end
NS_ASSUME_NONNULL_END
