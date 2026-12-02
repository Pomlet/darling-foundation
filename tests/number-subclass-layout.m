// Copyright (C) 2026 Lubos Dolezel
//
// Pomlet guest test: NSNumber has no instance variables, as on macOS, so a subclass's
// storage starts right after isa. NSDecimalNumber relies on that; when NSNumber's value accessors
// were synthesized as properties, every decimal number read as 0, and with it -[NSScanner scanDouble:]
// and NSRectFromString, which nib windows use for their frames.
#import <Foundation/Foundation.h>
#include <objc/runtime.h>

static int failures;
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #c); failures++; } } while (0)

int main(void) {
    @autoreleasepool {
        unsigned count = 0;
        free(class_copyIvarList([NSNumber class], &count));
        CHECK(count == 0);
        CHECK(class_getInstanceSize([NSNumber class]) == class_getInstanceSize([NSObject class]));

        CHECK([[NSDecimalNumber decimalNumberWithMantissa:2005 exponent:-1 isNegative:NO] doubleValue] == 200.5);
        CHECK([[NSDecimalNumber decimalNumberWithString:@"-12.25"] doubleValue] == -12.25);
        CHECK([[[NSDecimalNumber decimalNumberWithString:@"200.5"] stringValue] isEqualToString:@"200.5"]);

        double value = 0;
        NSScanner *scanner = [NSScanner scannerWithString:@" 1120.5x"];
        CHECK([scanner scanDouble:&value] && value == 1120.5 && [scanner scanLocation] == 7);

        CHECK(NSEqualRects(NSRectFromString(@"{{200, 300}, {1120, 720}}"), NSMakeRect(200, 300, 1120, 720)));
        CHECK(NSEqualSizes(NSSizeFromString(@"{1120, 720}"), NSMakeSize(1120, 720)));
        CHECK(NSEqualPoints(NSPointFromString(@"{-2.5, 3}"), NSMakePoint(-2.5, 3)));
    }
    if (failures) return 1;
    printf("PASS\n");
    return 0;
}
