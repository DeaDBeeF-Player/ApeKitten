/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The edit of a plain text field (not a cell of a table) with real key presses and focus changes (GTK). What macOS does,
 * measured with key events sent to NSApp, for a text field in a window:
 *  - every edit ends with controlTextDidEndEditing: when the first responder changes (makeFirstResponder:, a click on
 *    another field, selectText:, Tab, Shift-Tab, Return), also when the text was not changed and the field was only
 *    focused; the movement is Tab 0x11, Shift-Tab 0x12, Return 0x10, otherwise 0; the delegate is asked
 *    textShouldEndEditing: only for a changed text, and the commands insertTab:, insertBacktab:, insertNewline: first;
 *  - the action goes out for Return only (also for an unchanged text), not for Tab or a lost focus, unless the cell
 *    sends it on the end of editing (sendsActionOnEndEditing): then for every end;
 *  - after Return the field is still the first responder: the next end is a new one (movement 0, no action);
 *  - Escape sends cancelOperation: and cancel: to the delegate, the text stays, nothing ends, no action;
 *  - making another application active, ordering the window out and closing it do not end the edit;
 *  - a field which is not editable has no edit to end;
 *  - a search field also sends the search which was not sent when the edit ends (a changed text), and Return sends the
 *    action once, twice when the text was changed; Escape clears a text (the action goes out twice), and is not used by an
 *    empty search field;
 *  - taking the field (or the view around it) out of the window ends the edit with movement 0.
 * Suite "fieldediting" (--suite=fieldediting). The same on Windows: test_win32_cell_editing.m.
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

@interface FEOwner : NSObject <NSTextFieldDelegate>
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@property (nonatomic) BOOL logsCommands;
@property (nonatomic) BOOL handlesCommands;   /* the delegate answers YES to every command */
@property (nonatomic) BOOL logsChanges;       /* controlTextDidChange: is logged ("change '<text>'") */
@property (nonatomic) BOOL vetoes;
@property (nonatomic) BOOL logsShouldBegin;   /* control:textShouldBeginEditing: is logged ("shouldBegin <text of the editor>") */
@property (nonatomic) BOOL beginVetoes;       /* ... and says no */
@end
@implementation FEOwner
- (instancetype)init {
    if ((self = [super init])) _log = [NSMutableArray array];
    return self;
}
- (NSString *)name:(id)field { return [(NSControl *)field identifier]; }
- (void)act:(NSTextField *)field { [self.log addObject:[NSString stringWithFormat:@"action %@", [self name:field]]]; }
- (void)controlTextDidBeginEditing:(NSNotification *)n { [self.log addObject:@"begin"]; }
- (void)controlTextDidEndEditing:(NSNotification *)n {
    [self.log addObject:[NSString stringWithFormat:@"end %@ %@", [self name:n.object], n.userInfo[NSTextMovementUserInfoKey]]];
}
- (BOOL)control:(NSControl *)c textShouldBeginEditing:(NSText *)editor {
    if (self.logsShouldBegin) [self.log addObject:[NSString stringWithFormat:@"shouldBegin %@", editor.string]];
    return !self.beginVetoes;
}
- (BOOL)control:(NSControl *)c textShouldEndEditing:(NSText *)editor {
    [self.log addObject:@"should"];
    return !self.vetoes;
}
- (BOOL)control:(NSControl *)c textView:(NSTextView *)tv doCommandBySelector:(SEL)command {
    if (self.logsCommands) [self.log addObject:[NSString stringWithFormat:@"cmd %@", NSStringFromSelector(command)]];
    return self.handlesCommands;
}
- (void)controlTextDidChange:(NSNotification *)n {
    if (self.logsChanges) [self.log addObject:[NSString stringWithFormat:@"change '%@'", [n.object stringValue]]];
}
@end

typedef struct {
    __unsafe_unretained NSWindow *window;
    __unsafe_unretained NSTextField *a, *b;
    __unsafe_unretained NSSearchField *search;
    __unsafe_unretained FEOwner *owner;
} FEFixture;

static NSMutableArray *g_keep;

static NSTextField *make_field(NSString *name, NSRect frame, FEOwner *owner, Class cls) {
    NSTextField *f = [[cls alloc] initWithFrame:frame];
    f.identifier = name;
    f.stringValue = @"old";
    f.delegate = owner;
    f.target = owner;
    f.action = @selector(act:);
    return f;
}

static FEFixture fixture(void) {
    [NSApplication sharedApplication];
    g_keep = [NSMutableArray array];
    FEOwner *owner = [FEOwner new];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSTextField *a = make_field(@"A", NSMakeRect(10, 160, 200, 24), owner, [NSTextField class]);
    NSTextField *b = make_field(@"B", NSMakeRect(10, 120, 200, 24), owner, [NSTextField class]);
    NSSearchField *s = (NSSearchField *)make_field(@"S", NSMakeRect(10, 80, 200, 24), owner, [NSSearchField class]);
    s.stringValue = @"";
    for (NSView *v in @[ a, b, s ]) [root addSubview:v];
    window.contentView = root;
    [g_keep addObjectsFromArray:@[ window, root, a, b, s, owner ]];
    [window makeKeyAndOrderFront:nil];
    _cr_gtk_test_window_focus_change([window _gtkWindowWidget], TRUE); /* (no window manager: a synthetic focus) */
    pump(60);
    [window makeFirstResponder:root];
    pump(20);
    [owner.log removeAllObjects]; /* (the window gave its first field the focus and took it away again) */
    FEFixture f = { window, a, b, s, owner };
    return f;
}

#define ASSERT_FE_LOG(f, expected) ASSERT_STR_EQ([[(f).owner.log componentsJoinedByString:@", "] UTF8String], expected)

static void focus(FEFixture f, NSView *field) {
    [f.window makeFirstResponder:field];
    pump(30);
    [f.owner.log removeAllObjects];
}

static void type(NSTextField *field, const char *text) {
    _cr_gtk_test_type_text([field _gtkWidget], text);
    pump(10);
}

/* Tab or Shift-Tab of the keyboard. GTK 3 moves the focus itself; GTK 4's test keys do not reach its focus navigation, so
   there the first responder is changed by hand, in the same turn of the main loop (the field knows by then which way the
   user was going). */
static void press_tab(FEFixture f, BOOL backward, NSView *from, NSView *to) {
    _cr_gtk_test_window_key([f.window _gtkWindowWidget], backward ? GDK_KEY_ISO_Left_Tab : GDK_KEY_Tab, 23,
                            backward ? GDK_SHIFT_MASK : 0);
    if (f.window.firstResponder == from) [f.window makeFirstResponder:to]; /* (GTK 4, or a key which kept the edit: no) */
    pump(30);
}

static void press_key(FEFixture f, guint keyval, guint keycode) {
    _cr_gtk_test_window_key([f.window _gtkWindowWidget], keyval, keycode, 0);
    pump(30);
}

/* Return in an entry is its "activate" signal (a binding of the entry, which the test keys of the window do not reach on
   GTK 4) */
static void press_return(NSTextField *field) {
    _cr_gtk_test_activate([field _gtkWidget]);
    pump(30);
}

static void test_a_focused_field_which_is_left_unchanged_ends_its_edit(void) {
    FEFixture f = fixture();
    focus(f, f.a);
    ASSERT_FE_LOG(f, ""); /* getting the focus tells nothing */
    [f.window makeFirstResponder:f.b];
    pump(30);
    ASSERT_FE_LOG(f, "end A 0"); /* once, with no action */
    /* the other ways of moving the first responder */
    [f.owner.log removeAllObjects];
    [f.window makeFirstResponder:f.window.contentView];
    pump(30);
    ASSERT_FE_LOG(f, "end B 0");
    [f.owner.log removeAllObjects];
    [f.a selectText:nil];
    pump(30);
    ASSERT_FE_LOG(f, "");
    [f.b selectText:nil];
    pump(30);
    ASSERT_FE_LOG(f, "end A 0");
    [f.window orderOut:nil];
}

static void test_a_changed_field_asks_the_delegate_and_ends_with_movement_0(void) {
    FEFixture f = fixture();
    focus(f, f.a);
    type(f.a, "x");
    [f.window makeFirstResponder:f.b];
    pump(30);
    ASSERT_FE_LOG(f, "begin, should, end A 0");
    ASSERT_STR_EQ([f.a.stringValue UTF8String], "oldx");
    /* typing sends no action (the field is not continuous) */
    ASSERT_TRUE(![f.a.cell sendsActionOnEndEditing]);
    [f.window orderOut:nil];
}

static void test_tab_and_shift_tab_end_with_their_movement_and_send_no_action(void) {
    FEFixture f = fixture();
    focus(f, f.a);
    press_tab(f, NO, f.a, f.b);
    ASSERT_TRUE(f.window.firstResponder == f.b);
    ASSERT_FE_LOG(f, "end A 17");
    [f.owner.log removeAllObjects];
    press_tab(f, YES, f.b, f.a);
    ASSERT_TRUE(f.window.firstResponder == f.a);
    ASSERT_FE_LOG(f, "end B 18");
    /* a changed text asks the delegate first; the command is offered before that */
    [f.owner.log removeAllObjects];
    f.owner.logsCommands = YES;
    type(f.a, "x");
    press_tab(f, NO, f.a, f.b);
    ASSERT_FE_LOG(f, "begin, cmd insertTab:, should, end A 17");
    f.owner.logsCommands = NO;
    /* the delegate keeps the edit going: the focus stays */
    [f.owner.log removeAllObjects];
    focus(f, f.a);
    type(f.a, "y");
    f.owner.vetoes = YES;
    [f.owner.log removeAllObjects];
    press_key(f, GDK_KEY_Tab, 23);
    ASSERT_TRUE(f.window.firstResponder == f.a);
    ASSERT_FE_LOG(f, "should");
    f.owner.vetoes = NO;
    [f.window orderOut:nil];
}

static void test_return_sends_the_action_once_and_the_field_stays_the_responder(void) {
    FEFixture f = fixture();
    focus(f, f.a);
    press_return(f.a);
    ASSERT_FE_LOG(f, "end A 16, action A"); /* unchanged: the same */
    ASSERT_TRUE(f.window.firstResponder == f.a);
    /* the next end is a new one, without an action */
    [f.owner.log removeAllObjects];
    [f.window makeFirstResponder:f.b];
    pump(30);
    ASSERT_FE_LOG(f, "end A 0");
    focus(f, f.a);
    type(f.a, "x");
    press_return(f.a);
    ASSERT_FE_LOG(f, "begin, should, end A 16, action A");
    [f.owner.log removeAllObjects];
    [f.window makeFirstResponder:f.b];
    pump(30);
    ASSERT_FE_LOG(f, "end A 0"); /* (no second action, no second question: the text was not changed since) */
    [f.window orderOut:nil];
}

static void test_escape_ends_nothing_and_keeps_the_text(void) {
    FEFixture f = fixture();
    f.owner.logsCommands = YES;
    focus(f, f.a);
    press_key(f, GDK_KEY_Escape, 9);
    ASSERT_FE_LOG(f, "cmd cancelOperation:, cmd cancel:");
    [f.owner.log removeAllObjects];
    type(f.a, "x");
    press_key(f, GDK_KEY_Escape, 9);
    ASSERT_FE_LOG(f, "begin, cmd cancelOperation:, cmd cancel:");
    ASSERT_STR_EQ([f.a.stringValue UTF8String], "oldx"); /* not put back */
    ASSERT_TRUE(f.window.firstResponder == f.a);
    /* the end comes later, with the focus */
    f.owner.logsCommands = NO;
    [f.owner.log removeAllObjects];
    [f.window makeFirstResponder:f.b];
    pump(30);
    ASSERT_FE_LOG(f, "should, end A 0");
    [f.window orderOut:nil];
}

static void test_the_window_going_away_does_not_end_the_edit(void) {
    FEFixture f = fixture();
    focus(f, f.a);
    type(f.a, "x");
    [f.owner.log removeAllObjects];
    /* another window is key (GTK 3 only: GTK 4 has no way to send the focus change) */
    if (_cr_gtk_test_window_focus_change([f.window _gtkWindowWidget], FALSE)) {
        pump(30);
        ASSERT_FE_LOG(f, "");
        ASSERT_TRUE(f.window.firstResponder == f.a);
        _cr_gtk_test_window_focus_change([f.window _gtkWindowWidget], TRUE);
        pump(30);
        ASSERT_FE_LOG(f, "");
        ASSERT_TRUE(f.window.firstResponder == f.a);
    }
    [f.window orderOut:nil];
    pump(30);
    ASSERT_FE_LOG(f, "");
    [f.window close];
    pump(30);
    ASSERT_FE_LOG(f, "");
}

static void test_a_focus_moved_by_the_program_and_then_the_window_closing_ends_once(void) {
    FEFixture f = fixture();
    focus(f, f.a);
    [f.window makeFirstResponder:f.b];
    pump(30);
    [f.window close];
    pump(30);
    ASSERT_FE_LOG(f, "end A 0");
}

static void test_sends_action_on_end_editing_sends_it_for_every_end(void) {
    FEFixture f = fixture();
    f.a.cell.sendsActionOnEndEditing = YES;
    focus(f, f.a);
    press_tab(f, NO, f.a, f.b);
    ASSERT_FE_LOG(f, "end A 17, action A");
    focus(f, f.a);
    [f.window makeFirstResponder:f.b];
    pump(30);
    ASSERT_FE_LOG(f, "end A 0, action A");
    focus(f, f.a);
    type(f.a, "x");
    press_return(f.a);
    [f.window makeFirstResponder:f.b];
    pump(30);
    ASSERT_FE_LOG(f, "begin, should, end A 16, action A, end A 0, action A");
    [f.window orderOut:nil];
}

/* Measured on macOS: control:textShouldBeginEditing: comes with the first change of an edit, before the text changes (the
   field editor holds the old text), then controlTextDidBeginEditing:. NO keeps the old text and the next change asks again. */
static void test_should_begin_editing_comes_before_the_first_change_and_may_refuse(void) {
    FEFixture f = fixture();
    f.owner.logsShouldBegin = YES;
    focus(f, f.a);
    ASSERT_FE_LOG(f, ""); /* the focus alone asks nothing */
    type(f.a, "x");
    ASSERT_FE_LOG(f, "shouldBegin old, begin");
    ASSERT_STR_EQ([f.a.stringValue UTF8String], "oldx");
    type(f.a, "y"); /* the edit has begun: no new question */
    ASSERT_FE_LOG(f, "shouldBegin old, begin");
    /* a refusal: the text stays, no beginning, and the next change asks again */
    focus(f, f.b);
    f.owner.beginVetoes = YES;
    type(f.b, "x");
    ASSERT_FE_LOG(f, "shouldBegin old");
    ASSERT_STR_EQ([f.b.stringValue UTF8String], "old");
    type(f.b, "z");
    ASSERT_FE_LOG(f, "shouldBegin old, shouldBegin old");
    ASSERT_STR_EQ([f.b.stringValue UTF8String], "old");
    f.owner.beginVetoes = NO;
    type(f.b, "w");
    ASSERT_FE_LOG(f, "shouldBegin old, shouldBegin old, shouldBegin old, begin");
    ASSERT_STR_EQ([f.b.stringValue UTF8String], "oldw");
    /* after the end of the edit the next one asks again, with the text as it is then */
    press_return(f.b);
    [f.owner.log removeAllObjects];
    type(f.b, "v");
    ASSERT_FE_LOG(f, "shouldBegin oldw, begin");
    [f.window orderOut:nil];
}

static void test_a_field_which_is_not_editable_has_no_edit(void) {
    FEFixture f = fixture();
    f.a.editable = NO;
    [f.window makeFirstResponder:f.a];
    pump(30);
    [f.window makeFirstResponder:f.b];
    pump(30);
    ASSERT_FE_LOG(f, "");
    [f.window orderOut:nil];
}

static void test_a_search_field_sends_the_search_when_its_edit_ends(void) {
    FEFixture f = fixture();
    focus(f, f.search);
    [f.window makeFirstResponder:f.a];
    pump(30);
    ASSERT_FE_LOG(f, "end S 0"); /* nothing typed: no search */
    focus(f, f.search);
    type((NSTextField *)f.search, "x");
    [f.window makeFirstResponder:f.a];
    pump(30);
    ASSERT_FE_LOG(f, "begin, should, end S 0, action S");
    pump(300); /* (the delayed search of the toolkit finds nothing to send any more) */
    ASSERT_FE_LOG(f, "begin, should, end S 0, action S");
    [f.window orderOut:nil];
}

static void test_return_in_a_search_field_sends_one_action_or_two(void) {
    FEFixture f = fixture();
    focus(f, f.search);
    _cr_gtk_test_activate([f.search _gtkWidget]);
    pump(30);
    ASSERT_FE_LOG(f, "end S 16, action S");
    ASSERT_TRUE(f.window.firstResponder == f.search);
    focus(f, f.search);
    type((NSTextField *)f.search, "x");
    _cr_gtk_test_activate([f.search _gtkWidget]);
    pump(30);
    ASSERT_FE_LOG(f, "begin, should, end S 16, action S, action S");
    [f.window orderOut:nil];
}

/* Measured on macOS: a field which is taken out of the window (or whose parent is) while it is edited ends its edit with
   movement 0, the window is the first responder. When the delegate does not agree the field goes too, without the end. */
static void test_removing_a_field_which_is_edited_ends_its_edit(void) {
    FEFixture f = fixture();
    focus(f, f.a);
    [f.a removeFromSuperview];
    ASSERT_FE_LOG(f, "end A 0"); /* unchanged, told at once */
    pump(30);
    ASSERT_FE_LOG(f, "end A 0");
    ASSERT_TRUE(f.window.firstResponder != f.a);

    focus(f, f.b);
    type(f.b, "x");
    [f.b removeFromSuperview];
    pump(30);
    ASSERT_FE_LOG(f, "begin, should, end B 0");
    ASSERT_STR_EQ([f.b.stringValue UTF8String], "oldx");

    focus(f, f.search);
    type((NSTextField *)f.search, "x");
    [f.search removeFromSuperview];
    pump(300);
    ASSERT_FE_LOG(f, "begin, should, end S 0, action S");
    [f.window orderOut:nil];

    /* the parent goes, by itself and as the content view of the window */
    for (int content = 0; content < 2; content++) {
        f = fixture();
        NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 50)];
        NSTextField *inner = make_field(@"I", NSMakeRect(10, 10, 200, 24), f.owner, [NSTextField class]);
        [box addSubview:inner];
        [f.window.contentView addSubview:box];
        pump(20);
        focus(f, inner);
        type(inner, "x");
        if (content) f.window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
        else [box removeFromSuperview];
        pump(30);
        ASSERT_FE_LOG(f, "begin, should, end I 0");
        [f.window orderOut:nil];
    }
}

static void test_removing_a_field_whose_delegate_keeps_the_edit_tells_no_end(void) {
    FEFixture f = fixture();
    focus(f, f.a);
    type(f.a, "x");
    f.owner.vetoes = YES;
    [f.a removeFromSuperview];
    pump(30);
    ASSERT_FE_LOG(f, "begin, should");
    ASSERT_TRUE(f.window.firstResponder != f.a);
    ASSERT_STR_EQ([f.a.stringValue UTF8String], "oldx");
    f.owner.vetoes = NO;
    [f.window orderOut:nil];
}

/* Measured on macOS: Escape in a search field with a text clears it. The delegate has cancelOperation: first; then the edit
   begins if it did not yet, the action goes out, the change is told, and the action goes out again. */
static void test_escape_clears_a_search_field_and_sends_the_action_twice(void) {
    FEFixture f = fixture();
    f.owner.logsCommands = YES;
    f.owner.logsChanges = YES;
    f.search.stringValue = @"old";
    focus(f, f.search);
    press_key(f, GDK_KEY_Escape, 9);
    ASSERT_FE_LOG(f, "cmd cancelOperation:, begin, action S, change '', action S");
    ASSERT_STR_EQ([f.search.stringValue UTF8String], "");
    ASSERT_TRUE(f.window.firstResponder == f.search);
    pump(300); /* (the delayed search of the toolkit sends nothing more) */
    ASSERT_FE_LOG(f, "cmd cancelOperation:, begin, action S, change '', action S");

    /* a text which was typed, in the same edit */
    [f.owner.log removeAllObjects];
    type((NSTextField *)f.search, "x");
    press_key(f, GDK_KEY_Escape, 9);
    ASSERT_FE_LOG(f, "change 'x', cmd cancelOperation:, action S, change '', action S");
    ASSERT_STR_EQ([f.search.stringValue UTF8String], "");

    /* the end comes with the focus, with no search left to send */
    [f.owner.log removeAllObjects];
    [f.window makeFirstResponder:f.a];
    pump(300);
    ASSERT_FE_LOG(f, "should, end S 0");
    [f.window orderOut:nil];
}

static void test_escape_in_a_search_field_can_be_undone(void) {
    FEFixture f = fixture();
    focus(f, f.search);
    type((NSTextField *)f.search, "x");
    press_key(f, GDK_KEY_Escape, 9);
    ASSERT_STR_EQ([f.search.stringValue UTF8String], "");
    ASSERT_TRUE(f.window.undoManager.canUndo);
    [f.window.undoManager undo];
    ASSERT_STR_EQ([f.search.stringValue UTF8String], "x");
    [f.window orderOut:nil];
}

/* An empty search field does not use Escape: it goes on to the Cancel button; with a text the field has it first */
static void test_escape_in_an_empty_search_field_goes_on(void) {
    FEFixture f = fixture();
    f.owner.logsCommands = YES;
    focus(f, f.search);
    press_key(f, GDK_KEY_Escape, 9);
    ASSERT_FE_LOG(f, "cmd cancelOperation:, cmd cancel:");
    f.owner.logsCommands = NO;
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:f.owner action:@selector(act:)];
    cancel.identifier = @"Cancel";
    cancel.keyEquivalent = @"\033";
    cancel.frame = NSMakeRect(10, 20, 100, 30);
    [f.window.contentView addSubview:cancel];
    f.search.stringValue = @"old";
    [f.owner.log removeAllObjects];
    press_key(f, GDK_KEY_Escape, 9);
    ASSERT_FE_LOG(f, "begin, action S, action S");
    [f.owner.log removeAllObjects];
    press_key(f, GDK_KEY_Escape, 9);
    pump(400); /* (GTK 4 activates a button after a timeout) */
    ASSERT_FE_LOG(f, "action Cancel");
    [f.window orderOut:nil];
}

static void test_escape_in_a_search_field_and_the_answers_of_the_delegate(void) {
    FEFixture f = fixture();
    f.owner.logsCommands = YES;
    f.owner.logsChanges = YES;
    f.search.stringValue = @"old";
    focus(f, f.search);
    f.owner.handlesCommands = YES;
    press_key(f, GDK_KEY_Escape, 9);
    ASSERT_FE_LOG(f, "cmd cancelOperation:"); /* it is the delegate's: the text stays */
    ASSERT_STR_EQ([f.search.stringValue UTF8String], "old");
    f.owner.handlesCommands = NO;
    /* a refused beginning of the edit does not keep the text: one action, no change told (as on macOS) */
    f.owner.logsShouldBegin = f.owner.beginVetoes = YES;
    [f.owner.log removeAllObjects];
    press_key(f, GDK_KEY_Escape, 9);
    ASSERT_FE_LOG(f, "cmd cancelOperation:, shouldBegin old, action S");
    ASSERT_STR_EQ([f.search.stringValue UTF8String], "");
    [f.window orderOut:nil];
}

void run_field_editing_tests(void) {
    RUN_TEST(test_a_focused_field_which_is_left_unchanged_ends_its_edit);
    RUN_TEST(test_a_changed_field_asks_the_delegate_and_ends_with_movement_0);
    RUN_TEST(test_tab_and_shift_tab_end_with_their_movement_and_send_no_action);
    RUN_TEST(test_return_sends_the_action_once_and_the_field_stays_the_responder);
    RUN_TEST(test_escape_ends_nothing_and_keeps_the_text);
    RUN_TEST(test_the_window_going_away_does_not_end_the_edit);
    RUN_TEST(test_a_focus_moved_by_the_program_and_then_the_window_closing_ends_once);
    RUN_TEST(test_sends_action_on_end_editing_sends_it_for_every_end);
    RUN_TEST(test_should_begin_editing_comes_before_the_first_change_and_may_refuse);
    RUN_TEST(test_a_field_which_is_not_editable_has_no_edit);
    RUN_TEST(test_a_search_field_sends_the_search_when_its_edit_ends);
    RUN_TEST(test_return_in_a_search_field_sends_one_action_or_two);
    RUN_TEST(test_removing_a_field_which_is_edited_ends_its_edit);
    RUN_TEST(test_removing_a_field_whose_delegate_keeps_the_edit_tells_no_end);
    RUN_TEST(test_escape_clears_a_search_field_and_sends_the_action_twice);
    RUN_TEST(test_escape_in_a_search_field_can_be_undone);
    RUN_TEST(test_escape_in_an_empty_search_field_goes_on);
    RUN_TEST(test_escape_in_a_search_field_and_the_answers_of_the_delegate);
}
