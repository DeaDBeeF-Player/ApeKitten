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

/* A class which names another class than the one it archived (a blob of data, decoded "as an array") */
@interface TestWrongClassCoded : NSObject <NSSecureCoding>
@property (nonatomic, strong) NSData *blob;
@end

@implementation TestWrongClassCoded
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:self.blob forKey:@"blob"]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super init];
    if (self) _blob = [coder decodeObjectOfClass:[NSArray class] forKey:@"blob"];
    return self;
}
@end

/* Only an unarchiver which requires secure coding checks the class: unarchiveObjectWithData: does not (the pasteboard
   reads a program's class so), unarchivedObjectOfClass:fromData:error: does */
static void test_keyed_archiver_secure_class_check(void) {
    TestWrongClassCoded *c = [[TestWrongClassCoded alloc] init];
    c.blob = [NSData dataWithBytes:"abc" length:3];
    NSData *archived = [NSKeyedArchiver archivedDataWithRootObject:c requiringSecureCoding:NO error:nil];
    ASSERT_TRUE(archived != nil);

    TestWrongClassCoded *loose = [NSKeyedUnarchiver unarchiveObjectWithData:archived];
    ASSERT_TRUE(loose != nil);
    ASSERT_EQ(loose.blob.length, 3);

    TestWrongClassCoded *strict = [NSKeyedUnarchiver unarchivedObjectOfClass:[TestWrongClassCoded class]
                                                                    fromData:archived
                                                                       error:nil];
    ASSERT_TRUE(strict != nil);
    ASSERT_TRUE(strict.blob == nil);

    /* and the strict one does not leave the setting behind */
    loose = [NSKeyedUnarchiver unarchiveObjectWithData:archived];
    ASSERT_EQ(loose.blob.length, 3);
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

static int g_hash_items_deallocated = 0;

@interface TestHashItem : NSObject
@property (nonatomic, assign) int index;
@end

@implementation TestHashItem
- (void)dealloc {
    g_hash_items_deallocated++;
}
@end

/* More than one batch of fast enumeration, which asks for 16 objects at a time */
#define HASH_ITEM_COUNT 40

static NSMutableArray *fill_hash_table(NSHashTable *table) {
    NSMutableArray *items = [NSMutableArray array];
    for (int i = 0; i < HASH_ITEM_COUNT; i++) {
        TestHashItem *item = [[TestHashItem alloc] init];
        item.index = i;
        [items addObject:item];
        [table addObject:item];
    }
    return items;
}

static void test_nshashtable_fast_enumeration(void) {
    NSHashTable *table = [NSHashTable weakObjectsHashTable];
    int empty = 0;
    for (id obj in table) {
        (void)obj;
        empty++;
    }
    ASSERT_EQ(empty, 0);

    NSMutableArray *items = fill_hash_table(table);
    int seen[HASH_ITEM_COUNT] = { 0 };
    for (TestHashItem *item in table) {
        seen[item.index]++;
    }
    for (int i = 0; i < HASH_ITEM_COUNT; i++) {
        ASSERT_EQ(seen[i], 1);
    }
    ASSERT_EQ(items.count, HASH_ITEM_COUNT);
}

static void test_nshashtable_holds_its_objects_weakly(void) {
    NSHashTable *table = [NSHashTable weakObjectsHashTable];
    g_hash_items_deallocated = 0;
    NSMutableArray *items = nil;
    @autoreleasepool {
        items = fill_hash_table(table);
        /* every even one goes away */
        for (int i = HASH_ITEM_COUNT - 2; i >= 0; i -= 2) {
            [items removeObjectAtIndex:(NSUInteger)i];
        }
    }
    ASSERT_EQ(g_hash_items_deallocated, HASH_ITEM_COUNT / 2);
    @autoreleasepool {
        ASSERT_EQ(table.count, HASH_ITEM_COUNT / 2);
        ASSERT_EQ(table.allObjects.count, HASH_ITEM_COUNT / 2);
        int visited = 0;
        for (TestHashItem *item in table) {
            ASSERT_EQ(item.index % 2, 1);
            visited++;
        }
        ASSERT_EQ(visited, HASH_ITEM_COUNT / 2);
        items = nil;
    }
    ASSERT_EQ(g_hash_items_deallocated, HASH_ITEM_COUNT);
    ASSERT_EQ(table.count, 0);
    for (id obj in table) {
        ASSERT_TRUE(obj == nil);
    }
}

static void test_nshashtable_enumeration_keeps_objects_alive(void) {
    NSHashTable *table = [NSHashTable weakObjectsHashTable];
    g_hash_items_deallocated = 0;
    NSMutableArray *items = nil;
    @autoreleasepool {
        items = fill_hash_table(table);
    }
    @autoreleasepool {
        int visited = 0;
        int sum = 0;
        for (TestHashItem *item in table) {
            /* the last strong references of the program go away, between the batches too */
            [items removeAllObjects];
            @autoreleasepool {
                sum += item.index;
            }
            visited++;
        }
        ASSERT_EQ(visited, HASH_ITEM_COUNT);
        ASSERT_EQ(sum, HASH_ITEM_COUNT * (HASH_ITEM_COUNT - 1) / 2);
        ASSERT_EQ(g_hash_items_deallocated, 0);
    }
    ASSERT_EQ(g_hash_items_deallocated, HASH_ITEM_COUNT);
    ASSERT_EQ(table.count, 0);
}

static void test_nshashtable_methods(void) {
    NSHashTable *table = [NSHashTable weakObjectsHashTable];
    NSMutableArray *items = fill_hash_table(table);
    TestHashItem *first = items[0];
    [table addObject:first];
    [table addObject:nil];
    ASSERT_EQ(table.count, HASH_ITEM_COUNT);
    ASSERT_TRUE([table containsObject:first]);
    ASSERT_TRUE(![table containsObject:nil]);

    [table removeObject:first];
    [table removeObject:nil];
    ASSERT_TRUE(![table containsObject:first]);
    ASSERT_EQ(table.count, HASH_ITEM_COUNT - 1);

    NSEnumerator *enumerator = [table objectEnumerator];
    ASSERT_TRUE([enumerator nextObject] == items[1]);
    int rest = 0;
    for (id obj in enumerator) {
        (void)obj;
        rest++;
    }
    ASSERT_EQ(rest, HASH_ITEM_COUNT - 2);
    ASSERT_TRUE([enumerator nextObject] == nil);
    enumerator = [table objectEnumerator];
    ASSERT_TRUE([enumerator nextObject] != nil);
    ASSERT_EQ(enumerator.allObjects.count, HASH_ITEM_COUNT - 2);
    ASSERT_TRUE([enumerator nextObject] == nil);

    [table removeAllObjects];
    ASSERT_EQ(table.count, 0);
    ASSERT_TRUE([[table objectEnumerator] nextObject] == nil);
}

/* A table which is not asked to be weak retains its objects, as Apple's */
static void test_nshashtable_from_init_retains(void) {
    NSHashTable *table = [[NSHashTable alloc] init];
    g_hash_items_deallocated = 0;
    @autoreleasepool {
        NSMutableArray *items = fill_hash_table(table);
        [items removeAllObjects];
    }
    ASSERT_EQ(g_hash_items_deallocated, 0);
    @autoreleasepool {
        ASSERT_EQ(table.count, HASH_ITEM_COUNT);
        int visited = 0;
        for (id obj in table) {
            (void)obj;
            visited++;
        }
        ASSERT_EQ(visited, HASH_ITEM_COUNT);
        [table removeAllObjects];
    }
    ASSERT_EQ(g_hash_items_deallocated, HASH_ITEM_COUNT);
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

/* The expected values of the URL tests are those of Apple's Foundation (which also decomposes accented letters; here
   names keep their bytes) */
#define ASSERT_URL(url, absolute, thePath) do { \
    NSURL *_u = (url); \
    ASSERT_STR_EQ(_u.absoluteString.UTF8String, (absolute)); \
    ASSERT_STR_EQ(_u.path.UTF8String, (thePath)); \
} while (0)

static void test_nsurl_file_paths_are_encoded(void) {
#ifdef _WIN32
#define ROOT "C:"
#define URL_ROOT "file:///C:"
#else
#define ROOT ""
#define URL_ROOT "file://"
    ASSERT_URL([NSURL fileURLWithPath:@"/nx/\\" isDirectory:NO], "file:///nx/%5C", "/nx/\\");
#endif
    ASSERT_URL([NSURL fileURLWithPath:@ROOT "/nx/ !\"#$%&'()*+,-.:;<=>?@[]^_`{|}~" isDirectory:NO],
               URL_ROOT "/nx/%20!%22%23$%25&'()*+,-.:%3B%3C=%3E%3F@%5B%5D%5E_%60%7B%7C%7D~",
               ROOT "/nx/ !\"#$%&'()*+,-.:;<=>?@[]^_`{|}~");

    NSURL *url = [NSURL fileURLWithPath:@ROOT "/nx/a b/100% #1 [x];\u00e9 \u65e5.flac"];
    ASSERT_URL(url, URL_ROOT "/nx/a%20b/100%25%20%231%20%5Bx%5D%3B%C3%A9%20%E6%97%A5.flac",
               ROOT "/nx/a b/100% #1 [x];\u00e9 \u65e5.flac");
    ASSERT_TRUE(url.isFileURL);
    ASSERT_STR_EQ(url.scheme.UTF8String, "file");
    ASSERT_STR_EQ(url.lastPathComponent.UTF8String, "100% #1 [x];\u00e9 \u65e5.flac");
    ASSERT_STR_EQ(url.pathExtension.UTF8String, "flac");
    /* and back from the string */
    NSURL *parsed = [NSURL URLWithString:url.absoluteString];
    ASSERT_URL(parsed, url.absoluteString.UTF8String, url.path.UTF8String);

    ASSERT_URL([NSURL fileURLWithPath:@ROOT "/nx/a b" isDirectory:YES], URL_ROOT "/nx/a%20b/", ROOT "/nx/a b");
    ASSERT_URL([NSURL fileURLWithPath:@ROOT "/nx/a/"], URL_ROOT "/nx/a/", ROOT "/nx/a");
    ASSERT_URL([NSURL fileURLWithPath:@ROOT "/nx/a/" isDirectory:NO], URL_ROOT "/nx/a", ROOT "/nx/a");
    ASSERT_URL([NSURL fileURLWithPath:@ROOT "/"], URL_ROOT "/", ROOT "/");
    ASSERT_STR_EQ([NSURL fileURLWithPath:@ROOT "/"].lastPathComponent.UTF8String,
#ifdef _WIN32
                  "C:");
#else
                  "/");
#endif
    ASSERT_TRUE([NSURL fileURLWithPath:@""] == nil);

    /* a relative path is in the current directory */
    NSURL *relative = [NSURL fileURLWithPath:@"nx/./b/../c d" isDirectory:NO];
    ASSERT_TRUE([relative.absoluteString hasPrefix:@"file:///"]);
    ASSERT_TRUE([relative.absoluteString hasSuffix:@"/nx/c%20d"]);
    ASSERT_TRUE([relative.path hasSuffix:@"/nx/c d"]);
    ASSERT_TRUE(relative.path.length > strlen("/nx/c d"));
}

static void test_nsurl_strings_are_parsed(void) {
    NSURL *url = [NSURL URLWithString:@"file:///tmp/a%20b/%23%C3%A9.mp3"];
    ASSERT_URL(url, "file:///tmp/a%20b/%23%C3%A9.mp3", "/tmp/a b/#\u00e9.mp3");
    ASSERT_STR_EQ(url.pathExtension.UTF8String, "mp3");
    ASSERT_URL([NSURL URLWithString:@"file://localhost/tmp/a"], "file://localhost/tmp/a", "/tmp/a");
    ASSERT_URL([NSURL URLWithString:@"file:/tmp/x?q=1#f"], "file:/tmp/x?q=1#f", "/tmp/x");
    ASSERT_URL([NSURL URLWithString:@"file:///tmp/dir/"], "file:///tmp/dir/", "/tmp/dir");
    ASSERT_URL([NSURL URLWithString:@"file:///tmp/a%2Fb%00"], "file:///tmp/a%2Fb%00", "/tmp/a%2Fb%00");
    ASSERT_URL([NSURL URLWithString:@"file:///a%20b c/%zz/[x]\u00e9"],
               "file:///a%20b%20c/%25zz/%5Bx%5D%C3%A9", "/a b c/%zz/[x]\u00e9");
    ASSERT_TRUE([NSURL URLWithString:@"FILE:///tmp/x"].isFileURL);
    ASSERT_TRUE([NSURL URLWithString:@"file://"].path == nil);

    NSURL *http = [NSURL URLWithString:@"http://[::1]:80/a%20b/c d.txt?q=/z.mp3&x=[1]#f#g"];
    ASSERT_STR_EQ(http.absoluteString.UTF8String, "http://[::1]:80/a%20b/c%20d.txt?q=/z.mp3&x=%5B1%5D#f%23g");
    ASSERT_STR_EQ(http.scheme.UTF8String, "http");
    ASSERT_TRUE(!http.isFileURL);
    ASSERT_STR_EQ(http.lastPathComponent.UTF8String, "c d.txt");
    ASSERT_STR_EQ(http.pathExtension.UTF8String, "txt");
    ASSERT_STR_EQ([NSURL URLWithString:@"http://h.com"].lastPathComponent.UTF8String, "");

#ifdef _WIN32
    ASSERT_URL([NSURL URLWithString:@"file:///C:/Music/a%20b.flac"], "file:///C:/Music/a%20b.flac",
               "C:/Music/a b.flac");
    ASSERT_URL([NSURL URLWithString:@"file://localhost/C:/x"], "file://localhost/C:/x", "C:/x");
    ASSERT_URL([NSURL URLWithString:@"file://C:/x"], "file://C:/x", "C:/x");
    ASSERT_URL([NSURL URLWithString:@"file:///C%3A%5Cx%5Cy"], "file:///C%3A%5Cx%5Cy", "C:/x/y");
    ASSERT_URL([NSURL URLWithString:@"file:///C:/"], "file:///C:/", "C:/");
    ASSERT_URL([NSURL URLWithString:@"file://server/share/x%20y.mp3"], "file://server/share/x%20y.mp3",
               "//server/share/x y.mp3");
    ASSERT_URL([NSURL URLWithString:@"file:////server/share"], "file:////server/share", "//server/share");
#else
    /* the host is not part of the path */
    ASSERT_URL([NSURL URLWithString:@"file://server/share/x.mp3"], "file://server/share/x.mp3", "/share/x.mp3");
    ASSERT_URL([NSURL URLWithString:@"file:////srv/sh"], "file:////srv/sh", "//srv/sh");
#endif
}

static void test_nsurl_appending_components(void) {
    NSURL *base = [NSURL fileURLWithPath:@ROOT "/nx/a" isDirectory:YES];
    NSURL *url = [base URLByAppendingPathComponent:@"b c#.txt"];
    ASSERT_URL(url, URL_ROOT "/nx/a/b%20c%23.txt", ROOT "/nx/a/b c#.txt");
    ASSERT_STR_EQ(url.lastPathComponent.UTF8String, "b c#.txt");
    ASSERT_STR_EQ(url.pathExtension.UTF8String, "txt");
    ASSERT_URL([base URLByAppendingPathComponent:@"/100%20" isDirectory:NO], URL_ROOT "/nx/a/100%2520",
               ROOT "/nx/a/100%20");
    ASSERT_URL([base URLByAppendingPathComponent:@"s" isDirectory:YES], URL_ROOT "/nx/a/s/", ROOT "/nx/a/s");
    ASSERT_URL([base URLByAppendingPathComponent:@""], URL_ROOT "/nx/a/", ROOT "/nx/a");
    ASSERT_URL([[NSURL fileURLWithPath:@ROOT "/"] URLByAppendingPathComponent:@"x"], URL_ROOT "/x", ROOT "/x");
    ASSERT_STR_EQ([[NSURL URLWithString:@"http://h.com/a?q=1"] URLByAppendingPathComponent:@"b c"]
                      .absoluteString.UTF8String, "http://h.com/a/b%20c?q=1");
    ASSERT_STR_EQ([[NSURL URLWithString:@"http://h.com"] URLByAppendingPathComponent:@"b"].absoluteString.UTF8String,
                  "http://h.com/b");
    ASSERT_STR_EQ([[NSURL URLWithString:@"file://server/share"] URLByAppendingPathComponent:@"a b" isDirectory:NO]
                      .absoluteString.UTF8String, "file://server/share/a%20b");

    ASSERT_STR_EQ(@"/".lastPathComponent.UTF8String, "/");
    ASSERT_STR_EQ(@"/a".stringByDeletingLastPathComponent.UTF8String, "/");
}

/* A directory which is there gets a trailing separator in its URL, and the path leads to what was written */
static void test_nsurl_on_the_file_system(void) {
    NSFileManager *files = [NSFileManager defaultManager];
    NSString *top = [NSString stringWithFormat:@"%s/url test \u00e9", cr_test_scratch_dir()];
    NSURL *topURL = [NSURL fileURLWithPath:top isDirectory:YES];
    NSURL *sub = [topURL URLByAppendingPathComponent:@"sub #1" isDirectory:YES];
    ASSERT_TRUE([files createDirectoryAtURL:sub withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSURL *file = [sub URLByAppendingPathComponent:@"100% \u65e5.txt"];
    ASSERT_TRUE([[NSData dataWithBytes:"here" length:4] writeToURL:file options:0 error:NULL]);

    ASSERT_TRUE([[NSURL fileURLWithPath:top].absoluteString hasSuffix:@"/url%20test%20%C3%A9/"]);
    ASSERT_TRUE([[topURL URLByAppendingPathComponent:@"sub #1"].absoluteString hasSuffix:@"/sub%20%231/"]);
    ASSERT_EQ([NSData dataWithContentsOfURL:[NSURL URLWithString:file.absoluteString]].length, 4);
    NSArray<NSURL *> *listed = [files contentsOfDirectoryAtURL:sub includingPropertiesForKeys:nil options:0 error:NULL];
    ASSERT_EQ(listed.count, 1);
    ASSERT_STR_EQ(listed[0].absoluteString.UTF8String, file.absoluteString.UTF8String);
    ASSERT_STR_EQ(listed[0].path.UTF8String, file.path.UTF8String);

    ASSERT_TRUE([files removeItemAtPath:file.path error:NULL]);
    ASSERT_TRUE([files removeItemAtPath:sub.path error:NULL]);
    ASSERT_TRUE([files removeItemAtPath:topURL.path error:NULL]);
}

/* The folder the tests write their files in is absolute (so it does not depend on the working directory or on where
   the checkout is), there, and this run's own (a file in it is not seen by another run) */
static void test_scratch_folder_is_absolute_and_of_this_run(void) {
    NSString *folder = @(cr_test_scratch_dir());
    BOOL isDirectory = NO;
    ASSERT_TRUE([[NSFileManager defaultManager] fileExistsAtPath:folder isDirectory:&isDirectory] && isDirectory);
    ASSERT_TRUE([folder hasPrefix:@"/"] || (folder.length > 2 && [folder characterAtIndex:1] == ':'));
    ASSERT_TRUE(getenv("CR_TEST_FILES") != NULL || [folder rangeOfString:@"apekitten-tests-"].location != NSNotFound);
    ASSERT_STR_EQ(cr_test_scratch_dir(), folder.UTF8String);
}

#ifdef _WIN32
static void test_nsurl_windows_paths(void) {
    NSURL *url = [NSURL fileURLWithPath:@"C:\\Music\\A & B\\\u00e9.flac"];
    ASSERT_URL(url, "file:///C:/Music/A%20&%20B/%C3%A9.flac", "C:/Music/A & B/\u00e9.flac");
    ASSERT_STR_EQ(url.lastPathComponent.UTF8String, "\u00e9.flac");
    ASSERT_STR_EQ([url URLByAppendingPathComponent:@"x\\y" isDirectory:NO].path.UTF8String,
                  "C:/Music/A & B/\u00e9.flac/x/y");
    ASSERT_URL([NSURL fileURLWithPath:@"C:\\"], "file:///C:/", "C:/");
    ASSERT_URL([NSURL fileURLWithPath:@"\\\\server\\share\\a b.mp3" isDirectory:NO],
               "file://server/share/a%20b.mp3", "//server/share/a b.mp3");
    ASSERT_URL([NSURL fileURLWithPath:@"//server/share/dir" isDirectory:YES], "file://server/share/dir/",
               "//server/share/dir");
    ASSERT_URL([NSURL fileURLWithPath:@"\\\\?\\C:\\long\\x" isDirectory:NO], "file:///C:/long/x", "C:/long/x");
    ASSERT_URL([NSURL fileURLWithPath:@"\\\\?\\UNC\\server\\share\\x" isDirectory:NO], "file://server/share/x",
               "//server/share/x");
    /* rooted: on the current drive */
    NSString *rooted = [NSURL fileURLWithPath:@"\\nx\\a" isDirectory:NO].path;
    ASSERT_EQ(rooted.length, strlen("C:/nx/a"));
    ASSERT_TRUE([rooted hasSuffix:@":/nx/a"]);

    NSString *path = @"C:\\dir.x\\name.tar.gz";
    ASSERT_STR_EQ(path.lastPathComponent.UTF8String, "name.tar.gz");
    ASSERT_STR_EQ(path.pathExtension.UTF8String, "gz");
    ASSERT_STR_EQ(path.stringByDeletingLastPathComponent.UTF8String, "C:\\dir.x");
    ASSERT_STR_EQ(path.stringByDeletingPathExtension.UTF8String, "C:\\dir.x\\name.tar");
    ASSERT_STR_EQ(@"C:\\dir.x\\name".stringByDeletingPathExtension.UTF8String, "C:\\dir.x\\name");
    ASSERT_STR_EQ(@"C:\\dir\\".lastPathComponent.UTF8String, "dir");
    ASSERT_STR_EQ(@"C:\\x".stringByDeletingLastPathComponent.UTF8String, "C:\\");
    ASSERT_STR_EQ(@"C:/".stringByDeletingLastPathComponent.UTF8String, "C:/");
    ASSERT_STR_EQ([@"C:\\dir\\" stringByAppendingPathComponent:@"a"].UTF8String, "C:\\dir/a");
}
#endif
#undef ROOT
#undef URL_ROOT

/* copy and mutableCopy give a set of its own, equality, ranges, bulk add and remove, and shifting for inserted rows */
static void test_index_set_copies_and_bulk_operations(void) {
    NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
    [set addIndex:1];
    [set addIndex:3];
    NSMutableIndexSet *mutable = [set mutableCopy];
    [mutable addIndex:0];
    ASSERT_EQ(set.count, 2);     /* the copy is not the set */
    ASSERT_EQ(mutable.count, 3);
    NSIndexSet *frozen = [set copy];
    [set addIndex:7];
    ASSERT_EQ(frozen.count, 2);  /* nor is an immutable copy of a mutable set */
    ASSERT_TRUE([frozen isEqualToIndexSet:[NSIndexSet indexSetWithIndex:1]] == NO);
    NSMutableIndexSet *same = [NSMutableIndexSet indexSet];
    [same addIndex:1];
    [same addIndex:3];
    ASSERT_TRUE([frozen isEqualToIndexSet:same]);
    ASSERT_TRUE(![frozen isEqualToIndexSet:set]);
    ASSERT_TRUE([[NSIndexSet indexSet] isEqualToIndexSet:[NSIndexSet indexSet]]);

    NSMutableIndexSet *bulk = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 10)];
    ASSERT_EQ([bulk countOfIndexesInRange:NSMakeRange(2, 5)], 5);
    ASSERT_EQ([bulk countOfIndexesInRange:NSMakeRange(8, 10)], 2);
    ASSERT_EQ([bulk countOfIndexesInRange:NSMakeRange(20, 4)], 0);
    [bulk removeIndexesInRange:NSMakeRange(2, 3)];
    ASSERT_EQ(bulk.count, 7);
    ASSERT_TRUE(![bulk containsIndex:3]);
    [bulk removeIndexes:same]; /* (1 is in the set, 3 is not) */
    ASSERT_EQ(bulk.count, 6);
    [bulk addIndexes:same];
    ASSERT_EQ(bulk.count, 8);
    ASSERT_TRUE([bulk containsIndex:3]);

    /* two rows are inserted at 4: what is at 4 or after moves by 2; one is removed at 1: those after move back */
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    [rows addIndex:2];
    [rows addIndex:4];
    [rows addIndex:9];
    [rows shiftIndexesStartingAtIndex:4 by:2];
    ASSERT_TRUE([rows containsIndex:2] && [rows containsIndex:6] && [rows containsIndex:11]);
    ASSERT_EQ(rows.count, 3);
    [rows shiftIndexesStartingAtIndex:2 by:-1];
    ASSERT_TRUE([rows containsIndex:1] && [rows containsIndex:5] && [rows containsIndex:10]);
}

/* An index set of many indexes is built, searched and shrunk by bisection, not by scanning */
static void test_index_set_with_many_indexes(void) {
    NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
    const NSUInteger n = 200000;
    for (NSUInteger i = 0; i < n; i++) {
        [set addIndex:i * 2]; /* in order: appended */
    }
    for (NSUInteger i = 1000; i > 0; i--) {
        [set addIndex:i * 2 - 1]; /* in between, from the end */
    }
    ASSERT_EQ(set.count, n + 1000);
    ASSERT_EQ(set.firstIndex, 0);
    ASSERT_EQ(set.lastIndex, (n - 1) * 2);
    for (NSUInteger i = 0; i < n * 2; i += 997) {
        ASSERT_TRUE([set containsIndex:i] == (i % 2 == 0 || i < 2000));
    }
    ASSERT_TRUE(![set containsIndex:n * 2]);
    ASSERT_EQ([set indexGreaterThanIndex:41], 42);
    ASSERT_EQ([set indexGreaterThanIndex:(n - 1) * 2], NSNotFound);
    ASSERT_EQ([set indexGreaterThanIndex:NSUIntegerMax], NSNotFound);
    for (NSUInteger i = 1000; i > 0; i--) {
        [set removeIndex:i * 2 - 1]; /* the odd ones, from the end */
    }
    ASSERT_EQ(set.count, n);
    ASSERT_TRUE(![set containsIndex:7]);
    ASSERT_TRUE([set containsIndex:8]);
    ASSERT_EQ([set indexGreaterThanIndex:7], 8);
    [set removeIndex:5]; /* not there */
    ASSERT_EQ(set.count, n);
}

void run_foundation_tests(void) {
    RUN_TEST(test_index_set_copies_and_bulk_operations);
    RUN_TEST(test_index_set_with_many_indexes);
#ifdef _WIN32
    RUN_TEST(test_nsurl_windows_paths);
#endif
    RUN_TEST(test_nsurl_file_paths_are_encoded);
    RUN_TEST(test_nsurl_strings_are_parsed);
    RUN_TEST(test_nsurl_appending_components);
    RUN_TEST(test_nsurl_on_the_file_system);
    RUN_TEST(test_scratch_folder_is_absolute_and_of_this_run);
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
    RUN_TEST(test_keyed_archiver_secure_class_check);
    RUN_TEST(test_user_defaults_persistence);
    RUN_TEST(test_foundation_extras_and_geometry);
    RUN_TEST(test_nshashtable_fast_enumeration);
    RUN_TEST(test_nshashtable_holds_its_objects_weakly);
    RUN_TEST(test_nshashtable_enumeration_keeps_objects_alive);
    RUN_TEST(test_nshashtable_methods);
    RUN_TEST(test_nshashtable_from_init_retains);
    RUN_TEST(test_kvc_and_kvo);
}
