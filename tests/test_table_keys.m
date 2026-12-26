/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Keys in a table with editable cells: Return (and keypad Enter) on a selected row edits its first editable cell, as
 * the table's keyDown: does in AppKit; Return in the editor commits it and the table has the focus again; Tab and
 * Shift-Tab commit it and edit the next and the previous editable cell of the row (not of another row: past the last
 * cell the table has the focus, as on macOS); Escape undoes the edit. editedRow and editedColumn follow the editing.
 * Clicks on the fields of cells as a backend gives them (the press goes to the field itself, not through the table's
 * hit test): the first click selects the row, the next one edits; the text colours of the cells of a selected row, and
 * the look of a cell after its edit ended (pixels).
 * The same code runs on every backend. Suite "tablekeys" (--suite=tablekeys), also part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CRControls.h"
#import "../ApeKitten/AppKit/_CREvents.h"
#import "render_view.h"
#pragma clang diagnostic ignored "-Wunused-parameter"
#ifdef _WIN32
#include <windows.h>
#include "win32/quiet_pump.h"
extern HWND _cr_win32_window_hwnd(NSWindow *window);
#else
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#import "gtk_test_helpers.h"
#endif

static void pump(void) {
#ifdef _WIN32
    cr_test_pump_until_quiet(60);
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
    render_make_key(k.window); /* (on GTK the keyboard focus of the window is synthetic: the cells end edits by losing it) */
    pump();
    return k;
}

static NSEvent *key_event(NSTableView *table, unichar key, NSEventModifierFlags flags) {
    NSEvent *event = [[NSEvent alloc] init];
    event.type = NSEventTypeKeyDown;
    event.window = table.window;
    event.characters = [NSString stringWithCharacters:&key length:1];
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
    ASSERT_TRUE([a1 _endEditingByReturn]);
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

/* abortEditing (what a delegate answering cancelOperation: calls): the text is as it was, nothing is set, the table
   then takes the focus */
static void test_abort_editing_gives_up_the_edit(void) {
    Keys k = keys_fixture(YES, YES);
    ASSERT_TRUE(![k.table abortEditing]);
    select_row(k, 1);
    [k.table keyDown:key_event(k.table, '\r', 0)];
    pump();
    ASSERT_TRUE(editing(k, 0, 1));
    NSTextField *a1 = field_at(k, 0, 1);
    NSString *before = a1.stringValue;
    type_into(a1, @"a1!");
    ASSERT_TRUE([k.table abortEditing]);
    [k.window makeFirstResponder:k.table];
    pump();
    ASSERT_STR_EQ([a1.stringValue UTF8String], [before UTF8String]);
    ASSERT_EQ(k.ds.sets, 0);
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

/* The delegate of the table gets the commands of the editors of its cells first (control:textView:doCommandBySelector:) */
@interface KeysCommands : NSObject <NSTableViewDelegate>
@property (nonatomic, strong) NSMutableArray<NSString *> *commands;
@property (nonatomic, copy) NSString *handles;
@end
@implementation KeysCommands
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (!self.commands) self.commands = [NSMutableArray array];
    [self.commands addObject:NSStringFromSelector(command)];
    return [self.handles isEqualToString:NSStringFromSelector(command)] && control && textView;
}
@end

static void test_commands_of_a_cell_editor_go_to_the_delegate_first(void) {
    Keys k = keys_fixture(YES, YES);
    KeysCommands *d = [KeysCommands new];
    k.table.delegate = d;
    select_row(k, 0);
    [k.table keyDown:key_event(k.table, '\r', 0)];
    pump();
    NSTextField *a0 = field_at(k, 0, 0);
    ASSERT_TRUE(editing(k, 0, 0));

    /* handled: the editor stays as it is */
    d.handles = @"insertTab:";
    ASSERT_TRUE([a0 _tableCellKey:1]);
    d.handles = @"insertBacktab:";
    ASSERT_TRUE([a0 _tableCellKey:2]);
    d.handles = @"cancelOperation:";
    ASSERT_TRUE([a0 _tableCellKey:0]);
    d.handles = @"insertNewline:";
    ASSERT_TRUE([a0 _delegateDoesCommand:@selector(insertNewline:)]);
    ASSERT_TRUE(editing(k, 0, 0));
    ASSERT_EQ(k.ds.sets, 0);
    NSArray *expected = @[ @"insertTab:", @"insertBacktab:", @"cancelOperation:", @"insertNewline:" ];
    ASSERT_EQ((int)d.commands.count, 4);
    for (NSUInteger i = 0; i < 4; i++) ASSERT_STR_EQ([d.commands[i] UTF8String], [expected[i] UTF8String]);

    /* not handled: Tab moves on, then Escape (back in the first cell) goes up to the table, which gives the edit up */
    d.handles = nil;
    ASSERT_TRUE(![a0 _delegateDoesCommand:@selector(insertNewline:)]);
    ASSERT_TRUE([a0 _tableCellKey:1]);
    pump();
    ASSERT_TRUE(editing(k, 1, 0));
    ASSERT_TRUE([field_at(k, 1, 0) _tableCellKey:0]);
    pump();
    ASSERT_EQ(k.table.editedRow, -1);
    ASSERT_TRUE(k.window.firstResponder == k.table);
    k.table.delegate = nil;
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
    _CRViewMouseDown(hit, 1, 1, flags, inWindow);
    _CRViewMouseUp(hit, 1, 1, flags, inWindow);
    pump();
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

/* Every click records where a Shift range starts, also one made while the table selects one row only (as AppKit) */
static void test_shift_anchor_is_recorded_without_multiple_selection(void) {
    Keys k = keys_fixture(YES, YES);
    k.table.allowsMultipleSelection = NO;
    click_cell(k, 0, 0, 0);
    click_cell(k, 0, 2, NSEventModifierFlagShift); /* (one row only: it selects row 2, which is the anchor then) */
    ASSERT_EQ(k.table.selectedRowIndexes.count, 1);
    ASSERT_TRUE([k.table isRowSelected:2]);
    k.table.allowsMultipleSelection = YES;
    click_cell(k, 0, 1, NSEventModifierFlagShift);
    ASSERT_EQ(k.table.selectedRowIndexes.count, 2);
    ASSERT_TRUE([k.table isRowSelected:1] && [k.table isRowSelected:2]);
    ASSERT_EQ(k.table.editedRow, -1);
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
    /* Ctrl is not the toggle key of the library (the program maps keys, the library does not): it selects the row alone */
    click_cell(k, 0, 1, NSEventModifierFlagControl);
    ASSERT_EQ(k.table.selectedRowIndexes.count, 1);
    ASSERT_TRUE([k.table isRowSelected:1]);
    /* ... unless the program made it the toggle key of the table */
    click_cell(k, 0, 0, NSEventModifierFlagShift);
    ASSERT_EQ(k.table.selectedRowIndexes.count, 2);
    k.table.toggleSelectionModifierMask = NSEventModifierFlagControl;
    click_cell(k, 0, 1, NSEventModifierFlagControl);
    ASSERT_EQ(k.table.selectedRowIndexes.count, 1);
    ASSERT_TRUE(![k.table isRowSelected:1]);
    click_cell(k, 0, 2, NSEventModifierFlagCommand); /* Command is then a plain click */
    ASSERT_EQ(k.table.selectedRowIndexes.count, 1);
    ASSERT_TRUE([k.table isRowSelected:2]);
    k.table.toggleSelectionModifierMask = NSEventModifierFlagCommand;
    click_cell(k, 0, 0, 0); /* (not on the selected row 2: the second click on a row edits) */
    ASSERT_EQ(k.table.editedRow, -1);
    click_cell(k, 0, 2, 0); /* a plain click makes it the only one */
    ASSERT_EQ(k.table.selectedRowIndexes.count, 1);
    ASSERT_EQ(k.table.selectedRow, 2);
    ASSERT_EQ(k.table.editedRow, -1);
    [k.window close];
}

/* --- the same clicks as a backend may give them: the press goes to the field of the cell (GTK 3 hands the press to the
   view of the native entry under the pointer, a table's -hitTest: is not asked), and what the cells look like --- */

/* A click with the primary button on the field of a cell itself */
static void press_field(Keys k, NSInteger column, NSInteger row, NSEventModifierFlags flags) {
    NSTextField *field = field_at(k, column, row);
    ASSERT_TRUE(field != nil);
    NSRect cell = [k.table frameOfCellAtColumn:column row:row];
    NSPoint inWindow = [k.table convertPoint:NSMakePoint(NSMidX(cell), NSMidY(cell)) toView:nil];
    _CRViewMouseDown(field, 1, 1, flags, inWindow);
    _CRViewMouseUp(field, 1, 1, flags, inWindow);
    pump();
}

static void test_press_on_a_field_selects_its_row_first_and_edits_in_the_selected_row(void) {
    Keys k = keys_fixture(NO, YES);
    k.table.allowsMultipleSelection = YES;
    /* a row which is not selected: the click selects it and does not edit, whichever cell it is on */
    press_field(k, 1, 1, 0);
    ASSERT_EQ(k.table.selectedRow, 1);
    ASSERT_EQ(k.table.editedRow, -1);
    ASSERT_TRUE(k.window.firstResponder != field_at(k, 1, 1));
    press_field(k, 1, 2, 0);
    ASSERT_EQ(k.table.selectedRow, 2);
    ASSERT_EQ(k.table.editedRow, -1);
    /* the cell of the only selected row: edits */
    press_field(k, 1, 2, 0);
    ASSERT_TRUE(editing(k, 1, 2));
    /* a click on the cell of another row ends the edit and selects that row, which is not edited */
    press_field(k, 1, 0, 0);
    ASSERT_EQ(k.table.editedRow, -1);
    ASSERT_EQ(k.table.selectedRow, 0);
    ASSERT_TRUE(k.window.firstResponder != field_at(k, 1, 0));
    /* rows of a selection of several: a plain click makes the row the only one and does not edit */
    [k.table selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 3)] byExtendingSelection:NO];
    pump();
    press_field(k, 1, 1, 0);
    ASSERT_EQ(k.table.selectedRowIndexes.count, 1);
    ASSERT_EQ(k.table.selectedRow, 1);
    ASSERT_EQ(k.table.editedRow, -1);
    /* with a modifier it toggles the row */
    press_field(k, 1, 2, NSEventModifierFlagCommand);
    ASSERT_EQ(k.table.selectedRowIndexes.count, 2);
    ASSERT_EQ(k.table.editedRow, -1);
    [k.window close];
}

#ifndef _WIN32
/* A click of the pointer in the middle of a cell, given to the widget which the toolkit finds there */
static void pointer_click_cell(Keys k, NSInteger column, NSInteger row, int nPress) {
    NSRect cell = [k.table frameOfCellAtColumn:column row:row];
    GtkWidget *widget = [k.table _gtkWidget];
    double x = NSMidX(cell), y = NSMidY(cell);
#if CR_GTK == 3
    if (nPress == 1) _cr_gtk_test_advance_time(1000); /* (not the second press of a double click) */
#else
    /* the press goes to the innermost view widget around the picked one: a native widget has no controllers of a view */
    GtkWidget *picked = gtk_widget_pick(widget, x, y, GTK_PICK_DEFAULT);
    while (picked && !_cr_view_widget_is_view(picked)) picked = gtk_widget_get_parent(picked);
    ASSERT_TRUE(picked != NULL);
    graphene_point_t in = GRAPHENE_POINT_INIT((float)x, (float)y), out;
    ASSERT_TRUE(gtk_widget_compute_point(widget, picked, &in, &out));
    widget = picked;
    x = out.x;
    y = out.y;
#endif
    _cr_gtk_test_press(widget, x, y, GDK_BUTTON_PRIMARY, nPress, 0);
    _cr_gtk_test_release(widget, x, y, GDK_BUTTON_PRIMARY, 0);
    pump();
}

static void test_pointer_click_on_a_cell_of_the_selected_row_edits_it(void) {
    Keys k = keys_fixture(NO, YES);
    /* the first click selects the row, the next one on the editable cell edits it */
    pointer_click_cell(k, 1, 1, 1);
    ASSERT_EQ(k.table.selectedRow, 1);
    ASSERT_EQ(k.table.editedRow, -1);
    pointer_click_cell(k, 1, 1, 1);
    ASSERT_TRUE(editing(k, 1, 1));
    /* a click on another row ends the edit and selects that row */
    pointer_click_cell(k, 0, 2, 1);
    ASSERT_EQ(k.table.editedRow, -1);
    ASSERT_EQ(k.table.selectedRow, 2);
    /* the cell which cannot be edited is not, in the selected row too */
    pointer_click_cell(k, 0, 2, 1);
    ASSERT_EQ(k.table.editedRow, -1);
    ASSERT_EQ(k.table.selectedRow, 2);
    /* a double click on a row which is not selected: the first press selects, the second edits */
    pointer_click_cell(k, 1, 0, 1);
    pointer_click_cell(k, 1, 0, 2);
    ASSERT_TRUE(editing(k, 1, 0));
    [k.window close];
}
#endif

/* The colour of the text of a cell: the pixel of its text which is the furthest from the background of the cell */
static double cell_text_luminance(Keys k, CRRender render, NSInteger column, NSInteger row) {
    NSRect cell = render_rect_of(k.table, k.table, [k.table frameOfCellAtColumn:column row:row]);
    return render_luminance(render_strongest_ink(render, NSInsetRect(cell, 3, 1)));
}

static double cell_background_luminance(Keys k, CRRender render, NSInteger column, NSInteger row) {
    NSRect cell = render_rect_of(k.table, k.table, [k.table frameOfCellAtColumn:column row:row]);
    return render_luminance(render_pixel(render, (int)cell.origin.x + 3, (int)cell.origin.y + 1)); /* (not the edge) */
}

/* the pixels of the cell which are of the colour (the accent colour of a selection) */
static int cell_pixels_of_colour(Keys k, CRRender render, NSInteger column, NSInteger row, unsigned colour) {
    NSRect cell = render_rect_of(k.table, k.table, [k.table frameOfCellAtColumn:column row:row]);
    int count = 0;
    for (int y = (int)cell.origin.y; y < (int)NSMaxY(cell); y++) {
        for (int x = (int)cell.origin.x; x < (int)NSMaxX(cell); x++) {
            if (render_colour_distance(render_pixel(render, x, y), colour) < 24) count++;
        }
    }
    return count;
}

static void test_cells_of_a_selected_row_have_the_text_colour_of_the_selection_and_after_the_edit_the_look_of_their_row(void) {
    render_prepare_colours();
    Keys k = keys_fixture(NO, YES);
    render_make_key(k.window);
    for (int i = 0; i < 100; i++) { /* (the theme is applied a moment after it is set: until the text is dark) */
        CGFloat red, green, blue, alpha;
        [NSColor.textColor getRed:&red green:&green blue:&blue alpha:&alpha];
        if (red < 0.4) break;
        pump();
    }
    pump();
    [k.window makeFirstResponder:k.table];
    pump();
    /* the row is selected by the click: the text of both its cells (the second is an editable field) is light on the
       accent colour, the text of the other rows is dark */
    press_field(k, 0, 1, 0);
    ASSERT_EQ(k.table.selectedRow, 1);
    CRRender selected = render_view(k.table);
    for (NSInteger column = 0; column < 2; column++) {
        ASSERT_TRUE(cell_text_luminance(k, selected, column, 1) > cell_background_luminance(k, selected, column, 1) + 0.4);
        ASSERT_TRUE(cell_text_luminance(k, selected, column, 0) < 0.4);
    }
    unsigned accent = render_pixel(selected, 2, (int)render_rect_of(k.table, k.table, [k.table frameOfCellAtColumn:0 row:1]).origin.y + 1);
    render_free(selected);

    /* the table gives up the focus: the selection is grey and its text dark */
    [k.window makeFirstResponder:nil];
    pump();
    CRRender inactive = render_view(k.table);
    for (NSInteger column = 0; column < 2; column++) {
        ASSERT_TRUE(cell_text_luminance(k, inactive, column, 1) < 0.4);
        ASSERT_TRUE(cell_background_luminance(k, inactive, column, 1) > cell_text_luminance(k, inactive, column, 1) + 0.2);
    }
    render_free(inactive);
    [k.window makeFirstResponder:k.table];
    pump();

    /* edit the cell of another row: the text of the field is selected (the edit shows it so), until a click elsewhere
       ends the edit: then the cell is text of its row (dark on the light background), without a selection */
    press_field(k, 1, 2, 0);
    press_field(k, 1, 2, 0);
    ASSERT_TRUE(editing(k, 1, 2));
    press_field(k, 0, 0, 0);
    ASSERT_EQ(k.table.editedRow, -1);
    ASSERT_EQ(k.table.selectedRow, 0);
    CRRender after = render_view(k.table);
    ASSERT_EQ(cell_pixels_of_colour(k, after, 1, 2, accent), 0);
    ASSERT_TRUE(cell_text_luminance(k, after, 1, 2) < 0.4);
    ASSERT_TRUE(cell_background_luminance(k, after, 1, 2) > 0.8);
    ASSERT_TRUE(cell_text_luminance(k, after, 1, 0) > cell_background_luminance(k, after, 1, 0) + 0.4); /* the new selection */
    /* the text is where the text of a cell which was not edited is */
    ASSERT_EQ(render_first_ink_x(after, render_rect_of(k.table, k.table, [k.table frameOfCellAtColumn:1 row:2])),
              render_first_ink_x(after, render_rect_of(k.table, k.table, [k.table frameOfCellAtColumn:1 row:1])));
    render_free(after);
    [k.window close];
}

/* The pixels of a selected row at the left edge of a cell (and of the table) are the colour of the selection like
   the ones inside the cell, on every row line */
static void test_selected_row_is_one_colour_at_the_left_edge_of_its_cells(void) {
    render_prepare_colours();
    Keys k = keys_fixture(NO, YES);
    render_make_key(k.window);
    pump();
    [k.window makeFirstResponder:k.table];
    pump();
    press_field(k, 0, 1, 0);
    ASSERT_EQ(k.table.selectedRow, 1);
    for (int i = 0; i < 5; i++) pump(); /* (a theme may fade) */
    CRRender r = render_view(k.table);
    for (NSInteger column = 0; column < 2; column++) {
        NSRect cell = render_rect_of(k.table, k.table, [k.table frameOfCellAtColumn:column row:1]);
        unsigned inside = render_pixel(r, (int)cell.origin.x + 1, (int)NSMaxY(cell) - 2);
        for (int dx = -2; dx < 2; dx++) { /* (the text begins two pixels later) */
            for (int y = (int)cell.origin.y; y < (int)NSMaxY(cell); y++) {
                /* (the lines between are those of the text, whose first column is anti-aliased white on the accent
                   colour and so lighter than the row: that is not the selection) */
                if (y > (int)cell.origin.y && y < (int)NSMaxY(cell) - 2) continue;
                unsigned p = render_pixel(r, (int)cell.origin.x + dx, y);
                int d = render_colour_distance(p, inside);
                if (d > 6) printf("  [edge] column %ld x=%d y=%d %06x, inside %06x\n", (long)column, (int)cell.origin.x + dx, y, p, inside);
                ASSERT_TRUE(d <= 6);
            }
        }
    }
    render_free(r);
    [k.window close];
}

/* --- the divider of a split view whose pane is a table (the sidebar): the table must not take its grab margin --- */

static void test_divider_next_to_a_table_can_be_dragged(void) {
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 500, 240)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 500, 240)];
    split.vertical = YES;
    split.dividerStyle = NSSplitViewDividerStyleThin;
    KeysTable *ds = [KeysTable new];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 240)];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 200, 240)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"a"];
    column.width = 180;
    [table addTableColumn:column];
    table.dataSource = ds;
    scroll.documentView = table;
    NSView *right = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 240)];
    [split addSubview:scroll];
    [split addSubview:right];
    window.contentView = split;
    [window makeKeyAndOrderFront:nil];
    pump();
    [split setPosition:200 ofDividerAtIndex:0];
    pump();

    /* a press a pixel or two inside the table pane, over the row of a table, is the divider's */
    CGFloat edge = scroll.frame.size.width;
    NSPoint inSplit = NSMakePoint(edge - 2.0, 40.0);
    NSView *hit = [split hitTest:[split.superview convertPoint:inSplit fromView:split]];
    ASSERT_TRUE(hit == split);
    NSPoint inWindow = [split convertPoint:inSplit toView:nil];
    _CRViewMouseDown(hit, 1, 1, 0, inWindow);
    NSPoint dragTo = NSMakePoint(inWindow.x + 60.0, inWindow.y);
    _CRViewMouseDragged(hit, 0, dragTo, 60.0, 0.0);
    _CRViewMouseUp(hit, 1, 1, 0, dragTo);
    pump();
    ASSERT_DOUBLE_EQ(scroll.frame.size.width, edge + 60.0, 3.0);
    /* away from the divider the table still takes its clicks */
    NSPoint middle = NSMakePoint(80.0, 40.0);
    ASSERT_TRUE([split hitTest:[split.superview convertPoint:middle fromView:split]] != split);
    [window close];
}

/* --- The divider of a split view whose panes have content (a sidebar with a tree, a list) ---
   The press comes the way the toolkit gives it (real events on GTK 3 and Windows), not by calling hitTest: and mouseDown:
   by hand: the pane under the grab margin of a divider is a native widget which takes the press itself (a scroll bar, a
   list), or a view which handles it (a program's own list view), and the divider has to win. */

@interface ManyRows : NSObject <NSTableViewDataSource>
@end
@implementation ManyRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return 300; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    return [NSString stringWithFormat:@"row %ld", (long)row];
}
@end

/* A pane which takes a press for itself and does not hand it on, as a program's own list view does */
@interface TakesPresses : NSView
@property (nonatomic, assign) int downs;
@end
@implementation TakesPresses
- (BOOL)isFlipped { return YES; }
- (void)mouseDown:(NSEvent *)event { self.downs++; }
@end

typedef struct {
    NSWindow *window;
    NSSplitView *split;
    NSScrollView *scroll;
    NSTableView *table;
    TakesPresses *right;
} DividerRig;

/* A sidebar of 300 rows (so it scrolls, and has a scroll bar) and a pane which takes presses, a thin divider at x=200 */
static DividerRig divider_rig(void) {
    [NSApplication sharedApplication];
    DividerRig r;
    r.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 500, 240)
                                           styleMask:NSWindowStyleMaskTitled
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    r.split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 500, 240)];
    r.split.vertical = YES;
    r.split.dividerStyle = NSSplitViewDividerStyleThin;
    static ManyRows *ds;
    ds = [ManyRows new];
    r.scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 240)];
    r.scroll.hasVerticalScroller = YES;
    r.table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 200, 240)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"a"];
    column.width = 180;
    [r.table addTableColumn:column];
    r.table.dataSource = ds;
    r.scroll.documentView = r.table;
    r.right = [[TakesPresses alloc] initWithFrame:NSMakeRect(0, 0, 300, 240)];
    [r.split addSubview:r.scroll];
    [r.split addSubview:r.right];
    r.window.contentView = r.split;
    [r.window makeKeyAndOrderFront:nil];
    pump();
    [r.split setPosition:200 ofDividerAtIndex:0];
    pump();
    return r;
}

#if !defined(_WIN32) && CR_GTK == 4
static double g_pointer_origin_x;  /* x of the right pane in the split view when the press began */
static double g_pointer_down_x, g_pointer_down_y;
static GObject *g_pointer_grab;    /* the capture gesture of the split view which took the press, else NULL */

static void find_capture_drag_cb(GObject *c, gpointer data) {
    if (GTK_IS_GESTURE_DRAG(c) && gtk_event_controller_get_propagation_phase(GTK_EVENT_CONTROLLER(c)) == GTK_PHASE_CAPTURE) {
        *(GObject **)data = c;
    }
}

/* The drag gesture the split view has in the capture phase (it decides whether a press is for a divider) */
static GObject *split_capture_drag(DividerRig r) {
    GObject *found = NULL;
    _cr_gtk_test_foreach_controller([r.split _gtkWidget], find_capture_drag_cb, &found);
    return found;
}
#endif

#ifdef _WIN32
/* A mouse message at (x, y) of the split view, which fills the client area of the window (points; y from the top). It is
   sent, not posted, and the loop does not run while the button is down (the mouse capture of a press made by messages
   alone does not last a turn of the loop). */
static void post_mouse(DividerRig r, UINT message, WPARAM wparam, double x, double y) {
    double scale = r.window.backingScaleFactor;
    SendMessageW(_cr_win32_window_hwnd(r.window), message, wparam, MAKELPARAM((int)(x * scale), (int)(y * scale)));
}
#define pointer_settle() ((void)0)
#else
static gboolean count_frame(GtkWidget *widget, GdkFrameClock *clock, gpointer frames) {
    (void)widget;
    (void)clock;
    ++*(int *)frames;
    return G_SOURCE_CONTINUE;
}

/* Runs the main loop until the split view has drawn a frame (at most two seconds): what an event of the pointer changed
   is laid out in the first frame after it, and that one is over when the second begins */
static void pump_a_frame(GtkWidget *split) {
    int frames = 0;
    gint64 end = g_get_monotonic_time() + 2 * G_USEC_PER_SEC;
    guint tick = gtk_widget_add_tick_callback(split, count_frame, &frames, NULL);
    while (frames < 2 && g_get_monotonic_time() < end) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
    gtk_widget_remove_tick_callback(split, tick);
    while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
}
#define pointer_settle() pump_a_frame([r.split _gtkWidget])
#endif

/* The pointer, over (x, y) of the split view (its coordinates, y from the top): the button goes down, moves, goes up */
static void pointer_down(DividerRig r, double x, double y) {
#ifdef _WIN32
    post_mouse(r, WM_MOUSEMOVE, 0, x, y);
    post_mouse(r, WM_LBUTTONDOWN, MK_LBUTTON, x, y);
#elif CR_GTK == 3
    _cr_gtk_test_advance_time(1000); /* (not the second press of a double click) */
    _cr_gtk_test_motion([r.split _gtkWidget], x, y, 0);
    _cr_gtk_test_press([r.split _gtkWidget], x, y, GDK_BUTTON_PRIMARY, 1, 0);
#else
    /* GTK gives the press to the capture gesture of the split view first, which claims it when it is on a divider (the
       gesture says so with its data); else it is for the pane at the pointer, the coordinates are those of its widget.
       The pane may move while the pointer is down (a collapse), so the origin of the press is kept for the whole drag. */
    g_pointer_down_x = x;
    g_pointer_down_y = y;
    g_pointer_grab = NULL;
    GObject *capture = split_capture_drag(r);
    if (capture) {
        g_signal_emit_by_name(capture, "drag-begin", x, y);
        if (g_object_get_data(capture, "cr-grabbing")) g_pointer_grab = capture;
    }
    if (!g_pointer_grab) {
        g_pointer_origin_x = NSMinX(r.right.frame);
        _cr_gtk_test_press([r.right _gtkWidget], x - g_pointer_origin_x, y, GDK_BUTTON_PRIMARY, 1, 0);
    }
#endif
    pointer_settle();
}

static void pointer_move(DividerRig r, double x, double y) {
#ifdef _WIN32
    post_mouse(r, WM_MOUSEMOVE, MK_LBUTTON, x, y);
#elif CR_GTK == 3
    _cr_gtk_test_motion([r.split _gtkWidget], x, y, GDK_BUTTON1_MASK);
#else
    if (g_pointer_grab) {
        g_signal_emit_by_name(g_pointer_grab, "drag-update", x - g_pointer_down_x, y - g_pointer_down_y);
    } else {
        _cr_gtk_test_motion([r.right _gtkWidget], x - g_pointer_origin_x, y, GDK_BUTTON1_MASK);
    }
#endif
    pointer_settle();
}

static void pointer_up(DividerRig r, double x, double y) {
#ifdef _WIN32
    post_mouse(r, WM_LBUTTONUP, 0, x, y);
#elif CR_GTK == 3
    _cr_gtk_test_release([r.split _gtkWidget], x, y, GDK_BUTTON_PRIMARY, 0);
#else
    if (g_pointer_grab) {
        g_signal_emit_by_name(g_pointer_grab, "drag-end", x - g_pointer_down_x, y - g_pointer_down_y);
        g_pointer_grab = NULL;
    } else {
        _cr_gtk_test_release([r.right _gtkWidget], x - g_pointer_origin_x, y, GDK_BUTTON_PRIMARY, 0);
    }
#endif
    pump();
}

/* Presses at x, drags by dx in steps and lets go */
static void pointer_drag(DividerRig r, double x, double y, double dx) {
    pointer_down(r, x, y);
    for (int i = 1; i <= 4; i++) pointer_move(r, x + dx * i / 4.0, y);
    pointer_up(r, x + dx, y);
}

static void test_divider_with_populated_panes_is_grabbed_across_its_whole_margin(void) {
    DividerRig r = divider_rig();
    ASSERT_DOUBLE_EQ(r.scroll.frame.size.width, 200.0, 1.0);
    ASSERT_TRUE(r.table.numberOfRows == 300);
    /* (scrolled away from both ends, so that a press which the scroll bar gets moves it) */
    [r.table scrollPoint:NSMakePoint(0, 1000)];
    pump();
    CGFloat scrolled = r.scroll.contentView.bounds.origin.y;
    ASSERT_DOUBLE_EQ(scrolled, 1000.0, 0.5);
    CGFloat edge = r.scroll.frame.size.width; /* the divider is the pixel after the sidebar */
    /* the cursor rect of the divider and the area which takes its press are the one rect, as AppKit has it for a thin
       divider: the divider and 2 points either side, so x = 198 to 202 here */
    for (int off = -2; off <= 2; off++) {
        [r.split setPosition:200 ofDividerAtIndex:0];
        pump();
        int downs = r.right.downs;
        pointer_drag(r, edge + off, 120.0, 40.0);
        if (fabs(r.scroll.frame.size.width - (edge + 40.0)) > 3.0) {
            printf("  [divider] press at %+d from the divider: the sidebar is %.0f wide, expected %.0f\n", off,
                   r.scroll.frame.size.width, edge + 40.0);
        }
        ASSERT_DOUBLE_EQ(r.scroll.frame.size.width, edge + 40.0, 3.0);
        ASSERT_EQ(r.right.downs, downs);          /* the pane did not get the press */
        ASSERT_EQ(r.table.selectedRow, -1);       /* the tree did not select a row, did not scroll */
        ASSERT_DOUBLE_EQ(r.scroll.contentView.bounds.origin.y, scrolled, 0.5);
    }
    /* a pixel outside of it the panes keep their presses (a press in the rect of the scroll bar is its own) */
    [r.split setPosition:200 ofDividerAtIndex:0];
    pump();
    int downs = r.right.downs;
    pointer_drag(r, edge + 3.0, 120.0, 40.0);
    ASSERT_EQ(r.right.downs, downs + 1);
    ASSERT_DOUBLE_EQ(r.scroll.frame.size.width, edge, 1.0);
    downs = r.right.downs;
    pointer_drag(r, edge + 12.0, 120.0, 40.0);
    ASSERT_EQ(r.right.downs, downs + 1);
    ASSERT_DOUBLE_EQ(r.scroll.frame.size.width, edge, 1.0);
    pointer_drag(r, edge - 12.0, 120.0, 40.0);
    ASSERT_DOUBLE_EQ(r.scroll.frame.size.width, edge, 1.0);
    [r.window close];
}

/* The same, and then over and over: dragging the divider with the press next to it leaves it grabbable */
static void test_divider_with_populated_panes_can_be_dragged_again_and_again(void) {
    DividerRig r = divider_rig();
    CGFloat expected = 200.0;
    for (int i = 0; i < 4; i++) {
        /* from the sidebar's side, over its rows, then from the other side, over the pane which takes presses */
        pointer_drag(r, r.scroll.frame.size.width - 2.0, 120.0, 30.0);
        expected += 30.0;
        ASSERT_DOUBLE_EQ(r.scroll.frame.size.width, expected, 3.0);
        expected = r.scroll.frame.size.width;
        pointer_drag(r, r.scroll.frame.size.width + 2.0, 120.0, -20.0);
        expected -= 20.0;
        ASSERT_DOUBLE_EQ(r.scroll.frame.size.width, expected, 3.0);
        expected = r.scroll.frame.size.width;
    }
    ASSERT_EQ(r.right.downs, 0);
    ASSERT_EQ(r.table.selectedRow, -1);
    [r.window close];
}

/* The same panes under a split view controller with a sidebar item, the way the main window has them. The controller and
   the item are kept here (a static, a test at a time). */
static NSSplitViewController *g_rig_controller;
static NSSplitViewItem *g_rig_sidebar;

static DividerRig divider_rig_with_sidebar(void) {
    [NSApplication sharedApplication];
    DividerRig r;
    r.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 500, 240)
                                           styleMask:NSWindowStyleMaskTitled
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    static ManyRows *ds;
    ds = [ManyRows new];
    r.scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 240)];
    r.scroll.hasVerticalScroller = YES;
    r.table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 200, 240)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"a"];
    column.width = 180;
    [r.table addTableColumn:column];
    r.table.dataSource = ds;
    r.scroll.documentView = r.table;
    r.right = [[TakesPresses alloc] initWithFrame:NSMakeRect(0, 0, 300, 240)];
    NSViewController *leftVC = [[NSViewController alloc] init];
    leftVC.view = r.scroll;
    NSViewController *rightVC = [[NSViewController alloc] init];
    rightVC.view = r.right;
    g_rig_controller = [[NSSplitViewController alloc] init];
    g_rig_sidebar = [NSSplitViewItem sidebarWithViewController:leftVC];
    g_rig_sidebar.minimumThickness = 100.0;
    [g_rig_controller addSplitViewItem:g_rig_sidebar];
    [g_rig_controller addSplitViewItem:[NSSplitViewItem splitViewItemWithViewController:rightVC]];
    r.split = g_rig_controller.splitView;
    r.window.contentView = r.split;
    [r.window makeKeyAndOrderFront:nil];
    pump();
    [r.split setPosition:200 ofDividerAtIndex:0];
    pump();
    return r;
}

/* "After I collapsed and re-expanded the sidebar I can no longer resize it". Dragged far enough the sidebar
   collapses (the pointer may go on, and bring it back); it comes back with the toolbar button too (the item's collapsed
   property); the divider is grabbed in all its margin then, and the sidebar has the width it had. */
static void test_divider_can_be_dragged_after_the_sidebar_collapsed_and_expanded(void) {
    DividerRig r = divider_rig_with_sidebar();
    ASSERT_DOUBLE_EQ(r.scroll.frame.size.width, 200.0, 1.0);
    for (int round = 0; round < 3; round++) {
        /* collapsed by the drag (the pointer goes on to the left edge) */
        pointer_down(r, 200.0, 120.0);
        for (int i = 1; i <= 8; i++) pointer_move(r, 200.0 - 25.0 * i, 120.0);
        pointer_up(r, 0.0, 120.0);
        ASSERT_TRUE(g_rig_sidebar.collapsed);
        ASSERT_TRUE([r.split isSubviewCollapsed:r.scroll]);
        /* and back (the button) */
        g_rig_sidebar.collapsed = NO;
        pump();
        ASSERT_TRUE(![r.split isSubviewCollapsed:r.scroll]);
        ASSERT_DOUBLE_EQ(r.scroll.frame.size.width, 200.0, 2.0);
        /* the divider is where it was and is grabbed on either side of it, and moves both ways */
        for (int off = -2; off <= 2; off += 2) {
            CGFloat edge = r.scroll.frame.size.width;
            pointer_drag(r, edge + off, 120.0, 30.0);
            ASSERT_DOUBLE_EQ(r.scroll.frame.size.width, edge + 30.0, 3.0);
            pointer_drag(r, r.scroll.frame.size.width + off, 120.0, -30.0);
            ASSERT_DOUBLE_EQ(r.scroll.frame.size.width, edge, 3.0);
        }
        /* collapsed and brought back by the same drag: the pointer goes left past the edge and returns */
        CGFloat edge = r.scroll.frame.size.width;
        pointer_down(r, edge, 120.0);
        for (int i = 1; i <= 8; i++) pointer_move(r, edge - 25.0 * i, 120.0);
        ASSERT_TRUE(g_rig_sidebar.collapsed);
        for (int i = 1; i <= 8; i++) pointer_move(r, 25.0 * i, 120.0);
        pointer_up(r, 200.0, 120.0);
        ASSERT_TRUE(!g_rig_sidebar.collapsed);
        ASSERT_DOUBLE_EQ(r.scroll.frame.size.width, 200.0, 4.0);
        pointer_drag(r, r.scroll.frame.size.width + 1.0, 120.0, 40.0);
        ASSERT_DOUBLE_EQ(r.scroll.frame.size.width, 240.0, 4.0);
        [r.split setPosition:200 ofDividerAtIndex:0];
        pump();
    }
    ASSERT_EQ(r.right.downs, 0);
    ASSERT_EQ(r.table.selectedRow, -1);
    [r.window close];
    g_rig_controller = nil;
    g_rig_sidebar = nil;
}

/* --- Expanding and collapsing a whole subtree --- */

/* A section "All" with two folders, each with two tracks (the arrays are the children of an item, the strings are leaves) */
@interface DeepTree : NSObject <NSOutlineViewDataSource, NSOutlineViewDelegate>
@property (nonatomic, strong) NSArray *top;
@end
@implementation DeepTree
- (instancetype)init {
    if ((self = [super init])) {
        _top = @[ @[ @"All", @[ @"A", @"a1", @"a2" ], @[ @"B", @"b1", @"b2" ] ] ];
    }
    return self;
}
- (NSInteger)outlineView:(NSOutlineView *)ov numberOfChildrenOfItem:(id)item {
    NSArray *a = item ?: _top;
    return item ? (NSInteger)a.count - 1 : (NSInteger)a.count;
}
- (id)outlineView:(NSOutlineView *)ov child:(NSInteger)i ofItem:(id)item {
    return item ? ((NSArray *)item)[(NSUInteger)i + 1] : _top[(NSUInteger)i];
}
- (BOOL)outlineView:(NSOutlineView *)ov isItemExpandable:(id)item { return [item isKindOfClass:[NSArray class]]; }
- (BOOL)outlineView:(NSOutlineView *)ov isGroupItem:(id)item { return item == _top[0]; }
- (id)outlineView:(NSOutlineView *)ov objectValueForTableColumn:(NSTableColumn *)c byItem:(id)item {
    return [item isKindOfClass:[NSArray class]] ? ((NSArray *)item)[0] : item;
}
@end

static void option_click_row(NSOutlineView *ov, NSWindow *window, NSInteger row, CGFloat x) {
    NSRect rect = [ov rectOfRow:row];
    NSPoint p = NSMakePoint(x, NSMidY(rect));
    NSView *hit = [ov hitTest:[ov.superview convertPoint:p fromView:ov]];
    NSPoint inWindow = [ov convertPoint:p toView:nil];
    _CRViewMouseDown(hit, 1, 1, NSEventModifierFlagOption, inWindow);
    _CRViewMouseUp(hit, 1, 1, NSEventModifierFlagOption, inWindow);
    pump();
}

/* Option-click on a section row opens everything below it and the next one closes all of it, as on macOS; the same
   on the arrow of a folder, where Shift does it too (the combination of the GTK and Windows trees) */
static void test_option_click_expands_and_collapses_a_whole_subtree(void) {
    DeepTree *tree = [DeepTree new];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 240)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 240)];
    NSOutlineView *ov = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 300, 240)];
    ov.headerView = nil;
    ov.selectionHighlightStyle = NSTableViewSelectionHighlightStyleSourceList;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    column.width = 280;
    [ov addTableColumn:column];
    ov.outlineTableColumn = column;
    ov.dataSource = tree;
    ov.delegate = tree;
    scroll.documentView = ov;
    window.contentView = scroll;
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_EQ(ov.numberOfRows, 3);                   /* the section shows its two folders, closed */
    option_click_row(ov, window, 0, 60.0);
    ASSERT_EQ(ov.numberOfRows, 1 + 2 + 4);           /* the section, two folders, four tracks */
    ASSERT_TRUE([ov isItemExpanded:tree.top[0][1]]); /* the folders are open too */
    option_click_row(ov, window, 0, 60.0);
    ASSERT_EQ(ov.numberOfRows, 3);                   /* all of it is closed again */
    ASSERT_TRUE(![ov isItemExpanded:tree.top[0][1]]);
    /* a plain click on the section changes nothing */
    NSRect rect = [ov rectOfRow:0];
    NSPoint p = NSMakePoint(60.0, NSMidY(rect));
    NSView *hit = [ov hitTest:[ov.superview convertPoint:p fromView:ov]];
    _CRViewMouseDown(hit, 1, 1, 0, [ov convertPoint:p toView:nil]);
    _CRViewMouseUp(hit, 1, 1, 0, [ov convertPoint:p toView:nil]);
    pump();
    ASSERT_EQ(ov.numberOfRows, 3);
    /* the program asks for the same: the folder alone, then the whole section */
    [ov expandItem:tree.top[0][1]];
    ASSERT_EQ(ov.numberOfRows, 5);
    [ov expandItem:tree.top[0] expandChildren:YES];
    ASSERT_EQ(ov.numberOfRows, 7);
    [ov collapseItem:tree.top[0] collapseChildren:YES];
    ASSERT_EQ(ov.numberOfRows, 3);
    [window close];
}

/* --- What the program hears of an edit, as measured on macOS --- */

@interface KeysFormatter : NSFormatter
@end
@implementation KeysFormatter
- (NSString *)stringForObjectValue:(id)value { return [value isKindOfClass:[NSString class]] ? [value uppercaseString] : @""; }
- (NSString *)editingStringForObjectValue:(id)value { return value; }
- (BOOL)getObjectValue:(id *)value forString:(NSString *)string errorDescription:(NSString **)error {
    *value = string;
    return YES;
}
@end

/* The delegate of a table, and of the fields of the cells of a table with views: writes down what it is told */
@interface KeysListener : NSObject <NSTableViewDelegate, NSTextFieldDelegate>
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@property (nonatomic, weak) NSTableView *table;
@property (nonatomic, assign) BOOL vetoes;       /* textShouldEndEditing: says no */
@property (nonatomic, assign) BOOL viewBased;
@property (nonatomic, assign) BOOL formats;      /* willDisplayCell: gives the cells of column b a formatter */
@property (nonatomic, strong) KeysFormatter *formatter;
@property (nonatomic, strong) id lastCell;      /* what willDisplayCell: was given last */
@property (nonatomic, weak) KeysTable *ds;
@end
@implementation KeysListener
- (instancetype)init {
    if ((self = [super init])) {
        _log = [NSMutableArray array];
        _formatter = [KeysFormatter new];
    }
    return self;
}
- (BOOL)respondsToSelector:(SEL)selector {
    if (!self.viewBased && sel_isEqual(selector, @selector(tableView:viewForTableColumn:row:))) return NO;
    if (self.viewBased && sel_isEqual(selector, @selector(tableView:willDisplayCell:forTableColumn:row:))) return NO;
    return [super respondsToSelector:selector];
}
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSTextField *field = [NSTextField textFieldWithString:self.ds.cells[(NSUInteger)row][[column.identifier isEqualToString:@"a"] ? 0 : 1]];
    field.bordered = NO;
    field.drawsBackground = NO;
    field.editable = YES;
    field.identifier = [NSString stringWithFormat:@"%@%ld", column.identifier, (long)row];
    field.target = self;
    field.action = @selector(acted:);
    field.delegate = self;
    return field;
}
- (void)acted:(NSTextField *)field { [self.log addObject:[NSString stringWithFormat:@"action %@", field.identifier]]; }
- (void)tableView:(NSTableView *)tableView willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    [self.log addObject:[NSString stringWithFormat:@"display %@%ld", column.identifier, (long)row]];
    if ([column.identifier isEqualToString:@"b"]) self.lastCell = cell;
    if (self.formats && [column.identifier isEqualToString:@"b"]) ((NSTextFieldCell *)cell).formatter = self.formatter;
}
- (void)controlTextDidBeginEditing:(NSNotification *)note { [self.log addObject:@"begin"]; }
- (void)controlTextDidEndEditing:(NSNotification *)note {
    id control = note.object;
    NSString *who = control == self.table ? @"table" : @"field";
    [self.log addObject:[NSString stringWithFormat:@"end %@ %@", who, note.userInfo[NSTextMovementUserInfoKey]]];
}
- (BOOL)control:(NSControl *)control isValidObject:(id)object {
    [self.log addObject:[NSString stringWithFormat:@"valid %@ %@", control == self.table ? @"table" : @"field", object]];
    return YES;
}
- (BOOL)control:(NSControl *)control textShouldEndEditing:(NSText *)editor {
    [self.log addObject:[NSString stringWithFormat:@"should %@", editor.string]];
    return !self.vetoes;
}
@end

#define ASSERT_KEYS_LOG(listener, expected) \
    ASSERT_STR_EQ([[(listener).log componentsJoinedByString:@", "] UTF8String], expected)

static KeysListener *listen(Keys k, BOOL viewBased) {
    KeysListener *l = [KeysListener new];
    l.table = k.table;
    l.ds = k.ds;
    l.viewBased = viewBased;
    k.table.delegate = l;
    [k.table reloadData];
    pump();
    [l.log removeAllObjects];
    return l;
}

/* The cell at row 0 is being edited after Return on the selected row */
static void start_editing_row(Keys k, NSInteger row) {
    select_row(k, row);
    [k.table keyDown:key_event(k.table, '\r', 0)];
    pump();
}

/* (on macOS it is Tab which does it; here Tab is left to the key view loop) */
static void test_f2_on_a_table_with_a_selected_row_edits_its_first_editable_cell(void) {
    Keys k = keys_fixture(NO, YES);
    [k.window makeFirstResponder:k.table];
    [k.table keyDown:key_event(k.table, NSF2FunctionKey, 0)];
    pump();
    ASSERT_EQ(k.table.editedRow, -1); /* no selected row */
    select_row(k, 1);
    NSEventModifierFlags modifiers[] = { NSEventModifierFlagShift, NSEventModifierFlagControl, NSEventModifierFlagOption,
                                         NSEventModifierFlagCommand };
    for (size_t i = 0; i < sizeof(modifiers) / sizeof(modifiers[0]); i++) {
        [k.table keyDown:key_event(k.table, NSF2FunctionKey, modifiers[i])];
        pump();
        ASSERT_EQ(k.table.editedRow, -1);
    }
    [k.table keyDown:key_event(k.table, '\t', NSEventModifierFlagShift)];
    [k.table keyDown:key_event(k.table, '\t', 0)];
    pump();
    ASSERT_EQ(k.table.editedRow, -1);
    ASSERT_TRUE(k.window.firstResponder == k.table);
    [k.table keyDown:key_event(k.table, NSF2FunctionKey, 0)];
    pump();
    ASSERT_TRUE(editing(k, 1, 1)); /* column a cannot be edited: the first editable cell of the row */
    ASSERT_EQ(k.table.selectedRow, 1);
    [k.window close];

    k = keys_fixture(NO, NO);
    select_row(k, 1);
    [k.table keyDown:key_event(k.table, NSF2FunctionKey, 0)];
    pump();
    ASSERT_EQ(k.table.editedRow, -1); /* no cell can be edited */
    [k.window close];

    /* the same with fields in cell views */
    k = keys_fixture(YES, YES);
    KeysListener *l = listen(k, YES);
    select_row(k, 2);
    [k.table keyDown:key_event(k.table, NSF2FunctionKey, 0)];
    pump();
    ASSERT_TRUE(k.window.firstResponder == field_at(k, 0, 2));
    k.table.delegate = nil;
    (void)l;
    [k.window close];
}

static void test_the_end_of_editing_tells_the_movement_which_ended_it(void) {
    Keys k = keys_fixture(YES, YES);
    KeysListener *l = listen(k, NO);
    start_editing_row(k, 0);
    NSTextField *a0 = field_at(k, 0, 0), *b0 = field_at(k, 1, 0);
    ASSERT_TRUE(editing(k, 0, 0));
    ASSERT_KEYS_LOG(l, "");

    /* Tab and Shift-Tab: Tab (0x11) and Backtab (0x12), the object is the table, which is the control of its cells; the
       cell was not changed: the notification is sent all the same, and nothing is set */
    ASSERT_TRUE([a0 _tableCellKey:1]);
    pump();
    ASSERT_TRUE(editing(k, 1, 0));
    ASSERT_TRUE([b0 _tableCellKey:2]);
    pump();
    ASSERT_TRUE(editing(k, 0, 0));
    ASSERT_KEYS_LOG(l, "end table 17, end table 18");
    ASSERT_EQ(k.ds.sets, 0);
    /* Return (0x10) */
    [l.log removeAllObjects];
    ASSERT_TRUE([a0 _endEditingByReturn]);
    [a0 _sendFieldAction];
    [a0 _returnPressed];
    pump();
    ASSERT_KEYS_LOG(l, "end table 16");
    ASSERT_TRUE(k.window.firstResponder == k.table);
    /* the focus going somewhere else (Other, 0) */
    [l.log removeAllObjects];
    [k.table keyDown:key_event(k.table, '\r', 0)];
    pump();
    ASSERT_TRUE(editing(k, 0, 0));
    [k.window makeFirstResponder:nil];
    pump();
    ASSERT_KEYS_LOG(l, "end table 0");
    ASSERT_EQ(k.ds.sets, 0);
    /* Escape gives the edit up: no notification at all */
    [l.log removeAllObjects];
    select_row(k, 0);
    [k.table keyDown:key_event(k.table, '\r', 0)];
    pump();
    ASSERT_TRUE([field_at(k, 0, 0) _tableCellKey:0]);
    pump();
    ASSERT_KEYS_LOG(l, "");
    k.table.delegate = nil;
    [k.window close];
}

static void test_a_cell_with_views_sends_its_action_when_the_edit_ends_also_if_not_changed(void) {
    Keys k = keys_fixture(YES, YES);
    KeysListener *l = listen(k, YES);
    start_editing_row(k, 0);
    NSTextField *a0 = field_at(k, 0, 0);
    ASSERT_TRUE(k.window.firstResponder == a0);
    ASSERT_EQ(k.table.editedRow, -1); /* (as on macOS, a table with views does not know the cell which is edited) */
    ASSERT_EQ(k.table.editedColumn, -1);
    /* Tab: the end (movement Tab) and the action of the cell, then the next cell is edited */
    ASSERT_TRUE([a0 _tableCellKey:1]);
    pump();
    ASSERT_KEYS_LOG(l, "end field 17, action a0");
    ASSERT_TRUE(k.window.firstResponder == field_at(k, 1, 0));
    /* Shift-Tab, at the first cell: the table has the focus */
    [l.log removeAllObjects];
    ASSERT_TRUE([field_at(k, 1, 0) _tableCellKey:2]);
    pump();
    ASSERT_KEYS_LOG(l, "end field 18, action b0");
    ASSERT_TRUE(k.window.firstResponder == a0);
    [l.log removeAllObjects];
    ASSERT_TRUE([a0 _tableCellKey:2]);
    pump();
    ASSERT_KEYS_LOG(l, "end field 18, action a0");
    ASSERT_TRUE(k.window.firstResponder == k.table);
    /* the focus going elsewhere ends the edit of a cell which was not changed too */
    [l.log removeAllObjects];
    [k.window makeFirstResponder:field_at(k, 1, 1)];
    [k.window makeFirstResponder:k.table];
    pump();
    ASSERT_KEYS_LOG(l, "end field 0, action b1");
    /* Return */
    [l.log removeAllObjects];
    [k.window makeFirstResponder:a0];
    ASSERT_TRUE([a0 _endEditingByReturn]);
    [a0 _sendFieldAction];
    [a0 _returnPressed];
    pump();
    ASSERT_KEYS_LOG(l, "end field 16, action a0");
    /* Escape: neither */
    [l.log removeAllObjects];
    [k.window makeFirstResponder:a0];
    ASSERT_TRUE([a0 _tableCellKey:0]);
    pump();
    ASSERT_KEYS_LOG(l, "");
    k.table.delegate = nil;
    [k.window close];
}

static void test_the_delegate_can_keep_an_edit_which_changed_the_text_going(void) {
    Keys k = keys_fixture(YES, YES);
    KeysListener *l = listen(k, NO);
    start_editing_row(k, 0);
    NSTextField *a0 = field_at(k, 0, 0);
    /* nothing changed: the delegate is not asked */
    ASSERT_TRUE([a0 _mayEndEditing]);
    ASSERT_KEYS_LOG(l, "");
    type_into(a0, @"a0x");
    ASSERT_KEYS_LOG(l, "begin");
    l.vetoes = YES;
    [l.log removeAllObjects];
    /* the value is asked about first, then the editor (which holds the text), the control is the table */
    ASSERT_TRUE(![a0 _mayEndEditing]);
    ASSERT_KEYS_LOG(l, "valid table a0x, should a0x");
    /* Tab, Return and the program's own change of the first responder are refused; the edit goes on */
    ASSERT_TRUE([a0 _tableCellKey:1]);
    ASSERT_TRUE(![a0 _endEditingByReturn]);
    ASSERT_TRUE(![k.window makeFirstResponder:k.table]);
    pump();
    ASSERT_TRUE(editing(k, 0, 0));
    ASSERT_EQ(k.ds.sets, 0);
    ASSERT_TRUE(![l.log containsObject:@"end table 17"]);
    ASSERT_TRUE(![l.log containsObject:@"end table 16"]);
    /* agreed: it ends, and the delegate is not asked twice for the same text */
    l.vetoes = NO;
    [l.log removeAllObjects];
    ASSERT_TRUE([a0 _tableCellKey:1]);
    pump();
    ASSERT_KEYS_LOG(l, "valid table a0x, should a0x, end table 17");
    ASSERT_EQ(k.ds.sets, 1);
    ASSERT_STR_EQ([k.ds.cells[0][0] UTF8String], "a0x");
    ASSERT_TRUE(editing(k, 1, 0));
    k.table.delegate = nil;
    [k.window close];
}

static void test_the_delegate_sets_the_formatter_of_a_cell_before_it_is_shown(void) {
    Keys k = keys_fixture(YES, YES);
    KeysListener *l = listen(k, NO);
    l.formats = YES;
    [l.log removeAllObjects];
    [k.table reloadData];
    pump();
    /* the cell is given to the delegate for each cell which is made; the text shown is the formatter's */
    ASSERT_TRUE([l.log containsObject:@"display b0"]);
    ASSERT_TRUE([l.log containsObject:@"display a2"]);
    ASSERT_STR_EQ([field_at(k, 1, 0).stringValue UTF8String], "B0");
    ASSERT_STR_EQ([field_at(k, 0, 0).stringValue UTF8String], "a0");
    /* the delegate got the NSTextFieldCell of the field (not the field), whose formatter is the field's */
    ASSERT_TRUE([l.lastCell isKindOfClass:[NSTextFieldCell class]]);
    ASSERT_TRUE(![l.lastCell isKindOfClass:[NSView class]]);
    ASSERT_TRUE(l.lastCell == [(NSTextField *)[l.lastCell controlView] cell]);
    ASSERT_TRUE(field_at(k, 1, 0).formatter == l.formatter && field_at(k, 1, 0).cell.formatter == l.formatter);
    /* an edit starts with the editing string (here the value itself, as the formatter of a program may give it: the
       text of a cell with many values is edited whole) */
    select_row(k, 0);
    [k.table editColumn:1 row:0 withEvent:nil select:YES];
    pump();
    ASSERT_TRUE(editing(k, 1, 0));
    ASSERT_STR_EQ([field_at(k, 1, 0).stringValue UTF8String], "b0");
    /* and shows the formatter's text again when it ended without a change */
    ASSERT_TRUE([field_at(k, 1, 0) _endEditingByReturn]);
    [field_at(k, 1, 0) _returnPressed];
    pump();
    ASSERT_STR_EQ([field_at(k, 1, 0).stringValue UTF8String], "B0");
    ASSERT_EQ(k.ds.sets, 0);
    /* and when it was changed: what the formatter makes of the value is set, then shown */
    [k.table editColumn:1 row:0 withEvent:nil select:YES];
    pump();
    type_into(field_at(k, 1, 0), @"new");
    [field_at(k, 1, 0) _tableCellKey:2];
    pump();
    ASSERT_EQ(k.ds.sets, 1);
    ASSERT_STR_EQ([k.ds.cells[0][1] UTF8String], "new");
    ASSERT_STR_EQ([field_at(k, 1, 0).stringValue UTF8String], "NEW");
    /* a table with views asks for no cell */
    k.table.delegate = nil;
    [k.window close];
}

/* Shows the first line of a value, and no more than 50 characters of it; an edit gets the whole value */
@interface KeysShortener : KeysFormatter
@end
@implementation KeysShortener
- (NSString *)stringForObjectValue:(id)value {
    if (![value isKindOfClass:[NSString class]]) return @"";
    NSUInteger end = MIN([value length], (NSUInteger)50);
    for (NSUInteger i = 0; i < end; i++) {
        unichar c = [value characterAtIndex:i];
        if (c == '\n' || c == '\r') end = i;
    }
    return end == [value length] ? value : [[value substringToIndex:end] stringByAppendingString:@" (...)"];
}
@end

/* The values which a field shows shortened, or which the text control of a toolkit may change: with line breaks, long ones
   (the text of a GTK entry has at most 65535 bytes; a Windows edit control under Wine takes minutes for so long a line) */
static NSString *long_value(NSUInteger length) {
    NSMutableString *value = [NSMutableString string];
    while (value.length < length) [value appendString:@"abcdefghi "];
    return value;
}

/* The length of the long value in the edits with typing. For each of them the field makes a field editor with the text for
   the delegate. On Windows this is a rich edit control without a width, where every character is a line of its own: under
   Wine 5500 characters take 5 seconds. The edits without typing have the 5500 there too. */
#ifdef _WIN32
#define CR_TYPED_LENGTH 1000
#else
#define CR_TYPED_LENGTH 5500
#endif

static NSArray<NSString *> *awkward_values(NSUInteger length) {
    return @[
        @"one\ntwo", @"\nfirst line empty", @"one\r\ntwo\r\n", @"tab\tand\rreturn", @"  spaces  \n\n", long_value(length),
#ifndef _WIN32
        long_value(70000),
#endif
    ];
}

/* Types at the end of the text, in the toolkit's control */
static void type_at_the_end(NSTextField *field, const char *text) {
#ifdef _WIN32
    HWND edit = GetFocus();
    LRESULT length = SendMessageW(edit, WM_GETTEXTLENGTH, 0, 0);
    SendMessageW(edit, EM_SETSEL, (WPARAM)length, (LPARAM)length);
    for (; *text; text++) SendMessageW(edit, WM_CHAR, (WPARAM)*text, 1);
#else
    _cr_gtk_test_type_text([field _gtkWidget], text);
#endif
    pump();
}

static void press_return(NSTextField *field) {
#ifdef _WIN32
    if (![field _endEditingByReturn]) return;
    [field _sendFieldAction];
    [field _returnPressed];
#else
    _cr_gtk_test_activate([field _gtkWidget]);
#endif
    pump();
}

typedef NS_ENUM(int, KeysEnd) { KeysEndReturn, KeysEndTab, KeysEndFocus, KeysEndCount };

static void end_edit(Keys k, NSTextField *field, KeysEnd end) {
    if (end == KeysEndReturn) press_return(field);
    else if (end == KeysEndTab) [field _tableCellKey:1];
    else [k.window makeFirstResponder:k.table];
    pump();
}

/* Measured on macOS: the edit starts with the editing string, and what the formatter makes of the text at the end is set
   only when it is not the value the cell had. An edit without typing never sets one. */
static void check_unchanged_edits(BOOL formats) {
    Keys k = keys_fixture(NO, YES);
    KeysListener *l = listen(k, NO);
    l.formatter = [KeysShortener new];
    l.formats = formats;
    for (NSString *value in awkward_values(5500)) {
        k.ds.cells[0][1] = value;
        [k.table reloadData];
        pump();
        for (KeysEnd end = 0; end < KeysEndCount; end++) {
            select_row(k, 0);
            [k.table editColumn:1 row:0 withEvent:nil select:YES];
            pump();
            ASSERT_TRUE(editing(k, 1, 0));
            ASSERT_TRUE([field_at(k, 1, 0).stringValue isEqualToString:value]);
            end_edit(k, field_at(k, 1, 0), end);
            ASSERT_TRUE([k.ds.cells[0][1] isEqualToString:value]);
            ASSERT_EQ(k.ds.sets, 0);
            NSString *shown = formats ? [l.formatter stringForObjectValue:value] : value;
            ASSERT_TRUE([field_at(k, 1, 0).stringValue isEqualToString:shown]);
        }
    }
    k.table.delegate = nil;
    [k.window close];
}

static void test_an_edit_without_typing_keeps_a_value_which_is_shown_shortened(void) { check_unchanged_edits(YES); }
static void test_an_edit_without_typing_keeps_a_value_with_line_breaks(void) { check_unchanged_edits(NO); }

/* What is typed is added to the whole value, once */
static void test_typing_into_a_value_which_is_shown_shortened_keeps_the_rest(void) {
    Keys k = keys_fixture(NO, YES);
    KeysListener *l = listen(k, NO);
    l.formatter = [KeysShortener new];
    l.formats = YES;
    int sets = 0;
    for (NSString *value in awkward_values(CR_TYPED_LENGTH)) {
        if (value.length > 60000) continue; /* (more than a GTK entry can hold) */
        for (KeysEnd end = 0; end < KeysEndCount; end++) {
            k.ds.cells[0][1] = value;
            [k.table reloadData];
            pump();
            select_row(k, 0);
            [k.table editColumn:1 row:0 withEvent:nil select:YES];
            pump();
            ASSERT_TRUE(editing(k, 1, 0));
            type_at_the_end(field_at(k, 1, 0), "x");
            end_edit(k, field_at(k, 1, 0), end);
            ASSERT_EQ(k.ds.sets, ++sets);
            NSString *expected = [value stringByAppendingString:@"x"];
            ASSERT_TRUE([k.ds.cells[0][1] isEqualToString:expected]);
            ASSERT_TRUE([field_at(k, 1, 0).stringValue isEqualToString:[l.formatter stringForObjectValue:expected]]);
        }
    }
    k.table.delegate = nil;
    [k.window close];
}

/* A field which is not a cell of a table without views: the value goes to its cell (objectValue), the text is the
   formatter's again when the edit ends, and the action finds both. After Return the edit goes on, with the whole value. */
static void check_formatted_field(NSWindow *window, NSTextField *field, NSView *other, BOOL cell) {
    KeysShortener *formatter = [KeysShortener new];
    field.formatter = formatter;
    for (NSString *value in awkward_values(CR_TYPED_LENGTH)) {
        if (value.length > 60000) continue;
        for (int typed = 0; typed < 2; typed++) {
            NSString *expected = typed ? [value stringByAppendingString:@"x"] : value;
            for (int byReturn = 0; byReturn < 2; byReturn++) {
                [window makeFirstResponder:other];
                [field.cell setObjectValue:value];
                ASSERT_TRUE([field.stringValue isEqualToString:[formatter stringForObjectValue:value]]);
                [window makeFirstResponder:field];
                pump();
                ASSERT_TRUE([field.stringValue isEqualToString:value]);
                if (typed) type_at_the_end(field, "x");
                if (byReturn) {
                    press_return(field);
                    ASSERT_TRUE([[field.cell objectValue] isEqual:expected]);
                    if (!cell) {
                        ASSERT_TRUE(window.firstResponder == field);
                        ASSERT_TRUE([field.stringValue isEqualToString:expected]);
                    }
                }
                [window makeFirstResponder:other];
                pump();
                ASSERT_TRUE([[field.cell objectValue] isEqual:expected]);
                ASSERT_TRUE([field.stringValue isEqualToString:[formatter stringForObjectValue:expected]]);
            }
        }
    }
    /* a text which the program sets is the value from then on */
    field.stringValue = @"plain";
    ASSERT_STR_EQ([[field.cell objectValue] UTF8String], "plain");
    [window makeFirstResponder:field];
    pump();
    ASSERT_STR_EQ([field.stringValue UTF8String], "plain");
    [window makeFirstResponder:other];
    pump();
    ASSERT_STR_EQ([field.stringValue UTF8String], "plain");
}

static void test_an_edit_of_a_field_with_a_formatter_keeps_its_value(void) {
    Keys k = keys_fixture(NO, YES);
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 8, 200, 24)];
    [k.window.contentView addSubview:field];
    pump();
    check_formatted_field(k.window, field, k.table, NO);
    [k.window close];
}

static void test_an_edit_of_a_field_in_a_table_with_views_keeps_its_value(void) {
    Keys k = keys_fixture(NO, YES);
    KeysListener *l = listen(k, YES);
    select_row(k, 0);
    check_formatted_field(k.window, field_at(k, 1, 0), k.table, YES);
    ASSERT_TRUE([l.log containsObject:@"action b0"]);
    k.table.delegate = nil;
    [k.window close];
}

/* The shortcut of the menu's Select All (Control+A, chosen by the program) selects all rows of the table with the focus;
   while a cell is edited it selects the text of the cell, and the rows stay as they are */
static void test_select_all_of_the_menu_selects_the_rows_or_the_text_of_the_edited_cell(void) {
    Keys k = keys_fixture(YES, YES);
    NSMenu *previousMenu = NSApp.mainMenu;
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    NSMenuItem *item = [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    item.keyEquivalentModifierMask = NSEventModifierFlagControl;
    [mainMenu addItemWithTitle:@"Edit" action:NULL keyEquivalent:@""].submenu = edit;
    NSApp.mainMenu = mainMenu;

    k.table.allowsMultipleSelection = YES;
    [k.window makeFirstResponder:k.table];
    [k.table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    ASSERT_TRUE(_CRPerformMenuKeyEquivalent('a', NSEventModifierFlagControl));
    ASSERT_EQ(k.table.selectedRowIndexes.count, 3);

    [k.table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    [k.table editColumn:0 row:1 withEvent:nil select:NO];
    pump();
    ASSERT_TRUE(editing(k, 0, 1));
    ASSERT_TRUE(_CRPerformMenuKeyEquivalent('a', NSEventModifierFlagControl));
    ASSERT_EQ(k.table.selectedRowIndexes.count, 1);
#ifndef _WIN32
    gint start = 0, end = 0;
    gtk_editable_get_selection_bounds(GTK_EDITABLE([field_at(k, 0, 1) _gtkWidget]), &start, &end);
    ASSERT_EQ(end - start, 2); /* "a1" */
#endif
    ASSERT_TRUE(editing(k, 0, 1));
    NSApp.mainMenu = previousMenu;
    [k.window close];
}

void run_table_keys_tests(void) {
    RUN_TEST(test_select_all_of_the_menu_selects_the_rows_or_the_text_of_the_edited_cell);
    RUN_TEST(test_f2_on_a_table_with_a_selected_row_edits_its_first_editable_cell);
    RUN_TEST(test_the_end_of_editing_tells_the_movement_which_ended_it);
    RUN_TEST(test_a_cell_with_views_sends_its_action_when_the_edit_ends_also_if_not_changed);
    RUN_TEST(test_the_delegate_can_keep_an_edit_which_changed_the_text_going);
    RUN_TEST(test_the_delegate_sets_the_formatter_of_a_cell_before_it_is_shown);
    RUN_TEST(test_an_edit_without_typing_keeps_a_value_which_is_shown_shortened);
    RUN_TEST(test_an_edit_without_typing_keeps_a_value_with_line_breaks);
    RUN_TEST(test_typing_into_a_value_which_is_shown_shortened_keeps_the_rest);
    RUN_TEST(test_an_edit_of_a_field_with_a_formatter_keeps_its_value);
    RUN_TEST(test_an_edit_of_a_field_in_a_table_with_views_keeps_its_value);
    RUN_TEST(test_option_click_expands_and_collapses_a_whole_subtree);
    RUN_TEST(test_divider_next_to_a_table_can_be_dragged);
    RUN_TEST(test_divider_with_populated_panes_is_grabbed_across_its_whole_margin);
    RUN_TEST(test_divider_with_populated_panes_can_be_dragged_again_and_again);
    RUN_TEST(test_divider_can_be_dragged_after_the_sidebar_collapsed_and_expanded);
    RUN_TEST(test_click_selects_then_second_click_edits_then_outside_click_ends);
    RUN_TEST(test_modifier_clicks_select_rows_and_do_not_edit);
    RUN_TEST(test_shift_anchor_is_recorded_without_multiple_selection);
    RUN_TEST(test_press_on_a_field_selects_its_row_first_and_edits_in_the_selected_row);
#ifndef _WIN32
    RUN_TEST(test_pointer_click_on_a_cell_of_the_selected_row_edits_it);
#endif
    RUN_TEST(test_cells_of_a_selected_row_have_the_text_colour_of_the_selection_and_after_the_edit_the_look_of_their_row);
    RUN_TEST(test_selected_row_is_one_colour_at_the_left_edge_of_its_cells);
    RUN_TEST(test_return_on_a_selected_row_edits_it_and_return_commits);
    RUN_TEST(test_return_edits_the_first_editable_column);
    RUN_TEST(test_abort_editing_gives_up_the_edit);
    RUN_TEST(test_commands_of_a_cell_editor_go_to_the_delegate_first);
    RUN_TEST(test_return_in_a_table_without_editable_cells_does_not_edit);
    RUN_TEST(test_tab_and_shift_tab_move_between_the_cells_of_a_row);
    RUN_TEST(test_tab_skips_columns_which_cannot_be_edited);
    RUN_TEST(test_escape_undoes_the_edit);
}
