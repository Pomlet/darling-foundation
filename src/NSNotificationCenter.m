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
#import <CoreFoundation/CFDictionary.h>
#import "NSNotificationInternal.h"
#import <dispatch/dispatch.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>

extern id objc_initWeakOrNil(id *location, id value);
extern id objc_loadWeakRetained(id *location) NS_RETURNS_RETAINED;
extern void objc_destroyWeak(id *location);
extern bool _objc_rootIsDeallocating(id obj);

typedef NS_ENUM(NSUInteger, OrielNotificationObserverStorage) {
    OrielNotificationObserverBlock,
    OrielNotificationObserverWeak,
    OrielNotificationObserverLegacyRaw,
};

@class _NSNotificationObserver;

// A registration is linked into three lists in registration order: all of them, those for its
// name (or for any name) and those for its observer, so that a post visits only the registrations for its name
// and removing an observer only that observer's.
typedef struct OrielObserverLinks {
    _NSNotificationObserver *previous, *next;
} OrielObserverLinks;

typedef struct OrielObserverList {
    _NSNotificationObserver *first, *last;
} OrielObserverList;

enum { OrielObserverAll, OrielObserverName, OrielObserverOwner, OrielObserverListKinds };

typedef struct OrielObserverRegistry {
    OrielObserverList all, anyName;
    CFMutableDictionaryRef byName, byOwner; // name or observer identity -> OrielObserverList *
    unsigned long long nextSequence;
} OrielObserverRegistry;

@interface _NSNotificationObserver : NSObject
{
@public
    OrielObserverLinks _links[OrielObserverListKinds];
    unsigned long long _sequence;
    BOOL _registered;
	id _observer;
	SEL _selector;
	NSString* _name;
	id _object;
	NSOperationQueue* _queue;
	void (^_block)(NSNotification *note);

    OrielNotificationObserverStorage _storage;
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

static void listAppend(OrielObserverList *list, _NSNotificationObserver *entry, int kind)
{
    entry->_links[kind].previous = list->last;
    entry->_links[kind].next = nil;
    if (list->last != nil)
        list->last->_links[kind].next = entry;
    else
        list->first = entry;
    list->last = entry;
}

static void listRemove(OrielObserverList *list, _NSNotificationObserver *entry, int kind)
{
    OrielObserverLinks *links = &entry->_links[kind];
    if (links->previous != nil)
        links->previous->_links[kind].next = links->next;
    else
        list->first = links->next;
    if (links->next != nil)
        links->next->_links[kind].previous = links->previous;
    else
        list->last = links->previous;
    links->previous = links->next = nil;
}

// The list in table under key; created when create is set, NULL otherwise.
static OrielObserverList *tableList(CFMutableDictionaryRef table, const void *key, BOOL create)
{
    OrielObserverList *list = (OrielObserverList *)CFDictionaryGetValue(table, key);
    if (list == NULL && create)
    {
        list = calloc(1, sizeof *list);
        CFDictionarySetValue(table, key, list);
    }
    return list;
}

static void tableRemove(CFMutableDictionaryRef table, const void *key, _NSNotificationObserver *entry, int kind)
{
    OrielObserverList *list = (OrielObserverList *)CFDictionaryGetValue(table, key);
    listRemove(list, entry, kind);
    if (list->first == nil)
    {
        CFDictionaryRemoveValue(table, key);
        free(list);
    }
}

// Registrations are keyed by observer; one made without an observer (a block's) is its own removal token.
static const void *ownerKey(_NSNotificationObserver *entry)
{
    return entry->_observerIdentity != NULL ? entry->_observerIdentity : (const void *)entry;
}

static void registryAdd(OrielObserverRegistry *registry, _NSNotificationObserver *entry)
{
    entry->_sequence = registry->nextSequence++;
    entry->_registered = YES;
    [entry retain];
    listAppend(&registry->all, entry, OrielObserverAll);
    listAppend(entry->_name != nil ? tableList(registry->byName, entry->_name, YES) : &registry->anyName, entry,
               OrielObserverName);
    listAppend(tableList(registry->byOwner, ownerKey(entry), YES), entry, OrielObserverOwner);
}

static void registryRemove(OrielObserverRegistry *registry, _NSNotificationObserver *entry)
{
    if (!entry->_registered)
        return;
    entry->_registered = NO;
    listRemove(&registry->all, entry, OrielObserverAll);
    if (entry->_name != nil)
        tableRemove(registry->byName, entry->_name, entry, OrielObserverName);
    else
        listRemove(&registry->anyName, entry, OrielObserverName);
    tableRemove(registry->byOwner, ownerKey(entry), entry, OrielObserverOwner);
    [entry release];
}

// Collects matching registrations into a growing, retained snapshot.
typedef struct OrielObserverSnapshot {
    _NSNotificationObserver **entries;
    NSUInteger count, capacity;
    _NSNotificationObserver *inline_[16];
} OrielObserverSnapshot;

static void snapshotAdd(OrielObserverSnapshot *snapshot, _NSNotificationObserver *entry)
{
    if (snapshot->count == snapshot->capacity)
    {
        NSUInteger capacity = snapshot->capacity * 2;
        _NSNotificationObserver **entries = malloc(capacity * sizeof *entries);
        memcpy(entries, snapshot->entries, snapshot->count * sizeof *entries);
        if (snapshot->entries != snapshot->inline_)
            free(snapshot->entries);
        snapshot->entries = entries;
        snapshot->capacity = capacity;
    }
    snapshot->entries[snapshot->count++] = [entry retain];
}

static void snapshotFree(OrielObserverSnapshot *snapshot)
{
    for (NSUInteger i = 0; i < snapshot->count; i++)
        [snapshot->entries[i] release];
    if (snapshot->entries != snapshot->inline_)
        free(snapshot->entries);
}

// The header's _observers predates the registry and is unused; it stays so that the header does not change.
@implementation NSNotificationCenter
{
@public
    OrielObserverRegistry *_registry;
}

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

        OrielObserverRegistry *registry = calloc(1, sizeof *registry);
        registry->byName = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, NULL);
        registry->byOwner = CFDictionaryCreateMutable(NULL, 0, NULL, NULL);
        _registry = registry;
    }
    return self;
}

- (void)dealloc
{
    OrielObserverRegistry *registry = _registry;
    while (registry->all.first != nil)
        registryRemove(registry, registry->all.first);
    CFRelease(registry->byName);
    CFRelease(registry->byOwner);
    free(registry);
    pthread_mutex_destroy(&_observersLock);
    [super dealloc];
}

- (void)orielRegister:(_NSNotificationObserver *)entry
{
    pthread_mutex_lock(&_observersLock);
    registryAdd(_registry, entry);
    pthread_mutex_unlock(&_observersLock);
}

- (void)addObserver:(id)observer selector:(SEL)aSelector name:(NSString *)aName object:(id)anObject
{
    _NSNotificationObserver *notifObserver = [[_NSNotificationObserver alloc] initWithObserver:observer selector:aSelector name:aName object:anObject queue:nil block:NULL];
    if (notifObserver == nil)
        return;
    [self orielRegister:notifObserver];
    [notifObserver release];
}

- (void)postNotification:(NSNotification *)notification
{
    NSString *name = [notification name];
    id object = [notification object];

    // The registrations for the name and those for any name, merged in registration order; all of them for a
    // notification without a name.
    OrielObserverSnapshot snapshot = { .capacity = 16 };
    snapshot.entries = snapshot.inline_;
    pthread_mutex_lock(&_observersLock);
    OrielObserverRegistry *registry = _registry;
    if (name == nil)
    {
        for (_NSNotificationObserver *entry = registry->all.first; entry != nil; entry = entry->_links[OrielObserverAll].next)
            if (entry->_object == nil || entry->_object == object)
                snapshotAdd(&snapshot, entry);
    }
    else
    {
        OrielObserverList *named = tableList(registry->byName, name, NO);
        _NSNotificationObserver *a = named != NULL ? named->first : nil, *b = registry->anyName.first;
        while (a != nil || b != nil)
        {
            _NSNotificationObserver *entry;
            if (b == nil || (a != nil && a->_sequence < b->_sequence))
                entry = a, a = a->_links[OrielObserverName].next;
            else
                entry = b, b = b->_links[OrielObserverName].next;
            if (entry->_object == nil || entry->_object == object)
                snapshotAdd(&snapshot, entry);
        }
    }
    pthread_mutex_unlock(&_observersLock);

    @try
    {
        for (NSUInteger i = 0; i < snapshot.count; i++)
        {
            // An observer that went away is unregistered.
            if ([snapshot.entries[i] postNotification:notification])
            {
                pthread_mutex_lock(&_observersLock);
                registryRemove(_registry, snapshot.entries[i]);
                pthread_mutex_unlock(&_observersLock);
            }
        }
    }
    @finally
    {
        snapshotFree(&snapshot);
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
    pthread_mutex_lock(&_observersLock);
    OrielObserverRegistry *registry = _registry;
    // Removing nil removes registrations whose observer went away, which are no longer keyed by it.
    int kind = observer != nil ? OrielObserverOwner : OrielObserverAll;
    OrielObserverList *list = observer != nil ? tableList(registry->byOwner, observer, NO) : &registry->all;
    _NSNotificationObserver *entry = list != NULL ? list->first : nil;
    while (entry != nil)
    {
        _NSNotificationObserver *next = entry->_links[kind].next;
        BOOL matchesObject = anObject == nil || entry->_object == anObject;
        BOOL matchesName = aName == nil || [entry->_name isEqualToString:aName];
        if (matchesObject && matchesName && [entry matchesObserver:observer])
            registryRemove(registry, entry);
        entry = next;
    }
    pthread_mutex_unlock(&_observersLock);
}

- (id)addObserverForName:(NSString *)name object:(id)obj queue:(NSOperationQueue *)queue usingBlock:(void (^)(NSNotification *note))block
{
    _NSNotificationObserver *notifObserver = [[_NSNotificationObserver alloc] initWithObserver:nil selector:NULL name:name object:obj queue:queue block:block];
    [self orielRegister:notifObserver];
    [notifObserver release];
    return notifObserver;
}

@end
