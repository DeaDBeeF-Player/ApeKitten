/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Keys in a table with editable cells: Return (and keypad Enter) on a selected row edits its first editable cell, as
 * the table's keyDown: does in AppKit, before the window's default button gets the key; Return in the editor commits
 * it and the table keeps the focus (the default button is not pressed); a table with no editable cell leaves Return to
 * the default button; Tab and Shift-Tab in the editor commit it and edit the next and the previous editable cell (of the
 * row, then of the next row); Escape cancels. Suite "tablekeys" (--suite=tablekeys).
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

/* A table of three rows of two columns, which writes down what it is given; also the target of the default button */
@interface KeysTable : NSObject <NSTableViewDataSource>
@property (nonatomic, strong) NSMutableArray<NSMutableArray<NSString *> *> *cells;
@property (nonatomic, assign) int sets, ok;
@property (nonatomic, strong) NSString *lastSet;
@end

@implementation KeysTable
- (instancetype)init {
    if ((self = [super init])) {
        _cells = [@[ [@[ @"a0", @"b0" ] mutableCopy], [@[ @"a1", @"b1" ] mutableCopy], [@[ @"a2", @"b2" ] mutableCopy] ] mutableCopy];
    }
    return self;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { (void)tableView; return 3; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    (void)tableView;
    return self.cells[(NSUInteger)row][[col.identifier isEqualToString:@"a"] ? 0 : 1];
}
- (void)tableView:(NSTableView *)tableView setObjectValue:(id)object forTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    (void)tableView;
    self.sets++;
    self.lastSet = object;
    self.cells[(NSUInteger)row][[col.identifier isEqualToString:@"a"] ? 0 : 1] = object;
}
- (void)ok:(id)sender { (void)sender; self.ok++; }
@end

typedef struct {
    NSWindow *window;
    KeysTable *ds;
    NSTableView *table;
    GtkWidget *list, *win;
} Keys;

/* editableA, editableB: which columns can be edited */
static Keys keys_fixture(BOOL editableA, BOOL editableB) {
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
    NSTableColumn *b = [[NSTableColumn alloc] initWithIdentifier:@"b"];
    b.editable = editableB;
    [k.table addTableColumn:a];
    [k.table addTableColumn:b];
    k.table.dataSource = k.ds;
    NSButton *ok = [NSButton buttonWithTitle:@"OK" target:k.ds action:@selector(ok:)];
    ok.keyEquivalent = @"\r";
    ok.frame = NSMakeRect(10, 5, 80, 30);
    [content addSubview:k.table];
    [content addSubview:ok];
    k.window.contentView = content;
    [k.window makeKeyAndOrderFront:nil];
    pump(20);
    k.list = _cr_gtk_test_find([k.table _gtkWidget], _CR_TEST_LIST_BOX);
    k.win = [k.window _gtkWindowWidget];
    return k;
}

static void collect_entries(GtkWidget *w, GPtrArray *out) {
    if (GTK_IS_ENTRY(w)) { g_ptr_array_add(out, w); return; }
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) collect_entries(c, out);
}

/* The entry of a cell: row, column */
static GtkWidget *cell_entry(Keys k, int row, int col) {
    GPtrArray *a = g_ptr_array_new();
    collect_entries(_cr_gtk_test_list_row(k.list, row), a);
    GtkWidget *e = (guint)col < a->len ? g_ptr_array_index(a, col) : NULL;
    g_ptr_array_free(a, TRUE);
    return e;
}

/* The key goes to the window as a key press does: on GTK 3 through the real event path, on GTK 4 through the capture
   controllers of the window and of the focus widget and its ancestors */
static void press(Keys k, guint keyval, guint keycode, guint state) {
#if CR_GTK == 3
    _cr_gtk_test_window_key(k.win, keyval, keycode, state);
#else
    _CRGtkTestKeyPress kp = { keyval, keycode, FALSE, state };
    _cr_gtk_test_foreach_controller(k.win, _cr_gtk_test_key_press_cb, &kp);
    if (!kp.result) {
        GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(k.win));
        GPtrArray *chain = g_ptr_array_new();
        for (GtkWidget *p = focus; p && p != k.win; p = gtk_widget_get_parent(p)) g_ptr_array_insert(chain, 0, p);
        for (guint i = 0; i < chain->len && !kp.result; i++) {
            _cr_gtk_test_foreach_controller(g_ptr_array_index(chain, i), _cr_gtk_test_key_press_cb, &kp);
        }
        g_ptr_array_free(chain, TRUE);
    }
#endif
    pump(150); /* long enough for a default button which would be pressed (see wait_for_ok) */
}

/* the default button is pressed a little later (the button is shown pressed first) */
static void wait_for_ok(Keys k) {
    for (int i = 0; i < 400 && k.ds.ok == 0; i++) pump(1);
}

static void select_row(Keys k, int row) {
    _cr_gtk_test_list_select(k.list, row);
    /* the focus is on the row, as a click on it puts it there */
    gtk_widget_grab_focus(_cr_gtk_test_list_row(k.list, row));
    pump(10);
}

static BOOL editing(GtkWidget *e) { return e && _cr_gtk_test_editable(e); }

static void test_return_on_a_selected_row_edits_it_and_return_commits(void) {
    [NSApplication sharedApplication];
    Keys k = keys_fixture(YES, YES);
    GtkWidget *a1 = cell_entry(k, 1, 0), *b1 = cell_entry(k, 1, 1);
    ASSERT_TRUE(a1 && b1);
    select_row(k, 1);

    /* Return edits the first cell of the selected row, the default button does not get it */
    press(k, GDK_KEY_Return, 36, 0);
    ASSERT_TRUE(editing(a1));
    ASSERT_TRUE(!editing(b1));
    ASSERT_TRUE(_cr_gtk_focus_within(a1));
    ASSERT_EQ(k.ds.ok, 0);

    /* typing and Return commit; the table has the focus again and the window stays */
    _cr_gtk_test_type_text(a1, "!");
    ASSERT_EQ(k.ds.sets, 0);
    _cr_gtk_test_activate(a1);
    pump(10);
    ASSERT_EQ(k.ds.sets, 1);
    ASSERT_STR_EQ([k.ds.cells[1][0] UTF8String], "a1!");
    ASSERT_TRUE(!editing(a1));
    ASSERT_EQ(k.ds.ok, 0);
    ASSERT_TRUE(gtk_widget_is_visible(k.win));
    ASSERT_TRUE(gtk_list_box_row_is_selected(GTK_LIST_BOX_ROW(_cr_gtk_test_list_row(k.list, 1))));
    ASSERT_TRUE(gtk_widget_is_focus(_cr_gtk_test_list_row(k.list, 1)) || gtk_widget_is_focus(k.list));

    /* the next Return edits again (still not the default button) */
    press(k, GDK_KEY_Return, 36, 0);
    ASSERT_TRUE(editing(a1));
    ASSERT_EQ(k.ds.ok, 0);
    /* the text did not change: Return ends the edit as AppKit does (the data source is asked, and its own setter
       compares), the default button does not fire */
    _cr_gtk_test_activate(a1);
    pump(10);
    ASSERT_TRUE(!editing(a1));
    ASSERT_EQ(k.ds.ok, 0);
    [k.window orderOut:nil];
}

static void test_keypad_enter_edits_the_selected_row(void) {
    [NSApplication sharedApplication];
    Keys k = keys_fixture(YES, YES);
    GtkWidget *a2 = cell_entry(k, 2, 0);
    select_row(k, 2);
    press(k, GDK_KEY_KP_Enter, 104, 0);
    ASSERT_TRUE(editing(a2));
    ASSERT_EQ(k.ds.ok, 0);
    press(k, GDK_KEY_Escape, 9, 0);
    ASSERT_TRUE(!editing(a2));
    [k.window orderOut:nil];
}

static void test_return_edits_the_first_editable_column(void) {
    [NSApplication sharedApplication];
    Keys k = keys_fixture(NO, YES);
    GtkWidget *b0 = cell_entry(k, 0, 0); /* the cell of a column which cannot be edited is no entry: b is the first */
    ASSERT_TRUE(b0 != NULL);
    select_row(k, 0);
    press(k, GDK_KEY_Return, 36, 0);
    ASSERT_TRUE(editing(b0));
    ASSERT_EQ(k.ds.ok, 0);
    [k.window orderOut:nil];
}

static void test_return_in_a_table_without_editable_cells_presses_the_default_button(void) {
    [NSApplication sharedApplication];
    Keys k = keys_fixture(NO, NO);
    select_row(k, 1);
    press(k, GDK_KEY_Return, 36, 0);
    wait_for_ok(k);
    ASSERT_EQ(k.ds.ok, 1);
    ASSERT_TRUE(!editing(cell_entry(k, 1, 0)));
    [k.window orderOut:nil];
}

static void test_return_with_no_selected_row_presses_the_default_button(void) {
    [NSApplication sharedApplication];
    Keys k = keys_fixture(YES, YES);
    gtk_list_box_unselect_all(GTK_LIST_BOX(k.list));
    gtk_widget_grab_focus(_cr_gtk_test_list_row(k.list, 0));
    pump(10);
    press(k, GDK_KEY_Return, 36, 0);
    wait_for_ok(k);
    ASSERT_EQ(k.ds.ok, 1);
    [k.window orderOut:nil];
}

static void test_tab_and_shift_tab_move_between_cells(void) {
    [NSApplication sharedApplication];
    Keys k = keys_fixture(YES, YES);
    GtkWidget *a0 = cell_entry(k, 0, 0), *b0 = cell_entry(k, 0, 1), *a1 = cell_entry(k, 1, 0);
    select_row(k, 0);
    press(k, GDK_KEY_Return, 36, 0);
    ASSERT_TRUE(editing(a0));

    /* Tab commits the cell and edits the next of the row */
    _cr_gtk_test_type_text(a0, "x");
    press(k, GDK_KEY_Tab, 23, 0);
    ASSERT_EQ(k.ds.sets, 1);
    ASSERT_STR_EQ([k.ds.cells[0][0] UTF8String], "a0x");
    ASSERT_TRUE(!editing(a0));
    ASSERT_TRUE(editing(b0));
    ASSERT_TRUE(_cr_gtk_focus_within(b0));

    /* Tab at the end of the row goes to the first cell of the next row, which is selected */
    press(k, GDK_KEY_Tab, 23, 0);
    ASSERT_TRUE(!editing(b0));
    ASSERT_TRUE(editing(a1));
    ASSERT_TRUE(gtk_list_box_row_is_selected(GTK_LIST_BOX_ROW(_cr_gtk_test_list_row(k.list, 1))));
    ASSERT_TRUE(!gtk_list_box_row_is_selected(GTK_LIST_BOX_ROW(_cr_gtk_test_list_row(k.list, 0)))); /* the only one */
    ASSERT_EQ(k.ds.ok, 0);

    /* Shift-Tab goes back */
    press(k, GDK_KEY_ISO_Left_Tab, 23, GDK_SHIFT_MASK);
    ASSERT_TRUE(!editing(a1));
    ASSERT_TRUE(editing(b0));
    ASSERT_TRUE(gtk_list_box_row_is_selected(GTK_LIST_BOX_ROW(_cr_gtk_test_list_row(k.list, 0))));
    press(k, GDK_KEY_ISO_Left_Tab, 23, GDK_SHIFT_MASK);
    ASSERT_TRUE(editing(a0));
    ASSERT_TRUE(!editing(b0));

    /* Escape cancels what was typed */
    _cr_gtk_test_type_text(a0, "?");
    int sets = k.ds.sets;
    press(k, GDK_KEY_Escape, 9, 0);
    ASSERT_TRUE(!editing(a0));
    ASSERT_EQ(k.ds.sets, sets);
    ASSERT_STR_EQ(_cr_gtk_editable_get_text(a0), "a0x");
    ASSERT_EQ(k.ds.ok, 0);
    [k.window orderOut:nil];
}

static void test_tab_skips_columns_which_cannot_be_edited(void) {
    [NSApplication sharedApplication];
    Keys k = keys_fixture(NO, YES);
    GtkWidget *b0 = cell_entry(k, 0, 0), *b1 = cell_entry(k, 1, 0); /* only column b has entries */
    select_row(k, 0);
    press(k, GDK_KEY_Return, 36, 0);
    ASSERT_TRUE(editing(b0));
    press(k, GDK_KEY_Tab, 23, 0);
    ASSERT_TRUE(!editing(b0));
    ASSERT_TRUE(editing(b1));
    press(k, GDK_KEY_ISO_Left_Tab, 23, GDK_SHIFT_MASK);
    ASSERT_TRUE(editing(b0));
    /* Shift-Tab before the first cell commits it and goes no further */
    press(k, GDK_KEY_ISO_Left_Tab, 23, GDK_SHIFT_MASK);
    ASSERT_TRUE(!editing(b0));
    ASSERT_EQ(k.ds.ok, 0);
    [k.window orderOut:nil];
}

void run_table_keys_tests(void) {
    RUN_TEST(test_return_on_a_selected_row_edits_it_and_return_commits);
    RUN_TEST(test_keypad_enter_edits_the_selected_row);
    RUN_TEST(test_return_edits_the_first_editable_column);
    RUN_TEST(test_return_in_a_table_without_editable_cells_presses_the_default_button);
    RUN_TEST(test_return_with_no_selected_row_presses_the_default_button);
    RUN_TEST(test_tab_and_shift_tab_move_between_cells);
    RUN_TEST(test_tab_skips_columns_which_cannot_be_edited);
}
