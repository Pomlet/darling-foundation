/*
 Copyright (C) 2026 Lubos Dolezel

 Licensed under the MIT license, the same as the rest of this project.
*/
// predicateWithFormat: substitutes printf-style numeric specifiers: every integer conversion with its
// length modifiers, and the floating-point conversions. Unknown specifiers raise.
#import <Foundation/Foundation.h>
#include <stdio.h>

static int failures;

#define CHECK(cond) do { if (!(cond)) { printf("FAIL line %d: %s\n", __LINE__, #cond); failures++; } } while (0)

static BOOL matches(NSPredicate *predicate, id object) { return [predicate evaluateWithObject:object]; }

int main(void) {
    @autoreleasepool {
        NSDictionary *item = @{ @"count": @7, @"bytes": @(5000000000LL), @"ratio": @0.5, @"name": @"seven" };

        CHECK(matches([NSPredicate predicateWithFormat:@"count == %u", 7u], item));
        CHECK(matches([NSPredicate predicateWithFormat:@"count == %i", 7], item));
        CHECK(matches([NSPredicate predicateWithFormat:@"count == %hd", (short)7], item));
        CHECK(matches([NSPredicate predicateWithFormat:@"count == %x", 7u], item));
        CHECK(matches([NSPredicate predicateWithFormat:@"bytes == %ld", 5000000000L], item));
        CHECK(matches([NSPredicate predicateWithFormat:@"bytes == %lld", 5000000000LL], item));
        CHECK(matches([NSPredicate predicateWithFormat:@"bytes == %llu", 5000000000ULL], item));
        CHECK(matches([NSPredicate predicateWithFormat:@"bytes == %qd", 5000000000LL], item));
        CHECK(matches([NSPredicate predicateWithFormat:@"bytes == %zu", (size_t)5000000000ULL], item));
        CHECK(matches([NSPredicate predicateWithFormat:@"ratio == %f", 0.5], item));
        CHECK(matches([NSPredicate predicateWithFormat:@"ratio == %lf", 0.5], item));
        CHECK(matches([NSPredicate predicateWithFormat:@"ratio == %g", 0.5], item));

        // Arguments after a numeric specifier stay aligned.
        CHECK(matches([NSPredicate predicateWithFormat:@"count == %u AND bytes == %llu AND name == %@", 7u, 5000000000ULL, @"seven"], item));
        CHECK(!matches([NSPredicate predicateWithFormat:@"count == %u AND name == %@", 8u, @"seven"], item));

        BOOL raised = NO;
        @try {
            [NSPredicate predicateWithFormat:@"count == %y", 7];
        } @catch (NSException *exception) {
            raised = [[exception name] isEqualToString:NSInvalidArgumentException];
        }
        CHECK(raised);
    }
    if (failures == 0)
        printf("PASS\n");
    return failures != 0;
}
