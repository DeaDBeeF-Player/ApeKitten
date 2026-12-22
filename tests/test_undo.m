/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The undo manager as AppKit has it (measured with a small AppKit program): the registrations of one run loop pass are
 * one undo step, setActionName: names the group being built whether it comes before or after the registration, an
 * undo step and its redo step have the same name, every window has an undo manager of its own, the window's delegate
 * is asked for it first (windowWillReturnUndoManager:), and a view finds its window's through the responder chain.
 * Suite "undo" (--suite=undo).
 */
#import <Cocoa/Cocoa.h>
#ifdef _WIN32
#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
extern void _CRDispatchBridgeInstall(void);
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#import "gtk_test_helpers.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif
#import "test_harness.h"

extern id _CRTargetForAction(SEL action, NSView *contextView);

/* The application's start connects the main queue to the main loop; a pass is what runs when the code which is running
   has returned to the loop */
static void start_app(void) {
#ifdef _WIN32
    _CRDispatchBridgeInstall();
#else
    [NSApplication sharedApplication];
#endif
}

static void pass(void) {
    for (int i = 0; i < 3; i++) {
#ifdef _WIN32
        _CRPlatformPumpMainLoop(10);
#else
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(10000);
#endif
    }
}

/* A value with an undo manager: the setter registers the old value and, when `nameBefore` or `nameAfter` is set,
   names the group before or after the registration */
@interface UndoCell : NSObject
@property (nonatomic, strong) NSUndoManager *manager;
@property (nonatomic, copy) NSString *value;
@property (nonatomic, copy) NSString *nameBefore;
@property (nonatomic, copy) NSString *nameAfter;
@property (nonatomic, copy) NSString *nameWhileUndoing;
@property (nonatomic, strong) NSMutableString *trace;
- (void)set:(NSString *)value;
@end

@implementation UndoCell
- (void)set:(NSString *)value {
    if (_nameBefore) [_manager setActionName:_nameBefore];
    [_manager registerUndoWithTarget:self selector:@selector(set:) object:_value];
    if (_nameAfter) [_manager setActionName:_nameAfter];
    if (_nameWhileUndoing && _manager.isUndoing) [_manager setActionName:_nameWhileUndoing];
    _value = [value copy];
    [_trace appendFormat:@"<%@>", value];
}
@end

static UndoCell *new_cell(NSUndoManager *manager) {
    UndoCell *cell = [[UndoCell alloc] init];
    cell.manager = manager;
    cell.value = @"v0";
    cell.trace = [NSMutableString string];
    return cell;
}

static NSWindow *new_window(void) {
    return [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                       styleMask:NSWindowStyleMaskTitled
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
}

/* A window delegate which hands out an undo manager (or none) and counts the questions */
@interface UndoDelegate : NSObject <NSWindowDelegate>
@property (nonatomic, strong) NSUndoManager *manager;
@property (nonatomic, assign) int asked;
@end

@implementation UndoDelegate
- (NSUndoManager *)windowWillReturnUndoManager:(NSWindow *)window {
    (void)window;
    _asked++;
    return _manager;
}
@end

/* --- Groups --- */

static void test_undo_registrations_of_one_pass_are_one_step(void) {
    start_app();
    NSUndoManager *um = [[NSUndoManager alloc] init];
    UndoCell *cell = new_cell(um);
    ASSERT_TRUE(um.groupsByEvent);
    ASSERT_EQ(um.groupingLevel, 0);
    [cell set:@"a"];
    ASSERT_EQ(um.groupingLevel, 1);
    [cell set:@"b"];
    ASSERT_TRUE(um.canUndo);
    pass();
    ASSERT_EQ(um.groupingLevel, 0);
    [cell set:@"c"];
    pass();
    ASSERT_STR_EQ(cell.value.UTF8String, "c");
    [um undo];
    ASSERT_STR_EQ(cell.value.UTF8String, "b");
    ASSERT_TRUE(um.canUndo);
    [um undo];
    ASSERT_STR_EQ(cell.value.UTF8String, "v0"); /* "a" and "b" were one step, undone last to first */
    ASSERT_TRUE(!um.canUndo);
    ASSERT_TRUE(um.canRedo);
}

static void test_undo_redo_runs_a_group_as_one_step(void) {
    start_app();
    NSUndoManager *um = [[NSUndoManager alloc] init];
    UndoCell *cell = new_cell(um);
    [cell set:@"a"];
    [cell set:@"b"];
    pass();
    [um undo];
    ASSERT_STR_EQ(cell.value.UTF8String, "v0");
    ASSERT_TRUE(um.canRedo && !um.canUndo);
    [um redo];
    ASSERT_STR_EQ(cell.value.UTF8String, "b");
    ASSERT_TRUE(um.canUndo && !um.canRedo);
    [um undo];
    ASSERT_STR_EQ(cell.value.UTF8String, "v0");
    ASSERT_TRUE(!um.isUndoing && !um.isRedoing);
}

static void test_undo_in_the_pass_of_the_registration_closes_the_group(void) {
    start_app();
    NSUndoManager *um = [[NSUndoManager alloc] init];
    UndoCell *cell = new_cell(um);
    [cell set:@"a"];
    [um undo];
    ASSERT_STR_EQ(cell.value.UTF8String, "v0");
    ASSERT_EQ(um.groupingLevel, 0);
    ASSERT_TRUE(um.canRedo);
    [cell set:@"b"]; /* a new event group */
    ASSERT_EQ(um.groupingLevel, 1);
    ASSERT_TRUE(!um.canRedo);
    pass();
    ASSERT_EQ(um.groupingLevel, 0);
}

static void test_undo_new_action_clears_what_could_be_redone(void) {
    start_app();
    NSUndoManager *um = [[NSUndoManager alloc] init];
    UndoCell *cell = new_cell(um);
    [cell set:@"a"];
    pass();
    [um undo];
    ASSERT_TRUE(um.canRedo);
    [cell set:@"b"];
    pass();
    ASSERT_TRUE(!um.canRedo);
}

static void test_undo_explicit_groups(void) {
    NSUndoManager *um = [[NSUndoManager alloc] init];
    um.groupsByEvent = NO;
    UndoCell *cell = new_cell(um);
    [um beginUndoGrouping];
    [cell set:@"a"];
    [um beginUndoGrouping];
    ASSERT_EQ(um.groupingLevel, 2);
    [cell set:@"b"];
    [um setActionName:@"Inner"];
    [um endUndoGrouping];
    [cell set:@"c"];
    ASSERT_EQ(um.groupingLevel, 1);
    [um endUndoGrouping];
    ASSERT_EQ(um.groupingLevel, 0);
    /* the unnamed outer group takes the name of what ended in it */
    ASSERT_STR_EQ(um.undoActionName.UTF8String, "Inner");
    [um undo];
    ASSERT_STR_EQ(cell.value.UTF8String, "v0");
    ASSERT_TRUE(!um.canUndo);
}

static void test_undo_registration_needs_a_group_without_groups_by_event(void) {
    NSUndoManager *um = [[NSUndoManager alloc] init];
    um.groupsByEvent = NO;
    UndoCell *cell = new_cell(um);
    fprintf(stderr, "  (the NSUndoManager lines on stderr below are expected)\n");
    [cell set:@"a"]; /* AppKit raises; ApeKitten ignores the registration */
    [um setActionName:@"Name"];
    ASSERT_TRUE(!um.canUndo);
    ASSERT_EQ(um.groupingLevel, 0);
    [um endUndoGrouping];
    ASSERT_EQ(um.groupingLevel, 0);
}

/* --- Names --- */

static void test_undo_action_name_after_and_before_the_registration(void) {
    start_app();
    NSUndoManager *um = [[NSUndoManager alloc] init];
    UndoCell *cell = new_cell(um);
    cell.nameAfter = @"After";
    [cell set:@"a"];
    pass();
    ASSERT_STR_EQ(um.undoActionName.UTF8String, "After");
    cell.nameAfter = nil;
    /* the order DeaDBeeF uses: the name first, then the registration; it is the name of this group, not of the last */
    cell.nameBefore = @"Before";
    [cell set:@"b"];
    pass();
    ASSERT_STR_EQ(um.undoActionName.UTF8String, "Before");
    [um undo];
    ASSERT_STR_EQ(um.undoActionName.UTF8String, "After");
    ASSERT_STR_EQ(um.redoActionName.UTF8String, "Before");
}

static void test_undo_name_applies_while_the_group_is_open(void) {
    start_app();
    NSUndoManager *um = [[NSUndoManager alloc] init];
    UndoCell *cell = new_cell(um);
    [um setActionName:@"First"]; /* nothing is registered yet: the group of this event is made and named */
    ASSERT_EQ(um.groupingLevel, 1);
    [cell set:@"a"];
    ASSERT_STR_EQ(um.undoActionName.UTF8String, "First");
    pass();
    ASSERT_STR_EQ(um.undoActionName.UTF8String, "First");
    [cell set:@"b"];
    pass();
    ASSERT_STR_EQ(um.undoActionName.UTF8String, ""); /* the second event did not name its group */
    ASSERT_STR_EQ(um.undoMenuItemTitle.UTF8String, "Undo");
}

static void test_undo_redo_step_has_the_name_of_the_undo_step(void) {
    start_app();
    NSUndoManager *um = [[NSUndoManager alloc] init];
    UndoCell *cell = new_cell(um);
    [um setActionName:@"Rename"];
    [cell set:@"a"]; /* the setter names nothing during undo: the redo step takes the name of what was undone */
    pass();
    ASSERT_STR_EQ(um.undoMenuItemTitle.UTF8String, "Undo Rename");
    ASSERT_STR_EQ(um.redoMenuItemTitle.UTF8String, "Redo");
    [um undo];
    ASSERT_STR_EQ(um.undoMenuItemTitle.UTF8String, "Undo");
    ASSERT_STR_EQ(um.redoMenuItemTitle.UTF8String, "Redo Rename");
    [um redo];
    ASSERT_STR_EQ(um.undoActionName.UTF8String, "Rename");
    ASSERT_STR_EQ(um.redoActionName.UTF8String, "");
}

static void test_undo_name_set_while_undoing_names_the_redo_step(void) {
    start_app();
    NSUndoManager *um = [[NSUndoManager alloc] init];
    UndoCell *cell = new_cell(um);
    cell.nameWhileUndoing = @"Redo name";
    [um setActionName:@"Undo name"];
    [cell set:@"a"];
    pass();
    [um undo];
    ASSERT_STR_EQ(um.redoActionName.UTF8String, "Redo name");
    [um redo];
    /* the redo step is named "Redo name", and the undo step it makes has the name of the step it redoes */
    ASSERT_STR_EQ(um.undoActionName.UTF8String, "Redo name");
}

/* --- Limits and removal --- */

static void test_undo_levels_of_undo(void) {
    start_app();
    NSUndoManager *um = [[NSUndoManager alloc] init];
    UndoCell *cell = new_cell(um);
    um.levelsOfUndo = 2;
    for (NSString *v in @[@"a", @"b", @"c", @"d"]) {
        [cell set:v];
        pass();
    }
    [um undo];
    [um undo];
    ASSERT_STR_EQ(cell.value.UTF8String, "b"); /* only the last two steps were kept */
    ASSERT_TRUE(!um.canUndo);
    ASSERT_EQ(um.levelsOfUndo, 2);
}

static void test_undo_remove_all_actions_with_target(void) {
    start_app();
    NSUndoManager *um = [[NSUndoManager alloc] init];
    UndoCell *kept = new_cell(um), *gone = new_cell(um);
    [kept set:@"a"];
    pass();
    [gone set:@"x"];
    pass();
    [um removeAllActionsWithTarget:gone];
    ASSERT_TRUE(um.canUndo);
    [um undo];
    ASSERT_STR_EQ(kept.value.UTF8String, "v0");
    ASSERT_STR_EQ(gone.value.UTF8String, "x");
    ASSERT_TRUE(!um.canUndo);
    [kept set:@"b"];
    pass();
    [um removeAllActionsWithTarget:kept];
    ASSERT_TRUE(!um.canUndo); /* a group with nothing left is gone */
    [kept set:@"c"];
    [um removeAllActions];
    ASSERT_TRUE(!um.canUndo && !um.canRedo);
    ASSERT_EQ(um.groupingLevel, 0);
}

static void test_undo_discardable_and_disabled_registration(void) {
    start_app();
    NSUndoManager *um = [[NSUndoManager alloc] init];
    UndoCell *cell = new_cell(um);
    [cell set:@"a"];
    ASSERT_TRUE(!um.undoActionIsDiscardable);
    [um setActionIsDiscardable:YES];
    pass();
    ASSERT_TRUE(um.undoActionIsDiscardable);
    ASSERT_TRUE(um.canUndo);
    [cell set:@"b"];
    pass();
    ASSERT_TRUE(!um.undoActionIsDiscardable); /* the new step is not */
    [um removeAllActions];
    [um disableUndoRegistration];
    ASSERT_TRUE(!um.undoRegistrationEnabled);
    [cell set:@"c"];
    [um enableUndoRegistration];
    ASSERT_TRUE(um.undoRegistrationEnabled);
    ASSERT_TRUE(!um.canUndo);
    ASSERT_EQ(um.groupingLevel, 0);
}

/* --- Windows --- */

static void test_undo_every_window_has_its_own_manager(void) {
    start_app();
    NSWindow *one = new_window(), *two = new_window();
    NSUndoManager *first = one.undoManager;
    ASSERT_TRUE(first != nil && two.undoManager != nil);
    ASSERT_TRUE(first == one.undoManager);
    ASSERT_TRUE(first != two.undoManager);
    UndoCell *cell = new_cell(one.undoManager);
    [cell set:@"a"];
    pass();
    ASSERT_TRUE(one.undoManager.canUndo);
    ASSERT_TRUE(!two.undoManager.canUndo);
}

static void test_undo_window_delegate_is_asked_for_the_manager(void) {
    start_app();
    NSWindow *window = new_window();
    UndoDelegate *delegate = [[UndoDelegate alloc] init];
    NSUndoManager *given = [[NSUndoManager alloc] init];
    delegate.manager = given;
    window.delegate = delegate;
    ASSERT_TRUE(window.undoManager == given);
    ASSERT_EQ(delegate.asked, 1);
    NSUndoManager *other = [[NSUndoManager alloc] init];
    delegate.manager = other; /* asked every time while the window has no manager of its own */
    ASSERT_TRUE(window.undoManager == other);
    ASSERT_EQ(delegate.asked, 2);
    window.delegate = nil;
    NSUndoManager *own = window.undoManager;
    ASSERT_TRUE(own != nil && own != given && own != other);
    ASSERT_TRUE(window.undoManager == own);
}

static void test_undo_delegate_without_a_manager_leaves_it_to_the_window(void) {
    start_app();
    NSWindow *window = new_window();
    UndoDelegate *delegate = [[UndoDelegate alloc] init];
    window.delegate = delegate;
    NSUndoManager *own = window.undoManager; /* the delegate has none: the window makes one and keeps it */
    ASSERT_TRUE(own != nil);
    ASSERT_EQ(delegate.asked, 1);
    delegate.manager = [[NSUndoManager alloc] init];
    ASSERT_TRUE(window.undoManager == own); /* no more questions */
    ASSERT_EQ(delegate.asked, 1);
}

static void test_undo_window_made_before_the_delegate_keeps_its_manager(void) {
    start_app();
    NSWindow *window = new_window();
    NSUndoManager *own = window.undoManager;
    UndoDelegate *delegate = [[UndoDelegate alloc] init];
    delegate.manager = [[NSUndoManager alloc] init];
    window.delegate = delegate;
    ASSERT_TRUE(window.undoManager == own);
    ASSERT_EQ(delegate.asked, 0);
}

static void test_undo_responder_chain_leads_to_the_window(void) {
    start_app();
    NSWindow *window = new_window();
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    window.contentView = content;
    NSView *inner = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 50, 50)];
    [content addSubview:inner];
    NSView *loose = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 50, 50)];
    ASSERT_TRUE(inner.undoManager == window.undoManager);
    ASSERT_TRUE(content.undoManager == window.undoManager);
    ASSERT_TRUE(loose.undoManager == nil); /* nobody in its chain has one */
    UndoDelegate *delegate = [[UndoDelegate alloc] init];
    delegate.manager = [[NSUndoManager alloc] init];
    NSWindow *second = new_window();
    NSView *content2 = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    second.contentView = content2;
    second.delegate = delegate;
    ASSERT_TRUE(content2.undoManager == delegate.manager);
    ASSERT_TRUE(content2.undoManager != window.undoManager);
}

@interface NSObject (UndoTestValidation)
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;
- (void)undo:(id)sender;
- (void)redo:(id)sender;
@end

static void test_undo_edit_menu_items_say_what_they_do(void) {
    start_app();
    NSWindow *window = new_window();
    NSUndoManager *um = window.undoManager;
    UndoCell *cell = new_cell(um);
    NSMenuItem *undo = [[NSMenuItem alloc] initWithTitle:@"Undo" action:NSSelectorFromString(@"undo:") keyEquivalent:@""];
    NSMenuItem *redo = [[NSMenuItem alloc] initWithTitle:@"Redo" action:NSSelectorFromString(@"redo:") keyEquivalent:@""];
    ASSERT_TRUE(![(id)window validateMenuItem:undo] && ![(id)window validateMenuItem:redo]);
    ASSERT_STR_EQ(undo.title.UTF8String, "Undo");
    [um setActionName:@"Move"];
    [cell set:@"a"];
    pass();
    ASSERT_TRUE([(id)window validateMenuItem:undo]);
    ASSERT_TRUE(![(id)window validateMenuItem:redo]);
    ASSERT_STR_EQ(undo.title.UTF8String, "Undo Move");
    ASSERT_STR_EQ(redo.title.UTF8String, "Redo");
    [(id)window undo:undo];
    ASSERT_STR_EQ(cell.value.UTF8String, "v0");
    ASSERT_TRUE(![(id)window validateMenuItem:undo]);
    ASSERT_TRUE([(id)window validateMenuItem:redo]);
    ASSERT_STR_EQ(undo.title.UTF8String, "Undo");
    ASSERT_STR_EQ(redo.title.UTF8String, "Redo Move");
}

/* --- The text of a field ---
   As AppKit's field editor: the user's changes are steps of the window's undo manager, named "Typing"; characters
   typed one after the other are one step; the Edit menu's undo: and redo: (and Control+Z, Control+Shift+Z, Control+Y)
   go there through the responder chain of the field; an undo selects what it brought back and is told to the delegate
   as a change; a new change ends what could be redone; the end of the edit and the program's text end it all. */

@interface UndoFieldDelegate : NSObject <NSTextFieldDelegate>
@property (nonatomic, assign) int changes;
@end

@implementation UndoFieldDelegate
- (void)controlTextDidChange:(NSNotification *)note {
    (void)note;
    _changes++;
}
@end

static NSTextField *edited_field(NSWindow **outWindow, NSString *text) {
    [NSApplication sharedApplication];
    start_app();
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    NSTextField *field = [NSTextField textFieldWithString:text];
    field.frame = NSMakeRect(10, 40, 200, 24);
    [window.contentView addSubview:field];
    [window makeKeyAndOrderFront:nil];
    pass();
    [window makeFirstResponder:field];
    pass();
    *outWindow = window;
    return field;
}

/* The user puts `text` in the place of `range` of the field's text (typing, pasting) */
static void user_replaces(NSTextField *field, NSRange range, NSString *text) {
#ifdef _WIN32
    HWND edit = _cr_win32_view([field _peer])->hwnd;
    WCHAR wide[64] = { 0 };
    [text getCharacters:(unichar *)wide range:NSMakeRange(0, MIN(text.length, 63))];
    SendMessageW(edit, EM_SETSEL, (WPARAM)range.location, (LPARAM)NSMaxRange(range));
    SendMessageW(edit, EM_REPLACESEL, TRUE, (LPARAM)wide);
#else
    GtkEditable *editable = GTK_EDITABLE(_cr_gtk_edit_target([field _gtkWidget]));
    if (range.length) gtk_editable_delete_text(editable, (int)range.location, (int)NSMaxRange(range));
    int position = (int)range.location;
    gtk_editable_insert_text(editable, text.UTF8String, -1, &position);
#endif
}

static NSRange field_selection(NSTextField *field) {
#ifdef _WIN32
    DWORD from = 0, to = 0;
    SendMessageW(_cr_win32_view([field _peer])->hwnd, EM_GETSEL, (WPARAM)&from, (LPARAM)&to);
    return NSMakeRange(from, to - from);
#else
    GtkEditable *editable = GTK_EDITABLE(_cr_gtk_edit_target([field _gtkWidget]));
    int start = 0, end = 0;
    if (!gtk_editable_get_selection_bounds(editable, &start, &end)) start = end = gtk_editable_get_position(editable);
    return NSMakeRange((NSUInteger)start, (NSUInteger)(end - start));
#endif
}

/* Control+Z (redo: Control+Shift+Z, or Control+Y when `y`) pressed while the field has the keyboard */
static void press_undo_key(NSWindow *window, NSTextField *field, BOOL redo, BOOL y) {
#ifdef _WIN32
    (void)window;
    BYTE state[256] = { 0 };
    state[VK_CONTROL] = 0x80;
    if (redo && !y) state[VK_SHIFT] = 0x80;
    SetKeyboardState(state);
    HWND edit = _cr_win32_view([field _peer])->hwnd;
    WPARAM key = y ? 'Y' : 'Z';
    LPARAM lparam = 1 | ((LPARAM)MapVirtualKeyW((UINT)key, MAPVK_VK_TO_VSC) << 16);
    PostMessageW(edit, WM_KEYDOWN, key, lparam);
    PostMessageW(edit, WM_KEYUP, key, lparam | (LPARAM)0xC0000000);
    pass();
    memset(state, 0, sizeof(state));
    SetKeyboardState(state);
#else
    (void)field;
    guint keyval = y ? GDK_KEY_y : (redo ? GDK_KEY_Z : GDK_KEY_z);
    ASSERT_TRUE(_cr_gtk_test_window_key([window _gtkWindowWidget], keyval, y ? 29 : 52,
                                        GDK_CONTROL_MASK | (redo && !y ? GDK_SHIFT_MASK : 0)));
    pass();
#endif
}

static void test_undo_typing_in_a_field(void) {
    NSWindow *window = nil;
    NSTextField *field = edited_field(&window, @"hello");
    UndoFieldDelegate *delegate = [[UndoFieldDelegate alloc] init];
    field.delegate = delegate;
    NSUndoManager *um = window.undoManager;
    ASSERT_TRUE(!um.canUndo);
    ASSERT_TRUE(_CRTargetForAction(@selector(undo:), field) == window);
    ASSERT_TRUE(_CRTargetForAction(@selector(redo:), field) == window);

    /* typed one after the other: one step */
    user_replaces(field, NSMakeRange(5, 0), @" ");
    pass();
    user_replaces(field, NSMakeRange(6, 0), @"w");
    pass();
    user_replaces(field, NSMakeRange(7, 0), @"o");
    pass();
    ASSERT_STR_EQ(field.stringValue.UTF8String, "hello wo");
    ASSERT_TRUE(um.canUndo);
    ASSERT_STR_EQ(um.undoActionName.UTF8String, "Typing");
    /* a paste over a selection: a step of its own */
    user_replaces(field, NSMakeRange(0, 5), @"HELLO");
    pass();
    ASSERT_STR_EQ(field.stringValue.UTF8String, "HELLO wo");

    int changes = delegate.changes;
    [(id)window undo:nil];
    ASSERT_STR_EQ(field.stringValue.UTF8String, "hello wo");
    ASSERT_EQ(delegate.changes, changes + 1);
    NSRange selected = field_selection(field); /* what came back */
    ASSERT_EQ(selected.location, 0);
    ASSERT_EQ(selected.length, 5);
    [(id)window undo:nil];
    ASSERT_STR_EQ(field.stringValue.UTF8String, "hello");
    selected = field_selection(field);
    ASSERT_EQ(selected.location, 5);
    ASSERT_EQ(selected.length, 0);
    ASSERT_TRUE(!um.canUndo);
    ASSERT_TRUE(um.canRedo);
    ASSERT_STR_EQ(um.redoActionName.UTF8String, "Typing");

    [(id)window redo:nil];
    ASSERT_STR_EQ(field.stringValue.UTF8String, "hello wo");
    [(id)window redo:nil];
    ASSERT_STR_EQ(field.stringValue.UTF8String, "HELLO wo");
    ASSERT_TRUE(!um.canRedo);
    [(id)window undo:nil];
    ASSERT_STR_EQ(field.stringValue.UTF8String, "hello wo");

    /* a new change ends what could be redone; the program's text ends all of it */
    user_replaces(field, NSMakeRange(8, 0), @"r");
    pass();
    ASSERT_TRUE(!um.canRedo);
    ASSERT_TRUE(um.canUndo);
    field.stringValue = @"set";
    ASSERT_TRUE(!um.canUndo && !um.canRedo);

    /* the end of the edit ends it too (as AppKit's field editor does) */
    user_replaces(field, NSMakeRange(3, 0), @"s");
    pass();
    ASSERT_TRUE(um.canUndo);
    [window makeFirstResponder:nil];
    pass();
    ASSERT_TRUE(!um.canUndo);
    field.delegate = nil;
    [window close];
    pass();
}

static void test_undo_keys_in_a_field(void) {
    NSWindow *window = nil;
    NSTextField *field = edited_field(&window, @"abc");
    user_replaces(field, NSMakeRange(3, 0), @"d");
    pass();
    ASSERT_STR_EQ(field.stringValue.UTF8String, "abcd");
    press_undo_key(window, field, NO, NO);
    ASSERT_STR_EQ(field.stringValue.UTF8String, "abc");
    press_undo_key(window, field, YES, NO);
    ASSERT_STR_EQ(field.stringValue.UTF8String, "abcd");
    press_undo_key(window, field, NO, NO);
    ASSERT_STR_EQ(field.stringValue.UTF8String, "abc");
    press_undo_key(window, field, YES, YES);
    ASSERT_STR_EQ(field.stringValue.UTF8String, "abcd");
    /* nothing left to redo: the key does nothing else (the field's own undo does not run either) */
    press_undo_key(window, field, YES, YES);
    ASSERT_STR_EQ(field.stringValue.UTF8String, "abcd");
    [window close];
    pass();
}

void run_undo_tests(void) {
    RUN_TEST(test_undo_registrations_of_one_pass_are_one_step);
    RUN_TEST(test_undo_redo_runs_a_group_as_one_step);
    RUN_TEST(test_undo_in_the_pass_of_the_registration_closes_the_group);
    RUN_TEST(test_undo_new_action_clears_what_could_be_redone);
    RUN_TEST(test_undo_explicit_groups);
    RUN_TEST(test_undo_registration_needs_a_group_without_groups_by_event);
    RUN_TEST(test_undo_action_name_after_and_before_the_registration);
    RUN_TEST(test_undo_name_applies_while_the_group_is_open);
    RUN_TEST(test_undo_redo_step_has_the_name_of_the_undo_step);
    RUN_TEST(test_undo_name_set_while_undoing_names_the_redo_step);
    RUN_TEST(test_undo_levels_of_undo);
    RUN_TEST(test_undo_remove_all_actions_with_target);
    RUN_TEST(test_undo_discardable_and_disabled_registration);
    RUN_TEST(test_undo_every_window_has_its_own_manager);
    RUN_TEST(test_undo_window_delegate_is_asked_for_the_manager);
    RUN_TEST(test_undo_delegate_without_a_manager_leaves_it_to_the_window);
    RUN_TEST(test_undo_window_made_before_the_delegate_keeps_its_manager);
    RUN_TEST(test_undo_responder_chain_leads_to_the_window);
    RUN_TEST(test_undo_edit_menu_items_say_what_they_do);
    RUN_TEST(test_undo_typing_in_a_field);
    RUN_TEST(test_undo_keys_in_a_field);
}
