//
//  NSNotificationCenter.m
//  Foundation
//
//  Copyright (c) 2014 Apportable. All rights reserved.
//

#import <Foundation/NSNotification.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSString.h>
#import <Foundation/NSOperation.h>
#import <CoreFoundation/CFNotificationCenter.h>
#import "NSNotificationInternal.h"
#import <dispatch/dispatch.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <stdio.h>

extern id objc_initWeakOrNil(id *location, id value);
extern id objc_loadWeakRetained(id *location) NS_RETURNS_RETAINED;
extern void objc_destroyWeak(id *location);
extern bool _objc_rootIsDeallocating(id obj);

typedef NS_ENUM(NSUInteger, OrielNotificationObserverStorage) {
    OrielNotificationObserverBlock,
    OrielNotificationObserverWeak,
    OrielNotificationObserverLegacyRaw,
};

@interface _NSNotificationObserver : NSObject
{
	id _observer;
	SEL _selector;
	NSString* _name;
	id _object;
	NSOperationQueue* _queue;
	void (^_block)(NSNotification *note);

    OrielNotificationObserverStorage _storage;
@private
    const void *_observerIdentity;
}

@property (nonatomic, readonly) id observer;
@property (nonatomic, readonly) SEL selector;
@property (nonatomic, readonly) NSString *name;
@property (nonatomic, readonly) id object;
@property (nonatomic, readonly) NSOperationQueue *queue;
@property (nonatomic, readonly) void (^block)(NSNotification *note);

- (id)initWithObserver:(id)observer selector:(SEL)selector name:(NSString *)name object:(id)object queue:(NSOperationQueue *)queue block:(void (^)(NSNotification *note))block;
- (BOOL)matchesObserver:(id)observer;
- (BOOL)postNotification:(NSNotification *)notification;
@end

@implementation _NSNotificationObserver

@synthesize selector = _selector;
@synthesize name = _name;
@synthesize object = _object;
@synthesize queue = _queue;
@synthesize block = _block;

- (id)initWithObserver:(id)observer selector:(SEL)selector name:(NSString *)name object:(id)object queue:(NSOperationQueue *)queue block:(void (^)(NSNotification *note))block
{
    self = [super init];
    if (self)
    {
        if (block != NULL)
        {
            _storage = OrielNotificationObserverBlock;
        }
        else if (objc_initWeakOrNil(&_observer, observer) != nil || observer == nil)
        {
            _storage = OrielNotificationObserverWeak;
        }
        else if (_objc_rootIsDeallocating(observer))
        {
            // Never register an object that is already deallocating.
            [self release];
            return nil;
        }
        else
        {
            // A live object may reject weak storage. Preserve its existing raw
            // behavior; this branch cannot make callbacks after deallocation safe.
            _storage = OrielNotificationObserverLegacyRaw;
            _observer = observer;
        }

        // Identity is removal bookkeeping only; it is never retained or dereferenced.
        _observerIdentity = observer;
        _selector = selector;
        _name = [name copy];
        _object = object;
        _queue = [queue retain];
        _block = Block_copy(block);
    }
    return self;
}

- (void)dealloc
{
    if (_storage == OrielNotificationObserverWeak)
    {
        objc_destroyWeak(&_observer);
    }

    [_name release];
    [_queue release];
    [_block release];
    [super dealloc];
}

- (id)observer
{
    if (_storage == OrielNotificationObserverWeak)
    {
        return [objc_loadWeakRetained(&_observer) autorelease];
    }
    return _observer;
}

- (BOOL)matchesObserver:(id)observer
{
    if (self == observer)
    {
        return YES;
    }
    if (_storage == OrielNotificationObserverWeak)
    {
        if (observer != nil)
        {
            return _observerIdentity == observer;
        }

        // Preserve nil-removal behavior for zeroed registrations.
        id registered = objc_loadWeakRetained(&_observer);
        BOOL matches = registered == nil;
        [registered release];
        return matches;
    }
    return _storage == OrielNotificationObserverLegacyRaw && _observer == observer;
}

- (BOOL)postNotification:(NSNotification *)notif
{
    if (_queue != nil && _block != NULL)
    {
        #warning TODO: Should not copy. If you post an NSNotification, you should get the same object on all listeners, regardless of thread
        // make a copy for now, as recycling needs a bit of reworking
        NSConcreteNotification *notifCopy = [NSConcreteNotification newTempNotificationWithName:notif.name object:notif.object userInfo:notif.userInfo];
        [_queue addOperationWithBlock:^{
            _block(notifCopy);
            [notifCopy recycle];
        }];
    }
    else if (_block != NULL)
    {
        _block(notif);
    }
    else if (_storage == OrielNotificationObserverWeak)
    {
        id observer = objc_loadWeakRetained(&_observer);
        if (observer == nil)
        {
            return YES;
        }

        @try
        {
            if (_selector != NULL)
            {
                [observer performSelector:_selector withObject:notif];
            }
        }
        @finally
        {
            [observer release];
        }
    }
    else if (_observer != nil && _selector != NULL)
    {
        [_observer performSelector:_selector withObject:notif];
    }
    return NO;
}

@end

@interface NSNotificationCenter (OrielObserverStorage)
- (NSArray *)orielCopyObserverEntries NS_RETURNS_RETAINED;
- (void)orielRemoveObserverEntries:(NSArray *)entries;
@end

@implementation NSNotificationCenter

+ (NSNotificationCenter *)defaultCenter
{
    static NSNotificationCenter *defaultCenter = nil;
    static dispatch_once_t once = 0L;
    dispatch_once(&once, ^{
        defaultCenter = [[NSNotificationCenter alloc] init];
    });
    return defaultCenter;
}

- (id)init
{
    self = [super init];
    if (self)
    {
        pthread_mutexattr_t attrs;
        pthread_mutexattr_init(&attrs);
        pthread_mutexattr_settype(&attrs, PTHREAD_MUTEX_RECURSIVE);
        pthread_mutex_init(&_observersLock, &attrs);
        pthread_mutexattr_destroy(&attrs);

        _observers = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)dealloc
{
    [_observers release];
    [super dealloc];
}

- (NSArray *)orielCopyObserverEntries
{
    pthread_mutex_lock(&_observersLock);
    NSArray *entries = nil;
    @try
    {
        entries = [_observers copy];
    }
    @finally
    {
        pthread_mutex_unlock(&_observersLock);
    }
    return entries;
}

- (void)orielRemoveObserverEntries:(NSArray *)entries
{
    pthread_mutex_lock(&_observersLock);
    @try
    {
        for (_NSNotificationObserver *entry in entries)
        {
            NSUInteger index = [_observers indexOfObjectIdenticalTo:entry];
            if (index != NSNotFound)
            {
                [_observers removeObjectAtIndex:index];
            }
        }
    }
    @finally
    {
        pthread_mutex_unlock(&_observersLock);
    }
}

- (void)addObserver:(id)observer selector:(SEL)aSelector name:(NSString *)aName object:(id)anObject
{
    _NSNotificationObserver *notifObserver = [[_NSNotificationObserver alloc] initWithObserver:observer selector:aSelector name:aName object:anObject queue:nil block:NULL];
    if (notifObserver == nil)
        return;
    pthread_mutex_lock(&_observersLock);
    [_observers addObject:notifObserver];
    pthread_mutex_unlock(&_observersLock);
    [notifObserver release];
}

- (void)postNotification:(NSNotification *)notification
{
    NSString *name = [notification name];
    id object = [notification object];
    BOOL debugLaunch = [name isEqualToString:@"NSApplicationDidFinishLaunchingNotification"];
    
    NSArray *observers = [self orielCopyObserverEntries];
    NSMutableArray *deadEntries = [[NSMutableArray alloc] init];
    @try
    {
        for (_NSNotificationObserver *observer in observers)
        {
            if (debugLaunch)
                fprintf(stderr, "NS launch observer name=%s object=%p selector=%s block=%p queue=%p\n",
                        [observer.name UTF8String], observer.object,
                        observer.selector ? sel_getName(observer.selector) : "none",
                        observer.block, observer.queue);
            if (name == nil || observer.name == nil || [observer.name isEqualToString:name])
            {
                id obj = observer.object;
                if (obj == nil || object == obj)
                {
                    if ([observer postNotification:notification])
                    {
                        [deadEntries addObject:observer];
                    }
                }
            }
        }
    }
    @finally
    {
        [self orielRemoveObserverEntries:deadEntries];
        [deadEntries release];
        [observers release];
    }

    CFNotificationCenterPostNotification(CFNotificationCenterGetLocalCenter(),
            (CFStringRef)name, object, (CFDictionaryRef)[notification userInfo], true);
}

- (void)postNotificationName:(NSString *)aName object:(id)anObject
{
    [self postNotificationName:aName object:anObject userInfo:nil];
}

- (void)postNotificationName:(NSString *)aName object:(id)anObject userInfo:(NSDictionary *)aUserInfo
{
    NSConcreteNotification *notif = [NSConcreteNotification newTempNotificationWithName:aName object:anObject userInfo:aUserInfo];
    [self postNotification:notif];
    [notif recycle];
}

- (void)removeObserver:(id)observer
{
    [self removeObserver:observer name:nil object:nil];
}

- (void)removeObserver:(id)observer name:(NSString *)aName object:(id)anObject
{
    NSArray *entries = [self orielCopyObserverEntries];
    NSMutableArray *matches = [[NSMutableArray alloc] init];
    @try
    {
        for (_NSNotificationObserver *entry in entries)
        {
            BOOL matchesObject = anObject == nil || entry.object == anObject;
            BOOL matchesName = aName == nil || [entry.name isEqualToString:aName];
            if (matchesObject && matchesName && [entry matchesObserver:observer])
            {
                [matches addObject:entry];
            }
        }
    }
    @finally
    {
        [self orielRemoveObserverEntries:matches];
        [matches release];
        [entries release];
    }
}

- (id)addObserverForName:(NSString *)name object:(id)obj queue:(NSOperationQueue *)queue usingBlock:(void (^)(NSNotification *note))block
{
    if ([name isEqualToString:@"NSApplicationDidFinishLaunchingNotification"])
        fprintf(stderr, "NS launch block registration object=%p queue=%p block=%p\n", obj, queue, block);
    _NSNotificationObserver *notifObserver = [[_NSNotificationObserver alloc] initWithObserver:nil selector:NULL name:name object:obj queue:queue block:block];
    pthread_mutex_lock(&_observersLock);
    [_observers addObject:notifObserver];
    pthread_mutex_unlock(&_observersLock);
    [notifObserver release];
    return notifObserver;
}

@end
