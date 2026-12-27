/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What the menus which ApeKitten draws tell a screen reader (_CRModernMenuReader.h), as a reader gets it: the test hears the
 * focus events of the toolkit (ATK) or the system (WinEvents), and asks the object of each for its name, role and states.
 * With ATK it drops the events which Orca drops (why_silent). On
 * Windows a stand-in keeps what is set (win32/accessible_names.h). The events are those of the user (menu_events.h), the
 * clock is the test's. Suite "modernreader", on Windows "modern_reader". GTK 4 has none of these menus.
 */
#import <Cocoa/Cocoa.h>
#import <AppKit/CRModernMenu.h>
#import "test_harness.h"
#include "menu_events.h"
#import "../ApeKitten/AppKit/_CRModernMenu.h"
#import "../ApeKitten/AppKit/_CRModernMenuController.h"
#import "../ApeKitten/AppKit/_CRWindow.h"
#import "../ApeKitten/AppKit/backend/_crb_accessible.h"
#import "../ApeKitten/AppKit/backend/_crb_app.h"
#ifdef _WIN32
#include "win32/accessible_names.h"
#ifndef ROLE_SYSTEM_MENUITEM /* (these are in oleacc.h, which Objective-C can't include) */
#define ROLE_SYSTEM_MENUITEM 0xc
#endif
#ifndef EVENT_OBJECT_LIVEREGIONCHANGED /* (since Windows 8) */
#define EVENT_OBJECT_LIVEREGIONCHANGED 0x8019
#endif
#ifndef STATE_SYSTEM_HASPOPUP
#define STATE_SYSTEM_HASPOPUP 0x40000000
#endif
#endif

#ifdef HAS_POPUPS

/* --- What is heard --- */

/* One text for each time the focus was told: the name, "[shortcut]", and " menu" (it has a submenu), " open", " checked",
   " mixed", " disabled"; "Search field". Anything else is "-", which is only noted as the last one: the toolkit tells the
   focus of its own widgets too. */
static NSMutableArray<NSString *> *g_heard;
static BOOL g_lastWasElsewhere;

static void hear(NSString *text) {
    g_lastWasElsewhere = [text isEqualToString:@"-"];
    /* (GTK tells the focus of the field as well when it gets it) */
    if ([text hasSuffix:@" field"] && [g_heard.lastObject isEqualToString:text]) return;
    if (!g_lastWasElsewhere) [g_heard addObject:text];
}

static NSString *describe(NSString *name, NSString *shortcut, BOOL menu, BOOL open, BOOL checked, BOOL mixed, BOOL disabled) {
    NSMutableString *text = [name mutableCopy];
    if (shortcut) [text appendFormat:@" [%@]", shortcut];
    if (menu) [text appendString:@" menu"];
    if (open) [text appendString:@" open"];
    if (checked) [text appendString:@" checked"];
    if (mixed) [text appendString:@" mixed"];
    if (disabled) [text appendString:@" disabled"];
    return text;
}

#ifdef _WIN32

static HWINEVENTHOOK g_hook;

static NSString *string_of(const wchar_t *text) {
    return text ? [NSString stringWithCharacters:(const unichar *)text length:wcslen(text)] : nil;
}

static NSString *text_of_window(HWND hwnd) {
    NSString *name = string_of(cr_test_annotated_name(hwnd));
    if (!name) return @"-";
    CRTestAnnotations all = cr_test_annotations(hwnd);
    if (all.role == 0) return [name stringByAppendingString:@" field"];
    if (all.role != ROLE_SYSTEM_MENUITEM || !(all.states & STATE_SYSTEM_FOCUSED)) return @"(wrong)";
    return describe(name, string_of(all.shortcut), all.states & STATE_SYSTEM_HASPOPUP, all.states & STATE_SYSTEM_EXPANDED,
                    all.states & STATE_SYSTEM_CHECKED, all.states & STATE_SYSTEM_MIXED, all.states & STATE_SYSTEM_UNAVAILABLE);
}

static void CALLBACK hears(HWINEVENTHOOK hook, DWORD event, HWND hwnd, LONG object, LONG child, DWORD thread, DWORD time) {
    (void)hook; (void)thread; (void)time;
    if (object != OBJID_CLIENT || child != CHILDID_SELF) return;
    if (event == EVENT_OBJECT_FOCUS) hear(text_of_window(hwnd));
    if (event == EVENT_OBJECT_LIVEREGIONCHANGED && cr_test_annotations(hwnd).liveSetting > 0) {
        [g_heard addObject:[string_of(cr_test_annotated_name(hwnd)) ?: @"" stringByAppendingString:@" said"]];
    }
}

static void begin_hearing(void) {
    cr_test_annotations_begin();
    g_hook = SetWinEventHook(EVENT_OBJECT_FOCUS, EVENT_OBJECT_LIVEREGIONCHANGED, NULL, hears, GetCurrentProcessId(),
                             GetCurrentThreadId(), WINEVENT_OUTOFCONTEXT);
}

static void end_hearing(void) {
    UnhookWinEvent(g_hook);
    cr_test_annotations_end();
}

/* What the object of the view says without an event */
static NSString *text_of(NSView *view) { return text_of_window(_cr_win32_window_hwnd(view.window)); }

#else

static gulong g_hook;

static BOOL has_state(AtkObject *object, AtkStateType state) {
    AtkStateSet *set = atk_object_ref_state_set(object);
    BOOL has = atk_state_set_contains_state(set, state);
    g_object_unref(set);
    return has;
}

/* The shortcut is where a menu item of GTK has it: the third part of what its first action says, as GTK writes shortcuts */
static NSString *shortcut_of(AtkObject *object) {
    if (!ATK_IS_ACTION(object) || atk_action_get_n_actions(ATK_ACTION(object)) < 1) return nil;
    const char *keys = atk_action_get_keybinding(ATK_ACTION(object), 0);
    if (!keys) return nil;
    NSArray<NSString *> *parts = [@(keys) componentsSeparatedByString:@";"];
    guint key = 0;
    GdkModifierType modifiers = 0;
    if (parts.count == 3) gtk_accelerator_parse(parts[2].UTF8String, &key, &modifiers);
    if (key == 0) return @"(wrong)";
    char *label = gtk_accelerator_get_label(key, modifiers);
    NSString *text = @(label);
    g_free(label);
    return text;
}

static NSString *text_of_object(AtkObject *object) {
    AtkRole role = atk_object_get_role(object);
    const char *name = atk_object_get_name(object);
    if (role == ATK_ROLE_TEXT && name && *name) return [@(name) stringByAppendingString:@" field"];
    if (role != ATK_ROLE_MENU_ITEM && role != ATK_ROLE_CHECK_MENU_ITEM && role != ATK_ROLE_MENU) return @"-";
    NSString *shortcut = shortcut_of(object);
    AtkStateSet *set = atk_object_ref_state_set(object);
    BOOL mixed = atk_state_set_contains_state(set, ATK_STATE_INDETERMINATE);
    BOOL checked = atk_state_set_contains_state(set, ATK_STATE_CHECKED);
    BOOL disabled = !atk_state_set_contains_state(set, ATK_STATE_SENSITIVE);
    BOOL open = atk_state_set_contains_state(set, ATK_STATE_EXPANDED);
    BOOL right = atk_state_set_contains_state(set, ATK_STATE_FOCUSED) && (role == ATK_ROLE_CHECK_MENU_ITEM) == (checked || mixed);
    g_object_unref(set);
    if (!right) return @"(wrong)";
    return describe(@(name ?: ""), shortcut, role == ATK_ROLE_MENU, open, checked, mixed, disabled);
}

/* The object which had the focus last, as a reader keeps it (a weak pointer) */
static AtkObject *g_focus;

static void set_focus(AtkObject *object) {
    if (g_focus) g_object_remove_weak_pointer(G_OBJECT(g_focus), (gpointer *)&g_focus);
    g_focus = object;
    if (object) g_object_add_weak_pointer(G_OBJECT(object), (gpointer *)&g_focus);
}

/* Why Orca says nothing about a menu item which gets the focus, nil: it speaks. The object at the top of the way up has to be
   an active window; one which had the focus already is not told again; and one around the object which still has the focus
   is not told either. */
static NSString *why_silent(AtkObject *object) {
    AtkObject *top = object;
    for (AtkObject *next = object; next && atk_object_get_role(next) != ATK_ROLE_APPLICATION; next = atk_object_get_parent(next)) {
        top = next;
    }
    if (top == object || !has_state(top, ATK_STATE_ACTIVE)) return @"(not in an active window)";
    if (object == g_focus) return @"(had the focus)";
    for (AtkObject *next = g_focus; next && has_state(g_focus, ATK_STATE_FOCUSED); next = atk_object_get_parent(next)) {
        if (next == object) return @"(around the focus)";
    }
    return nil;
}

static gboolean hears(GSignalInvocationHint *hint, guint count, const GValue *values, gpointer data) {
    (void)hint; (void)count; (void)data;
    const char *state = g_value_get_string(&values[1]);
    if (g_strcmp0(state, "focused") == 0 && g_value_get_boolean(&values[2])) {
        AtkObject *object = ATK_OBJECT(g_value_get_object(&values[0]));
        NSString *text = text_of_object(object);
        BOOL isRow = ![text isEqualToString:@"-"] && ![text hasSuffix:@" field"];
        hear((isRow ? why_silent(object) : nil) ?: text);
        set_focus(object);
    }
    return TRUE;
}

static guint state_signal(void) {
    g_type_class_ref(ATK_TYPE_OBJECT);
    return g_signal_lookup("state-change", ATK_TYPE_OBJECT);
}

/* What is to be spoken without the focus (since ATK 2.50) */
static guint said_signal(void) { return g_signal_lookup("notification", ATK_TYPE_OBJECT); }
static gulong g_saidHook;

static gboolean hears_said(GSignalInvocationHint *hint, guint count, const GValue *values, gpointer data) {
    (void)hint; (void)count; (void)data;
    [g_heard addObject:[@(g_value_get_string(&values[1])) stringByAppendingString:@" said"]];
    return TRUE;
}

static void begin_hearing(void) {
    g_hook = g_signal_add_emission_hook(state_signal(), 0, hears, NULL, NULL);
    g_saidHook = g_signal_add_emission_hook(said_signal(), 0, hears_said, NULL, NULL);
}
static void end_hearing(void) {
    g_signal_remove_emission_hook(state_signal(), g_hook);
    g_signal_remove_emission_hook(said_signal(), g_saidHook);
    set_focus(NULL);
}

/* What the row of the view says without an event; "-": it has none */
static NSString *text_of(NSView *view) {
    AtkObject *row = g_object_get_data(G_OBJECT([view _gtkWidget]), CR_ACCESSIBLE_ROW_KEY);
    return text_of_object(row ?: gtk_widget_get_accessible([view _gtkWidget]));
}

#endif

/* Since the last time, with ", " between them */
static NSString *heard(void) {
    menu_pump();
    NSString *all = [g_heard componentsJoinedByString:@", "];
    [g_heard removeAllObjects];
    return all;
}

#define ASSERT_HEARD(expected) do { \
    NSString *heard_ = heard(); \
    if (![heard_ isEqualToString:(expected)]) fprintf(stderr, "  heard \"%s\"\n", heard_.UTF8String); \
    ASSERT_TRUE([heard_ isEqualToString:(expected)]); \
} while (0)

/* --- The program --- */

static NSTimeInterval g_now;
static NSTimeInterval test_clock(void) { return g_now; }
static BOOL g_reader;
static BOOL has_reader(void) { return g_reader; }
static NSWindow *g_window;

static NSMenu *add_menu(NSMenu *menu, NSString *title) {
    NSMenu *submenu = [[NSMenu alloc] initWithTitle:title];
    submenu.autoenablesItems = NO;
    [menu addItemWithTitle:title action:NULL keyEquivalent:@""].submenu = submenu;
    return submenu;
}

static NSMenuItem *add_row(NSMenu *menu, NSString *title) {
    return [menu addItemWithTitle:title action:@selector(description) keyEquivalent:@""];
}

/* File: New, Tagged, Mixed, Off, More > (Zebra), Close;  Edit: Copy;  Help: Contents. In the window a field has the focus. */
static void begin(BOOL reader) {
    if (g_heard) end_hearing(); /* (the last test has failed) */
    render_prepare_colours();
    g_now = 100.0;
    g_reader = reader;
    _CRModernMenuResetForTests(-1);
    CRSetModernMenusEnabled(YES);
    _CRModernMenuClock = test_clock;
    _CRModernMenuHasReader = has_reader;
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"Main"], *file = add_menu(main, @"File");
    NSMenuItem *item = add_row(file, @"New");
    item.keyEquivalent = @"n";
    item.keyEquivalentModifierMask = NSEventModifierFlagControl;
    add_row(file, @"Tagged").state = NSControlStateValueOn;
    add_row(file, @"Mixed").state = NSControlStateValueMixed;
    item = add_row(file, @"Off");
    item.action = NULL;
    item.enabled = NO;
    add_row(add_menu(file, @"More"), @"Zebra");
    add_row(file, @"Close");
    add_row(add_menu(main, @"Edit"), @"Copy");
    NSMenu *help = add_menu(main, @"Help");
    add_row(help, @"Contents");
    NSApp.mainMenu = main;
    NSApp.helpMenu = help;
    g_window = [[NSWindow alloc] initWithContentRect:NSMakeRect(300, 200, 400, 200)
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    g_window.releasedWhenClosed = NO;
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 10, 100, 24)];
    [g_window.contentView addSubview:field];
    [g_window setFrameTopLeftPoint:NSMakePoint(300, NSMaxY(NSScreen.mainScreen.frame) - 40)];
    render_make_key(g_window);
    [g_window makeFirstResponder:field];
    menu_pump();
    g_heard = [NSMutableArray array];
    begin_hearing();
}

static void end(void) {
    [g_window close];
    g_window = nil;
    NSApp.helpMenu = nil;
    NSApp.mainMenu = nil;
    menu_pump();
    end_hearing();
    g_heard = nil;
    _CRModernMenuClock = NULL;
    _CRModernMenuHasReader = NULL;
    _CRModernMenuResetForTests(-1);
}

static _CRModernMenuController *controller(void) { return [g_window _modernMenu]; }
static NSPoint middle(NSRect r) { return NSMakePoint(floor(NSMidX(r)), floor(NSMidY(r))); }

static void click_bar(NSUInteger item) {
    _CRModernMenuBarView *bar = controller().bar;
    NSPoint at = middle(bar.barLayout.items[item].frame);
    user_act(bar, at, MOVE, 0);
    user_act(bar, at, DOWN, 1);
    user_act(bar, at, UP, 1);
    menu_pump();
}

static void move_to_row(NSInteger row) {
    _CRModernMenuView *view = controller().menuViews[0];
    user_act(view, middle([view rectOfRow:row]), MOVE, 0);
    menu_pump();
}

static void press(UserKey key) { user_key(g_window, key, 0); }

/* --- The tests --- */

static void test_reader_hears_each_row_of_the_keyboard(void) {
    begin(YES);
    press(UserKeyF10);
    ASSERT_HEARD(@"File menu");
    press(UserKeyRight);
    ASSERT_HEARD(@"Edit menu");
    press(UserKeyLeft);
    ASSERT_HEARD(@"File menu");
    press(UserKeyDown);
    ASSERT_HEARD(@"New [Ctrl+N]");
    press(UserKeyDown);
    ASSERT_HEARD(@"Tagged checked");
    press(UserKeyDown);
    ASSERT_HEARD(@"Mixed mixed");
    press(UserKeyDown);
    ASSERT_HEARD(@"More menu");
    press(UserKeyRight);
    ASSERT_HEARD(@"Zebra");
    press(UserKeyLeft);
    ASSERT_HEARD(@"More menu");
    ASSERT_DOUBLE_EQ(controller().reader.timerTime, -1, 0);
    /* everything is closed: the focus is where it was, and the window is no menu item any more */
    for (int i = 0; i < 3 && (controller().tracker.active || controller().tracker.focusedBarItem >= 0); i++) {
        press(UserKeyEscape);
        menu_pump();
    }
    heard();
    ASSERT_STR_EQ(text_of(controller().bar).UTF8String, "-");
#ifdef _WIN32
    ASSERT_TRUE(g_lastWasElsewhere);
#else
    /* (without a window manager the window is not the active one after a menu, and nothing is told) */
    _cr_gtk_test_window_focus_change([g_window _gtkWindowWidget], TRUE);
    g_lastWasElsewhere = NO;
    _crb_accessible_tell_focus([g_window _windowPeer], NULL);
    ASSERT_TRUE(g_lastWasElsewhere);
#endif
    end();
}

/* What the pointer passes over is not told, only where it rests */
static void test_reader_hears_the_row_the_pointer_rests_on(void) {
    begin(YES);
    click_bar(0);
    ASSERT_HEARD(@"");
    ASSERT_DOUBLE_EQ(controller().reader.timerTime, 100 + controller().tracker.submenuDelay, 0.001);
    g_now = 101;
    [controller().reader timerFired];
    ASSERT_HEARD(@"File menu open");

    g_now = 102;
    for (NSInteger row = 0; row < 5; row++) move_to_row(row);
    ASSERT_HEARD(@"");
    ASSERT_DOUBLE_EQ(controller().reader.timerTime, 102 + controller().tracker.submenuDelay, 0.001);
    g_now = 103;
    [controller().reader timerFired];
    ASSERT_HEARD(@"More menu");
    ASSERT_DOUBLE_EQ(controller().reader.timerTime, -1, 0);
    /* its submenu opens */
    [controller() timerFired];
    ASSERT_EQ((int)controller().menuViews.count, 2);
    ASSERT_HEARD(@"More menu open");
    end();
}

static void test_reader_hears_the_search(void) {
    begin(YES);
    click_bar(2);
    ASSERT_HEARD(@"Search field");
    user_type(g_window, 'z');
    ASSERT_HEARD(@"");
    press(UserKeyDown);
    ASSERT_HEARD(@"More > Zebra");
    ASSERT_STR_EQ(text_of(controller().menuViews[0]).UTF8String, "More > Zebra");
    /* no result is chosen while the text changes */
    user_type(g_window, 'e');
    ASSERT_HEARD(@"Search field");
    ASSERT_STR_EQ(text_of(controller().menuViews[0]).UTF8String, "-");
    /* and the field isn't told again at each letter */
    user_type(g_window, 'b');
    ASSERT_HEARD(@"");
    end();
}

static void test_reader_hears_that_nothing_was_found(void) {
    begin(YES);
    click_bar(2);
    ASSERT_HEARD(@"Search field");
    user_type(g_window, 'z');
    ASSERT_HEARD(@"");
    user_type(g_window, 'q');
    ASSERT_HEARD(@"No Results Found said");
    /* once, while it stays so */
    user_type(g_window, 'q');
    ASSERT_HEARD(@"");
    press(UserKeyDown);
    ASSERT_HEARD(@"");
    [controller().search.bar clear];
    ASSERT_HEARD(@"");
#ifdef _WIN32
    ASSERT_TRUE(cr_test_annotated_name(_cr_win32_window_hwnd(controller().menuViews[0].window)) == NULL);
#endif
    user_type(g_window, 'q');
    ASSERT_HEARD(@"No Results Found said");
    end();
}

/* The popup which a reader takes for the active window, as it has the text field, is called as its menu in the bar */
static void test_reader_hears_the_name_of_the_search_popup(void) {
    begin(YES);
    click_bar(2);
    NSWindow *popup = controller().menuViews[0].window;
    ASSERT_STR_EQ(popup.title.UTF8String, "Help");
#ifndef _WIN32
    ASSERT_STR_EQ(atk_object_get_name(gtk_widget_get_accessible([popup _gtkWindowWidget])), "Help");
#endif
    end();
}

#ifndef _WIN32
/* For a magnifier, which follows the focus */
static void test_reader_gets_the_place_of_the_row(void) {
    begin(YES);
    press(UserKeyF10);
    press(UserKeyDown);
    press(UserKeyDown);
    menu_pump();
    _CRModernMenuView *view = controller().menuViews[0];
    AtkObject *row = g_object_get_data(G_OBJECT([view _gtkWidget]), CR_ACCESSIBLE_ROW_KEY);
    ASSERT_TRUE(row != NULL);
    int x = 0, y = 0, width = 0, height = 0, menuX = 0, menuY = 0, menuWidth = 0, menuHeight = 0;
    atk_component_get_extents(ATK_COMPONENT(row), &x, &y, &width, &height, ATK_XY_SCREEN);
    atk_component_get_extents(ATK_COMPONENT(gtk_widget_get_accessible([view _gtkWidget])), &menuX, &menuY, &menuWidth, &menuHeight,
                              ATK_XY_SCREEN);
    NSRect rect = [view rectOfRow:1];
    ASSERT_EQ(x - menuX, (int)floor(NSMinX(rect)));
    ASSERT_EQ(y - menuY, (int)floor(NSMinY(rect)));
    ASSERT_EQ(width, (int)ceil(NSWidth(rect)));
    ASSERT_EQ(height, (int)ceil(NSHeight(rect)));
    end();
}
#endif

static void test_reader_hears_a_context_menu(void) {
    begin(YES);
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"M"];
    menu.autoenablesItems = NO;
    add_row(menu, @"One");
    add_row(menu, @"Two");
    __block NSString *first = nil, *second = nil;
    /* (each step after what the one before has put off) */
    void (^last)(void) = ^{
        second = heard();
        /* (after the menu is closed, and before the reader's turn) */
        _crb_app_perform_when_idle(^{
#ifndef _WIN32
            /* (Without a window manager the window isn't the active one then. GTK itself tells the focus after this as well,
               so only on Windows does the test show that the reader does.) */
            _cr_gtk_test_window_focus_change([g_window _gtkWindowWidget], TRUE);
#endif
            g_lastWasElsewhere = NO;
        });
        press(UserKeyEscape);
    };
    void (^next)(void) = ^{
        first = heard();
        press(UserKeyDown);
        _crb_app_perform_when_idle(last);
    };
    _crb_app_perform_when_idle(^{ _crb_app_perform_when_idle(next); });
    _CRModernMenuOpening opening = { CRPopupSideBelow, 0, YES, 0, 0 };
    BOOL ran = _CRModernMenuRun(menu, g_window.contentView, NSMakeRect(50, 50, 1, 1), opening);
    ASSERT_TRUE(ran);
    ASSERT_STR_EQ(first.UTF8String, "One");
    ASSERT_STR_EQ(second.UTF8String, "Two");
    /* the menu and what belongs to it are gone: the focus is told where it was */
    ASSERT_HEARD(@"");
    ASSERT_TRUE(g_lastWasElsewhere);
    end();
}

/* Nothing is made, set or waited for */
static void test_reader_is_not_there(void) {
    begin(NO);
    click_bar(0);
    move_to_row(1);
    ASSERT_DOUBLE_EQ(controller().reader.timerTime, -1, 0);
    press(UserKeyDown);
    press(UserKeyDown);
    ASSERT_HEARD(@"");
    ASSERT_STR_EQ(text_of(controller().menuViews[0]).UTF8String, "-");
    end();
}

#else

static void test_reader_with_gtk4(void) {
    [NSApplication sharedApplication];
    ASSERT_TRUE(!_crb_accessible_has_reader());
}

#endif /* HAS_POPUPS */

void run_modern_reader_tests(void);
void run_modern_reader_tests(void) {
#ifdef HAS_POPUPS
    RUN_TEST(test_reader_hears_each_row_of_the_keyboard);
    RUN_TEST(test_reader_hears_the_row_the_pointer_rests_on);
    RUN_TEST(test_reader_hears_the_search);
    RUN_TEST(test_reader_hears_that_nothing_was_found);
    RUN_TEST(test_reader_hears_the_name_of_the_search_popup);
#ifndef _WIN32
    RUN_TEST(test_reader_gets_the_place_of_the_row);
#endif
    RUN_TEST(test_reader_hears_a_context_menu);
    RUN_TEST(test_reader_is_not_there);
#else
    RUN_TEST(test_reader_with_gtk4);
#endif
}
