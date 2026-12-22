/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Selecting rows from a program, as AppKit does it: -selectRowIndexes:byExtendingSelection: posts
 * NSTableViewSelectionDidChangeNotification (and calls -tableViewSelectionDidChange:) once for a change, with the final
 * selection, and nothing when the selection stays the same. A program whose selection handler switches the current item
 * and re-selects it from the item's change message (a list browser: -tableViewSelectionDidChange: calls
 * plt_set_curr, which posts "playlist switched", whose handler calls -selectRowIndexes: with the current row) must not
 * loop: it did, at 100% CPU, as every call announced the unselect and the select again.
 * Each test has a counter that stops the loop and fails the test, and an alarm of 10 s that reports a hang and ends
 * the process, so that a hang fails instead of freezing the suite. Suite "selectionloop" (--suite=selectionloop).
 */
#import <Cocoa/Cocoa.h>
#include <signal.h>
#include <unistd.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

static void watchdog_fired(int sig) {
    (void)sig;
    static const char msg[] = "FAIL: selectionloop: the selection handler does not return (hang), aborted by the 10 s watchdog\n";
    (void)!write(2, msg, sizeof(msg) - 1);
    _exit(2);
}

static void watchdog_arm(void) {
    signal(SIGALRM, watchdog_fired);
    alarm(10);
}

static void watchdog_disarm(void) {
    alarm(0);
}

/* The table of a playlist browser: the rows are items, `current` is the item the "player" has, the handler of the
   selection change makes the selected row current and, like the player's message, queues the re-selection of the
   current row. */
@interface LoopTable : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, weak) NSTableView *table;
@property (nonatomic, assign) NSInteger current;
@property (nonatomic, assign) int notifications;
@property (nonatomic, assign) BOOL playerMode;       /* the handler switches the "player" and queues the re-selection */
@property (nonatomic, assign) BOOL reloading;        /* the re-selection runs inside a reload, whose notifications the handler ignores */
@property (nonatomic, strong) NSMutableArray<NSNumber *> *seenRows;   /* -selectedRow at each notification */
@property (nonatomic, assign) int queued;
@end

@implementation LoopTable
- (instancetype)init {
    if ((self = [super init])) {
        _seenRows = [NSMutableArray array];
        _current = 0;
    }
    return self;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { (void)tableView; return 4; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    (void)tableView; (void)col;
    return [NSString stringWithFormat:@"Playlist %ld", (long)row];
}
- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    (void)notification;
    self.notifications++;
    [self.seenRows addObject:@(self.table.selectedRow)];
    if (self.notifications > 200) return;   /* a loop: stop it, the test fails on the count */
    if (self.reloading || !self.playerMode) return;
    self.current = self.table.selectedRow;
    [self queueReselect];
}
static gboolean reselect_cb(gpointer data) {
    LoopTable *lt = (__bridge_transfer LoopTable *)data;
    [lt reselect];
    return G_SOURCE_REMOVE;
}
- (void)queueReselect {
    self.queued++;
    g_idle_add(reselect_cb, (__bridge_retained void *)self);
}
- (void)reselect {
    if (self.notifications > 200) return;
    self.reloading = YES;
    [self.table reloadData];
    [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)self.current] byExtendingSelection:NO];
    self.reloading = NO;
}
/* the re-selection without a reload: the message handler of the player */
- (void)reselectCurrentOnly {
    if (self.notifications > 200) return;
    [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)self.current] byExtendingSelection:NO];
}
@end

typedef struct {
    NSWindow *window;
    LoopTable *lt;
    NSTableView *table;
} Fixture;

static Fixture fixture(BOOL multiple) {
    Fixture f;
    f.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 300.0, 240.0)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    f.lt = [LoopTable new];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 240)];
    f.table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 300, 240)];
    f.table.allowsMultipleSelection = multiple;
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    [f.table addTableColumn:col];
    f.lt.table = f.table;
    f.table.dataSource = f.lt;
    f.table.delegate = f.lt;
    [content addSubview:f.table];
    f.window.contentView = content;
    [f.window makeKeyAndOrderFront:nil];
    pump(60);
    return f;
}

/* The application keeps a shown window until it is closed: a test's window is closed when its fixture goes out of
   scope, also when an assertion returns early */
static void close_fixture_at_end(Fixture *f) {
    [f->window close];
}
#define CLOSED_AT_END __attribute__((cleanup(close_fixture_at_end)))

static NSIndexSet *rows(NSUInteger a) { return [NSIndexSet indexSetWithIndex:a]; }

static void test_selecting_a_row_posts_one_notification_with_that_row_selected(void) {
    Fixture f CLOSED_AT_END = fixture(NO);
    int before = f.lt.notifications;
    [f.table selectRowIndexes:rows(2) byExtendingSelection:NO];
    pump(10);
    ASSERT_EQ(f.lt.notifications - before, 1);
    ASSERT_EQ(f.table.selectedRow, 2);
    ASSERT_EQ(f.lt.seenRows.lastObject.integerValue, 2);
}

static void test_changing_the_selection_never_announces_an_empty_selection_in_between(void) {
    Fixture f CLOSED_AT_END = fixture(NO);
    [f.table selectRowIndexes:rows(1) byExtendingSelection:NO];
    [f.lt.seenRows removeAllObjects];
    int before = f.lt.notifications;
    [f.table selectRowIndexes:rows(3) byExtendingSelection:NO];
    pump(10);
    ASSERT_EQ(f.lt.notifications - before, 1);
    ASSERT_EQ(f.lt.seenRows.count, 1);
    ASSERT_EQ(f.lt.seenRows.firstObject.integerValue, 3);
}

static void test_selecting_the_selected_row_again_posts_nothing(void) {
    Fixture f CLOSED_AT_END = fixture(NO);
    [f.table selectRowIndexes:rows(2) byExtendingSelection:NO];
    pump(10);
    int before = f.lt.notifications;
    [f.table selectRowIndexes:rows(2) byExtendingSelection:NO];
    [f.table selectRowIndexes:rows(2) byExtendingSelection:YES];
    pump(10);
    ASSERT_EQ(f.lt.notifications, before);
    ASSERT_EQ(f.table.selectedRow, 2);
}

static void test_a_selection_of_several_rows_is_posted_once(void) {
    Fixture f CLOSED_AT_END = fixture(YES);
    int before = f.lt.notifications;
    NSMutableIndexSet *set = [NSMutableIndexSet indexSetWithIndex:1];
    [set addIndex:3];
    [f.table selectRowIndexes:set byExtendingSelection:NO];
    pump(10);
    ASSERT_EQ(f.lt.notifications - before, 1);
    ASSERT_EQ((int)f.table.selectedRowIndexes.count, 2);
    /* the same rows again: nothing; one more row added: one notification */
    before = f.lt.notifications;
    [f.table selectRowIndexes:set byExtendingSelection:NO];
    [f.table selectRowIndexes:rows(3) byExtendingSelection:YES];
    ASSERT_EQ(f.lt.notifications, before);
    [f.table selectRowIndexes:rows(0) byExtendingSelection:YES];
    ASSERT_EQ(f.lt.notifications - before, 1);
    ASSERT_EQ((int)f.table.selectedRowIndexes.count, 3);
}

static void test_an_empty_selection_is_posted_once_and_not_again(void) {
    Fixture f CLOSED_AT_END = fixture(NO);
    [f.table selectRowIndexes:rows(1) byExtendingSelection:NO];
    int before = f.lt.notifications;
    [f.table selectRowIndexes:[NSIndexSet indexSet] byExtendingSelection:NO];
    ASSERT_EQ(f.lt.notifications - before, 1);
    ASSERT_EQ(f.table.selectedRow, -1);
    [f.table selectRowIndexes:[NSIndexSet indexSet] byExtendingSelection:NO];
    ASSERT_EQ(f.lt.notifications - before, 1);
}

/* The Playlist Browser: the handler makes the selected row current and the "switched" message selects the current row
   again, after a reload. This ran for ever (100% CPU), as every selection posted at least one more notification. */
static void test_a_handler_that_makes_the_row_current_and_reselects_it_does_not_loop(void) {
    watchdog_arm();
    Fixture f CLOSED_AT_END = fixture(NO);
    f.lt.playerMode = YES;
    [f.table selectRowIndexes:rows(1) byExtendingSelection:NO];
    pump(200);
    watchdog_disarm();
    ASSERT_TRUE(f.lt.notifications < 10);
    ASSERT_EQ(f.table.selectedRow, 1);
    ASSERT_EQ(f.lt.current, 1);
}

static void test_the_reselection_of_the_current_row_without_a_reload_does_not_loop(void) {
    watchdog_arm();
    Fixture f CLOSED_AT_END = fixture(NO);
    f.lt.playerMode = YES;
    [f.table selectRowIndexes:rows(2) byExtendingSelection:NO];
    for (int i = 0; i < 20; i++) {
        [f.lt reselectCurrentOnly];
        pump(5);
    }
    watchdog_disarm();
    ASSERT_TRUE(f.lt.notifications < 10);
    ASSERT_EQ(f.table.selectedRow, 2);
}

void run_selection_loop_tests(void) {
    RUN_TEST(test_selecting_a_row_posts_one_notification_with_that_row_selected);
    RUN_TEST(test_changing_the_selection_never_announces_an_empty_selection_in_between);
    RUN_TEST(test_selecting_the_selected_row_again_posts_nothing);
    RUN_TEST(test_a_selection_of_several_rows_is_posted_once);
    RUN_TEST(test_an_empty_selection_is_posted_once_and_not_again);
    RUN_TEST(test_a_handler_that_makes_the_row_current_and_reselects_it_does_not_loop);
    RUN_TEST(test_the_reselection_of_the_current_row_without_a_reload_does_not_loop);
}
