/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import "test_harness.h"

@interface TestCodedTrack : NSObject <NSSecureCoding>
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) NSInteger trackIndex;
@property (nonatomic, assign) double duration;
@property (nonatomic, strong) NSData *rawTag;
@end

@implementation TestCodedTrack

+ (BOOL)supportsSecureCoding { return YES; }

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.title forKey:@"title"];
    [coder encodeInteger:self.trackIndex forKey:@"trackIndex"];
    [coder encodeDouble:self.duration forKey:@"duration"];
    [coder encodeObject:self.rawTag forKey:@"rawTag"];
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super init];
    if (self) {
        _title = [coder decodeObjectOfClass:[NSString class] forKey:@"title"];
        _trackIndex = [coder decodeIntegerForKey:@"trackIndex"];
        _duration = [coder decodeDoubleForKey:@"duration"];
        _rawTag = [coder decodeObjectOfClass:[NSData class] forKey:@"rawTag"];
    }
    return self;
}

@end

@interface TestNotifObserver : NSObject
@property (nonatomic, assign) int count;
@property (nonatomic, copy) NSString *lastName;
@property (nonatomic, copy) NSString *lastPayload;
- (void)onNotify:(NSNotification *)n;
@end

@implementation TestNotifObserver
- (void)onNotify:(NSNotification *)n {
    self.count++;
    self.lastName = n.name;
    self.lastPayload = n.userInfo[@"msg"];
}
@end

@interface TestUndoTarget : NSObject
@property (nonatomic, assign) NSInteger value;
- (void)applyValue:(NSNumber *)n;
@end

@implementation TestUndoTarget
- (void)applyValue:(NSNumber *)n {
    self.value = [n integerValue];
}
@end

static void test_nsobject_basics(void) {
    NSObject *a = [[NSObject alloc] init];
    NSObject *b = [[NSObject alloc] init];

    ASSERT_TRUE(a != nil);
    ASSERT_TRUE(b != nil);
    ASSERT_TRUE([a self] == a);
    ASSERT_TRUE([a isEqual:a]);
    ASSERT_TRUE(![a isEqual:b]);
    ASSERT_TRUE([a class] == [NSObject class]);
}

static void test_nsstring_tiny_literals(void) {
    NSString *empty = @"";
    NSString *one = @"A";
    NSString *ok = @"OK";
    NSString *eight = @"12345678";

    ASSERT_EQ([empty length], 0);
    ASSERT_STR_EQ([empty UTF8String], "");
    ASSERT_EQ([one length], 1);
    ASSERT_STR_EQ([one UTF8String], "A");
    ASSERT_EQ([ok length], 2);
    ASSERT_STR_EQ([ok UTF8String], "OK");
    ASSERT_EQ([eight length], 8);
    ASSERT_STR_EQ([eight UTF8String], "12345678");
}

static void test_nsstring_constant_literals(void) {
    NSString *s = @"Hello from ApeKitten";
    ASSERT_EQ([s length], 20);
    ASSERT_STR_EQ([s UTF8String], "Hello from ApeKitten");
}

static void test_nsstring_heap_strings(void) {
    NSString *s1 = [NSString stringWithUTF8String:"dynamic string"];
    ASSERT_TRUE(s1 != nil);
    ASSERT_EQ([s1 length], 14);
    ASSERT_STR_EQ([s1 UTF8String], "dynamic string");

    NSString *s2 = [[NSString alloc] initWithUTF8String:"allocated"];
    ASSERT_TRUE(s2 != nil);
    ASSERT_EQ([s2 length], 9);
    ASSERT_STR_EQ([s2 UTF8String], "allocated");
}

static void test_nsstring_operations_and_format(void) {
    NSString *fmt = [NSString stringWithFormat:@"Track %d: %@ (%.1fs)", 3, @"Intro", 12.5];
    ASSERT_STR_EQ([fmt UTF8String], "Track 3: Intro (12.5s)");
    ASSERT_TRUE([fmt hasPrefix:@"Track 3"]);
    ASSERT_TRUE([fmt hasSuffix:@"(12.5s)"]);
    ASSERT_EQ([fmt rangeOfString:@"Intro"].location, 9);

    NSString *path = [@"/music/album" stringByAppendingPathComponent:@"01.flac"];
    ASSERT_STR_EQ([path UTF8String], "/music/album/01.flac");
    ASSERT_STR_EQ([[path lastPathComponent] UTF8String], "01.flac");
    ASSERT_STR_EQ([[path pathExtension] UTF8String], "flac");
    ASSERT_STR_EQ([[path stringByDeletingLastPathComponent] UTF8String], "/music/album");
    ASSERT_STR_EQ([[path stringByDeletingPathExtension] UTF8String], "/music/album/01");

    NSArray<NSString *> *parts = [@"a,b,c" componentsSeparatedByString:@","];
    ASSERT_EQ(parts.count, 3);
    ASSERT_STR_EQ([[parts componentsJoinedByString:@"-"] UTF8String], "a-b-c");

    NSMutableString *ms = [NSMutableString string];
    [ms appendString:@"foo"];
    [ms appendFormat:@"_%d", 9];
    ASSERT_STR_EQ([ms UTF8String], "foo_9");
}

static void test_sort_comparator_magnitude_and_stability(void) {
    /* Comparators that return strcmp-style values of any magnitude, not only -1/0/1. */
    NSArray *words = @[ @"pear", @"Apple", @"zebra", @"banana", @"apple", @"Zebra", @"cherry" ];
    NSComparator ci = ^NSComparisonResult(NSString *x, NSString *y) {
        return (NSComparisonResult)strcasecmp([x UTF8String], [y UTF8String]);
    };
    NSArray *sorted = [words sortedArrayUsingComparator:ci];
    const char *expect[] = { "Apple", "apple", "banana", "cherry", "pear", "zebra", "Zebra" };
    for (NSUInteger i = 0; i < 7; i++) {
        ASSERT_STR_EQ([sorted[i] UTF8String], expect[i]);   /* equal keys keep input order: stable */
    }

    NSArray *nums = @[ @30, @10, @20, @10, @-5 ];
    NSArray *down = [nums sortedArrayUsingComparator:^NSComparisonResult(NSNumber *x, NSNumber *y) {
        return (NSComparisonResult)([y intValue] - [x intValue]);   /* large negative/positive */
    }];
    ASSERT_EQ([down[0] intValue], 30);
    ASSERT_EQ([down[1] intValue], 20);
    ASSERT_EQ([down[2] intValue], 10);
    ASSERT_EQ([down[3] intValue], 10);
    ASSERT_EQ([down[4] intValue], -5);

    NSMutableArray *m = [NSMutableArray arrayWithArray:words];
    [m sortUsingComparator:ci];
    for (NSUInteger i = 0; i < 7; i++) {
        ASSERT_STR_EQ([m[i] UTF8String], expect[i]);
    }
}

static void test_collections_and_indexset(void) {
    NSMutableArray *arr = [NSMutableArray array];
    [arr addObject:@"c"];
    [arr addObject:@"a"];
    [arr addObject:@"b"];
    NSArray *sorted = [arr sortedArrayUsingComparator:^NSComparisonResult(NSString *x, NSString *y) {
        return [x compare:y];
    }];
    ASSERT_STR_EQ([sorted[0] UTF8String], "a");
    ASSERT_STR_EQ([sorted[1] UTF8String], "b");
    ASSERT_STR_EQ([sorted[2] UTF8String], "c");

    NSDictionary *dict = @{ @"name": @"ApeKitten", @"tracks": @(42), @"pi": @3.14 };
    ASSERT_STR_EQ([dict[@"name"] UTF8String], "ApeKitten");
    ASSERT_EQ([dict[@"tracks"] integerValue], 42);
    ASSERT_DOUBLE_EQ([dict[@"pi"] doubleValue], 3.14, 1e-6);

    NSMutableIndexSet *iset = [NSMutableIndexSet indexSet];
    [iset addIndex:5];
    [iset addIndexesInRange:NSMakeRange(1, 3)];
    ASSERT_EQ(iset.count, 4);
    ASSERT_EQ(iset.firstIndex, 1);
    ASSERT_EQ(iset.lastIndex, 5);
    ASSERT_TRUE([iset containsIndex:2]);
    ASSERT_TRUE(![iset containsIndex:4]);
    ASSERT_EQ([iset indexGreaterThanIndex:3], 5);
}

static void test_notifications_json_and_undo(void) {
    TestNotifObserver *obs = [[TestNotifObserver alloc] init];
    [[NSNotificationCenter defaultCenter] addObserver:obs
                                             selector:@selector(onNotify:)
                                                 name:@"TrackChanged"
                                               object:nil];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"TrackChanged"
                                                        object:nil
                                                      userInfo:@{ @"msg": @"playing" }];
    ASSERT_EQ(obs.count, 1);
    ASSERT_STR_EQ([obs.lastName UTF8String], "TrackChanged");
    ASSERT_STR_EQ([obs.lastPayload UTF8String], "playing");
    [[NSNotificationCenter defaultCenter] removeObserver:obs];

    NSDictionary *orig = @{ @"k": @"v", @"arr": @[ @(1), @(2) ] };
    NSData *json = [NSJSONSerialization dataWithJSONObject:orig options:0 error:nil];
    ASSERT_TRUE(json != nil && json.length > 0);
    NSDictionary *parsed = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    ASSERT_STR_EQ([parsed[@"k"] UTF8String], "v");
    ASSERT_EQ([(NSArray *)parsed[@"arr"] count], 2);

    NSUndoManager *undo = [[NSUndoManager alloc] init];
    TestUndoTarget *ut = [[TestUndoTarget alloc] init];
    ut.value = 10;
    [undo registerUndoWithTarget:ut selector:@selector(applyValue:) object:@(5)];
    [undo setActionName:@"Change Value"];
    ASSERT_TRUE(undo.canUndo);
    ASSERT_STR_EQ([undo.undoActionName UTF8String], "Change Value");
    [undo undo];
    ASSERT_EQ(ut.value, 5);
}

static void test_keyed_archiver_roundtrip(void) {
    /* 1. Dictionary roundtrip (like WidgetMenuBuilder) */
    NSDictionary *widgetDict = @{ @"type": @"splitter", @"ratio": @0.35, @"children": @[ @"playlist", @"scope" ] };
    NSData *dictData = [NSKeyedArchiver archivedDataWithRootObject:widgetDict];
    ASSERT_TRUE(dictData != nil && dictData.length > 0);
    NSDictionary *restoredDict = [NSKeyedUnarchiver unarchiveObjectWithData:dictData];
    ASSERT_TRUE([restoredDict isKindOfClass:[NSDictionary class]]);
    ASSERT_STR_EQ([restoredDict[@"type"] UTF8String], "splitter");
    ASSERT_DOUBLE_EQ([restoredDict[@"ratio"] doubleValue], 0.35, 1e-6);
    ASSERT_EQ([(NSArray *)restoredDict[@"children"] count], 2);

    /* 2. Custom NSSecureCoding object roundtrip (like a pasteboard serializer for list items) */
    TestCodedTrack *t = [[TestCodedTrack alloc] init];
    t.title = @"Bohemian Rhapsody";
    t.trackIndex = 7;
    t.duration = 354.5;
    const uint8_t bytes[4] = { 0xDE, 0xAD, 0xBE, 0xEF };
    t.rawTag = [NSData dataWithBytes:bytes length:4];

    NSError *err = nil;
    NSData *archived = [NSKeyedArchiver archivedDataWithRootObject:t requiringSecureCoding:YES error:&err];
    ASSERT_TRUE(archived != nil && err == nil);

    TestCodedTrack *decoded = [NSKeyedUnarchiver unarchivedObjectOfClass:[TestCodedTrack class]
                                                                fromData:archived
                                                                   error:&err];
    ASSERT_TRUE(decoded != nil && err == nil);
    ASSERT_STR_EQ([decoded.title UTF8String], "Bohemian Rhapsody");
    ASSERT_EQ(decoded.trackIndex, 7);
    ASSERT_DOUBLE_EQ(decoded.duration, 354.5, 1e-6);
    ASSERT_EQ(decoded.rawTag.length, 4);
    ASSERT_EQ(((const uint8_t *)decoded.rawTag.bytes)[0], 0xDE);
    ASSERT_EQ(((const uint8_t *)decoded.rawTag.bytes)[3], 0xEF);
}

static void test_user_defaults_persistence(void) {
    NSString *suite = @"apekitten_test_suite_persist";
    NSUserDefaults *ud1 = [[NSUserDefaults alloc] initWithSuiteName:suite];
    [ud1 registerDefaults:@{ @"fallbackKey": @"defaultVal" }];
    ASSERT_STR_EQ([[ud1 stringForKey:@"fallbackKey"] UTF8String], "defaultVal");

    [ud1 setObject:@"hello" forKey:@"strKey"];
    [ud1 setInteger:42 forKey:@"intKey"];
    [ud1 setBool:YES forKey:@"boolKey"];
    [ud1 setDouble:3.5 forKey:@"dblKey"];
    ASSERT_TRUE([ud1 synchronize]);

    /* Reload from disk in a fresh instance */
    NSUserDefaults *ud2 = [[NSUserDefaults alloc] initWithSuiteName:suite];
    ASSERT_STR_EQ([[ud2 stringForKey:@"strKey"] UTF8String], "hello");
    ASSERT_EQ([ud2 integerForKey:@"intKey"], 42);
    ASSERT_TRUE([ud2 boolForKey:@"boolKey"]);
    ASSERT_DOUBLE_EQ([ud2 doubleForKey:@"dblKey"], 3.5, 0.001);

    /* Clean up */
    [ud2 removeObjectForKey:@"strKey"];
    ASSERT_TRUE([ud2 stringForKey:@"strKey"] == nil);
    [ud2 synchronize];
}

static void test_foundation_extras_and_geometry(void) {
    /* NSSet / NSMutableSet / NSOrderedSet / NSHashTable / NSCache / NSNull */
    ASSERT_TRUE([NSNull null] == [NSNull null]);
    NSMutableSet *ms = [NSMutableSet setWithCapacity:4];
    [ms addObject:@"a"];
    [ms addObject:@"b"];
    [ms addObject:@"a"];
    ASSERT_EQ(ms.count, 2);
    ASSERT_TRUE([ms containsObject:@"b"]);

    NSOrderedSet *os = [NSOrderedSet orderedSetWithArray:@[ @"x", @"y", @"x" ]];
    ASSERT_EQ(os.count, 2);
    ASSERT_STR_EQ([[os objectAtIndex:1] UTF8String], "y");

    NSCache *cache = [[NSCache alloc] init];
    cache.countLimit = 2;
    [cache setObject:@"v1" forKey:@"k1"];
    [cache setObject:@"v2" forKey:@"k2"];
    [cache setObject:@"v3" forKey:@"k3"];
    ASSERT_TRUE([cache objectForKey:@"k1"] == nil);
    ASSERT_STR_EQ([[cache objectForKey:@"k3"] UTF8String], "v3");

    /* NSNumberFormatter & NSScanner */
    NSNumberFormatter *nf = [[NSNumberFormatter alloc] init];
    NSNumber *num = [nf numberFromString:@"42.5"];
    ASSERT_TRUE(num != nil);
    ASSERT_DOUBLE_EQ(num.doubleValue, 42.5, 1e-6);

    NSScanner *sc = [NSScanner scannerWithString:@"  123 0xFF"];
    int iv = 0;
    unsigned int hv = 0;
    ASSERT_TRUE([sc scanInt:&iv] && iv == 123);
    ASSERT_TRUE([sc scanHexInt:&hv] && hv == 255);

    /* Geometry helpers */
    NSRect r = NSMakeRect(10, 20, 100, 50);
    ASSERT_DOUBLE_EQ(NSWidth(r), 100.0, 1e-6);
    ASSERT_DOUBLE_EQ(NSHeight(r), 50.0, 1e-6);
    ASSERT_DOUBLE_EQ(NSMaxX(r), 110.0, 1e-6);
    ASSERT_DOUBLE_EQ(NSMidY(r), 45.0, 1e-6);
    ASSERT_TRUE(NSPointInRect(NSMakePoint(50, 40), r));
    ASSERT_TRUE(CGRectIntersectsRect(NSRectToCGRect(r), CGRectMake(50, 40, 20, 20)));
    NSRect inset = NSInsetRect(r, 5, 10);
    ASSERT_DOUBLE_EQ(NSWidth(inset), 90.0, 1e-6);
    ASSERT_DOUBLE_EQ(NSHeight(inset), 30.0, 1e-6);
}

@interface TestKVOChild : NSObject
@property (nonatomic, assign, getter=isVisible) BOOL visible;
@end

@implementation TestKVOChild
@end

@interface TestKVOModel : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) NSInteger preset;
@property (nonatomic, assign) double gain;
@property (nonatomic, strong) TestKVOChild *child;
@end

@implementation TestKVOModel
@end

static void *kTestKVOCtx = &kTestKVOCtx;

@interface TestKVOObserver : NSObject
@property (nonatomic, assign) int count;
@property (nonatomic, copy) NSString *lastKeyPath;
@property (nonatomic, strong) id lastOld;
@property (nonatomic, strong) id lastNew;
@property (nonatomic, assign) void *lastContext;
@end

@implementation TestKVOObserver

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    (void)object;
    _count++;
    _lastKeyPath = keyPath;
    _lastOld = [change objectForKey:NSKeyValueChangeOldKey];
    _lastNew = [change objectForKey:NSKeyValueChangeNewKey];
    _lastContext = context;
}

@end

static void test_kvc_and_kvo(void) {
    TestKVOModel *model = [[TestKVOModel alloc] init];
    model.title = @"Initial";
    model.preset = 1;
    model.gain = 0.5;
    TestKVOChild *c1 = [[TestKVOChild alloc] init];
    c1.visible = NO;
    model.child = c1;

    /* KVC get/set */
    ASSERT_STR_EQ([[model valueForKey:@"title"] UTF8String], "Initial");
    [model setValue:@(7) forKey:@"preset"];
    ASSERT_EQ(model.preset, 7);
    ASSERT_EQ([[model valueForKeyPath:@"child.visible"] boolValue], NO);
    [model setValue:@(YES) forKeyPath:@"child.visible"];
    ASSERT_TRUE(c1.isVisible);

    /* Single-key KVO with New + Old + Initial */
    TestKVOObserver *obs = [[TestKVOObserver alloc] init];
    [model addObserver:obs
            forKeyPath:@"preset"
               options:(NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld | NSKeyValueObservingOptionInitial)
               context:kTestKVOCtx];
    ASSERT_EQ(obs.count, 1);
    ASSERT_EQ([obs.lastNew integerValue], 7);
    ASSERT_TRUE(obs.lastContext == kTestKVOCtx);

    /* isa-swizzling must hide the KVO subclass from [model class] */
    ASSERT_TRUE([model class] == [TestKVOModel class]);

    model.preset = 42;
    ASSERT_EQ(obs.count, 2);
    ASSERT_EQ([obs.lastOld integerValue], 7);
    ASSERT_EQ([obs.lastNew integerValue], 42);

    [model removeObserver:obs forKeyPath:@"preset" context:kTestKVOCtx];
    model.preset = 99;
    ASSERT_EQ(obs.count, 2);

    /* Dotted keyPath KVO ("child.visible") + swapping intermediate child */
    TestKVOObserver *pathObs = [[TestKVOObserver alloc] init];
    [model addObserver:pathObs
            forKeyPath:@"child.visible"
               options:(NSKeyValueObservingOptionNew | NSKeyValueObservingOptionInitial)
               context:kTestKVOCtx];
    ASSERT_EQ(pathObs.count, 1);
    ASSERT_TRUE([pathObs.lastNew boolValue] == YES);

    c1.visible = NO;
    ASSERT_EQ(pathObs.count, 2);
    ASSERT_TRUE([pathObs.lastNew boolValue] == NO);

    TestKVOChild *c2 = [[TestKVOChild alloc] init];
    c2.visible = YES;
    model.child = c2;
    ASSERT_EQ(pathObs.count, 3);
    ASSERT_TRUE([pathObs.lastNew boolValue] == YES);

    /* Old child changes should no longer notify; new child should */
    c1.visible = YES;
    ASSERT_EQ(pathObs.count, 3);
    c2.visible = NO;
    ASSERT_EQ(pathObs.count, 4);
    ASSERT_TRUE([pathObs.lastNew boolValue] == NO);

    [model removeObserver:pathObs forKeyPath:@"child.visible" context:kTestKVOCtx];
    c2.visible = YES;
    ASSERT_EQ(pathObs.count, 4);
}

/* +[NSMutableString stringWithString:] (and the other constructors, and -mutableCopy) must return a mutable string:
   appendFormat: on the result crashed with "unrecognized selector sent to class '_NSHeapString'" */
static void test_nsmutablestring_constructors_are_mutable(void) {
    NSMutableString *a = [NSMutableString stringWithString:@"abc"];
    ASSERT_TRUE([a isKindOfClass:[NSMutableString class]]);
    [a appendFormat:@"-%d", 7];
    [a appendString:@"!"];
    ASSERT_STR_EQ([a UTF8String], "abc-7!");
    ASSERT_EQ([a length], 6);

    NSMutableString *b = [NSMutableString stringWithString:@"a string longer than eight characters"];
    [b appendString:@"+"];
    ASSERT_STR_EQ([b UTF8String], "a string longer than eight characters+");

    NSMutableString *c = [NSMutableString stringWithUTF8String:"utf"];
    [c appendFormat:@"%s", "8"];
    ASSERT_STR_EQ([c UTF8String], "utf8");

    NSMutableString *d = [NSMutableString stringWithFormat:@"%d:%@", 1, @"x"];
    [d appendString:@"y"];
    ASSERT_STR_EQ([d UTF8String], "1:xy");

    NSMutableString *e = [[NSMutableString alloc] initWithString:@"init"];
    [e appendString:@"ed"];
    ASSERT_STR_EQ([e UTF8String], "inited");

    /* the source string is untouched, and a mutable copy is independent of it */
    NSString *src = @"literal";
    NSMutableString *f = [src mutableCopy];
    ASSERT_TRUE([f isKindOfClass:[NSMutableString class]]);
    [f appendString:@"+more"];
    ASSERT_STR_EQ([src UTF8String], "literal");
    ASSERT_STR_EQ([f UTF8String], "literal+more");

    NSMutableString *g = [a mutableCopy];
    [g appendString:@"?"];
    ASSERT_STR_EQ([a UTF8String], "abc-7!");
    ASSERT_STR_EQ([g UTF8String], "abc-7!?");

    NSMutableString *h = [NSMutableString stringWithString:@"x"];
    [h setString:@"reset"];
    ASSERT_STR_EQ([h UTF8String], "reset");
}

void run_foundation_tests(void) {
    RUN_TEST(test_nsobject_basics);
    RUN_TEST(test_nsstring_tiny_literals);
    RUN_TEST(test_nsstring_constant_literals);
    RUN_TEST(test_nsstring_heap_strings);
    RUN_TEST(test_nsstring_operations_and_format);
    RUN_TEST(test_nsmutablestring_constructors_are_mutable);
    RUN_TEST(test_collections_and_indexset);
    RUN_TEST(test_sort_comparator_magnitude_and_stability);
    RUN_TEST(test_notifications_json_and_undo);
    RUN_TEST(test_keyed_archiver_roundtrip);
    RUN_TEST(test_user_defaults_persistence);
    RUN_TEST(test_foundation_extras_and_geometry);
    RUN_TEST(test_kvc_and_kvo);
}
