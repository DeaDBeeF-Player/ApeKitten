/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The runtime while it changes: +initialize, class registration and class_addMethod against other threads which send
   messages and look classes up; the shared objects of the library, first used by several threads */

#ifdef __linux__
#define _GNU_SOURCE /* dl_iterate_phdr */
#include <link.h>
#include <malloc.h>
#endif
#import <AppKit/AppKit.h>
#import <MediaPlayer/MediaPlayer.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdlib.h>
#include <unistd.h>
#ifdef _WIN32
#include <windows.h>
#include <malloc.h>
#endif
#import "hidden_ivars.h"
#import "test_harness.h"

/* Used by test_runtime.m, see hidden_ivars.h. The variables end where the instance ends, without padding. */
@implementation TestHiddenIvars {
    uint8_t _hidden[23];
}

- (void)fillHidden:(uint8_t)byte {
    memset(_hidden, byte, sizeof(_hidden));
}

- (BOOL)hiddenIs:(uint8_t)byte {
    for (size_t i = 0; i < sizeof(_hidden); i++) {
        if (_hidden[i] != byte) return NO;
    }
    return YES;
}

@end

extern id objc_msgSend(id self, SEL op, ...);

#define THREADS 8
#define METHODS_PER_THREAD 400
#define SHARED_METHODS 200
#define NEW_CLASSES 2000

static int g_go;
static int g_done;

static void wait_for_go(void) {
    while (!__atomic_load_n(&g_go, __ATOMIC_ACQUIRE)) {
    }
}

/* Runs `body` on THREADS threads which start together, and `meanwhile` (which may be NULL) on this one */
static void run_threads(void *(*body)(void *), void (*meanwhile)(void)) {
    pthread_t threads[THREADS];
    __atomic_store_n(&g_go, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&g_done, 0, __ATOMIC_RELEASE);
    for (intptr_t i = 0; i < THREADS; i++) {
        if (pthread_create(&threads[i], NULL, body, (void *)i) != 0) {
            abort();
        }
    }
    __atomic_store_n(&g_go, 1, __ATOMIC_RELEASE);
    if (meanwhile) {
        meanwhile();
    }
    __atomic_store_n(&g_done, 1, __ATOMIC_RELEASE);
    for (int i = 0; i < THREADS; i++) {
        pthread_join(threads[i], NULL);
    }
}

/* --- +initialize --- */

static int g_base_initialized;
static int g_derived_initialized;
static int g_base_ready;
static int g_derived_ready;

@interface TestSlowBase : NSObject
+ (int)baseReady;
@end

@implementation TestSlowBase

+ (void)initialize {
    if (self == [TestSlowBase class]) { /* a message to the class from its own +initialize must not wait */
        __atomic_add_fetch(&g_base_initialized, 1, __ATOMIC_SEQ_CST);
        usleep(100000);
        g_base_ready = 1;
    }
}

+ (int)baseReady {
    return g_base_ready;
}

@end

@interface TestSlowDerived : TestSlowBase
+ (int)derivedReady;
@end

@implementation TestSlowDerived

+ (void)initialize {
    __atomic_add_fetch(&g_derived_initialized, 1, __ATOMIC_SEQ_CST);
    usleep(100000);
    g_derived_ready = 1;
}

+ (int)derivedReady {
    return g_derived_ready && [self baseReady];
}

@end

static int g_ready_results[THREADS];

static void *initialize_body(void *arg) {
    intptr_t index = (intptr_t)arg;
    wait_for_go();
    g_ready_results[index] = [TestSlowDerived derivedReady];
    return NULL;
}

static void test_runtime_threads_wait_for_initialize(void) {
    run_threads(initialize_body, NULL);
    ASSERT_EQ(g_base_initialized, 1);
    ASSERT_EQ(g_derived_initialized, 1);
    for (int i = 0; i < THREADS; i++) {
        ASSERT_EQ(g_ready_results[i], 1);
    }
}

/* --- class_addMethod --- */

static Class g_target;
static SEL g_own[THREADS][METHODS_PER_THREAD];
static SEL g_shared[SHARED_METHODS];
static int g_shared_added;

static long seven(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    return 7;
}

static long send_long(id obj, SEL sel) {
    return ((long (*)(id, SEL))(void *)objc_msgSend)(obj, sel);
}

static void *add_method_body(void *arg) {
    intptr_t index = (intptr_t)arg;
    wait_for_go();
    for (int i = 0; i < METHODS_PER_THREAD; i++) {
        class_addMethod(g_target, g_own[index][i], (IMP)(void *)seven, "q16@0:8");
        if (i < SHARED_METHODS && class_addMethod(g_target, g_shared[i], (IMP)(void *)seven, "q16@0:8")) {
            __atomic_add_fetch(&g_shared_added, 1, __ATOMIC_SEQ_CST);
        }
    }
    return NULL;
}

static void test_runtime_threads_add_methods(void) {
    char name[64];
    for (int t = 0; t < THREADS; t++) {
        for (int i = 0; i < METHODS_PER_THREAD; i++) {
            snprintf(name, sizeof(name), "threadMethod%d_%d", t, i);
            g_own[t][i] = sel_registerName(name);
        }
    }
    for (int i = 0; i < SHARED_METHODS; i++) {
        snprintf(name, sizeof(name), "sharedMethod%d", i);
        g_shared[i] = sel_registerName(name);
    }
    g_target = objc_allocateClassPair([NSObject class], "TestAddTarget", 0);
    ASSERT_TRUE(g_target != Nil);
    objc_registerClassPair(g_target);

    run_threads(add_method_body, NULL);

    int missing = 0;
    for (int t = 0; t < THREADS; t++) {
        for (int i = 0; i < METHODS_PER_THREAD; i++) {
            missing += class_respondsToSelector(g_target, g_own[t][i]) ? 0 : 1;
        }
    }
    ASSERT_EQ(missing, 0);
    ASSERT_EQ(g_shared_added, SHARED_METHODS);
}

/* --- Messages and class lookups while classes and methods are added --- */

static SEL g_stable;
static id g_receiver;
static Class g_first_new_class;
static int g_reader_errors;

static void *reader_body(void *arg) {
    (void)arg;
    wait_for_go();
    while (!__atomic_load_n(&g_done, __ATOMIC_ACQUIRE)) {
        if (send_long(g_receiver, g_stable) != 7 || objc_getClass("TestNoSuchClass") != Nil
            || objc_getClass("TestNewClass0") != g_first_new_class) {
            __atomic_add_fetch(&g_reader_errors, 1, __ATOMIC_SEQ_CST);
        }
    }
    return NULL;
}

static void register_classes(void) {
    char name[64];
    for (int i = 1; i < NEW_CLASSES; i++) {
        snprintf(name, sizeof(name), "TestNewClass%d", i);
        Class cls = objc_allocateClassPair([NSObject class], name, 0);
        objc_registerClassPair(cls);
        snprintf(name, sizeof(name), "laterMethod%d", i);
        class_addMethod(object_getClass(g_receiver), sel_registerName(name), (IMP)(void *)seven, "q16@0:8");
    }
}

static void test_runtime_threads_read_while_registering(void) {
    Class cls = objc_allocateClassPair([NSObject class], "TestReadTarget", 0);
    ASSERT_TRUE(cls != Nil);
    g_stable = sel_registerName("stableMethod");
    ASSERT_TRUE(class_addMethod(cls, g_stable, (IMP)(void *)seven, "q16@0:8"));
    objc_registerClassPair(cls);
    g_receiver = class_createInstance(cls, 0);
    g_first_new_class = objc_allocateClassPair([NSObject class], "TestNewClass0", 0);
    objc_registerClassPair(g_first_new_class);

    run_threads(reader_body, register_classes);

    ASSERT_EQ(g_reader_errors, 0);
    ASSERT_TRUE(objc_getClass("TestNewClass1999") != Nil);
    g_receiver = nil;
}

/* --- The method cache, which every thread has for itself --- */

#if defined(__linux__) || defined(_WIN32)

#ifdef __linux__
static int read_tls_size(struct dl_phdr_info *info, size_t size, void *result) {
    (void)size;
    for (int i = 0; i < info->dlpi_phnum; i++) {
        if (info->dlpi_phdr[i].p_type == PT_TLS) *(size_t *)result = info->dlpi_phdr[i].p_memsz;
    }
    return 1; /* the program is the first one: no other */
}
#endif

/* The bytes of thread-local variables which every new thread gets from this program (the runtime is linked into it) */
static size_t thread_local_size(void) {
    size_t size = 0;
#ifdef __linux__
    dl_iterate_phdr(read_tls_size, &size);
#else
    const char *base = (const char *)GetModuleHandleW(NULL);
    const IMAGE_NT_HEADERS *headers = (const IMAGE_NT_HEADERS *)(base + ((const IMAGE_DOS_HEADER *)base)->e_lfanew);
    DWORD address = headers->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_TLS].VirtualAddress;
    if (address) {
        const IMAGE_TLS_DIRECTORY *tls = (const IMAGE_TLS_DIRECTORY *)(base + address);
        size = (size_t)(tls->EndAddressOfRawData - tls->StartAddressOfRawData) + tls->SizeOfZeroFill;
    }
#endif
    return size;
}

static size_t allocated_size(void) {
#ifdef __linux__
    struct mallinfo2 info = mallinfo2();
    return info.uordblks + info.hblkhd;
#else
    size_t size = 0;
    _HEAPINFO entry = { 0 };
    while (_heapwalk(&entry) == _HEAPOK) {
        if (entry._useflag == _USEDENTRY) size += entry._size;
    }
    return size;
#endif
}

/* A thread which sends no message does not pay for the cache */
static void test_runtime_threads_start_without_a_method_cache(void) {
    ASSERT_TRUE(thread_local_size() > 0);
    ASSERT_TRUE(thread_local_size() < 16 * 1024);
}

static void *one_message_body(void *arg) {
    (void)arg;
    return (void *)(intptr_t)send_long(g_receiver, g_stable);
}

static int run_message_threads(int count) {
    int right = 0;
    for (int i = 0; i < count; i++) {
        pthread_t thread;
        void *result = NULL;
        if (pthread_create(&thread, NULL, one_message_body, NULL) != 0) abort();
        pthread_join(thread, &result);
        right += (intptr_t)result == 7;
    }
    return right;
}

static void test_runtime_threads_free_the_method_cache(void) {
    Class cls = objc_allocateClassPair([NSObject class], "TestCacheTarget", 0);
    g_stable = sel_registerName("stableMethod");
    ASSERT_TRUE(class_addMethod(cls, g_stable, (IMP)(void *)seven, "q16@0:8"));
    objc_registerClassPair(cls);
    g_receiver = class_createInstance(cls, 0);

    ASSERT_EQ(run_message_threads(4), 4); /* what the first threads leave for the later ones */
    size_t before = allocated_size();
    ASSERT_EQ(run_message_threads(64), 64); /* 4 MB of caches */
    size_t after = allocated_size();
    ASSERT_TRUE(after < before + 1024 * 1024);
    g_receiver = nil;
}

static pthread_key_t g_late_key;
static int g_late_calls;
static long g_late_result;
static BOOL g_late_responds;

/* Runs at the end of a thread too, before or after the destructor of the runtime. The first call asks for another one,
   which comes after it. */
static void late_messages(void *value) {
    if (g_late_calls++ == 0) {
        pthread_setspecific(g_late_key, value);
        return;
    }
    g_late_result = send_long(g_receiver, g_stable);
    g_late_responds = [g_receiver respondsToSelector:@selector(count)];
}

static void *late_body(void *arg) {
    (void)arg;
    pthread_setspecific(g_late_key, &g_late_key);
    return (void *)(intptr_t)send_long(g_receiver, g_stable);
}

static void test_runtime_threads_send_messages_while_they_end(void) {
    Class cls = objc_allocateClassPair([NSObject class], "TestLateTarget", 0);
    g_stable = sel_registerName("stableMethod");
    ASSERT_TRUE(class_addMethod(cls, g_stable, (IMP)(void *)seven, "q16@0:8"));
    objc_registerClassPair(cls);
    g_receiver = class_createInstance(cls, 0);
    ASSERT_EQ(pthread_key_create(&g_late_key, late_messages), 0);

    pthread_t thread;
    void *result = NULL;
    ASSERT_EQ(pthread_create(&thread, NULL, late_body, NULL), 0);
    pthread_join(thread, &result);
    ASSERT_EQ((intptr_t)result, 7);
    ASSERT_EQ(g_late_calls, 2);
    ASSERT_EQ(g_late_result, 7);
    ASSERT_TRUE(!g_late_responds);
    pthread_key_delete(g_late_key);
    g_receiver = nil;
}

#endif

/* --- Atomic properties --- */

#define ATOMIC_VALUE_ALIVE 0x5a17e

@interface TestAtomicValue : NSObject {
@public
    volatile int _alive;
}
@end

@implementation TestAtomicValue

- (instancetype)init {
    self = [super init];
    if (self) {
        _alive = ATOMIC_VALUE_ALIVE;
    }
    return self;
}

- (void)dealloc {
    _alive = 0;
}

@end

@interface TestAtomicHolder : NSObject
@property (atomic, strong) TestAtomicValue *value;
@property (atomic, copy) NSString *text;
@end

@implementation TestAtomicHolder
@end

#define ATOMIC_ITERATIONS 50000

static TestAtomicHolder *g_holder;
static int g_dead_values;
static int g_bad_texts;

/* Even threads replace the values, odd ones read them: what a getter returns lives until its pool is drained */
static void *atomic_property_body(void *arg) {
    intptr_t index = (intptr_t)arg;
    wait_for_go();
    for (int i = 0; i < ATOMIC_ITERATIONS; i++) {
        @autoreleasepool {
            if (index % 2 == 0) {
                g_holder.value = [[TestAtomicValue alloc] init];
                g_holder.text = [NSMutableString stringWithFormat:@"text %d", i];
            } else {
                TestAtomicValue *value = g_holder.value;
                if (value && value->_alive != ATOMIC_VALUE_ALIVE) {
                    __atomic_add_fetch(&g_dead_values, 1, __ATOMIC_RELAXED);
                }
                NSString *text = g_holder.text;
                if (text && ![text hasPrefix:@"text "]) {
                    __atomic_add_fetch(&g_bad_texts, 1, __ATOMIC_RELAXED);
                }
            }
        }
    }
    return NULL;
}

static void test_runtime_threads_atomic_property(void) {
    g_holder = [[TestAtomicHolder alloc] init];
    g_holder.value = [[TestAtomicValue alloc] init];
    g_dead_values = 0;
    g_bad_texts = 0;
    run_threads(atomic_property_body, NULL);
    ASSERT_EQ(g_dead_values, 0);
    ASSERT_EQ(g_bad_texts, 0);
    ASSERT_EQ(g_holder.value->_alive, ATOMIC_VALUE_ALIVE);
    g_holder = nil;
}

/* --- @synchronized --- */

extern size_t _objc_sync_entry_count(void);

#define SYNC_OBJECTS 4
#define SYNC_ITERATIONS 20000

static NSObject *g_sync_objects[SYNC_OBJECTS];
static long g_sync_counters[SYNC_OBJECTS];

static void *synchronized_body(void *arg) {
    intptr_t index = (intptr_t)arg;
    wait_for_go();
    for (int i = 0; i < SYNC_ITERATIONS; i++) {
        int k = (int)((index + i) % SYNC_OBJECTS);
        @synchronized(g_sync_objects[k]) {
            long value = g_sync_counters[k]; /* not atomic: only the lock keeps the counts right */
            if (i % 64 == 0) {
                @autoreleasepool {
                    NSObject *own = [[NSObject alloc] init]; /* an entry which comes and goes meanwhile */
                    @synchronized(own) {
                        value++;
                    }
                    value--;
                }
            }
            g_sync_counters[k] = value + 1;
        }
    }
    return NULL;
}

static void test_runtime_threads_synchronized(void) {
    size_t before = _objc_sync_entry_count();
    for (int k = 0; k < SYNC_OBJECTS; k++) {
        g_sync_objects[k] = [[NSObject alloc] init];
        g_sync_counters[k] = 0;
    }
    run_threads(synchronized_body, NULL);
    long total = 0;
    for (int k = 0; k < SYNC_OBJECTS; k++) {
        total += g_sync_counters[k];
        g_sync_objects[k] = nil;
    }
    ASSERT_EQ(total, (long)THREADS * SYNC_ITERATIONS);
    ASSERT_EQ(_objc_sync_entry_count(), before);
}

/* --- Selectors made at run time --- */

#define SEL_NAMES 2000

static SEL g_thread_sels[THREADS][SEL_NAMES];

/* Every thread registers the same names, each in an order of its own */
static void *sel_register_body(void *arg) {
    intptr_t index = (intptr_t)arg;
    wait_for_go();
    char name[64];
    for (int i = 0; i < SEL_NAMES; i++) {
        int n = (int)((i * 7 + index * 131) % SEL_NAMES);
        snprintf(name, sizeof(name), "threadSelector%d:", n);
        g_thread_sels[index][n] = sel_registerName(name);
    }
    return NULL;
}

static void test_runtime_threads_sel_register(void) {
    run_threads(sel_register_body, NULL);
    for (int n = 0; n < SEL_NAMES; n++) {
        ASSERT_TRUE(g_thread_sels[0][n] != NULL);
        for (int t = 1; t < THREADS; t++) {
            ASSERT_TRUE(g_thread_sels[t][n] == g_thread_sels[0][n]);
        }
        char name[64];
        snprintf(name, sizeof(name), "threadSelector%d:", n);
        ASSERT_STR_EQ(sel_getName(g_thread_sels[0][n]), name);
    }
}

/* --- Key-value observing: the first observers of a class, on several threads at once --- */

@interface TestKVOConcurrentTarget : NSObject
@property (nonatomic, assign) NSInteger level;
@end

@implementation TestKVOConcurrentTarget
@end

@interface TestKVOConcurrentObserver : NSObject {
@public
    int _notifications;
}
@end

@implementation TestKVOConcurrentObserver

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change
                       context:(void *)context {
    (void)keyPath; (void)object; (void)change; (void)context;
    _notifications++;
}

@end

#define KVO_TARGETS_PER_THREAD 20

static Class g_kvo_classes[THREADS][KVO_TARGETS_PER_THREAD];
static int g_kvo_notifications[THREADS];

static void *kvo_body(void *arg) {
    intptr_t index = (intptr_t)arg;
    wait_for_go();
    @autoreleasepool {
        TestKVOConcurrentObserver *observer = [[TestKVOConcurrentObserver alloc] init];
        for (int i = 0; i < KVO_TARGETS_PER_THREAD; i++) {
            TestKVOConcurrentTarget *target = [[TestKVOConcurrentTarget alloc] init];
            [target addObserver:observer forKeyPath:@"level" options:NSKeyValueObservingOptionNew context:NULL];
            g_kvo_classes[index][i] = object_getClass(target);
            target.level = i + 1;
            [target removeObserver:observer forKeyPath:@"level"];
        }
        g_kvo_notifications[index] = observer->_notifications;
    }
    return NULL;
}

static void test_runtime_threads_kvo_class_creation(void) {
    run_threads(kvo_body, NULL);
    Class kvo = g_kvo_classes[0][0];
    ASSERT_TRUE(kvo != [TestKVOConcurrentTarget class]);
    ASSERT_TRUE(class_getSuperclass(kvo) == [TestKVOConcurrentTarget class]);
    for (int t = 0; t < THREADS; t++) {
        ASSERT_EQ(g_kvo_notifications[t], KVO_TARGETS_PER_THREAD);
        for (int i = 0; i < KVO_TARGETS_PER_THREAD; i++) {
            ASSERT_TRUE(g_kvo_classes[t][i] == kvo);
        }
    }
}

/* --- The shared objects of the library, first used by several threads at once --- */

/* An object which removes an observer when it goes */
@interface TestKVOCleaningValue : NSObject {
@public
    TestKVOConcurrentTarget *_target;
    TestKVOConcurrentObserver *_observer;
}
@end

static int g_cleaning_values_gone;

@implementation TestKVOCleaningValue
- (void)dealloc {
    [_target removeObserver:_observer forKeyPath:@"level"];
    g_cleaning_values_gone++;
}
@end

@interface TestKVOValueHolder : NSObject {
@public
    id _value;
}
@end

@implementation TestKVOValueHolder
- (id)value { return _value; }
@end

/* An observer which is removed in the middle of a change can hold the last reference to the old value: what the old value
   does when it is deallocated must not wait for the lock of the observers */
static void test_runtime_threads_kvo_old_value_removes_an_observer(void) {
    TestKVOConcurrentObserver *observer = [[TestKVOConcurrentObserver alloc] init];
    TestKVOConcurrentTarget *target = [[TestKVOConcurrentTarget alloc] init];
    TestKVOValueHolder *holder = [[TestKVOValueHolder alloc] init];
    g_cleaning_values_gone = 0;
    @autoreleasepool {
        [target addObserver:observer forKeyPath:@"level" options:NSKeyValueObservingOptionNew context:NULL];
        TestKVOCleaningValue *value = [[TestKVOCleaningValue alloc] init];
        value->_target = target;
        value->_observer = observer;
        holder->_value = value;
        [holder addObserver:observer forKeyPath:@"value" options:NSKeyValueObservingOptionOld context:NULL];
    }
    @autoreleasepool {
        [holder willChangeValueForKey:@"value"];
        holder->_value = nil;
    }
    ASSERT_EQ(g_cleaning_values_gone, 0);
    @autoreleasepool {
        [holder removeObserver:observer forKeyPath:@"value"];
        [holder didChangeValueForKey:@"value"];
    }
    ASSERT_EQ(g_cleaning_values_gone, 1);
    ASSERT_EQ(observer->_notifications, 0);
    target.level = 1;
    ASSERT_EQ(observer->_notifications, 0);
}

/* Several threads change the observed key of one object: how the old values pair up is open, but they stay alive */
@interface TestKVOSharedTarget : NSObject
@property (atomic, strong) NSObject *value;
@end

@implementation TestKVOSharedTarget
@end

@interface TestKVOOldValueObserver : NSObject {
@public
    int _notifications;
    int _bad;
}
@end

@implementation TestKVOOldValueObserver
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change
                       context:(void *)context {
    (void)keyPath; (void)object; (void)context;
    id old = change[NSKeyValueChangeOldKey];
    if (old && old != [NSNull null] && ![old isKindOfClass:[NSArray class]]) __atomic_add_fetch(&_bad, 1, __ATOMIC_RELAXED);
    __atomic_add_fetch(&_notifications, 1, __ATOMIC_RELAXED);
}
@end

#define KVO_SHARED_CHANGES 300
static TestKVOSharedTarget *g_kvo_shared_target;

static void *kvo_shared_body(void *arg) {
    (void)arg;
    wait_for_go();
    for (int i = 0; i < KVO_SHARED_CHANGES; i++) {
        @autoreleasepool {
            g_kvo_shared_target.value = [NSMutableArray arrayWithObject:@(i)];
        }
    }
    return NULL;
}

static void test_runtime_threads_kvo_old_values(void) {
    TestKVOOldValueObserver *observer = [[TestKVOOldValueObserver alloc] init];
    g_kvo_shared_target = [[TestKVOSharedTarget alloc] init];
    [g_kvo_shared_target addObserver:observer forKeyPath:@"value" options:NSKeyValueObservingOptionOld context:NULL];
    run_threads(kvo_shared_body, NULL);
    [g_kvo_shared_target removeObserver:observer forKeyPath:@"value"];
    g_kvo_shared_target = nil;
    ASSERT_EQ(observer->_notifications, THREADS * KVO_SHARED_CHANGES);
    ASSERT_EQ(observer->_bad, 0);
}

/* --- The notification centre and the user defaults, used by several threads --- */

#define NOTE_POSTS 2000
static NSNotificationCenter *g_note_center;
static int g_note_count;       /* what the observer which stays was told */
static int g_note_guest_count; /* and those which come and go */
static int g_wrong;            /* what the threads found wrong */

@interface TestNoteObserver : NSObject {
@public
    BOOL _guest;
    int _own;
}
@end

@implementation TestNoteObserver
- (void)noted:(NSNotification *)notification {
    (void)notification;
    __atomic_add_fetch(_guest ? &g_note_guest_count : &g_note_count, 1, __ATOMIC_RELAXED);
    __atomic_add_fetch(&_own, 1, __ATOMIC_RELAXED);
}
- (void)dealloc {
    if (_guest) [g_note_center removeObserver:self];
}
@end

/* The even threads post; the odd ones add an observer, post to it, and remove it or let it go */
static void *note_body(void *arg) {
    intptr_t index = (intptr_t)arg;
    wait_for_go();
    for (int i = 0; i < NOTE_POSTS; i++) {
        @autoreleasepool {
            if (index % 2 == 0) {
                [g_note_center postNotificationName:@"Shared" object:nil];
                continue;
            }
            TestNoteObserver *guest = [[TestNoteObserver alloc] init];
            guest->_guest = YES;
            [g_note_center addObserver:guest selector:@selector(noted:) name:@"Shared" object:nil];
            [g_note_center addObserver:guest selector:@selector(noted:) name:@"Own" object:guest];
            [g_note_center postNotificationName:@"Own" object:guest];
            if (__atomic_load_n(&guest->_own, __ATOMIC_RELAXED) == 0) __atomic_add_fetch(&g_wrong, 1, __ATOMIC_RELAXED);
            if (i % 2) [g_note_center removeObserver:guest];
        }
    }
    return NULL;
}

static void test_runtime_threads_notifications(void) {
    g_note_center = [[NSNotificationCenter alloc] init];
    TestNoteObserver *stays = [[TestNoteObserver alloc] init];
    [g_note_center addObserver:stays selector:@selector(noted:) name:@"Shared" object:nil];
    g_note_count = g_note_guest_count = g_wrong = 0;
    run_threads(note_body, NULL);
    ASSERT_EQ(g_wrong, 0); /* an observer was not told of the post which followed its addition */
    ASSERT_EQ(g_note_count, THREADS / 2 * NOTE_POSTS); /* none is lost, none comes twice */
    ASSERT_TRUE(g_note_guest_count >= THREADS / 2 * NOTE_POSTS);
    /* nobody is left but the one which stays */
    g_note_guest_count = 0;
    [g_note_center postNotificationName:@"Shared" object:nil];
    ASSERT_EQ(g_note_count, THREADS / 2 * NOTE_POSTS + 1);
    ASSERT_EQ(g_note_guest_count, 0);
    [g_note_center removeObserver:stays];
}

/* An observer may add, remove and post from inside of a post. The order is that of the additions; one added meanwhile
   waits for the next post. */
@interface TestNoteNesting : NSObject {
@public
    NSMutableString *_log;
    NSString *_name;
    void (^_action)(void);
}
@end

@implementation TestNoteNesting
- (void)noted:(NSNotification *)notification {
    (void)notification;
    [_log appendString:_name];
    if (_action) _action();
}
@end

static void test_notifications_changed_during_a_post(void) {
    NSNotificationCenter *center = [[NSNotificationCenter alloc] init];
    NSMutableString *log = [NSMutableString string];
    NSMutableArray<TestNoteNesting *> *observers = [NSMutableArray array];
    for (NSString *name in @[ @"a", @"b", @"c", @"x" ]) {
        TestNoteNesting *observer = [[TestNoteNesting alloc] init];
        observer->_log = log;
        observer->_name = name;
        [observers addObject:observer];
        if (observers.count < 4) [center addObserver:observer selector:@selector(noted:) name:@"N" object:nil];
    }
    TestNoteNesting *a = observers[0], *c = observers[2], *x = observers[3];
    [center addObserver:x selector:@selector(noted:) name:@"Inner" object:nil];
    __block int once = 0;
    __unsafe_unretained TestNoteNesting *weakA = a;
    a->_action = ^{
        if (once++) return;
        [center addObserver:x selector:@selector(noted:) name:@"N" object:nil];
        [center postNotificationName:@"Inner" object:nil];
        [center removeObserver:weakA];
    };
    [center postNotificationName:@"N" object:nil];
    ASSERT_STR_EQ(log.UTF8String, "axbc");
    [log setString:@""];
    [center removeObserver:c];
    [center postNotificationName:@"N" object:nil];
    ASSERT_STR_EQ(log.UTF8String, "bx");
    a->_action = nil;
}

/* As on macOS (probed): the post which runs does not call it any more, nor when it is added again */
static void test_notifications_removed_during_a_post(void) {
    NSNotificationCenter *center = [[NSNotificationCenter alloc] init];
    NSMutableString *log = [NSMutableString string];
    NSMutableArray<TestNoteNesting *> *observers = [NSMutableArray array];
    for (NSString *name in @[ @"a", @"b", @"c", @"d" ]) {
        TestNoteNesting *observer = [[TestNoteNesting alloc] init];
        observer->_log = log;
        observer->_name = name;
        [observers addObject:observer];
        [center addObserver:observer selector:@selector(noted:) name:@"N" object:nil];
    }
    TestNoteNesting *a = observers[0], *b = observers[1], *c = observers[2];
    __block int once = 0;
    a->_action = ^{
        if (once++) return;
        [center removeObserver:b];
        [center removeObserver:c name:@"N" object:nil];
        [center addObserver:c selector:@selector(noted:) name:@"N" object:nil];
    };
    [center postNotificationName:@"N" object:nil];
    ASSERT_STR_EQ(log.UTF8String, "ad");
    [log setString:@""];
    [center postNotificationName:@"N" object:nil];
    ASSERT_STR_EQ(log.UTF8String, "adc");
    a->_action = nil;
}

/* As on macOS (probed): the posts of others, or of nobody, are not those of the object which is gone */
static void test_notifications_of_an_object_which_is_gone(void) {
    NSNotificationCenter *center = [[NSNotificationCenter alloc] init];
    TestNoteNesting *observer = [[TestNoteNesting alloc] init];
    NSMutableString *log = [NSMutableString string];
    observer->_log = log;
    observer->_name = @"o";
    @autoreleasepool {
        NSObject *object = [[NSObject alloc] init];
        [center addObserver:observer selector:@selector(noted:) name:@"N" object:object];
        [center postNotificationName:@"N" object:nil];
        [center postNotificationName:@"N" object:center];
        ASSERT_STR_EQ(log.UTF8String, "");
        [center postNotificationName:@"N" object:object];
        ASSERT_STR_EQ(log.UTF8String, "o");
    }
    [center postNotificationName:@"N" object:nil];
    [center postNotificationName:@"N" object:center];
    ASSERT_STR_EQ(log.UTF8String, "o");
    /* one for every object still gets them */
    [center addObserver:observer selector:@selector(noted:) name:@"N" object:nil];
    [center postNotificationName:@"N" object:center];
    ASSERT_STR_EQ(log.UTF8String, "oo");
    [center removeObserver:observer];
    [center postNotificationName:@"N" object:nil];
    ASSERT_STR_EQ(log.UTF8String, "oo");
}

#define DEFAULTS_CHANGES 300
static NSUserDefaults *g_shared_defaults;

static void *defaults_body(void *arg) {
    intptr_t index = (intptr_t)arg;
    wait_for_go();
    for (int i = 0; i < DEFAULTS_CHANGES; i++) {
        @autoreleasepool {
            NSString *own = [NSString stringWithFormat:@"thread%d-%d", (int)index, i % 10];
            [g_shared_defaults setObject:@[ @(i), @"text" ] forKey:own];
            [g_shared_defaults setInteger:i forKey:@"shared"];
            if ([[g_shared_defaults arrayForKey:own][0] intValue] != i) __atomic_add_fetch(&g_wrong, 1, __ATOMIC_RELAXED);
            (void)[g_shared_defaults integerForKey:@"shared"];
            if (i % 100 == 50) [g_shared_defaults synchronize];
            if (i % 10 == 9) [g_shared_defaults removeObjectForKey:own];
        }
    }
    return NULL;
}

static void test_runtime_threads_user_defaults(void) {
    g_shared_defaults = [[NSUserDefaults alloc] initWithSuiteName:@"threads"];
    g_wrong = 0;
    run_threads(defaults_body, NULL);
    ASSERT_EQ(g_wrong, 0);
    ASSERT_TRUE([g_shared_defaults synchronize]);
    g_shared_defaults = nil;
    NSUserDefaults *again = [[NSUserDefaults alloc] initWithSuiteName:@"threads"];
    for (int t = 0; t < THREADS; t++) {
        for (int k = 0; k < 9; k++) {
            NSString *key = [NSString stringWithFormat:@"thread%d-%d", t, k];
            ASSERT_EQ([[again arrayForKey:key][0] intValue], DEFAULTS_CHANGES - 10 + k);
        }
        ASSERT_TRUE([again objectForKey:[NSString stringWithFormat:@"thread%d-9", t]] == nil);
    }
}

#define SHARED_KINDS 36
#define DIRECTORIES_PER_THREAD 4
static void *g_first_used[THREADS][SHARED_KINDS];

static NSString *resource_directory(int thread, int index) {
    return [NSString stringWithFormat:@"%s/resources-%d-%d", cr_test_scratch_dir(), thread, index];
}

static NSString *resource_name(int thread, int index) {
    return [NSString stringWithFormat:@"thread-resource-%d-%d", thread, index];
}

static id shared_object(int kind) {
    switch (kind) {
    case 0: return [NSUserDefaults standardUserDefaults];
    case 1: return [NSNotificationCenter defaultCenter];
    case 2: return [NSAnimationContext currentContext];
    case 3: return [NSNull null];
    case 4: return [NSDate distantPast];
    case 5: return [NSDate distantFuture];
    case 6: return [NSRunLoop mainRunLoop];
    case 7: return [NSURLSession sharedSession];
    case 8: return [MPRemoteCommandCenter sharedCommandCenter];
    case 9: return [MPNowPlayingInfoCenter defaultCenter];
    case 10: return [NSWorkspace sharedWorkspace];
    case 11: return [NSCursor arrowCursor];
    case 12: return [NSCursor openHandCursor];
    case 13: return [NSCursor resizeLeftRightCursor];
    case 14: return [NSCursor pointingHandCursor];
    case 15: return [NSCursor IBeamCursor];
    /* (many names, so that the table of them grows meanwhile) */
    default: return [NSAppearance appearanceNamed:[NSString stringWithFormat:@"TestAppearance%d", kind]];
    }
}

static int g_ready_for_kind[SHARED_KINDS];

static void *first_use_body(void *arg) {
    intptr_t index = (intptr_t)arg;
    wait_for_go();
    @autoreleasepool {
        for (int kind = 0; kind < SHARED_KINDS; kind++) {
            /* all threads ask for each object at the same moment */
            __atomic_add_fetch(&g_ready_for_kind[kind], 1, __ATOMIC_ACQ_REL);
            while (__atomic_load_n(&g_ready_for_kind[kind], __ATOMIC_ACQUIRE) < THREADS) {
            }
            g_first_used[index][kind] = (__bridge void *)shared_object(kind);
        }
    }
    return NULL;
}

/* (the first of this program: the suite has it before the tests which use these objects, but a suite which ran before
   may have made them already) */
static void test_runtime_threads_first_use_of_shared_objects(void) {
    run_threads(first_use_body, NULL);
    for (int kind = 0; kind < SHARED_KINDS; kind++) {
        ASSERT_TRUE(g_first_used[0][kind] != NULL);
        for (int t = 1; t < THREADS; t++) {
            ASSERT_TRUE(g_first_used[t][kind] == g_first_used[0][kind]);
        }
    }
}

static void *resource_body(void *arg) {
    int thread = (int)(intptr_t)arg;
    wait_for_go();
    @autoreleasepool {
        for (int i = 0; i < DIRECTORIES_PER_THREAD; i++) {
            [NSBundle addResourceDirectory:resource_directory(thread, i)];
            (void)[[NSBundle mainBundle] pathForResource:@"no-such-resource" ofType:@"txt"];
        }
    }
    return NULL;
}

/* Every directory which the threads add is searched afterwards */
static void test_runtime_threads_resource_directories(void) {
    for (int t = 0; t < THREADS; t++) {
        for (int i = 0; i < DIRECTORIES_PER_THREAD; i++) {
            NSString *directory = resource_directory(t, i);
            ASSERT_TRUE([[NSFileManager defaultManager] createDirectoryAtPath:directory
                                                 withIntermediateDirectories:YES
                                                                  attributes:nil
                                                                       error:NULL]);
            NSString *file = [NSString stringWithFormat:@"%@/%@.txt", directory, resource_name(t, i)];
            ASSERT_TRUE([[NSData dataWithBytes:"x" length:1] writeToFile:file atomically:NO]);
        }
    }
    run_threads(resource_body, NULL);
    for (int t = 0; t < THREADS; t++) {
        for (int i = 0; i < DIRECTORIES_PER_THREAD; i++) {
            ASSERT_TRUE([[NSBundle mainBundle] pathForResource:resource_name(t, i) ofType:@"txt"] != nil);
            [[NSFileManager defaultManager] removeItemAtPath:resource_directory(t, i) error:NULL];
        }
    }
}

void run_runtime_thread_tests(void) {
    RUN_TEST(test_runtime_threads_first_use_of_shared_objects);
    RUN_TEST(test_runtime_threads_resource_directories);
    RUN_TEST(test_runtime_threads_notifications);
    RUN_TEST(test_notifications_changed_during_a_post);
    RUN_TEST(test_notifications_removed_during_a_post);
    RUN_TEST(test_notifications_of_an_object_which_is_gone);
    RUN_TEST(test_runtime_threads_user_defaults);
    RUN_TEST(test_runtime_threads_atomic_property);
    RUN_TEST(test_runtime_threads_synchronized);
    RUN_TEST(test_runtime_threads_sel_register);
    RUN_TEST(test_runtime_threads_kvo_class_creation);
    RUN_TEST(test_runtime_threads_kvo_old_value_removes_an_observer);
    RUN_TEST(test_runtime_threads_kvo_old_values);
    RUN_TEST(test_runtime_threads_wait_for_initialize);
    RUN_TEST(test_runtime_threads_add_methods);
    RUN_TEST(test_runtime_threads_read_while_registering);
#if defined(__linux__) || defined(_WIN32)
    RUN_TEST(test_runtime_threads_start_without_a_method_cache);
    RUN_TEST(test_runtime_threads_free_the_method_cache);
    RUN_TEST(test_runtime_threads_send_messages_while_they_end);
#endif
}
