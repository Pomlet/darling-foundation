/*
 * The notification center may hold the last reference to a notification's object or userInfo. When it lets go of
 * them after delivery, the object's -dealloc may itself post a notification, which is delivered as usual instead of
 * hanging the posting thread. A hang ends the test through SIGALRM. Prints PASS or FAIL.
 */
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <unistd.h>

static int failures;
#define CHECK(cond) do { if (!(cond)) { printf("FAIL line %d: %s\n", __LINE__, #cond); failures++; } } while (0)

static int goodbyes;

@interface Announcer : NSObject
@end
@implementation Announcer
- (void) dealloc {
    [[NSNotificationCenter defaultCenter] postNotificationName: @"Goodbye" object: nil];
    [super dealloc];
}
@end

@interface Dropper : NSObject {
@public
    id held;
}
@end
@implementation Dropper
- (void) drop: (NSNotification *) n {
    [held release];
    held = nil;
}
- (void) goodbye: (NSNotification *) n {
    goodbyes++;
}
@end

int main(void) {
    alarm(10);
    @autoreleasepool {
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        Dropper *dropper = [Dropper new];
        [nc addObserver: dropper selector: @selector(drop:) name: @"Drop" object: nil];
        [nc addObserver: dropper selector: @selector(goodbye:) name: @"Goodbye" object: nil];

        // The object's last reference is the notification's
        dropper->held = [Announcer new];
        [nc postNotificationName: @"Drop" object: dropper->held];
        CHECK(goodbyes == 1);

        // The userInfo's, likewise
        @autoreleasepool {
            dropper->held = [Announcer new];
            NSDictionary *info = [[NSDictionary alloc] initWithObjectsAndKeys: dropper->held, @"announcer", nil];
            [nc postNotificationName: @"Drop" object: nil userInfo: info];
            [info release];
        }
        CHECK(goodbyes == 2);

        // Posting keeps working afterwards
        [nc postNotificationName: @"Goodbye" object: nil];
        CHECK(goodbyes == 3);
        [nc removeObserver: dropper];
        [dropper release];

        printf(failures ? "FAIL\n" : "PASS\n");
    }
    return failures != 0;
}
