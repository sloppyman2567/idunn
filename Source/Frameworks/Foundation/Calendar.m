// NSCalendar and NSDateComponents. There are the Gregorian calendar and the one of
// ISO 8601, which differ in the weeks. Both go back without a gap in 1582, as Apple says.
#include "Formats.h"

NSString *const NSCalendarIdentifierGregorian = @"gregorian";
NSString *const NSCalendarIdentifierISO8601 = @"iso8601";
// These calendars are not there, but Swift's Calendar reads every name before it makes one.
// The texts are those in CFLocaleKeys.c of swift-corelibs-foundation.
NSString *const NSCalendarIdentifierBuddhist = @"buddhist";
NSString *const NSCalendarIdentifierChinese = @"chinese";
NSString *const NSCalendarIdentifierCoptic = @"coptic";
NSString *const NSCalendarIdentifierEthiopicAmeteAlem = @"ethiopic-amete-alem";
NSString *const NSCalendarIdentifierEthiopicAmeteMihret = @"ethiopic";
NSString *const NSCalendarIdentifierHebrew = @"hebrew";
NSString *const NSCalendarIdentifierIndian = @"indian";
NSString *const NSCalendarIdentifierIslamic = @"islamic";
NSString *const NSCalendarIdentifierIslamicCivil = @"islamic-civil";
NSString *const NSCalendarIdentifierIslamicTabular = @"islamic-tbla";
NSString *const NSCalendarIdentifierIslamicUmmAlQura = @"islamic-umalqura";
NSString *const NSCalendarIdentifierJapanese = @"japanese";
NSString *const NSCalendarIdentifierPersian = @"persian";
NSString *const NSCalendarIdentifierRepublicOfChina = @"roc";

static const double REFERENCE = 978307200; // from 1970 to 2001
static const long long LARGEST = 100000000000; // no part of a date is larger
enum { DAY = 86400, MOST_YEARS = 5000000 };

// ---- The parts of a date ----

// Each part has the number of its bit in NSCalendarUnit.
enum { ERA = 1, YEAR, MONTH, DAY_OF_MONTH, HOUR, MINUTE, SECOND, WEEKDAY = 9, WEEKDAY_ORDINAL, QUARTER, WEEK_OF_MONTH, WEEK_OF_YEAR,
       WEEK_YEAR, NANOSECOND, PARTS };

@implementation NSDateComponents {
    @package
    NSInteger values[PARTS];
}
- (instancetype)init {
    if ((self = [super init])) {
        for (int i = 0; i < PARTS; i++) values[i] = NSDateComponentUndefined;
    }
    return self;
}
#define PART(name, Name, part)                                                                                         \
    -(NSInteger)name {                                                                                                 \
        return values[part];                                                                                           \
    }                                                                                                                  \
    -(void)set##Name : (NSInteger)value {                                                                              \
        values[part] = value;                                                                                          \
    }
PART(era, Era, ERA)
PART(year, Year, YEAR)
PART(month, Month, MONTH)
PART(day, Day, DAY_OF_MONTH)
PART(hour, Hour, HOUR)
PART(minute, Minute, MINUTE)
PART(second, Second, SECOND)
PART(nanosecond, Nanosecond, NANOSECOND)
PART(weekday, Weekday, WEEKDAY)
PART(weekdayOrdinal, WeekdayOrdinal, WEEKDAY_ORDINAL)
PART(quarter, Quarter, QUARTER)
PART(weekOfMonth, WeekOfMonth, WEEK_OF_MONTH)
PART(weekOfYear, WeekOfYear, WEEK_OF_YEAR)
PART(yearForWeekOfYear, YearForWeekOfYear, WEEK_YEAR)
#undef PART
static int part_of(NSCalendarUnit unit) {
    int part = unit ? __builtin_ctzl(unit) : 0;
    return part >= ERA && part < PARTS && part != 8 && unit == 1ul << part ? part : 0;
}
- (void)setValue:(NSInteger)value forComponent:(NSCalendarUnit)unit {
    if (part_of(unit)) values[part_of(unit)] = value;
}
- (NSInteger)valueForComponent:(NSCalendarUnit)unit {
    return part_of(unit) ? values[part_of(unit)] : NSDateComponentUndefined;
}
- (NSDate *)date {
    NSCalendar *calendar = _calendar;
    if (_timeZone) (calendar = [calendar copy]).timeZone = _timeZone;
    return [calendar dateFromComponents:self];
}
- (BOOL)isValidDate {
    return _calendar && [self isValidDateInCalendar:_calendar];
}
// Whether the date has the same parts that made it.
- (BOOL)isValidDateInCalendar:(NSCalendar *)calendar {
    calendar = [calendar copy];
    if (_timeZone) calendar.timeZone = _timeZone;
    NSCalendarUnit units = 0;
    for (int i = 0; i < PARTS; i++) {
        if (values[i] != NSDateComponentUndefined) units |= 1ul << i;
    }
    NSDate *date = [calendar dateFromComponents:self];
    NSDateComponents *real = date ? [calendar components:units fromDate:date] : nil;
    return real && !memcmp(real->values, values, sizeof values);
}
- (id)copyWithZone:(void *)zone {
    NSDateComponents *copy = [[self class] new];
    memcpy(copy->values, values, sizeof values);
    copy->_calendar = [_calendar copy];
    copy->_timeZone = _timeZone;
    copy->_leapMonth = _leapMonth;
    return copy;
}
- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:[NSDateComponents class]]) return NO;
    NSDateComponents *other = object;
    return !memcmp(values, other->values, sizeof values) && _leapMonth == other->_leapMonth &&
           (_calendar == other->_calendar || [_calendar isEqual:other->_calendar]) &&
           (_timeZone == other->_timeZone || [_timeZone isEqual:other->_timeZone]);
}
- (NSUInteger)hash {
    NSUInteger result = 0;
    for (int i = 0; i < PARTS; i++) result = result * 31 + (NSUInteger)values[i];
    return result;
}
- (NSString *)description {
    static NSString *const names[PARTS] = {
        [ERA] = @"Era", [YEAR] = @"Calendar Year", [MONTH] = @"Month", [DAY_OF_MONTH] = @"Day", [HOUR] = @"Hour", [MINUTE] = @"Minute",
        [SECOND] = @"Second", [WEEKDAY] = @"Weekday", [WEEKDAY_ORDINAL] = @"Weekday Ordinal", [QUARTER] = @"Quarter",
        [WEEK_OF_MONTH] = @"Week of Month", [WEEK_OF_YEAR] = @"Week of Year", [WEEK_YEAR] = @"Week Year", [NANOSECOND] = @"Nanosecond"};
    NSMutableString *text = [NSMutableString stringWithFormat:@"<%@: %p> {", [self class], (__bridge void *)self];
    for (int i = 0; i < PARTS; i++) {
        if (values[i] != NSDateComponentUndefined) [text appendFormat:@"\n    %@: %ld", names[i], values[i]];
    }
    return [text stringByAppendingString:@"}"];
}
@end

// ---- Days ----

static int days_in_month(int year, int month) {
    return (int)(month == 12 ? 31 : idunn_days(year, month + 1, 1) - idunn_days(year, month, 1));
}
static int days_in_year(int year) { return (int)(idunn_days(year + 1, 1, 1) - idunn_days(year, 1, 1)); }
static long long floor_div(long long value, long long by) { return value / by - (value % by < 0); }

// 1 is Sunday.
static int weekday_of(long long day) { return (int)(((day + 4) % 7 + 7) % 7) + 1; }

void idunn_split_date(double seconds, NSCalendar *calendar, struct date *out) {
    NSInteger offset = [calendar.timeZone idunnOffset:seconds isSummer:NULL name:NULL];
    double whole = __builtin_floor(seconds);
    long long local = (long long)whole + (long long)REFERENCE + offset;
    out->nanosecond = (int)((seconds - whole) * 1e9);
    out->day_number = floor_div(local, DAY);
    out->second = (int)(local - out->day_number * DAY);
    idunn_civil_date(out->day_number, &out->year, &out->month, &out->day);
    out->day_of_year = (int)(out->day_number - idunn_days(out->year, 1, 1)) + 1;
    out->weekday = weekday_of(out->day_number);
    // Weeks count from the first with enough days.
    int first = (int)calendar.firstWeekday, least = (int)calendar.minimumDaysInFirstWeek;
#define WEEK(day_in_it, start)                                                                                         \
    (((day_in_it)-1 + (start)) / 7 + (7 - (start) >= least))
#define START(day) ((weekday_of(day) - first + 7) % 7) // where in its week a day is
    long long month_start = out->day_number - out->day + 1, year_start = out->day_number - out->day_of_year + 1;
    out->week_of_month = WEEK(out->day, START(month_start));
    out->week_year = out->year;
    out->week_of_year = WEEK(out->day_of_year, START(year_start));
    long long next_start = year_start + days_in_year(out->year);
    int in_next = START(next_start);
    if (!out->week_of_year) {
        out->week_year--;
        year_start -= days_in_year(out->year - 1);
        out->week_of_year = WEEK(out->day_number - year_start + 1, START(year_start));
    } else if (7 - in_next >= least && out->day_number >= next_start - in_next) {
        out->week_year++;
        out->week_of_year = 1;
    }
#undef WEEK
#undef START
}

@implementation NSCalendar
@synthesize timeZone = _timeZone;
+ (id)calendarWithIdentifier:(NSString *)identifier {
    return [[self alloc] initWithCalendarIdentifier:identifier];
}
- (id)initWithCalendarIdentifier:(NSString *)identifier {
    BOOL is_iso = [identifier isEqualToString:NSCalendarIdentifierISO8601];
    if ((!is_iso && ![identifier isEqualToString:NSCalendarIdentifierGregorian]) || !(self = [super init])) return nil;
    _calendarIdentifier = [identifier copy];
    _timeZone = [NSTimeZone defaultTimeZone];
    _firstWeekday = is_iso ? 2 : 1;
    _minimumDaysInFirstWeek = is_iso ? 4 : 1;
    return self;
}
// How weeks start in a country, from weekData in CLDR's supplementalData.xml.
static BOOL is_in(NSString *country, NSString *list) { return country && [list rangeOfString:country].location != NSNotFound; }
+ (NSCalendar *)currentCalendar {
    NSCalendar *calendar = [self calendarWithIdentifier:NSCalendarIdentifierGregorian];
    calendar.locale = [NSLocale currentLocale];
    NSString *country = calendar.locale.countryCode;
    BOOL sunday = !country || is_in(country, @"AG AS BD BR BS BT BW BZ CA CO DM DO ET GT GU HK HN ID IL IN IS JM JP KE KH KR LA MH MM MO MT MX MZ "
                                             @"NI NP PA PE PH PK PR PT PY SA SG SV TH TT TW UM US VE VI WS YE ZA ZW");
    BOOL saturday = is_in(country, @"AF BH DJ DZ EG IQ IR JO KW LY OM QA SD SY");
    calendar.firstWeekday = sunday ? 1 : saturday ? 7 : [country isEqualToString:@"MV"] ? 6 : 2;
    calendar.minimumDaysInFirstWeek = is_in(country, @"AD AN AT AX BE BG CH CZ DE DK EE ES FI FJ FO FR GB GE GF GG GI GP GR HU IE IM IS IT JE LI LT LU "
                                                     @"MC MQ NL NO PL PT RE RU SE SJ SK SM VA") ? 4 : 1;
    return calendar;
}
+ (NSCalendar *)autoupdatingCurrentCalendar {
    return [self currentCalendar]; // the environment does not change
}
- (void)setTimeZone:(NSTimeZone *)zone {
    @synchronized(self) {
        _timeZone = zone ? [zone copy] : [NSTimeZone defaultTimeZone];
    }
}
- (NSTimeZone *)timeZone {
    @synchronized(self) {
        return _timeZone;
    }
}
- (void)setFirstWeekday:(NSUInteger)day {
    if (day >= 1 && day <= 7) _firstWeekday = day;
}
- (void)setMinimumDaysInFirstWeek:(NSUInteger)days {
    _minimumDaysInFirstWeek = days < 1 ? 1 : days > 7 ? 7 : days;
}
- (id)copyWithZone:(void *)zone {
    NSCalendar *copy = [[[self class] alloc] initWithCalendarIdentifier:_calendarIdentifier];
    copy.timeZone = self.timeZone;
    copy->_locale = _locale;
    copy->_firstWeekday = _firstWeekday;
    copy->_minimumDaysInFirstWeek = _minimumDaysInFirstWeek;
    return copy;
}
- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:[NSCalendar class]]) return NO;
    NSCalendar *other = object;
    return [_calendarIdentifier isEqualToString:other.calendarIdentifier] && [self.timeZone isEqual:other.timeZone] &&
           (_locale == other.locale || [_locale isEqual:other.locale]) && _firstWeekday == other.firstWeekday &&
           _minimumDaysInFirstWeek == other.minimumDaysInFirstWeek;
}
- (NSUInteger)hash {
    return _calendarIdentifier.hash ^ self.timeZone.hash ^ _firstWeekday;
}

// ---- Dates to parts ----

- (BOOL)split:(NSDate *)date into:(struct date *)out {
    double seconds = date.timeIntervalSinceReferenceDate;
    if (!date || !(__builtin_fabs(seconds) < MOST_YEARS * 366.0 * DAY)) return NO;
    idunn_split_date(seconds, self, out);
    return YES;
}
- (NSDateComponents *)components:(NSCalendarUnit)units fromDate:(NSDate *)date {
    struct date d;
    if (![self split:date into:&d]) return nil;
    NSDateComponents *result = [NSDateComponents new];
    NSInteger all[PARTS] = {[ERA] = d.year > 0,
                            [YEAR] = d.year > 0 ? d.year : 1 - d.year,
                            [MONTH] = d.month,
                            [DAY_OF_MONTH] = d.day,
                            [HOUR] = d.second / 3600,
                            [MINUTE] = d.second / 60 % 60,
                            [SECOND] = d.second % 60,
                            [WEEKDAY] = d.weekday,
                            [WEEKDAY_ORDINAL] = (d.day - 1) / 7 + 1,
                            [QUARTER] = (d.month - 1) / 3 + 1,
                            [WEEK_OF_MONTH] = d.week_of_month,
                            [WEEK_OF_YEAR] = d.week_of_year,
                            [WEEK_YEAR] = d.week_year,
                            [NANOSECOND] = d.nanosecond};
    for (int i = 0; i < PARTS; i++) {
        if (part_of(units & 1ul << i)) result->values[i] = all[i];
    }
    if (units & NSCalendarUnitCalendar) result.calendar = self;
    if (units & NSCalendarUnitTimeZone) result.timeZone = self.timeZone;
    return result;
}
- (NSDateComponents *)componentsInTimeZone:(NSTimeZone *)zone fromDate:(NSDate *)date {
    NSCalendar *there = [self copy];
    there.timeZone = zone;
    NSCalendarUnit units = NSCalendarUnitCalendar | NSCalendarUnitTimeZone;
    for (int i = ERA; i < PARTS; i++) units |= 1ul << i;
    return [there components:units fromDate:date];
}
- (NSInteger)component:(NSCalendarUnit)unit fromDate:(NSDate *)date {
    return [[self components:unit fromDate:date] valueForComponent:unit];
}

// ---- Parts to dates ----

// The time at which the clocks show this. An hour that comes twice is the first one,
// and one that is left out moves on by the hour that is missing.
static NSDate *date_at(NSTimeZone *zone, double wall) {
    double utc = wall - REFERENCE;
    NSInteger before = [zone idunnOffset:utc - DAY isSummer:NULL name:NULL], after = [zone idunnOffset:utc + DAY isSummer:NULL name:NULL];
    BOOL is_after = [zone idunnOffset:utc - before isSummer:NULL name:NULL] != before &&
                    [zone idunnOffset:utc - after isSummer:NULL name:NULL] == after;
    return [NSDate dateWithTimeIntervalSinceReferenceDate:utc - (is_after ? after : before)];
}
static NSDate *date_of(NSTimeZone *zone, long long day, double second) { return date_at(zone, (double)(day * DAY) + second); }

// The first day of the week with number 1.
- (long long)firstWeekFrom:(long long)start {
    int in_week = (weekday_of(start) - (int)_firstWeekday + 7) % 7;
    return start - in_week + (7 - in_week >= (int)_minimumDaysInFirstWeek ? 0 : 7);
}
- (NSDate *)dateFromComponents:(NSDateComponents *)parts {
    NSInteger v[PARTS];
    BOOL has[PARTS];
    if (!parts) return nil;
    for (int i = 0; i < PARTS; i++) {
        has[i] = parts->values[i] != NSDateComponentUndefined;
        v[i] = has[i] ? parts->values[i] : i == YEAR || i == MONTH || i == DAY_OF_MONTH ? 1 : 0;
        if (v[i] > LARGEST || v[i] < -LARGEST) return nil;
    }
    if (has[QUARTER] && !has[MONTH]) v[MONTH] = v[QUARTER] * 3 - 2;
    long long year = has[ERA] && !v[ERA] ? 1 - v[YEAR] : v[YEAR], months = v[MONTH] - 1;
    year += floor_div(months, 12);
    if (year > MOST_YEARS || year < -MOST_YEARS || v[WEEK_YEAR] > MOST_YEARS || v[WEEK_YEAR] < -MOST_YEARS) return nil;
    long long start = idunn_days((int)year, (int)(months - floor_div(months, 12) * 12) + 1, 1), day;
    int in_week = has[WEEKDAY] ? (int)((v[WEEKDAY] - (NSInteger)_firstWeekday) % 7 + 7) % 7 : 0;
    // A day of a month counts before weeks, as Apple says.
    if (has[DAY_OF_MONTH]) {
        day = start + v[DAY_OF_MONTH] - 1;
    } else if (has[WEEKDAY] && has[WEEKDAY_ORDINAL]) {
        day = start + ((v[WEEKDAY] - weekday_of(start)) % 7 + 7) % 7 + (v[WEEKDAY_ORDINAL] - 1) * 7;
    } else if (has[WEEK_OF_MONTH]) {
        day = [self firstWeekFrom:start] + (v[WEEK_OF_MONTH] - 1) * 7 + in_week;
    } else if (has[WEEK_OF_YEAR] || (has[WEEK_YEAR] && !has[YEAR])) {
        int week_year = (int)(has[WEEK_YEAR] ? v[WEEK_YEAR] : year);
        day = [self firstWeekFrom:idunn_days(week_year, 1, 1)] + (has[WEEK_OF_YEAR] ? v[WEEK_OF_YEAR] - 1 : 0) * 7 + in_week;
    } else {
        day = start;
    }
    double second = (double)(v[HOUR] * 3600 + v[MINUTE] * 60 + v[SECOND]) + (double)v[NANOSECOND] / 1e9;
    double seconds = (double)day * DAY + second;
    if (!(__builtin_fabs(seconds) < MOST_YEARS * 366.0 * DAY)) return nil;
    NSTimeZone *zone = parts.timeZone;
    return date_at(zone ? zone : self.timeZone, seconds);
}
- (NSDate *)dateWithEra:(NSInteger)era
                   year:(NSInteger)year
                  month:(NSInteger)month
                    day:(NSInteger)day
                   hour:(NSInteger)hour
                 minute:(NSInteger)minute
                 second:(NSInteger)second
             nanosecond:(NSInteger)nanosecond {
    NSDateComponents *parts = [NSDateComponents new];
    parts.era = era;
    parts.year = year;
    parts.month = month;
    parts.day = day;
    parts.hour = hour;
    parts.minute = minute;
    parts.second = second;
    parts.nanosecond = nanosecond;
    return [self dateFromComponents:parts];
}

// ---- Arithmetic ----

static long long wrapped(long long value, long long size) { return (value % size + size) % size; }

- (NSDate *)add:(NSInteger)value of:(int)part to:(NSDate *)date wrap:(BOOL)wraps {
    struct date d;
    if (value > LARGEST || value < -LARGEST || ![self split:date into:&d]) return nil;
    double second = d.second + (date.timeIntervalSinceReferenceDate - __builtin_floor(date.timeIntervalSinceReferenceDate));
    long long year = d.year, month = d.month - 1, day = d.day_number;
    switch (part) {
        case ERA: return value ? nil : date;
        case HOUR:
        case MINUTE:
        case SECOND: {
            int size = part == HOUR ? 3600 : part == MINUTE ? 60 : 1, count = part == HOUR ? 24 : 60;
            long long now = d.second / size % count;
            if (wraps) value = wrapped(now + value, count) - now;
            return [NSDate dateWithTimeIntervalSinceReferenceDate:date.timeIntervalSinceReferenceDate + (double)value * size];
        }
        case NANOSECOND: return [NSDate dateWithTimeIntervalSinceReferenceDate:date.timeIntervalSinceReferenceDate + (double)value / 1e9];
        case YEAR:
        case WEEK_YEAR: year += value; break;
        case QUARTER: value *= 3; // fall through
        case MONTH:
            month = wraps ? wrapped(month + value, 12) : month + value;
            year += floor_div(month, 12);
            month = wrapped(month, 12);
            break;
        case DAY_OF_MONTH: day = wraps ? day - d.day + 1 + wrapped(d.day - 1 + value, days_in_month(d.year, d.month)) : day + value; break;
        case WEEKDAY: {
            int in_week = (d.weekday - (int)_firstWeekday + 7) % 7;
            day = wraps ? day - in_week + wrapped(in_week + value, 7) : day + value;
            break;
        }
        default:
            if (wraps) return nil; // see "Not there" in Docs/Architecture.md
            day += value * 7;
    }
    if (part == WEEK_YEAR) {
        NSDateComponents *parts = [self components:NSCalendarUnitWeekOfYear | NSCalendarUnitWeekday fromDate:date];
        parts.yearForWeekOfYear = d.week_year + value;
        NSDate *start = [self dateFromComponents:parts];
        if (![self split:start into:&d]) return nil;
        day = d.day_number;
    } else if (part == YEAR || part == QUARTER || part == MONTH) {
        if (year > MOST_YEARS || year < -MOST_YEARS) return nil;
        int last = days_in_month((int)year, (int)month + 1); // January 31 and a month is the last of February
        day = idunn_days((int)year, (int)month + 1, d.day < last ? d.day : last);
    }
    return date_of(self.timeZone, day, second);
}
// The largest first.
static const int order[] = {ERA, YEAR, WEEK_YEAR, QUARTER, MONTH, WEEK_OF_YEAR, WEEK_OF_MONTH, WEEKDAY_ORDINAL, DAY_OF_MONTH, WEEKDAY,
                            HOUR, MINUTE, SECOND, NANOSECOND};
enum { ORDER = sizeof order / sizeof *order };

- (NSDate *)dateByAddingComponents:(NSDateComponents *)parts toDate:(NSDate *)date options:(NSCalendarOptions)options {
    NSCalendar *calendar = self;
    if (parts.timeZone) (calendar = [self copy]).timeZone = parts.timeZone;
    for (int i = 0; i < ORDER && date; i++) {
        NSInteger value = parts->values[order[i]];
        if (value && value != NSDateComponentUndefined) date = [calendar add:value of:order[i] to:date wrap:options & NSCalendarWrapComponents];
    }
    return date;
}
- (NSDate *)dateByAddingUnit:(NSCalendarUnit)unit value:(NSInteger)value toDate:(NSDate *)date options:(NSCalendarOptions)options {
    return part_of(unit) ? [self add:value of:part_of(unit) to:date wrap:options & NSCalendarWrapComponents] : nil;
}
// How often each unit fits, the largest first.
- (NSDateComponents *)components:(NSCalendarUnit)units fromDate:(NSDate *)start toDate:(NSDate *)end options:(NSCalendarOptions)options {
    static const double lengths[PARTS] = {[YEAR] = 365.2425 * DAY, [WEEK_YEAR] = 365.2425 * DAY, [QUARTER] = 91.310625 * DAY,
                                          [MONTH] = 30.436875 * DAY, [WEEK_OF_YEAR] = 7 * DAY, [WEEK_OF_MONTH] = 7 * DAY,
                                          [WEEKDAY_ORDINAL] = 7 * DAY, [DAY_OF_MONTH] = DAY, [WEEKDAY] = DAY, [HOUR] = 3600,
                                          [MINUTE] = 60, [SECOND] = 1, [NANOSECOND] = 1e-9};
    if (!start || !end) return nil;
    NSDateComponents *result = [NSDateComponents new];
    int sign = [start compare:end] == NSOrderedDescending ? -1 : 1;
    for (int i = 0; i < ORDER; i++) {
        int part = order[i];
        if (!(units & 1ul << part)) continue;
        if (part == ERA) {
            result->values[ERA] = 0;
            continue;
        }
        double left = [end timeIntervalSinceDate:start];
        if (part == NANOSECOND) {
            result->values[part] = (NSInteger)__builtin_round(__builtin_fmin(__builtin_fmax(left * 1e9, -9e18), 9e18));
            continue;
        }
        // An estimate, and then steps to the last one that is not too far.
#define FITS(count) \
    ((next = [self add:(count)of:part to:start wrap:NO]) && [next compare:end] != (sign > 0 ? NSOrderedDescending : NSOrderedAscending))
        NSDate *next;
        NSInteger count = (NSInteger)(left / lengths[part]);
        if (count > LARGEST || count < -LARGEST) return nil;
        while (count && !FITS(count)) count -= sign;
        while (FITS(count + sign)) count += sign;
        if (count) start = [self add:count of:part to:start wrap:NO];
        result->values[part] = count;
#undef FITS
    }
    return result;
}
- (NSDateComponents *)components:(NSCalendarUnit)units
              fromDateComponents:(NSDateComponents *)start
                toDateComponents:(NSDateComponents *)end
                         options:(NSCalendarOptions)options {
    return [self components:units fromDate:[self dateFromComponents:start] toDate:[self dateFromComponents:end] options:options];
}

// ---- Units around a date ----

- (BOOL)rangeOfUnit:(NSCalendarUnit)unit startDate:(NSDate **)start interval:(NSTimeInterval *)interval forDate:(NSDate *)date {
    struct date d;
    int part = part_of(unit);
    if (!part || part == ERA || ![self split:date into:&d]) return NO;
    long long day = d.day_number;
    double seconds = date.timeIntervalSinceReferenceDate;
    NSDate *first = nil;
    switch (part) {
        case YEAR: day += 1 - d.day_of_year; break;
        case QUARTER: day = idunn_days(d.year, (d.month - 1) / 3 * 3 + 1, 1); break;
        case MONTH: day += 1 - d.day; break;
        case WEEK_YEAR: day = [self firstWeekFrom:idunn_days(d.week_year, 1, 1)]; break;
        case WEEK_OF_YEAR:
        case WEEK_OF_MONTH: day -= (d.weekday - (int)_firstWeekday + 7) % 7; break;
        case HOUR: first = [NSDate dateWithTimeIntervalSinceReferenceDate:__builtin_floor(seconds) - d.second % 3600]; break;
        case MINUTE: first = [NSDate dateWithTimeIntervalSinceReferenceDate:__builtin_floor(seconds) - d.second % 60]; break;
        case SECOND: first = [NSDate dateWithTimeIntervalSinceReferenceDate:__builtin_floor(seconds)]; break;
        case NANOSECOND: first = date; break;
        default: break; // a day
    }
    if (!first) first = date_of(self.timeZone, day, 0);
    if (start) *start = first;
    if (interval) {
        BOOL is_day = part == WEEKDAY || part == WEEKDAY_ORDINAL;
        NSDate *next = [self add:1 of:is_day ? DAY_OF_MONTH : part to:first wrap:NO];
        // The start itself can have been moved by the clocks.
        if (!is_day && part != DAY_OF_MONTH) *interval = [next timeIntervalSinceDate:first];
        else *interval = [date_of(self.timeZone, day + 1, 0) timeIntervalSinceDate:first];
    }
    return YES;
}
- (NSDate *)startOfDayForDate:(NSDate *)date {
    NSDate *start = nil;
    [self rangeOfUnit:NSCalendarUnitDay startDate:&start interval:NULL forDate:date];
    return start;
}
static const NSRange nowhere = {NSNotFound, NSNotFound};
- (NSRange)rangeOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:(NSDate *)date {
    struct date d;
    int small = part_of(smaller), large = part_of(larger);
    if (!small || !large || ![self split:date into:&d]) return nowhere;
    if (small == MINUTE && large == HOUR) return NSMakeRange(0, 60);
    if (small == SECOND && large == MINUTE) return NSMakeRange(0, 60);
    if (small == HOUR && large == DAY_OF_MONTH) return NSMakeRange(0, 24);
    if (small == WEEKDAY && (large == WEEK_OF_YEAR || large == WEEK_OF_MONTH)) return NSMakeRange(1, 7);
    if (small == DAY_OF_MONTH && large == MONTH) return NSMakeRange(1, (NSUInteger)days_in_month(d.year, d.month));
    if (small == DAY_OF_MONTH && large == YEAR) return NSMakeRange(1, (NSUInteger)days_in_year(d.year));
    if (small == MONTH && large == YEAR) return NSMakeRange(1, 12);
    if (small == MONTH && large == QUARTER) return NSMakeRange((NSUInteger)(d.month - 1) / 3 * 3 + 1, 3);
    if (small == QUARTER && large == YEAR) return NSMakeRange(1, 4);
    if (small == WEEK_OF_MONTH && large == MONTH) {
        long long start = d.day_number - d.day + 1, end = start + days_in_month(d.year, d.month) - 1;
        long long first = [self firstWeekFrom:start];
        return NSMakeRange(first > start ? 0 : 1, (NSUInteger)((end - first) / 7 + 1 + (first > start)));
    }
    if (small == WEEK_OF_YEAR && large == WEEK_YEAR) {
        long long start = [self firstWeekFrom:idunn_days(d.week_year, 1, 1)], end = [self firstWeekFrom:idunn_days(d.week_year + 1, 1, 1)];
        return NSMakeRange(1, (NSUInteger)(end - start) / 7);
    }
    return nowhere;
}
- (NSUInteger)ordinalityOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:(NSDate *)date {
    struct date d;
    int small = part_of(smaller), large = part_of(larger);
    if (!small || !large || ![self split:date into:&d]) return NSNotFound;
    if (small == DAY_OF_MONTH && large == YEAR) return (NSUInteger)d.day_of_year;
    if (small == DAY_OF_MONTH && large == ERA) {
        return d.year > 0 ? (NSUInteger)(d.day_number - idunn_days(1, 1, 1)) + 1 : NSNotFound;
    }
    if (small == WEEKDAY && (large == WEEK_OF_YEAR || large == WEEK_OF_MONTH)) return (NSUInteger)(d.weekday - (int)_firstWeekday + 7) % 7 + 1;
    if (small == MONTH && large == QUARTER) return (NSUInteger)(d.month - 1) % 3 + 1;
    BOOL is_part = (small == DAY_OF_MONTH && large == MONTH) || (small == MONTH && large == YEAR) || (small == QUARTER && large == YEAR) ||
                   (small == YEAR && large == ERA) || (small == WEEK_OF_MONTH && large == MONTH) || (small == WEEK_OF_YEAR && large == WEEK_YEAR);
    BOOL is_time = (small == HOUR && large == DAY_OF_MONTH) || (small == MINUTE && large == HOUR) || (small == SECOND && large == MINUTE);
    if (!is_part && !is_time) return NSNotFound;
    return (NSUInteger)([self component:smaller fromDate:date] + is_time); // times count from 0
}

// ---- Comparing ----

- (NSComparisonResult)compareDate:(NSDate *)date toDate:(NSDate *)other toUnitGranularity:(NSCalendarUnit)unit {
    if (unit == NSCalendarUnitEra) {
        NSInteger left = [self component:unit fromDate:date], right = [self component:unit fromDate:other];
        return left < right ? NSOrderedAscending : left > right ? NSOrderedDescending : NSOrderedSame;
    }
    NSDate *start = date, *other_start = other;
    [self rangeOfUnit:unit startDate:&start interval:NULL forDate:date];
    [self rangeOfUnit:unit startDate:&other_start interval:NULL forDate:other];
    return [start compare:other_start];
}
- (BOOL)isDate:(NSDate *)date equalToDate:(NSDate *)other toUnitGranularity:(NSCalendarUnit)unit {
    return [self compareDate:date toDate:other toUnitGranularity:unit] == NSOrderedSame;
}
- (BOOL)isDate:(NSDate *)date inSameDayAsDate:(NSDate *)other {
    return [self isDate:date equalToDate:other toUnitGranularity:NSCalendarUnitDay];
}
- (BOOL)isDate:(NSDate *)date daysFromToday:(NSInteger)days {
    return [self isDate:date inSameDayAsDate:[self add:days of:DAY_OF_MONTH to:[NSDate date] wrap:NO]];
}
- (BOOL)isDateInToday:(NSDate *)date {
    return [self isDate:date daysFromToday:0];
}
- (BOOL)isDateInYesterday:(NSDate *)date {
    return [self isDate:date daysFromToday:-1];
}
- (BOOL)isDateInTomorrow:(NSDate *)date {
    return [self isDate:date daysFromToday:1];
}
- (NSDate *)dateBySettingHour:(NSInteger)hour minute:(NSInteger)minute second:(NSInteger)second ofDate:(NSDate *)date options:(NSCalendarOptions)options {
    struct date d;
    BOOL is_time = hour >= 0 && hour < 24 && minute >= 0 && minute < 60 && second >= 0 && second < 60;
    if (!is_time || ![self split:date into:&d]) return nil;
    return date_of(self.timeZone, d.day_number, (double)(hour * 3600 + minute * 60 + second));
}

// ---- Names, in English ----

#define NAMES(name, ...)                                                                                               \
    -(NSArray *)name {                                                                                                 \
        return @[ __VA_ARGS__ ];                                                                                       \
    }
#define MONTHS @"January", @"February", @"March", @"April", @"May", @"June", @"July", @"August", @"September", @"October", @"November", @"December"
#define SHORT_MONTHS @"Jan", @"Feb", @"Mar", @"Apr", @"May", @"Jun", @"Jul", @"Aug", @"Sep", @"Oct", @"Nov", @"Dec"
#define FIRST_LETTERS @"J", @"F", @"M", @"A", @"M", @"J", @"J", @"A", @"S", @"O", @"N", @"D"
#define DAYS @"Sunday", @"Monday", @"Tuesday", @"Wednesday", @"Thursday", @"Friday", @"Saturday"
#define SHORT_DAYS @"Sun", @"Mon", @"Tue", @"Wed", @"Thu", @"Fri", @"Sat"
#define DAY_LETTERS @"S", @"M", @"T", @"W", @"T", @"F", @"S"
#define QUARTERS @"1st quarter", @"2nd quarter", @"3rd quarter", @"4th quarter"
NAMES(eraSymbols, @"BC", @"AD")
NAMES(longEraSymbols, @"Before Christ", @"Anno Domini")
NAMES(monthSymbols, MONTHS)
NAMES(standaloneMonthSymbols, MONTHS)
NAMES(shortMonthSymbols, SHORT_MONTHS)
NAMES(shortStandaloneMonthSymbols, SHORT_MONTHS)
NAMES(veryShortMonthSymbols, FIRST_LETTERS)
NAMES(veryShortStandaloneMonthSymbols, FIRST_LETTERS)
NAMES(weekdaySymbols, DAYS)
NAMES(standaloneWeekdaySymbols, DAYS)
NAMES(shortWeekdaySymbols, SHORT_DAYS)
NAMES(shortStandaloneWeekdaySymbols, SHORT_DAYS)
NAMES(veryShortWeekdaySymbols, DAY_LETTERS)
NAMES(veryShortStandaloneWeekdaySymbols, DAY_LETTERS)
NAMES(quarterSymbols, QUARTERS)
NAMES(standaloneQuarterSymbols, QUARTERS)
NAMES(shortQuarterSymbols, @"Q1", @"Q2", @"Q3", @"Q4")
NAMES(shortStandaloneQuarterSymbols, @"Q1", @"Q2", @"Q3", @"Q4")
#undef NAMES
- (NSString *)AMSymbol {
    return @"AM";
}
- (NSString *)PMSymbol {
    return @"PM";
}
@end
