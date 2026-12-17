// CFLAGS: -framework Foundation
//
// -performSelector:withObject:afterDelay:inModes: fires once in every listed mode, including NSRunLoopCommonModes,
// whose timers run in each common mode such as NSDefaultRunLoopMode. Exits non-zero on failure.
#import <Foundation/Foundation.h>
#include <stdio.h>

static int failures;

@interface Counter : NSObject {
@public
    int fired;
}
- (void)fire;
@end

@implementation Counter
- (void)fire
{
    fired++;
}
@end

static void spin(NSString *mode, NSTimeInterval seconds)
{
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while ([until timeIntervalSinceNow] > 0)
        [[NSRunLoop currentRunLoop] runMode:mode beforeDate:until];
}

static void expectFired(const char *what, Counter *counter, int want)
{
    if (counter->fired != want)
    {
        printf("FAIL %s: fired %d times, want %d\n", what, counter->fired, want);
        failures++;
    }
}

int main(void)
{
    @autoreleasepool {
        // Keeps the run loop from finishing while no timer is scheduled.
        [[NSRunLoop currentRunLoop] addPort:[NSPort port] forMode:NSRunLoopCommonModes];

        Counter *common = [[Counter new] autorelease];
        [common performSelector:@selector(fire) withObject:nil afterDelay:0 inModes:@[ NSRunLoopCommonModes ]];
        spin(NSDefaultRunLoopMode, 0.3);
        expectFired("zero delay in the common modes", common, 1);

        Counter *delayed = [[Counter new] autorelease];
        [delayed performSelector:@selector(fire) withObject:nil afterDelay:0.05 inModes:@[ NSRunLoopCommonModes ]];
        spin(NSDefaultRunLoopMode, 0.4);
        expectFired("short delay in the common modes", delayed, 1);

        Counter *twoModes = [[Counter new] autorelease];
        [twoModes performSelector:@selector(fire) withObject:nil afterDelay:0.05
                          inModes:@[ NSDefaultRunLoopMode, @"OtherMode" ]];
        spin(@"OtherMode", 0.2);
        spin(NSDefaultRunLoopMode, 0.2);
        expectFired("two modes", twoModes, 1);

        Counter *other = [[Counter new] autorelease];
        [other performSelector:@selector(fire) withObject:nil afterDelay:0 inModes:@[ @"OtherMode" ]];
        spin(NSDefaultRunLoopMode, 0.2);
        expectFired("a mode that does not run", other, 0);
    }
    printf(failures ? "FAIL (%d)\n" : "DELAYED PERFORM MODES PASS\n", failures);
    return failures != 0;
}
