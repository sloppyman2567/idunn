// Time zones, calendars and date formats. Returns 42, or 1 after printing the line of the
// check that failed. Most cases are from the tests of swift-corelibs-foundation:
// TestTimeZone, TestNSCalendar, TestDateFormatter and TestISO8601DateFormatter.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *pattern, ...);

#define CHECK(...)                                                                                 \
    do {                                                                                           \
        if (!(__VA_ARGS__)) {                                                                      \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                       \
            return NO;                                                                             \
        }                                                                                          \
    } while (0)
#define CHECK_TEXT(value, expected)                                                                \
    do {                                                                                           \
        NSString *got = value;                                                                     \
        if (![got isEqualToString:expected]) {                                                     \
            printf("line %d: %s\n", __LINE__, got ? got.UTF8String : "nil");                       \
            return NO;                                                                             \
        }                                                                                          \
    } while (0)

static NSDate *at(double seconds) { return [NSDate dateWithTimeIntervalSince1970:seconds]; }
static NSDateFormatter *formatter(NSString *zone, NSString *format) {
    NSDateFormatter *result = [NSDateFormatter new];
    result.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    result.timeZone = [NSTimeZone timeZoneWithName:zone];
    if (format) result.dateFormat = format;
    return result;
}
static NSDate *read_text(NSString *text) { return [formatter(@"GMT", @"yyyy-MM-dd HH:mm:ss Z") dateFromString:text]; }

static BOOL check_zones(void) {
    // Tests/Dates.rs sets TZ.
    CHECK_TEXT([NSTimeZone systemTimeZone].name, @"America/New_York");
    CHECK([[NSTimeZone defaultTimeZone] isEqual:[NSTimeZone localTimeZone]]);
    NSTimeZone *fixed = [NSTimeZone timeZoneForSecondsFromGMT:-14400];
    CHECK_TEXT(fixed.name, @"GMT-0400");
    CHECK([fixed isEqual:[NSTimeZone timeZoneWithName:@"GMT-0400"]] && [NSTimeZone timeZoneWithName:@"GMT-0400"].secondsFromGMT == -14400);
    CHECK_TEXT([fixed localizedName:NSTimeZoneNameStyleGeneric locale:nil], @"GMT-04:00");
    CHECK(![NSTimeZone timeZoneWithName:@"GMT-9999"] && ![NSTimeZone timeZoneWithName:@"No/Where"] && ![NSTimeZone timeZoneWithName:@"../../etc/passwd"]);
    CHECK([NSTimeZone timeZoneForSecondsFromGMT:18 * 3600] && ![NSTimeZone timeZoneForSecondsFromGMT:-18 * 3600 - 1]);
    CHECK_TEXT([NSTimeZone timeZoneWithAbbreviation:@"AST"].name, @"America/Halifax");
    CHECK(![NSTimeZone timeZoneWithAbbreviation:@"XXX"] && [NSTimeZone knownTimeZoneNames].count > 300);

    NSTimeZone *london = [NSTimeZone timeZoneWithAbbreviation:@"BST"], *sydney = [NSTimeZone timeZoneWithName:@"Australia/Sydney"];
    NSDate *january = at(1514764800), *june = at(1528243200); // 2018-01-01 and 2018-06-06
    CHECK_TEXT([london nextDaylightSavingTimeTransitionAfterDate:january].description, @"2018-03-25 01:00:00 +0000");
    CHECK_TEXT([sydney nextDaylightSavingTimeTransitionAfterDate:january].description, @"2018-03-31 16:00:00 +0000");
    CHECK_TEXT([london nextDaylightSavingTimeTransitionAfterDate:june].description, @"2018-10-28 01:00:00 +0000");
    CHECK_TEXT([sydney nextDaylightSavingTimeTransitionAfterDate:at(4e9)].description, @"2096-10-06 16:00:00 +0000"); // by the rule
    CHECK(![[NSTimeZone timeZoneWithName:@"Europe/Moscow"] nextDaylightSavingTimeTransitionAfterDate:january]);
    CHECK(![[NSTimeZone timeZoneForSecondsFromGMT:0] nextDaylightSavingTimeTransition]);
    CHECK([london isDaylightSavingTimeForDate:june] && [london daylightSavingTimeOffsetForDate:june] == 3600 && ![london daylightSavingTimeOffsetForDate:january]);

    // The names are from Unicode's CLDR, English.
    NSTimeZone *york = [NSTimeZone systemTimeZone];
    CHECK_TEXT([york localizedName:NSTimeZoneNameStyleStandard locale:nil], @"Eastern Standard Time");
    CHECK_TEXT([york localizedName:NSTimeZoneNameStyleShortStandard locale:nil], @"EST");
    CHECK_TEXT([york localizedName:NSTimeZoneNameStyleGeneric locale:nil], @"Eastern Time");
    CHECK_TEXT([york localizedName:NSTimeZoneNameStyleDaylightSaving locale:nil], @"Eastern Daylight Time");
    CHECK_TEXT([york localizedName:NSTimeZoneNameStyleShortDaylightSaving locale:nil], @"EDT");
    CHECK_TEXT([york localizedName:NSTimeZoneNameStyleShortGeneric locale:nil], @"ET");
    CHECK_TEXT([york abbreviationForDate:june], @"EDT");
    CHECK_TEXT([[NSTimeZone timeZoneWithName:@"Asia/Shanghai"] abbreviationForDate:june], @"GMT+8"); // not America's CST

    [NSTimeZone setDefaultTimeZone:sydney];
    CHECK([[NSTimeZone defaultTimeZone] isEqual:sydney] && [[NSCalendar currentCalendar].timeZone isEqual:sydney] && ![[NSTimeZone systemTimeZone] isEqual:sydney]);
    [NSTimeZone setDefaultTimeZone:nil];
    return [[NSTimeZone defaultTimeZone] isEqual:york];
}

static NSDateComponents *parts_of(NSInteger year, NSInteger month, NSInteger day) {
    NSDateComponents *parts = [NSDateComponents new];
    parts.year = year;
    parts.month = month;
    parts.day = day;
    return parts;
}
static BOOL check_calendar(void) {
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    CHECK(![NSCalendar calendarWithIdentifier:@"Not a calendar"] && calendar.firstWeekday == 1);
    // Swift reads the names of all calendars, also of those that are not there.
    NSArray *names = @[
        NSCalendarIdentifierBuddhist, NSCalendarIdentifierChinese, NSCalendarIdentifierCoptic, NSCalendarIdentifierEthiopicAmeteAlem,
        NSCalendarIdentifierEthiopicAmeteMihret, NSCalendarIdentifierHebrew, NSCalendarIdentifierIndian, NSCalendarIdentifierIslamic,
        NSCalendarIdentifierIslamicCivil, NSCalendarIdentifierIslamicTabular, NSCalendarIdentifierIslamicUmmAlQura,
        NSCalendarIdentifierJapanese, NSCalendarIdentifierPersian, NSCalendarIdentifierRepublicOfChina
    ];
    CHECK([[names componentsJoinedByString:@" "] isEqualToString:@"buddhist chinese coptic ethiopic-amete-alem ethiopic hebrew indian islamic "
                                                                 @"islamic-civil islamic-tbla islamic-umalqura japanese persian roc"]);
    for (NSString *name in names) CHECK(![NSCalendar calendarWithIdentifier:name]);
    NSCalendar *copy = [calendar copy];
    CHECK([copy isEqual:calendar] && copy != calendar);
    copy.firstWeekday = 4;
    CHECK(![copy isEqual:calendar] && calendar.firstWeekday == 1);

    // Clocks that go forward at midnight, and back.
    calendar.timeZone = [NSTimeZone timeZoneWithName:@"America/Sao_Paulo"];
    CHECK_TEXT([calendar startOfDayForDate:read_text(@"2013-10-20 13:10:20 -0200")].description, @"2013-10-20 03:00:00 +0000");
    CHECK_TEXT([calendar startOfDayForDate:read_text(@"2014-02-15 23:59:59 -0300")].description, @"2014-02-15 02:00:00 +0000");
    calendar.timeZone = [NSTimeZone timeZoneWithName:@"America/Los_Angeles"];
    NSDate *first = read_text(@"2014-11-02 01:30:00 -0700"), *second = read_text(@"2014-11-02 01:30:00 -0800");
    CHECK([calendar compareDate:first toDate:second toUnitGranularity:NSCalendarUnitDay] == NSOrderedSame);
    CHECK([calendar compareDate:first toDate:second toUnitGranularity:NSCalendarUnitHour] == NSOrderedAscending);
    NSDateComponents *parts = parts_of(2014, 11, 2);
    parts.hour = 1;
    parts.minute = 30;
    CHECK([[calendar dateFromComponents:parts] isEqual:first]); // the first of two
    parts = parts_of(2014, 3, 9);
    parts.hour = 2;
    CHECK([[calendar dateFromComponents:parts] isEqual:read_text(@"2014-03-09 03:00:00 -0700")] && ![parts isValidDateInCalendar:calendar]);
    // A day more is the same time on the clock.
    CHECK([[calendar dateByAddingUnit:NSCalendarUnitDay value:1 toDate:read_text(@"2014-11-01 12:00:00 -0700") options:0]
        isEqual:read_text(@"2014-11-02 12:00:00 -0800")]);

    calendar.timeZone = [NSTimeZone timeZoneWithName:@"GMT"];
    NSDate *date = read_text(@"2013-09-20 23:20:28 +0000");
    CHECK([[calendar dateByAddingUnit:NSCalendarUnitHour value:12 toDate:date options:NSCalendarWrapComponents] isEqual:read_text(@"2013-09-20 11:20:28 +0000")]);
    date = [calendar dateFromComponents:parts_of(2016, 1, 31)];
    CHECK_TEXT([calendar dateByAddingUnit:NSCalendarUnitMonth value:1 toDate:date options:0].description, @"2016-02-29 00:00:00 +0000");
    CHECK_TEXT([calendar dateByAddingUnit:NSCalendarUnitMonth value:-2 toDate:date options:0].description, @"2015-11-30 00:00:00 +0000");
    CHECK_TEXT([calendar dateFromComponents:parts_of(2015, 14, 31)].description, @"2016-03-02 00:00:00 +0000"); // too much goes on
    CHECK_TEXT([calendar dateFromComponents:[NSDateComponents new]].description, @"0001-01-01 00:00:00 +0000");
    NSDateComponents *between = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitHour
                                            fromDate:read_text(@"2014-01-31 10:00:00 +0000")
                                              toDate:read_text(@"2016-03-02 09:00:00 +0000")
                                             options:0];
    CHECK(between.year == 2 && between.month == 1 && between.day == 1 && between.hour == 23 && between.minute == NSDateComponentUndefined);
    between = [calendar components:NSCalendarUnitDay fromDate:read_text(@"2014-01-02 00:00:00 +0000") toDate:read_text(@"2013-12-31 12:00:00 +0000") options:0];
    CHECK(between.day == -1);

    NSCalendarUnit week = NSCalendarUnitYearForWeekOfYear | NSCalendarUnitWeekOfYear | NSCalendarUnitWeekday;
    NSCalendar *iso = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierISO8601];
    iso.timeZone = calendar.timeZone;
    // 1998 begins on a Thursday, as in UTS 35 under "Week of Year".
    date = [calendar dateFromComponents:parts_of(1998, 1, 1)];
    parts = [iso components:week fromDate:date];
    CHECK(parts.yearForWeekOfYear == 1998 && parts.weekOfYear == 1 && parts.weekday == 5 && [[iso dateFromComponents:parts] isEqual:date]);
    iso.firstWeekday = 1;
    parts = [iso components:week fromDate:date];
    CHECK(parts.yearForWeekOfYear == 1997 && parts.weekOfYear == 53 && [[iso dateFromComponents:parts] isEqual:date]);
    parts = [NSDateComponents new]; // the third Monday of January 2024
    parts.year = 2024;
    parts.weekday = 2;
    parts.weekdayOrdinal = 3;
    CHECK_TEXT([calendar dateFromComponents:parts].description, @"2024-01-15 00:00:00 +0000");
    parts = [calendar components:NSCalendarUnitEra | NSCalendarUnitYear fromDate:at(-62135596801)];
    CHECK(parts.era == 0 && parts.year == 1); // the last second of 1 BC

    NSRange days = [calendar rangeOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitMonth forDate:[calendar dateFromComponents:parts_of(2016, 2, 1)]];
    CHECK(days.location == 1 && days.length == 29);
    CHECK([calendar rangeOfUnit:NSCalendarUnitYear inUnit:NSCalendarUnitMonth forDate:date].location == NSNotFound);
    CHECK([calendar ordinalityOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitYear forDate:[calendar dateFromComponents:parts_of(2016, 12, 31)]] == 366);
    CHECK([calendar ordinalityOfUnit:NSCalendarUnitHour inUnit:NSCalendarUnitDay forDate:at(2700)] == 1);
    // Nothing a program passes may bring it down.
    parts = parts_of(INT64_MAX - 1, INT64_MIN, -5);
    CHECK(![calendar dateFromComponents:parts] && ![calendar components:week fromDate:at(__builtin_inf())] && ![calendar components:week fromDate:at(__builtin_nan(""))]);
    CHECK(![calendar dateByAddingUnit:NSCalendarUnitYear value:INT64_MIN toDate:date options:0] && ![calendar dateFromComponents:nil]);
    return [calendar isDateInToday:[NSDate date]] && [calendar isDateInTomorrow:[NSDate dateWithTimeIntervalSinceNow:86400]];
}

static BOOL check_formats(void) {
    NSDateFormatter *format = formatter(@"GMT", nil);
    NSDate *date = at(1456358399); // 2016-02-24 23:59:59
    struct {
        __unsafe_unretained NSString *format, *text;
        NSDateFormatterStyle date, time;
    } styles[] = {{@"", @"", 0, 0},
                  {@"M/d/yy, h:mm a", @"2/24/16, 11:59 PM", NSDateFormatterShortStyle, NSDateFormatterShortStyle},
                  {@"MMMM d, y 'at' h:mm:ss a z", @"February 24, 2016 at 11:59:59 PM GMT", NSDateFormatterLongStyle, NSDateFormatterLongStyle},
                  {@"EEEE, MMMM d, y 'at' h:mm:ss a zzzz", @"Wednesday, February 24, 2016 at 11:59:59 PM Greenwich Mean Time", NSDateFormatterFullStyle, NSDateFormatterFullStyle}};
    for (int i = 0; i < 4; i++) {
        format.dateStyle = styles[i].date;
        format.timeStyle = styles[i].time;
        CHECK_TEXT(format.dateFormat, styles[i].format);
        CHECK_TEXT([format stringFromDate:date], styles[i].text);
    }
    // Patterns and most results are in the tables of UTS 35, part 4.
    struct {
        __unsafe_unretained NSString *format, *text;
    } patterns[] = {{@"yyyy.MM.dd G 'at' HH:mm:ss zzz", @"1996.07.10 AD at 15:08:56 PDT"},
                    {@"EEE, MMM d, ''yy", @"Wed, Jul 10, '96"},
                    {@"h:mm a", @"3:08 PM"},
                    {@"hh 'o''clock' a, zzzz", @"03 o'clock PM, Pacific Daylight Time"},
                    {@"K:mm a, z", @"3:08 PM, PDT"},
                    {@"yyyyy.MMMM.dd GGG hh:mm aaa", @"01996.July.10 AD 03:08 PM"},
                    {@"Z ZZZZ ZZZZZ X XX XXX x O OOOO VV", @"-0700 GMT-07:00 -07:00 -07 -0700 -07:00 -07 GMT-7 GMT-07:00 America/Los_Angeles"},
                    {@"Q QQ QQQ QQQQ M MMMMM D F k S SS SSS SSSSS", @"3 03 Q3 3rd quarter 7 J 192 2 15 2 25 250 25000"},
                    {@"E EEEEE EEEEEE e ee GGGG u YYYY-'W'ww W", @"Wed W We 4 04 Anno Domini 1996 1996-W28 2"}};
    date = at(837036536.25); // 1996-07-10 15:08:56.25 PDT
    for (int i = 0; i < 9; i++) {
        format = formatter(@"America/Los_Angeles", patterns[i].format);
        format.calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
        CHECK_TEXT([format stringFromDate:date], patterns[i].text);
    }
    CHECK_TEXT([formatter(@"Asia/Kolkata", @"Z z") stringFromDate:date], @"+0530 GMT+5:30");
    CHECK_TEXT([formatter(@"UTC", @"XXX") stringFromDate:date], @"Z");

    // Reading.
    format = formatter(@"UTC", @"yyyy-MM-dd");
    CHECK(![format dateFromString:@"2018-03-09T10:25:16+01:00"] && ![format dateFromString:@""] && ![format dateFromString:nil]);
    CHECK_TEXT([format dateFromString:@" \t\u00a0\u20092018-03-09\u3000 "].description, @"2018-03-09 00:00:00 +0000");
    CHECK(![format dateFromString:@"2018-02-30"] && ![format dateFromString:@"2018-13-01"] && ![format dateFromString:@"2018-1-x"]);
    format.lenient = YES;
    CHECK_TEXT([format dateFromString:@"2018-02-30"].description, @"2018-03-02 00:00:00 +0000");
    format = formatter(@"UTC", @"yyyy-MM-dd'T'HH:mm:ssZZZZZ");
    CHECK(![format dateFromString:@"2018-03-09"]);
    CHECK_TEXT([format dateFromString:@"2018-03-09T10:25:16+01:00"].description, @"2018-03-09 09:25:16 +0000");
    CHECK_TEXT([format dateFromString:@"2018-03-09T10:25:16Z"].description, @"2018-03-09 10:25:16 +0000");
    CHECK_TEXT([formatter(@"UTC", @"EEE, dd MMM yyyy HH:mm:ss zzz") dateFromString:@"fri, 09 march 2018 10:25:16 PST"].description, @"2018-03-09 18:25:16 +0000");
    CHECK_TEXT([formatter(@"UTC", @"yyyyMMddHHmmss") dateFromString:@"20180309102516"].description, @"2018-03-09 10:25:16 +0000");
    CHECK_TEXT([formatter(@"UTC", @"h:mm a") dateFromString:@"12:05 am"].description, @"2000-01-01 00:05:00 +0000");
    CHECK_TEXT([formatter(@"America/New_York", @"yyyy-MM-dd HH:mm") dateFromString:@"2018-07-04 12:00"].description, @"2018-07-04 16:00:00 +0000");
    CHECK([[formatter(@"GMT", @"yyyy/MM/dd HH:mm:ss.SSSS zzz") dateFromString:@"2016/10/08 22:31:00.0713 GMT"] timeIntervalSince1970] - 1475965860.0713 < 1e-6);
    // Two digits are 1950 to 2049, or the hundred years from a date, as Apple's page has it.
    format = formatter(@"UTC", @"MMMM d, yy");
    CHECK_TEXT([format dateFromString:@"March 1, 49"].description, @"2049-03-01 00:00:00 +0000");
    CHECK_TEXT([format dateFromString:@"March 1, 50"].description, @"1950-03-01 00:00:00 +0000");
    format.twoDigitStartDate = at(189734400); // January 6, 1976
    CHECK_TEXT([format dateFromString:@"January 1, 76"].description, @"2076-01-01 00:00:00 +0000");
    CHECK_TEXT([format dateFromString:@"February 14, 76"].description, @"1976-02-14 00:00:00 +0000");
    format = formatter(@"UTC", @"HH:mm");
    format.defaultDate = date;
    CHECK_TEXT([format dateFromString:@"07:30"].description, @"1996-07-10 07:30:56 +0000");
    NSDateFormatter *copy = [format copy];
    copy.dateFormat = @"yyyy";
    CHECK([format.dateFormat isEqualToString:@"HH:mm"] && [copy.timeZone isEqual:format.timeZone]);
    CHECK(![format stringFromDate:nil] && ![format stringFromDate:at(__builtin_inf())]);
    return [[NSDateFormatter new] stringFromDate:date].length == 0;
}

static BOOL check_iso_formats(void) {
    enum {
        YEAR = NSISO8601DateFormatWithYear, MONTH = NSISO8601DateFormatWithMonth, WEEK = NSISO8601DateFormatWithWeekOfYear,
        DAY = NSISO8601DateFormatWithDay, TIME = NSISO8601DateFormatWithTime, ZONE = NSISO8601DateFormatWithTimeZone,
        SPACE = NSISO8601DateFormatWithSpaceBetweenDateAndTime, DASH = NSISO8601DateFormatWithDashSeparatorInDate,
        COLON = NSISO8601DateFormatWithColonSeparatorInTime, ZONE_COLON = NSISO8601DateFormatWithColonSeparatorInTimeZone,
        FRACTION = NSISO8601DateFormatWithFractionalSeconds, FULL_DATE = NSISO8601DateFormatWithFullDate,
        FULL_TIME = NSISO8601DateFormatWithFullTime, INTERNET = NSISO8601DateFormatWithInternetDateTime
    };
    struct {
        NSUInteger options;
        __unsafe_unretained NSString *greenwich, *pacific;
    } cases[] = {{INTERNET, @"2016-10-08T22:31:00Z", @"2016-10-08T15:31:00-07:00"},
                 {INTERNET | SPACE | FRACTION, @"2016-10-08 22:31:00.071Z", nil},
                 {FULL_TIME | FRACTION, @"22:31:00.071Z", nil},
                 {FULL_DATE | ZONE, nil, @"2016-10-08-0700"},
                 {TIME | ZONE, nil, @"153100-0700"},
                 {DAY | TIME, @"282T223100", nil},
                 {WEEK | TIME, @"W40T223100", nil},
                 {DAY | WEEK | TIME, @"W4006T223100", nil},
                 {WEEK | MONTH | TIME | COLON | SPACE | DASH | FRACTION, @"10-W40 22:31:00.071", nil},
                 {DAY | WEEK | MONTH | FRACTION, @"10W4006", nil},
                 {DAY | MONTH | ZONE, nil, @"1008-0700"},
                 {DAY | WEEK | MONTH | ZONE | ZONE_COLON | DASH, nil, @"10-W40-06-07:00"}};
    NSISO8601DateFormatter *format = [NSISO8601DateFormatter new];
    NSDate *date = at(1475965860.0713);
    CHECK(format.formatOptions == INTERNET && [format.timeZone.name isEqualToString:@"GMT"]);
    for (int i = 0; i < 12; i++) {
        format.formatOptions = cases[i].options;
        format.timeZone = nil;
        if (cases[i].greenwich) CHECK_TEXT([format stringFromDate:date], cases[i].greenwich);
        format.timeZone = [NSTimeZone timeZoneWithName:@"America/Los_Angeles"];
        if (cases[i].pacific) CHECK_TEXT([format stringFromDate:date], cases[i].pacific);
    }
    format = [NSISO8601DateFormatter new];
    CHECK_TEXT([format dateFromString:@"2016-10-08T00:00:00Z"].description, @"2016-10-08 00:00:00 +0000");
    CHECK_TEXT([format dateFromString:@"2016-10-08T00:00:00+0600"].description, @"2016-10-07 18:00:00 +0000");
    CHECK(![format dateFromString:@"12345"] && ![format dateFromString:@"2016-10-08T00:00:00.5Z"]);
    return YES;
}

int main(void) {
    @autoreleasepool {
        return check_zones() && check_calendar() && check_formats() && check_iso_formats() ? 42 : 1;
    }
}
