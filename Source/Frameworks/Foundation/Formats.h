// What dates, calendars and their formats share.
#pragma once

#include "Foundation.h"

// A date as a calendar and its time zone show it.
struct date {
    long long day_number; // days since 1970
    int year;             // 0 is 1 BC
    int month, day, day_of_year;
    int weekday; // 1 is Sunday
    int week_of_month, week_of_year, week_year;
    int second, nanosecond; // of the day, and of the second
};
void idunn_split_date(double seconds, NSCalendar *calendar, struct date *out);

@interface NSTimeZone (Formats)
- (NSInteger)idunnOffset:(NSTimeInterval)seconds isSummer:(BOOL *)is_summer name:(NSString **)name;
- (NSString *)idunnName:(BOOL)is_short date:(NSDate *)date;
@end
// "+0100", "-8" or "+05:30:20" after `start`. Seconds only show if there are any.
NSString *idunn_offset_text(NSInteger seconds, NSString *start, BOOL has_two_digits, BOOL has_colon, BOOL has_minutes);
