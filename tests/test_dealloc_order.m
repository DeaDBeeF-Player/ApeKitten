/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Releasing a window and the views in it, in either order, must not touch a widget GTK has already finalised.
 * `-[NSWindow dealloc]` destroys the GtkWindow and with it the table's list box; the table is released after that
 * (the window holds it), and its -dealloc used to disconnect the signals of the freed list box, which GLib reports
 * as "instance with invalid (NULL) class pointer" CRITICALs. Suite "dealloc" (--suite=dealloc).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

static int g_gobject_criticals;

static void count_gobject_log_cb(const gchar *domain, GLogLevelFlags level, const gchar *message, gpointer data) {
    (void)domain; (void)level; (void)message; (void)data;
    g_gobject_criticals++;
}

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

@interface DeallocOrderDS : NSObject <NSTableViewDataSource>
@end

@implementation DeallocOrderDS
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return 4; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    return [NSString stringWithFormat:@"row %ld", (long)row];
}
@end

static NSTableView *make_table(DeallocOrderDS *ds) {
    NSTableView *tv = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    [tv addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"title"]];
    tv.dataSource = ds;
    return tv;
}

static NSWindow *make_window(void) {
    return [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 240, 140)
                                       styleMask:NSWindowStyleMaskTitled
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
}

/* the window goes first (its GtkWindow is destroyed), the table after it */
static void window_then_table(DeallocOrderDS *ds) {
    @autoreleasepool {
        NSTableView *tv = make_table(ds);
        @autoreleasepool {
            NSWindow *win = make_window();
            win.contentView = tv;
            [win makeKeyAndOrderFront:nil];
            pump(3);
            [win close]; /* the application lets go of it (from the main loop) */
        }
        pump(2);
        /* the window's release dropped its reference; the table dies here, with its list box gone */
        tv = nil;
    }
    pump(2);
}

/* the table goes first (taken out of the window), the window after it */
static void table_then_window(DeallocOrderDS *ds) {
    @autoreleasepool {
        NSWindow *win = make_window();
        @autoreleasepool {
            NSTableView *tv = make_table(ds);
            win.contentView = tv;
            [win makeKeyAndOrderFront:nil];
            pump(3);
            win.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        }
        pump(2);
        [win close];
        pump(2);
        win = nil;
    }
    pump(2);
}

static void test_table_release_order_leaves_no_gobject_criticals(void) {
    [NSApplication sharedApplication];
    DeallocOrderDS *ds = [[DeallocOrderDS alloc] init];
    guint handler = g_log_set_handler("GLib-GObject", (GLogLevelFlags)(G_LOG_LEVEL_CRITICAL | G_LOG_LEVEL_WARNING),
                                      count_gobject_log_cb, NULL);
    g_gobject_criticals = 0;
    window_then_table(ds);
    ASSERT_EQ(g_gobject_criticals, 0);
    table_then_window(ds);
    ASSERT_EQ(g_gobject_criticals, 0);
    for (int i = 0; i < 50; i++) {
        window_then_table(ds);
        table_then_window(ds);
    }
    pump(5);
    int criticals = g_gobject_criticals;
    g_log_remove_handler("GLib-GObject", handler);
    ASSERT_EQ(criticals, 0);
}

void run_dealloc_order_tests(void) {
    RUN_TEST(test_table_release_order_leaves_no_gobject_criticals);
}
