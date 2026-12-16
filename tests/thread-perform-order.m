// Copyright (C) 2026 Lubos Dolezel
//
// Guest test: selectors queued with -performSelectorOnMainThread:withObject:waitUntilDone: are
// performed in the order of the calls, whether they come from another thread or from the main
// thread itself, also when the calls name different modes the run loop runs in, and when one of
// them runs the run loop again; with no modes, the call returns without performing the selector
// (NSObject reference).
#import <Foundation/Foundation.h>

static int failures;

static void report(const char *name, BOOL ok)
{
    printf("%s: %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok)
        failures++;
}

@interface Recorder : NSObject {
@public
    NSMutableArray *order;
    BOOL nest;
}
- (void)record:(NSNumber *)number;
@end

@implementation Recorder
- (id)init
{
    self = [super init];
    order = [[NSMutableArray alloc] init];
    return self;
}

- (void)record:(NSNumber *)number
{
    [order addObject:number];
    if (nest && [number intValue] == 0)
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
}
@end

static BOOL inOrder(Recorder *recorder, int posts)
{
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:5];
    while ([recorder->order count] < posts && [end timeIntervalSinceNow] > 0)
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    if ([recorder->order count] != posts)
        return NO;
    for (int i = 0; i < posts; i++)
        if ([recorder->order[i] intValue] != i)
            return NO;
    return YES;
}

static void post(Recorder *recorder, int posts)
{
    for (int i = 0; i < posts; i++)
        [recorder performSelectorOnMainThread:@selector(record:) withObject:@(i) waitUntilDone:NO];
}

static void postMixingModes(Recorder *recorder, int posts)
{
    NSArray *modes = @[NSDefaultRunLoopMode, @"NSModalPanelRunLoopMode", @"NSEventTrackingRunLoopMode"];
    for (int i = 0; i < posts; i++) {
        if (i % 3 == 0)
            [recorder performSelectorOnMainThread:@selector(record:) withObject:@(i) waitUntilDone:NO];
        else
            [recorder performSelectorOnMainThread:@selector(record:) withObject:@(i) waitUntilDone:NO
                                            modes:i % 3 == 1 ? modes : @[NSDefaultRunLoopMode]];
    }
}

int main(void)
{
    @autoreleasepool {
        const int posts = 300;

        Recorder *fromThread = [[Recorder alloc] init];
        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            post(fromThread, posts);
        });
        report("from another thread", inOrder(fromThread, posts));

        Recorder *fromMain = [[Recorder alloc] init];
        post(fromMain, posts);
        report("from the main thread", inOrder(fromMain, posts));

        Recorder *mixed = [[Recorder alloc] init];
        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            postMixingModes(mixed, posts);
        });
        report("calls naming different modes", inOrder(mixed, posts));

        Recorder *nested = [[Recorder alloc] init];
        nested->nest = YES;
        post(nested, posts);
        report("while the first one runs the run loop", inOrder(nested, posts));

        Recorder *noModes = [[Recorder alloc] init];
        dispatch_semaphore_t returned = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            [noModes performSelectorOnMainThread:@selector(record:) withObject:@0 waitUntilDone:YES modes:@[]];
            dispatch_semaphore_signal(returned);
        });
        BOOL done = dispatch_semaphore_wait(returned, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0;
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
        report("no modes", done && [noModes->order count] == 0);
    }
    printf(failures ? "FAILED\n" : "OK\n");
    return failures != 0;
}
