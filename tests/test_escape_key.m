/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What Escape does in a window, as in AppKit: with no button for it, the key goes along the responder chain as the
 * command cancelOperation:, and when nobody answers that, as the action cancel: (first responder and the views and
 * controllers above it, the window, its delegate, its window controller, the application). A program closes its
 * Preferences window with a - (void)cancel:(id)sender in the window controller.
 *  - the controller with cancel: (or cancelOperation:) is reached with any first responder: none, a custom view, a
 *    text field which is not being edited, a table, a button which accepts the focus;
 *  - a button whose key equivalent is Escape is pressed instead;
 *  - a text field (not a cell) being edited keeps its text, nothing ends, and the key goes on up the responder chain (the
 *    delegate of the field has the commands cancelOperation: and cancel: first: test_field_editing.m);
 *  - a plain window with no handler does nothing, it is not closed;
 *  - a custom view which handles keyDown: for Escape itself has it first.
 * Suite "escapekey" (--suite=escapekey).
 */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "gtk_test_helpers.h"
#import "test_harness.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"

static void pump(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
}

/* the window controller of a Preferences window: cancel: closes */
@interface EKController : NSWindowController
@property (nonatomic) int cancels;
@end
@implementation EKController
- (void)cancel:(id)sender { (void)sender; self.cancels++; [self.window close]; }
@end

/* a controller which has the command (cancelOperation:) and not the action */
@interface EKOperationController : NSWindowController
@property (nonatomic) int operations;
@end
@implementation EKOperationController
- (void)cancelOperation:(id)sender { (void)sender; self.operations++; [self.window close]; }
@end

/* a window delegate which has the action */
@interface EKDelegate : NSObject
@property (nonatomic) int cancels;
@end
@implementation EKDelegate
- (void)cancel:(id)sender { (void)sender; self.cancels++; }
@end

@interface EKView : NSView
@end
@implementation EKView
- (BOOL)acceptsFirstResponder { return YES; }
@end

/* a view which uses Escape itself */
@interface EKEscapeView : NSView
@property (nonatomic) int escapes;
@end
@implementation EKEscapeView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event {
    if ([event.characters isEqualToString:@"\033"]) { self.escapes++; return; }
    [super keyDown:event];
}
@end

@interface EKButton : NSButton
@end
@implementation EKButton
- (BOOL)acceptsFirstResponder { return YES; }
@end

@interface EKTarget : NSObject
@property (nonatomic) int actions;
- (void)act:(id)sender;
@end
@implementation EKTarget
- (void)act:(id)sender { (void)sender; self.actions++; }
@end

@interface EKRows : NSObject <NSTableViewDataSource>
@end
@implementation EKRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { (void)tableView; return 3; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    (void)tableView; (void)col; (void)row;
    return @"row";
}
/* (the column's cells can be edited: a data source which takes the value) */
- (void)tableView:(NSTableView *)tableView setObjectValue:(id)value forTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    (void)tableView; (void)value; (void)col; (void)row;
}
@end

typedef struct {
    __unsafe_unretained NSWindow *window;
    __unsafe_unretained EKView *view;
    __unsafe_unretained NSTextField *field;
    __unsafe_unretained NSTableView *table;
    __unsafe_unretained EKButton *button;
} EKFixture;

static NSMutableArray *g_keep;

static EKFixture fixture(NSWindowController *controller) {
    [NSApplication sharedApplication];
    g_keep = [NSMutableArray array];
    EKView *view = [[EKView alloc] initWithFrame:NSMakeRect(10, 200, 100, 60)];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(120, 200, 140, 24)];
    field.stringValue = @"old";
    EKRows *rows = [EKRows new];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 200, 90)];
    [table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"c"]];
    table.dataSource = rows;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(10, 90, 200, 90)];
    scroll.documentView = table;
    EKButton *button = [EKButton buttonWithTitle:@"Opt in" target:nil action:nil];
    button.frame = NSMakeRect(10, 40, 100, 30);
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 270)];
    for (NSView *v in @[ view, field, scroll, button ]) [root addSubview:v];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 270)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = root;
    if (controller) controller.window = window;
    [window makeKeyAndOrderFront:nil];
    pump(60);
    [g_keep addObjectsFromArray:@[ window, view, field, table, button, rows, scroll, root ]];
    if (controller) [g_keep addObject:controller];
    EKFixture f = { window, view, field, table, button };
    return f;
}

static void press_escape(NSWindow *window) {
    GtkWidget *w = [window _gtkWindowWidget];
    _cr_gtk_test_window_key(w, GDK_KEY_Escape, 9, 0);
    pump(30);
}

static void with_first_responder(EKFixture f, int which) {
    switch (which) {
    case 0: [f.window makeFirstResponder:nil]; break;
    case 1: [f.window makeFirstResponder:f.view]; break;
    case 2: [f.window makeFirstResponder:f.field]; break;
    case 3: [f.window makeFirstResponder:f.table]; break;
    case 4: [f.window makeFirstResponder:f.button]; break;
    }
    pump(30);
}

/* --- cancel: of the window controller --- */

static void test_cancel_of_the_controller_closes_with_any_first_responder(void) {
    for (int which = 0; which < 5; which++) {
        EKController *c = [EKController new];
        EKFixture f = fixture(c);
        with_first_responder(f, which);
        press_escape(f.window);
        ASSERT_EQ(c.cancels, 1);
        ASSERT_TRUE(!f.window.visible);
    }
}

static void test_cancel_operation_of_the_controller_closes_with_any_first_responder(void) {
    for (int which = 0; which < 5; which++) {
        EKOperationController *c = [EKOperationController new];
        EKFixture f = fixture(c);
        with_first_responder(f, which);
        press_escape(f.window);
        ASSERT_EQ(c.operations, 1);
        ASSERT_TRUE(!f.window.visible);
    }
}

static void test_cancel_of_the_window_delegate_is_reached(void) {
    EKDelegate *d = [EKDelegate new];
    EKFixture f = fixture(nil);
    f.window.delegate = d;
    [g_keep addObject:d];
    with_first_responder(f, 1);
    press_escape(f.window);
    ASSERT_EQ(d.cancels, 1);
    [f.window orderOut:nil];
}

/* --- the button --- */

static void test_the_button_with_escape_as_key_equivalent_is_pressed_first(void) {
    EKController *c = [EKController new];
    EKFixture f = fixture(c);
    EKTarget *t = [EKTarget new];
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:t action:@selector(act:)];
    cancel.keyEquivalent = @"\033";
    cancel.frame = NSMakeRect(120, 40, 100, 30);
    [f.window.contentView addSubview:cancel];
    [g_keep addObjectsFromArray:@[ t, cancel ]];
    pump(30);
    with_first_responder(f, 1);
    press_escape(f.window);
    pump(400); /* GTK 4 activates a button after a timeout of 250 ms (GTK 3: performClick: is synchronous) */
    ASSERT_EQ(t.actions, 1);
    ASSERT_EQ(c.cancels, 0);
    ASSERT_TRUE(f.window.visible);
    [f.window orderOut:nil];
}

/* --- editing --- */

static void test_escape_in_a_field_being_edited_keeps_the_text_and_goes_up_the_chain(void) {
    EKController *c = [EKController new];
    EKFixture f = fixture(c);
    with_first_responder(f, 2);
    _cr_gtk_editable_set_text([f.field _gtkWidget], "new text");
    pump(10);
    ASSERT_TRUE([f.field.stringValue isEqualToString:@"new text"]);
    press_escape(f.window);
    /* as measured on macOS, the text stays and nothing ends: the key goes on up the responder chain (to the controller) */
    ASSERT_TRUE([f.field.stringValue isEqualToString:@"new text"]);
    ASSERT_EQ(c.cancels, 1);
    ASSERT_TRUE(!f.window.visible);
}

/* A cell of a table being edited, in a window with a Cancel button (Escape as its key equivalent). As measured on
   macOS with real keys (N218, N227, N233): cancelOperation: is offered to the delegate (the table's, for the cells it
   makes) first. VIEW BASED table: when it is not handled it goes up the responder chain to the table, which gives up the
   edit and takes the focus: the button is not pressed by that Escape, the next one presses it. CELL BASED table (no
   views): the cell editor does not take it, the window presses the Cancel button on every Escape and the edit stays. */
/* The delegate of a table for the commands of its cell editors: records them, handles one (and does what the delegate
   of CocoaUI's Track Properties does for cancelOperation: when `aborts`) */
@interface EKCommandDelegate : NSObject <NSTableViewDelegate>
@property (nonatomic, copy) NSString *handles;
@property (nonatomic) BOOL aborts;
@property (nonatomic, strong) NSMutableArray<NSString *> *commands;
@property (nonatomic, weak) NSTableView *table;
@property (nonatomic) BOOL noMethod;  /* has no control:textView:doCommandBySelector: */
@property (nonatomic) BOOL viewBased; /* gives the table views (editable text fields whose delegate it is) */
@end
@implementation EKCommandDelegate
- (BOOL)respondsToSelector:(SEL)selector {
    if (!self.viewBased && sel_isEqual(selector, @selector(tableView:viewForTableColumn:row:))) return NO;
    if (self.noMethod && sel_isEqual(selector, @selector(control:textView:doCommandBySelector:))) return NO;
    return [super respondsToSelector:selector];
}
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    (void)tableView; (void)column; (void)row;
    NSTextField *field = [NSTextField textFieldWithString:@"row"];
    field.bordered = NO;
    field.drawsBackground = NO;
    field.editable = YES;
    field.delegate = (id<NSTextFieldDelegate>)self;
    return field;
}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (!self.commands) self.commands = [NSMutableArray array];
    [self.commands addObject:NSStringFromSelector(command)];
    if (!control || !textView) [self.commands addObject:@"missing argument"];
    if (![self.handles isEqualToString:NSStringFromSelector(command)]) return NO;
    if (self.aborts && sel_isEqual(command, @selector(cancelOperation:))) {
        [self.table abortEditing];
        [self.table.window makeFirstResponder:self.table];
    }
    return YES;
}
@end

/* mode 0: the delegate has no control:textView:doCommandBySelector: (a cell based table: no delegate); 1: the delegate
   handles cancelOperation: and gives up the edit; 2: it handles it and does nothing; 3: it answers NO. Two Escape keys. */
static void cell_escape_case(int mode, BOOL viewBased) {
    [NSApplication sharedApplication];
    g_keep = [NSMutableArray array];
    EKTarget *t = [EKTarget new];
    EKRows *rows = [EKRows new];
    EKCommandDelegate *commands = mode || viewBased ? [EKCommandDelegate new] : nil;
    commands.viewBased = viewBased;
    commands.noMethod = mode == 0;
    commands.handles = mode == 1 || mode == 2 ? @"cancelOperation:" : nil;
    commands.aborts = mode == 1;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 240)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 240)];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 40, 300, 190)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    column.width = 280;
    column.editable = YES;
    [table addTableColumn:column];
    table.dataSource = rows;
    table.delegate = commands;
    commands.table = table;
    [g_keep addObject:commands ?: (id)[NSNull null]];
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:t action:@selector(act:)];
    cancel.keyEquivalent = @"\033";
    cancel.frame = NSMakeRect(190, 5, 100, 30);
    [root addSubview:table];
    [root addSubview:cancel];
    window.contentView = root;
    [g_keep addObjectsFromArray:@[ window, root, table, cancel, t, rows ]];
    [window makeKeyAndOrderFront:nil];
    _cr_gtk_test_window_focus_change([window _gtkWindowWidget], TRUE); /* (no window manager: a synthetic focus) */
    pump(60);
    EKFixture f = { window, nil, nil, table, nil };
    if (viewBased) {
        [table reloadData];
        pump(60);
    }
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    [window makeFirstResponder:table];
    pump(60);
    [table editColumn:0 row:1 withEvent:nil select:YES];
    pump(30);
    /* (as in AppKit a table with views never knows the cell which is edited) */
    const NSInteger editedWhileEditing = viewBased ? -1 : 1;
    ASSERT_EQ(f.table.editedRow, editedWhileEditing);
    NSTextField *cell = (NSTextField *)f.window.firstResponder;
    ASSERT_TRUE([cell isKindOfClass:[NSTextField class]]);
    _cr_gtk_editable_set_text([cell _gtkWidget], "changed");
    pump(10);
    ASSERT_TRUE([cell.stringValue isEqualToString:@"changed"]);
    press_escape(f.window);
    pump(400); /* (GTK 4 activates a button after a timeout of 250 ms) */
    ASSERT_TRUE(f.window.visible);
    if (mode) {
        ASSERT_EQ((int)commands.commands.count, 1);
        ASSERT_STR_EQ([commands.commands[0] UTF8String], "cancelOperation:");
    }
    BOOL editGoesOn = !viewBased && mode != 1;
    if (mode == 2) {
        /* handled and nothing done: the edit goes on, the button has no part in it, on every Escape */
        ASSERT_EQ(t.actions, 0);
        ASSERT_EQ(f.table.editedRow, editedWhileEditing);
        ASSERT_TRUE(f.window.firstResponder == cell);
        ASSERT_TRUE([cell.stringValue isEqualToString:@"changed"]);
        press_escape(f.window);
        pump(400);
        ASSERT_EQ(t.actions, 0);
        ASSERT_EQ((int)commands.commands.count, 2);
        ASSERT_EQ(f.table.editedRow, editedWhileEditing);
        ASSERT_TRUE([cell.stringValue isEqualToString:@"changed"]);
        [f.window orderOut:nil];
        return;
    }
    if (editGoesOn) {
        /* CELL BASED table, the delegate does not handle it: the cell editor does not take the key, the window's
           Cancel button does, and the edit stays */
        ASSERT_EQ(t.actions, 1);
        ASSERT_EQ(f.table.editedRow, editedWhileEditing);
        ASSERT_TRUE(f.window.firstResponder == cell);
        ASSERT_TRUE([cell.stringValue isEqualToString:@"changed"]);
        press_escape(f.window);
        pump(400);
        ASSERT_EQ(t.actions, 2);
        ASSERT_EQ((int)commands.commands.count, mode ? 2 : 0);
        ASSERT_EQ(f.table.editedRow, editedWhileEditing);
        ASSERT_TRUE([cell.stringValue isEqualToString:@"changed"]);
        [f.window orderOut:nil];
        return;
    }
    /* the edit is given up (by the delegate, or by the table the key goes up to in a table with views): the button
       has no part in it, the next Escape presses it, the delegate is not asked again (no editor) */
    ASSERT_EQ(t.actions, 0);
    ASSERT_EQ(f.table.editedRow, -1);
    ASSERT_TRUE(f.window.firstResponder == f.table);
    ASSERT_TRUE([cell.stringValue isEqualToString:@"row"]);
    press_escape(f.window);
    pump(400);
    ASSERT_EQ(t.actions, 1);
    ASSERT_EQ((int)commands.commands.count, mode ? 1 : 0);
    [f.window orderOut:nil];
}

/* CELL BASED table */
static void test_cell_based_escape_without_a_delegate_method_presses_the_cancel_button_every_time(void) {
    cell_escape_case(0, NO);
}

static void test_cell_based_escape_handled_by_the_delegate_which_gives_up_the_edit(void) {
    cell_escape_case(1, NO);
}

static void test_cell_based_escape_handled_by_the_delegate_is_left_to_it_every_time(void) {
    cell_escape_case(2, NO);
}

static void test_cell_based_escape_not_handled_by_the_delegate_presses_the_cancel_button_every_time(void) {
    cell_escape_case(3, NO);
}

/* VIEW BASED table */
static void test_view_based_escape_without_a_delegate_method_goes_up_to_the_table(void) {
    cell_escape_case(0, YES);
}

static void test_view_based_escape_handled_by_the_delegate_which_gives_up_the_edit(void) {
    cell_escape_case(1, YES);
}

static void test_view_based_escape_handled_by_the_delegate_is_left_to_it_every_time(void) {
    cell_escape_case(2, YES);
}

static void test_view_based_escape_not_handled_by_the_delegate_goes_up_to_the_table(void) {
    cell_escape_case(3, YES);
}

/* A plain field being edited, the window with a Cancel button: cancelOperation: is offered to the field's delegate,
   which stops the key; without one the window's key equivalent gets it (measured on macOS) */
@interface EKFieldDelegate : NSObject <NSTextFieldDelegate>
@property (nonatomic) BOOL handles;
@property (nonatomic, strong) NSMutableArray<NSString *> *commands;
@end
@implementation EKFieldDelegate
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (!self.commands) self.commands = [NSMutableArray array];
    [self.commands addObject:NSStringFromSelector(command)];
    return self.handles;
}
@end

static void test_escape_in_a_field_is_offered_to_the_delegate_before_the_cancel_button(void) {
    for (int handles = 0; handles < 2; handles++) {
        EKFixture f = fixture(nil);
        EKTarget *t = [EKTarget new];
        EKFieldDelegate *d = [EKFieldDelegate new];
        d.handles = handles;
        f.field.delegate = d;
        NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:t action:@selector(act:)];
        cancel.keyEquivalent = @"\033";
        cancel.frame = NSMakeRect(120, 40, 100, 30);
        [f.window.contentView addSubview:cancel];
        [g_keep addObjectsFromArray:@[ t, d, cancel ]];
        pump(30);
        with_first_responder(f, 2);
        press_escape(f.window);
        pump(400);
        ASSERT_EQ((int)d.commands.count, 1);
        ASSERT_STR_EQ([d.commands[0] UTF8String], "cancelOperation:");
        ASSERT_EQ(t.actions, handles ? 0 : 1);
        [f.window orderOut:nil];
    }
}

/* --- nothing to do --- */

static void test_a_window_with_no_handler_is_not_closed(void) {
    for (int which = 0; which < 5; which++) {
        EKFixture f = fixture(nil);
        with_first_responder(f, which);
        press_escape(f.window);
        ASSERT_TRUE(f.window.visible);
        [f.window orderOut:nil];
    }
}

static void test_a_view_which_handles_escape_itself_has_it_first(void) {
    EKController *c = [EKController new];
    EKFixture f = fixture(c);
    EKEscapeView *v = [[EKEscapeView alloc] initWithFrame:NSMakeRect(220, 90, 60, 60)];
    [f.window.contentView addSubview:v];
    [g_keep addObject:v];
    pump(30);
    ASSERT_TRUE([f.window makeFirstResponder:v]);
    pump(30);
    press_escape(f.window);
    ASSERT_TRUE(v.escapes >= 1);
    ASSERT_EQ(c.cancels, 0);
    ASSERT_TRUE(f.window.visible);
    [f.window orderOut:nil];
}

/* A pane with the focus is replaced by another (Preferences): the window becomes the first responder and the GTK
   focus leaves the old pane, or GTK 4 delivers no key to the window any more */
static void test_replacing_the_content_view_does_not_leave_the_focus_in_the_old_one(void) {
    EKController *c = [EKController new];
    EKFixture f = fixture(c);
    ASSERT_TRUE([f.window makeFirstResponder:f.table]);
    pump(30);
    GtkWidget *top = [f.window _gtkWindowWidget];
    ASSERT_TRUE(_cr_gtk_focus(top) != NULL);
    NSView *other = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 270)];
    [g_keep addObject:other];
    f.window.contentView = nil;
    f.window.contentView = other;
    pump(30);
    ASSERT_TRUE(f.window.firstResponder == f.window);
    GtkWidget *focus = _cr_gtk_focus(top);
    ASSERT_TRUE(focus == NULL || gtk_widget_is_ancestor(focus, top));
    ASSERT_TRUE(focus == NULL || gtk_widget_get_mapped(focus));
    press_escape(f.window);
    ASSERT_EQ(c.cancels, 1);
}

static void test_removing_the_view_with_the_focus_gives_the_focus_up(void) {
    EKFixture f = fixture(nil);
    ASSERT_TRUE([f.window makeFirstResponder:f.view]);
    pump(30);
    [f.view removeFromSuperview];
    pump(30);
    ASSERT_TRUE(f.window.firstResponder == f.window);
    GtkWidget *focus = _cr_gtk_focus([f.window _gtkWindowWidget]);
    ASSERT_TRUE(focus == NULL || gtk_widget_get_mapped(focus));
    [f.window orderOut:nil];
}

/* --- one keyDown: per press (N198e) --- */

/* a view that counts the Escape key presses it gets and hands them on, as an unhandled key is */
@interface EKCountView : NSView
@property (nonatomic) int downs;
@end
@implementation EKCountView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event {
    if ([event.characters isEqualToString:@"\033"]) self.downs++;
    [super keyDown:event];
}
@end

static NSWindow *count_window(NSWindowController *controller, EKCountView **outView) {
    [NSApplication sharedApplication];
    EKCountView *view = [[EKCountView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = view;
    if (controller) controller.window = window;
    [window makeKeyAndOrderFront:nil];
    pump(60);
    [window makeFirstResponder:view];
    pump(10);
    g_keep = [NSMutableArray array];
    [g_keep addObjectsFromArray:@[ window, view ]];
    if (controller) [g_keep addObject:controller];
    *outView = view;
    return window;
}

/* AppKit calls keyDown: once for an Escape nobody handles */
static void test_unhandled_escape_reaches_key_down_once(void) {
    EKCountView *view = nil;
    NSWindow *window = count_window(nil, &view);
    press_escape(window);
    ASSERT_EQ(view.downs, 1);
    ASSERT_TRUE(window.visible); /* nobody has cancel: the window stays */
    [window orderOut:nil];
}

/* with cancel: above the view, the view gets keyDown: once (it hands the key on) and the controller cancels once */
static void test_escape_with_a_cancel_handler_reaches_key_down_once(void) {
    EKController *c = [EKController new];
    EKCountView *view = nil;
    NSWindow *window = count_window(c, &view);
    press_escape(window);
    ASSERT_EQ(view.downs, 1);
    ASSERT_EQ(c.cancels, 1);
    ASSERT_TRUE(!window.visible);
}

void run_escape_key_tests(void) {
    RUN_TEST(test_unhandled_escape_reaches_key_down_once);
    RUN_TEST(test_escape_with_a_cancel_handler_reaches_key_down_once);
    RUN_TEST(test_cancel_of_the_controller_closes_with_any_first_responder);
    RUN_TEST(test_cancel_operation_of_the_controller_closes_with_any_first_responder);
    RUN_TEST(test_cancel_of_the_window_delegate_is_reached);
    RUN_TEST(test_the_button_with_escape_as_key_equivalent_is_pressed_first);
    RUN_TEST(test_escape_in_a_field_being_edited_keeps_the_text_and_goes_up_the_chain);
    RUN_TEST(test_cell_based_escape_without_a_delegate_method_presses_the_cancel_button_every_time);
    RUN_TEST(test_cell_based_escape_handled_by_the_delegate_which_gives_up_the_edit);
    RUN_TEST(test_cell_based_escape_handled_by_the_delegate_is_left_to_it_every_time);
    RUN_TEST(test_cell_based_escape_not_handled_by_the_delegate_presses_the_cancel_button_every_time);
    RUN_TEST(test_view_based_escape_without_a_delegate_method_goes_up_to_the_table);
    RUN_TEST(test_view_based_escape_handled_by_the_delegate_which_gives_up_the_edit);
    RUN_TEST(test_view_based_escape_handled_by_the_delegate_is_left_to_it_every_time);
    RUN_TEST(test_view_based_escape_not_handled_by_the_delegate_goes_up_to_the_table);
    RUN_TEST(test_escape_in_a_field_is_offered_to_the_delegate_before_the_cancel_button);
    RUN_TEST(test_a_window_with_no_handler_is_not_closed);
    RUN_TEST(test_a_view_which_handles_escape_itself_has_it_first);
    RUN_TEST(test_replacing_the_content_view_does_not_leave_the_focus_in_the_old_one);
    RUN_TEST(test_removing_the_view_with_the_focus_gives_the_focus_up);
}
