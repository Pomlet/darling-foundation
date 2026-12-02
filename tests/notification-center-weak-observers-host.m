// SPDX-License-Identifier: GPL-3.0-or-later
/* Runs src/NSNotificationCenter.m (extracted by the .sh) on a mock root class and collections. The weak-reference
 * calls are mocked with objc4's semantics (runtime/NSObject.mm, objc-weak.mm): a weak load is nil once deallocation
 * started, references are zeroed after -dealloc ran, objc_storeWeakOrNil stores nil for allowsWeakReference NO and
 * objc_storeWeak aborts. Apple: since macOS 10.11 an observer need not unregister before it is deallocated, so the
 * center must never message a deallocated one. Deallocated objects are not freed; messages to them are counted. */
#include <objc/runtime.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef unsigned long NSUInteger;
#include <stdbool.h>
#define NS_RETURNS_RETAINED __attribute__((ns_returns_retained))
#define NS_ENUM(type, name) enum name : type name; enum name : type
typedef long dispatch_once_t;
static void dispatch_once(dispatch_once_t *once, void (^block)(void)) { if (!*once) { *once = 1; block(); } }
void *_Block_copy(const void *block);
#define Block_copy(b) ((__typeof__(b))_Block_copy((const void *)(b)))

// Reference counts and the deallocating/dead state live in a side table: constant strings (@"...") put their
// characters right after isa, so the root class has no ivar besides isa. Objects not in the table are immortal.
enum { MAX_OBJECTS = 256 };
static struct { void *object; int retainCount; int deallocating; } objects[MAX_OBJECTS];
static int deadMessages;

static int slotFor(void *o)
{
    for (int i = 0; i < MAX_OBJECTS; i++) if (objects[i].object == o) return i;
    return -1;
}
static int isDeallocating(id o) { int i = slotFor(o); return i >= 0 && objects[i].deallocating; }

static id weakObjects[64];
static id *weakLocations[64];
static int weakCount;

__attribute__((objc_root_class))
@interface NSObject {
    Class isa;
}
+ (id)alloc;
+ (Class)class;
- (id)init;
- (id)retain;
- (void)release;
- (id)autorelease;
- (id)copy;
- (BOOL)allowsWeakReference;
- (id)performSelector:(SEL)sel withObject:(id)object;
- (void)dealloc;
@end

static id pool[256];
static int pooled;

@implementation NSObject
+ (id)alloc
{
    id o = class_createInstance(self, 0);
    int i = slotFor(NULL);
    if (i < 0) { printf("FAIL: mock object table full\n"); exit(2); }
    objects[i].object = o;
    objects[i].retainCount = 1;
    return o;
}
+ (Class)class { return self; }
- (id)init { return self; }
- (id)retain
{
    int i = slotFor(self);
    if (i >= 0) deadMessages += objects[i].deallocating, objects[i].retainCount++;
    return self;
}
- (void)release
{
    int i = slotFor(self);
    if (i < 0) return;
    if (objects[i].deallocating) { deadMessages++; return; }
    if (--objects[i].retainCount == 0) {
        objects[i].deallocating = 1;
        [self dealloc];
    }
}
- (id)autorelease { pool[pooled++] = self; return self; }
- (id)copy { return [self retain]; }
- (BOOL)allowsWeakReference { return YES; }
- (id)performSelector:(SEL)sel withObject:(id)object
{
    if (isDeallocating(self)) { deadMessages++; return nil; }
    IMP imp = objc_msg_lookup(self, sel);
    return ((id (*)(id, SEL, id))imp)(self, sel, object);
}
// objc_destructInstance: weak references to the object are zeroed after the -dealloc chain has run.
- (void)dealloc
{
    for (int i = 0; i < weakCount; i++)
        if (weakObjects[i] == self) { *weakLocations[i] = nil; weakObjects[i] = nil; weakLocations[i] = NULL; }
}
@end

static void drain(void) { while (pooled > 0) [pool[--pooled] release]; }

static id storeWeak(id *location, id object, int crashIfRejected)
{
    for (int i = 0; i < weakCount; i++)
        if (weakLocations[i] == location) { weakObjects[i] = nil; weakLocations[i] = NULL; }
    if (object != nil && (isDeallocating(object) || ![object allowsWeakReference])) {
        if (crashIfRejected) { printf("FAIL: objc_storeWeak: cannot form weak reference to %p\n", (void *)object); exit(3); }
        object = nil;
    }
    if (object != nil) { weakObjects[weakCount] = object; weakLocations[weakCount++] = location; }
    return *location = object;
}
static id mock_storeWeak(id *location, id object) { return storeWeak(location, object, 1); }
static id mock_storeWeakOrNil(id *location, id object) { return storeWeak(location, object, 0); }
static id mock_loadWeakRetained(id *location) NS_RETURNS_RETAINED;
static id mock_loadWeakRetained(id *location) { return isDeallocating(*location) ? nil : [*location retain]; }
static id mock_loadWeak(id *location) { return [mock_loadWeakRetained(location) autorelease]; }
bool _objc_rootIsDeallocating(id obj) { return isDeallocating(obj); }
static void mock_destroyWeak(id *location) { storeWeak(location, nil, 0); }
#define objc_storeWeak mock_storeWeak
#define objc_storeWeakOrNil mock_storeWeakOrNil
#define objc_initWeakOrNil mock_storeWeakOrNil
#define objc_destroyWeak mock_destroyWeak
#define objc_loadWeak mock_loadWeak
#define objc_loadWeakRetained mock_loadWeakRetained

@interface NSString : NSObject
- (BOOL)isEqualToString:(NSString *)other;
@end
@interface NSConstantString : NSString { @public const char *_chars; unsigned int _length; } @end
@implementation NSConstantString @end
@implementation NSString
- (BOOL)isEqualToString:(NSString *)other
{
    return other != nil && strcmp(((NSConstantString *)self)->_chars, ((NSConstantString *)other)->_chars) == 0;
}
@end

// CoreFoundation: a dictionary keyed by string equality (kCFTypeDictionaryKeyCallBacks) or by pointer, and the
// CF notification center the source forwards posts to.
typedef long CFIndex;
typedef const void *CFTypeRef;
typedef const struct MockDictionary *CFDictionaryRef;
typedef struct MockDictionary *CFMutableDictionaryRef;
typedef const struct MockString *CFStringRef;
typedef struct { int retainsKeys; } CFDictionaryKeyCallBacks;
typedef struct { int unused; } CFDictionaryValueCallBacks;
static const CFDictionaryKeyCallBacks kCFTypeDictionaryKeyCallBacks = { 1 };
struct MockDictionary { int typed; CFIndex count; const void *keys[64], *values[64]; };
static CFMutableDictionaryRef CFDictionaryCreateMutable(void *allocator, CFIndex capacity,
                                                         const CFDictionaryKeyCallBacks *keys,
                                                         const CFDictionaryValueCallBacks *values)
{
    (void)allocator, (void)capacity, (void)values;
    CFMutableDictionaryRef d = calloc(1, sizeof *d);
    d->typed = keys != NULL;
    return d;
}
static CFIndex mockFind(CFDictionaryRef d, const void *key)
{
    for (CFIndex i = 0; i < d->count; i++)
        if (d->typed ? [(NSString *)d->keys[i] isEqualToString:(NSString *)key] : d->keys[i] == key) return i;
    return -1;
}
static const void *CFDictionaryGetValue(CFDictionaryRef d, const void *key)
{
    CFIndex i = mockFind(d, key);
    return i < 0 ? NULL : d->values[i];
}
static void CFDictionarySetValue(CFMutableDictionaryRef d, const void *key, const void *value)
{
    CFIndex i = mockFind(d, key);
    if (i < 0) {
        i = d->count++;
        d->keys[i] = d->typed ? [(id)key retain] : key;
    }
    d->values[i] = value;
}
static void CFDictionaryRemoveValue(CFMutableDictionaryRef d, const void *key)
{
    CFIndex i = mockFind(d, key);
    if (i < 0) return;
    if (d->typed) [(id)d->keys[i] release];
    d->keys[i] = d->keys[d->count - 1], d->values[i] = d->values[d->count - 1], d->count--;
}
static void CFRelease(CFTypeRef d) { free((void *)d); }
static void *CFNotificationCenterGetLocalCenter(void) { return NULL; }
static void CFNotificationCenterPostNotification(void *center, CFStringRef name, const void *object,
                                                CFDictionaryRef userInfo, BOOL deliverImmediately)
{
    (void)center, (void)name, (void)object, (void)userInfo, (void)deliverImmediately;
}

@class NSDictionary;
@interface NSOperationQueue : NSObject
- (void)addOperationWithBlock:(void (^)(void))block;
@end

@interface NSNotification : NSObject
- (NSString *)name;
- (id)object;
- (NSDictionary *)userInfo;
@end
@implementation NSNotification @end
@interface NSConcreteNotification : NSNotification {
    NSString *name;
    id object;
}
+ (id)newTempNotificationWithName:(NSString *)name object:(id)anObject userInfo:(NSDictionary *)aUserInfo;
- (void)recycle;
@end
@implementation NSConcreteNotification
+ (id)newTempNotificationWithName:(NSString *)aName object:(id)anObject userInfo:(NSDictionary *)aUserInfo
{
    (void)aUserInfo;
    NSConcreteNotification *n = [self alloc];
    n->name = aName, n->object = anObject;
    return n;
}
- (NSString *)name { return name; }
- (id)object { return object; }
- (void)recycle { [self release]; }
@end

@interface NSNotificationCenter : NSObject {
@public
    void *_observers;
    pthread_mutex_t _observersLock;
}
- (void)addObserver:(id)observer selector:(SEL)aSelector name:(NSString *)aName object:(id)anObject;
- (void)postNotificationName:(NSString *)aName object:(id)anObject;
- (void)removeObserver:(id)observer;
- (void)removeObserver:(id)observer name:(NSString *)aName object:(id)anObject;
@end

#include SOURCE_INC

static unsigned long registrations(NSNotificationCenter *center)
{
    unsigned long count = 0;
    for (_NSNotificationObserver *e = center->_registry->all.first; e != nil;
         e = e->_links[PomletObserverAll].next)
        count++;
    return count;
}

static int received;

@interface Observer : NSObject {
@public
    NSNotificationCenter *center;
    int removeInDealloc; // 1: removeObserver:, 2: removeObserver:name:object:
    int releaseInHandler;
}
- (void)handle:(NSNotification *)note;
@end
@implementation Observer
- (void)handle:(NSNotification *)note
{
    (void)note;
    received++;
    if (releaseInHandler) {
        releaseInHandler = 0;
        [self release];
        // Still handling the notification: the object must not have been deallocated under us.
        if (isDeallocating(self)) deadMessages++;
    }
}
- (void)dealloc
{
    if (removeInDealloc == 1) [center removeObserver:self];
    if (removeInDealloc == 2) [center removeObserver:self name:@"Ping" object:nil];
    [super dealloc];
}
@end

@interface NoWeakObserver : Observer @end
@implementation NoWeakObserver
- (BOOL)allowsWeakReference { return NO; }
@end

static int fails, checks;
#define CK(c, ...) do { checks++; if (!(c)) { fails++; printf("FAIL line %d: ", __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

static Observer *observe(NSNotificationCenter *center, Class cls)
{
    Observer *o = [[cls alloc] init];
    o->center = center;
    [center addObserver:o selector:@selector(handle:) name:@"Ping" object:nil];
    return o;
}
static int weakRefsTo(id object)
{
    int n = 0;
    for (int i = 0; i < weakCount; i++) n += weakObjects[i] == object;
    return n;
}
static void post(NSNotificationCenter *center) { [center postNotificationName:@"Ping" object:nil]; drain(); }

int main(void)
{
    NSNotificationCenter *center = [[NSNotificationCenter alloc] init];

    Observer *o = observe(center, [Observer class]);
    post(center);
    CK(received == 1, "a registered observer receives the notification (%d)", received);
    CK(isDeallocating(o) == 0, "the center does not keep the observer from being deallocated by its owner");
    [o release];
    CK(isDeallocating(o), "the observer is deallocated when its owner releases it (the center does not retain it)");
    received = deadMessages = 0;
    post(center);
    CK(deadMessages == 0 && received == 0,
       "an observer deallocated without removing itself is not messaged (%d messages to it)", deadMessages);
    [center removeObserver:o];
    CK(registrations(center) == 0, "removeObserver: drops a dead observer (%lu left)", registrations(center));

    o = observe(center, [Observer class]);
    o->removeInDealloc = 1;
    [o release];
    CK(registrations(center) == 0, "removeObserver:self from -dealloc removes the registration (%lu left)",
       registrations(center));

    o = observe(center, [Observer class]);
    o->removeInDealloc = 2;
    [o release];
    CK(registrations(center) == 0, "removeObserver:self name:object: from -dealloc removes the registration "
       "(%lu left)", registrations(center));

    o = observe(center, [Observer class]);
    o->releaseInHandler = 1;
    received = deadMessages = 0;
    post(center);
    CK(received == 1 && deadMessages == 0,
       "an observer that drops its last reference in the handler stays alive until the handler returns");
    CK(isDeallocating(o), "and is deallocated afterwards");
    [center removeObserver:o];

    o = observe(center, [NoWeakObserver class]);
    received = 0;
    post(center);
    CK(received == 1, "an observer that refuses weak references is registered and receives the notification");
    [center removeObserver:o];
    CK(registrations(center) == 0, "and removeObserver: removes it (%lu left)", registrations(center));
    received = 0;
    post(center);
    CK(received == 0, "and it receives nothing after removal");

    // An observer added while it is deallocating (from another object's dealloc, say) must not be registered, since
    // objc_storeWeakOrNil refuses it exactly like a class that rejects weak references.
    o = [[Observer alloc] init];
    o->center = center;
    [o release];
    CK(isDeallocating(o), "setup: the observer is deallocated");
    [center addObserver:o selector:@selector(handle:) name:@"Ping" object:nil];
    CK(registrations(center) == 0, "an observer that is already deallocating is not registered (%lu)",
       registrations(center));
    received = deadMessages = 0;
    post(center);
    CK(deadMessages == 0 && received == 0, "and it is not messaged (%d messages to it)", deadMessages);

    // The weak slot of a registered observer is cleaned up: when the registration is dropped while the observer
    // lives, the record's -dealloc unregisters its weak slot (else the runtime would later write to freed memory);
    // when the observer dies first, the slot is zeroed and no later post messages it.
    o = observe(center, [Observer class]);
    CK(weakRefsTo(o) == 1, "a registered observer is held by exactly one weak slot (%d)", weakRefsTo(o));
    [center removeObserver:o];
    CK(weakRefsTo(o) == 0, "removing the registration unregisters its weak slot (%d left)", weakRefsTo(o));
    [o release];

    o = observe(center, [Observer class]);
    [o release];
    CK(weakRefsTo(o) == 0, "the weak slot is cleared when the observer deallocates (%d left)", weakRefsTo(o));
    received = deadMessages = 0;
    post(center);
    CK(deadMessages == 0 && received == 0, "and a later post does not message it (%d messages)", deadMessages);
    [center removeObserver:o];

    printf("%s: %d checks, %d failed\n", fails ? "FAIL" : "PASS", checks, fails);
    return fails != 0;
}
