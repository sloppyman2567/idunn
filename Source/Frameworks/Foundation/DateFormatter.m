// NSDateFormatter and NSISO8601DateFormatter. A format has the letters of Unicode's
// UTS 35, part 4. Names and styles are English, those of the USA.
#include "Formats.h"
#include "Text.h"

@implementation NSFormatter
- (NSString *)stringForObjectValue:(id)object {
    [NSException raise:NSInvalidArgumentException format:@"-[%@ stringForObjectValue:] is not there", [self class]];
    return nil;
}
- (NSString *)editingStringForObjectValue:(id)object {
    return [self stringForObjectValue:object];
}
- (BOOL)getObjectValue:(id *)result forString:(NSString *)string errorDescription:(NSString **)error {
    [NSException raise:NSInvalidArgumentException format:@"-[%@ getObjectValue:forString:errorDescription:] is not there", [self class]];
    return NO;
}
- (id)copyWithZone:(void *)zone {
    return [[self class] new];
}
@end

// ---- Patterns ----

// A letter and how often it comes, or text (letter 0), which is `start` to `end`.
struct field {
    unichar letter;
    NSUInteger count;
    unichar text;
};
// Reads what is at `at`. Two quotes are one, and letters in quotes are text.
static BOOL next_field(const struct text *pattern, NSUInteger *at, BOOL *is_quoted, struct field *field) {
    while (*at < pattern->length) {
        unichar c = idunn_unit(pattern, *at);
        if (c == '\'') {
            BOOL is_double = *at + 1 < pattern->length && idunn_unit(pattern, *at + 1) == '\'';
            *at += is_double ? 2 : 1;
            if (!is_double) {
                *is_quoted = !*is_quoted;
                continue;
            }
            *field = (struct field){0, 1, '\''};
            return YES;
        }
        BOOL is_letter = !*is_quoted && ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'));
        *field = (struct field){is_letter ? c : 0, 1, c};
        for (++*at; is_letter && *at < pattern->length && idunn_unit(pattern, *at) == c; ++*at) field->count++;
        return YES;
    }
    return NO;
}
static BOOL is_number(const struct field *field) {
    if (!field->letter) return NO;
    if (strchr("MLQqec", field->letter)) return field->count < 3;
    return strchr("yYurdDFwWhHKkmsSA", field->letter) != NULL;
}

static NSString *zone_text(unichar letter, NSUInteger count, NSTimeZone *zone, NSDate *date) {
    NSInteger offset = [zone secondsFromGMTForDate:date];
    if (letter == 'Z' && count > 3) letter = count == 4 ? 'O' : 'X';
    switch (letter) {
        case 'z': return [zone idunnName:count < 4 date:date];
        case 'v': return [zone localizedName:count < 4 ? NSTimeZoneNameStyleShortGeneric : NSTimeZoneNameStyleGeneric locale:nil];
        case 'V': return zone.name;
        case 'O': return offset ? idunn_offset_text(offset, @"GMT", count >= 4, YES, count >= 4) : @"GMT";
        case 'X':
            if (!offset) return @"Z"; // fall through
        case 'x': return idunn_offset_text(offset, @"", YES, count == 3 || count == 5, count > 1);
        default: return idunn_offset_text(offset, @"", YES, NO, YES);
    }
}

static NSString *format_date(NSDate *date, NSString *format, NSCalendar *calendar, NSArray *halves) {
    struct date d;
    double seconds = date.timeIntervalSinceReferenceDate;
    if (!(__builtin_fabs(seconds) < 1e13)) return nil;
    // Dates have milliseconds, as in ICU. The rest is for a number that is just below one.
    long long thousandths = (long long)__builtin_floor(seconds * 1000 + 0.001);
    int thousandth = (int)((thousandths % 1000 + 1000) % 1000);
    idunn_split_date((double)((thousandths - thousandth) / 1000), calendar, &d);
    NSMutableString *out = [NSMutableString string];
    OPEN(format, pattern);
    struct field field;
    BOOL is_quoted = NO;
    int hour = d.second / 3600, minute = d.second / 60 % 60;
    for (NSUInteger at = 0; next_field(&pattern, &at, &is_quoted, &field);) {
        NSUInteger count = field.count;
        long long number = 0;
        NSArray *names = nil;
        NSUInteger index = 0;
        switch (field.letter) {
            case 0: [out appendString:[NSString stringWithCharacters:&field.text length:1]]; continue;
            case 'G':
                names = count == 4 ? calendar.longEraSymbols : calendar.eraSymbols;
                index = d.year > 0;
                if (count == 5) names = @[ @"B", @"A" ];
                break;
            case 'y':
            case 'Y':
                number = field.letter == 'Y' ? d.week_year : d.year > 0 ? d.year : 1 - d.year;
                if (count == 2) number = (number % 100 + 100) % 100;
                break;
            case 'u':
            case 'r': number = d.year; break;
            case 'Q':
            case 'q':
                index = (NSUInteger)(d.month - 1) / 3;
                number = (long long)index + 1;
                names = count == 3 ? calendar.shortQuarterSymbols : count == 4 ? calendar.quarterSymbols : nil;
                if (count == 5) count = 1;
                break;
            case 'M':
            case 'L':
                index = (NSUInteger)(number = d.month) - 1;
                names = count == 3 ? calendar.shortMonthSymbols : count == 4 ? calendar.monthSymbols : count == 5 ? calendar.veryShortMonthSymbols : nil;
                break;
            case 'E':
            case 'e':
            case 'c':
                index = (NSUInteger)d.weekday - 1;
                number = (d.weekday - (int)calendar.firstWeekday + 7) % 7 + 1;
                if (field.letter != 'E' && count < 3) break;
                names = count == 4 ? calendar.weekdaySymbols : count == 5 ? calendar.veryShortWeekdaySymbols : calendar.shortWeekdaySymbols;
                if (count == 6) names = @[ @"Su", @"Mo", @"Tu", @"We", @"Th", @"Fr", @"Sa" ];
                break;
            case 'a':
                names = count == 5 ? @[ @"a", @"p" ] : halves;
                index = hour >= 12;
                break;
            case 'd': number = d.day; break;
            case 'D': number = d.day_of_year; break;
            case 'F': number = (d.day - 1) / 7 + 1; break;
            case 'w': number = d.week_of_year; break;
            case 'W': number = d.week_of_month; break;
            case 'H': number = hour; break;
            case 'k': number = hour ? hour : 24; break;
            case 'K': number = hour % 12; break;
            case 'h': number = hour % 12 ? hour % 12 : 12; break;
            case 'm': number = minute; break;
            case 's': number = d.second % 60; break;
            case 'A': number = d.second * 1000ll + thousandth; break;
            case 'S': {
                NSString *digits = [NSString stringWithFormat:@"%03d", thousandth];
                [out appendString:count < 3 ? [digits substringToIndex:count] : digits];
                for (NSUInteger i = 3; i < count; i++) [out appendString:@"0"];
                continue;
            }
            case 'z':
            case 'Z':
            case 'O':
            case 'v':
            case 'V':
            case 'X':
            case 'x': [out appendString:zone_text(field.letter, count, calendar.timeZone, date)]; continue;
            default: continue; // no letter of ours
        }
        if (names) [out appendString:names[index]];
        else [out appendFormat:@"%0*lld", (int)(count < 100 ? count : 100), number];
    }
    return [out copy];
}

// ---- Reading ----

static BOOL is_space(unichar c) { return [[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:c]; }
static void skip_spaces(const struct text *text, NSUInteger *at) {
    while (*at < text->length && is_space(idunn_unit(text, *at))) ++*at;
}
// At most `most` digits. Returns how many there are.
static NSUInteger read_number(const struct text *text, NSUInteger *at, NSUInteger most, long long *value) {
    NSUInteger count = 0;
    for (*value = 0; count < most && *at < text->length; count++, ++*at) {
        unichar c = idunn_unit(text, *at);
        if (c < '0' || c > '9') break;
        if (*value < 100000000000) *value = *value * 10 + c - '0';
    }
    return count;
}
static BOOL read_word(const struct text *text, NSUInteger *at, NSString *word) {
    NSUInteger length = word.length;
    if (!length || length > text->length - *at) return NO;
    for (NSUInteger i = 0; i < length; i++) {
        if (idunn_lower(idunn_unit(text, *at + i)) != idunn_lower([word characterAtIndex:i])) return NO;
    }
    *at += length;
    return YES;
}
// The number of the longest name that is there, or -1.
static int read_name(const struct text *text, NSUInteger *at, NSArray *lists) {
    int found = -1;
    NSUInteger end = *at;
    for (NSArray *names in lists) {
        for (NSUInteger i = 0; i < names.count; i++) {
            NSUInteger here = *at;
            if (read_word(text, &here, names[i]) && here > end) {
                end = here;
                found = (int)i;
            }
        }
    }
    *at = end;
    return found;
}
// "Z", "GMT", "GMT+1", "+0100", "-08:00", or a name such as "PST". A format takes them all.
static NSTimeZone *read_zone(const struct text *text, NSUInteger *at) {
    BOOL is_greenwich = read_word(text, at, @"GMT") || read_word(text, at, @"UTC");
    unichar sign = *at < text->length ? idunn_unit(text, *at) : 0;
    if (sign == '+' || sign == '-' || sign == 0x2212) {
        NSUInteger here = *at + 1;
        long long hours, minutes = 0, seconds = 0;
        NSUInteger digits = read_number(text, &here, 4, &hours);
        if (digits > 2) {
            minutes = hours % 100;
            hours /= 100;
        } else {
            long long *parts[] = {&minutes, &seconds};
            for (int i = 0; i < 2 && here < text->length && idunn_unit(text, here) == ':'; i++) {
                here++;
                if (read_number(text, &here, 2, parts[i]) != 2) return nil;
            }
        }
        if (!digits || minutes > 59 || seconds > 59) return nil;
        *at = here;
        seconds += hours * 3600 + minutes * 60;
        return [NSTimeZone timeZoneForSecondsFromGMT:sign == '+' ? seconds : -seconds];
    }
    if (is_greenwich) return [NSTimeZone timeZoneWithName:@"GMT"];
    NSUInteger end = *at;
    while (end < text->length && ((idunn_unit(text, end) | 32) >= 'a' && (idunn_unit(text, end) | 32) <= 'z')) end++;
    unichar letters[8];
    NSUInteger length = end - *at;
    if (!length || length > 8) return nil;
    for (NSUInteger i = 0; i < length; i++) letters[i] = idunn_unit(text, *at + i);
    NSString *word = [NSString stringWithCharacters:letters length:length].uppercaseString;
    *at = end;
    if ([word isEqualToString:@"Z"]) return [NSTimeZone timeZoneWithName:@"GMT"];
    NSTimeZone *zone = [NSTimeZone timeZoneWithAbbreviation:word];
    // "PDT" is the distance in summer, whatever the date is.
    BOOL is_summer = length == 3 && [word hasSuffix:@"DT"];
    NSDate *date = [NSDate date], *next = [zone nextDaylightSavingTimeTransitionAfterDate:date];
    is_summer = is_summer || [word isEqualToString:@"AKDT"] || [word isEqualToString:@"NZDT"] || [word isEqualToString:@"BST"] ||
                [word isEqualToString:@"CEST"] || [word isEqualToString:@"EEST"] || [word isEqualToString:@"WEST"];
    if (next && [zone isDaylightSavingTimeForDate:date] != is_summer) date = next;
    return zone ? [NSTimeZone timeZoneForSecondsFromGMT:[zone secondsFromGMTForDate:date]] : nil;
}

struct reading {
    NSCalendar *calendar;
    NSArray *halves;
    NSDate *default_date, *start_of_years;
    BOOL is_lenient;
};
static NSDate *read_date(NSString *string, NSString *format, const struct reading *how) {
    OPEN(string, text);
    OPEN(format, pattern);
    NSCalendar *calendar = how->calendar;
    NSDateComponents *parts = [NSDateComponents new];
    NSTimeZone *zone = nil;
    double fraction = 0;
    long long day_of_year = 0, millisecond = -1;
    int half = -1, short_hour = -1;
    BOOL is_quoted = NO, has_short_year = NO;
    struct field field, next;
    NSUInteger at = 0, format_at = 0;
    skip_spaces(&text, &at);
    while (next_field(&pattern, &format_at, &is_quoted, &field)) {
        if (!field.letter) {
            if (is_space(field.text)) {
                skip_spaces(&text, &at);
            } else if (at < text.length && idunn_unit(&text, at) == field.text) {
                at++;
            } else {
                return nil;
            }
            continue;
        }
        skip_spaces(&text, &at);
        if (is_number(&field)) {
            // Without anything between two numbers, the count of letters ends the first.
            NSUInteger after = format_at;
            BOOL next_quoted = is_quoted;
            BOOL is_joined = next_field(&pattern, &after, &next_quoted, &next) && is_number(&next);
            BOOL is_negative = !is_joined && strchr("yYur", field.letter) && at < text.length && idunn_unit(&text, at) == '-';
            at += is_negative;
            long long number;
            NSUInteger digits = read_number(&text, &at, is_joined ? field.count : ~0ul, &number), start = 0, most = 0;
            if (!digits) return nil;
            if (is_negative) number = -number;
            switch (field.letter) {
                case 'y':
                case 'u':
                case 'r':
                    has_short_year = field.letter == 'y' && field.count < 3 && digits == 2;
                    parts.year = number;
                    if (field.letter != 'y') parts.era = 1; // counts through
                    break;
                case 'Y': parts.yearForWeekOfYear = number; break;
                case 'M':
                case 'L': parts.month = number, start = 1, most = 12; break;
                case 'Q':
                case 'q': parts.quarter = number, start = 1, most = 4; break;
                case 'd': parts.day = number, start = 1, most = 31; break;
                case 'D': day_of_year = number, start = 1, most = 366; break;
                case 'F': parts.weekdayOrdinal = number, start = 1, most = 5; break;
                case 'w': parts.weekOfYear = number, start = 1, most = 53; break;
                case 'W': parts.weekOfMonth = number, most = 6; break;
                case 'e':
                case 'c': parts.weekday = (number + (long long)calendar.firstWeekday - 2) % 7 + 1, start = 1, most = 7; break;
                case 'H': parts.hour = number, most = 23; break;
                case 'k': parts.hour = number % 24, start = 1, most = 24; break;
                case 'K': short_hour = (int)(number % 12), most = 11; break;
                case 'h': short_hour = (int)(number % 12), start = 1, most = 12; break;
                case 'm': parts.minute = number, most = 59; break;
                case 's': parts.second = number, most = 59; break;
                case 'A': millisecond = number, most = 86399999; break;
                default: // S: as many digits as there are
                    fraction = (double)number;
                    for (NSUInteger i = 0; i < digits && i < 12; i++) fraction /= 10;
            }
            if (!how->is_lenient && most && (number < (long long)start || number > (long long)most)) return nil;
            continue;
        }
        int found;
        switch (field.letter) {
            case 'G':
                found = read_name(&text, &at, @[ calendar.eraSymbols, calendar.longEraSymbols, @[ @"BCE", @"CE" ] ]);
                parts.era = found;
                break;
            case 'M':
            case 'L':
                found = read_name(&text, &at, @[ calendar.monthSymbols, calendar.shortMonthSymbols ]);
                parts.month = found + 1;
                break;
            case 'Q':
            case 'q':
                found = read_name(&text, &at, @[ calendar.quarterSymbols, calendar.shortQuarterSymbols ]);
                parts.quarter = found + 1;
                break;
            case 'E':
            case 'e':
            case 'c':
                found = read_name(&text, &at, @[ calendar.weekdaySymbols, calendar.shortWeekdaySymbols ]);
                parts.weekday = found + 1;
                break;
            case 'a': half = found = read_name(&text, &at, @[ how->halves, @[ @"AM", @"PM" ], @[ @"a", @"p" ] ]); break;
            case 'z':
            case 'Z':
            case 'O':
            case 'v':
            case 'V':
            case 'X':
            case 'x':
                zone = read_zone(&text, &at);
                found = zone ? 0 : -1;
                break;
            default: return nil; // no letter of ours
        }
        if (found < 0) return nil;
    }
    skip_spaces(&text, &at);
    if (at != text.length || !text.length) return nil;

    if (short_hour >= 0) parts.hour = short_hour + (half == 1 ? 12 : 0);
    if (zone) (calendar = [calendar copy]).timeZone = zone;
    // What the text leaves out is from the default date, or the start of the year 2000,
    // as in CFDateFormatter.c.
    BOOL has_day = parts.day != NSDateComponentUndefined, has_month = parts.month != NSDateComponentUndefined;
    BOOL has_week = parts.weekOfYear != NSDateComponentUndefined || parts.weekOfMonth != NSDateComponentUndefined;
    if (parts.yearForWeekOfYear != NSDateComponentUndefined && !has_day && !has_month) has_week = YES;
    NSCalendarUnit missing = NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond;
    NSDateComponents *defaults = how->default_date ? [calendar components:missing fromDate:how->default_date] : nil;
    if (parts.year == NSDateComponentUndefined && !(has_week && parts.yearForWeekOfYear != NSDateComponentUndefined)) {
        parts.year = defaults ? defaults.year : 2000;
    }
    if (day_of_year && !has_day && !has_month) {
        parts.month = 1;
        parts.day = day_of_year;
        has_week = YES; // there is no month to compare
    } else if (!has_week && !has_day) {
        BOOL has_date = has_month || parts.quarter != NSDateComponentUndefined;
        if (!has_date && defaults) parts.month = defaults.month;
        if (parts.weekdayOrdinal == NSDateComponentUndefined) parts.day = defaults ? defaults.day : 1;
    } else if (has_day && !has_month && defaults) {
        parts.month = defaults.month;
    }
    if (defaults) {
        if (parts.hour == NSDateComponentUndefined) parts.hour = defaults.hour;
        if (parts.minute == NSDateComponentUndefined) parts.minute = defaults.minute;
        if (parts.second == NSDateComponentUndefined) parts.second = defaults.second;
    }
    if (millisecond >= 0) {
        parts.hour = parts.minute = 0;
        parts.second = millisecond / 1000;
        fraction = (double)(millisecond % 1000) / 1000;
    }
    // February 30 is no date, unless the formatter guesses.
    if (!how->is_lenient && has_day) {
        NSInteger month = has_month ? parts.month : 1, year = has_short_year ? 2000 + parts.year : parts.year;
        if (parts.era == 0) year = 1 - year;
        if (year > 1000000 || year < -1000000) return nil;
        long long first = idunn_days((int)year, (int)month, 1);
        if (parts.day > (month == 12 ? 31 : idunn_days((int)year, (int)month + 1, 1) - first)) return nil;
    }
    if (has_short_year) { // the first such year that does not come before the start
        NSInteger start = [calendar component:NSCalendarUnitYear fromDate:how->start_of_years], year = parts.year;
        parts.year = start - start % 100 + year + (year < start % 100 ? 100 : 0);
        if (year == start % 100 && [[calendar dateFromComponents:parts] compare:how->start_of_years] == NSOrderedAscending) parts.year += 100;
    }
    NSDate *date = [calendar dateFromComponents:parts];
    return fraction ? [date dateByAddingTimeInterval:fraction] : date;
}

// ---- NSDateFormatter ----

@implementation NSDateFormatter {
    NSString *format; // or nil, and then the styles count
    NSCalendar *own_calendar;
    NSString *morning, *afternoon;
}
@synthesize timeZone = _timeZone, locale = _locale;
- (instancetype)init {
    if ((self = [super init])) {
        _twoDigitStartDate = [NSDate dateWithTimeIntervalSince1970:-631152000]; // 1950, as in CFDateFormatter.c
        _formatterBehavior = NSDateFormatterBehavior10_4;
        morning = @"AM";
        afternoon = @"PM";
    }
    return self;
}
// All that a call needs, so that other threads can change the formatter meanwhile.
- (NSCalendar *)idunnCalendar {
    @synchronized(self) {
        NSCalendar *calendar = own_calendar ? [own_calendar copy] : [NSCalendar currentCalendar];
        if (_timeZone) calendar.timeZone = _timeZone;
        return calendar;
    }
}
- (NSCalendar *)calendar {
    return [self idunnCalendar];
}
- (void)setCalendar:(NSCalendar *)calendar {
    @synchronized(self) {
        own_calendar = [calendar copy];
    }
}
- (NSTimeZone *)timeZone {
    @synchronized(self) {
        return _timeZone ? _timeZone : own_calendar ? own_calendar.timeZone : [NSTimeZone defaultTimeZone];
    }
}
- (void)setTimeZone:(NSTimeZone *)zone {
    @synchronized(self) {
        _timeZone = [zone copy];
    }
}
- (NSLocale *)locale {
    @synchronized(self) {
        return _locale ? _locale : [NSLocale currentLocale];
    }
}
- (void)setLocale:(NSLocale *)locale {
    @synchronized(self) {
        _locale = [locale copy];
    }
}
- (NSString *)dateFormat {
    @synchronized(self) {
        if (format) return format;
    }
    // From common/main/en.xml in Unicode's CLDR.
    static NSString *const dates[] = {@"", @"M/d/yy", @"MMM d, y", @"MMMM d, y", @"EEEE, MMMM d, y"};
    static NSString *const times[] = {@"", @"h:mm a", @"h:mm:ss a", @"h:mm:ss a z", @"h:mm:ss a zzzz"};
    NSDateFormatterStyle date = self.dateStyle, time = self.timeStyle;
    if (date > NSDateFormatterFullStyle) date = NSDateFormatterFullStyle;
    if (time > NSDateFormatterFullStyle) time = NSDateFormatterFullStyle;
    NSString *between = !date || !time ? @"" : date >= NSDateFormatterLongStyle ? @" 'at' " : @", ";
    return [NSString stringWithFormat:@"%@%@%@", dates[date], between, times[time]];
}
- (void)setDateFormat:(NSString *)new {
    @synchronized(self) {
        format = new ? [new copy] : @"";
    }
}
- (void)setDateStyle:(NSDateFormatterStyle)style {
    @synchronized(self) {
        _dateStyle = style;
        format = nil;
    }
}
- (void)setTimeStyle:(NSDateFormatterStyle)style {
    @synchronized(self) {
        _timeStyle = style;
        format = nil;
    }
}
- (NSString *)AMSymbol {
    @synchronized(self) {
        return morning;
    }
}
- (void)setAMSymbol:(NSString *)symbol {
    @synchronized(self) {
        morning = symbol ? [symbol copy] : @"AM";
    }
}
- (NSString *)PMSymbol {
    @synchronized(self) {
        return afternoon;
    }
}
- (void)setPMSymbol:(NSString *)symbol {
    @synchronized(self) {
        afternoon = symbol ? [symbol copy] : @"PM";
    }
}
#define SYMBOLS(name)                                                                                                  \
    -(NSArray *)name {                                                                                                 \
        return self.idunnCalendar.name;                                                                                \
    }
SYMBOLS(eraSymbols)
SYMBOLS(longEraSymbols)
SYMBOLS(monthSymbols)
SYMBOLS(shortMonthSymbols)
SYMBOLS(veryShortMonthSymbols)
SYMBOLS(standaloneMonthSymbols)
SYMBOLS(shortStandaloneMonthSymbols)
SYMBOLS(veryShortStandaloneMonthSymbols)
SYMBOLS(weekdaySymbols)
SYMBOLS(shortWeekdaySymbols)
SYMBOLS(veryShortWeekdaySymbols)
SYMBOLS(standaloneWeekdaySymbols)
SYMBOLS(shortStandaloneWeekdaySymbols)
SYMBOLS(veryShortStandaloneWeekdaySymbols)
SYMBOLS(quarterSymbols)
SYMBOLS(shortQuarterSymbols)
SYMBOLS(standaloneQuarterSymbols)
SYMBOLS(shortStandaloneQuarterSymbols)
#undef SYMBOLS

- (NSString *)stringFromDate:(NSDate *)date {
    if (!date) return nil;
    return format_date(date, self.dateFormat, self.idunnCalendar, @[ self.AMSymbol, self.PMSymbol ]);
}
- (NSDate *)dateFromString:(NSString *)string {
    if (!string) return nil;
    struct reading how = {self.idunnCalendar, @[ self.AMSymbol, self.PMSymbol ], self.defaultDate, self.twoDigitStartDate, self.lenient};
    if (!how.start_of_years) how.start_of_years = [NSDate dateWithTimeIntervalSince1970:-631152000];
    return read_date(string, self.dateFormat, &how);
}
+ (NSString *)localizedStringFromDate:(NSDate *)date dateStyle:(NSDateFormatterStyle)date_style timeStyle:(NSDateFormatterStyle)time_style {
    NSDateFormatter *formatter = [self new];
    formatter.dateStyle = date_style;
    formatter.timeStyle = time_style;
    return [formatter stringFromDate:date];
}
- (NSString *)stringForObjectValue:(id)object {
    return [object isKindOfClass:[NSDate class]] ? [self stringFromDate:object] : nil;
}
- (BOOL)getObjectValue:(id *)result forString:(NSString *)string errorDescription:(NSString **)error {
    NSDate *date = [self dateFromString:string];
    if (date && result) *result = date;
    if (!date && error) *error = [NSString stringWithFormat:@"'%@' is no date", string];
    return date != nil;
}
- (id)copyWithZone:(void *)zone {
    NSDateFormatter *copy = [[self class] new];
    @synchronized(self) {
        copy->format = format;
        copy->own_calendar = [own_calendar copy];
        copy->morning = morning;
        copy->afternoon = afternoon;
        copy->_timeZone = _timeZone;
        copy->_locale = _locale;
        copy->_dateStyle = _dateStyle;
        copy->_timeStyle = _timeStyle;
        copy->_defaultDate = _defaultDate;
        copy->_twoDigitStartDate = _twoDigitStartDate;
        copy->_lenient = _lenient;
        copy->_formatterBehavior = _formatterBehavior;
    }
    return copy;
}
@end

// ---- NSISO8601DateFormatter ----

@implementation NSISO8601DateFormatter
@synthesize timeZone = _timeZone;
- (instancetype)init {
    if ((self = [super init])) _formatOptions = NSISO8601DateFormatWithInternetDateTime;
    return self;
}
- (NSTimeZone *)timeZone {
    @synchronized(self) {
        return _timeZone ? _timeZone : [NSTimeZone timeZoneWithName:@"GMT"];
    }
}
- (void)setTimeZone:(NSTimeZone *)zone {
    @synchronized(self) {
        _timeZone = [zone copy];
    }
}
// The order and the separators are those that TestISO8601DateFormatter.swift in
// swift-corelibs-foundation expects.
static NSString *iso_format(NSISO8601DateFormatOptions options) {
    BOOL has_month = options & NSISO8601DateFormatWithMonth, has_week = options & NSISO8601DateFormatWithWeekOfYear;
    NSMutableArray *date = [NSMutableArray array];
    if (options & NSISO8601DateFormatWithYear) [date addObject:has_week ? @"YYYY" : @"yyyy"];
    if (has_month) [date addObject:@"MM"];
    if (has_week) [date addObject:@"'W'ww"];
    if (options & NSISO8601DateFormatWithDay) [date addObject:has_week ? @"ee" : has_month ? @"dd" : @"DDD"];
    NSMutableString *format = [[date componentsJoinedByString:options & NSISO8601DateFormatWithDashSeparatorInDate ? @"-" : @""] mutableCopy];
    if (options & NSISO8601DateFormatWithTime) {
        if (date.count) [format appendString:options & NSISO8601DateFormatWithSpaceBetweenDateAndTime ? @" " : @"'T'"];
        [format appendString:options & NSISO8601DateFormatWithColonSeparatorInTime ? @"HH:mm:ss" : @"HHmmss"];
        if (options & NSISO8601DateFormatWithFractionalSeconds) [format appendString:@".SSS"];
    }
    if (options & NSISO8601DateFormatWithTimeZone) {
        [format appendString:options & NSISO8601DateFormatWithColonSeparatorInTimeZone ? @"XXXXX" : @"XXXX"];
    }
    return format;
}
- (NSCalendar *)idunnCalendar {
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierISO8601];
    calendar.timeZone = self.timeZone;
    return calendar;
}
- (NSString *)stringFromDate:(NSDate *)date {
    return date ? format_date(date, iso_format(self.formatOptions), self.idunnCalendar, @[ @"AM", @"PM" ]) : nil;
}
- (NSDate *)dateFromString:(NSString *)string {
    if (!string) return nil;
    struct reading how = {self.idunnCalendar, @[ @"AM", @"PM" ], nil, nil, NO};
    return read_date(string, iso_format(self.formatOptions), &how);
}
+ (NSString *)stringFromDate:(NSDate *)date timeZone:(NSTimeZone *)zone formatOptions:(NSISO8601DateFormatOptions)options {
    NSISO8601DateFormatter *formatter = [self new];
    formatter.timeZone = zone;
    formatter.formatOptions = options;
    return [formatter stringFromDate:date];
}
- (NSString *)stringForObjectValue:(id)object {
    return [object isKindOfClass:[NSDate class]] ? [self stringFromDate:object] : nil;
}
- (BOOL)getObjectValue:(id *)result forString:(NSString *)string errorDescription:(NSString **)error {
    NSDate *date = [self dateFromString:string];
    if (date && result) *result = date;
    if (!date && error) *error = [NSString stringWithFormat:@"'%@' is no date", string];
    return date != nil;
}
- (id)copyWithZone:(void *)zone {
    NSISO8601DateFormatter *copy = [[self class] new];
    copy.timeZone = self.timeZone;
    copy.formatOptions = self.formatOptions;
    return copy;
}
@end
