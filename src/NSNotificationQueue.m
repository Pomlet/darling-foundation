//
//  NSNotificationQueue.m
//  Foundation
//
//  Copyright (c) 2014 Apportable. All rights reserved.
//

#import <Foundation/NSNotificationQueue.h>
#import <Foundation/NSRunLoop.h>
#import <Foundation/NSThread.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSString.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSNotification.h>
#import <Foundation/NSValue.h>

static NSString *NSDefaultNotificationQueue = @"NSDefaultNotificationQueue";

@implementation NSNotificationQueue

+ (id)defaultQueue
{
    NSMutableDictionary *tls = [[NSThread currentThread] threadDictionary];
    NSNotificationQueue *queue = [tls objectForKey:NSDefaultNotificationQueue];
    if (queue == nil)
    {
        queue = [[NSNotificationQueue alloc] init];
        [tls setObject:queue forKey:NSDefaultNotificationQueue];
        [queue release];
    }
    return queue;
}

- (id)init
{
    return [self initWithNotificationCenter:[NSNotificationCenter defaultCenter]];
}

- (id)initWithNotificationCenter:(NSNotificationCenter *)notificationCenter
{
    self = [super init];
    if (self)
    {
        _notificationCenter = [(notificationCenter ?: [NSNotificationCenter defaultCenter]) retain];
        _asapQueue = [[NSMutableArray alloc] init];
        _asapObs = nil;
        _idleQueue = [[NSMutableArray alloc] init];
        _idleObs = nil;
    }
    return self;
}

- (void)dealloc
{
    [self _flushNotificationQueue];
    [_notificationCenter release];
    [super dealloc];
}

- (void)enqueueNotification:(NSNotification *)notification postingStyle:(NSPostingStyle)postingStyle
{
    [self enqueueNotification:notification postingStyle:postingStyle coalesceMask:NSNotificationCoalescingOnName | NSNotificationCoalescingOnSender forModes:@[NSDefaultRunLoopMode]];
}

static void removePendingNotification(NSMutableArray *queue, NSUInteger index)
{
    NSMutableDictionary *entry = [[queue objectAtIndex:index] retain];
    CFRunLoopObserverRef observer = [[entry objectForKey:@"observer"] pointerValue];
    [entry removeObjectForKey:@"observer"];
    [queue removeObjectAtIndex:index];
    if (observer != NULL)
    {
        // The pending entry owns the observer's create reference. Invalidation
        // releases its context, including the retained notification and sender.
        CFRunLoopObserverInvalidate(observer);
        CFRelease(observer);
    }
    [entry release];
}

static BOOL coalesceNotification(NSNotification *notification, NSUInteger coalesceMask, NSMutableArray *array, BOOL remove)
{
    if (coalesceMask == NSNotificationNoCoalescing)
    {
        return NO;
    }

    NSString *name = notification.name;
    id object = notification.object;
    BOOL found = NO;
    for (NSUInteger index = [array count]; index > 0;)
    {
        NSDictionary *entry = [array objectAtIndex:--index];
        NSNotification *notif = [entry objectForKey:@"notification"];
        if ((coalesceMask & NSNotificationCoalescingOnName) &&
            ![notif.name isEqualToString:name])
        {
            continue;
        }
        if ((coalesceMask & NSNotificationCoalescingOnSender) &&
            notif.object != object) // not-a-bug: no isEqual is called here.
        {
            continue;
        }

        if (remove)
        {
            removePendingNotification(array, index);
            found = YES;
        }
        else
        {
            return YES;
        }
    }

    return found;
}

static void postNotification(CFRunLoopObserverRef observer, CFRunLoopActivity activity, void *info)
{
    NSDictionary *context = [(NSDictionary *)info retain];
    NSMutableArray *queue = [context objectForKey:@"notifications"];
    NSNotificationCenter *center = [context objectForKey:@"center"];
    NSDictionary *entry = [context objectForKey:@"entry"];
    NSUInteger index = [queue indexOfObjectIdenticalTo:entry];
    if (index == NSNotFound)
    {
        [context release];
        return;
    }

    // Each observer belongs to one pending item and its requested modes.
    // Remove that item before observers can cancel or enqueue notifications.
    NSNotification *notification = [[entry objectForKey:@"notification"] retain];
    @try
    {
        removePendingNotification(queue, index);
        [center postNotification:notification];
    }
    @finally
    {
        [notification release];
        [context release];
    }
}

- (void)enqueueNotification:(NSNotification *)notification postingStyle:(NSPostingStyle)postingStyle coalesceMask:(NSUInteger)coalesceMask forModes:(NSArray *)modes
{
    if (modes == nil)
    {
        modes = @[NSDefaultRunLoopMode];
    }

    if (_asapQueue == nil)
    {
        _asapQueue = [[NSMutableArray alloc] init];
    }

    if (_idleQueue == nil)
    {
        _idleQueue = [[NSMutableArray alloc] init];
    }

    switch (postingStyle)
    {
        case NSPostWhenIdle:
            if (coalesceNotification(notification, coalesceMask, _asapQueue, NO) ||
                coalesceNotification(notification, coalesceMask, _idleQueue, NO))
            {
                return;
            }
            break;
        case NSPostASAP:
            coalesceNotification(notification, coalesceMask, _idleQueue, YES);
            if (coalesceNotification(notification, coalesceMask, _asapQueue, NO))
            {
                return;
            }
            break;
        case NSPostNow:
            coalesceNotification(notification, coalesceMask, _asapQueue, YES);
            coalesceNotification(notification, coalesceMask, _idleQueue, YES);
            break;
    }

    CFRunLoopObserverRef observer = NULL;
    CFRunLoopRef rl = CFRunLoopGetCurrent();
    CFIndex order = 0;
    NSMutableDictionary *entry = nil;
    if (postingStyle != NSPostNow)
    {
        NSArray *pending = postingStyle == NSPostWhenIdle ? _idleQueue : _asapQueue;
        NSDictionary *last = [pending lastObject];
        // Common-mode observers can be installed in set order. Preserve FIFO
        // with an order that increases among this queue's pending items.
        order = last ? [[last objectForKey:@"order"] integerValue] + 1 : 0;
        entry = [NSMutableDictionary dictionaryWithObjectsAndKeys:
            notification, @"notification", @(order), @"order", nil];
    }
    CFRunLoopObserverContext ctx = {
        .version = 0,
        .retain = &CFRetain,
        .release = &CFRelease,
        .copyDescription = &CFCopyDescription
    };
    switch (postingStyle)
    {
        case NSPostWhenIdle:
            ctx.info = @{@"notifications": _idleQueue, @"center": _notificationCenter, @"entry": entry};
            [_idleQueue addObject:entry];
            observer = CFRunLoopObserverCreate(kCFAllocatorDefault, kCFRunLoopBeforeWaiting, false, order, &postNotification, &ctx);
            [entry setObject:[NSValue valueWithPointer:observer] forKey:@"observer"];
            for (NSString *mode in modes)
            {
                CFRunLoopAddObserver(rl, observer, (CFStringRef)mode);
            }
            break;
        case NSPostASAP:
            ctx.info = @{@"notifications": _asapQueue, @"center": _notificationCenter, @"entry": entry};
            [_asapQueue addObject:entry];
            observer = CFRunLoopObserverCreate(kCFAllocatorDefault, kCFRunLoopAllActivities, false, order, &postNotification, &ctx);
            [entry setObject:[NSValue valueWithPointer:observer] forKey:@"observer"];
            for (NSString *mode in modes)
            {
                CFRunLoopAddObserver(rl, observer, (CFStringRef)mode);
            }
            break;
        case NSPostNow:
            [_notificationCenter postNotification:notification];
            break;
    }
}

- (void)dequeueNotificationsMatching:(NSNotification *)notification coalesceMask:(NSUInteger)coalesceMask
{
    coalesceNotification(notification, coalesceMask, _asapQueue, YES);
    coalesceNotification(notification, coalesceMask, _idleQueue, YES);
}


- (void)_flushNotificationQueue
{
    while ([_asapQueue count])
    {
        removePendingNotification(_asapQueue, [_asapQueue count] - 1);
    }
    while ([_idleQueue count])
    {
        removePendingNotification(_idleQueue, [_idleQueue count] - 1);
    }
    [_asapQueue release];
    [_idleQueue release];
    _asapQueue = nil;
    _idleQueue = nil;
}


@end
