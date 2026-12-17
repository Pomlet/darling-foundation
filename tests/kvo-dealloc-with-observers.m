/*
 * Since macOS 10.13 an object that notifies automatically may be deallocated while observers are
 * still registered with it: the observances go away with it. A later object, even one at the same
 * address, starts without observers.
 * Evidence: Foundation release notes for macOS 10.13, "Relaxed Key-Value Observing Unregistration
 * Requirements".
 */
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <stdio.h>

@interface Item : NSObject
@property int count;
@end

@implementation Item
@end

@interface Own : Item {
    void *_observationInfo;
}
@end

@implementation Own
- (void *)observationInfo { return _observationInfo; }
- (void)setObservationInfo:(void *)value { _observationInfo = value; }
@end

@interface Watcher : NSObject
@property int notifications;
@end

@implementation Watcher
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    self.notifications++;
}
@end

static int failures;

static void check(Class cls) {
    Watcher *watcher = [Watcher new];
    void *address = NULL;
    @autoreleasepool {
        Item *item = [cls new];
        address = item;
        [item addObserver: watcher forKeyPath: @"count" options: 0 context: NULL];
        item.count = 1;
        [item release];
    }

    int reused = 0;
    NSMutableArray *later = [NSMutableArray array];
    for (int i = 0; i < 4096 && !reused; i++) {
        Item *next = [[cls new] autorelease];
        [later addObject: next];
        if ((void *) next != address)
            continue;
        reused = 1;
        if ([next observationInfo] != NULL) {
            printf("FAIL %s at the same address inherited observation info\n", class_getName(cls));
            failures++;
        }
        next.count = 2;
    }

    if (watcher.notifications != 1) {
        printf("FAIL %s: %d notifications, expected 1\n", class_getName(cls), watcher.notifications);
        failures++;
    }
    printf("%s: address %s\n", class_getName(cls), reused ? "reused" : "not reused");
    [watcher release];
}

int main(void) {
    @autoreleasepool {
        check([Item class]);
        check([Own class]);
    }
    printf(failures ? "FAIL (%d)\n" : "KVO DEALLOC WITH OBSERVERS PASS\n", failures);
    return failures != 0;
}
