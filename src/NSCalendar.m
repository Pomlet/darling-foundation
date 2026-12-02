//
//  NSCalendar.m
//  Foundation
//
//  Copyright (c) 2014 Apportable. All rights reserved.
//

#import "NSCalendarInternal.h"
#import "NSObjectInternal.h"
#import <Foundation/NSNotification.h>
#include <math.h>

@implementation NSCalendar (NSCalendar)

- (NSInteger)component:(NSCalendarUnit)unit fromDate:(NSDate *)date
{
    NSDateComponents *components = [self components:unit fromDate:date];
    switch (unit)
    {
        case NSCalendarUnitEra: return [components era];
        case NSCalendarUnitYear: return [components year];
        case NSCalendarUnitMonth: return [components month];
        case NSCalendarUnitDay: return [components day];
        case NSCalendarUnitHour: return [components hour];
        case NSCalendarUnitMinute: return [components minute];
        case NSCalendarUnitSecond: return [components second];
        case NSCalendarUnitWeekday: return [components weekday];
        case NSCalendarUnitWeekdayOrdinal: return [components weekdayOrdinal];
        case NSCalendarUnitQuarter: return [components quarter];
        case NSCalendarUnitWeekOfMonth: return [components weekOfMonth];
        case NSCalendarUnitWeekOfYear: return [components weekOfYear];
        case NSCalendarUnitYearForWeekOfYear: return [components yearForWeekOfYear];
        case NSCalendarUnitNanosecond: return [components nanosecond];
        default: return NSUndefinedDateComponent;
    }
}

OBJC_PROTOCOL_IMPL_PUSH
+ (id)autoupdatingCurrentCalendar
{
    return [[[NSAutoCalendar alloc] init] autorelease];
}

// QUIRK: the new calendar has the default time zone and the system (root) locale, not the current locale that the
// documentation names. Not documented. Evidence: black-box observation on macOS 10.14.4 (x86_64 and i386) and 26.7.3
// (tier 2), where the result matches -initWithCalendarIdentifier: and ignores the current locale. This is therefore
// nothing more than that initializer; nil for an unknown identifier comes from it.
// Test: tests/nscalendar-calendarwithidentifier.m ("default locale is the system locale")
+ (NSCalendar *)calendarWithIdentifier:(NSCalendarIdentifier)calendarIdentifierConstant
{
    return [[[self alloc] initWithCalendarIdentifier:calendarIdentifierConstant] autorelease];
}
OBJC_PROTOCOL_IMPL_POP

- (NSDate *)dateByAddingUnit:(NSCalendarUnit)unit value:(NSInteger)value toDate:(NSDate *)date options:(NSCalendarOptions)options
{
    NSDateComponents *components = [[NSDateComponents alloc] init];
    switch (unit)
    {
        case NSCalendarUnitEra: [components setEra:value]; break;
        case NSCalendarUnitYear: [components setYear:value]; break;
        case NSCalendarUnitMonth: [components setMonth:value]; break;
        case NSCalendarUnitDay: [components setDay:value]; break;
        case NSCalendarUnitHour: [components setHour:value]; break;
        case NSCalendarUnitMinute: [components setMinute:value]; break;
        case NSCalendarUnitSecond: [components setSecond:value]; break;
        case NSCalendarUnitWeekday: [components setWeekday:value]; break;
        case NSCalendarUnitWeekdayOrdinal: [components setWeekdayOrdinal:value]; break;
        case NSCalendarUnitQuarter: [components setQuarter:value]; break;
        case NSCalendarUnitWeekOfMonth: [components setWeekOfMonth:value]; break;
        case NSCalendarUnitWeekOfYear: [components setWeekOfYear:value]; break;
        case NSCalendarUnitYearForWeekOfYear: [components setYearForWeekOfYear:value]; break;
        case NSCalendarUnitNanosecond: [components setNanosecond:value]; break;
        default:
            [components release];
            return nil;
    }

    NSDate *result = [self dateByAddingComponents:components toDate:date options:options];
    [components release];
    return result;
}

// The documentation says nil is returned for components that do not make a date, and gives no boundary. This builds
// the components and returns what -dateFromComponents: makes of them: nil exactly where that is nil, and its
// treatment of out-of-range fields otherwise. The open-source reference implementation (the swift-foundation
// sources vendored in the darling superproject, path src/external/swift-foundation there, Calendar_ObjC.swift) does
// the same: a DateComponents with these eight fields passed to the calendar's date(from:).
// The guard silences the diagnostic that comes from this method being declared in the primary class's interface.
OBJC_PROTOCOL_IMPL_PUSH
- (NSDate *)dateWithEra:(NSInteger)era year:(NSInteger)year month:(NSInteger)month day:(NSInteger)day hour:(NSInteger)hour minute:(NSInteger)minute second:(NSInteger)second nanosecond:(NSInteger)nanosecond
{
    NSDateComponents *components = [[NSDateComponents alloc] init];
    [components setEra:era];
    [components setYear:year];
    [components setMonth:month];
    [components setDay:day];
    [components setHour:hour];
    [components setMinute:minute];
    [components setSecond:second];
    [components setNanosecond:nanosecond];
    NSDate *date = [self dateFromComponents:components];
    [components release];
    return date;
}
OBJC_PROTOCOL_IMPL_POP

// The day comparisons of macOS 10.9 (developer.apple.com/documentation/foundation/nscalendar,
// "Comparing Dates"). The documentation describes the results but not the algorithm; this follows the open-source
// reference implementation (the swift-foundation sources vendored in the darling superproject, path
// src/external/swift-foundation there; Calendar.swift, compare(_:to:toGranularity:) and the methods built on it).
// The guard silences the diagnostic that comes from these methods being declared in the primary class's interface.
OBJC_PROTOCOL_IMPL_PUSH
- (NSDate *)startOfDayForDate:(NSDate *)date
{
    NSDate *start = nil;
    if (![self rangeOfUnit:NSCalendarUnitDay startDate:&start interval:NULL forDate:date])
    {
        // As the reference does, so that a caller that loops on the result moves on.
        return [date dateByAddingTimeInterval:-1];
    }
    return start;
}

static NSComparisonResult compareIntervals(NSTimeInterval a, NSTimeInterval b)
{
    return a == b ? NSOrderedSame : (a > b ? NSOrderedDescending : NSOrderedAscending);
}

- (NSComparisonResult)compareDate:(NSDate *)date1 toDate:(NSDate *)date2 toUnitGranularity:(NSCalendarUnit)unit
{
    NSTimeInterval t1 = [date1 timeIntervalSinceReferenceDate];
    NSTimeInterval t2 = [date2 timeIntervalSinceReferenceDate];
    NSComparisonResult fallback = compareIntervals(t1, t2);

    switch (unit)
    {
        case NSCalendarUnitCalendar:
        case NSCalendarUnitTimeZone:
            return NSOrderedSame;

        case NSCalendarUnitDay:
        case NSCalendarUnitHour:
        {
            // By the interval, so a day that a time zone change repeats compares as one day.
            NSDate *start = nil;
            NSTimeInterval length = 0;
            if (![self rangeOfUnit:unit startDate:&start interval:&length forDate:date1])
            {
                return fallback;
            }
            NSTimeInterval begin = [start timeIntervalSinceReferenceDate];
            if (t2 >= begin && t2 < begin + length)
            {
                return NSOrderedSame;
            }
            return t2 < begin ? NSOrderedDescending : NSOrderedAscending;
        }

        case NSCalendarUnitMinute:
            return compareIntervals(floor(floor(t1) / 60.0), floor(floor(t2) / 60.0));

        case NSCalendarUnitSecond:
            return compareIntervals(floor(t1), floor(t2));

        case NSCalendarUnitNanosecond:
        {
            double seconds1 = trunc(t1), seconds2 = trunc(t2);
            if (seconds1 != seconds2)
            {
                return compareIntervals(seconds1, seconds2);
            }
            return compareIntervals(trunc(1e9 * (t1 - seconds1)), trunc(1e9 * (t2 - seconds2)));
        }

        default:
            break;
    }

    // Largest unit first. Weekday values cannot be compared across weeks, because the first weekday varies.
    static const NSCalendarUnit weeks[] = {NSCalendarUnitEra, NSCalendarUnitYearForWeekOfYear, NSCalendarUnitWeekOfYear, NSCalendarUnitWeekday};
    static const NSCalendarUnit ordinals[] = {NSCalendarUnitEra, NSCalendarUnitYear, NSCalendarUnitMonth, NSCalendarUnitWeekdayOrdinal, NSCalendarUnitDay};
    static const NSCalendarUnit weekdays[] = {NSCalendarUnitEra, NSCalendarUnitYear, NSCalendarUnitMonth, NSCalendarUnitWeekOfMonth, NSCalendarUnitWeekday};
    static const NSCalendarUnit days[] = {NSCalendarUnitEra, NSCalendarUnitYear, NSCalendarUnitMonth, NSCalendarUnitDay};
    const NSCalendarUnit *units = days;
    size_t count = 4;
    if (unit == NSCalendarUnitYearForWeekOfYear || unit == NSCalendarUnitWeekOfYear)
    {
        units = weeks;
    }
    else if (unit == NSCalendarUnitWeekdayOrdinal)
    {
        units = ordinals;
        count = 5;
    }
    else if (unit == NSCalendarUnitWeekday || unit == NSCalendarUnitWeekOfMonth)
    {
        units = weekdays;
        count = 5;
    }

    NSCalendarUnit flags = 0;
    for (size_t i = 0; i < count; i++)
    {
        flags |= units[i];
    }
    // The calendars whose month numbers repeat for a leap month, as in the reference. Its lunisolar calendars that also
    // repeat a day number have no repeated-day component here, so their repeated days compare as the same day.
    static NSString *const leapMonthCalendars[] = {@"chinese", @"dangi", @"gujarati", @"kannada", @"marathi", @"telugu", @"vietnamese", @"vikram"};
    BOOL leapMonths = NO;
    for (size_t i = 0; i < sizeof(leapMonthCalendars) / sizeof(*leapMonthCalendars); i++)
    {
        leapMonths |= [[self calendarIdentifier] isEqualToString:leapMonthCalendars[i]];
    }
    NSDateComponents *components1 = [self components:flags fromDate:date1];
    NSDateComponents *components2 = [self components:flags fromDate:date2];

    for (size_t i = 0; i < count; i++)
    {
        NSInteger value1 = [components1 valueForComponent:units[i]];
        NSInteger value2 = [components2 valueForComponent:units[i]];
        if (value1 == NSDateComponentUndefined || value2 == NSDateComponentUndefined)
        {
            return fallback;
        }
        if (value1 != value2)
        {
            return value1 > value2 ? NSOrderedDescending : NSOrderedAscending;
        }
        if (units[i] == NSCalendarUnitMonth && leapMonths && [components1 isLeapMonth] != [components2 isLeapMonth])
        {
            return [components1 isLeapMonth] ? NSOrderedDescending : NSOrderedAscending;
        }
        if (units[i] == unit)
        {
            return NSOrderedSame;
        }
    }
    return NSOrderedSame;
}

- (BOOL)isDate:(NSDate *)date1 equalToDate:(NSDate *)date2 toUnitGranularity:(NSCalendarUnit)unit
{
    return [self compareDate:date1 toDate:date2 toUnitGranularity:unit] == NSOrderedSame;
}

- (BOOL)isDate:(NSDate *)date1 inSameDayAsDate:(NSDate *)date2
{
    return [self isDate:date1 equalToDate:date2 toUnitGranularity:NSCalendarUnitDay];
}

- (BOOL)isDateInToday:(NSDate *)date
{
    return [self isDate:date inSameDayAsDate:[NSDate date]];
}

// A minute outside today's interval is in the neighbouring day even when a time zone change shortens or lengthens it.
- (BOOL)isDateInYesterday:(NSDate *)date
{
    NSDate *start = nil;
    if (![self rangeOfUnit:NSCalendarUnitDay startDate:&start interval:NULL forDate:[NSDate date]])
    {
        return NO;
    }
    return [self isDate:date inSameDayAsDate:[start dateByAddingTimeInterval:-60]];
}

- (BOOL)isDateInTomorrow:(NSDate *)date
{
    NSDate *start = nil;
    NSTimeInterval length = 0;
    if (![self rangeOfUnit:NSCalendarUnitDay startDate:&start interval:&length forDate:[NSDate date]])
    {
        return NO;
    }
    return [self isDate:date inSameDayAsDate:[start dateByAddingTimeInterval:length + 60]];
}
OBJC_PROTOCOL_IMPL_POP

@end



@implementation NSAutoCalendar

- (id)init
{
    self = [super init];
    if (self)
    {
        cal = [[NSCalendar currentCalendar] retain];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:self selector:@selector(_update:) name:(NSString *)kCFLocaleCurrentLocaleDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(_update:) name:(NSString *)kCFTimeZoneSystemTimeZoneDidChangeNotification object:nil];
    }
    return self;
}

- (id)initWithCalendarIdentifier:(NSCalendarIdentifier)ident
{
    return [self init];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [cal release];
    [super dealloc];
}

- (NSCalendarIdentifier)calendarIdentifier
{
    return [cal calendarIdentifier];
}

- (void)setLocale:(NSLocale *)locale
{
    [cal setLocale:locale];
}

- (NSLocale *)locale
{
    return [cal locale];
}

- (void)setTimeZone:(NSTimeZone *)tz
{
    [cal setTimeZone:tz];
}

- (NSTimeZone *)timeZone
{
    return [cal timeZone];
}

- (void)setFirstWeekday:(NSUInteger)weekday
{
    [cal setFirstWeekday:weekday];
}

- (NSUInteger)firstWeekday
{
    return [cal firstWeekday];
}

- (void)setMinimumDaysInFirstWeek:(NSUInteger)mdw
{
    [cal setMinimumDaysInFirstWeek:mdw];
}

- (NSUInteger)minimumDaysInFirstWeek
{
    return [cal minimumDaysInFirstWeek];
}

- (NSRange)minimumRangeOfUnit:(NSCalendarUnit)unit
{
    return [cal minimumRangeOfUnit:unit];
}

- (NSRange)maximumRangeOfUnit:(NSCalendarUnit)unit
{
    return [cal maximumRangeOfUnit:unit];
}

- (NSRange)rangeOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:(NSDate *)date
{
    return [cal rangeOfUnit:smaller inUnit:larger forDate:date];
}

- (NSUInteger)ordinalityOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:(NSDate *)date
{
    return [cal ordinalityOfUnit:smaller inUnit:larger forDate:date];
}

- (BOOL)rangeOfUnit:(NSCalendarUnit)unit startDate:(NSDate **)datep interval:(NSTimeInterval *)tip forDate:(NSDate *)date
{
    return [cal rangeOfUnit:unit startDate:datep interval:tip forDate:date];
}

- (NSDate *)dateFromComponents:(NSDateComponents *)comps
{
    return [cal dateFromComponents:comps];
}

- (NSDateComponents *)components:(NSUInteger)unitFlags fromDate:(NSDate *)date
{
    return [cal components:unitFlags fromDate:date];
}

- (NSDate *)dateByAddingComponents:(NSDateComponents *)comps toDate:(NSDate *)date options:(NSUInteger)opts
{
    return [cal dateByAddingComponents:comps toDate:date options:opts];
}

- (NSDateComponents *)components:(NSUInteger)unitFlags fromDate:(NSDate *)startingDate toDate:(NSDate *)resultDate options:(NSUInteger)opts
{
    return [cal components:unitFlags fromDate:startingDate toDate:resultDate options:opts];
}

- (void)_update:(NSNotification *)notif
{
    [cal release];
    cal = [[NSCalendar currentCalendar] retain];
}

@end
