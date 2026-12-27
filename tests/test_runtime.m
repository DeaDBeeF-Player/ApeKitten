/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <stdlib.h>
#include <string.h>
#import "hidden_ivars.h"
#import "test_harness.h"

typedef struct {
    double x;
    double y;
    double width;
    double height;
} TestRect;

@interface TestBase : NSObject
@property (nonatomic, assign) NSInteger baseValue;
- (NSInteger)compute:(NSInteger)x;
- (double)sumDoubles:(double)a b:(double)b c:(double)c d:(double)d;
- (NSInteger)sumManyInts:(NSInteger)a b:(NSInteger)b c:(NSInteger)c d:(NSInteger)d
                       e:(NSInteger)e f:(NSInteger)f g:(NSInteger)g h:(NSInteger)h;
- (TestRect)makeRectX:(double)x y:(double)y w:(double)w h:(double)h;
@end

@implementation TestBase

- (NSInteger)compute:(NSInteger)x {
    return x + self.baseValue;
}

- (double)sumDoubles:(double)a b:(double)b c:(double)c d:(double)d {
    return a + b + c + d;
}

- (NSInteger)sumManyInts:(NSInteger)a b:(NSInteger)b c:(NSInteger)c d:(NSInteger)d
                       e:(NSInteger)e f:(NSInteger)f g:(NSInteger)g h:(NSInteger)h {
    return a + b + c + d + e + f + g + h;
}

- (TestRect)makeRectX:(double)x y:(double)y w:(double)w h:(double)h {
    TestRect r = { x, y, w, h };
    return r;
}

@end

@interface TestDerived : TestBase
@property (nonatomic, copy) NSString *label;
@property (nonatomic, assign) NSInteger extra;
@end

@implementation TestDerived

- (NSInteger)compute:(NSInteger)x {
    return [super compute:x] + self.extra;
}

@end

@protocol TestBaseProtocol <NSObject>
- (NSInteger)protocolValue;
@end

@protocol TestSubProtocol <TestBaseProtocol>
@end

@interface TestProtoObj : NSObject <TestSubProtocol>
@end

static int g_load_called = 0;
static int g_initialize_called = 0;

@implementation TestProtoObj

+ (void)load {
    g_load_called++;
}

+ (void)initialize {
    g_initialize_called++;
}

- (NSInteger)protocolValue {
    return 123;
}

@end

@interface TestDerived (MathCategory)
- (NSInteger)doubledExtra;
+ (NSInteger)categoryClassNumber;
@end

@implementation TestDerived (MathCategory)

- (NSInteger)doubledExtra {
    return self.extra * 2;
}

+ (NSInteger)categoryClassNumber {
    return 777;
}

@end

static void test_runtime_nil_messaging(void) {
    TestBase *obj = nil;
    ASSERT_EQ([obj compute:42], 0);
    ASSERT_DOUBLE_EQ([obj sumDoubles:1.0 b:2.0 c:3.0 d:4.0], 0.0, 1e-9);
    ASSERT_TRUE([obj self] == nil);
}

static void test_runtime_inheritance_and_super(void) {
    TestDerived *d = [[TestDerived alloc] init];
    d.baseValue = 10;
    d.extra = 5;
    d.label = @"derived";

    ASSERT_EQ([d compute:7], 22);
    ASSERT_STR_EQ([d.label UTF8String], "derived");
    ASSERT_TRUE([d class] == [TestDerived class]);
    ASSERT_TRUE([d class] != [TestBase class]);
}

static void test_runtime_msgsend_args_and_returns(void) {
    TestBase *b = [[TestBase alloc] init];

    /* Floating-point registers q0..q3 */
    double dsum = [b sumDoubles:1.5 b:2.25 c:3.75 d:4.5];
    ASSERT_DOUBLE_EQ(dsum, 12.0, 1e-9);

    /* Spills past x0..x7 onto the stack on aarch64 (self=x0, _cmd=x1, a..f=x2..x7, g..h=stack) */
    NSInteger isum = [b sumManyInts:1 b:2 c:3 d:4 e:5 f:6 g:7 h:8];
    ASSERT_EQ(isum, 36);

    /* HFA struct return (4 doubles in d0..d3 on aarch64) */
    TestRect r = [b makeRectX:10.0 y:20.0 w:300.0 h:400.0];
    ASSERT_DOUBLE_EQ(r.x, 10.0, 1e-9);
    ASSERT_DOUBLE_EQ(r.y, 20.0, 1e-9);
    ASSERT_DOUBLE_EQ(r.width, 300.0, 1e-9);
    ASSERT_DOUBLE_EQ(r.height, 400.0, 1e-9);
}

/* Too large for registers on every supported ABI, so returned in memory (objc_msgSend_stret on x86_64) */
typedef struct {
    long values[5];
} TestBig;

@interface TestABI : NSObject
- (double)sumNine:(double)a :(double)b :(double)c :(double)d :(double)e :(double)f :(double)g :(double)h :(double)i;
- (double)sumCount:(int)count, ...;
- (double)sumRect:(TestRect)r plus:(NSInteger)n;
- (TestBig)bigFrom:(long)first scale:(double)scale;
- (long double)longDoubleFrom:(double)x;
- (float)floatFrom:(float)x;
@end

@implementation TestABI

- (double)sumNine:(double)a :(double)b :(double)c :(double)d :(double)e :(double)f :(double)g :(double)h :(double)i {
    return a + b * 2 + c * 3 + d * 4 + e * 5 + f * 6 + g * 7 + h * 8 + i * 9;
}

- (double)sumCount:(int)count, ... {
    va_list ap;
    va_start(ap, count);
    double sum = 0;
    for (int i = 0; i < count; i++) {
        sum += va_arg(ap, double);
    }
    va_end(ap);
    return sum;
}

- (double)sumRect:(TestRect)r plus:(NSInteger)n {
    return r.x + r.y + r.width + r.height + (double)n;
}

- (TestBig)bigFrom:(long)first scale:(double)scale {
    TestBig big;
    for (int i = 0; i < 5; i++) {
        big.values[i] = (long)((double)(first + i) * scale);
    }
    return big;
}

- (long double)longDoubleFrom:(double)x {
    return (long double)x * 2;
}

- (float)floatFrom:(float)x {
    return x + 0.5f;
}

@end

@interface TestABIDerived : TestABI
@end

@implementation TestABIDerived

- (TestBig)bigFrom:(long)first scale:(double)scale {
    TestBig big = [super bigFrom:first scale:scale];
    big.values[0] = -big.values[0];
    return big;
}

@end

static void test_runtime_msgsend_abi(void) {
    TestABI *a = [[TestABI alloc] init];

    ASSERT_DOUBLE_EQ([a sumNine:1 :1 :1 :1 :1 :1 :1 :1 :1], 45.0, 1e-9);
    ASSERT_DOUBLE_EQ(([a sumCount:3, 1.5, 2.5, 3.5]), 7.5, 1e-9);
    ASSERT_DOUBLE_EQ(([a sumCount:10, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0]), 55.0, 1e-9);
    TestRect rect = { 1, 2, 3, 4 };
    ASSERT_DOUBLE_EQ([a sumRect:rect plus:5], 15.0, 1e-9);
    ASSERT_DOUBLE_EQ([a floatFrom:1.0f], 1.5, 1e-6);
    ASSERT_DOUBLE_EQ((double)[a longDoubleFrom:1.25], 2.5, 1e-9);

    TestBig big = [a bigFrom:10 scale:2.0];
    ASSERT_EQ(big.values[0], 20);
    ASSERT_EQ(big.values[4], 28);

    TestBig derived = [[[TestABIDerived alloc] init] bigFrom:10 scale:2.0];
    ASSERT_EQ(derived.values[0], -20);
    ASSERT_EQ(derived.values[4], 28);

    /* A nil receiver returns zero for every kind of return type. volatile keeps the compiler from seeing the nil. */
    TestABI *volatile none = nil;
    TestBig zero = [none bigFrom:10 scale:2.0];
    ASSERT_EQ(zero.values[0], 0);
    ASSERT_EQ(zero.values[4], 0);
    ASSERT_DOUBLE_EQ((double)[none longDoubleFrom:1.25], 0.0, 1e-9);
    ASSERT_DOUBLE_EQ([none floatFrom:1.0f], 0.0, 1e-9);

    /* Short constant strings are tagged pointers (small objects) */
    NSString *small = @"abc";
    ASSERT_EQ([small length], 3);
    ASSERT_STR_EQ([small UTF8String], "abc");
}

@interface TestForwarder : NSObject
@property (nonatomic, strong) id target;
@property (nonatomic, assign) int asked;
- (float)floatFrom:(float)x;
@end

@implementation TestForwarder
- (id)forwardingTargetForSelector:(SEL)selector {
    (void)selector;
    self.asked++;
    return self.target;
}
- (float)floatFrom:(float)x { return -x; }
@end

/* A message without a method goes to the object which -forwardingTargetForSelector: names, with all its arguments and every
   kind of return value */
static void test_runtime_forwarding(void) {
    TestForwarder *forwarder = [[TestForwarder alloc] init], *outer = [[TestForwarder alloc] init];
    forwarder.target = [[TestABI alloc] init];
    TestABI *a = (TestABI *)(id)forwarder;
    ASSERT_DOUBLE_EQ([a sumNine:1 :1 :1 :1 :1 :1 :1 :1 :1], 45.0, 1e-9);
    ASSERT_DOUBLE_EQ(([a sumCount:10, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0]), 55.0, 1e-9);
    TestRect rect = { 1, 2, 3, 4 };
    ASSERT_DOUBLE_EQ([a sumRect:rect plus:5], 15.0, 1e-9);
    ASSERT_DOUBLE_EQ((double)[a longDoubleFrom:1.25], 2.5, 1e-9);
    TestBig big = [a bigFrom:10 scale:2.0];
    ASSERT_EQ(big.values[0], 20);
    ASSERT_EQ(big.values[4], 28);
    ASSERT_EQ(forwarder.asked, 5);
    /* a method of its own is not forwarded */
    ASSERT_DOUBLE_EQ([a floatFrom:1.0f], -1.0, 1e-6);
    ASSERT_EQ(forwarder.asked, 5);
    /* another target from now on, which forwards as well */
    outer.target = forwarder;
    TestBase *base = [[TestBase alloc] init];
    forwarder.target = base;
    TestBase *b = (TestBase *)(id)outer;
    ASSERT_EQ(([b sumManyInts:1 b:2 c:3 d:4 e:5 f:6 g:7 h:8]), 36);
    TestRect r = [b makeRectX:10.0 y:20.0 w:300.0 h:400.0];
    ASSERT_DOUBLE_EQ(r.x + r.y + r.width + r.height, 730.0, 1e-9);
    b.baseValue = 4;
    ASSERT_EQ(base.baseValue, 4);
}

static void test_runtime_categories_and_introspection(void) {
    TestDerived *d = [[TestDerived alloc] init];
    d.extra = 21;

    /* Category instance & class methods */
    ASSERT_EQ([d doubledExtra], 42);
    ASSERT_EQ([TestDerived categoryClassNumber], 777);

    /* isKindOfClass / isMemberOfClass / isSubclassOfClass */
    ASSERT_TRUE([d isKindOfClass:[TestDerived class]]);
    ASSERT_TRUE([d isKindOfClass:[TestBase class]]);
    ASSERT_TRUE([d isKindOfClass:[NSObject class]]);
    ASSERT_TRUE(![d isKindOfClass:[NSString class]]);
    ASSERT_TRUE([d isMemberOfClass:[TestDerived class]]);
    ASSERT_TRUE(![d isMemberOfClass:[TestBase class]]);
    ASSERT_TRUE([TestDerived isSubclassOfClass:[TestBase class]]);
    ASSERT_TRUE(![TestBase isSubclassOfClass:[TestDerived class]]);

    /* NSClassFromString / NSStringFromClass / NSSelectorFromString */
    Class cls = NSClassFromString(@"TestDerived");
    ASSERT_TRUE(cls == [TestDerived class]);
    ASSERT_STR_EQ([NSStringFromClass(cls) UTF8String], "TestDerived");

    SEL sel = NSSelectorFromString(@"doubledExtra");
    ASSERT_TRUE([d respondsToSelector:sel]);
    ASSERT_STR_EQ([NSStringFromSelector(sel) UTF8String], "doubledExtra");
}

static void test_runtime_protocols_and_lifecycle(void) {
    ASSERT_EQ(g_load_called, 1);

    TestProtoObj *p = [[TestProtoObj alloc] init];
    ASSERT_EQ(g_initialize_called, 1);
    ASSERT_EQ([p protocolValue], 123);

    ASSERT_TRUE([p conformsToProtocol:@protocol(TestSubProtocol)]);
    ASSERT_TRUE([p conformsToProtocol:@protocol(TestBaseProtocol)]);
    ASSERT_TRUE([TestProtoObj conformsToProtocol:@protocol(TestBaseProtocol)]);
    ASSERT_TRUE(![[NSObject alloc] conformsToProtocol:@protocol(TestBaseProtocol)]);
}

static void test_runtime_synchronized_and_fast_enum(void) {
    NSObject *lock = [[NSObject alloc] init];
    int entered = 0;
    @synchronized(lock) {
        @synchronized(lock) {
            /* Recursive re-entry must not deadlock */
            entered = 1;
        }
    }
    ASSERT_EQ(entered, 1);

    NSArray *arr = @[ @"alpha", @"beta", @"gamma" ];
    int count = 0;
    NSUInteger totalLen = 0;
    for (NSString *s in arr) {
        count++;
        totalLen += [s length];
    }
    ASSERT_EQ(count, 3);
    ASSERT_EQ(totalLen, 5 + 4 + 5);
}

static void test_runtime_sel_is_equal(void) {
    ASSERT_TRUE(sel_isEqual(@selector(compute:), sel_registerName("compute:")));
    ASSERT_TRUE(sel_isEqual(@selector(compute:), @selector(compute:)));
    ASSERT_TRUE(!sel_isEqual(@selector(compute:), @selector(baseValue)));
    ASSERT_TRUE(!sel_isEqual(@selector(compute:), NULL));
    ASSERT_TRUE(!sel_isEqual(NULL, @selector(compute:)));
    ASSERT_TRUE(sel_isEqual(NULL, NULL));
}

static NSInteger late_compute(id self, SEL _cmd, NSInteger x) {
    (void)self; (void)_cmd;
    return x + 100;
}

/* A method added after the inherited one has been called, and so may be cached, takes its place */
static void test_runtime_method_added_after_first_call(void) {
    Class cls = objc_allocateClassPair([TestBase class], "TestLateOverride", 0);
    objc_registerClassPair(cls);
    TestBase *object = [[cls alloc] init];
    ASSERT_EQ([object compute:1], 1);
    ASSERT_EQ([object compute:1], 1);
    ASSERT_TRUE(class_addMethod(cls, @selector(compute:), (IMP)(void *)late_compute, "q@:q"));
    ASSERT_EQ([object compute:1], 101);
    ASSERT_EQ([[[TestBase alloc] init] compute:1], 1);
}

@interface TestSuperMid : TestBase
@end

@implementation TestSuperMid
@end

@interface TestSuperLeaf : TestSuperMid
@end

@implementation TestSuperLeaf

- (NSInteger)compute:(NSInteger)x {
    return [super compute:x] + 1000;
}

@end

/* A message to super finds a method which was added to the superclass after the first send (the lookups of super
   are cached too) */
static void test_runtime_super_method_added_after_first_call(void) {
    TestSuperLeaf *leaf = [[TestSuperLeaf alloc] init];
    ASSERT_EQ([leaf compute:1], 1001);
    ASSERT_EQ([leaf compute:1], 1001);
    ASSERT_TRUE(class_addMethod([TestSuperMid class], @selector(compute:), (IMP)(void *)late_compute, "q@:q"));
    ASSERT_EQ([leaf compute:1], 1101);
    ASSERT_EQ([[[TestBase alloc] init] compute:1], 1);
}

static NSInteger late_answer(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return 42;
}

/* That a class has no method is cached as well, until a method is added */
static void test_runtime_responds_after_method_added(void) {
    Class base = objc_allocateClassPair([NSObject class], "TestLateResponder", 0);
    objc_registerClassPair(base);
    Class sub = objc_allocateClassPair(base, "TestLateResponderSub", 0);
    objc_registerClassPair(sub);
    SEL sel = sel_registerName("lateAnswer");
    id object = [[sub alloc] init];
    for (int i = 0; i < 2; i++) {
        ASSERT_TRUE(![object respondsToSelector:sel]);
        ASSERT_TRUE(!class_respondsToSelector(base, sel));
        ASSERT_TRUE(class_getMethodImplementation(sub, sel) == NULL);
    }
    ASSERT_TRUE(class_addMethod(base, sel, (IMP)(void *)late_answer, "q16@0:8"));
    ASSERT_TRUE([object respondsToSelector:sel]);
    ASSERT_TRUE(class_respondsToSelector(base, sel));
    ASSERT_TRUE(class_getMethodImplementation(sub, sel) == (IMP)(void *)late_answer);
    ASSERT_EQ(((NSInteger (*)(id, SEL))(void *)class_getMethodImplementation(sub, sel))(object, sel), 42);
    ASSERT_TRUE(!class_respondsToSelector(Nil, sel));
    ASSERT_TRUE(class_getMethodImplementation(Nil, sel) == NULL);
}

/* The runtime: the number of objects which are entered by @synchronized now */
extern size_t _objc_sync_entry_count(void);

/* The table of @synchronized holds the objects which are entered, not every object which ever was */
static void test_runtime_synchronized_entries_are_removed(void) {
    size_t before = _objc_sync_entry_count();
    for (int i = 0; i < 1000; i++) {
        NSObject *object = [[NSObject alloc] init];
        @synchronized(object) {
            ASSERT_EQ(_objc_sync_entry_count(), before + 1);
        }
    }
    ASSERT_EQ(_objc_sync_entry_count(), before);

    NSObject *a = [[NSObject alloc] init];
    NSObject *b = [[NSObject alloc] init];
    @synchronized(a) {
        @synchronized(a) {
            @synchronized(b) {
                ASSERT_EQ(_objc_sync_entry_count(), before + 2);
            }
            ASSERT_EQ(_objc_sync_entry_count(), before + 1);
        }
        ASSERT_EQ(_objc_sync_entry_count(), before + 1); /* entered once more */
    }
    ASSERT_EQ(_objc_sync_entry_count(), before);
}

/* Leaving an object which was not entered is an error (OBJC_SYNC_NOT_OWNING_THREAD_ERROR) and changes nothing */
static void test_runtime_synchronized_exit_without_enter(void) {
    NSObject *object = [[NSObject alloc] init];
    size_t before = _objc_sync_entry_count();
    ASSERT_EQ(objc_sync_exit(object), -1);
    ASSERT_EQ(_objc_sync_entry_count(), before);
    ASSERT_EQ(objc_sync_enter(object), 0);
    ASSERT_EQ(objc_sync_exit(object), 0);
    ASSERT_EQ(objc_sync_exit(object), -1);
    ASSERT_EQ(_objc_sync_entry_count(), before);
}

/* object_dispose of an object which is still referenced (not by objc_release) clears its weak references */
static void test_runtime_object_dispose_clears_weak_references(void) {
    /* the reference of class_createInstance is the test's own: ARC does not count it */
    void *raw = (__bridge_retained void *)class_createInstance([TestBase class], 0);
    __unsafe_unretained id object = (__bridge id)raw;
    ASSERT_TRUE(object != nil);
    __weak id weak = object;
    ASSERT_TRUE(weak == object);
    object_dispose(object);
    ASSERT_TRUE(weak == nil);
}

/* Many selectors made at run time: one per name, whatever the order */
static void test_runtime_sel_register_many(void) {
    enum { COUNT = 5000 };
    static SEL first[COUNT];
    char name[64];
    for (int i = 0; i < COUNT; i++) {
        snprintf(name, sizeof(name), "manySelector%d:with:", i);
        first[i] = sel_registerName(name);
        ASSERT_TRUE(first[i] != NULL);
        ASSERT_STR_EQ(sel_getName(first[i]), name);
    }
    for (int i = COUNT - 1; i >= 0; i--) {
        snprintf(name, sizeof(name), "manySelector%d:with:", i);
        ASSERT_TRUE(sel_registerName(name) == first[i]);
        ASSERT_TRUE(i == 0 || first[i] != first[i - 1]);
    }
    ASSERT_TRUE(sel_isEqual(sel_registerName("compute:"), @selector(compute:)));
}

/* Small variables first: they are what the compiler puts into the superclass's padding */
@interface TestIvarsBehindHidden : TestHiddenIvars {
@public
    BOOL flag;
    short number;
    unsigned int bitsA : 3;
    unsigned int bitsB : 7;
    id object;
    __weak id weakObject;
    double real;
}
@end
@implementation TestIvarsBehindHidden
@end

/* Only a small variable: for the compiler the instance does not become larger */
@interface TestOneFlagBehindHidden : TestHiddenIvars {
@public
    BOOL flag;
}
@end
@implementation TestOneFlagBehindHidden
@end

/* Below a class which was moved itself */
@interface TestIvarsBehindMoved : TestOneFlagBehindHidden {
@public
    BOOL second;
    id object;
}
@end
@implementation TestIvarsBehindMoved
@end

static int g_ivar_objects_deallocated;

@interface TestIvarObject : NSObject
@end
@implementation TestIvarObject
- (void)dealloc {
    g_ivar_objects_deallocated++;
}
@end

/* The size, which is also the alignment, of a variable by its type encoding: 1 for the types which need no check */
static size_t ivar_unit(const char *type) {
    switch (type && *type ? *type : 'c') {
        case '@': case '#': case ':': case '^': case '*': case 'q': case 'Q': case 'd': return 8;
        case 'i': case 'I': case 'f': return 4;
        case 's': case 'S': return 2;
        default: return 1;
    }
}

/* The variables of a class are behind those of its superclass, inside of the instance and aligned: returns how many are not,
   and prints them */
static int misplaced_ivars(Class cls) {
    int wrong = 0;
    size_t start = class_getInstanceSize(class_getSuperclass(cls));
    size_t end = class_getInstanceSize(cls);
#ifdef CR_RUNTIME_APPLE
    /* there the padding at the end of the superclass, which this size includes, may hold variables */
    if (start > sizeof(void *)) start -= sizeof(void *) - 1;
#endif
    if (end < start || end % sizeof(void *) != 0) {
        printf("%s: %zu bytes, its superclass %zu\n", class_getName(cls), end, start);
        wrong++;
    }
    unsigned int count = 0;
    Ivar *ivars = class_copyIvarList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        const char *name = ivar_getName(ivars[i]);
        if (!name || !*name) continue;
        size_t offset = (size_t)ivar_getOffset(ivars[i]);
        size_t unit = ivar_unit(ivar_getTypeEncoding(ivars[i]));
        if (offset < start || offset + unit > end || offset % unit != 0) {
            printf("%s.%s (%s) at %zu, the instance has %zu bytes, that of its superclass %zu\n", class_getName(cls), name,
                   ivar_getTypeEncoding(ivars[i]), offset, end, start);
            wrong++;
        }
    }
    free(ivars);
    return wrong;
}

/* Every class of the library and of these tests */
static void test_runtime_ivars_are_behind_those_of_the_superclass(void) {
    unsigned int count = 0;
    Class *classes = objc_copyClassList(&count);
    ASSERT_TRUE(count > 300);
    int wrong = 0;
    BOOL seen = NO;
    for (unsigned int i = 0; i < count; i++) {
        wrong += misplaced_ivars(classes[i]);
        if (classes[i] == [TestIvarsBehindMoved class]) seen = YES;
    }
    free(classes);
    ASSERT_TRUE(seen);
    ASSERT_EQ(wrong, 0);
}

static void test_runtime_ivars_do_not_overlap_hidden_ones(void) {
    g_ivar_objects_deallocated = 0;
    @autoreleasepool {
        TestIvarsBehindHidden *x = [[TestIvarsBehindHidden alloc] init];
        TestIvarObject *object = [[TestIvarObject alloc] init];
        x->flag = YES;
        x->number = -12345;
        x->bitsA = 5;
        x->bitsB = 99;
        x->object = object;
        x->weakObject = object;
        x->real = 1.5;
        ASSERT_TRUE([x hiddenIs:0]);
        [x fillHidden:0xa5];
        x->shown = YES;
        ASSERT_EQ(x->flag, YES);
        ASSERT_EQ(x->number, -12345);
        ASSERT_EQ(x->bitsA, 5);
        ASSERT_EQ(x->bitsB, 99);
        ASSERT_TRUE(x->object == object);
        ASSERT_TRUE(x->weakObject == object);
        ASSERT_DOUBLE_EQ(x->real, 1.5, 0.0);
        x->flag = NO;
        x->number = 0;
        x->bitsA = 0;
        x->bitsB = 0;
        ASSERT_TRUE([x hiddenIs:0xa5]);

        TestIvarsBehindMoved *y = [[TestIvarsBehindMoved alloc] init];
        y->object = object;
        [y fillHidden:0x5a];
        ASSERT_EQ(y->flag, NO);
        ASSERT_EQ(y->second, NO);
        y->flag = YES;
        ASSERT_EQ(y->second, NO);
        y->second = YES;
        ASSERT_TRUE([y hiddenIs:0x5a]);
        ASSERT_TRUE(y->object == object);
    }
    ASSERT_EQ(g_ivar_objects_deallocated, 1);
}

/* A class made at run time has the variables of its superclass where they are */
static void test_runtime_ivars_of_a_class_pair(void) {
    Class pair = objc_allocateClassPair([TestIvarsBehindMoved class], "TestIvarsPair", 0);
    ASSERT_TRUE(pair != Nil);
    objc_registerClassPair(pair);
    ASSERT_EQ(class_getInstanceSize(pair), class_getInstanceSize([TestIvarsBehindMoved class]));
    TestIvarsBehindMoved *x = [[pair alloc] init];
    [x fillHidden:0xff];
    ASSERT_EQ(x->flag, NO);
    ASSERT_EQ(x->second, NO);
    x->object = @"object";
    x->second = YES;
    ASSERT_TRUE([x hiddenIs:0xff]);
}

#ifndef _WIN32
extern const void *swift_getObjCClassMetadata(Class cls);
extern Class swift_getObjCClassFromMetadata(const void *metadata);

/* The Swift metadata of a class: one per class, none for Nil */
static void test_runtime_swift_class_metadata(void) {
    ASSERT_TRUE(swift_getObjCClassMetadata(Nil) == NULL);
    const void *metadata = swift_getObjCClassMetadata([TestBase class]);
    ASSERT_TRUE(metadata != NULL);
    ASSERT_TRUE(swift_getObjCClassMetadata([TestBase class]) == metadata);
    ASSERT_TRUE(swift_getObjCClassMetadata([TestDerived class]) != metadata);
    ASSERT_TRUE(swift_getObjCClassFromMetadata(metadata) == [TestBase class]);
}
#endif

void run_runtime_tests(void) {
    RUN_TEST(test_runtime_ivars_are_behind_those_of_the_superclass);
    RUN_TEST(test_runtime_ivars_do_not_overlap_hidden_ones);
    RUN_TEST(test_runtime_ivars_of_a_class_pair);
    RUN_TEST(test_runtime_super_method_added_after_first_call);
    RUN_TEST(test_runtime_responds_after_method_added);
    RUN_TEST(test_runtime_synchronized_entries_are_removed);
    RUN_TEST(test_runtime_synchronized_exit_without_enter);
    RUN_TEST(test_runtime_object_dispose_clears_weak_references);
    RUN_TEST(test_runtime_sel_register_many);
#ifndef _WIN32
    RUN_TEST(test_runtime_swift_class_metadata);
#endif
    RUN_TEST(test_runtime_method_added_after_first_call);
    RUN_TEST(test_runtime_sel_is_equal);
    RUN_TEST(test_runtime_nil_messaging);
    RUN_TEST(test_runtime_inheritance_and_super);
    RUN_TEST(test_runtime_msgsend_args_and_returns);
    RUN_TEST(test_runtime_msgsend_abi);
    RUN_TEST(test_runtime_forwarding);
    RUN_TEST(test_runtime_categories_and_introspection);
    RUN_TEST(test_runtime_protocols_and_lifecycle);
    RUN_TEST(test_runtime_synchronized_and_fast_enum);
}
