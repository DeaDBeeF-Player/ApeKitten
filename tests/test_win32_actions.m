/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The keyboard layout and shortcuts, Escape, the application's and the Edit menu's actions, the delegate calls which
 * go with them, the selection of a focused text field and what a popover takes from its controller. None of these tests
 * touches the clipboard.
 */
#ifdef _WIN32

#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#import "win32/test_layout.h"
#import "test_harness.h"
#undef interface

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

static void pump(void) {
    _CRPlatformPumpMainLoop(50);
}

/* --- Layouts --- */

static BOOL g_russian;

/* As ToUnicode: the letters, digits, space and punctuation, with Shift, Caps Lock and Control */
static int translate(UINT virtualKey, UINT scanCode, const BYTE *state, WCHAR *text, int size) {
    (void)scanCode;
    if (size < 1) return 0;
    BOOL shift = (state[VK_SHIFT] & 0x80) != 0;
    BOOL control = (state[VK_CONTROL] & 0x80) != 0;
    if (virtualKey >= 'A' && virtualKey <= 'Z') {
        if (control) {
            text[0] = (WCHAR)(virtualKey - 'A' + 1);
            return 1;
        }
        BOOL upper = shift != ((state[VK_CAPITAL] & 1) != 0);
        if (g_russian) {
            WCHAR c = L"фисвуапршолдьтщзйкыегмцчня"[virtualKey - 'A'];
            text[0] = upper ? (WCHAR)(c - 0x20) : c;
        } else {
            text[0] = (WCHAR)(upper ? virtualKey : virtualKey - 'A' + 'a');
        }
        return 1;
    }
    if (control) return 0;
    if (virtualKey >= '0' && virtualKey <= '9') {
        text[0] = shift ? (WCHAR)")!@#$%^&*("[virtualKey - '0'] : (WCHAR)virtualKey;
        return 1;
    }
    if (virtualKey == VK_SPACE) {
        text[0] = ' ';
        return 1;
    }
    static const struct { UINT virtualKey; char plain, shifted; WCHAR russian; } punctuation[] = {
        { VK_OEM_1, ';', ':', L'ж' }, { VK_OEM_PLUS, '=', '+', 0 }, { VK_OEM_COMMA, ',', '<', L'б' },
        { VK_OEM_MINUS, '-', '_', 0 }, { VK_OEM_PERIOD, '.', '>', L'ю' }, { VK_OEM_2, '/', '?', 0 },
        { VK_OEM_3, '`', '~', L'ё' }, { VK_OEM_4, '[', '{', L'х' }, { VK_OEM_5, '\\', '|', 0 },
        { VK_OEM_6, ']', '}', L'ъ' }, { VK_OEM_7, '\'', '"', L'э' },
    };
    for (size_t i = 0; i < sizeof(punctuation) / sizeof(punctuation[0]); i++) {
        if (punctuation[i].virtualKey != virtualKey) continue;
        if (g_russian && punctuation[i].russian) text[0] = punctuation[i].russian;
        else text[0] = (WCHAR)(shift ? punctuation[i].shifted : punctuation[i].plain);
        return 1;
    }
    return 0;
}

void cr_test_use_us_layout(void) {
    g_russian = NO;
    _cr_win32_layout_translate = translate;
}

void cr_test_use_russian_layout(void) {
    g_russian = YES;
    _cr_win32_layout_translate = translate;
}

/* --- Helpers --- */

@interface CRActionView : NSView {
@public
    int downs;
    NSString *characters, *ignoring;
    unsigned short keyCode;
    BOOL focusable, refuses, decides;
}
@end

@implementation CRActionView
- (BOOL)acceptsFirstResponder { return focusable; }
- (void)keyDown:(NSEvent *)event {
    downs++;
    characters = event.characters;
    ignoring = event.charactersIgnoringModifiers;
    keyCode = event.keyCode;
    [super keyDown:event];
}
- (BOOL)validateProposedFirstResponder:(NSResponder *)responder forEvent:(NSEvent *)event {
    if (refuses) return NO;
    if (decides) return YES;
    return [super validateProposedFirstResponder:responder forEvent:event];
}
@end

#define CRActionTarget CRMenuActionTarget /* (test_win32_controls.m has one of that name) */

@interface CRActionTarget : NSResponder <NSApplicationDelegate> {
@public
    int performed, cancelled;
    NSArray<NSString *> *opened;
    NSMutableString *value;
}
@end

@implementation CRActionTarget
- (void)perform:(id)sender { (void)sender; performed++; }
- (void)notified:(NSNotification *)note { [value appendFormat:@"%@;", [note.name substringFromIndex:9]]; }
- (void)application:(NSApplication *)sender openFiles:(NSArray<NSString *> *)filenames {
    (void)sender;
    opened = filenames;
}
@end

@interface CRCancelView : CRActionView {
@public
    int cancelled;
}
- (void)cancelOperation:(id)sender;
@end

@implementation CRCancelView
- (void)cancelOperation:(id)sender { (void)sender; cancelled++; }
@end

@interface NSApplication (CRLaunchFilesOfTests)
- (void)_crOpenArguments:(NSArray<NSString *> *)arguments;
@end

static NSWindow *new_window(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable |
                                                             NSWindowStyleMaskMiniaturizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    return window;
}

static void show(NSWindow *window) {
    [window makeKeyAndOrderFront:nil];
    pump();
}

static void hold(int virtualKey) {
    BYTE state[256] = { 0 };
    if (virtualKey) state[virtualKey] = 0x80;
    SetKeyboardState(state);
}

static void key(HWND hwnd, int virtualKey) {
    LPARAM lparam = 1 | ((LPARAM)MapVirtualKeyW((UINT)virtualKey, MAPVK_VK_TO_VSC) << 16);
    PostMessageW(hwnd, WM_KEYDOWN, (WPARAM)virtualKey, lparam);
    PostMessageW(hwnd, WM_KEYUP, (WPARAM)virtualKey, lparam | (LPARAM)0xC0000000);
    pump();
}

static NSMenu *menu_with(NSString *equivalent, id target) {
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"main"];
    NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:@"File" action:NULL keyEquivalent:@""];
    NSMenu *file = [[NSMenu alloc] initWithTitle:@"File"];
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Do" action:@selector(perform:) keyEquivalent:equivalent];
    item.keyEquivalentModifierMask = NSEventModifierFlagControl; /* (the default, Command, is the Windows key) */
    item.target = target;
    [file addItem:item];
    top.submenu = file;
    [main addItem:top];
    return main;
}

static BOOL all_selected(NSTextField *field) {
    _CRWin32Control *control = (_CRWin32Control *)_cr_win32_view([field _peer]);
    DWORD from = 1, to = 0;
    SendMessageW(control->hwnd, EM_GETSEL, (WPARAM)&from, (LPARAM)&to);
    return from == 0 && to == (DWORD)field.stringValue.length;
}

/* --- Keyboard layouts --- */

static void test_shortcuts_with_russian_layout(void) {
    NSWindow *window = new_window();
    CRActionView *view = [[CRActionView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    view->focusable = YES;
    window.contentView = view;
    show(window);
    ASSERT_TRUE([window makeFirstResponder:view]);
    HWND hwnd = _cr_win32_window_hwnd(window);
    CRActionTarget *target = [[CRActionTarget alloc] init];
    cr_test_use_russian_layout();
    hold(0);
    key(hwnd, 'K'); /* typing is the layout's */
    NSString *typed = view->characters;
    NSApp.mainMenu = menu_with(@"k", target);
    hold(VK_CONTROL);
    key(hwnd, 'K');
    NSApp.mainMenu = menu_with(@",", target);
    key(hwnd, VK_OEM_COMMA);
    NSApp.mainMenu = nil;
    key(hwnd, 'A'); /* what nobody has as a shortcut reaches the view as the Latin key */
    hold(0);
    NSString *chord = view->characters;
    cr_test_use_us_layout();
    [window close];
    pump();
    ASSERT_STR_EQ(typed.UTF8String, "л");
    ASSERT_EQ(target->performed, 2);
    ASSERT_EQ([chord characterAtIndex:0], 1); /* Control makes a control character of a letter */
}

/* With Control held on a Cyrillic layout the key event is what the layout types, as on macOS: charactersIgnoringModifiers
   is the Cyrillic letter, characters the control character of the key's place, keyCode the physical key; the shortcut
   of a menu item is still found by the Latin letter of that place (N198h) */
static void test_russian_layout_control_key_event(void) {
    NSWindow *window = new_window();
    CRActionView *view = [[CRActionView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    view->focusable = YES;
    window.contentView = view;
    show(window);
    ASSERT_TRUE([window makeFirstResponder:view]);
    HWND hwnd = _cr_win32_window_hwnd(window);
    CRActionTarget *target = [[CRActionTarget alloc] init];
    cr_test_use_russian_layout();
    hold(VK_CONTROL);
    key(hwnd, 'A');
    NSString *characters = view->characters, *ignoring = view->ignoring;
    unsigned short code = view->keyCode;
    int downs = view->downs;
    NSApp.mainMenu = menu_with(@"a", target);
    key(hwnd, 'A');
    NSApp.mainMenu = nil;
    hold(0);
    cr_test_use_us_layout();
    [window close];
    pump();
    ASSERT_EQ(downs, 1);
    ASSERT_EQ(characters.length, 1);
    ASSERT_EQ([characters characterAtIndex:0], 1);
    ASSERT_EQ(ignoring.length, 1);
    ASSERT_EQ([ignoring characterAtIndex:0], 0x444); /* ф */
    ASSERT_EQ(code, 0x00);                           /* kVK_ANSI_A */
    ASSERT_EQ(target->performed, 1);
    ASSERT_EQ(view->downs, 1); /* the shortcut did not reach the view */
}

static void test_shortcut_key_of_layouts(void) {
    NSEventModifierFlags command = NSEventModifierFlagControl, shift = command | NSEventModifierFlagShift;
    ASSERT_EQ(_cr_win32_shortcut_key(0x444, 'A', command), 'a');
    ASSERT_EQ(_cr_win32_shortcut_key(0x424, 'A', shift), 'A');
    ASSERT_EQ(_cr_win32_shortcut_key(0x431, VK_OEM_COMMA, command), ',');
    /* typing, and Latin letters of other layouts (AZERTY, German), stay as they are */
    ASSERT_EQ(_cr_win32_shortcut_key(0x444, 'A', 0), 0x444);
    ASSERT_EQ(_cr_win32_shortcut_key('q', 'A', command), 'q');
    ASSERT_EQ(_cr_win32_shortcut_key(0x00F6, VK_OEM_3, command), 0x00F6);
    ASSERT_EQ(_cr_win32_shortcut_key(CRKeyReturn, VK_RETURN, command), CRKeyReturn);
}

/* --- Escape --- */

static void test_unhandled_escape_reaches_key_down_once(void) {
    NSWindow *window = new_window();
    CRActionView *view = [[CRActionView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    view->focusable = YES;
    window.contentView = view;
    show(window);
    ASSERT_TRUE([window makeFirstResponder:view]);
    hold(0);
    key(_cr_win32_window_hwnd(window), VK_ESCAPE);
    int plain = view->downs;

    CRCancelView *cancel = [[CRCancelView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    cancel->focusable = YES;
    window.contentView = cancel;
    pump();
    [window makeFirstResponder:cancel];
    key(_cr_win32_window_hwnd(window), VK_ESCAPE);
    [window close];
    pump();
    ASSERT_EQ(plain, 1);
    ASSERT_EQ(cancel->downs, 1);
    ASSERT_EQ(cancel->cancelled, 1);
}

/* --- Menu actions --- */

static void append(CRActionTarget *target, NSUndoManager *um, NSString *text) {
    NSString *before = [target->value copy];
    [target->value appendString:text];
    [um registerUndoWithTarget:target handler:^(id t) {
        CRActionTarget *owner = t;
        NSString *suffix = [owner->value substringFromIndex:before.length];
        [owner->value setString:before];
        [um registerUndoWithTarget:owner handler:^(id again) {
            append(again, um, suffix);
        }];
    }];
}

/* The View menu's "Enter Full Screen" says "Exit Full Screen" while the window fills the screen */
static void test_full_screen_item_changes_its_title(void) {
    NSWindow *window = new_window();
    show(window);
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Enter Full Screen" action:NSSelectorFromString(@"toggleFullScreen:")
                                           keyEquivalent:@""];
    _CRMenuItemValidate(item, nil);
    ASSERT_TRUE(item.enabled);
    ASSERT_STR_EQ(item.title.UTF8String, "Enter Full Screen");
    [NSApp sendAction:item.action to:nil from:item];
    pump();
    _CRMenuItemValidate(item, nil);
    ASSERT_STR_EQ(item.title.UTF8String, "Exit Full Screen");
    [NSApp sendAction:item.action to:nil from:item];
    pump();
    _CRMenuItemValidate(item, nil);
    ASSERT_STR_EQ(item.title.UTF8String, "Enter Full Screen");
    [window close];
    pump();
}

static void test_undo_and_redo_of_the_window(void) {
    NSWindow *window = new_window();
    show(window);
    NSUndoManager *um = window.undoManager;
    [um removeAllActions];
    CRActionTarget *target = [[CRActionTarget alloc] init];
    target->value = [NSMutableString string];
    NSMenuItem *undo = [[NSMenuItem alloc] initWithTitle:@"Undo" action:NSSelectorFromString(@"undo:") keyEquivalent:@""];
    NSMenuItem *redo = [[NSMenuItem alloc] initWithTitle:@"Redo" action:NSSelectorFromString(@"redo:") keyEquivalent:@""];
    _CRMenuItemValidate(undo, nil);
    BOOL emptyDisabled = !undo.enabled;
    /* each edit is an event of its own: one undo step (the run loop ends a group) */
    append(target, um, @"a");
    pump();
    append(target, um, @"b");
    pump();
    _CRMenuItemValidate(undo, nil);
    _CRMenuItemValidate(redo, nil);
    BOOL afterEdit = undo.enabled && !redo.enabled;
    BOOL sent = [NSApp sendAction:undo.action to:nil from:undo];
    [NSApp sendAction:undo.action to:nil from:undo];
    NSString *undone = [target->value copy];
    [NSApp sendAction:redo.action to:nil from:redo];
    BOOL canRedoMore = um.canRedo;
    [NSApp sendAction:redo.action to:nil from:redo];
    NSString *redone = [target->value copy];
    [um removeAllActions];
    [window close];
    pump();
    ASSERT_TRUE(emptyDisabled && afterEdit && sent && canRedoMore);
    ASSERT_STR_EQ(undone.UTF8String, "");
    ASSERT_STR_EQ(redone.UTF8String, "ab");
}

static void test_hide_unhide_and_arrange(void) {
    NSWindow *back = new_window(), *front = new_window();
    show(back);
    show(front);
    HWND below = _cr_win32_window_hwnd(back), above = _cr_win32_window_hwnd(front);
    ASSERT_TRUE([NSApp targetForAction:@selector(hide:)] != nil);
    ASSERT_TRUE([NSApp targetForAction:@selector(arrangeInFront:)] == NSApp);

    [NSApp arrangeInFront:nil];
    pump();
    BOOL above_first = NO;
    for (HWND h = GetWindow(above, GW_HWNDNEXT); h; h = GetWindow(h, GW_HWNDNEXT)) {
        if (h == below) above_first = YES;
    }

    [NSApp hideOtherApplications:nil]; /* leaves this program's */
    pump();
    BOOL kept = !IsIconic(below) && !IsIconic(above);
    [NSApp unhideAllApplications:nil];

    [NSApp hide:nil];
    pump();
    BOOL hidden = IsIconic(below) && IsIconic(above) && NSApp.hidden;
    [NSApp unhide:nil];
    pump();
    BOOL shown = !IsIconic(below) && !IsIconic(above) && !NSApp.hidden;
    [back close];
    [front close];
    pump();
    ASSERT_TRUE(above_first);
    ASSERT_TRUE(kept);
    ASSERT_TRUE(hidden);
    ASSERT_TRUE(shown);
}

/* --- Delegate calls --- */

static void test_files_of_the_command_line(void) {
    CRActionTarget *delegate = [[CRActionTarget alloc] init];
    WCHAR wide[MAX_PATH];
    GetModuleFileNameW(NULL, wide, MAX_PATH);
    char program[MAX_PATH * 4];
    WideCharToMultiByte(CP_UTF8, 0, wide, -1, program, sizeof(program), NULL, NULL);
    NSString *file = [NSString stringWithUTF8String:program];
    id<NSApplicationDelegate> before = NSApp.delegate;
    NSApp.delegate = delegate;
    [NSApp _crOpenArguments:@[ @"-setting", @"value", @"--option=1", @"no such file" ]];
    BOOL none = delegate->opened == nil;
    [NSApp _crOpenArguments:@[ @"--option", file, @"no such file" ]];
    NSApp.delegate = before;
    ASSERT_TRUE(none);
    ASSERT_EQ(delegate->opened.count, 1);
    ASSERT_STR_EQ(delegate->opened.firstObject.UTF8String, file.UTF8String);
}

static void click(NSWindow *window) {
    double scale = window.backingScaleFactor;
    LPARAM at = MAKELPARAM((int)(50 * scale), (int)(50 * scale));
    PostMessageW(_cr_win32_window_hwnd(window), WM_LBUTTONDOWN, MK_LBUTTON, at);
    PostMessageW(_cr_win32_window_hwnd(window), WM_LBUTTONUP, 0, at);
    pump();
}

static void test_proposed_first_responder(void) {
    NSWindow *window = new_window();
    CRActionView *content = [[CRActionView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    CRActionView *child = [[CRActionView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    child->focusable = YES;
    window.contentView = content;
    [content addSubview:child];
    show(window);
    [window makeFirstResponder:nil];
    content->refuses = YES;
    click(window);
    BOOL refused = window.firstResponder != child;
    child->decides = YES; /* the view asked first answers for those around it */
    click(window);
    BOOL taken = window.firstResponder == child;
    [window close];
    pump();
    ASSERT_TRUE(refused);
    ASSERT_TRUE(taken);
}

/* --- Text fields and popovers --- */

static void test_field_focused_on_show_selects_its_text(void) {
    for (int way = 0; way < 3; way++) {
        NSWindow *window = new_window();
        NSTextField *field = [NSTextField textFieldWithString:@"hello"];
        field.frame = NSMakeRect(10, 10, 100, 24);
        [window.contentView addSubview:field];
        if (way == 1) window.initialFirstResponder = field;
        if (way == 2) [window makeFirstResponder:field];
        show(window);
        pump();
        BOOL focused = window.firstResponder == field;
        BOOL selected = focused && all_selected(field);
        [window close];
        pump();
        ASSERT_TRUE(focused);
        ASSERT_TRUE(selected);
    }
}

/* A window which names no first responder gives the focus to the first view of its key view loop: the search field
   above a list, also while the window is still settling its size and the field overlaps the top of the list a little
   (the list is left of it) */
static void test_first_key_view_is_the_field_above_a_list(void) {
    NSWindow *window = new_window();
    NSTextField *field = [NSTextField textFieldWithString:@""];
    field.frame = NSMakeRect(11, 142, 270, 22);
    CRActionView *list = [[CRActionView alloc] initWithFrame:NSMakeRect(0, 0, 300, 145)];
    list->focusable = YES;
    [window.contentView addSubview:field];
    [window.contentView addSubview:list];
    show(window);
    pump();
    BOOL focused = window.firstResponder == field;
    [window close];
    pump();
    ASSERT_TRUE(focused);
}

static void test_popover_preferred_size_and_notifications(void) {
    NSWindow *window = new_window();
    show(window);
    NSViewController *controller = [[NSViewController alloc] init];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 50)];
    NSTextField *field = [NSTextField textFieldWithString:@"hello"];
    field.frame = NSMakeRect(10, 10, 80, 24);
    [content addSubview:field];
    controller.view = content;
    controller.preferredContentSize = NSMakeSize(160, 80);
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    popover.behavior = NSPopoverBehaviorTransient;

    NSMutableString *log = [NSMutableString string];
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    NSArray<NSString *> *names = @[ NSPopoverWillShowNotification, NSPopoverDidShowNotification,
                                    NSPopoverWillCloseNotification, NSPopoverDidCloseNotification ];
    CRActionTarget *observer = [[CRActionTarget alloc] init];
    observer->value = log;
    for (NSString *name in names) {
        [center addObserver:observer selector:@selector(notified:) name:name object:popover];
    }
    [popover showRelativeToRect:NSMakeRect(140, 60, 20, 20) ofView:window.contentView preferredEdge:NSRectEdgeMaxY];
    pump();
    BOOL preferred = NSEqualSizes(content.frame.size, NSMakeSize(160, 80)) &&
                     NSEqualSizes(popover.contentSize, NSMakeSize(160, 80));
    BOOL selected = content.window.firstResponder == field && all_selected(field);
    controller.preferredContentSize = NSMakeSize(180, 90);
    pump();
    BOOL resized = NSEqualSizes(content.frame.size, NSMakeSize(180, 90));
    [popover close];
    [center removeObserver:observer];
    [window close];
    pump();
    ASSERT_TRUE(preferred);
    ASSERT_TRUE(selected);
    ASSERT_TRUE(resized);
    ASSERT_STR_EQ(log.UTF8String, "WillShowNotification;DidShowNotification;WillCloseNotification;DidCloseNotification;");
}

void run_win32_action_tests(void) {
    [NSApplication sharedApplication];
    RUN_TEST(test_shortcut_key_of_layouts);
    RUN_TEST(test_shortcuts_with_russian_layout);
    RUN_TEST(test_russian_layout_control_key_event);
    RUN_TEST(test_unhandled_escape_reaches_key_down_once);
    RUN_TEST(test_full_screen_item_changes_its_title);
    RUN_TEST(test_undo_and_redo_of_the_window);
    RUN_TEST(test_hide_unhide_and_arrange);
    RUN_TEST(test_files_of_the_command_line);
    RUN_TEST(test_proposed_first_responder);
    RUN_TEST(test_field_focused_on_show_selects_its_text);
    RUN_TEST(test_first_key_view_is_the_field_above_a_list);
    RUN_TEST(test_popover_preferred_size_and_notifications);
}

#endif /* _WIN32 */
