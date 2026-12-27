/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Editing the cells of a table with real key presses (GTK): the keys go through the window and the entry which has the
 * focus, as with a keyboard. F2 and Return on a table with a selected row edit the first editable cell of the row, and Tab
 * goes to the next control, as Linux and Windows have it (on macOS Tab edits the cell). The rest is what macOS does,
 * measured with key events sent to NSApp:
 *  - Tab and Shift-Tab in a cell end the edit and edit the next and the previous editable cell of the same row; at the
 *    end of the row they end the edit and the table has the focus (no wrap to the next row);
 *  - every end of an edit tells the delegate of the table (the table is the control of its cells) with the movement:
 *    Tab 0x11, Shift-Tab 0x12, Return 0x10, anything else 0; also for a cell which was not changed, for which nothing
 *    goes to the data source;
 *  - the delegate may keep an edit which changed the text going (control:textShouldEndEditing:).
 * Suite "cellkeys" (--suite=cellkeys). The same on Windows: test_win32_cell_editing.m.
 */
#import <Cocoa/Cocoa.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#import "../ApeKitten/AppKit/_CRModernMenu.h"

static void pump(int iterations) {
    cr_test_pump_steps_until_quiet(iterations, 1000);
}

@interface CKRows : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@property (nonatomic, strong) NSMutableArray<NSMutableArray<NSString *> *> *cells;
@property (nonatomic, weak) NSTableView *table;
@property (nonatomic) BOOL vetoes;
@end
@implementation CKRows
- (instancetype)init {
    if ((self = [super init])) {
        _log = [NSMutableArray array];
        _cells = [NSMutableArray array];
        for (int r = 0; r < 3; r++) {
            [_cells addObject:[@[ [NSString stringWithFormat:@"a%d", r], [NSString stringWithFormat:@"b%d", r] ] mutableCopy]];
        }
    }
    return self;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { return 3; }
- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)r {
    return self.cells[(NSUInteger)r][[c.identifier isEqualToString:@"a"] ? 0 : 1];
}
- (void)tableView:(NSTableView *)t setObjectValue:(id)v forTableColumn:(NSTableColumn *)c row:(NSInteger)r {
    [self.log addObject:[NSString stringWithFormat:@"set %@", v]];
    self.cells[(NSUInteger)r][[c.identifier isEqualToString:@"a"] ? 0 : 1] = v;
}
- (void)controlTextDidEndEditing:(NSNotification *)n {
    [self.log addObject:[NSString stringWithFormat:@"end %@ %@", n.object == self.table ? @"table" : @"?",
                                                   n.userInfo[NSTextMovementUserInfoKey]]];
}
- (BOOL)control:(NSControl *)c textShouldEndEditing:(NSText *)e {
    [self.log addObject:@"should"];
    return !self.vetoes;
}
@end

typedef struct {
    __unsafe_unretained NSWindow *window;
    __unsafe_unretained NSTableView *table;
    __unsafe_unretained CKRows *rows;
} CKFixture;

static NSMutableArray *g_keep;

static CKFixture fixture(void) {
    [NSApplication sharedApplication];
    g_keep = [NSMutableArray array];
    CKRows *rows = [CKRows new];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 240)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 240)];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 40, 300, 190)];
    for (NSString *name in @[ @"a", @"b" ]) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:name];
        column.width = 140;
        column.editable = YES;
        [table addTableColumn:column];
    }
    table.dataSource = rows;
    table.delegate = rows;
    rows.table = table;
    [root addSubview:table];
    window.contentView = root;
    [g_keep addObjectsFromArray:@[ window, root, table, rows ]];
    [window makeKeyAndOrderFront:nil];
    _cr_gtk_test_window_focus_change([window _gtkWindowWidget], TRUE); /* (no window manager: a synthetic focus) */
    pump(60);
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    [window makeFirstResponder:table];
    pump(30);
    CKFixture f = { window, table, rows };
    return f;
}

static void press(CKFixture f, guint keyval, guint state) {
    BOOL tab = keyval == GDK_KEY_Tab || keyval == GDK_KEY_ISO_Left_Tab;
    _cr_gtk_test_window_key([f.window _gtkWindowWidget], keyval, tab ? 23 : keyval == GDK_KEY_Return ? 36 : 9, state);
    pump(40);
}

static NSTextField *editor(CKFixture f) {
    NSResponder *r = f.window.firstResponder;
    return [r isKindOfClass:[NSTextField class]] ? (NSTextField *)r : nil;
}

/* Return in an entry is its "activate" signal (a binding of the entry, which the test keys of the window do not reach on
   GTK 4) */
static void press_return(CKFixture f) {
    NSTextField *field = editor(f);
    ASSERT_TRUE(field != nil);
    g_signal_emit_by_name([field _gtkWidget], "activate");
    pump(40);
}

#define ASSERT_CK_LOG(f, expected) ASSERT_STR_EQ([[(f).rows.log componentsJoinedByString:@", "] UTF8String], expected)

@interface CKTarget : NSObject
@property (nonatomic) int actions;
@end
@implementation CKTarget
- (void)act:(id)sender { (void)sender; self.actions++; }
@end

#if CR_GTK == 3 /* (the test keys do not reach the focus chain of a GTK 4 window) */
static void test_tab_on_the_table_goes_to_the_next_control(void) {
    CKFixture f = fixture();
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 8, 120, 24)];
    [f.window.contentView addSubview:field];
    pump(30);
    press(f, GDK_KEY_Tab, 0);
    ASSERT_EQ(f.table.editedRow, -1);
    ASSERT_TRUE(f.window.firstResponder == field);
    press(f, GDK_KEY_ISO_Left_Tab, GDK_SHIFT_MASK);
    ASSERT_EQ(f.table.editedRow, -1);
    ASSERT_TRUE(f.window.firstResponder == f.table);
    [f.window orderOut:nil];
}
#endif

/* Return edits the cell also in a window with a default button, as in a plain GtkTreeView */
static void test_return_on_the_table_edits_and_does_not_press_the_default_button(void) {
    CKFixture f = fixture();
    CKTarget *target = [CKTarget new];
    NSButton *ok = [NSButton buttonWithTitle:@"OK" target:target action:@selector(act:)];
    ok.keyEquivalent = @"\r";
    ok.frame = NSMakeRect(200, 4, 80, 30);
    [f.window.contentView addSubview:ok];
    pump(30);
    press(f, GDK_KEY_Return, 0);
    ASSERT_EQ(target.actions, 0);
    ASSERT_EQ(f.table.editedRow, 1);
    ASSERT_EQ(f.table.editedColumn, 0);
    [f.window orderOut:nil];
}

/* An item of the menu with a bare F2 leaves the key to a table which can edit its selected row */
static void test_f2_edits_also_when_the_menu_has_the_key(void) {
    CKFixture f = fixture();
    CKTarget *target = [CKTarget new];
    NSMenu *saved = NSApp.mainMenu, *main = [[NSMenu alloc] initWithTitle:@"main"];
    NSMenuItem *top = [main addItemWithTitle:@"File" action:NULL keyEquivalent:@""];
    top.submenu = [[NSMenu alloc] initWithTitle:@"File"];
    unichar f2 = NSF2FunctionKey;
    NSMenuItem *item = [top.submenu addItemWithTitle:@"Something"
                                              action:@selector(act:)
                                       keyEquivalent:[NSString stringWithCharacters:&f2 length:1]];
    item.keyEquivalentModifierMask = 0;
    item.target = target;
    NSApp.mainMenu = main;
    [f.table deselectAll:nil];
    press(f, GDK_KEY_F2, 0);
    int withoutRow = target.actions;
    [f.table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    press(f, GDK_KEY_F2, 0);
    NSApp.mainMenu = saved;
    ASSERT_EQ(withoutRow, 1);
    ASSERT_EQ(target.actions, 1);
    ASSERT_EQ(f.table.editedRow, 1);
    ASSERT_EQ(f.table.editedColumn, 0);
    [f.window orderOut:nil];
}

static void test_f2_on_the_table_edits_the_selected_row_and_tab_does_not_wrap(void) {
    CKFixture f = fixture();
    /* (with a modifier it is another key) */
    press(f, GDK_KEY_F2, GDK_SHIFT_MASK);
    ASSERT_EQ(f.table.editedRow, -1);
    press(f, GDK_KEY_F2, 0);
    ASSERT_EQ(f.table.editedRow, 1);
    ASSERT_EQ(f.table.editedColumn, 0);
    ASSERT_TRUE(editor(f) != nil);
    /* Tab: the next cell of the row; again: the end of the row, the table has the focus and the row does not change */
    press(f, GDK_KEY_Tab, 0);
    ASSERT_EQ(f.table.editedRow, 1);
    ASSERT_EQ(f.table.editedColumn, 1);
    press(f, GDK_KEY_Tab, 0);
    ASSERT_EQ(f.table.editedRow, -1);
    ASSERT_TRUE(f.window.firstResponder == f.table);
    ASSERT_EQ(f.table.selectedRow, 1);
    ASSERT_CK_LOG(f, "end table 17, end table 17");
    /* Shift-Tab goes back, and stops at the first cell too */
    [f.rows.log removeAllObjects];
    [f.table editColumn:1 row:1 withEvent:nil select:YES];
    pump(30);
    press(f, GDK_KEY_ISO_Left_Tab, GDK_SHIFT_MASK);
    ASSERT_EQ(f.table.editedColumn, 0);
    press(f, GDK_KEY_ISO_Left_Tab, GDK_SHIFT_MASK);
    ASSERT_EQ(f.table.editedRow, -1);
    ASSERT_TRUE(f.window.firstResponder == f.table);
    ASSERT_EQ(f.table.selectedRow, 1);
    ASSERT_CK_LOG(f, "end table 18, end table 18");
    [f.window orderOut:nil];
}

static void test_return_and_escape_in_a_cell_with_the_keyboard(void) {
    CKFixture f = fixture();
    [f.table editColumn:0 row:1 withEvent:nil select:YES];
    pump(30);
    press_return(f);
    ASSERT_CK_LOG(f, "end table 16"); /* not changed: nothing set, the end is told all the same */
    ASSERT_TRUE(f.window.firstResponder == f.table);
    [f.rows.log removeAllObjects];
    [f.table editColumn:0 row:1 withEvent:nil select:YES];
    pump(30);
    _cr_gtk_editable_set_text([editor(f) _gtkWidget], "typed");
    pump(10);
    press_return(f);
    ASSERT_CK_LOG(f, "should, end table 16, set typed");
    /* Escape: no end, no value */
    [f.rows.log removeAllObjects];
    [f.table editColumn:0 row:1 withEvent:nil select:YES];
    pump(30);
    _cr_gtk_editable_set_text([editor(f) _gtkWidget], "thrown away");
    pump(10);
    press(f, GDK_KEY_Escape, 0);
    ASSERT_CK_LOG(f, "");
    ASSERT_EQ(f.table.editedRow, -1);
    [f.window orderOut:nil];
}

static void test_the_delegate_keeps_a_changed_edit_going_with_tab_and_return(void) {
    CKFixture f = fixture();
    [f.table editColumn:0 row:1 withEvent:nil select:YES];
    pump(30);
    f.rows.vetoes = YES;
    _cr_gtk_editable_set_text([editor(f) _gtkWidget], "typed");
    pump(10);
    press(f, GDK_KEY_Tab, 0);
    press_return(f);
    ASSERT_EQ(f.table.editedRow, 1);
    ASSERT_EQ(f.table.editedColumn, 0);
    ASSERT_TRUE(editor(f) != nil);
    ASSERT_CK_LOG(f, "should, should");
    f.rows.vetoes = NO;
    [f.rows.log removeAllObjects];
    press_return(f);
    ASSERT_CK_LOG(f, "should, end table 16, set typed");
    ASSERT_EQ(f.table.editedRow, -1);
    [f.window orderOut:nil];
}

#if CR_GTK == 3
/* The ways to GTK's picker of emoji: the command of our own menu, the keys which GTK has for it, the menu of GTK */
typedef enum { ByCommand, ByPeriod, BySemicolon, ByMenuOfGtk } Way;

static void choose_in_menu_of_gtk(GtkWidget *text, const char *title) {
    _CRModernMenuResetForTests(0);
    gboolean handled = FALSE;
    g_signal_emit_by_name(text, "popup-menu", &handled);
    pump(60);
    GtkWidget *menu = NULL, *item = NULL;
    GList *tops = _cr_gtk_toplevels();
    for (GList *l = tops; l && !menu; l = l->next) {
        GtkWidget *child = gtk_widget_get_mapped(l->data) ? gtk_bin_get_child(GTK_BIN(l->data)) : NULL;
        if (child && GTK_IS_MENU(child)) menu = child;
    }
    _cr_gtk_toplevels_free(tops);
    _CRModernMenuResetForTests(-1);
    ASSERT_TRUE(menu != NULL);
    GList *items = gtk_container_get_children(GTK_CONTAINER(menu));
    for (GList *l = items; l; l = l->next) {
        const char *label = gtk_menu_item_get_label(l->data);
        if (label && strcmp(label, title) == 0) item = l->data;
    }
    g_list_free(items);
    ASSERT_TRUE(item != NULL);
    gtk_menu_shell_activate_item(GTK_MENU_SHELL(menu), item, TRUE);
}

/* The picker for a text: it has the focus of the window while it is open */
static GtkWidget *open_picker(NSWindow *window, NSView *view, Way way) {
    if (way == ByCommand) {
        _crb_edit_perform([view _gtkWidget], @selector(_insertEmoji:));
    } else if (way == ByMenuOfGtk) {
        choose_in_menu_of_gtk([view _gtkWidget], "Insert _Emoji");
    } else {
        _cr_gtk_test_window_key([window _gtkWindowWidget], way == ByPeriod ? GDK_KEY_period : GDK_KEY_semicolon, 0,
                                GDK_CONTROL_MASK);
    }
    pump(60);
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW([window _gtkWindowWidget]));
    GtkWidget *picker = focus ? gtk_widget_get_ancestor(focus, GTK_TYPE_POPOVER) : NULL;
    return picker && gtk_popover_get_relative_to(GTK_POPOVER(picker)) == [view _gtkWidget] ? picker : NULL;
}

/* A click on one of them closes it first */
static void pick(GtkWidget *picker, const char *emoji) {
    gtk_popover_popdown(GTK_POPOVER(picker));
    if (emoji) g_signal_emit_by_name(picker, "emoji-picked", emoji);
    pump(400);
}

/* The edit goes on while the picker is open, so the emoji comes to the caret, in the place of what is selected */
static void check_field(Way way) {
    CKFixture f = fixture();
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 8, 120, 24)];
    field.stringValue = @"some words";
    field.delegate = (id)f.rows;
    [f.window.contentView addSubview:field];
    pump(30);
    [f.window makeFirstResponder:field];
    GtkEditable *entry = GTK_EDITABLE([field _gtkWidget]);
    gtk_editable_set_position(entry, 4);
    GtkWidget *picker = open_picker(f.window, field, way);
    ASSERT_TRUE(picker != NULL);
    ASSERT_TRUE(f.window.firstResponder == field);
    pick(picker, "\U0001F600");
    ASSERT_STR_EQ(field.stringValue.UTF8String, "some\U0001F600 words");
    ASSERT_TRUE(gtk_widget_has_focus(GTK_WIDGET(entry)));
    ASSERT_EQ(gtk_editable_get_position(entry), 5);
    ASSERT_TRUE(!gtk_editable_get_selection_bounds(entry, NULL, NULL));
    gtk_editable_select_region(entry, 0, 5);
    picker = open_picker(f.window, field, way);
    ASSERT_TRUE(picker != NULL);
    pick(picker, "\U0001F600");
    ASSERT_STR_EQ(field.stringValue.UTF8String, "\U0001F600 words");
    ASSERT_CK_LOG(f, "");
    /* closed without a choice; then the focus leaves the field as ever */
    picker = open_picker(f.window, field, way);
    ASSERT_TRUE(picker != NULL);
    pick(picker, NULL);
    ASSERT_TRUE(f.window.firstResponder == field);
    [f.window makeFirstResponder:f.table];
    pump(30);
    ASSERT_TRUE(f.window.firstResponder == f.table);
    ASSERT_CK_LOG(f, "should, end ? 0");
    [f.window orderOut:nil];
}

static void check_cell(Way way) {
    CKFixture f = fixture();
    [f.table editColumn:0 row:1 withEvent:nil select:YES];
    pump(30);
    NSTextField *cell = editor(f);
    ASSERT_TRUE(cell != nil);
    gtk_editable_set_position(GTK_EDITABLE([cell _gtkWidget]), -1);
    GtkWidget *picker = open_picker(f.window, cell, way);
    ASSERT_TRUE(picker != NULL);
    ASSERT_EQ(f.table.editedRow, 1);
    pick(picker, "\U0001F600");
    ASSERT_EQ(f.table.editedRow, 1);
    ASSERT_TRUE(editor(f) == cell);
    press_return(f);
    ASSERT_CK_LOG(f, "should, end table 16, set a1\U0001F600");
    [f.window orderOut:nil];
}

static void check_text_view(Way way) {
    CKFixture f = fixture();
    NSTextView *text = [[NSTextView alloc] initWithFrame:NSMakeRect(10, 4, 200, 34)];
    text.string = @"some words";
    [f.window.contentView addSubview:text];
    pump(30);
    [f.window makeFirstResponder:text];
    text.selectedRange = NSMakeRange(4, 0);
    GtkWidget *picker = open_picker(f.window, text, way);
    ASSERT_TRUE(picker != NULL);
    ASSERT_TRUE(f.window.firstResponder == text);
    pick(picker, "\U0001F600");
    ASSERT_STR_EQ(text.string.UTF8String, "some\U0001F600 words");
    ASSERT_TRUE(f.window.firstResponder == text);
    ASSERT_TRUE(gtk_widget_has_focus([text _gtkWidget]));
    [f.window orderOut:nil];
}

static void test_picked_emoji_goes_to_the_caret_of_a_field(void) { check_field(ByCommand); }
static void test_picked_emoji_goes_into_the_edited_cell(void) { check_cell(ByCommand); }
static void test_picked_emoji_goes_to_the_caret_of_a_text_view(void) { check_text_view(ByCommand); }
static void test_emoji_picked_after_control_period_in_a_field(void) { check_field(ByPeriod); }
static void test_emoji_picked_after_control_period_in_a_cell(void) { check_cell(ByPeriod); }
static void test_emoji_picked_after_control_period_in_a_text_view(void) { check_text_view(ByPeriod); }
static void test_emoji_picked_after_control_semicolon_in_a_field(void) { check_field(BySemicolon); }
static void test_emoji_picked_after_control_semicolon_in_a_cell(void) { check_cell(BySemicolon); }
static void test_emoji_picked_from_the_menu_of_gtk_in_a_field(void) { check_field(ByMenuOfGtk); }
static void test_emoji_picked_from_the_menu_of_gtk_in_a_cell(void) { check_cell(ByMenuOfGtk); }
static void test_emoji_picked_from_the_menu_of_gtk_in_a_text_view(void) { check_text_view(ByMenuOfGtk); }
#endif

void run_cell_keys_tests(void) {
#if CR_GTK == 3
    RUN_TEST(test_picked_emoji_goes_to_the_caret_of_a_field);
    RUN_TEST(test_picked_emoji_goes_into_the_edited_cell);
    RUN_TEST(test_picked_emoji_goes_to_the_caret_of_a_text_view);
    RUN_TEST(test_emoji_picked_after_control_period_in_a_field);
    RUN_TEST(test_emoji_picked_after_control_period_in_a_cell);
    RUN_TEST(test_emoji_picked_after_control_period_in_a_text_view);
    RUN_TEST(test_emoji_picked_after_control_semicolon_in_a_field);
    RUN_TEST(test_emoji_picked_after_control_semicolon_in_a_cell);
    RUN_TEST(test_emoji_picked_from_the_menu_of_gtk_in_a_field);
    RUN_TEST(test_emoji_picked_from_the_menu_of_gtk_in_a_cell);
    RUN_TEST(test_emoji_picked_from_the_menu_of_gtk_in_a_text_view);
    RUN_TEST(test_tab_on_the_table_goes_to_the_next_control);
#endif
    RUN_TEST(test_return_on_the_table_edits_and_does_not_press_the_default_button);
    RUN_TEST(test_f2_edits_also_when_the_menu_has_the_key);
    RUN_TEST(test_f2_on_the_table_edits_the_selected_row_and_tab_does_not_wrap);
    RUN_TEST(test_return_and_escape_in_a_cell_with_the_keyboard);
    RUN_TEST(test_the_delegate_keeps_a_changed_edit_going_with_tab_and_return);
}
