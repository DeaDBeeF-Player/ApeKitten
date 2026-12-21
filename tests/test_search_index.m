/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Searches by index: -[NSArray indexOfObjectPassingTest:] and its siblings (options, an index set, a set of results),
 * and -[NSMenu indexOfItemWith...]. The expected values are what AppKit/Foundation returns (probed on macOS). Suite
 * "searchindex" (GTK, --suite=searchindex) and "search_index" (Windows).
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"

/* The blocks of the searches have the parameters of AppKit's signature, which a test does not always use */
#pragma clang diagnostic ignored "-Wunused-parameter"

@interface SearchTarget : NSObject
- (void)first:(id)sender;
- (void)second:(id)sender;
@end

@implementation SearchTarget
- (void)first:(id)sender {}
- (void)second:(id)sender {}
@end

static BOOL (^lengthIsTwo(void))(id, NSUInteger, BOOL *) {
    return ^BOOL(id object, NSUInteger idx, BOOL *stop) {
        return [(NSString *)object length] == 2;
    };
}

static NSArray<NSString *> *sample(void) {
    return @[ @"a", @"bb", @"cc", @"d", @"ee" ];
}

static NSArray<NSNumber *> *indexesOf(NSIndexSet *set) {
    NSMutableArray *result = [NSMutableArray array];
    for (NSUInteger i = set.firstIndex; i != (NSUInteger)NSNotFound; i = [set indexGreaterThanIndex:i]) {
        [result addObject:@(i)];
    }
    return result;
}

static void test_array_index_passing_test(void) {
    NSArray<NSString *> *a = sample();
    ASSERT_EQ([a indexOfObjectPassingTest:lengthIsTwo()], 1);
    ASSERT_EQ([a indexOfObjectWithOptions:NSEnumerationReverse passingTest:lengthIsTwo()], 4);
    ASSERT_EQ([a indexOfObjectWithOptions:0 passingTest:lengthIsTwo()], 1);
    ASSERT_EQ([a indexOfObjectWithOptions:NSEnumerationConcurrent passingTest:^BOOL(id o, NSUInteger i, BOOL *s) {
        return [o length] == 1;
    }] != (NSUInteger)NSNotFound, 1);
    ASSERT_EQ([a indexOfObjectPassingTest:^BOOL(id o, NSUInteger i, BOOL *s) { return NO; }], (NSUInteger)NSNotFound);
    ASSERT_EQ([@[] indexOfObjectPassingTest:lengthIsTwo()], (NSUInteger)NSNotFound);
}

static void test_array_index_passing_test_stop(void) {
    NSArray<NSString *> *a = sample();
    __block NSMutableArray *visited = [NSMutableArray array];
    /* *stop ends the search; a match at the same call is still returned */
    NSUInteger found = [a indexOfObjectPassingTest:^BOOL(id o, NSUInteger i, BOOL *s) {
        [visited addObject:@(i)];
        if (i == 1) *s = YES;
        return i == 1;
    }];
    ASSERT_EQ(found, 1);
    ASSERT_TRUE(([visited isEqualToArray:@[ @0, @1 ]]));
    /* stopped without a match: the later match is never found */
    [visited removeAllObjects];
    found = [a indexOfObjectPassingTest:^BOOL(id o, NSUInteger i, BOOL *s) {
        [visited addObject:@(i)];
        if (i == 1) *s = YES;
        return i == 3;
    }];
    ASSERT_EQ(found, (NSUInteger)NSNotFound);
    ASSERT_TRUE(([visited isEqualToArray:@[ @0, @1 ]]));
}

static void test_array_index_at_indexes(void) {
    NSArray<NSString *> *a = sample();
    NSIndexSet *tail = [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(2, 3)];
    ASSERT_EQ([a indexOfObjectAtIndexes:tail options:0 passingTest:lengthIsTwo()], 2);
    ASSERT_EQ([a indexOfObjectAtIndexes:tail options:NSEnumerationReverse passingTest:lengthIsTwo()], 4);
    ASSERT_EQ([a indexOfObjectAtIndexes:[NSIndexSet indexSet] options:0 passingTest:lengthIsTwo()],
              (NSUInteger)NSNotFound);
    ASSERT_EQ([a indexOfObjectAtIndexes:[NSIndexSet indexSetWithIndex:0] options:0 passingTest:lengthIsTwo()],
              (NSUInteger)NSNotFound);
    NSMutableArray *visited = [NSMutableArray array];
    [a indexOfObjectAtIndexes:tail options:NSEnumerationReverse passingTest:^BOOL(id o, NSUInteger i, BOOL *s) {
        [visited addObject:@(i)];
        return NO;
    }];
    ASSERT_TRUE(([visited isEqualToArray:@[ @4, @3, @2 ]]));
}

static void test_array_indexes_passing_test(void) {
    NSArray<NSString *> *a = sample();
    ASSERT_TRUE(([indexesOf([a indexesOfObjectsPassingTest:lengthIsTwo()]) isEqualToArray:@[ @1, @2, @4 ]]));
    NSIndexSet *none = [a indexesOfObjectsPassingTest:^BOOL(id o, NSUInteger i, BOOL *s) { return NO; }];
    ASSERT_TRUE(none != nil);
    ASSERT_EQ(none.count, 0);

    /* *stop ends the search; the matches until then are kept */
    NSMutableArray *visited = [NSMutableArray array];
    NSIndexSet *stopped = [a indexesOfObjectsPassingTest:^BOOL(id o, NSUInteger i, BOOL *s) {
        [visited addObject:@(i)];
        if (i == 2) *s = YES;
        return i >= 1;
    }];
    ASSERT_TRUE(([indexesOf(stopped) isEqualToArray:@[ @1, @2 ]]));
    ASSERT_TRUE(([visited isEqualToArray:@[ @0, @1, @2 ]]));

    /* the order of the calls is reversed, the result is a set */
    [visited removeAllObjects];
    NSIndexSet *reverse = [a indexesOfObjectsWithOptions:NSEnumerationReverse passingTest:^BOOL(id o, NSUInteger i, BOOL *s) {
        [visited addObject:@(i)];
        return i >= 3;
    }];
    ASSERT_TRUE(([indexesOf(reverse) isEqualToArray:@[ @3, @4 ]]));
    ASSERT_TRUE(([visited isEqualToArray:@[ @4, @3, @2, @1, @0 ]]));

    NSIndexSet *tail = [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(2, 3)];
    NSIndexSet *inTail = [a indexesOfObjectsAtIndexes:tail options:0 passingTest:lengthIsTwo()];
    ASSERT_TRUE(([indexesOf(inTail) isEqualToArray:@[ @2, @4 ]]));
}

static void test_menu_index_of_item_with_title(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"m"];
    [menu addItemWithTitle:@"One" action:NULL keyEquivalent:@""];
    [menu addItemWithTitle:@"One" action:NULL keyEquivalent:@""];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Two" action:NULL keyEquivalent:@""];
    ASSERT_EQ([menu indexOfItemWithTitle:@"One"], 0);
    ASSERT_EQ([menu indexOfItemWithTitle:@"Two"], 3);
    ASSERT_EQ([menu indexOfItemWithTitle:@"one"], -1);
    ASSERT_EQ([menu indexOfItemWithTitle:@"nothing"], -1);
    /* the title of a separator is "" */
    ASSERT_EQ([menu indexOfItemWithTitle:@""], 2);
    ASSERT_EQ([[[NSMenu alloc] initWithTitle:@"e"] indexOfItemWithTitle:@"One"], -1);
}

static void test_menu_index_of_item_with_tag_and_object(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"m"];
    NSMenuItem *a = [menu addItemWithTitle:@"A" action:NULL keyEquivalent:@""];
    a.tag = 5;
    a.representedObject = @"rep";
    NSMenuItem *b = [menu addItemWithTitle:@"B" action:NULL keyEquivalent:@""];
    b.tag = 5;
    b.representedObject = @"rep";
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *c = [menu addItemWithTitle:@"C" action:NULL keyEquivalent:@""];
    c.submenu = [[NSMenu alloc] initWithTitle:@"c"];
    [menu addItemWithTitle:@"D" action:NULL keyEquivalent:@""];

    ASSERT_EQ([menu indexOfItemWithTag:5], 0);
    ASSERT_EQ([menu indexOfItemWithTag:9], -1);
    ASSERT_EQ([menu indexOfItemWithTag:0], 2); /* the first item with the default tag */

    ASSERT_EQ([menu indexOfItemWithRepresentedObject:@"rep"], 0);
    /* isEqual:, not identity */
    NSString *copy = [@"re" stringByAppendingString:@"p"];
    ASSERT_EQ([menu indexOfItemWithRepresentedObject:copy], 0);
    ASSERT_EQ([menu indexOfItemWithRepresentedObject:@"other"], -1);
    /* nil: the first plain item without an object; not a separator, not an item with a submenu */
    ASSERT_EQ([menu indexOfItemWithRepresentedObject:nil], 4);
    /* an item with a submenu is found by its object */
    c.representedObject = @"sub";
    ASSERT_EQ([menu indexOfItemWithRepresentedObject:@"sub"], 3);
}

static void test_menu_index_of_item_with_submenu(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"m"];
    [menu addItemWithTitle:@"A" action:NULL keyEquivalent:@""];
    NSMenuItem *b = [menu addItemWithTitle:@"B" action:NULL keyEquivalent:@""];
    NSMenu *submenu = [[NSMenu alloc] initWithTitle:@"b"];
    b.submenu = submenu;
    ASSERT_EQ([menu indexOfItemWithSubmenu:submenu], 1);
    ASSERT_EQ([menu indexOfItemWithSubmenu:[[NSMenu alloc] initWithTitle:@"b"]], -1);
    ASSERT_EQ([menu indexOfItemWithSubmenu:nil], 0);
}

static void test_menu_index_of_item_with_target_and_action(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"m"];
    SearchTarget *t1 = [SearchTarget new];
    SearchTarget *t2 = [SearchTarget new];
    NSMenuItem *a = [menu addItemWithTitle:@"A" action:@selector(first:) keyEquivalent:@""];
    a.target = t1;
    NSMenuItem *b = [menu addItemWithTitle:@"B" action:@selector(second:) keyEquivalent:@""];
    b.target = t2;
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *c = [menu addItemWithTitle:@"C" action:NULL keyEquivalent:@""];
    c.submenu = [[NSMenu alloc] initWithTitle:@"c"];
    [menu addItemWithTitle:@"D" action:@selector(first:) keyEquivalent:@""];

    ASSERT_EQ([menu indexOfItemWithTarget:t1 andAction:@selector(first:)], 0);
    ASSERT_EQ([menu indexOfItemWithTarget:t2 andAction:@selector(second:)], 1);
    ASSERT_EQ([menu indexOfItemWithTarget:t1 andAction:@selector(second:)], -1);
    /* nil matches only items without a target */
    ASSERT_EQ([menu indexOfItemWithTarget:nil andAction:@selector(first:)], 4);
    ASSERT_EQ([menu indexOfItemWithTarget:nil andAction:@selector(second:)], -1);
    /* NULL action: any action */
    ASSERT_EQ([menu indexOfItemWithTarget:t1 andAction:NULL], 0);
    ASSERT_EQ([menu indexOfItemWithTarget:t2 andAction:NULL], 1);
    /* the separator has no target: it is the first one, and the item with a submenu and neither is never found */
    ASSERT_EQ([menu indexOfItemWithTarget:nil andAction:NULL], 2);
    [menu removeItemAtIndex:2];
    ASSERT_EQ([menu indexOfItemWithTarget:nil andAction:NULL], 3); /* not the item with the submenu, now at 2 */
}

void run_search_index_tests(void) {
    RUN_TEST(test_array_index_passing_test);
    RUN_TEST(test_array_index_passing_test_stop);
    RUN_TEST(test_array_index_at_indexes);
    RUN_TEST(test_array_indexes_passing_test);
    RUN_TEST(test_menu_index_of_item_with_title);
    RUN_TEST(test_menu_index_of_item_with_tag_and_object);
    RUN_TEST(test_menu_index_of_item_with_submenu);
    RUN_TEST(test_menu_index_of_item_with_target_and_action);
}
