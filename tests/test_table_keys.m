/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Keys in a table with editable cells: Return (and keypad Enter) on a selected row edits its first editable cell, as
 * the table's keyDown: does in AppKit; Return in the editor commits it and the table has the focus again; Tab and
 * Shift-Tab commit it and edit the next and the previous editable cell of the row (not of another row: past the last
 * cell the table has the focus, as on macOS); Escape undoes the edit. editedRow and editedColumn follow the editing.
 * The same code runs on every backend. Suite "tablekeys" (--suite=tablekeys), also part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CRControls.h"
#import "../ApeKitten/AppKit/_CREvents.h"
#pragma clang diagnostic ignored "-Wunused-parameter"
#ifdef _WIN32
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(60);
#else
    for (int i = 0; i < 60; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

/* A table of three rows of two columns, which writes down what it is given */
@interface KeysTable : NSObject <NSTableViewDataSource>
@property (nonatomic, strong) NSMutableArray<NSMutableArray<NSString *> *> *cells;
@property (nonatomic, assign) int sets;
@end

@implementation KeysTable
- (instancetype)init {
    if ((self = [super init])) {
        _cells = [@[ [@[ @"a0", @"b0" ] mutableCopy], [@[ @"a1", @"b1" ] mutableCopy], [@[ @"a2", @"b2" ] mutableCopy] ] mutableCopy];
    }
    return self;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return 3; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    return self.cells[(NSUInteger)row][[col.identifier isEqualToString:@"a"] ? 0 : 1];
}
- (void)tableView:(NSTableView *)tableView setObjectValue:(id)object forTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    self.sets++;
    self.cells[(NSUInteger)row][[col.identifier isEqualToString:@"a"] ? 0 : 1] = object;
}
@end

typedef struct {
    NSWindow *window;
    KeysTable *ds;
    NSTableView *table;
} Keys;

/* editableA, editableB: which columns can be edited */
static Keys keys_fixture(BOOL editableA, BOOL editableB) {
    [NSApplication sharedApplication];
    Keys k;
    k.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 300.0, 240.0)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    k.ds = [KeysTable new];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 240)];
    k.table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 40, 300, 190)];
    NSTableColumn *a = [[NSTableColumn alloc] initWithIdentifier:@"a"];
    a.editable = editableA;
    a.width = 140;
    NSTableColumn *b = [[NSTableColumn alloc] initWithIdentifier:@"b"];
    b.editable = editableB;
    b.width = 140;
    [k.table addTableColumn:a];
    [k.table addTableColumn:b];
    k.table.dataSource = k.ds;
    [content addSubview:k.table];
    k.window.contentView = content;
    [k.window makeKeyAndOrderFront:nil];
    pump();
    return k;
}

static NSEvent *key_event(NSTableView *table, unichar key, NSEventModifierFlags flags) {
    NSEvent *event = [[NSEvent alloc] init];
    event.type = NSEventTypeKeyDown;
    event.window = table.window;
    char ascii[2] = { (char)key, 0 };
    event.characters = [NSString stringWithUTF8String:ascii];
    event.charactersIgnoringModifiers = event.characters;
    event.modifierFlags = flags;
    return event;
}

static NSTextField *field_at(Keys k, NSInteger column, NSInteger row) {
    NSView *view = [k.table viewAtColumn:column row:row makeIfNecessary:NO];
    return [view isKindOfClass:[NSTextField class]] ? (NSTextField *)view : nil;
}

static BOOL editing(Keys k, NSInteger column, NSInteger row) {
    NSTextField *field = field_at(k, column, row);
    return field && k.window.firstResponder == field && k.table.editedRow == row && k.table.editedColumn == column;
}

/* What typing does to a field which is edited: the text is another and the field knows the user changed it */
static void type_into(NSTextField *field, NSString *text) {
    NSString *before = field.stringValue;
    field.stringValue = text;
    field->_focusText = before; /* (what Escape puts back: the text when the field got the focus) */
    [field _textChangedByUser];
}

static void select_row(Keys k, NSInteger row) {
    [k.table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    [k.window makeFirstResponder:k.table];
    pump();
}

static void test_return_on_a_selected_row_edits_it_and_return_commits(void) {
    Keys k = keys_fixture(YES, YES);
    select_row(k, 1);
    ASSERT_EQ(k.table.editedRow, -1);
    [k.table keyDown:key_event(k.table, '\r', 0)];
    pump();
    ASSERT_TRUE(editing(k, 0, 1));
    ASSERT_TRUE(!editing(k, 1, 1));

    NSTextField *a1 = field_at(k, 0, 1);
    type_into(a1, @"a1!");
    ASSERT_EQ(k.ds.sets, 0);
    [a1 _textEndedEditing];
    [a1 _sendFieldAction];
    [a1 _returnPressed]; /* what Return does */
    pump();
    ASSERT_EQ(k.ds.sets, 1);
    ASSERT_STR_EQ([k.ds.cells[1][0] UTF8String], "a1!");
    ASSERT_EQ(k.table.editedRow, -1);
    ASSERT_TRUE(k.window.firstResponder == k.table);
    ASSERT_EQ(k.table.selectedRow, 1);

    /* the next Return edits again; the text did not change, so nothing is set */
    [k.table keyDown:key_event(k.table, '\r', 0)];
    ASSERT_TRUE(editing(k, 0, 1));
    [a1 _sendFieldAction];
    [a1 _returnPressed];
    ASSERT_EQ(k.ds.sets, 1);
    [k.window close];
}

static void test_return_edits_the_first_editable_column(void) {
    Keys k = keys_fixture(NO, YES);
    select_row(k, 0);
    [k.table keyDown:key_event(k.table, '\r', 0)];
    pump();
    ASSERT_TRUE(editing(k, 1, 0)); /* column a cannot be edited: b is the first */
    [k.window close];
}

static void test_return_in_a_table_without_editable_cells_does_not_edit(void) {
    Keys k = keys_fixture(NO, NO);
    select_row(k, 1);
    [k.table keyDown:key_event(k.table, '\r', 0)];
    pump();
    ASSERT_EQ(k.table.editedRow, -1);
    ASSERT_TRUE(k.window.firstResponder == k.table);
    [k.window close];
}

static void test_tab_and_shift_tab_move_between_the_cells_of_a_row(void) {
    Keys k = keys_fixture(YES, YES);
    select_row(k, 0);
    [k.table keyDown:key_event(k.table, '\r', 0)];
    pump();
    NSTextField *a0 = field_at(k, 0, 0), *b0 = field_at(k, 1, 0);
    ASSERT_TRUE(editing(k, 0, 0));

    /* Tab ends the edit (the text which was typed goes out) and edits the next cell of the row */
    type_into(a0, @"a0x");
    ASSERT_TRUE([a0 _tableCellKey:1]);
    pump();
    ASSERT_EQ(k.ds.sets, 1);
    ASSERT_STR_EQ([k.ds.cells[0][0] UTF8String], "a0x");
    ASSERT_TRUE(editing(k, 1, 0));

    /* at the end of the row it does not go to the next row: the table has the focus */
    ASSERT_TRUE([b0 _tableCellKey:1]);
    pump();
    ASSERT_EQ(k.table.editedRow, -1);
    ASSERT_TRUE(k.window.firstResponder == k.table);
    ASSERT_EQ(k.table.selectedRow, 0);

    /* Shift-Tab goes back, and stops at the first cell too */
    [k.table keyDown:key_event(k.table, '\r', 0)];
    ASSERT_TRUE(editing(k, 0, 0));
    ASSERT_TRUE([a0 _tableCellKey:1]);
    ASSERT_TRUE(editing(k, 1, 0));
    ASSERT_TRUE([b0 _tableCellKey:2]);
    pump();
    ASSERT_TRUE(editing(k, 0, 0));
    ASSERT_TRUE([a0 _tableCellKey:2]);
    pump();
    ASSERT_EQ(k.table.editedRow, -1);
    ASSERT_TRUE(k.window.firstResponder == k.table);
    ASSERT_EQ(k.table.selectedRow, 0);
    [k.window close];
}

static void test_tab_skips_columns_which_cannot_be_edited(void) {
    Keys k = keys_fixture(YES, NO);
    select_row(k, 0);
    [k.table keyDown:key_event(k.table, '\r', 0)];
    pump();
    NSTextField *a0 = field_at(k, 0, 0);
    ASSERT_TRUE(editing(k, 0, 0));
    ASSERT_TRUE([a0 _tableCellKey:1]); /* column b is not editable: the end of the row */
    pump();
    ASSERT_EQ(k.table.editedRow, -1);
    ASSERT_TRUE(k.window.firstResponder == k.table);
    [k.window close];
}

static void test_escape_undoes_the_edit(void) {
    Keys k = keys_fixture(YES, YES);
    select_row(k, 2);
    [k.table keyDown:key_event(k.table, '\r', 0)];
    pump();
    NSTextField *a2 = field_at(k, 0, 2);
    ASSERT_TRUE(editing(k, 0, 2));
    type_into(a2, @"thrown away");
    ASSERT_TRUE([a2 _tableCellKey:0]);
    pump();
    ASSERT_EQ(k.table.editedRow, -1);
    ASSERT_EQ(k.ds.sets, 0);
    ASSERT_STR_EQ([a2.stringValue UTF8String], "a2");
    ASSERT_TRUE(k.window.firstResponder == k.table);
    [k.window close];
}

/* --- the mouse: what a click on a cell does (as on macOS: the first click selects, the second edits) --- */

/* A click with the primary button on a cell: the press goes to the view under the pointer, as the backend does it */
static void click_cell(Keys k, NSInteger column, NSInteger row, NSEventModifierFlags flags) {
    NSRect cell = [k.table frameOfCellAtColumn:column row:row];
    NSPoint inTable = NSMakePoint(NSMidX(cell), NSMidY(cell));
    NSView *hit = [k.table hitTest:[k.table.superview convertPoint:inTable fromView:k.table]];
    NSPoint inWindow = [k.table convertPoint:inTable toView:nil];
    if (getenv("CR_TEST_DEBUG")) fprintf(stderr, "    click %ld,%ld hits %s at %.0f,%.0f\n", (long)column, (long)row, [NSStringFromClass([hit class]) UTF8String], inWindow.x, inWindow.y);
    _CRViewMouseDown(hit, 1, 1, flags, inWindow);
    if (getenv("CR_TEST_DEBUG")) fprintf(stderr, "    after down: first responder %s, edited %ld\n", [NSStringFromClass([k.window.firstResponder class]) UTF8String], (long)k.table.editedRow);
    _CRViewMouseUp(hit, 1, 1, flags, inWindow);
    if (getenv("CR_TEST_DEBUG")) fprintf(stderr, "    after up: first responder %s, edited %ld\n", [NSStringFromClass([k.window.firstResponder class]) UTF8String], (long)k.table.editedRow);
    pump();
    if (getenv("CR_TEST_DEBUG")) fprintf(stderr, "    after pump: first responder %s, edited %ld\n", [NSStringFromClass([k.window.firstResponder class]) UTF8String], (long)k.table.editedRow);
}

static void test_click_selects_then_second_click_edits_then_outside_click_ends(void) {
    Keys k = keys_fixture(YES, YES);
    /* the first click only selects the row */
    click_cell(k, 0, 1, 0);
    ASSERT_EQ(k.table.selectedRow, 1);
    ASSERT_EQ(k.table.editedRow, -1);
    ASSERT_TRUE(k.window.firstResponder != field_at(k, 0, 1));
    /* a click on a cell of a row which is not selected selects it, and does not edit */
    click_cell(k, 1, 2, 0);
    ASSERT_EQ(k.table.selectedRow, 2);
    ASSERT_EQ(k.table.editedRow, -1);
    /* the click on an editable cell of the selected row edits it */
    click_cell(k, 1, 2, 0);
    ASSERT_TRUE(editing(k, 1, 2));
    ASSERT_EQ(k.table.selectedRow, 2);

    /* typing, then a click outside the edited cell: the text is kept and the edit ends */
    type_into(field_at(k, 1, 2), @"b2!");
    click_cell(k, 0, 0, 0);
    ASSERT_EQ(k.table.editedRow, -1);
    ASSERT_EQ(k.ds.sets, 1);
    ASSERT_STR_EQ([k.ds.cells[2][1] UTF8String], "b2!");
    ASSERT_EQ(k.table.selectedRow, 0);
    /* the click which ended the edit did not start another */
    ASSERT_TRUE(k.window.firstResponder != field_at(k, 0, 0));
    [k.window close];
}

static void test_modifier_clicks_select_rows_and_do_not_edit(void) {
    Keys k = keys_fixture(YES, YES);
    k.table.allowsMultipleSelection = YES;
    click_cell(k, 0, 0, 0);
    click_cell(k, 0, 2, NSEventModifierFlagShift);
    ASSERT_EQ(k.table.selectedRowIndexes.count, 3);
    click_cell(k, 0, 1, NSEventModifierFlagCommand); /* toggles the row off */
    ASSERT_EQ(k.table.selectedRowIndexes.count, 2);
    ASSERT_TRUE(![k.table isRowSelected:1]);
    ASSERT_EQ(k.table.editedRow, -1);
    click_cell(k, 0, 2, 0); /* a plain click makes it the only one */
    ASSERT_EQ(k.table.selectedRowIndexes.count, 1);
    ASSERT_EQ(k.table.selectedRow, 2);
    ASSERT_EQ(k.table.editedRow, -1);
    [k.window close];
}

void run_table_keys_tests(void) {
    RUN_TEST(test_click_selects_then_second_click_edits_then_outside_click_ends);
    RUN_TEST(test_modifier_clicks_select_rows_and_do_not_edit);
    RUN_TEST(test_return_on_a_selected_row_edits_it_and_return_commits);
    RUN_TEST(test_return_edits_the_first_editable_column);
    RUN_TEST(test_return_in_a_table_without_editable_cells_does_not_edit);
    RUN_TEST(test_tab_and_shift_tab_move_between_the_cells_of_a_row);
    RUN_TEST(test_tab_skips_columns_which_cannot_be_edited);
    RUN_TEST(test_escape_undoes_the_edit);
}
