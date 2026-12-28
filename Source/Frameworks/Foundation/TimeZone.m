// NSTimeZone: the zones of the host's database, which libSystem reads, and fixed
// distances from Greenwich. Names of zones are English.
#include "Formats.h"

struct zone;
const struct zone *idunn_open_zone(const char *name);
long idunn_zone_offset(const struct zone *zone, int64_t time, int *is_summer, const char **name);
int idunn_zone_change(const struct zone *zone, int64_t time, int64_t *next);
char *realpath(const char *path, char *resolved);

static const double REFERENCE = 978307200; // from 1970 to 2001
static const int64_t FARTHEST = 1ll << 53; // more seconds than a double counts one by one

// The names that Unicode's CLDR has for English (common/main/en.xml). Their short
// names in the zone files are used twice in the world, so the distance counts too.
static const struct names {
    NSString *__unsafe_unretained standard, *__unsafe_unretained summer;
    int minutes;
    NSString *__unsafe_unretained generic; // only those with one are known in short
    NSString *__unsafe_unretained name, *__unsafe_unretained summer_word;
} all_names[] = {
    {@"EST", @"EDT", -300, @"ET", @"Eastern", @"Daylight"},
    {@"CST", @"CDT", -360, @"CT", @"Central", @"Daylight"},
    {@"MST", @"MDT", -420, @"MT", @"Mountain", @"Daylight"},
    {@"PST", @"PDT", -480, @"PT", @"Pacific", @"Daylight"},
    {@"AKST", @"AKDT", -540, @"AKT", @"Alaska", @"Daylight"},
    {@"AST", @"ADT", -240, @"AT", @"Atlantic", @"Daylight"},
    {@"NST", @"NDT", -210, nil, @"Newfoundland", @"Daylight"},
    {@"CET", @"CEST", 60, nil, @"Central European", @"Summer"},
    {@"EET", @"EEST", 120, nil, @"Eastern European", @"Summer"},
    {@"WET", @"WEST", 0, nil, @"Western European", @"Summer"},
    {@"MSK", @"MSD", 180, nil, @"Moscow", @"Summer"},
    {@"IST", @"", 330, nil, @"India", @""},
    {@"JST", @"JDT", 540, nil, @"Japan", @"Daylight"},
    {@"KST", @"KDT", 540, nil, @"Korean", @"Daylight"},
    {@"AEST", @"AEDT", 600, nil, @"Australian Eastern", @"Daylight"},
};
static const struct names *names_of(NSString *abbreviation, NSInteger seconds, BOOL is_summer) {
    for (size_t i = 0; i < sizeof all_names / sizeof *all_names; i++) {
        const struct names *names = &all_names[i];
        NSString *name = is_summer ? names->summer : names->standard;
        if ([abbreviation isEqualToString:name] && seconds == (names->minutes + (is_summer ? 60 : 0)) * 60) return names;
    }
    return NULL;
}

NSString *idunn_offset_text(NSInteger seconds, NSString *start, BOOL has_two_digits, BOOL has_colon, BOOL has_minutes) {
    NSInteger all = seconds < 0 ? -seconds : seconds, minutes = all / 60 % 60, rest = all % 60;
    NSMutableString *result = [NSMutableString stringWithFormat:has_two_digits ? @"%@%c%02ld" : @"%@%c%ld", start, seconds < 0 ? '-' : '+', all / 3600];
    if (has_minutes || minutes || rest) [result appendFormat:has_colon ? @":%02ld" : @"%02ld", minutes];
    if (rest) [result appendFormat:has_colon ? @":%02ld" : @"%02ld", rest];
    return result;
}

@implementation NSTimeZone {
    const struct zone *zone; // or NULL, and then this distance is always right
    NSInteger distance;
}
static NSTimeZone *default_zone;
static NSDictionary *abbreviations;

// "GMT", "UTC", and "GMT+1", "GMT-0400" or "GMT+05:30".
static BOOL read_distance(NSString *name, NSInteger *seconds) {
    *seconds = 0;
    if ([name isEqualToString:@"GMT"] || [name isEqualToString:@"UTC"]) return YES;
    if (![name hasPrefix:@"GMT"] || name.length < 5) return NO;
    unichar sign = [name characterAtIndex:3];
    NSString *digits = [[name substringFromIndex:4] stringByReplacingOccurrencesOfString:@":" withString:@""];
    for (NSUInteger i = 0; i < digits.length; i++) {
        if ([digits characterAtIndex:i] < '0' || [digits characterAtIndex:i] > '9') return NO;
    }
    if ((sign != '+' && sign != '-') || digits.length > 4) return NO;
    NSInteger number = digits.integerValue, hours = digits.length > 2 ? number / 100 : number, minutes = digits.length > 2 ? number % 100 : 0;
    *seconds = (hours * 60 + minutes) * (sign == '-' ? -60 : 60);
    return minutes < 60 && hours * 60 + minutes <= 18 * 60;
}

- (instancetype)initWithName:(NSString *)name {
    if (!name) [NSException raise:NSInvalidArgumentException format:@"the name is nil"];
    if (!(self = [super init])) return nil;
    _name = [name copy];
    if (read_distance(name, &distance)) return self;
    // Every zone is read once.
    static NSMutableDictionary *opened;
    @synchronized([NSTimeZone class]) {
        if (!opened) opened = [NSMutableDictionary dictionary];
        zone = [opened[name] pointerValue];
        if (!zone && (zone = idunn_open_zone(name.UTF8String))) opened[_name] = [NSValue valueWithPointer:zone];
    }
    return zone ? self : nil;
}
- (instancetype)initWithName:(NSString *)name data:(NSData *)data {
    return [self initWithName:name]; // the host's data is newer than a program's
}
+ (instancetype)timeZoneWithName:(NSString *)name {
    return [[self alloc] initWithName:name];
}
+ (instancetype)timeZoneWithName:(NSString *)name data:(NSData *)data {
    return [[self alloc] initWithName:name data:data];
}
// At most 18 hours, as in TestTimeZone.swift of swift-corelibs-foundation.
+ (instancetype)timeZoneForSecondsFromGMT:(NSInteger)seconds {
    if (seconds < -18 * 3600 || seconds > 18 * 3600) return nil;
    NSTimeZone *result = [[self alloc] initWithName:@"GMT"];
    result->distance = seconds;
    if (seconds) result->_name = idunn_offset_text(seconds, @"GMT", YES, NO, YES);
    return result;
}
+ (instancetype)timeZoneWithAbbreviation:(NSString *)abbreviation {
    NSString *name = abbreviation ? self.abbreviationDictionary[abbreviation] : nil;
    NSInteger seconds;
    if (!name && abbreviation && read_distance(abbreviation, &seconds)) return [self timeZoneForSecondsFromGMT:seconds];
    return name ? [self timeZoneWithName:name] : nil;
}
+ (NSDictionary *)abbreviationDictionary {
    @synchronized([NSTimeZone class]) {
        // From TimeZone_Cache.swift in swift-foundation.
        if (!abbreviations) {
            abbreviations = @{
                @"ADT" : @"America/Halifax", @"AKDT" : @"America/Juneau", @"AKST" : @"America/Juneau", @"ART" : @"America/Argentina/Buenos_Aires",
                @"AST" : @"America/Halifax", @"BDT" : @"Asia/Dhaka", @"BRST" : @"America/Sao_Paulo", @"BRT" : @"America/Sao_Paulo",
                @"BST" : @"Europe/London", @"CAT" : @"Africa/Harare", @"CDT" : @"America/Chicago", @"CEST" : @"Europe/Paris",
                @"CET" : @"Europe/Paris", @"CLST" : @"America/Santiago", @"CLT" : @"America/Santiago", @"COT" : @"America/Bogota",
                @"CST" : @"America/Chicago", @"EAT" : @"Africa/Addis_Ababa", @"EDT" : @"America/New_York", @"EEST" : @"Europe/Athens",
                @"EET" : @"Europe/Athens", @"EST" : @"America/New_York", @"GMT" : @"GMT", @"GST" : @"Asia/Dubai",
                @"HKT" : @"Asia/Hong_Kong", @"HST" : @"Pacific/Honolulu", @"ICT" : @"Asia/Bangkok", @"IRST" : @"Asia/Tehran",
                @"IST" : @"Asia/Kolkata", @"JST" : @"Asia/Tokyo", @"KST" : @"Asia/Seoul", @"MDT" : @"America/Denver",
                @"MSD" : @"Europe/Moscow", @"MSK" : @"Europe/Moscow", @"MST" : @"America/Phoenix", @"NDT" : @"America/St_Johns",
                @"NST" : @"America/St_Johns", @"NZDT" : @"Pacific/Auckland", @"NZST" : @"Pacific/Auckland", @"PDT" : @"America/Los_Angeles",
                @"PET" : @"America/Lima", @"PHT" : @"Asia/Manila", @"PKT" : @"Asia/Karachi", @"PST" : @"America/Los_Angeles",
                @"SGT" : @"Asia/Singapore", @"TRT" : @"Europe/Istanbul", @"UTC" : @"UTC", @"WAT" : @"Africa/Lagos",
                @"WEST" : @"Europe/Lisbon", @"WET" : @"Europe/Lisbon", @"WIT" : @"Asia/Jakarta",
            };
        }
        return abbreviations;
    }
}
+ (void)setAbbreviationDictionary:(NSDictionary *)dictionary {
    @synchronized([NSTimeZone class]) {
        abbreviations = [dictionary copy];
    }
}
// The zones that zone.tab lists: a country, a place and the name.
+ (NSArray *)knownTimeZoneNames {
    NSString *table = [[NSString alloc] initWithContentsOfFile:@"/usr/share/zoneinfo/zone.tab" encoding:NSUTF8StringEncoding error:NULL];
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *line in [table componentsSeparatedByString:@"\n"]) {
        NSArray *fields = [line componentsSeparatedByString:@"\t"];
        if (![line hasPrefix:@"#"] && fields.count > 2) [names addObject:fields[2]];
    }
    return [[names arrayByAddingObject:@"GMT"] sortedArrayUsingSelector:@selector(compare:)];
}

// ---- The user's zone ----

+ (NSTimeZone *)systemTimeZone {
    static NSTimeZone *system;
    @synchronized([NSTimeZone class]) {
        if (system) return system;
        const char *setting = getenv("TZ");
        NSString *name = setting ? [NSString stringWithUTF8String:*setting == ':' ? setting + 1 : setting] : nil;
        if (!setting) {
            // A link on most systems. Debian also writes the name into a file.
            char *path = realpath("/etc/localtime", NULL);
            char *start = path ? strstr(path, "zoneinfo/") : NULL;
            if (start) {
                name = [NSString stringWithUTF8String:start + 9];
            } else {
                name = [[NSString alloc] initWithContentsOfFile:@"/etc/timezone" encoding:NSUTF8StringEncoding error:NULL];
                name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            }
            free(path);
        }
        system = name.length ? [self timeZoneWithName:name] : nil;
        if (!system) system = [self timeZoneWithName:@"GMT"];
        return system;
    }
}
+ (void)resetSystemTimeZone {
    // the environment does not change
}
+ (NSTimeZone *)localTimeZone {
    return self.systemTimeZone;
}
+ (NSTimeZone *)defaultTimeZone {
    @synchronized([NSTimeZone class]) {
        return default_zone ? default_zone : self.systemTimeZone;
    }
}
+ (void)setDefaultTimeZone:(NSTimeZone *)new {
    @synchronized([NSTimeZone class]) {
        default_zone = [new copy];
    }
}

// ---- What the clocks show ----

- (NSInteger)idunnOffset:(NSTimeInterval)seconds isSummer:(BOOL *)is_summer name:(NSString **)name {
    int summer = 0;
    const char *text = "";
    int64_t time = seconds > -FARTHEST && seconds < FARTHEST ? (int64_t)__builtin_floor(seconds + REFERENCE) : 0;
    NSInteger result = zone ? idunn_zone_offset(zone, time, &summer, &text) : distance;
    if (is_summer) *is_summer = summer != 0;
    if (name) *name = zone ? [NSString stringWithUTF8String:text] : @"";
    return result;
}
- (NSInteger)secondsFromGMTForDate:(NSDate *)date {
    return [self idunnOffset:date.timeIntervalSinceReferenceDate isSummer:NULL name:NULL];
}
- (NSInteger)secondsFromGMT {
    return [self secondsFromGMTForDate:[NSDate date]];
}
- (BOOL)isDaylightSavingTimeForDate:(NSDate *)date {
    BOOL result;
    [self idunnOffset:date.timeIntervalSinceReferenceDate isSummer:&result name:NULL];
    return result;
}
- (BOOL)isDaylightSavingTime {
    return [self isDaylightSavingTimeForDate:[NSDate date]];
}
- (NSDate *)nextDaylightSavingTimeTransitionAfterDate:(NSDate *)date {
    double seconds = date.timeIntervalSinceReferenceDate;
    int64_t next;
    if (!zone || !(seconds > -FARTHEST && seconds < FARTHEST)) return nil;
    if (!idunn_zone_change(zone, (int64_t)__builtin_floor(seconds + REFERENCE), &next)) return nil;
    return [NSDate dateWithTimeIntervalSince1970:(double)next];
}
- (NSDate *)nextDaylightSavingTimeTransition {
    return [self nextDaylightSavingTimeTransitionAfterDate:[NSDate date]];
}
- (NSTimeInterval)daylightSavingTimeOffsetForDate:(NSDate *)date {
    if (![self isDaylightSavingTimeForDate:date]) return 0;
    NSDate *end = [self nextDaylightSavingTimeTransitionAfterDate:date];
    if (!end || [self isDaylightSavingTimeForDate:end]) return 3600;
    return [self secondsFromGMTForDate:date] - [self secondsFromGMTForDate:end];
}
- (NSTimeInterval)daylightSavingTimeOffset {
    return [self daylightSavingTimeOffsetForDate:[NSDate date]];
}

// ---- Names ----

- (BOOL)isUTC {
    return [_name isEqualToString:@"UTC"] || [_name isEqualToString:@"Etc/UTC"];
}
- (NSString *)abbreviationForDate:(NSDate *)date {
    return [self idunnName:YES date:date];
}
- (NSString *)abbreviation {
    return [self abbreviationForDate:[NSDate date]];
}
// As "z" and "zzzz" of a date format.
- (NSString *)idunnName:(BOOL)is_short date:(NSDate *)date {
    BOOL is_summer;
    NSString *name;
    NSInteger seconds = [self idunnOffset:date.timeIntervalSinceReferenceDate isSummer:&is_summer name:&name];
    if (self.isUTC) return is_short ? @"UTC" : @"Coordinated Universal Time";
    if (!seconds && !is_summer && (!zone || [name isEqualToString:@"GMT"])) return is_short ? @"GMT" : @"Greenwich Mean Time";
    const struct names *names = names_of(name, seconds, is_summer);
    if (names && !is_short) return [NSString stringWithFormat:@"%@ %@ Time", names->name, is_summer ? names->summer_word : @"Standard"];
    if ((names && names->generic) || (is_short && [name isEqualToString:@"HST"])) return name;
    if (!seconds) return @"GMT";
    return is_short ? idunn_offset_text(seconds, @"GMT", NO, YES, NO) : idunn_offset_text(seconds, @"GMT", YES, YES, YES);
}
- (NSString *)localizedName:(NSTimeZoneNameStyle)style locale:(NSLocale *)locale {
    BOOL is_short = style & 1, wants_summer = (style & ~1) == NSTimeZoneNameStyleDaylightSaving;
    NSDate *date = [NSDate date], *next = [self nextDaylightSavingTimeTransitionAfterDate:date];
    if (next && [self isDaylightSavingTimeForDate:date] != wants_summer) date = next;
    if (style >= NSTimeZoneNameStyleGeneric) {
        BOOL is_summer;
        NSString *name;
        NSInteger seconds = [self idunnOffset:date.timeIntervalSinceReferenceDate isSummer:&is_summer name:&name];
        const struct names *names = names_of(name, seconds, is_summer);
        if (names && is_short && names->generic) return names->generic;
        if (names && !is_short && names->summer.length) return [names->name stringByAppendingString:@" Time"];
    }
    return [self idunnName:is_short date:date];
}

- (NSData *)data {
    NSString *path = [@"/usr/share/zoneinfo" stringByAppendingPathComponent:_name];
    NSData *data = zone ? [NSData dataWithContentsOfFile:path] : nil;
    return data ? data : [NSData data];
}
- (BOOL)isEqualToTimeZone:(NSTimeZone *)other {
    return [_name isEqualToString:other.name];
}
- (BOOL)isEqual:(id)object {
    return [object isKindOfClass:[NSTimeZone class]] && [self isEqualToTimeZone:object];
}
- (NSUInteger)hash {
    return _name.hash;
}
- (id)copyWithZone:(void *)unused {
    return self;
}
- (NSString *)description {
    NSDate *now = [NSDate date];
    return [NSString stringWithFormat:@"%@ (%@) offset %ld%@", _name, [self abbreviationForDate:now], [self secondsFromGMTForDate:now],
                                      [self isDaylightSavingTimeForDate:now] ? @" (Daylight)" : @""];
}
@end
