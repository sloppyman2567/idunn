// Dates in UTC and in the local time zone. Zones come from the host's TZif
// files (RFC 8536) or from a rule in TZ, as POSIX describes them.
#include "LibSystem.h"

#define DAY 86400L
#define ZONES "/usr/share/zoneinfo/"
#define NAME_SIZE 16
enum { MOST_FILE = 1 << 20, MOST_TYPES = 256 };

// One kind of local time, such as winter time.
struct kind {
    long offset;
    int is_summer;
    char *name;
};
// When a rule changes the time: in a week of a month, or on a day of the year.
struct change {
    enum { MONTH, JULIAN, PLAIN_DAY } form;
    int month, week, day;
    long time;
};
struct rule {
    struct kind kinds[2]; // normal and summer
    char names[2][NAME_SIZE];
    int has_summer;
    struct change start, end; // of summer
};
struct zone {
    char setting[256]; // the TZ that this was loaded for
    int is_loaded, has_rule;
    size_t change_count, kind_count;
    int64_t *changes;
    unsigned char *change_kinds;
    struct kind kinds[MOST_TYPES];
    struct rule rule; // for the time after the last change
};
static struct zone here; // the local one
struct lock zone_lock;

EXPORT char *tzname[2] = {"UTC", "UTC"};
EXPORT long timezone;
EXPORT int daylight;

// ---- Days ----

static int is_leap(long year) { return year % 4 == 0 && (year % 100 != 0 || year % 400 == 0); }
static int month_days(long year, int month) {
    static const char days[] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    return days[month] + (month == 1 && is_leap(year));
}
static long floor_div(long value, long by) { return value / by - (value % by < 0); }

// Days from 1970 to the first day of a year.
static long days_to_year(long year) {
    long before = year - 1;
    return 365 * (year - 1970) + floor_div(before, 4) - floor_div(before, 100) +
           floor_div(before, 400) - 477;
}
static long days_to_date(long year, int month, long day) {
    long days = days_to_year(year) + day - 1;
    for (int i = 0; i < month; i++) days += month_days(year, i);
    return days;
}

// Returns 0 if the year does not fit.
static int split(int64_t time, struct tm *out) {
    long days = floor_div(time, DAY), rest = time - days * DAY;
    long year = 1970 + floor_div(days, 366);
    if (year > 2 * (long)INT_MAX || year < 2 * (long)INT_MIN) return 0;
    // 400 years have 146,097 days, so this is at most one year off.
    year = 1970 + floor_div(days * 400, 146097);
    while (days < days_to_year(year)) year--;
    while (days >= days_to_year(year + 1)) year++;
    if (year - 1900 > INT_MAX || year - 1900 < INT_MIN) return 0;
    long day = days - days_to_year(year);
    *out = (struct tm){.tm_sec = (int)(rest % 60), .tm_min = (int)(rest / 60 % 60),
                       .tm_hour = (int)(rest / 3600), .tm_year = (int)(year - 1900),
                       .tm_yday = (int)day};
    out->tm_wday = (int)(((days + 4) % 7 + 7) % 7);
    while (day >= month_days(year, out->tm_mon)) day -= month_days(year, out->tm_mon++);
    out->tm_mday = (int)day + 1;
    return 1;
}

// The seconds of a date whose fields may be too large or too small.
static int64_t join(const struct tm *date) {
    long year = 1900L + date->tm_year + floor_div(date->tm_mon, 12);
    int month = (int)(date->tm_mon - floor_div(date->tm_mon, 12) * 12);
    return days_to_date(year, month, date->tm_mday) * DAY + date->tm_hour * 3600L +
           date->tm_min * 60L + date->tm_sec;
}

// ---- Rules such as "CET-1CEST,M3.5.0,M10.5.0/3" ----

static int read_name(const char **at, char name[NAME_SIZE]) {
    int quoted = **at == '<', size = 0;
    *at += quoted;
    while (**at && (quoted ? **at != '>' : (**at | 32) >= 'a' && (**at | 32) <= 'z')) {
        if (size < NAME_SIZE - 1) name[size++] = **at;
        (*at)++;
    }
    name[size] = 0;
    if (quoted && *(*at)++ != '>') return 0;
    return size >= 3;
}
static int read_digits(const char **at, int *value) {
    if (!isdigit((unsigned char)**at)) return 0;
    for (*value = 0; isdigit((unsigned char)**at); (*at)++) {
        if (*value < 100000) *value = *value * 10 + **at - '0';
    }
    return 1;
}
// Hours, and maybe minutes and seconds.
static int read_time(const char **at, long *seconds) {
    int sign = **at == '-' ? -1 : 1, value;
    if (**at == '-' || **at == '+') (*at)++;
    *seconds = 0;
    for (long unit = 3600; unit; unit /= 60) {
        if (!read_digits(at, &value)) return 0;
        *seconds += value * unit;
        if (**at != ':') break;
        (*at)++;
    }
    *seconds *= sign;
    return 1;
}
static int read_change(const char **at, struct change *change) {
    if (*(*at)++ != ',') return 0;
    *change = (struct change){.form = PLAIN_DAY, .time = 7200};
    if (**at == 'M') {
        (*at)++;
        change->form = MONTH;
        if (!read_digits(at, &change->month) || *(*at)++ != '.' ||
            !read_digits(at, &change->week) || *(*at)++ != '.') {
            return 0;
        }
        if (change->month < 1 || change->month > 12 || change->week < 1 || change->week > 5) return 0;
    } else if (**at == 'J') {
        (*at)++;
        change->form = JULIAN;
    }
    if (!read_digits(at, &change->day)) return 0;
    if (**at != '/') return 1;
    (*at)++;
    return read_time(at, &change->time);
}
static int read_rule(const char *text, struct rule *rule) {
    memset(rule, 0, sizeof *rule);
    if (!read_name(&text, rule->names[0]) || !read_time(&text, &rule->kinds[0].offset)) return 0;
    rule->kinds[0].offset *= -1; // POSIX counts to the west
    rule->kinds[0].name = rule->names[0];
    if (!*text) return 1;
    if (!read_name(&text, rule->names[1])) return 0;
    rule->has_summer = 1;
    rule->kinds[1] = (struct kind){rule->kinds[0].offset + 3600, 1, rule->names[1]};
    if (*text && *text != ',') {
        if (!read_time(&text, &rule->kinds[1].offset)) return 0;
        rule->kinds[1].offset *= -1;
    }
    if (!*text) text = ",M3.2.0,M11.1.0";
    return read_change(&text, &rule->start) && read_change(&text, &rule->end) && !*text;
}

// The local time of a change, in seconds from 1970.
static int64_t change_time(const struct change *change, long year) {
    long day;
    if (change->form == MONTH) {
        int month = change->month - 1;
        long first = days_to_date(year, month, 1);
        long week_day = ((first + 4) % 7 + 7) % 7;
        day = (change->day - week_day + 7) % 7 + (change->week - 1) * 7L;
        while (day >= month_days(year, month)) day -= 7;
        day += first;
    } else {
        day = days_to_year(year) + change->day;
        // These days count from 1 and leave out February 29.
        if (change->form == JULIAN) day -= !(is_leap(year) && change->day >= 60);
    }
    return day * DAY + change->time;
}
static const struct kind *kind_by_rule(const struct rule *rule, int64_t time) {
    struct tm date;
    if (!rule->has_summer || !split(time + rule->kinds[0].offset, &date)) return &rule->kinds[0];
    long year = 1900L + date.tm_year;
    int64_t start = change_time(&rule->start, year) - rule->kinds[0].offset;
    int64_t end = change_time(&rule->end, year) - rule->kinds[1].offset;
    int is_summer = start < end ? time >= start && time < end : time >= start || time < end;
    return &rule->kinds[is_summer];
}

// ---- TZif files ----

static int64_t big(const unsigned char *bytes, int size) {
    uint64_t value = bytes[0] & 0x80 ? UINT64_MAX : 0;
    for (int i = 0; i < size; i++) value = value << 8 | bytes[i];
    return (int64_t)value;
}

struct counts {
    size_t utc, standard, leaps, changes, kinds, names;
};
enum { HEADER = 44 };
// Returns 0 if this is not the header of such a file.
static int read_header(const unsigned char *at, size_t left, struct counts *counts) {
    if (left < HEADER || memcmp(at, "TZif", 4)) return 0;
    size_t *all = (size_t *)counts;
    for (int i = 0; i < 6; i++) {
        all[i] = (size_t)big(at + 20 + 4 * i, 4);
        if (all[i] > MOST_FILE) return 0;
    }
    return 1;
}
static size_t block_size(const struct counts *counts, size_t time_size) {
    return counts->changes * (time_size + 1) + counts->kinds * 6 + counts->names +
           counts->leaps * (time_size + 4) + counts->standard + counts->utc;
}

static int read_file(struct zone *zone, unsigned char *bytes, size_t size) {
    struct counts counts;
    if (!read_header(bytes, size, &counts)) return 0;
    size_t time_size = 4, at = HEADER;
    if (bytes[4] >= '2') { // the same again with larger numbers
        at += block_size(&counts, 4);
        if (at > size || !read_header(bytes + at, size - at, &counts)) return 0;
        at += HEADER;
        time_size = 8;
    }
    size_t block = block_size(&counts, time_size);
    if (block > size - at || !counts.kinds || counts.kinds > MOST_TYPES || !counts.names) return 0;
    const unsigned char *times = bytes + at, *kinds = times + counts.changes * time_size;
    const unsigned char *types = kinds + counts.changes, *names = types + counts.kinds * 6;
    if (names[counts.names - 1]) return 0;
    char *own_names = malloc(counts.names);
    zone->changes = malloc((counts.changes + 1) * sizeof *zone->changes);
    zone->change_kinds = malloc(counts.changes + 1);
    if (!own_names || !zone->changes || !zone->change_kinds) return 0;
    memcpy(own_names, names, counts.names); // never freed: results point there
    for (size_t i = 0; i < counts.kinds; i++) {
        const unsigned char *type = types + 6 * i;
        if (type[5] >= counts.names) return 0;
        zone->kinds[i] = (struct kind){big(type, 4), type[4], own_names + type[5]};
    }
    for (size_t i = 0; i < counts.changes; i++) {
        zone->changes[i] = big(times + i * time_size, (int)time_size);
        zone->change_kinds[i] = kinds[i];
        if (kinds[i] >= counts.kinds) return 0;
    }
    zone->change_count = counts.changes;
    zone->kind_count = counts.kinds;
    // The rule for later years is between two newlines at the end.
    at += block;
    if (time_size == 8 && at < size && bytes[at] == '\n') {
        char *rule = (char *)bytes + at + 1, *end = memchr(rule, '\n', size - at - 1);
        if (end) *end = 0;
        zone->has_rule = end && read_rule(rule, &zone->rule);
    }
    return 1;
}

static int load_file(struct zone *zone, const char *path) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    unsigned char *bytes = malloc(MOST_FILE);
    size_t size = 0;
    for (ssize_t got; bytes && size < MOST_FILE; size += (size_t)got) {
        got = read(fd, bytes + size, MOST_FILE - size);
        if (got <= 0) break;
    }
    close(fd);
    int result = bytes && read_file(zone, bytes, size);
    free(bytes);
    return result;
}

static const struct kind *kind_at(const struct zone *zone, int64_t time) {
    size_t low = 0, high = zone->change_count;
    if (zone->has_rule && (!high || time >= zone->changes[high - 1])) {
        return kind_by_rule(&zone->rule, time);
    }
    if (!high || time < zone->changes[0]) return &zone->kinds[0];
    while (high - low > 1) {
        size_t middle = (low + high) / 2;
        if (time >= zone->changes[middle]) {
            low = middle;
        } else {
            high = middle;
        }
    }
    return &zone->kinds[zone->change_kinds[low]];
}

// Load the zone again if TZ has changed. The caller holds the lock.
static void update_zone(void) {
    const char *setting = getenv("TZ");
    if (!setting) setting = "\n"; // not a value that anybody sets
    if (here.is_loaded && strncmp(here.setting, setting, sizeof here.setting - 1) == 0) return;
    int saved = errno;
    free(here.changes);
    free(here.change_kinds);
    memset(&here, 0, sizeof here);
    size_t size = strnlen(setting, sizeof here.setting - 1);
    memcpy(here.setting, setting, size);
    here.is_loaded = 1;
    int found;
    if (*setting == '\n') {
        found = load_file(&here, "/etc/localtime");
    } else {
        const char *name = *setting == ':' ? setting + 1 : setting;
        char path[sizeof ZONES + sizeof here.setting];
        snprintf(path, sizeof path, "%s%.255s", *name == '/' ? "" : ZONES, name);
        found = *name && load_file(&here, path);
        if (!found) found = here.has_rule = read_rule(name, &here.rule);
    }
    if (!found) {
        here.change_count = 0;
        here.has_rule = 0;
        here.kinds[0] = (struct kind){0, 0, "UTC"};
    }
    // The names and the offset of today's rules, for old programs.
    int64_t now = time(NULL);
    daylight = 0;
    for (int half = 0; half < 2; half++) {
        const struct kind *kind = kind_at(&here, now + half * 182 * DAY);
        tzname[kind->is_summer] = kind->name;
        if (!half) tzname[!kind->is_summer] = kind->name;
        if (!kind->is_summer) timezone = -kind->offset;
        if (kind->is_summer) daylight = 1;
    }
    errno = saved;
}

// ---- Any zone, for Foundation ----

// The zone of a file such as "Europe/Berlin", or NULL. It is never freed.
EXPORT const struct zone *idunn_open_zone(const char *name) {
    size_t size = strlen(name);
    char path[sizeof ZONES + sizeof here.setting];
    for (const char *at = name; *at; at++) {
        if (!isalnum((unsigned char)*at) && !strchr("/_-+", *at)) return NULL;
    }
    if (!size || size >= sizeof here.setting || *name == '/') return NULL;
    snprintf(path, sizeof path, "%s%s", ZONES, name);
    struct zone *zone = calloc(1, sizeof *zone);
    if (zone && load_file(zone, path)) return zone;
    if (zone) {
        free(zone->changes);
        free(zone->change_kinds);
    }
    free(zone);
    return NULL;
}
EXPORT long idunn_zone_offset(const struct zone *zone, int64_t time, int *is_summer, const char **name) {
    const struct kind *kind = kind_at(zone, time);
    *is_summer = kind->is_summer;
    *name = kind->name;
    return kind->offset;
}
// When the clocks change next. Returns 0 if they never do.
EXPORT int idunn_zone_change(const struct zone *zone, int64_t time, int64_t *next) {
    const struct kind *now = kind_at(zone, time);
    for (size_t i = 0; i < zone->change_count; i++) {
        if (zone->changes[i] <= time) continue;
        const struct kind *kind = kind_at(zone, zone->changes[i]);
        *next = zone->changes[i];
        if (kind->offset != now->offset || kind->is_summer != now->is_summer) return 1;
    }
    struct tm date;
    const struct rule *rule = &zone->rule;
    if (zone->change_count && time < zone->changes[zone->change_count - 1]) time = zone->changes[zone->change_count - 1];
    if (!zone->has_rule || !rule->has_summer || !split(time, &date)) return 0;
    *next = INT64_MAX;
    for (long year = 1899L + date.tm_year; year <= 1902L + date.tm_year; year++) {
        int64_t changes[] = {change_time(&rule->start, year) - rule->kinds[0].offset,
                             change_time(&rule->end, year) - rule->kinds[1].offset};
        for (int i = 0; i < 2; i++) {
            if (changes[i] > time && changes[i] < *next) *next = changes[i];
        }
    }
    return 1;
}

EXPORT void tzset(void) {
    acquire(&zone_lock);
    update_zone();
    release(&zone_lock);
}

// ---- Conversions ----

EXPORT struct tm *gmtime_r(const long *time, struct tm *out) {
    if (!split(*time, out)) {
        errno = EOVERFLOW;
        return NULL;
    }
    out->tm_zone = "UTC";
    return out;
}

static struct tm *local(int64_t time, struct tm *out) {
    const struct kind *kind = kind_at(&here, time);
    int64_t shifted;
    if (__builtin_add_overflow(time, kind->offset, &shifted) || !split(shifted, out)) {
        errno = EOVERFLOW;
        return NULL;
    }
    out->tm_isdst = kind->is_summer;
    out->tm_gmtoff = kind->offset;
    out->tm_zone = kind->name;
    return out;
}
EXPORT struct tm *localtime_r(const long *time, struct tm *out) {
    acquire(&zone_lock);
    update_zone();
    out = local(*time, out);
    release(&zone_lock);
    return out;
}

static struct tm shared;
EXPORT struct tm *gmtime(const long *time) { return gmtime_r(time, &shared); }
EXPORT struct tm *localtime(const long *time) { return localtime_r(time, &shared); }

EXPORT long timegm(struct tm *date) {
    long time = join(date);
    return gmtime_r(&time, date) ? time : -1;
}

EXPORT long mktime(struct tm *date) {
    acquire(&zone_lock);
    update_zone();
    int64_t wall = join(date), time = 0;
    // An offset of the days around it is right. In the hour that is skipped in
    // spring none is, and the one before counts.
    const struct kind *around[2] = {kind_at(&here, wall - DAY), kind_at(&here, wall + DAY)};
    int found = 0;
    for (int i = 0; i < 2 && found < 2; i++) {
        int64_t candidate = wall - around[i]->offset;
        const struct kind *kind = kind_at(&here, candidate);
        if (kind->offset != around[i]->offset) continue;
        // An hour that comes twice in autumn is chosen by tm_isdst.
        int fits = date->tm_isdst < 0 || !date->tm_isdst == !kind->is_summer;
        if (found && !fits) continue;
        time = candidate;
        found = fits ? 2 : 1;
    }
    if (!found) time = wall - around[0]->offset;
    if (found != 2 && date->tm_isdst >= 0) {
        // The program counts in summer time in winter, or the other way round.
        const struct kind *now = kind_at(&here, time), *other = NULL;
        for (int days = 0; days <= 366 && !other; days += 30) {
            const struct kind *before = kind_at(&here, time - days * DAY), *after = kind_at(&here, time + days * DAY);
            if (!before->is_summer == !date->tm_isdst) other = before;
            else if (!after->is_summer == !date->tm_isdst) other = after;
        }
        if (other) time += now->offset - other->offset;
    }
    struct tm *result = local(time, date);
    release(&zone_lock);
    return result ? time : -1;
}
EXPORT long timelocal(struct tm *date) { return mktime(date); }
EXPORT double difftime(long end, long start) { return (double)(end - start); }

// ---- Text ----

static const char *const day_names[] = {"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"};
static const char *const month_names[] = {"January", "February", "March", "April", "May", "June", "July",
                                          "August", "September", "October", "November", "December"};

// The week of ISO 8601, which belongs to the year of its Thursday.
static int iso_week(const struct tm *date, long *year) {
    int week_day = (date->tm_wday + 6) % 7, thursday = date->tm_yday - week_day + 3;
    *year = 1900L + date->tm_year;
    if (thursday < 0) {
        --*year;
        thursday += 365 + is_leap(*year);
    } else if (thursday >= 365 + is_leap(*year)) {
        thursday -= 365 + is_leap(*year);
        ++*year;
    }
    return thursday / 7 + 1;
}

EXPORT size_t strftime(char *restrict text, size_t size, const char *restrict pattern,
                       const struct tm *restrict date) {
    size_t used = 0;
    for (; *pattern; pattern++) {
        char piece[128];
        int length = 1;
        piece[0] = *pattern;
        if (*pattern == '%') {
#define PRINT(...) length = snprintf(piece, sizeof piece, __VA_ARGS__)
#define AGAIN(format) length = (int)strftime(piece, sizeof piece, format, date)
            int pad = '0', hour = date->tm_hour % 12 ? date->tm_hour % 12 : 12;
            long year = 1900L + date->tm_year, week_year;
            const char *day = date->tm_wday >= 0 && date->tm_wday < 7 ? day_names[date->tm_wday] : "?";
            const char *month = date->tm_mon >= 0 && date->tm_mon < 12 ? month_names[date->tm_mon] : "?";
            pattern++;
            if (*pattern == '-' || *pattern == '_' || *pattern == '0') {
                pad = *pattern == '-' ? 0 : *pattern == '_' ? ' ' : '0';
                pattern++;
            }
            while (*pattern == 'E' || *pattern == 'O') pattern++;
#define TWO_DIGITS(value, usual)                                                                   \
    do {                                                                                           \
        int fill = pad == '0' ? (usual) : pad;                                                     \
        PRINT(fill == '0' ? "%02d" : fill ? "%2d" : "%d", (int)(value));                           \
    } while (0)
            switch (*pattern) {
            case 'a': PRINT("%.3s", day); break;
            case 'A': PRINT("%s", day); break;
            case 'b':
            case 'h': PRINT("%.3s", month); break;
            case 'B': PRINT("%s", month); break;
            case 'c': AGAIN("%a %b %e %H:%M:%S %Y"); break;
            case 'C': TWO_DIGITS(floor_div(year, 100), '0'); break;
            case 'd': TWO_DIGITS(date->tm_mday, '0'); break;
            case 'D':
            case 'x': AGAIN("%m/%d/%y"); break;
            case 'e': TWO_DIGITS(date->tm_mday, ' '); break;
            case 'F': AGAIN("%Y-%m-%d"); break;
            case 'g': iso_week(date, &week_year); TWO_DIGITS(week_year - floor_div(week_year, 100) * 100, '0'); break;
            case 'G': iso_week(date, &week_year); PRINT("%ld", week_year); break;
            case 'H': TWO_DIGITS(date->tm_hour, '0'); break;
            case 'I': TWO_DIGITS(hour, '0'); break;
            case 'j': PRINT(pad ? "%03d" : "%d", date->tm_yday + 1); break;
            case 'k': TWO_DIGITS(date->tm_hour, ' '); break;
            case 'l': TWO_DIGITS(hour, ' '); break;
            case 'm': TWO_DIGITS(date->tm_mon + 1, '0'); break;
            case 'M': TWO_DIGITS(date->tm_min, '0'); break;
            case 'n': piece[0] = '\n'; break;
            case 'p': PRINT("%s", date->tm_hour >= 12 ? "PM" : "AM"); break;
            case 'r': AGAIN("%I:%M:%S %p"); break;
            case 'R': AGAIN("%H:%M"); break;
            case 's': {
                struct tm copy = *date;
                PRINT("%ld", mktime(&copy));
                break;
            }
            case 'S': TWO_DIGITS(date->tm_sec, '0'); break;
            case 't': piece[0] = '\t'; break;
            case 'T':
            case 'X': AGAIN("%H:%M:%S"); break;
            case 'u': PRINT("%d", date->tm_wday ? date->tm_wday : 7); break;
            case 'U': TWO_DIGITS((date->tm_yday + 7 - date->tm_wday) / 7, '0'); break;
            case 'v': AGAIN("%e-%b-%Y"); break;
            case 'V': TWO_DIGITS(iso_week(date, &week_year), '0'); break;
            case 'w': PRINT("%d", date->tm_wday); break;
            case 'W': TWO_DIGITS((date->tm_yday + 7 - (date->tm_wday + 6) % 7) / 7, '0'); break;
            case 'y': TWO_DIGITS(year - floor_div(year, 100) * 100, '0'); break;
            case 'Y': PRINT("%ld", year); break;
            case 'z': {
                long minutes = date->tm_gmtoff / 60, much = minutes < 0 ? -minutes : minutes;
                PRINT("%c%02ld%02ld", minutes < 0 ? '-' : '+', much / 60, much % 60);
                break;
            }
            case 'Z': PRINT("%s", date->tm_zone ? date->tm_zone : ""); break;
            case '+': AGAIN("%a %b %e %H:%M:%S %Z %Y"); break;
            case 0: pattern--; break; // a single '%' at the end
            default: piece[0] = *pattern; break;
            }
        }
        if (used + (size_t)length >= size) return 0;
        memcpy(text + used, piece, (size_t)length);
        used += (size_t)length;
    }
    if (!size) return 0;
    text[used] = 0;
    return used;
}
EXPORT size_t strftime_extension(char *restrict text, size_t size, const char *restrict pattern,
                                 const struct tm *restrict date) __asm__("_strftime$DARWIN_EXTSN");
size_t strftime_extension(char *restrict text, size_t size, const char *restrict pattern,
                          const struct tm *restrict date) {
    return strftime(text, size, pattern, date);
}

EXPORT char *asctime_r(const struct tm *date, char *text) {
    strftime(text, 26, "%a %b %e %H:%M:%S %Y\n", date);
    return text;
}
EXPORT char *asctime(const struct tm *date) {
    static char text[26];
    return asctime_r(date, text);
}
EXPORT char *ctime_r(const long *time, char *text) {
    struct tm date;
    return localtime_r(time, &date) ? asctime_r(&date, text) : NULL;
}
EXPORT char *ctime(const long *time) {
    struct tm *date = localtime(time);
    return date ? asctime(date) : NULL;
}

// ---- Reading dates ----

// Find one of the names, whole or its first three letters.
static int match_name(const char **at, const char *const *names, int count) {
    for (int i = 0; i < count; i++) {
        size_t size = strlen(names[i]);
        for (int part = 0; part < 2; part++, size = 3) {
            size_t same = 0;
            while (same < size && tolower((unsigned char)(*at)[same]) == tolower((unsigned char)names[i][same])) same++;
            if (same < size) continue;
            *at += size;
            return i;
        }
    }
    return -1;
}
// A number with at most `digits` digits in the range.
static int match_number(const char **at, int digits, int low, int high, int *out) {
    while (isspace((unsigned char)**at)) (*at)++;
    int value = 0, count = 0;
    for (; count < digits && isdigit((unsigned char)**at); count++) value = value * 10 + *(*at)++ - '0';
    if (!count || value < low || value > high) return 0;
    *out = value;
    return 1;
}

EXPORT char *strptime(const char *text, const char *pattern, struct tm *date) {
    enum { HAS_DATE = 1, HAS_YEAR_DAY = 2, HAS_PM = 4 };
    int known = 0, is_pm = 0, century = -1, value;
    for (; *pattern; pattern++) {
        if (isspace((unsigned char)*pattern)) {
            while (isspace((unsigned char)*text)) text++;
            continue;
        }
        if (*pattern != '%') {
            if (*text++ != *pattern) return NULL;
            continue;
        }
        pattern++;
        while (*pattern == 'E' || *pattern == 'O') pattern++;
        const char *part = NULL;
#define NUMBER(digits, low, high)                                                                  \
    if (!match_number(&text, digits, low, high, &value)) return NULL
        switch (*pattern) {
        case 'a':
        case 'A':
            if ((date->tm_wday = match_name(&text, day_names, 7)) < 0) return NULL;
            break;
        case 'b':
        case 'B':
        case 'h':
            if ((date->tm_mon = match_name(&text, month_names, 12)) < 0) return NULL;
            known |= HAS_DATE;
            break;
        case 'c': part = "%a %b %e %H:%M:%S %Y"; break;
        case 'C': NUMBER(2, 0, 99); century = value; break;
        case 'd':
        case 'e': NUMBER(2, 1, 31); date->tm_mday = value; known |= HAS_DATE; break;
        case 'D':
        case 'x': part = "%m/%d/%y"; break;
        case 'F': part = "%Y-%m-%d"; break;
        case 'H':
        case 'k': NUMBER(2, 0, 23); date->tm_hour = value; break;
        case 'I':
        case 'l': NUMBER(2, 1, 12); date->tm_hour = value % 12; known |= HAS_PM; break;
        case 'j': NUMBER(3, 1, 366); date->tm_yday = value - 1; known |= HAS_YEAR_DAY; break;
        case 'm': NUMBER(2, 1, 12); date->tm_mon = value - 1; known |= HAS_DATE; break;
        case 'M': NUMBER(2, 0, 59); date->tm_min = value; break;
        case 'n':
        case 't': while (isspace((unsigned char)*text)) text++; break;
        case 'p': {
            int letter = tolower((unsigned char)*text);
            if ((letter != 'a' && letter != 'p') || tolower((unsigned char)text[1]) != 'm') return NULL;
            is_pm = letter == 'p';
            text += 2;
            break;
        }
        case 'r': part = "%I:%M:%S %p"; break;
        case 'R': part = "%H:%M"; break;
        case 's': {
            char *end;
            long time = strtol(text, &end, 10);
            if (end == text || !localtime_r(&time, date)) return NULL;
            text = end;
            break;
        }
        case 'S': NUMBER(2, 0, 60); date->tm_sec = value; break;
        case 'T':
        case 'X': part = "%H:%M:%S"; break;
        case 'u': NUMBER(1, 1, 7); date->tm_wday = value % 7; break;
        case 'U':
        case 'V':
        case 'W': NUMBER(2, 0, 53); break; // read, but nothing follows from it
        case 'w': NUMBER(1, 0, 6); date->tm_wday = value; break;
        case 'y': NUMBER(2, 0, 99); date->tm_year = value < 69 ? value + 100 : value; known |= HAS_DATE; break;
        case 'Y': NUMBER(4, 0, 9999); date->tm_year = value - 1900; known |= HAS_DATE; break;
        case 'z': {
            while (isspace((unsigned char)*text)) text++;
            if (*text == 'Z') {
                text++;
                date->tm_gmtoff = 0;
                break;
            }
            int sign = *text == '-' ? -1 : 1, hours, minutes;
            if (*text != '-' && *text != '+') return NULL;
            text++;
            if (!match_number(&text, 2, 0, 14, &hours)) return NULL;
            if (*text == ':') text++;
            if (!match_number(&text, 2, 0, 59, &minutes)) return NULL;
            date->tm_gmtoff = sign * (hours * 3600L + minutes * 60L);
            break;
        }
        case 'Z': // only the names that are clear, as on macOS
            if (strncmp(text, "GMT", 3) && strncmp(text, "UTC", 3)) {
                tzset();
                int i = 0;
                while (i < 2 && strncmp(text, tzname[i], strlen(tzname[i]))) i++;
                if (i == 2) return NULL;
                date->tm_isdst = i;
                text += strlen(tzname[i]);
            } else {
                date->tm_isdst = 0;
                text += 3;
            }
            break;
        case '%':
            if (*text++ != '%') return NULL;
            break;
        default: return NULL;
        }
        if (part && !(text = strptime(text, part, date))) return NULL;
        if (part && strchr("cDxF", *pattern)) known |= HAS_DATE;
    }
    if (known & HAS_PM && is_pm) date->tm_hour += 12;
    if (century >= 0) date->tm_year = century * 100 - 1900 + (date->tm_year % 100 + 100) % 100;
    // The day of the week and of the year follow from a date.
    if (known & HAS_YEAR_DAY && !(known & HAS_DATE && date->tm_mday)) {
        struct tm full;
        if (split((days_to_year(1900L + date->tm_year) + date->tm_yday) * DAY, &full)) {
            date->tm_mon = full.tm_mon;
            date->tm_mday = full.tm_mday;
            date->tm_wday = full.tm_wday;
        }
    } else if (known & HAS_DATE && date->tm_mday > 0) {
        struct tm full, start = {.tm_year = date->tm_year, .tm_mon = date->tm_mon, .tm_mday = date->tm_mday};
        if (split(join(&start), &full)) {
            date->tm_yday = full.tm_yday;
            date->tm_wday = full.tm_wday;
        }
    }
    return (char *)text;
}
