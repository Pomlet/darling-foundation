// NSListFormatter joins items with the locale's list pattern (CLDR "standard" list patterns).
#import <Foundation/Foundation.h>
#include <stdlib.h>

static void expect(BOOL condition, NSString *message)
{
    if (!condition)
    {
        NSLog(@"FAIL: %@", message);
        exit(1);
    }
}

int main(void)
{
    @autoreleasepool
    {
        NSListFormatter *formatter = [[[NSListFormatter alloc] init] autorelease];
        expect(formatter.locale != nil, @"default locale");
        expect(formatter.itemFormatter == nil, @"no default item formatter");

        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US"];
        expect([[formatter stringFromItems:@[ @"A", @"B", @"C" ]] isEqualToString:@"A, B, and C"], @"three items");
        expect([[formatter stringFromItems:@[ @"A", @"B" ]] isEqualToString:@"A and B"], @"two items");
        expect([[formatter stringFromItems:@[ @"A" ]] isEqualToString:@"A"], @"one item");
        expect([[formatter stringFromItems:@[]] isEqualToString:@""], @"no items");
        expect([[formatter stringForObjectValue:@[ @"A", @"B" ]] isEqualToString:@"A and B"], @"stringForObjectValue: with an array");
        expect([formatter stringForObjectValue:@"A"] == nil, @"stringForObjectValue: with a non-array");
        expect([[formatter stringFromItems:@[ @1, @2 ]] isEqualToString:@"1 and 2"], @"items without an item formatter use their description");

        NSNumberFormatter *percent = [[[NSNumberFormatter alloc] init] autorelease];
        percent.numberStyle = NSNumberFormatterPercentStyle;
        percent.locale = formatter.locale;
        formatter.itemFormatter = percent;
        expect([[formatter stringFromItems:@[ @0.5, @1 ]] isEqualToString:@"50% and 100%"], @"item formatter");

        NSListFormatter *copy = [[formatter copy] autorelease];
        expect([copy.locale.localeIdentifier isEqualToString:@"en_US"], @"copy keeps the locale");
        expect(copy.itemFormatter != nil, @"copy keeps the item formatter");

        formatter.itemFormatter = nil;
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"de_DE"];
        expect([[formatter stringFromItems:@[ @"A", @"B", @"C" ]] isEqualToString:@"A, B und C"], @"German list");

        formatter.locale = nil;
        expect(formatter.locale != nil, @"a nil locale resets to the current locale");

        expect([NSListFormatter localizedStringByJoiningStrings:@[ @"A", @"B" ]].length > 2, @"localizedStringByJoiningStrings:");
    }
    NSLog(@"PASS");
    return 0;
}
