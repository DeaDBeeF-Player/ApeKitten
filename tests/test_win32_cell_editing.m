/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Editing in the cells of a table on Windows, operated with messages posted to the windows: how it starts, what ends it
 * and what the program hears, as measured on macOS. Also what goes with it: the selection of a field which gets the
 * focus, and the height of a field.
 */
#ifdef _WIN32

#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "../ApeKitten/AppKit/backend/_crb_layout.h"
#import "test_harness.h"
#import <objc/runtime.h>

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

static void pump(void) {
    _CRPlatformPumpMainLoop(50);
}

/* --- The program: a table of three columns, the last one not editable --- */

@interface CRCellOwner : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate> {
@public
    BOOL viewBased;
    BOOL logCommands;       /* the commands of the field editor which the delegate is offered go to the log */
    BOOL logShouldBegin;    /* control:textShouldBeginEditing: of a plain field goes to the log ("shouldBegin <editor text>") */
    BOOL beginVeto;         /* ... and says no */
    BOOL endVeto;           /* control:textShouldEndEditing: of a plain field says no */
    BOOL logChanges;        /* controlTextDidChange: goes to the log ("change '<text>'") */
    NSString *handles;      /* the command the delegate handles (and tells so), nil: none */
    BOOL abortsOnCancel;    /* what a delegate which handles cancelOperation: for a table does: gives up the edit */
    BOOL noCommandMethod;   /* the delegate has no control:textView:doCommandBySelector: at all */
    NSMutableArray<NSString *> *log;
    NSMutableArray<NSMutableArray<NSString *> *> *values;
    NSTableView *table;
}
@end

@implementation CRCellOwner

- (instancetype)init {
    self = [super init];
    log = [NSMutableArray array];
    values = [NSMutableArray array];
    for (int r = 0; r < 3; r++) {
        NSMutableArray<NSString *> *row = [NSMutableArray array];
        for (NSString *column in @[ @"a", @"b", @"c" ]) [row addObject:[NSString stringWithFormat:@"%@%d", column, r]];
        [values addObject:row];
    }
    return self;
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return (NSInteger)values.count;
}

- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return values[(NSUInteger)row][(NSUInteger)column.identifier.intValue];
}

- (void)tableView:(NSTableView *)tableView setObjectValue:(id)value forTableColumn:(NSTableColumn *)column
              row:(NSInteger)row {
    [log addObject:[NSString stringWithFormat:@"set %@ %d %d", value, (int)row, column.identifier.intValue]];
    values[(NSUInteger)row][(NSUInteger)column.identifier.intValue] = value;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSTextField *field = [NSTextField textFieldWithString:values[(NSUInteger)row][(NSUInteger)column.identifier.intValue]];
    field.bordered = NO;
    field.drawsBackground = NO;
    field.editable = column.identifier.intValue != 2;
    field.target = self;
    field.action = @selector(edited:);
    field.delegate = self;
    return field;
}

- (BOOL)respondsToSelector:(SEL)selector {
    if (noCommandMethod && sel_isEqual(selector, @selector(control:textView:doCommandBySelector:))) return NO;
    if (viewBased && sel_isEqual(selector, @selector(tableView:setObjectValue:forTableColumn:row:))) return NO;
    if (!viewBased && sel_isEqual(selector, @selector(tableView:viewForTableColumn:row:))) return NO;
    return [super respondsToSelector:selector];
}

- (void)edited:(NSTextField *)field {
    [log addObject:[NSString stringWithFormat:@"action %@", field.stringValue]];
}

- (void)controlTextDidBeginEditing:(NSNotification *)note {
    [log addObject:@"begin"];
}

- (void)controlTextDidEndEditing:(NSNotification *)note {
    /* (in a table without views the table is the control of its cells, as in AppKit) */
    if (note.object == table) {
        [log addObject:[NSString stringWithFormat:@"end table %@", note.userInfo[NSTextMovementUserInfoKey]]];
        return;
    }
    NSString *name = [note.object identifier];
    if (name) { /* a plain field (see make_fields) */
        [log addObject:[NSString stringWithFormat:@"end %@ %@", name, note.userInfo[NSTextMovementUserInfoKey]]];
        return;
    }
    [log addObject:[NSString stringWithFormat:@"end %@", [note.object stringValue]]];
}

- (void)plainAction:(NSTextField *)field {
    [log addObject:[NSString stringWithFormat:@"action %@", field.identifier]];
}

- (BOOL)control:(NSControl *)control textShouldBeginEditing:(NSText *)editor {
    if (control.identifier && logShouldBegin) [log addObject:[NSString stringWithFormat:@"shouldBegin %@", editor.string]];
    return !(control.identifier && beginVeto);
}

/* (only a plain field is logged: the cells of the tests do not have an identifier) */
- (BOOL)control:(NSControl *)control textShouldEndEditing:(NSText *)editor {
    if (control.identifier) [log addObject:@"should"];
    return !(control.identifier && endVeto);
}

- (void)controlTextDidChange:(NSNotification *)note {
    if (logChanges) [log addObject:[NSString stringWithFormat:@"change '%@'", [note.object stringValue]]];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (!logCommands) return NO;
    [log addObject:[NSString stringWithFormat:@"cmd %@", NSStringFromSelector(command)]];
    if (![handles isEqualToString:NSStringFromSelector(command)]) return NO;
    if (abortsOnCancel && sel_isEqual(command, @selector(cancelOperation:))) {
        [table abortEditing];
        [table.window makeFirstResponder:table];
    }
    return YES;
}

- (void)doubleClicked:(id)sender {
    [log addObject:@"double"];
}

- (void)pressed:(id)sender {
    [log addObject:@"button"];
}

@end

/* A field which hears that it got the focus, as one which records the next key pressed does */
@interface CRFocusedField : NSTextField {
@public
    int focused;
}
@end

@implementation CRFocusedField
- (BOOL)becomeFirstResponder {
    focused++;
    return [super becomeFirstResponder];
}
@end

@interface CRFocusedFieldOwner : CRCellOwner
@end

@implementation CRFocusedFieldOwner
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    CRFocusedField *field = [[CRFocusedField alloc] initWithFrame:NSMakeRect(0, 0, 80, 16)];
    field.stringValue = values[(NSUInteger)row][(NSUInteger)column.identifier.intValue];
    field.bordered = NO;
    field.drawsBackground = NO;
    field.editable = YES;
    NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 80, 18)];
    [cell addSubview:field];
    cell.textField = field;
    return cell;
}
@end

/* --- Helpers --- */

static _CRWin32View *peer_of(NSView *view) {
    return _cr_win32_view([view _peer]);
}

static HWND native_of(NSView *view) {
    return peer_of(view)->hwnd;
}

typedef struct {
    NSWindow *window;
    NSTableView *table;
    CRCellOwner *owner;
    HWND hwnd;
} Fixture;

static Fixture make_owned(BOOL viewBased, Class ownerClass) {
    Fixture f;
    f.owner = [[ownerClass alloc] init];
    f.owner->viewBased = viewBased;
    f.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 360, 200) styleMask:NSWindowStyleMaskTitled
                                             backing:NSBackingStoreBuffered defer:NO];
    f.table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 360, 160)];
    for (int i = 0; i < 3; i++) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:[NSString stringWithFormat:@"%d", i]];
        column.width = 100;
        column.editable = i != 2;
        [f.table addTableColumn:column];
    }
    f.table.dataSource = f.owner;
    f.table.delegate = f.owner;
    f.table.target = f.owner;
    f.table.doubleAction = @selector(doubleClicked:);
    f.owner->table = f.table;
    [f.window.contentView addSubview:f.table];
    [f.table reloadData];
    [f.window makeKeyAndOrderFront:nil];
    pump();
    f.hwnd = _cr_win32_window_hwnd(f.window);
    return f;
}

static Fixture make(BOOL viewBased) {
    return make_owned(viewBased, [CRCellOwner class]);
}

/* The field of a cell view which is edited hears of it */
static void test_cell_edit_field_becomes_first_responder(void) {
    Fixture f = make_owned(YES, [CRFocusedFieldOwner class]);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 360, 160)];
    [f.table removeFromSuperview];
    scroll.documentView = f.table;
    [f.window.contentView addSubview:scroll];
    pump();
    NSTableCellView *cell = [f.table viewAtColumn:1 row:1 makeIfNecessary:NO];
    CRFocusedField *field = (CRFocusedField *)cell.textField;
    [f.table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    [f.table editColumn:1 row:1 withEvent:nil select:YES];
    pump();
    ASSERT_TRUE(f.window.firstResponder == field);
    ASSERT_EQ(field->focused, 1);
    [f.window close];
}

static NSTextField *field_at(Fixture f, NSInteger column, NSInteger row) {
    return (NSTextField *)[f.table viewAtColumn:column row:row makeIfNecessary:NO];
}

/* The cell field which is being edited, nil: none */
static _CRWin32Control *editor(Fixture f) {
    _CRWin32View *focus = _cr_win32_window_peer(f.window)->focus;
    if (!focus || !focus->hwnd) return nil;
    _CRWin32Control *control = (_CRWin32Control *)focus;
    return control->inert ? nil : control;
}

static BOOL editing(Fixture f, NSInteger column, NSInteger row) {
    NSTextField *field = field_at(f, column, row);
    return field && f.window.firstResponder == field && editor(f) &&
           editor(f) == (_CRWin32Control *)_cr_win32_view([field _peer]) && IsWindowVisible(editor(f)->hwnd);
}

static void selection_of(HWND hwnd, int *from, int *to) {
    DWORD a = 0, b = 0;
    SendMessageW(hwnd, EM_GETSEL, (WPARAM)&a, (LPARAM)&b);
    *from = (int)a;
    *to = (int)b;
}

/* As the user types: it replaces the selection */
static void type(Fixture f, const WCHAR *text) {
    SendMessageW(editor(f)->hwnd, EM_REPLACESEL, TRUE, (LPARAM)text);
    pump();
}

static void key(HWND hwnd, int virtualKey) {
    LPARAM lparam = 1 | ((LPARAM)MapVirtualKeyW((UINT)virtualKey, MAPVK_VK_TO_VSC) << 16);
    PostMessageW(hwnd, WM_KEYDOWN, (WPARAM)virtualKey, lparam);
    PostMessageW(hwnd, WM_KEYUP, (WPARAM)virtualKey, lparam | (LPARAM)0xC0000000);
    pump();
}

static void edit_key(Fixture f, int virtualKey) {
    key(editor(f)->hwnd, virtualKey);
}

static void hold_shift(BOOL held) {
    BYTE state[256] = { 0 };
    if (held) state[VK_SHIFT] = 0x80;
    SetKeyboardState(state);
}

/* A click (or the second of a double click) in the middle of a cell, on its row's own window */
static void click_cell(Fixture f, NSInteger column, NSInteger row, BOOL second) {
    _CRWin32View *peer = _cr_win32_view([field_at(f, column, row) _peer]);
    int x, y;
    _cr_win32_view_origin(peer, &x, &y);
    double scale = GetDpiForWindow(f.hwnd) / 96.0;
    LPARAM at = MAKELPARAM((int)((x + 20) * scale), (int)((y + peer->height / 2.0) * scale));
    PostMessageW(f.hwnd, second ? WM_LBUTTONDBLCLK : WM_LBUTTONDOWN, MK_LBUTTON, at);
    PostMessageW(f.hwnd, WM_LBUTTONUP, 0, at);
    pump();
}

/* Past the time within which a second click makes a double click */
static void wait_double_click(void) {
    _CRPlatformPumpMainLoop(GetDoubleClickTime() + 200);
}

#define ASSERT_LOG(f, expected)                                                                                        \
    ASSERT_STR_EQ([[f.owner->log componentsJoinedByString:@", "] UTF8String], expected)

/* --- How it starts and ends --- */

static void test_cell_edit_start_and_return(void) {
    Fixture f = make(YES);
    ASSERT_EQ(f.table.editedRow, -1);
    ASSERT_EQ(f.table.editedColumn, -1);
    [f.table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [f.table editColumn:0 row:0 withEvent:nil select:YES];
    pump();
    ASSERT_TRUE(editing(f, 0, 0));
    ASSERT_EQ(f.table.editedRow, -1); /* (as on macOS, a table with views does not know the cell which is edited) */
    ASSERT_EQ(f.table.editedColumn, -1);
    int from, to;
    selection_of(editor(f)->hwnd, &from, &to);
    ASSERT_EQ(from, 0);
    ASSERT_EQ(to, 2);
    type(f, L"new");
    edit_key(f, VK_RETURN);
    ASSERT_LOG(f, "begin, end new, action new");
    ASSERT_TRUE(!editor(f) && f.window.firstResponder == f.table);
    ASSERT_STR_EQ([field_at(f, 0, 0).stringValue UTF8String], "new");
    /* Return sends the action of an unchanged cell too */
    [f.owner->log removeAllObjects];
    [f.table editColumn:0 row:0 withEvent:nil select:YES];
    pump();
    edit_key(f, VK_RETURN);
    ASSERT_LOG(f, "end new, action new"); /* (the end of editing too, macOS) */
    [f.window close];
}

static void test_cell_edit_escape(void) {
    Fixture f = make(YES);
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:f.owner action:@selector(pressed:)];
    cancel.keyEquivalent = @"\033";
    cancel.frame = NSMakeRect(10, 170, 80, 24);
    [f.window.contentView addSubview:cancel];
    pump();
    [f.table editColumn:1 row:1 withEvent:nil select:YES];
    pump();
    type(f, L"thrown away");
    edit_key(f, VK_ESCAPE);
    ASSERT_LOG(f, "begin"); /* no end, no action, and the window's button had no part in it */
    ASSERT_TRUE(!editor(f) && f.window.firstResponder == f.table);
    ASSERT_STR_EQ([field_at(f, 1, 1).stringValue UTF8String], "b1");
    ASSERT_TRUE(f.window.visible);
    /* the second Escape has no edit to cancel: the window's Cancel button gets it */
    key(f.hwnd, VK_ESCAPE);
    ASSERT_LOG(f, "begin, button");
    [f.window close];
}

/* The editing commands go to the delegate (control:textView:doCommandBySelector:) first, in tables with views and
   without; what it does not handle is AppKit's own: Escape in a table with views goes up to the table, which gives up the
   edit and does not press the window's Cancel button; in a table without views the Cancel button is pressed and the
   edit stays (measured on macOS); Return ends the edit; Tab moves on. */
static Fixture make_with_cancel_button(BOOL viewBased, NSString *handles, BOOL abortsOnCancel) {
    Fixture f = make(viewBased);
    f.owner->logCommands = YES;
    f.owner->handles = handles;
    f.owner->abortsOnCancel = abortsOnCancel;
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:f.owner action:@selector(pressed:)];
    cancel.keyEquivalent = @"\033";
    cancel.frame = NSMakeRect(10, 170, 80, 24);
    [f.window.contentView addSubview:cancel];
    pump();
    [f.table editColumn:1 row:1 withEvent:nil select:YES];
    pump();
    type(f, L"typed");
    [f.owner->log removeAllObjects]; /* (what the program heard of the start) */
    return f;
}

static void test_cell_edit_escape_handled_by_the_delegate(void) {
    for (int viewBased = 0; viewBased < 2; viewBased++) {
        /* handled, and nothing done: the edit goes on, the button has no part in it */
        Fixture f = make_with_cancel_button(viewBased, @"cancelOperation:", NO);
        edit_key(f, VK_ESCAPE);
        ASSERT_LOG(f, "cmd cancelOperation:");
        ASSERT_TRUE(editing(f, 1, 1));
        ASSERT_STR_EQ([field_at(f, 1, 1).stringValue UTF8String], "typed");
        [f.window close];

        /* handled by the delegate: the edit is given up, then the next Escape presses the button */
        f = make_with_cancel_button(viewBased, @"cancelOperation:", YES);
        edit_key(f, VK_ESCAPE);
        ASSERT_LOG(f, "cmd cancelOperation:");
        ASSERT_TRUE(!editor(f) && f.window.firstResponder == f.table);
        ASSERT_STR_EQ([field_at(f, 1, 1).stringValue UTF8String], "b1");
        key(f.hwnd, VK_ESCAPE);
        ASSERT_LOG(f, "cmd cancelOperation:, button");
        [f.window close];
    }
}

/* A VIEW BASED table, Escape not handled by the delegate (method absent or answering NO): the first Escape is the
   table's, it gives the edit up and the Cancel button is not pressed; the second has no edit to cancel and presses the
   button (measured on a Mac with real keys) */
static void test_view_based_cell_edit_escape_not_handled_goes_up_to_the_table(void) {
    for (int absent = 0; absent < 2; absent++) {
        Fixture f = make_with_cancel_button(YES, nil, NO);
        f.owner->noCommandMethod = absent;
        edit_key(f, VK_ESCAPE);
        ASSERT_LOG(f, absent ? "" : "cmd cancelOperation:"); /* (not the Cancel button) */
        ASSERT_TRUE(!editor(f) && f.window.firstResponder == f.table);
        ASSERT_STR_EQ([field_at(f, 1, 1).stringValue UTF8String], "b1");
        ASSERT_TRUE(f.window.visible);
        key(f.hwnd, VK_ESCAPE); /* (no editor any more: the delegate is not asked) */
        ASSERT_LOG(f, absent ? "button" : "cmd cancelOperation:, button");
        [f.window close];
    }
}

/* A VIEW BASED table, the delegate handles Escape and does nothing: asked on every Escape, nothing else happens */
static void test_view_based_cell_edit_escape_handled_by_the_delegate_every_time(void) {
    Fixture f = make_with_cancel_button(YES, @"cancelOperation:", NO);
    edit_key(f, VK_ESCAPE);
    edit_key(f, VK_ESCAPE);
    ASSERT_LOG(f, "cmd cancelOperation:, cmd cancelOperation:");
    ASSERT_TRUE(editing(f, 1, 1));
    [f.window close];
}

/* A CELL BASED table (no views): the cell editor does not take an Escape the delegate leaves alone: it goes on to the
   window, whose key equivalent presses the Cancel button, on every Escape, and the edit stays (measured on a Mac with
   real keys). Delegate method absent: only the button. Answering NO: asked first, then the button. Answering YES:
   asked, nothing else. */
static void test_cell_based_cell_edit_escape_goes_on_to_the_cancel_button(void) {
    for (int mode = 0; mode < 3; mode++) { /* 0: no method, 1: NO, 2: YES */
        Fixture f = make_with_cancel_button(NO, mode == 2 ? @"cancelOperation:" : nil, NO);
        f.owner->noCommandMethod = mode == 0;
        edit_key(f, VK_ESCAPE);
        ASSERT_TRUE(editing(f, 1, 1));
        ASSERT_STR_EQ([field_at(f, 1, 1).stringValue UTF8String], "typed");
        edit_key(f, VK_ESCAPE);
        ASSERT_TRUE(editing(f, 1, 1));
        ASSERT_STR_EQ([field_at(f, 1, 1).stringValue UTF8String], "typed");
        ASSERT_TRUE(f.window.visible);
        if (mode == 0) ASSERT_LOG(f, "button, button");
        if (mode == 1) ASSERT_LOG(f, "cmd cancelOperation:, button, cmd cancelOperation:, button");
        if (mode == 2) ASSERT_LOG(f, "cmd cancelOperation:, cmd cancelOperation:");
        [f.window close];
    }
}

/* A CELL BASED table with no Cancel button and nobody to take Escape: the table gives the edit up (kept) */
static void test_cell_based_cell_edit_escape_with_nobody_to_take_it_gives_up_the_edit(void) {
    Fixture f = make(NO);
    [f.table editColumn:1 row:1 withEvent:nil select:YES];
    pump();
    type(f, L"typed");
    edit_key(f, VK_ESCAPE);
    ASSERT_TRUE(!editor(f) && f.window.firstResponder == f.table);
    ASSERT_STR_EQ([field_at(f, 1, 1).stringValue UTF8String], "b1");
    [f.window close];
}

static void test_cell_edit_return_and_tab_are_offered_to_the_delegate(void) {
    for (int viewBased = 0; viewBased < 2; viewBased++) {
        Fixture f = make_with_cancel_button(viewBased, @"insertNewline:", NO);
        edit_key(f, VK_RETURN);
        ASSERT_LOG(f, "cmd insertNewline:"); /* handled: not ended, no action */
        ASSERT_TRUE(editing(f, 1, 1));
        f.owner->handles = nil;
        edit_key(f, VK_RETURN);
        if (viewBased) ASSERT_LOG(f, "cmd insertNewline:, cmd insertNewline:, end typed, action typed");
        ASSERT_TRUE(!editor(f));
        ASSERT_STR_EQ([field_at(f, 1, 1).stringValue UTF8String], "typed");
        [f.window close];

        f = make_with_cancel_button(viewBased, @"insertTab:", NO);
        edit_key(f, VK_TAB);
        ASSERT_LOG(f, "cmd insertTab:");
        ASSERT_TRUE(editing(f, 1, 1));
        f.owner->handles = nil;
        edit_key(f, VK_TAB);
        ASSERT_TRUE(!editing(f, 1, 1)); /* (the next cell, or the table at the end of the row) */
        ASSERT_TRUE([f.owner->log containsObject:@"cmd insertTab:"]);
        [f.window close];
    }
}

static void test_cell_edit_return_and_default_button(void) {
    Fixture f = make(YES);
    NSButton *ok = [NSButton buttonWithTitle:@"OK" target:f.owner action:@selector(pressed:)];
    ok.keyEquivalent = @"\r";
    ok.frame = NSMakeRect(10, 170, 80, 24);
    [f.window.contentView addSubview:ok];
    pump();
    [f.table editColumn:0 row:0 withEvent:nil select:YES];
    pump();
    type(f, L"x");
    edit_key(f, VK_RETURN);
    ASSERT_LOG(f, "begin, end x, action x");
    [f.window close];
}

static void test_cell_edit_tab(void) {
    Fixture f = make(YES);
    [f.table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [f.table editColumn:0 row:0 withEvent:nil select:YES];
    pump();
    type(f, L"x");
    edit_key(f, VK_TAB);
    ASSERT_TRUE(editing(f, 1, 0));
    ASSERT_LOG(f, "begin, end x, action x");
    int from, to;
    selection_of(editor(f)->hwnd, &from, &to);
    ASSERT_EQ(from, 0);
    ASSERT_EQ(to, 2);
    hold_shift(YES);
    edit_key(f, VK_TAB);
    hold_shift(NO);
    ASSERT_TRUE(editing(f, 0, 0));
    edit_key(f, VK_TAB);
    /* past the last editable cell of the row the table has the focus, not the next row */
    edit_key(f, VK_TAB);
    ASSERT_TRUE(!editor(f) && f.window.firstResponder == f.table);
    ASSERT_EQ(f.table.selectedRow, 0);
    [f.window close];
}

/* As on macOS: the first click selects the row, a click on an editable cell of the selected row edits it, a click
   elsewhere ends the edit, and the cell of a row which is not selected cannot be edited with the mouse */
static void test_cell_edit_click_sequence(void) {
    Fixture f = make(YES);
    click_cell(f, 0, 1, NO);
    wait_double_click();
    ASSERT_EQ(f.table.selectedRow, 1);
    ASSERT_TRUE(!editor(f)); /* the click on a row which was not selected only selects it */
    ASSERT_EQ(f.table.editedRow, -1);
    /* another row, the same: even a cell which can be edited is not edited by the click which selects its row */
    click_cell(f, 1, 2, NO);
    wait_double_click();
    ASSERT_EQ(f.table.selectedRow, 2);
    ASSERT_TRUE(!editor(f));
    /* the second click, in a cell of the selected row which can be edited */
    click_cell(f, 1, 2, NO);
    wait_double_click();
    ASSERT_TRUE(editing(f, 1, 2));
    ASSERT_EQ(f.table.editedRow, -1); /* (a table with views does not know it) */
    ASSERT_LOG(f, ""); /* nothing is told of a cell which was only entered */
    /* a click on another row ends the edit and selects that row, without editing it */
    click_cell(f, 0, 0, NO);
    wait_double_click();
    ASSERT_TRUE(!editor(f));
    ASSERT_EQ(f.table.editedRow, -1);
    ASSERT_EQ(f.table.selectedRow, 0);
    ASSERT_LOG(f, "end b2, action b2"); /* (the end of an edit which changed nothing is told too, with the action) */
    [f.owner->log removeAllObjects];
    /* a cell which cannot be edited is not edited by a click on the selected row, a double click activates the row */
    click_cell(f, 2, 0, NO);
    wait_double_click();
    ASSERT_TRUE(!editor(f));
    click_cell(f, 2, 0, NO);
    click_cell(f, 2, 0, YES);
    ASSERT_TRUE(!editor(f));
    ASSERT_LOG(f, "double");
    [f.window close];
}

/* Typing in a cell and clicking outside of it ends the edit and sends what was typed */
static void test_cell_edit_click_outside_ends_edit(void) {
    Fixture f = make(YES);
    click_cell(f, 0, 1, NO);
    wait_double_click();
    click_cell(f, 0, 1, NO);
    wait_double_click();
    ASSERT_TRUE(editing(f, 0, 1));
    type(f, L"q");
    /* in the cell which is edited: the caret moves (the click is the EDIT's own), the edit goes on */
    PostMessageW(editor(f)->hwnd, WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(10, 5));
    PostMessageW(editor(f)->hwnd, WM_LBUTTONUP, 0, MAKELPARAM(10, 5));
    pump();
    wait_double_click();
    ASSERT_TRUE(editing(f, 0, 1));
    click_cell(f, 1, 2, NO);
    wait_double_click();
    ASSERT_TRUE(!editor(f));
    ASSERT_LOG(f, "begin, end q, action q");
    [f.window close];
}

static void test_cell_edit_return_on_row(void) {
    Fixture f = make(YES);
    [f.table selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
    [f.window makeFirstResponder:f.table];
    pump();
    key(f.hwnd, VK_RETURN);
    ASSERT_TRUE(editing(f, 0, 2));
    ASSERT_LOG(f, "");
    [f.window close];
}

static void test_cell_edit_focus_loss(void) {
    Fixture f = make(YES);
    [f.table editColumn:0 row:0 withEvent:nil select:YES];
    pump();
    type(f, L"y");
    click_cell(f, 2, 2, NO);
    ASSERT_LOG(f, "begin, end y, action y");
    ASSERT_TRUE(!editor(f) && f.window.firstResponder == f.table);
    ASSERT_EQ(f.table.selectedRow, 2);
    /* one cell is edited at a time */
    [f.owner->log removeAllObjects];
    [f.table editColumn:0 row:1 withEvent:nil select:YES];
    pump();
    type(f, L"z");
    [f.table editColumn:1 row:1 withEvent:nil select:YES];
    pump();
    ASSERT_TRUE(editing(f, 1, 1));
    ASSERT_LOG(f, "begin, end z, action z");
    [f.window close];
}

/* As in AppKit, going to another window does not end the edit */
static void test_cell_edit_kept_in_another_window(void) {
    Fixture f = make(YES);
    [f.table editColumn:0 row:0 withEvent:nil select:YES];
    pump();
    type(f, L"w");
    NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered defer:NO];
    [other makeKeyAndOrderFront:nil];
    pump();
    ASSERT_LOG(f, "begin"); /* (the edit goes on: not ended, not an unchanged one either) */
    ASSERT_TRUE(editing(f, 0, 0));
    [other close];
    [f.window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE(editing(f, 0, 0));
    edit_key(f, VK_RETURN);
    ASSERT_LOG(f, "begin, end w, action w");
    [f.window close];
}

/* --- A table without views --- */

static void test_cell_edit_set_object_value(void) {
    Fixture f = make(NO);
    [f.table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    [f.table editColumn:0 row:1 withEvent:nil select:YES];
    pump();
    ASSERT_TRUE(editor(f) != nil);
    edit_key(f, VK_RETURN);
    ASSERT_LOG(f, "end table 16"); /* an unchanged value is not set (the end of editing is told: macOS) */
    [f.owner->log removeAllObjects];
    [f.table editColumn:1 row:1 withEvent:nil select:YES];
    pump();
    type(f, L"v");
    edit_key(f, VK_RETURN);
    ASSERT_LOG(f, "begin, end table 16, set v 1 1");
    ASSERT_TRUE(f.window.firstResponder == f.table);
    [f.window close];
}

static void test_cell_edit_reload(void) {
    Fixture f = make(NO);
    [f.table editColumn:0 row:2 withEvent:nil select:YES];
    pump();
    type(f, L"kept");
    [f.table reloadData];
    pump();
    ASSERT_LOG(f, "begin, end table 0, set kept 2 0"); /* committed before the rows go */
    ASSERT_TRUE(!editor(f));
    [f.window close];
}

/* F2 on a table with a selected row edits the first editable cell of the row */
static void test_cell_edit_f2_on_the_table_starts_editing(void) {
    for (int viewBased = 0; viewBased < 2; viewBased++) {
        Fixture f = make(viewBased);
        [f.table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
        [f.window makeFirstResponder:f.table];
        pump();
        key(f.hwnd, VK_F2);
        ASSERT_TRUE(editing(f, 0, 1));
        ASSERT_LOG(f, "");
        [f.window close];
    }
}

/* ... and Tab goes to the next control, Return presses the default button of the window */
static void test_tab_and_return_on_the_table_are_those_of_the_window(void) {
    for (int viewBased = 0; viewBased < 2; viewBased++) {
        Fixture f = make(viewBased);
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 170, 100, 22)];
        NSButton *ok = [NSButton buttonWithTitle:@"OK" target:f.owner action:@selector(pressed:)];
        ok.keyEquivalent = @"\r";
        ok.frame = NSMakeRect(200, 170, 80, 24);
        [f.window.contentView addSubview:field];
        [f.window.contentView addSubview:ok];
        [f.table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
        [f.window makeFirstResponder:f.table];
        pump();
        key(f.hwnd, VK_RETURN);
        ASSERT_LOG(f, "button");
        ASSERT_TRUE(f.window.firstResponder == f.table);
        key(f.hwnd, VK_TAB);
        NSResponder *next = f.window.firstResponder;
        ASSERT_TRUE(next == field || next == ok);
        hold_shift(YES);
        key(native_of((NSView *)next), VK_TAB);
        hold_shift(NO);
        ASSERT_TRUE(f.window.firstResponder == f.table);
        ASSERT_LOG(f, "button");
        [f.window close];
    }
}

/* What the program hears of a cell without views: the table is the control, the movement says what ended the edit,
   an unchanged cell tells too, and nothing goes to the data source for it (measured on macOS) */
static void test_cell_edit_movement_of_the_end_of_editing(void) {
    Fixture f = make(NO);
    [f.table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [f.table editColumn:0 row:0 withEvent:nil select:YES];
    pump();
    ASSERT_EQ(f.table.editedRow, 0);
    ASSERT_EQ(f.table.editedColumn, 0);
    edit_key(f, VK_TAB);
    ASSERT_TRUE(editing(f, 1, 0));
    ASSERT_EQ(f.table.editedColumn, 1);
    hold_shift(YES);
    edit_key(f, VK_TAB);
    hold_shift(NO);
    ASSERT_TRUE(editing(f, 0, 0));
    edit_key(f, VK_RETURN);
    ASSERT_TRUE(!editor(f));
    ASSERT_EQ(f.table.editedRow, -1);
    ASSERT_LOG(f, "end table 17, end table 18, end table 16");
    [f.owner->log removeAllObjects];
    /* a cell of the last editable column: Tab ends it and the table has the focus, not the next row */
    [f.table editColumn:1 row:2 withEvent:nil select:YES];
    pump();
    edit_key(f, VK_TAB);
    ASSERT_TRUE(!editor(f) && f.window.firstResponder == f.table);
    ASSERT_EQ(f.table.selectedRow, 0);
    ASSERT_EQ(f.table.editedRow, -1);
    ASSERT_LOG(f, "end table 17");
    /* the focus going elsewhere: no movement */
    [f.owner->log removeAllObjects];
    [f.table editColumn:0 row:1 withEvent:nil select:YES];
    pump();
    [f.window makeFirstResponder:nil];
    pump();
    ASSERT_LOG(f, "end table 0");
    [f.window close];
}

/* The delegate may keep an edit which changed the text going, with Tab, Return and a change of the first responder;
   it is asked about the value, then about the editor (control:isValidObject:, control:textShouldEndEditing:) */
static BOOL g_veto;
@interface CRVetoOwner : CRCellOwner
@end
@implementation CRVetoOwner
- (BOOL)control:(NSControl *)control isValidObject:(id)object {
    [log addObject:[NSString stringWithFormat:@"valid %@", object]];
    return YES;
}
- (BOOL)control:(NSControl *)control textShouldEndEditing:(NSText *)editor {
    [log addObject:@"should"];
    return !g_veto;
}
@end

static void test_cell_edit_delegate_keeps_the_edit_going(void) {
    Fixture f = make_owned(NO, [CRVetoOwner class]);
    [f.table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [f.table editColumn:0 row:0 withEvent:nil select:YES];
    pump();
    edit_key(f, VK_TAB); /* not changed: not asked */
    ASSERT_TRUE(editing(f, 1, 0));
    ASSERT_LOG(f, "end table 17");
    [f.owner->log removeAllObjects];
    g_veto = YES;
    type(f, L"x");
    edit_key(f, VK_TAB);
    ASSERT_TRUE(editing(f, 1, 0));
    edit_key(f, VK_RETURN);
    ASSERT_TRUE(editing(f, 1, 0));
    ASSERT_TRUE(![f.window makeFirstResponder:f.table]);
    ASSERT_LOG(f, "begin, valid x, should, valid x, should, valid x, should");
    g_veto = NO;
    [f.owner->log removeAllObjects];
    edit_key(f, VK_RETURN);
    ASSERT_TRUE(!editor(f));
    ASSERT_LOG(f, "valid x, should, end table 16, set x 0 1");
    [f.window close];
}

/* --- The focus of a field which is not a cell, and its place --- */

static void test_field_focus_selects(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 120)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    NSTextField *first = [NSTextField textFieldWithString:@"first"];
    first.frame = NSMakeRect(10, 70, 200, 24);
    NSTextField *second = [NSTextField textFieldWithString:@"second"];
    second.frame = NSMakeRect(10, 30, 200, 24);
    [window.contentView addSubview:first];
    [window.contentView addSubview:second];
    [window makeKeyAndOrderFront:nil];
    pump();
    pump();
    HWND one = native_of(first), two = native_of(second);
    int from, to;
    /* the field which has the focus when the window appears */
    ASSERT_TRUE(window.firstResponder == first);
    selection_of(one, &from, &to);
    ASSERT_EQ(from, 0);
    ASSERT_EQ(to, 5);
    /* a click places the caret */
    PostMessageW(two, WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(3, 8));
    PostMessageW(two, WM_LBUTTONUP, 0, MAKELPARAM(3, 8));
    pump();
    selection_of(two, &from, &to);
    ASSERT_EQ(to - from, 0);
    /* Tab selects */
    key(two, VK_TAB);
    ASSERT_TRUE(window.firstResponder == first);
    SendMessageW(one, EM_SETSEL, 1, 1);
    [window makeFirstResponder:second];
    selection_of(two, &from, &to);
    ASSERT_EQ(to, 6);
    [window close];
}

static void test_field_line_is_centred(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 120)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    NSTextField *field = [NSTextField textFieldWithString:@"text"];
    int minimum = 0, natural = 0;
    _crb_view_measure([field _peer], YES, -1, &minimum, &natural);
    ASSERT_EQ(natural, 24); /* as AppKit's */
    field.frame = NSMakeRect(10, 40, 200, 24);
    [window.contentView addSubview:field];
    [window makeKeyAndOrderFront:nil];
    pump();
    HWND hwnd = native_of(field);
    RECT outer, client;
    GetWindowRect(hwnd, &outer);
    GetClientRect(hwnd, &client);
    MapWindowPoints(hwnd, NULL, (POINT *)&client, 2);
    int above = client.top - outer.top, below = outer.bottom - client.bottom;
    ASSERT_TRUE(above > 2 && abs(above - below) <= 1);
    [window close];
}

/* A popover is as high as its content fits in: the field of one whose frame is too low is not squeezed */
static void test_popover_fits_its_field(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 200)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    NSButton *anchor = [NSButton buttonWithTitle:@"Show" target:nil action:nil];
    anchor.frame = NSMakeRect(100, 150, 80, 24);
    [window.contentView addSubview:anchor];
    [window makeKeyAndOrderFront:nil];
    pump();

    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 276, 40)];
    NSTextField *field = [NSTextField textFieldWithString:@"name"];
    NSButton *button = [NSButton buttonWithTitle:@"OK" target:nil action:nil];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:field];
    [root addSubview:button];
    [NSLayoutConstraint activateConstraints:@[
        [field.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:8],
        [field.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-8],
        [field.topAnchor constraintEqualToAnchor:root.topAnchor constant:8],
        [button.topAnchor constraintEqualToAnchor:field.bottomAnchor constant:8],
        [button.trailingAnchor constraintEqualToAnchor:field.trailingAnchor],
        [button.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-8],
    ]];
    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = root;
    NSPopover *popover = [[NSPopover alloc] init];
    popover.contentViewController = controller;
    [popover showRelativeToRect:anchor.bounds ofView:anchor preferredEdge:NSRectEdgeMinY];
    pump();
    pump();
    ASSERT_EQ(peer_of(field)->height, 24);
    ASSERT_TRUE(field.window.firstResponder == field);
    int from, to;
    selection_of(native_of(field), &from, &to);
    ASSERT_EQ(to - from, 4);
    [popover close];
    [window close];
}

/* --- A plain text field (not a cell of a table) ---
   As measured on macOS: every edit ends with controlTextDidEndEditing: when the first responder changes (also for an
   unchanged text; Tab 0x11, Shift-Tab 0x12, Return 0x10, otherwise 0), the action goes out for Return only (every end when
   the cell sends it on the end of editing), Escape ends nothing and keeps the text, another window being key or closing
   the window do not end the edit. The same on GTK: test_field_editing.m. */

typedef struct {
    NSWindow *window;
    NSTextField *a, *b;
    NSSearchField *search;
    CRCellOwner *owner;
} FieldFixture;

static FieldFixture make_fields(void) {
    FieldFixture f;
    f.owner = [[CRCellOwner alloc] init];
    f.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200) styleMask:NSWindowStyleMaskTitled
                                             backing:NSBackingStoreBuffered defer:NO];
    f.a = [NSTextField textFieldWithString:@"old"];
    f.b = [NSTextField textFieldWithString:@"old"];
    f.search = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    NSTextField *fields[3] = { f.a, f.b, f.search };
    for (int i = 0; i < 3; i++) {
        fields[i].frame = NSMakeRect(10, 160 - 40 * i, 200, 24);
        fields[i].identifier = i == 0 ? @"A" : i == 1 ? @"B" : @"S";
        fields[i].delegate = f.owner;
        fields[i].target = f.owner;
        fields[i].action = @selector(plainAction:);
        [f.window.contentView addSubview:fields[i]];
    }
    f.search.stringValue = @"";
    [f.window makeKeyAndOrderFront:nil];
    pump();
    pump();
    [f.window makeFirstResponder:f.window.contentView];
    pump();
    [f.owner->log removeAllObjects]; /* (the window gave its first field the focus and took it away again) */
    return f;
}

static void field_focus(FieldFixture f, NSView *field) {
    [f.window makeFirstResponder:field];
    pump();
    [f.owner->log removeAllObjects];
}

static void field_type(NSView *field, const WCHAR *text) {
    SendMessageW(native_of(field), EM_REPLACESEL, TRUE, (LPARAM)text);
    pump();
}

#define ASSERT_FIELD_LOG(f, expected)                                                                                  \
    ASSERT_STR_EQ([[f.owner->log componentsJoinedByString:@", "] UTF8String], expected)

static void test_field_unchanged_focus_loss_ends_the_edit(void) {
    FieldFixture f = make_fields();
    field_focus(f, f.a);
    ASSERT_FIELD_LOG(f, "");
    [f.window makeFirstResponder:f.b];
    pump();
    ASSERT_FIELD_LOG(f, "end A 0"); /* once, no action */
    [f.owner->log removeAllObjects];
    [f.window makeFirstResponder:f.window.contentView];
    pump();
    ASSERT_FIELD_LOG(f, "end B 0");
    [f.a selectText:nil];
    pump();
    [f.owner->log removeAllObjects];
    [f.b selectText:nil];
    pump();
    ASSERT_FIELD_LOG(f, "end A 0");
    [f.window close];
}

static void test_field_changed_focus_loss_asks_the_delegate(void) {
    FieldFixture f = make_fields();
    field_focus(f, f.a);
    field_type(f.a, L"x");
    [f.window makeFirstResponder:f.b];
    pump();
    ASSERT_FIELD_LOG(f, "begin, should, end A 0");
    ASSERT_STR_EQ([f.a.stringValue UTF8String], "x"); /* (typing replaced the selected text) */
    [f.window close];
}

static void test_field_tab_and_shift_tab_movements(void) {
    FieldFixture f = make_fields();
    field_focus(f, f.a);
    key(native_of(f.a), VK_TAB);
    ASSERT_TRUE(f.window.firstResponder == f.b);
    ASSERT_FIELD_LOG(f, "end A 17");
    [f.owner->log removeAllObjects];
    hold_shift(YES);
    key(native_of(f.b), VK_TAB);
    hold_shift(NO);
    ASSERT_TRUE(f.window.firstResponder == f.a);
    ASSERT_FIELD_LOG(f, "end B 18");
    /* the command comes first, then the question */
    [f.owner->log removeAllObjects];
    f.owner->logCommands = YES;
    field_type(f.a, L"x");
    key(native_of(f.a), VK_TAB);
    ASSERT_FIELD_LOG(f, "begin, cmd insertTab:, should, end A 17");
    f.owner->logCommands = NO;
    [f.window close];
}

static void test_field_return_sends_the_action_once(void) {
    FieldFixture f = make_fields();
    field_focus(f, f.a);
    key(native_of(f.a), VK_RETURN);
    ASSERT_FIELD_LOG(f, "end A 16, action A");
    ASSERT_TRUE(f.window.firstResponder == f.a);
    [f.owner->log removeAllObjects];
    [f.window makeFirstResponder:f.b];
    pump();
    ASSERT_FIELD_LOG(f, "end A 0"); /* a new edit ended: no action */
    field_focus(f, f.a);
    field_type(f.a, L"x");
    key(native_of(f.a), VK_RETURN);
    ASSERT_FIELD_LOG(f, "begin, should, end A 16, action A");
    [f.window close];
}

static void test_field_escape_ends_nothing(void) {
    FieldFixture f = make_fields();
    f.owner->logCommands = YES;
    field_focus(f, f.a);
    key(native_of(f.a), VK_ESCAPE);
    ASSERT_FIELD_LOG(f, "cmd cancelOperation:, cmd cancel:");
    [f.owner->log removeAllObjects];
    field_type(f.a, L"x");
    key(native_of(f.a), VK_ESCAPE);
    ASSERT_FIELD_LOG(f, "begin, cmd cancelOperation:, cmd cancel:");
    ASSERT_STR_EQ([f.a.stringValue UTF8String], "x"); /* not put back */
    ASSERT_TRUE(f.window.firstResponder == f.a);
    f.owner->logCommands = NO;
    [f.owner->log removeAllObjects];
    [f.window makeFirstResponder:f.b];
    pump();
    ASSERT_FIELD_LOG(f, "should, end A 0");
    [f.window close];
}

static void test_field_edit_goes_on_in_another_window_and_when_the_window_closes(void) {
    FieldFixture f = make_fields();
    field_focus(f, f.a);
    field_type(f.a, L"x");
    [f.owner->log removeAllObjects];
    NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100) styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered defer:NO];
    [other makeKeyAndOrderFront:nil];
    pump();
    ASSERT_FIELD_LOG(f, "");
    [other close];
    [f.window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_FIELD_LOG(f, "");
    ASSERT_TRUE(f.window.firstResponder == f.a);
    [f.window close];
    pump();
    ASSERT_FIELD_LOG(f, "");
}

static void test_field_moved_by_the_program_and_then_the_window_closing_ends_once(void) {
    FieldFixture f = make_fields();
    field_focus(f, f.a);
    [f.window makeFirstResponder:f.b];
    pump();
    [f.window close];
    pump();
    ASSERT_FIELD_LOG(f, "end A 0");
}

static void test_field_sends_action_on_end_editing(void) {
    FieldFixture f = make_fields();
    f.a.cell.sendsActionOnEndEditing = YES;
    field_focus(f, f.a);
    key(native_of(f.a), VK_TAB);
    ASSERT_FIELD_LOG(f, "end A 17, action A");
    field_focus(f, f.a);
    [f.window makeFirstResponder:f.b];
    pump();
    ASSERT_FIELD_LOG(f, "end A 0, action A");
    [f.window close];
}

/* Measured on macOS: control:textShouldBeginEditing: comes with the first change of an edit, before the text changes (the
   field editor holds the old text), then controlTextDidBeginEditing:. NO keeps the old text; the next change asks again. */
static void test_field_should_begin_editing_before_the_first_change_and_refusal(void) {
    FieldFixture f = make_fields();
    f.owner->logShouldBegin = YES;
    field_focus(f, f.a);
    field_type(f.a, L"x");
    ASSERT_FIELD_LOG(f, "shouldBegin old, begin");
    field_type(f.a, L"y"); /* the edit has begun: no new question */
    ASSERT_FIELD_LOG(f, "shouldBegin old, begin");
    field_focus(f, f.b);
    f.owner->beginVeto = YES;
    field_type(f.b, L"x");
    ASSERT_FIELD_LOG(f, "shouldBegin old");
    ASSERT_STR_EQ([f.b.stringValue UTF8String], "old");
    field_type(f.b, L"z");
    ASSERT_FIELD_LOG(f, "shouldBegin old, shouldBegin old");
    ASSERT_STR_EQ([f.b.stringValue UTF8String], "old");
    f.owner->beginVeto = NO;
    field_type(f.b, L"w");
    ASSERT_FIELD_LOG(f, "shouldBegin old, shouldBegin old, shouldBegin old, begin");
    ASSERT_TRUE(![f.b.stringValue isEqualToString:@"old"]);
    [f.window close];
}

static void test_field_not_editable_has_no_edit(void) {
    FieldFixture f = make_fields();
    f.a.editable = NO;
    [f.window makeFirstResponder:f.a];
    pump();
    [f.window makeFirstResponder:f.b];
    pump();
    ASSERT_FIELD_LOG(f, "");
    [f.window close];
}

static void test_search_field_end_of_edit_and_return(void) {
    FieldFixture f = make_fields();
    field_focus(f, f.search);
    [f.window makeFirstResponder:f.a];
    pump();
    ASSERT_FIELD_LOG(f, "end S 0");
    field_focus(f, f.search);
    field_type(f.search, L"x");
    [f.window makeFirstResponder:f.a];
    pump();
    ASSERT_FIELD_LOG(f, "begin, should, end S 0, action S");
    field_focus(f, f.search);
    key(native_of(f.search), VK_RETURN);
    ASSERT_FIELD_LOG(f, "end S 16, action S");
    field_focus(f, f.search);
    field_type(f.search, L"y");
    key(native_of(f.search), VK_RETURN);
    ASSERT_FIELD_LOG(f, "begin, should, end S 16, action S, action S");
    [f.window close];
}

/* Measured on macOS: a field which is taken out of the window (or whose parent is) ends its edit with movement 0; when
   the delegate does not agree the field goes too, without the end */
static void test_field_removed_while_edited_ends_the_edit(void) {
    FieldFixture f = make_fields();
    field_focus(f, f.a);
    [f.a removeFromSuperview];
    pump();
    ASSERT_FIELD_LOG(f, "end A 0");
    ASSERT_TRUE(f.window.firstResponder != f.a);

    field_focus(f, f.search);
    field_type(f.search, L"x");
    [f.search removeFromSuperview];
    for (int i = 0; i < 6; i++) pump();
    ASSERT_FIELD_LOG(f, "begin, should, end S 0, action S");

    field_focus(f, f.b);
    field_type(f.b, L"x");
    NSView *content = f.window.contentView;
    f.window.contentView = [[NSView alloc] initWithFrame:content.frame];
    pump();
    ASSERT_FIELD_LOG(f, "begin, should, end B 0");
    [f.window close];

    f = make_fields();
    field_focus(f, f.a);
    field_type(f.a, L"x");
    f.owner->endVeto = YES;
    [f.a removeFromSuperview];
    pump();
    ASSERT_FIELD_LOG(f, "begin, should");
    ASSERT_TRUE(f.window.firstResponder != f.a);
    f.owner->endVeto = NO;
    [f.window close];
}

/* Measured on macOS: Escape in a search field with a text clears it: cancelOperation: for the delegate, the edit begins,
   the action, the change, the action again. An empty field does not use the key. */
static void test_search_field_escape_clears_the_text(void) {
    FieldFixture f = make_fields();
    f.owner->logCommands = f.owner->logChanges = YES;
    f.search.stringValue = @"old";
    field_focus(f, f.search);
    key(native_of(f.search), VK_ESCAPE);
    for (int i = 0; i < 6; i++) pump(); /* (the delayed search sends nothing more) */
    ASSERT_FIELD_LOG(f, "cmd cancelOperation:, begin, action S, change '', action S");
    ASSERT_STR_EQ([f.search.stringValue UTF8String], "");
    ASSERT_TRUE(f.window.firstResponder == f.search);
    /* empty: the key goes on */
    [f.owner->log removeAllObjects];
    key(native_of(f.search), VK_ESCAPE);
    ASSERT_FIELD_LOG(f, "cmd cancelOperation:, cmd cancel:");
    /* typed in the same edit; undone */
    [f.owner->log removeAllObjects];
    field_type(f.search, L"x");
    key(native_of(f.search), VK_ESCAPE);
    ASSERT_FIELD_LOG(f, "change 'x', cmd cancelOperation:, action S, change '', action S");
    [f.window.undoManager undo];
    ASSERT_STR_EQ([f.search.stringValue UTF8String], "x");
    /* the delegate takes the key */
    f.owner->handles = @"cancelOperation:";
    [f.owner->log removeAllObjects];
    key(native_of(f.search), VK_ESCAPE);
    ASSERT_FIELD_LOG(f, "cmd cancelOperation:");
    ASSERT_STR_EQ([f.search.stringValue UTF8String], "x");
    [f.window close];
}

/* Measured on macOS: a panel with a close button closes on Escape whatever has the focus (a search field with a text clears
   it first); a field which is told to become the first responder takes the focus from the view which has it, also when the
   window is shown again. */
static void test_find_panel_escape_and_focus(void) {
    FieldFixture f = make_fields();
    [f.window close];
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                  backing:NSBackingStoreBuffered defer:NO];
    panel.releasedWhenClosed = NO;
    panel.contentView = f.window.contentView;
    for (int round = 0; round < 3; round++) {
        panel.isVisible = YES;
        [panel makeKeyWindow];
        f.search.stringValue = @"";
        ASSERT_TRUE([f.search becomeFirstResponder]);
        pump();
        ASSERT_TRUE(panel.firstResponder == f.search);
        ASSERT_TRUE(GetFocus() == native_of(f.search));
        field_type(f.search, L"x");
        key(native_of(f.search), VK_ESCAPE);
        ASSERT_STR_EQ([f.search.stringValue UTF8String], "");
        ASSERT_TRUE(panel.visible);
        if (round < 2) {
            key(native_of(f.search), VK_ESCAPE);
        } else {
            [panel makeFirstResponder:f.a];
            pump();
            key(native_of(f.a), VK_ESCAPE);
        }
        ASSERT_TRUE(!panel.visible);
        [panel makeFirstResponder:f.a]; /* the focus is elsewhere when it is shown again */
        pump();
    }
}

void run_win32_cell_editing_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_find_panel_escape_and_focus);
    RUN_TEST(test_cell_edit_start_and_return);
    RUN_TEST(test_cell_edit_field_becomes_first_responder);
    RUN_TEST(test_cell_edit_escape);
    RUN_TEST(test_cell_edit_escape_handled_by_the_delegate);
    RUN_TEST(test_view_based_cell_edit_escape_not_handled_goes_up_to_the_table);
    RUN_TEST(test_view_based_cell_edit_escape_handled_by_the_delegate_every_time);
    RUN_TEST(test_cell_based_cell_edit_escape_goes_on_to_the_cancel_button);
    RUN_TEST(test_cell_based_cell_edit_escape_with_nobody_to_take_it_gives_up_the_edit);
    RUN_TEST(test_cell_edit_return_and_tab_are_offered_to_the_delegate);
    RUN_TEST(test_cell_edit_return_and_default_button);
    RUN_TEST(test_cell_edit_tab);
    RUN_TEST(test_cell_edit_click_sequence);
    RUN_TEST(test_cell_edit_click_outside_ends_edit);
    RUN_TEST(test_cell_edit_return_on_row);
    RUN_TEST(test_cell_edit_focus_loss);
    RUN_TEST(test_cell_edit_kept_in_another_window);
    RUN_TEST(test_cell_edit_set_object_value);
    RUN_TEST(test_cell_edit_reload);
    RUN_TEST(test_cell_edit_f2_on_the_table_starts_editing);
    RUN_TEST(test_tab_and_return_on_the_table_are_those_of_the_window);
    RUN_TEST(test_cell_edit_movement_of_the_end_of_editing);
    RUN_TEST(test_cell_edit_delegate_keeps_the_edit_going);
    RUN_TEST(test_field_focus_selects);
    RUN_TEST(test_field_line_is_centred);
    RUN_TEST(test_popover_fits_its_field);
    RUN_TEST(test_field_unchanged_focus_loss_ends_the_edit);
    RUN_TEST(test_field_changed_focus_loss_asks_the_delegate);
    RUN_TEST(test_field_tab_and_shift_tab_movements);
    RUN_TEST(test_field_return_sends_the_action_once);
    RUN_TEST(test_field_escape_ends_nothing);
    RUN_TEST(test_field_edit_goes_on_in_another_window_and_when_the_window_closes);
    RUN_TEST(test_field_moved_by_the_program_and_then_the_window_closing_ends_once);
    RUN_TEST(test_field_sends_action_on_end_editing);
    RUN_TEST(test_field_should_begin_editing_before_the_first_change_and_refusal);
    RUN_TEST(test_field_not_editable_has_no_edit);
    RUN_TEST(test_search_field_end_of_edit_and_return);
    RUN_TEST(test_field_removed_while_edited_ends_the_edit);
    RUN_TEST(test_search_field_escape_clears_the_text);
}

#endif /* _WIN32 */
