//
//  NSFormatter.m
//  Foundation
//
//  Copyright (c) 2014 Apportable. All rights reserved.
//

#import <Foundation/NSFormatter.h>
#import <Foundation/NSException.h>
#import <Foundation/NSRaise.h>
#import <Foundation/NSDate.h>
#import <Foundation/NSString.h>
#import "NSObjectInternal.h"
#import "NSFormatterInternal.h"
#import <Foundation/NSDictionary.h>
#import <Foundation/FoundationErrors.h>

NSError *_NSFormatterInvalidValueError(NSString *string)
{
    NSString *description = [NSString stringWithFormat:@"The value \u201c%@\u201d is invalid.", string];
    return [NSError errorWithDomain:NSCocoaErrorDomain code:NSFormattingError
                           userInfo:@{NSLocalizedDescriptionKey: description}];
}

@implementation NSFormatter

- (NSString *)stringForObjectValue:(id)obj
{
    NSRequestConcreteImplementation();
    return nil;
}

- (NSAttributedString *)attributedStringForObjectValue:(id)obj withDefaultAttributes:(NSDictionary *)attrs
{
    return nil;
}

- (NSString *)editingStringForObjectValue:(id)obj
{
    return [self stringForObjectValue:obj];
}

- (BOOL)getObjectValue:(out id *)obj forString:(NSString *)string errorDescription:(out NSString **)error
{
    NSRequestConcreteImplementation();
    return NO;
}

- (BOOL)isPartialStringValid:(NSString *)partialString newEditingString:(NSString **)newString
            errorDescription:(NSString **)error
{
    return YES;
}

- (BOOL)isPartialStringValid:(NSString **)partialStringPtr proposedSelectedRange:(NSRangePointer)proposedSelRangePtr
              originalString:(NSString *)origString originalSelectedRange:(NSRange)origSelRange errorDescription:(NSString **)error
{
    NSString *editingString = nil;
    BOOL success = [self isPartialStringValid:*partialStringPtr newEditingString:&editingString errorDescription:error];
    if (success)
    {
        return YES;
    }

    if (editingString != nil && proposedSelRangePtr != NULL)
    {
        proposedSelRangePtr->location = [editingString length];
        proposedSelRangePtr->length = 0;
    }

    return success;
}

- (id)initWithCoder:(NSCoder *)aDecoder
{
    return self;
}

- (void)encodeWithCoder:(NSCoder *)aCoder
{
    return;
}

- (id)copyWithZone:(NSZone *)zone
{
    return [self retain];
}

@end

@interface NSRelativeDateTimeFormatter : NSFormatter {
    NSInteger _dateTimeStyle;
    NSInteger _unitsStyle;
    NSUInteger _formattingContext;
    id _calendar;
    id _locale;
}
- (NSString *)localizedStringForDate:(NSDate *)date relativeToDate:(NSDate *)referenceDate;
- (NSString *)localizedStringFromTimeInterval:(NSTimeInterval)timeInterval;
@end

@implementation NSRelativeDateTimeFormatter

- (void)dealloc {
    [_calendar release];
    [_locale release];
    [super dealloc];
}

- (NSInteger)dateTimeStyle { return _dateTimeStyle; }
- (void)setDateTimeStyle:(NSInteger)value { _dateTimeStyle = value; }
- (NSInteger)unitsStyle { return _unitsStyle; }
- (void)setUnitsStyle:(NSInteger)value { _unitsStyle = value; }
- (NSUInteger)formattingContext { return _formattingContext; }
- (void)setFormattingContext:(NSUInteger)value { _formattingContext = value; }
- (id)calendar { return _calendar; }
- (void)setCalendar:(id)value {
    if (_calendar != value) {
        [_calendar release];
        _calendar = [value retain];
    }
}
- (id)locale { return _locale; }
- (void)setLocale:(id)value {
    if (_locale != value) {
        [_locale release];
        _locale = [value retain];
    }
}

- (NSString *)localizedStringFromTimeInterval:(NSTimeInterval)interval {
    BOOL future = interval > 0;
    double magnitude = future ? interval : -interval;
    NSInteger value;
    NSString *unit;
    if (magnitude < 45) {
        if (magnitude < 0.5)
            return @"now";
        value = (NSInteger)(magnitude + 0.5);
        unit = value == 1 ? @"second" : @"seconds";
    } else if (magnitude < 2700) {
        value = (NSInteger)(magnitude / 60.0 + 0.5);
        unit = value == 1 ? @"minute" : @"minutes";
    } else if (magnitude < 79200) {
        value = (NSInteger)(magnitude / 3600.0 + 0.5);
        unit = value == 1 ? @"hour" : @"hours";
    } else {
        value = (NSInteger)(magnitude / 86400.0 + 0.5);
        unit = value == 1 ? @"day" : @"days";
    }
    return future ? [NSString stringWithFormat:@"in %ld %@", (long)value, unit]
                  : [NSString stringWithFormat:@"%ld %@ ago", (long)value, unit];
}

- (NSString *)localizedStringForDate:(NSDate *)date relativeToDate:(NSDate *)referenceDate {
    return [self localizedStringFromTimeInterval:[date timeIntervalSinceDate:referenceDate]];
}

- (NSString *)stringForObjectValue:(id)object {
    return [object isKindOfClass:[NSDate class]]
        ? [self localizedStringForDate:object relativeToDate:[NSDate date]] : nil;
}

@end
