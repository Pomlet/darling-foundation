/*
 * Copyright (C) 2026 Lubos Dolezel
 *
 * -[NSNotificationCenter postNotification:] delivers to the observers registered for the name,
 * for any name, for the object or for any object, in registration order, and removal by observer, name, object or
 * token removes exactly the matching registrations. Posting and removing cost does not grow with the number of
 * unrelated registrations (20,000 of them here). Prints PASS or FAIL.
 */
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <time.h>

static int failures;
#define CHECK(cond) do { if (!(cond)) { printf("FAIL line %d: %s\n", __LINE__, #cond); failures++; } } while (0)

static NSMutableString *log_;

@interface Recorder : NSObject {
@public
    char tag;
}
@end
@implementation Recorder
- (void)note:(NSNotification *)note { [log_ appendFormat:@"%c", tag]; }
@end

static Recorder *recorder(char tag)
{
    Recorder *r = [[Recorder alloc] init];
    r->tag = tag;
    return r;
}

static NSString *posted(NSNotificationCenter *center, NSString *name, id object)
{
    [log_ setString:@""];
    [center postNotificationName:name object:object];
    return [[log_ copy] autorelease];
}

static double now(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

int main(void)
{
    @autoreleasepool {
        log_ = [[NSMutableString alloc] init];
        NSNotificationCenter *center = [[NSNotificationCenter alloc] init];
        NSObject *x = [[NSObject alloc] init], *y = [[NSObject alloc] init];
        Recorder *a = recorder('a'), *b = recorder('b'), *c = recorder('c'), *d = recorder('d'), *e = recorder('e');

        // Specific names, any name and objects interleave in registration order.
        [center addObserver:a selector:@selector(note:) name:@"N" object:nil];
        [center addObserver:b selector:@selector(note:) name:nil object:nil];
        [center addObserver:c selector:@selector(note:) name:@"N" object:x];
        [center addObserver:d selector:@selector(note:) name:@"M" object:nil];
        [center addObserver:e selector:@selector(note:) name:nil object:y];
        [center addObserver:a selector:@selector(note:) name:@"N" object:nil];
        id token = [center addObserverForName:@"N" object:nil queue:nil usingBlock:^(NSNotification *note) {
            [log_ appendString:@"t"];
        }];
        CHECK([posted(center, @"N", nil) isEqualToString:@"abat"]);
        CHECK([posted(center, @"N", x) isEqualToString:@"abcat"]);
        CHECK([posted(center, @"N", y) isEqualToString:@"abeat"]);
        CHECK([posted(center, @"M", nil) isEqualToString:@"bd"]);
        CHECK([posted(center, @"Other", y) isEqualToString:@"be"]);
        // A name equal to a registered one, but another string object.
        CHECK([posted(center, [NSMutableString stringWithString:@"N"], nil) isEqualToString:@"abat"]);

        // Removal by name, object, observer and token.
        [center removeObserver:a name:@"N" object:x];
        CHECK([posted(center, @"N", nil) isEqualToString:@"abat"]);
        [center removeObserver:a name:@"M" object:nil];
        CHECK([posted(center, @"N", nil) isEqualToString:@"abat"]);
        [center removeObserver:c name:nil object:y];
        CHECK([posted(center, @"N", x) isEqualToString:@"abcat"]);
        [center removeObserver:c name:@"N" object:x];
        CHECK([posted(center, @"N", x) isEqualToString:@"abat"]);
        [center removeObserver:b name:@"N" object:nil];
        CHECK([posted(center, @"N", nil) isEqualToString:@"abat"]);
        [center removeObserver:a];
        CHECK([posted(center, @"N", y) isEqualToString:@"bet"]);
        [center removeObserver:token];
        CHECK([posted(center, @"N", y) isEqualToString:@"be"]);
        [center removeObserver:b];
        [center removeObserver:e];
        CHECK([posted(center, @"N", y) isEqualToString:@""]);
        CHECK([posted(center, @"M", nil) isEqualToString:@"d"]);

        // A name registered again after all its observers were removed.
        [center removeObserver:d];
        [center addObserver:d selector:@selector(note:) name:@"M" object:nil];
        CHECK([posted(center, @"M", nil) isEqualToString:@"d"]);

        // Unrelated registrations do not slow posting or removal down.
        enum { MANY = 20000, POSTS = 20000 };
        NSMutableArray *others = [NSMutableArray array];
        for (int i = 0; i < MANY; i++) {
            Recorder *r = recorder('o');
            [others addObject:r];
            [r release];
            [center addObserver:r selector:@selector(note:) name:[NSString stringWithFormat:@"Other%d", i] object:nil];
        }
        double start = now();
        for (int i = 0; i < POSTS; i++)
            [center postNotificationName:@"M" object:nil];
        double posting = now() - start;
        CHECK([log_ length] == POSTS + 1);
        start = now();
        for (Recorder *r in others)
            [center removeObserver:r];
        double removing = now() - start;
        printf("%d posts in %.3f s, %d removals in %.3f s\n", POSTS, posting, MANY, removing);
        CHECK(posting < 1.0);
        CHECK(removing < 1.0);
        CHECK([posted(center, @"Other7", nil) isEqualToString:@""]);
        CHECK([posted(center, @"M", nil) isEqualToString:@"d"]);
    }
    if (failures == 0)
        printf("PASS\n");
    return failures != 0;
}
