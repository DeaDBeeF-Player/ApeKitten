/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Blocks and the objects they capture (the backlog item "Block leak?"): a block copied to the heap retains what it
 * captures and the last release of the block releases it again. Every test counts the deallocations of a counting
 * class: copy and release, a block in a block, __block variables, a block in an ivar, arrays and dictionaries of
 * blocks, GCD, and +[NSImage imageWithSize:flipped:drawingHandler:] alone and held by an NSButton, an NSImageView
 * and a toolbar item. Suite "blocks" (backend independent, no display; --suite=blocks or core) and, for the
 * widgets, suite "blocksui" (needs a display).
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#include <glib.h>
#include <stdlib.h>
#include <unistd.h>

static int g_made, g_freed;

@interface BlkCounted : NSObject
- (int)ping;
@end
@implementation BlkCounted
- (instancetype)init {
    if ((self = [super init])) g_made++;
    return self;
}
- (int)ping { return 1; }
- (void)dealloc { g_freed++; }
@end

typedef int (^BlkIntBlock)(void);

/* The holder of a block in an ivar, which releases it in dealloc (ARC does that) */
@interface BlkHolder : NSObject {
    @public
    BlkIntBlock _stored;
}
@end
@implementation BlkHolder
@end

#define RESET() do { g_made = 0; g_freed = 0; } while (0)

static NSDictionary *__attribute__((noinline)) make_dict_of_blocks(void) {
    BlkCounted *o = [[BlkCounted alloc] init];
    BlkCounted *p = [[BlkCounted alloc] init];
    return @{ @"a": ^int(void) { return [o ping]; }, @"b": ^int(void) { return [p ping]; } };
}

static BlkIntBlock __attribute__((noinline)) make_capturing_block(void) {
    BlkCounted *o = [[BlkCounted alloc] init];
    BlkIntBlock b = ^int(void) { return [o ping]; };
    return [b copy];
}

static void test_copied_block_releases_what_it_captured(void) {
    RESET();
    @autoreleasepool {
        BlkIntBlock b = make_capturing_block();
        ASSERT_EQ(b(), 1);
        ASSERT_EQ(g_made, 1);
        ASSERT_EQ(g_freed, 0);
        b = nil;
    }
    ASSERT_EQ(g_freed, 1);
}

static void test_copies_of_a_block_share_one_capture_released_with_the_last(void) {
    RESET();
    @autoreleasepool {
        BlkIntBlock a = make_capturing_block();
        BlkIntBlock b = [a copy];
        BlkIntBlock c = [b copy];
        a = nil;
        b = nil;
        ASSERT_EQ(g_freed, 0);
        ASSERT_EQ(c(), 1);
        c = nil;
    }
    ASSERT_EQ(g_freed, 1);
}

static BlkIntBlock __attribute__((noinline)) make_nested_block(void) {
    BlkCounted *o = [[BlkCounted alloc] init];
    BlkIntBlock inner = ^int(void) { return [o ping]; };
    BlkIntBlock outer = ^int(void) { return inner() + 1; };
    return [outer copy];
}

static void test_block_captured_in_another_block(void) {
    RESET();
    @autoreleasepool {
        BlkIntBlock b = make_nested_block();
        ASSERT_EQ(b(), 2);
        ASSERT_EQ(g_freed, 0);
        b = nil;
    }
    ASSERT_EQ(g_freed, 1);
}

static BlkIntBlock __attribute__((noinline)) make_byref_block(void) {
    __block BlkCounted *o = [[BlkCounted alloc] init];
    BlkIntBlock b = ^int(void) { return [o ping]; };
    BlkIntBlock copy = [b copy];
    o = [[BlkCounted alloc] init];   /* the byref cell is shared: the first object goes right away */
    return copy;
}

static void test_block_variable_with_an_object(void) {
    RESET();
    @autoreleasepool {
        BlkIntBlock b = make_byref_block();
        ASSERT_EQ(g_made, 2);
        ASSERT_EQ(g_freed, 1);
        ASSERT_EQ(b(), 1);
        b = nil;
    }
    ASSERT_EQ(g_freed, 2);
}

static void __attribute__((noinline)) fill_holder(BlkHolder *h) {
    BlkCounted *o = [[BlkCounted alloc] init];
    h->_stored = ^int(void) { return [o ping]; };
}

static void test_block_in_an_ivar_goes_with_the_object(void) {
    RESET();
    @autoreleasepool {
        BlkHolder *h = [[BlkHolder alloc] init];
        fill_holder(h);
        ASSERT_EQ(h->_stored(), 1);
        ASSERT_EQ(g_freed, 0);
        h = nil;
    }
    ASSERT_EQ(g_freed, 1);
}

static NSImage *__attribute__((noinline)) make_handler_image(void) {
    BlkCounted *o = [[BlkCounted alloc] init];
    return [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
        (void)r;
        return [o ping] == 1;
    }];
}

static void test_image_with_a_drawing_handler_releases_the_captured_object(void) {
    RESET();
    @autoreleasepool {
        NSImage *img = make_handler_image();
        ASSERT_TRUE(img != nil);
        ASSERT_EQ(g_made, 1);
        [img size];
        img = nil;
    }
    ASSERT_EQ(g_freed, 1);
}

static void __attribute__((noinline)) many_images(int n) {
    for (int i = 0; i < n; i++) {
        @autoreleasepool {
            NSImage *img = make_handler_image();
            (void)img;
        }
    }
}

static int __attribute__((noinline)) takes_block(BlkIntBlock h) { return h(); }

static void __attribute__((noinline)) pass_literal(void) {
    BlkCounted *o = [[BlkCounted alloc] init];
    (void)takes_block(^int(void) { return [o ping]; });
}

static void test_block_literal_passed_as_an_argument_is_released(void) {
    RESET();
    @autoreleasepool { pass_literal(); }
    ASSERT_EQ(g_made, 1);
    ASSERT_EQ(g_freed, 1);
}

static void test_handler_called_many_times_does_not_grow(void) {
    RESET();
    many_images(200);
    ASSERT_EQ(g_made, 200);
    ASSERT_EQ(g_freed, 200);
}

static void test_array_and_dictionary_of_blocks(void) {
    RESET();
    @autoreleasepool {
        NSArray *arr;
        {
            BlkCounted *o = [[BlkCounted alloc] init];
            BlkCounted *p = [[BlkCounted alloc] init];
            arr = @[ ^int(void) { return [o ping]; }, ^int(void) { return [p ping]; } ];
        }
        ASSERT_EQ(g_freed, 0);
        BlkIntBlock first = arr[0];
        ASSERT_EQ(first(), 1);
        first = nil;
        arr = nil;
    }
    ASSERT_EQ(g_freed, 2);
    RESET();
    @autoreleasepool {
        NSDictionary *d = make_dict_of_blocks();
        BlkIntBlock b = d[@"a"];
        ASSERT_EQ(b(), 1);
        b = nil;
        ASSERT_EQ(g_freed, 0);
        d = nil;
    }
    ASSERT_EQ(g_freed, 2);
}

static void __attribute__((noinline)) enqueue(dispatch_queue_t q) {
    BlkCounted *o = [[BlkCounted alloc] init];
    dispatch_async(q, ^{ (void)[o ping]; });
}

static void test_dispatch_async_releases_the_captured_object(void) {
    RESET();
    dispatch_queue_t q = dispatch_queue_create("com.apekitten.test.blocks", DISPATCH_QUEUE_SERIAL);
    enqueue(q);
    dispatch_sync(q, ^{});
    for (int i = 0; i < 200 && g_freed < 1; i++) usleep(5000);
    ASSERT_EQ(g_made, 1);
    ASSERT_EQ(g_freed, 1);
}

static void test_dispatch_group_notify_and_after_release_the_captured_object(void) {
    RESET();
    dispatch_queue_t q = dispatch_queue_create("com.apekitten.test.blocks2", DISPATCH_QUEUE_SERIAL);
    dispatch_group_t g = dispatch_group_create();
    @autoreleasepool {
        BlkCounted *o = [[BlkCounted alloc] init];
        dispatch_group_async(g, q, ^{ (void)[o ping]; });
    }
    dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    dispatch_sync(q, ^{});
    for (int i = 0; i < 200 && g_freed < 1; i++) usleep(5000);
    ASSERT_EQ(g_freed, 1);
}

void run_blocks_tests(void) {
    RUN_TEST(test_copied_block_releases_what_it_captured);
    RUN_TEST(test_copies_of_a_block_share_one_capture_released_with_the_last);
    RUN_TEST(test_block_captured_in_another_block);
    RUN_TEST(test_block_variable_with_an_object);
    RUN_TEST(test_block_in_an_ivar_goes_with_the_object);
    RUN_TEST(test_image_with_a_drawing_handler_releases_the_captured_object);
    RUN_TEST(test_block_literal_passed_as_an_argument_is_released);
    RUN_TEST(test_handler_called_many_times_does_not_grow);
    RUN_TEST(test_array_and_dictionary_of_blocks);
    RUN_TEST(test_dispatch_async_releases_the_captured_object);
    RUN_TEST(test_dispatch_group_notify_and_after_release_the_captured_object);
}

/* --- the widgets (a display) --- */

@interface BlkToolbarDelegate : NSObject <NSToolbarDelegate>
@property (strong) NSImage *image;
@end
@implementation BlkToolbarDelegate
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)t { (void)t; return @[ @"blk" ]; }
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)t { (void)t; return @[ @"blk" ]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)t itemForItemIdentifier:(NSToolbarItemIdentifier)ident
 willBeInsertedIntoToolbar:(BOOL)flag {
    (void)t; (void)flag;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:ident];
    item.image = self.image;
    return item;
}
@end

static void pump_a_bit(void) {
    for (int i = 0; i < 20; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(2000);
    }
}

static void __attribute__((noinline)) button_with_handler_image(void) {
    NSButton *b = [NSButton buttonWithImage:make_handler_image() target:nil action:NULL];
    b.frame = NSMakeRect(0, 0, 40, 30);
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 60)];
    [content addSubview:b];
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 60)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.contentView = content;
    [win makeKeyAndOrderFront:nil];
    pump_a_bit();
    [win close];
}

static void test_button_holding_a_handler_image_releases_the_captured_object(void) {
    RESET();
    @autoreleasepool { button_with_handler_image(); }
    pump_a_bit();
    ASSERT_EQ(g_made, 1);
    ASSERT_EQ(g_freed, 1);
}

static void __attribute__((noinline)) image_view_with_handler_image(void) {
    NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 40, 40)];
    iv.image = make_handler_image();
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 60)];
    [content addSubview:iv];
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 60)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.contentView = content;
    [win makeKeyAndOrderFront:nil];
    pump_a_bit();
    [win close];
}

static void test_image_view_holding_a_handler_image_releases_the_captured_object(void) {
    RESET();
    @autoreleasepool { image_view_with_handler_image(); }
    pump_a_bit();
    ASSERT_EQ(g_made, 1);
    ASSERT_EQ(g_freed, 1);
}

static void __attribute__((noinline)) toolbar_with_handler_image(void) {
    BlkToolbarDelegate *delegate = [[BlkToolbarDelegate alloc] init];
    delegate.image = make_handler_image();
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"BlkToolbar"];
    toolbar.delegate = delegate;
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.toolbar = toolbar;
    [win makeKeyAndOrderFront:nil];
    pump_a_bit();
    win.toolbar = nil;
    [win close];
}

static void test_toolbar_item_holding_a_handler_image_releases_the_captured_object(void) {
    RESET();
    @autoreleasepool { toolbar_with_handler_image(); }
    pump_a_bit();
    ASSERT_EQ(g_made, 1);
    ASSERT_EQ(g_freed, 1);
}

void run_blocksui_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_button_holding_a_handler_image_releases_the_captured_object);
    RUN_TEST(test_image_view_holding_a_handler_image_releases_the_captured_object);
    RUN_TEST(test_toolbar_item_holding_a_handler_image_releases_the_captured_object);
}
