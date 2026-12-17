#import <Foundation/NSListFormatter.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSLocale.h>
#import <Foundation/NSString.h>
#include <stdlib.h>
#include <unicode/ulistformatter.h>

// Joins the strings with ICU's "and" list pattern of the locale, at full width.
static NSString *joinStrings(NSArray *strings, NSLocale *locale)
{
    UErrorCode status = U_ZERO_ERROR;
    UListFormatter *list = ulistfmt_open([[locale localeIdentifier] UTF8String], &status);
    if (U_FAILURE(status))
        return nil;

    int32_t count = (int32_t)[strings count];
    NSString *joined = [strings componentsJoinedByString:@""];
    UChar *characters = malloc(sizeof(UChar) * ([joined length] + 1));
    const UChar **items = malloc(sizeof(UChar *) * (count + 1));
    int32_t *lengths = malloc(sizeof(int32_t) * (count + 1));
    NSString *result = nil;
    if (characters != NULL && items != NULL && lengths != NULL)
    {
        [joined getCharacters:characters range:NSMakeRange(0, [joined length])];
        int32_t offset = 0;
        for (int32_t i = 0; i < count; i++)
        {
            items[i] = characters + offset;
            lengths[i] = (int32_t)[[strings objectAtIndex:i] length];
            offset += lengths[i];
        }

        // The first call measures the result.
        status = U_ZERO_ERROR;
        int32_t length = ulistfmt_format(list, items, lengths, count, NULL, 0, &status);
        if (status == U_BUFFER_OVERFLOW_ERROR || U_SUCCESS(status))
        {
            UChar *buffer = malloc(sizeof(UChar) * (length + 1));
            status = U_ZERO_ERROR;
            if (buffer != NULL)
                length = ulistfmt_format(list, items, lengths, count, buffer, length + 1, &status);
            if (buffer != NULL && U_SUCCESS(status))
                result = [NSString stringWithCharacters:buffer length:length];
            free(buffer);
        }
    }
    free(characters);
    free(items);
    free(lengths);
    ulistfmt_close(list);
    return result;
}

@implementation NSListFormatter

+ (NSString *)localizedStringByJoiningStrings:(NSArray<NSString *> *)strings
{
    return joinStrings(strings, [NSLocale autoupdatingCurrentLocale]) ?: [strings componentsJoinedByString:@", "];
}

- (instancetype)init
{
    self = [super init];
    if (self != nil)
        _locale = [[NSLocale autoupdatingCurrentLocale] copy];
    return self;
}

- (void)dealloc
{
    [_locale release];
    [_itemFormatter release];
    [super dealloc];
}

- (NSLocale *)locale
{
    return _locale;
}

- (void)setLocale:(NSLocale *)locale
{
    NSLocale *old = _locale;
    _locale = [locale ?: [NSLocale autoupdatingCurrentLocale] copy];
    [old release];
}

- (NSFormatter *)itemFormatter
{
    return _itemFormatter;
}

- (void)setItemFormatter:(NSFormatter *)itemFormatter
{
    NSFormatter *old = _itemFormatter;
    _itemFormatter = [itemFormatter copy];
    [old release];
}

// Each item is written by the item formatter; an item it cannot format, or every item when
// there is none, is written as its description.
- (NSString *)stringFromItems:(NSArray *)items
{
    NSMutableArray *strings = [NSMutableArray arrayWithCapacity:[items count]];
    for (id item in items)
    {
        NSString *string = [_itemFormatter stringForObjectValue:item];
        [strings addObject:string ?: [item description]];
    }
    return joinStrings(strings, _locale);
}

- (NSString *)stringForObjectValue:(id)obj
{
    if (![obj isKindOfClass:[NSArray class]])
        return nil;
    return [self stringFromItems:obj];
}

- (id)copyWithZone:(NSZone *)zone
{
    NSListFormatter *copy = [[[self class] allocWithZone:zone] init];
    [copy setLocale:_locale];
    [copy setItemFormatter:_itemFormatter];
    return copy;
}

@end
