// -[NSCalendar startOfDayForDate:], -compareDate:toDate:toUnitGranularity:,
// -isDate:equalToDate:toUnitGranularity:, -isDate:inSameDayAsDate: and -isDateInToday:/Yesterday:/Tomorrow: are
// documented (developer.apple.com/documentation/foundation/nscalendar, macOS 10.9) as comparing dates by calendar
// unit. The expectations follow the documentation and the open-source reference implementation (the swift-foundation
// sources vendored in the darling superproject, path src/external/swift-foundation there; Calendar.swift).
// Needs no display. MRC. The calls go through a protocol so that the test reports FAIL instead of raising when a
// selector is missing.
#import <Foundation/Foundation.h>
#include <stdio.h>

@protocol DayComparisons
- (NSDate *)startOfDayForDate:(NSDate *)date;
- (NSComparisonResult)compareDate:(NSDate *)date1 toDate:(NSDate *)date2 toUnitGranularity:(NSCalendarUnit)unit;
- (BOOL)isDate:(NSDate *)date1 equalToDate:(NSDate *)date2 toUnitGranularity:(NSCalendarUnit)unit;
- (BOOL)isDate:(NSDate *)date1 inSameDayAsDate:(NSDate *)date2;
- (BOOL)isDateInToday:(NSDate *)date;
- (BOOL)isDateInYesterday:(NSDate *)date;
- (BOOL)isDateInTomorrow:(NSDate *)date;
@end

static int failures;
static NSCalendar *ny;

static void report(const char *label, BOOL ok)
{
    printf("%s %s\n", ok ? "PASS" : "FAIL", label);
    failures += !ok;
}

static NSCalendar *gregorian(NSString *zone)
{
    NSCalendar *c = [[[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian] autorelease];
    [c setTimeZone:[NSTimeZone timeZoneWithName:zone]];
    return c;
}

static NSDate *at(NSCalendar *c, NSInteger y, NSInteger m, NSInteger d, NSInteger h, NSInteger mi)
{
    NSDateComponents *components = [[[NSDateComponents alloc] init] autorelease];
    [components setYear:y];
    [components setMonth:m];
    [components setDay:d];
    [components setHour:h];
    [components setMinute:mi];
    return [c dateFromComponents:components];
}

static void compareWith(NSCalendar *calendar, const char *name)
{
    char label[160];
    SEL selectors[] = {@selector(startOfDayForDate:), @selector(compareDate:toDate:toUnitGranularity:),
        @selector(isDate:equalToDate:toUnitGranularity:), @selector(isDate:inSameDayAsDate:), @selector(isDateInToday:),
        @selector(isDateInYesterday:), @selector(isDateInTomorrow:)};
    for (size_t i = 0; i < sizeof(selectors) / sizeof(*selectors); i++)
    {
        snprintf(label, sizeof(label), "%s responds to %s", name, sel_getName(selectors[i]));
        if (![calendar respondsToSelector:selectors[i]])
        {
            report(label, NO);
            return;
        }
    }

    id<DayComparisons> c = (id<DayComparisons>)calendar;
    NSDate *morning = at(ny, 2024, 3, 15, 9, 30);
    NSDate *evening = at(ny, 2024, 3, 15, 23, 59);
    NSDate *nextDay = at(ny, 2024, 3, 16, 0, 0);

    if (calendar == ny)
    {
        report("start of day is midnight", [[c startOfDayForDate:evening] isEqualToDate:at(ny, 2024, 3, 15, 0, 0)]);
        // 2024-03-10 starts at midnight in New York; the clocks skip from 02:00 to 03:00.
        report("start of a 23-hour day", [[c startOfDayForDate:at(ny, 2024, 3, 10, 12, 0)] isEqualToDate:at(ny, 2024, 3, 10, 0, 0)]);
        report("same day", [c isDate:morning inSameDayAsDate:evening]);
        report("not the same day across midnight", ![c isDate:evening inSameDayAsDate:nextDay]);
        report("day order ascending", [c compareDate:evening toDate:nextDay toUnitGranularity:NSCalendarUnitDay] == NSOrderedAscending);
        report("day order descending", [c compareDate:nextDay toDate:morning toUnitGranularity:NSCalendarUnitDay] == NSOrderedDescending);
        report("same month", [c isDate:morning equalToDate:at(ny, 2024, 3, 1, 0, 0) toUnitGranularity:NSCalendarUnitMonth]);
        report("different month", [c compareDate:morning toDate:at(ny, 2024, 4, 1, 0, 0) toUnitGranularity:NSCalendarUnitMonth] == NSOrderedAscending);
        report("same year", [c isDate:morning equalToDate:at(ny, 2024, 12, 31, 23, 0) toUnitGranularity:NSCalendarUnitYear]);
        report("same hour", [c isDate:morning equalToDate:at(ny, 2024, 3, 15, 9, 59) toUnitGranularity:NSCalendarUnitHour]);
        report("different hour", [c compareDate:morning toDate:at(ny, 2024, 3, 15, 10, 0) toUnitGranularity:NSCalendarUnitHour] == NSOrderedAscending);
        report("same minute", [c isDate:morning equalToDate:[morning dateByAddingTimeInterval:59.5] toUnitGranularity:NSCalendarUnitMinute]);
        report("same second", [c isDate:morning equalToDate:[morning dateByAddingTimeInterval:0.25] toUnitGranularity:NSCalendarUnitSecond]);
        report("different nanosecond", [c compareDate:morning toDate:[morning dateByAddingTimeInterval:0.25] toUnitGranularity:NSCalendarUnitNanosecond] == NSOrderedAscending);
        // 2024-03-11 (Mon) and 2024-03-16 (Sat) share a week for any first weekday from Sunday to Monday.
        report("same week", [c isDate:at(ny, 2024, 3, 11, 8, 0) equalToDate:at(ny, 2024, 3, 16, 8, 0) toUnitGranularity:NSCalendarUnitWeekOfYear]);
        report("different week", [c compareDate:at(ny, 2024, 3, 11, 8, 0) toDate:at(ny, 2024, 3, 25, 8, 0) toUnitGranularity:NSCalendarUnitWeekOfYear] == NSOrderedAscending);
        report("time zone granularity is always the same", [c compareDate:morning toDate:at(ny, 1990, 1, 1, 0, 0) toUnitGranularity:NSCalendarUnitTimeZone] == NSOrderedSame);
    }

    NSDate *now = [NSDate date];
    snprintf(label, sizeof(label), "%s: now is today", name);
    report(label, [c isDateInToday:now]);
    snprintf(label, sizeof(label), "%s: start of today is today", name);
    report(label, [c isDateInToday:[c startOfDayForDate:now]]);
    snprintf(label, sizeof(label), "%s: a day ago is yesterday", name);
    report(label, [c isDateInYesterday:[calendar dateByAddingUnit:NSCalendarUnitDay value:-1 toDate:now options:0]]);
    snprintf(label, sizeof(label), "%s: a day ahead is tomorrow", name);
    report(label, [c isDateInTomorrow:[calendar dateByAddingUnit:NSCalendarUnitDay value:1 toDate:now options:0]]);
    snprintf(label, sizeof(label), "%s: yesterday is not today", name);
    report(label, ![c isDateInToday:[calendar dateByAddingUnit:NSCalendarUnitDay value:-1 toDate:now options:0]]);
    snprintf(label, sizeof(label), "%s: two days ago is not yesterday", name);
    report(label, ![c isDateInYesterday:[calendar dateByAddingUnit:NSCalendarUnitDay value:-2 toDate:now options:0]]);
}

int main(void)
{
    @autoreleasepool {
        ny = gregorian(@"America/New_York");
        compareWith(ny, "gregorian");
        compareWith([NSCalendar currentCalendar], "current");
        compareWith([NSCalendar autoupdatingCurrentCalendar], "autoupdating");
    }
    printf("%s (%d failures)\n", failures ? "FAIL" : "PASS", failures);
    return failures != 0;
}
