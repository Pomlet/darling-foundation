// Copyright (C) 2026 Lubos Dolezel
//
// Guest test: -[NSString dataUsingEncoding:] returns an external representation. For
// NSUnicodeStringEncoding and NSUTF32StringEncoding, whose byte order is not part of the encoding, the
// data starts with a byte order mark, as Core Foundation inserts into a Unicode external representation
// (https://developer.apple.com/library/archive/documentation/CoreFoundation/Conceptual/CFStrings/Articles/ExternalReps.html).
// Encodings with a byte order, UTF-8 and ASCII get none. The data reads back to the same string.
#import <Foundation/Foundation.h>

static int failures;

static void report(const char *name, BOOL ok)
{
    printf("%s: %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok)
        failures++;
}

static BOOL startsWith(NSData *data, const uint8_t *bytes, NSUInteger length)
{
    return [data length] >= length && memcmp([data bytes], bytes, length) == 0;
}

int main(void)
{
    @autoreleasepool {
        NSString *string = @"ab";
        static const uint8_t bom16le[] = {0xff, 0xfe}, bom16be[] = {0xfe, 0xff};
        static const uint8_t bom32le[] = {0xff, 0xfe, 0, 0}, bom32be[] = {0, 0, 0xfe, 0xff};

        NSData *unicode = [string dataUsingEncoding: NSUnicodeStringEncoding];
        report("Unicode data starts with a byte order mark",
               [unicode length] == 6 && (startsWith(unicode, bom16le, 2) || startsWith(unicode, bom16be, 2)));
        report("Unicode data reads back",
               [[[[NSString alloc] initWithData: unicode encoding: NSUnicodeStringEncoding] autorelease] isEqual: string]);

        NSData *utf32 = [string dataUsingEncoding: NSUTF32StringEncoding];
        report("UTF-32 data starts with a byte order mark",
               [utf32 length] == 12 && (startsWith(utf32, bom32le, 4) || startsWith(utf32, bom32be, 4)));
        report("UTF-32 data reads back",
               [[[[NSString alloc] initWithData: utf32 encoding: NSUTF32StringEncoding] autorelease] isEqual: string]);

        report("UTF-16LE data has no byte order mark",
               [[string dataUsingEncoding: NSUTF16LittleEndianStringEncoding] isEqual: [NSData dataWithBytes: "a\0b\0" length: 4]]);
        report("UTF-16BE data has no byte order mark",
               [[string dataUsingEncoding: NSUTF16BigEndianStringEncoding] isEqual: [NSData dataWithBytes: "\0a\0b" length: 4]]);
        report("UTF-8 data has no byte order mark",
               [[string dataUsingEncoding: NSUTF8StringEncoding] isEqual: [NSData dataWithBytes: "ab" length: 2]]);
        report("ASCII data has no byte order mark",
               [[string dataUsingEncoding: NSASCIIStringEncoding] isEqual: [NSData dataWithBytes: "ab" length: 2]]);
    }
    return failures != 0;
}
